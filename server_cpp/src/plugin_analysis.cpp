#include "plugin_analysis.h"
#include "plugin_ffmpeg.h"
#include "installer.h"
#include "json_io.h"
#include "subprocess.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <limits>
#include <locale>
#include <mutex>
#include <regex>
#include <random>
#include <set>
#include <sstream>
#include <thread>

namespace ffmpegpp {
namespace {
using Clock = std::chrono::steady_clock;
std::atomic<std::uint64_t> generation{1};
[[noreturn]] void fail(const char* code) { throw PluginAnalysisError(code); }
bool cancelled(const CancelCheck& check) {
    try { return check && check(); } catch (...) { return true; }
}
void keys(const json& value, std::initializer_list<const char*> expected) {
    if (!value.is_object() || value.size() != expected.size()) fail("invalid_host_request");
    for (const auto* key : expected) if (!value.contains(key)) fail("invalid_host_request");
}
double number(const json& value, double minimum, double maximum) {
    if (!value.is_number()) fail("invalid_host_request");
    const auto n = value.get<double>();
    if (!std::isfinite(n) || n < minimum || n > maximum) fail("invalid_host_request");
    return n;
}
int integer(const json& value, int minimum, int maximum) {
    if (!value.is_number_integer()) fail("invalid_host_request");
    return static_cast<int>(number(value, minimum, maximum));
}
std::string text(const json& value) {
    if (!value.is_string()) fail("invalid_host_request");
    return value.get<std::string>();
}
std::string decimal(double value) {
    std::ostringstream out;
    out.imbue(std::locale::classic());
    out << std::setprecision(17) << value;
    return out.str();
}
bool parseNumber(const std::string& value, double& out) {
    static const std::regex pattern("[-+]?[0-9]+([.][0-9]*)?([eE][-+]?[0-9]+)?");
    if (value.empty() || value.size() > 64 || !std::regex_match(value, pattern)) return false;
    std::istringstream in(value);
    in.imbue(std::locale::classic());
    in >> std::noskipws >> out;
    return in.eof() && !in.fail() && std::isfinite(out);
}
bool nonFinite(std::string value) {
    std::transform(value.begin(), value.end(), value.begin(), [](unsigned char c) {
        return static_cast<char>(std::tolower(c));
    });
    return value == "inf" || value == "-inf" || value == "+inf" || value == "nan";
}
std::string token(const std::string& line, const std::string& key) {
    auto pos = line.find(key);
    if (pos == std::string::npos) fail("analysis_invalid_measurement");
    pos += key.size();
    while (pos < line.size() && line[pos] == ' ') ++pos;
    auto end = line.find_first_of(" \t|,", pos);
    if (end == std::string::npos) end = line.size();
    if (end - pos > 64) fail("analysis_invalid_measurement");
    return line.substr(pos, end - pos);
}
double field(const std::string& line, const std::string& key) {
    double value = 0;
    if (!parseNumber(token(line, key), value)) fail("analysis_invalid_measurement");
    return value;
}
std::int64_t intField(const std::string& line, const std::string& key) {
    const auto value = token(line, key);
    static const std::regex pattern("-?[0-9]{1,18}");
    if (!std::regex_match(value, pattern)) fail("analysis_invalid_measurement");
    try { return std::stoll(value); } catch (...) { fail("analysis_invalid_measurement"); }
}
json result(const json& analysis, const char* status, const json& data, const json& reason = nullptr) {
    return {{"api_version",1}, {"analyzer",analysis.at("analyzer")}, {"stream",analysis.at("stream")},
            {"status",status}, {"reason",reason}, {"data",data}};
}
class AnalysisByteCounter final : public nlohmann::detail::output_adapter_protocol<char> {
public:
    explicit AnalysisByteCounter(size_t limit) : remaining_(limit) {}
    void write_character(char) override { consume(1); }
    void write_characters(const char*, size_t size) override { consume(size); }
private:
    void consume(size_t size) { if (size > remaining_) fail("host_budget"); remaining_ -= size; }
    size_t remaining_;
};
void enforceBytes(const json& value, size_t limit) {
    const auto counter = std::make_shared<AnalysisByteCounter>(limit);
    nlohmann::detail::serializer<json> serializer(counter,' ',json::error_handler_t::strict);
    serializer.dump(value,false,false,0);
}
void validateAnalysis(const json& a) {
    enforceBytes(a,4096);
    keys(a, {"id","method","analyzer","stream","options"});
    const auto id = text(a.at("id"));
    static const std::regex idPattern("[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}");
    if (!std::regex_match(id, idPattern) || text(a.at("method")) != "media.analyze") fail("invalid_host_request");
    const auto analyzer = text(a.at("analyzer"));
    keys(a.at("stream"), {"type","index"});
    integer(a.at("stream").at("index"), 0, 15);
    if (text(a.at("stream").at("type")) != (analyzer == "crop" ? "video" : "audio")) fail("invalid_host_request");
    const auto& o = a.at("options");
    if (analyzer == "loudness") {
        keys(o, {"target_i","target_tp","target_lra","dual_mono"});
        number(o.at("target_i"),-70,-5); number(o.at("target_tp"),-9,0); number(o.at("target_lra"),1,50);
        if (!o.at("dual_mono").is_boolean()) fail("invalid_host_request");
    } else if (analyzer == "silence") {
        keys(o, {"threshold_db","min_silence_seconds"});
        number(o.at("threshold_db"),-80,-20); number(o.at("min_silence_seconds"),0.05,2);
    } else if (analyzer == "crop") {
        keys(o, {"black_threshold","sample_count"});
        number(o.at("black_threshold"),0,0.25); integer(o.at("sample_count"),3,12);
    } else fail("invalid_host_request");
}
// A static Parsed_* prefix is not provenance: metadata keys/values can contain
// newlines and complete fake records. Name only our filters with a fresh host-only
// 128-bit nonce, then require that exact context and a complete record. No input,
// guest field, timestamp or log text contributes to this name.
std::string analysisLogSource() {
    std::random_device random;
    std::uniform_int_distribution<std::uint32_t> word;
    std::ostringstream out;
    out << "ffmpegpp_" << std::hex << std::setfill('0');
    for (int i = 0; i < 4; ++i) out << std::setw(8) << word(random);
    return out.str();
}
class FilterLogSource {
public:
    FilterLogSource(const char* filter, const std::string& source)
        : prefix_("[" + std::string(filter) + "@" + source + " @ ") {
        if (!std::regex_match(source,std::regex("ffmpegpp_[0-9a-f]{32}"))) fail("analysis_invalid_measurement");
    }
    bool read(const std::string& line, std::string& body) {
        if (line.rfind(prefix_,0) != 0) return false;
        const std::string delimiter = "] [info] ";
        const auto end = line.find(delimiter,prefix_.size());
        if (end == std::string::npos) fail("analysis_invalid_measurement");
        const auto context = line.substr(prefix_.size(),end-prefix_.size());
        static const std::regex address("(0x)?[0-9a-fA-F]{1,16}");
        if (!std::regex_match(context,address) || (!context_.empty() && context_ != context))
            fail("analysis_invalid_measurement");
        context_ = context;
        body = line.substr(end+delimiter.size());
        return true;
    }
private:
    std::string prefix_, context_;
};
const std::string logNumber = "[-+]?[0-9]+(?:[.][0-9]*)?(?:[eE][-+]?[0-9]+)?";
void record(const std::string& body, const std::regex& grammar) {
    if (!std::regex_match(body,grammar)) fail("analysis_invalid_measurement");
}
bool sameLogTime(double value, double exact) {
    // Older FFmpeg uses six significant digits; exact sample/PTS integers remain
    // authoritative. This tolerance never changes the duration or EOF tolerance.
    const double resolution = exact == 0 ? 0.000001 : std::pow(10.0,std::floor(std::log10(std::abs(exact)))-5);
    return std::abs(value-exact) <= std::max(0.000001,resolution)+0.000000001;
}
std::string audioFilter(const json& analysis, const std::string& source) {
    const auto& o = analysis.at("options");
    // Aggregate only frame boundaries, without padding or changing samples. This
    // keeps actual decoded sample counting and its log volume bounded in practice.
    std::string filter = "asetpts=PTS-STARTPTS,asetnsamples=n=65536:p=0,asettb=1/sr,asetpts=N/SR/TB,ashowinfo@" + source + ",";
    if (analysis.at("analyzer") == "loudness")
        return filter + "loudnorm@" + source + "=I=" + decimal(o.at("target_i").get<double>()) +
            ":TP=" + decimal(o.at("target_tp").get<double>()) + ":LRA=" + decimal(o.at("target_lra").get<double>()) +
            ":dual_mono=" + (o.at("dual_mono").get<bool>() ? "true" : "false") + ":print_format=json";
    // Split after the counting tap: 256/rate < the minimum 50 ms event, so
    // metadata cannot overwrite multiple starts/ends inside one frame. Delete
    // decoder-provided frame metadata before producing our own event keys.
    return filter + "asetnsamples=n=256:p=0,ametadata=mode=delete,silencedetect=noise=" + decimal(o.at("threshold_db").get<double>()) +
        "dB:duration=" + decimal(o.at("min_silence_seconds").get<double>()) + ":mono=false,ametadata@" + source + "=mode=print";
}
std::string cropFilter(double threshold, const std::string& source) {
    return "showinfo@" + source + ",cropdetect@" + source + "=limit=" + decimal(threshold) + ":round=2:reset_count=1:skip=0";
}
struct Budget {
    Clock::time_point deadline;
    CancelCheck check;
    std::uint64_t epoch;
    size_t captured = 0;
    void active() const {
        if (cancelled(check)) fail("cancelled");
        if (generation.load() != epoch) fail("stale_invocation");
        if (Clock::now() >= deadline) fail("analysis_timeout");
    }
    void ready() const {
        active();
        while (Subprocess::isCurrentTaskPaused()) {
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
            active();
        }
    }
    ProcessResult run(const std::vector<std::string>& command,
                      const std::function<void(const std::string&)>& line,
                      const std::function<bool()>& invalid = {}, size_t stdoutMax = 0) {
        ready();
        ProcessStreamLimits limits;
        limits.max_total_bytes = kPluginAnalysisMaxCapture - captured;
        limits.max_stdout_bytes = stdoutMax;
        auto stop = [&] {
            return cancelled(check) || generation.load() != epoch || Clock::now() >= deadline || (invalid && invalid());
        };
        const auto process = Subprocess::runWithProgress(command, line, stop, 0, &limits);
        captured += std::min(process.output_bytes, kPluginAnalysisMaxCapture - captured);
        active();
        if (process.output_truncated) fail("host_budget");
        return process;
    }
};
std::vector<std::string> ffmpegBase(const std::string& tool) {
    return {tool,"-nostdin","-hide_banner","-nostats","-loglevel","repeat+level+info","-threads","1","-filter_threads","1","-xerror"};
}
void append(std::vector<std::string>& a, const std::vector<std::string>& b) { a.insert(a.end(),b.begin(),b.end()); }

struct FileIdentity {
    std::string path;
    std::uintmax_t size;
    std::filesystem::file_time_type mtime;
};
FileIdentity identity(const std::string& input) {
    try {
        const auto path = bindPluginLocalInput(input);
        const auto p = std::filesystem::u8path(path);
        // Opening a regular file also verifies readability without decoding it.
        std::ifstream stream(p, std::ios::binary);
        if (!stream) fail("analysis_invalid_input");
        return {path, std::filesystem::file_size(p), std::filesystem::last_write_time(p)};
    } catch (...) { fail("analysis_invalid_input"); }
}
void sameIdentity(const FileIdentity& file, const std::string& input) {
    const auto now = identity(input);
    if (now.path != file.path || now.size != file.size || now.mtime != file.mtime) fail("stale_invocation");
}
#if defined(__SIZEOF_INT128__)
__extension__ typedef __int128 WideInteger;
__extension__ typedef unsigned __int128 WideUnsignedInteger;
std::string wideUnsignedString(WideUnsignedInteger value) {
    std::string text;
    do {
        text.push_back(static_cast<char>('0' + value % 10));
        value /= 10;
    } while (value != 0);
    std::reverse(text.begin(), text.end());
    return text;
}
[[maybe_unused]] std::string fileTimeCountString(WideInteger value) {
    if (value >= 0) return wideUnsignedString(static_cast<WideUnsignedInteger>(value));
    const auto magnitude = static_cast<WideUnsignedInteger>(-(value + 1)) + 1;
    return "-" + wideUnsignedString(magnitude);
}
[[maybe_unused]] std::string fileTimeCountString(WideUnsignedInteger value) {
    return wideUnsignedString(value);
}
#endif
template <typename Rep>
std::string fileTimeCountString(Rep value) {
    return std::to_string(value);
}
std::string toolIdentity(const std::string& path) {
    std::error_code ec;
    const auto p = std::filesystem::canonical(std::filesystem::u8path(path), ec);
    if (ec || !p.is_absolute() || !std::filesystem::is_regular_file(p, ec) || ec) return {};
    const auto bytes = std::filesystem::file_size(p, ec);
    if (ec) return {};
    const auto time = std::filesystem::last_write_time(p, ec);
    if (ec) return {};
    return p.u8string() + ":" + std::to_string(bytes) + ":" + fileTimeCountString(time.time_since_epoch().count());
}
struct Probe {
    double duration = 0, start = 0, containerStart = 0, timeBase = 0;
    int sampleRate = 0, width = 0, height = 0;
};
double probeNumber(const json& object, const char* key, double fallback = 0) {
    if (!object.contains(key)) return fallback;
    const auto& value = object.at(key);
    double n = 0;
    if (value.is_number()) { n = value.get<double>(); if (std::isfinite(n)) return n; }
    if (value.is_string() && parseNumber(value.get<std::string>(),n)) return n;
    return fallback;
}
Probe probeInput(Budget& budget, const std::string& ffprobe, const FileIdentity& file,
                 const json& analysis, const std::string& type) {
    // FFprobe 4.4 has no stream_side_data alias. The common list section
    // preserves rotation without selecting packet/frame side data and decoding.
    std::vector<std::string> command = {ffprobe,"-v","error","-show_entries",
        "format=format_name,duration,start_time:stream=codec_type,duration,start_time,time_base,sample_rate,channels,width,height:stream_disposition=attached_pic:stream_tags=rotate,DURATION:stream_side_data_list",
        "-of","json"};
    append(command, pluginLocalInputArguments(file.path));
    const auto process = budget.run(command, {}, {}, 32768);
    if (process.exit_code != 0) fail("analysis_failed");
    json root;
    try { root = json::parse(process.stdout_output); } catch (...) { fail("analysis_failed"); }
    if (!root.contains("streams") || !root.at("streams").is_array()) fail("analysis_failed");
    const auto& streams = root.at("streams");
    if (streams.size() > 64) fail("analysis_unsupported_input");
    const auto format = root.value("format",json::object());
    const auto formatName = format.value("format_name",std::string());
    const std::set<std::string> imageFormats = {"image2","png_pipe","jpeg_pipe","webp_pipe","bmp_pipe","tiff_pipe","gif"};
    for (size_t start = 0; start < formatName.size();) {
        const auto end = formatName.find(',',start);
        const auto item = formatName.substr(start,end == std::string::npos ? std::string::npos : end-start);
        if (imageFormats.count(item)) fail("analysis_unsupported_media_type");
        if (end == std::string::npos) break;
        start = end+1;
    }
    bool audio = false, video = false;
    const auto selectedType = analysis.at("stream").at("type").get<std::string>();
    int index = analysis.at("stream").at("index").get<int>();
    const json* selected = nullptr;
    for (const auto& s : streams) {
        const auto streamType = s.value("codec_type",std::string());
        const bool cover = s.value("disposition",json::object()).value("attached_pic",0) != 0;
        audio = audio || streamType == "audio";
        video = video || (streamType == "video" && !cover);
        if (streamType == selectedType && index-- == 0) selected = &s;
    }
    if (!selected || selected->value("disposition",json::object()).value("attached_pic",0) != 0)
        fail("analysis_stream_missing");
    if ((type == "audio" && (!audio || video)) || (type == "video" && !video)) fail("analysis_unsupported_media_type");
    Probe probe;
    const auto containerStart = probeNumber(format,"start_time");
    probe.start = probeNumber(*selected,"start_time",containerStart);
    probe.containerStart = containerStart;
    probe.duration = probeNumber(*selected,"duration");
    if (probe.duration <= 0 && (formatName == "matroska,webm" || formatName == "matroska" || formatName == "webm")) {
        // Matroska DURATION is the track endpoint in its original timestamp
        // domain. With a positive offset, format.duration also includes it.
        const auto tag = selected->value("tags",json::object()).value("DURATION",std::string());
        static const std::regex durationPattern("([0-9]{2,3}):([0-5][0-9]):([0-5][0-9][.][0-9]{1,9})");
        std::smatch match;
        if (std::regex_match(tag,match,durationPattern)) {
            double seconds = 0;
            if (parseNumber(match[3].str(),seconds)) probe.duration = std::stoi(match[1].str())*3600 +
                std::stoi(match[2].str())*60 + seconds - probe.start;
        }
    }
    if (probe.duration <= 0 && std::abs(probe.start-containerStart) < 0.000001 && containerStart == 0)
        probe.duration = probeNumber(format,"duration");
    if (!std::isfinite(probe.duration) || probe.duration <= 0 || probe.duration > kPluginAnalysisMaxDuration)
        fail("analysis_unsupported_input");
    if (selectedType == "audio") {
        const auto rate = probeNumber(*selected,"sample_rate");
        const auto channels = probeNumber(*selected,"channels");
        if (rate < 8000 || rate > 384000 || std::floor(rate) != rate || channels < 1 || channels > 32 || std::floor(channels) != channels)
            fail("analysis_unsupported_input");
        probe.sampleRate = static_cast<int>(rate);
    } else {
        const auto width = probeNumber(*selected,"width"), height = probeNumber(*selected,"height");
        if (width < 2 || height < 2 || width > 16384 || height > 16384 || width * height > 67108864 ||
            width != std::floor(width) || height != std::floor(height)) fail("analysis_unsupported_input");
        probe.width = static_cast<int>(width); probe.height = static_cast<int>(height);
        double rotation = probeNumber(selected->value("tags",json::object()),"rotate");
        if (selected->contains("side_data_list")) for (const auto& side : selected->at("side_data_list"))
            if (side.contains("rotation")) rotation = probeNumber(side,"rotation",std::numeric_limits<double>::infinity());
        if (!std::isfinite(rotation) || std::abs(rotation / 90 - std::round(rotation / 90)) > 0.000001) fail("analysis_unsupported_input");
        if (std::fmod(std::abs(rotation),180) == 90) std::swap(probe.width,probe.height);
        const auto tb = selected->value("time_base",std::string());
        const auto slash = tb.find('/');
        double numerator = 0, denominator = 0;
        if (slash == std::string::npos || !parseNumber(tb.substr(0,slash),numerator) || !parseNumber(tb.substr(slash+1),denominator) ||
            numerator <= 0 || denominator <= 0) fail("analysis_unsupported_input");
        probe.timeBase = numerator / denominator;
    }
    return probe;
}
} // namespace

void validatePluginAnalysisParams(const json& params) {
    keys(params,{"input","input_type","analysis","timeout_ms"});
    const auto input = text(params.at("input"));
    if (input.empty() || input.size() > 32768) fail("analysis_invalid_input");
    const auto type = text(params.at("input_type"));
    if (type != "audio" && type != "video") fail("analysis_unsupported_media_type");
    integer(params.at("timeout_ms"),1,kPluginAnalysisMaxWallMs);
    validateAnalysis(params.at("analysis"));
    if (params.at("analysis").at("analyzer") == "crop" && type != "video") fail("analysis_unsupported_media_type");
}

struct PluginAudioAnalysisParser::Impl {
    json analysis;
    int rate;
    std::atomic<const char*> failure{nullptr};
    std::uint64_t samples = 0, frames = 0;
    bool shortFrame = false, awaiting = false;
    std::string format;
    FilterLogSource sampleSource, measureSource;
    bool collecting = false, measured = false, silent = false, leadingFound = false;
    std::string measurement;
    json loudness;
    double currentStart = 0, previousEnd = 0, leading = 0, lastStart = 0, lastEnd = 0;
    double endResolution = 0, metadataEnd = 0;
    std::int64_t metadataPts = -1;
    bool metadataOpen = false, metadataSeen = false, metadataPending = false, metadataEnded = false;
    Impl(const json& request, int sampleRate, const std::string& source)
        : analysis(request), rate(sampleRate), sampleSource("ashowinfo",source),
          measureSource(request.at("analyzer")=="loudness"?"loudnorm":"ametadata",source) {}
    void feed(const std::string& line) {
        if (line.size() > 8192) fail("host_budget");
        std::string body;
        if (sampleSource.read(line,body)) {
            static const std::regex grammar("n:[0-9]{1,10} pts:[0-9]{1,18} pts_time:" + logNumber +
                " (?:pos:-?[0-9]{1,19} )?fmt:[a-z0-9]{1,16} channels:[0-9]{1,2} chlayout:[a-zA-Z0-9_+.()@ -]{1,1024} rate:[0-9]{4,6} nb_samples:[0-9]{1,5}"
                " checksum:[0-9A-F]{8} plane_checksums: \\[(?: [0-9A-F]{8}){1,32} \\]");
            record(body,grammar);
            const auto n = intField(body,"nb_samples:");
            if (n <= 0 || n > 65536 || intField(body,"rate:") != rate ||
                intField(body,"channels:") < 1 || intField(body,"channels:") > 32) fail("analysis_unsupported_input");
            if (collecting || awaiting || measured || shortFrame || intField(body,"n:") != static_cast<std::int64_t>(frames) ||
                intField(body,"pts:") != static_cast<std::int64_t>(samples) ||
                !sameLogTime(field(body,"pts_time:"),static_cast<double>(samples)/rate)) fail("analysis_invalid_measurement");
            const auto begin = body.find(" fmt:");
            const auto description = body.substr(begin,body.find(" rate:")-begin);
            if (!format.empty() && description != format) fail("analysis_unsupported_input");
            format = description;
            shortFrame = n != 65536;
            ++frames;
            samples += static_cast<std::uint64_t>(n);
            if (samples > static_cast<std::uint64_t>(rate) * 14400) fail("analysis_unsupported_input");
            return;
        }
        const bool fromMeasure = measureSource.read(line,body);
        if (analysis.at("analyzer") == "loudness") {
            if (fromMeasure) {
                if (!body.empty() || !samples || measured || collecting || awaiting) fail("analysis_invalid_measurement");
                awaiting = true;
                return;
            }
            if (awaiting) {
                if (line != "{") fail("analysis_invalid_measurement");
                collecting = true; awaiting = false;
            }
            if (collecting) {
                if (measurement.size() + line.size() > 4096) fail("host_budget");
                measurement += line;
                if (line == "}") {
                    std::set<std::string> names;
                    try {
                        loudness = json::parse(measurement,[&](int, json::parse_event_t event, json& value) {
                            if (event == json::parse_event_t::key && !names.insert(value.get<std::string>()).second)
                                fail("analysis_invalid_measurement");
                            return true;
                        });
                    } catch (...) { fail("analysis_invalid_measurement"); }
                    const std::set<std::string> expected{"input_i","input_tp","input_lra","input_thresh","output_i",
                        "output_tp","output_lra","output_thresh","normalization_type","target_offset"};
                    if (!loudness.is_object() || names != expected || loudness.size() != expected.size()) fail("analysis_invalid_measurement");
                    for (const auto& name : expected) {
                        if (!loudness.at(name).is_string()) fail("analysis_invalid_measurement");
                        const auto value = loudness.at(name).get<std::string>();
                        double numeric = 0;
                        if (name == "normalization_type" ? value != "linear" && value != "dynamic" :
                            !nonFinite(value) && !parseNumber(value,numeric)) fail("analysis_invalid_measurement");
                    }
                    collecting = false; measured = true; measurement.clear();
                }
            }
            return;
        }
        if (!fromMeasure) return;
        if (!samples) fail("analysis_invalid_measurement");
        if (body.rfind("frame:",0) == 0) {
            static const std::regex grammar("frame:[0-9]{1,12} +pts:[0-9]{1,18} +pts_time:" + logNumber);
            record(body,grammar);
            const auto pts = intField(body,"pts:");
            if (metadataPending || (metadataOpen && !metadataSeen) || pts <= metadataPts ||
                pts != intField(body,"frame:")*256 || pts >= static_cast<std::int64_t>(samples) ||
                !sameLogTime(field(body,"pts_time:"),static_cast<double>(pts)/rate)) fail("analysis_invalid_measurement");
            metadataPts=pts; metadataOpen=true; metadataSeen=false; metadataEnded=false;
            return;
        }
        if (!metadataOpen) fail("analysis_invalid_measurement");
        static const std::regex start("lavfi[.]silence_start=" + logNumber);
        static const std::regex end("lavfi[.]silence_end=" + logNumber);
        static const std::regex duration("lavfi[.]silence_duration=" + logNumber);
        if (body.rfind("lavfi.silence_start=",0) == 0) {
            record(body,start);
            if (metadataSeen || metadataPending) fail("analysis_invalid_measurement");
            metadataSeen=true;
            silenceEvent("silence_start: "+token(body,"="));
        } else if (body.rfind("lavfi.silence_end=",0) == 0) {
            record(body,end);
            if (metadataEnded || metadataPending) fail("analysis_invalid_measurement");
            metadataEnd=field(body,"="); metadataPending=true;
        } else {
            record(body,duration);
            if (!metadataPending) fail("analysis_invalid_measurement");
            silenceEvent("silence_end: "+decimal(metadataEnd)+" | silence_duration: "+token(body,"="));
            metadataPending=false; metadataSeen=true; metadataEnded=true;
        }
    }
    void silenceEvent(const std::string& body) {
        const double epsilon = 1.0 / rate;
        static const std::regex startGrammar("silence_start: " + logNumber);
        static const std::regex endGrammar("silence_end: " + logNumber + " \\| silence_duration: " + logNumber);
        if (body.rfind("silence_start:",0) == 0) {
            record(body,startGrammar);
            const auto start = field(body,"silence_start:");
            if (start > static_cast<double>(samples)/rate + epsilon) fail("analysis_invalid_measurement");
            if (silent || start < -epsilon || start < previousEnd - epsilon || start > kPluginAnalysisMaxDuration) fail("analysis_invalid_measurement");
            currentStart = std::abs(start) <= epsilon ? 0 : start;
            silent = true;
        } else {
            record(body,endGrammar);
            const auto end = field(body,"silence_end:");
            const auto duration = field(body,"silence_duration:");
            if (end > static_cast<double>(samples)/rate + epsilon) fail("analysis_invalid_measurement");
            if (!silent || end <= currentStart || duration + epsilon < analysis.at("options").at("min_silence_seconds").get<double>() || end > kPluginAnalysisMaxDuration + epsilon)
                fail("analysis_invalid_measurement");
            // FFmpeg's %g timestamps can round at long durations. Never use that
            // rounding uncertainty as endpoint tolerance: ambiguous EOF is an error.
            endResolution = end > 0 ? std::pow(10.0,std::floor(std::log10(end))-5) : epsilon;
            if (std::abs((end-currentStart)-duration) > std::max(epsilon,endResolution * 2)) fail("analysis_invalid_measurement");
            if (currentStart == 0) { leading = end; leadingFound = true; }
            lastStart = currentStart; lastEnd = end; previousEnd = end; silent = false;
        }
    }
    json finish() {
        if (failure) fail(failure);
        if (!samples) fail("analysis_unsupported_input");
        if (metadataPending || (metadataOpen && !metadataSeen)) fail("analysis_invalid_measurement");
        const auto duration = static_cast<double>(samples) / rate;
        if (analysis.at("analyzer") == "loudness") {
            if (!measured || collecting || awaiting || !loudness.is_object()) fail("analysis_invalid_measurement");
            const std::array<const char*,5> names{{"input_i","input_tp","input_lra","input_thresh","target_offset"}};
            const std::array<double,5> lo{{-99,-99,0,-99,-99}}, hi{{0,99,99,0,99}};
            json data = {{"duration_seconds",duration}};
            bool infinite = false, outOfRange = false;
            for (size_t i = 0; i < names.size(); ++i) {
                if (!loudness.contains(names[i]) || !loudness.at(names[i]).is_string()) fail("analysis_invalid_measurement");
                const auto value = loudness.at(names[i]).get<std::string>();
                if (nonFinite(value)) { infinite = true; continue; }
                double n = 0;
                if (!parseNumber(value,n)) fail("analysis_invalid_measurement");
                outOfRange = outOfRange || n < lo[i] || n > hi[i];
                data[names[i]] = n;
            }
            if (infinite) return result(analysis,"no_result",nullptr,"non_finite_measurement");
            if (outOfRange) return result(analysis,"no_result",nullptr,"measurement_out_of_range");
            return result(analysis,"ok",data);
        }
        const double epsilon = 1.0 / rate;
        if (silent) {
            if (currentStart > duration || duration - currentStart + epsilon < analysis.at("options").at("min_silence_seconds").get<double>())
                fail("analysis_invalid_measurement");
            lastStart = currentStart; lastEnd = duration;
            if (currentStart == 0) { leading = duration; leadingFound = true; }
        }
        if (lastEnd > duration + epsilon || (leadingFound && leading > duration + epsilon)) fail("analysis_invalid_measurement");
        if (lastEnd && std::abs(lastEnd-duration) > epsilon && std::abs(lastEnd-duration) <= endResolution)
            fail("analysis_invalid_measurement");
        const bool reachesEnd = lastEnd && std::abs(lastEnd-duration) <= epsilon;
        if (leadingFound && std::abs(leading-duration) <= epsilon) leading = duration;
        const double right = reachesEnd ? lastStart : duration;
        if (leading == duration && right == 0) return result(analysis,"all_silent",{{"duration_seconds",duration},
            {"leading_silence_seconds",duration},{"trailing_silence_seconds",duration},{"trim_start_seconds",nullptr},{"trim_end_seconds",nullptr}});
        if (leading < 0 || leading >= right || right > duration) fail("analysis_invalid_measurement");
        return result(analysis,"ok",{{"duration_seconds",duration},{"leading_silence_seconds",leading},
            {"trailing_silence_seconds",duration-right},{"trim_start_seconds",leading},{"trim_end_seconds",right}});
    }
};
PluginAudioAnalysisParser::PluginAudioAnalysisParser(const json& a, int rate, const std::string& source)
    : impl_(std::make_unique<Impl>(a,rate,source)) {}
PluginAudioAnalysisParser::~PluginAudioAnalysisParser() = default;
void PluginAudioAnalysisParser::feed(const std::string& line) {
    if (impl_->failure) return;
    try { impl_->feed(line); } catch (const PluginAnalysisError& e) {
        const auto code = std::string(e.what());
        impl_->failure = code == "host_budget" ? "host_budget" : code == "analysis_unsupported_input" ? "analysis_unsupported_input" : "analysis_invalid_measurement";
    } catch (...) { impl_->failure = "analysis_invalid_measurement"; }
}
const char* PluginAudioAnalysisParser::error() const { return impl_->failure; }
json PluginAudioAnalysisParser::finish() { return impl_->finish(); }

struct PluginCropSampleParser::Impl {
    int width, height;
    double target, timeBase = 0;
    PluginCropSample sample;
    bool range = false;
    FilterLogSource frameSource, cropSource;
    std::atomic<const char*> failure{nullptr};
    Impl(int w, int h, double t, const std::string& source)
        : width(w), height(h), target(t), frameSource("showinfo",source), cropSource("cropdetect",source) {}
    void feed(const std::string& line) {
        if (line.size() > 8192) fail("host_budget");
        std::string body;
        if (frameSource.read(line,body)) {
            if (body.rfind("config in ",0) == 0) {
                static const std::regex grammar("config in time_base: [0-9]{1,10}/[0-9]{1,10}, frame_rate: [0-9]{1,10}/[0-9]{1,10}");
                record(body,grammar);
                if (timeBase || sample.frame) fail("analysis_invalid_measurement");
                const auto value = token(body,"config in time_base:");
                const auto slash = value.find('/');
                double n = 0, d = 0;
                if (!parseNumber(value.substr(0,slash),n) || !parseNumber(value.substr(slash+1),d) || n <= 0 || d <= 0)
                    fail("analysis_invalid_measurement");
                timeBase = n/d;
            } else if (body.rfind("n:",0) == 0) {
                static const std::regex grammar("n: *[0-9]{1,10} pts: *-?[0-9]{1,18} pts_time:" + logNumber + " +"
                    "(?:pos: *-?[0-9]{1,19} )?"
                    "(?:duration: *-?[0-9]{1,18} duration_time:(?:" + logNumber + "|N/A) +)?"
                    "fmt:[a-zA-Z0-9]{1,32} (?:cl:[a-zA-Z0-9_]{1,32} )?sar:[0-9]{1,10}/[0-9]{1,10} s:[0-9]{1,5}x[0-9]{1,5}"
                    " i:[PBT] iskey:[01] type:[A-Z?] checksum:[0-9A-F]{8} plane_checksum:\\[[0-9A-F ]{8,64}\\]"
                    " mean:\\[[0-9 ]{1,64}(?:\\x08)?\\] stdev:\\[[0-9. ]{1,128}(?:\\x08)?\\]");
                record(body,grammar);
                if (sample.frame || !timeBase || intField(body,"n:") != 0) fail("analysis_invalid_measurement");
                const auto size = token(body," s:");
                if (size != std::to_string(width) + "x" + std::to_string(height)) fail("analysis_unsupported_input");
                sample.pts = intField(body,"pts:");
                if (sample.pts * timeBase + 0.000000001 < target ||
                    !sameLogTime(field(body,"pts_time:"),sample.pts*timeBase)) fail("analysis_invalid_measurement");
                sample.frame = true; sample.width = width; sample.height = height;
            }
            return; // showinfo color/side-data diagnostics never form measurements
        }
        if (!cropSource.read(line,body)) return;
        static const std::regex grammar("x1:-?[0-9]{1,5} x2:-?[0-9]{1,5} y1:-?[0-9]{1,5} y2:-?[0-9]{1,5}"
            " w:-?[0-9]{1,5} h:-?[0-9]{1,5} x:-?[0-9]{1,5} y:-?[0-9]{1,5} pts:-?[0-9]{1,18} t:" + logNumber +
            "(?: limit:" + logNumber + ")? crop=-?[0-9]{1,5}:-?[0-9]{1,5}:-?[0-9]{1,5}:-?[0-9]{1,5}");
        record(body,grammar);
        if (range || !sample.frame || intField(body,"pts:") != sample.pts ||
            !sameLogTime(field(body,"t:"),sample.pts*timeBase)) fail("analysis_invalid_measurement");
        range = true;
        const auto rectangle = std::to_string(intField(body,"w:"))+":"+std::to_string(intField(body,"h:"))+":"+
            std::to_string(intField(body," x:"))+":"+std::to_string(intField(body," y:"));
        if (token(body,"crop=") != rectangle) fail("analysis_invalid_measurement");
        const auto x1 = intField(body,"x1:"), x2 = intField(body,"x2:"), y1 = intField(body,"y1:"), y2 = intField(body,"y2:");
        if (x1 < 0 || x1 >= width || x2 < 0 || x2 >= width || y1 < 0 || y1 >= height || y2 < 0 || y2 >= height)
            fail("analysis_invalid_measurement");
        if (x1 > x2 || y1 > y2) return; // bounded all-black cropdetect sentinel
        sample.x1 = static_cast<int>(x1); sample.x2 = static_cast<int>(x2);
        sample.y1 = static_cast<int>(y1); sample.y2 = static_cast<int>(y2);
        sample.content = true;
    }
};
PluginCropSampleParser::PluginCropSampleParser(int w, int h, double target, const std::string& source)
    : impl_(std::make_unique<Impl>(w,h,target,source)) {}
PluginCropSampleParser::~PluginCropSampleParser() = default;
void PluginCropSampleParser::feed(const std::string& line) {
    if (impl_->failure) return;
    try { impl_->feed(line); } catch (const PluginAnalysisError& e) {
        impl_->failure = std::string(e.what()) == "analysis_unsupported_input" ? "analysis_unsupported_input" :
            std::string(e.what()) == "host_budget" ? "host_budget" : "analysis_invalid_measurement";
    } catch (...) { impl_->failure = "analysis_invalid_measurement"; }
}
const char* PluginCropSampleParser::error() const { return impl_->failure; }
PluginCropSample PluginCropSampleParser::finish() {
    if (impl_->failure) fail(impl_->failure);
    if (impl_->sample.frame && !impl_->range) fail("analysis_invalid_measurement");
    if (impl_->range && !impl_->sample.frame) fail("analysis_invalid_measurement");
    return impl_->sample;
}
json pluginCropResult(const json& a, double duration, int width, int height, const std::vector<PluginCropSample>& samples) {
    const int count = a.at("options").at("sample_count").get<int>();
    if (samples.size() > 12 || samples.size() > static_cast<size_t>(count)) fail("analysis_invalid_measurement");
    std::set<std::int64_t> pts;
    int left = width, top = height, right = 0, bottom = 0;
    for (const auto& s : samples) {
        if (!s.frame || !s.content || !pts.insert(s.pts).second) continue;
        if (s.width != width || s.height != height) fail("analysis_unsupported_input");
        if (s.x1 < 0 || s.y1 < 0 || s.x2 < s.x1 || s.y2 < s.y1 || s.x2 >= width || s.y2 >= height)
            fail("analysis_invalid_measurement");
        left = std::min(left,s.x1); top = std::min(top,s.y1);
        right = std::max(right,s.x2+1); bottom = std::max(bottom,s.y2+1);
    }
    if (pts.size() < static_cast<size_t>(std::max(3,(count+1)/2))) return result(a,"no_result",nullptr,"insufficient_samples");
    left -= left%2; top -= top%2; right += right%2; bottom += bottom%2;
    if (left == 0 && top == 0 && right >= width && bottom >= height) return result(a,"no_result",nullptr,"no_black_borders");
    const int w = right-left, h = bottom-top;
    if (right > width || bottom > height || w < 2 || h < 2 || static_cast<std::int64_t>(w)*h*4 < static_cast<std::int64_t>(width)*height ||
        (width-w < 2 && height-h < 2)) return result(a,"no_result",nullptr,"unsafe_crop");
    return result(a,"ok",{{"duration_seconds",duration},{"width",width},{"height",height},{"x",left},{"y",top},{"w",w},{"h",h},
        {"samples_requested",count},{"samples_valid",pts.size()}});
}

namespace {
std::timed_mutex capabilityMutex;
std::string capabilityKey;
json capabilityCache;
json detectCapabilities(Clock::time_point outerDeadline, const CancelCheck& check = {}, size_t* analysisCaptured = nullptr) {
    const auto deadline = std::min(outerDeadline,Clock::now()+std::chrono::seconds(3));
    std::unique_lock<std::timed_mutex> lock(capabilityMutex,std::defer_lock);
    const auto epoch = generation.load();
    while (!lock.try_lock_for(std::chrono::milliseconds(10))) {
        if (cancelled(check) || Clock::now() >= deadline || generation.load() != epoch) return nullptr;
    }
    const auto ffmpeg = getFFmpegPath(), ffprobe = getFFprobePath();
    const auto fk = toolIdentity(ffmpeg), pk = toolIdentity(ffprobe);
    if (fk.empty() || pk.empty()) return nullptr;
    const auto key = fk + "|" + pk + "|" + std::to_string(epoch);
    if (key == capabilityKey) return capabilityCache;
    size_t captured = 0;
    auto execute = [&](const std::vector<std::string>& command) {
        while (Subprocess::isCurrentTaskPaused()) {
            if (cancelled(check) || Clock::now() >= deadline || generation.load() != epoch) return false;
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
        ProcessStreamLimits limits;
        limits.max_total_bytes = 1024*1024-captured;
        limits.max_stdout_bytes = 16384;
        const auto p = Subprocess::runWithProgress(command,{},[&] {
            return cancelled(check) || Clock::now() >= deadline || generation.load() != epoch;
        },0,&limits);
        const auto bytes = std::min(p.output_bytes,1024*1024-captured);
        captured += bytes;
        if (analysisCaptured) *analysisCaptured += bytes;
        return p.exit_code == 0 && !p.output_truncated && Clock::now() < deadline && generation.load() == epoch && !cancelled(check);
    };
    json analyzers = json::array();
    if (execute({ffprobe,"-v","error","-version"})) {
        for (const auto* analyzer : {"loudness","silence","crop"}) {
            if (Clock::now() >= deadline || captured >= 1024*1024 || cancelled(check)) break;
            auto command = ffmpegBase(ffmpeg);
            const auto source = analysisLogSource();
            if (std::string(analyzer) == "crop") {
                append(command,{"-f","lavfi","-i","color=c=white:s=32x32:r=1:d=1","-vf",cropFilter(0.09,source),"-frames:v","1"});
            } else {
                const json a = {{"analyzer",analyzer},{"options",std::string(analyzer) == "loudness"
                    ? json{{"target_i",-16},{"target_tp",-1.5},{"target_lra",7},{"dual_mono",false}}
                    : json{{"threshold_db",-45},{"min_silence_seconds",0.25}}}};
                append(command,{"-f","lavfi","-i","sine=frequency=400:sample_rate=48000:duration=0.4","-af",audioFilter(a,source)});
            }
            append(command,{"-f","null","-"});
            if (execute(command)) analyzers.push_back(analyzer);
        }
    }
    json capability = nullptr;
    if (!analyzers.empty()) capability = {{"api_version",1},{"analyzers",analyzers},{"limits",{
        {"max_wall_time_ms",120000},{"max_total_wall_time_ms",240000},{"max_requests",3},{"max_request_bytes",4096},
        {"max_response_bytes",16384},{"max_total_response_bytes",49152},{"max_media_duration_seconds",14400},{"max_crop_samples",12}}}};
    if (generation.load() == epoch && !cancelled(check) && Clock::now() < deadline) {
        capabilityKey = key; capabilityCache = capability;
    }
    return capability;
}
} // namespace
PluginAnalysisAdmission pluginAnalysisAdmission() { return {Clock::now(),generation.load()}; }
void invalidatePluginAnalysisCapabilities() { generation.fetch_add(1); }
json pluginAnalysisCapabilities() { return detectCapabilities(Clock::now()+std::chrono::seconds(3)); }

json runPluginAnalysis(const json& params, const CancelCheck& check, const PluginAnalysisAdmission& admission) {
    validatePluginAnalysisParams(params);
    Budget budget{admission.received+std::chrono::milliseconds(params.at("timeout_ms").get<int>()),check,admission.generation};
    budget.ready();
    const auto input = params.at("input").get<std::string>();
    const auto file = identity(input);
    const auto ffmpeg = getFFmpegPath(), ffprobe = getFFprobePath();
    const auto ffmpegIdentity = toolIdentity(ffmpeg), ffprobeIdentity = toolIdentity(ffprobe);
    const auto& a = params.at("analysis");
    const auto caps = detectCapabilities(budget.deadline,check,&budget.captured);
    budget.ready();
    if (caps.is_null() || std::find(caps.at("analyzers").begin(),caps.at("analyzers").end(),a.at("analyzer")) == caps.at("analyzers").end())
        fail("analysis_unsupported");
    const auto probe = probeInput(budget,ffprobe,file,a,params.at("input_type").get<std::string>());
    sameIdentity(file,input);
    json data;
    bool missingFilter = false;
    auto unsupported = [&](const std::string& line) {
        if (line.find("No such filter") != std::string::npos || line.find("Option not found") != std::string::npos ||
            line.find("Error applying option") != std::string::npos) missingFilter = true;
    };
    if (a.at("analyzer") != "crop") {
        const auto source = analysisLogSource();
        PluginAudioAnalysisParser parser(a,probe.sampleRate,source);
        auto command = ffmpegBase(ffmpeg);
        append(command,pluginLocalInputArguments(file.path));
        append(command,{"-map","0:a:"+std::to_string(a.at("stream").at("index").get<int>()),"-vn","-sn","-dn","-af",audioFilter(a,source),"-map_metadata","-1","-f","null","-"});
        const auto p = budget.run(command,[&](const std::string& line) { unsupported(line); parser.feed(line); },[&] { return parser.error()!=nullptr; });
        if (missingFilter && p.exit_code != 0) { invalidatePluginAnalysisCapabilities(); fail("analysis_unsupported"); }
        if (parser.error()) fail(parser.error());
        if (p.exit_code != 0) fail("analysis_failed");
        data = parser.finish();
    } else {
        std::vector<PluginCropSample> samples;
        const int count = a.at("options").at("sample_count").get<int>();
        samples.reserve(count);
        for (int i = 0; i < count; ++i) {
            budget.ready(); sameIdentity(file,input);
            const double target = probe.start+probe.duration*(i+0.5)/count;
            const auto source = analysisLogSource();
            PluginCropSampleParser parser(probe.width,probe.height,target,source);
            auto command = ffmpegBase(ffmpeg);
            // FFmpeg -ss is relative to the container start. Retain original
            // timestamps so the parser can verify the selected track target.
            append(command,{"-copyts","-ss",decimal(target-probe.containerStart)});
            append(command,pluginLocalInputArguments(file.path));
            append(command,{"-map","0:v:"+std::to_string(a.at("stream").at("index").get<int>()),"-an","-sn","-dn","-vf",cropFilter(a.at("options").at("black_threshold").get<double>(),source),"-frames:v","1","-map_metadata","-1","-f","null","-"});
            const auto p = budget.run(command,[&](const std::string& line) { unsupported(line); parser.feed(line); },[&] { return parser.error()!=nullptr; });
            if (missingFilter && p.exit_code != 0) { invalidatePluginAnalysisCapabilities(); fail("analysis_unsupported"); }
            if (parser.error()) fail(parser.error());
            if (p.exit_code != 0) fail("analysis_failed");
            samples.push_back(parser.finish());
        }
        data = pluginCropResult(a,probe.duration,probe.width,probe.height,samples);
    }
    budget.ready(); sameIdentity(file,input);
    if (toolIdentity(ffmpeg) != ffmpegIdentity || toolIdentity(ffprobe) != ffprobeIdentity) {
        invalidatePluginAnalysisCapabilities(); fail("stale_invocation");
    }
    enforceBytes(json{{"id",a.at("id")},{"success",true},{"data",data}},16384);
    budget.active();
    return data;
}
void replyPluginAnalysisError(const std::string& id, const char* code) {
    JsonWriter::send({{"id",id},{"success",false},{"error",code},{"error_code",code},{"error_stage","media.analysis"}});
}
void handlePluginAnalyze(const json& req, const CancelCheck& check, const PluginAnalysisAdmission& admission) {
    const auto id = req.at("id").get<std::string>();
    try { JsonWriter::reply(id,true,runPluginAnalysis(req.at("params"),check,admission)); }
    catch (const PluginAnalysisError& error) { replyPluginAnalysisError(id,error.what()); }
    catch (...) { replyPluginAnalysisError(id,"analysis_failed"); }
}
} // namespace ffmpegpp
