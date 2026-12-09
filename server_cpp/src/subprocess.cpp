#if defined(_WIN32) && !defined(_WIN32_WINNT)
#define _WIN32_WINNT 0x0600 // STARTUPINFOEX handle inheritance list (Windows Vista+)
#endif
#include "subprocess.h"
#include <sstream>
#include <chrono>
#include <cstring>
#include <algorithm>
#include <thread>
#include <mutex>
#include <set>
#include <atomic>

#ifdef _WIN32
#include <windows.h>
#include <tlhelp32.h>
#else
#include <unistd.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif
#include <sys/types.h>
#include <sys/wait.h>
#include <signal.h>
#include <fcntl.h>
#include <poll.h>
#include <cerrno>
#endif

namespace ffmpegpp {

namespace {
thread_local std::string tls_task_id;
std::mutex g_pause_mutex;
std::set<std::string> g_paused_tasks;
} // namespace

void Subprocess::setCurrentTaskId(const std::string& id) {
    tls_task_id = id;
}

void Subprocess::setTaskPaused(const std::string& id, bool paused) {
    if (id.empty()) return;
    std::lock_guard<std::mutex> lock(g_pause_mutex);
    if (paused) g_paused_tasks.insert(id);
    else g_paused_tasks.erase(id);
}

void Subprocess::clearAllPaused() {
    std::lock_guard<std::mutex> lock(g_pause_mutex);
    g_paused_tasks.clear();
}

static bool currentTaskPaused() {
    if (tls_task_id.empty()) return false;
    std::lock_guard<std::mutex> lock(g_pause_mutex);
    return g_paused_tasks.count(tls_task_id) > 0;
}

ProcessResult Subprocess::run(const std::vector<std::string>& cmd, int timeout_sec) {
    return run(cmd, timeout_sec, {});
}

// A throwing cancellation callback must still release the child and its pipes.
static bool cancellationRequested(const std::function<bool()>& check) {
    try { return check && check(); } catch (...) { return true; }
}

#ifdef _WIN32

// ═══════════════════════════════════════════════
// Windows 实现
// ═══════════════════════════════════════════════

static void closePipeHandle(HANDLE& handle) {
    if (handle != nullptr && handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
    handle = nullptr;
}

// Closing the retained job handle is a final host-exit safety net. Explicitly
// terminate and wait for active members on ordinary completion as well, so a
// child that spawned helpers cannot outlive the direct process.
static void terminateAndCloseJob(HANDLE& job) noexcept {
    if (!job || job == INVALID_HANDLE_VALUE) return;
    TerminateJobObject(job, 1);
    const ULONGLONG deadline = GetTickCount64() + 3000;
    do {
        JOBOBJECT_BASIC_ACCOUNTING_INFORMATION info = {};
        if (QueryInformationJobObject(job, JobObjectBasicAccountingInformation,
                                      &info, sizeof(info), nullptr) && info.ActiveProcesses == 0) break;
        Sleep(1);
    } while (GetTickCount64() < deadline);
    closePipeHandle(job); // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
}

// These references keep every handle covered if an output allocation throws.
// Caller callbacks are never invoked from cleanup.
class WindowsChildResources {
public:
    WindowsChildResources(PROCESS_INFORMATION& process, HANDLE& stdoutRead, HANDLE& stdoutWrite,
                          HANDLE& stderrRead, HANDLE& stderrWrite, HANDLE& input, HANDLE& job) noexcept
        : process_(process), stdoutRead_(stdoutRead), stdoutWrite_(stdoutWrite),
          stderrRead_(stderrRead), stderrWrite_(stderrWrite), input_(input), job_(job) {}
    WindowsChildResources(const WindowsChildResources&) = delete;
    WindowsChildResources& operator=(const WindowsChildResources&) = delete;
    ~WindowsChildResources() noexcept {
        if (process_.hProcess && WaitForSingleObject(process_.hProcess, 0) == WAIT_TIMEOUT) {
            if (job_) TerminateJobObject(job_, 1);
            TerminateProcess(process_.hProcess, 1);
            WaitForSingleObject(process_.hProcess, 3000);
        }
        terminateAndCloseJob(job_);
        closePipeHandle(process_.hProcess);
        closePipeHandle(process_.hThread);
        closePipeHandle(stdoutRead_);
        closePipeHandle(stdoutWrite_);
        closePipeHandle(stderrRead_);
        closePipeHandle(stderrWrite_);
        closePipeHandle(input_);
    }
private:
    PROCESS_INFORMATION& process_;
    HANDLE &stdoutRead_, &stdoutWrite_, &stderrRead_, &stderrWrite_, &input_, &job_;
};

// bInheritHandles alone also inherits unrelated workers' pipe writers (and
// arbitrary inheritable host handles). Restrict inheritance to this child's
// three standard handles, even when other threads launch processes concurrently.
static bool createChildProcess(wchar_t* command, HANDLE output, HANDLE error,
                               HANDLE input, HANDLE job, PROCESS_INFORMATION& process) noexcept {
    SIZE_T bytes = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &bytes);
    if (!bytes) return false;
    auto* attributes = static_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(HeapAlloc(GetProcessHeap(), 0, bytes));
    if (!attributes) return false;
    if (!InitializeProcThreadAttributeList(attributes, 1, 0, &bytes)) {
        HeapFree(GetProcessHeap(), 0, attributes);
        return false;
    }
    HANDLE inherited[] = {output, error, input};
    const bool updated = UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
        inherited, sizeof(inherited), nullptr, nullptr) != FALSE;
    BOOL created = FALSE;
    if (updated) {
        STARTUPINFOEXW si = {};
        si.StartupInfo.cb = sizeof(si);
        si.StartupInfo.hStdOutput = output;
        si.StartupInfo.hStdError = error;
        si.StartupInfo.hStdInput = input;
        si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
        si.lpAttributeList = attributes;
        // Keep the initial thread suspended until the process is assigned to its
        // kill-on-close job; otherwise it could spawn an unowned descendant first.
        created = CreateProcessW(nullptr, command, nullptr, nullptr, TRUE,
            CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED, nullptr, nullptr,
            &si.StartupInfo, &process);
    }
    DeleteProcThreadAttributeList(attributes);
    HeapFree(GetProcessHeap(), 0, attributes);
    if (!created) return false;
    if (!job || !AssignProcessToJobObject(job, process.hProcess)) return false;
    if (ResumeThread(process.hThread) == static_cast<DWORD>(-1)) return false;
    return true;
}

struct ReaderCompletion {
    std::atomic<unsigned>& completed;
    ~ReaderCompletion() noexcept { completed.fetch_add(1); }
};

// Returns false if bytes had to be discarded. Subtraction avoids size overflow.
// Applies per stdout capture / stderr capture or pending progress line (16 MiB).
static bool appendOutputBounded(std::string& output, const char* data, size_t count) {
    const size_t room = kMaxOutputBytes - output.size();
    output.append(data, std::min(count, room));
    return count <= room;
}

