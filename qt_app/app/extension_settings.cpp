#include <QCoreApplication>
#include "wrapping_checkbox.h"
#include "flow_layout.h"
#include "plugin_theme.h"
#include "property_panel.h"
#include "combo_row.h"
#include "material_switch.h"
#include "maintenance_settings.h"
#include "network_runtime.h"
#include "extension_settings.h"
#include "credential_store.h"
#include "general_settings.h"
#include "icons.h"
#include "plugins/manifest_validation.h"

#include <QApplication>
#include <QFutureWatcher>
#include <QPromise>
#include <QtConcurrent/QtConcurrentRun>
#include <QBuffer>
#include <QCheckBox>
#include <QClipboard>
#include <QContextMenuEvent>
#include <QImageReader>
#include <QMenu>
#include <QMouseEvent>
#include <QKeyEvent>
#include "motion.h"
#include <QPainter>
#include <QProgressBar>
#include <QScrollBar>
#include <QToolButton>
#include <QComboBox>
#include <QCryptographicHash>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QDynamicPropertyChangeEvent>
#include <QDateTime>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QFormLayout>
#include <QFrame>
#include <QGroupBox>
#include <QGridLayout>
#include <QHeaderView>
#include <QInputDialog>
#include <QJsonDocument>
#include <QLabel>
#include <QLineEdit>
#include <QLockFile>
#include <QMessageBox>
#include <QScrollBar>
#include <QNetworkAccessManager>
#include <QNetworkProxy>
#include <QNetworkProxyFactory>
#include <QNetworkProxyQuery>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QRegularExpression>
#include <QSet>
#include <QUrlQuery>
#include <utility>
#include <QElapsedTimer>
#include <QSaveFile>
#include <QScrollArea>
#include <QScreen>
#include <QStackedWidget>
#include <QSettings>
#include <QSignalBlocker>
#include <QStandardPaths>
#include <QTableWidget>
#include <QTemporaryDir>
#include <QTimer>
#include <QTextCursor>
#include <QUuid>
#include <QVBoxLayout>
#include <QtEndian>
#include <zlib.h>
#include <algorithm>
#include <array>
#include <filesystem>
#include <set>
#include <limits>
#include <optional>
#include <vector>
#include <stdexcept>

