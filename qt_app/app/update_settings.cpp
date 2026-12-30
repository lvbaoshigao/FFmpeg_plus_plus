#include "wrapping_checkbox.h"
#include "update_settings.h"
#include "combo_row.h"
#include "general_settings.h"
#include "maintenance_settings.h"
#include "network_runtime.h"

#include <QCheckBox>
#include <QComboBox>
#include <QCoreApplication>
#include <QDesktopServices>
#include <QDialog>
#include <QDialogButtonBox>
#include <QFrame>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLocale>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QNetworkProxyFactory>
#include <QNetworkProxyQuery>
#include <QElapsedTimer>
#include <QPlainTextEdit>
#include <QPointer>
#include <QPushButton>
#include <QRegularExpression>
#include <QScrollArea>
#include <QSettings>
#include <QSignalBlocker>
#include <QSysInfo>
#include <QTimer>
#include <QVBoxLayout>

#include <algorithm>
#include <array>
#include <optional>
#include <utility>

namespace ffmpegpp::app::update_settings {
namespace {

QString text(const char* source) {
    return QCoreApplication::translate("UpdateSettings", source);
}

bool numeric(const QString& value) {
    return !value.isEmpty() && std::all_of(value.begin(), value.end(), [](QChar c) {
        return c >= QLatin1Char('0') && c <= QLatin1Char('9');
    });
}
int numericComparison(const QString& left, const QString& right) {
    if (left.size() != right.size()) return left.size() < right.size() ? -1 : 1;
    return QString::compare(left, right, Qt::CaseSensitive);
}
struct Version {
    std::array<QString, 3> core;
    QStringList prerelease;
};
std::optional<Version> version(const QString& value) {
    static const QRegularExpression pattern(QStringLiteral(
        R"(^[vV]?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$)"));
    const auto match = pattern.match(value.trimmed());
    if (!match.hasMatch()) return std::nullopt;
    Version result{{match.captured(1), match.captured(2), match.captured(3)}, {}};
    if (!match.captured(4).isEmpty()) result.prerelease = match.captured(4).split(QLatin1Char('.'));
    for (const auto& part : result.prerelease) {
        if (numeric(part) && part.size() > 1 && part.startsWith(QLatin1Char('0'))) return std::nullopt;
    }
    if (result.prerelease.size() == 1) {
        static const QRegularExpression legacy(QStringLiteral(R"(^(alpha|beta|rc)(\d+)$)"));
        const auto pre = legacy.match(result.prerelease.first());
        if (pre.hasMatch()) {
            auto counter = pre.captured(2);
            while (counter.size() > 1 && counter.startsWith(QLatin1Char('0'))) counter.remove(0, 1);
            result.prerelease = {pre.captured(1), counter};
        }
    }
    return result;
}
int compare(const Version& left, const Version& right) {
    for (std::size_t i = 0; i < left.core.size(); ++i) {
        const int result = numericComparison(left.core[i], right.core[i]);
        if (result != 0) return result;
    }
    if (left.prerelease.isEmpty() || right.prerelease.isEmpty()) {
        return left.prerelease.isEmpty() == right.prerelease.isEmpty() ? 0
            : left.prerelease.isEmpty() ? 1 : -1;
    }
    for (qsizetype i = 0; i < (std::min)(left.prerelease.size(), right.prerelease.size()); ++i) {
        const auto& a = left.prerelease.at(i);
        const auto& b = right.prerelease.at(i);
        const bool aNumeric = numeric(a), bNumeric = numeric(b);
        const int result = aNumeric && bNumeric ? numericComparison(a, b)
            : aNumeric != bNumeric ? (aNumeric ? -1 : 1) : QString::compare(a, b, Qt::CaseSensitive);
        if (result != 0) return result;
    }
    if (left.prerelease.size() == right.prerelease.size()) return 0;
    return left.prerelease.size() < right.prerelease.size() ? -1 : 1;
}

QUrl httpsUrl(const QString& value) {
    const QUrl url(value, QUrl::StrictMode);
    if (!url.isValid() || url.scheme() != QStringLiteral("https") || url.host().isEmpty()
        || !url.userInfo().isEmpty()) return {};
    return url;
}
QString lanzouPassword(const QString& key) {
    if (key == QStringLiteral("windows")) return QStringLiteral("88te");
    if (key == QStringLiteral("linux")) return QStringLiteral("4zlx");
    if (key == QStringLiteral("linux_arm64")) return QStringLiteral("fnk0");
    if (key == QStringLiteral("macos_arm64")) return QStringLiteral("26qb");
    if (key == QStringLiteral("android")) return QStringLiteral("davc");
    return {};
}

class UpdateProxyFactory final : public QNetworkProxyFactory {
public:
    QList<QNetworkProxy> queryProxy(const QNetworkProxyQuery& query) override {
        return QNetworkProxyFactory::systemProxyForQuery(query);
    }
};

struct Response {
    Error error = Error::none;
    int status = 0;
    QByteArray body;
    QByteArray link;
};

// A bounded asynchronous metadata request. Every signal has a QObject context;
// stop() disconnects before abort() because abort can emit finished synchronously.
class MetadataRequest final : public QObject {
public:
    using Callback = std::function<void(Response)>;
    MetadataRequest(QObject* owner, QNetworkAccessManager* network, QUrl url,
                    int timeoutMs, qsizetype maxBytes, Callback callback)
        : QObject(owner), network_(network), url_(std::move(url)), timeoutMs_(timeoutMs),
          maxBytes_(maxBytes), callback_(std::move(callback)) {
        timer_.setSingleShot(true);
        connect(&timer_, &QTimer::timeout, this, [this] { complete(Error::timeout); });
    }
    ~MetadataRequest() override { stop(); }
    void start() {
        // Also makes missing/injected transports finish asynchronously.
        QTimer::singleShot(0, this, [this] {
            if (done_) return;
            if (!network_) { complete(Error::network); return; }
            elapsed_.start();
            recordApplicationLog(networkRuntimeSummary(), "frontend", "debug");
            QStringList routes;
            const auto proxies = network_->proxyFactory() ? network_->proxyFactory()->queryProxy(QNetworkProxyQuery(url_)) : QList<QNetworkProxy>{network_->proxy()};
            for (const auto& proxy : proxies) routes << QStringLiteral("type=%1 host=%2 port=%3").arg(int(proxy.type())).arg(proxy.hostName()).arg(proxy.port());
            recordApplicationLog(QStringLiteral("Update GET host=%1 path=%2 timeout_ms=%3 proxy_candidates=%4")
                .arg(url_.host(), url_.path()).arg(timeoutMs_).arg(routes.join(" / ")), "frontend", "debug");
            QNetworkRequest request(url_);
            request.setRawHeader("Accept", url_.host() == QStringLiteral("api.github.com")
                ? QByteArray("application/vnd.github+json") : QByteArray("text/html"));
            request.setRawHeader("User-Agent", "FFmpegPlusPlus-Qt-release-info");
            request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
            request.setMaximumRedirectsAllowed(5);
            request.setTransferTimeout(timeoutMs_);
            reply_ = network_->get(request);
            reply_->setReadBufferSize((std::min)(maxBytes_ + 1, qsizetype(64 * 1024)));
            connect(reply_, &QNetworkReply::metaDataChanged, this, [this] {
                if (reply_ && reply_->header(QNetworkRequest::ContentLengthHeader).toLongLong() > maxBytes_)
                    complete(Error::tooLarge);
            });
            connect(reply_, &QIODevice::readyRead, this, [this] { readAvailable(); });
            connect(reply_, &QNetworkReply::finished, this, [this] {
                const QPointer<MetadataRequest> guard(this);
                readAvailable(); // A size failure can synchronously destroy the owning client.
                if (!guard || done_ || !reply_) return;
                const int status = reply_->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
                response_.status = status;
                response_.link = reply_->rawHeader("Link");
                if (status != 0 && status != 200) complete(Error::http);
                else if (reply_->error() == QNetworkReply::TimeoutError) complete(Error::timeout);
                else if (reply_->error() != QNetworkReply::NoError || status != 200) complete(Error::network);
                else complete(Error::none);
            });
            connect(reply_, &QObject::destroyed, this, [this] { if (!done_) complete(Error::network); });
            timer_.start(timeoutMs_);
        });
    }
    void stop() {
        done_ = true;
        timer_.stop();
        callback_ = {};
        if (reply_) {
            QObject::disconnect(reply_, nullptr, this, nullptr);
            if (!reply_->isFinished()) reply_->abort();
            reply_->deleteLater();
            reply_.clear();
        }
    }
private:
    void readAvailable() {
        if (done_ || !reply_) return;
        const qsizetype remaining = maxBytes_ - response_.body.size();
        response_.body += reply_->read(remaining + 1);
        if (response_.body.size() > maxBytes_) complete(Error::tooLarge);
    }
    void complete(Error error) {
        if (done_) return;
        response_.error = error;
        const int status = reply_ ? reply_->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() : 0;
        const int networkCode = reply_ ? int(reply_->error()) : 0;
        recordApplicationLog(QStringLiteral("Update response host=%1 path=%2 HTTP=%3 network_code=%4 result=%5 elapsed_ms=%6 bytes=%7")
            .arg(url_.host(), url_.path()).arg(status).arg(networkCode).arg(int(error)).arg(elapsed_.isValid() ? elapsed_.elapsed() : 0).arg(response_.body.size()),
            "frontend", error == Error::none ? "info" : "error");
        if (error == Error::network && !QSslSocket::supportsSsl())
            recordApplicationLog(missingTlsRuntimeMessage(), "frontend", "error");
        auto callback = std::move(callback_);
        stop();
        deleteLater();
        if (callback) callback(std::move(response_));
    }
    QPointer<QNetworkAccessManager> network_;
    QPointer<QNetworkReply> reply_;
    QUrl url_;
    int timeoutMs_;
    qsizetype maxBytes_;
    Callback callback_;
    QTimer timer_;
    Response response_;
    QElapsedTimer elapsed_;
    bool done_ = false;
};

struct Release {
    QString tag;
    Version parsed;
    bool prerelease = false;
    QString notes;
    QUrl url;
    QList<Download> downloads;
};

Result githubResult(const QList<Release>& releases, Error error, int httpStatus,
                    bool receiveBetaUpdates) {
    Result result;
    result.error = error;
    result.httpStatus = httpStatus;
    if (error != Error::none) return result;
    for (const auto& release : releases) {
        if (!receiveBetaUpdates && release.prerelease) continue;
        result.remoteVersion = release.tag;
        result.releaseNotes = release.notes;
        result.releaseUrl = release.url;
        result.downloads = release.downloads;
        return result;
    }
    // Main treats an empty eligible GitHub list as a successful empty result.
    return result;
}

bool storedBool(const QSettings& settings, const char* key) {
    const auto value = settings.value(QLatin1String(key), false);
    // QSettings INI reloads its own boolean encoding as a string. Accept only
    // that encoding or a bool; arbitrary nonempty values must not opt into beta.
    return value.metaType().id() == QMetaType::Bool ? value.toBool()
        : value.metaType().id() == QMetaType::QString && value.toString() == QStringLiteral("true");
}
CheckOptions preferences() {
    const QSettings settings;
    CheckOptions options;
    options.source = parseSourceChoice(settings.value(QLatin1String(sourceKey)).toString());
    options.receiveBetaUpdates = storedBool(settings, betaKey);
    options.preferLanzou = QLocale().language() == QLocale::Chinese;
    options.platform = currentPlatform();
    return options;
}

} // namespace

SourceChoice parseSourceChoice(const QString& value) {
    if (value == QStringLiteral("github")) return SourceChoice::github;
    if (value == QStringLiteral("lanzou")) return SourceChoice::lanzou;
    return SourceChoice::automatic;
}
QString sourceChoiceName(SourceChoice source) {
    if (source == SourceChoice::github) return QStringLiteral("github");
    if (source == SourceChoice::lanzou) return QStringLiteral("lanzou");
    return QStringLiteral("automatic");
}
Platform platformFor(const QString& system, const QString& architecture) {
    const auto arch = architecture.toLower();
    const bool arm = arch == QStringLiteral("arm64") || arch == QStringLiteral("aarch64");
    const bool x64 = arch == QStringLiteral("x86_64") || arch == QStringLiteral("amd64");
    if (system == QStringLiteral("windows"))
        return {QStringLiteral("windows"), x64 ? text("Windows x64（Flutter 上游包）")
            : text("Windows %1（暂无已知匹配包）").arg(architecture), x64 ? QStringLiteral("_setup.exe") : QString()};
    if (system == QStringLiteral("android"))
        return {QStringLiteral("android"), text("Android（Flutter 上游包）"), QStringLiteral(".apk")};
    if (system == QStringLiteral("macos") && (arm || x64))
        return {arm ? QStringLiteral("macos_arm64") : QStringLiteral("macos_x64"),
                text("macOS Universal（Flutter 上游包）"), QStringLiteral(".dmg")};
    if (system == QStringLiteral("linux") && (arm || x64))
        return {arm ? QStringLiteral("linux_arm64") : QStringLiteral("linux"),
                arm ? text("Linux ARM64（Flutter 上游包）") : text("Linux x64（Flutter 上游包）"),
                arm ? QStringLiteral("_arm64.deb") : QStringLiteral("_amd64.deb")};
    return {{}, text("当前平台暂无已知匹配包"), {}};
}
Platform currentPlatform() {
#if defined(Q_OS_ANDROID)
    const auto system = QStringLiteral("android");
#elif defined(Q_OS_WIN)
    const auto system = QStringLiteral("windows");
#elif defined(Q_OS_MACOS)
    const auto system = QStringLiteral("macos");
#elif defined(Q_OS_LINUX)
    const auto system = QStringLiteral("linux");
#else
    const QString system;
#endif
    return platformFor(system, QSysInfo::currentCpuArchitecture());
}
QUrl githubEndpoint() {
    return QUrl(QStringLiteral("https://api.github.com/repos/lvbaoshigao/FFmpeg_plus_plus/releases?per_page=100&page=1"));
}
QUrl lanzouEndpoint(const QString& key) {
    if (key == QStringLiteral("windows")) return QUrl(QStringLiteral("https://wwbrq.lanzouv.com/b002w12goj"));
    if (key == QStringLiteral("linux")) return QUrl(QStringLiteral("https://wwbrq.lanzouv.com/b002w12gpa"));
    if (key == QStringLiteral("linux_arm64")) return QUrl(QStringLiteral("https://wwbrq.lanzouv.com/b002w12gqb"));
    if (key == QStringLiteral("macos_arm64")) return QUrl(QStringLiteral("https://wwbrq.lanzouv.com/b002w17vte"));
    if (key == QStringLiteral("android")) return QUrl(QStringLiteral("https://wwbrq.lanzouv.com/b002w51tof"));
    return {};
}
int compareVersions(const QString& left, const QString& right) {
    const auto a = version(left), b = version(right);
    if (!a) return b ? -1 : 0;
    if (!b) return 1;
    return compare(*a, *b);
}
QString errorDescription(const Result& result) {
    switch (result.error) {
    case Error::none: return {};
    case Error::cancelled: return text("已取消检查。");
    case Error::timeout: return text("检查超时，请稍后重试或更换更新源。");
    case Error::network: return !QSslSocket::supportsSsl() ? missingTlsRuntimeMessage() : text("无法连接更新源，请检查代理、DNS、TLS 证书和防火墙。调试日志包含网络错误码与请求耗时。");
    case Error::http:
        if (result.httpStatus == 403 || result.httpStatus == 429) return text("更新源返回 HTTP %1，可能为权限限制、代理拦截或接口限流。请查看调试日志。").arg(result.httpStatus);
        if (result.httpStatus == 407) return text("代理服务器要求认证（HTTP 407），请检查系统代理设置。");
        return text("更新源返回 HTTP %1，请查看调试日志并核对软件源。").arg(result.httpStatus);
    case Error::tooLarge: return text("发行数据超过大小限制，已停止读取。");
    case Error::invalidMetadata: return text("无法解析发行信息，请稍后重试。");
    case Error::invalidPage: return text("发行列表的分页地址无效，已停止检查。");
    case Error::pageLimit: return text("发行列表超过分页限制，未选择不完整的结果。");
    case Error::unsupportedPlatform: return text("此更新源未提供当前平台和架构的下载包。");
    case Error::noEligibleRelease: return text("此更新源暂无符合订阅设置的正式版。");
    }
    return text("检查未完成。");
}

struct MetadataClient::State {
    QPointer<QNetworkAccessManager> network;
    RequestLimits limits;
    QTimer overallTimer;
    QList<QPointer<MetadataRequest>> requests;
    Completion completion;
    CheckOptions options;
    QList<Release> releases;
    Result lanzou;
    Error githubError = Error::none;
    int githubStatus = 0;
    bool active = false;
    bool githubDone = false;
    bool lanzouStarted = false;
    bool lanzouDone = false;
    quint64 generation = 0;
};
MetadataClient::MetadataClient(QObject* parent, QNetworkAccessManager* network, RequestLimits limits)
    : QObject(parent), state_(std::make_unique<State>()) {
    state_->network = network ? network : new QNetworkAccessManager(this);
    if (!network) state_->network->setProxyFactory(new UpdateProxyFactory);
    limits.githubTimeoutMs = qBound(1, limits.githubTimeoutMs, 15000);
    limits.lanzouTimeoutMs = qBound(1, limits.lanzouTimeoutMs, 10000);
    limits.overallTimeoutMs = qBound(1, limits.overallTimeoutMs, 90000);
    limits.maxResponseBytes = qBound(qsizetype(1), limits.maxResponseBytes, qsizetype(2 * 1024 * 1024));
    state_->limits = limits;
    state_->overallTimer.setSingleShot(true);
    connect(&state_->overallTimer, &QTimer::timeout, this, [this] {
        Result result;
        result.error = Error::timeout;
        finish(std::move(result));
    });
}
MetadataClient::~MetadataClient() { finish({}, false); }
bool MetadataClient::busy() const { return state_->active; }
void MetadataClient::cancel() {
    if (!state_->active) return;
    Result result;
    result.error = Error::cancelled;
    finish(std::move(result));
}
void MetadataClient::finish(Result result, bool notify) {
    state_->active = false;
    ++state_->generation;
    state_->overallTimer.stop();
    for (const auto& request : std::as_const(state_->requests)) {
        if (request) { request->stop(); request->deleteLater(); }
    }
    state_->requests.clear();
    auto completion = std::move(state_->completion);
    state_->completion = {};
    if (notify && completion) completion(std::move(result));
}
void MetadataClient::check(CheckOptions options, Completion completion) {
    finish({}, false);
    if (options.platform.key.isEmpty() && options.platform.label.isEmpty()) options.platform = currentPlatform();
    state_->options = std::move(options);
    state_->completion = std::move(completion);
    state_->releases.clear();
    state_->githubDone = false;
    state_->githubError = Error::none;
    state_->githubStatus = 0;
    state_->lanzouStarted = false;
    state_->lanzouDone = false;
    state_->lanzou = {};
    state_->lanzou.source = Source::lanzou;
    state_->active = true;
    state_->overallTimer.start(state_->limits.overallTimeoutMs);
    const auto generation = state_->generation;
    QTimer::singleShot(0, this, [this, generation] {
        if (!state_->active || state_->generation != generation) return;
        fetchGithubPage(githubEndpoint(), 1);
        if (state_->options.source == SourceChoice::lanzou
            || (state_->options.source == SourceChoice::automatic && state_->options.preferLanzou)) fetchLanzou();
    });
}
void MetadataClient::fetchGithubPage(const QUrl& url, int page) {
    auto* request = new MetadataRequest(this, state_->network, url,
        state_->limits.githubTimeoutMs, state_->limits.maxResponseBytes,
        [this, url, page](Response response) {
            if (!state_->active) return;
            if (response.error != Error::none) {
                state_->githubError = response.error;
                state_->githubStatus = response.status;
                state_->githubDone = true;
                decide();
                return;
            }
            QJsonParseError parseError;
            const auto document = QJsonDocument::fromJson(response.body, &parseError);
            if (parseError.error != QJsonParseError::NoError || !document.isArray()) {
                state_->githubError = Error::invalidMetadata;
                state_->githubDone = true;
                decide();
                return;
            }
            for (const auto& item : document.array()) {
                if (!item.isObject()) continue;
                const auto object = item.toObject();
                if (object.value(QStringLiteral("draft")).toBool()) continue;
                const auto tag = object.value(QStringLiteral("tag_name")).toString();
                const auto parsed = version(tag);
                if (!parsed) continue;
                Release release;
                release.tag = tag;
                release.parsed = *parsed;
                release.prerelease = object.value(QStringLiteral("prerelease")).toBool() || !parsed->prerelease.isEmpty();
                release.notes = object.value(QStringLiteral("body")).toString();
                release.url = httpsUrl(object.value(QStringLiteral("html_url")).toString());
                if (release.url.isEmpty()) release.url = QUrl(QStringLiteral(
                    "https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases/tag/")
                    + QString::fromLatin1(QUrl::toPercentEncoding(tag)));
                for (const auto& asset : object.value(QStringLiteral("assets")).toArray()) {
                    if (!asset.isObject() || state_->options.platform.assetSuffix.isEmpty()) continue;
                    const auto data = asset.toObject();
                    const auto name = data.value(QStringLiteral("name")).toString();
                    const auto assetUrl = httpsUrl(data.value(QStringLiteral("browser_download_url")).toString());
                    if (name.endsWith(state_->options.platform.assetSuffix) && !assetUrl.isEmpty())
                        release.downloads.append({name, assetUrl});
                }
                state_->releases.append(std::move(release));
            }
            static const QRegularExpression nextPattern(QStringLiteral(R"link(<([^>]+)>;\s*rel="next")link"));
            const auto nextMatch = nextPattern.match(QString::fromLatin1(response.link));
            if (nextMatch.hasMatch()) {
                const auto next = httpsUrl(nextMatch.captured(1));
                if (next.isEmpty() || next.host() != url.host() || next.path() != url.path()
                    || next.port(443) != url.port(443)) {
                    state_->githubError = Error::invalidPage;
                } else if (page >= 5) {
                    state_->githubError = Error::pageLimit;
                } else {
                    fetchGithubPage(next, page + 1);
                    return;
                }
            }
            std::stable_sort(state_->releases.begin(), state_->releases.end(), [](const Release& a, const Release& b) {
                return compare(a.parsed, b.parsed) > 0;
            });
            state_->githubDone = true;
            decide();
        });
    state_->requests.append(request);
    request->start();
}
void MetadataClient::fetchLanzou() {
    if (state_->lanzouStarted) return;
    state_->lanzouStarted = true;
    const auto endpoint = lanzouEndpoint(state_->options.platform.key);
    if (endpoint.isEmpty() || state_->options.platform.assetSuffix.isEmpty()) {
        state_->lanzou.error = Error::unsupportedPlatform;
        state_->lanzouDone = true;
        decide();
        return;
    }
    auto* request = new MetadataRequest(this, state_->network, endpoint,
        state_->limits.lanzouTimeoutMs, state_->limits.maxResponseBytes,
        [this, endpoint](Response response) {
            if (!state_->active) return;
            auto& result = state_->lanzou;
            result.error = response.error;
            result.httpStatus = response.status;
            if (response.error == Error::none) {
                static const QRegularExpression filename(QStringLiteral(
                    R"html(<span\b[^>]*\bid\s*=\s*["']filename["'][^>]*>([^<]+)</span>)html"),
                    QRegularExpression::CaseInsensitiveOption);
                static const QRegularExpression tagPattern(QStringLiteral(
                    R"([vV]?\d+\.\d+\.\d+(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?)"));
                const auto name = filename.match(QString::fromUtf8(response.body));
                const auto tag = tagPattern.match(name.captured(1).trimmed()).captured(0);
                const auto parsed = version(tag);
                if (!parsed) result.error = Error::invalidMetadata;
                else if (!state_->options.receiveBetaUpdates && !parsed->prerelease.isEmpty())
                    result.error = Error::noEligibleRelease;
                else {
                    result.remoteVersion = tag;
                    result.releaseUrl = endpoint;
                    result.downloads = {{text("蓝奏云平台文件夹"), endpoint}};
                    result.password = lanzouPassword(state_->options.platform.key);
                }
            }
            state_->lanzouDone = true;
            decide();
        });
    state_->requests.append(request);
    request->start();
}
void MetadataClient::decide() {
    if (!state_->active || !state_->githubDone) return;
    const auto github = githubResult(state_->releases, state_->githubError, state_->githubStatus,
                                     state_->options.receiveBetaUpdates);
    const bool preferGithub = state_->options.source == SourceChoice::github
        || (state_->options.source == SourceChoice::automatic && !state_->options.preferLanzou);
    if (preferGithub && (state_->options.source == SourceChoice::github || github.error == Error::none)) {
        finish(github);
        return;
    }
    if (!state_->lanzouStarted) { fetchLanzou(); return; }
    if (!state_->lanzouDone) return;
    auto lanzou = state_->lanzou;
    if (lanzou.error == Error::none) {
        const auto matching = std::find_if(state_->releases.cbegin(), state_->releases.cend(), [&lanzou](const Release& release) {
            return compareVersions(release.tag, lanzou.remoteVersion) == 0;
        });
        // Do not trust partial GitHub data when pagination failed.
        if (state_->githubError == Error::none && matching != state_->releases.cend()) {
            if (!state_->options.receiveBetaUpdates && matching->prerelease) {
                lanzou = {};
                lanzou.source = Source::lanzou;
                lanzou.error = Error::noEligibleRelease;
            } else lanzou.releaseNotes = matching->notes;
        } else lanzou.releaseNotesError = true;
    }
    if (preferGithub || state_->options.source == SourceChoice::lanzou || lanzou.error == Error::none) finish(std::move(lanzou));
    else finish(github);
}

