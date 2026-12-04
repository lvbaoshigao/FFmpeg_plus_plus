#include "message_queues.h"
#include "json_io.h"
#include "fppx_import_budget.h"
#include "audit.h"
#include "transcoder.h"
#include "subtitle.h"
#include "subprocess.h"
#include <cstdint>
#include <limits>
#include <stdexcept>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>

using namespace ffmpegpp;

static void require(bool ok, const char* message) {
    if (!ok) { std::cerr << message << '\n'; std::exit(1); }
}

static bool hasSourceConflict(const std::vector<std::string>& warnings) {
    for (const auto& warning : warnings)
        if (warning.find("ERROR:") == 0) return true;
    return false;
}

template <typename F>
static void requireRejected(F check, const char* message) {
    try { check(); } catch (const std::exception&) { return; }
    require(false, message);
}

static void mediaOptionRegressions() {
    const json subtitle = {{"subtitle_file", "test.srt"}};
    const auto copied = buildSubtitleCommand("input.mp4", "output.mp4", subtitle,
        {{"video_codec", "copy"}}, "yuv420p");
    bool encoded = false;
    for (size_t i = 0; i + 1 < copied.size(); ++i)
        if (copied[i] == "-c:v") encoded = copied[i + 1] != "copy";
    require(encoded, "subtitle burn-in attempted video stream copy");
    requireRejected([&] { buildSubtitleCommand("input.mp4", "output.mp4", subtitle,
        {{"video_codec", "none"}}, "yuv420p"); }, "subtitle burn-in accepted audio-only encoding");

    require(buildSubtitleFilter("input.mp4", {{"subtitle_file", "clip'name.srt"}}) ==
        R"(subtitles=clip\\\'name.srt)", "subtitle apostrophe was not escaped through both parsers");
    require(buildSubtitleFilter("input.mp4", {{"subtitle_file", "C:/clip.srt"}}) ==
        R"(subtitles=C\\:/clip.srt)", "subtitle drive colon was not escaped through both parsers");

    const std::vector<json> invalidIntegers = {
        4294967296ULL, 4294967316ULL, -4294967296LL,
        std::numeric_limits<uint64_t>::max(), 1e100, -1e100, 1.5, true, "1",
        std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
        std::numeric_limits<double>::quiet_NaN()};
    for (const auto& invalid : invalidIntegers) {
        requireRejected([&] { buildSubtitleFilter("input.mp4",
            {{"source", "embedded"}, {"subtitle_index", invalid}}); },
            "subtitle index accepted a non-int or overflowing number");
        for (const auto* field : {"font_size", "outline_width"})
            requireRejected([&] { buildSubtitleFilter("input.mp4",
                {{"subtitle_file", "test.srt"}, {"style", {{field, invalid}}}}); },
                "subtitle style accepted a non-int or overflowing number");
        for (const auto* field : {"crf", "video_bitrate", "audio_bitrate", "sample_rate", "audio_channels"})
            requireRejected([&] { buildEncodingParams({{field, invalid}}); },
                "encoding option accepted a non-int or overflowing number");
        requireRejected([&] { buildEncodingParams({{"resolution", {invalid, 240}}}); },
            "resolution accepted a non-int or overflowing width");
        requireRejected([&] { buildEncodingParams({{"resolution", {320, invalid}}}); },
            "resolution accepted a non-int or overflowing height");
    }
    require(!buildEncodingParams({{"resolution", {320, 240}}, {"crf", 23},
        {"video_bitrate", 1000}, {"audio_bitrate", 128}, {"sample_rate", 48000},
        {"audio_channels", 2}}).empty(), "valid integer encoding options were rejected");
    require(buildSubtitleFilter("input.mp4", {{"source", "embedded"}, {"subtitle_index", 0}}).find(":si=0")
        != std::string::npos, "valid subtitle index was rejected");
    for (const auto* field : {"crf", "video_bitrate", "audio_bitrate", "sample_rate", "audio_channels"})
        require(buildEncodingParams({{field, 23.0}}) == buildEncodingParams({{field, 23}}),
            "integral double encoding option lost integer compatibility");
    require(buildEncodingParams({{"resolution", {320.0, 240.0}}}) ==
        buildEncodingParams({{"resolution", {320, 240}}}),
        "integral double resolution lost integer compatibility");
    require(buildSubtitleFilter("input.mp4", {{"source", "embedded"}, {"subtitle_index", 0.0}}) ==
        buildSubtitleFilter("input.mp4", {{"source", "embedded"}, {"subtitle_index", 0}}),
        "integral double subtitle index lost integer compatibility");
    require(buildSubtitleFilter("input.mp4", {{"subtitle_file", "test.srt"},
        {"style", {{"font_size", 24.0}, {"outline_width", 2.0}}}}) ==
        buildSubtitleFilter("input.mp4", {{"subtitle_file", "test.srt"},
        {"style", {{"font_size", 24}, {"outline_width", 2}}}}),
        "integral double subtitle style lost integer compatibility");
}

