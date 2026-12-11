#pragma once

#include "handlers.h"
#include <chrono>
#include <cstdint>
#include <memory>
#include <stdexcept>
#include <string>

namespace ffmpegpp {

inline constexpr int kPluginAnalysisMaxWallMs = 120000;
inline constexpr double kPluginAnalysisMaxDuration = 14400;
inline constexpr size_t kPluginAnalysisMaxCapture = 16 * 1024 * 1024;

class PluginAnalysisError : public std::runtime_error {
public:
    explicit PluginAnalysisError(const char* code) : std::runtime_error(code) {}
};

struct PluginAnalysisAdmission {
    std::chrono::steady_clock::time_point received;
    std::uint64_t generation = 0;
};
PluginAnalysisAdmission pluginAnalysisAdmission();
void invalidatePluginAnalysisCapabilities();
json pluginAnalysisCapabilities(); // null when no analyzer is usable
void validatePluginAnalysisParams(const json& params);
json runPluginAnalysis(const json& params, const CancelCheck& cancelled,
                       const PluginAnalysisAdmission& admission);
void replyPluginAnalysisError(const std::string& id, const char* code);
void handlePluginAnalyze(const json& req, const CancelCheck& cancelled,
                         const PluginAnalysisAdmission& admission);

// Streaming parsers also form the unit-test seam. Persistent state is bounded:
// one loudnorm object / one silence event, and at most twelve crop summaries.
// logSource is the host-generated per-process filter nonce; media text never
// selects a source. feed() receives complete stderr lines with level prefixes.
class PluginAudioAnalysisParser {
public:
    PluginAudioAnalysisParser(const json& analysis, int sampleRate, const std::string& logSource);
    ~PluginAudioAnalysisParser();
    void feed(const std::string& line);
    const char* error() const;
    json finish();
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

struct PluginCropSample {
    bool frame = false;
    bool content = false;
    std::int64_t pts = 0;
    int width = 0, height = 0;
    int x1 = 0, x2 = 0, y1 = 0, y2 = 0;
};
class PluginCropSampleParser {
public:
    PluginCropSampleParser(int width, int height, double targetSeconds, const std::string& logSource);
    ~PluginCropSampleParser();
    void feed(const std::string& line);
    const char* error() const;
    PluginCropSample finish();
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
json pluginCropResult(const json& analysis, double duration, int width, int height,
                      const std::vector<PluginCropSample>& samples);

} // namespace ffmpegpp