namespace ffmpegpp::app::extensions {
namespace {
using Json = nlohmann::json;
namespace validation = ffmpegpp::plugins::detail;
namespace fs = std::filesystem;
constexpr qint64 packageLimit = 16 * 1024 * 1024;
constexpr qint64 expandedLimit = 32 * 1024 * 1024;
constexpr qint64 moduleLimit = 8 * 1024 * 1024;
constexpr qint64 manifestLimit = 256 * 1024;
constexpr qint64 skillImportLimit = 2 * 1024 * 1024;
constexpr auto credentialService = "ffmpegpp.marketplace";

#ifndef QT_NO_NETWORKPROXY
class SystemProxyFactory final : public QNetworkProxyFactory {
public:
    QList<QNetworkProxy> queryProxy(const QNetworkProxyQuery& query) override {
        return QNetworkProxyFactory::systemProxyForQuery(query);
    }
};
#endif

[[noreturn]] void fail(const QString& message) { throw std::runtime_error(message.toStdString()); }
void require(bool ok, const QString& message) { if (!ok) fail(message); }
QString errorText(const std::exception& e) { return QString::fromUtf8(e.what()); }
QString hash(const QByteArray& b) { return QString::fromLatin1(QCryptographicHash::hash(b, QCryptographicHash::Sha256).toHex()); }
QString str(const Json& value, int maximum, bool empty = false) {
    require(value.is_string(), QCoreApplication::translate("FppUi", "字段必须为文本。"));
    const auto bytes = value.get<std::string>();
    const auto text = QString::fromUtf8(bytes);
    require(text.toUtf8().toStdString() == bytes && text.size() <= maximum && !text.contains(QChar::Null) && (empty || !text.trimmed().isEmpty()), QCoreApplication::translate("FppUi", "文本为空、无效或超过限制。"));
    return text;
}
Json parse(const QByteArray& bytes, qint64 maximum) {
    require(bytes.size() <= maximum, QCoreApplication::translate("FppUi", "JSON 超过大小限制。"));
    std::vector<std::set<std::string>> keys;
    qsizetype nodes = 0;
    return Json::parse(bytes.constData(), bytes.constData() + bytes.size(), [&](int depth, Json::parse_event_t event, Json& value) {
        require(depth <= 48 && ++nodes <= 1000000, QCoreApplication::translate("FppUi", "JSON 嵌套或复杂度超过限制。"));
        if (event == Json::parse_event_t::object_start) keys.emplace_back();
        if (event == Json::parse_event_t::key) require(keys.back().insert(value.get<std::string>()).second, QCoreApplication::translate("FppUi", "JSON 字段重复。"));
        if (event == Json::parse_event_t::object_end) keys.pop_back();
        return true;
    });
}
QByteArray encoded(const Json& j) { return QByteArray::fromStdString(j.dump()); }
Json fromQt(const QJsonObject& j) { return parse(QJsonDocument(j).toJson(QJsonDocument::Compact), 8 * 1024 * 1024); }
QJsonObject objectQt(const Json& j) { return QJsonDocument::fromJson(encoded(j)).object(); }
void fields(const Json& j, std::initializer_list<const char*> required, std::initializer_list<const char*> optional = {}) {
    require(j.is_object(), QCoreApplication::translate("FppUi", "必须为 JSON 对象。"));
    for (const auto* key : required) require(j.contains(key), QCoreApplication::translate("FppUi", "缺少字段：%1").arg(QString::fromLatin1(key)));
    for (auto& [key, value] : j.items()) {
        (void)value;
        const auto has = [&](auto list) { return std::any_of(list.begin(), list.end(), [&](const char* k) { return key == k; }); };
        require(has(required) || has(optional), QCoreApplication::translate("FppUi", "未知字段：%1").arg(QString::fromStdString(key)));
    }
}
bool matches(const QString& value, const char* pattern) { return QRegularExpression(QString::fromLatin1(pattern)).match(value).hasMatch(); }
void array(const Json& j, std::size_t max) { require(j.is_array() && j.size() <= max, QCoreApplication::translate("FppUi", "数组无效或条目过多。")); }
QUrl https(const QString& s, bool git = false) {
    require(s.size() <= 2048 && !matches(s, R"([\s\x00-\x20\x7f\\])"), QCoreApplication::translate("FppUi", "HTTPS 地址无效。"));
    const QUrl url(s, QUrl::StrictMode);
    require(url.isValid() && url.scheme() == QStringLiteral("https") && !url.host().isEmpty() && url.userInfo().isEmpty() && !url.hasFragment() && url.port(443) == 443, QCoreApplication::translate("FppUi", "地址必须使用 HTTPS，且不能含凭据、片段或自定义端口。"));
    if (git) require(!url.hasQuery() && !s.contains('%') && matches(url.path(), R"(^/[A-Za-z0-9._~/-]+\.git$)") && !matches(url.path(), R"(/(?:\.|\.\.)(?:/|$))"), QCoreApplication::translate("FppUi", "source.repo 必须为规范的 HTTPS .git 地址。"));
    return url;
}
void reverseId(const Json& j) { validation::identifier(j, true); }
QStringList grants(const Json& manifest) {
    const auto values = validation::requiredGrants(manifest.value("permissions", Json::object()));
    QStringList out;
    for (const auto& v : values) out << QString::fromStdString(v);
    return out;
}
QString account(const RepositorySource& source) { return hash(source.location.toUtf8()); }
void validToken(const QString& token) {
    require(token.isEmpty() || (token.size() <= 4096 && matches(token, R"(^[\x21-\x7e]+$)")), QCoreApplication::translate("FppUi", "仓库 token 必须为最多 4096 个可见 ASCII 字符。"));
}
QString tokenFor(const RepositorySource& source) {
    if (!source.isGithub()) return {};
    QString value, error;
    require(readCredential(QString::fromLatin1(credentialService), account(source), &value, &error), error);
    validToken(value);
    return value;
}
void persist(QSettings& settings, const char* key, const QByteArray& value) {
    settings.setAtomicSyncRequired(true);
    settings.setValue(QString::fromLatin1(key), value);
    settings.sync();
    require(settings.status() == QSettings::NoError, QCoreApplication::translate("FppUi", "设置保存失败。"));
}

void validSkill(const AgentSkill& skill) {
    require(matches(skill.id, R"(^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$)"), QCoreApplication::translate("FppUi", "技能 ID 无效。"));
    require(!skill.name.trimmed().isEmpty() && skill.name.toUtf8().size() <= 256 && !skill.name.contains(QChar::Null), QCoreApplication::translate("FppUi", "技能名称无效或超过 256 字节。"));
    require(!skill.content.trimmed().isEmpty() && skill.content.toUtf8().size() <= maxSkillBytes && !skill.content.contains(QChar::Null), QCoreApplication::translate("FppUi", "技能正文为空或超过 32 KiB。"));
}
Json skillJson(const AgentSkill& s) { return Json{{"id", s.id.toStdString()}, {"name", s.name.toStdString()}, {"content", s.content.toStdString()}, {"enabled", s.enabled}}; }
void saveSkills(QSettings& settings, const QList<AgentSkill>& skills) {
    require(skills.size() <= maxSkillCount, QCoreApplication::translate("FppUi", "最多安装 128 条技能。"));
    qsizetype total = 0;
    QSet<QString> ids;
    Json out = Json::array();
    for (const auto& skill : skills) {
        validSkill(skill);
        require(!ids.contains(skill.id), QCoreApplication::translate("FppUi", "技能 ID 重复。"));
        ids.insert(skill.id);
        total += skill.content.toUtf8().size();
        require(total <= maxTotalSkillBytes, QCoreApplication::translate("FppUi", "技能正文总量超过 128 KiB。"));
        out.push_back(skillJson(skill));
    }
    persist(settings, agentSkillsKey, encoded(out));
}
QString yamlScalar(const QString& raw) {
    if (raw.startsWith('"')) {
        const auto j = parse(raw.toUtf8(), 8192);
        return str(j, 4096);
    }
    if (raw.startsWith('\'')) {
        require(raw.size() >= 2 && raw.endsWith('\''), QStringLiteral("YAML 引号无效。"));
        auto s = raw.mid(1, raw.size() - 2); s.replace(QStringLiteral("''"), QStringLiteral("'")); return s;
    }
    require(!raw.isEmpty() && !matches(raw, R"(^[!&*\[\]{}>|])"), QStringLiteral("技能元数据只允许纯文本标量。"));
    auto result = raw; result.remove(QRegularExpression(QStringLiteral("\\s+#.*$"))); return result.trimmed();
}
AgentSkill markdownSkill(const QByteArray& bytes, const QString& fileName) {
    require(bytes.size() <= 40 * 1024, QStringLiteral("Markdown 超过 40 KiB。"));
    auto source = QString::fromUtf8(bytes);
    require(source.toUtf8() == bytes, QStringLiteral("Markdown 必须为有效 UTF-8。"));
    if (source.startsWith(QChar(0xfeff))) source.remove(0, 1);
    source.replace(QStringLiteral("\r\n"), QStringLiteral("\n"));
    const auto lines = source.split('\n');
    QMap<QString, QString> metadata;
    qsizetype body = 0;
    if (!lines.isEmpty() && lines.front().trimmed() == QStringLiteral("---")) {
        qsizetype end = 1;
        while (end < lines.size() && lines[end].trimmed() != QStringLiteral("---")) ++end;
        require(end < lines.size() && lines.mid(0, end).join('\n').toUtf8().size() <= 8192, QStringLiteral("YAML frontmatter 缺少结束标记或超过 8 KiB。"));
        for (qsizetype i = 1; i < end; ++i) {
            const auto& line = lines[i];
            if (line.trimmed().isEmpty() || line.trimmed().startsWith('#') || line.startsWith(' ') || line.startsWith('\t')) continue;
            const auto match = QRegularExpression(QStringLiteral("^([A-Za-z][A-Za-z0-9_-]*):(?:[ \\t]*(.*))?$")).match(line);
            require(match.hasMatch(), QStringLiteral("frontmatter 必须为简单 YAML mapping。"));
            const auto key = match.captured(1);
            if (key != QStringLiteral("name") && key != QStringLiteral("description")) continue;
            require(!metadata.contains(key), QStringLiteral("技能元数据重复。"));
            auto value = match.captured(2).trimmed();
            if (QStringList{QStringLiteral(">"), QStringLiteral(">-"), QStringLiteral(">+"), QStringLiteral("|"), QStringLiteral("|-"), QStringLiteral("|+")}.contains(value)) {
                QStringList block;
                while (i + 1 < end && (lines[i + 1].trimmed().isEmpty() || lines[i + 1].startsWith(' ') || lines[i + 1].startsWith('\t'))) block << lines[++i].trimmed();
                value = block.join(value.startsWith('>') ? QStringLiteral(" ") : QStringLiteral("\n")).trimmed();
            } else value = yamlScalar(value);
            metadata.insert(key, value);
        }
        body = end + 1;
    }
    const auto normalized = QString(fileName).replace('\\', '/').split('/');
    const auto fallback = normalized.size() > 1 ? normalized[normalized.size() - 2] : QStringLiteral("imported-skill");
    const auto name = metadata.value(QStringLiteral("name"), fallback);
    const auto id = matches(name, R"(^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$)") ? name : QStringLiteral("skill-") + hash(name.toUtf8()).left(24);
    require(metadata.value(QStringLiteral("description")).toUtf8().size() <= 4096, QStringLiteral("技能描述超过 4096 字节。"));
    AgentSkill skill{id, name, lines.mid(body).join('\n').trimmed(), false}; validSkill(skill); return skill;
}

struct ZipEntry { QString path; bool directory; quint16 method; quint32 crc; quint32 compressed; quint32 size; quint32 local; quint64 payload; };
QMap<QString, QByteArray> unzip(const QByteArray& bytes, qint64 maximum = packageLimit, qint64 totalMaximum = expandedLimit, qint64 entryMaximum = moduleLimit) {
    require(bytes.size() >= 22 && bytes.size() <= maximum, QStringLiteral("ZIP 大小无效。"));
    const auto u16 = [&](quint64 at) { require(at + 2 <= quint64(bytes.size()), QStringLiteral("ZIP 被截断。")); return qFromLittleEndian<quint16>(bytes.constData() + at); };
    const auto u32 = [&](quint64 at) { require(at + 4 <= quint64(bytes.size()), QStringLiteral("ZIP 被截断。")); return qFromLittleEndian<quint32>(bytes.constData() + at); };
    qint64 eocd = -1;
    for (qint64 at = bytes.size() - 22; at >= std::max<qint64>(0, bytes.size() - 65557); --at) if (u32(at) == 0x06054b50 && at + 22 + u16(at + 20) == bytes.size()) { eocd = at; break; }
    require(eocd >= 0 && u16(eocd + 4) == 0 && u16(eocd + 6) == 0 && u16(eocd + 8) == u16(eocd + 10), QStringLiteral("ZIP 目录无效或为多卷压缩。"));
    const auto count = u16(eocd + 10);
    const quint64 central = u32(eocd + 16), centralSize = u32(eocd + 12);
    require(count > 0 && count <= 256 && central + centralSize == quint64(eocd) && centralSize != 0xffffffff && central != 0xffffffff, QStringLiteral("ZIP 目录无效、超过 256 项或为 ZIP64。"));
    QList<ZipEntry> entries;
    QMap<QString, bool> paths;
    quint64 cursor = central, expanded = 0;
    for (quint16 i = 0; i < count; ++i) {
        require(cursor + 46 <= quint64(eocd) && u32(cursor) == 0x02014b50, QStringLiteral("ZIP 中央目录被截断。"));
        const auto flags = u16(cursor + 8), method = u16(cursor + 10);
        const auto crc = u32(cursor + 16), compressed = u32(cursor + 20), size = u32(cursor + 24);
        const auto nameSize = u16(cursor + 28), extra = u16(cursor + 30), comment = u16(cursor + 32);
        const auto external = u32(cursor + 38), local = u32(cursor + 42);
        const quint64 end = cursor + 46 + nameSize + extra + comment;
        require(end <= quint64(eocd) && nameSize > 0 && u16(cursor + 34) == 0 && (flags & ~0x080e) == 0 && (flags & 1) == 0 && (method == 0 || method == 8) && size <= entryMaximum && compressed <= maximum && local != 0xffffffff, QStringLiteral("ZIP 含加密、不支持的压缩或超额条目。"));
        const auto name = bytes.mid(cursor + 46, nameSize);
        require(std::all_of(name.begin(), name.end(), [](unsigned char c) { return c < 128; }), QStringLiteral("ZIP 路径必须为可移植 ASCII。"));
        const auto original = QString::fromLatin1(name);
        const bool directory = original.endsWith('/');
        const auto path = directory ? original.chopped(1) : original;
        validation::relativePath(path.toStdString());
        const auto mode = (external >> 16) & 0xf000;
        require((mode == 0 || mode == 0x8000 || mode == 0x4000) && !(mode == 0x4000 && !directory) && !(mode == 0x8000 && directory) && !((external & 0x10) && !directory) && !(directory && (size || compressed)), QStringLiteral("ZIP 不允许链接或特殊文件。"));
        const auto key = path.toLower();
        require(!paths.contains(key), QStringLiteral("ZIP 路径重复或大小写别名。")); paths.insert(key, directory);
        expanded += size; require(expanded <= quint64(totalMaximum), QStringLiteral("ZIP 展开大小超过限制。"));
        require(quint64(local) + 30 <= central && u32(local) == 0x04034b50 && u16(local + 6) == flags && u16(local + 8) == method, QStringLiteral("ZIP 本地头不一致。"));
        const auto localName = u16(local + 26), localExtra = u16(local + 28);
        const quint64 payload = quint64(local) + 30 + localName + localExtra;
        require(localName == nameSize && payload + compressed <= central && bytes.mid(quint64(local) + 30, localName) == name, QStringLiteral("ZIP 本地文件名或数据边界不一致。"));
        require((flags & 8) || (u32(local + 14) == crc && u32(local + 18) == compressed && u32(local + 22) == size), QStringLiteral("ZIP 声明大小不一致。"));
        entries.append({path, directory, method, crc, compressed, size, local, payload}); cursor = end;
    }
    require(cursor == quint64(eocd), QStringLiteral("ZIP 目录含多余字节。"));
    for (const auto& entry : entries) {
        const auto parts = entry.path.toLower().split('/');
        for (qsizetype i = 1; i < parts.size(); ++i) require(!paths.contains(parts.mid(0, i).join('/')) || paths.value(parts.mid(0, i).join('/')), QStringLiteral("ZIP 文件不能作为父目录。"));
    }
    std::sort(entries.begin(), entries.end(), [](const auto& a, const auto& b) { return a.local < b.local; });
    quint64 previousEnd = 0;
    QMap<QString, QByteArray> files;
    for (const auto& entry : entries) {
        require(entry.local >= previousEnd, QStringLiteral("ZIP 数据重叠。")); previousEnd = entry.payload + entry.compressed;
        if (entry.directory) continue;
        QByteArray output;
        if (entry.method == 0) { require(entry.compressed == entry.size, QStringLiteral("ZIP 未压缩条目大小不一致。")); output = bytes.mid(entry.payload, entry.compressed); }
        else {
            output.resize(qsizetype(entry.size) + 1);
            z_stream stream{};
            stream.next_in = reinterpret_cast<Bytef*>(const_cast<char*>(bytes.constData() + entry.payload));
            stream.avail_in = entry.compressed;
            stream.next_out = reinterpret_cast<Bytef*>(output.data()); stream.avail_out = entry.size + 1;
            require(inflateInit2(&stream, -MAX_WBITS) == Z_OK, QStringLiteral("无法初始化 ZIP 解压。"));
            const auto status = inflate(&stream, Z_FINISH);
            const auto actual = stream.total_out, consumed = stream.total_in;
            inflateEnd(&stream);
            require(status == Z_STREAM_END && actual == entry.size && consumed == entry.compressed, QStringLiteral("ZIP 实际展开超额、被截断或含多余压缩数据。"));
            output.resize(entry.size);
        }
        require(quint32(crc32(0, reinterpret_cast<const Bytef*>(output.constData()), static_cast<uInt>(output.size()))) == entry.crc, QStringLiteral("ZIP CRC 校验失败。"));
        files.insert(entry.path, output);
    }
    return files;
}

void checkAssets(const Json& manifest, const QMap<QString, QByteArray>& files) {
    if (manifest.contains("module")) {
        const auto path = str(manifest["module"], 240);
        const auto bytes = files.value(path);
        require(files.contains(path) && bytes.size() >= 8 && bytes.size() <= moduleLimit && bytes.startsWith(QByteArray::fromHex("0061736d01000000")), QStringLiteral("声明的 WASM32 模块缺失或无效。"));
    }
    const auto basic = manifest.at("Basic_info");
    if (basic.contains("Icon") && !basic["Icon"].is_null()) {
        const auto path = str(basic["Icon"], 240);
        const auto bytes = files.value(path);
        require(!bytes.isEmpty() && bytes.size() <= 512 * 1024, QStringLiteral("声明图标缺失或超过 512 KiB。"));
        const auto extension = QFileInfo(path).suffix().toLower();
        const bool ok = (extension == QStringLiteral("png") && bytes.startsWith(QByteArray::fromHex("89504e470d0a1a0a"))) || ((extension == QStringLiteral("jpg") || extension == QStringLiteral("jpeg")) && bytes.startsWith(QByteArray::fromHex("ffd8ff"))) || (extension == QStringLiteral("gif") && (bytes.startsWith("GIF87a") || bytes.startsWith("GIF89a"))) || (extension == QStringLiteral("webp") && bytes.size() >= 12 && bytes.startsWith("RIFF") && bytes.mid(8, 4) == "WEBP");
        require(ok, QStringLiteral("图标内容与扩展名不匹配。"));
    }
}
void expectedIdentity(const Json& m, const QJsonObject& expected) {
    if (expected.isEmpty()) return;
    const auto e = fromQt(expected);
    require(m.at("id") == e.at("id") && m.at("Basic_info").at("Version") == e.at("version") && m.at("api_version") == e.at("api_version") && m.at("app_version") == e.at("app_version"), QStringLiteral("安装包身份、版本、API 或应用版本范围与市场条目不同。"));
}
fs::path pathFs(const QString& path) { return fs::path(path.toStdU16String()); }
QString pathQt(const fs::path& path) { return QString::fromStdU16String(path.u16string()); }
void noLinks(const fs::path& path) {
    for (auto part = path; !part.empty(); part = part.parent_path()) {
        std::error_code ec;
        const auto status = fs::symlink_status(part, ec);
        require(!fs::is_symlink(status), QStringLiteral("路径或父目录不能为符号链接。"));
        require(!ec || ec == std::errc::no_such_file_or_directory, QStringLiteral("无法验证存储路径。"));
        if (part == part.root_path()) break;
    }
}
fs::path rootPath(const QString& input, bool create) {
    const auto root = pathFs(input);
    require(root.is_absolute() && root.lexically_normal() == root && root != root.root_path(), QStringLiteral("插件根必须为规范的绝对私有目录。"));
    noLinks(root);
    if (create) fs::create_directories(root);
    require(fs::is_directory(root), QStringLiteral("插件安装根不存在。"));
    return root;
}
fs::path child(const fs::path& root, const QString& relative) {
    validation::relativePath(relative.toStdString());
    const auto result = root / pathFs(relative); noLinks(result); return result;
}
QByteArray readFile(const fs::path& path, qint64 maximum) {
    noLinks(path); require(fs::is_regular_file(path), QStringLiteral("存储文件缺失或不是普通文件。"));
    QFile file(pathQt(path)); require(file.open(QIODevice::ReadOnly), QStringLiteral("无法打开文件。"));
    require(file.size() >= 0 && file.size() <= maximum, QStringLiteral("文件超过大小限制。"));
    const auto result = file.read(maximum + 1);
    require(result.size() <= maximum && file.error() == QFileDevice::NoError, QStringLiteral("文件读取失败或超过限制。")); return result;
}
void writeFile(const fs::path& path, const QByteArray& bytes) {
    noLinks(path);
    QSaveFile file(pathQt(path)); file.setDirectWriteFallback(false);
    require(file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size() && file.commit(), QStringLiteral("无法原子写入插件存储。"));
}
void disableDependents(Json& records, const QString& id) {
    QSet<QString> affected{id};
    bool changed = true;
    while (changed) {
        changed = false;
        for (auto& record : records) {
            const auto current = str(record["version"]["manifest"]["id"], 128);
            if (affected.contains(current)) continue;
            for (const auto& dependency : record["version"]["manifest"].value("dependencies", Json::array())) {
                if (!affected.contains(str(dependency.at("id"), 128))) continue;
                affected.insert(current); record["enabled"] = false; record["granted_permissions"] = Json::array();
                record["last_error"] = "Dependency changed; review and re-enable this plugin."; changed = true; break;
            }
        }
    }
}
void versionRecord(const Json& v) {
    fields(v, {"directory", "manifest"}, {"module_sha256"});
    require(matches(str(v.at("directory"), 38), R"(^v_[a-f0-9-]{36}$)"), QStringLiteral("插件版本目录无效。"));
    require(v.at("manifest").is_object(), QStringLiteral("存储 manifest 无效。"));
    if (v.contains("module_sha256")) require(matches(str(v["module_sha256"], 64), R"(^[a-f0-9]{64}$)"), QStringLiteral("模块 SHA-256 无效。"));
}
Json registry(const fs::path& root) {
    const auto path = child(root, QStringLiteral("registry.json"));
    if (!fs::exists(path)) return Json{{"format_version", 1}, {"plugins", Json::array()}};
    const auto j = parse(readFile(path, moduleLimit), moduleLimit);
    fields(j, {"format_version", "plugins"});
    require(j.at("format_version").is_number_integer() && j["format_version"] == 1, QStringLiteral("不支持的插件注册表格式。")); array(j.at("plugins"), 256);
    QSet<QString> ids, directories;
    for (const auto& r : j["plugins"]) {
        fields(r, {"version", "enabled", "granted_permissions"}, {"previous", "disabled_nodes", "settings", "last_error"});
        versionRecord(r.at("version"));
        const auto id = str(r.at("version").at("manifest").at("id"), 128); reverseId(id.toStdString());
        require(!ids.contains(id) && r.at("enabled").is_boolean(), QStringLiteral("插件 ID 重复或启用值无效。")); ids.insert(id);
        for (const auto* key : {"version", "previous"}) if (r.contains(key) && !r[key].is_null()) {
            versionRecord(r[key]); const auto dir = str(r[key]["directory"], 38);
            require(!directories.contains(dir), QStringLiteral("插件版本目录重复。")); directories.insert(dir);
        }
        array(r.at("granted_permissions"), 64); QSet<QString> seen;
        for (const auto& value : r["granted_permissions"]) { const auto grant = str(value, 2048); require(!seen.contains(grant), QStringLiteral("授权重复。")); seen.insert(grant); }
        if (r.contains("disabled_nodes")) {
            array(r["disabled_nodes"], 128); QSet<QString> disabled;
            for (const auto& n : r["disabled_nodes"]) { validation::identifier(n); const auto node = str(n, 128); require(!disabled.contains(node), QStringLiteral("禁用节点重复。")); disabled.insert(node); }
        }
        if (r.contains("settings")) {
            require(r["settings"].is_object() && r["settings"].size() <= 64 && r["settings"].dump().size() <= 65536, QStringLiteral("插件设置超过限制。"));
            for (const auto& [key, value] : r["settings"].items()) { validation::identifier(key); require(value.is_string() || value.is_boolean() || value.is_number(), QStringLiteral("存储设置值必须为标量。")); }
        }
        if (r.contains("last_error") && !r["last_error"].is_null()) str(r["last_error"], 8 * 1024 * 1024, true);
    }
    return j;
}
void saveRegistry(const fs::path& root, const Json& r) { const auto bytes = encoded(r); require(bytes.size() <= moduleLimit, QStringLiteral("注册表超过 8 MiB。")); writeFile(child(root, QStringLiteral("registry.json")), bytes); }
std::unique_ptr<QLockFile> lockRoot(const fs::path& root) {
    noLinks(root / ".extension-settings.lock");
    auto lock = std::make_unique<QLockFile>(pathQt(root / ".extension-settings.lock"));
    require(lock->tryLock(0), QStringLiteral("插件存储正由另一项操作修改。")); return lock;
}
Json diskManifest(const fs::path& root, const Json& version, const QString& appVersion) {
    const auto base = child(root, QStringLiteral("packages/") + str(version["directory"], 38));
    require(fs::is_directory(base), QStringLiteral("插件版本目录缺失。"));
    const auto manifest = parse(readFile(child(base, QStringLiteral("manifest.json")), manifestLimit), manifestLimit);
    require(manifest == version.at("manifest"), QStringLiteral("已安装 manifest 与注册表不同。"));
    validation::manifest(manifest, appVersion.toStdString());
    QMap<QString, QByteArray> files;
    if (manifest.contains("module")) {
        const auto name = str(manifest["module"], 240); const auto bytes = readFile(child(base, name), moduleLimit);
        require(version.contains("module_sha256") && hash(bytes) == str(version["module_sha256"], 64), QStringLiteral("已安装模块 SHA-256 校验失败。")); files.insert(name, bytes);
    }
    if (manifest["Basic_info"].contains("Icon") && !manifest["Basic_info"]["Icon"].is_null()) {
        const auto name = str(manifest["Basic_info"]["Icon"], 240); files.insert(name, readFile(child(base, name), 512 * 1024));
    }
    checkAssets(manifest, files); return manifest;
}
Json settingsValues(const Json& manifest, const Json& saved, bool reconcile = false) {
    require(saved.is_object(), QStringLiteral("插件设置必须为对象。"));
    Json out = Json::object(); QSet<QString> known;
    for (const auto& field : manifest.value("settings", Json::object()).value("fields", Json::array())) {
        const auto key = field.at("key").get<std::string>(); known.insert(QString::fromStdString(key));
        auto candidate = field;
        if (saved.contains(key)) candidate["default"] = saved[key];
        const auto validate = [](const Json& value) {
            validation::node(Json{{"id", "settings"}, {"name", "settings"}, {"fun", ""}, {"IsLogic", false}, {"IO", {{"inputs", 1}, {"outputs", 1}}}, {"output_type", "audio"}, {"fields", Json::array({value})}});
        };
        try { validate(candidate); }
        catch (const std::exception&) { if (!reconcile) throw; candidate = field; validate(candidate); }
        out[key] = candidate["default"];
    }
    if (!reconcile) for (const auto& [key, value] : saved.items()) { (void)value; require(known.contains(QString::fromStdString(key)), QStringLiteral("未知插件设置字段。")); }
    require(out.dump().size() <= 65536, QStringLiteral("插件设置总量超过 64 KiB。")); return out;
}
// Both activation and theme discovery must verify the same dependency closure.
// A package's registry flag alone does not make its contributions available.
void verifyEnabled(const fs::path& root, const Json& records, const Json& record, const QString& appVersion,
                   std::set<std::string>& visited, std::set<std::string>& visiting) {
    const auto id = record.at("version").at("manifest").at("id").get<std::string>();
    if (visited.contains(id)) return;
    require(visiting.insert(id).second, QStringLiteral("插件依赖循环。"));
    require(record.at("enabled").get<bool>(), QStringLiteral("依赖插件尚未启用。"));
    const auto manifest = diskManifest(root, record.at("version"), appVersion);
    require(validation::supportsPlatform(manifest), QStringLiteral("此插件不支持当前操作系统，无法启用。 / Unsupported operating system."));
    (void)settingsValues(manifest, record.value("settings", Json::object()));
    auto needed = grants(manifest);
    QStringList saved;
    for (const auto& g : record.at("granted_permissions")) saved << str(g, 2048);
    saved.sort();
    needed.sort();
    require(saved == needed, QStringLiteral("依赖插件权限尚未授予。"));
    for (const auto& d : manifest.value("dependencies", Json::array())) {
        const auto dependency = std::find_if(records.cbegin(), records.cend(), [&](const Json& p) {
            return p.at("version").at("manifest").at("id") == d.at("id");
        });
        require(dependency != records.cend() && dependency->at("enabled").get<bool>(), QStringLiteral("缺少或禁用了依赖插件。"));
        verifyEnabled(root, records, *dependency, appVersion, visited, visiting);
        require(validation::versionMatches(dependency->at("version").at("manifest").at("Basic_info").at("Version").get<std::string>(),
                                           d.at("version").get<std::string>()), QStringLiteral("依赖版本不匹配。"));
    }
    visiting.erase(id);
    visited.insert(id);
}
QString commitPackage(const QString& input, const InspectedPackage& package, bool forcePlatform = false) {
    require(validation::supportsPlatform(fromQt(package.manifest)) || forcePlatform,
            QStringLiteral("此插件不支持当前操作系统，已取消安装。 / Unsupported operating system."));
    const auto root = rootPath(input, true); const auto lock = lockRoot(root);
    auto r = registry(root);
    const auto manifest = fromQt(package.manifest);
    const auto id = str(manifest["id"], 128);
    const auto packages = child(root, QStringLiteral("packages")); fs::create_directories(packages);
    QTemporaryDir staging(pathQt(packages) + QStringLiteral("/.stage-XXXXXX"));
    require(staging.isValid(), QStringLiteral("无法创建插件暂存目录。"));
    const auto stage = pathFs(staging.path());
    for (auto it = package.files.cbegin(); it != package.files.cend(); ++it) {
        const auto target = child(stage, it.key()); fs::create_directories(target.parent_path()); writeFile(target, it.value());
    }
    const auto directory = QStringLiteral("v_") + QUuid::createUuid().toString(QUuid::WithoutBraces).toLower();
    const auto destination = child(packages, directory);
    Json version{{"directory", directory.toStdString()}, {"manifest", manifest}};
    if (manifest.contains("module")) version["module_sha256"] = hash(package.files.value(str(manifest["module"], 240))).toStdString();
    Json record{{"version", version}, {"previous", nullptr}, {"enabled", false}, {"granted_permissions", Json::array()}, {"disabled_nodes", Json::array()}, {"settings", Json::object()}, {"last_error", nullptr}};
    auto& plugins = r["plugins"];
    std::optional<fs::path> retired;
    auto existing = std::find_if(plugins.begin(), plugins.end(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); });
    if (existing != plugins.end()) {
        const auto previousVersion = str((*existing)["version"]["manifest"]["Basic_info"]["Version"], 256);
        require(validation::versionMatches(manifest["Basic_info"]["Version"].get<std::string>(), ">" + previousVersion.toStdString()), QStringLiteral("仅更新版本可以替换已安装插件；恢复旧版请使用回退。"));
        if (existing->contains("previous") && !(*existing)["previous"].is_null()) retired = child(packages, str((*existing)["previous"]["directory"], 38));
        record["previous"] = (*existing)["version"]; record["settings"] = settingsValues(manifest, existing->value("settings", Json::object()), true);
        *existing = record; disableDependents(plugins, id);
    }
    else { require(plugins.size() < 256, QStringLiteral("最多安装 256 个插件。")); record["settings"] = settingsValues(manifest, Json::object()); plugins.push_back(record); }
    fs::rename(stage, destination); staging.setAutoRemove(false);
    try { saveRegistry(root, r); } catch (...) { std::error_code ignored; fs::remove_all(destination, ignored); throw; }
    // The registry commit is the mutation boundary. Cleanup cannot turn a
    // committed installation into an apparent failure and suppress revocation.
    if (retired) { std::error_code ignored; fs::remove_all(*retired, ignored); }
    return id;
}
ModuleStatus moduleChecked(const Json& m, const QList<InstalledPlugin>& installed) {
    fields(m, {"schema_version", "id", "name", "summary", "author", "version", "license", "api_version", "app_version", "tags", "source"}, {"homepage", "issues", "submodule"});
    require(m["schema_version"].is_number_integer() && m["schema_version"] == 1, QStringLiteral("市场 schema_version 必须为 1。"));
    reverseId(m["id"]);
    const auto id = str(m["id"], 128); require(!matches(id.section('.', 0, 0), R"(^(con|prn|aux|nul|com[1-9]|lpt[1-9])$)"), QStringLiteral("插件 ID 使用保留设备名称。"));
    str(m["name"], 120); str(m["summary"], 500); str(m["license"], 128);
    fields(m["author"], {"name"}, {"url"}); str(m["author"]["name"], 120);
    if (m["author"].contains("url")) https(str(m["author"]["url"], 2048));
    const auto version = str(m["version"], 128); validation::versionMatches(version.toStdString(), "*");
    const bool compatible = validation::versionMatches(plugins::hostVersion, str(m["app_version"], 256).toStdString());
    require(m["api_version"].is_number_integer() && m["api_version"] >= 1, QStringLiteral("api_version 必须为正整数。"));
    fields(m["source"], {"repo", "commit", "path"});
    const auto repo = https(str(m["source"]["repo"], 2048), true);
    require(matches(str(m["source"]["commit"], 64), R"(^(?:[0-9a-f]{40}|[0-9a-f]{64})$)"), QStringLiteral("source.commit 必须为完整小写 Git hash。"));
    const auto path = str(m["source"]["path"], 240);
    if (path != QStringLiteral(".")) for (const auto& part : path.split('/')) require(matches(part, R"(^[A-Za-z0-9_][A-Za-z0-9._-]*$)") && part != QStringLiteral(".") && part != QStringLiteral("..") && part.compare(QStringLiteral(".git"), Qt::CaseInsensitive) != 0 && !part.endsWith('.') && !matches(part.section('.', 0, 0).toLower(), R"(^(con|prn|aux|nul|com[1-9]|lpt[1-9])$)"), QStringLiteral("source.path 不安全。"));
    array(m["tags"], 10); QSet<QString> tags;
    for (const auto& t : m["tags"]) { const auto tag = str(t, 32); require(matches(tag, R"(^[a-z][a-z0-9-]*$)") && !tags.contains(tag), QStringLiteral("标签无效或重复。")); tags.insert(tag); }
    if (m.contains("submodule")) require(m["submodule"] == "modules/" + id.toStdString(), QStringLiteral("submodule 与 ID 不一致。"));
    for (const auto* key : {"homepage", "issues"}) if (m.contains(key)) https(str(m[key], 2048));
    if (m["api_version"] != plugins::hostApiVersion) return ModuleStatus::IncompatibleApi;
    if (!compatible) return ModuleStatus::IncompatibleApp;
    if (repo.host() != QStringLiteral("github.com") || repo.path().mid(1).split('/').size() != 2)
        return ModuleStatus::SourceOnly;
    const auto local = std::find_if(installed.cbegin(), installed.cend(), [&](const auto& p) { return p.id == id; });
    if (local == installed.cend()) return ModuleStatus::Installable;
    const auto current = local->version.toStdString();
    validation::versionMatches(current, "*");
    return validation::versionMatches(version.toStdString(), ">" + current)
        ? ModuleStatus::UpdateAvailable : ModuleStatus::AlreadyInstalled;
}
Json descriptorChecked(const QByteArray& bytes) {
    const auto d = parse(bytes, moduleLimit);
    fields(d, {"schema_version", "id", "name", "description", "homepage", "modules"});
    require(d["schema_version"].is_number_integer() && d["schema_version"] == 1, QStringLiteral("不支持的仓库 schema_version。"));
    reverseId(d["id"]); str(d["name"], 120); str(d["description"], 500); https(str(d["homepage"], 2048));
    require(d["modules"] == "modules.json", QStringLiteral("仓库 modules 必须为 modules.json。")); return d;
}
} // namespace

