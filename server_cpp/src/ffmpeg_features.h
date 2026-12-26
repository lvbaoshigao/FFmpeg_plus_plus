#pragma once
#include <functional>
#include <string>
#include <vector>
#include "nlohmann/json.hpp"

namespace ffmpegpp {

using json = nlohmann::json;

// Older FFmpeg releases use global -vsync instead of per-stream -fps_mode.
bool needsLegacyVideoSync(const std::string& ffmpeg, const std::function<bool()>& isCancelled);

// 查询 ffmpeg 支持的功能
json queryFFmpegFeatures(const std::function<bool()>& isCancelled = {});

} // namespace ffmpegpp
