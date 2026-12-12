#include "canvas_view.h"
#include <QPainter>
#include <cmath>

namespace ffmpegpp::canvas {
void CanvasView::paintGrid(QPainter& painter) const {
    const auto area = visibleWorldRect();
    painter.setRenderHint(QPainter::Antialiasing, false);
    for (double x = std::floor(area.left() / gridStep) * gridStep; x <= area.right(); x += gridStep) {
        const bool major = std::abs(std::remainder(x, majorGridStep)) < 0.01;
        painter.setPen(QPen(major ? QColor(64, 72, 88) : QColor(43, 50, 63), 0));
        painter.drawLine(QPointF(x, area.top()), QPointF(x, area.bottom()));
    }
    for (double y = std::floor(area.top() / gridStep) * gridStep; y <= area.bottom(); y += gridStep) {
        const bool major = std::abs(std::remainder(y, majorGridStep)) < 0.01;
        painter.setPen(QPen(major ? QColor(64, 72, 88) : QColor(43, 50, 63), 0));
        painter.drawLine(QPointF(area.left(), y), QPointF(area.right(), y));
    }
    painter.setRenderHint(QPainter::Antialiasing);
}
void CanvasView::paintEvent(QPaintEvent*) {
    QPainter painter(this);
    painter.fillRect(rect(), QColor(25, 30, 40));
    painter.translate(viewport_.offset);
    painter.scale(zoom(), zoom());
    painter.setRenderHint(QPainter::Antialiasing);
    if (gridVisible_) paintGrid(painter);
    const auto visible = visibleWorldRect().adjusted(-12, -12, 12, 12);
    for (const auto& block : blocks_) {
        const auto area = block.rect.translated(blockDelta(block));
        if (!visible.intersects(area)) continue;
        painter.setPen(QPen(QColor(179, 139, 213), 1, Qt::DashLine));
        painter.setBrush(QColor(118, 84, 147, 20));
        painter.drawRoundedRect(area, 8, 8);
        painter.fillRect(QRectF(area.topLeft(), QSizeF(area.width(), 30)), QColor(57, 45, 73));
        painter.setPen(QColor(221, 200, 237));
        painter.setFont(titleFont_);
        painter.drawStaticText(area.topLeft() + QPointF(10, 6), block.title);
    }
    for (const auto& edge : edges_) {
        if (edge.hidden || !visible.intersects(edge.bounds)) continue;
        const bool selected = edge.id == selectedConnection_;
        const auto color = selected ? QColor(225, 239, 255) :
                           edge.control ? QColor(187, 152, 224) : QColor(117, 175, 237);
        painter.setPen(QPen(color, selected ? 3 : 2, edge.control ? Qt::DashLine : Qt::SolidLine));
        painter.setBrush(Qt::NoBrush);
        painter.drawPath(edge.path);
    }
    for (const auto& node : nodes_) {
        if (!nodeVisible(node)) continue;
        const auto area = node.rect.translated(nodeDelta(node));
        if (!visible.intersects(area)) continue;
        const auto body = area.adjusted(18, 0, -18, 0);
        const bool selected = selection_.contains(node.id);
        painter.setPen(QPen(selected ? QColor(126, 186, 255) : QColor(79, 91, 111), selected ? 2.0 : 1.0));
        painter.setBrush(QColor(37, 45, 59));
        painter.drawRoundedRect(body, 8, 8);
        painter.setPen(Qt::NoPen);
        painter.setBrush(node.color);
        painter.drawRoundedRect(QRectF(body.left() + 1, body.top() + 9, 3, body.height() - 18), 1.5, 1.5);
        painter.setFont(titleFont_);
        painter.setPen(QColor(235, 240, 248));
        painter.drawStaticText(body.topLeft() + QPointF(10, node.gate ? 10 : 12), node.title);
        painter.setFont(badgeFont_);
        painter.setPen(node.color);
        painter.drawStaticText(body.topLeft() + QPointF(10, node.gate ? 39 : 41), node.badge);
        for (const auto& port : node.ports) {
            if (port.hit.control && !logicVisible_) continue;
            painter.setPen(QPen(QColor(25, 30, 40), 2));
            painter.setBrush(port.hit.control ? QColor(186, 148, 227) : node.color);
            painter.drawEllipse(area.topLeft() + port.local, 6, 6);
        }
    }
    if (gesture_ == Gesture::wire) {
        painter.setBrush(Qt::NoBrush);
        painter.setPen(QPen(feedback_.isEmpty() ? QColor(215, 228, 247) : QColor(240, 138, 130), 2, Qt::DashLine));
        painter.drawPath(wirePath_);
    }
    if (gesture_ == Gesture::box) {
        painter.setPen(QPen(QColor(124, 183, 255), 1 / zoom()));
        painter.setBrush(QColor(91, 158, 240, 35));
        painter.drawRect(boxRect_);
    }
    painter.resetTransform();
    if (miniMapVisible_) paintMiniMap(painter);
    if (!feedback_.isEmpty()) {
        painter.setPen(Qt::NoPen);
        painter.setBrush(QColor(64, 38, 42));
        painter.drawRoundedRect(QRectF(16, 16, feedbackText_.size().width() + 24, 32), 6, 6);
        painter.setFont(badgeFont_);
        painter.setPen(QColor(255, 192, 185));
        painter.drawStaticText(QPointF(28, 24), feedbackText_);
    }
}
void CanvasView::paintMiniMap(QPainter& painter) const {
    const auto area = miniMapRect();
    const auto projection = miniMapProjection();
    painter.save();
    painter.setPen(QPen(QColor(94, 109, 132), 1));
    painter.setBrush(QColor(28, 34, 45, 245));
    painter.drawRoundedRect(area, 6, 6);
    painter.setClipRect(area.adjusted(1, 1, -1, -1));
    for (const auto& block : blocks_) {
        painter.setPen(QColor(176, 137, 210));
        painter.setBrush(Qt::NoBrush);
        painter.drawRect(projection.toMini(block.rect.translated(blockDelta(block))));
    }
    painter.setPen(Qt::NoPen);
    for (const auto& node : nodes_) {
        if (!nodeVisible(node)) continue;
        painter.setBrush(selection_.contains(node.id) ? QColor(225, 239, 255) : node.color);
        painter.drawRect(projection.toMini(node.rect.translated(nodeDelta(node))));
    }
    painter.setPen(QPen(QColor(166, 204, 255), 1));
    painter.setBrush(QColor(126, 182, 253, 30));
    painter.drawRect(projection.toMini(visibleWorldRect()));
    painter.restore();
}
} // namespace ffmpegpp::canvas
