#include "wrapping_checkbox.h"
#include "quick_mode.h"
#include "combo_row.h"
#include "flow_layout.h"
#include "editor_workspace.h"
#include "general_settings.h"
#include "node_form_schema.h"
#include "property_panel.h"
#include "runtime_settings.h"
#include "project_media.h"
#include "task_queue.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDynamicPropertyChangeEvent>
#include <QFileDialog>
#include <QFormLayout>
#include <QFrame>
#include <QGridLayout>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QPointer>
#include <QPushButton>
#include <QResizeEvent>
#include <QScrollArea>
#include <QSettings>
#include <QShowEvent>
#include <QSignalBlocker>
#include <QSplitter>
#include <QVBoxLayout>
#include <algorithm>
#include <cmath>
#include <limits>

namespace ffmpegpp::app {
namespace {
using J = model::Json;
using T = model::PipelineStepType;
using M = model::MediaType;
QString text(const std::string& value) { return QString::fromStdString(value); }
QString ui(const char* zh, const char*) { return localize(QString::fromUtf8(zh)); }
QLabel* wrapped(const QString& value, QWidget* parent, const char* name) {
    auto* widget = new QLabel(value, parent);
    widget->setObjectName(QLatin1String(name));
    widget->setTextFormat(Qt::PlainText);
    widget->setMinimumWidth(0);
    widget->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    widget->setWordWrap(true);
    return widget;
}
QString label(const model::PipelineNode& node) {
    const auto custom = node.params.find("node_name");
    if (custom != node.params.end() && custom->is_string() && !custom->get_ref<const std::string&>().empty()) return text(custom->get<std::string>());
    const auto* descriptor = model::NodeCatalog::find(node.type);
    return descriptor ? localize(text(descriptor->label)) : text(model::pipelineTypeName(node.type));
}
std::optional<M> finalMedia(const QuickSequence& sequence) {
    M media = sequence.mediaType;
    for (const auto& step : sequence.steps) if (step.enabled) {
        if (!step.node.inputTypes().contains(media) || !step.node.outputType()) return std::nullopt;
        media = *step.node.outputType();
    }
    return media;
}
widgets::SourceMediaMetadata metadata(const model::PipelineNode& source) {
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
class ButtonGrid final : public QWidget {
public:
    explicit ButtonGrid(QWidget* parent) : QWidget(parent), flow_(new theme::FlowLayout) {
        setLayout(flow_);
        auto policy = QSizePolicy(QSizePolicy::Preferred, QSizePolicy::Fixed);
        policy.setHeightForWidth(true);
        setSizePolicy(policy);
    }
    QPushButton* add(const QString& title, const char* name) {
        auto* button = new QPushButton(title, this); button->setObjectName(QLatin1String(name)); button->setAccessibleName(title);
        flow_->addWidget(button);
        return button;
    }
private:
    theme::FlowLayout* flow_;
};
class EditingModePanel final : public QFrame {
public:
    explicit EditingModePanel(QWidget* parent) : QFrame(parent) {
        setObjectName(QStringLiteral("settings_editing_mode_panel")); setProperty("role", QStringLiteral("surface"));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(20, 20, 20, 20);
        layout->setSpacing(12);
        layout->addWidget(wrapped(ui("编辑模式", "Editing mode"), this, "panel_heading"));
        layout->addWidget(wrapped(ui("节点模式编辑完整图，快速模式按顺序编辑单文件处理步骤。切换保留图和未应用草稿。", "Edit complete graphs in Node mode, or ordered single-file steps in Quick mode. Switching retains the graph and pending draft."), this, "setting_description"));
        mode_ = new QComboBox(this); mode_->setObjectName(QStringLiteral("settings_edit_mode")); mode_->setProperty(general_settings::translationItemsProperty, true);
        mode_->setAccessibleName(ui("编辑模式", "Editing mode"));
        mode_->setProperty("ffmpegpp.i18nItems", true);
        mode_->addItem(ui("节点编辑器", "Node editor"), 0); mode_->addItem(ui("快速配置", "Quick configuration"), 1);
        layout->addLayout(theme::comboRow(mode_, ui("默认编辑方式", "Default editing mode")));
        status_ = wrapped({}, this, "settings_edit_mode_status"); status_->hide(); layout->addWidget(status_);
        connect(mode_, &QComboBox::currentIndexChanged, this, [this] {
            QString error; const bool saved = setQuickModeEnabled(mode_->currentData().toInt() == 1, &error);
            status_->setText(saved ? ui("编辑模式已保存并立即生效", "Editing mode saved and applied") : error);
            status_->show();
            sync();
        });
        if (qApp) qApp->installEventFilter(this); sync();
    }
protected:
    bool eventFilter(QObject* object, QEvent* event) override {
        if (object == qApp && event->type() == QEvent::DynamicPropertyChange &&
            static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == editingModeRevisionProperty) sync();
        return QFrame::eventFilter(object, event);
    }
    void showEvent(QShowEvent* event) override { QFrame::showEvent(event); sync(); }
private:
    void sync() { const QSignalBlocker blocker(mode_); mode_->setCurrentIndex(quickModeEnabled() ? 1 : 0); }
    QComboBox* mode_ = nullptr; QLabel* status_ = nullptr;
};

class QuickModePage final : public QScrollArea {
public:
    QuickModePage(EditorWorkspace* workspace, QWidget* parent, std::function<void()> openNodeEditor, TaskQueue* queue)
        : QScrollArea(parent), workspace_(workspace), openNodeEditor_(std::move(openNodeEditor)), queue_(queue) {
        setObjectName(QStringLiteral("quick_mode_page")); setAccessibleName(ui("快速配置", "Quick configuration"));
        setWidgetResizable(true); setFrameShape(QFrame::NoFrame); setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff); setMinimumWidth(240);
        auto* body = new QWidget(this); body->setMinimumWidth(0); setWidget(body);
        auto* layout = new QVBoxLayout(body); layout->setContentsMargins(16, 16, 16, 16); layout->setSpacing(10);
        layout->addWidget(wrapped(ui("快速配置", "Quick configuration"), body, "panel_heading"));
        layout->addWidget(wrapped(ui("第 1 步选择处理步骤；第 2 步逐项配置参数。保存媒体方案与入队分开操作。", "Step 1 selects processing steps; step 2 configures each step. Saving media plans and queueing are separate actions."), body, "quick_mode_description"));
        auto* stages = new QHBoxLayout;
        stageOne_ = wrapped(ui("第 1 步 · 选择步骤", "Step 1 · Select steps"), body, "quick_mode_stage_1");
        stageTwo_ = wrapped(ui("第 2 步 · 配置参数", "Step 2 · Configure parameters"), body, "quick_mode_stage_2");
        stages->addWidget(stageOne_, 1); stages->addWidget(stageTwo_, 1); layout->addLayout(stages);
        source_ = wrapped({}, body, "quick_mode_source"); source_->setAccessibleName(ui("当前源文件", "Current source file"));
        source_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard); layout->addWidget(source_);
        auto* heading = new QFormLayout; heading->setRowWrapPolicy(QFormLayout::WrapLongRows); heading->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        name_ = new QLineEdit(body); name_->setObjectName(QStringLiteral("quick_mode_name")); name_->setAccessibleName(ui("配置名称", "Configuration name"));
        media_ = new QComboBox(body); media_->setObjectName(QStringLiteral("quick_mode_media_type")); media_->setProperty(general_settings::translationItemsProperty, true); media_->setAccessibleName(ui("输入媒体类型", "Input media type"));
        media_->addItem(ui("视频", "Video"), static_cast<int>(M::video)); media_->addItem(ui("图片", "Image"), static_cast<int>(M::image)); media_->addItem(ui("音频", "Audio"), static_cast<int>(M::audio));
        heading->addRow(ui("配置名称", "Configuration name"), name_); layout->addLayout(heading);
        layout->addLayout(theme::comboRow(media_, ui("输入媒体", "Input media")));
        split_ = new QSplitter(Qt::Horizontal, body); split_->setObjectName(QStringLiteral("quick_mode_splitter")); split_->setChildrenCollapsible(false); split_->setMinimumHeight(430);
        auto* sequencePane = new QWidget(split_); sequencePane->setMinimumWidth(0);
        auto* sequenceLayout = new QVBoxLayout(sequencePane); sequenceLayout->setContentsMargins(0, 0, 0, 0);
        availableRow_ = new QWidget(sequencePane);
        availableRow_->setObjectName("quick_mode_available_row");
        // The sequence pane can be narrower than a normal settings field.
        // Leave its full width to the current node name and the popup.
        auto* choices = new QVBoxLayout(availableRow_);
        choices->setContentsMargins(0, 0, 0, 0);
        choices->setSpacing(4);
        auto* availableLabel = wrapped(ui("可添加的处理步骤", "Available processing steps"), availableRow_, "quick_mode_available_label");
        available_ = new QComboBox(availableRow_);
        available_->setObjectName(QStringLiteral("quick_mode_available_steps"));
        available_->setAccessibleName(availableLabel->text());
        available_->setProperty("ffmpegpp.comboRow", true);
        available_->setSizeAdjustPolicy(QComboBox::AdjustToContents);
        available_->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
        available_->setMinimumWidth(80);
        availableLabel->setBuddy(available_);
        choices->addWidget(availableLabel);
        choices->addWidget(available_);
        sequenceLayout->addWidget(availableRow_);
        add_ = new QPushButton(ui("添加处理步骤", "Add processing step"), sequencePane); add_->setObjectName(QStringLiteral("quick_mode_add")); sequenceLayout->addWidget(add_);
        list_ = new QListWidget(sequencePane); list_->setObjectName(QStringLiteral("quick_mode_steps")); list_->setProperty(general_settings::translationDataProperty, true);
        list_->setAccessibleName(ui("有序步骤；空格启用禁用，Alt 上下排序，Delete 删除", "Ordered steps; Space toggles, Alt arrows reorder, Delete removes"));
        list_->setSelectionMode(QAbstractItemView::SingleSelection); list_->setWordWrap(true); list_->setMinimumWidth(0); list_->setMinimumHeight(130); list_->installEventFilter(this);
        list_->setResizeMode(QListView::Adjust);
        list_->setTextElideMode(Qt::ElideNone);
        list_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        sequenceLayout->addWidget(list_, 1);
        auto* stepButtons = new ButtonGrid(sequencePane); up_ = stepButtons->add(ui("上移", "Move up"), "quick_mode_up"); down_ = stepButtons->add(ui("下移", "Move down"), "quick_mode_down"); remove_ = stepButtons->add(ui("删除", "Delete"), "quick_mode_remove"); sequenceLayout->addWidget(stepButtons);
        enabled_ = new theme::WrappingCheckBox(ui("启用选中步骤", "Enable selected step"), sequencePane); enabled_->setObjectName(QStringLiteral("quick_mode_enabled")); sequenceLayout->addWidget(enabled_);
        auto* parameterPane = new QWidget(split_); parameterPane->setMinimumWidth(0);
        auto* parameterLayout = new QVBoxLayout(parameterPane); parameterLayout->setContentsMargins(0, 0, 0, 0);
        properties_ = new widgets::PropertyPanel(parameterPane);
        properties_->setObjectName(QStringLiteral("quick_mode_parameters"));
        properties_->setProperty("ffmpegpp.draftEditor", true);
        properties_->setMinimumWidth(0); properties_->setMinimumHeight(330);
        properties_->setGraph(&parameterGraph_); parameterLayout->addWidget(properties_, 1);
        raw_ = new QPushButton(ui("编辑全部参数 JSON…", "Edit complete parameters JSON…"), parameterPane); raw_->setObjectName(QStringLiteral("quick_mode_all_parameters")); parameterLayout->addWidget(raw_);
        split_->addWidget(sequencePane); split_->addWidget(parameterPane); split_->setStretchFactor(0, 2); split_->setStretchFactor(1, 3); layout->addWidget(split_, 1);
        auto* io = new ButtonGrid(body); save_ = io->add(ui("保存为模板", "Save as template"), "quick_mode_save"); reload_ = io->add(ui("重载配置", "Reload configuration"), "quick_mode_reload"); import_ = io->add(ui("导入…", "Import…"), "quick_mode_import"); export_ = io->add(ui("导出…", "Export…"), "quick_mode_export"); layout->addWidget(io);
        auto* actions = new ButtonGrid(body);
        nextStage_ = actions->add(ui("下一步：配置参数", "Next: Configure parameters"), "quick_mode_next");
        previousStage_ = actions->add(ui("返回：选择步骤", "Back: Select steps"), "quick_mode_back");
        readGraph_ = actions->add(ui("从当前图读取", "Read current graph"), "quick_mode_read_graph");
        openNodes_ = actions->add(ui("打开节点编辑器", "Open node editor"), "quick_mode_open_nodes");
        undo_ = actions->add(ui("撤销应用", "Undo application"), "quick_mode_undo");
        redo_ = actions->add(ui("重做", "Redo"), "quick_mode_redo");
        apply_ = actions->add(ui("应用到当前图", "Apply to current graph"), "quick_mode_apply"); apply_->setProperty("role", QStringLiteral("primary"));
        saveMedia_ = actions->add(ui("保存媒体方案", "Save media plan"), "quick_mode_save_media");
        enqueue_ = actions->add(ui("保存媒体方案并入队", "Save media plan and queue"), "quick_mode_apply_enqueue");
        layout->addWidget(actions);
        status_ = wrapped({}, body, "quick_mode_status"); status_->setAccessibleName(ui("快速配置状态", "Quick configuration status")); status_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard); layout->addWidget(status_);
        wire(); loadCurrent();
    }
    ~QuickModePage() override { if (dirty_ && workspace_) workspace_->setProperty(pendingQuickDraftProperty, {}); }
protected:
    void changeEvent(QEvent* event) override {
        QScrollArea::changeEvent(event);
        if (event->type() == QEvent::LanguageChange && list_ && properties_) {
            const auto selection = selectedId();
            refreshList(selection);
        }
    }
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == list_ && event->type() == QEvent::KeyPress) {
            auto* key = static_cast<QKeyEvent*>(event);
            if (key->key() == Qt::Key_Delete && key->modifiers() == Qt::NoModifier) { removeStep(); return true; }
            if (key->modifiers() == Qt::AltModifier && (key->key() == Qt::Key_Up || key->key() == Qt::Key_Down)) { moveStep(key->key() == Qt::Key_Up ? -1 : 1); return true; }
            if (key->key() == Qt::Key_Space && key->modifiers() == Qt::NoModifier) { if (auto* step = selectedStep(selectedId())) { step->enabled = !step->enabled; markDirty(); refreshList(selectedId()); } return true; }
        }
        return QScrollArea::eventFilter(watched, event);
    }
    void showEvent(QShowEvent* event) override { QScrollArea::showEvent(event); workspaceChanged(); }
    void resizeEvent(QResizeEvent* event) override {
        QScrollArea::resizeEvent(event);
        if (split_) { const bool compact = viewport()->width() < fontMetrics().averageCharWidth() * 115; split_->setOrientation(compact ? Qt::Vertical : Qt::Horizontal); split_->setMinimumHeight(compact ? 740 : 430); }
    }
