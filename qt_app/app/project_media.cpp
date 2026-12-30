#include "project_media.h"
#include "combo_row.h"

#include "editor_workspace.h"
#include "general_settings.h"
#include "icons.h"
#include <QCache>
#include <QContextMenuEvent>
#include <QHelpEvent>
#include <QImageReader>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QProcess>
#include <QStyledItemDelegate>
#include <QToolTip>
#include "runtime_settings.h"
#include "quick_mode.h"
#include "task_queue.h"
#include "workbench_pages.h"

#include <QAction>
#include <QAbstractButton>
#include <QAbstractItemView>
#include <QByteArray>
#include <QDateTime>
#include <QDialog>
#include <QDialogButtonBox>
#include <QComboBox>
#include <QDir>
#include <QDynamicPropertyChangeEvent>
#include <QApplication>
#include <QDragEnterEvent>
#include <QDragLeaveEvent>
#include <QDropEvent>
#include <QFileDialog>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QGridLayout>
#include <QHBoxLayout>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QMimeData>
#include <QPointer>
#include <QPushButton>
#include <QScrollArea>
#include <QScrollBar>
#include <QSet>
#include <QSettings>
#include <QSignalBlocker>
#include <QStyle>
#include <QTimer>
#include <QUuid>
#include <QVBoxLayout>
#include <QtConcurrentRun>

#include <atomic>
#include <QImageIOHandler>
#include <QElapsedTimer>
#include <algorithm>
#include <cmath>
#include <map>
#include <queue>
#include <set>
#include <exception>
#include <memory>
#include <optional>
#include <stdexcept>
#include <utility>
#include <vector>

