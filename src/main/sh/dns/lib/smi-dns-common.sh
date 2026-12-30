# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>

DNS_COMMAND=${0##*/}

dns_fail() {
    echo "${DNS_COMMAND}: ${*}" >&2
    exit 1
}

dns_error() {
    echo "${DNS_COMMAND}: ${*}" >&2
    exit 2
}

dns_note() {
    echo "${DNS_COMMAND}: ${*}" >&2
}

dns_option() {
    case "${1}" in
        p) SMI_DNS_PROVIDER=${2} ;;
        e) SMI_DNS_ENV=${2} ;;
        *) return 1 ;;
    esac
}

dns_number() {
    case "${2}" in
        '' | *[!0-9]*) dns_fail "${1} is not a whole number: ${2}" ;;
    esac
}

# The check of a provider can say free for a while after we have registered a name; the account knows.
dns_check_free_ours() {
    cp "${DNS_WORK}/check" "${DNS_WORK}/checked"
    while read -r DNS_NAME DNS_STATE DNS_REST; do
        [ "${DNS_STATE}" = free ] || continue
        dns_p_owned "${DNS_NAME}"
        case "${?}" in
            0) sed -i "s/^$(dns_re "${DNS_NAME}") free .*/${DNS_NAME} ours - - -/" "${DNS_WORK}/check" ;;
            1) ;;
            *)
                sed -i "/^$(dns_re "${DNS_NAME}") /d" "${DNS_WORK}/check"
                dns_add "${DNS_NAME}" error - - "not known whether it is in the account: ${DNS_WHY}" ;;
        esac
    done < "${DNS_WORK}/checked"
}

dns_lower_lines() {
    tr 'A-Z' 'a-z'
}

dns_amount() {
    echo "${2}" | grep -Eq '^[0-9]+([.][0-9]+)?$' || dns_fail "${1} is not an amount: ${2}"
}

dns_tlds() {
    for DNS_NAME in "$@"; do
        case "${DNS_NAME#.}" in
            '' | *[!A-Za-z0-9.-]* | .* | *. | *..* | -*) dns_fail "Not a TLD: ${DNS_NAME}" ;;
        esac
    done
}

dns_tld_args() {
    for DNS_NAME in "$@"; do
        dns_lower "${DNS_NAME#.}"
        echo
    done
}

dns_setup() {
    dns_setup_base
    case "${SMI_DNS_PROVIDER:-}" in
        nc | namecheap) DNS_PROVIDER=namecheap ;;
        cf | cloudflare) DNS_PROVIDER=cloudflare ;;
        '') dns_fail "No provider: -p namecheap|cloudflare or SMI_DNS_PROVIDER" ;;
        *) dns_fail "Unknown provider: ${SMI_DNS_PROVIDER}" ;;
    esac
    . "${DNS_LIB}/smi-dns-${DNS_PROVIDER}.sh"
    dns_p_setup
}

dns_setup_base() {
    [ -z "${DNS_WORK:-}" ] || return 0
    DNS_ENV=${SMI_DNS_ENV:-live}
    case "${DNS_ENV}" in
        live | sandbox | emulator) ;;
        *) dns_fail "Unknown environment: ${DNS_ENV}, live, sandbox or emulator" ;;
    esac
    DNS_EMULATOR_HOST=${SMI_DNS_EMULATOR_HOST:-127.0.0.1}
    DNS_TIMEOUT=${SMI_DNS_TIMEOUT:-60}
    DNS_WAIT=${SMI_DNS_WAIT:-5}
    DNS_WAIT_MAX=${SMI_DNS_WAIT_MAX:-600}
    dns_number SMI_DNS_TIMEOUT "${DNS_TIMEOUT}"
    dns_number SMI_DNS_WAIT "${DNS_WAIT}"
    dns_number SMI_DNS_WAIT_MAX "${DNS_WAIT_MAX}"
    command -v curl > /dev/null 2>&1 || dns_fail "Missing command: curl"
    umask 077
    DNS_WORK=$(mktemp -d) || exit 1
    trap 'rm -rf "${DNS_WORK}"' EXIT
    trap 'exit 1' HUP INT TERM
    : > "${DNS_WORK}/check"
    DNS_CURL_CONFIG=
}

dns_names() {
    for DNS_NAME in "$@"; do
        case "${DNS_NAME}" in
            *[!A-Za-z0-9.-]*) dns_fail "Not a domain name, international names in Punycode: ${DNS_NAME}" ;;
            *.*.) dns_fail "Not a domain name: ${DNS_NAME}" ;;
            .* | *. | *..* | *.-* | *-.* | -*) dns_fail "Not a domain name: ${DNS_NAME}" ;;
            *.*) ;;
            *) dns_fail "Not a domain name: ${DNS_NAME}" ;;
        esac
    done
}

