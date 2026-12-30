#include <QCoreApplication>
#include "shell_shortcuts.h"
#include "editor_preferences.h"
#include "general_settings.h"

#include <QAbstractSpinBox>
#include <QApplication>
#include <QComboBox>
#include <QDynamicPropertyChangeEvent>
#include <QKeyEvent>
#include <QKeySequenceEdit>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QSettings>
#include <QTextEdit>
#include <algorithm>
#include <utility>

namespace ffmpegpp::app {
namespace {
constexpr auto revisionKey = "ffmpegppShellShortcutsRevision";
constexpr auto canvasPrefix = "canvas.";
QString storageKey(const QString& id) {
    if (id.startsWith(canvasPrefix)) return QStringLiteral("editor/shortcuts/") + id.sliced(7);
    return QStringLiteral("shortcuts/") + id;
}

// Only navigation is shared between pages of the workbench. The settings
// window and the document window each own an independent shortcut map.
bool overlap(int a, int b) {
    if (a == b) return true;
    const auto workbench = [](int scope) { return scope != editorShortcutScope && scope != settingsShortcutScope; };
    return (a == -1 && workbench(b)) || (b == -1 && workbench(a));
}

bool reserved(int scope, const QKeySequence& key) {
    if (key.count() != 1) return true;
    const auto stroke = key[0];
    switch (stroke.key()) {
    case Qt::Key_unknown: case Qt::Key_Escape: case Qt::Key_Control: case Qt::Key_Shift:
    case Qt::Key_Alt: case Qt::Key_AltGr: case Qt::Key_Meta: case Qt::Key_Tab: case Qt::Key_Backtab: case 0:
        return true;
    default: break;
    }
    if (scope == settingsShortcutScope || (stroke.keyboardModifiers() != Qt::NoModifier &&
        stroke.keyboardModifiers() != Qt::AltModifier)) return false;
    // Match the visible menu mnemonics, including Qt's native Alt+letter.
    const auto letters = scope == editorShortcutScope ? u"FEVPH" : scope == 5 ? u"S" :
                         scope == -1 ? u"FEVAS" : scope == 0 || scope == 1 ? u"FEV" : u"FEVA";
    return stroke.key() >= Qt::Key_A && stroke.key() <= Qt::Key_Z &&
           QStringView(letters).contains(QChar(static_cast<ushort>(stroke.key())));
}

using Owners = QMap<QKeySequence, QList<const ShellShortcutDefinition*>>;
const ShellShortcutDefinition* conflict(const Owners& owners, const ShellShortcutDefinition& item,
                                        const QKeySequence& key) {
    for (const auto* other : owners.value(key)) if (overlap(item.route, other->route)) return other;
    return nullptr;
}
} // namespace

const QList<ShellShortcutDefinition>& shellShortcutDefinitions() {
    static const auto items = [] {
        QList<ShellShortcutDefinition> list;
        const auto add = [&list](int route, const char* id, const char* label, const char* shortcut = "") {
            list.append({QString::fromLatin1(id), QString::fromUtf8(label), route,
                         *shortcut ? QList<QKeySequence>{QKeySequence::fromString(QString::fromLatin1(shortcut))}
                                   : QList<QKeySequence>{}});
        };
        add(7, "home_search", "搜索最近文件和设置", "Ctrl+S");
        list.last().defaults.append(QKeySequence(QStringLiteral("Ctrl+K")));
        add(7, "shell_new_task", "新建任务", "Ctrl+T");
        add(7, "shell_new_project", "新建项目", "Ctrl+N");
        add(7, "shell_open_project", "打开项目", "Ctrl+O");
        add(7, "shell_configuration_import", "导入 FPPX", "Ctrl+Shift+I");
        add(-1, "nav_home", "返回首页", "Alt+Home");
        add(-1, "nav_projects", "转到任务", "Ctrl+1");
        add(-1, "nav_queue", "转到队列", "Ctrl+2");
        add(-1, "nav_configurations", "转到配置库", "Ctrl+3");
        add(-1, "nav_settings", "转到设置", "Ctrl+4");
        add(-1, "nav_editor", "转到编辑器", "Ctrl+5");
        add(-1, "nav_logs", "转到日志", "Ctrl+6");
        add(-1, "nav_plugins", "转到插件", "Ctrl+7");
        add(0, "project_media_add", "添加媒体", "Ctrl+O");
        add(0, "project_search", "搜索素材", "Ctrl+F");
        add(0, "project_select_all", "全选素材", "Ctrl+A");
        add(0, "project_invert_selection", "反选素材", "Ctrl+I");
        add(0, "project_media_remove_selected", "移除所选素材", "Delete");
        add(0, "project_clear_all", "移除所有素材", "Ctrl+Shift+Delete");
        add(0, "queue_add_all", "将已解析素材加入队列", "Ctrl+Shift+A");
        add(1, "task_queue_search", "搜索任务", "Ctrl+F");
        add(1, "queue_start_all", "开始所有待处理任务", "Ctrl+Shift+S");
        add(1, "task_queue_pause", "暂停或继续队列", "Ctrl+P");
        add(1, "queue_stop_all", "停止所有任务", "Ctrl+Shift+X");
        add(1, "task_queue_start_selected", "开始所选", "Ctrl+Return");
        add(1, "task_queue_details", "任务详情", "Ctrl+D");
        add(1, "task_queue_retry", "重试所选", "Ctrl+R");
        add(1, "task_queue_open_output", "打开输出目录", "Ctrl+O");
        add(1, "task_queue_clear_all", "清空队列");
        add(2, "configuration_open", "打开配置", "Ctrl+O");
        add(2, "configuration_import", "导入 FPPX", "Ctrl+Shift+I");
        add(2, "configuration_template_rename", "重命名模板", "F2");
        add(2, "configuration_template_duplicate", "复制选中模板", "Ctrl+D");
        add(2, "configuration_template_apply", "应用到当前图", "Ctrl+Return");
        add(2, "configuration_restore_draft", "恢复上次草稿", "Ctrl+Shift+R");
        add(4, "quick_mode_save", "保存为模板", "Ctrl+S");
        add(4, "quick_mode_apply", "应用到当前图", "Ctrl+Return");
        add(4, "quick_mode_import", "导入…", "Ctrl+O");
        add(4, "quick_mode_export", "导出…", "Ctrl+Shift+E");
        add(4, "quick_mode_undo", "撤销应用", "Ctrl+Z");
        add(4, "quick_mode_redo", "重做", "Ctrl+Shift+Z");
        add(5, "extensionSearchField", "搜索插件", "Ctrl+S");
        list.last().defaults.append(QKeySequence(QStringLiteral("Ctrl+F")));
        add(5, "extensionRefresh", "刷新插件", "F5");
        add(5, "extensionLocal", "本地插件", "Ctrl+L");
        add(5, "extensionMarket", "插件市场", "Ctrl+M");
        add(6, "log_search", "搜索日志", "Ctrl+F");
        add(6, "log_open_settings", "诊断与存储设置", "Ctrl+,");
        add(settingsShortcutScope, "settings_search", "搜索设置", "Ctrl+S");
        list.last().defaults.append(QKeySequence(QStringLiteral("Ctrl+F")));
        add(settingsShortcutScope, "settings_sidebar_collapse", "切换设置侧边栏", "Ctrl+B");
        add(editorShortcutScope, "editor_action_new_tab", "新建标签", "Ctrl+N");
        add(editorShortcutScope, "editor_action_open", "打开", "Ctrl+O");
        add(editorShortcutScope, "editor_action_save", "保存", "Ctrl+S");
        add(editorShortcutScope, "editor_action_save_as", "另存为", "Ctrl+Shift+S");
        add(editorShortcutScope, "editor_action_import_fppx", "导入 FPPX", "Ctrl+Shift+I");
        add(editorShortcutScope, "editor_action_export_fppx", "导出 FPPX", "Ctrl+Shift+E");
        add(editorShortcutScope, "editor_action_hide_window", "隐藏编辑器窗口", "Ctrl+W");
        add(editorShortcutScope, "editor_action_enqueue", "加入任务队列", "Ctrl+Return");
        add(editorShortcutScope, "editor_action_validate_graph", "校验流程", "F6");
        add(editorShortcutScope, "editor_action_go_to_source", "定位源节点", "Ctrl+Home");
        add(editorShortcutScope, "editor_action_zoom_in", "放大画布", "Ctrl+=");
        add(editorShortcutScope, "editor_action_zoom_out", "缩小画布", "Ctrl+-");
        add(editorShortcutScope, "editor_action_toggle_grid", "显示网格", "Ctrl+G");
        add(editorShortcutScope, "editor_action_toggle_minimap", "显示小地图", "Ctrl+M");
        add(editorShortcutScope, "editor_action_toggle_node_library", "显示节点库", "Ctrl+1");
        add(editorShortcutScope, "editor_action_toggle_properties", "显示属性面板", "Ctrl+2");
        add(editorShortcutScope, "editor_action_toggle_ai_chat", "显示 AI 助手", "Ctrl+3");
        add(editorShortcutScope, "editor_action_fullscreen", "全屏", "F11");
        const auto labels = commands::GraphCommandStack::shortcutLabels();
        const auto canvas = commands::GraphCommandStack::defaultShortcutBindings();
        for (auto it = canvas.cbegin(); it != canvas.cend(); ++it)
            list.append({canvasPrefix + it.key(), labels.value(it.key()), editorShortcutScope, it.value()});
        return list;
    }();
    return items;
}

ShellShortcutBindings readShellShortcuts(QSettings& settings) {
    ShellShortcutBindings bindings;
    Owners owners;
    // Previously saved bindings win over defaults added by a newer version.
    // Corrupt entries never reset unrelated pages or other valid alternatives.
    for (bool stored : {true, false}) {
        for (const auto& item : shellShortcutDefinitions()) {
            if (bindings.contains(item.id)) continue;
            const auto key = storageKey(item.id);
            auto values = item.defaults;
            if (stored) {
                if (!settings.contains(key)) continue;
                const auto saved = settings.value(key).toStringList();
                if (item.id == "canvas.fit" && saved == QStringList{"F"}) continue;
                values.clear();
                for (const auto& value : saved) values.append(QKeySequence::fromString(value));
            }
            QList<QKeySequence> valid;
            for (const auto& value : values) {
                if (valid.size() == 5) break;
                if (reserved(item.route, value) || conflict(owners, item, value)) continue;
                valid.append(value);
                owners[value].append(&item);
            }
            if (!stored || values.isEmpty() || !valid.isEmpty()) bindings.insert(item.id, valid);
        }
    }
    return bindings;
}
ShellShortcutBindings readShellShortcuts() { QSettings settings; return readShellShortcuts(settings); }

QStringList shellShortcutErrors(const ShellShortcutBindings& bindings) {
    QStringList errors;
    Owners owners;
    const auto& definitions = shellShortcutDefinitions();
    for (const auto& item : definitions) {
        const auto sequences = bindings.value(item.id, item.defaults);
        const auto label = localize(item.label);
        if (sequences.size() > 5) errors.append(localize(QStringLiteral("%1 最多保留五个备选键。")).arg(label));
        for (const auto& key : sequences) {
            const auto text = key.toString(QKeySequence::NativeText);
            if (reserved(item.route, key)) {
                errors.append(localize(QStringLiteral("%1 的按键 %2 无效或已由菜单和系统保留。")).arg(label, text));
            } else if (const auto* other = conflict(owners, item, key)) {
                errors.append(localize(QStringLiteral("%1 同时分配给了「%2」和「%3」。"))
                    .arg(text, localize(other->label), label));
            } else owners[key].append(&item);
        }
    }
    for (auto it = bindings.cbegin(); it != bindings.cend(); ++it) {
        if (std::none_of(definitions.cbegin(), definitions.cend(), [&](const auto& item) { return item.id == it.key(); }))
            errors.append(QCoreApplication::translate("FppUi", "未知快捷键操作：%1").arg(it.key()));
    }
    return errors;
}

bool writeShellShortcuts(const ShellShortcutBindings& bindings, QStringList* errors) {
    QSettings settings;
    auto merged = readShellShortcuts(settings);
    merged.insert(bindings);
    auto problems = shellShortcutErrors(merged);
    if (problems.isEmpty()) {
        for (auto it = merged.cbegin(); it != merged.cend(); ++it) {
            QStringList values;
            for (const auto& key : it.value()) values.append(key.toString(QKeySequence::PortableText));
            settings.setValue(storageKey(it.key()), values);
        }
        settings.sync();
        if (settings.status() != QSettings::NoError)
            problems.append(localize(QStringLiteral("无法写入快捷键设置，请检查配置目录权限。")));
        else if (qApp) {
            qApp->setProperty(revisionKey, qApp->property(revisionKey).toULongLong() + 1);
            notifyEditorPreferencesChanged();
        }
    }
    if (errors) *errors = problems;
    return problems.isEmpty();
}

bool isTextInput(QWidget* widget) {
    for (; widget; widget = widget->parentWidget()) {
        if (qobject_cast<QLineEdit*>(widget) || qobject_cast<QPlainTextEdit*>(widget) ||
            qobject_cast<QTextEdit*>(widget) || qobject_cast<QAbstractSpinBox*>(widget) ||
            qobject_cast<QKeySequenceEdit*>(widget)) return true;
        if (auto* combo = qobject_cast<QComboBox*>(widget); combo && combo->isEditable()) return true;
    }
    return false;
}

ShellShortcutRouter::ShellShortcutRouter(QWidget* window, std::function<int()> route,
                                         std::function<bool(const QString&)> dispatch)
    : QObject(window), bindings_(readShellShortcuts()), window_(window), route_(std::move(route)), dispatch_(std::move(dispatch)) {
    if (qApp) qApp->installEventFilter(this);
}

bool ShellShortcutRouter::eventFilter(QObject* watched, QEvent* event) {
    if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
        static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == revisionKey)
        bindings_ = readShellShortcuts();
    if (!window_ || !route_ || !dispatch_ ||
        (event->type() != QEvent::ShortcutOverride && event->type() != QEvent::KeyPress)) return false;
    auto* target = qobject_cast<QWidget*>(watched);
    if (!target || target->window() != window_->window() || QApplication::activePopupWidget() ||
        QApplication::activeModalWidget()) return false;
    // Shortcut editors must be able to record the search binding itself.
    const auto recording = [](QWidget* widget) {
        for (; widget; widget = widget->parentWidget())
            if (qobject_cast<QKeySequenceEdit*>(widget)) return true;
        return false;
    };
    if (recording(target) || recording(QApplication::focusWidget())) return false;
    const bool textInput = isTextInput(target) || isTextInput(QApplication::focusWidget());
    auto* key = static_cast<QKeyEvent*>(event);
    if (key->isAutoRepeat() || key->key() == Qt::Key_unknown || key->key() == Qt::Key_Control ||
        key->key() == Qt::Key_Shift || key->key() == Qt::Key_Alt || key->key() == Qt::Key_Meta) return false;
    const QKeySequence pressed(key->keyCombination());
    const int scope = route_();
    for (const auto& item : shellShortcutDefinitions()) {
        if (!overlap(scope, item.route) || !bindings_.value(item.id).contains(pressed)) continue;
        const bool search = item.id == "home_search" || item.id == "extensionSearchField" || item.id == "settings_search";
        if (textInput && !search) continue;
        if (event->type() == QEvent::ShortcutOverride || dispatch_(item.id)) { key->accept(); return true; }
    }
    return false;
}
} // namespace ffmpegpp::app
