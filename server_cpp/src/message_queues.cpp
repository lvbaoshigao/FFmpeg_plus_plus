#include "message_queues.h"

namespace ffmpegpp {

struct OutputMessage {
    std::string line;
    std::string terminalId;
    size_t size() const { return line.size() + terminalId.size(); }
};
static std::queue<OutputMessage> g_outputQueue;
static std::mutex g_outputMutex;
static size_t g_outputBytes = 0;
// Loss notifications live outside the bounded queue so they cannot themselves
// be evicted. A receiver must fail outstanding requests after delivery loss.
static bool g_outputLost = false;

static std::queue<std::string> g_inputQueue;
static std::mutex g_inputMutex;
static std::condition_variable g_inputCv;
static bool g_inputWake = false;
static size_t g_inputBytes = 0;

bool pushOutput(const std::string& line, const std::string& terminalId) {
    if (line.size() > kMaxOutputMessageBytes || terminalId.size() > kMaxOutputQueueBytes - line.size()) return false;
    const size_t size = line.size() + terminalId.size();
    std::lock_guard<std::mutex> lock(g_outputMutex);
    while (!g_outputQueue.empty() &&
           (g_outputQueue.size() >= kMaxOutputQueueSize ||
            size > kMaxOutputQueueBytes - g_outputBytes)) {
        g_outputBytes -= g_outputQueue.front().size();
        g_outputQueue.pop();
        g_outputLost = true;
    }
    g_outputQueue.push({line, terminalId});
    g_outputBytes += size;
    return true;
}

void markOutputLost() {
    std::lock_guard<std::mutex> lock(g_outputMutex);
    g_outputLost = true;
}

std::string popOutput(std::string* terminalId) {
    if (terminalId) terminalId->clear();
    std::lock_guard<std::mutex> lock(g_outputMutex);
    if (g_outputLost) {
        std::string notice = "{\"type\":\"transport_error\",\"error\":\"后端响应队列溢出，响应已丢失\"}\n";
        g_outputLost = false;
        return notice;
    }
    if (g_outputQueue.empty()) return "";
    auto front = std::move(g_outputQueue.front());
    g_outputQueue.pop();
    g_outputBytes -= front.size();
    if (terminalId) *terminalId = std::move(front.terminalId);
    return std::move(front.line);
}

bool pushInput(const std::string& line) {
    {
        std::lock_guard<std::mutex> lock(g_inputMutex);
        if (g_inputQueue.size() >= kMaxInputQueueSize ||
            line.size() > kMaxInputQueueBytes - g_inputBytes) return false;
        g_inputQueue.push(line);
        g_inputBytes += line.size();
    }
    g_inputCv.notify_one();
    return true;
}

std::string popInput(bool& shutdown) {
    std::unique_lock<std::mutex> lock(g_inputMutex);
    g_inputCv.wait(lock, [] {
        return !g_inputQueue.empty() || g_inputWake;
    });
    shutdown = false;
    if (g_inputWake) {
        g_inputWake = false;
        shutdown = true;
        return "";
    }
    std::string front = std::move(g_inputQueue.front());
    g_inputQueue.pop();
    g_inputBytes -= front.size();
    return front;
}

void wakeInput() {
    {
        std::lock_guard<std::mutex> lock(g_inputMutex);
        g_inputWake = true;
    }
    g_inputCv.notify_all();
}

void clearInputQueue() {
    std::lock_guard<std::mutex> lock(g_inputMutex);
    std::queue<std::string>().swap(g_inputQueue);
    g_inputBytes = 0;
    g_inputWake = false;
}

void resetMessageQueues() {
    std::scoped_lock lock(g_inputMutex, g_outputMutex);
    std::queue<std::string>().swap(g_inputQueue);
    std::queue<OutputMessage>().swap(g_outputQueue);
    g_inputBytes = 0;
    g_outputBytes = 0;
    g_outputLost = false;
    g_inputWake = false;
}

} // namespace ffmpegpp
