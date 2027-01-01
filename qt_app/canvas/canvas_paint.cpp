#include "canvas_view.h"
#include "canvas_style.h"
#include "icons.h"
#include <QPainter>
#include <QPaintEvent>
#include <algorithm>
#include <array>
#include <cmath>

namespace ffmpegpp::canvas {
namespace {
// A 14-unit glyph makes the media type legible without relying on port colour.
// Draw directly in world coordinates so lines stay sharp at fractional zoom.
void paintMediaGlyph(QPainter& painter, QPointF origin, std::optional<model::MediaType> type, QColor color) {
    painter.save();
    painter.translate(origin);
    painter.setPen(QPen(color, 1.35, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    painter.setBrush(Qt::NoBrush);
    if (type == model::MediaType::video) {
        painter.drawRoundedRect(QRectF(0.75, 2, 12.5, 10), 2, 2);
        const QPointF play[] = {{5.5, 4.5}, {9.5, 7}, {5.5, 9.5}};
        painter.setPen(Qt::NoPen);
        painter.setBrush(color);
        painter.drawPolygon(play, 3);
    } else if (type == model::MediaType::audio) {
        const QLineF bars[] = {{1, 6, 1, 8}, {4, 3, 4, 11}, {7, 1, 7, 13}, {10, 4, 10, 10}, {13, 6, 13, 8}};
        painter.drawLines(bars, 5);
    } else if (type == model::MediaType::image) {
        painter.drawRoundedRect(QRectF(0.75, 1.5, 12.5, 11), 2, 2);
        painter.drawPoint(QPointF(4, 4.5));
        const QPointF peaks[] = {{1, 10.5}, {4.5, 7.5}, {6.5, 9}, {10, 5.5}, {13, 8.5}};
        painter.drawPolyline(peaks, 5);
    } else {
        painter.drawRoundedRect(QRectF(1, 4.5, 12, 8), 2, 2);
        painter.drawLine(QPointF(3, 1.5), QPointF(11, 1.5));
    }
    painter.restore();
}
} // namespace

void CanvasView::paintGrid(QPainter& painter, QRectF dirty) const {
    painter.save();
    painter.resetTransform();
    const bool dots = gridStyle_ == GridStyle::dots;
    painter.setRenderHint(QPainter::Antialiasing, dots);
    const auto& bg = style::background(backgroundMode_);
    dirty.adjust(-2, -2, 2, 2);
    // Screen-space remainders keep the work bounded by viewport size even after
    // very large pans, where adding gridStep to a world double can stop advancing.
    // Fixed batches avoid per-frame heap allocation and per-line pen changes.
    const auto layer = [&](double worldStep, const QColor& color) {
        const double step = worldStep * zoom();
        const auto first = [step](double offset, double edge) {
            const double origin = std::fmod(offset, step);
            return origin + std::ceil((edge - origin) / step) * step;
        };
        const double left = first(viewport_.offset.x(), dirty.left());
        const double top = first(viewport_.offset.y(), dirty.top());
        if (dots) {
            // Dots occupy less area than lines. Use a stronger tint, with a
            // fixed screen diameter so zoom never turns them into blocks.
            const bool major = worldStep == majorGridStep;
            auto tint = bg.secondary;
            tint.setAlpha(major ? 115 : 70);
            painter.setPen(QPen(tint, major ? 3.6 : 2.4, Qt::SolidLine, Qt::RoundCap));
            std::array<QPointF, 256> points;
            int count = 0;
            for (double y = top; y <= dirty.bottom(); y += step) {
                for (double x = left; x <= dirty.right(); x += step) {
                    points[static_cast<std::size_t>(count++)] = {x, y};
                    if (count == static_cast<int>(points.size())) {
                        painter.drawPoints(points.data(), count);
                        count = 0;
                    }
                }
            }
            if (count) painter.drawPoints(points.data(), count);
            return;
        }
        std::array<QLineF, 256> lines;
        int count = 0;
        const auto append = [&](QLineF line) {
            lines[static_cast<std::size_t>(count++)] = line;
            if (count == static_cast<int>(lines.size())) {
                painter.drawLines(lines.data(), count);
                count = 0;
            }
        };
        painter.setPen(QPen(color, 0));
        for (double x = left; x <= dirty.right(); x += step)
            append({QPointF(x, dirty.top()), QPointF(x, dirty.bottom())});
        for (double y = top; y <= dirty.bottom(); y += step)
            append({QPointF(dirty.left(), y), QPointF(dirty.right(), y)});
        if (count) painter.drawLines(lines.data(), count);
    };
    layer(gridStep, bg.gridMinor);
    layer(majorGridStep, bg.gridMajor);
    painter.restore();
}
void CanvasView::paintEvent(QPaintEvent* event) {
    QPainter painter(this);
    const auto& bg = style::background(backgroundMode_);
    painter.fillRect(event->rect(), bg.page);
    painter.translate(viewport_.offset);
    painter.scale(zoom(), zoom());
    painter.setRenderHint(QPainter::Antialiasing);
    const auto dirty = QRectF(event->rect());
    if (gridVisible_) paintGrid(painter, dirty);
    const auto margin = 12 / zoom();
    const auto visible = QRectF(viewportToWorld(dirty.topLeft()), viewportToWorld(dirty.bottomRight()))
                             .adjusted(-margin, -margin, margin, margin);
    for (const auto& block : blocks_) {
        const auto area = block.rect.translated(blockDelta(block));
        if (!visible.intersects(area)) continue;
        painter.setPen(QPen(style::logicAccent(backgroundMode_), 1, Qt::DashLine));
        painter.setBrush(style::accentWithAlpha(backgroundMode_, 10));
        painter.drawRoundedRect(area, 8, 8);
        // Clip the header fill so it respects the same rounded outer corners.
        painter.save();
        painter.setClipRect(QRectF(area.topLeft(), QSizeF(area.width(), 30)));
        painter.setPen(Qt::NoPen);
        painter.setBrush(style::raised);
        painter.drawRoundedRect(area.adjusted(1, 1, -1, -1), 7, 7);
        painter.restore();
        painter.setPen(style::foreground);
        painter.setFont(titleFont_);
        painter.drawStaticText(area.topLeft() + QPointF(10, 6), block.title);
    }
    // A narrow gap at crossings separates the upper cable from the lower one.
    // Keep the media colour and control dashes visible inside the selection.
    const auto cableWidth = (std::max)(2.0, 1.25 / zoom());
    // On dense graphs, avoid a second stroke for every edge. The selected
    // cable always gets the separating gap, even at overview zoom.
    const bool showGaps = zoom() >= 0.6 && edges_.size() <= 128;
    const QPen gap(bg.page, cableWidth + 2 / zoom());
    const QPen highlight(style::accent(backgroundMode_), cableWidth + 5 / zoom());
    // Flat ends keep control dashes separate at low zoom without stroking
    // a rounded join at every dash along very long control paths.
    const QPen control(style::onCanvas(style::controlPort, backgroundMode_), cableWidth, Qt::DashLine, Qt::FlatCap);
    painter.setBrush(Qt::NoBrush);
    for (const auto& edge : edges_) {
        if (edge.hidden || !visible.intersects(edge.bounds)) continue;
        const bool selected = edge.id == selectedConnection_;
        if (selected) {
            painter.setPen(highlight);
            painter.drawPath(edge.path);
        }
        if (selected || showGaps) {
            painter.setPen(gap);
            painter.drawPath(edge.path);
        }
        painter.setPen(edge.control ? control : QPen(style::onCanvas(edge.color, backgroundMode_), cableWidth));
        painter.drawPath(edge.path);
    }
    for (const auto& node : nodes_) {
        if (!nodeVisible(node)) continue;
        const auto area = node.rect.translated(nodeDelta(node));
        if (!visible.intersects(area)) continue;
        const auto body = area.adjusted(18, 0, -18, 0);
        const bool selected = selection_.contains(node.id);
        if (selected) {
            painter.setPen(QPen(style::accentWithAlpha(backgroundMode_, 45), 6 / zoom()));
            painter.setBrush(Qt::NoBrush);
            painter.drawRoundedRect(body, 8, 8);
        }
        painter.setPen(QPen(selected ? style::accent(backgroundMode_) : style::outline,
                            selected ? (std::max)(2.0, 2 / zoom()) : 1.0));
        painter.setBrush(selected ? style::raised : style::surface);
        painter.drawRoundedRect(body, 8, 8);
        painter.setPen(Qt::NoPen);
        painter.setBrush(node.color);
        painter.drawRoundedRect(QRectF(body.left() + 3, body.top() + 9, 2.5, body.height() - 18), 1.25, 1.25);
        // Dense overview graphs keep their cards and ports without tiny labels.
        // Small graphs retain a screen-sized title within each card.
        if (zoom() >= 0.6) {
            painter.setPen(style::foreground);
            if (node.gate && node.gateType) {
                paintGateSymbol(painter, node, QRectF(body.left() + 10, body.top() + 4, body.width() - 20, 38));
                painter.setFont(badgeFont_);
                painter.drawStaticText(body.topLeft() + QPointF((body.width() - node.title.size().width()) / 2,
                                                               50 - node.title.size().height() / 2), node.title);
            } else {
                painter.setFont(node.gate ? badgeFont_ : titleFont_);
                painter.drawStaticText(body.topLeft() + QPointF(12, 22 - node.title.size().height() / 2), node.title);
                auto badgeCenter = body.topLeft() + QPointF(12, node.gate ? 44 : 47);
                if (!node.gate) {
                    paintMediaGlyph(painter, badgeCenter - QPointF(0, 7), node.media, node.mediaColor);
                    badgeCenter.rx() += 18;
                }
                painter.setFont(badgeFont_);
                painter.setPen(node.mediaColor);
                painter.drawStaticText(badgeCenter - QPointF(0, node.badge.size().height() / 2), node.badge);
            }
        } else if (node.overviewTitle) {
            const QRectF card(worldToViewport(body.topLeft()), worldToViewport(body.bottomRight()));
            const auto& title = *node.overviewTitle;
            painter.save();
            painter.resetTransform();
            painter.setClipRect(card.adjusted(4, 1, -2, -1));
            painter.setFont(overviewFont_);
            painter.setPen(style::foreground);
            painter.drawStaticText(card.center() + QPointF(1, 0) - QPointF(title.size().width(), title.size().height()) / 2, title);
            painter.restore();
        }
        for (const auto& port : node.ports) {
            if (port.hit.control && !logicVisible_) continue;
            const auto center = area.topLeft() + port.local;
            painter.setPen(QPen(bg.page, 2));
            painter.setBrush(style::onCanvas(port.color, backgroundMode_));
            // Control ports also differ by shape, so colour is not the sole cue.
            if (port.hit.control)
                painter.drawRoundedRect(QRectF(center - QPointF(6, 6), QSizeF(12, 12)), 2, 2);
            else
                painter.drawEllipse(center, 6, 6);
        }
    }
    if (gesture_ == Gesture::wire) {
        painter.setBrush(Qt::NoBrush);
        painter.setPen(QPen(feedback_.isEmpty() ? theme::semanticColors(backgroundMode_).focus
                                                : style::onCanvas(style::controlPort, backgroundMode_),
                            cableWidth, Qt::DashLine, Qt::RoundCap));
        painter.drawPath(wirePath_);
    }
    if (gesture_ == Gesture::box) {
        painter.setPen(QPen(style::accent(backgroundMode_), 1 / zoom()));
        painter.setBrush(style::accentWithAlpha(backgroundMode_, 35));
        painter.drawRect(boxRect_);
    }
    painter.resetTransform();
    if (nodes_.empty() && blocks_.empty()) paintEmptyState(painter);
    if (miniMapVisible_ && dirty.intersects(miniMapRect().adjusted(-2, -2, 2, 2))) paintMiniMap(painter);
    if (!feedback_.isEmpty()) {
        painter.setPen(QPen(style::controlPort, 1));
        painter.setBrush(QColor(52, 34, 37));
        painter.drawRoundedRect(QRectF(16, 16, feedbackText_.size().width() + 24, 32), 6, 6);
        painter.setFont(badgeFont_);
        painter.setPen(QColor(255, 192, 185));
        painter.drawStaticText(QPointF(28, 24), feedbackText_);
    }
    if (revealEdges_) {
        // Keep restore handles in viewport coordinates while the graph pans.
        // Their entire 18-pixel edge strip remains clickable.
        auto handle = bg.text;
        handle.setAlpha(145);
        painter.setPen(Qt::NoPen);
        painter.setBrush(handle);
        const double centerX = width() / 2.0;
        const double centerY = height() / 2.0;
        if (revealEdges_.testFlag(Qt::TopEdge))
            painter.drawRoundedRect(QRectF(centerX - 18, 6, 36, 4), 2, 2);
        if (revealEdges_.testFlag(Qt::BottomEdge))
            painter.drawRoundedRect(QRectF(centerX - 18, height() - 10, 36, 4), 2, 2);
        if (revealEdges_.testFlag(Qt::LeftEdge))
            painter.drawRoundedRect(QRectF(6, centerY - 18, 4, 36), 2, 2);
        if (revealEdges_.testFlag(Qt::RightEdge))
            painter.drawRoundedRect(QRectF(width() - 10, centerY - 18, 4, 36), 2, 2);
    }
}
void CanvasView::paintGateSymbol(QPainter& painter, const Node& node, QRectF area) const {
    if (!node.gateType || area.width() < 8 || area.height() < 8) return;
    using Gate = model::LogicGateType;
    const auto gate = *node.gateType;
    if (gateStandard_ == GateStandard::ansi && theme::drawLogicGate(painter,
        QString::fromStdString(model::logicGateName(gate)), area, node.mediaColor)) return;
    painter.save();
    painter.setPen(QPen(node.mediaColor, 1.4, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    painter.setBrush(Qt::NoBrush);
    auto font = badgeFont_;
    font.setWeight(QFont::Bold);
    painter.setFont(font);
    const auto label = [&](const QString& value, QRectF bounds) {
        painter.drawText(bounds, Qt::AlignCenter, value);
    };
    if (gate == Gate::const1 || gate == Gate::const0 || gate == Gate::random ||
        gate == Gate::filenameMatch || gate == Gate::extensionMatch) {
        label(gate == Gate::const1 ? QStringLiteral("1") : gate == Gate::const0 ? QStringLiteral("0") :
              gate == Gate::random ? QStringLiteral("%") : gate == Gate::filenameMatch ? QStringLiteral("A*") : QStringLiteral("END"), area);
        painter.restore();
        return;
    }
    if (gate == Gate::timeTrigger) {
        const auto center = area.center();
        const double radius = (std::min)(area.width(), area.height()) * 0.35;
        painter.drawEllipse(center, radius, radius);
        for (int tick=0; tick<12; ++tick) {
            const double angle = tick * 3.141592653589793 / 6.;
            const double inner = radius * (tick % 3 == 0 ? .70 : .80);
            painter.drawLine(center + QPointF(std::sin(angle)*inner, -std::cos(angle)*inner),
                center + QPointF(std::sin(angle)*radius*.92, -std::cos(angle)*radius*.92));
        }
        painter.drawLine(center, center - QPointF(0, radius * 0.55));
        painter.drawLine(center, center + QPointF(radius * 0.55, 0));
        painter.restore();
        return;
    }
    // IEC "=" already denotes equivalence. Only the ANSI XOR shape needs an XNOR bubble.
    const bool negated = gate == Gate::nand_ || gate == Gate::nor_ || gate == Gate::not_ ||
                         (gate == Gate::xnor_ && gateStandard_ == GateStandard::ansi);
    const double bubble = (std::min)(area.width(), area.height()) * 0.078;
    const double left = area.left() + area.width() * 0.12;
    const double right = area.right() - area.width() * 0.12 - (negated ? bubble * 2 + 1 : 0);
    const double top = area.top() + area.height() * 0.18;
    const double bottom = area.bottom() - area.height() * 0.18;
    const double centerY = area.center().y();
    double outputX = right;
    if (gateStandard_ == GateStandard::iec) {
        const QRectF body(QPointF(left, top), QPointF(right, bottom));
        painter.drawRect(body);
        const auto symbol = gate == Gate::and_ || gate == Gate::nand_ ? QStringLiteral("&") :
                            gate == Gate::or_ || gate == Gate::nor_ ? QStringLiteral("≥1") :
                            gate == Gate::xor_ ? QStringLiteral("=1") : gate == Gate::xnor_ ? QStringLiteral("=") : QStringLiteral("1");
        label(symbol, body);
    } else {
        QPainterPath path;
        if (gate == Gate::and_ || gate == Gate::nand_) {
            const double half = (bottom - top) / 2;
            outputX = left + half;
            path.moveTo(left, top);
            path.arcTo(QRectF(left - half, top, half * 2, half * 2), 90, -180);
            path.closeSubpath();
        } else if (gate == Gate::not_) {
            path.moveTo(left, top);
            path.lineTo(left, bottom);
            path.lineTo(right, centerY);
            path.closeSubpath();
        } else {
            const bool exclusive = gate == Gate::xor_ || gate == Gate::xnor_;
            const double bodyLeft = left + (exclusive ? area.width() * 0.10 : 0);
            const double half = (bottom - top) / 2;
            const double middleX = (bodyLeft + right) / 2;
            path.moveTo(bodyLeft, top);
            path.quadTo(bodyLeft + half * 0.6, centerY, bodyLeft, bottom);
            path.quadTo(middleX, bottom + half * 0.30, right, centerY);
            path.quadTo(middleX, top - half * 0.30, bodyLeft, top);
            path.closeSubpath();
            if (exclusive) {
                QPainterPath arc;
                arc.moveTo(left, top);
                arc.quadTo(left - area.width() * 0.09, centerY, left, bottom);
                painter.drawPath(arc);
            }
        }
        painter.drawPath(path);
    }
    if (negated) painter.drawEllipse(QPointF(outputX + bubble + 1, centerY), bubble, bubble);
    painter.restore();
}
void CanvasView::paintEmptyState(QPainter& painter) const {
    painter.save();
    const double availableHeight = miniMapVisible_ ? (std::max)(28.0, miniMapRect().top() - 12) : height();
    const QPointF center(width() / 2.0, availableHeight / 2);
    const auto centered = [&](const QStaticText& text, double y) {
        painter.drawStaticText(QPointF(center.x() - text.size().width() / 2, y), text);
    };
    // On short canvases preserve the first action above the minimap.
    painter.setFont(emptyTitleFont_);
    const auto& bg = style::background(backgroundMode_);
    painter.setPen(bg.text);
    if (availableHeight < 180) {
        centered(emptyTitle_, (std::max)(0.0, center.y() - emptyTitle_.size().height() / 2));
        painter.restore();
        return;
    }
    const QRectF icon(center + QPointF(-22, -84), QSizeF(44, 44));
    painter.setPen(Qt::NoPen);
    painter.setBrush(palette().alternateBase());
    painter.drawRoundedRect(icon, 15, 15);
    painter.setPen(QPen(palette().color(QPalette::Link), 1.5, Qt::SolidLine, Qt::RoundCap));
    painter.drawRoundedRect(icon.adjusted(12, 13, -12, -13), 3, 3);
    painter.drawLine(icon.topLeft() + QPointF(8, 22), icon.topLeft() + QPointF(12, 22));
    painter.drawLine(icon.topRight() + QPointF(-12, 22), icon.topRight() + QPointF(-8, 22));
    painter.setPen(bg.text);
    centered(emptyTitle_, center.y() - 22);
    painter.setFont(titleFont_);
    painter.setPen(bg.secondary);
    if (width() >= 400) centered(emptyBody_, center.y() + 12);
    painter.setFont(badgeFont_);
    centered(emptyHint_, center.y() + (width() >= 400 ? 44 : 14));
    painter.restore();
}
void CanvasView::paintMiniMap(QPainter& painter) const {
    const auto area = miniMapRect();
    const auto projection = miniMapProjection();
    // The grid and media ports have independent contrast requirements. The
    // floating navigator belongs to the workspace and uses its live palette.
    const auto colors = palette();
    const auto focus = colors.color(QPalette::Link);
    const bool light = colors.color(QPalette::AlternateBase).lightnessF() > .5;
    painter.save();
    QPainterPath surface;
    surface.addRoundedRect(area, 16, 16);
    painter.fillPath(surface, colors.alternateBase());
    painter.setClipPath(surface, Qt::IntersectClip);
    for (const auto& block : blocks_) {
        painter.setPen(focus);
        painter.setBrush(Qt::NoBrush);
        painter.drawRect(projection.toMini(block.rect.translated(blockDelta(block))));
    }
    painter.setPen(Qt::NoPen);
    for (const auto& node : nodes_) {
        if (!nodeVisible(node)) continue;
        painter.setBrush(selection_.contains(node.id) ? colors.color(QPalette::Text)
                                                      : light ? node.color.darker(155) : node.color);
        painter.drawRect(projection.toMini(node.rect.translated(nodeDelta(node))));
    }
    painter.setPen(QPen(focus, 1.5));
    auto tint = focus;
    tint.setAlpha(28);
    painter.setBrush(tint);
    painter.drawRect(projection.toMini(visibleWorldRect()));
    painter.restore();
}
} // namespace ffmpegpp::canvas
