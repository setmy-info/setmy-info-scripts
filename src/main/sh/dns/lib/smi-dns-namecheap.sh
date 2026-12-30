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

nc_table() {
    xmllint --format "${DNS_WORK}/xml" 2> /dev/null | awk -v element="${1}" -v names="${2}" '
        function value(name, text) {
            if (!match($0, "[ \t\n]" name "=\"[^\"]*\"")) return ""
            text = substr($0, RSTART, RLENGTH)
            sub(/^[^"]*"/, "", text)
            sub(/"$/, "", text)
            gsub(/&lt;/, "<", text); gsub(/&gt;/, ">", text); gsub(/&quot;/, "\"", text); gsub(/&amp;/, "\\&", text)
            return text
        }
        BEGIN { RS = "<"; count = split(names, name, " ") }
        {
            tag = $1
            sub(/[\/>].*/, "", tag)
            if (tag == "ProductCategory") category = tolower(value("Name"))
            if (tag == "Product") product = tolower(value("Name"))
            if (tag != element) next
            line = element == "Price" ? product "\t" category : ""
            for (i = 1; i <= count; i++) line = line (line == "" && i == 1 ? "" : "\t") value(name[i])
            print line
        }'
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
        nc_table Tld "Name IsApiRegisterable MinRegisterYears MaxRegisterYears IsApiTransferable" \
            | tr 'A-Z' 'a-z' > "${DNS_WORK}/tlds"
    fi
    NC_TLD=
    NC_REST=${1}
    while :; do
        case "${NC_REST}" in *.*) NC_REST=${NC_REST#*.} ;; *) break ;; esac
        cut -f 1 "${DNS_WORK}/tlds" | grep -qxF "${NC_REST}" && { NC_TLD=${NC_REST}; break; }
    done
    [ -n "${NC_TLD}" ] || NC_TLD=${1##*.}
    NC_SLD=${1%."${NC_TLD}"}
}

dns_p_years() {
    nc_tld "${1}" || return 1
    IFS='	' read -r NC_ROW_TLD NC_REGISTERABLE DNS_MIN_YEARS DNS_MAX_YEARS NC_ROW_REST << END
$(awk -F '	' -v t="${NC_TLD}" '$1 == t' "${DNS_WORK}/tlds")
END
    DNS_MIN_YEARS=${DNS_MIN_YEARS:-1}
    DNS_MAX_YEARS=${DNS_MAX_YEARS:-10}
    # The price list has the years that are really sold; those of the TLD list are wrong for some, 1 for .ai.
    if [ "${NC_REGISTERABLE}" != false ]; then
        nc_prices "${NC_TLD}" || return 1
        read -r NC_FIRST NC_LAST << END
$(awk -F '	' -v t="${NC_TLD}" '$1 == t && $2 == "register" { y = $3 + 0; if (!n++ || y < a) a = y; if (y > b) b = y } END { if (n) print a, b }' "${NC_PRICES}")
END
        DNS_MIN_YEARS=${NC_FIRST:-${DNS_MIN_YEARS}}
        DNS_MAX_YEARS=${NC_LAST:-${DNS_MAX_YEARS}}
    fi
    [ "${NC_REGISTERABLE}" != false ] || { DNS_WHY="Namecheap does not register .${NC_TLD} through its API"; return 2; }
    DNS_NAME_YEARS=${DNS_YEARS:-${DNS_MIN_YEARS}}
    [ "${DNS_NAME_YEARS}" -ge "${DNS_MIN_YEARS}" ] && [ "${DNS_NAME_YEARS}" -le "${DNS_MAX_YEARS}" ] && return 0
    DNS_WHY=".${NC_TLD} is registered for ${DNS_MIN_YEARS} to ${DNS_MAX_YEARS} years, not ${DNS_NAME_YEARS}"
    return 1
}

nc_prices() {
    NC_PRICES=${DNS_WORK}/prices-${1:-all}
    [ ! -f "${NC_PRICES}" ] || return 0
    nc_api users.getPricing --data-urlencode ProductType=DOMAIN ${1:+--data-urlencode "ProductName=${1}"} || return 1
    nc_table Price "Duration YourPrice YourAdditonalCost Currency YourPriceType YourAdditonalCostType" > "${NC_PRICES}"
}

# The whole list takes the provider up to a minute, a single TLD less than a second.
nc_prices_of() {
    [ "${#}" -gt 0 ] && [ "${#}" -le 20 ] || { nc_prices; return "${?}"; }
    : > "${DNS_WORK}/prices.some"
    for NC_ONE in "$@"; do
        nc_prices "${NC_ONE}" || return 1
        cat "${NC_PRICES}" >> "${DNS_WORK}/prices.some"
    done
    NC_PRICES=${DNS_WORK}/prices.some
}

dns_p_price() {
    DNS_PRICE=
    DNS_CURRENCY=
    NC_P=
    NC_ACTION=$(dns_lower "${1}")
    nc_tld "${2}" || return 1
    nc_prices "${NC_TLD}" || return 1
    # A MULTIPLE price is of one year, an ABSOLUTE one of the whole duration.
    read -r NC_P DNS_CURRENCY << END
$(awk -F '	' -v t="${NC_TLD}" -v a="${NC_ACTION}" -v y="${3}" '$1 == t && $2 == a && $3 == y {
    printf "%.2f %s\n", $4 * ($7 == "ABSOLUTE" ? 1 : y) + $5 * ($8 == "ABSOLUTE" ? 1 : y), $6; exit }' "${NC_PRICES}")
END
    [ -n "${NC_P}" ] || { DNS_WHY="no ${1} price of .${NC_TLD} for ${3} years"; return 1; }
    DNS_PRICE=${NC_P}
}

dns_p_check() {
    NC_LIST=$(printf '%s\n' "$@" | paste -sd , -)
    if ! nc_api domains.check --data-urlencode "DomainList=${NC_LIST}"; then
        # An unknown TLD is an error of the whole answer, which has the results of the other names all the same.
        [ "${NC_STATUS}" = ERROR ] && [ "$(nc_rows Error Number | sort -u)" = 2030280 ] || return 1
        nc_rows Error . | dns_lower_lines > "${DNS_WORK}/no-tld"
        for NC_NAME in "$@"; do
            ! grep -qF "'${NC_NAME}'" "${DNS_WORK}/no-tld" || dns_add "${NC_NAME}" unsupported - - "Namecheap has no TLD .${NC_NAME##*.}"
        done
    fi
    nc_rows DomainCheckResult Domain Available ErrorNo IsPremiumName PremiumRegistrationPrice EapFee Description > "${DNS_WORK}/rows"
    while IFS='	' read -r NC_NAME NC_FREE NC_ERROR NC_PREMIUM NC_PREMIUM_PRICE NC_EAP NC_TEXT; do
        NC_NAME=$(dns_lower "${NC_NAME}")
        if [ "${NC_ERROR:-0}" != 0 ]; then
            dns_add "${NC_NAME}" unsupported - - "${NC_TEXT:-error ${NC_ERROR}}"
        elif [ "${NC_FREE}" != true ]; then
            dns_add "${NC_NAME}" taken
        elif [ "${NC_PREMIUM}" = true ]; then
            dns_add "${NC_NAME}" premium "$(awk -v p="${NC_PREMIUM_PRICE}" 'BEGIN { printf "%.2f", p }')" USD
        elif awk -v f="${NC_EAP:-0}" 'BEGIN { exit !(f + 0 > 0) }'; then
            dns_add "${NC_NAME}" premium - - "early access, with a fee of ${NC_EAP} over the price"
        else
            dns_p_years "${NC_NAME}"
            case "${?}" in
                2) dns_add "${NC_NAME}" unsupported - - "${DNS_WHY}"; continue ;;
                1) dns_add "${NC_NAME}" free - - "price unknown: ${DNS_WHY}"; continue ;;
            esac
            if dns_p_price REGISTER "${NC_NAME}" "${DNS_NAME_YEARS}"; then
                [ "${DNS_NAME_YEARS}" -eq 1 ] && NC_TEXT= || NC_TEXT="for ${DNS_NAME_YEARS} years"
                dns_add "${NC_NAME}" free "${DNS_PRICE}" "${DNS_CURRENCY}" "${NC_TEXT}"
            else
                dns_add "${NC_NAME}" free - - "price unknown: ${DNS_WHY}"
            fi
        fi
    done < "${DNS_WORK}/rows"
}

dns_p_owned() {
    nc_api domains.getList --data-urlencode "SearchTerm=${1}" --data-urlencode PageSize=100 || return 2
    nc_rows Domain Name | tr 'A-Z' 'a-z' | grep -qxF "${1}" && return 0
    return 1
}

dns_p_balance() {
    nc_api users.getBalances || return 1
    DNS_AVAILABLE=$(nc_xp 'string(//UserGetBalancesResult/@AvailableBalance)')
    DNS_BALANCE=$(nc_xp 'string(//UserGetBalancesResult/@AccountBalance)')
    DNS_BALANCE_CURRENCY=$(nc_xp 'string(//UserGetBalancesResult/@Currency)')
    [ -n "${DNS_AVAILABLE}" ] || { DNS_WHY="no balance in the answer of ${DNS_URL}"; return 1; }
}

dns_p_funds() {
    dns_p_balance || return 1
    awk -v b="${DNS_AVAILABLE}" -v p="${1}" 'BEGIN { exit !(b + 0 >= p + 0) }' && return 0
    DNS_WHY="the available balance ${DNS_AVAILABLE} is less than the price ${1}"
    return 1
}

dns_p_renewal() {
    nc_tld "${1}" && nc_prices "${NC_TLD}" || return 1
    DNS_RENEWAL=$(awk -F '	' -v t="${NC_TLD}" '$1 == t && $2 == "renew" { printf "%.2f", ($4 * ($7 == "ABSOLUTE" ? 1 : $3) + $5 * ($8 == "ABSOLUTE" ? 1 : $3)) / $3; exit }' "${NC_PRICES}")
}

dns_p_tlds() {
    nc_tld x.com || return 1
    dns_tld_args "$@" > "${DNS_WORK}/wanted"
    : > "${DNS_WORK}/sold"
    if [ "${#}" -gt 0 ]; then
        nc_prices_of $(cat "${DNS_WORK}/wanted") || return 1
        awk -F '	' '$2 == "register" { y = $3 + 0; if (!($1 in a) || y < a[$1]) a[$1] = y; if (y > b[$1]) b[$1] = y }
            END { for (t in a) print t "\t" a[t] "\t" b[t] }' "${NC_PRICES}" > "${DNS_WORK}/sold"
    fi
    awk -F '	' '
        function yes(value) { return value == "true" ? "yes" : "no" }
        FILENAME == ARGV[1] { order[++count] = $1; next }
        FILENAME == ARGV[2] { first[$1] = $2; last[$1] = $3; next }
        $1 in first { $3 = first[$1]; $4 = last[$1] }
        { line[$1] = $1 " " yes($2) " " ($3 == "" ? "-" : $3) " " ($4 == "" ? "-" : $4) " " yes($5); all[++rows] = $1 }
        END {
            if (count == 0) for (i = 1; i <= rows; i++) print line[all[i]]
            for (i = 1; i <= count; i++) print (order[i] in line ? line[order[i]] : order[i] " no - - no")
        }' "${DNS_WORK}/wanted" "${DNS_WORK}/sold" "${DNS_WORK}/tlds"
}

dns_p_prices() {
    dns_tld_args "$@" > "${DNS_WORK}/wanted"
    nc_prices_of $(cat "${DNS_WORK}/wanted") || return 1
    awk -F '	' '
        function money(key) { return key in price ? sprintf("%.2f", price[key]) : "-" }
        FILENAME == ARGV[1] { order[++count] = $1; next }
        !($1 in seen) { seen[$1] = 1; all[++rows] = $1 }
        { key = $1 SUBSEP $2 }
        !(key in years) || $3 + 0 < years[key] {
            years[key] = $3 + 0
            whole = $4 * ($7 == "ABSOLUTE" ? 1 : $3) + $5 * ($8 == "ABSOLUTE" ? 1 : $3)
            price[key] = $2 == "transfer" ? whole : whole / $3
            currency[$1] = $6
        }
        function row(tld) {
            if (!((tld, "register") in price)) return tld " - - - - -"
            return tld " " years[tld, "register"] " " money(tld SUBSEP "register") " " money(tld SUBSEP "renew") " " money(tld SUBSEP "transfer") " " currency[tld]
        }
        END {
            if (count == 0) for (i = 1; i <= rows; i++) print row(all[i])
            for (i = 1; i <= count; i++) print row(order[i])
        }' "${DNS_WORK}/wanted" "${NC_PRICES}"
}

nc_domains() {
    awk -F '	' '
        function day(date, part) { return split(date, part, "/") == 3 ? sprintf("%04d-%02d-%02d", part[3], part[1], part[2]) : "-" }
        function yes(value) { return tolower(value) == "true" ? "yes" : "no" }
        { print tolower($1), (tolower($4) == "true" ? "expired" : "active"), day($2), day($3), yes($5), yes($6) }'
}

dns_p_list() {
    NC_PAGE=1
    while :; do
        nc_api domains.getList --data-urlencode PageSize=100 --data-urlencode "Page=${NC_PAGE}" --data-urlencode SortBy=NAME || return 1
        nc_table Domain "Name Created Expires IsExpired IsLocked AutoRenew" | nc_domains
        NC_TOTAL=$(nc_xp 'string(//Paging/TotalItems)')
        [ $((NC_PAGE * 100)) -lt "${NC_TOTAL:-0}" ] || return 0
        NC_PAGE=$((NC_PAGE + 1))
    done
}

dns_p_info() {
    nc_api domains.getList --data-urlencode "SearchTerm=${1}" --data-urlencode PageSize=100 || return 2
    nc_table Domain "Name Created Expires IsExpired IsLocked AutoRenew" | nc_domains | grep "^$(dns_re "${1}") " > "${DNS_WORK}/domain" || return 1
    nc_api domains.getInfo --data-urlencode "DomainName=${1}" || return 2
    [ "$(dns_lower "$(nc_xp 'string(//DnsDetails/@IsUsingOurDNS)')")" = true ] && DNS_OWN=yes || DNS_OWN=no
    DNS_SERVERS=$(nc_rows Nameserver . | paste -sd ' ' -)
}

dns_p_order() {
    return 3
}

nc_contacts() {
    NC_CONTACTS=${SMI_DNS_CONTACTS:-$(smi-home-location 2> /dev/null)/dns/contacts.conf}
    if [ ! -f "${NC_CONTACTS}" ]; then
        [ "${DNS_ENV}" = emulator ] || { DNS_WHY="no contacts file ${NC_CONTACTS}, see smi-dns-register(1)"; return 1; }
        printf '%s\n' FirstName=Jane LastName=Doe Address1='Main 1' City=Tallinn StateProvince=Harju PostalCode=10111 \
            Country=EE Phone=+372.5551234 EmailAddress=jane@example.com > "${DNS_WORK}/contacts"
        NC_CONTACTS=${DNS_WORK}/contacts
    fi
    nc_tld "${1}" || return 1
    sed -n "s/^$(dns_re "${NC_TLD}")://p" "${NC_CONTACTS}" | while IFS= read -r NC_LINE; do
        echo "data-urlencode = \"$(dns_config_value "${NC_LINE}")\""
    done > "${DNS_WORK}/contacts.curl"
    grep -v -e '^[[:space:]]*\(#\|$\)' -e '^[a-z0-9.-]*:' "${NC_CONTACTS}" | while IFS= read -r NC_LINE; do
        for NC_ROLE in Registrant Tech Admin AuxBilling; do
            echo "data-urlencode = \"${NC_ROLE}$(dns_config_value "${NC_LINE}")\"" >> "${DNS_WORK}/contacts.curl"
        done
    done
}

# The registries that want more of the registrant than a contact: known before the customer pays.
dns_p_ready() {
    nc_tld "${1}" || return 1
    case "${NC_TLD}" in us | eu | ca | fr | es | *.es | *.au) ;; *) return 0 ;; esac
    NC_CONTACTS=${SMI_DNS_CONTACTS:-$(smi-home-location 2> /dev/null)/dns/contacts.conf}
    [ -f "${NC_CONTACTS}" ] && grep -q "^$(dns_re "${NC_TLD}"):" "${NC_CONTACTS}" && return 0
    DNS_WHY=".${NC_TLD} needs more registrant data, lines ${NC_TLD}:FIELD=VALUE in the contacts file ${NC_CONTACTS}, see smi-dns-register(1)"
    return 1
}

