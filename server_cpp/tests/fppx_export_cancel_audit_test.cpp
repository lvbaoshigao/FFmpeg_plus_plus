#include "ffmpegpp_exports.h"
#include "nlohmann/json.hpp"

#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <thread>

using json = nlohmann::json;
namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;
static void require(bool ok, const std::string& message) {
    if (!ok) throw std::runtime_error(message);
}
static void send(const std::string& id, const std::string& action, const json& params) {
    const auto text = json{{"id", id}, {"action", action}, {"params", params}}.dump();
    require(ffmpegpp_request(text.c_str()) == 0, "request rejected: " + action);
}
static json reply(const std::string& id) {
    const auto deadline = Clock::now() + std::chrono::seconds(10);
    while (Clock::now() < deadline) {
        if (auto* pointer = ffmpegpp_poll()) {
            const std::string text(pointer); ffmpegpp_free(pointer);
            const auto event = json::parse(text);
            if (event.value("id", "") == id) return event;
        } else std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    throw std::runtime_error("reply timed out: " + id);
}
static std::string readTarget(const fs::path& path) {
    std::ifstream input(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>()};
}
struct TempDirectory {
    fs::path root = fs::temp_directory_path() /
        ("fppx-export-cancel-audit-" + std::to_string(Clock::now().time_since_epoch().count()));
    TempDirectory() { fs::create_directory(root); }
    ~TempDirectory() { std::error_code error; fs::remove_all(root, error); }
};
int main() {
    try {
        TempDirectory files;
        require(ffmpegpp_init() == 0, "backend initialization failed");
        struct Shutdown { ~Shutdown() { ffmpegpp_shutdown(); } } shutdown;
        unsigned cases = 0;
        for (int version : {2, 3}) for (bool cancelAll : {false, true}) {
            const auto id = "fppx-active-cancel-" + std::to_string(version) + (cancelAll ? "-all" : "-target");
            const auto target = files.root / (id + ".fppx");
            const std::string previous = "previous target must survive cancellation";
            { std::ofstream out(target, std::ios::binary); out << previous; }
            const json params = {{"path", target.u8string()}, {"format_version", version},
                {"mode", 2}, {"encrypted", true}, {"password", "audit-only-password"},
                {"quick_items", json::array({{{"key", "bitrate"}, {"params", {{"value", 1000}}}, {"enabled", true}}})}};
            send(id, "fppx2_export", params);
            // PBKDF2 deliberately keeps this legitimate export active while the
            // cancellation crosses the real asynchronous ABI boundary.
            std::this_thread::sleep_for(std::chrono::milliseconds(30));
            send(id + "-control", "cancel", cancelAll ? json::object() : json{{"task_ids", {id}}});
            const auto cancelled = reply(id);
            require(!cancelled.value("success", true) &&
                    cancelled.value("error", "").find("取消") != std::string::npos,
                    "active export ignored cancellation: " + cancelled.dump());
            require(readTarget(target) == previous, "cancelled export replaced the existing file");
            for (const auto& entry : fs::directory_iterator(files.root))
                require(entry.path().filename().u8string().rfind(".fppx-export-", 0) != 0,
                        "cancelled export retained its private temporary file");
            auto normal = params; normal["encrypted"] = false; normal.erase("password");
            send(id + "-recovery", "fppx2_export", normal);
            require(reply(id + "-recovery").value("success", false), "ordinary export failed after cancellation");
            require(readTarget(target) != previous, "successful recovery did not publish its file");
            ++cases;
        }
        std::cout << cases << " active export cancellation cases passed; old files preserved; recovery passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL: " << error.what() << '\n'; return 1;
    }
}
