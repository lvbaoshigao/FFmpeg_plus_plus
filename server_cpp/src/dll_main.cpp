#ifdef _WIN32
#include <windows.h>
#endif
#include <string>
#include <thread>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <map>
#include <stdexcept>

#include "ffmpegpp_exports.h"
#include "nlohmann/json.hpp"
#include "json_io.h"
#include "handlers.h"
#include "subprocess.h"
#include "installer.h"
#include "message_queues.h"
#include "plugin_runtime.h"
#include "plugin_ffmpeg.h"
#include "plugin_analysis.h"
#include "fppx_import_budget.h"
#include <set>
#include <mutex>
#include <vector>
#include <memory>
#include <functional>
#include <condition_variable>

using json = nlohmann::json;
using namespace ffmpegpp;

static const char* SERVER_VERSION = "6.0.0-beta3";

static std::thread g_workerThread;
static std::atomic<bool> g_running{false};
static std::atomic<bool> g_cancelFlag{false};
// Auxiliary requests must remember stop-all even after the worker resets its flag.
static std::atomic<uint64_t> g_cancelAllGeneration{0};
static std::atomic<bool> g_shutdownFlag{false};

// 已被前端取消、尚未被 worker 消费的任务 id 集合（批量取消用）
static std::set<std::string> g_cancelledTaskIds;
static std::mutex g_cancelMutex;

// 已推入输入队列、尚未被 worker 取走的请求 id。
// 「停止所有」（cancel 不带 task_ids）是内联处理的，此刻这些请求还躺在队列里，
// 必须登记下来，否则全局标志被下一个任务启动清零后它们会照常执行。
static std::set<std::string> g_pendingRequestIds;
static std::map<std::string, PluginAnalysisAdmission> g_analysisAdmissions;
static std::mutex g_pendingMutex;
static std::string g_activeWorkerId;
// Auxiliary work shares the correlation/cancellation namespace with the worker.
// Protected by g_pendingMutex; release only after cancellation cleanup finishes.
static std::map<std::string, std::uint64_t> g_auxRequestIds;
static std::uint64_t g_nextAuxRequestGeneration = 0;

static bool requestIdInUseLocked(const std::string& id) {
    return id == g_activeWorkerId || g_pendingRequestIds.count(id) != 0 ||
           g_auxRequestIds.count(id) != 0;
}

static void eraseCancelledTaskIdLocked(const std::string& id);

struct AuxRequestScope {
    const std::string& id;
    std::uint64_t generation;
    ~AuxRequestScope() {
        try {
            std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
            const auto request = g_auxRequestIds.find(id);
            if (request == g_auxRequestIds.end() || request->second != generation) return;
            std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
            eraseCancelledTaskIdLocked(id);
            g_auxRequestIds.erase(request);
        } catch (...) {}
    }
};

static constexpr size_t kMaxRequestLen = 1u << 22;
static constexpr size_t kMaxRequestIdBytes = 1024;
static constexpr size_t kMaxJsonDepth = 64;
static constexpr size_t kMaxAuxThreads = 16;
static constexpr size_t kMaxCancelledIds = 8192;

// Reject deeply nested containers before building a DOM or recursively copying
// it into a worker closure. Brackets inside JSON strings do not count.
static json parseRequest(const std::string& line) {
    if (line.size() >= kMaxRequestLen) throw std::invalid_argument("请求超过大小上限");
    size_t depth = 0;
    bool inString = false, escaped = false;
    for (char c : line) {
        if (inString) {
            if (escaped) escaped = false;
            else if (c == '\\') escaped = true;
            else if (c == '"') inString = false;
        } else if (c == '"') {
            inString = true;
        } else if (c == '{' || c == '[') {
            if (++depth > kMaxJsonDepth) throw std::invalid_argument("JSON 嵌套超过深度上限");
        } else if ((c == '}' || c == ']') && depth > 0) {
            --depth;
        }
    }
    return json::parse(line);
}

// Expiry index keeps cleanup work proportional to expired records.
using CancelExpiryMap = std::multimap<std::chrono::steady_clock::time_point, std::string>;
static CancelExpiryMap g_cancelledTaskExpirations;
static std::map<std::string, CancelExpiryMap::iterator> g_cancelledTaskExpiryById;
static constexpr int kCancelledIdTtlSeconds = 600;
static std::thread g_cancelCleanupThread;
static std::condition_variable g_cancelCleanupCv;
static bool g_cancelCleanupStop = false;

// 一次性 init 保护：并发 init 会对 joinable 的 g_workerThread 重新赋值导致 std::terminate
static std::mutex g_initMutex;

static void cleanupCancelledTaskIdsLocked(std::chrono::steady_clock::time_point now) {
    while (!g_cancelledTaskExpirations.empty() &&
           g_cancelledTaskExpirations.begin()->first <= now) {
        auto expiry = g_cancelledTaskExpirations.begin();
        g_cancelledTaskIds.erase(expiry->second);
        g_cancelledTaskExpiryById.erase(expiry->second);
        g_cancelledTaskExpirations.erase(expiry);
    }
}

