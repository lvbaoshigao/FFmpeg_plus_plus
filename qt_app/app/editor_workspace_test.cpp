#include "json_qdebug.h"
#include "main_window.h"
#include "editor_window.h"
#include "editor_workspace.h"
#include "editor_preferences.h"
#include "general_settings.h"
#include "shell_shortcuts.h"
#include "project_media.h"
#include "task_queue.h"
#include "plugins/manifest_validation.h"
#include <QFileDialog>
#include <QJsonDocument>
#include "canvas_view.h"
#include "library_panel.hpp"
#include "property_panel.h"
#include "logic_blocks.hpp"
#include "logic_block_dialog.hpp"
#include <QCheckBox>
#include <QDialogButtonBox>
#include <QStatusBar>
#include <QSettings>
#include <QScopeGuard>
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
#include <QMenu>
#include <QTimer>
#include <QToolBar>
#include <QThreadPool>
#include "theme.h"
#include "motion.h"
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
#include <algorithm>
#include <cmath>
#include <memory>
using namespace ffmpegpp;
class EditorWorkspaceTest final:public QObject {
    Q_OBJECT
    QTemporaryDir settingsDirectory_;

    static bool showEditor(app::MainWindow& window) {
        window.show();
        window.navigateTo(4);
        auto* editorWindow = window.editorWindow();
        return editorWindow && QTest::qWaitForWindowExposed(editorWindow) &&
               window.editor()->canvas()->isVisible() && window.editor()->canvas()->window() == editorWindow;
    }

