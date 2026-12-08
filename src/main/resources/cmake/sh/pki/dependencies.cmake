# PLACEHOLDER-BEGIN #
MESSAGE("-- pki dependencies.cmake")

ADD_DEPENDENCIES(build buildPKIMan buildPKIBin buildPKIElixirLib)
ADD_DEPENDENCIES(buildPKIMan makeDirectories)
ADD_DEPENDENCIES(buildPKIBin makeDirectories)
ADD_DEPENDENCIES(buildPKIElixirLib makeDirectories)

# PLACEHOLDER-END #
