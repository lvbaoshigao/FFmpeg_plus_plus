// V3 document container regression tests. V2/legacy retain their own wire tests.
#include <algorithm>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <limits>
#include <string>
#include <vector>

#include "fppx2.h"
#include "fppx2_format.h"
#include "fppx3.h"
#include "fppx3_cbor.h"
#include "fppx_crypto.h"
#include "fppx_gzip.h"
#include "fppx_import_budget.h"
#include "fppx_validate.h"

using namespace ffmpegpp;
namespace fs = std::filesystem;
namespace fd = ffmpegpp::fppx_detail;
static int passed = 0, failed = 0;
#define CHECK(value, text) do { if (value) ++passed; else { ++failed; std::printf("FAIL line %d: %s\n", __LINE__, text); } } while (0)

static fs::path directory;
static fs::path path(const char* name) { return directory / name; }
static std::vector<uint8_t> readBytes(const fs::path& p) {
    std::ifstream input(p, std::ios::binary);
    return {std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>()};
}
static void writeBytes(const fs::path& p, const std::vector<uint8_t>& bytes) {
    std::ofstream output(p, std::ios::binary);
    output.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
}
static uint32_t u32(const uint8_t* p) {
    return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | p[3];
}
static void put16(std::vector<uint8_t>& out, uint16_t v) { out.push_back(v >> 8); out.push_back(v); }
static void put32(std::vector<uint8_t>& out, uint32_t v) {
    for (int i = 24; i >= 0; i -= 8) out.push_back(v >> i);
}
static void patch32(std::vector<uint8_t>& out, size_t at, uint32_t v) {
    for (int i = 0; i < 4; ++i) out[at + i] = static_cast<uint8_t>(v >> (24 - 8 * i));
}
static void rehashPlain(std::vector<uint8_t>& file) {
    uint8_t digest[32];
    fppx_crypto::sha256(file.data(), file.size() - 32, digest);
    std::copy(digest, digest + 32, file.end() - 32);
}
static std::vector<uint8_t> v2Payload(const std::vector<uint8_t>& file) {
    for (size_t p = 6; p + 5 <= file.size();) {
        const auto length = u32(file.data() + p + 1);
        if (length > file.size() - p - 5) return {};
        if (file[p] == 3) return {file.begin() + p + 5, file.begin() + p + 5 + length};
        p += 5 + length;
    }
    return {};
}
static std::vector<uint8_t> v2Envelope(const std::vector<uint8_t>& payload, bool opaque = false) {
    std::vector<uint8_t> file = {'F', 'P', 'P', 'X', 0xff, 1};
    auto frame = [&](uint8_t id, const std::vector<uint8_t>& bytes) {
        file.push_back(id); put32(file, static_cast<uint32_t>(bytes.size()));
        file.insert(file.end(), bytes.begin(), bytes.end());
    };
    frame(1, {}); frame(2, {0}); frame(3, payload);
    if (opaque) frame(0x70, {0, 1, 2, 3});
    const auto crc = fppxCrc32(file.data(), file.size());
    file.push_back(4); put32(file, 4); put32(file, crc); frame(0xff, {});
    return file;
}
static void alterFirstV2Attribute(std::vector<uint8_t>& payload, const char* field, const json& value) {
    const size_t skip = 8 + 9 * u32(payload.data() + 4);
    size_t position = skip + 4 + 16;
    const size_t recordLengthAt = position;
    const auto recordLength = u32(payload.data() + position);
    position += 8; // record length and file ID
    for (int block = 0; block < 4; ++block) position += 4 + u32(payload.data() + position);
    const size_t attrLengthAt = position;
    const auto length = u32(payload.data() + position);
    position += 4;
    auto attribute = json::parse(payload.begin() + position, payload.begin() + position + length);
    attribute[field] = value;
    const auto text = attribute.dump();
    payload.erase(payload.begin() + position, payload.begin() + position + length);
    payload.insert(payload.begin() + position, text.begin(), text.end());
    patch32(payload, attrLengthAt, static_cast<uint32_t>(text.size()));
    patch32(payload, recordLengthAt, static_cast<uint32_t>(recordLength - length + text.size()));
}
static json graph() {
    return {{"nodes", json::array({
        {{"id", "n1"}, {"type", "futureNode"}, {"type_id", "340282366920938463463374607431768211455"},
         {"params", {{"future", json::array({true, nullptr, -17, 2.5, "中文"})}}},
         {"x", 1.5}, {"y", -2}, {"future_node", {{"v", 2}}}},
        {{"id", "n2"}, {"type", "plugin"}, {"params", json::object()}, {"x", 0}, {"y", 0}}
    })}, {"connections", json::array({{{"id", "stable-edge-id"}, {"from", "n1"}, {"to", "n2"},
        {"kind", "future-event"}, {"fromPort", "main"}, {"toPort", "left"}, {"order", 0},
        {"future_edge", {{"color", "cyan"}}}}})},
        {"logicBlocks", json::array({{{"id", "b1"}, {"type", "futureBlock"}, {"name", "草稿"},
          {"params", {{"selections", "unknown block semantics remain opaque"}}},
          {"childNodeIds", json::array({"n1"})}, {"future_block", true}}})},
        {"future_graph", {{"identity", "kept"}, {"version", 14}}}};
}
static json executableGraph() {
    return {{"nodes", json::array({
        {{"id", "a"}, {"type", "start"}, {"params", {{"file_media_type", "video"}}}},
        {{"id", "z"}, {"type", "output"}, {"params", json::object()}}
    })}, {"connections", json::array({{{"id", "e"}, {"from", "a"}, {"to", "z"}, {"kind", "data"}}})},
        {"logicBlocks", json::array()}};
}
static Fppx2Result exportV3(const json& value, const fs::path& p, bool encrypted = false, int algo = 2) {
    return fppx2Export({{"format_version", 3}, {"path", p.u8string()}, {"mode", 1},
        {"graph", value}, {"description", "private description 中文"}, {"encrypted", encrypted},
        {"password", encrypted ? "correct password" : ""}, {"encrypt_algo", algo}});
}
static bool rejectsCbor(const std::vector<uint8_t>& data) {
    try { fd::ImportScope scope; fd::parseFppx3Cbor(data.data(), data.size()); return false; }
    catch (const std::exception&) { return true; }
}

