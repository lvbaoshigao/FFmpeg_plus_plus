#pragma once

#include "commands.hpp"
#include <QObject>
#include <QPointer>
#include <functional>

class QWidget;
class QSettings;

namespace ffmpegpp::app {
inline constexpr int editorShortcutScope = 8;
inline constexpr int settingsShortcutScope = 3;
struct ShellShortcutDefinition {
    QString id;
    QString label;
    int route; // -1 is available throughout the main window.
    QList<QKeySequence> defaults;
};
using ShellShortcutBindings = commands::GraphCommandStack::ShortcutBindings;
[[nodiscard]] const QList<ShellShortcutDefinition>& shellShortcutDefinitions();
[[nodiscard]] ShellShortcutBindings readShellShortcuts(QSettings&);
[[nodiscard]] ShellShortcutBindings readShellShortcuts();
[[nodiscard]] QStringList shellShortcutErrors(const ShellShortcutBindings&);
[[nodiscard]] bool writeShellShortcuts(const ShellShortcutBindings&, QStringList* errors = nullptr);
[[nodiscard]] QWidget* createShellShortcutSettingsPanel(QWidget* parent);

[[nodiscard]] bool isTextInput(QWidget* widget);

class ShellShortcutRouter final : public QObject {
public:
    ShellShortcutRouter(QWidget* window, std::function<int()> route,
                        std::function<bool(const QString&)> dispatch);
protected:
    bool eventFilter(QObject*, QEvent*) override;
private:
    ShellShortcutBindings bindings_;
    QPointer<QWidget> window_;
    std::function<int()> route_;
    std::function<bool(const QString&)> dispatch_;
};
} // namespace ffmpegpp::app
