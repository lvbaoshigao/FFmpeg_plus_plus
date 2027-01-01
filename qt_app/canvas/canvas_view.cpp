#include "canvas_view.h"
#include "canvas_style.h"

#include <QFocusEvent>
#include <QFontMetricsF>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPathStroker>
#include <QTextLayout>
#include <QWheelEvent>
#include <algorithm>
#include <array>
#include <cmath>
#include <utility>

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
    titleFont_.setPointSizeF(10.5);
    titleFont_.setWeight(QFont::DemiBold);
    overviewFont_ = titleFont_;
    overviewFont_.setPixelSize(12);
    badgeFont_ = font();
    badgeFont_.setPointSizeF(9);
    badgeFont_.setWeight(QFont::Medium);
    emptyTitleFont_ = titleFont_;
    emptyTitleFont_.setPointSizeF(14);
    refreshHints();
    qRegisterMetaType<PortHit>();
}

void CanvasView::setGraph(const model::PipelineGraph* graph) {
    if (graph) setGraph(*graph);
    else setGraph(model::PipelineGraph{});
}
void CanvasView::setGraph(const model::PipelineGraph& graph) {
    // Geometry/text/path allocation happens at document changes, never in paint.
    if (gesture_ != Gesture::none) finishGesture(false);
    const auto reset = [](auto& values, std::size_t size) {
        values.clear();
        if (values.capacity() > 256 && size < values.capacity() / 4) values.shrink_to_fit();
        values.reserve(size);
    };
    reset(nodes_, graph.nodes.size());
    reset(blocks_, graph.logicBlocks.size());
    reset(edges_, graph.connections.size());
    reset(movingEdges_, 0);
    nodeIndices_.clear();
    nodeIndices_.reserve(graph.nodes.size());
    std::array<QHash<QString, QStaticText>, 3> customTitles;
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
        if (node.gate) node.gateType = model::logicGateFromName(source.gateType.value_or(""));
        node.hidden = hidden.contains(node.id);
        const bool narrow = source.type == model::PipelineStepType::start || source.type == model::PipelineStepType::output;
        const auto customName = source.params.find("node_name");
        const auto label = customName != source.params.end() && customName->is_string()
            ? text(customName->get_ref<const std::string&>()) : QString();
        const auto gateTitle = label.isEmpty() ? text(source.gateType.value_or("?")) : label;
        // Keep compact symbols while leaving enough room for every built-in
        // gate identifier and ordinary user labels. Port positions follow this width.
        const double bodyWidth = node.gate ? std::clamp(std::ceil(QFontMetricsF(badgeFont_).horizontalAdvance(gateTitle)) + 24., 64., 240.)
            : narrow ? 150 : 200;
        node.rect = {source.x, source.y, bodyWidth + 36, node.gate ? 64.0 : 68.0};
        if (node.gate || !label.isEmpty()) {
            node.fullTitle = gateTitle;
            auto& cache = customTitles[node.gate ? 0 : narrow ? 1 : 2];
            auto it = cache.find(node.fullTitle);
            if (it == cache.end()) it = cache.insert(node.fullTitle, cachedText(node.fullTitle.simplified(), node.gate ? badgeFont_ : titleFont_, bodyWidth - 24));
            node.title = it.value();
        } else {
            node.titleType = source.type;
        }
        node.media = source.outputType();
        node.mediaColor = node.gate ? style::logic : style::mediaPort(node.media);
        node.color = node.mediaColor;
        const auto inputs = source.inputTypes();
        const auto inputColor = style::mediaPort(inputs.size() == 1 ? std::optional{*inputs.begin()} : std::nullopt);
        const auto customColor = source.params.find("node_color");
        if (customColor != source.params.end() && customColor->is_string()) {
            const auto candidate = QString::fromStdString(customColor->get<std::string>()).trimmed();
            const auto color = QColor::fromString(candidate);
            if (color.isValid()) node.color = color;
        }
        node.ports.reserve(node.gate ? 3 : 4);
        const auto add = [&](QString port, bool output, bool control, double y, int index = 0) {
            node.ports.push_back({{node.id, std::move(port), output, control, index},
                                  {output ? node.rect.width() - 9 : 9, y},
                                  control ? style::controlPort : output ? node.mediaColor : inputColor});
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
    refreshNodeText();
    // Reserve explicit sockets first, so a legacy edge with no order cannot
    // cover a numbered input even when it comes first in the document.
    const auto gateSocket = [](const model::Connection& connection) -> std::optional<int> {
        if (connection.toPort && connection.toPort->starts_with("in")) {
            bool ok = false;
            const auto index = text(*connection.toPort).mid(2).toInt(&ok);
            if (ok) return index;
        }
        return connection.order;
    };
    QMap<QString, QSet<int>> gateInputs;
    for (const auto& source : graph.connections) {
        if (source.kind != "control") continue;
        if (const auto socket = gateSocket(source)) gateInputs[text(source.toNodeId)].insert(*socket);
    }
    for (const auto& source : graph.connections) {
        Edge edge;
        edge.id = text(source.id);
        edge.control = source.kind == "control";
        edge.from = {text(source.fromNodeId), text(source.fromPort.value_or(edge.control ? "ctrl_out" : "data_out")), true, edge.control, 0};
        edge.to = {text(source.toNodeId), text(source.toPort.value_or(edge.control ? "ctrl_in" : "data_in")), false, edge.control, 0};
        const auto* to = findNode(edge.to.nodeId);
        if (to && to->gate && edge.control) {
            auto& occupied = gateInputs[edge.to.nodeId];
            const int index = gateSocket(source).value_or(occupied.contains(0) ? 1 : 0);
            occupied.insert(index);
            edge.to.index = std::clamp(index, 0, 1);
            edge.to.port = QStringLiteral("in%1").arg(edge.to.index);
        }
        edges_.push_back(std::move(edge));
    }
    updateBounds();
    rebuildEdges();
    setSelection(selection_);
    update();
}

void CanvasView::updateBounds() {
    bounds_ = {};
    for (const auto& node : nodes_) if (nodeVisible(node)) bounds_ = bounds_.united(node.rect);
    for (const auto& block : blocks_) bounds_ = bounds_.united(block.rect);
    if (bounds_.isEmpty()) bounds_ = {0, 0, 1, 1};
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
    if (viewport.scale == viewport_.scale && viewport.offset == viewport_.offset) return;
    const bool scaleChanged = viewport.scale != viewport_.scale;
    viewport_ = viewport;
    if (scaleChanged) refreshOverviewTitles();
    emit viewportChanged(viewport_.scale, viewport_.offset);
    update();
}
QPointF CanvasView::worldToViewport(QPointF p) const { return p * viewport_.scale + viewport_.offset; }
QPointF CanvasView::viewportToWorld(QPointF p) const { return (p - viewport_.offset) / viewport_.scale; }
QRectF CanvasView::visibleWorldRect() const { return {viewportToWorld({0, 0}), viewportToWorld({double(width()), double(height())})}; }
void CanvasView::setZoom(double scale) { zoomAt(scale, QRectF(rect()).center()); }
void CanvasView::setRevealEdges(Qt::Edges edges) {
    if (revealEdges_ == edges) return;
    revealEdges_ = edges;
    update();
}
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
    const auto world = viewportToWorld(point);
    const double margin = 10.000001 / zoom();
    for (auto it = nodes_.crbegin(); it != nodes_.crend(); ++it) {
        if (!nodeVisible(*it)) continue;
        // All ports lie inside the node rect. Expand in world units so this
        // broad phase retains the ten-screen-pixel target at every zoom.
        const auto area = it->rect.translated(nodeDelta(*it));
        if (!area.adjusted(-margin, -margin, margin, margin).contains(world)) continue;
        for (const auto& port : it->ports) {
            if (!logicVisible_ && port.hit.control) continue;
            const auto delta = worldToViewport(it->rect.topLeft() + nodeDelta(*it) + port.local) - point;
            const double squared = QPointF::dotProduct(delta, delta);
            if (squared < distance) { closest = port.hit; distance = squared; }
        }
    }
    return closest;
}
QStringList CanvasView::controlSources(const PortHit& input) const {
    QStringList result;
    if (!input.control || input.output) return result;
    for (const auto& edge : edges_)
        if (edge.control && edge.to.nodeId == input.nodeId && edge.to.index == input.index && findNode(edge.from.nodeId))
            result.append(edge.from.nodeId);
    return result;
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
            edge.color = edge.control ? style::controlPort : from->mediaColor;
            updateEdgePath(edge);
        }
    }
    setSelectedConnection(selectedConnection_);
}
void CanvasView::updateEdgePath(Edge& edge) {
    edge.path = curve(portPosition(edge.from), portPosition(edge.to));
    edge.bounds = edge.path.controlPointRect().adjusted(-8, -8, 8, 8);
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
void CanvasView::setBackgroundMode(theme::Mode mode) {
    if (backgroundMode_ == mode) return;
    backgroundMode_ = mode;
    update();
}
void CanvasView::setGridVisible(bool visible) {
    if (gridVisible_ == visible) return;
    gridVisible_ = visible;
    update();
}
void CanvasView::setGridStyle(GridStyle style) {
    if (gridStyle_ == style) return;
    gridStyle_ = style;
    if (gridVisible_) update();
}
void CanvasView::setMiniMapVisible(bool visible) {
    if (miniMapVisible_ == visible) return;
    miniMapVisible_ = visible;
    update();
}
void CanvasView::setLogicVisible(bool visible) {
    if (logicVisible_ == visible) return;
    finishGesture(false);
    logicVisible_ = visible;
    updateBounds();
    setSelection(selection_);
    rebuildEdges();
    emit logicVisibilityChanged(visible);
    update();
}
void CanvasView::setGateStandard(GateStandard standard) {
    if (gateStandard_ == standard) return;
    gateStandard_ = standard;
    update();
}
void CanvasView::setSnapToGrid(bool enabled) {
    if (snapToGrid_ == enabled) return;
    finishGesture(false);
    snapToGrid_ = enabled;
}
void CanvasView::setPanButton(Qt::MouseButton button) {
    if ((button != Qt::LeftButton && button != Qt::RightButton) || panButton_ == button) return;
    finishGesture(false);
    panButton_ = button;
    refreshHints();
    update();
}
void CanvasView::refreshHints() {
    emptyTitle_ = cachedText(tr("将节点拖到这里"), emptyTitleFont_, 420);
    emptyBody_ = cachedText(tr("从节点库拖入节点，连接端口组成处理流程。"), titleFont_, 420);
    setAccessibleName(tr("节点画布"));
    const auto selectionLabel = selectionButton() == Qt::LeftButton ? tr("左键") : tr("右键");
    const auto panLabel = panButton_ == Qt::LeftButton ? tr("左键") : tr("右键");
    setAccessibleDescription(tr("%1选择和连接端口，%2拖动平移；滚轮缩放（30%–200%）。").arg(selectionLabel, panLabel));
    emptyHint_ = cachedText(tr("滚轮缩放 · %1拖动平移").arg(panLabel), badgeFont_, 420);
}
void CanvasView::refreshNodeText() {
    // Only the built-in text depends on the translator. Share each prepared
    // layout across the snapshot, including large graphs of repeated types.
    QHash<model::PipelineStepType, std::pair<QString, QStaticText>> titles;
    QHash<const char*, QStaticText> badges;
    for (auto& node : nodes_) {
        if (node.titleType) {
            auto title = titles.find(*node.titleType);
            if (title == titles.end()) {
                const auto* descriptor = model::NodeCatalog::find(*node.titleType);
                const auto label = descriptor ? tr(descriptor->label.c_str()) : tr("未知节点");
                title = titles.insert(*node.titleType, std::make_pair(label, cachedText(label, titleFont_, node.rect.width() - 60)));
            }
            node.fullTitle = title->first;
            node.title = title->second;
        }
        const char* key = node.gate ? "逻辑" : node.media == model::MediaType::audio ? "音频" :
                          node.media == model::MediaType::image ? "图片" : node.media == model::MediaType::video ? "视频" : "媒体";
        auto badge = badges.find(key);
        // Reserve 18 units for the media glyph and gap on the narrowest card.
        if (badge == badges.end()) badge = badges.insert(key, cachedText(tr(key), badgeFont_, 108));
        node.badge = badge.value();
    }
    refreshOverviewTitles();
}
void CanvasView::refreshOverviewTitles() {
    // Layout only on scale, document or language changes. Panning and dragging
    // reuse the same screen-space text, including at fractional zoom.
    if (zoom() >= 0.6 || nodes_.size() > 24) return;
    const QFontMetricsF metrics(overviewFont_);
    QTextOption wrapping;
    wrapping.setWrapMode(QTextOption::WrapAtWordBoundaryOrAnywhere);
    for (auto& node : nodes_) {
        const auto width = std::floor((node.rect.width() - 36) * zoom()) - 10;
        const auto height = node.rect.height() * zoom() - 2;
        const auto text = node.fullTitle.simplified();
        if (height < 2 * metrics.height() || metrics.horizontalAdvance(text) <= width) {
            node.overviewTitle = cachedText(text, overviewFont_, width);
            continue;
        }
        QTextLayout layout(text, overviewFont_);
        layout.setTextOption(wrapping);
        layout.beginLayout();
        auto line = layout.createLine();
        line.setLineWidth(width);
        layout.endLayout();
        const auto split = line.textLength();
        const auto last = metrics.elidedText(text.mid(split).trimmed(), Qt::ElideRight, width);
        auto& title = node.overviewTitle.emplace(text.left(split).trimmed() + QChar(QChar::LineSeparator) + last);
        title.setTextFormat(Qt::PlainText);
        QTextOption center(Qt::AlignHCenter);
        center.setWrapMode(QTextOption::NoWrap);
        title.setTextOption(center);
        title.setTextWidth(width);
        title.prepare(QTransform(), overviewFont_);
        if (title.size().height() > height) node.overviewTitle = cachedText(text, overviewFont_, width);
    }
}
void CanvasView::changeEvent(QEvent* event) {
    QWidget::changeEvent(event);
    if (event->type() == QEvent::LanguageChange) {
        refreshHints();
        refreshNodeText();
        update();
    }
}
void CanvasView::setConnectionFeedback(QString reason) {
    if (feedback_ == reason) return;
    feedback_ = std::move(reason);
    feedbackText_ = cachedText(feedback_, badgeFont_, std::max(100, width() - 48));
    update();
}

} // namespace ffmpegpp::canvas
