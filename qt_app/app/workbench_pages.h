#pragma once

#include <QWidget>
#include <QString>
#include <QHash>
#include <functional>

namespace ffmpegpp::app {

class EditorWorkspace;
class TaskQueue;

void applySavedMotionPreference();
QWidget* createConfigurationPage(EditorWorkspace* editor, QWidget* parent,
                                 std::function<void()> openEditor,
                                 std::function<void()> returnToProject = {});
QWidget* createSettingsPage(EditorWorkspace* editor, QWidget* parent, TaskQueue* queue = nullptr);
QWidget* createLogPage(EditorWorkspace* editor, QWidget* parent,
                       std::function<void()> openSettings);
// Pure built-in page vocabulary shared with the application translator.
[[nodiscard]] const QHash<QString, QString>& shellTranslations();

// Call only after a JSON graph document was successfully opened or saved.
// Keeps at most 12 canonical local paths; it never opens a document.
void recordRecentDocument(const QString& path);

} // namespace ffmpegpp::app
