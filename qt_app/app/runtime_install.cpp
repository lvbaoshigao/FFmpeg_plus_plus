#include "runtime_install.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QHostAddress>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLockFile>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QProcess>
#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QSysInfo>
#include <QTemporaryDir>
#include <QTimer>
#include <QUuid>

#include <algorithm>
#include <map>
#include <mutex>
#include <utility>

#ifdef Q_OS_UNIX
#include <csignal>
#include <unistd.h>
#endif

namespace ffmpegpp::app {
namespace {
using Clock = RuntimeInstallContext::Clock;
using namespace std::chrono_literals;
constexpr qint64 maxArchiveBytes = 180 * 1024 * 1024;
constexpr qint64 maxToolBytes = 256 * 1024 * 1024;
constexpr auto rootMarker = ".ffmpegpp-managed";
constexpr auto releaseMarker = ".ffmpegpp-release";
const QByteArray ownership("ffmpegpp-qt-managed-runtime-v1\n");

struct Error {
    QString message;
    QString code;
    [[nodiscard]] bool present() const { return !message.isEmpty(); }
};

Error interrupted(const RuntimeInstallContext& context) {
    if (context.cancelled()) return {QCoreApplication::translate("FppUi", "操作已取消；原有工具保持可用。"), QStringLiteral("cancelled")};
    if (Clock::now() >= context.deadline()) return {QCoreApplication::translate("FppUi", "操作超时；原有工具保持可用。"), QStringLiteral("timeout")};
    return {};
}

RuntimeInstallResult failed(const Error& error) { return {{}, error.message, error.code, false}; }
RuntimeToolPair invalid(const Error& error) { return {{}, {}, {}, error.message, error.code}; }

bool unsafeText(const QString& path) {
    return path.contains(QChar::Null) || path.contains(QLatin1Char('\n')) || path.contains(QLatin1Char('\r'));
}

QString rootPath() {
    const auto location = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
    if (location.isEmpty() || !QDir::isAbsolutePath(location) || unsafeText(location)) return {};
    return QDir(location).filePath(QStringLiteral("runtime/ffmpeg"));
}

bool safeDirectoryChain(const QString& path) {
    if (path.isEmpty() || !QDir::isAbsolutePath(path) || QDir::cleanPath(path) != path) return false;
    auto current = QDir::rootPath();
    const auto parts = path.mid(current.size()).split(QLatin1Char('/'), Qt::SkipEmptyParts);
    for (const auto& part : parts) {
        current = QDir(current).filePath(part);
        const QFileInfo info(current);
        if (info.isSymLink() || (info.exists() && !info.isDir())) return false;
    }
    return true;
}

bool plainFile(const QString& path) {
    const QFileInfo info(path);
    return !info.isSymLink() && info.isFile();
}

QByteArray smallFile(const QString& path, qint64 maxBytes = 8192) {
    if (!plainFile(path)) return {};
    QFile file(path);
    if (file.size() > maxBytes || !file.open(QIODevice::ReadOnly)) return {};
    return file.read(maxBytes + 1);
}

bool atomicWrite(const QString& path, const QByteArray& bytes) {
    if (QFileInfo(path).isSymLink()) return false;
    QSaveFile file(path);
    file.setDirectWriteFallback(false);
    return file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size() && file.commit();
}

Error prepareRoot(bool create) {
    const auto root = rootPath();
    if (!safeDirectoryChain(root))
        return {QCoreApplication::translate("FppUi", "托管目录含符号链接或不安全路径，已拒绝操作。"), QStringLiteral("unsafe_path")};
    QDir dir(root);
    if (!dir.exists()) {
        if (!create) return {QCoreApplication::translate("FppUi", "尚未安装应用自带 FFmpeg。"), QStringLiteral("not_installed")};
        if (!QDir().mkpath(root)) return {QCoreApplication::translate("FppUi", "无法创建应用托管目录。"), QStringLiteral("invalid_directory")};
    }
    const auto marker = dir.filePath(QLatin1String(rootMarker));
    if (smallFile(marker) == ownership) return {};
    if (!create || QFileInfo(marker).isSymLink() || QFileInfo::exists(marker) ||
        !dir.entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot).isEmpty())
        return {QCoreApplication::translate("FppUi", "目录不属于本应用；不会覆盖或删除其中的文件。"), QStringLiteral("unsafe_path")};
    if (!QFile::setPermissions(root, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner) ||
        !atomicWrite(marker, ownership))
        return {QCoreApplication::translate("FppUi", "无法初始化应用托管目录。"), QStringLiteral("invalid_directory")};
    return {};
}

bool validGeneration(const QString& name) {
    static const QRegularExpression pattern(QStringLiteral(R"(\Arelease-[0-9a-f]{32}\z)"));
    return pattern.match(name).hasMatch();
}

bool ownedRelease(const QString& name) {
    if (!validGeneration(name)) return false;
    const auto path = QDir(rootPath()).filePath(name);
    return safeDirectoryChain(path) && QFileInfo(path).isDir() &&
        smallFile(QDir(path).filePath(QLatin1String(releaseMarker))) == ownership + name.toUtf8();
}

struct Manifest {
    QString generation;
    QString version;
    Error error;
};

Manifest readManifest() {
    const auto path = QDir(rootPath()).filePath(QStringLiteral("current.json"));
    if (!QFileInfo::exists(path) && !QFileInfo(path).isSymLink()) return {};
    const auto document = QJsonDocument::fromJson(smallFile(path));
    if (!document.isObject() || document.object().value(QStringLiteral("schema")).toInt() != 1 ||
        !document.object().value(QStringLiteral("generation")).isString())
        return {{}, {}, {QCoreApplication::translate("FppUi", "托管清单无效，未改动任何版本。"), QStringLiteral("unsafe_manifest")}};
    const auto object = document.object();
    const auto generation = object.value(QStringLiteral("generation")).toString();
    if (!generation.isEmpty() && !ownedRelease(generation))
        return {{}, {}, {QCoreApplication::translate("FppUi", "托管清单指向不安全或非本应用的目录。"), QStringLiteral("unsafe_manifest")}};
    return {generation, object.value(QStringLiteral("version")).toString(), {}};
}

RuntimeToolPair releaseTools(const Manifest& manifest) {
    if (manifest.generation.isEmpty() || manifest.error.present()) return {};
    const QDir dir(QDir(rootPath()).filePath(manifest.generation));
    const auto ffmpeg = dir.filePath(QStringLiteral("ffmpeg"));
    const auto ffprobe = dir.filePath(QStringLiteral("ffprobe"));
    if (!plainFile(ffmpeg) || !plainFile(ffprobe) || !QFileInfo(ffmpeg).isExecutable() || !QFileInfo(ffprobe).isExecutable())
        return invalid({QCoreApplication::translate("FppUi", "托管工具缺失或不是普通可执行文件。"), QStringLiteral("unsafe_path")});
    return {ffmpeg, ffprobe, manifest.version, {}, {}};
}

// Pins are intentionally process-lifetime objects. Native requests may have read
// either absolute path before entering their own backend queue.
bool pinRelease(const QString& generation) {
    static std::mutex mutex;
    static std::map<QString, std::unique_ptr<QLockFile>> pins;
    const auto path = QDir(rootPath()).filePath(generation);
    const std::scoped_lock guard(mutex);
    if (pins.contains(path)) return true;
    const auto pinsPath = QDir(path).filePath(QStringLiteral(".pins"));
    if (!safeDirectoryChain(pinsPath) || !QDir(pinsPath).exists()) return false;
    auto pin = std::make_unique<QLockFile>(QDir(pinsPath).filePath(
        QStringLiteral("pin-%1.lock").arg(QUuid::createUuid().toString(QUuid::Id128))));
    pin->setStaleLockTime(0);
    if (!pin->tryLock(0)) return false;
    pins.emplace(path, std::move(pin));
    return true;
}

// Deletes only fixed file names in an owned release, never arbitrary descendants.
// Unknown content or a live pin conservatively retains the whole generation.
bool removeUnusedRelease(const QString& name) {
    if (!ownedRelease(name)) return false;
    QDir dir(QDir(rootPath()).filePath(name));
    const QStringList allowed {QStringLiteral("ffmpeg"), QStringLiteral("ffprobe"), QLatin1String(releaseMarker), QStringLiteral(".pins")};
    for (const auto& entry : dir.entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot)) {
        if (entry.isSymLink() || !allowed.contains(entry.fileName()) ||
            (entry.fileName() == QStringLiteral(".pins") ? !entry.isDir() : !entry.isFile())) return false;
    }
    QDir pins(dir.filePath(QStringLiteral(".pins")));
    if (!safeDirectoryChain(pins.absolutePath()) || !pins.exists()) return false;
    for (const auto& entry : pins.entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot)) {
        static const QRegularExpression pattern(QStringLiteral(R"(\Apin-[0-9a-f]{32}\.lock\z)"));
        if (entry.isSymLink() || !entry.isFile() || !pattern.match(entry.fileName()).hasMatch()) return false;
        QLockFile probe(entry.absoluteFilePath());
        probe.setStaleLockTime(0);
        if (!probe.tryLock(0)) return false;
        probe.unlock();
    }
    if (!pins.entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot).isEmpty()) return false;
    if (!dir.rmdir(QStringLiteral(".pins"))) return false;
    for (const auto& binary : {QStringLiteral("ffmpeg"), QStringLiteral("ffprobe")})
        if (QFileInfo::exists(dir.filePath(binary)) && !QFile::remove(dir.filePath(binary))) return false;
    if (!QFile::remove(dir.filePath(QLatin1String(releaseMarker)))) return false;
    return QDir(rootPath()).rmdir(name);
}