ModuleStatus moduleStatus(const QJsonObject& module, const QList<InstalledPlugin>& installed) {
    try { return moduleChecked(fromQt(module), installed); }
    catch (const std::exception&) { return ModuleStatus::Invalid; }
}

RepositorySource RepositorySource::parse(const QString& input, const QString& ref) {
    auto url = https(input.trimmed());
    require(!url.hasQuery(), QStringLiteral("仓库源不能含查询参数。"));
    QString location;
    if (url.host().compare(QStringLiteral("github.com"), Qt::CaseInsensitive) == 0) {
        auto path = url.path(); while (path.endsWith('/')) path.chop(1);
        if (path.endsWith(QStringLiteral(".git"), Qt::CaseInsensitive)) path.chop(4);
        require(matches(path, R"(^/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$)") && !path.contains('%'), QStringLiteral("请使用 GitHub 仓库首页地址。"));
        location = QStringLiteral("https://github.com") + path.toLower();
        if (location.compare(QString::fromLatin1(defaultRepository), Qt::CaseInsensitive) == 0) location = QString::fromLatin1(defaultRepository);
    } else {
        require(url.path().endsWith(QStringLiteral("/repo.json")), QStringLiteral("自定义源必须为 HTTPS repo.json 地址。"));
        url.setHost(url.host().toLower()); url.setPort(-1); location = url.toString(QUrl::FullyEncoded);
    }
    require(!ref.isEmpty() && ref.size() <= 200 && matches(ref, R"(^[A-Za-z0-9_][A-Za-z0-9_./-]*$)") && !ref.contains(QStringLiteral("..")) && !ref.endsWith('.') && !ref.endsWith(QStringLiteral(".lock")), QStringLiteral("分支或提交 ref 无效（最多 200 字符）。"));
    for (const auto& part : ref.split('/')) require(!part.isEmpty() && part != QStringLiteral(".") && part != QStringLiteral(".."), QStringLiteral("分支 ref 含不安全片段。"));
    return {location, ref};
}
bool RepositorySource::isDefault() const { return location == QString::fromLatin1(defaultRepository) && ref == QStringLiteral("main"); }
bool RepositorySource::isGithub() const { return QUrl(location).host() == QStringLiteral("github.com"); }
QString RepositorySource::key() const { return location + '@' + ref; }
QUrl RepositorySource::documentUrl(const QString& path, bool authenticated) const {
    const auto safe = parse(location, ref); (void)safe; validation::relativePath(path.toStdString());
    if (!isGithub()) return QUrl(location).resolved(QUrl(path));
    const auto repo = QUrl(location).path().mid(1);
    if (!authenticated) return QUrl(QStringLiteral("https://raw.githubusercontent.com/") + repo + '/' + ref + '/' + path);
    QUrl url(QStringLiteral("https://api.github.com/repos/") + repo + QStringLiteral("/contents/") + path);
    QUrlQuery query; query.addQueryItem(QStringLiteral("ref"), ref); url.setQuery(query); return url;
}
static void checkSourceName(const QString& name) {
    require(name.size() <= 80 && name.trimmed() == name && !matches(name, R"([\x00-\x1f\x7f])"),
            QStringLiteral("显示名称最多 80 个字符，不能含控制字符。"));
}
MarketPreferences loadMarketPreferences(QSettings& settings) {
    MarketPreferences result;
    if (!settings.contains(QString::fromLatin1(marketPreferencesKey))) return result;
    const auto j = parse(settings.value(QString::fromLatin1(marketPreferencesKey)).toByteArray(), 128 * 1024);
    fields(j, {"version", "hide_source_warning", "sources"});
    require(j["version"].is_number_integer() && j["version"] == 1 && j["hide_source_warning"].is_boolean(), QStringLiteral("市场偏好格式无效。")); array(j["sources"], 32);
    for (const auto& entry : j["sources"]) {
        fields(entry, {"location", "ref"}, {"name", "selected"});
        const auto source = RepositorySource::parse(str(entry["location"], 2048), str(entry["ref"], 200));
        if (!result.sources.contains(source)) result.sources << source;
        if (entry.contains("name")) {
            const auto name = str(entry["name"], 80);
            checkSourceName(name);
            result.names.insert(source.key(), name);
        }
        if (entry.contains("selected")) {
            require(entry["selected"].is_boolean(), QStringLiteral("软件源选择状态无效。"));
            if (!entry["selected"].get<bool>()) result.unchecked.insert(source.key());
        }
        require(result.sources.size() <= 32, QStringLiteral("最多 32 个仓库源（含默认源）。"));
    }
    result.hideSourceWarning = j["hide_source_warning"].get<bool>(); return result;
}
void saveMarketPreferences(QSettings& settings, const MarketPreferences& prefs) {
    require(!prefs.sources.isEmpty() && prefs.sources.size() <= 32 && std::any_of(prefs.sources.begin(), prefs.sources.end(), [](const auto& source) { return source.isDefault(); }), QStringLiteral("最多 32 源且必须保留默认源。"));
    Json sources = Json::array(); QSet<QString> seen;
    for (const auto& s : prefs.sources) {
        const auto canonical = RepositorySource::parse(s.location, s.ref);
        require(canonical == s && !seen.contains(s.key()), QStringLiteral("仓库源重复或未规范化。")); seen.insert(s.key());
        Json entry{{"location", s.location.toStdString()}, {"ref", s.ref.toStdString()}};
        const auto name = prefs.names.value(s.key());
        checkSourceName(name);
        if (!name.isEmpty()) entry["name"] = name.toStdString();
        if (prefs.unchecked.contains(s.key())) entry["selected"] = false;
        sources.push_back(std::move(entry));
    }
    const auto data = encoded(Json{{"version", 1}, {"hide_source_warning", prefs.hideSourceWarning}, {"sources", sources}});
    require(data.size() <= 128 * 1024, QStringLiteral("市场偏好超过大小限制。"));
    persist(settings, marketPreferencesKey, data);
}
QList<AgentSkill> loadAgentSkills(QSettings& settings) {
    if (!settings.contains(QString::fromLatin1(agentSkillsKey))) return {};
    const auto json = parse(settings.value(QString::fromLatin1(agentSkillsKey)).toByteArray(), 2 * 1024 * 1024); array(json, maxSkillCount);
    QList<AgentSkill> result; QSet<QString> seen; qsizetype total = 0;
    for (const auto& entry : json) {
        fields(entry, {"id", "name", "content", "enabled"}); require(entry["enabled"].is_boolean(), QStringLiteral("技能 enabled 必须为布尔值。"));
        AgentSkill s{str(entry["id"], 128), str(entry["name"], 256), str(entry["content"], maxSkillBytes), entry["enabled"].get<bool>()}; validSkill(s);
        require(!seen.contains(s.id), QCoreApplication::translate("FppUi", "技能 ID 重复。")); seen.insert(s.id); total += s.content.toUtf8().size();
        require(total <= maxTotalSkillBytes, QCoreApplication::translate("FppUi", "技能正文总量超过 128 KiB。")); result << s;
    }
    return result;
}
QList<AgentSkill> parseSkillImport(const QByteArray& bytes, const QString& fileName) {
    require(!bytes.isEmpty() && bytes.size() <= skillImportLimit, QStringLiteral("技能导入文件为空或超过 2 MiB。"));
    QList<AgentSkill> result;
    if (fileName.endsWith(QStringLiteral(".md"), Qt::CaseInsensitive)) result << markdownSkill(bytes, fileName);
    else if (fileName.endsWith(QStringLiteral(".zip"), Qt::CaseInsensitive)) {
        const auto files = unzip(bytes, skillImportLimit, skillImportLimit, skillImportLimit);
        for (auto it = files.cbegin(); it != files.cend(); ++it) if (it.key().section('/', -1) == QStringLiteral("SKILL.md")) result << markdownSkill(it.value(), it.key());
        require(!result.isEmpty() && result.size() <= 32, QStringLiteral("ZIP 必须含 1 到 32 个 SKILL.md。"));
    } else {
        require(fileName.endsWith(QStringLiteral(".json"), Qt::CaseInsensitive), QStringLiteral("请选择技能 JSON、Markdown 或 ZIP。"));
        const auto pack = parse(bytes, skillImportLimit); fields(pack, {"kind", "schema_version", "id", "name", "skills"});
        require(pack["kind"] == "ffmpegpp.agent-skills" && pack["schema_version"].is_number_integer() && pack["schema_version"] == 1, QStringLiteral("技能包 kind 或 schema_version 无效。"));
        const AgentSkill identity{str(pack["id"], 128), str(pack["name"], 256), QStringLiteral("identity"), false}; validSkill(identity);
        array(pack["skills"], 32); require(!pack["skills"].empty(), QStringLiteral("技能包至少需要一项。"));
        for (const auto& item : pack["skills"]) {
            fields(item, {"id", "name", "instructions"}, {"description"});
            if (item.contains("description")) require(str(item["description"], 4096, true).toUtf8().size() <= 4096, QStringLiteral("描述超过 4096 字节。"));
            result << AgentSkill{str(item["id"], 128), str(item["name"], 256), str(item["instructions"], maxSkillBytes), false};
        }
    }
    qsizetype total = 0; QSet<QString> ids;
    for (const auto& s : result) { validSkill(s); require(!ids.contains(s.id), QStringLiteral("技能包 ID 重复。")); ids.insert(s.id); total += s.content.toUtf8().size(); }
    require(total <= maxTotalSkillBytes, QStringLiteral("技能包正文总量超过 128 KiB。")); return result;
}
int importAgentSkills(QSettings& settings, const QList<AgentSkill>& incoming) {
    auto skills = loadAgentSkills(settings); QSet<QString> ids; for (const auto& s : skills) ids.insert(s.id);
    int added = 0;
    for (auto skill : incoming) { validSkill(skill); if (ids.contains(skill.id)) continue; skill.enabled = false; skills << skill; ids.insert(skill.id); ++added; }
    saveSkills(settings, skills); return added;
}
void setAgentSkillEnabled(QSettings& settings, const QString& id, bool enabled) {
    auto skills = loadAgentSkills(settings); const auto it = std::find_if(skills.begin(), skills.end(), [&](const auto& s) { return s.id == id; }); require(it != skills.end(), QStringLiteral("技能不存在。")); it->enabled = enabled; saveSkills(settings, skills);
}
void removeAgentSkill(QSettings& settings, const QString& id) {
    auto skills = loadAgentSkills(settings); const auto count = skills.removeIf([&](const auto& s) { return s.id == id; }); require(count > 0, QStringLiteral("技能不存在。")); saveSkills(settings, skills);
}
InspectedPackage inspectPluginPackage(const QByteArray& bytes, const QJsonObject& expected, const QString& appVersion) {
    const auto files = unzip(bytes); require(files.contains(QStringLiteral("manifest.json")), QStringLiteral("安装包根目录缺少 manifest.json。"));
    const auto m = parse(files.value(QStringLiteral("manifest.json")), manifestLimit);
    validation::manifest(m, appVersion.toStdString()); checkAssets(m, files); expectedIdentity(m, expected);
    return {objectQt(m), files, grants(m)};
}
QList<InstalledPlugin> installedPlugins(const QString& input) {
    const auto path = pathFs(input); noLinks(path); if (!fs::exists(path)) return {};
    const auto root = rootPath(input, false); const auto r = registry(root); QList<InstalledPlugin> out;
    for (const auto& p : r["plugins"]) {
        const auto& v = p["version"];
        const auto& m = v["manifest"];
        const auto& info = m.at("Basic_info");
        out << InstalledPlugin{str(m.at("id"), 128), str(info.at("Name"), 120), str(info.at("Version"), 256),
            str(v["directory"], 38), p["enabled"].get<bool>(), grants(m),
            info.contains("Summary") && info["Summary"].is_string() ? str(info["Summary"], 4096, true) : QString{},
            info.contains("Icon") && info["Icon"].is_string() ? str(info["Icon"], 240) : QString{}, validation::supportsPlatform(m),
            objectQt(info), (m.contains("Node_info") && !m["Node_info"].empty()) || m.contains("settings")};
    }
    return out;
}
QList<PluginDetails> enabledContributions(const QString& input) {
    if (input.isEmpty() || !fs::exists(pathFs(input))) return {};
    const auto root = rootPath(input, false);
    const auto snapshot = registry(root);
    const auto& records = snapshot.at("plugins");
    QList<PluginDetails> result;
    std::set<std::string> visited;
    for (const auto& record : records) {
        if (!record.at("enabled").get<bool>()) continue;
        const auto& version = record.at("version");
        const auto& m = version.at("manifest");
        std::set<std::string> visiting;
        try {
            verifyEnabled(root, records, record, QString::fromLatin1(plugins::hostVersion), visited, visiting);
            PluginDetails item{objectQt(m), objectQt(settingsValues(m, record.value("settings", Json::object()))), {}, str(version.at("directory"), 38)};
            for (const auto& node : record.value("disabled_nodes", Json::array())) item.disabledNodes << str(node, 128);
            result << item;
        } catch (const std::exception&) { continue; } // Isolate unavailable packages and their dependents.
    }
    require(registry(root) == snapshot, QStringLiteral("插件已变化，请刷新后重试。"));
    return result;
}
QList<PluginTheme> enabledPluginThemes(const QString& input, const QString& locale) {
    if (input.isEmpty()) return {};
    const auto path = pathFs(input);
    noLinks(path);
    if (!fs::exists(path)) return {};
    const auto root = rootPath(input, false);
    const auto snapshot = registry(root);
    const auto& records = snapshot.at("plugins");
    std::set<std::string> visited, visiting;
    QList<PluginTheme> themes;
    for (const auto& record : records) {
        const auto& version = record.at("version");
        const auto& manifest = version.at("manifest");
        if (!record.at("enabled").get<bool>() || !manifest.contains("themes")) continue;
        verifyEnabled(root, records, record, QString::fromLatin1(plugins::hostVersion), visited, visiting);
        for (const auto& theme : manifest.at("themes")) {
            themes << PluginTheme{str(manifest.at("id"), 128), str(manifest.at("Basic_info").at("Name"), 120),
                                  str(version.at("directory"), 38), str(theme.at("id"), 128),
                                  QString::fromStdString(validation::themeName(theme.at("name"), locale.toStdString())),
                                  objectQt(theme.at("values"))};
        }
    }
    if (!themes.isEmpty()) require(registry(root) == snapshot, QStringLiteral("插件已变化，请刷新后重试。"));
    return themes;
}
QString installPluginPackage(const QString& root, const QByteArray& bytes, const QJsonObject& expected, const QString& appVersion, bool forcePlatform) { return commitPackage(root, inspectPluginPackage(bytes, expected, appVersion), forcePlatform); }
void setPluginEnabled(const QString& input, const QString& id, bool enabled, const QStringList& explicitGrants, const QString& appVersion) {
    const auto root = rootPath(input, false); const auto lock = lockRoot(root); auto r = registry(root); auto& list = r["plugins"];
    auto it = std::find_if(list.begin(), list.end(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); }); require(it != list.end(), QStringLiteral("插件不存在。"));
    if (enabled) {
        auto requested = grants(it->at("version").at("manifest"));
        auto actual = explicitGrants;
        actual.sort();
        requested.sort();
        require(actual == requested, QStringLiteral("启用必须明确授予所有且仅声明的权限。"));
        (*it)["enabled"] = true; (*it)["granted_permissions"] = Json::array(); for (const auto& g : actual) (*it)["granted_permissions"].push_back(g.toStdString());
        std::set<std::string> visiting, visited;
        verifyEnabled(root, list, *it, appVersion, visited, visiting);
    } else {
        (*it)["enabled"] = false; (*it)["granted_permissions"] = Json::array(); disableDependents(list, id);
    }
    saveRegistry(root, r);
}
void removePlugin(const QString& input, const QString& id) {
    const auto root = rootPath(input, false); const auto lock = lockRoot(root); auto r = registry(root); auto& list = r["plugins"];
    auto it = std::find_if(list.begin(), list.end(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); }); require(it != list.end(), QStringLiteral("插件不存在。"));
    for (const auto& p : list) if (p["enabled"].get<bool>() && p["version"]["manifest"]["id"] != id.toStdString()) for (const auto& d : p["version"]["manifest"].value("dependencies", Json::array())) require(d["id"] != id.toStdString(), QStringLiteral("仍有启用插件依赖此项。"));
    QList<fs::path> directories;
    for (const auto* key : {"version", "previous"}) if (it->contains(key) && !(*it)[key].is_null()) {
        const auto path = child(root, QStringLiteral("packages/") + str((*it)[key]["directory"], 38));
        if (fs::exists(path)) { require(fs::is_directory(path), QStringLiteral("插件目录类型无效。")); for (const auto& e : fs::recursive_directory_iterator(path)) require(!e.is_symlink() && (e.is_directory() || e.is_regular_file()), QStringLiteral("插件目录含链接或特殊文件，拒绝递归删除。")); directories << path; }
    }
    list.erase(it); saveRegistry(root, r);
    // Logical removal has committed; leftover files never restore authorization.
    for (const auto& path : directories) { std::error_code ignored; fs::remove_all(path, ignored); }
}


