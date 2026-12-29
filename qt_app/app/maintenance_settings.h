#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVector>

class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;

struct MaintenancePreferences {
    bool diagnostics = false;
    bool veryVerboseLogs = false;
    bool saveLogs = false;
    QString logDirectory; // Empty selects AppLocalDataLocation/logs.
    bool operator==(const MaintenancePreferences&) const = default;
};

// Owned by its EditorWorkspace, with context-bound connections. Backend records
// are drained from a bounded thread-safe stream. Use on the GUI thread.
class MaintenanceLogService final : public QObject {
    Q_OBJECT
public:
    explicit MaintenanceLogService(EditorWorkspace* workspace);
    [[nodiscard]] MaintenancePreferences preferences() const;
    [[nodiscard]] bool setPreferences(const MaintenancePreferences& preferences);
    void reloadPreferences();
    [[nodiscard]] QStringList entries() const;
    [[nodiscard]] QString logFilePath() const;
    [[nodiscard]] QString lastError() const;
    void clear(); // Current session only; saved files are deliberately retained.
    void record(const QString& message, const QString& source = QStringLiteral("frontend"),
                const QString& level = QStringLiteral("info"));
    static constexpr qsizetype maximumEntries = 1000;
    static constexpr qsizetype maximumMessageCharacters = 2048;
    static constexpr qint64 maximumLogFileBytes = 4 * 1024 * 1024;

protected:
    bool eventFilter(QObject* watched, QEvent* event) override;

signals:
    void entriesChanged();
    void preferencesChanged();
    void errorOccurred(const QString& message);

private:
    void append(const QString& message, const QString& category);
    void writeLine(const QString& line);
    void reportError(const QString& message);
    MaintenancePreferences preferences_;
    QStringList entries_;
    qsizetype retainedCharacters_ = 0;
    QString lastError_;
};

struct MaintenanceCacheResult {
    qint64 deletedFiles = 0;
    qint64 freedBytes = 0;
    qint64 retainedEntries = 0;
    qint64 rejectedLinks = 0;
    qint64 failedOperations = 0;
    QString error;
};

// candidateRoot is an optional assertion, never an alternative deletion root:
// it must equal this process's QStandardPaths::CacheLocation. Only generated
// ffmpegpp_thumb_/preview_/full_/waveform_ files in that root or the three
// managed subdirectories are eligible. Symlinks, documents/config/drafts and
// imported theme/font/wallpaper resources are retained. No root is removed.
[[nodiscard]] QString maintenanceCacheDirectory();
[[nodiscard]] QStringList regenerableCacheSubdirectories();
[[nodiscard]] MaintenanceCacheResult clearRegenerableCache(
    const QString& candidateRoot = {}, const QStringList& protectedPaths = {});

// Call initializeMaintenance near the end of the workspace constructor to retain
// messages emitted before the settings page is opened. Both helpers are idempotent.
void initializeMaintenance(EditorWorkspace* workspace);
[[nodiscard]] MaintenanceLogService* maintenanceLogService(EditorWorkspace* workspace);
[[nodiscard]] QWidget* createMaintenanceSettingsPanel(EditorWorkspace* workspace, QWidget* parent = nullptr);

// Thread-safe, bounded application diagnostics. Sensitive values are filtered
// before entering the buffer. Debug entries follow diagnostics preferences.
void recordApplicationLog(const QString& message, const QString& source = QStringLiteral("frontend"),
                          const QString& level = QStringLiteral("info"));
void installApplicationLogCapture();
[[nodiscard]] QString sanitizedLogMessage(const QString& message);

} // namespace ffmpegpp::app
