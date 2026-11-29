# Backend robustness and memory checks

Run from the repository root. Tests use temporary fixtures and do not modify user media. WAMR is enabled by default; pass `-DFFMPEGPP_WAMR_SOURCE_DIR=/path/to/wamr` to use an existing offline checkout.

```sh
cmake -S server_cpp/tests -B build/backend-tests -DCMAKE_BUILD_TYPE=Debug
cmake --build build/backend-tests --parallel 2
ctest --test-dir build/backend-tests --output-on-failure
```

For GCC or Clang on a host with sanitizer runtimes:

```sh
cmake -S server_cpp/tests -B build/backend-asan \
  -DCMAKE_BUILD_TYPE=Debug -DFFMPEGPP_ENABLE_SANITIZERS=ON
cmake --build build/backend-asan --parallel 2
ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 \
UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 \
ctest --test-dir build/backend-asan --output-on-failure
```

The sanitizer option instruments the backend, WAMR and native test programs. Python/ctypes real-media tests run only in the normal build because an unsanitized Python process cannot safely load the ASan library. Fixture generation still runs in both builds. Leak detection is available on supported ASan platforms; a passing run covers the exercised paths rather than proving that every possible leak is absent.

The API stress test uses a fixed seed, mutates malformed JSON, checks concurrent replies, and repeatedly starts/stops the backend. Linux additionally checks that descriptor and thread counts return to their starting values. Subprocess tests exercise closed standard descriptors, allocation failures, cancellation, output capture, concurrent launches and process reaping; Windows also has exit-code and handle-inheritance cases that require a native Windows build.

On Unix, the handler and resource tests cover temporary-file ownership, rejection of output aliases of source files, bounded diagnostics and numeric option validation. If FFmpeg is available, a separate real-media test burns subtitles from a path containing a quote. The installer test checks cancellation and PATH rediscovery; the deterministic feature-cache test checks callback reentry, cancellation and retry without launching FFmpeg. The process and cache regressions have CTest timeouts so a deadlock fails the run.

If the system temporary filesystem is full, set `TMPDIR` to an existing writable directory with enough free space before configuring, building and running the tests. Use separate `TMPDIR` directories when running normal and sanitizer suites concurrently: the FPPX test uses fixed fixture names within its temporary directory.

Known dependency finding: the pinned WAMR 2.4.6 fast interpreter reports under-aligned pointer accesses in `wasm_loader_emit_ptr` under UBSan during `plugin_runtime_test`. Its portable-access option exposes additional interpreter-frame alignment issues; changing opcode dispatch also breaks instruction-budget enforcement. The existing runtime configuration is retained. To validate the remaining backend paths with the same strict sanitizer settings, run the command above with `-E '^plugin_runtime_test$'`. Report WAMR guest execution separately: normal runtime tests cover it, while the full sanitizer suite retains this confirmed dependency failure.
