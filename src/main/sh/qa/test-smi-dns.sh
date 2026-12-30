#!/bin/sh

# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>
# QA of smi-dns against running emulators of the project emulators, both providers, the cases of its
# docs/client-test-cases.md: sh src/main/sh/qa/test-smi-dns.sh [namecheap|cloudflare]
# The emulators are reset before every case: do not run it against emulators somebody else uses.

set -u
QA_DIR=$(cd "$(dirname "${0}")" && pwd)
BIN_DIR=$(cd "${QA_DIR}/../dns/bin" && pwd)
HOST=${SMI_DNS_EMULATOR_HOST:-127.0.0.1}
T=$(mktemp -d)
trap 'rm -rf "${T}"' EXIT
FAILED=0
COUNT=0
J='content-type: application/json'
export SMI_DNS_ENV=emulator SMI_DNS_WAIT=1
unset SMI_DNS_TIMEOUT SMI_DNS_WAIT_MAX SMI_DNS_AUTH_CODE SMI_DNS_CONTACTS NAMECHEAP_API_URL CLOUDFLARE_API_URL \
    NAMECHEAP_API_USER NAMECHEAP_API_KEY NAMECHEAP_USER_NAME NAMECHEAP_CLIENT_IP CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID

run() {
    ID=${1}
    WANT=${2}
    PATTERN=${3}
    shift 3
    COUNT=$((COUNT + 1))
    "$@" > "${T}/out" 2>&1
    GOT=${?}
    if [ "${GOT}" != "${WANT}" ]; then
        echo "FAIL ${P} ${ID}: exit ${GOT}, expected ${WANT}"; sed 's/^/     /' "${T}/out"; FAILED=1
    elif [ -n "${PATTERN}" ] && ! grep -Eq -- "${PATTERN}" "${T}/out"; then
        echo "FAIL ${P} ${ID}: no '${PATTERN}'"; sed 's/^/     /' "${T}/out"; FAILED=1
    else
        echo "ok   ${P} ${ID}"
    fi
}

hits() {
    curl -s "${E}/cases" | jq -r --arg n "${1}" '.cases[] | select(.name == $n) | .hits'
}

same() {
    COUNT=$((COUNT + 1))
    if [ "${2}" = "${3}" ]; then echo "ok   ${P} ${1}"; else echo "FAIL ${P} ${1}: expected ${2}, got ${3}"; FAILED=1; fi
}

reset() {
    curl -fsS -X POST "${E}/reset" > /dev/null
}

case_on() {
    curl -fsS -X PUT "${E}/cases/${1}" -H "${J}" -d "${2:-{\"enabled\": true\}}" > /dev/null
}

