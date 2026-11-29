// FPPX 配置文件模块单元测试
// 构建：cmake -DFFMPEGPP_BUILD_TESTS=ON .. && cmake --build . && ctest
// 覆盖：gzip 往返 / v2 导出导入往返 / 未知 ID 强制导入 / CRC 损坏 / 截断 /
//       尾随垃圾 / 张冠李戴 / 图语义校验 / 快速模式 / 旧版格式迁移

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "fppx2.h"
#include "fppx2_format.h"
#include "fppx_crypto.h"
#include "fppx_atomic_file.h"
#include <limits>
#include "fppx_gzip.h"
#include "fppx_validate.h"
#include "node_registry.h"

using json = nlohmann::json;
using namespace ffmpegpp;

namespace fs = std::filesystem;

static int g_failed = 0;
static int g_passed = 0;

#define CHECK(cond, msg)                                                     \
    do {                                                                     \
        if (cond) {                                                          \
            ++g_passed;                                                      \
        } else {                                                             \
            ++g_failed;                                                      \
            std::printf("  [FAIL] %s\n    (line %d)\n", msg, __LINE__);      \
        }                                                                    \
    } while (0)

static fs::path tmpFile(const std::string& name) {
    fs::path dir = fs::temp_directory_path() / "ffmpegpp_fppx_test";
    fs::create_directories(dir);
    return dir / name;
}

static std::vector<uint8_t> readBin(const fs::path& p) {
    std::ifstream f(p, std::ios::binary);
    return std::vector<uint8_t>((std::istreambuf_iterator<char>(f)),
                                std::istreambuf_iterator<char>());
}

// 最小合法图：start → avProcess → output
static json sampleGraph() {
    return {
        {"nodes",
         json::array({
             {{"id", "uuid-a"}, {"type", "start"}, {"params", {{"file_media_type", "video"}}},
              {"x", 0.0}, {"y", 0.0}},
             {{"id", "uuid-b"}, {"type", "avProcess"},
              {"params", {{"video_codec", "h264"}, {"preset", "medium"}}},
              {"x", 100.0}, {"y", 50.0}},
             {{"id", "uuid-c"}, {"type", "output"}, {"params", json::object()},
              {"x", 200.0}, {"y", 0.0}},
         })},
        {"connections",
         json::array({
             {{"id", "k1"}, {"from", "uuid-a"}, {"to", "uuid-b"}, {"kind", "data"}},
             {{"id", "k2"}, {"from", "uuid-b"}, {"to", "uuid-c"}, {"kind", "data"}},
         })},
        {"logicBlocks", json::array()},
    };
}

static Fppx2Result exportGraph(const json& graph, const std::string& path,
                               const std::string& desc = "测试配置") {
    return fppx2Export({{"path", path}, {"mode", 1}, {"description", desc}, {"graph", graph}});
}

