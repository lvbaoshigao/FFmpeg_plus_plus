# WAMR is compiled into ffmpegpp; no runtime download or extra shared library.
include(FetchContent)
if(POLICY CMP0135)
  cmake_policy(SET CMP0135 NEW)
endif()
set(FFMPEGPP_WAMR_SOURCE_DIR "" CACHE PATH "Offline WAMR 2.4.6 source override")
if(FFMPEGPP_WAMR_SOURCE_DIR)
  set(FETCHCONTENT_SOURCE_DIR_FFMPEGPP_WAMR "${FFMPEGPP_WAMR_SOURCE_DIR}")
endif()
FetchContent_Declare(ffmpegpp_wamr
  URL https://codeload.github.com/wasm-micro-runtime/wasm-micro-runtime/tar.gz/0fa421193212b3fb45c7f59ec53662cc2851fcc7
  URL_HASH SHA256=b88e781ec4b27fc568de0f758a87dd1be13e8b275efaa32bcf9d5046493dc9e7
  # Download only: upstream root CMake configures an unrelated CLI product.
  SOURCE_SUBDIR ffmpegpp-embed-source-only
)
FetchContent_MakeAvailable(ffmpegpp_wamr)
# Keep the pinned/offline source read-only. Interpreter frames contain host
# pointers, so advancing their shared stack by a four-byte cell count is not
# sufficient on 64-bit hosts. Patch the common size calculation in a private
# build tree, preserving the same path for production and sanitizer builds.
set(_ffmpegpp_wamr_frame_header "core/iwasm/interpreter/wasm_interp.h")
file(READ "${ffmpegpp_wamr_SOURCE_DIR}/${_ffmpegpp_wamr_frame_header}"
  _ffmpegpp_wamr_interp_header)
set(_ffmpegpp_wamr_frame_before "    return align_uint(frame_size, 4);")
set(_ffmpegpp_wamr_frame_after "    return align_uint(frame_size, sizeof(uintptr_t));")
string(REPLACE "${_ffmpegpp_wamr_frame_before}" "" _ffmpegpp_wamr_header_without_match
  "${_ffmpegpp_wamr_interp_header}")
string(LENGTH "${_ffmpegpp_wamr_interp_header}" _ffmpegpp_wamr_header_length)
string(LENGTH "${_ffmpegpp_wamr_header_without_match}" _ffmpegpp_wamr_unmatched_length)
string(LENGTH "${_ffmpegpp_wamr_frame_before}" _ffmpegpp_wamr_match_length)
math(EXPR _ffmpegpp_wamr_removed_length
  "${_ffmpegpp_wamr_header_length} - ${_ffmpegpp_wamr_unmatched_length}")
if(NOT _ffmpegpp_wamr_removed_length EQUAL _ffmpegpp_wamr_match_length)
  message(FATAL_ERROR "WAMR frame alignment patch requires exactly one expected source fragment; review the pinned/offline source")
endif()
string(REPLACE "${_ffmpegpp_wamr_frame_before}" "${_ffmpegpp_wamr_frame_after}"
  _ffmpegpp_wamr_interp_header "${_ffmpegpp_wamr_interp_header}")
# Rewritten select labels are packed on two-byte boundaries. Use the same
# portable store helper as ordinary label emission for all three rewrite sites.
set(_ffmpegpp_wamr_loader_file "core/iwasm/interpreter/wasm_loader.c")
file(READ "${ffmpegpp_wamr_SOURCE_DIR}/${_ffmpegpp_wamr_loader_file}"
  _ffmpegpp_wamr_loader_source)
set(_ffmpegpp_wamr_loader_before_1 [=[                                *(int32 *)(p_code_compiled_tmp
                                           - sizeof(int32)) = offset;]=])
set(_ffmpegpp_wamr_loader_after_1 [=[                                STORE_U32(p_code_compiled_tmp - sizeof(int32),
                                          (uint32)offset);]=])
set(_ffmpegpp_wamr_loader_count_1 2)
set(_ffmpegpp_wamr_loader_before_2 [=[                        *(int32 *)(p_code_compiled_tmp - sizeof(int32)) =
                            offset;]=])
set(_ffmpegpp_wamr_loader_after_2 [=[                        STORE_U32(p_code_compiled_tmp - sizeof(int32),
                                  (uint32)offset);]=])
