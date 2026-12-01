#pragma once

#include <cstddef>
#include <functional>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <utility>

namespace ffmpegpp {
namespace fppx_detail {

// Admission accounting, not an RSS limit: allocator metadata, thread stacks and
// unrelated server work are outside this quota. Charges deliberately include
// simultaneous buffer growth, JSON DOMs, validation and response copies.
inline constexpr size_t kImportGlobalBudgetBytes = 256u << 20;
inline constexpr size_t kImportRequestBudgetBytes = 128u << 20;
inline constexpr size_t kImportJsonLimitBytes = 16u << 20;

class ImportResourceError : public std::runtime_error {
public:
    using std::runtime_error::runtime_error;
};

struct ImportBudgetCounters {
    std::mutex mutex;
    size_t inUse = 0;
    size_t peak = 0;
};

inline ImportBudgetCounters& importBudgetCounters() {
    static ImportBudgetCounters counters;
    return counters;
}

class ImportBudget {
public:
    explicit ImportBudget(std::function<bool()> cancelled)
        : cancelled_(std::move(cancelled)) {}
    ImportBudget(const ImportBudget&) = delete;
    ImportBudget& operator=(const ImportBudget&) = delete;
    ~ImportBudget() {
        auto& counters = importBudgetCounters();
        std::lock_guard<std::mutex> lock(counters.mutex);
        counters.inUse -= reserved_;
    }

    void checkCancelled() const {
        if (cancelled_ && cancelled_()) throw ImportResourceError("配置导入已取消");
    }

    void reserve(size_t bytes) {
        checkCancelled();
        auto& counters = importBudgetCounters();
        std::lock_guard<std::mutex> lock(counters.mutex);
        if (bytes > kImportRequestBudgetBytes - reserved_)
            throw ImportResourceError("配置导入超过单请求内存预算");
        if (bytes > kImportGlobalBudgetBytes - counters.inUse)
            throw ImportResourceError("配置导入在途内存预算已满，请稍后重试");
        reserved_ += bytes;
        counters.inUse += bytes;
        if (counters.inUse > counters.peak) counters.peak = counters.inUse;
    }

private:
    std::function<bool()> cancelled_;
    size_t reserved_ = 0;
};

inline std::shared_ptr<ImportBudget>& activeImportBudget() {
    static thread_local std::shared_ptr<ImportBudget> budget;
    return budget;
}

// Auto routing, direct v2/legacy calls and export self-verification all enter
// this scope. Nested importers borrow the same request quota. The FFI owns an
// outer scope through JsonWriter::reply so serialization cannot escape it.
class ImportScope {
public:
    explicit ImportScope(std::function<bool()> cancelled = {})
        : previous_(activeImportBudget()) {
        activeImportBudget() = previous_ ? previous_
            : std::make_shared<ImportBudget>(std::move(cancelled));
    }
    ImportScope(const ImportScope&) = delete;
    ImportScope& operator=(const ImportScope&) = delete;
    ~ImportScope() { activeImportBudget() = std::move(previous_); }
    std::shared_ptr<ImportBudget> lease() const { return activeImportBudget(); }

private:
    std::shared_ptr<ImportBudget> previous_;
};

inline void checkImportCancelled() {
    if (const auto& budget = activeImportBudget()) budget->checkCancelled();
}

inline void reserveImportBytes(size_t bytes) {
    if (const auto& budget = activeImportBudget()) budget->reserve(bytes);
}

inline size_t importBudgetBytesInUse() {
    auto& counters = importBudgetCounters();
    std::lock_guard<std::mutex> lock(counters.mutex);
    return counters.inUse;
}

inline size_t importBudgetPeakBytes() {
    auto& counters = importBudgetCounters();
    std::lock_guard<std::mutex> lock(counters.mutex);
    return counters.peak;
}

} // namespace fppx_detail
} // namespace ffmpegpp
