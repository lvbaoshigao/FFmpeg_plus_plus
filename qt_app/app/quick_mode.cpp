#include <QCoreApplication>
#include "quick_mode.h"

#include "editor_workspace.h"
#include "node_form_schema.h"

#include <QApplication>
#include <QFile>
#include <QSaveFile>
#include <QSettings>
#include <QUuid>

#include <algorithm>
#include <cmath>
#include <map>
#include <limits>
#include <set>
#include <stdexcept>
#include <utility>

namespace ffmpegpp::app {
namespace {
using J = model::Json;
using T = model::PipelineStepType;
using M = model::MediaType;
constexpr auto sequenceExtension = "_ffmpegpp_quick_sequence_v1";
constexpr qint64 maximumFileBytes = 16 * 1024 * 1024;
QString text(const std::string& value) { return QString::fromStdString(value); }
std::string uid() { return QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString(); }
void errorTo(QString* out, const QString& error) { if (out) *out = error; }
QuickSequenceResult failed(const QString& error) { return {std::nullopt, {error}}; }
bool processingNode(const model::PipelineNode& node) {
    return !node.isGate() && node.type != T::start && node.type != T::output &&
        node.type != T::unknown && node.type != T::concatMedia && node.type != T::plugin &&
        widgets::NodeFormSchema::hasForm(node.type);
}
bool accepts(const model::PipelineNode& node, M media) {
    if (!processingNode(node) || !node.params.is_object()) return false;
    if (node.isGenericMedia()) {
        const auto& kinds = model::PipelineNode::genericSupportedKinds().at(node.type);
        if (std::ranges::find(kinds, media) == kinds.end()) return false;
    }
    return node.inputTypes().contains(media) && node.outputType().has_value();
}
bool frameSet(const model::PipelineNode& node) {
    const auto mode = node.params.find("extract_mode");
    return node.type == T::frame && mode != node.params.end() && *mode != "single";
}
QString label(const model::PipelineNode& node) {
    const auto custom = node.params.find("node_name");
    if (custom != node.params.end() && custom->is_string() && !custom->get_ref<const std::string&>().empty())
        return text(custom->get<std::string>());
    const auto* descriptor = model::NodeCatalog::find(node.type);
    return descriptor ? text(descriptor->label) : text(model::pipelineTypeName(node.type));
}
M sourceMedia(const model::PipelineNode& source, const model::PipelineGraph& graph) {
    const auto media = source.params.find("file_media_type");
    if (media != source.params.end() && media->is_string())
        if (const auto kind = model::mediaTypeFromName(media->get<std::string>())) return *kind;
    for (const auto* key : {"source_path", "filepath"}) {
        const auto path = source.params.find(key);
        if (path != source.params.end() && path->is_string() && !path->get_ref<const std::string&>().empty())
            return model::detectMediaType(path->get<std::string>());
    }
    for (const auto& edge : graph.connections) if (edge.fromNodeId == source.id) {
        const auto next = std::ranges::find_if(graph.nodes, [&](const auto& node) { return node.id == edge.toNodeId; });
        if (next != graph.nodes.end() && next->inputTypes().size() == 1) return *next->inputTypes().begin();
    }
    return M::video;
}
widgets::SourceMediaMetadata sourceMetadata(const model::PipelineNode& source) {
    widgets::SourceMediaMetadata result;
    const auto data = source.params.find("source_metadata");
    if (data == source.params.end() || !data->is_object()) return result;
    if (data->contains("duration") && (*data)["duration"].is_number()) {
        const auto value = (*data)["duration"].get<double>();
        if (std::isfinite(value) && value >= 0) result.durationSeconds = value;
    }
    for (const auto* key : {"width", "height"}) if (data->contains(key) && (*data)[key].is_number_integer()) {
        const auto value = (*data)[key].get<std::int64_t>();
        if (value > 0 && value <= 1000000) {
            if (std::string_view(key) == "width") result.width = static_cast<int>(value);
            else result.height = static_cast<int>(value);
        }
    }
    if (data->contains("frame_count") && (*data)["frame_count"].is_number_integer() && (*data)["frame_count"] >= 0 &&
        (*data)["frame_count"] <= std::numeric_limits<qint64>::max())
        result.frameCount = (*data)["frame_count"].get<qint64>();
    return result;
}
bool activeField(const std::vector<widgets::FormField>& fields, const widgets::FormField& field,
                 const model::PipelineNode& node) {
    if (field.conditionKey.isEmpty()) return true;
    const auto condition = std::ranges::find_if(fields, [&](const auto& f) { return text(f.key) == field.conditionKey; });
    return condition != fields.end() && field.conditionValues.contains(
        widgets::jsonDisplayText(widgets::NodeFormSchema::value(node, *condition)));
}
QStringList parameterErrors(const model::PipelineNode& node, const widgets::SourceMediaMetadata& metadata) {
    QStringList errors;
    const bool crop = node.type == T::videoCrop || node.type == T::imageCrop || node.type == T::mediaCrop;
    if (crop) for (const auto* key : {"crop_w", "crop_h"}) {
        const auto value = node.params.find(key);
        if (value == node.params.end() || !value->is_number() || !std::isfinite(value->get<double>()) || value->get<double>() < 1)
            errors << QCoreApplication::translate("FppUi", "%1 · 裁剪宽高必须明确设置为至少 1 像素，显示默认值不会自动写入执行参数").arg(label(node));
    }
    const auto fields = widgets::NodeFormSchema::fields(node, metadata);
    for (const auto& field : fields) {
        if (!activeField(fields, field, node)) continue;
        auto error = widgets::NodeFormSchema::validate(field, widgets::NodeFormSchema::value(node, field));
        if (error.isEmpty()) error = widgets::NodeFormSchema::validateContext(node, field, metadata, std::nullopt);
        if (!error.isEmpty()) errors << QStringLiteral("%1 · %2：%3").arg(label(node), field.label, error);
    }
    return errors;
}
QStringList protectedGraphErrors(const model::PipelineGraph& graph) {
    QStringList errors;
    if (!graph.extraFields.is_object()) errors << QCoreApplication::translate("FppUi", "图扩展必须是对象");
    const auto readOnly = graph.extraFields.find("_fppx3_read_only");
    if (readOnly != graph.extraFields.end() && *readOnly != false)
        errors << QCoreApplication::translate("FppUi", "只读或包含未来能力的文档不能转换为快速配置");
    if (graph.extraFields.contains("container_sources"))
        errors << QCoreApplication::translate("FppUi", "多文件容器需要节点编辑器，不能转换为单文件快速配置");
    if (!graph.logicBlocks.empty()) errors << QCoreApplication::translate("FppUi", "逻辑块不能转换为快速配置");
    for (const auto& node : graph.nodes) {
        if (node.isGate() || node.type == T::unknown)
            errors << QCoreApplication::translate("FppUi", "未知节点或逻辑门必须在节点编辑器中保留：%1").arg(text(node.id));
        else if (node.type == T::plugin)
            errors << QCoreApplication::translate("FppUi", "插件节点需要当前启用目录授权；请使用节点编辑器：%1").arg(text(node.id));
        else if (node.type != T::start && node.type != T::output && !processingNode(node))
            errors << QCoreApplication::translate("FppUi", "该节点不属于单文件快速处理：%1").arg(text(node.id));
        if (!node.params.is_object() || !node.extraFields.is_object() || !std::isfinite(node.x) || !std::isfinite(node.y))
            errors << QCoreApplication::translate("FppUi", "节点参数、扩展或坐标无效：%1").arg(text(node.id));
    }
    for (const auto& edge : graph.connections) {
        if (edge.kind != "data" || edge.fromPort || edge.toPort)
            errors << QCoreApplication::translate("FppUi", "控制线、具名端口或未知连线不能转换：%1").arg(text(edge.id));
        if (!edge.extraFields.is_object()) errors << QCoreApplication::translate("FppUi", "连线扩展必须是对象：%1").arg(text(edge.id));
    }
    return errors;
}
QuickSequenceResult plainSequenceFromGraph(const model::PipelineGraph& graph) {
    const auto protectedErrors = protectedGraphErrors(graph);
    if (!protectedErrors.isEmpty()) return {std::nullopt, protectedErrors};
    if (graph.nodes.empty() && graph.connections.empty()) {
        auto sequence = emptyQuickSequence();
        sequence.originalGraph = graph;
        return {std::move(sequence), {}};
    }
    std::map<std::string, const model::PipelineNode*> nodes;
    const model::PipelineNode* source = nullptr;
    const model::PipelineNode* output = nullptr;
    for (const auto& node : graph.nodes) {
        if (node.id.empty() || !nodes.emplace(node.id, &node).second) return failed(QCoreApplication::translate("FppUi", "节点标识为空或重复"));
        if (node.type == T::start) {
            if (source) return failed(QCoreApplication::translate("FppUi", "快速配置只支持一个源节点"));
            source = &node;
        }
        if (node.type == T::output) {
            if (output) return failed(QCoreApplication::translate("FppUi", "快速配置只支持一个输出节点"));
            output = &node;
        }
    }
    if (!source || !output) return failed(QCoreApplication::translate("FppUi", "快速配置需要一个源节点与一个输出节点"));
    QuickSequence sequence;
    sequence.id = text(graph.documentId.value_or(uid()));
    sequence.mediaType = sourceMedia(*source, graph);
    sequence.source = *source;
    sequence.output = *output;
    sequence.originalGraph = graph;
    // EditorWorkspace's pristine document has these two unconnected endpoints.
    if (graph.nodes.size() == 2 && graph.connections.empty()) return {std::move(sequence), {}};
    if (graph.connections.size() + 1 != graph.nodes.size())
        return failed(QCoreApplication::translate("FppUi", "图包含分支、孤立节点或不完整连线，请在节点编辑器中处理"));
    std::map<std::string, std::string> next;
    std::map<std::string, int> incoming;
    std::set<std::string> edgeIds;
    for (const auto& edge : graph.connections) {
        if (edge.id.empty() || !edgeIds.insert(edge.id).second || !nodes.contains(edge.fromNodeId) ||
            !nodes.contains(edge.toNodeId) || !next.emplace(edge.fromNodeId, edge.toNodeId).second ||
            ++incoming[edge.toNodeId] != 1)
            return failed(QCoreApplication::translate("FppUi", "分支、重复标识或无效连线不能转换为快速配置"));
    }
    if (incoming[source->id] != 0 || next.contains(output->id)) return failed(QCoreApplication::translate("FppUi", "图包含环路或端点方向错误"));
    std::set<std::string> seen;
    auto cursor = source->id;
    while (seen.insert(cursor).second && next.contains(cursor)) {
        cursor = next.at(cursor);
        if (cursor != output->id) sequence.steps.push_back({*nodes.at(cursor), true});
    }
    if (seen.size() != graph.nodes.size() || cursor != output->id)
        return failed(QCoreApplication::translate("FppUi", "环路或未连接节点不能转换，原图已保留"));
    const auto errors = quickSequenceErrors(sequence, false);
    if (!errors.isEmpty()) return {std::nullopt, errors};
    return {std::move(sequence), {}};
}
std::optional<M> finalMedia(const QuickSequence& sequence) {
    M media = sequence.mediaType;
    bool frames = false;
    for (const auto& step : sequence.steps) if (step.enabled) {
        if (!accepts(step.node, media) || (frames && step.node.type != T::imageToVideo)) return std::nullopt;
        media = *step.node.outputType();
        frames = frameSet(step.node);
    }
    return media;
}
QuickGraphResult buildGraph(const QuickSequence& sequence, bool parameters, bool envelope) {
    const auto errors = quickSequenceErrors(sequence, parameters);
    if (!errors.isEmpty()) return {std::nullopt, errors};
    auto graph = sequence.originalGraph;
    graph.extraFields.erase(sequenceExtension);
    std::vector<model::PipelineNode> ordered{sequence.source};
    for (const auto& step : sequence.steps) if (step.enabled) ordered.push_back(step.node);
    ordered.push_back(sequence.output);
    std::set<std::string> activeIds;
    for (const auto& node : ordered) activeIds.insert(node.id);
    // Preserve original vector order, positions and every untouched edge. This
    // makes an unchanged graph -> sequence -> graph an exact JSON round trip.
    graph.nodes.clear();
    for (const auto& old : sequence.originalGraph.nodes) {
        const auto node = std::ranges::find_if(ordered, [&](const auto& n) { return n.id == old.id; });
        if (node != ordered.end()) { graph.nodes.push_back(*node); activeIds.erase(old.id); }
    }
    for (const auto& node : ordered) if (activeIds.contains(node.id)) graph.nodes.push_back(node);
    std::vector<model::Connection> route;
    std::set<std::string> usedEdges;
    for (std::size_t index = 1; index < ordered.size(); ++index) {
        const auto& from = ordered[index - 1].id;
        const auto& to = ordered[index].id;
        const auto old = std::ranges::find_if(sequence.originalGraph.connections, [&](const auto& edge) {
            return edge.fromNodeId == from && edge.toNodeId == to;
        });
        if (old != sequence.originalGraph.connections.end()) { route.push_back(*old); usedEdges.insert(old->id); }
        else route.emplace_back(uid(), from, to);
    }
    for (const auto& old : sequence.originalGraph.connections)
        if (!usedEdges.contains(old.id) && (!old.extraFields.empty() || old.order))
            return {std::nullopt, {QCoreApplication::translate("FppUi", "重排/删除会丢失带扩展或顺序的连线 %1；请使用节点编辑器").arg(text(old.id))}};
    const bool sameEdges = route.size() == sequence.originalGraph.connections.size() &&
        usedEdges.size() == route.size();
    graph.connections = sameEdges ? sequence.originalGraph.connections : route;
    const bool retainConfiguration = !sequence.name.isEmpty() || !sequence.extraFields.empty() ||
        std::ranges::any_of(sequence.steps, [](const auto& step) { return !step.enabled; });
    if (envelope && retainConfiguration) {
        auto retained = sequence;
        retained.originalGraph = graph;
        graph.extraFields[sequenceExtension] = {{"sequence", quickSequenceToJson(retained)}, {"execution_graph", graph.toJson()}};
    }
    return {std::move(graph), {}};
}
QuickSequenceResult parsed(const QByteArray& data) {
    try { return quickSequenceFromJson(J::parse(data.toStdString())); }
    catch (const std::exception& error) { return failed(QCoreApplication::translate("FppUi", "配置 JSON 无效：") + QString::fromUtf8(error.what())); }
}
} // namespace

QuickSequence emptyQuickSequence(M media) {
    QuickSequence sequence;
    sequence.id = text(uid());
    sequence.mediaType = media;
    sequence.source = model::PipelineNode(uid(), T::start, {{"file_media_type", model::mediaTypeName(media)}}, 80, 160);
    sequence.output = model::PipelineNode(uid(), T::output, J::object(), 700, 160);
    return sequence;
}
std::optional<model::PipelineNode> createQuickConfigNode(T type, M media) {
    model::PipelineNode node(uid(), type, J::object(), 340, 160);
    node.adoptGenericMediaType(media);
    if (!accepts(node, media)) return std::nullopt;
    for (const auto& field : widgets::NodeFormSchema::fields(node))
        if (!node.params.contains(field.key) && field.key != "target_w" && field.key != "target_h")
            node.params[field.key] = field.defaultValue;
    return node;
}
std::vector<T> availableQuickNodeTypes(const QuickSequence& sequence) {
    if (!quickSequenceErrors(sequence, false).isEmpty()) return {};
    const auto media = finalMedia(sequence);
    if (!media) return {};
    const auto last = std::find_if(sequence.steps.rbegin(), sequence.steps.rend(), [](const auto& step) { return step.enabled; });
    const bool frames = last != sequence.steps.rend() && frameSet(last->node);
    std::vector<T> result;
    for (const auto& descriptor : model::NodeCatalog::builtInNodes()) {
        if (!descriptor.nodeType || (frames && *descriptor.nodeType != T::imageToVideo)) continue;
        if (createQuickConfigNode(*descriptor.nodeType, *media)) result.push_back(*descriptor.nodeType);
    }
    return result;
}
QStringList quickSequenceErrors(const QuickSequence& sequence, bool parameters) {
    QStringList errors;
    if (sequence.source.type != T::start || sequence.output.type != T::output ||
        sequence.source.isGate() || sequence.output.isGate()) errors << QCoreApplication::translate("FppUi", "快速配置的源/输出端点无效");
    if (!sequence.source.params.is_object() || !sequence.output.params.is_object() || !sequence.extraFields.is_object())
        errors << QCoreApplication::translate("FppUi", "配置参数和扩展必须是对象");
    const auto sourceType = sequence.source.params.find("file_media_type");
    if (sourceType != sequence.source.params.end() &&
        (!sourceType->is_string() || *sourceType != model::mediaTypeName(sequence.mediaType)))
        errors << QCoreApplication::translate("FppUi", "源节点媒体类型必须与快速配置的输入媒体一致");
    const auto protection = protectedGraphErrors(sequence.originalGraph);
    errors.append(protection);
    if (!protection.isEmpty()) return errors;
    if (sequence.originalGraph.nodes.empty() && !sequence.originalGraph.connections.empty())
        errors << QCoreApplication::translate("FppUi", "原图包含无节点的悬空连线，不能覆盖");
    if (!sequence.originalGraph.nodes.empty()) {
        // Structural validation without recursing through quickSequenceErrors.
        auto probe = sequence.originalGraph;
        probe.extraFields.erase(sequenceExtension);
        std::map<std::string, int> in, out;
        std::set<std::string> ids;
        int starts = 0, outputs = 0;
        for (const auto& node : probe.nodes) {
            if (node.id.empty() || !ids.insert(node.id).second) errors << QCoreApplication::translate("FppUi", "原图有重复节点标识");
            starts += node.type == T::start; outputs += node.type == T::output;
        }
        std::map<std::string, std::string> next;
        std::set<std::string> edgeIds;
        for (const auto& edge : probe.connections) {
            if (!ids.contains(edge.fromNodeId) || !ids.contains(edge.toNodeId) || edge.id.empty() ||
                !edgeIds.insert(edge.id).second || ++out[edge.fromNodeId] > 1 || ++in[edge.toNodeId] > 1)
                errors << QCoreApplication::translate("FppUi", "原图有分支或无效连线");
            next[edge.fromNodeId] = edge.toNodeId;
        }
        const bool pristine = probe.nodes.size() == 2 && probe.connections.empty();
        if (starts != 1 || outputs != 1 || (!pristine && probe.connections.size() + 1 != probe.nodes.size()))
            errors << QCoreApplication::translate("FppUi", "原图不是可安全转换的单链");
        if (!pristine && starts == 1 && outputs == 1) {
            const auto start = std::ranges::find_if(probe.nodes, [](const auto& n) { return n.type == T::start; });
            const auto finish = std::ranges::find_if(probe.nodes, [](const auto& n) { return n.type == T::output; });
            std::set<std::string> seen;
            auto cursor = start->id;
            while (seen.insert(cursor).second && next.contains(cursor)) cursor = next.at(cursor);
            if (seen.size() != probe.nodes.size() || cursor != finish->id || in[start->id] || out[finish->id])
                errors << QCoreApplication::translate("FppUi", "原图有环路或孤立节点");
        }
    }
    std::set<std::string> ids;
    for (const auto* endpoint : {&sequence.source, &sequence.output}) {
        if (endpoint->id.empty() || !ids.insert(endpoint->id).second) errors << QCoreApplication::translate("FppUi", "端点标识为空或重复");
        if (!endpoint->extraFields.is_object() || !std::isfinite(endpoint->x) || !std::isfinite(endpoint->y))
            errors << QCoreApplication::translate("FppUi", "端点扩展或坐标无效");
    }
    M media = sequence.mediaType;
    bool frames = false;
    auto metadata = sourceMetadata(sequence.source);
    for (std::size_t index = 0; index < sequence.steps.size(); ++index) {
        const auto& step = sequence.steps[index];
        const auto& node = step.node;
        const auto prefix = QCoreApplication::translate("FppUi", "第 %1 步「%2」").arg(index + 1).arg(label(node));
        if (node.id.empty() || !ids.insert(node.id).second) errors << prefix + QCoreApplication::translate("FppUi", "标识为空或重复");
        if (!processingNode(node) || !node.params.is_object() || !node.extraFields.is_object() ||
            !std::isfinite(node.x) || !std::isfinite(node.y)) errors << prefix + QCoreApplication::translate("FppUi", "不是可编辑的已知处理节点");
        if (!step.enabled) continue;
        if (!accepts(node, media)) errors << prefix + QCoreApplication::translate("FppUi", "不能处理当前媒体 %1").arg(text(model::mediaTypeName(media)));
        if (frames && node.type != T::imageToVideo) errors << prefix + QCoreApplication::translate("FppUi", "多帧文件夹后只能接图片合成视频");
        if (parameters && processingNode(node) && node.params.is_object()) errors.append(parameterErrors(node, metadata));
        if (node.outputType()) media = *node.outputType();
        frames = frameSet(node);
        // A processed file's exact dimensions/duration are not the original's.
        metadata = {};
    }
    if (parameters && sequence.output.params.is_object()) errors.append(parameterErrors(sequence.output, {}));
    errors.removeDuplicates();
    return errors;
}
QuickSequenceResult quickSequenceFromGraph(const model::PipelineGraph& graph) {
    const auto plain = plainSequenceFromGraph(graph);
    if (!plain) return plain;
    const auto extension = graph.extraFields.find(sequenceExtension);
    if (extension == graph.extraFields.end()) return plain;
    try {
        if (!extension->is_object() || !extension->contains("sequence") || !extension->contains("execution_graph"))
            return failed(QCoreApplication::translate("FppUi", "禁用步骤快照损坏，原图已保留"));
        auto base = graph;
        base.extraFields.erase(sequenceExtension);
        auto sequence = quickSequenceFromJson(extension->at("sequence"));
        if (!sequence) return sequence;
        if (base.toJson() != extension->at("execution_graph")) {
            if (std::ranges::any_of(sequence.sequence->steps, [](const auto& step) { return !step.enabled; }))
                return failed(QCoreApplication::translate("FppUi", "节点图已更改，禁用步骤快照与当前图冲突；请在节点编辑器中处理"));
            // An all-enabled snapshot only owns configuration metadata. Node
            // edits remain authoritative; no hidden step needs restoration.
            auto current = *plain.sequence;
            current.id = sequence.sequence->id; current.name = sequence.sequence->name;
            current.extraFields = sequence.sequence->extraFields;
            current.originalGraph.extraFields.erase(sequenceExtension);
            return {std::move(current), {}};
        }
        const auto rebuilt = buildGraph(*sequence.sequence, false, false);
        if (!rebuilt || rebuilt.graph->toJson() != base.toJson())
            return failed(QCoreApplication::translate("FppUi", "禁用步骤快照无法无损恢复，原图已保留"));
        return sequence;
    } catch (const std::exception& error) { return failed(QCoreApplication::translate("FppUi", "禁用步骤快照无效：") + QString::fromUtf8(error.what())); }
}
QuickGraphResult graphFromQuickSequence(const QuickSequence& sequence) { return buildGraph(sequence, true, true); }
J quickSequenceToJson(const QuickSequence& sequence) {
    auto result = sequence.extraFields;
    result["quick_mode_version"] = 1;
    result["id"] = sequence.id.toStdString();
    result["name"] = sequence.name.toStdString();
    result["media_type"] = model::mediaTypeName(sequence.mediaType);
    result["source_node"] = sequence.source.toJson();
    result["output_node"] = sequence.output.toJson();
    result["steps"] = J::array();
    for (const auto& step : sequence.steps) result["steps"].push_back({{"node", step.node.toJson()}, {"enabled", step.enabled}});
    auto original = sequence.originalGraph;
    original.extraFields.erase(sequenceExtension);
    result["original_graph"] = original.toJson();
    return result;
}
QuickSequenceResult quickSequenceFromJson(const J& json) {
    try {
        if (!json.is_object()) return failed(QCoreApplication::translate("FppUi", "快速配置必须是 JSON 对象"));
        if (!json.contains("quick_mode_version") && (json.contains("connections") || json.contains("graph"))) {
            if (json.contains("graph")) {
                for (const auto* key : {"read_only", "_fppx3_read_only"})
                    if (json.contains(key) && json.at(key) != false)
                        return failed(QCoreApplication::translate("FppUi", "只读文档不能导入为可写快速配置"));
                const auto version = json.find("format_version");
                if (version != json.end() && (!version->is_number_integer() || *version < 1 || *version > 3))
                    return failed(QCoreApplication::translate("FppUi", "不支持的文档版本，不能提取快速配置以绕过只读保护"));
            }
            const auto& value = json.contains("graph") ? json.at("graph") : json;
            return quickSequenceFromGraph(model::PipelineGraph::fromJson(value));
        }
        auto sequence = emptyQuickSequence();
        if (json.contains("quick_mode_version")) {
            if (json.at("quick_mode_version") != 1) return failed(QCoreApplication::translate("FppUi", "不支持的快速配置版本，文件未改动"));
            const auto media = model::mediaTypeFromName(json.at("media_type").get<std::string>());
            if (!media) return failed(QCoreApplication::translate("FppUi", "未知的快速配置媒体类型"));
            sequence.mediaType = *media;
            sequence.id = text(json.at("id").get<std::string>());
            sequence.name = text(json.at("name").get<std::string>());
            sequence.source = model::PipelineNode::fromJson(json.at("source_node"));
            sequence.output = model::PipelineNode::fromJson(json.at("output_node"));
            sequence.originalGraph = model::PipelineGraph::fromJson(json.at("original_graph"));
            if (!json.at("steps").is_array()) return failed(QCoreApplication::translate("FppUi", "步骤必须是数组，未跳过任何损坏项"));
            for (const auto& item : json.at("steps")) {
                if (!item.is_object() || !item.at("enabled").is_boolean()) return failed(QCoreApplication::translate("FppUi", "步骤或启用状态损坏"));
                if (item.size() != 2) return failed(QCoreApplication::translate("FppUi", "步骤包含未来扩展，拒绝覆盖以保护数据"));
                sequence.steps.push_back({model::PipelineNode::fromJson(item.at("node")), item.at("enabled").get<bool>()});
            }
            sequence.extraFields = json;
            for (const auto* key : {"quick_mode_version", "id", "name", "media_type", "source_node", "output_node", "steps", "original_graph"})
                sequence.extraFields.erase(key);
        } else {
            if (!json.contains("nodes") || !json.at("nodes").is_array())
                return failed(QCoreApplication::translate("FppUi", "旧版参数项模板不能无损映射；请先在 Flutter 转成节点配置后导入"));
            const auto media = model::mediaTypeFromName(json.at("file_type").get<std::string>());
            if (!media) return failed(QCoreApplication::translate("FppUi", "未知的 Flutter 快速配置媒体类型"));
            sequence.mediaType = *media;
            sequence.source.params = json.value("input_params", J::object());
            sequence.output.params = json.value("output_params", J::object());
            sequence.source.params["file_media_type"] = model::mediaTypeName(*media);
            sequence.id = text(json.value("id", uid()));
            sequence.name = text(json.value("name", std::string{}));
            for (const auto& node : json.at("nodes")) sequence.steps.push_back({model::PipelineNode::fromJson(node), true});
            // Retain description, timestamps, legacy items and future fields.
            sequence.extraFields["flutter_quick_config"] = json;
        }
        const auto errors = quickSequenceErrors(sequence, false);
        if (!errors.isEmpty()) return {std::nullopt, errors};
        return {std::move(sequence), {}};
    } catch (const std::exception& error) { return failed(QCoreApplication::translate("FppUi", "快速配置数据无效：") + QString::fromUtf8(error.what())); }
}
bool saveQuickSequenceFile(const QString& path, const QuickSequence& sequence, QString* error) {
    const auto checked = graphFromQuickSequence(sequence);
    if (!checked) { errorTo(error, checked.errors.join('\n')); return false; }
    if (path.isEmpty()) { errorTo(error, QCoreApplication::translate("FppUi", "保存路径为空")); return false; }
    const auto bytes = QByteArray::fromStdString(quickSequenceToJson(sequence).dump(2));
    if (bytes.size() > maximumFileBytes) { errorTo(error, QCoreApplication::translate("FppUi", "配置超过 16 MiB，未写入")); return false; }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
        errorTo(error, QCoreApplication::translate("FppUi", "保存失败：") + file.errorString()); return false;
    }
    errorTo(error, {}); return true;
}
QuickSequenceResult loadQuickSequenceFile(const QString& path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) return failed(QCoreApplication::translate("FppUi", "读取失败：") + file.errorString());
    if (file.size() > maximumFileBytes) return failed(QCoreApplication::translate("FppUi", "配置超过 16 MiB，拒绝载入"));
    return parsed(file.readAll());
}
bool saveQuickSequence(QSettings& settings, const QuickSequence& sequence, QString* error) {
    const auto checked = graphFromQuickSequence(sequence);
    if (!checked) { errorTo(error, checked.errors.join('\n')); return false; }
    const auto bytes = QByteArray::fromStdString(quickSequenceToJson(sequence).dump());
    if (bytes.size() > maximumFileBytes) { errorTo(error, QCoreApplication::translate("FppUi", "配置超过 16 MiB，未写入")); return false; }
    const auto old = settings.value(QLatin1String(savedQuickSequenceKey));
    const bool existed = settings.contains(QLatin1String(savedQuickSequenceKey));
    settings.setValue(QLatin1String(savedQuickSequenceKey), bytes);
    settings.sync();
    if (settings.status() != QSettings::NoError) {
        if (existed) settings.setValue(QLatin1String(savedQuickSequenceKey), old);
        else settings.remove(QLatin1String(savedQuickSequenceKey));
        errorTo(error, QCoreApplication::translate("FppUi", "本地配置保存失败，编辑内容已保留")); return false;
    }
    errorTo(error, {}); return true;
}
QuickSequenceResult loadQuickSequence(QSettings& settings) {
    if (!settings.contains(QLatin1String(savedQuickSequenceKey))) return failed(QCoreApplication::translate("FppUi", "尚未保存快速配置"));
    const auto bytes = settings.value(QLatin1String(savedQuickSequenceKey)).toByteArray();
    if (bytes.size() > maximumFileBytes) return failed(QCoreApplication::translate("FppUi", "已保存配置超过 16 MiB"));
    return parsed(bytes);
}
bool applyQuickSequence(EditorWorkspace* workspace, const QuickSequence& draft, QString* error,
                        const model::PipelineGraph* expectedGraph) {
    if (!workspace || workspace->busy() || workspace->documentReadOnly()) {
        errorTo(error, QCoreApplication::translate("FppUi", "编辑器不可用、忙碌或文档只读")); return false;
    }
    const auto& current = workspace->commands()->graph();
    if (expectedGraph && current.toJson() != expectedGraph->toJson()) {
        errorTo(error, QCoreApplication::translate("FppUi", "源图已更改，请重新从当前图读取后再应用")); return false;
    }
    const auto live = quickSequenceFromGraph(current);
    if (!live) { errorTo(error, live.errors.join('\n')); return false; }
    auto sequence = draft;
    // Stored templates cannot replace the active source file or document.
    const auto& liveSource = live.sequence->source;
    sequence.source.id = liveSource.id;
    for (const auto* key : {"source_path", "filepath", "filename", "source_metadata", "file_media_type", "media_type"}) {
        sequence.source.params.erase(key);
        if (liveSource.params.contains(key)) sequence.source.params[key] = liveSource.params[key];
    }
    if (!workspace->sourcePath().isEmpty()) {
        if (draft.mediaType != live.sequence->mediaType) {
            errorTo(error, QCoreApplication::translate("FppUi", "配置媒体类型与当前源文件不符，原图已保留")); return false;
        }
        sequence.mediaType = live.sequence->mediaType;
    } else {
        sequence.source.params["file_media_type"] = model::mediaTypeName(sequence.mediaType);
    }
    sequence.source.extraFields = liveSource.extraFields;
    sequence.source.x = liveSource.x; sequence.source.y = liveSource.y;
    sequence.output.id = live.sequence->output.id;
    sequence.output.extraFields = live.sequence->output.extraFields;
    sequence.originalGraph = live.sequence->originalGraph;
    const auto graph = graphFromQuickSequence(sequence);
    if (!graph) { errorTo(error, graph.errors.join('\n')); return false; }
    const auto next = *graph.graph;
    (void)workspace->commands()->edit([&](auto& value) { value = next; });
    errorTo(error, {}); return true;
}
bool quickModeEnabled() {
    QSettings settings;
    bool ok = false;
    const auto stored = settings.value(QLatin1String(editingModeKey), 0);
    const auto value = stored.toInt(&ok);
    if (!ok || (value != 0 && value != 1)) {
        settings.setValue(QLatin1String(editingModeKey), 0); settings.sync();
        return false;
    }
    return value == 1;
}
bool setQuickModeEnabled(bool enabled, QString* error) {
    QSettings settings;
    const auto old = settings.value(QLatin1String(editingModeKey), 0);
    settings.setValue(QLatin1String(editingModeKey), enabled ? 1 : 0); settings.sync();
    if (settings.status() != QSettings::NoError) {
        settings.setValue(QLatin1String(editingModeKey), old);
        errorTo(error, QCoreApplication::translate("FppUi", "编辑模式保存失败")); return false;
    }
    if (qApp) qApp->setProperty(editingModeRevisionProperty, qApp->property(editingModeRevisionProperty).toULongLong() + 1);
    errorTo(error, {}); return true;
}
} // namespace ffmpegpp::app
