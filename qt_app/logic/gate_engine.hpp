#pragma once
#include "logic.hpp"
#include <string>
#include <string_view>
#include <vector>
namespace ffmpegpp::logic {
enum class LogicValue { falseValue, trueValue, unknown };
struct GateDescriptor { model::LogicGateType type; std::string name; std::string chineseName; int inputCount; };
class LogicGateEngine final { public: [[nodiscard]] static const std::vector<GateDescriptor>& descriptors(); [[nodiscard]] static const GateDescriptor* descriptor(std::string_view); [[nodiscard]] static model::PipelineNode createNode(std::string id, model::LogicGateType type, double x = 0, double y = 0, model::Json params = model::Json::object()); [[nodiscard]] static LogicValue evaluate(const model::PipelineGraph&, std::string_view); [[nodiscard]] static LogicValue evaluate(const model::PipelineGraph&, const model::PipelineNode&); [[nodiscard]] static LogicValue evaluateGate(model::LogicGateType, const std::vector<LogicValue>&); [[nodiscard]] static std::string symbol(model::LogicGateType); };
} // namespace ffmpegpp::logic
