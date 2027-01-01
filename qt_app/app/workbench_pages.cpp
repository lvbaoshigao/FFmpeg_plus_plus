#include <QCoreApplication>
#include "wrapping_checkbox.h"
#include "workbench_pages.h"
#include "combo_row.h"
#include "flow_layout.h"
#include "material_switch.h"
#include "motion.h"

#include "canvas_style.h"
#include "canvas_view.h"
#include "editor_workspace.h"
#include "icons.h"
#include "theme.h"
#include "general_settings.h"
#include "editor_preferences.h"
#include "editor_window.h"
#include "runtime_settings.h"
#include "maintenance_settings.h"
#include "update_settings.h"
#include "ai_settings.h"
#include "mcp_settings.h"
#include "shell_shortcuts.h"
#include "task_queue.h"
#include "quick_mode.h"
#include "ai_chat.h"
#include "extension_settings.h"
#include "plugin_theme.h"
#include "settings_search.h"
#include "project_media.h"

#include <QAction>
#include <QApplication>
#include <QCheckBox>
#include "monet_picker.h"
#include <QDateTime>
#include <QDesktopServices>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QDynamicPropertyChangeEvent>
#include <QFile>
#include <QFileInfo>
#include <QFileDialog>
#include <QFrame>
#include <QFormLayout>
#include <QPainter>
#include <QGridLayout>
#include <QHBoxLayout>
#include <QListWidget>
#include <QLabel>
#include <QLineEdit>
#include <QComboBox>
#include <QResizeEvent>
#include <QScrollBar>
#include <QAbstractButton>
#include <QLocale>
#include <QMessageBox>
#include <QMetaObject>
#include <QPointer>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QScrollArea>
#include <QSettings>
#include <QSaveFile>
#include <QSet>
#include <QShowEvent>
#include <QSignalBlocker>
#include <QStandardPaths>
#include <QStyle>
#include <QStyleOptionButton>
#include <QStyleOptionViewItem>
#include <QStringList>
#include <QUrl>
#include <QVBoxLayout>
#include <QTimer>
#include <QUuid>

#include <algorithm>
#include <memory>
#include <utility>
#include <map>
#include <stdexcept>
#include <vector>

namespace ffmpegpp::app {
namespace {

constexpr auto kRecentDocumentsKey = "workspace/recentDocuments";
constexpr auto kRecentDocumentsEvent = "ffmpegppRecentDocumentsRevision";
constexpr auto kGridKey = "editor/showGrid";
constexpr auto kMinimapKey = "editor/showMinimap";
constexpr auto kReducedMotionKey = "ui/reducedMotion";
constexpr auto kReducedMotionEvent = "ffmpegppReducedMotion";
constexpr int kRecentLimit = 12;

QString canonicalJsonPath(const QString& path) {
    if (path.isEmpty()) return {};
    const QFileInfo file(path);
    if (!file.isFile() || file.suffix().compare(QStringLiteral("json"), Qt::CaseInsensitive) != 0) return {};
    const auto canonical = file.canonicalFilePath();
    if (QFileInfo(canonical).suffix().compare(QStringLiteral("json"), Qt::CaseInsensitive) != 0) return {};
    return canonical;
}

QStringList recentDocuments() {
    const auto stored = QSettings().value(QLatin1String(kRecentDocumentsKey)).toStringList();
    QStringList result;
    for (const auto& path : stored) {
        const QFileInfo file(path);
        if (!file.isAbsolute() || file.suffix().compare(QStringLiteral("json"), Qt::CaseInsensitive) != 0) continue;
        // Missing files stay visible so moving a document does not silently erase its history.
        const auto normalized = file.exists() ? canonicalJsonPath(path) : QDir::cleanPath(file.absoluteFilePath());
        if (normalized.isEmpty() || result.contains(normalized)) continue;
        result.append(normalized);
        if (result.size() == kRecentLimit) break;
    }
    return result;
}

QLabel* label(const QString& text, QWidget* parent, const QString& objectName, bool muted = false) {
    auto* result = new QLabel(text, parent);
    result->setObjectName(objectName);
    result->setTextFormat(Qt::PlainText);
    result->setMinimumWidth(0);
    result->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    // Word wrap enables height-for-width. Replacing the size policy afterwards
    // would drop that flag and leave too little space for translated text.
    result->setWordWrap(true);
    if (muted) result->setProperty("role", QStringLiteral("muted"));
    return result;
}

QVBoxLayout* pageBody(QScrollArea* page, const QString& title, const QString& detail, QWidget* titleAction = nullptr) {
    page->setFrameShape(QFrame::NoFrame);
    page->setWidgetResizable(true);
    page->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    auto* content = new QWidget(page);
    content->setObjectName(QStringLiteral("workbench_page_content"));
    auto* layout = new QVBoxLayout(content);
    layout->setContentsMargins(24, 24, 24, 24);
    layout->setSpacing(12);
    auto* heading = label(title, content, QStringLiteral("page_heading"));
    if (titleAction) {
        auto* row = new QHBoxLayout;
        row->addWidget(heading, 1);
        row->addWidget(titleAction);
        layout->addLayout(row);
    } else {
        layout->addWidget(heading);
    }
    if (!detail.isEmpty()) layout->addWidget(label(detail, content, QStringLiteral("page_description"), true));
    page->setWidget(content);
    return layout;
}

QVBoxLayout* panel(QVBoxLayout* page, const QString& name, const QString& title, const QString& detail) {
    auto* frame = new QFrame(page->parentWidget());
    frame->setObjectName(name);
    frame->setProperty("role", QStringLiteral("surface"));
    auto* layout = new QVBoxLayout(frame);
    layout->setContentsMargins(20, 20, 20, 20);
    layout->setSpacing(12);
    layout->addWidget(label(title, frame, QStringLiteral("panel_heading")));
    if (!detail.isEmpty()) layout->addWidget(label(detail, frame, QStringLiteral("panel_description"), true));
    page->addWidget(frame);
    return layout;
}

QPushButton* button(const QString& text, theme::Icon symbol, QWidget* parent, const QString& objectName, bool primary = false) {
    auto* result = new QPushButton(primary ? theme::primaryIcon(symbol) : theme::icon(symbol), text, parent);
    if (primary) result->setProperty("role", QStringLiteral("primary"));
    result->setObjectName(objectName);
    result->setAccessibleName(text);
    return result;
}

void applyReducedMotion(bool reduced) {
    // Popups use the same anchored fade on every desktop. Avoid superimposing
    // the platform slide, which temporarily moves the list away from its field.
    for (const auto effect : {Qt::UI_AnimateMenu, Qt::UI_FadeMenu, Qt::UI_AnimateCombo})
        QApplication::setEffectEnabled(effect, false);
    for (const auto effect : {Qt::UI_AnimateTooltip, Qt::UI_FadeTooltip}) {
        QApplication::setEffectEnabled(effect, !reduced);
    }
    if (qApp) qApp->setProperty(kReducedMotionEvent, reduced);
}

void showError(QWidget* parent, const QString& title, const QString& message) {
    QMessageBox box(QMessageBox::Warning, title, message, QMessageBox::Ok, parent);
    box.setTextFormat(Qt::PlainText);
    box.exec();
}

void clearLayout(QVBoxLayout* layout) {
    while (const auto item = std::unique_ptr<QLayoutItem>(layout->takeAt(0))) {
        delete item->widget(); // Qt removes a deleted widget from its parent automatically.
    }
}


constexpr auto kTemplateIndexKey = "configuration/templates/index";
constexpr auto kTemplatePrefix = "configuration/templates/";
constexpr auto kQuickSequenceExtension = "_ffmpegpp_quick_sequence_v1";
constexpr int kTemplateLimit = 80;
constexpr int kTemplateNameLimit = 100;
constexpr int kTemplateIdRole = Qt::UserRole;
struct GraphTemplate {
    QString id;
    QString name;
    QString stored;
    model::PipelineGraph graph;
    bool valid = true;
    QString error;
};
QString templateKey(const QString& id) { return QString::fromLatin1(kTemplatePrefix) + id; }
void removeSourceBindings(model::PipelineNode& node) {
    if (node.type != model::PipelineStepType::start || node.isGate() || !node.params.is_object()) return;
    for (const auto* key : {"source_path", "filepath", "filename", "source_metadata", "file_media_type", "media_type"}) node.params.erase(key);
}
void removeSourceBindings(model::PipelineGraph& graph) {
    for (auto& node : graph.nodes) removeSourceBindings(node);
    graph.extraFields.erase("container_sources"); graph.documentId.reset();
}
model::PipelineGraph reusableTemplateGraph(const model::PipelineGraph& original) {
    auto graph = original.deepCopy();
    removeSourceBindings(graph);
    if (!graph.extraFields.contains(kQuickSequenceExtension)) return graph;

    // The executable graph and the quick snapshot must both be unbound.
    // Rebuild the envelope with the quick-mode serializer, including disabled steps.
    auto parsed = quickSequenceFromGraph(original);
    if (!parsed) throw std::runtime_error(parsed.errors.join(QLatin1Char('\n')).toStdString());
    auto& sequence = *parsed.sequence;
    removeSourceBindings(sequence.source);
    sequence.source.params["file_media_type"] = model::mediaTypeName(sequence.mediaType);
    if (original.documentId == sequence.id.toStdString())
        sequence.id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    graph.extraFields.erase(kQuickSequenceExtension);
    sequence.originalGraph = std::move(graph);
    auto reusable = graphFromQuickSequence(sequence);
    if (!reusable) throw std::runtime_error(reusable.errors.join(QLatin1Char('\n')).toStdString());
    return std::move(*reusable.graph);
}
QList<GraphTemplate> storedTemplates() {
    QSettings settings; const auto ids = settings.value(QLatin1String(kTemplateIndexKey)).toStringList();
    QList<GraphTemplate> result; QSet<QString> seen;
    for (const auto& id : ids) {
        if (id.isEmpty() || seen.contains(id)) continue; seen.insert(id); GraphTemplate entry; entry.id = id;
        try {
            entry.stored = settings.value(templateKey(id)).toString();
            const auto data = model::Json::parse(entry.stored.toStdString());
            if (!data.is_object() || data.value("format_version", 0) != 1 || !data.contains("name") || !data.at("name").is_string() || !data.contains("graph") || !data.at("graph").is_object()) throw std::runtime_error("Template format is invalid");
            entry.name = QString::fromStdString(data.at("name").get<std::string>()).trimmed();
            if (entry.name.isEmpty()) throw std::runtime_error("Template name is empty");
            entry.graph = model::PipelineGraph::fromJson(data.at("graph"));
            const auto problems = persistence::PersistenceService::validateDocument(entry.graph);
            if (!problems.empty()) throw std::runtime_error(problems.front());
        } catch (const std::exception& error) { entry.valid = false; entry.error = QString::fromUtf8(error.what()); }
        result.append(std::move(entry));
    }
    return result;
}
QString uniqueTemplateName(QString name, const QList<GraphTemplate>& entries) {
    name = name.trimmed().left(kTemplateNameLimit);
    if (name.isEmpty()) name = localize(QStringLiteral("未命名模板"));
    auto exists = [&](const QString& candidate) { return std::any_of(entries.cbegin(), entries.cend(), [&](const auto& entry) { return entry.valid && entry.name.compare(candidate, Qt::CaseInsensitive) == 0; }); };
    if (!exists(name)) return name; const QString base = name.left(qMax(1, kTemplateNameLimit - 8));
    for (int suffix = 2; suffix < 10000; ++suffix) { const auto candidate = QStringLiteral("%1 (%2)").arg(base).arg(suffix); if (!exists(candidate)) return candidate; }
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}
bool persistTemplate(const QString& proposedName, const model::PipelineGraph& source, QString* savedId, QString* error) {
    const auto name = proposedName.trimmed().left(kTemplateNameLimit);
    if (name.isEmpty()) { if (error) *error = QStringLiteral("模板名称不能为空。请输入名称后再保存。"); return false; }
    QSettings settings; const auto previousIds = settings.value(QLatin1String(kTemplateIndexKey)).toStringList();
    if (previousIds.size() >= kTemplateLimit) { if (error) *error = localizedText(QStringLiteral("模板库已达到 %1 项上限，请删除不再使用的模板。"), {QString::number(kTemplateLimit)}); return false; }
    const auto problems = persistence::PersistenceService::validateDocument(source);
    if (!problems.empty()) { if (error) *error = localizedText(QStringLiteral("当前图无法保存为模板：%1"), {QString::fromStdString(problems.front())}); return false; }
    try {
        const auto reusable = reusableTemplateGraph(source); const auto id = QUuid::createUuid().toString(QUuid::WithoutBraces);
        const model::Json stored{{"format_version", 1}, {"name", name.toStdString()}, {"graph", reusable.toJson()}};
        auto ids = previousIds; ids.append(id); settings.setValue(templateKey(id), QString::fromStdString(stored.dump())); settings.setValue(QLatin1String(kTemplateIndexKey), ids); settings.sync();
        if (settings.status() != QSettings::NoError) { settings.remove(templateKey(id)); settings.setValue(QLatin1String(kTemplateIndexKey), previousIds); settings.sync(); if (error) *error = QStringLiteral("模板未能写入设置目录。请检查本机配置目录权限，再重试。"); return false; }
        if (savedId) *savedId = id; if (error) error->clear(); return true;
    } catch (const std::exception& exception) { if (error) *error = localizedText(QStringLiteral("模板无法保存：%1"), {QString::fromUtf8(exception.what())}); return false; }
}
QString renameStoredTemplate(const QString& id, const QString& expected, const QString& name) {
    QSettings settings;
    settings.sync();
    const auto writeError = QStringLiteral("模板未能写入设置目录。请检查本机配置目录权限，再重试。");
    if (settings.status() != QSettings::NoError) return writeError;
    const auto key = templateKey(id);
    const auto previous = settings.value(key);
    if (!settings.value(QLatin1String(kTemplateIndexKey)).toStringList().contains(id) || previous.toString() != expected)
        return QStringLiteral("模板已更改或移除，请关闭窗口并重新选择。");

    // Edit the original envelope in place. Rebuilding the graph would rewrite source and extension fields.
    auto data = model::Json::parse(expected.toStdString());
    data["name"] = name.toStdString();
    data["updated_at"] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs).toStdString();
    settings.setValue(key, QString::fromStdString(data.dump()));
    settings.sync();
    if (settings.status() == QSettings::NoError) return {};
    settings.setValue(key, previous);
    settings.sync();
    return writeError;
}
bool removeStoredTemplate(const QString& id, QString* error) {
    QSettings settings; const auto previous = settings.value(QLatin1String(kTemplateIndexKey)).toStringList(); auto ids = previous; ids.removeAll(id); const auto old = settings.value(templateKey(id));
    settings.remove(templateKey(id)); settings.setValue(QLatin1String(kTemplateIndexKey), ids); settings.sync();
    if (settings.status() == QSettings::NoError) { if (error) error->clear(); return true; }
    settings.setValue(templateKey(id), old); settings.setValue(QLatin1String(kTemplateIndexKey), previous); settings.sync(); if (error) *error = QStringLiteral("模板删除未能保存。请检查本机配置目录权限，再重试。"); return false;
}
bool applyStoredGraph(EditorWorkspace* editor, const GraphTemplate& entry, QString* error) {
    if (!editor || editor->busy() || editor->documentReadOnly()) {
        if (error) *error = QStringLiteral("编辑器忙碌或不可用，模板尚未应用。");
        return false;
    }
    auto current = editor->commands()->graph().deepCopy();
    if (!editor->mediaId().isEmpty() && editor->dirty()) {
        if (error) *error = QStringLiteral("应用模板前，请先保存或放弃当前图的未保存更改。");
        return false;
    }
    if (entry.graph.extraFields.contains(kQuickSequenceExtension)) {
        const auto sequence = quickSequenceFromGraph(entry.graph);
        if (!sequence) { if (error) *error = sequence.errors.join(QLatin1Char('\n')); return false; }
        if (!applyQuickSequence(editor, *sequence.sequence, error, &current)) return false;
        if (error) error->clear(); return true;
    }
    auto next = entry.graph.deepCopy();
    const auto sourceNodes = [](model::PipelineGraph& graph) {
        std::vector<model::PipelineNode*> result;
        for (auto& node : graph.nodes)
            if (node.type == model::PipelineStepType::start && !node.isGate()) result.push_back(&node);
        return result;
    };
    const auto live = sourceNodes(current); const auto configured = sourceNodes(next);
    if (!editor->mediaId().isEmpty() && (live.empty() || configured.size() != live.size())) { if (error) *error = QStringLiteral("此模板的输入节点与当前素材不匹配，原方案已保留。"); return false; }
    std::map<std::string, std::string> remap;
    for (std::size_t index = 0; index < std::min(live.size(), configured.size()); ++index) {
        auto* target = configured[index];
        const auto* source = live[index];
        if (target->id != source->id) remap.insert_or_assign(target->id, source->id); target->id = source->id;
        for (const auto* key : {"source_path", "filepath", "filename", "source_metadata", "file_media_type", "media_type"}) { target->params.erase(key); const auto value = source->params.find(key); if (value != source->params.end()) target->params[key] = *value; }
    }
    for (auto& connection : next.connections) { if (const auto it = remap.find(connection.fromNodeId); it != remap.end()) connection.fromNodeId = it->second; if (const auto it = remap.find(connection.toNodeId); it != remap.end()) connection.toNodeId = it->second; }
    for (auto& block : next.logicBlocks) for (auto& child : block.childNodeIds) if (const auto it = remap.find(child); it != remap.end()) child = it->second;
    next.documentId = current.documentId; next.extraFields.erase("container_sources");
    const auto problems = persistence::PersistenceService::validateDocument(next);
    if (!problems.empty()) { if (error) *error = localizedText(QStringLiteral("模板无法应用：%1"), {QString::fromStdString(problems.front())}); return false; }
    if (next.toJson() != current.toJson() && !editor->commands()->edit([&](auto& graph) { graph = next; })) { if (error) *error = QStringLiteral("图已变化，模板未应用。请再次选择模板。"); return false; }
    if (error) error->clear(); return true;
}

class ConfigurationPage final : public QScrollArea {
public:
    ConfigurationPage(EditorWorkspace* editor, QWidget* parent, std::function<void()> openEditor,
                      std::function<void()> returnToProject)
        : QScrollArea(parent), editor_(editor), openEditor_(std::move(openEditor)), returnToProject_(std::move(returnToProject)) {
        setObjectName(QStringLiteral("configuration_page"));
        setAccessibleName(QStringLiteral("配置库"));
        if (returnToProject_) {
            returnProject_ = button(QStringLiteral("返回任务"), theme::Icon::Projects, this, QStringLiteral("configuration_return_project"));
            connect(returnProject_, &QPushButton::clicked, this, [this] { if (returnToProject_) returnToProject_(); });
        }
        auto* body = pageBody(this, QStringLiteral("配置库"),
                              QStringLiteral("打开已保存的图文档，继续最近的工作，或导入 FPPX 配置。"), returnProject_);
        body->setSizeConstraint(QLayout::SetMinimumSize);
        status_ = label({}, body->parentWidget(), QStringLiteral("configuration_status"));
        status_->setAccessibleName(QStringLiteral("配置操作结果"));
        status_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        status_->hide();
        body->addWidget(status_);
        auto* actions = panel(body, QStringLiteral("configuration_actions"), QStringLiteral("从文件开始"),
                              QStringLiteral("JSON 保存可编辑的节点图；FPPX 使用现有导入流程。恢复草稿后仍需正式保存。"));
        open_ = button(QStringLiteral("打开配置"), theme::Icon::Open, actions->parentWidget(), QStringLiteral("configuration_open"), true);
        import_ = button(QStringLiteral("导入 FPPX"), theme::Icon::Import, actions->parentWidget(), QStringLiteral("configuration_import"));
        restore_ = button(QStringLiteral("恢复上次草稿"), theme::Icon::Clock, actions->parentWidget(), QStringLiteral("configuration_restore_draft"));
        // Let the final commands wrap below the leading pair when the translated
        // labels no longer fit. The scroll area accounts for the extra row.
        const auto actionRow = [](QVBoxLayout* section, QPushButton* first, QPushButton* second,
                                  QPushButton* third, QPushButton* fourth = nullptr) {
            auto* row = new QFormLayout;
            row->setRowWrapPolicy(QFormLayout::WrapLongRows);
            row->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
            // Count the gap in the trailing group's minimum width so the
            // form wraps before either button loses space to the column gap.
            row->setHorizontalSpacing(0);
            row->setVerticalSpacing(8);
            auto* left = new QHBoxLayout;
            left->setSpacing(8);
            left->addWidget(first);
            left->addWidget(second);
            auto* right = new QHBoxLayout;
            right->setContentsMargins(8, 0, 0, 0);
            right->setSpacing(8);
            right->addStretch();
            right->addWidget(third);
            if (fourth) right->addWidget(fourth);
            row->setLayout(0, QFormLayout::LabelRole, left);
            row->setLayout(0, QFormLayout::FieldRole, right);
            section->addLayout(row);
        };
        actionRow(actions, open_, import_, restore_);

        auto* templates = panel(body, QStringLiteral("configuration_templates_panel"), QStringLiteral("可复用的流程模板"),
                                QStringLiteral("把当前节点图另存为命名模板。模板不包含素材路径，可复制后重复使用；应用到任务会写回当前素材的独立方案。"));
        templateName_ = new QLineEdit(templates->parentWidget());
        templateName_->setObjectName(QStringLiteral("configuration_template_name"));
        templateName_->setAccessibleName(QStringLiteral("新模板名称"));
        templateName_->setMaxLength(kTemplateNameLimit);
        templateName_->setClearButtonEnabled(true);
        templateName_->setPlaceholderText(QStringLiteral("输入名称，例如：竖屏 H.264 导出"));
        saveTemplate_ = button(QStringLiteral("从当前图创建模板"), theme::Icon::Save, templates->parentWidget(), QStringLiteral("configuration_template_save"), true);
        auto* createRow = new QHBoxLayout;
        createRow->addWidget(templateName_, 1);
        createRow->addWidget(saveTemplate_);
        templates->addLayout(createRow);
        templates_ = new QListWidget(templates->parentWidget());
        templates_->setObjectName(QStringLiteral("configuration_templates"));
        templates_->setProperty(general_settings::translationDataProperty, true);
        templates_->setAccessibleName(QStringLiteral("可复用的流程模板"));
        templates_->setMinimumHeight(112);
        templates_->setMaximumHeight(176);
        templateEmpty_ = label(QStringLiteral("还没有命名模板。填写名称并保存当前流程。"), templates->parentWidget(), QStringLiteral("configuration_templates_empty"), true);
        templates->addWidget(templateEmpty_);
        templates->addWidget(templates_);
        renameTemplate_ = button(QStringLiteral("重命名"), theme::Icon::Keyboard, templates->parentWidget(), QStringLiteral("configuration_template_rename"));
        renameTemplate_->setAccessibleName(QStringLiteral("重命名模板"));
        copyTemplate_ = button(QStringLiteral("复制选中模板"), theme::Icon::Copy, templates->parentWidget(), QStringLiteral("configuration_template_duplicate"));
        removeTemplate_ = button(QStringLiteral("删除模板"), theme::Icon::Trash, templates->parentWidget(), QStringLiteral("configuration_template_remove"));
        applyTemplate_ = button(QStringLiteral("应用到当前图"), theme::Icon::Check, templates->parentWidget(), QStringLiteral("configuration_template_apply"), true);
        actionRow(templates, renameTemplate_, copyTemplate_, removeTemplate_, applyTemplate_);
        connect(saveTemplate_, &QPushButton::clicked, this, [this] { saveCurrentTemplate(); });
        connect(renameTemplate_, &QPushButton::clicked, this, [this] { renameSelectedTemplate(); });
        connect(copyTemplate_, &QPushButton::clicked, this, [this] { duplicateSelectedTemplate(); });
        connect(removeTemplate_, &QPushButton::clicked, this, [this] { deleteSelectedTemplate(); });
        connect(applyTemplate_, &QPushButton::clicked, this, [this] { applySelectedTemplate(); });
        connect(templates_, &QListWidget::currentItemChanged, this, [this] { updateTemplateAvailability(); });

        auto* recent = panel(body, QStringLiteral("configuration_recent_panel"), QStringLiteral("最近的图文档"),
                             QStringLiteral("仅记录在本机成功打开或保存的 JSON 文件，最多保留 12 项。"));
        count_ = label({}, recent->parentWidget(), QStringLiteral("configuration_recent_count"), true);
        recent->addWidget(count_);
        auto* list = new QWidget(recent->parentWidget());
        list->setObjectName(QStringLiteral("configuration_recent_list"));
        recentLayout_ = new QVBoxLayout(list);
        recentLayout_->setContentsMargins(0, 0, 0, 0);
        recentLayout_->setSpacing(16);
        recent->addWidget(list);
        body->addStretch();

        connect(open_, &QPushButton::clicked, this, [this] {
            const auto target = editor_;
            if (!target || target->busy()) return;
            const auto navigate = openEditor_;
            if (navigate) navigate();
            if (target) target->chooseOpen(); // chooseOpen confirms before replacing a dirty graph.
        });
        connect(import_, &QPushButton::clicked, this, [this] {
            const auto target = editor_;
            if (!target || !target->confirmDiscard()) return;
            const auto navigate = openEditor_;
            if (navigate) navigate();
            if (target) target->chooseImport(); // chooseImport itself has no discard confirmation.
        });
        connect(restore_, &QPushButton::clicked, this, [this] {
            const auto target = editor_;
            if (!target || target->busy()) return;
            const auto navigate = openEditor_;
            if (navigate) navigate();
            if (target) target->restoreLastDraft(); // Recovery validates the draft and confirms internally.
        });
        if (auto* host = editor ? qobject_cast<EditorWindow*>(editor->window()) : nullptr) {
            connect(host, &EditorWindow::activeEditorChanged, this, &ConfigurationPage::bindEditor);
            bindEditor(host->activeEditor());
        } else {
            bindEditor(editor);
        }
        if (qApp) qApp->installEventFilter(this);
        refreshRecent();
        refreshTemplates();
        connect(templateName_, &QLineEdit::textChanged, this, [this] { updateTemplateAvailability(); });
    }

protected:
    void showEvent(QShowEvent* event) override {
        QScrollArea::showEvent(event);
        refreshRecent();
        refreshTemplates();
    }

    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
            static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == kRecentDocumentsEvent) {
            queueRecentRefresh();
        }
        return QScrollArea::eventFilter(watched, event);
    }

