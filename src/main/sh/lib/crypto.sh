
ENCRYPTED_FILE_SUFFIX=enc
# 600 000 iterations meets NIST SP 800-132 / OWASP 2023 minimum for PBKDF2-SHA-256
ENCRYPTION_ITERATIONS=600000

copyFileMode() {
    chmod "$(stat -c '%a' "${1}" 2>/dev/null || stat -f '%Lp' "${1}")" "${2}"
}

encryptFile() {
    FILE_NAME="${1}"
    if [ ! -f "${FILE_NAME}" ]; then
        printf 'ERROR: "%s" does not exist or is not a regular file.\n' "${FILE_NAME}" >&2
        exit 1
    fi

    ENCRYPTED_FILE="${FILE_NAME}.${ENCRYPTED_FILE_SUFFIX}"
    HMAC_FILE="${ENCRYPTED_FILE}.hmac"

    printf 'Enter passphrase: ' >&2
    stty -echo 2>/dev/null
    read PASSPHRASE
    stty echo 2>/dev/null
    printf '\n' >&2

    printf 'Repeat passphrase: ' >&2
    stty -echo 2>/dev/null
    read PASSPHRASE2
    stty echo 2>/dev/null
    printf '\n' >&2

    if [ "${PASSPHRASE}" != "${PASSPHRASE2}" ]; then
        printf 'ERROR: passphrases do not match.\n' >&2
        exit 1
    fi

    printf '%s\n' "${PASSPHRASE}" | \
        openssl enc -aes-256-cbc -salt -pbkdf2 -md sha256 \
            -iter "${ENCRYPTION_ITERATIONS}" \
            -in "${FILE_NAME}" -out "${ENCRYPTED_FILE}" -pass stdin
    RESULT_CODE=${?}

    if [ "${RESULT_CODE}" -ne 0 ] || [ ! -s "${ENCRYPTED_FILE}" ]; then
        printf 'ERROR: encryption failed or produced an empty file.\n' >&2
        rm -f "${ENCRYPTED_FILE}"
        exit 2
    fi

    openssl dgst -sha512 -hmac "${PASSPHRASE}" "${ENCRYPTED_FILE}" \
        | awk '{print $NF}' > "${HMAC_FILE}"

    if [ ! -s "${HMAC_FILE}" ]; then
        printf 'ERROR: HMAC generation failed.\n' >&2
        rm -f "${ENCRYPTED_FILE}" "${HMAC_FILE}"
        exit 2
    fi

    copyFileMode "${FILE_NAME}" "${ENCRYPTED_FILE}"
    copyFileMode "${FILE_NAME}" "${HMAC_FILE}"
    rm "${FILE_NAME}"
}

decryptFile() {
    ENCRYPTED_FILE="${1}"
    OUTPUT="${2:-}"
    if [ ! -f "${ENCRYPTED_FILE}" ]; then
        printf 'ERROR: "%s" does not exist or is not a regular file.\n' "${ENCRYPTED_FILE}" >&2
        exit 1
    fi

    HMAC_FILE="${ENCRYPTED_FILE}.hmac"
    if [ ! -f "${HMAC_FILE}" ]; then
        printf 'ERROR: integrity file "%s" not found.\n' "${HMAC_FILE}" >&2
        exit 1
    fi

    if [ -z "${OUTPUT}" ]; then
        DECRYPTED_FILE="${ENCRYPTED_FILE%.${ENCRYPTED_FILE_SUFFIX}}"
    else
        DECRYPTED_FILE="${OUTPUT}"
    fi

    if [ "${DECRYPTED_FILE}" != "-" ] && [ -e "${DECRYPTED_FILE}" ]; then
        printf 'ERROR: "%s" exists already, it is not overwritten.\n' "${DECRYPTED_FILE}" >&2
        exit 1
    fi

    printf 'Enter passphrase: ' >&2
    stty -echo 2>/dev/null
    read PASSPHRASE
    stty echo 2>/dev/null
    printf '\n' >&2

    EXPECTED_HMAC=$(cat "${HMAC_FILE}")
    ACTUAL_HMAC=$(openssl dgst -sha512 -hmac "${PASSPHRASE}" "${ENCRYPTED_FILE}" \
        | awk '{print $NF}')

    if [ "${EXPECTED_HMAC}" != "${ACTUAL_HMAC}" ]; then
        printf 'ERROR: integrity check failed. File may be corrupted or tampered with.\n' >&2
        exit 3
    fi

    if [ "${DECRYPTED_FILE}" = "-" ]; then
        # Standard output: no file. Messages go to standard error, the output is the decrypted content only.
        printf '%s\n' "${PASSPHRASE}" | \
            openssl enc -d -aes-256-cbc -pbkdf2 -md sha256 \
                -iter "${ENCRYPTION_ITERATIONS}" \
                -in "${ENCRYPTED_FILE}" -pass stdin
        RESULT_CODE=${?}
    else
        printf '%s\n' "${PASSPHRASE}" | \
            openssl enc -d -aes-256-cbc -pbkdf2 -md sha256 \
                -iter "${ENCRYPTION_ITERATIONS}" \
                -in "${ENCRYPTED_FILE}" -out "${DECRYPTED_FILE}" -pass stdin
        RESULT_CODE=${?}
    fi

    if [ "${RESULT_CODE}" -ne 0 ]; then
        printf 'ERROR: decryption failed.\n' >&2
        # The file of this run only: an existing one stopped the decryption above
        if [ "${DECRYPTED_FILE}" != "-" ]; then
            rm -f "${DECRYPTED_FILE}"
        fi
        exit 2
    fi

    if [ "${DECRYPTED_FILE}" != "-" ]; then
        copyFileMode "${ENCRYPTED_FILE}" "${DECRYPTED_FILE}"
    fi
}
