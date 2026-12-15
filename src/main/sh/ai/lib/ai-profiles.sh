# The client side of the knowledge app; it runs anywhere - a workstation, an Argo workflow step -
# and needs only the URL and a way to authenticate, never files of the API machine:
#   AI_KNOWLEDGE_APP_URL     the service, default http://localhost:8800
#   JWT_TOKEN                a ready Bearer token (smi-jwt-create on an admin machine), or
#   SMI_SECURITY_JWT_SECRET  the HS256 secret the service verifies with - the same variable the
#                            setmy.info Elixir service reads - a token for this run is made with it
#   AI_KNOWLEDGE_APP_TENANT  optional tenantId claim of that token
#   AI_ERROR_FILE            where failures are appended, default $(smi-home-location)/ai.err
# The profiles: ./ai.profiles of the working directory (committed with the project), then the
# arguments, then default; see executeAis.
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
# The user's own profiles, looked up beside the knowledge app's by the same file names.
AI_LOCAL_PROFILES_DIR="$(smi-home-location)/profiles/ai"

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

# The profiles of one run: the entries of ./ai.profiles (the project's, committed with it; words
# separated by spaces or new lines, # starts a comment), then the arguments, then default unless
# one was listed. An entry is name or name:cat1,cat2 and becomes the units name, or name:cat1 and
# name:cat2 - the files the knowledge app reads, name.md and name-cat1.md, name-cat2.md. Each unit
# is fetched and printed once, however often the file and the arguments list it.
executeAis() {
    _AI_UNITS=""
    _AI_PROJECT=""
    if [ -f "ai.profiles" ]; then
        _AI_PROJECT="$(sed 's/#.*//' "ai.profiles" | tr '\t\r\n' '   ')"
    fi
    set -f
    for _AI_ENTRY in ${_AI_PROJECT} "$@"; do
        _aiAddEntry "${_AI_ENTRY}"
    done
    set +f
    case " ${_AI_UNITS} " in
        *" default "* | *" default:"*) ;;
        *) _aiAddUnit default ;;
    esac
    unset _AI_PROJECT _AI_ENTRY

    # Source ai.sh if present in current folder for variable overrides
    if [ -f "ai.sh" ]; then
        . ./ai.sh
    fi
    _aiToken

    for _AI_UNIT in ${_AI_UNITS}; do
        executeAi "${_AI_UNIT}"
    done
    unset _AI_UNIT _AI_UNITS
}

_aiAddEntry() {
    _AI_NAME="${1%%:*}"
    case "${1}" in
        *:*) _AI_CATS="$(printf '%s' "${1#*:}" | tr ',' ' ')" ;;
        *) _AI_CATS="" ;;
    esac
    if [ -z "${_AI_CATS}" ]; then
        _aiAddUnit "${_AI_NAME}"
    else
        for _AI_CAT in ${_AI_CATS}; do
            _aiAddUnit "${_AI_NAME}:${_AI_CAT}"
        done
    fi
    unset _AI_NAME _AI_CATS _AI_CAT
}

# Adds a unit once; a name or category outside [A-Za-z0-9_.-], or starting with a dot, is skipped
# (into the error file), as the knowledge app refuses it too.
_aiAddUnit() {
    case "${1}" in
        "" | :* | *: | .* | *:.* | *[!A-Za-z0-9_.:-]* | *:*:*)
            _aiError "not a profile name, skipped: ${1}"
            return 0
            ;;
    esac
    case " ${_AI_UNITS} " in
        *" ${1} "*) ;;
        *) _AI_UNITS="${_AI_UNITS:+${_AI_UNITS} }${1}" ;;
    esac
}

# One unit, name or name:cat: the knowledge app's text, then the user's own file, the same name.
executeAi() {
    _AI_NAME="${1%%:*}"
    case "${1}" in
        *:*)
            _AI_CAT="${1#*:}"
            _AI_REQUEST="{\"ai\": [{\"name\": \"${_AI_NAME}\", \"categories\": [\"${_AI_CAT}\"]}]}"
            _AI_FILE_NAME="${_AI_NAME}-${_AI_CAT}.md"
            ;;
        *)
            _AI_REQUEST="{\"ai\": [{\"name\": \"${_AI_NAME}\"}]}"
            _AI_FILE_NAME="${_AI_NAME}.md"
            ;;
    esac

    if [ -n "${JWT_TOKEN}" ]; then
        # An error answer (401, 422, 503) or no connection: nothing on stdout, curl's reason and
        # one line in AI_ERROR_FILE.
        if _AI_BODY="$(curl -sS --fail -X POST "${AI_KNOWLEDGE_APP_URL}/api/ai" \
            -H "Content-Type: application/json" \
            -H "Accept: text/markdown" \
            -H "Authorization: Bearer ${JWT_TOKEN}" \
            -d "${_AI_REQUEST}" 2>>"${AI_ERROR_FILE}")"; then
            if [ -n "${_AI_BODY}" ]; then
                printf '%s\n' "${_AI_BODY}" | envsubst
            fi
        else
            _aiWarnOnce "request-${1}" "${AI_KNOWLEDGE_APP_URL}/api/ai failed for profile ${1}"
        fi
    else
        _aiWarnOnce "no-token" "neither JWT_TOKEN nor SMI_SECURITY_JWT_SECRET set, knowledge app skipped"
    fi

    if [ -f "${AI_LOCAL_PROFILES_DIR}/${_AI_FILE_NAME}" ]; then
        envsubst < "${AI_LOCAL_PROFILES_DIR}/${_AI_FILE_NAME}"
    fi
    unset _AI_NAME _AI_CAT _AI_REQUEST _AI_FILE_NAME _AI_BODY
}
