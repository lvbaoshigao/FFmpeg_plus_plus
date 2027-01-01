#pragma once

#include "model.hpp"
#include "../theme/appearance.h"
#include <QHash>
#include <QMap>
#include <QPainterPath>
#include <QSet>
#include <QStaticText>
#include <QWidget>
#include <optional>
#include <vector>

namespace ffmpegpp::canvas {

struct Viewport {
    QPointF offset;
    double scale = 1.0;
};

struct PortHit {
    QString nodeId;
    QString port; // data_in/data_out, ctrl_in/ctrl_out, or in0/in1 for gates
    bool output = false;
    bool control = false;
    int index = 0;
    bool operator==(const PortHit&) const = default;
};

// The exact same projection is used by painting and pointer navigation.
class MiniMapProjection {
public:
    MiniMapProjection(QRectF content, QRectF target);
    [[nodiscard]] QPointF toMini(QPointF world) const;
    [[nodiscard]] QPointF toWorld(QPointF mini) const;
    [[nodiscard]] QRectF toMini(QRectF world) const;
private:
    double scale_ = 1.0;
    QPointF offset_;
};

// A view snapshot, never an editor of PipelineGraph. Call setGraph after every
// document command (also when the document address itself has not changed).
class CanvasView : public QWidget {
    Q_OBJECT
public:
    static constexpr auto nodeMimeType = "application/x-ffmpegpp-node";
    static constexpr double gridStep = 40.0;
    static constexpr double majorGridStep = 160.0;
    enum class GridStyle { lines, dots };
    enum class GateStandard { ansi, iec };
    explicit CanvasView(QWidget* parent = nullptr);
    void setGraph(const model::PipelineGraph& graph);
    void setGraph(const model::PipelineGraph* graph);
    [[nodiscard]] QSet<QString> selection() const { return selection_; }
    void setSelection(QSet<QString> ids);
    // One visible edge, mutually exclusive with nodes; empty ID clears it.
    [[nodiscard]] QString selectedConnection() const { return selectedConnection_; }
    void setSelectedConnection(QString id);
    [[nodiscard]] Viewport viewport() const { return viewport_; }
    void setViewport(Viewport viewport);
    [[nodiscard]] double zoom() const { return viewport_.scale; }
    void setZoom(double scale);
    void zoomAt(double scale, QPointF viewportAnchor);
    void zoomIn();
    void zoomOut();
    void fitToContent();
    void centerOn(QPointF world);
    [[nodiscard]] QPointF worldToViewport(QPointF world) const;
    [[nodiscard]] QPointF viewportToWorld(QPointF view) const;
    [[nodiscard]] QRectF visibleWorldRect() const;
    [[nodiscard]] QRectF contentBounds() const { return bounds_; }
    [[nodiscard]] QRectF nodeRect(const QString& id) const;
    [[nodiscard]] QPointF portPosition(const PortHit& port) const;
    [[nodiscard]] QString hitNode(QPointF viewportPoint) const;
    [[nodiscard]] QString hitBlock(QPointF viewportPoint) const;
    [[nodiscard]] QString hitConnection(QPointF viewportPoint) const;
    [[nodiscard]] std::optional<PortHit> hitPort(QPointF viewportPoint) const;
    // Uses the resolved socket order, including legacy unnumbered connections.
    [[nodiscard]] QStringList controlSources(const PortHit& input) const;
    [[nodiscard]] QSet<QString> nodesInRect(QRectF worldRect) const;
    [[nodiscard]] QRectF miniMapRect() const;
    [[nodiscard]] MiniMapProjection miniMapProjection() const;
    // View-only preference; hiding the grid does not disable drag snapping.
    void setBackgroundMode(theme::Mode mode);
    [[nodiscard]] theme::Mode backgroundMode() const { return backgroundMode_; }
    void setGridVisible(bool visible);
    [[nodiscard]] bool gridVisible() const { return gridVisible_; }
    void setGridStyle(GridStyle style);
    [[nodiscard]] GridStyle gridStyle() const { return gridStyle_; }
    void setMiniMapVisible(bool visible);
    [[nodiscard]] bool miniMapVisible() const { return miniMapVisible_; }
    void setLogicVisible(bool visible);
    [[nodiscard]] bool logicVisible() const { return logicVisible_; }
    void setGateStandard(GateStandard standard);
    [[nodiscard]] GateStandard gateStandard() const { return gateStandard_; }
    void setSnapToGrid(bool enabled);
    [[nodiscard]] bool snapToGrid() const { return snapToGrid_; }
    // The other left/right button selects nodes, ports and boxes. Middle and
    // Shift + the selection button remain available for panning.
    void setPanButton(Qt::MouseButton button);
    [[nodiscard]] Qt::MouseButton panButton() const { return panButton_; }
    [[nodiscard]] Qt::MouseButton selectionButton() const { return panButton_ == Qt::LeftButton ? Qt::RightButton : Qt::LeftButton; }
    void setConnectionFeedback(QString reason);
    [[nodiscard]] QString connectionFeedback() const { return feedback_; }
    void setRevealEdges(Qt::Edges edges);
    [[nodiscard]] Qt::Edges revealEdges() const { return revealEdges_; }

signals:
    void selectionChanged(const QSet<QString>& ids);
    void selectedConnectionChanged(const QString& id);
    void viewportChanged(double scale, QPointF offset);
    // Navigation chrome reacts to a real pan, never a stationary button press.
    void panStarted();
    void edgeRevealRequested(Qt::Edge edge);
    void zoomGestureUpdated();
    void logicVisibilityChanged(bool visible);
    // Absolute final positions: one command and one undo step per gesture.
    void nodesMoveRequested(const QMap<QString, QPointF>& positions);
    void blockMoveRequested(const QString& blockId, QPointF worldDelta);
    void blockCollapseRequested(const QString& blockId, bool collapsed);
    void connectionRequested(const ffmpegpp::canvas::PortHit& from,
                             const ffmpegpp::canvas::PortHit& to);
    void portDragStarted(const ffmpegpp::canvas::PortHit& from);
    void portDragUpdated(const ffmpegpp::canvas::PortHit& from, QPointF worldPoint);
    void portDragFinished();
    void contextMenuRequested(QPointF worldPoint, QPoint globalPoint);
    void shortcutRequested(int key, Qt::KeyboardModifiers modifiers);
    // Payload is copied; receivers can rebuild QMimeData without lifetime coupling.
    void nodeDropRequested(const QByteArray& nodeMimePayload, QPointF worldPoint);

protected:
    bool event(QEvent*) override;
    void changeEvent(QEvent*) override;
    void paintEvent(QPaintEvent*) override;
    void mousePressEvent(QMouseEvent*) override;
    void mouseMoveEvent(QMouseEvent*) override;
    void mouseReleaseEvent(QMouseEvent*) override;
    void mouseDoubleClickEvent(QMouseEvent*) override;
    void wheelEvent(QWheelEvent*) override;
    void keyPressEvent(QKeyEvent*) override;
    void focusOutEvent(QFocusEvent*) override;
    void dragEnterEvent(QDragEnterEvent*) override;
    void dragMoveEvent(QDragMoveEvent*) override;
    void dropEvent(QDropEvent*) override;

private:
    struct Port { PortHit hit; QPointF local; QColor color; };
    struct Node {
        QString id;
        QRectF rect;
        QString fullTitle;
        QStaticText title;
        std::optional<QStaticText> overviewTitle;
        QStaticText badge;
        // User names and gate identifiers are already rendered, never translated.
        std::optional<model::PipelineStepType> titleType;
        std::optional<model::MediaType> media;
        QColor color;
        QColor mediaColor;
        bool gate = false;
        std::optional<model::LogicGateType> gateType = std::nullopt;
        bool hidden = false;
        std::vector<Port> ports;
    };
    struct Block {
        QString id;
        QRectF rect;
        QStaticText title;
        bool collapsed = false;
        QSet<QString> children;
    };
    struct Edge {
        QString id;
        PortHit from;
        PortHit to;
        QPainterPath path;
        QRectF bounds;
        QColor color;
        bool control = false;
        bool hidden = false;
    };
    enum class Gesture { none, pan, nodes, box, wire, miniMap, block, context };
    [[nodiscard]] const Node* findNode(const QString& id) const;
    [[nodiscard]] QPointF nodeDelta(const Node& node) const;
    [[nodiscard]] QPointF blockDelta(const Block& block) const;
    [[nodiscard]] bool nodeVisible(const Node& node) const;
    void refreshNodeText();
    void refreshOverviewTitles();
    void refreshHints();
    void updateBounds();
    void rebuildEdges();
    void updateEdgePath(Edge& edge);
    void previewDrag(QPointF delta);
    void updateWire(QPointF end);
    void finishGesture(bool commit);
    void navigateMiniMap(QPointF point);
    void paintGrid(QPainter& painter, QRectF dirty) const;
    void paintMiniMap(QPainter& painter) const;
    void paintEmptyState(QPainter& painter) const;
    void paintGateSymbol(QPainter& painter, const Node& node, QRectF area) const;
    static QPainterPath curve(QPointF from, QPointF to);

