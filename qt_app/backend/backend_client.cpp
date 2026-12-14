#include "backend_client.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <sstream>
#include <utility>

#if defined(_WIN32)
#  define NOMINMAX
#  include <windows.h>
#else
#  include <dlfcn.h>
#  include <unistd.h>
#endif

namespace ffmpegpp::backend {
namespace {

struct JsonFields {
    std::optional<std::string> id;
    std::optional<std::string> type;
    std::optional<std::string> error;
};

JsonFields rootJsonFields(const std::string& wire) {
    try {
        // Validate the complete message before inspecting any routing fields.
        // find() here searches only the parsed root object, never nested data.
        const auto root = nlohmann::json::parse(wire);
        if (!root.is_object()) return {};
        const auto stringField = [&root](const char* key) -> std::optional<std::string> {
            const auto field = root.find(key);
            if (field == root.end() || !field->is_string()) return std::nullopt;
            return field->get<std::string>();
        };
        return {stringField("id"), stringField("type"), stringField("error")};
    } catch (const nlohmann::json::exception&) {
        // Includes syntax/Unicode errors and numeric overflow. An invalid wire
        // message must neither terminate the poller nor fulfill a pending ID.
        return {};
    }
}

BackendResult successResult(std::string id, std::string json) {
    return BackendResult{BackendResponse{std::move(id), std::move(json)}, std::nullopt};
}

BackendResult errorResult(BackendError error) {
    return BackendResult{std::nullopt, std::move(error)};
}

BackendFuture readyFuture(BackendResult result) {
    std::promise<BackendResult> promise;
    auto future = promise.get_future();
    promise.set_value(std::move(result));
    return future;
}

BackendError makeError(BackendErrorCode code, std::string message) {
    return BackendError{code, std::move(message)};
}

#if defined(_WIN32)
using LibraryHandle = HMODULE;
#else
using LibraryHandle = void*;
#endif

template <typename T>
T loadSymbol(LibraryHandle handle, const char* name) {
#if defined(_WIN32)
    return reinterpret_cast<T>(GetProcAddress(handle, name));
#else
    return reinterpret_cast<T>(dlsym(handle, name));
#endif
}

void closeLibrary(LibraryHandle handle) noexcept {
    if (!handle) return;
#if defined(_WIN32)
    FreeLibrary(handle);
#else
    dlclose(handle);
#endif
}

LibraryHandle openLibrary(const std::string& path) {
#if defined(_WIN32)
    return LoadLibraryA(path.c_str());
#else
    return dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
#endif
}

std::string nativeLoadError() {
#if defined(_WIN32)
    return "LoadLibrary failed";
#else
    if (const char* error = dlerror()) return error;
    return "dlopen failed";
#endif
}

std::string defaultLibraryPath() {
    if (const char* configured = std::getenv("FFMPEGPP_LIB"); configured && *configured) return configured;
#if defined(_WIN32)
    return "ffmpegpp.dll";
#elif defined(__APPLE__)
    return "libffmpegpp.dylib";
#else
    return "libffmpegpp.so";
#endif
}

} // namespace

const char* backendErrorCodeName(BackendErrorCode code) noexcept {
    switch (code) {
    case BackendErrorCode::transport_error: return "transport_error";
    case BackendErrorCode::timeout: return "timeout";
    case BackendErrorCode::request_rejected: return "request_rejected";
    case BackendErrorCode::backend_unavailable: return "backend_unavailable";
    case BackendErrorCode::shutdown: return "shutdown";
    case BackendErrorCode::invalid_response: return "invalid_response";
    case BackendErrorCode::duplicate_id: return "duplicate_id";
    }
    return "unknown";
}

struct CAbiBackend::Impl {
    using InitFn = int (*)();
    using RequestFn = int (*)(const char*);
    using PollFn = char* (*)();
    using FreeFn = void (*)(char*);
    using ShutdownFn = void (*)();

    struct PollBuffer {
        char* pointer = nullptr;
        FreeFn release = nullptr;
        PollBuffer(char* value, FreeFn deleter) : pointer(value), release(deleter) {}
        ~PollBuffer() { if (pointer && release) release(pointer); }
        PollBuffer(const PollBuffer&) = delete;
        PollBuffer& operator=(const PollBuffer&) = delete;
    };

