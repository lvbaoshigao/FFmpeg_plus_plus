#include "commands.hpp"

#include <QApplication>
#include <QClipboard>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QSpinBox>
#include <QTest>
#include <QVBoxLayout>

#ifdef NDEBUG
#undef NDEBUG // These tests exercise commands inside assertions, including Release builds.
#endif
#include <cassert>
#include <iostream>
#include <limits>
#include <set>

using namespace ffmpegpp::commands;
using namespace ffmpegpp::model;

namespace {
PipelineGraph graphWithNodes(int count) {
    std::vector<PipelineNode> nodes;
    nodes.reserve(static_cast<std::size_t>(count));
    for (int i = 0; i < count; ++i) {
        nodes.emplace_back("node-" + std::to_string(i), PipelineStepType::clip,
                           Json::object(), static_cast<double>(i * 10), static_cast<double>(i * 5));
    }
    return PipelineGraph(std::move(nodes));
}

bool hasShortcut(const QAction* action, const QKeySequence& key) {
    return action && action->shortcuts().contains(key);
}

void testHistoryThresholds() {
    assert(GraphCommandStack::historyLimitForItemCount(40) == 50);
    assert(GraphCommandStack::historyLimitForItemCount(41) == 24);
    assert(GraphCommandStack::historyLimitForItemCount(120) == 24);
    assert(GraphCommandStack::historyLimitForItemCount(121) == 12);
    assert(GraphCommandStack::historyLimitForItemCount(300) == 12);
    assert(GraphCommandStack::historyLimitForItemCount(301) == 6);

    for (const auto [itemCount, limit] : {std::pair{40,50}, {41,24}, {120,24},
                                         {121,12}, {300,12}, {301,6}}) {
        GraphCommandStack stack(graphWithNodes(itemCount));
        assert(stack.undoDepthLimit() == limit);
        for (int i = 0; i < limit + 3; ++i) {
            const bool changed = stack.edit([i](PipelineGraph& graph) {
                graph.extraFields["revision"] = i;
            });
            assert(changed);
            assert(stack.undoCount() <= limit);
        }
        assert(stack.undoCount() == limit);
    }

    GraphCommandStack stack(graphWithNodes(1));
    assert(stack.edit([](PipelineGraph& graph) { graph.nodes[0].x = 20; }));
    assert(stack.undo());
    assert(stack.canRedo());
    assert(stack.edit([](PipelineGraph& graph) { graph.nodes[0].x = 45; }));
    assert(!stack.canRedo());
    assert(stack.graph().nodes[0].x == 45);
    assert(stack.undo());
    assert(stack.graph().nodes[0].x == 0);
    assert(stack.redo());
    assert(stack.graph().nodes[0].x == 45);
}

void testClipboardAndDelete() {
    std::vector<PipelineNode> nodes;
    nodes.emplace_back("a", PipelineStepType::clip, Json{{"nested",{{"value",1}}}}, 100, 200);
    nodes.emplace_back("b", PipelineStepType::clip, Json::object(), 220, 200);
    nodes.emplace_back("c", PipelineStepType::clip, Json::object(), 400, 200);
    std::vector<Connection> edges;
    edges.emplace_back("ab", "a", "b");
    edges.emplace_back("bc", "b", "c");
    std::vector<LogicBlock> blocks;
    blocks.emplace_back("block", LogicBlockType::group, "group", std::vector<std::string>{"a","b"});
    PipelineGraph graph(std::move(nodes), std::move(edges), std::move(blocks));
    graph.extraFields["configuration"] = Json{{"kept",true}};
    GraphCommandStack stack(std::move(graph));
    stack.setSelection({"a","b"});
    assert(stack.copySelection());
    stack.setSelection({});
    assert(!stack.copySelection()); // empty copy must preserve the earlier graph clipboard
    assert(stack.action("paste")->isEnabled());
    assert(stack.edit([](PipelineGraph& current) { current.nodes[0].x = 900; }));
    assert(stack.pasteSelection());
    assert(stack.graph().nodes.size() == 5);
    assert(stack.graph().connections.size() == 3);
    assert(stack.graph().extraFields.at("configuration").at("kept") == true);

    const auto pastedA = stack.graph().nodes[3];
    const auto pastedB = stack.graph().nodes[4];
    assert(pastedA.id != "a" && pastedA.id != "b" && pastedA.id != "c");
    assert(pastedB.id != "a" && pastedB.id != "b" && pastedB.id != "c" && pastedB.id != pastedA.id);
    assert(pastedA.x == 140 && pastedA.y == 240); // one 40-unit grid step from clipboard snapshot
    assert(pastedB.x == 260 && pastedB.y == 240);
    assert(stack.graph().connections[2].fromNodeId == pastedA.id);
    assert(stack.graph().connections[2].toNodeId == pastedB.id);
    assert(stack.selection() == QSet<QString>({QString::fromStdString(pastedA.id),QString::fromStdString(pastedB.id)}));

    stack.setSelection({QString::fromStdString(pastedA.id)});
    assert(stack.deleteSelection());
    assert(stack.graph().nodes.size() == 4);
    assert(stack.graph().connections.size() == 2);
    assert(stack.graph().logicBlocks.size() == 1);
    const std::vector<std::string> expectedChildren{"a","b"};
    assert(stack.graph().logicBlocks[0].childNodeIds == expectedChildren);
    assert(stack.selection().isEmpty());
    assert(stack.undo());
    assert(stack.graph().nodes.size() == 5);
    assert(stack.graph().logicBlocks[0].childNodeIds.size() == 2);
}

void testWholeGraphSnapshots() {
    auto graph = graphWithNodes(2);
    graph.connections.emplace_back("edge", "node-0", "node-1");
    graph.logicBlocks.emplace_back("block", LogicBlockType::loop, "循环",
                                  std::vector<std::string>{"node-0", "node-1"},
                                  Json{{"count", 10}, {"unknown", {{"keep", true}}}});
    graph.nodes[0].params = Json{{"nested", {{"value", 1}}}};
    graph.extraFields["extension"] = Json{{"kept", true}};
    GraphCommandStack stack(graph);
    std::vector<Json> snapshots{stack.graph().toJson()};
    for (const auto& operation : std::vector<std::function<void(PipelineGraph&)>>{
             [](auto& g) { g.nodes.emplace_back("added", PipelineStepType::audioVolume); },
             [](auto& g) { g.connections.emplace_back("new-edge", "node-1", "added"); },
             [](auto& g) { g.nodes[0].params["nested"]["value"] = 7; },
             [](auto& g) { g.nodes[0].x = 400; g.nodes[1].y = 800; },
             [](auto& g) { g.logicBlocks[0].params["count"] = 20; g.logicBlocks[0].childNodeIds.push_back("added"); }}) {
        assert(stack.edit(operation));
        snapshots.push_back(stack.graph().toJson());
    }
    for (std::size_t i = snapshots.size() - 1; i > 0; --i) {
        assert(stack.undo());
        assert(stack.graph().toJson() == snapshots[i - 1]);
    }
    for (std::size_t i = 1; i < snapshots.size(); ++i) {
        assert(stack.redo());
        assert(stack.graph().toJson() == snapshots[i]);
    }
    assert(stack.undo());
    assert(stack.edit([](auto& g) { g.logicBlocks[0].name = "新编辑"; }));
    assert(!stack.canRedo());
}

void testRepeatedPasteAndDeleteReferences() {
    auto graph = graphWithNodes(3);
    graph.nodes[0].params = Json{{"nested", {{"value", 1}}}};
    graph.connections.emplace_back("internal", "node-0", "node-1");
    graph.connections.emplace_back("external", "node-1", "node-2");
    graph.connections[0].extraFields["portMetadata"] = "preserved";
    graph.logicBlocks.emplace_back("block", LogicBlockType::group, "分组",
                                  std::vector<std::string>{"node-0", "node-1"});
    GraphCommandStack stack(graph);
    stack.setSelection({"node-0", "node-1"});
    assert(stack.copySelection());
    assert(stack.edit([](auto& g) { g.nodes[0].params["nested"]["value"] = 9; }));
    assert(stack.pasteSelection());
    const auto firstId = stack.graph().nodes[3].id;
    assert(stack.graph().nodes[3].x == 40 && stack.graph().nodes[3].y == 40);
    stack.setSelection({});
    assert(!stack.copySelection());
    assert(stack.pasteSelection());
    assert(stack.graph().nodes[5].x == 80 && stack.graph().nodes[5].y == 80);
    assert(stack.graph().nodes[5].id != firstId);
    assert(stack.graph().nodes[5].params["nested"]["value"] == 1);
    assert(stack.pasteSelection(QPointF(-400, 700)));
    assert(stack.graph().nodes[7].x == -400 && stack.graph().nodes[7].y == 700);
    assert(stack.graph().nodes[8].x == -390 && stack.graph().nodes[8].y == 705);
    assert(stack.pasteSelection()); // positioned paste does not consume a grid step
    assert(stack.graph().nodes[9].x == 120 && stack.graph().nodes[9].y == 120);
    std::set<std::string> ids;
    for (const auto& node : stack.graph().nodes) assert(ids.insert(node.id).second);
    ids.clear();
    for (const auto& edge : stack.graph().connections) assert(ids.insert(edge.id).second);
    assert(stack.graph().connections.size() == 6); // each paste adds just the internal edge
    for (std::size_t i = 2; i < stack.graph().connections.size(); ++i) {
        const auto& edge = stack.graph().connections[i];
        assert(edge.extraFields["portMetadata"] == "preserved");
        assert(edge.fromNodeId != "node-0" && edge.toNodeId != "node-1" && edge.toNodeId != "node-2");
    }
    const auto beforeDelete = stack.graph().toJson();
    stack.setSelection({"node-0"});
    assert(stack.deleteSelection());
    assert(stack.graph().logicBlocks[0].childNodeIds == std::vector<std::string>{"node-1"});
    assert(stack.graph().connections.size() == 5);
    const auto& remainingBlock = stack.graph().logicBlocks[0];
    assert(remainingBlock.x == -10 && remainingBlock.y == -35);
    assert(remainingBlock.width == 276 && remainingBlock.height == 128);
    stack.setSelection({"node-1"});
    assert(stack.deleteSelection());
    assert(stack.graph().logicBlocks.empty());
    assert(stack.graph().connections.size() == 4);
    assert(stack.undo());
    assert(stack.undo());
    assert(stack.graph().toJson() == beforeDelete);
}

void testDuplicateDoesNotReplaceClipboard() {
    auto graph = graphWithNodes(3);
    graph.connections.emplace_back("inner", "node-0", "node-1");
    graph.connections.emplace_back("outer", "node-1", "node-2");
    graph.nodes[2].params["source"] = "clipboard";
    GraphCommandStack stack(std::move(graph));
    stack.setSelection({"node-2"});
    assert(stack.copySelection());
    assert(stack.pasteSelection());
    stack.setSelection({"node-0", "node-1"});
    const auto before = stack.graph().toJson();
    stack.action("duplicate")->trigger();
    const auto& current = stack.graph();
    assert(current.nodes.size() == 6 && current.connections.size() == 3);
    assert(current.nodes[4].x == 40 && current.nodes[4].y == 40);
    assert(current.nodes[5].x == 50 && current.nodes[5].y == 45);
    assert(current.connections.back().fromNodeId == current.nodes[4].id);
    assert(current.connections.back().toNodeId == current.nodes[5].id);
    assert(stack.selection() == QSet<QString>({QString::fromStdString(current.nodes[4].id),
                                               QString::fromStdString(current.nodes[5].id)}));
    assert(stack.undo() && stack.graph().toJson() == before);
    assert(stack.redo());
    assert(stack.pasteSelection());
    assert(current.nodes.size() == 7 && current.nodes.back().params.at("source") == "clipboard");
    assert(current.nodes.back().x == 100 && current.nodes.back().y == 90);
    stack.setReadOnly(true);
    assert(!stack.duplicateSelection() && !stack.action("duplicate")->isEnabled());
    assert(stack.action("deselect")->isEnabled());
    stack.action("deselect")->trigger();
    assert(stack.selection().isEmpty());
}

void testCollapsedSelection() {
    auto graph = graphWithNodes(3);
    graph.logicBlocks.emplace_back("block", LogicBlockType::group, "折叠分组",
                                  std::vector<std::string>{"node-0", "node-1"}, Json{{"collapsed", true}});
    GraphCommandStack stack(graph);
    stack.selectAll();
    assert(stack.selection() == QSet<QString>{"node-2"});
    assert(stack.deleteSelection());
    assert(stack.graph().nodes.size() == 2); // hidden members survive select-all/delete
    assert(stack.undo());
    stack.setSelection({"node-0"});
    assert(stack.selection().isEmpty());
    assert(stack.edit([](auto& g) { g.logicBlocks[0].params["collapsed"] = false; }));
    stack.selectAll();
    assert(stack.selection().size() == 3);
    assert(stack.edit([](auto& g) { g.logicBlocks[0].params["collapsed"] = true; }));
    assert(stack.selection() == QSet<QString>{"node-2"});
}

void testAlignmentAndDistribution() {
    std::vector<PipelineNode> nodes;
    nodes.emplace_back("a", PipelineStepType::clip, Json::object(), 30, 50);
    nodes.emplace_back("b", PipelineStepType::clip, Json::object(), 130, 100);
    nodes.emplace_back("c", PipelineStepType::clip, Json::object(), 260, 180);
    GraphCommandStack stack(PipelineGraph(std::move(nodes)));
    const QMap<QString,QSizeF> sizes{{"a",{10,10}},{"b",{20,20}},{"c",{30,30}}};
    stack.setSelection({"a","b"});
    assert(stack.alignSelection(GraphCommandStack::Alignment::left,sizes));
    assert(stack.graph().nodes[0].x==30 && stack.graph().nodes[1].x==30);
    assert(!stack.distributeSelection(GraphCommandStack::Distribution::horizontal,sizes));
    assert(stack.undo());

    stack.setSelection({"a","b","c"});
    assert(stack.alignSelection(GraphCommandStack::Alignment::right,sizes));
    assert(stack.graph().nodes[0].x==280);
    assert(stack.graph().nodes[1].x==270);
    assert(stack.graph().nodes[2].x==260);
    assert(stack.alignSelection(GraphCommandStack::Alignment::horizontalCenter,sizes));
    assert(stack.graph().nodes[0].x==270);
    assert(stack.graph().nodes[1].x==265);
    assert(stack.graph().nodes[2].x==260);
    assert(stack.alignSelection(GraphCommandStack::Alignment::top,sizes));
    assert(stack.graph().nodes[0].y==50 && stack.graph().nodes[1].y==50 && stack.graph().nodes[2].y==50);
    assert(stack.alignSelection(GraphCommandStack::Alignment::bottom,sizes));
    assert(stack.graph().nodes[0].y==70);
    assert(stack.graph().nodes[1].y==60);
    assert(stack.graph().nodes[2].y==50);
    assert(stack.alignSelection(GraphCommandStack::Alignment::verticalCenter,sizes));
    assert(stack.graph().nodes[0].y==60);
    assert(stack.graph().nodes[1].y==55);
    assert(stack.graph().nodes[2].y==50);

    std::vector<PipelineNode> distributeNodes;
    distributeNodes.emplace_back("a",PipelineStepType::clip,Json::object(),0,0);
    distributeNodes.emplace_back("b",PipelineStepType::clip,Json::object(),100,100);
    distributeNodes.emplace_back("c",PipelineStepType::clip,Json::object(),300,300);
    GraphCommandStack dist(PipelineGraph(std::move(distributeNodes)));
    dist.setSelection({"a","b","c"});
    const QMap<QString,QSizeF> distSizes{{"a",{20,10}},{"b",{40,20}},{"c",{60,30}}};
    assert(dist.distributeSelection(GraphCommandStack::Distribution::horizontal,distSizes));
    assert(dist.graph().nodes[0].x==0);
    assert(dist.graph().nodes[1].x==140);
    assert(dist.graph().nodes[2].x==300);
    assert(dist.distributeSelection(GraphCommandStack::Distribution::vertical,distSizes));
    assert(dist.graph().nodes[0].y==0);
    assert(dist.graph().nodes[1].y==145);
    assert(dist.graph().nodes[2].y==300);
}

void testMoveAndLayoutUpdateAffectedFrames() {
    auto graph = graphWithNodes(4);
    graph.nodes[2].x = 300;
    graph.logicBlocks.emplace_back("first", LogicBlockType::loop, "Loop",
        std::vector<std::string>{"node-0", "node-1"}, Json{{"count", 4}}, -20, -40, 286, 133);
    graph.logicBlocks.emplace_back("second", LogicBlockType::group, "Other",
        std::vector<std::string>{"node-3"}, Json{{"collapsed", true}}, 0, -40, 300, 200);
    GraphCommandStack stack(graph);
    const auto changedFrame = [&] { return stack.graph().logicBlocks.front(); };
    const auto original = graph.toJson();
    const auto untouched = graph.logicBlocks.back().toJson();
    assert(!stack.moveNodes({{"node-0", {0, 0}}}));
    assert(!stack.moveNodes({{"node-0", {75, 50}}, {"node-1", {std::numeric_limits<double>::infinity(), 0}}}));
    assert(stack.graph().toJson() == original && !stack.canUndo());
    assert(stack.moveNodes({{"node-0", {-100, 80}}}));
    assert(changedFrame().x == -120 && changedFrame().width == 386);
    assert(changedFrame().y == -35 && changedFrame().height == 203);
    assert(stack.graph().logicBlocks.back().toJson() == untouched);
    assert(stack.undo() && stack.graph().toJson() == original);

    stack.selectAll();
    stack.action("align_right")->trigger();
    assert(changedFrame().x == 280 && changedFrame().width == 276);
    assert(stack.graph().logicBlocks.back().toJson() == untouched);
    assert(stack.undo() && stack.graph().toJson() == original);
    stack.action("distribute_h")->trigger();
    assert(stack.graph().nodes[1].x == 150);
    assert(changedFrame().x == -20 && changedFrame().width == 426);
    assert(stack.undo() && stack.graph().toJson() == original);

    int fits = 0;
    QObject::connect(&stack, &GraphCommandStack::fitRequested, &stack, [&] { ++fits; });
    stack.action("auto_layout")->trigger();
    assert(fits == 1 && stack.undoCount() == 1);
    assert(changedFrame().x == stack.graph().nodes[0].x - 20);
    assert(changedFrame().y == stack.graph().nodes[0].y - 40);
    assert(changedFrame().params.at("count") == 4);
    const auto& folded = stack.graph().logicBlocks.back();
    assert(folded.x == stack.graph().nodes[3].x - 20 && folded.params.at("collapsed") == true);
    assert(stack.undo() && stack.graph().toJson() == original);
    stack.setReadOnly(true);
    assert(!stack.moveNodes({{"node-0", {90, 90}}}));
    stack.autoLayout();
    assert(fits == 1 && stack.graph().toJson() == original);
}

void testDefaultCanvasSizes() {
    std::vector<PipelineNode> nodes;
    nodes.emplace_back("start", PipelineStepType::start, Json::object(), 0, 0);
    nodes.emplace_back("process", PipelineStepType::clip, Json::object(), 300, 0);
    nodes.emplace_back("output", PipelineStepType::output, Json::object(), 600, 0);
    nodes.emplace_back("gate", PipelineStepType::clip, Json::object(), 900, 0);
    nodes.back().gateType = "and";
    GraphCommandStack stack(PipelineGraph(std::move(nodes)));
    stack.selectAll();
    assert(stack.alignSelection(GraphCommandStack::Alignment::right));
    // CanvasView draws 186x68 endpoints, 236x68 processors and 100x64 gates.
    assert(stack.graph().nodes[0].x == 814);
    assert(stack.graph().nodes[1].x == 764);
    assert(stack.graph().nodes[2].x == 814);
    assert(stack.graph().nodes[3].x == 900);
    assert(stack.alignSelection(GraphCommandStack::Alignment::bottom));
    assert(stack.graph().nodes[0].y == 0);
    assert(stack.graph().nodes[1].y == 0);
    assert(stack.graph().nodes[2].y == 0);
    assert(stack.graph().nodes[3].y == 4);
}

void testBfsLayout() {
    std::vector<PipelineNode> nodes;
    for (const auto* id : {"a","b","c","d","e","f"}) {
        nodes.emplace_back(id,PipelineStepType::clip,Json::object(),0,0);
    }
    std::vector<Connection> edges;
    edges.emplace_back("ac","a","c");
    edges.emplace_back("bd","b","d");
    edges.emplace_back("cd","c","d");
    edges.emplace_back("ef","e","f");
    edges.emplace_back("fe","f","e");
    GraphCommandStack stack(PipelineGraph(std::move(nodes),std::move(edges)));
    bool fitted = false;
    QObject::connect(&stack, &GraphCommandStack::fitRequested, &stack, [&] { fitted = true; });
    const auto layers=stack.autoLayout();
    assert(fitted);
    assert(layers.size()==4);
    assert(layers[0]==QStringList({"a","b"}));
    assert(layers[1]==QStringList({"c"}));
    assert(layers[2]==QStringList({"d"}));
    assert(layers[3]==QStringList({"e","f"}));
    assert(stack.graph().nodes[0].x==2360);
    assert(stack.graph().nodes[1].x==2360);
    assert(stack.graph().nodes[0].y==2800);
    assert(stack.graph().nodes[1].y==3000);
    assert(stack.graph().nodes[2].x==2680);
    assert(stack.graph().nodes[3].x==3000);
    assert(stack.graph().nodes[4].x==3320);
    assert(stack.canUndo());
    assert(stack.undo());
    assert(stack.graph().nodes[0].x==0);
}

void testKeyboardFocusAndModifiers() {
    GraphCommandStack stack(graphWithNodes(2));
    QWidget window;
    QVBoxLayout layout(&window);
    QWidget canvas;
    canvas.setFocusPolicy(Qt::StrongFocus);
    canvas.setMinimumSize(400, 200);
    QLineEdit siblingText;
    layout.addWidget(&canvas);
    layout.addWidget(&siblingText);
    QLineEdit childText(&canvas);
    childText.setGeometry(0, 0, 150, 25);
    QPlainTextEdit multiline(&canvas);
    multiline.setGeometry(0, 30, 150, 70);
    QSpinBox spin(&canvas);
    spin.setGeometry(0, 110, 150, 25);
    canvas.addActions(stack.actions());
    window.show();
    window.activateWindow();
    canvas.setFocus();
    QApplication::processEvents();
    assert(QApplication::focusWidget() == &canvas);
    QTest::keyClick(&canvas, Qt::Key_A, Qt::ControlModifier | Qt::ShiftModifier);
    assert(stack.selection().isEmpty());
    QTest::keyClick(&canvas, Qt::Key_A, Qt::ControlModifier | Qt::AltModifier);
    assert(stack.selection().isEmpty());
    QTest::keyClick(&canvas, Qt::Key_A, Qt::ControlModifier);
    assert(stack.selection().size() == 2);
    QTest::keyClick(&canvas, Qt::Key_C, Qt::ControlModifier);
    assert(stack.action("paste")->isEnabled());
    const auto beforePaste = stack.graph().toJson();
    QTest::keyClick(&canvas, Qt::Key_V, Qt::ControlModifier | Qt::ShiftModifier);
    assert(stack.graph().toJson() == beforePaste);
    QTest::keyClick(&canvas, Qt::Key_V, Qt::ControlModifier);
    assert(stack.graph().nodes.size() == 4);
    const auto pasted = stack.graph().toJson();
    QTest::keyClick(&canvas, Qt::Key_Z, Qt::ControlModifier | Qt::AltModifier);
    assert(stack.graph().toJson() == pasted);
    QTest::keyClick(&canvas, Qt::Key_Z, Qt::ControlModifier);
    assert(stack.graph().toJson() == beforePaste);
    QTest::keyClick(&canvas, Qt::Key_Z, Qt::ControlModifier | Qt::ShiftModifier);
    assert(stack.graph().toJson() == pasted);
    stack.selectAll();
    const auto undoCount = stack.undoCount();
    const auto selection = stack.selection();
    for (auto* input : {&siblingText, &childText}) {
        input->setText("文字");
        input->setFocus();
        QApplication::processEvents();
        assert(QApplication::focusWidget() == input);
        QTest::keyClick(input, Qt::Key_A, Qt::ControlModifier);
        assert(input->selectedText() == "文字");
        QTest::keyClick(input, Qt::Key_C, Qt::ControlModifier);
        assert(QApplication::clipboard()->text() == "文字");
        QTest::keyClick(input, Qt::Key_V, Qt::ControlModifier);
        QTest::keyClick(input, Qt::Key_Z, Qt::ControlModifier);
        QTest::keyClick(input, Qt::Key_Z, Qt::ControlModifier | Qt::ShiftModifier);
        QTest::keyClick(input, Qt::Key_Delete);
        QTest::keyClick(input, Qt::Key_D, Qt::ControlModifier);
        QTest::keyClick(input, Qt::Key_L, Qt::ControlModifier);
        QTest::keyClick(input, Qt::Key_Left, Qt::AltModifier);
        QTest::keyClick(input, Qt::Key_A, Qt::ControlModifier | Qt::ShiftModifier);
        assert(stack.graph().toJson() == pasted);
        assert(stack.undoCount() == undoCount);
        assert(stack.selection() == selection);
    }
    multiline.setPlainText("多行文本");
    multiline.setFocus();
    QApplication::processEvents();
    for (const auto key : {Qt::Key_A, Qt::Key_C, Qt::Key_V, Qt::Key_Z})
        QTest::keyClick(&multiline, key, Qt::ControlModifier);
    QTest::keyClick(&multiline, Qt::Key_Delete);
    spin.setFocus();
    QApplication::processEvents();
    QTest::keyClick(&spin, Qt::Key_Z, Qt::ControlModifier);
    QTest::keyClick(&spin, Qt::Key_Z, Qt::ControlModifier | Qt::ShiftModifier);
    QTest::keyClick(&spin, Qt::Key_Delete);
    assert(stack.graph().toJson() == pasted);
    assert(stack.undoCount() == undoCount);
    assert(stack.selection() == selection);
    canvas.setFocus();
    QApplication::processEvents();
    QTest::keyClick(&canvas, Qt::Key_V, Qt::ControlModifier);
    assert(stack.graph().nodes.size() == 6); // text copy did not replace graph clipboard
    const auto beforeDelete = stack.graph().toJson();
    QTest::keyClick(&canvas, Qt::Key_Delete, Qt::ShiftModifier);
    assert(stack.graph().toJson() == beforeDelete);
    QTest::keyClick(&canvas, Qt::Key_Delete);
    assert(stack.graph().nodes.size() == 4);
}

void testCustomCanvasShortcuts() {
    GraphCommandStack stack(graphWithNodes(3));
    QWidget canvas;
    canvas.setFocusPolicy(Qt::StrongFocus);
    canvas.addActions(stack.actions());
    canvas.show();
    canvas.activateWindow();
    canvas.setFocus();
    QApplication::processEvents();
    assert(QApplication::focusWidget() == &canvas);
    assert(!stack.action("align_left")->isEnabled());
    stack.setSelection({"node-0", "node-1"});
    assert(stack.action("align_left")->isEnabled() && !stack.action("distribute_h")->isEnabled());
    QTest::keyClick(&canvas, Qt::Key_Left, Qt::AltModifier);
    assert(stack.graph().nodes[1].x == 0);
    assert(stack.undo());
    stack.selectAll();
    assert(stack.action("distribute_h")->isEnabled() && stack.action("distribute_v")->isEnabled());
    QTest::keyClick(&canvas, Qt::Key_A, Qt::ControlModifier | Qt::ShiftModifier);
    assert(stack.selection().isEmpty());
    assert(!stack.action("duplicate")->isEnabled() && !stack.action("deselect")->isEnabled());

    GraphCommandStack::ShortcutBindings custom{{"duplicate", {QKeySequence("Ctrl+A")}}};
    QStringList errors;
    assert(!stack.setShortcutBindings(custom, &errors) && !errors.isEmpty());
    assert(stack.shortcutBindings() == GraphCommandStack::defaultShortcutBindings());
    custom["duplicate"] = {QKeySequence("Ctrl+J")};
    custom["auto_layout"] = {};
    assert(stack.setShortcutBindings(custom, &errors) && errors.isEmpty());
    stack.setSelection({"node-1"});
    QTest::keyClick(&canvas, Qt::Key_D, Qt::ControlModifier);
    QTest::keyClick(&canvas, Qt::Key_L, Qt::ControlModifier);
    assert(stack.undoCount() == 0);
    QTest::keyClick(&canvas, Qt::Key_J, Qt::ControlModifier);
    assert(stack.undoCount() == 1 && stack.graph().nodes.size() == 4);
    assert(!stack.action("paste")->isEnabled());
    assert(stack.setShortcutBindings({}));
    QTest::keyClick(&canvas, Qt::Key_L, Qt::ControlModifier);
    assert(stack.undoCount() == 2);
    stack.selectAll();
    stack.setReadOnly(true);
    for (const auto* id : {"align_right", "align_hcenter", "align_vcenter", "align_bottom", "align_top",
                           "align_left", "distribute_h", "distribute_v", "auto_layout", "duplicate"})
        assert(!stack.action(id)->isEnabled());
    QTest::keyClick(&canvas, Qt::Key_D, Qt::ControlModifier);
    assert(stack.undoCount() == 2);
}

void testActions() {
    GraphCommandStack stack(graphWithNodes(2));
    const auto labels = GraphCommandStack::shortcutLabels();
    const auto defaults = GraphCommandStack::defaultShortcutBindings();
    assert(stack.actions().size() == labels.size() && labels.keys() == defaults.keys());
    assert(stack.shortcutBindings() == defaults);
    for (const auto* item : stack.actions()) {
        assert(item->shortcutContext() == Qt::WidgetShortcut);
        assert(!item->text().isEmpty() && item->text() == labels.value(item->objectName()));
    }
    assert(hasShortcut(stack.action("deselect"), QKeySequence("Ctrl+Shift+A")));
    assert(hasShortcut(stack.action("duplicate"), QKeySequence("Ctrl+D")));
    assert(hasShortcut(stack.action("auto_layout"), QKeySequence("Ctrl+L")));
    assert(stack.action("probeMode")->isCheckable());
    assert(stack.action("probeMode")->shortcuts().isEmpty());
    assert(stack.action("hideLogic")->isCheckable());
    assert(stack.action("hideLogic")->shortcuts().isEmpty());
    assert(hasShortcut(stack.action("selectAll"),QKeySequence("Ctrl+A")));
    assert(hasShortcut(stack.action("copy"),QKeySequence("Ctrl+C")));
    assert(hasShortcut(stack.action("paste"),QKeySequence("Ctrl+V")));
    assert(hasShortcut(stack.action("delete"),QKeySequence("Delete")));
    assert(hasShortcut(stack.action("undo"),QKeySequence("Ctrl+Z")));
    assert(hasShortcut(stack.action("redo"),QKeySequence("Ctrl+Shift+Z")));
    assert(hasShortcut(stack.action("redo"),QKeySequence("Ctrl+Y")));
    assert(hasShortcut(stack.action("fit"),QKeySequence("Ctrl+0")));
    stack.action("selectAll")->trigger();
    assert(stack.selection().size()==2);
    stack.action("copy")->trigger();
    assert(stack.action("paste")->isEnabled());
    stack.action("paste")->trigger();
    assert(stack.graph().nodes.size()==4);
    bool fitRequested=false;
    QObject::connect(&stack,&GraphCommandStack::fitRequested,&stack,[&fitRequested]{fitRequested=true;});
    stack.action("fit")->trigger();
    assert(fitRequested);
}
} // namespace

int main(int argc,char** argv) {
    QApplication app(argc,argv);
    testHistoryThresholds();
    testClipboardAndDelete();
    testWholeGraphSnapshots();
    testRepeatedPasteAndDeleteReferences();
    testDuplicateDoesNotReplaceClipboard();
    testCollapsedSelection();
    testAlignmentAndDistribution();
    testMoveAndLayoutUpdateAffectedFrames();
    testDefaultCanvasSizes();
    testBfsLayout();
    testActions();
    testKeyboardFocusAndModifiers();
    testCustomCanvasShortcuts();
    std::cout << "commands history/clipboard/alignment/BFS/actions: PASS\n";
    return 0;
}