    std::vector<Node> nodes_;
    std::vector<Block> blocks_;
    std::vector<Edge> edges_;
    QHash<QString, std::size_t> nodeIndices_;
    // Filled on the first real move and invalidated before replacing the graph.
    std::vector<std::size_t> movingEdges_;
    QSet<QString> selection_;
    QString selectedConnection_;
    QSet<QString> boxBase_;
    QSet<QString> dragging_;
    QRectF bounds_{0, 0, 1, 1};
    Viewport viewport_;
    Gesture gesture_ = Gesture::none;
    QPointF pressView_;
    QPointF lastView_;
    QPointF lastGlobal_;
    bool panStarted_ = false;
    QPointF dragDelta_;
    QPointF dragOrigin_;
    QRectF boxRect_;
    QString dragBlock_;
    std::optional<PortHit> wireStart_;
    QPainterPath wirePath_;
    QString feedback_;
    QStaticText feedbackText_;
    QStaticText emptyTitle_;
    QStaticText emptyBody_;
    QStaticText emptyHint_;
    QFont emptyTitleFont_;
    QFont titleFont_;
    QFont overviewFont_;
    QFont badgeFont_;
    theme::Mode backgroundMode_ = theme::Mode::gray;
    GridStyle gridStyle_ = GridStyle::lines;
    bool gridVisible_ = true;
    bool miniMapVisible_ = true;
    bool logicVisible_ = true;
    bool snapToGrid_ = true;
    GateStandard gateStandard_ = GateStandard::ansi;
    Qt::MouseButton panButton_ = Qt::RightButton;
    Qt::MouseButton gestureButton_ = Qt::NoButton;
    Qt::Edges revealEdges_;
};

} // namespace ffmpegpp::canvas

Q_DECLARE_METATYPE(ffmpegpp::canvas::PortHit)