private:
    void showResult(const QString& source, const QStringList& arguments = {}, bool failure = false) {
        setLocalizedText(status_, source, arguments);
        status_->setProperty("role", failure ? QStringLiteral("error") : QStringLiteral("muted"));
        status_->style()->unpolish(status_);
        status_->style()->polish(status_);
        status_->show();
        if (failure && isVisible()) ensureWidgetVisible(status_);
        if (editor_) emit editor_->message(status_->text());
    }

    void refreshTemplates(const QString& selectedId = {}) {
        templateEntries_ = storedTemplates();
        const QSignalBlocker blocker(templates_);
        templates_->clear();
        for (const auto& entry : templateEntries_) {
            const auto display = entry.valid ? entry.name : localize(QStringLiteral("模板数据无法读取"));
            auto* item = new QListWidgetItem(display, templates_);
            item->setData(kTemplateIdRole, entry.id);
            item->setData(Qt::AccessibleTextRole, display);
            item->setToolTip(entry.valid
                ? localizedText(QStringLiteral("%1 个节点 · %2 条连线"), {QString::number(entry.graph.nodes.size()), QString::number(entry.graph.connections.size())})
                : entry.error);
            // Keep unreadable records selectable so the user can remove them.
            if (entry.id == selectedId) templates_->setCurrentItem(item);
            if (!entry.valid) item->setData(Qt::AccessibleDescriptionRole, entry.error);
        }
        const bool hasTemplates = !templateEntries_.isEmpty();
        templateEmpty_->setVisible(!hasTemplates);
        templates_->setVisible(hasTemplates);
        for (auto* action : {renameTemplate_, copyTemplate_, removeTemplate_, applyTemplate_})
            action->setVisible(hasTemplates);
        updateTemplateAvailability();
    }

    const GraphTemplate* selectedTemplate() const {
        const auto* selected = templates_->currentItem();
        if (!selected) return nullptr;
        const auto id = selected->data(kTemplateIdRole).toString();
        const auto it = std::find_if(templateEntries_.cbegin(), templateEntries_.cend(), [&](const auto& entry) { return entry.id == id; });
        return it == templateEntries_.cend() ? nullptr : &*it;
    }

    void updateTemplateAvailability() {
        if (!templates_ || !saveTemplate_) return;
        const bool writable = editor_ && !editor_->busy();
        saveTemplate_->setEnabled(writable && !templateName_->text().trimmed().isEmpty());
        const auto* entry = selectedTemplate();
        const bool selected = writable && entry && entry->valid;
        renameTemplate_->setEnabled(selected);
        copyTemplate_->setEnabled(selected);
        removeTemplate_->setEnabled(writable && entry);
        applyTemplate_->setEnabled(selected && !editor_->documentReadOnly());
        if (returnProject_) returnProject_->setEnabled(editor_ && !editor_->busy());
    }

    void saveCurrentTemplate() {
        if (!editor_ || editor_->busy()) return;
        QString id, error;
        if (!persistTemplate(templateName_->text(), editor_->commands()->graph(), &id, &error)) {
            showResult(error, {}, true);
            return;
        }
        const auto name = templateName_->text().trimmed().left(kTemplateNameLimit);
        templateName_->clear();
        refreshTemplates(id);
        showResult(QStringLiteral("已保存模板“%1”。模板不包含素材路径。"), {name});
    }

    void renameSelectedTemplate() {
        const auto* entry = selectedTemplate();
        if (!entry || !entry->valid || !editor_ || editor_->busy()) return;
        auto* dialog = new QDialog(this);
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        dialog->setObjectName(QStringLiteral("configuration_template_rename_dialog"));
        dialog->setWindowTitle(localize(QStringLiteral("重命名模板")));
        dialog->setMinimumWidth(340);
        auto* layout = new QVBoxLayout(dialog);
        layout->setContentsMargins(20, 16, 20, 16);
        layout->setSpacing(12);
        auto* input = new QLineEdit(entry->name, dialog);
        input->setObjectName(QStringLiteral("configuration_template_rename_input"));
        input->setAccessibleName(localize(QStringLiteral("新模板名称")));
        input->setMaxLength(kTemplateNameLimit);
        input->selectAll();
        layout->addWidget(input);
        auto* error = label({}, dialog, QStringLiteral("configuration_template_rename_error"));
        error->setProperty("role", QStringLiteral("error"));
        error->hide();
        layout->addWidget(error);
        auto* buttons = new QDialogButtonBox(dialog);
        auto* save = buttons->addButton(localize(QStringLiteral("保存")), QDialogButtonBox::AcceptRole);
        save->setObjectName(QStringLiteral("configuration_template_rename_save"));
        save->setDefault(true);
        save->setProperty("role", QStringLiteral("primary"));
        buttons->addButton(localize(QStringLiteral("取消")), QDialogButtonBox::RejectRole);
        layout->addWidget(buttons);
        connect(input, &QLineEdit::textChanged, save, [save](const QString& text) {
            save->setEnabled(!text.trimmed().isEmpty());
        });
        connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
        connect(buttons, &QDialogButtonBox::accepted, dialog,
                [this, dialog, input, error, id = entry->id, previous = entry->name, stored = entry->stored] {
            const auto name = input->text().trimmed();
            if (name.isEmpty()) return;
            if (name == previous) { dialog->accept(); return; }
            const auto problem = renameStoredTemplate(id, stored, name);
            refreshTemplates(id);
            if (!problem.isEmpty()) {
                setLocalizedText(error, problem);
                error->show();
                input->setFocus();
                return;
            }
            dialog->accept();
            showResult(QStringLiteral("模板已重命名为“%1”。"), {name});
        });
        dialog->open();
    }

    void duplicateSelectedTemplate() {
        const auto* entry = selectedTemplate();
        if (!entry || !entry->valid || !editor_ || editor_->busy()) return;
        QString id, error;
        const auto name = uniqueTemplateName(localizedText(QStringLiteral("%1 副本"), {entry->name}), templateEntries_);
        if (!persistTemplate(name, entry->graph, &id, &error)) { showResult(error, {}, true); return; }
        refreshTemplates(id);
        showResult(QStringLiteral("已创建模板副本“%1”。"), {name});
    }

    void deleteSelectedTemplate() {
        const auto* entry = selectedTemplate();
        if (!entry || !editor_ || editor_->busy()) return;
        const auto id = entry->id;
        const auto name = entry->valid ? entry->name : localize(QStringLiteral("模板数据无法读取"));
        QMessageBox box(QMessageBox::Question, localize(QStringLiteral("删除命名模板")),
                        localizedText(QStringLiteral("删除模板“%1”？不会改动当前图或素材方案。此操作不可撤销。"), {name}),
                        QMessageBox::Yes | QMessageBox::Cancel, this);
        box.setTextFormat(Qt::PlainText);
        box.setDefaultButton(QMessageBox::Cancel);
        box.setEscapeButton(QMessageBox::Cancel);
        if (box.exec() != QMessageBox::Yes) return;
        QString error;
        if (!removeStoredTemplate(id, &error)) { showResult(error, {}, true); return; }
        refreshTemplates();
        showResult(QStringLiteral("已删除模板“%1”。"), {name});
    }

    void applySelectedTemplate() {
        const auto* entry = selectedTemplate();
        if (!entry || !entry->valid || !editor_ || editor_->busy()) return;
        const auto name = entry->name;
        QString error;
        if (!applyStoredGraph(editor_, *entry, &error)) { showResult(error, {}, true); return; }
        if (!editor_->mediaId().isEmpty()) {
            if (!saveProjectMediaGraph(editor_, &error)) {
                showResult(QStringLiteral("模板已应用到当前素材，但未能保存：%1。请返回编辑器保存或撤销。"), {error}, true);
                return;
            }
            showResult(QStringLiteral("已将模板“%1”应用并保存到当前素材。"), {name});
            const auto back = returnToProject_;
            if (back) back();
            return;
        }
        showResult(QStringLiteral("已将模板“%1”应用到当前图，可继续编辑或保存。"), {name});
    }

    void queueRecentRefresh() {
        if (recentRefreshQueued_) return;
        recentRefreshQueued_ = true;
        // A successful open can record history from inside an item's clicked callback.
        // Rebuild after that stack unwinds so its sender and captured path stay alive.
        QMetaObject::invokeMethod(this, [this] {
            recentRefreshQueued_ = false;
            refreshRecent();
        }, Qt::QueuedConnection);
    }

    void bindEditor(EditorWorkspace* editor) {
        disconnect(documentConnection_);
        disconnect(destroyedConnection_);
        editor_ = editor;
        if (editor_) {
            documentConnection_ = connect(editor_, &EditorWorkspace::documentChanged, this, &ConfigurationPage::updateAvailability);
            destroyedConnection_ = connect(editor_, &QObject::destroyed, this, [this] {
                editor_.clear();
                updateAvailability();
            });
        }
        updateAvailability();
    }

    void updateAvailability() {
        const bool enabled = editor_ && !editor_->busy();
        open_->setEnabled(enabled);
        import_->setEnabled(enabled);
        restore_->setEnabled(enabled);
        for (const auto& item : recentButtons_) if (item) item->setEnabled(enabled);
        updateTemplateAvailability();
    }

    void openRecent(QString path) {
        const auto target = editor_;
        if (!target || target->busy()) return;
        status_->hide();
        const QFileInfo file(path);
        if (!file.exists() || !file.isFile()) {
            showResult(QStringLiteral("无法打开图文档：文件已移动或删除，请使用“打开配置”重新选择。\n%1"),
                              {QDir::toNativeSeparators(path)}, true);
            return;
        }
        QFile readable(path);
        if (!readable.open(QIODevice::ReadOnly)) {
            showResult(QStringLiteral("无法读取图文档，请检查文件权限。\n%1\n%2"),
                              {QDir::toNativeSeparators(path), readable.errorString()}, true);
            return;
        }
        readable.close();
        const auto navigate = openEditor_;
        QString error;
        if (target->openDocumentWithPrompt(path, &error)) {
            if (navigate) navigate();
        } else if (!error.isEmpty()) {
            showResult(QStringLiteral("无法打开图文档。\n%1\n%2"), {QDir::toNativeSeparators(path), error}, true);
        }
    }

    void refreshRecent() {
        recentButtons_.clear();
        clearLayout(recentLayout_);
        const auto paths = recentDocuments();
        count_->setVisible(!paths.isEmpty());
        setLocalizedText(count_, QStringLiteral("%1 / %2 个最近文档"), {QString::number(paths.size()), QString::number(kRecentLimit)});
        auto* parent = recentLayout_->parentWidget();
        if (paths.isEmpty()) {
            recentLayout_->addWidget(label(QStringLiteral("还没有最近的图文档"), parent, QStringLiteral("configuration_empty_heading")));
            recentLayout_->addWidget(label(QStringLiteral("打开一个 JSON 配置，或在编辑器中保存图文档后，它会显示在这里。"),
                                            parent, QStringLiteral("configuration_empty_description"), true));
        }
        for (const auto& path : paths) {
            const QFileInfo file(path);
            auto* row = new QFrame(parent);
            row->setObjectName(QStringLiteral("recent_document"));
            row->setProperty("documentPath", path);
            auto* layout = new QVBoxLayout(row);
            layout->setContentsMargins(0, 0, 0, 0);
            layout->setSpacing(6);
            auto* top = new QHBoxLayout;
            top->setSpacing(12);
            auto* name = label(file.fileName(), row, QStringLiteral("recent_document_name"));
            name->setProperty(general_settings::translationDataProperty, true);
            top->addWidget(name, 1);
            auto* open = button(QStringLiteral("打开"), theme::Icon::Open, row, QStringLiteral("recent_document_open"));
            open->setProperty("documentPath", path);
            setLocalizedText(open, QStringLiteral("打开 %1"), {file.fileName()}, "accessibleName");
            top->addWidget(open);
            layout->addLayout(top);
            auto* location = label(QDir::toNativeSeparators(path), row, QStringLiteral("recent_document_path"), true);
            location->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
            location->setProperty(general_settings::translationDataProperty, true);
            location->setAccessibleName(QStringLiteral("文档路径"));
            layout->addWidget(location);
            auto* details = label({}, row, QStringLiteral("recent_document_details"), true);
            if (!file.isFile()) setLocalizedText(details, QStringLiteral("文件已移动或删除"));
            else if (!file.isReadable()) setLocalizedText(details, QStringLiteral("当前无法读取，请检查文件权限"));
            else setLocalizedText(details, QStringLiteral("JSON · %1 · 修改于 %2"),
                                  {QLocale().formattedDataSize(file.size()), QLocale().toString(file.lastModified(), QLocale::ShortFormat)});
            layout->addWidget(details);
            connect(open, &QPushButton::clicked, this, [this, path] { openRecent(path); });
            recentButtons_.append(open);
            recentLayout_->addWidget(row);
        }
        translateWidgetTree(parent);
        updateAvailability();
    }

    QPointer<EditorWorkspace> editor_;
    QMetaObject::Connection documentConnection_;
    QMetaObject::Connection destroyedConnection_;
    std::function<void()> openEditor_;
    std::function<void()> returnToProject_;
    QPushButton* returnProject_ = nullptr;
    QLineEdit* templateName_ = nullptr;
    QListWidget* templates_ = nullptr;
    QLabel* templateEmpty_ = nullptr;
    QPushButton* saveTemplate_ = nullptr;
    QPushButton* renameTemplate_ = nullptr;
    QPushButton* copyTemplate_ = nullptr;
    QPushButton* applyTemplate_ = nullptr;
    QPushButton* removeTemplate_ = nullptr;
    QList<GraphTemplate> templateEntries_;
    QPushButton* open_ = nullptr;
    QPushButton* import_ = nullptr;
    QPushButton* restore_ = nullptr;
    QLabel* count_ = nullptr;
    QLabel* status_ = nullptr;
    QVBoxLayout* recentLayout_ = nullptr;
    QList<QPointer<QPushButton>> recentButtons_;
    bool recentRefreshQueued_ = false;
};


