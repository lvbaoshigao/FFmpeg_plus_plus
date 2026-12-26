#include "message_queues.h"
#include "json_io.h"
#include "fppx_import_budget.h"

#include <chrono>
#include <iostream>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using namespace ffmpegpp;

static void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

static void queueBoundaries() {
    resetMessageQueues();
    const std::string maximum(kMaxOutputMessageBytes, 'a');
    require(pushOutput(maximum), "maximum response rejected");
    require(pushOutput(maximum), "second maximum response rejected");
    require(!pushOutput(std::string(kMaxOutputMessageBytes + 1, 'x')), "oversize response accepted");
    require(pushOutput(std::string("tail")), "tail rejected");
    require(json::parse(popOutput()).at("type") == "transport_error", "missing eviction notice");
    require(popOutput() == maximum, "newest large response was not retained");
    require(popOutput() == "tail", "tail order changed");
    require(popOutput().empty(), "queue did not drain");

    for (std::size_t i = 0; i < kMaxOutputQueueSize + 1; ++i)
        require(pushOutput(std::to_string(i)), "small response rejected");
    require(json::parse(popOutput()).at("type") == "transport_error", "missing entry-limit notice");
    for (std::size_t i = 1; i <= kMaxOutputQueueSize; ++i)
        require(popOutput() == std::to_string(i), "entry eviction changed order");
    require(popOutput().empty(), "entry queue did not drain");

    const std::string input(kMaxInputQueueBytes, 'i');
    require(pushInput(input), "maximum input rejected");
    require(!pushInput("overflow"), "input byte limit ignored");
    bool shutdown = true;
    require(popInput(shutdown) == input && !shutdown, "input content changed");
    wakeInput();
    require(popInput(shutdown).empty() && shutdown, "shutdown wake lost");
    resetMessageQueues();
}

static void jsonResponses() {
    const json data = {{"text", std::string("invalid\xff", 8)}, {"values", {1, 2, 3}}};
    JsonWriter::reply("quoted\"id", true, data);
    std::string terminalId;
    const auto line = popOutput(&terminalId);
    require(terminalId == "quoted\"id", "terminal id missing");
    const auto expected = json({{"id", "quoted\"id"}, {"success", true}, {"data", data}})
        .dump(-1, ' ', false, json::error_handler_t::replace);
    require(json::parse(line) == json::parse(expected), "reply semantics or UTF-8 replacement changed");
    require(line.back() == '\n', "reply delimiter missing");

    JsonWriter::progress("active", {{"ratio", 0.5}});
    require(!popOutput(&terminalId).empty() && terminalId.empty(), "progress released a request id");
    JsonWriter::send({{"id", "plugin"}, {"success", true}});
    require(!popOutput(&terminalId).empty() && terminalId == "plugin", "plugin terminal id missing");
    JsonWriter::send({{"id", "large"}, {"data", std::string(kMaxOutputMessageBytes, 'x')}});
    const auto rejected = json::parse(popOutput(&terminalId));
    require(terminalId == "large", "failure terminal id missing");
    require(rejected.at("id") == "large" && rejected.at("success") == false, "oversize reply lost correlation");
    require(popOutput().empty(), "partial oversize JSON escaped");

    {
        fppx_detail::ImportScope scope([] { return true; });
        JsonWriter::reply("cancelled", true, {{"value", 1}});
        const auto cancelled = json::parse(popOutput());
        require(cancelled.at("id") == "cancelled" && cancelled.at("success") == false, "cancelled serialization did not fail");
    }
    require(fppx_detail::importBudgetBytesInUse() == 0, "import budget was not released");
}

static void concurrentQueue() {
    resetMessageQueues();
    std::vector<std::thread> workers;
    for (int thread = 0; thread < 4; ++thread) {
        workers.emplace_back([thread] {
            for (int i = 0; i < 100; ++i)
                JsonWriter::reply(std::to_string(thread) + ":" + std::to_string(i), true, {{"number", i}});
        });
    }
    for (auto& worker : workers) worker.join();
    std::size_t count = 0;
    for (;;) {
        const auto line = popOutput();
        if (line.empty()) break;
        require(json::parse(line).at("success") == true, "concurrent response corrupted");
        ++count;
    }
    require(count == 400, "concurrent responses lost");
    resetMessageQueues();
}

static void benchmark() {
    constexpr int iterations = 80;
    constexpr std::size_t bytes = 8u << 20;
    std::string buffer(bytes, 'x');
    const auto* original = buffer.data();
    const auto start = std::chrono::steady_clock::now();
    for (int i = 0; i < iterations; ++i) {
        require(pushOutput(std::move(buffer)), "benchmark response rejected");
        buffer = popOutput();
        require(buffer.size() == bytes && buffer.front() == 'x' && buffer.back() == 'x', "benchmark payload changed");
    }
    const auto elapsed = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    std::cout << "queue_8MiB_80_roundtrips_ms=" << elapsed
              << " buffer_reused=" << (original == buffer.data()) << '\n';

    const json data = {{"payload", std::string(4u << 20, 'p')}};
    const auto jsonStart = std::chrono::steady_clock::now();
    for (int i = 0; i < 24; ++i) {
        JsonWriter::reply("bench", true, data);
        const auto line = popOutput();
        require(line.size() > (4u << 20) && line.back() == '\n', "benchmark JSON changed");
    }
    std::cout << "json_4MiB_24_replies_ms="
              << std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - jsonStart).count() << '\n';
}

int main(int argc, char** argv) try {
    if (argc > 1 && std::string(argv[1]) == "--benchmark") { benchmark(); return 0; }
    queueBoundaries();
    jsonResponses();
    concurrentQueue();
    std::cout << "queue and JSON regression checks passed\n";
    return 0;
} catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
}