static void eraseCancelledTaskIdLocked(const std::string& id) {
    g_cancelledTaskIds.erase(id);
    auto expiry = g_cancelledTaskExpiryById.find(id);
    if (expiry != g_cancelledTaskExpiryById.end()) {
        g_cancelledTaskExpirations.erase(expiry->second);
        g_cancelledTaskExpiryById.erase(expiry);
    }
}

static void rememberCancelledTaskIdLocked(const std::string& id, bool expires) {
    const auto inserted = g_cancelledTaskIds.insert(id);
    auto oldExpiry = g_cancelledTaskExpiryById.find(id);
    if (!expires) {
        // Queued work may wait longer than the TTL. Only unknown ids expire;
        // accepted work keeps its cancellation until completion/consumption.
        if (oldExpiry != g_cancelledTaskExpiryById.end()) {
            g_cancelledTaskExpirations.erase(oldExpiry->second);
            g_cancelledTaskExpiryById.erase(oldExpiry);
        }
        return;
    }
    auto expiry = g_cancelledTaskExpirations.end();
    try {
        expiry = g_cancelledTaskExpirations.emplace(
            std::chrono::steady_clock::now() + std::chrono::seconds(kCancelledIdTtlSeconds + 1), id);
        if (oldExpiry != g_cancelledTaskExpiryById.end()) {
            g_cancelledTaskExpirations.erase(oldExpiry->second);
            oldExpiry->second = expiry;
        } else {
            g_cancelledTaskExpiryById.emplace(id, expiry);
        }
    } catch (...) {
        if (expiry != g_cancelledTaskExpirations.end()) g_cancelledTaskExpirations.erase(expiry);
        if (inserted.second) g_cancelledTaskIds.erase(inserted.first);
        throw;
    }
}

static void cancelledTaskCleanupLoop() try {
    std::unique_lock<std::mutex> lock(g_cancelMutex);
    while (!g_cancelCleanupStop) {
        g_cancelCleanupCv.wait_for(lock, std::chrono::seconds(30),
                                   [] { return g_cancelCleanupStop; });
        if (g_cancelCleanupStop) break;
        cleanupCancelledTaskIdsLocked(std::chrono::steady_clock::now());
    }
} catch (...) {
    g_shutdownFlag.store(true);
    try { wakeInput(); } catch (...) {}
}

static void startCancelledTaskCleanup() {
    std::lock_guard<std::mutex> lock(g_cancelMutex);
    g_cancelCleanupStop = false;
    g_cancelCleanupThread = std::thread(cancelledTaskCleanupLoop);
}

static void stopCancelledTaskCleanup() {
    {
        std::lock_guard<std::mutex> lock(g_cancelMutex);
        g_cancelCleanupStop = true;
    }
    g_cancelCleanupCv.notify_all();
    if (g_cancelCleanupThread.joinable()) g_cancelCleanupThread.join();
}

// probe / check_env / query_ffmpeg_features 跑在辅助线程上；追踪并统一 join，
// 避免库卸载（dlclose / DLL_PROCESS_DETACH）时这些线程仍在库代码内执行而崩溃。
static std::mutex g_auxThreadsMutex;
// [FIX H-11] 每个辅助线程绑定一个完成标志（shared_ptr<atomic<bool>>），
// 回收时只 join 已完成者，避免 swap 出仍在运行的线程并 join 阻塞在长任务
//（如 240s probe）上，造成后续请求被意外串行化。
struct AuxThread {
    std::thread thread;
    std::shared_ptr<std::atomic<bool>> done;
};
static std::vector<AuxThread> g_auxThreads;
// Bounded admission avoids unbounded auxiliary worker allocation by plugins.
static std::atomic<unsigned> g_pluginRequests{0};

static void spawnAuxThread(std::function<void()> fn) {
    // [FIX H-11] 只回收已完成线程：遍历 vector，done 为 true 的才 join 并移除，
    // 仍在运行的留待下一次 spawn 或 joinAuxThreads() 兜底回收，绝不阻塞在未完成任务上。
    {
        std::lock_guard<std::mutex> lock(g_auxThreadsMutex);
        for (auto it = g_auxThreads.begin(); it != g_auxThreads.end(); ) {
            if (it->done->load()) {
                if (it->thread.joinable()) it->thread.join();
                it = g_auxThreads.erase(it);
            } else {
                ++it;
            }
        }
    }

    std::lock_guard<std::mutex> lock(g_auxThreadsMutex);
    if (g_auxThreads.size() >= kMaxAuxThreads)
        throw std::runtime_error("服务器繁忙：辅助线程已达上限");
    auto done = std::make_shared<std::atomic<bool>>(false);
    // Allocate vector storage before starting a joinable thread: allocation
    // failure during push_back would otherwise terminate the process.
    g_auxThreads.reserve(g_auxThreads.size() + 1);
    g_auxThreads.push_back(AuxThread{std::thread([fn = std::move(fn), done]() {
        try { fn(); } catch (...) {
            try { slog("aux thread: unhandled exception"); } catch (...) {}
        }
        done->store(true);
    }), done});
}

