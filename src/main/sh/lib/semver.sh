# Copyright (C) 2026 Imre Tabur <imre.tabur@mail.ee>

# Semantic versioning, https://semver.org : MAJOR.MINOR.PATCH, numbers without leading zeros,
# optionally followed by a -PRE_RELEASE and a +BUILD part, such as 1.2.3, 1.2.3-rc.1 or 1.2.3+b5.
#
# The library knows nothing about any project: it reads and computes version strings only. Reading
# the version of a project is the doVersionRead function of its .new-version file, see
# smi-current-version(1), and writing it is doVersionChange, see smi-new-version(1).

SEMVER_PATTERN='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'

isSemanticVersion() {
    printf '%s\n' "${1}" | grep -Eq "${SEMVER_PATTERN}"
}

# 1.2.3-rc.1+b5 -> 1.2.3
semverCore() {
    SEMVER_VALUE=${1%%+*}
    printf '%s' "${SEMVER_VALUE%%-*}"
}

semverMajor() {
    semverCore "${1}" | cut -d. -f1
}

semverMinor() {
    semverCore "${1}" | cut -d. -f2
}

semverPatch() {
    semverCore "${1}" | cut -d. -f3
}

# 1.2.3-rc.1+b5 -> rc.1 , 1.2.3+b5 -> empty
semverPreRelease() {
    SEMVER_VALUE=${1%%+*}
    case "${SEMVER_VALUE}" in
        *-*) printf '%s' "${SEMVER_VALUE#*-}" ;;
        *) printf '%s' "" ;;
    esac
}

semverIsLevel() {
    case "$(printf '%s' "${1}" | tr 'A-Z' 'a-z')" in
        major|minor|patch) return 0 ;;
        *) return 1 ;;
    esac
}

# semverNext LEVEL VERSION prints the version that starts the next MAJOR, MINOR or PATCH line, in
# upper or lower case:
#
#   major   1.2.3 -> 2.0.0   a release that is not compatible with the one before it, so the minor
#                            and the patch part start over
#   minor   1.2.3 -> 1.3.0   a compatible release with new work in it, so the patch part starts over
#   patch   1.2.3 -> 1.2.4   a release with fixes only
#
# A pre-release is the version it precedes, so releasing it is dropping the pre-release part when
# the lower parts are already zero: patch of 1.2.3-rc.1 is 1.2.3, minor of 1.2.0-rc.1 is 1.2.0 and
# major of 2.0.0-rc.1 is 2.0.0, while minor of 1.2.3-rc.1 is still 1.3.0. Build metadata is dropped,
# semver giving it no precedence. An unknown level exits 1.
semverNext() {
    SEMVER_LEVEL=$(printf '%s' "${1}" | tr 'A-Z' 'a-z')
    SEMVER_NEXT_MAJOR=$(semverMajor "${2}")
    SEMVER_NEXT_MINOR=$(semverMinor "${2}")
    SEMVER_NEXT_PATCH=$(semverPatch "${2}")
    SEMVER_NEXT_PRE_RELEASE=$(semverPreRelease "${2}")
    case "${SEMVER_LEVEL}" in
        major)
            if [ -n "${SEMVER_NEXT_PRE_RELEASE}" ] && [ "${SEMVER_NEXT_MINOR}" = "0" ] && [ "${SEMVER_NEXT_PATCH}" = "0" ]; then
                echo "${SEMVER_NEXT_MAJOR}.0.0"
            else
                echo "$((SEMVER_NEXT_MAJOR + 1)).0.0"
            fi
            ;;
        minor)
            if [ -n "${SEMVER_NEXT_PRE_RELEASE}" ] && [ "${SEMVER_NEXT_PATCH}" = "0" ]; then
                echo "${SEMVER_NEXT_MAJOR}.${SEMVER_NEXT_MINOR}.0"
            else
                echo "${SEMVER_NEXT_MAJOR}.$((SEMVER_NEXT_MINOR + 1)).0"
            fi
            ;;
        patch)
            if [ -n "${SEMVER_NEXT_PRE_RELEASE}" ]; then
                echo "${SEMVER_NEXT_MAJOR}.${SEMVER_NEXT_MINOR}.${SEMVER_NEXT_PATCH}"
            else
                echo "${SEMVER_NEXT_MAJOR}.${SEMVER_NEXT_MINOR}.$((SEMVER_NEXT_PATCH + 1))"
            fi
            ;;
        *)
            return 1
            ;;
    esac
}
