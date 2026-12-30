# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>

DNS_P_CHECK_MAX=20

dns_p_setup() {
    command -v jq > /dev/null 2>&1 || dns_fail "Missing command: jq"
    [ "${DNS_YEARS:-1}" -eq 1 ] || dns_fail "Cloudflare registers for one year, -Y ${DNS_YEARS} is not supported"
    CF_REGISTRAR=registrar
    case "${DNS_ENV}" in
        live) CF_API=https://api.cloudflare.com/client/v4 ;;
        sandbox) CF_API=https://api.cloudflare.com/client/v4; CF_REGISTRAR=registrar-sandbox ;;
        emulator)
            CF_API=http://${DNS_EMULATOR_HOST}:8601/client/v4
            CLOUDFLARE_API_TOKEN=${CLOUDFLARE_API_TOKEN:-emulator-api-token}
            CLOUDFLARE_ACCOUNT_ID=${CLOUDFLARE_ACCOUNT_ID:-0123456789abcdef0123456789abcdef} ;;
    esac
    CF_API=${CLOUDFLARE_API_URL:-${CF_API}}
    [ -n "${CLOUDFLARE_API_TOKEN:-}" ] || dns_fail "CLOUDFLARE_API_TOKEN is not set"
    [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ] || dns_fail "CLOUDFLARE_ACCOUNT_ID is not set"
    CF_REG=/accounts/${CLOUDFLARE_ACCOUNT_ID}/${CF_REGISTRAR}
    DNS_CURL_CONFIG="header = \"Authorization: Bearer $(dns_config_value "${CLOUDFLARE_API_TOKEN}")\"
header = \"Content-Type: application/json\""
}

cf_parse() {
    DNS_WHY=
    if jq -e 'type == "object"' "${DNS_WORK}/body" > /dev/null 2>&1; then
        case "${DNS_CODE}" in
            2??) [ "$(jq -r '.success' "${DNS_WORK}/body")" = true ] && return 0 ;;
        esac
        DNS_WHY=$(jq -r '[.errors[]? | "\(.code) \(.message)"] | join("; ")' "${DNS_WORK}/body")
        DNS_WHY="Cloudflare error ${DNS_WHY:-without a text}, $(dns_why_http)"
    else
        DNS_WHY=$(dns_why_http)
    fi
    return 1
}

cf_api() {
    CF_METHOD=${1}
    CF_PATH=${2}
    shift 2
    dns_read "${CF_METHOD}" "${CF_API}${CF_PATH}" "$@"
    cf_parse
}

cf_send() {
    CF_METHOD=${1}
    CF_PATH=${2}
    shift 2
    dns_http "${CF_METHOD}" "${CF_API}${CF_PATH}" "$@"
    cf_parse
}

cf_r() {
    jq -r "${1}" "${DNS_WORK}/body"
}

cf_json_names() {
    printf '%s\n' "$@" | jq -R . | jq -sc '{domains: .}'
}

