#pragma once

#include <string>
#include <vector>

namespace ffmpegpp {

// Choose the software-frame format accepted by the selected encoder.
std::string resolvePixFmt(const std::string& encoder, const std::string& codec_key,
                          const std::string& input_pix_fmt);
bool supportsPixFmt(const std::string& encoder, const std::string& pix_fmt);

// Inspect the single-output command emitted by the transcode and subtitle builders.
void collect10BitWarnings(std::vector<std::string>& warnings,
                          const std::vector<std::string>& cmd,
                          const std::string& input_pix_fmt);

} // namespace ffmpegpp
