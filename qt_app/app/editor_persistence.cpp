#include "editor_workspace.h"
#include "backend_runtime.h"
#include "canvas_view.h"
#include "property_panel.h"
#include "library_panel.hpp"
#include <QFileDialog>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QInputDialog>
#include <QMessageBox>
#include <QLineEdit>
#include <QSettings>
#include <QUuid>
#include <QtConcurrent>
namespace ffmpegpp::app {
namespace {
QString text(const std::string& s){return QString::fromStdString(s);}
QString objectResult(const QString& action,const QString& path,const model::PipelineGraph& graph){
    return QStringLiteral("%1：%2（%3 个节点）").arg(action,QFileInfo(path).absoluteFilePath()).arg(graph.nodes.size());
}
template<class Work,class Done>void run(QObject* owner,Work work,Done done){
    using R=decltype(work());auto* w=new QFutureWatcher<R>(owner);
    QObject::connect(w,&QFutureWatcher<R>::finished,owner,[w,done]{const auto r=w->result();w->deleteLater();done(r);});
    w->setFuture(QtConcurrent::run(std::move(work)));
}
}
void EditorWorkspace::setBusy(bool busy){busy_=busy;emit documentChanged();}
void EditorWorkspace::newDocument(){
    if(busy_)return;
    persistence::Document next;next.graph.documentId=QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString();
    next.graph.nodes.emplace_back("start",model::PipelineStepType::start,model::Json::object(),100,200);
    next.graph.nodes.emplace_back("output",model::PipelineStepType::output,model::Json::object(),700,200);
    if(!persistence_.setAutosaveIdentity("document",text(*next.graph.documentId))){emit message(text(persistence_.lastError().message));return;}
    document_=std::move(next);
    ++sourceGeneration_;sourcePath_.clear();properties_->setSourcePath({});properties_->clearSourceMediaMetadata();properties_->clearContainerContext();library_->setSourceMediaType(std::nullopt);
    persistence_.setDescription({});
    path_.clear();savedJson_=document_.graph.toJson().dump();commands_.setGraph(document_.graph);persistence_.cancelAutosave();
    fitOnShow_=!isVisible();canvas_->fitToContent();emit documentChanged();
}
bool EditorWorkspace::openDocument(const QString& path,bool restoreDraft){
    if(busy_)return false;
    const auto loaded=persistence_.loadJson(path);
    if(!loaded){emit message(text(persistence_.lastError().message));return false;}
    if(!persistence_.setAutosaveIdentity("file",persistence::PersistenceService::fileIdentity(path))){emit message(text(persistence_.lastError().message));return false;}
    document_=*loaded;persistence_.setDescription(document_.description);path_=path;savedJson_=document_.graph.toJson().dump();commands_.setGraph(document_.graph);persistence_.cancelAutosave();
    if(restoreDraft && persistence_.hasAutosave()){
        if(persistence_.restoreAutosave()){(void)commands_.edit([&](auto& g){g=persistence_.currentGraph().deepCopy();});emit message(objectResult(QStringLiteral("已恢复自动草稿"),persistence_.autosavePath(),commands_.graph())+QStringLiteral("；尚未正式保存"));}
        else emit message(QStringLiteral("草稿损坏，保留正式图：")+text(persistence_.lastError().message));
    }
    QSettings().setValue("editor/lastFile",path);canvas_->fitToContent();emit documentChanged();return true;
}
void EditorWorkspace::saveDocument(const QString& path){
    if(busy_||path.isEmpty())return;
    auto frozen=document_;frozen.graph=commands_.graph().deepCopy();frozen.description=persistence_.description();
    const auto stamp=generation_;setBusy(true);
    run(this,[path,frozen]{persistence::PersistenceService service;const bool ok=service.saveDocument(path,frozen);return std::make_pair(ok,service.lastError().message);},
        [this,path,frozen,stamp](const auto& result){
            setBusy(false);
            if(result.first){
                document_=frozen;savedJson_=frozen.graph.toJson().dump();path_=path;
                if(stamp==generation_&&commands_.graph().toJson()==frozen.graph.toJson()){
                    if(!persistence_.clearAutosave())emit message(text(persistence_.lastError().message));
                    if(!persistence_.setAutosaveIdentity("file",persistence::PersistenceService::fileIdentity(path)))emit message(text(persistence_.lastError().message));
                }
                QSettings().setValue("editor/lastFile",path);
                emit message(stamp==generation_?objectResult(QStringLiteral("已保存文档"),path,frozen.graph)
                    :objectResult(QStringLiteral("已写入文档快照"),path,frozen.graph)+QStringLiteral("；当前图含未保存的新编辑，草稿已保留"));
            }else{persistence_.saveAutosaveNow();emit message(QStringLiteral("保存失败，编辑和草稿已保留：")+text(result.second));}
            emit documentChanged();emit operationFinished(result.first);
        });
}
void EditorWorkspace::exportFppx(const QString& path,persistence::ExportOptions options){
    if(busy_||path.isEmpty())return;
    if(document_.readOnly||document_.formatVersion>3){emit message(QStringLiteral("只读文档不能导出覆盖"));emit operationFinished(false);return;}
    const auto graph=commands_.graph().deepCopy();const auto backend=backend_;const auto stamp=generation_;setBusy(true);
    run(this,[backend,path,graph,options]{
        if(!ensureBackend(backend))return persistence::ExportReport{.error="无法加载真实后端"};
        persistence::PersistenceService service(backend.get());service.setCurrentGraph(graph);service.cancelAutosave();return service.exportFppx(path,options);
    },[this,path,graph,stamp](const auto& result){
        setBusy(false);
        emit message(!result.success?QStringLiteral("导出失败：")+text(result.error)
            :stamp==generation_?objectResult(QStringLiteral("FPPX 导出成功"),path,graph)
            :objectResult(QStringLiteral("已写入 FPPX 快照"),path,graph)+QStringLiteral("；当前图已有新编辑，未包含在此文件中"));
        emit operationFinished(result.success);
    });
}
void EditorWorkspace::importFppx(const QString& path,persistence::ImportOptions options){
    if(busy_||path.isEmpty())return;
    beginImport(path,std::move(options),generation_);
}
void EditorWorkspace::beginImport(const QString& path,persistence::ImportOptions options,quint64 stamp){
    if(busy_)return;
    const auto backend=backend_;setBusy(true);
    run(this,[backend,path,options]{
        if(!ensureBackend(backend))return persistence::ImportReport{.error="无法加载真实后端"};
        persistence::PersistenceService service(backend.get());return service.importFppx(path,options);
    },[this,path,options,stamp](const auto& report){setBusy(false);finishImport(path,options,report,stamp);});
}
bool EditorWorkspace::applyImport(const persistence::ImportReport& report){
    if(!report.canApply())return false;
    ++sourceGeneration_;sourcePath_.clear();properties_->setSourcePath({});properties_->clearSourceMediaMetadata();properties_->clearContainerContext();library_->setSourceMediaType(std::nullopt);
    const bool applied=commands_.edit([&](auto& g){g=report.graph->deepCopy();});
    if(applied){document_.description=report.description;persistence_.setDescription(report.description);canvas_->fitToContent();}
    return applied;
}
void EditorWorkspace::finishImport(const QString& path,persistence::ImportOptions options,persistence::ImportReport report,quint64 stamp){
    if(stamp!=generation_){if(passwordDialog_){passwordDialog_->deleteLater();passwordDialog_=nullptr;}emit message(QStringLiteral("导入期间图已修改；结果未应用，当前编辑已保留"));emit operationFinished(false);return;}
    if(report.needPassword||report.retryPassword){
        if(!passwordDialog_){
            passwordDialog_=new QInputDialog(this);passwordDialog_->setObjectName("fppx_password_dialog");passwordDialog_->setWindowTitle(QStringLiteral("FPPX 口令"));passwordDialog_->setTextEchoMode(QLineEdit::Password);
            connect(passwordDialog_,&QInputDialog::textValueSelected,this,[this,path,options,stamp](const QString& password)mutable{if(password.isEmpty()){passwordDialog_->deleteLater();passwordDialog_=nullptr;emit operationFinished(false);return;}options.password=password.toStdString();beginImport(path,options,stamp);});
            connect(passwordDialog_,&QDialog::rejected,this,[this]{passwordDialog_->deleteLater();passwordDialog_=nullptr;emit operationFinished(false);});
        }
        passwordDialog_->setLabelText(QStringLiteral("输入口令；错误后可继续重试。")+text(report.error));passwordDialog_->open();return;
    }
    if(passwordDialog_){passwordDialog_->deleteLater();passwordDialog_=nullptr;}
    if(!report.unknownTypeIds.empty()&&!report.forced){
        QStringList ids;for(const auto& id:report.unknownTypeIds)ids<<text(id);
        if(QMessageBox::question(this,QStringLiteral("未知节点"),QStringLiteral("以下类型不可执行，仍保留原始参数并导入？\n")+ids.join("\n"))==QMessageBox::Yes){options.force=true;beginImport(path,options,stamp);return;}
        emit operationFinished(false);return;
    }
    if(report.legacyConversionRequired&&!report.legacyConfirmed){
        QMessageBox preview(this);preview.setWindowTitle(QStringLiteral("旧格式转换预览"));preview.setText(QStringLiteral("旧格式节点数：%1。确认转换为当前图？源文件不会改写。").arg(report.graph?report.graph->nodes.size():0));
        if(report.graph)preview.setDetailedText(text(report.graph->toJson().dump(2)));preview.setStandardButtons(QMessageBox::Yes|QMessageBox::Cancel);
        if(preview.exec()!=QMessageBox::Yes){emit operationFinished(false);return;}report.legacyConfirmed=true;
    }
    // A conversion preview runs a nested event loop; recheck before applying its result.
    if(stamp!=generation_){emit message(QStringLiteral("导入期间图已修改；结果未应用，当前编辑已保留"));emit operationFinished(false);return;}
    const bool ok=applyImport(report);
    emit message(ok?objectResult(QStringLiteral("已导入（可撤销）"),path,commands_.graph()):report.mode==2?QStringLiteral("快捷模式文件请从配置库导入"):report.readOnly?QStringLiteral("不支持的扩展：只读预览，当前图未替换"):QStringLiteral("导入失败：")+text(report.error));
    if(report.readOnly&&report.graph){QMessageBox box(this);box.setText(QStringLiteral("只读文档预览"));box.setDetailedText(text(report.graph->toJson().dump(2)));box.exec();}
    emit operationFinished(ok);
}
bool EditorWorkspace::confirmDiscard(){
    if(busy_){emit message(QStringLiteral("文件操作进行中，请稍候"));return false;}
    if(!dirty())return true;
    const auto answer=QMessageBox::question(this,QStringLiteral("未保存更改"),QStringLiteral("当前图尚未保存。放弃更改？选择 No 保留草稿并离开，Cancel 继续编辑。"),QMessageBox::Yes|QMessageBox::No|QMessageBox::Cancel,QMessageBox::Cancel);
    if(answer==QMessageBox::Cancel)return false;
    if(answer==QMessageBox::Yes){if(!persistence_.clearAutosave()){emit message(text(persistence_.lastError().message));return false;}}
    else if(!persistence_.saveAutosaveNow()){emit message(text(persistence_.lastError().message));return false;}
    return true;
}
void EditorWorkspace::restoreLastDraft(){
    if(busy_)return;
    QSettings settings;const auto draft=settings.value("editor/lastDraftPath").toString();const auto formal=settings.value("editor/lastDraftFile").toString();
    if(draft.isEmpty()||!QFileInfo::exists(draft)){emit message(QStringLiteral("没有可恢复的草稿"));return;}
    const auto recoveredDocument=persistence_.loadJson(draft);
    if(!recoveredDocument){emit message(text(persistence_.lastError().message));return;}
    const auto rawIdentity=recoveredDocument->extraFields.value("autosave_identity",std::string{});
    const auto identity=model::Json::parse(rawIdentity,nullptr,false);
    if(!identity.is_array()||identity.size()!=2||!identity[0].is_string()||!identity[1].is_string()){emit message(QStringLiteral("草稿缺少有效对象身份"));return;}
    if(!confirmDiscard())return;
    if(!formal.isEmpty()&&!openDocument(formal))return;
    if(!persistence_.setAutosaveIdentity(text(identity[0].get<std::string>()),text(identity[1].get<std::string>()),QFileInfo(draft).absolutePath())){emit message(text(persistence_.lastError().message));return;}
    if(!persistence_.restoreAutosave()){emit message(QStringLiteral("草稿无法恢复，当前图未改动：")+text(persistence_.lastError().message));return;}
    const auto recovered=persistence_.currentGraph().deepCopy();
    (void)commands_.edit([&](auto& graph){graph=recovered;});canvas_->fitToContent();emit message(objectResult(QStringLiteral("已恢复自动草稿"),draft,commands_.graph())+QStringLiteral("；尚未正式保存"));
}
void EditorWorkspace::chooseOpen(){
    const auto path=QFileDialog::getOpenFileName(this,QStringLiteral("打开图文档"),{},QStringLiteral("节点图 (*.json)"));if(path.isEmpty()||!confirmDiscard())return;
    if(openDocument(path)&&persistence_.hasAutosave()&&QMessageBox::question(this,QStringLiteral("恢复草稿"),QStringLiteral("此文档存在自动草稿，恢复？"))==QMessageBox::Yes)openDocument(path,true);
}
void EditorWorkspace::chooseSave(bool saveAs){auto path=path_;if(saveAs||path.isEmpty())path=QFileDialog::getSaveFileName(this,QStringLiteral("保存图文档"),path,QStringLiteral("节点图 (*.json)"));saveDocument(path);}
void EditorWorkspace::chooseImport(){const auto path=QFileDialog::getOpenFileName(this,QStringLiteral("导入 FPPX"),{},QStringLiteral("FPPX (*.fppx)"));importFppx(path);}
void EditorWorkspace::chooseExport(){
    const auto path=QFileDialog::getSaveFileName(this,QStringLiteral("导出 FPPX"),{},QStringLiteral("FPPX (*.fppx)"));if(path.isEmpty())return;
    bool ok=false;persistence::ExportOptions options;options.description=QInputDialog::getMultiLineText(this,QStringLiteral("导出说明"),QStringLiteral("说明"),text(persistence_.description()),&ok).toStdString();if(!ok)return;
    const QString method=QInputDialog::getItem(this,QStringLiteral("加密方式"),QStringLiteral("格式"),{QStringLiteral("不加密"),QStringLiteral("AES-128"),QStringLiteral("AES-256")},0,false,&ok);if(!ok)return;
    options.encrypted=method!=QStringLiteral("不加密");options.encryptAlgo=method=="AES-128"?1:2;
    if(options.encrypted){options.password=QInputDialog::getText(this,QStringLiteral("加密口令"),QStringLiteral("口令"),QLineEdit::Password,{},&ok).toStdString();if(!ok||options.password.empty())return;}
    exportFppx(path,options);
}
}
