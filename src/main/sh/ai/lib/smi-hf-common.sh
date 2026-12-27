# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>
# Shared code of smi-hf-dl-curl and smi-hf-dl-hf, sourced after SMI_HF_BACKEND is set; see smi-hf-dl(1).

SMI_HF_HOST=https://huggingface.co
SMI_HF_TAB=$(printf '\t')
SMI_HF_NL='
'
SMI_HF_METADATA=" config.json tokenizer.json tokenizer_config.json generation_config.json special_tokens_map.json vocab.json merges.txt tokenizer.model chat_template.jinja processor_config.json preprocessor_config.json hf_quant_config.json LICENSE README.md "
SMI_HF_CHECKSUMS=" SHA256SUMS checksums.txt "

hf_log() {
    printf '%s %s\n' "${1}" "${2}" >&2
}

hf_die() {
    hf_log "[FAIL]" "${2}"
    exit "${1}"
}

hf_usage() {
    cat >&2 <<EOF
Usage: smi-hf-dl [curl|hf] [-b curl|hf] -r OWNER/MODEL [-d DIR] [-t safetensors|gguf|all] [-m REGEX]
                 [-s MIN_GB] [-a ALLOWLIST] [-c CC] [-o ORG] [--rev REVISION] [--dry-run] [--allow-bin]
                 [--strict-org|--no-strict-org] [--strict-config] [--no-verify] [-h]
EOF
}

hf_matches() {
    case "${1}" in *"${SMI_HF_NL}"*) return 1 ;; esac
    printf '%s\n' "${1}" | grep -Eq -- "${2}"
}

hf_need() {
    [ "${1}" -ge 2 ] || hf_die 2 "${2} needs a value"
}