bool cleanRetired(const QString& current) {
    bool retained = false;
    for (const auto& name : QDir(rootPath()).entryList(QDir::Dirs | QDir::NoDotAndDotDot))
        if (validGeneration(name) && name != current && !removeUnusedRelease(name)) retained = true;
    return retained;
}

Error validUrl(const QUrl& url, bool allowLoopbackHttp) {
    const auto secure = url.scheme() == QStringLiteral("https");
    const auto loopback = url.scheme() == QStringLiteral("http") && allowLoopbackHttp && QHostAddress(url.host()).isLoopback();
    if (!url.isValid() || url.host().isEmpty() || (!secure && !loopback) ||
        !url.userInfo().isEmpty() || url.hasFragment() || unsafeText(url.toString()))
        return {QCoreApplication::translate("FppUi", "下载地址必须是无凭据的 HTTPS；HTTP 仅允许显式启用的本机测试地址。"), QStringLiteral("invalid_url")};
    return {};
}

Error download(const RuntimeInstallSource& source, const QString& target, const RuntimeInstallContext& context,
               const RuntimeInstallProgress& progress) {
    if (auto error = validUrl(source.archiveUrl, source.allowLoopbackHttp); error.present()) return error;
    if (!source.expectedSha256.isEmpty()) {
        static const QRegularExpression digest(QStringLiteral(R"(\A[0-9a-fA-F]{64}\z)"));
        if (!digest.match(QString::fromLatin1(source.expectedSha256)).hasMatch())
            return {QCoreApplication::translate("FppUi", "SHA-256 校验值必须为 64 位十六进制。"), QStringLiteral("invalid_checksum")};
    }
    QNetworkAccessManager manager;
    QUrl url = source.archiveUrl;
    for (int redirect = 0; redirect <= 4; ++redirect) {
        if (auto error = interrupted(context); error.present()) return error;
        QFile file(target);
        if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
            return {QCoreApplication::translate("FppUi", "无法写入下载临时文件。"), QStringLiteral("write_failed")};
        QNetworkRequest request(url);
        request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
        request.setTransferTimeout(15000);
        request.setRawHeader("User-Agent", "FFmpegPlusPlus-Qt/runtime-installer");
        auto* reply = manager.get(request);
        QEventLoop loop;
        QTimer timer;
        timer.setInterval(25);
        Error error;
        qint64 bytes = 0;
        QCryptographicHash hash(QCryptographicHash::Sha256);
        const auto consume = [&] {
            const auto chunk = reply->read(64 * 1024);
            if (chunk.isEmpty()) return;
            bytes += chunk.size();
            if (bytes > maxArchiveBytes) error = {QCoreApplication::translate("FppUi", "下载超过 180 MiB 安全上限。"), QStringLiteral("download_too_large")};
            else if (file.write(chunk) != chunk.size()) error = {QCoreApplication::translate("FppUi", "写入下载文件失败。"), QStringLiteral("write_failed")};
            else hash.addData(chunk);
            if (error.present()) reply->abort();
        };
        QObject::connect(reply, &QIODevice::readyRead, &loop, [&] {
            while (reply->bytesAvailable() && !error.present()) consume();
        });
        QObject::connect(reply, &QNetworkReply::metaDataChanged, &loop, [&] {
            const auto size = reply->header(QNetworkRequest::ContentLengthHeader).toLongLong();
            if (size > maxArchiveBytes) {
                error = {QCoreApplication::translate("FppUi", "下载超过 180 MiB 安全上限。"), QStringLiteral("download_too_large")};
                reply->abort();
            }
        });
        QObject::connect(reply, &QNetworkReply::downloadProgress, &loop, [&](qint64 received, qint64 total) {
            if (progress) progress(QCoreApplication::translate("FppUi", "正在下载 FFmpeg 静态工具包…"), received, total);
        });
        QObject::connect(&timer, &QTimer::timeout, &loop, [&] {
            if (auto stop = interrupted(context); stop.present()) { error = stop; reply->abort(); }
        });
        QObject::connect(reply, &QNetworkReply::finished, &loop, &QEventLoop::quit);
        timer.start();
        if (!reply->isFinished()) loop.exec();
        timer.stop();
        while (reply->bytesAvailable() && !error.present()) consume();
        file.close();
        const auto status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const auto destination = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
        const auto networkError = reply->error();
        const auto networkMessage = reply->errorString();
        delete reply;
        if (auto stop = interrupted(context); stop.present()) return stop;
        if (error.present()) return error;
        if (status >= 300 && status < 400 && !destination.isEmpty()) {
            url = url.resolved(destination);
            if (auto invalid = validUrl(url, source.allowLoopbackHttp); invalid.present()) return invalid;
            continue;
        }
        if (networkError != QNetworkReply::NoError || status != 200)
            return {QCoreApplication::translate("FppUi", "下载失败（HTTP %1）：%2").arg(status).arg(networkMessage), QStringLiteral("network_error")};
        if (bytes == 0) return {QCoreApplication::translate("FppUi", "下载文件为空。"), QStringLiteral("invalid_archive")};
        if (!source.expectedSha256.isEmpty() && hash.result().toHex() != source.expectedSha256.toLower())
            return {QCoreApplication::translate("FppUi", "SHA-256 校验失败；未执行或安装下载内容。"), QStringLiteral("checksum_mismatch")};
        return {};
    }
    return {QCoreApplication::translate("FppUi", "下载重定向次数过多。"), QStringLiteral("redirect_limit")};
}