static void realSubtitleRegressions(const std::string& ffmpeg, const std::filesystem::path& directory) {
    const auto subtitle = directory / "quote'name.srt";
    { std::ofstream output(subtitle); output << "1\n00:00:00,000 --> 00:00:00,900\nhello\n"; }
    const auto input = directory / "subtitle-input.mkv";
    auto result = Subprocess::run({ffmpeg, "-v", "error", "-f", "lavfi", "-i",
        "color=size=16x16:rate=1:duration=1", "-threads", "1", "-c:v", "ffv1", "-y", input.u8string()}, 10);
    require(result.exit_code == 0, "cannot create real subtitle input fixture");
    const auto filter = buildSubtitleFilter(input.u8string(), {{"subtitle_file", subtitle.u8string()}});
    result = Subprocess::run({ffmpeg, "-v", "error", "-i", input.u8string(), "-vf", filter,
        "-threads", "1", "-f", "null", "-"}, 10);
    if (result.exit_code != 0) std::cerr << result.stderr_output << '\n';
    require(result.exit_code == 0, "real ffmpeg could not open apostrophe-containing subtitle filename");
    auto command = buildSubtitleCommand(input.u8string(), (directory / "subtitle-output.mkv").u8string(),
        {{"subtitle_file", subtitle.u8string()}}, {{"video_codec", "copy"}}, "yuv420p");
    command[0] = ffmpeg;
    command.insert(command.end() - 1, {"-threads", "1"});
    result = Subprocess::run(command, 10);
    if (result.exit_code != 0) std::cerr << result.stderr_output << '\n';
    require(result.exit_code == 0, "real subtitle command failed with copy video options");
}