dns_p_register() {
    nc_contacts "${1}" || return 9
    nc_order domains.create --data-urlencode "DomainName=${1}" --data-urlencode "Years=${2}" -K "${DNS_WORK}/contacts.curl"
    NC_RESULT=${?}
    if [ "${NC_RESULT}" -eq 0 ]; then
        if [ "$(nc_xp 'string(//DomainCreateResult/@Registered)')" = true ]; then
            DNS_CHARGED=$(nc_xp 'string(//DomainCreateResult/@ChargedAmount)' | awk '$1 != "" { printf "%.2f", $1 }')
            DNS_ORDER="order $(nc_xp 'string(//DomainCreateResult/@OrderID)'), transaction $(nc_xp 'string(//DomainCreateResult/@TransactionID)')"
            return 0
        fi
        DNS_WHY="Namecheap did not register ${1}"
        return 2
    fi
    case "${DNS_CODE}" in
        000) dns_not_sent && return 9; return 6 ;;
        5??) return 6 ;;
        200) [ "${NC_STATUS}" = ERROR ] || return 6; case " ${DNS_WHY} " in *" error 3019166 "* | *" 3031166 Domain name not available "*) return 3 ;; esac; return 2 ;;
    esac
    return 9
}

dns_p_records() {
    nc_tld "${1}" || return 1
    nc_api domains.dns.getHosts --data-urlencode "SLD=${NC_SLD}" --data-urlencode "TLD=${NC_TLD}" || return 1
    NC_EMAIL_TYPE=$(nc_xp 'string(//DomainDNSGetHostsResult/@EmailType)')
    nc_rows host Name Type Address TTL MXPref | awk -F '	' -v OFS='	' 'NF { print $1, $2, $3, $4, ($2 == "MX" ? $5 : "-") }'
}