PluginDetails pluginDetails(const QString& input, const QString& id, const QString& appVersion) {
    const auto root = rootPath(input, false); const auto r = registry(root);
    const auto& records = r["plugins"];
    const auto it = std::find_if(records.cbegin(), records.cend(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); });
    require(it != records.cend(), QStringLiteral("插件不存在。")); const auto m = diskManifest(root, (*it)["version"], appVersion);
    PluginDetails out{objectQt(m), objectQt(settingsValues(m, it->value("settings", Json::object()))), {}, str((*it)["version"]["directory"], 38), it->contains("previous") && !(*it)["previous"].is_null()};
    for (const auto& node : it->value("disabled_nodes", Json::array())) out.disabledNodes << str(node, 128);
    return out;
}
void rollbackPlugin(const QString& input, const QString& id, const QString& appVersion) {
    const auto root = rootPath(input, false); const auto lock = lockRoot(root); auto r = registry(root); auto& list = r["plugins"];
    auto it = std::find_if(list.begin(), list.end(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); });
    require(it != list.end() && it->contains("previous") && !(*it)["previous"].is_null(), QStringLiteral("没有可回退的上一版本。"));
    const auto m = diskManifest(root, (*it)["previous"], appVersion); require(m["id"] == id.toStdString(), QStringLiteral("回退插件身份不一致。"));
    require(validation::supportsPlatform(m), QStringLiteral("上一版本不支持当前系统。 / Incompatible previous version."));
    const auto values = settingsValues(m, it->value("settings", Json::object()), true);
    std::swap((*it)["version"], (*it)["previous"]); (*it)["enabled"] = false; (*it)["granted_permissions"] = Json::array(); (*it)["disabled_nodes"] = Json::array(); (*it)["settings"] = values; (*it)["last_error"] = nullptr;
    disableDependents(list, id); saveRegistry(root, r);
}
void setPluginNodeEnabled(const QString& input, const QString& id, const QString& nodeId, bool enabled, const QString& expectedDirectory) {
    const auto root = rootPath(input, false); const auto lock = lockRoot(root); auto r = registry(root); auto& list = r["plugins"];
    auto it = std::find_if(list.begin(), list.end(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); }); require(it != list.end(), QStringLiteral("插件不存在。"));
    require(expectedDirectory.isEmpty() || (*it)["version"]["directory"] == expectedDirectory.toStdString(), QStringLiteral("插件已变化，请重新打开节点设置。"));
    const auto m = diskManifest(root, (*it)["version"], QString::fromLatin1(plugins::hostVersion)); const auto nodes = m.value("Node_info", Json::array());
    require(std::any_of(nodes.begin(), nodes.end(), [&](const Json& node) { return node["id"] == nodeId.toStdString(); }), QStringLiteral("插件未声明此节点。"));
    auto disabled = it->value("disabled_nodes", Json::array()); auto node = std::find(disabled.begin(), disabled.end(), nodeId.toStdString());
    if (enabled && node != disabled.end()) disabled.erase(node); else if (!enabled && node == disabled.end()) disabled.push_back(nodeId.toStdString());
    (*it)["disabled_nodes"] = std::move(disabled); saveRegistry(root, r);
}
void updatePluginSettings(const QString& input, const QString& id, const QJsonObject& patch, const QString& expectedDirectory) {
    const auto root = rootPath(input, false); const auto lock = lockRoot(root); auto r = registry(root); auto& list = r["plugins"];
    auto it = std::find_if(list.begin(), list.end(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); }); require(it != list.end(), QStringLiteral("插件不存在。"));
    require(expectedDirectory.isEmpty() || (*it)["version"]["directory"] == expectedDirectory.toStdString(), QStringLiteral("插件已变化，请重新打开设置。"));
    const auto m = diskManifest(root, (*it)["version"], QString::fromLatin1(plugins::hostVersion)); auto saved = it->value("settings", Json::object());
    saved.update(fromQt(patch)); (*it)["settings"] = settingsValues(m, saved); saveRegistry(root, r);
}
void resetPluginSettings(const QString& input, const QString& id, const QString& expectedDirectory) {
    const auto root = rootPath(input, false); const auto lock = lockRoot(root); auto r = registry(root); auto& list = r["plugins"];
    auto it = std::find_if(list.begin(), list.end(), [&](const Json& p) { return p["version"]["manifest"]["id"] == id.toStdString(); }); require(it != list.end(), QStringLiteral("插件不存在。"));
    require(expectedDirectory.isEmpty() || (*it)["version"]["directory"] == expectedDirectory.toStdString(), QStringLiteral("插件已变化，请重新打开设置。"));
    const auto m = diskManifest(root, (*it)["version"], QString::fromLatin1(plugins::hostVersion)); (*it)["settings"] = settingsValues(m, Json::object()); saveRegistry(root, r);
}