// UTF-8 → UTF-16 宽字符串转换
std::wstring Subprocess::utf8ToWide(const std::string& s) {
    if (s.empty()) return L"";
    int len = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), (int)s.size(), nullptr, 0);
    if (len <= 0) return L"";
    std::wstring ws(len, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.c_str(), (int)s.size(), &ws[0], len);
    return ws;
}

// UTF-16 → UTF-8 转换
std::string Subprocess::wideToUtf8(const std::wstring& ws) {
    if (ws.empty()) return "";
    int len = WideCharToMultiByte(CP_UTF8, 0, ws.c_str(), (int)ws.size(), nullptr, 0, nullptr, nullptr);
    if (len <= 0) return "";
    std::string s(len, '\0');
    WideCharToMultiByte(CP_UTF8, 0, ws.c_str(), (int)ws.size(), &s[0], len, nullptr, nullptr);
    return s;
}

// 判断参数是否需要加引号（含空格、逗号、中文等特殊字符）
static bool needsQuoting(const std::string& s) {
    for (char c : s) {
        if (c == ' ' || c == '\t' || c == '"' || c == ',' || c == ';' || c == '='
            || c == '[' || c == ']' || c == '(' || c == ')' || c == '&' || c == '^' || c == '%')
            return true;
        // 非 ASCII 字符（中文等）也需要加引号
        if ((unsigned char)c > 127) return true;
    }
    return false;
}

// Windows 命令行参数转义（遵循 MSVC CRT 的 argv 解析规则）
// 规则：反斜杠仅在紧接双引号时才需要转义（连续 N 个 \ 后跟 " → 2N 个 \ + \"）
static std::string escapeArgument(const std::string& arg) {
    if (arg.empty()) return "\"\"";
    if (!needsQuoting(arg)) return arg;

    std::string result = "\"";
    for (size_t i = 0; i < arg.size(); ++i) {
        if (arg[i] == '\\') {
            size_t numBackslashes = 0;
            while (i < arg.size() && arg[i] == '\\') {
                ++numBackslashes;
                ++i;
            }
            if (i == arg.size()) {
                // 参数末尾的反斜杠：在闭合引号前必须加倍
                result.append(numBackslashes * 2, '\\');
            } else if (arg[i] == '"') {
                // 反斜杠后跟引号：反斜杠加倍 + 转义引号
                result.append(numBackslashes * 2, '\\');
                result += "\\\"";
            } else {
                // 反斜杠后跟普通字符：保持原样
                result.append(numBackslashes, '\\');
                result += arg[i];
            }
        } else if (arg[i] == '"') {
            result += "\\\"";
        } else {
            result += arg[i];
        }
    }
    result += '"';
    return result;
}

std::string Subprocess::vectorToCommandLine(const std::vector<std::string>& cmd) {
    std::ostringstream oss;
    for (size_t i = 0; i < cmd.size(); ++i) {
        if (i > 0) oss << " ";
        oss << escapeArgument(cmd[i]);
    }
    return oss.str();
}

// ── 进程级挂起 / 恢复（Windows）────────────────────────────────────────────
// ffmpeg 本身不派生进程，挂起它就等于真正停住编码：CPU 归零、不再产出，
// 恢复后从同一时刻继续。优先用 ntdll 的 NtSuspendProcess / NtResumeProcess
// （一次挂起整个进程，含运行期间新建的线程）；这两个函数自 Windows XP 起
// 就存在，只是未在 SDK 头文件里声明，故动态解析。解析失败时退回 Toolhelp32
// 逐线程 SuspendThread / ResumeThread。
namespace {
using NtProcessControlFn = LONG(NTAPI*)(HANDLE);

NtProcessControlFn resolveNtProcessControl(const char* name) {
    HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
    if (!ntdll) return nullptr;
    return reinterpret_cast<NtProcessControlFn>(GetProcAddress(ntdll, name));
}

// 失败返回 false：调用方据此保持「未挂起」状态，绝不向用户谎报暂停成功。
bool setProcessSuspended(HANDLE process, bool suspend) {
    static NtProcessControlFn suspendFn = resolveNtProcessControl("NtSuspendProcess");
    static NtProcessControlFn resumeFn = resolveNtProcessControl("NtResumeProcess");
    NtProcessControlFn fn = suspend ? suspendFn : resumeFn;
    if (fn && fn(process) == 0) return true;

    // 兜底：逐线程挂起 / 恢复。
    const DWORD pid = GetProcessId(process);
    if (pid == 0) return false;
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snapshot == INVALID_HANDLE_VALUE) return false;
    bool any = false;
    THREADENTRY32 entry = {};
    entry.dwSize = sizeof(entry);
    if (Thread32First(snapshot, &entry)) {
        do {
            if (entry.th32OwnerProcessID != pid) continue;
            HANDLE thread = OpenThread(THREAD_SUSPEND_RESUME, FALSE, entry.th32ThreadID);
            if (!thread) continue;
            const DWORD r = suspend ? SuspendThread(thread) : ResumeThread(thread);
            if (r != (DWORD)-1) any = true;
            CloseHandle(thread);
        } while (Thread32Next(snapshot, &entry));
    }
    CloseHandle(snapshot);
    return any;
}
} // namespace

