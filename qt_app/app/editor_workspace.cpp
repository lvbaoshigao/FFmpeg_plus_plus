#include "editor_workspace.h"
#include "backend_runtime.h"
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

namespace ffmpegpp::app {
namespace {
std::string uid() { return QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString(); }
QString qs(const std::string& s) { return QString::fromStdString(s); }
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
model::Json probePath(const std::shared_ptr<backend::CAbiBackend>& backend,const QString& path) {
    if(!ensureBackend(backend))return model::Json{{"error","无法加载真实后端"}};
    const model::Json request={{"id",uid()},{"action","probe"},{"params",{{"filepath",path.toStdString()}}}};
    const auto reply=backend->request(request.dump()).get();
    if(!reply.ok())return model::Json{{"error",reply.failure()->message}};
    return model::Json::parse(reply.value()->json,nullptr,false);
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
EditorWorkspace::EditorWorkspace(QWidget* parent)
    : QWidget(parent), commands_(this), backend_(std::make_shared<backend::CAbiBackend>(findBackend().toStdString())), persistence_(backend_.get()) {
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
    connect(&commands_, &commands::GraphCommandStack::graphChanged, this, &EditorWorkspace::syncGraph);
    connect(&commands_, &commands::GraphCommandStack::selectionChanged, this, &EditorWorkspace::syncSelection);
    connect(&commands_, &commands::GraphCommandStack::fitRequested, canvas_, &canvas::CanvasView::fitToContent);
    connect(canvas_, &canvas::CanvasView::selectionChanged, &commands_, &commands::GraphCommandStack::setSelection);
    connect(canvas_, &canvas::CanvasView::selectedConnectionChanged, this, [this](const QString& id){commands_.action("delete")->setEnabled(!id.isEmpty()||!commands_.selection().isEmpty());});
    connect(commands_.action("delete"), &QAction::triggered, this, [this]{const auto edge=canvas_->selectedConnection();if(!edge.isEmpty())(void)commands_.edit([&](auto& graph){std::erase_if(graph.connections,[&](const auto& c){return qs(c.id)==edge;});});});
    connect(canvas_, &canvas::CanvasView::viewportChanged, this, [this] { library_->setSceneCenter(canvas_->visibleWorldRect().center()); });
    connect(canvas_, &canvas::CanvasView::nodeDropRequested, this, [this](const QByteArray& payload, QPointF world) {
        QMimeData mime; mime.setData(canvas::CanvasView::nodeMimeType, payload); library_->handleCanvasDrop(mime, world);
    });
    connect(library_, &widgets::NodeLibraryPanel::nodeRequested, this, [this](const QString& type, const QVariantMap& params, QPointF p) { const auto request=library_->activeCreationRequestId(); const bool ok=createNode(type,params,p); library_->confirmCreation(request,ok); });
    connect(canvas_, &canvas::CanvasView::nodesMoveRequested, this, [this](const QMap<QString,QPointF>& positions) {
        (void)commands_.edit([&](auto& graph) { for (auto& node : graph.nodes) if (positions.contains(qs(node.id))) { const auto p=positions.value(qs(node.id)); node.x=p.x(); node.y=p.y(); } });
    });
    connect(canvas_, &canvas::CanvasView::blockMoveRequested, this, [this](const QString& id,QPointF d) {
        (void)commands_.edit([&](auto& g) { const auto r=logic::LogicBlockController::moveInGraph(g,id.toStdString(),d.x(),d.y()); if(!r) emit message(qs(r.reason)); });
    });
    connect(canvas_, &canvas::CanvasView::blockCollapseRequested, this, [this](const QString& id,bool collapsed) {
        (void)commands_.edit([&](auto& g) { for(auto& b:g.logicBlocks) if(qs(b.id)==id) (void)logic::LogicBlockController::setCollapsed(b,collapsed); });
    });
    connect(canvas_, &canvas::CanvasView::connectionRequested, this, [this](const auto& from,const auto& to) { connectPorts(from,to); });
    connect(canvas_, &canvas::CanvasView::contextMenuRequested, this, &EditorWorkspace::contextMenu);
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
}
EditorWorkspace::~EditorWorkspace() { persistence_.cancelAutosave(); }
bool EditorWorkspace::eventFilter(QObject* watched,QEvent* event) {
    if(watched==canvas_&&event->type()==QEvent::Resize&&library_)library_->setSceneCenter(canvas_->visibleWorldRect().center());
    return QWidget::eventFilter(watched,event);
}
void EditorWorkspace::showEvent(QShowEvent* event) {
    QWidget::showEvent(event);
    if(fitOnShow_){fitOnShow_=false;canvas_->fitToContent();}
}
bool EditorWorkspace::dirty() const { return commands_.graph().toJson().dump()!=savedJson_; }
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
    persistence_.setCurrentGraph(commands_.graph().deepCopy());
    if(!initializing_&&dirty()){
        QSettings settings;settings.setValue("editor/lastDraftPath",persistence_.autosavePath());settings.setValue("editor/lastDraftFile",path_);
    }
    syncSourceContext();
    syncSelection();
    if(!propertyCommit_)setPluginCatalog(plugins_);
    emit documentChanged();
}
void EditorWorkspace::syncSelection() {
    canvas_->setSelection(commands_.selection());
    commands_.action("delete")->setEnabled(!canvas_->selectedConnection().isEmpty()||!commands_.selection().isEmpty());
    if(!propertyCommit_) properties_->setSelectedNodeIds(commands_.selection().values());
}
bool EditorWorkspace::createNode(const QString& type,const QVariantMap& params,QPointF p) {
    if(type.startsWith("block:")) { const auto block=model::logicBlockTypeFromName(type.mid(6).toStdString()); return block && createBlock(*block); }
    const auto json=model::Json::parse(QJsonDocument::fromVariant(params).toJson(QJsonDocument::Compact).toStdString());
    const auto id=uid(); model::PipelineNode node;
    if(type.startsWith("gate:")) {
        const auto gate=model::logicGateFromName(type.mid(5).toStdString()); if(!gate)return false;
        node=logic::LogicGateEngine::createNode(id,*gate,p.x(),p.y(),json);
    } else {
        const auto kind=model::pipelineTypeFromName(type.toStdString());
        if(!kind || *kind==model::PipelineStepType::unknown) { emit message(QStringLiteral("无法创建未知类型")); return false; }
        node=model::PipelineNode(id,*kind,json,p.x(),p.y());
    }
    const bool changed=commands_.edit([&](auto& g){g.nodes.push_back(node);});
    if(changed) { commands_.setSelection({qs(id)}); canvas_->setFocus(); }
    return changed;
}
bool EditorWorkspace::connectPorts(const canvas::PortHit& from,const canvas::PortHit& to) {
    if(!from.output || to.output || from.control!=to.control) { emit message(QStringLiteral("端口方向或信号类型不兼容")); return false; }
    // Canvas port labels describe default sockets, not persisted named ports.
    logic::ConnectionRequest request{from.nodeId.toStdString(),to.nodeId.toStdString(),from.control?"control":"data",std::nullopt,std::nullopt};
    const auto proposal=logic::ConnectionPolicy::propose(commands_.graph(),request,uid(),plugins_);
    if(!proposal.result) { canvas_->setConnectionFeedback(qs(proposal.result.reason)); emit message(qs(proposal.result.reason)); return false; }
    canvas_->setConnectionFeedback({});
    return commands_.edit([&](auto& g){g.connections.push_back(*proposal.connection);});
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
QString EditorWorkspace::designProbe() const {
    QStringList values;
    const auto& graph=commands_.graph();
    for(const auto& id:commands_.selection()){
        const auto node=std::find_if(graph.nodes.begin(),graph.nodes.end(),[&](const auto& item){return qs(item.id)==id;});
        if(node==graph.nodes.end())continue;
        const auto value=logic::LogicGateEngine::evaluate(graph,*node);
        const QString symbol=value==logic::LogicValue::unknown?"?":value==logic::LogicValue::trueValue?"1":"0";
        values<<id+(node->isGate()?QStringLiteral(" 输出："):QStringLiteral(" 状态输出："))+symbol+QStringLiteral("（设计值）");
        if(!node->isGate()&&node->hasControlInput()){
            std::vector<std::optional<bool>> inputs;
            for(const auto& edge:graph.connections)if(edge.kind=="control"&&edge.toNodeId==node->id){
                const auto input=logic::LogicGateEngine::evaluate(graph,edge.fromNodeId);
                inputs.push_back(input==logic::LogicValue::unknown?std::nullopt:std::optional<bool>(input==logic::LogicValue::trueValue));
            }
            values<<QStringLiteral("使能：")+(inputs.empty()?QStringLiteral("默认启用"):logic::effectiveControlEnable(inputs)?QStringLiteral("启用"):QStringLiteral("禁用"))+QStringLiteral("（设计值，多输入按或组合）");
        }
    }
    return QStringLiteral("静态设计探测（非执行状态）：")+values.join(QStringLiteral("；"));
}
void EditorWorkspace::contextMenu(QPointF world,QPoint global) {
    QMenu menu(this);
    const auto point=canvas_->worldToViewport(world);
    const auto block=canvas_->hitBlock(point),node=canvas_->hitNode(point),edge=canvas_->hitConnection(point);
    if(!node.isEmpty()) { if(!commands_.selection().contains(node)) commands_.setSelection({node}); menu.addAction(QStringLiteral("编辑属性"),this,[this]{if(auto* dock=qobject_cast<QDockWidget*>(properties_->parentWidget()))dock->show();}); }
    if(!block.isEmpty()) {
        menu.addAction(QStringLiteral("编辑逻辑块…"),this,[this,block]{editBlock(block);});
        menu.addAction(QStringLiteral("折叠 / 展开逻辑块"),this,[this,block]{(void)commands_.edit([&](auto& g){for(auto& b:g.logicBlocks)if(qs(b.id)==block)(void)logic::LogicBlockController::setCollapsed(b,!logic::LogicBlockController::isCollapsed(b));});});
        menu.addAction(QStringLiteral("删除块框（保留成员）"),this,[this,block]{(void)commands_.edit([&](auto& g){(void)logic::LogicBlockController::removeFromGraph(g,block.toStdString());});});
    }
    if(!edge.isEmpty())menu.addAction(QStringLiteral("删除连接"),this,[this,edge]{(void)commands_.edit([&](auto& g){std::erase_if(g.connections,[&](const auto& c){return qs(c.id)==edge;});});});
    menu.addSeparator(); menu.addAction(commands_.action("copy")); menu.addAction(commands_.action("delete"));
    auto* paste=menu.addAction(QStringLiteral("在此处粘贴"));paste->setEnabled(commands_.action("paste")->isEnabled());connect(paste,&QAction::triggered,this,[this,world]{commands_.pasteSelection(world);});
    auto* blocks=menu.addMenu(QStringLiteral("从选区创建逻辑块"));
    for(const auto type:{model::LogicBlockType::loop,model::LogicBlockType::selectiveLoop,model::LogicBlockType::group,model::LogicBlockType::condition})blocks->addAction(qs(logic::LogicBlockController::chineseName(type)),this,[this,type]{createBlock(type);});
    menu.addAction(QStringLiteral("静态设计探测（非执行状态）"),this,[this]{emit message(designProbe());})->setObjectName("action_design_probe");
    menu.exec(global);
}
void EditorWorkspace::setPluginCatalog(const logic::PluginCatalog& catalog) {
    plugins_=catalog;
    QVector<widgets::NodeLibraryEntry> entries;
    for(const auto& plugin:plugins_) {
        if(!plugin.definition.is_object()||plugin.pluginId.empty()||plugin.nodeId.empty())continue;
        const auto key=QStringLiteral("plugin:%1:%2").arg(qs(plugin.pluginId),qs(plugin.nodeId));
        model::Json envelope={{"_plugin",{{"id",plugin.pluginId},{"node",plugin.nodeId},{"version",plugin.definition.value("version",std::string{})},{"schema_version",plugin.definition.value("schema_version",1)},{"snapshot",plugin.definition}}},{"values",model::Json::object()}};
        for(const auto& field:plugin.definition.value("fields",model::Json::array()))if(field.is_object()&&field.contains("key")&&field["key"].is_string()&&field.contains("default"))envelope["values"][field["key"].get<std::string>()]=field["default"];
        const auto map=QJsonDocument::fromJson(QByteArray::fromStdString(envelope.dump())).toVariant().toMap();
        entries.push_back({key,"plugin",qs(plugin.definition.value("name",plugin.nodeId)),qs(plugin.nodeId),QStringLiteral("当前启用插件节点"),"plugin",map,{}});
    }
    library_->setPluginEntries(entries);
    for(const auto& node:commands_.graph().nodes) {
        if(node.type!=model::PipelineStepType::plugin)continue;
        const auto env=node.params.value("_plugin",model::Json::object());
        const auto found=std::find_if(plugins_.begin(),plugins_.end(),[&](const auto& p){
            const auto valid=[](const model::Json& value){return value.is_object()&&value.contains("version")&&value["version"].is_string()&&value.contains("schema_version")&&value["schema_version"].is_number_integer()&&value["schema_version"]>0;};
            return valid(env)&&valid(p.definition)&&env.contains("id")&&env["id"].is_string()&&env.contains("node")&&env["node"].is_string()&&p.pluginId==env["id"].get<std::string>()&&p.nodeId==env["node"].get<std::string>()&&env["version"]==p.definition["version"]&&env["schema_version"]==p.definition["schema_version"];
        });
        properties_->setPluginFields(qs(node.id),found==plugins_.end()?model::Json::array():found->definition.value("fields",model::Json::array()),found!=plugins_.end());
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
    sourceContext_=serialized;++sourceGeneration_;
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
    ++sourceGeneration_;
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
    background(this,[backend,path]{return probePath(backend,path);},[this,path,token](const model::Json& reply){
        if(token!=sourceGeneration_||sourcePath_!=path)return;
        if(!reply.is_object()||!reply.value("success",false)||!reply.contains("data")||!reply["data"].is_object()){emit message(QStringLiteral("源文件探测失败，范围保持未知：")+qs(reply.is_object()?reply.value("error",std::string{}):std::string{}));return;}
        const auto& data=reply["data"];
        const auto media=model::mediaTypeFromName(data.value("media_type",std::string{}));
        (void)commands_.edit([&](auto& graph){for(auto& n:graph.nodes)if(n.type==model::PipelineStepType::start&&!n.isGate()){n.params["source_metadata"]=data;if(media)n.params["file_media_type"]=model::mediaTypeName(*media);}});
        emit message(QStringLiteral("源文件信息已由真实后端读取（参数预览，未执行流程）"));
    });
}
void EditorWorkspace::setContainerSources(const QStringList& paths) {
    if(paths.isEmpty())return;
    ++sourceGeneration_;
    QStringList identities;
    for(const auto& path:paths)identities<<persistence::PersistenceService::fileIdentity(path);
    if(!persistence_.setAutosaveIdentity("container",persistence::PersistenceService::containerIdentity(QStringLiteral("媒体容器"),identities))){emit message(qs(persistence_.lastError().message));return;}
    library_->setContainerContext(true);library_->setSourceMediaTypes({});
    QList<qint64> numbers;for(qsizetype index=0;index<paths.size();++index)numbers<<index+1;properties_->setContainerNumbers(numbers);
    (void)commands_.edit([&](auto& g){g.extraFields["container_sources"]=model::Json::array();for(qsizetype index=0;index<paths.size();++index)g.extraFields["container_sources"].push_back({{"index",index+1},{"path",paths[index].toStdString()}});for(auto& n:g.nodes)if(n.type==model::PipelineStepType::start&&!n.isGate())for(const auto* key:{"source_path","filepath","filename","source_metadata","file_media_type","media_type"})n.params.erase(key);});
    const auto token=sourceGeneration_;
    emit message(QStringLiteral("容器编辑：组合节点走专门任务路径，保存图不代表整图已执行"));
    const auto backend=backend_;
    background(this,[backend,paths]{std::set<model::MediaType> kinds;bool complete=true;for(const auto& path:paths){const auto reply=probePath(backend,path);if(!reply.is_object()||!reply.value("success",false)||!reply.contains("data")||!reply["data"].is_object()){complete=false;continue;}const auto kind=model::mediaTypeFromName(reply["data"].value("media_type",std::string{}));if(kind)kinds.insert(*kind);else complete=false;}return std::make_pair(complete,kinds);},[this,token](const auto& result){if(token!=sourceGeneration_)return;library_->setSourceMediaTypes(result.first?result.second:std::set<model::MediaType>{});if(!result.first)emit message(QStringLiteral("部分容器源探测失败，显示可用过滤保持未知"));});
}

// Aggregates the existing policies without constructing calls or mutating the editor.
QStringList EditorWorkspace::taskValidationErrors() const {
    const auto& graph = commands_.graph();
    QStringList errors;
    const auto add = [&](const QString& subject, const QString& rule, const QString& reason) {
        errors << QStringLiteral("%1 [%2]：%3").arg(subject, rule, reason);
    };
    for (const auto& error : persistence::PersistenceService::validateDocument(graph))
        add(QStringLiteral("文档"), QStringLiteral("完整性"), qs(error));
    if (!errors.isEmpty()) return errors;
    if (document_.readOnly || document_.formatVersion > 3 ||
        (graph.extraFields.contains("_fppx3_read_only") && graph.extraFields["_fppx3_read_only"] != false))
        add(QStringLiteral("文档"), QStringLiteral("只读能力"), QStringLiteral("包含不支持的能力或扩展，不能用于执行计划"));
    if (graph.nodes.empty()) add(QStringLiteral("整图"), QStringLiteral("节点"), QStringLiteral("画布为空，请添加节点"));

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
        return QStringLiteral("节点 %1 (%2)").arg(title, qs(node.id));
    };
    for (const auto& node : graph.nodes) {
        nodes[node.id] = &node;
        degree[node.id] = 0;
        if (!node.isGate() && node.type == model::PipelineStepType::start) starts.push_back(node.id);
        if (!node.isGate() && node.type == model::PipelineStepType::output) hasOutput = true;
    }
    if (starts.empty()) add(QStringLiteral("整图"), QStringLiteral("源节点"), QStringLiteral("缺少源文件节点"));
    if (!hasOutput) add(QStringLiteral("整图"), QStringLiteral("输出节点"), QStringLiteral("缺少输出节点"));
    // Recheck each persisted edge with itself removed: otherwise the insertion
    // policy would report every saved edge as a duplicate of itself.
    auto withoutEdge = graph.deepCopy();
    for (std::size_t i = 0; i < graph.connections.size(); ++i) {
        const auto& edge = graph.connections[i];
        withoutEdge.connections.erase(withoutEdge.connections.begin() + static_cast<std::ptrdiff_t>(i));
        const auto result = logic::ConnectionPolicy::validate(withoutEdge,
            {edge.fromNodeId, edge.toNodeId, edge.kind, edge.fromPort, edge.toPort}, plugins_);
        withoutEdge.connections.insert(withoutEdge.connections.begin() + static_cast<std::ptrdiff_t>(i), edge);
        if (!result) add(QStringLiteral("连线 %1 (%2 → %3)").arg(qs(edge.id), qs(edge.fromNodeId), qs(edge.toNodeId)),
                         QStringLiteral("连线策略"), qs(result.reason));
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
    if (ordered.size() != nodes.size()) add(QStringLiteral("整图"), QStringLiteral("拓扑"), QStringLiteral("存在循环连线"));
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
            add(subject, QStringLiteral("支持类型"), QStringLiteral("未知节点类型可保存，但不能执行"));
        if (node.isGate() && (!node.gateType || !model::logicGateFromName(*node.gateType)))
            add(subject, QStringLiteral("逻辑门类型"), QStringLiteral("逻辑门类型缺失或未知，不能执行"));
        if (!node.isGate()) {
            if (node.type != model::PipelineStepType::start && incoming[id].empty())
                add(subject, QStringLiteral("数据输入"), QStringLiteral("没有输入连线"));
            if (incoming[id].size() > 1)
                add(subject, QStringLiteral("数据输入"), QStringLiteral("仅支持单输入串联，多路合并请用容器组合节点"));
            if (node.type != model::PipelineStepType::output && outgoing[id].empty())
                add(subject, QStringLiteral("数据输出"), QStringLiteral("没有输出连线"));
        }
        widgets::SourceMediaMetadata metadata;
        if (incoming[id].size() == 1 && degree[id] == 0)
            metadata = outputMetadata[incoming[id].front()->fromNodeId];
        if (!node.isGate() && node.type == model::PipelineStepType::start) {
            const auto data = node.params.find("source_metadata");
            if (data != node.params.end() && data->is_object()) {
                if (data->contains("duration") && (*data)["duration"].is_number()) metadata.durationSeconds = (*data)["duration"].get<double>();
                if (data->contains("width") && (*data)["width"].is_number_integer()) metadata.width = (*data)["width"].get<int>();
                if (data->contains("height") && (*data)["height"].is_number_integer()) metadata.height = (*data)["height"].get<int>();
            }
            outputMetadata[id] = metadata;
        }
        if (node.isGate()) {
            if (node.type == model::PipelineStepType::plugin)
                add(subject, QStringLiteral("插件身份"), QStringLiteral("插件媒体节点不能冒充逻辑门"));
            continue;
        }
        auto fields = widgets::NodeFormSchema::fields(node, metadata);
        if (node.type == model::PipelineStepType::plugin) {
            const auto envelope = node.params.find("_plugin");
            const auto entry = std::find_if(plugins_.begin(), plugins_.end(), [&](const auto& plugin) {
                if (envelope == node.params.end() || !envelope->is_object()) return false;
                const auto& env = *envelope;
                return env.value("id", model::Json{}) == plugin.pluginId && env.value("node", model::Json{}) == plugin.nodeId &&
                    env.contains("version") && plugin.definition.contains("version") && env["version"] == plugin.definition["version"] &&
                    env.contains("schema_version") && env["schema_version"].is_number_integer() && env["schema_version"] > 0 &&
                    plugin.definition.contains("schema_version") && env["schema_version"] == plugin.definition["schema_version"];
            });
            if (entry == plugins_.end())
                add(subject, QStringLiteral("插件目录"), qs(logic::ConnectionPolicy::chineseReason(logic::ConnectionErrorCode::pluginUnavailable)));
            else fields = widgets::NodeFormSchema::pluginFields(entry->definition.value("fields", model::Json::array()));
        }
        for (const auto& field : fields) {
            if (!field.conditionKey.isEmpty()) {
                const auto condition = std::find_if(fields.begin(), fields.end(), [&](const auto& candidate) { return candidate.key == field.conditionKey.toStdString(); });
                if (condition == fields.end() || !field.conditionValues.contains(widgets::jsonDisplayText(widgets::NodeFormSchema::value(node, *condition)))) continue;
            }
            const auto value = widgets::NodeFormSchema::value(node, field);
            auto error = widgets::NodeFormSchema::validate(field, value);
            if (field.kind == widgets::FieldKind::json && value.is_string()) error = QStringLiteral("请输入有效 JSON");
            if (error.isEmpty()) error = widgets::NodeFormSchema::validateContext(node, field, metadata, containerNumbers);
            if (!error.isEmpty()) add(subject, field.label + " / " + qs(field.key), error);
        }
        // A preceding clip supplies an exact range ceiling. Other transformed
        // outputs remain unknown; source metadata is never treated as their size.
        if (node.type == model::PipelineStepType::clip) {
            const auto start = node.params.value("start_time", model::Json(0));
            const auto end = node.params.value("end_time", model::Json(metadata.durationSeconds.value_or(1)));
            if (start.is_number() && end.is_number() && end.get<double>() > start.get<double>()) {
                metadata.durationSeconds = end.get<double>() - start.get<double>();
                metadata.frameCount.reset();
                outputMetadata[id] = metadata;
            }
        }
    }
    for (const auto& block : graph.logicBlocks) {
        const auto result = logic::LogicBlockController::validateMembers(graph, block);
        if (!result) add(QStringLiteral("逻辑块 %1 (%2)").arg(qs(block.name), qs(block.id)), QStringLiteral("参数与归属"), qs(result.reason));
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
        if (references > maxReferences) add(QStringLiteral("整图"), QStringLiteral("计划预算"), QStringLiteral("执行计划过大，请减少输出分支或拆分节点图"));
        for (const auto& id : starts)
            if (outputs[id] == 0) add(label(*nodes.at(id)), QStringLiteral("输出可达性"), QStringLiteral("源文件节点未连接到输出节点"));
    }
    return errors;
}

void EditorWorkspace::refreshPlugins(const QString& root,bool enabled) {
    const auto stamp=++catalogGeneration_;
    setPluginCatalog({});catalogService_->clear();
    if(!enabled){emit message(QStringLiteral("插件已停用，缓存快照不提供编辑或连接资格"));emit operationFinished(true);return;}
    const auto backend=backend_;const auto provider=catalogService_;
    plugins::CatalogOptions options;options.featureEnabled=true;options.root=root.toStdString();options.appVersion="6.0.0-beta3";options.locale="zh";
    background(this,[backend,provider,options]{
        (void)ensureBackend(backend);
        return provider->refresh(backend.get(),options);
    },[this,stamp](const plugins::CatalogSnapshot& snapshot){
        if(stamp!=catalogGeneration_)return;
        logic::PluginCatalog catalog;for(const auto& entry:snapshot.entries){auto definition=entry.definition;definition["version"]=entry.pluginVersion;catalog.push_back({entry.pluginId,entry.nodeId,std::move(definition)});}
        setPluginCatalog(catalog);
        QStringList errors;for(const auto& issue:snapshot.diagnostics)errors<<qs(issue.pluginId)+": "+qs(issue.message);
        emit message(QStringLiteral("已验证 %1 个启用插件节点").arg(catalog.size())+(errors.isEmpty()?QString():QStringLiteral("；")+errors.join("；")));
        emit operationFinished(errors.isEmpty());
    });
}

}