int main() {
    setvbuf(stdout, nullptr, _IONBF, 0); // 崩溃时也能看到已打印的进度
    std::printf("== fppx test ==\n");

    // ── 1. gzip 往返 ──
    {
        std::string src = "FPPX gzip round-trip 中文内容 0123456789";
        std::vector<uint8_t> gz = gzipCompress(reinterpret_cast<const uint8_t*>(src.data()),
                                               src.size());
        CHECK(!gz.empty(), "gzip 压缩成功");
        CHECK(gz[0] == 0x1F && gz[1] == 0x8B, "gzip 魔数正确");
        std::vector<uint8_t> out;
        std::string err;
        CHECK(gzipDecompress(gz.data(), gz.size(), out, err), "gzip 解压成功");
        CHECK(std::string(out.begin(), out.end()) == src, "gzip 往返内容一致");

        auto trailingDeflate = gz;
        trailingDeflate.insert(trailingDeflate.end() - 8, {0x00, 0x12, 0x34});
        CHECK(!gzipDecompress(trailingDeflate.data(), trailingDeflate.size(), out, err),
              "deflate 流与 gzip 尾之间夹带字节被拒绝");
        auto concatenated = gz;
        concatenated.insert(concatenated.end(), gz.begin(), gz.end());
        CHECK(!gzipDecompress(concatenated.data(), concatenated.size(), out, err),
              "单配置 gzip 拒绝被忽略的额外 member");
        auto reservedFlags = gz;
        reservedFlags[3] |= 0x20;
        CHECK(!gzipDecompress(reservedFlags.data(), reservedFlags.size(), out, err),
              "gzip 头保留 flags 被拒绝");
        auto headerCrc = gz;
        headerCrc[3] |= 0x02;
        const uint32_t hcrc = fppxCrc32(headerCrc.data(), 10);
        headerCrc.insert(headerCrc.begin() + 10, {static_cast<uint8_t>(hcrc),
                                                static_cast<uint8_t>(hcrc >> 8)});
        CHECK(gzipDecompress(headerCrc.data(), headerCrc.size(), out, err) &&
                  std::string(out.begin(), out.end()) == src,
              "合法 FHCRC gzip 头与内容被接受");
        headerCrc[10] ^= 1;
        CHECK(!gzipDecompress(headerCrc.data(), headerCrc.size(), out, err),
              "错误 FHCRC gzip 头被拒绝");
        for (size_t length : {size_t(0), size_t(1), size_t(7), size_t(1024), size_t(40000)}) {
            std::vector<uint8_t> plain(length);
            for (size_t i = 0; i < length; ++i) plain[i] = static_cast<uint8_t>((i * 131) ^ (i >> 3));
            const auto compressed = gzipCompress(plain.data(), plain.size());
            CHECK(gzipDecompress(compressed.data(), compressed.size(), out, err) && out == plain,
                  "严格 gzip 输入消费检查保留空流及不同大小合法流兼容性");
        }

        // A forged trailer must not make a short inflate appear padded to ISIZE.
        std::vector<uint8_t> badSize = gzipCompress(
            reinterpret_cast<const uint8_t*>("abc"), 3);
        CHECK(badSize.size() >= 18, "gzip 异常 ISIZE 用例生成成功");
        if (badSize.size() >= 18) {
            const uint8_t padded[] = {'a', 'b', 'c', 0};
            const uint32_t forgedCrc = fppxCrc32(padded, sizeof(padded));
            const size_t trailer = badSize.size() - 8;
            for (int i = 0; i < 4; ++i)
                badSize[trailer + i] = static_cast<uint8_t>(forgedCrc >> (i * 8));
            badSize[trailer + 4] = 4;
            badSize[trailer + 5] = 0;
            badSize[trailer + 6] = 0;
            badSize[trailer + 7] = 0;
            std::vector<uint8_t> badOut;
            std::string badErr;
            CHECK(!gzipDecompress(badSize.data(), badSize.size(), badOut, badErr),
                  "ISIZE 大于实际解压长度的伪造 gzip 被拒绝");
        }
    }

    // ── 2. v2 导出 → 导入往返 ──
    {
        fs::path p = tmpFile("round.fppx");
        Fppx2Result ex = exportGraph(sampleGraph(), p.string());
        CHECK(ex.success, (std::string("v2 导出成功: ") +
                           (ex.errors.empty() ? "" : ex.errors.front()))
                              .c_str());
        CHECK(fs::exists(p) && fs::file_size(p) > 6, "导出文件非空");

        // 文件头：FPPX + FF + 01
        std::vector<uint8_t> bytes = readBin(p);
        CHECK(bytes.size() >= 6 && std::memcmp(bytes.data(), FPPX_MAGIC, 4) == 0, "魔数 FPPX");
        CHECK(bytes[4] == 0xFF, "第 5 字节为重构版标记 0xFF");
        CHECK(bytes[5] == 0x01, "模式为节点编辑器 0x01");

        Fppx2Result im = fppx2Import(p.string(), false);
        CHECK(im.success, (std::string("v2 导入成功: ") +
                           (im.errors.empty() ? "" : im.errors.front()))
                              .c_str());
        CHECK(im.mode == 1, "导入模式 0x01");
        CHECK(im.description == "测试配置", "介绍文本往返一致");
        CHECK(im.unknownTypeIds.empty(), "无未知节点");
        if (im.success && im.graph.is_object()) {
            json g = im.graph;
            CHECK(g["nodes"].size() == 3, "节点数往返一致");
            CHECK(g["connections"].size() == 2, "连线数往返一致");
            // UUID 与类型映射稳定
            bool ok = false;
            for (const auto& n : g["nodes"]) {
                if (n["id"] == "uuid-b" && n["type"] == "avProcess") ok = true;
            }
            CHECK(ok, "节点 id/type 往返稳定");
            // 连线方向
            ok = false;
            for (const auto& c : g["connections"]) {
                if (c["from"] == "uuid-a" && c["to"] == "uuid-b" && c["kind"] == "data") ok = true;
            }
            CHECK(ok, "数据连线方向正确");
        }
    }

    // ── 3. 未知节点 ID：确认门 + 强制导入 + 往返保留 ──
    {
        json g = sampleGraph();
        g["nodes"].push_back({{"id", "uuid-x"}, {"type", "unknown"}, {"type_id", 19243},
                              {"params", json::object()}, {"x", 300.0}, {"y", 0.0}});
        // unknown 不参与数据流，加一条控制连线避免"缺数据输入"误报
        g["connections"].push_back(
            {{"id", "k3"}, {"from", "uuid-b"}, {"to", "uuid-x"}, {"kind", "control"}});

        fs::path p = tmpFile("unknown.fppx");
        Fppx2Result ex = exportGraph(g, p.string());
        CHECK(ex.success, "含未知节点仍可导出（原样保留）");

        Fppx2Result im0 = fppx2Import(p.string(), false);
        CHECK(im0.success, "未强制导入返回 success（用于弹确认框）");
        CHECK(im0.graph.is_null(), "未强制导入时不出图");
        CHECK(im0.unknownTypeIds.size() == 1 && im0.unknownTypeIds[0] == "19243",
              "未知 ID 以十进制串返回 19243");

        Fppx2Result im1 = fppx2Import(p.string(), true);
        CHECK(im1.success && im1.graph.is_object(), "强制导入成功出图");
        CHECK(im1.forced, "forced 标记为 true");
        bool found = false;
        for (const auto& n : im1.graph["nodes"]) {
            if (n["type"] == "unknown" && n["type_id"] == 19243) found = true;
        }
        CHECK(found, "强制导入后未知节点保留 type_id 19243");

        // 强制导入的图再导出 → 再导入，ID 仍保留
        fs::path p2 = tmpFile("unknown_rt.fppx");
        Fppx2Result ex2 = exportGraph(im1.graph, p2.string());
        CHECK(ex2.success, "含未知节点的图再次导出成功");
        Fppx2Result im2 = fppx2Import(p2.string(), true);
        found = false;
        for (const auto& n : im2.graph["nodes"]) {
            if (n["type"] == "unknown" && n["type_id"] == 19243) found = true;
        }
        CHECK(found, "二次往返后未知 ID 仍为 19243");
    }

    // Plugin carrier survives file round trips without an installed runtime.
    {
        json g = sampleGraph();
        json snapshot = {
            {"id", "flip"}, {"name", "Video flip"}, {"fun", "Flip video"},
            {"IsLogic", false}, {"IO", {{"inputs", 1}, {"outputs", 1}}},
            {"input_types", json::array({"video"})}, {"output_type", "video"},
            {"schema_version", 1}, {"fields", json::array()}
        };
        json envelope = {{"id", "org.ffmpegpp.flip"}, {"node", "flip"},
            {"version", "1.0.0"}, {"schema_version", 1}, {"snapshot", snapshot}};
        g["nodes"][1]["type"] = "plugin";
        g["nodes"][1]["params"] = {{"_plugin", envelope}, {"values", {{"axis", "vertical"}}}};
        const auto* spec = findTypeByName("plugin");
        CHECK(spec && spec->id == makeTypeId(0x33), "插件承载类型固定 ID 0x33");
        const auto path = tmpFile("plugin_node.fppx");
        const auto exported = exportGraph(g, path.string());
        CHECK(exported.success, "无需安装插件即可保存带端口快照的插件图");
        const auto imported = fppx2Import(path.string(), false);
        CHECK(imported.success && imported.graph.is_object(), "插件图可正常导入");
        CHECK(imported.unknownTypeIds.empty(), "插件承载类型由注册表识别");
        if (imported.graph.is_object()) {
            CHECK(imported.graph["nodes"][1]["type"] == "plugin", "插件承载类型未降级");
            CHECK(imported.graph["nodes"][1]["params"] == g["nodes"][1]["params"],
                  "插件身份、版本、快照及私有参数完整保留");
            const auto again = exportGraph(imported.graph, tmpFile("plugin_node_again.fppx").string());
            CHECK(again.success, "插件节点再次导出成功");
        }
        json controlled = g;
        controlled["nodes"].push_back({{"id", "gate"}, {"type", "start"},
            {"gate", "const1"}, {"params", json::object()}, {"x", 10}, {"y", 10}});
        controlled["connections"].push_back({{"from", "gate"}, {"to", "uuid-b"}, {"kind", "control"}});
        CHECK(!exportGraph(controlled, tmpFile("plugin_no_control.fppx").string()).success,
              "IsLogic=false 的插件节点拒绝控制线");
        json mismatch = g;
        mismatch["nodes"][1]["params"]["_plugin"]["snapshot"]["input_types"] = json::array({"audio"});
        CHECK(!exportGraph(mismatch, tmpFile("plugin_bad_media.fppx").string()).success,
              "插件快照端口参与文件媒体兼容校验");
        json multi = g;
        multi["nodes"][1]["params"]["_plugin"]["snapshot"]["IO"]["outputs"] = 2;
        CHECK(!exportGraph(multi, tmpFile("plugin_multi_port.fppx").string()).success,
              "插件 v1 拒绝多端口快照");
    }
    // ── 4. CRC 损坏 / 截断 / 尾随垃圾 ──
    {
        fs::path p = tmpFile("crc.fppx");
        CHECK(exportGraph(sampleGraph(), p.string()).success, "CRC 用例导出成功");
        std::vector<uint8_t> bytes = readBin(p);
        // 翻转载荷中间一个字节（保正头部合法）
        bytes[bytes.size() / 2] ^= 0xFF;
        fs::path bad = tmpFile("crc_bad.fppx");
        { std::ofstream f(bad, std::ios::binary); f.write((const char*)bytes.data(), bytes.size()); }
        Fppx2Result im = fppx2Import(bad.string(), false);
        CHECK(!im.success, "CRC 损坏被拒绝");
        bool crcMsg = false;
        for (const auto& e : im.errors)
            if (e.find("CRC32") != std::string::npos) crcMsg = true;
        CHECK(crcMsg, "错误信息提及 CRC32");

        // 截断
        std::vector<uint8_t> cut(bytes.begin(), bytes.begin() + bytes.size() / 2);
        fs::path cutp = tmpFile("cut.fppx");
        { std::ofstream f(cutp, std::ios::binary); f.write((const char*)cut.data(), cut.size()); }
        Fppx2Result imCut = fppx2Import(cutp.string(), false);
        CHECK(!imCut.success, "截断文件被拒绝");

        // 尾随垃圾
        std::vector<uint8_t> tail = readBin(p);
        tail.push_back(0x00);
        tail.push_back(0x01);
        fs::path tailp = tmpFile("tail.fppx");
        { std::ofstream f(tailp, std::ios::binary); f.write((const char*)tail.data(), tail.size()); }
        Fppx2Result imTail = fppx2Import(tailp.string(), false);
        CHECK(!imTail.success, "结尾标记后的多余数据被拒绝");
    }

    // ── 5. 张冠李戴（导出关卡）──
    {
        json g = sampleGraph();
        // angle 属于 imageRotate，放在 avProcess 上 = 张冠李戴
        g["nodes"][1]["params"]["angle"] = "90";
        fs::path p = tmpFile("mismatch.fppx");
        Fppx2Result ex = exportGraph(g, p.string());
        CHECK(!ex.success, "张冠李戴导出被拒绝");
        CHECK(!fs::exists(p), "校验失败不落盘");
        bool mm = false;
        for (const auto& e : ex.errors)
            if (e.find("张冠李戴") != std::string::npos) mm = true;
        CHECK(mm, "错误信息提及张冠李戴");
    }

    // ── 6. 图语义校验 ──
    {
        // 缺输出节点
        json g = sampleGraph();
        g["nodes"].erase(g["nodes"].end() - 1);
        g["connections"].erase(g["connections"].end() - 1);
        Fppx2Result ex = exportGraph(g, tmpFile("noout.fppx").string());
        CHECK(!ex.success, "缺少输出节点被拒绝");

        // 环：avProcess 自连
        json g2 = sampleGraph();
        g2["connections"].push_back(
            {{"id", "loop"}, {"from", "uuid-b"}, {"to", "uuid-b"}, {"kind", "data"}});
        Fppx2Result ex2 = exportGraph(g2, tmpFile("cycle.fppx").string());
        CHECK(!ex2.success, "自环被拒绝");

        // 媒体类型不兼容：start(video) → audioConvert(audio)
        json g3 = sampleGraph();
        g3["nodes"][1] = {{"id", "uuid-b"}, {"type", "audioConvert"},
                          {"params", {{"audio_codec", "aac"}}}, {"x", 1.0}, {"y", 1.0}};
        Fppx2Result ex3 = exportGraph(g3, tmpFile("media.fppx").string());
        CHECK(!ex3.success, "媒体类型不兼容被拒绝");

        json controlled = sampleGraph();
        controlled["nodes"].push_back({{"id", "gate"}, {"type", "start"},
            {"gate", "const1"}, {"params", json::object()}});
        controlled["connections"].push_back(
            {{"from", "gate"}, {"to", "uuid-b"}, {"kind", "control"}});
        CHECK(exportGraph(controlled, tmpFile("gate_control.fppx").string()).success,
              "逻辑门的合法控制输出可正常导出");
        CHECK(fppxLegacyExport({{"path", tmpFile("gate_control_legacy.fppx").string()},
                               {"graph", controlled}}).success,
              "旧版导出保留逻辑门合法控制输出");
        for (const char* destination : {"uuid-b", "uuid-c"}) {
            json badGate = controlled;
            badGate["connections"].back() =
                {{"from", "gate"}, {"to", destination}, {"kind", "data"}};
            const auto rejected = exportGraph(badGate, tmpFile("gate_data_out.fppx").string());
            CHECK(!rejected.success, "逻辑门没有数据输出端口，不能连向媒体节点或输出节点");
            CHECK(std::any_of(rejected.errors.begin(), rejected.errors.end(), [](const std::string& error) {
                      return error.find("没有数据输出端口") != std::string::npos;
                  }), "逻辑门非法数据输出给出明确端口错误");
            CHECK(!fppxLegacyExport({{"path", tmpFile("gate_data_out_legacy.fppx").string()},
                                    {"graph", badGate}}).success,
                  "旧版导出同样拒绝逻辑门非法数据输出");
        }
    }

    // ── 深链图的语义环检测必须使用堆栈而非 C++ 调用栈 ──
    {
        constexpr int nodeCount = 200000;
        const NodeTypeSpec* start = findTypeByName("start");
        const NodeTypeSpec* process = findTypeByName("avProcess");
        const NodeTypeSpec* output = findTypeByName("output");
        CHECK(start && process && output, "深图回归所需的内置节点类型存在");
        if (start && process && output) {
            std::vector<fppx_detail::VNode> nodes(nodeCount);
            for (int i = 0; i < nodeCount; ++i) {
                auto& node = nodes[i];
                node.uuid = std::to_string(i);
                node.label = "deep-" + std::to_string(i);
                if (i == 0) {
                    node.spec = start;
                    node.isStart = true;
                    node.mediaOut = MK_VIDEO;
                } else if (i == nodeCount - 1) {
                    node.spec = output;
                    node.isOutput = true;
                } else {
                    node.spec = process;
                }
            }
            std::vector<fppx_detail::VEdge> edges;
            edges.reserve(nodeCount);
            for (int i = 0; i + 1 < nodeCount; ++i) edges.push_back({i, i + 1, false});

            std::vector<std::string> errors, warnings;
            fppx_detail::validateGraphSemantics(nodes, edges, errors, warnings);
            CHECK(errors.empty(), "20万节点深链完成无环语义校验");

            edges.push_back({nodeCount - 2, nodeCount / 2, false});
            errors.clear();
            warnings.clear();
            fppx_detail::validateGraphSemantics(nodes, edges, errors, warnings);
            const auto cycle = std::find_if(errors.begin(), errors.end(), [](const std::string& error) {
                return error.find("图中存在环路") != std::string::npos;
            });
            CHECK(cycle != errors.end(), "20万节点深链尾部回边被检测为环");
            if (cycle != errors.end())
                CHECK(cycle->find("deep-100000") != std::string::npos &&
                          cycle->find("deep-199998") != std::string::npos,
                      "深链环路错误保留完整的路径节点范围");
        }
    }

    // ── 7. 快速模式 0x02 ──
    {
        fs::path p = tmpFile("quick.fppx");
        json items = json::array({
            {{"key", "compress"}, {"params", {{"codec", "hevc"}, {"preset", "medium"}}},
             {"enabled", true}},
            {{"key", "bitrate"}, {"params", {{"bitrate", "4M"}}}, {"enabled", false}},
        });
        Fppx2Result ex = fppx2Export({{"path", p.string()}, {"mode", 2},
                                      {"description", "H265 重编码"}, {"quick_items", items}});
        CHECK(ex.success, (std::string("快速模式导出: ") +
                           (ex.errors.empty() ? "" : ex.errors.front()))
                              .c_str());
        std::vector<uint8_t> bytes = readBin(p);
        CHECK(bytes[4] == 0xFF && bytes[5] == 0x02, "快速模式标记 0xFF 0x02");

        Fppx2Result im = fppx2Import(p.string(), false);
        CHECK(im.success && im.mode == 2, "快速模式导入成功");
        CHECK(im.quickItems.size() == 2, "参数项数量一致");
        if (im.quickItems.size() == 2) {
            CHECK(im.quickItems[0]["key"] == "compress" &&
                      im.quickItems[0]["params"]["codec"] == "hevc",
                  "H265 参数往返一致");
            CHECK(im.quickItems[1]["enabled"] == false, "enabled 状态往返一致");
        }
    }

    // ── 8. 旧版格式：导出 → Python 兼容的 gzip 布局 → 导入往返 ──
    {
        fs::path p = tmpFile("legacy.fppx");
        Fppx2Result ex = fppxLegacyExport({{"path", p.string()},
                                           {"graph", sampleGraph()},
                                           {"description", "旧版配置"}});
        CHECK(ex.success, (std::string("旧版导出: ") +
                           (ex.errors.empty() ? "" : ex.errors.front()))
                              .c_str());
        std::vector<uint8_t> bytes = readBin(p);
        CHECK(bytes[0] == 0x46 && bytes[1] == 0x50 && bytes[2] == 0x50 && bytes[3] == 0x58,
              "旧版魔数 FPPX");
        CHECK(bytes[4] == 0x01, "旧版第 5 字节为 configMajor 0x01（与新版的 0xFF 天然区分）");
        CHECK(bytes[8] == 0x01, "旧版模式为节点编辑器");

        Fppx2Result im = fppxLegacyImport(p.string());
        CHECK(im.success, (std::string("旧版导入: ") +
                           (im.errors.empty() ? "" : im.errors.front()))
                              .c_str());
        CHECK(im.graph.is_object() && im.graph["nodes"].size() == 3, "旧版图往返一致");

        // 旧版文件走 v2 导入应被拒（引导用旧版入口）
        Fppx2Result imV2 = fppx2Import(p.string(), false);
        CHECK(!imV2.success, "旧版文件不会被 v2 导入器误收");
    }

    // ── 8.5 自动路由导入：按文件头第 5 字节分发（GUI 端零格式判断）──
    {
        // 新版文件
        fs::path p2 = tmpFile("auto_v2.fppx");
        CHECK(exportGraph(sampleGraph(), p2.string()).success, "自动路由用例：v2 导出成功");
        Fppx2Result imV2 = fppxAutoImport(p2.string(), false);
        CHECK(imV2.success && imV2.isNewFormat && imV2.graph.is_object(),
              "自动路由识别新版并出图");

        // 旧版文件
        fs::path pl = tmpFile("auto_legacy.fppx");
        CHECK(fppxLegacyExport({{"path", pl.string()}, {"graph", sampleGraph()},
                                {"description", ""}})
                  .success, "自动路由用例：旧版导出成功");
        Fppx2Result imL = fppxAutoImport(pl.string(), false);
        CHECK(imL.success && !imL.isNewFormat && imL.graph.is_object(),
              "自动路由识别旧版并出图");

        // 非 FPPX 文件
        fs::path pj = tmpFile("auto_bad.fppx");
        { std::ofstream f(pj, std::ios::binary); f << "{}"; }
        Fppx2Result imBad = fppxAutoImport(pj.string(), false);
        CHECK(!imBad.success, "自动路由拒绝非 FPPX 文件");
    }

    // ── 9.5 Python/Dart 生成的旧版文件 → C++ 导入（gzip 互操作性）──
    {
        fs::path fixture = tmpFile("dart_fixture.fppx");
        if (fs::exists(fixture)) { // fixture 由外部脚本生成（tests/gen_fixtures.py）
            Fppx2Result im = fppxLegacyImport(fixture.string());
            CHECK(im.success, (std::string("Dart 风格旧版导入: ") +
                               (im.errors.empty() ? "" : im.errors.front()))
                                  .c_str());
            if (im.success && im.graph.is_object()) {
                CHECK(im.graph["nodes"].size() == 3, "fixture 节点数一致");
                bool ok = false;
                for (const auto& n : im.graph["nodes"])
                    if (n["type"] == "speed" && n["params"]["speed"] == 2.0) ok = true;
                CHECK(ok, "fixture 节点参数一致");
            }
        }
    }

    // ── 9. 注册表 ──
    {
        CHECK(findTypeById(makeTypeId(0x1)) != nullptr &&
                  std::string(findTypeById(makeTypeId(0x1))->name) == "avProcess",
              "avProcess 的 16B ID 为 0x1");
        CHECK(findTypeByName("videoCrop") != nullptr &&
                  findTypeByName("videoCrop")->id[15] == 0x18,
              "videoCrop 的 ID 为 0x18");
        CHECK(findGateByName("timeTrigger") != nullptr &&
                  findGateByName("timeTrigger")->id[15] == 0x0A,
              "timeTrigger 的 ID 为 0x10A 尾字节 0x0A");
        CHECK(classifyParamKey("angle", findTypeByName("imageRotate"), nullptr) == PKC_OK,
              "angle 属于 imageRotate");
        CHECK(classifyParamKey("angle", findTypeByName("avProcess"), nullptr) == PKC_MISMATCH,
              "angle 放在 avProcess 上判为张冠李戴");
        CHECK(classifyParamKey("totally_new_key", findTypeByName("avProcess"), nullptr) ==
                  PKC_UNLISTED,
              "未登记键判为新键");
        CHECK(findTypeById(makeTypeId(19243)) == nullptr, "未知 ID 查无此项");
        NodeTypeId wideId{};
        wideId[7] = 1;
        wideId[15] = 1;
        CHECK(typeIdToDec(wideId) == "18446744073709551617",
              "128位类型ID十进制转换不丢失高64位");
    }

    // ── 新媒体节点：固定 ID、参数白名单与二进制往返 ──
    {
        const struct {
            uint64_t id;
            const char* name;
            MediaKind input;
            MediaKind output;
            json params;
        } cases[] = {
            {0x2D, "audioSpectrum", MK_AUDIO, MK_IMAGE,
             {{"width", 1280}, {"height", 720}, {"output_format", "webp"}}},
            {0x2E, "audioWaveform", MK_AUDIO, MK_IMAGE,
             {{"width", 640}, {"height", 360}, {"output_format", "jpg"}}},
            {0x2F, "audioReverse", MK_AUDIO, MK_AUDIO,
             {{"node_name", "Reverse audio"}}},
            {0x30, "videoReverse", MK_VIDEO, MK_VIDEO,
             {{"node_name", "Reverse video"}}},
            {0x31, "audioEqualizer", MK_AUDIO, MK_AUDIO,
             {{"bass_db", -3.5}, {"mid_db", 0}, {"treble_db", 5}}},
            {0x32, "videoFade", MK_VIDEO, MK_VIDEO,
             {{"fade_in", 1.5}, {"fade_out", 3}, {"fade_out_start", 7.5}}},
        };
        for (const auto& node : cases) {
            const std::string name = node.name;
            const auto* spec = findTypeByName(name);
            CHECK(spec != nullptr && spec == findTypeById(makeTypeId(node.id)),
                  (name + " ID/name mapping").c_str());
            if (!spec) continue;
            CHECK(spec->mediaIn == node.input && spec->mediaOut == node.output,
                  (name + " media ports").c_str());
            for (auto param = node.params.begin(); param != node.params.end(); ++param) {
                CHECK(classifyParamKey(param.key(), spec, nullptr) == PKC_OK,
                      (name + " allows " + param.key()).c_str());
            }

            json graph = sampleGraph();
            graph["nodes"][0]["params"]["file_media_type"] =
                node.input == MK_AUDIO ? "audio" : "video";
            graph["nodes"][1]["type"] = name;
            graph["nodes"][1]["params"] = node.params;
            const fs::path file = tmpFile(name + ".fppx");
            const auto exported = exportGraph(graph, file.string());
            CHECK(exported.success, (name + " exports").c_str());
            if (!exported.success) continue;
            const auto imported = fppx2Import(file.string(), false);
            CHECK(imported.success && imported.unknownTypeIds.empty(),
                  (name + " imports as a known node").c_str());
            if (!imported.success) continue;
            bool found = false;
            for (const auto& back : imported.graph["nodes"]) {
                if (back["id"] != "uuid-b") continue;
                found = back["type"] == name && back["params"] == node.params;
                break;
            }
            CHECK(found, (name + " preserves type and params").c_str());
        }
    }

    // ── 通用节点：实际媒体类型必须在导出和导入侧参与连线校验 ──
    {
        const char* names[] = {"mediaConvert", "mediaScale", "mediaCrop", "mediaRotate",
                               "mediaColor", "mediaSharpen", "mediaOverlay", "metadataStrip"};
        const struct { const char* name; uint8_t mask; const char* next; } media[] = {
            {"video", MK_VIDEO, "avProcess"},
            {"image", MK_IMAGE, "imageConvert"},
            {"audio", MK_AUDIO, "audioConvert"},
        };
        for (const char* name : names) {
            for (const auto& kind : media) {
                json g = sampleGraph();
                g["nodes"][0]["params"]["file_media_type"] = kind.name;
                g["nodes"][1]["type"] = name;
                g["nodes"][1]["params"] = {{"media_type", kind.name}};
                const std::string tag = std::string(name) + "_" + kind.name;
                const fs::path file = tmpFile("generic_" + tag + ".fppx");
                const bool supported = (findTypeByName(name)->mediaIn & kind.mask) != 0;
                const auto exported = exportGraph(g, file.string());
                CHECK(exported.success == supported, (tag + " validates supported media").c_str());
                if (!supported || !exported.success) continue;
                const auto imported = fppx2Import(file.string(), false);
                CHECK(imported.success && imported.graph["nodes"][1]["params"] == g["nodes"][1]["params"],
                      (tag + " preserves selected media on import").c_str());

                const auto& wrong = kind.mask == MK_VIDEO ? media[2] : media[0];
                g["nodes"][0]["params"]["file_media_type"] = wrong.name;
                CHECK(!exportGraph(g, file.string()).success,
                      (tag + " rejects mismatched source media").c_str());

                g["nodes"][0]["params"]["file_media_type"] = kind.name;
                g["nodes"].push_back({{"id", "next"}, {"type", wrong.next}, {"params", json::object()}});
                g["connections"][1]["to"] = "next";
                g["connections"].push_back({{"from", "next"}, {"to", "uuid-c"}});
                CHECK(!exportGraph(g, file.string()).success,
                      (tag + " rejects mismatched downstream media").c_str());
            }
            for (const json& value : json::array({nullptr, "", "invalid", 7})) {
                json g = sampleGraph();
                g["nodes"][1]["type"] = name;
                g["nodes"][1]["params"] = json::object();
                if (!value.is_null()) g["nodes"][1]["params"]["media_type"] = value;
                const auto exported = exportGraph(g, tmpFile("generic_invalid.fppx").string());
                CHECK(!exported.success && !exported.errors.empty() &&
                          exported.errors.front().find("media_type") != std::string::npos,
                      (std::string(name) + " rejects missing/invalid selected media").c_str());
            }
        }
    }

    // ── 10. 逻辑块往返 ──
    {
        json g = sampleGraph();
        g["logicBlocks"].push_back({{"id", "lb1"}, {"type", "loop"}, {"name", "批次"},
                                    {"params", {{"count", 3}}},
                                    {"childNodeIds", json::array({"uuid-b"})},
                                    {"x", 50.0}, {"y", 50.0}, {"width", 300.0},
                                    {"height", 200.0}});
        fs::path p = tmpFile("blocks.fppx");
        Fppx2Result ex = exportGraph(g, p.string());
        CHECK(ex.success, (std::string("含逻辑块导出: ") +
                           (ex.errors.empty() ? "" : ex.errors.front()))
                              .c_str());
        Fppx2Result im = fppx2Import(p.string(), false);
        CHECK(im.success && im.graph["logicBlocks"].size() == 1, "逻辑块往返数量一致");
        if (im.success && im.graph["logicBlocks"].size() == 1) {
            const auto& lb = im.graph["logicBlocks"][0];
            CHECK(lb["name"] == "批次" && lb["params"]["count"] == 3 &&
                      lb["childNodeIds"].size() == 1,
                  "逻辑块字段往返一致");
        }
    }


    // ═══════════════════════════════════════════════
    // 索引模块（0x00）与加密（0x02/0x05）——本轮新增
    // ═══════════════════════════════════════════════

    auto u32At = [](const std::vector<uint8_t>& b, size_t o) {
        return (static_cast<uint32_t>(b[o]) << 24) | (static_cast<uint32_t>(b[o + 1]) << 16) |
               (static_cast<uint32_t>(b[o + 2]) << 8) | static_cast<uint32_t>(b[o + 3]);
    };
    auto writeBin = [](const fs::path& p, const std::vector<uint8_t>& b) {
        std::ofstream f(p, std::ios::binary);
        f.write(reinterpret_cast<const char*>(b.data()), static_cast<std::streamsize>(b.size()));
    };
    // 在索引里按模块 ID 找 [模块起始, 载荷长度]
    auto findMod = [&](const std::vector<uint8_t>& b, uint8_t id, size_t& off, uint32_t& load) {
        off = 0;
        load = 0;
        if (b.size() < 19 || b[6] != FPPX2_MODULE_INDEX) return false;
        const uint32_t k = u32At(b, 15);
        for (uint32_t i = 0; i < k; ++i) {
            const size_t e = 19 + 9 * static_cast<size_t>(i);
            if (e + 8 >= b.size()) return false;
            if (b[e] == id) {
                off = u32At(b, e + 1);
                load = u32At(b, e + 5) - FPPX2_MODULE_HEADER_LEN;
                return true;
            }
        }
        return false;
    };

    // All checksums below match their stored prefixes, even for the invalid orders.
    {
        auto appendU32 = [](std::vector<uint8_t>& bytes, uint32_t value) {
            for (int shift = 24; shift >= 0; shift -= 8)
                bytes.push_back(static_cast<uint8_t>(value >> shift));
        };
        const std::string orderPassword = "module order password";
        const std::vector<uint8_t> salt(16, 0x53), iv(16, 0x49);
        const auto keys = fppx_crypto::pbkdf2HmacSha256(orderPassword, salt.data(), salt.size(),
                                                      1, 64);
        const std::string item = json({{"key", "input"}, {"params", {{"path", "ordered.mp4"}}},
                                       {"enabled", true}}).dump();
        std::vector<uint8_t> plain;
        appendU32(plain, 1);
        appendU32(plain, static_cast<uint32_t>(item.size()));
        plain.insert(plain.end(), item.begin(), item.end());
        std::vector<uint8_t> cipher;
        CHECK(keys.size() == 64 &&
                  fppx_crypto::aesCbcEncrypt(fppx_crypto::AesKeyBits::Aes256, keys.data(), iv.data(),
                                            plain.data(), plain.size(), cipher),
              "模块顺序回归密文生成成功");
        std::vector<uint8_t> encInfo = {FPPX2_ALGO_AES256_CBC, FPPX2_KDF_PBKDF2_SHA256,
                                        0, 0, 0, 1, FPPX2_MAC_HMAC_SHA256,
                                        0, 16, 0, 16, 0, FPPX2_MAC_LEN_SHA256};
        encInfo.insert(encInfo.end(), salt.begin(), salt.end());
        encInfo.insert(encInfo.end(), iv.begin(), iv.end());

        auto buildOrdered = [&](const std::vector<uint8_t>& order, bool encrypted, int indexKind) {
            struct Module { uint8_t id; std::vector<uint8_t> load; };
            std::vector<Module> modules;
            for (uint8_t id : order) {
                std::vector<uint8_t> load;
                switch (id) {
                    case FPPX2_MODULE_DESC: load = {'o', 'r', 'd', 'e', 'r'}; break;
                    case FPPX2_MODULE_ENCRYPTED:
                        load = encrypted ? encInfo : std::vector<uint8_t>{FPPX2_ENCRYPT_NONE};
                        break;
                    case FPPX2_MODULE_PAYLOAD: load = encrypted ? cipher : plain; break;
                    case FPPX2_MODULE_MAC: load.resize(FPPX2_MAC_LEN_SHA256); break;
                    case FPPX2_MODULE_CRC32: load.resize(4); break;
                    case FPPX2_MODULE_END: break;
                    default: load = {0xab}; break;
                }
                modules.push_back({id, load});
            }
            if (indexKind != 0) {
                const uint32_t count = static_cast<uint32_t>(modules.size() + 1);
                const uint32_t indexSize = FPPX2_MODULE_HEADER_LEN + FPPX2_INDEX_HEADER_LEN +
                                           FPPX2_INDEX_STRIDE * count;
                // Kind 2 keeps a complete frame but forces the old linear fallback.
                std::vector<uint8_t> index = {static_cast<uint8_t>(indexKind == 2 ? 0 :
                                                                  FPPX2_INDEX_VERSION),
                                               FPPX2_INDEX_STRIDE, 0, 0};
                appendU32(index, count);
                index.push_back(FPPX2_MODULE_INDEX);
                appendU32(index, 6);
                appendU32(index, indexSize);
                uint32_t offset = 6 + indexSize;
                for (const auto& module : modules) {
                    const uint32_t size = FPPX2_MODULE_HEADER_LEN +
                                          static_cast<uint32_t>(module.load.size());
                    index.push_back(module.id);
                    appendU32(index, offset);
                    appendU32(index, size);
                    offset += size;
                }
                modules.insert(modules.begin(), Module{FPPX2_MODULE_INDEX, index});
            }
            std::vector<uint8_t> bytes = {'F', 'P', 'P', 'X', FPPX2_MARKER, FPPX2_MODE_QUICK};
            for (const auto& module : modules) {
                auto load = module.load;
                if (module.id == FPPX2_MODULE_MAC) {
                    fppx_crypto::hmacSha256(keys.data() + 32, 32, bytes.data(), bytes.size(),
                                           load.data());
                } else if (module.id == FPPX2_MODULE_CRC32) {
                    load.clear();
                    appendU32(load, fppxCrc32(bytes.data(), bytes.size()));
                }
                bytes.push_back(module.id);
                appendU32(bytes, static_cast<uint32_t>(load.size()));
                bytes.insert(bytes.end(), load.begin(), load.end());
            }
            return bytes;
        };
        auto hasOrderError = [](const Fppx2Result& result) {
            return !result.success && !result.needPassword &&
                   std::any_of(result.errors.begin(), result.errors.end(), [](const std::string& e) {
                       return e.find("模块顺序异常") != std::string::npos;
                   });
        };
        auto checkOrder = [&](const std::string& name, const std::vector<uint8_t>& order,
                              bool encrypted, int indexKind, bool valid) {
            const std::string tag = name + "_" + std::to_string(indexKind);
            const fs::path path = tmpFile("module_order_" + tag + ".fppx");
            writeBin(path, buildOrdered(order, encrypted, indexKind));
            const Fppx2Result result = fppx2Import(path.string(), false, orderPassword);
            if (valid) {
                CHECK(result.success && result.quickItems.size() == 1,
                      ("兼容模块顺序仍可导入: " + tag).c_str());
            } else {
                CHECK(hasOrderError(result), ("越过校验边界的模块被拒绝: " + tag).c_str());
                CHECK(hasOrderError(fppx2Import(path.string(), true, orderPassword)),
                      ("强制导入不能跳过模块顺序校验: " + tag).c_str());
                if (encrypted)
                    CHECK(hasOrderError(fppx2Import(path.string(), false)),
                          ("模块顺序错误在请求口令前报告: " + tag).c_str());
            }
            if (indexKind != 0) {
                const bool fellBack = std::any_of(result.warnings.begin(), result.warnings.end(),
                                                  [](const std::string& warning) {
                    return warning.find("回退线性扫描") != std::string::npos;
                });
                CHECK(fellBack == (indexKind == 2), ("模块顺序回归使用预期索引路径: " + tag).c_str());
            }
        };
        for (int indexKind : {0, 1, 2}) {
            for (bool encrypted : {false, true}) {
                std::vector<uint8_t> normal = {FPPX2_MODULE_DESC, FPPX2_MODULE_ENCRYPTED,
                                               FPPX2_MODULE_PAYLOAD};
                if (encrypted) normal.push_back(FPPX2_MODULE_MAC);
                normal.insert(normal.end(), {FPPX2_MODULE_CRC32, FPPX2_MODULE_END});
                const std::string kind = encrypted ? "mac" : "crc";
                checkOrder(kind + "_normal", normal, encrypted, indexKind, true);
                // Ignored duplicates may follow the checksums: the protected first values win.
                auto duplicates = normal;
                duplicates.insert(duplicates.end() - 1, {FPPX2_MODULE_DESC, FPPX2_MODULE_ENCRYPTED,
                                                         FPPX2_MODULE_PAYLOAD, FPPX2_MODULE_CRC32});
                if (encrypted) duplicates.insert(duplicates.end() - 1, FPPX2_MODULE_MAC);
                checkOrder(kind + "_duplicates", duplicates, encrypted, indexKind, true);
                for (uint8_t id : {FPPX2_MODULE_DESC, FPPX2_MODULE_ENCRYPTED, FPPX2_MODULE_PAYLOAD}) {
                    auto misplaced = normal;
                    misplaced.erase(std::find(misplaced.begin(), misplaced.end(), id));
                    const uint8_t boundary = encrypted ? FPPX2_MODULE_MAC : FPPX2_MODULE_CRC32;
                    misplaced.insert(std::find(misplaced.begin(), misplaced.end(), boundary) + 1, id);
                    checkOrder(kind + "_late_" + std::to_string(id), misplaced, encrypted,
                               indexKind, false);
                }
            }
            checkOrder("crc_before_mac", {FPPX2_MODULE_DESC, FPPX2_MODULE_ENCRYPTED,
                                          FPPX2_MODULE_PAYLOAD, FPPX2_MODULE_CRC32,
                                          FPPX2_MODULE_MAC, FPPX2_MODULE_END}, true, indexKind, false);
            checkOrder("optional_missing", {FPPX2_MODULE_PAYLOAD, FPPX2_MODULE_END},
                       false, indexKind, true);
            checkOrder("unknown_extensions", {FPPX2_MODULE_DESC, FPPX2_MODULE_ENCRYPTED,
                                              FPPX2_MODULE_PAYLOAD, 0x70, FPPX2_MODULE_MAC,
                                              0x71, FPPX2_MODULE_CRC32, 0x72, FPPX2_MODULE_END},
                       true, indexKind, true);
        }
    }

    // Import actual wire data whose record order differs from its file IDs.
    {
        auto appendU32 = [](std::vector<uint8_t>& bytes, uint32_t value) {
            for (int shift = 24; shift >= 0; shift -= 8)
                bytes.push_back(static_cast<uint8_t>(value >> shift));
        };
        auto putU32 = [](std::vector<uint8_t>& bytes, size_t offset, uint32_t value) {
            for (int i = 0; i < 4; ++i)
                bytes[offset + i] = static_cast<uint8_t>(value >> (24 - 8 * i));
        };
        auto importPayload = [&](const std::string& name, const std::vector<uint8_t>& payload,
                                 uint8_t mode = FPPX2_MODE_NODE_EDITOR, bool force = false) {
            // The optional indexes are omitted, as in older valid v2 files.
            std::vector<uint8_t> bytes = {'F', 'P', 'P', 'X', FPPX2_MARKER, mode};
            auto module = [&](uint8_t id, const std::vector<uint8_t>& data) {
                bytes.push_back(id);
                appendU32(bytes, static_cast<uint32_t>(data.size()));
                bytes.insert(bytes.end(), data.begin(), data.end());
            };
            module(FPPX2_MODULE_DESC, {});
            module(FPPX2_MODULE_ENCRYPTED, {FPPX2_ENCRYPT_NONE});
            module(FPPX2_MODULE_PAYLOAD, payload);
            std::vector<uint8_t> crc;
            appendU32(crc, fppxCrc32(bytes.data(), bytes.size()));
            module(FPPX2_MODULE_CRC32, crc);
            module(FPPX2_MODULE_END, {});
            const fs::path path = tmpFile(name);
            writeBin(path, bytes);
            return fppx2Import(path.string(), force);
        };
        auto hasError = [](const Fppx2Result& result, const std::string& part) {
            return std::any_of(result.errors.begin(), result.errors.end(), [&](const std::string& e) {
                return e.find(part) != std::string::npos;
            });
        };
        json graph = sampleGraph();
        graph["connections"].push_back({{"from", "uuid-b"}, {"to", "uuid-c"}, {"kind", "control"}});
        graph["logicBlocks"].push_back({{"id", "lb-map"}, {"childNodeIds", {"uuid-b"}}});
        const fs::path source = tmpFile("record_mapping_source.fppx");
        CHECK(exportGraph(graph, source.string()).success, "fileId 回归源文件生成成功");
        const auto bytes = readBin(source);
        size_t payloadOffset = 0;
        uint32_t payloadLength = 0;
        const bool found = findMod(bytes, FPPX2_MODULE_PAYLOAD, payloadOffset, payloadLength);
        CHECK(found, "fileId 回归定位真实节点载荷");
        if (found) {
            size_t cursor = payloadOffset + 5;
            cursor += FPPX2_INDEX_HEADER_LEN + FPPX2_INDEX_STRIDE * u32At(bytes, cursor + 4);
            const uint32_t count = u32At(bytes, cursor);
            cursor += 4;
            std::vector<std::vector<uint8_t>> records;
            for (uint32_t i = 0; i < count; ++i) {
                const size_t size = 20 + u32At(bytes, cursor + 16);
                records.emplace_back(bytes.begin() + cursor, bytes.begin() + cursor + size);
                cursor += size;
            }
            const uint32_t logicCount = u32At(bytes, cursor);
            CHECK(count == 3 && logicCount == 1, "fileId 回归源文件含3节点与1逻辑块");
            const uint32_t logicSize = u32At(bytes, cursor + 4);
            const std::string logicRaw(bytes.begin() + cursor + 8, bytes.begin() + cursor + 8 + logicSize);
            auto makePayload = [&](const std::vector<std::vector<uint8_t>>& recs,
                                   const std::string& logic) {
                std::vector<uint8_t> payload;
                appendU32(payload, static_cast<uint32_t>(recs.size()));
                for (const auto& rec : recs) payload.insert(payload.end(), rec.begin(), rec.end());
                appendU32(payload, 1);
                appendU32(payload, static_cast<uint32_t>(logic.size()));
                payload.insert(payload.end(), logic.begin(), logic.end());
                return payload;
            };
            auto checkMapped = [&](const Fppx2Result& result) {
                CHECK(result.success, "重排/非identity fileId 的真实文件导入成功");
                if (!result.success) return;
                std::set<std::string> edges;
                for (const auto& edge : result.graph["connections"])
                    edges.insert(edge["from"].get<std::string>() + ":" + edge["to"].get<std::string>() +
                                 ":" + edge["kind"].get<std::string>());
                CHECK(edges == std::set<std::string>({"uuid-a:uuid-b:data", "uuid-b:uuid-c:data",
                                                     "uuid-b:uuid-c:control"}),
                      "重排后数据与控制连线仍连接正确 UUID");
                CHECK(result.graph["logicBlocks"][0]["childNodeIds"] == json::array({"uuid-b"}),
                      "重排后逻辑块 child_ids 仍指向正确 UUID");
            };
            auto reordered = records;
            std::reverse(reordered.begin(), reordered.end());
            checkMapped(importPayload("reordered_records.fppx", makePayload(reordered, logicRaw)));
            auto remapped = records;
            const uint32_t fileIds[] = {2, 0, 1};
            for (auto& record : remapped) {
                putU32(record, 20, fileIds[u32At(record, 20)]);
                size_t offset = 24;
                for (int b = 0; b < FPPX2_CONN_BLOCK_COUNT; ++b) {
                    const uint32_t size = u32At(record, offset);
                    const uint32_t peers = u32At(record, offset + 4);
                    for (uint32_t p = 0; p < peers; ++p)
                        putU32(record, offset + 8 + 4 * p, fileIds[u32At(record, offset + 8 + 4 * p)]);
                    offset += 4 + size;
                }
            }
            json remappedLogic = json::parse(logicRaw);
            remappedLogic["child_ids"] = json::array({fileIds[1]});
            checkMapped(importPayload("remapped_file_ids.fppx", makePayload(remapped, remappedLogic.dump())));

            for (const json& child : json::array({uint64_t(0x100000001ULL), int64_t(-4294967295LL), 1.5, true, "1"})) {
                json invalidLogic = json::parse(logicRaw);
                invalidLogic["child_ids"] = json::array({child});
                const auto result = importPayload("logic_id_range.fppx", makePayload(records, invalidLogic.dump()));
                CHECK(!result.success && hasError(result, "非法的节点文件 ID"),
                      "逻辑块节点 ID 在收窄前拒绝越界数、负数及非整数");
            }
            auto hugeAttr = records;
            size_t hugeAttrOffset = 24;
            for (int b = 0; b < FPPX2_CONN_BLOCK_COUNT; ++b)
                hugeAttrOffset += 4 + u32At(hugeAttr[1], hugeAttrOffset);
            putU32(hugeAttr[1], hugeAttrOffset, std::numeric_limits<uint32_t>::max());
            CHECK(!importPayload("oversized_attr.fppx", makePayload(hugeAttr, logicRaw)).success,
                  "极大属性长度安全拒绝（32位 size_t 亦不得加法回绕）");

            auto duplicate = records;
            const std::string before = "uuid-b", after = "uuid-a";
            auto uuid = std::search(duplicate[1].begin(), duplicate[1].end(), before.begin(), before.end());
            CHECK(uuid != duplicate[1].end(), "重复 UUID 回归定位节点属性 id");
            if (uuid != duplicate[1].end()) std::copy(after.begin(), after.end(), uuid);
            for (bool force : {false, true}) {
                const auto result = importPayload("duplicate_uuid.fppx", makePayload(duplicate, logicRaw),
                                                  FPPX2_MODE_NODE_EDITOR, force);
                CHECK(!result.success && hasError(result, "id 重复"), "重复 UUID 在普通及强制导入均拒绝");
            }
            auto badId = records;
            putU32(badId[0], 20, count);
            const auto invalidId = importPayload("out_of_range_file_id.fppx", makePayload(badId, logicRaw));
            CHECK(!invalidId.success && hasError(invalidId, "文件 ID 超出范围"), "越界 fileId 在数组写入前拒绝");

            const fs::path legacySource = tmpFile("bounded_legacy_source.fppx");
            CHECK(fppxLegacyExport({{"path", legacySource.string()}, {"graph", sampleGraph()}}).success,
                  "JSON 限深 legacy 源文件生成成功");
            const auto legacyHeader = readBin(legacySource);
            auto importLegacyJson = [&](const std::string& raw) {
                auto file = legacyHeader;
                const size_t dataOffset = 11 + (static_cast<size_t>(file[9]) << 8) + file[10];
                file.resize(dataOffset + 4);
                const auto gz = gzipCompress(reinterpret_cast<const uint8_t*>(raw.data()), raw.size());
                putU32(file, dataOffset, static_cast<uint32_t>(gz.size()));
                file.insert(file.end(), gz.begin(), gz.end());
                const fs::path path = tmpFile("bounded_legacy_input.fppx");
                writeBin(path, file);
                return fppxLegacyImport(path.string());
            };
            json duplicateLegacy = sampleGraph();
            duplicateLegacy["nodes"][1]["id"] = "uuid-a";
            const auto badLegacy = importLegacyJson(duplicateLegacy.dump());
            CHECK(!badLegacy.success && hasError(badLegacy, "id 重复"), "legacy 导入拒绝重复 UUID");

            for (const json& malformed : json::array({json::array(), json::object(),
                     json{{"nodes", json::object()}}, json{{"nodes", json::array({1})}},
                     json{{"nodes", json::array({{{"type", 1}}})}},
                     json{{"nodes", json::array({{{"type", "start"}, {"id", false}}})}},
                     json{{"nodes", json::array({{{"type", "start"}, {"gateType", 2}}})}}})) {
                bool threw = false;
                Fppx2Result invalid;
                try { invalid = importLegacyJson(malformed.dump()); }
                catch (const std::exception&) { threw = true; }
                CHECK(!threw && !invalid.success && !invalid.errors.empty(),
                      "legacy 非法 JSON 字段结构返回错误而非泄漏异常");
            }

            // Raw JSON exercises each importer, without first using the exporter's parser/checks.
            for (int depth : {16, 256}) {
                const bool allowed = depth == 16;
                const std::string nested = std::string(depth, '[') + "0" + std::string(depth, ']');
                auto nestedRecords = records;
                size_t attrOffset = 24;
                for (int b = 0; b < FPPX2_CONN_BLOCK_COUNT; ++b)
                    attrOffset += 4 + u32At(nestedRecords[1], attrOffset);
                const std::string attr = "{\"id\":\"uuid-b\",\"params\":{\"extension\":" + nested + "}}";
                nestedRecords[1].resize(attrOffset);
                appendU32(nestedRecords[1], static_cast<uint32_t>(attr.size()));
                nestedRecords[1].insert(nestedRecords[1].end(), attr.begin(), attr.end());
                putU32(nestedRecords[1], 16, static_cast<uint32_t>(nestedRecords[1].size() - 20));
                const auto nodeResult = importPayload("nested_node.fppx", makePayload(nestedRecords, logicRaw));
                CHECK(nodeResult.success == allowed && (allowed || hasError(nodeResult, "JSON")),
                      "节点属性 JSON 接受合理深度并拒绝超深嵌套");
                const std::string logic = "{\"id\":\"lb-map\",\"child_ids\":[1],\"params\":{\"extension\":" + nested + "}}";
                const auto logicResult = importPayload("nested_logic.fppx", makePayload(records, logic));
                CHECK(logicResult.success == allowed && (allowed || hasError(logicResult, "JSON")),
                      "逻辑块 JSON 接受合理深度并拒绝超深嵌套");
                const std::string item = "{\"key\":\"video\",\"params\":{\"extension\":" + nested + "}}";
                std::vector<uint8_t> quick;
                appendU32(quick, 1);
                appendU32(quick, static_cast<uint32_t>(item.size()));
                quick.insert(quick.end(), item.begin(), item.end());
                const auto quickResult = importPayload("nested_quick.fppx", quick, FPPX2_MODE_QUICK);
                CHECK(quickResult.success == allowed && (allowed || hasError(quickResult, "JSON")),
                      "快速参数 JSON 接受合理深度并拒绝超深嵌套");
                std::string legacy = sampleGraph().dump();
                legacy.pop_back();
                legacy += ",\"extension\":" + nested + "}";
                const auto legacyResult = importLegacyJson(legacy);
                CHECK(legacyResult.success == allowed && (allowed || hasError(legacyResult, "JSON")),
                      "legacy JSON 接受合理深度并拒绝超深嵌套");
            }
        }
    }

    // Embedded NUL must never make any public path operation target its C-string prefix.
    {
        const fs::path v2Source = tmpFile("nul_v2_source.fppx");
        const bool v2Written = exportGraph(sampleGraph(), v2Source.string()).success;
        CHECK(v2Written, "NUL 导入路径用 v2 前缀文件准备成功");
        const std::string v2WithNul = v2Source.string() + '\0' + "ignored";
        CHECK(!fppx2Import(v2WithNul, false).success, "v2 导入拒绝含 NUL 的路径");
        CHECK(!fppxAutoImport(v2WithNul, false).success, "自动导入拒绝含 NUL 的路径");

        const fs::path legacySource = tmpFile("nul_legacy_source.fppx");
        const bool legacyWritten = fppxLegacyExport({{"path", legacySource.string()},
                                                      {"graph", sampleGraph()}}).success;
        CHECK(legacyWritten, "NUL 导入路径用 legacy 前缀文件准备成功");
        const std::string legacyWithNul = legacySource.string() + '\0' + "ignored";
        CHECK(!fppxLegacyImport(legacyWithNul).success, "legacy 导入拒绝含 NUL 的路径");
        CHECK(!fppxAutoImport(legacyWithNul, false).success,
              "自动路由到 legacy 时也拒绝含 NUL 的路径");

        const std::vector<uint8_t> sentinel = {'s', 'a', 'f', 'e'};
        const fs::path v2Target = tmpFile("nul_v2_target.fppx");
        writeBin(v2Target, sentinel);
        const std::string v2OutputWithNul = v2Target.string() + '\0' + "ignored";
        CHECK(!exportGraph(sampleGraph(), v2OutputWithNul).success,
              "v2 导出拒绝含 NUL 的路径");
        CHECK(readBin(v2Target) == sentinel, "v2 NUL 导出没有覆盖前缀目标文件");

        const fs::path legacyTarget = tmpFile("nul_legacy_target.fppx");
        writeBin(legacyTarget, sentinel);
        const std::string legacyOutputWithNul = legacyTarget.string() + '\0' + "ignored";
        CHECK(!fppxLegacyExport({{"path", legacyOutputWithNul},
                                 {"graph", sampleGraph()}}).success,
              "legacy 导出拒绝含 NUL 的路径");
        CHECK(readBin(legacyTarget) == sentinel,
              "legacy NUL 导出没有覆盖前缀目标文件");
    }

    // Unknown 128-bit IDs must not alias a known type after uint64 truncation.
    {
        const fs::path source = tmpFile("wide_type_id_source.fppx");
        CHECK(exportGraph(sampleGraph(), source.string()).success, "128位 ID 回归源文件生成成功");
        std::vector<uint8_t> bytes = readBin(source);
        size_t payloadOffset = 0;
        size_t crcOffset = 0;
        uint32_t payloadLength = 0, crcSize = 0;
        CHECK(findMod(bytes, FPPX2_MODULE_PAYLOAD, payloadOffset, payloadLength),
              "128位 ID 回归定位节点载荷");
        const NodeTypeId lowId = makeTypeId(1);
        const auto payloadBegin = bytes.begin() + static_cast<std::ptrdiff_t>(payloadOffset + 5);
        const auto payloadEnd = payloadBegin + static_cast<std::ptrdiff_t>(payloadLength);
        auto tid = std::search(payloadBegin, payloadEnd, lowId.begin(), lowId.end());
        CHECK(tid != payloadEnd, "定位 avProcess 的 16B 类型 ID");
        const bool hasCrc = findMod(bytes, FPPX2_MODULE_CRC32, crcOffset, crcSize);
        CHECK(hasCrc, "128位 ID 回归定位 CRC 模块");
        if (tid != payloadEnd && hasCrc) {
            const size_t tidOffset = static_cast<size_t>(std::distance(bytes.begin(), tid));
            bytes[tidOffset + 7] = 1; // 0x0000000000000001_0000000000000001
            const uint32_t crc = fppxCrc32(bytes.data(), crcOffset);
            for (int i = 0; i < 4; ++i)
                bytes[crcOffset + 5 + i] = static_cast<uint8_t>(crc >> (24 - i * 8));
            const fs::path bad = tmpFile("wide_type_id_bad.fppx");
            writeBin(bad, bytes);
            const Fppx2Result imported = fppx2Import(bad.string(), true);
            bool rangeError = false;
            for (const auto& error : imported.errors)
                if (error.find("64 位范围") != std::string::npos) rangeError = true;
            CHECK(!imported.success && rangeError,
                  "未知 128位 ID 被明确拒绝，而不映射为已知 ID 1");
        }
    }

    // 直接修改合法文件属性并重算 CRC，确保导入不依赖导出侧的关卡。
    {
        json g = sampleGraph();
        g["nodes"][1]["type"] = "mediaConvert";
        g["nodes"][1]["params"] = {{"media_type", "video"}};
        const auto file = tmpFile("generic_import_source.fppx");
        CHECK(exportGraph(g, file.string()).success, "生成通用媒体节点导入校验用例");
        const auto original = readBin(file);
        for (const std::string value : {"audio", "bogus"}) {
            auto bytes = original;
            const std::string before = "\"media_type\":\"video\"";
            const std::string after = "\"media_type\":\"" + value + "\"";
            auto pos = std::search(bytes.begin(), bytes.end(), before.begin(), before.end());
            CHECK(pos != bytes.end(), "定位通用节点的 media_type 属性");
            if (pos == bytes.end()) continue;
            std::copy(after.begin(), after.end(), pos);
            size_t crcOffset = 0;
            uint32_t crcSize = 0;
            if (!findMod(bytes, FPPX2_MODULE_CRC32, crcOffset, crcSize)) continue;
            const auto crc = fppxCrc32(bytes.data(), crcOffset);
            for (int b = 0; b < 4; ++b)
                bytes[crcOffset + 5 + b] = static_cast<uint8_t>(crc >> (24 - b * 8));
            const auto bad = tmpFile("generic_import_" + value + ".fppx");
            writeBin(bad, bytes);
            const auto imported = fppx2Import(bad.string(), false);
            CHECK(!imported.success && !imported.errors.empty(),
                  "导入侧拒绝通用节点媒体类型错配或非法取值");
        }
    }

    // ── 11. 索引模块布局 ──
    {
        fs::path p = tmpFile("index_layout.fppx");
        Fppx2Result ex = exportGraph(sampleGraph(), p.string(), "索引测试");
        CHECK(ex.success, "带索引导出成功");
        std::vector<uint8_t> b = readBin(p);
        CHECK(b.size() > 19 && b[6] == FPPX2_MODULE_INDEX, "文件头之后第一个模块是索引 0x00");
        CHECK(b[11] == 0x01 && b[12] == 0x09 && b[13] == 0x00 && b[14] == 0x00,
              "索引头 = 版本1/步长9/保留0");
        const uint32_t k = u32At(b, 15);
        CHECK(k == 6, "未加密文件索引条目数 K = 6");
        CHECK(b[19] == FPPX2_MODULE_INDEX, "条目 0 的 ID 为 0x00（索引自身）");
        CHECK(u32At(b, 20) == 6, "条目 0 的偏移 = 6");
        CHECK(u32At(b, 24) == 13u + 9u * k, "条目 0 的大小 = 13 + 9K");
        // 末条必须是结尾模块，且恰好收在文件末尾
        const size_t last = 19 + 9 * static_cast<size_t>(k - 1);
        CHECK(b[last] == FPPX2_MODULE_END, "末条是 0xFF 结尾模块");
        CHECK(u32At(b, last + 1) + u32At(b, last + 5) == b.size(), "索引覆盖到文件末尾");
        // 偏移严格递增
        bool increasing = true;
        for (uint32_t i = 1; i < k; ++i) {
            const size_t a = 19 + 9 * static_cast<size_t>(i - 1);
            const size_t c = 19 + 9 * static_cast<size_t>(i);
            if (u32At(b, c + 1) < u32At(b, a + 1) + u32At(b, a + 5)) increasing = false;
        }
        CHECK(increasing, "索引条目偏移严格递增且不重叠");
        CHECK(u32At(b, 19 + 9 + 1) == 6u + 13u + 9u * k, "介绍模块紧跟索引之后");
    }

    // ── 12. 无索引的老 v2 文件必须仍可读（回退线性扫描）──
    {
        fs::path src = tmpFile("noindex_src.fppx");
        Fppx2Result ex = exportGraph(sampleGraph(), src.string(), "老文件");
        CHECK(ex.success, "生成源文件成功");
        std::vector<uint8_t> b = readBin(src);
        const uint32_t k = u32At(b, 15);
        (void)k;

        auto buildNoIndex = [&](std::vector<uint8_t> payload) {
            std::vector<uint8_t> out(b.begin(), b.begin() + 6);
            auto mod = [&](uint8_t id, const std::vector<uint8_t>& pl) {
                out.push_back(id);
                out.push_back(static_cast<uint8_t>((pl.size() >> 24) & 0xFF));
                out.push_back(static_cast<uint8_t>((pl.size() >> 16) & 0xFF));
                out.push_back(static_cast<uint8_t>((pl.size() >> 8) & 0xFF));
                out.push_back(static_cast<uint8_t>(pl.size() & 0xFF));
                out.insert(out.end(), pl.begin(), pl.end());
            };
            mod(FPPX2_MODULE_DESC, {'o', 'l', 'd'});
            mod(FPPX2_MODULE_ENCRYPTED, {FPPX2_ENCRYPT_NONE});
            mod(FPPX2_MODULE_PAYLOAD, payload);
            const uint32_t crc = fppxCrc32(out.data(), out.size());
            mod(FPPX2_MODULE_CRC32, {static_cast<uint8_t>(crc >> 24),
                                     static_cast<uint8_t>(crc >> 16),
                                     static_cast<uint8_t>(crc >> 8),
                                     static_cast<uint8_t>(crc & 0xFF)});
            mod(FPPX2_MODULE_END, {});
            return out;
        };

        // 从源文件里抠出 0x03 载荷
        size_t payOff = 0;
        uint32_t payLen = 0;
        CHECK(findMod(b, FPPX2_MODULE_PAYLOAD, payOff, payLen), "能在索引中定位 0x03");
        std::vector<uint8_t> payload(b.begin() + payOff + 5, b.begin() + payOff + 5 + payLen);
        CHECK(payload.size() > 8 && payload[0] == 0x01 && payload[1] == 0x09,
              "0x03 载荷以内层索引开头");

        // (a) 无顶层索引，但载荷内仍有内层索引
        fs::path p1 = tmpFile("noindex_a.fppx");
        writeBin(p1, buildNoIndex(payload));
        Fppx2Result r1 = fppx2Import(p1.string(), false);
        CHECK(r1.success && r1.graph["nodes"].size() == 3, "无顶层索引的老文件仍可读");

        // (b) 连内层索引也去掉（更老的载荷：直接 [4B N] 起头）
        const uint32_t kInner = u32At(payload, 4);
        const size_t innerSize = 8 + 9 * static_cast<size_t>(kInner);
        std::vector<uint8_t> legacyPayload(payload.begin() + innerSize, payload.end());
        CHECK(legacyPayload.size() > 4 && !(legacyPayload[0] == 0x01 && legacyPayload[1] == 0x09),
              "剥离内层索引后载荷以 [4B N] 起头");
        fs::path p2 = tmpFile("noindex_b.fppx");
        writeBin(p2, buildNoIndex(legacyPayload));
        Fppx2Result r2 = fppx2Import(p2.string(), false);
        CHECK(r2.success && r2.graph["nodes"].size() == 3, "无内层索引的老载荷仍可读");


        // (c) 索引被写入后，字节 6 一定是 0x00 之外的值判定无歧义
        CHECK(b[6] == FPPX2_MODULE_INDEX && buildNoIndex(payload)[6] == FPPX2_MODULE_DESC,
              "有无索引可由 bytes[6] 无歧义判定");
    }

    // ── 13. 加密往返（AES-256-CBC 默认 + AES-128-CBC）──
    const std::string pwd = "correct horse battery staple";
    for (int algo : {static_cast<int>(FPPX2_ALGO_AES256_CBC),
                     static_cast<int>(FPPX2_ALGO_AES128_CBC)}) {
        const char* tag = (algo == static_cast<int>(FPPX2_ALGO_AES256_CBC)) ? "AES-256" : "AES-128";
        fs::path p = tmpFile(std::string("enc_") + tag + ".fppx");
        json params = {{"path", p.string()},
                       {"mode", 1},
                       {"description", "加密配置"},
                       {"graph", sampleGraph()},
                       {"encrypted", true},
                       {"password", pwd},
                       {"encrypt_algo", algo}};
        Fppx2Result ex = fppx2Export(params);
        CHECK(ex.success, (std::string(tag) + " 加密导出成功: " +
                           (ex.errors.empty() ? "" : ex.errors.front()))
                              .c_str());

        Fppx2Result np = fppx2Import(p.string(), false);
        CHECK(!np.success && np.needPassword && np.errors.empty(),
              (std::string(tag) + " 无口令返回 need_password 而非错误").c_str());

        std::vector<uint8_t> b = readBin(p);
        Fppx2Result wp = fppx2Import(p.string(), false, "wrong password");
        CHECK(!wp.success && !wp.errors.empty(), (std::string(tag) + " 错口令被拒绝").c_str());

        Fppx2Result ok = fppx2Import(p.string(), false, pwd);
        CHECK(ok.success && ok.encrypted, (std::string(tag) + " 正确口令解密成功").c_str());
        CHECK(ok.success && ok.graph["nodes"].size() == 3 &&
                  ok.graph["connections"].size() == 2,
              (std::string(tag) + " 解密后节点与连线数一致").c_str());

        // 加密后条目数 7（多一个 0x05），且 0x02 首字节标记算法
        CHECK(u32At(b, 15) == 7, (std::string(tag) + " 加密文件索引条目数 = 7").c_str());
        size_t encOff = 0, macOff = 0, payOff2 = 0, crcOff = 0;
        uint32_t encLen = 0, macLen = 0, payLen2 = 0, crcLen = 0;
        CHECK(findMod(b, FPPX2_MODULE_ENCRYPTED, encOff, encLen), "能定位 0x02");
        CHECK(findMod(b, FPPX2_MODULE_MAC, macOff, macLen), "能定位 0x05");
        CHECK(findMod(b, FPPX2_MODULE_PAYLOAD, payOff2, payLen2), "能定位 0x03");
        CHECK(findMod(b, FPPX2_MODULE_CRC32, crcOff, crcLen), "能定位 0x04");
        CHECK(b[encOff + 5] == static_cast<uint8_t>(algo), "0x02 首字节 = 算法族字节");
        CHECK(encLen == 13 + 16 + 16, "0x02 载荷 = 13 定长头 + salt16 + iv16");
        CHECK(b[encOff + 6] == FPPX2_KDF_PBKDF2_SHA256, "0x02 的 kdf 字节正确");
        CHECK(u32At(b, encOff + 7) == FPPX2_PBKDF2_ITERS_DESKTOP, "0x02 记录了迭代次数");
        CHECK(b[encOff + 11] == FPPX2_MAC_HMAC_SHA256, "0x02 的 macAlgo 字节正确");
        CHECK(macLen == 32, "0x05 载荷 = 32B HMAC-SHA256");
        CHECK(macOff == payOff2 + 5 + payLen2, "0x05 紧随 0x03 之后");
        CHECK(crcOff == macOff + 5 + macLen, "0x04 紧随 0x05 之后");
        CHECK(b[encOff + 5 + 13] != 0 || b[encOff + 5 + 14] != 0, "salt 非全零");
        // 密文长度 = PKCS#7 填充后的 16 字节整数倍，且与明文字节数不同
        CHECK(payLen2 % 16 == 0, "密文长度为 16 的整数倍");
        CHECK(b[payOff2 + 5] != 0x01 || b[payOff2 + 6] != 0x09, "密文开头不是明文内层索引");
        // 介绍模块保持明文（加密设计的有意边界）
        size_t descOff = 0;
        uint32_t descLen = 0;
        CHECK(findMod(b, FPPX2_MODULE_DESC, descOff, descLen), "能定位 0x01");
        std::string desc(reinterpret_cast<const char*>(b.data() + descOff + 5), descLen);
        CHECK(desc == "加密配置", "介绍文本保持明文（设计边界）");
    }

    // A file with an unknown algorithm must fail before requesting a password.
    {
        const fs::path source = tmpFile("unknown_enc_algo_source.fppx");
        const Fppx2Result exported = fppx2Export({{"path", source.string()},
                                                   {"mode", 1},
                                                   {"graph", sampleGraph()},
                                                   {"encrypted", true},
                                                   {"password", pwd}});
        CHECK(exported.success, "未知加密算法回归源文件生成成功");
        std::vector<uint8_t> bytes = readBin(source);
        size_t encOffset = 0, crcOffset = 0;
        uint32_t encSize = 0, crcSize = 0;
        const bool hasEnc = findMod(bytes, FPPX2_MODULE_ENCRYPTED, encOffset, encSize);
        const bool hasCrc = findMod(bytes, FPPX2_MODULE_CRC32, crcOffset, crcSize);
        CHECK(hasEnc && hasCrc, "未知加密算法回归定位加密信息与CRC");
        if (hasEnc && hasCrc) {
            bytes[encOffset + 5] = 0x03;
            const uint32_t crc = fppxCrc32(bytes.data(), crcOffset);
            for (int i = 0; i < 4; ++i)
                bytes[crcOffset + 5 + i] = static_cast<uint8_t>(crc >> (24 - i * 8));
            const fs::path malformed = tmpFile("unknown_enc_algo.fppx");
            writeBin(malformed, bytes);
            const Fppx2Result imported = fppx2Import(malformed.string(), false);
            CHECK(!imported.success && !imported.needPassword && !imported.errors.empty() &&
                      imported.errors.front().find("不支持的加密方式") != std::string::npos,
                  "未知算法被拒绝且不误报 need_password");
        }
    }

    // ── 14. 空口令一律拒绝 ──
    {
        fs::path p = tmpFile("empty_pwd.fppx");
        Fppx2Result ex = fppx2Export({{"path", p.string()},
                                      {"mode", 1},
                                      {"graph", sampleGraph()},
                                      {"encrypted", true},
                                      {"password", ""}});
        CHECK(!ex.success, "空口令加密导出被拒绝");
        CHECK(!fs::exists(p), "被拒绝时不应留下文件");
    }

    // ── 15. 篡改检测（密文 / 索引 / 截断）──
    {
        fs::path p = tmpFile("tamper_src.fppx");
        Fppx2Result ex = fppx2Export({{"path", p.string()},
                                      {"mode", 1},
                                      {"description", "篡改测试"},
                                      {"graph", sampleGraph()},
                                      {"encrypted", true},
                                      {"password", pwd}});
        CHECK(ex.success, "生成篡改测试源文件");
        std::vector<uint8_t> b = readBin(p);
        size_t payOff = 0, idxOff = 0;
        uint32_t payLen = 0, idxLen = 0;
        findMod(b, FPPX2_MODULE_PAYLOAD, payOff, payLen);
        findMod(b, FPPX2_MODULE_ENCRYPTED, idxOff, idxLen);

        // (a) 翻转密文最后一字节 -> MAC 失配
        {
            std::vector<uint8_t> t = b;
            t[payOff + 5 + payLen - 1] ^= 0x01;
            fs::path tp = tmpFile("tamper_cipher.fppx");
            writeBin(tp, t);
            Fppx2Result r = fppx2Import(tp.string(), false, pwd);
            CHECK(!r.success, "密文被篡改时拒绝导入");
        }
        // (b) 改写索引里 0x03 条目的偏移 -> MAC 覆盖索引，同样失配
        {
            std::vector<uint8_t> t = b;
            const uint32_t k = u32At(t, 15);
            for (uint32_t i = 0; i < k; ++i) {
                const size_t e = 19 + 9 * static_cast<size_t>(i);
                if (t[e] == FPPX2_MODULE_PAYLOAD) t[e + 1] ^= 0x01;
            }
            fs::path tp = tmpFile("tamper_index.fppx");
            writeBin(tp, t);
            Fppx2Result r = fppx2Import(tp.string(), false, pwd);
            CHECK(!r.success, "索引被篡改时拒绝导入（MAC 覆盖索引）");
        }
        // (c) 截断
        {
            std::vector<uint8_t> t(b.begin(), b.begin() + b.size() / 2);
            fs::path tp = tmpFile("tamper_cut.fppx");
            writeBin(tp, t);
            Fppx2Result r = fppx2Import(tp.string(), false, pwd);
            CHECK(!r.success, "截断的加密文件被拒绝");
        }
        // (d) 只改 0x02 的迭代次数 -> 密钥不同 -> 拒绝
        {
            std::vector<uint8_t> t = b;
            t[idxOff + 7] ^= 0x01;
            fs::path tp = tmpFile("tamper_iters.fppx");
            writeBin(tp, t);
            Fppx2Result r = fppx2Import(tp.string(), false, pwd);
            CHECK(!r.success, "篡改迭代次数导致口令校验失败");
        }
    }

    // ── 16. 快速模式（0x02）带内层索引往返 ──
    {
        fs::path p = tmpFile("quick_idx.fppx");
        json items = json::array({{{"key", "input"}, {"params", {{"path", "a.mp4"}}},
                                  {"enabled", true}}});
        Fppx2Result ex = fppx2Export(
            {{"path", p.string()}, {"mode", 2}, {"description", "快速"}, {"quick_items", items}});
        CHECK(ex.success, "快速模式导出成功");
        std::vector<uint8_t> b = readBin(p);
        size_t payOff = 0;
        uint32_t payLen = 0;
        findMod(b, FPPX2_MODULE_PAYLOAD, payOff, payLen);
        CHECK(b[payOff + 5] == 0x01 && b[payOff + 6] == 0x09, "快速模式载荷以内层索引开头");
        Fppx2Result im = fppx2Import(p.string(), false);
        CHECK(im.success && im.quickItems.size() == 1, "快速模式带索引往返一致");

        // 快速模式也能加密
        fs::path pe = tmpFile("quick_enc.fppx");
        Fppx2Result ex2 = fppx2Export({{"path", pe.string()},
                                       {"mode", 2},
                                       {"quick_items", items},
                                       {"encrypted", true},
                                       {"password", pwd}});
        CHECK(ex2.success, "快速模式加密导出成功");
        Fppx2Result np = fppx2Import(pe.string(), false);
        CHECK(!np.success && np.needPassword, "快速模式加密文件需口令");
        Fppx2Result ok = fppx2Import(pe.string(), false, pwd);
        CHECK(ok.success && ok.quickItems.size() == 1, "快速模式加密往返一致");
    }

    // ── 17. 旧版格式不受影响（冻结）──
    {
        fs::path p = tmpFile("legacy_frozen.fppx");
        Fppx2Result ex = fppxLegacyExport({{"path", p.string()},
                                           {"graph", sampleGraph()},
                                           {"description", "旧版"}});
        CHECK(ex.success, "旧版导出仍成功");
        std::vector<uint8_t> b = readBin(p);
        CHECK(b.size() > 6 && b[4] == 1 && b[5] == 2, "旧版第 4/5 字节仍是 configMajor/Minor");
        Fppx2Result im = fppxAutoImport(p.string(), false);
        CHECK(im.success && !im.isNewFormat, "旧版经自动路由仍可导入");
    }

    // ── 18. 索引规则 5 的 32 位回绕：非法条目必须先在结构层被拒（回退线性扫描）──
    {
        auto put = [](std::vector<uint8_t>& v, uint32_t x) {
            v.push_back(static_cast<uint8_t>(x >> 24));
            v.push_back(static_cast<uint8_t>(x >> 16));
            v.push_back(static_cast<uint8_t>(x >> 8));
            v.push_back(static_cast<uint8_t>(x));
        };
        auto mod = [](std::vector<uint8_t>& out, uint8_t id, const std::vector<uint8_t>& pl) {
            out.push_back(id);
            out.push_back(static_cast<uint8_t>(pl.size() >> 24));
            out.push_back(static_cast<uint8_t>(pl.size() >> 16));
            out.push_back(static_cast<uint8_t>(pl.size() >> 8));
            out.push_back(static_cast<uint8_t>(pl.size()));
            out.insert(out.end(), pl.begin(), pl.end());
        };
        std::vector<uint8_t> f = {0x46, 0x50, 0x50, 0x58, 0xFF, 0x02};  // 快速模式
        std::vector<uint8_t> idxPl = {0x01, 0x09, 0x00, 0x00};
        put(idxPl, 3);
        idxPl.push_back(FPPX2_MODULE_INDEX);
        put(idxPl, 6);
        put(idxPl, 13 + 9 * 3);  // entry0 合法（索引自身）
        idxPl.push_back(0x01);
        put(idxPl, 46);
        put(idxPl, 0xFFFFFFF0u);  // entry1：46+size 在 32 位下回绕为 30
        const size_t e2 = idxPl.size();
        idxPl.push_back(FPPX2_MODULE_END);
        put(idxPl, 0);
        put(idxPl, 0);  // entry2 占位（回填真实 END 位置）
        mod(f, FPPX2_MODULE_INDEX, idxPl);
        const size_t afterIndex = f.size();  // = 46
        mod(f, FPPX2_MODULE_DESC, {'d'});
        mod(f, FPPX2_MODULE_ENCRYPTED, {FPPX2_ENCRYPT_NONE});
        std::vector<uint8_t> quickPay = {0x01, 0x09, 0x00, 0x00};
        put(quickPay, 2);
        quickPay.insert(quickPay.end(), 18, 0x00);  // 内层索引条目（读侧不使用）
        put(quickPay, 0);                           // [4B 参数项数 = 0]
        mod(f, FPPX2_MODULE_PAYLOAD, quickPay);
        mod(f, FPPX2_MODULE_CRC32, {0, 0, 0, 0});  // 占位，随后回填
        mod(f, FPPX2_MODULE_END, {});
        const size_t fileSize18 = f.size();
        const size_t crcStart18 = fileSize18 - FPPX2_MODULE_HEADER_LEN - 9;
        CHECK(afterIndex == 46, "回绕用例：索引模块恰为 40 字节");
        // entry2 落在 CRC 覆盖区内 -> 必须在算 CRC 之前回填，否则 CRC 必然失配
        const size_t e = 11 + e2;
        const size_t endOff18 = fileSize18 - FPPX2_MODULE_HEADER_LEN;
        f[e] = FPPX2_MODULE_END;
        f[e + 1] = static_cast<uint8_t>(endOff18 >> 24);
        f[e + 2] = static_cast<uint8_t>(endOff18 >> 16);
        f[e + 3] = static_cast<uint8_t>(endOff18 >> 8);
        f[e + 4] = static_cast<uint8_t>(endOff18);
        f[e + 5] = 0;
        f[e + 6] = 0;
        f[e + 7] = 0;
        f[e + 8] = FPPX2_MODULE_HEADER_LEN;
        const uint32_t crc18 = fppxCrc32(f.data(), crcStart18);
        f[crcStart18 + 5] = static_cast<uint8_t>(crc18 >> 24);
        f[crcStart18 + 6] = static_cast<uint8_t>(crc18 >> 16);
        f[crcStart18 + 7] = static_cast<uint8_t>(crc18 >> 8);
        f[crcStart18 + 8] = static_cast<uint8_t>(crc18);
        fs::path p = tmpFile("idx_overflow.fppx");
        writeBin(p, f);
        Fppx2Result r = fppx2Import(p.string(), false);
        bool fellBack = false;
        for (const auto& w : r.warnings)
            if (w.find("回退线性扫描") != std::string::npos) fellBack = true;
        CHECK(fellBack, "规则5回绕的索引被判结构非法并回退（不再落入越界报错分支）");
        CHECK(r.success && r.mode == 2, "回退后按真实模块序列成功解析");
    }

    // ── 19. 索引条目数上限：K 超限按结构非法回退（防大额 reserve 分配）──
    {
        auto put = [](std::vector<uint8_t>& v, uint32_t x) {
            v.push_back(static_cast<uint8_t>(x >> 24));
            v.push_back(static_cast<uint8_t>(x >> 16));
            v.push_back(static_cast<uint8_t>(x >> 8));
            v.push_back(static_cast<uint8_t>(x));
        };
        auto mod = [](std::vector<uint8_t>& out, uint8_t id, const std::vector<uint8_t>& pl) {
            out.push_back(id);
            out.push_back(static_cast<uint8_t>(pl.size() >> 24));
            out.push_back(static_cast<uint8_t>(pl.size() >> 16));
            out.push_back(static_cast<uint8_t>(pl.size() >> 8));
            out.push_back(static_cast<uint8_t>(pl.size()));
            out.insert(out.end(), pl.begin(), pl.end());
        };
        std::vector<uint8_t> quickPay = {0x01, 0x09, 0x00, 0x00};
        put(quickPay, 2);
        quickPay.insert(quickPay.end(), 18, 0x00);
        put(quickPay, 0);
        struct Mod {
            uint8_t id;
            std::vector<uint8_t> pl;
        };
        std::vector<Mod> mods;
        mods.push_back({FPPX2_MODULE_DESC, {'d'}});
        mods.push_back({FPPX2_MODULE_ENCRYPTED, {FPPX2_ENCRYPT_NONE}});
        for (int i = 0; i < 59; ++i) mods.push_back({0x07, {}});  // 未知模块填充
        mods.push_back({FPPX2_MODULE_PAYLOAD, quickPay});
        mods.push_back({FPPX2_MODULE_CRC32, {0, 0, 0, 0}});
        mods.push_back({FPPX2_MODULE_END, {}});
        const uint32_t K = static_cast<uint32_t>(1 + mods.size());  // 65 > 上限 64
        const size_t idxSize = 5 + 8 + 9 * static_cast<size_t>(K);
        std::vector<uint8_t> idxPl = {0x01, 0x09, 0x00, 0x00};
        put(idxPl, K);
        idxPl.push_back(FPPX2_MODULE_INDEX);
        put(idxPl, 6);
        put(idxPl, static_cast<uint32_t>(idxSize));
        size_t pos = 6 + idxSize;
        for (const Mod& m : mods) {
            idxPl.push_back(m.id);
            put(idxPl, static_cast<uint32_t>(pos));
            put(idxPl, static_cast<uint32_t>(5 + m.pl.size()));
            pos += 5 + m.pl.size();
        }
        CHECK(K == 65, "K 上限用例：条目数 65 > 上限 64");
        std::vector<uint8_t> f = {0x46, 0x50, 0x50, 0x58, 0xFF, 0x02};
        mod(f, FPPX2_MODULE_INDEX, idxPl);
        size_t crcStart = 0;
        for (const Mod& m : mods) {
            if (m.id == FPPX2_MODULE_CRC32) crcStart = f.size();
            mod(f, m.id, m.pl);
        }
        const uint32_t crc19 = fppxCrc32(f.data(), crcStart);
        f[crcStart + 5] = static_cast<uint8_t>(crc19 >> 24);
        f[crcStart + 6] = static_cast<uint8_t>(crc19 >> 16);
        f[crcStart + 7] = static_cast<uint8_t>(crc19 >> 8);
        f[crcStart + 8] = static_cast<uint8_t>(crc19);
        fs::path p = tmpFile("idx_toomany.fppx");
        writeBin(p, f);
        Fppx2Result r = fppx2Import(p.string(), false);
        bool fellBack = false;
        for (const auto& w : r.warnings)
            if (w.find("回退线性扫描") != std::string::npos) fellBack = true;
        CHECK(fellBack, "K 超过上限的索引被判结构非法并回退");
        CHECK(r.success && r.mode == 2, "K 超限回退后仍能按线性扫描解析成功");
    }

    // ── 20. 加密原语公开向量自校（规范 §12）──
    {
        auto toHex = [](const uint8_t* p, size_t n) {
            static const char* h = "0123456789abcdef";
            std::string s;
            for (size_t i = 0; i < n; ++i) {
                s.push_back(h[p[i] >> 4]);
                s.push_back(h[p[i] & 0x0F]);
            }
            return s;
        };
        auto fromHex = [](const std::string& s) {
            std::vector<uint8_t> v;
            auto nib = [](char c) { return c <= '9' ? c - '0' : (c | 0x20) - 'a' + 10; };
            for (size_t i = 0; i + 1 < s.size(); i += 2)
                v.push_back(static_cast<uint8_t>(nib(s[i]) * 16 + nib(s[i + 1])));
            return v;
        };
        {
            uint8_t d[32];
            const char* m = "abc";
            fppx_crypto::sha256(reinterpret_cast<const uint8_t*>(m), 3, d);
            CHECK(toHex(d, 32) ==
                      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                  "SHA-256(abc) 符合 FIPS 180-4");
        }
        {
            uint8_t d[32];
            const char* k = "Jefe";
            const char* msg = "what do ya want for nothing?";
            fppx_crypto::hmacSha256(reinterpret_cast<const uint8_t*>(k), 4,
                                    reinterpret_cast<const uint8_t*>(msg), 28, d);
            CHECK(toHex(d, 32) ==
                      "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843",
                  "HMAC-SHA256 符合 RFC 4231 TC2");
        }
        {
            std::vector<uint8_t> salt = fromHex("73616c74");
            std::vector<uint8_t> dk =
                fppx_crypto::pbkdf2HmacSha256("password", salt.data(), salt.size(), 4096, 32);
            CHECK(toHex(dk.data(), dk.size()) ==
                      "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a",
                  "PBKDF2-HMAC-SHA256 符合 RFC 6070 SHA-256 向量");
        }
        {
            // Cross-checked with Python hashlib.pbkdf2_hmac("sha256", password, b"salt", 2, 64).
            const uint8_t salt[] = {'s', 'a', 'l', 't'};
            const std::pair<size_t, const char*> vectors[] = {
                {64, "da45f9b3e39e006a52e97a707dfbc480b65073637b7289176bf8f8f00628b83c"
                     "65bf99cc52bd3f845dc89a46fd761043cc0e6a01dc3365550d605e94b01623ca"},
                {65, "6f3553a14dcf0e73271c6e26ca06693c24a7d8c0092da9dd4252f8013d559608"
                     "caf730ce72e780737f0824a3e5cff82e809879bce96f68037db676bf140782d1"},
                {128, "032afd6f985b90bb3aa161088baa57c6cee4f0e50b139f2ba40cfbc4346a957be"
                      "1ee0e84ddb81e5d9e28eb371a35454e9322cc8cb7c505fcaa303b4993f51e24"},
            };
            for (const auto& vector : vectors) {
                std::string password(vector.first, 'p');
                if (password.size() == 128) password[64] = '\0';
                const auto key = fppx_crypto::pbkdf2HmacSha256(password, salt, sizeof(salt), 2, 64);
                CHECK(toHex(key.data(), key.size()) == vector.second,
                      "PBKDF2 长密码预哈希保留 64B 边界、双输出块和内嵌 NUL 语义");
            }
            const std::string utf8Password = std::string(62, 'p') + u8"中🔒";
            const auto utf8Key = fppx_crypto::pbkdf2HmacSha256(utf8Password, salt, sizeof(salt), 2, 64);
            CHECK(toHex(utf8Key.data(), utf8Key.size()) ==
                      "235eb1788866abaab3445aca1fb3bc7d7744982bc1bf784f4ca679b2851419dc1"
                      "f29df7aa2b37c60afee3024b987199f35b27eece7b6bafad01153db37875133",
                  "PBKDF2 长密码按 UTF-8 原始字节预哈希，保留跨块字符语义");
        }
        {
            std::vector<uint8_t> key = fromHex("000102030405060708090a0b0c0d0e0f");
            std::vector<uint8_t> iv(16, 0);
            std::vector<uint8_t> pt = fromHex("00112233445566778899aabbccddeeff");
            std::vector<uint8_t> ct;
            fppx_crypto::aesCbcEncrypt(fppx_crypto::AesKeyBits::Aes128, key.data(), iv.data(),
                                       pt.data(), pt.size(), ct);
            CHECK(ct.size() >= 16 && toHex(ct.data(), 16) == "69c4e0d86a7b0430d8cdb78070b4c55a",
                  "AES-128 分组符合 FIPS-197 C.1");
        }
        {
            std::vector<uint8_t> key =
                fromHex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4");
            std::vector<uint8_t> iv = fromHex("000102030405060708090a0b0c0d0e0f");
            std::vector<uint8_t> pt =
                fromHex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51"
                        "30c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710");
            std::vector<uint8_t> ct;
            fppx_crypto::aesCbcEncrypt(fppx_crypto::AesKeyBits::Aes256, key.data(), iv.data(),
                                       pt.data(), pt.size(), ct);
            CHECK(toHex(ct.data(), 64) ==
                      "f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d"
                      "39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b",
                  "AES-256-CBC 4 组符合 NIST SP800-38A F.2.5");
        }
    }

    // ── 21. 读端迭代次数上限（必须"先拒绝"而不是先跑十几秒派生）──
    {
        fs::path p = tmpFile("iters_cap_src.fppx");
        Fppx2Result ex = fppx2Export({{"path", p.string()},
                                      {"mode", 1},
                                      {"description", "迭代上限"},
                                      {"graph", sampleGraph()},
                                      {"encrypted", true},
                                      {"password", pwd}});
        CHECK(ex.success, "生成迭代上限测试源文件");
        std::vector<uint8_t> b = readBin(p);
        size_t payOff = 0, idxOff = 0;
        uint32_t payLen = 0, idxLen = 0;
        findMod(b, FPPX2_MODULE_PAYLOAD, payOff, payLen);
        findMod(b, FPPX2_MODULE_ENCRYPTED, idxOff, idxLen);
        // 0x02 载荷布局 [1B algo][1B kdf][4B iters]...，iters 落在 模块偏移+5+2 起 4 字节
        {
            std::vector<uint8_t> t = b;
            const uint32_t over = FPPX2_PBKDF2_ITERS_MAX + 1; // 0x000F4241
            t[idxOff + 7] = static_cast<uint8_t>(over >> 24);
            t[idxOff + 8] = static_cast<uint8_t>(over >> 16);
            t[idxOff + 9] = static_cast<uint8_t>(over >> 8);
            t[idxOff + 10] = static_cast<uint8_t>(over);
            fs::path tp = tmpFile("iters_cap_over.fppx");
            writeBin(tp, t);
            Fppx2Result r = fppx2Import(tp.string(), false, pwd);
            CHECK(!r.success, "迭代次数超上限时拒绝导入");
            CHECK(!r.errors.empty() && r.errors.front().find("迭代次数") != std::string::npos,
                  "拒绝原因是迭代次数越界（而非先跑完整密钥派生再失败）");
        }
        {
            Fppx2Result r = fppx2Import(p.string(), false, pwd);
            CHECK(r.success, "上限内的默认迭代次数（20 万）照常往返");
        }
    }

    // ── 22. encrypt_algo 先按 int 校验、不收窄截断 ──
    {
        fs::path p = tmpFile("algo_range.fppx");
        // 0x102 收窄到 uint8 后是 0x02（合法值），必须原样拒绝
        Fppx2Result bad = fppx2Export({{"path", p.string()},
                                       {"mode", 1},
                                       {"graph", sampleGraph()},
                                       {"encrypted", true},
                                       {"password", pwd},
                                       {"encrypt_algo", 0x102}});
        CHECK(!bad.success, "encrypt_algo=0x102 被拒绝（不再截断成合法的 0x02）");
        CHECK(!fs::exists(p), "算法非法时不落盘");
        {
            fs::path q1 = tmpFile("algo128.fppx");
            Fppx2Result r1 = fppx2Export({{"path", q1.string()},
                                          {"mode", 1},
                                          {"graph", sampleGraph()},
                                          {"encrypted", true},
                                          {"password", pwd},
                                          {"encrypt_algo", 0x01}});
            CHECK(r1.success, "encrypt_algo=0x01（AES-128-CBC）仍可用");
            fs::path q2 = tmpFile("algo256.fppx");
            Fppx2Result r2 = fppx2Export({{"path", q2.string()},
                                          {"mode", 1},
                                          {"graph", sampleGraph()},
                                          {"encrypted", true},
                                          {"password", pwd},
                                          {"encrypt_algo", 0x02}});
            CHECK(r2.success, "encrypt_algo=0x02（AES-256-CBC）仍可用");
        }
    }

    // ── 23. JSON 输出对非法 UTF-8 免疫 ──
    // description 取自文件 0x01 模块的原始字节，可能不是合法 UTF-8：严格模式 dump()
    // 会抛 type_error.316，表现为"文件明明解析成功却导入失败"。JsonWriter 已切 replace。
    {
        json j = json::object();
        j["description"] = std::string("\xff\xfe bad utf8");
        bool strictThrew = false;
        try {
            (void)j.dump();
        } catch (const std::exception&) {
            strictThrew = true;
        }
        CHECK(strictThrew, "基线：严格模式 dump() 对非法 UTF-8 确实抛异常（兜底确有必要）");
        bool replaceOk = false;
        try {
            replaceOk = !j.dump(-1, ' ', false, json::error_handler_t::replace).empty();
        } catch (const std::exception&) {
            replaceOk = false;
        }
        CHECK(replaceOk, "replace 模式 dump() 不抛异常（JsonWriter 已采用该模式）");
    }

    // ── 24. 描述字段的 UTF-8 校验与 GBK 兜底 ──
    // 写端拒绝非法 UTF-8；读端尽力按 GBK 转码（Windows），否则丢弃 + warning，
    // 不再透传乱码字节给 GUI。
    {
        auto ok = [](const std::string& s) {
            return fppx2IsValidUtf8(reinterpret_cast<const uint8_t*>(s.data()), s.size());
        };
        CHECK(ok(""), "UTF-8 校验：空串合法");
        CHECK(ok("hello 中文 🎬"), "UTF-8 校验：常规中英 + emoji 合法");
        CHECK(ok("\xE4\xB8\xAD"), "UTF-8 校验：三字节序列（中）合法");
        CHECK(!ok("\xFF"), "UTF-8 校验：孤立前缀字节非法");
        CHECK(!ok("\xE4\xB8"), "UTF-8 校验：截断序列非法");
        CHECK(!ok("\xC0\x80"), "UTF-8 校验：超长编码（C0 80）非法");
        CHECK(!ok("\xED\xA0\x80"), "UTF-8 校验：代理区（U+D800）非法");
        CHECK(!ok("\xF4\x90\x80\x80"), "UTF-8 校验：越界（U+110000）非法");
        CHECK(!ok(std::string("ab\xFF\xFE", 4)), "UTF-8 校验：混入非法字节非法");

        // 写端：description 含非法字节 → fppx2Export 拒绝
        {
            Fppx2Result r = fppx2Export(json{
                {"path", tmpFile("enc_desc_bad.fppx").string()},
                {"mode", 1},
                {"description", std::string("bad \xFF desc")},
                {"graph", json::object()}});
            CHECK(!r.success && !r.errors.empty(),
                  "导出：description 含非法 UTF-8 被拒绝写盘");
        }
        // 读端兜底由导入路径调用 fppx2IsValidUtf8（GBK 转码在 Windows 分支），
        // 校验函数向量已覆盖判定本身；端到端 GBK 用例依赖本地代码页，不在此断言。
    }

    // Validate integer fields before narrowing to the on-disk representation.
    {
        const fs::path target = tmpFile("integer_range_preserved.fppx");
        const std::vector<uint8_t> sentinel = {'s', 'a', 'f', 'e'};
        writeBin(target, sentinel);
        for (const json& value : json::array({uint64_t(0x100000001ULL), int64_t(-4294967295LL),
                                             1.5, true, "1"})) {
            const auto mode = fppx2Export({{"path", target.string()}, {"mode", value}, {"graph", sampleGraph()}});
            CHECK(!mode.success && !mode.errors.empty(), "mode 必须为范围内的整数，不接受收窄别名");
            const auto algo = fppx2Export({{"path", target.string()}, {"graph", sampleGraph()},
                {"encrypted", true}, {"password", "test"}, {"encrypt_algo", value}});
            CHECK(!algo.success && !algo.errors.empty(), "encrypt_algo 在32位收窄之前校验原始整数");
            CHECK(readBin(target) == sentinel, "非法 mode/算法拒绝后原文件保留");
        }
    }

    // A pending export owns one complete write; misuse cannot publish partial bytes or leak it.
    {
        const fs::path target = tmpFile("pending_export_state.fppx");
        const std::vector<uint8_t> first = {'f', 'i', 'r', 's', 't'};
        const std::vector<uint8_t> second = {'s', 'e', 'c', 'o', 'n', 'd'};
        writeBin(target, second);
        std::string error;
        fs::path temporary;
        {
            fppx_detail::PendingExport pending(target);
            CHECK(!pending.commit(error) && readBin(target) == second, "未写入的临时文件不可发布");
            CHECK(pending.write(first, error), "临时文件首次完整写入成功");
            temporary = fs::u8path(pending.path());
            CHECK(!pending.write(second, error) && fs::u8path(pending.path()) == temporary &&
                      readBin(temporary) == first, "拒绝重复 write 并保留最初临时文件的所有权与内容");
        }
        CHECK(!fs::exists(temporary) && readBin(target) == second, "不 commit 时析构清理唯一临时文件并保留目标");
        {
            fppx_detail::PendingExport pending(target);
            CHECK(pending.write(first, error) && pending.commit(error), "完整临时文件仍可正常发布");
            CHECK(!pending.commit(error) && readBin(target) == first, "重复 commit 不会改变已发布文件");
        }
        {
            fppx_detail::PendingExport pending(tmpFile("nonexistent_pending_parent") / "file.fppx");
            CHECK(!pending.write(first, error) && !pending.commit(error), "创建失败的临时文件不可发布");
        }
    }

    // Shared semantic validation must guard invalid indices even for direct internal callers.
    {
        std::vector<fppx_detail::VNode> nodes;
        std::vector<std::string> errors, warnings;
        fppx_detail::buildVNodesFromJson(sampleGraph()["nodes"], nodes, errors, warnings);
        fppx_detail::validateGraphSemantics(nodes, {{-1, 1, false}, {1, 3, false}}, errors, warnings);
        CHECK(std::count(errors.begin(), errors.end(), "连线节点索引超出范围") == 2,
              "语义校验安全拒绝负数与越界节点索引");
        errors.clear();
        fppx_detail::validateLogicBlocks(json::array({{{"childNodeIds", {"invalid"}}}}),
                                        {{"invalid", -1}}, nodes, errors);
        CHECK(!errors.empty(), "逻辑块校验拒绝映射中的越界节点索引");
    }

    std::printf("== %d passed, %d failed ==\n", g_passed, g_failed);
    return g_failed == 0 ? 0 : 1;
}