namespace ffmpegpp::app {
namespace {
using Json = model::Json;

QString uiText(const QString& source) { return localize(source); }

const QStringList& videoExtensions() {
    static const QStringList values {"mp4", "avi", "mkv", "mov", "flv", "wmv", "webm", "m4v", "mpg", "mpeg", "3gp", "ts", "m2ts"};
    return values;
}
const QStringList& audioExtensions() {
    static const QStringList values {"mp3", "wav", "flac", "aac", "m4a", "ogg", "opus", "wma", "ac3"};
    return values;
}
const QStringList& imageExtensions() {
    static const QStringList values {"png", "jpg", "jpeg", "bmp", "webp", "tiff", "tif"};
    return values;
}
QString extensionKind(const QString& path) {
    const auto suffix = QFileInfo(path).suffix().toLower();
    if (videoExtensions().contains(suffix)) return QStringLiteral("video");
    if (audioExtensions().contains(suffix)) return QStringLiteral("audio");
    if (imageExtensions().contains(suffix)) return QStringLiteral("image");
    return {};
}
QString filePattern() {
    QStringList patterns;
    for (const auto& extension : videoExtensions() + audioExtensions() + imageExtensions())
        patterns << QStringLiteral("*.") + extension;
    return patterns.join(QLatin1Char(' '));
}
QString normalizedPath(const QString& path) {
    if (path.isEmpty()) return {};
    const QFileInfo file(path);
    return file.exists() ? file.canonicalFilePath() : QDir::cleanPath(file.absoluteFilePath());
}

struct MediaRecord {
    QString id;
    QString path;
    QString state = QStringLiteral("pending");
    QString error;
    bool errorIsUi = false;
    QJsonObject metadata;
    qint64 size = -1;
    qint64 modified = -1;
};
QString graphKey(const QString& id) { return QStringLiteral("project/mediaGraphs/") + id; }
constexpr qsizetype maxGraphBytes = 16 * 1024 * 1024;

bool readProjectMediaItems(const QSettings& settings, QJsonArray* items) {
    if (!items) return false;
    const auto document = QJsonDocument::fromJson(settings.value(QLatin1String(project_media::itemsKey)).toByteArray());
    if (document.isNull() || !document.isObject()) return false;
    const auto value = document.object().value(QStringLiteral("items"));
    if (!value.isArray()) return false;
    *items = value.toArray();
    return true;
}

const model::PipelineNode* mediaSource(const model::PipelineGraph& graph) {
    const auto source = std::ranges::find_if(graph.nodes, [](const auto& node) {
        return node.type == model::PipelineStepType::start && !node.isGate();
    });
    return source == graph.nodes.end() ? nullptr : &*source;
}
bool hasProcessingNodes(const model::PipelineGraph& graph) {
    return std::ranges::any_of(graph.nodes, [](const auto& node) {
        return !node.isGate() && node.type != model::PipelineStepType::start && node.type != model::PipelineStepType::output;
    });
}
bool belongsToMedia(const model::PipelineGraph& graph, const QString& id, const QString& path) {
    if (graph.documentId != id.toStdString() || graph.extraFields.contains("container_sources")) return false;
    const auto* node = mediaSource(graph);
    return node && node->params.is_object() && node->params.value("source_path", Json{}) == path.toStdString();
}
std::optional<model::PipelineGraph> readGraph(const QSettings& settings, const MediaRecord& record, QString* error) {
    if (error) error->clear();
    if (!settings.contains(graphKey(record.id))) return std::nullopt;
    const auto bytes = settings.value(graphKey(record.id)).toByteArray();
    try {
        if (bytes.isEmpty() || bytes.size() > maxGraphBytes) throw std::runtime_error("invalid media graph size");
        auto graph = model::PipelineGraph::fromJson(Json::parse(bytes.constBegin(), bytes.constEnd()));
        if (!belongsToMedia(graph, record.id, record.path) ||
            !persistence::PersistenceService::validateDocument(graph).empty())
            throw std::runtime_error("invalid media graph identity or structure");
        return graph;
    } catch (const std::exception&) {
        if (error) *error = QStringLiteral("此媒体方案无法读取，未使用其他媒体的方案代替");
        return std::nullopt;
    }
}
model::PipelineGraph newMediaGraph(const MediaRecord& record) {
    model::PipelineGraph graph;
    graph.documentId = record.id.toStdString();
    graph.nodes.emplace_back("start", model::PipelineStepType::start, Json::object(), 100, 200);
    graph.nodes.emplace_back("output", model::PipelineStepType::output, Json::object(), 700, 200);
    return graph;
}
Json probeJson(const QJsonObject& metadata) {
    return Json::parse(QJsonDocument(metadata).toJson(QJsonDocument::Compact).toStdString());
}
bool matchesProbe(const model::PipelineGraph& graph, const QJsonObject& metadata) {
    const auto* source = mediaSource(graph);
    return source && source->params.is_object() &&
           source->params.value("file_media_type", Json{}) == metadata.value(QStringLiteral("media_type")).toString().toStdString() &&
           source->params.value("source_metadata", Json{}) == probeJson(metadata);
}
void refreshMediaSource(model::PipelineGraph& graph, const MediaRecord& record) {
    auto source = std::ranges::find_if(graph.nodes, [](const auto& node) {
        return node.type == model::PipelineStepType::start && !node.isGate();
    });
    if (source == graph.nodes.end()) return;
    const auto oldParams = source->params;
    source->params["source_path"] = record.path.toStdString();
    source->params["filepath"] = record.path.toStdString();
    source->params["filename"] = QFileInfo(record.path).fileName().toStdString();
    source->params["file_media_type"] = record.metadata.value(QStringLiteral("media_type")).toString().toStdString();
    source->params["source_metadata"] = probeJson(record.metadata);
    source->params.erase("media_type");
    if (source->params == oldParams) return;

    // Probe metadata is not a configuration edit. Keep a matching Quick
    // snapshot (including disabled steps) in sync with the new source context.
    constexpr auto key = "_ffmpegpp_quick_sequence_v1";
    const auto envelope = graph.extraFields.find(key);
    if (envelope == graph.extraFields.end() || !envelope->is_object()) return;
    const auto execution = envelope->find("execution_graph");
    const auto sequence = envelope->find("sequence");
    if (execution == envelope->end() || sequence == envelope->end() || !sequence->is_object()) return;
    auto plain = graph;
    plain.extraFields.erase(key);
    const auto before = std::ranges::find_if(plain.nodes, [&](const auto& node) { return node.id == source->id; });
    before->params = oldParams;
    if (plain.toJson() != *execution || sequence->value("media_type", Json{}) != source->params["file_media_type"] ||
        !sequence->contains("source_node") || !sequence->at("source_node").is_object()) return;
    before->params = source->params;
    const auto updated = plain.toJson();
    (*sequence)["source_node"]["params"] = source->params;
    (*sequence)["original_graph"] = updated;
    *execution = updated;
}
bool unchangedFile(const MediaRecord& record) {
    const QFileInfo file(record.path);
    return file.isFile() && file.size() == record.size && file.lastModified().toMSecsSinceEpoch() == record.modified;
}
void fingerprint(MediaRecord& record) {
    const QFileInfo file(record.path);
    record.size = file.size();
    record.modified = file.lastModified().toMSecsSinceEpoch();
}
QString mediaKind(const MediaRecord& record) {
    const auto probed = record.metadata.value(QStringLiteral("media_type")).toString();
    return probed.isEmpty() ? extensionKind(record.path) : probed;
}
QString metadataSummary(const MediaRecord& record) {
    QStringList parts;
    const auto kind = mediaKind(record);
    parts << uiText(kind == QStringLiteral("video") ? QStringLiteral("视频") :
              kind == QStringLiteral("audio") ? QStringLiteral("音频") : QStringLiteral("图片"));
    const auto duration = record.metadata.value(QStringLiteral("duration"));
    if (duration.isDouble() && std::isfinite(duration.toDouble()) && duration.toDouble() > 0)
        parts << uiText(QStringLiteral("%1 秒")).arg(duration.toDouble(), 0, 'f', 2);
    const auto resolution = record.metadata.value(QStringLiteral("resolution")).toString();
    if (!resolution.isEmpty()) parts << resolution;
    const auto codec = record.metadata.value(QStringLiteral("codec")).toString();
    if (!codec.isEmpty()) parts << codec;
    return parts.join(QStringLiteral(" · "));
}

QString projectMediaText(const QString& source, const QStringList& arguments = {}) {
    QString translated = localize(source);
    if (applicationLanguage() == QStringLiteral("en")) {
        static const QHash<QString, QString> extra = {
            {QStringLiteral("或点击图标选择文件"), QStringLiteral("Or click the icon to choose files")},
            {QStringLiteral("共 %1 项"), QStringLiteral("%1 items")},
            {QStringLiteral("已选 %1 项"), QStringLiteral("%1 selected")},
            {QStringLiteral("等待探测 %1 项"), QStringLiteral("%1 pending")},
            {QStringLiteral("失败 %1 项"), QStringLiteral("%1 failed")},
            {QStringLiteral("已选择"), QStringLiteral("Selected")},
            {QStringLiteral("选择"), QStringLiteral("Select")},
            {QStringLiteral("选择模式"), QStringLiteral("Select tasks")},
            {QStringLiteral("反选"), QStringLiteral("Invert")},
            {QStringLiteral("反转全部素材的选择状态，包括被筛选隐藏的素材。"), QStringLiteral("Invert selection for all media, including filtered-out items.")},
            {QStringLiteral("退出选择模式"), QStringLiteral("Exit selection mode")},
            {QStringLiteral("再次点击确认移除"), QStringLiteral("Click again to remove")},
            {QStringLiteral("开始任务"), QStringLiteral("Start task")},
            {QStringLiteral("更多操作"), QStringLiteral("More actions")},
            {QStringLiteral("编辑节点"), QStringLiteral("Edit nodes")},
            {QStringLiteral("手动编辑"), QStringLiteral("Edit in node editor")},
            {QStringLiteral("应用节点文件…"), QStringLiteral("Apply node file…")},
            {QStringLiteral("节点文件 (*.json)"), QStringLiteral("Node files (*.json)")},
            {QStringLiteral("节点文件不可用，原方案已保留"), QStringLiteral("Cannot use this node file. The original workflow was retained.")},
            {QStringLiteral("选择节点文件"), QStringLiteral("Choose a node file")},
            {QStringLiteral("节点文件…"), QStringLiteral("Node file…")},
            {QStringLiteral("开始选中"), QStringLiteral("Start selected")},
            {QStringLiteral("暂停全部"), QStringLiteral("Pause all")},
            {QStringLiteral("继续任务"), QStringLiteral("Resume tasks")},
            {QStringLiteral("当前步骤完成后暂停，最后一步完成的任务会正常保存。"), QStringLiteral("Pause after the current step. Tasks on their last step will finish and save.")},
            {QStringLiteral("应用节点文件"), QStringLiteral("Apply node file")},
            {QStringLiteral("添加到队列"), QStringLiteral("Add to queue")},
            {QStringLiteral("应用并保存"), QStringLiteral("Apply and save")},
            {QStringLiteral("选择模板或节点文件，确认后将替换并保存兼容媒体的方案。"), QStringLiteral("Choose a template or node file. Applying replaces and saves the workflow of each compatible file.")},

            {QStringLiteral("批量应用模板"), QStringLiteral("Apply template to selected media")},
            {QStringLiteral("配置模板"), QStringLiteral("Configuration template")},
            {QStringLiteral("兼容性预览"), QStringLiteral("Compatibility preview")},
            {QStringLiteral("所选媒体"), QStringLiteral("Selected media")},
            {QStringLiteral("选择一个模板后，将按页面当前选择的媒体逐条重新校验；不兼容或不可用的目标会跳过。"), QStringLiteral("Choose a template to revalidate each currently selected media item. Unavailable or incompatible targets will be skipped.")},
            {QStringLiteral("与模板兼容"), QStringLiteral("Compatible with this template")},
            {QStringLiteral("源文件不可用，将跳过"), QStringLiteral("Source file is unavailable; will be skipped")},
            {QStringLiteral("源文件已更改，将跳过"), QStringLiteral("Source file has changed; will be skipped")},
            {QStringLiteral("与模板不兼容，将跳过"), QStringLiteral("Incompatible with this template; will be skipped")},
            {QStringLiteral("记录已变化，将跳过"), QStringLiteral("Media record changed; will be skipped")},
            {QStringLiteral("媒体类型无法确认"), QStringLiteral("Could not determine media type")},
            {QStringLiteral("模板包含容器源，不能用于单条媒体记录"), QStringLiteral("Template contains container sources and cannot be applied to one media record")},
            {QStringLiteral("模板必须包含且仅包含一个媒体源节点"), QStringLiteral("Template must contain exactly one media source node")},
            {QStringLiteral("目标图必须包含且仅包含一个媒体源节点"), QStringLiteral("Target graph must contain exactly one media source node")},
            {QStringLiteral("媒体类型不兼容（模板需要 %1，目标为 %2）"), QStringLiteral("Media type mismatch (template requires %1, target is %2)")},
            {QStringLiteral("模板包含无法绑定到媒体源的处理节点"), QStringLiteral("Template contains a processing node that is not connected to its media source")},
            {QStringLiteral("模板节点的媒体类型不兼容（%1 不能处理 %2）"), QStringLiteral("Template node %1 cannot process %2 media")},
            {QStringLiteral("模板包含未知或未启用的插件节点"), QStringLiteral("Template contains an unknown or disabled plugin node")},
            {QStringLiteral("模板包含无效的数据连接"), QStringLiteral("Template contains an invalid data connection")},
            {QStringLiteral("模板的数据流存在循环，不能安全应用"), QStringLiteral("Template has cyclic data flow and cannot be applied safely")},
            {QStringLiteral("当前编辑器忙碌或只读，将跳过"), QStringLiteral("The active editor is busy or read-only; will be skipped")},
            {QStringLiteral("当前媒体有未保存修改，将跳过以保护编辑内容"), QStringLiteral("The active media has unsaved edits; it will be skipped to protect them")},
            {QStringLiteral("当前编辑器图与媒体快照不一致，将跳过"), QStringLiteral("The active editor graph differs from the media snapshot; will be skipped")},
            {QStringLiteral("媒体图无法读取，原方案已保留"), QStringLiteral("Could not read media graph; the original was kept")},
            {QStringLiteral("媒体图保存失败，原方案已保留"), QStringLiteral("Could not save media graph; the original was kept")},
            {QStringLiteral("模板已移除或无法读取，请重新选择"), QStringLiteral("Template was removed or could not be read; choose it again")},
            {QStringLiteral("所选 %1 项媒体 · 兼容 %2 项 · 其余目标会跳过"), QStringLiteral("%1 media selected · %2 compatible · remaining targets will be skipped")},
            {QStringLiteral("已将模板“%1”应用并保存到 %2 项媒体；跳过 %3 项。"), QStringLiteral("Applied template “%1” to %2 media items; skipped %3.")},
            {QStringLiteral("模板包含重复的节点标识"), QStringLiteral("Template contains duplicate node IDs")},
            {QStringLiteral("应用后的图无法通过结构校验：%1"), QStringLiteral("Applied graph failed structural validation: %1")},
            {QStringLiteral("生成的图未绑定到目标媒体"), QStringLiteral("The generated graph is not bound to the target media")},
            {QStringLiteral("生成的图与目标媒体不匹配，原方案已保留"), QStringLiteral("Generated graph does not match the target media; original kept")},
            {QStringLiteral("媒体图超过 16 MiB，原方案已保留"), QStringLiteral("Media graph exceeds 16 MiB; original kept")},
            {QStringLiteral("请先在项目媒体列表中选择媒体"), QStringLiteral("Select media in the project list first")},
            {QStringLiteral("快速配置草稿未应用，将跳过"), QStringLiteral("Unapplied quick-configuration draft; will be skipped")},
            {QStringLiteral("项目媒体记录无法读取，将跳过"), QStringLiteral("Project media record data is invalid; will be skipped")}
        };
        const auto found = extra.constFind(source);
        if (found != extra.cend()) translated = found.value();
    }
    QStringList markers;
    markers.reserve(arguments.size());
    for (qsizetype index = 1; index <= arguments.size(); ++index) {
        const auto marker = QStringLiteral("\x1fPM_%1\x1f").arg(index);
        translated.replace(QStringLiteral("%") + QString::number(index), marker);
        markers.append(marker);
    }
    for (qsizetype index = 0; index < arguments.size(); ++index)
        translated.replace(markers.at(index), arguments.at(index));
    return translated;
}

QString mediaTypeLabel(model::MediaType type) {
    switch (type) {
    case model::MediaType::video: return uiText(QStringLiteral("视频"));
    case model::MediaType::image: return uiText(QStringLiteral("图片"));
    case model::MediaType::audio: return uiText(QStringLiteral("音频"));
    }
    return {};
}

std::optional<model::MediaType> probedMediaType(const MediaRecord& record) {
    const auto type = record.metadata.value(QStringLiteral("media_type")).toString().toStdString();
    return model::mediaTypeFromName(type);
}

std::vector<std::size_t> mediaSourceIndices(const model::PipelineGraph& graph) {
    std::vector<std::size_t> result;
    for (std::size_t index = 0; index < graph.nodes.size(); ++index) {
        const auto& node = graph.nodes[index];
        if (!node.isGate() && node.type == model::PipelineStepType::start) result.push_back(index);
    }
    return result;
}

bool compatibleGraphForMedia(model::PipelineGraph& graph, model::MediaType inputType, QString* error) {
    if (error) error->clear();
    if (mediaSourceIndices(graph).size() != 1) {
        if (error) *error = projectMediaText(QStringLiteral("模板必须包含且仅包含一个媒体源节点"));
        return false;
    }
    std::map<std::string, std::size_t> nodes;
    std::map<std::string, std::vector<std::string>> incoming;
    std::map<std::string, std::vector<std::string>> outgoing;
    std::map<std::string, std::size_t> inDegree;
    for (std::size_t index = 0; index < graph.nodes.size(); ++index) {
        const auto& node = graph.nodes[index];
        if (!nodes.emplace(node.id, index).second) {
            if (error) *error = projectMediaText(QStringLiteral("模板包含重复的节点标识"));
            return false;
        }
        inDegree.emplace(node.id, 0);
    }
    for (const auto& connection : graph.connections) {
        if (connection.kind != "data") continue;
        if (!nodes.contains(connection.fromNodeId) || !nodes.contains(connection.toNodeId)) {
            if (error) *error = projectMediaText(QStringLiteral("模板包含无效的数据连接"));
            return false;
        }
        incoming[connection.toNodeId].push_back(connection.fromNodeId);
        outgoing[connection.fromNodeId].push_back(connection.toNodeId);
        ++inDegree[connection.toNodeId];
    }
    std::queue<std::string> ready;
    for (const auto& [id, degree] : inDegree) if (degree == 0) ready.push(id);
    std::map<std::string, model::MediaType> outputTypes;
    std::size_t visited = 0;
    while (!ready.empty()) {
        auto id = ready.front();
        ready.pop();
        ++visited;
        auto& node = graph.nodes.at(nodes.at(id));
        const auto parents = incoming[id];
        if (node.isGate()) {
            // Logic-only nodes do not participate in media type propagation.
        } else if (node.type == model::PipelineStepType::start) {
            outputTypes[id] = inputType;
        } else if (node.type == model::PipelineStepType::output) {
            if (!parents.empty()) {
                const auto parentType = outputTypes.find(parents.front());
                if (parentType == outputTypes.end()) {
                    if (error) *error = projectMediaText(QStringLiteral("模板包含无法绑定到媒体源的处理节点"));
                    return false;
                }
                outputTypes[id] = parentType->second;
            }
        } else {
            if (parents.empty()) {
                if (error) *error = projectMediaText(QStringLiteral("模板包含无法绑定到媒体源的处理节点"));
                return false;
            }
            std::vector<model::MediaType> parentTypes;
            parentTypes.reserve(parents.size());
            for (const auto& parent : parents) {
                const auto parentType = outputTypes.find(parent);
                if (parentType == outputTypes.end()) {
                    if (error) *error = projectMediaText(QStringLiteral("模板包含无法绑定到媒体源的处理节点"));
                    return false;
                }
                parentTypes.push_back(parentType->second);
            }
            const auto firstType = parentTypes.front();
            if (node.isGenericMedia()) {
                const auto sameType = std::ranges::all_of(parentTypes, [firstType](const auto type) { return type == firstType; });
                const auto supported = model::PipelineNode::genericSupportedKinds().find(node.type);
                if (!sameType || supported == model::PipelineNode::genericSupportedKinds().end() ||
                    std::ranges::find(supported->second, firstType) == supported->second.end() ||
                    (node.mediaKind() && node.mediaKind() != firstType)) {
                    if (error) *error = projectMediaText(QStringLiteral("模板节点的媒体类型不兼容（%1 不能处理 %2）"),
                                                        QStringList{QString::fromStdString(model::pipelineTypeName(node.type)), mediaTypeLabel(firstType)});
                    return false;
                }
                node.setGenericMediaType(firstType);
            } else {
                const auto accepted = node.inputTypes();
                if (accepted.empty()) {
                    if (error) *error = projectMediaText(QStringLiteral("模板包含未知或未启用的插件节点"));
                    return false;
                }
                for (const auto type : parentTypes) {
                    if (!accepted.contains(type)) {
                        if (error) *error = projectMediaText(QStringLiteral("模板节点的媒体类型不兼容（%1 不能处理 %2）"),
                                                            QStringList{QString::fromStdString(model::pipelineTypeName(node.type)), mediaTypeLabel(type)});
                        return false;
                    }
                }
            }
            if (const auto outputType = node.outputType()) {
                outputTypes[id] = *outputType;
            } else if (std::ranges::all_of(parentTypes, [firstType](const auto type) { return type == firstType; })) {
                outputTypes[id] = firstType;
            } else {
                if (error) *error = projectMediaText(QStringLiteral("模板包含无法绑定到媒体源的处理节点"));
                return false;
            }
        }
        for (const auto& child : outgoing[id]) {
            auto& degree = inDegree[child];
            if (degree > 0 && --degree == 0) ready.push(child);
        }
    }
    if (visited != graph.nodes.size()) {
        if (error) *error = projectMediaText(QStringLiteral("模板的数据流存在循环，不能安全应用"));
        return false;
    }
    return true;
}

bool pluginNodesAvailable(const model::PipelineGraph& graph, const EditorWorkspace* editor, QString* error) {
    for (const auto& node : graph.nodes) {
        if (node.type != model::PipelineStepType::plugin) continue;
        if (!editor || !node.params.is_object() || !node.params.contains("_plugin") || !node.params.at("_plugin").is_object()) {
            if (error) *error = projectMediaText(QStringLiteral("模板包含未知或未启用的插件节点"));
            return false;
        }
        const auto& envelope = node.params.at("_plugin");
        if (!envelope.contains("id") || !envelope.at("id").is_string() ||
            !envelope.contains("node") || !envelope.at("node").is_string() ||
            !envelope.contains("version") || !envelope.at("version").is_string() ||
            !envelope.contains("schema_version") || !envelope.at("schema_version").is_number_integer()) {
            if (error) *error = projectMediaText(QStringLiteral("模板包含未知或未启用的插件节点"));
            return false;
        }
        const auto catalog = editor->enabledPluginCatalog();
        const auto match = std::ranges::find_if(catalog, [&](const auto& plugin) {
            const auto& definition = plugin.definition;
            return plugin.pluginId == envelope.at("id").get<std::string>() &&
                   plugin.nodeId == envelope.at("node").get<std::string>() &&
                   definition.is_object() && definition.contains("version") &&
                   definition.contains("schema_version") &&
                   definition.at("version") == envelope.at("version") &&
                   definition.at("schema_version") == envelope.at("schema_version");
        });
        if (match == catalog.end()) {
            if (error) *error = projectMediaText(QStringLiteral("模板包含未知或未启用的插件节点"));
            return false;
        }
    }
    return true;
}

bool templateCompatibleWithMedia(const model::PipelineGraph& source, model::MediaType type,
                                 const EditorWorkspace* editor, QString* error) {
    if (source.extraFields.contains("container_sources")) {
        if (error) *error = projectMediaText(QStringLiteral("模板包含容器源，不能用于单条媒体记录"));
        return false;
    }
    if (!pluginNodesAvailable(source, editor, error)) return false;
    const auto quick = quickSequenceFromGraph(source);
    if (source.extraFields.contains("_ffmpegpp_quick_sequence_v1") && !quick) {
        if (error) *error = quick.errors.join(QLatin1Char('\n'));
        return false;
    }
    if (quick) {
        if (quick.sequence->mediaType != type) {
            if (error) *error = projectMediaText(QStringLiteral("媒体类型不兼容（模板需要 %1，目标为 %2）"),
                                                QStringList{mediaTypeLabel(quick.sequence->mediaType), mediaTypeLabel(type)});
            return false;
        }
        const auto errors = quickSequenceErrors(*quick.sequence, false);
        if (!errors.isEmpty()) { if (error) *error = errors.join(QLatin1Char('\n')); return false; }
        return true;
    }
    auto candidate = source.deepCopy();
    return compatibleGraphForMedia(candidate, type, error);
}

bool prepareTemplateGraph(const model::PipelineGraph& source, const model::PipelineGraph& current,
                          const MediaRecord& record, const EditorWorkspace* editor,
                          model::PipelineGraph* result, QString* error) {
    if (error) error->clear();
    if (!result) return false;
    const auto type = probedMediaType(record);
    if (!type) { if (error) *error = projectMediaText(QStringLiteral("媒体类型无法确认")); return false; }
    if (!belongsToMedia(current, record.id, record.path)) {
        if (error) *error = projectMediaText(QStringLiteral("目标图必须包含且仅包含一个媒体源节点"));
        return false;
    }
    const auto currentSources = mediaSourceIndices(current);
    if (currentSources.size() != 1) {
        if (error) *error = projectMediaText(QStringLiteral("目标图必须包含且仅包含一个媒体源节点"));
        return false;
    }
    if (!templateCompatibleWithMedia(source, *type, editor, error)) return false;

    const auto quickTemplate = quickSequenceFromGraph(source);
    if (quickTemplate) {
        const auto quickLive = quickSequenceFromGraph(current);
        if (!quickLive) { if (error) *error = quickLive.errors.join(QLatin1Char('\n')); return false; }
        auto sequence = *quickTemplate.sequence;
        const auto& liveSource = quickLive.sequence->source;
        sequence.source.id = liveSource.id;
        for (const auto* key : {"source_path", "filepath", "filename", "source_metadata", "file_media_type", "media_type"}) {
            sequence.source.params.erase(key);
            if (liveSource.params.contains(key)) sequence.source.params[key] = liveSource.params.at(key);
        }
        sequence.mediaType = quickLive.sequence->mediaType;
        sequence.source.extraFields = liveSource.extraFields;
        sequence.source.x = liveSource.x;
        sequence.source.y = liveSource.y;
        sequence.output.id = quickLive.sequence->output.id;
        sequence.output.extraFields = quickLive.sequence->output.extraFields;
        sequence.originalGraph = quickLive.sequence->originalGraph.deepCopy();
        auto generated = graphFromQuickSequence(sequence);
        if (!generated) { if (error) *error = generated.errors.join(QLatin1Char('\n')); return false; }
        *result = std::move(*generated.graph);
    } else {
        auto next = source.deepCopy();
        const auto templateSources = mediaSourceIndices(next);
        if (templateSources.size() != 1) {
            if (error) *error = projectMediaText(QStringLiteral("模板必须包含且仅包含一个媒体源节点"));
            return false;
        }
        const auto oldId = next.nodes.at(templateSources.front()).id;
        const auto newId = current.nodes.at(currentSources.front()).id;
        next.nodes.at(templateSources.front()).id = newId;
        for (auto& connection : next.connections) {
            if (connection.fromNodeId == oldId) connection.fromNodeId = newId;
            if (connection.toNodeId == oldId) connection.toNodeId = newId;
        }
        for (auto& block : next.logicBlocks) {
            for (auto& child : block.childNodeIds) if (child == oldId) child = newId;
            if (!block.params.contains("selections") || !block.params["selections"].is_array()) continue;
            for (auto& selection : block.params["selections"]) {
                if (selection.is_object() && selection.contains("nodeId") && selection["nodeId"].is_string() &&
                    selection["nodeId"].get<std::string>() == oldId) selection["nodeId"] = newId;
            }
        }
        next.documentId = current.documentId;
        QString compatibilityError;
        if (!compatibleGraphForMedia(next, *type, &compatibilityError)) {
            if (error) *error = compatibilityError;
            return false;
        }
        *result = std::move(next);
    }
    refreshMediaSource(*result, record);
    result->documentId = current.documentId;
    const auto validation = persistence::PersistenceService::validateDocument(*result);
    if (!validation.empty()) {
        if (error) *error = projectMediaText(QStringLiteral("应用后的图无法通过结构校验：%1"),
                                             {QString::fromStdString(validation.front())});
        return false;
    }
    if (!belongsToMedia(*result, record.id, record.path)) {
        if (error) *error = projectMediaText(QStringLiteral("生成的图未绑定到目标媒体"));
        return false;
    }
    return pluginNodesAvailable(*result, editor, error);
}

#include "project_media_cards.inc"

class ProjectMediaPage final : public QWidget {
public:
    ProjectMediaPage(EditorWorkspace* editor, QWidget* parent, std::function<void()> openEditor,
                     TaskQueue* queue, std::function<void()> openLibrary, std::function<void()> openQuickEditor,
                     std::function<void()> openNodeEditor)
        : QWidget(parent), editor_(editor), queue_(queue), openEditor_(std::move(openEditor)),
          openLibrary_(std::move(openLibrary)), openQuickEditor_(std::move(openQuickEditor)),
          openNodeEditor_(openNodeEditor ? std::move(openNodeEditor) : openEditor_) {
        setObjectName(QStringLiteral("project_media_page"));
        setAcceptDrops(true);
        auto* outer = new QVBoxLayout(this);
        outer->setContentsMargins(0, 0, 0, 0);
        auto* scroll = new QScrollArea(this);
        scroll->setObjectName(QStringLiteral("project_media_scroll"));
        scroll->setWidgetResizable(true);
        scroll->setFrameShape(QFrame::NoFrame);
        scroll->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        auto* content = new QWidget(scroll);
        content->setMinimumWidth(0);
        auto* body = new QVBoxLayout(content);
        scroll->setWidget(content);
        outer->addWidget(scroll);
        body->setContentsMargins(14, 14, 14, 6);
        body->setSpacing(8);
        selectAll_ = action(QStringLiteral("project_select_all"), QStringLiteral("全选"), [this] { toggleAll(); });
        invert_ = action(QStringLiteral("project_invert_selection"), QStringLiteral("反选"), [this] { invertSelection(); });
        searchAction_ = action(QStringLiteral("project_search"), QStringLiteral("搜索"), [this] {
            toolbar_->show();
            search_->setFocus(Qt::ShortcutFocusReason);
            search_->selectAll();
        });
        clearAll_ = action(QStringLiteral("project_clear_all"), QStringLiteral("移除全部"), [this] { confirmRemoval(false); });
        queueAll_ = action(QStringLiteral("queue_add_all"), QStringLiteral("全部加入队列"), [this] { enqueueReady(); });
        queueAll_->setIcon(theme::icon(theme::Icon::Queue));
        clearAll_->setIcon(theme::icon(theme::Icon::Trash));
        toolbar_ = new QWidget(content);
        auto* tools = new QHBoxLayout(toolbar_);
        tools->setContentsMargins(6, 0, 6, 0);
        tools->setSpacing(8);
        search_ = new QLineEdit(this);
        search_->setObjectName(QStringLiteral("project_media_search"));
        search_->setProperty(general_settings::translationDataProperty, true);
        search_->setAccessibleName(QStringLiteral("搜索媒体文件名"));
        search_->setPlaceholderText(QStringLiteral("搜索文件名"));
        search_->setClearButtonEnabled(true);
        searchAction_->setIcon(theme::icon(theme::Icon::Search));
        search_->addAction(searchAction_, QLineEdit::LeadingPosition);
        search_->setMinimumWidth(64);
        search_->setMaximumWidth(300);
        tools->addWidget(search_, 2);
        filter_ = new QComboBox(this);
        filter_->setObjectName(QStringLiteral("project_media_filter"));
        filter_->setProperty(general_settings::translationItemsProperty, true);
        filter_->setAccessibleName(QStringLiteral("媒体类型"));
        filter_->addItem(QStringLiteral("全部类型"), QString());
        filter_->addItem(QStringLiteral("视频"), QStringLiteral("video"));
        filter_->addItem(QStringLiteral("音频"), QStringLiteral("audio"));
        filter_->addItem(QStringLiteral("图片"), QStringLiteral("image"));
        auto* typeLabel = new QLabel(filter_->accessibleName(), this);
        typeLabel->setBuddy(filter_);
        tools->addWidget(typeLabel);
        tools->addWidget(filter_);
        tools->addStretch(1);
        auto* addMedia = tool(QStringLiteral("project_media_add"), theme::Icon::Plus, [this] { chooseFiles(); });
        addMedia->setToolTip(QStringLiteral("添加文件"));
        addMedia->setAccessibleName(QStringLiteral("添加文件"));
        tools->addWidget(addMedia);
        more_ = tool(QStringLiteral("project_media_actions"), theme::Icon::More, [this] {
            auto* menu = new QMenu(this);
            menu->setAttribute(Qt::WA_DeleteOnClose);
            menu->addAction(queueAll_);
            menu->addAction(clearAll_);
            menu->popup(more_->mapToGlobal(more_->rect().bottomLeft()));
        });
        tools->addWidget(more_);
        mode_ = tool(QStringLiteral("project_media_select"), theme::Icon::Select, [] {});
        mode_->setCheckable(true);
        tools->addWidget(mode_);
        start_ = tool(QStringLiteral("project_media_start"), theme::Icon::Play, [this] {
            if (!queue_) return;
            if (queue_->isPaused()) queue_->resumeScheduling();
            else if (queue_->isScheduling()) queue_->pauseScheduling();
            else if (!mode_->isChecked() || !selected_.isEmpty()) enqueueReady(mode_->isChecked() ? selected_ : QSet<QString>{}, true);
        });
        start_->setProperty("role", QStringLiteral("primary"));
        tools->addWidget(start_);
        body->addWidget(toolbar_);
        selectionTools_ = new QWidget(content);
        auto* selection = new QHBoxLayout(selectionTools_);
        selection->setContentsMargins(6, 0, 6, 0);
        auto* toggle = button(selectAll_->text(), QStringLiteral("project_select_all_button"), [this] { selectAll_->trigger(); });
        connect(selectAll_, &QAction::changed, toggle, [this, toggle] { toggle->setText(selectAll_->text()); });
        selection->addWidget(toggle);
        auto* invert = button(invert_->text(), QStringLiteral("project_invert_selection_button"), [this] { invert_->trigger(); });
        connect(invert_, &QAction::changed, invert, [this, invert] {
            invert->setText(invert_->text());
            invert->setToolTip(invert_->toolTip());
            invert->setEnabled(invert_->isEnabled());
        });
        selection->addWidget(invert);
        removeSelected_ = tool(QStringLiteral("project_media_remove_selected"), theme::Icon::Trash, [this] { confirmRemoval(true); });
        removeSelected_->setToolTip(QStringLiteral("移除所选"));
        removeSelected_->setAccessibleName(QStringLiteral("移除所选"));
        selection->addWidget(removeSelected_);
        selection->addStretch();
        batchApply_ = button({}, QStringLiteral("project_media_apply_template_batch"), [this] { chooseBatchTemplate(selected_); });
        selection->addWidget(batchApply_);
        body->addWidget(selectionTools_);
        list_ = new media_cards::Grid(this);
        list_->setObjectName(QStringLiteral("project_media_list"));
        list_->setProperty(general_settings::translationDataProperty, true);
        list_->setAccessibleName(QStringLiteral("项目媒体列表"));
        confirmationTimer_.setSingleShot(true);
        connect(&confirmationTimer_, &QTimer::timeout, this, [this] {
            list_->cards->confirming.clear();
            list_->viewport()->update();
        });
        list_->onAction = [this](const QString& id, media_cards::Hit hit, QPoint position) { cardAction(id, hit, position); };
        body->addWidget(list_, 1);
        connect(mode_, &QPushButton::toggled, this, [this](bool selecting) {
            list_->cards->selecting = selecting;
            list_->cards->confirming.clear();
            const QSignalBlocker guard(list_);
            list_->setSelectionMode(selecting ? QAbstractItemView::MultiSelection : QAbstractItemView::SingleSelection);
            if (!selecting) { selected_.clear(); saveDraft(); }
            syncSelection();
        });
        emptyPane_ = new QFrame(content);
        emptyPane_->setObjectName(QStringLiteral("project_media_drop"));
        auto* prompt = new QVBoxLayout(emptyPane_);
        prompt->setContentsMargins(20, 20, 20, 20);
        prompt->setSpacing(10);
        prompt->addStretch(4);
        artwork_ = tool(QStringLiteral("project_media_import"), theme::Icon::Upload, [this] { chooseFiles(); });
        artwork_->setAccessibleName(QStringLiteral("添加媒体文件"));
        artwork_->setToolTip(QStringLiteral("添加媒体文件"));
        artwork_->setFlat(true);
        artwork_->setIconSize({68, 68});
        artwork_->setFixedSize(104, 104);
        prompt->addWidget(artwork_, 0, Qt::AlignHCenter);
        empty_ = new QLabel(emptyPane_);
        empty_->setObjectName(QStringLiteral("project_media_empty"));
        empty_->setTextFormat(Qt::PlainText);
        empty_->setMinimumWidth(0);
        empty_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        empty_->setWordWrap(true);
        empty_->setAlignment(Qt::AlignCenter);
        prompt->addWidget(empty_);
        instruction_ = new QLabel(emptyPane_);
        instruction_->setAlignment(Qt::AlignCenter);
        instruction_->setWordWrap(true);
        instruction_->setProperty("role", QStringLiteral("muted"));
        prompt->addWidget(instruction_);
        prompt->addStretch(5);
        body->addWidget(emptyPane_, 1);
        status_ = new QLabel(this);
        status_->setObjectName(QStringLiteral("project_media_status"));
        status_->setContentsMargins(6, 0, 6, 0);
        status_->setProperty("role", QStringLiteral("muted"));
        status_->setProperty(general_settings::translationDataProperty, true);
        status_->setMinimumWidth(0);
        status_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        status_->setWordWrap(true);
        status_->setTextFormat(Qt::PlainText);
        body->addWidget(status_);
        cardMenu_ = new QMenu(this);
        cardMenu_->setObjectName(QStringLiteral("project_media_card_menu"));
        applyFile_ = cardMenu_->addAction(theme::icon(theme::Icon::Open), QString(), this, [this] { chooseNodeFile({currentId()}); });
        applyFile_->setObjectName(QStringLiteral("project_media_node_file"));
        open_ = cardMenu_->addAction(theme::icon(theme::Icon::Node), QString(), this, [this] { openRecord(currentId(), openNodeEditor_); });
        open_->setObjectName(QStringLiteral("project_media_open"));
        openQuick_ = cardMenu_->addAction(theme::icon(theme::Icon::Sliders), QStringLiteral("快速配置"), this, [this] { openRecord(currentId(), openQuickEditor_); });
        openQuick_->setObjectName(QStringLiteral("project_media_quick_config"));
        library_ = cardMenu_->addAction(theme::icon(theme::Icon::Library), QStringLiteral("应用配置库"), this, [this] { openRecord(currentId(), openLibrary_); });
        library_->setObjectName(QStringLiteral("project_media_apply_library"));
        cardMenu_->addSeparator();
        addOne_ = cardMenu_->addAction(theme::icon(theme::Icon::Queue), QString(), this, [this] { enqueueReady({currentId()}); });
        playOne_ = cardMenu_->addAction(theme::icon(theme::Icon::Play), QString(), this, [this] { startRecord(currentId()); });
        cardMenu_->addSeparator();
        cardMenu_->addAction(theme::icon(theme::Icon::Trash), QStringLiteral("移除记录"), this, [this] { confirmRemoval(true, {currentId()}); });
        auto* bottom = new QHBoxLayout;
        retry_ = button(QStringLiteral("重试失败项目"), QStringLiteral("project_media_retry"), [this] {
            for (auto& record : records_) if (record.state == QStringLiteral("failed")) {
                record.state = QStringLiteral("pending"); record.error.clear();
            }
            saveRecords(); render(); startPending();
        });
        cancel_ = button(QStringLiteral("取消探测"), QStringLiteral("project_media_cancel"), [this] { cancelProbe(); });
        bottom->addWidget(retry_);
        bottom->addWidget(cancel_);
        bottom->addStretch();
        body->addLayout(bottom);

        loadRecords();
        loadDraft();
        if (!selected_.isEmpty()) mode_->setChecked(true);
        else list_->setSelectionMode(QAbstractItemView::SingleSelection);
        connect(search_, &QLineEdit::textChanged, this, [this] { applyFilter(); saveDraft(); });
        connect(filter_, &QComboBox::currentIndexChanged, this, [this] { applyFilter(); saveDraft(); });
        connect(list_, &QListWidget::itemSelectionChanged, this, [this] {
            if (!mode_->isChecked()) return;
            const QSignalBlocker blocker(list_);
            for (int i = 0; i < list_->count(); ++i) {
                auto* item = list_->item(i);
                const auto id = item->data(idRole).toString();
                if (item->isSelected()) selected_.insert(id); else selected_.remove(id);
                item->setCheckState(item->isSelected() ? Qt::Checked : Qt::Unchecked);
            }
            saveDraft(); updateStatus();
        });
        connect(list_, &QListWidget::itemChanged, this, [this](QListWidgetItem* item) {
            const auto id = item->data(idRole).toString();
            const bool checked = item->checkState() == Qt::Checked;
            if (checked) selected_.insert(id); else selected_.remove(id);
            const QSignalBlocker blocker(list_);
            item->setSelected(checked);
            saveDraft(); updateStatus();
        });
        connect(list_, &QListWidget::currentItemChanged, this, [this] { updateStatus(); });
        connect(list_, &QListWidget::itemActivated, this, [this](QListWidgetItem* item) {
            if (!mode_->isChecked()) openRecord(item->data(idRole).toString(), openEditor_);
        });
        if (queue_) connect(queue_, &TaskQueue::tasksChanged, this, [this] { updateStatus(); });
        if (queue_) connect(queue_, &QObject::destroyed, this, [this] { queue_ = nullptr; updateStatus(); });
        if (editor_) {
            connect(editor_, &QObject::destroyed, this, [this] { editor_ = nullptr; cancelProbe(); updateStatus(); });
            connect(editor_, &EditorWorkspace::documentChanged, this, [this] { if (isVisible()) render(); });
        }
        retranslate();
        if (qApp) qApp->installEventFilter(this);
        render();
        QTimer::singleShot(0, this, [this] { startPending(); });
    }
    ~ProjectMediaPage() override {
        // The worker owns backend/settings/context values only. Watcher disconnection is
        // automatic; cancelling never waits for the backend or joins the worker on the GUI.
        if (request_) request_->cancel();
    }

