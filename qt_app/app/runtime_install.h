#pragma once

#include <QByteArray>
#include <QString>
#include <QUrl>
#include <atomic>
#include <chrono>
#include <functional>
#include <memory>

namespace ffmpegpp::app {

// Independent of the native backend: installer work never sends set_paths or cancel.
class RuntimeInstallContext final {
public:
    using Clock = std::chrono::steady_clock;
    explicit RuntimeInstallContext(Clock::time_point deadline = Clock::now() + std::chrono::minutes(8)) noexcept
        : deadline_(deadline) {}
    void cancel() noexcept { cancelled_.store(true, std::memory_order_relaxed); }
    [[nodiscard]] bool cancelled() const noexcept { return cancelled_.load(std::memory_order_relaxed); }
    [[nodiscard]] Clock::time_point deadline() const noexcept { return deadline_; }
private:
    std::atomic_bool cancelled_{false};
    const Clock::time_point deadline_;
};

struct RuntimeToolPair {
    QString ffmpeg;
    QString ffprobe;
    QString version;
    QString error;
    QString errorCode;
    [[nodiscard]] bool valid() const noexcept { return !ffmpeg.isEmpty() && !ffprobe.isEmpty() && error.isEmpty(); }
};

struct RuntimeInstallSource {
    QUrl archiveUrl;
    // Optional pinned SHA-256, checked before any executable is run.
    QByteArray expectedSha256;
    // Fixtures only: plain HTTP is accepted exclusively for a literal loopback IP.
    bool allowLoopbackHttp = false;
};

struct RuntimeInstallResult {
    RuntimeToolPair tools;
    QString error;
    QString errorCode;
    // Retired files can still be pinned by this/another application process. They
    // are removed on the next managed-runtime lookup after all processes exit.
    bool retainedForRunningRequests = false;
    [[nodiscard]] bool ok() const noexcept { return error.isEmpty(); }
};

using RuntimeInstallProgress = std::function<void(const QString& phase, qint64 received, qint64 total)>;

[[nodiscard]] QString managedRuntimeDirectory();
[[nodiscard]] RuntimeInstallSource defaultRuntimeInstallSource();
[[nodiscard]] QUrl runtimeDownloadPage();
// All blocking helpers belong on a worker. Validation executes only explicit user
// selections or a freshly downloaded pair, never a shell command.
[[nodiscard]] RuntimeToolPair validateRuntimeToolPair(const QString& ffmpeg, const QString& ffprobe = {},
    std::shared_ptr<RuntimeInstallContext> context = {});
// Reads only a validated, app-owned manifest; pins its immutable generation for
// this process so upgrades/uninstall cannot invalidate an in-flight request.
[[nodiscard]] RuntimeToolPair managedRuntimeTools();
[[nodiscard]] bool isManagedRuntimePath(const QString& path);
// Pins configured managed generations as well as the current manifest generation.
[[nodiscard]] bool retainManagedRuntimePath(const QString& path);
[[nodiscard]] RuntimeInstallResult installManagedRuntime(const RuntimeInstallSource&,
    std::shared_ptr<RuntimeInstallContext> context = {}, RuntimeInstallProgress progress = {});
// No argument accepts a path or package name. Only our own manifest/generations
// are changed. Pinned retired generations are cleaned after their processes exit.
[[nodiscard]] RuntimeInstallResult uninstallManagedRuntime();

} // namespace ffmpegpp::app
