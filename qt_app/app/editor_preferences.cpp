#include "editor_preferences.h"

#include "canvas_view.h"
#include "editor_workspace.h"
#include "library_panel.hpp"
#include "shell_shortcuts.h"
#include "general_settings.h"
#include "settings_search.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDynamicPropertyChangeEvent>
#include <QFormLayout>
#include <QFrame>
#include <QHBoxLayout>
#include <QKeySequenceEdit>
#include <QLabel>
#include <QPointer>
#include <QPushButton>
#include <QSettings>
#include <QShowEvent>
#include <QSignalBlocker>
#include <QTimer>
#include <QVBoxLayout>

#include <algorithm>
#include <array>

namespace ffmpegpp::app {
namespace {
using Stack = commands::GraphCommandStack;
constexpr std::array autosaveIntervals{10, 30, 60, 120, 300};
constexpr auto revisionProperty = "ffmpegppEditorPreferencesRevision";
QString shortcutKey(const QString& id) { return QStringLiteral("editor/shortcuts/") + id; }
bool supportedInterval(int seconds) {
    return seconds == EditorPreferences::automaticInterval ||
           std::ranges::find(autosaveIntervals, seconds) != autosaveIntervals.end();
}
QStringList windowShortcutConflicts(const Stack::ShortcutBindings& bindings) {
    QList<QKeySequence> reserved;
    for (const auto key : {QKeySequence::New, QKeySequence::Open, QKeySequence::Save,
                           QKeySequence::SaveAs, QKeySequence::FullScreen})
        reserved.append(QKeySequence::keyBindings(key));
    const auto globalBindings = readShellShortcuts();
    for (const auto& definition : shellShortcutDefinitions())
        if (definition.route == -1) reserved.append(globalBindings.value(definition.id));
    QStringList errors;
    for (auto it = bindings.cbegin(); it != bindings.cend(); ++it)
        for (const auto& sequence : it.value()) if (reserved.contains(sequence))
            errors.push_back(QStringLiteral("%1：快捷键与窗口操作冲突：%2")
                .arg(it.key(), sequence.toString(QKeySequence::NativeText)));
    return errors;
}
QLabel* textLabel(const QString& text, QWidget* parent, const char* name, bool muted = false) {
    auto* label = new QLabel(text, parent);
    label->setObjectName(QLatin1String(name));
    label->setTextFormat(Qt::PlainText);
    label->setWordWrap(true);
    label->setMinimumWidth(0);
    label->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    if (muted) label->setProperty("role", QStringLiteral("muted"));
    return label;
}
void notifyPreferencesChanged() {
    if (qApp) qApp->setProperty(revisionProperty, qApp->property(revisionProperty).toULongLong() + 1);
}

class EditorPreferencesPanel final : public QFrame {
public:
    EditorPreferencesPanel(EditorWorkspace* workspace, QWidget* parent)
        : QFrame(parent), workspace_(workspace) {
        setObjectName(QStringLiteral("settings_editor_preferences"));
        setAccessibleName(tr("节点编辑器"));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(0, 0, 0, 0);
        layout->setSpacing(20);
        const auto group = [this, layout](const char* name, const QString& heading, const QString& keywords) {
            auto* frame = new QFrame(this);
            frame->setObjectName(QLatin1String(name));
            frame->setProperty("role", QStringLiteral("surface"));
            frame->setProperty(general_settings::searchKeywordsProperty, keywords);
            auto* rows = new QVBoxLayout(frame);
            rows->setContentsMargins(20, 20, 20, 20);
            rows->setSpacing(12);
            rows->addWidget(textLabel(heading, frame, "panel_heading"));
            layout->addWidget(frame);
            return rows;
        };
        auto* interaction = group("settings_interaction_panel", tr("鼠标与吸附"),
            QStringLiteral("画布 鼠标 平移 框选 按键 拖动 网格 吸附 对齐 canvas mouse pan selection snap grid"));
        snap_ = new QCheckBox(tr("拖动对齐网格"), this);
        snap_->setObjectName(QStringLiteral("settings_snap_to_grid"));
        snap_->setAccessibleDescription(tr("拖动节点和逻辑块时对齐 40 像素网格；关闭后可精确摆放。"));
        interaction->addWidget(snap_);
        interaction->addWidget(textLabel(snap_->accessibleDescription(), this, "setting_description", true));
        auto* pointerForm = new QFormLayout;
        pointerForm->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        pointerForm->setRowWrapPolicy(QFormLayout::WrapLongRows);
        pan_ = new QComboBox(this);
        pan_->setObjectName(QStringLiteral("settings_canvas_pan_button"));
        pan_->setAccessibleName(tr("拖动画布按键"));
        pan_->addItem(tr("右键平移 · 左键选择和连线"), QStringLiteral("right"));
        pan_->addItem(tr("左键平移 · 右键选择和连线"), QStringLiteral("left"));
        pointerForm->addRow(tr("拖动画布按键"), pan_);
        interaction->addLayout(pointerForm);
        interaction->addWidget(textLabel(tr("中键或 Shift 加选择键也可平移。滚轮以光标为中心缩放，右键单击打开菜单。"), this, "setting_description", true));

        auto* nodes = group("settings_node_style_panel", tr("节点与逻辑门"),
            QStringLiteral("节点库排列 传统 列表 元素布局 逻辑门符号标准 node library layout list traditional logic gate symbols ansi ieee iec"));
        auto* nodeForm = new QFormLayout;
        nodeForm->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        nodeForm->setRowWrapPolicy(QFormLayout::WrapLongRows);
        elementLayout_ = new QComboBox(this);
        elementLayout_->setObjectName(QStringLiteral("settings_element_layout"));
        elementLayout_->setAccessibleName(tr("节点库排列"));
        elementLayout_->addItem(tr("传统排列"), QStringLiteral("traditional"));
        elementLayout_->addItem(tr("列表"), QStringLiteral("list"));
        nodeForm->addRow(tr("节点库排列"), elementLayout_);
        gateStandard_ = new QComboBox(this);
        gateStandard_->setObjectName(QStringLiteral("settings_gate_standard"));
        gateStandard_->setAccessibleName(tr("逻辑门符号标准"));
        gateStandard_->addItem(QStringLiteral("ANSI/IEEE"), QStringLiteral("ansi"));
        gateStandard_->addItem(QStringLiteral("IEC"), QStringLiteral("iec"));
        nodeForm->addRow(tr("逻辑门符号标准"), gateStandard_);
        nodes->addLayout(nodeForm);

        auto* recovery = group("settings_recovery_panel", tr("本地草稿"),
            QStringLiteral("本地 草稿 自动保存 保存间隔 恢复 autosave draft interval recovery"));
        autosave_ = new QCheckBox(tr("自动保存恢复草稿"), this);
        autosave_->setObjectName(QStringLiteral("settings_autosave_enabled"));
        recovery->addWidget(autosave_);
        auto* form = new QFormLayout;
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        form->setRowWrapPolicy(QFormLayout::WrapLongRows);
        interval_ = new QComboBox(this);
        interval_->setObjectName(QStringLiteral("settings_autosave_interval"));
        interval_->setAccessibleName(tr("草稿保存间隔"));
        interval_->addItem(tr("默认（1.2 秒）"), EditorPreferences::automaticInterval);
        for (const int seconds : autosaveIntervals) {
            const auto label = seconds < 60 ? QStringLiteral("%1 秒").arg(seconds) : QStringLiteral("%1 分钟").arg(seconds / 60);
            interval_->addItem(localize(label), seconds);
        }
        form->addRow(tr("草稿保存间隔"), interval_);
        recovery->addLayout(form);
        recovery->addWidget(textLabel(tr("编辑停止后按设置的间隔写入恢复草稿。正式 JSON 文件仍需手动保存；关闭此项不会删除已有草稿。"), this, "setting_description", true));
        for (auto* combo : {pan_, elementLayout_, interval_})
            combo->setProperty(general_settings::translationItemsProperty, true);

        auto* shortcuts = group("settings_canvas_shortcuts", tr("画布快捷键"),
            QStringLiteral("画布快捷键 键盘 全选 复制 粘贴 删除 撤销 重做 适应画布 隐藏逻辑 端口探测 canvas shortcuts keyboard select copy paste delete undo redo fit logic probe"));
        shortcuts->addWidget(textLabel(tr("画布获得焦点时生效。录入组合键后点应用，清空可禁用。Esc 取消当前手势。"), this, "setting_description", true));
        auto* shortcutForm = new QFormLayout;
        shortcutForm->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        shortcutForm->setRowWrapPolicy(QFormLayout::WrapLongRows);
        for (const auto& id : actionIds()) {
            auto* row = new QWidget(this);
            auto* rowLayout = new QHBoxLayout(row);
            rowLayout->setContentsMargins(0, 0, 0, 0);
            auto* capture = new QKeySequenceEdit(row);
            capture->setObjectName(QStringLiteral("settings_shortcut_") + id);
            capture->setMaximumSequenceLength(1);
            capture->setClearButtonEnabled(true);
            capture->setAccessibleName(actionLabel(id));
            auto* apply = new QPushButton(tr("应用"), row);
            apply->setObjectName(QStringLiteral("settings_shortcut_apply_") + id);
            apply->setAccessibleName(tr("应用%1快捷键").arg(actionLabel(id)));
            rowLayout->addWidget(capture, 1);
            rowLayout->addWidget(apply);
            shortcutForm->addRow(actionLabel(id), row);
            captures_.insert(id, capture);
            connect(capture, &QKeySequenceEdit::keySequenceChanged, this, [this, id] {
                pending_.insert(id);
                setProperty("settingsPendingChanges", true);
            });
            connect(apply, &QPushButton::clicked, this, [this, id, capture] {
                auto preferences = readEditorPreferences();
                const auto sequence = capture->keySequence();
                preferences.shortcuts[id] = sequence.isEmpty() ? QList<QKeySequence>{} : QList<QKeySequence>{sequence};
                if (commit(preferences)) {
                    pending_.remove(id);
                    setProperty("settingsPendingChanges", !pending_.isEmpty());
                }
            });
        }
        shortcuts->addLayout(shortcutForm);
        alternatives_ = textLabel({}, this, "settings_shortcut_alternatives", true);
        shortcuts->addWidget(alternatives_);
        auto* reset = new QPushButton(tr("恢复默认快捷键"), this);
        reset->setObjectName(QStringLiteral("settings_shortcuts_reset"));
        shortcuts->addWidget(reset, 0, Qt::AlignLeft);
        status_ = textLabel({}, this, "settings_editor_preferences_status");
        status_->setAccessibleName(tr("节点偏好保存状态"));
        status_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        status_->hide();
        layout->addWidget(status_);
        connect(autosave_, &QCheckBox::toggled, this, [this](bool enabled) {
            auto preferences = readEditorPreferences();
            preferences.autosaveEnabled = enabled;
            interval_->setEnabled(enabled);
            commit(preferences);
            if (enabled && workspace_ && workspace_->canSaveDraft()) workspace_->persistence()->markDirty();
        });
        connect(interval_, &QComboBox::currentIndexChanged, this, [this] {
            auto preferences = readEditorPreferences();
            preferences.autosaveIntervalSec = interval_->currentData().toInt();
            commit(preferences);
        });
        connect(snap_, &QCheckBox::toggled, this, [this](bool enabled) {
            auto preferences = readEditorPreferences();
            preferences.snapToGrid = enabled;
            commit(preferences);
        });
        connect(pan_, &QComboBox::currentIndexChanged, this, [this] {
            auto preferences = readEditorPreferences();
            preferences.panButton = pan_->currentData().toString() == QStringLiteral("left") ? Qt::LeftButton : Qt::RightButton;
            commit(preferences);
        });
        connect(gateStandard_, &QComboBox::currentIndexChanged, this, [this] {
            auto preferences = readEditorPreferences();
            preferences.gateStandard = gateStandard_->currentData().toString();
            commit(preferences);
        });
        connect(elementLayout_, &QComboBox::currentIndexChanged, this, [this] {
            auto preferences = readEditorPreferences();
            preferences.elementLayout = elementLayout_->currentData().toString();
            commit(preferences);
        });
        connect(reset, &QPushButton::clicked, this, [this] {
            auto preferences = readEditorPreferences();
            preferences.shortcuts = Stack::defaultShortcutBindings();
            if (commit(preferences)) {
                pending_.clear();
                setProperty("settingsPendingChanges", false);
                refresh();
            }
        });
        if (workspace_) connect(workspace_, &QObject::destroyed, this, [this] {
            workspace_.clear();
            setEnabled(false);
        });
        if (qApp) qApp->installEventFilter(this);
        refresh();
    }
protected:
    void showEvent(QShowEvent* event) override {
        QFrame::showEvent(event);
        refresh();
    }
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
            static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == revisionProperty) {
            if (!refreshQueued_) {
                refreshQueued_ = true;
                QTimer::singleShot(0, this, [this] { refreshQueued_ = false; refresh(); });
            }
        }
        return QFrame::eventFilter(watched, event);
    }
private:
    static QStringList actionIds() {
        return {QStringLiteral("selectAll"), QStringLiteral("copy"), QStringLiteral("paste"), QStringLiteral("delete"),
                QStringLiteral("undo"), QStringLiteral("redo"), QStringLiteral("fit"), QStringLiteral("hideLogic"), QStringLiteral("probeMode")};
    }
    QString actionLabel(const QString& id) const {
        if (workspace_) if (auto* action = workspace_->commands()->action(id)) return action->text();
        const QMap<QString, QString> labels{{QStringLiteral("selectAll"), tr("全选")}, {QStringLiteral("copy"), tr("复制")},
            {QStringLiteral("paste"), tr("粘贴")}, {QStringLiteral("delete"), tr("删除")}, {QStringLiteral("undo"), tr("撤销")},
            {QStringLiteral("redo"), tr("重做")}, {QStringLiteral("fit"), tr("适应画布")}, {QStringLiteral("hideLogic"), tr("隐藏逻辑部分")},
            {QStringLiteral("probeMode"), tr("端口探测")}};
        return labels.value(id, id);
    }
    bool commit(const EditorPreferences& preferences) {
        QStringList errors;
        QSettings settings;
        const bool saved = writeEditorPreferences(settings, preferences, &errors);
        if (!editorPreferenceErrors(preferences).isEmpty()) {
            status_->setText(errors.join(QChar(QChar::LineFeed)));
            status_->show();
            return false;
        }
        applyEditorPreferences(workspace_, preferences);
        status_->setText(saved ? tr("设置已保存并立即生效") : errors.join(QChar(QChar::LineFeed)));
        status_->show();
        notifyPreferencesChanged();
        return saved;
    }
    void refresh() {
        QSettings settings;
        QStringList warnings;
        const auto preferences = readEditorPreferences(settings, &warnings);
        const QSignalBlocker autosaveBlock(autosave_);
        autosave_->setChecked(preferences.autosaveEnabled);
        const QSignalBlocker intervalBlock(interval_);
        const QSignalBlocker snapBlock(snap_);
        const QSignalBlocker panBlock(pan_);
        const QSignalBlocker gateBlock(gateStandard_);
        const QSignalBlocker layoutBlock(elementLayout_);
        interval_->setCurrentIndex(interval_->findData(preferences.autosaveIntervalSec));
        interval_->setEnabled(workspace_ && preferences.autosaveEnabled);
        snap_->setChecked(preferences.snapToGrid);
        pan_->setCurrentIndex(preferences.panButton == Qt::LeftButton ? 1 : 0);
        gateStandard_->setCurrentIndex(gateStandard_->findData(preferences.gateStandard));
        elementLayout_->setCurrentIndex(elementLayout_->findData(preferences.elementLayout));
        QStringList alternatives;
        for (auto it = captures_.cbegin(); it != captures_.cend(); ++it) {
            const auto bindings = preferences.shortcuts.value(it.key());
            const QSignalBlocker blocker(it.value());
            if (!pending_.contains(it.key()))
                it.value()->setKeySequence(bindings.isEmpty() ? QKeySequence{} : bindings.front());
            QStringList additional;
            for (qsizetype i = 1; i < bindings.size(); ++i) additional.push_back(bindings[i].toString(QKeySequence::NativeText));
            if (!additional.isEmpty()) alternatives.push_back(tr("%1还可使用 %2").arg(actionLabel(it.key()), additional.join(QStringLiteral(" / "))));
        }
        alternatives_->setText(alternatives.join(QStringLiteral("；")));
        alternatives_->setVisible(!alternatives.isEmpty());
        if (!warnings.isEmpty()) { status_->setText(warnings.join(QChar(QChar::LineFeed))); status_->show(); }
        setEnabled(!workspace_.isNull());
    }
    QPointer<EditorWorkspace> workspace_;
    QSet<QString> pending_;
    QCheckBox* autosave_ = nullptr;
    QComboBox* interval_ = nullptr;
    QComboBox* pan_ = nullptr;
    QComboBox* gateStandard_ = nullptr;
    QComboBox* elementLayout_ = nullptr;
    QCheckBox* snap_ = nullptr;
    QMap<QString, QKeySequenceEdit*> captures_;
    QLabel* alternatives_ = nullptr;
    QLabel* status_ = nullptr;
    bool refreshQueued_ = false;
};
} // namespace