struct ProcessResult { QByteArray output; Error error; };
ProcessResult runProcess(const QString& executable, const QStringList& args, const RuntimeInstallContext& context,
                         Clock::duration timeout, qint64 limit, QFile* sink = nullptr) {
    if (auto error = interrupted(context); error.present()) return {{}, error};
    QProcess process;
#if defined(Q_OS_UNIX) && QT_VERSION >= QT_VERSION_CHECK(6, 6, 0)
    process.setUnixProcessParameters(QProcess::UnixProcessFlag::CreateNewSession);
#endif
    auto environment = QProcessEnvironment::systemEnvironment();
    for (const auto& key : {QStringLiteral("TAR_OPTIONS"), QStringLiteral("XZ_OPT"), QStringLiteral("XZ_DEFAULTS")}) environment.remove(key);
    environment.insert(QStringLiteral("LC_ALL"), QStringLiteral("C"));
    process.setProcessEnvironment(environment);
    process.setProgram(executable);
    process.setArguments(args);
    const auto deadline = std::min(context.deadline(), Clock::now() + timeout);
    process.start();
    ProcessResult result;
    qint64 size = 0;
    QByteArray diagnostics;
    while (process.state() != QProcess::NotRunning) {
        if (auto error = interrupted(context); error.present()) { result.error = error; break; }
        if (Clock::now() >= deadline) {
            result.error = {QCoreApplication::translate("FppUi", "工具验证或解包超时。"), QStringLiteral("timeout")};
            break;
        }
        process.waitForReadyRead(25);
        const auto bytes = process.readAllStandardOutput();
        size += bytes.size();
        if (size > limit) { result.error = {QCoreApplication::translate("FppUi", "工具输出或解包大小超过安全上限。"), QStringLiteral("output_too_large")}; break; }
        if (sink) {
            if (sink->write(bytes) != bytes.size()) { result.error = {QCoreApplication::translate("FppUi", "写入工具文件失败。"), QStringLiteral("write_failed")}; break; }
        } else result.output += bytes;
        const auto errors = process.readAllStandardError();
        if (diagnostics.size() < 4096) diagnostics += errors.left(4096 - diagnostics.size());
    }
    if (result.error.present()) {
#if defined(Q_OS_UNIX) && QT_VERSION >= QT_VERSION_CHECK(6, 6, 0)
        if (process.processId() > 0) ::kill(-static_cast<pid_t>(process.processId()), SIGKILL);
#endif
        process.kill();
        process.waitForFinished(1000);
        return result;
    }
    const auto remaining = process.readAllStandardOutput();
    if (size + remaining.size() > limit) return {{}, {QCoreApplication::translate("FppUi", "工具输出超过安全上限。"), QStringLiteral("output_too_large")}};
    if (sink) {
        if (sink->write(remaining) != remaining.size()) return {{}, {QCoreApplication::translate("FppUi", "写入工具文件失败。"), QStringLiteral("write_failed")}};
    } else result.output += remaining;
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0 || process.error() == QProcess::FailedToStart)
        result.error = {QCoreApplication::translate("FppUi", "运行失败：%1 %2").arg(process.errorString(), QString::fromUtf8(diagnostics).trimmed()), QStringLiteral("process_failed")};
    return result;
}

