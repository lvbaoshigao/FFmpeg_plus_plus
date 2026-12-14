#pragma once

#if defined(_WIN32)
#  if defined(FFMPEGPP_TEST_ABI_BUILD)
#    define TEST_ABI_API __declspec(dllexport)
#  else
#    define TEST_ABI_API __declspec(dllimport)
#  endif
#else
#  define TEST_ABI_API __attribute__((visibility("default")))
#endif

// Controls belong to the test transport only; production code never uses them.
extern "C" {
TEST_ABI_API void testAbiHoldPoll();
TEST_ABI_API bool testAbiWaitForPoll(int timeoutMs);
TEST_ABI_API void testAbiReleasePoll();
TEST_ABI_API void testAbiEnqueue(const char* line);
TEST_ABI_API bool testAbiIsRunning();
TEST_ABI_API int testAbiPollerCount();
TEST_ABI_API int testAbiPollCallCount();
TEST_ABI_API int testAbiPollAfterShutdown();
TEST_ABI_API int testAbiRequestCount();
// Returned string is a thread-local copy, valid until this thread asks again.
TEST_ABI_API const char* testAbiRequestAt(int index);
}
