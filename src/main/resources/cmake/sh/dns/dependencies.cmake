# PLACEHOLDER-BEGIN #
MESSAGE("-- dns dependencies.cmake")

ADD_DEPENDENCIES(build buildDnsMan buildDnsShellScripts buildDnsLibShells)

ADD_DEPENDENCIES(buildDnsMan          makeDirectories)
ADD_DEPENDENCIES(buildDnsShellScripts makeDirectories)
ADD_DEPENDENCIES(buildDnsLibShells    makeDirectories)

# PLACEHOLDER-END #
