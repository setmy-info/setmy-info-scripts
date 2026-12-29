# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>

DNS_P_CHECK_MAX=50

dns_p_setup() {
    command -v xmllint > /dev/null 2>&1 || dns_fail "Missing command: xmllint, of libxml2"
    case "${DNS_ENV}" in
        live) NC_URL=https://api.namecheap.com/xml.response ;;
        sandbox) NC_URL=https://api.sandbox.namecheap.com/xml.response ;;
        emulator)
            NC_URL=http://${DNS_EMULATOR_HOST}:8600/xml.response
            NAMECHEAP_API_USER=${NAMECHEAP_API_USER:-emulator}
            NAMECHEAP_API_KEY=${NAMECHEAP_API_KEY:-emulator-api-key}
            NAMECHEAP_CLIENT_IP=${NAMECHEAP_CLIENT_IP:-127.0.0.1} ;;
    esac
    NC_URL=${NAMECHEAP_API_URL:-${NC_URL}}
    [ -n "${NAMECHEAP_API_USER:-}" ] || dns_fail "NAMECHEAP_API_USER is not set"
    [ -n "${NAMECHEAP_API_KEY:-}" ] || dns_fail "NAMECHEAP_API_KEY is not set"
    [ -n "${NAMECHEAP_CLIENT_IP:-}" ] || dns_fail "NAMECHEAP_CLIENT_IP is not set, the whitelisted IPv4 address of this machine"
    DNS_CURL_CONFIG="data-urlencode = \"ApiUser=$(dns_config_value "${NAMECHEAP_API_USER}")\"
data-urlencode = \"ApiKey=$(dns_config_value "${NAMECHEAP_API_KEY}")\"
data-urlencode = \"UserName=$(dns_config_value "${NAMECHEAP_USER_NAME:-${NAMECHEAP_API_USER}}")\"
data-urlencode = \"ClientIp=$(dns_config_value "${NAMECHEAP_CLIENT_IP}")\""
}

nc_parse() {
    NC_STATUS=
    DNS_WHY=
    if [ "${DNS_CODE}" != 200 ]; then
        DNS_WHY=$(dns_why_http)
        return 1
    fi
    sed 's/ xmlns="[^"]*"//' "${DNS_WORK}/body" > "${DNS_WORK}/xml"
    NC_STATUS=$(nc_xp 'string(/ApiResponse/@Status)')
    case "${NC_STATUS}" in
        OK) return 0 ;;
        ERROR)
            DNS_WHY=$(nc_rows Error Number . | sed 's/\t/ /' | paste -sd ';' -)
            DNS_WHY="Namecheap error ${DNS_WHY:-without a text}" ;;
        *) DNS_WHY="not a Namecheap answer from ${DNS_URL}" ;;
    esac
    return 1
}

nc_xp() {
    xmllint --xpath "${1}" "${DNS_WORK}/xml" 2> /dev/null
}

nc_rows() {
    NC_ELEMENT=${1}
    shift
    NC_N=$(nc_xp "count(//${NC_ELEMENT})")
    NC_I=1
    while [ "${NC_I}" -le "${NC_N:-0}" ]; do
        NC_EXPR=
        for NC_ATTR in "$@"; do
            case "${NC_ATTR}" in .) NC_PART="(//${NC_ELEMENT})[${NC_I}]" ;; *) NC_PART="(//${NC_ELEMENT})[${NC_I}]/@${NC_ATTR}" ;; esac
            NC_EXPR="${NC_EXPR:+${NC_EXPR}, '	', }string(${NC_PART})"
        done
        [ "${#}" -gt 1 ] && NC_EXPR="concat(${NC_EXPR})"
        printf '%s\n' "$(nc_xp "${NC_EXPR}")"
        NC_I=$((NC_I + 1))
    done
}

nc_api() {
    NC_COMMAND=${1}
    shift
    dns_read POST "${NC_URL}" --data-urlencode "Command=namecheap.${NC_COMMAND}" "$@"
    nc_parse
}

