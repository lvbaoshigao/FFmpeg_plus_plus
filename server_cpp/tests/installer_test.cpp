#include "installer.h"
#include "subprocess.h"
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <cerrno>
#include <sys/wait.h>

namespace fs = std::filesystem;
static void require(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
struct Fixture {
    fs::path root = fs::temp_directory_path() /
        ("ffmpegpp-installer-test-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    std::string oldPath = std::getenv("PATH") ? std::getenv("PATH") : "";
    bool hadPath = std::getenv("PATH") != nullptr;
    Fixture() { fs::create_directories(root); }
    ~Fixture() {
        if (hadPath) setenv("PATH", oldPath.c_str(), 1); else unsetenv("PATH");
        std::error_code ec; fs::remove_all(root, ec);
    }
};
int main() {
    try {
        Fixture fixture;
        const auto first = fixture.root / "first", second = fixture.root / "second";
        fs::create_directories(first); fs::create_directories(second);
        for (const auto* name : {"ffmpeg", "ffprobe"}) {
            fs::create_directory(first / name); // Searchable directory, not executable file.
            const auto executable = second / name;
            std::ofstream(executable) << "#!/bin/sh\nprintf 'fixture version\\n'\n";
            fs::permissions(executable, fs::perms::owner_read | fs::perms::owner_write | fs::perms::owner_exec);
        }
        const auto path = first.string() + ":" + second.string();
        require(setenv("PATH", path.c_str(), 1) == 0, "cannot set fixture PATH");
        require(ffmpegpp::getFFmpegPath() == (second / "ffmpeg").string(), "directory shadowed ffmpeg executable");
        require(ffmpegpp::getFFprobePath() == (second / "ffprobe").string(), "directory shadowed ffprobe executable");
        const auto tools = ffmpegpp::ensureFFmpeg();
        require(tools.at("all_ok").get<bool>(), "resolved tools did not execute");
        std::cout << "PATH directories skipped; later executable tools resolved and ran\n";
        // The same basename is cached when the first lookup found no tool.
        ffmpegpp::setFFmpegPaths("ffmpeg", "ffprobe");
        require(ffmpegpp::ensureFFmpeg().at("all_ok").get<bool>(), "basename fallback did not retry PATH discovery");
        require(ffmpegpp::getFFmpegPath() == (second / "ffmpeg").string() &&
                ffmpegpp::getFFprobePath() == (second / "ffprobe").string(), "retried executable paths were not cached");

        const auto slowTool = fixture.root / "slow-ffmpeg";
        const auto nextTool = fixture.root / "next-ffprobe";
        const auto childPidPath = fs::path(slowTool.string() + ".pid");
        const auto nextStarted = fs::path(nextTool.string() + ".started");
        std::ofstream(slowTool) << "#!/bin/sh\nprintf '%s\\n' \"$$\" > \"$0.pid\"\nexec /bin/sleep 10\n";
        std::ofstream(nextTool) << "#!/bin/sh\nprintf started > \"$0.started\"\nprintf 'fixture version\\n'\n";
        for (const auto& executable : {slowTool, nextTool})
            fs::permissions(executable, fs::perms::owner_read | fs::perms::owner_write | fs::perms::owner_exec);
        ffmpegpp::setFFmpegPaths(slowTool.string(), nextTool.string());
        const auto requireCancelled = [](const std::function<bool()>& cancel) {
            bool cancelled = false;
            try { ffmpegpp::ensureFFmpeg(cancel); }
            catch (const std::runtime_error& e) { cancelled = std::string(e.what()) == "任务已取消"; }
            require(cancelled, "environment check did not report cancellation");
        };
        requireCancelled([] { return true; });
        require(!fs::exists(childPidPath) && !fs::exists(nextStarted), "pre-cancelled check launched a tool");
        requireCancelled([]() -> bool { throw 1; });
        require(!fs::exists(childPidPath), "throwing pre-cancel callback launched a tool");

        for (const bool throwing : {false, true}) {
            const auto start = std::chrono::steady_clock::now();
            bool requested = false;
            requireCancelled([&] {
                if (requested || !fs::exists(childPidPath)) return false;
                requested = true; // A one-shot signal must remain latched after run() returns.
                if (throwing) throw 1;
                return true;
            });
            const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now() - start).count();
            require(elapsed < 1500, "cancelled version check waited for its timeout");
            require(requested && !fs::exists(nextStarted), "cancellation continued to ffprobe");
            int childPid = 0;
            std::ifstream(childPidPath) >> childPid;
            require(childPid > 0, "slow tool did not record its pid");
            errno = 0;
            require(waitpid(childPid, nullptr, WNOHANG) == -1 && errno == ECHILD, "cancelled tool was not reaped");
            fs::remove(childPidPath);
            std::cout << "Version probe " << (throwing ? "throwing callback" : "one-shot cancellation")
                      << " returned and reaped child in " << elapsed << " ms\n";
        }
        ffmpegpp::setFFmpegPaths((second / "ffmpeg").string(), (second / "ffprobe").string());
        require(ffmpegpp::ensureFFmpeg().at("all_ok").get<bool>(), "environment check did not recover after cancellation");
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
