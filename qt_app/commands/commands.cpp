#include "commands.hpp"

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

bool isHorizontal(GraphCommandStack::Alignment alignment) {
    return alignment == GraphCommandStack::Alignment::left ||
           alignment == GraphCommandStack::Alignment::right ||
           alignment == GraphCommandStack::Alignment::horizontalCenter;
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
        clipboardNodes_.clear();
        clipboardConnections_.clear();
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

bool GraphCommandStack::copySelection() {
    if (selection_.isEmpty()) return false;
    clipboardNodes_.clear();
    clipboardConnections_.clear();

    for (const auto& node : graph_.nodes) {
        if (selection_.contains(qString(node.id))) clipboardNodes_.push_back(node.deepCopy());
    }
    if (clipboardNodes_.empty()) {
        pasteRound_ = 0;
        refreshActions();
        return false;
    }
    for (const auto& edge : graph_.connections) {
        if (selection_.contains(qString(edge.fromNodeId)) &&
            selection_.contains(qString(edge.toNodeId))) {
            clipboardConnections_.push_back(edge.deepCopy());
        }
    }
    pasteRound_ = 0;
    refreshActions();
    return true;
}

bool GraphCommandStack::pasteSelection(std::optional<QPointF> targetTopLeft) {
    if (readOnly_ || clipboardNodes_.empty()) return false;

    double minX = clipboardNodes_.front().x;
    double minY = clipboardNodes_.front().y;
    for (const auto& node : clipboardNodes_) {
        minX = std::min(minX, node.x);
        minY = std::min(minY, node.y);
    }

    QPointF delta;
    if (targetTopLeft) {
        delta = *targetTopLeft - QPointF(minX, minY);
    } else {
        ++pasteRound_;
        delta = QPointF(40.0 * pasteRound_, 40.0 * pasteRound_);
    }

    QSet<QString> usedNodeIds = graphNodeIds(graph_);
    QMap<QString, QString> idMap;
    std::vector<model::PipelineNode> newNodes;
    newNodes.reserve(clipboardNodes_.size());
    for (const auto& source : clipboardNodes_) {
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
    newConnections.reserve(clipboardConnections_.size());
    for (const auto& edge : clipboardConnections_) {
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
            const auto removed = std::erase_if(block.childNodeIds, [&](const std::string& child) {
                return deleted.contains(qString(child));
            });
            if (removed == 0 || block.childNodeIds.empty()) continue;
            double left = std::numeric_limits<double>::infinity();
            double top = std::numeric_limits<double>::infinity();
            double right = -std::numeric_limits<double>::infinity();
            double bottom = -std::numeric_limits<double>::infinity();
            for (const auto& node : graph.nodes) {
                if (std::find(block.childNodeIds.begin(), block.childNodeIds.end(), node.id) == block.childNodeIds.end()) continue;
                const auto size = nodeSize(node, {});
                left = std::min(left, node.x);
                top = std::min(top, node.y);
                right = std::max(right, node.x + size.width());
                bottom = std::max(bottom, node.y + size.height());
            }
            if (!std::isfinite(left) || !std::isfinite(top)) continue;
            constexpr double padding = 20.0;
            constexpr double header = 20.0;
            block.x = left - padding;
            block.y = top - padding - header;
            block.width = right - left + 2 * padding;
            block.height = bottom - top + 2 * padding + header;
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

    return edit([&](model::PipelineGraph& graph) {
        for (auto& node : graph.nodes) {
            if (!selection_.contains(qString(node.id))) continue;
            const auto size = nodeSize(node, nodeSizes);
            if (isHorizontal(alignment)) {
                switch (alignment) {
                case Alignment::left: node.x = left; break;
                case Alignment::right: node.x = right - size.width(); break;
                case Alignment::horizontalCenter: node.x = centerX - size.width() / 2.0; break;
                default: break;
                }
            } else {
                switch (alignment) {
                case Alignment::top: node.y = top; break;
                case Alignment::bottom: node.y = bottom - size.height(); break;
                case Alignment::verticalCenter: node.y = centerY - size.height() / 2.0; break;
                default: break;
                }
            }
        }
    });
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
    const QMap<QString, double> positions = [&] {
        QMap<QString, double> result;
        double cursor = start;
        for (const auto* node : nodes) {
            result.insert(qString(node->id), cursor);
            const auto size = nodeSize(*node, nodeSizes);
            cursor += (horizontal ? size.width() : size.height()) + gap;
        }
        return result;
    }();

    return edit([&](model::PipelineGraph& graph) {
        for (auto& node : graph.nodes) {
            const auto id = qString(node.id);
            if (!positions.contains(id)) continue;
            if (horizontal) node.x = positions.value(id);
            else node.y = positions.value(id);
        }
    });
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
    if (layers.isEmpty()) return layers;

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
        for (const auto& id : layer) {
            auto it = std::find_if(graph_.nodes.begin(), graph_.nodes.end(), [&](const auto& node) {
                return qString(node.id) == id;
            });
            if (it != graph_.nodes.end()) layerHeight += nodeSize(*it, nodeSizes).height();
        }
        double y = spawnCenter.y() - (layerHeight + static_cast<double>(layer.size()) * gapY) / 2.0;
        for (const auto& id : layer) {
            auto it = std::find_if(graph_.nodes.begin(), graph_.nodes.end(), [&](const auto& node) {
                return qString(node.id) == id;
            });
            if (it == graph_.nodes.end()) continue;
            positions.insert(id, QPointF(snap(startX + static_cast<double>(column) * gapX), snap(y)));
            y += nodeSize(*it, nodeSizes).height() + gapY;
        }
    }

    (void)edit([&](model::PipelineGraph& graph) {
        for (auto& node : graph.nodes) {
            const auto id = qString(node.id);
            if (!positions.contains(id)) continue;
            const auto point = positions.value(id);
            node.x = point.x();
            node.y = point.y();
        }
    });
    emit fitRequested();
    return layers;
}

void GraphCommandStack::createActions() {
    const auto add = [this](const QString& id, const QString& label, const QStringList& shortcuts) {
        auto* item = new QAction(label, this);
        item->setObjectName(id);
        item->setShortcutContext(Qt::WidgetShortcut);
        QList<QKeySequence> keys;
        for (const auto& key : shortcuts) keys.push_back(QKeySequence(key));
        item->setShortcuts(keys);
        actions_.insert(id, item);
        return item;
    };

    // Qt maps ControlModifier to the Command key on macOS. Keep exact combinations
    // so additional Shift/Alt/Meta modifiers cannot trigger graph edits.
    auto* selectAllAction = add(QStringLiteral("selectAll"), QStringLiteral("全选"), {QStringLiteral("Ctrl+A")});
    auto* copyAction = add(QStringLiteral("copy"), QStringLiteral("复制"), {QStringLiteral("Ctrl+C")});
    auto* pasteAction = add(QStringLiteral("paste"), QStringLiteral("粘贴"), {QStringLiteral("Ctrl+V")});
    auto* deleteAction = add(QStringLiteral("delete"), QStringLiteral("删除"), {QStringLiteral("Delete")});
    auto* undoAction = add(QStringLiteral("undo"), QStringLiteral("撤销"), {QStringLiteral("Ctrl+Z")});
    auto* redoAction = add(QStringLiteral("redo"), QStringLiteral("重做"), {QStringLiteral("Ctrl+Shift+Z"), QStringLiteral("Ctrl+Y")});
    auto* fitAction = add(QStringLiteral("fit"), QStringLiteral("适应画布"), {QStringLiteral("F")});
    auto* hideLogicAction = add(QStringLiteral("hideLogic"), QStringLiteral("隐藏逻辑部分"), {});
    hideLogicAction->setCheckable(true);
    add(QStringLiteral("probeMode"), QStringLiteral("端口探测"), {})->setCheckable(true);

    connect(selectAllAction, &QAction::triggered, this, &GraphCommandStack::selectAll);
    connect(copyAction, &QAction::triggered, this, [this] { copySelection(); });
    connect(pasteAction, &QAction::triggered, this, [this] { pasteSelection(); });
    connect(deleteAction, &QAction::triggered, this, [this] { deleteSelection(); });
    connect(undoAction, &QAction::triggered, this, [this] { undo(); });
    connect(redoAction, &QAction::triggered, this, [this] { redo(); });
    connect(fitAction, &QAction::triggered, this, &GraphCommandStack::fitRequested);
    refreshActions();
}

QAction* GraphCommandStack::action(const QString& name) const { return actions_.value(name, nullptr); }

QList<QAction*> GraphCommandStack::actions() const {
    QList<QAction*> result;
    for (const auto& name : {QStringLiteral("selectAll"), QStringLiteral("copy"), QStringLiteral("paste"),
                             QStringLiteral("delete"), QStringLiteral("undo"), QStringLiteral("redo"), QStringLiteral("fit"),
                             QStringLiteral("hideLogic"), QStringLiteral("probeMode")}) {
        if (auto* item = actions_.value(name, nullptr)) result.push_back(item);
    }
    return result;
}

GraphCommandStack::ShortcutBindings GraphCommandStack::defaultShortcutBindings() {
    return {
        {QStringLiteral("selectAll"), {QKeySequence(QStringLiteral("Ctrl+A"))}},
        {QStringLiteral("copy"), {QKeySequence(QStringLiteral("Ctrl+C"))}},
        {QStringLiteral("paste"), {QKeySequence(QStringLiteral("Ctrl+V"))}},
        {QStringLiteral("delete"), {QKeySequence(QStringLiteral("Delete"))}},
        {QStringLiteral("undo"), {QKeySequence(QStringLiteral("Ctrl+Z"))}},
        {QStringLiteral("redo"), {QKeySequence(QStringLiteral("Ctrl+Shift+Z")), QKeySequence(QStringLiteral("Ctrl+Y"))}},
        {QStringLiteral("fit"), {QKeySequence(QStringLiteral("F"))}},
        {QStringLiteral("hideLogic"), {}},
        {QStringLiteral("probeMode"), {}}
    };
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
    if (auto* pasteAction = action(QStringLiteral("paste"))) pasteAction->setEnabled(!readOnly_ && !clipboardNodes_.empty());
    if (auto* deleteAction = action(QStringLiteral("delete"))) deleteAction->setEnabled(!readOnly_ && !selection_.isEmpty());
    if (auto* selectAction = action(QStringLiteral("selectAll"))) selectAction->setEnabled(!graph_.nodes.empty());
}

} // namespace ffmpegpp::commands
