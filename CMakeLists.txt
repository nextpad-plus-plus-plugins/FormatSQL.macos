cmake_minimum_required(VERSION 3.20)

# Universal binary for macOS 11+, the same floor as Nextpad++ itself.
# Both must be set before project().
set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "")
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64" CACHE STRING "")

project(FormatSQL VERSION 1.1.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

# The formatter engine (upstream) and the menu commands, shared by the plugin
# and the tests.
set(FSQL_CORE_SOURCES
    src/engine/formatter.cpp
    src/engine/dialects.cpp
    src/engine/settings_io.cpp
    src/core/Commands.cpp
    src/core/Profiles.cpp
)

# The plugin. The host loads plugins/<Folder>/<Folder>.dylib, so the file
# must be named exactly FormatSQL.dylib.
add_library(FormatSQL SHARED src/Plugin.mm src/SettingsWindow.mm ${FSQL_CORE_SOURCES})
# vendor/ holds the host's plugin interface header and the Scintilla headers,
# unmodified.
target_include_directories(FormatSQL PRIVATE vendor src)
target_compile_definitions(FormatSQL PRIVATE FORMATSQL_PORT_VERSION="${PROJECT_VERSION}")
target_compile_options(FormatSQL PRIVATE -Wall -Wextra -fvisibility=hidden -fobjc-arc)
target_link_libraries(FormatSQL PRIVATE "-framework Cocoa")
set_target_properties(FormatSQL PROPERTIES PREFIX "" SUFFIX ".dylib")
# Plugins Admin reads the installed version from the dylib's current_version.
target_link_options(FormatSQL PRIVATE "-Wl,-current_version,${PROJECT_VERSION}")

# cmake --install build: copies the plugin and its help file into Nextpad++.
# Quit the editor first.
set(FSQL_INSTALL_DIR "$ENV{HOME}/Library/Application Support/Nextpad++/plugins/FormatSQL")
install(TARGETS FormatSQL DESTINATION "${FSQL_INSTALL_DIR}")
install(FILES src/help.txt DESTINATION "${FSQL_INSTALL_DIR}")

# Tests (pure C++, no host needed): ctest --test-dir build
#  - fsql-tests: the port's tests (menu commands, profiles, Format on Save,
#    the engine fixes); a second build runs them under UndefinedBehaviorSanitizer.
#    (AddressSanitizer hangs on the development Mac; for heap overruns run
#    DYLD_INSERT_LIBRARIES=/usr/lib/libgmalloc.dylib build/fsql-tests.)
#  - upstream's own regression suite: the golden outputs for both settings
#    profiles and the dialect converter's cases.
enable_testing()
foreach(variant IN ITEMS fsql-tests fsql-tests-ubsan)
    add_executable(${variant} tests/test_core.cpp ${FSQL_CORE_SOURCES})
    target_include_directories(${variant} PRIVATE src src/engine)
    target_compile_options(${variant} PRIVATE -Wall -Wextra)
    set_target_properties(${variant} PROPERTIES OSX_ARCHITECTURES "${CMAKE_HOST_SYSTEM_PROCESSOR}")
    add_test(NAME ${variant} COMMAND ${variant} "${CMAKE_SOURCE_DIR}/tests")
endforeach()
target_compile_options(fsql-tests-ubsan PRIVATE -fsanitize=undefined -fno-sanitize-recover=undefined -g)
target_link_options(fsql-tests-ubsan PRIVATE -fsanitize=undefined)

add_executable(upstream-test-harness tests/upstream/test_harness.cpp src/engine/formatter.cpp)
add_executable(upstream-test-dialects tests/upstream/test_dialects.cpp src/engine/dialects.cpp src/engine/formatter.cpp)
foreach(t IN ITEMS upstream-test-harness upstream-test-dialects)
    target_include_directories(${t} PRIVATE src/engine)
    set_target_properties(${t} PROPERTIES OSX_ARCHITECTURES "${CMAKE_HOST_SYSTEM_PROCESSOR}")
endforeach()
foreach(profile IN ITEMS default alt)
    add_test(NAME upstream-golden-${profile}
             COMMAND sh -c "\"$0\" \"$1\" \"$2\" | cmp - \"$3\""
                     $<TARGET_FILE:upstream-test-harness>
                     "${CMAKE_SOURCE_DIR}/tests/upstream/basic_test_queries.sql" ${profile}
                     "${CMAKE_SOURCE_DIR}/tests/upstream/golden_${profile}.txt")
endforeach()
add_test(NAME upstream-dialects COMMAND upstream-test-dialects)