    static int rowForRoute(const QListWidget* navigation, int route) {
        for (int row = 0; row < navigation->count(); ++row)
            if (navigation->item(row)->data(Qt::UserRole).toInt() == route) return row;
        return -1;
    }

private slots:
    void initTestCase(){
        QVERIFY(settingsDirectory_.isValid());
        QCoreApplication::setOrganizationName(QStringLiteral("ffmpegpp-editor-tests"));
        QStandardPaths::setTestModeEnabled(true);
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat,QSettings::UserScope,settingsDirectory_.path());
        QSettings::setPath(QSettings::IniFormat,QSettings::SystemScope,settingsDirectory_.filePath("system"));
        theme::applyDark(*qApp);
    }
    void init(){QSettings settings;settings.clear();settings.sync();QCOMPARE(settings.status(),QSettings::NoError);}
    void panningHidesChromeAndRevealsOnlyRequestedEdge() {
        app::EditorWindow host(nullptr);
        host.resize(1180, 760);
        host.show();
        QVERIFY(QTest::qWaitForWindowExposed(&host));
        auto* editor = host.activeEditor();
        QVERIFY(editor);
        QPointer<canvas::CanvasView> canvas = editor->canvas();
        auto* library = editor->library();
        auto* properties = host.findChild<QDockWidget*>("properties_dock");
        auto* toolbar = host.findChild<QToolBar*>("main_toolbar");
        auto* status = host.statusBar();
        QVERIFY(canvas && library && properties && toolbar && status);
        host.addDockWidget(Qt::LeftDockWidgetArea, library);
        host.addDockWidget(Qt::RightDockWidgetArea, properties);
        library->show();
        properties->show();
        toolbar->show();
        status->show();
        QTRY_VERIFY(canvas->isVisible() && library->isVisible() && properties->isVisible() &&
                    toolbar->isVisible() && status->isVisible());
        QCOMPARE(canvas->revealEdges(), Qt::Edges{});

        emit canvas->panStarted();
        QVERIFY(canvas);
        QCOMPARE(editor->canvas(), canvas.data());
        QVERIFY(canvas->isVisible());
        QVERIFY(!library->isVisible() && !properties->isVisible() &&
                !toolbar->isVisible() && !status->isVisible());
        Qt::Edges hiddenEdges = Qt::LeftEdge | Qt::RightEdge | Qt::TopEdge | Qt::BottomEdge;
        QCOMPARE(canvas->revealEdges(), hiddenEdges);
        const auto artifacts = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        if (!artifacts.isEmpty()) {
            QVERIFY(QDir().mkpath(artifacts));
            QVERIFY(host.grab().save(QDir(artifacts).filePath("qt-editor-edges.png")));
        }

        for (const auto edge : {Qt::LeftEdge, Qt::TopEdge, Qt::BottomEdge, Qt::RightEdge}) {
            QCoreApplication::processEvents();
            const QPoint point = edge == Qt::LeftEdge ? QPoint(8, canvas->height() / 2) :
                                 edge == Qt::TopEdge ? QPoint(canvas->width() / 2, 8) :
                                 edge == Qt::BottomEdge ? QPoint(canvas->width() / 2, canvas->height() - 8) :
                                 QPoint(canvas->width() - 8, canvas->height() / 2);
            QTest::mouseClick(canvas, Qt::LeftButton, Qt::NoModifier, point);
            hiddenEdges.setFlag(edge, false);
            QVERIFY(canvas);
            QCOMPARE(editor->canvas(), canvas.data());
            QVERIFY(canvas->isVisible());
            QCOMPARE(library->isVisible(), !hiddenEdges.testFlag(Qt::LeftEdge));
            QCOMPARE(properties->isVisible(), !hiddenEdges.testFlag(Qt::RightEdge));
            QCOMPARE(toolbar->isVisible(), !hiddenEdges.testFlag(Qt::TopEdge));
            QCOMPARE(status->isVisible(), !hiddenEdges.testFlag(Qt::BottomEdge));
            QCOMPARE(canvas->revealEdges(), hiddenEdges);
        }
    }
    void initialAndNewDocumentFitVisibleCanvas(){
        app::MainWindow w;
        w.editorWindow()->resize(1024, 768);
        QVERIFY(showEditor(w));
        auto* e = w.editor();
        for(const auto& node:e->commands()->graph().nodes)QVERIFY(e->canvas()->visibleWorldRect().contains(e->canvas()->nodeRect(QString::fromStdString(node.id))));
        e->canvas()->centerOn({100000,-100000});e->newDocument();
        for(const auto& node:e->commands()->graph().nodes)QVERIFY(e->canvas()->visibleWorldRect().contains(e->canvas()->nodeRect(QString::fromStdString(node.id))));
        const auto viewport = e->canvas()->viewport();
        auto* sidebar = w.findChild<QAction*>("shell_show_sidebar");
        QVERIFY(sidebar && !sidebar->isChecked());
        sidebar->trigger();
        auto* nav = w.findChild<QListWidget*>("main_navigation");
        QVERIFY(nav && nav->isVisible() && rowForRoute(nav, 1) >= 0 && rowForRoute(nav, 4) >= 0);
        nav->setCurrentRow(rowForRoute(nav, 1));
        nav->setCurrentRow(rowForRoute(nav, 4));
        QCOMPARE(e->canvas()->viewport().offset,viewport.offset);QCOMPARE(e->canvas()->zoom(),viewport.scale);
    }
    void goToSourceCyclesPerTabWithoutEditing() {
        app::MainWindow w;
        QVERIFY(showEditor(w));
        auto* host = w.editorWindow();
        QVERIFY(QTest::qWaitForWindowActive(host));
        auto* action = host->findChild<QAction*>("editor_action_go_to_source");
        auto* menu = host->findChild<QMenu*>("menu_view");
        QVERIFY(action && menu && menu->actions().contains(action));
        QCOMPARE(action->shortcut(), QKeySequence("Ctrl+Home"));
        auto* first = host->activeEditor();
        auto* stack = first->commands();
        auto* canvas = first->canvas();
        const auto addSources = [](auto& graph) {
            graph.nodes.emplace_back("gate", model::PipelineStepType::start, model::Json::object(), 450, 20, "const1");
            graph.nodes.emplace_back("another", model::PipelineStepType::start, model::Json::object(), -4000, 3200);
        };
        QVERIFY(stack->edit(addSources));
        QVERIFY(first->createNode("audioVolume", {}, {400, 320}));
        QVERIFY(stack->undo());
        const auto before = stack->graph().toJson();
        stack->selectAll();
        canvas->setViewport({{0, 0}, 1.25});
        canvas->setFocus();
        QTRY_VERIFY(canvas->hasFocus());
        QTest::keyClick(canvas, Qt::Key_Home, Qt::ControlModifier);
        QCOMPARE(stack->selection(), QSet<QString>{"start"});
        QCOMPARE(canvas->visibleWorldRect().center(), canvas->nodeRect("start").center());

        auto* second = host->createDocumentTab();
        QVERIFY(second->commands()->edit(addSources));
        action->trigger();
        QCOMPARE(second->commands()->selection(), QSet<QString>{"start"});
        host->activateEditor(first);
        action->trigger();
        QCOMPARE(stack->selection(), QSet<QString>{"another"});
        QCOMPARE(canvas->selection(), stack->selection());
        QCOMPARE(canvas->visibleWorldRect().center(), canvas->nodeRect("another").center());
        QCOMPARE(canvas->zoom(), 1.25);
        QCOMPARE(second->commands()->selection(), QSet<QString>{"start"});

        QVERIFY(app::writeShellShortcuts({{action->objectName(), {QKeySequence("F9")}}}));
        QCOMPARE(action->shortcut(), QKeySequence("F9"));
        canvas->setFocus();
        QTRY_VERIFY(canvas->hasFocus());
        QTest::keyClick(canvas, Qt::Key_Home, Qt::ControlModifier);
        QCOMPARE(stack->selection(), QSet<QString>{"another"});
        QTest::keyClick(canvas, Qt::Key_F9);
        QCOMPARE(stack->selection(), QSet<QString>{"start"});
        QCOMPARE(stack->graph().toJson(), before);
        QCOMPARE(stack->undoCount(), 1);
        QCOMPARE(stack->redoCount(), 1);
        QVERIFY(first->dirty());

        first->newDocument();
        QVERIFY(stack->edit(addSources));
        action->trigger();
        QCOMPARE(stack->selection(), QSet<QString>{"start"});
        QVERIFY(stack->undo());
        action->trigger();
        QVERIFY(!first->dirty());
        QCOMPARE(stack->redoCount(), 1);
    }
    void goToSourceWithoutSourcesPreservesViewAndSelection() {
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        QVERIFY(stack->edit([](auto& graph) { graph.nodes.front().gateType = "const1"; }));
        stack->setSelection({"output"});
        auto* canvas = editor.canvas();
        canvas->setViewport({{115, -60}, 1.5});
        const auto view = canvas->visibleWorldRect();
        QSignalSpy messages(&editor, &app::EditorWorkspace::message);
        editor.goToSource();
        QCOMPARE(messages.size(), 1);
        QCOMPARE(messages.first().first().toString(), app::localize(QStringLiteral("没有源文件节点")));
        QCOMPARE(canvas->visibleWorldRect(), view);
        QCOMPARE(stack->selection(), QSet<QString>{"output"});
        QCOMPARE(stack->undoCount(), 1);
    }
    void mimeDropUsesWorldCoordinates(){
        app::MainWindow w;
        QVERIFY(showEditor(w));
        auto* e = w.editor();
        auto* c = e->canvas();
        c->setViewport({{83,-61},1.35});const QPoint point(260,180);const auto expected=c->viewportToWorld(point);
        std::unique_ptr<QMimeData> mime(widgets::NodeLibraryPanel::createNodeMimeData("audioVolume","audioVolume"));
        const auto count=e->commands()->graph().nodes.size();
        QDragEnterEvent enter(point,Qt::CopyAction,mime.get(),Qt::LeftButton,Qt::NoModifier);QApplication::sendEvent(c,&enter);QVERIFY(enter.isAccepted());
        QDropEvent drop(point,Qt::CopyAction,mime.get(),Qt::LeftButton,Qt::NoModifier);QApplication::sendEvent(c,&drop);
        QCOMPARE(e->commands()->graph().nodes.size(),count+1);const auto& node=e->commands()->graph().nodes.back();
        QCOMPARE(node.type,model::PipelineStepType::audioVolume);QCOMPARE(node.x,expected.x());QCOMPARE(node.y,expected.y());
        QVERIFY(e->commands()->selection().contains(QString::fromStdString(node.id)));QVERIFY(e->dirty());
    }
    void navigationAndGrid() {
        app::MainWindow w;
        w.show();
        auto* nav = w.findChild<QListWidget*>("main_navigation");
        auto* editorWindow = w.editorWindow();
        QVERIFY(nav && !nav->currentItem() && !nav->isVisible() && editorWindow);
        auto* tasks = w.findChild<QPushButton*>("home_tasks");
        auto* sidebar = w.findChild<QAction*>("shell_show_sidebar");
        QVERIFY(tasks && tasks->isVisible() && sidebar && !sidebar->isChecked());
        tasks->click();
        sidebar->trigger();
        QVERIFY(nav->isVisible() && nav->currentItem());
        QCOMPARE(nav->currentItem()->data(Qt::UserRole).toInt(), 0);
        QVERIFY(!editorWindow->isVisible());
        const auto graph = w.editor()->commands()->graph().toJson();
        w.setPluginsEnabled(true);
        auto* button = w.findChild<QPushButton*>("navigation_collapse_button");
        const int pluginRow = rowForRoute(nav, 5);
        QVERIFY(button && pluginRow >= 0);
        if (nav->item(pluginRow)->text().isEmpty()) button->click();
        button->click();
        QVERIFY(nav->item(pluginRow)->text().isEmpty());
        QVERIFY(!nav->item(pluginRow)->icon().isNull());
        QCOMPARE(nav->item(pluginRow)->data(Qt::AccessibleTextRole).toString(), QStringLiteral("插件"));
        button->click();
        QCOMPARE(nav->item(pluginRow)->text(), QStringLiteral("插件"));

        QVERIFY(rowForRoute(nav, 1) >= 0 && rowForRoute(nav, 4) >= 0);
        nav->setCurrentRow(rowForRoute(nav, 1));
        nav->setCurrentRow(rowForRoute(nav, 4));
        QCOMPARE(nav->currentItem()->data(Qt::UserRole).toInt(), 4);
        QVERIFY(QTest::qWaitForWindowExposed(editorWindow));
        QVERIFY(w.editor()->canvas()->isVisible());
        QVERIFY(graph == w.editor()->commands()->graph().toJson());
        auto* action = editorWindow->findChild<QAction*>("editor_action_toggle_grid");
        QVERIFY(action && action->isEnabled() && action->isChecked());
        QVERIFY(w.editor()->canvas()->gridVisible());
        action->trigger();
        QVERIFY(!w.editor()->canvas()->gridVisible());
        action->trigger();
        QVERIFY(w.editor()->canvas()->gridVisible());
    }
    void propertiesAndTextFocus() {
        app::MainWindow w;
        QVERIFY(showEditor(w));
        auto* editorWindow = w.editorWindow();
        QVERIFY(QTest::qWaitForWindowActive(editorWindow));
        auto* e = w.editor();
        QVERIFY(e->createNode("audioVolume", {}, QPointF(400, 350)));
        auto* properties = editorWindow->findChild<QAction*>("editor_action_toggle_properties");
        QVERIFY(properties && properties->isEnabled());
        if (!properties->isChecked()) properties->trigger();
        auto* line = e->properties()->findChild<QLineEdit*>("field_node_name");
        QVERIFY(line && line->isVisible());
        line->setFocus();
        QTRY_VERIFY(line->hasFocus());
        QTest::keyClicks(line, "voice");
        QCOMPARE(e->commands()->graph().nodes.back().params["node_name"], model::Json("voice"));
        const auto count = e->commands()->graph().nodes.size();
        const auto history = e->commands()->undoCount();
        auto* selectAll = editorWindow->findChild<QAction*>("editor_action_selectAll");
        auto* copy = editorWindow->findChild<QAction*>("editor_action_copy");
        auto* paste = editorWindow->findChild<QAction*>("editor_action_paste");
        QVERIFY(selectAll && copy && paste);
        QSignalSpy selectedAll(selectAll, &QAction::triggered);
        QSignalSpy copied(copy, &QAction::triggered);
        QSignalSpy pasted(paste, &QAction::triggered);
        QTest::keyClick(line, Qt::Key_A, Qt::ControlModifier);
        QCOMPARE(line->selectedText(), QStringLiteral("voice"));
        QTest::keyClick(line, Qt::Key_C, Qt::ControlModifier);
        QTest::keyClick(line, Qt::Key_V, Qt::ControlModifier);
        QVERIFY(selectedAll.isEmpty() && copied.isEmpty() && pasted.isEmpty());
        QCOMPARE(e->commands()->graph().nodes.size(), count);
        QCOMPARE(e->commands()->undoCount(), history);

        auto* canvas = e->canvas();
        canvas->setFocus();
        QTRY_VERIFY(canvas->hasFocus());
        QTest::keyClick(canvas, Qt::Key_C, Qt::ControlModifier);
        QCOMPARE(copied.size(), 1);
        QTest::keyClick(canvas, Qt::Key_V, Qt::ControlModifier);
        QCOMPARE(pasted.size(), 1);
        QCOMPARE(e->commands()->graph().nodes.size(), count + 1);
        QVERIFY(e->commands()->undo());
        QCOMPARE(e->commands()->graph().nodes.size(), count);
    }
    void nodeContextMenuShowsEditorProperties() {
        app::MainWindow w;
        QVERIFY(showEditor(w));
        auto* editorWindow = w.editorWindow();
        auto* dock = editorWindow->findChild<QDockWidget*>("properties_dock");
        QVERIFY(dock && !dock->isVisible());
        auto* e = w.editor();
        auto* canvas = e->canvas();
        QVERIFY(e->createNode("audioVolume", {}, QPointF(400, 350)));
        const auto id = QString::fromStdString(e->commands()->graph().nodes.back().id);
        canvas->fitToContent();
        const auto point = canvas->worldToViewport(canvas->nodeRect(id).center()).toPoint();
        QVERIFY(canvas->rect().contains(point));
        QTest::mouseClick(canvas, Qt::LeftButton, Qt::NoModifier, point);
        QVERIFY(e->commands()->selection().contains(id));
        QVERIFY(!dock->isVisible());

        // QMenu::exec runs a nested event loop during mouse release. Poll only
        // within that loop because the popup may not yet exist at the first tick.
        bool invoked = false;
        QTimer response;
        response.setInterval(5);
        connect(&response, &QTimer::timeout, this, [&] {
            auto* menu = qobject_cast<QMenu*>(QApplication::activePopupWidget());
            if (!menu) return;
            for (auto* action : menu->actions()) {
                if (action->text() != QStringLiteral("编辑属性")) continue;
                // Offscreen Qt cannot reliably grab the popup keyboard/mouse;
                // trigger its real connected QAction within QMenu::exec instead.
                action->trigger();
                invoked = true;
                menu->close();
                response.stop();
                return;
            }
        });
        response.start();
        QTest::mouseClick(canvas, Qt::RightButton, Qt::NoModifier, point);
        response.stop();
        QVERIFY(invoked);
        QTRY_VERIFY(dock->isVisible());
        QVERIFY(e->properties()->isVisible() && dock->isAncestorOf(e->properties()));
        QVERIFY(e->commands()->selection().contains(id));
    }
    void logicGateSocketOrderAndCapacity() {
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        QVERIFY(editor.createNode("gate:and", {}, {500, 320}));
        const auto gate = QString::fromStdString(stack->graph().nodes.back().id);
        QVERIFY(editor.createNode("gate:const1", {}, {240, 260}));
        const auto first = QString::fromStdString(stack->graph().nodes.back().id);
        QVERIFY(editor.createNode("gate:const0", {}, {240, 380}));
        const auto second = QString::fromStdString(stack->graph().nodes.back().id);
        QVERIFY(editor.createNode("gate:const1", {}, {240, 480}));
        const auto third = QString::fromStdString(stack->graph().nodes.back().id);
        QVERIFY(editor.connectPorts({first, "ctrl_out", true, true, 0}, {gate, "in1", false, true, 1}));
        QCOMPARE(stack->graph().connections.back().order, std::optional<int>(1));
        const canvas::PortHit secondPort{gate, "in1", false, true, 1};
        const auto secondPosition = editor.canvas()->portPosition(secondPort);
        QCOMPARE(editor.canvas()->hitConnection(editor.canvas()->worldToViewport(secondPosition)),
                 QString::fromStdString(stack->graph().connections.back().id));
        const auto oneInput = stack->graph().toJson();
        QVERIFY(!editor.connectPorts({second, "ctrl_out", true, true, 0}, {gate, "in1", false, true, 1}));
        QVERIFY(stack->graph().toJson() == oneInput);
        QVERIFY(!editor.connectPorts({second, "ctrl_out", true, true, 0}, {gate, "in2", false, true, 2}));
        QVERIFY(stack->graph().toJson() == oneInput);
        QVERIFY(editor.connectPorts({second, "ctrl_out", true, true, 0}, {gate, "in0", false, true, 0}));
        QCOMPARE(stack->graph().connections.back().order, std::optional<int>(0));
        const auto twoInputs = stack->graph().toJson();
        QVERIFY(!editor.connectPorts({third, "ctrl_out", true, true, 0}, {gate, "in0", false, true, 0}));
        QVERIFY(stack->graph().toJson() == twoInputs);
        QVERIFY(stack->undo());
        QCOMPARE(stack->graph().connections.size(), size_t(1));
        QVERIFY(stack->redo());
        QCOMPARE(stack->graph().connections[0].order, std::optional<int>(1));
        QCOMPARE(stack->graph().connections[1].order, std::optional<int>(0));
        // Mixed documents may have old unnumbered inputs and newer explicit
        // connections. Keep explicit sockets reserved whichever edge comes first.
        const auto explicitId = QString::fromStdString(stack->graph().connections[1].id);
        const auto implicitId = QString::fromStdString(stack->graph().connections[0].id);
        QVERIFY(stack->edit([](auto& graph) { graph.connections[0].order.reset(); }));
        const auto atSocket = [&](int index) {
            const canvas::PortHit hit{gate, QStringLiteral("in%1").arg(index), false, true, index};
            return editor.canvas()->hitConnection(editor.canvas()->worldToViewport(editor.canvas()->portPosition(hit)));
        };
        QCOMPARE(atSocket(0), explicitId);
        QCOMPARE(atSocket(1), implicitId);
        QVERIFY(stack->edit([](auto& graph) { std::reverse(graph.connections.begin(), graph.connections.end()); }));
        QCOMPARE(atSocket(0), explicitId);
        QCOMPARE(atSocket(1), implicitId);
        QVERIFY(!stack->graph().connections[1].order);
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
        app::MainWindow w;
        QVERIFY(showEditor(w));
        auto* editorWindow = w.editorWindow();
        QVERIFY(QTest::qWaitForWindowActive(editorWindow));
        auto* e = w.editor();
        auto* c = e->canvas();
        QVERIFY(e->connectPorts({"start","data_out",true,false,0},{"output","data_in",false,false,0}));
        const auto before=e->commands()->graph().toJson();const auto history=e->commands()->undoCount();
        const auto p=(c->portPosition({"start","data_out",true,false,0})+c->portPosition({"output","data_in",false,false,0}))/2;
        QTest::mouseClick(c,Qt::LeftButton,Qt::NoModifier,c->worldToViewport(p).toPoint());
        QVERIFY(!c->selectedConnection().isEmpty());
        QVERIFY(e->commands()->selection().isEmpty());
        auto* remove = editorWindow->findChild<QAction*>("editor_action_delete");
        QVERIFY(remove && remove->isEnabled());
        c->setFocus();
        QTRY_VERIFY(c->hasFocus());
        QSignalSpy triggered(remove, &QAction::triggered);
        QTest::keyClick(c, Qt::Key_Delete);
        QCOMPARE(triggered.size(), 1);
        QCOMPARE(e->commands()->graph().connections.size(), size_t(0));
        QCOMPARE(e->commands()->undoCount(), history + 1);
        QVERIFY(e->commands()->undo());QVERIFY(e->commands()->graph().toJson()==before);
    }
    void edgeAndBlockContextMenusPreserveNodeSelection_data() {
        QTest::addColumn<bool>("onBlock");
        QTest::newRow("connection") << false;
        QTest::newRow("logic-block") << true;
    }
    void edgeAndBlockContextMenusPreserveNodeSelection() {
        QFETCH(bool, onBlock);
        app::EditorWorkspace editor;
        editor.resize(1080, 700);
        editor.show();
        QVERIFY(QTest::qWaitForWindowExposed(&editor));
        auto* stack = editor.commands();
        auto* canvas = editor.canvas();
        QCOMPARE(canvas->panButton(), Qt::RightButton);
        const canvas::PortHit from{"start", "data_out", true, false, 0};
        const canvas::PortHit to{"output", "data_in", false, false, 0};
        QVERIFY(editor.connectPorts(from, to));
        QVERIFY(editor.createNode("videoReverse", {}, {100, 420}));
        QVERIFY(editor.createBlock(model::LogicBlockType::group));
        QVERIFY(editor.createNode("audioVolume", {}, {550, 420}));
        const auto selection = stack->selection();
        QVERIFY(!selection.isEmpty() && stack->action("delete")->isEnabled());
        const auto before = stack->graph().toJson();
        const auto history = stack->undoCount();
        auto expected = stack->graph().deepCopy();
        canvas->fitToContent();
        QPoint point;
        if (onBlock) {
            const auto& block = expected.logicBlocks.front();
            point = canvas->worldToViewport({block.x + 15, block.y + 15}).toPoint();
            QCOMPARE(canvas->hitBlock(point), QString::fromStdString(block.id));
            expected.logicBlocks.clear();
        } else {
            const auto midpoint = (canvas->portPosition(from) + canvas->portPosition(to)) / 2;
            point = canvas->worldToViewport(midpoint).toPoint();
            QCOMPARE(canvas->hitConnection(point), QString::fromStdString(expected.connections.front().id));
            expected.connections.clear();
        }
        QVERIFY(canvas->rect().contains(point) && canvas->hitNode(point).isEmpty());

        const auto target = onBlock ? QStringLiteral("删除块框（保留成员）") : QStringLiteral("删除连接");
        bool hasSelectionDelete = false;
        bool invoked = false;
        QTimer response;
        connect(&response, &QTimer::timeout, this, [&] {
            auto* menu = qobject_cast<QMenu*>(QApplication::activePopupWidget());
            if (!menu) return;
            response.stop();
            const auto actions = menu->actions();
            hasSelectionDelete = actions.contains(stack->action("delete"));
            for (auto* action : actions) {
                if (action->text() != target) continue;
                action->trigger();
                invoked = true;
                break;
            }
            menu->close();
        });
        response.start(5);
        QTest::mouseClick(canvas, Qt::RightButton, Qt::NoModifier, point);
        response.stop();
        QVERIFY(invoked);
        QVERIFY(!hasSelectionDelete);
        QCOMPARE(stack->selection(), selection);
        QCOMPARE(stack->graph().toJson(), expected.toJson());
        QCOMPARE(stack->undoCount(), history + 1);
        QVERIFY(stack->undo());
        QCOMPARE(stack->graph().toJson(), before);
    }
    void creationAcknowledgementAndMove(){
        app::MainWindow w;
        QVERIFY(showEditor(w));
        auto* e=w.editor();auto* library=e->library();library->setCategory("control");e->commands()->setSelection({});
        const auto failures=library->useCount("block:loop");QVERIFY(library->requestCreate("block:loop",{}));QCOMPARE(library->useCount("block:loop"),failures);
        const auto use=library->useCount("gate:and");QVERIFY(library->requestCreate("gate:and",{440,360}));QCOMPARE(library->useCount("gate:and"),use+1);QVERIFY(e->commands()->undo());QVERIFY(e->commands()->redo());QCOMPARE(library->useCount("gate:and"),use+1);
        auto* c=e->canvas();const auto id=QString::fromStdString(e->commands()->graph().nodes.back().id);const auto rect=c->nodeRect(id);const auto point=c->worldToViewport(rect.center()).toPoint();
        QTest::mousePress(c,Qt::LeftButton,Qt::NoModifier,point);QTest::mouseMove(c,point+QPoint(87,42));QTest::mouseRelease(c,Qt::LeftButton,Qt::NoModifier,point+QPoint(87,42));
        QVERIFY(e->commands()->graph().nodes.back().x!=440);QCOMPARE(std::fmod(e->commands()->graph().nodes.back().x,40.0),0.0);
    }
    void multiSelectionDragTracksBothEdgesAndContextPaste() {
        app::EditorWorkspace editor;
        editor.resize(1080, 700);
        editor.show();
        QVERIFY(QTest::qWaitForWindowExposed(&editor));
        auto* stack = editor.commands();
        auto* canvas = editor.canvas();
        canvas->setViewport({{0, 0}, 1.0});
        QVERIFY(editor.createNode("videoReverse", {}, {360, 200}));
        const auto id = QString::fromStdString(stack->graph().nodes.back().id);
        const canvas::PortHit input{id, "data_in", false, false, 0};
        const canvas::PortHit output{id, "data_out", true, false, 0};
        QVERIFY(editor.connectPorts({"start", "data_out", true, false, 0}, input));
        QVERIFY(editor.connectPorts(output, {"output", "data_in", false, false, 0}));
        const auto before = stack->graph().toJson();
        const auto depth = stack->undoCount();
        const auto center = canvas->nodeRect(id).center().toPoint();
        const auto first = canvas->nodeRect("start");
        const auto second = canvas->nodeRect(id);
        const auto in = canvas->portPosition(input);
        const auto out = canvas->portPosition(output);
        QTest::mouseClick(canvas, Qt::LeftButton, Qt::NoModifier, center);
        QTest::mouseClick(canvas, Qt::LeftButton, Qt::ControlModifier, first.center().toPoint());
        QCOMPARE(stack->selection(), (QSet<QString>{"start", id}));
        const QPoint end = center + QPoint(45, 75);
        const QPointF delta(40, 80);
        QTest::mousePress(canvas, Qt::LeftButton, Qt::NoModifier, center);
        QTest::mouseMove(canvas, end);
        QCOMPARE(canvas->nodeRect("start"), first.translated(delta));
        QCOMPARE(canvas->nodeRect(id), second.translated(delta));
        QCOMPARE(canvas->portPosition(input), in + delta);
        QCOMPARE(canvas->portPosition(output), out + delta);
        QCOMPARE(canvas->hitConnection(in + delta), QString::fromStdString(stack->graph().connections.front().id));
        QCOMPARE(canvas->hitConnection(out + delta), QString::fromStdString(stack->graph().connections.back().id));
        QCOMPARE(stack->graph().toJson(), before);
        QTest::mouseRelease(canvas, Qt::LeftButton, Qt::NoModifier, end);
        QCOMPARE(stack->undoCount(), depth + 1);
        QCOMPARE(canvas->nodeRect(id), second.translated(delta));
        QCOMPARE(stack->graph().nodes.back().x, 400.0);
        QCOMPARE(stack->graph().nodes.back().y, 280.0);
        const auto moved = stack->graph().toJson();
        QVERIFY(stack->undo());
        QCOMPARE(stack->graph().toJson(), before);
        QVERIFY(stack->redo());
        QCOMPARE(stack->graph().toJson(), moved);
        QVERIFY(stack->copySelection());
        const QPoint cursor(320, 510);
        bool invoked = false;
        QTimer::singleShot(0, &editor, [&] {
            auto* menu = qobject_cast<QMenu*>(QApplication::activePopupWidget());
            if (!menu) return;
            for (auto* action : menu->actions()) {
                if (action->text() != QStringLiteral("在此处粘贴")) continue;
                action->trigger();
                invoked = true;
                break;
            }
            menu->close();
        });
        QTest::mouseClick(canvas, Qt::RightButton, Qt::NoModifier, cursor);
        QVERIFY(invoked);
        QCOMPARE(stack->selection().size(), 2);
        QCOMPARE(stack->graph().connections.size(), size_t(3));
        const auto& clone = stack->graph().nodes.at(3);
        QCOMPARE(QPointF(clone.x, clone.y), canvas->viewportToWorld(cursor));
        QVERIFY(stack->selection().contains(QString::fromStdString(clone.id)));
        QVERIFY(stack->undo());
        QCOMPARE(stack->graph().toJson(), moved);
    }
    void hiddenGatesStayOutsideSelectAllAndDelete() {
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        QVERIFY(editor.createNode("gate:const1", {}, {400, 320}));
        const auto gate = stack->graph().nodes.back().id;
        const auto before = stack->graph().toJson();
        editor.canvas()->setLogicVisible(false);
        stack->selectAll();
        stack->selectAll(); // Filtering an already visible selection emits no canvas signal.
        QCOMPARE(stack->selection(), editor.canvas()->selection());
        QCOMPARE(stack->selection().size(), 2);
        QVERIFY(stack->deleteSelection());
        QCOMPARE(stack->graph().nodes.size(), size_t(1));
        QCOMPARE(stack->graph().nodes.front().id, gate);
        QVERIFY(stack->undo());
        QCOMPARE(stack->graph().toJson(), before);
    }
    void repeatedImportCannotLoseSourceOrMutateHistory() {
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        QVERIFY(stack->edit([](auto& graph) {
            graph.nodes.front().params = {{"source_path", "/sample/voice.wav"}, {"file_media_type", "audio"}};
        }));
        const auto before = stack->graph().toJson();
        const auto history = stack->undoCount();
        persistence::ImportReport report;
        report.success = true;
        report.mode = 1;
        report.graph = stack->graph().deepCopy();
        QVERIFY(!editor.applyImport(report));
        QCOMPARE(editor.sourcePath(), QStringLiteral("/sample/voice.wav"));
        report.graph->connections.emplace_back("missing", "absent", "output");
        QVERIFY(!editor.applyImport(report));
        QCOMPARE(stack->graph().toJson(), before);
        QCOMPARE(stack->undoCount(), history);
        QCOMPARE(editor.sourcePath(), QStringLiteral("/sample/voice.wav"));
        report.graph->connections.clear();
        report.graph->nodes.back().params["format"] = "mkv";
        QVERIFY(editor.applyImport(report));
        QCOMPARE(editor.sourcePath(), QStringLiteral("/sample/voice.wav"));
        QVERIFY(stack->undo());
        QCOMPARE(stack->graph().toJson(), before);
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
        app::MainWindow w;
        auto* editorWindow = w.editorWindow();
        editorWindow->resize(1440, 900);
        QVERIFY(showEditor(w));
        auto* e = w.editor();
        const auto captureEditor = [&](const QString& name) {
            QCoreApplication::processEvents();
            for (auto* widget : editorWindow->findChildren<QWidget*>()) theme::finishReveal(widget);
            e->canvas()->fitToContent();
            return e->canvas()->isVisible() && editorWindow->grab().save(out + "/" + name);
        };
        QVERIFY(e->createNode("avProcess",{},QPointF(380,200)));const auto process=QString::fromStdString(e->commands()->graph().nodes.back().id);
        QVERIFY(e->connectPorts({"start","data_out",true,false,0},{process,"data_in",false,false,0}));
        QVERIFY(e->connectPorts({process,"data_out",true,false,0},{"output","data_in",false,false,0}));
        QVERIFY(captureEditor("editor-chain.png"));
        auto* properties = editorWindow->findChild<QAction*>("editor_action_toggle_properties");
        auto* library = editorWindow->findChild<QAction*>("editor_action_toggle_node_library");
        QVERIFY(properties && library);
        if (!properties->isChecked()) properties->trigger();
        if (!library->isChecked()) library->trigger();
        QTRY_VERIFY(e->properties()->isVisible() && e->library()->isVisible());
        QVERIFY(captureEditor("editor-panels.png"));
        QVERIFY(e->createBlock(model::LogicBlockType::loop));
        QVERIFY(e->createNode("gate:and", {}, QPointF(520, 440)));
        editorWindow->resize(1024, 768);
        QVERIFY(captureEditor("editor-logic.png"));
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
        app::MainWindow w;
        QVERIFY(showEditor(w));
        auto* e=w.editor();auto* panel=e->library();panel->setCategory("audio");panel->setSearchText("audioVolume");panel->show();QCoreApplication::processEvents();
        QVERIFY(panel->isVisible());
        auto* item=panel->entryList()->item(0);QVERIFY(item);const auto key=item->data(Qt::UserRole).toString();const auto use=panel->useCount(key);const auto before=e->commands()->graph().toJson();
        const auto pos=panel->entryList()->visualItemRect(item).center();QTest::mouseClick(panel->entryList()->viewport(),Qt::LeftButton,Qt::NoModifier,pos);
        QVERIFY(!panel->previewTitle()->text().isEmpty());QVERIFY(e->commands()->graph().toJson()==before);QCOMPARE(panel->useCount(key),use);
        const auto center=e->canvas()->visibleWorldRect().center();QTest::mouseDClick(panel->entryList()->viewport(),Qt::LeftButton,Qt::NoModifier,pos);
        QCOMPARE(e->commands()->graph().nodes.size(),size_t(3));QCOMPARE(e->commands()->graph().nodes.back().x,center.x());QCOMPARE(e->commands()->graph().nodes.back().y,center.y());QCOMPARE(panel->useCount(key),use+1);
    }
    void pluginVisualCropUsesHostWindowAndCommitsOneUndoableEdit() {
        using Json = model::Json;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("source.png");
        QImage image(960, 540, QImage::Format_RGB32);
        image.fill(QColor("#467d9e"));
        QVERIFY(image.save(path));
        QFile declaration(QFINDTESTDATA("../../plugin_sdk/examples/studio-tools/manifest.json"));
        QVERIFY(declaration.open(QIODevice::ReadOnly));
        const auto manifest = Json::parse(declaration.readAll().toStdString());
        auto definition = manifest.at("Node_info")[0];
        definition["version"] = definition["plugin_version"] = "1.0.0";
        const auto pluginId = manifest.at("id").get<std::string>();
        const auto values = Json{{"crop_x", 100}, {"crop_y", 50}, {"crop_w", 400}, {"crop_h", 200}};
        const Json envelope{{"_plugin", {{"id", pluginId}, {"node", "frame"}, {"version", "1.0.0"},
            {"schema_version", 1}, {"snapshot", definition}}}, {"values", values}};
        app::EditorWorkspace editor;
        editor.resize(1180, 760);
        editor.setPluginCatalog({{pluginId, "frame", definition}});
        QVERIFY(editor.commands()->edit([&](auto& graph) {
            graph.nodes.front().params = {{"source_path", path.toStdString()}, {"file_media_type", "video"},
                {"source_metadata", {{"width", 960}, {"height", 540}}}};
        }));
        const auto parameters = QJsonDocument::fromJson(QByteArray::fromStdString(envelope.dump())).toVariant().toMap();
        QVERIFY(editor.createNode("plugin", parameters, {400, 200}));
        editor.show();
        auto* panel = editor.properties();
        const auto nodeId = editor.commands()->selection().values().first().toStdString();
        const auto currentValues = [&] {
            const auto& nodes = editor.commands()->graph().nodes;
            return std::find_if(nodes.begin(), nodes.end(), [&](const auto& node) { return node.id == nodeId; })->params.at("values");
        };
        const auto exercise = [&](bool accept) {
            bool opened = false;
            QTimer poll, timeout;
            poll.setInterval(20);
            timeout.setSingleShot(true);
            connect(&poll, &QTimer::timeout, &editor, [&] {
                auto* dialog = qobject_cast<QDialog*>(QApplication::activeModalWidget());
                if (!dialog || dialog->objectName() != "visual_crop") return;
                auto* apply = dialog->findChild<QPushButton*>("crop_apply");
                auto* buttons = dialog->findChild<QDialogButtonBox*>();
                if (!apply || !apply->isEnabled() || !buttons) return;
                for (auto* button : buttons->buttons()) if (buttons->buttonRole(button) == QDialogButtonBox::ResetRole) button->click();
                opened = true;
                poll.stop();
                const auto artifacts = qEnvironmentVariable("FFMPEGPP_PLUGIN_AUDIT_ARTIFACTS");
                if (!artifacts.isEmpty()) {
                    QDir().mkpath(artifacts);
                    dialog->grab().save(QDir(artifacts).filePath(accept ? "plugin-crop-apply.png" : "plugin-crop-cancel.png"));
                }
                if (accept) apply->click();
                else dialog->reject();
            });
            connect(&timeout, &QTimer::timeout, &editor, [] {
                if (auto* dialog = qobject_cast<QDialog*>(QApplication::activeModalWidget())) dialog->reject();
            });
            auto* button = panel->findChild<QPushButton*>("crop_select");
            if (!button) return false;
            poll.start(); timeout.start(10000);
            QTest::mouseClick(button, Qt::LeftButton);
            timeout.stop(); poll.stop();
            return opened;
        };
        const auto before = editor.commands()->graph().toJson();
        const auto undoCount = editor.commands()->undoCount();
        QVERIFY(exercise(false));
        QCOMPARE(editor.commands()->graph().toJson(), before);
        QCOMPARE(editor.commands()->undoCount(), undoCount);
        QVERIFY(exercise(true));
        QCOMPARE(currentValues(), (Json{{"crop_x", 0}, {"crop_y", 0}, {"crop_w", 960}, {"crop_h", 540}}));
        QCOMPARE(editor.commands()->undoCount(), undoCount + 1);
        QVERIFY(editor.commands()->undo());
        QCOMPARE(currentValues(), values);
        editor.setPluginCatalog({});
        QVERIFY(!panel->findChild<QPushButton*>("crop_select"));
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
    void mediaIdentitySwitchCancelDraftAndAcknowledgedSave() {
        auto graphFor = [](const QString& path, const QString& media, const QString& label) {
            model::PipelineGraph graph;
            graph.nodes.emplace_back("start", model::PipelineStepType::start,
                model::Json{{"source_path", path.toStdString()}, {"filepath", path.toStdString()},
                            {"filename", QFileInfo(path).fileName().toStdString()},
                            {"file_media_type", media.toStdString()},
                            {"source_metadata", {{"media_type", media.toStdString()}, {"duration", 8.0}, {"width", 320}, {"height", 240}}}}, 100, 200);
            graph.nodes.emplace_back("output", model::PipelineStepType::output, model::Json{{"format", "mkv"}, {"label", label.toStdString()}}, 700, 200);
            return graph;
        };
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        const auto a = graphFor("/media/a.mp4", "video", "A");
        const auto b = graphFor("/media/b.wav", "audio", "B");
        QVERIFY(editor.openMediaGraph("media-A", a));
        const auto mediaAFormal = stack->graph().toJson();
        auto invalidMedia = b.deepCopy();
        invalidMedia.nodes.front().params.erase("source_path");
        QVERIFY(!editor.openMediaGraph("media-B", invalidMedia));
        QCOMPARE(editor.mediaId(), QStringLiteral("media-A"));
        QCOMPARE(stack->graph().toJson(), mediaAFormal);
        QCOMPARE(editor.mediaId(), QStringLiteral("media-A"));
        QCOMPARE(editor.sourcePath(), QStringLiteral("/media/a.mp4"));
        QCOMPARE(stack->graph().nodes.front().params["source_metadata"]["width"], model::Json(320));
        QVERIFY(editor.createNode("videoReverse", {}, {360, 280}));
        const auto editedAGraph = stack->graph().deepCopy();
        const auto editedA = stack->graph().toJson();
        const auto draftA = editor.persistence()->autosavePath();

        QTimer::singleShot(0, [] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                box->button(QMessageBox::Cancel)->click();
        });
        QVERIFY(!editor.openMediaGraph("media-B", b));
        QCOMPARE(editor.mediaId(), QStringLiteral("media-A"));
        QCOMPARE(stack->graph().toJson(), editedA);
        QVERIFY(editor.dirty());

        QTimer::singleShot(0, [] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                box->button(QMessageBox::No)->click();
        });
        QVERIFY(editor.openMediaGraph("media-B", b));
        QCOMPARE(editor.mediaId(), QStringLiteral("media-B"));
        QCOMPARE(stack->graph().toJson(), b.toJson());
        QCOMPARE(editor.sourcePath(), QStringLiteral("/media/b.wav"));
        const auto boundB = stack->graph().toJson();
        editor.setSource(QStringLiteral("/media/other.wav"));
        QCOMPARE(editor.sourcePath(), QStringLiteral("/media/b.wav"));
        QCOMPARE(stack->graph().toJson(), boundB);
        QCOMPARE(stack->graph().nodes.front().params["source_metadata"]["media_type"], model::Json("audio"));
        QVERIFY(QFileInfo::exists(draftA));
        app::EditorWorkspace unrelated;
        const auto unrelatedGraph = unrelated.commands()->graph().toJson();
        QSignalSpy unrelatedMessages(&unrelated, &app::EditorWorkspace::message);
        unrelated.restoreLastDraft();
        QCOMPARE(unrelated.commands()->graph().toJson(), unrelatedGraph);
        QVERIFY(unrelatedMessages.constLast().constFirst().toString().contains(QStringLiteral("其他项目素材")));
        QVERIFY(editor.openMediaGraph("media-A", a, true));
        QCOMPARE(editor.mediaId(), QStringLiteral("media-A"));
        QCOMPARE(stack->graph().toJson(), editedA);
        QVERIFY(editor.dirty());
        QVERIFY(!editor.acknowledgeMediaSave("media-B", editedAGraph));
        QVERIFY(editor.acknowledgeMediaSave("media-A", editedAGraph));
        QVERIFY(!editor.dirty());
        QVERIFY(!editor.persistence()->hasAutosave());
        const auto afterAck = stack->graph().toJson();
        QVERIFY(!editor.acknowledgeMediaSave("media-A", b));
        QCOMPARE(stack->graph().toJson(), afterAck);

        QVERIFY(editor.createNode("audioReverse", {}, {500, 320}));
        const auto draftB = editor.persistence()->autosavePath();
        QTimer::singleShot(0, [] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                box->button(QMessageBox::Yes)->click();
        });
        QVERIFY(editor.openMediaGraph("media-B", b));
        QVERIFY(!QFileInfo::exists(draftB));
        QCOMPARE(stack->graph().toJson(), b.toJson());
        QVERIFY(!editor.dirty());
    }
    void mediaSaveAndDocumentCopyHaveSeparateDestinations() {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        app::MainWindow window;
        auto* editor = window.editor();
        auto* stack = editor->commands();
        auto graph = stack->graph().deepCopy();
        const auto id = QString::fromStdString(graph.documentId.value());
        const auto path = directory.filePath("clip.mp4");
        graph.nodes.front().params["source_path"] = path.toStdString();
        QVERIFY(editor->openMediaGraph(id, graph));
        QVERIFY(editor->createNode("videoReverse", {}, {300, 160}));
        const auto edited = stack->graph().toJson();
        const auto depth = stack->undoCount();
        QVERIFY(editor->persistence()->saveAutosaveNow());
        const auto draft = editor->persistence()->autosavePath();
        QSignalSpy done(editor, &app::EditorWorkspace::operationFinished);
        QSignalSpy messages(editor, &app::EditorWorkspace::message);
        const auto copy = directory.filePath("copy.json");
        editor->saveDocument(copy);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.takeFirst().front().toBool());
        const auto loaded = editor->persistence()->loadJson(copy);
        QVERIFY(loaded);
        QCOMPARE(loaded->graph.toJson(), edited);
        QCOMPARE(editor->mediaId(), id);
        QVERIFY(editor->documentPath().isEmpty());
        QVERIFY(editor->dirty());
        QCOMPARE(editor->persistence()->autosavePath(), draft);
        QVERIFY(QFileInfo::exists(draft));

        // Save acts on the bound media, even after a separate JSON copy was written.
        auto* save = window.editorWindow()->findChild<QAction*>("editor_action_save");
        QVERIFY(save && save->isEnabled());
        QTimer::singleShot(0, [] {
            if (auto* dialog = qobject_cast<QFileDialog*>(QApplication::activeModalWidget())) dialog->reject();
        });
        save->trigger(); // Simulate an item removed by another project view.
        QCOMPARE(done.count(), 1);
        QVERIFY(!done.takeFirst().front().toBool());
        QVERIFY(editor->dirty());
        QVERIFY(QFileInfo::exists(draft));
        QCOMPARE(stack->graph().toJson(), edited);
        QCOMPARE(stack->undoCount(), depth);
        QVERIFY(messages.constLast().front().toString().contains(QStringLiteral("移除")));
        const model::Json items = {{"items", model::Json::array({{{"id", id.toStdString()}, {"path", path.toStdString()}}})}};
        QSettings settings;
        settings.setValue(app::project_media::itemsKey, QByteArray::fromStdString(items.dump()));
        save->trigger();
        QCOMPARE(done.count(), 1);
        QVERIFY(done.takeFirst().front().toBool());
        QVERIFY(!editor->dirty());
        QVERIFY(!QFileInfo::exists(draft));
        const auto saved = settings.value("project/mediaGraphs/" + id).toByteArray();
        QCOMPARE(model::Json::parse(saved.toStdString()), edited);
        QCOMPARE(stack->undoCount(), depth);
        QVERIFY(stack->undo());
        QVERIFY(editor->dirty());
        QVERIFY(stack->redo());
        QVERIFY(!editor->dirty());
    }
    void projectMediaSaveRejectsInvalidBindingBeforeWrite() {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        auto graph = stack->graph().deepCopy();
        const auto id = QString::fromStdString(graph.documentId.value());
        const auto path = directory.filePath("clip.mp4");
        graph.nodes.front().params["source_path"] = path.toStdString();
        QVERIFY(editor.openMediaGraph(id, graph));
        editor.persistence()->setAutosavePath(directory.filePath("media-draft.json"));
        QSettings settings;
        const auto bind = [&](const QString& source) {
            const model::Json record = {{"id", id.toStdString()}, {"path", source.toStdString()}};
            const model::Json items = {{"items", model::Json::array({record})}};
            settings.setValue(app::project_media::itemsKey, QByteArray::fromStdString(items.dump()));
        };
        bind(path);
        QString error;
        QVERIFY2(app::saveProjectMediaGraph(&editor, &error), qPrintable(error));
        const auto key = "project/mediaGraphs/" + id;
        const auto original = settings.value(key).toByteArray();
        QCOMPARE(model::Json::parse(original.toStdString()), graph.toJson());
        const auto rejectWithoutWriting = [&](bool validBinding = false) {
            QCOMPARE(editor.canSaveMediaGraph(id, stack->graph()), validBinding);
            const auto current = stack->graph().toJson();
            const auto depth = stack->undoCount();
            // Queue and Quick Mode call this directly, bypassing chooseSave().
            QVERIFY(!app::saveProjectMediaGraph(&editor, &error));
            QVERIFY(!error.isEmpty());
            settings.sync();
            QCOMPARE(settings.status(), QSettings::NoError);
            QCOMPARE(settings.value(key).toByteArray(), original);
            QCOMPARE(stack->graph().toJson(), current);
            QCOMPARE(stack->undoCount(), depth);
            QVERIFY(editor.dirty());
        };
        QVERIFY(stack->edit([](auto& next) {
            auto duplicate = next.nodes.front();
            duplicate.id = "second-start";
            next.nodes.push_back(duplicate);
        }));
        rejectWithoutWriting();
        QVERIFY(stack->undo());
        QVERIFY(stack->edit([](auto& next) { next.documentId = "foreign-media"; }));
        rejectWithoutWriting();
        QVERIFY(stack->undo());
        // The record and the edited path agree, but both differ from the opened media.
        const auto replacement = directory.filePath("replacement.mp4");
        bind(replacement);
        QVERIFY(stack->edit([&](auto& next) { next.nodes.front().params["source_path"] = replacement.toStdString(); }));
        rejectWithoutWriting();
        QVERIFY(stack->undo());
        bind(path);
        // A nonempty directory cannot be removed as a draft file. A failed
        // cleanup must also leave the old snapshot and clean point intact.
        QVERIFY(editor.persistence()->saveAutosaveNow());
        editor.persistence()->setAutosavePath(directory.path());
        QVERIFY(editor.createNode("videoReverse", {}, {320, 200}));
        rejectWithoutWriting(true);
        QVERIFY(stack->undo());
        QVERIFY(!editor.dirty());
    }
    void wrongMediaSourceInDraftPreservesFormalGraph() {
        app::EditorWorkspace writer;
        auto graph = writer.commands()->graph().deepCopy();
        const auto id = QString::fromStdString(graph.documentId.value());
        graph.nodes.front().params["source_path"] = "/media/first.mp4";
        QVERIFY(writer.openMediaGraph(id, graph));
        QVERIFY(writer.commands()->edit([](auto& draft) { draft.nodes.front().params["source_path"] = "/media/other.wav"; }));
        QVERIFY(writer.persistence()->saveAutosaveNow());
        app::EditorWorkspace reader;
        QSignalSpy messages(&reader, &app::EditorWorkspace::message);
        QVERIFY(reader.openMediaGraph(id, graph, true));
        QCOMPARE(reader.commands()->graph().toJson(), graph.toJson());
        QCOMPARE(reader.persistence()->currentGraph().toJson(), graph.toJson());
        QCOMPARE(reader.sourcePath(), QStringLiteral("/media/first.mp4"));
        QCOMPARE(reader.commands()->undoCount(), 0);
        QVERIFY(!reader.dirty());
        QVERIFY(!reader.persistence()->autosavePending());
        QVERIFY(messages.constLast().front().toString().contains(QStringLiteral("草稿")));
        QVERIFY(!messages.constLast().front().toString().contains(QStringLiteral("已恢复")));
        QVERIFY(reader.persistence()->clearAutosave());
    }
    void invalidMediaBindingCannotOverwriteRecoverableDraft() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        auto graph = stack->graph().deepCopy();
        const auto id = QString::fromStdString(graph.documentId.value());
        graph.nodes.front().params["source_path"] = files.filePath("source.mp4").toStdString();
        QVERIFY(editor.openMediaGraph(id, graph));
        auto* drafts = editor.persistence();
        drafts->setAutosavePath(files.filePath("media.json"));
        drafts->setAutosaveIntervalMs(20);
        QVERIFY(editor.createNode("videoReverse", {}, {360, 200}));
        const auto valid = stack->graph().toJson();
        QVERIFY(drafts->saveAutosaveNow());
        stack->setSelection({"start"});
        QVERIFY(stack->deleteSelection());
        const auto invalid = stack->graph().toJson();
        QVERIFY(!editor.canSaveDraft());
        QVERIFY(!drafts->autosavePending());
        std::unique_ptr<QWidget> panel(app::createEditorPreferencesPanel(&editor));
        auto* autosave = panel->findChild<QCheckBox*>("settings_autosave_enabled");
        QVERIFY(autosave);
        autosave->setChecked(false);
        autosave->setChecked(true);
        QVERIFY(!drafts->autosavePending());
        QTimer::singleShot(0, [] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                box->button(QMessageBox::No)->click();
        });
        QVERIFY(!editor.confirmDiscard());
        QCOMPARE(stack->graph().toJson(), invalid);
        QVERIFY(editor.dirty());
        // A failed standalone save must not write an invalid graph as a fallback either.
        QSignalSpy done(&editor, &app::EditorWorkspace::operationFinished);
        editor.saveDocument(files.path());
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(!done.takeFirst().front().toBool());
        const auto saved = drafts->loadJson(drafts->autosavePath());
        QVERIFY(saved);
        QCOMPARE(saved->graph.toJson(), valid);
        QVERIFY(stack->undo());
        QCOMPARE(stack->graph().toJson(), valid);
        QVERIFY(editor.canSaveDraft());
        QVERIFY(drafts->autosavePending());
    }
    void lastContainerDraftProtectsSourcesAndUndoBaseline() {
        using persistence::PersistenceService;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto first = files.filePath("first.mp4");
        const auto second = files.filePath("second.mp4");
        const auto key = PersistenceService::containerIdentity(QStringLiteral("媒体容器"),
            {PersistenceService::fileIdentity(first), PersistenceService::fileIdentity(second)});
        PersistenceService writer;
        QVERIFY(writer.setAutosaveIdentity("container", key, files.path()));
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        auto draft = stack->graph().deepCopy();
        const auto sources = model::Json::array({{{"index", 1}, {"path", first.toStdString()}},
                                                 {{"index", 2}, {"path", second.toStdString()}}});
        draft.nodes.emplace_back("kept", model::PipelineStepType::concatMedia, model::Json::object(), 400, 200);
        draft.extraFields["container_sources"] = sources;
        writer.setCurrentGraph(draft);
        writer.setDescription("container draft");
        QVERIFY(writer.saveAutosaveNow());
        QFile file(writer.autosavePath());
        QVERIFY(file.open(QIODevice::ReadOnly));
        const auto original = file.readAll();
        file.close();
        QSettings().setValue("editor/lastDraftPath", writer.autosavePath());
        editor.persistence()->setAutosaveIntervalMs(20);
        editor.restoreLastDraft();
        QCOMPARE(stack->graph().toJson(), draft.toJson());
        QCOMPARE(editor.persistence()->description(), writer.description());
        QCOMPARE(editor.persistence()->autosavePath(), writer.autosavePath());
        QVERIFY(editor.dirty());
        QVERIFY(!editor.persistence()->autosavePending());
        editor.setSource(files.filePath("third.mp4"));
        QCOMPARE(stack->graph().toJson(), draft.toJson());
        QCOMPARE(stack->undoCount(), 1);
        QVERIFY(stack->undo());
        QVERIFY(!editor.dirty());
        QVERIFY(editor.library()->isContainerContext());
        QCOMPARE(stack->graph().nodes.size(), size_t(2));
        QCOMPARE(stack->graph().nodes.front().type, model::PipelineStepType::start);
        QCOMPARE(stack->graph().nodes.back().type, model::PipelineStepType::output);
        QCOMPARE(stack->graph().extraFields.at("container_sources"), sources);
        QVERIFY(!editor.persistence()->autosavePending());
        QTest::qWait(3 * editor.persistence()->autosaveIntervalMs());
        QVERIFY(file.open(QIODevice::ReadOnly));
        QCOMPARE(file.readAll(), original);
        file.close();
        QVERIFY(stack->redo());
        QCOMPARE(stack->graph().toJson(), draft.toJson());
        QVERIFY(editor.createNode("audioReverse", {}, {450, 300}));
        QTRY_VERIFY_WITH_TIMEOUT(!editor.persistence()->autosavePending(), 1000);
        const auto edited = writer.loadJson(file.fileName());
        QVERIFY(edited);
        QCOMPARE(edited->graph.toJson(), stack->graph().toJson());
    }
    void lastContainerDraftRejectsSwappedSourcesBeforeSwitching() {
        using persistence::PersistenceService;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto a = files.filePath("a.mp4"), b = files.filePath("b.mp4");
        const auto key = PersistenceService::containerIdentity(QStringLiteral("媒体容器"),
            {PersistenceService::fileIdentity(a), PersistenceService::fileIdentity(b)});
        PersistenceService writer;
        QVERIFY(writer.setAutosaveIdentity("container", key, files.path()));
        app::EditorWorkspace editor;
        auto draft = editor.commands()->graph().deepCopy();
        draft.extraFields["container_sources"] = model::Json::array({
            {{"index", 1}, {"path", b.toStdString()}}, {{"index", 2}, {"path", a.toStdString()}}});
        writer.setCurrentGraph(draft);
        QVERIFY(writer.saveAutosaveNow());
        QSettings().setValue("editor/lastDraftPath", writer.autosavePath());
        const auto before = editor.commands()->graph().toJson();
        const auto originalPath = editor.persistence()->autosavePath();
        QSignalSpy switched(&editor, &app::EditorWorkspace::documentIdentityChanged);
        editor.restoreLastDraft();
        QCOMPARE(switched.count(), 0);
        QCOMPARE(editor.commands()->graph().toJson(), before);
        QCOMPARE(editor.persistence()->autosavePath(), originalPath);
        QVERIFY(writer.hasAutosave());
    }
    void containerDraftIsExclusiveAcrossTabs() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const QStringList paths{files.filePath("one.mp4"), files.filePath("two.mp4")};
        app::EditorWindow window(nullptr);
        auto* owner = window.activeEditor();
        auto* other = window.createDocumentTab();
        owner->setContainerSources(paths);
        QVERIFY(owner->library()->isContainerContext());
        const auto draft = owner->persistence()->autosavePath();
        const auto cleanup = qScopeGuard([owner] { owner->persistence()->clearAutosave(); });
        const auto original = other->persistence()->autosavePath();
        QSignalSpy switched(other, &app::EditorWorkspace::documentIdentityChanged);
        QSignalSpy messages(other, &app::EditorWorkspace::message);
        // Reserve the path even before the first write.
        other->setContainerSources(paths);
        QCOMPARE(switched.count(), 0);
        QCOMPARE(other->persistence()->autosavePath(), original);
        QVERIFY(!messages.isEmpty() && messages.last().first().toString().contains(owner->accessibleName()));

        QVERIFY(owner->createNode("videoReverse", {}, {300, 200}));
        QVERIFY(owner->persistence()->saveAutosaveNow());
        other->persistence()->setAutosavePath(files.filePath("other.json"));
        QVERIFY(other->createNode("audioReverse", {}, {400, 200}));
        const auto before = other->commands()->graph().toJson();
        int prompts = 0;
        QTimer response;
        connect(&response, &QTimer::timeout, &response, [&] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget())) {
                ++prompts;
                box->reject();
            }
        });
        response.start(5);
        messages.clear();
        other->setContainerSources(paths);
        response.stop();
        QCOMPARE(prompts, 0);
        QCOMPARE(switched.count(), 0);
        QVERIFY(!messages.isEmpty() && messages.last().first().toString().contains(draft));
        QCOMPARE(other->commands()->graph().toJson(), before);
        QCOMPARE(other->persistence()->autosavePath(), files.filePath("other.json"));
        const auto retained = owner->persistence()->loadJson(draft);
        QVERIFY(retained);
        QCOMPARE(retained->graph.toJson(), owner->commands()->graph().toJson());
    }
    void containerDraftRecoveryPreservesStoredBytes_data() {
        QTest::addColumn<int>("answer");
        QTest::addColumn<int>("leave");
        QTest::addColumn<QString>("mismatch");
        QTest::newRow("restore") << int(QMessageBox::Yes) << int(QMessageBox::No) << QString{};
        QTest::newRow("start-fresh") << int(QMessageBox::No) << int(QMessageBox::No) << QString{};
        QTest::newRow("cancel") << int(QMessageBox::Cancel) << int(QMessageBox::No) << QString{};
        QTest::newRow("discard-current") << int(QMessageBox::Yes) << int(QMessageBox::Yes) << QString{};
        QTest::newRow("cancel-leaving") << int(QMessageBox::Yes) << int(QMessageBox::Cancel) << QString{};
        QTest::newRow("foreign-identity") << int(QMessageBox::Yes) << int(QMessageBox::No) << QStringLiteral("identity");
        QTest::newRow("swapped-files") << int(QMessageBox::Yes) << int(QMessageBox::No) << QStringLiteral("paths");
    }
    void containerDraftRecoveryPreservesStoredBytes() {
        QFETCH(int, answer);
        QFETCH(int, leave);
        QFETCH(QString, mismatch);
        using persistence::PersistenceService;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const QStringList paths{files.filePath("first.mp4"), files.filePath("second.mp4")};
        const auto key = PersistenceService::containerIdentity(QStringLiteral("媒体容器"),
            {PersistenceService::fileIdentity(paths[0]), PersistenceService::fileIdentity(paths[1])});
        PersistenceService writer;
        QVERIFY(writer.setAutosaveIdentity("container", key));
        const auto draftPath = writer.autosavePath();
        QVERIFY(!QFileInfo::exists(draftPath));
        if (mismatch == "identity") {
            QVERIFY(writer.setAutosaveIdentity("container", "another-container"));
            writer.setAutosavePath(draftPath);
        }
        app::EditorWorkspace editor;
        auto draft = editor.commands()->graph().deepCopy();
        draft.documentId = "previous-container";
        auto& sources = draft.extraFields["container_sources"] = model::Json::array();
        for (int i = 0; i < 2; ++i)
            sources.push_back({{"index", i + 1}, {"path", paths[mismatch == "paths" ? 1 - i : i].toStdString()}});
        draft.nodes.emplace_back("kept", model::PipelineStepType::concatMedia, model::Json::object(), 400, 200);
        writer.setCurrentGraph(draft);
        writer.setDescription("retained container description");
        QVERIFY(writer.saveAutosaveNow());
        const auto cleanup = qScopeGuard([&writer] { writer.clearAutosave(); });
        QFile file(draftPath);
        QVERIFY(file.open(QIODevice::ReadOnly));
        const auto original = file.readAll();
        file.close();
        QVERIFY(!original.isEmpty());

        auto* stack = editor.commands();
        const auto oldKey = files.filePath("current.json");
        editor.persistence()->setAutosavePath(oldKey);
        QVERIFY(editor.createNode("videoReverse", {}, {300, 400}));
        const auto before = stack->graph().toJson();
        const int history = stack->undoCount();
        QVERIFY(editor.persistence()->saveAutosaveNow());
        editor.persistence()->setAutosaveIntervalMs(20);
        QSignalSpy switched(&editor, &app::EditorWorkspace::documentIdentityChanged);
        QStringList prompts;
        QTimer response;
        connect(&response, &QTimer::timeout, &response, [&] {
            auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget());
            if (!box) return;
            prompts << box->windowTitle();
            const auto button = static_cast<QMessageBox::StandardButton>(
                box->windowTitle() == QStringLiteral("恢复草稿") ? answer : leave);
            if (auto* choice = box->button(button)) choice->click(); else box->reject();
        });
        response.start(5);
        editor.setContainerSources(paths);
        response.stop();
        // Exercise the actual debounce window, including the declined-draft case.
        QTest::qWait(3 * editor.persistence()->autosaveIntervalMs());
        QVERIFY(file.open(QIODevice::ReadOnly));
        QCOMPARE(file.readAll(), original);
        file.close();
        QVERIFY(!prompts.isEmpty());
        QCOMPARE(prompts.first(), QStringLiteral("恢复草稿"));
        if (answer == QMessageBox::Cancel || leave == QMessageBox::Cancel || !mismatch.isEmpty()) {
            QCOMPARE(prompts.size(), leave == QMessageBox::Cancel ? 2 : 1);
            QVERIFY(QFileInfo::exists(oldKey));
            QCOMPARE(switched.count(), 0);
            QCOMPARE(editor.persistence()->autosavePath(), oldKey);
            QCOMPARE(stack->graph().toJson(), before);
            QCOMPARE(stack->undoCount(), history);
            return;
        }
        QCOMPARE(prompts, (QStringList{QStringLiteral("恢复草稿"), QStringLiteral("未保存更改")}));
        QCOMPARE(switched.count(), 1);
        if (leave == QMessageBox::Yes) {
            QVERIFY(!QFileInfo::exists(oldKey));
        } else {
            const auto previous = writer.loadJson(oldKey);
            QVERIFY(previous);
            QCOMPARE(previous->graph.toJson(), before);
        }
        QCOMPARE(editor.persistence()->autosavePath(), draftPath);
        QVERIFY(!editor.persistence()->autosavePending());
        QVERIFY(editor.library()->isContainerContext());
        QCOMPARE(editor.persistence()->currentGraph().toJson(), stack->graph().toJson());
        if (answer == QMessageBox::Yes) {
            QCOMPARE(stack->graph().toJson(), draft.toJson());
            QCOMPARE(editor.persistence()->description(), writer.description());
            QVERIFY(editor.dirty());
            QVERIFY(stack->undo());
        }
        QCOMPARE(stack->graph().extraFields.at("container_sources"), sources);
        QCOMPARE(stack->graph().nodes.size(), size_t(2));
        QVERIFY(!stack->canUndo());
        QVERIFY(!editor.dirty());
        QVERIFY(editor.createNode("audioReverse", {}, {400, 200}));
        QTRY_VERIFY_WITH_TIMEOUT(!editor.persistence()->autosavePending(), 1000);
        const auto edited = writer.loadJson(draftPath);
        QVERIFY(edited);
        QCOMPARE(edited->graph.toJson(), stack->graph().toJson());
    }
    void lastDraftChecksIdentityBeforeSwitchingDocument() {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        app::EditorWorkspace editor;
        const auto before = editor.commands()->graph().toJson();
        const auto originalKey = editor.persistence()->autosavePath();
        persistence::PersistenceService writer;
        const auto file = directory.filePath("formal.json");
        const auto other = directory.filePath("other.json");
        QVERIFY(writer.saveJson(file));
        QVERIFY(writer.setAutosaveIdentity("file", persistence::PersistenceService::fileIdentity(other), directory.path()));
        QVERIFY(writer.saveAutosaveNow());
        QSettings settings;
        settings.setValue("editor/lastDraftFile", file);
        settings.setValue("editor/lastDraftPath", writer.autosavePath());
        QSignalSpy messages(&editor, &app::EditorWorkspace::message);
        editor.restoreLastDraft();
        QCOMPARE(editor.commands()->graph().toJson(), before);
        QCOMPARE(editor.persistence()->autosavePath(), originalKey);
        QVERIFY(editor.documentPath().isEmpty());
        QVERIFY(!messages.isEmpty());
        QVERIFY(!messages.constLast().front().toString().contains(QStringLiteral("已恢复")));
        auto broken = writer.loadJson(writer.autosavePath())->toJson();
        broken["autosave_identity"] = 17;
        QFile draft(writer.autosavePath());
        QVERIFY(draft.open(QIODevice::WriteOnly | QIODevice::Truncate));
        draft.write(QByteArray::fromStdString(broken.dump()));
        draft.close();
        editor.restoreLastDraft();
        QCOMPARE(editor.commands()->graph().toJson(), before);
        QCOMPARE(editor.persistence()->autosavePath(), originalKey);
        QVERIFY(messages.constLast().front().toString().contains(QStringLiteral("身份")));
    }
    void lastDraftTracksSuccessfulWritesOnly() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        QSettings settings;
        const auto formal = files.filePath("formal.json");
        app::EditorWorkspace named;
        QVERIFY(named.persistence()->saveJson(formal, named.commands()->graph()));
        QVERIFY(named.openDocument(formal));
        auto* drafts = named.persistence();
        QVERIFY(drafts->setAutosaveIdentity("file", persistence::PersistenceService::fileIdentity(formal), files.path()));
        drafts->setAutosaveIntervalMs(20);
        QVERIFY(named.createNode("videoReverse", {}, {300, 200}));
        QVERIFY(drafts->autosavePending());
        QVERIFY(!settings.contains("editor/lastDraftPath"));
        QTRY_VERIFY_WITH_TIMEOUT(drafts->hasAutosave(), 1000);
        QCOMPARE(settings.value("editor/lastDraftPath").toString(), drafts->autosavePath());
        QCOMPARE(settings.value("editor/lastDraftFile").toString(), formal);

        settings.setValue("editor/autosaveEnabled", false);
        app::EditorWorkspace other;
        auto* disabled = other.persistence();
        disabled->setAutosavePath(files.path()); // A directory cannot be replaced by a draft.
        QVERIFY(other.createNode("audioReverse", {}, {400, 200}));
        QVERIFY(!disabled->autosavePending());
        QCOMPARE(settings.value("editor/lastDraftPath").toString(), drafts->autosavePath());
        QCOMPARE(settings.value("editor/lastDraftFile").toString(), formal);
        QVERIFY(!disabled->saveAutosaveNow());
        QCOMPARE(settings.value("editor/lastDraftPath").toString(), drafts->autosavePath());
        QCOMPARE(settings.value("editor/lastDraftFile").toString(), formal);

        QVERIFY(disabled->setAutosaveIdentity("document",
            QString::fromStdString(*other.commands()->graph().documentId), files.path()));
        QTimer::singleShot(0, &other, [] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget())) box->button(QMessageBox::No)->click();
        });
        QVERIFY(other.confirmDiscard());
        QVERIFY(disabled->hasAutosave());
        QCOMPARE(settings.value("editor/lastDraftPath").toString(), disabled->autosavePath());
        QVERIFY(settings.value("editor/lastDraftFile").toString().isEmpty());
        QVERIFY(drafts->hasAutosave());
    }
    void draftPreferencePersistsAndCanBeDisabled() {
        app::EditorWorkspace editor;
        std::unique_ptr<QWidget> panel(app::createEditorPreferencesPanel(&editor));
        auto* interval = panel->findChild<QComboBox*>("settings_autosave_interval");
        QVERIFY(interval);
        QVERIFY(interval->currentText().contains("1.2"));
        QCOMPARE(editor.persistence()->autosaveIntervalMs(), 1200);
        for (const int seconds : {10, 30, 60, 120, 300}) {
            const int index = interval->findData(seconds);
            QVERIFY(index >= 0);
            interval->setCurrentIndex(index);
            QCOMPARE(editor.persistence()->autosaveIntervalMs(), seconds * 1000);
            QCOMPARE(QSettings().value("editor/autosaveIntervalSec").toInt(), seconds);
            app::EditorWorkspace reopened;
            QCOMPARE(reopened.persistence()->autosaveIntervalMs(), seconds * 1000);
        }
        interval->setCurrentIndex(0);
        QSettings settings;
        settings.setValue("editor/autosaveEnabled", false);
        app::EditorWorkspace disabled;
        QCOMPARE(disabled.persistence()->autosaveIntervalMs(), 1200);
        QVERIFY(disabled.createNode("videoReverse", {}, {}));
        QVERIFY(!disabled.persistence()->autosavePending());
        QVERIFY(!disabled.persistence()->hasAutosave());
        settings.setValue("editor/autosaveIntervalSec", "invalid");
        QStringList warnings;
        QCOMPARE(app::readEditorPreferences(settings, &warnings).autosaveIntervalSec,
                 app::EditorPreferences{}.autosaveIntervalSec);
        QVERIFY(warnings.join(' ').contains("1.2"));
    }
    void saveDuringEditAndCloseCancel(){
        QTemporaryDir dir;app::MainWindow w;w.show();auto* e=w.editor();e->persistence()->setAutosavePath(dir.filePath("draft.json"));
        QCOMPARE(e->persistence()->autosaveIntervalMs(),1200);
        QVERIFY(e->createNode("audioVolume",{},QPointF(400,350)));const auto frozen=e->commands()->graph().toJson();QSignalSpy done(e,&app::EditorWorkspace::operationFinished);
        e->saveDocument(dir.filePath("formal.json"));QVERIFY(e->createNode("audioReverse",{},QPointF(600,350)));const auto editing=e->commands()->graph().toJson();
        QTRY_COMPARE_WITH_TIMEOUT(done.count(),1,10000);QVERIFY(done.takeFirst().at(0).toBool());QVERIFY(e->dirty());QVERIFY(e->commands()->graph().toJson()==editing);QVERIFY(e->persistence()->loadJson(dir.filePath("formal.json"))->graph.toJson()==frozen);
        QTimer::singleShot(0,[]{if(auto* box=qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))box->button(QMessageBox::Cancel)->click();});QVERIFY(!w.close());QVERIFY(w.isVisible());QVERIFY(e->commands()->graph().toJson()==editing);
        QTRY_VERIFY_WITH_TIMEOUT(e->persistence()->hasAutosave(),2500);
        // Save As followed by a new edit must leave the draft under the new file identity.
        app::EditorWorkspace reopened;
        QVERIFY(reopened.openDocument(dir.filePath("formal.json"), true));
        QCOMPARE(reopened.commands()->graph().toJson(), editing);
        QVERIFY(reopened.dirty());
    }
    void saveAsClearsOnlyTargetDraft() {
        using persistence::PersistenceService;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto a = files.filePath("source.json"), b = files.filePath("target.json");
        app::EditorWorkspace editor;
        PersistenceService source, target;
        QVERIFY(source.setAutosaveIdentity("file", PersistenceService::fileIdentity(a)));
        QVERIFY(target.setAutosaveIdentity("file", PersistenceService::fileIdentity(b)));
        const auto cleanup = qScopeGuard([&] { source.clearAutosave(); target.clearAutosave(); });
        auto graph = editor.commands()->graph().deepCopy();
        QVERIFY(source.saveJson(a, graph));
        QVERIFY(target.saveJson(b, graph));
        graph.nodes.emplace_back("unsaved", model::PipelineStepType::videoReverse);
        source.setCurrentGraph(graph);
        target.setCurrentGraph(graph);
        QVERIFY(source.saveAutosaveNow());
        QVERIFY(target.saveAutosaveNow());
        QTimer::singleShot(0, [] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                box->button(QMessageBox::No)->click();
        });
        QVERIFY(editor.openDocumentWithPrompt(a));
        QVERIFY(!editor.dirty());
        QVERIFY(source.hasAutosave());
        QSignalSpy done(&editor, &app::EditorWorkspace::operationFinished);
        editor.saveDocument(b);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.takeFirst().front().toBool());
        QCOMPARE(editor.documentPath(), b);
        QCOMPARE(editor.persistence()->autosavePath(), target.autosavePath());
        QVERIFY(!target.hasAutosave());
        QVERIFY(source.restoreAutosave());
        QCOMPARE(source.currentGraph().toJson(), graph.toJson());
        QVERIFY(editor.createNode("audioReverse", {}, {370, 200}));
        QVERIFY(editor.persistence()->saveAutosaveNow());
        QVERIFY(target.hasAutosave());
        editor.saveDocument(b);
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.takeFirst().front().toBool());
        QVERIFY(!target.hasAutosave());
        QVERIFY(source.hasAutosave());

        // An edit while Save As is in flight must not arm a timer against source.json.
        QVERIFY(editor.openDocument(a));
        editor.saveDocument(b);
        QVERIFY(editor.createNode("videoReverse", {}, {400, 200}));
        const auto newer = editor.commands()->graph().toJson();
        QVERIFY(!editor.persistence()->autosavePending());
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.takeFirst().front().toBool());
        QVERIFY(editor.dirty());
        QVERIFY(target.restoreAutosave());
        QCOMPARE(target.currentGraph().toJson(), newer);
        QVERIFY(source.restoreAutosave());
        QCOMPARE(source.currentGraph().toJson(), graph.toJson());
    }
    void readOnlyDocumentRejectsEditsAndKeepsExistingDraft() {
        using persistence::PersistenceService;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        persistence::Document document;
        document.graph = stack->graph().deepCopy();
        document.graph.connections.emplace_back("e", "start", "output");
        document.readOnly = true;
        QFile file(files.filePath("protected.json"));
        QVERIFY(file.open(QIODevice::WriteOnly));
        QVERIFY(file.write(QByteArray::fromStdString(document.toJson().dump())) > 0);
        file.close();
        PersistenceService writer;
        QVERIFY(writer.setAutosaveIdentity("file", PersistenceService::fileIdentity(file.fileName())));
        const auto cleanup = qScopeGuard([&] { writer.clearAutosave(); });
        auto previous = document.graph.deepCopy();
        previous.nodes.front().x = 27;
        writer.setCurrentGraph(previous);
        QVERIFY(writer.saveAutosaveNow());
        QVERIFY(editor.openDocument(file.fileName(), true));
        QVERIFY(editor.documentReadOnly());
        QVERIFY(!editor.properties()->isEnabled());
        QVERIFY(!editor.library()->isEnabled());
        stack->setSelection({"start"});
        QVERIFY(stack->copySelection());
        QVERIFY(!stack->action("paste")->isEnabled());
        QVERIFY(!stack->action("delete")->isEnabled());
        QVERIFY(!stack->deleteSelection());
        QVERIFY(!stack->pasteSelection());
        QVERIFY(!editor.createNode("audioReverse", {}, {370, 200}));
        QVERIFY(!stack->edit([](auto& graph) { graph.nodes.clear(); }));
        editor.canvas()->nodesMoveRequested({{"start", QPointF(600, 200)}});
        editor.canvas()->setSelectedConnection("e");
        QVERIFY(!stack->action("delete")->isEnabled());
        editor.setSource(files.filePath("other.mp4"));
        QCOMPARE(stack->graph().toJson(), document.graph.toJson());
        QVERIFY(!stack->canUndo());
        QVERIFY(!editor.dirty());
        QVERIFY(!editor.persistence()->autosavePending());
        QVERIFY(editor.confirmDiscard());
        QVERIFY(writer.restoreAutosave());
        QCOMPARE(writer.currentGraph().toJson(), previous.toJson());
        editor.newDocument();
        QVERIFY(!editor.documentReadOnly());
        QVERIFY(editor.properties()->isEnabled());
        QVERIFY(editor.library()->isEnabled());
        QVERIFY(editor.createNode("audioReverse", {}, {370, 200}));
        QVERIFY(stack->undo());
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
    void pluginNodeRequiresLiveCatalogEvenWithoutNativePlugins() {
        app::EditorWorkspace editor;
        auto* stack = editor.commands();
        const auto initial = stack->graph().toJson();
        const model::Json definition = {
            {"name", "Audio Gain"}, {"version", "1.2.3"}, {"schema_version", 1},
            {"input_types", {"audio"}}, {"output_type", "audio"}, {"IO", {{"inputs", 1}, {"outputs", 1}}},
            {"fields", model::Json::array({{{"key", "gain"}, {"type", "number"}, {"default", 0}, {"min", -10}, {"max", 10}}})}};
        const logic::PluginCatalog catalog{{"example.audio", "gain", definition}};
        const QString key = "plugin:example.audio:gain";
        QVERIFY(!editor.createNode("plugin", {}, {}));
        QCOMPARE(stack->graph().toJson(), initial);
        QCOMPARE(stack->undoCount(), 0);
        editor.setPluginCatalog(catalog);
        editor.library()->setCategory("plugin");
        QCOMPARE(editor.library()->visibleEntryKeys(), QStringList{key});
        QVERIFY(editor.library()->entryList()->item(0)->toolTip().contains("WASM"));
        QVERIFY(editor.library()->requestCreate(key, {350, 200}));
        const auto& node = stack->graph().nodes.back();
        const auto id = QString::fromStdString(node.id);
        QCOMPARE(node.params["_plugin"]["id"], model::Json("example.audio"));
        QCOMPARE(node.params["_plugin"]["node"], model::Json("gain"));
        QCOMPARE(node.params["_plugin"]["version"], model::Json("1.2.3"));
        QCOMPARE(node.params["_plugin"]["schema_version"], model::Json(1));
        auto* field = editor.properties()->findChild<QLineEdit*>("field_values/gain");
        QVERIFY(field);
        field->setText("-6");
        QCOMPARE(stack->graph().nodes.back().params["values"]["gain"], model::Json(-6.0));
        QVERIFY(editor.connectPorts({"start", "data_out", true, false, 0}, {id, "data_in", false, false, 0}));
        const auto snapshot = stack->graph().toJson();
        const auto depth = stack->undoCount();
        const auto stale = QJsonDocument::fromJson(QByteArray::fromStdString(snapshot["nodes"].back()["params"].dump())).toVariant().toMap();
        editor.setPluginCatalog({});
        QVERIFY(editor.library()->visibleEntryKeys().isEmpty());
        QVERIFY(!editor.properties()->findChild<QLineEdit*>("field_values/gain"));
        QVERIFY(!editor.library()->requestCreate(key, {}));
        QVERIFY(!editor.createNode("plugin", stale, {}));
        QVERIFY(!editor.connectPorts({id, "data_out", true, false, 0}, {"output", "data_in", false, false, 0}));
        QVERIFY(editor.taskValidationErrors().join(' ').contains(QStringLiteral("插件目录")));
        QCOMPARE(stack->graph().toJson(), snapshot);
        QCOMPARE(stack->undoCount(), depth);
        QCOMPARE(model::PipelineGraph::fromJson(snapshot).toJson(), snapshot);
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
    void wasmQueueReportsMissingAdapterWithoutChangingGraph() {
        if (qEnvironmentVariable("PLUGIN_CATALOG_REAL_ON") != "1") QSKIP("Requires the compiled SDK fixture");
        const auto root = qEnvironmentVariable("FFMPEGPP_PLUGIN_TEST_ROOT");
        QFile file(QDir(root).filePath("registry.json"));
        QVERIFY(file.open(QIODevice::ReadOnly));
        const auto registry = model::Json::parse(file.readAll().toStdString());
        const auto manifest = registry.at("plugins")[0].at("version").at("manifest");
        auto definition = plugins::detail::node(manifest.at("Node_info")[0]);
        const auto version = manifest.at("Basic_info").at("Version");
        definition["version"] = definition["plugin_version"] = version;
        model::Json values = model::Json::object();
        for (const auto& field : definition.at("fields")) values[field.at("key").get<std::string>()] = field.at("default");
        const model::Json envelope{{"_plugin", {{"id", manifest.at("id")}, {"node", definition.at("id")},
            {"version", version}, {"schema_version", 1}, {"snapshot", definition}}}, {"values", values}};
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", model::PipelineStepType::start, model::Json{{"file_media_type", "audio"}});
        graph.nodes.emplace_back("wasm", model::PipelineStepType::plugin, envelope);
        graph.nodes.emplace_back("sink", model::PipelineStepType::output);
        graph.connections = {{"a", "source", "wasm"}, {"b", "wasm", "sink"}};
        QSettings().setValue("plugins/root", root);
        QVERIFY(app::setPluginsEnabledPreference(true));
        const auto before = graph.toJson();
        const auto result = app::compileTaskGraph(graph, QDir(root).filePath("input.wav"), {});
        QVERIFY(!result.ok());
        QVERIFY2(result.errors.join(' ').contains("WASM"), qPrintable(result.errors.join(' ')));
        QVERIFY(result.errors.join(' ').contains(QStringLiteral("编辑和保存")));
        QCOMPARE(graph.toJson(), before);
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
        w.navigateTo(2);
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
        // Undo to the clean baseline must preserve the saved recovery fixture.
        QVERIFY(!e->persistence()->autosavePending());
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
        auto* editorWindow = w.editorWindow();
        editorWindow->resize(1200, 800);
        QVERIFY(showEditor(w));
        auto* e = w.editor();
        QVERIFY(e->createNode("audioVolume", {{"volume_db", -3}}, QPointF(350, 300)));
        auto* properties = editorWindow->findChild<QAction*>("editor_action_toggle_properties");
        QVERIFY(properties);
        if (!properties->isChecked()) properties->trigger();
        QTRY_VERIFY(e->properties()->isVisible());
        editorWindow->statusBar()->clearMessage();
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
        editorWindow->statusBar()->clearMessage();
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
        auto* remove = w.editorWindow()->findChild<QAction*>("editor_action_delete");
        QVERIFY(remove && remove->isEnabled());
        remove->trigger();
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
