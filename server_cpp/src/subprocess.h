#pragma once
#include <string>
#include <vector>
#include <functional>
#include <atomic>
#ifdef _WIN32
#include <windows.h>
#endif

namespace ffmpegpp {

struct ProcessResult {
    int exit_code = -1;
    std::string stdout_output;
    std::string stderr_output;
    bool output_truncated = false;  // 累积输出超过 max_output_bytes 时置 true
    size_t output_bytes = 0;       // stdout + stderr bytes, including streaming records
};

// Optional limits for streaming analysis. Callbacks consume bounded chunks; no
// raw log needs to be retained. Both streams share max_total_bytes.
struct ProcessStreamLimits {
    size_t max_total_bytes = 16 * 1024 * 1024;
    size_t max_line_bytes = 8192;
    size_t max_stdout_bytes = 16384;
    std::function<void(const char*, size_t)> on_stdout;
};

// 子进程 stdout/stderr 累积上限。超过此值认为子进程失控（典型情况：
// ffprobe 对 1GB+ 视频走 -show_streams 输出 10MB+ JSON），立刻 kill 并
// 让 probe.cpp 把 result.output_truncated 翻译成友好错误。
// 16MB 足够任何合理场景（正常 probe 仅 2-5KB），同时防止
// Android 1GB 进程堆被吃光触发 OOM。
constexpr size_t kMaxOutputBytes = 16 * 1024 * 1024;

class Subprocess {
public:
    // 同步执行命令，返回结果
    static ProcessResult run(const std::vector<std::string>& cmd,
                             int timeout_sec = 0);
    static ProcessResult run(const std::vector<std::string>& cmd,
                             int timeout_sec,
                             const std::function<bool()>& isCancelled);

    // 异步执行，通过回调实时输出 stderr 每一行
    // isCancelled 返回 true 时立即终止进程
    static ProcessResult runWithProgress(
        const std::vector<std::string>& cmd,
        std::function<void(const std::string& line)> on_stderr_line,
        std::function<bool()> isCancelled,
        int timeout_sec = 0,
        const ProcessStreamLimits* stream_limits = nullptr);

    /// Per-task cooperative pause state. The worker records the task id it is
    /// executing; pause/resume actions only flip entries in this set.
    ///
    /// Pausing is real: the OS process of the running ffmpeg is stopped
    /// (POSIX SIGSTOP / Windows NtSuspendProcess), so it stops consuming CPU and
    /// stops producing output. Resuming continues the very same process — no
    /// restart, no progress loss, no re-encode.
    static void setCurrentTaskId(const std::string& id);
    static void setTaskPaused(const std::string& id, bool paused);

    /// Drop every pause flag (global cancel / shutdown). Kept as a separate call
    /// because callers cannot enumerate the internal set.
    static void clearAllPaused();
    static bool isCurrentTaskPaused();

#ifdef _WIN32
    static std::wstring utf8ToWide(const std::string& s);
    static std::string wideToUtf8(const std::wstring& ws);

private:
    static std::string vectorToCommandLine(const std::vector<std::string>& cmd);
#endif
};

} // namespace ffmpegpp
