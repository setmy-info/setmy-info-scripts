# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>

lk_setup() {
    LK_SOURCES=${SMI_DNS_LOOKUP_SOURCES:-dns rdap whois}
    LK_BOOTSTRAP=${SMI_DNS_RDAP_BOOTSTRAP:-https://data.iana.org/rdap/dns.json}
    LK_CACHE=${SMI_DNS_RDAP_CACHE:-$(smi-home-location 2> /dev/null)/dns/rdap-dns.json}
    for LK_SOURCE in ${LK_SOURCES}; do
        case "${LK_SOURCE}" in
            dns) command -v dig > /dev/null 2>&1 || command -v nslookup > /dev/null 2>&1 \
                     || dns_fail "Missing command: dig or nslookup, of bind-utils" ;;
            rdap) command -v jq > /dev/null 2>&1 || dns_fail "Missing command: jq" ;;
            whois) command -v whois > /dev/null 2>&1 || dns_fail "Missing command: whois, of the whois package, or leave it out of SMI_DNS_LOOKUP_SOURCES" ;;
            *) dns_fail "Unknown lookup source in SMI_DNS_LOOKUP_SOURCES: ${LK_SOURCE}, dns, rdap or whois" ;;
        esac
    done
}

lk_get() {
    LK_SAVED=${DNS_CURL_CONFIG}
    DNS_CURL_CONFIG=
    dns_read GET "${1}" -H 'Accept: application/rdap+json, application/json'
    DNS_CURL_CONFIG=${LK_SAVED}
}

lk_dns() {
    if command -v dig > /dev/null 2>&1; then
        LK_OUT=$(dig +time=5 +tries=2 +noall +comments +answer ${SMI_DNS_RESOLVER:+@"${SMI_DNS_RESOLVER}"} "${1}" NS 2>&1)
        LK_STATUS=$(printf '%s\n' "${LK_OUT}" | sed -n 's/.*status: \([A-Z]*\).*/\1/p' | head -n 1)
        LK_NS=$(printf '%s\n' "${LK_OUT}" | awk '$4 == "NS" { print $5 }' | head -n 2 | paste -sd ' ' -)
    else
        LK_OUT=$(nslookup -type=NS "${1}" ${SMI_DNS_RESOLVER:+"${SMI_DNS_RESOLVER}"} 2>&1)
        LK_NS=$(printf '%s\n' "${LK_OUT}" | sed -n 's/.*nameserver = \(.*\)/\1/p' | head -n 2 | paste -sd ' ' -)
        case "${LK_OUT}" in
            *NXDOMAIN*) LK_STATUS=NXDOMAIN ;;
            *SERVFAIL* | *"timed out"* | *"no servers"*) LK_STATUS=SERVFAIL ;;
            *) LK_STATUS=NOERROR ;;
        esac
    fi
    case "${LK_STATUS}" in
        NOERROR)
            if [ -n "${LK_NS}" ]; then LK_WHY="delegated to ${LK_NS}"; else LK_WHY="the name exists in DNS"; fi
            return 0 ;;
        NXDOMAIN) LK_WHY="not in DNS"; return 1 ;;
    esac
    LK_WHY="DNS did not answer: ${LK_STATUS:-no status}"
    return 2
}

lk_rdap_base() {
    if [ -f "${LK_CACHE}" ] && [ -n "$(find "${LK_CACHE}" -mmin -1440 2> /dev/null)" ] && jq -e .services "${LK_CACHE}" > /dev/null 2>&1; then
        LK_FILE=${LK_CACHE}
    else
        lk_get "${LK_BOOTSTRAP}"
        [ "${DNS_CODE}" = 200 ] && jq -e .services "${DNS_WORK}/body" > /dev/null 2>&1 || return 1
        LK_FILE=${DNS_WORK}/rdap-dns.json
        cp "${DNS_WORK}/body" "${LK_FILE}"
        mkdir -p "$(dirname "${LK_CACHE}")" 2> /dev/null && cp "${LK_FILE}" "${LK_CACHE}" 2> /dev/null
    fi
    LK_TLD=${1#*.}
    while :; do
        LK_BASE=$(jq -r --arg t "${LK_TLD}" '[.services[] | select(.[0] | index($t)) | .[1][]] | (map(select(startswith("https://"))) + .)[0] // empty' "${LK_FILE}")
        [ -n "${LK_BASE}" ] && return 0
        case "${LK_TLD}" in *.*) LK_TLD=${LK_TLD#*.} ;; *) return 1 ;; esac
    done
}

lk_rdap() {
    lk_rdap_base "${1}" || { LK_WHY="no RDAP server of .${1##*.}"; return 2; }
    lk_get "${LK_BASE%/}/domain/${1}"
    case "${DNS_CODE}" in
        200)
            if jq -e '.objectClassName == "domain" or .ldhName != null' "${DNS_WORK}/body" > /dev/null 2>&1; then
                LK_WHY="RDAP record at ${LK_BASE%/}"
                return 0
            fi ;;
        404) LK_WHY="not found at RDAP ${LK_BASE%/}"; return 1 ;;
    esac
    LK_WHY="RDAP answered HTTP ${DNS_CODE} from ${LK_BASE%/}"
    return 2
}

lk_whois() {
    LK_OUT=$(timeout "${DNS_TIMEOUT}" whois "${1}" 2>&1) || [ -n "${LK_OUT}" ] || { LK_WHY="whois did not answer"; return 2; }
    if printf '%s\n' "${LK_OUT}" | grep -Eiq '^[[:space:]]*(no match|not found|no data found|no entries found|no object found|domain not found|status:[[:space:]]*(free|available))|is available for registration|^%* *no match'; then
        LK_WHY="whois: no such domain"
        return 1
    fi
    if printf '%s\n' "${LK_OUT}" | grep -Eiq '^[[:space:]]*(domain name|domain|registrar|creation date|created|registered|status):[[:space:]]*[^[:space:]]'; then
        LK_WHY="whois record"
        return 0
    fi
    LK_WHY="whois answer not understood"
    return 2
}

dns_lookup() {
    LK_STATE=unknown
    LK_SOURCE=-
    LK_NOTE=
    LK_FREE=
    LK_FREE_NOTE=
    LK_UNKNOWN_NOTE=
    for LK_SOURCE in ${LK_SOURCES}; do
        case "${LK_SOURCE}" in
            dns) lk_dns "${1}" ;;
            rdap) lk_rdap "${1}" ;;
            whois) lk_whois "${1}" ;;
        esac
        case "${?}" in
            0) LK_STATE=registered; LK_NOTE=${LK_WHY}; return 0 ;;
            1) LK_FREE="${LK_FREE:+${LK_FREE},}${LK_SOURCE}"; LK_FREE_NOTE="${LK_FREE_NOTE:+${LK_FREE_NOTE}; }${LK_WHY}" ;;
            *) LK_UNKNOWN_NOTE="${LK_UNKNOWN_NOTE:+${LK_UNKNOWN_NOTE}; }${LK_WHY}" ;;
        esac
    done
    if [ -n "${LK_FREE}" ]; then
        LK_STATE=free
        LK_SOURCE=${LK_FREE}
        LK_NOTE="${LK_FREE_NOTE}${LK_UNKNOWN_NOTE:+; not answered: ${LK_UNKNOWN_NOTE}}"
        return 1
    fi
    LK_SOURCE=-
    LK_NOTE=${LK_UNKNOWN_NOTE}
    return 2
}
