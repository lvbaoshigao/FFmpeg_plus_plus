#include "handlers.h"
#include "json_io.h"
#include "subprocess.h"
#include "probe.h"
#include "plugin_ffmpeg.h"
#include "transcoder.h"
#include <fstream>
#include <filesystem>
#include "subtitle.h"
#include "installer.h"
#include "audit.h"
#include "ffmpeg_features.h"
#include "constants.h"
#include "fppx2.h"
#include "fppx_atomic_file.h"
#include "jpeg_metadata.h"
#include <iomanip>
#include <cctype>
#include <locale>
#include <sstream>
#include <cstdio>
#include <cerrno>

#ifdef _WIN32
#include <windows.h>
#else
#include <sys/stat.h>
#include <fcntl.h>
#include <climits>
#include <unistd.h>
#endif
#include <chrono>
#include <cmath>
#include <cstdint>
#include <atomic>
#include <thread>
#include <limits>
#include <regex>
#include <algorithm>
#include <cstdarg>
#include <map>
#include <deque>
#include <utility>
#include <system_error>
#include <mutex>

namespace ffmpegpp {

namespace {
std::filesystem::path u8path(const std::string& s) {
#ifdef _WIN32
    return std::filesystem::path(Subprocess::utf8ToWide(s));
#else
    return std::filesystem::path(s);
#endif
}

std::filesystem::path uniqueSiblingOutput(const std::filesystem::path& destination) {
    static std::atomic<std::uint64_t> sequence{0};
    for (unsigned attempt = 0; attempt < 32; ++attempt) {
        const auto stamp = std::chrono::steady_clock::now().time_since_epoch().count();
        const auto name = std::string("fppx-tmp-") + std::to_string(stamp) + "-" +
            std::to_string(sequence.fetch_add(1)) + destination.extension().u8string();
        const auto candidate = destination.parent_path() / std::filesystem::u8path(name);
#ifdef _WIN32
        HANDLE handle = CreateFileW(candidate.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                                    FILE_ATTRIBUTE_TEMPORARY, nullptr);
        if (handle == INVALID_HANDLE_VALUE) {
            const DWORD error = GetLastError();
            if (error == ERROR_FILE_EXISTS || error == ERROR_ALREADY_EXISTS) continue;
            return {};
        }
        const bool closed = CloseHandle(handle) != 0;
        if (!closed) { DeleteFileW(candidate.c_str()); return {}; }
#else
        int flags = O_WRONLY | O_CREAT | O_EXCL;
#ifdef O_CLOEXEC
        flags |= O_CLOEXEC;
#endif
        const int descriptor = ::open(candidate.c_str(), flags, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH | S_IWGRP | S_IWOTH);
        if (descriptor < 0) {
            if (errno == EEXIST) continue;
            return {};
        }
        if (::close(descriptor) != 0) { ::unlink(candidate.c_str()); return {}; }
#endif
        return candidate;
    }
    return {};
}

bool replaceOutputAtomically(const std::filesystem::path& temporary,
                             const std::filesystem::path& destination,
                             bool replaceExisting) {
#ifdef _WIN32
    const DWORD flags = MOVEFILE_WRITE_THROUGH |
        (replaceExisting ? MOVEFILE_REPLACE_EXISTING : 0);
    return MoveFileExW(temporary.c_str(), destination.c_str(), flags) != 0;
#else
    if (replaceExisting) return std::rename(temporary.c_str(), destination.c_str()) == 0;
    // A same-directory hard link publishes atomically and fails if the destination exists.
    if (::link(temporary.c_str(), destination.c_str()) != 0) return false;
    (void)::unlink(temporary.c_str());
    return true;
#endif
}

class OutputFileGuard {
public:
    OutputFileGuard(std::filesystem::path path, bool enabled) : path_(std::move(path)), enabled_(enabled) {}
    OutputFileGuard(const OutputFileGuard&) = delete;
    OutputFileGuard& operator=(const OutputFileGuard&) = delete;
    ~OutputFileGuard() {
        if (!enabled_) return;
        std::error_code ec;
        std::filesystem::remove(path_, ec);
    }
private:
    std::filesystem::path path_;
    bool enabled_;
};

class OutputSizeMonitor {
public:
    OutputSizeMonitor(std::filesystem::path path, std::uint64_t limit) : path_(std::move(path)), limit_(limit) {
        if (!limit_) return;
        worker_ = std::thread([this] {
            while (!stop_.load()) {
                std::error_code ec;
                const auto size = std::filesystem::file_size(path_, ec);
                if (!ec && size > limit_) { exceeded_.store(true); return; }
                std::this_thread::sleep_for(std::chrono::milliseconds(20));
            }
        });
    }
    OutputSizeMonitor(const OutputSizeMonitor&) = delete;
    OutputSizeMonitor& operator=(const OutputSizeMonitor&) = delete;
    ~OutputSizeMonitor() { stop(); }
    void stop() noexcept {
        stop_.store(true);
        if (worker_.joinable()) worker_.join();
    }
    bool exceeded() const noexcept { return exceeded_.load(); }
private:
    std::filesystem::path path_;
    const std::uint64_t limit_;
    std::atomic<bool> stop_{false};
    std::atomic<bool> exceeded_{false};
    std::thread worker_;
};

// 提取请求参数对象：缺失或非 object 时回退为空对象
json getParams(const json& req) {
    return (req.contains("params") && req["params"].is_object()) ? req["params"] : json::object();
}

// ffconcat resolves relative filenames against the list directory, which is our
// temporary directory rather than the caller's working directory. Keep local
// inputs absolute and quote the whole path, including any apostrophe in cwd.
std::string concatFileEntry(const std::string& file) {
    const std::string path = file.find("://") == std::string::npos
        ? std::filesystem::absolute(u8path(file)).generic_u8string() : file;
    if (!isPathSafe(path)) throw std::runtime_error("文件绝对路径包含不安全字符");
    std::string entry = "file '";
    for (char c : path) {
        if (c == '\'') entry += "'\\''";
        else entry += c;
    }
    return entry + "'\n";
}

// 源文件是 10-bit 时，检查构建出的命令是否实际输出 10-bit（-pix_fmt 值为 10le/p010）。
// 若被降级为 8-bit，则向 warnings 追加相应提示。transcode 与 subtitle 共用，避免重复实现。
void collect10BitWarnings(std::vector<std::string>& warnings,
                          const std::vector<std::string>& cmd,
                          const std::string& input_pix_fmt,
                          const std::string& gpu,
                          const std::string& video_codec) {
    if (input_pix_fmt.find("10") == std::string::npos) return;
    bool has10bitPixFmt = false;
    // 只检查 -pix_fmt 后面的值，避免文件路径/其他参数误匹配
    bool next_is_pix_fmt = false;
    for (const auto& arg : cmd) {
        if (arg == "-pix_fmt") { next_is_pix_fmt = true; continue; }
        if (next_is_pix_fmt) {
            if (arg.find("10le") != std::string::npos || arg.find("p010") != std::string::npos)
                has10bitPixFmt = true;
            next_is_pix_fmt = false;
        }
    }
    if (!has10bitPixFmt) {
        if (video_codec == "h264") {
            warnings.push_back("H.264 不支持 10-bit，画质已降级为 8-bit。如需保留 10-bit，请选择 H.265 编码");
        } else {
            warnings.push_back("源文件是 10-bit (" + input_pix_fmt + ")，但 " + gpu + " " + video_codec + " 编码器不支持 10-bit 输出，画质将降级为 8-bit");
        }
    }
}

// Reuse exclusive creation, complete-write checks, and scoped ownership from
// configuration exports. No commit: FFmpeg reads the private temporary file,
// then its owner removes it on success, cancellation, or any error.
using TempListFile = fppx_detail::PendingExport;

bool rejectSourceOverwrite(const std::string& taskId, const std::vector<std::string>& command) {
    for (const auto& warning : auditCommand(command)) {
        if (warning.rfind("ERROR:", 0) == 0) {
            JsonWriter::reply(taskId, false, nullptr, warning);
            return true;
        }
    }
    return false;
}

bool rejectListSourceOverwrite(const std::string& taskId,
                               const std::vector<std::string>& inputs,
                               const std::string& output) {
    // A concat command exposes the list as -i, so check the media in that list
    // separately before FFmpeg can truncate an aliased source.
    std::vector<std::string> command{"ffmpeg"};
    for (const auto& input : inputs) {
        command.push_back("-i");
        command.push_back(input);
    }
    command.push_back(output);
    return rejectSourceOverwrite(taskId, command);
}

double estimateOutputDuration(double inputDuration, const json& options) {
    if (!std::isfinite(inputDuration) || inputDuration <= 0 || !options.is_object())
        return inputDuration;
    double start = 0.0;
    double end = inputDuration;
    try {
        if (options.contains("start_time") && options.at("start_time").is_number())
            start = options.at("start_time").get<double>();
        if (options.contains("end_time") && options.at("end_time").is_number())
            end = std::min(end, options.at("end_time").get<double>());
    } catch (...) { return inputDuration; }
    if (!std::isfinite(start) || !std::isfinite(end) || start < 0) return inputDuration;
    double duration = std::max(0.0, end - start);

    const bool audioOnly = options.value("video_codec", std::string("h264")) == "none";
    const char* key = audioOnly ? "af_filters" : "vf_filters";
    if (!options.contains(key) || !options.at(key).is_array()) return duration;
    double timeScale = 1.0;
    try {
        if (audioOnly) {
            static const std::regex tempo(R"(atempo=([0-9]+(?:\.[0-9]+)?))");
            for (const auto& filter : options.at(key)) {
                if (!filter.is_string()) continue;
                const auto text = filter.get<std::string>();
                for (std::sregex_iterator it(text.begin(), text.end(), tempo), last; it != last; ++it) {
                    const double factor = std::stod((*it)[1].str());
                    if (std::isfinite(factor) && factor > 0) timeScale /= factor;
                }
            }
        } else {
            static const std::regex setpts(R"(setpts=([0-9]+(?:\.[0-9]+)?)\*PTS)");
            for (const auto& filter : options.at(key)) {
                if (!filter.is_string()) continue;
                const auto text = filter.get<std::string>();
                for (std::sregex_iterator it(text.begin(), text.end(), setpts), last; it != last; ++it) {
                    const double factor = std::stod((*it)[1].str());
                    if (std::isfinite(factor) && factor > 0) timeScale *= factor;
                }
            }
        }
    } catch (...) { return duration; }
    const double estimated = duration * timeScale;
    return std::isfinite(estimated) && estimated >= 0 ? estimated : duration;
}
}

// ═══════════════════════════════════════════════
// 日志
// ═══════════════════════════════════════════════

static FILE* g_logFile = nullptr;
static std::mutex g_logMutex;  // slog 被 worker / FFI / detached 线程并发调用，需串行化 FILE* 访问

void slog_init() {
    std::lock_guard<std::mutex> lock(g_logMutex);
#ifdef _WIN32
    char logPath[MAX_PATH];
    const char* appdata = getenv("APPDATA");
    if (appdata) {
        snprintf(logPath, MAX_PATH, "%s\\FFmpeg++\\server_debug.log", appdata);
        char dirPath[MAX_PATH];
        snprintf(dirPath, MAX_PATH, "%s\\FFmpeg++", appdata);
        CreateDirectoryA(dirPath, nullptr);
    } else {
        char tempDir[MAX_PATH] = {0};
        // GetTempPathA 失败时 tempDir 未定义；校验返回值并按需回退，避免写出错误日志路径
        if (GetTempPathA(MAX_PATH, tempDir) == 0) {
            snprintf(tempDir, MAX_PATH, "%s", ".");
        }
        snprintf(logPath, MAX_PATH, "%sFFmpeg++_server_debug.log", tempDir);
    }
    g_logFile = fopen(logPath, "w");
#else
    char logPath[PATH_MAX];
    const char* dataHome = getenv("XDG_DATA_HOME");
    const char* home = getenv("HOME");
    if (dataHome && dataHome[0]) {
        snprintf(logPath, sizeof(logPath), "%s/FFmpeg++/server_debug.log", dataHome);
        char dirPath[PATH_MAX];
        snprintf(dirPath, sizeof(dirPath), "%s/FFmpeg++", dataHome);
        std::error_code logDirectoryError;
        std::filesystem::create_directories(dirPath, logDirectoryError);
    } else if (home && home[0]) {
        char dirPath[PATH_MAX];
        snprintf(dirPath, sizeof(dirPath), "%s/.local/share/FFmpeg++", home);
        std::error_code logDirectoryError;
        std::filesystem::create_directories(dirPath, logDirectoryError);
        snprintf(logPath, sizeof(logPath), "%s/server_debug.log", dirPath);
    } else {
        snprintf(logPath, sizeof(logPath), "/tmp/FFmpeg++_server_debug.log");
    }
    g_logFile = fopen(logPath, "w");
#endif
}

void slog(const char* fmt, ...) {
    std::lock_guard<std::mutex> lock(g_logMutex);
    if (!g_logFile) return;
    va_list args;
    va_start(args, fmt);
    vfprintf(g_logFile, fmt, args);
    fprintf(g_logFile, "\n");
    fflush(g_logFile);
    va_end(args);
}

void slog_cleanup() {
    std::lock_guard<std::mutex> lock(g_logMutex);
    if (g_logFile) {
        fclose(g_logFile);
        g_logFile = nullptr;
    }
}

// ═══════════════════════════════════════════════
// ProgressParser
// ═══════════════════════════════════════════════

void ProgressParser::feed(const std::string& line) {
    // FFmpeg progress lines are short. Ignore giant diagnostics before regex
    // matching: std::regex can exhaust the stack on long repeated fields.
    if (line.size() > 4096) return;
    // 兼容 ffmpeg 4.x 的 2 位小数与新版（6 位微秒）进度输出，
    // 小数位数不固定，按实际位数换算（不能用固定 /100）
    // [FIX H-15] 先把每个字段解析到局部变量，全部成功后再一次性提交；
    // 任一字段转换失败（如超长数字抛 out_of_range）都不改变成员状态，
    // 保留上一次有效值，避免半更新（current_time 已改而 speed 未改）导致的进度跳变。
    double new_current_time = current_time;
    double new_speed = speed;
    double new_fps = fps;
    double new_bitrate = bitrate;
    int new_frame = frame;

    auto t = findRegex(line, R"(time=(\d{2}):(\d{2}):(\d{2})\.(\d+))");
    if (!t.empty()) {
        try {
            double hh = std::stoi(t[1]);
            double mm = std::stoi(t[2]);
            double ss = std::stod(t[3]);
            double frac = std::stod(t[4]) / std::pow(10.0, (int)t[4].size());
            new_current_time = hh * 3600 + mm * 60 + ss + frac;
        } catch (...) {
            // 转换失败：保留旧值，不提交当前字段
        }
    }
    auto sp = findRegex(line, R"(speed=\s*([\d.]+)x)");
    if (!sp.empty()) {
        try { new_speed = std::stod(sp[1]); } catch (...) {}
    }
    auto fp = findRegex(line, R"(fps=\s*([\d.]+))");
    if (!fp.empty()) {
        try { new_fps = std::stod(fp[1]); } catch (...) {}
    }
    auto br = findRegex(line, R"(bitrate=\s*([\d.]+)\s*kbits/s)");
    if (!br.empty()) {
        try { new_bitrate = std::stod(br[1]); } catch (...) {}
    }
    auto fr = findRegex(line, R"(frame=\s*(\d+))");
    if (!fr.empty()) {
        try { new_frame = std::stoi(fr[1]); } catch (...) {}
    }

    current_time = new_current_time;
    speed = new_speed;
    fps = new_fps;
    bitrate = new_bitrate;
    frame = new_frame;
}

double ProgressParser::progress() const {
    if (!std::isfinite(total_duration) || total_duration <= 0 ||
        !std::isfinite(current_time)) return 0;
    return std::clamp(current_time / total_duration * 100.0, 0.0, 100.0);
}

double ProgressParser::remainingSeconds() const {
    if (!std::isfinite(speed) || speed <= 0 || !std::isfinite(total_duration) ||
        total_duration <= 0 || !std::isfinite(current_time)) return -1;
    return std::max((total_duration - current_time) / speed, 0.0);
}

json ProgressParser::stats() const {
    double rem = remainingSeconds();
    std::string speed_str;
    if (std::isfinite(speed) && speed >= 0) {
        speed_str = std::to_string(speed);
        auto dot = speed_str.find('.');
        if (dot != std::string::npos && dot + 3 <= speed_str.size())
            speed_str = speed_str.substr(0, dot + 3);
        speed_str += "x";
    } else {
        speed_str = "N/A";
    }
    auto displayInteger = [](double value) {
        if (!std::isfinite(value) || value < 0) return std::string("0");
        // A valid decimal may exceed int range without making stod fail.
        return std::to_string(static_cast<int>(std::min(value,
            static_cast<double>(std::numeric_limits<int>::max()))));
    };
    return {
        {"progress", std::round(progress() * 10.0) / 10.0},
        {"current_time", fmtTime(current_time)},
        {"total_time", fmtTime(total_duration)},
        {"speed", speed_str},
        {"fps", displayInteger(fps)},
        {"bitrate", displayInteger(bitrate) + " kb/s"},
        {"frame", frame},
        {"remaining", rem >= 0 ? fmtTime(rem) : std::string("N/A")},
    };
}

std::string ProgressParser::fmtTime(double seconds) {
    // 异常/超长时长（ffprobe 或进度解析产生）先钳位，避免 (int) 强转越界为 UB
    if (!std::isfinite(seconds) || seconds < 0) seconds = 0;
    if (seconds > 359999.0) seconds = 359999.0;
    int total = (int)seconds;
    int h = total / 3600, m = (total % 3600) / 60, s = total % 60;
    char buf[16];
    snprintf(buf, sizeof(buf), "%02d:%02d:%02d", h, m, s);
    return buf;
}

std::vector<std::string> ProgressParser::findRegex(const std::string& str, const std::string& pattern) {
    // std::regex 构造（正则编译）开销大，而 feed 每行调用 5 次；
    // 按 pattern 缓存编译后的 regex，避免每次重复编译。
    // 加锁保护：多线程并发调用（worker + probe/check_env/features）时避免数据竞争。
    static std::mutex cacheMutex;
    static std::map<std::string, std::regex> cache;
    std::vector<std::string> matches;
    try {
        std::lock_guard<std::mutex> lock(cacheMutex);
        auto it = cache.find(pattern);
        if (it == cache.end()) {
            it = cache.emplace(pattern, std::regex(pattern)).first;
        }
        std::smatch m;
        if (std::regex_search(str, m, it->second)) {
            for (size_t i = 0; i < m.size(); ++i) {
                matches.push_back(m[i].str());
            }
        }
    } catch (...) {}
    return matches;
}

// ═══════════════════════════════════════════════
// 请求处理
// ═══════════════════════════════════════════════

void handleCheckEnv(const json& req, const CancelCheck& isCancelled) {
    try {
        auto env = ensureFFmpeg(isCancelled);
        json guide;
        if (!env["all_ok"].get<bool>()) {
            guide = getInstallGuide();
            env["install_guide"] = guide;
        }
        JsonWriter::reply(req["id"], true, env);
    } catch (const std::exception& e) {
        JsonWriter::reply(req["id"], false, nullptr, e.what());
    }
}

void handleProbe(const json& req, const CancelCheck& isCancelled) {
    json params = getParams(req);
    std::string filepath = params.value("filepath", "");
    if (!isPathSafe(filepath)) {
        JsonWriter::reply(req["id"], false, nullptr, "路径包含不安全字符");
        return;
    }
    try {
        auto result = probeVideo(filepath, isCancelled);
        if (result.success) {
            JsonWriter::reply(req["id"], true, result.info);
        } else {
            JsonWriter::reply(req["id"], false, nullptr, result.error);
        }
    } catch (const std::exception& e) {
        JsonWriter::reply(req["id"], false, nullptr, e.what());
    }
}

void handleQueryFeatures(const json& req, const CancelCheck& isCancelled) {
    try {
        auto features = queryFFmpegFeatures(isCancelled);
        JsonWriter::reply(req["id"], true, features);
    } catch (const std::exception& e) {
        JsonWriter::reply(req["id"], false, nullptr, e.what());
    }
}

static bool runFFmpegProcessWithProbe(const std::string& task_id,
                      const std::vector<std::string>& cmd,
                      const CancelCheck& isCancelled,
                      const std::string& output_path,
                      bool probeInput, const ProbeResult* input_probe,
                      int timeout_sec = 0, std::uint64_t max_output_bytes = 0,
                      bool require_nonempty_output = false, bool cleanup_output_on_failure = false,
                      const OutputValidator& outputValidator = {},
                      double progressDuration = -1.0) {
    bool initiallyCancelled = false;
    try { initiallyCancelled = isCancelled && isCancelled(); } catch (...) { initiallyCancelled = true; }
    if (initiallyCancelled) {
        JsonWriter::reply(task_id, false, nullptr, "任务已取消");
        return false;
    }
    if (rejectSourceOverwrite(task_id, cmd)) return false;
    std::string cmd_str;
    for (auto& a : cmd) { if (!cmd_str.empty()) cmd_str += " "; cmd_str += a; }
    slog("runFFmpeg: cmd=%s", cmd_str.c_str());

    // Determine memory-heavy filters from the actual argv, not action names or
    // request metadata. Built-in graph nodes and plugins share this admission.
    const auto bufferUsage = pluginFFmpegBufferUsage(cmd);
    const bool needsBufferBudget = bufferUsage.video_reverse || bufferUsage.audio_reverse ||
                                   bufferUsage.audio_visualization;
    if (needsBufferBudget && bufferUsage.unbounded_transform_chain) {
        JsonWriter::reply(task_id, false, nullptr,
            "cannot bound whole-media buffering after upstream transforms or complex filter fan-out");
        return false;
    }
    if (needsBufferBudget) {
        timeout_sec = timeout_sec > 0
            ? std::min(timeout_sec, kPluginFFmpegMaxWallTimeSeconds)
            : kPluginFFmpegMaxWallTimeSeconds;
        max_output_bytes = max_output_bytes > 0
            ? std::min(max_output_bytes, kPluginFFmpegMaxOutputBytes)
            : kPluginFFmpegMaxOutputBytes;
        require_nonempty_output = true;
        cleanup_output_on_failure = true;
    }
    if (max_output_bytes > 0 || require_nonempty_output) cleanup_output_on_failure = true;

    double total_duration = input_probe && input_probe->success
        ? input_probe->info.value("duration", 0.0) : 0.0;
    // Skip probe when using concat demuxer — input is a list file, not media
    bool is_concat = false;
    for (size_t i = 0; i < cmd.size(); ++i) {
        if (cmd[i] == "-f" && i + 1 < cmd.size() && cmd[i + 1] == "concat") { is_concat = true; break; }
    }
    if (probeInput && !input_probe && !is_concat) {
        for (size_t i = 0; i < cmd.size(); ++i) {
            if (cmd[i] == "-i" && i + 1 < cmd.size()) {
                try {
                    auto probe = probeVideo(cmd[i + 1], isCancelled);
                    if (probe.success) {
                        total_duration = probe.info.value("duration", 0.0);
                        slog("runFFmpeg: duration=%.1fs", total_duration);
                    }
                } catch (const std::exception& e) {
                    slog("runFFmpeg: probe error: %s", e.what());
                }
                break;
            }
        }
    }

    if (std::isfinite(progressDuration) && progressDuration >= 0)
        total_duration = progressDuration;

    PluginFFmpegBufferReservation bufferReservation;
    if (needsBufferBudget) {
        std::string inputPath;
        size_t inputCount = 0;
        for (size_t i = 0; i + 1 < cmd.size(); ++i) {
            if (cmd[i] == "-i") { inputPath = cmd[i + 1]; ++inputCount; }
        }
        if (inputCount != 1 || inputPath.empty()) {
            JsonWriter::reply(task_id, false, nullptr, "cannot safely inspect input for whole-media buffering filter");
            return false;
        }
        try {
            if (!bufferReservation.acquire(inputPath, bufferUsage, isCancelled)) {
                JsonWriter::reply(task_id, false, nullptr, "任务已取消");
                return false;
            }
        } catch (const std::exception& e) {
            JsonWriter::reply(task_id, false, nullptr, e.what());
            return false;
        }
    }

    ProgressParser parser;
    parser.total_duration = total_duration;

    JsonWriter::progress(task_id, parser.stats());
    slog("runFFmpeg: starting ffmpeg process...");

    if (isCancelled && isCancelled()) {
        JsonWriter::reply(task_id, false, nullptr, "任务已取消");
        return false;
    }
    auto processCommand = cmd;
    std::filesystem::path processOutputPath;
    // Always stage file outputs so a failed or cancelled job never truncates an
    // existing destination. Publication below honors the caller's overwrite flag.
    const bool transactionalOutput = !output_path.empty();
    const bool replaceExisting =
        std::find(cmd.begin(), cmd.end(), "-y") != cmd.end() &&
        std::find(cmd.begin(), cmd.end(), "-n") == cmd.end();
    if (transactionalOutput) {
        if (processCommand.empty() || processCommand.back() != output_path) {
            JsonWriter::reply(task_id, false, nullptr, "cannot isolate FFmpeg output file");
            return false;
        }
        processOutputPath = uniqueSiblingOutput(u8path(output_path));
        if (processOutputPath.empty()) {
            JsonWriter::reply(task_id, false, nullptr, "cannot allocate temporary FFmpeg output file");
            return false;
        }
        processCommand.back() = processOutputPath.u8string();
        processCommand.erase(std::remove(processCommand.begin(), processCommand.end(), "-n"),
                             processCommand.end());
        if (std::find(processCommand.begin(), processCommand.end(), "-y") == processCommand.end())
            processCommand.insert(processCommand.end() - 1, "-y");
    }
    OutputFileGuard outputGuard(processOutputPath, transactionalOutput);
    const auto monitorLimit = output_path.empty() ? 0 : max_output_bytes;
    OutputSizeMonitor outputSizeMonitor(processOutputPath, monitorLimit);

    auto start = std::chrono::steady_clock::now();
    // 只保留最近 200 行 stderr（原实现无界累积，长转码会存几十万行只为取最后 100 行）
    std::deque<std::string> stderr_lines;
    size_t stderr_bytes = 0;
    constexpr size_t kDiagnosticBytes = 1024 * 1024;
    int progress_count = 0;
    bool has_real_progress = false;
    double last_sent_progress = -1.0;
    auto last_sent_time = start;

    auto childCancelled = [&] {
        try { return (isCancelled && isCancelled()) || outputSizeMonitor.exceeded(); }
        catch (...) { return true; }
    };
    auto result = Subprocess::runWithProgress(processCommand,
        [&](const std::string& line) {
            // Bound bytes as well as line count: 200 huge lines can otherwise
            // retain gigabytes. Keep the tail, where FFmpeg reports errors.
            stderr_lines.push_back(line.substr(line.size() > kDiagnosticBytes ?
                line.size() - kDiagnosticBytes : 0));
            stderr_bytes += stderr_lines.back().size();
            while (stderr_lines.size() > 200 || stderr_bytes > kDiagnosticBytes) {
                stderr_bytes -= stderr_lines.front().size();
                stderr_lines.pop_front();
            }
            // If no usable preflight duration exists, obtain it from the same
            // controlled child. This also covers failed or duration-less probes.
            if (parser.total_duration <= 0) {
                const auto position = line.find("Duration:");
                if (position != std::string::npos) {
                    try {
                        static const std::regex durationPattern(
                            R"(^Duration:\s*([0-9]{1,4}):([0-5][0-9]):([0-5][0-9](?:\.[0-9]{1,6})?))");
                        const auto candidate = line.substr(position, 128);
                        std::smatch durationMatch;
                        if (std::regex_search(candidate, durationMatch, durationPattern)) {
                            const double duration = std::stod(durationMatch[1].str()) * 3600 +
                                std::stod(durationMatch[2].str()) * 60 + std::stod(durationMatch[3].str());
                            if (std::isfinite(duration) && duration > 0) parser.total_duration = duration;
                        }
                    } catch (...) {} // Malformed diagnostics never fail a task.
                }
            }
            parser.feed(line);
            progress_count++;
            if (line.find("time=") != std::string::npos) has_real_progress = true;

            auto now = std::chrono::steady_clock::now();
            auto since_last_ms = std::chrono::duration_cast<std::chrono::milliseconds>(now - last_sent_time).count();
            double cur = parser.progress();
            bool should_send = has_real_progress &&
                (since_last_ms >= 1000 || (cur - last_sent_progress) >= 1.0);

            if (should_send) {
                JsonWriter::progress(task_id, parser.stats());
                last_sent_progress = cur;
                last_sent_time = now;
            }
        },
        childCancelled, timeout_sec);
    outputSizeMonitor.stop();

    JsonWriter::progress(task_id, parser.stats());
    slog("runFFmpeg: done, code=%d, stderr=%zu, progress_count=%d", result.exit_code, stderr_lines.size(), progress_count);

    auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - start).count() / 1000.0;

