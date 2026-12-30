# PLACEHOLDER-BEGIN #
MESSAGE("-- term dependencies.cmake")

ADD_DEPENDENCIES(build buildTermMan buildProfiles)
ADD_DEPENDENCIES(buildTermMan makeDirectories)
ADD_DEPENDENCIES(buildProfiles makeDirectories)

# PLACEHOLDER-END #
