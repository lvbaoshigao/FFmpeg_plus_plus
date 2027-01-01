#include "canvas_view.h"
#include <QFocusEvent>
#include <QDragEnterEvent>
#include <QHelpEvent>
#include <QMimeData>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QNativeGestureEvent>
#include <QToolTip>
#include <QWheelEvent>
#include <cmath>

namespace ffmpegpp::canvas {
namespace {
bool multiSelect(Qt::KeyboardModifiers modifiers) {
    // Qt maps physical Command on macOS and Ctrl on Windows/Linux to this flag.
    return modifiers.testFlag(Qt::ControlModifier);
}
}
bool CanvasView::event(QEvent* event) {
    if (event->type() == QEvent::NativeGesture) {
        auto* gesture = static_cast<QNativeGestureEvent*>(event);
        if (gesture->gestureType() == Qt::ZoomNativeGesture) {
            if (gesture_ != Gesture::none) finishGesture(false);
            zoomAt(zoom() * std::exp(gesture->value()), gesture->position());
            emit zoomGestureUpdated();
            event->accept();
            return true;
        }
    }
    if (event->type() == QEvent::ToolTip && gesture_ == Gesture::none) {
        auto* help = static_cast<QHelpEvent*>(event);
        if (!miniMapVisible_ || !miniMapRect().contains(help->pos())) {
            const auto* node = findNode(hitNode(help->pos()));
            if (node && (zoom() < 0.6 || node->title.text() != node->fullTitle)) {
                const QRectF area(worldToViewport(node->rect.topLeft()), worldToViewport(node->rect.bottomRight()));
                QToolTip::showText(help->globalPos(), QStringLiteral("<span>%1</span>").arg(node->fullTitle.toHtmlEscaped()),
                                   this, area.toAlignedRect());
                return true;
            }
        }
    }
    return QWidget::event(event);
}
void CanvasView::navigateMiniMap(QPointF point) { centerOn(miniMapProjection().toWorld(point)); }
void CanvasView::mousePressEvent(QMouseEvent* event) {
    if (gesture_ != Gesture::none) return;
    if (event->button() == Qt::LeftButton) {
        const auto point = event->position();
        const auto reveal = [&](Qt::Edge edge, bool contains) {
            if (!contains || !revealEdges_.testFlag(edge)) return false;
            emit edgeRevealRequested(edge);
            event->accept();
            return true;
        };
        if (reveal(Qt::TopEdge, point.y() < 18) ||
            reveal(Qt::BottomEdge, point.y() >= height() - 18) ||
            reveal(Qt::LeftEdge, point.x() < 18) ||
            reveal(Qt::RightEdge, point.x() >= width() - 18)) return;
    }
    setFocus(Qt::MouseFocusReason);
    pressView_ = lastView_ = event->position();
    lastGlobal_ = event->globalPosition();
    panStarted_ = false;
    dragDelta_ = {};
    gestureButton_ = event->button();
    if (event->button() == Qt::MiddleButton || event->button() == panButton_ ||
        (event->button() == selectionButton() && event->modifiers().testFlag(Qt::ShiftModifier))) {
        gesture_ = Gesture::pan;
        setCursor(Qt::ClosedHandCursor);
    } else if (event->button() == selectionButton()) {
        if (miniMapVisible_ && miniMapRect().contains(event->position())) {
            gesture_ = Gesture::miniMap;
            navigateMiniMap(event->position());
        } else if (const auto port = hitPort(event->position())) {
            setSelectedConnection({});
            gesture_ = Gesture::wire;
            wireStart_ = port;
            setConnectionFeedback({});
            updateWire(viewportToWorld(event->position()));
            emit portDragStarted(*port);
        } else if (const auto blockId = hitBlock(event->position()); !blockId.isEmpty()) {
            setSelectedConnection({});
            gesture_ = Gesture::block;
            dragBlock_ = blockId;
            for (const auto& block : blocks_) if (block.id == blockId) {
                dragging_ = block.children;
                dragOrigin_ = block.rect.topLeft();
            }
            setSelection({});
        } else if (const auto id = hitNode(event->position()); !id.isEmpty()) {
            setSelectedConnection({});
            auto ids = selection_;
            if (multiSelect(event->modifiers())) {
                if (ids.contains(id)) ids.remove(id); else ids.insert(id);
            } else if (!ids.contains(id)) ids = {id};
            setSelection(ids);
            if (ids.contains(id)) {
                gesture_ = Gesture::nodes;
                dragging_ = selection_;
                dragOrigin_ = nodeRect(id).topLeft();
            }
        } else if (const auto id = hitConnection(event->position()); !id.isEmpty()) {
            setSelectedConnection(id);
            if (event->button() == Qt::RightButton) gesture_ = Gesture::context;
        } else {
            setSelectedConnection({});
            gesture_ = Gesture::box;
            boxBase_ = multiSelect(event->modifiers()) ? selection_ : QSet<QString>{};
            boxRect_ = {viewportToWorld(event->position()), QSizeF{}};
            setSelection(boxBase_);
        }
    }
    event->accept();
    update();
}
void CanvasView::updateWire(QPointF end) {
    if (!wireStart_) return;
    const auto start = portPosition(*wireStart_);
    wirePath_ = wireStart_->output ? curve(start, end) : curve(end, start);
}
void CanvasView::previewDrag(QPointF delta) {
    if (delta == dragDelta_) return;
    if (dragDelta_.isNull() && movingEdges_.empty()) {
        for (std::size_t i = 0; i < edges_.size(); ++i) {
            const auto& edge = edges_[i];
            if (!edge.hidden && (dragging_.contains(edge.from.nodeId) || dragging_.contains(edge.to.nodeId)))
                movingEdges_.push_back(i);
        }
    }
    // Include the old and new curve bounds, not just the moving cards. Clip
    // in floating point before converting large world coordinates to pixels.
    QRectF damage;
    for (const auto& id : dragging_) {
        if (const auto* node = findNode(id); node && nodeVisible(*node))
            damage |= node->rect.translated(dragDelta_) | node->rect.translated(delta);
    }
    if (gesture_ == Gesture::block) {
        for (const auto& block : blocks_) if (block.id == dragBlock_)
            damage |= block.rect.translated(dragDelta_) | block.rect.translated(delta);
    }
    dragDelta_ = delta;
    for (const auto index : movingEdges_) {
        auto& edge = edges_[index];
        damage |= edge.bounds;
        updateEdgePath(edge);
        damage |= edge.bounds;
    }
    const QRectF screen(worldToViewport(damage.topLeft()), worldToViewport(damage.bottomRight()));
    const auto dirty = screen.adjusted(-8, -8, 8, 8).intersected(QRectF(rect()));
    if (!dirty.isEmpty()) update(dirty.toAlignedRect());
    if (miniMapVisible_) update(miniMapRect().toAlignedRect().adjusted(-2, -2, 2, 2));
}
void CanvasView::mouseMoveEvent(QMouseEvent* event) {
    const auto point = event->position();
    switch (gesture_) {
    case Gesture::pan: {
        const auto delta = event->globalPosition() - lastGlobal_;
        setViewport({viewport_.offset + delta, zoom()});
        lastGlobal_ = event->globalPosition();
        if (!panStarted_ && (point - pressView_).manhattanLength() >= 3) {
            panStarted_ = true;
            emit panStarted();
        }
        break;
    }
    case Gesture::nodes:
    case Gesture::block: {
        const auto offset = point - pressView_;
        QPointF delta = offset / zoom();
        if (offset.manhattanLength() < 3) delta = {};
        else if (snapToGrid_) {
            const auto final = dragOrigin_ + delta;
            delta = QPointF(std::round(final.x() / gridStep) * gridStep,
                            std::round(final.y() / gridStep) * gridStep) - dragOrigin_;
        }
        previewDrag(delta);
        lastView_ = point;
        event->accept();
        return;
    }
    case Gesture::box:
        boxRect_ = QRectF(viewportToWorld(pressView_), viewportToWorld(point)).normalized();
        setSelection(boxBase_ | nodesInRect(boxRect_));
        break;
    case Gesture::wire:
        updateWire(viewportToWorld(point));
        if (wireStart_) emit portDragUpdated(*wireStart_, viewportToWorld(point));
        break;
    case Gesture::miniMap:
        navigateMiniMap(point);
        break;
    case Gesture::context:
        event->accept();
        return;
    case Gesture::none:
        // Hover only changes the native cursor; it does not invalidate any pixels.
        setCursor(hitPort(point) ? Qt::CrossCursor : hitNode(point).isEmpty() ? Qt::ArrowCursor : Qt::OpenHandCursor);
        lastView_ = point;
        event->accept();
        return;
    }
    lastView_ = point;
    update();
    event->accept();
}
void CanvasView::finishGesture(bool commit) {
    if (gesture_ == Gesture::none) return;
    const auto gesture = gesture_;
    const auto delta = dragDelta_;
    const auto blockId = dragBlock_;
    QMap<QString, QPointF> positions;
    if (commit && gesture == Gesture::nodes && !delta.isNull()) {
        for (const auto& id : dragging_) if (const auto* node = findNode(id)) positions.insert(id, node->rect.topLeft() + delta);
    }
    // Clear state before emitting: command handlers may synchronously setGraph.
    gesture_ = Gesture::none;
    gestureButton_ = Qt::NoButton;
    dragging_.clear();
    dragBlock_.clear();
    dragDelta_ = {};
    boxRect_ = {};
    boxBase_.clear();
    wireStart_.reset();
    wirePath_ = {};
    unsetCursor();
    if (!delta.isNull()) for (const auto index : movingEdges_) updateEdgePath(edges_[index]);
    movingEdges_.clear();
    if (!positions.isEmpty()) emit nodesMoveRequested(positions);
    if (commit && gesture == Gesture::block && !delta.isNull()) emit blockMoveRequested(blockId, delta);
    if (gesture == Gesture::wire) emit portDragFinished();
    update();
}
void CanvasView::mouseReleaseEvent(QMouseEvent* event) {
    if (gesture_ == Gesture::none || event->button() != gestureButton_) return;
    // Apply the release position even if the platform coalesced the last move.
    mouseMoveEvent(event);
    if (gesture_ == Gesture::wire && wireStart_) {
        const auto from = *wireStart_;
        const auto to = hitPort(event->position());
        finishGesture(true);
        if (to) {
            if (from.output || !to->output) emit connectionRequested(from, *to);
            else emit connectionRequested(*to, from);
        }
    } else {
        const bool context = !panStarted_ && event->button() == Qt::RightButton &&
                             (gesture_ == Gesture::pan || gesture_ == Gesture::box || gesture_ == Gesture::nodes ||
                              gesture_ == Gesture::block || gesture_ == Gesture::context) &&
                             (event->position() - pressView_).manhattanLength() < 3;
        finishGesture(true);
        if (context) emit contextMenuRequested(viewportToWorld(event->position()), event->globalPosition().toPoint());
    }
    event->accept();
}
void CanvasView::mouseDoubleClickEvent(QMouseEvent* event) {
    if (event->button() != selectionButton()) return;
    finishGesture(false);
    const auto blockId = hitBlock(event->position());
    if (!blockId.isEmpty()) {
        for (const auto& block : blocks_) if (block.id == blockId) {
            const bool next = !block.collapsed;
            emit blockCollapseRequested(blockId, next);
            break;
        }
    } else if (hitNode(event->position()).isEmpty() && !(miniMapVisible_ && miniMapRect().contains(event->position()))) {
        fitToContent();
    }
    event->accept();
}
void CanvasView::wheelEvent(QWheelEvent* event) {
    if (gesture_ != Gesture::none) finishGesture(false);
    const double steps = event->angleDelta().isNull() ? event->pixelDelta().y() / 120.0 : event->angleDelta().y() / 120.0;
    zoomAt(zoom() * std::pow(1.15, steps), event->position());
    if (steps != 0) emit zoomGestureUpdated();
    event->accept();
}
void CanvasView::keyPressEvent(QKeyEvent* event) {
    if (event->key() == Qt::Key_Escape) { finishGesture(false); event->accept(); return; }
    emit shortcutRequested(event->key(), event->modifiers());
    QWidget::keyPressEvent(event);
}
void CanvasView::focusOutEvent(QFocusEvent* event) {
    finishGesture(false);
    QWidget::focusOutEvent(event);
}
void CanvasView::dragEnterEvent(QDragEnterEvent* event) {
    if (event->mimeData()->hasFormat(QString::fromLatin1(nodeMimeType))) event->acceptProposedAction();
    else event->ignore();
}
void CanvasView::dragMoveEvent(QDragMoveEvent* event) {
    if (event->mimeData()->hasFormat(QString::fromLatin1(nodeMimeType))) event->acceptProposedAction();
    else event->ignore();
}
void CanvasView::dropEvent(QDropEvent* event) {
    if (!event->mimeData()->hasFormat(QString::fromLatin1(nodeMimeType))) { event->ignore(); return; }
    const auto payload = event->mimeData()->data(QString::fromLatin1(nodeMimeType));
    const auto world = viewportToWorld(event->position());
    event->acceptProposedAction();
    emit nodeDropRequested(payload, world);
}
} // namespace ffmpegpp::canvas