struct ExtensionService::State {
    struct Response { int status = 0; QByteArray bytes; };
    struct Asset { QString name; QUrl url; qint64 size = 0; QString digest; qint64 id = 0; };
    ExtensionService* owner;
    QString root;
    Limits limits;
    QPointer<QNetworkAccessManager> manager;
    QPointer<QNetworkReply> reply;
    QTimer timer;
    bool active = false;
    quint64 generation = 0;
    QString token;
    RepositorySource packageSource;
    QJsonObject module;
    QList<Asset> assets;
    Asset packageAsset;
    QByteArray downloaded;
    QList<Asset> checksums;
    InspectedPackage pinned;
    QStringList pendingPaths;
    qint64 pinnedTotal = 0;
    QMap<QString, QString> repositoryIdentities;
    QStringList diagnostics;
    QString requestHost;
    QString requestPath;
    QString fallbackReason;
    QString diagnosticPath(const QUrl& url) const {
        // Long pinned commits can make an otherwise safe resource path look
        // like a serialized payload to the shared log scrubber.
        auto path = url.path().left(300);
        if (!token.isEmpty()) path.replace(token, QStringLiteral("<redacted>"));
        path.replace(QRegularExpression(QStringLiteral(R"(/([0-9a-f]{40}|[0-9a-f]{64})(?=/|$))")),
                     QStringLiteral("/<commit>"));
        const auto safe = sanitizedLogMessage(path);
        return safe.startsWith('[') ? QStringLiteral("<redacted-path>") : safe;
    }
    void logRequest(const QString& message, bool error = false) {
        auto redacted = message;
        if (!token.isEmpty()) redacted.replace(token, QStringLiteral("<redacted>"));
        const auto safe = sanitizedLogMessage(redacted);
        const auto line = QDateTime::currentDateTime().toString(Qt::ISODateWithMs) + QStringLiteral(" · ") + safe;
        diagnostics << line;
        while (diagnostics.size() > 200) diagnostics.removeFirst();
        recordApplicationLog(safe, QStringLiteral("plugins"), error ? QStringLiteral("error") : QStringLiteral("info"));
        emit owner->requestLogged(line);
    }
    static QString connectionError(QNetworkReply::NetworkError error) {
        switch (error) {
        case QNetworkReply::HostNotFoundError: return QStringLiteral("DNS lookup failed");
        case QNetworkReply::ConnectionRefusedError: return QStringLiteral("Connection refused");
        case QNetworkReply::TimeoutError: return QStringLiteral("Connection timed out");
        case QNetworkReply::SslHandshakeFailedError: return QStringLiteral("TLS handshake failed");
        case QNetworkReply::ProxyConnectionRefusedError: return QStringLiteral("Proxy connection refused");
        case QNetworkReply::ProxyConnectionClosedError: return QStringLiteral("Proxy connection closed");
        case QNetworkReply::ProxyNotFoundError: return QStringLiteral("Proxy host not found");
        case QNetworkReply::ProxyTimeoutError: return QStringLiteral("Proxy timed out");
        case QNetworkReply::ProxyAuthenticationRequiredError: return QStringLiteral("Proxy authentication required");
        case QNetworkReply::AuthenticationRequiredError: return QStringLiteral("Server authentication required");
        case QNetworkReply::ContentNotFoundError: return QStringLiteral("Resource not found");
        case QNetworkReply::RemoteHostClosedError: return QStringLiteral("Remote host closed connection");
        case QNetworkReply::OperationCanceledError: return QStringLiteral("Request cancelled");
        case QNetworkReply::NoError: return QStringLiteral("None");
        default: return QStringLiteral("Network error %1").arg(int(error));
        }
    }