QString archiveTool() {
    for (const auto& path : {QStringLiteral("/usr/bin/tar"), QStringLiteral("/bin/tar")})
        if (QFileInfo(path).isFile() && QFileInfo(path).isExecutable()) return path;
    return {};
}

Error extractPair(const QString& archive, const QString& destination, const RuntimeInstallContext& context) {
    const auto tar = archiveTool();
    if (tar.isEmpty()) return {QCoreApplication::translate("FppUi", "未找到系统 tar，请使用下载页面手动安装并选择工具。"), QStringLiteral("extractor_unavailable")};
    auto listing = runProcess(tar, {QStringLiteral("-tf"), archive, QStringLiteral("--quoting-style=literal")}, context, 60s, 1024 * 1024);
    if (listing.error.present()) return listing.error;
    QString ffmpegMember;
    QString ffprobeMember;
    const auto members = QString::fromUtf8(listing.output).split(QLatin1Char('\n'), Qt::SkipEmptyParts);
    for (const auto& member : members) {
        static const QRegularExpression allowed(QStringLiteral(R"(\A[A-Za-z0-9_./+@-]+\z)"));
        auto parts = member.split(QLatin1Char('/'));
        if (member.startsWith(QLatin1Char('/')) || !allowed.match(member).hasMatch() || parts.contains(QStringLiteral("..")))
            return {QCoreApplication::translate("FppUi", "压缩包包含绝对路径、上级路径或不安全文件名。"), QStringLiteral("unsafe_archive")};
        if (member.endsWith(QLatin1Char('/'))) continue;
        const auto name = parts.back();
        auto* target = name == QStringLiteral("ffmpeg") ? &ffmpegMember : name == QStringLiteral("ffprobe") ? &ffprobeMember : nullptr;
        if (target) {
            if (!target->isEmpty()) return {QCoreApplication::translate("FppUi", "压缩包包含重复的 FFmpeg/ffprobe，无法确定有效配对。"), QStringLiteral("unsafe_archive")};
            *target = member;
        }
    }
    if (ffmpegMember.isEmpty() || ffprobeMember.isEmpty() || QFileInfo(ffmpegMember).path() != QFileInfo(ffprobeMember).path())
        return {QCoreApplication::translate("FppUi", "压缩包必须在同一目录中提供唯一的 FFmpeg 与 ffprobe。"), QStringLiteral("invalid_pair")};
    for (const auto& member : {ffmpegMember, ffprobeMember}) {
        const auto metadata = runProcess(tar, {QStringLiteral("-tvf"), archive, QStringLiteral("--"), member}, context, 60s, 8192);
        if (metadata.error.present()) return metadata.error;
        if (!metadata.output.startsWith('-'))
            return {QCoreApplication::translate("FppUi", "FFmpeg/ffprobe 必须是普通文件，不接受链接或设备。"), QStringLiteral("unsafe_archive")};
        QFile output(QDir(destination).filePath(QFileInfo(member).fileName()));
        if (!output.open(QIODevice::WriteOnly | QIODevice::NewOnly))
            return {QCoreApplication::translate("FppUi", "无法创建暂存工具。"), QStringLiteral("write_failed")};
        const auto extracted = runProcess(tar, {QStringLiteral("-xOf"), archive, QStringLiteral("--"), member}, context, 120s, maxToolBytes, &output);
        output.close();
        if (extracted.error.present()) return extracted.error;
        if (!output.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner))
            return {QCoreApplication::translate("FppUi", "无法设置工具执行权限。"), QStringLiteral("write_failed")};
    }
    return {};
}
} // namespace