    int importFiles(const QStringList& paths) {
        if (paths.isEmpty()) return 0; // A cancelled picker is a no-op.
        int added = 0;
        for (const auto& input : paths) {
            if (extensionKind(input).isEmpty() || !QFileInfo(input).isFile()) continue;
            const auto path = normalizedPath(input);
            if (path.isEmpty() || std::ranges::any_of(records_, [&](const auto& record) { return record.path == path; })) continue;
            MediaRecord record;
            record.id = QUuid::createUuid().toString(QUuid::WithoutBraces);
            record.path = path;
            fingerprint(record);
            records_.push_back(std::move(record));
            ++added;
        }
        if (added) {
            notice_ = {QStringLiteral("已添加 %1 个媒体文件"), {QString::number(added)}};
            // A restored filter must not make a just-added media file disappear.
            const QSignalBlocker searchGuard(search_), filterGuard(filter_);
            search_->clear();
            filter_->setCurrentIndex(0);
            saveDraft();
        }
        else notice_ = {QStringLiteral("没有新增媒体；重复、非媒体或不存在的文件已跳过")};
        saveRecords(); render(); startPending();
        if (added && list_->count() >= added) {
            auto* first = list_->item(list_->count() - added);
            list_->setCurrentItem(first, QItemSelectionModel::NoUpdate);
            list_->scrollToItem(first);
        }
        return added;
    }
protected:
    void showEvent(QShowEvent* event) override { QWidget::showEvent(event); render(); }
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
            static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == general_settings::revisionProperty) {
            retranslate(); render();
        }
        return QWidget::eventFilter(watched, event);
    }
    void dragEnterEvent(QDragEnterEvent* event) override {
        if (event->mimeData()->hasUrls()) for (const auto& url : event->mimeData()->urls())
            if (url.isLocalFile() && !extensionKind(url.toLocalFile()).isEmpty()) {
                setDragActive(true);
                event->acceptProposedAction();
                return;
            }
    }
    void dragLeaveEvent(QDragLeaveEvent* event) override {
        setDragActive(false);
        QWidget::dragLeaveEvent(event);
    }
    void dropEvent(QDropEvent* event) override {
        setDragActive(false);
        QStringList paths;
        for (const auto& url : event->mimeData()->urls()) if (url.isLocalFile()) paths << url.toLocalFile();
        if (importFiles(paths)) event->acceptProposedAction();
    }
private:
    void setDragActive(bool active) {
        for (QWidget* target : {emptyPane_, static_cast<QWidget*>(list_)}) {
            target->setProperty("dragActive", active);
            target->style()->unpolish(target);
            target->style()->polish(target);
            target->update();
        }
    }
    static constexpr int idRole = media_cards::idRole;
    QString currentId() const {
        const auto* item = list_->currentItem();
        return item && !item->isHidden() ? item->data(idRole).toString() : QString();
    }
    void retranslate() {
        translateWidgetTree(this);
        instruction_->setText(projectMediaText(QStringLiteral("或点击图标选择文件")));
        open_->setText(projectMediaText(QStringLiteral("手动编辑")));
        applyFile_->setText(projectMediaText(QStringLiteral("应用节点文件…")));
        addOne_->setText(projectMediaText(QStringLiteral("添加到队列")));
        playOne_->setText(projectMediaText(QStringLiteral("开始任务")));
        more_->setToolTip(projectMediaText(QStringLiteral("更多操作")));
        more_->setAccessibleName(more_->toolTip());
        invert_->setText(projectMediaText(QStringLiteral("反选")));
        invert_->setToolTip(projectMediaText(QStringLiteral("反转全部素材的选择状态，包括被筛选隐藏的素材。")));
        if (batchApply_) {
            batchApply_->setText(projectMediaText(QStringLiteral("批量应用模板")));
            batchApply_->setAccessibleName(projectMediaText(QStringLiteral("批量应用模板")));
            batchApply_->setAccessibleDescription(projectMediaText(QStringLiteral("选择一个模板后，将按页面当前选择的媒体逐条重新校验；不兼容或不可用的目标会跳过。")));
        }
    }
    template<class Callback> QAction* action(const QString& name, const QString& text, Callback callback) {
        auto* result = new QAction(text, this);
        result->setObjectName(name);
        addAction(result);
        connect(result, &QAction::triggered, this, std::move(callback));
        return result;
    }
    template<class Callback> QPushButton* button(const QString& text, const QString& name, Callback callback) {
        auto* result = new QPushButton(text, this);
        result->setObjectName(name);
        connect(result, &QPushButton::clicked, this, std::move(callback));
        return result;
    }
    template<class Callback> QPushButton* tool(const QString& name, theme::Icon symbol, Callback callback) {
        auto* result = button({}, name, std::move(callback));
        result->setFixedSize(38, 36);
        result->setIcon(theme::icon(symbol));
        result->setIconSize({19, 19});
        result->setCursor(Qt::PointingHandCursor);
        result->setProperty("mediaTool", true);
        return result;
    }
    const MediaRecord* currentRecord(const QString& id) const {
        const auto found = std::ranges::find_if(records_, [&](const auto& record) { return record.id == id; });
        return found == records_.end() ? nullptr : &*found;
    }
    bool sameRecordSnapshot(const MediaRecord& current, const MediaRecord& snapshot) const {
        return current.id == snapshot.id && current.path == snapshot.path && current.state == snapshot.state &&
               current.metadata == snapshot.metadata && current.size == snapshot.size && current.modified == snapshot.modified;
    }
    bool mediaRecordStillStored(const MediaRecord& record) const {
        const QSettings settings;
        QJsonArray items;
        if (!readProjectMediaItems(settings, &items)) return false;
        return std::ranges::any_of(items, [&](const auto& value) {
            const auto item = value.toObject();
            return item.value(QStringLiteral("id")).toString() == record.id &&
                   item.value(QStringLiteral("path")).toString() == record.path &&
                   item.value(QStringLiteral("state")).toString() == QStringLiteral("ready") &&
                   item.value(QStringLiteral("metadata")).toObject() == record.metadata &&
                   item.value(QStringLiteral("size")).toVariant().toLongLong() == record.size &&
                   item.value(QStringLiteral("modified")).toVariant().toLongLong() == record.modified;
        });
    }
    bool persistGraphSnapshot(const MediaRecord& record, const model::PipelineGraph& graph, QString* error) const {
        if (error) error->clear();
        const auto validation = persistence::PersistenceService::validateDocument(graph);
        if (!validation.empty() || !belongsToMedia(graph, record.id, record.path)) {
            if (error) *error = projectMediaText(QStringLiteral("生成的图与目标媒体不匹配，原方案已保留"));
            return false;
        }
        const auto bytes = QByteArray::fromStdString(graph.toJson().dump());
        if (bytes.size() > maxGraphBytes) {
            if (error) *error = projectMediaText(QStringLiteral("媒体图超过 16 MiB，原方案已保留"));
            return false;
        }
        if (!unchangedFile(record)) {
            if (error) *error = projectMediaText(QStringLiteral("源文件已更改，将跳过"));
            return false;
        }
        QSettings settings;
        QJsonArray items;
        if (!readProjectMediaItems(settings, &items)) {
            if (error) *error = projectMediaText(QStringLiteral("项目媒体记录无法读取，将跳过"));
            return false;
        }
        const bool stillPresent = std::ranges::any_of(items, [&](const auto& value) {
            const auto item = value.toObject();
            return item.value(QStringLiteral("id")).toString() == record.id &&
                   item.value(QStringLiteral("path")).toString() == record.path &&
                   item.value(QStringLiteral("state")).toString() == QStringLiteral("ready") &&
                   item.value(QStringLiteral("metadata")).toObject() == record.metadata &&
                   item.value(QStringLiteral("size")).toVariant().toLongLong() == record.size &&
                   item.value(QStringLiteral("modified")).toVariant().toLongLong() == record.modified;
        });
        if (!stillPresent) {
            if (error) *error = projectMediaText(QStringLiteral("记录已变化，将跳过"));
            return false;
        }
        const auto key = graphKey(record.id);
        const bool hadValue = settings.contains(key);
        const auto previous = settings.value(key);
        settings.setValue(key, bytes);
        settings.sync();
        if (settings.status() == QSettings::NoError) return true;
        if (hadValue) settings.setValue(key, previous); else settings.remove(key);
        settings.sync();
        if (error) *error = projectMediaText(QStringLiteral("媒体图保存失败，原方案已保留"));
        return false;
    }