    explicit Impl(std::string path, BackendTimeout timeout)
        : path_(std::move(path)), defaultTimeout_(timeout) {}

    ~Impl() { stopAndUnload(makeError(BackendErrorCode::shutdown, "backend destroyed")); }

    std::string path_;
    BackendTimeout defaultTimeout_;
    // lifecycleMutex_ owns path_, poller_ and the entire stop/join/open/start
    // transaction. Public request holds it through native submission so a request
    // cannot cross into a replacement session. The poller never takes this lock.
    // mutex_ owns state/pending; ffiMutex_ owns native calls/symbols. These two
    // inner locks are never held together, and neither is held while joining.
    mutable std::mutex lifecycleMutex_;
    mutable std::mutex mutex_;
    std::mutex ffiMutex_;
    std::condition_variable cv_;
    std::unordered_map<std::string, std::shared_ptr<std::promise<BackendResult>>> pending_;
    std::unordered_map<std::string, std::chrono::steady_clock::time_point> deadlines_;
    std::thread poller_;
    LibraryHandle library_ = nullptr;
    InitFn init_ = nullptr;
    RequestFn request_ = nullptr;
    PollFn poll_ = nullptr;
    FreeFn free_ = nullptr;
    ShutdownFn shutdown_ = nullptr;
    bool initialized_ = false;
    std::uint64_t sessionGeneration_ = 0;
    bool stop_ = false;

    void failAllLocked(const BackendError& error) {
        for (auto& [id, promise] : pending_) promise->set_value(errorResult(error));
        pending_.clear();
        deadlines_.clear();
    }

    bool openAndInit() {
        std::lock_guard ffiLock(ffiMutex_);
        std::vector<std::string> candidates{path_};
        if (path_.find('/') == std::string::npos && path_.find('\\') == std::string::npos) {
#if defined(__linux__)
            std::error_code error;
            const auto executable = std::filesystem::read_symlink("/proc/self/exe", error);
            if (!error) candidates.push_back((executable.parent_path() / path_).string());
#elif defined(_WIN32)
            char modulePath[MAX_PATH]{};
            const auto length = GetModuleFileNameA(nullptr, modulePath, MAX_PATH);
            if (length > 0 && length < MAX_PATH) candidates.push_back((std::filesystem::path(modulePath).parent_path() / path_).string());
#endif
            candidates.push_back((std::filesystem::current_path() / path_).string());
        }
        for (const auto& candidate : candidates) {
            library_ = openLibrary(candidate);
            if (library_) { path_ = candidate; break; }
        }
        if (!library_) return false;
        init_ = loadSymbol<InitFn>(library_, "ffmpegpp_init");
        request_ = loadSymbol<RequestFn>(library_, "ffmpegpp_request");
        poll_ = loadSymbol<PollFn>(library_, "ffmpegpp_poll");
        free_ = loadSymbol<FreeFn>(library_, "ffmpegpp_free");
        shutdown_ = loadSymbol<ShutdownFn>(library_, "ffmpegpp_shutdown");
        if (!init_ || !request_ || !poll_ || !free_ || !shutdown_ || init_() != 0) {
            if (shutdown_) shutdown_();
            closeLibrary(library_);
            library_ = nullptr;
            init_ = nullptr; request_ = nullptr; poll_ = nullptr; free_ = nullptr; shutdown_ = nullptr;
            return false;
        }
        return true;
    }

    bool init() {
        std::lock_guard lifecycleLock(lifecycleMutex_);
        stopAndUnloadLocked(makeError(BackendErrorCode::shutdown, "backend re-initialized"));
        if (!openAndInit()) return false;
        {
            std::lock_guard lock(mutex_);
            stop_ = false;
            initialized_ = true;
            ++sessionGeneration_;
        }
        poller_ = std::thread([this] { run(); });
        return true;
    }