dns_p_check() {
    cf_api POST "${CF_REG}/domain-check" --data "$(cf_json_names "$@")" || return 1
    cf_r '.result.domains[] | [.name, (if .registrable then "free" elif (.reason == "domain_premium" or .tier == "premium") then "premium"
        elif ((.reason // "") | startswith("extension_")) then "unsupported" else "taken" end),
        (.pricing.registration_cost // "-"), (.pricing.currency // "-"), (.reason // "-")] | join(" ")' > "${DNS_WORK}/rows"
    while read -r CF_NAME CF_STATE CF_PRICE CF_CURRENCY CF_REASON; do
        dns_add "$(dns_lower "${CF_NAME}")" "${CF_STATE}" "${CF_PRICE}" "${CF_CURRENCY}" "${CF_REASON}"
    done < "${DNS_WORK}/rows"
}

dns_p_years() {
    DNS_NAME_YEARS=1
    DNS_MIN_YEARS=1
    DNS_MAX_YEARS=1
}

dns_p_ready() {
    return 0
}

dns_p_balance() {
    DNS_WHY="Cloudflare has no balance, it charges the payment method of the account"
    return 1
}

dns_p_renewal() {
    cf_api POST "${CF_REG}/domain-check" --data "$(cf_json_names "${1}")" || return 1
    DNS_RENEWAL=$(cf_r '.result.domains[0].pricing.renewal_cost // empty')
}

cf_extensions() {
    [ "${#}" -gt 0 ] || { DNS_WHY="Cloudflare has no list of its TLDs: name the TLDs to ask about"; return 1; }
    : > "${DNS_WORK}/extensions"
    dns_tld_args "$@" | sed 's/^/smi-7f3k9q2x./' > "${DNS_WORK}/probes"
    while [ -s "${DNS_WORK}/probes" ]; do
        cf_api POST "${CF_REG}/domain-check" --data "$(cf_json_names $(head -n "${DNS_P_CHECK_MAX}" "${DNS_WORK}/probes"))" || return 1
        cf_r '.result.domains[] | [(.name | sub("^smi-7f3k9q2x[.]"; "")),
            (if ((.reason // "") | startswith("extension_")) then "no" else "yes" end),
            (.pricing.registration_cost // "-"), (.pricing.renewal_cost // "-"), (.pricing.currency // "-")] | join(" ")' >> "${DNS_WORK}/extensions"
        sed -i "1,${DNS_P_CHECK_MAX}d" "${DNS_WORK}/probes"
    done
}

dns_p_tlds() {
    cf_extensions "$@" || return 1
    awk '{ print $1, $2, ($2 == "yes" ? "1 1" : "- -"), "-" }' "${DNS_WORK}/extensions"
}

dns_p_prices() {
    cf_extensions "$@" || return 1
    awk '{ print $1, ($2 == "yes" ? 1 : "-"), $3, $4, "-", $5 }' "${DNS_WORK}/extensions"
}

cf_domains() {
    jq -r --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1}"' | [.domain_name,
        (if (.expires_at // "9") < $now then "expired" else (.status // "-") end), ((.created_at // "-")[0:10]), ((.expires_at // "-")[0:10]),
        (if .locked then "yes" else "no" end), (if .auto_renew then "yes" else "no" end)] | join(" ")' "${DNS_WORK}/body"
}

dns_p_list() {
    CF_CURSOR=
    while :; do
        cf_api GET "${CF_REG}/registrations?per_page=50&sort_by=name${CF_CURSOR:+&cursor=${CF_CURSOR}}" || return 1
        cf_domains '.result[]'
        CF_CURSOR=$(cf_r '.result_info.cursor // empty | @uri')
        [ -n "${CF_CURSOR}" ] || return 0
    done
}

dns_p_info() {
    dns_p_owned "${1}" || return "${?}"
    cf_domains .result > "${DNS_WORK}/domain"
    cf_api GET "/zones?name=${1}" || return 2
    [ "$(cf_r '.result[0].status // empty')" = active ] && DNS_OWN=yes || DNS_OWN=no
    DNS_SERVERS=$(cf_r '(.result[0].name_servers // []) | join(" ")')
}

dns_p_order() {
    if ! cf_api GET "${CF_REG}/registrations/${1}/registration-status"; then
        [ "${DNS_CODE}" = 404 ] && return 3
        return 5
    fi
    cf_follow "${CF_REG}/registrations/${1}/registration-status" "${DNS_WAIT_MAX}"
}

dns_p_owned() {
    cf_api GET "${CF_REG}/registrations/${1}" && return 0
    [ "${DNS_CODE}" = 404 ] && return 1
    return 2
}

dns_p_funds() {
    return 0
}

dns_p_price() {
    DNS_PRICE=$(dns_line "${2}" | cut -d ' ' -f 3)
    DNS_CURRENCY=$(dns_line "${2}" | cut -d ' ' -f 4)
}

cf_follow() {
    CF_SELF=${1}
    CF_LIMIT=${2}
    CF_WAITED=0
    while :; do
        CF_STATE=$(cf_r '.result.state // empty')
        case "${CF_STATE}" in
            succeeded) return 0 ;;
            failed) DNS_WHY="Cloudflare: $(cf_r '.result.error | "\(.code // "failed") \(.message // "")"')"; return 2 ;;
            action_required) DNS_WHY="Cloudflare needs an action of the account owner, see the dashboard: state action_required"; return 5 ;;
        esac
        [ "${CF_WAITED}" -lt "${CF_LIMIT}" ] || { DNS_WHY="not finished after ${CF_LIMIT} s, state ${CF_STATE:-unknown}"; return 5; }
        sleep "${DNS_WAIT}"
        CF_WAITED=$((CF_WAITED + DNS_WAIT))
        cf_api GET "${CF_SELF}" || { DNS_WHY="state unknown: ${DNS_WHY}"; return 5; }
    done
}

dns_p_register() {
    cf_send POST "${CF_REG}/registrations" --data "$(jq -nc --arg d "${1}" '{domain_name: $d}')"
    CF_RESULT=${?}
    if [ "${CF_RESULT}" -eq 0 ]; then
        cf_follow "$(cf_r '.result.links.self // empty' | sed "s|^${CF_API}||")" "${DNS_WAIT_MAX}"
        return ${?}
    fi
    case "${DNS_CODE}" in
        000) dns_not_sent && return 9; return 6 ;;
        5?? | 2??) return 6 ;;
        400 | 409 | 422) case "${DNS_WHY}" in *domain_unavailable*) return 3 ;; esac; return 2 ;;
        402) return 2 ;;
    esac
    return 9
}

cf_zone() {
    cf_api GET "/zones?name=${1}" || return 1
    CF_ZONE=$(cf_r '.result[0].id // empty')
    CF_ZONE_STATUS=$(cf_r '.result[0].status // empty')
    [ -n "${CF_ZONE}" ] || { DNS_WHY="no zone ${1} in the account"; return 3; }
    [ "${CF_ZONE_STATUS}" = active ] || dns_note "zone ${1} is ${CF_ZONE_STATUS}: its nameservers are not changed to Cloudflare's yet"
}