private:
    void wire();
    QString selectedId() const { return list_->currentItem() ? list_->currentItem()->data(Qt::UserRole).toString() : QString{}; }
    QuickStep* selectedStep(const QString& id) {
        if (!draft_) return nullptr;
        const auto step = std::ranges::find_if(draft_->steps, [&](const auto& item) { return text(item.node.id) == id; }); return step == draft_->steps.end() ? nullptr : &*step;
    }
    model::PipelineNode* selectedNode() {
        if (!draft_) return nullptr; const auto id = selectedId();
        if (id == text(draft_->source.id)) return &draft_->source; if (id == text(draft_->output.id)) return &draft_->output;
        auto* step = selectedStep(id); return step ? &step->node : nullptr;
    }
    bool mayReplaceDraft() {
        if (!dirty_ && !editingParameters_) return true;
        QMessageBox dialog(QMessageBox::Question, ui("替换快速配置草稿？", "Replace quick configuration draft?"), ui("当前有尚未应用的更改。继续将替换草稿；可先保存配置。", "The draft has pending changes. Continuing replaces the draft; save the configuration first to keep it."), QMessageBox::Discard | QMessageBox::Cancel, this);
        dialog.setObjectName(QStringLiteral("quick_mode_discard_confirmation")); dialog.setDefaultButton(QMessageBox::Cancel); dialog.setEscapeButton(QMessageBox::Cancel); return dialog.exec() == QMessageBox::Discard;
    }
    void setDraftDirty(bool dirty) {
        dirty_ = dirty;
        setProperty("quickModeDraftDirty", dirty);
        if (workspace_) {
            const auto id = QString::fromStdString(baseGraph_.documentId.value_or(""));
            workspace_->setProperty(pendingQuickDraftProperty, dirty ? QVariant(id) : QVariant{});
        }
    }
    void markDirty() { message_.clear(); setDraftDirty(true); }
    void installDraft(QuickSequence sequence, bool dirty) {
        draft_ = std::move(sequence); stale_ = false; stage_ = 1; message_.clear();
        if (workspace_) baseGraph_ = workspace_->commands()->graph();
        setDraftDirty(dirty);
        const QSignalBlocker nameBlock(name_), mediaBlock(media_); name_->setText(draft_->name); media_->setCurrentIndex(media_->findData(static_cast<int>(draft_->mediaType)));
        refreshList({}); bindParameters();
    }
    void loadCurrent() {
        if (!workspace_) { draft_.reset(); message_ = ui("尚未绑定节点编辑器", "No node workspace is bound"); refreshList({}); bindParameters(); return; }
        baseGraph_ = workspace_->commands()->graph(); const auto loaded = quickSequenceFromGraph(baseGraph_);
        if (!loaded) { draft_.reset(); setDraftDirty(false); stale_ = false; message_ = loaded.errors.join('\n'); refreshList({}); bindParameters(); return; }
        installDraft(*loaded.sequence, false);
    }
    void workspaceChanged() {
        if (!workspace_ || applying_) { updateButtons(); return; }
        if (workspace_->commands()->graph().toJson() != baseGraph_.toJson()) {
            if (dirty_ || editingParameters_) { stale_ = true; message_ = ui("当前图或源文件已变化。快速草稿已保留；请保存草稿后从当前图读取。", "The graph or source changed. Your draft is retained; save it before reading the current graph."); }
            else { loadCurrent(); return; }
        }
        updateButtons();
    }
    void refreshList(QString selection) {
        const QSignalBlocker blocker(list_); rebuilding_ = true; list_->clear();
        if (draft_) {
            auto append = [&](const model::PipelineNode& node, const QString& title, std::optional<bool> enabled) {
                auto* item = new QListWidgetItem(title, list_); item->setData(Qt::UserRole, text(node.id)); item->setToolTip(text(node.params.dump(2)));
                if (enabled) { item->setFlags(item->flags() | Qt::ItemIsUserCheckable); item->setCheckState(*enabled ? Qt::Checked : Qt::Unchecked); } if (text(node.id) == selection) list_->setCurrentItem(item);
            };
            append(draft_->source, ui("源文件与输入参数", "Source and input parameters"), std::nullopt);
            for (std::size_t index = 0; index < draft_->steps.size(); ++index) { const auto& step = draft_->steps[index]; append(step.node, QStringLiteral("%1. %2%3").arg(index + 1).arg(label(step.node), step.enabled ? QString{} : ui("（已禁用）", " (disabled)")), step.enabled); }
            append(draft_->output, ui("输出设置", "Output settings"), std::nullopt); if (!list_->currentItem()) list_->setCurrentRow(1);
        }
        rebuilding_ = false;
        refreshAvailableSteps();
        updateButtons();
    }
    void refreshAvailableSteps() {
        const auto types = draft_ ? availableQuickNodeTypes(*draft_) : std::vector<T>{};
        const auto previous = available_->currentData();
        const QSignalBlocker blocker(available_);
        // Keep the model and current item intact on selection changes and on
        // parameter edits that leave the compatible media types unchanged.
        int row = 0;
        for (const auto type : types) {
            model::PipelineNode node;
            node.type = type;
            const auto title = label(node);
            if (row == available_->count()) available_->addItem(title, static_cast<int>(type));
            else {
                if (available_->itemData(row).toInt() != static_cast<int>(type)) available_->setItemData(row, static_cast<int>(type));
                if (available_->itemText(row) != title) available_->setItemText(row, title);
            }
            ++row;
        }
        while (available_->count() > row) available_->removeItem(available_->count() - 1);
        if (!types.empty()) available_->setCurrentIndex(qMax(0, available_->findData(previous)));
    }
    void bindParameters() {
        // The form edits one step. Keep its working copy separate from the
        // draft, without cloning every other step on each selection change.
        parameterGraph_.nodes.clear();
        properties_->setSourcePath(workspace_ ? workspace_->sourcePath() : QString{});
        const auto* node = selectedNode();
        widgets::SourceMediaMetadata source;
        if (node && draft_) {
            const auto first = std::ranges::find_if(draft_->steps, [](const auto& step) { return step.enabled; });
            if (first != draft_->steps.end() && first->node.id == node->id) source = metadata(draft_->source);
        }
        properties_->setSourceMediaMetadata(source);
        properties_->setDefaultOutputDirectory(loadRuntimeSettings().defaultOutputDir);
        if (node) parameterGraph_.nodes.push_back(*node);
        properties_->setSelectedNodeIds(node ? QStringList{text(node->id)} : QStringList{});
    }
    void moveStep(int delta) {
        if (!draft_) return; const auto id = selectedId(); const auto current = std::ranges::find_if(draft_->steps, [&](const auto& step) { return text(step.node.id) == id; }); if (current == draft_->steps.end()) return;
        const auto target = std::distance(draft_->steps.begin(), current) + delta; if (target < 0 || target >= static_cast<std::ptrdiff_t>(draft_->steps.size())) return;
        std::iter_swap(current, draft_->steps.begin() + target); markDirty(); refreshList(id); bindParameters(); list_->setFocus();
    }
    void removeStep() {
        if (!draft_) return; const auto id = selectedId(); const auto oldSize = draft_->steps.size(); std::erase_if(draft_->steps, [&](const auto& step) { return text(step.node.id) == id; }); if (draft_->steps.size() == oldSize) return;
        markDirty(); refreshList({}); bindParameters(); list_->setFocus();
    }
    void editAllParameters();
    bool applyDraft() {
        if (!draft_ || draft_->steps.empty() || !workspace_ || stale_ || stage_ != 2) return false;
        applying_ = true; QString error; const bool ok = applyQuickSequence(workspace_, *draft_, &error, &baseGraph_); applying_ = false;
        if (!ok) { message_ = error; updateButtons(); return false; }
        loadCurrent();
        message_ = ui("已应用到当前图，可撤销。保存媒体方案与入队为独立操作。", "Applied to the current graph; Undo is available. Saving the media plan and queueing are separate actions.");
        updateButtons(); return true;
    }
    void saveMedia(bool enqueue) {
        if ((enqueue && !queue_) || !workspace_ || workspace_->mediaId().isEmpty() || !applyDraft()) return;
        QString error;
        if (!saveProjectMediaGraph(workspace_, &error)) {
            message_ = ui("当前图已应用，但媒体方案保存失败，任务未加入队列：%1", "The graph was applied, but its media plan could not be saved; the task was not queued: %1").arg(error);
            updateButtons(); return;
        }
        if (!enqueue || !queue_) {
            message_ = ui("媒体方案已保存，未加入队列。", "Media plan saved without queueing.");
            updateButtons();
            return;
        }
        const auto ids = queue_->enqueueCurrentSource(workspace_, &error);
        message_ = ids.isEmpty()
            ? ui("媒体方案已保存，加入队列失败：%1", "Media plan saved; queue submission failed: %1").arg(error)
            : ui("媒体方案已保存，已加入 %1 个任务，等待手动开始。", "Media plan saved; queued %1 task(s), waiting for Start.").arg(ids.size());
        updateButtons();
    }
    void setStage(int stage) {
        stage_ = std::clamp(stage, 1, 2);
        setProperty("quickModeStage", stage_);
        updateButtons();
        if (stage_ == 2 && selectedNode()) properties_->setFocus(Qt::TabFocusReason);
        else list_->setFocus(Qt::TabFocusReason);
    }
    void updateButtons() {
        const bool hasDraft = draft_.has_value(); const bool usable = workspace_ && !workspace_->busy() && !workspace_->documentReadOnly(); const auto errors = draft_ ? graphFromQuickSequence(*draft_).errors : QStringList{};
        const auto* selected = selectedStep(selectedId());
        if (workspace_ && !workspace_->sourcePath().isEmpty())
            setLocalizedText(source_, QStringLiteral("当前源文件：%1"), {workspace_->sourcePath()});
        else setLocalizedText(source_, QStringLiteral("当前未绑定源文件；应用到图后再选择源文件。"));
        setProperty("quickModeStage", stage_);
        stageOne_->setProperty("activeStage", stage_ == 1); stageTwo_->setProperty("activeStage", stage_ == 2);
        auto stageOneFont = stageOne_->font(); stageOneFont.setBold(stage_ == 1); stageOne_->setFont(stageOneFont);
        auto stageTwoFont = stageTwo_->font(); stageTwoFont.setBold(stage_ == 2); stageTwo_->setFont(stageTwoFont);
        const bool selectedProcessingStep = hasDraft && std::ranges::any_of(draft_->steps, [](const auto& step) { return step.enabled; });
        nextStage_->setVisible(stage_ == 1); nextStage_->setEnabled(selectedProcessingStep && !stale_);
        previousStage_->setVisible(stage_ == 2); previousStage_->setEnabled(hasDraft);
        name_->setEnabled(hasDraft); media_->setEnabled(hasDraft && stage_ == 1 && (!workspace_ || workspace_->sourcePath().isEmpty()));
        properties_->setEnabled(hasDraft); list_->setEnabled(hasDraft); raw_->setEnabled(stage_ == 2 && selectedNode() != nullptr);
        add_->setVisible(stage_ == 1); availableRow_->setVisible(stage_ == 1); enabled_->setVisible(stage_ == 1);
        up_->setVisible(stage_ == 1); down_->setVisible(stage_ == 1); remove_->setVisible(stage_ == 1);
        const QSignalBlocker enabledBlock(enabled_); enabled_->setEnabled(selected != nullptr); enabled_->setChecked(selected && selected->enabled);
        const auto row = list_->currentRow(); up_->setEnabled(selected && row > 1); down_->setEnabled(selected && draft_ && row < static_cast<int>(draft_->steps.size())); remove_->setEnabled(selected != nullptr);
        add_->setEnabled(hasDraft && available_->count() > 0); available_->setEnabled(add_->isEnabled()); save_->setEnabled(hasDraft && errors.isEmpty()); export_->setEnabled(save_->isEnabled()); reload_->setEnabled(QSettings().contains(QLatin1String(savedQuickSequenceKey)));
        const bool canApply = stage_ == 2 && selectedProcessingStep && usable && !stale_ && errors.isEmpty();
        const bool hasMedia = workspace_ && !workspace_->mediaId().isEmpty();
        apply_->setEnabled(canApply);
        saveMedia_->setVisible(hasMedia && stage_ == 2);
        saveMedia_->setEnabled(canApply && hasMedia);
        enqueue_->setVisible(hasMedia && stage_ == 2 && queue_);
        enqueue_->setEnabled(canApply && hasMedia && queue_);
        readGraph_->setEnabled(workspace_ && !workspace_->busy()); openNodes_->setEnabled(static_cast<bool>(openNodeEditor_));
        undo_->setEnabled(usable && workspace_->commands()->canUndo()); redo_->setEnabled(usable && workspace_->commands()->canRedo());
        QStringList messages; if (!message_.isEmpty()) messages << message_; if (dirty_) messages << ui("草稿尚未应用到当前图。", "The draft has not been applied to the current graph."); if (stale_) messages << ui("当前图已变化，禁止覆盖。", "The current graph changed; applying is blocked."); messages.append(errors);
        if (messages.isEmpty()) messages << ui("空格启用/禁用，Alt + ↑/↓ 排序，Delete 删除。输入框保留标准文本编辑键。", "Space toggles, Alt + arrows reorder, Delete removes. Text inputs retain standard editing keys."); status_->setText(messages.join('\n'));
    }
    QWidget* availableRow_ = nullptr;
    QPointer<EditorWorkspace> workspace_; QPointer<TaskQueue> queue_; std::function<void()> openNodeEditor_; std::optional<QuickSequence> draft_; model::PipelineGraph baseGraph_, parameterGraph_;
    bool dirty_ = false, stale_ = false, rebuilding_ = false, applying_ = false, editingParameters_ = false; int stage_ = 1; QString message_;
    QLabel *source_ = nullptr, *status_ = nullptr, *stageOne_ = nullptr, *stageTwo_ = nullptr; QLineEdit* name_ = nullptr; QComboBox *media_ = nullptr, *available_ = nullptr; QListWidget* list_ = nullptr; QCheckBox* enabled_ = nullptr; QSplitter* split_ = nullptr; widgets::PropertyPanel* properties_ = nullptr;
    QPushButton *up_ = nullptr, *down_ = nullptr, *remove_ = nullptr, *add_ = nullptr, *raw_ = nullptr, *save_ = nullptr, *reload_ = nullptr, *import_ = nullptr, *export_ = nullptr, *readGraph_ = nullptr, *openNodes_ = nullptr, *undo_ = nullptr, *redo_ = nullptr, *apply_ = nullptr, *nextStage_ = nullptr, *previousStage_ = nullptr, *saveMedia_ = nullptr, *enqueue_ = nullptr;
};

