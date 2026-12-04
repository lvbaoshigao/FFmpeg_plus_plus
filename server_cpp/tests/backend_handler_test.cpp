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

static void exportCancellationRegressions(const fs::path& root) {
    const json graph = {
        {"nodes", {{{"id", "start"}, {"type", "start"},
                    {"params", {{"file_media_type", "video"}}}, {"x", 0}, {"y", 0}},
                   {{"id", "process"}, {"type", "avProcess"},
                    {"params", {{"video_codec", "h264"}, {"preset", "medium"}}}, {"x", 100}, {"y", 0}},
                   {{"id", "output"}, {"type", "output"},
                    {"params", json::object()}, {"x", 200}, {"y", 0}}}},
        {"connections", {{{"id", "first"}, {"from", "start"}, {"to", "process"}, {"kind", "data"}},
                         {{"id", "last"}, {"from", "process"}, {"to", "output"}, {"kind", "data"}}}},
        {"logicBlocks", json::array()}
    };
    for (int version : {1, 2, 3}) {
        const auto suffix = std::to_string(version);
        const auto destination = root / ("cancelled-export-v" + suffix + ".fppx");
        const std::string action = version == 1 ? "fppx_legacy_export" : "fppx2_export";
        json params = {{"path", destination.string()}, {"mode", 1},
                       {"graph", graph}, {"description", "original export"}};
        if (version != 1) params["format_version"] = version;
        const auto normal = request("export-normal-v" + suffix, action, params);
        require(normal.value("success", false), "valid export cancellation fixture failed");
        const auto preserved = readText(destination);
        require(!preserved.empty(), "normal export created an empty fixture");
        params["description"] = "cancelled changes must not be published";
        const std::string cancelledId = "export-cancelled-v" + suffix;
        require(request("cancel-export-v" + suffix, "cancel",
            {{"task_ids", {cancelledId}}}).value("success", false),
            "cannot cancel the pending export id");
        const auto cancelled = request(cancelledId, action, params);
        require(!cancelled.value("success", true) &&
                cancelled.value("error", "").find("取消") != std::string::npos,
            "export ignored its FFI cancellation callback");
        require(readText(destination) == preserved,
            "cancelled export committed over an existing configuration");
    }
}

