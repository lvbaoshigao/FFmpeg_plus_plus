#include "handlers.h"
#include "fppx_atomic_file.h"
#include "installer.h"
#include "ffmpeg_features.h"
#include "json_io.h"
#include "probe.h"
#include "subprocess.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cctype>
#include <cstdint>
#include <deque>
#include <filesystem>
#include <fstream>
#include <map>
#include <limits>
#include <set>
#include <stdexcept>

namespace ffmpegpp {
namespace {
namespace fs = std::filesystem;

std::string lower(std::string value) {
    std::transform(value.begin(), value.end(), value.begin(),
        [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return value;
}

double number(const json& object, const char* key, double fallback = 0) {
    try {
        if (!object.contains(key)) return fallback;
        const auto& value = object[key];
        const double parsed = value.is_number() ? value.get<double>()
            : value.is_string() ? std::stod(value.get<std::string>()) : fallback;
        return std::isfinite(parsed) && parsed >= 0 ? parsed : fallback;
    } catch (...) { return fallback; }
}

void checkCancelled(const CancelCheck& cancelled) {
    if (cancelled && cancelled()) throw std::runtime_error("任务已取消");
}

// Stream the fallback into a private sibling, so large inputs never fill RAM and
// cancellation/failure leaves an existing destination intact.
void copyOriginal(const fs::path& input, const fs::path& target,
                  const CancelCheck& cancelled) {
    std::ifstream source(input, std::ios::binary);
    std::ofstream output(target, std::ios::binary | std::ios::trunc);
    if (!source || !output) throw std::runtime_error("无法读取源文件或写入压缩输出");
    std::array<char, 64 * 1024> buffer;
    while (source) {
        checkCancelled(cancelled);
        source.read(buffer.data(), buffer.size());
        const auto count = source.gcount();
        if (count) output.write(buffer.data(), count);
        if (!output) throw std::runtime_error("写入压缩输出失败，可能磁盘空间不足");
    }
    if (!source.eof()) throw std::runtime_error("读取源文件失败");
    output.flush();
    if (!output) throw std::runtime_error("刷新压缩输出失败");
    output.close();
    if (output.fail()) throw std::runtime_error("关闭压缩输出失败");
}

// ffprobe exposes only the first TIFF directory as a single-frame stream. Check
// the on-disk IFD chain before using an encoder that writes just one image.
// Unknown/BigTIFF layouts and sub-image directories stay byte-for-byte intact.
bool isSinglePageTiff(const fs::path& input) {
    std::ifstream file(input, std::ios::binary);
    std::array<unsigned char, 8> header{};
    if (!file.read(reinterpret_cast<char*>(header.data()), header.size())) return false;
    const bool little = header[0] == 'I' && header[1] == 'I';
    if (!little && !(header[0] == 'M' && header[1] == 'M')) return false;
    auto u16 = [little](const unsigned char* p) -> uint16_t {
        return little ? uint16_t(p[0]) | (uint16_t(p[1]) << 8)
                      : (uint16_t(p[0]) << 8) | uint16_t(p[1]);
    };
    auto u32 = [little](const unsigned char* p) -> uint32_t {
        uint32_t result = 0;
        for (int i = 0; i < 4; ++i) result = (result << 8) | p[little ? 3 - i : i];
        return result;
    };
    if (u16(header.data() + 2) != 42) return false;
    const uint64_t offset = u32(header.data() + 4);
    const auto size = fs::file_size(input);
    if (offset < header.size() || offset + 2 > size) return false;
    file.seekg(static_cast<std::streamoff>(offset));
    std::array<unsigned char, 2> countBytes{};
    if (!file.read(reinterpret_cast<char*>(countBytes.data()), countBytes.size())) return false;
    const auto count = u16(countBytes.data());
    if (offset + 2 + uint64_t(count) * 12 + 4 > size) return false;
    std::array<unsigned char, 12> entry{};
    for (uint32_t i = 0; i < count; ++i) {
        if (!file.read(reinterpret_cast<char*>(entry.data()), entry.size())) return false;
        if (u16(entry.data()) == 330) return false; // SubIFDs can contain more images.
    }
    std::array<unsigned char, 4> next{};
    return file.read(reinterpret_cast<char*>(next.data()), next.size()) && u32(next.data()) == 0;
}

struct CompressionPlan {
    std::vector<std::string> args;
    std::vector<size_t> encodedVideoTracks;
    std::string muxer;
    bool changed = false;
};

CompressionPlan planCompression(const json& probe, const std::string& ext,
                                int level, uintmax_t inputSize) {
    CompressionPlan plan;
    const auto streams = probe.value("streams", json::array());
    const double ratio = level == 0 ? 0.85 : level == 1 ? 0.65 : 0.45;
    const int crf = level == 0 ? 21 : level == 1 ? 26 : 31;
    const std::set<std::string> images{".jpg", ".jpeg", ".png", ".webp", ".tif", ".tiff"};
    const bool image = images.count(ext) != 0;
    const std::map<std::string, std::string> muxers{
        {".mp4", "mp4"}, {".m4v", "mp4"}, {".mov", "mov"},
        {".mkv", "matroska"}, {".webm", "webm"}, {".avi", "avi"},
        {".ts", "mpegts"}, {".mts", "mpegts"}, {".m2ts", "mpegts"},
        {".mpg", "mpeg"}, {".mpeg", "mpeg"}, {".flv", "flv"},
        {".wmv", "asf"}, {".wma", "asf"}, {".mp3", "mp3"},
        {".m4a", "ipod"}, {".aac", "adts"}, {".flac", "flac"},
        {".ogg", "ogg"}, {".oga", "ogg"}, {".opus", "opus"},
        {".wav", "wav"}, {".aiff", "aiff"}, {".aif", "aiff"},
        {".ac3", "ac3"}, {".eac3", "eac3"}
    };
    if (image) plan.muxer = "image2";
    else {
        const auto found = muxers.find(ext);
        if (found == muxers.end()) return plan;
        plan.muxer = found->second;
        if (ext == ".m4v" && probe.value("format", json::object()).value("format_name", "") == "m4v")
            plan.muxer = "m4v";
    }
    // Preserve every audio track, subtitle, attachment, disposition and chapter.
    // Only documented, compatible codecs below are recompressed.
    plan.args = {"-map", "0", "-map_metadata", "0", "-map_chapters", "0", "-c", "copy"};
    if (!streams.is_array()) return plan;
    if (image && streams.size() != 1) return plan;
    const auto format = probe.value("format", json::object());
    const double duration = number(format, "duration");
    const double totalRate = duration > 0 ? inputSize * 8.0 / duration : 0;
    int videoCount = 0;
    for (const auto& stream : streams) {
        if (stream.value("codec_type", "") == "video" &&
            stream.value("disposition", json::object()).value("attached_pic", 0) == 0) ++videoCount;
    }
    for (size_t i = 0; i < streams.size(); ++i) {
        const auto& stream = streams[i];
        const auto type = stream.value("codec_type", "");
        const auto codec = stream.value("codec_name", "");
        const std::string suffix = ":" + std::to_string(i);
        auto add = [&](const std::string& flag, const std::string& value) {
            plan.args.push_back(flag + suffix); plan.args.push_back(value);
        };
        if (image) {
            // Never turn APNG/animated WebP into a single still frame.
            if (number(stream, "nb_frames", 1) > 1 || codec == "apng") return CompressionPlan{};
            for (const auto& side : stream.value("side_data_list", json::array())) {
                if (side.contains("rotation")) return CompressionPlan{};
            }
            if ((ext == ".jpg" || ext == ".jpeg") && codec == "mjpeg") {
                add("-c", "mjpeg"); add("-q", level == 0 ? "2" : level == 1 ? "5" : "9");
            } else if (ext == ".png" && codec == "png") {
                add("-c", "png"); add("-compression_level", level == 0 ? "6" : level == 1 ? "8" : "9");
                add("-pred", "mixed");
            } else if (ext == ".webp" && codec == "webp") {
                add("-c", "libwebp"); add("-quality", level == 0 ? "90" : level == 1 ? "75" : "55");
                add("-compression_level", "6");
            } else if ((ext == ".tif" || ext == ".tiff") && codec == "tiff") {
                add("-c", "tiff"); add("-compression_algo", "deflate");
            } else return CompressionPlan{};
            plan.args.insert(plan.args.end(), {"-frames:v", "1", "-update", "1"});
            plan.changed = true;
        } else if (type == "video" && stream.value("disposition", json::object()).value("attached_pic", 0) == 0) {
            double bitrate = number(stream, "bit_rate");
            if (bitrate <= 0 && videoCount == 1 && totalRate > 0) {
                double otherRate = 0;
                for (const auto& other : streams) {
                    if (other.value("codec_type", "") == "audio")
                        otherRate += number(other, "bit_rate", 192000);
                }
                bitrate = std::max(0.0, totalRate - otherRate);
            }
            const auto target = std::to_string(static_cast<int64_t>(std::min(bitrate * ratio, 1000000000.0)));
            if (codec == "h264" || codec == "hevc") {
                add("-c", codec == "h264" ? "libx264" : "libx265");
                add("-preset", "medium"); add("-crf", std::to_string(crf));
                if (codec == "hevc") add("-x265-params", "pools=2:frame-threads=2");
                if (bitrate > 0) { add("-maxrate", target); add("-bufsize", target); }
            } else if (codec == "vp8" || codec == "vp9" || codec == "av1") {
                add("-c", codec == "vp8" ? "libvpx" : codec == "vp9" ? "libvpx-vp9" : "libaom-av1");
                add("-crf", std::to_string(crf + 7)); add("-b", bitrate > 0 ? target : "0");
                add("-cpu-used", "4");
            } else if ((codec == "mpeg4" || codec == "mpeg2video" || codec == "mpeg1video" || codec == "wmv2" || codec == "flv1") && bitrate > 0) {
                add("-c", codec); add("-b", target);
            } else continue;
            plan.encodedVideoTracks.push_back(i);
            plan.changed = true;
        } else if (type == "audio") {
            if (codec == "flac") {
                add("-c", "flac"); add("-compression_level", level == 0 ? "5" : level == 1 ? "8" : "12");
            } else {
                const std::map<std::string, std::string> encoders{
                    {"mp3", "libmp3lame"}, {"aac", "aac"}, {"opus", "libopus"},
                    {"vorbis", "libvorbis"}, {"ac3", "ac3"}, {"eac3", "eac3"}, {"wmav2", "wmav2"}
                };
                auto encoder = encoders.find(codec);
                if (encoder == encoders.end()) continue;
                double bitrate = number(stream, "bit_rate");
                if (bitrate <= 0 && videoCount == 0) bitrate = totalRate / std::max<size_t>(streams.size(), 1);
                const double channelCount = stream.contains("channels") ? number(stream, "channels") : 2;
                // Validate before float-to-int narrowing and the Opus minimum
                // calculation below; malformed probe data must not invoke UB.
                if (channelCount < 1 || std::trunc(channelCount) != channelCount ||
                    channelCount > std::numeric_limits<int>::max() / 6000)
                    throw std::runtime_error("ffprobe 返回了无效的音频声道数");
                const int channels = static_cast<int>(channelCount);
                if (bitrate <= 0) bitrate = std::max(1, channels) * 96000.0;
                const int64_t target = static_cast<int64_t>(std::min(bitrate * ratio, 640000.0));
                // Already tiny streams are copied rather than increased to an encoder minimum.
                if (target < 8000 || (codec == "opus" && target < 6000 * channels)) continue;
                add("-c", encoder->second); add("-b", std::to_string(target));
            }
            plan.changed = true;
        }
    }
    if (plan.changed) {
        // Keep explicit muxing despite the private temporary filename's .tmp suffix.
        if (plan.muxer == "mp4" || plan.muxer == "mov" || plan.muxer == "ipod")
            plan.args.insert(plan.args.end(), {"-movflags", "+faststart"});
        plan.args.insert(plan.args.end(), {"-f", plan.muxer});
    }
    return plan;
}
} // namespace

void handleMediaCompress(const json& req, const CancelCheck& isCancelled) {
    const std::string id = req.at("id");
    try {
        const auto params = req.value("params", json::object());
        const auto inputText = params.value("input", "");
        const auto outputText = params.value("output", "");
        const auto level = params.value("level", "balanced");
        if (inputText.empty() || outputText.empty()) throw std::runtime_error("压缩节点需要输入和输出路径");
        if (level != "light" && level != "balanced" && level != "strong")
            throw std::runtime_error("无效压缩程度，请选择 light、balanced 或 strong");
        const auto input = fs::u8path(inputText), output = fs::u8path(outputText);
        if (!fs::is_regular_file(input)) throw std::runtime_error("压缩源文件不存在或不是普通文件");
        if (fs::weakly_canonical(input) == fs::weakly_canonical(output) ||
            (fs::exists(output) && fs::equivalent(input, output)))
            throw std::runtime_error("压缩输出不能覆盖源文件");
        const auto ext = lower(input.extension().u8string());
        if (ext.empty() || ext != lower(output.extension().u8string()))
            throw std::runtime_error("压缩节点必须保持输入文件格式和扩展名");
        const auto inputSize = fs::file_size(input);
        checkCancelled(isCancelled);
        const auto probe = probeFile(inputText, isCancelled);
        checkCancelled(isCancelled);
        if (!probe.success) throw std::runtime_error("压缩前探测失败: " + probe.error);
        const auto started = std::chrono::steady_clock::now();
        auto plan = planCompression(probe.info, ext, level == "light" ? 0 : level == "balanced" ? 1 : 2, inputSize);
        // FFmpeg's WebP decoder cannot safely re-encode animated WebP. Detect the
        // animation flag in the VP8X header (before variable-sized metadata chunks).
        if (ext == ".webp") {
            std::ifstream file(input, std::ios::binary);
            std::array<unsigned char, 21> header{};
            file.read(reinterpret_cast<char*>(header.data()), header.size());
            if (file.gcount() == static_cast<std::streamsize>(header.size()) &&
                std::string(reinterpret_cast<char*>(header.data() + 12), 4) == "VP8X" && (header[20] & 2))
                plan.changed = false;
        }
        if ((ext == ".tif" || ext == ".tiff") && !isSinglePageTiff(input))
            plan.changed = false;
        fppx_detail::PendingExport pending(output);
        std::string error;
        if (!pending.write({}, error)) throw std::runtime_error(error);
        const auto temp = fs::u8path(pending.path());
        bool compressed = false;
        std::string reason = "当前格式或编码不适合在保持格式的前提下继续压缩，已保留原文件";
        std::vector<std::string> command;
        if (plan.changed) {
            command = {getFFmpegPath(), "-hide_banner", "-nostdin", "-y", "-noautorotate", "-i", inputText};
            command.insert(command.end(), plan.args.begin(), plan.args.end());
            if (!plan.encodedVideoTracks.empty()) {
                if (needsLegacyVideoSync(command.front(), isCancelled)) {
                    command.insert(command.end(), {"-vsync", "passthrough"});
                } else {
                    for (const auto track : plan.encodedVideoTracks)
                        command.insert(command.end(), {"-fps_mode:" + std::to_string(track), "passthrough"});
                }
            }
            command.push_back(pending.path());
            ProgressParser parser;
            parser.total_duration = number(probe.info.value("format", json::object()), "duration");
            JsonWriter::progress(id, parser.stats());
            std::deque<std::string> lines;
            auto lastProgress = std::chrono::steady_clock::now();
            const auto result = Subprocess::runWithProgress(command, [&](const std::string& line) {
                lines.push_back(line.substr(0, 4096));
                if (lines.size() > 100) lines.pop_front();
                parser.feed(line);
                const auto now = std::chrono::steady_clock::now();
                if (now - lastProgress >= std::chrono::milliseconds(150)) {
                    auto stats = parser.stats();
                    stats["progress"] = std::min(99.0, parser.progress());
                    JsonWriter::progress(id, stats);
                    lastProgress = now;
                }
            }, isCancelled);
            checkCancelled(isCancelled);
            if (result.exit_code != 0) {
                std::string detail;
                for (size_t i = lines.size() > 5 ? lines.size() - 5 : 0; i < lines.size(); ++i) detail += lines[i] + "; ";
                JsonWriter::reply(id, false, {{"command", command}, {"log_lines", lines}},
                    "压缩失败（源文件未更改）: " + (detail.empty() ? std::to_string(result.exit_code) : detail));
                return;
            }
            const auto size = fs::file_size(temp);
            if (size == 0) throw std::runtime_error("压缩结果为空，源文件未更改");
            compressed = size < inputSize;
            if (compressed) {
                const auto verified = probeFile(pending.path(), isCancelled);
                checkCancelled(isCancelled);
                if (!verified.success) throw std::runtime_error("压缩结果无法读取，源文件未更改");
                // Still images may be reported as image2 with their extension,
                // but jpeg_pipe/png_pipe for a private .tmp path; codec equality
                // below identifies their actual format independently of demuxer.
                if (plan.muxer != "image2" &&
                    probe.info.value("format", json::object()).value("format_name", "") !=
                    verified.info.value("format", json::object()).value("format_name", ""))
                    throw std::runtime_error("压缩结果改变了文件格式，源文件未更改");
                const auto originalStreams = probe.info.value("streams", json::array());
                const auto outputStreams = verified.info.value("streams", json::array());
                if (originalStreams.size() != outputStreams.size())
                    throw std::runtime_error("压缩结果的媒体轨道数量不一致，源文件未更改");
                for (size_t i = 0; i < originalStreams.size(); ++i) {
                    for (const auto* key : {"codec_type", "codec_name", "width", "height", "channels", "sample_rate"}) {
                        if (originalStreams[i].contains(key) &&
                            (!outputStreams[i].contains(key) || originalStreams[i][key] != outputStreams[i][key]))
                            throw std::runtime_error(std::string("压缩结果改变了媒体属性 ") + key + "，源文件未更改");
                    }
                }
                for (size_t i = 0; i < originalStreams.size(); ++i) {
                    for (const auto& side : originalStreams[i].value("side_data_list", json::array())) {
                        if (!side.contains("rotation")) continue;
                        bool matched = false;
                        for (const auto& actual : outputStreams[i].value("side_data_list", json::array()))
                            if (actual.contains("rotation") && actual["rotation"] == side["rotation"]) matched = true;
                        if (!matched) throw std::runtime_error("压缩结果改变了旋转信息，源文件未更改");
                    }
                }
                const double beforeDuration = number(probe.info.value("format", json::object()), "duration");
                const double afterDuration = number(verified.info.value("format", json::object()), "duration");
                if (beforeDuration > 0 && afterDuration > 0 &&
                    std::abs(beforeDuration - afterDuration) > std::max(0.25, beforeDuration * 0.001))
                    throw std::runtime_error("压缩结果时长不一致，源文件未更改");
            }
            reason = compressed ? "已在保持文件格式的前提下减小体积"
                                : "源文件已经较紧凑，压缩未减小体积，已保留原文件";
        }
        if (!compressed) copyOriginal(input, temp, isCancelled);
        checkCancelled(isCancelled);
        const auto outputSize = fs::file_size(temp);
        if (!pending.commit(error)) throw std::runtime_error(error);
        if (!compressed) JsonWriter::audit(id, {reason});
        JsonWriter::progress(id, {{"progress", 100.0}, {"remaining", "00:00:00"}});
        JsonWriter::reply(id, true, {
            {"output_path", outputText}, {"output_size", outputSize}, {"input_size", inputSize},
            {"saved_bytes", inputSize - outputSize}, {"compressed", compressed},
            {"retained_original", !compressed}, {"reason", reason}, {"command", command},
            {"duration", std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count()}
        });
    } catch (const std::exception& e) {
        JsonWriter::reply(id, false, nullptr, e.what());
    }
}
} // namespace ffmpegpp
