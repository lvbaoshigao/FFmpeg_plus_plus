#pragma once

#include "model.hpp"
#include <QString>

namespace ffmpegpp::app::task_detail {
// Resolve a validated image operation only when its actual input is available.
[[nodiscard]] QString imageFilter(model::PipelineStepType type, const model::Json& options,
                                  int width = 0, int height = 0);
} // namespace ffmpegpp::app::task_detail