static void spawnAuxRequestThread(const std::string& id, std::function<void()> fn) {
    std::uint64_t generation = 0;
    {
        std::lock_guard<std::mutex> lock(g_pendingMutex);
        generation = ++g_nextAuxRequestGeneration;
        if (generation == 0) generation = ++g_nextAuxRequestGeneration;
        g_auxRequestIds.emplace(id, generation);
    }
    try {
        spawnAuxThread([id, generation, fn = std::move(fn)] {
            AuxRequestScope requestScope = {id, generation};
            fn();
        });
    } catch (...) {
        std::lock_guard<std::mutex> lock(g_pendingMutex);
        const auto request = g_auxRequestIds.find(id);
        if (request != g_auxRequestIds.end() && request->second == generation)
            g_auxRequestIds.erase(request);
        throw;
    }
    // A cancellation recorded before admission must not expire while accepted
    // work is still running. Do not pin it if thread creation was rejected.
    std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
    const auto request = g_auxRequestIds.find(id);
    if (request != g_auxRequestIds.end() && request->second == generation) {
        std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
        const auto expiry = g_cancelledTaskExpiryById.find(id);
        if (expiry != g_cancelledTaskExpiryById.end()) {
            g_cancelledTaskExpirations.erase(expiry->second);
            g_cancelledTaskExpiryById.erase(expiry);
        }
    }
}

static void joinAuxThreads() {
    // 兜底回收：shutdown / DETACH 时等待所有辅助线程结束（此时允许阻塞）。
    std::vector<AuxThread> threads;
    {
        std::lock_guard<std::mutex> lock(g_auxThreadsMutex);
        threads.swap(g_auxThreads);
    }
    for (auto& t : threads) {
        if (t.thread.joinable()) t.thread.join();
    }
}

// Handler implementations access const req["id"], which is undefined for a
// missing key. Validate before dispatch instead of relying on exception catches.
static bool hasRequestId(const json& req) {
    if (!req.is_object()) return false;
    const auto id = req.find("id");
    return id != req.end() && id->is_string() &&
           !id->get_ref<const std::string&>().empty() &&
           id->get_ref<const std::string&>().size() <= kMaxRequestIdBytes &&
           id->get_ref<const std::string&>() != "unknown";
}

static void workerLoop() try {
    slog("dll worker: thread started");

    while (!g_shutdownFlag.load()) {
        bool shutdown = false;
        std::string line = popInput(shutdown);
        if (shutdown || g_shutdownFlag.load()) break;
        if (line.empty()) continue;

        json req;
        std::string action;
        std::string reqId;
        try {
            req = parseRequest(line);
            // Defend the queue boundary too: internal producers can bypass FFI.
            if (!hasRequestId(req)) {
                JsonWriter::reply("unknown", false, nullptr,
                                  "请求缺少有效 id（必须是非空字符串）");
                continue;
            }
            reqId = req.at("id").get<std::string>();
            action = req.value("action", "");
        } catch (...) {
            slog("dll worker: invalid request");
            JsonWriter::reply(reqId.empty() ? "unknown" : reqId, false, nullptr,
                              "请求格式无效");
            continue;
        }

        slog("dll worker: processing request");

        // 每个任务启动时清掉全局「停止所有」标志。
        // cancel 不带 task_ids 时是内联处理的（见 ffmpegpp_request）：若不清零，
        // 一次「队列空闲时的停止所有」会把 g_cancelFlag 永久置为 true，此后
        // 每个任务的 isCancelled() 第一句就返回 true，transcode/subtitle/concat…
        // 全都"一起步就被 reap"，用户只能重启 App 才能恢复（唯一的复位点在
        // ffmpegpp_init，而运行期 init 直接 return 0，清不掉）。
        // 安全性：排队中的请求已在 cancel 处理时写入 g_cancelledTaskIds
        // （见 ffmpegpp_request 的 hasTaskIds==false 分支），清零不会漏掉它们。
        PluginAnalysisAdmission analysisAdmission{};
        {
            // Serialize stop-all with the pending-to-active transition.
            std::lock_guard<std::mutex> pendLock(g_pendingMutex);
            g_cancelFlag.store(false);
            const auto analysis = g_analysisAdmissions.find(reqId);
            if (analysis != g_analysisAdmissions.end()) {
                analysisAdmission = analysis->second;
                g_analysisAdmissions.erase(analysis);
            }
            g_pendingRequestIds.erase(reqId);
            g_activeWorkerId = reqId;
        }
        // Serialize pause cleanup with inline pause/resume admission. Unknown
        // ids cannot leave persistent paused entries after a request finishes.
        struct WorkerIdScope {
            const std::string& id;
            ~WorkerIdScope() {
                try {
                    std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
                    if (g_activeWorkerId != id) return; // already released when its reply was polled
                    Subprocess::setTaskPaused(id, false);
                    std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
                    eraseCancelledTaskIdLocked(id);
                    g_activeWorkerId.clear();
                } catch (...) {}
            }
        } workerIdScope{reqId};

        try {
            // 队列中已被取消的任务直接跳过（cancel 携带 task_ids 时），
            // 避免「停止所有」后后端仍继续执行排队任务
            bool cancelledBeforeStart = false;
            {
                std::lock_guard<std::mutex> lock(g_cancelMutex);
                const auto cancelled = g_cancelledTaskIds.find(reqId);
                if (cancelled != g_cancelledTaskIds.end()) {
                    eraseCancelledTaskIdLocked(reqId);
                    cancelledBeforeStart = true;
                } else {
                    cleanupCancelledTaskIdsLocked(std::chrono::steady_clock::now());
                }
            }
            if (cancelledBeforeStart) {
                if (action == "plugin_analyze") replyPluginAnalysisError(reqId, "cancelled");
                else JsonWriter::reply(reqId, false, nullptr, "任务已取消");
                continue;
            }

            // 任务级取消标志：仅当本次请求的 id 已被取消才为 true。
            // 旧实现用全局 g_cancelFlag 并在任务启动时清零，导致「取消」被下一任务的
            // 启动清掉（取消失效）或误作用于其它任务（M-5）。这里改为按 id 判定。
            auto isCancelled = [reqId]() {
                if (g_shutdownFlag.load() || g_cancelFlag.load()) return true;
                std::lock_guard<std::mutex> lock(g_cancelMutex);
                return g_cancelledTaskIds.count(reqId) > 0;
            };

            // 把「当前任务 id」绑定到 worker 线程（暂停状态按 id 查询），
            // 请求结束时必须两件事都收回：
            //   1) 清空 thread-local id，避免下一次请求（或 probe 辅助线程）误用；
            //   2) 清掉该 id 的暂停标记 —— 否则同一个任务 id 重跑时会带着
            //      「已暂停」启动，ffmpeg 一 exec 就被 SIGSTOP，表现为启动即卡死。
            struct TaskIdScope {
                std::string id;
                explicit TaskIdScope(const std::string& taskId) : id(taskId) {
                    Subprocess::setCurrentTaskId(id);
                }
                ~TaskIdScope() {
                    try {
                        Subprocess::setTaskPaused(id, false);
                        Subprocess::setCurrentTaskId("");
                    } catch (...) {}
                }
                TaskIdScope(const TaskIdScope&) = delete;
                TaskIdScope& operator=(const TaskIdScope&) = delete;
            } taskScope(reqId);

            if (action == "plugin_analyze") {
                handlePluginAnalyze(req, isCancelled, analysisAdmission);
            } else if (action == "plugin_ffmpeg") {
                handlePluginFFmpeg(req, isCancelled);
            } else if (action == "media_compress") {
                handleMediaCompress(req, isCancelled);
            } else if (action == "transcode") {
                handleTranscode(req, isCancelled);
            } else if (action == "subtitle") {
                handleSubtitle(req, isCancelled);
            } else if (action == "extract_frame") {
                handleExtractFrame(req, isCancelled);
            } else if (action == "concat") {
                handleConcat(req, isCancelled);
            } else if (action == "image_sequence") {
                handleImageSequence(req, isCancelled);
            } else if (action == "remove_metadata") {
                handleRemoveMetadata(req, isCancelled);
            } else {
                JsonWriter::reply(reqId, false, nullptr, "未知 action: " + action);
            }
        } catch (const std::exception& e) {
            slog("dll worker: request processing exception");
            JsonWriter::reply(reqId, false, nullptr, std::string("服务器异常: ") + e.what());
        } catch (...) {
            slog("dll worker: UNKNOWN EXCEPTION");
            JsonWriter::reply(reqId, false, nullptr, "服务器未知异常");
        }
    }

    slog("dll worker: thread exiting");
} catch (...) {
    // A queue/allocation/synchronization failure must not escape std::thread.
    g_shutdownFlag.store(true);
    g_cancelFlag.store(true);
}

