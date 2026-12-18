#pragma once

#include <string>

namespace ffmpegpp {

// Choose the software-frame format accepted by the selected encoder.
std::string resolvePixFmt(const std::string& encoder, const std::string& codec_key,
                          const std::string& input_pix_fmt);
bool supportsPixFmt(const std::string& encoder, const std::string& pix_fmt);

} // namespace ffmpegpp