class LogPage final : public QWidget {
public:
    LogPage(EditorWorkspace* editor, QWidget* parent, std::function<void()> openSettings)
        : QWidget(parent), service_(maintenanceLogService(editor)), openSettings_(std::move(openSettings)) {
        setObjectName(QStringLiteral("log_page"));
        setAccessibleName(QStringLiteral("日志"));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(28, 24, 28, 20);
        layout->setSpacing(12);
        layout->addWidget(label(QStringLiteral("应用日志"), this, QStringLiteral("page_heading")));
        layout->addWidget(label(QStringLiteral("集中查看前端、后端、插件与队列日志，可按来源和级别筛选并导出。敏感信息会自动隐藏。"), this, QStringLiteral("page_description"), true));
        auto* toolbar = new QGridLayout;
        filter_ = new QLineEdit(this);
        filter_->setObjectName(QStringLiteral("log_search"));
        filter_->setAccessibleName(QStringLiteral("筛选日志"));
        filter_->setPlaceholderText(QStringLiteral("按关键字筛选日志…"));
        filter_->setClearButtonEnabled(true);
        toolbar->addWidget(filter_, 0, 0, 1, 3);
        source_ = new QComboBox(this);
        source_->setObjectName(QStringLiteral("log_source"));
        source_->setAccessibleName(QStringLiteral("日志来源"));
        source_->setProperty(general_settings::translationItemsProperty, true);
        for (const auto& item : {qMakePair("all", "全部来源"), qMakePair("frontend", "前端"), qMakePair("backend", "后端"), qMakePair("plugins", "插件"), qMakePair("queue", "任务队列")})
            source_->addItem(QString::fromUtf8(item.second), QString::fromLatin1(item.first));
        toolbar->addLayout(theme::comboRow(source_, QStringLiteral("来源")), 1, 0);
        level_ = new QComboBox(this);
        level_->setObjectName(QStringLiteral("log_level"));
        level_->setAccessibleName(QStringLiteral("日志级别"));
        level_->setProperty(general_settings::translationItemsProperty, true);
        for (const auto& item : {qMakePair("all", "全部级别"), qMakePair("info", "信息"), qMakePair("warning", "警告"), qMakePair("error", "错误"), qMakePair("debug", "调试")})
            level_->addItem(QString::fromUtf8(item.second), QString::fromLatin1(item.first));
        toolbar->addLayout(theme::comboRow(level_, QStringLiteral("级别")), 1, 1);
        export_ = button(QStringLiteral("导出当前日志…"), theme::Icon::Export, this, QStringLiteral("log_export"));
        toolbar->addWidget(export_, 1, 2);
        settings_ = button(QStringLiteral("诊断与存储设置"), theme::Icon::Settings, this, QStringLiteral("log_open_settings"));
        toolbar->addWidget(settings_, 2, 0, 1, 2);
        clear_ = button(QStringLiteral("清空当前记录…"), theme::Icon::Trash, this, QStringLiteral("log_clear_current"));
        toolbar->addWidget(clear_, 2, 2);
        layout->addLayout(toolbar);
        summary_ = label({}, this, QStringLiteral("log_summary"), true);
        summary_->setAccessibleName(QStringLiteral("日志显示状态"));
        layout->addWidget(summary_);
        lastError_ = label({}, this, QStringLiteral("log_storage_error"));
        lastError_->setProperty("role", QStringLiteral("error"));
        lastError_->hide();
        layout->addWidget(lastError_);
        empty_ = label(QStringLiteral("目前没有日志。后续的项目、文件与处理消息会显示在此处。"), this, QStringLiteral("log_empty_state"), true);
        empty_->setAlignment(Qt::AlignCenter);
        layout->addWidget(empty_, 1);
        text_ = new QPlainTextEdit(this);
        text_->setObjectName(QStringLiteral("log_entries"));
        text_->setAccessibleName(QStringLiteral("本次运行日志"));
        text_->setReadOnly(true);
        text_->setLineWrapMode(QPlainTextEdit::WidgetWidth);
        text_->setMaximumBlockCount(static_cast<int>(MaintenanceLogService::maximumEntries));
        layout->addWidget(text_, 1);
        path_ = label({}, this, QStringLiteral("log_file_path"), true);
        path_->setProperty(general_settings::translationDataProperty, true);
        path_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        layout->addWidget(path_);
        connect(filter_, &QLineEdit::textChanged, this, [this] { refresh(); });
        connect(source_, &QComboBox::currentIndexChanged, this, [this] { refresh(); });
        connect(level_, &QComboBox::currentIndexChanged, this, [this] { refresh(); });
        connect(export_, &QPushButton::clicked, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, localize(QStringLiteral("导出当前日志…")), QStringLiteral("ffmpegpp-session.log"), QStringLiteral("Log (*.log);;Text (*.txt)"));
            if (path.isEmpty()) return;
            QSaveFile file(path);
            const auto bytes = text_->toPlainText().toUtf8() + '\n';
            if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
                showStorageError(localize(QStringLiteral("无法导出日志，请检查目标目录权限。")));
        });
        connect(settings_, &QPushButton::clicked, this, [this] { if (openSettings_) openSettings_(); });
        connect(clear_, &QPushButton::clicked, this, [this] { clearCurrent(); });
        if (service_) {
            auto* refreshTimer = new QTimer(this);
            refreshTimer->setSingleShot(true);
            refreshTimer->setInterval(80);
            connect(refreshTimer, &QTimer::timeout, this, [this] { refresh(); });
            connect(service_, &MaintenanceLogService::entriesChanged, this, [refreshTimer] { if (!refreshTimer->isActive()) refreshTimer->start(); });
            connect(service_, &MaintenanceLogService::errorOccurred, this, [this](const QString& error) { showStorageError(error); });
            connect(service_, &MaintenanceLogService::preferencesChanged, this, [this] { refresh(); });
        }
        refresh();
    }
