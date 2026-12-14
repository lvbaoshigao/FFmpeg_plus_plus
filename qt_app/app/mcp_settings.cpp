#include "mcp_settings.h"

#include "canvas_view.h"
#include "editor_workspace.h"
#include "general_settings.h"
#include "node_form_schema.h"
#include "runtime_settings.h"
#include "task_queue.h"

#include <QCheckBox>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QDynamicPropertyChangeEvent>
#include <QFile>
#include <QFileInfo>
#include <QFormLayout>
#include <QFutureWatcher>
#include <QGroupBox>
#include <QHostAddress>
#include <QJsonDocument>
#include <QLabel>
#include <QNetworkInterface>
#include <QLineEdit>
#include <QPointer>
#include <QProcess>
#include <QPushButton>
#include <QRandomGenerator>
#include <QScrollArea>
#include <QSet>
#include <QSettings>
#include <QStandardPaths>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUrl>
#include <QVBoxLayout>
#include <QtConcurrent>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <functional>
#include <memory>
#include <set>
#include <stdexcept>
#include <utility>

namespace ffmpegpp::app {
namespace mcp_network {
QString validateHost(const QString& host, QHostAddress* address) {
    QHostAddress parsed;
    if (host == QStringLiteral("localhost")) parsed = QHostAddress::LocalHost;
    else if (host.isEmpty() || host.size() > 64 || host.contains(u'%') ||
             host != host.trimmed() || !parsed.setAddress(host))
        return QStringLiteral("监听地址无效。请输入 localhost、有效 IPv4 或 IPv6 地址。");
    if (parsed.isMulticast() || parsed == QHostAddress::Broadcast)
        return QStringLiteral("监听地址必须是本机单播或通配地址。");
    if (address) *address = parsed;
    return {};
}
bool requiresAuthentication(const QHostAddress& address) noexcept { return !address.isLoopback(); }
QByteArray generateBearerToken() {
    QByteArray token;
    token.reserve(64);
    for (int index = 0; index < 8; ++index)
        token += QByteArray::number(QRandomGenerator::system()->generate(), 16).rightJustified(8, '0');
    return token;
}
bool authorizeRequest(const QHostAddress& bound, const QHostAddress& peer, const QByteArray& expectedToken,
                      const QByteArray& authorization, const QByteArray& tokenHeader) {
    if (bound.protocol() == QAbstractSocket::UnknownNetworkLayerProtocol || peer.isNull()) return false;
    if (!requiresAuthentication(bound)) return peer.isLoopback();
    // Reject an absent/malformed server token as well as missing credentials.
    if (expectedToken.size() != 64 || std::any_of(expectedToken.cbegin(), expectedToken.cend(),
        [](char value) { return !(value >= '0' && value <= '9') && !(value >= 'a' && value <= 'f'); })) return false;
    const auto matches = [&](const QByteArray& candidate) {
        if (candidate.size() != expectedToken.size()) return false;
        unsigned char difference = 0;
        for (qsizetype index = 0; index < candidate.size(); ++index)
            difference |= static_cast<unsigned char>(candidate[index]) ^ static_cast<unsigned char>(expectedToken[index]);
        return difference == 0;
    };
    if (authorization.isEmpty() && tokenHeader.isEmpty()) return false;
    if (!authorization.isEmpty() && (!authorization.startsWith("Bearer ") || !matches(authorization.mid(7)))) return false;
    return tokenHeader.isEmpty() || matches(tokenHeader);
}
} // namespace mcp_network
namespace {
using Json = model::Json;
constexpr auto serviceName = "mcp_local_service";
constexpr qsizetype maxHeaders = 16 * 1024;
constexpr qsizetype maxBody = 256 * 1024;
constexpr qsizetype maxResponse = 1024 * 1024;
constexpr int maxConnections = 8;
constexpr int maxWorkers = 4;
constexpr int bodyTimeoutMs = 5000;
constexpr int operationTimeoutMs = 35000;
constexpr std::size_t maxGraphNodes = 1000;
constexpr std::size_t maxGraphEdges = 2000;

QString text(const std::string& value) { return QString::fromStdString(value); }
std::string string(const QString& value) { return value.toStdString(); }

struct Config {
    bool enabled = false;
    QString host = QStringLiteral("127.0.0.1");
    int port = 3000;
    bool allowWrite = false;
    bool allowFs = true;
};

Config loadConfig() {
    const QSettings settings;
    const auto savedBool = [&](const char* key, bool fallback) {
        if (!settings.contains(key)) return fallback;
        const auto value = settings.value(key);
        if (value.metaType().id() == QMetaType::Bool) return value.toBool();
        const auto normalized = value.toString().toLower();
        return normalized == QStringLiteral("true") || normalized == QStringLiteral("1");
    };
    Config result;
    result.enabled = savedBool(mcp_keys::enabled, false);
    result.host = settings.value(mcp_keys::host, result.host).toString();
    bool valid = false;
    result.port = settings.value(mcp_keys::port, 3000).toInt(&valid);
    if (!valid) result.port = 0;
    result.allowWrite = savedBool(mcp_keys::allowWrite, false);
    result.allowFs = savedBool(mcp_keys::allowFsAccess, true);
    return result;
}

QString validateConfig(const Config& value, QHostAddress* address = nullptr) {
    QHostAddress parsed;
    if (const auto error = mcp_network::validateHost(value.host, &parsed); !error.isEmpty()) return error;
    if (value.port < 1 || value.port > 65535) return QStringLiteral("端口必须是 1 到 65535 的整数。");
    if (address) *address = parsed;
    return {};
}

bool saveConfig(const Config& value) {
    QSettings settings;
    settings.setValue(mcp_keys::enabled, value.enabled);
    settings.setValue(mcp_keys::host, value.host);
    settings.setValue(mcp_keys::port, value.port);
    settings.setValue(mcp_keys::allowWrite, value.allowWrite);
    settings.setValue(mcp_keys::allowFsAccess, value.allowFs);
    settings.sync();
    return settings.status() == QSettings::NoError;
}

Json rpcError(const Json& id, int code, const std::string& message) {
    return {{"jsonrpc", "2.0"}, {"id", id}, {"error", {{"code", code}, {"message", message}}}};
}
Json rpcResult(const Json& id, Json result) {
    return {{"jsonrpc", "2.0"}, {"id", id}, {"result", std::move(result)}};
}
Json toolResult(const Json& id, const QString& result, bool error = false) {
    Json value{{"content", Json::array({{{"type", "text"}, {"text", string(result)}}})}};
    if (error) value["isError"] = true;
    return rpcResult(id, std::move(value));
}

// The parser rejects ambiguous duplicate keys, excessive nesting and large values
// before a tool can execute. Qt's default JSON parser accepts duplicate keys.
Json parseRequest(const QByteArray& bytes) {
    std::vector<std::set<std::string>> keys;
    std::size_t values = 0;
    return Json::parse(bytes.constData(), bytes.constData() + bytes.size(),
        [&](int depth, Json::parse_event_t event, Json& value) {
            if (depth > 32 || ++values > 16384) throw std::runtime_error("JSON complexity limit exceeded");
            if (event == Json::parse_event_t::object_start) keys.emplace_back();
            if (event == Json::parse_event_t::object_end) keys.pop_back();
            if (event == Json::parse_event_t::key) {
                const auto& key = value.get_ref<const std::string&>();
                if (key.size() > 256 || keys.empty() || !keys.back().insert(key).second)
                    throw std::runtime_error("Duplicate or oversized JSON key");
            }
            if (value.is_string() && value.get_ref<const std::string&>().size() > 65536)
                throw std::runtime_error("JSON string limit exceeded");
            return true;
        });
}

Json property(const char* type, const char* description = "") {
    return {{"type", type}, {"description", description}};
}
Json tool(const char* name, const char* description, Json properties = Json::object(),
          Json required = Json::array(), bool write = false) {
    return {{"name", name}, {"description", description},
            {"inputSchema", {{"type", "object"}, {"properties", std::move(properties)},
                             {"required", std::move(required)}, {"additionalProperties", false}}},
            {"annotations", {{"readOnlyHint", !write}}}};
}

const Json& tools() {
    static const Json result = [] {
        auto nodeType = property("string", "Built-in type returned by get_node_types; plugin and unknown node creation is not exposed.");
        Json names = Json::array();
        for (const auto& item : model::NodeCatalog::builtInNodes())
            if (item.nodeType && *item.nodeType != model::PipelineStepType::plugin && *item.nodeType != model::PipelineStepType::unknown)
                names.push_back(model::pipelineTypeName(*item.nodeType));
        nodeType["enum"] = std::move(names);
        return Json::array({
            tool("list_nodes", "Read current editor nodes as a JSON array, including their IDs and parameters."),
            tool("list_connections", "Read current editor connections as a JSON array."),
            tool("get_graph_stats", "Read current graph node, gate, connection, start and output counts."),
            tool("read_logs", "Read up to 30 recent editor and bound task-queue message events captured in this editor session as JSON time/message/source records. Requires file access; does not read log files."),
            tool("list_tasks", "List tasks from the bound application queue as a JSON array with IDs, status, completed/total steps and measured step progress. Paths and error details require file access."),
            tool("get_task_info", "Read a task from the bound application queue by ID from list_tasks. Paths and error details require file access.",
                 {{"taskId", property("string")}}, {"taskId"}),
            tool("cancel_tasks", "Request cancellation of all pending/running tasks in the bound application queue and stop its scheduler. Running workers may still be cancelling. Requires MCP write access.", Json::object(), Json::array(), true),
            tool("get_node_types", "List built-in node types supported by this Qt editor. Plugin creation is not exposed."),
            tool("error_check", "Run the editor's pipeline validation and return its errors; does not execute media processing."),
            tool("undo", "Undo one editor action. Requires MCP write access.", Json::object(), Json::array(), true),
            tool("redo", "Redo one editor action. Requires MCP write access.", Json::object(), Json::array(), true),
            tool("save", "Save the current document to its existing path and await completion. First save new documents in the editor. Requires write access.", Json::object(), Json::array(), true),
            tool("add_node", "Add a supported built-in processing node; returns its node ID. Requires write access.",
                 {{"type", nodeType}, {"x", property("number", "World X coordinate, default 200; absolute value at most 10000000.")},
                  {"y", property("number", "World Y coordinate, default 200; absolute value at most 10000000.")}}, {"type"}, true),
            tool("modify_node_params", "Merge validated built-in parameters or enabled plugin values. Plugin patches use {values:{field:value}}; identity and snapshots cannot be changed. Gate/unknown nodes remain read-only. Requires write access.",
                 {{"nodeId", property("string")}, {"params", property("object")}}, {"nodeId", "params"}, true),
            tool("rename_node", "Set the custom name of a built-in or currently enabled plugin processing node. Requires write access.",
                 {{"nodeId", property("string")}, {"name", property("string")}}, {"nodeId", "name"}, true),
            tool("delete_node", "Delete one node and its connections using editor deletion rules. Requires write access.",
                 {{"nodeId", property("string")}}, {"nodeId"}, true),
            tool("connect_nodes", "Connect one node's data output to another node's data input using editor connection policy. Requires write access.",
                 {{"fromNodeId", property("string")}, {"toNodeId", property("string")}}, {"fromNodeId", "toNodeId"}, true),
            tool("disconnect_nodes", "Remove an existing connection by its ID. Requires write access.",
                 {{"connectionId", property("string")}}, {"connectionId"}, true),
            tool("list_directory", "List at most 50 immediate directory entries as JSON name/type/size metadata, without reading content. Requires file access and an absolute path within known roots.",
                 {{"path", property("string", "Absolute existing directory path; symbolic links cannot escape known roots.")}}, {"path"}),
            tool("read_file_info", "Read JSON path/size/modified/type metadata only. Requires file access and an absolute path within known roots; never returns file content.",
                 {{"path", property("string")}}, {"path"}),
            tool("probe_video", "Probe a self-contained regular local media file using restricted formats and no external resources. Playlists and unknown formats are refused. Requires file access and an absolute path within known roots.",
                 {{"filepath", property("string")}}, {"filepath"})
        });
    }();
    return result;
}

const Json* findTool(const std::string& name) {
    const auto& list = tools();
    const auto found = std::find_if(list.begin(), list.end(), [&](const auto& item) { return item["name"] == name; });
    return found == list.end() ? nullptr : &*found;
}

bool argumentsValid(const Json& spec, const Json& args) {
    const auto& schema = spec["inputSchema"];
    const auto& properties = schema["properties"];
    for (const auto& key : schema["required"]) if (!args.contains(key.get<std::string>())) return false;
    for (const auto& [key, value] : args.items()) {
        if (!properties.contains(key)) return false;
        const auto& prop = properties[key];
        const auto type = prop["type"].get<std::string>();
        if ((type == "string" && !value.is_string()) || (type == "object" && !value.is_object()) ||
            (type == "number" && (!value.is_number() || !std::isfinite(value.get<double>())))) return false;
        if (value.is_string()) {
            const auto& s = value.get_ref<const std::string&>();
            if (s.size() > 4096 || s.find('\0') != std::string::npos) return false;
            if (key != "name" && s.empty()) return false;
        }
        if (prop.contains("enum") && std::find(prop["enum"].begin(), prop["enum"].end(), value) == prop["enum"].end()) return false;
        if ((key == "x" || key == "y") && std::abs(value.get<double>()) > 10000000.0) return false;
    }
    return true;
}

// Bound traversal and encoding work even when a large document was opened locally.
bool consumeBudget(std::size_t& remaining, std::size_t amount) {
    if (amount > remaining) return false;
    remaining -= amount;
    return true;
}
bool jsonWithinBudget(const Json& value, std::size_t& remaining, int depth = 0) {
    if (depth > 24 || !consumeBudget(remaining, 8)) return false;
    if (value.is_string()) return value.get_ref<const std::string&>().size() <= remaining / 6 &&
        consumeBudget(remaining, value.get_ref<const std::string&>().size() * 6);
    if (value.is_array()) {
        for (const auto& item : value) if (!jsonWithinBudget(item, remaining, depth + 1)) return false;
    } else if (value.is_object()) {
        for (const auto& [key, item] : value.items())
            if (key.size() > remaining / 6 || !consumeBudget(remaining, key.size() * 6) || !jsonWithinBudget(item, remaining, depth + 1)) return false;
    }
    return true;
}
bool graphWithinBudget(const model::PipelineGraph& graph) {
    if (graph.nodes.size() > maxGraphNodes || graph.connections.size() > maxGraphEdges || graph.logicBlocks.size() > 256) return false;
    std::size_t remaining = 256 * 1024;
    if (!jsonWithinBudget(graph.extraFields, remaining)) return false;
    for (const auto& node : graph.nodes) {
        if (node.id.size() > 256 || !std::isfinite(node.x) || !std::isfinite(node.y) ||
            !jsonWithinBudget(node.params, remaining) || !jsonWithinBudget(node.extraFields, remaining)) return false;
        if (!consumeBudget(remaining, node.id.size() * 6 + 256)) return false;
        if ((node.gateType && node.gateType->size() > 256) || (node.unknownTypeName && node.unknownTypeName->size() > 256)) return false;
        if (node.rawTypeId && std::holds_alternative<std::string>(*node.rawTypeId) && std::get<std::string>(*node.rawTypeId).size() > 256) return false;
    }
    for (const auto& edge : graph.connections) {
        if (edge.id.size() > 256 || edge.fromNodeId.size() > 256 || edge.toNodeId.size() > 256 || edge.kind.size() > 64 ||
            (edge.fromPort && edge.fromPort->size() > 256) || (edge.toPort && edge.toPort->size() > 256) ||
            !jsonWithinBudget(edge.extraFields, remaining) || !consumeBudget(remaining, 1024)) return false;
    }
    for (const auto& block : graph.logicBlocks) {
        if (block.id.size() > 256 || block.name.size() > 1024 || block.childNodeIds.size() > maxGraphNodes ||
            (block.unknownTypeName && block.unknownTypeName->size() > 256) ||
            !jsonWithinBudget(block.params, remaining) || !jsonWithinBudget(block.extraFields, remaining) ||
            !consumeBudget(remaining, block.name.size() * 6 + 256)) return false;
        for (const auto& child : block.childNodeIds) if (child.size() > 256 || !consumeBudget(remaining, child.size() * 6 + 8)) return false;
    }
    return !graph.documentId || graph.documentId->size() <= 256;
}

struct WorkerResult { QString value; bool error = false; };
using Authorization = std::shared_ptr<std::atomic_bool>;
using Clock = std::chrono::steady_clock;

struct RequestState {
    std::atomic_bool cancelled = false;
    // Set once, before dispatch. Shared by every batch item, including queued work.
    Clock::time_point deadline = Clock::time_point::max();
};
using Request = std::shared_ptr<RequestState>;

QString interruption(const Request& request, const Authorization& authorized) {
    if (!authorized->load()) return QStringLiteral("Error: MCP file access was revoked");
    if (Clock::now() >= request->deadline) return QStringLiteral("Error: MCP request timed out");
    if (request->cancelled.load()) return QStringLiteral("Error: MCP request was cancelled");
    return {};
}

// Select a single audited demuxer from bytes, never the extension or ffprobe's
// generic auto-detection (which includes HLS/DASH/concat and other resource lists).
QString selfContainedFormat(const QByteArray& header) {
    if (header.size() >= 12 && (header.startsWith("RIFF") || header.startsWith("RF64")) && header.mid(8, 4) == "WAVE") return QStringLiteral("wav");
    if (header.startsWith("fLaC")) return QStringLiteral("flac");
    if (header.startsWith("OggS")) return QStringLiteral("ogg");
    if (header.startsWith(QByteArray::fromHex("1a45dfa3"))) return QStringLiteral("matroska");
    if (header.size() >= 12 && header.startsWith("RIFF") && header.mid(8, 4) == "AVI ") return QStringLiteral("avi");
    if (header.size() >= 12 && header.mid(4, 4) == "ftyp") return QStringLiteral("mov");
    if (header.startsWith("FLV")) return QStringLiteral("flv");
    if (header.startsWith(QByteArray::fromHex("3026b2758e66cf11a6d900aa0062ce6c"))) return QStringLiteral("asf");
    if (header.startsWith("ID3") || (header.size() >= 2 && static_cast<unsigned char>(header[0]) == 0xff &&
        (static_cast<unsigned char>(header[1]) & 0xe0) == 0xe0 && (static_cast<unsigned char>(header[1]) & 0x06) != 0)) return QStringLiteral("mp3");
    if (header.size() >= 2 && static_cast<unsigned char>(header[0]) == 0xff &&
        (static_cast<unsigned char>(header[1]) & 0xf6) == 0xf0) return QStringLiteral("aac");
    for (const auto stride : {188, 192, 204}) {
        const auto offset = stride == 192 ? 4 : 0;
        if (header.size() > offset + stride * 2 && header[offset] == '\x47' &&
            header[offset + stride] == '\x47' && header[offset + stride * 2] == '\x47') return QStringLiteral("mpegts");
    }
    return {};
}

// This guard is created and destroyed on the worker thread. A slot remains
// occupied until waitForFinished confirms that the OS has reaped the child.
class ProbeProcess final {
public:
    QProcess process;
    ~ProbeProcess() {
        if (process.state() != QProcess::NotRunning) {
            process.kill();
            process.waitForFinished(-1);
        }
    }
};

struct ProbeResult { Json data; QString error; };
ProbeResult restrictedProbe(QFile& input, const QString& allowed, const QString& executable,
                            const Request& request, const Authorization& authorized) {
    constexpr int pollMs = 25;
    constexpr qint64 chunkBytes = 64 * 1024;
    constexpr qsizetype outputLimit = 256 * 1024;
    const auto format = selfContainedFormat(input.peek(chunkBytes));
    if (format.isEmpty()) return {{}, QStringLiteral("Error: MCP probe supports recognized self-contained media only; playlists and unknown formats are refused")};
    if (const auto error = interruption(request, authorized); !error.isEmpty()) return {{}, error};
    ProbeProcess child;
    auto& process = child.process;
#ifdef Q_OS_UNIX
    process.setUnixProcessParameters(QProcess::UnixProcessFlag::CloseFileDescriptors);
#endif
    QStringList arguments{QStringLiteral("-v"), QStringLiteral("error"), QStringLiteral("-print_format"), QStringLiteral("json"),
        QStringLiteral("-probesize"), QStringLiteral("5000000"), QStringLiteral("-analyzeduration"), QStringLiteral("10000000"),
        QStringLiteral("-protocol_whitelist"), QStringLiteral("pipe"), QStringLiteral("-format_whitelist"), format,
        QStringLiteral("-f"), format};
    if (format == QStringLiteral("mov")) arguments << QStringLiteral("-enable_drefs") << QStringLiteral("0") << QStringLiteral("-use_absolute_path") << QStringLiteral("0");
    arguments << QStringLiteral("-show_entries")
        << QStringLiteral("format=format_name,format_long_name,duration,bit_rate:stream=index,codec_type,codec_name,codec_long_name,profile,width,height,pix_fmt,nb_frames,avg_frame_rate,channels,channel_layout,sample_rate:stream_disposition=attached_pic")
        << QStringLiteral("-i") << QStringLiteral("pipe:0");
    // The child receives only bytes from this already checked, opened QFile.
    // Even a selected container's external file/URL references cannot open a
    // file or a network protocol. No media pathname reaches the subprocess.
    process.start(executable, arguments);
    while (process.state() == QProcess::Starting) {
        if (const auto error = interruption(request, authorized); !error.isEmpty()) return {{}, error};
        process.waitForStarted(pollMs);
    }
    if (process.state() == QProcess::NotRunning && process.error() == QProcess::FailedToStart)
        return {{}, QStringLiteral("Error: unable to start MCP ffprobe: ") + process.errorString().left(512)};
    QByteArray output, diagnostics;
    QString failure;
    bool inputClosed = false;
    const auto drain = [&] {
        const auto out = process.readAllStandardOutput();
        const auto err = process.readAllStandardError();
        if (out.size() > outputLimit - output.size() || err.size() > outputLimit - diagnostics.size()) {
            failure = QStringLiteral("Error: MCP ffprobe output exceeds the metadata limit");
            return;
        }
        output += out;
        diagnostics += err;
    };
    while (process.state() != QProcess::NotRunning) {
        if (const auto error = interruption(request, authorized); !error.isEmpty()) return {{}, error};
        drain();
        if (!failure.isEmpty()) return {{}, failure};
        // Limit both our read and QProcess's queued stdin. A child which never
        // reads cannot cause an unbounded file copy or an uninterruptible wait.
        if (!inputClosed && process.bytesToWrite() < chunkBytes) {
            const auto bytes = input.read(chunkBytes);
            if (input.error() != QFileDevice::NoError) return {{}, QStringLiteral("Error: unable to read MCP media input")};
            if (bytes.isEmpty()) { inputClosed = true; process.closeWriteChannel(); }
            else if (process.write(bytes) != bytes.size()) return {{}, QStringLiteral("Error: unable to send MCP media input")};
        }
        if (process.bytesToWrite() > 0) process.waitForBytesWritten(pollMs);
        else process.waitForReadyRead(pollMs);
    }
    drain();
    if (const auto error = interruption(request, authorized); !error.isEmpty()) return {{}, error};
    if (!failure.isEmpty()) return {{}, failure};
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0)
        return {{}, QStringLiteral("Error: restricted MCP probe failed: ") + QString::fromUtf8(diagnostics).left(1024)};
    // In particular, seek-dependent MOV/MP4 files can produce partial streams
    // on a pipe. Do not report such files as successfully probed.
    if (!diagnostics.trimmed().isEmpty()) return {{}, QStringLiteral("Error: restricted MCP probe could not read complete metadata: ") + QString::fromUtf8(diagnostics).left(1024)};
    auto data = Json::parse(output.constData(), output.constData() + output.size(), nullptr, false);
    if (!data.is_object() || !data.contains("format") || !data["format"].is_object() ||
        !data.contains("streams") || !data["streams"].is_array()) return {{}, QStringLiteral("Error: invalid restricted MCP probe response")};
    const Json* video = nullptr;
    const Json* audio = nullptr;
    bool cover = false;
    for (const auto& stream : data["streams"]) {
        if (!stream.is_object()) return {{}, QStringLiteral("Error: invalid MCP media stream")};
        const auto type = stream.value("codec_type", std::string{});
        const bool attached = stream.contains("disposition") && stream["disposition"].is_object() && stream["disposition"].value("attached_pic", 0) == 1;
        cover |= attached;
        if (type == "video" && !attached && !video) video = &stream;
        if (type == "audio" && !audio) audio = &stream;
    }
    if ((!video && !audio) || (video && !video->contains("codec_name")) || (audio && !audio->contains("codec_name")))
        return {{}, QStringLiteral("Error: no complete audio or video stream in restricted MCP probe")};
    const auto& metadata = data["format"];
    const auto duration = QString::fromStdString(metadata.value("duration", std::string{})).toDouble();
    const auto bitRate = QString::fromStdString(metadata.value("bit_rate", std::string{})).toLongLong();
    Json result{{"filename", string(QFileInfo(allowed).fileName())}, {"filepath", string(allowed)},
        {"format", metadata.value("format_name", std::string{})}, {"format_long_name", metadata.value("format_long_name", std::string{})},
        {"size", input.size()}, {"media_type", video ? "video" : "audio"}, {"has_cover", cover},
        {"duration", std::isfinite(duration) && duration > 0 ? duration : 0}, {"bit_rate", std::max<qint64>(0, bitRate)},
        {"codec", video ? video->value("codec_name", std::string("N/A")) : "N/A"},
        {"width", video ? video->value("width", 0) : 0}, {"height", video ? video->value("height", 0) : 0},
        {"audio_codec", audio ? audio->value("codec_name", std::string("N/A")) : "N/A"},
        {"audio_channels", audio ? audio->value("channels", 0) : 0},
        {"audio_sample_rate", audio ? audio->value("sample_rate", std::string("N/A")) : "N/A"},
        {"streams", std::move(data["streams"])}};
    return {std::move(result), {}};
}

QString canonicalWithin(const QString& path, const QStringList& roots) {
    const QFileInfo info(path);
    if (path.isEmpty() || path.contains(QChar::Null) || !info.isAbsolute()) return {};
    const auto canonical = info.canonicalFilePath();
    if (canonical.isEmpty()) return {};
#ifdef Q_OS_WIN
    constexpr auto sensitivity = Qt::CaseInsensitive;
#else
    constexpr auto sensitivity = Qt::CaseSensitive;
#endif
    for (const auto& root : roots) {
        const auto base = QFileInfo(root).canonicalFilePath();
        if (base.isEmpty() || !QFileInfo(base).isDir() || QDir(base).isRoot()) continue;
        if (canonical.compare(base, sensitivity) == 0 || canonical.startsWith(base + u'/', sensitivity)) return canonical;
    }
    return {};
}

WorkerResult fileWork(const std::string& name, const QString& path, const QStringList& roots,
                      const QString& executable, const Request& request, const Authorization& authorized) {
    try {
        if (const auto error = interruption(request, authorized); !error.isEmpty()) return {error, true};
        const auto allowed = canonicalWithin(path, roots);
        if (allowed.isEmpty()) return {QStringLiteral("Error: path not allowed; use an existing absolute path inside the document/source, configured output, temporary or import directory"), true};
        const QFileInfo info(allowed);
        if (const auto error = interruption(request, authorized); !error.isEmpty()) return {error, true};
        Json result;
        if (name == "list_directory") {
            if (!info.isDir()) return {QStringLiteral("Error: directory not found"), true};
            result = Json::array();
            QDirIterator iterator(allowed, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System, QDirIterator::NoIteratorFlags);
            while (iterator.hasNext() && result.size() < 50) {
                if (const auto error = interruption(request, authorized); !error.isEmpty()) return {error, true};
                iterator.next();
                const auto entry = iterator.fileInfo();
                const bool link = entry.isSymLink();
                result.push_back({{"name", string(entry.fileName())}, {"type", link ? "link" : entry.isDir() ? "directory" : "file"},
                                  {"size", link || entry.isDir() ? 0 : entry.size()}});
            }
        } else if (name == "read_file_info") {
            result = {{"path", string(path)}, {"size", info.isDir() ? 0 : info.size()},
                      {"modified", string(info.lastModified().toString(Qt::ISODateWithMs))},
                      {"type", QFileInfo(path).isSymLink() ? "link" : info.isDir() ? "directory" : info.isFile() ? "file" : "other"}};
        } else {
            if (!info.isFile() || info.isSymLink() || QFileInfo(allowed).canonicalFilePath() != allowed)
                return {QStringLiteral("Error: probe requires a regular local media file"), true};
            if (const auto error = interruption(request, authorized); !error.isEmpty()) return {error, true};
            QFile input(allowed);
            if (!input.open(QIODevice::ReadOnly) || input.isSequential() || canonicalWithin(allowed, roots) != allowed)
                return {QStringLiteral("Error: unable to open a regular local MCP media file"), true};
            auto response = restrictedProbe(input, allowed, executable, request, authorized);
            if (!response.error.isEmpty()) return {std::move(response.error), true};
            result = std::move(response.data);
        }
        if (const auto error = interruption(request, authorized); !error.isEmpty()) return {error, true};
        std::size_t budget = 256 * 1024;
        if (!jsonWithinBudget(result, budget)) return {QStringLiteral("Error: metadata response exceeds the MCP size/complexity limit"), true};
        const auto encoded = result.dump();
        if (encoded.size() > static_cast<std::size_t>(maxResponse / 2)) return {QStringLiteral("Error: metadata response exceeds the MCP size limit"), true};
        return {text(encoded), false};
    } catch (const std::exception& error) {
        return {QStringLiteral("Error: ") + QString::fromUtf8(error.what()).left(1024), true};
    } catch (...) {
        return {QStringLiteral("Error: metadata operation failed"), true};
    }
}

QString updateParameters(EditorWorkspace* editor, const std::string& nodeId, const Json& patch) {
    const auto& graph = editor->commands()->graph();
    const auto found = std::find_if(graph.nodes.begin(), graph.nodes.end(), [&](const auto& node) { return node.id == nodeId; });
    if (found == graph.nodes.end()) return QStringLiteral("Error: node not found on canvas");
    if (found->isGate() || found->type == model::PipelineStepType::unknown)
        return QStringLiteral("Error: logic-gate and unknown node parameters are read-only");
    auto candidate = graph.deepCopy();
    auto& node = candidate.nodes[static_cast<std::size_t>(std::distance(graph.nodes.begin(), found))];
    if (!node.params.is_object()) return QStringLiteral("Error: node parameters are not an editable object");
    const bool plugin = node.type == model::PipelineStepType::plugin;
    if (!plugin) for (const auto& [key, value] : patch.items()) node.params[key] = value;
    auto fields = widgets::NodeFormSchema::fields(node);
    if (plugin) {
        const auto envelope = node.params.find("_plugin");
        const auto& catalog = editor->enabledPluginCatalog();
        const auto entry = std::find_if(catalog.begin(), catalog.end(), [&](const auto& item) {
            if (envelope == node.params.end() || !envelope->is_object() || !item.definition.is_object()) return false;
            const auto validIdentity = [](const Json& value) {
                return value.contains("version") && value["version"].is_string() && !value["version"].get_ref<const std::string&>().empty() &&
                    value.contains("schema_version") && value["schema_version"].is_number_integer() && value["schema_version"] > 0;
            };
            const auto& env = *envelope;
            return env.contains("id") && env["id"].is_string() && env.contains("node") && env["node"].is_string() &&
                !item.pluginId.empty() && !item.nodeId.empty() && validIdentity(env) && validIdentity(item.definition) &&
                env["id"] == item.pluginId && env["node"] == item.nodeId && env["version"] == item.definition["version"] &&
                env["schema_version"] == item.definition["schema_version"];
        });
        if (entry == catalog.end()) return QStringLiteral("Error: plugin identity/version is not authorized by the current enabled catalog");
        std::size_t budget = 64 * 1024;
        if (!jsonWithinBudget(entry->definition, budget)) return QStringLiteral("Error: live plugin definition exceeds the MCP form limit");
        fields = widgets::NodeFormSchema::pluginFields(entry->definition.value("fields", Json::array()));
        if (!node.params.contains("values") || !node.params["values"].is_object())
            return QStringLiteral("Error: plugin values must be an editable object");
    }
    for (const auto& [key, value] : patch.items()) {
        if (key == "node_name" || key == "node_color") {
            if (!value.is_string() || value.get_ref<const std::string&>().size() > 512) return QStringLiteral("Error: invalid node annotation");
            node.params[key] = value;
        } else if (plugin && key == "values") {
            if (!value.is_object()) return QStringLiteral("Error: plugin patch values must be an object");
            for (const auto& [fieldKey, fieldValue] : value.items()) {
                const auto field = std::find_if(fields.begin(), fields.end(), [&](const auto& item) { return item.key == "values/" + fieldKey; });
                if (field == fields.end()) return QStringLiteral("Error: unsupported live plugin field: ") + text(fieldKey);
                node.params["values"][fieldKey] = fieldValue;
            }
        } else {
            const auto field = std::find_if(fields.begin(), fields.end(), [&](const auto& item) { return item.key == key; });
            if (plugin || field == fields.end()) return QStringLiteral("Error: unsupported parameter: ") + text(key);
            node.params[key] = value;
        }
    }
    if (!graphWithinBudget(candidate)) return QStringLiteral("Error: parameter change exceeds the MCP graph size/complexity limit");
    // Context validation checks parameter relationships as well as scalar ranges.
    std::optional<QList<qint64>> numbers;
    const auto container = graph.extraFields.find("container_sources");
    if (container != graph.extraFields.end() && container->is_array()) {
        numbers.emplace();
        for (const auto& item : *container) if (item.is_object() && item.contains("index") && item["index"].is_number_integer())
            numbers->push_back(item["index"].get<qint64>());
    }
    for (const auto& field : fields) {
        if (!field.conditionKey.isEmpty()) {
            const auto condition = std::find_if(fields.begin(), fields.end(), [&](const auto& value) { return value.key == field.conditionKey.toStdString(); });
            if (condition == fields.end() || !field.conditionValues.contains(widgets::jsonDisplayText(widgets::NodeFormSchema::value(node, *condition)))) continue;
        }
        const auto value = widgets::NodeFormSchema::value(node, field);
        using K = widgets::FieldKind;
        if ((field.kind == K::text || field.kind == K::file || field.kind == K::directory || field.kind == K::choice) && !value.is_string())
            return QStringLiteral("Error: string parameter required: ") + text(field.key);
        auto error = widgets::NodeFormSchema::validate(field, value);
        if (field.kind == K::json && value.is_string()) error = QStringLiteral("请输入有效 JSON");
        if (error.isEmpty()) error = widgets::NodeFormSchema::validateContext(node, field, {}, numbers);
        if (!error.isEmpty()) return QStringLiteral("Error: ") + text(field.key) + QStringLiteral(": ") + error;
    }
    const auto integrity = persistence::PersistenceService::validateDocument(candidate);
    if (!integrity.empty()) return QStringLiteral("Error: ") + text(integrity.front());
    // A media_type change can invalidate an existing edge. Validate affected edges
    // before committing, using only the current enabled host plugin catalog.
    for (std::size_t index = 0; index < candidate.connections.size(); ++index) {
        const auto edge = candidate.connections[index];
        if (edge.fromNodeId != nodeId && edge.toNodeId != nodeId) continue;
        auto without = candidate.deepCopy();
        without.connections.erase(without.connections.begin() + static_cast<std::ptrdiff_t>(index));
        const auto validation = logic::ConnectionPolicy::validate(without, {edge.fromNodeId, edge.toNodeId, edge.kind, edge.fromPort, edge.toPort}, editor->enabledPluginCatalog());
        if (!validation) return QStringLiteral("Error: parameter change violates connection policy: ") + text(validation.reason);
    }
    (void)editor->commands()->edit([&](auto& destination) { destination = candidate; });
    return {};
}

class Connection;
class McpService final : public QObject {
public:
    explicit McpService(EditorWorkspace* editor);
    ~McpService() override;
    [[nodiscard]] Config config() const { return config_; }
    bool apply(Config value, bool persist);
    void disable();
    void setPermissions(bool write, bool fs);
    void bindTaskQueue(TaskQueue*);
    [[nodiscard]] Json availableTools() const;
    [[nodiscard]] Json resources() const;
    [[nodiscard]] Json queueSnapshot(const QString& id = {}) const;
    [[nodiscard]] bool authorize(const QHostAddress&, const QByteArray&, const QByteArray&) const;
    void dispatch(const Json&, Connection*, std::function<void(Json)>);
    [[nodiscard]] bool active() const { return server_ && server_->isListening() && config_.enabled; }
    [[nodiscard]] quint64 generation() const { return generation_; }
    [[nodiscard]] bool allowedHostHeader(const QByteArray&) const;
private:
    void acceptConnections();
    void stop();
    void publish(const QString& error = {});
    void callTool(const Json&, const std::string&, const Json&, Connection*, std::function<void(Json)>);
    QStringList knownRoots(const RuntimeSettings&) const;
    void appendLog(const QString&, const char* source);
    QPointer<EditorWorkspace> editor_;
    QPointer<TaskQueue> taskQueue_;
    QMetaObject::Connection queueMessages_;
    QMetaObject::Connection queueDestroyed_;
    Json logs_ = Json::array();
    QByteArray bearerToken_;
    QTcpServer* server_ = nullptr;
    QSet<Connection*> connections_;
    Config config_;
    quint64 generation_ = 0;
    int workers_ = 0;
    Authorization fsAuthorization_ = std::make_shared<std::atomic_bool>(false);
};

class Connection final : public QObject {
public:
    Connection(McpService* service, QTcpSocket* socket) : QObject(service), service_(service), socket_(socket) {
        socket_->setParent(this);
        socket_->setReadBufferSize(maxHeaders + maxBody + 1);
        timer_.setParent(this);
        timer_.setSingleShot(true);
        connect(&timer_, &QTimer::timeout, this, [this] {
            request_->cancelled.store(true);
            if (responded_) { socket_->abort(); deleteLater(); }
            else send(408, rpcError(nullptr, -32000, "MCP request timed out"));
        });
        connect(socket_, &QTcpSocket::readyRead, this, [this] { readInput(); });
        connect(socket_, &QTcpSocket::disconnected, this, [this] { request_->cancelled.store(true); deleteLater(); });
        connect(socket_, &QTcpSocket::errorOccurred, this, [this] { if (socket_->state() == QAbstractSocket::UnconnectedState) deleteLater(); });
        timer_.start(bodyTimeoutMs);
        QTimer::singleShot(0, this, [this] { readInput(); });
    }
    ~Connection() override { request_->cancelled.store(true); }
    [[nodiscard]] Request request() const { return request_; }
    void abort() { request_->cancelled.store(true); responded_ = true; timer_.stop(); socket_->abort(); deleteLater(); }
    void send(int status, const Json& result = Json()) {
        if (responded_ || socket_->state() == QAbstractSocket::UnconnectedState) return;
        request_->cancelled.store(true);
        responded_ = true;
        QByteArray body;
        if (status != 202) {
            try { body = QByteArray::fromStdString(result.dump(-1, ' ', false, Json::error_handler_t::replace)); }
            catch (...) { body = QByteArray::fromStdString(rpcError(nullptr, -32603, "Response encoding failed").dump()); }
        }
        if (body.size() > maxResponse) {
            status = 413;
            body = QByteArray::fromStdString(rpcError(nullptr, -32000, "Response exceeds MCP size limit").dump());
        }
        const QByteArray reason = status == 200 ? "OK" : status == 202 ? "Accepted" : status == 408 ? "Request Timeout" :
                                  status == 401 ? "Unauthorized" : status == 403 ? "Forbidden" : status == 405 ? "Method Not Allowed" : status == 413 ? "Payload Too Large" :
                                  status == 503 ? "Service Unavailable" : "Bad Request";
        QByteArray header = "HTTP/1.1 " + QByteArray::number(status) + ' ' + reason + "\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: " +
                            QByteArray::number(body.size()) + "\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n";
        socket_->write(header);
        socket_->write(body);
        timer_.start(1500);
        socket_->disconnectFromHost();
    }
    [[nodiscard]] bool pending() const { return !responded_ && socket_->state() == QAbstractSocket::ConnectedState; }
private:
    void readInput() {
        if (responded_) { socket_->readAll(); return; }
        if (dispatched_) {
            if (socket_->bytesAvailable() > 0) { socket_->readAll(); send(400, rpcError(nullptr, -32600, "HTTP pipelining is not supported")); }
            return;
        }
        const auto available = socket_->bytesAvailable();
        const auto cap = headerComplete_ ? expectedBody_ : maxHeaders + maxBody;
        if (available > cap - buffer_.size()) { send(413, rpcError(nullptr, -32600, "Request exceeds MCP size limit")); return; }
        buffer_.append(socket_->read(available));
        if (!headerComplete_) {
            const auto end = buffer_.indexOf("\r\n\r\n");
            if (end < 0) { if (buffer_.size() > maxHeaders) send(413, rpcError(nullptr, -32600, "HTTP headers too large")); return; }
            if (end > maxHeaders) { send(413, rpcError(nullptr, -32600, "HTTP headers too large")); return; }
            if (!parseHeaders(buffer_.left(end))) return;
            buffer_.remove(0, end + 4);
            headerComplete_ = true;
        }
        if (buffer_.size() > expectedBody_) { send(400, rpcError(nullptr, -32600, "Unexpected bytes after HTTP request")); return; }
        if (buffer_.size() != expectedBody_) return;
        dispatched_ = true;
        request_->deadline = Clock::now() + std::chrono::milliseconds(operationTimeoutMs);
        timer_.setTimerType(Qt::PreciseTimer);
        timer_.start(operationTimeoutMs);
        try {
            auto decoded = parseRequest(buffer_);
            buffer_.clear();
            batch_ = decoded.is_array();
            if (batch_) {
                if (decoded.empty() || decoded.size() > 16) { send(400, rpcError(nullptr, -32600, "Batch requires 1 to 16 items")); return; }
                requests_ = std::move(decoded);
            } else requests_ = Json::array({std::move(decoded)});
            dispatchNext();
        } catch (const std::exception&) { send(400, rpcError(nullptr, -32700, "Invalid JSON or JSON size/complexity limit exceeded")); }
    }
    bool parseHeaders(const QByteArray& header) {
        auto lines = header.split('\n');
        if (lines.isEmpty() || lines.size() > 65) { send(400, rpcError(nullptr, -32600, "Invalid HTTP headers")); return false; }
        auto first = lines.takeFirst();
        if (first.endsWith('\r')) first.chop(1);
        const auto request = first.split(' ');
        if (request.size() != 3 || (request[2] != "HTTP/1.1" && request[2] != "HTTP/1.0")) { send(400, rpcError(nullptr, -32600, "Invalid HTTP request line")); return false; }
        if (request[0] != "POST") { send(405, rpcError(nullptr, -32600, "Only POST allowed")); return false; }
        if (request[1] != "/") { send(400, rpcError(nullptr, -32600, "Use the root HTTP endpoint /")); return false; }
        QMap<QByteArray, QByteArray> fields;
        for (auto line : lines) {
            if (line.endsWith('\r')) line.chop(1);
            const auto colon = line.indexOf(':');
            if (colon < 1 || line.size() > 4096 || line.startsWith(' ') || line.startsWith('	')) { send(400, rpcError(nullptr, -32600, "Invalid HTTP header")); return false; }
            const auto name = line.left(colon).toLower();
            if (std::any_of(name.begin(), name.end(), [](char c) { return !(c >= 'a' && c <= 'z') && !(c >= '0' && c <= '9') && c != '-'; }) || fields.contains(name)) { send(400, rpcError(nullptr, -32600, "Duplicate or invalid HTTP header")); return false; }
            const auto value = line.mid(colon + 1).trimmed();
            if (std::any_of(value.begin(), value.end(), [](char c) { return static_cast<unsigned char>(c) < 32 && c != '	'; })) { send(400, rpcError(nullptr, -32600, "Invalid HTTP header value")); return false; }
            fields.insert(name, value);
        }
        if (!service_->active()) { send(403, rpcError(nullptr, -32000, "MCP service is disabled")); return false; }
        if (!service_->authorize(socket_->peerAddress(), fields.value("authorization"), fields.value("x-mcp-token"))) {
            send(401, rpcError(nullptr, -32000, "Unauthorized: supply the current MCP Bearer token")); return false;
        }
        if (!service_->allowedHostHeader(fields.value("host")) || fields.contains("origin")) { send(403, rpcError(nullptr, -32000, "Only direct MCP clients with a valid Host are supported")); return false; }
        if (fields.contains("transfer-encoding") || fields.contains("expect")) { send(400, rpcError(nullptr, -32600, "Chunked bodies and Expect are not supported; send Content-Length")); return false; }
        const auto type = fields.value("content-type").split(';').value(0).trimmed().toLower();
        if (type != "application/json") { send(400, rpcError(nullptr, -32600, "Content-Type must be application/json")); return false; }
        const auto length = fields.value("content-length");
        bool ok = false;
        const auto size = length.toLongLong(&ok);
        if (length.isEmpty() || std::any_of(length.begin(), length.end(), [](char c) { return c < '0' || c > '9'; }) || !ok || size < 1 || size > maxBody) { send(size > maxBody ? 413 : 400, rpcError(nullptr, -32600, "Content-Length must be 1 to 262144 bytes")); return false; }
        expectedBody_ = static_cast<qsizetype>(size);
        return true;
    }
    void dispatchNext() {
        if (!pending()) return;
        if (index_ == requests_.size()) {
            if (responses_.empty()) send(202);
            else send(200, batch_ ? responses_ : responses_.front());
            return;
        }
        const auto guard = QPointer<Connection>(this);
        service_->dispatch(requests_[index_++], this, [guard](Json response) {
            if (!guard || !guard->pending()) return;
            if (!response.is_null()) guard->responses_.push_back(std::move(response));
            QTimer::singleShot(0, guard, [guard] { if (guard) guard->dispatchNext(); });
        });
    }
    Request request_ = std::make_shared<RequestState>();
    McpService* service_; // Owned by service, never used after QObject teardown.
    QTcpSocket* socket_; // Child.
    QTimer timer_;
    QByteArray buffer_;
    qsizetype expectedBody_ = 0;
    bool headerComplete_ = false;
    bool dispatched_ = false;
    bool responded_ = false;
    bool batch_ = false;
    Json requests_ = Json::array();
    Json responses_ = Json::array();
    std::size_t index_ = 0;
};

McpService::McpService(EditorWorkspace* editor) : QObject(editor), editor_(editor), config_(loadConfig()) {
    setObjectName(QString::fromLatin1(serviceName));
    connect(editor, &EditorWorkspace::message, this, [this](const QString& value) { appendLog(value, "editor"); });
    if (config_.enabled) apply(config_, false);
    else publish();
}
McpService::~McpService() {
    fsAuthorization_->store(false);
    // Editor's C++ members may already have been destroyed: teardown never reads them.
    if (server_) server_->close();
    for (auto* connection : std::as_const(connections_)) {
        QObject::disconnect(connection, nullptr, this, nullptr);
        connection->abort();
    }
    // Workers own their request/authorization state and reap on their own thread;
    // QObject watcher teardown never waits on the GUI thread.
}

void McpService::publish(const QString& error) {
    const bool running = active();
    const auto host = running ? server_->serverAddress().toString() : QString();
    const auto port = running ? server_->serverPort() : 0;
    const auto endpoint = running ? QStringLiteral("http://%1:%2/").arg(host.contains(u':') ? u'[' + host + u']' : host).arg(port) : QString();
    setProperty("running", running);
    setProperty("endpoint", endpoint);
    setProperty("error", error);
    setProperty("enabled", config_.enabled);
    setProperty("requiresAuth", running && mcp_network::requiresAuthentication(server_->serverAddress()));
    setProperty("bearerToken", running ? bearerToken_ : QByteArray());
    setProperty("revision", property("revision").toULongLong() + 1);
    if (editor_) {
        editor_->setProperty("mcpRunning", running);
        editor_->setProperty("mcpBoundPort", port);
        editor_->setProperty("mcpEndpoint", endpoint);
        editor_->setProperty("mcpLastError", error);
    }
}

void McpService::stop() {
    ++generation_;
    bearerToken_.clear();
    fsAuthorization_->store(false);
    fsAuthorization_ = std::make_shared<std::atomic_bool>(false);
    if (server_) { server_->close(); server_->deleteLater(); server_ = nullptr; }
    const auto existing = connections_;
    for (auto* connection : existing) connection->abort();
}

bool McpService::apply(Config value, bool persist) {
    QHostAddress bind;
    const auto error = validateConfig(value, &bind);
    if (!error.isEmpty()) { publish(error); return false; }
    if (!value.enabled) {
        stop(); config_ = std::move(value);
        if (persist) setProperty("saveFailed", !saveConfig(config_));
        publish(); return true;
    }
    if (!server_ || !server_->isListening() || server_->serverAddress() != bind || server_->serverPort() != value.port) {
        const auto token = mcp_network::requiresAuthentication(bind) ? mcp_network::generateBearerToken() : QByteArray();
        auto candidate = std::make_unique<QTcpServer>();
        candidate->setMaxPendingConnections(maxConnections);
        if (!candidate->listen(bind, static_cast<quint16>(value.port))) {
            publish(QStringLiteral("无法监听 %1:%2：%3%4").arg(value.host).arg(value.port).arg(candidate->errorString(), active() ? QStringLiteral("。原地址仍在监听，未保存新连接配置。") : QStringLiteral("。服务未启动。")));
            return false;
        }
        stop();
        server_ = candidate.release(); server_->setParent(this);
        bearerToken_ = token;
        connect(server_, &QTcpServer::newConnection, this, [this] { acceptConnections(); });
    }
    config_ = std::move(value);
    if (!config_.allowFs) {
        fsAuthorization_->store(false);
        fsAuthorization_ = std::make_shared<std::atomic_bool>(false);
    } else fsAuthorization_->store(true);
    if (persist) setProperty("saveFailed", !saveConfig(config_));
    publish();
    return true;
}

void McpService::disable() {
    stop(); config_.enabled = false;
    setProperty("saveFailed", !saveConfig(config_));
    publish();
}

void McpService::setPermissions(bool write, bool fs) {
    config_.allowWrite = write; config_.allowFs = fs;
    if (!fs) { fsAuthorization_->store(false); fsAuthorization_ = std::make_shared<std::atomic_bool>(false); }
    else fsAuthorization_->store(active());
    setProperty("saveFailed", !saveConfig(config_));
    publish();
}

bool McpService::authorize(const QHostAddress& peer, const QByteArray& authorization, const QByteArray& tokenHeader) const {
    return active() && mcp_network::authorizeRequest(server_->serverAddress(), peer, bearerToken_, authorization, tokenHeader);
}

bool McpService::allowedHostHeader(const QByteArray& header) const {
    if (!server_ || header.isEmpty()) return false;
    const QUrl url(QStringLiteral("http://") + QString::fromLatin1(header), QUrl::StrictMode);
    if (!url.isValid() || !url.userInfo().isEmpty() || !url.path().isEmpty() || url.hasQuery() || url.hasFragment() || url.port(80) != server_->serverPort()) return false;
    const QHostAddress address(url.host() == QStringLiteral("localhost") ? QHostAddress(QHostAddress::LocalHost) : QHostAddress(url.host()));
    if (address.isNull() || address.isMulticast()) return false;
    const auto bound = server_->serverAddress();
    if (!mcp_network::requiresAuthentication(bound)) return address.isLoopback();
    if (bound == QHostAddress::Any || bound == QHostAddress::AnyIPv4 || bound == QHostAddress::AnyIPv6)
        return address.isLoopback() || QNetworkInterface::allAddresses().contains(address);
    return address == bound;
}

void McpService::appendLog(const QString& value, const char* source) {
    if (value.isEmpty()) return;
    if (logs_.size() == 30) logs_.erase(logs_.begin());
    logs_.push_back({{"time", string(QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs))},
                     {"message", string(value.left(2048))}, {"source", source}});
}

