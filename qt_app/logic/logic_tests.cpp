#include "gate_engine.hpp"
#include "logic_block_dialog.hpp"
#include "theme.h"
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDialogButtonBox>
#include <QLineEdit>
#include <QLabel>
#include <QPushButton>
#include <QSpinBox>
#include <QTest>
#include <QRegularExpression>
#include <set>
#include <limits>

using namespace ffmpegpp;
using namespace ffmpegpp::logic;
namespace {
model::PipelineNode makeNode(std::string id, model::PipelineStepType type, model::Json params = model::Json::object(), std::optional<std::string> gate = std::nullopt) {
    return {std::move(id), type, std::move(params), 0.0, 0.0, std::move(gate)};
}
model::PipelineGraph mediaGraph(bool typed = true) {
    model::PipelineGraph graph;
    model::Json sourceParams = model::Json::object();
    if (typed) sourceParams["file_media_type"] = "video";
    graph.nodes.emplace_back(makeNode("src", model::PipelineStepType::start, sourceParams));
    graph.nodes.emplace_back(makeNode("video", model::PipelineStepType::videoFilter));
    graph.nodes.emplace_back(makeNode("audio", model::PipelineStepType::audioVolume));
    graph.nodes.emplace_back(makeNode("out", model::PipelineStepType::output));
    return graph;
}
model::Json pluginDefinition() {
    return {{"version", "1.2.3"}, {"schema_version", 1}, {"IsLogic", true},
        {"category", "transform"}, {"input_types", {"video"}}, {"output_type", "video"},
        {"IO", {{"inputs", 1}, {"outputs", 1}}}};
}
model::PipelineNode pluginNode() {
    return makeNode("plugin", model::PipelineStepType::plugin,
        {{"_plugin", {{"id", "plug"}, {"node", "n"}, {"version", "1.2.3"},
            {"schema_version", 1}, {"snapshot", pluginDefinition()}}}});
}
void expectCode(const model::PipelineGraph& graph, const ConnectionRequest& request, ConnectionErrorCode code) {
    const auto before = graph.toJson();
    const auto proposed = ConnectionPolicy::propose(graph, request, "rejected");
    const auto result = proposed.result;
    QVERIFY(!proposed.connection);
    QVERIFY(graph.toJson() == before);
    QCOMPARE(static_cast<int>(result.code), static_cast<int>(code));
    QVERIFY(!result.reason.empty());
    QVERIFY(QString::fromStdString(result.reason).contains(QRegularExpression("[\u4e00-\u9fff]")));
}
}
class LogicTests final : public QObject {
    Q_OBJECT
private slots:
    void policy() {
        auto graph = mediaGraph();
        expectCode(graph, {"missing", "video", "data"}, ConnectionErrorCode::endpointNotFound);
        expectCode(graph, {"video", "video", "data"}, ConnectionErrorCode::selfConnection);
        expectCode(graph, {"src", "video", "side"}, ConnectionErrorCode::unknownKind);
        expectCode(graph, {"src", "video", "data", "p", std::nullopt}, ConnectionErrorCode::namedPortUnsupported);
        expectCode(graph, {"src", "video", "data", std::nullopt, "p"}, ConnectionErrorCode::namedPortUnsupported);
        graph.nodes.emplace_back(makeNode("unknown", model::PipelineStepType::unknown));
        expectCode(graph, {"unknown", "video", "data"}, ConnectionErrorCode::unknownNodeType);
        graph.nodes.emplace_back(makeNode("badGate", model::PipelineStepType::start, model::Json::object(), "missing"));
        expectCode(graph, {"badGate", "video", "control"}, ConnectionErrorCode::unknownGateType);
        expectCode(graph, {"video", "audio", "data"}, ConnectionErrorCode::mediaMismatch);
        graph.nodes.push_back(makeNode("generic", model::PipelineStepType::mediaScale));
        expectCode(graph, {"src", "generic", "data"}, ConnectionErrorCode::mediaMismatch);
        graph.nodes.back().setGenericMediaType(model::MediaType::video);
        QVERIFY(ConnectionPolicy::validate(graph, {"src", "generic", "data"}));
        expectCode(graph, {"src", "video", "control"}, ConnectionErrorCode::invalidControlPort);
        graph.connections.emplace_back("e1", "src", "video", "data");
        expectCode(graph, {"src", "video", "data"}, ConnectionErrorCode::duplicateConnection);
        graph.nodes.emplace_back(makeNode("src2", model::PipelineStepType::start, model::Json::object({{"file_media_type", "video"}})));
        expectCode(graph, {"src2", "video", "data"}, ConnectionErrorCode::singleInputFull);
        auto invalidData = mediaGraph();
        expectCode(invalidData, {"out", "video", "data"}, ConnectionErrorCode::invalidDataPort);
        auto cycle = mediaGraph();
        cycle.nodes.emplace_back(makeNode("step2", model::PipelineStepType::videoFilter));
        cycle.connections.emplace_back("a", "video", "step2", "data");
        expectCode(cycle, {"step2", "video", "data"}, ConnectionErrorCode::cycle);
        model::Connection named("n", "src", "video", "data", std::string("data"), std::nullopt);
        QCOMPARE(static_cast<int>(ConnectionPolicy::metadataError(named).code), static_cast<int>(ConnectionErrorCode::namedPortUnsupported));
        model::Connection badKind("k", "src", "video", "other");
        QCOMPARE(static_cast<int>(ConnectionPolicy::metadataError(badKind).code), static_cast<int>(ConnectionErrorCode::unknownKind));
        const auto proposed = ConnectionPolicy::propose(mediaGraph(), {"src", "video", "data"}, "new");
        QVERIFY(proposed.result.accepted());
        QVERIFY(proposed.connection.has_value());
        QVERIFY(proposed.connection->id == "new");
    }
    void inferredSourceAndOr() {
        auto graph = mediaGraph(false);
        QVERIFY(ConnectionPolicy::validate(graph, {"src", "video", "data"}).accepted());
        graph.connections.emplace_back("toVideo", "src", "video", "data");
        expectCode(graph, {"src", "audio", "data"}, ConnectionErrorCode::incompatibleBranches);
        QCOMPARE(mergeControlOr({false, false}), std::optional<bool>(false));
        QCOMPARE(mergeControlOr({false, true}), std::optional<bool>(true));
        QVERIFY(!mergeControlOr({std::nullopt, false}).has_value());
        QVERIFY(effectiveControlEnable({}));
        QVERIFY(effectiveControlEnable({std::nullopt, false}));
        QVERIFY(effectiveControlEnable({false, true}));
        QVERIFY(!effectiveControlEnable({false, false}));
        QVERIFY(statusOutput(graph.nodes[1]));
    }
    void gates() {
        const std::vector<std::string> expected = {"and", "or", "not", "nand", "nor", "xor", "xnor", "const1", "const0", "timeTrigger", "random", "filenameMatch", "extensionMatch"};
        const auto& descriptors = LogicGateEngine::descriptors();
        QCOMPARE(descriptors.size(), expected.size());
        for (std::size_t i = 0; i < expected.size(); ++i) {
            QCOMPARE(QString::fromStdString(descriptors[i].name), QString::fromStdString(expected[i]));
            QVERIFY(LogicGateEngine::descriptor(expected[i]) != nullptr);
            const auto constructed = LogicGateEngine::createNode("gate-" + expected[i], descriptors[i].type);
            QVERIFY(constructed.isGate());
            QCOMPARE(constructed.gateType.value(), expected[i]);
        }
        using GT = model::LogicGateType;
        QCOMPARE(LogicGateEngine::symbol(GT::xor_), std::string("=1"));
        QCOMPARE(LogicGateEngine::symbol(GT::xnor_), std::string("="));
        const std::vector<GT> binary = {GT::and_, GT::or_, GT::nand_, GT::nor_, GT::xor_, GT::xnor_};
        const std::vector<std::vector<bool>> truth = {{0,0,1,1,0,1},{0,1,1,0,1,0},{0,1,1,0,1,0},{1,1,0,0,0,1}};
        for (int row = 0; row < 4; ++row) for (std::size_t col = 0; col < binary.size(); ++col)
            QCOMPARE(LogicGateEngine::evaluateGate(binary[col], {row / 2 ? LogicValue::trueValue : LogicValue::falseValue, row % 2 ? LogicValue::trueValue : LogicValue::falseValue}), truth[row][col] ? LogicValue::trueValue : LogicValue::falseValue);
        QCOMPARE(LogicGateEngine::evaluateGate(GT::not_, {LogicValue::falseValue}), LogicValue::trueValue);
        for (const auto& descriptor : descriptors) {
            model::PipelineGraph ports;
            ports.nodes.push_back(LogicGateEngine::createNode("g", descriptor.type));
            QVERIFY(model::PipelineNode::fromJson(ports.nodes[0].toJson()).gateType == ports.nodes[0].gateType);
            for (int i = 0; i <= descriptor.inputCount; ++i) {
                const auto id = "s" + std::to_string(i);
                ports.nodes.push_back(makeNode(id, model::PipelineStepType::videoFilter));
                const auto p = ConnectionPolicy::propose(ports, {id, "g", "control"}, id);
                if (i < descriptor.inputCount) { QVERIFY(p.result); ports.connections.push_back(*p.connection); }
                else { QVERIFY(!p.result); QVERIFY(!p.connection); }
            }
            expectCode(ports, {"g", "s0", "data"}, ConnectionErrorCode::invalidDataPort);
        }
        QCOMPARE(descriptors[0].inputCount, 2); QCOMPARE(descriptors[2].inputCount, 1);
        for (std::size_t i = 7; i < expected.size(); ++i) QCOMPARE(descriptors[i].inputCount, 0);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::and_, {LogicValue::trueValue, LogicValue::trueValue}), LogicValue::trueValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::and_, {LogicValue::trueValue, LogicValue::unknown}), LogicValue::unknown);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::or_, {LogicValue::falseValue, LogicValue::trueValue}), LogicValue::trueValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::not_, {LogicValue::trueValue}), LogicValue::falseValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::nand_, {LogicValue::trueValue, LogicValue::trueValue}), LogicValue::falseValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::nor_, {LogicValue::falseValue, LogicValue::falseValue}), LogicValue::trueValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::xor_, {LogicValue::trueValue, LogicValue::falseValue}), LogicValue::trueValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::xnor_, {LogicValue::trueValue, LogicValue::falseValue}), LogicValue::falseValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::const1, {}), LogicValue::trueValue);
        QCOMPARE(LogicGateEngine::evaluateGate(model::LogicGateType::const0, {}), LogicValue::falseValue);
        auto graph = mediaGraph();
        graph.nodes.emplace_back(makeNode("c1", model::PipelineStepType::start, model::Json::object(), "const1"));
        graph.nodes.emplace_back(makeNode("gate", model::PipelineStepType::start, model::Json::object(), "and"));
        graph.connections.emplace_back("control", "c1", "gate", "control");
        QCOMPARE(LogicGateEngine::evaluate(graph, "c1"), LogicValue::trueValue);
        QCOMPARE(LogicGateEngine::evaluate(graph, "gate"), LogicValue::trueValue);
        auto text = makeNode("text", model::PipelineStepType::start, model::Json::object({{"text", "Lesson.MP4"}, {"pattern", "lesson"}}), "filenameMatch");
        auto ext = makeNode("ext", model::PipelineStepType::start, model::Json::object({{"text", "Lesson.MP4"}, {"pattern", ".mp4"}}), "extensionMatch");
        graph.nodes.push_back(text); graph.nodes.push_back(ext);
        QCOMPARE(LogicGateEngine::evaluate(graph, "text"), LogicValue::unknown);
        QCOMPARE(LogicGateEngine::evaluate(graph, "ext"), LogicValue::unknown);
        auto random = makeNode("random", model::PipelineStepType::start, model::Json::object({{"probability", 100}}), "random");
        graph.nodes.push_back(random); QCOMPARE(LogicGateEngine::evaluate(graph, "random"), LogicValue::unknown);
        graph.connections.emplace_back("dynamic", "random", "gate", "control");
        QCOMPARE(LogicGateEngine::evaluate(graph, "gate"), LogicValue::unknown);
        graph.connections.emplace_back("loop", "gate", "gate", "control");
        QCOMPARE(LogicGateEngine::evaluate(graph, "gate"), LogicValue::unknown);
        QCOMPARE(LogicGateEngine::evaluate(graph, "video"), LogicValue::trueValue);
        QCOMPARE(LogicGateEngine::evaluate(graph, "src"), LogicValue::unknown);

        // Each gate shares both preceding subgraphs. Expanding all paths takes Fibonacci time.
        model::PipelineGraph dag;
        dag.nodes.push_back(LogicGateEngine::createNode("0", GT::const1));
        dag.nodes.push_back(LogicGateEngine::createNode("1", GT::const1));
        for (int i = 2; i <= 36; ++i) {
            const auto id = std::to_string(i);
            dag.nodes.push_back(LogicGateEngine::createNode(id, GT::and_));
            dag.connections.emplace_back("a" + id, std::to_string(i - 1), id, "control");
            dag.connections.emplace_back("b" + id, std::to_string(i - 2), id, "control");
        }
        QCOMPARE(LogicGateEngine::evaluate(dag, dag.nodes.back()), LogicValue::trueValue);
        dag.nodes.front().gateType = "random";
        QCOMPARE(LogicGateEngine::evaluate(dag, "36"), LogicValue::unknown);
        dag.nodes.front().gateType = "const0";
        QCOMPARE(LogicGateEngine::evaluate(dag, "36"), LogicValue::falseValue);

        // With A forced high, B is unknown while A is active but false on the second XOR input.
        model::PipelineGraph cycle;
        cycle.nodes = {LogicGateEngine::createNode("one", GT::const1), LogicGateEngine::createNode("A", GT::or_),
                       LogicGateEngine::createNode("B", GT::not_), LogicGateEngine::createNode("out", GT::xor_)};
        cycle.connections = {{"ba", "B", "A", "control"}, {"ab", "A", "B", "control"},
                             {"ao", "A", "out", "control"}, {"bo", "B", "out", "control"}};
        QCOMPARE(LogicGateEngine::evaluate(cycle, "out"), LogicValue::unknown);
        cycle.connections.emplace_back("force", "one", "A", "control");
        QCOMPARE(LogicGateEngine::evaluate(cycle, "out"), LogicValue::trueValue);
    }
    void gatePortsAndPlugins() {
        auto graph = mediaGraph();
        graph.nodes.emplace_back(makeNode("gate", model::PipelineStepType::start, model::Json::object(), "not"));
        graph.nodes.emplace_back(makeNode("logic", model::PipelineStepType::videoFilter));
        graph.nodes.emplace_back(makeNode("logic2", model::PipelineStepType::videoFilter));
        graph.connections.emplace_back("c", "logic", "gate", "control");
        expectCode(graph, {"logic2", "gate", "control"}, ConnectionErrorCode::gateInputsFull);
        const auto pluginParams = model::Json::object({{"_plugin", model::Json::object({{"id", "plug"}, {"node", "n"}, {"version", "1.2.3"}, {"schema_version", 1}, {"snapshot", model::Json::object({{"version", "1.2.3"}, {"schema_version", 1}, {"input_types", model::Json::array({"video"})}, {"output_type", "video"}, {"IO", model::Json::object({{"inputs", 1}, {"outputs", 1}})}, {"connection_rules", model::Json::object({{"downstream", model::Json::object({{"deny", model::Json::array({model::Json::object({{"category", "output"}})})}})}})}})}})}});
        graph.nodes.emplace_back(makeNode("plugin", model::PipelineStepType::plugin, pluginParams));
        expectCode(graph, {"plugin", "out", "data"}, ConnectionErrorCode::pluginUnavailable);
        PluginCatalog catalog{{"plug", "n", pluginParams["_plugin"]["snapshot"]}};
        QCOMPARE(ConnectionPolicy::validate(graph, {"plugin", "out", "data"}, catalog).code, ConnectionErrorCode::pluginRestriction);
        graph.nodes.back().params["_plugin"]["snapshot"].erase("connection_rules");
        QCOMPARE(ConnectionPolicy::validate(graph, {"plugin", "out", "data"}, catalog).code, ConnectionErrorCode::pluginRestriction);
        catalog[0].definition.erase("connection_rules");
        QVERIFY(ConnectionPolicy::validate(graph, {"plugin", "out", "data"}, catalog));
        catalog[0].definition["output_type"] = "audio";
        QCOMPARE(ConnectionPolicy::validate(graph, {"plugin", "video", "data"}, catalog).code, ConnectionErrorCode::mediaMismatch);
        const auto upstreamParams = model::Json::object({{"_plugin", model::Json::object({{"id", "p2"}, {"node", "n2"}, {"version", "2.0.0"}, {"schema_version", 1}, {"snapshot", model::Json::object({{"version", "2.0.0"}, {"schema_version", 1}, {"input_types", model::Json::array({"video"})}, {"output_type", "video"}, {"IO", model::Json::object({{"inputs", 1}, {"outputs", 1}})}, {"connection_rules", model::Json::object({{"upstream", model::Json::object({{"deny", model::Json::array({model::Json::object({{"category", "transform"}})})}})}})}})}})}});
        graph.nodes.emplace_back(makeNode("plugin2", model::PipelineStepType::plugin, upstreamParams));
        catalog = {{"p2", "n2", upstreamParams["_plugin"]["snapshot"]}};
        QCOMPARE(ConnectionPolicy::validate(graph, {"video", "plugin2", "data"}, catalog).code, ConnectionErrorCode::pluginRestriction);
        auto time = mediaGraph(); time.nodes.emplace_back(makeNode("logic", model::PipelineStepType::videoFilter)); time.nodes.emplace_back(makeNode("time", model::PipelineStepType::start, model::Json::object(), "timeTrigger"));
        expectCode(time, {"logic", "time", "control"}, ConnectionErrorCode::invalidControlPort);
    }
    void pluginCompatibility_data() {
        QTest::addColumn<QString>("paramsJson");
        QTest::addColumn<QString>("definitionJson");
        QTest::addColumn<bool>("enabled");
        QTest::addColumn<bool>("pluginSource");
        QTest::addColumn<QString>("kind");
        QTest::addColumn<bool>("accepted");
        const auto params = pluginNode().params;
        const auto definition = pluginDefinition();
        const auto add = [&](const std::string& name, const model::Json& p, const model::Json& d, bool accepted = false, bool enabled = true) {
            for (const bool source : {true, false}) for (const auto* kind : {"data", "control"}) {
                const auto row = name + (source ? "-source-" : "-target-") + kind;
                QTest::newRow(row.c_str()) << QString::fromStdString(p.dump()) << QString::fromStdString(d.dump())
                    << enabled << source << QString::fromLatin1(kind) << accepted;
            }
        };
        add("exact-match", params, definition, true);
        add("disabled", params, definition, false, false);
        add("invalid-definition", params, model::Json::array());
        for (const auto* field : {"version", "schema_version"}) {
            auto saved = params;
            saved["_plugin"][field] = std::string(field) == "version" ? model::Json("1.2.4") : model::Json(2);
            add(std::string("different-") + field, saved, definition);
            // Even a snapshot forged to match the envelope cannot authorize a different current catalog.
            saved["_plugin"]["snapshot"][field] = saved["_plugin"][field];
            add(std::string("forged-snapshot-") + field, saved, definition);
            for (const bool inCatalog : {false, true}) {
                auto p = params;
                auto d = definition;
                auto& metadata = inCatalog ? d : p["_plugin"];
                const auto prefix = std::string(inCatalog ? "catalog-" : "envelope-") + field;
                metadata.erase(field);
                add(prefix + "-missing", p, d);
                const std::vector<model::Json> invalid = std::string(field) == "version"
                    ? std::vector<model::Json>{nullptr, false, 123, 1.2, "", "garbage", "01.2.3", "1.2.3-01", "1.2.3\n", std::string(257, 'a'), model::Json::array(), model::Json::object()}
                    : std::vector<model::Json>{nullptr, true, 0, -1, 1.0, "1", model::Json::array(), model::Json::object()};
                for (std::size_t i = 0; i < invalid.size(); ++i) {
                    metadata[field] = invalid[i];
                    add(prefix + "-invalid-" + std::to_string(i), p, d);
                    // Invalid values do not become valid by being equal on both sides.
                    auto equalSaved = p;
                    auto equalDefinition = d;
                    equalSaved["_plugin"][field] = invalid[i];
                    equalDefinition[field] = invalid[i];
                    add(prefix + "-invalid-equal-" + std::to_string(i), equalSaved, equalDefinition);
                }
            }
        }
        for (const auto* field : {"id", "node"}) {
            for (const model::Json& value : std::vector<model::Json>{nullptr, 1, "", "other"}) {
                auto p = params; p["_plugin"][field] = value;
                add(std::string("identity-") + field + "-" + value.dump(), p, definition);
            }
            auto p = params; p["_plugin"].erase(field);
            add(std::string("identity-missing-") + field, p, definition);
        }
        add("envelope-null", {{"_plugin", nullptr}}, definition);
        add("envelope-scalar", {{"_plugin", "invalid"}}, definition);
        add("envelope-missing", model::Json::object(), definition);
        add("envelope-array", {{"_plugin", model::Json::array()}}, definition);
        auto noSnapshot = params; noSnapshot["_plugin"].erase("snapshot");
        add("snapshot-not-required", noSnapshot, definition, true);
        for (const auto* version : {"0.0.0", "1.2.3-beta.1+build.04", "1.2.3-0", "1.2.3-01x"}) {
            auto p = params; auto d = definition;
            p["_plugin"]["version"] = version; d["version"] = version;
            add(std::string("valid-semver-") + version, p, d, true);
        }
        auto unsignedSaved = params; auto unsignedDefinition = definition;
        unsignedSaved["_plugin"]["schema_version"] = std::uint64_t{1};
        unsignedDefinition["schema_version"] = std::uint64_t{1};
        add("unsigned-schema", unsignedSaved, unsignedDefinition, true);
    }
    void pluginCompatibility() {
        QFETCH(QString, paramsJson);
        QFETCH(QString, definitionJson);
        QFETCH(bool, enabled);
        QFETCH(bool, pluginSource);
        QFETCH(QString, kind);
        QFETCH(bool, accepted);
        auto graph = mediaGraph();
        auto plugin = pluginNode();
        plugin.params = model::Json::parse(paramsJson.toStdString());
        graph.nodes.push_back(std::move(plugin));
        const PluginCatalog catalog = enabled
            ? PluginCatalog{{"plug", "n", model::Json::parse(definitionJson.toStdString())}} : PluginCatalog{};
        const ConnectionRequest request{pluginSource ? "plugin" : "video", pluginSource ? "video" : "plugin", kind.toStdString()};
        const auto before = graph.toJson();
        const auto proposed = ConnectionPolicy::propose(graph, request, "new", catalog);
        QVERIFY(graph.toJson() == before);
        QCOMPARE(proposed.result.accepted(), accepted);
        QCOMPARE(proposed.connection.has_value(), accepted);
        if (!accepted) {
            QCOMPARE(proposed.result.code, ConnectionErrorCode::pluginUnavailable);
            QVERIFY(QString::fromStdString(proposed.result.reason).contains(QRegularExpression("[\u4e00-\u9fff]")));
        }
        // An unrelated unavailable plugin is not a whole-graph veto.
        QVERIFY(ConnectionPolicy::validate(graph, {"src", "video", "data"}, catalog));
        QVERIFY(graph.toJson() == before);
    }
    void blocks() {
        auto graphLevel = mediaGraph();
        graphLevel.nodes.push_back(makeNode("v2", model::PipelineStepType::videoFilter));
        graphLevel.connections.emplace_back("edge", "video", "v2");
        for (const auto& children : std::vector<std::vector<std::string>>{{}, {"src"}, {"out"}, {"missing"}}) {
            const auto before = graphLevel.toJson();
            const auto denied = LogicBlockController::createInGraph(graphLevel, LogicBlockController::create(model::LogicBlockType::loop, "bad", children));
            QVERIFY(!denied); QVERIFY(!denied.reason.empty()); QVERIFY(graphLevel.toJson() == before);
        }
        auto whole = LogicBlockController::create(model::LogicBlockType::selectiveLoop, "whole", {"video", "v2"});
        QCOMPARE(whole.params.value("countMode", std::string{}), "count");
        QVERIFY(LogicBlockController::editParameter(whole, "mode", "manual"));
        QVERIFY(LogicBlockController::editParameter(whole, "selections", model::Json::array({{{"nodeId", "v2"}}})));
        QVERIFY(LogicBlockController::selectedNodeIds(whole) == std::vector<std::string>{"v2"});
        QVERIFY(!LogicBlockController::editParameter(whole, "selections", model::Json::array({{{"nodeId", "out"}}})));
        QVERIFY(LogicBlockController::createInGraph(graphLevel, whole));
        const auto original = graphLevel.toJson();
        QVERIFY(!LogicBlockController::createInGraph(graphLevel, LogicBlockController::create(model::LogicBlockType::group, "overlap", {"video"})));
        QVERIFY(graphLevel.toJson() == original);
        QVERIFY(LogicBlockController::moveInGraph(graphLevel, "whole", 40, -20));
        QCOMPARE(graphLevel.nodes[1].x, 40.0); QCOMPARE(graphLevel.nodes.back().y, -20.0); QCOMPARE(graphLevel.logicBlocks[0].x, 40.0);
        QVERIFY(graphLevel.connections[0].toJson() == model::Connection::fromJson(original["connections"][0]).toJson());
        QVERIFY(LogicBlockController::removeFromGraph(graphLevel, "whole"));
        QCOMPARE(graphLevel.nodes.size(), 5u); QCOMPARE(graphLevel.connections.size(), 1u);
        auto range = LogicBlockController::create(model::LogicBlockType::loop, "range");
        for (const auto count : {1, 10000}) { QVERIFY(LogicBlockController::editParameter(range, "count", count)); QCOMPARE(LogicBlockController::effectiveCount(range), count); }
        for (const auto count : {0, 10001}) QVERIFY(!LogicBlockController::editParameter(range, "count", count));
        QVERIFY(!LogicBlockController::editParameter(range, "count", std::numeric_limits<std::uint64_t>::max()));
        QVERIFY(LogicBlockController::editParameter(range, "countMode", "fixed"));
        QVERIFY(LogicBlockController::editParameter(range, "countMode", "range"));
        QVERIFY(LogicBlockController::editParameter(range, "from", 3)); QVERIFY(LogicBlockController::editParameter(range, "to", 10)); QVERIFY(LogicBlockController::editParameter(range, "step", 2));
        QCOMPARE(LogicBlockController::effectiveCount(range), 4); QCOMPARE(LogicBlockController::iterationNumber(range, 3), 9);
        auto cond = LogicBlockController::create(model::LogicBlockType::condition, "cond");
        QCOMPARE(LogicBlockController::evaluateCondition(cond, {"/source/Lesson.MP4", 100}).matches, std::optional<bool>(true));
        QCOMPARE(LogicBlockController::evaluateCondition(cond, {"/source/Lesson.mkv", 100}).matches, std::optional<bool>(false));
        QVERIFY(LogicBlockController::editParameter(cond, "condField", "fileSize")); QVERIFY(LogicBlockController::editParameter(cond, "condOp", "ge")); QVERIFY(LogicBlockController::editParameter(cond, "condValue", " 100 "));
        QCOMPARE(LogicBlockController::evaluateCondition(cond, {"/source/Lesson.MP4", 100}).matches, std::optional<bool>(true));
        cond.params["condField"] = "upstreamFrame";
        QVERIFY(!LogicBlockController::evaluateCondition(cond, {"/source/Lesson.MP4", 100}).matches);

        for (const auto type : {model::LogicBlockType::loop, model::LogicBlockType::selectiveLoop, model::LogicBlockType::group, model::LogicBlockType::condition}) {
            auto block = LogicBlockController::create(type, "b", {"n1", "n1", ""});
            QVERIFY(LogicBlockController::validate(block)); QVERIFY(LogicBlockController::contains(block, "n1"));
            model::PipelineGraph one; one.nodes.push_back(makeNode("n1", model::PipelineStepType::videoFilter));
            QVERIFY(LogicBlockController::createInGraph(one, block)); QVERIFY(model::PipelineGraph::fromJson(one.toJson()).toJson() == one.toJson());
            QCOMPARE(LogicBlockController::effectiveCount(block), type == model::LogicBlockType::loop || type == model::LogicBlockType::selectiveLoop ? 10 : 1);
            if (type == model::LogicBlockType::loop || type == model::LogicBlockType::selectiveLoop) QCOMPARE(block.params.value("countMode", std::string{}), "count");
            QVERIFY(LogicBlockController::setCollapsed(block, true)); QVERIFY(LogicBlockController::isCollapsed(block));
            QVERIFY(!LogicBlockController::addChild(block, "n1")); QVERIFY(LogicBlockController::addChild(block, "n2")); QVERIFY(LogicBlockController::removeChild(block, "n1"));
        }
        auto loop = LogicBlockController::create(model::LogicBlockType::loop, "loop");
        QCOMPARE(loop.params.value("countMode", std::string{}), "count");
        QVERIFY(model::LogicBlock::fromJson(loop.toJson()).params == loop.params);
        QCOMPARE(loop.params.value("count", 0), 10); QVERIFY(LogicBlockController::editParameter(loop, "count", 100)); QVERIFY(!LogicBlockController::editParameter(loop, "count", 0));
        auto selective = LogicBlockController::create(model::LogicBlockType::selectiveLoop, "selective"); QCOMPARE(selective.params.value("mode", std::string{}), "all");
        auto condition = LogicBlockController::create(model::LogicBlockType::condition, "condition"); QCOMPARE(condition.params.value("condValue", std::string{}), "mp4");
        auto group = LogicBlockController::create(model::LogicBlockType::group, "group", {"n1", "n2"});
        model::PipelineGraph graph; graph.logicBlocks = {loop, group}; QCOMPARE(LogicBlockController::hiddenNodeIds(graph).size(), 0u); QVERIFY(LogicBlockController::setCollapsed(graph.logicBlocks[1], true)); QCOMPARE(LogicBlockController::hiddenNodeIds(graph).size(), 2u);
        QCOMPARE(QString::fromStdString(LogicBlockController::chineseName(model::LogicBlockType::condition)), QStringLiteral("条件"));
        LogicBlockEditorDialog dialog(condition); QCOMPARE(dialog.draft().params.value("condValue", std::string{}), "mp4");
        auto editSource = LogicBlockController::create(model::LogicBlockType::selectiveLoop, "edited", {"n1", "n2"});
        const auto editBefore = editSource.toJson();
        LogicBlockEditorDialog editor(editSource);
        editor.findChild<QComboBox*>("countMode")->setCurrentIndex(1);
        editor.findChild<QSpinBox*>("from")->setValue(3); editor.findChild<QSpinBox*>("to")->setValue(10); editor.findChild<QSpinBox*>("step")->setValue(2);
        editor.findChild<QSpinBox*>("retries")->setValue(10); editor.findChild<QCheckBox*>("accumulate")->setChecked(true);
        editor.findChild<QComboBox*>("onError")->setCurrentIndex(1);
        editor.findChild<QComboBox*>("mode")->setCurrentIndex(1); editor.findChild<QCheckBox*>("member:n2")->setChecked(true);
        editor.findChild<QCheckBox*>("collapsed")->setChecked(true); editor.findChild<QLineEdit*>("blockName")->setText(QStringLiteral("选择测试"));
        editor.findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Ok)->click();
        QCOMPARE(editor.result(), static_cast<int>(QDialog::Accepted));
        QCOMPARE(editor.draft().params.value("countMode", std::string{}), "range");
        QCOMPARE(LogicBlockController::effectiveCount(editor.draft()), 4);
        QVERIFY(editor.draft().params.value("accumulate", false)); QCOMPARE(editor.draft().params.value("onError", std::string{}), "continue"); QCOMPARE(editor.draft().params.value("retries", 0), 10);
        QVERIFY(LogicBlockController::selectedNodeIds(editor.draft()) == std::vector<std::string>{"n2"});
        QVERIFY(LogicBlockController::isCollapsed(editor.draft())); QCOMPARE(editor.draft().name, std::string("选择测试"));
        QVERIFY(editSource.toJson() == editBefore);
        const auto restored = model::LogicBlock::fromJson(editor.draft().toJson()); QVERIFY(restored.toJson() == editor.draft().toJson());
        LogicBlockEditorDialog cancel(editSource); cancel.findChild<QSpinBox*>("count")->setValue(123);
        cancel.findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Cancel)->click(); QVERIFY(editSource.toJson() == editBefore);
        LogicBlockEditorDialog fixed(editSource); QCOMPARE(fixed.findChild<QComboBox*>("countMode")->currentData().toString(), QStringLiteral("count"));
        fixed.findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Ok)->click(); QCOMPARE(fixed.draft().params.value("countMode", std::string{}), "count");
        auto invalid = condition.deepCopy(); invalid.params["condField"] = "futureField";
        LogicBlockEditorDialog unknown(invalid); QCOMPARE(unknown.findChild<QComboBox*>("condField")->currentData().toString(), QStringLiteral("futureField"));
        unknown.findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Ok)->click(); QVERIFY(unknown.result() != QDialog::Accepted); QVERIFY(!unknown.findChild<QLabel*>("validationError")->text().isEmpty());
        LogicBlockEditorDialog conditionEdit(condition); conditionEdit.findChild<QComboBox*>("condField")->setCurrentIndex(1); conditionEdit.findChild<QComboBox*>("condOp")->setCurrentIndex(2);
        conditionEdit.findChild<QLineEdit*>("condValue")->setText("lesson"); conditionEdit.findChild<QComboBox*>("condElse")->setCurrentIndex(1);
        conditionEdit.findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Ok)->click();
        QCOMPARE(conditionEdit.draft().params.value("condField", std::string{}), "filename"); QCOMPARE(conditionEdit.draft().params.value("condElse", std::string{}), "stop");
        QCOMPARE(LogicBlockController::evaluateCondition(conditionEdit.draft(), {"C:\\source\\Lesson.MP4", 0}).matches, std::optional<bool>(true));
    }
    void blockSelectorRows() {
        theme::applyDark(*qApp);
        for (const auto type : {model::LogicBlockType::condition, model::LogicBlockType::selectiveLoop}) {
            LogicBlockEditorDialog dialog(LogicBlockController::create(type, "editor"));
            dialog.show();
            QVERIFY(QTest::qWaitForWindowExposed(&dialog));
            auto* name = dialog.findChild<QLineEdit*>("blockName");
            QVERIFY(name);
            const auto combos = dialog.findChildren<QComboBox*>();
            QCOMPARE(combos.size(), 3);
            for (int width : {720, 320}) {
                dialog.resize(width, 560);
                QCoreApplication::processEvents();
                for (auto* box : combos) {
                    QLabel* label = nullptr;
                    for (auto* candidate : dialog.findChildren<QLabel*>())
                        if (candidate->buddy() == box) label = candidate;
                    QVERIFY(label && !label->text().isEmpty());
                    QTRY_COMPARE(box->geometry().right(), name->geometry().right());
                    QVERIFY(label->geometry().right() < box->x());
                    QVERIFY(label->geometry().contains(label->x(), box->geometry().center().y()));
                    QVERIFY(box->width() >= 80 && box->width() <= 264);
                }
            }
        }
    }
};
QTEST_MAIN(LogicTests)
#include "logic_tests.moc"
