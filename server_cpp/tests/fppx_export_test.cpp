#include "fppx2.h"
#include "fppx_validate.h"

#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <string>

using namespace ffmpegpp;
namespace fs = std::filesystem;

static void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

struct ExportFile {
    const fs::path path = fs::temp_directory_path() / ("fppx-export-" + fppx_detail::genUuid() + ".fppx");
    ~ExportFile() {
        std::error_code ignored;
        fs::remove(path, ignored);
    }
};

static json sourceGraph() {
    return {{"nodes", {{{"id", "source"}, {"type", "start"}},
                       {{"id", "out"}, {"type", "output"}}}},
            {"connections", {{{"from", "source"}, {"to", "out"}, {"kind", "data"}}}}};
}

static void legacyDescriptions(const std::string& path) {
    const std::string maximum = std::string(65532, 'a') + "\xe2\x82\xac";
    json params = {{"path", path}, {"graph", sourceGraph()}, {"description", maximum}};
    require(fppxLegacyExport(params).success, "65535-byte legacy description rejected");
    const auto original = fppxLegacyImport(path);
    require(original.success && original.description == maximum, "legacy description changed on import");

    // Cutting the last byte would split the final UTF-8 character.
    params["description"] = std::string(65533, 'b') + "\xe2\x82\xac";
    const auto rejected = fppxLegacyExport(params);
    require(!rejected.success && !rejected.errors.empty(), "65536-byte legacy description accepted");
    const auto preserved = fppxLegacyImport(path);
    require(preserved.success && preserved.description == maximum, "failed export replaced existing file");
}

static void gateAliases(const std::string& path) {
    json graph = sourceGraph();
    graph["nodes"].push_back({{"id", "logic"}, {"type", "start"}, {"gateType", "const1"}});
    graph["connections"].push_back({{"from", "logic"}, {"to", "out"}, {"kind", "control"}});
    require(fppxLegacyExport({{"path", path}, {"graph", graph}}).success,
            "legacy validation treated gateType as a source");
    const auto legacy = fppxLegacyImport(path);
    require(legacy.success && legacy.graph == graph, "legacy export changed gateType");

    auto checkV2 = [&](const char* expected) {
        require(fppx2Export({{"path", path}, {"graph", graph}}).success, "V2 gate export failed");
        const auto imported = fppx2Import(path, false);
        require(imported.success && imported.graph.at("nodes").at(2).at("gate") == expected,
                "V2 export resolved the wrong gate");
    };
    checkV2("const1");
    graph["nodes"][2]["gate"] = "const0";
    checkV2("const0");
}

int main() try {
    const ExportFile file;
    legacyDescriptions(file.path.u8string());
    gateAliases(file.path.u8string());
    std::cout << "FPPX export regression checks passed\n";
    return 0;
} catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
}