set(_ffmpegpp_wamr_loader_count_2 1)
foreach(_ffmpegpp_wamr_loader_patch RANGE 1 2)
  set(_ffmpegpp_wamr_before "${_ffmpegpp_wamr_loader_before_${_ffmpegpp_wamr_loader_patch}}")
  set(_ffmpegpp_wamr_after "${_ffmpegpp_wamr_loader_after_${_ffmpegpp_wamr_loader_patch}}")
  set(_ffmpegpp_wamr_expected_count "${_ffmpegpp_wamr_loader_count_${_ffmpegpp_wamr_loader_patch}}")
  string(REPLACE "${_ffmpegpp_wamr_before}" "" _ffmpegpp_wamr_loader_without_match
    "${_ffmpegpp_wamr_loader_source}")
  string(LENGTH "${_ffmpegpp_wamr_loader_source}" _ffmpegpp_wamr_loader_length)
  string(LENGTH "${_ffmpegpp_wamr_loader_without_match}" _ffmpegpp_wamr_unmatched_length)
  string(LENGTH "${_ffmpegpp_wamr_before}" _ffmpegpp_wamr_match_length)
  math(EXPR _ffmpegpp_wamr_removed_length
    "${_ffmpegpp_wamr_loader_length} - ${_ffmpegpp_wamr_unmatched_length}")
  math(EXPR _ffmpegpp_wamr_expected_length
    "${_ffmpegpp_wamr_match_length} * ${_ffmpegpp_wamr_expected_count}")
  if(NOT _ffmpegpp_wamr_removed_length EQUAL _ffmpegpp_wamr_expected_length)
    message(FATAL_ERROR "WAMR label offset patch ${_ffmpegpp_wamr_loader_patch} requires exactly ${_ffmpegpp_wamr_expected_count} expected source fragments; review the pinned/offline source")
  endif()
  string(REPLACE "${_ffmpegpp_wamr_before}" "${_ffmpegpp_wamr_after}"
    _ffmpegpp_wamr_loader_source "${_ffmpegpp_wamr_loader_source}")
endforeach()
# Empty linear memories can have a NULL allocation. Even adding zero to that
# pointer is undefined; retain NULL bounds until memory is actually allocated.
set(_ffmpegpp_wamr_runtime_file "core/iwasm/interpreter/wasm_runtime.c")
file(READ "${ffmpegpp_wamr_SOURCE_DIR}/${_ffmpegpp_wamr_runtime_file}"
  _ffmpegpp_wamr_runtime_source)
set(_ffmpegpp_wamr_memory_before [=[        memory->heap_data = memory->memory_data + heap_offset;
        memory->heap_data_end = memory->heap_data + heap_size;
        memory->memory_data_end = memory->memory_data + memory_data_size;]=])
set(_ffmpegpp_wamr_memory_after [=[        memory->heap_data = memory->memory_data
                                ? memory->memory_data + heap_offset : NULL;
        memory->heap_data_end = memory->heap_data
                                    ? memory->heap_data + heap_size : NULL;
        memory->memory_data_end = memory->memory_data
                                      ? memory->memory_data + memory_data_size : NULL;]=])
string(REPLACE "${_ffmpegpp_wamr_memory_before}" "" _ffmpegpp_wamr_runtime_without_match
  "${_ffmpegpp_wamr_runtime_source}")
string(LENGTH "${_ffmpegpp_wamr_runtime_source}" _ffmpegpp_wamr_runtime_length)
string(LENGTH "${_ffmpegpp_wamr_runtime_without_match}" _ffmpegpp_wamr_unmatched_length)
string(LENGTH "${_ffmpegpp_wamr_memory_before}" _ffmpegpp_wamr_match_length)
math(EXPR _ffmpegpp_wamr_removed_length
  "${_ffmpegpp_wamr_runtime_length} - ${_ffmpegpp_wamr_unmatched_length}")
if(NOT _ffmpegpp_wamr_removed_length EQUAL _ffmpegpp_wamr_match_length)
  message(FATAL_ERROR "WAMR empty memory patch requires exactly one expected source fragment; review the pinned/offline source")
endif()
string(REPLACE "${_ffmpegpp_wamr_memory_before}" "${_ffmpegpp_wamr_memory_after}"
  _ffmpegpp_wamr_runtime_source "${_ffmpegpp_wamr_runtime_source}")
set(WAMR_ROOT_DIR "${CMAKE_CURRENT_BINARY_DIR}/wamr-private")
file(COPY "${ffmpegpp_wamr_SOURCE_DIR}/core" "${ffmpegpp_wamr_SOURCE_DIR}/build-scripts"
  DESTINATION "${WAMR_ROOT_DIR}"
  PATTERN "wasm_interp.h" EXCLUDE PATTERN "wasm_loader.c" EXCLUDE
  PATTERN "wasm_runtime.c" EXCLUDE)