namespace {
QLabel* label(const QString& value, QWidget* parent, const QString& name, bool muted = false) {
    auto* result = new QLabel(value, parent);
    result->setObjectName(name);
    result->setTextFormat(Qt::PlainText);
    result->setMinimumWidth(0);
    result->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    result->setWordWrap(true);
    if (muted) result->setProperty("role", QStringLiteral("muted"));
    return result;
}
QString identity() {
    auto result = QCoreApplication::applicationVersion().trimmed();
    if (result.isEmpty()) result = text("开发构建（未设置发行版本）");
    return text("FFmpeg++ Qt 桌面版 · %1\nQt %2 · %3 / %4")
        .arg(result, QString::fromLatin1(qVersion()), QSysInfo::prettyProductName(), QSysInfo::currentCpuArchitecture());
}
void openLink(QWidget* parent, const QUrl& url, QLabel* status) {
    Q_UNUSED(parent)
    if (!httpsUrl(url.toString()).isEmpty() && QDesktopServices::openUrl(url)) return;
    status->setText(text("无法打开浏览器，请复制下方链接后重试。"));
}
void showRelease(QWidget* parent, const Result& result) {
    auto* dialog = new QDialog(parent);
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setObjectName(QStringLiteral("update_release_dialog"));
    dialog->setWindowTitle(text("上游发行信息"));
    dialog->resize(680, 620);
    auto* rootLayout = new QVBoxLayout(dialog);
    auto* scroll = new QScrollArea(dialog);
    scroll->setObjectName(QStringLiteral("update_release_scroll"));
    scroll->setWidgetResizable(true);
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    auto* content = new QWidget(scroll);
    content->setMinimumWidth(0);
    auto* layout = new QVBoxLayout(content);
    layout->setContentsMargins(4, 4, 4, 4);
    layout->setSpacing(12);
    scroll->setWidget(content);
    rootLayout->addWidget(scroll, 1);
    layout->addWidget(label(text("上游 Flutter 发行版本：%1 · %2").arg(result.remoteVersion,
        result.source == Source::github ? QStringLiteral("GitHub") : text("蓝奏云")), dialog,
        QStringLiteral("update_remote_version")));
    layout->addWidget(label(text("当前运行的是 Qt 桌面迁移版。此发行源发布的是 Flutter 版，版本号不能用来判定 Qt 是否为最新。以下包仅匹配操作系统和架构，可能替换现有安装；请自行决定是否下载。"),
        dialog, QStringLiteral("update_product_boundary")));
    layout->addWidget(label(currentPlatform().label, dialog, QStringLiteral("update_platform_label"), true));
    auto* notes = new QPlainTextEdit(dialog);
    notes->setObjectName(QStringLiteral("update_release_notes"));
    notes->setReadOnly(true);
    notes->setMinimumHeight(140);
    notes->setAccessibleName(text("此版本更新日志"));
    notes->setPlainText(result.releaseNotes.isEmpty()
        ? result.releaseNotesError ? text("未获取到此版本的更新日志，可查看发行页面。") : text("此版本未提供更新日志。")
        : result.releaseNotes);
    layout->addWidget(notes, 1);
    if (!result.password.isEmpty()) {
        auto* password = label(text("蓝奏云提取密码：%1").arg(result.password), dialog, QStringLiteral("update_download_password"));
        password->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        layout->addWidget(password);
    }
    auto* status = label({}, dialog, QStringLiteral("update_open_status"));
    layout->addWidget(status);
    auto* choices = new QComboBox(dialog);
    choices->setObjectName(QStringLiteral("update_download_choice"));
    choices->setAccessibleName(text("匹配平台的下载链接"));
    choices->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    choices->setMinimumContentsLength(8);
    for (const auto& download : result.downloads) choices->addItem(download.name, download.url);
    choices->setVisible(!result.downloads.isEmpty());
    if (!result.downloads.isEmpty()) layout->addLayout(theme::comboRow(choices, choices->accessibleName()));
    auto* urlLabel = label({}, dialog, QStringLiteral("update_download_url"), true);
    urlLabel->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
    const auto updateUrl = [choices, urlLabel] { urlLabel->setText(choices->currentData().toUrl().toDisplayString()); };
    QObject::connect(choices, &QComboBox::currentIndexChanged, dialog, updateUrl);
    updateUrl();
    layout->addWidget(urlLabel);
    auto* download = new QPushButton(text("打开所选下载链接"), dialog);
    download->setObjectName(QStringLiteral("update_open_download"));
    download->setEnabled(!result.downloads.isEmpty());
    QObject::connect(download, &QPushButton::clicked, dialog, [dialog, choices, status] {
        openLink(dialog, choices->currentData().toUrl(), status);
    });
    layout->addWidget(download);
    if (result.downloads.isEmpty()) layout->addWidget(label(text("此发行版本没有当前平台和架构的匹配下载包，请在发行页面核对。"),
        dialog, QStringLiteral("update_no_matching_asset")));
    auto* release = new QPushButton(text("查看此版本发行页面"), dialog);
    release->setObjectName(QStringLiteral("update_open_release"));
    release->setEnabled(!result.releaseUrl.isEmpty());
    QObject::connect(release, &QPushButton::clicked, dialog, [dialog, result, status] { openLink(dialog, result.releaseUrl, status); });
    layout->addWidget(release);
    auto* releaseUrl = label(result.releaseUrl.toDisplayString(), dialog, QStringLiteral("update_release_url"), true);
    releaseUrl->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
    layout->addWidget(releaseUrl);
    auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
    buttons->button(QDialogButtonBox::Close)->setText(text("关闭"));
    QObject::connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
    rootLayout->addWidget(buttons);
    dialog->open();
}
class UpdatePanel final : public QFrame {
public:
    UpdatePanel(QWidget* parent, QNetworkAccessManager* network, RequestLimits limits)
        : QFrame(parent), client_(new MetadataClient(this, network, limits)) {
        setObjectName(QStringLiteral("update_settings_panel"));
        setProperty("role", QStringLiteral("surface"));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(20, 20, 20, 20);
        layout->setSpacing(12);
        auto* heading = label(text("版本与更新"), this, QStringLiteral("update_settings_heading"));
        heading->setProperty("role", QStringLiteral("secondary"));
        layout->addWidget(heading);
        version_ = label(identity(), this, QStringLiteral("update_current_version"));
        layout->addWidget(version_);
        layout->addWidget(label(text("查看上游 Flutter 版的发行信息和下载链接。Qt 迁移版使用独立构建；本页不会下载或运行安装程序。"),
            this, QStringLiteral("update_scope"), true));
        auto* sourceLabel = label(text("检查更新来源"), this, QStringLiteral("update_source_label"));
        source_ = new QComboBox(this);
        source_->setObjectName(QStringLiteral("settings_update_source"));
        source_->setProperty(general_settings::translationItemsProperty, true);
        source_->setAccessibleName(text("检查更新来源"));
        source_->addItem(text("自动选择"), QStringLiteral("automatic"));
        source_->addItem(QStringLiteral("GitHub"), QStringLiteral("github"));
        source_->addItem(text("蓝奏云"), QStringLiteral("lanzou"));
        layout->addLayout(theme::comboRow(source_, sourceLabel));
        layout->addWidget(label(text("自动模式按语言优先选择来源，失败时尝试另一来源。指定来源保持不变；蓝奏云仅显示匹配版本的 GitHub 更新日志。"),
            this, QStringLiteral("update_source_help"), true));
        beta_ = new theme::WrappingCheckBox(text("接收 Beta 更新"), this);
        beta_->setObjectName(QStringLiteral("settings_receive_beta_updates"));
        beta_->setAccessibleDescription(text("同时检查正式版和预发布版，适用于 GitHub 与蓝奏云。"));
        layout->addWidget(beta_);
        layout->addWidget(label(beta_->accessibleDescription(), this, QStringLiteral("update_beta_help"), true));
        automatic_ = new theme::WrappingCheckBox(text("启动后自动检查"), this);
        automatic_->setObjectName(QStringLiteral("settings_automatic_update_check"));
        automatic_->setAccessibleDescription(text("默认关闭。开启后在主窗口显示后联网检查，发现未提示过的新上游版本时展示下载选择。"));
        layout->addWidget(automatic_);
        layout->addWidget(label(automatic_->accessibleDescription(), this, QStringLiteral("update_automatic_help"), true));
        check_ = new QPushButton(text("手动检查发行信息"), this);
        check_->setObjectName(QStringLiteral("update_check_now"));
        check_->setProperty("role", QStringLiteral("primary"));
        layout->addWidget(check_);
        cancel_ = new QPushButton(text("取消检查"), this);
        cancel_->setObjectName(QStringLiteral("update_cancel_check"));
        cancel_->hide();
        layout->addWidget(cancel_);
        status_ = label(text("尚未检查发行信息。"), this, QStringLiteral("update_check_status"));
        status_->setAccessibleName(text("更新检查状态"));
        layout->addWidget(status_);
        const QSettings settings;
        source_->setCurrentIndex(source_->findData(sourceChoiceName(preferences().source)));
        beta_->setChecked(storedBool(settings, betaKey));
        automatic_->setChecked(storedBool(settings, automaticCheckKey));
        connect(source_, &QComboBox::currentIndexChanged, this, [this] {
            savePreference(sourceKey, source_->currentData());
        });
        connect(beta_, &QCheckBox::toggled, this, [this](bool enabled) {
            savePreference(betaKey, enabled);
        });
        connect(automatic_, &QCheckBox::toggled, this, [this](bool enabled) {
            savePreference(automaticCheckKey, enabled);
        });
        connect(check_, &QPushButton::clicked, this, [this] {
            setBusy(true);
            status_->setText(text("正在获取发行信息…"));
            client_->check(preferences(), [this](Result result) {
                setBusy(false);
                if (result.error != Error::none) status_->setText(errorDescription(result));
                else if (result.remoteVersion.isEmpty()) status_->setText(text("此更新源暂无符合订阅设置的发行版本。"));
                else {
                    status_->setText(text("已获取上游 Flutter 发行版本：%1。Qt 构建版本不能与其直接比较。").arg(result.remoteVersion));
                    showRelease(this, result);
                }
            });
        });
        connect(cancel_, &QPushButton::clicked, client_, &MetadataClient::cancel);
    }
protected:
    void changeEvent(QEvent* event) override {
        QFrame::changeEvent(event);
        if (event->type() == QEvent::LanguageChange && version_) version_->setText(identity());
    }
private:
    QLabel* version_ = nullptr;
    void savePreference(const char* key, const QVariant& value) {
        QSettings settings;
        const auto name = QLatin1String(key);
        const auto previous = settings.value(name);
        settings.setValue(name, value);
        settings.sync();
        if (settings.status() != QSettings::NoError) {
            // Roll back the shared QSettings cache as well as the failed control.
            if (previous.isValid()) settings.setValue(name, previous);
            else settings.remove(name);
            const QSignalBlocker sourceBlock(source_), betaBlock(beta_), automaticBlock(automatic_);
            source_->setCurrentIndex(source_->findData(sourceChoiceName(preferences().source)));
            beta_->setChecked(storedBool(settings, betaKey));
            automatic_->setChecked(storedBool(settings, automaticCheckKey));
            status_->setText(text("无法保存更新设置，请检查配置目录权限。原设置已保留。"));
            return;
        }
        if (name != QLatin1String(automaticCheckKey)) {
            if (client_->busy()) client_->cancel();
            // A previously opened result must not retain excluded beta links.
            for (auto* dialog : window()->findChildren<QDialog*>(QStringLiteral("update_release_dialog"))) dialog->close();
        }
        status_->setText(text("订阅设置已保存，下次检查使用此设置。"));
    }
    void setBusy(bool busy) {
        check_->setEnabled(!busy);
        cancel_->setVisible(busy);
    }
    MetadataClient* client_;
    QComboBox* source_ = nullptr;
    QCheckBox* beta_ = nullptr;
    QCheckBox* automatic_ = nullptr;
    QPushButton* check_ = nullptr;
    QPushButton* cancel_ = nullptr;
    QLabel* status_ = nullptr;
};
} // namespace