cf_host() {
    case "${2}" in
        "${1}") echo @ ;;
        *."${1}") echo "${2%."${1}"}" ;;
        *) echo "${2}" ;;
    esac
}

cf_fqdn() {
    case "${2}" in
        @ | '') echo "${1}" ;;
        *) echo "${2}.${1}" ;;
    esac
}

dns_p_records() {
    cf_zone "${1}" || return 1
    cf_api GET "/zones/${CF_ZONE}/dns_records?per_page=5000" || return 1
    cf_r '.result[] | [.name, .type, .content, (.ttl | tostring), (if .type == "MX" then (.priority | tostring) else "-" end)] | @tsv' |
        while IFS='	' read -r CF_N CF_T CF_V CF_L CF_M; do
            printf '%s\t%s\t%s\t%s\t%s\n' "$(cf_host "${1}" "${CF_N}")" "${CF_T}" "${CF_V}" "${CF_L}" "${CF_M}"
        done
}

dns_p_point() {
    cf_zone "${1}" || return 1
    CF_NAME=$(cf_fqdn "${1}" "${2}")
    cf_api GET "/zones/${CF_ZONE}/dns_records?type=${3}&name=${CF_NAME}&per_page=5000" || return 1
    CF_IDS=$(cf_r '.result[].id')
    CF_COUNT=$(cf_r '.result | length')
    if [ "${CF_COUNT}" -eq 1 ] && [ "$(cf_r '.result[0].content')" = "${4}" ] \
        && { [ -z "${5}" ] || [ "$(cf_r '.result[0].ttl')" = "${5}" ]; }; then
        DNS_RESULT=unchanged
        return 0
    fi
    CF_BODY=$(jq -nc --arg t "${3}" --arg n "${CF_NAME}" --arg c "${4}" --arg l "${5:-1}" --arg m "${6:--}" \
        '{type: $t, name: $n, content: $c, ttl: ($l | tonumber), proxied: false} + (if $m == "-" then {} else {priority: ($m | tonumber)} end)')
    CF_FIRST=
    for CF_ID in ${CF_IDS}; do
        if [ -z "${CF_FIRST}" ]; then
            CF_FIRST=${CF_ID}
            cf_send PATCH "/zones/${CF_ZONE}/dns_records/${CF_ID}" --data "${CF_BODY}" || return 1
        else
            cf_send DELETE "/zones/${CF_ZONE}/dns_records/${CF_ID}" || return 1
        fi
    done
    [ -n "${CF_FIRST}" ] || cf_send POST "/zones/${CF_ZONE}/dns_records" --data "${CF_BODY}" || return 1
    DNS_RESULT=set
}

dns_p_transfer_check() {
    jq -nc --arg d "${1}" --arg c "$(printf '%s' "${3}" | base64 | tr -d '\n')" '{domains: [{domain_name: $d, auth_code: $c}]}' > "${DNS_WORK}/transfer.json"
    cf_api POST "${CF_REG}/domain-transfer-check" --data "@${DNS_WORK}/transfer.json" || return 1
    CF_T=$(jq -r --arg d "${1}" '.result.domains[$d] // {} | "\(.transferable) \(.pricing.transfer_cost // "-") \(.pricing.currency // "-") \((.reasons // []) | join(", "))"' "${DNS_WORK}/body")
    read -r CF_OK DNS_PRICE DNS_CURRENCY CF_REASONS << EOF
${CF_T}
EOF
    [ "${CF_OK}" = true ] || { DNS_WHY="Cloudflare: ${1} is not transferable: ${CF_REASONS:-no reason given}"; return 1; }
}

dns_p_transfer_start() {
    cf_zone "${1}"
    case "${?}" in
        0) ;;
        3)
            dns_note "making the zone ${1}, which a transfer to Cloudflare needs"
            cf_send POST /zones --data "$(jq -nc --arg n "${1}" --arg a "${CLOUDFLARE_ACCOUNT_ID}" '{name: $n, account: {id: $a}}')" || return 1 ;;
        *) return 1 ;;
    esac
    jq -nc --arg c "$(printf '%s' "${3}" | base64 | tr -d '\n')" '{auth_code: $c}' > "${DNS_WORK}/transfer.json"
    cf_send POST "${CF_REG}/registrations/${1}/transfer-in" --data "@${DNS_WORK}/transfer.json" || return 1
    DNS_TRANSFER=${1}
}

dns_p_own_dns() {
    cf_zone "${1}"
}

dns_p_transfer_find() {
    DNS_TRANSFER=${1}
}

dns_p_transfer_status() {
    cf_api GET "${CF_REG}/registrations/${DNS_TRANSFER}/transfer-in-status" || return 1
    CF_STATE=$(cf_r '.result.state // empty')
    DNS_TTEXT=$(cf_r '[.result.state, .result.context.transfer_status, .result.error.code, .result.error.message] | map(select(. != null and . != "")) | reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end) | join(" ")')
    case "${CF_STATE}" in
        succeeded) DNS_TSTATE=done ;;
        failed) DNS_TSTATE=failed ;;
        *) DNS_TSTATE=waiting ;;
    esac
}
