#include "persistence.h"

#include <QCryptographicHash>
#include <QDir>
#include <QUrl>
#include <QUuid>
#include <QFile>
#include <QFileInfo>
#include <QMessageBox>
#include <QSaveFile>
#include <QStandardPaths>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <limits>
#include <set>
#include <sstream>
#include <utility>

namespace ffmpegpp::persistence {
namespace {

constexpr int kCurrentDocumentVersion = 3;
constexpr int kNodeEditorMode = 1;
std::atomic<std::uint64_t> requestCounter{0};

Json objectOrEmpty(const Json& value) {
    return value.is_object() ? value : Json::object();
}

std::string asString(const Json& value) {
    return value.is_string() ? value.get<std::string>() : std::string{};
}

int asInt(const Json& value, int fallback) {
    if (!value.is_number_integer()) return fallback;
    const auto number = value.get<std::int64_t>();
    if (number < 0 || number > std::numeric_limits<int>::max()) return fallback;
    return static_cast<int>(number);
}

bool jsonBool(const Json& value, bool fallback = false) {
    return value.is_boolean() ? value.get<bool>() : fallback;
}

std::string joinErrors(const std::vector<std::string>& values) {
    std::ostringstream out;
    for (std::size_t i = 0; i < values.size(); ++i) {
        if (i) out << "; ";
        out << values[i];
    }
    return out.str();
}

bool graphReadOnly(const model::PipelineGraph& graph) {
    const auto& fields = graph.extraFields;
    return fields.contains("_fppx3_read_only") && fields.at("_fppx3_read_only") != false;
}

void validateValue(const Json& value, std::vector<std::string>& errors,
                   std::size_t& count, int depth = 0) {
    if (++count > 1'000'000) {
        if (count == 1'000'001) errors.emplace_back("文档超过 1000000 个值");
        return;
    }
    if (depth > 128) { errors.emplace_back("文档嵌套超过 128 层"); return; }
    if (value.is_number_float() && !std::isfinite(value.get<double>()))
        errors.emplace_back("文档数值必须有限");
    if (value.is_binary() || value.is_discarded()) errors.emplace_back("文档只能包含 JSON 值");
    if (value.is_structured()) for (const auto& child : value) {
        validateValue(child, errors, count, depth + 1);
        if (count > 1'000'000) break;
    }
}

} // namespace

std::vector<std::string> PersistenceService::validateDocument(const model::PipelineGraph& graph) {
    std::vector<std::string> errors;
    std::set<std::string> nodes, edges, blocks;
    std::size_t count = 0;
    auto identity = [&](const std::string& id, auto& ids, const char* kind) {
        if (id.empty() || !ids.insert(id).second)
            errors.emplace_back(std::string(kind) + " ID 为空或重复：" + id);
    };
    auto object = [&](const Json& value) {
        if (!value.is_object()) errors.emplace_back("文档参数及扩展必须是对象");
        validateValue(value, errors, count);
    };
    for (const auto& node : graph.nodes) {
        identity(node.id, nodes, "节点");
        if (node.unknownTypeName && node.unknownTypeName->empty()) errors.emplace_back("节点类型不能为空");
        if (!std::isfinite(node.x) || !std::isfinite(node.y)) errors.emplace_back("节点位置必须有限");
        object(node.params);
        object(node.extraFields);
    }
    for (const auto& edge : graph.connections) {
        identity(edge.id, edges, "连线");
        if (!nodes.contains(edge.fromNodeId) || !nodes.contains(edge.toNodeId))
            errors.emplace_back("连线引用缺失节点：" + edge.id);
        if (edge.kind.empty()) errors.emplace_back("连线类型不能为空");
        if (edge.order && *edge.order < 0) errors.emplace_back("连线顺序不能为负");
        object(edge.extraFields);
    }
    for (const auto& block : graph.logicBlocks) {
        identity(block.id, blocks, "逻辑块");
        if (block.unknownTypeName && block.unknownTypeName->empty()) errors.emplace_back("逻辑块类型不能为空");
        if (!std::isfinite(block.x) || !std::isfinite(block.y) ||
            !std::isfinite(block.width) || !std::isfinite(block.height))
            errors.emplace_back("逻辑块几何值必须有限");
        for (const auto& id : block.childNodeIds) if (!nodes.contains(id))
            errors.emplace_back("逻辑块引用缺失节点：" + id);
        if (block.type == model::LogicBlockType::selectiveLoop && block.params.is_object() &&
            block.params.contains("selections")) {
            const auto& selections = block.params.at("selections");
            if (!selections.is_array()) errors.emplace_back("selections 必须是对象数组");
            else for (const auto& selection : selections) {
                if (!selection.is_object()) errors.emplace_back("selections 成员必须是对象");
                else if (selection.contains("nodeId") &&
                         (!selection.at("nodeId").is_string() ||
                          !nodes.contains(selection.at("nodeId").get<std::string>())))
                    errors.emplace_back("selections 引用缺失节点");
            }
        }
        object(block.params);
        object(block.extraFields);
    }
    object(graph.extraFields);
    return errors;
}

Json Document::toJson() const {
    Json result = objectOrEmpty(extraFields);
    result["format"] = "ffmpegpp.qt-document";
    result["format_version"] = formatVersion;
    result["description"] = description;
    result["graph"] = graph.toJson();
    if (readOnly) result["read_only"] = true;
    return result;
}

Document Document::fromJson(const Json& json) {
    if (!json.is_object()) throw std::invalid_argument("文档 JSON 必须是对象");
    Document document;
    document.formatVersion = asInt(json.value("format_version", Json{}), 1);
    document.description = asString(json.value("description", Json{}));
    document.readOnly = jsonBool(json.value("read_only", Json{}));
    const Json* graphJson = nullptr;
    if (json.contains("graph")) graphJson = &json.at("graph");
    else graphJson = &json;
    document.graph = model::PipelineGraph::fromJson(*graphJson);
    const auto errors = PersistenceService::validateDocument(document.graph);
    if (!errors.empty()) throw std::invalid_argument(joinErrors(errors));
    document.readOnly = document.readOnly || graphReadOnly(document.graph);
    document.extraFields = json;
    document.extraFields.erase("format");
    document.extraFields.erase("format_version");
    document.extraFields.erase("description");
    document.extraFields.erase("graph");
    document.extraFields.erase("read_only");
    if (document.formatVersion > kCurrentDocumentVersion) document.readOnly = true;
    return document;
}

PersistenceService::PersistenceService(backend::BackendClient* backend)
    : backend_(backend) {
    anonymousDraftId_ = QUuid::createUuid().toString(QUuid::WithoutBraces);
    autosaveTimer_.setSingleShot(true);
    autosaveTimer_.setTimerType(Qt::PreciseTimer);
    QObject::connect(&autosaveTimer_, &QTimer::timeout, [this] { saveAutosaveNow(); });
}

PersistenceService::~PersistenceService() {
    autosaveTimer_.stop();
}

void PersistenceService::setCurrentGraph(model::PipelineGraph graph) {
    graph_ = std::move(graph);
    markDirty();
}

void PersistenceService::setDescription(std::string description) {
    description_ = std::move(description);
    markDirty();
}

bool PersistenceService::setError(std::string message) const {
    lastError_.message = std::move(message);
    return false;
}

Json PersistenceService::readJsonFile(const QString& path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        throw std::runtime_error(("无法打开文档：" + path).toStdString());
    }
    constexpr qint64 maxDocumentBytes = 16 * 1024 * 1024;
    if (file.size() > maxDocumentBytes) throw std::invalid_argument("文档超过 16 MiB 上限");
    const QByteArray bytes = file.read(maxDocumentBytes + 1);
    if (bytes.size() > maxDocumentBytes) throw std::invalid_argument("文档超过 16 MiB 上限");
    if (bytes.isEmpty()) throw std::invalid_argument("文档为空");
    try {
        return Json::parse(bytes.constData(), bytes.constData() + bytes.size());
    } catch (const std::exception& error) {
        throw std::invalid_argument(std::string("JSON 解析失败：") + error.what());
    }
}