private:
    void showStorageError(const QString& error) {
        if (error.isEmpty()) { lastError_->clear(); lastError_->hide(); return; }
        setLocalizedText(lastError_, QStringLiteral("日志写入未成功：%1；内存中的记录仍可查看。"), {error});
        lastError_->setVisible(true);
    }
    void refresh() {
        if (!service_) {
            setLocalizedText(empty_, QStringLiteral("日志服务当前不可用。请从设置查看维护信息。"));
            empty_->setVisible(true); text_->hide(); clear_->setEnabled(false); return;
        }
        const auto entries = service_->entries();
        QStringList visible;
        const auto query = filter_->text().trimmed();
        const auto source = source_->currentData().toString();
        const auto level = level_->currentData().toString();
        for (const auto& line : entries) {
            const auto category = line.section(QStringLiteral(" · "), 1, 1);
            const auto entrySource = category.contains('/') ? category.section('/', 0, 0) : QStringLiteral("frontend");
            const auto entryLevel = category.contains('/') ? category.section('/', 1) : category.contains(QStringLiteral("诊断")) ? QStringLiteral("debug") : QStringLiteral("info");
            if ((source == "all" || source == entrySource) && (level == "all" || level == entryLevel) &&
                (query.isEmpty() || line.contains(query, Qt::CaseInsensitive))) visible.append(line);
        }
        const bool atEnd = text_->verticalScrollBar()->value() >= text_->verticalScrollBar()->maximum();
        const int previous = text_->verticalScrollBar()->value();
        text_->setPlainText(visible.join(QLatin1Char('\n')));
        const bool hasEntries = !visible.isEmpty();
        text_->setVisible(hasEntries); empty_->setVisible(!hasEntries);
        if (!hasEntries) {
            const auto source = entries.isEmpty() ? QStringLiteral("目前没有日志。后续的项目、文件与处理消息会显示在此处。")
                                                   : QStringLiteral("没有符合此关键字的日志。清空搜索可显示全部记录。");
            setLocalizedText(empty_, source);
        }
        if (atEnd) text_->verticalScrollBar()->setValue(text_->verticalScrollBar()->maximum());
        else text_->verticalScrollBar()->setValue(previous);
        setLocalizedText(summary_, QStringLiteral("显示 %1 条 / 保留 %2 条（最多 %3 条）"),
                         {QString::number(visible.size()), QString::number(entries.size()), QString::number(MaintenanceLogService::maximumEntries)});
        clear_->setEnabled(!entries.isEmpty());
        export_->setEnabled(!visible.isEmpty());
        const auto preferences = service_->preferences();
        if (preferences.saveLogs) {
            setLocalizedText(path_, QStringLiteral("日志文件：%1"), {QDir::toNativeSeparators(service_->logFilePath())});
            path_->setVisible(true);
        } else {
            setLocalizedText(path_, QStringLiteral("磁盘日志保存已关闭；当前记录仅保留在本次运行中。"));
            path_->setVisible(true);
        }
        showStorageError(service_->lastError());
    }
    void clearCurrent() {
        if (!service_ || service_->entries().isEmpty()) return;
        QMessageBox box(QMessageBox::Question, localize(QStringLiteral("清空当前日志")),
                        localize(QStringLiteral("清空本次运行保留的日志记录？已保存的日志文件不会删除。")),
                        QMessageBox::Yes | QMessageBox::Cancel, this);
        box.setTextFormat(Qt::PlainText);
        box.setDefaultButton(QMessageBox::Cancel);
        box.setEscapeButton(QMessageBox::Cancel);
        if (box.exec() == QMessageBox::Yes && service_) service_->clear();
    }
    QPointer<MaintenanceLogService> service_;
    std::function<void()> openSettings_;
    QLineEdit* filter_ = nullptr;
    QComboBox *source_ = nullptr, *level_ = nullptr;
    QLabel* summary_ = nullptr;
    QLabel* lastError_ = nullptr;
    QLabel* empty_ = nullptr;
    QLabel* path_ = nullptr;
    QPlainTextEdit* text_ = nullptr;
    QPushButton* settings_ = nullptr;
    QPushButton* clear_ = nullptr;
    QPushButton* export_ = nullptr;
};


QCheckBox* preference(QVBoxLayout* layout, const QString& name, const QString& title, const QString& detail) {
    auto* checkbox = new theme::WrappingCheckBox(title, layout->parentWidget());
    checkbox->setObjectName(name);
    checkbox->setAccessibleDescription(detail);
    layout->addWidget(checkbox);
    if (!detail.isEmpty()) layout->addWidget(label(detail, layout->parentWidget(), QStringLiteral("setting_description"), true));
    return checkbox;
}

QComboBox* appearanceField(QVBoxLayout* layout, const QString& name, const QString& title) {
    auto* combo = new QComboBox(layout->parentWidget());
    combo->setObjectName(name);
    combo->setAccessibleName(title);
    combo->setProperty(general_settings::translationItemsProperty, true);
    layout->addLayout(theme::comboRow(combo, title));
    return combo;
}

QComboBox* canvasBackgroundChoice(QVBoxLayout* layout) {
    auto* combo = appearanceField(layout, QStringLiteral("settings_canvas_background"), QStringLiteral("画布背景"));
    combo->setIconSize(QSize(24, 18));
    combo->addItem(QStringLiteral("深灰"), theme::modeId(theme::Mode::gray));
    combo->addItem(QStringLiteral("黑色"), theme::modeId(theme::Mode::black));
    combo->addItem(QStringLiteral("亮色"), theme::modeId(theme::Mode::light));
    return combo;
}

QIcon modeSwatch(const QColor& background, const QColor& detail) {
    QPixmap sample(48, 36);
    sample.setDevicePixelRatio(2);
    sample.fill(Qt::transparent);
    QPainter painter(&sample);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setBrush(background);
    painter.setPen(QApplication::palette().color(QPalette::Mid));
    painter.drawRoundedRect(QRectF(1, 1, 22, 16), 5, 5);
    painter.setPen(Qt::NoPen);
    painter.setBrush(detail);
    painter.drawRoundedRect(QRectF(5, 5, 14, 3), 1.5, 1.5);
    painter.drawRoundedRect(QRectF(5, 10, 8, 3), 1.5, 1.5);
    painter.end();
    return QIcon(sample);
}

QIcon monetSwatch(const theme::MonetPalette& tones) {
    QPixmap sample(56, 36);
    sample.setDevicePixelRatio(2);
    sample.fill(Qt::transparent);
    QPainter painter(&sample);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setPen(Qt::NoPen);
    painter.setBrush(tones.supporting);
    painter.drawEllipse(QRectF(11, 1, 16, 16));
    painter.setBrush(tones.focus);
    painter.drawEllipse(QRectF(1, 1, 16, 16));
    painter.end();
    return QIcon(sample);
}

void updateColorButton(QPushButton* button, const QColor& color) {
    QPixmap sample(44, 44);
    sample.setDevicePixelRatio(2);
    sample.fill(Qt::transparent);
    QPainter painter(&sample);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setBrush(color);
    painter.setPen(QApplication::palette().color(QPalette::Mid));
    painter.drawEllipse(QRectF(1, 1, 20, 20));
    painter.end();
    button->setIcon(QIcon(sample));
    button->setText(color.name().toUpper());
    button->setAccessibleDescription(button->text());
}

// The editor window and the embedded page have different amounts of space.
class SettingsWrapper final : public QWidget {
public:
    using QWidget::QWidget;
    std::function<void(bool, bool)> setCollapsed;
    std::function<void()> contentsChanged;
    void refreshSidebar() {
        if (setCollapsed) setCollapsed(width() < 800 || QSettings().value("ui/settingsSidebarCollapsed", false).toBool(), false);
    }
    void scheduleSidebarRefresh() {
        if (sidebarRefreshPending_) return;
        sidebarRefreshPending_ = true;
        QTimer::singleShot(0, this, [this] {
            sidebarRefreshPending_ = false;
            refreshSidebar();
        });
    }
protected:
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (event->type() == QEvent::LayoutRequest && !contentsRefreshPending_) {
            contentsRefreshPending_ = true;
            QTimer::singleShot(0, this, [this] {
                contentsRefreshPending_ = false;
                if (contentsChanged) contentsChanged();
            });
        }
        return QWidget::eventFilter(watched, event);
    }
    void changeEvent(QEvent* event) override {
        QWidget::changeEvent(event);
        if (event->type() == QEvent::FontChange || event->type() == QEvent::LanguageChange)
            scheduleSidebarRefresh();
    }
    void resizeEvent(QResizeEvent* event) override {
        QWidget::resizeEvent(event);
        if (event->size().width() != event->oldSize().width()) refreshSidebar();
    }
private:
    bool contentsRefreshPending_ = false;
    bool sidebarRefreshPending_ = false;
};

class SidebarButton final : public QPushButton {
public:
    using QPushButton::QPushButton;
    void alignWith(QListWidget* categories) { categories_ = categories; }
    QSize sizeHint() const override {
        auto size = QPushButton::sizeHint();
        size.setHeight(qMax(40, fontMetrics().height() + 20));
        return size;
    }
    QSize minimumSizeHint() const override { return sizeHint(); }
protected:
    void paintEvent(QPaintEvent*) override {
        if (!categories_ || !categories_->count()) return;
        QStyleOptionButton button;
        initStyleOption(&button);
        button.text.clear();
        button.icon = {};
        QPainter painter(this);
        style()->drawControl(QStyle::CE_PushButton, &button, &painter, this);
        QStyleOptionViewItem item;
        item.initFrom(categories_);
        item.rect = categories_->visualItemRect(categories_->item(0));
        item.font = font();
        item.fontMetrics = fontMetrics();
        item.features = QStyleOptionViewItem::HasDisplay | QStyleOptionViewItem::HasDecoration;
        item.text = categories_->item(0)->text();
        item.icon = icon();
        item.decorationSize = iconSize();
        item.decorationAlignment = Qt::AlignCenter;
        item.displayAlignment = Qt::AlignLeft | Qt::AlignVCenter;
        auto iconRect = categories_->style()->subElementRect(QStyle::SE_ItemViewItemDecoration, &item, categories_);
        auto textRect = categories_->style()->subElementRect(QStyle::SE_ItemViewItemText, &item, categories_);
        const int textMargin = categories_->style()->pixelMetric(QStyle::PM_FocusFrameHMargin, &item, categories_) + 1;
        textRect.adjust(textMargin, 0, -textMargin, 0);
        const int dx = categories_->viewport()->mapTo(parentWidget(), QPoint()).x() - x();
        const int dy = rect().center().y() - item.rect.center().y();
        iconRect.translate(dx, dy);
        textRect.translate(dx, dy);
        icon().paint(&painter, iconRect, Qt::AlignCenter, isEnabled() ? QIcon::Normal : QIcon::Disabled);
        painter.setFont(font());
        painter.setPen(palette().color(isEnabled() ? QPalette::Active : QPalette::Disabled, QPalette::ButtonText));
        // Keep the item alignment, but the header has no vertical scrollbar.
        textRect.setRight(rect().right() - 8);
        painter.drawText(textRect, Qt::AlignLeft | Qt::AlignVCenter, text());
    }
private:
    QListWidget* categories_ = nullptr;
};

bool removeLayoutWidget(QLayout* layout, QWidget* widget) {
    for (int index = 0; index < layout->count(); ++index) {
        auto* item = layout->itemAt(index);
        if (item->widget() == widget) {
            delete layout->takeAt(index);
            return true;
        }
        if (item->layout() && removeLayoutWidget(item->layout(), widget)) return true;
    }
    return false;
}

void wrapSettingsActions(QLayout* layout) {
    for (int index = 0; index < layout->count(); ++index) {
        auto* nested = layout->itemAt(index)->layout();
        if (!nested) continue;
        wrapSettingsActions(nested);
        if (!qobject_cast<QHBoxLayout*>(nested) && !qobject_cast<QGridLayout*>(nested)) continue;
        int buttons = 0;
        bool onlyButtons = true;
        for (int child = 0; child < nested->count(); ++child) {
            auto* item = nested->itemAt(child);
            if (qobject_cast<QAbstractButton*>(item->widget())) ++buttons;
            else if (!item->spacerItem()) onlyButtons = false;
        }
        auto* box = qobject_cast<QBoxLayout*>(layout);
        if (!box || !onlyButtons || buttons < 2) continue;
        auto* flow = new theme::FlowLayout;
        flow->setSpacing(qMax(8, nested->spacing()));
        while (auto* item = nested->takeAt(0)) {
            if (item->widget()) flow->addItem(item);
            else delete item;
        }
        delete box->takeAt(index);
        box->insertLayout(index, flow);
    }
}

void arrangeSettingsCards(QWidget* root) {
    // Keep each panel's identity and search metadata on its outer section.
    // Moving its existing layout preserves controls, drafts and signal bindings.
    QList<QPointer<QWidget>> sections;
    for (auto* section : root->findChildren<QWidget*>()) sections.append(section);
    for (const auto& guarded : sections) {
        auto* section = guarded.data();
        if (!section) continue;
        if (section->property("role") != QStringLiteral("surface") || !section->layout()) continue;
        QLabel* title = nullptr;
        for (auto* candidate : section->findChildren<QLabel*>(QString(), Qt::FindDirectChildrenOnly))
            if (candidate->objectName() == "panel_heading" || candidate->objectName() == "ai_heading") {
                title = candidate;
                break;
            }
        if (!title || !removeLayoutWidget(section->layout(), title)) continue;
        if (section->objectName() == "settings_appearance_panel" || section->objectName() == "settings_canvas_panel")
            for (auto* description : section->findChildren<QLabel*>("panel_description", Qt::FindDirectChildrenOnly)) {
                title->setToolTip(description->text());
                delete description;
            }
        auto* body = new QFrame(section);
        body->setObjectName(QStringLiteral("settings_card_body"));
        body->setProperty("role", QStringLiteral("surface"));
        body->setLayout(section->layout());
        section->setProperty("role", QVariant{});
        section->setProperty("settingsCard", true);
        auto* outer = new QVBoxLayout(section);
        outer->setContentsMargins(0, 0, 0, 0);
        outer->setSpacing(8);
        title->setProperty("settingsCardTitle", true);
        title->setContentsMargins(4, 0, 4, 0);
        outer->addWidget(title);
        outer->addWidget(body);
    }
    for (auto* widget : root->findChildren<QWidget*>())
        if (widget->layout()) wrapSettingsActions(widget->layout());
}

