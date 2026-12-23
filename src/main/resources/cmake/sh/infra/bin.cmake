# PLACEHOLDER-BEGIN #
MESSAGE("-- infra bin.cmake")

INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-location"                   DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-argo-location"                  DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-pvc-name"                   DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-workflow-workspace-location"    DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-workflow-ai-workspace-location" DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-packages-shared-location"       DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-zfs-org-create"                 DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-secret-set"                 DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-configmap-set"              DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-jobs-location"              DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-home-jobs-location"         DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-job-location"               DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-job-apply"                  DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-job-dir"                    DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-volume-location"            DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-volume-location-prefix"     DESTINATION bin)
INSTALL(PROGRAMS "${BINARY_OUTPUT_PATH}/smi-k8s-download"                   DESTINATION bin)

# PLACEHOLDER-END #