    BackendFuture request(std::string json, BackendTimeout timeout) {
        std::lock_guard lifecycleLock(lifecycleMutex_);
        const auto id = rootJsonFields(json).id;
        if (!id || id->empty()) return readyFuture(errorResult(makeError(BackendErrorCode::invalid_response, "request has no id")));
        if (timeout.count() <= 0) timeout = defaultTimeout_;
        auto promise = std::make_shared<std::promise<BackendResult>>();
        auto future = promise->get_future();
        {
            std::lock_guard lock(mutex_);
            if (!initialized_ || stop_) {
                promise->set_value(errorResult(makeError(BackendErrorCode::backend_unavailable, "backend is not initialized")));
                return future;
            }
            if (pending_.contains(*id)) {
                promise->set_value(errorResult(makeError(BackendErrorCode::duplicate_id, "request id is already pending: " + *id)));
                return future;
            }
            pending_.emplace(*id, promise);
            deadlines_[*id] = std::chrono::steady_clock::now() + timeout;
        }
        int status = -1;
        {
            std::lock_guard ffiLock(ffiMutex_);
            if (request_) status = request_(json.c_str());
        }
        if (status != 0) {
            std::lock_guard lock(mutex_);
            const auto it = pending_.find(*id);
            if (it != pending_.end()) {
                it->second->set_value(errorResult(makeError(BackendErrorCode::request_rejected, "native backend rejected request")));
                pending_.erase(it);
                deadlines_.erase(*id);
            }
        }
        cv_.notify_one();
        return future;
    }

    void run() {
        for (;;) {
            {
                std::lock_guard lock(mutex_);
                if (stop_) return;
                const auto now = std::chrono::steady_clock::now();
                for (auto it = deadlines_.begin(); it != deadlines_.end();) {
                    if (it->second <= now) {
                        if (const auto pending = pending_.find(it->first); pending != pending_.end()) {
                            pending->second->set_value(errorResult(makeError(BackendErrorCode::timeout, "backend request timed out: " + it->first)));
                            pending_.erase(pending);
                        }
                        it = deadlines_.erase(it);
                    } else {
                        ++it;
                    }
                }
            }
            std::string line;
            {
                std::lock_guard ffiLock(ffiMutex_);
                PollBuffer buffer{poll_ ? poll_() : nullptr, free_};
                if (buffer.pointer) line = buffer.pointer;
            }
            if (!line.empty()) {
                handleLine(std::move(line));
            } else {
                std::unique_lock lock(mutex_);
                if (stop_) return;
                // The ABI has no notification handle. Bound idle polling while
                // keeping active replies responsive and waking for submissions.
                const auto interval = pending_.empty() ? std::chrono::milliseconds{50}
                                                       : std::chrono::milliseconds{5};
                auto wakeAt = std::chrono::steady_clock::now() + interval;
                for (const auto& [id, deadline] : deadlines_) wakeAt = (std::min)(wakeAt, deadline);
                cv_.wait_until(lock, wakeAt);
            }
        }
    }

    void handleLine(std::string line) {
        const auto fields = rootJsonFields(line);
        const auto& type = fields.type;
        if (type && *type == "transport_error") {
            handleTransportError(fields.error.value_or("backend transport error"));
            return;
        }
        if (type && (*type == "ready" || *type == "progress" || *type == "audit")) return;
        const auto& id = fields.id;
        if (!id) return;
        std::shared_ptr<std::promise<BackendResult>> promise;
        bool expired = false;
        {
            std::lock_guard lock(mutex_);
            const auto it = pending_.find(*id);
            if (it == pending_.end()) return;
            // The poll/parse can span the deadline even with a non-blocking ABI
            // (for example when this thread is descheduled). Check at dispatch.
            const auto deadline = deadlines_.find(*id);
            expired = deadline != deadlines_.end() && deadline->second <= std::chrono::steady_clock::now();
            promise = std::move(it->second);
            pending_.erase(it);
            deadlines_.erase(*id);
        }
        promise->set_value(expired
            ? errorResult(makeError(BackendErrorCode::timeout, "backend request timed out: " + *id))
            : successResult(*id, std::move(line)));
    }

    void handleTransportError(std::string message) {
        {
            std::lock_guard lock(mutex_);
            if (!initialized_) return;
            initialized_ = false;
            stop_ = true;
            failAllLocked(makeError(BackendErrorCode::transport_error, std::move(message)));
        }
        // This runs on the sole poller thread, so it must not try to join itself.
        std::lock_guard ffiLock(ffiMutex_);
        if (shutdown_) shutdown_();
        cv_.notify_all();
    }

    void stopAndUnload(const BackendError& reason) noexcept {
        std::lock_guard lifecycleLock(lifecycleMutex_);
        stopAndUnloadLocked(reason);
    }

