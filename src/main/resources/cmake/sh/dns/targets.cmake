# PLACEHOLDER-BEGIN #
MESSAGE("-- dns targets.cmake")

ADD_CUSTOM_TARGET(buildDnsMan          cp ${DNS_MAN_SOURCES_PATH}/man1/*.1 ${MAN_OUTPUT_PATH}/man1 && gzip -f ${MAN_OUTPUT_PATH}/man1/*.1)
ADD_CUSTOM_TARGET(buildDnsShellScripts cp ${MAIN_SH_SOURCES_PATH}/dns/bin/* ${BINARY_OUTPUT_PATH})
ADD_CUSTOM_TARGET(buildDnsLibShells    cp ${MAIN_SH_SOURCES_PATH}/dns/lib/*.sh ${LIBRARY_OUTPUT_PATH})

# PLACEHOLDER-END #