bool PersistenceService::writeJsonFile(const QString& path, const Json& json,
                                        PersistenceError* error) {
    if (path.isEmpty()) {
        if (error) error->message = "已取消保存";
        return false;
    }
    QByteArray encoded;
    try {
        encoded = QByteArray::fromStdString(json.dump(2));
    } catch (const std::exception& exception) {
        if (error) error->message = std::string("文档编码失败：") + exception.what();
        return false;
    }
    if (encoded.size() > 16 * 1024 * 1024) {
        if (error) error->message = "文档超过 16 MiB 上限";
        return false;
    }
    QFileInfo info(path);
    if (!info.absoluteDir().exists() && !QDir().mkpath(info.absolutePath())) {
        if (error) error->message = "无法创建文档目录";
        return false;
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)) {
        if (error) error->message = "无法写入文档";
        return false;
    }
    if (file.write(encoded) != encoded.size() || !file.commit()) {
        if (error) error->message = "文档写入失败";
        return false;
    }
    return true;
}

bool PersistenceService::saveJson(const QString& path) const {
    Document document;
    document.graph = graph_;
    document.description = description_;
    return saveDocument(path, document);
}

bool PersistenceService::saveDocument(const QString& path, const Document& document) const {
    if (document.readOnly || document.formatVersion > kCurrentDocumentVersion || graphReadOnly(document.graph))
        return setError("未来格式文档只读，不能覆盖保存");
    auto errors = validateDocument(document.graph);
    std::size_t count = 0;
    validateValue(document.extraFields, errors, count);
    if (!errors.empty()) return setError(joinErrors(errors));
    PersistenceError error;
    if (!writeJsonFile(path, document.toJson(), &error)) {
        lastError_ = std::move(error);
        return false;
    }
    lastError_ = {};
    return true;
}

