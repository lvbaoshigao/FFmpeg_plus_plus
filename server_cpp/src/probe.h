#pragma once
#include <string>
#include <functional>
#include "nlohmann/json.hpp"

namespace ffmpegpp {

using json = nlohmann::json;

struct ProbeResult {
    bool success = false;
    json info;       // 结构化信息
    std::string error;
    bool has_multiple_video_streams = false;  // 不含封面，仅供内部选取转码参数
};

// 探测视频文件信息
ProbeResult probeVideo(const std::string& filepath, const std::function<bool()>& isCancelled = {});

// 通用探测（返回原始 ffprobe JSON）
ProbeResult probeFile(const std::string& filepath, const std::function<bool()>& isCancelled = {});

} // namespace ffmpegpp