    // Requires lifecycleMutex_; called only by public lifecycle calls/destruction.
    void stopAndUnloadLocked(const BackendError& reason) noexcept {
        std::thread oldPoller;
        {
            std::lock_guard lock(mutex_);
            stop_ = true;
            failAllLocked(reason);
            initialized_ = false;
            oldPoller = std::move(poller_);
        }
        cv_.notify_all();
        if (oldPoller.joinable()) oldPoller.join();
        std::lock_guard ffiLock(ffiMutex_);
        if (shutdown_) shutdown_();
        closeLibrary(library_);
        library_ = nullptr;
        init_ = nullptr; request_ = nullptr; poll_ = nullptr; free_ = nullptr; shutdown_ = nullptr;
    }
};

CAbiBackend::CAbiBackend(std::string libraryPath, BackendTimeout defaultTimeout)
    : impl_(std::make_unique<Impl>(libraryPath.empty() ? defaultLibraryPath() : std::move(libraryPath), defaultTimeout)) {}
CAbiBackend::~CAbiBackend() = default;
bool CAbiBackend::init() { return impl_->init(); }
BackendFuture CAbiBackend::request(std::string json, BackendTimeout timeout) { return impl_->request(std::move(json), timeout); }
void CAbiBackend::shutdown() noexcept { impl_->stopAndUnload(makeError(BackendErrorCode::shutdown, "backend shutdown")); }
bool CAbiBackend::isInitialized() const noexcept { std::lock_guard lock(impl_->mutex_); return impl_->initialized_; }
std::uint64_t CAbiBackend::sessionGeneration() const noexcept { std::lock_guard lock(impl_->mutex_); return impl_->sessionGeneration_; }
std::string CAbiBackend::libraryPath() const { std::lock_guard lock(impl_->lifecycleMutex_); return impl_->path_; }

FakeBackend::FakeBackend(BackendTimeout defaultTimeout) : defaultTimeout_(defaultTimeout) {}
FakeBackend::~FakeBackend() { shutdown(); }

bool FakeBackend::init() {
    std::lock_guard lifecycleLock(lifecycleMutex_);
    stopLocked();
    {
        std::lock_guard lock(mutex_);
        initialized_ = true;
        stop_ = false;
        ++generation_;
    }
    poller_ = std::thread([this] { run(); });
    return true;
}

BackendFuture FakeBackend::request(std::string json, BackendTimeout timeout) {
    const auto id = rootJsonFields(json).id;
    if (!id || id->empty()) return readyFuture(errorResult(makeError(BackendErrorCode::invalid_response, "request has no id")));
    if (timeout.count() <= 0) timeout = defaultTimeout_;
    auto promise = std::make_shared<std::promise<BackendResult>>();
    auto future = promise->get_future();
    {
        std::lock_guard lock(mutex_);
        if (!initialized_ || stop_) {
            promise->set_value(errorResult(makeError(BackendErrorCode::backend_unavailable, "fake backend is not initialized")));
            return future;
        }
        if (pending_.contains(*id)) {
            promise->set_value(errorResult(makeError(BackendErrorCode::duplicate_id, "request id is already pending: " + *id)));
            return future;
        }
        pending_.emplace(*id, promise);
        deadlines_[*id] = std::chrono::steady_clock::now() + timeout;
    }
    cv_.notify_one();
    return future;
}

void FakeBackend::enqueueResponse(std::string json, std::chrono::milliseconds delay) {
    std::lock_guard lock(mutex_);
    script_.push_back(ScriptedItem{ScriptedItem::Kind::response, std::move(json), {}, delay});
    cv_.notify_one();
}
void FakeBackend::enqueueTransportError(std::string message) {
    std::lock_guard lock(mutex_);
    script_.push_back(ScriptedItem{ScriptedItem::Kind::transport_error, {}, makeError(BackendErrorCode::transport_error, std::move(message)), {}});
    cv_.notify_one();
}
void FakeBackend::enqueueRequestRejection(std::string message) {
    std::lock_guard lock(mutex_);
    script_.push_back(ScriptedItem{ScriptedItem::Kind::request_error, {}, makeError(BackendErrorCode::request_rejected, std::move(message)), {}});
    cv_.notify_one();
}
void FakeBackend::failNextRequest(BackendError error) {
    std::lock_guard lock(mutex_);
    script_.push_back(ScriptedItem{ScriptedItem::Kind::request_error, {}, std::move(error), {}});
    cv_.notify_one();
}

void FakeBackend::failAllLocked(BackendError error) {
    for (auto& [id, promise] : pending_) promise->set_value(errorResult(error));
    pending_.clear();
    deadlines_.clear();
}

void FakeBackend::resetLocked() {
    script_.clear();
    pending_.clear();
    deadlines_.clear();
}

void FakeBackend::run() {
    for (;;) {
        ScriptedItem item;
        {
            std::unique_lock lock(mutex_);
            cv_.wait_for(lock, std::chrono::milliseconds{1}, [this] {
                return stop_ || (!script_.empty() && !pending_.empty());
            });
            if (stop_) return;
            const auto now = std::chrono::steady_clock::now();
            for (auto it = deadlines_.begin(); it != deadlines_.end();) {
                if (it->second <= now) {
                    if (const auto pending = pending_.find(it->first); pending != pending_.end()) {
                        pending->second->set_value(errorResult(makeError(BackendErrorCode::timeout, "fake backend request timed out: " + it->first)));
                        pending_.erase(pending);
                    }
                    it = deadlines_.erase(it);
                } else ++it;
            }
            if (script_.empty() || pending_.empty()) continue;
            item = std::move(script_.front());
            script_.pop_front();
            if (item.delay.count() > 0 && cv_.wait_for(lock, item.delay, [this] { return stop_; })) return;
            // A delayed scripted response can outlive its request deadline. Do
            // the expiry pass again after the delay, before dispatching it.
            const auto delayedNow = std::chrono::steady_clock::now();
            for (auto it = deadlines_.begin(); it != deadlines_.end();) {
                if (it->second <= delayedNow) {
                    if (const auto pending = pending_.find(it->first); pending != pending_.end()) {
                        pending->second->set_value(errorResult(makeError(BackendErrorCode::timeout, "fake backend request timed out: " + it->first)));
                        pending_.erase(pending);
                    }
                    it = deadlines_.erase(it);
                } else ++it;
            }
        }
        if (item.kind == ScriptedItem::Kind::transport_error) {
            std::lock_guard lock(mutex_);
            initialized_ = false;
            stop_ = true;
            failAllLocked(item.error);
            ++generation_;
            cv_.notify_all();
            return;
        }
        if (item.kind == ScriptedItem::Kind::request_error) {
            std::shared_ptr<std::promise<BackendResult>> promise;
            {
                std::lock_guard lock(mutex_);
                if (pending_.empty()) continue;
                const auto it = pending_.begin();
                promise = std::move(it->second);
                deadlines_.erase(it->first);
                pending_.erase(it);
            }
            promise->set_value(errorResult(std::move(item.error)));
            continue;
        }
        const auto fields = rootJsonFields(item.payload);
        const auto& type = fields.type;
        if (type && *type == "transport_error") {
            std::lock_guard lock(mutex_);
            initialized_ = false;
            stop_ = true;
            failAllLocked(makeError(BackendErrorCode::transport_error,
                                   fields.error.value_or("backend transport error")));
            ++generation_;
            cv_.notify_all();
            return;
        }
        if (type && (*type == "ready" || *type == "progress" || *type == "audit")) continue;
        const auto& id = fields.id;
        if (!id) continue;
        std::shared_ptr<std::promise<BackendResult>> promise;
        {
            std::lock_guard lock(mutex_);
            const auto it = pending_.find(*id);
            if (it == pending_.end()) continue;
            promise = std::move(it->second);
            pending_.erase(it);
            deadlines_.erase(*id);
        }
        promise->set_value(successResult(*id, std::move(item.payload)));
    }
}

void FakeBackend::shutdown() noexcept {
    std::lock_guard lifecycleLock(lifecycleMutex_);
    stopLocked();
}

void FakeBackend::stopLocked() noexcept {
    std::thread oldPoller;
    {
        std::lock_guard lock(mutex_);
        stop_ = true;
        initialized_ = false;
        failAllLocked(makeError(BackendErrorCode::shutdown, "fake backend shutdown"));
        resetLocked();
        oldPoller = std::move(poller_);
    }
    cv_.notify_all();
    if (oldPoller.joinable()) oldPoller.join();
}

bool FakeBackend::isInitialized() const noexcept {
    std::lock_guard lock(mutex_);
    return initialized_ && !stop_;
}

} // namespace ffmpegpp::backend