# The records that stay beside a new one of the host and type. An address, an alias and a redirect
# exclude each other: the parking page of a new domain would stay beside our server.
nc_others() {
    awk -F '	' -v h="${1}" -v t="${2}" '
        function place(type) { return type ~ /^(A|AAAA)$/ ? 1 : type ~ /^(CNAME|ALIAS|URL|URL301|FRAME)$/ ? 2 : 0 }
        BEGIN { t = toupper(t) }
        tolower($1) == tolower(h) {
            type = toupper($2)
            if (type == t || (place(t) && place(type) && place(t) + place(type) > 2)) next
        }
        { print }'
}

dns_p_point() {
    dns_p_records "${1}" > "${DNS_WORK}/records" || return 1
    awk -F '	' -v h="${2}" -v t="${3}" 'tolower($1) == tolower(h) && toupper($2) == toupper(t)' "${DNS_WORK}/records" > "${DNS_WORK}/same"
    if [ "$(wc -l < "${DNS_WORK}/same")" -eq 1 ] \
        && [ "$(nc_others "${2}" "${3}" < "${DNS_WORK}/records" | wc -l)" -eq "$(($(wc -l < "${DNS_WORK}/records") - 1))" ] \
        && awk -F '	' -v v="${4}" -v l="${5}" -v t="${3}" '
            function plain(value) { if (t ~ /^(CNAME|MX|NS)$/) { sub(/[.]$/, "", value); value = tolower(value) } return value }
            plain($3) == plain(v) && (l == "" || $4 == l) { found = 1 } END { exit !found }' "${DNS_WORK}/same"; then
        DNS_RESULT=unchanged
        return 0
    fi
    {
        nc_others "${2}" "${3}" < "${DNS_WORK}/records"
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
    nc_tld "${1}" && nc_prices "${NC_TLD}" || return 1
    DNS_TRANSFER_YEARS=${2:-$(awk -F '	' -v t="${NC_TLD}" '$1 == t && $2 == "transfer" { print $3 }' "${NC_PRICES}" | sort -n | head -n 1)}
    dns_p_price TRANSFER "${1}" "${DNS_TRANSFER_YEARS:-1}" || return 1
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