ProcessResult Subprocess::run(const std::vector<std::string>& cmd, int timeout_sec,
                              const std::function<bool()>& isCancelled) {
    ProcessResult result;
    if (cmd.empty() || cancellationRequested(isCancelled)) { result.exit_code = -1; return result; }

    std::string cmdline = vectorToCommandLine(cmd);
    std::wstring wcmdline = utf8ToWide(cmdline);
    // Finish command-buffer allocations before opening inheritable handles.
    std::vector<wchar_t> cmdBuf(wcmdline.begin(), wcmdline.end());
    cmdBuf.push_back(L'\0');

    SECURITY_ATTRIBUTES sa = {sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
    HANDLE hStdoutRead = nullptr, hStdoutWrite = nullptr;
    HANDLE hStderrRead = nullptr, hStderrWrite = nullptr;
    HANDLE hNul = nullptr;
    HANDLE hJob = CreateJobObjectW(nullptr, nullptr);
    if (!hJob) { result.exit_code = -1; return result; }
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION jobLimits = {};
    jobLimits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(hJob, JobObjectExtendedLimitInformation,
                                 &jobLimits, sizeof(jobLimits))) {
        closePipeHandle(hJob); result.exit_code = -1; return result;
    }
    PROCESS_INFORMATION pi = {};
    WindowsChildResources resources(pi, hStdoutRead, hStdoutWrite, hStderrRead, hStderrWrite, hNul, hJob);
    if (!CreatePipe(&hStdoutRead, &hStdoutWrite, &sa, 0) ||
        !CreatePipe(&hStderrRead, &hStderrWrite, &sa, 0)) {
        closePipeHandle(hStdoutRead);
        closePipeHandle(hStdoutWrite);
        closePipeHandle(hStderrRead);
        closePipeHandle(hStderrWrite);
        result.exit_code = -1;
        return result;
    }
    if (!SetHandleInformation(hStdoutRead, HANDLE_FLAG_INHERIT, 0) ||
        !SetHandleInformation(hStderrRead, HANDLE_FLAG_INHERIT, 0)) return result;

    hNul = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                       &sa, OPEN_EXISTING, 0, nullptr);
    if (hNul == INVALID_HANDLE_VALUE) return result;
    const bool ok = createChildProcess(cmdBuf.data(), hStdoutWrite, hStderrWrite, hNul, hJob, pi);
    closePipeHandle(hNul);
    closePipeHandle(hStdoutWrite);
    closePipeHandle(hStderrWrite);

    if (!ok) {
        closePipeHandle(hStdoutRead);
        closePipeHandle(hStderrRead);
        result.exit_code = -1;
        return result;
    }

    std::string stdout_data, stderr_data;
    char buf[4096];
    DWORD n = 0;

    auto start = std::chrono::steady_clock::now();
    bool truncated = false;
    while (true) {
        if (cancellationRequested(isCancelled)) {
            TerminateProcess(pi.hProcess, 1);
            result.exit_code = -1;
            break;
        }
        DWORD avail = 0;
        PeekNamedPipe(hStdoutRead, nullptr, 0, nullptr, &avail, nullptr);
        if (avail > 0) {
            if (!ReadFile(hStdoutRead, buf, std::min((DWORD)sizeof(buf)-1, avail), &n, nullptr)) {
                // 管道读取失败（句柄异常/进程已终止且管道损坏）：终止读取，
                // 避免用未定义的 n 继续累积输出
                break;
            }
            if (!appendOutputBounded(stdout_data, buf, n)) {
                truncated = true;
                TerminateProcess(pi.hProcess, 1);
                break;
            }
        }
        avail = 0;
        PeekNamedPipe(hStderrRead, nullptr, 0, nullptr, &avail, nullptr);
        if (avail > 0) {
            if (!ReadFile(hStderrRead, buf, std::min((DWORD)sizeof(buf)-1, avail), &n, nullptr)) {
                break;
            }
            if (!appendOutputBounded(stderr_data, buf, n)) {
                truncated = true;
                TerminateProcess(pi.hProcess, 1);
                break;
            }
        }

        const DWORD processState = WaitForSingleObject(pi.hProcess, 0);
        if (processState == WAIT_OBJECT_0) {
            DWORD exit_code = 0;
            if (GetExitCodeProcess(pi.hProcess, &exit_code)) result.exit_code = (int)exit_code;
            break;
        }
        if (processState != WAIT_TIMEOUT) break; // Invalid handle / wait failure.

        if (timeout_sec > 0) {
            auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(
                std::chrono::steady_clock::now() - start).count();
            if (elapsed >= timeout_sec) {
                TerminateProcess(pi.hProcess, 1);
                result.exit_code = -1;
                break;
            }
        }
        Sleep(10);
    }

    // The direct process may exit while a helper remains in the assigned job.
    // Terminate and reap every remaining member before bounded pipe draining.
    terminateAndCloseJob(hJob);

    // 兜底排空：与主循环保持同一上限，避免子进程在被 kill 前疯狂输出导致无界累积（L-6）
    // [FIX H-9] 先 PeekNamedPipe 探测可读数据量，避免写端被孙进程持有导致 ReadFile
    // 永久阻塞；与 POSIX 一样，退出后的排空最多等待 250ms。
    if (!truncated) {
        auto drainDeadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(250);
        while (!truncated && std::chrono::steady_clock::now() < drainDeadline) {
            DWORD avail = 0;
            if (!PeekNamedPipe(hStdoutRead, nullptr, 0, nullptr, &avail, nullptr) || avail == 0) break;
            DWORD want = (DWORD)std::min<size_t>(sizeof(buf) - 1, (size_t)avail);
            DWORD n = 0;
            if (!ReadFile(hStdoutRead, buf, want, &n, nullptr) || n == 0) break;
            if (!appendOutputBounded(stdout_data, buf, n)) {
                truncated = true;
                break;
            }
        }
        while (!truncated && std::chrono::steady_clock::now() < drainDeadline) {
            DWORD avail = 0;
            if (!PeekNamedPipe(hStderrRead, nullptr, 0, nullptr, &avail, nullptr) || avail == 0) break;
            DWORD want = (DWORD)std::min<size_t>(sizeof(buf) - 1, (size_t)avail);
            DWORD n = 0;
            if (!ReadFile(hStderrRead, buf, want, &n, nullptr) || n == 0) break;
            if (!appendOutputBounded(stderr_data, buf, n)) {
                truncated = true;
                break;
            }
        }
    }

    if (truncated) {
        // Also covers overflow discovered only while draining after exit code 0.
        result.exit_code = -1;
        TerminateProcess(pi.hProcess, 1);
        if (WaitForSingleObject(pi.hProcess, 3000) != WAIT_OBJECT_0) {
            TerminateProcess(pi.hProcess, 1);
            WaitForSingleObject(pi.hProcess, 3000);
        }
    }
    // Failure paths must not leave a live process behind after closing handles.
    if (result.exit_code == -1 && WaitForSingleObject(pi.hProcess, 0) != WAIT_OBJECT_0) {
        TerminateProcess(pi.hProcess, 1);
        WaitForSingleObject(pi.hProcess, 3000);
    }
    result.stdout_output.swap(stdout_data);
    result.stderr_output.swap(stderr_data);
    result.output_truncated = truncated;

    closePipeHandle(pi.hProcess);
    closePipeHandle(pi.hThread);
    closePipeHandle(hStdoutRead);
    closePipeHandle(hStderrRead);

    return result;
}

