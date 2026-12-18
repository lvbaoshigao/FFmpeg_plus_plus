#include "plugin_ffmpeg.h"
#include "constants.h"
#include "installer.h"
#include "json_io.h"
#include "probe.h"

#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <map>
#include <regex>
#include <set>
#include <stdexcept>
#include <mutex>

namespace ffmpegpp {
namespace {
constexpr size_t kMaxArguments = 128;
constexpr size_t kMaxArgumentBytes = 8192;
constexpr size_t kMaxTotalArgumentBytes = 32768;
constexpr size_t kMaxFilters = 64;
const std::set<std::string> kOptions = {
    "-c:v", "-c:a", "-b:v", "-b:a", "-crf", "-q:v", "-preset",
    "-pix_fmt", "-r", "-ar", "-ac", "-frames:v", "-t", "-ss",
    "-map", "-vf", "-af", "-filter_complex", "-f", "-an", "-vn", "-shortest"
};
const std::set<std::string> kVideoFilters = {
    "null", "scale", "crop", "pad", "hflip", "vflip", "transpose", "rotate",
    "format", "eq", "hue", "setsar", "setdar", "fps", "trim", "setpts",
    "split", "overlay", "fade", "unsharp", "boxblur", "gblur", "hqdn3d",
    "yadif", "bwdif", "reverse"
};
const std::set<std::string> kAudioFilters = {
    "anull", "volume", "atempo", "atrim", "asetpts", "afade", "aformat",
    "aresample", "loudnorm", "dynaudnorm", "highpass", "lowpass", "equalizer",
    "bass", "treble", "acompressor", "agate", "alimiter", "asplit", "amix",
    "amerge", "areverse"
};
const std::set<std::string> kVisualizers = {"showwavespic", "showspectrumpic"};
const std::set<std::string> kVideoCodecs = {
    "copy", "libx264", "libx265", "libvpx", "libvpx-vp9", "libaom-av1", "libsvtav1",
    "h264_nvenc", "hevc_nvenc", "av1_nvenc", "h264_amf", "hevc_amf", "av1_amf",
    "h264_qsv", "hevc_qsv", "av1_qsv", "h264_mediacodec", "hevc_mediacodec",
    "mpeg4", "mpeg2video", "ffv1", "png", "mjpeg", "bmp", "tiff", "libwebp", "gif"
};
const std::set<std::string> kAudioCodecs = {
    "copy", "aac", "libmp3lame", "libopus", "flac", "libfdk_aac", "ac3", "eac3",
    "pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le", "libvorbis", "vorbis", "wmav2"
};
const std::set<std::string> kVideoMuxers = {"mp4", "mov", "matroska", "webm", "avi", "mpegts", "mpeg", "ogg"};
const std::set<std::string> kAudioMuxers = {"wav", "mp3", "flac", "ogg", "opus", "adts", "ipod", "mp4", "matroska"};
const std::set<std::string> kVideoExtensions = {".mp4", ".m4v", ".mov", ".mkv", ".webm", ".avi", ".ts", ".mpg", ".mpeg", ".ogv"};
const std::set<std::string> kAudioExtensions = {".wav", ".mp3", ".flac", ".ogg", ".opus", ".aac", ".m4a", ".mka"};
const std::set<std::string> kImageExtensions = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff", ".gif"};
// Exclude playlist, concat, device and network demuxers: a single -i must not
// become permission to follow references to other media or network resources.
const char* kInputFormats = "mov,matroska,webm,avi,mpeg,mpegts,mp3,wav,flac,ogg,aac,ac3,eac3,aiff,asf,flv,ape,wv,tta,au,image2,png_pipe,jpeg_pipe,webp_pipe,bmp_pipe,tiff_pipe,gif";

[[noreturn]] void invalid(const std::string& message) {
    throw std::runtime_error("Plugin FFmpeg: " + message);
}
bool matches(const std::string& value, const char* pattern) {
    return std::regex_match(value, std::regex(pattern));
}
void checkType(const std::string& type) {
    if (type != "video" && type != "audio" && type != "image") invalid("invalid media type");
}
std::string lower(std::string value) {
    std::transform(value.begin(), value.end(), value.begin(), [](unsigned char c) {
        return static_cast<char>(std::tolower(c));
    });
    return value;
}
void checkLocalPath(const std::string& value) {
    if (value.size() > 32768 || !isPathSafe(value) || value.find("://") != std::string::npos ||
        value.find('%') != std::string::npos || !std::filesystem::u8path(value).is_absolute())
        invalid("media paths must be absolute local paths without patterns");
    for (unsigned char c : value) if (c < 32 || c == 127) invalid("invalid media path character");
    const auto path = std::filesystem::u8path(value);
    for (const auto& part : path) if (part == "..") invalid("media path traversal is not allowed");
    if (path.filename().empty() || path.filename() == "." || path.filename() == "..") invalid("invalid media filename");
#ifdef _WIN32
    // Win32 device names/alternate streams are not ordinary host output files.
    const auto filename = path.filename().u8string();
    if (filename.find(':') != std::string::npos || filename.back() == '.' || filename.back() == ' ') invalid("invalid Windows media filename");
    const auto stem = lower(filename.substr(0, filename.find('.')));
    if (matches(stem, "(con|prn|aux|nul|com[0-9]|lpt[0-9])")) invalid("Windows device path is not allowed");
#endif
}
void checkNumber(const std::string& value, double minimum, double maximum, bool integer = false) {
    if (value.size() > 16 || !matches(value, integer ? "[0-9]+" : "[0-9]+([.][0-9]+)?")) invalid("invalid numeric argument");
    double number;
    try { number = std::stod(value); } catch (...) { invalid("numeric argument is out of range"); }
    if (!std::isfinite(number) || number < minimum || number > maximum) invalid("numeric argument is out of range");
}
void checkRate(const std::string& value) {
    const auto slash = value.find('/');
    if (slash == std::string::npos) { checkNumber(value, 0.01, 1000); return; }
    const auto numerator = value.substr(0, slash), denominator = value.substr(slash + 1);
    checkNumber(numerator, 1, 1000000, true); checkNumber(denominator, 1, 1000000, true);
    const auto rate = std::stod(numerator) / std::stod(denominator);
    if (rate < 0.01 || rate > 1000) invalid("frame rate is out of range");
}
void checkBitrate(const std::string& value) {
    if (!matches(value, "[1-9][0-9]{0,8}([.][0-9]{1,3})?[kKmM]?")) invalid("invalid bitrate");
    std::string number = value;
    double multiplier = 1;
    const auto suffix = number.back();
    if (suffix == 'k' || suffix == 'K') { multiplier = 1000; number.pop_back(); }
    if (suffix == 'm' || suffix == 'M') { multiplier = 1000000; number.pop_back(); }
    const auto bitrate = std::stod(number) * multiplier;
    if (bitrate < 1 || bitrate > 1000000000) invalid("bitrate is out of range");
}

bool isHostLabel(const std::string& label) { return matches(label, "0:[va](:[0-9]{1,2})?"); }
bool isPrivateLabel(const std::string& label) { return matches(label, "[A-Za-z_][A-Za-z0-9_]{0,31}"); }
struct FilterLabels {
    std::set<std::string> defined, used;
    bool buffers_video = false;
    bool buffers_audio = false;
    std::uint32_t audio_visualization_count = 0;
    bool expands_audio = false;
    std::uint64_t visualization_canvas_bytes = 0;
};
// These filters preserve (or reduce) the number of samples, channels and sample
// rate entering a later whole-audio visualizer. Fan-out is charged per visualizer.
const std::set<std::string> kNonExpandingAudioFilters = {
    "anull", "volume", "atrim", "asetpts", "afade", "highpass", "lowpass",
    "equalizer", "bass", "treble", "acompressor", "agate", "alimiter", "asplit"
};
std::string readLabel(const std::string& text, size_t& pos) {
    const auto end = text.find(']', pos + 1);
    if (end == std::string::npos) invalid("unterminated filter label");
    const auto label = text.substr(pos + 1, end - pos - 1);
    if (!isHostLabel(label) && !isPrivateLabel(label)) invalid("only this input and local filter labels are allowed");
    pos = end + 1;
    return label;
}
// Visualizers allocate a full video canvas independently of the buffered audio.
// Keep fixed-size canvases (including downstream resizing) in the same admission
// budget. Expressions cannot be estimated from the audio probe.
std::uint64_t visualizationCanvasBytes(const std::vector<std::pair<std::string, std::string>>& nodes) {
    constexpr std::uint64_t maxPixels = 2u * 1024 * 1024;
    std::uint64_t largestCanvasPixels = 0, canvasCount = 0;
    const auto dimension = [](const std::string& value) -> std::uint64_t {
        if (value.empty() || value.size() > 5 || value.find_first_not_of("0123456789") != std::string::npos)
            invalid("visualization canvas dimensions must be positive integer literals");
        const auto n = std::stoull(value);
        if (!n || n > 16384) invalid("visualization canvas dimension exceeds limit");
        return n;
    };
    for (const auto& node : nodes) {
        const auto& name = node.first;
        const bool visualizer = kVisualizers.count(name) != 0;
        const bool resize = name == "scale" || name == "pad" || name == "rotate";
        if (visualizer || kVideoFilters.count(name)) ++canvasCount;
        if (!visualizer && !resize) continue;
        std::string size, w, h;
        unsigned position = 0;
        for (size_t start = 0; start < node.second.size();) {
            auto end = node.second.find(':', start);
            if (end == std::string::npos) end = node.second.size();
            const auto field = node.second.substr(start, end - start);
            const auto equal = field.find('=');
            const auto key = equal == std::string::npos ? std::string() : field.substr(0, equal);
            const auto value = equal == std::string::npos ? field : field.substr(equal + 1);
            if (key.empty() && position > (name == "rotate" ? 2u : (visualizer ? 0u : 1u)))
                invalid("visualization options after dimensions must use explicit names");
            auto assign = [&](std::string& target) {
                if (!target.empty()) invalid("duplicate visualization canvas size option");
                target = value;
            };
            if (visualizer) {
                if (key == "s" || key == "size" || (key.empty() && position == 0)) assign(size);
            } else if (name == "rotate") {
                if (key == "ow" || key == "out_w" || (key.empty() && position == 1)) assign(w);
                if (key == "oh" || key == "out_h" || (key.empty() && position == 2)) assign(h);
            } else {
                if (key == "w" || key == "width" || (key.empty() && position == 0)) assign(w);
                if (key == "h" || key == "height" || (key.empty() && position == 1)) assign(h);
                if (name == "scale" && (key == "s" || key == "size")) assign(size);
                if (name == "scale" && key == "force_original_aspect_ratio" &&
                    value != "disable" && value != "0" && value != "decrease" && value != "1")
                    invalid("visualization scale may not increase its bounded dimensions");
                if (name == "pad" && key == "aspect" && value != "0" && value != "0/1")
                    invalid("visualization pad aspect expansion cannot be bounded");
            }
            ++position;
            start = end + 1;
        }
        if (visualizer || !size.empty()) {
            if (!size.empty() && (!w.empty() || !h.empty())) invalid("duplicate visualization canvas size option");
            if (size.empty()) size = name == "showwavespic" ? "600x240" : "4096x2048";
            static const std::map<std::string, std::string> namedSizes = {
                {"hd1080", "1920x1080"}, {"hd720", "1280x720"}, {"vga", "640x480"},
                {"qvga", "320x240"}, {"svga", "800x600"}, {"xga", "1024x768"}, {"uxga", "1600x1200"}};
            const auto named = namedSizes.find(size);
            if (named != namedSizes.end()) size = named->second;
            const auto separator = size.find('x');
            if (separator == std::string::npos) invalid("visualization size must use bounded WIDTHxHEIGHT");
            w = size.substr(0, separator); h = size.substr(separator + 1);
        }
        if (w.empty() != h.empty()) invalid("visualization resize needs both bounded dimensions");
        if (!w.empty()) {
            const auto pixels = dimension(w) * dimension(h);
            if (pixels > maxPixels)
                invalid("visualization canvas exceeds the 2097152 pixel admission limit");
            largestCanvasPixels = std::max(largestCanvasPixels, pixels);
        }
    }
    // Labels can reference any chain, including one written later. Charge every
    // video stage at the largest bounded canvas in the entire graph instead of
    // borrowing dimensions from the preceding textual node in another branch.
    // RGBA/float planes, filter work frames and encoder input can coexist.
    const auto bytes = largestCanvasPixels * canvasCount * 32;
    if (bytes > kPluginFFmpegMaxBufferedMediaBytes)
        invalid("visualization canvases exceed the 256 MiB admission budget");
    return bytes;
}

FilterLabels checkFilters(const std::string& graph, const std::string& option) {
    if (graph.empty()) invalid("empty filter graph");
    // A deliberately small grammar. No quoting, escapes, instance identifiers or
    // file-loaded options: separators cannot be disguised from this validator.
    for (unsigned char c : graph) {
        if (c < 33 || c > 126 || c == '\'' || c == '"' || c == '\\' || c == '@')
            invalid("filter graph quoting, escaping, whitespace and instances are not supported");
    }
    FilterLabels labels;
    std::vector<std::pair<std::string, std::string>> canvasNodes;
    size_t start = 0, count = 0;
    bool chainStart = true;
    while (start < graph.size()) {
        const auto separator = graph.find_first_of(",;", start);
        const auto end = separator == std::string::npos ? graph.size() : separator;
        const auto node = graph.substr(start, end - start);
        if (node.empty() || ++count > kMaxFilters) invalid("empty or excessive filter graph");
        size_t pos = 0, inputs = 0;
        while (pos < node.size() && node[pos] == '[') {
            const auto label = readLabel(node, pos);
            if (option != "-filter_complex") invalid("labels require -filter_complex");
            if (!isHostLabel(label)) labels.used.insert(label);
            if (++inputs > 16) invalid("too many filter inputs");
        }
        if (option == "-filter_complex" && chainStart && !inputs) invalid("each complex filter chain needs a bound input label");
        const auto nameStart = pos;
        while (pos < node.size() && ((node[pos] >= 'a' && node[pos] <= 'z') ||
               (node[pos] >= '0' && node[pos] <= '9') || node[pos] == '_')) ++pos;
        const auto name = node.substr(nameStart, pos - nameStart);
        const bool video = kVideoFilters.count(name), audio = kAudioFilters.count(name);
        if (name == "reverse") labels.buffers_video = true;
        if (name == "areverse") labels.buffers_audio = true;
        if (kVisualizers.count(name)) {
            labels.buffers_audio = true;
            ++labels.audio_visualization_count;
        }
        if ((!video && !audio && !kVisualizers.count(name)) ||
            (option == "-vf" && !video) || (option == "-af" && !audio)) invalid("unsupported filter: " + name);
        std::string options;
        if (pos < node.size() && node[pos] == '=') {
            const auto valueStart = ++pos;
            while (pos < node.size() && node[pos] != '[') ++pos;
            options = node.substr(valueStart, pos - valueStart);
            if (options.empty()) invalid("empty filter options");
            size_t fieldStart = 0;
            while (fieldStart <= options.size()) {
                auto fieldEnd = options.find(':', fieldStart);
                if (fieldEnd == std::string::npos) fieldEnd = options.size();
                const auto field = options.substr(fieldStart, fieldEnd - fieldStart);
                if (field.empty()) invalid("empty filter option");
                const auto equal = field.find('=');
                if (equal != std::string::npos && (equal > 64 || !matches(field.substr(0, equal), "[A-Za-z_][A-Za-z0-9_]*")))
                    invalid("invalid filter option name");
                const auto value = equal == std::string::npos ? field : field.substr(equal + 1);
                if (value.empty()) invalid("empty filter option value");
                for (unsigned char c : value) {
                    const bool alnum = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
                    if (!alnum && std::string("_+.*/%()<>!^#|?=~-").find(char(c)) == std::string::npos)
                        invalid("unsupported filter option syntax");
                }
                if (fieldEnd == options.size()) break;
                fieldStart = fieldEnd + 1;
            }
        }
        canvasNodes.emplace_back(name, options);
        // Resampling, tempo changes, mixing and channel-layout conversion can
        // expand the cached audio beyond the source probe. A sample-format-only
        // conversion is safe: visualization itself negotiates s16/float samples.
        if (audio && !kNonExpandingAudioFilters.count(name) &&
            !(name == "aformat" && matches(options, "sample_fmts=[A-Za-z0-9_|]+")))
            labels.expands_audio = true;
        if ((name == "split" || name == "asplit") && !options.empty()) {
            auto outputs = options;
            if (outputs.rfind("outputs=", 0) == 0) outputs = outputs.substr(8);
            checkNumber(outputs, 1, 16, true);
        }
        size_t outputs = 0;
        while (pos < node.size() && node[pos] == '[') {
            const auto label = readLabel(node, pos);
            if (option != "-filter_complex" || !isPrivateLabel(label) || !labels.defined.insert(label).second)
                invalid("invalid or duplicate filter output label");
            if (++outputs > 16 || labels.defined.size() > 64) invalid("too many filter output labels");
        }
        if (pos != node.size()) invalid("unsupported filter syntax");
        if (separator == std::string::npos) break;
        if (graph[separator] == ';' && option != "-filter_complex") invalid("multiple chains require -filter_complex");
        chainStart = graph[separator] == ';';
        start = separator + 1;
        if (start == graph.size()) invalid("trailing filter separator");
    }
    for (const auto& label : labels.used) if (!labels.defined.count(label)) invalid("unknown filter input label");
    if (labels.audio_visualization_count) {
        if (graph.find("[0:v") != std::string::npos)
            invalid("visualization canvas budget cannot include an unbounded source video branch");
        labels.visualization_canvas_bytes = visualizationCanvasBytes(canvasNodes);
    }
    return labels;
}

std::pair<std::string, std::string> bindLocalFiles(const std::string& input, const std::string& output) {
    checkLocalPath(input); checkLocalPath(output);
    namespace fs = std::filesystem;
    std::error_code ec;
    const auto in = fs::canonical(fs::u8path(input), ec);
    if (ec || !fs::is_regular_file(in, ec) || ec) invalid("input must be an existing local regular file");
    const auto requestedOut = fs::u8path(output);
    const auto parent = fs::canonical(requestedOut.parent_path(), ec);
    if (ec || !fs::is_directory(parent, ec) || ec) invalid("output directory must already exist");
    const auto out = parent / requestedOut.filename();
    const auto status = fs::symlink_status(out, ec);
    if (ec && ec != std::errc::no_such_file_or_directory) invalid("cannot inspect output path");
    if (fs::is_symlink(status) || (fs::exists(status) && !fs::is_regular_file(status))) invalid("output must be a local regular file");
    if (in == out || (fs::exists(status) && fs::equivalent(in, out, ec))) invalid("input and output must be different files");
    return {in.u8string(), out.u8string()};
}

bool cancelled(const CancelCheck& check) {
    try { return check && check(); } catch (...) { return true; }
}

std::string validatePluginOutput(const std::string& stagedOutput, const std::string& outputType,
                                 const CancelCheck& isCancelled) {
    // Optional maps and complex filter outputs can leave a valid container
    // without the declared stream, even when FFmpeg exits successfully.
    const auto probe = probeFile(stagedOutput, isCancelled);
    if (cancelled(isCancelled)) return "任务已取消";
    if (!probe.success || !probe.info.contains("streams") || !probe.info.at("streams").is_array())
        return "Plugin FFmpeg: cannot verify output streams";

    // FFprobe reports single-frame image outputs as video streams too.
    const std::string required = outputType == "audio" ? "audio" : "video";
    for (const auto& stream : probe.info.at("streams")) {
        if (!stream.is_object() || stream.value("codec_type", "") != required) continue;
        if (required == "video" && stream.value("disposition", json::object()).value("attached_pic", 0)) continue;
        return {};
    }
    return "Plugin FFmpeg: output has no " + required + " stream";
}

double numericValue(const json& value) {
    try {
        if (value.is_number()) {
            const double number = value.get<double>();
            return std::isfinite(number) && number > 0 ? number : 0;
        }
        if (value.is_string()) {
            const auto text = value.get<std::string>();
            size_t used = 0;
            const double number = std::stod(text, &used);
            return used == text.size() && std::isfinite(number) && number > 0 ? number : 0;
        }
    } catch (...) {}
    return 0;
}

double frameRate(const json& stream) {
    double best = 0;
    for (const char* key : {"avg_frame_rate", "r_frame_rate"}) {
        if (!stream.contains(key) || !stream[key].is_string()) continue;
        const auto text = stream[key].get<std::string>();
        try {
            const auto slash = text.find('/');
            const double rate = slash == std::string::npos
                ? std::stod(text)
                : std::stod(text.substr(0, slash)) / std::stod(text.substr(slash + 1));
            if (std::isfinite(rate) && rate > best) best = rate;
        } catch (...) {}
    }
    return best;
}

long double decodedBytesPerPixel(const std::string& pixelFormat) {
    if (pixelFormat.empty()) invalid("buffered media filter requires known pixel format");
    long double bytes = 0;
    if (pixelFormat.find("rgba") != std::string::npos || pixelFormat.find("bgra") != std::string::npos ||
        pixelFormat.find("rgb") != std::string::npos || pixelFormat.find("gbr") != std::string::npos) bytes = 4;
    else if (pixelFormat.find("444") != std::string::npos) bytes = 3;
    else if (pixelFormat.find("422") != std::string::npos) bytes = 2;
    else if (pixelFormat.find("420") != std::string::npos || pixelFormat == "nv12" ||
             pixelFormat == "nv21" || pixelFormat == "p010le") bytes = 1.5L;
    else if (pixelFormat.find("gray") != std::string::npos) bytes = 1;
    else invalid("buffered media filter requires a supported pixel format");
    // Float pixel formats use four bytes per component, including planar GBR
    // and grayscale. The working-buffer allowance below is separate from depth.
    if (pixelFormat.find("f32") != std::string::npos) bytes *= 4;
    else if (pixelFormat.find("10") != std::string::npos || pixelFormat.find("12") != std::string::npos ||
        pixelFormat.find("14") != std::string::npos || pixelFormat.find("16") != std::string::npos ||
        pixelFormat == "p010le") bytes *= 2;
    return bytes;
}

std::uint64_t estimateBufferedMediaBytes(const std::string& input, const PluginFFmpegBufferUsage& usage,
                                        const CancelCheck& isCancelled) {
    if (!usage.video_reverse && !usage.audio_reverse && !usage.audio_visualization) return 0;
    const ProbeResult probe = probeFile(input, isCancelled);
    if (cancelled(isCancelled)) invalid("任务已取消");
    if (!probe.success) invalid("cannot verify resource budget for whole-media buffered filter");
    const json format = probe.info.value("format", json::object());
    const double formatDuration = numericValue(format.value("duration", json()));
    const json streams = probe.info.value("streams", json::array());
    if (!streams.is_array()) invalid("cannot verify media stream metadata for buffered filter");
    long double estimate = usage.visualization_canvas_bytes;
    bool foundVideo = false, foundAudio = false;
    for (const auto& stream : streams) {
        if (!stream.is_object()) continue;
        const std::string type = stream.value("codec_type", std::string());
        if (usage.video_reverse && type == "video") {
            foundVideo = true;
            const double width = numericValue(stream.value("width", json()));
            const double height = numericValue(stream.value("height", json()));
            const double duration = std::max(formatDuration, numericValue(stream.value("duration", json())));
            const double fps = frameRate(stream);
            double frames = numericValue(stream.value("nb_frames", json()));
            if (fps > 0 && duration > 0) frames = std::max(frames, std::ceil(fps * duration));
            if (!(width > 0 && height > 0 && duration > 0 && frames > 0))
                invalid("cannot verify duration, dimensions, or frame count for video reverse");
            // Decode-frame size plus a 2x allowance for frame references/working
            // buffers. This is admission accounting, not an OS RSS limit.
            estimate += static_cast<long double>(width) * height * decodedBytesPerPixel(
                stream.value("pix_fmt", std::string())) * frames * 2;
        }
        if ((usage.audio_reverse || usage.audio_visualization) && type == "audio") {
            foundAudio = true;
            const double duration = std::max(formatDuration, numericValue(stream.value("duration", json())));
            const double sampleRate = numericValue(stream.value("sample_rate", json()));
            const double channels = numericValue(stream.value("channels", json()));
            if (!(duration > 0 && sampleRate > 0 && channels > 0))
                invalid("cannot verify duration, sample rate, or channels for whole-audio buffered filter");
            const std::uint64_t copies = (usage.audio_reverse ? 1u : 0u) +
                (usage.audio_visualization ? std::max(1u, usage.audio_visualization_count) : 0u);
            estimate += static_cast<long double>(duration) * sampleRate * channels * 4 * 2 * copies;
        }
    }
    if (usage.video_reverse && !foundVideo) invalid("video reverse requires a probed video stream");
    // A successfully probed video-only file has zero audio buffering demand;
    // this is distinct from a failed probe, which was rejected above.
    if ((usage.audio_visualization || (usage.audio_reverse && !foundVideo)) && !foundAudio)
        invalid("whole-audio buffered filter requires a probed audio stream");
    if (!std::isfinite(static_cast<double>(estimate)) || estimate <= 0 ||
        estimate > static_cast<long double>(kPluginFFmpegMaxBufferedMediaBytes))
        invalid("whole-media buffered filter exceeds the 256 MiB admission budget");
    return static_cast<std::uint64_t>(std::ceil(estimate));
}

std::mutex g_pluginBufferMutex;
std::condition_variable g_pluginBufferAvailable;
std::uint64_t g_pluginBufferReserved = 0;

bool containsFilterName(const std::string& graph, const std::string& name) {
    auto identifier = [](unsigned char c) {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
               (c >= '0' && c <= '9') || c == '_' || c == '@';
    };
    size_t pos = 0;
    while ((pos = graph.find(name, pos)) != std::string::npos) {
        const bool left = pos == 0 || !identifier(static_cast<unsigned char>(graph[pos - 1]));
        const size_t end = pos + name.size();
        const bool right = end == graph.size() || graph[end] == '@' ||
            !identifier(static_cast<unsigned char>(graph[end]));
        if (left && right) return true;
        pos = end;
    }
    return false;
}

} // namespace

PluginFFmpegBufferUsage pluginFFmpegBufferUsage(const std::vector<std::string>& command) {
    PluginFFmpegBufferUsage usage;
    bool inputSeen = false, inputTransform = false;
    for (size_t i = 0; i + 1 < command.size(); ++i) {
        const auto& option = command[i];
        const auto& graph = command[i + 1];
        if (option == "-i") { inputSeen = true; ++i; continue; }
        const bool videoFilter = option == "-vf" || option.rfind("-filter:v", 0) == 0;
        const bool audioFilter = option == "-af" || option.rfind("-filter:a", 0) == 0;
        const bool complexFilter = option == "-filter_complex" || option == "-lavfi";
        if (!inputSeen && (videoFilter || audioFilter || complexFilter || option == "-r" ||
                           option == "-s" || option == "-ar" || option == "-ac"))
            inputTransform = true;
        if (videoFilter && containsFilterName(graph, "reverse")) {
            usage.video_reverse = true;
            // Reverse buffers the stream entering the filter. The only admitted
            // multi-filter form is the built-in timestamp reset after reverse;
            // any preceding transform can change dimensions or frame count and
            // invalidate admission based on the probed source.
            if (graph != "reverse" && graph != "reverse,setpts=PTS-STARTPTS")
                usage.unbounded_transform_chain = true;
        }
        if (audioFilter && containsFilterName(graph, "areverse")) {
            usage.audio_reverse = true;
            if (graph != "areverse" && graph != "areverse,asetpts=PTS-STARTPTS")
                usage.unbounded_transform_chain = true;
        }
        if (complexFilter) {
            if (containsFilterName(graph, "reverse")) usage.video_reverse = true;
            if (containsFilterName(graph, "areverse")) usage.audio_reverse = true;
            if (usage.video_reverse || usage.audio_reverse) usage.unbounded_transform_chain = true;
        }
        if ((videoFilter || audioFilter || complexFilter) &&
            (containsFilterName(graph, "showwavespic") || containsFilterName(graph, "showspectrumpic"))) {
            try {
                const auto filters = checkFilters(graph, option == "-lavfi" ? "-filter_complex" : option);
                if (filters.audio_visualization_count) {
                    usage.audio_visualization = true;
                    usage.audio_visualization_count += filters.audio_visualization_count;
                    usage.visualization_canvas_bytes += filters.visualization_canvas_bytes;
                    if (filters.expands_audio) usage.unbounded_transform_chain = true;
                }
            } catch (const std::exception&) {
                // Never admit an unrecognized audio-expanding graph based only
                // on the source probe. The normal built-in visualizer -> format
                // chain and bounded non-expanding/fan-out chains pass above.
                usage.audio_visualization = true;
                usage.unbounded_transform_chain = true;
            }
        }
    }
    if ((usage.video_reverse || usage.audio_reverse || usage.audio_visualization) && inputTransform)
        usage.unbounded_transform_chain = true;
    return usage;
}

PluginFFmpegBufferReservation::~PluginFFmpegBufferReservation() {
    if (!reserved_bytes_) return;
    {
        std::lock_guard<std::mutex> lock(g_pluginBufferMutex);
        g_pluginBufferReserved -= reserved_bytes_;
    }
    reserved_bytes_ = 0;
    g_pluginBufferAvailable.notify_all();
}

bool PluginFFmpegBufferReservation::acquire(const std::string& input,
                                             const PluginFFmpegBufferUsage& usage,
                                             const CancelCheck& isCancelled) {
    if (reserved_bytes_) return false;
    const auto bytes = estimateBufferedMediaBytes(input, usage, isCancelled);
    if (!bytes) return true;
    if (bytes > kPluginFFmpegMaxBufferedMediaBytes) return false;
    std::unique_lock<std::mutex> lock(g_pluginBufferMutex);
    while (g_pluginBufferReserved > kPluginFFmpegMaxBufferedMediaBytes - bytes) {
        lock.unlock();
        if (cancelled(isCancelled)) return false;
        lock.lock();
        g_pluginBufferAvailable.wait_for(lock, std::chrono::milliseconds(25));
    }
    g_pluginBufferReserved += bytes;
    reserved_bytes_ = bytes;
    return true;
}

std::string bindPluginLocalInput(const std::string& input) {
    checkLocalPath(input);
    std::error_code ec;
    const auto path = std::filesystem::canonical(std::filesystem::u8path(input), ec);
    if (ec || !std::filesystem::is_regular_file(path, ec) || ec)
        invalid("input must be an existing local regular file");
    checkLocalPath(path.u8string());
    return path.u8string();
}

std::vector<std::string> pluginLocalInputArguments(const std::string& input) {
    return {"-protocol_whitelist", "file", "-format_whitelist", kInputFormats, "-i", input};
}

json pluginFFmpegCapabilities() {
    auto filters = kVideoFilters;
    filters.insert(kAudioFilters.begin(), kAudioFilters.end());
    filters.insert(kVisualizers.begin(), kVisualizers.end());
    return {{"api_version", 1}, {"max_arguments", kMaxArguments},
        {"max_argument_bytes", kMaxArgumentBytes}, {"max_total_argument_bytes", kMaxTotalArgumentBytes},
        {"options", kOptions}, {"filters", filters},
        {"resource_limits", {{"max_wall_time_sec", kPluginFFmpegMaxWallTimeSeconds},
            {"max_output_bytes", kPluginFFmpegMaxOutputBytes},
            {"max_buffered_media_bytes", kPluginFFmpegMaxBufferedMediaBytes}}}};
}

PluginFFmpegPlan buildPluginFFmpegPlan(
    const std::string& input, const std::string& output, const json& arguments,
    const std::string& inputType, const std::string& outputType) {
    checkType(inputType); checkType(outputType); checkLocalPath(input); checkLocalPath(output);
    if (std::filesystem::u8path(input).lexically_normal() == std::filesystem::u8path(output).lexically_normal()) invalid("input and output must differ");
    const auto extension = lower(std::filesystem::u8path(output).extension().u8string());
    const auto& extensions = outputType == "image" ? kImageExtensions : outputType == "audio" ? kAudioExtensions : kVideoExtensions;
    if (!extensions.count(extension)) invalid("unsupported single-file output extension for media type");
    if (!arguments.is_array() || arguments.size() > kMaxArguments) invalid("arguments must be an array with at most 128 items");
    std::vector<std::string> args;
    size_t total = 0;
    for (const auto& item : arguments) {
        if (!item.is_string()) invalid("arguments must contain only strings");
        const auto value = item.get<std::string>();
        if (value.empty() || value.size() > kMaxArgumentBytes || (total += value.size()) > kMaxTotalArgumentBytes) invalid("argument byte limit exceeded");
        for (unsigned char c : value) if (c < 32 || c == 127) invalid("invalid argument character");
        args.push_back(value);
    }
    std::set<std::string> seen;
    std::vector<std::string> maps;
    FilterLabels labels;
    for (size_t i = 0; i < args.size(); ++i) {
        const auto& option = args[i];
        if (!kOptions.count(option)) invalid("unsupported option: " + option);
        if (option != "-map" && !seen.insert(option).second) invalid("duplicate option: " + option);
        if (option == "-an" || option == "-vn" || option == "-shortest") {
            if ((option == "-an" && outputType == "audio") || (option == "-vn" && outputType != "audio")) invalid("disabled required output stream");
            continue;
        }
        if (++i == args.size()) invalid("missing value for option: " + option);
        auto& value = args[i];
        if (option == "-c:v") { if (!kVideoCodecs.count(value)) invalid("unsupported video encoder"); }
        else if (option == "-c:a") { if (!kAudioCodecs.count(value)) invalid("unsupported audio encoder"); }
        else if (option == "-b:v" || option == "-b:a") {
            checkBitrate(value);
            // The plugin accepts both spellings of mega. FFmpeg reads 'm' as milli.
            if (value.back() == 'm') value.back() = 'M';
        }
        else if (option == "-crf") checkNumber(value, 0, 63);
        else if (option == "-q:v") checkNumber(value, 1, 100);
        else if (option == "-preset") { if (!isInWhitelist(value, VALID_PRESETS)) invalid("unsupported encoding preset"); }
        else if (option == "-pix_fmt") { if (!isInWhitelist(value, VALID_PIX_FMTS)) invalid("unsupported pixel format"); }
        else if (option == "-r") checkRate(value);
        else if (option == "-ar") checkNumber(value, 8000, 384000, true);
        else if (option == "-ac") checkNumber(value, 1, 32, true);
        else if (option == "-frames:v") {
            checkNumber(value, 1, 10000000, true);
            if (outputType == "image" && std::stod(value) != 1) invalid("image output is exactly one frame");
        }
        else if (option == "-t" || option == "-ss") checkNumber(value, option == "-t" ? 0.001 : 0, 2678400);
        else if (option == "-map") {
            if (!matches(value, "0:[va](:[0-9]{1,2})?[?]?|\\[[A-Za-z_][A-Za-z0-9_]{0,31}\\]")) invalid("map must reference this input or a local filter label");
            if (maps.size() >= 16) invalid("too many stream maps");
            maps.push_back(value);
        }
        else if (option == "-vf" || option == "-af" || option == "-filter_complex") {
            const auto found = checkFilters(value, option);
            labels.defined.insert(found.defined.begin(), found.defined.end());
            labels.buffers_video = labels.buffers_video || found.buffers_video;
            labels.buffers_audio = labels.buffers_audio || found.buffers_audio;
        }
        else if (option == "-f") {
            const auto& muxers = outputType == "audio" ? kAudioMuxers : kVideoMuxers;
            if (outputType == "image" || !muxers.count(value)) invalid("unsupported single-file output muxer");
        }
    }
    if (seen.count("-filter_complex") && (seen.count("-vf") || seen.count("-af"))) invalid("complex and simple filter options cannot be combined");
    for (const auto& map : maps) if (map.front() == '[' && !labels.defined.count(map.substr(1, map.size() - 2))) invalid("map references an unknown filter output");
    std::vector<std::string> command = {getFFmpegPath(), "-nostdin", "-hide_banner", "-y", "-stats",
        "-protocol_whitelist", "file", "-format_whitelist", kInputFormats, "-i", input};
    command.insert(command.end(), args.begin(), args.end());
    // Guest options never disable stats or override the media-chain binding.
    command.insert(command.end(), {"-sn", "-dn"});
    if (outputType == "audio") command.push_back("-vn");
    if (outputType == "image") command.insert(command.end(), {"-an", "-frames:v", "1"});
    command.push_back(output);
    return {std::move(command), labels.buffers_video, labels.buffers_audio};
}

std::vector<std::string> buildPluginFFmpegCommand(
    const std::string& input, const std::string& output, const json& arguments,
    const std::string& inputType, const std::string& outputType) {
    return buildPluginFFmpegPlan(input, output, arguments, inputType, outputType).command;
}

#ifndef FFMPEGPP_PLUGIN_ANALYSIS_TEST
void handlePluginFFmpeg(const json& req, const CancelCheck& isCancelled) {
    const auto id = req.at("id").get<std::string>();
    try {
        if (isCancelled && isCancelled()) { JsonWriter::reply(id, false, nullptr, "任务已取消"); return; }
        const auto& params = req.at("params");
        if (!params.is_object()) invalid("params must be an object");
        const std::set<std::string> keys = {"input", "output", "arguments", "input_type", "output_type"};
        for (auto it = params.begin(); it != params.end(); ++it) if (!keys.count(it.key())) invalid("unknown request parameter: " + it.key());
        const auto files = bindLocalFiles(params.at("input").get<std::string>(), params.at("output").get<std::string>());
        const auto outputType = params.at("output_type").get<std::string>();
        const auto plan = buildPluginFFmpegPlan(files.first, files.second, params.at("arguments"),
            params.at("input_type").get<std::string>(), outputType);
        if (cancelled(isCancelled)) { JsonWriter::reply(id, false, nullptr, "任务已取消"); return; }
        runFFmpegProcessValidated(id, plan.command, isCancelled, files.second, false,
            std::chrono::seconds{kPluginFFmpegMaxWallTimeSeconds}, kPluginFFmpegMaxOutputBytes,
            OutputContentPolicy::RequireNonEmpty,
            [&](const std::string& stagedOutput) {
                return validatePluginOutput(stagedOutput, outputType, isCancelled);
            });
    } catch (const std::exception& e) { JsonWriter::reply(id, false, nullptr, e.what()); }
}
#endif // FFMPEGPP_PLUGIN_ANALYSIS_TEST
} // namespace ffmpegpp
