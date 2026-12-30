#include "backend_client.h"
#ifdef FFMPEGPP_TEST_ABI_PATH
#include "test_c_abi.h"
#endif

#include <atomic>
#include <barrier>
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

using namespace std::chrono_literals;
using ffmpegpp::backend::BackendErrorCode;
using ffmpegpp::backend::BackendResult;
using ffmpegpp::backend::FakeBackend;

namespace {
int failures = 0;
void check(bool condition, const std::string& message) {
    if (!condition) { std::cerr << "FAIL: " << message << '\n'; ++failures; }
}
BackendResult wait(std::future<BackendResult>& future, std::string_view context,
                   std::chrono::milliseconds timeout = 5s) {
    if (future.wait_for(timeout) != std::future_status::ready) {
        check(false, std::string(context) + ": future did not complete within " + std::to_string(timeout.count()) + "ms");
        std::exit(1); // Do not turn a failed bounded wait into an unbounded get().
    }
    return future.get();
}
std::string request(std::string id) {
    return "{\"id\":\"" + std::move(id) + "\",\"action\":\"ping\"}";
}

// Run identical raw wire messages through Fake and a dynamically loaded C ABI.
// Each check compares the original response bytes, not a reserialized object.
template <class Backend, class Enqueue>
void rootJsonContract(Backend& backend, Enqueue enqueue, const std::string& label) {
    auto start = [&] { check(backend.init(), label + ": init JSON case"); };
    auto expect = [&](auto& future, const std::string& id, const std::string& wire, const std::string& name) {
        const auto result = wait(future, label + ": " + name);
        check(result.ok() && result.value()->id == id && result.value()->json == wire,
              label + ": " + name);
    };
    start();
    auto params = backend.request(R"({"params":{"id":"nested-request"},"id":"root-request","action":"ping"})", 200ms);
    auto duplicate = backend.request(request("root-request"), 200ms);
    auto duplicateResult = wait(duplicate, label + ": root request duplicate");
    check(duplicateResult.failure() && duplicateResult.failure()->code == BackendErrorCode::duplicate_id,
          label + ": params.id before root id registers root duplicate");
    const std::string paramsWire = R"({"id":"root-request","success":true})";
    enqueue(paramsWire);
    expect(params, "root-request", paramsWire, "params.id before root id matches root response");

    start();
    auto nodes = backend.request(request("catalog"), 200ms);
    auto collision = backend.request(request("audio_gain"), 200ms);
    // JsonWriter::send orders data before id in the real plugin Node_info reply.
    const std::string nodeWire = R"({"data":{"nodes":[{"id":"audio_gain","fields":[{"type":"number"}]}]},"execution":{"guest_us":42},"id":"catalog","success":true})";
    enqueue(nodeWire);
    expect(nodes, "catalog", nodeWire, "Node_info shape routes root id despite another pending nested id");
    const std::string collisionWire = R"({"id":"audio_gain","success":true})";
    enqueue(collisionWire);
    expect(collision, "audio_gain", collisionWire, "nested pending id remains available for its own response");

    for (const std::string type : {"ready", "progress", "audit", "transport_error"}) {
        start();
        auto future = backend.request(request("nested-type"), 200ms);
        const auto wire = "{\"data\":{\"type\":\"" + type + "\",\"error\":\"nested error\"},\"id\":\"nested-type\",\"success\":true}";
        enqueue(wire);
        expect(future, "nested-type", wire, "nested type=" + type + " has no event meaning");
        check(backend.isInitialized(), label + ": nested event keeps session open");
    }

    const std::vector<std::string> ignored = {
        R"({"data":{"id":"victim"}})",
        R"({"data":[{"id":"victim"}],"id":null})",
        R"({"data":{"id":"victim"},"id":7})",
        R"({"data":{"id":"victim"},"id":{}})",
        R"({"data":{"id":"victim"},"id":[]})",
        R"([{"id":"victim","type":"transport_error"}])",
        R"("id\":\"victim")",
        R"({"note":"\"id\":\"victim\",\"type\":\"transport_error\""})",
        R"({"id":"victim")",
        R"({"id":"victim","type":"transport_error",})",
        R"({"id":"victim"} trailing)",
        R"({"id":"victim","x":1e9999})",
        R"({"id":"victim","x":"\uD800"})",
        R"({"id":"victim","x":"\q"})",
        "null", "true", "42"
    };
    for (const auto& bad : ignored) {
        start();
        auto future = backend.request(request("victim"), 200ms);
        enqueue(bad);
        const std::string good = R"({"id":"victim","success":true})";
        enqueue(good);
        expect(future, "victim", good, "ignore invalid/unassociated wire: " + bad);
        check(backend.isInitialized(), label + ": invalid wire keeps poller alive");
    }

    for (const auto& bad : std::vector<std::string>{
             R"({"params":{"id":"hidden"}})", R"({"id":null,"params":{"id":"hidden"}})",
             R"([{"id":"hidden"}])", R"({"id":"hidden")", R"({"id":"hidden"} trailing)",
             R"({"id":""})", R"({"id":7})", R"({"id":"hidden","x":1e9999})"}) {
        start();
        auto future = backend.request(bad, 50ms);
        const auto result = wait(future, label + ": reject invalid request " + bad);
        check(result.failure() && result.failure()->code == BackendErrorCode::invalid_response,
              label + ": reject request without valid root string id: " + bad);
    }

    start();
    const std::string decoded = "关联-😀-\"/\n";
    auto escaped = backend.request(R"({"params":{"id":"decoy"},"\u0069d":"\u5173\u8054-\ud83d\ude00-\"\/\n"})", 200ms);
    const std::string escapedWire = R"({"id":"关联-😀-\"/\n","success":true})";
    enqueue(escapedWire);
    expect(escaped, decoded, escapedWire, "Unicode/surrogate pairs/escaped key and value associate by decoded id");

    start();
    auto escapedResponse = backend.request(request("关联-😀"), 200ms);
    const std::string unicodeWire = R"({"data":{"id":"decoy"},"\u0069d":"\u5173\u8054-\ud83d\ude00","success":true})";
    enqueue(unicodeWire);
    expect(escapedResponse, "关联-😀", unicodeWire, "escaped response key and Unicode id match literal request");

    for (const std::string type : {"ready", "progress", "audit"}) {
        start();
        auto event = backend.request(request("event"), 200ms);
        enqueue("{\"id\":\"event\",\"type\":\"" + type + "\"}");
        const std::string good = R"({"id":"event","success":true})";
        enqueue(good);
        expect(event, "event", good, "root event=" + type + " does not complete request");
    }
    for (const std::string typeValue : {"7", "null", "{}", "[]"}) {
        start();
        auto future = backend.request(request("typed"), 200ms);
        const auto wire = "{\"data\":{\"type\":\"transport_error\"},\"type\":" + typeValue + ",\"id\":\"typed\"}";
        enqueue(wire);
        expect(future, "typed", wire, "nonstring root type does not use nested event type");
    }
    for (const auto& [wire, message] : std::vector<std::pair<std::string, std::string>>{
             {R"({"data":{"error":"wrong"},"\u0074ype":"transport_error","\u0065rror":"断开\u0021"})", "断开!"},
             {R"({"data":{"error":"wrong"},"type":"transport_error"})", "backend transport error"},
             {R"({"data":{"error":"wrong"},"type":"transport_error","error":7})", "backend transport error"}}) {
        start();
        auto first = backend.request(request("lost-a"), 200ms);
        auto second = backend.request(request("lost-b"), 200ms);
        enqueue(wire);
        for (auto* future : {&first, &second}) {
            const auto result = wait(*future, label + ": root transport error " + wire);
            check(result.failure() && result.failure()->code == BackendErrorCode::transport_error &&
                  result.failure()->message == message, label + ": root transport error fails all using root error only");
        }
        check(!backend.isInitialized(), label + ": root transport error closes admission");
    }
    start();
    auto recovered = backend.request(request("json-recovery"), 200ms);
    const std::string recoveryWire = R"({"id":"json-recovery","success":true})";
    enqueue(recoveryWire);
    expect(recovered, "json-recovery", recoveryWire, "re-init recovers after root transport errors");
    backend.shutdown();
}

