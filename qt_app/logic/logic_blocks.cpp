#include "logic_blocks.hpp"
#include <algorithm>
#include <set>
#include <cmath>
#include <QString>

namespace ffmpegpp::logic {
namespace {
model::Json defaultParams(model::LogicBlockType type) {
    switch (type) {
    case model::LogicBlockType::loop: return {{"countMode", "count"}, {"count", 10}, {"from", 1}, {"to", 10}, {"step", 1}, {"accumulate", false}, {"onError", "stop"}, {"retries", 0}};
    case model::LogicBlockType::selectiveLoop: return {{"countMode", "count"}, {"count", 10}, {"from", 1}, {"to", 10}, {"step", 1}, {"mode", "all"}, {"selections", model::Json::array()}, {"accumulate", false}, {"onError", "stop"}, {"retries", 0}};
    case model::LogicBlockType::group: return {{"count", 1}};
    case model::LogicBlockType::condition: return {{"count", 1}, {"condField", "extension"}, {"condOp", "eq"}, {"condValue", "mp4"}, {"condElse", "skip"}};
    case model::LogicBlockType::unknown: return model::Json::object();
    }
    return model::Json::object();
}
bool isOneOf(const model::Json& value, std::initializer_list<std::string_view> allowed) {
    if (!value.is_string()) return false;
    const auto& s = value.get_ref<const std::string&>();
    return std::find(allowed.begin(), allowed.end(), s) != allowed.end();
}
}
model::LogicBlock LogicBlockController::create(model::LogicBlockType type, std::string id, std::vector<std::string> children, double x, double y, double width, double height, std::string name) {
    std::set<std::string> unique;
    children.erase(std::remove_if(children.begin(), children.end(), [&](const auto& item) { return item.empty() || !unique.insert(item).second; }), children.end());
    return {std::move(id), type, std::move(name), std::move(children), defaultParams(type), x, y, width, height};
}
LogicBlockResult LogicBlockController::setCollapsed(model::LogicBlock& block, bool value) {
    if (block.type == model::LogicBlockType::unknown) return {false, "未知逻辑块不能折叠"};
    block.params["collapsed"] = value; return {};
}
bool LogicBlockController::isCollapsed(const model::LogicBlock& block) { return block.params.contains("collapsed") && block.params.at("collapsed").is_boolean() && block.params.at("collapsed").get<bool>(); }
LogicBlockResult LogicBlockController::addChild(model::LogicBlock& block, std::string_view nodeId) {
    if (nodeId.empty()) return {false, "子节点 ID 不能为空"};
    if (contains(block, nodeId)) return {false, "逻辑块已包含该节点"};
    block.childNodeIds.emplace_back(nodeId); return {};
}
LogicBlockResult LogicBlockController::removeChild(model::LogicBlock& block, std::string_view nodeId) {
    const auto before = block.childNodeIds.size();
    block.childNodeIds.erase(std::remove(block.childNodeIds.begin(), block.childNodeIds.end(), nodeId), block.childNodeIds.end());
    if (before == block.childNodeIds.size()) return {false, "逻辑块不包含该节点"};
    if (block.params.contains("selections") && block.params["selections"].is_array()) {
        auto& selections = block.params["selections"];
        selections.erase(std::remove_if(selections.begin(), selections.end(), [&](const auto& item) { return item.is_object() && item.value("nodeId", std::string{}) == nodeId; }), selections.end());
    }
    return {};
}
bool LogicBlockController::contains(const model::LogicBlock& block, std::string_view nodeId) { return std::find(block.childNodeIds.begin(), block.childNodeIds.end(), nodeId) != block.childNodeIds.end(); }
std::vector<std::string> LogicBlockController::hiddenNodeIds(const model::PipelineGraph& graph) {
    std::vector<std::string> result; std::set<std::string> seen;
    for (const auto& block : graph.logicBlocks) if (isCollapsed(block)) for (const auto& id : block.childNodeIds) if (seen.insert(id).second) result.push_back(id);
    return result;
}
LogicBlockResult LogicBlockController::editParameter(model::LogicBlock& block, std::string_view key, const model::Json& value) {
    if (key.empty()) return {false, "参数名不能为空"};
    if (key == "count" && (!value.is_number_integer() || value < 1 || value > 10000)) return {false, "次数必须在 1 到 10000 之间"};
    if (key == "from" && (!value.is_number_integer() || value < 0 || value > 10000)) return {false, "起始值必须在 0 到 10000 之间"};
    if (key == "to" && (!value.is_number_integer() || value < 0 || value > 10000)) return {false, "结束值必须在 0 到 10000 之间"};
    if (key == "step" && (!value.is_number_integer() || value < 1 || value > 1000)) return {false, "步长必须在 1 到 1000 之间"};
    if (key == "retries" && (!value.is_number_integer() || value < 0 || value > 10)) return {false, "重试次数必须在 0 到 10 之间"};
    if (key == "countMode" && !isOneOf(value, {"fixed", "count", "range"})) return {false, "循环次数模式无效"};
    if (key == "mode" && !isOneOf(value, {"random", "all", "manual"})) return {false, "选择循环模式无效"};
    if (key == "onError" && !isOneOf(value, {"stop", "continue"})) return {false, "失败处理方式无效"};
    if (key == "condField" && !isOneOf(value, {"extension", "filename", "fileSize", "inputPath", "parentDir"})) return {false, "条件字段无效"};
    if (key == "condOp" && !isOneOf(value, {"eq", "ne", "contains", "startsWith", "endsWith", "gt", "lt", "ge", "le"})) return {false, "条件比较方式无效"};
    if (key == "condElse" && !isOneOf(value, {"skip", "stop"})) return {false, "条件不满足行为无效"};
    if (key == "accumulate" && !value.is_boolean()) return {false, "链式累积必须为布尔值"};
    if (key == "condValue" && !value.is_string()) return {false, "条件目标值必须为文本"};
    if (key == "collapsed" && !value.is_boolean()) return {false, "折叠状态必须为布尔值"};
    if (key == "selections") {
        if (!value.is_array()) return {false, "手动选择列表格式无效"};
        std::set<std::string> selected;
        for (const auto& item : value) {
            if (!item.is_object() || !item.contains("nodeId") || !item["nodeId"].is_string()) return {false, "手动选择必须包含节点 ID"};
            const auto id = item["nodeId"].get<std::string>();
            if (!contains(block, id) || !selected.insert(id).second) return {false, "手动选择必须为不重复的块内成员"};
        }
    }
    block.params[std::string(key)] = model::PipelineNode::deepCopyJson(value);
    return {};
}
LogicBlockResult LogicBlockController::validate(const model::LogicBlock& block) {
    if (block.id.empty()) return {false, "逻辑块 ID 不能为空"};
    if (block.type == model::LogicBlockType::unknown) return {false, "未知逻辑块不能执行"};
    std::set<std::string> seen;
    for (const auto& child : block.childNodeIds) if (child.empty() || !seen.insert(child).second) return {false, "逻辑块子节点不能重复或为空"};
    if (!std::isfinite(block.x) || !std::isfinite(block.y) || !std::isfinite(block.width) || !std::isfinite(block.height) || !(block.width > 0 && block.height > 0)) return {false, "逻辑块位置尺寸必须为有限值，尺寸必须为正数"};
    if (!block.params.is_object()) return {false, "逻辑块参数必须为对象"};
    auto checked = block.deepCopy();
    for (const auto& [key, value] : block.params.items()) {
        if (const auto result = editParameter(checked, key, value); !result) return result;
    }
    return {};
}
LogicBlockResult LogicBlockController::validateMembers(const model::PipelineGraph& graph, const model::LogicBlock& block) {
    if (const auto result = validate(block); !result) return result;
    if (block.childNodeIds.empty()) return {false, "请先选择处理节点，逻辑块不能为空"};
    for (const auto& id : block.childNodeIds) {
        const auto node = std::find_if(graph.nodes.begin(), graph.nodes.end(), [&](const auto& n) { return n.id == id; });
        if (node == graph.nodes.end()) return {false, "逻辑块成员节点不存在：" + id};
        if (node->isGate() || node->type == model::PipelineStepType::start || node->type == model::PipelineStepType::output || node->type == model::PipelineStepType::unknown) return {false, "逻辑块只能包含处理节点：" + id};
        for (const auto& existing : graph.logicBlocks) if (existing.id != block.id && contains(existing, id)) return {false, "节点已属于其他逻辑块：" + id};
    }
    return {};
}
LogicBlockResult LogicBlockController::createInGraph(model::PipelineGraph& graph, const model::LogicBlock& block) {
    if (std::any_of(graph.logicBlocks.begin(), graph.logicBlocks.end(), [&](const auto& b) { return b.id == block.id; })) return {false, "逻辑块 ID 已存在"};
    if (const auto result = validateMembers(graph, block); !result) return result;
    graph.logicBlocks.push_back(block.deepCopy());
    return {};
}
LogicBlockResult LogicBlockController::replaceInGraph(model::PipelineGraph& graph, const model::LogicBlock& block) {
    const auto found = std::find_if(graph.logicBlocks.begin(), graph.logicBlocks.end(), [&](const auto& b) { return b.id == block.id; });
    if (found == graph.logicBlocks.end()) return {false, "逻辑块不存在"};
    if (const auto result = validateMembers(graph, block); !result) return result;
    *found = block.deepCopy();
    return {};
}
LogicBlockResult LogicBlockController::moveInGraph(model::PipelineGraph& graph, std::string_view id, double dx, double dy) {
    auto moved = graph.deepCopy();
    const auto block = std::find_if(moved.logicBlocks.begin(), moved.logicBlocks.end(), [&](const auto& b) { return b.id == id; });
    if (block == moved.logicBlocks.end()) return {false, "逻辑块不存在"};
    if (const auto result = validateMembers(graph, *block); !result) return result;
    block->x += dx; block->y += dy;
    if (!std::isfinite(block->x) || !std::isfinite(block->y)) return {false, "移动位置必须为有限值"};
    for (auto& node : moved.nodes) if (contains(*block, node.id)) {
        node.x += dx; node.y += dy;
        if (!std::isfinite(node.x) || !std::isfinite(node.y)) return {false, "移动位置必须为有限值"};
    }
    graph = std::move(moved);
    return {};
}
LogicBlockResult LogicBlockController::removeFromGraph(model::PipelineGraph& graph, std::string_view id) {
    const auto before = graph.logicBlocks.size();
    std::erase_if(graph.logicBlocks, [&](const auto& b) { return b.id == id; });
    return before == graph.logicBlocks.size() ? LogicBlockResult{false, "逻辑块不存在"} : LogicBlockResult{};
}
int LogicBlockController::effectiveCount(const model::LogicBlock& block) {
    if (block.type != model::LogicBlockType::loop && block.type != model::LogicBlockType::selectiveLoop) return 1;
    if (!validate(block)) return 1;
    if (block.params.value("countMode", std::string("count")) == "range") {
        const int from = block.params.value("from", 1), to = block.params.value("to", 10), step = block.params.value("step", 1);
        return to < from ? 1 : std::clamp((to - from) / step + 1, 1, 10000);
    }
    return block.params.value("count", 10);
}
int LogicBlockController::iterationNumber(const model::LogicBlock& block, int index) {
    index = std::clamp(index, 0, effectiveCount(block) - 1);
    return block.params.value("countMode", std::string("count")) == "range" && validate(block)
        ? block.params.value("from", 1) + index * block.params.value("step", 1) : index + 1;
}
std::vector<std::string> LogicBlockController::selectedNodeIds(const model::LogicBlock& block) {
    if (!validate(block)) return {};
    if (block.type != model::LogicBlockType::selectiveLoop || block.params.value("mode", std::string("all")) != "manual" || !block.params.contains("selections") || block.params["selections"].empty()) return block.childNodeIds;
    std::vector<std::string> result;
    for (const auto& selection : block.params["selections"]) result.push_back(selection["nodeId"].get<std::string>());
    return result;
}
ConditionPreview LogicBlockController::evaluateCondition(const model::LogicBlock& block, const SourceFileMetadata& source) {
    if (block.type != model::LogicBlockType::condition) return {std::nullopt, "仅条件块可预览源文件条件"};
    if (const auto result = validate(block); !result) return {std::nullopt, result.reason};
    const auto field = block.params.value("condField", std::string("extension"));
    const auto op = block.params.value("condOp", std::string("eq"));
    auto path = QString::fromStdString(source.inputPath); path.replace('\\', '/');
    const auto name = path.section('/', -1);
    QString actual;
    if (field == "extension") actual = name.contains('.') ? name.section('.', -1) : QString{};
    else if (field == "filename") actual = name;
    else if (field == "fileSize") actual = QString::number(static_cast<qulonglong>(source.fileSize));
    else if (field == "inputPath") actual = QString::fromStdString(source.inputPath);
    else if (field == "parentDir") actual = path.contains('/') ? path.left(path.lastIndexOf('/')).section('/', -1) : QString{};
    const auto expected = QString::fromStdString(block.params.value("condValue", std::string{})).trimmed();
    bool match = false;
    if (op == "gt" || op == "lt" || op == "ge" || op == "le") {
        bool aOk = false, bOk = false;
        const double a = actual.toDouble(&aOk), b = expected.toDouble(&bOk);
        if (aOk && bOk && std::isfinite(a) && std::isfinite(b)) match = op == "gt" ? a > b : op == "lt" ? a < b : op == "ge" ? a >= b : a <= b;
    } else if (op == "eq") match = actual.compare(expected, Qt::CaseInsensitive) == 0;
    else if (op == "ne") match = actual.compare(expected, Qt::CaseInsensitive) != 0;
    else if (op == "contains") match = actual.contains(expected, Qt::CaseInsensitive);
    else if (op == "startsWith") match = actual.startsWith(expected, Qt::CaseInsensitive);
    else if (op == "endsWith") match = actual.endsWith(expected, Qt::CaseInsensitive);
    return {match, "源文件条件设计预览（不代表任务执行结果）"};
}
std::string LogicBlockController::chineseName(model::LogicBlockType type) {
    switch (type) { case model::LogicBlockType::loop: return "循环"; case model::LogicBlockType::selectiveLoop: return "选择性循环"; case model::LogicBlockType::group: return "分组"; case model::LogicBlockType::condition: return "条件"; case model::LogicBlockType::unknown: return "未知逻辑块"; }
    return "未知逻辑块";
}
} // namespace ffmpegpp::logic
