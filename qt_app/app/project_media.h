#pragma once

#include <QStringList>
#include <Qt>
#include <functional>

class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;
class TaskQueue;

namespace project_media {
// Stable list item roles. Selection is represented by the item check state.
inline constexpr int pathRole = Qt::UserRole;
inline constexpr int stateRole = Qt::UserRole + 1; // pending / ready / failed
inline constexpr int metadataRole = Qt::UserRole + 2; // probe data as JSON bytes
inline constexpr auto itemsKey = "project/mediaItems";
inline constexpr auto draftKey = "project/mediaDraft";
} // namespace project_media

// The four named QActions belong to the returned page and have no shortcuts;
// the shell routes project_select_all/project_search/project_clear_all/queue_add_all.
// openEditor owns quick-mode routing; the page binds the source before calling it.
[[nodiscard]] QWidget* createProjectMediaPage(
    EditorWorkspace* editor, QWidget* parent, std::function<void()> openEditor,
    std::function<void(const QStringList&)> enqueueFiles);

// Project routes use independent, persisted graphs. Applying a template in the
// library edits the current media graph; opening the library does not apply it.
[[nodiscard]] QWidget* createProjectWorkflowPage(
    EditorWorkspace* editor, QWidget* parent, std::function<void()> openEditor,
    TaskQueue* queue, std::function<void()> openLibrary,
    std::function<void()> openQuickEditor = {});

// Synchronously commit the current project-media graph before queue admission.
// Ordinary editor documents have no media snapshot and are unaffected.
[[nodiscard]] bool saveProjectMediaGraph(EditorWorkspace* editor, QString* error = nullptr);

// Nonempty if the active project graph has not been durably saved for a
// probed, unchanged source. Ordinary documents need no media snapshot.
[[nodiscard]] QString projectMediaQueueError(EditorWorkspace* editor);

// GUI-thread import entry shared by the file picker and local file drops.
// Returns the number of new records; unsupported, missing and duplicate files
// are ignored. Existing failed records can be retried using the page button.
int importProjectMediaFiles(QWidget* page, const QStringList& paths);

} // namespace ffmpegpp::app