extern "C" {

FFMPEGPP_API int ffmpegpp_init() {
    // Include locking in the ABI boundary: no C++ exception may reach FFI.
    try {
        std::lock_guard<std::mutex> lock(g_initMutex);
        if (g_running.load()) return 0;
        // Never overwrite a joinable thread if a previous rollback itself
        // encountered an OS synchronization failure.
        if (g_workerThread.joinable() || g_cancelCleanupThread.joinable()) return -1;

        try {
            slog_init();
            slog("=== DLL INIT v%s ===", SERVER_VERSION);
            resetMessageQueues();
            clearPluginRoot();
            invalidatePluginAnalysisCapabilities();
            {
                std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
                g_cancelledTaskIds.clear();
                g_cancelledTaskExpirations.clear();
                g_cancelledTaskExpiryById.clear();
            }
            {
                std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
                g_pendingRequestIds.clear();
                g_analysisAdmissions.clear();
                g_activeWorkerId.clear();
                g_auxRequestIds.clear();
            }
            Subprocess::clearAllPaused();
            g_shutdownFlag.store(false);
            g_cancelFlag.store(false);

            startCancelledTaskCleanup();
            g_workerThread = std::thread(workerLoop);
            slog("dll init: worker thread started");
            // Publish ready only after both threads exist. Requests remain
            // excluded by g_initMutex until the initialization commits.
            JsonWriter::send({{"type", "ready"}, {"version", SERVER_VERSION}});
            g_running.store(true);
            return 0;
        } catch (...) {
            g_shutdownFlag.store(true);
            g_cancelFlag.store(true);
            g_running.store(false);
            // No requests were accepted during init, so the worker can only
            // be waiting on the empty input queue. Wake before joining it.
            try {
                wakeInput();
                if (g_workerThread.joinable()) g_workerThread.join();
            } catch (...) {}
            // Roll back every independent resource even if another cleanup
            // fails. Never detach a thread that still uses DLL globals.
            try { stopCancelledTaskCleanup(); } catch (...) {}
            try { resetMessageQueues(); } catch (...) {}
            try { slog("dll init: failed; rollback attempted"); } catch (...) {}
            try { slog_cleanup(); } catch (...) {}
            return -1;
        }
    } catch (...) {
        return -1;
    }
}

FFMPEGPP_API int ffmpegpp_request(const char* json_utf8) try {
    const auto analysisAdmission = pluginAnalysisAdmission();
    std::lock_guard<std::mutex> lifecycleLock(g_initMutex);
    if (!g_running.load() || g_shutdownFlag.load() || json_utf8 == nullptr) return -1;

    // [FIX S-5] 长度上限 4MB，防止超大输入导致 json::parse 申请巨量内存；
    // 手写扫描避免依赖 strnlen 的平台可用性差异（部分老 libc 可能缺失）。
    size_t len = 0;
    while (len < kMaxRequestLen && json_utf8[len] != '\0') ++len;
    if (len >= kMaxRequestLen) return -1;
    std::string line(json_utf8, len);

    // cancel/ping/shutdown 内联处理（不进工作线程队列）
    // 进入队列的请求 id（登记后供「停止所有」取消尚未开始的任务）
    std::string pendingId;
    bool isAnalysis = false;
    try {
        json req = parseRequest(line);
        isAnalysis = req.is_object() && req.contains("action") && req.at("action").is_string() && req.at("action") == "plugin_analyze";
        if (hasRequestId(req)) pendingId = req.at("id").get<std::string>();
        if (!pendingId.empty()) {
            std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
            // A rejection with this id would be indistinguishable from the
            // original request's final reply. Report it only via the C return.
            if (requestIdInUseLocked(pendingId)) return -1;
        }
        if (isAnalysis && !hasRequestId(req)) {
            JsonWriter::reply("unknown", false, nullptr, "plugin_analyze request requires a valid id");
            return -1;
        }
        if (!req.is_object() || (req.contains("action") && !req["action"].is_string()) ||
            (req.contains("id") && !hasRequestId(req))) {
            JsonWriter::reply(pendingId.empty() ? "unknown" : pendingId, false, nullptr,
                              "请求 action/id 无效（id 必须是非空且不超过 1024 字节的字符串）");
            return -1;
        }
        if (req.contains("params") && !req["params"].is_object()) {
            if (isAnalysis) { replyPluginAnalysisError(pendingId,"invalid_host_request"); return 0; }
            JsonWriter::reply(pendingId.empty() ? "unknown" : pendingId, false, nullptr,
                              "params 必须是对象");
            return -1;
        }
        std::string action = req.value("action", "");
        const auto cancelGeneration = g_cancelAllGeneration.load();
        isAnalysis = action == "plugin_analyze";
        if (isAnalysis) {
            try {
                bool duplicate = false;
                std::vector<std::set<std::string>> objectKeys;
                const auto checked = json::parse(line, [&](int depth, json::parse_event_t event, json& value) {
                    if (depth > 16) throw PluginAnalysisError("invalid_host_request");
                    if (event == json::parse_event_t::object_start) objectKeys.emplace_back();
                    else if (event == json::parse_event_t::key && !objectKeys.back().insert(value.get<std::string>()).second) duplicate = true;
                    else if (event == json::parse_event_t::object_end) objectKeys.pop_back();
                    return true;
                });
                (void)checked;
                if (duplicate || req.size() != 3 || !req.contains("id") || !req.contains("action") || !req.contains("params"))
                    throw PluginAnalysisError("invalid_host_request");
                validatePluginAnalysisParams(req.at("params"));
            } catch (const PluginAnalysisError& e) { replyPluginAnalysisError(pendingId,e.what()); return 0; }
            catch (...) { replyPluginAnalysisError(pendingId,"invalid_host_request"); return 0; }
        }

        std::vector<std::string> controlIds;
        if (action == "pause" || action == "resume" || action == "cancel") {
            const auto params = req.value("params", json::object());
            auto appendId = [&](const json& id) {
                if (!id.is_string() || id.get_ref<const std::string&>().empty() ||
                    id.get_ref<const std::string&>().size() > kMaxRequestIdBytes)
                    throw std::invalid_argument("task_id 必须是非空且不超过 1024 字节的字符串");
                controlIds.push_back(id.get<std::string>());
            };
            if (params.contains("task_ids")) {
                const auto& ids = params.at("task_ids");
                if (!ids.is_array() || ids.size() > kMaxCancelledIds)
                    throw std::invalid_argument("task_ids 必须是不超过 8192 项的数组");
                for (const auto& id : ids) appendId(id);
            }
            if (params.contains("task_id")) appendId(params.at("task_id"));
        }

        if (action == "pause" || action == "resume") {
            // 暂停 / 恢复是**真实进程控制**（POSIX SIGSTOP/SIGCONT、
            // Windows NtSuspendProcess/NtResumeProcess），因此必须内联处理：
            // worker 线程此刻正阻塞在 runWithProgress 里等待这个信号，
            // 若把 pause 也塞进输入队列，它要等任务结束才会被处理 → 永远停不下来。
            const bool pause = action == "pause";
            const auto& ids = controlIds;
            if (ids.empty()) {
                // 空 id 不做任何事，也绝不回 success —— 前端据此显示真实失败，
                // 而不是一个没有实际效果却显示「已暂停」的假状态。
                JsonWriter::reply(req.value("id", ""), false, nullptr,
                                  pause ? "pause 缺少 task_ids" : "resume 缺少 task_ids");
                return -1;
            }
            std::string missingTask;
            {
                std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
                for (const auto& id : ids) {
                    if (id != g_activeWorkerId && g_pendingRequestIds.count(id) == 0) {
                        missingTask = id;
                        break;
                    }
                }
                if (missingTask.empty())
                    for (const auto& id : ids) Subprocess::setTaskPaused(id, pause);
            }
            if (!missingTask.empty()) {
                JsonWriter::reply(pendingId, false, nullptr, "任务不在运行或排队中: " + missingTask);
                return -1;
            }
            JsonWriter::reply(req.value("id", ""), true,
                              {{"message", pause ? "暂停信号已发送" : "恢复信号已发送"},
                               {"task_ids", ids}});
            return 0;
        }
        if (action == "cancel") {
            // 注意：不再无条件设置全局 g_cancelFlag。全局标志只在「停止所有」
            // （未携带 task_ids）时置位；精确取消由 g_cancelledTaskIds 按 id 判定。
            const bool hasTaskIds = !controlIds.empty();
            if (!hasTaskIds) {
                // Keep the flag update and pending snapshot serialized with the
                // worker's pending-to-active promotion and flag reset.
                std::lock_guard<std::mutex> pendLock(g_pendingMutex);
                g_cancelAllGeneration.fetch_add(1);
                g_cancelFlag.store(true);
                std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
                for (const auto& pid : g_pendingRequestIds) {
                    rememberCancelledTaskIdLocked(pid, false);
                }
                if (!g_activeWorkerId.empty())
                    rememberCancelledTaskIdLocked(g_activeWorkerId, false);
            } else {
                std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
                std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
                cleanupCancelledTaskIdsLocked(std::chrono::steady_clock::now());
                const std::set<std::string> uniqueIds(controlIds.begin(), controlIds.end());
                auto knownTask = [](const std::string& id) {
                    return requestIdInUseLocked(id);
                };
                size_t newUnknownIds = 0;
                for (const auto& id : uniqueIds)
                    newUnknownIds += !knownTask(id) && g_cancelledTaskIds.count(id) == 0;
                if (g_cancelledTaskExpiryById.size() + newUnknownIds > kMaxCancelledIds)
                    throw std::runtime_error("服务器繁忙：取消记录已达上限");
                for (const auto& id : uniqueIds)
                    rememberCancelledTaskIdLocked(id, !knownTask(id));
            }
            JsonWriter::reply(req.value("id", ""), true, {{"message", "取消信号已发送"}});
            return 0;
        }
        if (action == "shutdown") {
            g_shutdownFlag.store(true);
            g_cancelFlag.store(true);
            JsonWriter::reply(req.value("id", ""), true, {{"message", "服务器关闭"}});
            wakeInput();
            return 0;
        }
        if (action == "ping") {
            JsonWriter::reply(req.value("id", ""), true, {{"pong", true}});
            return 0;
        }
        if (action == "set_paths") {
            const auto params = req.value("params", json::object());
            // Validate every optional field before changing any shared setting.
            const auto ffmpegPath = params.value("ffmpeg", std::string());
            const auto ffprobePath = params.value("ffprobe", std::string());
            const auto tempDir = params.value("temp_dir", std::string());
            if (!ffmpegPath.empty() || !ffprobePath.empty())
                invalidatePluginAnalysisCapabilities();
            setFFmpegPaths(ffmpegPath, ffprobePath);
            // Android 无 /tmp：前端注入应用缓存目录作为临时目录
            if (!tempDir.empty()) setTempDir(tempDir);
            JsonWriter::reply(req.value("id", ""), true, {{"message", "paths updated"}});
            return 0;
        }
        // Inline control messages above historically allow an omitted id (e.g.
        // ping/shutdown). All handler/worker requests require a correlation id.
        if (!hasRequestId(req)) {
            JsonWriter::reply("unknown", false, nullptr,
                              "请求缺少有效 id（必须是非空字符串）");
            return -1;
        }
        if (action == "plugin_capabilities" || action == "plugin_invoke" || action == "plugin_set_root") {
            const bool invoke = action == "plugin_invoke";
            if (invoke && g_pluginRequests.fetch_add(1) >= 2) {
                g_pluginRequests.fetch_sub(1);
                JsonWriter::send({{"id", pendingId}, {"success", false}, {"error", "Plugin: runtime busy"},
                                  {"error_code", "runtime_busy"}, {"error_stage", "runtime.queue"}});
                return 0;
            }
            try {
                spawnAuxRequestThread(pendingId, [req, invoke, action, cancelGeneration]() {
                    struct Admission {
                        bool active;
                        ~Admission() { if (active) g_pluginRequests.fetch_sub(1); }
                    } admission{invoke};
                    const auto id = req.at("id").get<std::string>();
                    try {
                        auto cancelled = [id, cancelGeneration]() {
                            if (g_shutdownFlag.load() || g_cancelAllGeneration.load() != cancelGeneration) return true;
                            std::lock_guard<std::mutex> lock(g_cancelMutex);
                            return g_cancelledTaskIds.count(id) != 0;
                        };
                        json execution;
                        const auto data = invoke
                            ? invokePlugin(req.value("params", json::object()), cancelled, &execution)
                            : (action == "plugin_set_root"
                                ? configurePluginRoot(req.value("params", json::object()))
                                : pluginCapabilities());
                        if (invoke) {
                            JsonWriter::send({{"id", id}, {"success", true}, {"data", data}, {"execution", execution}});
                        } else {
                            JsonWriter::reply(id, true, data);
                        }
                    } catch (const PluginRuntimeError& error) {
                        JsonWriter::send({{"id", id}, {"success", false}, {"error", error.what()},
                                          {"error_code", error.code}, {"error_stage", error.stage}});
                    } catch (const std::exception& error) {
                        JsonWriter::reply(id, false, nullptr, error.what());
                    } catch (...) {
                        JsonWriter::reply(id, false, nullptr, "Plugin: unknown invocation failure");
                    }
                });
            } catch (...) {
                if (invoke) g_pluginRequests.fetch_sub(1);
                JsonWriter::reply(pendingId, false, nullptr, "Plugin: cannot create worker");
                return -1;
            }
            return 0;
        }
        if (action == "probe" || action == "check_env" || action == "query_ffmpeg_features" ||
            action == "fppx_import" ||
            action == "fppx2_import" || action == "fppx2_export" ||
            action == "fppx_legacy_import" || action == "fppx_legacy_export") {
            // 捕获 lambda 内的异常，避免线程内未捕获导致程序终止
            try {
                spawnAuxRequestThread(pendingId, [req, cancelGeneration]() {
                    try {
                        const std::string act = req.value("action", "");
                        const auto id = req.at("id").get<std::string>();
                        auto cancelled = [id, cancelGeneration]() {
                            if (g_shutdownFlag.load() || g_cancelAllGeneration.load() != cancelGeneration) return true;
                            std::lock_guard<std::mutex> lock(g_cancelMutex);
                            return g_cancelledTaskIds.count(id) != 0;
                        };
                        if (act == "probe") handleProbe(req, cancelled);
                        else if (act == "check_env") handleCheckEnv(req, cancelled);
                        else if (act == "query_ffmpeg_features") handleQueryFeatures(req, cancelled);
                        else {
                            // Imports and export self-verification borrow the same
                            // cancellation/quota through publication and the reply.
                            fppx_detail::ImportScope importScope(cancelled);
                            fppx_detail::checkImportCancelled();
                            if (act == "fppx_import") handleFppxImport(req);
                            else if (act == "fppx2_import") handleFppx2Import(req);
                            else if (act == "fppx_legacy_import") handleFppxLegacyImport(req);
                            else if (act == "fppx2_export") handleFppx2Export(req);
                            else handleFppxLegacyExport(req);
                        }
                    } catch (const std::exception& e) {
                        slog("aux thread: request processing exception");
                        JsonWriter::reply(req.value("id", ""), false, nullptr, std::string("服务器异常: ") + e.what());
                    } catch (...) {
                        slog("aux thread: unknown exception");
                        JsonWriter::reply(req.value("id", ""), false, nullptr, "服务器未知异常");
                    }
                });
            } catch (const std::exception& e) {
                slog("spawnAuxThread failed");
                JsonWriter::reply(req.value("id", ""), false, nullptr, std::string("线程创建失败: ") + e.what());
                return -1;
            }
            return 0;
        }
    } catch (const json::parse_error& e) {
        slog("dll request: JSON parse error");
        JsonWriter::reply("unknown", false, nullptr, std::string("JSON 解析错误: ") + e.what());
        return -1;
    } catch (const std::exception& e) {
        slog("dll request: exception");
        JsonWriter::reply(pendingId.empty() ? "unknown" : pendingId, false, nullptr,
                          std::string("请求处理异常: ") + e.what());
        return -1;
    } catch (...) {
        slog("dll request: unknown exception");
        JsonWriter::reply(pendingId.empty() ? "unknown" : pendingId, false, nullptr, "未知异常");
        return -1;
    }

    {
        std::lock_guard<std::mutex> pendLock(g_pendingMutex);
        if (requestIdInUseLocked(pendingId) || !g_pendingRequestIds.insert(pendingId).second)
            return -1;
        try {
            if (isAnalysis) g_analysisAdmissions.emplace(pendingId, analysisAdmission);
            if (pushInput(line)) {
                // The worker cannot consume this id until pendingLock releases.
                // Removing an existing expiry needs no allocation and occurs only
                // after admission, so rejected work cannot create immortal ids.
                std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
                const auto expiry = g_cancelledTaskExpiryById.find(pendingId);
                if (expiry != g_cancelledTaskExpiryById.end()) {
                    g_cancelledTaskExpirations.erase(expiry->second);
                    g_cancelledTaskExpiryById.erase(expiry);
                }
                return 0;
            }
        } catch (...) {
            g_pendingRequestIds.erase(pendingId);
            g_analysisAdmissions.erase(pendingId);
            throw;
        }
        g_pendingRequestIds.erase(pendingId);
        g_analysisAdmissions.erase(pendingId);
    }
    JsonWriter::reply(pendingId, false, nullptr, "服务器繁忙：输入队列已满");
    return -1;
} catch (...) {
    // Includes locking, the bounded input copy, admission, and error replies.
    return -1;
}

static void releaseRequestForPolledTerminal(const std::string& line) noexcept {
    try {
        const auto terminal = json::parse(line);
        if (!terminal.is_object() || !terminal.contains("id") ||
            !terminal.at("id").is_string() || !terminal.contains("success") ||
            !terminal.at("success").is_boolean()) return;
        const auto id = terminal.at("id").get<std::string>();
        std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
        if (g_activeWorkerId == id) {
            Subprocess::setTaskPaused(id, false);
            std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
            eraseCancelledTaskIdLocked(id);
            g_activeWorkerId.clear();
            return;
        }
        const auto request = g_auxRequestIds.find(id);
        if (request != g_auxRequestIds.end()) {
            std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
            eraseCancelledTaskIdLocked(id);
            g_auxRequestIds.erase(request);
        }
    } catch (...) {}
}

FFMPEGPP_API char* ffmpegpp_poll() try {
    std::string line = popOutput();
    if (line.empty()) return nullptr;
    // Release correlation/cancellation ownership before the terminal reply is
    // visible to the host, so consuming a reply makes its id reusable.
    releaseRequestForPolledTerminal(line);
    // strdup 分配的新内存由调用方负责释放（通过 ffmpegpp_free）
    char* result = strdup(line.c_str());
    if (!result) {
        // 内存分配失败时记录错误（避免静默失败）
        markOutputLost();
        slog("ffmpegpp_poll: strdup failed, line length=%zu", line.size());
    }
    return result;
} catch (...) {
    try { markOutputLost(); } catch (...) {}
    return nullptr;
}

FFMPEGPP_API void ffmpegpp_free(char* ptr) {
    if (ptr) free(ptr);
}

FFMPEGPP_API void ffmpegpp_shutdown() try {
    std::lock_guard<std::mutex> lifecycleLock(g_initMutex);
    if (!g_running.load()) return;

    slog("dll shutdown: starting");
    g_shutdownFlag.store(true);
    g_cancelFlag.store(true);
    // 挂起的子进程收不到「停止」信号；先清暂停标记，让 worker 的
    // runWithProgress 恢复并走正常终止路径，避免卸载时卡在 join 上。
    Subprocess::clearAllPaused();
    wakeInput();

    // 先等 probe/check_env/query_features 辅助线程退出，再停止输出与线程
    joinAuxThreads();
    clearPluginRoot();

    if (g_workerThread.joinable()) {
        g_workerThread.join();
    }

    stopCancelledTaskCleanup();
    {
        std::lock_guard<std::mutex> pendingLock(g_pendingMutex);
        for (const auto& id : g_pendingRequestIds)
            JsonWriter::reply(id, false, nullptr, "服务器已关闭，任务已取消");
        g_pendingRequestIds.clear();
        g_activeWorkerId.clear();
    }
    clearInputQueue();
    {
        std::lock_guard<std::mutex> cancelLock(g_cancelMutex);
        g_cancelledTaskIds.clear();
        g_cancelledTaskExpirations.clear();
        g_cancelledTaskExpiryById.clear();
    }
    g_running.store(false);
    slog("dll shutdown: done");
    slog_cleanup();
} catch (...) {
    // OS synchronization/allocation errors must not cross the C ABI.
}

} // extern "C"