static void visualizationAdmissionRegressions(const fs::path& root) {
    const auto probe = root / "visualization-probe";
    const auto metadata = fs::path(probe.string() + ".json");
    const auto mediaTool = root / "visualization-ffmpeg";
    const auto started = fs::path(mediaTool.string() + ".started");
    const auto input = root / "visualization-input.wav";
    { std::ofstream output(input); output << "controlled audio source"; }
    {
        std::ofstream output(probe);
        output << "#!/bin/sh\nexec /bin/cat \"$0.json\"\n";
    }
    {
        std::ofstream output(mediaTool);
        output << "#!/bin/sh\n: > \"$0.started\"\nfor target do :; done\n"
               << "printf 'controlled visualization' > \"$target\"\n";
    }
    require(chmod(probe.c_str(), 0700) == 0 && chmod(mediaTool.c_str(), 0700) == 0,
        "cannot chmod visualization fixtures");
    require(request("visualization-paths", "set_paths",
        {{"ffmpeg", mediaTool.string()}, {"ffprobe", probe.string()}}).value("success", false),
        "cannot configure visualization fixtures");
    // Exercise the exact built-in graph shape through the native media worker.
    // A still output does not bound the audio frames retained until input EOF.
    for (const std::string visualizer : {"showwavespic", "showspectrumpic"}) {
        const auto destination = root / (visualizer + ".png");
        const std::string graph = "[0:a:0]" + visualizer + (visualizer == "showwavespic"
            ? "=s=64x64:colors=0x4cc9f0:draw=full"
            : "=s=64x64:legend=disabled:scale=log") + ",format=rgb24[image]";
        for (const bool oversized : {true, false}) {
            {
                std::ofstream output(metadata);
                output << json({{"format", {{"duration", oversized ? "3600" : "1"},
                                             {"format_name", "wav"}}},
                    {"streams", {{{"codec_type", "audio"}, {"codec_name", "pcm_s16le"},
                                  {"sample_rate", "48000"}, {"channels", 2}}}}}).dump();
            }
            { std::ofstream output(destination); output << "previous complete visualization"; }
            fs::remove(started);
            const auto result = request("visualization-" + visualizer + (oversized ? "-large" : "-small"), "plugin_ffmpeg",
                {{"input", input.string()}, {"output", destination.string()},
                 {"arguments", {"-filter_complex", graph, "-map", "[image]", "-frames:v", "1"}},
                 {"input_type", "audio"}, {"output_type", "image"}});
            if (oversized) {
                require(!result.value("success", true) &&
                        result.value("error", "").find("budget") != std::string::npos,
                    "whole-audio visualization bypassed the handler buffer budget");
                require(!fs::exists(started), "over-budget visualization launched FFmpeg");
                require(readText(destination) == "previous complete visualization",
                    "over-budget visualization damaged the existing output");
            } else {
                require(result.value("success", false) && fs::exists(started),
                    "normal built-in visualization graph was rejected");
                require(readText(destination) == "controlled visualization",
                    "normal visualization did not publish its new output");
            }
        }
    }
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

    exportCancellationRegressions(root);

    // A successful process exit is not evidence that an image was generated:
    // real FFmpeg returns 0 without an image when seeking past EOF.
    const auto frame = root / "frame.png";
    auto frameReply = request("frame-no-output", "extract_frame",
        {{"input", tool.string()}, {"output", frame.string()}, {"time", 10.0}});
    require(!frameReply.value("success", true) && !fs::exists(frame),
        "extract frame reported success without creating an image");
    { std::ofstream output(frame); output << "previous complete image"; }
    frameReply = request("frame-existing-output", "extract_frame",
        {{"input", tool.string()}, {"output", frame.string()}, {"time", 10.0}});
    require(!frameReply.value("success", true) && readText(frame) == "previous complete image",
        "extract frame accepted an old image as newly generated output");
    for (const auto& value : std::vector<json>{-1, 1e100, "0"}) {
        frameReply = request("frame-invalid-time", "extract_frame",
            {{"input", tool.string()}, {"output", frame.string()}, {"time", value}});
        require(!frameReply.value("success", true), "extract frame accepted an invalid time");
    }
    for (bool success : {false, true}) {
        {
            std::ofstream output(tool);
            output << "#!/bin/sh\nfor target do :; done\nprintf 'new image' > \"$target\"\nexit "
                   << (success ? 0 : 1) << "\n";
        }
        frameReply = request("frame-write", "extract_frame",
            {{"input", tool.string()}, {"output", frame.string()}, {"time", 0}});
        require(frameReply.value("success", !success) == success,
            "extract frame did not propagate the process/output result");
        require(readText(frame) == (success ? "new image" : "previous complete image"),
            "failed extract frame replaced an existing image with partial output");
    }
    for (const auto& entry : fs::directory_iterator(root))
        require(entry.path().filename().string().find("fppx-tmp-") != 0,
            "extract frame leaked its private output after completion");
    { std::ofstream output(tool); output << "#!/bin/sh\nexit 0\n"; }

    visualizationAdmissionRegressions(root);
    require(request("restore-visualization-paths", "set_paths",
        {{"ffmpeg", tool.string()}, {"ffprobe", tool.string()}}).value("success", false),
        "cannot restore paths after visualization admission tests");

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
    // An auxiliary request owns its id across worker, auxiliary and inline
    // dispatch. A rejection must not emit a same-id terminal response, which
    // would otherwise complete the original caller prematurely.
    for (const char* action : {"probe", "remove_metadata", "ping", "cancel", "set_paths"}) {
        const auto duplicate = json({{"id", "slow-environment"}, {"action", action}}).dump();
        require(ffmpegpp_request(duplicate.c_str()) == -1,
            "an active auxiliary request id was reused by another dispatch path");
    }
    while (char* raw = ffmpegpp_poll()) {
        const std::string text(raw);
        ffmpegpp_free(raw);
        require(json::parse(text).value("id", "") != "slow-environment",
            "duplicate id rejection emitted the original request's terminal reply");
    }
    const auto shutdownStart = std::chrono::steady_clock::now();
    ffmpegpp_shutdown();
    require(std::chrono::steady_clock::now() - shutdownStart < std::chrono::seconds(2),
        "environment probe blocked backend shutdown");
    require(ffmpegpp_init() == 0 && request("restarted", "ping", json::object()).value("success", false),
        "backend did not restart after environment cancellation");
    std::cout << "Handler temporary-file ownership, cleanup, duration bounds, error recovery, and shutdown cancellation passed\n";
}