    bool wasCancelled = false;
    try { wasCancelled = isCancelled && isCancelled(); } catch (...) { wasCancelled = true; }
    if (wasCancelled) {
        JsonWriter::reply(task_id, false, nullptr, "任务已取消");
        return false;
    }

    const bool outputExceeded = outputSizeMonitor.exceeded();
    const bool requireOutput = require_nonempty_output || transactionalOutput;
    std::string outputValidationError;
    std::uint64_t out_size = 0;
    if (result.exit_code == 0 && requireOutput) {
        if (output_path.empty()) {
            outputValidationError = "FFmpeg output path is missing";
        } else {
            std::error_code ec;
            const auto status = std::filesystem::symlink_status(processOutputPath, ec);
            if (ec || !std::filesystem::is_regular_file(status)) {
                outputValidationError = "FFmpeg did not create a regular output file";
            } else {
                out_size = std::filesystem::file_size(processOutputPath, ec);
                if (ec) outputValidationError = "cannot inspect FFmpeg output file";
                else if (out_size == 0) outputValidationError = "FFmpeg created an empty output file";
                else if (max_output_bytes && out_size > max_output_bytes)
                    outputValidationError = "FFmpeg output exceeded its byte budget";
            }
        }
    } else if (!output_path.empty()) {
        std::error_code ec;
        out_size = std::filesystem::file_size(processOutputPath, ec);
        if (ec) out_size = 0;
    }
    if (result.exit_code == 0 && outputValidationError.empty() && !outputExceeded && outputValidator) {
        try {
            outputValidationError = outputValidator(processOutputPath.u8string());
        } catch (const std::exception& error) {
            outputValidationError = error.what();
        } catch (...) {
            outputValidationError = "FFmpeg output validation failed";
        }
    }
    // Validators may rewrite staged output (JPEG metadata stripping does an
    // atomic replacement). Report and publish only the final validated bytes.
    if (result.exit_code == 0 && outputValidationError.empty() && transactionalOutput) {
        std::error_code ec;
        const auto status = std::filesystem::symlink_status(processOutputPath, ec);
        if (ec || !std::filesystem::is_regular_file(status)) {
            outputValidationError = "FFmpeg did not create a regular output file";
        } else {
            out_size = std::filesystem::file_size(processOutputPath, ec);
            if (ec) outputValidationError = "cannot inspect FFmpeg output file";
            else if (out_size == 0) outputValidationError = "FFmpeg created an empty output file";
            else if (max_output_bytes && out_size > max_output_bytes)
                outputValidationError = "FFmpeg output exceeded its byte budget";
        }
    }
    if (result.exit_code == 0 && outputValidationError.empty() && !outputExceeded) {
        try { wasCancelled = isCancelled && isCancelled(); } catch (...) { wasCancelled = true; }
        if (wasCancelled) {
            JsonWriter::reply(task_id, false, nullptr, "任务已取消");
            return false;
        }
        if (transactionalOutput &&
            !replaceOutputAtomically(processOutputPath, u8path(output_path), replaceExisting)) {
            JsonWriter::reply(task_id, false, nullptr, replaceExisting
                ? "cannot atomically replace FFmpeg output file"
                : "output file already exists or cannot be published without replacement");
            return false;
        }
        JsonWriter::progress(task_id, {{"progress", 100.0}, {"speed", "0.00x"}, {"remaining", "00:00:00"}});
        JsonWriter::reply(task_id, true, {
            {"output_path", output_path},
            {"output_size", out_size},
            {"duration", elapsed},
            {"command", cmd},
        });
        return true;
    }