void McpService::bindTaskQueue(TaskQueue* queue) {
    if (taskQueue_ == queue) return;
    QObject::disconnect(queueMessages_);
    QObject::disconnect(queueDestroyed_);
    taskQueue_ = queue;
    if (queue) {
        queueMessages_ = connect(queue, &TaskQueue::message, this, [this](const QString& value) { appendLog(value, "tasks"); });
        queueDestroyed_ = connect(queue, &QObject::destroyed, this, [this] { taskQueue_ = nullptr; publish(); });
    }
    publish();
}

Json McpService::availableTools() const {
    Json result = Json::array();
    for (const auto& item : tools()) {
        const auto& name = item["name"];
        if (!taskQueue_ && (name == "list_tasks" || name == "get_task_info" || name == "cancel_tasks")) continue;
        result.push_back(item);
    }
    return result;
}

Json McpService::resources() const {
    Json result = Json::array({{{"uri", "pipeline://current"}, {"name", "Current pipeline"}, {"mimeType", "application/json"}}});
    if (taskQueue_) result.push_back({{"uri", "tasks://all"}, {"name", "Task queue"}, {"mimeType", "application/json"}});
    return result;
}

Json McpService::queueSnapshot(const QString& id) const {
    if (!taskQueue_) throw std::runtime_error("Task queue is not bound");
    const auto& tasks = taskQueue_->tasks();
    if (tasks.size() > 1000) throw std::runtime_error("Task queue exceeds MCP response limit");
    Json result = Json::array();
    std::size_t budget = 256 * 1024;
    for (const auto& task : tasks) {
        if (!id.isEmpty() && task.id != id) continue;
        if (task.id.size() > 256 || task.plan.inputPath.size() > 4096 || task.plan.outputPath.size() > 4096 || task.error.size() > 8192)
            throw std::runtime_error("Task details exceed MCP response limit");
        const auto status = [&] {
            switch (task.status) {
            case TaskStatus::pending: return "pending";
            case TaskStatus::running: return "running";
            case TaskStatus::cancelling: return "cancelling";
            case TaskStatus::completed: return "completed";
            case TaskStatus::failed: return "failed";
            case TaskStatus::cancelled: return "cancelled";
            }
            return "unknown";
        }();
        const auto total = task.plan.steps.size();
        const auto completed = std::clamp<qsizetype>(task.completedSteps, 0, total);
        Json item{{"id", string(task.id)}, {"filename", string(QFileInfo(task.plan.inputPath).fileName())}, {"status", status},
                  {"completed_steps", completed}, {"total_steps", total}, {"output_bytes", task.outputBytes},
                  {"progress", total > 0 ? 100.0 * static_cast<double>(completed) / static_cast<double>(total) : 0.0}};
        if (config_.allowFs) {
            item["inputPath"] = string(task.plan.inputPath);
            item["outputPath"] = string(task.plan.outputPath);
            if (!task.error.isEmpty()) item["error"] = string(task.error);
        }
        if (!jsonWithinBudget(item, budget)) throw std::runtime_error("Task queue exceeds MCP response limit");
        if (!id.isEmpty()) return item;
        result.push_back(std::move(item));
    }
    if (!id.isEmpty()) throw std::runtime_error("Task not found; use an ID from list_tasks");
    return result;
}

