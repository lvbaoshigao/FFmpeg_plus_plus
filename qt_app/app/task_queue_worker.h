#pragma once
#include "task_queue.h"
#include <atomic>
#include <condition_variable>
#include <functional>
#include <mutex>

class QThreadPool;

namespace ffmpegpp::app::task_detail {
// Outlives individual queues so their destruction never joins active workers.
[[nodiscard]] QThreadPool& workerPool();
struct RunState {
    std::atomic_bool cancelled {false};
    std::atomic_int completed {0};
    std::mutex mutex;
    QString requestId;
    QString stage;
    std::shared_ptr<RuntimeRequestContext> context;
    void cancel() noexcept;
    void setPaused(bool paused);
    [[nodiscard]] std::shared_ptr<RuntimeRequestContext> beginStep(const QString& id, const QString& action);
private:
    bool paused_ = false;
    std::condition_variable resumed_;
};
struct RunResult {
    TaskStatus status = TaskStatus::failed;
    QString error;
    qint64 bytes = 0;
    bool terminal = true;
};
[[nodiscard]] RunResult executeTask(const TaskPlan&, const QString& id,
                                  const std::shared_ptr<backend::CAbiBackend>&,
                                  const std::shared_ptr<RunState>&);
// Only history verification may request the older image naming/encoding rules.
[[nodiscard]] TaskCompileResult compileGraphPlan(const model::PipelineGraph&, const QString& inputPath,
                                                  const RuntimeSettings&, bool legacyImages);
// Rebuild the former Qt filter ordering from a validated graph. The caller
// must still compare the entire reconstructed plan against the saved steps.
[[nodiscard]] bool rebuildLegacyVideoFilters(TaskPlan& plan);
// Validates a fresh backend probe against the source media type captured by the plan.
[[nodiscard]] bool taskInputMediaTypeMatches(const TaskPlan&, const model::Json& probe);
} // namespace ffmpegpp::app::task_detail