    std::string error_msg;
    if (outputExceeded) error_msg = "FFmpeg output exceeded its byte budget";
    else if (timeout_sec > 0 && elapsed >= timeout_sec) error_msg = "FFmpeg exceeded its wall-time budget";
    else if (!outputValidationError.empty()) error_msg = outputValidationError;
    else {
        size_t start_idx = stderr_lines.size() > 5 ? stderr_lines.size() - 5 : 0;
        for (size_t i = start_idx; i < stderr_lines.size(); ++i) {
            if (!error_msg.empty()) error_msg += "; ";
            error_msg += stderr_lines[i];
        }
        if (error_msg.empty()) error_msg = "退出码 " + std::to_string(result.exit_code);
    }

    json log_lines = json::array();
    size_t log_start = stderr_lines.size() > 100 ? stderr_lines.size() - 100 : 0;
    for (size_t i = log_start; i < stderr_lines.size(); ++i) log_lines.push_back(stderr_lines[i]);
    JsonWriter::reply(task_id, false, {{"log_lines", log_lines}, {"command", cmd}}, error_msg);
    return false;
}

bool runFFmpegProcess(const std::string& task_id,
                      const std::vector<std::string>& cmd,
                      const CancelCheck& isCancelled,
                      const std::string& output_path,
                      bool probeInput, int timeout_sec, std::uint64_t max_output_bytes,
                      bool require_nonempty_output, bool cleanup_output_on_failure) {
    return runFFmpegProcessWithProbe(task_id, cmd, isCancelled, output_path, probeInput, nullptr,
        timeout_sec, max_output_bytes, require_nonempty_output, cleanup_output_on_failure);
}