    void cardAction(const QString& id, media_cards::Hit hit, QPoint global) {
        using media_cards::Hit;
        const auto* record = currentRecord(id);
        if (!record || confirmation_) return;
        const bool confirm = list_->cards->confirming == id;
        list_->cards->confirming.clear();
        confirmationTimer_.stop();
        list_->viewport()->update();
        switch (hit) {
        case Hit::Remove:
            if (confirm) removeRecords({id});
            else {
                list_->cards->confirming = id;
                confirmationTimer_.start(4000);
            }
            break;
        case Hit::Edit: openRecord(id, openNodeEditor_); break;
        case Hit::More: cardMenu_->popup(global); break;
        case Hit::Play: startRecord(id); break;
        case Hit::Configure:
            if (confirm) break;
            if (record->state != QStringLiteral("ready")) break;
            if (QSettings().contains(graphKey(id))) openRecord(id, openNodeEditor_);
            else chooseNodeFile({id});
            break;
        case Hit::None: break;
        }
    }
    void startRecord(const QString& id) {
        const auto* record = currentRecord(id);
        if (!record || record->state != QStringLiteral("ready") || !queue_ || queue_->isPaused()) return;
        if (!QSettings().contains(graphKey(id))) {
            cardMenu_->popup(list_->viewport()->mapToGlobal(list_->visualItemRect(list_->currentItem()).center()));
            return;
        }
        enqueueReady({id}, true);
    }
    void chooseNodeFile(const QSet<QString>& targets) {
        if (targets.empty() || targets.contains(QString())) return;
        if (picker_) { picker_->raise(); picker_->activateWindow(); return; }
        picker_ = new QFileDialog(this, projectMediaText(QStringLiteral("选择节点文件")));
        picker_->setObjectName(QStringLiteral("project_media_node_picker"));
        picker_->setAttribute(Qt::WA_DeleteOnClose);
        picker_->setFileMode(QFileDialog::ExistingFile);
        picker_->setNameFilter(projectMediaText(QStringLiteral("节点文件 (*.json)")));
        connect(picker_, &QFileDialog::fileSelected, this, [this, targets](const QString& path) {
            if (path.isEmpty()) return;
            persistence::PersistenceService reader;
            const auto document = QFileInfo(path).size() <= maxGraphBytes ? reader.loadJson(path) : std::nullopt;
            if (!document || document->readOnly || document->formatVersion > 3 || !hasProcessingNodes(document->graph)) {
                notice_ = {QStringLiteral("节点文件不可用，原方案已保留")};
                updateStatus();
                return;
            }
            chooseBatchTemplate(targets, &document->graph, QFileInfo(path).fileName());
        });
        picker_->open();
    }
    void chooseBatchTemplate(const QSet<QString>& targets, const model::PipelineGraph* file = nullptr,
                             const QString& filename = {}) {
        QStringList targetIds;
        std::vector<MediaRecord> snapshots;
        for (const auto& record : records_) {
            if (!targets.contains(record.id)) continue;
            targetIds.append(record.id);
            snapshots.push_back(record);
        }
        if (targetIds.isEmpty()) {
            notice_ = {QStringLiteral("请先在项目媒体列表中选择媒体")};
            updateStatus();
            return;
        }
        const auto templates = reusableGraphTemplateNames();
        if (!file && templates.empty()) { chooseNodeFile(targets); return; }

        QDialog dialog(this);
        dialog.setObjectName(QStringLiteral("project_media_batch_template_dialog"));
        dialog.setWindowTitle(projectMediaText(file ? QStringLiteral("应用节点文件") : QStringLiteral("批量应用模板")));
        dialog.setAccessibleName(dialog.windowTitle());
        dialog.setModal(true);
        dialog.setMinimumSize(460, 420);
        auto* layout = new QVBoxLayout(&dialog);
        auto* explanation = new QLabel(projectMediaText(QStringLiteral("选择模板或节点文件，确认后将替换并保存兼容媒体的方案。")), &dialog);
        explanation->setWordWrap(true);
        explanation->setTextFormat(Qt::PlainText);
        explanation->setProperty("role", QStringLiteral("muted"));
        layout->addWidget(explanation);

        auto* templateCombo = new QComboBox(&dialog);
        templateCombo->setObjectName(QStringLiteral("project_media_batch_template_choice"));
        templateCombo->setAccessibleName(projectMediaText(QStringLiteral("配置模板")));
        templateCombo->setProperty(general_settings::translationDataProperty, true);
        if (file) templateCombo->addItem(filename);
        else for (const auto& entry : templates) templateCombo->addItem(entry.second, entry.first);
        layout->addLayout(theme::comboRow(templateCombo, templateCombo->accessibleName()));
        auto* browse = new QPushButton(projectMediaText(QStringLiteral("选择节点文件")), &dialog);
        browse->setVisible(!file);
        layout->addWidget(browse);
        connect(browse, &QPushButton::clicked, &dialog, [&dialog] { dialog.done(2); });

        auto* previewHeading = new QLabel(projectMediaText(QStringLiteral("兼容性预览")), &dialog);
        previewHeading->setProperty("role", QStringLiteral("heading"));
        previewHeading->setAccessibleName(projectMediaText(QStringLiteral("兼容性预览")));
        layout->addWidget(previewHeading);
        auto* preview = new QListWidget(&dialog);
        preview->setObjectName(QStringLiteral("project_media_batch_compatibility"));
        preview->setAccessibleName(projectMediaText(QStringLiteral("所选媒体")));
        preview->setProperty(general_settings::translationDataProperty, true);
        preview->setSelectionMode(QAbstractItemView::NoSelection);
        preview->setWordWrap(true);
        layout->addWidget(preview, 1);
        auto* summary = new QLabel(&dialog);
        summary->setObjectName(QStringLiteral("project_media_batch_summary"));
        summary->setAccessibleName(projectMediaText(QStringLiteral("兼容性预览")));
        summary->setWordWrap(true);
        summary->setTextFormat(Qt::PlainText);
        layout->addWidget(summary);

        auto* buttons = new QDialogButtonBox(&dialog);
        auto* apply = buttons->addButton(projectMediaText(QStringLiteral("应用并保存")), QDialogButtonBox::AcceptRole);
        auto* cancel = buttons->addButton(uiText(QStringLiteral("取消")), QDialogButtonBox::RejectRole);
        apply->setObjectName(QStringLiteral("project_media_batch_apply_confirm"));
        apply->setAccessibleName(apply->text());
        cancel->setObjectName(QStringLiteral("project_media_batch_apply_cancel"));
        connect(buttons, &QDialogButtonBox::accepted, &dialog, &QDialog::accept);
        connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
        layout->addWidget(buttons);

        auto refreshPreview = [this, &targetIds, &snapshots, templateCombo, preview, summary, apply, file] {
            const auto templateId = templateCombo->currentData().toString();
            QString name;
            QString templateError;
            model::PipelineGraph templateGraph;
            const bool templateReady = file || readReusableGraphTemplate(templateId, &name, &templateGraph, &templateError);
            preview->clear();
            int compatible = 0;
            for (const auto& id : targetIds) {
                const auto snapshot = std::ranges::find_if(snapshots, [&](const auto& record) { return record.id == id; });
                const auto* current = currentRecord(id);
                QString reason;
                if (snapshot == snapshots.end() || !current || !sameRecordSnapshot(*current, *snapshot)) {
                    reason = projectMediaText(QStringLiteral("记录已变化，将跳过"));
                } else if (current->state != QStringLiteral("ready")) {
                    reason = projectMediaText(QStringLiteral("源文件不可用，将跳过"));
                } else if (!unchangedFile(*current)) {
                    reason = projectMediaText(QStringLiteral("源文件已更改，将跳过"));
                } else if (!mediaRecordStillStored(*current)) {
                    reason = projectMediaText(QStringLiteral("记录已变化，将跳过"));
                } else if (!templateReady) {
                    reason = templateError.isEmpty() ? projectMediaText(QStringLiteral("模板已移除或无法读取，请重新选择")) : templateError;
                } else if (const auto type = probedMediaType(*current); !type) {
                    reason = projectMediaText(QStringLiteral("媒体类型无法确认"));
                } else {
                    QString compatibilityError;
                    if (templateCompatibleWithMedia(file ? *file : templateGraph, *type, editor_, &compatibilityError)) {
                        ++compatible;
                        reason = projectMediaText(QStringLiteral("与模板兼容"));
                    } else {
                        reason = compatibilityError;
                    }
                }
                const auto label = QFileInfo(snapshot == snapshots.end() ? QString() : snapshot->path).fileName();
                auto* item = new QListWidgetItem(label + QStringLiteral(" · ") + reason, preview);
                item->setData(Qt::UserRole, id);
                item->setFlags(Qt::ItemIsEnabled);
            }
            summary->setText(projectMediaText(QStringLiteral("所选 %1 项媒体 · 兼容 %2 项 · 其余目标会跳过"),
                                              {QString::number(targetIds.size()), QString::number(compatible)}));
            apply->setEnabled(templateReady && compatible > 0);
        };
        connect(templateCombo, &QComboBox::currentIndexChanged, &dialog, refreshPreview);
        refreshPreview();
        const auto answer = dialog.exec();
        if (answer == 2) { chooseNodeFile(targets); return; }
        if (answer != QDialog::Accepted) return;
        applySelectedTemplate(templateCombo->currentData().toString(), targetIds, snapshots, file, filename);
    }

