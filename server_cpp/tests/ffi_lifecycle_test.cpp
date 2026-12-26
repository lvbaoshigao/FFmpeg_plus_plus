#include "ffmpegpp_exports.h"
#include "nlohmann/json.hpp"

#include <chrono>
#include <iostream>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

using json = nlohmann::json;

static void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

static json poll() {
    std::unique_ptr<char, decltype(&ffmpegpp_free)> line(ffmpegpp_poll(), ffmpegpp_free);
    return line ? json::parse(line.get()) : json();
}

static json response(const std::string& id) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(10);
    do {
        const auto value = poll();
        if (!value.is_null()) {
            require(value.value("type", "") != "transport_error", "response lost");
            if (value.value("id", "") == id) return value;
        }
        std::this_thread::yield();
    } while (std::chrono::steady_clock::now() < deadline);
    throw std::runtime_error("response timed out: " + id);
}

static void lifecycle() {
    for (int cycle = 0; cycle < 32; ++cycle) {
        require(ffmpegpp_init() == 0 && ffmpegpp_init() == 0, "initialization was not idempotent");
        require(poll().at("type") == "ready", "ready notification missing");
        require(poll().is_null(), "repeated init started another session");
        require(ffmpegpp_request(nullptr) == -1, "null request accepted");
        require(ffmpegpp_request("{") == -1, "broken JSON accepted");
        require(response("unknown").at("success") == false, "broken JSON did not fail");
        require(ffmpegpp_request("{\"action\":\"probe\"}") == -1, "missing correlation id accepted");
        require(response("unknown").at("success") == false, "missing id did not fail");
        require(ffmpegpp_request("{\"id\":\"params\",\"action\":\"probe\",\"params\":[]}") == -1, "array params accepted");
        require(response("params").at("success") == false, "invalid params did not fail");
        require(ffmpegpp_request(R"({"id":"unknown","action":"ping"})") == -1,
                "reserved fallback id accepted");
        require(response("unknown").at("success") == false, "reserved id did not fail");
        require(ffmpegpp_request(R"({"action":"plugin_analyze","params":{}})") == -1,
                "analysis request admitted without id");
        require(response("unknown").at("success") == false, "missing analysis id did not fail");
        for (int retry = 0; retry < 32; ++retry) {
            require(ffmpegpp_request(R"({"id":"repeat","action":"not_supported"})") == 0,
                    "request id still in use after terminal reply");
            require(response("repeat").at("success") == false, "unsupported action did not fail");
        }
        require(ffmpegpp_request("{\"id\":\"ping\",\"action\":\"ping\"}") == 0, "ping rejected");
        require(response("ping").at("data").at("pong") == true, "ping failed");
        require(ffmpegpp_request(R"({"id":"empty","action":"cancel","params":{"task_ids":[]}})") == -1,
                "empty selection interpreted as cancel-all");
        require(response("empty").at("success") == false, "empty cancellation did not fail");
        require(ffmpegpp_request(R"({"id":"all","action":"cancel"})") == 0, "cancel-all rejected");
        require(response("all").at("success") == true, "cancel-all failed");
        require(ffmpegpp_request(R"({"id":"stop","action":"shutdown"})") == 0, "shutdown rejected");
        require(response("stop").at("success") == true, "shutdown signal failed");
        require(ffmpegpp_init() == -1, "a stopping session must not claim to be ready");
        ffmpegpp_shutdown();
        ffmpegpp_shutdown();
        require(ffmpegpp_request("{\"id\":\"after\",\"action\":\"ping\"}") == -1, "request accepted after shutdown");
        require(poll().is_null(), "session left unexpected responses");
    }
}

static void concurrentAdmission() {
    require(ffmpegpp_init() == 0, "concurrent session init failed");
    require(poll().at("type") == "ready", "concurrent ready missing");
    std::vector<std::thread> producers;
    for (int producer = 0; producer < 4; ++producer) {
        producers.emplace_back([producer] {
            for (int i = 0; i < 100; ++i) {
                const auto request = json({{"id", std::to_string(producer) + ":" + std::to_string(i)}, {"action", "ping"}}).dump();
                if (ffmpegpp_request(request.c_str()) != 0) std::terminate();
            }
        });
    }
    for (auto& producer : producers) producer.join();
    std::set<std::string> ids;
    for (;;) {
        const auto value = poll();
        if (value.is_null()) break;
        require(value.at("success") == true && value.at("data").at("pong") == true, "concurrent reply corrupted");
        require(ids.insert(value.at("id").get<std::string>()).second, "duplicate concurrent response");
    }
    require(ids.size() == 400, "concurrent responses missing");
    ffmpegpp_shutdown();
}

int main() try {
    lifecycle();
    concurrentAdmission();
    std::cout << "32 FFI lifecycles and 400 concurrent requests passed\n";
    return 0;
} catch (const std::exception& error) {
    ffmpegpp_shutdown();
    std::cerr << error.what() << '\n';
    return 1;
}
