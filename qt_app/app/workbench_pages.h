#pragma once

#include <QWidget>
#include <QStringList>
#include <QString>
#include <QHash>
#include <functional>
#include <utility>
#include <vector>

namespace ffmpegpp::model { class PipelineGraph; }

namespace ffmpegpp::app {

class EditorWorkspace;
class TaskQueue;

void applySavedMotionPreference();
// Read-only access to the configuration library's reusable graph templates.
[[nodiscard]] std::vector<std::pair<QString, QString>> reusableGraphTemplateNames();
[[nodiscard]] bool readReusableGraphTemplate(const QString& id, QString* name,
                                            model::PipelineGraph* graph, QString* error = nullptr);
QWidget* createConfigurationPage(EditorWorkspace* editor, QWidget* parent,
                                 std::function<void()> openEditor,
                                 std::function<void()> returnToProject = {});
QWidget* createSettingsPage(EditorWorkspace* editor, QWidget* parent, TaskQueue* queue = nullptr);
// Select a settings result after filtering, including a nested card or control.
void locateSettingsSearchResult(QWidget* page, const QString& panelId);
QWidget* createLogPage(EditorWorkspace* editor, QWidget* parent,
                       std::function<void()> openSettings);
// Pure built-in page vocabulary shared with the application translator.
[[nodiscard]] const QHash<QString, QString>& shellTranslations();

[[nodiscard]] QStringList recentGraphPaths();
// Call only after a JSON graph document was successfully opened or saved.
// Keeps at most 12 canonical local paths; it never opens a document.
void recordRecentDocument(const QString& path);

} // namespace ffmpegpp::app
