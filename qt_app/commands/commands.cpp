#include "commands.hpp"

#include <QRectF>

#include <algorithm>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <utility>

namespace ffmpegpp::commands {
namespace {
QString qString(const std::string& value) { return QString::fromStdString(value); }
std::string stdString(const QString& value) { return value.toStdString(); }

QSet<QString> graphNodeIds(const model::PipelineGraph& graph) {
    QSet<QString> result;
    for (const auto& node : graph.nodes) result.insert(qString(node.id));
    return result;
}

QSet<QString> selectableNodeIds(const model::PipelineGraph& graph) {
    auto result = graphNodeIds(graph);
    for (const auto& block : graph.logicBlocks) {
        const auto collapsed = block.params.find("collapsed");
        if (collapsed == block.params.end() || !collapsed->is_boolean() || !collapsed->get<bool>()) continue;
        for (const auto& id : block.childNodeIds) result.remove(qString(id));
    }
    return result;
}

} // namespace

GraphCommandStack::GraphCommandStack(QObject* parent) : QObject(parent) {
    createActions();
}

GraphCommandStack::GraphCommandStack(model::PipelineGraph graph, QObject* parent)
    : QObject(parent), graph_(graph.deepCopy()) {
    createActions();
}

int GraphCommandStack::historyLimitForItemCount(int nodeAndConnectionCount) noexcept {
    if (nodeAndConnectionCount <= 40) return 50;
    if (nodeAndConnectionCount <= 120) return 24;
    if (nodeAndConnectionCount <= 300) return 12;
    return 6;
}

int GraphCommandStack::undoDepthLimit() const noexcept {
    return historyLimitForItemCount(static_cast<int>(graph_.nodes.size() + graph_.connections.size()));
}

void GraphCommandStack::setGraph(const model::PipelineGraph& graph, bool clearHistory, std::string description) {
    graph_ = graph.deepCopy();
    if (clearHistory) {
        description_ = std::move(description);
        undo_.clear();
        redo_.clear();
        clipboard_ = {};
        pasteRound_ = 0;
    }
    selection_.intersect(selectableNodeIds(graph_));
    emit selectionChanged(selection_);
    emit graphChanged();
    refreshActions();
}

void GraphCommandStack::setReadOnly(bool readOnly) {
    if (readOnly_ == readOnly) return;
    readOnly_ = readOnly;
    refreshActions();
}

void GraphCommandStack::setSelection(QSet<QString> ids) {
    const auto existing = selectableNodeIds(graph_);
    ids.intersect(existing);
    if (ids == selection_) return;
    selection_ = std::move(ids);
    emit selectionChanged(selection_);
    refreshActions();
}

bool GraphCommandStack::edit(const std::function<void(model::PipelineGraph&)>& operation,
                             std::optional<std::string> description) {
    if (readOnly_ || !operation) return false;
    const auto historyLimit = static_cast<std::size_t>(undoDepthLimit());
    auto before = graph_.deepCopy();
    try {
        operation(graph_);
    } catch (...) {
        graph_ = std::move(before);
        throw;
    }
    if ((!description || *description == description_) && graph_.toJson() == before.toJson()) return false;

    undo_.push_back({std::move(before), description_});
    if (description) description_ = std::move(*description);
    if (undo_.size() > historyLimit) {
        undo_.erase(undo_.begin(), undo_.begin() + static_cast<std::ptrdiff_t>(undo_.size() - historyLimit));
    }
    redo_.clear();
    selection_.intersect(selectableNodeIds(graph_));
    emit graphChanged();
    emit selectionChanged(selection_);
    refreshActions();
    return true;
}

bool GraphCommandStack::undo() {
    return canUndo() && restoreSnapshot(undo_, redo_);
}

bool GraphCommandStack::redo() {
    return canRedo() && restoreSnapshot(redo_, undo_);
}

bool GraphCommandStack::restoreSnapshot(SnapshotStack& source, SnapshotStack& destination) {
    destination.push_back({std::move(graph_), std::move(description_)});
    graph_ = std::move(source.back().graph);
    description_ = std::move(source.back().description);
    source.pop_back();
    selection_.intersect(selectableNodeIds(graph_));
    emit graphChanged();
    emit selectionChanged(selection_);
    refreshActions();
    return true;
}

GraphCommandStack::SelectionSnapshot GraphCommandStack::snapshotSelection() const {
    SelectionSnapshot snapshot;
    for (const auto& node : graph_.nodes) {
        if (selection_.contains(qString(node.id))) snapshot.nodes.push_back(node.deepCopy());
    }
    for (const auto& edge : graph_.connections) {
        if (selection_.contains(qString(edge.fromNodeId)) && selection_.contains(qString(edge.toNodeId)))
            snapshot.connections.push_back(edge.deepCopy());
    }
    return snapshot;
}

bool GraphCommandStack::copySelection() {
    if (selection_.isEmpty()) return false;
    clipboard_ = snapshotSelection();
    pasteRound_ = 0;
    refreshActions();
    return true;
}

bool GraphCommandStack::pasteSelection(std::optional<QPointF> targetTopLeft) {
    if (readOnly_ || clipboard_.nodes.empty()) return false;
    if (targetTopLeft) {
        double minX = clipboard_.nodes.front().x;
        double minY = clipboard_.nodes.front().y;
        for (const auto& node : clipboard_.nodes) {
            minX = std::min(minX, node.x);
            minY = std::min(minY, node.y);
        }
        return insertCopies(clipboard_, *targetTopLeft - QPointF(minX, minY));
    }
    ++pasteRound_;
    return insertCopies(clipboard_, QPointF(40.0 * pasteRound_, 40.0 * pasteRound_));
}

bool GraphCommandStack::duplicateSelection() {
    if (readOnly_ || selection_.isEmpty()) return false;
    // Duplicate moves one grid step without replacing the clipboard or advancing its paste offset.
    return insertCopies(snapshotSelection(), QPointF(40.0, 40.0));
}

bool GraphCommandStack::insertCopies(const SelectionSnapshot& snapshot, QPointF delta) {
    QSet<QString> usedNodeIds = graphNodeIds(graph_);
    QMap<QString, QString> idMap;
    std::vector<model::PipelineNode> newNodes;
    newNodes.reserve(snapshot.nodes.size());
    for (const auto& source : snapshot.nodes) {
        auto clone = source.copy();
        while (usedNodeIds.contains(qString(clone.id))) clone = source.copy();
        clone.x += delta.x();
        clone.y += delta.y();
        usedNodeIds.insert(qString(clone.id));
        idMap.insert(qString(source.id), qString(clone.id));
        newNodes.push_back(std::move(clone));
    }

    QSet<QString> usedConnectionIds;
    for (const auto& edge : graph_.connections) usedConnectionIds.insert(qString(edge.id));
    std::vector<model::Connection> newConnections;
    newConnections.reserve(snapshot.connections.size());
    for (const auto& edge : snapshot.connections) {
        const auto from = idMap.value(qString(edge.fromNodeId));
        const auto to = idMap.value(qString(edge.toNodeId));
        if (from.isEmpty() || to.isEmpty()) continue;
        auto clone = edge.copy(std::nullopt, stdString(from), stdString(to));
        while (usedConnectionIds.contains(qString(clone.id))) {
            clone = edge.copy(std::nullopt, stdString(from), stdString(to));
        }
        usedConnectionIds.insert(qString(clone.id));
        newConnections.push_back(std::move(clone));
    }

    QSet<QString> pastedIds;
    for (const auto& node : newNodes) pastedIds.insert(qString(node.id));
    const bool changed = edit([&](model::PipelineGraph& graph) {
        graph.nodes.insert(graph.nodes.end(), newNodes.begin(), newNodes.end());
        graph.connections.insert(graph.connections.end(), newConnections.begin(), newConnections.end());
    });
    if (changed) setSelection(std::move(pastedIds));
    return changed;
}

bool GraphCommandStack::deleteSelection() {
    QSet<QString> deleted;
    for (const auto& node : graph_.nodes) {
        const auto id = qString(node.id);
        if (selection_.contains(id)) deleted.insert(id);
    }
    if (deleted.isEmpty()) return false;

    const bool changed = edit([&](model::PipelineGraph& graph) {
        std::erase_if(graph.nodes, [&](const model::PipelineNode& node) {
            return deleted.contains(qString(node.id));
        });
        std::erase_if(graph.connections, [&](const model::Connection& edge) {
            return deleted.contains(qString(edge.fromNodeId)) || deleted.contains(qString(edge.toNodeId));
        });
        // The old membership still identifies which blocks were affected.
        refitBlocks(graph, deleted, {});
        for (auto& block : graph.logicBlocks) {
            if (const auto selections = block.params.find("selections"); selections != block.params.end() && selections->is_array()) {
                auto& values = *selections;
                model::Json kept = model::Json::array();
                for (const auto& item : values) {
                    const bool remove = item.is_object() && item.contains("nodeId") && item["nodeId"].is_string() &&
                        deleted.contains(qString(item["nodeId"].get<std::string>()));
                    if (!remove) kept.push_back(item);
                }
                values = std::move(kept);
            }
            std::erase_if(block.childNodeIds, [&](const std::string& child) {
                return deleted.contains(qString(child));
            });
        }
        std::erase_if(graph.logicBlocks, [](const model::LogicBlock& block) {
            return block.childNodeIds.empty();
        });
    });
    if (changed) setSelection({});
    return changed;
}

void GraphCommandStack::selectAll() {
    QSet<QString> all;
    for (const auto& node : graph_.nodes) all.insert(qString(node.id));
    setSelection(std::move(all));
}

QSizeF GraphCommandStack::nodeSize(const model::PipelineNode& node,
                                   const QMap<QString, QSizeF>& sizes) const {
    const auto id = qString(node.id);
    if (sizes.contains(id) && sizes.value(id).width() > 0 && sizes.value(id).height() > 0) {
        return sizes.value(id);
    }
    if (node.isGate()) return QSizeF(100.0, 64.0);
    const double width = node.type == model::PipelineStepType::start ||
                         node.type == model::PipelineStepType::output ? 186.0 : 236.0;
    return QSizeF(width, 68.0);
}

void GraphCommandStack::refitBlocks(model::PipelineGraph& graph, const QSet<QString>& affected,
                                    const QMap<QString, QSizeF>& sizes) const {
    if (affected.isEmpty() || graph.logicBlocks.empty()) return;
    QHash<QString, QRectF> rects;
    rects.reserve(graph.nodes.size());
    for (const auto& node : graph.nodes)
        rects.insert(qString(node.id), QRectF(QPointF(node.x, node.y), nodeSize(node, sizes)));
    for (auto& block : graph.logicBlocks) {
        bool changed = false;
        QRectF bounds;
        for (const auto& child : block.childNodeIds) {
            const auto id = qString(child);
            changed = changed || affected.contains(id);
            // Deleted members have no rectangle and do not affect the union.
            bounds = bounds.united(rects.value(id));
        }
        if (!changed || bounds.isEmpty()) continue;
        bounds.adjust(-20, -40, 20, 20); // Include the block header above the nodes.
        block.x = bounds.x();
        block.y = bounds.y();
        block.width = bounds.width();
        block.height = bounds.height();
    }
}

bool GraphCommandStack::moveNodes(const QMap<QString, QPointF>& positions,
                                  const QMap<QString, QSizeF>& nodeSizes) {
    if (positions.isEmpty()) return false;
    for (const auto& point : positions)
        if (!std::isfinite(point.x()) || !std::isfinite(point.y())) return false;
    return edit([&](model::PipelineGraph& graph) {
        QSet<QString> moved;
        for (auto& node : graph.nodes) {
            const auto id = qString(node.id);
            const auto position = positions.constFind(id);
            if (position == positions.cend() || (node.x == position->x() && node.y == position->y())) continue;
            node.x = position->x();
            node.y = position->y();
            moved.insert(id);
        }
        refitBlocks(graph, moved, nodeSizes);
    });
}

bool GraphCommandStack::alignSelection(Alignment alignment,
                                       const QMap<QString, QSizeF>& nodeSizes) {
    std::vector<model::PipelineNode*> nodes;
    for (auto& node : graph_.nodes) {
        if (selection_.contains(qString(node.id))) nodes.push_back(&node);
    }
    if (nodes.size() < 2) return false;

    double left = std::numeric_limits<double>::infinity();
    double top = std::numeric_limits<double>::infinity();
    double right = -std::numeric_limits<double>::infinity();
    double bottom = -std::numeric_limits<double>::infinity();
    for (const auto* node : nodes) {
        const auto size = nodeSize(*node, nodeSizes);
        left = std::min(left, node->x);
        top = std::min(top, node->y);
        right = std::max(right, node->x + size.width());
        bottom = std::max(bottom, node->y + size.height());
    }
    const double centerX = (left + right) / 2.0;
    const double centerY = (top + bottom) / 2.0;

    QMap<QString, QPointF> positions;
    for (const auto* node : nodes) {
        const auto size = nodeSize(*node, nodeSizes);
        QPointF point(node->x, node->y);
        switch (alignment) {
        case Alignment::left: point.setX(left); break;
        case Alignment::right: point.setX(right - size.width()); break;
        case Alignment::horizontalCenter: point.setX(centerX - size.width() / 2.0); break;
        case Alignment::top: point.setY(top); break;
        case Alignment::bottom: point.setY(bottom - size.height()); break;
        case Alignment::verticalCenter: point.setY(centerY - size.height() / 2.0); break;
        }
        positions.insert(qString(node->id), point);
    }
    return moveNodes(positions, nodeSizes);
}

bool GraphCommandStack::distributeSelection(Distribution direction,
                                            const QMap<QString, QSizeF>& nodeSizes) {
    std::vector<model::PipelineNode*> nodes;
    for (auto& node : graph_.nodes) {
        if (selection_.contains(qString(node.id))) nodes.push_back(&node);
    }
    if (nodes.size() < 3) return false;

    const bool horizontal = direction == Distribution::horizontal;
    std::stable_sort(nodes.begin(), nodes.end(), [horizontal](const auto* left, const auto* right) {
        return horizontal ? left->x < right->x : left->y < right->y;
    });
    const double start = horizontal ? nodes.front()->x : nodes.front()->y;
    const auto lastSize = nodeSize(*nodes.back(), nodeSizes);
    const double end = horizontal ? nodes.back()->x + lastSize.width()
                                  : nodes.back()->y + lastSize.height();
    double used = 0.0;
    for (const auto* node : nodes) {
        const auto size = nodeSize(*node, nodeSizes);
        used += horizontal ? size.width() : size.height();
    }
    const double gap = (end - start - used) / static_cast<double>(nodes.size() - 1);
    QMap<QString, QPointF> positions;
    double cursor = start;
    // Keep both anchors exact, even with fractional sizes and gaps.
    for (std::size_t i = 0; i + 1 < nodes.size(); ++i) {
        const auto* node = nodes[i];
        if (i > 0) positions.insert(qString(node->id), horizontal ? QPointF(cursor, node->y) : QPointF(node->x, cursor));
        const auto size = nodeSize(*node, nodeSizes);
        cursor += (horizontal ? size.width() : size.height()) + gap;
    }
    return moveNodes(positions, nodeSizes);
}

QVector<QStringList> GraphCommandStack::calculateLayoutLayers() const {
    QHash<QString, QVector<QString>> adjacency;
    QHash<QString, int> indegree;
    QStringList graphOrder;
    for (const auto& node : graph_.nodes) {
        const auto id = qString(node.id);
        if (indegree.contains(id)) continue;
        graphOrder.push_back(id);
        adjacency.insert(id, {});
        indegree.insert(id, 0);
    }
    for (const auto& edge : graph_.connections) {
        const auto from = qString(edge.fromNodeId);
        const auto to = qString(edge.toNodeId);
        if (!adjacency.contains(from) || !indegree.contains(to)) continue;
        adjacency[from].push_back(to);
        ++indegree[to];
    }

    QVector<QStringList> layers;
    QStringList queue;
    for (const auto& id : graphOrder) {
        if (indegree.value(id) == 0) queue.push_back(id);
    }
    QSet<QString> visited;
    while (!queue.isEmpty()) {
        layers.push_back(queue);
        for (const auto& id : queue) visited.insert(id);
        QStringList next;
        for (const auto& id : queue) {
            for (const auto& to : adjacency.value(id)) {
                const int degree = indegree.value(to) - 1;
                indegree[to] = degree;
                if (degree == 0 && !visited.contains(to)) next.push_back(to);
            }
        }
        queue = std::move(next);
    }

    QStringList remaining;
    for (const auto& id : graphOrder) {
        if (!visited.contains(id)) remaining.push_back(id);
    }
    if (!remaining.isEmpty()) layers.push_back(std::move(remaining));
    return layers;
}

QVector<QStringList> GraphCommandStack::layoutLayers() const { return calculateLayoutLayers(); }

QVector<QStringList> GraphCommandStack::autoLayout(QPointF spawnCenter,
                                                    const QMap<QString, QSizeF>& nodeSizes) {
    const auto layers = calculateLayoutLayers();
    if (layers.isEmpty() || readOnly_) return layers;

    QHash<QString, double> heights;
    heights.reserve(graph_.nodes.size());
    for (const auto& node : graph_.nodes) heights.insert(qString(node.id), nodeSize(node, nodeSizes).height());
    QMap<QString, QPointF> positions;
    // Matches the canvas's 40px grid unit (see canvas::CanvasView::gridStep) so an
    // auto-arranged graph lines up cleanly with the grid instead of landing between lines.
    constexpr double kGridStep = 40.0;
    constexpr double gapX = kGridStep * 8.0;  // 320
    constexpr double gapY = kGridStep * 3.0;  // 120
    const auto snap = [](double value) { return std::round(value / kGridStep) * kGridStep; };
    const double startX = spawnCenter.x() - (static_cast<double>(layers.size()) * gapX) / 2.0;
    for (qsizetype column = 0; column < layers.size(); ++column) {
        const auto& layer = layers.at(column);
        double layerHeight = 0.0;
        for (const auto& id : layer) layerHeight += heights.value(id);
        double y = spawnCenter.y() - (layerHeight + static_cast<double>(layer.size()) * gapY) / 2.0;
        for (const auto& id : layer) {
            positions.insert(id, QPointF(snap(startX + static_cast<double>(column) * gapX), snap(y)));
            y += heights.value(id) + gapY;
        }
    }
    moveNodes(positions, nodeSizes);
    emit fitRequested();
    return layers;
}

namespace {
struct CanvasCommand {
    QString id;
    QString label;
    QList<QKeySequence> defaults;
};

// Menus, the settings page and live canvas actions all use the same definitions.
const QList<CanvasCommand>& canvasCommands() {
    static const QList<CanvasCommand> commands{
        {QStringLiteral("selectAll"), QStringLiteral("全选"), {QKeySequence("Ctrl+A")}},
        {QStringLiteral("deselect"), QStringLiteral("取消选择"), {QKeySequence("Ctrl+Shift+A")}},
        {QStringLiteral("copy"), QStringLiteral("复制"), {QKeySequence("Ctrl+C")}},
        {QStringLiteral("paste"), QStringLiteral("粘贴"), {QKeySequence("Ctrl+V")}},
        {QStringLiteral("duplicate"), QStringLiteral("创建副本"), {QKeySequence("Ctrl+D")}},
        {QStringLiteral("delete"), QStringLiteral("删除"), {QKeySequence("Delete")}},
        {QStringLiteral("undo"), QStringLiteral("撤销"), {QKeySequence("Ctrl+Z")}},
        {QStringLiteral("redo"), QStringLiteral("重做"), {QKeySequence("Ctrl+Shift+Z"), QKeySequence("Ctrl+Y")}},
        {QStringLiteral("fit"), QStringLiteral("适应画布"), {QKeySequence("Ctrl+0")}},
        {QStringLiteral("hideLogic"), QStringLiteral("隐藏逻辑部分"), {}},
        {QStringLiteral("probeMode"), QStringLiteral("端口探测"), {}},
        {QStringLiteral("align_left"), QStringLiteral("左对齐"), {QKeySequence("Alt+Left")}},
        {QStringLiteral("align_hcenter"), QStringLiteral("水平居中"), {}},
        {QStringLiteral("align_right"), QStringLiteral("右对齐"), {QKeySequence("Alt+Right")}},
        {QStringLiteral("align_top"), QStringLiteral("顶对齐"), {QKeySequence("Alt+Up")}},
        {QStringLiteral("align_vcenter"), QStringLiteral("垂直居中"), {}},
        {QStringLiteral("align_bottom"), QStringLiteral("底对齐"), {QKeySequence("Alt+Down")}},
        {QStringLiteral("distribute_h"), QStringLiteral("水平分布"), {QKeySequence("Alt+Shift+H")}},
        {QStringLiteral("distribute_v"), QStringLiteral("垂直分布"), {QKeySequence("Alt+Shift+V")}},
        {QStringLiteral("auto_layout"), QStringLiteral("自动布局"), {QKeySequence("Ctrl+L")}},
    };
    return commands;
}
} // namespace

void GraphCommandStack::createActions() {
    for (const auto& command : canvasCommands()) {
        auto* item = new QAction(command.label, this);
        item->setObjectName(command.id);
        item->setShortcutContext(Qt::WidgetShortcut);
        item->setShortcuts(command.defaults);
        actions_.insert(command.id, item);
    }
    action(QStringLiteral("hideLogic"))->setCheckable(true);
    action(QStringLiteral("probeMode"))->setCheckable(true);
    action(QStringLiteral("duplicate"))->setAutoRepeat(false);
    connect(action(QStringLiteral("selectAll")), &QAction::triggered, this, &GraphCommandStack::selectAll);
    connect(action(QStringLiteral("deselect")), &QAction::triggered, this, [this] { setSelection({}); });
    connect(action(QStringLiteral("copy")), &QAction::triggered, this, [this] { copySelection(); });
    connect(action(QStringLiteral("paste")), &QAction::triggered, this, [this] { pasteSelection(); });
    connect(action(QStringLiteral("duplicate")), &QAction::triggered, this, [this] { duplicateSelection(); });
    connect(action(QStringLiteral("delete")), &QAction::triggered, this, [this] { deleteSelection(); });
    connect(action(QStringLiteral("undo")), &QAction::triggered, this, [this] { undo(); });
    connect(action(QStringLiteral("redo")), &QAction::triggered, this, [this] { redo(); });
    connect(action(QStringLiteral("fit")), &QAction::triggered, this, &GraphCommandStack::fitRequested);
    const auto align = [this](const QString& id, Alignment direction) {
        connect(action(id), &QAction::triggered, this, [this, direction] { alignSelection(direction); });
    };
    align(QStringLiteral("align_left"), Alignment::left);
    align(QStringLiteral("align_hcenter"), Alignment::horizontalCenter);
    align(QStringLiteral("align_right"), Alignment::right);
    align(QStringLiteral("align_top"), Alignment::top);
    align(QStringLiteral("align_vcenter"), Alignment::verticalCenter);
    align(QStringLiteral("align_bottom"), Alignment::bottom);
    connect(action(QStringLiteral("distribute_h")), &QAction::triggered, this, [this] { distributeSelection(Distribution::horizontal); });
    connect(action(QStringLiteral("distribute_v")), &QAction::triggered, this, [this] { distributeSelection(Distribution::vertical); });
    connect(action(QStringLiteral("auto_layout")), &QAction::triggered, this, [this] { autoLayout(); });
    refreshActions();
}

QAction* GraphCommandStack::action(const QString& name) const { return actions_.value(name, nullptr); }

QList<QAction*> GraphCommandStack::actions() const {
    QList<QAction*> result;
    for (const auto& command : canvasCommands()) result.push_back(action(command.id));
    return result;
}

GraphCommandStack::ShortcutBindings GraphCommandStack::defaultShortcutBindings() {
    ShortcutBindings bindings;
    for (const auto& command : canvasCommands()) bindings.insert(command.id, command.defaults);
    return bindings;
}

QMap<QString, QString> GraphCommandStack::shortcutLabels() {
    QMap<QString, QString> labels;
    for (const auto& command : canvasCommands()) labels.insert(command.id, command.label);
    return labels;
}

QStringList GraphCommandStack::shortcutBindingErrors(const ShortcutBindings& bindings) {
    auto effective = defaultShortcutBindings();
    QStringList errors;
    for (auto it = bindings.cbegin(); it != bindings.cend(); ++it) {
        if (!effective.contains(it.key())) {
            errors.push_back(QStringLiteral("未知画布操作：%1").arg(it.key()));
            continue;
        }
        effective[it.key()] = it.value();
    }
    QMap<QKeySequence, QString> owners;
    for (auto it = effective.cbegin(); it != effective.cend(); ++it) {
        for (const auto& sequence : it.value()) {
            if (sequence.count() != 1) {
                errors.push_back(QStringLiteral("%1：请使用修饰键加单个按键；清空可禁用").arg(it.key()));
                continue;
            }
            const auto key = sequence[0].key();
            if (key == Qt::Key_unknown || key == 0 || key == Qt::Key_Escape ||
                key == Qt::Key_Control || key == Qt::Key_Shift || key == Qt::Key_Alt ||
                key == Qt::Key_Meta || key == Qt::Key_AltGr) {
                errors.push_back(QStringLiteral("%1：快捷键无效，Esc 保留用于取消画布手势").arg(it.key()));
                continue;
            }
            const auto previous = owners.constFind(sequence);
            if (previous != owners.cend() && *previous != it.key()) {
                errors.push_back(QStringLiteral("%1 与 %2 的快捷键冲突：%3")
                                     .arg(*previous, it.key(), sequence.toString(QKeySequence::NativeText)));
            } else {
                owners.insert(sequence, it.key());
            }
        }
    }
    return errors;
}

GraphCommandStack::ShortcutBindings GraphCommandStack::shortcutBindings() const {
    ShortcutBindings bindings;
    for (auto it = actions_.cbegin(); it != actions_.cend(); ++it) bindings.insert(it.key(), it.value()->shortcuts());
    return bindings;
}

bool GraphCommandStack::setShortcutBindings(const ShortcutBindings& bindings, QStringList* errors) {
    const auto problems = shortcutBindingErrors(bindings);
    if (errors) *errors = problems;
    if (!problems.isEmpty()) return false;
    auto effective = defaultShortcutBindings();
    for (auto it = bindings.cbegin(); it != bindings.cend(); ++it) effective[it.key()] = it.value();
    for (auto it = effective.cbegin(); it != effective.cend(); ++it) {
        if (auto* item = action(it.key())) item->setShortcuts(it.value());
    }
    return true;
}

void GraphCommandStack::refreshActions() {
    if (auto* undoAction = action(QStringLiteral("undo"))) undoAction->setEnabled(canUndo());
    if (auto* redoAction = action(QStringLiteral("redo"))) redoAction->setEnabled(canRedo());
    if (auto* copyAction = action(QStringLiteral("copy"))) copyAction->setEnabled(!selection_.isEmpty());
    if (auto* pasteAction = action(QStringLiteral("paste"))) pasteAction->setEnabled(!readOnly_ && !clipboard_.nodes.empty());
    if (auto* deleteAction = action(QStringLiteral("delete"))) deleteAction->setEnabled(!readOnly_ && !selection_.isEmpty());
    if (auto* selectAction = action(QStringLiteral("selectAll"))) selectAction->setEnabled(!graph_.nodes.empty());
    action(QStringLiteral("deselect"))->setEnabled(!selection_.isEmpty());
    action(QStringLiteral("duplicate"))->setEnabled(!readOnly_ && !selection_.isEmpty());
    for (const auto& id : {QStringLiteral("align_left"), QStringLiteral("align_hcenter"), QStringLiteral("align_right"),
                           QStringLiteral("align_top"), QStringLiteral("align_vcenter"), QStringLiteral("align_bottom")})
        action(id)->setEnabled(!readOnly_ && selection_.size() >= 2);
    action(QStringLiteral("distribute_h"))->setEnabled(!readOnly_ && selection_.size() >= 3);
    action(QStringLiteral("distribute_v"))->setEnabled(!readOnly_ && selection_.size() >= 3);
    action(QStringLiteral("auto_layout"))->setEnabled(!readOnly_ && !graph_.nodes.empty());
}

} // namespace ffmpegpp::commands