    void applySelectedTemplate(const QString& templateId, const QStringList& targetIds,
                               const std::vector<MediaRecord>& snapshots,
                               const model::PipelineGraph* file, const QString& filename) {
        QString templateName = filename;
        QString templateError;
        model::PipelineGraph templateGraph;
        std::vector<BatchFailure> failures;
        int applied = 0;
        bool recordsChanged = false;
        if (file) templateGraph = *file;
        const bool templateLoaded = file || readReusableGraphTemplate(templateId, &templateName, &templateGraph, &templateError);

        auto snapshotFor = [&](const QString& id) -> const MediaRecord* {
            const auto found = std::ranges::find_if(snapshots, [&](const auto& record) { return record.id == id; });
            return found == snapshots.end() ? nullptr : &*found;
        };
        auto fail = [&](const QString& name, const QString& reason) {
            failures.push_back({name, reason, true});
        };
        for (const auto& id : targetIds) {
            const auto* snapshot = snapshotFor(id);
            const auto* record = currentRecord(id);
            const auto name = QFileInfo(snapshot ? snapshot->path : (record ? record->path : id)).fileName();
            if (!snapshot || !record || !sameRecordSnapshot(*record, *snapshot)) {
                fail(name, projectMediaText(QStringLiteral("记录已变化，将跳过")));
                continue;
            }
            if (record->state != QStringLiteral("ready")) {
                fail(name, projectMediaText(QStringLiteral("源文件不可用，将跳过")));
                continue;
            }
            if (!unchangedFile(*record)) {
                auto mutableRecord = std::ranges::find_if(records_, [&](const auto& value) { return value.id == id; });
                if (mutableRecord != records_.end()) {
                    mutableRecord->state = QStringLiteral("failed");
                    mutableRecord->metadata = {};
                    mutableRecord->error = QStringLiteral("源文件已变化或不存在，请重试探测");
                    mutableRecord->errorIsUi = true;
                    recordsChanged = true;
                }
                fail(name, projectMediaText(QStringLiteral("源文件已更改，将跳过")));
                continue;
            }
            if (!mediaRecordStillStored(*record)) {
                fail(name, projectMediaText(QStringLiteral("记录已变化，将跳过")));
                continue;
            }
            if (!templateLoaded) {
                fail(name, templateError.isEmpty()
                    ? projectMediaText(QStringLiteral("模板已移除或无法读取，请重新选择")) : templateError);
                continue;
            }
            const auto type = probedMediaType(*record);
            QString compatibilityError;
            if (!type || !templateCompatibleWithMedia(templateGraph, *type, editor_, &compatibilityError)) {
                fail(name, type ? compatibilityError : projectMediaText(QStringLiteral("媒体类型无法确认")));
                continue;
            }

            QString readError;
            auto saved = readGraph(QSettings(), *record, &readError);
            if (!readError.isEmpty()) {
                fail(name, projectMediaText(QStringLiteral("媒体图无法读取，原方案已保留")) + QStringLiteral("：") + readError);
                continue;
            }
            auto current = saved ? std::move(*saved) : newMediaGraph(*record);
            refreshMediaSource(current, *record);
            if (!belongsToMedia(current, id, record->path)) {
                fail(name, projectMediaText(QStringLiteral("目标图必须包含且仅包含一个媒体源节点")));
                continue;
            }

            const bool active = editor_ && editor_->mediaId() == id;
            if (active) {
                if (editor_->sourcePath() != record->path) {
                    fail(name, projectMediaText(QStringLiteral("当前编辑器图与媒体快照不一致，将跳过")));
                    continue;
                }
                if (editor_->busy() || editor_->documentReadOnly()) {
                    fail(name, projectMediaText(QStringLiteral("当前编辑器忙碌或只读，将跳过")));
                    continue;
                }
                if (editor_->property(pendingQuickDraftProperty).toString() == id) {
                    fail(name, projectMediaText(QStringLiteral("快速配置草稿未应用，将跳过")));
                    continue;
                }
                if (editor_->dirty()) {
                    fail(name, projectMediaText(QStringLiteral("当前媒体有未保存修改，将跳过以保护编辑内容")));
                    continue;
                }
                if (editor_->commands()->graph().toJson() != current.toJson()) {
                    fail(name, projectMediaText(QStringLiteral("当前编辑器图与媒体快照不一致，将跳过")));
                    continue;
                }
            }

            model::PipelineGraph next;
            QString prepareError;
            if (!prepareTemplateGraph(templateGraph, current, *record, editor_, &next, &prepareError)) {
                fail(name, prepareError.isEmpty() ? projectMediaText(QStringLiteral("与模板不兼容，将跳过")) : prepareError);
                continue;
            }
            if (active) {
                if (next.toJson() == current.toJson()) {
                    ++applied;
                    continue;
                }
                const bool changed = editor_->commands()->edit(
                    [&](auto& graph) { graph = next; }, std::string("Apply configuration template"));
                if (!changed) {
                    fail(name, projectMediaText(QStringLiteral("媒体图保存失败，原方案已保留")));
                    continue;
                }
                QString saveError;
                if (!unchangedFile(*record) || !saveProjectMediaGraph(editor_, &saveError)) {
                    editor_->commands()->undo();
                    fail(name, saveError.isEmpty()
                        ? projectMediaText(QStringLiteral("媒体图保存失败，原方案已保留")) : saveError);
                    continue;
                }
                ++applied;
            } else {
                QString saveError;
                if (!persistGraphSnapshot(*record, next, &saveError)) {
                    fail(name, saveError.isEmpty()
                        ? projectMediaText(QStringLiteral("媒体图保存失败，原方案已保留")) : saveError);
                    continue;
                }
                ++applied;
            }
        }
        if (recordsChanged) saveRecords();
        notice_ = {QStringLiteral("已将模板“%1”应用并保存到 %2 项媒体；跳过 %3 项。"),
                   {templateName, QString::number(applied), QString::number(failures.size())}, std::move(failures)};
        render();
    }

public:
    void chooseFiles() {
        if (picker_) { picker_->raise(); picker_->activateWindow(); return; }
        picker_ = new QFileDialog(this, uiText(QStringLiteral("添加媒体文件")));
        picker_->setObjectName(QStringLiteral("project_media_picker"));
        picker_->setAttribute(Qt::WA_DeleteOnClose);
        picker_->setFileMode(QFileDialog::ExistingFiles);
        picker_->setNameFilter(uiText(QStringLiteral("媒体文件 (%1)")).arg(filePattern()));
        connect(picker_, &QFileDialog::filesSelected, this, [this](const QStringList& paths) { importFiles(paths); });
        picker_->open();
    }
private:
    void loadRecords() {
        const auto root = QJsonDocument::fromJson(QSettings().value(QLatin1String(project_media::itemsKey)).toByteArray()).object();
        if (root.value(QStringLiteral("version")).toInt() != 1) return;
        QSet<QString> seen;
        QSet<QString> ids;
        for (const auto& value : root.value(QStringLiteral("items")).toArray()) {
            const auto object = value.toObject();
            const auto storedPath = object.value(QStringLiteral("path")).toString();
            if (!QFileInfo(storedPath).isAbsolute() || extensionKind(storedPath).isEmpty()) continue;
            MediaRecord record;
            record.path = normalizedPath(storedPath);
            if (seen.contains(record.path)) continue;
            seen.insert(record.path);
            record.id = object.value(QStringLiteral("id")).toString();
            if (record.id.isEmpty() || ids.contains(record.id)) record.id = QUuid::createUuid().toString(QUuid::WithoutBraces);
            ids.insert(record.id);
            record.state = object.value(QStringLiteral("state")).toString();
            record.error = object.value(QStringLiteral("error")).toString();
            record.errorIsUi = object.value(QStringLiteral("errorIsUi")).toBool();
            record.metadata = object.value(QStringLiteral("metadata")).toObject();
            record.size = object.value(QStringLiteral("size")).toVariant().toLongLong();
            record.modified = object.value(QStringLiteral("modified")).toVariant().toLongLong();
            const auto kind = record.metadata.value(QStringLiteral("media_type")).toString();
            if (record.state != QStringLiteral("failed") &&
                (record.state != QStringLiteral("ready") || !unchangedFile(record) ||
                 (kind != QStringLiteral("video") && kind != QStringLiteral("audio") && kind != QStringLiteral("image")))) {
                record.state = QStringLiteral("pending"); record.metadata = {}; record.error.clear();
            }
            if (!QFileInfo(record.path).isFile()) {
                record.state = QStringLiteral("failed"); record.error = QStringLiteral("源文件不存在，请重新添加或重试"); record.errorIsUi = true;
            }
            records_.push_back(std::move(record));
        }
    }
    void saveRecords() {
        QJsonArray array;
        for (const auto& record : records_) array.append(QJsonObject {
            {QStringLiteral("id"), record.id}, {QStringLiteral("path"), record.path},
            {QStringLiteral("state"), record.state}, {QStringLiteral("error"), record.error},
            {QStringLiteral("errorIsUi"), record.errorIsUi},
            {QStringLiteral("metadata"), record.metadata}, {QStringLiteral("size"), record.size},
            {QStringLiteral("modified"), record.modified}});
        QSettings settings;
        settings.setValue(QLatin1String(project_media::itemsKey), QJsonDocument(QJsonObject {
            {QStringLiteral("version"), 1}, {QStringLiteral("items"), array}}).toJson(QJsonDocument::Compact));
        settings.sync();
        storageFailed_ = settings.status() != QSettings::NoError;
    }
    void loadDraft() {
        const auto draft = QJsonDocument::fromJson(QSettings().value(QLatin1String(project_media::draftKey)).toByteArray()).object();
        search_->setText(draft.value(QStringLiteral("query")).toString());
        const auto index = filter_->findData(draft.value(QStringLiteral("kind")).toString());
        filter_->setCurrentIndex(std::max(0, index));
        for (const auto& value : draft.value(QStringLiteral("selected")).toArray()) {
            const auto id = value.toString();
            if (std::ranges::any_of(records_, [&](const auto& record) { return record.id == id; })) selected_.insert(id);
        }
    }
    void saveDraft() {
        QJsonArray ids;
        for (const auto& record : records_) if (selected_.contains(record.id)) ids.append(record.id);
        QSettings settings;
        settings.setValue(QLatin1String(project_media::draftKey), QJsonDocument(QJsonObject {
            {QStringLiteral("query"), search_->text()}, {QStringLiteral("kind"), filter_->currentData().toString()},
            {QStringLiteral("selected"), ids}}).toJson(QJsonDocument::Compact));
        settings.sync();
        storageFailed_ = settings.status() != QSettings::NoError;
    }
    void render() {
        const QSignalBlocker blocker(list_);
        const auto current = currentId();
        const QSettings settings;
        list_->clear();
        for (const auto& record : records_) {
            const auto state = record.state == QStringLiteral("pending") ? uiText(QStringLiteral("等待探测…")) :
                               record.state == QStringLiteral("ready") ? metadataSummary(record) : uiText(QStringLiteral("探测失败：")) + (record.errorIsUi ? uiText(record.error) : record.error);
            auto* item = new QListWidgetItem(QFileInfo(record.path).fileName() + QLatin1Char('\n') + state, list_);
            item->setData(project_media::pathRole, record.path);
            item->setData(project_media::stateRole, record.state);
            item->setData(project_media::metadataRole, QJsonDocument(record.metadata).toJson(QJsonDocument::Compact));
            item->setData(idRole, record.id);
            item->setToolTip(record.path + QLatin1Char('\n') + state);
            const auto kind = mediaKind(record);
            const bool ready = record.state == QStringLiteral("ready");
            item->setData(media_cards::configuredRole, settings.contains(graphKey(record.id)));
            item->setData(media_cards::durationRole, ready ? media_cards::durationText(record) : QString());
            item->setData(media_cards::detailsRole, ready ? media_cards::detailsText(record) : state);
            if (ready && record.size > 0 && kind != QStringLiteral("audio")) {
                item->setData(media_cards::thumbnailRole, record.id + QLatin1Char('/') + QString::number(record.modified) + QLatin1Char('/') + QString::number(record.size));
            }
            item->setIcon(theme::icon(record.state == QStringLiteral("failed") ? theme::Icon::Warning :
                                      record.state == QStringLiteral("pending") ? theme::Icon::Clock :
                                      kind == QStringLiteral("audio") ? theme::Icon::Audio :
                                      kind == QStringLiteral("image") ? theme::Icon::Image : theme::Icon::Video));
            item->setFlags(item->flags() & ~(Qt::ItemIsUserCheckable | Qt::ItemIsDragEnabled | Qt::ItemIsDropEnabled));
            item->setCheckState(selected_.contains(record.id) ? Qt::Checked : Qt::Unchecked);
            item->setSelected(selected_.contains(record.id));
            if (record.id == current) list_->setCurrentItem(item, QItemSelectionModel::NoUpdate);
        }
        applyFilter();
    }
    void applyFilter() {
        const QSignalBlocker blocker(list_);
        const auto query = search_->text().trimmed();
        const auto kind = filter_->currentData().toString();
        int visible = 0;
        for (int i = 0; i < list_->count(); ++i) {
            const auto& record = records_[static_cast<std::size_t>(i)];
            const bool match = QFileInfo(record.path).fileName().contains(query, Qt::CaseInsensitive) && (kind.isEmpty() || mediaKind(record) == kind);
            list_->item(i)->setHidden(!match);
            if (match) ++visible;
        }
        empty_->setText(uiText(records_.empty() ? QStringLiteral("拖入视频、音频或图片") : QStringLiteral("没有匹配的媒体，请调整搜索或类型筛选。")));
        list_->setVisible(visible > 0);
        emptyPane_->setVisible(visible == 0);
        artwork_->setVisible(records_.empty());
        instruction_->setVisible(records_.empty());
        // The window remembers a pending focus request while a menu is closing
        // or the desktop is restoring the window. Keep its target visible.
        toolbar_->setVisible(!records_.empty() || !query.isEmpty() || !kind.isEmpty() || window()->focusWidget() == search_);
        open_->setVisible(visible > 0 && static_cast<bool>(openNodeEditor_));
        openQuick_->setVisible(visible > 0 && static_cast<bool>(openQuickEditor_));
        library_->setVisible(visible > 0 && static_cast<bool>(openLibrary_));
        if (records_.empty()) mode_->setChecked(false);
        updateStatus();
    }
    void updateStatus() {
        int ready = 0, pending = 0, failed = 0;
        for (const auto& record : records_) {
            ready += record.state == QStringLiteral("ready");
            pending += record.state == QStringLiteral("pending");
            failed += record.state == QStringLiteral("failed");
        }
        QStringList counts{projectMediaText(QStringLiteral("共 %1 项"), {QString::number(records_.size())})};
        if (mode_->isChecked()) counts << projectMediaText(QStringLiteral("已选 %1 项"), {QString::number(selected_.size())});
        if (pending) counts << projectMediaText(QStringLiteral("等待探测 %1 项"), {QString::number(pending)});
        if (failed) counts << projectMediaText(QStringLiteral("失败 %1 项"), {QString::number(failed)});
        auto text = counts.join(QStringLiteral(" · "));
        if (!notice_.source.isEmpty()) text += QLatin1Char('\n') + projectMediaText(notice_.source, notice_.arguments);
        for (const auto& failure : notice_.failures) {
            text += QLatin1Char('\n') + failure.name + QStringLiteral(" · ") +
                    (failure.errorIsUi ? projectMediaText(failure.error) : failure.error);
        }
        if (storageFailed_) text += QStringLiteral("\n") + uiText(QStringLiteral("媒体记录保存失败，请检查设置目录的写入权限。"));
        status_->setText(text);
        status_->setVisible(!records_.empty() || !notice_.source.isEmpty() || storageFailed_);
        setProperty("probeBusy", running_);
        setProperty("pendingCount", pending);
        setProperty("readyCount", ready);
        setProperty("failedCount", failed);
        selectAll_->setEnabled(!records_.empty());
        invert_->setEnabled(!records_.empty() && !confirmation_);
        selectAll_->setText(uiText(!records_.empty() && selected_.size() == static_cast<qsizetype>(records_.size()) ? QStringLiteral("取消全选") : QStringLiteral("全选")));
        clearAll_->setEnabled(!records_.empty() && !confirmation_);
        removeSelected_->setEnabled(!selected_.empty() && !confirmation_);
        const auto* current = list_->currentItem();
        const bool canOpen = editor_ && current && !current->isHidden() && current->data(project_media::stateRole) == QStringLiteral("ready");
        const bool selecting = mode_->isChecked();
        const bool paused = queue_ && queue_->isPaused();
        const bool scheduling = queue_ && queue_->isScheduling();
        selectionTools_->setVisible(selecting && !records_.empty());
        mode_->setEnabled(!records_.empty());
        mode_->setToolTip(projectMediaText(selecting ? QStringLiteral("退出选择模式") : QStringLiteral("选择模式")));
        mode_->setAccessibleName(mode_->toolTip());
        start_->setIcon(theme::primaryIcon(scheduling ? theme::Icon::Pause : theme::Icon::Play));
        start_->setAccessibleName(projectMediaText(paused ? QStringLiteral("继续任务") : scheduling ? QStringLiteral("暂停全部") :
                                               selecting ? QStringLiteral("开始选中") : QStringLiteral("全部开始")));
        start_->setToolTip(start_->accessibleName() + (scheduling ? QStringLiteral("\n") + projectMediaText(QStringLiteral("当前步骤完成后暂停，最后一步完成的任务会正常保存。")) : QString()));
        start_->setEnabled(queue_ && (paused || scheduling || (ready > 0 && (!selecting || !selected_.empty()))));
        list_->cards->hasQueue = queue_ && !paused;
        list_->cards->hasManualEditor = editor_ && static_cast<bool>(openNodeEditor_);
        list_->viewport()->update();
        applyFile_->setEnabled(canOpen);
        addOne_->setEnabled(canOpen && queue_);
        playOne_->setEnabled(canOpen && queue_ && !paused && current->data(media_cards::configuredRole).toBool());
        open_->setEnabled(canOpen && static_cast<bool>(openNodeEditor_));
        openQuick_->setEnabled(canOpen && static_cast<bool>(openQuickEditor_));
        library_->setEnabled(canOpen && static_cast<bool>(openLibrary_));
        batchApply_->setEnabled(!selected_.isEmpty());
        queueAll_->setEnabled(ready > 0 && queue_);
        retry_->setVisible(failed > 0);
        cancel_->setVisible(pending > 0);
        retry_->setEnabled(failed > 0 && editor_ && !running_);
        cancel_->setEnabled(pending > 0);
    }
    void syncSelection() {
        const QSignalBlocker guard(list_);
        for (int i = 0; i < list_->count(); ++i) {
            auto* item = list_->item(i);
            const bool checked = selected_.contains(item->data(idRole).toString());
            item->setSelected(checked);
            item->setCheckState(checked ? Qt::Checked : Qt::Unchecked);
        }
        updateStatus();
    }
    // Both actions address all top-level media, including search-hidden items.
    void toggleAll() {
        if (selected_.size() == static_cast<qsizetype>(records_.size())) selected_.clear();
        else for (const auto& record : records_) selected_.insert(record.id);
        saveDraft();
        if (mode_->isChecked()) syncSelection();
        else mode_->setChecked(true);
    }
    void invertSelection() {
        for (const auto& record : records_)
            if (!selected_.remove(record.id)) selected_.insert(record.id);
        if (selected_.isEmpty()) {
            mode_->setChecked(false);
            return;
        }
        saveDraft();
        if (mode_->isChecked()) syncSelection();
        else mode_->setChecked(true);
    }
    void confirmRemoval(bool selectedOnly, QSet<QString> ids = {}) {
        if (confirmation_) { confirmation_->raise(); return; }
        if (ids.empty()) for (const auto& record : records_) if (!selectedOnly || selected_.contains(record.id)) ids.insert(record.id);
        if (ids.empty()) return;
        confirmation_ = new QMessageBox(QMessageBox::Question, uiText(selectedOnly ? QStringLiteral("移除所选媒体") : QStringLiteral("移除全部媒体")),
            QString(), QMessageBox::Yes | QMessageBox::Cancel, this);
        setLocalizedText(confirmation_, QStringLiteral("确定移除 %1 条媒体记录？只移除项目记录，不会删除源文件。"), {QString::number(ids.size())});
        confirmation_->setObjectName(QStringLiteral("project_media_remove_confirmation"));
        confirmation_->setTextFormat(Qt::PlainText);
        confirmation_->setDefaultButton(QMessageBox::Cancel);
        confirmation_->setEscapeButton(QMessageBox::Cancel);
        confirmation_->button(QMessageBox::Yes)->setText(uiText(QStringLiteral("移除记录")));
        confirmation_->button(QMessageBox::Cancel)->setText(uiText(QStringLiteral("取消")));
        confirmation_->setAttribute(Qt::WA_DeleteOnClose);
        connect(confirmation_, &QMessageBox::finished, this, [this, ids](int result) {
            confirmation_ = nullptr;
            if (result == QMessageBox::Yes) removeRecords(ids);
            else updateStatus();
        });
        confirmation_->open();
        updateStatus();
    }
    void removeRecords(const QSet<QString>& ids) {
        std::erase_if(records_, [&](const auto& record) { return ids.contains(record.id); });
        QSettings snapshots;
        for (const auto& id : ids) snapshots.remove(graphKey(id));
        snapshots.sync();
        if (snapshots.status() != QSettings::NoError) storageFailed_ = true;
        selected_.subtract(ids);
        const bool anyPending = std::ranges::any_of(records_, [](const auto& record) { return record.state == QStringLiteral("pending"); });
        if (!anyPending && request_) request_->cancel();
        notice_ = {QStringLiteral("已移除媒体记录，源文件保留")};
        saveRecords(); saveDraft(); render();
    }
    void startPending() {
        if (running_) return;
        QStringList paths, ids;
        for (auto& record : records_) if (record.state == QStringLiteral("pending")) {
            if (!QFileInfo(record.path).isFile()) {
                record.state = QStringLiteral("failed"); record.error = QStringLiteral("源文件不存在"); record.errorIsUi = true; continue;
            }
            fingerprint(record);
            paths << record.path; ids << record.id;
        }
        if (paths.empty()) { saveRecords(); render(); return; }
        if (!editor_) {
            for (auto& record : records_) if (record.state == QStringLiteral("pending")) {
                record.state = QStringLiteral("failed"); record.error = QStringLiteral("编辑工作区不可用，可稍后重试"); record.errorIsUi = true;
            }
            saveRecords(); render(); return;
        }
        const auto backend = editor_->runtimeBackend();
        const auto settings = loadRuntimeSettings();
        request_ = std::make_shared<RuntimeRequestContext>();
        const auto context = request_;
        running_ = true;
        setProperty("ffmpegpp.keepResident", true);
        saveRecords(); render();
        auto* watcher = new QFutureWatcher<std::vector<Json>>(this);
        connect(watcher, &QFutureWatcher<std::vector<Json>>::finished, this, [this, watcher, context, ids] {
            const auto replies = watcher->result();
            watcher->deleteLater();
            running_ = false;
            setProperty("ffmpegpp.keepResident", false);
            request_.reset();
            if (!context->cancelled()) for (qsizetype index = 0; index < ids.size(); ++index) {
                auto found = std::ranges::find_if(records_, [&](const auto& record) { return record.id == ids[index]; });
                if (found == records_.end() || found->state != QStringLiteral("pending")) continue;
                const auto reply = static_cast<std::size_t>(index) < replies.size() ? replies[static_cast<std::size_t>(index)] : Json{};
                const auto data = reply.is_object() ? reply.find("data") : reply.end();
                bool success = reply.is_object() && reply.contains("success") && reply["success"] == true && data != reply.end() && data->is_object();
                const auto kind = success && data->contains("media_type") && (*data)["media_type"].is_string() ? (*data)["media_type"].get<std::string>() : std::string{};
                success = success && (kind == "video" || kind == "audio" || kind == "image");
                if (success && unchangedFile(*found)) {
                    found->metadata = QJsonDocument::fromJson(QByteArray::fromStdString(data->dump())).object();
                    found->state = QStringLiteral("ready"); found->error.clear();
                } else {
                    found->state = QStringLiteral("failed"); found->metadata = {};
                    const bool changed = !unchangedFile(*found);
                    const auto error = reply.is_object() && reply.contains("error") && reply["error"].is_string()
                        ? QString::fromStdString(reply["error"].get<std::string>()) : QString();
                    found->errorIsUi = changed || error.isEmpty();
                    found->error = changed ? QStringLiteral("探测期间源文件已变化，请重试") :
                        error.isEmpty() ? QStringLiteral("无法读取有效媒体信息") : error;
                }
            }
            saveRecords(); render();
            QTimer::singleShot(0, this, [this] { startPending(); });
        });
        watcher->setFuture(QtConcurrent::run([backend, settings, paths, context] {
            try { return probeRuntimePaths(backend, paths, settings, context); }
            catch (const std::exception&) { return std::vector<Json>(static_cast<std::size_t>(paths.size()), Json {{"success", false}}); }
        }));
    }
    void cancelProbe() {
        if (request_) request_->cancel();
        for (auto& record : records_) if (record.state == QStringLiteral("pending")) {
            record.state = QStringLiteral("failed"); record.error = QStringLiteral("已取消，可重试"); record.errorIsUi = true; record.metadata = {};
        }
        notice_ = {QStringLiteral("已取消媒体探测")};
        saveRecords(); render();
    }
    bool requireCurrentFile(MediaRecord& record) {
        if (unchangedFile(record)) return true;
        record.state = QStringLiteral("failed"); record.metadata = {};
        record.error = QStringLiteral("源文件已变化或不存在，请重试探测");
        record.errorIsUi = true;
        saveRecords(); render();
        return false;
    }
    void openRecord(const QString& id, std::function<void()> route) {
        const auto found = std::ranges::find_if(records_, [&](const auto& record) { return record.id == id; });
        if (found == records_.end() || found->state != QStringLiteral("ready") || !editor_ || !route) return;
        if (!requireCurrentFile(*found)) return;
        if (editor_->busy()) { notice_ = {QStringLiteral("编辑器忙碌，请稍后再试")}; updateStatus(); return; }
        const auto record = *found;
        if (editor_->mediaId() != id || editor_->sourcePath() != record.path) {
            QString error;
            auto saved = readGraph(QSettings(), record, &error);
            if (!error.isEmpty()) { notice_ = {error}; updateStatus(); return; }
            auto graph = saved ? std::move(*saved) : newMediaGraph(record);
            refreshMediaSource(graph, record);
            if (!editor_->openMediaGraph(id, graph, true)) {
                notice_ = {QStringLiteral("未切换媒体，原编辑内容已保留")}; updateStatus(); return;
            }
        } else if (!editor_->dirty() && !editor_->documentReadOnly() && !editor_->property(pendingQuickDraftProperty).isValid() &&
                   !matchesProbe(editor_->commands()->graph(), record.metadata)) {
            // Keep the current plan and both history stacks. Only an explicit save may replace its durable snapshot.
            auto graph = editor_->commands()->graph();
            refreshMediaSource(graph, record);
            editor_->commands()->setGraph(graph, false);
        }
        if (!editor_ || editor_->mediaId() != id || editor_->sourcePath() != record.path) {
            notice_ = {QStringLiteral("当前图与媒体不匹配，无法打开")}; updateStatus(); return;
        }
        route(); // Routing may delete the page.
    }
    void enqueueReady(const QSet<QString>& targets = {}, bool start = false) {
        if (!queue_ || (start && queue_->isPaused())) return;
        QStringList runnable;
        QSettings settings;
        std::vector<BatchFailure> failures;
        int added = 0;
        for (auto& record : records_) {
            if (!targets.empty() && !targets.contains(record.id)) continue;
            if (record.state != QStringLiteral("ready")) continue;
            const auto name = QFileInfo(record.path).fileName();
            if (!unchangedFile(record)) {
                record.state = QStringLiteral("failed"); record.metadata = {};
                record.error = QStringLiteral("源文件已变化或不存在，请重试探测"); record.errorIsUi = true;
                failures.push_back({name, record.error, true});
                continue;
            }
            QString error;
            auto graph = readGraph(settings, record, &error);
            if (editor_ && editor_->property(pendingQuickDraftProperty).toString() == record.id)
                error = QStringLiteral("快速配置有尚未应用的更改，请先应用或放弃草稿");
            else if (editor_ && editor_->mediaId() == record.id && editor_->dirty())
                error = QStringLiteral("有未保存编辑，请先保存媒体方案");
            if (!graph && error.isEmpty()) error = QStringLiteral("尚未配置");
            if (graph && error.isEmpty() && !hasProcessingNodes(*graph))
                error = QStringLiteral("尚未添加处理步骤");
            if (!error.isEmpty()) {
                failures.push_back({name, error, true});
            } else if (graph && queue_) {
                refreshMediaSource(*graph, record);
                if (start) {
                    // Reuse the pending snapshot for this exact graph. Do not
                    // accidentally dispatch unrelated plans already in the queue.
                    const auto snapshot = graph->toJson();
                    bool existing = false;
                    for (const auto& task : queue_->tasks()) {
                        if (task.plan.inputPath != record.path || task.plan.sourceGraph != snapshot) continue;
                        if (queue_->canStartTask(task)) { runnable.append(task.id); existing = true; }
                        else if (task.status == TaskStatus::pending || task.status == TaskStatus::running ||
                                 task.status == TaskStatus::cancelling || task.status == TaskStatus::uncertain) existing = true;
                    }
                    if (existing) continue;
                }
                const auto ids = queue_->enqueueGraph(*graph, record.path, &error);
                if (start) runnable.append(ids);
                added += ids.size();
                if (!error.isEmpty()) failures.push_back({name, error, false});
            }
        }
        if (start && !runnable.empty()) queue_->startTasks(runnable);
        saveRecords();
        notice_ = {QStringLiteral("已加入 %1 个任务 · 跳过 %2 项"),
                   {QString::number(added), QString::number(failures.size())}, std::move(failures)};
        render();
    }