bool runFFmpegProcessValidated(const std::string& task_id,
                      const std::vector<std::string>& cmd,
                      const CancelCheck& isCancelled,
                      const std::string& output_path,
                      bool probeInput, int timeout_sec, std::uint64_t max_output_bytes,
                      bool require_nonempty_output, bool cleanup_output_on_failure,
                      const OutputValidator& outputValidator) {
    return runFFmpegProcessWithProbe(task_id, cmd, isCancelled, output_path, probeInput, nullptr,
        timeout_sec, max_output_bytes, require_nonempty_output, cleanup_output_on_failure,
        outputValidator);
}

void handleTranscode(const json& req, const CancelCheck& isCancelled) {
    json params = getParams(req);
    std::string input = params.value("input", "");
    std::string output = params.value("output", "");
    json options = params.value("options", json::object());

    ProbeResult input_probe;
    std::string input_pix_fmt;
    try {
        input_probe = probeVideo(input, isCancelled);
        if (input_probe.success) input_pix_fmt = input_probe.info.value("pix_fmt", "");
    } catch (...) {}

    if (isCancelled && isCancelled()) {
        JsonWriter::reply(req["id"], false, nullptr, "任务已取消");
        return;
    }
    std::vector<std::string> cmd;
    try {
        // 传入已探测的 input_pix_fmt，避免 buildTranscodeCommand 内部重复启动 ffprobe
        cmd = buildTranscodeCommand(input, output, options, input_pix_fmt, isCancelled, &input_probe);
    } catch (const std::exception& e) {
        JsonWriter::reply(req["id"], false, nullptr, std::string("命令构建失败: ") + e.what());
        return;
    }

    std::vector<std::string> warnings;
    {
        std::string gpu = options.value("gpu", "CPU");
        std::string video_codec = options.value("video_codec", "h264");
        collect10BitWarnings(warnings, cmd, input_pix_fmt, gpu, video_codec);
    }

    auto cmd_warnings = auditCommand(cmd);
    warnings.insert(warnings.end(), cmd_warnings.begin(), cmd_warnings.end());

    if (!warnings.empty()) {
        JsonWriter::audit(req["id"], warnings);
    }

    const double progressDuration = input_probe.success
        ? estimateOutputDuration(input_probe.info.value("duration", 0.0), options) : -1.0;
    runFFmpegProcessWithProbe(req["id"], cmd, isCancelled, output, true, &input_probe,
        0, 0, false, false, {}, progressDuration);
}

