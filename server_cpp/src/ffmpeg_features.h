#pragma once
#include <functional>
#include <string>
#include <vector>
#include "nlohmann/json.hpp"

namespace ffmpegpp {

using json = nlohmann::json;

// 查询 ffmpeg 支持的功能
json queryFFmpegFeatures(const std::function<bool()>& isCancelled = {});

} // namespace ffmpegpp
