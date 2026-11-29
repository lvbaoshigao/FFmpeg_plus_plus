#include "ffmpegpp_exports.h"
#include "subprocess.h"
#include "nlohmann/json.hpp"
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <thread>
#include <vector>
#include <fstream>
#include <sys/stat.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif

using namespace ffmpegpp;
using Clock = std::chrono::steady_clock;
static void require(bool ok, const char* message) {
    if (!ok) { std::cerr << message << '\n'; std::exit(1); }
}
static std::vector<nlohmann::json> pollAll() {
    std::vector<nlohmann::json> messages;
    while (char* p = ffmpegpp_poll()) {
        std::string text(p);
        ffmpegpp_free(p);
        messages.push_back(nlohmann::json::parse(text));
    }
    return messages;
}
static nlohmann::json awaitReply(const std::string& id, nlohmann::json* progress = nullptr) {
    const auto deadline = Clock::now() + std::chrono::seconds(2);
    while (Clock::now() < deadline) {
        for (const auto& message : pollAll()) {
            if (progress && message.value("task_id", "") == id && message.contains("fps"))
                *progress = message;
            if (message.value("id", "") == id) return message;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    require(false, "request did not produce a correlated reply");
    return {};
}

static void requireRejected(const std::string& request, const std::string& id) {
    require(ffmpegpp_request(request.c_str()) == -1, "malformed request accepted");
    const auto reply = awaitReply(id);
    require(!reply.value("success", true), "malformed request did not return an error");
}

int main() {
#ifdef __linux__
    // Reap test grandchildren explicitly; no background processes escape tests.
    prctl(PR_SET_CHILD_SUBREAPER, 1);
#endif
    auto start = Clock::now();
    auto r = Subprocess::runWithProgress({"/bin/sh", "-c", "sleep 10 & echo $!; printf 'first\\rsecond\\nlast' >&2"},
        [](const std::string&) {}, [] { return false; });
    auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - start).count();
    require(r.exit_code == 0, "descendant parent exit status lost");
    require(elapsed < 1500, "progress join blocked on descendant pipe");
    int descendant = std::stoi(r.stdout_output);
    kill(descendant, SIGKILL);
    waitpid(descendant, nullptr, 0);
    std::cout << "descendant-held pipe returned in " << elapsed << " ms\n";

    start = Clock::now();
    r = Subprocess::run({"/bin/sh", "-c", "sleep 10 & echo $!"}, 1);
    elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - start).count();
    descendant = std::stoi(r.stdout_output);
    kill(descendant, SIGKILL);
    waitpid(descendant, nullptr, 0);
    require(r.exit_code == 0 && elapsed < 1500, "sync drain blocked on descendant pipe");
    std::cout << "sync descendant-held pipe returned in " << elapsed << " ms\n";

    // The capture limit is inclusive: exactly 16 MiB is not truncation.
    for (const char* stream : {"stdout", "stderr"}) {
        std::string script = "head -c " + std::to_string(kMaxOutputBytes) + " /dev/zero";
        if (std::string(stream) == "stderr") script += " >&2";
        r = Subprocess::run({"/bin/sh", "-c", script}, 5);
        require(r.exit_code == 0 && !r.output_truncated, "exact capture limit rejected");
        require((std::string(stream) == "stdout" ? r.stdout_output : r.stderr_output).size() == kMaxOutputBytes,
                "exact capture limit lost bytes");
    }

    std::vector<std::string> lines;
    r = Subprocess::runWithProgress({"/bin/sh", "-c", "printf 'abc'; printf 'first\\rsecond\\nlast' >&2"},
        [&](const std::string& line) { lines.push_back(line); }, [] { return false; });
    require(r.exit_code == 0 && r.stdout_output == "abc", "tail stdout lost");
    require(lines == std::vector<std::string>({"first", "second", "last"}), "stderr CR/LF or final line lost");
    r = Subprocess::runWithProgress({"/bin/sh", "-c", "printf final >&2"},
        [](const std::string&) { throw 1; }, [] { return false; });
    require(r.exit_code == 0, "callback exception escaped final flush");

    for (const char* stream : {"stdout", "stderr"}) {
        std::string script = "head -c 20000000 /dev/zero";
        if (std::string(stream) == "stderr") script += " >&2";
        size_t longest = 0;
        r = Subprocess::runWithProgress({"/bin/sh", "-c", script},
            [&](const std::string& line) { longest = std::max(longest, line.size()); }, [] { return false; });
        require(r.output_truncated && r.exit_code != 0, "oversize output accepted");
        require(r.stdout_output.size() <= kMaxOutputBytes && longest <= kMaxOutputBytes, "output memory cap exceeded");
        std::cout << stream << " capped at " << std::max(longest, r.stdout_output.size()) << " bytes\n";
    }
    start = Clock::now();
    r = Subprocess::runWithProgress({"/bin/sh", "-c", "exec sleep 10"}, {},
        [&] { return Clock::now() - start > std::chrono::milliseconds(100); });
    require(r.exit_code == -1 && Clock::now() - start < std::chrono::seconds(1), "cancel did not terminate promptly");
    start = Clock::now();
    r = Subprocess::run({"/bin/sh", "-c", "exec sleep 10"}, 0,
        [&] { return Clock::now() - start > std::chrono::milliseconds(100); });
    require(r.exit_code == -1 && Clock::now() - start < std::chrono::seconds(1), "sync cancel did not terminate promptly");
    r = Subprocess::run({"/bin/sh", "-c", "exec sleep 10"}, 0, []() -> bool { throw 1; });
    require(r.exit_code == -1, "throwing sync cancellation escaped");

    require(ffmpegpp_init() == 0, "FFI init failed");
    pollAll();
    for (const char* invalid : {"[]", "{\"action\":5}", "{\"action\":\"probe\",\"id\":7}"})
        require(ffmpegpp_request(invalid) == -1, "invalid request shape accepted");
    require(ffmpegpp_request("{\"id\":\"ping\",\"action\":\"ping\"}") == 0, "ping failed");
    auto messages = pollAll();
    require(messages.back()["data"]["pong"] == true, "ping protocol changed");
    for (const char* invalid : {
        R"({"id":"known-error","action":"set_paths","params":null})",
        R"({"id":"known-error","action":7})",
        R"({"id":"known-error","action":"cancel","params":{"task_ids":"all"}})",
        R"({"id":"known-error","action":"cancel","params":{"task_ids":["valid",7]}})",
        R"({"id":"known-error","action":"cancel","params":{"task_ids":[""]}})",
        R"({"id":"known-error","action":"pause","params":{"task_id":"unknown-task"}})"})
        requireRejected(invalid, "known-error");
    for (const char* invalid : {
        R"({"id":18446744073709551616,"action":"ping"})",
        R"({"id":1.5,"action":"ping"})",
        R"({"id":false,"action":"ping"})",
        R"({"id":"","action":"probe"})",
        R"({"action":"probe"})",
        "{", "null"})
        requireRejected(invalid, "unknown");
    requireRejected(nlohmann::json({{"id", std::string(1025, 'i')}, {"action", "ping"}}).dump(), "unknown");
    const std::string nested = R"({"id":"deep","action":"ping","params":{"value":)" +
        std::string(80, '[') + "0" + std::string(80, ']') + "}}";
    requireRejected(nested, "unknown");
    const auto quoted = nlohmann::json({{"id", "quoted"}, {"action", "ping"},
        {"params", {{"value", std::string(200, '[') + "\\\"" + std::string(200, '}')}}}}).dump();
    require(ffmpegpp_request(quoted.c_str()) == 0 && awaitReply("quoted").value("success", false),
            "depth scanner counted brackets inside escaped strings");
    std::string oversized(1u << 22, 'x');
    require(ffmpegpp_request(oversized.c_str()) == -1, "oversized request accepted");
    require(ffmpegpp_request(nullptr) == -1, "null request accepted");
    require(ffmpegpp_request(R"({"id":"recovered","action":"ping"})") == 0 &&
            awaitReply("recovered")["data"]["pong"] == true, "backend did not recover after malformed input");
    // Drive the real progress writer through FFI with finite decimals outside
    // int range. Sanitizers catch an unsafe double -> int conversion here.
    const char* tempDir = std::getenv("TMPDIR");
    std::string toolPattern = std::string(tempDir && *tempDir ? tempDir : "/tmp") + "/ffmpegpp-progress-XXXXXX";
    std::vector<char> toolName(toolPattern.begin(), toolPattern.end());
    toolName.push_back('\0');
    const int toolFd = mkstemp(toolName.data());
    require(toolFd >= 0, "cannot create progress fixture");
    close(toolFd);
    struct ToolCleanup {
        const char* path;
        ~ToolCleanup() { unlink(path); }
    } toolCleanup{toolName.data()};
    {
        std::ofstream tool(toolName.data());
        tool << "#!/bin/sh\nprintf 'frame=1 fps=" << std::string(100, '9')
             << " bitrate=" << std::string(100, '9')
             << "kbits/s time=00:00:01.00 speed=1.0x\\n' >&2\n";
    }
    require(chmod(toolName.data(), 0700) == 0, "cannot make progress fixture executable");
    const auto paths = nlohmann::json({{"id", "fixture-paths"}, {"action", "set_paths"},
        {"params", {{"ffmpeg", toolName.data()}, {"ffprobe", toolName.data()}}}}).dump();
    require(ffmpegpp_request(paths.c_str()) == 0 && awaitReply("fixture-paths").value("success", false),
            "progress fixture paths rejected");
    const auto progressRequest = nlohmann::json({{"id", "large-progress"}, {"action", "remove_metadata"},
        {"params", {{"input", toolName.data()}, {"output", std::string(toolName.data()) + ".out"}}}}).dump();
    nlohmann::json largeStats;
    require(ffmpegpp_request(progressRequest.c_str()) == 0 &&
            awaitReply("large-progress", &largeStats).value("success", false),
            "large finite progress fields stopped backend service");
    require(largeStats.value("fps", "") == "2147483647" &&
            largeStats.value("bitrate", "") == "2147483647 kb/s",
            "finite progress outside int range was not clamped");
    require(ffmpegpp_request(R"({"id":"restore-paths","action":"set_paths"})") == 0 &&
            awaitReply("restore-paths").value("success", false), "cannot reset progress fixture paths");

    // The removed standalone command API must use the unknown-action path.
    require(ffmpegpp_request(R"({"id":"removed-command","action":"custom_command","params":{}})") == 0,
            "removed command request was not queued");
    bool removedCommandRejected = false;
    auto deadline = Clock::now() + std::chrono::seconds(2);
    while (!removedCommandRejected && Clock::now() < deadline) {
        for (const auto& message : pollAll()) {
            if (message.value("id", "") != "removed-command") continue;
            require(message.value("success", true) == false, "removed command action succeeded");
            require(message.value("error", "") == "未知 action: custom_command", "removed command handler still exists");
            removedCommandRejected = true;
        }
        if (!removedCommandRejected) std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    require(removedCommandRejected, "removed command action did not produce a reply");
    // Old output must not cross an FFI shutdown/init boundary.
    ffmpegpp_request("{\"id\":\"old\",\"action\":\"ping\"}");
    ffmpegpp_request("{\"action\":\"shutdown\"}");
    require(ffmpegpp_request("{\"action\":\"ping\"}") == -1, "request accepted after shutdown signal");
    std::thread a(ffmpegpp_shutdown), b(ffmpegpp_shutdown);
    a.join(); b.join();
    ffmpegpp_init();
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    messages = pollAll();
    require(messages.size() == 1 && messages[0]["type"] == "ready", "FFI reinitialization did not publish a fresh ready event");
    for (int i = 0; i < 25; ++i) {
        ffmpegpp_request("{\"id\":\"aux\",\"action\":\"fppx2_import\"}");
        std::thread request([] { ffmpegpp_request("{\"action\":\"ping\"}"); });
        std::thread stop1(ffmpegpp_shutdown), stop2(ffmpegpp_shutdown);
        request.join(); stop1.join(); stop2.join();
        ffmpegpp_init();
    }
    ffmpegpp_shutdown();
    std::cout << "FFI lifecycle, protocol, and malformed requests passed\n";
}
