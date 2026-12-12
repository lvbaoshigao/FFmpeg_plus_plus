#pragma once
#include "model.hpp"
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace ffmpegpp::logic {
struct LogicBlockResult { bool ok = true; std::string reason; explicit operator bool() const { return ok; } };
// Original task source metadata, never an upstream temporary output or decoded frame.
struct SourceFileMetadata { std::string inputPath; std::uintmax_t fileSize = 0; };
struct ConditionPreview { std::optional<bool> matches; std::string reason; };
class LogicBlockController final {
public:
    [[nodiscard]] static model::LogicBlock create(model::LogicBlockType, std::string id, std::vector<std::string> children = {}, double x = 0, double y = 0, double width = 200, double height = 100, std::string name = {});
    [[nodiscard]] static LogicBlockResult createInGraph(model::PipelineGraph&, const model::LogicBlock&);
    [[nodiscard]] static LogicBlockResult replaceInGraph(model::PipelineGraph&, const model::LogicBlock&);
    [[nodiscard]] static LogicBlockResult moveInGraph(model::PipelineGraph&, std::string_view id, double dx, double dy);
    [[nodiscard]] static LogicBlockResult removeFromGraph(model::PipelineGraph&, std::string_view id);
    [[nodiscard]] static LogicBlockResult validateMembers(const model::PipelineGraph&, const model::LogicBlock&);
    [[nodiscard]] static LogicBlockResult setCollapsed(model::LogicBlock&, bool);
    [[nodiscard]] static bool isCollapsed(const model::LogicBlock&);
    [[nodiscard]] static LogicBlockResult addChild(model::LogicBlock&, std::string_view);
    [[nodiscard]] static LogicBlockResult removeChild(model::LogicBlock&, std::string_view);
    [[nodiscard]] static bool contains(const model::LogicBlock&, std::string_view);
    [[nodiscard]] static std::vector<std::string> hiddenNodeIds(const model::PipelineGraph&);
    [[nodiscard]] static LogicBlockResult editParameter(model::LogicBlock&, std::string_view, const model::Json&);
    [[nodiscard]] static LogicBlockResult validate(const model::LogicBlock&);
    [[nodiscard]] static int effectiveCount(const model::LogicBlock&);
    [[nodiscard]] static int iterationNumber(const model::LogicBlock&, int zeroBasedIndex);
    [[nodiscard]] static std::vector<std::string> selectedNodeIds(const model::LogicBlock&);
    [[nodiscard]] static ConditionPreview evaluateCondition(const model::LogicBlock&, const SourceFileMetadata&);
    [[nodiscard]] static std::string chineseName(model::LogicBlockType);
};
} // namespace ffmpegpp::logic