int main() {
    directory = fs::temp_directory_path() / ("ffmpegpp_fppx3_" + fd::genUuid());
    fs::create_directory(directory);
    const auto original = graph();
    {
        auto exported = exportV3(original, path("plain.fppx"));
        CHECK(exported.success, "V3 accepts incomplete/unknown/missing-plugin documents");
        CHECK(exported.formatVersion == 3 && exported.isNewFormat, "export metadata identifies V3");
        auto imported = fppxAutoImport(path("plain.fppx").u8string(), false);
        CHECK(imported.success && imported.graph == original, "all graph and unknown fields round-trip exactly");
        CHECK(imported.formatVersion == 3 && imported.isNewFormat && !imported.readOnly, "import metadata identifies writable V3");
        CHECK(imported.toJson()["format_version"] == 3 && imported.toJson()["read_only"] == false, "API exposes metadata");
        auto bytes = readBytes(path("plain.fppx"));
        CHECK(bytes.size() >= 52 && bytes[4] == FPPX3_MARKER && bytes[5] == 0 && bytes[6] == 3, "distinct marker plus explicit V3 version");
        size_t offset = FPPX3_HEADER_SIZE;
        CHECK(bytes[offset] == 0 && bytes[offset + 1] == 1 && (bytes[offset + 9] >> 5) == 5, "manifest is binary CBOR map");
        offset += 9 + u32(bytes.data() + offset + 5);
        offset += 9 + u32(bytes.data() + offset + 5);
        const auto length = u32(bytes.data() + offset + 5);
        const auto decoded = fd::parseFppx3Cbor(bytes.data() + offset + 9, length);
        CHECK(decoded == original, "document frame stores complete typed CBOR graph");
        const auto dumped = original.dump();
        CHECK(std::search(bytes.begin(), bytes.end(), dumped.begin(), dumped.end()) == bytes.end(), "file does not contain a JSON document payload");
        bytes.back() ^= 1;
        writeBytes(path("bad-digest.fppx"), bytes);
        CHECK(!fppxAutoImport(path("bad-digest.fppx").u8string(), false).success, "plain digest corruption fails");
    }
    {
        json empty = {{"nodes", json::array()}};
        CHECK(exportV3(empty, path("empty.fppx")).success, "empty unfinished graph can be saved");
        auto bad = original;
        bad["nodes"][0]["params"] = json::array();
        CHECK(!exportV3(bad, path("plain.fppx")).success, "V3 rejects node params array");
        CHECK(fppxAutoImport(path("plain.fppx").u8string(), false).graph == original, "failed export preserves previous file");
        bad = original; bad["nodes"][1]["id"] = "n1";
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "duplicate node ID fails");
        bad = original; bad["connections"].push_back(bad["connections"][0]);
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "duplicate edge ID fails");
        bad = original; bad["connections"][0]["to"] = "missing";
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "dangling edge fails");
        bad = original; bad["logicBlocks"][0]["childNodeIds"] = json::array({"missing"});
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "dangling block child fails");
        bad = original; bad["logicBlocks"][0]["params"] = json::array();
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "block params array fails");
        for (const json& wrong : {json::array(), json::object(), json(nullptr), json(1.25)}) {
            bad = original; bad["nodes"][0]["type_id"] = wrong;
            CHECK(!exportV3(bad, path("invalid.fppx")).success, "known type_id must be integer or exact string");
        }
        bad = original; bad["nodes"][0]["gateType"] = 123;
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "historical gateType alias must be string");
        bad = original; bad["connections"][0]["fromPort"] = nullptr;
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "explicit null port rejected consistently with Dart");
        bad = original; bad["connections"][0]["order"] = nullptr;
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "explicit null order rejected consistently with Dart");
        bad = original; bad["connections"][0]["fromPort"] = "";
        bad["nodes"][0]["width"] = "unknown metadata remains typed";
        CHECK(exportV3(bad, path("unknown-fields.fppx")).success, "unknown node fields and empty named port are preservable");
        CHECK(exportV3(json::object(), path("defaults.fppx")).success, "missing graph arrays match model defaults");
        bad = original; bad["nodes"][0]["x"] = std::numeric_limits<double>::infinity();
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "infinite coordinate fails");
        bad = original; bad["future_graph"]["nan"] = std::numeric_limits<double>::quiet_NaN();
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "non-finite unknown fields fail");
        bad = original; bad["future_graph"]["integer"] = (std::numeric_limits<uint64_t>::max)();
        CHECK(!exportV3(bad, path("invalid.fppx")).success, "uint64 outside int64 API domain fails");
        bad = original; bad["future_graph"]["min"] = (std::numeric_limits<int64_t>::min)();
        bad["future_graph"]["max"] = (std::numeric_limits<int64_t>::max)();
        CHECK(exportV3(bad, path("int64.fppx")).success, "int64 extrema supported");
        CHECK(fppxAutoImport(path("int64.fppx").u8string(), false).graph == bad, "int64 extrema preserved");
    }
    for (int algo : {1, 2}) {
        const auto target = path(algo == 1 ? "aes128.fppx" : "aes256.fppx");
        CHECK(exportV3(original, target, true, algo).success, "V3 AES export succeeds");
        auto waiting = fppxAutoImport(target.u8string(), false);
        CHECK(!waiting.success && waiting.needPassword && waiting.errors.empty() && waiting.formatVersion == 3, "passwordless encrypted import requests password");
        CHECK(!fppxAutoImport(target.u8string(), false, "wrong").success, "wrong password fails authentication");
        auto imported = fppxAutoImport(target.u8string(), false, "correct password");
        CHECK(imported.success && imported.graph == original && imported.encrypted, "V3 encrypted graph round-trips");
        const auto bytes = readBytes(target);
        const std::string description = "private description 中文";
        CHECK(std::search(bytes.begin(), bytes.end(), description.begin(), description.end()) == bytes.end(), "description is inside encrypted body");
        auto tampered = bytes; tampered[7] = 2;
        writeBytes(path("tamper.fppx"), tampered);
        auto result = fppxAutoImport(path("tamper.fppx").u8string(), false, "correct password");
        CHECK(!result.success && !result.errors.empty() && result.errors[0].find("口令错误") != std::string::npos, "mode is authenticated before document parse");
        tampered = bytes; tampered[52 + 9] ^= 1;
        writeBytes(path("tamper.fppx"), tampered);
        CHECK(!fppxAutoImport(path("tamper.fppx").u8string(), false, "correct password").success, "encrypted body tampering fails");
        CHECK(exportV3(original, path("fresh.fppx"), true, algo).success && readBytes(path("fresh.fppx")) != bytes, "fresh salt/IV change ciphertext");
    }
    {
        const json items = json::array({{{"key", "future-option"}, {"params", {{"v", json::array({1, false, nullptr})}}},
                                       {"enabled", false}, {"future_item", {{"keep", true}}}}});
        auto exported = fppx2Export({{"format_version", 3}, {"path", path("quick.fppx").u8string()},
                                    {"mode", 2}, {"quick_items", items}});
        CHECK(exported.success, "quick items use V3 binary module");
        CHECK(fppxAutoImport(path("quick.fppx").u8string(), false).quickItems == items, "unknown quick item fields preserved");
        auto bad = items; bad[0]["params"] = json::array();
        CHECK(!fppx2Export({{"format_version", 3}, {"path", path("bad-quick.fppx").u8string()},
                           {"mode", 2}, {"quick_items", bad}}).success, "quick params must be object");
    }
    {
        auto file = readBytes(path("plain.fppx"));
        file.resize(file.size() - 32);
        put16(file, 400); put16(file, 7); file.push_back(0); put32(file, 4);
        file.insert(file.end(), {0x00, 0x01, 0xfe, 0xff});
        patch32(file, 16, static_cast<uint32_t>(file.size() - FPPX3_HEADER_SIZE));
        file.resize(file.size() + 32);
        rehashPlain(file);
        writeBytes(path("optional.fppx"), file);
        auto imported = fppxAutoImport(path("optional.fppx").u8string(), false);
        CHECK(imported.success && imported.readOnly && imported.graph[FPPX3_READ_ONLY_KEY] == true, "unknown optional module is explicitly read-only");
        CHECK(imported.formatExtensions["opaque_modules"][0] == json({{"id", 400}, {"version", 7}, {"size", 4}}), "opaque module metadata is diagnostic only");
        CHECK(imported.toJson()["read_only"] == true && imported.toJson()["format_extensions"].is_object(), "readonly diagnostics exposed through API");
        CHECK(!exportV3(imported.graph, path("readonly-copy.fppx")).success, "readonly graph marker blocks accidental loss");
        const auto moduleOffset = file.size() - 32 - 13;
        file[moduleOffset + 4] = 1;
        rehashPlain(file);
        writeBytes(path("required.fppx"), file);
        CHECK(!fppxAutoImport(path("required.fppx").u8string(), true).success, "unknown required module fails even when forced");
    }
    {
        CHECK(rejectsCbor({0x9b, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff}), "declared giant array rejected before DOM allocation");
        CHECK(rejectsCbor({0xa2, 0x61, 'x', 1, 0x61, 'x', 2}), "duplicate map key rejected");
        CHECK(rejectsCbor({0xa1, 0x01, 0x00}), "map key must be text");
        CHECK(rejectsCbor({0x9f, 0xff}), "indefinite array rejected");
        CHECK(rejectsCbor({0x40}), "byte string outside JSON value domain rejected");
        CHECK(rejectsCbor({0xf7}), "undefined rejected");
        CHECK(rejectsCbor({0xc0, 0x00}), "tag rejected");
        CHECK(rejectsCbor({0xf9, 0x7c, 0x00}), "half precision infinity rejected");
        CHECK(rejectsCbor({0x61, 0xff}), "invalid UTF8 rejected");
        CHECK(rejectsCbor({0x1b, 0x80, 0, 0, 0, 0, 0, 0, 0}), "unsigned above signed int64 rejected");
        std::vector<uint8_t> deep(129, 0x81); deep.push_back(0xf6);
        CHECK(rejectsCbor(deep), "depth limit checked before decoding");
        auto large = original; large["padding"] = std::string(FPPX3_MAX_BODY_BYTES, 'p');
        CHECK(!exportV3(large, path("oversize.fppx")).success, "oversize document rejected without publishing");
        auto depth = json::array(); for (int i = 0; i < 130; ++i) depth = json::array({std::move(depth)});
        auto bad = original; bad["nested"] = std::move(depth);
        CHECK(!exportV3(bad, path("deep.fppx")).success, "export depth checked before serialization");
        fd::ImportScope cancelled([] { return true; });
        CHECK(!fppxAutoImport(path("plain.fppx").u8string(), false).success, "V3 import honors cancellation");
    }
    {
        const auto value = executableGraph();
        auto exported = fppx2Export({{"path", path("v2.fppx").u8string()}, {"graph", value}});
        CHECK(exported.success && exported.formatVersion == 2, "default export remains V2");
        CHECK(readBytes(path("v2.fppx"))[4] == FPPX2_MARKER, "frozen V2 marker unchanged");
        auto imported = fppx2Import(path("v2.fppx").u8string(), false);
        CHECK(imported.success && imported.formatVersion == 2 && imported.isNewFormat, "direct V2 import metadata correct");
        CHECK(fppxAutoImport(path("v2.fppx").u8string(), false).success, "auto reads old V2");
        CHECK(!imported.readOnly, "ordinary V2 remains editable and migratable");
        auto payload = v2Payload(readBytes(path("v2.fppx")));
        writeBytes(path("v2-opaque.fppx"), v2Envelope(payload, true));
        auto readOnly = fppxAutoImport(path("v2-opaque.fppx").u8string(), false);
        CHECK(readOnly.success && readOnly.readOnly && readOnly.graph[FPPX3_READ_ONLY_KEY] == true, "V2 unknown module makes migration read-only");
        CHECK(readOnly.formatExtensions["source_format_version"] == 2 &&
              readOnly.formatExtensions["opaque_modules"][0] == json({{"id", 0x70}, {"size", 4}}), "V2 diagnostic shape identifies skipped opaque module");
        CHECK(!exportV3(readOnly.graph, path("lost-v2.fppx")).success, "V2 opaque source cannot silently migrate to V3");
        CHECK(!fppx2Export({{"path", path("lost-v2.fppx").u8string()}, {"graph", readOnly.graph}}).success, "V2 writer honors readonly graph marker");
        CHECK(!fppxLegacyExport({{"path", path("lost-v2.fppx").u8string()}, {"graph", readOnly.graph}}).success, "legacy writer honors readonly graph marker");
        alterFirstV2Attribute(payload, "future_node_field", json({{"retain_in_source", true}}));
        writeBytes(path("v2-attribute.fppx"), v2Envelope(payload));
        readOnly = fppxAutoImport(path("v2-attribute.fppx").u8string(), false);
        CHECK(readOnly.success && readOnly.readOnly && readOnly.graph[FPPX3_READ_ONLY_KEY] == true, "V2 ignored outer attribute blocks lossy V3 migration");
        payload = v2Payload(readBytes(path("v2.fppx")));
        alterFirstV2Attribute(payload, "params", json::array());
        writeBytes(path("v2-array-params.fppx"), v2Envelope(payload));
        CHECK(!fppxAutoImport(path("v2-array-params.fppx").u8string(), false).success, "V2 malformed params array import rejected after valid CRC");
        for (int version : {1, 2, 3}) {
            const json readOnlyParams = {{"path", path("readonly-param.fppx").u8string()}, {"graph", value}, {"read_only", true}, {"format_version", version}};
            CHECK(!(version == 1 ? fppxLegacyExport(readOnlyParams) : fppx2Export(readOnlyParams)).success, "all write entry points honor params.read_only");
        }
        CHECK(fppxLegacyExport({{"path", path("legacy.fppx").u8string()}, {"graph", value}}).formatVersion == 1, "legacy export metadata correct");
        imported = fppxLegacyImport(path("legacy.fppx").u8string());
        CHECK(imported.success && imported.formatVersion == 1 && !imported.isNewFormat, "direct legacy read stays compatible");
        CHECK(fppxAutoImport(path("legacy.fppx").u8string(), false).success, "auto reads legacy");
        auto bad = value; bad["nodes"][1]["params"] = json::array();
        CHECK(!fppx2Export({{"path", path("bad-v2.fppx").u8string()}, {"graph", bad}}).success, "V2 params=[] export loophole closed");
        CHECK(!fppx2Export({{"path", path("bad-v2.fppx").u8string()}, {"mode", 2},
            {"quick_items", json::array({{{"key", "x"}, {"params", json::array()}}})}}).success, "V2 quick params array rejected");
        CHECK(!fppx2Export({{"format_version", 3.0}, {"path", path("invalid-version.fppx").u8string()}, {"graph", value}}).success, "format version must be integer");
        CHECK(!fppx2Export({{"format_version", 4}, {"path", path("invalid-version.fppx").u8string()}, {"graph", value}}).success, "future unsupported format rejected");
    }
    CHECK(fd::importBudgetBytesInUse() == 0, "quota leases release after successful and rejected imports");
    std::printf("fppx3_test: %d passed, %d failed\n", passed, failed);
    std::error_code ignored;
    fs::remove_all(directory, ignored);
    return failed ? 1 : 0;
}
