#include "json_qdebug.h"
#include "main_window.h"
#include "editor_window.h"
#include "editor_workspace.h"
#include "canvas_view.h"
#include "library_panel.hpp"
#include "property_panel.h"
#include "theme.h"
#include <QAction>
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDockWidget>
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileDialog>
#include <QInputDialog>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMenu>
#include <QMessageBox>
#include <QMouseEvent>
#include <QProcess>
#include <QPushButton>
#include <QSettings>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QStatusBar>
#include <QTemporaryDir>
#include <QThreadPool>
#include <QTimer>
#include <QtTest>
#include <algorithm>
#include <cmath>
#include <set>
using namespace ffmpegpp;
namespace {
QString outPath(const QString& name) { return qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS")+"/"+name; }
bool writeJson(const QString& name,const model::Json& json) {
    QFile file(outPath(name));return file.open(QIODevice::WriteOnly)&&file.write(QByteArray::fromStdString(json.dump(2)))>0;
}
void mouseMove(canvas::CanvasView* c,QPoint p,Qt::MouseButtons buttons=Qt::LeftButton) {
    QMouseEvent event(QEvent::MouseMove,QPointF(p),QPointF(c->mapToGlobal(p)),Qt::NoButton,buttons,Qt::NoModifier);QApplication::sendEvent(c,&event);
}
void wire(canvas::CanvasView* c,const canvas::PortHit& from,const canvas::PortHit& to) {
    const auto start=c->worldToViewport(c->portPosition(from)).toPoint();const auto end=c->worldToViewport(c->portPosition(to)).toPoint();
    QTest::mousePress(c,Qt::LeftButton,Qt::NoModifier,start);mouseMove(c,end);QTest::mouseRelease(c,Qt::LeftButton,Qt::NoModifier,end);
}
QString lastMessage(const QSignalSpy& spy) {return spy.isEmpty()?QString():spy.last().at(0).toString();}
}
class VerificationMainWindowTest final:public QObject {
    Q_OBJECT
    QTemporaryDir settings_;
private slots:
    void initTestCase() {
        QVERIFY(settings_.isValid());
        QCoreApplication::setOrganizationName(QStringLiteral("ffmpegpp-verification-tests"));
        QStandardPaths::setTestModeEnabled(true);QSettings::setDefaultFormat(QSettings::IniFormat);QSettings::setPath(QSettings::IniFormat,QSettings::UserScope,settings_.path());
        QSettings::setPath(QSettings::IniFormat,QSettings::SystemScope,settings_.filePath("system"));
        QApplication::setAttribute(Qt::AA_DontUseNativeDialogs);theme::applyDark(*qApp);
        QVERIFY(!qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"));QVERIFY(QFileInfo::exists(qEnvironmentVariable("FFMPEGPP_LIB")));QVERIFY(QDir().mkpath(outPath({})));
        qInfo().noquote()<<"C3 real ABI:"<<qEnvironmentVariable("FFMPEGPP_LIB")<<"attempt c065deba-9d4f-4ba6-820e-7e955ee8fd28";
    }
    void init() { QSettings settings; settings.clear(); settings.sync(); QCOMPARE(settings.status(),QSettings::NoError); }
    void continuousThreeNodeMouseEditSaveReopen() {
        app::MainWindow w;w.show();w.editorWindow()->resize(1440,900);w.navigateTo(4);QCoreApplication::processEvents();auto* e=w.editor();auto* c=e->canvas();auto* s=e->commands();
        QVERIFY(!e->library()->isVisible());QVERIFY(!w.findChild<QDockWidget*>("properties_dock")->isVisible());QCOMPARE(s->graph().nodes.size(),size_t(2));
        e->library()->setCategory("audio");e->library()->setSearchText("audioVolume");e->library()->show();QCoreApplication::processEvents();
        auto* item=e->library()->entryList()->item(0);QVERIFY(item);const auto pos=e->library()->entryList()->visualItemRect(item).center();
        const auto untouched=s->graph().toJson();QTest::mouseClick(e->library()->entryList()->viewport(),Qt::LeftButton,Qt::NoModifier,pos);QVERIFY(s->graph().toJson()==untouched);
        QTest::mouseDClick(e->library()->entryList()->viewport(),Qt::LeftButton,Qt::NoModifier,pos);QCOMPARE(s->graph().nodes.size(),size_t(3));
        const auto process=QString::fromStdString(s->graph().nodes.back().id);QVERIFY(s->selection().contains(process));e->library()->hide();c->fitToContent();QCoreApplication::processEvents();
        wire(c,{"start","data_out",true,false,0},{process,"data_in",false,false,0});QCOMPARE(s->graph().connections.size(),size_t(1));
        wire(c,{process,"data_out",true,false,0},{"output","data_in",false,false,0});QCOMPARE(s->graph().connections.size(),size_t(2));
        QSignalSpy messages(e,&app::EditorWorkspace::message);const auto connected=s->graph().toJson();
        wire(c,{process,"data_out",true,false,0},{process,"data_in",false,false,0});QVERIFY(s->graph().toJson()==connected);QVERIFY(!lastMessage(messages).isEmpty());
        const auto center=c->worldToViewport(c->nodeRect(process).center()).toPoint();const auto old=s->graph().nodes.back();
        QTest::mousePress(c,Qt::LeftButton,Qt::NoModifier,center);mouseMove(c,center+QPoint(83,41));
        QVERIFY(!c->hitConnection(c->worldToViewport(c->portPosition({process,"data_in",false,false,0}))).isEmpty());
        QVERIFY(!c->hitConnection(c->worldToViewport(c->portPosition({process,"data_out",true,false,0}))).isEmpty());
        QTest::mouseRelease(c,Qt::LeftButton,Qt::NoModifier,center+QPoint(83,41));QVERIFY(s->graph().nodes.back().x!=old.x);QCOMPARE(std::fmod(s->graph().nodes.back().x,40.0),0.0);
        QCOMPARE(c->nodeRect(process).topLeft(),QPointF(s->graph().nodes.back().x,s->graph().nodes.back().y));
        s->setSelection({process});w.findChild<QDockWidget*>("properties_dock")->show();auto* gain=e->properties()->findChild<QLineEdit*>("field_volume_db");QVERIFY(gain);gain->setText("-3");
        QVERIFY(s->graph().nodes.back().params["volume_db"]==-3);s->setSelection({"output"});s->setSelection({process});QCOMPARE(e->properties()->findChild<QLineEdit*>("field_volume_db")->text(),QString("-3.0"));
        const auto edited=s->graph().toJson();w.editorWindow()->activateWindow();c->setFocus();QCoreApplication::processEvents();QTest::keyClick(c,Qt::Key_Z,Qt::ControlModifier);QVERIFY(s->graph().toJson()!=edited);QTest::keyClick(c,Qt::Key_Z,Qt::ControlModifier|Qt::ShiftModifier);QVERIFY(s->graph().toJson()==edited);
        QVERIFY(writeJson("c3-chain-before-save.json",edited));QVERIFY(w.editorWindow()->grab().save(outPath("c3-mouse-chain.png")));
        const auto formal=outPath("c3-chain.json");QSignalSpy done(e,&app::EditorWorkspace::operationFinished);e->saveDocument(formal);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst()[0].toBool());QVERIFY(!e->dirty());
        e->newDocument();QCOMPARE(s->graph().nodes.size(),size_t(2));QVERIFY(e->openDocument(formal));QVERIFY(s->graph().toJson()==edited);QCOMPARE(s->undoCount(),0);QVERIFY(!e->dirty());
        QVERIFY(writeJson("c3-chain-reopened.json",s->graph().toJson()));qInfo()<<"C3 continuous mouse chain: 3 nodes, 2 edges; self-loop rejected; -3dB; drag/undo/redo/save/reopen JSON equal";
        c->fitToContent();QCoreApplication::processEvents();QVERIFY(w.editorWindow()->grab().save(outPath("c3-reopened-panels.png")));
    }
    void visiblePropertyFormSurvivesHistoryAndReopen() {
        QTemporaryDir dir;
        app::MainWindow window;
        window.show();
        window.editorWindow()->resize(1440,900);
        window.navigateTo(4);
        auto* editor=window.editor();
        auto* stack=editor->commands();
        QVERIFY(editor->createNode("audioVolume",{},QPointF(350,300)));
        const auto nodeId=QString::fromStdString(stack->graph().nodes.back().id);
        auto* dock=window.findChild<QDockWidget*>("properties_dock");
        QVERIFY(dock);
        dock->show();
        const auto field=[&] { return editor->properties()->findChild<QLineEdit*>("field_volume_db"); };
        QTRY_VERIFY(field()&&field()->isVisible()&&!field()->visibleRegion().isEmpty());
        field()->setText("-3");
        QVERIFY(stack->graph().nodes.back().params["volume_db"]==-3);
        stack->setSelection({"output"});
        stack->setSelection({nodeId});
        QTRY_VERIFY(field()&&field()->isVisible()&&!field()->visibleRegion().isEmpty());
        QCOMPARE(field()->text().toDouble(),-3.0);
        const auto edited=stack->graph().toJson();
        QVERIFY(stack->undo());
        QVERIFY(stack->redo());
        QVERIFY(stack->graph().toJson()==edited);
        QTRY_VERIFY(field()&&field()->isVisible()&&!field()->visibleRegion().isEmpty());
        QCOMPARE(field()->text().toDouble(),-3.0);
        QVERIFY(window.editorWindow()->grab().save(outPath("f2-visible-properties-history.png")));
        QSignalSpy done(editor,&app::EditorWorkspace::operationFinished);
        const auto formal=dir.filePath("visible-property.json");
        editor->saveDocument(formal);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);
        QVERIFY(done.takeFirst()[0].toBool());
        editor->newDocument();
        QVERIFY(editor->openDocument(formal));
        QVERIFY(stack->graph().toJson()==edited);
        stack->setSelection({nodeId});
        QTRY_VERIFY(field()&&field()->isVisible()&&!field()->visibleRegion().isEmpty());
        QCOMPARE(field()->text().toDouble(),-3.0);
        QVERIFY(window.editorWindow()->grab().save(outPath("f2-visible-properties-reopened.png")));
        qInfo()<<"F2 visible property fields: selection switch, undo/redo, save/reopen retain -3dB; actual settled widgets visible";
    }

