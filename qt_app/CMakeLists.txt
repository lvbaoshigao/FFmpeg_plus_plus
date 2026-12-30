# Area owners may use target_sources(ffmpegpp_qt PRIVATE ...) or link a library.
set(CMAKE_AUTOMOC ON)
set(FFMPEGPP_RESUME_ARTIFACTS "${CMAKE_BINARY_DIR}/artifacts/qt" CACHE PATH "Qt regression evidence directory")
if(NOT FFMPEGPP_RESUME_ARTIFACTS)
    message(FATAL_ERROR "FFMPEGPP_RESUME_ARTIFACTS must be nonempty")
endif()
add_executable(ffmpegpp_qt main.cpp)
if(WIN32)
    enable_language(RC)
    configure_file(ffmpegplusplus.rc.in ffmpegplusplus.rc @ONLY)
    target_sources(ffmpegpp_qt PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/ffmpegplusplus.rc")
endif()
target_compile_features(ffmpegpp_qt PRIVATE cxx_std_20)
target_link_libraries(ffmpegpp_qt PRIVATE Qt6::Widgets Qt6::Gui)
target_include_directories(ffmpegpp_qt PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
set_target_properties(ffmpegpp_qt PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/qt_app"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${CMAKE_BINARY_DIR}/qt_app"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/qt_app"
    RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${CMAKE_BINARY_DIR}/qt_app"
    RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${CMAKE_BINARY_DIR}/qt_app"
)

# Register area tests as <area>_<name> with a matching <area>_tests label.
# Example: ffmpegpp_add_test(model json_roundtrip model_tests)
function(ffmpegpp_add_test area name)
    string(REPLACE "/" "_" test_area "${area}")
    add_test(NAME "${test_area}_${name}" COMMAND ${ARGN})
    set_tests_properties("${test_area}_${name}" PROPERTIES
        LABELS "${test_area}_tests"
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
endfunction()

set(FFMPEGPP_QT_AREAS
    app theme model commands backend persistence canvas logic plugins
    widgets/library widgets/properties widgets/forms tests
)
foreach(area IN LISTS FFMPEGPP_QT_AREAS)
    if(area STREQUAL "tests" AND (FFMPEGPP_STANDALONE_SHELL OR NOT BUILD_TESTING))
        continue()
    endif()
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/${area}/CMakeLists.txt")
        string(REPLACE "/" "_" area_label "${area}")
        set(CMAKE_DIRECTORY_LABELS "${area_label}_tests")
        add_subdirectory("${area}")
    endif()
endforeach()
unset(CMAKE_DIRECTORY_LABELS)

target_link_libraries(ffmpegpp_qt PRIVATE ffmpegpp_app ffmpegpp_theme)
if(FFMPEGPP_BUILD_BACKEND)
    target_link_libraries(ffmpegpp_qt PRIVATE ffmpegpp)
endif()
if(BUILD_TESTING)
    ffmpegpp_add_test(app smoke ffmpegpp_qt --smoke-exit)
endif()
# Keep the loadable C ABI beside the shipped runtime, independent of source paths.
if(UNIX AND NOT APPLE)
    set_target_properties(ffmpegpp_qt PROPERTIES INSTALL_RPATH "$ORIGIN/../lib/ffmpegpp")
    target_link_options(ffmpegpp_qt PRIVATE "-Wl,--disable-new-dtags")
endif()
if(FFMPEGPP_BUILD_BACKEND)
    if(UNIX AND NOT APPLE)
        set_target_properties(ffmpegpp PROPERTIES INSTALL_RPATH "$ORIGIN")
    endif()
    install(TARGETS ffmpegpp_qt ffmpegpp RUNTIME_DEPENDENCY_SET ffmpegpp_runtime
        RUNTIME DESTINATION bin LIBRARY DESTINATION lib/ffmpegpp)
else()
    install(TARGETS ffmpegpp_qt RUNTIME_DEPENDENCY_SET ffmpegpp_runtime RUNTIME DESTINATION bin)
endif()
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    # Qt platform plugins are dynamically discovered and need their own closure.
    get_target_property(_qt_qmake Qt6::qmake IMPORTED_LOCATION)
    execute_process(COMMAND "${_qt_qmake}" -query QT_INSTALL_PLUGINS OUTPUT_VARIABLE _qt_plugins OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
    file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/qt-install.conf" "[Paths]\nPrefix=../lib/ffmpegpp/qt\nPlugins=plugins\n")
    install(FILES "${CMAKE_CURRENT_BINARY_DIR}/qt-install.conf" DESTINATION bin RENAME qt.conf)
    find_package(OpenSSL REQUIRED)
    set(_qt_deployed_plugins
        "${_qt_plugins}/platforms/libqoffscreen.so"
        "${_qt_plugins}/platforms/libqxcb.so"
        "${_qt_plugins}/tls/libqopensslbackend.so")
    foreach(_plugin IN LISTS _qt_deployed_plugins)
        if(NOT EXISTS "${_plugin}")
            message(FATAL_ERROR "Required Qt runtime plugin is missing: ${_plugin}")
        endif()
        get_filename_component(_category "${_plugin}" DIRECTORY)
        get_filename_component(_category "${_category}" NAME)
        install(FILES "${_plugin}" DESTINATION "lib/ffmpegpp/qt/plugins/${_category}")
    endforeach()
    install(RUNTIME_DEPENDENCY_SET ffmpegpp_runtime
        PRE_EXCLUDE_REGEXES "^linux-vdso" "^ld-linux" "^lib(c|m|pthread|dl|rt|resolv)\\.so"
        LIBRARY DESTINATION lib/ffmpegpp)
    # OpenSSL is loaded dynamically by Qt. Inspecting only the executable's
    # DT_NEEDED entries cannot discover the TLS backend or its crypto libraries.
    install(CODE "file(GET_RUNTIME_DEPENDENCIES LIBRARIES \"${_qt_plugins}/platforms/libqoffscreen.so\" \"${_qt_plugins}/platforms/libqxcb.so\" \"${_qt_plugins}/tls/libqopensslbackend.so\" \"${OPENSSL_SSL_LIBRARY}\" \"${OPENSSL_CRYPTO_LIBRARY}\" RESOLVED_DEPENDENCIES_VAR _plugin_deps PRE_EXCLUDE_REGEXES \"^linux-vdso\" \"^ld-linux\" \"^lib(c|m|pthread|dl|rt|resolv)\\\\.so\")
list(APPEND _plugin_deps \"${OPENSSL_SSL_LIBRARY}\" \"${OPENSSL_CRYPTO_LIBRARY}\")
list(REMOVE_DUPLICATES _plugin_deps)
foreach(_dep IN LISTS _plugin_deps)
 file(INSTALL DESTINATION \"\${CMAKE_INSTALL_PREFIX}/lib/ffmpegpp\" TYPE SHARED_LIBRARY FOLLOW_SYMLINK_CHAIN FILES \"\${_dep}\")
endforeach()")
endif()
if(BUILD_TESTING AND TARGET ffmpegpp_plugin_fixture)
    add_dependencies(ffmpegpp_editor_test ffmpegpp_plugin_fixture)
endif()

if(BUILD_TESTING AND CMAKE_SYSTEM_NAME STREQUAL "Linux")
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    add_test(NAME packaging_linux_metadata COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/build/linux/test_build_deb.py")
    set_tests_properties(packaging_linux_metadata PROPERTIES ENVIRONMENT "PYTHONDONTWRITEBYTECODE=1")
    foreach(_suite IN ITEMS desktop_payload desktop_optimizations qt_compiler_cache)
        add_test(NAME packaging_${_suite} COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/build/test_${_suite}.py")
        set_tests_properties(packaging_${_suite} PROPERTIES ENVIRONMENT "PYTHONDONTWRITEBYTECODE=1" TIMEOUT 120)
    endforeach()
endif()

# Ship Qt widget catalogs for built-in and supported plugin languages.
get_target_property(_qt_qmake_for_i18n Qt6::qmake IMPORTED_LOCATION)
execute_process(COMMAND "${_qt_qmake_for_i18n}" -query QT_INSTALL_TRANSLATIONS OUTPUT_VARIABLE _qt_translations OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
foreach(_locale IN ITEMS zh_CN zh_TW ja de fr ko)
    install(FILES "${_qt_translations}/qtbase_${_locale}.qm" DESTINATION bin/translations OPTIONAL)
endforeach()