void handleSubtitle(const json& req, const CancelCheck& isCancelled) {
    json params = getParams(req);
    std::string input = params.value("input", "");
    std::string output = params.value("output", "");
    json sub_opts = params.value("subtitle_options", json::object());
    json vid_opts = params.contains("video_options") ? params["video_options"] : nullptr;

    ProbeResult input_probe;
    std::string input_pix_fmt;
    try {
        input_probe = probeVideo(input, isCancelled);
        if (input_probe.success) input_pix_fmt = input_probe.info.value("pix_fmt", "");
    } catch (...) {}

    if (isCancelled && isCancelled()) {
        JsonWriter::reply(req["id"], false, nullptr, "任务已取消");
        return;
    }
    std::vector<std::string> cmd;
    try {
        // 传入已探测的 input_pix_fmt，避免 buildSubtitleCommand 内部重复启动 ffprobe
        cmd = buildSubtitleCommand(input, output, sub_opts, vid_opts, input_pix_fmt, isCancelled, &input_probe);
    } catch (const std::exception& e) {
        JsonWriter::reply(req["id"], false, nullptr, std::string("命令构建失败: ") + e.what());
        return;
    }

    std::vector<std::string> warnings;
    {
        std::string gpu = vid_opts.is_object() ? vid_opts.value("gpu", "CPU") : "CPU";
        std::string video_codec = vid_opts.is_object() ? vid_opts.value("video_codec", "h264") : "h264";
        collect10BitWarnings(warnings, cmd, input_pix_fmt, gpu, video_codec);
    }

    auto cmd_warnings = auditCommand(cmd);
    warnings.insert(warnings.end(), cmd_warnings.begin(), cmd_warnings.end());

    if (!warnings.empty()) {
        JsonWriter::audit(req["id"], warnings);
    }

    const json progressOptions = vid_opts.is_object() ? vid_opts : json::object();
    const double progressDuration = input_probe.success
        ? estimateOutputDuration(input_probe.info.value("duration", 0.0), progressOptions) : -1.0;
    runFFmpegProcessWithProbe(req["id"], cmd, isCancelled, output, true, &input_probe,
        0, 0, false, false, {}, progressDuration);
}