void McpService::acceptConnections() {
    while (server_ && server_->hasPendingConnections()) {
        auto* socket = server_->nextPendingConnection();
        if (!socket) break;
        if (!active() || connections_.size() >= maxConnections ||
            (!mcp_network::requiresAuthentication(server_->serverAddress()) && !socket->peerAddress().isLoopback())) { socket->abort(); socket->deleteLater(); continue; }
        auto* connection = new Connection(this, socket);
        connections_.insert(connection);
        connect(connection, &QObject::destroyed, this, [this, connection] { connections_.remove(connection); });
    }
}

QStringList McpService::knownRoots(const RuntimeSettings& runtime) const {
    QStringList result{QDir::tempPath()};
    if (!runtime.defaultOutputDir.isEmpty() && QFileInfo(runtime.defaultOutputDir).isAbsolute()) result.push_back(runtime.defaultOutputDir);
    const auto documents = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    if (!documents.isEmpty()) result.push_back(QDir(documents).filePath(QStringLiteral("ffmpegpp_imports")));
    if (editor_) {
        if (!editor_->documentPath().isEmpty()) result.push_back(QFileInfo(editor_->documentPath()).absolutePath());
        if (!editor_->sourcePath().isEmpty()) result.push_back(QFileInfo(editor_->sourcePath()).absolutePath());
    }
    result.removeDuplicates();
    return result;
}