hf_parse() {
    REPO= DEST= TYPE=safetensors MATCH= MIN_GB=20 ALLOWLIST= REV=
    DRY_RUN= ALLOW_BIN= STRICT_ORG=1 STRICT_CONFIG= NO_VERIFY=
    CC=${SMI_CC:-ee}
    ORG=${SMI_ORG:-has}
    while [ $# -gt 0 ]; do
        case "${1}" in
            --*=*) ARG=${1}; shift; set -- "${ARG%%=*}" "${ARG#*=}" "$@"; continue ;;
        esac
        case "${1}" in
            -b|--backend)
                hf_need $# "${1}"
                [ "${2}" = "${SMI_HF_BACKEND}" ] || hf_die 2 "This is the ${SMI_HF_BACKEND} backend, not ${2}"
                shift 2 ;;
            -r|--repo) hf_need $# "${1}"; REPO=${2}; shift 2 ;;
            -d|--dest) hf_need $# "${1}"; DEST=${2}; shift 2 ;;
            -t|--type) hf_need $# "${1}"; TYPE=${2}; shift 2 ;;
            -m|--match) hf_need $# "${1}"; MATCH=${2}; shift 2 ;;
            -s|--min-gb) hf_need $# "${1}"; MIN_GB=${2}; shift 2 ;;
            -a|--allowlist) hf_need $# "${1}"; ALLOWLIST=${2}; shift 2 ;;
            -c|--cc) hf_need $# "${1}"; CC=${2}; shift 2 ;;
            -o|--org) hf_need $# "${1}"; ORG=${2}; shift 2 ;;
            --rev) hf_need $# "${1}"; REV=${2}; shift 2 ;;
            --dry-run) DRY_RUN=1; shift ;;
            --allow-bin) ALLOW_BIN=1; shift ;;
            --strict-org) STRICT_ORG=1; shift ;;
            --no-strict-org) STRICT_ORG=; shift ;;
            --strict-config) STRICT_CONFIG=1; shift ;;
            --no-verify) NO_VERIFY=1; shift ;;
            -h|--help) hf_usage; exit 0 ;;
            *) hf_die 2 "Unknown argument: ${1}" ;;
        esac
    done
    [ -n "${REPO}" ] || hf_die 2 "-r OWNER/MODEL is required"
    hf_matches "${REPO}" '^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$' && ! hf_matches "${REPO}" '\.\.' \
        || hf_die 2 "Not a repository id OWNER/MODEL: ${REPO}"
    OWNER=${REPO%/*}
    NAME=${REPO#*/}
    case "${TYPE}" in safetensors|gguf|all) ;; *) hf_die 2 "Not a type safetensors, gguf or all: ${TYPE}" ;; esac
    hf_matches "${MIN_GB}" '^[0-9]+(\.[0-9]+)?$' || hf_die 2 "Not a number of GiB: ${MIN_GB}"
    [ -z "${REV}" ] || hf_matches "${REV}" '^[A-Za-z0-9._][A-Za-z0-9._/-]*$' && ! hf_matches "${REV}" '\.\.' || hf_die 2 "Not a revision: ${REV}"
    hf_matches "${CC}" '^[a-z][a-z]$' || hf_die 2 "Not a country code of two letters: ${CC}"
    hf_matches "${ORG}" '^[a-z0-9][a-z0-9_-]*$' || hf_die 2 "Not an organization short name: ${ORG}"
    if [ -n "${MATCH}" ]; then
        STATUS=0
        printf '' | grep -E -- "${MATCH}" > /dev/null 2>&1 || STATUS=$?
        [ "${STATUS}" -le 1 ] || hf_die 2 "Not an extended regular expression: ${MATCH}"
    fi
    [ -z "${HF_TOKEN:-}" ] || hf_matches "${HF_TOKEN}" '^[A-Za-z0-9_-]+$' || hf_die 2 "HF_TOKEN has unexpected characters"
    case "${DEST}" in "" | /*) ;; *) DEST="${PWD}/${DEST}" ;; esac
}

hf_require() {
    for COMMAND in curl awk grep sed sha256sum df mktemp mv rm chmod dirname basename date cut tr wc; do
        command -v "${COMMAND}" > /dev/null 2>&1 || hf_die 1 "Missing command: ${COMMAND}"
    done
    if [ "${SMI_HF_BACKEND}" = hf ]; then
        HF_CMD=$(command -v hf 2> /dev/null || command -v huggingface-cli 2> /dev/null) \
            || hf_die 1 "Neither hf nor huggingface-cli is installed"
    fi
}

hf_allowlist() {
    if [ -z "${ALLOWLIST}" ]; then
        ALLOWLIST=$(smi-hf-allowlist-location "${CC}" "${ORG}") || hf_die 3 "No allowlist for ${CC}/${ORG}; give one with -a"
    fi
    [ -f "${ALLOWLIST}" ] && [ -r "${ALLOWLIST}" ] || hf_die 2 "Cannot read the allowlist: ${ALLOWLIST}"
    RESULT=$(awk -v repo="${REPO}" -v owner="${OWNER}" '
        BEGIN { r = tolower(repo); o = tolower(owner) }
        { sub(/#.*/, "") }
        NF == 0 { next }
        NF < 3 { bad = bad ? bad : NR; next }
        { t = $1; p = tolower($2); l = $3; c = ($4 ~ /^[0-9a-f]{40}(,[0-9a-f]{40})*$/) ? $4 : "any" }
        c == "any" && $4 ~ /^[0-9A-Fa-f,]{7,}$/ { bad = bad ? bad : NR; next }
        c != "any" && t != "repo" { bad = bad ? bad : NR; next }
        t == "deny-repo" { if (p == r) deny = deny ? deny : NR; next }
        t == "deny-org" { if (p == o) deny = deny ? deny : NR; next }
        t == "repo" { if (p == r && !rl) { rl = NR; rt = l; rc = c } next }
        t == "org" || t == "community-org" { if (p == o && !ol) { ol = NR; ot = t; otl = l } next }
        { bad = bad ? bad : NR }
        END {
            if (bad) { printf "invalid\t%d\n", bad; exit }
            if (rl && rt == "blocked") deny = rl
            if (!rl && ol && otl == "blocked") deny = ol
            if (deny) { printf "deny\t%d\n", deny; exit }
            if (rl) { printf "repo\t%d\t%s\t%s\n", rl, rt, rc; exit }
            if (ol) { printf "%s\t%d\t%s\tany\n", ot, ol, otl; exit }
            print "unlisted\t-\tunlisted\tany"
        }' "${ALLOWLIST}")
    IFS="${SMI_HF_TAB}" read -r RULE LINE TIER PIN <<EOF