QWidget* createPanel(QWidget* parent, QNetworkAccessManager* network, RequestLimits limits) {
    return new UpdatePanel(parent, network, limits);
}
void scheduleStartupCheck(QWidget* mainWindow, QNetworkAccessManager* network, RequestLimits limits) {
    if (!mainWindow || !mainWindow->isVisible()
        || mainWindow->property("ffmpegppStartupUpdateScheduled").toBool()) return;
    mainWindow->setProperty("ffmpegppStartupUpdateScheduled", true);
    const QPointer<QWidget> window(mainWindow);
    const QPointer<QNetworkAccessManager> transport(network);
    QTimer::singleShot(0, mainWindow, [window, transport, limits] {
        if (!window || !storedBool(QSettings(), automaticCheckKey)) return;
        auto* client = new MetadataClient(window, transport, limits);
        client->setObjectName(QStringLiteral("startup_update_client"));
        const auto requested = preferences();
        client->check(requested, [window, client, requested](Result result) {
            client->deleteLater();
            if (!window || !window->isVisible() || !storedBool(QSettings(), automaticCheckKey)
                || result.error != Error::none || result.remoteVersion.isEmpty()) return;
            // Suppress stale results if preferences changed while a request ran.
            const auto options = preferences();
            if (options.source != requested.source || options.receiveBetaUpdates != requested.receiveBetaUpdates) return;
            const auto last = QSettings().value(QLatin1String(lastNotifiedVersionKey)).toString();
            if (!last.isEmpty() && compareVersions(result.remoteVersion, last) <= 0) return;
            QSettings().setValue(QLatin1String(lastNotifiedVersionKey), result.remoteVersion);
            showRelease(window, result);
        });
    });
}
} // namespace ffmpegpp::app::update_settings