bool PersistenceService::saveJson(const QString& path, const model::PipelineGraph& graph,
                                  std::string description) const {
    Document document;
    document.graph = graph;
    document.description = std::move(description);
    return saveDocument(path, document);
}

std::optional<Document> PersistenceService::loadJson(const QString& path) const {
    try {
        Document document = Document::fromJson(readJsonFile(path));
        lastError_ = {};
        return document;
    } catch (const std::exception& error) {
        setError(error.what());
        return std::nullopt;
    }
}

std::string PersistenceService::nextRequestId() {
    const auto number = ++requestCounter;
    return "qt-persistence-" + std::to_string(number);
}

backend::BackendResult PersistenceService::request(const Json& requestJson) const {
    if (!backend_) {
        return backend::BackendResult{
            std::nullopt,
            backend::BackendError{backend::BackendErrorCode::backend_unavailable,
                                  "持久化后端未配置"}};
    }
    try {
        auto future = backend_->request(requestJson.dump(), backend::BackendTimeout{30'000});
        return future.get();
    } catch (const std::exception& error) {
        return backend::BackendResult{
            std::nullopt,
            backend::BackendError{backend::BackendErrorCode::transport_error, error.what()}};
    }
}

Json PersistenceService::responseData(const backend::BackendResult& response,
                                       PersistenceError* error) {
    if (!response.ok()) {
        if (error) {
            error->message = response.failure() ? response.failure()->message : "后端请求失败";
        }
        return Json::object();
    }
    try {
        const Json payload = Json::parse(response.value()->json);
        if (!payload.is_object()) throw std::invalid_argument("后端响应不是对象");
        if (!jsonBool(payload.value("success", Json{}))) {
            if (error) {
                *error = PersistenceError{asString(payload.value("error", Json{}))};
                if (error->message.empty()) error->message = "后端拒绝了请求";
            }
        }
        return objectOrEmpty(payload.value("data", Json{}));
    } catch (const std::exception& exception) {
        if (error) error->message = std::string("后端响应解析失败：") + exception.what();
        return Json::object();
    }
}

std::vector<std::string> PersistenceService::strings(const Json& value) {
    std::vector<std::string> output;
    if (!value.is_array()) return output;
    for (const auto& item : value) if (item.is_string()) output.push_back(item.get<std::string>());
    return output;
}

ExportReport PersistenceService::exportResponse(const backend::BackendResult& response,
                                                int expectedVersion) const {
    ExportReport report;
    PersistenceError error;
    const Json data = responseData(response, &error);
    report.formatVersion = asInt(data.value("format_version", Json{}), expectedVersion);
    report.errors = strings(data.value("errors", Json{}));
    report.warnings = strings(data.value("warnings", Json{}));
    if (!error.empty()) {
        report.error = report.errors.empty() ? error.message : joinErrors(report.errors);
        if (report.errors.empty()) report.errors.push_back(error.message);
        return report;
    }
    report.success = report.errors.empty();
    if (!report.success) report.error = joinErrors(report.errors);
    return report;
}

ExportReport PersistenceService::exportFppx(const QString& path,
                                            const ExportOptions& options) const {
    ExportReport failed;
    if (path.isEmpty()) {
        failed.cancelled = true;
        failed.error = "已取消导出";
        return failed;
    }
    const auto errors = validateDocument(graph_);
    if (!errors.empty() || graphReadOnly(graph_)) {
        failed.errors = errors;
        failed.error = errors.empty() ? "只读图不能导出覆盖" : joinErrors(errors);
        return failed;
    }
    if (!backend_) {
        failed.error = "持久化后端未配置";
        failed.errors.push_back(failed.error);
        return failed;
    }
    if (options.formatVersion > kCurrentDocumentVersion || options.formatVersion < 1) {
        failed.error = "不支持的文件格式版本";
        failed.errors.push_back(failed.error);
        return failed;
    }
    Json params = {
        {"path", path.toStdString()},
        {"mode", kNodeEditorMode},
        {"description", options.description},
        {"encrypted", options.encrypted},
        {"password", options.password},
        {"encrypt_algo", options.encryptAlgo},
        {"graph", graph_.toJson()},
    };
    backend::BackendResult response;
    if (options.formatVersion == 1) {
        response = request({{"id", nextRequestId()}, {"action", "fppx_legacy_export"}, {"params", params}});
    } else {
        params["format_version"] = options.formatVersion;
        response = request({{"id", nextRequestId()}, {"action", "fppx2_export"}, {"params", params}});
    }
    return exportResponse(response, options.formatVersion);
}

ImportReport PersistenceService::importResponse(const backend::BackendResult& response,
                                                const ImportOptions& options) const {
    ImportReport report;
    PersistenceError error;
    const Json data = responseData(response, &error);
    report.data = data;
    report.errors = strings(data.value("errors", Json{}));
    report.warnings = strings(data.value("warnings", Json{}));
    report.unknownTypeIds = strings(data.value("unknown_type_ids", Json{}));
    report.encrypted = jsonBool(data.value("encrypted", Json{}));
    report.forced = jsonBool(data.value("forced", Json{}), options.force);
    report.description = asString(data.value("description", Json{}));
    report.mode = asInt(data.value("mode", Json{}), 0);
    report.formatVersion = asInt(data.value("format_version", Json{}),
                                 jsonBool(data.value("is_new_format", Json{})) ? 2 : 1);
    report.readOnly = jsonBool(data.value("read_only", Json{})) ||
                      report.formatVersion > kCurrentDocumentVersion;
    report.needPassword = jsonBool(data.value("need_password", Json{}));
    if (report.needPassword) report.encrypted = true;
    if (!error.empty()) {
        report.error = report.errors.empty() ? error.message : joinErrors(report.errors);
        if (report.errors.empty()) report.errors.push_back(error.message);
        return report;
    }
    report.success = !report.needPassword && report.errors.empty();
    report.legacyConversionRequired = report.formatVersion == 1;
    if (data.contains("graph") && data.at("graph").is_object()) {
        try {
            report.graph = model::PipelineGraph::fromJson(data.at("graph"));
            const auto errors = validateDocument(*report.graph);
            if (!errors.empty()) throw std::invalid_argument(joinErrors(errors));
            report.readOnly = report.readOnly || graphReadOnly(*report.graph);
            // V3 preserves raw JSON and does not enumerate unknown IDs itself.
            for (const auto& node : report.graph->nodes) if (node.type == model::PipelineStepType::unknown) {
                const Json json = node.toJson();
                const auto id = json.contains("type_id")
                    ? (json.at("type_id").is_string() ? json.at("type_id").get<std::string>() : json.at("type_id").dump())
                    : node.unknownTypeName.value_or("unknown");
                if (std::find(report.unknownTypeIds.begin(), report.unknownTypeIds.end(), id) == report.unknownTypeIds.end())
                    report.unknownTypeIds.push_back(id);
            }
        } catch (const std::exception& exception) {
            report.success = false;
            report.error = std::string("节点图数据解析失败：") + exception.what();
            report.errors.push_back(report.error);
        }
    }
    return report;
}

ImportReport PersistenceService::importFppx(const QString& path,
                                            ImportOptions options) const {
    ImportReport report;
    lastError_ = {};
    if (path.isEmpty()) { report.cancelled = true; return report; }
    if (QFileInfo(path).suffix().compare("fppx", Qt::CaseInsensitive) != 0) {
        report.error = "请选择 .fppx 文件";
        report.errors.push_back(report.error);
        return report;
    }
    if (!backend_) {
        report.error = "持久化后端未配置";
        report.errors.push_back(report.error);
        return report;
    }
    auto call = [&] {
        // fppx_import routes legacy, V2 and V3; fppx2_import is V2-only.
        return importResponse(request({{"id", nextRequestId()}, {"action", "fppx_import"},
            {"params", {{"path", path.toStdString()}, {"force", options.force},
                        {"password", options.password}}}}), options);
    };
    report = call();
    bool passwordFlow = report.needPassword || !options.password.empty();
    while (report.needPassword || (!report.success && passwordFlow)) {
        report.retryPassword = true;
        if (!options.passwordRetryPrompt && !options.passwordPrompt) break;
        const auto password = options.passwordRetryPrompt
            ? options.passwordRetryPrompt(report.error.empty() ? joinErrors(report.errors) : report.error)
            : std::optional<std::string>(options.passwordPrompt());
        if (!password || password->empty()) { report.cancelled = true; return report; }
        options.password = *password;
        passwordFlow = true;
        report = call();
    }
    if (!report.success || report.needPassword) {
        if (!report.error.empty()) lastError_.message = report.error;
        return report;
    }
    if (!report.unknownTypeIds.empty() && !options.force) {
        if (!options.forcePrompt || !options.forcePrompt(report.unknownTypeIds)) {
            report.cancelled = static_cast<bool>(options.forcePrompt);
            return report;
        }
        options.force = true;
        report = call();
        if (!report.success) return report;
    }
    if (report.mode != kNodeEditorMode) {
        report.error = "这是快捷模式配置，请在配置库导入";
        return report;
    }
    if (report.legacyConversionRequired && !report.readOnly && report.graph && options.legacyPrompt) {
        report.legacyConfirmed = options.legacyPrompt(*report.graph, report.description);
        report.cancelled = !report.legacyConfirmed;
    }
    return report;
}

ImportReport PersistenceService::importAndApply(const QString& path,
                                                ImportOptions options) {
    ImportReport report = importFppx(path, std::move(options));
    if (report.canApply() && !applyImport(report)) {
        report.success = false;
        report.error = lastError_.message;
        report.errors.push_back(report.error);
    }
    return report;
}

bool PersistenceService::applyImport(const ImportReport& report) {
    if (!report.canApply()) return setError(report.readOnly ? "未来格式文档只读，不能载入编辑器" : "导入结果不包含可编辑节点图");
    const auto errors = validateDocument(*report.graph);
    if (!errors.empty()) return setError(joinErrors(errors));
    if (graphReadOnly(*report.graph)) return setError("含不支持扩展的图只读");
    importUndo_ = graph_.deepCopy();
    importUndoDescription_ = description_;
    graph_ = report.graph->deepCopy();
    description_ = report.description;
    lastError_ = {};
    markDirty();
    return true;
}

bool PersistenceService::undoImport() {
    if (!importUndo_) return setError("没有可撤销的导入操作");
    graph_ = std::move(*importUndo_);
    description_ = std::move(importUndoDescription_);
    importUndo_.reset();
    markDirty();
    lastError_ = {};
    return true;
}

void PersistenceService::setAutosavePath(QString path) {
    if (path != autosavePathOverride_) cancelAutosave();
    autosavePathOverride_ = std::move(path);
}

QString PersistenceService::fileIdentity(const QString& path, const QString& fallbackId) {
    if (path.isEmpty()) return QString::fromStdString(Json{"file", "id", fallbackId.toStdString()}.dump());
    const QString normalized = QDir::cleanPath(QFileInfo(path).absoluteFilePath());
    return QString::fromStdString(Json{"file", "uri", QUrl::fromLocalFile(normalized).toString(QUrl::FullyEncoded).toStdString()}.dump());
}

QString PersistenceService::containerIdentity(const QString& name, const QStringList& orderedSources) {
    Json sources = Json::array();
    for (const auto& source : orderedSources) sources.push_back(source.toStdString());
    return QString::fromStdString(Json{"container", name.toStdString(), sources}.dump());
}

bool PersistenceService::setAutosaveIdentity(const QString& kind, const QString& objectId,
                                           const QString& directory) {
    if (kind.isEmpty() || objectId.isEmpty()) return setError("草稿需要稳定的对象类型和标识");
    const QString identity = QString::fromStdString(Json{kind.toStdString(), objectId.toStdString()}.dump());
    if (identity == autosaveIdentity_ && directory == autosaveDirectory_ && autosavePathOverride_.isEmpty()) return true;
    if (autosavePending() && !saveAutosaveNow()) return false;
    cancelAutosave();
    autosavePathOverride_.clear();
    autosaveIdentity_ = identity;
    autosaveDirectory_ = directory;
    lastError_ = {};
    return true;
}

QString PersistenceService::autosavePath() const {
    if (!autosavePathOverride_.isEmpty()) return autosavePathOverride_;
    const QString directory = autosaveDirectory_.isEmpty()
        ? QDir(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)).filePath("pipeline_autosave")
        : autosaveDirectory_;
    const auto identity = autosaveIdentity_.isEmpty() ? anonymousDraftId_ : autosaveIdentity_;
    const auto digest = QCryptographicHash::hash(identity.toUtf8(), QCryptographicHash::Sha256).toHex();
    return QDir(directory).filePath("draft_" + QString::fromLatin1(digest) + ".json");
}

void PersistenceService::setAutosaveEnabled(bool enabled) {
    autosaveEnabled_ = enabled;
    if (!enabled) cancelAutosave();
}

void PersistenceService::setAutosaveIntervalMs(int intervalMs) {
    const auto clamped = std::clamp(intervalMs, 1, 300000);
    if (autosaveIntervalMs_ == clamped) return;
    autosaveIntervalMs_ = clamped;
    if (autosaveTimer_.isActive()) autosaveTimer_.start(autosaveIntervalMs_);
}

bool PersistenceService::clearAutosave() {
    cancelAutosave();
    const QString path = autosavePath();
    if (QFileInfo::exists(path) && !QFile::remove(path)) return setError("无法清除当前对象草稿");
    lastError_ = {};
    return true;
}

void PersistenceService::markDirty() {
    if (autosaveEnabled_) autosaveTimer_.start(autosaveIntervalMs_);
}

void PersistenceService::cancelAutosave() {
    autosaveTimer_.stop();
}

Json PersistenceService::autosaveJson() const {
    Document document;
    document.graph = graph_;
    document.description = description_;
    Json result = document.toJson();
    result["autosave"] = true;
    if (!autosaveIdentity_.isEmpty()) result["autosave_identity"] = autosaveIdentity_.toStdString();
    return result;
}

void PersistenceService::setAutosaveWrittenCallback(std::function<void(const QString&)> callback) {
    autosaveWritten_ = std::move(callback);
}

bool PersistenceService::saveAutosaveNow() {
    autosaveTimer_.stop();
    PersistenceError error;
    const auto errors = validateDocument(graph_);
    if (!errors.empty()) return setError(joinErrors(errors));
    if (graphReadOnly(graph_)) return setError("只读图不写入草稿");
    const auto path = autosavePath();
    if (!writeJsonFile(path, autosaveJson(), &error)) {
        lastError_ = std::move(error);
        return false;
    }
    lastError_ = {};
    if (autosaveWritten_) autosaveWritten_(path);
    return true;
}

bool PersistenceService::hasAutosave() const {
    return QFileInfo::exists(autosavePath()) && QFileInfo(autosavePath()).size() > 0;
}

bool PersistenceService::restoreAutosave() {
    const auto document = loadJson(autosavePath());
    if (!document) return false;
    if (!autosaveIdentity_.isEmpty() && document->extraFields.value("autosave_identity", Json{}) != autosaveIdentity_.toStdString())
        return setError("草稿不属于当前编辑对象");
    if (document->readOnly) return setError("自动草稿来自未来格式，只能只读查看");
    graph_ = document->graph.deepCopy();
    description_ = document->description;
    cancelAutosave();
    lastError_ = {};
    return true;
}

bool PersistenceService::recoverAutosave(const std::function<bool()>& shouldRestore) {
    if (!hasAutosave() || !shouldRestore || !shouldRestore()) return false;
    return restoreAutosave();
}

void PersistenceService::showError(QWidget* parent, const QString& title,
                                   const PersistenceError& error) {
    QMessageBox::critical(parent, title, QString::fromUtf8(error.message.c_str()));
}

} // namespace ffmpegpp::persistence
