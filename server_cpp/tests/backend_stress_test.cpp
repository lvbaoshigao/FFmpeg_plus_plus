#include "ffmpegpp_exports.h"
#include "nlohmann/json.hpp"
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <random>
#include <string>
#include <thread>
#include <vector>

using json = nlohmann::json;
using Clock = std::chrono::steady_clock;

static void require(bool condition, const char* message) {
    if (!condition) { std::cerr << message << '\n'; std::exit(1); }
}

static size_t drain(size_t* pongs = nullptr) {
    size_t count = 0;
    while (char* raw = ffmpegpp_poll()) {
        const std::string text(raw);
        ffmpegpp_free(raw);
        const auto message = json::parse(text);
        require(message.is_object(), "backend emitted a non-object response");
        if (pongs && message.contains("data") && message["data"].is_object() &&
            message["data"].value("pong", false)) ++*pongs;
        ++count;
    }
    return count;
}

#ifdef __linux__
static size_t procEntries(const char* path) {
    size_t result = 0;
    for (const auto& entry : std::filesystem::directory_iterator(path)) {
        (void)entry;
        ++result;
    }
    return result;
}
#endif

int main() {
#ifdef __linux__
    const auto initialFds = procEntries("/proc/self/fd");
    const auto initialThreads = procEntries("/proc/self/task");
#endif
    size_t totalPongs = 0;
    size_t totalMessages = 0;
    size_t malformed = 0;
    std::mt19937 random(0xFF202611u);
    const std::vector<std::string> seeds = {
        "", "[", "null", "{", "[]", "42", "\"text\"",
        R"({"id":"invalid","action":[]})",
        R"({"id":{},"action":"ping"})",
        R"({"id":"mutated","action":"no-such-action","params":{}})",
        R"({"id":"bad-param","action":"pause","params":null})"
    };
    // A fixed seed gives reproducible invalid UTF-8, truncation, token corruption
    // and malformed JSON without invoking tools or writing user media files.
    for (int cycle = 0; cycle < 24; ++cycle) {
        require(ffmpegpp_init() == 0, "backend init failed during stress");
        totalMessages += drain();
        for (int trial = 0; trial < 128; ++trial) {
            auto text = seeds[random() % seeds.size()];
            for (unsigned edit = 0, n = random() % 5; edit < n; ++edit) {
                const auto pos = random() % (text.size() + 1);
                if (pos < text.size() && random() % 2) text.erase(pos, 1);
                else text.insert(pos, 1, static_cast<char>(1 + random() % 255));
            }
            ffmpegpp_request(text.c_str());
            ++malformed;
            totalMessages += drain();
        }
        std::atomic<int> submissionFailures{0};
        std::vector<std::thread> producers;
        for (int producer = 0; producer < 4; ++producer) {
            producers.emplace_back([&, producer] {
                for (int trial = 0; trial < 100; ++trial) {
                    const auto request = json({{"id", "ping-" + std::to_string(cycle) +
                        "-" + std::to_string(producer) + "-" + std::to_string(trial)},
                        {"action", "ping"}}).dump();
                    if (ffmpegpp_request(request.c_str()) != 0) ++submissionFailures;
                }
            });
        }
        for (auto& producer : producers) producer.join();
        require(submissionFailures == 0, "valid concurrent ping was rejected");
        size_t pongs = 0;
        totalMessages += drain(&pongs);
        require(pongs == 400, "backend lost a response after malformed requests");
        totalPongs += pongs;
        ffmpegpp_shutdown();
        totalMessages += drain();
#ifdef __linux__
        require(procEntries("/proc/self/fd") == initialFds,
                "file descriptor count grew across backend shutdown");
        require(procEntries("/proc/self/task") == initialThreads,
                "backend left a worker thread after shutdown");
#endif
    }
    require(ffmpegpp_init() == 0, "backend could not restart after stress");
    totalMessages += drain();
    const std::string deep = std::string(4096, '[') + "0" + std::string(4096, ']');
    require(ffmpegpp_request(deep.c_str()) == -1, "deep non-object request accepted");
    totalMessages += drain();
    ffmpegpp_shutdown();
    std::cout << "PASS: 24 start/stop cycles, " << malformed
              << " mutated requests, " << totalPongs
              << " concurrent ping replies, " << totalMessages
              << " valid response objects; no fd/thread growth\n";
}