void handleExtractFrame(const json& req, const CancelCheck& isCancelled) {
    json params = getParams(req);
    std::string input = params.value("input", "");
    std::string output = params.value("output", "");
    if (params.contains("time") && !params["time"].is_number()) {
        JsonWriter::reply(req["id"], false, nullptr, "time 必须是数字");
        return;
    }
    double time = params.value("time", 0.0);
    if (!std::isfinite(time) || time < 0 ||
        time >= static_cast<double>(std::numeric_limits<int64_t>::max()) / 1000000.0) {
        JsonWriter::reply(req["id"], false, nullptr, "time 超出可表示的时间范围");
        return;
    }

    if (!isPathSafe(input) || !isPathSafe(output)) {
        JsonWriter::reply(req["id"], false, nullptr, "路径包含不安全字符");
        return;
    }

    std::vector<std::string> cmd = {
        getFFmpegPath(), "-ss", std::to_string(time),
        "-i", input, "-vframes", "1", "-q:v", "2", "-y", output
    };

    slog("extractFrame: time=%.3f input=%s output=%s", time, input.c_str(), output.c_str());

    // FFmpeg can exit successfully after seeking beyond EOF without producing
    // an image. Require a new nonempty file and commit it only on success, so
    // absent/partial output cannot be mistaken for a previously existing image.
    runFFmpegProcess(req["id"], cmd, isCancelled, output, false, 30, 0, true, true);
}

// ═══════════════════════════════════════════
// handleConcat — 合并音频/视频
// ═══════════════════════════════════════════