    QPointer<EditorWorkspace> editor_;
    QPointer<TaskQueue> queue_;
    std::function<void()> openEditor_;
    std::function<void()> openLibrary_;
    std::function<void()> openQuickEditor_;
    std::function<void()> openNodeEditor_;
    QMenu* cardMenu_ = nullptr;
    QAction *open_ = nullptr, *openQuick_ = nullptr, *library_ = nullptr;
    QAction *applyFile_ = nullptr, *addOne_ = nullptr, *playOne_ = nullptr;
    QPushButton *batchApply_ = nullptr, *mode_ = nullptr, *start_ = nullptr, *more_ = nullptr;
    QTimer confirmationTimer_;
    std::vector<MediaRecord> records_;
    QSet<QString> selected_;
    std::shared_ptr<RuntimeRequestContext> request_;
    QPointer<QFileDialog> picker_;
    QPointer<QMessageBox> confirmation_;
    bool running_ = false;
    bool storageFailed_ = false;
    struct BatchFailure {
        QString name;
        QString error;
        bool errorIsUi;
    };
    struct Notice {
        QString source;
        QStringList arguments{};
        std::vector<BatchFailure> failures{};
    } notice_;
    QLineEdit* search_ = nullptr;
    QComboBox* filter_ = nullptr;
    media_cards::Grid* list_ = nullptr;
    QWidget* selectionTools_ = nullptr;
    QWidget* toolbar_ = nullptr;
    QWidget* emptyPane_ = nullptr;
    QPushButton* artwork_ = nullptr;
    QLabel* instruction_ = nullptr;
    QLabel* empty_ = nullptr;
    QLabel* status_ = nullptr;
    QPushButton* retry_ = nullptr;
    QPushButton* cancel_ = nullptr;
    QPushButton* removeSelected_ = nullptr;
    QAction* selectAll_ = nullptr;
    QAction* invert_ = nullptr;
    QAction* searchAction_ = nullptr;
    QAction* clearAll_ = nullptr;
    QAction* queueAll_ = nullptr;
};
} // namespace