nc_order() {
    NC_COMMAND=${1}
    shift
    dns_http POST "${NC_URL}" --data-urlencode "Command=namecheap.${NC_COMMAND}" "$@"
    nc_parse
}

nc_tld() {
    if [ ! -f "${DNS_WORK}/tlds" ]; then
        nc_api domains.getTldList || return 1
        nc_rows Tld Name > "${DNS_WORK}/tlds"
    fi
    NC_TLD=
    NC_REST=${1}
    while :; do
        case "${NC_REST}" in *.*) NC_REST=${NC_REST#*.} ;; *) break ;; esac
        grep -qxF "${NC_REST}" "${DNS_WORK}/tlds" && { NC_TLD=${NC_REST}; break; }
    done
    [ -n "${NC_TLD}" ] || NC_TLD=${1##*.}
    NC_SLD=${1%."${NC_TLD}"}
}

dns_p_price() {
    DNS_PRICE=
    DNS_CURRENCY=
    nc_tld "${2}" || return 1
    NC_CACHE="${DNS_WORK}/price-${1}-${NC_TLD}-${3}"
    if [ ! -f "${NC_CACHE}" ]; then
        nc_api users.getPricing --data-urlencode ProductType=DOMAIN --data-urlencode "ActionName=${1}" \
            --data-urlencode "ProductName=${NC_TLD}" || return 1
        nc_xp "concat(string((//Price[@Duration='${3}'])[1]/@YourPrice), ' ', string((//Price[@Duration='${3}'])[1]/@YourAdditonalCost), ' ', string((//Price[@Duration='${3}'])[1]/@Currency))" > "${NC_CACHE}"
    fi
    read -r NC_P NC_A DNS_CURRENCY < "${NC_CACHE}" || true
    [ -n "${NC_P}" ] || { DNS_WHY="no ${1} price of .${NC_TLD} for ${3} years"; return 1; }
    DNS_PRICE=$(awk -v p="${NC_P}" -v a="${NC_A:-0}" -v y="${3}" 'BEGIN { printf "%.2f", (p + a) * y }')
}

dns_p_check() {
    NC_LIST=$(printf '%s\n' "$@" | paste -sd , -)
    nc_api domains.check --data-urlencode "DomainList=${NC_LIST}" || return 1
    nc_rows DomainCheckResult Domain Available ErrorNo IsPremiumName PremiumRegistrationPrice Description > "${DNS_WORK}/rows"
    while IFS='	' read -r NC_NAME NC_FREE NC_ERROR NC_PREMIUM NC_PREMIUM_PRICE NC_TEXT; do
        NC_NAME=$(dns_lower "${NC_NAME}")
        if [ "${NC_ERROR:-0}" != 0 ]; then
            dns_add "${NC_NAME}" unsupported - - "${NC_TEXT:-error ${NC_ERROR}}"
        elif [ "${NC_FREE}" != true ]; then
            dns_add "${NC_NAME}" taken
        elif [ "${NC_PREMIUM}" = true ]; then
            dns_add "${NC_NAME}" premium "$(awk -v p="${NC_PREMIUM_PRICE}" 'BEGIN { printf "%.2f", p }')" USD
        elif dns_p_price REGISTER "${NC_NAME}" "${DNS_YEARS:-1}"; then
            dns_add "${NC_NAME}" free "${DNS_PRICE}" "${DNS_CURRENCY}"
        else
            dns_add "${NC_NAME}" free - - "price unknown: ${DNS_WHY}"
        fi
    done < "${DNS_WORK}/rows"
}

dns_p_owned() {
    nc_api domains.getList --data-urlencode "SearchTerm=${1}" --data-urlencode PageSize=100 || return 2
    nc_rows Domain Name | tr 'A-Z' 'a-z' | grep -qxF "${1}" && return 0
    return 1
}

dns_p_funds() {
    nc_api users.getBalances || return 1
    NC_BALANCE=$(nc_xp 'string(//UserGetBalancesResult/@AvailableBalance)')
    awk -v b="${NC_BALANCE:-0}" -v p="${1}" 'BEGIN { exit !(b + 0 >= p + 0) }' && return 0
    DNS_WHY="the available balance ${NC_BALANCE} is less than the price ${1}"
    return 1
}

nc_contacts() {
    NC_CONTACTS=${SMI_DNS_CONTACTS:-$(smi-home-location 2> /dev/null)/dns/contacts.conf}
    if [ ! -f "${NC_CONTACTS}" ]; then
        [ "${DNS_ENV}" = emulator ] || { DNS_WHY="no contacts file ${NC_CONTACTS}, see smi-dns-register(1)"; return 1; }
        printf '%s\n' FirstName=Jane LastName=Doe Address1='Main 1' City=Tallinn StateProvince=Harju PostalCode=10111 \
            Country=EE Phone=+372.5551234 EmailAddress=jane@example.com > "${DNS_WORK}/contacts"
        NC_CONTACTS=${DNS_WORK}/contacts
    fi
    : > "${DNS_WORK}/contacts.curl"
    grep -v '^[[:space:]]*\(#\|$\)' "${NC_CONTACTS}" | while IFS= read -r NC_LINE; do
        for NC_ROLE in Registrant Tech Admin AuxBilling; do
            echo "data-urlencode = \"${NC_ROLE}$(dns_config_value "${NC_LINE}")\"" >> "${DNS_WORK}/contacts.curl"
        done
    done
}

dns_p_register() {
    nc_contacts || return 9
    nc_order domains.create --data-urlencode "DomainName=${1}" --data-urlencode "Years=${2}" -K "${DNS_WORK}/contacts.curl"
    NC_RESULT=${?}
    if [ "${NC_RESULT}" -eq 0 ]; then
        [ "$(nc_xp 'string(//DomainCreateResult/@Registered)')" = true ] && return 0
        DNS_WHY="Namecheap did not register ${1}"
        return 2
    fi
    case "${DNS_CODE}" in
        000) [ "${DNS_CURL_EXIT}" -eq 28 ] && return 6; return 9 ;;
        5??) return 6 ;;
        200) case " ${DNS_WHY} " in *" error 3019166 "*) return 3 ;; esac; return 2 ;;
    esac
    return 9
}