ProcessResult Subprocess::runWithProgress(
    const std::vector<std::string>& cmd,
    std::function<void(const std::string&)> on_stderr_line,
    std::function<bool()> isCancelled,
    int timeout_sec) {

    ProcessResult result;
    if (cmd.empty() || cancellationRequested(isCancelled)) { result.exit_code = -1; return result; }

    std::string cmdline = vectorToCommandLine(cmd);
    std::wstring wcmdline = utf8ToWide(cmdline);

    // Construct throwing C++ state before owning any OS resources.
    std::vector<wchar_t> cmdBuf(wcmdline.begin(), wcmdline.end());
    cmdBuf.push_back(L'\0');
    std::mutex stderr_mutex;
    std::string stderr_line_buf, stdout_data;
    std::atomic<bool> readStop{false};
    std::atomic<bool> readerFailed{false};
    std::atomic<bool> outputTruncated{false};
    std::atomic<unsigned> readersDone{0};
    std::thread stderr_thread, stdout_thread;
    bool suspended = false;

    SECURITY_ATTRIBUTES sa = {sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
    HANDLE hStdoutRead = nullptr, hStdoutWrite = nullptr;
    HANDLE hStderrRead = nullptr, hStderrWrite = nullptr;
    HANDLE hNul = nullptr;
    HANDLE hJob = CreateJobObjectW(nullptr, nullptr);
    if (!hJob) { result.exit_code = -1; return result; }
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION jobLimits = {};
    jobLimits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(hJob, JobObjectExtendedLimitInformation,
                                 &jobLimits, sizeof(jobLimits))) {
        closePipeHandle(hJob); result.exit_code = -1; return result;
    }
    PROCESS_INFORMATION pi = {};
    WindowsChildResources resources(pi, hStdoutRead, hStdoutWrite, hStderrRead, hStderrWrite, hNul, hJob);
    if (!CreatePipe(&hStdoutRead, &hStdoutWrite, &sa, 0) ||
        !CreatePipe(&hStderrRead, &hStderrWrite, &sa, 0)) {
        closePipeHandle(hStdoutRead);
        closePipeHandle(hStdoutWrite);
        closePipeHandle(hStderrRead);
        closePipeHandle(hStderrWrite);
        result.exit_code = -1;
        return result;
    }
    if (!SetHandleInformation(hStdoutRead, HANDLE_FLAG_INHERIT, 0) ||
        !SetHandleInformation(hStderrRead, HANDLE_FLAG_INHERIT, 0)) return result;

    hNul = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                       &sa, OPEN_EXISTING, 0, nullptr);
    if (hNul == INVALID_HANDLE_VALUE) return result;
    const bool ok = createChildProcess(cmdBuf.data(), hStdoutWrite, hStderrWrite, hNul, hJob, pi);
    closePipeHandle(hStdoutWrite);
    closePipeHandle(hStderrWrite);
    closePipeHandle(hNul);

    if (!ok) {
        closePipeHandle(hStdoutRead);
        closePipeHandle(hStderrRead);
        result.exit_code = -1;
        return result;
    }

    // Buffered stderr reader splits on \r and \n. Both readers poll empty
    // pipes and read only available bytes; readStop is checked between reads.
    // Keep thread objects outside the try so all failure paths can join them.
    try {
        stderr_thread = std::thread([hStderrRead, &on_stderr_line, &stderr_mutex, &stderr_line_buf, &readStop, &readerFailed, &outputTruncated, &readersDone]() {
            ReaderCompletion completion{readersDone};
            try {
                char buf[4096];
                while (!readStop.load()) {
                    DWORD avail = 0;
                    // [FIX H-10] 先探再读：管道损坏/关闭时 PeekNamedPipe 失败立即退出；
                    // 无数据时用短轮询 + readStop 检查，避免 ReadFile 永久阻塞。
                    if (!PeekNamedPipe(hStderrRead, nullptr, 0, nullptr, &avail, nullptr)) break;
                    if (avail == 0) { Sleep(10); continue; }
                    DWORD n = 0;
                    DWORD want = (DWORD)std::min<size_t>(sizeof(buf), (size_t)avail);
                    if (!ReadFile(hStderrRead, buf, want, &n, nullptr) || n == 0) break;
                    size_t seg_start = 0;
                    for (DWORD i = 0; i < n; ++i) {
                        if (buf[i] == '\r' || buf[i] == '\n') {
                            // 行内片段一次加锁并入缓冲，避免逐字节加锁
                            if (i > seg_start) {
                                std::lock_guard<std::mutex> lock(stderr_mutex);
                                if (!appendOutputBounded(stderr_line_buf, buf + seg_start, i - seg_start)) {
                                    outputTruncated.store(true);
                                    readStop.store(true);
                                    return;
                                }
                            }
                            seg_start = i + 1;
                            std::string line;
                            {
                                std::lock_guard<std::mutex> lock(stderr_mutex);
                                line.swap(stderr_line_buf);  // 移动而非拷贝
                            }
                            if (!line.empty() && line.back() == '\r') line.pop_back();
                            if (!line.empty() && on_stderr_line) {
                                try {
                                    on_stderr_line(line);
                                } catch (...) {
                                    // 回调异常不应导致线程崩溃
                                }
                            }
                        }
                    }
                    if (n > seg_start) {
                        std::lock_guard<std::mutex> lock(stderr_mutex);
                        if (!appendOutputBounded(stderr_line_buf, buf + seg_start, n - seg_start)) {
                            outputTruncated.store(true);
                            readStop.store(true);
                            return;
                        }
                    }
                }
            } catch (...) {
                readerFailed.store(true);
                readStop.store(true);
            }
        });

        // stdout 读取线程
        stdout_thread = std::thread([hStdoutRead, &stdout_data, &readStop, &readerFailed, &outputTruncated, &readersDone]() {
            ReaderCompletion completion{readersDone};
            try {
                char buf[4096];
                while (!readStop.load()) {
                    DWORD avail = 0;
                    // [FIX H-10] 先探再读，同 stderr 线程；写端关闭后 PeekNamedPipe 返回 avail==0，
                    // 经短轮询检查 readStop 后退出，避免阻塞在 ReadFile。
                    if (!PeekNamedPipe(hStdoutRead, nullptr, 0, nullptr, &avail, nullptr)) break;
                    if (avail == 0) { Sleep(10); continue; }
                    DWORD n = 0;
                    DWORD want = (DWORD)std::min<size_t>(sizeof(buf), (size_t)avail);
                    if (!ReadFile(hStdoutRead, buf, want, &n, nullptr) || n == 0) break;
                    if (!appendOutputBounded(stdout_data, buf, n)) {
                        outputTruncated.store(true);
                        readStop.store(true);
                        return;
                    }
                }
            } catch (...) {
                readerFailed.store(true);
                readStop.store(true);
            }
        });

        // 主线程：等待进程退出、取消，或在暂停/恢复之间切换挂起状态
        auto start = std::chrono::steady_clock::now();
        while (true) {
            if (readerFailed.load() || outputTruncated.load()) {
                result.exit_code = -1;
                break;
            }
            if (isCancelled && isCancelled()) {
                // 终止前先恢复：避免留下被挂起、无法被系统回收的线程状态。
                if (suspended) { setProcessSuspended(pi.hProcess, false); suspended = false; }
                TerminateProcess(pi.hProcess, 1);
                result.exit_code = -1;
                break;
            }

            // STILL_ACTIVE (259) is also a valid real exit code. Only a
            // signaled process handle establishes that the process exited.
            const DWORD processState = WaitForSingleObject(pi.hProcess, 0);
            if (processState == WAIT_OBJECT_0) {
                DWORD exit_code = 0;
                if (GetExitCodeProcess(pi.hProcess, &exit_code)) result.exit_code = (int)exit_code;
                break;
            }
            if (processState != WAIT_TIMEOUT) { result.exit_code = -1; break; }

            // 真实暂停：挂起整个 ffmpeg 进程（CPU 归零、不再产出），恢复时解挂。
            const bool wantPaused = currentTaskPaused();
            if (wantPaused != suspended) {
                if (setProcessSuspended(pi.hProcess, wantPaused)) {
                    suspended = wantPaused;
                } else {
                    // 挂起/恢复失败：终止并如实报错，而不是让任务卡在「已暂停」。
                    TerminateProcess(pi.hProcess, 1);
                    result.exit_code = -1;
                    break;
                }
            }

            if (timeout_sec > 0) {
                auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(
                    std::chrono::steady_clock::now() - start).count();
                if (elapsed >= timeout_sec) {
                    if (suspended) { setProcessSuspended(pi.hProcess, false); suspended = false; }
                    TerminateProcess(pi.hProcess, 1);
                    result.exit_code = -1;
                    break;
                }
            }

            Sleep(suspended ? 50 : 100);
        }

    } catch (...) {
        // Includes second-thread construction and caller cancellation exceptions.
        // Neither joinable reader may be destroyed while unwinding this scope.
        result.exit_code = -1;
    }

    // Stop the child before joining readers; readers only read bytes reported by
    // PeekNamedPipe and can exit even if a descendant retains a pipe writer.
    if (result.exit_code == -1) {
        if (suspended) setProcessSuspended(pi.hProcess, false);
        TerminateProcess(pi.hProcess, 1);
        readStop.store(true);
    }
    // Bounded process wait. Each pipe has exactly one reader and ReadFile
    // requests no more than PeekNamedPipe reported, so an inherited writer
    // cannot keep a reader blocked waiting for additional bytes. Stop alone
    // would not interrupt an arbitrary blocking ReadFile or caller callback.
    // Keep read handles open until both readers have joined.
    if (WaitForSingleObject(pi.hProcess, 3000) != WAIT_OBJECT_0) {
        TerminateProcess(pi.hProcess, 1);
        WaitForSingleObject(pi.hProcess, 3000);
        result.exit_code = -1;
    }
    // End the whole job, including any descendant that outlived the direct child.
    terminateAndCloseJob(hJob);
    // Let both readers consume buffered tail bytes after a normal exit. A
    // descendant retaining a writer must still not keep joins alive forever.
    if (result.exit_code != -1) {
        const auto drainDeadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(250);
        while (readersDone.load() < 2 && !readerFailed.load() && !outputTruncated.load() &&
               std::chrono::steady_clock::now() < drainDeadline) Sleep(1);
    }
    readStop.store(true);
    if (stderr_thread.joinable()) stderr_thread.join();
    if (stdout_thread.joinable()) stdout_thread.join();
    closePipeHandle(hStderrRead);
    closePipeHandle(hStdoutRead);

    closePipeHandle(pi.hProcess);
    closePipeHandle(pi.hThread);
    result.output_truncated = outputTruncated.load();
    if (readerFailed.load() || result.output_truncated) result.exit_code = -1;

    // All handles and readers are released before invoking caller code again.
    result.stdout_output.swap(stdout_data);
    // Do not deliver an overflow-truncated line as a complete progress record.
    if (!result.output_truncated && !stderr_line_buf.empty() && on_stderr_line) {
        try {
            on_stderr_line(stderr_line_buf);
        } catch (...) {
            // Match the per-line callback policy in the stderr reader.
        }
    }
    return result;
}