class SettingsPage final : public QScrollArea {
public:
    SettingsPage(EditorWorkspace* editor, QWidget* parent, TaskQueue* queue) : QScrollArea(parent), editor_(editor) {
        setObjectName(QStringLiteral("settings_page"));
        setAccessibleName(QStringLiteral("设置"));
        auto* body = pageBody(this, QStringLiteral("设置"), {});
        body_ = body;
        searchHighlight_ = new QFrame(viewport());
        searchHighlight_->setObjectName("settings_search_highlight");
        searchHighlight_->setAttribute(Qt::WA_TransparentForMouseEvents);
        searchHighlight_->hide();
        connect(verticalScrollBar(), &QScrollBar::valueChanged, this, [this] {
            theme::finishReveal(viewport());
            updateSearchHighlight();
        });
        search_ = new QLineEdit(body->parentWidget());
        search_->setObjectName(QStringLiteral("settings_search"));
        search_->setAccessibleName(QStringLiteral("搜索设置"));
        search_->setPlaceholderText(QStringLiteral("搜索设置…"));
        search_->setToolTip(QStringLiteral("搜索设置名称、关键词或英文名称…"));
        search_->setClearButtonEnabled(true);
        search_->addAction(theme::icon(theme::Icon::Search), QLineEdit::LeadingPosition);
        search_->hide();
        section_ = new QComboBox(body->parentWidget());
        section_->setObjectName(QStringLiteral("settings_section"));
        section_->setAccessibleName(QStringLiteral("设置分区"));
        section_->setProperty(general_settings::translationItemsProperty, true);
        for (const auto& item : {qMakePair("all", "全部设置"), qMakePair("general", "通用"), qMakePair("processing", "处理环境"), qMakePair("editor", "节点编辑器"), qMakePair("shortcuts", "快捷键"), qMakePair("ai", "AI 与 MCP"), qMakePair("maintenance", "存储与诊断"), qMakePair("updates", "版本更新"), qMakePair("experimental", "实验性功能")})
            section_->addItem(localize(QString::fromUtf8(item.second)), QString::fromLatin1(item.first));
        body->addWidget(section_);
        section_->hide();
        connect(search_, &QLineEdit::textChanged, this, [this] {
            sectionReveal_.stop();
            theme::finishReveal(viewport());
            preferredSearchPanel_.clear();
            filterSections();
        });
        // Coalesce repeated keyboard navigation. Layout and capture only the
        // final section, without delaying the selection or its live controls.
        sectionReveal_.setSingleShot(true);
        connect(&sectionReveal_, &QTimer::timeout, this, [this] {
            if (!isVisible()) return;
            body_->activate();
            verticalScrollBar()->setValue(0);
            theme::reveal(viewport());
        });
        connect(section_, &QComboBox::currentIndexChanged, this, [this] {
            if (!search_->text().trimmed().isEmpty()) return;
            filterSections();
            verticalScrollBar()->setValue(0);
            sectionReveal_.start(0);
        });
        auto* appearance = panel(body, QStringLiteral("settings_appearance_panel"), QStringLiteral("界面"),
                                 QStringLiteral("莫奈根据启动时的系统强调色或所选颜色为窗口、菜单和面板配色。画布背景可单独设置。"));
        interfaceTheme_ = appearanceField(appearance, QStringLiteral("settings_interface_theme"), QStringLiteral("明暗模式"));
        interfaceTheme_->setIconSize(QSize(24, 18));
        interfaceTheme_->addItem(QStringLiteral("深色"), theme::modeId(theme::Mode::gray));
        interfaceTheme_->addItem(QStringLiteral("浅色"), theme::modeId(theme::Mode::light));
        auto* blackRow = new QWidget(appearance->parentWidget());
        auto* blackLayout = new QHBoxLayout(blackRow);
        blackLayout->setContentsMargins(0, 0, 0, 0);
        auto* blackLabel = label(QStringLiteral("纯黑背景"), blackRow, QStringLiteral("setting_label"));
        pureBlack_ = new theme::MaterialSwitch(blackRow);
        pureBlack_->setObjectName(QStringLiteral("settings_pure_black_background"));
        pureBlack_->setAccessibleName(blackLabel->text());
        blackLabel->setBuddy(pureBlack_);
        blackLayout->addWidget(blackLabel, 1);
        blackLayout->addWidget(pureBlack_);
        appearance->addWidget(blackRow);
        monetSource_ = appearanceField(appearance, QStringLiteral("settings_monet_source"), QStringLiteral("莫奈取色"));
        monetSource_->setIconSize(QSize(28, 18));
        monetSource_->addItem(QStringLiteral("系统强调色"), "system");
        monetSource_->addItem(QStringLiteral("海蓝"), "blue");
        monetSource_->addItem(QStringLiteral("青绿"), "jade");
        monetSource_->addItem(QStringLiteral("鸢紫"), "violet");
        monetSource_->addItem(QStringLiteral("琥珀"), "amber");
        monetSource_->addItem(QStringLiteral("自定义双色"), "duotone");
        colorRows_ = new QWidget(appearance->parentWidget());
        auto* rows = new QVBoxLayout(colorRows_);
        rows->setContentsMargins(0, 0, 0, 0);
        rows->setSpacing(10);
        const auto colorButton = [this, rows](const QString& name, const QString& title, const QString& action) {
            auto* row = new QHBoxLayout;
            auto* caption = label(title, colorRows_, QStringLiteral("setting_label"));
            auto* button = new QPushButton(colorRows_);
            button->setObjectName(name);
            button->setAccessibleName(action);
            button->setProperty(general_settings::translationDataProperty, true);
            button->setProperty("colorSwatch", true);
            button->setIconSize({22, 22});
            button->setMinimumWidth(168);
            button->setSizePolicy(QSizePolicy::Minimum, QSizePolicy::Fixed);
            caption->setBuddy(button);
            row->addWidget(caption, 1);
            row->addWidget(button);
            rows->addLayout(row);
            connect(button, &QPushButton::clicked, this, [this, button] { pickColor(button); });
            return button;
        };
        primary_ = colorButton("settings_monet_primary", QStringLiteral("主色 · 按钮与焦点"), QStringLiteral("选择主色"));
        secondary_ = colorButton("settings_monet_secondary", QStringLiteral("辅色 · 选中行与强调色"), QStringLiteral("选择辅色"));
        appearance->addWidget(colorRows_);
        auto* paletteRow = new QHBoxLayout;
        pluginThemes_ = new QPushButton(QStringLiteral("插件主题…"), appearance->parentWidget());
        pluginThemes_->setObjectName("settings_plugin_themes");
        resetColors_ = new QPushButton(QStringLiteral("恢复默认配色"), appearance->parentWidget());
        resetColors_->setObjectName("settings_reset_colors");
        paletteRow->addWidget(pluginThemes_);
        paletteRow->addWidget(resetColors_);
        paletteRow->addStretch();
        appearance->addLayout(paletteRow);
        connect(pluginThemes_, &QPushButton::clicked, this, [this] {
            showPluginThemes(this);
            refresh();
        });
        connect(monetSource_, &QComboBox::currentIndexChanged, this, [this] {
            const auto source = monetSource_->currentData().toString();
            if (source == "duotone") {
                const auto pair = theme::duotoneSeeds();
                saveColors({{theme::duotoneEnabledKey, true}, {theme::duotonePrimaryKey, pair.primary.name()},
                            {theme::duotoneSecondaryKey, pair.secondary.name()}});
            } else if (source == "custom") {
                saveColors({{theme::duotoneEnabledKey, QVariant{}}, {theme::useColorsKey, true}});
            } else {
                // Switching sources leaves the last imported palette available.
                const bool hasCustom = monetSource_->findData("custom") >= 0;
                saveColors({{theme::duotoneEnabledKey, QVariant{}}, {theme::sourceKey, source},
                            {theme::useColorsKey, hasCustom ? QVariant(false) : QVariant{}}});
            }
        });
        connect(resetColors_, &QPushButton::clicked, this, [this] {
            saveColors({{theme::appearanceKey, QVariant{}}, {theme::sourceKey, QVariant{}}, {theme::primaryKey, QVariant{}},
                        {theme::secondaryKey, QVariant{}}, {theme::useColorsKey, QVariant{}},
                        {theme::duotoneEnabledKey, QVariant{}}, {theme::duotonePrimaryKey, QVariant{}},
                        {theme::duotoneSecondaryKey, QVariant{}}});
        });
        motion_ = preference(appearance, QStringLiteral("settings_reduced_motion"), QStringLiteral("减少动态效果"), {});
        trackSection(appearance->parentWidget(), "general");
        addSection(createGeneralSettingsPanel(editor_, body->parentWidget()), "general");
        addSection(createRuntimeSettingsPanel(editor_, body->parentWidget()), "processing");
        if (queue) addSection(createTaskSettingsPanel(queue, body->parentWidget()), "processing");
        addSection(createEditingModeSettingsPanel(body->parentWidget()), "editor");
        auto* canvas = panel(body, QStringLiteral("settings_canvas_panel"), QStringLiteral("画布显示"),
                             QCoreApplication::translate("FppUi", "仅更改画布背景，节点保持实心颜色。"));
        canvasBackground_ = canvasBackgroundChoice(canvas);
        grid_ = preference(canvas, QStringLiteral("settings_show_grid"), QStringLiteral("显示网格"), QStringLiteral("隐藏网格不会改变吸附设置。"));
        gridStyle_ = appearanceField(canvas, QStringLiteral("settings_grid_style"), QStringLiteral("网格样式"));
        gridStyle_->addItem(QStringLiteral("线网格"), QStringLiteral("lines"));
        gridStyle_->addItem(QStringLiteral("点网格"), QStringLiteral("dots"));
        snap_ = preference(canvas, QStringLiteral("settings_snap_to_grid"), QStringLiteral("吸附网格"),
                           QStringLiteral("关闭后可自由拖动节点和逻辑块。多选拖动会保持节点间距。"));
        minimap_ = preference(canvas, QStringLiteral("settings_show_minimap"), QStringLiteral("显示小地图"), {});
        trackSection(canvas->parentWidget(), "editor");
        addSection(createEditorPreferencesPanel(editor_, body->parentWidget()), "editor");
        addSection(createShellShortcutSettingsPanel(body->parentWidget()), "shortcuts");
        addSection(createAiSettingsPanel(body->parentWidget()), "ai");
        addSection(createAiBehaviorSettingsPanel(editor_, body->parentWidget()), "ai");
        addSection(createMcpSettingsPanel(editor_, body->parentWidget()), "ai");
        addSection(createMaintenanceSettingsPanel(editor_, body->parentWidget()), "maintenance");
        addSection(createUpdateSettingsPanel(body->parentWidget()), "updates");
        addSection(createExperimentalSettingsPanel(editor_, body->parentWidget()), "experimental");
        auto* environment = panel(body, QStringLiteral("settings_environment_panel"), QStringLiteral("环境与存储"), {});
        environment->addWidget(label(QStringLiteral("后端库路径"), environment->parentWidget(), QStringLiteral("setting_label")));
        backend_ = label({}, environment->parentWidget(), QStringLiteral("settings_backend_path"), true);
        backend_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        backend_->setAccessibleName(QStringLiteral("后端库路径"));
        environment->addWidget(backend_);
        environment->addWidget(label(QStringLiteral("应用数据目录"), environment->parentWidget(), QStringLiteral("setting_label")));
        dataPath_ = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
        auto* data = label(QDir::toNativeSeparators(dataPath_), environment->parentWidget(), QStringLiteral("settings_data_path"), true);
        data->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        data->setAccessibleName(QStringLiteral("应用数据目录"));
        environment->addWidget(data);
        auto* openData = button(QStringLiteral("打开数据目录"), theme::Icon::External, environment->parentWidget(), QStringLiteral("settings_open_data_directory"));
        openData->setEnabled(!dataPath_.isEmpty());
        environment->addWidget(openData);
        status_ = label({}, body->parentWidget(), QStringLiteral("settings_status"), true);
        status_->setAccessibleName(QStringLiteral("设置保存状态"));
        status_->hide();
        body->addWidget(status_);
        trackSection(environment->parentWidget(), "maintenance");
        empty_ = label(QStringLiteral("没有匹配的设置，试试其他关键词。"), body->parentWidget(), QStringLiteral("settings_empty"), true);
        body->addWidget(empty_);
        empty_->hide();
        body->addStretch();
        arrangeSettingsCards(body->parentWidget());

        connect(interfaceTheme_, &QComboBox::currentIndexChanged, this, [this] {
            const auto mode = interfaceTheme_->currentData() == "light" ? theme::Mode::light : theme::preferredDarkMode();
            saveColors({{theme::settingsKey, theme::modeId(mode)}});
        });
        connect(pureBlack_, &QCheckBox::toggled, this, [this](bool checked) {
            saveColors({{theme::settingsKey, theme::modeId(checked ? theme::Mode::black : theme::Mode::gray)}});
        });
        connect(canvasBackground_, &QComboBox::currentIndexChanged, this, [this] {
            persist("editor/canvasBackground", canvasBackground_->currentData());
            if (editor_) editor_->canvas()->setBackgroundMode(theme::modeFromId(canvasBackground_->currentData().toString()));
            notifyEditorPreferencesChanged();
        });
        connect(grid_, &QCheckBox::toggled, this, [this](bool value) {
            persist(kGridKey, value);
            if (editor_) editor_->canvas()->setGridVisible(value);
            synchronizeAction("view_toggle_grid", value);
            notifyEditorPreferencesChanged();
        });
        connect(gridStyle_, &QComboBox::currentIndexChanged, this, [this] {
            persist("editor/gridStyle", gridStyle_->currentData());
            if (editor_) editor_->canvas()->setGridStyle(selectedGridStyle());
            notifyEditorPreferencesChanged();
        });
        connect(snap_, &QCheckBox::toggled, this, [this](bool value) {
            persist("editor/snapToGrid", value);
            if (editor_) editor_->canvas()->setSnapToGrid(value);
            notifyEditorPreferencesChanged();
        });
        connect(minimap_, &QCheckBox::toggled, this, [this](bool value) {
            persist(kMinimapKey, value);
            if (editor_) editor_->canvas()->setMiniMapVisible(value);
            synchronizeAction("view_toggle_minimap", value);
            notifyEditorPreferencesChanged();
        });
        connect(motion_, &QCheckBox::toggled, this, [this](bool value) {
            persist(kReducedMotionKey, value);
            applyReducedMotion(value);
        });
        connect(openData, &QPushButton::clicked, this, [this] {
            if (!QDir().mkpath(dataPath_)) {
                showError(this, QStringLiteral("无法打开数据目录"), QStringLiteral("无法创建目录，请检查访问权限。\n%1").arg(QDir::toNativeSeparators(dataPath_)));
            } else if (!QDesktopServices::openUrl(QUrl::fromLocalFile(dataPath_))) {
                showError(this, QStringLiteral("无法打开数据目录"), QStringLiteral("系统文件管理器未能打开此目录。\n%1").arg(QDir::toNativeSeparators(dataPath_)));
            }
        });
        if (editor_) connect(editor_, &QObject::destroyed, this, [this] {
            // Clear the observer before touching only the settings page widgets.
            editor_.clear();
            canvasBackground_->setEnabled(false);
            grid_->setEnabled(false);
            gridStyle_->setEnabled(false);
            snap_->setEnabled(false);
            minimap_->setEnabled(false);
            backend_->setText(QStringLiteral("当前没有可用的编辑器"));
        });
        if (qApp) qApp->installEventFilter(this);
        refresh();
        prepareSettingsSearch(this);
        filterSections();
    }

