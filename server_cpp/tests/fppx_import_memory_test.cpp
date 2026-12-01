#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "fppx2.h"
#include "fppx_crypto.h"
#include "fppx_gzip.h"
#include "fppx_import_budget.h"
#include "fppx_import_json.h"

using namespace ffmpegpp;
namespace fd = ffmpegpp::fppx_detail;
namespace fs = std::filesystem;
static int failed = 0;
static int passed = 0;
#define CHECK(value, message) do { if (value) ++passed; else { \
    ++failed; std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, message); } } while (0)

struct TempDirectory {
    fs::path path = fs::temp_directory_path() / ("ffmpegpp_import_memory_" +
        std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    TempDirectory() { fs::create_directories(path); }
    ~TempDirectory() { std::error_code error; fs::remove_all(path, error); }
};

static void writeBytes(const fs::path& path, const std::vector<uint8_t>& bytes) {
    std::ofstream file(path, std::ios::binary);
    file.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    if (!file) throw std::runtime_error("cannot write fixture");
}

static std::vector<uint8_t> legacyBytes(const std::string& text, uint32_t isize = 0) {
    auto gzip = gzipCompress(reinterpret_cast<const uint8_t*>(text.data()), text.size());
    if (isize) for (int i = 0; i < 4; ++i) gzip[gzip.size() - 4 + i] = (isize >> (8 * i)) & 255;
    std::vector<uint8_t> bytes{'F', 'P', 'P', 'X', 1, 2, 3, 2, 1, 0, 0};
    for (int i = 3; i >= 0; --i) bytes.push_back(static_cast<uint8_t>(gzip.size() >> (8 * i)));
    bytes.insert(bytes.end(), gzip.begin(), gzip.end());
    return bytes;
}

static bool hasError(const Fppx2Result& result, const std::string& part) {
    return std::any_of(result.errors.begin(), result.errors.end(), [&](const std::string& error) {
        return error.find(part) != std::string::npos;
    });
}

static void testStreamingGzip() {
    for (const size_t size : {size_t(0), size_t(1), size_t(32767), size_t(32768), size_t(32769), size_t(1048577)}) {
        for (bool random : {false, true}) {
            std::vector<uint8_t> input(size);
            uint32_t seed = 0x12345678;
            for (auto& byte : input) { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; byte = random ? seed & 255 : 'x'; }
            const auto gzip = gzipCompress(input.data(), input.size());
            std::vector<uint8_t> output;
            std::string error;
            CHECK(gzipDecompress(gzip.data(), gzip.size(), output, error), "streaming round trip succeeds");
            CHECK(output == input, "dictionary and input chunk boundaries preserve bytes");
            CHECK(gzipDecompress(gzip.data(), gzip.size(), output, error, size), "exact output limit is accepted");
            if (size) {
                CHECK(!gzipDecompress(gzip.data(), gzip.size(), output, error, size - 1), "actual output limit rejects expansion");
                CHECK(output.empty() && output.capacity() == 0, "limit rejection releases output");
            }
        }
    }
    const std::string tiny = "[]\n";
    for (uint32_t isize : {32u << 20, 128u << 20, 0xFFFFFFFFu}) {
        auto gzip = gzipCompress(reinterpret_cast<const uint8_t*>(tiny.data()), tiny.size());
        for (int i = 0; i < 4; ++i) gzip[gzip.size() - 4 + i] = (isize >> (8 * i)) & 255;
        std::vector<uint8_t> output(256, 7);
        std::string error;
        {
            fd::ImportScope scope;
            CHECK(!gzipDecompress(gzip.data(), gzip.size(), output, error), "forged ISIZE is rejected");
            CHECK(output.empty() && output.capacity() == 0, "forged ISIZE retains no output allocation");
            CHECK(fd::importBudgetBytesInUse() <= 32768, "forged ISIZE never reserves its claimed size");
        }
        CHECK(fd::importBudgetBytesInUse() == 0, "failed gzip quota is released");
    }
    std::string error;
    std::vector<uint8_t> output(1, 1);
    CHECK(!gzipDecompress(nullptr, 18, output, error), "null gzip data is rejected");
    CHECK(output.capacity() == 0, "invalid gzip releases a previous caller buffer");
}

static void testCancellation(const fs::path& path) {
    const std::string input(2u << 20, 'a');
    const auto gzip = gzipCompress(reinterpret_cast<const uint8_t*>(input.data()), input.size());
    {
        int checks = 0;
        fd::ImportScope scope([&] { return ++checks >= 5; });
        std::vector<uint8_t> output;
        std::string error;
        CHECK(!gzipDecompress(gzip.data(), gzip.size(), output, error), "inflate responds to midstream cancellation");
        CHECK(error.find("取消") != std::string::npos && output.capacity() == 0, "cancelled inflate clears partial output");
    }
    {
        int checks = 0;
        fd::ImportScope scope([&] { return ++checks >= 3; });
        bool cancelled = false;
        try { fd::parseImportJson(reinterpret_cast<const uint8_t*>(input.data()), input.size()); }
        catch (const fd::ImportResourceError&) { cancelled = true; }
        CHECK(cancelled, "JSON preflight responds to cancellation before DOM allocation");
    }
    {
        int checks = 0;
        fd::ImportScope scope([&] { return ++checks >= 1; });
        bool cancelled = false;
        const uint8_t salt[] = {1, 2, 3, 4};
        try { (void)fppx_crypto::pbkdf2HmacSha256("password", salt, sizeof(salt), 2000000, 64); }
        catch (const fd::ImportResourceError&) { cancelled = true; }
        CHECK(cancelled, "PBKDF2 has cooperative cancellation checkpoints");
    }
    writeBytes(path, std::vector<uint8_t>(2u << 20, 0));
    {
        int checks = 0;
        fd::ImportScope scope([&] { return ++checks >= 4; });
        const auto result = fppxLegacyImport(path.string());
        CHECK(!result.success && hasError(result, "取消"), "file read cancels before format parsing");
    }
    CHECK(fd::importBudgetBytesInUse() == 0, "cancellation releases all reservations");
}

static void testAdmission(const fs::path& legacyPath, const fs::path& v2Path) {
    writeBytes(legacyPath, legacyBytes("{\"nodes\":[],\"connections\":[],\"logicBlocks\":[]}"));
    const json items = json::array({{{"key", "video_codec"}, {"params", {{"codec", "h264"}}}, {"enabled", true}}});
    CHECK(fppx2Export({{"path", v2Path.string()}, {"mode", 2}, {"quick_items", items}}).success, "v2 fixture self-verifies");
    CHECK(fd::importBudgetBytesInUse() == 0, "export self-verification returns its quota");
    const std::vector<std::function<Fppx2Result()>> imports = {
        [&] { return fppxLegacyImport(legacyPath.string()); },
        [&] { return fppxAutoImport(legacyPath.string(), false); },
        [&] { return fppx2Import(v2Path.string(), false); },
        [&] { return fppxAutoImport(v2Path.string(), false); },
    };
    auto first = std::make_shared<fd::ImportBudget>(std::function<bool()>{});
    auto second = std::make_shared<fd::ImportBudget>(std::function<bool()>{});
    first->reserve(fd::kImportRequestBudgetBytes);
    second->reserve(fd::kImportRequestBudgetBytes);
    for (const auto& import : imports) {
        const auto result = import();
        CHECK(!result.success && hasError(result, "在途内存预算"), "all import routes share global admission");
    }
    first.reset(); second.reset();
    CHECK(fd::importBudgetBytesInUse() == 0, "full global budget recovers after holders release");
    for (const auto& import : imports) {
        auto result = import();
        CHECK(result.success, "rejected import route recovers");
        CHECK(fd::importBudgetBytesInUse() > 0, "returned result keeps its in-flight quota");
        result = Fppx2Result{};
        CHECK(fd::importBudgetBytesInUse() == 0, "destroyed result releases its in-flight quota");
        fd::ImportScope scope([] { return true; });
        const auto cancelled = import();
        CHECK(!cancelled.success && hasError(cancelled, "取消"), "all import routes inherit caller cancellation");
    }
    {
        fd::ImportScope scope;
        fd::reserveImportBytes(fd::kImportRequestBudgetBytes);
        bool rejected = false;
        try { fd::reserveImportBytes(1); } catch (const fd::ImportResourceError&) { rejected = true; }
        CHECK(rejected, "one request cannot consume the whole global budget");
    }
    {
        fd::ImportScope scope;
        std::string structuralBomb = "[";
        for (int i = 0; i < 150000; ++i) structuralBomb += "{},";
        structuralBomb += "{}]";
        bool rejected = false;
        try { fd::parseImportJson(reinterpret_cast<const uint8_t*>(structuralBomb.data()), structuralBomb.size()); }
        catch (const fd::ImportResourceError&) { rejected = true; }
        CHECK(rejected, "many tiny JSON containers are charged before DOM allocation");
    }
    CHECK(fd::importBudgetBytesInUse() == 0, "JSON rejection releases quota");
}

static void testConcurrentImports(const fs::path& path) {
    {
        auto& counters = fd::importBudgetCounters();
        std::lock_guard<std::mutex> lock(counters.mutex);
        counters.peak = counters.inUse; // Measure this real run separately from synthetic admission tests.
    }
    std::string text = "{\"nodes\":[],\"padding\":\"";
    text.append(4u << 20, 'x');
    text += "\"}";
    writeBytes(path, legacyBytes(text));
    std::string().swap(text);
    std::mutex mutex;
    std::condition_variable condition;
    int ready = 0, finished = 0;
    bool start = false, release = false;
    std::atomic<int> admitted{0}, rejected{0}, unexpected{0};
    std::vector<std::thread> threads;
    for (int i = 0; i < 16; ++i) threads.emplace_back([&, i] {
        {
            std::unique_lock<std::mutex> lock(mutex);
            ++ready; condition.notify_all();
            condition.wait(lock, [&] { return start; });
        }
        auto result = i % 2 ? fppxAutoImport(path.string(), false) : fppxLegacyImport(path.string());
        if (result.success) ++admitted;
        else if (hasError(result, "内存预算")) ++rejected;
        else ++unexpected;
        std::unique_lock<std::mutex> lock(mutex);
        ++finished; condition.notify_all();
        // Keep all results alive until every thread has exercised admission.
        condition.wait(lock, [&] { return release; });
    });
    {
        std::unique_lock<std::mutex> lock(mutex);
        condition.wait(lock, [&] { return ready == 16; });
        start = true; condition.notify_all();
        condition.wait(lock, [&] { return finished == 16; });
        CHECK(admitted > 0 && rejected > 0 && unexpected == 0, "16 real concurrent imports admit bounded work and reject excess");
        CHECK(fd::importBudgetBytesInUse() <= fd::kImportGlobalBudgetBytes, "concurrent reservations never exceed 256MiB");
        release = true; condition.notify_all();
    }
    for (auto& thread : threads) thread.join();
    CHECK(fd::importBudgetBytesInUse() == 0, "all concurrent results release their quota");
    CHECK(fppxLegacyImport(path.string()).success, "successful import remains possible after concurrency pressure");
    std::printf("concurrency admitted=%d rejected=%d peak_budget_bytes=%zu\n", admitted.load(), rejected.load(), fd::importBudgetPeakBytes());
}

int main(int argc, char** argv) {
    TempDirectory temp;
    if (argc == 3 && std::string(argv[1]) == "--probe-forged-isize") {
        const uint32_t isize = static_cast<uint32_t>(std::stoul(argv[2]));
        const auto bytes = legacyBytes("[]\n", isize);
        const auto path = temp.path / "forged.fppx";
        writeBytes(path, bytes);
        const auto result = fppxAutoImport(path.string(), false);
        std::printf("input_bytes=%zu claimed_bytes=%u success=%s peak_budget_bytes=%zu\n", bytes.size(), isize, result.success ? "true" : "false", fd::importBudgetPeakBytes());
        return !result.success && hasError(result, "gzip 大小校验失败") && fd::importBudgetPeakBytes() <= 65536 ? 0 : 1;
    }
    if (argc == 2 && std::string(argv[1]) == "--probe-concurrent") {
        testConcurrentImports(temp.path / "concurrent.fppx");
        return failed ? 1 : 0;
    }
    testStreamingGzip();
    testCancellation(temp.path / "cancelled.fppx");
    testAdmission(temp.path / "legacy.fppx", temp.path / "v2.fppx");
    testConcurrentImports(temp.path / "concurrent.fppx");
    CHECK(fd::importBudgetPeakBytes() <= fd::kImportGlobalBudgetBytes, "global peak accounting remains within declared budget");
    CHECK(fd::importBudgetBytesInUse() == 0, "test ends with no retained quota");
    std::printf("%d checks passed, %d failed\n", passed, failed);
    return failed ? 1 : 0;
}
