#include "ffmpegpp_exports.h"
#include "nlohmann/json.hpp"
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <thread>
#include <vector>
#include <sys/stat.h>
#include <unistd.h>

using json = nlohmann::json;
namespace fs = std::filesystem;

static void require(bool ok, const char* message) {
    if (!ok) { std::cerr << message << '\n'; std::exit(1); }
}

static json request(const std::string& id, const std::string& action, const json& params,
                    json* firstProgress = nullptr) {
    const auto text = json({{"id", id}, {"action", action}, {"params", params}}).dump();
    require(ffmpegpp_request(text.c_str()) == 0, "request was rejected");
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    while (std::chrono::steady_clock::now() < deadline) {
        while (char* raw = ffmpegpp_poll()) {
            std::string text(raw);
            ffmpegpp_free(raw);
            auto result = json::parse(text);
            if (firstProgress && firstProgress->is_null() && result.value("task_id", "") == id &&
                result.contains("total_time")) *firstProgress = result;
            if (result.value("id", "") == id) return result;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    require(false, "request timed out");
    return {};
}

static std::string readText(const fs::path& path) {
    std::ifstream input(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(input), {});
}

int main() {
    std::string pattern = (fs::temp_directory_path() / "ffmpegpp-handlers-XXXXXX").string();
    std::vector<char> name(pattern.begin(), pattern.end());
    name.push_back('\0');
    require(mkdtemp(name.data()) != nullptr, "cannot create test directory");
    const fs::path root(name.data());
    struct Cleanup {
        fs::path root;
        ~Cleanup() {
            ffmpegpp_shutdown();
            std::error_code ignored;
            fs::remove_all(root, ignored);
        }
    } cleanup{root};
    const auto tool = root / "fake-media-tool";
    { std::ofstream output(tool); output << "#!/bin/sh\nexit 0\n"; }
    require(chmod(tool.c_str(), 0700) == 0, "cannot chmod media fixture");
    require(ffmpegpp_init() == 0, "backend initialization failed");
    require(request("paths", "set_paths", {{"ffmpeg", tool.string()},
        {"ffprobe", tool.string()}, {"temp_dir", root.string()}}).value("success", false),
        "cannot configure fixture paths");

    const auto countingProbe = root / "counting-probe";
    const auto probeCount = fs::path(countingProbe.string() + ".calls");
    {
        std::ofstream output(countingProbe);
        output << "#!/bin/sh\nprintf 'probe\\n' >> \"$0.calls\"\n"
               << "printf '%s\\n' '"
               << json({{"format", {{"duration", "6.0"}, {"format_name", "matroska"}}},
                        {"streams", {{{"codec_type", "video"}, {"codec_name", "ffv1"},
                                      {"pix_fmt", "yuv420p"}, {"width", 16}, {"height", 16}},
                                     {{"codec_type", "audio"}, {"codec_name", "aac"}}}}}).dump()
               << "'\n";
    }
    require(chmod(countingProbe.c_str(), 0700) == 0, "cannot chmod counting probe");
    require(request("counting-path", "set_paths", {{"ffprobe", countingProbe.string()}}).value("success", false),
        "cannot configure counting probe");
    for (const std::string mode : {"transcode", "audio-only", "subtitle"}) {
        fs::remove(probeCount);
        json firstProgress;
        const auto result = request("single-probe-" + mode, mode == "subtitle" ? "subtitle" : "transcode",
            {{"input", "input.mkv"}, {"output", (root / (mode + ".mkv")).string()},
             {"options", {{"video_codec", mode == "audio-only" ? "none" : "h264"}}},
             {"subtitle_options", {{"subtitle_file", "captions.srt"}}}}, &firstProgress);
        require(result.value("success", false), "valid media task failed with counting probe");
        require(readText(probeCount) == "probe\n", "media task launched ffprobe more than once");
        require(firstProgress.value("total_time", "") == "00:00:06", "reused probe lost initial progress duration");
    }
    require(request("restore-probe-path", "set_paths", {{"ffprobe", tool.string()}}).value("success", false),
        "cannot restore fixture probe");

    for (const std::string action : {"concat", "image_sequence"}) {
        const std::string id = "temp-" + action;
        const auto victim = root / (action + "-preserved.txt");
        const auto oldList = root / ((action == "concat" ? "ffmpegpp_concat_" : "ffmpegpp_imgseq_") + id + ".txt");
        { std::ofstream output(victim); output << "keep this file intact"; }
        fs::create_symlink(victim, oldList);
        const auto result = request(id, action, {{"files", {"input-one.png", "input-two.png"}},
            {"output", (root / (action + ".mp4")).string()}});
        require(result.value("success", false), "normal list-based task failed");
        require(readText(victim) == "keep this file intact", "temporary list followed an existing symlink and overwrote its target");
        require(fs::is_symlink(oldList), "temporary cleanup deleted a file it did not create");
        fs::remove(oldList);
        fs::remove(victim);
    }
    // Resolve file identity, including hard links: warning-only auditing still
    // allows FFmpeg -y to truncate input through an alternate filename.
    const auto source = root / "source.mkv";
    { std::ofstream output(source); output << "original source bytes"; }
    for (bool hardlink : {false, true}) {
        const auto alias = root / (hardlink ? "hardlink.mkv" : "symlink.mkv");
        if (hardlink) fs::create_hard_link(source, alias);
        else fs::create_symlink(source, alias);
        for (const std::string action : {"transcode", "remove_metadata", "extract_frame", "concat", "image_sequence"}) {
            const auto result = request("source-alias-" + action, action,
                {{"input", source.string()}, {"files", {source.string()}}, {"output", alias.string()}});
            require(!result.value("success", true) && result.value("error", "").find("ERROR:") == 0,
                "source alias reached a destructive media command");
            require(readText(source) == "original source bytes", "media command damaged its input file");
        }
        fs::remove(alias);
    }
    for (double rate : {1e-320, 1e9}) {
        const auto result = request("invalid-rate", "image_sequence",
            {{"files", {"input.png"}}, {"output", (root / "rate.mp4").string()}, {"framerate", rate}});
        require(!result.value("success", true), "unrepresentable image sequence duration was accepted");
    }
    const auto missing = root / "missing-directory";
    require(request("missing-path", "set_paths", {{"temp_dir", missing.string()}}).value("success", false),
            "cannot configure unwritable temporary path");
    for (const std::string action : {"concat", "image_sequence"}) {
        const auto result = request("missing-" + action, action,
            {{"files", {"input.png"}}, {"output", (root / "missing.mp4").string()}});
        require(!result.value("success", true), "task continued after temporary list creation failure");
    }
    for (const auto& entry : fs::directory_iterator(root))
        require(entry.path().filename().string().find(".fppx-export-") != 0, "temporary list leaked after task completion");
    require(request("alive", "ping", json::object()).value("success", false), "backend did not recover after failed task");
    // Environment probing must participate in shutdown cancellation too.
    const auto slowTool = root / "slow-media-tool";
    const auto started = root / "environment-started";
    {
        std::ofstream output(slowTool);
        output << "#!/bin/sh\n: > '" << started.string() << "'\nexec sleep 10\n";
    }
    require(chmod(slowTool.c_str(), 0700) == 0, "cannot chmod slow fixture");
    require(request("slow-paths", "set_paths", {{"ffmpeg", slowTool.string()},
        {"ffprobe", slowTool.string()}}).value("success", false), "cannot configure slow environment tools");
    require(ffmpegpp_request(R"({"id":"slow-environment","action":"check_env"})") == 0,
        "environment request rejected");
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    while (!fs::exists(started) && std::chrono::steady_clock::now() < deadline)
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    require(fs::exists(started), "environment probe did not start");
    const auto shutdownStart = std::chrono::steady_clock::now();
    ffmpegpp_shutdown();
    require(std::chrono::steady_clock::now() - shutdownStart < std::chrono::seconds(2),
        "environment probe blocked backend shutdown");
    require(ffmpegpp_init() == 0 && request("restarted", "ping", json::object()).value("success", false),
        "backend did not restart after environment cancellation");
    std::cout << "Handler temporary-file ownership, cleanup, duration bounds, error recovery, and shutdown cancellation passed\n";
}