${RESULT}
EOF
    RESTRICTED=
    case "${RULE}" in
        invalid) hf_die 3 "Line ${LINE} of ${ALLOWLIST} is not RULE_TYPE PATTERN TRUST_LEVEL [any|COMMIT[,COMMIT ...]] [NOTES], with commits for repo rules only" ;;
        deny) hf_die 3 "${REPO} is denied by line ${LINE} of ${ALLOWLIST}" ;;
        repo | org) hf_log "[OK]" "${REPO} is allowed by line ${LINE} of ${ALLOWLIST}: ${RULE} ${TIER} ${PIN}" ;;
        community-org)
            RESTRICTED=1
            hf_log "[OK]" "${REPO} is allowed by line ${LINE} of ${ALLOWLIST}: ${RULE} ${TIER}, .safetensors, .gguf and metadata only" ;;
        *)
            if [ -n "${STRICT_ORG}" ]; then
                hf_log "[FAIL]" "${REPO} is not in ${ALLOWLIST}. To trust it, add one of these lines there:"
                hf_log "[FAIL]" "  repo    ${REPO}    reviewed    any    <notes>"
                hf_log "[FAIL]" "  org     ${OWNER}    verified     <notes>"
                hf_log "[FAIL]" "or download it once as unlisted, restricted like community-org, with --no-strict-org"
                exit 3
            fi
            RESTRICTED=1
            hf_log "[WARN]" "${REPO} is not in ${ALLOWLIST}; --no-strict-org downloads it as unlisted: .safetensors, .gguf and metadata only" ;;
    esac
}

