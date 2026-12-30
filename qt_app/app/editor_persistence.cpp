#include <QCoreApplication>
#include "editor_workspace.h"
#include "editor_window.h"
#include "general_settings.h"
#include "project_media.h"
#include "backend_runtime.h"
#include "workbench_pages.h"
#include "canvas_view.h"
#include "property_panel.h"
#include "library_panel.hpp"
#include <QAbstractButton>
#include <QDir>
#include <QFileDialog>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QInputDialog>
#include <QMessageBox>
#include <QLineEdit>
#include <QSettings>
#include <QTabWidget>
#include <QUuid>
#include <QtConcurrent>
namespace ffmpegpp::app {
namespace {
QString text(const std::string& s){return QString::fromStdString(s);}
QString objectResult(const QString& action,const QString& path,const model::PipelineGraph& graph){
    return QCoreApplication::translate("FppUi", "%1：%2（%3 个节点）").arg(action,QFileInfo(path).absoluteFilePath()).arg(graph.nodes.size());
}
QString documentPathKey(const QString& path) {
    if (path.isEmpty()) return {};
    const QFileInfo file(path);
    auto key = file.canonicalFilePath();
    if (key.isEmpty()) {
        // A pending Save As may not have created the file yet.
        const auto directory = file.absoluteDir().canonicalPath();
        key = QDir::cleanPath(directory.isEmpty() ? file.absoluteFilePath() : QDir(directory).filePath(file.fileName()));
    }
#ifdef Q_OS_WIN
    key = key.toCaseFolded();
#endif
    return key;
}
// A valid draft envelope alone does not prove that its graph still belongs
// to the project item. Source deletion and stale bindings can change that.
QString mediaSource(const model::PipelineGraph& graph) {
    if (graph.extraFields.contains("container_sources")) return {};
    QString source;
    for (const auto& node : graph.nodes) {
        if (node.type != model::PipelineStepType::start || node.isGate()) continue;
        const auto path = node.params.find("source_path");
        if (!source.isEmpty() || path == node.params.end() || !path->is_string() || path->get_ref<const std::string&>().empty()) return {};
        source = text(path->get_ref<const std::string&>());
    }
    return source;
}
bool sameMedia(const model::PipelineGraph& current, const model::PipelineGraph& formal) {
    const auto path = mediaSource(formal);
    return !path.isEmpty() && current.documentId == formal.documentId && mediaSource(current) == path;
}
template<class Work,class Done>void run(QObject* owner,Work work,Done done){
    using R=decltype(work());auto* w=new QFutureWatcher<R>(owner);
    QObject::connect(w,&QFutureWatcher<R>::finished,owner,[w,done]{const auto r=w->result();w->deleteLater();done(r);});
    w->setFuture(QtConcurrent::run(std::move(work)));
}
}
void EditorWorkspace::setBusy(bool busy){busy_=busy;emit documentChanged();}

bool EditorWorkspace::openMediaGraph(const QString& id, const model::PipelineGraph& graph, bool restoreDraft) {
    if (busy_ || id.isEmpty()) return false;
    const auto errors = persistence::PersistenceService::validateDocument(graph);
    if (!errors.empty()) { emit message(QCoreApplication::translate("FppUi", "素材方案无效，未替换：") + text(errors.front())); return false; }
    if (mediaSource(graph).isEmpty() || (graph.documentId && *graph.documentId != id.toStdString())) {
        emit message(QCoreApplication::translate("FppUi", "素材方案必须匹配当前素材且仅包含一个有效源文件，未替换当前图"));
        return false;
    }
    if (!confirmDiscard()) return false;
    const auto identity = persistence::PersistenceService::fileIdentity(QStringLiteral(""), id);
    if (!persistence_.setAutosaveIdentity("media", identity)) {
        emit message(QCoreApplication::translate("FppUi", "素材草稿身份切换失败，当前编辑已保留：") + text(persistence_.lastError().message));
        return false;
    }
    persistence::Document document;
    document.graph = graph.deepCopy();
    replaceDocument(std::move(document), {}, id, restoreDraft);
    return true;
}

bool EditorWorkspace::canSaveMediaGraph(const QString& id, const model::PipelineGraph& graph) const {
    return !busy_ && !documentReadOnly() && !id.isEmpty() && id == mediaId_ &&
           persistence::PersistenceService::validateDocument(graph).empty() &&
           sameMedia(graph, document_.graph) && sameMedia(commands_.graph(), document_.graph);
}

bool EditorWorkspace::acknowledgeMediaSave(const QString& id, const model::PipelineGraph& saved) {
    if (!canSaveMediaGraph(id, saved)) return false;
    const auto snapshot = saved.toJson().dump();
    const bool unchanged = commands_.graph().toJson().dump() == snapshot;
    if (unchanged && !persistence_.clearAutosave()) {
        emit message(QCoreApplication::translate("FppUi", "清除素材草稿失败：") + text(persistence_.lastError().message));
        return false;
    }
    if (!unchanged && QSettings().value("editor/autosaveEnabled", true).toBool() && !persistence_.saveAutosaveNow()) {
        emit message(QCoreApplication::translate("FppUi", "较新的编辑仍在当前图，草稿写入失败：") + text(persistence_.lastError().message));
        return false;
    }
    document_.graph = saved.deepCopy();
    savedJson_ = snapshot;
    emit documentChanged();
    return true;
}

persistence::Document EditorWorkspace::blankDocument() {
    persistence::Document next;
    next.graph.documentId = QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString();
    next.graph.nodes.emplace_back("start", model::PipelineStepType::start, model::Json::object(), 100, 200);
    next.graph.nodes.emplace_back("output", model::PipelineStepType::output, model::Json::object(), 700, 200);
    return next;
}

QString EditorWorkspace::containerDraftKey(const model::Json& sources) {
    if (!sources.is_array() || sources.empty()) return {};
    QStringList identities;
    for (const auto& source : sources) {
        const auto index = source.find("index");
        const auto path = source.find("path");
        if (source.size() != 2 || index == source.end() || !index->is_number_integer() || *index != identities.size() + 1 ||
            path == source.end() || !path->is_string() || path->get_ref<const std::string&>().empty()) return {};
        identities << persistence::PersistenceService::fileIdentity(text(path->get_ref<const std::string&>()));
    }
    return persistence::PersistenceService::containerIdentity(QStringLiteral("媒体容器"), identities);
}

bool EditorWorkspace::matchesDraftBinding(const model::PipelineGraph& graph) const {
    if (!mediaId_.isEmpty()) return sameMedia(graph, document_.graph);
    // A standalone document, even one saved from a container, has its own file identity.
    if (!path_.isEmpty()) return true;
    const auto sources = document_.graph.extraFields.find("container_sources");
    if (sources == document_.graph.extraFields.end()) return true;
    const auto current = graph.extraFields.find("container_sources");
    return current != graph.extraFields.end() && *current == *sources;
}

bool EditorWorkspace::canSaveDraft() const {
    return !switchingFileIdentity_ && !documentReadOnly() && matchesDraftBinding(commands_.graph()) && dirty();
}

void EditorWorkspace::newDocument(){
    if(busy_)return;
    auto next = blankDocument();
    if(!persistence_.setAutosaveIdentity("document",text(*next.graph.documentId))){emit message(text(persistence_.lastError().message));return;}
    replaceDocument(std::move(next), {}, {}, false);
}

void EditorWorkspace::replaceDocument(persistence::Document document, const QString& path,
                                      const QString& mediaId, bool restoreDraft) {
    cancelSourceProbe();
    document_ = std::move(document);
    path_ = path;
    mediaId_ = mediaId;
    savedJson_ = document_.graph.toJson().dump();
    commands_.setReadOnly(documentReadOnly());
    properties_->setEnabled(!documentReadOnly());
    library_->setEnabled(!documentReadOnly());
    emit documentIdentityChanged();
    commands_.setGraph(document_.graph, true, document_.description);
    // Loading a clean graph is not an edit. Don't overwrite a declined or
    // damaged draft just because the editor stayed open for a debounce period.
    persistence_.cancelAutosave();
    if (restoreDraft && persistence_.hasAutosave()) {
        if (documentReadOnly()) {
            emit message(QCoreApplication::translate("FppUi", "只读文档不应用草稿，已保留正式图"));
        } else if (!persistence_.restoreAutosave()) {
            emit message(QCoreApplication::translate("FppUi", "草稿损坏，保留正式图：") + text(persistence_.lastError().message));
        } else if (!mediaId_.isEmpty() && !sameMedia(persistence_.currentGraph(), document_.graph)) {
            persistence_.setCurrentGraph(document_.graph.deepCopy());
            persistence_.setDescription(document_.description);
            persistence_.cancelAutosave();
            emit message(QCoreApplication::translate("FppUi", "草稿与素材源文件不匹配，已保留正式图"));
        } else {
            const auto draft = persistence_.currentGraph().deepCopy();
            if (commands_.edit([&](auto& current) { current = draft; }, persistence_.description())) {
                persistence_.cancelAutosave();
                emit message(objectResult(QCoreApplication::translate("FppUi", "已恢复自动草稿"), persistence_.autosavePath(), commands_.graph())
                             + QCoreApplication::translate("FppUi", "，尚未正式保存"));
            } else {
                emit message(QCoreApplication::translate("FppUi", "自动草稿与正式图相同，无需恢复"));
            }
        }
    }
    fitOnShow_ = !isVisible();
    canvas_->fitToContent();
    emit documentChanged();
}

bool EditorWorkspace::rejectOccupiedPath(const QString& path, QString* error) {
    auto* host = qobject_cast<EditorWindow*>(window());
    if (path.isEmpty() || !host || host->tabs()->indexOf(this) < 0) return false;
    const auto key = documentPathKey(path);
    for (int i = 0; i < host->tabs()->count(); ++i) {
        const auto* other = qobject_cast<EditorWorkspace*>(host->tabs()->widget(i));
        if (!other || other == this) continue;
        if (key != documentPathKey(other->path_) && key != documentPathKey(other->pendingSavePath_) &&
            key != documentPathKey(other->persistence_.autosavePath())) continue;
        const auto reason = (applicationLanguage() == "en"
            ? QStringLiteral("The file is in use by tab “%1”: %2")
            : QCoreApplication::translate("FppUi", "文件正由标签“%1”使用：%2")).arg(other->accessibleName(), path);
        if (error) *error = reason;
        emit message(reason);
        return true;
    }
    return false;
}

bool EditorWorkspace::openDocument(const QString& path,bool restoreDraft){
    if (busy_ || rejectOccupiedPath(path)) return false;
    const auto loaded=persistence_.loadJson(path);
    if(!loaded){emit message(text(persistence_.lastError().message));return false;}
    if(!persistence_.setAutosaveIdentity("file",persistence::PersistenceService::fileIdentity(path))){emit message(text(persistence_.lastError().message));return false;}
    replaceDocument(*loaded, path, {}, restoreDraft);
    QSettings().setValue("editor/lastFile", path);
    recordRecentDocument(path);
    return true;
}
void EditorWorkspace::saveDocument(const QString& path){
    if(busy_||path.isEmpty())return;
    if (rejectOccupiedPath(path)) { emit operationFinished(false); return; }
    pendingSavePath_ = path;
    auto frozen=document_;frozen.graph=commands_.graph().deepCopy();frozen.description=persistence_.description();
    // A slow Save As can outlive the debounce interval. Defer writes to the
    // old identity until the result determines where subsequent edits belong.
    switchingFileIdentity_ = mediaId_.isEmpty() && (path_.isEmpty() ||
        persistence::PersistenceService::fileIdentity(path_) != persistence::PersistenceService::fileIdentity(path));
    if (switchingFileIdentity_) persistence_.cancelAutosave();
    const auto stamp=generation_;setBusy(true);
    run(this,[path,frozen]{persistence::PersistenceService service;const bool ok=service.saveDocument(path,frozen);return std::make_pair(ok,service.lastError().message);},
        [this,path,frozen,stamp](const auto& result){
            switchingFileIdentity_ = false;
            QString status;
            if (result.first && !mediaId_.isEmpty()) {
                // A standalone copy is not a commit to the project's media store.
                // Keep its draft key, clean point and source binding unchanged.
                recordRecentDocument(path);
                status = objectResult(QCoreApplication::translate("FppUi", "已另存文档副本"), path, frozen.graph);
                if (dirty()) status += QCoreApplication::translate("FppUi", "。当前素材方案仍有未保存的更改");
            } else if (result.first) {
                document_ = frozen;
                savedJson_ = frozen.graph.toJson().dump();
                path_ = path;
                const bool newer = stamp != generation_ && dirty();
                status = newer ? objectResult(QCoreApplication::translate("FppUi", "已写入文档快照"), path, frozen.graph)
                                   + QCoreApplication::translate("FppUi", "；当前图含未保存的新编辑")
                               : objectResult(QCoreApplication::translate("FppUi", "已保存文档"), path, frozen.graph);
                // On Save As, a pending draft belongs to the new file now.
                // Do not let setAutosaveIdentity flush newer edits to the old key.
                persistence_.cancelAutosave();
                if (!persistence_.setAutosaveIdentity("file", persistence::PersistenceService::fileIdentity(path))) {
                    status += QStringLiteral("；") + text(persistence_.lastError().message);
                } else if (!newer || !QSettings().value("editor/autosaveEnabled", true).toBool()) {
                    // A declined draft still belongs to the source file on Save As.
                    if (!persistence_.clearAutosave()) status += QStringLiteral("；") + text(persistence_.lastError().message);
                } else {
                    if (persistence_.saveAutosaveNow()) {
                        status += QCoreApplication::translate("FppUi", "，草稿已保留");
                    } else status += QCoreApplication::translate("FppUi", "，草稿写入失败：") + text(persistence_.lastError().message);
                }
                QSettings().setValue("editor/lastFile", path);
                recordRecentDocument(path);
            } else {
                status = QCoreApplication::translate("FppUi", "保存失败，当前编辑已保留：") + text(result.second);
                if (canSaveDraft() && !persistence_.saveAutosaveNow())
                    status += QCoreApplication::translate("FppUi", "；草稿写入失败：") + text(persistence_.lastError().message);
            }
            pendingSavePath_.clear();
            setBusy(false);
            emit message(status);
            emit operationFinished(result.first);
        });
}
void EditorWorkspace::exportFppx(const QString& path,persistence::ExportOptions options){
    if(busy_||path.isEmpty())return;
    if(document_.readOnly||document_.formatVersion>3){emit message(QCoreApplication::translate("FppUi", "只读文档不能导出覆盖"));emit operationFinished(false);return;}
    const auto graph=commands_.graph().deepCopy();const auto backend=backend_;const auto stamp=generation_;setBusy(true);
    run(this,[backend,path,graph,options]{
        if(!ensureBackend(backend))return persistence::ExportReport{.error=QCoreApplication::translate("FppUi", "无法加载真实后端").toStdString()};
        persistence::PersistenceService service(backend.get());service.setCurrentGraph(graph);service.cancelAutosave();return service.exportFppx(path,options);
    },[this,path,graph,stamp](const auto& result){
        setBusy(false);
        emit message(!result.success?QCoreApplication::translate("FppUi", "导出失败：")+text(result.error)
            :stamp==generation_?objectResult(QCoreApplication::translate("FppUi", "FPPX 导出成功"),path,graph)
            :objectResult(QCoreApplication::translate("FppUi", "已写入 FPPX 快照"),path,graph)+QCoreApplication::translate("FppUi", "；当前图已有新编辑，未包含在此文件中"));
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
        if(!ensureBackend(backend))return persistence::ImportReport{.error=QCoreApplication::translate("FppUi", "无法加载真实后端").toStdString()};
        persistence::PersistenceService service(backend.get());return service.importFppx(path,options);
    },[this,path,options,stamp](const auto& report){setBusy(false);finishImport(path,options,report,stamp);});
}
bool EditorWorkspace::applyImport(const persistence::ImportReport& report){
    if (!report.canApply() || documentReadOnly() || busy_) return false;
    const auto errors = persistence::PersistenceService::validateDocument(*report.graph);
    if (!errors.empty()) { emit message(text(errors.front())); return false; }
    if (commands_.description() == report.description && commands_.graph().toJson() == report.graph->toJson()) return false;
    if (!mediaId_.isEmpty()) { emit message(QCoreApplication::translate("FppUi", "素材方案请通过项目保存入口更新，导入未替换当前图")); return false; }
    if (!matchesDraftBinding(*report.graph)) {
        emit message(tr("容器源文件固定，请新建图文档或另存为独立文档后再更改"));
        return false;
    }
    // Let syncSourceContext refresh metadata after the replacement. Clearing it
    // before comparing the source keys would lose a still-valid binding.
    cancelSourceProbe();
    emit documentIdentityChanged();
    const bool applied = commands_.edit([&](auto& graph) { graph = report.graph->deepCopy(); }, report.description);
    if (applied) canvas_->fitToContent();
    return applied;
}
void EditorWorkspace::finishImport(const QString& path,persistence::ImportOptions options,persistence::ImportReport report,quint64 stamp){
    if(stamp!=generation_){if(passwordDialog_){passwordDialog_->deleteLater();passwordDialog_=nullptr;}emit message(QCoreApplication::translate("FppUi", "导入期间图已修改；结果未应用，当前编辑已保留"));emit operationFinished(false);return;}
    if(report.needPassword||report.retryPassword){
        if(!passwordDialog_){
            passwordDialog_=new QInputDialog(this);passwordDialog_->setObjectName("fppx_password_dialog");passwordDialog_->setWindowTitle(QCoreApplication::translate("FppUi", "FPPX 口令"));passwordDialog_->setTextEchoMode(QLineEdit::Password);
            connect(passwordDialog_,&QInputDialog::textValueSelected,this,[this,path,options,stamp](const QString& password)mutable{if(password.isEmpty()){passwordDialog_->deleteLater();passwordDialog_=nullptr;emit operationFinished(false);return;}options.password=password.toStdString();beginImport(path,options,stamp);});
            connect(passwordDialog_,&QDialog::rejected,this,[this]{passwordDialog_->deleteLater();passwordDialog_=nullptr;emit operationFinished(false);});
        }
        passwordDialog_->setLabelText(QCoreApplication::translate("FppUi", "输入口令；错误后可继续重试。")+text(report.error));passwordDialog_->open();return;
    }
    if(passwordDialog_){passwordDialog_->deleteLater();passwordDialog_=nullptr;}
    if(!report.unknownTypeIds.empty()&&!report.forced){
        QStringList ids;for(const auto& id:report.unknownTypeIds)ids<<text(id);
        if(QMessageBox::question(this,QStringLiteral("未知节点"),QCoreApplication::translate("FppUi", "以下类型不可执行，仍保留原始参数并导入？\n")+ids.join("\n"))==QMessageBox::Yes){options.force=true;beginImport(path,options,stamp);return;}
        emit operationFinished(false);return;
    }
    if(report.legacyConversionRequired&&!report.legacyConfirmed){
        QMessageBox preview(this);preview.setWindowTitle(QCoreApplication::translate("FppUi", "旧格式转换预览"));preview.setText(QCoreApplication::translate("FppUi", "旧格式节点数：%1。确认转换为当前图？源文件不会改写。").arg(report.graph?report.graph->nodes.size():0));
        if(report.graph)preview.setDetailedText(text(report.graph->toJson().dump(2)));preview.setStandardButtons(QMessageBox::Yes|QMessageBox::Cancel);
        if(preview.exec()!=QMessageBox::Yes){emit operationFinished(false);return;}report.legacyConfirmed=true;
    }
    // A conversion preview runs a nested event loop; recheck before applying its result.
    if(stamp!=generation_){emit message(QCoreApplication::translate("FppUi", "导入期间图已修改；结果未应用，当前编辑已保留"));emit operationFinished(false);return;}
    const bool ok=applyImport(report);
    emit message(ok?objectResult(QCoreApplication::translate("FppUi", "已导入（可撤销）"),path,commands_.graph()):report.mode==2?QCoreApplication::translate("FppUi", "快捷模式文件请从配置库导入"):report.readOnly?QCoreApplication::translate("FppUi", "不支持的扩展：只读预览，当前图未替换"):QCoreApplication::translate("FppUi", "导入失败：")+text(report.error));
    if(report.readOnly&&report.graph){QMessageBox box(this);box.setText(QCoreApplication::translate("FppUi", "只读文档预览"));box.setDetailedText(text(report.graph->toJson().dump(2)));box.exec();}
    emit operationFinished(ok);
}
bool EditorWorkspace::confirmDiscard(){
    if(busy_){emit message(QCoreApplication::translate("FppUi", "文件操作进行中，请稍候"));return false;}
    if(!dirty())return true;
    const bool english = applicationLanguage() == "en";
    QStringList details;
    if (!accessibleName().isEmpty()) details << accessibleName();
    if (!path_.isEmpty()) details << QDir::toNativeSeparators(QFileInfo(path_).absoluteFilePath());
    details << (english ? QStringLiteral("This graph has unsaved changes. What would you like to do?")
                        : QStringLiteral("此图有未保存的更改。请选择如何处理。"));
    QMessageBox box(this);
    box.setIcon(QMessageBox::Question);
    box.setWindowTitle(english ? QStringLiteral("Unsaved changes") : QStringLiteral("未保存更改"));
    box.setTextFormat(Qt::PlainText);
    box.setText(details.join('\n'));
    box.setStandardButtons(QMessageBox::Yes | QMessageBox::No | QMessageBox::Cancel);
    box.button(QMessageBox::Yes)->setText(english ? QStringLiteral("Discard changes") : QStringLiteral("放弃更改"));
    box.button(QMessageBox::No)->setText(english ? QStringLiteral("Keep draft") : QStringLiteral("保留草稿"));
    box.button(QMessageBox::Cancel)->setText(english ? QStringLiteral("Cancel") : QStringLiteral("取消"));
    box.setDefaultButton(QMessageBox::Cancel);
    box.setEscapeButton(QMessageBox::Cancel);
    const auto answer = box.exec();
    if (answer == QMessageBox::Yes) {
        if (!persistence_.clearAutosave()) { emit message(text(persistence_.lastError().message)); return false; }
        return true;
    }
    if (answer != QMessageBox::No) return false;
    if (!matchesDraftBinding(commands_.graph())) {
        emit message(mediaId_.isEmpty() ? tr("容器源文件固定，请新建图文档或另存为独立文档后再更改")
                                       : tr("素材源文件已变化，请撤销源节点更改或另存独立副本"));
        return false;
    }
    if (!persistence_.saveAutosaveNow()) { emit message(text(persistence_.lastError().message)); return false; }
    return true;
}
void EditorWorkspace::restoreLastDraft() {
    if (busy_) return;
    QSettings settings;
    const auto draft = settings.value("editor/lastDraftPath").toString();
    const auto formal = settings.value("editor/lastDraftFile").toString();
    if (rejectOccupiedPath(formal) || rejectOccupiedPath(draft)) return;
    if (draft.isEmpty() || !QFileInfo::exists(draft)) { emit message(QCoreApplication::translate("FppUi", "没有可恢复的草稿")); return; }
    const auto recovered = persistence_.loadJson(draft);
    if (!recovered) { emit message(text(persistence_.lastError().message)); return; }
    const auto raw = recovered->extraFields.value("autosave_identity", model::Json{});
    const auto identity = raw.is_string() ? model::Json::parse(raw.get_ref<const std::string&>(), nullptr, false) : model::Json{};
    if (!identity.is_array() || identity.size() != 2 || !identity[0].is_string() || !identity[1].is_string() ||
        recovered->extraFields.value("autosave", model::Json{}) != true || recovered->readOnly) {
        emit message(QCoreApplication::translate("FppUi", "草稿只读或缺少有效对象身份，当前图未改动"));
        return;
    }
    // Preflight the draft path and its formal document before prompting or
    // changing the active document, history, source, or autosave identity.
    const auto kind = text(identity[0].get<std::string>());
    const auto key = text(identity[1].get<std::string>());
    const auto directory = QFileInfo(draft).absolutePath();
    persistence::PersistenceService candidate;
    if (!candidate.setAutosaveIdentity(kind, key, directory) || candidate.autosavePath() != QFileInfo(draft).absoluteFilePath() ||
        (kind != "file" && kind != "document" && kind != "container" && kind != "media") ||
        (kind == "file" ? formal.isEmpty() || key != persistence::PersistenceService::fileIdentity(formal) : !formal.isEmpty())) {
        emit message(QCoreApplication::translate("FppUi", "草稿身份与文件不匹配，当前图未改动"));
        return;
    }
    if (kind == "media" && (mediaId_.isEmpty() || key != persistence::PersistenceService::fileIdentity({}, mediaId_) ||
                             !sameMedia(recovered->graph, document_.graph))) {
        emit message(QCoreApplication::translate("FppUi", "该草稿属于其他项目素材；请打开对应素材以恢复，当前图未改动"));
        return;
    }
    persistence::Document baseline;
    if (kind == "file") {
        const auto loaded = candidate.loadJson(formal);
        if (!loaded) { emit message(text(candidate.lastError().message)); return; }
        if (loaded->readOnly) { emit message(QCoreApplication::translate("FppUi", "只读文档不应用草稿，当前图未改动")); return; }
        baseline = *loaded;
    } else if (kind == "container") {
        const auto sources = recovered->graph.extraFields.find("container_sources");
        if (sources == recovered->graph.extraFields.end() || containerDraftKey(*sources) != key) {
            emit message(tr("容器草稿无效或源文件顺序不匹配，已保留原草稿和当前图"));
            return;
        }
        baseline = blankDocument();
        baseline.graph.extraFields["container_sources"] = *sources;
    } else if (kind == "media" || draft == persistence_.autosavePath()) {
        baseline = document_;
    } else {
        // An untitled draft has no formal file. Undo must not
        // resurrect nodes from an unrelated document under its draft key.
        baseline.graph.documentId = recovered->graph.documentId;
    }
    if (!confirmDiscard()) return;
    if (!persistence_.setAutosaveIdentity(kind, key, directory)) { emit message(text(persistence_.lastError().message)); return; }
    replaceDocument(std::move(baseline), formal, kind == "media" ? mediaId_ : QString{}, false);
    if (!formal.isEmpty()) {
        settings.setValue("editor/lastFile", formal);
        recordRecentDocument(formal);
    }
    if (!commands_.edit([&](auto& graph) { graph = recovered->graph.deepCopy(); }, recovered->description)) {
        emit message(QCoreApplication::translate("FppUi", "自动草稿与正式图相同，无需恢复"));
        return;
    }
    persistence_.cancelAutosave();
    canvas_->fitToContent();
    emit message(objectResult(QCoreApplication::translate("FppUi", "已恢复自动草稿"), draft, commands_.graph()) + QCoreApplication::translate("FppUi", "，尚未正式保存"));
}
bool EditorWorkspace::openDocumentWithPrompt(const QString& path, QString* error) {
    if (error) error->clear();
    if (path.isEmpty() || rejectOccupiedPath(path, error) || !confirmDiscard()) return false;

    // Inspect only the requested file's draft without changing the active identity.
    persistence::PersistenceService candidate;
    if (!candidate.setAutosaveIdentity("file", persistence::PersistenceService::fileIdentity(path))) {
        const auto reason = text(candidate.lastError().message);
        if (error) *error = reason;
        emit message(reason);
        return false;
    }
    bool restore = false;
    if (candidate.hasAutosave()) {
        const auto answer = QMessageBox::question(this, QCoreApplication::translate("FppUi", "恢复草稿"),
            QCoreApplication::translate("FppUi", "此文档存在自动草稿，是否恢复？不恢复将打开正式图并保留草稿。"),
            QMessageBox::Yes | QMessageBox::No | QMessageBox::Cancel, QMessageBox::Cancel);
        if (answer == QMessageBox::Cancel) return false;
        restore = answer == QMessageBox::Yes;
    }
    if (openDocument(path, restore)) return true;
    if (error) *error = text(persistence_.lastError().message);
    return false;
}
void EditorWorkspace::chooseOpen() {
    const auto path = QFileDialog::getOpenFileName(this, QStringLiteral("打开图文档"), {}, QCoreApplication::translate("FppUi", "节点图 (*.json)"));
    openDocumentWithPrompt(path);
}
void EditorWorkspace::chooseSave(bool saveAs) {
    if (busy_) return;
    if (!saveAs && !mediaId_.isEmpty()) {
        if (!sameMedia(commands_.graph(), document_.graph)) {
            emit message(QStringLiteral("素材源文件已变化，请撤销源节点更改或另存独立副本"));
            emit operationFinished(false);
            return;
        }
        QString error;
        const bool ok = saveProjectMediaGraph(this, &error);
        if (ok) {
            emit message(objectResult(QCoreApplication::translate("FppUi", "已保存素材方案"), sourcePath_, commands_.graph()));
        } else {
            emit message(QCoreApplication::translate("FppUi", "素材方案保存失败，当前编辑已保留：") + error);
        }
        emit operationFinished(ok);
        return;
    }
    auto path = path_;
    if (saveAs || path.isEmpty()) {
        const auto title = mediaId_.isEmpty() ? QCoreApplication::translate("FppUi", "保存图文档") : QCoreApplication::translate("FppUi", "另存为独立文档副本");
        path = QFileDialog::getSaveFileName(this, title, path, QCoreApplication::translate("FppUi", "节点图 (*.json)"));
    }
    saveDocument(path);
}
void EditorWorkspace::chooseImport(){const auto path=QFileDialog::getOpenFileName(this,QStringLiteral("导入 FPPX"),{},QStringLiteral("FPPX (*.fppx)"));importFppx(path);}
void EditorWorkspace::chooseExport(){
    const auto path=QFileDialog::getSaveFileName(this,QStringLiteral("导出 FPPX"),{},QStringLiteral("FPPX (*.fppx)"));if(path.isEmpty())return;
    bool ok=false;persistence::ExportOptions options;options.description=QInputDialog::getMultiLineText(this,QCoreApplication::translate("FppUi", "导出说明"),QStringLiteral("说明"),text(persistence_.description()),&ok).toStdString();if(!ok)return;
    const QString method=QInputDialog::getItem(this,QCoreApplication::translate("FppUi", "加密方式"),QCoreApplication::translate("FppUi", "格式"),{QStringLiteral("不加密"),QStringLiteral("AES-128"),QStringLiteral("AES-256")},0,false,&ok);if(!ok)return;
    options.encrypted=method!=QStringLiteral("不加密");options.encryptAlgo=method=="AES-128"?1:2;
    if(options.encrypted){options.password=QInputDialog::getText(this,QCoreApplication::translate("FppUi", "加密口令"),QCoreApplication::translate("FppUi", "口令"),QLineEdit::Password,{},&ok).toStdString();if(!ok||options.password.empty())return;}
    exportFppx(path,options);
}
}