dns_lower() {
    printf '%s' "${1}" | tr 'A-Z' 'a-z'
}

dns_config_value() {
    printf '%s' "${1}" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

dns_http() {
    DNS_METHOD=${1}
    DNS_URL=${2}
    shift 2
    : > "${DNS_WORK}/headers"
    : > "${DNS_WORK}/body"
    DNS_CODE=$(printf '%s\n' "${DNS_CURL_CONFIG}" | curl -sS -K - --max-time "${DNS_TIMEOUT}" -X "${DNS_METHOD}" \
        -D "${DNS_WORK}/headers" -o "${DNS_WORK}/body" -w '%{http_code}' "$@" "${DNS_URL}" 2> "${DNS_WORK}/curl.err")
    DNS_CURL_EXIT=${?}
    case "${DNS_CODE}" in [1-5][0-9][0-9]) return 0 ;; esac
    DNS_CODE=000
    return 1
}

dns_read() {
    DNS_TRY=1
    while :; do
        if dns_http "$@"; then
            case "${DNS_CODE}" in 5??) ;; *) return 0 ;; esac
        fi
        [ "${DNS_TRY}" -lt 3 ] || return 0
        sleep "${DNS_TRY}"
        DNS_TRY=$((DNS_TRY + 1))
    done
}

dns_not_sent() {
    case "${DNS_CURL_EXIT}" in 5 | 6 | 7 | 35 | 60) return 0 ;; esac
    return 1
}

dns_why_http() {
    case "${DNS_CODE}" in
        000) echo "no answer from ${DNS_URL}: $(tr -d '\r' < "${DNS_WORK}/curl.err" | tail -n 1)" ;;
        405 | 429)
            DNS_RETRY_AFTER=$(sed -n 's/^[Rr]etry-[Aa]fter:[[:space:]]*\([0-9]*\).*/\1/p' "${DNS_WORK}/headers" | head -n 1)
            echo "rate limited, HTTP ${DNS_CODE} from ${DNS_URL}${DNS_RETRY_AFTER:+, retry after ${DNS_RETRY_AFTER} s}" ;;
        *) echo "HTTP ${DNS_CODE} from ${DNS_URL}" ;;
    esac
}

dns_add() {
    printf '%s %s %s %s %s\n' "${1}" "${2}" "${3:--}" "${4:--}" "${5:--}" >> "${DNS_WORK}/check"
}

dns_check() {
    : > "${DNS_WORK}/check"
    DNS_BATCH=
    DNS_COUNT=0
    for DNS_NAME in "$@"; do
        DNS_BATCH="${DNS_BATCH} $(dns_lower "${DNS_NAME}")"
        DNS_COUNT=$((DNS_COUNT + 1))
        if [ "${DNS_COUNT}" -ge "${DNS_P_CHECK_MAX}" ]; then
            dns_check_batch ${DNS_BATCH}
            DNS_BATCH=
            DNS_COUNT=0
        fi
    done
    [ -z "${DNS_BATCH}" ] || dns_check_batch ${DNS_BATCH}
    cp "${DNS_WORK}/check" "${DNS_WORK}/checked"
    while read -r DNS_NAME DNS_STATE DNS_REST; do
        [ "${DNS_STATE}" = taken ] || continue
        dns_p_owned "${DNS_NAME}"
        case "${?}" in
            0) sed -i "s/^$(dns_re "${DNS_NAME}") taken /${DNS_NAME} ours /" "${DNS_WORK}/check" ;;
            1) ;;
            *)
                sed -i "/^$(dns_re "${DNS_NAME}") /d" "${DNS_WORK}/check"
                dns_add "${DNS_NAME}" error - - "taken, but not known whether by us: ${DNS_WHY}" ;;
        esac
    done < "${DNS_WORK}/checked"
}

dns_re() {
    printf '%s' "${1}" | sed 's/[.]/[.]/g'
}

dns_check_batch() {
    dns_p_check "$@" && return 0
    if [ "${#}" -eq 1 ]; then
        dns_add "${1}" error - - "${DNS_WHY}"
        return 0
    fi
    for DNS_ONE in "$@"; do
        dns_p_check "${DNS_ONE}" || dns_add "${DNS_ONE}" error - - "${DNS_WHY}"
    done
}

dns_state() {
    sed -n "s/^$(dns_re "${1}") \([a-z]*\) .*/\1/p" "${DNS_WORK}/check" | head -n 1
}

dns_line() {
    grep "^$(dns_re "${1}") " "${DNS_WORK}/check" | head -n 1
}

dns_owned_wait() {
    DNS_WAITED=0
    while [ "${DNS_WAITED}" -lt "${1}" ]; do
        sleep "${DNS_WAIT}"
        DNS_WAITED=$((DNS_WAITED + DNS_WAIT))
        dns_p_owned "${2}"
        [ "${?}" -ne 0 ] || return 0
    done
    return 1
}
