#include "gate_engine.hpp"
#include <algorithm>
#include <functional>
#include <unordered_map>
#include <unordered_set>

namespace ffmpegpp::logic {
namespace {
using GT = model::LogicGateType;
const std::vector<GateDescriptor> kDescriptors = {
    {GT::and_, "and", "与", 2}, {GT::or_, "or", "或", 2}, {GT::not_, "not", "非", 1},
    {GT::nand_, "nand", "与非", 2}, {GT::nor_, "nor", "或非", 2}, {GT::xor_, "xor", "异或", 2},
    {GT::xnor_, "xnor", "同或", 2}, {GT::const1, "const1", "恒 1", 0}, {GT::const0, "const0", "恒 0", 0},
    {GT::timeTrigger, "timeTrigger", "时间触发器", 0}, {GT::random, "random", "随机门", 0},
    {GT::filenameMatch, "filenameMatch", "文件名匹配", 0}, {GT::extensionMatch, "extensionMatch", "文本后缀匹配", 0}
};
LogicValue invert(LogicValue value) { return value == LogicValue::unknown ? value : value == LogicValue::trueValue ? LogicValue::falseValue : LogicValue::trueValue; }
}
const std::vector<GateDescriptor>& LogicGateEngine::descriptors() { return kDescriptors; }
const GateDescriptor* LogicGateEngine::descriptor(std::string_view name) { const auto it = std::find_if(kDescriptors.begin(), kDescriptors.end(), [name](const auto& item) { return item.name == name; }); return it == kDescriptors.end() ? nullptr : &*it; }
model::PipelineNode LogicGateEngine::createNode(std::string id, model::LogicGateType type, double x, double y, model::Json params) {
    const auto it = std::find_if(kDescriptors.begin(), kDescriptors.end(), [type](const auto& item) { return item.type == type; });
    if (it == kDescriptors.end()) return {std::move(id), model::PipelineStepType::unknown};
    return {std::move(id), model::PipelineStepType::start, std::move(params), x, y, it->name};
}
LogicValue LogicGateEngine::evaluateGate(model::LogicGateType gate, const std::vector<LogicValue>& values) {
    if (gate == GT::const1) return LogicValue::trueValue;
    if (gate == GT::const0) return LogicValue::falseValue;
    if (gate == GT::not_) return values.empty() ? LogicValue::unknown : invert(values.front());
    if (values.empty()) return LogicValue::unknown;
    const bool unknown = std::find(values.begin(), values.end(), LogicValue::unknown) != values.end();
    const bool anyTrue = std::find(values.begin(), values.end(), LogicValue::trueValue) != values.end();
    const bool anyFalse = std::find(values.begin(), values.end(), LogicValue::falseValue) != values.end();
    switch (gate) {
    case GT::and_: return anyFalse ? LogicValue::falseValue : unknown ? LogicValue::unknown : LogicValue::trueValue;
    case GT::nand_: return anyFalse ? LogicValue::trueValue : unknown ? LogicValue::unknown : LogicValue::falseValue;
    case GT::or_: return anyTrue ? LogicValue::trueValue : unknown ? LogicValue::unknown : LogicValue::falseValue;
    case GT::nor_: return anyTrue ? LogicValue::falseValue : unknown ? LogicValue::unknown : LogicValue::trueValue;
    case GT::xor_: case GT::xnor_: {
        if (unknown) return LogicValue::unknown;
        const bool odd = std::count(values.begin(), values.end(), LogicValue::trueValue) % 2 == 1;
        return (gate == GT::xor_) == odd ? LogicValue::trueValue : LogicValue::falseValue;
    }
    default: return LogicValue::unknown;
    }
}
LogicValue LogicGateEngine::evaluate(const model::PipelineGraph& graph, std::string_view id) {
    const auto it = std::find_if(graph.nodes.begin(), graph.nodes.end(), [id](const auto& n) { return n.id == id; });
    return it == graph.nodes.end() ? LogicValue::unknown : evaluate(graph, *it);
}
// Design probe only: dynamic gates stay unknown; this is never task execution status.
LogicValue LogicGateEngine::evaluate(const model::PipelineGraph& graph, const model::PipelineNode& gate) {
    std::unordered_set<std::string_view> visiting;
    std::unordered_map<std::string_view, LogicValue> memo;
    std::size_t backEdges = 0;
    std::function<LogicValue(const model::PipelineNode&)> recurse = [&](const auto& current) -> LogicValue {
        if (!current.isGate()) return current.hasControlOutput() ? LogicValue::trueValue : LogicValue::unknown;
        if (const auto it = memo.find(current.id); it != memo.end()) return it->second;
        const auto type = current.gateType ? model::logicGateFromName(*current.gateType) : std::nullopt;
        if (!type) return LogicValue::unknown;
        if (!visiting.insert(current.id).second) {
            ++backEdges;
            return LogicValue::unknown;
        }
        const auto before = backEdges;
        std::vector<LogicValue> values;
        for (const auto& edge : graph.connections) if (edge.toNodeId == current.id && edge.kind == "control") {
            const auto source = std::find_if(graph.nodes.begin(), graph.nodes.end(), [&](const auto& n) { return n.id == edge.fromNodeId; });
            values.push_back(source == graph.nodes.end() ? LogicValue::unknown : recurse(*source));
        }
        const auto result = evaluateGate(*type, values);
        visiting.erase(current.id);
        // A cycle cutoff depends on the current path. Cache only path-independent results.
        if (before == backEdges) memo.emplace(current.id, result);
        return result;
    };
    return recurse(gate);
}
std::string LogicGateEngine::symbol(model::LogicGateType gate) { switch (gate) { case GT::and_: return "&"; case GT::or_: return "≥1"; case GT::not_: return "1"; case GT::nand_: return "&"; case GT::nor_: return "≥1"; case GT::xor_: return "=1"; case GT::xnor_: return "="; case GT::const1: return "1"; case GT::const0: return "0"; case GT::timeTrigger: return "时"; case GT::random: return "%"; case GT::filenameMatch: return "A*"; case GT::extensionMatch: return "END"; } return "?"; }
} // namespace ffmpegpp::logic