void McpService::dispatch(const Json& request, Connection* connection, std::function<void(Json)> done) {
    if (!active() || !editor_) { done(rpcError(nullptr, -32000, "MCP service is disabled")); return; }
    if (!request.is_object()) { done(rpcError(nullptr, -32600, "Invalid Request")); return; }
    const auto id = request.value("id", Json());
    const bool validId = id.is_null() || (id.is_string() && id.get_ref<const std::string&>().size() <= 256) || (id.is_number() && std::isfinite(id.get<double>()));
    if (request.value("jsonrpc", Json()) != "2.0" || !request.contains("method") || !request["method"].is_string() ||
        request["method"].get_ref<const std::string&>().empty() || request["method"].get_ref<const std::string&>().size() > 128 || !validId) {
        done(rpcError(nullptr, -32600, "Invalid Request")); return;
    }
    if (request.contains("params") && !request["params"].is_object()) { done(rpcError(id, -32602, "Invalid params: expected a named object")); return; }
    // Flutter suppresses valid notifications before any tool callback executes.
    if (!request.contains("id")) { done(nullptr); return; }
    const auto params = request.value("params", Json::object());
    const auto method = request["method"].get<std::string>();
    try {
        if (method == "initialize") {
            if (params.contains("protocolVersion") && !params["protocolVersion"].is_string()) { done(rpcError(id, -32602, "protocolVersion must be a string")); return; }
            auto version = params.value("protocolVersion", std::string("2024-11-05"));
            if (version != "2024-11-05" && version != "2025-03-26" && version != "2025-06-18") version = "2024-11-05";
            done(rpcResult(id, {{"protocolVersion", version}, {"capabilities", {{"tools", Json::object()}, {"resources", Json::object()}}},
                                {"serverInfo", {{"name", "ffmpegpp"}, {"version", "6.0.0-beta3"}}},
                                {"instructions", "Qt HTTP MCP subset. Use tools/list for currently bound capabilities. Nonloopback listeners require Bearer authentication. No SSE, task submission or AI chat tools."}}));
        } else if (method == "ping") done(rpcResult(id, Json::object()));
        else if (method == "tools/list") done(rpcResult(id, {{"tools", availableTools()}}));
        else if (method == "tools/call") {
            if (!params.contains("name") || !params["name"].is_string() || params["name"].get_ref<const std::string&>().empty() ||
                (params.contains("arguments") && !params["arguments"].is_object())) { done(rpcError(id, -32602, "Invalid tool name or arguments")); return; }
            const auto name = params["name"].get<std::string>();
            const auto* spec = findTool(name);
            const auto args = params.value("arguments", Json::object());
            if (!spec) { done(toolResult(id, QStringLiteral("Unknown or unsupported tool; call tools/list for this Qt subset"), true)); return; }
            if (!argumentsValid(*spec, args)) { done(rpcError(id, -32602, "Invalid arguments: follow this tool's inputSchema")); return; }
            callTool(id, name, args, connection, done);
        } else if (method == "resources/list") {
            done(rpcResult(id, {{"resources", resources()}}));
        } else if (method == "resources/read") {
            const auto uri = params.value("uri", Json());
            if (uri != "pipeline://current" && (uri != "tasks://all" || !taskQueue_)) { done(rpcError(id, -32602, "Unknown or unavailable resource; use resources/list")); return; }
            if (!config_.allowFs) { done(rpcError(id, -32000, "MCP file system access is disabled")); return; }
            Json data;
            if (uri == "tasks://all") data = queueSnapshot();
            else {
                const auto& graph = editor_->commands()->graph();
                if (!graphWithinBudget(graph)) { done(rpcError(id, -32000, "Graph exceeds MCP response limit")); return; }
                data = graph.toJson();
            }
            done(rpcResult(id, {{"contents", Json::array({{{"uri", uri}, {"mimeType", "application/json"}, {"text", data.dump()}}})}}));
        } else done(rpcError(id, -32601, "Method not found"));
    } catch (const std::exception&) { done(rpcError(id, -32603, "MCP operation failed validation or encoding")); }
}