hf_host_ok() {
    case "${1}" in https://*) ;; *) return 1 ;; esac
    HOST=${1#https://}
    HOST=${HOST%%/*}
    HOST=${HOST%%\?*}
    HOST=${HOST%%#*}
    HOST=${HOST%:443}
    hf_matches "${HOST}" '^[A-Za-z0-9.-]+$' || return 1
    HOST=$(printf '%s' "${HOST}" | tr 'A-Z' 'a-z')
    case "${HOST}" in huggingface.co | hf.co | *.huggingface.co | *.hf.co) return 0 ;; esac
    return 1
}

hf_curl() {
    CURL_URL=${1}
    shift
    case "${CURL_URL}" in "${SMI_HF_HOST}"/*) TOKEN=${HF_TOKEN:-} ;; *) TOKEN= ;; esac
    if [ -n "${TOKEN}" ]; then
        printf 'header = "Authorization: Bearer %s"\n' "${TOKEN}" \
            | curl -K - --proto =https --proto-redir =https --connect-timeout 15 --retry 3 --retry-delay 2 "$@" "${CURL_URL}"
    else
        curl --proto =https --proto-redir =https --connect-timeout 15 --retry 3 --retry-delay 2 "$@" "${CURL_URL}"
    fi
}

hf_api() {
    hf_host_ok "${1}" || hf_die 3 "Not a Hugging Face HTTPS URL: ${1}"
    CODE=$(hf_curl "${1}" -sS --max-redirs 0 -o "${2}" -D "${WORK}/headers" -w '%{http_code}') || hf_die 5 "Request failed: ${1}"
    case "${CODE}" in
        2??) ;;
        401 | 403) hf_die 5 "HTTP ${CODE} for ${1}: a gated or private repository needs HF_TOKEN" ;;
        *) hf_die 5 "HTTP ${CODE} for ${1}" ;;
    esac
}

hf_json() {
    if [ "${SMI_HF_JSON:-}" != awk ] && command -v jq > /dev/null 2>&1; then
        jq -r 'paths(scalars) as $p | [($p | map(tostring) | join("/")), (getpath($p) | tostring)] | @tsv'
        return
    fi
    awk '
        function emit(v,   p, k) {
            p = ""
            for (k = 1; k <= d; k++) p = p (k > 1 ? "/" : "") (kind[k] == "{" ? key[k] : idx[k])
            printf "%s\t%s\n", p, v
        }
        { text = text $0 "\n" }
        END {
            n = length(text); d = 0; i = 1
            while (i <= n) {
                c = substr(text, i, 1)
                if (c == "{" || c == "[") { d++; kind[d] = c; idx[d] = 0; key[d] = ""; expect[d] = (c == "{"); i++; continue }
                if (c == "}" || c == "]") { d--; i++; continue }
                if (c == ",") { if (kind[d] == "[") idx[d]++; else expect[d] = 1; i++; continue }
                if (c == ":") { expect[d] = 0; i++; continue }
                if (c == " " || c == "\t" || c == "\r" || c == "\n") { i++; continue }
                if (c == "\"") {
                    s = ""; i++
                    while (i <= n) {
                        c = substr(text, i, 1)
                        if (c == "\\") { e = substr(text, i + 1, 1); s = s ((e == "\"" || e == "/") ? e : "\\" e); i += 2; continue }
                        if (c == "\"") break
                        s = s c; i++
                    }
                    i++
                    if (kind[d] == "{" && expect[d]) key[d] = s; else emit(s)
                    continue
                }
                j = i
                while (j <= n && substr(text, j, 1) !~ /[],} \t\r\n]/) j++
                emit(substr(text, i, j - i)); i = j
            }
        }'
}

hf_resolve() {
    [ "${PIN}" = any ] || [ -n "${REV}" ] || REV=${PIN%%,*}
    [ -n "${REV}" ] || REV=main
    REV_PATH=$(printf '%s' "${REV}" | sed 's|/|%2F|g')
    hf_api "${SMI_HF_HOST}/api/models/${REPO}/revision/${REV_PATH}" "${WORK}/revision.json"
    hf_json < "${WORK}/revision.json" > "${WORK}/revision.tsv" || hf_die 6 "Cannot parse the revision of ${REPO}@${REV}"
    COMMIT=$(awk -F '\t' '$1 == "sha" { print $2; exit }' "${WORK}/revision.tsv")
    hf_matches "${COMMIT}" '^[0-9a-f]{40}$' || hf_die 6 "No commit in the answer for ${REPO}@${REV}"
    if [ "${PIN}" != any ]; then
        case ",${PIN}," in
            *",${COMMIT},"*) hf_log "[OK]" "Commit ${COMMIT} is pinned by line ${LINE} of ${ALLOWLIST}" ;;
            *) hf_die 3 "Commit ${COMMIT} of ${REPO}@${REV} is not pinned by line ${LINE} of ${ALLOWLIST}: ${PIN}" ;;
        esac
    else
        hf_log "[WARN]" "${REPO} is not pinned; ${REV} is commit ${COMMIT} now. After a review pin it in ${ALLOWLIST}:"
        hf_log "[WARN]" "  repo    ${REPO}    reviewed    ${COMMIT}    <notes>"
    fi
}

hf_list() {
    URL="${SMI_HF_HOST}/api/models/${REPO}/tree/${COMMIT}?recursive=true"
    : > "${WORK}/files"
    PAGES=0
    while [ -n "${URL}" ]; do
        PAGES=$((PAGES + 1))
        [ "${PAGES}" -le 100 ] || hf_die 6 "More than 100 pages of files in ${REPO}"
        hf_api "${URL}" "${WORK}/tree.json"
        hf_json < "${WORK}/tree.json" > "${WORK}/tree.tsv" || hf_die 6 "Cannot parse the files of ${REPO}"
        awk -F '\t' '
            function out() { if (type == "file") printf "%s\t%s\t%s\t%s\n", path, size, (lfs == "" ? "-" : lfs), (oid == "" ? "-" : oid) }
            { i = $1; sub(/\/.*/, "", i); k = substr($1, length(i) + 2) }
            i != last { if (last != "") out(); last = i; type = path = size = lfs = oid = "" }
            k == "type" { type = $2 } k == "path" { path = $2 } k == "size" { size = $2 } k == "oid" { oid = $2 } k == "lfs/oid" { lfs = $2 }
            END { if (last != "") out() }' "${WORK}/tree.tsv" >> "${WORK}/files"
        URL=$(tr -d '\r' < "${WORK}/headers" | sed -n 's/^[Ll][Ii][Nn][Kk]:.*<\([^>]*\)>; *rel="next".*/\1/p' | head -n 1)
    done
}