    void locateSearchResult(const QString& panelId) {
        preferredSearchPanel_ = panelId;
        filterSections();
    }


protected:
    void showEvent(QShowEvent* event) override {
        QScrollArea::showEvent(event);
        refresh();
        translateWidgetTree(this);
        filterSections();
    }

    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
            static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == kReducedMotionEvent) {
            const QSignalBlocker block(motion_);
            motion_->setChecked(qApp->property(kReducedMotionEvent).toBool());
        }
        if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
            static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == general_settings::pluginsEnabledProperty)
            pluginThemes_->setVisible(pluginsEnabled());
        return QScrollArea::eventFilter(watched, event);
    }

private:
    void updateSearchHighlight() {
        if (!searchHighlight_) return;
        if (!searchTarget_ || search_->text().trimmed().isEmpty() || !searchTarget_->isVisibleTo(widget())) {
            searchHighlight_->hide(); return;
        }
        QRect area(searchTarget_->mapTo(viewport(), QPoint()), searchTarget_->size());
        area = area.adjusted(-4,-3,4,3).intersected(viewport()->rect());
        if (area.isEmpty()) { searchHighlight_->hide(); return; }
        const auto color = palette().color(QPalette::Link);
        const auto style = QStringLiteral("QFrame { border: 1px solid rgba(%1,%2,%3,135); border-radius: 8px; background: rgba(%1,%2,%3,16); }")
            .arg(color.red()).arg(color.green()).arg(color.blue());
        if (searchHighlight_->styleSheet() != style) searchHighlight_->setStyleSheet(style);
        searchHighlight_->setGeometry(area);
        searchHighlight_->raise();
        searchHighlight_->show();
    }

    void trackSection(QWidget* widget, const char* category) {
        sections_.push_back({widget, QString::fromLatin1(category)});
        // Capture only static search metadata. Never index user edits, provider
        // names, file paths or diagnostic output from the section widget tree.
        widget->setProperty("settingsSearchOrder", sections_.size() - 1);
    }

    void addSection(QWidget* widget, const char* category) {
        body_->addWidget(widget);
        trackSection(widget, category);
    }

    void filterSections() {
        const auto query = search_->text().simplified();
        const auto selected = section_->currentData().toString();
        // Without a query, hiding unrelated cards already collapses their
        // layout space. Keep the original order and the nested controls intact.
        if (query.isEmpty() && !searchActive_) {
            for (const auto& entry : sections_)
                entry.widget->setVisible(selected == QStringLiteral("all") || selected == entry.category);
            return;
        }
        searchActive_ = !query.isEmpty();
        QList<QPair<int, QWidget*>> ranked;
        for (const auto& entry : sections_) {
            const int score = filterSettingsPanel(entry.widget, query);
            const bool visible = score >= 0 && (!query.isEmpty() || selected == QStringLiteral("all") || selected == entry.category);
            entry.widget->setVisible(visible);
            entry.widget->setProperty("settingsSearchScore", score);
            entry.widget->setProperty("settingsSearchQuery", visible ? query : QString());
            // Clearing search also restores the order of the hidden sections.
            if (visible || !searchActive_) ranked.append({score, entry.widget});
        }
        std::stable_sort(ranked.begin(), ranked.end(), [](const auto& left, const auto& right) { return left.first > right.first; });
        // The controls precede all sections. Move only panels, preserving their
        // editors, focus, validation state and all in-flight network operations.
        int position = body_->indexOf(section_) + 1;
        for (const auto& entry : ranked) {
            if (body_->indexOf(entry.second) != position) body_->insertWidget(position, entry.second);
            ++position;
        }
        if (empty_) empty_->setVisible(ranked.isEmpty());
        searchTarget_.clear();
        if (!query.isEmpty() && !ranked.isEmpty()) {
            auto* best = ranked.first().second;
            if (!preferredSearchPanel_.isEmpty()) {
                auto* preferred = findChild<QWidget*>(preferredSearchPanel_);
                if (preferred && preferred->isVisibleTo(widget())) best = preferred;
            }
            searchTarget_ = qobject_cast<QWidget*>(best->property("settingsSearchTarget").value<QObject*>());
            if (!searchTarget_) {
                const auto titles = best->findChildren<QLabel*>("panel_heading");
                searchTarget_ = titles.isEmpty() ? best : titles.first();
            }
        }
        QTimer::singleShot(0, this, [this, query] {
            if (search_->text().simplified() != query) return;
            if (searchTarget_) ensureWidgetVisible(searchTarget_, 12, 48);
            updateSearchHighlight();
        });
    }

    void persist(const char* key, const QVariant& value) {
        QSettings settings;
        settings.setValue(QLatin1String(key), value);
        settings.sync();
        setLocalizedText(status_, settings.status() == QSettings::NoError ? QStringLiteral("设置已保存")
                          : QStringLiteral("本次设置已在当前窗口生效，但无法写入偏好文件；请检查配置目录权限。"));
        status_->show();
    }


    QAction* editorDisplayAction(const char* name) const {
        const auto* actionName = qstrcmp(name, "view_toggle_grid") == 0
            ? "editor_action_toggle_grid" : "editor_action_toggle_minimap";
        auto* editorWindow = editor_ ? qobject_cast<EditorWindow*>(editor_->window()) : nullptr;
        return editorWindow ? editorWindow->findChild<QAction*>(QLatin1String(actionName)) : nullptr;
    }

    void synchronizeAction(const char* name, bool value) {
        if (auto* action = editorDisplayAction(name)) {
            const QSignalBlocker blocker(action);
            action->setChecked(value);
        }
    }

    void bindAction(const char* name, QCheckBox* checkbox, QPointer<QAction>& bound) {
        auto* action = editorDisplayAction(name);
        if (bound == action) return;
        if (bound) disconnect(bound, nullptr, this, nullptr);
        bound = action;
        if (!action) return;
        connect(action, &QAction::toggled, this, [checkbox](bool value) {
            const QSignalBlocker block(checkbox);
            checkbox->setChecked(value);
        });
    }

    void pickColor(QPushButton* button) {
        auto pair = theme::duotoneSeeds();
        const bool primary = button == primary_;
        auto& color = primary ? pair.primary : pair.secondary;
        MonetPicker picker(color, this);
        picker.setWindowTitle(button->accessibleName());
        // Coalesce drag events. Only an accepted color reaches QSettings.
        QTimer preview;
        preview.setSingleShot(true);
        connect(&picker, &MonetPicker::currentColorChanged, &preview, [&] {
            if (!preview.isActive()) preview.start(60);
        });
        connect(&preview, &QTimer::timeout, &picker, [&] {
            color = picker.currentColor();
            theme::apply(*qApp, theme::savedMode(), pair);
            updateColorButton(button, color);
        });
        const auto result = picker.exec();
        preview.stop();
        if (result == QDialog::Accepted && picker.currentColor().isValid()) {
            saveColors({{primary ? theme::duotonePrimaryKey : theme::duotoneSecondaryKey,
                         picker.currentColor().name()}});
        } else {
            theme::apply(*qApp, theme::savedMode());
            refreshColors();
        }
    }

    void saveColors(const QVariantMap& changes) {
        const bool saved = theme::saveAppearanceSettings(changes);
        // A failed write rolls back any live preview too.
        theme::apply(*qApp, theme::savedMode());
        if (saved) {
            status_->hide();
        } else {
            setLocalizedText(status_, QStringLiteral("无法保存配色，请检查配置目录权限。"));
            status_->show();
        }
        refreshColors();
    }

    void refreshColors() {
        const QSignalBlocker block(monetSource_);
        const QSignalBlocker themeBlock(interfaceTheme_);
        const QSignalBlocker blackBlock(pureBlack_);
        const auto mode = theme::savedMode();
        const auto dark = theme::preferredDarkMode();
        interfaceTheme_->setCurrentIndex(interfaceTheme_->findData(mode == theme::Mode::light ? "light" : "gray"));
        pureBlack_->setChecked(dark == theme::Mode::black);
        pureBlack_->parentWidget()->setVisible(mode != theme::Mode::light);
        const QSettings settings;
        const bool picking = settings.value(theme::duotoneEnabledKey, false).toBool();
        const auto pair = theme::duotoneSeeds();
        const auto plugin = theme::pluginSeeds();
        const auto& seeds = picking ? pair : plugin;
        colorRows_->setVisible(picking);
        if (picking) {
            updateColorButton(primary_, pair.primary);
            updateColorButton(secondary_, pair.secondary);
        }
        for (int i = 0; i < interfaceTheme_->count(); ++i) {
            const auto tones = theme::monetPalette(interfaceTheme_->itemData(i) == "light" ? theme::Mode::light : dark, seeds);
            interfaceTheme_->setItemIcon(i, modeSwatch(tones.page, tones.focus));
        }
        for (int i = 0; i < canvasBackground_->count(); ++i) {
            const auto& tones = canvas::style::background(theme::modeFromId(canvasBackground_->itemData(i).toString()));
            canvasBackground_->setItemIcon(i, modeSwatch(tones.page, tones.gridMajor));
        }
        const bool hasCustom = plugin.primary.isValid() || plugin.secondary.isValid();
        const int custom = monetSource_->findData("custom");
        if (hasCustom && custom < 0) monetSource_->addItem(localize(QStringLiteral("插件配色")), "custom");
        if (!hasCustom && custom >= 0) monetSource_->removeItem(custom);
        const auto source = settings.value(theme::sourceKey, "system").toString();
        const int base = source == "custom" || source == "duotone" ? 0 : monetSource_->findData(source);
        if (picking) monetSource_->setCurrentIndex(monetSource_->findData("duotone"));
        else monetSource_->setCurrentIndex(hasCustom && plugin.enabled ? monetSource_->findData("custom") : qMax(0, base));
        resetColors_->setVisible(settings.contains(theme::appearanceKey) || hasCustom || base > 0 || !plugin.enabled || picking ||
                                 settings.contains(theme::duotonePrimaryKey) || settings.contains(theme::duotoneSecondaryKey));
        for (int i = 0; i < monetSource_->count(); ++i) {
            const auto id = monetSource_->itemData(i).toString();
            auto option = id == "duotone" ? pair : plugin;
            option.enabled = id == "custom" || id == "duotone";
            if (!option.enabled) option.base = theme::monetSeed(id);
            monetSource_->setItemIcon(i, monetSwatch(theme::monetPalette(mode, option)));
        }
    }

    canvas::CanvasView::GridStyle selectedGridStyle() const {
        using Style = canvas::CanvasView::GridStyle;
        return gridStyle_->currentData() == "dots" ? Style::dots : Style::lines;
    }

    void refresh() {
        QSettings settings;
        const auto set = [](QCheckBox* checkbox, bool value) {
            const QSignalBlocker block(checkbox);
            checkbox->setChecked(value);
        };
        pluginThemes_->setVisible(pluginsEnabled());
        refreshColors();
        const QSignalBlocker backgroundBlock(canvasBackground_);
        const QSignalBlocker gridStyleBlock(gridStyle_);
        const auto preferences = readEditorPreferences(settings);
        canvasBackground_->setCurrentIndex(canvasBackground_->findData(theme::modeId(preferences.canvasBackground)));
        gridStyle_->setCurrentIndex(gridStyle_->findData(preferences.gridStyle));
        set(grid_, preferences.showGrid);
        set(snap_, preferences.snapToGrid);
        set(minimap_, preferences.showMinimap);
        set(motion_, settings.value(QLatin1String(kReducedMotionKey), false).toBool());
        const bool enabled = !editor_.isNull();
        canvasBackground_->setEnabled(enabled);
        grid_->setEnabled(enabled);
        gridStyle_->setEnabled(enabled);
        snap_->setEnabled(enabled);
        minimap_->setEnabled(enabled);
        if (editor_) {
            editor_->canvas()->setBackgroundMode(preferences.canvasBackground);
            editor_->canvas()->setGridStyle(selectedGridStyle());
            editor_->canvas()->setSnapToGrid(preferences.snapToGrid);
            editor_->canvas()->setGridVisible(grid_->isChecked());
            editor_->canvas()->setMiniMapVisible(minimap_->isChecked());
            const auto path = editor_->backendPath();
            backend_->setText(path.isEmpty() ? QStringLiteral("未找到后端库路径") : QDir::toNativeSeparators(path));
        } else {
            backend_->setText(QStringLiteral("当前没有可用的编辑器"));
        }
        // Actions can be created after this page; showing it binds them without a polling timer.
        bindAction("view_toggle_grid", grid_, gridAction_);
        bindAction("view_toggle_minimap", minimap_, minimapAction_);
        synchronizeAction("view_toggle_grid", grid_->isChecked());
        synchronizeAction("view_toggle_minimap", minimap_->isChecked());
        applyReducedMotion(motion_->isChecked());
    }

    struct Section { QWidget* widget; QString category; };
    QList<Section> sections_;
    QVBoxLayout* body_ = nullptr;
    QLineEdit* search_ = nullptr;
    QComboBox* section_ = nullptr;
    QTimer sectionReveal_;
    bool searchActive_ = false;
    QLabel* empty_ = nullptr;
    QPointer<EditorWorkspace> editor_;
    QPushButton* pluginThemes_ = nullptr;
    QPushButton* resetColors_ = nullptr;
    QComboBox* interfaceTheme_ = nullptr;
    QCheckBox* pureBlack_ = nullptr;
    QComboBox* monetSource_ = nullptr;
    QWidget* colorRows_ = nullptr;
    QPushButton* primary_ = nullptr;
    QPushButton* secondary_ = nullptr;
    QString preferredSearchPanel_;
    QPointer<QWidget> searchTarget_;
    QFrame* searchHighlight_ = nullptr;
    QComboBox* canvasBackground_ = nullptr;
    QCheckBox* grid_ = nullptr;
    QComboBox* gridStyle_ = nullptr;
    QCheckBox* snap_ = nullptr;
    QCheckBox* minimap_ = nullptr;
    QCheckBox* motion_ = nullptr;
    QLabel* backend_ = nullptr;
    QLabel* status_ = nullptr;
    QString dataPath_;
    QPointer<QAction> gridAction_;
    QPointer<QAction> minimapAction_;
};

} // namespace

std::vector<std::pair<QString, QString>> reusableGraphTemplateNames() {
    std::vector<std::pair<QString, QString>> result;
    for (const auto& entry : storedTemplates())
        if (entry.valid) result.emplace_back(entry.id, entry.name);
    return result;
}