dns_p_records() {
    nc_tld "${1}" || return 1
    nc_api domains.dns.getHosts --data-urlencode "SLD=${NC_SLD}" --data-urlencode "TLD=${NC_TLD}" || return 1
    NC_EMAIL_TYPE=$(nc_xp 'string(//DomainDNSGetHostsResult/@EmailType)')
    nc_rows host Name Type Address TTL MXPref | awk -F '	' -v OFS='	' 'NF { print $1, $2, $3, $4, ($2 == "MX" ? $5 : "-") }'
}

dns_p_point() {
    dns_p_records "${1}" > "${DNS_WORK}/records" || return 1
    awk -F '	' -v h="${2}" -v t="${3}" 'tolower($1) == tolower(h) && toupper($2) == toupper(t)' "${DNS_WORK}/records" > "${DNS_WORK}/same"
    if [ "$(wc -l < "${DNS_WORK}/same")" -eq 1 ] \
        && awk -F '	' -v v="${4}" -v l="${5}" '$3 == v && (l == "" || $4 == l) { found = 1 } END { exit !found }' "${DNS_WORK}/same"; then
        DNS_RESULT=unchanged
        return 0
    fi
    {
        awk -F '	' -v h="${2}" -v t="${3}" '!(tolower($1) == tolower(h) && toupper($2) == toupper(t))' "${DNS_WORK}/records"
        printf '%s\t%s\t%s\t%s\t%s\n' "${2}" "${3}" "${4}" "${5:-1800}" "${6:--}"
    } > "${DNS_WORK}/hosts"
    [ "${3}" != MX ] || NC_EMAIL_TYPE=MX
    : > "${DNS_WORK}/hosts.curl"
    NC_I=0
    while IFS='	' read -r NC_H NC_T NC_V NC_L NC_M; do
        NC_I=$((NC_I + 1))
        {
            echo "data-urlencode = \"HostName${NC_I}=$(dns_config_value "${NC_H}")\""
            echo "data-urlencode = \"RecordType${NC_I}=${NC_T}\""
            echo "data-urlencode = \"Address${NC_I}=$(dns_config_value "${NC_V}")\""
            echo "data-urlencode = \"TTL${NC_I}=${NC_L}\""
            [ "${NC_M}" = - ] || echo "data-urlencode = \"MXPref${NC_I}=${NC_M}\""
        } >> "${DNS_WORK}/hosts.curl"
    done < "${DNS_WORK}/hosts"
    nc_order domains.dns.setHosts --data-urlencode "SLD=${NC_SLD}" --data-urlencode "TLD=${NC_TLD}" \
        ${NC_EMAIL_TYPE:+--data-urlencode "EmailType=${NC_EMAIL_TYPE}"} -K "${DNS_WORK}/hosts.curl" || return 1
    [ "$(nc_xp 'string(//DomainDNSSetHostsResult/@IsSuccess)')" = true ] || { DNS_WHY="Namecheap did not set the records"; return 1; }
    DNS_RESULT=set
}