void McpService::callTool(const Json& id, const std::string& name, const Json& args, Connection* connection, std::function<void(Json)> done) {
    const auto* spec = findTool(name);
    if (spec && !(*spec)["annotations"]["readOnlyHint"].get<bool>()) {
        if (!config_.allowWrite) { done(toolResult(id, QStringLiteral("Error: MCP write access is disabled; enable Allow write in MCP settings"), true)); return; }
        const auto& extra = editor_->commands()->graph().extraFields;
        if (name != "cancel_tasks" && (editor_->documentReadOnly() || (extra.contains("_fppx3_read_only") && extra["_fppx3_read_only"] != false))) { done(toolResult(id, QStringLiteral("Error: document is read-only"), true)); return; }
        if (name != "cancel_tasks" && editor_->busy()) { done(toolResult(id, QStringLiteral("Error: editor is busy; retry after its current operation finishes"), true)); return; }
    }
    if (name == "read_logs") {
        if (!config_.allowFs) { done(toolResult(id, QStringLiteral("Error: MCP file system access is disabled; enable Allow file access in MCP settings"), true)); return; }
        done(toolResult(id, text(logs_.dump()))); return;
    }
    if (name == "list_tasks" || name == "get_task_info" || name == "cancel_tasks") {
        if (!taskQueue_) { done(toolResult(id, QStringLiteral("Error: no task queue is bound to this editor"), true)); return; }
        if (name == "cancel_tasks") {
            taskQueue_->stopAll();
            done(toolResult(id, QStringLiteral("Cancellation requested for this queue; running tasks may still be cancelling")));
        } else {
            try { done(toolResult(id, text(queueSnapshot(name == "get_task_info" ? text(args["taskId"].get<std::string>()) : QString()).dump()))); }
            catch (const std::exception& error) { done(toolResult(id, QStringLiteral("Error: ") + QString::fromUtf8(error.what()), true)); }
        }
        return;
    }
    if (name == "list_directory" || name == "read_file_info" || name == "probe_video") {
        if (!config_.allowFs) { done(toolResult(id, QStringLiteral("Error: MCP file system access is disabled; enable Allow file access in MCP settings"), true)); return; }
        if (workers_ >= maxWorkers) { done(toolResult(id, QStringLiteral("Error: MCP metadata workers are busy; retry after a pending operation finishes"), true)); return; }
        const auto path = text(args[name == "probe_video" ? "filepath" : "path"].get<std::string>());
        const auto runtime = loadRuntimeSettings();
        const auto roots = knownRoots(runtime);
        const auto executable = name == "probe_video" ? resolvedRuntimePaths(runtime).ffprobe : QString();
        const auto request = connection->request();
        const auto authorization = fsAuthorization_;
        const auto stamp = generation_;
        const auto guard = QPointer<Connection>(connection);
        auto* watcher = new QFutureWatcher<WorkerResult>(this);
        ++workers_;
        connect(watcher, &QFutureWatcher<WorkerResult>::finished, this, [this, watcher, guard, stamp, authorization, id, done] {
            --workers_;
            const auto result = watcher->result();
            watcher->deleteLater();
            if (!guard || !guard->pending() || stamp != generation_ || !active()) return;
            if (!config_.allowFs || !authorization->load()) done(toolResult(id, QStringLiteral("Error: MCP file access was revoked"), true));
            else done(toolResult(id, result.value, result.error));
        });
        watcher->setFuture(QtConcurrent::run([name, path, roots, executable, request, authorization] {
            return fileWork(name, path, roots, executable, request, authorization);
        }));
        return;
    }
    auto* stack = editor_->commands();
    const auto& graph = stack->graph();
    if (!graphWithinBudget(graph)) { done(toolResult(id, QStringLiteral("Error: graph exceeds MCP operation limit"), true)); return; }
    const auto success = [&](const QString& value) { done(toolResult(id, value)); };
    const auto failure = [&](const QString& value) { done(toolResult(id, value, true)); };
    if (name == "list_nodes" || name == "list_connections") {
        Json value = Json::array();
        if (name == "list_nodes") for (const auto& node : graph.nodes) value.push_back(node.toJson());
        else for (const auto& edge : graph.connections) value.push_back(edge.toJson());
        success(text(value.dump()));
    } else if (name == "get_graph_stats") {
        success(text(Json{{"nodes", graph.nodes.size()}, {"gates", std::count_if(graph.nodes.begin(), graph.nodes.end(), [](const auto& n) { return n.isGate(); })},
                          {"connections", graph.connections.size()}, {"start", std::count_if(graph.nodes.begin(), graph.nodes.end(), [](const auto& n) { return n.type == model::PipelineStepType::start; })},
                          {"output", std::count_if(graph.nodes.begin(), graph.nodes.end(), [](const auto& n) { return n.type == model::PipelineStepType::output; })}}.dump()));
    } else if (name == "get_node_types") {
        Json value = Json::array();
        for (const auto& item : model::NodeCatalog::builtInNodes()) if (item.nodeType && *item.nodeType != model::PipelineStepType::plugin && *item.nodeType != model::PipelineStepType::unknown)
            value.push_back({{"name", model::pipelineTypeName(*item.nodeType)}, {"label", item.label}});
        success(text(value.dump()));
    } else if (name == "error_check") {
        if (graph.nodes.size() > 128 || graph.connections.size() > 256) { failure(QStringLiteral("Error: run validation from the editor for graphs above 128 nodes/256 connections")); return; }
        const auto errors = editor_->taskValidationErrors();
        success(errors.isEmpty() ? QStringLiteral("No errors found") : errors.join(QStringLiteral("; ")));
    } else if (name == "undo" || name == "redo") {
        const bool changed = name == "undo" ? stack->undo() : stack->redo();
        if (changed) success(name == "undo" ? QStringLiteral("Undo executed") : QStringLiteral("Redo executed"));
        else failure(QStringLiteral("Error: no action available to undo/redo"));
    } else if (name == "save") {
        const auto path = editor_->documentPath();
        if (path.isEmpty()) { failure(QStringLiteral("Error: save this new document in the editor first; MCP never opens a Save As dialog")); return; }
        const auto guard = QPointer<Connection>(connection);
        const auto editor = editor_;
        auto* observer = new QObject(connection);
        connect(editor_, &EditorWorkspace::operationFinished, observer, [observer, guard, editor, path, id, done](bool ok) {
            if (!guard || !editor || editor->busy()) return;
            QObject::disconnect(editor, nullptr, observer, nullptr);
            observer->deleteLater();
            if (guard->pending()) done(toolResult(id, ok && editor->documentPath() == path ? QStringLiteral("Save completed") : QStringLiteral("Error: save failed; document edits were preserved"), !ok || editor->documentPath() != path));
        });
        editor_->saveDocument(path);
    } else if (name == "add_node") {
        if (graph.nodes.size() == maxGraphNodes) { failure(QStringLiteral("Error: MCP node limit reached")); return; }
        const auto type = args["type"].get<std::string>();
        if (editor_->createNode(text(type), {}, QPointF(args.value("x", 200.0), args.value("y", 200.0))))
            success(QStringLiteral("Node added: ") + text(stack->graph().nodes.back().id) + QStringLiteral(" (type: ") + text(type) + u')');
        else failure(QStringLiteral("Error: node type is not available in this editor"));
    } else if (name == "modify_node_params" || name == "rename_node") {
        const auto nodeId = args["nodeId"].get<std::string>();
        const auto patch = name == "rename_node" ? Json{{"node_name", args["name"]}} : args["params"];
        const auto error = updateParameters(editor_, nodeId, patch);
        if (error.isEmpty()) success(QStringLiteral("Node ") + text(nodeId) + QStringLiteral(" params updated"));
        else failure(error);
    } else if (name == "delete_node") {
        const auto nodeId = text(args["nodeId"].get<std::string>());
        const auto previous = stack->selection();
        stack->setSelection({nodeId});
        const bool changed = stack->deleteSelection();
        stack->setSelection(previous);
        if (changed) success(QStringLiteral("Node ") + nodeId + QStringLiteral(" deleted"));
        else failure(QStringLiteral("Error: node not found"));
    } else if (name == "connect_nodes") {
        const canvas::PortHit from{text(args["fromNodeId"].get<std::string>()), QStringLiteral("data_out"), true, false, 0};
        const canvas::PortHit to{text(args["toNodeId"].get<std::string>()), QStringLiteral("data_in"), false, false, 0};
        if (graph.connections.size() == maxGraphEdges) { failure(QStringLiteral("Error: MCP connection limit reached")); return; }
        if (editor_->connectPorts(from, to)) success(QStringLiteral("Connected ") + from.nodeId + QStringLiteral(" → ") + to.nodeId);
        else failure(QStringLiteral("Error: connection rejected by editor policy; check nodes, media type and existing connections"));
    } else if (name == "disconnect_nodes") {
        const auto idToRemove = args["connectionId"].get<std::string>();
        const bool changed = stack->edit([&](auto& target) { std::erase_if(target.connections, [&](const auto& edge) { return edge.id == idToRemove; }); });
        if (changed) success(QStringLiteral("Connection removed")); else failure(QStringLiteral("Error: connection not found"));
    }
}

