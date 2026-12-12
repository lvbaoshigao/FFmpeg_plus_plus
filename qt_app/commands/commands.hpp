#pragma once

#include "model.hpp"

#include <QAction>
#include <QHash>
#include <QKeySequence>
#include <QMap>
#include <QObject>
#include <QPointF>
#include <QSet>
#include <QSizeF>
#include <QStringList>
#include <QVector>

#include <functional>
#include <optional>
#include <vector>

namespace ffmpegpp::commands {

class GraphCommandStack final : public QObject {
    Q_OBJECT
public:
    enum class Alignment { left, horizontalCenter, right, top, verticalCenter, bottom };
    enum class Distribution { horizontal, vertical };

    explicit GraphCommandStack(QObject* parent = nullptr);
    explicit GraphCommandStack(model::PipelineGraph graph, QObject* parent = nullptr);

    [[nodiscard]] const model::PipelineGraph& graph() const noexcept { return graph_; }
    [[nodiscard]] QSet<QString> selection() const { return selection_; }
    [[nodiscard]] bool canUndo() const noexcept { return !undo_.empty(); }
    [[nodiscard]] bool canRedo() const noexcept { return !redo_.empty(); }
    [[nodiscard]] int undoCount() const noexcept { return static_cast<int>(undo_.size()); }
    [[nodiscard]] int redoCount() const noexcept { return static_cast<int>(redo_.size()); }
    [[nodiscard]] int undoDepthLimit() const noexcept;
    [[nodiscard]] static int historyLimitForItemCount(int nodeAndConnectionCount) noexcept;

    void setGraph(const model::PipelineGraph& graph, bool clearHistory = true);
    void setSelection(QSet<QString> ids);
    [[nodiscard]] bool edit(const std::function<void(model::PipelineGraph&)>& operation);
    bool undo();
    bool redo();

    bool copySelection();
    bool pasteSelection(std::optional<QPointF> targetTopLeft = std::nullopt);
    bool deleteSelection();
    void selectAll();

    bool alignSelection(Alignment alignment, const QMap<QString, QSizeF>& nodeSizes = {});
    bool distributeSelection(Distribution direction, const QMap<QString, QSizeF>& nodeSizes = {});
    [[nodiscard]] QVector<QStringList> layoutLayers() const;
    QVector<QStringList> autoLayout(QPointF spawnCenter = QPointF(3000.0, 3000.0),
                                    const QMap<QString, QSizeF>& nodeSizes = {});

    [[nodiscard]] QAction* action(const QString& name) const;
    // Register these actions on the canvas widget only. Menus may reuse them;
    // text editors keep their native ShortcutOverride handling and focus scope.
    [[nodiscard]] QList<QAction*> actions() const;

signals:
    void graphChanged();
    void selectionChanged(const QSet<QString>& selection);
    void fitRequested();

private:
    using SnapshotStack = std::vector<model::PipelineGraph>;
    void recordSnapshot(SnapshotStack& stack);
    void refreshActions();
    [[nodiscard]] QSizeF nodeSize(const model::PipelineNode& node,
                                  const QMap<QString, QSizeF>& sizes) const;
    [[nodiscard]] QVector<QStringList> calculateLayoutLayers() const;
    void createActions();

    model::PipelineGraph graph_;
    SnapshotStack undo_;
    SnapshotStack redo_;
    QSet<QString> selection_;
    std::vector<model::PipelineNode> clipboardNodes_;
    std::vector<model::Connection> clipboardConnections_;
    int pasteRound_ = 0;
    QHash<QString, QAction*> actions_;
};

} // namespace ffmpegpp::commands
