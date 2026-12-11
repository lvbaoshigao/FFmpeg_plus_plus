#pragma once

#include <string>
#include <vector>
#include <cstdint>
#include "handlers.h"

namespace ffmpegpp {

inline constexpr int kPluginFFmpegMaxWallTimeSeconds = 600;
inline constexpr std::uint64_t kPluginFFmpegMaxOutputBytes = 512ull * 1024 * 1024;
inline constexpr std::uint64_t kPluginFFmpegMaxBufferedMediaBytes = 256ull * 1024 * 1024;

// A bounded, one-local-input / one-local-output FFmpeg plan. The executable,
// paths and process controls are always supplied by the host, never the guest.
json pluginFFmpegCapabilities();
std::string bindPluginLocalInput(const std::string& input);
std::vector<std::string> pluginLocalInputArguments(const std::string& input);
struct PluginFFmpegBufferUsage {
    bool video_reverse = false;
    bool audio_reverse = false;
    bool audio_visualization = false;
    std::uint32_t audio_visualization_count = 0;
    std::uint64_t visualization_canvas_bytes = 0;
    bool unbounded_transform_chain = false;
};
struct PluginFFmpegPlan {
    std::vector<std::string> command;
    bool buffers_video = false;
    bool buffers_audio = false;
};
PluginFFmpegBufferUsage pluginFFmpegBufferUsage(const std::vector<std::string>& command);
class PluginFFmpegBufferReservation {
public:
    PluginFFmpegBufferReservation() = default;
    PluginFFmpegBufferReservation(const PluginFFmpegBufferReservation&) = delete;
    PluginFFmpegBufferReservation& operator=(const PluginFFmpegBufferReservation&) = delete;
    ~PluginFFmpegBufferReservation();
    bool acquire(const std::string& input, const PluginFFmpegBufferUsage& usage,
                 const CancelCheck& isCancelled);
private:
    std::uint64_t reserved_bytes_ = 0;
};
PluginFFmpegPlan buildPluginFFmpegPlan(
    const std::string& input, const std::string& output, const json& arguments,
    const std::string& inputType, const std::string& outputType);
std::vector<std::string> buildPluginFFmpegCommand(
    const std::string& input, const std::string& output, const json& arguments,
    const std::string& inputType, const std::string& outputType);
void handlePluginFFmpeg(const json& req, const CancelCheck& isCancelled);

} // namespace ffmpegpp