McpService* serviceFor(EditorWorkspace* editor) {
    if (!editor) return nullptr;
    for (auto* child : editor->children()) if (child->objectName() == QString::fromLatin1(serviceName))
        if (auto* service = dynamic_cast<McpService*>(child)) return service;
    return new McpService(editor);
}

QLabel* makeLabel(const QString& value, QWidget* parent, const char* name, bool muted = false) {
    auto* label = new QLabel(value, parent);
    label->setObjectName(QString::fromLatin1(name));
    label->setTextFormat(Qt::PlainText);
    label->setWordWrap(true);
    label->setMinimumWidth(0);
    label->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    if (muted) label->setProperty("role", "muted");
    return label;
}

class SettingsPanel final : public QScrollArea {
public:
    SettingsPanel(EditorWorkspace* editor, QWidget* parent) : QScrollArea(parent), service_(serviceFor(editor)) {
        setObjectName(QStringLiteral("mcp_settings_panel"));
        setProperty(general_settings::searchKeywordsProperty, QStringLiteral("监听地址 访问令牌 认证 文件系统 连接 权限 listen host port token authentication filesystem access permissions"));
        setWidgetResizable(true);
        setFrameShape(QFrame::NoFrame);
        setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        auto* content = new QWidget(this);
        auto* layout = new QVBoxLayout(content);
        layout->setContentsMargins(20, 20, 20, 20);
        layout->setSpacing(14);
        layout->addWidget(makeLabel(QStringLiteral("MCP 服务"), content, "page_heading"));
        layout->addWidget(makeLabel(QStringLiteral("允许外部 AI 客户端通过 HTTP JSON-RPC 访问当前节点图与已绑定队列。默认仅本机；非回环地址强制使用随机访问令牌，服务随编辑器关闭。"), content, "mcp_description", true));
        layout->addWidget(makeLabel(QStringLiteral("无需启用 MCP，也可在节点编辑器中手动编辑流程并通过队列运行任务。"), content, "mcp_offline_hint", true));
        enabled_ = new QCheckBox(QStringLiteral("启用 MCP 服务（应用后监听）"), content);
        enabled_->setObjectName(QStringLiteral("mcp_enabled"));
        layout->addWidget(enabled_);
        status_ = makeLabel({}, content, "mcp_status"); layout->addWidget(status_);
        connectionState_ = makeLabel({}, content, "mcp_connection_state", true);
        layout->addWidget(connectionState_);
        endpoint_ = makeLabel({}, content, "mcp_endpoint", true);
        endpoint_->setProperty(general_settings::translationDataProperty, true);
        endpoint_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        layout->addWidget(endpoint_);
        auto* connection = new QGroupBox(QStringLiteral("连接"), content);
        auto* form = new QFormLayout(connection);
        form->setRowWrapPolicy(QFormLayout::WrapAllRows);
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        host_ = new QLineEdit(connection); host_->setObjectName(QStringLiteral("mcp_host")); host_->setMaxLength(64);
        port_ = new QLineEdit(connection); port_->setObjectName(QStringLiteral("mcp_port")); port_->setMaxLength(5);
        port_->setInputMethodHints(Qt::ImhDigitsOnly);
        form->addRow(QStringLiteral("监听地址"), host_); host_->setAccessibleName(QStringLiteral("MCP 监听地址"));
        form->addRow(QStringLiteral("端口"), port_); port_->setAccessibleName(QStringLiteral("MCP 端口"));
        form->addRow(makeLabel(QStringLiteral("支持 localhost、IPv4 和 IPv6（例如 127.0.0.1、::1、局域网地址或 0.0.0.0）。非回环监听必须使用下方访问令牌。编辑不会立即重启，点击应用后实际绑定。"), connection, "mcp_connection_hint", true));
        apply_ = new QPushButton(QStringLiteral("应用连接设置"), connection); apply_->setObjectName(QStringLiteral("mcp_apply")); apply_->setProperty("role", "primary");
        form->addRow(apply_);
        revert_ = new QPushButton(QStringLiteral("还原连接草稿"), connection);
        revert_->setObjectName(QStringLiteral("mcp_revert"));
        form->addRow(revert_);
        connect(revert_, &QPushButton::clicked, this, [this] {
            if (!service_) return;
            const auto config = static_cast<McpService*>(service_.data())->config();
            const QSignalBlocker block(enabled_);
            enabled_->setChecked(config.enabled);
            host_->setText(config.host);
            port_->setText(QString::number(config.port));
            refresh();
        });
        token_ = new QLineEdit(connection); token_->setObjectName(QStringLiteral("mcp_bearer_token"));
        token_->setReadOnly(true); token_->setEchoMode(QLineEdit::Password);
        token_->setAccessibleName(QStringLiteral("MCP 访问令牌"));
        form->addRow(QStringLiteral("访问令牌"), token_);
        showToken_ = new QCheckBox(QStringLiteral("显示访问令牌"), connection);
        showToken_->setObjectName(QStringLiteral("mcp_show_token"));
        form->addRow(showToken_);
        connect(showToken_, &QCheckBox::toggled, token_, [this](bool show) { token_->setEchoMode(show ? QLineEdit::Normal : QLineEdit::Password); });
        form->addRow(makeLabel(QStringLiteral("非回环客户端使用 Authorization: Bearer。令牌仅保留在内存，每次重新监听都会更换。停止后失效；不会写入配置、日志或连接地址。"), connection, "mcp_auth_hint", true));
        layout->addWidget(connection);
        auto* permissions = new QGroupBox(QStringLiteral("MCP 独立权限"), content);
        auto* permissionLayout = new QVBoxLayout(permissions);
        write_ = new QCheckBox(QStringLiteral("允许写入节点图、保存文档和取消队列任务"), permissions); write_->setObjectName(QStringLiteral("mcp_allow_write"));
        fs_ = new QCheckBox(QStringLiteral("允许文件系统访问（元数据、日志与资源）"), permissions); fs_->setObjectName(QStringLiteral("mcp_allow_fs"));
        permissionLayout->addWidget(write_); permissionLayout->addWidget(fs_);
        permissionLayout->addWidget(makeLabel(QStringLiteral("权限切换立即生效。文件工具仅访问临时目录、配置的输出目录、导入缓存和当前文档/源文件所在目录；不会读取任意文件内容。"), permissions, "mcp_permissions_hint", true));
        layout->addWidget(permissions);
        auto* supported = new QGroupBox(QStringLiteral("此 Qt 版本实际支持"), content);
        auto* supportedLayout = new QVBoxLayout(supported);
        supported_ = makeLabel({}, supported, "mcp_supported_tools");
        supportedLayout->addWidget(supported_);
        supportedLayout->addWidget(makeLabel(QStringLiteral("提供 initialize、ping、tools/list、tools/call、当前节点图资源，以及绑定真实队列后的任务查询、取消和 tasks://all 资源。日志为本次编辑器会话捕获的最近 30 条编辑器/队列消息。插件仅可修改当前启用目录声明的参数值。尚未提供任务提交、聊天工具或 SSE。保存新文档请先在编辑器中选择路径。"), supported, "mcp_subset_notice", true));
        layout->addWidget(supported);
        layout->addStretch();
        setWidget(content);
        if (service_) {
            const auto config = static_cast<McpService*>(service_.data())->config();
            enabled_->setChecked(config.enabled);
            host_->setText(config.host);
            port_->setText(QString::number(config.port));
            write_->setChecked(config.allowWrite);
            fs_->setChecked(config.allowFs);
            service_->installEventFilter(this);
            connect(service_, &QObject::destroyed, this, [this] { service_ = nullptr; refresh(); });
        }
        connect(host_, &QLineEdit::textChanged, this, [this] { updatePendingChanges(); });
        connect(port_, &QLineEdit::textChanged, this, [this] { updatePendingChanges(); });
        connect(enabled_, &QCheckBox::toggled, this, [this](bool enabled) {
            if (!enabled && service_) static_cast<McpService*>(service_.data())->disable();
            if (enabled) setLocalizedText(status_, QStringLiteral("尚未应用。确认地址和端口后点击“应用连接设置”。"));
            updatePendingChanges();
        });
        const auto permissionChanged = [this] {
            if (service_) static_cast<McpService*>(service_.data())->setPermissions(write_->isChecked(), fs_->isChecked());
        };
        connect(write_, &QCheckBox::toggled, this, permissionChanged);
        connect(fs_, &QCheckBox::toggled, this, permissionChanged);
        connect(apply_, &QPushButton::clicked, this, [this] {
            if (!service_) return;
            auto* service = static_cast<McpService*>(service_.data());
            auto config = service->config();
            config.enabled = enabled_->isChecked();
            config.host = host_->text().trimmed();
            bool valid = false;
            config.port = port_->text().toInt(&valid);
            if (!valid) config.port = 0;
            config.allowWrite = write_->isChecked();
            config.allowFs = fs_->isChecked();
            if (service->apply(std::move(config), true)) {
                const auto applied = service->config();
                host_->setText(applied.host);
                port_->setText(QString::number(applied.port));
            }
            updatePendingChanges();
        });
        refresh();
    }
protected:
    void hideEvent(QHideEvent* event) override {
        showToken_->setChecked(false);
        QScrollArea::hideEvent(event);
    }
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == service_ && event->type() == QEvent::DynamicPropertyChange) refresh();
        return QScrollArea::eventFilter(watched, event);
    }
