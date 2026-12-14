#include "test_c_abi.h"

#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

namespace {
std::mutex mutex;
std::condition_variable cv;
std::deque<std::string> lines;
std::vector<std::string> requests;
std::set<std::thread::id> pollers;
bool running = false;
bool holdPoll = false;
bool pollEntered = false;
int pollAfterShutdown = 0;
int pollCallCount = 0;
}

extern "C" {
TEST_ABI_API int ffmpegpp_init() {
    std::lock_guard lock(mutex);
    running = true;
    lines.clear();
    requests.clear();
    pollers.clear();
    pollAfterShutdown = 0;
    pollCallCount = 0;
    return 0;
}
TEST_ABI_API int ffmpegpp_request(const char* request) {
    std::lock_guard lock(mutex);
    if (!running) return -1;
    requests.emplace_back(request ? request : "");
    cv.notify_all();
    return 0; // Responses are injected explicitly by the test.
}
TEST_ABI_API char* ffmpegpp_poll() {
    std::unique_lock lock(mutex);
    if (!running) ++pollAfterShutdown;
    ++pollCallCount;
    pollers.insert(std::this_thread::get_id());
    if (holdPoll) {
        pollEntered = true;
        cv.notify_all();
        cv.wait(lock, [] { return !holdPoll; });
    }
    if (lines.empty()) return nullptr;
    auto line = std::move(lines.front());
    lines.pop_front();
    auto* result = static_cast<char*>(std::malloc(line.size() + 1));
    if (result) std::memcpy(result, line.c_str(), line.size() + 1);
    return result;
}
TEST_ABI_API void ffmpegpp_free(char* line) { std::free(line); }
TEST_ABI_API void ffmpegpp_shutdown() {
    std::lock_guard lock(mutex);
    running = false;
    lines.clear();
}
void testAbiHoldPoll() {
    std::lock_guard lock(mutex);
    pollEntered = false;
    holdPoll = true;
}
bool testAbiWaitForPoll(int timeoutMs) {
    std::unique_lock lock(mutex);
    return cv.wait_for(lock, std::chrono::milliseconds(timeoutMs), [] { return pollEntered; });
}
void testAbiReleasePoll() {
    std::lock_guard lock(mutex);
    holdPoll = false;
    cv.notify_all();
}
void testAbiEnqueue(const char* line) {
    std::lock_guard lock(mutex);
    lines.emplace_back(line);
}
bool testAbiIsRunning() { std::lock_guard lock(mutex); return running; }
int testAbiPollerCount() { std::lock_guard lock(mutex); return static_cast<int>(pollers.size()); }
int testAbiPollCallCount() { std::lock_guard lock(mutex); return pollCallCount; }
int testAbiPollAfterShutdown() { std::lock_guard lock(mutex); return pollAfterShutdown; }
int testAbiRequestCount() { std::lock_guard lock(mutex); return static_cast<int>(requests.size()); }
const char* testAbiRequestAt(int index) {
    thread_local std::string copy;
    std::lock_guard lock(mutex);
    copy = index >= 0 && static_cast<std::size_t>(index) < requests.size()
        ? requests[static_cast<std::size_t>(index)] : std::string();
    return copy.c_str();
}
}