QString managedRuntimeDirectory() { return rootPath(); }

QUrl runtimeDownloadPage() { return QUrl(QStringLiteral("https://ffmpeg.org/download.html#build-linux")); }

RuntimeInstallSource defaultRuntimeInstallSource() {
#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID)
    const auto architecture = QSysInfo::currentCpuArchitecture();
    const auto name = architecture == QStringLiteral("x86_64") ? QStringLiteral("amd64")
        : architecture == QStringLiteral("arm64") || architecture == QStringLiteral("aarch64") ? QStringLiteral("arm64") : QString();
    if (!name.isEmpty()) return {QUrl(QStringLiteral("https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-%1-static.tar.xz").arg(name)), {}, false};
#endif
    return {};
}

RuntimeToolPair validateRuntimeToolPair(const QString& ffmpegPath, const QString& ffprobePath, std::shared_ptr<RuntimeInstallContext> context) {
    if (!context) context = std::make_shared<RuntimeInstallContext>();
    if (auto stop = interrupted(*context); stop.present()) return invalid(stop);
    if (ffmpegPath.trimmed().isEmpty() || unsafeText(ffmpegPath) || unsafeText(ffprobePath))
        return invalid({QCoreApplication::translate("FppUi", "请选择有效的 FFmpeg 可执行文件。"), QStringLiteral("invalid_path")});
    const QFileInfo ffmpeg(ffmpegPath);
    const QFileInfo ffprobe(ffprobePath.trimmed().isEmpty() ? ffmpeg.dir().filePath(QStringLiteral("ffprobe")) : ffprobePath);
    if (!ffmpeg.isFile() || !ffmpeg.isExecutable() || !ffprobe.isFile() || !ffprobe.isExecutable())
        return invalid({QCoreApplication::translate("FppUi", "FFmpeg 和同目录 ffprobe 都必须是可执行文件。"), QStringLiteral("invalid_pair")});
    QString version;
    for (const auto& tool : {std::pair {QStringLiteral("ffmpeg"), ffmpeg.absoluteFilePath()},
                             std::pair {QStringLiteral("ffprobe"), ffprobe.absoluteFilePath()}}) {
        const auto process = runProcess(tool.second, {QStringLiteral("-version")}, *context, 10s, 256 * 1024);
        if (process.error.present()) return invalid(process.error);
        const auto line = QString::fromUtf8(process.output).section(QLatin1Char('\n'), 0, 0).trimmed();
        const QRegularExpression expression(QStringLiteral(R"(\A%1 version ([^\s]+)(?:\s|$))").arg(tool.first));
        const auto match = expression.match(line);
        if (!match.hasMatch()) return invalid({QCoreApplication::translate("FppUi", "所选文件没有返回有效的 %1 版本。").arg(tool.first), QStringLiteral("invalid_executable")});
        if (!version.isEmpty() && version != match.captured(1))
            return invalid({QCoreApplication::translate("FppUi", "FFmpeg 与 ffprobe 版本不匹配，请选择同一发行包中的工具。"), QStringLiteral("version_mismatch")});
        version = match.captured(1);
    }
    if (auto stop = interrupted(*context); stop.present()) return invalid(stop);
    return {ffmpeg.absoluteFilePath(), ffprobe.absoluteFilePath(), version, {}, {}};
}

