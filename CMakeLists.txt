cmake_minimum_required(VERSION 3.21)
project(FFmpegPlusPlus LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(FFMPEGPP_BUILD_BACKEND "Build and link the native FFmpeg++ backend" OFF)
option(FFMPEGPP_ENABLE_PLUGINS "Enable backend plugin support when the backend is built" OFF)

find_package(Qt6 6.8 REQUIRED COMPONENTS Core Widgets Gui Test Concurrent Network)

include(CTest)
option(FFMPEGPP_BUILD_TESTS "Build shared backend regression tests" ${BUILD_TESTING})
if(MSVC)
    add_compile_options(/utf-8)
endif()

if(FFMPEGPP_BUILD_BACKEND)
    add_subdirectory(server_cpp)
endif()

add_subdirectory(qt_app)
