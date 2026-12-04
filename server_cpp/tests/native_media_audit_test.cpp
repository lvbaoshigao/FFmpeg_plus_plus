#include "probe.h"
#include "transcoder.h"
#include "subtitle.h"
#include "installer.h"
#include "subprocess.h"
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace ffmpegpp;
namespace fs = std::filesystem;
namespace {
int failures = 0;
void check(bool ok, const char* message) {
    if (!ok) { ++failures; std::cerr << message << '\n'; }
}
void require(bool ok, const std::string& message) {
    if (!ok) throw std::runtime_error(message);
}
std::string option(const std::vector<std::string>& args, const std::string& name) {
    for (size_t i = 0; i + 1 < args.size(); ++i)
        if (args[i] == name) return args[i + 1];
    return "";
}
int fakeProbe(const std::string& fixture) {
    json stream = {{"codec_type", "video"}, {"codec_name", "h264"},
        {"width", 64}, {"height", 64}, {"pix_fmt", "yuv420p"},
        {"r_frame_rate", "60/1"}, {"avg_frame_rate", "24000/1001"},
        {"nb_frames", "48"}, {"color_transfer", "bt709"}, {"color_space", "bt2020nc"}};
    json format = {{"format_name", "matroska"}, {"duration", "2"},
        {"size", "120"}, {"bit_rate", "480"}};
    if (fixture == "invalid-average") stream["avg_frame_rate"] = "nan";
    if (fixture == "invalid-numbers") {
        stream["avg_frame_rate"] = "nan"; stream["r_frame_rate"] = "inf";
        format["duration"] = "nan"; format["size"] = "-1"; format["bit_rate"] = "-1";
    }
    if (fixture == "pq") stream["color_transfer"] = "smpte2084";
    if (fixture == "hlg") stream["color_transfer"] = "arib-std-b67";
    std::cout << json({{"format", format}, {"streams", json::array({stream})}}).dump();
    return 0;
}
void commandRegressions() {
    for (const auto& transform : std::vector<json>{
        {{"resolution", {32, 32}}}, {{"framerate", 6}}, {{"pix_fmt", "yuv444p"}}}) {
        json options = transform; options["video_codec"] = "copy"; options["audio_codec"] = "copy";
        const auto args = buildEncodingParams(options, "yuv420p");
        check(option(args, "-c:v") != "copy", "video format change silently used stream copy");
    }
    for (const auto& transform : std::vector<json>{
        {{"sample_rate", 24000}}, {{"audio_channels", 1}}}) {
        json options = transform; options["video_codec"] = "none"; options["audio_codec"] = "copy";
        const auto args = buildEncodingParams(options);
        check(option(args, "-c:a") != "copy", "audio format change silently used stream copy");
    }
    for (const auto& font : {std::string("Arial:Bold"), std::string("Arial\0ignored", 13)}) {
        bool rejected = false;
        try { buildSubtitleFilter("input.mp4", {{"subtitle_file", "captions.srt"}, {"style", {{"font_name", font}}}}); }
        catch (const std::exception&) { rejected = true; }
        check(rejected, "subtitle font name accepted an option separator or NUL");
    }
    const auto copy = buildEncodingParams({{"video_codec", "copy"}, {"audio_codec", "copy"}});
    check(option(copy, "-c:v") == "copy" && option(copy, "-c:a") == "copy",
        "plain stream copy unexpectedly reencoded");
    const auto opaque = buildSubtitleFilter("input.mp4", {{"subtitle_file", "captions.srt"},
        {"style", {{"font_color", "#FF112233"}}}});
    const auto transparent = buildSubtitleFilter("input.mp4", {{"subtitle_file", "captions.srt"},
        {"style", {{"font_color", "#00112233"}}}});
    check(opaque.find("PrimaryColour=&H00332211&") != std::string::npos,
        "opaque ARGB subtitle color became transparent in ASS");
    check(transparent.find("PrimaryColour=&HFF332211&") != std::string::npos,
        "transparent ARGB subtitle color became opaque in ASS");
}
void probeRegressions(const std::string& self) {
    setFFmpegPaths("", self);
    auto result = probeVideo("average");
    require(result.success, "cannot execute probe fixture: " + result.error);
    check(std::abs(result.info.at("fps").get<double>() - 23.98) < 0.001,
        "probe reported nominal frame rate instead of average frame rate");
    check(!result.info.at("is_hdr").get<bool>(), "BT.2020 SDR was incorrectly marked HDR");
    result = probeVideo("invalid-average");
    require(result.success, "cannot execute invalid-average fixture");
    check(result.info.at("fps").is_number() && result.info.at("fps") == 60.0,
        "invalid average frame rate did not fall back to nominal rate");
    result = probeVideo("invalid-numbers");
    require(result.success, "cannot execute invalid-number fixture");
    check(result.info.at("fps").is_number() && result.info.at("fps") == 0.0 &&
        result.info.at("duration").is_number() && result.info.at("duration") == 0.0 &&
        result.info.at("size") == 0 && result.info.at("bit_rate") == 0,
        "probe exposed nonfinite or negative media measurements");
    for (const auto* hdr : {"pq", "hlg"}) {
        result = probeVideo(hdr);
        check(result.success && result.info.at("is_hdr").get<bool>(), "HDR transfer function was not recognized");
    }
}
struct TemporaryDirectory {
    fs::path path = fs::temp_directory_path() / ("ffmpegpp-native-media-" +
        std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    TemporaryDirectory() { fs::create_directories(path); }
    ~TemporaryDirectory() { std::error_code ec; fs::remove_all(path, ec); }
};
void realMediaRegressions(const std::string& ffmpeg, const std::string& ffprobe) {
    setFFmpegPaths(ffmpeg, ffprobe);
    TemporaryDirectory directory;
    const auto input = (directory.path / "input.mkv").u8string();
    auto process = Subprocess::run({ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i",
        "testsrc2=size=64x64:rate=12:duration=1", "-f", "lavfi", "-i",
        "sine=sample_rate=48000:duration=1", "-c:v", "libx264", "-threads:v", "1",
        "-c:a", "aac", "-ac", "2", "-shortest", "-y", input}, 15);
    require(process.exit_code == 0, "cannot create media fixture: " + process.stderr_output);
    const auto inputProbe = probeVideo(input);
    require(inputProbe.success, "cannot probe media fixture");
    const std::vector<json> transforms{
        {{"resolution", {32, 32}}}, {{"framerate", 6}}, {{"pix_fmt", "yuv444p"}},
        {{"video_codec", "none"}, {"sample_rate", 24000}, {"audio_channels", 1}}};
    for (size_t i = 0; i < transforms.size(); ++i) {
        auto options = transforms[i];
        if (!options.contains("video_codec")) options["video_codec"] = "copy";
        options["audio_codec"] = "copy"; options["preset"] = "ultrafast";
        const auto output = (directory.path / ("output-" + std::to_string(i) + (i == 3 ? ".m4a" : ".mkv"))).u8string();
        auto command = buildTranscodeCommand(input, output, options, "yuv420p", {}, &inputProbe);
        command.insert(command.end() - 1, {"-threads", "1"});
        process = Subprocess::run(command, 15);
        require(process.exit_code == 0, "format change failed: " + process.stderr_output);
        const auto actual = probeVideo(output);
        require(actual.success, "cannot probe transformed output");
        if (i == 0) check(actual.info["width"] == 32 && actual.info["height"] == 32, "real stream-copy resize was ignored");
        if (i == 1) check(actual.info["fps"] == 6.0, "real stream-copy frame rate change was ignored");
        if (i == 2) check(actual.info["pix_fmt"] == "yuv444p", "real stream-copy pixel format change was ignored");
        if (i == 3) check(actual.info["audio_channels"] == 1 && actual.info["audio_sample_rate"] == "24000",
            "real stream-copy audio format changes were ignored");
    }
    const auto subtitle = (directory.path / "captions.srt").u8string();
    { std::ofstream file(fs::u8path(subtitle)); file << "1\n00:00:00,000 --> 00:00:01,000\nMMMM\n"; }
    const auto render = [&](const char* color) {
        const auto filter = buildSubtitleFilter(input, {{"subtitle_file", subtitle},
            {"style", {{"font_color", color}, {"font_size", 24}, {"outline_width", 0}}}});
        const auto frame = Subprocess::run({ffmpeg, "-v", "error", "-f", "lavfi", "-i",
            "color=black:size=64x64:rate=1:duration=1", "-vf", filter, "-frames:v", "1",
            "-threads", "1", "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"}, 15);
        require(frame.exit_code == 0 && !frame.stdout_output.empty(), "cannot render subtitle: " + frame.stderr_output);
        return frame.stdout_output;
    };
    check(render("#112233") == render("#FF112233"),
        "real opaque subtitle ARGB rendering differed from RGB");
    std::cout << "real resize, frame rate, pixel format, audio format and subtitle alpha passed\n";
}
} // namespace
int main(int argc, char** argv) {
    if (argc > 1 && std::string(argv[1]) == "-v") return fakeProbe(argv[argc - 1]);
    try {
        commandRegressions();
        probeRegressions(fs::absolute(fs::u8path(argv[0])).u8string());
        if (argc == 3) realMediaRegressions(argv[1], argv[2]);
        if (failures) return 1;
        std::cout << "native media audit regressions passed\n";
        return 0;
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