RuntimeToolPair managedRuntimeTools() {
    if (prepareRoot(false).present()) return {};
    QLockFile state(QDir(rootPath()).filePath(QStringLiteral(".state.lock")));
    state.setStaleLockTime(0);
    if (!state.tryLock(100)) return {};
    const auto manifest = readManifest();
    if (manifest.error.present()) return invalid(manifest.error);
    auto tools = releaseTools(manifest);
    if (tools.valid() && !pinRelease(manifest.generation)) return {};
    (void)cleanRetired(manifest.generation);
    return tools;
}

bool isManagedRuntimePath(const QString& path) {
    if (prepareRoot(false).present() || path.isEmpty() || unsafeText(path)) return false;
    const QFileInfo info(path);
    const auto generation = info.dir().dirName();
    return info.isAbsolute() && (info.fileName() == QStringLiteral("ffmpeg") || info.fileName() == QStringLiteral("ffprobe")) &&
        info.dir().absolutePath() == QDir(rootPath()).filePath(generation) && ownedRelease(generation);
}

bool retainManagedRuntimePath(const QString& path) {
    if (!isManagedRuntimePath(path)) return false;
    QLockFile state(QDir(rootPath()).filePath(QStringLiteral(".state.lock")));
    state.setStaleLockTime(0);
    return state.tryLock(1000) && isManagedRuntimePath(path) && pinRelease(QFileInfo(path).dir().dirName());
}

