# PLACEHOLDER-BEGIN #
MESSAGE("-- ai lib.cmake")

INSTALL(FILES "${LIBRARY_OUTPUT_PATH}/ai-profiles.sh"           DESTINATION lib)
INSTALL(FILES "${LIBRARY_OUTPUT_PATH}/ai-agents.sh"             DESTINATION lib)
INSTALL(FILES "${LIBRARY_OUTPUT_PATH}/ai-profile-render.groovy" DESTINATION lib)
INSTALL(FILES "${LIBRARY_OUTPUT_PATH}/smi-hf-common.sh"         DESTINATION lib)
INSTALL(FILES "${LIBRARY_OUTPUT_PATH}/smi-hf-allowlist.conf"    DESTINATION lib)

# PLACEHOLDER-END #
