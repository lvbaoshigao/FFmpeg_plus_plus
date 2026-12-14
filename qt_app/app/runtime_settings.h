#pragma once

#include "backend_client.h"
#include "model.hpp"

#include <QString>
#include <QStringList>
#include <atomic>
#include <chrono>
#include <memory>
#include <vector>

class QSettings;
class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;

namespace runtime_keys {
inline constexpr auto ffmpegPath = "runtime/ffmpeg_path";
inline constexpr auto ffprobePath = "runtime/ffprobe_path";
inline constexpr auto defaultOutputDir = "runtime/default_output_dir";
inline constexpr auto intermediateDir = "runtime/intermediate_dir";
inline constexpr auto probeThreads = "runtime/probe_threads";
}

struct RuntimeSettings {
    QString ffmpegPath;
    QString ffprobePath;
    QString defaultOutputDir;
    QString intermediateDir;
    int probeThreads = 1;

    [[nodiscard]] bool operator==(const RuntimeSettings&) const = default;
};

struct ResolvedRuntimePaths {
    QString ffmpeg;
    QString ffprobe;
    QString tempDirectory;
};

[[nodiscard]] RuntimeSettings loadRuntimeSettings();
[[nodiscard]] RuntimeSettings loadRuntimeSettings(QSettings&);
[[nodiscard]] bool saveRuntimeSettings(const RuntimeSettings&, QString* error = nullptr);
[[nodiscard]] bool saveRuntimeSettings(const RuntimeSettings&, QSettings&, QString* error = nullptr);
[[nodiscard]] ResolvedRuntimePaths resolvedRuntimePaths(const RuntimeSettings&);
// Only the three fields accepted by the existing set_paths C ABI action.
[[nodiscard]] model::Json runtimePathParameters(const RuntimeSettings&);
[[nodiscard]] QString runtimeOutputDirectory(const QString& inputPath, const RuntimeSettings&);
// A design preview using the existing output-node naming policy; does not write files.
[[nodiscard]] QString runtimeOutputPath(const QString& inputPath, const model::Json& outputParams,
                                        const RuntimeSettings&);

// Shared by one source selection (including its whole batch). cancel() only sets
// a flag, so GUI destruction never joins or enters the native backend. The
// steady deadline covers configuration, lease acquisition and every batch item.
class RuntimeRequestContext final {
public:
    using Clock = std::chrono::steady_clock;
    explicit RuntimeRequestContext(Clock::time_point deadline = Clock::now() + std::chrono::seconds(245)) noexcept
        : deadline_(deadline) {}
    void cancel() noexcept { cancelled_.store(true, std::memory_order_relaxed); }
    [[nodiscard]] bool cancelled() const noexcept { return cancelled_.load(std::memory_order_relaxed); }
    [[nodiscard]] Clock::time_point deadline() const noexcept { return deadline_; }
private:
    std::atomic_bool cancelled_{false};
    const Clock::time_point deadline_;
};

// Blocking helpers for background workers. The same backend must be shared with
// source probing and plugin services. Identical paths are configured once per
// native session; re-init replays them. No task/FFmpeg thread parameter is invented.
[[nodiscard]] model::Json configureRuntimeBackend(const std::shared_ptr<backend::CAbiBackend>&,
                                                   const RuntimeSettings&, std::shared_ptr<RuntimeRequestContext> context = {});
[[nodiscard]] model::Json checkRuntimeEnvironment(const std::shared_ptr<backend::CAbiBackend>&,
                                                  const RuntimeSettings&, std::shared_ptr<RuntimeRequestContext> context = {});
[[nodiscard]] model::Json queryRuntimeFeatures(const std::shared_ptr<backend::CAbiBackend>&,
                                               const RuntimeSettings&, std::shared_ptr<RuntimeRequestContext> context = {});
// Holds the runtime configuration through a complete native action. Cancellation
// targets only requestId and allows a bounded grace for its original terminal reply.
// Without that reply, runtime_terminal=false pins paths through a deferred future;
// callers retain their slot/files and stop scheduling. A new native session also
// proves old work is gone. No background reaper keeps a pool worker alive.
[[nodiscard]] model::Json requestRuntimeAction(const std::shared_ptr<backend::CAbiBackend>&,
    const RuntimeSettings&, const std::string& action, model::Json parameters, backend::BackendTimeout timeout,
    std::shared_ptr<RuntimeRequestContext> context = {}, const std::string& requestId = {});
[[nodiscard]] model::Json probeRuntimePath(const std::shared_ptr<backend::CAbiBackend>&,
                                          const QString&, const RuntimeSettings&,
                                          std::shared_ptr<RuntimeRequestContext> context = {});
// Preserves input order, submits at most probeThreads (1..8) native probe requests
// at once, and applies set_paths once for the batch.
[[nodiscard]] std::vector<model::Json> probeRuntimePaths(const std::shared_ptr<backend::CAbiBackend>&,
                                                       const QStringList&, const RuntimeSettings&,
                                                       std::shared_ptr<RuntimeRequestContext> context = {});

QWidget* createRuntimeSettingsPanel(EditorWorkspace*, QWidget* parent = nullptr);

} // namespace ffmpegpp::app