#else

// ═══════════════════════════════════════════════
// Linux / POSIX 实现
// ═══════════════════════════════════════════════

static void closeFd(int fd) {
    if (fd >= 0) close(fd);
}

// 创建一对「exec 后自动关闭」的管道。
//
// 关键修复（移动端「导入多个文件只有第一个能解析完成」）：此前用裸 pipe()
// 创建的读写两端都没有 FD_CLOEXEC，而本应用的 DLL 运行在 Flutter 应用进程内，
// 同一进程还会通过 dart:io 并发派生其它子进程（如列表卡片缩略图 ffmpeg）。
// 这些无关子进程会 fork 继承探测管道的写端，导致：
//   1) 探测子进程退出后父进程的排空 read() 因写端仍被外部持有而永远等不到
//      EOF —— 而 Subprocess::run 的 240s 超时只覆盖主等待循环，不覆盖这里，
//      于是后续所有 probe 请求全部挂死；
//   2) 表现为第一个文件正常出信息，其余一直卡在「解析中」。
// O_CLOEXEC 使这些 fd 在 exec 时自动关闭：自己的 stdout 经 dup2 复制到
// 1/2 不受影响（dup2 出的新 fd 无该标志），而无关兄弟进程再也无法继承。
static int createCloexecPipe(int fds[2]) {
    bool created = false;
#ifdef __linux__
    created = pipe2(fds, O_CLOEXEC) == 0;
#endif
    if (!created) {
        if (pipe(fds) != 0) return -1;
        if (fcntl(fds[0], F_SETFD, FD_CLOEXEC) < 0 ||
            fcntl(fds[1], F_SETFD, FD_CLOEXEC) < 0) {
            closeFd(fds[0]); closeFd(fds[1]);
            return -1;
        }
    }
    // A GUI/service host may have closed 0/1/2. Keep pipe descriptors away
    // from dup2 targets, or closing a source/read end can close child stdio.
    for (int i = 0; i < 2; ++i) {
        if (fds[i] > STDERR_FILENO) continue;
#ifdef F_DUPFD_CLOEXEC
        const int moved = fcntl(fds[i], F_DUPFD_CLOEXEC, STDERR_FILENO + 1);
#else
        const int moved = fcntl(fds[i], F_DUPFD, STDERR_FILENO + 1);
#endif
        if (moved < 0) {
            closeFd(fds[0]); closeFd(fds[1]);
            return -1;
        }
        closeFd(fds[i]);
        fds[i] = moved;
#ifndef F_DUPFD_CLOEXEC
        if (fcntl(moved, F_SETFD, FD_CLOEXEC) < 0) {
            closeFd(fds[0]); closeFd(fds[1]);
            return -1;
        }
#endif
    }
    return 0;
}

// Covers throwing output allocations as well as early parent-side failures.
// The child creates a private process group before exec; retain its PGID separately
// so descendants are killed even after the direct child has been reaped.
class PosixChildResources {
public:
    PosixChildResources(pid_t pid, pid_t pgid, int stdoutFd, int stderrFd, int statusFd) noexcept
        : pid_(pid), pgid_(pgid), stdoutFd_(stdoutFd), stderrFd_(stderrFd), statusFd_(statusFd) {}
    PosixChildResources(const PosixChildResources&) = delete;
    PosixChildResources& operator=(const PosixChildResources&) = delete;
    ~PosixChildResources() noexcept {
        if (pid_ > 0) {
            terminateGroup();
            while (waitpid(pid_, nullptr, 0) < 0 && errno == EINTR) {}
        }
        closePipes();
    }
    void terminateGroup() noexcept {
        if (pgid_ > 0) {
            kill(-pgid_, SIGCONT);
            kill(-pgid_, SIGKILL);
        }
        if (pid_ > 0) kill(pid_, SIGKILL);
    }
    void reaped() noexcept { pid_ = -1; }
    void closePipes() noexcept {
        closeFd(stdoutFd_); stdoutFd_ = -1;
        closeFd(stderrFd_); stderrFd_ = -1;
        closeFd(statusFd_); statusFd_ = -1;
    }
private:
    pid_t pid_;
    const pid_t pgid_;
    int stdoutFd_, stderrFd_, statusFd_;
};

// WNOWAIT leaves the direct child as a zombie until its process group has been
// signalled, preventing the numeric PGID from being reused before cleanup.
static bool childExitedWithoutReaping(pid_t pid, bool& ownershipLost) noexcept {
    siginfo_t info = {};
    int rc;
    do { rc = waitid(P_PID, static_cast<id_t>(pid), &info, WEXITED | WNOHANG | WNOWAIT); }
    while (rc < 0 && errno == EINTR);
    // An embedding host can ignore SIGCHLD, use SA_NOCLDWAIT, or reap children
    // in its own handler. ECHILD is terminal, not a reason to retain this task
    // forever. The PID/PGID may already have been reused: never signal it.
    ownershipLost = rc < 0 && errno == ECHILD;
    return ownershipLost || (rc == 0 && info.si_pid == pid);
}