private:
    void updatePendingChanges() {
        const auto config = service_ ? static_cast<McpService*>(service_.data())->config() : Config{};
        const bool changed = service_ && (enabled_->isChecked() != config.enabled || host_->text() != config.host
                                          || port_->text() != QString::number(config.port));
        revert_->setEnabled(changed);
        setProperty("settingsPendingChanges", changed || (service_ && service_->property("saveFailed").toBool()));
    }
    void refresh() {
        updatePendingChanges();
        if (!service_) {
            setLocalizedText(status_, QStringLiteral("编辑器已关闭，MCP 服务已停止。"));
            connectionState_->hide();
            endpoint_->clear();
            token_->clear();
            token_->setEnabled(false);
            showToken_->setEnabled(false);
            supported_->clear();
            enabled_->setEnabled(false);
            apply_->setEnabled(false);
            write_->setEnabled(false);
            fs_->setEnabled(false);
            return;
        }
        const auto error = service_->property("error").toString();
        const bool running = service_->property("running").toBool();
        const bool auth = service_->property("requiresAuth").toBool();
        const auto state = running ? (auth ? QStringLiteral("正在监听 · 必须通过访问令牌认证") : QStringLiteral("正在监听 · 仅本机"))
                                   : QStringLiteral("已停止 · 当前没有监听端口");
        setLocalizedText(status_, service_->property("saveFailed").toBool()
            ? QStringLiteral("无法保存 MCP 设置，请检查配置目录权限并重新应用。当前会话中的设置仍然生效。")
            : error.isEmpty() ? state : error);
        setLocalizedText(connectionState_, state);
        connectionState_->setVisible(!error.isEmpty() || service_->property("saveFailed").toBool());
        endpoint_->setText(service_->property("endpoint").toString());
        token_->setText(QString::fromLatin1(service_->property("bearerToken").toByteArray()));
        token_->setEnabled(auth);
        showToken_->setEnabled(auth);
        if (!auth) showToken_->setChecked(false);
        QStringList names;
        for (const auto& item : static_cast<McpService*>(service_.data())->availableTools()) names.push_back(text(item["name"].get<std::string>()));
        supported_->setText(names.join(QStringLiteral(" · ")));
    }
    QPointer<QObject> service_;
    QCheckBox* enabled_ = nullptr;
    QLineEdit* host_ = nullptr;
    QLineEdit* port_ = nullptr;
    QCheckBox* write_ = nullptr;
    QCheckBox* fs_ = nullptr;
    QPushButton* apply_ = nullptr;
    QPushButton* revert_ = nullptr;
    QLabel* connectionState_ = nullptr;
    QLabel* status_ = nullptr;
    QLabel* endpoint_ = nullptr;
    QLabel* supported_ = nullptr;
    QLineEdit* token_ = nullptr;
    QCheckBox* showToken_ = nullptr;
};

} // namespace

void initializeMcpSettings(EditorWorkspace* editor) { (void)serviceFor(editor); }
void bindMcpTaskQueue(EditorWorkspace* editor, TaskQueue* queue) { if (auto* service = serviceFor(editor)) service->bindTaskQueue(queue); }
QWidget* createMcpSettingsPanel(EditorWorkspace* editor, QWidget* parent) { return new SettingsPanel(editor, parent); }

} // namespace ffmpegpp::app
