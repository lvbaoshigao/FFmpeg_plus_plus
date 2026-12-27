#pragma once
#include "backend_client.h"
#include "host_version.h"
#include <nlohmann/json.hpp>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

namespace ffmpegpp::plugins {
struct CatalogOptions {
    bool featureEnabled = false;
    std::string root;
    std::string appVersion = hostVersion;
    std::string locale = "en";
};
struct Diagnostic { std::string pluginId; std::string code; std::string message; };
struct CatalogEntry {
    std::string pluginId;
    std::string nodeId;
    std::string pluginVersion;
    nlohmann::json definition;
};
struct CatalogSnapshot {
    std::uint64_t revision = 0;
    std::vector<CatalogEntry> entries;
    std::vector<Diagnostic> diagnostics;
};
// Worker-thread API. Backend is observed only for the duration of refresh;
// caller retains its lifetime. Never call refresh on the GUI thread.
class CatalogService final {
public:
    [[nodiscard]] CatalogSnapshot refresh(backend::BackendClient*, const CatalogOptions&);
    void clear(); // Immediate revocation, including pending refresh publication.
    [[nodiscard]] CatalogSnapshot snapshot() const;
private:
    mutable std::mutex mutex_;
    CatalogSnapshot current_;
};
} // namespace ffmpegpp::plugins
