claudeCLI() {
    PROMPT_FILE=${1}
    shift
    PROMPT_TEXT=$(promptCreator "${PROMPT_FILE}")
    claude -p "${PROMPT_TEXT}" --dangerously-skip-permissions "$@"
}

cursorCLI() {
    PROMPT_FILE=${1}
    shift
    PROMPT_TEXT=$(promptCreator "${PROMPT_FILE}")
    cursor-agent -p --force "${PROMPT_TEXT}" "$@"
}

agyCLI() {
    PROMPT_FILE=${1}
    shift
    PROMPT_TEXT=$(promptCreator "${PROMPT_FILE}")
    agy -p "${PROMPT_TEXT}" --dangerously-skip-permissions "$@"
}

codexCLI() {
    PROMPT_FILE=${1}
    shift
    PROMPT_TEXT=$(promptCreator "${PROMPT_FILE}")
    codex exec --dangerously-bypass-approvals-and-sandbox "${PROMPT_TEXT}" "$@"
}

codewhaleCLI() {
    PROMPT_FILE=${1}
    shift
    PROMPT_TEXT=$(promptCreator "${PROMPT_FILE}")
    codewhale exec --auto --output-format stream-json "${PROMPT_TEXT}" "$@"
}

opencodeCLI() {
    PROMPT_FILE=${1}
    shift
    PROMPT_TEXT=$(promptCreator "${PROMPT_FILE}")
    opencode run "${PROMPT_TEXT}" "$@"
}

promptCreator() {
    PROMPT_FILE=${1}
    echo "Read through prepared prompt from ${PROMPT_FILE} as new and newly created"
}

claudeModels() {
    echo "haiku sonnet opus fable"
}

cursorModels() {
    echo "auto gpt-5.3-codex-low gpt-5.3-codex gpt-5.3-codex-high"
}

agyModels() {
    echo "gemini-3.8-flash-low gemini-3.8-flash-medium gemini-3.8-flash-high gemini-3.1-pro-high"
}

codexModels() {
    echo "gpt-5.1-codex-mini gpt-5.1-codex gpt-5.1"
}

codewhaleModels() {
    echo "deepseek-chat deepseek-reasoner"
}

opencodeModels() {
    echo "tinker/Qwen/Qwen3-8B tinker/Qwen/Qwen3-30B-A3B tinker/meta-llama/Llama-3.1-70B"
}

claudeOptions() {
    echo "--model ${AGENT_MODEL} --effort ${AGENT_REASONING}"
}

cursorOptions() {
    echo "--model ${AGENT_MODEL}"
}

agyOptions() {
    echo "--model ${AGENT_MODEL} --effort ${AGENT_REASONING}"
}

codexOptions() {
    echo "--model ${AGENT_MODEL} -c model_reasoning_effort=${AGENT_REASONING}"
}

codewhaleOptions() {
    echo "--model ${AGENT_MODEL}"
}

opencodeOptions() {
    echo "--model ${AGENT_MODEL}"
}

# Whether the agent needs a login, and the token or credential payload of the session the user has
# now. Each agent that can answer has a <agent>LoginCheck and a <agent>Token function, the same per
# agent shape as <agent>CLI, <agent>Models and <agent>Options; smi-agent-login-check and
# smi-agent-token say so for an agent that has not.
#
# The token is printed only by <agent>Token, only on stdout, and only because the caller asked for
# it: it is passed on to something that runs elsewhere, such as a remote Argo workflow step.

# The value of a key of a small JSON document on stdin. Each key these two read occurs once in its
# document, so no path is needed; the leading .* anchors on the key itself.
agentJsonString() {
    sed -n 's/.*"'"${1}"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1
}

agentJsonNumber() {
    sed -n 's/.*"'"${1}"'"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1
}

# A bare word value, true or false for a boolean.
agentJsonWord() {
    sed -n 's/.*"'"${1}"'"[[:space:]]*:[[:space:]]*\([a-z][a-z]*\).*/\1/p' | head -n 1
}

claudeConfigDir() {
    if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then
        printf '%s' "${CLAUDE_CONFIG_DIR}"
    else
        printf '%s' "${HOME}/.claude"
    fi
}

claudeCredentialsFile() {
    printf '%s' "$(claudeConfigDir)/.credentials.json"
}

