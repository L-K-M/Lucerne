# cpack runs this after writing the .deb. Its Qt dependencies have the names of
# the system it was built on: Ubuntu 24.04 says libqt6gui6t64, Debian and newer
# Ubuntu versions say libqt6gui6. Accept both, or apt refuses the package there.
foreach(package IN LISTS CPACK_PACKAGE_FILES)
    if(NOT package MATCHES "\\.deb$")
        continue()
    endif()
    set(contents "${package}.contents")
    file(REMOVE_RECURSE "${contents}")
    execute_process(COMMAND dpkg-deb --raw-extract "${package}" "${contents}"
                    COMMAND_ERROR_IS_FATAL ANY)
    file(READ "${contents}/DEBIAN/control" control)
    string(REGEX REPLACE "(libqt6[a-z]+6)t64( \\([^)]*\\))?" "\\0 | \\1\\2"
           control "${control}")
    file(WRITE "${contents}/DEBIAN/control" "${control}")
    execute_process(COMMAND dpkg-deb --root-owner-group -Zxz --build
                            "${contents}" "${package}"
                    COMMAND_ERROR_IS_FATAL ANY)
    file(REMOVE_RECURSE "${contents}")
endforeach()