hf_check_path() {
    case "/${1}/" in *"/../"* | *"/./"* | *"//"*) hf_die 8 "Path traversal in the repository: ${1}" ;; esac
    case "${1}" in -*) return 1 ;; esac
    hf_matches "${1}" '^[A-Za-z0-9._+=/-]+$'
}

hf_plan() {
    : > "${WORK}/plan"
    SELECTED=0
    while IFS="${SMI_HF_TAB}" read -r P SIZE LFS OID <&3; do
        if ! hf_check_path "${P}"; then hf_log "[BLOCK]" "${P}: unsafe file name"; continue; fi
        hf_matches "${SIZE}" '^[0-9]+$' || hf_die 6 "No size of ${P}"
        B=$(basename "${P}")
        LOWER=$(printf '%s' "${B}" | tr 'A-Z' 'a-z')
        case "${LOWER}" in
            *.py | *.sh | *.bash | *.zsh | *.ps1 | *.bat | *.cmd | *.exe | *.dll | *.so | *.so.* | *.dylib | *.pkl | *.pickle \
            | *.pt | *.pth | *.ckpt | *.joblib | *.npy | *.zip | *.tar | *.gz | *.tgz | *.7z | *.rar)
                hf_log "[BLOCK]" "${P}: code, pickle or archive"; continue ;;
            *.bin)
                if [ -z "${ALLOW_BIN}" ]; then hf_log "[BLOCK]" "${P}: .bin needs --allow-bin"; continue; fi
                if [ -n "${RESTRICTED}" ]; then hf_log "[BLOCK]" "${P}: .bin is never allowed for ${TIER}"; continue; fi
                case "${TYPE}" in gguf) hf_log "[SKIP]" "${P}: not of type ${TYPE}"; continue ;; esac
                CLASS=bin ;;
            *.safetensors | *.safetensors.index.json)
                case "${TYPE}" in gguf) hf_log "[SKIP]" "${P}: not of type ${TYPE}"; continue ;; esac
                CLASS=weights ;;
            *.gguf)
                case "${TYPE}" in safetensors) hf_log "[SKIP]" "${P}: not of type ${TYPE}"; continue ;; esac
                CLASS=weights ;;
            *)
                case "${SMI_HF_METADATA}" in
                    *" ${B} "*) CLASS=metadata ;;
                    *) case "${SMI_HF_CHECKSUMS}" in
                        *" ${P} "*) CLASS=checksums ;;
                        *) hf_log "[SKIP]" "${P}: not a weight or metadata file"; continue ;;
                    esac ;;
                esac ;;
        esac
        if [ -n "${MATCH}" ] && { [ "${CLASS}" = weights ] || [ "${CLASS}" = bin ]; } && ! hf_matches "${P}" "${MATCH}"; then
            hf_log "[SKIP]" "${P}: does not match ${MATCH}"
            continue
        fi
        case "${CLASS}" in weights | bin) SELECTED=$((SELECTED + 1)) ;; esac
        printf '%s\t%s\t%s\t%s\t%s\n' "${CLASS}" "${P}" "${SIZE}" "${LFS}" "${OID}" >> "${WORK}/plan"
        hf_log "[INFO]" "GET ${P} (${SIZE} bytes)"
    done 3< "${WORK}/files"
    [ "${SELECTED}" -gt 0 ] || hf_die 2 "No weight file of ${REPO} is selected by -t ${TYPE}${MATCH:+ and -m ${MATCH}}"
}

hf_size() {
    wc -c < "${1}" | tr -d ' '
}