# Status 0 when the user is logged in, 2 when a login is needed, 3 when the CLI is not installed and
# 4 when its answer cannot be read. The reason is on stderr.
claudeLoginCheck() {
    if ! command -v claude > /dev/null 2>&1; then
        echo "The claude CLI is not installed: smi-install-package claude" >&2
        return 3
    fi
    # claude auth status answers JSON and exits 0 whether or not there is a login, so loggedIn is
    # the answer and the status of the command is not.
    AGENT_AUTH_STATUS=$(claude auth status --json 2>/dev/null) || AGENT_AUTH_STATUS=""
    if [ -z "${AGENT_AUTH_STATUS}" ]; then
        echo "claude auth status answered nothing" >&2
        return 4
    fi
    case "$(printf '%s\n' "${AGENT_AUTH_STATUS}" | agentJsonWord loggedIn)" in
        true)
            return 0
            ;;
        false)
            echo "A login is needed: claude auth login" >&2
            return 2
            ;;
        *)
            echo "claude auth status has no loggedIn field" >&2
            return 4
            ;;
    esac
}

# The access token of the session the user has now, on stdout. Status 2 when there is none.
claudeToken() {
    AGENT_CREDENTIALS_FILE=$(claudeCredentialsFile)
    if [ ! -f "${AGENT_CREDENTIALS_FILE}" ]; then
        echo "No ${AGENT_CREDENTIALS_FILE}: claude auth login" >&2
        return 2
    fi
    AGENT_TOKEN=$(agentJsonString accessToken < "${AGENT_CREDENTIALS_FILE}")
    if [ -z "${AGENT_TOKEN}" ]; then
        echo "No accessToken in ${AGENT_CREDENTIALS_FILE}" >&2
        return 2
    fi
    printf '%s\n' "${AGENT_TOKEN}"
}

# When that access token runs out, as seconds since the epoch. The file counts milliseconds.
claudeTokenExpiry() {
    AGENT_CREDENTIALS_FILE=$(claudeCredentialsFile)
    [ -f "${AGENT_CREDENTIALS_FILE}" ] || return 2
    AGENT_EXPIRES_AT=$(agentJsonNumber expiresAt < "${AGENT_CREDENTIALS_FILE}")
    [ -n "${AGENT_EXPIRES_AT}" ] || return 2
    printf '%s' "$(( AGENT_EXPIRES_AT / 1000 ))"
}

# cursor: cursor-agent keeps the session in auth.json of the Cursor configuration directory, two
# JWTs, accessToken and refreshToken, and answers "cursor-agent status --format json" with
# isAuthenticated. The status command exits 0 with a login, so the field is read, as with claude.
# The CLI also takes CURSOR_API_KEY or --api-key; that key is not a session and is not read here.
# Verified against cursor-agent on a logged in machine: the status fields and the two keys of the
# file. Not verified: what the status answers with no login.
cursorConfigDir() {
    if [ -n "${XDG_CONFIG_HOME:-}" ]; then
        printf '%s' "${XDG_CONFIG_HOME}/cursor"
    else
        printf '%s' "${HOME}/.config/cursor"
    fi
}

cursorCredentialsFile() {
    printf '%s' "$(cursorConfigDir)/auth.json"
}

cursorLoginCheck() {
    if ! command -v cursor-agent > /dev/null 2>&1; then
        echo "The cursor-agent CLI is not installed: smi-install-package cursor" >&2
        return 3
    fi
    AGENT_AUTH_STATUS=$(cursor-agent status --format json 2>/dev/null) || AGENT_AUTH_STATUS=""
    if [ -z "${AGENT_AUTH_STATUS}" ]; then
        echo "cursor-agent status answered nothing" >&2
        return 4
    fi
    case "$(printf '%s\n' "${AGENT_AUTH_STATUS}" | agentJsonWord isAuthenticated)" in
        true)
            return 0
            ;;
        false)
            echo "A login is needed: cursor-agent login" >&2
            return 2
            ;;
        *)
            echo "cursor-agent status has no isAuthenticated field" >&2
            return 4
            ;;
    esac
}

cursorToken() {
    AGENT_CREDENTIALS_FILE=$(cursorCredentialsFile)
    if [ ! -f "${AGENT_CREDENTIALS_FILE}" ]; then
        echo "No ${AGENT_CREDENTIALS_FILE}: cursor-agent login" >&2
        return 2
    fi
    AGENT_TOKEN=$(agentJsonString accessToken < "${AGENT_CREDENTIALS_FILE}")
    if [ -z "${AGENT_TOKEN}" ]; then
        echo "No accessToken in ${AGENT_CREDENTIALS_FILE}" >&2
        return 2
    fi
    printf '%s\n' "${AGENT_TOKEN}"
}

