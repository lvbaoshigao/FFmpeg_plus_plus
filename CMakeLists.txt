cmake_minimum_required(VERSION 3.21)
project(FFmpegPlusPlus LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(FFMPEGPP_BUILD_BACKEND "Build and link the native FFmpeg++ backend" OFF)
option(FFMPEGPP_ENABLE_PLUGINS "Enable backend plugin support when the backend is built" OFF)

include(CTest)
find_package(Qt6 6.8 REQUIRED COMPONENTS Core Widgets Gui Concurrent Network)
if(BUILD_TESTING)
    find_package(Qt6 6.8 REQUIRED COMPONENTS Test)
endif()
option(FFMPEGPP_BUILD_TESTS "Build shared backend regression tests" ${BUILD_TESTING})
if(MSVC)
    add_compile_options(/utf-8)
endif()
if(WIN32 AND CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    # clang++ on Windows parses the MSVC STL headers directly; those headers
    # hard-error via static_assert on any Clang version they haven't been
    # explicitly allow-listed for yet (CI's Clang 20.1.8 vs. a newer MSVC
    # toolset). This is Microsoft's documented escape hatch for that gate —
    # it does not change STL behavior, only skips the version check.
    add_compile_definitions(_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH)
endif()

if(FFMPEGPP_BUILD_BACKEND)
    add_subdirectory(server_cpp)
endif()

add_subdirectory(qt_app)
include(build/desktop_optimizations.cmake)

# macOS packages only the .app. Install notices inside it before signing.
if(APPLE)
    set(_licenses_dir "FFmpeg++.app/Contents/Resources/licenses")
else()
    set(_licenses_dir "licenses")
endif()
install(FILES
    LICENSE
    THIRD_PARTY_NOTICES.md
    server_cpp/third_party_licenses/nlohmann-json.txt
    server_cpp/third_party_licenses/miniz.txt
    server_cpp/runtime/LICENSE-WAMR
    DESTINATION "${_licenses_dir}"
    COMPONENT Licenses
)
install(FILES qt_app/theme/tabler/LICENSE DESTINATION "${_licenses_dir}"
    RENAME tabler-icons-MIT.txt COMPONENT Licenses)