hf_space() {
    : > "${WORK}/need"
    while IFS="${SMI_HF_TAB}" read -r CLASS P SIZE LFS OID <&3; do
        F="${MODEL_DIR}/${P}"
        if [ -f "${F}" ] && [ "$(hf_size "${F}")" = "${SIZE}" ]; then echo "0 0"
        elif [ -f "${F}.part" ]; then echo "${SIZE} $(hf_size "${F}.part")"
        else echo "${SIZE} 0"
        fi
    done 3< "${WORK}/plan" > "${WORK}/need"
    D=${MODEL_DIR}
    while [ ! -d "${D}" ]; do D=$(dirname "${D}"); done
    FREE_KB=$(df -Pk "${D}" | awk 'NR == 2 { print $4 }')
    hf_matches "${FREE_KB}" '^[0-9]+$' || hf_die 4 "Cannot read the free space of ${D}"
    REPORT=$(awk -v free="${FREE_KB}" -v min="${MIN_GB}" '
        { need += ($1 > $2 ? $1 - $2 : 0) }
        END { printf "%s %.2f %.2f %s\n", (free * 1024 >= need && free >= min * 1048576) ? "ok" : "low", need / 1073741824, free / 1048576, min }' "${WORK}/need")
    set -- ${REPORT}
    MESSAGE="${D} has ${3} GiB free; the download needs ${2} GiB and at least ${4} GiB must be free"
    [ "${1}" = ok ] || hf_die 4 "Not enough space: ${MESSAGE}"
    hf_log "[OK]" "${MESSAGE}"
}

hf_safe() {
    D=$(dirname "${1}")
    while [ "${D}" != . ]; do
        [ ! -L "${MODEL_DIR}/${D}" ] || hf_die 8 "Symbolic link in the target: ${MODEL_DIR}/${D}"
        D=$(dirname "${D}")
    done
    [ ! -L "${MODEL_DIR}/${1}" ] || hf_die 8 "Symbolic link in the target: ${MODEL_DIR}/${1}"
    [ ! -L "${MODEL_DIR}/${1}.part" ] || hf_die 8 "Symbolic link in the target: ${MODEL_DIR}/${1}.part"
}

hf_verify() {
    [ "$(hf_size "${1}")" = "${2}" ] || return 1
    [ -z "${NO_VERIFY}" ] || return 0
    if [ "${3}" != - ]; then
        [ "$(sha256sum < "${1}" | cut -d ' ' -f 1)" = "${3}" ]
        return
    fi
    if [ "${4}" != - ] && command -v sha1sum > /dev/null 2>&1; then
        [ "$({ printf 'blob %s\000' "${2}"; cat "${1}"; } | sha1sum | cut -d ' ' -f 1)" = "${4}" ]
        return
    fi
    hf_log "[WARN]" "No checksum for ${1}; only its size is verified"
}

hf_locate() {
    LOCATION=${1}
    HOPS=0
    while :; do
        hf_host_ok "${LOCATION}" || hf_die 3 "Redirect to a host outside Hugging Face: ${LOCATION}"
        case "${LOCATION}" in "${SMI_HF_HOST}"/*) ;; *) return 0 ;; esac
        RESULT=$(hf_curl "${LOCATION}" -sS -I --max-redirs 0 -o /dev/null -w '%{http_code} %{redirect_url}') \
            || hf_die 5 "Request failed: ${LOCATION}"
        CODE=${RESULT%% *}
        case "${CODE}" in
            200) return 0 ;;
            301 | 302 | 303 | 307 | 308) LOCATION=${RESULT#* } ;;
            401 | 403) hf_die 5 "HTTP ${CODE} for ${LOCATION}: a gated or private repository needs HF_TOKEN" ;;
            *) hf_die 5 "HTTP ${CODE} for ${LOCATION}" ;;
        esac
        HOPS=$((HOPS + 1))
        [ "${HOPS}" -le 5 ] || hf_die 5 "Too many redirects: ${1}"
    done
}

hf_fetch_curl() {
    while IFS="${SMI_HF_TAB}" read -r CLASS P SIZE LFS OID <&3; do
        F="${MODEL_DIR}/${P}"
        hf_safe "${P}"
        if [ -f "${F}" ] && hf_verify "${F}" "${SIZE}" "${LFS}" "${OID}"; then
            hf_log "[SKIP]" "${P}: there and verified"
            continue
        fi
        mkdir -p "$(dirname "${F}")"
        PART="${F}.part"
        if [ -f "${PART}" ] && awk -v a="$(hf_size "${PART}")" -v b="${SIZE}" 'BEGIN { exit !(a > b) }'; then
            rm -f "${PART}"
        fi
        if [ ! -f "${PART}" ] || [ "$(hf_size "${PART}")" != "${SIZE}" ]; then
            hf_locate "${SMI_HF_HOST}/${REPO}/resolve/${COMMIT}/${P}"
            hf_log "[INFO]" "Downloading ${P}"
            hf_curl "${LOCATION}" -fS --max-redirs 0 -C - -o "${PART}" \
                || hf_die 5 "Download failed: ${P}; ${PART} stays for a resume"
        fi
        if ! hf_verify "${PART}" "${SIZE}" "${LFS}" "${OID}"; then
            rm -f "${PART}"
            hf_die 7 "Checksum mismatch of ${P}; the download was removed"
        fi
        chmod 644 "${PART}"
        mv -f "${PART}" "${F}"
        hf_log "[OK]" "${P}"
    done 3< "${WORK}/plan"
}

hf_fetch_hf() {
    [ -z "${HF_ENDPOINT:-}" ] || [ "${HF_ENDPOINT%/}" = "${SMI_HF_HOST}" ] \
        || hf_die 3 "HF_ENDPOINT points outside Hugging Face: ${HF_ENDPOINT}"
    set --
    while IFS="${SMI_HF_TAB}" read -r CLASS P SIZE LFS OID <&3; do
        hf_safe "${P}"
        set -- "$@" "${P}"
    done 3< "${WORK}/plan"
    hf_log "[INFO]" "Downloading $# files with ${HF_CMD}"
    HF_HUB_DISABLE_TELEMETRY=1 "${HF_CMD}" download "${REPO}" "$@" --revision "${COMMIT}" --local-dir "${MODEL_DIR}" >&2 \
        || hf_die 5 "${HF_CMD} download failed"
    while IFS="${SMI_HF_TAB}" read -r CLASS P SIZE LFS OID <&3; do
        F="${MODEL_DIR}/${P}"
        hf_safe "${P}"
        [ -f "${F}" ] || hf_die 5 "${HF_CMD} did not download ${P}"
        if ! hf_verify "${F}" "${SIZE}" "${LFS}" "${OID}"; then
            rm -f "${F}"
            hf_die 7 "Checksum mismatch of ${P}; the file was removed"
        fi
        chmod 644 "${F}"
        hf_log "[OK]" "${P}"
    done 3< "${WORK}/plan"
}

hf_checksums() {
    for C in ${SMI_HF_CHECKSUMS}; do
        [ -f "${MODEL_DIR}/${C}" ] && grep -q "^checksums${SMI_HF_TAB}${C}${SMI_HF_TAB}" "${WORK}/plan" || continue
        while read -r HASH SUM_NAME <&4; do
            SUM_NAME=${SUM_NAME#\*}
            hf_matches "${HASH}" '^[0-9A-Fa-f]{64}$' || continue
            awk -F '\t' -v p="${SUM_NAME}" '$2 == p { found = 1 } END { exit !found }' "${WORK}/plan" || continue
            [ "$(sha256sum < "${MODEL_DIR}/${SUM_NAME}" | cut -d ' ' -f 1)" = "$(printf '%s' "${HASH}" | tr 'A-F' 'a-f')" ] \
                || hf_die 7 "${SUM_NAME} does not match ${C} of the repository"
        done 4< "${MODEL_DIR}/${C}"
        hf_log "[OK]" "Files listed in ${C} match it"
    done
}

hf_config() {
    REMOTE_CODE=no
    [ -f "${MODEL_DIR}/config.json" ] || return 0
    grep -Eq '"(auto_map|trust_remote_code)"[[:space:]]*:' "${MODEL_DIR}/config.json" || return 0
    REMOTE_CODE=requested
    if [ -n "${RESTRICTED}" ] || [ -n "${STRICT_CONFIG}" ]; then
        hf_die 8 "config.json has auto_map or trust_remote_code, which ${TIER}${STRICT_CONFIG:+ and --strict-config} do not allow"
    fi
    hf_log "[WARN]" "config.json has auto_map or trust_remote_code: loading the model with trust_remote_code=True would run code of ${REPO}."
    hf_log "[WARN]" "No code file was downloaded; load it with trust_remote_code=False or not at all."
}

hf_record() {
    (
        cd "${MODEL_DIR}"
        while IFS="${SMI_HF_TAB}" read -r CLASS P SIZE LFS OID <&3; do sha256sum -- "${P}"; done 3< "${WORK}/plan"
    ) > "${MODEL_DIR}/SMI_MANIFEST.sha256.part"
    {
        echo "repository: ${REPO}"
        echo "revision: ${REV}"
        echo "pin: ${PIN}"
        echo "commit: ${COMMIT}"
        echo "backend: ${SMI_HF_BACKEND}"
        echo "allowlist: ${ALLOWLIST} line ${LINE}, ${RULE} ${TIER}"
        echo "organization: ${CC}/${ORG}"
        echo "type: ${TYPE}${MATCH:+, match ${MATCH}}${ALLOW_BIN:+, allow-bin}"
        echo "verified: $([ -z "${NO_VERIFY}" ] && echo yes || echo 'no, --no-verify')"
        echo "remote code: ${REMOTE_CODE}"
        echo "downloaded: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        echo "files:"
        sed 's/^/    /' "${MODEL_DIR}/SMI_MANIFEST.sha256.part"
    } > "${MODEL_DIR}/SMI_PROVENANCE.txt.part"
    chmod 644 "${MODEL_DIR}/SMI_MANIFEST.sha256.part" "${MODEL_DIR}/SMI_PROVENANCE.txt.part"
    mv -f "${MODEL_DIR}/SMI_MANIFEST.sha256.part" "${MODEL_DIR}/SMI_MANIFEST.sha256"
    mv -f "${MODEL_DIR}/SMI_PROVENANCE.txt.part" "${MODEL_DIR}/SMI_PROVENANCE.txt"
}

hf_main() {
    hf_parse "$@"
    hf_require
    WORK=$(mktemp -d)
    trap 'rm -rf "${WORK}"' EXIT
    trap 'exit 130' HUP INT TERM
    [ -z "${NO_VERIFY}" ] || hf_log "[WARN]" "--no-verify: checksums and the config check are OFF, nothing downloaded is verified"
    hf_allowlist
    if [ -n "${DEST}" ]; then
        ROOT=${DEST}
    else
        ROOT=$(smi-hf-models-location "${CC}" "${ORG}") || hf_die 2 "No models location of ${CC}/${ORG}"
    fi
    MODEL_DIR="${ROOT}/${OWNER}/${NAME}"
    hf_resolve
    hf_list
    hf_plan
    hf_space
    if [ -n "${DRY_RUN}" ]; then
        hf_log "[OK]" "Dry run of ${REPO}@${COMMIT} into ${MODEL_DIR}, nothing downloaded"
        echo "${MODEL_DIR}"
        exit 0
    fi
    [ ! -L "${ROOT}/${OWNER}" ] && [ ! -L "${MODEL_DIR}" ] || hf_die 8 "Symbolic link in the target: ${MODEL_DIR}"
    mkdir -p "${MODEL_DIR}"
    "hf_fetch_${SMI_HF_BACKEND}"
    if [ -z "${NO_VERIFY}" ]; then
        hf_checksums
        hf_config
    else
        REMOTE_CODE="not checked, --no-verify"
        hf_log "[WARN]" "--no-verify: nothing was verified"
    fi
    hf_record
    hf_log "[OK]" "${REPO}@${COMMIT} is in ${MODEL_DIR}"
    echo "${MODEL_DIR}"
}