// Public calls share a live object; its destruction occurs only after all callers join.
template <class Backend>
void concurrentLifecycle(Backend& backend) {
    std::barrier start(5);
    std::atomic<int> initFailures{0};
    std::atomic<bool> observersDone{false};
    std::vector<std::future<BackendResult>> pending;
    std::thread observer([&] {
        start.arrive_and_wait();
        while (!observersDone.load()) {
            (void)backend.isInitialized();
            if constexpr (requires { backend.libraryPath(); }) (void)backend.libraryPath();
            std::this_thread::yield();
        }
    });
    std::thread requester([&] {
        start.arrive_and_wait();
        for (int i = 0; i < 200; ++i)
            pending.push_back(backend.request(request("lifecycle-" + std::to_string(i)), 100ms));
    });
    auto restart = [&] {
        start.arrive_and_wait();
        for (int i = 0; i < 40; ++i) {
            if (!backend.init()) ++initFailures;
            std::this_thread::yield();
            backend.shutdown();
        }
    };
    std::thread first(restart);
    std::thread second(restart);
    start.arrive_and_wait();
    first.join();
    second.join();
    requester.join();
    observersDone = true;
    observer.join();
    backend.shutdown();
    check(initFailures == 0, "concurrent init succeeded");
    check(!backend.isInitialized(), "final shutdown is consistent");
    for (auto& future : pending) {
        const auto result = wait(future, "concurrent lifecycle request termination");
        check(result.ok() || (result.failure() &&
              (result.failure()->code == BackendErrorCode::shutdown ||
               result.failure()->code == BackendErrorCode::backend_unavailable ||
               result.failure()->code == BackendErrorCode::timeout)),
              "concurrent request terminates with success or lifecycle error");
    }
    check(backend.init(), "re-init after concurrent shutdown");
    if constexpr (requires { backend.enqueueResponse(std::string{}); })
        backend.enqueueResponse(R"({"id":"after-race","success":true})");
    auto recovered = backend.request(request("after-race"), 2s);
    check(wait(recovered, "concurrent lifecycle recovery").ok(), "request succeeds after concurrent recovery");
    backend.shutdown();
}

