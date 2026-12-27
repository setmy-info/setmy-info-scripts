#!/bin/sh

# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>
# QA of smi-hf-dl with stand-ins for curl and hf, no network: sh src/main/sh/qa/test-smi-hf-dl.sh

set -u
QA_DIR=$(cd "$(dirname "${0}")" && pwd)
BIN_DIR=$(cd "${QA_DIR}/../ai/bin" && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T}"' EXIT
FAILED=0
COUNT=0
COMMIT=0123456789abcdef0123456789abcdef01234567

check() {
    COUNT=$((COUNT + 1))
    if [ "${2}" = "${3}" ]; then echo "ok   ${1}"; else echo "FAIL ${1}: expected ${2}, got ${3}"; FAILED=1; fi
}

contains() {
    COUNT=$((COUNT + 1))
    if grep -q -- "${2}" "${3}"; then echo "ok   ${1}"; else echo "FAIL ${1}: no '${2}' in ${3}"; FAILED=1; fi
}

lacks() {
    COUNT=$((COUNT + 1))
    if grep -q -- "${2}" "${3}"; then echo "FAIL ${1}: '${2}' in ${3}"; FAILED=1; else echo "ok   ${1}"; fi
}

mkdir -p "${T}/stub" "${T}/fx/files"
cat > "${T}/stub/curl" <<'EOF'
#!/bin/sh
FX=${SMI_QA_FX}
OUT= HEAD= HDR= URL= TOKEN=
while [ $# -gt 0 ]; do
    case "${1}" in
        -o) OUT=${2}; shift 2 ;;
        -D) HDR=${2}; shift 2 ;;
        -I) HEAD=1; shift ;;
        -K) grep -q Authorization && TOKEN=token; shift 2 ;;
        -w | -C | --proto | --proto-redir | --connect-timeout | --retry | --retry-delay | --max-redirs) shift 2 ;;
        -*) shift ;;
        *) URL=${1}; shift ;;
    esac
done
echo "${TOKEN:-none} ${URL}" >> "${FX}/curl.log"
[ -z "${HDR}" ] || : > "${HDR}"
case "${URL}" in
    https://huggingface.co/api/models/*/revision/*) cp "${FX}/revision.json" "${OUT}"; printf 200 ;;
    https://huggingface.co/api/models/*/tree/*) cp "${FX}/tree.json" "${OUT}"; printf 200 ;;
    https://huggingface.co/*/resolve/*)
        P=${URL#*/resolve/*/}
        if [ -n "${HEAD}" ]; then
            if [ -f "${FX}/redirect" ]; then printf '302 %s' "$(cat "${FX}/redirect")"
            else case "${P}" in *.safetensors | *.gguf | *.bin) printf '302 https://cdn-lfs.hf.co/f/%s' "${P}" ;; *) printf '200 ' ;; esac
            fi
        else
            cp "${FX}/files/${P}" "${OUT}"
        fi ;;
    https://cdn-lfs.hf.co/f/*) cp "${FX}/files/${URL#https://cdn-lfs.hf.co/f/}" "${OUT}" ;;
    *) exit 6 ;;
esac
EOF
cat > "${T}/stub/hf" <<'EOF'
#!/bin/sh
echo "hf $*" >> "${SMI_QA_FX}/hf.log"
shift 2
DIR=
FILES=
while [ $# -gt 0 ]; do
    case "${1}" in
        --local-dir) DIR=${2}; shift 2 ;;
        --revision) shift 2 ;;
        *) FILES="${FILES} ${1}"; shift ;;
    esac
done
for P in ${FILES}; do mkdir -p "$(dirname "${DIR}/${P}")"; cp "${SMI_QA_FX}/files/${P}" "${DIR}/${P}"; done
EOF
chmod +x "${T}/stub/curl" "${T}/stub/hf"
export SMI_QA_FX="${T}/fx"
PATH="${T}/stub:${BIN_DIR}:${PATH}"
export PATH