#ifdef _WIN32
BOOL APIENTRY DllMain(HMODULE hModule, DWORD ul_reason_for_call, LPVOID lpReserved) {
    (void)hModule;
    (void)lpReserved;
    switch (ul_reason_for_call) {
    case DLL_PROCESS_ATTACH:
    case DLL_THREAD_ATTACH:
    case DLL_THREAD_DETACH:
        break;
    case DLL_PROCESS_DETACH:
        // lpReserved == nullptr 表示 FreeLibrary 显式卸载。宿主必须先在 DllMain
        // 之外调用 ffmpegpp_shutdown，再调用 FreeLibrary，确保工作线程已经结束。
        // 此处持有 loader lock，不能保证 join 活线程安全：线程退出也可能等待该锁，
        // 从而与卸载线程死锁。以下兜底不能替代宿主的显式 shutdown；detach 活线程
        // 同样会在库代码/静态对象被释放后造成 UAF。
        // lpReserved != nullptr 表示进程正在终止，避免再访问 C++ 静态对象或等待线程。
        if (lpReserved == nullptr && g_running.load()) {
            g_shutdownFlag.store(true);
            g_cancelFlag.store(true);
            wakeInput();                       // 唤醒阻塞在 popInput 的 worker
            if (g_workerThread.joinable()) g_workerThread.join();
            joinAuxThreads();                  // 回收仍在运行的辅助线程（与 shutdown 一致）
            stopCancelledTaskCleanup();
            g_running.store(false);
        }
        break;
    }
    return TRUE;
}
#else
__attribute__((destructor))
static void onUnload() {
    if (g_running.load()) {
        g_shutdownFlag.store(true);
        g_cancelFlag.store(true);
        wakeInput();
        joinAuxThreads();
        if (g_workerThread.joinable()) g_workerThread.join();
        stopCancelledTaskCleanup();
        g_running.store(false);
    }
}
#endif