# Avoid replacing the patched header with the original on each configure:
# file(CONFIGURE) updates its timestamp only when the patched content changes.
file(CONFIGURE OUTPUT "${WAMR_ROOT_DIR}/${_ffmpegpp_wamr_frame_header}"
  CONTENT "${_ffmpegpp_wamr_interp_header}" @ONLY)
file(CONFIGURE OUTPUT "${WAMR_ROOT_DIR}/${_ffmpegpp_wamr_loader_file}"
  CONTENT "${_ffmpegpp_wamr_loader_source}" @ONLY)
file(CONFIGURE OUTPUT "${WAMR_ROOT_DIR}/${_ffmpegpp_wamr_runtime_file}"
  CONTENT "${_ffmpegpp_wamr_runtime_source}" @ONLY)
if(ANDROID)
  set(WAMR_BUILD_PLATFORM android)
elseif(WIN32)
  set(WAMR_BUILD_PLATFORM windows)
elseif(CMAKE_SYSTEM_NAME STREQUAL "Darwin")
  set(WAMR_BUILD_PLATFORM darwin)
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux")
  set(WAMR_BUILD_PLATFORM linux)
else()
  message(FATAL_ERROR "WAMR plugins have not been validated for ${CMAKE_SYSTEM_NAME}; configure -DFFMPEGPP_ENABLE_PLUGINS=OFF")
endif()
if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm64|aarch64|ARM64)")
  set(WAMR_BUILD_TARGET AARCH64)
elseif(CMAKE_SIZEOF_VOID_P EQUAL 8)
  set(WAMR_BUILD_TARGET X86_64)
else()
  message(FATAL_ERROR "Plugins currently support x86_64 and arm64 hosts")
endif()
set(WAMR_BUILD_INTERP 1)
set(WAMR_BUILD_FAST_INTERP 1)
set(WAMR_BUILD_INSTRUCTION_METERING 1)
# Async terminate needs the thread manager; guest thread APIs remain absent.
set(WAMR_BUILD_THREAD_MGR 1)
foreach(feature AOT JIT FAST_JIT LIBC_BUILTIN LIBC_WASI LIBC_UVWASI LIB_PTHREAD LIB_WASI_THREADS SHARED_MEMORY MULTI_MODULE MULTI_MEMORY MEMORY64 SIMD REF_TYPES GC STRINGREF TAIL_CALL DEBUG_INTERP MINI_LOADER)
  set(WAMR_BUILD_${feature} 0)
endforeach()
set(WAMR_BUILD_BULK_MEMORY 1)
# Software checks avoid installing guest-memory fault handlers in Flutter.
set(WAMR_DISABLE_HW_BOUND_CHECK 1)
include("${WAMR_ROOT_DIR}/build-scripts/runtime_lib.cmake")
add_library(ffmpegpp_wamr_runtime STATIC ${WAMR_RUNTIME_LIB_SOURCE})
set_target_properties(ffmpegpp_wamr_runtime PROPERTIES POSITION_INDEPENDENT_CODE ON)
# Packed fast-interpreter operands are not naturally aligned. Select upstream
# portable loads/stores and matching bytecode emission in every build, since
# hardware support for unaligned access does not make typed C accesses valid.
target_compile_definitions(ffmpegpp_wamr_runtime PRIVATE
  WASM_CPU_SUPPORTS_UNALIGNED_ADDR_ACCESS=0
)
target_include_directories(ffmpegpp_wamr_runtime PUBLIC "${WAMR_ROOT_DIR}/core/iwasm/include")
# WAMR is embedded as a static library. Suppress MSVC DLL import/export
# decoration for both API headers and propagate this to host consumers;
# otherwise wasm_export.h makes them request __imp_wasm_runtime_* symbols.
# WIN32 (not MSVC) so this also covers clang++ targeting the MSVC ABI on
# Windows, which CMake identifies as "Clang" rather than "MSVC".
if(WIN32)
  target_compile_definitions(ffmpegpp_wamr_runtime PUBLIC
    WASM_RUNTIME_API_EXTERN=
    WASM_API_EXTERN=
  )
endif()
if(WIN32)
  target_link_libraries(ffmpegpp_wamr_runtime PUBLIC ntdll)
  if(MINGW)
    target_link_libraries(ffmpegpp_wamr_runtime PUBLIC ws2_32)
  endif()
elseif(ANDROID)
  target_link_libraries(ffmpegpp_wamr_runtime PUBLIC m ${CMAKE_DL_LIBS} android log)
else()
  find_package(Threads REQUIRED)
  target_link_libraries(ffmpegpp_wamr_runtime PUBLIC m ${CMAKE_DL_LIBS} Threads::Threads)
endif()
