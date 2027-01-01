#include "editor_workspace.h"
#include "visual_crop.h"
#include "backend_runtime.h"
#include "runtime_settings.h"
#include "editor_preferences.h"
#include "maintenance_settings.h"
#include "general_settings.h"
#include "mcp_settings.h"
#include "canvas_view.h"
#include "library_panel.hpp"
#include "property_panel.h"
#include "logic_blocks.hpp"
#include "logic_block_dialog.hpp"
#include "gate_engine.hpp"
#include "plugins/plugin_catalog_service.h"
#include <QCoreApplication>
#include <QDir>
#include <QDockWidget>
#include <QFileInfo>
#include <QEvent>
#include <QFutureWatcher>
#include <QInputDialog>
#include <QHelpEvent>
#include <QToolTip>
#include <QJsonDocument>
#include <QMenu>
#include <QMessageBox>
#include <QMimeData>
#include <QSettings>
#include <QTimer>
#include <QUuid>
#include <QVBoxLayout>
#include <QtConcurrent>
#include <algorithm>
#include <utility>

namespace ffmpegpp::app {
namespace {
std::string uid() { return QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString(); }
QString qs(const std::string& s) { return QString::fromStdString(s); }
bool validPluginMetadata(const model::Json& metadata) {
    return metadata.is_object() && metadata.contains("version") && metadata["version"].is_string() &&
        !metadata["version"].get_ref<const std::string&>().empty() && metadata.contains("schema_version") &&
        metadata["schema_version"].is_number_integer() && metadata["schema_version"] > 0;
}
const logic::EnabledPlugin* currentPlugin(const logic::PluginCatalog& catalog, const model::Json& params) {
    const auto envelope = params.find("_plugin");
    if (envelope == params.end() || !validPluginMetadata(*envelope)) return nullptr;
    const auto& env = *envelope;
    for (const auto& plugin : catalog) {
        if (!plugin.pluginId.empty() && !plugin.nodeId.empty() && validPluginMetadata(plugin.definition) &&
            env.value("id", model::Json{}) == plugin.pluginId && env.value("node", model::Json{}) == plugin.nodeId &&
            env["version"] == plugin.definition["version"] && env["schema_version"] == plugin.definition["schema_version"])
            return &plugin;
    }
    return nullptr;
}
QString findBackend() {
    const QString overridePath = qEnvironmentVariable("FFMPEGPP_LIB");
    if (!overridePath.isEmpty()) return overridePath;
#ifdef Q_OS_WIN
    const QString name = "ffmpegpp.dll";
#elif defined(Q_OS_MACOS)
    const QString name = "libffmpegpp.dylib";
#else
    const QString name = "libffmpegpp.so";
#endif
    const QDir bin(QCoreApplication::applicationDirPath());
    for (const auto& dir : {QString("."), QString("../lib/ffmpegpp"), QString("../Frameworks"), QString("../server_cpp")}) {
        const auto candidate = bin.absoluteFilePath(dir + '/' + name);
        if (QFileInfo::exists(candidate)) return QDir::cleanPath(candidate);
    }
    return name;
}
template<class Work, class Done> void background(QObject* owner, Work work, Done done) {
    using Result = decltype(work());
    auto* watcher = new QFutureWatcher<Result>(owner);
    QObject::connect(watcher, &QFutureWatcher<Result>::finished, owner, [watcher, done] {
        const auto result = watcher->result();
        watcher->deleteLater();
        done(result);
    });
    watcher->setFuture(QtConcurrent::run(std::move(work)));
}
}
EditorWorkspace::EditorWorkspace(QWidget* parent, std::shared_ptr<backend::CAbiBackend> sharedBackend)
    : QWidget(parent), commands_(this),
      backend_(sharedBackend ? std::move(sharedBackend) : std::make_shared<backend::CAbiBackend>(findBackend().toStdString())),
      persistence_(backend_.get()) {
    persistence_.setAutosaveWrittenCallback([this](const QString& draft) {
        QSettings settings;
        settings.setValue("editor/lastDraftPath", draft);
        settings.setValue("editor/lastDraftFile", path_);
    });
    setObjectName("editor_workspace");
    canvas_ = new canvas::CanvasView(this);
    canvas_->setObjectName("editor_canvas");
    canvas_->installEventFilter(this);
    auto* layout = new QVBoxLayout(this); layout->setContentsMargins(0,0,0,0); layout->addWidget(canvas_);
    properties_ = new widgets::PropertyPanel(this);
    properties_->hide();
    properties_->setGraph(&propertyGraph_);
    library_ = new widgets::NodeLibraryPanel(this);
    library_->hide();
    canvas_->addActions(commands_.actions());
    connect(commands_.action("probeMode"), &QAction::toggled, this, [](bool enabled) {
        if (!enabled) QToolTip::hideText();
    });
    connect(&commands_, &commands::GraphCommandStack::graphChanged, this, &EditorWorkspace::syncGraph);
    connect(this, &EditorWorkspace::documentIdentityChanged, this, [this] { sourceAnchorIndex_ = 0; });
    connect(&commands_, &commands::GraphCommandStack::selectionChanged, this, &EditorWorkspace::syncSelection);
    connect(&commands_, &commands::GraphCommandStack::fitRequested, canvas_, &canvas::CanvasView::fitToContent);
    connect(canvas_, &canvas::CanvasView::selectionChanged, &commands_, &commands::GraphCommandStack::setSelection);
    connect(canvas_, &canvas::CanvasView::selectedConnectionChanged, this, [this](const QString& id) {
        const bool hasSelection = !id.isEmpty() || !commands_.selection().isEmpty();
        commands_.action("delete")->setEnabled(!documentReadOnly() && hasSelection);
        commands_.action("deselect")->setEnabled(hasSelection);
    });
    connect(commands_.action("deselect"), &QAction::triggered, this, [this] {
        canvas_->setSelectedConnection({});
    });
    connect(commands_.action("delete"), &QAction::triggered, this, [this]{const auto edge=canvas_->selectedConnection();if(!edge.isEmpty())(void)commands_.edit([&](auto& graph){std::erase_if(graph.connections,[&](const auto& c){return qs(c.id)==edge;});});});
    connect(canvas_, &canvas::CanvasView::viewportChanged, this, [this] { library_->setSceneCenter(canvas_->visibleWorldRect().center()); });
    connect(canvas_, &canvas::CanvasView::nodeDropRequested, this, [this](const QByteArray& payload, QPointF world) {
        QMimeData mime; mime.setData(canvas::CanvasView::nodeMimeType, payload); library_->handleCanvasDrop(mime, world);
    });
    connect(library_, &widgets::NodeLibraryPanel::nodeRequested, this, [this](const QString& type, const QVariantMap& params, QPointF p) { const auto request=library_->activeCreationRequestId(); const bool ok=createNode(type,params,p); library_->confirmCreation(request,ok); });
    connect(canvas_, &canvas::CanvasView::nodesMoveRequested, this, [this](const QMap<QString,QPointF>& positions) {
        (void)commands_.moveNodes(positions);
    });
    connect(canvas_, &canvas::CanvasView::blockMoveRequested, this, [this](const QString& id,QPointF d) {
        (void)commands_.edit([&](auto& g) { const auto r=logic::LogicBlockController::moveInGraph(g,id.toStdString(),d.x(),d.y()); if(!r) emit message(qs(r.reason)); });
    });
    connect(canvas_, &canvas::CanvasView::blockCollapseRequested, this, [this](const QString& id,bool collapsed) {
        (void)commands_.edit([&](auto& g) { for(auto& b:g.logicBlocks) if(qs(b.id)==id) (void)logic::LogicBlockController::setCollapsed(b,collapsed); });
    });
    connect(canvas_, &canvas::CanvasView::connectionRequested, this, [this](const auto& from,const auto& to) { connectPorts(from,to); });
    connect(canvas_, &canvas::CanvasView::contextMenuRequested, this, &EditorWorkspace::contextMenu);
    connect(properties_, &widgets::PropertyPanel::cropRequested, this, [this](const QString& path, QSize size, QRect current) {
        const auto revision = properties_->revision();
        const auto source = path;
        const auto rect = selectCrop(this, source, size, current);
        if (rect && !properties_->applyCrop(revision, source, *rect))
            QMessageBox::warning(this, tr("框选区域"), tr("节点已更改或选区超出范围，未修改参数。"));
    });
    // The panel edits a detached graph. Commit its completed mutation as one command.
    // Do not rebuild its controls while their textChanged/checkStateChanged is active.
    connect(properties_, &widgets::PropertyPanel::parametersChanged, this, [this] {
        propertyCommit_=true;
        const auto next=propertyGraph_.deepCopy();
        (void)commands_.edit([&](auto& g){g=next;});
        propertyCommit_=false;
    });
    catalogService_=std::make_shared<plugins::CatalogService>();
    newDocument();
    initializing_=false;
    reloadEditorPreferences(this);
    properties_->setDefaultOutputDirectory(loadRuntimeSettings().defaultOutputDir);
    initializeMaintenance(this);
    initializeGeneralSettings(this);
    initializeMcpSettings(this);
}
EditorWorkspace::~EditorWorkspace() { cancelSourceProbe(); persistence_.cancelAutosave(); }
void EditorWorkspace::cancelSourceProbe() {
    if(sourceProbe_)sourceProbe_->cancel();
    sourceProbe_.reset();
    ++sourceGeneration_;
}
bool EditorWorkspace::eventFilter(QObject* watched,QEvent* event) {
    // Native tooltip events are delayed until the pointer rests. Hovering does
    // not require graph evaluation, cursor tracking timers or canvas redraws.
    if (watched == canvas_ && event->type() == QEvent::ToolTip && commands_.action("probeMode")->isChecked()) {
        auto* help = static_cast<QHelpEvent*>(event);
        const auto point = help->pos();
        if (!(canvas_->miniMapVisible() && canvas_->miniMapRect().contains(point))) {
            if (const auto port = canvas_->hitPort(point)) {
                QToolTip::showText(help->globalPos(), probePort(*port), canvas_, QRect(point - QPoint(9, 9), QSize(19, 19)));
                return true;
            }
        }
        // Non-port tooltips belong to the canvas, including long node names.
        QToolTip::hideText();
    }
    if(watched==canvas_&&event->type()==QEvent::Resize&&library_)library_->setSceneCenter(canvas_->visibleWorldRect().center());
    return QWidget::eventFilter(watched,event);
}
void EditorWorkspace::showEvent(QShowEvent* event) {
    QWidget::showEvent(event);
    if(fitOnShow_){fitOnShow_=false;canvas_->fitToContent();}
}
bool EditorWorkspace::dirty() const {
    return commands_.description() != document_.description || commands_.graph().toJson().dump() != savedJson_;
}
QString EditorWorkspace::backendPath() const { return qs(backend_->libraryPath()); }
void EditorWorkspace::syncGraph() {
    ++generation_;
    canvas_->setGraph(commands_.graph());
    if(!propertyCommit_) {
        propertyGraph_=commands_.graph().deepCopy();
        const auto container=propertyGraph_.extraFields.find("container_sources");
        if(container!=propertyGraph_.extraFields.end()&&container->is_array()){
            QList<qint64> numbers;for(const auto& source:*container)if(source.is_object()&&source.contains("index")&&source["index"].is_number_integer())numbers<<source["index"].get<qint64>();
            properties_->setContainerNumbers(numbers);library_->setContainerContext(true);
        }else{properties_->clearContainerContext();library_->setContainerContext(false);}
        properties_->refresh();
    }
    if (persistence_.description() != commands_.description()) persistence_.setDescription(commands_.description());
    persistence_.setCurrentGraph(commands_.graph().deepCopy());
    // setCurrentGraph arms the debounce timer even for a clean undo baseline
    // or a graph that can no longer be restored under the active draft key.
    if (initializing_ || !canSaveDraft()) persistence_.cancelAutosave();
    syncSourceContext();
    syncSelection();
    if(!propertyCommit_)setPluginCatalog(plugins_);
    emit documentChanged();
}
void EditorWorkspace::syncSelection() {
    canvas_->setSelection(commands_.selection());
    // Filtering hidden gates can be a no-op for the canvas. In that case it
    // emits no signal, but the command selection must still match visible IDs.
    if (commands_.selection() != canvas_->selection()) {
        commands_.setSelection(canvas_->selection());
        return;
    }
    commands_.action("delete")->setEnabled(!documentReadOnly() &&
                                           (!canvas_->selectedConnection().isEmpty() || !commands_.selection().isEmpty()));
    if(!propertyCommit_) properties_->setSelectedNodeIds(commands_.selection().values());
}
void EditorWorkspace::goToSource() {
    std::vector<QString> sources;
    for (const auto& node : commands_.graph().nodes) {
        if (node.type == model::PipelineStepType::start && !node.isGate()) sources.push_back(qs(node.id));
    }
    if (sources.empty()) {
        emit message(localize(QStringLiteral("没有源文件节点")));
        return;
    }
    const auto& id = sources[sourceAnchorIndex_++ % sources.size()];
    canvas_->centerOn(canvas_->nodeRect(id).center());
    commands_.setSelection({id});
}
bool EditorWorkspace::createNode(const QString& type,const QVariantMap& params,QPointF p) {
    if (documentReadOnly()) { emit message(tr("只读文档不能编辑")); return false; }
    if(type.startsWith("block:")) { const auto block=model::logicBlockTypeFromName(type.mid(6).toStdString()); return block && createBlock(*block); }
    const auto json=model::Json::parse(QJsonDocument::fromVariant(params).toJson(QJsonDocument::Compact).toStdString());
    const auto id=uid(); model::PipelineNode node;
    if(type.startsWith("gate:")) {
        const auto gate=model::logicGateFromName(type.mid(5).toStdString()); if(!gate)return false;
        node=logic::LogicGateEngine::createNode(id,*gate,p.x(),p.y(),json);
    } else {
        const auto kind=model::pipelineTypeFromName(type.toStdString());
        if(!kind || *kind==model::PipelineStepType::unknown) { emit message(QCoreApplication::translate("FppUi", "无法创建未知类型")); return false; }
        if (*kind == model::PipelineStepType::plugin && !currentPlugin(plugins_, json)) {
            emit message(QCoreApplication::translate("FppUi", "插件节点不在当前启用目录中或版本不匹配，未添加节点"));
            return false;
        }
        node=model::PipelineNode(id,*kind,json,p.x(),p.y());
    }
    const bool changed=commands_.edit([&](auto& g){g.nodes.push_back(node);});
    if(changed) { commands_.setSelection({qs(id)}); canvas_->setFocus(); }
    return changed;
}
bool EditorWorkspace::connectPorts(const canvas::PortHit& from,const canvas::PortHit& to) {
    const auto reject = [this](const QString& reason) {
        canvas_->setConnectionFeedback(reason);
        emit message(reason);
        return false;
    };
    if (documentReadOnly()) return reject(tr("只读文档不能编辑"));
    if(!from.output || to.output || from.control!=to.control) return reject(QCoreApplication::translate("FppUi", "端口方向或信号类型不兼容"));
    const auto findNode = [this](const QString& id) -> const model::PipelineNode* {
        const auto& nodes = commands_.graph().nodes;
        const auto it = std::find_if(nodes.cbegin(), nodes.cend(), [&](const auto& node) { return qs(node.id) == id; });
        return it == nodes.cend() ? nullptr : &*it;
    };
    const auto* source = findNode(from.nodeId);
    const auto* target = findNode(to.nodeId);
    if (!source || !target) return reject(QCoreApplication::translate("FppUi", "连线端点不存在"));
    if (from.index != 0) return reject(QCoreApplication::translate("FppUi", "源端口编号无效"));
    std::optional<int> gateInputOrder;
    if (to.control && target->isGate()) {
        const auto gate = target->gateType ? model::logicGateFromName(*target->gateType) : std::nullopt;
        const int capacity = gate ? model::logicGateInputCount(*gate) : 0;
        if (!gate || to.index < 0 || to.index >= capacity) return reject(QCoreApplication::translate("FppUi", "逻辑门输入端口编号无效"));
        std::set<int> occupied;
        int nextImplicit = 0;
        for (const auto& edge : commands_.graph().connections) {
            if (edge.toNodeId != target->id || edge.kind != "control") continue;
            int index = 0;
            if (edge.order) index = *edge.order;
            else {
                while (occupied.contains(nextImplicit)) ++nextImplicit;
                index = nextImplicit++;
            }
            if (index >= 0 && index < capacity) occupied.insert(index);
        }
        if (occupied.contains(to.index)) return reject(QCoreApplication::translate("FppUi", "该逻辑门输入端口已连接"));
        gateInputOrder = to.index;
    } else if (to.index != 0) {
        return reject(QCoreApplication::translate("FppUi", "目标端口编号无效"));
    }
    // Persist the selected gate socket as connection order. Named ports remain
    // unsupported by the shared policy and cannot be smuggled through the canvas.
    logic::ConnectionRequest request{from.nodeId.toStdString(),to.nodeId.toStdString(),from.control?"control":"data",std::nullopt,std::nullopt};
    const auto proposal=logic::ConnectionPolicy::propose(commands_.graph(),request,uid(),plugins_);
    if(!proposal.result) return reject(qs(proposal.result.reason));
    canvas_->setConnectionFeedback({});
    return commands_.edit([&](auto& g){
        auto edge=*proposal.connection;
        edge.order=gateInputOrder;
        g.connections.push_back(std::move(edge));
    });
}
bool EditorWorkspace::createBlock(model::LogicBlockType type) {
    std::vector<std::string> ids; QRectF bounds;
    for(const auto& id:commands_.selection()) { ids.push_back(id.toStdString()); const auto r=canvas_->nodeRect(id); bounds=bounds.isNull()?r:bounds.united(r); }
    bounds.adjust(-24,-40,24,24);
    const auto block=logic::LogicBlockController::create(type,uid(),ids,bounds.x(),bounds.y(),bounds.width(),bounds.height());
    logic::LogicBlockResult result;
    const bool changed=commands_.edit([&](auto& g){result=logic::LogicBlockController::createInGraph(g,block);});
    if(!result)emit message(qs(result.reason));
    return changed;
}
void EditorWorkspace::editBlock(const QString& id) {
    const auto& blocks=commands_.graph().logicBlocks;
    const auto it=std::find_if(blocks.begin(),blocks.end(),[&](const auto& b){return qs(b.id)==id;});
    if(it==blocks.end())return;
    logic::LogicBlockEditorDialog dialog(*it,commands_.graph().nodes,this);
    if(dialog.exec()==QDialog::Accepted) (void)commands_.edit([&](auto& g){const auto r=logic::LogicBlockController::replaceInGraph(g,dialog.draft());if(!r)emit message(qs(r.reason));});
}
QString EditorWorkspace::probePort(const canvas::PortHit& port) const {
    const auto& graph = commands_.graph();
    const auto id = port.nodeId.toStdString();
    const auto node = std::ranges::find(graph.nodes, id, &model::PipelineNode::id);
    if (node == graph.nodes.end()) return {};
    if (!port.control) {
        QStringList types;
        if (port.output) {
            if (const auto type = node->outputType()) types << qs(model::mediaTypeName(*type));
        } else {
            for (auto type : node->inputTypes()) types << qs(model::mediaTypeName(type));
        }
        return (port.output ? tr("数据输出 · %1") : tr("数据输入 · %1"))
            .arg(types.isEmpty() ? QStringLiteral("?") : types.join(QStringLiteral(" / ")));
    }
    using Value = logic::LogicValue;
    auto value = Value::unknown;
    if (port.output) {
        value = logic::LogicGateEngine::evaluate(graph, *node);
    } else {
        const auto sources = canvas_->controlSources(port);
        if (sources.isEmpty()) return node->isGate() ? tr("逻辑输入 · 未连接") : tr("使能输入 · 默认启用");
        // Multiple enable inputs are ORed. Do not present an unknown dynamic
        // value as a successful execution or as a known false value.
        value = Value::falseValue;
        for (const auto& source : sources) {
            const auto input = logic::LogicGateEngine::evaluate(graph, source.toStdString());
            if (input == Value::trueValue) { value = input; break; }
            if (input == Value::unknown) value = input;
        }
    }
    const auto symbol = value == Value::unknown ? QStringLiteral("?") :
                        value == Value::trueValue ? QStringLiteral("1") : QStringLiteral("0");
    return (port.output ? tr("控制输出 · 设计值 %1") : tr("控制输入 · 设计值 %1")).arg(symbol);
}
QString EditorWorkspace::designProbe() const {
    QStringList values;
    const auto& graph=commands_.graph();
    for(const auto& id:commands_.selection()){
        const auto node=std::find_if(graph.nodes.begin(),graph.nodes.end(),[&](const auto& item){return qs(item.id)==id;});
        if(node==graph.nodes.end())continue;
        const auto value=logic::LogicGateEngine::evaluate(graph,*node);
        const QString symbol=value==logic::LogicValue::unknown?"?":value==logic::LogicValue::trueValue?"1":"0";
        values<<id+(node->isGate()?QCoreApplication::translate("FppUi", " 输出："):QCoreApplication::translate("FppUi", " 状态输出："))+symbol+QCoreApplication::translate("FppUi", "（设计值）");
        if(!node->isGate()&&node->hasControlInput()){
            std::vector<std::optional<bool>> inputs;
            for(const auto& edge:graph.connections)if(edge.kind=="control"&&edge.toNodeId==node->id){
                const auto input=logic::LogicGateEngine::evaluate(graph,edge.fromNodeId);
                inputs.push_back(input==logic::LogicValue::unknown?std::nullopt:std::optional<bool>(input==logic::LogicValue::trueValue));
            }
            values<<QCoreApplication::translate("FppUi", "使能：")+(inputs.empty()?QCoreApplication::translate("FppUi", "默认启用"):logic::effectiveControlEnable(inputs)?QStringLiteral("启用"):QCoreApplication::translate("FppUi", "禁用"))+QCoreApplication::translate("FppUi", "（设计值，多输入按或组合）");
        }
    }
    return QCoreApplication::translate("FppUi", "静态设计探测（非执行状态）：")+values.join(QStringLiteral("；"));
}
void EditorWorkspace::contextMenu(QPointF world,QPoint global) {
    QMenu menu(this);
    const auto point = canvas_->worldToViewport(world);
    const auto block = canvas_->hitBlock(point);
    const auto node = canvas_->hitNode(point);
    const auto edge = block.isEmpty() && node.isEmpty() ? canvas_->hitConnection(point) : QString{};
    // Right-button panning leaves the previous selection intact. Keep actions
    // for a block header or connection scoped to the object under the cursor.
    if (!block.isEmpty()) {
        if (documentReadOnly()) return;
        menu.addAction(QStringLiteral("编辑逻辑块"),this,[this,block]{editBlock(block);});
        menu.addAction(QStringLiteral("折叠 / 展开逻辑块"),this,[this,block]{(void)commands_.edit([&](auto& g){for(auto& b:g.logicBlocks)if(qs(b.id)==block)(void)logic::LogicBlockController::setCollapsed(b,!logic::LogicBlockController::isCollapsed(b));});});
        menu.addAction(QStringLiteral("删除块框（保留成员）"),this,[this,block]{(void)commands_.edit([&](auto& g){(void)logic::LogicBlockController::removeFromGraph(g,block.toStdString());});});
    } else if (!edge.isEmpty()) {
        if (documentReadOnly()) return;
        menu.addAction(QStringLiteral("删除连接"), this, [this, edge] {
            (void)commands_.edit([&](auto& graph) {
                std::erase_if(graph.connections, [&](const auto& c) { return qs(c.id) == edge; });
            });
        });
    } else {
        if (!node.isEmpty()) {
            if (!commands_.selection().contains(node)) commands_.setSelection({node});
            menu.addAction(QStringLiteral("编辑属性"), this, [this] {
                // The detached editor hosts this panel inside a QStackedWidget in
                // its dock, so the dock is an ancestor rather than its direct parent.
                for (auto* ancestor = properties_->parentWidget(); ancestor;
                     ancestor = ancestor->parentWidget()) {
                    if (auto* dock = qobject_cast<QDockWidget*>(ancestor)) {
                        dock->show();
                        dock->raise();
                        break;
                    }
                }
            });
        }
        menu.addSeparator(); menu.addAction(commands_.action("copy")); menu.addAction(commands_.action("delete"));
        auto* paste=menu.addAction(QStringLiteral("在此处粘贴"));paste->setEnabled(commands_.action("paste")->isEnabled());connect(paste,&QAction::triggered,this,[this,world]{commands_.pasteSelection(world);});
        auto* blocks=menu.addMenu(QStringLiteral("从选区创建逻辑块"));
        blocks->setEnabled(!documentReadOnly());
        for(const auto type:{model::LogicBlockType::loop,model::LogicBlockType::selectiveLoop,model::LogicBlockType::group,model::LogicBlockType::condition})blocks->addAction(qs(logic::LogicBlockController::chineseName(type)),this,[this,type]{createBlock(type);});
        menu.addAction(QStringLiteral("静态设计探测（非执行状态）"),this,[this]{emit message(designProbe());})->setObjectName("action_design_probe");
    }
    translateWidgetTree(&menu);
    menu.exec(global);
}
void EditorWorkspace::setPluginCatalog(const logic::PluginCatalog& catalog) {
    plugins_=catalog;
    QVector<widgets::NodeLibraryEntry> entries;
    for(const auto& plugin:plugins_) {
        if(!validPluginMetadata(plugin.definition)||plugin.pluginId.empty()||plugin.nodeId.empty())continue;
        const auto key=QStringLiteral("plugin:%1:%2").arg(qs(plugin.pluginId),qs(plugin.nodeId));
        model::Json envelope={{"_plugin",{{"id",plugin.pluginId},{"node",plugin.nodeId},{"version",plugin.definition.value("version",std::string{})},{"schema_version",plugin.definition.value("schema_version",1)},{"snapshot",plugin.definition}}},{"values",model::Json::object()}};
        for(const auto& field:plugin.definition.value("fields",model::Json::array()))if(field.is_object()&&field.contains("key")&&field["key"].is_string()&&field.contains("default"))envelope["values"][field["key"].get<std::string>()]=field["default"];
        const auto doc = QJsonDocument::fromJson(QByteArray::fromStdString(envelope.dump()));
        if (!doc.isObject()) continue;
        const auto name = plugin.definition.find("name");
        const auto label = name != plugin.definition.end() && name->is_string() ? qs(name->get_ref<const std::string&>()) : qs(plugin.nodeId);
        const auto availability = localize(plugin.definition.contains("host_action")
            ? QStringLiteral("当前启用插件宿主节点")
            : QStringLiteral("可编辑和保存，当前 Qt 任务队列尚不支持执行 WASM 节点。"));
        entries.push_back({key,"plugin",label,qs(plugin.nodeId),availability,"plugin",doc.toVariant().toMap(),{}});
    }
    library_->setPluginEntries(entries);
    for(const auto& node:commands_.graph().nodes) {
        if(node.type!=model::PipelineStepType::plugin)continue;
        const auto* plugin = currentPlugin(plugins_, node.params);
        properties_->setPluginFields(qs(node.id), plugin ? plugin->definition.value("fields", model::Json::array()) : model::Json::array(), plugin != nullptr,
                                     plugin && plugin->definition.value("editor", model::Json{}) == "visual_crop");
    }
}
void EditorWorkspace::syncSourceContext() {
    const auto& graph=commands_.graph();
    model::Json context={{"document",graph.documentId.value_or("")},{"sources",model::Json::array()}};
    const model::PipelineNode* source=nullptr;
    for(const auto& node:graph.nodes)if(node.type==model::PipelineStepType::start&&!node.isGate()){
        if(!source)source=&node;
        context["sources"].push_back({{"id",node.id},{"path",node.params.value("source_path",model::Json{})},{"metadata",node.params.value("source_metadata",model::Json{})},{"media",node.params.value("file_media_type",model::Json{})}});
    }
    const auto container=graph.extraFields.find("container_sources");
    const bool isContainer=container!=graph.extraFields.end()&&container->is_array();
    if(isContainer)context["container"]=*container;
    const auto serialized=context.dump();
    if(serialized==sourceContext_)return;
    sourceContext_=serialized;cancelSourceProbe();
    sourcePath_.clear();properties_->setSourcePath({});properties_->clearSourceMediaMetadata();properties_->clearContainerContext();
    library_->setContainerContext(isContainer);library_->setSourceMediaType(std::nullopt);
    if(isContainer){
        QList<qint64> numbers;for(const auto& record:*container)if(record.is_object()&&record.contains("index")&&record["index"].is_number_integer())numbers<<record["index"].get<qint64>();
        properties_->setContainerNumbers(numbers);
        return;
    }
    if(!source)return;
    if(source->params.contains("source_path")&&source->params["source_path"].is_string())sourcePath_=qs(source->params["source_path"].get<std::string>());
    properties_->setSourcePath(sourcePath_);
    if(source->params.contains("file_media_type")&&source->params["file_media_type"].is_string())library_->setSourceMediaType(model::mediaTypeFromName(source->params["file_media_type"].get<std::string>()));
    const auto data=source->params.find("source_metadata");
    if(data==source->params.end()||!data->is_object())return;
    widgets::SourceMediaMetadata metadata;
    if(data->contains("duration")&&(*data)["duration"].is_number())metadata.durationSeconds=(*data)["duration"].get<double>();
    if(data->contains("width")&&(*data)["width"].is_number_integer())metadata.width=(*data)["width"].get<int>();
    if(data->contains("height")&&(*data)["height"].is_number_integer())metadata.height=(*data)["height"].get<int>();
    // Native probe has no exact frame count. Never infer it from fps and duration.
    properties_->setSourceMediaMetadata(metadata);
}
void EditorWorkspace::setSource(const QString& path,bool container) {
    if (documentReadOnly()) { emit message(tr("只读文档不能编辑")); return; }
    if (path_.isEmpty() && document_.graph.extraFields.contains("container_sources")) {
        emit message(tr("容器源文件固定，请新建图文档或另存为独立文档后再更改"));
        return;
    }
    if (!mediaId_.isEmpty() && path != sourcePath_) { emit message(QCoreApplication::translate("FppUi", "项目素材源路径固定；请在项目媒体页更改素材")); return; }
    cancelSourceProbe();
    (void)commands_.edit([&](auto& g){
        if(!container)g.extraFields.erase("container_sources");
        for(auto& n:g.nodes)if(n.type==model::PipelineStepType::start&&!n.isGate()){
            n.params["source_path"]=path.toStdString();n.params["filepath"]=path.toStdString();n.params["filename"]=QFileInfo(path).fileName().toStdString();
            n.params.erase("source_metadata");n.params.erase("file_media_type");n.params.erase("media_type");
        }
    });
    const auto token=sourceGeneration_;
    if(path.isEmpty()||sourcePath_!=path)return;
    const auto backend=backend_;
    const auto settings = loadRuntimeSettings();
    const auto context=sourceProbe_=std::make_shared<RuntimeRequestContext>();
    background(this,[backend,path,settings,context]{return probeRuntimePath(backend,path,settings,context);},[this,path,token](const model::Json& reply){
        if(token!=sourceGeneration_||sourcePath_!=path)return;
        if(!reply.is_object()||!reply.value("success",false)||!reply.contains("data")||!reply["data"].is_object()){emit message(QCoreApplication::translate("FppUi", "源文件探测失败，范围保持未知：")+qs(reply.is_object()?reply.value("error",std::string{}):std::string{}));return;}
        const auto& data=reply["data"];
        const auto media=model::mediaTypeFromName(data.value("media_type",std::string{}));
        (void)commands_.edit([&](auto& graph){for(auto& n:graph.nodes)if(n.type==model::PipelineStepType::start&&!n.isGate()){n.params["source_metadata"]=data;if(media)n.params["file_media_type"]=model::mediaTypeName(*media);}});
        emit message(QCoreApplication::translate("FppUi", "源文件信息已由真实后端读取（参数预览，未执行流程）"));
    });
}
void EditorWorkspace::setContainerSources(const QStringList& paths) {
    if (busy_ || paths.isEmpty() || paths.contains(QString{})) return;
    using persistence::PersistenceService;
    auto sources = model::Json::array();
    for (qsizetype i = 0; i < paths.size(); ++i)
        sources.push_back({{"index", i + 1}, {"path", paths[i].toStdString()}});
    const auto key = containerDraftKey(sources);
    PersistenceService candidate;
    if (!candidate.setAutosaveIdentity("container", key)) { emit message(qs(candidate.lastError().message)); return; }
    if (rejectOccupiedPath(candidate.autosavePath())) return;
    // For the active container, keeping or discarding edits changes the very
    // draft we would restore. Resolve that choice before reading the file.
    const bool sameContainer = candidate.autosavePath() == persistence_.autosavePath();
    if (sameContainer && !confirmDiscard()) return;
    bool restore = false;
    if (candidate.hasAutosave()) {
        const auto answer = QMessageBox::question(this, QCoreApplication::translate("FppUi", "恢复草稿"),
            QCoreApplication::translate("FppUi", "这组容器文件有自动草稿，是否恢复？选择 No 从空白容器开始，下次编辑时将更新草稿。"),
            QMessageBox::Yes | QMessageBox::No | QMessageBox::Cancel, QMessageBox::Yes);
        if (answer == QMessageBox::Cancel) return;
        restore = answer == QMessageBox::Yes;
        if (restore && (!candidate.restoreAutosave() ||
                        candidate.currentGraph().extraFields.value("container_sources", model::Json{}) != sources)) {
            emit message(QStringLiteral("容器草稿无效或源文件顺序不匹配，已保留原草稿和当前图"));
            return;
        }
    }
    if (!sameContainer && !confirmDiscard()) return;
    // The modal prompts above can process a tab change before the switch.
    if (rejectOccupiedPath(candidate.autosavePath())) return;
    if (!persistence_.setAutosaveIdentity("container", key)) { emit message(qs(persistence_.lastError().message)); return; }

    // Establish the selected files as the clean undo baseline. Initializing or
    // restoring a container must not schedule a write over the existing draft.
    auto next = blankDocument();
    next.graph.extraFields["container_sources"] = std::move(sources);
    replaceDocument(std::move(next), {}, {}, false);
    if (restore) {
        (void)commands_.edit([&](auto& graph) { graph = candidate.currentGraph().deepCopy(); }, candidate.description());
        persistence_.cancelAutosave();
        canvas_->fitToContent();
        emit message(QCoreApplication::translate("FppUi", "已恢复容器自动草稿，尚未正式保存"));
    } else {
        emit message(QCoreApplication::translate("FppUi", "容器编辑：组合节点走专门任务路径，保存图不代表整图已执行"));
    }
    const auto token = sourceGeneration_;
    const auto backend=backend_;
    const auto settings = loadRuntimeSettings();
    const auto context=sourceProbe_=std::make_shared<RuntimeRequestContext>();
    background(this, [backend, paths, settings, context] {
        std::set<model::MediaType> kinds;
        bool complete = true;
        for (const auto& reply : probeRuntimePaths(backend, paths, settings, context)) {
            if (!reply.is_object() || !reply.value("success", false) || !reply.contains("data") || !reply["data"].is_object()) { complete = false; continue; }
            const auto kind = model::mediaTypeFromName(reply["data"].value("media_type", std::string{}));
            if (kind) kinds.insert(*kind); else complete = false;
        }
        return std::make_pair(complete, kinds);
    }, [this, token](const auto& result) {
        if (token != sourceGeneration_) return;
        library_->setSourceMediaTypes(result.first ? result.second : std::set<model::MediaType>{});
        if (!result.first) emit message(QCoreApplication::translate("FppUi", "部分容器源探测失败，显示可用过滤保持未知"));
    });
}

// Aggregates the existing policies without constructing calls or mutating the editor.
QStringList EditorWorkspace::taskValidationErrors() const {
    const auto& graph = commands_.graph();
    QStringList errors;
    const auto add = [&](const QString& subject, const QString& rule, const QString& reason) {
        errors << QStringLiteral("%1 [%2]：%3").arg(subject, rule, reason);
    };
    for (const auto& error : persistence::PersistenceService::validateDocument(graph))
        add(QCoreApplication::translate("FppUi", "文档"), QCoreApplication::translate("FppUi", "完整性"), qs(error));
    if (!errors.isEmpty()) return errors;
    if (document_.readOnly || document_.formatVersion > 3 ||
        (graph.extraFields.contains("_fppx3_read_only") && graph.extraFields["_fppx3_read_only"] != false))
        add(QCoreApplication::translate("FppUi", "文档"), QCoreApplication::translate("FppUi", "只读能力"), QCoreApplication::translate("FppUi", "包含不支持的能力或扩展，不能用于执行计划"));
    if (graph.nodes.empty()) add(QCoreApplication::translate("FppUi", "整图"), QCoreApplication::translate("FppUi", "节点"), QCoreApplication::translate("FppUi", "画布为空，请添加节点"));

    std::map<std::string, const model::PipelineNode*> nodes;
    std::map<std::string, std::vector<const model::Connection*>> incoming, outgoing;
    std::map<std::string, std::size_t> degree;
    std::vector<std::string> starts, ordered;
    bool hasOutput = false;
    const auto label = [](const model::PipelineNode& node) {
        const auto* descriptor = model::NodeCatalog::find(node.type);
        const auto name = node.params.find("node_name");
        const auto title = name != node.params.end() && name->is_string() ? qs(name->get<std::string>())
            : descriptor ? qs(descriptor->label) : qs(model::pipelineTypeName(node.type));
        return QCoreApplication::translate("FppUi", "节点 %1 (%2)").arg(title, qs(node.id));
    };
    for (const auto& node : graph.nodes) {
        nodes[node.id] = &node;
        degree[node.id] = 0;
        if (!node.isGate() && node.type == model::PipelineStepType::start) starts.push_back(node.id);
        if (!node.isGate() && node.type == model::PipelineStepType::output) hasOutput = true;
    }
    if (starts.empty()) add(QCoreApplication::translate("FppUi", "整图"), QCoreApplication::translate("FppUi", "源节点"), QCoreApplication::translate("FppUi", "缺少源文件节点"));
    if (!hasOutput) add(QCoreApplication::translate("FppUi", "整图"), QCoreApplication::translate("FppUi", "输出节点"), QCoreApplication::translate("FppUi", "缺少输出节点"));
    // Recheck each persisted edge with itself removed: otherwise the insertion
    // policy would report every saved edge as a duplicate of itself.
    auto withoutEdge = graph.deepCopy();
    for (std::size_t i = 0; i < graph.connections.size(); ++i) {
        const auto& edge = graph.connections[i];
        withoutEdge.connections.erase(withoutEdge.connections.begin() + static_cast<std::ptrdiff_t>(i));
        const auto result = logic::ConnectionPolicy::validate(withoutEdge,
            {edge.fromNodeId, edge.toNodeId, edge.kind, edge.fromPort, edge.toPort}, plugins_);
        withoutEdge.connections.insert(withoutEdge.connections.begin() + static_cast<std::ptrdiff_t>(i), edge);
        if (!result) add(QCoreApplication::translate("FppUi", "连线 %1 (%2 → %3)").arg(qs(edge.id), qs(edge.fromNodeId), qs(edge.toNodeId)),
                         QCoreApplication::translate("FppUi", "连线策略"), qs(result.reason));
        ++degree[edge.toNodeId];
        if (edge.kind == "data") {
            incoming[edge.toNodeId].push_back(&edge);
            outgoing[edge.fromNodeId].push_back(&edge);
        }
    }
    // Original graph executor topology/plan checks, no media executor or backend calls.
    std::map<std::string, std::vector<std::string>> allOutgoing;
    for (const auto& edge : graph.connections) allOutgoing[edge.fromNodeId].push_back(edge.toNodeId);
    for (const auto& [id, count] : degree) if (count == 0) ordered.push_back(id);
    for (std::size_t i = 0; i < ordered.size(); ++i)
        for (const auto& next : allOutgoing[ordered[i]]) if (--degree[next] == 0) ordered.push_back(next);
    if (ordered.size() != nodes.size()) add(QCoreApplication::translate("FppUi", "整图"), QCoreApplication::translate("FppUi", "拓扑"), QCoreApplication::translate("FppUi", "存在循环连线"));
    std::optional<QList<qint64>> containerNumbers;
    const auto container = graph.extraFields.find("container_sources");
    if (container != graph.extraFields.end() && container->is_array()) {
        containerNumbers.emplace();
        for (const auto& item : *container)
            if (item.is_object() && item.contains("index") && item["index"].is_number_integer())
                containerNumbers->push_back(item["index"].get<qint64>());
    }
    std::map<std::string, widgets::SourceMediaMetadata> outputMetadata;
    // Include cyclic nodes for local field diagnostics, but never propagate their context.
    auto fieldOrder = ordered;
    for (const auto& node : graph.nodes)
        if (degree[node.id] != 0) fieldOrder.push_back(node.id);
    for (const auto& id : fieldOrder) {
        const auto& node = *nodes.at(id);
        const auto subject = label(node);
        if (node.type == model::PipelineStepType::unknown)
            add(subject, QCoreApplication::translate("FppUi", "支持类型"), QCoreApplication::translate("FppUi", "未知节点类型可保存，但不能执行"));
        if (node.isGate() && (!node.gateType || !model::logicGateFromName(*node.gateType)))
            add(subject, QCoreApplication::translate("FppUi", "逻辑门类型"), QCoreApplication::translate("FppUi", "逻辑门类型缺失或未知，不能执行"));
        if (!node.isGate()) {
            if (node.type != model::PipelineStepType::start && incoming[id].empty())
                add(subject, QCoreApplication::translate("FppUi", "数据输入"), QCoreApplication::translate("FppUi", "没有输入连线"));
            if (incoming[id].size() > 1)
                add(subject, QCoreApplication::translate("FppUi", "数据输入"), QCoreApplication::translate("FppUi", "仅支持单输入串联，多路合并请用容器组合节点"));
            if (node.type != model::PipelineStepType::output && outgoing[id].empty())
                add(subject, QCoreApplication::translate("FppUi", "数据输出"), QCoreApplication::translate("FppUi", "没有输出连线"));
        }
        widgets::SourceMediaMetadata metadata;
        if (incoming[id].size() == 1 && degree[id] == 0)
            metadata = outputMetadata[incoming[id].front()->fromNodeId];
        if (node.isGate()) {
            if (node.type == model::PipelineStepType::plugin)
                add(subject, QCoreApplication::translate("FppUi", "插件身份"), QCoreApplication::translate("FppUi", "插件媒体节点不能冒充逻辑门"));
            continue;
        }
        auto fields = widgets::NodeFormSchema::fields(node, metadata);
        if (node.type == model::PipelineStepType::plugin) {
            const auto* entry = currentPlugin(plugins_, node.params);
            if (!entry)
                add(subject, QCoreApplication::translate("FppUi", "插件目录"), qs(logic::ConnectionPolicy::chineseReason(logic::ConnectionErrorCode::pluginUnavailable)));
            else fields = widgets::NodeFormSchema::pluginFields(entry->definition.value("fields", model::Json::array()));
        }
        for (const auto& field : fields) {
            if (!activeTaskField(node, field, fields, metadata)) continue;
            const auto value = widgets::NodeFormSchema::value(node, field);
            auto error = widgets::NodeFormSchema::validate(field, value);
            if (field.kind == widgets::FieldKind::json && value.is_string()) error = QStringLiteral("请输入有效 JSON");
            if (error.isEmpty()) error = widgets::NodeFormSchema::validateContext(node, field, metadata, containerNumbers);
            if (!error.isEmpty()) add(subject, field.label + " / " + qs(field.key), error);
        }
        if (degree[id] == 0) outputMetadata[id] = taskOutputMetadata(node, metadata);
    }
    for (const auto& block : graph.logicBlocks) {
        const auto result = logic::LogicBlockController::validateMembers(graph, block);
        if (!result) add(QCoreApplication::translate("FppUi", "逻辑块 %1 (%2)").arg(qs(block.name), qs(block.id)), QCoreApplication::translate("FppUi", "参数与归属"), qs(result.reason));
    }
    if (ordered.size() == nodes.size()) {
        constexpr std::size_t maxReferences = 100000;
        std::map<std::string, std::size_t> outputs;
        std::size_t references = 0;
        for (auto it = ordered.rbegin(); it != ordered.rend(); ++it) {
            const auto& node = *nodes.at(*it);
            if (node.isGate()) continue;
            auto& count = outputs[*it];
            count = node.type == model::PipelineStepType::output ? 1 : 0;
            for (const auto* edge : outgoing[*it]) count = std::min(maxReferences + 1, count + outputs[edge->toNodeId]);
            if (node.type != model::PipelineStepType::start && node.type != model::PipelineStepType::output)
                references = std::min(maxReferences + 1, references + count);
        }
        if (references > maxReferences) add(QCoreApplication::translate("FppUi", "整图"), QCoreApplication::translate("FppUi", "计划预算"), QCoreApplication::translate("FppUi", "执行计划过大，请减少输出分支或拆分节点图"));
        for (const auto& id : starts)
            if (outputs[id] == 0) add(label(*nodes.at(id)), QCoreApplication::translate("FppUi", "输出可达性"), QCoreApplication::translate("FppUi", "源文件节点未连接到输出节点"));
    }
    return errors;
}

void EditorWorkspace::refreshPlugins(const QString& root,bool enabled) {
    const auto stamp=++catalogGeneration_;
    setPluginCatalog({});catalogService_->clear();
    if(!enabled){emit message(tr("插件已停用，缓存快照不提供编辑或连接资格"));emit operationFinished(true);return;}
    const auto backend=backend_;const auto provider=catalogService_;
    plugins::CatalogOptions options;options.featureEnabled=true;options.root=root.toStdString();options.locale=effectivePluginLanguage().toStdString();
    const auto runtime = loadRuntimeSettings();
    background(this,[backend,provider,options,runtime]{
        const auto configured = configureRuntimeBackend(backend, runtime);
        if (!configured.is_object() || !configured.value("success", false)) {
            auto failed = provider->refresh(nullptr, options);
            const auto reason = configured.is_object() ? configured.value("error", std::string("后端环境配置失败")) : std::string("后端环境配置失败");
            failed.diagnostics.push_back({{}, "runtime_configuration_failed", reason});
            return failed;
        }
        return provider->refresh(backend.get(),options);
    },[this,stamp](const plugins::CatalogSnapshot& snapshot){
        if(stamp!=catalogGeneration_)return;
        logic::PluginCatalog catalog;for(const auto& entry:snapshot.entries){auto definition=entry.definition;definition["version"]=entry.pluginVersion;catalog.push_back({entry.pluginId,entry.nodeId,std::move(definition)});}
        setPluginCatalog(catalog);
        QStringList messages;
        if (!catalog.empty() || snapshot.diagnostics.empty())
            messages << tr("已验证 %1 个启用插件节点").arg(catalog.size());
        for (const auto& issue : snapshot.diagnostics) {
            const auto reason = issue.code == "root_required" ? tr("请选择已有的插件安装根目录。") : qs(issue.message);
            messages << (issue.pluginId.empty() ? reason : qs(issue.pluginId) + QStringLiteral(": ") + reason);
        }
        emit message(messages.join(applicationLanguage() == "en" ? QStringLiteral("; ") : QStringLiteral("；")));
        emit operationFinished(snapshot.diagnostics.empty());
    });
}

}