void QuickModePage::wire() {
    connect(list_, &QListWidget::currentItemChanged, this, [this] { bindParameters(); updateButtons(); });
    connect(list_, &QListWidget::itemChanged, this, [this](QListWidgetItem* item) {
        if (rebuilding_ || !draft_) return;
        const auto id = item->data(Qt::UserRole).toString();
        if (auto* step = selectedStep(id)) { step->enabled = item->checkState() == Qt::Checked; markDirty(); refreshList(id); }
    });
    connect(name_, &QLineEdit::textEdited, this, [this](const auto& name) { if (draft_) { draft_->name = name; markDirty(); updateButtons(); } });
    connect(media_, &QComboBox::currentIndexChanged, this, [this] {
        if (!draft_ || rebuilding_) return;
        draft_->mediaType = static_cast<M>(media_->currentData().toInt()); draft_->source.params["file_media_type"] = model::mediaTypeName(draft_->mediaType);
        markDirty(); refreshList(selectedId()); bindParameters();
    });
    connect(add_, &QPushButton::clicked, this, [this] {
        if (!draft_ || available_->currentIndex() < 0) return;
        const auto media = finalMedia(*draft_); if (!media) return;
        auto node = createQuickConfigNode(static_cast<T>(available_->currentData().toInt()), *media); if (!node) return;
        node->x = 340 + static_cast<double>(draft_->steps.size()) * 260;
        const auto id = text(node->id); draft_->steps.push_back({std::move(*node), true}); markDirty(); refreshList(id); bindParameters(); list_->setFocus();
    });
    connect(up_, &QPushButton::clicked, this, [this] { moveStep(-1); });
    connect(down_, &QPushButton::clicked, this, [this] { moveStep(1); });
    connect(remove_, &QPushButton::clicked, this, [this] { removeStep(); });
    connect(enabled_, &QCheckBox::toggled, this, [this](bool enabled) {
        if (rebuilding_) return; const auto id = selectedId();
        if (auto* step = selectedStep(id)) { step->enabled = enabled; markDirty(); refreshList(id); }
    });
    connect(properties_, &widgets::PropertyPanel::parametersChanged, this, [this] {
        if (!draft_) return;
        for (const auto& edited : parameterGraph_.nodes) {
            if (edited.id == draft_->source.id) draft_->source.params = edited.params;
            else if (edited.id == draft_->output.id) draft_->output.params = edited.params;
            else if (auto* step = selectedStep(text(edited.id))) step->node.params = edited.params;
        }
        markDirty();
        // The form is handling its own textChanged: retain the active controls.
        refreshList(selectedId());
    });
    connect(raw_, &QPushButton::clicked, this, [this] { editAllParameters(); });
    connect(save_, &QPushButton::clicked, this, [this] {
        if (!draft_) return; QString error; QSettings settings;
        message_ = saveQuickSequence(settings, *draft_, &error) ? ui("配置已保存到本地；应用后当前图才会改变。", "Configuration saved locally; applying changes the current graph.") : error; updateButtons();
    });
    connect(reload_, &QPushButton::clicked, this, [this] {
        QSettings settings; const auto loaded = loadQuickSequence(settings);
        if (!loaded) { message_ = loaded.errors.join('\n'); updateButtons(); return; }
        if (mayReplaceDraft()) installDraft(*loaded.sequence, true);
    });
    connect(import_, &QPushButton::clicked, this, [this] {
        const auto path = QFileDialog::getOpenFileName(this, ui("导入快速配置或单链图", "Import quick configuration or serial graph"), {}, ui("JSON 配置 (*.json);;所有文件 (*)", "JSON configuration (*.json);;All files (*)")); if (path.isEmpty()) return;
        const auto loaded = loadQuickSequenceFile(path);
        if (!loaded) { message_ = loaded.errors.join('\n'); updateButtons(); return; }
        if (mayReplaceDraft()) installDraft(*loaded.sequence, true);
    });
    connect(export_, &QPushButton::clicked, this, [this] {
        if (!draft_) return;
        const auto path = QFileDialog::getSaveFileName(this, ui("导出快速配置", "Export quick configuration"), QStringLiteral("quick-config.json"), ui("JSON 配置 (*.json)", "JSON configuration (*.json)")); if (path.isEmpty()) return;
        QString error; message_ = saveQuickSequenceFile(path, *draft_, &error) ? ui("快速配置已导出（包含禁用步骤与完整参数）", "Quick configuration exported, including disabled steps and complete parameters") : error; updateButtons();
    });
    connect(readGraph_, &QPushButton::clicked, this, [this] { if (mayReplaceDraft()) loadCurrent(); });
    connect(openNodes_, &QPushButton::clicked, this, [this] { if (openNodeEditor_) openNodeEditor_(); });
    connect(nextStage_, &QPushButton::clicked, this, [this] {
        if (!draft_) return;
        const auto structural = quickSequenceErrors(*draft_, false);
        if (!structural.isEmpty()) { message_ = structural.join('\n'); updateButtons(); return; }
        setStage(2);
    });
    connect(previousStage_, &QPushButton::clicked, this, [this] { setStage(1); });
    connect(apply_, &QPushButton::clicked, this, [this] { (void)applyDraft(); });
    connect(saveMedia_, &QPushButton::clicked, this, [this] { saveMedia(false); });
    connect(enqueue_, &QPushButton::clicked, this, [this] { saveMedia(true); });
    connect(undo_, &QPushButton::clicked, this, [this] { if (workspace_) (void)workspace_->commands()->undo(); });
    connect(redo_, &QPushButton::clicked, this, [this] { if (workspace_) (void)workspace_->commands()->redo(); });
    if (queue_) connect(queue_, &QObject::destroyed, this, [this] { queue_ = nullptr; updateButtons(); });
    if (workspace_) {
        connect(workspace_, &EditorWorkspace::documentChanged, this, [this] { workspaceChanged(); });
        connect(workspace_, &QObject::destroyed, this, [this] { workspace_ = nullptr; updateButtons(); });
    }
}
void QuickModePage::editAllParameters() {
    auto* node = selectedNode(); if (!node) return; const auto id = node->id;
    QDialog dialog(this); dialog.setObjectName(QStringLiteral("quick_mode_json_dialog"));
    dialog.setWindowTitle(ui("%1 · 完整节点参数", "%1 · Complete node parameters").arg(label(*node))); dialog.resize(660, 480);
    auto* layout = new QVBoxLayout(&dialog);
    layout->setContentsMargins(20, 20, 20, 16);
    layout->setSpacing(12);
    layout->addWidget(wrapped(ui("完整参数直接用于节点图。JSON 必须是对象；取消不改变草稿。", "Complete parameters are used by the graph. JSON must be an object; Cancel leaves the draft unchanged."), &dialog, "quick_mode_json_description"));
    auto* editor = new QPlainTextEdit(text(node->params.dump(2)), &dialog); editor->setObjectName(QStringLiteral("quick_mode_json_editor")); editor->setAccessibleName(ui("完整节点参数 JSON", "Complete node parameters JSON")); layout->addWidget(editor, 1);
    auto* error = wrapped({}, &dialog, "quick_mode_json_error"); layout->addWidget(error);
    error->setProperty("role", "error");
    auto* buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Cancel, &dialog); layout->addWidget(buttons); J params;
    buttons->button(QDialogButtonBox::Save)->setProperty("role", "primary");
    connect(buttons, &QDialogButtonBox::accepted, &dialog, [&] {
        try {
            params = J::parse(editor->toPlainText().toStdString());
            if (!params.is_object()) { error->setText(ui("参数必须是 JSON 对象", "Parameters must be a JSON object")); return; }
            if (params.dump().size() > 16 * 1024 * 1024) { error->setText(ui("参数过大", "Parameters are too large")); return; }
            dialog.accept();
        } catch (const std::exception& exception) { error->setText(ui("JSON 无效：", "Invalid JSON: ") + QString::fromUtf8(exception.what())); }
    });
    connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    // A modal editor owns pending text before it is committed to draft_. A
    // documentChanged signal in its nested event loop must retain baseGraph_.
    editingParameters_ = true;
    const auto result = dialog.exec();
    editingParameters_ = false;
    if (result != QDialog::Accepted || !draft_) {
        if (!dirty_) workspaceChanged();
        return;
    }
    model::PipelineNode* target = nullptr;
    if (draft_->source.id == id) target = &draft_->source; else if (draft_->output.id == id) target = &draft_->output; else if (auto* step = selectedStep(text(id))) target = &step->node;
    if (!target) return; target->params = std::move(params); markDirty(); refreshList(text(id)); bindParameters();
}
} // namespace
bool confirmQuickDraftExit(EditorWorkspace& workspace) {
    if (!workspace.property(pendingQuickDraftProperty).isValid()) return true;
    QMessageBox dialog(QMessageBox::Question, ui("放弃快速配置草稿？", "Discard Quick configuration draft?"),
                       ui("快速配置草稿尚未应用到当前图。退出将放弃此草稿。",
                          "The Quick configuration draft has not been applied to the graph. Exiting will discard it."),
                       QMessageBox::Discard | QMessageBox::Cancel, workspace.window());
    dialog.setObjectName(QStringLiteral("quick_mode_exit_confirmation"));
    dialog.button(QMessageBox::Discard)->setText(ui("放弃草稿", "Discard draft"));
    dialog.button(QMessageBox::Cancel)->setText(ui("取消退出", "Cancel exit"));
    dialog.setDefaultButton(QMessageBox::Cancel);
    dialog.setEscapeButton(QMessageBox::Cancel);
    return dialog.exec() == QMessageBox::Discard;
}

QWidget* createEditingModeSettingsPanel(QWidget* parent) { return new EditingModePanel(parent); }
QWidget* createQuickModePage(EditorWorkspace* workspace, QWidget* parent, std::function<void()> openNodeEditor, TaskQueue* queue) { return new QuickModePage(workspace, parent, std::move(openNodeEditor), queue); }
} // namespace ffmpegpp::app
