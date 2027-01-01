#include "json_qdebug.h"
#include "canvas_view.h"
#include "canvas_style.h"
#include "../theme/theme.h"
#include <QImage>
#include <QApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QHelpEvent>
#include <QMimeData>
#include <QMouseEvent>
#include <QPainter>
#include <QSignalSpy>
#include <QTest>
#include <QToolTip>
#include <QtMath>
#include <QWheelEvent>
#include <algorithm>
#include <cmath>
#include <limits>

using namespace ffmpegpp;
using canvas::CanvasView;
using canvas::PortHit;
namespace {
model::PipelineGraph sample() {
    model::PipelineGraph graph;
    graph.nodes.emplace_back("start", model::PipelineStepType::start,
                             model::Json::object({{"media_type", "video"}}), 80, 120);
    graph.nodes.emplace_back("process", model::PipelineStepType::videoFilter,
                             model::Json::object(), 400, 120);
    graph.nodes.emplace_back("output", model::PipelineStepType::output,
                             model::Json::object(), 760, 120);
    graph.nodes.emplace_back("gate", model::PipelineStepType::unknown,
                             model::Json::object(), 400, 320, std::string("and"));
    graph.connections.emplace_back("a", "start", "process", "data");
    graph.connections.emplace_back("b", "process", "output", "data");
    graph.connections.emplace_back("c", "gate", "process", "control");
    return graph;
}
void move(CanvasView& view, QPoint point, Qt::MouseButtons buttons = Qt::LeftButton) {
    QMouseEvent event(QEvent::MouseMove, QPointF(point), QPointF(view.mapToGlobal(point)), Qt::NoButton, buttons, Qt::NoModifier);
    QApplication::sendEvent(&view, &event);
}
bool pointsNear(QPointF a, QPointF b) { return QLineF(a, b).length() < 0.00001; }
double relativeLuminance(const QColor& color) {
    const auto linear = [](int component) {
        const double value = component / 255.0;
        return value <= 0.04045 ? value / 12.92 : std::pow((value + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * linear(color.red()) + 0.7152 * linear(color.green()) + 0.0722 * linear(color.blue());
}
double contrastRatio(const QColor& first, const QColor& second) {
    const double a = relativeLuminance(first), b = relativeLuminance(second);
    return ((std::max)(a, b) + 0.05) / ((std::min)(a, b) + 0.05);
}
bool containsColor(const QImage& image, const QColor& color) {
    for (int y = 0; y < image.height(); ++y)
        for (int x = 0; x < image.width(); ++x)
            if (image.pixelColor(x, y) == color) return true;
    return false;
}
QColor blendOver(const QColor& foreground, const QColor& background) {
    const int alpha = foreground.alpha();
    // Format_ARGB32_Premultiplied rounds each contribution before adding it.
    const auto channel = [alpha](int front, int back) {
        return (front * alpha + 127) / 255 + (back * (255 - alpha) + 127) / 255;
    };
    return {channel(foreground.red(), background.red()), channel(foreground.green(), background.green()),
            channel(foreground.blue(), background.blue())};
}
class PaintCountCanvas final : public CanvasView {
public:
    int paintCount = 0;
protected:
    void paintEvent(QPaintEvent* event) override {
        ++paintCount;
        CanvasView::paintEvent(event);
    }
};
void checkOverviewTitles() {
    CanvasView view;
    view.resize(500, 200);
    view.setGridVisible(false);
    view.setMiniMapVisible(false);
    model::PipelineGraph graph;
    graph.nodes.emplace_back("pad", model::PipelineStepType::videoFrameRate,
                             model::Json{{"node_name", "Fit Video to Canvas"}}, 30, 70);
    graph.nodes.emplace_back("volume", model::PipelineStepType::audioVolume,
                             model::Json{{"node_name", "Video Volume <clip> and a long custom name"}}, 250, 70);
    const auto render = [&] {
        QImage frame(view.size(), QImage::Format_ARGB32_Premultiplied);
        frame.fill(Qt::transparent);
        view.render(&frame);
        return frame;
    };
    const auto card = [&](const QString& id) {
        const auto body = view.nodeRect(id).adjusted(18, 0, -18, 0);
        return QRectF(view.worldToViewport(body.topLeft()), view.worldToViewport(body.bottomRight())).toAlignedRect();
    };
    view.setGraph(graph);
    const auto bounds = view.contentBounds();
    const auto port = view.portPosition({"pad", "data_out", true, false});
    for (double scale : {0.52, 0.30}) {
        view.setViewport({{10.25, 4.5}, scale});
        const auto image = render();
        const auto first = card("pad"), second = card("volume");
        auto blank = graph;
        for (auto& node : blank.nodes) node.params["node_name"] = " ";
        view.setGraph(blank);
        const auto baseline = render();
        QRect firstInk, secondInk;
        for (int y = 0; y < image.height(); ++y) {
            for (int x = 0; x < image.width(); ++x) {
                if (image.pixel(x, y) == baseline.pixel(x, y)) continue;
                QVERIFY(first.contains(x, y) || second.contains(x, y));
                (first.contains(x, y) ? firstInk : secondInk) |= QRect(x, y, 1, 1);
            }
        }
        QVERIFY(!firstInk.isEmpty() && !secondInk.isEmpty());
        if (scale == 0.52) QVERIFY(firstInk.height() > 15); // two lines at the reported zoom
        view.setGraph(graph);
        QCOMPARE(view.contentBounds(), bounds);
        QCOMPARE(view.portPosition({"pad", "data_out", true, false}), port);
        QCOMPARE(render(), image);
    }
    const auto point = card("volume").center();
    QHelpEvent help(QEvent::ToolTip, point, view.mapToGlobal(point));
    QApplication::sendEvent(&view, &help);
    QVERIFY(QToolTip::text().contains("Video Volume &lt;clip&gt; and a long custom name"));
    QToolTip::hideText();
}
}
class CanvasTests : public QObject {
    Q_OBJECT
private slots:
    void geometry() {
        CanvasView view;
        view.resize(1440, 900);
        auto graph = sample();
        view.setGraph(graph);
        view.setViewport({{-291.5, 43.75}, 0.7});
        for (QPointF point : {QPointF(-9999, -325), QPointF(), QPointF(231.5, 920.25)})
            QVERIFY(pointsNear(view.viewportToWorld(view.worldToViewport(point)), point));
        const QPointF anchor(373, 285);
        const auto before = view.viewportToWorld(anchor);
        view.zoomAt(99, anchor);
        QCOMPARE(view.zoom(), 2.0);
        QVERIFY(pointsNear(view.viewportToWorld(anchor), before));
        view.zoomAt(-1, anchor);
        QCOMPARE(view.zoom(), 0.3);
        QVERIFY(pointsNear(view.viewportToWorld(anchor), before));
        view.setZoom(std::numeric_limits<double>::quiet_NaN());
        QCOMPARE(view.zoom(), 0.3);
        const PortHit out{"start", "data_out", true, false};
        const auto port = view.worldToViewport(view.portPosition(out));
        for (double scale : {0.3, 1.0, 2.0}) {
            view.setViewport({{}, scale});
            const auto scaledPort = view.worldToViewport(view.portPosition(out));
            QVERIFY(view.hitPort(scaledPort + QPointF(0, -9.9)).has_value());
            QCOMPARE(view.hitPort(scaledPort)->nodeId, QString("start"));
            QVERIFY(!view.hitPort(scaledPort + QPointF(0, -10.1)).has_value());
        }
        view.setViewport({{}, 0.3});
        const PortHit gateIn{"gate", "in1", false, true, 1};
        QCOMPARE(view.hitPort(view.worldToViewport(view.portPosition(gateIn)))->port, QString("in1"));
        view.setViewport({{}, 1});
        QCOMPARE(view.nodesInRect(QRectF(60, 100, 600, 110)), (QSet<QString>{"start", "process"}));
        view.setSelection({"start", "process"});
        graph.logicBlocks.emplace_back("group", model::LogicBlockType::group, "折叠测试", std::vector<std::string>{"process"}, model::Json{{"collapsed", true}}, 370, 70, 600, 160);
        view.setGraph(graph);
        QCOMPARE(view.selection(), (QSet<QString>{"start"}));
        QVERIFY(view.hitNode({480, 140}).isEmpty());
        QVERIFY(!view.hitPort(view.worldToViewport(view.portPosition({"process", "data_in", false, false}))));
        QVERIFY(!view.nodesInRect({0, 0, 1000, 800}).contains("process"));
        QCOMPARE(view.hitBlock({390, 80}), QString("group"));
        // Folding a block hides the curve, but the outside socket stays occupied.
        graph.connections.emplace_back("inside", "process", "gate", "control", "ctrl_out", "in1");
        view.setGraph(graph);
        QCOMPARE(view.controlSources(gateIn), QStringList{"process"});
        QVERIFY(view.controlSources({"gate", "in0", false, true, 0}).isEmpty());
        QCOMPARE(view.miniMapRect().size(), QSizeF(200, 140));
        const auto projection = view.miniMapProjection();
        for (QPointF point : {QPointF(-100, 36), QPointF(300, 200), QPointF(900, 800)})
            QVERIFY(pointsNear(projection.toWorld(projection.toMini(point)), point));
        view.setLogicVisible(false);
        QVERIFY(view.hitNode(view.worldToViewport({450, 340})).isEmpty());
        view.fitToContent();
        QVERIFY(view.visibleWorldRect().contains(view.contentBounds()));
        QCOMPARE(CanvasView::gridStep, 40.0);
        QCOMPARE(CanvasView::majorGridStep, 160.0);
        CanvasView empty;
        empty.resize(500, 400);
        empty.setGraph(nullptr);
        empty.fitToContent();
        QVERIFY(std::isfinite(empty.zoom()));
        checkOverviewTitles();
    }
    void physicalSelectionModifier_data() {
        QTest::addColumn<int>("qtModifier");
        QTest::addColumn<bool>("addsToSelection");
        // Qt 6.8 KeyboardModifier contract, independent of the implementation:
        // https://doc.qt.io/qt-6.8/qt.html#KeyboardModifier-enum
        QTest::newRow("macOS-physical-Command") << int(Qt::ControlModifier) << true;
        QTest::newRow("macOS-physical-Control") << int(Qt::MetaModifier) << false;
        QTest::newRow("Windows-Linux-physical-Ctrl") << int(Qt::ControlModifier) << true;
        QTest::newRow("no-modifier") << int(Qt::NoModifier) << false;
    }
    void physicalSelectionModifier() {
        QFETCH(int, qtModifier);
        QFETCH(bool, addsToSelection);
        CanvasView view;
        view.resize(1440, 900);
        const auto graph = sample();
        const auto before = graph.toJson();
        view.setGraph(graph);
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier, {150, 150});
        QCOMPARE(view.selection(), (QSet<QString>{"start"}));
        QTest::mouseClick(&view, Qt::LeftButton, Qt::KeyboardModifiers(qtModifier), {480, 150});
        const auto expected = addsToSelection ? QSet<QString>{"start", "process"} : QSet<QString>{"process"};
        QCOMPARE(view.selection(), expected);
        QCOMPARE(graph.toJson(), before);
    }
    void interaction_data() {
        QTest::addColumn<bool>("gridVisible");
        QTest::newRow("grid-visible") << true;
        QTest::newRow("grid-hidden") << false;
    }
    void interaction() {
        QFETCH(bool, gridVisible);
        CanvasView view;
        view.setGridVisible(gridVisible);
        view.resize(1440, 900);
        auto graph = sample();
        const auto original = graph.toJson();
        view.setGraph(graph);
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier, {150, 150});
        QCOMPARE(view.selection(), (QSet<QString>{"start"}));
        // The physical Command key is delivered as ControlModifier by Qt on macOS;
        // Linux/Windows Ctrl uses the same Qt event flag.
        const auto physicalCommandOrCtrl = Qt::ControlModifier;
        const auto multi = physicalCommandOrCtrl;
        QTest::mouseClick(&view, Qt::LeftButton, multi, {480, 150});
        QCOMPARE(view.selection().size(), 2);
        QTest::mouseClick(&view, Qt::LeftButton, multi, {150, 150});
        QCOMPARE(view.selection(), (QSet<QString>{"process"}));
        QSignalSpy moves(&view, &CanvasView::nodesMoveRequested);
        QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, {480, 150});
        move(view, {533, 177});
        QCOMPARE(view.nodeRect("process").topLeft(), QPointF(440, 160));
        // The outgoing edge follows its port during the preview frame.
        const PortHit out{"process", "data_out", true, false};
        QVERIFY(!view.hitConnection(view.worldToViewport(view.portPosition(out))).isEmpty());
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, {533, 177});
        QCOMPARE(moves.size(), 1);
        const auto positions = qvariant_cast<QMap<QString, QPointF>>(moves.at(0).at(0));
        QCOMPARE(positions.value("process"), QPointF(440, 160));
        QCOMPARE(graph.toJson(), original);
        QCOMPARE(view.nodeRect("process").topLeft(), QPointF(400, 120));
        QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, {60, 100});
        move(view, {650, 210});
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, {650, 210});
        QCOMPARE(view.selection(), (QSet<QString>{"start", "process"}));
        for (auto button : {Qt::RightButton, Qt::MiddleButton}) {
            const auto offset = view.viewport().offset;
            QTest::mousePress(&view, button, Qt::NoModifier, {1000, 500});
            move(view, {1030, 520}, button);
            QTest::mouseRelease(&view, button, Qt::NoModifier, {1030, 520});
            QCOMPARE(view.viewport().offset, offset + QPointF(30, 20));
        }
        const auto offset = view.viewport().offset;
        QTest::mousePress(&view, Qt::LeftButton, Qt::ShiftModifier, {1000, 500});
        move(view, {1020, 530});
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::ShiftModifier, {1020, 530});
        QCOMPARE(view.viewport().offset, offset + QPointF(20, 30));
        const QPointF anchor(700, 400);
        const auto world = view.viewportToWorld(anchor);
        QWheelEvent wheel(anchor, view.mapToGlobal(anchor.toPoint()), {}, {0, 120}, Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
        QApplication::sendEvent(&view, &wheel);
        QVERIFY(view.zoom() > 1.0);
        QVERIFY(pointsNear(view.viewportToWorld(anchor), world));
        const auto target = view.miniMapRect().center().toPoint();
        const auto expected = view.miniMapProjection().toWorld(QPointF(target));
        QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier, target);
        QVERIFY(pointsNear(view.visibleWorldRect().center(), expected));
        view.setViewport({{}, 1});
        QSignalSpy wires(&view, &CanvasView::connectionRequested);
        const PortHit from{"start", "data_out", true, false};
        const PortHit to{"process", "data_in", false, false};
        const auto start = view.worldToViewport(view.portPosition(from)).toPoint();
        const auto end = view.worldToViewport(view.portPosition(to)).toPoint();
        QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, start);
        move(view, end);
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, end);
        QCOMPARE(wires.size(), 1);
        QCOMPARE(qvariant_cast<PortHit>(wires.at(0).at(0)).nodeId, QString("start"));
        QCOMPARE(graph.toJson(), original);
        view.setViewport({{-77, 48}, 0.6});
        QMimeData mime;
        const QByteArray payload = R"({"key":"videoFilter","type":"videoFilter","params":{}})";
        mime.setData(QString::fromLatin1(CanvasView::nodeMimeType), payload);
        QSignalSpy drops(&view, &CanvasView::nodeDropRequested);
        QDragEnterEvent enter({500, 300}, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(&view, &enter);
        QVERIFY(enter.isAccepted());
        const auto dropWorld = view.viewportToWorld({500, 300});
        QDropEvent drop({500, 300}, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(&view, &drop);
        QVERIFY(drop.isAccepted());
        QCOMPARE(drops.size(), 1);
        QCOMPARE(drops.at(0).at(0).toByteArray(), payload);
        QVERIFY(pointsNear(drops.at(0).at(1).toPointF(), dropWorld));
        QMimeData unrelated;
        unrelated.setText("unrelated");
        QDragEnterEvent badEnter({500, 300}, Qt::CopyAction, &unrelated, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(&view, &badEnter);
        QVERIFY(!badEnter.isAccepted());
        QCOMPARE(graph.toJson(), original);
        view.setViewport({{9999, 9999}, 0.3});
        QTest::mouseDClick(&view, Qt::LeftButton, Qt::NoModifier, {600, 500});
        QVERIFY(view.visibleWorldRect().contains(view.contentBounds()));
    }
    void gridDrag_data() {
        QTest::addColumn<bool>("snap");
        QTest::addColumn<bool>("multi");
        QTest::newRow("single-free") << false << false;
        QTest::newRow("multi-free") << false << true;
        QTest::newRow("single-snapped") << true << false;
        QTest::newRow("multi-snapped") << true << true;
    }
    void gridDrag() {
        QFETCH(bool, snap);
        QFETCH(bool, multi);
        CanvasView view;
        view.resize(1200, 700);
        auto graph = sample();
        graph.nodes[1].x = 409.5;
        graph.nodes[1].y = 115.25;
        graph.logicBlocks.emplace_back("group", model::LogicBlockType::group, "Group",
            std::vector<std::string>{"process"}, model::Json::object(), 370, 70, 300, 150);
        const auto original = graph.toJson();
        view.setGraph(graph);
        view.setViewport({{35, 17}, 1.25});
        QVERIFY(view.snapToGrid());
        view.setSnapToGrid(snap);
        view.setGridStyle(CanvasView::GridStyle::dots);
        view.setGridVisible(!multi);
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        const auto anchor = view.nodeRect("process").topLeft();
        const auto other = view.nodeRect("start").topLeft();
        const auto press = view.worldToViewport(view.nodeRect("process").center()).toPoint();
        const QPoint offset(33, -26);
        const QPointF freeDelta(26.4, -20.8);
        const auto delta = snap ? QPointF(440, 80) - anchor : freeDelta;
        if (multi) view.setSelection({"start", "process"});
        QSignalSpy moves(&view, &CanvasView::nodesMoveRequested);
        QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, press);
        move(view, press + offset);
        QVERIFY(pointsNear(view.nodeRect("process").topLeft(), anchor + delta));
        QVERIFY(pointsNear(view.nodeRect("start").topLeft(), multi ? other + delta : other));
        QVERIFY(moves.isEmpty());
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, press + offset);
        QCOMPARE(moves.size(), 1);
        const auto positions = qvariant_cast<QMap<QString, QPointF>>(moves.first().first());
        QCOMPARE(positions.size(), multi ? 2 : 1);
        QVERIFY(pointsNear(positions.value("process"), anchor + delta));
        if (multi) QVERIFY(pointsNear(positions.value("start"), other + delta));
        // A block moves its children together using the block origin as anchor.
        QSignalSpy blocks(&view, &CanvasView::blockMoveRequested);
        const auto header = view.worldToViewport({400, 82}).toPoint();
        QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, header);
        move(view, header + offset);
        const auto blockDelta = snap ? QPointF(30, -30) : freeDelta;
        QVERIFY(pointsNear(view.nodeRect("process").topLeft(), anchor + blockDelta));
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, header + offset);
        QCOMPARE(blocks.size(), 1);
        QVERIFY(pointsNear(blocks.first().at(1).toPointF(), blockDelta));
        QCOMPARE(moves.size(), 1);
        QCOMPARE(graph.toJson(), original);
    }
    void gridStyles() {
        CanvasView view;
        view.resize(500, 400);
        model::PipelineGraph graph;
        graph.nodes.emplace_back("far", model::PipelineStepType::start, model::Json::object(), 4000, 5000);
        view.setGraph(graph);
        view.setMiniMapVisible(false);
        QCOMPARE(view.gridStyle(), CanvasView::GridStyle::lines);
        for (auto mode : {theme::Mode::gray, theme::Mode::black, theme::Mode::light}) {
            const auto& bg = canvas::style::background(mode);
            QVERIFY(contrastRatio(bg.gridMinor, bg.page) >= 1.25);
            QVERIFY(contrastRatio(bg.gridMajor, bg.page) >= 1.6);
        }
        view.setGridStyle(CanvasView::GridStyle::dots);
        for (auto mode : {theme::Mode::gray, theme::Mode::black, theme::Mode::light}) {
            view.setBackgroundMode(mode);
            const auto page = canvas::style::background(mode).page;
            for (double zoom : {0.3, 0.75, 2.0}) {
                view.setViewport({{-17.25, 35.75}, zoom});
                const auto sampleAt = [&](const QImage& image, double x) {
                    const auto pos = view.worldToViewport({x, 160});
                    return image.pixelColor(qFloor(pos.x()), qFloor(pos.y()));
                };
                QImage frame(view.size(), QImage::Format_ARGB32_Premultiplied);
                view.render(&frame);
                const auto minor = sampleAt(frame, 120);
                const auto major = sampleAt(frame, 160);
                QVERIFY(minor != page);
                QVERIFY(contrastRatio(major, page) > contrastRatio(minor, page));
                QCOMPARE(sampleAt(frame, 140), page);
                view.setGridVisible(false);
                view.render(&frame);
                QCOMPARE(sampleAt(frame, 160), page);
                view.setGridVisible(true);
                QCOMPARE(view.gridStyle(), CanvasView::GridStyle::dots);
            }
        }
        // World-space iteration would stall at this magnitude.
        view.setViewport({{1e20, -1e20}, 0.3});
        QImage frame(view.size(), QImage::Format_ARGB32_Premultiplied);
        view.render(&frame);
        view.setGridStyle(CanvasView::GridStyle::lines);
        QCOMPARE(view.backgroundMode(), theme::Mode::light);
        QVERIFY(view.snapToGrid());
    }
    void connectionSelection() {
        CanvasView view;
        view.resize(1000, 700);
        auto graph = sample();
        view.setGraph(graph);
        view.setViewport({{-37, 51}, 0.75});
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        // At t=0.5 the symmetric cubic handles cancel: use the port midpoint.
        const auto dataPoint = [&] {
            return view.worldToViewport((view.portPosition({"start", "data_out", true, false}) +
                                         view.portPosition({"process", "data_in", false, false})) / 2).toPoint();
        };
        const auto controlPoint = [&] {
            return view.worldToViewport((view.portPosition({"gate", "ctrl_out", true, true}) +
                                         view.portPosition({"process", "ctrl_in", false, true})) / 2).toPoint();
        };
        const auto click = [&](QPoint point) { QTest::mouseClick(&view, Qt::LeftButton, Qt::NoModifier, point); };
        const auto patch = [&] { return view.grab().toImage().copy(QRect(dataPoint() - QPoint(10, 10), QSize(21, 21))); };
        const auto original = graph.toJson();
        QSignalSpy changes(&view, &CanvasView::selectedConnectionChanged);
        QSignalSpy selections(&view, &CanvasView::selectionChanged);
        // Model the shell's synchronous node-selection echo.
        connect(&view, &CanvasView::selectionChanged, &view, &CanvasView::setSelection);
        QVERIFY(view.selectedConnection().isEmpty());
        QCOMPARE(view.hitConnection(dataPoint()), QString("a"));
        const auto normal = patch();
        click(dataPoint());
        QCOMPARE(view.selectedConnection(), QString("a"));
        QCOMPARE(changes.size(), 1);
        QCOMPARE(changes.last().at(0).toString(), QString("a"));
        const auto highlighted = patch();
        QVERIFY(highlighted != normal);
        view.setSelectedConnection("a");
        QCOMPARE(changes.size(), 1);
        QCOMPARE(patch(), highlighted);
        // Pressing a curve must not start a box selection when the pointer moves.
        QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, dataPoint());
        move(view, view.worldToViewport({650, 210}).toPoint());
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, view.worldToViewport({650, 210}).toPoint());
        QCOMPARE(view.selectedConnection(), QString("a"));
        QVERIFY(view.selection().isEmpty());
        QCOMPARE(selections.size(), 0);
        click({30, 500});
        QVERIFY(view.selectedConnection().isEmpty());
        QCOMPARE(changes.last().at(0).toString(), QString());
        QCOMPARE(patch(), normal);
        click(view.worldToViewport({150, 150}).toPoint());
        QCOMPARE(view.selection(), (QSet<QString>{"start"}));
        click(dataPoint());
        QVERIFY(view.selection().isEmpty());
        QCOMPARE(view.selectedConnection(), QString("a"));
        view.setSelection({});
        QCOMPARE(view.selectedConnection(), QString("a"));
        view.setSelection({"process"});
        QVERIFY(view.selectedConnection().isEmpty());
        click(dataPoint());
        click(view.worldToViewport({480, 150}).toPoint());
        QVERIFY(view.selectedConnection().isEmpty());
        QCOMPARE(view.selection(), (QSet<QString>{"process"}));
        // Ports take precedence over the curve endpoint and clear edge selection.
        click(dataPoint());
        QSignalSpy wires(&view, &CanvasView::portDragStarted);
        const auto port = view.worldToViewport(view.portPosition({"start", "data_out", true, false})).toPoint();
        QTest::mousePress(&view, Qt::LeftButton, Qt::NoModifier, port);
        QCOMPARE(wires.size(), 1);
        QVERIFY(view.selectedConnection().isEmpty());
        QTest::keyClick(&view, Qt::Key_Escape);
        QTest::mouseRelease(&view, Qt::LeftButton, Qt::NoModifier, port);
        QCOMPARE(graph.toJson(), original);
        // Selection and highlight follow the current projection through pan and zoom.
        click(dataPoint());
        QTest::mousePress(&view, Qt::MiddleButton, Qt::NoModifier, {600, 450});
        move(view, {630, 470}, Qt::MiddleButton);
        QTest::mouseRelease(&view, Qt::MiddleButton, Qt::NoModifier, {630, 470});
        view.zoomAt(1.2, {400, 300});
        QCOMPARE(view.selectedConnection(), QString("a"));
        QCOMPARE(view.hitConnection(dataPoint()), QString("a"));
        const auto projectedHighlight = patch();
        view.setSelectedConnection({});
        QVERIFY(patch() != projectedHighlight);
        click(dataPoint());
        QCOMPARE(patch(), projectedHighlight);
        // A document geometry update keeps a valid ID and rebuilds its actual path.
        const auto oldPoint = dataPoint();
        graph.nodes[0].y += 160;
        graph.nodes[1].y += 160;
        const auto movedDocument = graph.toJson();
        view.setGraph(graph);
        QCOMPARE(view.selectedConnection(), QString("a"));
        QVERIFY(view.hitConnection(oldPoint) != QString("a"));
        QCOMPARE(view.hitConnection(dataPoint()), QString("a"));
        const auto movedHighlight = patch();
        view.setSelectedConnection({});
        QVERIFY(patch() != movedHighlight);
        click(dataPoint());
        QCOMPARE(patch(), movedHighlight);
        QCOMPARE(graph.toJson(), movedDocument);
        // A node or block header over a curve wins the pointer hit.
        graph = sample();
        graph.nodes.emplace_back("overlay", model::PipelineStepType::videoFilter, model::Json::object(), 300, 120);
        view.setGraph(graph);
        click(dataPoint());
        QCOMPARE(view.selection(), (QSet<QString>{"overlay"}));
        QVERIFY(view.selectedConnection().isEmpty());
        graph.nodes.pop_back();
        graph.logicBlocks.emplace_back("block", model::LogicBlockType::group, "标题", std::vector<std::string>{}, model::Json::object(), 300, 130, 100, 100);
        view.setGraph(graph);
        view.setSelectedConnection("a");
        click(dataPoint());
        QVERIFY(view.selection().isEmpty());
        QVERIFY(view.selectedConnection().isEmpty());
        graph.logicBlocks.clear();
        view.setGraph(graph);
        click(controlPoint());
        QCOMPARE(view.selectedConnection(), QString("c"));
        view.setLogicVisible(false);
        QVERIFY(view.selectedConnection().isEmpty());
        QVERIFY(view.hitConnection(controlPoint()).isEmpty());
        view.setSelectedConnection("c");
        QVERIFY(view.selectedConnection().isEmpty());
        click(controlPoint());
        QVERIFY(view.selectedConnection().isEmpty());
        view.setLogicVisible(true);
        click(controlPoint());
        QCOMPARE(view.selectedConnection(), QString("c"));
        graph.logicBlocks.emplace_back("collapsed", model::LogicBlockType::group, "折叠", std::vector<std::string>{"gate"}, model::Json{{"collapsed", true}}, 380, 290, 200, 120);
        view.setGraph(graph);
        QVERIFY(view.selectedConnection().isEmpty());
        graph.logicBlocks.clear();
        view.setGraph(graph);
        click(dataPoint());
        QCOMPARE(view.selectedConnection(), QString("a"));
        graph.connections.erase(graph.connections.begin()); // Simulate shell command deletion.
        const auto deletedDocument = graph.toJson();
        view.setGraph(graph);
        QVERIFY(view.selectedConnection().isEmpty());
        QCOMPARE(graph.toJson(), deletedDocument);
        view.setSelectedConnection("missing");
        QVERIFY(view.selectedConnection().isEmpty());
        view.setSelectedConnection("b");
        QCOMPARE(view.selectedConnection(), QString("b"));
        view.setGraph(nullptr);
        QVERIFY(view.selectedConnection().isEmpty());
    }
    void idleHoverDoesNotRepaint() {
        PaintCountCanvas view;
        view.resize(800, 600);
        view.setGraph(sample());
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        QApplication::processEvents();
        const int paints = view.paintCount;
        const auto port = view.worldToViewport(view.portPosition({"start", "data_out", true, false})).toPoint();
        QTest::mouseMove(&view, port);
        QApplication::processEvents();
        QCOMPARE(view.paintCount, paints);
        QCOMPARE(view.cursor().shape(), Qt::CrossCursor);
        QTest::mouseMove(&view, {700, 500});
        QApplication::processEvents();
        QCOMPARE(view.paintCount, paints);
        QCOMPARE(view.cursor().shape(), Qt::ArrowCursor);
    }
    void logicGateGallery() {
        CanvasView view;
        view.resize(1100,520);
        model::PipelineGraph graph;
        int index=0;
        for (const auto* name : {"and","or","not","nand","nor","xor","xnor","const1","const0","timeTrigger","random","filenameMatch","extensionMatch"}) {
            graph.nodes.emplace_back(name,model::PipelineStepType::unknown,model::Json::object(),
                30+(index%5)*210,40+(index/5)*145,std::string(name));
            ++index;
        }
        view.setGraph(graph);
        QVERIFY(view.nodeRect("extensionMatch").width()>view.nodeRect("and").width());
        view.setViewport({{},1.});
        view.setMiniMapVisible(false);
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        QImage ansi;
        for (const auto standard : {CanvasView::GateStandard::ansi,CanvasView::GateStandard::iec}) {
            view.setGateStandard(standard);
            const auto image = view.grab().toImage();
            QVERIFY(!image.isNull());
            if (standard==CanvasView::GateStandard::ansi) ansi=image;
            else QVERIFY(image!=ansi);
            const auto directory=qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
            if (!directory.isEmpty()) {
                QVERIFY(QDir().mkpath(directory));
                QVERIFY(image.save(QDir(directory).filePath(standard==CanvasView::GateStandard::ansi ? "logic-gates-ansi.png" : "logic-gates-iec.png")));
            }
        }
    }

    void renderPerformance() {
        CanvasView view;
        view.resize(1440, 900);
        auto graph = sample();
        graph.logicBlocks.emplace_back("g", model::LogicBlockType::group, "视频处理链", std::vector<std::string>{"process"}, model::Json::object(), 370, 70, 300, 150);
        view.setGraph(graph);
        view.setSelection({"process"});
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        const auto image = view.grab().toImage();
        QCOMPARE(image.size(), QSize(1440, 900));
        QVERIFY(!image.isNull());
        QCOMPARE(image.pixelColor(view.worldToViewport(view.portPosition({"start", "data_out", true, false})).toPoint()), QColor(102, 165, 237));
        QCOMPARE(image.pixelColor(view.worldToViewport(view.portPosition({"process", "data_in", false, false})).toPoint()), QColor(102, 165, 237));
        QCOMPARE(image.pixelColor(view.worldToViewport(view.portPosition({"gate", "ctrl_out", true, true})).toPoint()), QColor(229, 139, 130));
        // Controls and all canvas selection/logic accents share the same blue token.
        const auto render = [](CanvasView& canvas) {
            QImage frame(canvas.size(), QImage::Format_ARGB32_Premultiplied);
            frame.fill(Qt::transparent);
            canvas.render(&frame);
            return frame;
        };
        // Media badges and logic symbols always sit on dark cards. They must
        // remain readable even on the lighter selected surface.
        for (const auto& card : {canvas::style::surface, canvas::style::raised}) {
            QVERIFY(contrastRatio(canvas::style::foreground, card) >= 4.5);
            QVERIFY(contrastRatio(canvas::style::logic, card) >= 4.5);
            QVERIFY(contrastRatio(canvas::style::mediaPort(std::nullopt), card) >= 4.5);
            for (auto type : {model::MediaType::video, model::MediaType::audio, model::MediaType::image})
                QVERIFY(contrastRatio(canvas::style::mediaPort(type), card) >= 4.5);
        }
        for (const auto mode : {theme::Mode::black, theme::Mode::gray, theme::Mode::light}) {
            const auto& semantic = theme::semanticColors(mode);
            QCOMPARE(canvas::style::accent(mode), semantic.accent);
            QCOMPARE(canvas::style::logicAccent(mode), semantic.accent);
            QVERIFY(semantic.accent.blue() > semantic.accent.red());
            QVERIFY(semantic.accent.blue() > semantic.accent.green());
            QVERIFY(contrastRatio(semantic.accent, QColor(Qt::white)) >= 4.5);

            const auto& bg = canvas::style::background(mode);
            QVERIFY(contrastRatio(bg.page, bg.gridMinor) > 1.0);
            QVERIFY(contrastRatio(bg.page, bg.gridMajor) > contrastRatio(bg.page, bg.gridMinor));
            CanvasView connections;
            connections.resize(640, 300);
            connections.setMiniMapVisible(false);
            connections.setBackgroundMode(mode);
            connections.setGraph(sample());
            const auto midpoint = (connections.portPosition({"start", "data_out", true, false}) +
                                   connections.portPosition({"process", "data_in", false, false})) / 2;
            const auto media = canvas::style::onCanvas(canvas::style::mediaPort(model::MediaType::video), mode);
            QVERIFY(contrastRatio(media, bg.gridMajor) >= 3.0);
            QCOMPARE(render(connections).pixelColor(midpoint.toPoint()).rgb(), media.rgb());
            connections.setSelectedConnection("a");
            QCOMPARE(render(connections).pixelColor(midpoint.toPoint()).rgb(), media.rgb());

            model::PipelineGraph selectedGraph;
            selectedGraph.nodes.emplace_back("accent-node", model::PipelineStepType::videoFilter, model::Json::object(), 80, 80);
            CanvasView selectedCanvas;
            selectedCanvas.resize(480, 360);
            selectedCanvas.setBackgroundMode(mode);
            selectedCanvas.setGraph(selectedGraph);
            selectedCanvas.setSelection({"accent-node"});
            QVERIFY(containsColor(render(selectedCanvas), semantic.accent));

            model::PipelineGraph blockGraph;
            blockGraph.logicBlocks.emplace_back("accent-block", model::LogicBlockType::group, "Block",
                                                std::vector<std::string>{}, model::Json::object(), 80, 80, 300, 220);
            CanvasView blockCanvas;
            blockCanvas.resize(800, 640);
            blockCanvas.setBackgroundMode(mode);
            blockCanvas.setGridVisible(false);
            blockCanvas.setGraph(blockGraph);
            // At 1x an integer-centered antialiased 1 px stroke straddles two pixels.
            // At 2x its outer column contains fully covered dashes and unfilled gaps.
            blockCanvas.setViewport({{}, 2.0});
            const auto blockFrame = render(blockCanvas);
            const auto leftEdge = blockCanvas.worldToViewport({80, 140}).toPoint();
            const auto dashes = blockFrame.copy(leftEdge.x() - 1, leftEdge.y(), 1, 120);
            QVERIFY(containsColor(dashes, semantic.accent));
            QVERIFY(containsColor(dashes, canvas::style::background(mode).page));
            const auto fillPoint = blockCanvas.worldToViewport({200, 180}).toPoint();
            QCOMPARE(blockFrame.pixelColor(fillPoint),
                     blendOver(canvas::style::accentWithAlpha(mode, 10), canvas::style::background(mode).page));
        }
        int varied = 0;
        const auto background = image.pixelColor(20, 20);
        for (int y = 0; y < image.height(); y += 7)
            for (int x = 0; x < image.width(); x += 7) if (image.pixelColor(x, y) != background) ++varied;
        QVERIFY(varied > 500);
        QCOMPARE(view.accessibleName(), QString("节点画布"));
        const auto directory = QDir::currentPath() + "/qt_app/canvas/artifacts";
        QVERIFY(QDir().mkpath(directory));
        QVERIFY(image.save(directory + "/canvas-1440x900.png"));
        // Pixel evidence for 40-unit thin grid and 160-unit major grid.
        const auto thin = image.pixelColor(40, 610);
        const auto major = image.pixelColor(160, 610);
        QCOMPARE(thin, canvas::style::background(theme::Mode::gray).gridMinor);
        QCOMPARE(major, canvas::style::background(theme::Mode::gray).gridMajor);
        QVERIFY(thin != image.pixelColor(41, 610));
        QVERIFY(major != thin);
        // Grid visibility is only a view preference, even with a transformed viewport.
        QVERIFY(view.gridVisible());
        view.setViewport({{13, 17}, 0.75});
        const auto document = graph.toJson();
        const auto viewport = view.viewport();
        const auto selection = view.selection();
        const auto bounds = view.contentBounds();
        const auto visibleWorld = view.visibleWorldRect();
        const auto miniMap = view.miniMapRect();
        // Retint the floating controls without changing the independent grid.
        const auto originalPalette = view.palette();
        auto tinted = originalPalette;
        tinted.setColor(QPalette::AlternateBase, QColor("#e2f2ee"));
        tinted.setColor(QPalette::Link, QColor("#006b5f"));
        const auto before = render(view);
        view.setPalette(tinted);
        const auto after = render(view);
        QVERIFY(before.copy(miniMap.toRect()) != after.copy(miniMap.toRect()));
        QCOMPARE(before.copy(10, 10, 150, 150), after.copy(10, 10, 150, 150));
        view.setPalette(originalPalette);
        const auto node = view.nodeRect("process");
        const auto nodePoint = view.worldToViewport(node.center());
        const auto portPoint = view.worldToViewport(view.portPosition({"start", "data_out", true, false}));
        const auto edgeHit = view.hitConnection(portPoint);
        QVERIFY(!edgeHit.isEmpty());
        QSignalSpy selections(&view, &CanvasView::selectionChanged);
        QSignalSpy viewports(&view, &CanvasView::viewportChanged);
        const auto shown = view.grab().toImage();
        // This rectangle contains only background/grid, away from nodes and the minimap.
        const QRect blank(20, 580, 220, 90);
        const auto shownGrid = shown.copy(blank);
        view.setGridVisible(true);
        QCOMPARE(view.grab().toImage(), shown);
        view.setGridVisible(false);
        QVERIFY(!view.gridVisible());
        const auto hidden = view.grab().toImage();
        const auto hiddenGrid = hidden.copy(blank);
        int gridPixels = 0;
        for (int y = 0; y < hiddenGrid.height(); ++y) {
            for (int x = 0; x < hiddenGrid.width(); ++x) {
                QCOMPARE(hiddenGrid.pixelColor(x, y), QColor(21, 25, 31));
                if (shownGrid.pixel(x, y) != hiddenGrid.pixel(x, y)) ++gridPixels;
            }
        }
        QVERIFY(gridPixels > 100);
        // A node interior must retain its rendering when the grid is hidden.
        const QRect nodeInterior(nodePoint.toPoint() - QPoint(20, 10), QSize(40, 20));
        QCOMPARE(hidden.copy(nodeInterior), shown.copy(nodeInterior));
        view.setGridVisible(false);
        QCOMPARE(view.grab().toImage(), hidden);
        view.setGridVisible(true);
        QVERIFY(view.gridVisible());
        QCOMPARE(view.grab().toImage(), shown);
        QCOMPARE(graph.toJson(), document);
        QCOMPARE(view.selection(), selection);
        QCOMPARE(view.viewport().offset, viewport.offset);
        QCOMPARE(view.zoom(), viewport.scale);
        QCOMPARE(view.visibleWorldRect(), visibleWorld);
        QCOMPARE(view.contentBounds(), bounds);
        QCOMPARE(view.miniMapRect(), miniMap);
        QCOMPARE(view.nodeRect("process"), node);
        QCOMPARE(view.hitNode(nodePoint), QString("process"));
        QVERIFY(view.hitPort(portPoint).has_value());
        QCOMPARE(view.hitConnection(portPoint), edgeHit);
        QCOMPARE(selections.size(), 0);
        QCOMPARE(viewports.size(), 0);
        // Zoom preserves the 40/160 world-space grid spacing.
        view.setGridVisible(true);
        for (double scale : {0.3, 0.75, 2.0}) {
            view.setViewport({{13, 17}, scale});
            const auto zoomed = view.grab().toImage();
            const int minorX = qRound(13 + scale * 40 * 3);
            const int majorX = qRound(13 + scale * 160);
            QCOMPARE(zoomed.pixelColor(minorX, 580), thin);
            QCOMPARE(zoomed.pixelColor(majorX, 580), major);
        }
        // A large finite pan must not expand grid iteration past the viewport.
        view.setViewport({{1.0e12, -1.0e12}, 1.0});
        QImage pannedFrame(view.size(), QImage::Format_ARGB32_Premultiplied);
        view.render(&pannedFrame);
        QCOMPARE(view.zoom(), 1.0);
        QCOMPARE(CanvasView::gridStep, 40.0);
        QCOMPARE(CanvasView::majorGridStep, 160.0);
        model::PipelineGraph large;
        for (int i = 0; i < 500; ++i)
            large.nodes.emplace_back(std::to_string(i), model::PipelineStepType::videoFilter, model::Json::object(), (i % 50) * 300, (i / 50) * 150);
        for (int i = 0; i < 800; ++i)
            large.connections.emplace_back("e" + std::to_string(i), std::to_string(i % 500), std::to_string((i * 13 + 1) % 500), i % 3 ? "data" : "control");
        view.setGraph(large);
        view.setViewport({{}, 1});
        QImage frame(1440, 900, QImage::Format_ARGB32_Premultiplied);
        // Warm up Qt font/raster caches, then measure actual complete paint frames.
        view.render(&frame);
        double worst = 0;
        for (int i = 0; i < 5; ++i) {
            QElapsedTimer timer;
            timer.start();
            view.render(&frame);
            const double ms = timer.nsecsElapsed() / 1000000.0;
            worst = std::max(worst, ms);
            qInfo("canvas_frame nodes=500 edges=800 frame=%d ms=%.3f", i + 1, ms);
        }
        QVERIFY2(worst < 100, qPrintable(QString("slowest frame: %1 ms").arg(worst)));
    }
};
QTEST_MAIN(CanvasTests)
#include "canvas_tests.moc"
