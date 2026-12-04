#include "subprocess.h"
#include "probe.h"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <new>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
#ifdef _WIN32
#include <windows.h>
#include <io.h>
#include <fcntl.h>
#else
#include <dirent.h>
#include <errno.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

// Fail a single parent allocation after the child has been started. This exercises
// exceptional cleanup without imposing memory pressure on the test runner.
static std::atomic<bool> failNextAllocation{false};
void* operator new(std::size_t size) {
    if (failNextAllocation.exchange(false)) throw std::bad_alloc();
    if (void* p = std::malloc(size ? size : 1)) return p;
    throw std::bad_alloc();
}
void* operator new[](std::size_t size) { return ::operator new(size); }
void operator delete(void* p) noexcept { std::free(p); }
void operator delete[](void* p) noexcept { std::free(p); }
void operator delete(void* p, std::size_t) noexcept { std::free(p); }
void operator delete[](void* p, std::size_t) noexcept { std::free(p); }

using ffmpegpp::ProcessResult;
using ffmpegpp::Subprocess;
using Clock = std::chrono::steady_clock;
static void require(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
static int childMain(const std::string& mode, const std::string& marker) {
#ifdef _WIN32
    _setmode(_fileno(stdout), _O_BINARY);
    _setmode(_fileno(stderr), _O_BINARY);
#endif
    if (mode == "--child-tail") {
        std::fwrite("stdout-tail", 1, 11, stdout);
        std::fwrite("first\rsecond\nlast", 1, 17, stderr);
        return 0;
    }
    if (mode == "--child-block") {
        std::this_thread::sleep_for(std::chrono::seconds(30));
        return 0;
    }
#ifndef _WIN32
    if (mode == "--child-signal") {
        raise(SIGTERM);
        return 4;
    }
    if (mode == "--child-exit-143") return 143;
    if (mode == "--child-heartbeat") {
        std::ofstream output(marker, std::ios::binary);
        for (;;) {
            output.put('x');
            output.flush();
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
    }
    if (mode == "--child-spawn-descendant") {
        const pid_t descendant = fork();
        if (descendant < 0) return 4;
        if (descendant == 0) {
            for (;;) pause();
        }
        if (!marker.empty()) std::ofstream(marker) << descendant;
        return 0;
    }
#endif
    if (mode == "--child-allocation") {
        char block[4096];
        std::memset(block, 'x', sizeof(block));
        std::fwrite(block, 1, sizeof(block), stdout);
        std::fflush(stdout);
        std::this_thread::sleep_for(std::chrono::seconds(30));
        return 0;
    }
    if (mode == "--child-dual-output") {
        char block[4096];
        std::memset(block, 'x', sizeof(block));
        for (int i = 0; i < 64; ++i) {
            std::fwrite(block, 1, sizeof(block), stdout);
            std::fwrite(block, 1, sizeof(block), stderr);
        }
        return 0;
    }
    if (mode == "--child-exit-259") {
#ifdef _WIN32
        ExitProcess(259);
#endif
        return 3;
    }
    return -1;
}
#ifndef _WIN32
static size_t fdCount() {
    DIR* directory = opendir("/proc/self/fd");
    if (!directory) return 0; // Non-Linux POSIX hosts still run lifecycle checks.
    size_t count = 0;
    while (readdir(directory)) ++count;
    closedir(directory);
    return count;
}
static void noChildLeft() {
    int status = 0;
    const pid_t child = waitpid(-1, &status, WNOHANG);
    require(child == -1 && errno == ECHILD, "child was left running or unreaped");
}
static bool processIsRunning(pid_t pid) {
    if (kill(pid, 0) != 0 && errno == ESRCH) return false;
#ifdef __linux__
    char path[64];
    std::snprintf(path, sizeof(path), "/proc/%ld/stat", static_cast<long>(pid));
    FILE* stat = std::fopen(path, "r");
    if (stat) {
        char line[512] = {};
        const bool read = std::fgets(line, sizeof(line), stat) != nullptr;
        std::fclose(stat);
        const char* close = std::strrchr(line, ')');
        if (read && close && close[1] == ' ' && close[2] == 'Z') return false;
    }
#endif
    return true;
}
static void closedStandardDescriptors(const std::string& self, bool progress) {
    const pid_t helper = fork();
    require(helper >= 0, "test helper fork failed");
    if (helper == 0) {
        close(STDIN_FILENO);
        close(STDOUT_FILENO);
        close(STDERR_FILENO);
        int lines = 0;
        const auto r = progress
            ? Subprocess::runWithProgress({self, "--child-tail"},
                  [&](const std::string&) { ++lines; }, {}, 2)
            : Subprocess::run({self, "--child-tail"}, 2);
        const bool stderrOk = progress ? lines == 3 : r.stderr_output == "first\rsecond\nlast";
        _exit(r.exit_code == 0 && r.stdout_output == "stdout-tail" && stderrOk ? 0 : 1);
    }
    int status = 0;
    require(waitpid(helper, &status, 0) == helper && WIFEXITED(status) && WEXITSTATUS(status) == 0,
            progress ? "progress capture failed with closed stdio" : "sync capture failed with closed stdio");
}
static void pauseWorkerProcess(const std::string& self) {
    const std::string marker = "/tmp/ffmpegpp-subprocess-heartbeat-" + std::to_string(getpid());
    std::remove(marker.c_str());
    std::atomic<bool> cancel{false};
    ProcessResult result;
    std::thread runner([&] {
        Subprocess::setCurrentTaskId("pause-worker-regression");
        result = Subprocess::runWithProgress({self, "--child-heartbeat", marker}, {},
            [&] { return cancel.load(); }, 5);
        Subprocess::setCurrentTaskId("");
    });
    const auto bytes = [&]() {
        std::ifstream file(marker, std::ios::binary | std::ios::ate);
        return file ? static_cast<long long>(file.tellg()) : 0LL;
    };
    const auto deadline = Clock::now() + std::chrono::seconds(2);
    while (bytes() == 0 && Clock::now() < deadline)
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    const bool started = bytes() > 0;
    Subprocess::setTaskPaused("pause-worker-regression", true);
    std::this_thread::sleep_for(std::chrono::milliseconds(200));
    const auto pausedBytes = bytes();
    std::this_thread::sleep_for(std::chrono::milliseconds(150));
    const bool stopped = bytes() == pausedBytes;
    Subprocess::setTaskPaused("pause-worker-regression", false);
    const auto resumedDeadline = Clock::now() + std::chrono::seconds(1);
    while (bytes() <= pausedBytes && Clock::now() < resumedDeadline)
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    const bool resumed = bytes() > pausedBytes;
    cancel.store(true);
    runner.join();
    std::remove(marker.c_str());
    require(started, "heartbeat worker failed to start");
    require(stopped, "pause stopped only the supervisor; media worker kept writing");
    require(resumed, "resume did not restart the media worker");
    require(result.exit_code == -1, "heartbeat worker cancellation failed");
    noChildLeft();
}
static void allocationFailureCleanup(const std::string& self, bool progress) {
    const size_t before = fdCount();
    bool caught = false;
    int checks = 0;
    auto cancel = [&] {
        if (++checks == 2) failNextAllocation.store(true);
        return false;
    };
    try {
        if (progress) Subprocess::runWithProgress({self, "--child-allocation"}, {}, cancel, 2);
        else Subprocess::run({self, "--child-allocation"}, 2, cancel);
    } catch (const std::bad_alloc&) { caught = true; }
    failNextAllocation.store(false);
    // Clean up a broken implementation too, so a failed regression cannot leave
    // test children running in a developer session.
    int status = 0;
    const pid_t remaining = waitpid(-1, &status, WNOHANG);
    if (remaining == 0) {
        // The only child is still running; its parent will be this test process.
        // Linux exposes the direct pid through this proc entry without allocation.
        FILE* children = std::fopen("/proc/thread-self/children", "r");
        if (children) {
            long pid = 0;
            while (std::fscanf(children, "%ld", &pid) == 1) {
                kill(static_cast<pid_t>(pid), SIGKILL);
                while (waitpid(static_cast<pid_t>(pid), nullptr, 0) < 0 && errno == EINTR) {}
            }
            std::fclose(children);
        }
    }
    require(caught, "allocation failure was not injected after launch");
    require(remaining == -1 && errno == ECHILD, "allocation exception leaked a child");
    require(before == 0 || fdCount() == before, "allocation exception leaked pipe descriptors");
}
#endif
int main(int argc, char** argv) {
    if (argc > 1) {
#ifdef _WIN32
        if (std::string(argv[1]) == "--child-signal-handle" && argc == 3) {
            SetEvent(reinterpret_cast<HANDLE>(static_cast<uintptr_t>(std::stoull(argv[2]))));
            return 0;
        }
#endif
        return childMain(argv[1], argc > 2 ? argv[2] : "");
    }
    try {
        const std::string self = argv[0];
#ifndef _WIN32
        closedStandardDescriptors(self, false);
        closedStandardDescriptors(self, true);
        allocationFailureCleanup(self, false);
        allocationFailureCleanup(self, true);
        pauseWorkerProcess(self);
        for (bool progress : {false, true}) {
            const auto signalled = progress
                ? Subprocess::runWithProgress({self, "--child-signal"}, {}, {}, 2)
                : Subprocess::run({self, "--child-signal"}, 2);
            require(signalled.exit_code == -SIGTERM, "worker signal was changed into a normal exit code");
            const auto exited = progress
                ? Subprocess::runWithProgress({self, "--child-exit-143"}, {}, {}, 2)
                : Subprocess::run({self, "--child-exit-143"}, 2);
            require(exited.exit_code == 143, "normal exit code was mistaken for a signal");
        }
#endif
        const auto throwingProbe = ffmpegpp::probeFile("unused", []() -> bool { throw 1; });
        require(!throwingProbe.success && throwingProbe.error == "任务已取消",
                "probe cancellation exception escaped or lost cancellation status");
        int probeChecks = 0;
        const auto oneShotProbe = ffmpegpp::probeFile("unused", [&] { return ++probeChecks == 1; });
        require(!oneShotProbe.success && oneShotProbe.error == "任务已取消" && probeChecks == 1,
                "probe forgot a one-shot cancellation");
        for (int i = 0; i < 32; ++i) {
            std::vector<std::string> lines;
            const auto r = Subprocess::runWithProgress({self, "--child-tail"},
                [&](const std::string& line) { lines.push_back(line); }, {}, 3);
            require(r.exit_code == 0 && r.stdout_output == "stdout-tail", "rapid-exit stdout tail was lost");
            require(lines == std::vector<std::string>({"first", "second", "last"}), "rapid-exit stderr records were lost");
        }
        std::atomic<bool> concurrentOk{true};
        std::vector<std::thread> workers;
        for (int i = 0; i < 6; ++i) workers.emplace_back([&, i] {
            for (int j = 0; j < 8; ++j) {
                int lines = 0;
                const auto r = i % 2
                    ? Subprocess::runWithProgress({self, "--child-tail"},
                          [&](const std::string&) { ++lines; }, {}, 3)
                    : Subprocess::run({self, "--child-tail"}, 3);
                if (r.exit_code != 0 || r.stdout_output != "stdout-tail" ||
                    (i % 2 ? lines != 3 : r.stderr_output != "first\rsecond\nlast")) concurrentOk.store(false);
            }
        });
        for (auto& worker : workers) worker.join();
        require(concurrentOk.load(), "concurrent process captures interfered");
        auto r = Subprocess::run({self, "--child-dual-output"}, 5);
        require(r.exit_code == 0 && r.stdout_output.size() == 64 * 4096 &&
                r.stderr_output.size() == 64 * 4096, "dual-stream output deadlocked or lost bytes");
        const auto beforeFailures =
#ifndef _WIN32
            fdCount();
#else
            [] { DWORD count = 0; GetProcessHandleCount(GetCurrentProcess(), &count); return count; }();
#endif
        for (int i = 0; i < 32; ++i) {
            r = Subprocess::run({"/ffmpegpp-test/nonexistent-program"}, 1);
            require(r.exit_code != 0, "nonexistent executable succeeded");
        }
#ifndef _WIN32
        require(beforeFailures == 0 || fdCount() == beforeFailures, "launch failures leaked pipe descriptors");
        noChildLeft();
#else
        DWORD afterFailures = 0;
        GetProcessHandleCount(GetCurrentProcess(), &afterFailures);
        require(afterFailures == beforeFailures, "launch failures leaked handles");
        for (bool progress : {false, true}) {
            const auto start = Clock::now();
            r = progress ? Subprocess::runWithProgress({self, "--child-exit-259"}, {}, {}, 2)
                         : Subprocess::run({self, "--child-exit-259"}, 2);
            require(r.exit_code == 259 && Clock::now() - start < std::chrono::seconds(1),
                    "real Windows exit code 259 was mistaken for a live process");
            SECURITY_ATTRIBUTES sa = {sizeof(sa), nullptr, TRUE};
            HANDLE event = CreateEventW(&sa, TRUE, FALSE, nullptr);
            require(event != nullptr, "test event creation failed");
            const std::vector<std::string> cmd = {self, "--child-signal-handle",
                std::to_string(reinterpret_cast<uintptr_t>(event))};
            r = progress ? Subprocess::runWithProgress(cmd, {}, {}, 2) : Subprocess::run(cmd, 2);
            const bool inherited = WaitForSingleObject(event, 0) == WAIT_OBJECT_0;
            CloseHandle(event);
            require(r.exit_code == 0 && !inherited, "unrelated inheritable handle escaped into child");
        }
#endif
        for (bool progress : {false, true}) {
            auto start = Clock::now();
            auto cancel = [&] { return Clock::now() - start >= std::chrono::milliseconds(100); };
            r = progress ? Subprocess::runWithProgress({self, "--child-block"}, {}, cancel, 3)
                         : Subprocess::run({self, "--child-block"}, 3, cancel);
            require(r.exit_code == -1 && Clock::now() - start < std::chrono::seconds(2), "cancellation failed to stop child");
            int calls = 0;
            auto throwingCancel = [&]() -> bool { if (++calls > 1) throw 1; return false; };
            r = progress ? Subprocess::runWithProgress({self, "--child-block"}, {}, throwingCancel, 3)
                         : Subprocess::run({self, "--child-block"}, 3, throwingCancel);
            require(r.exit_code == -1, "throwing cancellation escaped process cleanup");
            r = progress ? Subprocess::runWithProgress({self, "--child-block"}, {}, {}, 1)
                         : Subprocess::run({self, "--child-block"}, 1);
            require(r.exit_code == -1, "timeout did not stop child");
        }
        r = Subprocess::runWithProgress({self, "--child-tail"},
            [](const std::string&) { throw 1; }, {}, 2);
        require(r.exit_code == 0, "progress callback exception escaped");
#ifndef _WIN32
        const std::string descendantMarker = "/tmp/ffmpegpp-subprocess-descendant-" + std::to_string(getpid());
        std::remove(descendantMarker.c_str());
        r = Subprocess::run({self, "--child-spawn-descendant", descendantMarker}, 3);
        require(r.exit_code == 0, "direct child spawning a descendant failed");
        long descendantPid = 0;
        { std::ifstream marker(descendantMarker); marker >> descendantPid; }
        std::remove(descendantMarker.c_str());
        require(descendantPid > 0, "descendant PID marker was not written");
        const auto descendantDeadline = Clock::now() + std::chrono::seconds(2);
        while (processIsRunning(static_cast<pid_t>(descendantPid)) && Clock::now() < descendantDeadline)
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        require(!processIsRunning(static_cast<pid_t>(descendantPid)), "normal direct-child exit left its descendant running");
        noChildLeft();
#endif
        std::cout << "subprocess robustness regressions passed\n";
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
    return 0;
}
