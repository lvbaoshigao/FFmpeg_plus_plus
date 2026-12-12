#include "main_window.h"
#include "editor_workspace.h"
#include "canvas_view.h"
#include "library_panel.hpp"
#include "property_panel.h"
#include "logic_blocks.hpp"
#include "logic_block_dialog.hpp"
#include <QCheckBox>
#include <QDialogButtonBox>
#include <QStatusBar>
#include <QSettings>
#include <QCryptographicHash>
#include "gate_engine.hpp"
#include <QAction>
#include <QApplication>
#include <QDockWidget>
#include <QDir>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QFile>
#include <QFileInfo>
#include <QLineEdit>
#include <QInputDialog>
#include <QImage>
#include <QMessageBox>
#include <QTimer>
#include <QThreadPool>
#include "theme.h"
#include <QListWidget>
#include <QPushButton>
#include <QPointer>
#include <QProcess>
#include <QPlainTextEdit>
#include <QScrollBar>
#include <QComboBox>
#include <QLabel>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QStandardPaths>
#include <QMimeData>
#include <QtTest>
#include <cmath>
#include <memory>
using namespace ffmpegpp;
class EditorWorkspaceTest final:public QObject {
    Q_OBJECT
private slots:
    void initTestCase(){QStandardPaths::setTestModeEnabled(true);theme::applyDark(*qApp);}
    void initialAndNewDocumentFitVisibleCanvas(){
        app::MainWindow w;w.resize(1024,768);w.show();QCoreApplication::processEvents();auto* e=w.editor();
        for(const auto& node:e->commands()->graph().nodes)QVERIFY(e->canvas()->visibleWorldRect().contains(e->canvas()->nodeRect(QString::fromStdString(node.id))));
        e->canvas()->centerOn({100000,-100000});e->newDocument();
        for(const auto& node:e->commands()->graph().nodes)QVERIFY(e->canvas()->visibleWorldRect().contains(e->canvas()->nodeRect(QString::fromStdString(node.id))));
        const auto viewport=e->canvas()->viewport();auto* nav=w.findChild<QListWidget*>("main_navigation");nav->setCurrentRow(1);nav->setCurrentRow(0);QCOMPARE(e->canvas()->viewport().offset,viewport.offset);QCOMPARE(e->canvas()->zoom(),viewport.scale);
    }
    void mimeDropUsesWorldCoordinates(){
        app::MainWindow w;w.show();QTest::qWait(30);auto* e=w.editor();auto* c=e->canvas();
        c->setViewport({{83,-61},1.35});const QPoint point(260,180);const auto expected=c->viewportToWorld(point);
        std::unique_ptr<QMimeData> mime(widgets::NodeLibraryPanel::createNodeMimeData("audioVolume","audioVolume"));
        const auto count=e->commands()->graph().nodes.size();
        QDragEnterEvent enter(point,Qt::CopyAction,mime.get(),Qt::LeftButton,Qt::NoModifier);QApplication::sendEvent(c,&enter);QVERIFY(enter.isAccepted());
        QDropEvent drop(point,Qt::CopyAction,mime.get(),Qt::LeftButton,Qt::NoModifier);QApplication::sendEvent(c,&drop);
        QCOMPARE(e->commands()->graph().nodes.size(),count+1);const auto& node=e->commands()->graph().nodes.back();
        QCOMPARE(node.type,model::PipelineStepType::audioVolume);QCOMPARE(node.x,expected.x());QCOMPARE(node.y,expected.y());
        QVERIFY(e->commands()->selection().contains(QString::fromStdString(node.id)));QVERIFY(e->dirty());
    }
    void navigationAndGrid(){
        app::MainWindow w;w.show();auto* n=w.findChild<QListWidget*>("main_navigation");QCOMPARE(n->currentRow(),0);
        const auto graph=w.editor()->commands()->graph().toJson();w.setPluginsEnabled(true);
        auto* button=w.findChild<QPushButton*>("navigation_collapse_button");button->click();QTest::qWait(180);QCOMPARE(n->item(4)->text(),QStringLiteral("插"));button->click();QTest::qWait(180);QCOMPARE(n->item(4)->text(),QStringLiteral("插件"));
        n->setCurrentRow(1);n->setCurrentRow(0);QVERIFY(graph==w.editor()->commands()->graph().toJson());
        auto* action=w.findChild<QAction*>("view_toggle_grid");QVERIFY(w.editor()->canvas()->gridVisible());action->trigger();QVERIFY(!w.editor()->canvas()->gridVisible());action->trigger();QVERIFY(w.editor()->canvas()->gridVisible());
    }
    void propertiesAndTextFocus(){
        app::MainWindow w;w.show();auto* e=w.editor();QVERIFY(e->createNode("audioVolume",{},QPointF(400,350)));
        auto* dock=w.findChild<QDockWidget*>("properties_dock");dock->show();QCoreApplication::processEvents();
        auto* line=e->properties()->findChild<QLineEdit*>("field_node_name");QVERIFY(line);line->setFocus();QTest::keyClicks(line,"voice");
        QCOMPARE(e->commands()->graph().nodes.back().params["node_name"],model::Json("voice"));
        const auto count=e->commands()->graph().nodes.size();const auto history=e->commands()->undoCount();
        QTest::keyClick(line,Qt::Key_A,Qt::ControlModifier);QTest::keyClick(line,Qt::Key_C,Qt::ControlModifier);QTest::keyClick(line,Qt::Key_V,Qt::ControlModifier);
        QCOMPARE(e->commands()->graph().nodes.size(),count);QCOMPARE(e->commands()->undoCount(),history);
        e->canvas()->setFocus();QTest::keyClick(e->canvas(),Qt::Key_C,Qt::ControlModifier);QTest::keyClick(e->canvas(),Qt::Key_V,Qt::ControlModifier);
        QCOMPARE(e->commands()->graph().nodes.size(),count+1);QVERIFY(e->commands()->undo());QCOMPARE(e->commands()->graph().nodes.size(),count);
    }
    void connectionsBlocksAndHistory(){
        app::MainWindow w;w.show();auto* e=w.editor();auto* stack=e->commands();
        QVERIFY(e->createNode("avProcess",{},QPointF(380,200)));const auto id=QString::fromStdString(stack->graph().nodes.back().id);
        canvas::PortHit a{"start","data_out",true,false,0},b{id,"data_in",false,false,0};
        QVERIFY(e->connectPorts(a,b));const auto valid=stack->graph().toJson();QVERIFY(!e->connectPorts(a,b));QVERIFY(stack->graph().toJson()==valid);
        QVERIFY(!e->connectPorts(b,a));QVERIFY(e->createBlock(model::LogicBlockType::loop));const auto block=stack->graph().logicBlocks.front().id;
        const auto before=stack->graph().toJson();QVERIFY(stack->edit([&](auto& g){QVERIFY(logic::LogicBlockController::moveInGraph(g,block,80,40).ok);}));
        QVERIFY(stack->undo());QVERIFY(stack->graph().toJson()==before);QVERIFY(stack->redo());
        e->canvas()->blockCollapseRequested(QString::fromStdString(block),true);QVERIFY(!e->canvas()->nodesInRect({-10000,-10000,20000,20000}).contains(id));
        e->canvas()->setSelection({id});QVERIFY(!e->canvas()->selection().contains(id));
    }
    void edgeSelectionDeleteAndUndo(){
        app::MainWindow w;w.show();QCoreApplication::processEvents();auto* e=w.editor();auto* c=e->canvas();
        QVERIFY(e->connectPorts({"start","data_out",true,false,0},{"output","data_in",false,false,0}));
        const auto before=e->commands()->graph().toJson();const auto history=e->commands()->undoCount();
        const auto p=(c->portPosition({"start","data_out",true,false,0})+c->portPosition({"output","data_in",false,false,0}))/2;
        QTest::mouseClick(c,Qt::LeftButton,Qt::NoModifier,c->worldToViewport(p).toPoint());
        QVERIFY(!c->selectedConnection().isEmpty());QVERIFY(e->commands()->selection().isEmpty());QVERIFY(w.findChild<QAction*>("action_delete")->isEnabled());
        w.activateWindow();c->setFocus();QCoreApplication::processEvents();QSignalSpy triggered(w.findChild<QAction*>("action_delete"),&QAction::triggered);
        QTest::keyClick(c,Qt::Key_Delete);QCOMPARE(triggered.count(),1);QCOMPARE(e->commands()->graph().connections.size(),size_t(0));QCOMPARE(e->commands()->undoCount(),history+1);
        QVERIFY(e->commands()->undo());QVERIFY(e->commands()->graph().toJson()==before);
    }
    void creationAcknowledgementAndMove(){
        app::MainWindow w;w.show();auto* e=w.editor();auto* library=e->library();library->setCategory("control");e->commands()->setSelection({});
        const auto failures=library->useCount("block:loop");QVERIFY(library->requestCreate("block:loop",{}));QCOMPARE(library->useCount("block:loop"),failures);
        const auto use=library->useCount("gate:and");QVERIFY(library->requestCreate("gate:and",{440,360}));QCOMPARE(library->useCount("gate:and"),use+1);QVERIFY(e->commands()->undo());QVERIFY(e->commands()->redo());QCOMPARE(library->useCount("gate:and"),use+1);
        auto* c=e->canvas();const auto id=QString::fromStdString(e->commands()->graph().nodes.back().id);const auto rect=c->nodeRect(id);const auto point=c->worldToViewport(rect.center()).toPoint();
        QTest::mousePress(c,Qt::LeftButton,Qt::NoModifier,point);QTest::mouseMove(c,point+QPoint(87,42));QTest::mouseRelease(c,Qt::LeftButton,Qt::NoModifier,point+QPoint(87,42));
        QVERIFY(e->commands()->graph().nodes.back().x!=440);QCOMPARE(std::fmod(e->commands()->graph().nodes.back().x,40.0),0.0);
    }
    void saveReopenFailureAndDraft(){
        QTemporaryDir dir;QVERIFY(dir.isValid());app::MainWindow w;auto* e=w.editor();e->persistence()->setAutosavePath(dir.filePath("draft.json"));
        QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));const auto graph=e->commands()->graph().toJson();
        QSignalSpy done(e,&app::EditorWorkspace::operationFinished);e->saveDocument(dir.filePath("document.json"));QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst().at(0).toBool());QVERIFY(!e->dirty());
        QVERIFY(e->createNode("audioReverse",{},QPointF(550,350)));const auto changed=e->commands()->graph().toJson();
        e->saveDocument(dir.path());QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(!done.takeFirst().at(0).toBool());QVERIFY(e->dirty());QVERIFY(e->commands()->graph().toJson()==changed);
        QVERIFY(e->persistence()->saveAutosaveNow());QVERIFY(e->openDocument(dir.filePath("document.json"),true));QVERIFY(e->commands()->graph().toJson()==changed);
        QVERIFY(e->openDocument(dir.filePath("document.json")));QVERIFY(e->commands()->graph().toJson()==graph);
    }
    void realWindowScreenshots(){
        const auto out=qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");QVERIFY(!out.isEmpty());QVERIFY(QDir().mkpath(out));
        app::MainWindow w;w.resize(1440,900);w.show();auto* e=w.editor();
        QVERIFY(e->createNode("avProcess",{},QPointF(380,200)));const auto process=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->connectPorts({"start","data_out",true,false,0},{process,"data_in",false,false,0}));
        QVERIFY(e->connectPorts({process,"data_out",true,false,0},{"output","data_in",false,false,0}));
        e->canvas()->fitToContent();QTest::qWait(80);QVERIFY(w.grab().save(out+"/editor-chain.png"));
        w.findChild<QDockWidget*>("properties_dock")->show();w.findChild<QDockWidget*>("node_library_dock")->show();QCoreApplication::processEvents();e->canvas()->fitToContent();QTest::qWait(80);QVERIFY(w.grab().save(out+"/editor-panels.png"));
        QVERIFY(e->createBlock(model::LogicBlockType::loop));QVERIFY(e->createNode("gate:and",{},QPointF(520,440)));w.resize(1024,768);e->canvas()->fitToContent();QTest::qWait(80);QVERIFY(w.grab().save(out+"/editor-logic.png"));
        QVERIFY(e->persistence()->saveJson(out+"/example.json"));
        for(const auto& name:{"editor-chain.png","editor-panels.png","editor-logic.png"}){QImage image(out+"/"+name);QVERIFY(!image.isNull());qsizetype varied=0;const auto first=image.pixel(0,0);for(int y=0;y<image.height();y+=4)for(int x=0;x<image.width();x+=4)if(image.pixel(x,y)!=first)++varied;QVERIFY(varied>1000);}
    }
    void realProbeAndContainerContext(){
        if(qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"))QSKIP("Real backend required for source probing");
        QTemporaryDir dir;const auto video=dir.filePath("source.avi");QProcess ffmpeg;ffmpeg.start("ffmpeg",{"-hide_banner","-loglevel","error","-f","lavfi","-i","color=c=black:s=320x180:d=2:r=24","-c:v","mpeg4","-y",video});QVERIFY(ffmpeg.waitForFinished(30000));QCOMPARE(ffmpeg.exitCode(),0);
        app::MainWindow w;auto* e=w.editor();QSignalSpy probed(e,&app::EditorWorkspace::message);e->setSource(video);
        // QTRY can extend a nominal 30s timeout to 90s when metadata never arrives.
        // Wait once for a terminal probe result, then report its error if metadata is absent.
        QVERIFY2(QTest::qWaitFor([&]{return !probed.isEmpty();},30000),"Source probe did not report a result within 30000 ms");
        QVERIFY2(e->commands()->graph().nodes.front().params.contains("source_metadata"),qPrintable(probed.constLast().constFirst().toString()));
        const auto& metadata=e->commands()->graph().nodes.front().params["source_metadata"];
        QCOMPARE(metadata["width"],model::Json(320));QCOMPARE(metadata["height"],model::Json(180));
        QCOMPARE(metadata["media_type"],model::Json("video"));QVERIFY(metadata["duration"].is_number());
        QVERIFY(std::abs(metadata["duration"].get<double>()-2.0)<0.1);
        QVERIFY(e->createNode("clip",{},QPointF(400,350)));auto* end=e->properties()->findChild<QLineEdit*>("field_end_time");QVERIFY(end);end->setText("9");auto* error=e->properties()->findChild<QLabel*>("error_end_time");QVERIFY(error);QVERIFY(!error->text().isEmpty());
        (void)e->commands()->edit([&](auto& graph){graph.extraFields["container_sources"]=model::Json::array({{{"index",2},{"path",video.toStdString()}},{{"index",7},{"path",video.toStdString()}},{{"index",42},{"path",video.toStdString()}}});});
        e->library()->setCategory("container");QVERIFY(!e->library()->visibleEntryKeys().isEmpty());QVERIFY(e->createNode("concatMedia",{{"order_mode","manual"},{"manual_order","42,7,2"}},QPointF(650,350)));
        auto* order=e->properties()->findChild<QLineEdit*>("field_manual_order");QVERIFY(order);order->setText("2,2,9");auto* invalid=e->properties()->findChild<QLabel*>("error_manual_order");QVERIFY(invalid);QVERIFY(!invalid->text().isEmpty());order->setText("42,7,2");QVERIFY(invalid->text().isEmpty());
    }
    void failedSourceProbeKeepsUnknownContextAndDestroysDirtyWindow(){
        if(qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"))QSKIP("Real backend required");
        QTemporaryDir dir;QVERIFY(dir.isValid());
        auto window=std::make_unique<app::MainWindow>();window->show();auto* e=window->editor();
        e->persistence()->setAutosavePath(dir.filePath("draft.json"));
        const auto missing=dir.filePath("missing.avi");QVERIFY(!QFileInfo::exists(missing));
        QSignalSpy probed(e,&app::EditorWorkspace::message);e->setSource(missing);
        QVERIFY2(QTest::qWaitFor([&]{return !probed.isEmpty();},30000),"Failed source probe did not report a result within 30000 ms");
        const auto result=probed.constLast().constFirst().toString();
        QVERIFY2(result.startsWith(QStringLiteral("源文件探测失败")),qPrintable(result));
        const auto& source=e->commands()->graph().nodes.front();
        QCOMPARE(source.params["source_path"],model::Json(missing.toStdString()));
        QVERIFY(!source.params.contains("source_metadata"));QVERIFY(!source.params.contains("file_media_type"));
        QVERIFY(e->dirty());QVERIFY(!e->busy());QVERIFY(!QApplication::activeModalWidget());
        QVERIFY(e->createNode("clip",{},QPointF(400,350)));
        auto* end=e->properties()->findChild<QLineEdit*>("field_end_time");QVERIFY(end);end->setText("9");
        auto* error=e->properties()->findChild<QLabel*>("error_end_time");QVERIFY(error);QVERIFY(error->text().isEmpty());
        // QtTest assertion failure unwinds a local window; it never calls close().
        // Destroy a dirty, shown window here without answering a discard dialog.
        QPointer<app::MainWindow> destroyedWindow(window.get());QPointer<app::EditorWorkspace> destroyedEditor(e);
        window.reset();QVERIFY(destroyedWindow.isNull());QVERIFY(destroyedEditor.isNull());
        QVERIFY(!QApplication::activeModalWidget());
    }
    void sourceMediaAndHistoryIsolation(){
        if(qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"))QSKIP("Real backend required");
        QTemporaryDir dir;const auto video=dir.filePath("source.avi");QProcess ffmpeg;
        ffmpeg.start("ffmpeg",{"-hide_banner","-loglevel","error","-f","lavfi","-i","color=c=black:s=320x180:d=2:r=24","-c:v","mpeg4","-y",video});
        QVERIFY(ffmpeg.waitForFinished(30000));QCOMPARE(ffmpeg.exitCode(),0);
        app::MainWindow w;auto* e=w.editor();QSignalSpy probed(e,&app::EditorWorkspace::message);e->setSource(video);
        // QTRY can extend a nominal 30s timeout to 90s when metadata never arrives.
        // Wait once for a terminal probe result, then report its error if metadata is absent.
        QVERIFY2(QTest::qWaitFor([&]{return !probed.isEmpty();},30000),"Source probe did not report a result within 30000 ms");
        QVERIFY2(e->commands()->graph().nodes.front().params.contains("source_metadata"),qPrintable(probed.constLast().constFirst().toString()));
        const auto& source=e->commands()->graph().nodes.front();
        QVERIFY(source.params.contains("file_media_type"));QCOMPARE(source.params["file_media_type"],model::Json("video"));
        QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));const auto audio=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(!e->connectPorts({"start","data_out",true,false,0},{audio,"data_in",false,false,0}));
        QVERIFY(e->createNode("clip",{},QPointF(450,350)));const auto clip=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->createNode("gate:and",{},QPointF(550,500)));const auto gate=QString::fromStdString(e->commands()->graph().nodes.back().id);
        e->setSource(dir.filePath("missing.avi"));
        QVERIFY(!e->commands()->graph().nodes.front().params.contains("source_metadata"));
        QVERIFY(!e->commands()->graph().nodes.back().params.contains("source_path"));
        QVERIFY(e->commands()->undo());e->commands()->setSelection({clip});
        auto* end=e->properties()->findChild<QLineEdit*>("field_end_time");QVERIFY(end);end->setText("9");
        auto* error=e->properties()->findChild<QLabel*>("error_end_time");QVERIFY(error);QVERIFY(!error->text().isEmpty());
        e->setSource(video);e->newDocument();const auto fresh=e->commands()->graph().toJson();
        QVERIFY(QThreadPool::globalInstance()->waitForDone(30000));QCoreApplication::processEvents();QVERIFY(e->commands()->graph().toJson()==fresh);
        QVERIFY(!e->library()->isContainerContext());
    }
    void reopenSourceDocumentIsReadOnlyOperation(){
        if(qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"))QSKIP("Real backend required");
        QTemporaryDir dir;app::MainWindow w;auto* e=w.editor();
        QVERIFY(e->commands()->edit([](auto& graph){graph.nodes.front().params={{"source_path","/absent/source.avi"},{"file_media_type","video"},{"source_metadata",{{"duration",2.0},{"width",320},{"height",180},{"media_type","video"}}}};}));
        const auto saved=e->commands()->graph().toJson();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);
        e->saveDocument(dir.filePath("source.json"));QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst().at(0).toBool());
        e->newDocument();QVERIFY(e->openDocument(dir.filePath("source.json")));
        QVERIFY(e->commands()->graph().toJson()==saved);QVERIFY(!e->dirty());QCOMPARE(e->commands()->undoCount(),0);
    }
    void fppxPasswordRetryAndCancel(){
        if(qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"))QSKIP("Real backend required");
        QTemporaryDir dir;app::MainWindow w;w.show();auto* e=w.editor();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);
        QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));const auto exported=e->commands()->graph().toJson();
        for(const int algorithm:{1,2}){
            const auto path=dir.filePath(QString::number(algorithm)+".fppx");persistence::ExportOptions options;options.encrypted=true;options.encryptAlgo=algorithm;options.password="correct-password";
            e->exportFppx(path,options);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());
            QVERIFY(e->createNode("audioReverse",{},QPointF(550,350)));const auto before=e->commands()->graph().toJson();
            e->importFppx(path);QTRY_VERIFY_WITH_TIMEOUT(e->findChild<QInputDialog*>("fppx_password_dialog")&&e->findChild<QInputDialog*>("fppx_password_dialog")->isVisible(),30000);
            QPointer<QInputDialog> dialog=e->findChild<QInputDialog*>("fppx_password_dialog");dialog->setTextValue("wrong");dialog->accept();
            QTRY_VERIFY_WITH_TIMEOUT(dialog&&!e->busy()&&dialog->isVisible(),30000);QVERIFY(e->commands()->graph().toJson()==before);QCOMPARE(done.count(),0);
            dialog->setTextValue("correct-password");dialog->accept();QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());QVERIFY(e->commands()->graph().toJson()==exported);
            QVERIFY(e->commands()->undo());QVERIFY(e->commands()->graph().toJson()==before);
            e->importFppx(path);QTRY_VERIFY_WITH_TIMEOUT(e->findChild<QInputDialog*>("fppx_password_dialog")&&e->findChild<QInputDialog*>("fppx_password_dialog")->isVisible(),30000);
            e->findChild<QInputDialog*>("fppx_password_dialog")->reject();QTRY_COMPARE(done.count(),1);QVERIFY(!done.takeFirst().at(0).toBool());QVERIFY(e->commands()->graph().toJson()==before);
            QVERIFY(e->commands()->undo());
        }
    }
    void libraryMousePreviewAndDoubleClick(){
        app::MainWindow w;w.show();auto* e=w.editor();auto* panel=e->library();panel->setCategory("audio");panel->setSearchText("audioVolume");panel->show();QCoreApplication::processEvents();
        auto* item=panel->entryList()->item(0);QVERIFY(item);const auto key=item->data(Qt::UserRole).toString();const auto use=panel->useCount(key);const auto before=e->commands()->graph().toJson();
        const auto pos=panel->entryList()->visualItemRect(item).center();QTest::mouseClick(panel->entryList()->viewport(),Qt::LeftButton,Qt::NoModifier,pos);
        QVERIFY(!panel->previewTitle()->text().isEmpty());QVERIFY(e->commands()->graph().toJson()==before);QCOMPARE(panel->useCount(key),use);
        const auto center=e->canvas()->visibleWorldRect().center();QTest::mouseDClick(panel->entryList()->viewport(),Qt::LeftButton,Qt::NoModifier,pos);
        QCOMPARE(e->commands()->graph().nodes.size(),size_t(3));QCOMPARE(e->commands()->graph().nodes.back().x,center.x());QCOMPARE(e->commands()->graph().nodes.back().y,center.y());QCOMPARE(panel->useCount(key),use+1);
    }
    void allGatesBlocksAndControlConnections(){
        app::MainWindow w;auto* e=w.editor();auto* stack=e->commands();
        for(const auto& gate:logic::LogicGateEngine::descriptors())QVERIFY(e->library()->requestCreate("gate:"+QString::fromStdString(gate.name),QPointF(300,400)));
        QCOMPARE(stack->graph().nodes.size(),size_t(15));
        QVERIFY(e->createNode("avProcess",{},QPointF(400,200)));const auto process=QString::fromStdString(stack->graph().nodes.back().id);
        const auto one=std::find_if(stack->graph().nodes.begin(),stack->graph().nodes.end(),[](const auto& n){return n.gateType=="const1";});QVERIFY(one!=stack->graph().nodes.end());const auto oneId=QString::fromStdString(one->id);
        QVERIFY(e->connectPorts({oneId,"ctrl_out",true,true,0},{process,"ctrl_in",false,true,0}));
        const auto snapshot=stack->graph().toJson();QVERIFY(!e->connectPorts({oneId,"ctrl_out",true,true,0},{process,"data_in",false,false,0}));QVERIFY(stack->graph().toJson()==snapshot);
        for(const auto type:{model::LogicBlockType::loop,model::LogicBlockType::selectiveLoop,model::LogicBlockType::group,model::LogicBlockType::condition}){
            stack->setSelection({process});QVERIFY(e->createBlock(type));const auto withBlock=stack->graph().toJson();QVERIFY(stack->undo());QVERIFY(stack->graph().logicBlocks.empty());QVERIFY(stack->redo());QVERIFY(stack->graph().toJson()==withBlock);QVERIFY(stack->undo());
        }
    }
    void draftBoundaryFailureKeepsCurrentDocument(){
        QTemporaryDir dir;app::MainWindow w;auto* e=w.editor();e->persistence()->setAutosavePath(dir.path());
        QVERIFY(e->createNode("audioVolume",{},QPointF(400,350)));const auto before=e->commands()->graph().toJson();
        QVERIFY(e->persistence()->autosavePending());e->newDocument();QVERIFY(e->commands()->graph().toJson()==before);QVERIFY(e->dirty());
    }
    void saveDuringEditAndCloseCancel(){
        QTemporaryDir dir;app::MainWindow w;w.show();auto* e=w.editor();e->persistence()->setAutosavePath(dir.filePath("draft.json"));
        QVERIFY(e->createNode("audioVolume",{},QPointF(400,350)));const auto frozen=e->commands()->graph().toJson();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);
        e->saveDocument(dir.filePath("formal.json"));QVERIFY(e->createNode("audioReverse",{},QPointF(600,350)));const auto editing=e->commands()->graph().toJson();
        QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst().at(0).toBool());QVERIFY(e->dirty());QVERIFY(e->commands()->graph().toJson()==editing);QVERIFY(e->persistence()->loadJson(dir.filePath("formal.json"))->graph.toJson()==frozen);
        QTimer::singleShot(0,[]{if(auto* box=qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))box->button(QMessageBox::Cancel)->click();});QVERIFY(!w.close());QVERIFY(w.isVisible());QVERIFY(e->commands()->graph().toJson()==editing);
        QTRY_VERIFY_WITH_TIMEOUT(e->persistence()->hasAutosave(),2500);
    }
    void readOnlyDocumentRejectsSaveAndExport(){
        QTemporaryDir dir;app::MainWindow w;auto* e=w.editor();persistence::Document document;document.graph=e->commands()->graph().deepCopy();document.readOnly=true;
        QFile file(dir.filePath("readonly.json"));QVERIFY(file.open(QIODevice::WriteOnly));file.write(QByteArray::fromStdString(document.toJson().dump()));file.close();QVERIFY(e->openDocument(file.fileName()));
        const auto before=e->commands()->graph().toJson();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);e->saveDocument(dir.filePath("copy.json"));QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(!done.takeFirst().at(0).toBool());QVERIFY(!QFileInfo::exists(dir.filePath("copy.json")));
        if(!qEnvironmentVariableIsEmpty("FFMPEGPP_LIB")){e->exportFppx(dir.filePath("readonly.fppx"));QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst().at(0).toBool());QVERIFY(!QFileInfo::exists(dir.filePath("readonly.fppx")));}
        QVERIFY(e->commands()->graph().toJson()==before);
    }
    void unknownFppxConfirmationAndUndo(){
        if(qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"))QSKIP("Real backend required");
        QTemporaryDir dir;app::MainWindow w;w.show();auto* e=w.editor();
        auto raw=e->commands()->graph().toJson();raw["nodes"].push_back({{"id","future"},{"type","future-node"},{"type_id","340282366920938463463374607431768211455"},{"params",{{"nested",{{"keep",model::Json::array({1,"值"})}}}}},{"x",300},{"y",400}});raw["vendor"]={{"preserve",true}};
        const auto unknown=model::PipelineGraph::fromJson(raw);QVERIFY(e->commands()->edit([&](auto& graph){graph=unknown.deepCopy();}));QSignalSpy done(e,&app::EditorWorkspace::operationFinished);
        const auto path=dir.filePath("unknown.fppx");e->exportFppx(path);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());
        e->newDocument();const auto before=e->commands()->graph().toJson();
        QTimer answer;answer.setInterval(5);int response=QMessageBox::No;connect(&answer,&QTimer::timeout,this,[&]{if(auto* box=qobject_cast<QMessageBox*>(QApplication::activeModalWidget());box&&box->windowTitle()==QStringLiteral("未知节点"))box->button(static_cast<QMessageBox::StandardButton>(response))->click();});answer.start();
        e->importFppx(path);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst().at(0).toBool());QVERIFY(e->commands()->graph().toJson()==before);
        response=QMessageBox::Yes;e->importFppx(path);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());QVERIFY(e->commands()->graph().toJson()==unknown.toJson());
        e->commands()->setSelection({"future"});QVERIFY(e->properties()->findChild<QLabel*>("unknown_raw_json"));QVERIFY(e->commands()->undo());QVERIFY(e->commands()->graph().toJson()==before);
    }
    void designProbeShowsEnableAndUnknown(){
        app::MainWindow w;auto* e=w.editor();QVERIFY(e->createNode("avProcess",{},QPointF(400,200)));const auto process=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->designProbe().contains(QStringLiteral("默认启用")));QVERIFY(e->designProbe().contains(QStringLiteral("状态输出：1（设计值）")));
        QVERIFY(e->createNode("gate:const0",{},QPointF(400,400)));const auto zero=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->connectPorts({zero,"ctrl_out",true,true,0},{process,"ctrl_in",false,true,0}));e->commands()->setSelection({process});QVERIFY(e->designProbe().contains(QStringLiteral("使能：禁用")));
        QVERIFY(e->createNode("gate:const1",{},QPointF(600,400)));const auto one=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->connectPorts({one,"ctrl_out",true,true,0},{process,"ctrl_in",false,true,0}));e->commands()->setSelection({process});QVERIFY(e->designProbe().contains(QStringLiteral("使能：启用")));
        QVERIFY(e->createNode("gate:random",{},QPointF(600,500)));QVERIFY(e->designProbe().contains(QStringLiteral("输出：?（设计值）")));QVERIFY(e->designProbe().contains(QStringLiteral("非执行状态")));
    }
    void trustedPluginDirectory(){
        if(qEnvironmentVariable("PLUGIN_CATALOG_REAL_ON")!="1")QSKIP("Requires the original backend with plugins enabled");
        const auto root=qEnvironmentVariable("FFMPEGPP_PLUGIN_TEST_ROOT");QVERIFY(!root.isEmpty());
        app::MainWindow w;auto* e=w.editor();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);e->refreshPlugins(root,true);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());e->library()->setCategory("plugin");QVERIFY(!e->library()->visibleEntryKeys().isEmpty());
        const auto key=e->library()->visibleEntryKeys().front();QVERIFY(e->library()->requestCreate(key,{380,300}));const auto node=e->commands()->graph().nodes.back();QCOMPARE(node.type,model::PipelineStepType::plugin);QVERIFY(node.params.contains("_plugin"));
        QCOMPARE(node.params["_plugin"]["id"],model::Json("org.ffmpegpp.examples.audio-gain"));QCOMPARE(node.params["_plugin"]["node"],model::Json("audio_gain"));QCOMPARE(node.params["_plugin"]["version"],model::Json("1.0.0"));QCOMPARE(node.params["_plugin"]["schema_version"],model::Json(1));
        auto* field=e->properties()->findChild<QLineEdit*>("field_values/decibels");QVERIFY(field);field->setText("-9");QCOMPARE(e->commands()->graph().nodes.back().params["values"]["decibels"],model::Json(-9.0));
        const auto id=QString::fromStdString(node.id);QVERIFY(e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));
        (void)e->commands()->edit([](auto& g){g.connections.clear();g.nodes.back().params["_plugin"]["version"]="0.0.0";});
        const auto oldVersion=e->commands()->graph().toJson();QVERIFY(!e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));QVERIFY(e->commands()->graph().toJson()==oldVersion);
        const auto originalEnvelope=node.params["_plugin"];
        (void)e->commands()->edit([&](auto& g){g.nodes.back().params["_plugin"]=originalEnvelope;g.nodes.back().params["_plugin"]["schema_version"]=999;});
        const auto oldSchema=e->commands()->graph().toJson();QVERIFY(!e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));QVERIFY(e->commands()->graph().toJson()==oldSchema);
        (void)e->commands()->edit([&](auto& g){g.nodes.back().params["_plugin"]=originalEnvelope;g.nodes.back().params["_plugin"]["schema_version"]=1.0;});
        QVERIFY(!e->properties()->findChild<QLineEdit*>("field_values/decibels"));QVERIFY(!e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));
        (void)e->commands()->edit([&](auto& g){g.nodes.back().params["_plugin"]=originalEnvelope;});
        e->refreshPlugins({},false);QVERIFY(e->library()->visibleEntryKeys().isEmpty());QVERIFY(!e->properties()->findChild<QLineEdit*>("field_values/decibels"));
        (void)e->commands()->edit([](auto& g){g.connections.clear();});QVERIFY(!e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));
        done.clear();e->refreshPlugins(root,true);e->refreshPlugins({},false);QCOMPARE(done.count(),1);QVERIFY(QThreadPool::globalInstance()->waitForDone(30000));QCoreApplication::processEvents();QVERIFY(e->library()->visibleEntryKeys().isEmpty());QVERIFY(!e->properties()->findChild<QLineEdit*>("field_values/decibels"));
        done.clear();e->refreshPlugins(root,true);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());
        w.setPluginsEnabled(false);QVERIFY(e->library()->visibleEntryKeys().isEmpty());QVERIFY(!e->properties()->findChild<QLineEdit*>("field_values/decibels"));
        QVERIFY(!e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));
    }
    void taskValidationUsesGraphRulesWithoutEditing() {
        app::MainWindow w;auto* e=w.editor();auto* stack=e->commands();
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source",model::PipelineStepType::start);
        graph.nodes.emplace_back("gain",model::PipelineStepType::audioVolume);
        graph.nodes.emplace_back("sink",model::PipelineStepType::output);
        graph.connections={{"in","source","gain"},{"out","gain","sink"}};
        const auto check=[&](const model::PipelineGraph& candidate) {
            stack->setGraph(candidate);const auto before=stack->graph().toJson();const auto undo=stack->undoCount();
            const auto errors=e->taskValidationErrors();
            if(stack->graph().toJson()!=before||stack->undoCount()!=undo)QTest::qFail("validation mutated graph/history",__FILE__,__LINE__);
            return errors.join("\n");
        };
        QVERIFY2(check(graph).isEmpty(),qPrintable(e->taskValidationErrors().join("\n")));
        auto bad=graph.deepCopy();bad.nodes[1].params["volume_db"]=31;
        auto errors=check(bad);QVERIFY(errors.contains("gain"));QVERIFY(errors.contains("volume_db"));QVERIFY(errors.contains(QStringLiteral("范围")));
        bad=graph.deepCopy();bad.nodes[0].params["file_media_type"]="video";
        errors=check(bad);QVERIFY(errors.contains("in"));QVERIFY(errors.contains(QStringLiteral("媒体类型不匹配")));
        bad=graph.deepCopy();bad.connections.emplace_back("loop","gain","source");
        errors=check(bad);QVERIFY(errors.contains(QStringLiteral("循环")));QVERIFY(errors.contains("loop"));
        bad=graph.deepCopy();bad.nodes[1].type=model::PipelineStepType::unknown;
        errors=check(bad);QVERIFY(errors.contains("gain"));QVERIFY(errors.contains(QStringLiteral("未知")));
        QTemporaryDir dir;QVERIFY(e->persistence()->saveJson(dir.filePath("unknown-can-be-saved.json")));
        QVERIFY(!e->taskValidationErrors().isEmpty());
        bad=graph.deepCopy();bad.nodes[1].type=model::PipelineStepType::mediaScale;
        errors=check(bad);QVERIFY(errors.contains("gain"));QVERIFY(errors.contains("media_type"));
        bad.nodes[1].params["media_type"]="audio";QVERIFY(check(bad).contains("media_type"));
        bad=graph.deepCopy();
        bad.logicBlocks.push_back(logic::LogicBlockController::create(model::LogicBlockType::group,"one",{"gain"}));
        bad.logicBlocks.push_back(logic::LogicBlockController::create(model::LogicBlockType::group,"two",{"gain"}));
        errors=check(bad);QVERIFY(errors.contains("gain"));QVERIFY(errors.contains(QStringLiteral("归属")));
        model::PipelineGraph clips;
        clips.nodes.emplace_back("source",model::PipelineStepType::start,model::Json{{"source_metadata",{{"duration",10}}}});
        clips.nodes.emplace_back("clip-one",model::PipelineStepType::clip,model::Json{{"start_time",1},{"end_time",5}});
        clips.nodes.emplace_back("clip-two",model::PipelineStepType::clip,model::Json{{"start_time",0},{"end_time",5}});
        clips.nodes.emplace_back("sink",model::PipelineStepType::output);
        clips.connections={{"a","source","clip-one"},{"b","clip-one","clip-two"},{"c","clip-two","sink"}};
        errors=check(clips);QVERIFY(errors.contains("clip-two"));QVERIFY(errors.contains(QStringLiteral("4 秒")));
        clips.nodes[2].params["end_time"]=4;QVERIFY2(check(clips).isEmpty(),qPrintable(e->taskValidationErrors().join("\n")));
        bad=graph.deepCopy();bad.nodes[1].type=model::PipelineStepType::plugin;
        bad.nodes[1].params={{"_plugin",{{"id","missing.plugin"},{"node","gain"},{"version","1.0.0"},{"schema_version",1},{"snapshot",{{"input_types",{"audio"}},{"output_type","audio"}}}}}};
        errors=check(bad);QVERIFY(errors.contains("gain"));QVERIFY(errors.contains(QStringLiteral("插件目录")));
        QVERIFY(errors.contains(QStringLiteral("快照不提供执行资格")));
        qInfo()<<"R-01 graph rules: valid chain; field range; media mismatch; cycle; unknown; untyped/unsupported generic; duplicate block; upstream clip range; unavailable plugin snapshot; graph/history unchanged";
    }
    void realPluginTaskValidationUsesCurrentCatalog() {
        if(qEnvironmentVariable("PLUGIN_CATALOG_REAL_ON")!="1")QSKIP("Requires the real enabled plugin catalog");
        app::MainWindow w;auto* e=w.editor();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);
        const auto root=qEnvironmentVariable("FFMPEGPP_PLUGIN_TEST_ROOT");e->refreshPlugins(root,true);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());
        e->library()->setCategory("plugin");QVERIFY(!e->library()->visibleEntryKeys().isEmpty());
        QVERIFY(e->library()->requestCreate(e->library()->visibleEntryKeys().front(),{400,300}));
        const auto id=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->connectPorts({"start","data_out",true,false,0},{id,"data_in",false,false,0}));
        QVERIFY(e->connectPorts({id,"data_out",true,false,0},{"output","data_in",false,false,0}));
        const auto before=e->commands()->graph().toJson();
        QVERIFY2(e->taskValidationErrors().isEmpty(),qPrintable(e->taskValidationErrors().join("\n")));
        e->refreshPlugins({},false);const auto errors=e->taskValidationErrors().join("\n");
        QVERIFY(errors.contains(id));QVERIFY(errors.contains(QStringLiteral("插件目录")));
        QVERIFY(e->commands()->graph().toJson()==before);
        qInfo()<<"R-01 real SDK audio_gain: enabled plan valid; disabled current catalog invalid; preserved snapshot never authorizes; graph unchanged";
    }
    void persistenceStatusesKeepFailureCancelAndSnapshotSemantics() {
        QTemporaryDir dir;app::MainWindow w;w.show();auto* e=w.editor();
        QSignalSpy done(e,&app::EditorWorkspace::operationFinished),messages(e,&app::EditorWorkspace::message);
        const auto last=[&]{return messages.isEmpty()?QString():messages.last()[0].toString();};
        QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));
        const auto path=dir.filePath("current-object.json");e->saveDocument(path);
        QVERIFY(e->createNode("audioReverse",{},QPointF(600,350)));const auto edited=e->commands()->graph().toJson();
        QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst()[0].toBool());
        QVERIFY(last().contains(path));QVERIFY(last().contains(QStringLiteral("快照")));QVERIFY(!last().contains(QStringLiteral("已保存文档")));
        QVERIFY(e->dirty());QVERIFY(e->commands()->graph().toJson()==edited);
        messages.clear();e->saveDocument(dir.path());QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(!done.takeFirst()[0].toBool());
        QVERIFY(last().contains(QStringLiteral("失败")));QVERIFY(!last().contains(QStringLiteral("已保存")));QVERIFY(e->commands()->graph().toJson()==edited);
        messages.clear();e->saveDocument({});e->importFppx({});e->exportFppx({});QCOMPARE(done.count(),0);QCOMPARE(messages.count(),0);
        // Settle the formal file identity after the intentional stale save above.
        e->saveDocument(path);QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst()[0].toBool());
        QVERIFY(e->createNode("audioVolume",{},QPointF(450,350)));
        QVERIFY(e->persistence()->saveAutosaveNow());const auto draft=e->persistence()->autosavePath();
        QFile file(draft);QVERIFY(file.open(QIODevice::WriteOnly|QIODevice::Truncate));file.write("broken");file.close();
        messages.clear();QVERIFY(e->openDocument(path,true));QVERIFY(last().contains(QStringLiteral("草稿损坏")));QVERIFY(!last().contains(QStringLiteral("已恢复")));
        if(!qEnvironmentVariableIsEmpty("FFMPEGPP_LIB")) {
            const auto original=e->commands()->graph().toJson();messages.clear();e->exportFppx(dir.path());
            QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst()[0].toBool());QVERIFY(last().contains(QStringLiteral("导出失败")));QVERIFY(!last().contains(QStringLiteral("导出成功")));
            e->importFppx(dir.filePath("missing.fppx"));QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(!done.takeFirst()[0].toBool());QVERIFY(last().contains(QStringLiteral("导入失败")));
            QVERIFY(e->commands()->graph().toJson()==original);
            const auto snapshot=dir.filePath("older-snapshot.fppx");messages.clear();e->exportFppx(snapshot);
            QVERIFY(e->createNode("audioVolume",{},QPointF(300,350)));
            QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst()[0].toBool());
            QVERIFY(last().contains(snapshot));QVERIFY(last().contains(QStringLiteral("快照")));QVERIFY(!last().contains(QStringLiteral("导出成功")));
        }
        qInfo()<<"R-02 stale saved/exported snapshots identify path and unsaved edits; save/import/export failures retain graph; empty paths silent; corrupt draft never reports recovery";
    }
    void readableStatusResults_data() {
        QTest::addColumn<int>("width");
        QTest::addColumn<bool>("longPath");
        QTest::newRow("1440-normal") << 1440 << false;
        QTest::newRow("1440-long") << 1440 << true;
        QTest::newRow("1024-normal") << 1024 << false;
        QTest::newRow("1024-long") << 1024 << true;
    }
    void readableStatusResults() {
        QFETCH(int, width);
        QFETCH(bool, longPath);
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const auto parent = longPath ? dir.filePath(QString(70, 'a') + "/" + QString(70, 'b')) : dir.path();
        QVERIFY(QDir().mkpath(parent));
        const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        QVERIFY(!out.isEmpty() && QDir().mkpath(out));
        app::MainWindow w;
        w.resize(width, 900);
        w.show();
        QTest::qWait(20);
        auto* e = w.editor();
        auto* status = w.statusBar();
        auto* identity = w.findChild<QLabel*>("document_status");
        auto* result = w.findChild<QLabel*>("status_result_summary");
        auto* zoom = w.findChild<QLabel*>("zoom_status");
        QVERIFY(identity && result && zoom);
        model::Json rows = model::Json::array();
        const auto capture = [&](const QString& stage, const QString& outcome, const QString& path = {}, int count = 0) {
            QCoreApplication::processEvents();
            QTest::qWait(10);
            const auto visible = result->text();
            const auto full = status->currentMessage();
            const auto rect = result->geometry();
            const auto name = QFileInfo(path).fileName();
            const auto countText = QStringLiteral("%1 个节点").arg(count);
            const bool fits = result->fontMetrics().horizontalAdvance(visible) <= result->contentsRect().width();
            const bool readable = result->isVisible() && result->visibleRegion().contains(result->contentsRect()) &&
                identity->visibleRegion().isEmpty() && identity->isHidden() && fits && visible.contains(outcome) &&
                (path.isEmpty() || (full.contains(path) && (visible.contains(name) || visible.contains(countText)))) &&
                !rect.intersects(zoom->geometry()) && status->toolTip() == full;
            const auto prefix = out + QString("/readable-status-%1-%2-%3").arg(width).arg(longPath ? "long" : "normal", stage);
            const bool saved = w.grab().save(prefix + ".png");
            bool detailsReadable = true;
            if (!path.isEmpty()) {
                QTest::mouseDClick(result, Qt::LeftButton, Qt::NoModifier, result->rect().center());
                QCoreApplication::processEvents();
                QTest::qWait(10);
                auto* dialog = w.findChild<QDialog*>("status_result_details");
                auto* text = dialog ? dialog->findChild<QPlainTextEdit*>("status_result_full_text") : nullptr;
                detailsReadable = dialog && dialog->isVisible() && text && text->isVisible() &&
                    text->toPlainText() == full && text->lineWrapMode() == QPlainTextEdit::WidgetWidth &&
                    text->horizontalScrollBar()->maximum() == 0 && dialog->grab().save(prefix + "-details.png");
                if (dialog) { delete dialog; }
            }
            rows.push_back({{"width", w.width()}, {"longPath", longPath}, {"stage", stage.toStdString()},
                {"visibleText", visible.toStdString()}, {"fullText", full.toStdString()}, {"fileName", name.toStdString()},
                {"summaryGeometry", {rect.x(), rect.y(), rect.width(), rect.height()}},
                {"textPixels", result->fontMetrics().horizontalAdvance(visible)}, {"availablePixels", result->contentsRect().width()},
                {"identityHidden", identity->isHidden()}, {"identityVisibleRegionEmpty", identity->visibleRegion().isEmpty()},
                {"readable", readable}, {"detailsReadable", detailsReadable}, {"image", (prefix + ".png").toStdString()}});
            if (!readable || !detailsReadable) qWarning() << stage << visible << rect << "readable" << readable << "details" << detailsReadable;
            return readable && detailsReadable && saved;
        };
        QVERIFY(capture("initial", QStringLiteral("就绪")));
        QVERIFY(e->createNode("audioVolume", {}, QPointF(350, 300)));
        const auto path = QDir(parent).filePath("unique-reviewed-object.json");
        QSignalSpy done(e, &app::EditorWorkspace::operationFinished);
        e->saveDocument(path);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.takeFirst().at(0).toBool());
        QVERIFY(capture("saved", QStringLiteral("已保存文档"), path, 3));
        const auto savedGraph = e->commands()->graph().toJson();
        w.resize(width == 1440 ? 1024 : 1440, 900);
        QVERIFY(capture("resized", QStringLiteral("已保存文档"), path, 3));
        w.resize(width, 900);
        e->newDocument();
        QVERIFY(identity->text().contains(QStringLiteral("未命名图文档")));
        QVERIFY(capture("switched", QStringLiteral("已保存文档"), path, 3));
        QVERIFY(e->openDocument(path));
        QVERIFY(e->commands()->graph().toJson() == savedGraph);
        status->clearMessage();
        QTRY_VERIFY(identity->isVisible());
        QVERIFY(result->isHidden());
        QVERIFY(w.grab().save(out + QString("/readable-status-%1-%2-cleared.png").arg(width).arg(longPath ? "long" : "normal")));
        QVERIFY(e->persistence()->setAutosaveIdentity("file", persistence::PersistenceService::fileIdentity(path), parent));
        QVERIFY(e->createNode("audioReverse", {}, QPointF(550, 300)));
        QVERIFY(e->persistence()->saveAutosaveNow());
        const auto draft = e->persistence()->autosavePath();
        const auto draftGraph = e->commands()->graph().toJson();
        e->persistence()->cancelAutosave();
        QVERIFY(e->commands()->undo());
        QVERIFY(!e->dirty());
        // Undo schedules the formal graph for autosave; preserve the saved recovery fixture.
        e->persistence()->cancelAutosave();
        e->restoreLastDraft();
        QVERIFY(e->commands()->graph().toJson() == draftGraph);
        QVERIFY(capture("recovered", QStringLiteral("已恢复自动草稿"), draft, 4));
        QVERIFY(result->text().contains(QStringLiteral("尚未正式保存")));
        if (!qEnvironmentVariableIsEmpty("FFMPEGPP_LIB")) {
            const auto fppx = QDir(parent).filePath("unique-reviewed-export.fppx");
            e->exportFppx(fppx);
            QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 30000);
            QVERIFY(done.takeFirst().at(0).toBool());
            QVERIFY(capture("exported", QStringLiteral("FPPX 导出成功"), fppx, 4));
            e->newDocument();
            e->importFppx(fppx);
            QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 30000);
            QVERIFY(done.takeFirst().at(0).toBool());
            QVERIFY(capture("imported", QStringLiteral("已导入（可撤销）"), fppx, 4));
        }
        QFile geometry(out + QString("/readable-status-%1-%2.json").arg(width).arg(longPath ? "long" : "normal"));
        QVERIFY(geometry.open(QIODevice::WriteOnly));
        QVERIFY(geometry.write(QByteArray::fromStdString(rows.dump(2))) > 0);
    }
    void annotationsRenderAndPersistWithHistory() {
        QTemporaryDir dir;
        app::MainWindow w;
        w.resize(1200, 800);
        w.show();
        QTest::qWait(30);
        auto* e = w.editor();
        QVERIFY(e->createNode("audioVolume", {{"volume_db", -3}}, QPointF(350, 300)));
        w.findChild<QDockWidget*>("properties_dock")->show();
        w.statusBar()->clearMessage();
        QCoreApplication::processEvents();
        auto* canvas = e->canvas();
        // Full-image equality requires a fixed viewport, independent of status-bar height hints.
        canvas->setFixedSize(canvas->size());
        canvas->fitToContent();
        const auto canvasSize = canvas->size();
        const auto originalGraph = e->commands()->graph().toJson();
        const auto selected = e->commands()->selection();
        const auto original = canvas->grab().toImage();
        const auto evidence = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        const auto capture = [&](const QString& stage) {
            if (evidence.isEmpty()) return true;
            return QDir().mkpath(evidence) && canvas->grab().save(evidence + "/annotation-" + stage + ".png");
        };
        QVERIFY(capture("before"));
        auto* name = e->properties()->findChild<QLineEdit*>("field_node_name");
        auto* color = e->properties()->findChild<QLineEdit*>("field_node_color");
        QVERIFY(name && color);
        name->setText("Custom Review Name");
        QTest::qWait(30);
        const auto namedGraph = e->commands()->graph().toJson();
        const auto named = canvas->grab().toImage();
        QVERIFY(named != original);
        QVERIFY(capture("name"));
        color->setText("#ff0000");
        QTest::qWait(30);
        const auto customizedGraph = e->commands()->graph().toJson();
        const auto customized = canvas->grab().toImage();
        QVERIFY(customized != original);
        QVERIFY(customized != named);
        QVERIFY(capture("red"));
        QVERIFY(e->commands()->graph().nodes.back().params["node_name"] == "Custom Review Name");
        QVERIFY(e->commands()->graph().nodes.back().params["node_color"] == "#ff0000");
        color->setText("not-a-color");
        QTest::qWait(20);
        const auto invalidGraph = e->commands()->graph().toJson();
        const auto invalidColor = canvas->grab().toImage();
        QVERIFY(invalidColor == named);
        QVERIFY(capture("invalid-fallback"));
        color->setText("");
        QTest::qWait(20);
        const auto emptyGraph = e->commands()->graph().toJson();
        const auto emptyColor = canvas->grab().toImage();
        QVERIFY(emptyColor == invalidColor);
        QVERIFY(capture("empty-fallback"));
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->graph().toJson() == invalidGraph);
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->graph().toJson() == customizedGraph);
        QVERIFY(canvas->grab().toImage() == customized);
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->graph().toJson() == namedGraph);
        QVERIFY(canvas->grab().toImage() == named);
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->graph().toJson() == originalGraph);
        QVERIFY(canvas->grab().toImage() == original);
        QVERIFY(e->commands()->redo());
        QVERIFY(e->commands()->graph().toJson() == namedGraph);
        QVERIFY(e->commands()->redo());
        QVERIFY(e->commands()->graph().toJson() == customizedGraph);
        QVERIFY(canvas->grab().toImage() == customized);
        QVERIFY(e->commands()->redo());
        QVERIFY(e->commands()->graph().toJson() == invalidGraph);
        QVERIFY(e->commands()->redo());
        QVERIFY(e->commands()->graph().toJson() == emptyGraph);
        // Replaying all four edits ends at empty; return to the valid red edit before saving.
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->graph().toJson() == customizedGraph);
        QVERIFY(e->commands()->graph().nodes.back().params["node_name"] == model::Json("Custom Review Name"));
        QVERIFY(e->commands()->graph().nodes.back().params["node_color"] == model::Json("#ff0000"));
        QSignalSpy done(e, &app::EditorWorkspace::operationFinished);
        const auto path = dir.filePath("annotations.json");
        e->saveDocument(path);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.takeFirst().at(0).toBool());
        e->newDocument();
        QVERIFY(e->openDocument(path));
        QVERIFY(e->commands()->graph().nodes.back().params["node_name"] == model::Json("Custom Review Name"));
        QVERIFY(e->commands()->graph().nodes.back().params["node_color"] == model::Json("#ff0000"));
        QVERIFY(e->commands()->selection().isEmpty());
        QVERIFY(capture("reopened-unselected"));
        // Selection is view state, cleared by newDocument; compare identical view states.
        e->commands()->setSelection(selected);
        w.statusBar()->clearMessage();
        QCoreApplication::processEvents();
        canvas->fitToContent();
        QTest::qWait(30);
        QCOMPARE(canvas->size(), canvasSize);
        QVERIFY(e->canvas()->grab().toImage() == customized);
        QVERIFY(e->commands()->graph().toJson() == customizedGraph);
        QVERIFY(capture("reopened"));
        qInfo() << "R2 node_name/node_color visibly render, invalid/empty color falls back, undo/redo and save/reopen preserve fields";
    }

    void selectiveLoopDeleteCleansSelectionsAndRoundTrips() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        app::MainWindow w;
        auto* e = w.editor();
        model::PipelineGraph graph;
        graph.nodes.emplace_back("start", model::PipelineStepType::start, model::Json::object(), 100, 200);
        graph.nodes.emplace_back("removed-one", model::PipelineStepType::audioVolume, model::Json{{"volume_db", -3}}, 300, 200);
        graph.nodes.emplace_back("removed-two", model::PipelineStepType::audioReverse, model::Json::object(), 450, 200);
        graph.nodes.emplace_back("kept", model::PipelineStepType::audioVolume, model::Json{{"volume_db", -6}, {"vendor", {{"keep", true}}}}, 600, 200);
        graph.nodes.emplace_back("output", model::PipelineStepType::output, model::Json::object(), 900, 200);
        graph.connections.emplace_back("start-kept", "start", "kept");
        graph.connections.emplace_back("kept-output", "kept", "output");
        graph.connections.emplace_back("start-removed", "start", "removed-one");
        graph.connections.emplace_back("removed-chain", "removed-one", "removed-two");
        graph.connections[0].extraFields["vendor"] = {{"keep", true}};
        graph.extraFields["vendorGraph"] = {1, 2, 3};
        auto block = logic::LogicBlockController::create(model::LogicBlockType::selectiveLoop, "selective",
                                                        {"removed-one", "removed-two", "kept"}, 260, 150, 620, 180, "选择循环");
        block.params["count"] = 7;
        block.params["vendor"] = {{"preserved", true}};
        block.extraFields["vendorBlock"] = "preserved";
        logic::LogicBlockEditorDialog dialog(block, graph.nodes);
        dialog.show();
        auto* mode = dialog.findChild<QComboBox*>("mode");
        QVERIFY(mode);
        mode->setCurrentIndex(mode->findData("manual"));
        for (const auto* id : {"removed-one", "removed-two", "kept"}) {
            auto* member = dialog.findChild<QCheckBox*>(QString("member:") + id);
            QVERIFY(member);
            QTRY_VERIFY(member->isVisible());
            member->click();
            QVERIFY(member->isChecked());
        }
        auto* buttons = dialog.findChild<QDialogButtonBox*>();
        QVERIFY(buttons);
        buttons->button(QDialogButtonBox::Ok)->click();
        QCOMPARE(dialog.result(), int(QDialog::Accepted));
        graph.logicBlocks.push_back(dialog.draft().deepCopy());
        e->commands()->setGraph(graph);
        const auto before = e->commands()->graph().toJson();
        QVERIFY(persistence::PersistenceService::validateDocument(e->commands()->graph()).empty());
        auto invalid = graph.deepCopy();
        invalid.logicBlocks[0].params["selections"].push_back({{"nodeId", "missing"}});
        QVERIFY(!persistence::PersistenceService::validateDocument(invalid).empty());

        auto expected = graph.deepCopy();
        expected.nodes.erase(expected.nodes.begin() + 1, expected.nodes.begin() + 3);
        expected.connections.resize(2);
        auto& expectedBlock = expected.logicBlocks[0];
        expectedBlock.childNodeIds = {"kept"};
        expectedBlock.params["selections"] = model::Json::array({{{"nodeId", "kept"}}});
        expectedBlock.x = 580; expectedBlock.y = 160;
        expectedBlock.width = 276; expectedBlock.height = 128;
        const auto after = expected.toJson();
        const auto history = e->commands()->undoCount();
        QSignalSpy changes(e->commands(), &commands::GraphCommandStack::graphChanged);
        e->commands()->setSelection({"removed-one", "removed-two"});
        w.findChild<QAction*>("action_delete")->trigger();
        QCOMPARE(changes.count(), 1);
        QCOMPARE(e->commands()->undoCount(), history + 1);
        QVERIFY(e->commands()->graph().toJson() == after);
        QVERIFY(persistence::PersistenceService::validateDocument(e->commands()->graph()).empty());
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->graph().toJson() == before);
        QCOMPARE(e->commands()->undoCount(), history);
        QVERIFY(e->commands()->redo());
        QVERIFY(e->commands()->graph().toJson() == after);
        QCOMPARE(e->commands()->undoCount(), history + 1);

        QSignalSpy done(e, &app::EditorWorkspace::operationFinished);
        const auto path = dir.filePath("selective-delete.json");
        e->saveDocument(path);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.takeFirst().at(0).toBool());
        app::MainWindow reopened;
        QVERIFY(reopened.editor()->openDocument(path));
        QVERIFY(reopened.editor()->commands()->graph().toJson() == after);
        QVERIFY(persistence::PersistenceService::validateDocument(reopened.editor()->commands()->graph()).empty());
        QVERIFY(e->commands()->undo());
        QVERIFY(e->commands()->graph().toJson() == before);
        QVERIFY(e->commands()->redo());
        QVERIFY(e->commands()->graph().toJson() == after);
        qInfo() << "R2 selectiveLoop manual UI selects 3 members; one delete removes 2 selections, preserves fields/edges, validates/saves/reopens and undo/redo is one transaction";
    }

    void fppxRealBackendRoundtrip(){
        if(qEnvironmentVariableIsEmpty("FFMPEGPP_LIB"))QSKIP("Real backend not configured for standalone shell build");
        QTemporaryDir dir;app::MainWindow w;auto* e=w.editor();QVERIFY(e->createNode("audioVolume",{},QPointF(330,300)));const auto exported=e->commands()->graph().toJson();
        QSignalSpy done(e,&app::EditorWorkspace::operationFinished);e->exportFppx(dir.filePath("graph.fppx"));QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());
        QVERIFY(e->createNode("videoReverse",{},QPointF(500,500)));const auto beforeImport=e->commands()->graph().toJson();e->importFppx(dir.filePath("graph.fppx"));QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,30000);QVERIFY(done.takeFirst().at(0).toBool());QVERIFY(e->commands()->graph().toJson()==exported);
        QVERIFY(e->commands()->undo());QVERIFY(e->commands()->graph().toJson()==beforeImport);
    }
};
QTEST_MAIN(EditorWorkspaceTest)
#include "editor_workspace_test.moc"