repo() {
    rm -rf "${T}/fx/files" "${T}/fx/redirect"
    mkdir -p "${T}/fx/files"
    printf '{"sha":"%s","id":"x"}' "${COMMIT}" > "${T}/fx/revision.json"
    SEP=
    printf '[' > "${T}/fx/tree.json"
    for P in "$@"; do
        case "${P}" in
            */*) mkdir -p "${T}/fx/files/$(dirname "${P}")" 2> /dev/null ;;
        esac
        case "${P}" in
            config.json) printf '{"model_type":"qa"}' ;;
            *) printf 'content of %s\n' "${P}" ;;
        esac > "${T}/fx/files/${P}" 2> /dev/null || printf 'x' > "${T}/fx/x"
        F="${T}/fx/files/${P}"
        [ -f "${F}" ] || F="${T}/fx/x"
        SIZE=$(wc -c < "${F}" | tr -d ' ')
        OID=$({ printf 'blob %s\000' "${SIZE}"; cat "${F}"; } | sha1sum | cut -d ' ' -f 1)
        case "${P}" in
            *.safetensors | *.gguf | *.bin) LFS=",\"lfs\":{\"oid\":\"$(sha256sum < "${F}" | cut -d ' ' -f 1)\",\"size\":${SIZE}}" ;;
            *) LFS= ;;
        esac
        printf '%s{"type":"file","oid":"%s","size":%s,"path":"%s"%s}' "${SEP}" "${OID}" "${SIZE}" "${P}" "${LFS}" >> "${T}/fx/tree.json"
        SEP=,
    done
    printf ',{"type":"directory","oid":"d","size":0,"path":"sub"}]' >> "${T}/fx/tree.json"
}

cat > "${T}/allow.conf" <<'EOF'
# test allowlist
org             Qwen          verified    Qwen
community-org   bartowski     community   quantizer
repo            solo/model    reviewed    any         one repo
repo            pin/model     reviewed    0123456789abcdef0123456789abcdef01234567 pinned
repo            two/model     reviewed    1111111111111111111111111111111111111111,0123456789abcdef0123456789abcdef01234567 two pins
repo            other/model   reviewed    1111111111111111111111111111111111111111 pinned elsewhere
org             badorg        verified    allowed but denied below
deny-org        badorg        blocked     denied
deny-repo       Qwen/bad      blocked     denied repo
EOF
cat > "${T}/bad-pin.conf" <<'EOF'
org             Qwen          verified    0123456789abcdef0123456789abcdef01234567 pin on an org
EOF
cat > "${T}/short-pin.conf" <<'EOF'
repo            Qwen/model    reviewed    0123456789abcdef short commit
EOF

run() {
    STATUS=0
    "$@" > "${T}/out" 2> "${T}/err" || STATUS=$?
}

A="-a ${T}/allow.conf -d ${T}/models -s 0"

mkdir -p "${T}/disp"
cp "${BIN_DIR}/smi-hf-dl" "${T}/disp/"
for B in curl hf; do printf '#!/bin/sh\necho %s\nfor A; do echo "[$A]"; done\n' "${B}" > "${T}/disp/smi-hf-dl-${B}"; done
chmod +x "${T}/disp/"*
run "${T}/disp/smi-hf-dl" -m '-b' -r a/b --backend hf "x y" --rev=main
check "dispatcher: --backend picks hf" hf "$(head -n 1 "${T}/out")"
check "dispatcher: arguments forwarded verbatim" "[-m][-b][-r][a/b][x y][--rev=main]" "$(sed 1d "${T}/out" | tr -d '\n')"
run "${T}/disp/smi-hf-dl" curl -r a/b
check "dispatcher: subcommand curl" curl "$(head -n 1 "${T}/out")"
run "${T}/disp/smi-hf-dl" -r a/b
check "dispatcher: default backend curl" curl "$(head -n 1 "${T}/out")"
run "${T}/disp/smi-hf-dl" curl -b hf -r a/b
check "dispatcher: two backends" 2 "${STATUS}"
run "${T}/disp/smi-hf-dl" -b wget
check "dispatcher: unknown backend" 2 "${STATUS}"

repo config.json model.safetensors modeling_qa.py pytorch_model.bin weights.pkl archive.zip README.md tokenizer.json notes.txt chat_template.jinja processor_config.json preprocessor_config.json hf_quant_config.json
run smi-hf-dl ${A} -r 'Qwen' --dry-run
check "repository id without a model" 2 "${STATUS}"
run smi-hf-dl ${A} -r 'Qwen/../x' --dry-run
check "repository id with .." 2 "${STATUS}"
run smi-hf-dl ${A} -r badorg/model --dry-run
check "deny-org wins over org" 3 "${STATUS}"
run smi-hf-dl ${A} -r Qwen/bad --dry-run
check "deny-repo wins over org" 3 "${STATUS}"
run smi-hf-dl ${A} -r stranger/model --dry-run
check "unlisted owner, --strict-org by default" 3 "${STATUS}"
contains "unlisted owner: how to add it" "repo    stranger/model" "${T}/err"
run smi-hf-dl ${A} -r stranger/model --no-strict-org --dry-run
check "unlisted owner with --no-strict-org" 0 "${STATUS}"
run smi-hf-dl ${A} -r solo/model --dry-run
check "repo rule" 0 "${STATUS}"

run smi-hf-dl ${A} -r Qwen/model --dry-run
check "dry run" 0 "${STATUS}"
contains "unpinned: how to pin" "repo    Qwen/model    reviewed    ${COMMIT}" "${T}/err"
run smi-hf-dl ${A} -r pin/model --dry-run
check "pinned repo" 0 "${STATUS}"
contains "pinned repo resolves its commit" "/revision/${COMMIT}" "${T}/fx/curl.log"
run smi-hf-dl ${A} -r two/model --dry-run --rev main
check "pinned list, --rev resolving to a pinned commit" 0 "${STATUS}"
run smi-hf-dl ${A} -r other/model --dry-run --rev main
check "pinned repo, --rev resolving to another commit" 3 "${STATUS}"
run smi-hf-dl -a "${T}/bad-pin.conf" -d "${T}/models" -r Qwen/model --dry-run
check "pin on an org rule" 3 "${STATUS}"
run smi-hf-dl -a "${T}/short-pin.conf" -d "${T}/models" -r Qwen/model --dry-run
check "malformed pin" 3 "${STATUS}"
run smi-hf-dl ${A} -r Qwen/model --dry-run
contains "blocks .py" "\[BLOCK\] modeling_qa.py" "${T}/err"
contains "blocks .pkl" "\[BLOCK\] weights.pkl" "${T}/err"
contains "blocks .zip" "\[BLOCK\] archive.zip" "${T}/err"
contains "blocks .bin without --allow-bin" "\[BLOCK\] pytorch_model.bin" "${T}/err"
contains "skips other files" "\[SKIP\] notes.txt" "${T}/err"
contains "gets weights" "GET model.safetensors" "${T}/err"
for M in chat_template.jinja processor_config.json preprocessor_config.json hf_quant_config.json; do contains "gets ${M}" "GET ${M}" "${T}/err"; done
check "dry run downloads nothing" no "$([ -d "${T}/models/Qwen/model" ] && echo yes || echo no)"
lacks "dry run fetches no file" "/resolve/" "${T}/fx/curl.log"
run smi-hf-dl ${A} -r Qwen/model --dry-run --allow-bin
contains "--allow-bin gets .bin" "GET pytorch_model.bin" "${T}/err"
run smi-hf-dl ${A} -r bartowski/model --dry-run --allow-bin
contains "community-org never gets .bin" "never allowed for community" "${T}/err"
run smi-hf-dl ${A} -r Qwen/model --dry-run -t gguf
check "type gguf of a repository without gguf" 2 "${STATUS}"
run smi-hf-dl ${A} -r Qwen/model --dry-run --allow-bin -m 'model\.safetensors'
contains "-m keeps metadata" "GET config.json" "${T}/err"
lacks "-m filters weights" "GET pytorch_model.bin" "${T}/err"
run smi-hf-dl ${A} -r Qwen/model --dry-run -s 999999999
check "not enough disk space" 4 "${STATUS}"

repo config.json ../evil.safetensors
run smi-hf-dl ${A} -r Qwen/model --dry-run
check "path traversal ../" 8 "${STATUS}"
repo config.json a/./b.gguf
run smi-hf-dl ${A} -r Qwen/model --dry-run -t all
check "path traversal ./" 8 "${STATUS}"

for JSON in jq awk; do
    rm -rf "${T}/models" "${T}/fx/curl.log"
    repo config.json model.safetensors sub/model-2.safetensors modeling_qa.py README.md
    run env SMI_HF_JSON="${JSON}" HF_TOKEN=hf_qa smi-hf-dl ${A} -r Qwen/model --rev "${COMMIT}"
    check "curl download (${JSON})" 0 "${STATUS}"
    check "curl download prints the model directory (${JSON})" "${T}/models/Qwen/model" "$(cat "${T}/out")"
    check "downloaded file (${JSON})" "content of sub/model-2.safetensors" "$(cat "${T}/models/Qwen/model/sub/model-2.safetensors")"
    check "mode 644 (${JSON})" "-rw-r--r--" "$(ls -l "${T}/models/Qwen/model/model.safetensors" | cut -c 1-10)"
    check "no code file (${JSON})" no "$([ -e "${T}/models/Qwen/model/modeling_qa.py" ] && echo yes || echo no)"
    check "no .part left (${JSON})" "" "$(find "${T}/models" -name '*.part')"
    check "manifest checks out (${JSON})" 0 "$(cd "${T}/models/Qwen/model" && sha256sum -c --quiet SMI_MANIFEST.sha256 > /dev/null 2>&1; echo $?)"
    contains "provenance has the commit (${JSON})" "commit: ${COMMIT}" "${T}/models/Qwen/model/SMI_PROVENANCE.txt"
    contains "provenance has the pin (${JSON})" "pin: any" "${T}/models/Qwen/model/SMI_PROVENANCE.txt"
    lacks "token never goes to the CDN (${JSON})" "^token https://cdn" "${T}/fx/curl.log"
    contains "token goes to huggingface.co (${JSON})" "^token https://huggingface.co/api" "${T}/fx/curl.log"
done
run smi-hf-dl ${A} -r Qwen/model --rev "${COMMIT}"
contains "second run skips verified files" "\[SKIP\] model.safetensors: there and verified" "${T}/err"

rm -rf "${T}/models"
repo config.json model.safetensors
printf 'tampered\n' > "${T}/fx/files/model.safetensors"
run smi-hf-dl ${A} -r Qwen/model
check "checksum mismatch" 7 "${STATUS}"
check "mismatching file removed" "" "$(find "${T}/models" -name 'model.safetensors*')"

rm -rf "${T}/models"
repo config.json model.safetensors
echo "https://evil.example.com/model.safetensors" > "${T}/fx/redirect"
run smi-hf-dl ${A} -r Qwen/model
check "redirect outside Hugging Face" 3 "${STATUS}"

rm -rf "${T}/models"
repo config.json model.safetensors
printf '{"auto_map":{"AutoModel":"modeling_qa.QA"}}' > "${T}/fx/files/config.json"
SIZE=$(wc -c < "${T}/fx/files/config.json" | tr -d ' ')
OID=$({ printf 'blob %s\000' "${SIZE}"; cat "${T}/fx/files/config.json"; } | sha1sum | cut -d ' ' -f 1)
sed -i "s/\"oid\":\"[0-9a-f]*\",\"size\":[0-9]*,\"path\":\"config.json\"/\"oid\":\"${OID}\",\"size\":${SIZE},\"path\":\"config.json\"/" "${T}/fx/tree.json"
run smi-hf-dl ${A} -r Qwen/model
check "remote code config of a verified org warns" 0 "${STATUS}"
contains "remote code warning" "auto_map or trust_remote_code" "${T}/err"
run smi-hf-dl ${A} -r Qwen/model --strict-config
check "remote code config with --strict-config" 8 "${STATUS}"
run smi-hf-dl ${A} -r bartowski/model
check "remote code config of a community-org" 8 "${STATUS}"

rm -rf "${T}/models"
repo config.json model.safetensors modeling_qa.py
run smi-hf-dl hf ${A} -r Qwen/model
check "hf download" 0 "${STATUS}"
contains "hf gets the selected files only" "model.safetensors --revision ${COMMIT}" "${T}/fx/hf.log"
lacks "hf never gets code" "modeling_qa.py" "${T}/fx/hf.log"
contains "hf provenance" "backend: hf" "${T}/models/Qwen/model/SMI_PROVENANCE.txt"
rm -rf "${T}/models"
printf 'tampered\n' > "${T}/fx/files/model.safetensors"
run smi-hf-dl -b hf ${A} -r Qwen/model
check "hf checksum mismatch" 7 "${STATUS}"

echo "${COUNT} checks, $([ "${FAILED}" = 0 ] && echo 'all passed' || echo 'some FAILED')"
exit "${FAILED}"