void notifyEditorPreferencesChanged() { notifyPreferencesChanged(); }

EditorPreferences readEditorPreferences(QSettings& settings, QStringList* warnings) {
    EditorPreferences preferences;
    QStringList problems;
    preferences.autosaveEnabled = settings.value(QStringLiteral("editor/autosaveEnabled"), true).toBool();
    bool parsed = false;
    const auto interval = settings.value(QStringLiteral("editor/autosaveIntervalSec"), EditorPreferences::automaticInterval).toInt(&parsed);
    if (parsed && supportedInterval(interval)) preferences.autosaveIntervalSec = interval;
    else problems.push_back(QStringLiteral("保存间隔无效，当前使用默认 1.2 秒。"));
    preferences.canvasBackground = theme::modeFromId(settings.value(QStringLiteral("editor/canvasBackground")).toString());
    preferences.showGrid = settings.value(QStringLiteral("editor/showGrid"), true).toBool();
    preferences.showMinimap = settings.value(QStringLiteral("editor/showMinimap"), false).toBool();
    preferences.snapToGrid = settings.value(QStringLiteral("editor/snapToGrid"), true).toBool();
    const auto button = settings.value(QStringLiteral("editor/panButton"), QStringLiteral("right")).toString();
    if (button == QStringLiteral("left")) preferences.panButton = Qt::LeftButton;
    else if (button != QStringLiteral("right")) problems.push_back(QStringLiteral("平移按键无效，当前使用默认右键。"));
    const auto standard = settings.value(QStringLiteral("editor/gateStandard"), QStringLiteral("ansi")).toString();
    if (standard == QStringLiteral("ansi") || standard == QStringLiteral("iec")) preferences.gateStandard = standard;
    else problems.push_back(QStringLiteral("逻辑门符号标准无效，当前使用 ANSI/IEEE。"));
    const auto layout = settings.value(QStringLiteral("editor/elementLayout"), QStringLiteral("traditional")).toString();
    if (layout == QStringLiteral("traditional") || layout == QStringLiteral("list")) preferences.elementLayout = layout;
    else problems.push_back(QStringLiteral("节点库排列无效，当前使用传统排列。"));
    auto bindings = preferences.shortcuts;
    for (auto it = bindings.begin(); it != bindings.end(); ++it) {
        const auto key = shortcutKey(it.key());
        if (!settings.contains(key)) continue;
        QList<QKeySequence> sequences;
        for (const auto& value : settings.value(key).toStringList())
            sequences.push_back(QKeySequence::fromString(value, QKeySequence::PortableText));
        it.value() = std::move(sequences);
    }
    auto shortcutErrors = Stack::shortcutBindingErrors(bindings);
    shortcutErrors.append(windowShortcutConflicts(bindings));
    if (shortcutErrors.isEmpty()) preferences.shortcuts = std::move(bindings);
    else {
        problems.push_back(QStringLiteral("已存快捷键无效，当前使用默认绑定；可在下方重新设置。"));
        problems.append(shortcutErrors);
    }
    if (warnings) *warnings = problems;
    return preferences;
}
EditorPreferences readEditorPreferences() { QSettings settings; return readEditorPreferences(settings); }
QStringList editorPreferenceErrors(const EditorPreferences& preferences) {
    auto errors = Stack::shortcutBindingErrors(preferences.shortcuts);
    errors.append(windowShortcutConflicts(preferences.shortcuts));
    if (preferences.gateStandard != QStringLiteral("ansi") && preferences.gateStandard != QStringLiteral("iec"))
        errors.push_back(QStringLiteral("逻辑门符号标准必须为 ANSI/IEEE 或 IEC。"));
    if (preferences.elementLayout != QStringLiteral("traditional") && preferences.elementLayout != QStringLiteral("list"))
        errors.push_back(QStringLiteral("节点库排列必须为传统排列或列表。"));
    if (!supportedInterval(preferences.autosaveIntervalSec)) errors.push_back(QStringLiteral("保存间隔可选默认（1.2 秒）或 10、30、60、120、300 秒。"));
    if (preferences.panButton != Qt::LeftButton && preferences.panButton != Qt::RightButton)
        errors.push_back(QStringLiteral("平移按键必须为左键或右键。"));
    return errors;
}
bool writeEditorPreferences(QSettings& settings, const EditorPreferences& preferences, QStringList* errors) {
    auto problems = editorPreferenceErrors(preferences);
    if (!problems.isEmpty()) { if (errors) *errors = problems; return false; }
    settings.setValue(QStringLiteral("editor/autosaveEnabled"), preferences.autosaveEnabled);
    settings.setValue(QStringLiteral("editor/autosaveIntervalSec"), preferences.autosaveIntervalSec);
    settings.setValue(QStringLiteral("editor/canvasBackground"), theme::modeId(preferences.canvasBackground));
    settings.setValue(QStringLiteral("editor/showGrid"), preferences.showGrid);
    settings.setValue(QStringLiteral("editor/showMinimap"), preferences.showMinimap);
    settings.setValue(QStringLiteral("editor/snapToGrid"), preferences.snapToGrid);
    settings.setValue(QStringLiteral("editor/gateStandard"), preferences.gateStandard);
    settings.setValue(QStringLiteral("editor/elementLayout"), preferences.elementLayout);
    settings.setValue(QStringLiteral("editor/panButton"), preferences.panButton == Qt::LeftButton ? QStringLiteral("left") : QStringLiteral("right"));
    for (auto it = preferences.shortcuts.cbegin(); it != preferences.shortcuts.cend(); ++it) {
        QStringList values;
        for (const auto& sequence : it.value()) values.push_back(sequence.toString(QKeySequence::PortableText));
        settings.setValue(shortcutKey(it.key()), values);
    }
    settings.sync();
    if (settings.status() != QSettings::NoError)
        problems.push_back(QStringLiteral("本次设置已在当前窗口生效，但无法写入偏好文件；请检查配置目录权限。"));
    if (errors) *errors = problems;
    return problems.isEmpty();
}
void applyEditorPreferences(EditorWorkspace* workspace, const EditorPreferences& preferences) {
    if (!workspace || !editorPreferenceErrors(preferences).isEmpty()) return;
    auto* canvas = workspace->canvas();
    auto* commands = workspace->commands();
    commands->setShortcutBindings(preferences.shortcuts);
    canvas->setBackgroundMode(preferences.canvasBackground);
    canvas->setGridVisible(preferences.showGrid);
    canvas->setMiniMapVisible(preferences.showMinimap);
    canvas->setSnapToGrid(preferences.snapToGrid);
    canvas->setPanButton(preferences.panButton);
    canvas->setGateStandard(preferences.gateStandard == QStringLiteral("iec") ? canvas::CanvasView::GateStandard::iec : canvas::CanvasView::GateStandard::ansi);
    if (auto* hide = commands->action(QStringLiteral("hideLogic"))) {
        if (!hide->property("ffmpegppLogicVisibilityBound").toBool()) {
            hide->setProperty("ffmpegppLogicVisibilityBound", true);
            QObject::connect(hide, &QAction::toggled, canvas, [canvas](bool hidden) { canvas->setLogicVisible(!hidden); });
            QObject::connect(canvas, &canvas::CanvasView::logicVisibilityChanged, hide, [hide](bool visible) {
                const QSignalBlocker blocker(hide);
                hide->setChecked(!visible);
            });
        }
        const QSignalBlocker blocker(hide);
        hide->setChecked(!canvas->logicVisible());
    }
    workspace->library()->setElementLayout(preferences.elementLayout == QStringLiteral("list")
        ? widgets::NodeLibraryPanel::ElementLayout::List : widgets::NodeLibraryPanel::ElementLayout::Traditional);
    workspace->persistence()->setAutosaveIntervalMs(preferences.autosaveIntervalSec == EditorPreferences::automaticInterval
        ? persistence::PersistenceService::autosaveDelayMs : preferences.autosaveIntervalSec * 1000);
    workspace->persistence()->setAutosaveEnabled(preferences.autosaveEnabled);
}
void reloadEditorPreferences(EditorWorkspace* workspace) { applyEditorPreferences(workspace, readEditorPreferences()); }
int filterEditorPreferences(QWidget* panel, const QString& query) {
    int best = -1;
    for (auto* group : panel->findChildren<QFrame*>(QString(), Qt::FindDirectChildrenOnly)) {
        const auto keywords = group->property(general_settings::searchKeywordsProperty);
        if (!keywords.isValid()) continue;
        const auto score = settingsSearchScore(QStringLiteral("节点编辑器 editor ") + keywords.toString(), query);
        group->setVisible(score >= 0);
        best = std::max(best, score);
    }
    return best;
}
QWidget* createEditorPreferencesPanel(EditorWorkspace* workspace, QWidget* parent) {
    return new EditorPreferencesPanel(workspace, parent);
}
} // namespace ffmpegpp::app
