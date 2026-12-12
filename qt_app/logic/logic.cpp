#include "logic.hpp"
#include <algorithm>
#include <set>
#include <regex>
#include <vector>

namespace ffmpegpp::logic {
namespace {
const model::PipelineNode* nodeById(const model::PipelineGraph& g, std::string_view id) {
    const auto it = std::find_if(g.nodes.begin(), g.nodes.end(), [id](const auto& n) { return n.id == id; });
    return it == g.nodes.end() ? nullptr : &*it;
}
bool untypedStart(const model::PipelineNode& n) {
    return n.type == model::PipelineStepType::start &&
        (!n.params.contains("file_media_type") || !n.params.at("file_media_type").is_string());
}
bool knownGate(const model::PipelineNode& n) {
    return n.isGate() && n.gateType && model::logicGateFromName(*n.gateType).has_value();
}
std::string pluginCategory(const model::PipelineNode& n) {
    if (n.isGate()) return "control";
    if (n.type == model::PipelineStepType::start) return "source";
    if (n.type == model::PipelineStepType::output) return "output";
    if (n.type == model::PipelineStepType::plugin && n.params.contains("_plugin")) {
        const auto& env = n.params.at("_plugin");
        if (env.contains("snapshot") && env.at("snapshot").is_object()) return env.at("snapshot").value("category", std::string("transform"));
    }
    return "transform";
}
bool selectorMatches(const model::Json& selector, const model::PipelineNode& peer) {
    if (!selector.is_object()) return false;
    if (selector.contains("builtin_type") && selector.at("builtin_type").is_string()) {
        return !peer.isGate() && peer.type != model::PipelineStepType::plugin && peer.type != model::PipelineStepType::unknown && model::pipelineTypeName(peer.type) == selector.at("builtin_type").get<std::string>();
    }
    if (selector.contains("plugin_id") && selector.contains("node_id") && selector.at("plugin_id").is_string() && selector.at("node_id").is_string()) {
        if (peer.type != model::PipelineStepType::plugin || !peer.params.contains("_plugin") || !peer.params.at("_plugin").is_object()) return false;
        const auto& env = peer.params.at("_plugin");
        return env.contains("id") && env.contains("node") && env.at("id").is_string() && env.at("node").is_string() && env.at("id").get<std::string>() == selector.at("plugin_id").get<std::string>() && env.at("node").get<std::string>() == selector.at("node_id").get<std::string>();
    }
    return selector.contains("category") && selector.at("category").is_string() && selector.at("category").get<std::string>() == pluginCategory(peer);
}
bool pluginDenied(const model::PipelineNode& owner, const model::PipelineNode& peer, std::string_view direction) {
    if (owner.type != model::PipelineStepType::plugin || !owner.params.is_object() || !owner.params.contains("_plugin") || !owner.params.at("_plugin").is_object()) return false;
    const auto& env = owner.params.at("_plugin");
    if (!env.contains("snapshot") || !env.at("snapshot").is_object()) return false;
    const auto& snapshot = env.at("snapshot");
    if (!snapshot.contains("connection_rules") || !snapshot.at("connection_rules").is_object()) return false;
    const auto& rules = snapshot.at("connection_rules");
    if (!rules.contains(direction) || !rules.at(direction).is_object()) return false;
    const auto& side = rules.at(direction);
    if (!side.contains("deny") || !side.at("deny").is_array()) return false;
    return std::any_of(side.at("deny").begin(), side.at("deny").end(), [&](const auto& selector) { return selectorMatches(selector, peer); });
}
bool validPluginVersion(const model::Json& value) {
    if (!value.is_string()) return false;
    const auto& version = value.get_ref<const std::string&>();
    if (version.size() > 256) return false;
    // Same semantic-version grammar as the host manifest validator, including prerelease zeros.
    static const std::regex pattern(R"(^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$)");
    std::smatch match;
    if (!std::regex_match(version, match, pattern)) return false;
    const auto prerelease = match[5].str();
    for (std::size_t begin = 0; begin < prerelease.size();) {
        const auto end = prerelease.find('.', begin);
        const auto identifier = prerelease.substr(begin, end == std::string::npos ? end : end - begin);
        if (identifier.size() > 1 && identifier.front() == '0' &&
            identifier.find_first_not_of("0123456789") == std::string::npos) return false;
        if (end == std::string::npos) break;
        begin = end + 1;
    }
    return true;
}
bool compatiblePlugin(const model::Json& envelope, const model::Json& definition) {
    const auto hasVersions = [](const auto& metadata) {
        return metadata.is_object() && metadata.contains("version") && metadata.at("version").is_string() &&
            metadata.contains("schema_version") && metadata.at("schema_version").is_number_integer() &&
            metadata.at("schema_version") > 0;
    };
    return hasVersions(envelope) && hasVersions(definition) &&
        envelope.at("version") == definition.at("version") &&
        envelope.at("schema_version") == definition.at("schema_version") &&
        validPluginVersion(definition.at("version"));
}
bool mediaIntersect(const std::set<model::MediaType>& a, const std::set<model::MediaType>& b) {
    for (const auto type : a) if (b.contains(type)) return true;
    return false;
}
}
std::string ConnectionPolicy::chineseReason(ConnectionErrorCode code, std::string_view from, std::string_view to) {
    switch (code) {
    case ConnectionErrorCode::none: return {};
    case ConnectionErrorCode::endpointNotFound: return "连线端点不存在，请先确认源节点和目标节点";
    case ConnectionErrorCode::selfConnection: return "不能连接节点自身（禁止自连）";
    case ConnectionErrorCode::unknownKind: return "未知连线类型，仅支持数据线或控制线";
    case ConnectionErrorCode::unknownNodeType: return "节点类型未知，不能执行连线";
    case ConnectionErrorCode::unknownGateType: return "逻辑门类型缺失或未知，不能连接";
    case ConnectionErrorCode::namedPortUnsupported: return "暂不支持具名端口连线，请使用默认端口";
    case ConnectionErrorCode::invalidDataPort: return "数据线必须从媒体输出端连接到媒体输入端";
    case ConnectionErrorCode::invalidControlPort: return "控制线必须从状态或逻辑输出端连接到使能或逻辑输入端";
    case ConnectionErrorCode::duplicateConnection: return "重复连线已存在：" + std::string(from) + " → " + std::string(to);
    case ConnectionErrorCode::mediaMismatch: return "媒体类型不匹配：源输出不能连接到目标输入";
    case ConnectionErrorCode::singleInputFull: return "普通媒体节点只允许一条数据输入，不能形成菱形合并";
    case ConnectionErrorCode::gateInputsFull: return "逻辑门输入端已满，不能再接控制线";
    case ConnectionErrorCode::pluginUnavailable: return "插件未在当前启用目录中，或插件版本/schema版本缺失、无效或不兼容，不能连接（显示快照不提供执行资格）";
    case ConnectionErrorCode::pluginRestriction: return "插件节点连接规则拒绝了该上下游组合";
    case ConnectionErrorCode::cycle: return "该连线会形成环路，已拒绝";
    case ConnectionErrorCode::incompatibleBranches: return "未定型源节点不能连接到不兼容的媒体分支";
    }
    return "连线被拒绝";
}
ConnectionResult ConnectionPolicy::metadataError(const model::Connection& c) {
    if (c.fromPort || c.toPort) return {ConnectionErrorCode::namedPortUnsupported, chineseReason(ConnectionErrorCode::namedPortUnsupported)};
    if (c.kind != "data" && c.kind != "control") return {ConnectionErrorCode::unknownKind, chineseReason(ConnectionErrorCode::unknownKind)};
    return {};
}
std::optional<model::MediaType> ConnectionPolicy::inferredSourceType(const model::PipelineGraph&, const model::PipelineNode& source, const model::PipelineNode& target) {
    if (!untypedStart(source)) return source.outputType();
    const auto accepted = target.inputTypes();
    return accepted.size() == 1 ? std::optional<model::MediaType>(*accepted.begin()) : std::nullopt;
}
bool ConnectionPolicy::wouldCycle(const model::PipelineGraph& graph, std::string_view from, std::string_view to) {
    std::vector<std::string> pending{std::string(to)};
    std::set<std::string> seen;
    while (!pending.empty()) {
        auto id = std::move(pending.back()); pending.pop_back();
        if (id == from) return true;
        if (!seen.insert(id).second) continue;
        for (const auto& edge : graph.connections) if (edge.fromNodeId == id) pending.push_back(edge.toNodeId);
    }
    return false;
}
ConnectionResult ConnectionPolicy::validate(const model::PipelineGraph& savedGraph, const ConnectionRequest& request, const PluginCatalog& catalog) {
    auto graph = savedGraph.deepCopy();
    for (auto& node : graph.nodes) {
        if (node.type != model::PipelineStepType::plugin) continue;
        if (!node.params.is_object()) node.params = model::Json::object();
        auto& env = node.params["_plugin"];
        const auto entry = std::find_if(catalog.begin(), catalog.end(), [&](const auto& item) {
            return !item.pluginId.empty() && !item.nodeId.empty() && env.is_object() && env.contains("id") && env["id"].is_string() && env.contains("node") && env["node"].is_string() && env["id"].get<std::string>() == item.pluginId && env["node"].get<std::string>() == item.nodeId;
        });
        const bool available = entry != catalog.end() && compatiblePlugin(env, entry->definition);
        if (!available && (node.id == request.fromNodeId || node.id == request.toNodeId))
            return {ConnectionErrorCode::pluginUnavailable, chineseReason(ConnectionErrorCode::pluginUnavailable)};
        if (!env.is_object()) env = model::Json::object();
        env["snapshot"] = available ? entry->definition : model::Json::object();
    }
    const auto* from = nodeById(graph, request.fromNodeId);
    const auto* to = nodeById(graph, request.toNodeId);
    if (!from || !to) return {ConnectionErrorCode::endpointNotFound, chineseReason(ConnectionErrorCode::endpointNotFound, request.fromNodeId, request.toNodeId)};
    if (from->id == to->id) return {ConnectionErrorCode::selfConnection, chineseReason(ConnectionErrorCode::selfConnection)};
    if (request.kind != "data" && request.kind != "control") return {ConnectionErrorCode::unknownKind, chineseReason(ConnectionErrorCode::unknownKind)};
    if (request.fromPort || request.toPort) return {ConnectionErrorCode::namedPortUnsupported, chineseReason(ConnectionErrorCode::namedPortUnsupported)};
    if (from->type == model::PipelineStepType::unknown || to->type == model::PipelineStepType::unknown) return {ConnectionErrorCode::unknownNodeType, chineseReason(ConnectionErrorCode::unknownNodeType)};
    if ((from->isGate() && !knownGate(*from)) || (to->isGate() && !knownGate(*to))) return {ConnectionErrorCode::unknownGateType, chineseReason(ConnectionErrorCode::unknownGateType)};
    if (pluginDenied(*from, *to, "downstream") || pluginDenied(*to, *from, "upstream")) return {ConnectionErrorCode::pluginRestriction, chineseReason(ConnectionErrorCode::pluginRestriction)};
    if (std::any_of(graph.connections.begin(), graph.connections.end(), [&](const auto& e) { return e.fromNodeId == from->id && e.toNodeId == to->id && e.kind == request.kind; })) return {ConnectionErrorCode::duplicateConnection, chineseReason(ConnectionErrorCode::duplicateConnection, from->id, to->id)};
    if (request.kind == "data") {
        if (from->isGate() || to->isGate() || !from->hasOutput() || !to->hasInput()) return {ConnectionErrorCode::invalidDataPort, chineseReason(ConnectionErrorCode::invalidDataPort)};
        if ((from->isGenericMedia() && !from->mediaKind()) || (to->isGenericMedia() && !to->mediaKind()))
            return {ConnectionErrorCode::mediaMismatch, "请先选择通用节点的媒体类型，再连接数据线"};
        const auto output = inferredSourceType(graph, *from, *to);
        const auto accepted = to->inputTypes();
        if (output && !accepted.empty() && !accepted.contains(*output)) return {ConnectionErrorCode::mediaMismatch, chineseReason(ConnectionErrorCode::mediaMismatch)};
        if (untypedStart(*from)) {
            for (const auto& edge : graph.connections) if (edge.fromNodeId == from->id && edge.kind == "data") {
                const auto* existing = nodeById(graph, edge.toNodeId);
                if (existing && !existing->inputTypes().empty() && !accepted.empty() && !mediaIntersect(existing->inputTypes(), accepted)) return {ConnectionErrorCode::incompatibleBranches, chineseReason(ConnectionErrorCode::incompatibleBranches)};
            }
        }
        if (std::any_of(graph.connections.begin(), graph.connections.end(), [&](const auto& e) { return e.toNodeId == to->id && e.kind == "data"; })) return {ConnectionErrorCode::singleInputFull, chineseReason(ConnectionErrorCode::singleInputFull)};
    } else {
        const bool sourceOk = from->isGate() ? from->hasGateOutput() : from->hasControlOutput();
        const bool targetOk = to->isGate() ? to->hasGateInput() : to->hasControlInput();
        if (!sourceOk || !targetOk) return {ConnectionErrorCode::invalidControlPort, chineseReason(ConnectionErrorCode::invalidControlPort)};
        if (to->isGate()) {
            const auto gate = model::logicGateFromName(*to->gateType);
            const int capacity = gate ? model::logicGateInputCount(*gate) : 0;
            const auto used = std::count_if(graph.connections.begin(), graph.connections.end(), [&](const auto& e) { return e.toNodeId == to->id && e.kind == "control"; });
            if (used >= capacity) return {ConnectionErrorCode::gateInputsFull, chineseReason(ConnectionErrorCode::gateInputsFull)};
        }
    }
    if (wouldCycle(graph, from->id, to->id)) return {ConnectionErrorCode::cycle, chineseReason(ConnectionErrorCode::cycle)};
    return {};
}
ProposedConnection ConnectionPolicy::propose(const model::PipelineGraph& graph, const ConnectionRequest& request, std::string connectionId, const PluginCatalog& catalog) {
    auto result = validate(graph, request, catalog);
    if (!result) return {std::move(result), std::nullopt};
    return {std::move(result), model::Connection(std::move(connectionId), request.fromNodeId, request.toNodeId, request.kind)};
}
std::optional<bool> mergeControlOr(const std::vector<std::optional<bool>>& values) {
    bool unknown = false;
    for (const auto value : values) { if (value && *value) return true; if (!value) unknown = true; }
    return unknown ? std::nullopt : std::optional<bool>(false);
}
bool effectiveControlEnable(const std::vector<std::optional<bool>>& values) { if (values.empty()) return true; const auto value = mergeControlOr(values); return !value || *value; }
bool statusOutput(const model::PipelineNode& node) { return node.hasControlOutput(); }
} // namespace ffmpegpp::logic