QWidget* createProjectMediaPage(EditorWorkspace* editor, QWidget* parent, std::function<void()> openEditor,
                                std::function<void(const QStringList&)> enqueueFiles) {
    // A paths-only callback cannot safely submit several independent graphs.
    // Keep source compatibility for older embedders and disable batch admission.
    Q_UNUSED(enqueueFiles);
    return createProjectWorkflowPage(editor, parent, std::move(openEditor), nullptr, {});
}
QWidget* createProjectWorkflowPage(EditorWorkspace* editor, QWidget* parent, std::function<void()> openEditor,
                                   TaskQueue* queue, std::function<void()> openLibrary, std::function<void()> openQuickEditor,
                     std::function<void()> openNodeEditor) {
    return new ProjectMediaPage(editor, parent, std::move(openEditor), queue, std::move(openLibrary), std::move(openQuickEditor), std::move(openNodeEditor));
}
bool saveProjectMediaGraph(EditorWorkspace* editor, QString* error) {
    if (error) error->clear();
    auto reject = [&](const QString& text) { if (error) *error = uiText(text); return false; };
    if (!editor || editor->busy() || editor->documentReadOnly()) return reject(QStringLiteral("编辑器不可用、忙碌或文档只读"));
    const auto id = editor->mediaId();
    if (id.isEmpty()) return true;
    const auto graph = editor->commands()->graph();
    if (!editor->canSaveMediaGraph(id, graph) || !belongsToMedia(graph, id, editor->sourcePath()))
        return reject(QStringLiteral("方案或源文件与项目媒体不匹配，未覆盖保存"));
    QSettings settings;
    const auto root = QJsonDocument::fromJson(settings.value(QLatin1String(project_media::itemsKey)).toByteArray()).object();
    const auto items = root.value(QStringLiteral("items")).toArray();
    const bool found = std::any_of(items.constBegin(), items.constEnd(), [&](const auto& item) {
        const auto record = item.toObject();
        return record.value(QStringLiteral("id")).toString() == id && record.value(QStringLiteral("path")).toString() == editor->sourcePath();
    });
    if (!found) return reject(QStringLiteral("项目媒体已移除，当前图仍可另存为文档"));
    const auto bytes = QByteArray::fromStdString(graph.toJson().dump());
    if (bytes.size() > maxGraphBytes) return reject(QStringLiteral("媒体方案超过 16 MiB，未保存"));
    const auto key = graphKey(id);
    const auto previous = settings.value(key);
    settings.setValue(key, bytes);
    settings.sync();
    if (settings.status() != QSettings::NoError || !editor->acknowledgeMediaSave(id, graph)) {
        if (previous.isValid()) settings.setValue(key, previous); else settings.remove(key);
        settings.sync();
        return reject(QStringLiteral("媒体方案保存失败，编辑保留在当前图中"));
    }
    return true;
}
QString projectMediaQueueError(EditorWorkspace* editor) {
    if (!editor) return uiText(QStringLiteral("编辑工作区不可用，可稍后重试"));
    if (editor->property(pendingQuickDraftProperty).isValid())
        return uiText(QStringLiteral("快速配置有尚未应用的更改，请先应用或放弃草稿"));
    if (editor->mediaId().isEmpty()) return {};
    if (editor->dirty()) return uiText(QStringLiteral("有未保存编辑，请先保存媒体方案"));
    const QSettings settings;
    const auto items = QJsonDocument::fromJson(settings.value(QLatin1String(project_media::itemsKey)).toByteArray())
                           .object().value(QStringLiteral("items")).toArray();
    for (const auto& item : items) {
        const auto record = item.toObject();
        if (record.value(QStringLiteral("id")).toString() != editor->mediaId() ||
            record.value(QStringLiteral("path")).toString() != editor->sourcePath()) continue;
        const QFileInfo file(editor->sourcePath());
        if (record.value(QStringLiteral("state")).toString() != QStringLiteral("ready") || !file.isFile() ||
            file.size() != record.value(QStringLiteral("size")).toInteger(-1) ||
            file.lastModified().toMSecsSinceEpoch() != record.value(QStringLiteral("modified")).toInteger(-1))
            return uiText(QStringLiteral("源文件已变化或不存在，请重试探测"));
        const auto& graph = editor->commands()->graph();
        // Admission can bypass openRecord, or an undo can restore a pre-probe graph.
        if (!matchesProbe(graph, record.value(QStringLiteral("metadata")).toObject()))
            return uiText(QStringLiteral("媒体探测信息已更新，请重新打开媒体后再入队"));
        if (!hasProcessingNodes(graph)) return uiText(QStringLiteral("尚未添加处理步骤"));
        if (settings.value(graphKey(editor->mediaId())).toByteArray() != QByteArray::fromStdString(graph.toJson().dump()))
            return uiText(QStringLiteral("有未保存编辑，请先保存媒体方案"));
        return {};
    }
    return uiText(QStringLiteral("项目媒体已移除，当前图仍可另存为文档"));
}
void chooseProjectMediaFiles(QWidget* page) {
    if (auto* mediaPage = dynamic_cast<ProjectMediaPage*>(page)) mediaPage->chooseFiles();
}
int importProjectMediaFiles(QWidget* page, const QStringList& paths) {
    auto* mediaPage = dynamic_cast<ProjectMediaPage*>(page);
    return mediaPage ? mediaPage->importFiles(paths) : 0;
}
} // namespace ffmpegpp::app