# agy: "agy login --status" checks the active authentication mode (OS keyring or
# ~/.gemini/antigravity-cli/antigravity-oauth-token, GEMINI_API_KEY when settings.json has
# "modelProvider": "gemini", or AGY_ADC_AUTH=true), validates credential format and expiry, and
# exits 0 when signed in or 1 otherwise.
#
# agy has no CLI flag or environment variable that accepts a bare Google OAuth access_token. For
# automated Kubernetes/Argo runs, prefer GEMINI_API_KEY with "modelProvider": "gemini" in
# settings.json, or AGY_ADC_AUTH=true with Google Cloud ADC. When forwarding a personal OAuth
# session instead, agyToken prints the complete antigravity-oauth-token JSON on one line (including
# refresh_token) to be mounted at ~/.gemini/antigravity-cli/antigravity-oauth-token with mode 0600.
agyConfigDir() {
    printf '%s' "${HOME}/.gemini/antigravity-cli"
}

agySettingsFile() {
    printf '%s' "$(agyConfigDir)/settings.json"
}

agyTokenFile() {
    printf '%s' "$(agyConfigDir)/antigravity-oauth-token"
}

agyLoginCheck() {
    if ! command -v agy > /dev/null 2>&1; then
        echo "The agy CLI is not installed: smi-install-package antigravity" >&2
        return 3
    fi
    if AGENT_AUTH_STATUS=$(agy login --status 2>&1); then
        return 0
    fi
    if [ -z "${AGENT_AUTH_STATUS}" ]; then
        echo "agy login --status answered nothing" >&2
        return 4
    fi
    case "${AGENT_AUTH_STATUS}" in
        *"not signed in"*|*"expired or revoked"*|*"GEMINI_API_KEY environment variable is not set"*|*"application default credentials (ADC)"*|*"failed to load saved credentials"*)
            printf '%s\n' "${AGENT_AUTH_STATUS}" >&2
            return 2
            ;;
        *)
            printf '%s\n' "${AGENT_AUTH_STATUS}" >&2
            return 4
            ;;
    esac
}

agyToken() {
    if [ "${AGY_ADC_AUTH:-}" = "true" ]; then
        echo "AGY_ADC_AUTH=true uses Google Cloud ADC; pass GOOGLE_APPLICATION_CREDENTIALS instead" >&2
        return 2
    fi
    AGENT_SETTINGS_FILE=$(agySettingsFile)
    if [ -f "${AGENT_SETTINGS_FILE}" ] && [ "$(agentJsonString modelProvider < "${AGENT_SETTINGS_FILE}")" = "gemini" ]; then
        if [ -z "${GEMINI_API_KEY:-}" ]; then
            echo "modelProvider is \"gemini\" in ${AGENT_SETTINGS_FILE}, but GEMINI_API_KEY is not set" >&2
            return 2
        fi
        printf '%s\n' "${GEMINI_API_KEY}"
        return 0
    fi
    AGENT_TOKEN_FILE=$(agyTokenFile)
    if [ ! -f "${AGENT_TOKEN_FILE}" ]; then
        echo "No ${AGENT_TOKEN_FILE}: agy may use the OS keyring or not be logged in; run agy login (or use GEMINI_API_KEY with modelProvider \"gemini\" / AGY_ADC_AUTH=true for remote runs)" >&2
        return 2
    fi
    if [ -z "$(agentJsonString access_token < "${AGENT_TOKEN_FILE}")" ]; then
        echo "No access_token in ${AGENT_TOKEN_FILE}" >&2
        return 2
    fi
    # Print the full credential JSON on one line because agy rejects a bare access_token.
    tr -d '\r\n' < "${AGENT_TOKEN_FILE}"
    printf '\n'
}