#ifdef FFMPEGPP_TEST_ABI_PATH
void controlledCAbiIdlePolling() {
    ffmpegpp::backend::CAbiBackend backend(FFMPEGPP_TEST_ABI_PATH);
    check(backend.init(), "idle polling C ABI init");
    const auto before = testAbiPollCallCount();
    const auto started = std::chrono::steady_clock::now();
    std::this_thread::sleep_for(120ms);
    const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - started);
    const auto idlePolls = testAbiPollCallCount() - before;
    std::cout << "C ABI idle polls in " << elapsed.count() << "ms: " << idlePolls << '\n';
    check(idlePolls <= elapsed.count() / 10 + 3, "idle backend does not poll every millisecond");
    // Submission must wake an idle dispatcher and deadlines must still apply.
    auto active = backend.request(request("wake-idle"), 200ms);
    testAbiEnqueue(R"({"id":"wake-idle","success":true})");
    check(wait(active, "C ABI idle wake").ok(), "request wakes idle C ABI dispatcher");
    auto timedOut = backend.request(request("idle-short-timeout"), 10ms);
    const auto result = wait(timedOut, "C ABI short idle deadline");
    check(result.failure() && result.failure()->code == BackendErrorCode::timeout,
          "short deadline still expires with bounded polling");
    backend.shutdown();
}

