#pragma once

#include "commands.hpp"
#include "appearance.h"

class QSettings;
class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;

struct EditorPreferences {
    bool autosaveEnabled = true;
    // 0 selects the editor's default debounce. Explicit positive intervals
    // retain their existing on-disk unit (whole seconds).
    static constexpr int automaticInterval = 0;
    int autosaveIntervalSec = automaticInterval;
    theme::Mode canvasBackground = theme::Mode::gray;
    bool showGrid = true;
    QString gridStyle = QStringLiteral("lines");
    bool showMinimap = false;
    bool snapToGrid = true;
    Qt::MouseButton panButton = Qt::RightButton;
    QString gateStandard = QStringLiteral("ansi");
    QString elementLayout = QStringLiteral("traditional");
    commands::GraphCommandStack::ShortcutBindings shortcuts = commands::GraphCommandStack::defaultShortcutBindings();
};

[[nodiscard]] EditorPreferences readEditorPreferences(QSettings& settings, QStringList* warnings = nullptr);
[[nodiscard]] EditorPreferences readEditorPreferences();
[[nodiscard]] QStringList editorPreferenceErrors(const EditorPreferences& preferences);
bool writeEditorPreferences(QSettings& settings, const EditorPreferences& preferences, QStringList* errors = nullptr);
// Reapply persisted canvas and interaction preferences after a settings-page change.
void notifyEditorPreferencesChanged();

// Editor appearance and behavior are independent of the application theme.
void applyEditorPreferences(EditorWorkspace* workspace, const EditorPreferences& preferences);
void reloadEditorPreferences(EditorWorkspace* workspace);
// Return the best matching group score, or -1 when no group matches.
int filterEditorPreferences(QWidget* panel, const QString& query);
[[nodiscard]] QWidget* createEditorPreferencesPanel(EditorWorkspace* workspace, QWidget* parent = nullptr);

} // namespace ffmpegpp::app
