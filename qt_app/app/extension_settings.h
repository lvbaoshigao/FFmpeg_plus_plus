#pragma once

#include "plugins/host_version.h"
#include <QByteArray>
#include <QJsonArray>
#include <QJsonObject>
#include <QList>
#include <QMap>
#include <QObject>
#include <QPointer>
#include <QSet>
#include <QStringList>
#include <QUrl>
#include <functional>
#include <memory>

class QMenu;
class QLineEdit;
class QNetworkAccessManager;
class QSettings;
class QWidget;

namespace ffmpegpp::app::extensions {

inline constexpr auto agentSkillsKey = "extensions/agentSkills";
inline constexpr auto marketPreferencesKey = "extensions/marketplace";
inline constexpr auto defaultRepository = "https://github.com/lvbaoshigao/FPP_Plugin";
inline constexpr qsizetype maxSkillBytes = 32 * 1024;
inline constexpr qsizetype maxSkillCount = 128;
inline constexpr qsizetype maxTotalSkillBytes = 128 * 1024;

// Invalid persisted/untrusted data throws std::runtime_error; callers must show
// the error and must not replace it with defaults or overwrite the source.
struct RepositorySource {
    QString location;
    QString ref = QStringLiteral("main");
    [[nodiscard]] static RepositorySource parse(const QString& location, const QString& ref = QStringLiteral("main"));
    [[nodiscard]] bool isDefault() const;
    [[nodiscard]] bool isGithub() const;
    [[nodiscard]] QString key() const;
    [[nodiscard]] QUrl documentUrl(const QString& path, bool authenticated = false) const;
    bool operator==(const RepositorySource&) const = default;
};
struct MarketPreferences {
    QList<RepositorySource> sources{RepositorySource::parse(QString::fromLatin1(defaultRepository))};
    bool hideSourceWarning = false;
    // UI metadata never enters the canonical repository key or credential account.
    QMap<QString, QString> names;
    QSet<QString> unchecked;
    bool operator==(const MarketPreferences&) const = default;
};
[[nodiscard]] MarketPreferences loadMarketPreferences(QSettings&);
void saveMarketPreferences(QSettings&, const MarketPreferences&);

struct AgentSkill {
    QString id;
    QString name;
    QString content;
    bool enabled = false;
    bool operator==(const AgentSkill&) const = default;
};
[[nodiscard]] QList<AgentSkill> loadAgentSkills(QSettings&);
[[nodiscard]] QList<AgentSkill> parseSkillImport(const QByteArray&, const QString& fileName);
// Atomic merge: existing IDs and enable choices win, new copies start disabled.
[[nodiscard]] int importAgentSkills(QSettings&, const QList<AgentSkill>&);
void setAgentSkillEnabled(QSettings&, const QString& id, bool enabled);
void removeAgentSkill(QSettings&, const QString& id);

struct InspectedPackage {
    QJsonObject manifest;
    QMap<QString, QByteArray> files;
    QStringList requestedPermissions;
};
struct InstalledPlugin {
    QString id;
    QString name;
    QString version;
    QString directory;
    bool enabled = false;
    QStringList requestedPermissions;
    QString summary;
    QString icon;
    bool supported = true;
    QJsonObject basicInfo;
    bool configurable = false;
};
// Offline eligibility for a marketplace result. A newer release still needs
// full package, permission and capability validation before it can run.
enum class ModuleStatus { Installable, UpdateAvailable, AlreadyInstalled, IncompatibleApi, IncompatibleApp, SourceOnly, Invalid };
[[nodiscard]] ModuleStatus moduleStatus(const QJsonObject& module, const QList<InstalledPlugin>& installed);
[[nodiscard]] constexpr bool canInstall(ModuleStatus status) {
    return status == ModuleStatus::Installable || status == ModuleStatus::UpdateAvailable;
}
[[nodiscard]] InspectedPackage inspectPluginPackage(const QByteArray&, const QJsonObject& expectedModule = {}, const QString& appVersion = QString::fromLatin1(plugins::hostVersion));
[[nodiscard]] QList<InstalledPlugin> installedPlugins(const QString& root);
struct PluginTheme {
    QString pluginId;
    QString pluginName;
    QString directory;
    QString id;
    QString name;
    QJsonObject values;
};
// Returns validated declarations only, without invoking WASM or changing the UI.
// Call only while plugins are enabled. Check the directory and both IDs again
// when applying a preview, since an upgrade changes the directory.
[[nodiscard]] QList<PluginTheme> enabledPluginThemes(const QString& root, const QString& locale = QStringLiteral("en"));
// Installation validates ZIP, manifest, declared assets and quotas, and writes a
// catalog-compatible registry. It never invokes plugin code; all installs and
// upgrades start disabled with no permission grants. No unsigned package is
// represented as having an authenticated signature.
[[nodiscard]] QString installPluginPackage(const QString& root, const QByteArray&, const QJsonObject& expectedModule = {}, const QString& appVersion = QString::fromLatin1(plugins::hostVersion), bool forcePlatform = false);
void setPluginEnabled(const QString& root, const QString& id, bool enabled, const QStringList& explicitGrants = {}, const QString& appVersion = QString::fromLatin1(plugins::hostVersion));
void removePlugin(const QString& root, const QString& id);
struct PluginDetails {
    QJsonObject manifest;
    QJsonObject settings;
    QStringList disabledNodes;
    QString directory;
    bool hasRollback = false;
};
[[nodiscard]] QList<PluginDetails> enabledContributions(const QString& root);
[[nodiscard]] PluginDetails pluginDetails(const QString& root, const QString& id, const QString& appVersion = QString::fromLatin1(plugins::hostVersion));
void rollbackPlugin(const QString& root, const QString& id, const QString& appVersion = QString::fromLatin1(plugins::hostVersion));
void setPluginNodeEnabled(const QString& root, const QString& id, const QString& nodeId, bool enabled, const QString& expectedDirectory = {});
// A stale open dialog cannot overwrite the settings of an upgraded package.
void updatePluginSettings(const QString& root, const QString& id, const QJsonObject& patch, const QString& expectedDirectory = {});
void resetPluginSettings(const QString& root, const QString& id, const QString& expectedDirectory = {});

// Only explicit loadSource()/installModule() calls perform requests. The optional
// manager is borrowed and permits local HTTP fixture transports in tests; URLs
// and redirects are still validated as production HTTPS before dispatch.
class ExtensionService final : public QObject {
    Q_OBJECT
public:
    struct Limits {
        int requestTimeoutMs = 30000;
        qint64 jsonBytes = 8 * 1024 * 1024;
        qint64 packageBytes = 16 * 1024 * 1024;
    };
    explicit ExtensionService(QString installedRoot, QObject* parent = nullptr, QNetworkAccessManager* manager = nullptr);
    ExtensionService(QString installedRoot, Limits, QObject* parent = nullptr, QNetworkAccessManager* manager = nullptr);
    ~ExtensionService() override;
    [[nodiscard]] bool busy() const;
    [[nodiscard]] QString installedRoot() const;
    [[nodiscard]] QStringList requestDiagnostics() const;
    void loadSource(const RepositorySource&);
    void installModule(const RepositorySource&, const QJsonObject& module);
    // UI confirmation is scoped to the inspected package, never remembered.
    std::function<bool(const QJsonObject&)> confirmUnsupported;
    void cancel();
    enum class Stage { Connecting, Catalog, Compatibility, Download, Installing, Release, Checksum, Manifest, Module, Icon };
    Q_ENUM(Stage)
signals:
    void catalogWarning(const QString& warning);
    void catalogReady(const QJsonObject& descriptor, const QJsonArray& modules);
    void operationFinished(bool success, const QString& message);
    void busyChanged(bool busy);
    void stageChanged(Stage stage);
    void downloadProgress(qint64 received, qint64 total);
    void installedRootChanged(const QString& root);
    void requestLogged(const QString& line);
private:
    struct State;
    std::unique_ptr<State> state_;
};

} // namespace ffmpegpp::app::extensions

