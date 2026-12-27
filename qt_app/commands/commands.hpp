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
#include <string>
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
    [[nodiscard]] const std::string& description() const noexcept { return description_; }
    [[nodiscard]] QSet<QString> selection() const { return selection_; }
    [[nodiscard]] bool canUndo() const noexcept { return !readOnly_ && !undo_.empty(); }
    [[nodiscard]] bool canRedo() const noexcept { return !readOnly_ && !redo_.empty(); }
    [[nodiscard]] int undoCount() const noexcept { return static_cast<int>(undo_.size()); }
    [[nodiscard]] int redoCount() const noexcept { return static_cast<int>(redo_.size()); }
    [[nodiscard]] int undoDepthLimit() const noexcept;
    [[nodiscard]] static int historyLimitForItemCount(int nodeAndConnectionCount) noexcept;

    // Document replacement is allowed in read-only mode. User edits and history changes are not.
    void setGraph(const model::PipelineGraph& graph, bool clearHistory = true, std::string description = {});
    void setReadOnly(bool readOnly);
    void setSelection(QSet<QString> ids);
    // Imports and draft restoration replace the description in the same undo step.
    [[nodiscard]] bool edit(const std::function<void(model::PipelineGraph&)>& operation,
                            std::optional<std::string> description = std::nullopt);
    bool undo();
    bool redo();

    bool copySelection();
    bool pasteSelection(std::optional<QPointF> targetTopLeft = std::nullopt);
    bool duplicateSelection();
    bool deleteSelection();
    void selectAll();

    // Keep enclosing frames and moved nodes together in one undo step.
    bool moveNodes(const QMap<QString, QPointF>& positions, const QMap<QString, QSizeF>& nodeSizes = {});
    bool alignSelection(Alignment alignment, const QMap<QString, QSizeF>& nodeSizes = {});
    bool distributeSelection(Distribution direction, const QMap<QString, QSizeF>& nodeSizes = {});
    [[nodiscard]] QVector<QStringList> layoutLayers() const;
    QVector<QStringList> autoLayout(QPointF spawnCenter = QPointF(3000.0, 3000.0),
                                    const QMap<QString, QSizeF>& nodeSizes = {});

    [[nodiscard]] QAction* action(const QString& name) const;
    // Register these actions on the canvas widget only. Menus may reuse them;
    // child text editors keep their own keyboard scope, including custom letters.
    [[nodiscard]] QList<QAction*> actions() const;

    using ShortcutBindings = QMap<QString, QList<QKeySequence>>;
    [[nodiscard]] static ShortcutBindings defaultShortcutBindings();
    [[nodiscard]] static QMap<QString, QString> shortcutLabels();
    // Missing actions retain their defaults; an empty list explicitly disables one.
    [[nodiscard]] static QStringList shortcutBindingErrors(const ShortcutBindings& bindings);
    [[nodiscard]] ShortcutBindings shortcutBindings() const;
    bool setShortcutBindings(const ShortcutBindings& bindings, QStringList* errors = nullptr);

signals:
    void graphChanged();
    void selectionChanged(const QSet<QString>& selection);
    void fitRequested();

private:
    struct Snapshot {
        model::PipelineGraph graph;
        std::string description;
    };
    struct SelectionSnapshot {
        std::vector<model::PipelineNode> nodes;
        std::vector<model::Connection> connections;
    };
    [[nodiscard]] SelectionSnapshot snapshotSelection() const;
    bool insertCopies(const SelectionSnapshot& snapshot, QPointF delta);
    using SnapshotStack = std::vector<Snapshot>;
    bool restoreSnapshot(SnapshotStack& source, SnapshotStack& destination);
    void refreshActions();
    [[nodiscard]] QSizeF nodeSize(const model::PipelineNode& node,
                                  const QMap<QString, QSizeF>& sizes) const;
    void refitBlocks(model::PipelineGraph& graph, const QSet<QString>& affected,
                     const QMap<QString, QSizeF>& sizes) const;
    [[nodiscard]] QVector<QStringList> calculateLayoutLayers() const;
    void createActions();

    model::PipelineGraph graph_;
    std::string description_;
    SnapshotStack undo_;
    SnapshotStack redo_;
    QSet<QString> selection_;
    SelectionSnapshot clipboard_;
    int pasteRound_ = 0;
    bool readOnly_ = false;
    QHash<QString, QAction*> actions_;
};

} // namespace ffmpegpp::commands
