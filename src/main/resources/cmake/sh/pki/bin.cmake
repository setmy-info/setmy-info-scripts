# PLACEHOLDER-BEGIN #
MESSAGE("-- pki bin.cmake")

INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-generate-pepper"     DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-generate-key"        DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-generate-salt"       DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-password-hmac"       DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-argon2id"            DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-aes-256-gcm-encrypt" DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-aes-256-gcm-decrypt" DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-data-encrypt"        DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-data-decrypt"        DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-data-encrypt-dir"    DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-generate-signing-keys" DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-signing-public-pem"  DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-signing-private-pem" DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-jwt-create"              DESTINATION bin)

# PLACEHOLDER-END #