static bool setNonblocking(int fd) {
    const int flags = fcntl(fd, F_GETFL);
    return flags >= 0 && fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0;
}

// The POSIX parent owns a dedicated process group. On Linux the supervisor
// catches parent-death notification and kills the whole group, including the
// exec'd media worker and any descendants it created. SIGCONT is intentional:
// unlike SIGTERM, it wakes a supervisor stopped by task pause. A user-issued
// SIGCONT is harmless while the original parent still owns this supervisor.
static volatile sig_atomic_t g_expectedParentPid = 0;
static void parentDeathContinue(int) noexcept {
    const pid_t expected = static_cast<pid_t>(g_expectedParentPid);
    if (expected > 0 && getppid() != expected) {
        const pid_t ownPid = getpid();
        kill(-ownPid, SIGKILL);
        _exit(127);
    }
}

// Report the worker's original wait status before killing this still-owned
// group, including the supervisor. Cleanup cannot depend on the host retaining
// a waitable supervisor: SIG_IGN / SA_NOCLDWAIT may auto-reap it immediately.
// Only async-signal-safe operations are used after fork.
[[noreturn]] static void exitWithWorkerStatus(pid_t worker, int statusFd) noexcept {
    int status = 0;
    pid_t waited;
    do { waited = waitpid(worker, &status, 0); } while (waited < 0 && errno == EINTR);
    if (waited != worker) status = 127 << 8;
    const auto* data = reinterpret_cast<const char*>(&status);
    size_t sent = 0;
    while (sent < sizeof(status)) {
        const auto n = write(statusFd, data + sent, sizeof(status) - sent);
        if (n > 0) sent += static_cast<size_t>(n);
        else if (n < 0 && errno == EINTR) continue;
        else break;
    }
    closeFd(statusFd);
    kill(-getpid(), SIGKILL);
    _exit(127);
}

static int workerExitCode(int statusFd, int supervisorStatus) noexcept {
    int status = 0;
    auto* data = reinterpret_cast<char*>(&status);
    size_t received = 0;
    // This read end is nonblocking: another concurrent pre-exec child may still
    // hold a copied writer when this supervisor exits without reporting status.
    while (received < sizeof(status)) {
        const auto n = read(statusFd, data + received, sizeof(status) - received);
        if (n > 0) received += static_cast<size_t>(n);
        else if (n < 0 && errno == EINTR) continue;
        else break;
    }
    if (received != sizeof(status)) status = supervisorStatus;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return -WTERMSIG(status);
    return -1;
}

// A descendant may retain a pipe writer after the direct child exits.
static constexpr int kPostExitDrainMs = 250;

ProcessResult Subprocess::run(const std::vector<std::string>& cmd, int timeout_sec,
                              const std::function<bool()>& isCancelled) {
    ProcessResult result;
    if (cmd.empty() || cancellationRequested(isCancelled)) { result.exit_code = -1; return result; }

    // No allocation after fork in a multithreaded host, or after opening fds.
    std::vector<char*> argv;
    argv.reserve(cmd.size() + 1);
    for (const auto& s : cmd) argv.push_back(const_cast<char*>(s.c_str()));
    argv.push_back(nullptr);
    int stdout_pipe[2], stderr_pipe[2], status_pipe[2];
    if (createCloexecPipe(stdout_pipe) != 0) {
        result.exit_code = -1;
        return result;
    }
    // 不能和上面写成 `||` 短路：那样第一个 pipe 成功、第二个失败时，
    // stdout_pipe 的两个 fd 就再也没人关了。
    if (createCloexecPipe(stderr_pipe) != 0) {
        closeFd(stdout_pipe[0]); closeFd(stdout_pipe[1]);
        result.exit_code = -1;
        return result;
    }

    if (createCloexecPipe(status_pipe) != 0) {
        closeFd(stdout_pipe[0]); closeFd(stdout_pipe[1]);
        closeFd(stderr_pipe[0]); closeFd(stderr_pipe[1]);
        result.exit_code = -1;
        return result;
    }

    const pid_t parentPid = getpid();
    pid_t pid = fork();
    if (pid < 0) {
        closeFd(stdout_pipe[0]); closeFd(stdout_pipe[1]);
        closeFd(stderr_pipe[0]); closeFd(stderr_pipe[1]);
        closeFd(status_pipe[0]); closeFd(status_pipe[1]);
        result.exit_code = -1;
        return result;
    }

    if (pid == 0) {
        closeFd(status_pipe[0]);
        // Establish ownership before exec. Linux additionally kills the direct
        // child if the host disappears, with a parent-PID recheck for the fork /
        // prctl race.
        if (setpgid(0, 0) != 0) _exit(127);
#ifdef __linux__
        // SIGCONT wakes a supervisor stopped by task pause when its parent dies;
        // the handler checks getppid() so an ordinary user resume is safe.
        // Install the handler before arming PDEATHSIG to close the setup race.
        g_expectedParentPid = static_cast<sig_atomic_t>(parentPid);
        struct sigaction parentDeathAction = {};
        parentDeathAction.sa_handler = parentDeathContinue;
        sigemptyset(&parentDeathAction.sa_mask);
        if (sigaction(SIGCONT, &parentDeathAction, nullptr) != 0) _exit(127);
        if (prctl(PR_SET_PDEATHSIG, SIGCONT) != 0 || getppid() != parentPid) _exit(127);
        // fork inherits the calling thread's signal mask. The supervisor must
        // receive its parent-death signal even if the host blocks SIGCONT.
        sigset_t parentDeathSignal;
        sigemptyset(&parentDeathSignal);
        sigaddset(&parentDeathSignal, SIGCONT);
        if (sigprocmask(SIG_UNBLOCK, &parentDeathSignal, nullptr) != 0 || getppid() != parentPid) _exit(127);
#endif
        close(stdout_pipe[0]);
        close(stderr_pipe[0]);
        if (dup2(stdout_pipe[1], STDOUT_FILENO) < 0 ||
            dup2(stderr_pipe[1], STDERR_FILENO) < 0) _exit(127);
        close(stdout_pipe[1]);
        close(stderr_pipe[1]);

        int devnull = open("/dev/null", O_RDONLY);
        if (devnull < 0 || dup2(devnull, STDIN_FILENO) < 0) _exit(127);
        if (devnull != STDIN_FILENO) close(devnull);

        // Keep a tiny supervisor as the process-group leader. If the host exits,
        // Linux delivers SIGCONT here and its handler kills every group member.
        // The supervisor owns its worker even when the host auto-reaps children
        // or installs a process-wide reaper. Do not inherit that disposition.
        struct sigaction childExitAction = {};
        childExitAction.sa_handler = SIG_DFL;
        sigemptyset(&childExitAction.sa_mask);
        if (sigaction(SIGCHLD, &childExitAction, nullptr) != 0) _exit(127);
        const pid_t worker = fork();
        if (worker < 0) _exit(127);
        if (worker == 0) {
            closeFd(status_pipe[1]);
            execvp(argv[0], argv.data());
            _exit(127);
        }
        exitWithWorkerStatus(worker, status_pipe[1]);
    }

    // 父进程
    close(stdout_pipe[1]);
    close(stderr_pipe[1]);
    closeFd(status_pipe[1]);

    PosixChildResources resources(pid, pid, stdout_pipe[0], stderr_pipe[0], status_pipe[0]);
    // The child calls setpgid before exec. The parent-side attempt closes the
    // scheduling race; EACCES means exec already happened, ESRCH means it exited.
    if (setpgid(pid, pid) != 0 && errno != EACCES && errno != ESRCH) {
        result.exit_code = -1;
        return result;
    }
    if (!setNonblocking(stdout_pipe[0]) || !setNonblocking(stderr_pipe[0]) ||
        !setNonblocking(status_pipe[0])) return result;

    bool open[2] = {true, true};
    bool child_exited = false;
    bool ownershipLost = false;
    const auto start = std::chrono::steady_clock::now();
    auto drainDeadline = start;
    while (true) {
        if (!child_exited) {
            if (result.output_truncated || cancellationRequested(isCancelled) ||
                (timeout_sec > 0 && std::chrono::steady_clock::now() - start >= std::chrono::seconds(timeout_sec))) {
                resources.terminateGroup();
                while (waitpid(pid, nullptr, 0) < 0 && errno == EINTR) {}
                resources.reaped();
                result.exit_code = -1;
                child_exited = true;
            } else {
                if (childExitedWithoutReaping(pid, ownershipLost)) {
                    // Keep the zombie leader alive until after group kill, so this
                    // owned PGID cannot be recycled to an unrelated process.
                    if (!ownershipLost) resources.terminateGroup();
                    int status = 0;
                    pid_t w;
                    do { w = waitpid(pid, &status, 0); } while (w < 0 && errno == EINTR);
                    result.exit_code = ownershipLost
                        ? workerExitCode(status_pipe[0], 127 << 8)
                        : (w == pid ? workerExitCode(status_pipe[0], status) : -1);
                    resources.reaped();
                    child_exited = true;
                }
            }
            if (child_exited) drainDeadline = std::chrono::steady_clock::now() +
                std::chrono::milliseconds(kPostExitDrainMs);
        }
        // Check the deadline even when a descendant produces continuous output.
        if (child_exited && ((!open[0] && !open[1]) ||
            std::chrono::steady_clock::now() >= drainDeadline)) break;
        struct pollfd fds[2] = {
            {open[0] ? stdout_pipe[0] : -1, POLLIN, 0},
            {open[1] ? stderr_pipe[0] : -1, POLLIN, 0}
        };
        poll(fds, 2, 10);
        // One read per stream keeps cancellation and stderr from starving.
        for (int i = 0; i < 2; ++i) {
            if (!open[i] || !fds[i].revents) continue;
            char buf[4096];
            const ssize_t n = read(fds[i].fd, buf, sizeof(buf));
            if (n == 0 || (n < 0 && errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK)) {
                open[i] = false;
                continue;
            }
            if (n <= 0) continue;
            auto& output = i == 0 ? result.stdout_output : result.stderr_output;
            const size_t room = kMaxOutputBytes - output.size();
            output.append(buf, std::min<size_t>(room, n));
            if (static_cast<size_t>(n) > room) result.output_truncated = true;
        }
    }
    if (result.output_truncated) result.exit_code = -1;
    return result;
}