bool readReusableGraphTemplate(const QString& id, QString* name,
                               model::PipelineGraph* graph, QString* error) {
    if (error) error->clear();
    if (!graph || id.isEmpty()) {
        if (error) *error = localize(QCoreApplication::translate("FppUi", "请选择有效的配置模板。"));
        return false;
    }
    const auto entries = storedTemplates();
    const auto entry = std::ranges::find_if(entries, [&](const auto& value) { return value.id == id; });
    if (entry == entries.end() || !entry->valid) {
        if (error) *error = localize(QCoreApplication::translate("FppUi", "模板已不存在或无法读取，请重新选择。"));
        return false;
    }
    *graph = entry->graph.deepCopy();
    if (name) *name = entry->name;
    return true;
}

void applySavedMotionPreference() {
    applyReducedMotion(QSettings().value(QLatin1String(kReducedMotionKey), false).toBool());
}

QWidget* createConfigurationPage(EditorWorkspace* editor, QWidget* parent,
                                 std::function<void()> openEditor,
                                 std::function<void()> returnToProject) {
    return new ConfigurationPage(editor, parent, std::move(openEditor), std::move(returnToProject));
}

QWidget* createSettingsPage(EditorWorkspace* editor, QWidget* parent, TaskQueue* queue) {
    // The sidebar is the visible category selector. The page keeps the section model.
    auto* page = new SettingsPage(editor, nullptr, queue);
    auto* section = page->findChild<QComboBox*>(QStringLiteral("settings_section"));
    auto* heading = page->findChild<QLabel*>(QStringLiteral("page_heading"));

    auto* wrapper = new SettingsWrapper(parent);
    wrapper->setObjectName(QStringLiteral("settings_page_wrapper"));
    auto* layout = new QHBoxLayout(wrapper);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(0);

    auto* sidebar = new theme::Sidebar(wrapper);
    sidebar->setObjectName(QStringLiteral("settings_sidebar"));
    auto* contents = sidebar->contents();
    auto* sidebarLayout = new QVBoxLayout(contents);
    sidebarLayout->setContentsMargins(14, 20, 14, 14);
    sidebarLayout->setSpacing(2);
    auto* collapseButton = new SidebarButton(QStringLiteral("收起侧边栏"), contents);
    collapseButton->setObjectName(QStringLiteral("settings_sidebar_collapse"));
    collapseButton->setFlat(true);
    collapseButton->setProperty("retainIcon", true);
    collapseButton->setIcon(theme::icon(theme::Icon::PanelLeft));
    collapseButton->setIconSize(QSize(20, 20));
    collapseButton->setFixedHeight(40);
    collapseButton->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
    collapseButton->setAccessibleName(QStringLiteral("收起侧边栏"));
    sidebarLayout->addWidget(collapseButton);

    auto* categories = new QListWidget(contents);
    categories->setObjectName(QStringLiteral("settings_categories"));
    categories->setAccessibleName(QStringLiteral("设置分区"));
    categories->setProperty("settingsNavigation", true);
    categories->setIconSize(QSize(20, 20));
    categories->setSpacing(2);
    categories->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    categories->setUniformItemSizes(true);
    collapseButton->alignWith(categories);
    sidebarLayout->addWidget(categories, 1);

    if (section) {
        static const QHash<QString, QString> categoryLabels{
            {QStringLiteral("shortcuts"), QStringLiteral("快捷键")},
            {QStringLiteral("all"), QStringLiteral("全部设置")}, {QStringLiteral("general"), QStringLiteral("通用")},
            {QStringLiteral("processing"), QStringLiteral("处理环境")}, {QStringLiteral("editor"), QStringLiteral("节点编辑器")},
            {QStringLiteral("ai"), QStringLiteral("AI 与 MCP")}, {QStringLiteral("maintenance"), QStringLiteral("存储与诊断")},
            {QStringLiteral("updates"), QStringLiteral("版本更新")}, {QStringLiteral("experimental"), QStringLiteral("实验性功能")}};
        static const QHash<QString, theme::Icon> categoryIcons{
            {QStringLiteral("shortcuts"), theme::Icon::Keyboard},
            {QStringLiteral("all"), theme::Icon::Menu}, {QStringLiteral("general"), theme::Icon::Settings},
            {QStringLiteral("processing"), theme::Icon::Sliders}, {QStringLiteral("editor"), theme::Icon::Node},
            {QStringLiteral("ai"), theme::Icon::Assistant}, {QStringLiteral("maintenance"), theme::Icon::Storage},
            {QStringLiteral("updates"), theme::Icon::Updates}, {QStringLiteral("experimental"), theme::Icon::Plugin}};
        for (int row = 0; row < section->count(); ++row) {
            const auto id = section->itemData(row).toString();
            const auto source = categoryLabels.value(id, section->itemText(row));
            auto* item = new QListWidgetItem(theme::icon(categoryIcons.value(id, theme::Icon::Settings)), localize(source), categories);
            item->setData(Qt::UserRole + 1, source);
            item->setToolTip(localize(source));
            item->setSizeHint(QSize(172, 40));
        }
        categories->setCurrentRow(section->currentIndex());
        // Keep the hidden section model synchronized with the visible sidebar.
        QObject::connect(categories, &QListWidget::currentRowChanged, section, [section](int row) {
            if (row >= 0 && section->currentIndex() != row) section->setCurrentIndex(row);
        });
        QObject::connect(section, &QComboBox::currentIndexChanged, categories, [categories, heading, section](int index) {
            if (index < 0) return;
            if (categories->currentRow() != index) categories->setCurrentRow(index);
            if (heading) heading->setText(section->currentText());
        });
        if (heading) heading->setText(section->currentText());
    }

    constexpr int kSidebarCollapsedWidth = 72;
    wrapper->setCollapsed = [=](bool collapsed, bool animate) {
        auto font = categories->font();
        font.setWeight(QFont::DemiBold);
        const QFontMetrics metrics(font);
        int expandedWidth = qMax(224, metrics.horizontalAdvance(localize(QStringLiteral("收起侧边栏"))) + 80);
        const int rowInset = 80 + categories->verticalScrollBar()->sizeHint().width();
        for (int row = 0; row < categories->count(); ++row)
            expandedWidth = qMax(expandedWidth, metrics.horizontalAdvance(localize(categories->item(row)->data(Qt::UserRole + 1).toString())) + rowInset);
        const int rowHeight = qMax(40, metrics.height() + 20);
        const int contentMinimum = page->widget()->minimumSizeHint().width() + page->verticalScrollBar()->sizeHint().width();
        collapsed = collapsed || wrapper->width() - expandedWidth < contentMinimum;
        collapseButton->setFixedHeight(rowHeight);
        const int targetWidth = collapsed ? kSidebarCollapsedWidth : expandedWidth;
        const QString presentation = QString::number(targetWidth) + '/' + QString::number(rowHeight) + '/' +
            categories->font().key() + '/' + section->itemText(0);
        if (sidebar->property("settingsSidebarPresentation").toString() == presentation) return;
        sidebar->setProperty("settingsSidebarPresentation", presentation);
        if (sidebar->property("settingsPanelTargetWidth").toInt() != targetWidth) {
            sidebar->setProperty("settingsPanelTargetWidth", targetWidth);
            sidebar->setPanelWidth(targetWidth, animate);
        }
        sidebar->setProperty("collapsed", collapsed);
        sidebarLayout->setContentsMargins(collapsed ? 10 : 14, 20, collapsed ? 10 : 14, 14);
        for (int row = 0; row < categories->count(); ++row) {
            auto* item = categories->item(row);
            const auto text = localize(item->data(Qt::UserRole + 1).toString());
            item->setText(collapsed ? QString() : text);
            item->setToolTip(text);
            item->setData(Qt::AccessibleTextRole, text);
            item->setSizeHint(QSize(collapsed ? 44 : expandedWidth - 52, rowHeight));
            item->setTextAlignment(collapsed ? Qt::AlignCenter : (Qt::AlignLeft | Qt::AlignVCenter));
        }
        collapseButton->setText(collapsed ? QString{} : localize(QStringLiteral("收起侧边栏")));
        collapseButton->setIcon(theme::icon(theme::Icon::PanelLeft));
        collapseButton->setProperty("collapsed", collapsed);
        collapseButton->style()->unpolish(collapseButton);
        collapseButton->style()->polish(collapseButton);
        collapseButton->setFixedHeight(rowHeight);
        collapseButton->setToolTip(localize(collapsed ? QStringLiteral("展开侧边栏") : QStringLiteral("收起侧边栏")));
        collapseButton->setAccessibleName(localize(collapsed ? QStringLiteral("展开侧边栏") : QStringLiteral("收起侧边栏")));
    };
    wrapper->setCollapsed(QSettings().value(QStringLiteral("ui/settingsSidebarCollapsed"), false).toBool(), false);
    wrapper->contentsChanged = [=] {
        // Content translation can change the minimum width after Show. Leave
        // an in-progress sidebar animation alone when the content still fits.
        if (sidebar->property("collapsed").toBool()) return;
        const int required = page->widget()->minimumSizeHint().width() + page->verticalScrollBar()->sizeHint().width();
        if (wrapper->width() - sidebar->contents()->minimumWidth() < required) wrapper->setCollapsed(true, false);
    };
    page->widget()->installEventFilter(wrapper);
    if (section) QObject::connect(section, &QComboBox::currentIndexChanged, wrapper, &SettingsWrapper::scheduleSidebarRefresh);
    QObject::connect(collapseButton, &QPushButton::clicked, sidebar, [sidebar, wrapper] {
        const bool next = !sidebar->property("collapsed").toBool();
        QSettings().setValue(QStringLiteral("ui/settingsSidebarCollapsed"), next);
        wrapper->setCollapsed(next, true);
    });

    layout->addWidget(sidebar);
    layout->addWidget(page, 1);
    return wrapper;
}

void locateSettingsSearchResult(QWidget* page, const QString& panelId) {
    if (auto* settings = dynamic_cast<SettingsPage*>(page)) settings->locateSearchResult(panelId);
}

QWidget* createLogPage(EditorWorkspace* editor, QWidget* parent, std::function<void()> openSettings) {
    return new LogPage(editor, parent, std::move(openSettings));
}