namespace ffmpegpp::app {
// QWidget parent owns the result. The page publishes the qApp dynamic
// property ffmpegppPluginCatalogRevision after committed plugin changes; the
// MainWindow observes it and revokes/refreshes using plugins/root and enabled.
// The optional callback is for additional embedding consumers; do not attach a
// duplicate refresh when the embedding MainWindow observes the property.
[[nodiscard]] QWidget* createExtensionPage(QWidget* parent, std::function<void(const QString&)> installedRootChanged,
                                            QNetworkAccessManager* manager = nullptr);
// Call from QMenu::aboutToShow with the live extension page. No requests are made.
void openExtensionQuery(QWidget* page, const QString& query);
// Names from an already loaded catalog. This never connects to a source.
[[nodiscard]] QStringList extensionCompletionNames(QWidget* page);
// Remains valid when the embedding shell moves the field into its caption.
[[nodiscard]] QLineEdit* extensionSearchField(QWidget* page);
[[nodiscard]] QString configuredPluginRoot();
// Changes the active directory without moving packages or changing the plugin switch.
[[nodiscard]] bool setPluginInstallationRoot(const QString& path, QString* error = nullptr);
void showPluginPreferences(QWidget* parent, const QString& id);
void populateExtensionSourceMenu(QWidget* page, QMenu* menu);
} // namespace ffmpegpp::app