ProcessResult Subprocess::runWithProgress(
    const std::vector<std::string>& cmd,
    std::function<void(const std::string&)> on_stderr_line,
    std::function<bool()> isCancelled,
    int timeout_sec) {

    ProcessResult result;
    if (cmd.empty() || cancellationRequested(isCancelled)) { result.exit_code = -1; return result; }

    // No allocation after fork in a multithreaded host, or after opening fds.
    std::vector<char*> argv;
    argv.reserve(cmd.size() + 1);
    for (const auto& s : cmd) argv.push_back(const_cast<char*>(s.c_str()));
    argv.push_back(nullptr);
    int stdout_pipe[2], stderr_pipe[2], status_pipe[2];
    // O_CLOEXEC：修复与 Subprocess::run 相同的 fd 泄漏问题 ——
    // ffmpeg 长转码期间并发的无关子进程（缩略图/探测）若继承这些管道写端，
    // 读取线程同样会在进程退出后永远等不到 EOF。
    if (createCloexecPipe(stdout_pipe) != 0) {
        result.exit_code = -1;
        return result;
    }
    // 不能和上面写成 `||` 短路：那样第一个 pipe 成功、第二个失败时，
    // stdout_pipe 的两个 fd 就再也没人关了。
    if (createCloexecPipe(stderr_pipe) != 0) {
        closeFd(stdout_pipe[0]); closeFd(stdout_pipe[1]);
        result.exit_code = -1;
        return result;
    }

    if (createCloexecPipe(status_pipe) != 0) {
        closeFd(stdout_pipe[0]); closeFd(stdout_pipe[1]);
        closeFd(stderr_pipe[0]); closeFd(stderr_pipe[1]);
        result.exit_code = -1;
        return result;
    }

    const pid_t parentPid = getpid();
    pid_t pid = fork();
    if (pid < 0) {
        closeFd(stdout_pipe[0]); closeFd(stdout_pipe[1]);
        closeFd(stderr_pipe[0]); closeFd(stderr_pipe[1]);
        closeFd(status_pipe[0]); closeFd(status_pipe[1]);
        result.exit_code = -1;
        return result;
    }

    if (pid == 0) {
        closeFd(status_pipe[0]);
        // Establish ownership before exec. Linux additionally kills the direct
        // child if the host disappears, with a parent-PID recheck for the fork /
        // prctl race.
        if (setpgid(0, 0) != 0) _exit(127);
#ifdef __linux__
        // SIGCONT wakes a supervisor stopped by task pause when its parent dies;
        // the handler checks getppid() so an ordinary user resume is safe.
        // Install the handler before arming PDEATHSIG to close the setup race.
        g_expectedParentPid = static_cast<sig_atomic_t>(parentPid);
        struct sigaction parentDeathAction = {};
        parentDeathAction.sa_handler = parentDeathContinue;
        sigemptyset(&parentDeathAction.sa_mask);
        if (sigaction(SIGCONT, &parentDeathAction, nullptr) != 0) _exit(127);
        if (prctl(PR_SET_PDEATHSIG, SIGCONT) != 0 || getppid() != parentPid) _exit(127);
        // fork inherits the calling thread's signal mask. The supervisor must
        // receive its parent-death signal even if the host blocks SIGCONT.
        sigset_t parentDeathSignal;
        sigemptyset(&parentDeathSignal);
        sigaddset(&parentDeathSignal, SIGCONT);
        if (sigprocmask(SIG_UNBLOCK, &parentDeathSignal, nullptr) != 0 || getppid() != parentPid) _exit(127);
#endif
        close(stdout_pipe[0]);
        close(stderr_pipe[0]);
        if (dup2(stdout_pipe[1], STDOUT_FILENO) < 0 ||
            dup2(stderr_pipe[1], STDERR_FILENO) < 0) _exit(127);
        close(stdout_pipe[1]);
        close(stderr_pipe[1]);

        int devnull = open("/dev/null", O_RDONLY);
        if (devnull < 0 || dup2(devnull, STDIN_FILENO) < 0) _exit(127);
        if (devnull != STDIN_FILENO) close(devnull);

        // Keep a tiny supervisor as the process-group leader. If the host exits,
        // Linux delivers SIGCONT here and its handler kills every group member.
        // The supervisor owns its worker even when the host auto-reaps children
        // or installs a process-wide reaper. Do not inherit that disposition.
        struct sigaction childExitAction = {};
        childExitAction.sa_handler = SIG_DFL;
        sigemptyset(&childExitAction.sa_mask);
        if (sigaction(SIGCHLD, &childExitAction, nullptr) != 0) _exit(127);
        const pid_t worker = fork();
        if (worker < 0) _exit(127);
        if (worker == 0) {
            closeFd(status_pipe[1]);
            execvp(argv[0], argv.data());
            _exit(127);
        }
        exitWithWorkerStatus(worker, status_pipe[1]);
    }

    // 父进程
    close(stdout_pipe[1]);
    close(stderr_pipe[1]);
    closeFd(status_pipe[1]);

    // One nonblocking reader loop avoids two extra threads per task and lets
    // cancellation/exit bound the drain even when descendants retain pipe writers.
    PosixChildResources resources(pid, pid, stdout_pipe[0], stderr_pipe[0], status_pipe[0]);
    // The child calls setpgid before exec. The parent-side attempt closes the
    // scheduling race; EACCES means exec already happened, ESRCH means it exited.
    if (setpgid(pid, pid) != 0 && errno != EACCES && errno != ESRCH) {
        result.exit_code = -1;
        return result;
    }
    if (!setNonblocking(stdout_pipe[0]) || !setNonblocking(stderr_pipe[0]) ||
        !setNonblocking(status_pipe[0])) return result;
    std::string stderr_line;
    bool open[2] = {true, true};
    bool exited = false;
    bool ownershipLost = false;
    bool truncated = false;
    // 当前子进程是否真的处于 SIGSTOP 停止态。用布尔量而不是记住 pid：
    // 原实现用 paused_pid/resumed_pid 两个 pid 标记，第二次「暂停」时
    // paused_pid 仍等于 pid，于是不会再发 SIGSTOP —— 暂停→恢复→再暂停
    // 会静默失效（假暂停）。
    bool child_stopped = false;
    const auto start = std::chrono::steady_clock::now();
    auto drainDeadline = start;
    auto emit = [&]() {
        if (!stderr_line.empty()) {
            try { if (!truncated && on_stderr_line) on_stderr_line(stderr_line); } catch (...) {}
            stderr_line.clear();
        }
    };
    auto reap = [&]() {
        // 停止态进程收到 SIGKILL 会终止，但先 SIGCONT 能让内核立刻回收它，
        // 避免在内核已停止调度的情况下等待信号投递。
        if (child_stopped) child_stopped = false;
        resources.terminateGroup();
        while (waitpid(pid, nullptr, 0) < 0 && errno == EINTR) {}
        resources.reaped();
        result.exit_code = -1;
        exited = true;
        drainDeadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(250);
    };
    while (true) {
        if (!exited) {
            bool cancelled = false;
            try { cancelled = isCancelled && isCancelled(); } catch (...) { cancelled = true; }
            if (cancelled || truncated || (timeout_sec > 0 &&
                std::chrono::steady_clock::now() - start >= std::chrono::seconds(timeout_sec))) {
                reap();
            } else if (currentTaskPaused()) {
                // Freeze this task's whole private group, including the media
                // worker behind the supervisor. Keep checking cancellation.
                if (!child_stopped) {
                    if (kill(-pid, SIGSTOP) != 0) {
                        // 无法暂停：如实失败，而不是让前端显示一个假的「已暂停」。
                        reap();
                        continue;
                    }
                    child_stopped = true;
                    // 收到 SIGSTOP 后立刻再查一次 waitpid：若 ffmpeg 在暂停信号
                    // 到达前已退出，这里能及时收割，否则会永久空转在僵尸进程上。
                }
                if (childExitedWithoutReaping(pid, ownershipLost)) {
                    if (!ownershipLost) resources.terminateGroup();
                    int status = 0;
                    pid_t w;
                    do { w = waitpid(pid, &status, 0); } while (w < 0 && errno == EINTR);
                    result.exit_code = ownershipLost
                        ? workerExitCode(status_pipe[0], 127 << 8)
                        : (w == pid ? workerExitCode(status_pipe[0], status) : -1);
                    resources.reaped();
                    exited = true;
                    drainDeadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(250);
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(50));
                continue;
            } else {
                if (child_stopped) {
                    if (kill(-pid, SIGCONT) != 0) {
                        reap();
                        continue;
                    }
                    child_stopped = false;
                }
                if (childExitedWithoutReaping(pid, ownershipLost)) {
                    if (!ownershipLost) resources.terminateGroup();
                    int status = 0;
                    pid_t w;
                    do { w = waitpid(pid, &status, 0); } while (w < 0 && errno == EINTR);
                    result.exit_code = ownershipLost
                        ? workerExitCode(status_pipe[0], 127 << 8)
                        : (w == pid ? workerExitCode(status_pipe[0], status) : -1);
                    resources.reaped();
                    exited = true;
                    drainDeadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(250);
                }
            }
        }
        if (exited && ((!open[0] && !open[1]) ||
            std::chrono::steady_clock::now() >= drainDeadline)) break;
        struct pollfd fds[2] = {
            {open[0] ? stdout_pipe[0] : -1, POLLIN, 0},
            {open[1] ? stderr_pipe[0] : -1, POLLIN, 0}
        };
        poll(fds, 2, 25);
        // Read one chunk per stream per iteration: continuous output must not
        // starve cancellation checks or the other stream.
        for (int i = 0; i < 2; ++i) {
            if (!open[i] || !fds[i].revents) continue;
            char buf[4096];
            ssize_t n = read(fds[i].fd, buf, sizeof(buf));
            if (n == 0 || (n < 0 && errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK)) {
                open[i] = false;
                continue;
            }
            if (n <= 0) continue;
            if (i == 0) {
                size_t room = kMaxOutputBytes - result.stdout_output.size();
                result.stdout_output.append(buf, std::min<size_t>(room, n));
                if (static_cast<size_t>(n) > room) truncated = true;
            } else {
                for (ssize_t j = 0; j < n; ++j) {
                    if (buf[j] == '\r' || buf[j] == '\n') emit();
                    else if (stderr_line.size() < kMaxOutputBytes) stderr_line.push_back(buf[j]);
                    else truncated = true;
                }
            }
        }
    }
    resources.closePipes();
    emit();
    result.output_truncated = truncated;
    if (truncated) result.exit_code = -1;

    return result;
}

#endif // _WIN32

} // namespace ffmpegpp
