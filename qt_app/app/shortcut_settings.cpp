#include "shell_shortcuts.h"
#include "general_settings.h"
#include "icons.h"
#include "settings_search.h"

#include <QComboBox>
#include <QFrame>
#include <QKeySequenceEdit>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QSignalBlocker>
#include <QShowEvent>
#include <QToolButton>
#include <QVBoxLayout>

namespace ffmpegpp::app {
namespace {
// Keep edits across page switches. Only the visible group needs capture widgets.
class ShortcutPanel final : public QFrame {
public:
    explicit ShortcutPanel(QWidget* parent) : QFrame(parent), saved_(readShellShortcuts()), draft_(saved_) {
        setObjectName("settings_shell_shortcuts");
        setProperty("role", "surface");
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(18, 16, 18, 16);
        layout->setSpacing(10);
        auto* header = new QHBoxLayout;
        auto* title = new QLabel(QStringLiteral("按页面设置快捷键"), this);
        title->setObjectName("panel_heading");
        title->setWordWrap(true);
        header->addWidget(title, 1);
        auto* reset = new QPushButton(QStringLiteral("重置本页"), this);
        reset->setObjectName("shell_shortcuts_reset");
        header->addWidget(reset);
        save_ = new QPushButton(QStringLiteral("保存更改"), this);
        save_->setObjectName("shell_shortcuts_save");
        save_->setProperty("role", "primary");
        save_->setEnabled(false);
        header->addWidget(save_);
        layout->addLayout(header);

        auto* controls = new QHBoxLayout;
        scope_ = new QComboBox(this);
        scope_->setObjectName("shortcut_scope");
        scope_->setSizeAdjustPolicy(QComboBox::AdjustToContents);
        scope_->setAccessibleName(QStringLiteral("快捷键作用页面"));
        scope_->setProperty(general_settings::translationItemsProperty, true);
        for (const auto& [id, name] : QList<QPair<int, QString>>{
                 {7, QStringLiteral("主界面")}, {editorShortcutScope, QStringLiteral("节点编辑器")},
                 {0, QStringLiteral("任务")}, {1, QStringLiteral("队列")}, {2, QStringLiteral("配置库")},
                 {4, QStringLiteral("快速配置")}, {5, QStringLiteral("插件")}, {6, QStringLiteral("日志")},
                 {settingsShortcutScope, QStringLiteral("设置")}, {-1, QStringLiteral("工作台导航")}})
            scope_->addItem(name, id);
        controls->addWidget(scope_);
        filter_ = new QLineEdit(this);
        filter_->setObjectName("shortcut_filter");
        filter_->addAction(theme::icon(theme::Icon::Search), QLineEdit::LeadingPosition);
        filter_->setAccessibleName(QStringLiteral("搜索操作或按键"));
        filter_->setPlaceholderText(filter_->accessibleName());
        filter_->setClearButtonEnabled(true);
        controls->addWidget(filter_, 1);
        layout->addLayout(controls);
        status_ = new QLabel(this);
        status_->setObjectName("shell_shortcuts_status");
        status_->setWordWrap(true);
        status_->setTextFormat(Qt::PlainText);
        status_->setProperty("role", "muted");
        layout->addWidget(status_);
        connect(scope_, &QComboBox::currentIndexChanged, this, [this] {
            const QSignalBlocker block(filter_);
            filter_->clear();
            populate();
        });
        connect(filter_, &QLineEdit::textChanged, this, [this] { filterRows(); });
        connect(reset, &QPushButton::clicked, this, [this] {
            for (const auto& item : shellShortcutDefinitions())
                if (item.route == currentScope()) draft_[item.id] = item.defaults;
            populate();
        });
        connect(save_, &QPushButton::clicked, this, [this] {
            QStringList errors;
            ShellShortcutBindings changes;
            for (auto it = draft_.cbegin(); it != draft_.cend(); ++it)
                if (it.value() != saved_.value(it.key())) changes.insert(it.key(), it.value());
            if (!writeShellShortcuts(changes, &errors)) {
                status_->setText(errors.join(QLatin1Char('\n')));
                return;
            }
            saved_ = draft_ = readShellShortcuts();
            updateStatus();
            status_->setText(localize(QStringLiteral("快捷键已保存并立即生效。")));
        });
        populate();
    }
protected:
    void showEvent(QShowEvent* event) override {
        QFrame::showEvent(event);
        // The embedded and standalone settings pages can both be open.
        // Retain unfinished changes while picking up other saved bindings.
        const auto current = readShellShortcuts();
        if (current == saved_) return;
        for (auto it = draft_.begin(); it != draft_.end(); ++it)
            if (it.value() == saved_.value(it.key())) it.value() = current.value(it.key());
        saved_ = current;
        populate();
    }
private:
    int currentScope() const { return scope_->currentData().toInt(); }
    void updateStatus() {
        const bool pending = saved_ != draft_;
        setProperty("settingsPendingChanges", pending);
        const auto errors = pending ? shellShortcutErrors(draft_) : QStringList{};
        save_->setEnabled(pending && errors.isEmpty());
        status_->setText(errors.isEmpty() ? localize(currentScope() == -1
            ? QStringLiteral("工作台各页共用导航键。独立的编辑器和设置窗口可复用这些按键。")
            : QStringLiteral("点击键位后按下组合键，清空可停用。不同页面可使用相同的键位。")) : errors.join(QLatin1Char('\n')));
    }
    void populate() {
        // The settings page owns the only scroll area, even for the long editor list.
        delete rows_;
        auto* rows = rows_ = new QWidget(this);
        rows->setObjectName("shortcut_list");
        auto* layout = new QVBoxLayout(rows);
        layout->setContentsMargins(0, 0, 0, 0);
        layout->setSpacing(6);
        for (const auto& item : shellShortcutDefinitions()) {
            if (item.route != currentScope()) continue;
            auto* row = new QWidget(rows);
            row->setProperty("commandId", item.id);
            auto* line = new QHBoxLayout(row);
            line->setContentsMargins(0, 0, 0, 0);
            auto* label = new QLabel(item.label, row);
            label->setWordWrap(true);
            label->setMinimumWidth(0);
            label->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
            line->addWidget(label, 1);
            auto* capture = new QKeySequenceEdit(row);
            capture->setObjectName(QStringLiteral("shortcut_") + item.id);
            capture->setMinimumWidth(136);
            capture->setMaximumWidth(220);
            capture->setMaximumSequenceLength(1);
            capture->setClearButtonEnabled(true);
            capture->setAccessibleName(item.label);
            label->setBuddy(capture);
            const auto values = draft_.value(item.id);
            capture->setKeySequence(values.value(0));
            line->addWidget(capture, 1);
            auto* restore = new QToolButton(row);
            restore->setObjectName(QStringLiteral("shortcut_reset_") + item.id);
            restore->setIcon(theme::icon(theme::Icon::Undo));
            restore->setAccessibleName(QStringLiteral("恢复默认快捷键"));
            restore->setToolTip(localize(QStringLiteral("恢复默认快捷键")) + "  " + item.defaults.value(0).toString(QKeySequence::NativeText));
            line->addWidget(restore);
            const auto display = [this, item, restore, label] {
                const auto keys = draft_.value(item.id);
                restore->setEnabled(keys != item.defaults);
                QStringList alternatives;
                for (qsizetype i = 1; i < keys.size(); ++i) alternatives << keys.at(i).toString(QKeySequence::NativeText);
                label->setText(localize(item.label) + (alternatives.isEmpty() ? QString{} : "  ·  " + alternatives.join(" / ")));
            };
            display();
            connect(capture, &QKeySequenceEdit::keySequenceChanged, this, [this, id = item.id, display](const QKeySequence& key) {
                draft_[id] = key.isEmpty() ? QList<QKeySequence>{} : QList<QKeySequence>{key};
                display();
                updateStatus();
            });
            connect(restore, &QToolButton::clicked, this, [this, item, capture, display] {
                const QSignalBlocker block(capture);
                draft_[item.id] = item.defaults;
                capture->setKeySequence(item.defaults.value(0));
                display();
                updateStatus();
            });
            layout->addWidget(row);
        }
        empty_ = new QLabel(QStringLiteral("没有匹配的操作"), rows);
        empty_->setAlignment(Qt::AlignCenter);
        layout->addWidget(empty_);
        translateWidgetTree(rows);
        this->layout()->addWidget(rows);
        filterRows();
        updateStatus();
    }
    void filterRows() {
        int count = 0;
        for (auto* row : rows_->findChildren<QWidget*>(QString(), Qt::FindDirectChildrenOnly)) {
            const auto id = row->property("commandId").toString();
            if (id.isEmpty()) continue;
            QString haystack = row->findChild<QLabel*>()->text();
            for (const auto& key : draft_.value(id)) haystack += ' ' + key.toString(QKeySequence::NativeText);
            const bool matches = settingsSearchMatches(haystack, filter_->text());
            row->setVisible(matches);
            if (matches) ++count;
        }
        empty_->setVisible(count == 0);
    }
    QComboBox* scope_;
    QLineEdit* filter_;
    QWidget* rows_ = nullptr;
    QLabel* status_;
    QLabel* empty_;
    QPushButton* save_;
    ShellShortcutBindings saved_, draft_;
};
} // namespace
QWidget* createShellShortcutSettingsPanel(QWidget* parent) { return new ShortcutPanel(parent); }
} // namespace ffmpegpp::app