namespace ffmpegpp::app {
QWidget* createUpdateSettingsPanel(QWidget* parent) {
    auto* frame = new QFrame(parent);
    frame->setObjectName("update_settings_panel");
    frame->setProperty("role", "surface");
    auto* layout = new QVBoxLayout(frame);
    layout->setContentsMargins(20, 20, 20, 20);
    layout->setSpacing(12);
    auto* heading = new QLabel(localize(QStringLiteral("版本更新")), frame);
    heading->setObjectName(QStringLiteral("panel_heading"));
    heading->setWordWrap(true);
    layout->addWidget(heading);
    auto* source = new QComboBox(frame);
    source->setObjectName("settings_update_source");
    source->setProperty(general_settings::translationItemsProperty, true);
    source->addItem(localize("自动选择"), "automatic");
    source->addItem("GitHub", "github");
    source->addItem(localize("蓝奏云"), "lanzou");
    source->setCurrentIndex(source->findData(update_settings::sourceChoiceName(update_settings::parseSourceChoice(QSettings().value(update_settings::sourceKey).toString()))));
    layout->addLayout(theme::comboRow(source, localize("检查更新来源")));
    auto* hint = new QLabel(localize("前往“关于 → 版本信息”检查更新。自动选择会在首选来源失败后尝试另一来源。"), frame);
    hint->setWordWrap(true);
    hint->setProperty("role", "muted");
    layout->addWidget(hint);
    auto* status = new QLabel(frame);
    status->setObjectName("update_source_status");
    status->setWordWrap(true);
    status->hide();
    layout->addWidget(status);
    QObject::connect(source, &QComboBox::currentIndexChanged, frame, [source, status] {
        QSettings settings;
        const auto previous = settings.value(update_settings::sourceKey);
        settings.setValue(update_settings::sourceKey, source->currentData());
        settings.sync();
        if (settings.status() != QSettings::NoError) {
            settings.setValue(update_settings::sourceKey, previous);
            const QSignalBlocker block(source);
            source->setCurrentIndex(source->findData(update_settings::sourceChoiceName(update_settings::parseSourceChoice(previous.toString()))));
            status->setText(localize("无法保存更新设置，请检查配置目录权限。原设置已保留。"));
            status->show();
        } else status->hide();
    });
    return frame;
}
QWidget* createUpdateCheckPanel(QWidget* parent) {
    auto* panel = update_settings::createPanel(parent, nullptr);
    for (const auto* id : {"update_source_label", "settings_update_source", "update_source_help", "update_current_version", "update_settings_heading"})
        if (auto* field = panel->findChild<QWidget*>(id)) field->hide();
    panel->setObjectName("version_update_panel");
    return panel;
}
void scheduleAutomaticUpdateCheck(QWidget* mainWindow) {
    update_settings::scheduleStartupCheck(mainWindow, nullptr);
}
} // namespace ffmpegpp::app