void handleConcat(const json& req, const CancelCheck& isCancelled) {
    if (!req.contains("params") || !req["params"].is_object()) {
        JsonWriter::reply(req["id"], false, nullptr, "缺少或无效 params 参数");
        return;
    }
    json params = req["params"];
    if (!params.contains("files") || !params["files"].is_array()) {
        JsonWriter::reply(req["id"], false, nullptr, "缺少 params.files 参数");
        return;
    }
    
    // 类型安全：确保所有元素都是字符串
    std::vector<std::string> files;
    try {
        for (const auto& item : params["files"]) {
            if (!item.is_string()) {
                JsonWriter::reply(req["id"], false, nullptr, "params.files 中包含非字符串元素");
                return;
            }
            files.push_back(item.get<std::string>());
        }
    } catch (const std::exception& e) {
        JsonWriter::reply(req["id"], false, nullptr, std::string("解析 files 参数失败: ") + e.what());
        return;
    }
    
    if (params.contains("output") && !params["output"].is_string()) {
        JsonWriter::reply(req["id"], false, nullptr, "params.output 必须是字符串");
        return;
    }
    std::string output = params.value("output", "");
    std::string mode = params.value("mode", "copy");

    if (files.empty()) {
        JsonWriter::reply(req["id"], false, nullptr, "文件列表为空");
        return;
    }
    // 列表文件按行解析：换行/回车会注入额外行（任意文件包含），单引号无转义机制，
    // 均须拒绝；输出路径同样走 isPathSafe。
    if (!isPathSafe(output)) {
        JsonWriter::reply(req["id"], false, nullptr, "输出路径包含不安全字符");
        return;
    }
    for (auto& f : files) {
        if (!isPathSafe(f)) {
            JsonWriter::reply(req["id"], false, nullptr, "文件路径包含不安全字符");
            return;
        }
        if (f.find('\'') != std::string::npos) {
            JsonWriter::reply(req["id"], false, nullptr, "文件路径包含单引号，无法用于 concat 列表");
            return;
        }
        // 额外检查换行符（isPathSafe 已检查，但这里再次确认防止数据注入）
        if (f.find('\n') != std::string::npos || f.find('\r') != std::string::npos) {
            JsonWriter::reply(req["id"], false, nullptr, "文件路径包含换行符，无法用于 concat 列表");
            return;
        }
    }

    if (rejectListSourceOverwrite(req["id"], files, output)) return;
    const auto tmpDir = std::filesystem::u8path(ffmpegpp::getTempDir());
    TempListFile listCleanup(tmpDir / "concat.txt");
    std::string list;
    for (const auto& file : files) list += concatFileEntry(file);
    std::string writeError;
    if (!listCleanup.write(std::vector<uint8_t>(list.begin(), list.end()), writeError)) {
        JsonWriter::reply(req["id"], false, nullptr, "无法写入媒体列表临时文件: " + writeError);
        return;
    }
    const std::string listPath = listCleanup.path();

    std::vector<std::string> cmd = {getFFmpegPath(), "-f", "concat", "-safe", "0", "-i", listPath};

    if (mode == "copy") {
        cmd.push_back("-c");
        cmd.push_back("copy");
    } else if (params.contains("options") && params["options"].is_object()) {
        auto enc = buildEncodingParams(params["options"]);
        cmd.insert(cmd.end(), enc.begin(), enc.end());
    } else {
        cmd.push_back("-c");
        cmd.push_back("copy");
    }

    cmd.push_back("-y");
    cmd.push_back(output);

    slog("handleConcat: %zu files -> %s (mode=%s)", files.size(), output.c_str(), mode.c_str());
    runFFmpegProcess(req["id"], cmd, isCancelled, output);
}

// ═══════════════════════════════════════════
// handleImageSequence — 图片序列→视频
// ═══════════════════════════════════════════

void handleImageSequence(const json& req, const CancelCheck& isCancelled) {
    if (!req.contains("params") || !req["params"].is_object()) {
        JsonWriter::reply(req["id"], false, nullptr, "缺少或无效 params 参数");
        return;
    }
    json params = req["params"];
    if (!params.contains("files") || !params["files"].is_array()) {
        JsonWriter::reply(req["id"], false, nullptr, "缺少 params.files 参数");
        return;
    }
    
    // 类型安全：确保所有元素都是字符串
    std::vector<std::string> files;
    try {
        for (const auto& item : params["files"]) {
            if (!item.is_string()) {
                JsonWriter::reply(req["id"], false, nullptr, "params.files 中包含非字符串元素");
                return;
            }
            files.push_back(item.get<std::string>());
        }
    } catch (const std::exception& e) {
        JsonWriter::reply(req["id"], false, nullptr, std::string("解析 files 参数失败: ") + e.what());
        return;
    }
    
    if (params.contains("output") && !params["output"].is_string()) {
        JsonWriter::reply(req["id"], false, nullptr, "params.output 必须是字符串");
        return;
    }
    std::string output = params.value("output", "");
    
    // framerate 类型检查
    if (params.contains("framerate") && !params["framerate"].is_number()) {
        JsonWriter::reply(req["id"], false, nullptr, "framerate 必须是数字");
        return;
    }
    double framerate = params.value("framerate", 30.0);

    if (files.empty()) {
        JsonWriter::reply(req["id"], false, nullptr, "文件列表为空");
        return;
    }
    // ffconcat durations have microsecond precision in signed 64-bit units.
    // Validate the reciprocal too: a positive finite rate may overflow it, or
    // round the frame duration down to zero in the generated list.
    const double frameDuration = 1.0 / framerate;
    if (!std::isfinite(framerate) || framerate <= 0 ||
        !std::isfinite(frameDuration) || frameDuration < 0.000001 ||
        frameDuration >= static_cast<double>(std::numeric_limits<int64_t>::max()) / 1000000.0) {
        JsonWriter::reply(req["id"], false, nullptr, "framerate 超出可表示的帧时长范围");
        return;
    }
    if (!isPathSafe(output)) {
        JsonWriter::reply(req["id"], false, nullptr, "输出路径包含不安全字符");
        return;
    }
    for (auto& f : files) {
        if (!isPathSafe(f)) {
            JsonWriter::reply(req["id"], false, nullptr, "文件路径包含不安全字符");
            return;
        }
        if (f.find('\'') != std::string::npos) {
            JsonWriter::reply(req["id"], false, nullptr, "文件路径包含单引号，无法用于 concat 列表");
            return;
        }
        // 额外检查换行符
        if (f.find('\n') != std::string::npos || f.find('\r') != std::string::npos) {
            JsonWriter::reply(req["id"], false, nullptr, "文件路径包含换行符");
            return;
        }
    }

    if (rejectListSourceOverwrite(req["id"], files, output)) return;
    const auto tmpDir = std::filesystem::u8path(ffmpegpp::getTempDir());
    TempListFile listCleanup(tmpDir / "image-sequence.txt");
    std::ostringstream duration;
    duration.imbue(std::locale::classic());
    duration << std::fixed << std::setprecision(6) << frameDuration;
    std::ostringstream rate;
    rate.imbue(std::locale::classic());
    rate << std::setprecision(std::numeric_limits<double>::max_digits10) << framerate;
    // Each image demuxer otherwise defaults to a 1/25 time base, quantizing the
    // requested durations. Its packet duration also covers the final image, so
    // repeating that image would add an unwanted extra output frame.
    const std::string timing = "option framerate " + rate.str() + "\nduration " + duration.str() + "\n";
    std::string list;
    for (const auto& file : files) list += concatFileEntry(file) + timing;
    std::string writeError;
    if (!listCleanup.write(std::vector<uint8_t>(list.begin(), list.end()), writeError)) {
        JsonWriter::reply(req["id"], false, nullptr, "无法写入图片列表临时文件: " + writeError);
        return;
    }
    const std::string listPath = listCleanup.path();

    std::vector<std::string> cmd = {getFFmpegPath(), "-f", "concat", "-safe", "0", "-i", listPath};
    // -fps_mode vfr 取代已弃用的 -vsync vfr（新版 ffmpeg 会警告/移除该选项，L-4）
    cmd.push_back("-fps_mode");
    cmd.push_back("vfr");
    cmd.push_back("-vf");
    cmd.push_back("scale=trunc(iw/2)*2:trunc(ih/2)*2");
    cmd.push_back("-pix_fmt");
    cmd.push_back("yuv420p");

    if (params.contains("options") && params["options"].is_object()) {
        auto enc = buildEncodingParams(params["options"]);
        // buildEncodingParams 可能再次推入 -pix_fmt（后者覆盖前者，L-4）：
        // 先剔除重复项，仅保留前面固定的 yuv420p。
        std::vector<std::string> filtered;
        for (size_t i = 0; i < enc.size(); ++i) {
            if (enc[i] == "-pix_fmt" && i + 1 < enc.size()) { ++i; continue; }
            filtered.push_back(enc[i]);
        }
        cmd.insert(cmd.end(), filtered.begin(), filtered.end());
    } else {
        cmd.push_back("-c:v");
        cmd.push_back("libx264");
        cmd.push_back("-crf");
        cmd.push_back("18");
    }

    cmd.push_back("-y");
    cmd.push_back(output);

    slog("handleImageSequence: %zu images -> %s @%.1f fps", files.size(), output.c_str(), framerate);
    runFFmpegProcess(req["id"], cmd, isCancelled, output);
}

