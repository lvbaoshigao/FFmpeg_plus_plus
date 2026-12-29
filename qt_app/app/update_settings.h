#pragma once

#include <QByteArray>
#include <QList>
#include <QObject>
#include <QString>
#include <QUrl>

#include <functional>
#include <memory>

class QNetworkAccessManager;
class QWidget;

namespace ffmpegpp::app {

// Uses the application's palette and global stylesheet. The panel owns its requests.
QWidget* createUpdateSettingsPanel(QWidget* parent);
QWidget* createUpdateCheckPanel(QWidget* parent);

// Call once after the main window is shown. Disabled by default; reads the same
// persisted preferences as the panel. Only checks metadata and offers browser links.
void scheduleAutomaticUpdateCheck(QWidget* mainWindow);

// Small, injectable metadata API shared by the panel, startup consumer and local
// fixture tests. These releases belong to main's Flutter product, not this Qt port.
namespace update_settings {
inline constexpr auto sourceKey = "updates/updateSource";
inline constexpr auto betaKey = "updates/receiveBetaUpdates";
inline constexpr auto automaticCheckKey = "updates/automaticCheck";
inline constexpr auto lastNotifiedVersionKey = "updates/lastNotifiedUpstreamVersion";

enum class SourceChoice { automatic, github, lanzou };
enum class Source { github, lanzou };
enum class Error {
    none, cancelled, timeout, network, http, tooLarge, invalidMetadata,
    invalidPage, pageLimit, unsupportedPlatform, noEligibleRelease
};

struct Platform {
    QString key;
    QString label;
    QString assetSuffix;
};
struct Download {
    QString name;
    QUrl url;
};
struct Result {
    Error error = Error::none;
    int httpStatus = 0;
    Source source = Source::github;
    QString remoteVersion;
    QString releaseNotes;
    QUrl releaseUrl;
    QList<Download> downloads;
    QString password;
    bool releaseNotesError = false;
};
struct RequestLimits {
    int githubTimeoutMs = 15000;
    int lanzouTimeoutMs = 10000;
    int overallTimeoutMs = 60000;
    qsizetype maxResponseBytes = 2 * 1024 * 1024;
};
struct CheckOptions {
    SourceChoice source = SourceChoice::automatic;
    bool receiveBetaUpdates = false;
    bool preferLanzou = false;
    Platform platform;
};

[[nodiscard]] SourceChoice parseSourceChoice(const QString& value);
[[nodiscard]] QString sourceChoiceName(SourceChoice source);
[[nodiscard]] Platform platformFor(const QString& system, const QString& architecture);
[[nodiscard]] Platform currentPlatform();
[[nodiscard]] QUrl githubEndpoint();
[[nodiscard]] QUrl lanzouEndpoint(const QString& platformKey);
// Main's SemVer precedence, including beta3 == beta.3 and unbounded numeric
// identifiers. Invalid versions sort below valid versions; build metadata is ignored.
[[nodiscard]] int compareVersions(const QString& left, const QString& right);
[[nodiscard]] QString errorDescription(const Result& result);

class MetadataClient final : public QObject {
public:
    using Completion = std::function<void(Result)>;
    explicit MetadataClient(QObject* parent = nullptr,
                            QNetworkAccessManager* network = nullptr,
                            RequestLimits limits = {});
    ~MetadataClient() override;
    // Superseding a check cancels its previous callback. All completions run on
    // this object's thread; destruction aborts requests without invoking callbacks.
    void check(CheckOptions options, Completion completion);
    void cancel();
    [[nodiscard]] bool busy() const;

private:
    struct State;
    std::unique_ptr<State> state_;
    void fetchGithubPage(const QUrl& url, int page);
    void fetchLanzou();
    void decide();
    void finish(Result result, bool notify = true);
};

// Dependency injection for deterministic tests; supplied managers remain owned by
// their caller. Production factories above always create a private manager.
QWidget* createPanel(QWidget* parent, QNetworkAccessManager* network,
                     RequestLimits limits = {});
void scheduleStartupCheck(QWidget* mainWindow, QNetworkAccessManager* network,
                          RequestLimits limits = {});
} // namespace update_settings
} // namespace ffmpegpp::app
