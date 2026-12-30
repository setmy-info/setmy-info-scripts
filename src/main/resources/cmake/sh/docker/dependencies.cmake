# PLACEHOLDER-BEGIN #
MESSAGE("-- docker dependencies.cmake")

ADD_DEPENDENCIES(build buildDockerMan buildDockerShellScripts buildDockerLibShells)
ADD_DEPENDENCIES(buildDockerMan makeDirectories)
ADD_DEPENDENCIES(buildDockerShellScripts makeDirectories)
ADD_DEPENDENCIES(buildDockerLibShells makeDirectories)

# PLACEHOLDER-END #