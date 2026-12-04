#include "plugin_ffmpeg.h"
#include "probe.h"
#include "json_io.h"

#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <string>

using ffmpegpp::json;
namespace {
ffmpegpp::ProbeResult probeFixture;
int passed = 0, failed = 0;
void check(bool ok, const std::string& message) {
    if (ok) ++passed;
    else { ++failed; std::cerr << "FAIL: " << message << '\n'; }
}
void videoFixture(const std::string& format, int width, int height, int frames) {
    probeFixture = {true, {{"format", {{"duration", "1"}}}, {"streams", json::array({{
        {"codec_type", "video"}, {"pix_fmt", format}, {"width", width}, {"height", height},
        {"nb_frames", frames}, {"avg_frame_rate", std::to_string(frames) + "/1"}
    }})}}, {}};
}
ffmpegpp::PluginFFmpegBufferUsage videoUsage() {
    ffmpegpp::PluginFFmpegBufferUsage usage; usage.video_reverse = true; return usage;
}
bool reserve(const ffmpegpp::PluginFFmpegBufferUsage& usage) {
    ffmpegpp::PluginFFmpegBufferReservation reservation;
    return reservation.acquire("fixture", usage, {});
}
bool rejectsBudget(const ffmpegpp::PluginFFmpegBufferUsage& usage) {
    try { (void)reserve(usage); return false; }
    catch (const std::exception& e) { return std::string(e.what()).find("256 MiB") != std::string::npos; }
}
void audioFixture(double duration) {
    probeFixture = {true, {{"format", {{"duration", duration}}}, {"streams", json::array({{
        {"codec_type", "audio"}, {"sample_rate", "48000"}, {"channels", 2}
    }})}}, {}};
}
ffmpegpp::PluginFFmpegBufferUsage audioUsage(const std::string& graph) {
    return ffmpegpp::pluginFFmpegBufferUsage({"ffmpeg", "-i", "fixture", "-filter_complex", graph, "image.png"});
}
void testVisualizers() {
    const auto stem = std::filesystem::temp_directory_path();
    for (const auto& filter : {"showwavespic=s=1280x720:colors=0x4cc9f0:draw=full",
                               "showspectrumpic=s=1280x720:legend=disabled:scale=log"}) {
        const std::string graph = std::string("[0:a:0]") + filter + ",format=rgb24[image]";
        const auto usage = audioUsage(graph);
        check(usage.audio_visualization && usage.audio_visualization_count == 1 &&
              !usage.unbounded_transform_chain, "built-in single-image graph keeps bounded admission");
        const auto plan = ffmpegpp::buildPluginFFmpegPlan((stem / "input.wav").u8string(),
            (stem / "image.png").u8string(), {"-filter_complex", graph, "-map", "[image]"}, "audio", "image");
        check(plan.buffers_audio && !plan.buffers_video, "visualizer plan advertises whole-audio buffering");
        audioFixture(3600);
        check(rejectsBudget(usage), "hour-long audio visualization exceeds admission");
        audioFixture(1);
        check(reserve(usage), "short built-in audio visualization remains supported");
    }
    for (const auto& prefix : {"volume=0.5", "atrim=end=2,asetpts=PTS-STARTPTS",
                               "aformat=sample_fmts=fltp", "highpass=f=20,alimiter"}) {
        const auto usage = audioUsage(std::string("[0:a]") + prefix + ",showwavespic=s=640x120[v]");
        check(usage.audio_visualization && !usage.unbounded_transform_chain,
              std::string("non-expanding visualization chain stays supported: ") + prefix);
    }
    for (const auto& prefix : {"aresample=192000", "atempo=0.5", "loudnorm",
                               "aformat=sample_rates=192000:channel_layouts=7.1", "apad"}) {
        const auto usage = audioUsage(std::string("[0:a]") + prefix + ",showspectrumpic=s=640x480[v]");
        check(usage.audio_visualization && usage.unbounded_transform_chain,
              std::string("expanding visualization cannot borrow source-only estimate: ") + prefix);
    }
    const auto fanout = audioUsage("[0:a]asplit=2[a][b];[a]showwavespic=s=640x120[x];[b]showspectrumpic=s=640x480[y]");
    check(fanout.audio_visualization_count == 2 && !fanout.unbounded_transform_chain,
          "fan-out counts actual visualizers and keeps bounded graph support");
    const auto one = audioUsage("[0:a]showwavespic=s=640x120[v]");
    audioFixture(200);
    check(reserve(one) && rejectsBudget(fanout), "multiple visualizer caches are charged separately");
    {
        ffmpegpp::PluginFFmpegBufferReservation first, waiting;
        check(first.acquire("fixture", one, {}), "first visualization holds shared quota");
        unsigned checks = 0;
        check(!waiting.acquire("fixture", one, [&] { return ++checks > 1; }),
              "waiting visualization observes cancellation without taking quota");
    }
    check(reserve(one), "cancelled wait and completed visualization release shared quota");
    check(!audioUsage("[0:a]anull[showwavespic]").audio_visualization,
          "a label that resembles a visualizer is not charged as a filter");
}
}

// Exercise the production admission code with deterministic raw ffprobe JSON.
// Never spawn FFmpeg or allocate the decoded frames described by the fixtures.
namespace ffmpegpp {
ProbeResult probeFile(const std::string&, const std::function<bool()>&) { return probeFixture; }
std::string getFFmpegPath() { return "ffmpeg"; }
bool runFFmpegProcess(const std::string&, const std::vector<std::string>&, const CancelCheck&,
                      const std::string&, bool, int, std::uint64_t, bool, bool) {
    throw std::runtime_error("unexpected process call");
}
void JsonWriter::reply(const std::string&, bool, const json&, const std::string&) {
    throw std::runtime_error("unexpected reply call");
}
}

int main() {
    try {
        // The raw frames alone exceed 256 MiB. A nominal 2x allowance must
        // never hide the four-byte channels in floating-point pixel formats.
        for (const auto& format : {"gbrpf32le", "gbrpf32be", "gbrapf32le", "gbrapf32be"}) {
            videoFixture(format, 1024, 1024, 24);
            check(rejectsBudget(videoUsage()), std::string(format) + " raw float frames must exceed admission");
        }
        for (const auto& format : {"grayf32le", "grayf32be"}) {
            videoFixture(format, 2048, 2048, 20);
            check(rejectsBudget(videoUsage()), std::string(format) + " raw float frames must exceed admission");
        }
        for (const auto& format : {"gbrpf32le", "gbrapf32le", "grayf32le", "yuv420p", "yuv420p10le", "rgb24"}) {
            videoFixture(format, 32, 32, 25);
            check(reserve(videoUsage()), std::string(format) + " small reverse remains budgetable");
        }
        testVisualizers();
        std::cout << passed << " passed; " << failed << " failed\n";
        return failed ? 1 : 0;
    } catch (const std::exception& e) {
        std::cerr << "FAIL: " << e.what() << '\n'; return 1;
    }
}
