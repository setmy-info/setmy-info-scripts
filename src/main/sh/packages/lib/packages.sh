SYSTEM_PACKAGES_DIR=$(smi-packages-location)
HOME_PACKAGES_DIR=$(smi-home-packages-location)
PACKAGE_SUFFIX=package
SMI_OPT_DIR=${SMI_OPT_DIR:-/opt}
[ "$(id -u)" -eq 0 ] && SMI_SUDO=${SMI_SUDO-} || SMI_SUDO=${SMI_SUDO-sudo}

createHomePackagesFolder() {
    mkdir -p ${HOME_PACKAGES_DIR}
}

downloadPackages() {
    INSTALLABLE_PACKAGES=${*}
    for INSTALLABLE_PACKAGE in ${INSTALLABLE_PACKAGES}; do
        downloadPackage ${INSTALLABLE_PACKAGE}
    done
}

buildPackages() {
    INSTALLABLE_PACKAGES=${*}
    for INSTALLABLE_PACKAGE in ${INSTALLABLE_PACKAGES}; do
        buildPackage ${INSTALLABLE_PACKAGE}
    done
}

upgradePackages() {
    INSTALLABLE_PACKAGES=${*}
    UPGRADE_RESULT=0
    for INSTALLABLE_PACKAGE in ${INSTALLABLE_PACKAGES}; do
        upgradePackage ${INSTALLABLE_PACKAGE} || UPGRADE_RESULT=1
    done
    return ${UPGRADE_RESULT}
}

installPackages() {
    INSTALLABLE_PACKAGES=${*}
    checkOptDir ${INSTALLABLE_PACKAGES} || return 1
    for INSTALLABLE_PACKAGE in ${INSTALLABLE_PACKAGES}; do
        installPackage ${INSTALLABLE_PACKAGE}
    done
    return 0
}