int main(int argc, char** argv) {
    mediaOptionRegressions();
    resetMessageQueues();
    for (size_t i = 0; i < kMaxInputQueueSize; ++i)
        require(pushInput(std::to_string(i)), "input rejected before count limit");
    require(!pushInput("overflow"), "full input silently accepted more work");
    bool shutdown = true;
    for (size_t i = 0; i < kMaxInputQueueSize; ++i) {
        require(popInput(shutdown) == std::to_string(i), "accepted input was dropped or reordered");
        require(!shutdown, "successful input pop left a stale shutdown flag");
    }
    {
        const std::string chunk(1024 * 1024, 'x');
        for (size_t bytes = 0; bytes < kMaxInputQueueBytes; bytes += chunk.size())
            require(pushInput(chunk), "input rejected before byte limit");
        require(!pushInput("x"), "input byte cap was exceeded");
        require(popInput(shutdown) == chunk, "input byte saturation lost oldest request");
        require(pushInput(chunk), "input bytes were not released after pop");
    }
    resetMessageQueues();
    require(!pushInput(std::string(kMaxInputQueueBytes + 1, 'x')), "oversized input accepted");
    require(pushInput("queued"), "input remained full after reset");
    wakeInput();
    require(popInput(shutdown).empty() && shutdown, "shutdown wake did not take priority over queued work");
    require(popInput(shutdown) == "queued" && !shutdown, "shutdown wake discarded queued work");
    resetMessageQueues();
    wakeInput();
    require(popInput(shutdown).empty() && shutdown, "empty input wake was lost");

    for (size_t i = 0; i < kMaxOutputQueueSize + 1; ++i)
        require(pushOutput(std::to_string(i)), "small output rejected");
    require(json::parse(popOutput()).value("type", "") == "transport_error",
            "output count saturation did not report lost responses");
    for (size_t i = 1; i <= kMaxOutputQueueSize; ++i)
        require(popOutput() == std::to_string(i), "output count saturation lost newest response");
    require(popOutput().empty(), "output count cap was exceeded");
    {
        std::string chunk(kMaxOutputMessageBytes, 'a');
        const size_t retained = kMaxOutputQueueBytes / chunk.size();
        for (size_t i = 0; i < retained + 1; ++i) {
            chunk[0] = static_cast<char>('a' + i);
            require(pushOutput(chunk), "exact output message limit rejected");
        }
        require(json::parse(popOutput()).value("type", "") == "transport_error",
                "output byte saturation did not report lost responses");
        for (size_t i = 1; i <= retained; ++i) {
            const auto output = popOutput();
            require(output.size() == chunk.size() && output[0] == static_cast<char>('a' + i),
                    "output byte limit retained wrong messages");
        }
        require(popOutput().empty(), "output byte cap was exceeded");
    }
    markOutputLost();
    require(json::parse(popOutput()).value("type", "") == "transport_error",
            "consumed output loss did not produce a transport event");
    require(popOutput().empty(), "transport event repeated without additional loss");
    markOutputLost();
    resetMessageQueues();
    require(popOutput().empty(), "new session retained a stale output-loss event");
    require(!pushOutput(std::string(kMaxOutputMessageBytes + 1, 'x')), "oversized output accepted");
    JsonWriter::reply("large-result", true, std::string(kMaxOutputMessageBytes, 'x'));
    auto reply = json::parse(popOutput());
    require(reply.value("id", "") == "large-result" && !reply.value("success", true),
            "oversized result lost correlated error response");
    JsonWriter::reply("after-large", true, {{"ok", true}});
    reply = json::parse(popOutput());
    require(reply.value("id", "") == "after-large" && reply.value("success", false),
            "writer did not recover after oversized result");
    // Both APIs replace invalid UTF-8 exactly as the former dump() path did.
    JsonWriter::reply("utf8", false, {{"nested", std::string("\xff", 1)}}, "fixture");
    reply = json::parse(popOutput());
    require(reply["data"]["nested"] == "\xef\xbf\xbd" && reply["error"] == "fixture",
            "bounded reply changed UTF-8 replacement or error semantics");
    JsonWriter::send({{"id", "send-large"}, {"data", std::string(kMaxOutputMessageBytes, 'x')}});
    reply = json::parse(popOutput());
    require(reply.value("id", "") == "send-large" && !reply.value("success", true),
            "bounded send lost correlated size error");
    const auto overhead = json({{"id", "boundary"}, {"success", true}, {"data", ""}}).dump().size() + 1;
    JsonWriter::reply("boundary", true, std::string(kMaxOutputMessageBytes - overhead, 'x'));
    const auto boundary = popOutput();
    require(boundary.size() == kMaxOutputMessageBytes && json::parse(boundary).value("success", false),
            "writer rejected an exact-boundary response");
    require(popOutput().empty(), "writer queued a partial or duplicate response");
    {
        fppx_detail::ImportScope cancelled([] { return true; });
        JsonWriter::reply("cancelled-import", false, {{"errors", {"cancelled"}}});
        reply = json::parse(popOutput());
        require(reply.value("id", "") == "cancelled-import" && !reply.value("success", true) &&
                reply.value("error", "").find("取消") != std::string::npos,
                "cancelled reply recursively used its cancelled budget");
    }
    {
        fppx_detail::ImportScope full;
        fppx_detail::reserveImportBytes(fppx_detail::kImportRequestBudgetBytes);
        JsonWriter::reply("exhausted-import", true, {{"ok", true}});
        reply = json::parse(popOutput());
        require(reply.value("id", "") == "exhausted-import" && !reply.value("success", true) &&
                reply.value("error", "").find("预算") != std::string::npos,
                "exhausted reply lost a bounded resource error");
    }
    require(fppx_detail::importBudgetBytesInUse() == 0, "reply budget lease was retained");
    resetMessageQueues();

    const auto directory = std::filesystem::temp_directory_path() /
        ("ffmpegpp-audit-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    require(std::filesystem::create_directory(directory), "cannot create audit test directory");
    struct Cleanup {
        std::filesystem::path path;
        ~Cleanup() { std::error_code ec; std::filesystem::remove_all(path, ec); }
    } cleanup{directory};
    // Pass an ffmpeg path to additionally exercise the real filter parser and encoder.
    if (argc > 1) realSubtitleRegressions(argv[1], directory);
    const auto input = directory / std::filesystem::u8path("源-input.mp4");
    const auto symlink = directory / "symlink.mp4";
    const auto hardlink = directory / "hardlink.mp4";
    { std::ofstream output(input); output << "fixture"; }
    std::filesystem::create_symlink(input, symlink);
    std::filesystem::create_hard_link(input, hardlink);
    require(hasSourceConflict(auditCommand({"ffmpeg", "-i", input.u8string(), symlink.u8string()})),
            "audit missed output symlink to input");
    require(hasSourceConflict(auditCommand({"ffmpeg", "-i", input.u8string(), hardlink.u8string()})),
            "audit missed output hardlink to input");
    require(!hasSourceConflict(auditCommand({"ffmpeg", "-i", input.u8string(), (directory / "different.mp4").u8string()})),
            "audit reported a distinct output as the source");
    std::cout << "Queue byte/count limits, rejection recovery, oversized replies, and source identity audit passed\n";
}
