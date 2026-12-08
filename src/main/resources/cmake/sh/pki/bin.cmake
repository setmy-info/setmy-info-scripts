# PLACEHOLDER-BEGIN #
MESSAGE("-- pki bin.cmake")

INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-generate-pepper"     DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-generate-master-key" DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-pki-generate-salt"       DESTINATION bin)

# PLACEHOLDER-END #