const QHash<QString, QString>& shellTranslations() {
    static const QHash<QString, QString> entries{
        {QStringLiteral("配置"), QStringLiteral("Presets")},
        {QStringLiteral("任务"), QStringLiteral("Task")},
        {QStringLiteral("打开项目"), QStringLiteral("Open project")},
        {QStringLiteral("导入媒体与管理队列"), QStringLiteral("Import files and manage the queue")},
        {QStringLiteral("管理节点图与模板"), QStringLiteral("Manage graphs and templates")},
        {QStringLiteral("音视频处理与节点编辑"), QStringLiteral("Media processing and node editing")},
        {QStringLiteral("最近文件"), QStringLiteral("Recent files")},
        {QStringLiteral("打开"), QStringLiteral("Open")},
        {QStringLiteral("打开或保存节点项目后，最近文件会显示在这里。"), QStringLiteral("Projects you open or save will appear here.")},
        {QStringLiteral("返回首页"), QStringLiteral("Back to home")},
        {QStringLiteral("显示侧边栏"), QStringLiteral("Show sidebar")},
        {QStringLiteral("搜索最近文件和设置"), QStringLiteral("Find files or settings")},
        {QStringLiteral("输入 / 查看命令，按 Tab 补全"), QStringLiteral("Type / for commands and press Tab to complete")},
        {QStringLiteral("搜索结果"), QStringLiteral("Search results")},
        {QStringLiteral("软件源(&S)"), QStringLiteral("Sources(&S)")},
        {QStringLiteral("关于(&A)"), QStringLiteral("About(&A)")},
        {QStringLiteral("版本信息"), QStringLiteral("Version information")},
        {QStringLiteral("致谢与引用"), QStringLiteral("Acknowledgments")},
        {QStringLiteral("FFmpeg++ 使用 FFmpeg 处理音视频，使用 Qt 构建桌面界面。第三方组件与授权详见安装包中的 THIRD_PARTY_NOTICES.md。"), QStringLiteral("FFmpeg++ uses FFmpeg for media processing and Qt for the desktop interface. See THIRD_PARTY_NOTICES.md in the installation package for third-party components and licenses.")},
        {QStringLiteral("导航(&N)"), QStringLiteral("&Navigate")},
        {QStringLiteral("展开侧边栏"), QStringLiteral("Expand sidebar")},
        {QStringLiteral("收起侧边栏"), QStringLiteral("Collapse sidebar")},
        {QStringLiteral("日志"), QStringLiteral("Logs")},
        {QStringLiteral("媒体任务"), QStringLiteral("Media tasks")},
        {QStringLiteral("加入队列"), QStringLiteral("Add to queue")},
        {QStringLiteral("加入任务队列"), QStringLiteral("Add to task queue")},
        {QStringLiteral("请先在快速模式中应用或放弃草稿，再加入队列。"), QStringLiteral("Apply or discard the quick draft before adding a task.")},
        {QStringLiteral("已加入 %1 个任务。"), QStringLiteral("Added %1 task(s) to the queue.")},
        {QStringLiteral("切换编辑模式"), QStringLiteral("Switch mode")},
        {QStringLiteral("主工具栏"), QStringLiteral("Main toolbar")},
        {QStringLiteral("AI 助手"), QStringLiteral("AI assistant")},
        {QStringLiteral("显示逻辑线与门"), QStringLiteral("Show logic connections and gates")},
        {QStringLiteral("新建媒体容器"), QStringLiteral("New media container")},
        {QStringLiteral("选择容器源文件（按编号顺序）"), QStringLiteral("Select container sources in order")},
        {QStringLiteral("对齐与布局"), QStringLiteral("Alignment and layout")},
        {QStringLiteral("左对齐"), QStringLiteral("Align left")},
        {QStringLiteral("水平居中"), QStringLiteral("Center horizontally")},
        {QStringLiteral("右对齐"), QStringLiteral("Align right")},
        {QStringLiteral("顶对齐"), QStringLiteral("Align top")},
        {QStringLiteral("垂直居中"), QStringLiteral("Center vertically")},
        {QStringLiteral("底对齐"), QStringLiteral("Align bottom")},
        {QStringLiteral("水平分布"), QStringLiteral("Distribute horizontally")},
        {QStringLiteral("垂直分布"), QStringLiteral("Distribute vertically")},
        {QStringLiteral("自动布局"), QStringLiteral("Arrange nodes")},
        {QStringLiteral("整图任务校验 — 执行计划"), QStringLiteral("Validate graph — Execution plan")},
        {QStringLiteral("文档保存只检查完整性。本次检查执行计划的节点、连线、逻辑块和部分参数；未知的上游时长、尺寸和运行环境需另行核对。未运行 FFmpeg，也未生成媒体产物。"), QStringLiteral("Saving checks document integrity. This check covers nodes, connections, logic blocks and some parameters. Verify unknown durations, dimensions and runtime settings separately. FFmpeg has not run and no output was created.")},
        {QStringLiteral("执行计划校验通过：%1 个节点（尚未执行）"), QStringLiteral("Plan validated with %1 nodes. Nothing has run.")},
        {QStringLiteral("执行计划校验未通过：%1 项错误"), QStringLiteral("Plan validation found %1 errors.")},
        {QStringLiteral("按回车或双击查看完整结果"), QStringLiteral("Press Enter or double-click for the full result")},
        {QStringLiteral("正在处理文件…"), QStringLiteral("Processing file…")},
        {QStringLiteral("未保存更改 *"), QStringLiteral("Unsaved changes *")},
        {QStringLiteral("未保存"), QStringLiteral("Unsaved")},
        {QStringLiteral("打开已保存的图文档，继续最近的工作，或导入 FPPX 配置。"), QStringLiteral("Open a saved graph, resume recent work or import FPPX.")},
        {QStringLiteral("配置操作结果"), QStringLiteral("Configuration result")},
        {QStringLiteral("从文件开始"), QStringLiteral("Open a file")},
        {QStringLiteral("JSON 保存可编辑的节点图；FPPX 使用现有导入流程。恢复草稿后仍需正式保存。"), QStringLiteral("Open editable JSON graphs or import FPPX. Save recovered drafts as documents to keep them.")},
        {QStringLiteral("打开配置"), QStringLiteral("Open configuration")},
        {QStringLiteral("导入 FPPX"), QStringLiteral("Import FPPX file")},
        {QStringLiteral("可复用的流程模板"), QStringLiteral("Reusable flow templates")},
        {QStringLiteral("把当前节点图另存为命名模板。模板不包含素材路径，可复制后重复使用；应用到任务会写回当前素材的独立方案。"), QStringLiteral("Save a named copy of the graph without media paths. Applying a template to a task saves it as the current item's plan.")},
        {QStringLiteral("新模板名称"), QStringLiteral("New template name")},
        {QStringLiteral("输入名称，例如：竖屏 H.264 导出"), QStringLiteral("Name, e.g. Portrait H.264")},
        {QStringLiteral("从当前图创建模板"), QStringLiteral("Save graph as template")},
        {QStringLiteral("还没有命名模板。填写名称并保存当前流程。"), QStringLiteral("No templates yet. Name the current graph and save it here.")},
        {QStringLiteral("复制选中模板"), QStringLiteral("Duplicate template")},
        {QStringLiteral("重命名"), QStringLiteral("Rename")},
        {QStringLiteral("重命名模板"), QStringLiteral("Rename template")},
        {QStringLiteral("模板已更改或移除，请关闭窗口并重新选择。"), QStringLiteral("The template changed or was removed. Close this dialog and select it again.")},
        {QStringLiteral("模板已重命名为“%1”。"), QStringLiteral("Renamed template to “%1”.")},
        {QStringLiteral("应用到当前图"), QStringLiteral("Apply to graph")},
        {QStringLiteral("删除模板"), QStringLiteral("Delete template")},
        {QStringLiteral("返回任务"), QStringLiteral("Back to tasks")},
        {QStringLiteral("最近的图文档"), QStringLiteral("Recent graphs")},
        {QStringLiteral("仅记录在本机成功打开或保存的 JSON 文件，最多保留 12 项。"), QStringLiteral("The last 12 JSON files opened or saved on this device appear here.")},
        {QStringLiteral("模板数据无法读取"), QStringLiteral("Unreadable template")},
        {QStringLiteral("%1 个节点 · %2 条连线"), QStringLiteral("%1 nodes · %2 connections")},
        {QStringLiteral("未命名模板"), QStringLiteral("Untitled template")},
        {QStringLiteral("模板名称不能为空。请输入名称后再保存。"), QStringLiteral("Enter a template name before saving.")},
        {QStringLiteral("模板库已达到 %1 项上限，请删除不再使用的模板。"), QStringLiteral("The library has reached its limit of %1 templates. Delete an unused template first.")},
        {QStringLiteral("当前图无法保存为模板：%1"), QStringLiteral("Cannot save this graph as a template: %1")},
        {QStringLiteral("模板未能写入设置目录。请检查本机配置目录权限，再重试。"), QStringLiteral("Cannot save the template. Check settings folder permissions and try again.")},
        {QStringLiteral("模板无法保存：%1"), QStringLiteral("Cannot save template: %1")},
        {QStringLiteral("模板删除未能保存。请检查本机配置目录权限，再重试。"), QStringLiteral("Cannot delete the template. Check settings folder permissions and try again.")},
        {QStringLiteral("应用模板前，请先保存或放弃当前图的未保存更改。"), QStringLiteral("Save or discard your unsaved media edits before applying a template.")},
        {QStringLiteral("编辑器忙碌或不可用，模板尚未应用。"), QStringLiteral("The editor is busy or unavailable. The template was not applied.")},
        {QStringLiteral("此模板的输入节点与当前素材不匹配，原方案已保留。"), QStringLiteral("Template inputs do not match the current media. The previous graph is unchanged.")},
        {QStringLiteral("模板无法应用：%1"), QStringLiteral("Cannot apply template: %1")},
        {QStringLiteral("图已变化，模板未应用。请再次选择模板。"), QStringLiteral("The graph changed. Select the template again to apply it.")},
        {QStringLiteral("已保存模板“%1”。模板不包含素材路径。"), QStringLiteral("Saved template “%1” without media paths.")},
        {QStringLiteral("%1 副本"), QStringLiteral("%1 copy")},
        {QStringLiteral("已创建模板副本“%1”。"), QStringLiteral("Created template copy “%1”.")},
        {QStringLiteral("删除命名模板"), QStringLiteral("Delete named template")},
        {QStringLiteral("删除模板“%1”？不会改动当前图或素材方案。此操作不可撤销。"), QStringLiteral("Delete “%1”? The current graph and media plans will stay unchanged. This cannot be undone.")},
        {QStringLiteral("已删除模板“%1”。"), QStringLiteral("Deleted template “%1”.")},
        {QStringLiteral("模板已应用到当前素材，但未能保存：%1。请返回编辑器保存或撤销。"), QStringLiteral("Template applied, but the media plan could not be saved: %1. Return to the editor to save or undo.")},
        {QStringLiteral("已将模板“%1”应用并保存到当前素材。"), QStringLiteral("Applied “%1” and saved the current media plan.")},
        {QStringLiteral("已将模板“%1”应用到当前图，可继续编辑或保存。"), QStringLiteral("Applied “%1” to the graph. Continue editing or save it.")},
        {QStringLiteral("无法打开图文档：文件已移动或删除，请使用“打开配置”重新选择。\n%1"), QStringLiteral("The file was moved or deleted. Use Open configuration to locate it.\n%1")},
        {QStringLiteral("无法读取图文档，请检查文件权限。\n%1\n%2"), QStringLiteral("Cannot read the graph. Check file permissions.\n%1\n%2")},
        {QStringLiteral("无法打开图文档。\n%1\n%2"), QStringLiteral("Cannot open the graph.\n%1\n%2")},
        {QStringLiteral("%1 / %2 个最近文档"), QStringLiteral("%1 / %2 recent files")},
        {QStringLiteral("还没有最近的图文档"), QStringLiteral("No recent graphs")},
        {QStringLiteral("打开一个 JSON 配置，或在编辑器中保存图文档后，它会显示在这里。"), QStringLiteral("Open a JSON file or save a graph in the editor to see it here.")},
        {QStringLiteral("打开 %1"), QStringLiteral("Open %1")},
        {QStringLiteral("JSON · %1 · 修改于 %2"), QStringLiteral("JSON · %1 · Modified %2")},
        {QStringLiteral("应用日志"), QStringLiteral("Application logs")},
        {QStringLiteral("查看本次运行的操作消息和已启用的诊断记录。文本中的路径与错误原文保持不变。"), QStringLiteral("Review this session's messages and diagnostics. Paths and errors are shown as recorded.")},
        {QStringLiteral("筛选日志"), QStringLiteral("Filter logs")},
        {QStringLiteral("按关键字筛选日志…"), QStringLiteral("Filter logs by keyword…")},
        {QStringLiteral("诊断与存储设置"), QStringLiteral("Diagnostics and storage")},
        {QStringLiteral("清空当前记录…"), QStringLiteral("Clear session logs…")},
        {QStringLiteral("日志显示状态"), QStringLiteral("Log display status")},
        {QStringLiteral("目前没有日志。后续的项目、文件与处理消息会显示在此处。"), QStringLiteral("No logs yet. Project, file and processing messages will appear here.")},
        {QStringLiteral("本次运行日志"), QStringLiteral("Session logs")},
        {QStringLiteral("日志写入未成功：%1；内存中的记录仍可查看。"), QStringLiteral("Could not write logs: %1. In-memory entries are still available.")},
        {QStringLiteral("日志服务当前不可用。请从设置查看维护信息。"), QStringLiteral("Log service unavailable. Check maintenance information in Settings.")},
        {QStringLiteral("没有符合此关键字的日志。清空搜索可显示全部记录。"), QStringLiteral("No matching logs. Clear the filter to see all entries.")},
        {QStringLiteral("显示 %1 条 / 保留 %2 条（最多 %3 条）"), QStringLiteral("Showing %1 of %2 retained entries (limit %3)")},
        {QStringLiteral("日志文件：%1"), QStringLiteral("Log file: %1")},
        {QStringLiteral("磁盘日志保存已关闭；当前记录仅保留在本次运行中。"), QStringLiteral("File logging is off. Entries are kept for this session only.")},
        {QStringLiteral("清空当前日志"), QStringLiteral("Clear current logs")},
        {QStringLiteral("清空本次运行保留的日志记录？已保存的日志文件不会删除。"), QStringLiteral("Clear all entries from this session? Saved log files will remain on disk.")},
        {QStringLiteral("插件主题…"), QStringLiteral("Plugin themes…")},
        {QStringLiteral("恢复默认配色"), QStringLiteral("Reset colors")},
        {QStringLiteral("无法保存配色，请检查配置目录权限。"), QStringLiteral("Cannot save the palette. Check settings folder permissions.")},
        {QStringLiteral("主界面"), QStringLiteral("Home")},
        {QStringLiteral("保存为模板"), QStringLiteral("Save as template")},
        {QStringLiteral("保存更改"), QStringLiteral("Save changes")},
        {QStringLiteral("切换设置侧边栏"), QStringLiteral("Toggle settings sidebar")},
        {QStringLiteral("创建副本"), QStringLiteral("Duplicate")},
        {QStringLiteral("刷新插件"), QStringLiteral("Refresh plugins")},
        {QStringLiteral("反选素材"), QStringLiteral("Invert media selection")},
        {QStringLiteral("取消选择"), QStringLiteral("Deselect")},
        {QStringLiteral("导入…"), QStringLiteral("Import…")},
        {QStringLiteral("导出…"), QStringLiteral("Export…")},
        {QStringLiteral("工作台各页共用导航键。独立的编辑器和设置窗口可复用这些按键。"), QStringLiteral("Navigation keys work across the workspace. The editor and settings windows can use the same keys independently.")},
        {QStringLiteral("工作台导航"), QStringLiteral("Workspace navigation")},
        {QStringLiteral("开始所选"), QStringLiteral("Start selected")},
        {QStringLiteral("快捷键作用页面"), QStringLiteral("Shortcut scope")},
        {QStringLiteral("按页面设置快捷键"), QStringLiteral("Page shortcuts")},
        {QStringLiteral("搜索任务"), QStringLiteral("Search tasks")},
        {QStringLiteral("搜索插件"), QStringLiteral("Search plugins")},
        {QStringLiteral("搜索操作或按键"), QStringLiteral("Find an action or key")},
        {QStringLiteral("搜索日志"), QStringLiteral("Search logs")},
        {QStringLiteral("撤销应用"), QStringLiteral("Undo application")},
        {QStringLiteral("新建任务"), QStringLiteral("New task")},
        {QStringLiteral("新建项目"), QStringLiteral("New project")},
        {QStringLiteral("暂停或继续队列"), QStringLiteral("Pause or resume queue")},
        {QStringLiteral("本地插件"), QStringLiteral("Local plugins")},
        {QStringLiteral("没有匹配的操作"), QStringLiteral("No matching actions")},
        {QStringLiteral("添加媒体"), QStringLiteral("Add media")},
        {QStringLiteral("清空队列"), QStringLiteral("Clear queue")},
        {QStringLiteral("点击键位后按下组合键，清空可停用。不同页面可使用相同的键位。"), QStringLiteral("Click a field and press a shortcut. Clear it to disable it. Different pages can reuse a shortcut.")},
        {QStringLiteral("移除所选素材"), QStringLiteral("Remove selected media")},
        {QStringLiteral("重置本页"), QStringLiteral("Reset page")},
        {QStringLiteral("%1 最多保留五个备选键。"), QStringLiteral("%1 can have up to five alternative shortcuts.")},
        {QStringLiteral("%1 的按键 %2 无效或已由菜单和系统保留。"), QStringLiteral("The key %2 for %1 is invalid or reserved for menus and system actions.")},
        {QStringLiteral("%1 同时分配给了「%2」和「%3」。"), QStringLiteral("%1 is assigned to both “%2” and “%3”.")},
        {QStringLiteral("恢复默认快捷键"), QStringLiteral("Restore default shortcuts")},
        {QStringLiteral("快捷键已保存并立即生效。"), QStringLiteral("Shortcuts saved and applied.")},
        {QStringLiteral("默认值已填入，保存后生效。"), QStringLiteral("Defaults restored. Save to apply them.")},
        {QStringLiteral("转到任务"), QStringLiteral("Go to tasks")},
        {QStringLiteral("转到队列"), QStringLiteral("Go to queue")},
        {QStringLiteral("转到配置库"), QStringLiteral("Go to configurations")},
        {QStringLiteral("转到设置"), QStringLiteral("Go to settings")},
        {QStringLiteral("转到编辑器"), QStringLiteral("Go to editor")},
        {QStringLiteral("转到日志"), QStringLiteral("Go to logs")},
        {QStringLiteral("全选素材"), QStringLiteral("Select all media")},
        {QStringLiteral("搜索素材"), QStringLiteral("Search media")},
        {QStringLiteral("移除所有素材"), QStringLiteral("Remove all media")},
        {QStringLiteral("将已解析素材加入队列"), QStringLiteral("Queue all probed items")},
        {QStringLiteral("开始所有待处理任务"), QStringLiteral("Start all pending tasks")},
        {QStringLiteral("停止所有任务"), QStringLiteral("Stop all tasks")},
        {QStringLiteral("无法写入快捷键设置，请检查配置目录权限。"), QStringLiteral("Cannot save shortcuts. Check settings folder permissions.")},
    };
    return entries;
}

QStringList recentGraphPaths() { return recentDocuments(); }
void recordRecentDocument(const QString& path) {
    const auto canonical = canonicalJsonPath(path);
    if (canonical.isEmpty()) return;
    auto paths = recentDocuments();
    paths.removeAll(canonical);
    paths.prepend(canonical);
    while (paths.size() > kRecentLimit) paths.removeLast();
    QSettings settings;
    settings.setValue(QLatin1String(kRecentDocumentsKey), paths);
    settings.sync();
    if (settings.status() != QSettings::NoError) qWarning("Could not persist recently opened graph documents");
    if (qApp) {
        // A revision also refreshes modification metadata when the same first file is saved again.
        const auto revision = qApp->property(kRecentDocumentsEvent).toULongLong() + 1;
        qApp->setProperty(kRecentDocumentsEvent, QVariant::fromValue(revision));
    }
}

} // namespace ffmpegpp::app
