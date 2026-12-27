#pragma once
#include <string>
#include <vector>
#include <functional>
#include "nlohmann/json.hpp"

namespace ffmpegpp {

using json = nlohmann::json;
struct ProbeResult;

// 解析编码器名称
std::string resolveEncoder(const std::string& gpu, const std::string& codec_key);

// 构建视频+音频编码参数（input_pix_fmt 用于自动选择输出像素格式）
std::vector<std::string> buildEncodingParams(const json& options, const std::string& input_pix_fmt = "",
                                             bool has_multiple_video_streams = false);

// Transcoding seeks on the input. Burned subtitles need output seeking.
void appendClipOptions(std::vector<std::string>& cmd, const json& options);

// 构建完整转码命令
// input_pix_fmt 非空时复用源像素格式；input_probe 同时复用媒体类型和探测失败，避免重复 ffprobe
std::vector<std::string> buildTranscodeCommand(
    const std::string& input_path,
    const std::string& output_path,
    const json& options,
    std::string input_pix_fmt = "",
    const std::function<bool()>& isCancelled = {},
    const ProbeResult* input_probe = nullptr);

} // namespace ffmpegpp