// ═══════════════════════════════════════════
// handleRemoveMetadata — 删除元数据（图片 / 音频 / 视频通用）
// ═══════════════════════════════════════════
//
// 用 stream copy（-c copy）完成，不重新编码：
//   · 图片：去掉 EXIF / XMP / ICC 等容器级元数据，像素保持不变；
//   · 音频：去掉 ID3 / Vorbis comment / MP4 tags 等；
//   · 视频：去掉容器级 tags、章节（可选保留），流数据原样复制。
// 与音频元信息编辑不同，这里面向"清理痕迹"而不是编辑单个标签。
void handleRemoveMetadata(const json& req, const CancelCheck& isCancelled) {
    json params = getParams(req);
    std::string input = params.value("input", "");
    std::string output = params.value("output", "");
    bool keep_chapters = params.value("keep_chapters", false);
    bool remove_cover = params.value("remove_cover", false);

    if (input.empty() || output.empty()) {
        JsonWriter::reply(req["id"], false, nullptr, "缺少输入或输出路径");
        return;
    }
    if (!isPathSafe(input) || !isPathSafe(output)) {
        JsonWriter::reply(req["id"], false, nullptr, "路径包含不安全字符");
        return;
    }

    std::vector<std::string> cmd = {
        getFFmpegPath(), "-y", "-i", input,
        // 映射全部流后统一清空全局/流级元数据
        "-map", "0",
        "-map_metadata", "-1",
        "-map_metadata:s", "-1",
    };
    if (!keep_chapters) {
        cmd.push_back("-map_chapters");
        cmd.push_back("-1");
    }
    // 音频封面在容器里是一条 attached_pic 视频流，不属于 tags；
    // 需要连封面一起清理时用 -vn 丢掉视频流（由 GUI 仅在音频类型下开启）。
    if (remove_cover) {
        cmd.push_back("-vn");
    }
    cmd.push_back("-c");
    cmd.push_back("copy");
    cmd.push_back(output);

    slog("removeMetadata: input=%s output=%s keep_chapters=%d remove_cover=%d",
         input.c_str(), output.c_str(), keep_chapters ? 1 : 0, remove_cover ? 1 : 0);
    std::string extension = u8path(output).extension().u8string();
    std::transform(extension.begin(), extension.end(), extension.begin(), [](unsigned char c) {
        return static_cast<char>(std::tolower(c));
    });
    OutputValidator validator;
    if (extension == ".jpg" || extension == ".jpeg") {
        validator = [](const std::string& stagedOutput) {
            std::string error;
            if (!stripJpegMetadata(u8path(stagedOutput), error))
                return std::string("无法完整移除 JPEG 元数据: ") + error;
            return std::string();
        };
    }
    runFFmpegProcessValidated(req["id"], cmd, isCancelled, output, true, 0, 0,
                              true, true, validator);
}

// ── FPPX 配置文件（无论成败都把 errors/warnings 结构化带回，GUI 据此弹窗）──

void handleFppxImport(const json& req) {
    json params = getParams(req);
    std::string path = params.value("path", "");
    bool force = params.value("force", false);
    // 口令：仅在本次调用栈内存在，不落盘、不进审计/日志、不回显
    std::string password = params.value("password", "");
    if (path.empty()) {
        JsonWriter::reply(req.value("id", ""), false, nullptr, "缺少文件路径 path");
        return;
    }
    Fppx2Result res = fppxAutoImport(path, force, password);
    std::string first = res.errors.empty() ? "" : res.errors.front();
    JsonWriter::reply(req.value("id", ""), res.success, res.toJson(),
                      first.empty() ? std::string("") : first);
}

void handleFppx2Import(const json& req) {
    json params = getParams(req);
    std::string path = params.value("path", "");
    bool force = params.value("force", false);
    std::string password = params.value("password", "");
    if (path.empty()) {
        JsonWriter::reply(req.value("id", ""), false, nullptr, "缺少文件路径 path");
        return;
    }
    Fppx2Result res = fppx2Import(path, force, password);
    std::string first = res.errors.empty() ? "" : res.errors.front();
    JsonWriter::reply(req.value("id", ""), res.success, res.toJson(),
                      first.empty() ? std::string("") : first);
}

void handleFppx2Export(const json& req) {
    json params = getParams(req);
    Fppx2Result res = fppx2Export(params);
    std::string first = res.errors.empty() ? "" : res.errors.front();
    JsonWriter::reply(req.value("id", ""), res.success, res.toJson(),
                      first.empty() ? std::string("") : first);
}

void handleFppxLegacyImport(const json& req) {
    json params = getParams(req);
    std::string path = params.value("path", "");
    if (path.empty()) {
        JsonWriter::reply(req.value("id", ""), false, nullptr, "缺少文件路径 path");
        return;
    }
    Fppx2Result res = fppxLegacyImport(path);
    std::string first = res.errors.empty() ? "" : res.errors.front();
    JsonWriter::reply(req.value("id", ""), res.success, res.toJson(),
                      first.empty() ? std::string("") : first);
}

void handleFppxLegacyExport(const json& req) {
    json params = getParams(req);
    Fppx2Result res = fppxLegacyExport(params);
    std::string first = res.errors.empty() ? "" : res.errors.front();
    JsonWriter::reply(req.value("id", ""), res.success, res.toJson(),
                      first.empty() ? std::string("") : first);
}

} // namespace ffmpegpp