RuntimeInstallResult installManagedRuntime(const RuntimeInstallSource& source, std::shared_ptr<RuntimeInstallContext> context, RuntimeInstallProgress progress) {
    if (!context) context = std::make_shared<RuntimeInstallContext>();
    if (auto stop = interrupted(*context); stop.present()) return failed(stop);
    if (auto error = validUrl(source.archiveUrl, source.allowLoopbackHttp); error.present()) return failed(error);
    if (auto error = prepareRoot(true); error.present()) return failed(error);
    QLockFile operation(QDir(rootPath()).filePath(QStringLiteral(".install.lock")));
    operation.setStaleLockTime(0);
    if (!operation.tryLock(0)) return failed({QCoreApplication::translate("FppUi", "另一个安装或卸载操作正在进行。"), QStringLiteral("install_busy")});
    QTemporaryDir staging(QDir(rootPath()).filePath(QStringLiteral(".stage-XXXXXX")));
    if (!staging.isValid()) return failed({QCoreApplication::translate("FppUi", "无法创建安装暂存目录。"), QStringLiteral("invalid_directory")});
    const auto archive = staging.filePath(QStringLiteral("package.tar"));
    if (auto error = download(source, archive, *context, progress); error.present()) return failed(error);
    const auto binaries = staging.filePath(QStringLiteral("tools"));
    if (!QDir().mkdir(binaries)) return failed({QCoreApplication::translate("FppUi", "无法创建工具暂存目录。"), QStringLiteral("invalid_directory")});
    if (progress) progress(QCoreApplication::translate("FppUi", "正在安全读取压缩包中的工具…"), 0, 0);
    if (auto error = extractPair(archive, binaries, *context); error.present()) return failed(error);
    if (progress) progress(QCoreApplication::translate("FppUi", "正在验证 FFmpeg / ffprobe 版本配对…"), 0, 0);
    const auto validated = validateRuntimeToolPair(QDir(binaries).filePath(QStringLiteral("ffmpeg")), {}, context);
    if (!validated.valid()) return failed({validated.error, validated.errorCode});
    const auto generation = QStringLiteral("release-%1").arg(QUuid::createUuid().toString(QUuid::Id128));
    if (!atomicWrite(QDir(binaries).filePath(QLatin1String(releaseMarker)), ownership + generation.toUtf8()) ||
        !QDir().mkdir(QDir(binaries).filePath(QStringLiteral(".pins"))))
        return failed({QCoreApplication::translate("FppUi", "无法创建版本所有权标记。"), QStringLiteral("write_failed")});
    QLockFile state(QDir(rootPath()).filePath(QStringLiteral(".state.lock")));
    state.setStaleLockTime(0);
    if (!state.tryLock(1000)) return failed({QCoreApplication::translate("FppUi", "运行环境正在被另一进程修改，请重试。"), QStringLiteral("install_busy")});
    if (auto stop = interrupted(*context); stop.present()) return failed(stop);
    if (auto error = prepareRoot(false); error.present()) return failed(error);
    const auto previous = readManifest();
    if (previous.error.present()) return failed(previous.error);
    const auto finalPath = QDir(rootPath()).filePath(generation);
    if (!QDir().rename(binaries, finalPath)) return failed({QCoreApplication::translate("FppUi", "无法原子发布新的工具目录。"), QStringLiteral("write_failed")});
    // No existing executable is overwritten. Only the small pointer file changes.
    const auto manifest = QJsonDocument(QJsonObject {{QStringLiteral("schema"), 1}, {QStringLiteral("generation"), generation},
        {QStringLiteral("version"), validated.version}}).toJson(QJsonDocument::Compact);
    if (auto stop = interrupted(*context); stop.present()) {
        (void)removeUnusedRelease(generation);
        return failed(stop);
    }
    if (!pinRelease(generation)) {
        (void)removeUnusedRelease(generation);
        return failed({QCoreApplication::translate("FppUi", "无法锁定工具生命周期，未切换现有版本。"), QStringLiteral("pin_failed")});
    }
    if (!atomicWrite(QDir(rootPath()).filePath(QStringLiteral("current.json")), manifest)) {
        (void)removeUnusedRelease(generation);
        return failed({QCoreApplication::translate("FppUi", "无法原子更新托管清单，原有版本保持不变。"), QStringLiteral("write_failed")});
    }
    auto tools = releaseTools({generation, validated.version, {}});
    const auto retained = cleanRetired(generation);
    if (progress) progress(QCoreApplication::translate("FppUi", "应用自带 FFmpeg 安装完成。"), 1, 1);
    return {std::move(tools), {}, {}, retained};
}