agyTokenExpiry() {
    if [ "${AGY_ADC_AUTH:-}" = "true" ]; then
        return 2
    fi
    AGENT_SETTINGS_FILE=$(agySettingsFile)
    if [ -f "${AGENT_SETTINGS_FILE}" ] && [ "$(agentJsonString modelProvider < "${AGENT_SETTINGS_FILE}")" = "gemini" ]; then
        return 2
    fi
    AGENT_TOKEN_FILE=$(agyTokenFile)
    [ -f "${AGENT_TOKEN_FILE}" ] || return 2
    AGENT_EXPIRY=$(agentJsonString expiry < "${AGENT_TOKEN_FILE}")
    [ -n "${AGENT_EXPIRY}" ] || return 2
    if AGENT_EXPIRY_EPOCH=$(date -u -d "${AGENT_EXPIRY}" +%s 2>/dev/null); then
        printf '%s' "${AGENT_EXPIRY_EPOCH}"
        return 0
    fi
    # Fallback for BSD date (macOS): strip fractional seconds and colon in timezone offset.
    AGENT_EXPIRY_NORM=$(printf '%s' "${AGENT_EXPIRY}" | sed 's/\.[0-9][0-9]*//; s/Z$/+0000/; s/\([+-][0-9][0-9]\):\([0-9][0-9]\)$/\1\2/')
    if AGENT_EXPIRY_EPOCH=$(date -u -j -f '%Y-%m-%dT%H:%M:%S%z' "${AGENT_EXPIRY_NORM}" +%s 2>/dev/null); then
        printf '%s' "${AGENT_EXPIRY_EPOCH}"
        return 0
    fi
    return 2
}

# codex: "codex login status" says it in its own exit status, unlike the others, so the status is
# the answer and nothing is parsed. The credentials are auth.json of CODEX_HOME, which holds an
# OPENAI_API_KEY and the tokens id_token, access_token and refresh_token of a ChatGPT login.
# Verified against codex on a logged out machine: "codex login status" prints "Not logged in" and
# exits 1, and no auth.json exists then. NOT VERIFIED: the keys of auth.json with a login, so the
# token command needs a look on a logged in machine.
codexConfigDir() {
    if [ -n "${CODEX_HOME:-}" ]; then
        printf '%s' "${CODEX_HOME}"
    else
        printf '%s' "${HOME}/.codex"
    fi
}

codexCredentialsFile() {
    printf '%s' "$(codexConfigDir)/auth.json"
}

codexLoginCheck() {
    if ! command -v codex > /dev/null 2>&1; then
        echo "The codex CLI is not installed: smi-install-package codex" >&2
        return 3
    fi
    if codex login status > /dev/null 2>&1; then
        return 0
    fi
    echo "A login is needed: codex login" >&2
    return 2
}

codexToken() {
    AGENT_CREDENTIALS_FILE=$(codexCredentialsFile)
    if [ ! -f "${AGENT_CREDENTIALS_FILE}" ]; then
        echo "No ${AGENT_CREDENTIALS_FILE}: codex login" >&2
        return 2
    fi
    AGENT_TOKEN=$(agentJsonString access_token < "${AGENT_CREDENTIALS_FILE}")
    if [ -z "${AGENT_TOKEN}" ]; then
        # An API key login writes OPENAI_API_KEY and no tokens at all.
        AGENT_TOKEN=$(agentJsonString OPENAI_API_KEY < "${AGENT_CREDENTIALS_FILE}")
    fi
    if [ -z "${AGENT_TOKEN}" ]; then
        echo "No access_token and no OPENAI_API_KEY in ${AGENT_CREDENTIALS_FILE}" >&2
        return 2
    fi
    printf '%s\n' "${AGENT_TOKEN}"
}

# opencode: it keeps auth.json under its data directory, one entry per provider, so which entry is
# the token depends on the provider the models of opencodeModels come from. The first access key of
# the file is taken, which is right only when one provider is configured, and "opencode auth list"
# is the check.
# NOT VERIFIED: opencode is not installed here. Both the file name and the key need a look.
opencodeDataDir() {
    if [ -n "${XDG_DATA_HOME:-}" ]; then
        printf '%s' "${XDG_DATA_HOME}/opencode"
    else
        printf '%s' "${HOME}/.local/share/opencode"
    fi
}

opencodeCredentialsFile() {
    printf '%s' "$(opencodeDataDir)/auth.json"
}

opencodeLoginCheck() {
    if ! command -v opencode > /dev/null 2>&1; then
        echo "The opencode CLI is not installed" >&2
        return 3
    fi
    if [ ! -f "$(opencodeCredentialsFile)" ]; then
        echo "A login is needed: opencode auth login" >&2
        return 2
    fi
    return 0
}

