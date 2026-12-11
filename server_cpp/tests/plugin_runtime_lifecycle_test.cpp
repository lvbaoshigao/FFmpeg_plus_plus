#include "plugin_runtime.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iostream>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

// This test links the runtime alone; FFmpeg capabilities are unrelated here.
namespace ffmpegpp {
nlohmann::json pluginFFmpegCapabilities() { return nlohmann::json::object(); }
nlohmann::json pluginAnalysisCapabilities() { return nullptr; }
}

namespace {
using Bytes = std::vector<std::uint8_t>;
using json = nlohmann::json;
namespace fs = std::filesystem;

void require(bool value, const std::string& message) {
    if (!value) throw std::runtime_error(message);
}
void u32(Bytes& out, std::uint32_t value) {
    do {
        const auto next = static_cast<std::uint8_t>(value & 0x7f);
        value >>= 7;
        out.push_back(static_cast<std::uint8_t>(next | (value ? 0x80 : 0)));
    } while (value);
}
void name(Bytes& out, const std::string& value) {
    u32(out, static_cast<std::uint32_t>(value.size()));
    out.insert(out.end(), value.begin(), value.end());
}
void section(Bytes& out, std::uint8_t id, const Bytes& data) {
    out.push_back(id); u32(out, static_cast<std::uint32_t>(data.size()));
    out.insert(out.end(), data.begin(), data.end());
}
void constant(Bytes& out, std::int32_t value) {
    out.push_back(0x41);
    bool more = true;
    while (more) {
        auto next = static_cast<std::uint8_t>(value & 0x7f);
        value >>= 7;
        more = !((value == 0 && !(next & 0x40)) || (value == -1 && (next & 0x40)));
        out.push_back(static_cast<std::uint8_t>(next | (more ? 0x80 : 0)));
    }
}
void hostCall(Bytes& out, std::uint32_t function, std::int32_t pointer, std::int32_t length) {
    constant(out, pointer); constant(out, length); out.push_back(0x10); u32(out, function);
}
void respond(Bytes& out, std::int32_t pointer = 0, std::int32_t length = 2) {
    hostCall(out, 1, pointer, length); out.push_back(0x1a);
}
Bytes module(Bytes instructions, std::string response = "{}", std::uint32_t initialPages = 1,
             std::uint32_t maxPages = 2, std::uint32_t dataOffset = 0) {
    Bytes out{0, 0x61, 0x73, 0x6d, 1, 0, 0, 0};
    section(out, 1, Bytes{2, 0x60, 2, 0x7f, 0x7f, 1, 0x7f, 0x60, 0, 0});
    Bytes imports{2};
    for (const auto* import : {"request_read", "response_write"}) {
        name(imports, "ffmpegpp"); name(imports, import); imports.push_back(0); u32(imports, 0);
    }
    section(out, 2, imports);
    section(out, 3, Bytes{1, 1});
    Bytes memory{1, 1}; u32(memory, initialPages); u32(memory, maxPages); section(out, 5, memory);
    Bytes exports{1}; name(exports, "Basic_info"); exports.push_back(0); u32(exports, 2); section(out, 7, exports);
    Bytes body{0}; body.insert(body.end(), instructions.begin(), instructions.end()); body.push_back(0x0b);
    Bytes code{1}; u32(code, static_cast<std::uint32_t>(body.size())); code.insert(code.end(), body.begin(), body.end());
    section(out, 10, code);
    if (!response.empty()) {
        Bytes data{1, 0}; constant(data, static_cast<std::int32_t>(dataOffset)); data.push_back(0x0b);
        name(data, response); section(out, 11, data);
    }
    return out;
}

struct Fixture {
    fs::path root;
    Fixture() {
        const auto seed = std::chrono::steady_clock::now().time_since_epoch().count();
        for (unsigned i = 0; i < 100; ++i) {
            auto candidate = fs::temp_directory_path() / ("ffmpegpp-plugin-test-" + std::to_string(seed) + "-" + std::to_string(i));
            std::error_code error;
            if (fs::create_directory(candidate, error)) { root = std::move(candidate); break; }
        }
        require(!root.empty(), "cannot create private plugin test directory");
        configure();
    }
    ~Fixture() { ffmpegpp::clearPluginRoot(); std::error_code error; fs::remove_all(root, error); }
    void configure() { ffmpegpp::configurePluginRoot({{"root", root.u8string()}}); }
    json params(const Bytes& bytes, const std::string& filename = "plugin.wasm") {
        const auto path = root / filename;
        std::ofstream file(path, std::ios::binary | std::ios::trunc);
        file.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
        file.close(); require(bool(file), "cannot write plugin fixture");
        return {{"module_path", path.u8string()}, {"entry", "Basic_info"}};
    }
};

void expectError(const json& params, const std::string& text, const std::string& stage,
                 const std::string& code = "runtime_failure", const std::function<bool()>& cancel = {}) {
    try { (void)ffmpegpp::invokePlugin(params, cancel); }
    catch (const ffmpegpp::PluginRuntimeError& error) {
        require(error.code == code, "wrong error code: " + error.code + " (" + error.what() + ")");
        require(error.stage == stage, "wrong error stage: " + error.stage + " (" + error.what() + ")");
        require(std::string(error.what()).find(text) != std::string::npos, "wrong failure: " + std::string(error.what()));
        return;
    }
    throw std::runtime_error("expected failure: " + text);
}

void lifecycleAndBounds(Fixture& fixture) {
    Bytes good; respond(good);
    const auto valid = fixture.params(module(good), "valid.wasm");
    json timing; require(ffmpegpp::invokePlugin(valid, {}, &timing) == json::object(), "normal response");
    require(timing.contains("queue_us") && timing.contains("setup_us") && timing.contains("guest_us"), "execution timing");

    expectError(fixture.params(module(Bytes{0xff})), "module validation failed", "runtime.setup");
    expectError(fixture.params(module(good, "{}", 1, 1, 65535)), "instantiation failed", "runtime.setup");
    expectError(fixture.params(module(Bytes{0x00})), "WASM trap:", "runtime.guest");
    expectError(fixture.params(module(Bytes{})), "produced no response", "runtime.response");
    expectError(fixture.params(module(good, "[}")), "parse error", "runtime.response");

    for (auto pointer : {std::int32_t(-1), std::int32_t(65535)}) {
        Bytes code; respond(code, pointer, 2);
        expectError(fixture.params(module(code)), "out of bounds memory access", "runtime.guest");
    }
    {
        Bytes code; hostCall(code, 0, 65535, 2); code.push_back(0x1a); respond(code);
        expectError(fixture.params(module(code)), "out of bounds memory access", "runtime.guest");
    }
    {
        // A too-small SDK request buffer is recoverable; a subsequent valid read succeeds.
        Bytes code; hostCall(code, 0, -1, 1); constant(code, -2); code.push_back(0x47);
        code.insert(code.end(), {0x04, 0x40, 0x00, 0x0b});
        hostCall(code, 0, 65534, 2); constant(code, 2); code.push_back(0x47);
        code.insert(code.end(), {0x04, 0x40, 0x00, 0x0b}); respond(code, 65534, 2);
        require(ffmpegpp::invokePlugin(fixture.params(module(code))) == json::object(), "request boundary/retry");
    }
    {
        Bytes code; respond(code); respond(code);
        expectError(fixture.params(module(code)), "response_write size/call quota exceeded", "runtime.response");
    }
    {
        Bytes code; respond(code, 0, 262145);
        expectError(fixture.params(module(code)), "response_write size/call quota exceeded", "runtime.response");
    }
    {
        Bytes code;
        for (unsigned i = 0; i < 17; ++i) { hostCall(code, 0, 0, 1); code.push_back(0x1a); }
        respond(code); expectError(fixture.params(module(code)), "request_read capacity/call quota exceeded", "runtime.response");
    }
    {
        // Grow to the declared limit, then verify the next growth is rejected.
        Bytes code; constant(code, 1); code.insert(code.end(), {0x40, 0, 0x1a});
        constant(code, 1); code.insert(code.end(), {0x40, 0}); constant(code, -1); code.push_back(0x47);
        code.insert(code.end(), {0x04, 0x40, 0x00, 0x0b});
        constant(code, 131070); constant(code, 0x7d7b); code.insert(code.end(), {0x3b, 1, 0}); respond(code, 131070, 2);
        require(ffmpegpp::invokePlugin(fixture.params(module(code))) == json::object(), "growth limit/FFI boundary");
    }
    {
        Bytes code; respond(code);
        expectError(fixture.params(module(code, "", 0, 0)), "out of bounds memory access", "runtime.guest");
    }
    {
        const std::string duplicate = R"({"host_request":{"method":"media.analyze","id":"a","id":"b"},"continuation":{}})";
        Bytes code; respond(code,0,static_cast<std::int32_t>(duplicate.size()));
        expectError(fixture.params(module(code,duplicate)),"invalid_host_request","runtime.response","invalid_host_request");
    }
    ffmpegpp::clearPluginRoot();
    expectError(valid, "root is not configured", "runtime.setup");
    fixture.configure();
    for (unsigned i = 0; i < 100; ++i) {
        require(ffmpegpp::invokePlugin(valid) == json::object(), "repeated invocation after failure");
    }
}

void timeoutAndCancellation(Fixture& fixture) {
    auto loop = fixture.params(module(Bytes{0x03, 0x40, 0x0c, 0, 0x0b}), "loop.wasm");
    // Leave the watchdog enough guest instructions to win over the fuel guard
    // when the instrumented interpreter and test threads run under contention.
    loop["limits"] = {{"fuel", 10000000}, {"time_ms", 5000}};
    auto fuel = loop; fuel["limits"] = {{"fuel", 100}};
    expectError(fuel, "instruction limit exceeded", "runtime.guest");
    auto timeout = loop; timeout["limits"] = {{"fuel", 10000000}, {"time_ms", 1}};
    expectError(timeout, "execution time limit exceeded", "runtime.guest", "timeout");

    // Worker-side setup checks return false; the watchdog observes cancellation.
    const auto worker = std::this_thread::get_id();
    std::atomic<bool> watchdogCalled{false};
    auto cancel = [&] {
        if (std::this_thread::get_id() == worker) return false;
        watchdogCalled.store(true); return true;
    };
    expectError(loop, "invocation cancelled", "runtime.guest", "cancelled", cancel);
    require(watchdogCalled.load(), "watchdog cancellation was exercised");
    expectError(loop, "invocation cancelled", "runtime.queue", "cancelled", [] { return true; });

    // Clear/reconfigure while a guest is live, then ensure teardown joins the watchdog.
    std::mutex mutex; std::condition_variable cv; bool entered = false, cleared = false;
    std::thread cleaner([&] {
        std::unique_lock<std::mutex> lock(mutex);
        cv.wait(lock, [&] { return entered; });
        ffmpegpp::clearPluginRoot();
        cleared = true; lock.unlock(); cv.notify_all();
    });
    auto clearAndCancel = [&] {
        if (std::this_thread::get_id() == worker) return false;
        std::unique_lock<std::mutex> lock(mutex); entered = true; cv.notify_all();
        cv.wait(lock, [&] { return cleared; }); return true;
    };
    try { expectError(loop, "invocation cancelled", "runtime.guest", "cancelled", clearAndCancel); }
    catch (...) {
        { std::lock_guard<std::mutex> lock(mutex); entered = true; } cv.notify_all();
        cleaner.join(); throw;
    }
    cleaner.join(); fixture.configure();
    Bytes good; respond(good);
    const auto valid = fixture.params(module(good), "recovered.wasm");
    require(ffmpegpp::invokePlugin(valid) == json::object(), "recovery after cancellation/root reset");

    std::atomic<unsigned> completed{0}; std::exception_ptr errors[2]; std::thread workers[2];
    for (unsigned i = 0; i < 2; ++i) workers[i] = std::thread([&, i] {
        try {
            for (unsigned count = 0; count < 25; ++count) {
                require(ffmpegpp::invokePlugin(valid) == json::object(), "parallel invocation"); ++completed;
            }
        } catch (...) { errors[i] = std::current_exception(); }
    });
    for (auto& thread : workers) thread.join();
    for (const auto& error : errors) if (error) std::rethrow_exception(error);
    require(completed.load() == 50, "all serialized parallel invocations completed");
}
}

int main() {
    try {
        Fixture fixture;
        lifecycleAndBounds(fixture);
        timeoutAndCancellation(fixture);
        std::cout << "plugin runtime lifecycle/bounds regressions passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n'; return 1;
    }
}