for P in ${1:-namecheap cloudflare}; do
    case "${P}" in
        namecheap) PORT=8600; CHECK=domains.check; REGISTER=domains.create ;;
        cloudflare) PORT=8601; CHECK=domain-check; REGISTER=registrar.register ;;
        *) echo "Not a provider: ${P}" >&2; exit 1 ;;
    esac
    E=http://${HOST}:${PORT}/_emulator
    curl -fsS "http://${HOST}:${PORT}/actuator/health" > /dev/null || { echo "The ${P} emulator does not answer on ${HOST}:${PORT}" >&2; exit 1; }
    export SMI_DNS_PROVIDER=${P}
    D=${BIN_DIR}/smi-dns

    reset; run C1 0 '^qa-free.com free [0-9.]+ USD' "${D}" check qa-free.com
    reset; run C2 3 '^qa-site.com ours' "${D}" check qa-site.com
    reset; run C3 3 '^taken-shop.com taken' "${D}" check example.com taken-shop.com
    reset; run C4 3 '^premium-shop.com premium' "${D}" check premium-shop.com
    reset; run C5 3 '^shop.nosuchtld unsupported' "${D}" check shop.nosuchtld
    run C5-others 3 '^qa-free.com free [0-9.]+ USD' "${D}" check shop.nosuchtld qa-free.com
    reset; run C6 2 '^qa-check-error.com error' "${D}" check qa-check-error.com qa-free.com
    run C6-others 2 '^qa-free.com free' "${D}" check qa-check-error.com qa-free.com
    reset; run C7 0 '^c7-55.com free' "${D}" check $(seq -f 'c7-%02g.com' 1 55)

    reset; run R1-confirm 4 'run again with -y' "${D}" register qa-free.com
    run R1-not-ordered 0 '^qa-free.com free' "${D}" check qa-free.com
    run R1 0 '^qa-free.com registered' "${D}" register -y qa-free.com
    run R1-in-account 3 '^qa-free.com ours' "${D}" check qa-free.com
    reset; run R2 0 '^qa-free.com registered' "${D}" register -y qa-taken-meanwhile.com qa-free.com
    reset; run R3 2 'qa-no-funds.com|funds|Payment' "${D}" register -y qa-no-funds.com qa-free.com
    run R3-no-next 0 '^qa-free.com free' "${D}" check qa-free.com
    same R3-orders 1 "$(hits register-no-funds)"
    reset; run R4 2 '' "${D}" register -y qa-register-error.com
    reset; run R5 0 '^qa-retry.com registered' "${D}" register -y qa-retry.com
    same R5-orders 2 "$(hits register-retry)"
    reset; run R6 0 '^qa-slow.com registered' "${D}" register -y qa-slow.com
    same R6-orders 1 "$(hits register-slow)"
    if [ "${P}" = cloudflare ]; then
        reset; run R7 5 'action_required' "${D}" register -y qa-action-required.com
        reset; run R8 5 'not finished' "${D}" register -y -w 3 qa-stuck.com
    fi
    reset; run R10 3 'premium name' "${D}" register -y premium-shop.com

    reset; run D1 0 '^@	A	192.0.2.10' "${D}" records qa-site.com
    reset; run D2 0 'has no records' "${D}" records qa-no-ip.com
    reset; run D3 0 '^@ A 192.0.2.10 set' "${D}" point qa-no-ip.com 192.0.2.10
    run D3-read 0 '^@	A	192.0.2.10' "${D}" records qa-no-ip.com
    reset; run D4 0 'set' "${D}" point qa-other-ip.com 192.0.2.10
    "${D}" records qa-other-ip.com > "${T}/records"
    same D4-one-A 1 "$(grep -c '^@	A	' "${T}/records")"
    reset; run D5 0 '^api A 192.0.2.10 set' "${D}" point -n api qa-site.com 192.0.2.10
    "${D}" records qa-site.com > "${T}/records"
    same D5-kept 3 "$(cut -f 1,2 "${T}/records" | grep -cE '^(@	A|www	CNAME|api	A)$')"
    if [ "${P}" = namecheap ]; then
        reset; run D-parking 0 '^qa-free.com registered' "${D}" register -y qa-free.com
        "${D}" point qa-free.com 192.0.2.10 > /dev/null 2>&1
        "${D}" point -n www qa-free.com 192.0.2.10 > /dev/null 2>&1
        "${D}" records qa-free.com > "${T}/records"
        same D-parking-gone '@ A,www A' "$(cut -f 1,2 "${T}/records" | tr '\t' ' ' | sort | paste -sd , -)"
        run D-parking-same 0 'unchanged' "${D}" point qa-free.com 192.0.2.10
        run D-alias 0 '^www CNAME .* set' "${D}" point -n www -t CNAME qa-free.com qa-free.com
        "${D}" records qa-free.com > "${T}/records"
        same D-alias-only 1 "$(grep -c '^www	' "${T}/records")"
        run D-alias-same 0 'unchanged' "${D}" point -n www -t CNAME qa-free.com qa-free.com
        case_on check-stale '{"when": {"operation": "domains.check"}, "then": {"http": {"status": 200, "contentType": "text/xml", "body": "<ApiResponse Status=\"OK\"><DomainCheckResult Domain=\"qa-free.com\" Available=\"true\" ErrorNo=\"0\" IsPremiumName=\"false\"/></ApiResponse>"}}}'
        run R14-stale 0 '^qa-free.com ours' "${D}" register -y qa-free.com
        run R14-quote 3 '^state ours' "${D}" quote qa-free.com
        same R14-orders 0 "$(curl -s "${E}/cases" | jq '[.cases[] | select(.name | startswith("register-")) | .hits] | add')"
        reset
        run R13-quote 2 'us needs more registrant data' "${D}" quote my-shop.us
        run R13 2 'us needs more registrant data' "${D}" register -y my-shop.us
        printf '%s\n' FirstName=Jane LastName=Doe 'Address1=Main 1' City=Tallinn StateProvince=Harju PostalCode=10111 \
            Country=EE Phone=+372.5551234 EmailAddress=jane@example.com us:RegistrantNexus=C11 us:RegistrantPurpose=P1 > "${T}/contacts"
        run R13-data 0 '^my-shop.us registered' env SMI_DNS_CONTACTS="${T}/contacts" "${D}" register -y my-shop.us
        reset; "${D}" point -n api qa-site.com 192.0.2.10 > /dev/null 2>&1
    fi
    run D6 0 'unchanged' "${D}" point -n api qa-site.com 192.0.2.10
    reset; run D7 2 '' "${D}" point qa-no-ip.com 203.0.113.66
    reset; run D8 2 '' "${D}" point qa-dns-error.com 192.0.2.10
    if [ "${P}" = namecheap ]; then
        reset; run D9 2 '2030288|DNS servers' "${D}" records qa-other-dns.com
    else
        reset; run D10 0 'pending' "${D}" records qa-pending-zone.com
    fi
    reset; run D-txt 0 'set' "${D}" point -t TXT qa-site.com 'v=spf1 include:example.com ~all'
    "${D}" point -n api qa-site.com 192.0.2.11 > /dev/null 2>&1
    run D-txt-kept 0 'v=spf1 include:example.com ~all' "${D}" records qa-site.com
    reset; run D-mx 0 '^@ MX mail.example.com set' "${D}" point -t MX -m 10 qa-site.com mail.example.com
    run D-mx-read 0 '^@	MX	mail.example.com[.]?	[0-9]+	10' "${D}" records qa-site.com
    run D-bad-ip 1 'Not an IPv4 address' "${D}" point qa-no-ip.com 192.0.2.300

    reset; run T-no-code 1 'SMI_DNS_AUTH_CODE' "${D}" transfer customer-site.com
    run T1-confirm 4 'transferable' env SMI_DNS_AUTH_CODE=EPP-customer-1 "${D}" transfer customer-site.com
    run T1 0 '^customer-site.com transferred' env SMI_DNS_AUTH_CODE=EPP-customer-1 "${D}" transfer -y -w 60 customer-site.com
    if [ "${P}" = namecheap ]; then
        run T9-old-dns 2 '' "${D}" point customer-site.com 192.0.2.10
        run T9 0 'set' "${D}" point -D customer-site.com 192.0.2.10
    else
        run T9 0 'set' "${D}" point customer-site.com 192.0.2.10
    fi
    reset; run T2 2 'failed|not transferable' env SMI_DNS_AUTH_CODE=wrong "${D}" transfer -y -w 60 customer-site.com
    reset; run T3 2 'locked' env SMI_DNS_AUTH_CODE=EPP-locked-1 "${D}" transfer -y -w 60 locked-site.com
    reset; run T5 5 'goes on' env SMI_DNS_AUTH_CODE=EPP-qa-1 "${D}" transfer -y -w 12 qa-transfer-stuck.com
    run T5-follow 5 'transferring' "${D}" transfer -f -w 2 qa-transfer-stuck.com
    reset; run T6 2 'failed' env SMI_DNS_AUTH_CODE=EPP-qa-1 "${D}" transfer -y -w 60 qa-transfer-rejected.com
    reset; run T7 2 'not registered' env SMI_DNS_AUTH_CODE=x "${D}" transfer -y qa-free.com
    reset; run T8 0 '^qa-site.com ours' env SMI_DNS_AUTH_CODE=x "${D}" transfer -y qa-site.com

    reset; run P1 2 'error' env NAMECHEAP_API_KEY=wrong CLOUDFLARE_API_TOKEN=wrong "${D}" check qa-free.com
    same P1-no-secret 0 "$(grep -c wrong "${T}/out")"
    run P2 1 'is not set' env SMI_DNS_ENV=live "${D}" check qa-free.com
    [ "${P}" != namecheap ] || { reset; run P3 2 '1011150|IP' env NAMECHEAP_CLIENT_IP=203.0.113.99 "${D}" check qa-free.com; }
    reset; case_on rate-limit; run P4 2 'rate limited' "${D}" check qa-free.com
    reset; case_on provider-down; run P5 2 'HTTP 503' "${D}" check qa-free.com
    reset; case_on provider-slow; run P6 2 'no answer' env SMI_DNS_TIMEOUT=2 "${D}" check qa-free.com
    reset; case_on every-registration-refused; run P7 2 '' "${D}" register -y qa-free.com my-p7-shop.com
    run P7-nothing 0 'my-p7-shop.com free' "${D}" check qa-free.com my-p7-shop.com
    reset; curl -fsS -X POST "${E}/faults" -H "${J}" -d "{\"match\": \"${CHECK}\", \"status\": 500, \"times\": 1}" > /dev/null
    run P8 0 '^qa-free.com free' "${D}" check qa-free.com
    run P9 2 'no answer from http://127.0.0.2' env SMI_DNS_EMULATOR_HOST=127.0.0.2 "${D}" check qa-free.com

    reset; run M1-quote 0 '^state free' "${D}" quote qa-free.com
    TOTAL=$(sed -n 's/^total //p' "${T}/out")
    run M1-total 0 "^qa-free.com free ${TOTAL} USD" "${D}" check qa-free.com
    run M2-within 0 "^qa-free.com registered ${TOTAL} USD" "${D}" register -y -M "${TOTAL}" qa-free.com
    run M2-info 0 '^expires 20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]' "${D}" info qa-free.com
    run M2-list 0 '^qa-free.com active 20' "${D}" list
    run M2-follow 0 '^qa-free.com registered' "${D}" register -f qa-free.com
    run M2-quote-ours 3 '^state ours' "${D}" quote qa-free.com
    reset; run M3-over 3 'more than 1.00' "${D}" register -y -M 1.00 qa-free.com
    run M3-nothing 0 '^qa-free.com free' "${D}" check qa-free.com
    run M3-bad 1 'not an amount' "${D}" register -y -M 1,00 qa-free.com
    reset; run M4-lost 0 '^qa-answer-lost.com registered' "${D}" register -y qa-answer-lost.com my-second-shop.com
    same M4-orders 1 "$(hits register-answer-lost)"
    run M4-second-free 0 '^my-second-shop.com free' "${D}" check my-second-shop.com
    reset; case_on register-retry "{\"times\": 9}"
    run M5-down 5 '^qa-retry.com unknown' "${D}" register -y -w 2 qa-retry.com my-second-shop.com
    same M5-orders 3 "$(hits register-retry)"
    run M5-follow 3 '^qa-retry.com not-registered' "${D}" register -f qa-retry.com
    reset; run M6-taken 3 '^state taken' "${D}" quote taken-shop.com
    run M6-premium 3 '^state premium' "${D}" quote premium-shop.com
    run M6-unchecked 2 'could not be checked' "${D}" quote qa-check-error.com
    run M7-info-not-ours 3 'not in the account' "${D}" info qa-free.com
    run M7-info-expired 0 '^status expired' "${D}" info qa-expired.com
    run M7-info-dns 0 '^nameservers [a-z]' "${D}" info qa-site.com
    run M8-tlds 0 '^com yes' "${D}" tlds com .net
    run M8-tlds-not-sold 3 '^nosuchtld no' "${D}" tlds com nosuchtld
    run M8-prices 0 '^com 1 [0-9]+[.][0-9][0-9] [0-9]+[.][0-9][0-9]' "${D}" prices com net
    run M8-prices-not-sold 3 '^nosuchtld -' "${D}" prices com nosuchtld
    run M8-bad-tld 1 'Not a TLD' "${D}" tlds 'c_m'
    if [ "${P}" = namecheap ]; then
        run M8-all 0 '^co.uk yes 1 10 no' "${D}" tlds
        run M8-all-prices 0 '^ai 2 79.98' "${D}" prices
        run M8-years 0 '^ai yes 2 10' "${D}" tlds com ai
        run M9-balance 0 '^1000.00 1000.00 USD' "${D}" balance
        run M10-least-years 0 '^my-shop.ai free 159.96 USD for 2 years' "${D}" check my-shop.ai
        run M10-one-year 2 '2 to 10 years' "${D}" quote -Y 1 my-shop.ai
        run M10-one-year-order 2 '2 to 10 years' "${D}" register -y -Y 1 my-shop.ai
        run M10 0 '^my-shop.ai registered 159.96 USD' "${D}" register -y my-shop.ai
        run M10-balance 0 '^840.04' "${D}" balance
        run M11-second 0 '^my-second.ai registered' "${D}" register -y my-second.ai
        run M11-no-money 2 '^affordable no' "${D}" quote -Y 10 my-other-shop.ai
        reset; run M12-years 0 '^total 28.36' "${D}" quote -Y 2 qa-free.com
        run M12 0 '^qa-free.com registered 28.36 USD' "${D}" register -y -Y 2 qa-free.com
        run M12-order 0 'order [0-9]+, transaction [0-9]+' "${D}" register -y my-third-shop.com
    else
        run M8-all 2 'name the TLDs' "${D}" tlds
        run M8-dashboard 3 '^shop.us unsupported' "${D}" check shop.us
        run M9-balance 2 'no balance' "${D}" balance
        run M10-years 1 'one year' "${D}" quote -Y 2 qa-free.com
        run M11-action 5 'pending' "${D}" register -y qa-action-required.com
        run M11-follow 5 '^qa-action-required.com pending' "${D}" register -f qa-action-required.com
        reset; run M12-failed 2 '' "${D}" register -y qa-register-error.com
        run M12-follow 2 'not-registered' "${D}" register -f qa-register-error.com
    fi

    reset; run W1 0 '^qa-free.com registered' "${D}" register -y taken-shop.com qa-free.com my-second-shop.com
    run W1-second-free 0 '^my-second-shop.com free' "${D}" check my-second-shop.com
    run W5 0 '^qa-free.com ours' "${D}" register -y taken-shop.com qa-free.com my-second-shop.com
    run W5-second-free 0 '^my-second-shop.com free' "${D}" check my-second-shop.com
    reset; run W3 3 'no name of the list is free' "${D}" register -y taken-1.com taken-2.com
    reset; run W4 2 'could not be checked' "${D}" register -y qa-check-error.com qa-free.com
    reset; case_on register-slow "{\"when\": {\"operation\": \"${REGISTER}\"}}"
    run W7 5 'not ordered again' env SMI_DNS_TIMEOUT=2 "${D}" register -y -w 3 my-w7-shop.com my-w7b-shop.com
    same W7-orders 1 "$(hits register-slow)"
    reset
done

echo "${COUNT} checks, $([ "${FAILED}" -eq 0 ] && echo "all passed" || echo "some FAILED")"
exit ${FAILED}