    State(ExtensionService* q, QString path, Limits l, QNetworkAccessManager* network)
        : owner(q), root(std::move(path)), limits(l), manager(network ? network : new QNetworkAccessManager(q)) {
        require(limits.requestTimeoutMs > 0 && limits.requestTimeoutMs <= 30000 && limits.jsonBytes > 0 && limits.jsonBytes <= moduleLimit && limits.packageBytes > 0 && limits.packageBytes <= packageLimit, QStringLiteral("网络限制只能比生产默认值更严格。"));
#ifndef QT_NO_NETWORKPROXY
        if (!network) manager->setProxyFactory(new SystemProxyFactory);
#endif
        timer.setSingleShot(true);
        QObject::connect(&timer, &QTimer::timeout, owner, [this] {
            logRequest(QStringLiteral("Request timeout host=%1 resource=%2 after_ms=%3")
                .arg(requestHost, requestPath).arg(limits.requestTimeoutMs), true);
            finish(false, QStringLiteral("请求 %1 %2 超时（%3 毫秒）。请检查该域名的代理、DNS 和防火墙。 / Request timed out.")
                .arg(requestHost, requestPath).arg(limits.requestTimeoutMs));
        });
    }
    ~State() { stopReply(); token.fill(QChar::Null); }
    void stopReply() {
        timer.stop();
        if (reply) { QObject::disconnect(reply, nullptr, owner, nullptr); reply->abort(); reply->deleteLater(); reply.clear(); }
    }
    bool begin() {
        if (active) { emit owner->operationFinished(false, QStringLiteral("已有扩展操作正在进行，请先取消。")); return false; }
        fallbackReason.clear(); requestHost.clear(); requestPath.clear();
        active = true; const auto gen = ++generation; emit owner->busyChanged(true); return active && gen == generation;
    }
    void finish(bool ok, const QString& text) {
        if (!active) return;
        const auto details = !ok && !fallbackReason.isEmpty() ? fallbackReason + '\n' + text : text;
        logRequest((ok ? QStringLiteral("Operation completed · ") : QStringLiteral("Operation failed · ")) + details, !ok);
        active = false; ++generation; stopReply(); token.fill(QChar::Null); token.clear();
        downloaded.clear(); pinned = {}; pendingPaths.clear(); checksums.clear(); assets.clear();
        emit owner->busyChanged(false); emit owner->operationFinished(ok, details);
    }
    void request(const QUrl& initial, qint64 maximum, const QString& credential, const QByteArray& accept, std::function<void(Response)> callback, int redirects = 0, std::shared_ptr<QElapsedTimer> elapsed = {}) {
        require(active, QStringLiteral("扩展请求已取消。"));
        https(initial.toString(QUrl::FullyEncoded)); validToken(credential);
        require(credential.isEmpty() || initial.host() == QStringLiteral("api.github.com"), QStringLiteral("凭据只允许发送给 GitHub API。"));
        require(manager, QStringLiteral("网络服务已关闭。"));
        requestHost = initial.host(); requestPath = diagnosticPath(initial);
        if (redirects == 0) logRequest(networkRuntimeSummary());
        if (!elapsed) { elapsed = std::make_shared<QElapsedTimer>(); elapsed->start(); }
        const auto left = limits.requestTimeoutMs - elapsed->elapsed(); require(left > 0, QStringLiteral("插件源请求超时。"));
        QStringList proxyRoutes;
#ifndef QT_NO_NETWORKPROXY
        const auto proxies = manager->proxyFactory() ? manager->proxyFactory()->queryProxy(QNetworkProxyQuery(initial)) : QList<QNetworkProxy>{manager->proxy()};
        for (const auto& proxy : proxies) {
            const auto type = proxy.type();
            if (type == QNetworkProxy::NoProxy) proxyRoutes << QStringLiteral("direct");
            else if (type == QNetworkProxy::DefaultProxy) proxyRoutes << QStringLiteral("application-default");
            else proxyRoutes << QStringLiteral("%1 %2 port=%3").arg(type == QNetworkProxy::Socks5Proxy ? QStringLiteral("SOCKS5") : QStringLiteral("HTTP"), proxy.hostName()).arg(proxy.port());
        }
#endif
        logRequest(QStringLiteral("GET host=%1 resource=%2 auth=%3 proxy_candidates=%4 timeout_ms=%5 redirect=%6")
            .arg(initial.host(), diagnosticPath(initial), credential.isEmpty() ? QStringLiteral("none") : QStringLiteral("present"),
                proxyRoutes.isEmpty() ? QStringLiteral("system-default") : proxyRoutes.join(QStringLiteral(" / "))).arg(left).arg(redirects));
        QNetworkRequest req(initial);
        req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
        req.setAttribute(QNetworkRequest::CacheSaveControlAttribute, false);
        req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
        req.setTransferTimeout(int(left));
        req.setAttribute(QNetworkRequest::MaximumDownloadBufferSizeAttribute, maximum + 1);
        req.setRawHeader("User-Agent", "FFmpegPlusPlus-Qt-Marketplace/1");
        req.setRawHeader("Accept", accept);
        req.setRawHeader("Accept-Encoding", "identity");
        if (!credential.isEmpty()) req.setRawHeader("Authorization", QByteArray("Bearer ") + credential.toLatin1());
        reply = manager->get(req);
        reply->setReadBufferSize(std::min<qint64>(maximum + 1, 64 * 1024));
        const QPointer<QNetworkReply> current = reply;
        const auto gen = generation;
        const auto bytes = std::make_shared<QByteArray>();
        timer.start(int(left));
        const auto checkLength = [this, current, maximum, gen] {
            if (!active || gen != generation || !current) return;
            bool valid = false; const auto length = current->header(QNetworkRequest::ContentLengthHeader).toLongLong(&valid);
            if (valid && (length < 0 || length > maximum)) finish(false, QStringLiteral("插件源声明的响应超过大小限制。"));
            else if (!current->rawHeader("Content-Encoding").isEmpty() && current->rawHeader("Content-Encoding").toLower() != "identity") finish(false, QStringLiteral("插件源忽略 identity 编码，拒绝不透明压缩响应。"));
        };
        QObject::connect(current, &QNetworkReply::metaDataChanged, owner, checkLength);
        QObject::connect(current, &QIODevice::readyRead, owner, [this, current, bytes, maximum, gen, checkLength] {
            if (!active || gen != generation || !current) return;
            checkLength();
            if (!active || gen != generation) return;
            const auto chunk = current->read(maximum + 1 - bytes->size()); bytes->append(chunk);
            if (bytes->size() > maximum || (bytes->size() == maximum && current->bytesAvailable() > 0)) { finish(false, QStringLiteral("插件源响应超过大小限制。")); return; }
            if (current->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() == 200)
                emit owner->downloadProgress(bytes->size(), current->header(QNetworkRequest::ContentLengthHeader).toLongLong());
        });
        QObject::connect(current, &QNetworkReply::finished, owner, [this, current, bytes, maximum, credential, accept, callback = std::move(callback), initial, redirects, elapsed, gen, checkLength]() mutable {
            if (!active || gen != generation || !current) return;
            try {
                checkLength(); if (!active || gen != generation) return;
                bytes->append(current->read(maximum + 1 - bytes->size()));
                require(bytes->size() <= maximum && current->bytesAvailable() == 0, QStringLiteral("插件源响应超过大小限制。"));
                const auto status = current->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
                const auto target = current->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
                const auto networkError = current->error();
                auto detail = QStringLiteral("Response host=%1 resource=%2 HTTP=%3 network=%4 elapsed_ms=%5 bytes=%6")
                    .arg(initial.host(), diagnosticPath(initial)).arg(status).arg(connectionError(networkError)).arg(elapsed->elapsed()).arg(bytes->size());
                for (const auto* header : {"X-RateLimit-Remaining", "X-RateLimit-Reset", "Retry-After"}) {
                    bool numeric = false;
                    const auto value = current->rawHeader(header).toLongLong(&numeric);
                    if (numeric) detail += QStringLiteral(" %1=%2").arg(QString::fromLatin1(header)).arg(value);
                }
                logRequest(detail, status >= 400 || (networkError != QNetworkReply::NoError && !status));
                if (networkError != QNetworkReply::NoError && !status)
                    logRequest(QStringLiteral("Network detail · ") + current->errorString().left(512), true);
                bool declared = false; const auto length = current->header(QNetworkRequest::ContentLengthHeader).toLongLong(&declared);
                QObject::disconnect(current, nullptr, owner, nullptr); timer.stop(); reply.clear(); current->deleteLater();
                if (status == 301 || status == 302 || status == 303 || status == 307 || status == 308) {
                    const auto next = initial.resolved(target);
                    const auto assetPrefix = QStringLiteral("/repos/") + QUrl(packageSource.location).path().mid(1) + QStringLiteral("/releases/assets/");
                    const auto originalResource = QRegularExpression(QStringLiteral(R"(^/(?:repos/[^/]+/[^/]+|repositories/[1-9][0-9]*)(/.*)$)")).match(initial.path());
                    const auto canonicalResource = QRegularExpression(QStringLiteral(R"(^/repositories/[1-9][0-9]*(/.*)$)")).match(next.path());
                    const bool canonicalApi = initial.host() == QStringLiteral("api.github.com") && next.host() == initial.host() &&
                        next.scheme() == QStringLiteral("https") && originalResource.hasMatch() && canonicalResource.hasMatch() &&
                        originalResource.captured(1) == canonicalResource.captured(1) && initial.query() == next.query();
                    // Contents reads must retain the selected file and fixed
                    // ref even when the repository is publicly readable.
                    const bool contentsApi = initial.host() == QStringLiteral("api.github.com") &&
                        originalResource.hasMatch() && originalResource.captured(1).startsWith(QStringLiteral("/contents/"));
                    const bool numericAsset = QRegularExpression(QStringLiteral(R"(^/repositories/[1-9][0-9]*/releases/assets/[1-9][0-9]*$)")).match(initial.path()).hasMatch();
                    const bool signedAsset = initial.host() == QStringLiteral("api.github.com") &&
                        (initial.path().startsWith(assetPrefix) || numericAsset) && accept == "application/octet-stream" &&
                        QStringList{QStringLiteral("release-assets.githubusercontent.com"), QStringLiteral("objects.githubusercontent.com"),
                                    QStringLiteral("github-releases.githubusercontent.com")}.contains(next.host());
                    require((credential.isEmpty() || signedAsset || canonicalApi) && redirects < 3 && !target.isEmpty(), QStringLiteral("拒绝跨资源认证重定向或过多重定向。"));
                    require(!contentsApi || canonicalApi, QStringLiteral("拒绝改变固定提交或文件路径的 Contents API 重定向。"));
                    // GitHub's asset API returns a signed CDN URL. Authorization
                    // belongs to the API request and must never reach the CDN.
                    // Renamed repositories may first normalize to their numeric
                    // API ID. Only the same resource and ref may retain sign-in.
                    request(next, maximum, canonicalApi ? credential : QString{}, accept, std::move(callback), redirects + 1, elapsed); return;
                }
                if (!status && networkError != QNetworkReply::NoError && !QSslSocket::supportsSsl())
                    fail(missingTlsRuntimeMessage());
                require(status != 0 && (networkError == QNetworkReply::NoError || status >= 400),
                    QStringLiteral("插件源网络请求失败：%1（错误码 %2）。请查看请求日志，检查代理、DNS 或 TLS 证书。 / Source connection failed: %1 (%2). See request logs.").arg(connectionError(networkError)).arg(int(networkError)));
                if (status == 200 && declared) require(length == bytes->size(), QStringLiteral("插件源响应不完整。"));
                callback(Response{status, *bytes});
            } catch (const std::exception& e) { finish(false, errorText(e)); }
        });
    }
    void ok(const Response& r) {
        if (r.status == 200) return;
        const auto reason = r.status == 401 ? QStringLiteral("认证失败，请检查软件源凭据。 / Authentication failed.") :
            r.status == 403 ? QStringLiteral("权限不足或访问受限，请检查仓库权限与 API 限流信息。 / Access denied or rate limited.") :
            r.status == 404 ? QStringLiteral("文件、分支或仓库不存在，也可能为未授权的私有仓库。 / Resource missing or private repository requires authentication.") :
            r.status == 407 ? QStringLiteral("代理服务器要求认证。 / Proxy authentication required.") :
            r.status == 429 ? QStringLiteral("请求过于频繁，请稍后重试。 / Too many requests.") :
            r.status >= 500 ? QStringLiteral("软件源或代理服务器异常，请稍后重试。 / Source or proxy server error.") : QStringLiteral("请查看请求日志。 / See request logs.");
        fail(QStringLiteral("插件源返回 HTTP %1。%2").arg(r.status).arg(reason));
    }
    void prepareToken(const RepositorySource& source, std::function<void()> continuation) {
        if (!source.isGithub()) { token.clear(); continuation(); return; }
        struct Result { QString value; QString error; };
        const auto gen = generation;
        auto* watcher = new QFutureWatcher<Result>(owner);
        QObject::connect(watcher, &QFutureWatcher<Result>::finished, owner, [this, watcher, gen, continuation = std::move(continuation)]() mutable {
            auto result = watcher->result(); watcher->deleteLater();
            if (!active || gen != generation) { result.value.fill(QChar::Null); return; }
            try {
                if (!result.error.isEmpty()) {
                    result.value.fill(QChar::Null);
                    logRequest(QStringLiteral("System sign-in storage is unavailable. Trying public GitHub access. Unlock the system keyring for private repositories."));
                    token.clear();
                } else token = std::move(result.value);
                continuation();
            } catch (const std::exception& e) { finish(false, errorText(e)); }
        });
        watcher->setFuture(QtConcurrent::run([source] {
            try { return Result{tokenFor(source), {}}; }
            catch (const std::exception& e) { return Result{{}, errorText(e)}; }
        }));
    }
    bool stage(Stage value) {
        const auto gen = generation;
        emit owner->stageChanged(value);
        return active && gen == generation;
    }
    void document(const RepositorySource& source, const QString& file, std::function<void(const QByteArray&)> receive, bool api = false) {
        const bool useApi = api || !token.isEmpty();
        request(source.documentUrl(file, useApi), limits.jsonBytes, token, "application/vnd.github.raw+json",
                [this, source, file, useApi, receive = std::move(receive)](Response response) {
            // Raw GitHub can cache a miss. Retry this exact path and ref through
            // the contents API. Authenticated requests always start on the API.
            if (response.status == 404 && source.isGithub() && !useApi) {
                logRequest(QStringLiteral("Raw endpoint returned HTTP 404. Retrying the same resource through the GitHub Contents API."));
                document(source, file, receive, true);
                return;
            }
            try {
                ok(response);
                receive(response.bytes);
            } catch (const Json::parse_error&) {
                finish(false, file + QStringLiteral(" · 响应不是有效的 JSON。"));
            } catch (const std::exception& e) {
                finish(false, file + QStringLiteral(" · ") + errorText(e));
            }
        });
    }
    void load(const RepositorySource& source) {
        if (!stage(Stage::Connecting)) return;
        const auto checked = RepositorySource::parse(source.location, source.ref);
        prepareToken(checked, [this, checked] {
            document(checked, QStringLiteral("repo.json"), [this, checked](const QByteArray& bytes) {
                const auto descriptor = descriptorChecked(bytes);
                const auto identity = str(descriptor["id"], 128);
                require(!repositoryIdentities.contains(checked.key()) || repositoryIdentities[checked.key()] == identity, QStringLiteral("仓库身份发生变化，请删除并重新添加源。"));
                if (!stage(Stage::Catalog)) return;
                document(checked, QStringLiteral("modules.json"), [this, descriptor = objectQt(descriptor), checked, identity](const QByteArray& bytes) {
                    validateCatalog(checked, descriptor, identity, bytes);
                });
            });
        });
    }
    void validateCatalog(const RepositorySource& checked, const QJsonObject& descriptor, const QString& identity, const QByteArray& bytes) {
        // Large indexes can contain 10,000 entries. Keep parsing and schema
        // validation off the event loop, including during tab animations.
        struct Result { QJsonArray modules; QString warning; QString error; };
        const auto gen = generation;
        auto* watcher = new QFutureWatcher<Result>(owner);
        QObject::connect(owner, &ExtensionService::busyChanged, watcher, [watcher](bool busy) { if (!busy) watcher->cancel(); });
        QObject::connect(watcher, &QFutureWatcher<Result>::finished, owner, [this, watcher, gen, checked, identity, descriptor] {
            watcher->deleteLater();
            if (!active || gen != generation || watcher->isCanceled()) return;
            const auto result = watcher->result();
            if (!result.error.isEmpty()) { finish(false, QStringLiteral("modules.json · ") + result.error); return; }
            if (!result.warning.isEmpty()) {
                emit owner->catalogWarning(result.warning);
                if (!active || gen != generation) return;
            }
            repositoryIdentities[checked.key()] = identity;
            emit owner->catalogReady(descriptor, result.modules);
            if (active && gen == generation) finish(true, QStringLiteral("已读取 %1 个插件").arg(result.modules.size()) +
                (result.warning.isEmpty() ? QString{} : QStringLiteral(" · ") + result.warning));
        });
        watcher->setFuture(QtConcurrent::run([bytes, identity, limit = limits.jsonBytes](QPromise<Result>& promise) {
            Result result;
            try {
                const auto index = parse(bytes, limit);
                fields(index, {"schema_version", "repository", "modules"});
                require(index["schema_version"].is_number_integer() && index["schema_version"] == 1,
                        QStringLiteral("不支持的索引格式，schema_version 必须为 1。"));
                require(index["repository"] == identity.toStdString(), QStringLiteral("索引的 repository 与 repo.json 中的仓库 ID 不一致。"));
                array(index["modules"], 10000);
                QSet<QString> ids;
                auto& modules = result.modules;
                QString firstIssue;
                int skipped = 0;
                for (const auto& value : index["modules"]) {
                    if (promise.isCanceled()) return;
                    QString id;
                    if (value.contains("id") && value["id"].is_string()) {
                        id = QString::fromStdString(value["id"].get<std::string>());
                        require(!ids.contains(id), QStringLiteral("市场插件 ID 重复。"));
                        ids.insert(id);
                    }
                    try {
                        moduleChecked(value, {}); // Valid but incompatible entries remain visible.
                        modules.append(objectQt(value));
                    } catch (const std::exception& e) {
                        if (++skipped == 1) firstIssue = QStringLiteral("%1 · %2").arg(
                            id.isEmpty() ? QStringLiteral("#%1").arg(modules.size() + 1) : id.left(128), errorText(e).left(220));
                    }
                }
                if (skipped) {
                    result.warning = QStringLiteral("跳过 %1 个无效条目 · %2").arg(skipped).arg(firstIssue);
                    require(!modules.isEmpty(), result.warning);
                }
            } catch (const Json::parse_error&) { result.error = QStringLiteral("响应不是有效的 JSON。"); }
            catch (const std::exception& e) { result.error = errorText(e); }
            promise.addResult(std::move(result));
        }));
    }
    QUrl releaseUrl(const QString& suffix) const { return QUrl(QStringLiteral("https://api.github.com/repos/") + QUrl(packageSource.location).path().mid(1) + suffix); }
    void install(const RepositorySource& source, const QJsonObject& chosen) {
        if (!stage(Stage::Compatibility)) return;
        (void)RepositorySource::parse(source.location, source.ref);
        const auto m = fromQt(chosen);
        // The installation may have changed since the card was rendered. Reject
        // stale requests before any network I/O and recheck under the commit lock.
        const auto status = moduleChecked(m, installedPlugins(root));
        require(status != ModuleStatus::AlreadyInstalled, QStringLiteral("已安装相同或更新版本。"));
        require(status != ModuleStatus::SourceOnly, QStringLiteral("此插件只提供非 GitHub 源码，请构建后导入真实 .fppplugin。"));
        require(canInstall(status), QStringLiteral("此插件与当前 Qt 主机 API 或版本不兼容。"));
        module = chosen;
        packageSource = RepositorySource::parse(str(m["source"]["repo"], 2048).chopped(4), str(m["source"]["commit"], 64));
        if (!stage(Stage::Connecting)) return;
        prepareToken(packageSource, [this] {
            logRequest(QStringLiteral("Plugin repository=%1 sign-in=%2. Marketplace sign-in is scoped to its own repository.")
                .arg(QUrl(packageSource.location).path().mid(1), token.isEmpty() ? QStringLiteral("not-configured") : QStringLiteral("configured")));
            if (stage(Stage::Release)) release(0);
        });
    }
    void release(int attempt) {
        const auto version = module.value(QStringLiteral("version")).toString();
        if (attempt >= 2) {
            request(releaseUrl(QStringLiteral("/releases?per_page=100")), limits.jsonBytes, token, "application/vnd.github+json", [this, version](Response r) {
                if (r.status == 404) { pinnedSource(QStringLiteral("插件仓库的版本发布不可访问，可能不存在或需要单独认证。")); return; } ok(r); const auto list = parse(r.bytes, limits.jsonBytes); array(list, 100);
                for (const auto& tag : {QStringLiteral("v") + version, version}) for (const auto& item : list) if (item.is_object() && item.value("draft", false) == false && item.value("tag_name", std::string{}) == tag.toStdString()) { selectAsset(item); return; }
                pinnedSource(QStringLiteral("插件仓库没有版本 %1 的可用发布。").arg(version));
            }); return;
        }
        const auto tag = (attempt == 0 ? QStringLiteral("v") : QString{}) + version;
        request(releaseUrl(QStringLiteral("/releases/tags/") + tag), limits.jsonBytes, token, "application/vnd.github+json", [this, attempt, tag](Response r) {
            if (r.status == 404) { release(attempt + 1); return; } ok(r); const auto j = parse(r.bytes, limits.jsonBytes);
            require(j.is_object() && j.value("draft", false) == false && j.value("tag_name", std::string{}) == tag.toStdString(), QStringLiteral("GitHub release 标签与插件版本不符。")); selectAsset(j);
        });
    }
    void selectAsset(const Json& release) {
        array(release.at("assets"), 1000); QSet<QString> names;
        for (const auto& item : release["assets"]) {
            require(item.is_object(), QStringLiteral("release asset 无效。"));
            Asset asset; asset.name = str(item.at("name"), 240);
            require(!names.contains(asset.name), QStringLiteral("release asset 名称重复。")); names.insert(asset.name);
            asset.url = https(str(item.at("browser_download_url"), 2048));
            require(item.at("size").is_number_integer() && item["size"] >= 0 && item["size"] <= std::numeric_limits<qint64>::max(), QStringLiteral("release asset 大小无效。")); asset.size = item["size"].get<qint64>();
            if (item.contains("digest") && !item["digest"].is_null()) { asset.digest = str(item["digest"], 71); require(matches(asset.digest, R"(^sha256:[a-f0-9]{64}$)"), QStringLiteral("release asset digest 无效。")); }
            if (item.contains("id") && item["id"].is_number_integer() && item["id"] > 0) asset.id = item["id"].get<qint64>();
            assets << asset;
        }
        QList<Asset> packages, named;
        const auto id = module.value(QStringLiteral("id")).toString(), version = module.value(QStringLiteral("version")).toString();
        for (const auto& a : assets) if (a.name.endsWith(QStringLiteral(".fppplugin"), Qt::CaseInsensitive)) {
            packages << a;
            if (QStringList{id + QStringLiteral(".fppplugin"), id + '-' + version + QStringLiteral(".fppplugin"), id + QStringLiteral("-v") + version + QStringLiteral(".fppplugin")}.contains(a.name)) named << a;
        }
        if (packages.isEmpty()) { pinnedSource(QStringLiteral("版本发布没有 .fppplugin 安装包。")); return; }
        require(packages.size() == 1 || named.size() == 1, QStringLiteral("release 含多个不明确的插件包，请作者使用插件 ID 命名。"));
        packageAsset = packages.size() == 1 ? packages.front() : named.front();
        require(packageAsset.size <= limits.packageBytes, QStringLiteral("插件包超过 16 MiB 限制。"));
        if (!stage(Stage::Download)) return;
        fetchAsset(packageAsset, limits.packageBytes, [this](Response r) {
            ok(r); require(r.bytes.size() == packageAsset.size, QStringLiteral("插件包下载大小不完整。")); downloaded = std::move(r.bytes);
            const auto digest = QStringLiteral("sha256:") + hash(downloaded);
            require(packageAsset.digest.isEmpty() || packageAsset.digest == digest, QStringLiteral("release 插件包 SHA-256 不匹配。"));
            auto shortName = packageAsset.name; shortName.chop(10); shortName += QStringLiteral(".sha256");
            for (const auto& a : assets) if (a.name == packageAsset.name + QStringLiteral(".sha256") || a.name == shortName || QStringList{QStringLiteral("sha256sums"), QStringLiteral("sha256sums.txt"), QStringLiteral("checksums.sha256")}.contains(a.name.toLower())) checksums << a;
            nextChecksum();
        });
    }
    void fetchAsset(const Asset& a, qint64 max, std::function<void(Response)> callback) {
        require(a.size <= max, QStringLiteral("release 附件超过限制。"));
        const bool authenticated = !token.isEmpty() && a.id > 0;
        request(authenticated ? releaseUrl(QStringLiteral("/releases/assets/") + QString::number(a.id)) : a.url, max, authenticated ? token : QString{}, "application/octet-stream", std::move(callback));
    }
    QString installChecked(const InspectedPackage& package) {
        const auto epoch = generation;
        const bool unsupported = !validation::supportsPlatform(fromQt(package.manifest));
        if (unsupported) {
            require(owner->confirmUnsupported && owner->confirmUnsupported(package.manifest), QStringLiteral("系统不兼容，已取消安装。"));
            require(active && generation == epoch, QStringLiteral("安装请求已变更。"));
        }
        return commitPackage(root, package, unsupported);
    }
    void nextChecksum() {
        if (checksums.isEmpty()) {
            if (!stage(Stage::Installing)) return;
            const auto id = installChecked(inspectPluginPackage(downloaded, module));
            const auto gen = generation; emit owner->installedRootChanged(root); if (active && gen == generation) finish(true, QStringLiteral("已安装 %1，默认禁用。").arg(id)); return;
        }
        if (!stage(Stage::Checksum)) return;
        const auto sidecar = checksums.takeFirst();
        fetchAsset(sidecar, 64 * 1024, [this, sidecar](Response response) {
            ok(response); const auto text = QString::fromUtf8(response.bytes); require(text.toUtf8() == response.bytes, QStringLiteral("SHA-256 附件不是 UTF-8。"));
            const auto lines = text.split(QRegularExpression(QStringLiteral("\\r?\\n")), Qt::SkipEmptyParts); QStringList matchesHash;
            for (const auto& line : lines) {
                const auto m = QRegularExpression(QStringLiteral("^([A-Fa-f0-9]{64})(?:[ \\t]+[* ]?(.+))?$")).match(line.trimmed());
                if (m.hasMatch() && (m.captured(2) == packageAsset.name || (m.captured(2).isEmpty() && sidecar.name != QStringLiteral("checksums.sha256") && lines.size() == 1))) matchesHash << m.captured(1).toLower();
            }
            require(matchesHash.size() == 1 && matchesHash.front() == hash(downloaded), QStringLiteral("SHA-256 文件缺少唯一匹配校验值。")); nextChecksum();
        });
    }
    QUrl pinnedUrl(const QString& name) const {
        const auto prefix = module.value(QStringLiteral("source")).toObject().value(QStringLiteral("path")).toString();
        // The catalog and release metadata already use the API. Keep using
        // that reachable endpoint instead of switching to raw.githubusercontent.com.
        // This also works anonymously and keeps the exact indexed commit.
        return packageSource.documentUrl((prefix == QStringLiteral(".") ? QString{} : prefix + '/') + name, true);
    }
    void pinnedSource(const QString& reason) {
        fallbackReason = reason;
        logRequest(reason + QStringLiteral(" 尝试通过 GitHub Contents API 读取锁定提交的安装文件。"));
        logRequest(QStringLiteral("Pinned source ref=%1 transport=GitHub-Contents-API").arg(packageSource.ref.left(12)));
        if (!stage(Stage::Manifest)) return;
        request(pinnedUrl(QStringLiteral("manifest.json")), manifestLimit, token, "application/vnd.github.raw+json", [this](Response r) {
            require(r.status != 404, QStringLiteral("锁定提交 %1 的 manifest.json 不存在或不可访问。请作者提供对应版本的 .fppplugin，或检查插件仓库的单独认证和读取权限。 / No accessible installable package or pinned manifest.")
                .arg(packageSource.ref.left(12))); ok(r);
            const auto m = parse(r.bytes, manifestLimit); validation::manifest(m, plugins::hostVersion); expectedIdentity(m, module);
            pinned.manifest = objectQt(m); pinned.requestedPermissions = grants(m); pinned.files.insert(QStringLiteral("manifest.json"), r.bytes); pinnedTotal = r.bytes.size();
            if (m.contains("module")) pendingPaths << str(m["module"], 240);
            if (m["Basic_info"].contains("Icon") && !m["Basic_info"]["Icon"].is_null()) pendingPaths << str(m["Basic_info"]["Icon"], 240);
            pendingPaths.removeDuplicates(); nextPinnedFile();
        });
    }
    void nextPinnedFile() {
        if (pendingPaths.isEmpty()) {
            if (!stage(Stage::Installing)) return;
            checkAssets(fromQt(pinned.manifest), pinned.files);
            const auto id = installChecked(pinned); const auto gen = generation; emit owner->installedRootChanged(root); if (active && gen == generation) finish(true, QStringLiteral("已从锁定提交安装 %1，默认禁用。").arg(id)); return;
        }
        const auto name = pendingPaths.takeFirst(); validation::relativePath(name.toStdString());
        if (!stage(name == pinned.manifest.value(QStringLiteral("module")).toString() ? Stage::Module : Stage::Icon)) return;
        request(pinnedUrl(name), moduleLimit, token, "application/vnd.github.raw+json", [this, name](Response response) {
            ok(response); pinnedTotal += response.bytes.size(); require(pinnedTotal <= expandedLimit, QStringLiteral("锁定源码资源超过 32 MiB。")); pinned.files.insert(name, std::move(response.bytes)); nextPinnedFile();
        });
    }
};
ExtensionService::ExtensionService(QString root, QObject* parent, QNetworkAccessManager* manager)
    : ExtensionService(std::move(root), Limits{}, parent, manager) {}
