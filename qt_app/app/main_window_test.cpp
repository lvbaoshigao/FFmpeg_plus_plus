#include "json_qdebug.h"
#include "main_window.h"
#include "editor_window.h"
#include "canvas_view.h"
#include "icons.h"
#include "editor_workspace.h"
#include "quick_mode.h"
#include "project_media.h"
#include "maintenance_settings.h"
#include "workbench_pages.h"
#include <QDialog>
#include <QPlainTextEdit>
#include <QScrollBar>
#include "theme.h"
#include <QComboBox>
#include <QScrollArea>
#include <QScopeGuard>
#include <QToolBar>
#include "task_queue.h"
#include <QApplication>
#include <QLineEdit>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QTabWidget>
#include <QMessageBox>
#include <QPushButton>
#include <QTimer>

#include <QAction>
#include <QDockWidget>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QLabel>
#include <QListWidget>
#include <QSignalSpy>
#include <QPointer>
#include <QStatusBar>
#include <QTemporaryDir>
#include <QStackedWidget>
#include <QSettings>
#include <QStandardPaths>
#include <QtTest>

class MainWindowTest final : public QObject {
    Q_OBJECT
    QTemporaryDir settingsDirectory_;
private slots:
    void initTestCase() {
        QVERIFY(settingsDirectory_.isValid());
        ffmpegpp::theme::applyDark(*qApp);
        QCoreApplication::setOrganizationName(QStringLiteral("ffmpegpp-main-window-tests"));
        QStandardPaths::setTestModeEnabled(true);
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat,QSettings::UserScope,settingsDirectory_.path());
        QSettings::setPath(QSettings::IniFormat,QSettings::SystemScope,settingsDirectory_.filePath("system"));
    }
    void init() { QSettings settings; settings.clear(); settings.sync(); QCOMPARE(settings.status(),QSettings::NoError); }
    void startsOnProjectWorkbenchWithIndependentMenus() {
        ffmpegpp::app::MainWindow window;
        window.show();
        QCoreApplication::processEvents();
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation"));
        auto* editorWindow = window.editorWindow();
        QVERIFY(router && navigation && editorWindow);
        QCOMPARE(router->currentIndex(), 0);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 项目"));
        QCOMPARE(navigation->count(), 5);
        QVERIFY(navigation->currentItem());
        QCOMPARE(navigation->currentItem()->data(Qt::UserRole).toInt(), 0);
        QCOMPARE(navigation->currentItem()->text(), QStringLiteral("项目"));
        QVERIFY(window.menuBar()->isVisible());
        QCOMPARE(window.menuBar()->actions().size(), 4);
        for (const auto* name : {"shell_menu_file", "shell_menu_edit", "shell_menu_view", "shell_menu_help"}) {
            auto* menu = window.menuBar()->findChild<QMenu*>(name);
            QVERIFY(menu && window.menuBar()->actions().contains(menu->menuAction()));
            QVERIFY(!menu->actions().isEmpty());
        }
        QVERIFY(editorWindow->isWindow());
        QVERIFY(!editorWindow->isVisible());
        QVERIFY(!window.windowIcon().isNull());
        auto* mark = window.findChild<QLabel*>(QStringLiteral("brand_mark"));
        QVERIFY(mark);
        QCOMPARE(mark->size(), QSize(36, 36));
        QVERIFY(!ffmpegpp::theme::appIcon().pixmap(30, 30).isNull());
        QVERIFY(window.findChild<QLabel*>(QStringLiteral("navigation_section_label")));
        auto* fileMenu = editorWindow->findChild<QMenu*>(QStringLiteral("menu_file"));
        auto* editMenu = editorWindow->findChild<QMenu*>(QStringLiteral("menu_edit"));
        auto* viewMenu = editorWindow->findChild<QMenu*>(QStringLiteral("menu_view"));
        QVERIFY(fileMenu && editMenu && viewMenu);
        QVERIFY(!fileMenu->actions().isEmpty());
        auto* validate = editorWindow->findChild<QAction*>(QStringLiteral("editor_action_validate_graph"));
        QVERIFY(validate && editMenu->actions().contains(validate));
        QVERIFY(!viewMenu->actions().isEmpty());
        QVERIFY(!editorWindow->findChild<QAction*>(QStringLiteral("editor_action_save"))->shortcut().isEmpty());
        QVERIFY(!editorWindow->findChild<QAction*>(QStringLiteral("editor_action_undo"))->shortcut().isEmpty());
        QVERIFY(!editorWindow->findChild<QAction*>(QStringLiteral("editor_action_selectAll"))->shortcut().isEmpty());
        QVERIFY(!window.findChild<QDockWidget*>(QStringLiteral("properties_dock"))->isVisible());
        QVERIFY(!window.findChild<QDockWidget*>(QStringLiteral("node_library_dock"))->isVisible());
    }

    void configurationTemplatesTrackTabChanges() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(2);
        auto* title = window.findChild<QLineEdit*>("configuration_template_name");
        auto* save = window.findChild<QPushButton*>("configuration_template_save");
        auto* apply = window.findChild<QPushButton*>("configuration_template_apply");
        QVERIFY(title && save && apply);
        auto* primary = window.editor();
        const auto original = primary->commands()->graph().toJson();
        auto* secondary = window.editorWindow()->createDocumentTab();
        QVERIFY(secondary->createNode("audioVolume", {}, QPointF(310, 210)));
        title->setText("Secondary template");
        save->click();
        QVERIFY(apply->isEnabled());
        QVERIFY(secondary->commands()->undo());
        apply->click();
        QCOMPARE(secondary->commands()->graph().nodes.size(), size_t(3));
        QVERIFY(primary->commands()->graph().toJson() == original);
        window.editorWindow()->activateEditor(primary);
        apply->click();
        QCOMPARE(primary->commands()->graph().nodes.size(), size_t(3));
    }

    void reducedMotionAppliesBeforeVisitingSettings() {
        QSettings().setValue("ui/reducedMotion", true);
        qApp->setProperty("ffmpegppReducedMotion", false);
        ffmpegpp::app::MainWindow window;
        QVERIFY(!window.findChild<QWidget*>("settings_page"));
        QVERIFY(qApp->property("ffmpegppReducedMotion").toBool());
        QVERIFY(!QApplication::isEffectEnabled(Qt::UI_AnimateMenu));
    }

    void primaryIconUsesLightForeground() {
        using namespace ffmpegpp::theme;
        apply(*qApp, Mode::light);
        const auto restore = qScopeGuard([] { ffmpegpp::theme::applyDark(*qApp); });
        ffmpegpp::app::MainWindow window;
        window.navigateTo(2);
        auto* open = window.findChild<QPushButton*>("configuration_open");
        QVERIFY(open);
        const auto image = open->icon().pixmap(24, 24).toImage();
        bool hasInk = false;
        for (int y = 0; y < image.height(); ++y) {
            for (int x = 0; x < image.width(); ++x) {
                const auto color = image.pixelColor(x, y);
                if (color.alpha() < 220) continue;
                hasInk = true;
                QVERIFY(color.lightness() > 200);
            }
        }
        QVERIFY(hasInk);
    }

    void compactNavigationCentersLogo() {
        ffmpegpp::app::MainWindow window;
        window.resize(800, 740);
        window.show();
        QCoreApplication::processEvents();
        auto* pane = window.findChild<QWidget*>("navigation_pane");
        auto* mark = window.findChild<QLabel*>("brand_mark");
        QVERIFY(pane && mark && mark->isVisible());
        QVERIFY(mark->visibleRegion().contains(mark->rect()));
        const int center = mark->mapTo(pane, mark->rect().center()).x();
        QVERIFY(qAbs(center - pane->rect().center().x()) <= 1);
    }

    void editorWindowSupportsMultipleDocumentTabsAndTabContextMenu() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        QCoreApplication::processEvents();
        auto* editorWindow = window.editorWindow();
        QVERIFY(editorWindow && editorWindow->isVisible());
        auto* tabs = editorWindow->tabs();
        QVERIFY(tabs);
        QCOMPARE(tabs->count(), 1);
        auto* primary = window.editor();
        QVERIFY(primary);
        QCOMPARE(tabs->widget(0), primary);

        auto* file = editorWindow->findChild<QMenu*>(QStringLiteral("menu_file"));
        auto* createTab = editorWindow->findChild<QAction*>(QStringLiteral("editor_action_new_tab"));
        auto* toolbar = editorWindow->findChild<QToolBar*>(QStringLiteral("main_toolbar"));
        QVERIFY(file && createTab && toolbar);
        QVERIFY(file->actions().contains(createTab));
        QCOMPARE(toolbar->window(), static_cast<QWidget*>(editorWindow));
        QVERIFY(!window.menuBar()->actions().contains(file->menuAction()));

        const auto primaryGraph = primary->commands()->graph().toJson();
        createTab->trigger();
        QCOMPARE(tabs->count(), 2);
        auto* secondary = window.editor();
        QVERIFY(secondary && secondary != primary);
        QCOMPARE(secondary->runtimeBackend().get(), primary->runtimeBackend().get());
        QVERIFY(secondary->createNode(QStringLiteral("audioVolume"), {}, QPointF(320, 260)));
        QVERIFY(secondary->dirty());
        QVERIFY(primary->commands()->graph().toJson() == primaryGraph);

        createTab->trigger();
        QCOMPARE(tabs->count(), 3);
        tabs->setCurrentIndex(1);
        QCOMPARE(window.editor(), secondary);
        auto* tabMenu = editorWindow->createTabContextMenu(1);
        QVERIFY(tabMenu);
        QVERIFY(tabMenu->findChild<QAction*>(QStringLiteral("editor_action_tab_new")));
        auto* close = tabMenu->findChild<QAction*>(QStringLiteral("editor_action_tab_close"));
        auto* closeOthers = tabMenu->findChild<QAction*>(QStringLiteral("editor_action_tab_close_others"));
        auto* closeRight = tabMenu->findChild<QAction*>(QStringLiteral("editor_action_tab_close_right"));
        QVERIFY(close && closeOthers && closeRight);
        QVERIFY(close->isEnabled());
        QVERIFY(closeOthers->isEnabled());
        QVERIFY(closeRight->isEnabled());
        delete tabMenu;

        auto* pinnedMenu = editorWindow->createTabContextMenu(0);
        QVERIFY(pinnedMenu);
        auto* closePinned = pinnedMenu->findChild<QAction*>(QStringLiteral("editor_action_tab_close"));
        QVERIFY(closePinned);
        QVERIFY(!closePinned->isEnabled());
        delete pinnedMenu;

        tabs->setCurrentIndex(0);
        QCOMPARE(window.editor(), primary);
    }

    void editorMenusActOnActiveDocument() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* editor = window.editorWindow();
        auto* primary = window.editor();
        const auto original = primary->commands()->graph().toJson();
        auto* secondary = editor->createDocumentTab();
        auto* file = editor->findChild<QMenu*>("menu_file");
        auto* layout = editor->findChild<QMenu*>("editor_layout_menu");
        auto* plugins = editor->findChild<QMenu*>("menu_plugins");
        auto* view = editor->findChild<QMenu*>("menu_view");
        QVERIFY(file && layout && plugins && view);
        for (const auto* name : {"editor_action_bind_source", "editor_action_new_container"}) {
            auto* action = editor->findChild<QAction*>(name);
            QVERIFY(action && file->actions().contains(action) && action->isEnabled());
        }
        auto* selectRoot = editor->findChild<QAction*>("editor_action_choose_plugin_root");
        QVERIFY(selectRoot && plugins->actions().contains(selectRoot) && selectRoot->isEnabled());
        auto* reset = editor->findChild<QAction*>("editor_action_zoom_100");
        QVERIFY(reset && view->actions().contains(reset));
        secondary->canvas()->setZoom(0.75);
        reset->trigger();
        QCOMPARE(secondary->canvas()->zoom(), 1.0);
        auto* align = layout->findChild<QAction*>("editor_action_align_left");
        QVERIFY(align);
        secondary->commands()->selectAll();
        align->trigger();
        const auto& nodes = secondary->commands()->graph().nodes;
        QCOMPARE(nodes.front().x, nodes.back().x);
        QVERIFY(secondary->dirty());
        QVERIFY(primary->commands()->graph().toJson() == original && !primary->dirty());
        auto* undo = editor->findChild<QAction*>("editor_action_undo");
        QVERIFY(undo && undo->isEnabled());
        undo->trigger();
        QVERIFY(!secondary->dirty());
        QVERIFY(!window.menuBar()->actions().contains(view->menuAction()));
    }

    void undoImportRestoresDocumentDescription() {
        using namespace ffmpegpp;
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const auto file = dir.filePath("original.json");
        app::MainWindow window;
        auto* editor = window.editor();
        auto* commands = editor->commands();
        QVERIFY(editor->persistence()->saveJson(file, commands->graph(), "original"));
        QVERIFY(editor->openDocument(file));
        persistence::ImportReport report;
        report.success = true;
        report.mode = 1;
        report.description = "imported";
        report.graph = commands->graph().deepCopy();
        report.graph->nodes.back().params["format"] = "mkv";
        QVERIFY(editor->applyImport(report));
        QVERIFY(editor->dirty());
        QCOMPARE(editor->persistence()->description(), std::string("imported"));
        QVERIFY(commands->undo());
        QCOMPARE(editor->persistence()->description(), std::string("original"));
        QVERIFY(!editor->dirty());
        QVERIFY(commands->redo());
        QCOMPARE(editor->persistence()->description(), std::string("imported"));
        QVERIFY(commands->undo());
        report.graph = commands->graph().deepCopy();
        QVERIFY(editor->applyImport(report)); // Only the description differs.
        QVERIFY(editor->dirty());
        QVERIFY(commands->undo());
        QSignalSpy finished(editor, &app::EditorWorkspace::operationFinished);
        editor->saveDocument(file);
        QTRY_COMPARE_WITH_TIMEOUT(finished.count(), 1, 10000);
        QVERIFY(finished.first().first().toBool());
        const auto reloaded = editor->persistence()->loadJson(file);
        QVERIFY(reloaded);
        QCOMPARE(reloaded->description, std::string("original"));
    }

    void sourceBindingTargetsCurrentDocument() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* primary = window.editor();
        auto* secondary = window.editorWindow()->createDocumentTab();
        auto* button = window.findChild<QPushButton*>("editor_bind_source");
        QVERIFY(button && button->isEnabled());
        QTemporaryDir files;
        QVERIFY(files.isValid());
        QFile file(files.filePath("selected.wav"));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.close();
        QTimer::singleShot(0, &window, [&file] {
            if (auto* picker = qobject_cast<QFileDialog*>(QApplication::activeModalWidget())) {
                picker->selectFile(file.fileName());
                static_cast<QDialog*>(picker)->accept();
                if (picker->isVisible()) picker->reject();
            }
        });
        button->click();
        QCOMPARE(secondary->sourcePath(), file.fileName());
        QVERIFY(primary->sourcePath().isEmpty());
        QVERIFY(!primary->dirty());
    }

    void dockPopupOnlyControlsActiveLibrary() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* editor = window.editorWindow();
        auto* secondary = editor->createDocumentTab();
        auto* library = editor->findChild<QAction*>("editor_action_toggle_node_library");
        auto* activeDock = editor->findChild<QDockWidget*>("node_library_dock");
        auto* otherDock = editor->findChild<QDockWidget*>("node_library_dock_document_1");
        QVERIFY(library && activeDock && otherDock);
        const std::unique_ptr<QMenu> popup(editor->createPopupMenu());
        QVERIFY(popup && popup->actions().contains(library));
        QVERIFY(!popup->actions().contains(otherDock->toggleViewAction()));
        library->trigger();
        QVERIFY(activeDock->isVisible() && !otherDock->isVisible());
        QCOMPARE(window.editor(), secondary);
    }

    void editorToolbarAndTabMenuFollowActiveDocument() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* editor = window.editorWindow();
        auto* primary = window.editor();
        auto* secondary = editor->createDocumentTab();
        for (auto* current : {secondary, primary}) {
            editor->activateEditor(current);
            for (const auto* key : {"undo", "redo", "fit", "probeMode", "toggle_properties"}) {
                auto* action = editor->findChild<QAction*>(QStringLiteral("editor_action_") + key);
                QVERIFY2(action && !action->icon().isNull(), key);
            }
        }
        auto* menu = editor->createTabContextMenu(1);
        auto* closeOthers = menu->findChild<QAction*>("editor_action_tab_close_others");
        QVERIFY(closeOthers && !closeOthers->isEnabled()); // Only the pinned tab remains to its left.
    }

    void editorStatusFollowsActiveDocumentAndZoom() {
        using namespace ffmpegpp::app;
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        MainWindow window;
        window.show();
        window.navigateTo(4);
        QCoreApplication::processEvents();
        auto* editorWindow = window.editorWindow();
        auto* primary = window.editor();
        auto* document = window.findChild<QLabel*>("editor_document");
        auto* identity = window.findChild<QLabel*>("document_status");
        auto* summary = window.findChild<QLabel*>("editor_graph_summary");
        auto* zoom = window.findChild<QLabel*>("zoom_status");
        auto* toolbarZoom = editorWindow->findChild<QLabel*>("editor_zoom_value");
        auto* enlarge = editorWindow->findChild<QAction*>("editor_action_zoom_in");
        auto* fit = editorWindow->findChild<QAction*>("editor_action_fit");
        QVERIFY(primary && document && identity && summary && zoom && toolbarZoom && enlarge && fit);
        const auto checkZoom = [&](int percent) {
            const auto text = QStringLiteral("%1%").arg(percent);
            QCOMPARE(toolbarZoom->text(), text);
            QCOMPARE(zoom->text(), text);
        };
        primary->canvas()->setZoom(0.75);
        checkZoom(75);
        auto* secondary = editorWindow->createDocumentTab();
        QCOMPARE(window.editor(), secondary);
        secondary->canvas()->setZoom(1.25);
        checkZoom(125);
        enlarge->trigger();
        checkZoom(144);
        fit->trigger();
        checkZoom(qRound(secondary->canvas()->zoom() * 100));
        secondary->canvas()->setZoom(1.25);
        QVERIFY(secondary->createNode("audioVolume", {}, QPointF(320, 260)));
        QVERIFY(document->text().contains(QStringLiteral("未保存")));
        QVERIFY(identity->text().contains(QLatin1Char('*')));
        QVERIFY(summary->text().contains(QStringLiteral("3 个节点")));
        const auto path = dir.filePath(QStringLiteral("secondary.json"));
        QSignalSpy saved(secondary, &EditorWorkspace::operationFinished);
        secondary->saveDocument(path);
        QVERIFY(document->text().contains(QStringLiteral("正在处理文件")));
        QTRY_COMPARE_WITH_TIMEOUT(saved.count(), 1, 10000);
        QVERIFY(saved.first().first().toBool());
        window.statusBar()->clearMessage();
        const auto checkSecondary = [&] {
            QCOMPARE(document->text(), QStringLiteral("secondary.json"));
            QCOMPARE(document->toolTip(), path);
            QCOMPARE(identity->text(), QStringLiteral("secondary.json"));
            QCOMPARE(identity->toolTip(), path);
            QVERIFY(editorWindow->windowTitle().contains(QStringLiteral("secondary.json")));
            QVERIFY(summary->text().contains(QStringLiteral("3 个节点")));
            checkZoom(125);
        };
        checkSecondary();
        primary->canvas()->setZoom(0.65);
        QVERIFY(primary->createNode("audioVolume", {}, QPointF(350, 300)));
        QVERIFY(primary->createNode("audioVolume", {}, QPointF(450, 300)));
        checkSecondary();
        const auto checkPrimary = [&] {
            QCOMPARE(window.editor(), primary);
            QVERIFY(document->text().contains(QStringLiteral("未命名图文档")));
            QVERIFY(document->text().contains(QStringLiteral("未保存")));
            QVERIFY(identity->text().contains(QLatin1Char('*')));
            QVERIFY(identity->toolTip().isEmpty());
            QVERIFY(summary->text().contains(QStringLiteral("4 个节点")));
            checkZoom(65);
        };
        editorWindow->tabs()->setCurrentWidget(primary);
        checkPrimary();
        editorWindow->tabs()->setCurrentWidget(secondary);
        checkSecondary();
        QPointer<EditorWorkspace> closing = secondary;
        auto* menu = editorWindow->createTabContextMenu(editorWindow->tabs()->currentIndex());
        QVERIFY(menu);
        auto* close = menu->findChild<QAction*>("editor_action_tab_close");
        QVERIFY(close && close->isEnabled());
        close->trigger();
        QVERIFY(closing.isNull());
        checkPrimary();
    }

    void aiMenuCreatesAndDismissesChatPerDocument() {
        using namespace ffmpegpp::app;
        MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* editorWindow = window.editorWindow();
        auto* primary = window.editor();
        auto* view = editorWindow->findChild<QMenu*>("menu_view");
        auto* action = editorWindow->findChild<QAction*>("editor_action_toggle_ai_chat");
        auto* dock = editorWindow->findChild<QDockWidget*>("ai_chat_dock");
        auto* stack = editorWindow->findChild<QStackedWidget*>("editor_ai_chat_pages");
        QVERIFY(view && action && dock && stack);
        QVERIFY(view->actions().contains(action));
        QVERIFY(action->isEnabled() && !action->isChecked());
        QCOMPARE(stack->count(), 0);
        QSignalSpy requested(editorWindow, &EditorWindow::aiChatRequested);
        action->trigger();
        QCOMPARE(requested.count(), 1);
        QVERIFY(dock->isVisible() && action->isChecked());
        auto* panel = stack->currentWidget();
        QVERIFY(panel);
        auto* input = panel->findChild<QPlainTextEdit*>("ai_chat_input");
        auto* send = panel->findChild<QPushButton*>("ai_chat_send");
        QVERIFY(input && send);
        input->setPlainText(QStringLiteral("primary draft"));
        auto* secondary = editorWindow->createDocumentTab();
        QVERIFY(dock->isHidden() && action->isEnabled() && !action->isChecked());
        action->trigger();
        QCOMPARE(requested.count(), 2);
        QCOMPARE(stack->count(), 2);
        QPointer<QWidget> secondPanel = stack->currentWidget();
        QVERIFY(secondPanel && secondPanel != panel);
        auto* secondInput = secondPanel->findChild<QPlainTextEdit*>("ai_chat_input");
        QVERIFY(secondInput && secondInput->toPlainText().isEmpty());
        secondInput->setPlainText(QStringLiteral("secondary draft"));
        editorWindow->activateEditor(primary);
        QCOMPARE(stack->currentWidget(), panel);
        QVERIFY(action->isChecked() && dock->isVisible());
        for (const bool viaMenu : {false, true}) {
            // Dismiss before the asynchronous provider lookup returns to the GUI thread.
            send->click();
            QVERIFY(panel->property("ai_chat_busy").toBool());
            if (viaMenu) action->trigger();
            else QVERIFY(dock->close());
            QVERIFY(dock->isHidden() && !action->isChecked());
            QVERIFY(!panel->property("ai_chat_busy").toBool());
            action->trigger();
            QVERIFY(action->isChecked() && dock->isVisible());
            QCOMPARE(stack->currentWidget(), panel);
            QCOMPARE(input->toPlainText(), QStringLiteral("primary draft"));
            QCOMPARE(requested.count(), 2);
        }
        action->trigger();
        editorWindow->activateEditor(secondary);
        QVERIFY(action->isChecked() && dock->isVisible());
        QCOMPARE(stack->currentWidget(), secondPanel.data());
        QCOMPARE(secondInput->toPlainText(), QStringLiteral("secondary draft"));
        auto* menu = editorWindow->createTabContextMenu(editorWindow->tabs()->currentIndex());
        QVERIFY(menu);
        auto* close = menu->findChild<QAction*>("editor_action_tab_close");
        QVERIFY(close && close->isEnabled());
        close->trigger();
        QVERIFY(secondPanel.isNull());
        QCOMPARE(stack->count(), 1);
        QCOMPARE(window.editor(), primary);
        QVERIFY(!action->isChecked() && dock->isHidden());
    }

    void clickingProjectsFromEditorOpensMediaList() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        QCoreApplication::processEvents();
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation"));
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        QVERIFY(navigation && router);
        QCOMPARE(router->currentIndex(), 4);
        QVERIFY(window.editorWindow()->isVisible());
        const auto matches = navigation->model()->match(navigation->model()->index(0, 0), Qt::UserRole, 0, 1, Qt::MatchExactly);
        QCOMPARE(matches.size(), 1);
        auto* projects = navigation->item(matches.first().row());
        QTest::mouseClick(navigation->viewport(), Qt::LeftButton, Qt::NoModifier, navigation->visualItemRect(projects).center());
        QCOMPARE(router->currentIndex(), 0);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 项目"));
    }

    void navigationAndShortcutsFollowRouteIds() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.activateWindow();
        QCoreApplication::processEvents();
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        auto* navigation = window.findChild<QListWidget*>("main_navigation");
        QVERIFY(router && navigation);
        QVERIFY(window.menuBar()->findChild<QMenu*>("shell_menu_view"));
        auto* editorWindow = window.editorWindow();
        QVERIFY(editorWindow && editorWindow->findChild<QMenu*>("menu_file"));
        QVERIFY(editorWindow->findChild<QMenu*>("menu_edit"));
        window.setPluginsEnabled(true);
        QCOMPARE(navigation->count(), 6);
        for (const int route : {1, 2, 6, 0, 4, 5}) {
            window.navigateTo(route);
            QCOMPARE(router->currentIndex(), route);
            QVERIFY(navigation->currentItem());
            QCOMPARE(navigation->currentItem()->data(Qt::UserRole).toInt(), route);
            QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - ") + navigation->currentItem()->text());
        }
        QVERIFY(editorWindow->isVisible());
        window.setPluginsEnabled(false);
        editorWindow->hide();
        window.activateWindow();
        const QList<int> destinations{0, 1, 2, 3, 4, 6};
        for (int key = 0; key < destinations.size(); ++key) {
            navigation->setFocus();
            QTest::keyClick(navigation, static_cast<Qt::Key>(Qt::Key_1 + key), Qt::ControlModifier);
            if (destinations.at(key) == 3) {
                // Ctrl+4 opens the separate settings window; the main router
                // keeps the previous page and the navigation selection.
                auto* settingsWindow = window.findChild<QWidget*>(QStringLiteral("settings_window"));
                QVERIFY(settingsWindow && settingsWindow->isVisible());
                QCOMPARE(router->currentIndex(), 2);
                QCOMPARE(navigation->currentItem()->data(Qt::UserRole).toInt(), 2);
                continue;
            }
            QCOMPARE(router->currentIndex(), destinations.at(key));
            QCOMPARE(navigation->currentItem()->data(Qt::UserRole).toInt(), destinations.at(key));
            QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - ") + navigation->currentItem()->text());
        }
    }

    void queueUsesActiveDocumentAcrossTabChanges() {
        using namespace ffmpegpp::app;
        using namespace ffmpegpp::model;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        MainWindow window;
        window.show();
        auto* primary = window.editor();
        auto* secondary = window.editorWindow()->createDocumentTab();
        window.navigateTo(1);
        auto* enqueue = window.findChild<QPushButton*>("task_queue_enqueue");
        auto* queue = window.findChild<TaskQueue*>();
        QVERIFY(enqueue && queue && queue->tasks().isEmpty());
        const auto cleanup = qScopeGuard([queue] {
            const auto tasks = queue->tasks();
            for (const auto& task : tasks) queue->removeTask(task.id);
        });

        // Load bound graphs directly so admission does not require a media probe.
        for (auto* editor : {primary, secondary}) {
            QFile source(files.filePath(editor == primary ? "first.wav" : "second.wav"));
            QVERIFY(source.open(QIODevice::WriteOnly));
            source.close();
            auto sequence = emptyQuickSequence(MediaType::audio);
            sequence.source.params["source_path"] = source.fileName().toStdString();
            const auto step = createQuickConfigNode(PipelineStepType::audioVolume, MediaType::audio);
            QVERIFY(step.has_value());
            sequence.steps.push_back({*step, true});
            const auto result = graphFromQuickSequence(sequence);
            QVERIFY2(result, qPrintable(result.errors.join(QLatin1Char(' '))));
            editor->commands()->setGraph(*result.graph);
            QCOMPARE(enqueue->isEnabled(), editor == secondary);
        }
        for (auto* editor : {secondary, primary, secondary}) {
            window.editorWindow()->activateEditor(editor);
            QVERIFY(enqueue->isEnabled());
            const auto count = queue->tasks().size();
            enqueue->click();
            QCOMPARE(queue->tasks().size(), count + 1);
            const auto& plan = queue->tasks().last().plan;
            QCOMPARE(plan.inputPath, editor->sourcePath());
            QVERIFY(plan.sourceGraph == editor->commands()->graph().toJson());
        }
    }

    void projectQuickModeAdmission_data() {
        QTest::addColumn<bool>("removeBeforeSave");
        QTest::addColumn<bool>("persistentQuick");
        QTest::newRow("queue-saved-plan") << false << false;
        QTest::newRow("removed-media") << true << false;
        QTest::newRow("persistent-quick-with-other-tab") << false << true;
    }

    void projectQuickModeAdmission() {
        using namespace ffmpegpp::app;
        QFETCH(bool, removeBeforeSave);
        QFETCH(bool, persistentQuick);
        if (persistentQuick) QVERIFY(setQuickModeEnabled(true));
        // Resume a probed project item. Admission must not start a worker or
        // depend on an installed FFmpeg binary in standalone shell builds.
        QTemporaryDir files;
        QVERIFY(files.isValid());
        QFile source(files.filePath(QStringLiteral("录音 %1.wav")));
        QVERIFY(source.open(QIODevice::WriteOnly));
        const auto pcm = QByteArray::fromHex("524946462600000057415645666d74201000000001000100401f0000803e00000200100064617461020000000000");
        QCOMPARE(source.write(pcm), pcm.size());
        source.close();
        const QFileInfo file(source);
        const ffmpegpp::model::Json item{{"id", "shell-media"}, {"path", file.canonicalFilePath().toStdString()},
            {"state", "ready"}, {"metadata", {{"media_type", "audio"}}}, {"size", file.size()},
            {"modified", file.lastModified().toMSecsSinceEpoch()}};
        const ffmpegpp::model::Json project{{"version", 1}, {"items", {item}}};
        QSettings settings;
        settings.setValue(project_media::itemsKey, QByteArray::fromStdString(project.dump()));
        MainWindow window;
        window.show();
        auto* primary = window.editor();
        if (persistentQuick) {
            auto* secondary = window.editorWindow()->createDocumentTab();
            QCOMPARE(window.editor(), secondary);
        }
        window.navigateTo(0);
        QCoreApplication::processEvents();
        auto* queue = window.findChild<TaskQueue*>();
        auto* list = window.findChild<QListWidget*>("project_media_list");
        auto* quick = window.findChild<QPushButton*>("project_media_quick_config");
        auto* scroll = window.findChild<QScrollArea*>("project_media_scroll");
        auto* modes = window.findChild<QStackedWidget*>("editing_modes");
        auto* toolbar = window.findChild<QToolBar*>("main_toolbar");
        auto* plain = window.findChild<QPushButton*>("editor_enqueue_graph");
        auto* action = window.findChild<QAction*>("action_enqueue_graph");
        QVERIFY(queue && list && quick && scroll && modes && toolbar && plain && action);
        QVERIFY(queue->tasks().isEmpty());
        const auto cleanup = qScopeGuard([queue] {
            const auto tasks = queue->tasks();
            for (const auto& task : tasks) queue->removeTask(task.id);
        });
        QCOMPARE(list->count(), 1);
        list->setCurrentRow(0);
        QVERIFY(quick->isEnabled());
        scroll->ensureWidgetVisible(quick);
        QTest::mouseClick(quick, Qt::LeftButton);
        QCOMPARE(primary->mediaId(), QStringLiteral("shell-media"));
        QCOMPARE(modes->currentIndex(), 1);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 快速模式"));
        QVERIFY(!toolbar->isVisible());
        QCOMPARE(quickModeEnabled(), persistentQuick); // the project entry preserves the preference
        auto* page = window.findChild<QScrollArea*>("quick_mode_page");
        auto* choices = window.findChild<QComboBox*>("quick_mode_available_steps");
        auto* add = window.findChild<QPushButton*>("quick_mode_add");
        auto* next = window.findChild<QPushButton*>("quick_mode_next");
        auto* submit = window.findChild<QPushButton*>("quick_mode_apply_enqueue");
        auto* nodes = window.findChild<QPushButton*>("quick_mode_open_nodes");
        auto* status = window.findChild<QLabel*>("quick_mode_status");
        QVERIFY(page && choices && add && next && submit && nodes && status);
        const auto click = [page](QPushButton* button) {
            // Applying a draft reflows the parameter pane and the action grid.
            QCoreApplication::processEvents();
            page->ensureWidgetVisible(button);
            if (!button->isEnabled() || !button->visibleRegion().contains(button->rect().center())) return false;
            QTest::mouseClick(button, Qt::LeftButton);
            return true;
        };
        choices->setCurrentIndex(choices->findData(static_cast<int>(ffmpegpp::model::PipelineStepType::audioVolume)));
        QVERIFY(choices->currentIndex() >= 0);
        QVERIFY(click(add));
        auto* draftName = window.findChild<QLineEdit*>("quick_mode_name");
        QVERIFY(draftName);
        draftName->selectAll();
        QTest::keyClicks(draftName, "Speech");
        QVERIFY(page->property("quickModeDraftDirty").toBool());
        QVERIFY(!plain->isVisible() && !action->isEnabled());
        action->trigger();
        QVERIFY(queue->tasks().isEmpty());
        QVERIFY(!submit->isEnabled());
        QVERIFY(click(next));
        QCOMPARE(page->property("quickModeStage").toInt(), 2);
        if (removeBeforeSave) settings.remove(project_media::itemsKey);
        QVERIFY(click(submit));
        submit->click();
        QCoreApplication::processEvents();
        QVERIFY(!queue->isScheduling());
        QCOMPARE(queue->activeCount(), 0);
        const auto snapshot = settings.value("project/mediaGraphs/shell-media").toByteArray();
        if (removeBeforeSave) {
            QVERIFY(status->text().contains(QStringLiteral("保存失败")));
            QVERIFY(queue->tasks().isEmpty());
            QVERIFY(snapshot.isEmpty());
            QVERIFY(primary->dirty());
        } else {
            QVERIFY2(queue->tasks().size() == 1, qPrintable(status->text()));
            const auto& task = queue->tasks().first();
            QCOMPARE(task.status, TaskStatus::pending);
            QCOMPARE(task.plan.inputPath, file.canonicalFilePath());
            QCOMPARE(task.plan.steps.size(), 1);
            QVERIFY(!QFileInfo::exists(task.plan.outputPath));
            QVERIFY(!primary->dirty());
            QVERIFY(!snapshot.isEmpty());
            QVERIFY(task.plan.sourceGraph == ffmpegpp::model::Json::parse(snapshot.toStdString()));
            QVERIFY(task.plan.sourceGraph == primary->commands()->graph().toJson());
        }
        QVERIFY(click(nodes));
        QCOMPARE(window.editor(), primary);
        QCOMPARE(modes->currentIndex(), 0);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 节点编辑器"));
        QVERIFY(toolbar->isVisible() && plain->isVisible());
        QVERIFY(!quickModeEnabled());
        if (removeBeforeSave) {
            action->trigger();
            QVERIFY(queue->tasks().isEmpty());
            return;
        }
        window.navigateTo(2);
        auto* templateName = window.findChild<QLineEdit*>("configuration_template_name");
        auto* save = window.findChild<QPushButton*>("configuration_template_save");
        QVERIFY(templateName && save);
        templateName->setText(QStringLiteral("Podcast"));
        save->click();
        const auto ids = settings.value("configuration/templates/index").toStringList();
        QCOMPARE(ids.size(), 1);
        const auto stored = settings.value("configuration/templates/" + ids.first()).toString();
        QVERIFY(!stored.contains(file.canonicalFilePath()));
        QVERIFY(!stored.contains(QStringLiteral("shell-media")));
        const auto graph = ffmpegpp::model::PipelineGraph::fromJson(ffmpegpp::model::Json::parse(stored.toStdString()).at("graph"));
        const auto restored = quickSequenceFromGraph(graph);
        QVERIFY2(restored, qPrintable(restored.errors.join(QLatin1Char(' '))));
        QCOMPARE(restored.sequence->name, QStringLiteral("Speech"));
    }

    void closeConfirmsPendingQuickDraft() {
        using namespace ffmpegpp::app;
        QVERIFY(setQuickModeEnabled(true));
        MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* editor = window.editor();
        auto* name = window.findChild<QLineEdit*>("quick_mode_name");
        QVERIFY(name && name->isVisible() && name->isEnabled());
        name->selectAll();
        QTest::keyClicks(name, "Pending");
        QVERIFY(!editor->dirty());
        QVERIFY(editor->property(pendingQuickDraftProperty).isValid());
        window.navigateTo(2); // A hidden Quick page still owns the draft.

        QTimer response;
        QStringList prompts;
        auto quickAnswer = QMessageBox::Cancel;
        connect(&response, &QTimer::timeout, &response, [&] {
            auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget());
            if (!box) return;
            prompts << box->windowTitle();
            const auto answer = box->button(QMessageBox::Discard) ? quickAnswer : QMessageBox::Cancel;
            if (auto* button = box->button(answer)) button->click();
            else box->reject();
        });
        response.start(5);
        QVERIFY(!window.close());
        QVERIFY(window.isVisible());
        QCOMPARE(prompts.size(), 1);
        QVERIFY(prompts.first().contains(QStringLiteral("快速配置")));
        QCOMPARE(name->text(), QStringLiteral("Pending"));
        QVERIFY(editor->property(pendingQuickDraftProperty).isValid());

        QVERIFY(editor->createNode("audioVolume", {}, QPointF(300, 300)));
        quickAnswer = QMessageBox::Discard;
        QVERIFY(!window.close()); // Cancel the second, graph-specific prompt.
        QCOMPARE(prompts.size(), 3);
        QCOMPARE(prompts.at(1), prompts.first());
        QCOMPARE(prompts.last(), QStringLiteral("未保存更改"));
        QVERIFY(editor->dirty());
        QCOMPARE(name->text(), QStringLiteral("Pending"));
        QVERIFY(editor->property(pendingQuickDraftProperty).isValid());

        QVERIFY(editor->commands()->undo());
        QVERIFY(!editor->dirty());
        QVERIFY(window.close());
        QCOMPARE(prompts.size(), 4);
        QCOMPARE(prompts.last(), prompts.first());
    }

    void recentDocumentDraftPrompt_data() {
        QTest::addColumn<QMessageBox::StandardButton>("answer");
        QTest::addColumn<bool>("wrongIdentity");
        QTest::addColumn<bool>("dirtyCurrent");
        QTest::newRow("cancel-unsaved") << QMessageBox::Cancel << false << true;
        QTest::newRow("cancel-recovery") << QMessageBox::Cancel << false << false;
        QTest::newRow("open-formal") << QMessageBox::No << false << false;
        QTest::newRow("restore") << QMessageBox::Yes << false << false;
        QTest::newRow("wrong-identity") << QMessageBox::Yes << true << false;
    }

    void recentDocumentDraftPrompt() {
        using namespace ffmpegpp::app;
        using ffmpegpp::persistence::PersistenceService;
        QFETCH(QMessageBox::StandardButton, answer);
        QFETCH(bool, wrongIdentity);
        QFETCH(bool, dirtyCurrent);
        QTemporaryDir files;
        QVERIFY(files.isValid());
        MainWindow window;
        auto* editor = window.editor();
        auto formal = editor->commands()->graph().deepCopy();
        if (dirtyCurrent) QVERIFY(editor->createNode("audioVolume", {}, QPointF(300, 300)));
        const auto original = editor->commands()->graph().toJson();
        const auto originalKey = editor->persistence()->autosavePath();
        formal.documentId = "recent-file";
        PersistenceService writer;
        const auto file = files.filePath("recent.json");
        QVERIFY(writer.saveJson(file, formal));
        const auto path = QFileInfo(file).canonicalFilePath();
        QVERIFY(writer.setAutosaveIdentity("file", PersistenceService::fileIdentity(path)));
        const auto draftPath = writer.autosavePath();
        if (wrongIdentity) {
            QVERIFY(writer.setAutosaveIdentity("file", PersistenceService::fileIdentity(files.filePath("other.json"))));
            writer.setAutosavePath(draftPath); // A different document's draft at the expected path.
        }
        auto draft = formal.deepCopy();
        draft.nodes.front().x += 100;
        writer.setCurrentGraph(draft);
        QVERIFY(writer.saveAutosaveNow());
        const auto cleanup = qScopeGuard([&writer] { writer.clearAutosave(); });
        recordRecentDocument(path);
        window.show();
        window.navigateTo(2);
        QCoreApplication::processEvents();
        auto* page = window.findChild<QScrollArea*>("configuration_page");
        auto* open = window.findChild<QPushButton*>("recent_document_open");
        QVERIFY(page && open && open->isEnabled());
        page->ensureWidgetVisible(open);
        QVERIFY(!open->visibleRegion().isEmpty());
        QSignalSpy replaced(editor, &EditorWorkspace::documentIdentityChanged);
        QStringList prompts;
        QTimer response;
        connect(&response, &QTimer::timeout, &response, [&] {
            auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget());
            if (!box) return;
            prompts << box->windowTitle();
            if (auto* button = box->button(answer)) button->click();
            else box->reject();
        });
        response.start(5);
        QTest::mouseClick(open, Qt::LeftButton);
        response.stop();
        QCOMPARE(prompts, QStringList{dirtyCurrent ? QStringLiteral("未保存更改") : QStringLiteral("恢复草稿")});
        if (answer == QMessageBox::Cancel) {
            QCOMPARE(replaced.count(), 0);
            QVERIFY(page->isVisible());
            QCOMPARE(editor->dirty(), dirtyCurrent);
            QVERIFY(writer.hasAutosave());
            QVERIFY(editor->commands()->graph().toJson() == original);
            QCOMPARE(editor->persistence()->autosavePath(), originalKey);
            QVERIFY(editor->documentPath().isEmpty());
            return;
        }
        QCOMPARE(replaced.count(), 1);
        QCOMPARE(editor->documentPath(), path);
        QCOMPARE(editor->persistence()->autosavePath(), draftPath);
        const bool restored = answer == QMessageBox::Yes && !wrongIdentity;
        QCOMPARE(editor->dirty(), restored);
        if (restored) {
            QVERIFY(editor->commands()->graph().toJson() == draft.toJson());
            QVERIFY(editor->commands()->undo());
        } else {
            QVERIFY(!editor->persistence()->autosavePending());
            const auto retained = writer.loadJson(draftPath);
            QVERIFY(retained && retained->graph.toJson() == draft.toJson());
        }
        QVERIFY(editor->commands()->graph().toJson() == formal.toJson());
    }

    void configurationTemplatesAndMissingFiles() {
        QTemporaryDir files;
        const auto path = files.filePath(QString(130, QLatin1Char('x')) + QStringLiteral("%1 未保存.json"));
        QSettings().setValue("workspace/recentDocuments", QStringList{path});
        ffmpegpp::app::MainWindow window;
        window.resize(760, 500);
        window.show();
        window.navigateTo(2);
        auto* page = window.findChild<QScrollArea*>("configuration_page");
        auto* empty = window.findChild<QLabel*>("configuration_templates_empty");
        auto* name = window.findChild<QLineEdit*>("configuration_template_name");
        auto* save = window.findChild<QPushButton*>("configuration_template_save");
        auto* apply = window.findChild<QPushButton*>("configuration_template_apply");
        auto* duplicate = window.findChild<QPushButton*>("configuration_template_duplicate");
        auto* list = window.findChild<QListWidget*>("configuration_templates");
        auto* status = window.findChild<QLabel*>("configuration_status");
        auto* open = window.findChild<QPushButton*>("recent_document_open");
        QVERIFY(page && empty && name && save && apply && duplicate && list && status && open);
        QVERIFY(empty->isVisible() && !save->isEnabled() && !apply->isEnabled());
        const auto original = window.editor()->commands()->graph().toJson();
        const auto title = QStringLiteral("打开 %1 • 設定");
        name->setText(title);
        QCoreApplication::processEvents();
        page->ensureWidgetVisible(save);
        QVERIFY(save->isEnabled() && save->visibleRegion().contains(save->rect()));
        QTest::mouseClick(save, Qt::LeftButton);
        QVERIFY(!empty->isVisible());
        QCOMPARE(list->count(), 1);
        QCOMPARE(list->currentItem()->text(), title);
        QVERIFY(status->text().contains(title));
        QVERIFY(apply->isEnabled() && duplicate->isEnabled());
        duplicate->click();
        QCOMPARE(list->count(), 2);
        QVERIFY(list->item(0)->data(Qt::UserRole) != list->item(1)->data(Qt::UserRole));
        QCoreApplication::processEvents();
        page->ensureWidgetVisible(open);
        QVERIFY(open->visibleRegion().contains(open->rect()));
        QTest::mouseClick(open, Qt::LeftButton);
        QVERIFY(status->isVisible() && status->text().contains(path));
        QCOMPARE(status->property("role").toString(), QStringLiteral("error"));
        QCOMPARE(page->horizontalScrollBar()->maximum(), 0);
        QVERIFY(window.editor()->commands()->graph().toJson() == original);
        window.navigateTo(0);
        window.navigateTo(1);
        window.navigateTo(2);
        list = window.findChild<QListWidget*>("configuration_templates");
        QVERIFY(list);
        QCOMPARE(list->count(), 2);
        QCOMPARE(list->item(0)->text(), title);
        list->setCurrentRow(0);
        QVERIFY(window.editor()->createNode("audioVolume", {}, QPointF(300, 300)));
        window.findChild<QPushButton*>("configuration_template_apply")->click();
        QCOMPARE(window.editor()->commands()->graph().nodes.size(), 2u);
        QVERIFY(window.editor()->commands()->undo());
        QCOMPARE(window.editor()->commands()->graph().nodes.size(), 3u);
    }

    void liveLogsFilterAndOpenDiagnostics() {
        ffmpegpp::app::MainWindow window;
        window.resize(760, 500);
        window.show();
        window.navigateTo(6);
        window.activateWindow();
        QCoreApplication::processEvents();
        auto* service = ffmpegpp::app::maintenanceLogService(window.editor());
        auto* empty = window.findChild<QLabel*>("log_empty_state");
        auto* entries = window.findChild<QPlainTextEdit*>("log_entries");
        auto* search = window.findChild<QLineEdit*>("log_search");
        auto* clear = window.findChild<QPushButton*>("log_clear_current");
        auto* settings = window.findChild<QPushButton*>("log_open_settings");
        QVERIFY(service && empty && entries && search && clear && settings);
        service->clear();
        QVERIFY(empty->isVisible() && !clear->isEnabled());
        const auto message = QStringLiteral("Probe %1 · /tmp/测试.wav");
        emit window.editor()->message(message);
        QVERIFY(entries->isVisible() && entries->isReadOnly() && clear->isEnabled());
        QVERIFY(entries->toPlainText().contains(message));
        search->setFocus();
        QTest::keyClicks(search, "unmatched");
        QVERIFY(empty->isVisible() && !entries->isVisible());
        QVERIFY(empty->text().contains(QStringLiteral("关键字")));
        search->setText(QStringLiteral("probe"));
        QVERIFY(entries->isVisible() && entries->toPlainText().contains(message));
        QVERIFY(search->hasFocus());
        QTest::keyClick(search, Qt::Key_Tab);
        QVERIFY(settings->hasFocus());
        QTest::keyClick(settings, Qt::Key_Space);
        auto* section = window.findChild<QComboBox*>("settings_section");
        auto* categories = window.findChild<QListWidget*>("settings_categories");
        QVERIFY(section && section->isHidden() && categories && categories->isVisible());
        QCOMPARE(section->currentData().toString(), QStringLiteral("maintenance"));
        QCOMPARE(categories->currentRow(), section->currentIndex());
    }

    void pluginCatalogRevisionRevokesPreviouslyEnabledCatalog() {
        ffmpegpp::app::MainWindow window;
        auto* editor = window.editor();
        ffmpegpp::logic::PluginCatalog catalog{{"org.example.review", "filter",
            {{"name", "Review filter"}, {"version", "1.0.0"}, {"schema_version", 1}, {"fields", ffmpegpp::model::Json::array()}}}};
        editor->setPluginCatalog(catalog);
        QCOMPARE(editor->enabledPluginCatalog().size(), std::size_t(1));
        const auto graph = editor->commands()->graph().toJson();
        qApp->setProperty("ffmpegppPluginCatalogRevision", qApp->property("ffmpegppPluginCatalogRevision").toULongLong() + 1);
        QVERIFY(editor->enabledPluginCatalog().empty());
        QVERIFY(editor->commands()->graph().toJson() == graph);
    }

    void statusResultAndDocumentIdentityDoNotOverlap() {
        QTemporaryDir fallback;
        const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS", fallback.path());
        QVERIFY(QDir().mkpath(out));
        ffmpegpp::model::Json geometry = ffmpegpp::model::Json::array();
        for (const auto width : {1440, 1024, 1180, 760}) {
            for (const auto longPath : {false, true}) {
                QTemporaryDir dir;
                ffmpegpp::app::MainWindow window;
                window.resize(width, width == 760 ? 500 : width == 1180 ? 760 : 900);
                window.show();
                QCoreApplication::processEvents();
                auto* editor = window.editor();
                QVERIFY(editor->createNode("audioVolume", {}, QPointF(300, 300)));
                QSignalSpy done(editor, &ffmpegpp::app::EditorWorkspace::operationFinished);
                const auto parent = longPath ? dir.filePath(QString(70, 'a') + "/" + QString(70, 'b')) : dir.path();
                QVERIFY(QDir().mkpath(parent));
                const auto path = QDir(parent).filePath("status-geometry.json");
                editor->saveDocument(path);
                QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
                QVERIFY(done.takeFirst().at(0).toBool());
                auto* status = window.statusBar();
                auto* identity = window.findChild<QLabel*>("document_status");
                auto* zoom = window.findChild<QLabel*>("zoom_status");
                QVERIFY(status && identity && zoom);
                const auto capture = [&](const QString& stage) {
                    QCoreApplication::processEvents();
                    const auto image = QDir(out).filePath(QString("status-%1-%2-%3.png").arg(width).arg(longPath ? "long" : "normal", stage));
                    const auto rect = identity->geometry();
                    const auto visible = identity->visibleRegion().boundingRect();
                    geometry.push_back({{"width", width}, {"longPath", longPath}, {"stage", stage.toStdString()},
                        {"message", status->currentMessage().toStdString()}, {"identity", identity->text().toStdString()},
                        {"identityHidden", identity->isHidden()}, {"identityVisibleRegionEmpty", identity->visibleRegion().isEmpty()},
                        {"identityGeometry", {rect.x(), rect.y(), rect.width(), rect.height()}},
                        {"identityVisibleRect", {visible.x(), visible.y(), visible.width(), visible.height()}},
                        {"statusGeometry", {status->x(), status->y(), status->width(), status->height()}},
                        {"zoomX", zoom->x()}, {"image", image.toStdString()}});
                    return window.grab().save(image);
                };
                QVERIFY(status->currentMessage().contains(path));
                QVERIFY(status->currentMessage().contains(QStringLiteral("3 个节点")));
                QVERIFY(!status->currentMessage().isEmpty());
                QVERIFY(identity->isHidden());
                QVERIFY(identity->visibleRegion().isEmpty());
                const auto savedImage = dir.filePath(QStringLiteral("saved-%1.png").arg(width));
                QVERIFY(window.grab().save(savedImage));
                QVERIFY(capture("saved"));
                const auto savedMessage = status->currentMessage();
                auto* summary = window.findChild<QLabel*>("status_result_summary");
                QVERIFY(summary && summary->isVisible());
                QVERIFY(!summary->geometry().intersects(zoom->geometry()));
                QVERIFY(summary->fontMetrics().horizontalAdvance(summary->text()) <= summary->width());
                if (longPath && width == 760) {
                    summary->setFocus();
                    QTest::keyClick(summary, Qt::Key_Return);
                    auto* dialog = window.findChild<QDialog*>("status_result_details");
                    QVERIFY(dialog && dialog->isVisible());
                    auto* text = dialog->findChild<QPlainTextEdit*>("status_result_full_text");
                    QVERIFY(text && text->isReadOnly());
                    QCOMPARE(text->toPlainText(), savedMessage);
                    QTest::keyClick(dialog, Qt::Key_Escape);
                    QVERIFY(!dialog->isVisible());
                }
                editor->newDocument();
                QVERIFY(identity->text().contains(QStringLiteral("未命名图文档")));
                QVERIFY(identity->isHidden());
                QVERIFY(identity->visibleRegion().isEmpty());
                QCOMPARE(status->currentMessage(), savedMessage);
                QVERIFY(capture("switched"));
                QVERIFY(editor->openDocument(path));
                QVERIFY(identity->isHidden());
                QVERIFY(identity->visibleRegion().isEmpty());
                QVERIFY(identity->text().contains(QFileInfo(path).fileName()));
                QVERIFY(capture("reopened"));
                status->clearMessage();
                QTRY_VERIFY(identity->isVisible());
                QVERIFY(!identity->visibleRegion().isEmpty());
                QVERIFY(identity->geometry().right() < status->width());
                const auto reopenedImage = dir.filePath(QStringLiteral("reopened-%1.png").arg(width));
                QVERIFY(window.grab().save(reopenedImage));
                QVERIFY(!identity->geometry().intersects(zoom->geometry()));
                QVERIFY(capture("cleared"));
            }
        }
        QFile result(QDir(out).filePath("status-geometry.json"));
        QVERIFY(result.open(QIODevice::WriteOnly));
        QVERIFY(result.write(QByteArray::fromStdString(geometry.dump(2))) > 0);
    }

    void newConsumersAndGlobalShortcutsUseRealRoutes() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.activateWindow();
        QCoreApplication::processEvents();
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        auto* modes = window.findChild<QStackedWidget*>(QStringLiteral("editing_modes"));
        auto* focus = window.findChild<QPushButton*>(QStringLiteral("editor_bind_source"));
        auto* queue = window.findChild<ffmpegpp::app::TaskQueue*>();
        QVERIFY(router && modes && focus && queue);
        QVERIFY(queue->tasks().isEmpty());
        QVERIFY(!queue->isScheduling());
        QVERIFY(!window.findChild<QWidget*>(QStringLiteral("ai_chat_panel")));
        focus->setFocus();
        QTest::keyClick(focus, Qt::Key_1, Qt::ControlModifier);
        QCOMPARE(router->currentIndex(), 0);
        QVERIFY(window.findChild<QWidget*>(QStringLiteral("project_media_page")));
        auto* search = window.findChild<QLineEdit*>(QStringLiteral("project_media_search"));
        QVERIFY(search);
        search->setText(QStringLiteral("keep this draft"));
        search->setFocus();
        QTest::keyClick(search, Qt::Key_2, Qt::ControlModifier);
        QCOMPARE(router->currentIndex(), 0);
        QCOMPARE(search->text(), QStringLiteral("keep this draft"));
        window.navigateTo(1);
        QVERIFY(window.findChild<QWidget*>(QStringLiteral("task_queue_page")));
        QVERIFY(!queue->isScheduling());
        QString error;
        QVERIFY2(ffmpegpp::app::setQuickModeEnabled(true, &error), qPrintable(error));
        window.navigateTo(4);
        QCOMPARE(modes->currentIndex(), 1);
        QVERIFY2(ffmpegpp::app::setQuickModeEnabled(false, &error), qPrintable(error));
        QCOMPARE(modes->currentIndex(), 0);
        window.navigateTo(4);
        auto* editorWindow = window.editorWindow();
        auto* chatAction = editorWindow->findChild<QAction*>(QStringLiteral("editor_action_toggle_ai_chat"));
        QVERIFY(chatAction);
        chatAction->trigger();
        QVERIFY(editorWindow->findChild<QWidget*>(QStringLiteral("ai_chat_panel")));
        auto* dock = editorWindow->findChild<QDockWidget*>(QStringLiteral("ai_chat_dock"));
        QVERIFY(dock && dock->isVisible());
        window.navigateTo(3);
        QVERIFY(dock->isVisible() && chatAction->isChecked());
        chatAction->trigger();
        QVERIFY(dock->isHidden() && !chatAction->isChecked());
        QVERIFY(!queue->isScheduling());
        auto* tools = window.findChild<QLabel*>(QStringLiteral("mcp_supported_tools"));
        QVERIFY(tools);
        QVERIFY(tools->text().contains(QStringLiteral("list_tasks")));
        QVERIFY(tools->text().contains(QStringLiteral("cancel_tasks")));
        QVERIFY(!window.editor()->property("mcpRunning").toBool());
    }

    void dockToggleActionStaysSynchronized() {
        ffmpegpp::app::MainWindow window;
        window.show();
        QCoreApplication::processEvents();
        window.navigateTo(4);
        auto* editorWindow = window.editorWindow();
        auto* dock = editorWindow->findChild<QDockWidget*>(QStringLiteral("properties_dock"));
        auto* action = editorWindow->findChild<QAction*>(QStringLiteral("editor_action_toggle_properties"));
        QVERIFY(dock && action);
        QVERIFY(!dock->isVisible());
        action->trigger();
        QVERIFY(dock->isVisible());
        QVERIFY(action->isChecked());
        window.navigateTo(6);
        QVERIFY(dock->isVisible() && action->isChecked());
        auto* primary = window.editor();
        auto* secondary = editorWindow->createDocumentTab();
        QVERIFY(dock->isHidden() && !action->isChecked());
        editorWindow->activateEditor(primary);
        QVERIFY(dock->isVisible() && action->isChecked());
        QVERIFY(dock->close());
        QVERIFY(dock->isHidden() && !action->isChecked());
        editorWindow->activateEditor(secondary);
        editorWindow->activateEditor(primary);
        QVERIFY(dock->isHidden() && !action->isChecked());
        action->trigger();
        QVERIFY(dock->isVisible() && action->isChecked());
        action->trigger();
        QVERIFY(!dock->isVisible());
        QVERIFY(!action->isChecked());
    }
};

QTEST_MAIN(MainWindowTest)
#include "main_window_test.moc"
