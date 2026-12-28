#pragma once

#include "backend_client.h"
#include "model.hpp"
#include "runtime_settings.h"

#include <QDateTime>
#include <QObject>
#include <QStringList>
#include <QVector>
#include <memory>

class QSettings;
class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;

namespace task_keys {
inline constexpr auto maxConcurrentTasks = "tasks/max_concurrent_tasks";
inline constexpr auto enableSystemNotification = "tasks/enable_system_notification";
}

struct TaskSettings {
    int maxConcurrentTasks = 1; // 0 = automatic (desktop: 4), otherwise 1..8.
    bool enableSystemNotification = false;
    [[nodiscard]] bool operator==(const TaskSettings&) const = default;
};
[[nodiscard]] TaskSettings loadTaskSettings();
[[nodiscard]] TaskSettings loadTaskSettings(QSettings&);
[[nodiscard]] bool saveTaskSettings(const TaskSettings&, QString* error = nullptr);
[[nodiscard]] bool saveTaskSettings(const TaskSettings&, QSettings&, QString* error = nullptr);
[[nodiscard]] int effectiveTaskConcurrency(int requested) noexcept;

// uncertain means the native backend did not confirm the request terminal.
// It remains live until a new backend session proves the prior request quiescent.
enum class TaskStatus { pending, running, cancelling, completed, failed, cancelled, uncertain };
[[nodiscard]] QString taskStatusText(TaskStatus);

struct TaskStep {
    QString action; // Native action, _file_copy, _image_filter, or _ffmpeg (separate argv, never a shell).
    model::Json params = model::Json::object();
    QString nodeId;
};
struct TaskPlan {
    QString inputPath;
    QString outputPath;
    QString label;
    QVector<TaskStep> steps;
    RuntimeSettings runtime; // Frozen at enqueue so pending tasks retain their paths.
    model::Json sourceGraph; // Recompile persisted plans; never trust stored action/argv.
    QString outputNodeId;
};
struct TaskCompileResult {
    QVector<TaskPlan> plans;
    QStringList errors;
    [[nodiscard]] bool ok() const noexcept { return errors.isEmpty() && !plans.isEmpty(); }
};
// Pure compilation: validates the actual graph, rejects unsupported semantics,
// preserves output branches, and uses runtimeOutputPath. {task_temp} is replaced
// with a private QTemporaryDir under runtime.intermediateDir at execution time.
[[nodiscard]] TaskCompileResult compileTaskGraph(const model::PipelineGraph&, const QString& inputPath,
                                                const RuntimeSettings&);

struct QueueTask {
    QString id;
    TaskPlan plan;
    TaskStatus status = TaskStatus::pending;
    QString error;
    QString activeRequestId;
    QString activeStage; // Transient worker detail; intentionally not persisted.
    int completedSteps = 0;
    qint64 outputBytes = 0;
    QDateTime createdAt;
    QDateTime finishedAt;
    bool executable = true; // Legacy history without a graph remains display-only.
};

struct TaskBatchResult {
    QStringList succeededIds;
    QStringList skippedIds;
    QStringList failedIds;
    QString error;
};

// GUI-thread service. Workers own value snapshots and shared cancellation state;
// destruction requests precise cancellation and never shuts down the shared ABI.
class TaskQueue final : public QObject {
    Q_OBJECT
    Q_PROPERTY(int activeCount READ activeCount NOTIFY tasksChanged)
    Q_PROPERTY(bool paused READ isPaused NOTIFY tasksChanged)
    Q_PROPERTY(int concurrencyLimit READ concurrencyLimit NOTIFY settingsChanged)
public:
    explicit TaskQueue(EditorWorkspace*, QObject* parent = nullptr);
    explicit TaskQueue(std::shared_ptr<backend::CAbiBackend>, QString historyPath = {}, QObject* parent = nullptr);
    ~TaskQueue() override;
    [[nodiscard]] const QVector<QueueTask>& tasks() const noexcept;
    [[nodiscard]] TaskSettings settings() const noexcept;
    [[nodiscard]] int activeCount() const noexcept;
    [[nodiscard]] int concurrencyLimit() const noexcept;
    [[nodiscard]] bool isScheduling() const noexcept;
    [[nodiscard]] bool isPaused() const noexcept;
    [[nodiscard]] QString lastError() const;
    [[nodiscard]] QString historyPath() const;
    [[nodiscard]] std::shared_ptr<backend::CAbiBackend> runtimeBackend() const;
    bool setSettings(const TaskSettings&, QString* error = nullptr);
    [[nodiscard]] QStringList enqueueCurrentSource(EditorWorkspace*, QString* error = nullptr);
    [[nodiscard]] QStringList enqueueGraph(const model::PipelineGraph&, const QString& inputPath, QString* error = nullptr);
    [[nodiscard]] bool canStartTask(const QueueTask&) const;
    void startTasks(const QStringList& ids);
    bool cancelTask(const QString& id);
    bool retryTask(const QString& id);
    bool removeTask(const QString& id); // Live tasks must settle before removal.
    [[nodiscard]] TaskBatchResult cancelTasks(const QStringList& ids);
    [[nodiscard]] TaskBatchResult retryTasks(const QStringList& ids);
    [[nodiscard]] TaskBatchResult removeTasks(const QStringList& ids);
    void clearFinished();
    bool saveHistory(QString* error = nullptr);
    // Tests can disable actual presentation while still observing the request.
    // Also useful for a host which supplies its own notification presenter.
    void setSystemNotificationPresentationEnabled(bool enabled);
    [[nodiscard]] static bool systemNotificationAvailable();
public slots:
    void startAll();
    // Keep the active batch and intermediate files. In-flight steps can finish
    // and publish final outputs. Only resume the requested batch on continuation.
    void pauseScheduling();
    void resumeScheduling();
    void stopAll(); // Cancels this queue only; never sends an unscoped ABI cancel.
signals:
    void tasksChanged();
    void settingsChanged();
    void message(const QString&);
    void taskFinished(const QString& id, ffmpegpp::app::TaskStatus status);
    void notificationRequested(const QString& title, const QString& body, bool success);
    // Submission is observable; true does not prove the desktop displayed it.
    void notificationDelivery(const QString& taskId, bool submitted, const QString& reason);
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
    void schedule();
    void notifyFinished(const QueueTask&);
};

QWidget* createTaskSettingsPanel(TaskQueue*, QWidget* parent = nullptr);
QWidget* createTaskQueuePage(TaskQueue*, EditorWorkspace*, QWidget* parent = nullptr);
} // namespace ffmpegpp::app
Q_DECLARE_METATYPE(ffmpegpp::app::TaskStatus)