    void actualNumericBoundaryForms_data() {
        QTest::addColumn<QString>("type");QTest::addColumn<QString>("key");QTest::addColumn<double>("low");QTest::addColumn<double>("high");QTest::addColumn<double>("below");QTest::addColumn<double>("above");
        const auto row=[](const char* label,const char* type,const char* key,double lo,double hi,double below,double above){QTest::newRow(label)<<QString(type)<<QString(key)<<lo<<hi<<below<<above;};
        row("A02-subtitle-font","subtitle","font_size",12,72,11,73);row("A02-frame-rate","videoFrameRate","fps",1,240,0,241);
        row("A02-fade-in","videoFade","fade_in",0,60,-1,61);row("A02-fade-out","videoFade","fade_out",0,60,-1,61);
        row("A03-volume","audioVolume","volume_db",-30,30,-31,31);
        for(const auto* key:{"bass_db","mid_db","treble_db"})row(key,"audioEqualizer",key,-12,12,-13,13);
        for(const auto* type:{"audioSpectrum","audioWaveform"})for(const auto* key:{"width","height"}){const auto label=QString(type)+"-"+key;row(qPrintable(label),type,key,64,4096,63,4097);}
        row("A04-scale","imageScale","scale_factor",0.1,10,0.09,10.01);row("K02-sequence-fps","imageToVideo","framerate",1,60,0,61);
    }
    void actualNumericBoundaryForms() {
        QFETCH(QString,type);QFETCH(QString,key);QFETCH(double,low);QFETCH(double,high);QFETCH(double,below);QFETCH(double,above);
        app::MainWindow w;auto* e=w.editor();QVERIFY(e->createNode(type,{},QPointF(300,350)));auto* field=e->properties()->findChild<QLineEdit*>("field_"+key);auto* error=e->properties()->findChild<QLabel*>("error_"+key);QVERIFY(field);QVERIFY(error);
        for(const auto value:{low,high}){field->setText(QString::number(value,'g',12));QVERIFY2(error->text().isEmpty(),qPrintable(error->text()));QVERIFY(e->commands()->graph().nodes.back().params[key.toStdString()]==value);}
        for(const auto value:{below,above}){field->setText(QString::number(value,'g',12));QVERIFY(!error->text().isEmpty());}
        qInfo().noquote()<<"C3 form"<<type<<key<<"valid"<<low<<high<<"invalid"<<below<<above;
    }
    void defaultsCatalogCompatibilityAndOutputPreview() {
        app::MainWindow w;auto* e=w.editor();auto* s=e->commands();auto* p=e->library();QStringList available;
        p->setContainerContext(true);for(const auto& pair:{qMakePair("video",10),qMakePair("audio",14),qMakePair("image",5),qMakePair("generic",9),qMakePair("container",2)}){p->setCategory(pair.first);QCOMPARE(p->visibleEntryKeys().size(),pair.second);available+=p->visibleEntryKeys();}
        QCOMPARE(available.size(),40);QVERIFY(!available.contains("start"));QVERIFY(!available.contains("output"));QVERIFY(!p->requestCreate("unknown",{}));
        int legacy=0;for(const auto& d:model::NodeCatalog::builtInNodes()){if(!d.nodeType||d.id=="start"||d.id=="output"||*d.nodeType==model::PipelineStepType::plugin)continue;if(available.contains(QString::fromStdString(d.id)))continue;
            ++legacy;QVERIFY(e->createNode(QString::fromStdString(d.id),{{"kept","compatibility"}},{}));QCOMPARE(e->properties()->findChild<QLabel*>("properties_title")->text(),QString::fromStdString(d.label));QVERIFY(s->graph().nodes.back().params["kept"]=="compatibility");}
        QCOMPARE(legacy,11);
        for(const auto* type:{"audioVolume","audioEqualizer","imageRotate","imageToVideo","videoFilter"}){
            QVERIFY(e->createNode(type,{},{}));auto* prop=e->properties();
            if(QString(type)=="audioVolume")QCOMPARE(prop->findChild<QLineEdit*>("field_volume_db")->text().toDouble(),0.0);
            if(QString(type)=="audioEqualizer")for(const auto* key:{"bass_db","mid_db","treble_db"})QCOMPARE(prop->findChild<QLineEdit*>(QString("field_")+key)->text().toDouble(),0.0);
            if(QString(type)=="imageRotate")QCOMPARE(prop->findChild<QLineEdit*>("field_angle")->text().toDouble(),90.0);
            if(QString(type)=="imageToVideo"){QCOMPARE(prop->findChild<QLineEdit*>("field_framerate")->text().toDouble(),30.0);auto* format=prop->findChild<QComboBox*>("field_output_format");auto* codec=prop->findChild<QComboBox*>("field_video_codec");const auto values=[](QComboBox* c){QStringList result;for(int i=0;i<c->count();++i)if(c->itemData(i).isValid())result<<c->itemData(i).toString();return result;};QCOMPARE(values(format),(QStringList{"mp4","mkv","avi","webm"}));QCOMPARE(values(codec),(QStringList{"h264","h265","vp9"}));}
            if(QString(type)=="videoFilter")for(auto* flag:prop->findChildren<QCheckBox*>())QVERIFY(!flag->isChecked());
        }
        s->setSelection({"output"});auto* naming=e->properties()->findChild<QComboBox*>("field_naming_mode");QVERIFY(naming);naming->setCurrentIndex(naming->findData("suffix"));QCoreApplication::processEvents();
        const auto previewDir=outPath("preview-must-not-exist");e->properties()->findChild<QLineEdit*>("field_output_dir")->setText(previewDir);e->properties()->findChild<QLineEdit*>("field_naming_value")->setText("_check");QVERIFY(e->properties()->outputPreview().contains("_check"));QVERIFY(!QFileInfo::exists(previewDir));
        qInfo()<<"C3 40 grouped create entries, 11 existing compatible forms; zero/90/30 defaults; output preview creates no file";
    }
    void fileDialogCancelRetainsGraphAndCreatesNothing() {
        app::MainWindow w;w.show();auto* e=w.editor();QVERIFY(e->createNode("audioVolume",{},{}));const auto before=e->commands()->graph().toJson();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);QSignalSpy messages(e,&app::EditorWorkspace::message);
        w.navigateTo(4);
        for(const auto* action:{"editor_action_save_as","editor_action_export_fppx","editor_action_import_fppx"}){
            const auto target=outPath(QString(action)+"-cancelled.fppx");bool seen=false;QTimer response;response.setInterval(5);connect(&response,&QTimer::timeout,this,[&]{if(auto* dialog=qobject_cast<QFileDialog*>(QApplication::activeModalWidget())){seen=true;dialog->selectFile(target);dialog->reject();}});response.start();w.editorWindow()->findChild<QAction*>(action)->trigger();response.stop();
            QVERIFY(seen);QVERIFY(!QFileInfo::exists(target));QVERIFY(e->commands()->graph().toJson()==before);QCOMPARE(done.count(),0);
        }
        for(const auto& row:messages)QVERIFY(!row[0].toString().contains("成功"));qInfo()<<"C3 actual Qt save/export/import file dialogs cancelled: 0 success signals, JSON retained, target absent";
    }
    void timedDraftRecoveryBadDraftAndCloseRetention_data() {
        QTest::addColumn<bool>("focusFileName");
        QTest::newRow("normal-focus")<<false;
        QTest::newRow("focused-file-name")<<true;
    }
    void timedDraftRecoveryBadDraftAndCloseRetention() {
        QFETCH(bool,focusFileName);
        QTemporaryDir dir;app::MainWindow w;w.show();auto* e=w.editor();const auto formal=dir.filePath("formal.json");QSignalSpy done(e,&app::EditorWorkspace::operationFinished);
        e->saveDocument(formal);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst()[0].toBool());const auto saved=e->commands()->graph().toJson();
        QVERIFY(!QSettings().contains("editor/autosaveIntervalSec"));
        QCOMPARE(e->persistence()->autosaveIntervalMs(), 1200);
        QElapsedTimer elapsed;
        elapsed.start();
        QVERIFY(e->createNode("audioVolume",{},QPointF(350,300)));const auto draft=e->commands()->graph().toJson();const auto draftPath=e->persistence()->autosavePath();QVERIFY(!QFileInfo::exists(draftPath));QTRY_VERIFY_WITH_TIMEOUT(QFileInfo::exists(draftPath),2500);
        QVERIFY2(elapsed.elapsed() >= 1190, "Draft was written before the default debounce expired");
        QCOMPARE(e->persistence()->loadJson(draftPath)->graph.toJson(), draft);
        qInfo() << "S-02 default draft written after" << elapsed.elapsed() << "ms";
        bool closePrompt=false;QTimer closeResponse;closeResponse.setInterval(5);connect(&closeResponse,&QTimer::timeout,this,[&]{if(auto* box=qobject_cast<QMessageBox*>(QApplication::activeModalWidget())){closePrompt=true;box->button(QMessageBox::No)->click();}});closeResponse.start();QVERIFY(w.close());closeResponse.stop();QVERIFY(closePrompt);QVERIFY(QFileInfo::exists(draftPath));
        app::MainWindow reopened;reopened.show();auto* r=reopened.editor();
        bool chooser=false,recovery=false,nameInputFound=false,nameInputFocused=false;
        QString selectedPath;
        QTimer openResponse;openResponse.setInterval(5);
        connect(&openResponse,&QTimer::timeout,this,[&]{
            auto* modal=QApplication::activeModalWidget();
            if(auto* dialog=qobject_cast<QFileDialog*>(modal);dialog&&!chooser){
                chooser=true;
                auto* nameInput=dialog->findChild<QLineEdit*>("fileNameEdit");
                nameInputFound=nameInput!=nullptr;
                if(!nameInput){dialog->reject();return;}
                if(focusFileName){QApplication::setActiveWindow(dialog);nameInput->setFocus();nameInputFocused=nameInput->hasFocus();}
                connect(dialog,&QFileDialog::fileSelected,&openResponse,[&](const QString& path){selectedPath=path;});
                // selectFile() does not fill a visible file-name edit while it has focus.
                // Enter the absolute path as a user would, then let QFileDialog validate it.
                nameInput->setText(formal);
                QMetaObject::invokeMethod(dialog,"accept",Qt::QueuedConnection);
            }else if(auto* box=qobject_cast<QMessageBox*>(modal);box&&box->windowTitle()==QStringLiteral("恢复草稿")){
                recovery=true;box->button(QMessageBox::Yes)->click();
            }
        });
        openResponse.start();r->chooseOpen();openResponse.stop();
        QVERIFY(chooser);QVERIFY(nameInputFound);if(focusFileName)QVERIFY(nameInputFocused);QCOMPARE(selectedPath,formal);
        QVERIFY(recovery);QVERIFY(r->commands()->graph().toJson()==draft);QVERIFY(r->dirty());
        QSignalSpy messages(r,&app::EditorWorkspace::message);for(const auto& bytes:{QByteArray("{broken"),QByteArray("{\"graph\":{\"nodes\":[],\"connections\":[{\"id\":\"bad\",\"from\":\"gone\",\"to\":\"none\"}]}}")}){
            QFile file(draftPath);QVERIFY(file.open(QIODevice::WriteOnly|QIODevice::Truncate));file.write(bytes);file.close();QVERIFY(r->openDocument(formal,true));QVERIFY(r->commands()->graph().toJson()==saved);QVERIFY(lastMessage(messages).contains(QStringLiteral("草稿损坏")));QVERIFY(QFileInfo::exists(draftPath));
        }
        qInfo()<<"C3 default draft interval 1200ms, actual close No retains, actual open/recovery Yes restores JSON; malformed and dangling-reference drafts rejected";
    }
    void actualLegacyPreviewCancelAndStaleResult() {
        app::MainWindow w;w.show();auto* e=w.editor();auto* s=e->commands();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);QSignalSpy messages(e,&app::EditorWorkspace::message);
        model::PipelineGraph legacy;legacy.nodes.emplace_back("11111111-1111-4111-8111-111111111111",model::PipelineStepType::start,model::Json{{"file_media_type","video"}});legacy.nodes.emplace_back("22222222-2222-4222-8222-222222222222",model::PipelineStepType::output);legacy.connections.emplace_back("33333333-3333-4333-8333-333333333333",legacy.nodes[0].id,legacy.nodes[1].id);s->setGraph(legacy);
        persistence::ExportOptions options;options.formatVersion=1;const auto path=outPath("c3-legacy.fppx");e->exportFppx(path,options);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());
        e->newDocument();const auto before=s->graph().toJson();bool preview=false;QTimer response;response.setInterval(5);connect(&response,&QTimer::timeout,this,[&]{if(auto* box=qobject_cast<QMessageBox*>(QApplication::activeModalWidget());box&&box->windowTitle()==QStringLiteral("旧格式转换预览")){preview=true;box->button(QMessageBox::Cancel)->click();}});response.start();e->importFppx(path);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst()[0].toBool());response.stop();QVERIFY(preview);QVERIFY(s->graph().toJson()==before);
        const auto plain=outPath("c3-stale-import.fppx");e->exportFppx(plain);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());e->importFppx(plain);QVERIFY(e->createNode("audioReverse",{},QPointF(500,350)));const auto edited=s->graph().toJson();QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst()[0].toBool());QVERIFY(s->graph().toJson()==edited);QVERIFY(lastMessage(messages).contains(QStringLiteral("结果未应用")));
        // A model update may also arrive inside the conversion preview's nested loop.
        bool editedInPreview=false;model::Json duringPreview;QTimer mutate;mutate.setInterval(5);
        connect(&mutate,&QTimer::timeout,this,[&]{if(auto* box=qobject_cast<QMessageBox*>(QApplication::activeModalWidget());box&&box->windowTitle()==QStringLiteral("旧格式转换预览")){
            editedInPreview=e->createNode("audioVolume",{},QPointF(300,350));duringPreview=s->graph().toJson();box->button(QMessageBox::Yes)->click();}});
        messages.clear();mutate.start();e->importFppx(path);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst()[0].toBool());mutate.stop();QVERIFY(editedInPreview);QVERIFY(s->graph().toJson()==duringPreview);QVERIFY(lastMessage(messages).contains(QStringLiteral("结果未应用")));QVERIFY(!lastMessage(messages).contains(QStringLiteral("已导入")));
        qInfo()<<"C3 real legacy conversion preview Cancel retains graph; stale native or nested-preview import never applies or reports success";
    }
    void realContainerSourcesPreserveNumbersAndRejectBadOrder() {
        QTemporaryDir dir;QStringList paths;for(int i=0;i<3;++i){const auto path=dir.filePath(QString::number(i)+".avi");QProcess ffmpeg;ffmpeg.start("ffmpeg",{"-hide_banner","-loglevel","error","-threads","1","-f","lavfi","-i","color=c=black:s=64x64:d=0.2","-c:v","mpeg4","-threads","1","-y",path});QVERIFY(ffmpeg.waitForFinished(30000));QCOMPARE(ffmpeg.exitCode(),0);paths<<path;}
        app::MainWindow w;w.show();w.editorWindow()->resize(1024,768);w.navigateTo(4);auto* e=w.editor();e->setContainerSources(paths);QVERIFY(QThreadPool::globalInstance()->waitForDone(30000));QCoreApplication::processEvents();QVERIFY(e->library()->isContainerContext());e->library()->setCategory("container");QCOMPARE(e->library()->visibleEntryKeys().size(),2);
        const auto records=e->commands()->graph().extraFields["container_sources"];QCOMPARE(records.size(),size_t(3));for(int i=0;i<3;++i){QVERIFY(records[i]["index"]==i+1);QVERIFY(records[i]["path"]==paths[i].toStdString());}
        QVERIFY(e->library()->requestCreate("concatMedia",QPointF(400,350)));auto* mode=e->properties()->findChild<QComboBox*>("field_order_mode");QVERIFY(mode);QCOMPARE(mode->currentData().toString(),QString("index"));QCOMPARE(e->properties()->findChild<QComboBox*>("field_mode")->currentData().toString(),QString("copy"));mode->setCurrentIndex(mode->findData("manual"));QCoreApplication::processEvents();
        auto* order=e->properties()->findChild<QLineEdit*>("field_manual_order");auto* error=e->properties()->findChild<QLabel*>("error_manual_order");QVERIFY(order);QVERIFY(error);order->setText("3,2,1");QVERIFY(error->text().isEmpty());for(const auto* bad:{"1,1,3","1,3","1,2,9"}){order->setText(bad);QVERIFY(!error->text().isEmpty());}order->setText("3,2,1");
        const auto graph=e->commands()->graph().toJson();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);const auto formal=dir.filePath("container.json");e->saveDocument(formal);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst()[0].toBool());e->newDocument();QVERIFY(e->openDocument(formal));QVERIFY(e->commands()->graph().toJson()==graph);
        e->canvas()->fitToContent();QCoreApplication::processEvents();QVERIFY(w.editorWindow()->grab().save(outPath("c3-container.png")));QVERIFY(writeJson("c3-container.json",graph));qInfo()<<"C3 three real probed container records, exact numbering/manual order persisted, duplicate/missing/invalid orders visible";
    }
    void realOptionalExtensionReadOnlyAndNativeQuickMode() {
        const auto quickPath=outPath("c3-native-quick.fppx");
        {backend::CAbiBackend native(qEnvironmentVariable("FFMPEGPP_LIB").toStdString());QVERIFY(native.init());
            const model::Json item={{"key","audioVolume"},{"params",model::Json::object()},{"enabled",true}};
            const model::Json params={{"path",quickPath.toStdString()},{"format_version",3},{"mode",2},{"quick_items",model::Json::array({item})}};
            const model::Json request={{"id","c3-native-quick"},{"action","fppx2_export"},{"params",params}};
            const auto reply=native.request(request.dump()).get();QVERIFY(reply.ok());const auto json=model::Json::parse(reply.value()->json);QVERIFY2(json.value("success",false),reply.value()->json.c_str());native.shutdown();}
        app::MainWindow w;w.show();auto* e=w.editor();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);QSignalSpy messages(e,&app::EditorWorkspace::message);const auto before=e->commands()->graph().toJson();
        e->importFppx(quickPath);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst()[0].toBool());QVERIFY(lastMessage(messages).contains(QStringLiteral("快捷模式")));QVERIFY(e->commands()->graph().toJson()==before);
        const auto plainPath=outPath("c3-native-plain.fppx");e->exportFppx(plainPath);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());
        QFile plain(plainPath);QVERIFY(plain.open(QIODevice::ReadOnly));const auto bytes=plain.readAll();QCOMPARE(bytes.mid(0,4),QByteArray("FPPX"));QCOMPARE(static_cast<unsigned char>(bytes[8]),0);
        // Fixture only: append unknown OPTIONAL frame to native unencrypted V3;
        // update its public body length and SHA256 integrity with Qt's existing API.
        // The real unchanged parser must classify this file read-only.
        auto body=bytes.mid(20,bytes.size()-52);body.append(QByteArray::fromHex("006400010000000003616263"));auto header=bytes.left(20);
        const auto length=static_cast<quint32>(body.size());for(int i=0;i<4;++i)header[16+i]=static_cast<char>((length>>(24-8*i))&0xff);
        auto optional=header+body;optional+=QCryptographicHash::hash(optional,QCryptographicHash::Sha256);const auto readonlyPath=outPath("c3-native-optional-readonly.fppx");QFile fixture(readonlyPath);QVERIFY(fixture.open(QIODevice::WriteOnly));QCOMPARE(fixture.write(optional),optional.size());fixture.close();
        bool preview=false;QTimer response;response.setInterval(5);connect(&response,&QTimer::timeout,this,[&]{if(auto* box=qobject_cast<QMessageBox*>(QApplication::activeModalWidget());box&&box->text()==QStringLiteral("只读文档预览")){preview=true;box->accept();}});response.start();e->importFppx(readonlyPath);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst()[0].toBool());response.stop();QVERIFY(preview);QVERIFY(lastMessage(messages).contains(QStringLiteral("只读")));QVERIFY(e->commands()->graph().toJson()==before);
        QVERIFY(fixture.open(QIODevice::ReadOnly));QCOMPARE(fixture.readAll(),optional);qInfo()<<"C3 native mode2 rejected; native V3 plus optional-module fixture parsed read-only, actual preview dismissed, graph/source file unchanged";
    }
    void successStatusIdentifiesSavedObject() {
        QTemporaryDir dir;app::MainWindow w;auto* e=w.editor();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);QSignalSpy messages(e,&app::EditorWorkspace::message);const auto path=dir.filePath("unique-object.json");e->saveDocument(path);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst()[0].toBool());const auto text=lastMessage(messages);qInfo().noquote()<<"R-02 observed save success status:"<<text;
        QVERIFY2(text.contains(path)||text.contains(QFileInfo(path).fileName())||text.contains(QString::number(e->commands()->graph().nodes.size())),"R-02: success status must identify object, quantity, or result location");
        w.show();QCoreApplication::processEvents();QVERIFY(w.statusBar()->currentMessage().contains(path));QVERIFY(w.findChild<QLabel*>("document_status")->text().contains(QFileInfo(path).fileName()));
        QVERIFY(w.grab().save(outPath("repair-r02-saved-object.png")));
        const auto exported=dir.filePath("identified-result.fppx");e->exportFppx(exported);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());
        QVERIFY(lastMessage(messages).contains(exported));QVERIFY(w.statusBar()->currentMessage().contains(exported));
        QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));e->importFppx(exported);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());
        QVERIFY(lastMessage(messages).contains(exported));QVERIFY(lastMessage(messages).contains(QStringLiteral("已导入")));
        QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));const auto recovered=e->commands()->graph().toJson();QVERIFY(e->persistence()->saveAutosaveNow());const auto draft=e->persistence()->autosavePath();
        QVERIFY(e->openDocument(path,true));QVERIFY(e->commands()->graph().toJson()==recovered);QVERIFY(e->dirty());
        QVERIFY(lastMessage(messages).contains(draft));QVERIFY(lastMessage(messages).contains(QStringLiteral("已恢复")));QVERIFY(lastMessage(messages).contains(QStringLiteral("尚未正式保存")));
        qInfo().noquote()<<"R-02 save/export/import/recover status identities:"<<text<<";"<<exported<<";"<<lastMessage(messages);
    }
    void roundTwoValidationRuleListsThroughRealAction() {
        app::MainWindow w;w.show();auto* e=w.editor();w.navigateTo(4);auto* action=w.editorWindow()->findChild<QAction*>("editor_action_validate_graph");QVERIFY(action);
        model::PipelineGraph valid;valid.nodes.emplace_back("source",model::PipelineStepType::start);valid.nodes.emplace_back("gain",model::PipelineStepType::audioVolume);valid.nodes.emplace_back("sink",model::PipelineStepType::output);valid.connections={{"input","source","gain"},{"output","gain","sink"}};
        std::vector<std::pair<model::PipelineGraph,QStringList>> cases;
        cases.push_back({valid,{}});
        auto bad=valid.deepCopy();bad.nodes[1].params["volume_db"]=31;cases.push_back({bad,{"gain","volume_db"}});
        bad=valid.deepCopy();bad.nodes[0].params["file_media_type"]="video";cases.push_back({bad,{"input",QStringLiteral("连线策略")}});
        bad=valid.deepCopy();bad.connections.emplace_back("cycle","gain","source");cases.push_back({bad,{"cycle",QStringLiteral("拓扑")}});
        bad=valid.deepCopy();bad.nodes[1].type=model::PipelineStepType::unknown;bad.nodes[1].unknownTypeName="future.processor";cases.push_back({bad,{"gain",QStringLiteral("支持类型")}});
        bad=valid.deepCopy();bad.nodes[1].type=model::PipelineStepType::mediaScale;cases.push_back({bad,{"gain","media_type"}});
        bad=valid.deepCopy();bad.logicBlocks.emplace_back("one",model::LogicBlockType::group,"One",std::vector<std::string>{"gain"});bad.logicBlocks.emplace_back("two",model::LogicBlockType::group,"Two",std::vector<std::string>{"gain"});cases.push_back({bad,{"gain",QStringLiteral("归属")}});
        model::PipelineGraph clips;clips.nodes.emplace_back("source",model::PipelineStepType::start,model::Json{{"source_metadata",{{"duration",10}}}});clips.nodes.emplace_back("first",model::PipelineStepType::clip,model::Json{{"start_time",1},{"end_time",5}});clips.nodes.emplace_back("second",model::PipelineStepType::clip,model::Json{{"start_time",0},{"end_time",5}});clips.nodes.emplace_back("sink",model::PipelineStepType::output);clips.connections={{"a","source","first"},{"b","first","second"},{"c","second","sink"}};cases.push_back({clips,{"second",QStringLiteral("4 秒")}});
        model::Json evidence=model::Json::array();QSignalSpy ops(e,&app::EditorWorkspace::operationFinished);
        for(const auto& [graph,expected]:cases){
            e->commands()->setGraph(graph);e->persistence()->cancelAutosave();const auto before=e->commands()->graph().toJson();const auto history=e->commands()->undoCount();const bool dirty=e->dirty();QSignalSpy mutations(e->commands(),&commands::GraphCommandStack::graphChanged);
            action->trigger();auto* dialog=w.editorWindow()->findChild<QDialog*>("editor_graph_validation_dialog");QVERIFY(dialog);QTRY_VERIFY(dialog->isVisible());auto* list=dialog->findChild<QListWidget*>("editor_graph_validation_errors");QVERIFY(list);QStringList rows;for(int i=0;i<list->count();++i)rows<<list->item(i)->text();const auto text=rows.join("\n");
            if(expected.isEmpty())QVERIFY2(text.isEmpty(),qPrintable(text));else for(const auto& token:expected)QVERIFY2(text.contains(token),qPrintable(token+": "+text));
            QCOMPARE(mutations.count(),0);QCOMPARE(ops.count(),0);QCOMPARE(e->commands()->undoCount(),history);QCOMPARE(e->dirty(),dirty);QVERIFY(e->commands()->graph().toJson()==before);evidence.push_back({{"expected",expected.join(" | ").toStdString()},{"errors",text.toStdString()}});
            // Invalid and valid results both close when the graph changes; an old
            // result cannot remain visible as a claim about the current graph.
            QVERIFY(e->createNode("audioReverse",{},QPointF(800,500)));QTRY_VERIFY(!dialog->isVisible());QCoreApplication::sendPostedEvents(nullptr,QEvent::DeferredDelete);
        }
        QVERIFY(writeJson("r2-validation-action-cases.json",evidence));qInfo()<<"T8 real menu validation: complete legal chain, field/media/topology/type/generic/block/clip errors; graph/history/dirty immutable; stale dialog closes";
    }
    void roundTwoLastDraftRecoveryStatusNamesObject() {
        QTemporaryDir dir;app::MainWindow w;w.show();auto* e=w.editor();const auto formal=dir.filePath("round-two-formal.json");QSignalSpy done(e,&app::EditorWorkspace::operationFinished),messages(e,&app::EditorWorkspace::message);
        e->saveDocument(formal);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst()[0].toBool());
        QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));const auto recovered=e->commands()->graph().toJson();QVERIFY(e->persistence()->saveAutosaveNow());const auto draft=e->persistence()->autosavePath();
        e->newDocument();QVERIFY(!e->dirty());w.navigateTo(4);auto* recovery=w.editorWindow()->findChild<QAction*>("editor_action_restore_draft");QVERIFY(recovery);messages.clear();recovery->trigger();
        QVERIFY(e->commands()->graph().toJson()==recovered);QVERIFY(e->dirty());const auto message=lastMessage(messages);QVERIFY(message.contains(draft));QVERIFY(message.contains(QStringLiteral("3 个节点")));QVERIFY(message.contains(QStringLiteral("尚未正式保存")));QCOMPARE(w.statusBar()->currentMessage(),message);
        QVERIFY(writeJson("r2-last-draft-status.json",model::Json{{"draftPath",draft.toStdString()},{"message",message.toStdString()},{"graph",recovered}}));QVERIFY(w.editorWindow()->grab().save(outPath("r2-last-draft-recovery.png")));qInfo().noquote()<<"T8 actual recover-last-draft menu:"<<message;
    }
    void roundTwoRealPluginPlanThroughMenu() {
        if(qEnvironmentVariable("PLUGIN_CATALOG_REAL_ON")!="1")QSKIP("ON-only native WAMR validation action");
        app::MainWindow w;w.show();auto* e=w.editor();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);e->refreshPlugins(qEnvironmentVariable("FFMPEGPP_PLUGIN_TEST_ROOT"),true);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());
        e->library()->setCategory("plugin");QVERIFY(!e->library()->visibleEntryKeys().isEmpty());QVERIFY(e->library()->requestCreate(e->library()->visibleEntryKeys().first(),QPointF(400,300)));const auto id=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));QVERIFY(e->connectPorts({id,"data_out",true,false,0},{"output","data_in",false,false,0}));
        const auto before=e->commands()->graph().toJson();const auto history=e->commands()->undoCount();const auto dirty=e->dirty();w.navigateTo(4);auto* action=w.editorWindow()->findChild<QAction*>("editor_action_validate_graph");QVERIFY(action);action->trigger();auto* dialog=w.editorWindow()->findChild<QDialog*>("editor_graph_validation_dialog");QVERIFY(dialog);QTRY_VERIFY(dialog->isVisible());QCOMPARE(dialog->findChild<QListWidget*>("editor_graph_validation_errors")->count(),0);
        e->refreshPlugins({},false);QTRY_VERIFY(!dialog->isVisible());QCoreApplication::sendPostedEvents(nullptr,QEvent::DeferredDelete);action->trigger();dialog=w.editorWindow()->findChild<QDialog*>("editor_graph_validation_dialog");QVERIFY(dialog);QTRY_VERIFY(dialog->isVisible());auto* list=dialog->findChild<QListWidget*>("editor_graph_validation_errors");QStringList rows;for(int i=0;i<list->count();++i)rows<<list->item(i)->text();const auto errors=rows.join("\n");QVERIFY(errors.contains(id));QVERIFY(errors.contains(QStringLiteral("插件目录")));QVERIFY(errors.contains(QStringLiteral("快照不提供执行资格")));QVERIFY(e->commands()->graph().toJson()==before);QCOMPARE(e->commands()->undoCount(),history);QCOMPARE(e->dirty(),dirty);
        QVERIFY(writeJson("r2-real-plugin-plan-revoked.json",model::Json{{"graph",before},{"errors",errors.toStdString()}}));QVERIFY(dialog->grab().save(outPath("r2-real-plugin-plan-revoked.png")));dialog->reject();qInfo()<<"T8 native SDK audio_gain real validation menu: current enabled catalog accepts; disable closes stale result and rejects preserved snapshot";
    }
    void graphTaskValidationEntryIsAvailable() {
        app::MainWindow w;w.show();w.navigateTo(4);auto* editorWindow=w.editorWindow();auto* e=w.editor();QVERIFY(editorWindow&&editorWindow->isVisible());QVERIFY(e->createNode("mediaScale",{},QPointF(400,300)));auto* validation=editorWindow->findChild<QAction*>("editor_action_validate_graph");QVERIFY(validation);
        QVERIFY(editorWindow->grab().save(outPath("c3-validation-entry.png")));
        QVERIFY2(validation,"R-01: no reachable graph/task validation action; untyped generic and disconnected graph cannot display per-node/rule task errors");
        QCOMPARE(validation->objectName(),QString("editor_action_validate_graph"));
        QVERIFY(editorWindow->findChild<QMenu*>("menu_edit")->actions().contains(validation));
        QTemporaryDir files;QVERIFY(e->commands()->edit([&](auto& graph){graph.nodes[1].params["output_dir"]=files.path().toStdString();}));
        const auto before=e->commands()->graph().toJson();const auto history=e->commands()->undoCount();const auto dirty=e->dirty();
        const auto generic=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QSignalSpy mutations(e->commands(),&commands::GraphCommandStack::graphChanged),operations(e,&app::EditorWorkspace::operationFinished);
        e->persistence()->cancelAutosave();const auto existing=QDir(files.path()).entryList();
        validation->trigger();auto* dialog=editorWindow->findChild<QDialog*>("editor_graph_validation_dialog");QVERIFY(dialog);QTRY_VERIFY(dialog->isVisible());
        auto* list=dialog->findChild<QListWidget*>("editor_graph_validation_errors");QVERIFY(list);QVERIFY(list->count()>0);
        QStringList rows;for(int i=0;i<list->count();++i)rows<<list->item(i)->text();const auto errors=rows.join("\n");
        QVERIFY(errors.contains(generic));QVERIFY(errors.contains("media_type"));QVERIFY(errors.contains(QStringLiteral("数据输入")));QVERIFY(errors.contains(QStringLiteral("数据输出")));QVERIFY(errors.contains("start"));QVERIFY(errors.contains("output"));
        QVERIFY(dialog->findChild<QLabel*>("editor_graph_validation_summary")->text().contains(QStringLiteral("未通过")));
        const auto scope=dialog->findChild<QLabel*>("editor_graph_validation_scope")->text();QVERIFY(scope.contains(QStringLiteral("未运行")));
        QCOMPARE(mutations.count(),0);QCOMPARE(operations.count(),0);QCOMPARE(e->commands()->undoCount(),history);QCOMPARE(e->dirty(),dirty);QVERIFY(e->commands()->graph().toJson()==before);QCOMPARE(QDir(files.path()).entryList(),existing);
        QVERIFY(writeJson("repair-r01-node-rule-errors.json",rows.join("\n").toStdString()));QVERIFY(dialog->grab().save(outPath("repair-r01-invalid-plan.png")));
        dialog->reject();QCoreApplication::sendPostedEvents(nullptr,QEvent::DeferredDelete);
        model::PipelineGraph valid;valid.nodes.emplace_back("source",model::PipelineStepType::start);valid.nodes.emplace_back("sink",model::PipelineStepType::output);valid.connections.emplace_back("path","source","sink");e->commands()->setGraph(valid);
        validation->trigger();dialog=editorWindow->findChild<QDialog*>("editor_graph_validation_dialog");QVERIFY(dialog);QTRY_VERIFY(dialog->isVisible());
        QCOMPARE(dialog->findChild<QListWidget*>("editor_graph_validation_errors")->count(),0);const auto summary=dialog->findChild<QLabel*>("editor_graph_validation_summary")->text();QVERIFY(summary.contains(QStringLiteral("通过")));QVERIFY(summary.contains(QStringLiteral("尚未执行")));
        QVERIFY(dialog->grab().save(outPath("repair-r01-valid-plan.png")));dialog->reject();
        qInfo()<<"R-01 actual menu action displays per-node/rule errors; valid chain passes plan only; graph/history/dirty unchanged, no operation or media output";
    }
};
QTEST_MAIN(VerificationMainWindowTest)
#include "verification_main_window_test.moc"