RuntimeInstallResult uninstallManagedRuntime() {
    if (auto error = prepareRoot(false); error.present()) {
        if (error.code == QStringLiteral("not_installed")) return {};
        return failed(error);
    }
    QLockFile operation(QDir(rootPath()).filePath(QStringLiteral(".install.lock")));
    operation.setStaleLockTime(0);
    if (!operation.tryLock(0)) return failed({QCoreApplication::translate("FppUi", "安装正在进行，请先取消并等待结束。"), QStringLiteral("install_busy")});
    QLockFile state(QDir(rootPath()).filePath(QStringLiteral(".state.lock")));
    state.setStaleLockTime(0);
    if (!state.tryLock(1000)) return failed({QCoreApplication::translate("FppUi", "运行环境正在被另一进程修改，请重试。"), QStringLiteral("install_busy")});
    const auto previous = readManifest();
    if (previous.error.present()) return failed(previous.error);
    if (!atomicWrite(QDir(rootPath()).filePath(QStringLiteral("current.json")),
        QJsonDocument(QJsonObject {{QStringLiteral("schema"), 1}, {QStringLiteral("generation"), QString()}}).toJson(QJsonDocument::Compact)))
        return failed({QCoreApplication::translate("FppUi", "无法撤销应用托管清单。"), QStringLiteral("write_failed")});
    return {{}, {}, {}, cleanRetired({})};
}

} // namespace ffmpegpp::app
