#include "shell_shortcuts.h"

#include <QAbstractSpinBox>
#include <QApplication>
#include <QComboBox>
#include <QFrame>
#include <QKeyEvent>
#include <QKeySequenceEdit>
#include <QLabel>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QSettings>
#include <QTextEdit>
#include <QVBoxLayout>
#include <utility>

namespace ffmpegpp::app {
namespace {
constexpr auto revisionKey = "ffmpegppShellShortcutsRevision";
QString storageKey(const QString& id) { return QStringLiteral("shortcuts/") + id; }

bool overlaps(const QKeySequence& left, const QKeySequence& right) {
    return !left.isEmpty() && !right.isEmpty() &&
        (left.matches(right) != QKeySequence::NoMatch || right.matches(left) != QKeySequence::NoMatch);
}
ShellShortcutBindings defaults() {
    ShellShortcutBindings bindings;
    for (const auto& item : shellShortcutDefinitions()) bindings.insert(item.id, item.defaults);
    return bindings;
}
QStringList structuralErrors(const ShellShortcutBindings& bindings) {
    QStringList errors;
    const auto& definitions = shellShortcutDefinitions();
    for (const auto& item : definitions) {
        const auto sequences = bindings.value(item.id, item.defaults);
        if (sequences.size() > 5) errors.append(QStringLiteral("%1：最多保留五个备选快捷键。").arg(item.label));
        for (const auto& sequence : sequences) {
            if (sequence.isEmpty() || sequence.count() != 1 || sequence[0].key() == Qt::Key_unknown) {
                errors.append(QStringLiteral("%1：请输入一个完整组合键，或清空以停用。").arg(item.label));
                continue;
            }
            for (const auto key : {QKeySequence::New, QKeySequence::Open, QKeySequence::Save,
                                   QKeySequence::SaveAs, QKeySequence::FullScreen}) {
                for (const auto& reserved : QKeySequence::keyBindings(key)) {
                    // Flutter uses Ctrl+Shift+S for the queue; the router gives it
                    // precedence over Save As only while the queue is active.
                    const bool queueDefault = item.id == QStringLiteral("queue_start_all") &&
                        item.defaults.contains(sequence) && key == QKeySequence::SaveAs;
                    if (!queueDefault && overlaps(sequence, reserved))
                        errors.append(QStringLiteral("%1：与窗口操作冲突：%2").arg(item.label, sequence.toString()));
                }
            }
        }
    }
    for (qsizetype left = 0; left < definitions.size(); ++left) {
        const auto& a = definitions[left];
        for (qsizetype right = left + 1; right < definitions.size(); ++right) {
            const auto& b = definitions[right];
            if (a.route != -1 && b.route != -1 && a.route != b.route) continue;
            for (const auto& first : bindings.value(a.id, a.defaults))
                for (const auto& second : bindings.value(b.id, b.defaults))
                    if (overlaps(first, second)) errors.append(QStringLiteral("%1 与 %2 的快捷键冲突。").arg(a.label, b.label));
        }
    }
    for (auto it = bindings.cbegin(); it != bindings.cend(); ++it) {
        bool known = false;
        for (const auto& definition : definitions) known = known || definition.id == it.key();
        if (!known) errors.append(QStringLiteral("未知快捷键操作：%1").arg(it.key()));
    }
    return errors;
}
bool textInputFocused() {
    for (auto* widget = QApplication::focusWidget(); widget; widget = widget->parentWidget()) {
        if (qobject_cast<QLineEdit*>(widget) || qobject_cast<QPlainTextEdit*>(widget) ||
            qobject_cast<QTextEdit*>(widget) || qobject_cast<QAbstractSpinBox*>(widget) ||
            qobject_cast<QKeySequenceEdit*>(widget)) return true;
        if (auto* combo = qobject_cast<QComboBox*>(widget); combo && combo->isEditable()) return true;
    }
    return false;
}

class ShortcutPanel final : public QFrame {
public:
    explicit ShortcutPanel(QWidget* parent) : QFrame(parent) {
        setObjectName(QStringLiteral("settings_shell_shortcuts"));
        setProperty("role", QStringLiteral("surface"));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(20, 20, 20, 20);
        auto* heading = new QLabel(tr("导航、项目与队列快捷键"), this);
        heading->setObjectName(QStringLiteral("panel_heading"));
        heading->setWordWrap(true);
        layout->addWidget(heading);
        auto* description = new QLabel(tr("在相应页面使用；文本框和弹窗优先处理键盘输入。清空可停用该操作。"), this);
        description->setWordWrap(true);
        layout->addWidget(description);
        const auto current = readShellShortcuts();
        for (const auto& definition : shellShortcutDefinitions()) {
            auto* label = new QLabel(definition.label, this);
            label->setWordWrap(true);
            auto* capture = new QKeySequenceEdit(this);
            capture->setMaximumSequenceLength(1);
            capture->setClearButtonEnabled(true);
            capture->setObjectName(QStringLiteral("shortcut_") + definition.id);
            capture->setAccessibleName(definition.label);
            label->setBuddy(capture);
            const auto values = current.value(definition.id);
            capture->setKeySequence(values.isEmpty() ? QKeySequence{} : values.first());
            captures_.insert(definition.id, capture);
            layout->addWidget(label);
            layout->addWidget(capture);
        }
        status_ = new QLabel(this);
        status_->setObjectName(QStringLiteral("shell_shortcuts_status"));
        status_->setWordWrap(true);
        status_->setTextFormat(Qt::PlainText);
        layout->addWidget(status_);
        auto* save = new QPushButton(tr("保存全局快捷键"), this);
        save->setObjectName(QStringLiteral("shell_shortcuts_save"));
        auto* reset = new QPushButton(tr("恢复默认快捷键"), this);
        reset->setObjectName(QStringLiteral("shell_shortcuts_reset"));
        layout->addWidget(save);
        layout->addWidget(reset);
        connect(save, &QPushButton::clicked, this, [this] {
            ShellShortcutBindings proposed;
            for (auto it = captures_.cbegin(); it != captures_.cend(); ++it) {
                const auto sequence = it.value()->keySequence();
                proposed.insert(it.key(), sequence.isEmpty() ? QList<QKeySequence>{} : QList<QKeySequence>{sequence});
            }
            QStringList errors;
            if (writeShellShortcuts(proposed, &errors)) {
                status_->setText(tr("快捷键已保存并立即生效。"));
                setProperty("settingsPendingChanges", false);
            } else {
                status_->setText(errors.join(QLatin1Char('\n')));
                status_->setFocus(Qt::OtherFocusReason);
            }
        });
        connect(reset, &QPushButton::clicked, this, [this] {
            for (const auto& definition : shellShortcutDefinitions())
                captures_.value(definition.id)->setKeySequence(definition.defaults.isEmpty() ? QKeySequence{} : definition.defaults.first());
            setProperty("settingsPendingChanges", true);
            status_->setText(tr("默认值已填入，保存后生效。"));
        });
        for (auto* capture : captures_) connect(capture, &QKeySequenceEdit::keySequenceChanged, this, [this] {
            setProperty("settingsPendingChanges", true);
        });
    }
private:
    QMap<QString, QKeySequenceEdit*> captures_;
    QLabel* status_ = nullptr;
};
} // namespace

const QList<ShellShortcutDefinition>& shellShortcutDefinitions() {
    static const QList<ShellShortcutDefinition> items{
        {QStringLiteral("nav_projects"), QStringLiteral("转到项目"), -1, {QKeySequence(QStringLiteral("Ctrl+1"))}},
        {QStringLiteral("nav_queue"), QStringLiteral("转到队列"), -1, {QKeySequence(QStringLiteral("Ctrl+2"))}},
        {QStringLiteral("nav_configurations"), QStringLiteral("转到配置库"), -1, {QKeySequence(QStringLiteral("Ctrl+3"))}},
        {QStringLiteral("nav_settings"), QStringLiteral("转到设置"), -1, {QKeySequence(QStringLiteral("Ctrl+4"))}},
        {QStringLiteral("nav_editor"), QStringLiteral("转到编辑器"), -1, {QKeySequence(QStringLiteral("Ctrl+5"))}},
        {QStringLiteral("nav_logs"), QStringLiteral("转到日志"), -1, {QKeySequence(QStringLiteral("Ctrl+6"))}},
        {QStringLiteral("project_select_all"), QStringLiteral("全选项目"), 0, {QKeySequence(QStringLiteral("Ctrl+A"))}},
        {QStringLiteral("project_search"), QStringLiteral("搜索项目"), 0, {QKeySequence(QStringLiteral("Ctrl+F"))}},
        {QStringLiteral("project_clear_all"), QStringLiteral("移除所有项目"), 0, {QKeySequence(QStringLiteral("Ctrl+Shift+Delete"))}},
        {QStringLiteral("queue_add_all"), QStringLiteral("将已解析项目加入队列"), 0, {QKeySequence(QStringLiteral("Ctrl+Shift+A"))}},
        {QStringLiteral("queue_start_all"), QStringLiteral("开始所有待处理任务"), 1, {QKeySequence(QStringLiteral("Ctrl+Shift+S"))}},
        {QStringLiteral("queue_stop_all"), QStringLiteral("停止所有任务"), 1, {QKeySequence(QStringLiteral("Ctrl+Shift+X"))}},
    };
    return items;
}
ShellShortcutBindings readShellShortcuts(QSettings& settings) {
    auto bindings = defaults();
    for (auto it = bindings.begin(); it != bindings.end(); ++it) {
        if (!settings.contains(storageKey(it.key()))) continue;
        QList<QKeySequence> values;
        for (const auto& value : settings.value(storageKey(it.key())).toStringList())
            values.append(QKeySequence::fromString(value, QKeySequence::PortableText));
        it.value() = std::move(values);
    }
    return structuralErrors(bindings).isEmpty() ? bindings : defaults();
}
ShellShortcutBindings readShellShortcuts() { QSettings settings; return readShellShortcuts(settings); }
QStringList shellShortcutErrors(const ShellShortcutBindings& bindings) {
    auto errors = structuralErrors(bindings);
    QSettings settings;
    auto canvas = commands::GraphCommandStack::defaultShortcutBindings();
    for (auto it = canvas.begin(); it != canvas.end(); ++it) {
        const auto key = QStringLiteral("editor/shortcuts/") + it.key();
        if (!settings.contains(key)) continue;
        QList<QKeySequence> values;
        for (const auto& value : settings.value(key).toStringList()) values.append(QKeySequence::fromString(value, QKeySequence::PortableText));
        it.value() = std::move(values);
    }
    for (const auto& definition : shellShortcutDefinitions()) {
        if (definition.route != -1) continue;
        for (const auto& sequence : bindings.value(definition.id, definition.defaults))
            for (auto it = canvas.cbegin(); it != canvas.cend(); ++it)
                for (const auto& other : it.value()) if (overlaps(sequence, other))
                    errors.append(QStringLiteral("%1 与画布操作 %2 冲突。").arg(definition.label, it.key()));
    }
    return errors;
}
bool writeShellShortcuts(const ShellShortcutBindings& bindings, QStringList* errors) {
    auto problems = shellShortcutErrors(bindings);
    if (problems.isEmpty()) {
        QSettings settings;
        for (const auto& definition : shellShortcutDefinitions()) {
            QStringList values;
            for (const auto& sequence : bindings.value(definition.id, definition.defaults)) values.append(sequence.toString(QKeySequence::PortableText));
            settings.setValue(storageKey(definition.id), values);
        }
        settings.sync();
        if (settings.status() != QSettings::NoError) problems.append(QStringLiteral("无法写入快捷键设置，请检查配置目录权限。"));
        else if (qApp) qApp->setProperty(revisionKey, qApp->property(revisionKey).toULongLong() + 1);
    }
    if (errors) *errors = problems;
    return problems.isEmpty();
}
QWidget* createShellShortcutSettingsPanel(QWidget* parent) { return new ShortcutPanel(parent); }

ShellShortcutRouter::ShellShortcutRouter(QWidget* window, std::function<int()> route,
                                         std::function<bool(const QString&)> dispatch)
    : QObject(window), window_(window), route_(std::move(route)), dispatch_(std::move(dispatch)) {
    if (qApp) qApp->installEventFilter(this);
}
bool ShellShortcutRouter::eventFilter(QObject* watched, QEvent* event) {
    if (!window_ || !route_ || !dispatch_ ||
        (event->type() != QEvent::ShortcutOverride && event->type() != QEvent::KeyPress)) return false;
    auto* target = qobject_cast<QWidget*>(watched);
    if (!target || target->window() != window_->window() || QApplication::activePopupWidget() ||
        QApplication::activeModalWidget() || textInputFocused()) return false;
    auto* key = static_cast<QKeyEvent*>(event);
    if (key->isAutoRepeat() || key->key() == Qt::Key_unknown || key->key() == Qt::Key_Control ||
        key->key() == Qt::Key_Shift || key->key() == Qt::Key_Alt || key->key() == Qt::Key_Meta) return false;
    const QKeySequence pressed(key->keyCombination());
    const auto current = readShellShortcuts();
    for (const auto& definition : shellShortcutDefinitions()) {
        if (definition.route != -1 && definition.route != route_()) continue;
        if (!current.value(definition.id).contains(pressed)) continue;
        if (event->type() == QEvent::ShortcutOverride) { key->accept(); return true; }
        if (dispatch_(definition.id)) { key->accept(); return true; }
    }
    return false;
}
} // namespace ffmpegpp::app