ExtensionService::ExtensionService(QString root, Limits limits, QObject* parent, QNetworkAccessManager* manager)
    : QObject(parent), state_(std::make_unique<State>(this, std::move(root), limits, manager)) {}
ExtensionService::~ExtensionService() = default;
bool ExtensionService::busy() const { return state_->active; }
QString ExtensionService::installedRoot() const { return state_->root; }
QStringList ExtensionService::requestDiagnostics() const { return state_->diagnostics; }
void ExtensionService::loadSource(const RepositorySource& source) {
    if (!state_->begin()) return;
    try { state_->load(source); } catch (const std::exception& e) { state_->finish(false, errorText(e)); }
}
void ExtensionService::installModule(const RepositorySource& source, const QJsonObject& module) {
    if (!state_->begin()) return;
    try { state_->install(source, module); } catch (const std::exception& e) { state_->finish(false, errorText(e)); }
}
void ExtensionService::cancel() { state_->finish(false, QStringLiteral("扩展请求已取消。")); }
} // namespace ffmpegpp::app::extensions


namespace ffmpegpp::app {
namespace {
using namespace extensions;
QString publishExtensionChange(const QString& root, bool committedStoreChange, const std::function<void(const QString&)>& changed) {
    QSettings settings;
    // A stale panel must not replace a root chosen elsewhere. Only the first
    // committed install may promote the implicit default to an effective root.
    if (committedStoreChange && !settings.contains(QStringLiteral("plugins/root")) &&
        root == QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/plugins"))
        settings.setValue(QStringLiteral("plugins/root"), root);
    settings.sync();
    const auto effectiveRoot = settings.value(QStringLiteral("plugins/root")).toString();
    const auto warning = settings.status() == QSettings::NoError ? QString{} : QStringLiteral("无法保存插件安装目录。请检查设置存储后重试。");
    // Publication follows the store commit and never depends on preference or
    // list I/O. The window revokes immediately using the current effective root.
    if (qApp) { constexpr auto key = "ffmpegppPluginCatalogRevision"; qApp->setProperty(key, qApp->property(key).toULongLong() + 1); }
    reloadPluginLanguages();
    if (changed) changed(effectiveRoot);
    return warning;
}

bool confirmPlatform(QWidget* parent, const QJsonObject& manifest) {
    if (validation::supportsPlatform(fromQt(manifest))) return true;
    const auto systems = manifest.value("platforms").toVariant().toStringList().join(", ");
    QMessageBox box(QMessageBox::Warning, localize(QStringLiteral("操作系统不兼容")), {}, QMessageBox::Cancel, parent);
    setLocalizedText(&box, QStringLiteral("%1 仅支持 %2，当前系统为 %3。\n\n强行安装只会保存插件，无法启用插件或使用其功能。更新会替换当前版本，并停用依赖它的插件。建议取消，保留现有配置。"),
        {manifest.value("id").toString(), systems, QString::fromLatin1(plugins::platform)});
    box.setTextFormat(Qt::PlainText);
    auto* force = box.addButton(localize(QStringLiteral("强行安装")), QMessageBox::DestructiveRole);
    box.setDefaultButton(QMessageBox::Cancel);
    box.setEscapeButton(QMessageBox::Cancel);
    box.exec();
    return box.clickedButton() == force;
}
QString localizedPluginText(const QJsonObject& object, const QString& key) {
    const auto translations = object.value("localizations").toObject();
    auto tag = effectivePluginLanguage().toLower().replace('_', '-');
    while (!tag.isEmpty()) {
        for (auto it = translations.begin(); it != translations.end(); ++it) {
            if (it.key().toLower().replace('_', '-') != tag) continue;
            const auto label = it.value().toObject().value(key).toString();
            if (!label.isEmpty()) return label;
        }
        if (!tag.contains('-')) break;
        tag.truncate(tag.lastIndexOf('-'));
    }
    return object.value(key).toString();
}
void configureInstalled(QWidget* parent, const QString& root, const InstalledPlugin& plugin, const std::function<void()>& changed) {
    const auto details = pluginDetails(root, plugin.id);
    require(details.directory == plugin.directory, QStringLiteral("插件已变化，请重新打开设置。"));
    QDialog dialog(parent); dialog.setObjectName(QStringLiteral("extensionPluginDialog")); dialog.setWindowTitle(localize(QStringLiteral("插件设置与节点")));
    auto* layout = new QVBoxLayout(&dialog);
    layout->setContentsMargins(20, 20, 20, 16);
    layout->setSpacing(12);
    auto* title = new QLabel(details.manifest.value("settings").toObject().value("name").toString(plugin.name), &dialog);
    title->setTextFormat(Qt::PlainText);
    title->setWordWrap(true);
    title->setProperty("role", "heading");
    layout->addWidget(title);
    auto* scroll = new QScrollArea(&dialog);
    scroll->setWidgetResizable(true);
    scroll->setFrameShape(QFrame::NoFrame);
    layout->addWidget(scroll, 1);
    auto* content = new QFrame(scroll);
    content->setProperty("role", "surface");
    auto* form = new QFormLayout(content);
    form->setContentsMargins(16, 16, 16, 16);
    form->setSpacing(12);
    form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    form->setRowWrapPolicy(QFormLayout::WrapLongRows);
    scroll->setWidget(content);
    content->setAutoFillBackground(false);
    QMap<QString, QWidget*> controls;
    const auto fields = details.manifest.value(QStringLiteral("settings")).toObject().value(QStringLiteral("fields")).toArray();
    for (const auto& entry : fields) {
        const auto field = entry.toObject(); const auto key = field.value(QStringLiteral("key")).toString(); const auto type = field.value(QStringLiteral("type")).toString();
        const auto value = details.settings.value(key); QWidget* control = nullptr;
        if (type == QStringLiteral("boolean")) { auto* box = new theme::WrappingCheckBox(content); box->setChecked(value.toBool()); control = box; }
        else if (type == QStringLiteral("select")) {
            auto* menu = new QComboBox(content);
            for (const auto& option : field.value("options").toArray()) {
                const auto raw = option.toString();
                menu->addItem(effectivePluginLanguage().startsWith("zh") ? widgets::optionLabel(raw) : raw, raw);
            }
            menu->setCurrentIndex(menu->findData(value.toString()));
            control = menu;
        }
        else { auto* text = new QLineEdit(content); text->setMaxLength(16384); text->setText(type == QStringLiteral("string") ? value.toString() : QString::fromStdString(fromQt(details.settings).at(key.toStdString()).dump())); control = text; }
        control->setObjectName(QStringLiteral("extensionPluginSetting_") + key); controls.insert(key, control);
        auto* label = new QLabel(localizedPluginText(field, "label"), content); label->setTextFormat(Qt::PlainText); label->setWordWrap(true); label->setBuddy(control);
        if (auto* combo = qobject_cast<QComboBox*>(control)) form->addRow(theme::comboRow(combo, label));
        else form->addRow(label, control);
    }
    auto* error = new QLabel(&dialog); error->setTextFormat(Qt::PlainText); error->setWordWrap(true); layout->addWidget(error);
    error->setProperty("role", "error");
    const auto nodes = details.manifest.value(QStringLiteral("Node_info")).toArray();
    for (const auto& entry : nodes) {
        const auto node = entry.toObject(); const auto id = node.value(QStringLiteral("id")).toString(); auto* box = new theme::WrappingCheckBox(content);
        box->setObjectName(QStringLiteral("extensionPluginNode_") + id); box->setChecked(!details.disabledNodes.contains(id));
        auto* label = new QLabel(localizedPluginText(node, "name") + QStringLiteral(" · ") + id, content); label->setTextFormat(Qt::PlainText); label->setWordWrap(true); form->addRow(label, box);
        QObject::connect(box, &QCheckBox::toggled, &dialog, [&, box, id](bool enabled) {
            try { setPluginNodeEnabled(root, plugin.id, id, enabled, details.directory); changed(); }
            catch (const std::exception& e) { QSignalBlocker blocker(box); box->setChecked(!enabled); error->setText(errorText(e)); }
        });
    }
    if (fields.isEmpty() && nodes.isEmpty()) { auto* empty = new QLabel(QStringLiteral("此插件未声明可配置字段或节点。"), content); empty->setWordWrap(true); form->addRow(empty); }
    auto* buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::RestoreDefaults | QDialogButtonBox::Close, &dialog); layout->addWidget(buttons);
    buttons->button(QDialogButtonBox::Save)->setProperty("role", "primary");
    buttons->button(QDialogButtonBox::RestoreDefaults)->setText(localize("恢复默认"));
    buttons->button(QDialogButtonBox::Save)->setEnabled(!fields.isEmpty()); buttons->button(QDialogButtonBox::RestoreDefaults)->setEnabled(!fields.isEmpty());
    QObject::connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    QObject::connect(buttons->button(QDialogButtonBox::RestoreDefaults), &QPushButton::clicked, &dialog, [&] {
        if (QMessageBox::question(&dialog, localize(QStringLiteral("重置插件设置")), localize(QStringLiteral("恢复此插件声明的默认设置？")),
            QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel) != QMessageBox::Yes) return;
        try { resetPluginSettings(root, plugin.id, details.directory); changed(); dialog.accept(); }
        catch (const std::exception& e) { error->setText(errorText(e)); }
    });
    QObject::connect(buttons, &QDialogButtonBox::accepted, &dialog, [&] {
        try {
            Json patch = Json::object();
            for (const auto& entry : fields) {
                const auto field = entry.toObject(); const auto key = field.value(QStringLiteral("key")).toString(); auto* control = controls.value(key); const auto type = field.value(QStringLiteral("type")).toString();
                if (auto* box = qobject_cast<QCheckBox*>(control)) patch[key.toStdString()] = box->isChecked();
                else if (auto* menu = qobject_cast<QComboBox*>(control)) patch[key.toStdString()] = menu->currentData().toString().toStdString();
                else { const auto value = qobject_cast<QLineEdit*>(control)->text(); patch[key.toStdString()] = type == QStringLiteral("string") ? Json(value.toStdString()) : parse(value.toUtf8(), 256); }
            }
            updatePluginSettings(root, plugin.id, objectQt(patch), details.directory); changed(); dialog.accept();
        } catch (const std::exception& e) { error->setText(errorText(e)); }
    });
    const auto height = qBound(250, form->sizeHint().height() + 165, 600);
    dialog.resize(540, height);
    dialog.exec();
}

#include "extension_browser.inc"

} // namespace
QWidget* createExtensionPage(QWidget* parent, std::function<void(const QString&)> installedRootChanged,
                             QNetworkAccessManager* manager) {
    return new ExtensionBrowser(parent, std::move(installedRootChanged), manager);
}
void openExtensionQuery(QWidget* page, const QString& query) {
    if (auto* browser = dynamic_cast<ExtensionBrowser*>(page)) browser->openQuery(query);
}
QStringList extensionCompletionNames(QWidget* page) {
    if (auto* browser = dynamic_cast<ExtensionBrowser*>(page)) return browser->completionNames();
    return {};
}
QLineEdit* extensionSearchField(QWidget* page) {
    if (auto* browser = dynamic_cast<ExtensionBrowser*>(page)) return browser->searchField();
    return nullptr;
}
QString configuredPluginRoot() {
    return QSettings().value(QStringLiteral("plugins/root"),
        QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/plugins")).toString();
}
bool setPluginInstallationRoot(const QString& path, QString* error) {
    if (error) error->clear();
    try {
        rootPath(path, false);
        QSettings settings;
        const bool hadRoot = settings.contains("plugins/root");
        const auto previous = settings.value("plugins/root");
        if (configuredPluginRoot() == path) return true;
        settings.setValue("plugins/root", path);
        settings.sync();
        if (settings.status() != QSettings::NoError) {
            if (hadRoot) settings.setValue("plugins/root", previous); else settings.remove("plugins/root");
            settings.sync();
            fail(localize(QStringLiteral("无法保存安装目录。")));
        }
        const auto warning = publishExtensionChange(path, false, {});
        require(warning.isEmpty(), warning);
        return true;
    } catch (const std::exception& e) {
        if (error) *error = localize(errorText(e));
        return false;
    }
}
void showPluginPreferences(QWidget* parent, const QString& id) {
    try {
        const auto root = QSettings().value("plugins/root").toString();
        if (pluginsEnabled()) for (const auto& plugin : installedPlugins(root)) {
            if (plugin.id != id || !plugin.enabled || !plugin.supported) continue;
            configureInstalled(parent, root, plugin, [&] { publishExtensionChange(root, true, {}); });
            return;
        }
        fail(QStringLiteral("插件未启用 / Plugin inactive"));
    } catch (const std::exception& e) { QMessageBox::warning(parent, localize("插件"), errorText(e)); }
}
void populateExtensionSourceMenu(QWidget* page, QMenu* menu) {
    if (!menu) return;
    menu->clear();
    if (auto* browser = dynamic_cast<ExtensionBrowser*>(page)) browser->populate(menu);
}
} // namespace ffmpegpp::app
