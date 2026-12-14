#pragma once

#include <filesystem>
#include <string>

namespace ffmpegpp {

// Strip APP metadata and comments from one staged JPEG without re-encoding.
// Keeps JFIF APP0 and Adobe APP14. On failure the staged file is untouched.
[[nodiscard]] bool stripJpegMetadata(const std::filesystem::path& stagedPath, std::string& error);

} // namespace ffmpegpp