dns_p_own_dns() {
    nc_tld "${1}" || return 1
    nc_order domains.dns.setDefault --data-urlencode "SLD=${NC_SLD}" --data-urlencode "TLD=${NC_TLD}" || return 1
    [ "$(nc_xp 'string(//DomainDNSSetDefaultResult/@Updated)')" = true ] || { DNS_WHY="Namecheap did not switch ${1} to its own nameservers"; return 1; }
}

dns_p_transfer_check() {
    dns_p_price TRANSFER "${1}" "${2}" || return 1
}

dns_p_transfer_start() {
    printf 'data-urlencode = "EPPCode=%s"\n' "$(dns_config_value "${3}")" > "${DNS_WORK}/epp.curl"
    nc_order domains.transfer.create --data-urlencode "DomainName=${1}" --data-urlencode "Years=${2}" -K "${DNS_WORK}/epp.curl" || return 1
    [ "$(nc_xp 'string(//DomainTransferCreateResult/@Transfer)')" = true ] || { DNS_WHY="Namecheap did not start the transfer"; return 1; }
    DNS_TRANSFER=$(nc_xp 'string(//DomainTransferCreateResult/@TransferID)')
}

dns_p_transfer_find() {
    nc_api domains.transfer.getList --data-urlencode "SearchTerm=${1}" || return 1
    DNS_TRANSFER=$(nc_rows Transfer DomainName TransferID | awk -F '	' -v d="${1}" 'tolower($1) == d { id = $2 } END { print id }')
    [ -n "${DNS_TRANSFER}" ] || { DNS_WHY="no transfer of ${1}"; return 1; }
}

dns_p_transfer_status() {
    nc_api domains.transfer.getStatus --data-urlencode "TransferID=${DNS_TRANSFER}" || return 1
    NC_STATUS_ID=$(nc_xp 'string(//DomainTransferGetStatusResult/@StatusID)')
    DNS_TTEXT="${NC_STATUS_ID} $(nc_xp 'string(//DomainTransferGetStatusResult/@Status)')"
    case "${NC_STATUS_ID}" in
        5) DNS_TSTATE=done ;;
        *) case "$(dns_lower "${DNS_TTEXT}")" in *cancel* | *fail* | *reject*) DNS_TSTATE=failed ;; *) DNS_TSTATE=waiting ;; esac ;;
    esac
}
