#pragma once

#include "fppx2.h"
#include "fppx3_format.h"

namespace ffmpegpp {

Fppx2Result fppx3Export(const json& params);
Fppx2Result fppx3Import(const std::string& path, bool force,
                        const std::string& password = std::string());

} // namespace ffmpegpp