# SMI_OPT_DIR other than /opt installs into another directory, such as the alternative share. Only packages whose
# definition uses SMI_OPT_DIR can do that; before anything is installed, every package is checked and the directory
# is made, so a list with one package that cannot installs nothing. SMI_SUDO empty installs without sudo.
checkOptDir() {
    [ "${SMI_OPT_DIR}" != "/opt" ] || return 0
    case "${SMI_OPT_DIR}" in
        /*) ;;
        *) echo "SMI_OPT_DIR must be an absolute directory: ${SMI_OPT_DIR}" >&2; return 1 ;;
    esac
    OPT_DIR_REFUSED=
    for OPT_DIR_PACKAGE in ${*}; do
        OPT_DIR_FILES=$(ls "${SYSTEM_PACKAGES_DIR}/${OPT_DIR_PACKAGE}.${PACKAGE_SUFFIX}" "${HOME_PACKAGES_DIR}/${OPT_DIR_PACKAGE}.${PACKAGE_SUFFIX}" 2> /dev/null)
        if [ -z "${OPT_DIR_FILES}" ]; then
            OPT_DIR_REFUSED="${OPT_DIR_REFUSED} ${OPT_DIR_PACKAGE}(unknown)"
        elif ! grep -qs 'SMI_OPT_DIR' ${OPT_DIR_FILES}; then
            OPT_DIR_REFUSED="${OPT_DIR_REFUSED} ${OPT_DIR_PACKAGE}"
        fi
    done
    if [ -n "${OPT_DIR_REFUSED}" ]; then
        echo "Not installable into SMI_OPT_DIR=${SMI_OPT_DIR}, only into /opt:${OPT_DIR_REFUSED}; nothing installed" >&2
        return 1
    fi
    ${SMI_SUDO} mkdir -p "${SMI_OPT_DIR}" || { echo "Cannot make SMI_OPT_DIR=${SMI_OPT_DIR}" >&2; return 1; }
    if [ -z "${SMI_SUDO}" ] && [ ! -w "${SMI_OPT_DIR}" ]; then
        echo "SMI_OPT_DIR=${SMI_OPT_DIR} is not writable without sudo: leave SMI_SUDO unset to use sudo" >&2
        return 1
    fi
    echo "Installing into ${SMI_OPT_DIR}"
}

# Prefix of the functions of a package: a - of the package name is _ in the function names, because sh does not
# allow - in a function name. opensearch-dashboard.package has opensearch_dashboard_install_func.
packageFunctionPrefix() {
    echo "${1}" | tr '-' '_'
}

downloadPackage() {
    PACKAGE_NAME=${1}
    PACKAGE_FUNCTION_PREFIX=$(packageFunctionPrefix ${PACKAGE_NAME})
    echo "Downloading package: ${PACKAGE_NAME}"
    includePackage ${PACKAGE_NAME}
    ${PACKAGE_FUNCTION_PREFIX}_download_func
}

buildPackage() {
    PACKAGE_NAME=${1}
    PACKAGE_FUNCTION_PREFIX=$(packageFunctionPrefix ${PACKAGE_NAME})
    includePackage ${PACKAGE_NAME}
    if command -v ${PACKAGE_FUNCTION_PREFIX}_build_func > /dev/null 2>&1; then
        echo "Building package: ${PACKAGE_NAME}"
        ${PACKAGE_FUNCTION_PREFIX}_build_func
    else
        echo "Nothing to build for package: ${PACKAGE_NAME}"
    fi
}

# A package upgrades in place only when it has an upgrade function; the others are upgraded by installing the
# new version, which smi-install-package does.
upgradePackage() {
    PACKAGE_NAME=${1}
    PACKAGE_FUNCTION_PREFIX=$(packageFunctionPrefix ${PACKAGE_NAME})
    includePackage ${PACKAGE_NAME}
    if command -v ${PACKAGE_FUNCTION_PREFIX}_upgrade_func > /dev/null 2>&1; then
        echo "Upgrading package: ${PACKAGE_NAME}"
        ${PACKAGE_FUNCTION_PREFIX}_upgrade_func
    else
        echo "No upgrade step for package: ${PACKAGE_NAME}, smi-install-package ${PACKAGE_NAME} installs the new version" >&2
        return 1
    fi
}

installPackage() {
    PACKAGE_NAME=${1}
    PACKAGE_FUNCTION_PREFIX=$(packageFunctionPrefix ${PACKAGE_NAME})
    echo "Installing package: ${PACKAGE_NAME}"
    includePackage ${PACKAGE_NAME}
    ${PACKAGE_FUNCTION_PREFIX}_install_func
}

includePackages() {
    INCLUDE_PACKAGES=${*}
    for PACKAGE_NAME in ${INCLUDE_PACKAGES}; do
        includePackage ${PACKAGE_NAME}
    done
}

includePackage() {
    PACKAGE_NAME=${1}
    SYS_PACKAGE_FILE_NAME=${SYSTEM_PACKAGES_DIR}/${PACKAGE_NAME}.${PACKAGE_SUFFIX}
    HOME_PACKAGE_FILE_NAME=${HOME_PACKAGES_DIR}/${PACKAGE_NAME}.${PACKAGE_SUFFIX}
    if [ -f "${SYS_PACKAGE_FILE_NAME}" ]; then
        . ${SYS_PACKAGE_FILE_NAME}
    fi
    if [ -f "${HOME_PACKAGE_FILE_NAME}" ]; then
        . ${HOME_PACKAGE_FILE_NAME}
    fi
}

# verifySha256 FILE SHA256: checks a download against its published SHA-256; a mismatching file is removed, so
# the next download fetches it again instead of installing it.
verifySha256() {
    if echo "${2}  ${1}" | sha256sum -c -; then
        return 0
    fi
    echo "SHA-256 mismatch, removed: ${1}" >&2
    rm -f "${1}"
    return 1
}

# makeOptLink LINK DIRECTORY: a link in the same directory as its target is relative, maven -> apache-maven-3.10.3,
# so it also resolves where the directory is mounted elsewhere, as the alternative share is.
makeOptLink() {
    PACKAGE_OPT_LINK=${1%/}
    PACKAGE_OPT_DIR=${2%/}
    if [ "${PACKAGE_OPT_LINK%/*}" = "${PACKAGE_OPT_DIR%/*}" ]; then
        PACKAGE_OPT_TARGET=${PACKAGE_OPT_DIR##*/}
    else
        PACKAGE_OPT_TARGET=${PACKAGE_OPT_DIR}
    fi
    ${SMI_SUDO} rm -f ${PACKAGE_OPT_LINK}
    ${SMI_SUDO} ln -sfn ${PACKAGE_OPT_TARGET} ${PACKAGE_OPT_LINK}
}
