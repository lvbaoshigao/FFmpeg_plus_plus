#include "fppx_validate.h"

#include <algorithm>
#include <cstdio>
#include <cmath>
#include <functional>
#include <map>
#include <mutex>
#include <random>
#include <regex>
#include <set>

#include "fppx2_format.h"
#include "fppx_import_budget.h"

namespace ffmpegpp {
namespace fppx_detail {

namespace {
bool validPluginGraphMetadata(const json& snapshot) {
    auto textMatches = [](const json& value, const std::regex& pattern) {
        return value.is_string() && value.get_ref<const std::string&>().size() <= 128 &&
               std::regex_match(value.get_ref<const std::string&>(), pattern);
    };
    static const std::regex color("#[0-9A-Fa-f]{6}");
    static const std::regex identifier("[A-Za-z][A-Za-z0-9_.-]*");
    static const std::regex pluginId("[a-z][a-z0-9]*([.-][a-z0-9]+)*[.][a-z0-9]+([.-][a-z0-9]+)*");
    static const std::set<std::string> categories = {"source", "transform", "analyze", "output", "control"};
    if (snapshot.contains("default_color") && !textMatches(snapshot["default_color"], color)) return false;
    if (snapshot.contains("output_policy") && snapshot["output_policy"] != "required" &&
        snapshot["output_policy"] != "optional") return false;
    if (snapshot.contains("category") && (!snapshot["category"].is_string() ||
        !categories.count(snapshot["category"].get_ref<const std::string&>()))) return false;
    if (!snapshot.contains("connection_rules")) return true;
    const auto& rules = snapshot["connection_rules"];
    if (!rules.is_object()) return false;
    for (const auto& direction : rules.items()) {
        if (direction.key() != "upstream" && direction.key() != "downstream") return false;
        const auto& rule = direction.value();
        if (!rule.is_object() || rule.size() != 1 || !rule.contains("deny") ||
            !rule["deny"].is_array() || rule["deny"].size() > 64) return false;
        std::set<std::string> seen;
        for (const auto& selector : rule["deny"]) {
            if (!selector.is_object()) return false;
            if (selector.size() == 1 && selector.contains("builtin_type")) {
                const auto& name = selector["builtin_type"];
                if (!name.is_string() || name == "plugin" || name == "unknown" ||
                    !findTypeByName(name.get_ref<const std::string&>())) return false;
            } else if (selector.size() == 1 && selector.contains("category")) {
                const auto& name = selector["category"];
                if (!name.is_string() || !categories.count(name.get_ref<const std::string&>())) return false;
            } else if (selector.size() == 2 && selector.contains("plugin_id") && selector.contains("node_id")) {
                if (!textMatches(selector["plugin_id"], pluginId) ||
                    !textMatches(selector["node_id"], identifier)) return false;
            } else {
                return false;
            }
            // Serialize only validated, tiny selectors; hostile nested/large values
            // must not allocate a second JSON string before being rejected.
            if (!seen.insert(selector.dump()).second) return false;
        }
    }
    return true;
}

uint8_t mediaKindFromParam(const json& params) {
    if (!params.is_object()) return MK_NONE;
    const auto it = params.find("media_type");
    if (it == params.end() || !it->is_string()) return MK_NONE;
    const std::string& type = it->get_ref<const std::string&>();
    if (type == "video") return MK_VIDEO;
    if (type == "image") return MK_IMAGE;
    if (type == "audio") return MK_AUDIO;
    return MK_NONE;
}
} // namespace

void resolveGenericMediaPorts(VNode& node, const json& params,
                              std::vector<std::string>& errors) {
    // Snapshots describe file structure only; execution uses the enabled catalog.
    if (node.spec && std::string(node.spec->name) == "plugin") {
        auto invalid = [&]() { errors.push_back("插件节点缺少有效的 v1 端口快照"); };
        if (!params.is_object() || !params.contains("_plugin") || !params["_plugin"].is_object()) {
            invalid(); return;
        }
        const auto& envelope = params["_plugin"];
        if (!envelope.contains("snapshot") || !envelope["snapshot"].is_object()) {
            invalid(); return;
        }
        const auto& snapshot = envelope["snapshot"];
        if (!validPluginGraphMetadata(snapshot)) { invalid(); return; }
        if (!snapshot.contains("IO") || !snapshot["IO"].is_object() ||
            !snapshot["IO"].contains("inputs") || snapshot["IO"]["inputs"] != 1 ||
            !snapshot["IO"].contains("outputs") || snapshot["IO"]["outputs"] != 1 ||
            (snapshot.contains("input_types") && (!snapshot["input_types"].is_array() ||
             snapshot["input_types"].empty() || snapshot["input_types"].size() > 3)) ||
            !snapshot.contains("output_type") || !snapshot["output_type"].is_string() ||
            !snapshot.contains("IsLogic") || !snapshot["IsLogic"].is_boolean()) {
            invalid(); return;
        }
        auto kind = [](const json& value) -> uint8_t {
            if (!value.is_string()) return MK_NONE;
            if (value == "video") return MK_VIDEO;
            if (value == "image") return MK_IMAGE;
            if (value == "audio") return MK_AUDIO;
            return MK_NONE;
        };
        uint8_t inputs = MK_VIDEO | MK_IMAGE | MK_AUDIO;
        if (snapshot.contains("input_types")) {
            inputs = MK_NONE;
            for (const auto& value : snapshot["input_types"]) {
                const auto k = kind(value);
                if (k == MK_NONE || (inputs & k) != 0) { invalid(); return; }
                inputs |= k;
            }
        }
        const auto output = kind(snapshot["output_type"]);
        if (output == MK_NONE) { invalid(); return; }
        node.mediaIn = inputs;
        node.mediaOut = output;
        node.allowControl = snapshot["IsLogic"].get<bool>();
        return;
    }
    // 注册了 media_type 的节点由用户选择实际媒体类型；允许范围仍以注册表为准。
    if (!node.spec || node.spec->isGate || !node.spec->paramKeys.count("media_type")) return;
    const uint8_t supported = node.spec->mediaIn;

    const uint8_t selected = mediaKindFromParam(params);
    if (selected == MK_NONE) {
        errors.push_back("通用节点「" + node.label + "」缺少有效的 media_type（video/image/audio）");
        return;
    }
    if ((supported & selected) == 0) {
        const char* kind = selected == MK_AUDIO ? "audio" :
                           selected == MK_IMAGE ? "image" : "video";
        errors.push_back("通用节点「" + node.label + "」不支持 media_type=" + kind);
        return;
    }
    node.mediaIn = selected;
    node.mediaOut = selected;
}

std::string shortId(const std::string& uuid) {
    return uuid.size() > 8 ? uuid.substr(0, 8) : uuid;
}

// UUID v4
std::string genUuid() {
    static std::mutex m;
    static std::mt19937_64 gen(std::random_device{}());
    std::lock_guard<std::mutex> lock(m);
    uint64_t a = gen(), b = gen();
    a = (a & 0xFFFFFFFFFFFF0FFFULL) | 0x0000000000004000ULL; // version 4
    b = (b & 0x3FFFFFFFFFFFFFFFULL) | 0x8000000000000000ULL; // variant
    char buf[40];
    std::snprintf(buf, sizeof(buf), "%08x-%04x-%04x-%04x-%04x%08x",
                  static_cast<unsigned>(a >> 32), static_cast<unsigned>((a >> 16) & 0xFFFF),
                  static_cast<unsigned>(a & 0xFFFF), static_cast<unsigned>(b >> 48),
                  static_cast<unsigned>((b >> 32) & 0xFFFF), static_cast<unsigned>(b & 0xFFFFFFFF));
    return buf;
}

uint8_t startMediaOut(const json& params) {
    std::string t = params.value("file_media_type", std::string("video"));
    if (t == "image") return MK_IMAGE;
    if (t == "audio") return MK_AUDIO;
    return MK_VIDEO;
}

void buildVNodesFromJson(const json& nodes, std::vector<VNode>& out,
                         std::vector<std::string>& errors, std::vector<std::string>& warnings) {
    (void)warnings;
    std::set<std::string> seen;
    int idx = 0;
    for (const auto& n : nodes) {
        std::string uuid = n.value("id", std::string(""));
        std::string type = n.value("type", std::string(""));
        if (uuid.empty() || type.empty()) {
            errors.push_back("第 " + std::to_string(idx) + " 个节点缺少 id 或 type");
            ++idx;
            continue;
        }
        if (seen.count(uuid)) errors.push_back("节点 id 重复: " + shortId(uuid));
        seen.insert(uuid);

        VNode v;
        v.uuid = uuid;
        v.fileId = idx;
        const std::string gate = n.value(n.contains("gate") ? "gate" : "gateType", std::string(""));
        if (type == "unknown") {
            v.isUnknown = true;
            v.typeIdInt = n.value("type_id", static_cast<uint64_t>(0));
            if (v.typeIdInt == 0) {
                errors.push_back("未知节点 " + shortId(uuid) + " 缺少 type_id，无法写入文件");
            }
            v.label = "未知节点(" + std::to_string(v.typeIdInt) + ")";
        } else if (type == "plugin" && !gate.empty()) {
            errors.push_back("插件媒体节点不能冒充逻辑门");
            v.label = "非法插件逻辑门";
        } else if (!gate.empty()) {
            v.spec = findGateByName(gate);
            if (!v.spec) {
                errors.push_back("未知的逻辑门类型: " + gate);
                v.label = "未知门(" + gate + ")";
            } else {
                v.label = v.spec->zhLabel;
                v.isStart = false; // 门节点不是源文件
            }
        } else {
            v.spec = findTypeByName(type);
            if (!v.spec) {
                errors.push_back("未知的节点类型: " + type);
                v.label = "未知类型(" + type + ")";
            } else {
                v.label = v.spec->zhLabel;
                v.isStart = (v.spec->name == std::string("start"));
                v.isOutput = (v.spec->name == std::string("output"));
                const json params = n.contains("params") && n["params"].is_object()
                                        ? n["params"] : json::object();
                if (v.isStart) v.mediaOut = startMediaOut(params);
                resolveGenericMediaPorts(v, params, errors);
            }
        }
        out.push_back(v);
        ++idx;
    }
}

void validateGraphSemantics(const std::vector<VNode>& nodes, const std::vector<VEdge>& edges,
                            std::vector<std::string>& errors, std::vector<std::string>& warnings) {
    const int n = static_cast<int>(nodes.size());
    auto labelOf = [&](int i) -> std::string {
        return (i >= 0 && i < n) ? nodes[i].label : "???";
    };
    auto known = [&](int i) {
        return i >= 0 && i < n && !nodes[i].isUnknown && nodes[i].spec != nullptr;
    };

    // 结构节点必须齐备
    int startCount = 0, outputCount = 0;
    for (const auto& v : nodes) {
        if (v.isStart) ++startCount;
        if (v.isOutput) ++outputCount;
    }
    if (startCount == 0) errors.push_back("图中没有源文件节点");
    if (outputCount == 0) errors.push_back("图中没有输出节点");

    // 非门节点（除 start/output）必须各有一进一出数据连线
    std::vector<bool> hasDataIn(n, false), hasDataOut(n, false);
    for (const auto& e : edges) {
        if (!e.control) {
            if (e.from >= 0 && e.from < n) hasDataOut[e.from] = true;
            if (e.to >= 0 && e.to < n) hasDataIn[e.to] = true;
        }
    }
    for (int i = 0; i < n; ++i) {
        const VNode& v = nodes[i];
        if (v.isUnknown || v.isStart || v.isOutput || (v.spec && v.spec->isGate)) continue;
        if (!hasDataIn[i]) errors.push_back("节点「" + v.label + "#" + shortId(v.uuid) + "」缺少数据输入连线");
        if (!hasDataOut[i]) errors.push_back("节点「" + v.label + "#" + shortId(v.uuid) + "」缺少数据输出连线");
    }

    std::map<int, int> gateCtrlIn; // 门节点 → 控制输入数
    for (const auto& e : edges) {
        if (e.from < 0 || e.from >= n || e.to < 0 || e.to >= n) {
            errors.push_back("连线节点索引超出范围");
            continue;
        }
        if (e.from == e.to) {
            errors.push_back("节点「" + labelOf(e.from) + "」不能连接自身");
            continue;
        }
        if (e.control) {
            if (known(e.from) && !nodes[e.from].allowControl)
                errors.push_back("插件节点「" + labelOf(e.from) + "」未声明控制输出能力");
            if (known(e.to) && !nodes[e.to].allowControl)
                errors.push_back("插件节点「" + labelOf(e.to) + "」未声明使能输入能力");
            // 源端必须有控制输出能力：门节点或非起始节点（状态输出）
            if (known(e.from) && nodes[e.from].spec && !nodes[e.from].spec->isGate &&
                nodes[e.from].isStart) {
                errors.push_back("源文件节点「" + labelOf(e.from) + "」没有控制输出端口");
            }
            // 目标端：非起始节点（使能端）；源文件节点没有使能输入
            if (known(e.to) && nodes[e.to].spec && !nodes[e.to].spec->isGate && nodes[e.to].isStart) {
                errors.push_back("源文件节点「" + labelOf(e.to) + "」没有使能输入端");
            }
            if (known(e.to) && nodes[e.to].spec && nodes[e.to].spec->isGate) {
                ++gateCtrlIn[e.to];
            }
        } else {
            // 数据连线：端口方向 + 媒体类型兼容
            if (known(e.from) && nodes[e.from].mediaOut == MK_NONE &&
                nodes[e.from].spec->mediaOut == MK_NONE) {
                errors.push_back("节点「" + labelOf(e.from) + "」没有数据输出端口");
            }
            if (known(e.to) && nodes[e.to].spec && nodes[e.to].spec->mediaIn == MK_NONE) {
                errors.push_back("节点「" + labelOf(e.to) + "」没有数据输入端口");
            }
            if (known(e.from) && known(e.to) && nodes[e.from].spec && nodes[e.to].spec &&
                !nodes[e.from].spec->isGate && !nodes[e.to].spec->isGate) {
                uint8_t outM = nodes[e.from].mediaOut ? nodes[e.from].mediaOut
                                                      : nodes[e.from].spec->mediaOut;
                uint8_t inM = nodes[e.to].mediaIn ? nodes[e.to].mediaIn
                                                    : nodes[e.to].spec->mediaIn;
                if ((outM & inM) == 0) {
                    auto mk = [](uint8_t m) {
                        std::string s;
                        if (m & MK_VIDEO) s += "视频";
                        if (m & MK_IMAGE) s += "图片";
                        if (m & MK_AUDIO) s += "音频";
                        return s.empty() ? std::string("无") : s;
                    };
                    errors.push_back("连线媒体类型不兼容：「" + labelOf(e.from) + "」输出(" +
                                     mk(outM) + ") → 「" + labelOf(e.to) + "」只接受(" + mk(inM) + ")");
                }
            }
            if (nodes[e.from].isUnknown || nodes[e.to].isUnknown) {
                warnings.push_back("连线涉及未知节点，跳过其媒体类型检查");
            }
        }
    }

    // 门输入数上限
    for (const auto& [gi, cnt] : gateCtrlIn) {
        const VNode& v = nodes[gi];
        if (v.spec && cnt > v.spec->gateArity) {
            errors.push_back("逻辑门「" + v.label + "」的控制输入数 " + std::to_string(cnt) +
                             " 超过上限 " + std::to_string(v.spec->gateArity));
        }
    }

    // 构造一次邻接表，复用于起点可达性和环检测。
    std::vector<std::vector<int>> dataAdj(n), allAdj(n);
    for (const auto& e : edges) {
        if (e.from < 0 || e.from >= n || e.to < 0 || e.to >= n) continue;
        allAdj[e.from].push_back(e.to);
        if (!e.control) dataAdj[e.from].push_back(e.to);
    }

    // start → output 可达性（沿数据连线）。反向遍历从输出标记可达集，
    // 避免每个源节点都重新分配 visited 并重复扫描整张图。
    {
        std::vector<bool> reachesOutput(n, false);
        std::vector<int> stack;
        for (int i = 0; i < n; ++i) {
            if (nodes[i].isOutput) {
                reachesOutput[i] = true;
                stack.push_back(i);
            }
        }
        std::vector<std::vector<int>> reverseDataAdj(n);
        for (int from = 0; from < n; ++from)
            for (int to : dataAdj[from]) reverseDataAdj[to].push_back(from);
        while (!stack.empty()) {
            const int cur = stack.back();
            stack.pop_back();
            for (int prev : reverseDataAdj[cur]) {
                if (reachesOutput[prev]) continue;
                reachesOutput[prev] = true;
                stack.push_back(prev);
            }
        }
        for (int i = 0; i < n; ++i) {
            if (nodes[i].isStart && !reachesOutput[i])
                errors.push_back("源文件节点「" + labelOf(i) + "」没有连到任何输出节点");
        }
    }

    // 环检测（数据 + 控制连线，迭代式 DFS 三色标记，避免深图耗尽调用栈）。
    {
        auto& adj = allAdj;
        std::vector<int> color(n, 0); // 0 未访问 1 栈内 2 完成
        std::vector<int> path;
        std::vector<std::string> cycleNodes;
        struct DfsFrame {
            int node;
            size_t nextNeighbor;
        };
        std::vector<DfsFrame> stack;
        for (int root = 0; root < n; ++root) {
            if (color[root] != 0) continue;
            color[root] = 1;
            path.push_back(root);
            stack.push_back({root, 0});
            bool foundCycle = false;
            while (!stack.empty()) {
                DfsFrame& frame = stack.back();
                const auto& neighbors = adj[frame.node];
                if (frame.nextNeighbor == neighbors.size()) {
                    color[frame.node] = 2;
                    path.pop_back();
                    stack.pop_back();
                    continue;
                }
                const int next = neighbors[frame.nextNeighbor++];
                if (color[next] == 1) {
                    cycleNodes.clear();
                    bool inCycle = false;
                    for (int node : path) {
                        if (node == next) inCycle = true;
                        if (inCycle) cycleNodes.push_back(nodes[node].label);
                    }
                    foundCycle = true;
                    break;
                }
                if (color[next] == 0) {
                    color[next] = 1;
                    path.push_back(next);
                    stack.push_back({next, 0});
                }
            }
            if (foundCycle) {
                std::string cyc;
                for (size_t k = 0; k < cycleNodes.size(); ++k) {
                    if (k) cyc += " → ";
                    cyc += "「" + cycleNodes[k] + "」";
                }
                errors.push_back("图中存在环路: " + cyc);
                break;
            }
        }
    }
}

json validateLogicBlocks(const json& logicBlocks, const std::map<std::string, int>& uuidToFile,
                         const std::vector<VNode>& nodes, std::vector<std::string>& errors) {
    json outBlocks = json::array();
    std::map<int, int> owner; // fileId → 逻辑块序号
    int bi = 0;
    if (!logicBlocks.is_array()) return outBlocks;
    for (const auto& lb : logicBlocks) {
        json out;
        out["id"] = lb.value("id", std::string(""));
        if (out["id"].get<std::string>().empty()) out["id"] = genUuid();
        out["type"] = lb.value("type", std::string("loop"));
        out["name"] = lb.value("name", std::string(""));
        out["params"] = lb.value("params", json::object());
        out["x"] = lb.value("x", 0.0);
        out["y"] = lb.value("y", 0.0);
        out["width"] = lb.value("width", 200.0);
        out["height"] = lb.value("height", 100.0);
        json children = json::array();
        if (lb.contains("childNodeIds") && lb["childNodeIds"].is_array()) {
            for (const auto& cid : lb["childNodeIds"]) {
                std::string cuuid = cid.get<std::string>();
                auto it = uuidToFile.find(cuuid);
                if (it == uuidToFile.end()) {
                    errors.push_back("逻辑块「" + out["name"].get<std::string>() +
                                     "」引用了不存在的节点 " + shortId(cuuid));
                    continue;
                }
                auto owned = owner.find(it->second);
                if (owned != owner.end() && owned->second != bi) {
                    errors.push_back("节点同时属于多个逻辑块: " + shortId(cuuid));
                    continue;
                }
                owner[it->second] = bi;
                if (it->second < 0 || static_cast<size_t>(it->second) >= nodes.size()) {
                    errors.push_back("逻辑块节点索引超出范围: " + shortId(cuuid));
                    continue;
                }
                const VNode& v = nodes[it->second];
                if (v.isStart || v.isOutput) {
                    errors.push_back("逻辑块不能包含源文件/输出节点: " + v.label);
                    continue;
                }
                children.push_back(cuuid);
            }
        }
        out["childNodeIds"] = children;
        outBlocks.push_back(out);
        ++bi;
    }
    return outBlocks;
}

namespace {
void documentError(std::vector<std::string>& errors, const std::string& message) {
    if (errors.size() < 64) errors.push_back(message);
}

bool documentText(const json& object, const char* field, bool required,
                  std::vector<std::string>& errors) {
    auto it = object.find(field);
    if (it == object.end()) {
        if (required) documentError(errors, std::string("文档缺少字段 ") + field);
        return !required;
    }
    if (!it->is_string() || (required && it->get_ref<const std::string&>().empty())) {
        documentError(errors, std::string("文档字段必须是有效字符串: ") + field);
        return false;
    }
    return true;
}

void documentObjectFields(const json& object, std::vector<std::string>& errors, bool block = false) {
    auto params = object.find("params");
    if (params != object.end() && !params->is_object())
        documentError(errors, "文档 params 必须是对象");
    for (const char* field : {"x", "y", "width", "height"}) {
        if (!block && (std::string(field) == "width" || std::string(field) == "height")) continue;
        auto it = object.find(field);
        if (it != object.end() && (!it->is_number() || !std::isfinite(it->get<double>())))
            documentError(errors, std::string("文档坐标/尺寸必须是有限数值: ") + field);
    }
}
} // namespace

void validateDocumentStructure(const json& graph, std::vector<std::string>& errors) {
    if (!graph.is_object()) {
        documentError(errors, "graph 必须是对象");
        return;
    }
    for (const char* field : {"nodes", "connections", "logicBlocks"}) {
        if (graph.contains(field) && !graph[field].is_array())
            documentError(errors, std::string("文档字段必须是数组: ") + field);
    }
    std::set<std::string> nodeIds, edgeIds, blockIds;
    const json emptyNodes = json::array();
    const auto& nodes = graph.contains("nodes") && graph["nodes"].is_array() ? graph["nodes"] : emptyNodes;
    for (const auto& node : nodes) {
        checkImportCancelled();
        if (!node.is_object()) { documentError(errors, "节点必须是对象"); continue; }
        if (documentText(node, "id", true, errors) &&
            !nodeIds.insert(node["id"].get<std::string>()).second)
            documentError(errors, "节点 id 重复");
        documentText(node, "type", true, errors);
        documentText(node, "gate", false, errors);
        documentText(node, "gateType", false, errors);
        auto typeId = node.find("type_id");
        if (typeId != node.end() && !typeId->is_string() && !typeId->is_number_integer())
            documentError(errors, "节点 type_id 必须是整数或精确字符串");
        documentObjectFields(node, errors);
    }
    if (graph.contains("connections") && graph["connections"].is_array()) {
        for (const auto& edge : graph["connections"]) {
            checkImportCancelled();
            if (!edge.is_object()) { documentError(errors, "连线必须是对象"); continue; }
            if (documentText(edge, "id", true, errors) &&
                !edgeIds.insert(edge["id"].get<std::string>()).second)
                documentError(errors, "连线 id 重复");
            for (const char* endpoint : {"from", "to"}) {
                if (documentText(edge, endpoint, true, errors) &&
                    !nodeIds.count(edge[endpoint].get<std::string>()))
                    documentError(errors, "连线引用了不存在的节点");
            }
            if (edge.contains("kind")) documentText(edge, "kind", true, errors);
            for (const char* port : {"fromPort", "toPort"})
                if (edge.contains(port)) documentText(edge, port, false, errors);
            auto order = edge.find("order");
            if (order != edge.end() &&
                (!order->is_number_integer() || (order->is_number_integer() && *order < 0)))
                documentError(errors, "连线 order 必须是非负整数");
        }
    }
    if (graph.contains("logicBlocks") && graph["logicBlocks"].is_array()) {
        for (const auto& block : graph["logicBlocks"]) {
            checkImportCancelled();
            if (!block.is_object()) { documentError(errors, "逻辑块必须是对象"); continue; }
            if (documentText(block, "id", true, errors) &&
                !blockIds.insert(block["id"].get<std::string>()).second)
                documentError(errors, "逻辑块 id 重复");
            documentText(block, "type", true, errors);
            documentText(block, "name", false, errors);
            documentObjectFields(block, errors, true);
            auto children = block.find("childNodeIds");
            if (children != block.end()) {
                if (!children->is_array()) documentError(errors, "逻辑块 childNodeIds 必须是数组");
                else for (const auto& child : *children)
                    if (!child.is_string() || !nodeIds.count(child.get<std::string>()))
                        documentError(errors, "逻辑块引用了不存在的节点");
            }
            if (block.value("type", json()) == "selectiveLoop" && block.contains("params") &&
                block["params"].is_object() && block["params"].contains("selections")) {
                const auto& selections = block["params"]["selections"];
                if (!selections.is_array()) documentError(errors, "selections 必须是数组");
                else for (const auto& selection : selections) {
                    if (!selection.is_object()) { documentError(errors, "selection 必须是对象"); continue; }
                    if (selection.contains("nodeId") &&
                        ( !documentText(selection, "nodeId", true, errors) ||
                          !nodeIds.count(selection["nodeId"].get<std::string>())))
                        documentError(errors, "selection 引用了不存在的节点");
                }
            }
        }
    }
}

void validateQuickItemsStructure(const json& items, std::vector<std::string>& errors) {
    if (!items.is_array()) { documentError(errors, "quick_items 必须是数组"); return; }
    for (const auto& item : items) {
        checkImportCancelled();
        if (!item.is_object()) { documentError(errors, "快速参数项必须是对象"); continue; }
        documentText(item, "key", true, errors);
        if (item.contains("params") && !item["params"].is_object())
            documentError(errors, "快速 params 必须是对象");
        if (item.contains("enabled") && !item["enabled"].is_boolean())
            documentError(errors, "快速 enabled 必须是布尔值");
    }
}

} // namespace fppx_detail
} // namespace ffmpegpp
