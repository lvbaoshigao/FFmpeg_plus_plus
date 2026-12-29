#pragma once

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <future>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace ffmpegpp::backend {

enum class BackendErrorCode {
    transport_error,
    timeout,
    request_rejected,
    backend_unavailable,
    shutdown,
    invalid_response,
    duplicate_id,
};

struct BackendError {
    BackendErrorCode code = BackendErrorCode::backend_unavailable;
    std::string message;

    [[nodiscard]] bool operator==(const BackendError& other) const noexcept {
        return code == other.code && message == other.message;
    }
};

[[nodiscard]] const char* backendErrorCodeName(BackendErrorCode code) noexcept;

struct BackendResponse {
    std::string id;
    std::string json;
};

struct BackendResult {
    std::optional<BackendResponse> response;
    std::optional<BackendError> error;

    [[nodiscard]] bool ok() const noexcept { return response.has_value() && !error.has_value(); }
    [[nodiscard]] explicit operator bool() const noexcept { return ok(); }
    [[nodiscard]] const BackendResponse* value() const noexcept { return response ? &*response : nullptr; }
    [[nodiscard]] const BackendError* failure() const noexcept { return error ? &*error : nullptr; }
};

using BackendFuture = std::future<BackendResult>;
using BackendTimeout = std::chrono::milliseconds;
inline constexpr BackendTimeout kDefaultBackendTimeout{30'000};

enum class DiagnosticLevel { trace, info, warning, error };
struct BackendDiagnostic {
    std::uint64_t sequence = 0;
    std::chrono::system_clock::time_point timestamp;
    DiagnosticLevel level = DiagnosticLevel::info;
    std::string message;
};

class BackendClient {
public:
    virtual ~BackendClient() = default;

    // Starts a transport. Calling init again is a recovery operation: pending
    // requests are failed and the native session is rebuilt.
    virtual bool init() = 0;
    virtual BackendFuture request(std::string json,
                                  BackendTimeout timeout = kDefaultBackendTimeout) = 0;
    virtual void shutdown() noexcept = 0;
};

class CAbiBackend final : public BackendClient {
public:
    explicit CAbiBackend(std::string libraryPath = {},
                         BackendTimeout defaultTimeout = kDefaultBackendTimeout);
    ~CAbiBackend() override;

    CAbiBackend(const CAbiBackend&) = delete;
    CAbiBackend& operator=(const CAbiBackend&) = delete;

    bool init() override;
    BackendFuture request(std::string json,
                          BackendTimeout timeout = kDefaultBackendTimeout) override;
    void shutdown() noexcept override;

    [[nodiscard]] bool isInitialized() const noexcept;
    // Changes after each successful init so runtime configuration can be replayed
    // after recovery without changing the native C ABI.
    [[nodiscard]] std::uint64_t sessionGeneration() const noexcept;
    [[nodiscard]] std::string libraryPath() const;
    // A bounded, thread-safe stream of lifecycle and request metadata. Request
    // bodies, response bodies, native IDs, credentials and paths are excluded.
    [[nodiscard]] std::vector<BackendDiagnostic> diagnosticsAfter(std::uint64_t& cursor) const;

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

// A deterministic transport used by Qt and unit tests. Responses are consumed
// in FIFO order by the single dispatcher thread and are still matched by ID.
class FakeBackend final : public BackendClient {
public:
    explicit FakeBackend(BackendTimeout defaultTimeout = kDefaultBackendTimeout);
    ~FakeBackend() override;

    FakeBackend(const FakeBackend&) = delete;
    FakeBackend& operator=(const FakeBackend&) = delete;

    bool init() override;
    BackendFuture request(std::string json,
                          BackendTimeout timeout = kDefaultBackendTimeout) override;
    void shutdown() noexcept override;

    void enqueueResponse(std::string json,
                         std::chrono::milliseconds delay = std::chrono::milliseconds{0});
    void enqueueTransportError(std::string message = "backend transport error");
    void enqueueRequestRejection(std::string message = "request rejected");
    void failNextRequest(BackendError error);
    [[nodiscard]] bool isInitialized() const noexcept;

private:
    struct ScriptedItem {
        enum class Kind { response, transport_error, request_error };
        Kind kind = Kind::response;
        std::string payload;
        BackendError error;
        std::chrono::milliseconds delay{0};
    };

    BackendTimeout defaultTimeout_;
    // Serializes stop/join/start and owns poller_; run() only takes mutex_.
    std::mutex lifecycleMutex_;
    mutable std::mutex mutex_;
    std::condition_variable cv_;
    std::deque<ScriptedItem> script_;
    std::unordered_map<std::string, std::shared_ptr<std::promise<BackendResult>>> pending_;
    std::unordered_map<std::string, std::chrono::steady_clock::time_point> deadlines_;
    std::thread poller_;
    bool initialized_ = false;
    bool stop_ = false;
    std::uint64_t generation_ = 0;

    // Requires lifecycleMutex_; releases mutex_ before joining.
    void stopLocked() noexcept;
    void run();
    void failAllLocked(BackendError error);
    void resetLocked();
};

using NativeBackend = CAbiBackend;
using DynamicBackend = CAbiBackend;

} // namespace ffmpegpp::backend
