# The client side of the knowledge app; it runs anywhere - a workstation, an Argo workflow step -
# and needs only the URL and a way to authenticate, never files of the API machine:
#   AI_KNOWLEDGE_APP_URL     the service, default http://localhost:8800
#   JWT_TOKEN                a ready Bearer token (smi-jwt-create on an admin machine), or
#   SMI_SECURITY_JWT_SECRET  the HS256 secret the service verifies with - the same variable the
#                            setmy.info Elixir service reads - a token for this run is made with it
#   AI_KNOWLEDGE_APP_TENANT  optional tenantId claim of that token
#   AI_ERROR_FILE            where failures are appended, default $(smi-home-location)/ai.err
# ai is quiet: stdout is profile text only, nothing goes to stderr; every failure is one line in
# AI_ERROR_FILE (never a token or a secret).
_AI_ENV_URL="${AI_KNOWLEDGE_APP_URL}"
_AI_ENV_ERROR_FILE="${AI_ERROR_FILE}"
_AI_ETC_CONF="$(smi-etc-location)/ai.conf"
_AI_HOME_CONF="$(smi-home-location)/ai.conf"
if [ -f "${_AI_ETC_CONF}" ]; then
    . "${_AI_ETC_CONF}"
fi
if [ -f "${_AI_HOME_CONF}" ]; then
    . "${_AI_HOME_CONF}"
fi
unset _AI_ETC_CONF _AI_HOME_CONF
# The environment wins over the config files.
AI_KNOWLEDGE_APP_URL="${_AI_ENV_URL:-${AI_KNOWLEDGE_APP_URL:-http://localhost:8800}}"
unset _AI_ENV_URL
AI_ERROR_FILE="${_AI_ENV_ERROR_FILE:-${AI_ERROR_FILE:-$(smi-home-location)/ai.err}}"
unset _AI_ENV_ERROR_FILE

# Appends "<UTC time> ai: <message>" to AI_ERROR_FILE; a file that cannot be written is ignored.
_aiError() {
    {
        mkdir -p "$(dirname "${AI_ERROR_FILE}")" &&
            printf '%s ai: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1}" >> "${AI_ERROR_FILE}"
    } 2>/dev/null
}

# JWT_TOKEN as given, otherwise one short lived HS256 token for this run from SMI_SECURITY_JWT_SECRET
# (made once, kept in JWT_TOKEN for the next profiles). The secret goes to smi-jwt-create in its
# environment, never as an argument.
_aiToken() {
    if [ -n "${JWT_TOKEN}" ] || [ -z "${SMI_SECURITY_JWT_SECRET}" ] || [ -n "${_AI_TOKEN_TRIED}" ]; then
        return 0
    fi
    _AI_TOKEN_TRIED=1
    # Only a successful run's single line is a token; anything else is dropped, never printed.
    if [ -n "${AI_KNOWLEDGE_APP_TENANT}" ]; then
        _AI_TOKEN="$(SMI_SECURITY_JWT_SECRET="${SMI_SECURITY_JWT_SECRET}" smi-jwt-create --expires 10m \
            --sub "${USER:-ai}" --tenant "${AI_KNOWLEDGE_APP_TENANT}" 2>>"${AI_ERROR_FILE}")" || _AI_TOKEN=""
    else
        _AI_TOKEN="$(SMI_SECURITY_JWT_SECRET="${SMI_SECURITY_JWT_SECRET}" smi-jwt-create --expires 10m \
            --sub "${USER:-ai}" 2>>"${AI_ERROR_FILE}")" || _AI_TOKEN=""
    fi
    case "${_AI_TOKEN}" in
        *.*.*) JWT_TOKEN="${_AI_TOKEN}" ;;
        *) _aiError "no token could be made from SMI_SECURITY_JWT_SECRET (smi-jwt-create)" ;;
    esac
    unset _AI_TOKEN
}

# A failure once per run, into AI_ERROR_FILE; stdout carries profile text only.
_aiWarnOnce() {
    case " ${_AI_WARNED} " in
        *" ${1} "*) return 0 ;;
    esac
    _AI_WARNED="${_AI_WARNED} ${1}"
    _aiError "${2}"
}

executeAis() {
    DEFAULT_INCLUDED=0
    for PRINTABLE_AI_PROFILE in ${*}; do
        executeAi ${PRINTABLE_AI_PROFILE}
        if [ "${PRINTABLE_AI_PROFILE%%:*}" = "default" ]; then
            DEFAULT_INCLUDED=1
        fi
    done
    if [ ${DEFAULT_INCLUDED} -eq 0 ]; then
        executeAi default
    fi
}

_buildCategoriesJson() {
    CATS="${1}"
    JSON_CATS="["
    FIRST=1
    OLD_IFS="${IFS}"
    IFS=','
    for CAT in ${CATS}; do
        if [ ${FIRST} -eq 0 ]; then
            JSON_CATS="${JSON_CATS},"
        fi
        JSON_CATS="${JSON_CATS}\"${CAT}\""
        FIRST=0
    done
    IFS="${OLD_IFS}"
    JSON_CATS="${JSON_CATS}]"
    echo "${JSON_CATS}"
}

executeAi() {
    PRINTABLE_AI_PROFILE="${1}"

    # Parse name:cat1,cat2 format
    PROFILE_NAME="${PRINTABLE_AI_PROFILE%%:*}"
    if echo "${PRINTABLE_AI_PROFILE}" | grep -q ':'; then
        PROFILE_CATS="${PRINTABLE_AI_PROFILE#*:}"
    else
        PROFILE_CATS=""
    fi

    # Source ai.sh if present in current folder for variable overrides
    if [ -f "ai.sh" ]; then
        . ./ai.sh
    fi

    _aiToken

    # Fetch profile from remote knowledge app (REST first)
    if [ -n "${JWT_TOKEN}" ]; then
        # Build JSON request body
        if [ -n "${PROFILE_CATS}" ]; then
            CATS_JSON=$(_buildCategoriesJson "${PROFILE_CATS}")
            REQUEST_BODY="{\"ai\": [{\"name\": \"${PROFILE_NAME}\", \"categories\": ${CATS_JSON}}]}"
        else
            REQUEST_BODY="{\"ai\": [{\"name\": \"${PROFILE_NAME}\"}]}"
        fi

        # An error answer (401, 422, 503) or no connection: nothing on stdout, curl's reason and
        # one line in AI_ERROR_FILE.
        if _AI_BODY="$(curl -sS --fail -X POST "${AI_KNOWLEDGE_APP_URL}/api/ai" \
            -H "Content-Type: application/json" \
            -H "Accept: text/markdown" \
            -H "Authorization: Bearer ${JWT_TOKEN}" \
            -d "${REQUEST_BODY}" 2>>"${AI_ERROR_FILE}")"; then
            if [ -n "${_AI_BODY}" ]; then
                printf '%s\n' "${_AI_BODY}" | envsubst
            fi
        else
            _aiWarnOnce "request-${PROFILE_NAME}" "${AI_KNOWLEDGE_APP_URL}/api/ai failed for profile ${PROFILE_NAME}"
        fi
        unset _AI_BODY
    else
        _aiWarnOnce "no-token" "neither JWT_TOKEN nor SMI_SECURITY_JWT_SECRET set, knowledge app skipped"
    fi

    # Load local profile from user home ai folder
    _AI_LOCAL_FILE="${HOME}/.setmy.info/profiles/ai/${PROFILE_NAME}.md"
    if [ -f "${_AI_LOCAL_FILE}" ]; then
        envsubst < "${_AI_LOCAL_FILE}"
    fi
    unset _AI_LOCAL_FILE
}
