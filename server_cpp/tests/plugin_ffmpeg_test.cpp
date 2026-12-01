#include "plugin_ffmpeg.h"
#include "probe.h"
#include "ffmpegpp_exports.h"
#include "json_io.h"

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iostream>
#include <stdexcept>
#include <thread>

using ffmpegpp::json;
namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;
// Compile the production builder into this target for direct, platform-neutral
// tests; ABI integration below exercises the real shared-library implementation.
namespace ffmpegpp {
ProbeResult probeFile(const std::string&, const std::function<bool()>&) { return {}; }
std::string getFFmpegPath() { return "ffmpeg"; }
bool runFFmpegProcess(const std::string&, const std::vector<std::string>&, const CancelCheck&,
                      const std::string&, bool, int, std::uint64_t, bool, bool) {
    throw std::runtime_error("unit-test process stub must not be called");
}
void JsonWriter::reply(const std::string&, bool, const json&, const std::string&) {
    throw std::runtime_error("unit-test reply stub must not be called");
}
}
static void require(bool ok, const std::string& text) { if (!ok) throw std::runtime_error(text); }
struct TempFiles {
    fs::path root = fs::temp_directory_path() / ("plugin-ffmpeg-test-" + std::to_string(Clock::now().time_since_epoch().count()));
    TempFiles() { fs::create_directories(root); }
    ~TempFiles() { std::error_code ec; fs::remove_all(root, ec); }
    std::string path(const std::string& filename) const { return (root / fs::u8path(filename)).u8string(); }
};
static int fakeTool(int argc, char** argv) {
    const std::string option = argv[1];
    if (argc == 2 && (option == "-encoders" || option == "-decoders" || option == "-formats" ||
                      option == "-filters" || option == "-protocols" || option == "-hwaccels")) {
        const auto executable = fs::u8path(argv[0]);
        const auto name = executable.stem().u8string();
        std::ofstream(executable.parent_path() / (name + ".queries"), std::ios::app) << option << '\n';
        if (fs::exists(executable.parent_path() / (name + ".slow")))
            std::this_thread::sleep_for(std::chrono::seconds(10));
        if (option == "-encoders" || option == "-decoders")
            std::cout << " ------\n V..... " << name << "_video description\n A..... " << name << "_audio description\n";
        else if (option == "-formats") std::cout << " ---\n DE " << name << "_format description\n";
        else if (option == "-filters") std::cout << "Filters:\n ... " << name << "_filter V->V description\n";
        else if (option == "-protocols") std::cout << "Input:\n file\nOutput:\n file\n";
        else std::cout << "Hardware acceleration methods:\n cuda\n";
        return 0;
    }
    if (option == "-v") {
        std::ofstream(fs::u8path(argv[argc - 1]).parent_path() / "ffprobe-called.marker") << "unexpected probe";
        if (fs::u8path(argv[argc - 1]).filename() == "slow-probe.mp4")
            std::this_thread::sleep_for(std::chrono::seconds(10));
        const auto inputName = fs::u8path(argv[argc - 1]).filename();
        const bool oversizedReverse = inputName == "oversized-reverse.mp4";
        const bool silentReverse = inputName == "silent-reverse.mp4";
        const bool unreadableReverse = inputName == "unreadable-reverse.mp4";
        if (oversizedReverse) {
            std::cout << R"({"format":{"duration":"5.0","size":"10","format_name":"matroska"},"streams":[{"codec_type":"video","codec_name":"h264","width":1920,"height":1080,"pix_fmt":"yuv420p","avg_frame_rate":"30/1","r_frame_rate":"30/1","nb_frames":"150"}]})";
        } else if (silentReverse) {
            std::cout << R"({"format":{"duration":"5.0","size":"10","format_name":"matroska"},"streams":[{"codec_type":"video","codec_name":"h264","width":32,"height":32,"pix_fmt":"yuv420p","avg_frame_rate":"25/1","r_frame_rate":"25/1","nb_frames":"125"}]})";
        } else if (unreadableReverse) {
            std::cout << "not-json";
        } else {
            std::cout << R"({"format":{"duration":"5.0","size":"10","format_name":"matroska"},"streams":[{"codec_type":"video","codec_name":"h264","width":32,"height":32,"pix_fmt":"yuv420p","avg_frame_rate":"25/1","r_frame_rate":"25/1","nb_frames":"125"},{"codec_type":"audio","codec_name":"pcm_s16le","sample_rate":"44100","channels":1}]})";
        }
        return 0;
    }
    std::vector<std::string> args(argv + 1, argv + argc);
    std::ofstream(fs::u8path(args.back()).parent_path() / "ffmpeg-called.marker") << "started";
    require(std::count(args.begin(), args.end(), "-i") == 1, "fake tool observed multiple inputs");
    require(std::find(args.begin(), args.end(), "-nostdin") != args.end(), "stdin control missing");
    std::cerr << "  Duration: 00:00:05.00, start: 0.000000, bitrate: 10 kb/s\n";
    bool longRun = false, fail = false, emptyOutput = false;
    for (size_t i = 0; i + 1 < args.size(); ++i) {
        if (args[i] == "-t" && args[i + 1] == "99") longRun = true;
        if (args[i] == "-crf" && args[i + 1] == "61") fail = true;
        if (args[i] == "-crf" && args[i + 1] == "60") emptyOutput = true;
    }
    if (fail) {
        std::ofstream(fs::u8path(args.back()), std::ios::binary) << "partial failed output";
        std::cerr << "controlled FFmpeg failure\n";
        return 7;
    }
    for (int i = 0; i < (longRun ? 1000 : 4); ++i) {
        std::cerr << "frame= " << i + 1 << " fps=25 time=00:00:01.00 bitrate=10kbits/s speed=1.0x\r" << std::flush;
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
    if (emptyOutput) return 0;
    std::ofstream out(fs::u8path(args.back()), std::ios::binary); out << "controlled output";
    return out.good() ? 0 : 8;
}
static std::vector<json> inbox;
static void collect() {
    while (char* p = ffmpegpp_poll()) {
        const std::string text(p); ffmpegpp_free(p); inbox.push_back(json::parse(text));
    }
}
static json waitFor(const std::function<bool(const json&)>& predicate) {
    const auto deadline = Clock::now() + std::chrono::seconds(5);
    while (Clock::now() < deadline) {
        collect();
        const auto found = std::find_if(inbox.begin(), inbox.end(), predicate);
        if (found != inbox.end()) { auto result = *found; inbox.erase(found); return result; }
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    throw std::runtime_error("ABI event wait timed out");
}
static json reply(const std::string& id) {
    return waitFor([&](const json& j) { return j.value("id", "") == id && j.contains("success"); });
}
static void send(const std::string& id, const std::string& action, const json& params = json::object()) {
    const auto request = json{{"id", id}, {"action", action}, {"params", params}}.dump();
    require(ffmpegpp_request(request.c_str()) == 0, "ABI request rejected: " + action);
}
static void active(const std::string& id) {
    waitFor([&](const json& j) { return j.value("type", "") == "progress" && j.value("task_id", "") == id && j.value("progress", 0.0) > 0; });
}
int main(int argc, char** argv) {
    try {
        if (argc > 1) return fakeTool(argc, argv);
        TempFiles files;
        const auto input = files.path("input ; literal file.mp4");
        const auto output = files.path("output ; literal file.mp4");
        std::ofstream(fs::u8path(input)) << "input";
        auto build = [&](const json& args, const std::string& type = "video", const std::string& target = "") {
            return ffmpegpp::buildPluginFFmpegCommand(input, target.empty() ? output : target, args, "video", type);
        };
        const auto command = build({"-vf", "eq=brightness=0.1:contrast=1.2:saturation=0.9,scale=1280:-2,transpose=1,setsar=1,setpts=PTS/2", "-c:v", "libx264", "-crf", "23", "-r", "30000/1001", "-c:a", "copy"});
        require(command.front() == "ffmpeg" && command.back() == output, "host binary/output binding changed");
        require(std::count(command.begin(), command.end(), "-i") == 1, "expected exactly one host input");
        const auto in = std::find(command.begin(), command.end(), "-i");
        require(in != command.end() && *std::next(in) == input, "input argv boundary changed");
        require(std::find(command.begin(), command.end(), "-protocol_whitelist") != command.end(), "protocol restrictions missing");
        require(std::find(command.begin(), command.end(), "-format_whitelist") != command.end(), "demuxer restrictions missing");
        const auto reversePlan = ffmpegpp::buildPluginFFmpegPlan(input, output, json::array({"-vf", "reverse"}), "video", "video");
        require(reversePlan.buffers_video && !reversePlan.buffers_audio, "video reverse lost its buffer marker");
        const auto safeReverse = ffmpegpp::pluginFFmpegBufferUsage(reversePlan.command);
        require(safeReverse.video_reverse && !safeReverse.unbounded_transform_chain, "simple video reverse was not budgetable");
        const auto canonicalReverse = ffmpegpp::pluginFFmpegBufferUsage({
            "ffmpeg", "-i", input, "-vf", "reverse,setpts=PTS-STARTPTS",
            "-af", "areverse,asetpts=PTS-STARTPTS", output});
        require(canonicalReverse.video_reverse && canonicalReverse.audio_reverse &&
                    !canonicalReverse.unbounded_transform_chain,
                "built-in reverse timestamp-reset chain was rejected");
        const auto unsafeReverse = ffmpegpp::pluginFFmpegBufferUsage({"ffmpeg", "-i", input, "-vf", "scale=640:360,reverse", output});
        require(unsafeReverse.video_reverse && unsafeReverse.unbounded_transform_chain, "reverse after an upstream transform was not fail-closed");
        const auto unsafeAudioReverse = ffmpegpp::pluginFFmpegBufferUsage({
            "ffmpeg", "-i", input, "-af", "volume=2,areverse,asetpts=PTS-STARTPTS", output});
        require(unsafeAudioReverse.audio_reverse && unsafeAudioReverse.unbounded_transform_chain,
                "audio reverse after an upstream transform was not fail-closed");
        build({"-af", "loudnorm=I=-16:TP=-1.5:LRA=11,atempo=1.1,afade=t=in:d=1,highpass=f=80,lowpass=f=16000,aformat=sample_fmts=fltp:channel_layouts=stereo", "-ar", "48000", "-ac", "2", "-b:a", "192k", "-c:a", "aac"}, "audio", files.path("audio.m4a"));
        build({"-filter_complex", "[0:v]split=2[a][b];[a]scale=320:240[x];[x][b]overlay=0:0[v]", "-map", "[v]", "-map", "0:a?"});
        const auto image = ffmpegpp::buildPluginFFmpegCommand(input, files.path("wave.png"),
            {"-filter_complex", "[0:a]showwavespic=s=640x120:colors=0x00ccff[v]", "-map", "[v]", "-frames:v", "1", "-c:v", "png"}, "audio", "image");
        require(image[image.size() - 3] == "-frames:v" && image[image.size() - 2] == "1", "single image guard missing");
        ffmpegpp::buildPluginFFmpegCommand(input, files.path("spectrum.png"), {"-filter_complex", "[0:a]showspectrumpic=s=640x480[v]", "-map", "[v]"}, "audio", "image");
        const auto caps = ffmpegpp::pluginFFmpegCapabilities();
        require(caps["api_version"] == 1 && caps["max_arguments"] == 128 && caps["max_argument_bytes"] == 8192 && caps["max_total_argument_bytes"] == 32768, "capability limits differ from contract");
        require(caps["resource_limits"]["max_wall_time_sec"] == 600 &&
                caps["resource_limits"]["max_output_bytes"] == 512ull * 1024 * 1024 &&
                caps["resource_limits"]["max_buffered_media_bytes"] == 256ull * 1024 * 1024,
                "FFmpeg resource limits missing from capability response");
        unsigned rejected = 0;
        auto reject = [&](const json& args) {
            bool failed = false; try { build(args); } catch (const std::exception&) { failed = true; }
            require(failed, "unsafe/malformed plan accepted: " + args.dump()); ++rejected;
        };
        for (const json& args : std::vector<json>{
            {"-i", "/etc/passwd"}, {"-vf", "null", "/tmp/other.mp4"}, {"-f", "hls"}, {"-f", "tee"}, {"-f", "segment"}, {"-f", "image2"},
            {"-report"}, {"-passlogfile", "/tmp/pass"}, {"-progress", "http://example.invalid"}, {"-filter_complex_script", "/tmp/graph"},
            {"-/vf", "/tmp/graph"}, {"-vf=movie=/etc/passwd"}, {"-filter:v", "null"}, {"-c:v", "libx264", "-c:v", "copy"},
            {"-vf", "movie=/etc/passwd"}, {"-af", "amovie=/etc/passwd"}, {"-vf", "drawtext=textfile=/etc/passwd"},
            {"-vf", "scale=/w=/etc/passwd"}, {"-vf", "scale=2:2,movie=/etc/passwd"}, {"-vf", "scale=2:2\\,movie=/etc/passwd"},
            {"-vf", "scale@alias=2:2"}, {"-vf", "scale=2:2;null"}, {"-vf", "scale=2:2,"}, {"-vf", "scale=2:2, null"}, {"-vf", "scale=w='iw':h=2"},
            {"-filter_complex", "[1:v]null[v]"}, {"-filter_complex", "[0:s]null[v]"}, {"-filter_complex", "[missing]null[v]"},
            {"-filter_complex", "null[v]"}, {"-filter_complex", "[0:v]split=17[a][b]"}, {"-filter_complex", "[0:v]split=2[a][a]"},
            {"-map", "[missing]"}, {"-map", "1:v"}, {"-map", "0:d"}, {"-map", "0"},
            {"-vf", "null", "-filter_complex", "[0:v]null[v]"}, {"-ar", "NaN"}, {"-ac", "-1"}, {"-r", "1/0"}, {"-t", "0"}, {"-crf"},
            {"-b:a", "999999999M"}, {"-vf", "null", "-an", "unexpected"}, json::object(), json::array({1}),
            json::array({"-vf", std::string("null\0,scale=1:1", 15)}), json::array({std::string(8193, 'x')})
        }) reject(args);
        reject(json(std::vector<std::string>(129, "-an")));
        reject(json(std::vector<std::string>(5, std::string(8192, 'x'))));
        std::string manyFilters = "null"; for (int i = 1; i < 65; ++i) manyFilters += ",null"; reject({"-vf", manyFilters});
        auto rejectPath = [&](const std::string& source, const std::string& target, const std::string& type) {
            bool failed = false; try { ffmpegpp::buildPluginFFmpegCommand(source, target, json::array(), "video", type); } catch (...) { failed = true; }
            require(failed, "unsafe host binding accepted"); ++rejected;
        };
        rejectPath("https://example.invalid/a.mp4", output, "video"); rejectPath("relative.mp4", output, "video");
        rejectPath(input, input, "video"); rejectPath(input, files.path("frames%03d.png"), "image");
        rejectPath(input, files.path("playlist.m3u8"), "video"); rejectPath(input, output, "unknown");
        bool badImage = false; try { build({"-frames:v", "2"}, "image", files.path("bad.png")); } catch (...) { badImage = true; } require(badImage, "multi-image output accepted");
        std::cout << "pure builder rejected " << rejected << " unsafe/malformed cases\n";

        require(ffmpegpp_init() == 0, "ABI init failed");
        struct Shutdown { ~Shutdown() { ffmpegpp_shutdown(); } } shutdown;
        const auto self = fs::canonical(fs::u8path(argv[0])).u8string();
        const auto toolA = files.path("feature-tool-a" + fs::u8path(self).extension().u8string());
        const auto toolB = files.path("feature-tool-b" + fs::u8path(self).extension().u8string());
        send("missing-feature-path", "set_paths", {{"ffmpeg",toolA}}); require(reply("missing-feature-path").value("success",false),"missing feature path setup failed");
        send("missing-features", "query_ffmpeg_features");
        const auto missingFeatures=reply("missing-features");
        require(missingFeatures.value("success",false) && missingFeatures["data"].is_object() && missingFeatures["data"].empty(),"failed feature query did not return an empty object: " + missingFeatures.dump());
        fs::copy_file(fs::u8path(self),fs::u8path(toolA));
        send("retried-features", "query_ffmpeg_features");
        const auto retriedFeatures=reply("retried-features");
        require(retriedFeatures.value("success",false) && retriedFeatures["data"]["encoders_video"]==json::array({"feature-tool-a_video"}),"failed feature query poisoned retry: " + retriedFeatures.dump());
        const auto queryLog=files.root / "feature-tool-a.queries";
        const auto queryBytes=fs::file_size(queryLog);
        send("cached-features", "query_ffmpeg_features");
        require(reply("cached-features")["data"]==retriedFeatures["data"] && fs::file_size(queryLog)==queryBytes,"successful feature cache reran subprocesses");
        fs::copy_file(fs::u8path(self),fs::u8path(toolB));
        send("changed-feature-path", "set_paths", {{"ffmpeg",toolB}}); require(reply("changed-feature-path").value("success",false),"changed feature path setup failed");
        send("changed-features", "query_ffmpeg_features");
        const auto changedFeatures=reply("changed-features");
        require(changedFeatures.value("success",false) && changedFeatures["data"]["encoders_video"]==json::array({"feature-tool-b_video"}),"feature cache survived executable path change: " + changedFeatures.dump());
        std::cout << "ABI feature failure retry, successful cache and executable path invalidation passed\n";
        const auto slowFeature = files.root / "feature-tool-a.slow";
        std::ofstream(slowFeature) << "delay feature queries";
        auto waitFeature = [&](const fs::path& log, uintmax_t previousBytes) {
            const auto deadline = Clock::now() + std::chrono::seconds(2);
            while (fs::file_size(log) == previousBytes && Clock::now() < deadline)
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            require(fs::file_size(log) > previousBytes,"slow feature query never started");
        };
        send("cancel-feature-path", "set_paths", {{"ffmpeg",toolA}}); require(reply("cancel-feature-path").value("success",false),"cancel feature path setup failed");
        send("cancel-feature-query", "query_ffmpeg_features");
        waitFeature(queryLog,queryBytes);
        const auto featureCancelStart=Clock::now();
        send("cancel-feature-control", "cancel", {{"task_ids",{"cancel-feature-query"}}});
        const auto cancelledFeatures=reply("cancel-feature-query");
        require(!cancelledFeatures.value("success",true) && cancelledFeatures.value("error","").find("取消")!=std::string::npos,"feature cancellation failed: " + cancelledFeatures.dump());
        require(Clock::now()-featureCancelStart<std::chrono::seconds(1),"feature cancellation stalled");
        const auto cancelledQueryBytes=fs::file_size(queryLog);
        require(cancelledQueryBytes==queryBytes+std::string("-encoders\n").size(),"cancelled feature query launched another subprocess");
        fs::remove(slowFeature);
        send("retry-cancelled-features", "query_ffmpeg_features");
        require(reply("retry-cancelled-features").value("success",false) && fs::file_size(queryLog)>cancelledQueryBytes,"cancelled features poisoned retry cache");

        std::ofstream(files.root / "feature-tool-b.slow") << "delay shutdown query";
        const auto shutdownLog=files.root / "feature-tool-b.queries";
        const auto shutdownQueryBytes=fs::file_size(shutdownLog);
        send("shutdown-feature-path", "set_paths", {{"ffmpeg",toolB}}); require(reply("shutdown-feature-path").value("success",false),"shutdown feature path setup failed");
        send("shutdown-feature-query", "query_ffmpeg_features");
        waitFeature(shutdownLog,shutdownQueryBytes);
        const auto featureShutdownStart=Clock::now();
        ffmpegpp_shutdown();
        require(Clock::now()-featureShutdownStart<std::chrono::seconds(1),"shutdown blocked on feature query");
        require(fs::file_size(shutdownLog)==shutdownQueryBytes+std::string("-encoders\n").size(),"shutdown feature query launched another subprocess");
        require(ffmpegpp_init()==0,"backend re-init failed after feature shutdown");
        std::cout << "ABI feature query cancellation, retry and shutdown passed\n";
        send("paths", "set_paths", {{"ffmpeg", self}, {"ffprobe", self}}); require(reply("paths")["success"] == true, "could not set fake executable");
        send("capabilities", "plugin_capabilities"); require(reply("capabilities")["data"]["ffmpeg"] == caps, "ABI FFmpeg capabilities differ");
        auto params = [&](const std::string& target, const json& args = json::array()) {
            return json{{"input", input}, {"output", files.path(target)}, {"arguments", args}, {"input_type", "video"}, {"output_type", "video"}};
        };
        send("malformed", "plugin_ffmpeg", params("invalid.mp4", {"-i", "/etc/passwd"})); require(!reply("malformed").value("success", true), "ABI accepted extra input");
        require(!fs::exists(fs::u8path(files.path("invalid.mp4"))), "invalid plan executed a process");
        const auto successOutput = files.path("successful output ; literal.mp4");
        std::ofstream(fs::u8path(successOutput)) << "old successful destination";
        send("success", "plugin_ffmpeg", params("successful output ; literal.mp4", {"-vf", "hflip", "-c:v", "libx264"}));
        const auto success = reply("success");
        require(success.value("success", false) && success["data"]["output_size"] == 17, "ABI normal FFmpeg task failed: " + success.dump());
        require(success["data"]["command"][0] == self, "plugin selected executable");
        std::ifstream replacedSuccess(fs::u8path(successOutput));
        std::string successContent;
        std::getline(replacedSuccess, successContent);
        require(successContent == "controlled output", "successful output was not atomically published");
        require(!fs::exists(files.root / "ffprobe-called.marker"), "plugin action launched the uncancellable ffprobe");

        send("default-reverse", "plugin_ffmpeg",
             params("default-reverse-output.mp4", {"-vf", "reverse,setpts=PTS-STARTPTS",
                                                   "-af", "areverse,asetpts=PTS-STARTPTS"}));
        require(reply("default-reverse").value("success", false),
                "canonical default reverse timestamp chain failed end-to-end");

        const auto silentInput = files.path("silent-reverse.mp4");
        const auto silentOutput = files.path("silent-reverse-output.mp4");
        std::ofstream(fs::u8path(silentInput)) << "video without audio";
        std::ofstream(fs::u8path(silentOutput)) << "old silent destination";
        send("silent-reverse", "plugin_ffmpeg",
             {{"input", silentInput}, {"output", silentOutput},
              {"arguments", json::array({"-vf", "reverse"})},
              {"input_type", "video"}, {"output_type", "video"}});
        require(reply("silent-reverse").value("success", false),
                "video-only reverse incorrectly required audio metadata");

        const auto unreadableInput = files.path("unreadable-reverse.mp4");
        const auto unreadableOutput = files.path("unreadable-reverse-output.mp4");
        std::ofstream(fs::u8path(unreadableInput)) << "unreadable media";
        std::ofstream(fs::u8path(unreadableOutput)) << "preserve after failed probe";
        send("unreadable-reverse", "plugin_ffmpeg",
             {{"input", unreadableInput}, {"output", unreadableOutput},
              {"arguments", json::array({"-vf", "reverse"})},
              {"input_type", "video"}, {"output_type", "video"}});
        require(!reply("unreadable-reverse").value("success", true),
                "reverse was admitted without verified probe metadata");
        std::ifstream unreadablePreserved(fs::u8path(unreadableOutput));
        std::string unreadableContent;
        std::getline(unreadablePreserved, unreadableContent);
        require(unreadableContent == "preserve after failed probe",
                "failed reverse preflight damaged the existing output");

        const auto oversizedInput = files.path("oversized-reverse.mp4");
        const auto oversizedOutput = files.path("oversized-reverse-output.mp4");
        std::ofstream(fs::u8path(oversizedInput)) << "oversized input";
        std::ofstream(fs::u8path(oversizedOutput)) << "keep existing destination";
        fs::remove(files.root / "ffprobe-called.marker");
        fs::remove(files.root / "ffmpeg-called.marker");
        send("oversized-reverse", "plugin_ffmpeg",
             {{"input", oversizedInput}, {"output", oversizedOutput},
              {"arguments", json::array({"-vf", "reverse"})},
              {"input_type", "video"}, {"output_type", "video"}});
        const auto overBudget = reply("oversized-reverse");
        require(!overBudget.value("success", true) &&
                    overBudget.value("error", "").find("budget") != std::string::npos,
                "oversized probed video reverse passed admission: " + overBudget.dump());
        std::ifstream preserved(fs::u8path(oversizedOutput));
        std::string preservedContent;
        std::getline(preserved, preservedContent);
        require(preservedContent == "keep existing destination",
                "rejected reverse removed or replaced the existing destination");
        require(fs::exists(files.root / "ffprobe-called.marker"),
                "oversized reverse did not reach the metadata probe");
        require(!fs::exists(files.root / "ffmpeg-called.marker"),
                "over-budget reverse launched FFmpeg");
        fs::remove(files.root / "ffprobe-called.marker");

        const auto failureOutput = files.path("failure.mp4");
        std::ofstream(fs::u8path(failureOutput)) << "preserve after encode failure";
        send("failure", "plugin_ffmpeg", params("failure.mp4", {"-crf", "61"})); const auto failure = reply("failure");
        require(!failure.value("success", true) && failure.value("error", "").find("controlled FFmpeg failure") != std::string::npos, "ABI process diagnostics lost");
        std::ifstream failedOutput(fs::u8path(failureOutput));
        std::string failedContent;
        std::getline(failedOutput, failedContent);
        require(failedContent == "preserve after encode failure", "failed encode damaged the existing destination");

        const auto emptyOutput = files.path("empty.mp4");
        std::ofstream(fs::u8path(emptyOutput)) << "preserve after empty encode";
        send("empty-output", "plugin_ffmpeg", params("empty.mp4", {"-crf", "60"}));
        require(!reply("empty-output").value("success", true), "empty output was accepted");
        std::ifstream emptyPreserved(fs::u8path(emptyOutput));
        std::string emptyContent;
        std::getline(emptyPreserved, emptyContent);
        require(emptyContent == "preserve after empty encode", "empty encode damaged the existing destination");

        const auto cancelledOutput = files.path("cancelled.mp4");
        std::ofstream(fs::u8path(cancelledOutput)) << "preserve after cancellation";
        send("active", "plugin_ffmpeg", params("cancelled.mp4", {"-t", "99"})); active("active");
        send("queued", "plugin_ffmpeg", params("queued.mp4"));
        send("pause", "pause", {{"task_ids", {"active"}}}); require(reply("pause").value("success", false), "pause failed");
        std::this_thread::sleep_for(std::chrono::milliseconds(80));
        send("cancel", "cancel", {{"task_ids", {"active", "queued"}}}); reply("cancel");
        const auto cancelStart = Clock::now();
        require(!reply("active").value("success", true) && !reply("queued").value("success", true), "running/queued cancellation failed");
        require(Clock::now() - cancelStart < std::chrono::seconds(2), "paused task cancellation stalled");
        std::ifstream cancelledPreserved(fs::u8path(cancelledOutput));
        std::string cancelledContent;
        std::getline(cancelledPreserved, cancelledContent);
        require(cancelledContent == "preserve after cancellation", "cancelled encode damaged the existing destination");
        require(!fs::exists(fs::u8path(files.path("queued.mp4"))), "cancelled queued task executed");
        send("after-cancel", "plugin_ffmpeg", params("after-cancel.mp4")); require(reply("after-cancel").value("success", false), "pause/cancel state poisoned an unrelated task");

        send("all-active", "plugin_ffmpeg", params("all-cancelled.mp4", {"-t", "99"})); active("all-active");
        send("all-queued", "plugin_ffmpeg", params("all-queued.mp4"));
        send("cancel-all", "cancel"); reply("cancel-all");
        require(!reply("all-active").value("success", true) && !reply("all-queued").value("success", true), "global cancellation did not cover queue");
        require(!fs::exists(fs::u8path(files.path("all-queued.mp4"))), "global-cancelled queued task executed");
        send("after-all", "plugin_ffmpeg", params("after-all.mp4")); require(reply("after-all").value("success", false), "global cancellation poisoned new task");

        send("same", "plugin_ffmpeg", {{"input", input}, {"output", input}, {"arguments", json::array()}, {"input_type", "video"}, {"output_type", "video"}});
        require(!reply("same").value("success", true), "ABI allowed overwriting input");
#ifndef _WIN32
        fs::create_symlink(fs::u8path(input), fs::u8path(files.path("symlink.mp4")));
        send("symlink", "plugin_ffmpeg", params("symlink.mp4")); require(!reply("symlink").value("success", true), "ABI followed output symlink");
        fs::create_hard_link(fs::u8path(input), fs::u8path(files.path("hardlink.mp4")));
        send("hardlink", "plugin_ffmpeg", params("hardlink.mp4")); require(!reply("hardlink").value("success", true), "ABI followed same-file hardlink");
#endif
        require(!fs::exists(files.root / "ffprobe-called.marker"), "plugin action launched ffprobe during cancellation");
        std::cout << "ABI queue/progress/pause/cancel/global-cancel/path validation passed without ffprobe\n";

        const auto slowInput = files.path("slow-probe.mp4");
        std::ofstream(fs::u8path(slowInput)) << "input";
        auto waitProbe = [&] {
            const auto deadline = Clock::now() + std::chrono::seconds(2);
            while (!fs::exists(files.root / "ffprobe-called.marker") && Clock::now() < deadline)
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            require(fs::exists(files.root / "ffprobe-called.marker"), "slow preflight probe never started");
        };
        fs::remove(files.root / "ffmpeg-called.marker");
        for (const auto& action : {"transcode", "subtitle", "remove_metadata", "probe"}) {
            fs::remove(files.root / "ffprobe-called.marker");
            const auto id = std::string("preflight-") + action;
            send(id, action, {{"input",slowInput},{"filepath",slowInput},{"output",files.path(id + ".mp4")}});
            waitProbe();
            const auto start = Clock::now();
            send(id + "-cancel", "cancel", {{"task_ids", {id}}});
            const auto cancelled = reply(id);
            require(!cancelled.value("success",true) && cancelled.value("error","").find("取消") != std::string::npos,
                    "preflight cancellation failed: " + cancelled.dump());
            require(Clock::now() - start < std::chrono::seconds(1), "preflight cancellation stalled");
            require(!fs::exists(files.root / "ffmpeg-called.marker"), "cancelled preflight launched FFmpeg");
        }
        fs::remove(files.root / "ffprobe-called.marker");
        send("preflight-shutdown", "transcode", {{"input",slowInput},{"output",files.path("shutdown.mp4")}});
        waitProbe();
        const auto shutdownStart = Clock::now();
        ffmpegpp_shutdown();
        require(Clock::now() - shutdownStart < std::chrono::seconds(1), "shutdown blocked on preflight probe");
        require(!fs::exists(files.root / "ffmpeg-called.marker"), "shutdown preflight launched FFmpeg");
        require(ffmpegpp_init() == 0, "backend re-init failed after preflight shutdown");
        std::cout << "ABI probe/transcode/subtitle/metadata preflight cancellation and shutdown passed\n";
        return 0;
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