void controlledCAbiDeadline() {
    ffmpegpp::backend::CAbiBackend backend(FFMPEGPP_TEST_ABI_PATH);
    check(backend.init(), "deadline C ABI init");
    auto late = backend.request(request("late-poll"), 250ms);
    testAbiHoldPoll();
    check(testAbiWaitForPoll(2000), "late response poll reaches controlled gate");
    testAbiEnqueue(R"({"id":"late-poll","success":true})");
    // Hold the poll across the deadline, including scheduler/FFI delays.
    // A valid reply arriving after expiry must still terminate as timeout.
    check(late.wait_for(300ms) == std::future_status::timeout, "controlled gate spans request deadline");
    testAbiReleasePoll();
    const auto result = wait(late, "C ABI deadline-spanning poll");
    check(result.failure() && result.failure()->code == BackendErrorCode::timeout,
          "C ABI response returned after deadline is not successful");
    auto recovered = backend.request(request("after-late-poll"), 1s);
    testAbiEnqueue(R"({"id":"after-late-poll","success":true})");
    check(wait(recovered, "C ABI recovery after late poll").ok(), "late response does not stop subsequent requests");
    backend.shutdown();
}

void controlledCAbiDiagnostics() {
    using ffmpegpp::backend::CAbiBackend;
    CAbiBackend backend(FFMPEGPP_TEST_ABI_PATH);
    check(backend.init(), "diagnostic fixture init");
    auto future = backend.request(R"({"id":"private-request-id","action":"private-action","params":{"token":"private-secret"}})", 1s);
    testAbiEnqueue(R"({"id":"private-request-id","success":true})");
    check(wait(future, "diagnostic fixture request").ok(), "diagnostic request completes");
    std::uint64_t cursor = 0;
    const auto entries = backend.diagnosticsAfter(cursor);
    bool metadata = false;
    for (const auto& entry : entries) {
        check(entry.message.find("private-") == std::string::npos, "diagnostics exclude request data and unknown action values");
        metadata |= entry.message.find("action=other") != std::string::npos && entry.message.find("bytes=") != std::string::npos;
    }
    check(metadata, "diagnostics include safe request action and byte metadata");
    for (int i = 0; i < 600; ++i) {
        auto invalid = backend.request("{}");
        check(!wait(invalid, "diagnostic bounded stream").ok(), "invalid request rejected");
    }
    backend.shutdown();
    cursor = 0;
    check(backend.diagnosticsAfter(cursor).size() == 512, "diagnostic stream is bounded");
    check(backend.diagnosticsAfter(cursor).empty(), "diagnostic cursor prevents duplicate entries");
}

