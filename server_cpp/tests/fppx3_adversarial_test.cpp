#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <limits>
#include <string>
#include <vector>

#include "fppx2.h"
#include "fppx2_format.h"
#include "fppx3_cbor.h"
#include "fppx3_format.h"
#include "fppx_crypto.h"
#include "fppx_gzip.h"

using json = nlohmann::json;
using namespace ffmpegpp;
namespace fs = std::filesystem;
namespace fd = ffmpegpp::fppx_detail;

static int passed = 0;
static int failed = 0;
#define CHECK(cond, message) do { \
    if (cond) { ++passed; } \
    else { const std::string checkMessage = (message); ++failed; \
           std::printf("[FAIL] %s (line %d)\n", checkMessage.c_str(), __LINE__); } \
} while (0)

namespace {
fs::path tempDir;
unsigned tempIndex = 0;

fs::path tempFile(const std::string& stem) {
    return tempDir / (stem + "-" + std::to_string(++tempIndex) + ".fppx");
}

std::vector<uint8_t> readBytes(const fs::path& path) {
    std::ifstream in(path, std::ios::binary);
    return std::vector<uint8_t>(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
}

void writeBytes(const fs::path& path, const std::vector<uint8_t>& bytes) {
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    out.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
}

uint16_t get16(const std::vector<uint8_t>& bytes, size_t offset) {
    return static_cast<uint16_t>((uint16_t(bytes[offset]) << 8) | bytes[offset + 1]);
}

uint32_t get32(const std::vector<uint8_t>& bytes, size_t offset) {
    return (uint32_t(bytes[offset]) << 24) | (uint32_t(bytes[offset + 1]) << 16) |
           (uint32_t(bytes[offset + 2]) << 8) | uint32_t(bytes[offset + 3]);
}

void put16(std::vector<uint8_t>& bytes, uint16_t value) {
    bytes.push_back(static_cast<uint8_t>(value >> 8));
    bytes.push_back(static_cast<uint8_t>(value));
}

void put32(std::vector<uint8_t>& bytes, uint32_t value) {
    for (int shift = 24; shift >= 0; shift -= 8) bytes.push_back(static_cast<uint8_t>(value >> shift));
}

void set32(std::vector<uint8_t>& bytes, size_t offset, uint32_t value) {
    for (int i = 0; i < 4; ++i) bytes[offset + i] = static_cast<uint8_t>(value >> (24 - 8 * i));
}

json sampleGraph() {
    return {
        {"nodes", json::array({
            {{"id", "start-id"}, {"type", "start"}, {"params", {{"file_media_type", "video"}}}, {"x", 0.0}, {"y", 0.0}},
            {{"id", "output-id"}, {"type", "output"}, {"params", json::object()}, {"x", 120.0}, {"y", 20.0}}
        })},
        {"connections", json::array({{{"id", "edge-id"}, {"from", "start-id"}, {"to", "output-id"}, {"kind", "data"}}})},
        {"logicBlocks", json::array()}
    };
}

json typedGraph() {
    json graph = sampleGraph();
    graph["document_vendor"] = {{"name", "preserve-me"}, {"enabled", true}};
    graph["nodes"][0]["params"] = {
        {"null_value", nullptr}, {"bool_value", true},
        {"int_min", (std::numeric_limits<int64_t>::min)()},
        {"int_max", (std::numeric_limits<int64_t>::max)()},
        {"float_value", 1.25}, {"text_value", "中文 {braces} text"},
        {"list_value", json::array({nullptr, false, int64_t(-7), 2.5, "[literal]", {{"k", "v"}}})},
        {"map_value", {{"nested", {{"truth", true}, {"number", -9}}}}}
    };
    graph["nodes"][0]["vendor_node"] = {{"future", json::array({1, 2, 3})}};
    graph["nodes"].push_back({
        {"id", "unknown-node-id"}, {"type", "futureNodeKind"},
        {"type_id", "340282366920938463463374607431768211455"},
        {"params", {{"future_parameter", {{"kept", true}}}}}, {"x", 3.0}, {"y", 7.0},
        {"future_node_metadata", "preserved"}
    });
    graph["connections"][0]["fromPort"] = "out";
    graph["connections"][0]["toPort"] = "in";
    graph["connections"][0]["order"] = 2;
    graph["connections"][0]["vendor_edge"] = "edge-metadata";
    graph["logicBlocks"].push_back({
        {"id", "future-block-id"}, {"type", "futureRetryPolicy"}, {"name", "future block"},
        {"params", {{"retry_budget", 17}, {"future_switch", false}}},
        {"childNodeIds", json::array()}, {"x", 4.0}, {"y", 8.0}, {"width", 222.0}, {"height", 111.0},
        {"vendor_block", {{"revision", 3}}}
    });
    return graph;
}

json manifest(int mode) {
    const char* graphCapability = mode == FPPX2_MODE_NODE_EDITOR ? "graph-document-v1" : "quick-items-v1";
    return {{"document_schema_version", 1},
            {"required_capabilities", json::array({"typed-values-v1", graphCapability})},
            {"optional_capabilities", json::array()}};
}

void appendFrame(std::vector<uint8_t>& body, uint16_t id, uint16_t version, uint8_t flags,
                 const std::vector<uint8_t>& payload) {
    put16(body, id); put16(body, version); body.push_back(flags);
    put32(body, static_cast<uint32_t>(payload.size()));
    body.insert(body.end(), payload.begin(), payload.end());
}

void appendJsonFrame(std::vector<uint8_t>& body, uint16_t id, const json& value) {
    appendFrame(body, id, 1, FPPX3_MODULE_REQUIRED, json::to_cbor(value));
}

std::vector<uint8_t> plainV3(int mode, const std::vector<uint8_t>& documentCbor,
                             const json& manifestValue = json(), const std::string& description = "audit description") {
    std::vector<uint8_t> body;
    appendJsonFrame(body, FPPX3_MODULE_MANIFEST, manifestValue.is_null() ? manifest(mode) : manifestValue);
    appendJsonFrame(body, FPPX3_MODULE_DESCRIPTION, description);
    appendFrame(body, FPPX3_MODULE_DOCUMENT, 1, FPPX3_MODULE_REQUIRED, documentCbor);
    std::vector<uint8_t> file = {'F', 'P', 'P', 'X', FPPX3_MARKER};
    put16(file, FPPX3_VERSION);
    file.push_back(static_cast<uint8_t>(mode));
    file.push_back(0); file.push_back(0); put32(file, 0); file.push_back(0); file.push_back(0);
    put32(file, static_cast<uint32_t>(body.size()));
    file.insert(file.end(), body.begin(), body.end());
    uint8_t digest[FPPX3_TAG_SIZE];
    fppx_crypto::sha256(file.data(), file.size(), digest);
    file.insert(file.end(), digest, digest + FPPX3_TAG_SIZE);
    return file;
}

std::vector<uint8_t> plainV3Document(int mode, const json& doc, const json& manifestValue = json()) {
    return plainV3(mode, json::to_cbor(doc), manifestValue);
}

json decodeV3Module(const std::vector<uint8_t>& file, uint16_t wantedId) {
    const size_t bodyStart = FPPX3_HEADER_SIZE + file[14] + file[15];
    const size_t bodyEnd = bodyStart + get32(file, 16);
    size_t pos = bodyStart;
    while (pos + FPPX3_MODULE_HEADER_SIZE <= bodyEnd) {
        const uint16_t id = get16(file, pos);
        const uint32_t len = get32(file, pos + 5);
        const size_t payload = pos + FPPX3_MODULE_HEADER_SIZE;
        if (len > bodyEnd - payload) return json();
        if (id == wantedId) return json::from_cbor(file.begin() + payload, file.begin() + payload + len, true, true);
        pos = payload + len;
    }
    return json();
}

std::vector<uint8_t> exportV3(const json& doc, const fs::path& path, int mode = FPPX2_MODE_NODE_EDITOR,
                              const std::string& description = "audit description", bool encrypted = false,
                              const std::string& password = "") {
    json params = {{"path", path.string()}, {"mode", mode}, {"format_version", 3},
                   {"description", description}, {"encrypted", encrypted}, {"password", password}};
    params[mode == FPPX2_MODE_NODE_EDITOR ? "graph" : "quick_items"] = doc;
    Fppx2Result result = fppx2Export(params);
    CHECK(result.success, result.errors.empty() ? "V3 export succeeds" : result.errors.front().c_str());
    return result.success ? readBytes(path) : std::vector<uint8_t>();
}

struct V2Frame { uint8_t id; std::vector<uint8_t> payload; };

std::vector<uint8_t> rebuildV2(const std::vector<uint8_t>& base, std::vector<V2Frame> frames) {
    std::vector<V2Frame> withUnknown;
    bool inserted = false;
    for (auto& frame : frames) {
        if (!inserted && frame.id == FPPX2_MODULE_CRC32) {
            withUnknown.push_back({0x70, {0x00, 0xff, 0x61, 0x7b}});
            inserted = true;
        }
        withUnknown.push_back(std::move(frame));
    }
    if (!inserted) withUnknown.push_back({0x70, {0x00, 0xff, 0x61, 0x7b}});
    const uint32_t count = static_cast<uint32_t>(withUnknown.size() + 1);
    std::vector<uint8_t> indexPayload = {FPPX2_INDEX_VERSION, FPPX2_INDEX_STRIDE, 0, 0};
    put32(indexPayload, count);
    const uint32_t indexModuleSize = FPPX2_MODULE_HEADER_LEN + FPPX2_INDEX_HEADER_LEN +
                                     FPPX2_INDEX_STRIDE * count;
    uint32_t offset = 6 + indexModuleSize;
    indexPayload.push_back(FPPX2_MODULE_INDEX); put32(indexPayload, 6); put32(indexPayload, indexModuleSize);
    for (const auto& frame : withUnknown) {
        const uint32_t size = FPPX2_MODULE_HEADER_LEN + static_cast<uint32_t>(frame.payload.size());
        indexPayload.push_back(frame.id); put32(indexPayload, offset); put32(indexPayload, size);
        offset += size;
    }
    std::vector<uint8_t> bytes(base.begin(), base.begin() + 6);
    bytes.push_back(FPPX2_MODULE_INDEX); put32(bytes, static_cast<uint32_t>(indexPayload.size()));
    bytes.insert(bytes.end(), indexPayload.begin(), indexPayload.end());
    for (const auto& frame : withUnknown) {
        std::vector<uint8_t> payload = frame.payload;
        if (frame.id == FPPX2_MODULE_CRC32) {
            payload.clear(); put32(payload, fppxCrc32(bytes.data(), bytes.size()));
        }
        bytes.push_back(frame.id); put32(bytes, static_cast<uint32_t>(payload.size()));
        bytes.insert(bytes.end(), payload.begin(), payload.end());
    }
    return bytes;
}

std::vector<V2Frame> readV2Frames(const std::vector<uint8_t>& bytes) {
    std::vector<V2Frame> frames;
    if (bytes.size() < 19 || bytes[6] != FPPX2_MODULE_INDEX) return frames;
    const uint32_t count = get32(bytes, 15);
    for (uint32_t i = 0; i < count; ++i) {
        const size_t entry = 19 + 9 * static_cast<size_t>(i);
        if (entry + 9 > bytes.size()) return {};
        const uint8_t id = bytes[entry];
        const uint32_t offset = get32(bytes, entry + 1), size = get32(bytes, entry + 5);
        if (id == FPPX2_MODULE_INDEX) continue;
        if (size < FPPX2_MODULE_HEADER_LEN || offset + size > bytes.size()) return {};
        const uint32_t payloadSize = get32(bytes, offset + 1);
        if (payloadSize + FPPX2_MODULE_HEADER_LEN != size) return {};
        frames.push_back({id, std::vector<uint8_t>(bytes.begin() + offset + FPPX2_MODULE_HEADER_LEN,
                                                   bytes.begin() + offset + size)});
    }
    return frames;
}

std::vector<uint8_t> withUnknownV2Attribute(std::vector<uint8_t> bytes) {
    if (bytes.size() < 19 || bytes[6] != FPPX2_MODULE_INDEX) return {};
    uint32_t payloadOffset = 0, payloadLength = 0, crcOffset = 0;
    const uint32_t count = get32(bytes, 15);
    for (uint32_t i = 0; i < count; ++i) {
        const size_t entry = 19 + 9 * static_cast<size_t>(i);
        if (entry + 9 > bytes.size()) return {};
        if (bytes[entry] == FPPX2_MODULE_PAYLOAD) {
            payloadOffset = get32(bytes, entry + 1);
            payloadLength = get32(bytes, entry + 5) - FPPX2_MODULE_HEADER_LEN;
        }
        if (bytes[entry] == FPPX2_MODULE_CRC32) crcOffset = get32(bytes, entry + 1);
    }
    if (!payloadOffset || !payloadLength || !crcOffset || payloadOffset + 5 + payloadLength > bytes.size()) return {};
    auto begin = bytes.begin() + payloadOffset + FPPX2_MODULE_HEADER_LEN;
    auto end = begin + payloadLength;
    const std::string token = "\"x\":";
    auto found = std::search(begin, end, token.begin(), token.end());
    if (found == end) return {};
    *(found + 1) = 'z'; // Same-length, formerly unknown outer attribute: {"z":...}.
    set32(bytes, crcOffset + FPPX2_MODULE_HEADER_LEN, fppxCrc32(bytes.data(), crcOffset));
    return bytes;
}

fs::path findRepoRoot() {
    fs::path here = fs::current_path();
    for (int i = 0; i < 8; ++i) {
        if (fs::exists(here / "docs/public/examples/clip-video.fppx")) return here;
        if (here == here.parent_path()) break;
        here = here.parent_path();
    }
    return {};
}
} // namespace

int main() {
    const auto tick = std::chrono::steady_clock::now().time_since_epoch().count();
    tempDir = fs::temp_directory_path() / ("ffmpegpp_fppx3_adversarial_" + std::to_string(tick));
    fs::create_directories(tempDir);

    // V1/legacy public fixture and a frozen-format V2 export remain auto-readable.
    {
        const fs::path root = findRepoRoot();
        CHECK(!root.empty(), "repository fixture root found");
        if (!root.empty()) {
            const fs::path golden = root / "docs/public/examples/clip-video.fppx";
            const auto bytes = readBytes(golden);
            CHECK(bytes.size() > 11 && bytes[4] != FPPX2_MARKER && bytes[4] != FPPX3_MARKER,
                  "public clip-video fixture is a legacy wire golden");
            const auto result = fppxAutoImport(golden.string(), true);
            const std::string reason = result.errors.empty() ? "no diagnostic" : result.errors.front();
            CHECK(result.success && result.formatVersion == 1,
                  std::string("auto-import reads legacy golden and reports format_version 1: " + reason));
        }
    }

    // The export action routes only explicit integer 3 to V3; absent and 2 stay V2.
    {
        const auto path = tempFile("version-route");
        json params = {{"path", path.string()}, {"mode", 1}, {"description", "legacy route"}, {"graph", sampleGraph()}};
        const auto defaultV2 = fppx2Export(params);
        CHECK(defaultV2.success && defaultV2.formatVersion == 2, "missing format_version exports V2");
        auto file = readBytes(path);
        CHECK(file.size() > 6 && file[4] == FPPX2_MARKER, "default format marker remains V2 0xFF");
        const auto v2Read = fppxAutoImport(path.string(), true);
        CHECK(v2Read.success && v2Read.formatVersion == 2, "V2 module golden is still readable through auto-import");
        params["format_version"] = 2;
        const auto explicitV2 = fppx2Export(params);
        CHECK(explicitV2.success && readBytes(path)[4] == FPPX2_MARKER, "explicit integer 2 exports V2");
        const std::vector<uint8_t> sentinel = {0x55, 0x66, 0x77};
        for (const json& invalidVersion : {json(1), json(4), json(3.0), json("3"), json(nullptr)}) {
            writeBytes(path, sentinel);
            params["format_version"] = invalidVersion;
            const auto rejected = fppx2Export(params);
            CHECK(!rejected.success && !rejected.errors.empty(), "unsupported format_version is rejected");
            CHECK(readBytes(path) == sentinel, "invalid version does not replace an existing target");
        }
    }

    // V3 writes/reads typed CBOR, stable edge IDs, unknown block type and all JSON bridge value types.
    {
        const json graph = typedGraph();
        const auto path = tempFile("typed-values");
        const auto file = exportV3(graph, path);
        CHECK(file.size() > FPPX3_HEADER_SIZE + FPPX3_TAG_SIZE && file[4] == FPPX3_MARKER,
              "V3 export has its distinct marker");
        CHECK(get16(file, 5) == FPPX3_VERSION, "V3 carries explicit u16 format version 3");
        CHECK(file[8] == 0, "unencrypted test file exposes the typed body for inspection");
        const json decoded = decodeV3Module(file, FPPX3_MODULE_DOCUMENT);
        CHECK(!decoded.is_discarded() && decoded == graph, "decrypted known document module is typed CBOR and round-trips exactly");
        const size_t bodyStart = FPPX3_HEADER_SIZE;
        const uint32_t bodyLength = get32(file, 16);
        const size_t firstPayload = bodyStart + FPPX3_MODULE_HEADER_SIZE;
        CHECK(bodyLength > FPPX3_MODULE_HEADER_SIZE && (file[firstPayload] >> 5) == 5,
              "known graph payload begins with a CBOR map, not a JSON text object");
        const auto imported = fppxAutoImport(path.string(), true);
        CHECK(imported.success && imported.formatVersion == 3 && imported.isNewFormat,
              "auto-import reports V3 metadata");
        CHECK(imported.graph == graph, "C++ import retains root/node/edge/block metadata and edge identity");
    }

    // Integer range and JSON value domain: large uints, byte strings, NaN and malformed UTF-8 fail closed.
    {
        json graph = sampleGraph();
        graph["nodes"][0]["params"]["too_large"] = static_cast<uint64_t>((std::numeric_limits<int64_t>::max)()) + 1u;
        const auto path = tempFile("uint64-overflow");
        const auto tooLarge = fppx2Export({{"path", path.string()}, {"format_version", 3}, {"mode", 1}, {"graph", graph}});
        CHECK(!tooLarge.success && !fs::exists(path), "uint64 above signed int64 is rejected rather than JSON-double rounded");
        std::string invalidUtf8(1, static_cast<char>(0xff));
        bool utfRejected = false, byteRejected = false, nanRejected = false;
        try { fd::measureFppx3Value(json(invalidUtf8)); } catch (const std::exception&) { utfRejected = true; }
        try { fd::measureFppx3Value(json::binary({0x00, 0xff})); } catch (const std::exception&) { byteRejected = true; }
        try { fd::measureFppx3Value(json(std::numeric_limits<double>::quiet_NaN())); } catch (const std::exception&) { nanRejected = true; }
        CHECK(utfRejected, "invalid UTF-8 text is refused");
        CHECK(byteRejected, "CBOR byte-string values are explicitly unsupported");
        CHECK(nanRejected, "non-finite floating values are refused");
        json badParams = sampleGraph();
        badParams["nodes"][0]["params"] = json::array();
        CHECK(!fppx2Export({{"path", path.string()}, {"format_version", 3}, {"mode", 1}, {"graph", badParams}}).success,
              "non-object node params are rejected instead of normalized");
        json badTypeId = sampleGraph();
        badTypeId["nodes"][0]["type_id"] = json::array();
        CHECK(!fppx2Export({{"path", path.string()}, {"format_version", 3}, {"mode", 1}, {"graph", badTypeId}}).success,
              "type_id array is rejected at the backend contract");
        json badGate = sampleGraph();
        badGate["nodes"][0]["gateType"] = 123;
        CHECK(!fppx2Export({{"path", path.string()}, {"format_version", 3}, {"mode", 1}, {"graph", badGate}}).success,
              "numeric gateType alias is rejected rather than accepted by backend");
    }

    // Limits are independently checked before encoding/decoding large values.
    {
        json atDepth = nullptr;
        for (int i = 0; i < 128; ++i) atDepth = json::array({atDepth});
        bool allowedDepth = true;
        try { (void)fd::measureFppx3Value(atDepth); } catch (...) { allowedDepth = false; }
        CHECK(allowedDepth, "depth 128 boundary is accepted");
        atDepth = json::array({atDepth});
        bool rejectedDepth = false;
        try { (void)fd::measureFppx3Value(atDepth); } catch (const std::exception&) { rejectedDepth = true; }
        CHECK(rejectedDepth, "depth beyond 128 is rejected");
        json tooMany = json::array();
        tooMany.get_ref<json::array_t&>().resize(FPPX3_MAX_VALUES);
        bool rejectedCount = false;
        try { (void)fd::measureFppx3Value(tooMany); } catch (const std::exception&) { rejectedCount = true; }
        CHECK(rejectedCount, "cumulative values including container/key accounting enforce the 1,000,000 limit");
        json tooLarge = {{"blob", std::string(FPPX3_MAX_BODY_BYTES, 'x')}};
        bool rejectedLength = false;
        try { (void)fd::measureFppx3Value(tooLarge); } catch (const std::exception&) { rejectedLength = true; }
        CHECK(rejectedLength, "typed payload size above 16MiB is rejected");
        const auto descPath = tempFile("description-limit");
        const auto descResult = fppx2Export({{"path", descPath.string()}, {"format_version", 3}, {"mode", 1},
                                             {"description", std::string(FPPX3_MAX_DESCRIPTION_BYTES + 1, 'd')},
                                             {"graph", sampleGraph()}});
        CHECK(!descResult.success, "description above 1MiB is rejected");
    }

    // Authenticated V3 covers the entire encrypted body, including the description.
    {
        const auto path = tempFile("encrypted-whole-body");
        const std::string description = "secret-description-must-be-encrypted";
        const auto file = exportV3(sampleGraph(), path, 1, description, true, "qa-password");
        CHECK(file.size() > FPPX3_HEADER_SIZE && file[8] != 0, "encrypted V3 header indicates encryption");
        CHECK(std::search(file.begin(), file.end(), description.begin(), description.end()) == file.end(),
              "description bytes are not exposed in the encrypted V3 file");
        const auto imported = fppxAutoImport(path.string(), true, "qa-password");
        CHECK(imported.success && imported.description == description, "correct password restores description and graph");
        const auto wrongPassword = fppxAutoImport(path.string(), true, "wrong-password");
        CHECK(!wrongPassword.success, "wrong password fails authentication");
        auto tampered = file;
        const size_t bodyStart = FPPX3_HEADER_SIZE + tampered[14] + tampered[15];
        tampered[bodyStart + 10] ^= 0x01;
        const auto tamperedPath = tempFile("encrypted-tamper");
        writeBytes(tamperedPath, tampered);
        CHECK(!fppxAutoImport(tamperedPath.string(), true, "qa-password").success,
              "tampering with the authenticated body fails before usable plaintext is returned");
    }

    // Required modules/capabilities fail closed; optional unknown modules yield diagnostic-only read-only import.
    {
        json graph = sampleGraph();
        std::vector<uint8_t> body;
        appendJsonFrame(body, FPPX3_MODULE_MANIFEST, manifest(1));
        appendJsonFrame(body, FPPX3_MODULE_DESCRIPTION, "unknown optional module");
        appendJsonFrame(body, FPPX3_MODULE_DOCUMENT, graph);
        appendFrame(body, 0x7000, 7, 0, {0xff, 0x00, 0x61, 0x7b}); // opaque bytes are not CBOR-decoded
        const auto optionalPath = tempFile("unknown-optional");
        writeBytes(optionalPath, [&] {
            std::vector<uint8_t> file = {'F','P','P','X',FPPX3_MARKER}; put16(file, 3); file.push_back(1);
            file.push_back(0); file.push_back(0); put32(file,0); file.push_back(0); file.push_back(0);
            put32(file, static_cast<uint32_t>(body.size())); file.insert(file.end(), body.begin(), body.end());
            uint8_t digest[32]; fppx_crypto::sha256(file.data(), file.size(), digest); file.insert(file.end(),digest,digest+32);
            return file;
        }());
        const auto optional = fppxAutoImport(optionalPath.string(), true);
        CHECK(optional.success && optional.readOnly, "unknown optional module imports read-only");
        CHECK(optional.graph.value(FPPX3_READ_ONLY_KEY, false), "read-only flag reaches root graph");
        CHECK(optional.formatExtensions.is_object() && optional.formatExtensions.contains("manifest") &&
              optional.formatExtensions.contains("opaque_modules"), "opaque module diagnostic shape is returned");
        CHECK(optional.formatExtensions["opaque_modules"].size() == 1 &&
              !optional.formatExtensions["opaque_modules"][0].contains("payload"),
              "diagnostic exposes module id/version/size but never pretends to carry opaque bytes");
        const auto original = readBytes(optionalPath);
        const auto refused = fppx2Export({{"path", optionalPath.string()}, {"format_version", 3}, {"mode", 1},
                                          {"graph", optional.graph}, {"format_extensions", optional.formatExtensions}});
        CHECK(!refused.success && readBytes(optionalPath) == original,
              "read-only opaque import cannot be re-exported or overwrite original source");

        body.clear();
        appendJsonFrame(body, FPPX3_MODULE_MANIFEST, manifest(1));
        appendJsonFrame(body, FPPX3_MODULE_DESCRIPTION, "required module");
        appendJsonFrame(body, FPPX3_MODULE_DOCUMENT, graph);
        appendFrame(body, 0x7001, 1, FPPX3_MODULE_REQUIRED, {0x01});
        const auto requiredPath = tempFile("unknown-required");
        std::vector<uint8_t> requiredFile = {'F','P','P','X',FPPX3_MARKER}; put16(requiredFile,3); requiredFile.push_back(1);
        requiredFile.push_back(0); requiredFile.push_back(0); put32(requiredFile,0); requiredFile.push_back(0); requiredFile.push_back(0);
        put32(requiredFile, static_cast<uint32_t>(body.size())); requiredFile.insert(requiredFile.end(),body.begin(),body.end());
        uint8_t digest[32]; fppx_crypto::sha256(requiredFile.data(),requiredFile.size(),digest);
        requiredFile.insert(requiredFile.end(),digest,digest+32); writeBytes(requiredPath,requiredFile);
        CHECK(!fppxAutoImport(requiredPath.string(), true).success, "unknown required module is rejected");

        json withOptionalCapability = manifest(1);
        withOptionalCapability["optional_capabilities"].push_back("future-display-v2");
        const auto capabilityPath = tempFile("unknown-optional-capability");
        writeBytes(capabilityPath, plainV3Document(1, graph, withOptionalCapability));
        const auto cap = fppxAutoImport(capabilityPath.string(), true);
        CHECK(cap.success && cap.readOnly && cap.formatExtensions["manifest"]["optional_capabilities"].size() == 1,
              "unknown optional capability remains read-only with its manifest diagnostic");
        withOptionalCapability["required_capabilities"].push_back("future-execution-v2");
        const auto requiredCapabilityPath = tempFile("unknown-required-capability");
        writeBytes(requiredCapabilityPath, plainV3Document(1, graph, withOptionalCapability));
        CHECK(!fppxAutoImport(requiredCapabilityPath.string(), true).success,
              "unknown required capability is rejected");
    }

    // Every known V3 payload is preflighted: malformed CBOR never reaches permissive JSON decoding.
    {
        const std::vector<std::pair<std::string, std::vector<uint8_t>>> malformed = {
            {"truncated", {0xa1, 0x61, 'x'}},
            {"duplicate-key", {0xa2, 0x61, 'a', 0x01, 0x61, 'a', 0x02}},
            {"non-text-key", {0xa1, 0x01, 0x00}},
            {"indefinite", {0x9f, 0xff}},
            {"byte-string", {0x41, 0x00}},
            {"semantic-tag", {0xc0, 0x00}},
            {"invalid-utf8", {0x61, 0xff}},
            {"non-finite-half", {0xf9, 0x7e, 0x00}},
            {"trailing-data", {0xa0, 0x00}},
        };
        for (const auto& item : malformed) {
            const auto path = tempFile("malformed-" + item.first);
            writeBytes(path, plainV3(1, item.second));
            const auto result = fppxAutoImport(path.string(), true);
            CHECK(!result.success && !result.errors.empty(), "malformed/unsupported CBOR is rejected: " + item.first);
        }
        const auto oversizedHeaderPath = tempFile("oversized-header-length");
        std::vector<uint8_t> fake = {'F','P','P','X',FPPX3_MARKER}; put16(fake,3); fake.push_back(1);
        fake.push_back(0); fake.push_back(0); put32(fake,0); fake.push_back(0); fake.push_back(0);
        put32(fake, static_cast<uint32_t>(FPPX3_MAX_BODY_BYTES + 1));
        uint8_t digest[32]; fppx_crypto::sha256(fake.data(),fake.size(),digest); fake.insert(fake.end(),digest,digest+32);
        writeBytes(oversizedHeaderPath,fake);
        CHECK(!fppxAutoImport(oversizedHeaderPath.string(),true).success, "declared body beyond 16MiB fails before allocation");
    }

    // V2 extensions are read-only on migration: unknown modules and node-attribute additions cannot be silently dropped.
    {
        const auto basePath = tempFile("v2-base");
        const auto baseResult = fppx2Export({{"path", basePath.string()}, {"mode", 1}, {"graph", sampleGraph()}});
        CHECK(baseResult.success, "V2 fixture for migration extension tests is generated");
        if (baseResult.success) {
            const auto base = readBytes(basePath);
            auto unknownModuleFile = rebuildV2(base, readV2Frames(base));
            const auto unknownModulePath = tempFile("v2-unknown-module"); writeBytes(unknownModulePath, unknownModuleFile);
            const auto unknownModule = fppxAutoImport(unknownModulePath.string(), true);
            CHECK(unknownModule.success && unknownModule.formatVersion == 2 && unknownModule.readOnly,
                  "V2 unknown module remains success/read-only rather than editable");
            CHECK(unknownModule.graph.value(FPPX3_READ_ONLY_KEY, false), "V2 unknown module read-only marker crosses into graph");
            CHECK(!fppx2Export({{"path", unknownModulePath.string()}, {"format_version", 3}, {"mode", 1},
                               {"graph", unknownModule.graph}}).success,
                  "V2 unknown module cannot be silently converted to editable V3");

            auto attrFile = withUnknownV2Attribute(base);
            CHECK(!attrFile.empty(), "V2 node attribute extension fixture is mutated without changing lengths");
            if (!attrFile.empty()) {
                const auto attrPath = tempFile("v2-unknown-node-attribute"); writeBytes(attrPath, attrFile);
                const auto attr = fppxAutoImport(attrPath.string(), true);
                CHECK(attr.success && attr.readOnly, "V2 unknown outer node attribute is read-only");
                CHECK(std::find(attr.formatExtensions["reasons"].begin(), attr.formatExtensions["reasons"].end(),
                                json("node_attribute_extension")) != attr.formatExtensions["reasons"].end(),
                      "V2 node attribute read-only reason is surfaced");
                CHECK(!fppx2Export({{"path", attrPath.string()}, {"format_version", 3}, {"mode", 1},
                                   {"graph", attr.graph}}).success,
                      "V2 unknown attribute cannot be silently dropped on V3 migration");
            }
        }
    }

    std::printf("fppx3_adversarial_test: %d passed, %d failed\n", passed, failed);
    std::error_code ec; fs::remove_all(tempDir, ec);
    return failed == 0 ? 0 : 1;
}
