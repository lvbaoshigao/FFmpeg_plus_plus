#include "project_media.h"

#include "editor_workspace.h"
#include "general_settings.h"
#include "runtime_settings.h"
#include "quick_mode.h"
#include "task_queue.h"

#include <QAction>
#include <QAbstractButton>
#include <QByteArray>
#include <QDateTime>
#include <QComboBox>
#include <QDir>
#include <QDynamicPropertyChangeEvent>
#include <QApplication>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QFileDialog>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QGridLayout>
#include <QHBoxLayout>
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
#include <QSet>
#include <QSettings>
#include <QSignalBlocker>
#include <QStyle>
#include <QTimer>
#include <QUuid>
#include <QVBoxLayout>
#include <QtConcurrentRun>

#include <algorithm>
#include <cmath>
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

class ProjectMediaPage final : public QWidget {
public:
    ProjectMediaPage(EditorWorkspace* editor, QWidget* parent, std::function<void()> openEditor,
                     TaskQueue* queue, std::function<void()> openLibrary, std::function<void()> openQuickEditor)
        : QWidget(parent), editor_(editor), queue_(queue), openEditor_(std::move(openEditor)),
          openLibrary_(std::move(openLibrary)), openQuickEditor_(std::move(openQuickEditor)) {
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
        body->setContentsMargins(24, 24, 24, 24);
        body->setSpacing(12);
        auto* title = new QLabel(QStringLiteral("项目"), this);
        title->setObjectName(QStringLiteral("page_heading"));
        title->setTextFormat(Qt::PlainText);
        title->setWordWrap(true);
        title->setMinimumWidth(0);
        title->setProperty("role", QStringLiteral("heading"));
        body->addWidget(title);
        auto* detail = new QLabel(QStringLiteral("添加视频、音频或图片，探测完成后点击媒体进入编辑器。也可拖入本地文件。"), this);
        detail->setWordWrap(true);
        detail->setTextFormat(Qt::PlainText);
        detail->setMinimumWidth(0);
        detail->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        detail->setProperty("role", QStringLiteral("muted"));
        body->addWidget(detail);

        selectAll_ = action(QStringLiteral("project_select_all"), QStringLiteral("全选"), [this] { toggleAll(); });
        searchAction_ = action(QStringLiteral("project_search"), QStringLiteral("搜索"), [this] {
            search_->setFocus(Qt::ShortcutFocusReason);
            search_->selectAll();
        });
        clearAll_ = action(QStringLiteral("project_clear_all"), QStringLiteral("移除全部"), [this] { confirmRemoval(false); });
        queueAll_ = action(QStringLiteral("queue_add_all"), QStringLiteral("全部加入队列"), [this] { enqueueReady(); });

        auto* first = new QHBoxLayout;
        auto* addMedia = button(QStringLiteral("添加文件"), QStringLiteral("project_media_import"), [this] { chooseFiles(); });
        addMedia->setProperty("role", QStringLiteral("primary"));
        first->addWidget(addMedia);
        first->addWidget(actionButton(searchAction_));
        first->addStretch();
        first->addWidget(actionButton(queueAll_));
        body->addLayout(first);
        search_ = new QLineEdit(this);
        search_->setObjectName(QStringLiteral("project_media_search"));
        search_->setProperty(general_settings::translationDataProperty, true);
        search_->setAccessibleName(QStringLiteral("搜索媒体文件名"));
        search_->setPlaceholderText(QStringLiteral("搜索文件名"));
        search_->setClearButtonEnabled(true);
        body->addWidget(search_);
        auto* tools = new QHBoxLayout;
        filter_ = new QComboBox(this);
        filter_->setObjectName(QStringLiteral("project_media_filter"));
        filter_->setProperty(general_settings::translationItemsProperty, true);
        filter_->setAccessibleName(QStringLiteral("媒体类型"));
        filter_->addItem(QStringLiteral("全部类型"), QString());
        filter_->addItem(QStringLiteral("视频"), QStringLiteral("video"));
        filter_->addItem(QStringLiteral("音频"), QStringLiteral("audio"));
        filter_->addItem(QStringLiteral("图片"), QStringLiteral("image"));
        tools->addWidget(filter_);
        tools->addWidget(actionButton(selectAll_));
        removeSelected_ = button(QStringLiteral("移除所选"), QStringLiteral("project_media_remove_selected"), [this] { confirmRemoval(true); });
        tools->addWidget(removeSelected_);
        tools->addWidget(actionButton(clearAll_));
        tools->addStretch();
        body->addLayout(tools);
        list_ = new QListWidget(this);
        list_->setObjectName(QStringLiteral("project_media_list"));
        list_->setProperty(general_settings::translationDataProperty, true);
        list_->setAccessibleName(QStringLiteral("项目媒体列表"));
        list_->setSelectionMode(QAbstractItemView::ExtendedSelection);
        list_->setAlternatingRowColors(true);
        list_->setWordWrap(true);
        list_->setTextElideMode(Qt::ElideMiddle);
        list_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        list_->setMinimumHeight(180);
        body->addWidget(list_, 1);
        empty_ = new QLabel(this);
        empty_->setObjectName(QStringLiteral("project_media_empty"));
        empty_->setWordWrap(true);
        empty_->setTextFormat(Qt::PlainText);
        empty_->setMinimumWidth(0);
        empty_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        empty_->setAlignment(Qt::AlignCenter);
        body->addWidget(empty_, 1);
        status_ = new QLabel(this);
        status_->setObjectName(QStringLiteral("project_media_status"));
        status_->setWordWrap(true);
        status_->setProperty(general_settings::translationDataProperty, true);
        status_->setMinimumWidth(0);
        status_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        status_->setTextFormat(Qt::PlainText);
        body->addWidget(status_);
        auto* mediaActions = new QGridLayout;
        open_ = button(QStringLiteral("打开编辑器"), QStringLiteral("project_media_open"), [this] { openRecord(currentId(), openEditor_); });
        openQuick_ = button(QStringLiteral("快速配置"), QStringLiteral("project_media_quick_config"), [this] { openRecord(currentId(), openQuickEditor_); });
        library_ = button(QStringLiteral("应用配置库"), QStringLiteral("project_media_apply_library"), [this] { openRecord(currentId(), openLibrary_); });
        mediaActions->addWidget(open_, 0, 0);
        mediaActions->addWidget(openQuick_, 0, 1);
        mediaActions->addWidget(library_, 1, 0, 1, 2);
        openQuick_->setVisible(static_cast<bool>(openQuickEditor_));
        library_->setVisible(static_cast<bool>(openLibrary_));
        body->addLayout(mediaActions);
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
        connect(search_, &QLineEdit::textChanged, this, [this] { applyFilter(); saveDraft(); });
        connect(filter_, &QComboBox::currentIndexChanged, this, [this] { applyFilter(); saveDraft(); });
        connect(list_, &QListWidget::itemSelectionChanged, this, [this] {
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
        connect(list_, &QListWidget::itemActivated, this, [this](QListWidgetItem* item) { openRecord(item->data(idRole).toString(), openEditor_); });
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
        if (added) notice_ = {QStringLiteral("已添加 %1 个媒体文件"), {QString::number(added)}};
        else notice_ = {QStringLiteral("没有新增媒体；重复、非媒体或不存在的文件已跳过")};
        saveRecords(); render(); startPending();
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
            if (url.isLocalFile() && !extensionKind(url.toLocalFile()).isEmpty()) { event->acceptProposedAction(); return; }
    }
    void dropEvent(QDropEvent* event) override {
        QStringList paths;
        for (const auto& url : event->mimeData()->urls()) if (url.isLocalFile()) paths << url.toLocalFile();
        if (importFiles(paths)) event->acceptProposedAction();
    }
private:
    static constexpr int idRole = Qt::UserRole + 3;
    QString currentId() const {
        const auto* item = list_->currentItem();
        return item && !item->isHidden() ? item->data(idRole).toString() : QString();
    }
    void retranslate() { translateWidgetTree(this); }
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
    QPushButton* actionButton(QAction* value) {
        auto* result = button(value->text(), value->objectName() + QStringLiteral("_button"), [value] { value->trigger(); });
        connect(value, &QAction::changed, result, [value, result] { result->setEnabled(value->isEnabled()); result->setText(value->text()); });
        return result;
    }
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
            item->setIcon(style()->standardIcon(record.state == QStringLiteral("failed") ? QStyle::SP_MessageBoxWarning : QStyle::SP_FileIcon));
            item->setFlags(item->flags() | Qt::ItemIsUserCheckable);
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
        empty_->setText(uiText(records_.empty() ? QStringLiteral("尚未添加媒体。点击“添加文件”或拖入本地媒体。") : QStringLiteral("没有匹配的媒体，请调整搜索或类型筛选。")));
        list_->setVisible(visible > 0);
        empty_->setVisible(visible == 0);
        open_->setVisible(visible > 0 && static_cast<bool>(openEditor_));
        openQuick_->setVisible(visible > 0 && static_cast<bool>(openQuickEditor_));
        library_->setVisible(visible > 0 && static_cast<bool>(openLibrary_));
        updateStatus();
    }
    void updateStatus() {
        int ready = 0, pending = 0, failed = 0;
        for (const auto& record : records_) {
            ready += record.state == QStringLiteral("ready");
            pending += record.state == QStringLiteral("pending");
            failed += record.state == QStringLiteral("failed");
        }
        auto text = uiText(QStringLiteral("共 %1 项 · 可用 %2 · 等待探测 %3 · 失败 %4 · 已选 %5"))
            .arg(records_.size()).arg(ready).arg(pending).arg(failed).arg(selected_.size());
        if (!notice_.source.isEmpty()) text += QLatin1Char('\n') + localizedText(notice_.source, notice_.arguments);
        for (const auto& failure : notice_.failures) {
            text += QLatin1Char('\n') + failure.name + QStringLiteral(" · ") +
                    (failure.errorIsUi ? uiText(failure.error) : failure.error);
        }
        if (storageFailed_) text += QStringLiteral("\n") + uiText(QStringLiteral("媒体记录保存失败，请检查设置目录的写入权限。"));
        status_->setText(text);
        setProperty("probeBusy", running_);
        setProperty("pendingCount", pending);
        setProperty("readyCount", ready);
        setProperty("failedCount", failed);
        selectAll_->setEnabled(!records_.empty());
        selectAll_->setText(uiText(!records_.empty() && selected_.size() == static_cast<qsizetype>(records_.size()) ? QStringLiteral("取消全选") : QStringLiteral("全选")));
        clearAll_->setEnabled(!records_.empty() && !confirmation_);
        removeSelected_->setEnabled(!selected_.empty() && !confirmation_);
        const auto* current = list_->currentItem();
        const bool canOpen = editor_ && current && !current->isHidden() && current->data(project_media::stateRole) == QStringLiteral("ready");
        open_->setEnabled(canOpen && static_cast<bool>(openEditor_));
        openQuick_->setEnabled(canOpen && static_cast<bool>(openQuickEditor_));
        library_->setEnabled(canOpen && static_cast<bool>(openLibrary_));
        queueAll_->setEnabled(ready > 0 && queue_);
        retry_->setVisible(failed > 0);
        cancel_->setVisible(pending > 0);
        retry_->setEnabled(failed > 0 && editor_ && !running_);
        cancel_->setEnabled(pending > 0);
    }
    void toggleAll() {
        if (selected_.size() == static_cast<qsizetype>(records_.size())) selected_.clear();
        else for (const auto& record : records_) selected_.insert(record.id);
        // Flutter's global select-all toggles all records, including search-hidden items.
        saveDraft(); render();
    }
    void confirmRemoval(bool selectedOnly) {
        if (confirmation_) { confirmation_->raise(); return; }
        QSet<QString> ids;
        for (const auto& record : records_) if (!selectedOnly || selected_.contains(record.id)) ids.insert(record.id);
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
            if (result == QMessageBox::Yes) {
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
            } else updateStatus();
        });
        confirmation_->open();
        updateStatus();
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
        saveRecords(); render();
        auto* watcher = new QFutureWatcher<std::vector<Json>>(this);
        connect(watcher, &QFutureWatcher<std::vector<Json>>::finished, this, [this, watcher, context, ids] {
            const auto replies = watcher->result();
            watcher->deleteLater();
            running_ = false;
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
    void enqueueReady() {
        QSettings settings;
        std::vector<BatchFailure> failures;
        int added = 0;
        for (auto& record : records_) {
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
                const auto ids = queue_->enqueueGraph(*graph, record.path, &error);
                added += ids.size();
                if (!error.isEmpty()) failures.push_back({name, error, false});
            }
        }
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
    QPushButton *open_ = nullptr, *openQuick_ = nullptr, *library_ = nullptr;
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
    QListWidget* list_ = nullptr;
    QLabel* empty_ = nullptr;
    QLabel* status_ = nullptr;
    QPushButton* retry_ = nullptr;
    QPushButton* cancel_ = nullptr;
    QPushButton* removeSelected_ = nullptr;
    QAction* selectAll_ = nullptr;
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
                                   TaskQueue* queue, std::function<void()> openLibrary, std::function<void()> openQuickEditor) {
    return new ProjectMediaPage(editor, parent, std::move(openEditor), queue, std::move(openLibrary), std::move(openQuickEditor));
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
int importProjectMediaFiles(QWidget* page, const QStringList& paths) {
    auto* mediaPage = dynamic_cast<ProjectMediaPage*>(page);
    return mediaPage ? mediaPage->importFiles(paths) : 0;
}
} // namespace ffmpegpp::app