void controlledCAbiLifecycle() {
    using ffmpegpp::backend::CAbiBackend;
    CAbiBackend backend(FFMPEGPP_TEST_ABI_PATH);
    check(backend.init(), "controlled C ABI init");
    auto first = backend.request(request("held-first"), 5s);
    auto second = backend.request(request("held-second"), 5s);
    testAbiHoldPoll();
    check(testAbiWaitForPoll(2000), "old poller reached controlled gate");
    auto stopping = std::async(std::launch::async, [&] { backend.shutdown(); });
    const auto deadline = std::chrono::steady_clock::now() + 2s;
    while (backend.isInitialized() && std::chrono::steady_clock::now() < deadline)
        std::this_thread::yield();
    check(!backend.isInitialized(), "shutdown closes admission before joining");
    auto restarting = std::async(std::launch::async, [&] { return backend.init(); });
    check(stopping.wait_for(20ms) == std::future_status::timeout, "shutdown waits for gated poller");
    check(restarting.wait_for(20ms) == std::future_status::timeout, "init waits for preceding shutdown transaction");
    check(testAbiIsRunning(), "native session stays loaded while poller is gated");
    testAbiReleasePoll();
    check(stopping.wait_for(2s) == std::future_status::ready, "shutdown joins after poll releases");
    stopping.get();
    check(restarting.wait_for(2s) == std::future_status::ready, "restart finishes after old poller joins");
    check(restarting.get(), "controlled restart succeeds");
    auto resultA = wait(first, "C ABI shutdown first pending request");
    auto resultB = wait(second, "C ABI shutdown second pending request");
    check(resultA.failure() && resultA.failure()->code == BackendErrorCode::shutdown, "shutdown terminates first pending C ABI future");
    check(resultB.failure() && resultB.failure()->code == BackendErrorCode::shutdown, "shutdown terminates all pending C ABI futures");

    auto outOfOrderA = backend.request(request("order-a"), 1s);
    auto outOfOrderB = backend.request(request("order-b"), 1s);
    auto duplicate = backend.request(request("order-a"), 1s);
    testAbiEnqueue(R"({"id":"order-b","success":true})");
    testAbiEnqueue(R"({"id":"order-a","success":true})");
    const auto duplicateResult = wait(duplicate, "C ABI duplicate request");
    check(duplicateResult.failure() && duplicateResult.failure()->code == BackendErrorCode::duplicate_id, "C ABI duplicate ID rejected");
    check(wait(outOfOrderB, "C ABI out-of-order B").ok() && wait(outOfOrderA, "C ABI out-of-order A").ok(), "C ABI out of order dispatch preserved");
    auto timedOut = backend.request(request("controlled-timeout"), 20ms);
    const auto timeoutResult = wait(timedOut, "C ABI no-response timeout");
    check(timeoutResult.failure() && timeoutResult.failure()->code == BackendErrorCode::timeout, "C ABI request timeout preserved");
    check(testAbiPollerCount() == 1, "one poller in replacement session");
    check(testAbiPollAfterShutdown() == 0, "no polls reach a shut down native session");

    auto transportA = backend.request(request("transport-a"), 1s);
    auto transportB = backend.request(request("transport-b"), 1s);
    testAbiEnqueue(R"({"type":"transport_error","error":"controlled disconnect"})");
    resultA = wait(transportA, "C ABI transport failure A");
    resultB = wait(transportB, "C ABI transport failure B");
    check(resultA.failure() && resultA.failure()->code == BackendErrorCode::transport_error, "C ABI transport error fails first pending future");
    check(resultB.failure() && resultB.failure()->code == BackendErrorCode::transport_error, "C ABI transport error fails all pending futures");
    check(!backend.isInitialized(), "C ABI transport failure closes admission");
    check(backend.init(), "C ABI re-init after transport error joins old poller");
    auto recovered = backend.request(request("transport-recovered"), 1s);
    testAbiEnqueue(R"({"id":"transport-recovered","success":true})");
    check(wait(recovered, "C ABI transport recovery").ok(), "C ABI recovery request succeeds");
    backend.shutdown();
    check(!backend.isInitialized() && !testAbiIsRunning(), "final shutdown closes client and native session");
    check(testAbiPollAfterShutdown() == 0, "final shutdown joins before closing native session");

    std::future<BackendResult> abandoned;
    {
        CAbiBackend scoped(FFMPEGPP_TEST_ABI_PATH);
        check(scoped.init(), "destructor test C ABI init");
        abandoned = scoped.request(request("destroy-pending"), 5s);
    }
    const auto destroyedResult = wait(abandoned, "C ABI destruction with pending request");
    check(destroyedResult.failure() && destroyedResult.failure()->code == BackendErrorCode::shutdown, "destruction joins and terminates pending C ABI future");
    check(!testAbiIsRunning(), "destruction shuts down native session");
}
#endif
}

