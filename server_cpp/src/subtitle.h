#pragma once
#include <string>
#include <vector>
#include <functional>
#include "nlohmann/json.hpp"

namespace ffmpegpp {

using json = nlohmann::json;
struct ProbeResult;

// 构建字幕滤镜字符串
std::string buildSubtitleFilter(const std::string& input_path, const json& subtitle_options);

// 构建完整字幕烧录命令
// input_pix_fmt 非空时复用源像素格式；input_probe 非空时也复用探测失败，避免重复 ffprobe
std::vector<std::string> buildSubtitleCommand(
    const std::string& input_path,
    const std::string& output_path,
    const json& subtitle_options,
    const json& video_options = nullptr,
    std::string input_pix_fmt = "",
    const std::function<bool()>& isCancelled = {},
    const ProbeResult* input_probe = nullptr);

} // namespace ffmpegpp
