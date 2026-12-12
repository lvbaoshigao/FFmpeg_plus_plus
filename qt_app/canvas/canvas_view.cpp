#include "canvas_view.h"

#include <QFocusEvent>
#include <QFontMetricsF>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPathStroker>
#include <QWheelEvent>
#include <algorithm>
#include <cmath>

namespace ffmpegpp::canvas {
namespace {
QString text(const std::string& value) { return QString::fromStdString(value); }
bool collapsed(const model::Json& params) {
    const auto it = params.find("collapsed");
    return it != params.end() && it->is_boolean() && it->get<bool>();
}
QStaticText cachedText(const QString& value, const QFont& font, double width) {
    QStaticText result(QFontMetricsF(font).elidedText(value, Qt::ElideRight, width));
    result.setTextFormat(Qt::PlainText);
    result.prepare(QTransform(), font);
    return result;
}
bool finite(QPointF p) { return std::isfinite(p.x()) && std::isfinite(p.y()); }
}

MiniMapProjection::MiniMapProjection(QRectF content, QRectF target) {
    content = content.normalized();
    const double w = std::max(1.0, content.width());
    const double h = std::max(1.0, content.height());
    const auto inner = target.adjusted(8, 8, -8, -8);
    scale_ = std::min(std::max(1.0, inner.width()) / w,
                      std::max(1.0, inner.height()) / h);
    offset_ = inner.center() - content.center() * scale_;
}
QPointF MiniMapProjection::toMini(QPointF world) const { return world * scale_ + offset_; }
QPointF MiniMapProjection::toWorld(QPointF mini) const { return (mini - offset_) / scale_; }
QRectF MiniMapProjection::toMini(QRectF world) const {
    return {toMini(world.topLeft()), toMini(world.bottomRight())};
}

CanvasView::CanvasView(QWidget* parent) : QWidget(parent) {
    setObjectName(QStringLiteral("canvasView"));
    setFocusPolicy(Qt::StrongFocus);
    setMouseTracking(true);
    setAcceptDrops(true);
    setAttribute(Qt::WA_OpaquePaintEvent);
    setMinimumSize(240, 180);
    titleFont_ = font();
    titleFont_.setPointSizeF(10);
    titleFont_.setWeight(QFont::DemiBold);
    badgeFont_ = font();
    badgeFont_.setPointSizeF(8);
    qRegisterMetaType<PortHit>();
}

void CanvasView::setGraph(const model::PipelineGraph* graph) {
    if (graph) setGraph(*graph);
    else setGraph(model::PipelineGraph{});
}
void CanvasView::setGraph(const model::PipelineGraph& graph) {
    // Geometry/text/path allocation happens at document changes, never in paint.
    nodes_.clear(); blocks_.clear(); edges_.clear(); nodeIndices_.clear();
    nodes_.reserve(graph.nodes.size());
    blocks_.reserve(graph.logicBlocks.size());
    edges_.reserve(graph.connections.size());
    QSet<QString> hidden;
    for (const auto& source : graph.logicBlocks) {
        Block block;
        block.id = text(source.id);
        block.collapsed = collapsed(source.params);
        for (const auto& id : source.childNodeIds) block.children.insert(text(id));
        if (block.collapsed) hidden.unite(block.children);
        const double width = std::max(80.0, source.width);
        block.rect = QRectF(source.x, source.y,
                            block.collapsed ? std::min(280.0, width) : width,
                            block.collapsed ? 30.0 : std::max(30.0, source.height));
        const auto name = source.name.empty() ? text(model::logicBlockTypeName(source.type)) : text(source.name);
        block.title = cachedText((block.collapsed ? QStringLiteral("▸ ") : QStringLiteral("▾ ")) + name,
                                 titleFont_, block.rect.width() - 20);
        blocks_.push_back(std::move(block));
    }
    for (const auto& source : graph.nodes) {
        if (!std::isfinite(source.x) || !std::isfinite(source.y)) continue;
        Node node;
        node.id = text(source.id);
        node.gate = source.isGate();
        node.hidden = hidden.contains(node.id);
        const bool narrow = source.type == model::PipelineStepType::start || source.type == model::PipelineStepType::output;
        const double bodyWidth = node.gate ? 64 : narrow ? 150 : 200;
        node.rect = {source.x, source.y, bodyWidth + 36, node.gate ? 64.0 : 68.0};
        QString label;
        if (node.gate) label = text(source.gateType.value_or("?"));
        else if (const auto* descriptor = model::NodeCatalog::find(source.type)) label = text(descriptor->label);
        else label = QStringLiteral("未知节点");
        const auto customName = source.params.find("node_name");
        if (customName != source.params.end() && customName->is_string() && !customName->get<std::string>().empty()) label = text(customName->get<std::string>());
        node.title = cachedText(label, titleFont_, bodyWidth - 16);
        const auto media = source.outputType();
        QString badge = node.gate ? QStringLiteral("逻辑") : media == model::MediaType::audio ? QStringLiteral("音频") :
                        media == model::MediaType::image ? QStringLiteral("图片") : media == model::MediaType::video ? QStringLiteral("视频") : QStringLiteral("媒体");
        node.badge = cachedText(badge, badgeFont_, bodyWidth - 16);
        const auto fallbackColor = node.gate ? QColor(178, 144, 230) : media == model::MediaType::audio ? QColor(84, 193, 166) :
                                   media == model::MediaType::image ? QColor(229, 177, 97) : QColor(102, 165, 237);
        node.color = fallbackColor;
        const auto customColor = source.params.find("node_color");
        if (customColor != source.params.end() && customColor->is_string()) {
            const auto candidate = QString::fromStdString(customColor->get<std::string>()).trimmed();
            if (!candidate.isEmpty() && QColor::isValidColor(candidate)) node.color = QColor(candidate);
        }
        const auto add = [&](QString port, bool output, bool control, double y, int index = 0) {
            node.ports.push_back({{node.id, std::move(port), output, control, index},
                                  {output ? node.rect.width() - 9 : 9, y}});
        };
        if (node.gate) {
            const auto gate = model::logicGateFromName(source.gateType.value_or(""));
            const int count = gate ? model::logicGateInputCount(*gate) : 0;
            for (int i = 0; i < count; ++i) add(QStringLiteral("in%1").arg(i), false, true, 64.0 * (i + 1) / (count + 1), i);
            if (source.hasGateOutput()) add(QStringLiteral("ctrl_out"), true, true, 32);
        } else {
            if (source.hasInput()) add(QStringLiteral("data_in"), false, false, 23);
            if (source.hasOutput()) add(QStringLiteral("data_out"), true, false, 23);
            if (source.hasControlInput()) add(QStringLiteral("ctrl_in"), false, true, 45);
            if (source.hasControlOutput()) add(QStringLiteral("ctrl_out"), true, true, 45);
        }
        nodeIndices_.insert(node.id, nodes_.size());
        nodes_.push_back(std::move(node));
    }
    QMap<QString, int> gateInputs;
    for (const auto& source : graph.connections) {
        Edge edge;
        edge.id = text(source.id);
        edge.control = source.kind == "control";
        edge.from = {text(source.fromNodeId), text(source.fromPort.value_or(edge.control ? "ctrl_out" : "data_out")), true, edge.control, 0};
        edge.to = {text(source.toNodeId), text(source.toPort.value_or(edge.control ? "ctrl_in" : "data_in")), false, edge.control, 0};
        const auto* to = findNode(edge.to.nodeId);
        if (to && to->gate && edge.control) {
            int index = source.order.value_or(gateInputs[edge.to.nodeId]++);
            if (source.toPort && source.toPort->starts_with("in")) {
                bool ok = false;
                const int explicitIndex = text(*source.toPort).mid(2).toInt(&ok);
                if (ok) index = explicitIndex;
            }
            edge.to.index = std::clamp(index, 0, 1);
            edge.to.port = QStringLiteral("in%1").arg(edge.to.index);
        }
        edges_.push_back(std::move(edge));
    }
    bounds_ = {};
    for (const auto& node : nodes_) if (nodeVisible(node)) bounds_ = bounds_.united(node.rect);
    for (const auto& block : blocks_) bounds_ = bounds_.united(block.rect);
    if (bounds_.isEmpty()) bounds_ = {0, 0, 1, 1};
    rebuildEdges();
    setSelection(selection_);
    update();
}

const CanvasView::Node* CanvasView::findNode(const QString& id) const {
    const auto it = nodeIndices_.constFind(id);
    return it == nodeIndices_.cend() ? nullptr : &nodes_[it.value()];
}
bool CanvasView::nodeVisible(const Node& node) const { return !node.hidden && (logicVisible_ || !node.gate); }
QPointF CanvasView::nodeDelta(const Node& node) const { return dragging_.contains(node.id) ? dragDelta_ : QPointF{}; }
QPointF CanvasView::blockDelta(const Block& block) const { return block.id == dragBlock_ ? dragDelta_ : QPointF{}; }
void CanvasView::setSelection(QSet<QString> ids) {
    for (auto it = ids.begin(); it != ids.end();) {
        const auto* node = findNode(*it);
        if (!node || !nodeVisible(*node)) it = ids.erase(it); else ++it;
    }
    if (!ids.isEmpty()) setSelectedConnection({});
    if (selection_ == ids) return;
    selection_ = std::move(ids);
    emit selectionChanged(selection_);
    update();
}
void CanvasView::setSelectedConnection(QString id) {
    if (!id.isEmpty() && std::none_of(edges_.cbegin(), edges_.cend(), [&](const Edge& edge) {
            return edge.id == id && !edge.hidden;
        })) id.clear();
    if (selectedConnection_ == id) return;
    selectedConnection_ = std::move(id);
    if (!selectedConnection_.isEmpty()) setSelection({});
    emit selectedConnectionChanged(selectedConnection_);
    update();
}
void CanvasView::setViewport(Viewport viewport) {
    if (!finite(viewport.offset) || !std::isfinite(viewport.scale)) return;
    viewport.scale = std::clamp(viewport.scale, 0.3, 2.0);
    viewport_ = viewport;
    emit viewportChanged(viewport_.scale, viewport_.offset);
    update();
}
QPointF CanvasView::worldToViewport(QPointF p) const { return p * viewport_.scale + viewport_.offset; }
QPointF CanvasView::viewportToWorld(QPointF p) const { return (p - viewport_.offset) / viewport_.scale; }
QRectF CanvasView::visibleWorldRect() const { return {viewportToWorld({0, 0}), viewportToWorld({double(width()), double(height())})}; }
void CanvasView::setZoom(double scale) { zoomAt(scale, QRectF(rect()).center()); }
void CanvasView::zoomAt(double scale, QPointF anchor) {
    if (!std::isfinite(scale) || !finite(anchor)) return;
    scale = std::clamp(scale, 0.3, 2.0);
    setViewport({anchor - viewportToWorld(anchor) * scale, scale});
}
void CanvasView::zoomIn() { setZoom(zoom() * 1.15); }
void CanvasView::zoomOut() { setZoom(zoom() / 1.15); }
void CanvasView::centerOn(QPointF world) { setViewport({QRectF(rect()).center() - world * zoom(), zoom()}); }
void CanvasView::fitToContent() {
    const auto padded = bounds_.adjusted(-48, -48, 48, 48);
    const double availableHeight = std::max(1, height() - (miniMapVisible_ ? 156 : 0));
    const double scale = std::clamp(std::min(std::max(1, width()) / padded.width(), availableHeight / padded.height()), 0.3, 2.0);
    setViewport({QPointF(width() / 2.0, availableHeight / 2.0) - padded.center() * scale, scale});
}
QRectF CanvasView::nodeRect(const QString& id) const {
    const auto* node = findNode(id);
    return node ? node->rect.translated(nodeDelta(*node)) : QRectF{};
}
QPointF CanvasView::portPosition(const PortHit& hit) const {
    const auto* node = findNode(hit.nodeId);
    if (!node) return {};
    for (const auto& port : node->ports)
        if (port.hit.port == hit.port || (port.hit.output == hit.output && port.hit.control == hit.control && port.hit.index == hit.index))
            return node->rect.topLeft() + nodeDelta(*node) + port.local;
    return node->rect.center() + nodeDelta(*node);
}
QString CanvasView::hitNode(QPointF point) const {
    point = viewportToWorld(point);
    for (auto it = nodes_.crbegin(); it != nodes_.crend(); ++it)
        if (nodeVisible(*it) && it->rect.translated(nodeDelta(*it)).contains(point)) return it->id;
    return {};
}
QString CanvasView::hitBlock(QPointF point) const {
    point = viewportToWorld(point);
    for (auto it = blocks_.crbegin(); it != blocks_.crend(); ++it) {
        auto header = it->rect.translated(blockDelta(*it));
        header.setHeight(30);
        if (header.contains(point)) return it->id;
    }
    return {};
}
std::optional<PortHit> CanvasView::hitPort(QPointF point) const {
    // Radius remains at least ten logical screen pixels even at 30% zoom.
    std::optional<PortHit> closest;
    double distance = 100.000001;
    for (auto it = nodes_.crbegin(); it != nodes_.crend(); ++it) {
        if (!nodeVisible(*it)) continue;
        for (const auto& port : it->ports) {
            if (!logicVisible_ && port.hit.control) continue;
            const auto delta = worldToViewport(it->rect.topLeft() + nodeDelta(*it) + port.local) - point;
            const double squared = QPointF::dotProduct(delta, delta);
            if (squared < distance) { closest = port.hit; distance = squared; }
        }
    }
    return closest;
}
QSet<QString> CanvasView::nodesInRect(QRectF area) const {
    QSet<QString> result;
    area = area.normalized();
    for (const auto& node : nodes_) if (nodeVisible(node) && area.intersects(node.rect.translated(nodeDelta(node)))) result.insert(node.id);
    return result;
}
QPainterPath CanvasView::curve(QPointF from, QPointF to) {
    QPainterPath path(from);
    const double bend = (to.x() - from.x()) * 0.4;
    path.cubicTo(from + QPointF(bend, 0), to - QPointF(bend, 0), to);
    return path;
}
void CanvasView::rebuildEdges() {
    for (auto& edge : edges_) {
        const auto* from = findNode(edge.from.nodeId);
        const auto* to = findNode(edge.to.nodeId);
        edge.hidden = !from || !to || !nodeVisible(*from) || !nodeVisible(*to) || (edge.control && !logicVisible_);
        if (!edge.hidden) {
            edge.path = curve(portPosition(edge.from), portPosition(edge.to));
            edge.bounds = edge.path.controlPointRect().adjusted(-8, -8, 8, 8);
        }
    }
    setSelectedConnection(selectedConnection_);
}
QString CanvasView::hitConnection(QPointF point) const {
    const auto world = viewportToWorld(point);
    QPainterPathStroker stroker;
    stroker.setWidth(12 / zoom());
    for (auto it = edges_.crbegin(); it != edges_.crend(); ++it)
        if (!it->hidden && it->bounds.adjusted(-6 / zoom(), -6 / zoom(), 6 / zoom(), 6 / zoom()).contains(world) && stroker.createStroke(it->path).contains(world)) return it->id;
    return {};
}
QRectF CanvasView::miniMapRect() const { return {double(width() - 212), double(height() - 152), 200, 140}; }
MiniMapProjection CanvasView::miniMapProjection() const { return {bounds_.adjusted(-24, -24, 24, 24), miniMapRect()}; }
void CanvasView::setGridVisible(bool visible) {
    if (gridVisible_ == visible) return;
    gridVisible_ = visible;
    update();
}
void CanvasView::setMiniMapVisible(bool visible) { miniMapVisible_ = visible; update(); }
void CanvasView::setLogicVisible(bool visible) {
    logicVisible_ = visible;
    setSelection(selection_);
    rebuildEdges();
    update();
}
void CanvasView::setConnectionFeedback(QString reason) {
    feedback_ = std::move(reason);
    feedbackText_ = cachedText(feedback_, badgeFont_, std::max(100, width() - 48));
    update();
}

} // namespace ffmpegpp::canvas