int main() {
    FakeBackend backend(50ms);
    check(backend.init(), "fake backend init");

    auto first = backend.request(request("first"));
    auto second = backend.request(request("second"));
    // Submit both requests before delivering responses. A fast dispatcher can
    // otherwise consume the second response before that ID has been registered.
    backend.enqueueResponse(R"({"id":"second","success":true})");
    backend.enqueueResponse(R"({"id":"first","success":true})");
    const auto secondResult = wait(second, "Fake out-of-order second");
    const auto firstResult = wait(first, "Fake out-of-order first");
    check(secondResult.ok() && secondResult.value()->id == "second", "responses dispatch by id");
    check(firstResult.ok() && firstResult.value()->id == "first", "responses dispatch out of order");

    auto duplicate = backend.request(request("duplicate"), 500ms);
    auto duplicateAgain = backend.request(request("duplicate"), 500ms);
    backend.enqueueResponse(R"({"id":"duplicate","success":true})");
    check(wait(duplicateAgain, "Fake duplicate request").failure()->code == BackendErrorCode::duplicate_id, "duplicate id rejected");
    check(wait(duplicate, "Fake original request survives duplicate").ok(), "original duplicate id request remains valid");

    auto timedOut = backend.request(request("timeout"), 20ms);
    check(wait(timedOut, "Fake no-response timeout", 1s).failure()->code == BackendErrorCode::timeout, "request timeout");
    backend.enqueueResponse(R"({"id":"slow","success":true})", 100ms);
    auto delayedTimeout = backend.request(request("slow"), 20ms);
    check(wait(delayedTimeout, "Fake delayed response timeout", 1s).failure()->code == BackendErrorCode::timeout, "delayed response timeout");

    auto transportA = backend.request(request("transport-a"), 1s);
    auto transportB = backend.request(request("transport-b"), 1s);
    backend.enqueueTransportError("socket lost");
    const auto transportResultA = wait(transportA, "Fake transport failure A");
    const auto transportResultB = wait(transportB, "Fake transport failure B");
    check(transportResultA.failure()->code == BackendErrorCode::transport_error, "transport error fails first waiter");
    check(transportResultB.failure()->code == BackendErrorCode::transport_error, "transport error fails all waiters");
    check(!backend.isInitialized(), "transport error enters shutdown state");

    check(backend.init(), "re-init after transport error");
    backend.enqueueResponse(R"({"id":"recovered","success":true})");
    auto recovered = backend.request(request("recovered"));
    check(wait(recovered, "Fake transport recovery").ok(), "re-init clears state and recovers");

    std::vector<std::future<BackendResult>> futures;
    futures.reserve(100);
    for (int i = 0; i < 100; ++i) {
        const auto id = "parallel-" + std::to_string(i);
        backend.enqueueResponse("{\"id\":\"" + id + "\",\"success\":true}");
    }
    for (int i = 0; i < 100; ++i) futures.push_back(backend.request(request("parallel-" + std::to_string(i)), 2s));
    // wait() consumes each future through get(), so the handles must remain mutable.
    for (auto& future : futures) check(wait(future, "Fake 100 concurrent requests").ok(), "100 concurrent request completed");

    auto invalid = backend.request("{\"action\":\"ping\"}");
    check(wait(invalid, "Fake request without id").failure()->code == BackendErrorCode::invalid_response, "missing id rejected");
    backend.shutdown();

    if (const char* library = std::getenv("FFMPEGPP_LIB"); library && *library) {
        ffmpegpp::backend::CAbiBackend native(library, 2s);
        check(native.init(), "native C ABI backend init");
        if (native.isInitialized()) {
            auto nativePing = native.request(request("native-ping"), 2s);
            const auto nativeResult = wait(nativePing, "native backend ping");
            check(nativeResult.ok() && nativeResult.value()->id == "native-ping", "native C ABI id dispatch");
        }
        native.shutdown();
        concurrentLifecycle(native);
    }
    auto unavailable = backend.request(request("after-shutdown"));
    check(wait(unavailable, "Fake request after shutdown").failure()->code == BackendErrorCode::backend_unavailable, "shutdown rejects request");

    concurrentLifecycle(backend);
    rootJsonContract(backend, [&](const std::string& wire) { backend.enqueueResponse(wire); }, "Fake");
#ifdef FFMPEGPP_TEST_ABI_PATH
    controlledCAbiDiagnostics();
    controlledCAbiIdlePolling();
    controlledCAbiDeadline();
    controlledCAbiLifecycle();
    ffmpegpp::backend::CAbiBackend controlledJson(FFMPEGPP_TEST_ABI_PATH);
    rootJsonContract(controlledJson, [](const std::string& wire) { testAbiEnqueue(wire.c_str()); }, "CAbi");
#endif

    if (failures != 0) std::cerr << failures << " backend checks failed\n";
    return failures == 0 ? 0 : 1;
}