opencodeToken() {
    AGENT_CREDENTIALS_FILE=$(opencodeCredentialsFile)
    if [ ! -f "${AGENT_CREDENTIALS_FILE}" ]; then
        echo "No ${AGENT_CREDENTIALS_FILE}: opencode auth login" >&2
        return 2
    fi
    AGENT_TOKEN=$(agentJsonString key < "${AGENT_CREDENTIALS_FILE}")
    if [ -z "${AGENT_TOKEN}" ]; then
        AGENT_TOKEN=$(agentJsonString access < "${AGENT_CREDENTIALS_FILE}")
    fi
    if [ -z "${AGENT_TOKEN}" ]; then
        echo "No key and no access in ${AGENT_CREDENTIALS_FILE}" >&2
        return 2
    fi
    printf '%s\n' "${AGENT_TOKEN}"
}

# codewhale: it is an npm command and its models are DeepSeek ones, so the key it works with is the
# DeepSeek one of the environment, DEEPSEEK_API_KEY, and a file of its own under the home directory
# is the fallback.
# NOT VERIFIED: codewhale is not installed here and nothing of its credential store was read. Both
# the variable and the file name are a best guess and need a look.
codewhaleCredentialsFile() {
    printf '%s' "${HOME}/.codewhale/auth.json"
}

codewhaleLoginCheck() {
    if ! command -v codewhale > /dev/null 2>&1; then
        echo "The codewhale CLI is not installed: smi-install-package codewhale" >&2
        return 3
    fi
    if [ -n "${DEEPSEEK_API_KEY:-}" ] || [ -f "$(codewhaleCredentialsFile)" ]; then
        return 0
    fi
    echo "A login is needed: set DEEPSEEK_API_KEY or log in with codewhale" >&2
    return 2
}

codewhaleToken() {
    if [ -n "${DEEPSEEK_API_KEY:-}" ]; then
        printf '%s\n' "${DEEPSEEK_API_KEY}"
        return 0
    fi
    AGENT_CREDENTIALS_FILE=$(codewhaleCredentialsFile)
    if [ ! -f "${AGENT_CREDENTIALS_FILE}" ]; then
        echo "No DEEPSEEK_API_KEY and no ${AGENT_CREDENTIALS_FILE}" >&2
        return 2
    fi
    AGENT_TOKEN=$(agentJsonString apiKey < "${AGENT_CREDENTIALS_FILE}")
    if [ -z "${AGENT_TOKEN}" ]; then
        echo "No apiKey in ${AGENT_CREDENTIALS_FILE}" >&2
        return 2
    fi
    printf '%s\n' "${AGENT_TOKEN}"
}

requireAgent() {
    if ! command -v "${1}CLI" >/dev/null 2>&1; then
        echo "ERROR: unknown agent: ${1}" >&2
        exit 1
    fi
}

# An agent that has no function of this kind, such as <agent>Token for an agent whose CLI keeps no
# token of its own.
requireAgentFunction() {
    if ! command -v "${1}${2}" > /dev/null 2>&1; then
        echo "ERROR: ${1} has no ${2} support" >&2
        exit 1
    fi
}

requirePromptFile() {
    if [ ! -f "${1}" ]; then
        echo "ERROR: prompt file not found: ${1}" >&2
        exit 1
    fi
}

agentCliOptions() {
    AGENT_TYPE=${1}
    shift
    AGENT_MODEL=""
    AGENT_REASONING=low
    while [ $# -gt 0 ]; do
        case "${1}" in
            --model)
                AGENT_MODEL=${2:?--model needs a value}
                shift 2
                ;;
            --reasoning)
                AGENT_REASONING=${2:?--reasoning needs a value}
                shift 2
                ;;
            *)
                echo "ERROR: unknown option: ${1}" >&2
                exit 1
                ;;
        esac
    done
    AGENT_MODELS=$("${AGENT_TYPE}Models")
    if [ -z "${AGENT_MODEL}" ]; then
        AGENT_MODEL=${AGENT_MODELS%% *}
    fi
    case " ${AGENT_MODELS} " in
        *" ${AGENT_MODEL} "*) ;;
        *)
            echo "ERROR: unknown ${AGENT_TYPE} model: ${AGENT_MODEL} (${AGENT_MODELS})" >&2
            exit 1
            ;;
    esac
    case "${AGENT_REASONING}" in
        low|medium|high) ;;
        *)
            echo "ERROR: unknown reasoning: ${AGENT_REASONING} (low medium high)" >&2
            exit 1
            ;;
    esac
    "${AGENT_TYPE}Options"
}
