#include "json_qdebug.h"
#include "main_window.h"
#include "home_search.h"
#include "home_page.h"
#include <QTextBrowser>
#include "general_settings.h"
#include "editor_window.h"
#include "canvas_view.h"
#include "icons.h"
#include "editor_workspace.h"
#include "quick_mode.h"
#include "project_media.h"
#include "maintenance_settings.h"
#include "motion.h"
#include "workbench_pages.h"
#include <QDialog>
#include <QPlainTextEdit>
#include <QScrollBar>
#include "theme.h"
#include <QComboBox>
#include <QScrollArea>
#include <QScopeGuard>
#include <QToolBar>
#include <QToolButton>
#include "task_queue.h"
#include <QApplication>
#include <QClipboard>
#include <QLineEdit>
#include <QLayout>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QTabWidget>
#include <QTableWidget>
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
#include <memory>

class MainWindowTest final : public QObject {
    Q_OBJECT
    QTemporaryDir settingsDirectory_;
    std::unique_ptr<QTemporaryDir> appDataDirectory_;
    QString applicationName_;
    QString appDataParent_;
private slots:
    void initTestCase() {
        QVERIFY(settingsDirectory_.isValid());
        ffmpegpp::theme::applyDark(*qApp);
        applicationName_ = QCoreApplication::applicationName();
        QCoreApplication::setOrganizationName(QStringLiteral("ffmpegpp-main-window-tests"));
        QStandardPaths::setTestModeEnabled(true);
        appDataParent_ = QFileInfo(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)).dir().absolutePath();
        QVERIFY(QDir().mkpath(appDataParent_));
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat,QSettings::UserScope,settingsDirectory_.path());
        QSettings::setPath(QSettings::IniFormat,QSettings::SystemScope,settingsDirectory_.filePath("system"));
    }
    void init() {
        // Queue history and other application data live outside QSettings. Give
        // every test row a fresh directory, including after an interrupted run.
        appDataDirectory_ = std::make_unique<QTemporaryDir>(QDir(appDataParent_).filePath("shell-test-XXXXXX"));
        QVERIFY(appDataDirectory_->isValid());
        QCoreApplication::setApplicationName(QFileInfo(appDataDirectory_->path()).fileName());
        QCOMPARE(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation), appDataDirectory_->path());
        QSettings settings; settings.clear(); settings.sync(); QCOMPARE(settings.status(),QSettings::NoError);
    }
    void cleanup() {
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        QCoreApplication::setApplicationName(applicationName_);
        appDataDirectory_.reset();
    }
    void startsOnHomeWithIndependentMenus() {
        ffmpegpp::app::MainWindow window;
        window.show();
        QCoreApplication::processEvents();
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation"));
        auto* editorWindow = window.editorWindow();
        QVERIFY(router && navigation && editorWindow);
        QCOMPARE(router->currentIndex(), 7);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++"));
        auto* home = window.findChild<QWidget*>("home_page");
        QVERIFY(home && home->isVisible());
        QCOMPARE(router->currentWidget(), home);
        QCOMPARE(navigation->count(), 5);
        QVERIFY(!navigation->isVisible());
        QVERIFY(!navigation->currentItem());
        QVERIFY(navigation->selectedItems().isEmpty());
        QVERIFY(window.menuBar()->isVisible());
        int visibleMenus = 0;
        for (auto* action : window.menuBar()->actions()) if (action->isVisible()) ++visibleMenus;
        QCOMPARE(visibleMenus, 4);
        for (const auto* name : {"shell_menu_file", "shell_menu_edit", "shell_menu_view", "shell_menu_help"}) {
            auto* menu = window.menuBar()->findChild<QMenu*>(name);
            QVERIFY(menu && window.menuBar()->actions().contains(menu->menuAction()));
            QVERIFY(menu->menuAction()->isVisible());
            QVERIFY(!menu->actions().isEmpty());
        }
        QVERIFY(window.menuBar()->findChild<QMenu*>("shell_menu_help")->title().contains(QStringLiteral("关于")));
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

    void homeAndTaskNavigationPreserveSidebarPreference() {
        using ffmpegpp::app::MainWindow;
        {
            MainWindow window;
            window.show();
            auto* router = window.findChild<QStackedWidget*>("editor_router");
            auto* navigation = window.findChild<QListWidget*>("main_navigation");
            auto* pane = window.findChild<QWidget*>("navigation_pane");
            auto* sidebar = window.findChild<QAction*>("shell_show_sidebar");
            auto* view = window.menuBar()->findChild<QMenu*>("shell_menu_view");
            QVERIFY(router && navigation && pane && sidebar && view);
            QVERIFY(view->actions().contains(sidebar));
            QVERIFY(sidebar->isCheckable() && !sidebar->isChecked());
            QVERIFY(!pane->isVisible());
            auto* tasks = window.findChild<QPushButton*>("home_tasks");
            QVERIFY(tasks && tasks->isVisible() && tasks->isEnabled());
            QTest::mouseClick(tasks, Qt::LeftButton);
            QCOMPARE(router->currentIndex(), 0);
            QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 任务"));
            QVERIFY(navigation->currentItem());
            QCOMPARE(navigation->currentItem()->data(Qt::UserRole).toInt(), 0);
            QCOMPARE(navigation->currentItem()->text(), QStringLiteral("任务"));
            QVERIFY(!pane->isVisible());
            QVERIFY(window.statusBar()->isVisible());
            auto* toQueue = window.findChild<QToolButton*>("shell_queue");
            auto* toTasks = window.findChild<QToolButton*>("shell_tasks");
            QVERIFY(toQueue && toQueue->isVisible() && toQueue->isEnabled());
            QVERIFY(toTasks && toTasks->isVisible());
            QVERIFY(toTasks->isChecked() && !toQueue->isChecked());
            QTest::mouseClick(toTasks, Qt::LeftButton);
            QVERIFY(toTasks->isChecked());
            QTest::mouseClick(toQueue, Qt::LeftButton);
            QVERIFY(!toTasks->isChecked() && toQueue->isChecked());
            QCOMPARE(router->currentIndex(), 1);
            QVERIFY(window.statusBar()->isVisible());
            QVERIFY(!pane->isVisible());
            QVERIFY(toTasks->isVisible() && toTasks->isEnabled());
            QTest::mouseClick(toTasks, Qt::LeftButton);
            QCOMPARE(router->currentIndex(), 0);
            for (int repeat = 0; repeat < 8; ++repeat) {
                QTest::mouseClick(toQueue, Qt::LeftButton);
                QCoreApplication::processEvents();
                QCOMPARE(router->currentIndex(), 1);
                QVERIFY(toQueue->isChecked() && !toTasks->isChecked());
                QTest::mouseClick(toTasks, Qt::LeftButton);
                QCoreApplication::processEvents();
                QCOMPARE(router->currentIndex(), 0);
                QVERIFY(toTasks->isChecked() && !toQueue->isChecked());
            }
            sidebar->trigger();
            QVERIFY(sidebar->isChecked() && pane->isVisible());
            QVERIFY(QSettings().value("ui/showSidebar").toBool());
            auto* back = window.findChild<QToolButton*>("shell_back");
            QVERIFY(back && back->isVisible());
            QTest::mouseClick(back, Qt::LeftButton);
            QCOMPARE(router->currentIndex(), 7);
            QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++"));
            QVERIFY(!pane->isVisible() && sidebar->isChecked());
            QVERIFY(!navigation->currentItem() && navigation->selectedItems().isEmpty());
            auto* configs = window.findChild<QPushButton*>("home_configurations");
            QVERIFY(configs && configs->isVisible() && configs->isEnabled());
            QTest::mouseClick(configs, Qt::LeftButton);
            QCOMPARE(router->currentIndex(), 2);
            QVERIFY(pane->isVisible());
            QVERIFY(window.statusBar()->isVisible());
            QVERIFY(!toTasks->isVisible() && !toQueue->isVisible());
        }
        MainWindow reopened;
        reopened.show();
        auto* sidebar = reopened.findChild<QAction*>("shell_show_sidebar");
        auto* pane = reopened.findChild<QWidget*>("navigation_pane");
        QVERIFY(sidebar && sidebar->isChecked() && pane && !pane->isVisible());
        reopened.navigateTo(1);
        QVERIFY(pane->isVisible());
        sidebar->trigger();
        QVERIFY(!pane->isVisible());
        QVERIFY(!QSettings().value("ui/showSidebar", true).toBool());
    }

    void statusLogsToggleLeftDockWithoutNavigation() {
        ffmpegpp::app::MainWindow window;
        window.resize(1280, 900);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        auto* logs = window.findChild<QToolButton*>("status_logs");
        QVERIFY(router && logs);
        QVERIFY(logs->isCheckable() && !logs->isChecked());
        QVERIFY(!logs->icon().isNull());
        QCOMPARE(logs->text(), QStringLiteral("日志"));
        for (const int route : {7, 0, 1, 2}) {
            window.navigateTo(route);
            QVERIFY(window.statusBar()->isVisible());
            QVERIFY(logs->isVisible() && logs->isEnabled());
        }
        auto* page = router->currentWidget();
        QTest::mouseClick(logs, Qt::LeftButton);
        auto* dock = window.findChild<QDockWidget*>("log_dock");
        QVERIFY(dock);
        QTRY_VERIFY(dock->isVisible());
        QVERIFY(logs->isChecked());
        QCOMPARE(window.dockWidgetArea(dock), Qt::LeftDockWidgetArea);
        QCOMPARE(dock->allowedAreas(), Qt::DockWidgetAreas(Qt::LeftDockWidgetArea));
        QVERIFY(!dock->isFloating());
        auto* search = dock->findChild<QLineEdit*>("log_search");
        QVERIFY(search && search->isVisible());
        QCOMPARE(router->currentWidget(), page);

        const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        if (!out.isEmpty()) {
            QVERIFY(QDir().mkpath(out));
            QVERIFY(window.grab().save(QDir(out).filePath("qt-logs.png")));
        }
        QTest::mouseClick(logs, Qt::LeftButton);
        QTRY_VERIFY(!dock->isVisible());
        QVERIFY(!logs->isChecked());
        QCOMPARE(router->currentWidget(), page);
        QTest::mouseClick(logs, Qt::LeftButton);
        QTRY_VERIFY(dock->isVisible());
        QVERIFY(logs->isChecked());
        QCOMPARE(window.findChild<QDockWidget*>("log_dock"), dock);
        QCOMPARE(window.findChildren<QDockWidget*>("log_dock").size(), 1);
        QVERIFY(dock->close());
        QTRY_VERIFY(!dock->isVisible());
        QVERIFY(!logs->isChecked());
        QVERIFY(logs->isVisible());
        QCOMPARE(router->currentWidget(), page);
    }

    void newTaskAndNewProjectUseSeparateWorkflows() {
        using namespace ffmpegpp::app;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        MainWindow window;
        window.show();
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        auto* editor = window.editorWindow();
        auto* initial = window.editor();
        auto* menu = window.menuBar()->findChild<QMenu*>("shell_menu_new");
        auto* task = window.menuBar()->findChild<QAction*>("shell_new_task");
        auto* project = window.menuBar()->findChild<QAction*>("shell_new_project");
        QVERIFY(menu && task && project && router && editor && initial);
        QVERIFY(menu->actions().contains(task) && menu->actions().contains(project));
        QVERIFY(initial->createNode("audioVolume", {}, QPointF(310, 210)));
        const auto graph = initial->commands()->graph().toJson();
        task->trigger();
        QCOMPARE(router->currentIndex(), 0);
        auto* picker = window.findChild<QFileDialog*>("project_media_picker");
        QVERIFY(picker && picker->isVisible());
        QCOMPARE(picker->fileMode(), QFileDialog::ExistingFiles);
        picker->reject();
        QCOMPARE(editor->tabs()->count(), 1);
        QVERIFY(!editor->isVisible());
        window.navigateTo(7);
        project->trigger();
        QVERIFY(editor->isVisible());
        auto* created = editor->activeEditor();
        QVERIFY(created && created != initial);
        QVERIFY(created->documentPath().isEmpty() && created->mediaId().isEmpty());
        QVERIFY(initial->dirty() && initial->commands()->graph().toJson() == graph);
        const auto path = files.filePath(QStringLiteral("音量 & 混音.json"));
        QSignalSpy saved(created, &EditorWorkspace::operationFinished);
        created->saveDocument(path);
        QTRY_COMPARE_WITH_TIMEOUT(saved.count(), 1, 10000);
        QVERIFY(saved.first().first().toBool());
        editor->hide();
        editor->activateEditor(initial);
        auto* file = window.findChild<QAbstractButton*>("home_recent_file");
        QVERIFY(file);
        QTRY_VERIFY(file->isVisible());
        QCOMPARE(file->text(), QFileInfo(path).fileName());
        QTest::mouseClick(file, Qt::LeftButton);
        QVERIFY(editor->isVisible());
        QCOMPARE(editor->activeEditor(), created);
        QCOMPARE(editor->tabs()->count(), 2);
        editor->hide();
        editor->activateEditor(initial);
        auto* recent = window.menuBar()->findChild<QMenu*>("shell_menu_recent");
        QVERIFY(recent);
        recent->popup(window.mapToGlobal(QPoint(90, 60)));
        QTRY_VERIFY(recent->isVisible());
        QCOMPARE(recent->actions().size(), 1);
        QCOMPARE(recent->actions().first()->data().toString(), QFileInfo(path).canonicalFilePath());
        recent->hide();
        recent->actions().first()->trigger();
        QCOMPARE(editor->activeEditor(), created);
        QCOMPARE(editor->tabs()->count(), 2);
        const auto another = files.filePath("copy.json");
        QVERIFY(QFile::copy(path, another));
        QString error;
        auto* copy = editor->openProjectTab(another, &error);
        QVERIFY2(copy && copy != created, qPrintable(error));
        QCOMPARE(editor->tabs()->count(), 3);
        QVERIFY(!editor->openProjectTab(files.filePath("missing.json"), &error));
        QVERIFY(!error.isEmpty());
        QCOMPARE(editor->activeEditor(), copy);
        QCOMPARE(editor->tabs()->count(), 3);
        QVERIFY(initial->dirty() && initial->commands()->graph().toJson() == graph);
    }

    void recentFilesFitHomeAtBothWindowSizes() {
        QStringList paths;
        const auto folder = QDir(QDir::rootPath()).filePath(QStringLiteral("Studio/Projects/"));
        for (const auto* name : {"海岸线 · 预告片", "晨间访谈 · 音量平衡", "片头动画 · 透明通道", "现场录音 · 降噪", "Archives"})
            paths << folder + QString::fromUtf8(name) + QStringLiteral(".json");
        QSettings().setValue("workspace/recentDocuments", paths);
        ffmpegpp::app::MainWindow window;
        window.show();
        auto* home = window.findChild<QWidget*>("home_page");
        auto* tasks = window.findChild<QPushButton*>("home_tasks");
        QVERIFY(home && tasks);
        for (const auto size : {QSize(1180,760), QSize(760,500), QSize(1180,760)}) {
            window.resize(size);
            QCoreApplication::processEvents();
            QCOMPARE(window.size(), size);
            int count = 0;
            for (auto* button : home->findChildren<QAbstractButton*>("home_recent_file")) {
                if (!button->isVisible()) continue;
                const QRect box(button->mapTo(home, QPoint()), button->size());
                QVERIFY(home->rect().contains(box));
                QVERIFY(box.height() >= 50); // Both the file name and its directory must fit.
                QVERIFY(box.right() < tasks->mapTo(home, QPoint()).x());
                ++count;
            }
            QCOMPARE(count, size.height() == 500 ? 3 : 4);
            const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
            if (!out.isEmpty()) {
                const QDir dir(QDir(out).filePath("home"));
                QVERIFY(QDir().mkpath(dir.path()));
                QVERIFY(window.grab().save(dir.filePath(QStringLiteral("recent-%1.png").arg(size.width()))));
            }
        }
    }

    void recentFilesFollowLargeFont() {
        QSettings().setValue("workspace/recentDocuments", QStringList{"/Studio/Projects/海岸线 · 预告片.json", "/Studio/Projects/Podcast Mix.json"});
        ffmpegpp::app::MainWindow window;
        auto font = window.font();
        font.setPointSize(18);
        window.setFont(font);
        window.show();
        auto* home = window.findChild<QWidget*>("home_page");
        QVERIFY(home);
        for (const auto size : {QSize(1180, 760), QSize(760, 500)}) {
            window.resize(size);
            QCoreApplication::processEvents();
            QCOMPARE(window.size(), size);
            for (auto* button : home->findChildren<QAbstractButton*>("home_recent_file")) {
                if (!button->isVisible()) continue;
                QVERIFY(button->height() >= button->fontMetrics().height() * 2 + 6);
                QVERIFY(home->rect().contains(QRect(button->mapTo(home, QPoint()), button->size())));
            }
        }
    }

    void homeSearchCommandsAndResults() {
        using namespace ffmpegpp::app;
        const auto base = QDir(QDir::rootPath()).filePath("Studio/Projects/");
        QSettings().setValue("workspace/recentDocuments", QStringList{
            base + QStringLiteral("海岸线 · 预告片.json"), base + QStringLiteral("晨间访谈 · 音量平衡.json"),
            base + QStringLiteral("片头动画 · 透明通道.json"), base + QStringLiteral("现场录音 · 降噪.json"),
            base + QStringLiteral("节点处理.json"), base + "Podcast Mix.json"});
        MainWindow window;
        window.show();
        window.activateWindow();
        QTRY_VERIFY(window.isActiveWindow());
        auto* input = window.menuBar()->findChild<QLineEdit*>("home_search");
        auto* results = window.findChild<QListWidget*>("home_search_results");
        auto* gear = window.menuBar()->findChild<QWidget*>("window_settings");
        QVERIFY(input && results && gear);
        QVERIFY(!window.findChild<QWidget*>("settings_window"));
        for (const auto size : {QSize(1180,760), QSize(760,500), QSize(1180,760)}) {
            window.resize(size);
            QCoreApplication::processEvents();
            QVERIFY(input->isVisible());
            QVERIFY(input->geometry().right() < gear->mapTo(window.menuBar(), QPoint()).x());
            for (auto* action : window.menuBar()->actions()) if (action->isVisible())
                QVERIFY(window.menuBar()->actionGeometry(action).right() < input->x());
            if (size.width() == 1180) QVERIFY(qAbs(input->geometry().center().x()-window.width()/2) < 2);
            QTest::mouseClick(input, Qt::LeftButton);
            QTRY_VERIFY(input->hasFocus());
            input->clear();
            QTest::keyClicks(input, "/set");
            QTRY_VERIFY(results->isVisible());
            QCOMPARE(results->count(), 1);
            QCOMPARE(results->item(0)->text(), QStringLiteral("/settings"));
            QTest::keyClick(input, Qt::Key_Tab);
            QCOMPARE(input->text(), QStringLiteral("/settings "));
            input->insert(QStringLiteral("节点"));
            QCoreApplication::processEvents();
            QVERIFY(results->count() >= 2);
            QVERIFY(!results->findItems(QStringLiteral("节点与逻辑门"), Qt::MatchExactly).isEmpty());
            QVERIFY(!results->findItems(QStringLiteral("画布显示"), Qt::MatchExactly).isEmpty());
            QVERIFY(results->findItems(QStringLiteral(".json"), Qt::MatchEndsWith).isEmpty());
            QVERIFY(window.rect().contains(results->geometry()));
            QVERIFY(results->y() >= window.menuBar()->height());
            QVERIFY(!window.findChild<QWidget*>("settings_window"));
            const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
            if (!out.isEmpty()) {
                const QDir dir(QDir(out).filePath("home"));
                QVERIFY(QDir().mkpath(dir.path()));
                QVERIFY(window.grab().save(dir.filePath(QStringLiteral("search-%1.png").arg(size.width()))));
            }
        }
        input->setText(QStringLiteral("/settigns shorcuts"));
        QVERIFY(!results->findItems(QStringLiteral("快捷键"), Qt::MatchContains).isEmpty());
        input->setText(QStringLiteral("/rec 海预"));
        QCOMPARE(results->count(), 1);
        QVERIFY(results->item(0)->text().contains(QStringLiteral("海岸线")));
        input->setText(QStringLiteral("/recent podcats"));
        QCOMPARE(results->item(0)->text(), QStringLiteral("Podcast Mix.json"));
        input->setText(QStringLiteral("节点"));
        QVERIFY(!results->findItems(QStringLiteral("节点处理.json"), Qt::MatchExactly).isEmpty());
        QVERIFY(!results->findItems(QStringLiteral("节点与逻辑门"), Qt::MatchExactly).isEmpty());
        QTest::keyClick(input, Qt::Key_Escape);
        QVERIFY(!results->isVisible() && input->text().isEmpty());
        QTest::keyClick(&window, Qt::Key_K, Qt::ControlModifier);
        QTRY_VERIFY(input->hasFocus());
        input->setText(QStringLiteral("/settings 节点"));
        auto* node = results->findItems(QStringLiteral("节点与逻辑门"), Qt::MatchExactly).value(0);
        QVERIFY(node);
        QTest::mouseClick(results->viewport(), Qt::LeftButton, {}, results->visualItemRect(node).center());
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings && settings->isVisible() && !results->isVisible());
        QCOMPARE(settings->findChild<QLineEdit*>("settings_search")->text(), QStringLiteral("节点"));
        auto* panel = settings->findChild<QFrame*>("settings_node_style_panel");
        QTRY_VERIFY(panel && panel->isVisible() && !panel->visibleRegion().isEmpty());
        const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        if (!out.isEmpty()) {
            QCoreApplication::processEvents();
            QVERIFY(settings->grab().save(QDir(out).filePath("home/node-settings.png")));
        }
        settings->hide();
        window.navigateTo(0);
        QVERIFY(!input->isVisible() && !results->isVisible());
    }

    void greetingsFollowLocalTimeAndStayStable() {
        using namespace ffmpegpp::app;
        QCOMPARE(homeGreeting(QTime(5,0)), QStringLiteral("早上好"));
        QCOMPARE(homeGreeting(QTime(10,59)), QStringLiteral("早上好"));
        QCOMPARE(homeGreeting(QTime(11,0)), QStringLiteral("中午好"));
        QCOMPARE(homeGreeting(QTime(16,59)), QStringLiteral("中午好"));
        QCOMPARE(homeGreeting(QTime(17,0)), QStringLiteral("晚上好"));
        QCOMPARE(homeGreeting(QTime(0,0)), QStringLiteral("晚上好"));
        QCOMPARE(homeGreeting(QTime(8,0),3), QStringLiteral("做些什么？"));
        MainWindow window;
        window.show();
        auto* title = window.findChild<QLabel*>("home_brand");
        QVERIFY(title && title->text() != "FFmpeg++");
        const auto previous = title->text();
        window.navigateTo(1); window.navigateTo(7);
        QCOMPARE(title->text(), previous);
        for (const auto* language : {"zh", "en"}) {
            QVERIFY(applyApplicationLanguage(language));
            window.resize(760,500);
            QCoreApplication::processEvents();
            QVERIFY(title->hasHeightForWidth());
            QTRY_VERIFY(title->height() >= title->heightForWidth(title->width()));
        }
    }

    void homeSearchHelpAndResourceNavigation() {
        using namespace ffmpegpp::app;
        MainWindow window;
        window.show(); window.activateWindow();
        QTRY_VERIFY(window.isActiveWindow());
        auto* input = window.findChild<HomeSearch*>("home_search");
        auto* results = window.findChild<QListWidget*>("home_search_results");
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        QVERIFY(input && results && router);
        QTest::mouseClick(input, Qt::LeftButton);
        QTRY_VERIFY(input->hasFocus());
        QVERIFY(!results->isVisible());
        input->setText("/");
        QVERIFY(results->isVisible());
        for (const auto* command : {"/help", "/log", "/task", "/queue", "/config", "/settings", "/editor", "/about"})
            QVERIFY(!results->findItems(command,Qt::MatchExactly).isEmpty());
        QVERIFY(results->findItems("/plugin",Qt::MatchStartsWith).isEmpty());
        input->setText("/he");
        QTest::keyClick(input, Qt::Key_Tab);
        QCOMPARE(input->text(),QStringLiteral("/help "));
        QTest::keyClick(input, Qt::Key_Return);
        auto* help = window.findChild<QDialog*>("command_help_window");
        QVERIFY(help && help->isVisible());
        auto* contents = help->findChild<QTextBrowser*>("command_help_contents");
        QVERIFY(contents && contents->toPlainText().contains("/config"));
        QVERIFY(!contents->toPlainText().contains("/plugin"));
        const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        if (!out.isEmpty()) {
            QDir().mkpath(out);
            QTest::qWait(200);
            QVERIFY(help->grab().save(QDir(out).filePath("command-help.png")));
        }
        help->close();
        QCoreApplication::sendPostedEvents(nullptr,QEvent::DeferredDelete);
        QVERIFY(!window.findChild<QDialog*>("command_help_window"));
        auto* service = maintenanceLogService(window.editor());
        QVERIFY(service);
        service->record(QStringLiteral("Search fixture unique TLS message"),"plugins","info");
        auto enter = [&](const QString& value) {
            window.navigateTo(7); window.activateWindow(); input->setFocus();
            input->setText(value); QTest::keyClick(input,Qt::Key_Return);
        };
        window.activateWindow(); input->setFocus();
        QTRY_VERIFY(input->hasFocus());
        input->setText("/log unique TLS");
        QVERIFY(results->currentItem()->text().contains("Search fixture"));
        QTest::keyClick(input,Qt::Key_Tab);
        QVERIFY(input->text().startsWith("/log Search fixture"));
        QTest::keyClick(input,Qt::Key_Return);
        QCOMPARE(router->currentIndex(),6);
        auto* logText = window.findChild<QPlainTextEdit*>("log_entries");
        QVERIFY(logText && logText->toPlainText().contains("unique TLS message"));
        QVERIFY(logText->textCursor().selectedText().contains("unique TLS"));
        window.navigateTo(2);
        window.findChild<QLineEdit*>("configuration_template_name")->setText("Search fixture graph");
        window.findChild<QPushButton*>("configuration_template_save")->click();
        enter("/config fixture");
        QCOMPARE(router->currentIndex(),2);
        auto* templates = window.findChild<QListWidget*>("configuration_templates");
        QVERIFY(templates && templates->currentItem());
        QCOMPARE(templates->currentItem()->text(),QStringLiteral("Search fixture graph"));
        const auto graphBefore = window.editor()->commands()->graph().toJson();
        QTemporaryDir sources;
        QVERIFY(sources.isValid());
        const auto sourcePath=sources.filePath("Search fixture source.png");
        QImage source(16,16,QImage::Format_RGB32); source.fill(Qt::blue);
        QVERIFY(source.save(sourcePath));
        ffmpegpp::model::PipelineGraph graph;
        graph.nodes.emplace_back("input",ffmpegpp::model::PipelineStepType::start,ffmpegpp::model::Json{{"file_media_type","image"}});
        graph.nodes.emplace_back("output",ffmpegpp::model::PipelineStepType::output);
        graph.connections.emplace_back("edge","input","output");
        auto* queue = window.findChild<TaskQueue*>();
        QString error;
        const auto ids=queue->enqueueGraph(graph,sourcePath,&error);
        const auto cleanup = qScopeGuard([queue,ids] { for (const auto& id : ids) queue->removeTask(id); });
        QVERIFY2(!ids.isEmpty(),qPrintable(error));
        enter("/queue Search fixture source");
        QCOMPARE(router->currentIndex(),1);
        auto* table = window.findChild<QTableWidget*>("task_queue_table");
        QVERIFY(table && table->currentItem());
        QCOMPARE(table->item(table->currentRow(),0)->data(Qt::UserRole).toString(),ids.first());
        QCOMPARE(queue->activeCount(),0);
        QCOMPARE(queue->tasks().last().status,TaskStatus::pending);
        QCOMPARE(window.editor()->commands()->graph().toJson(),graphBefore);
        enter("/queue");
        QCOMPARE(router->currentIndex(),1);
        QVERIFY(!window.findChild<TaskQueue*>()->isScheduling());
        enter("/task"); QCOMPARE(router->currentIndex(),0);
        enter("/about");
        auto* version = window.findChild<QDialog*>("version_window");
        QVERIFY(version && version->isVisible()); version->close();
    }

    void homeSearchOpensRecentProject() {
        using namespace ffmpegpp::app;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        MainWindow window;
        window.show();
        window.activateWindow();
        auto* saved = window.editor();
        QSignalSpy done(saved, &EditorWorkspace::operationFinished);
        saved->saveDocument(files.filePath("Podcast master.json"));
        QTRY_COMPARE_WITH_TIMEOUT(done.count(), 1, 10000);
        QVERIFY(done.first().first().toBool());
        auto* input = window.menuBar()->findChild<QLineEdit*>("home_search");
        QVERIFY(input);
        input->setFocus();
        QTRY_VERIFY(input->hasFocus());
        QTest::keyClicks(input, "/recent pcm");
        QTest::keyClick(input, Qt::Key_Tab);
        QCOMPARE(input->text(), QStringLiteral("/recent Podcast master.json"));
        QTest::keyClick(input, Qt::Key_Return);
        QTRY_VERIFY(window.editorWindow()->isVisible());
        QCOMPARE(window.editor(), saved);
        QCOMPARE(window.editorWindow()->tabs()->count(), 1);
    }

    void menuLettersRespectTextAndActiveWindow() {
        using namespace ffmpegpp::app;
        MainWindow window;
        window.show();
        window.activateWindow();
        QTRY_VERIFY(window.isActiveWindow());
        const auto check = [](QMainWindow* target, const QString& name, Qt::Key key) {
            auto* menu = target->menuBar()->findChild<QMenu*>(name);
            QVERIFY(menu && menu->menuAction()->isVisible());
            QVERIFY(menu->title().contains(QStringLiteral("(&%1)").arg(QChar(static_cast<char16_t>(key)))));
            auto* focus = target->focusWidget();
            QTest::keyClick(focus ? focus : target, key);
            QTRY_VERIFY_WITH_TIMEOUT(menu->isVisible(), 1000);
            QTest::keyClick(menu, Qt::Key_Escape);
            QTRY_VERIFY(!menu->isVisible());
        };
        const auto menus = [&] {
            check(&window, "shell_menu_file", Qt::Key_F);
            check(&window, "shell_menu_edit", Qt::Key_E);
            check(&window, "shell_menu_view", Qt::Key_V);
            check(&window, "shell_menu_help", Qt::Key_A);
        };
        menus();
        QVERIFY(applyApplicationLanguage("en"));
        menus();
        QVERIFY(applyApplicationLanguage("zh"));
        auto* input = window.menuBar()->findChild<QLineEdit*>("home_search");
        QVERIFY(input);
        input->setFocus();
        QTRY_VERIFY(input->hasFocus());
        QTest::keyClicks(input, "fevasph");
        QCOMPARE(input->text(), QStringLiteral("fevasph"));
        QVERIFY(!QApplication::activePopupWidget());
        QTest::keyClick(input, Qt::Key_Escape);
        QTemporaryDir plugins;
        QVERIFY(plugins.isValid());
        QSettings().setValue("plugins/root", plugins.path());
        window.setPluginsEnabled(true);
        window.navigateTo(5);
        window.setFocus();
        QTest::keyClick(&window, Qt::Key_F);
        QVERIFY(!QApplication::activePopupWidget());
        check(&window, "shell_menu_sources", Qt::Key_S);
        auto* search = window.findChild<QLineEdit*>("extensionSearchField");
        QVERIFY(search && search->isVisible());
        window.setFocus();
        QTest::keyClick(&window, Qt::Key_F, Qt::ControlModifier);
        QTRY_VERIFY(search->hasFocus());
        QTest::keyClicks(search, "sources");
        QCOMPARE(search->text(), QStringLiteral("sources"));
        QVERIFY(!QApplication::activePopupWidget());
        window.navigateTo(4);
        auto* editor = window.editorWindow();
        QTRY_VERIFY(editor->isActiveWindow());
        editor->activeEditor()->canvas()->setFocus();
        check(editor, "menu_file", Qt::Key_F);
        check(editor, "menu_edit", Qt::Key_E);
        check(editor, "menu_view", Qt::Key_V);
        check(editor, "menu_plugins", Qt::Key_P);
        check(editor, "menu_help", Qt::Key_H);
        auto* fit = editor->findChild<QAction*>("editor_action_fit");
        QVERIFY(fit && fit->shortcuts().contains(QKeySequence("Ctrl+0")));
        auto* pluginsAction = editor->findChild<QAction*>("editor_action_navigate_plugins");
        QVERIFY(pluginsAction && pluginsAction->isEnabled());
        pluginsAction->trigger();
        QTRY_VERIFY(window.isActiveWindow());
        QVERIFY(editor->isVisible() && search->isVisible());
        QCOMPARE(search->text(), QStringLiteral("sources"));
        window.setFocus();
        check(&window, "shell_menu_sources", Qt::Key_S);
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

    void taskLibraryAppliesToMediaWhileAnotherProjectIsActive() {
        using namespace ffmpegpp::app;
        QTemporaryDir files;
        QVERIFY(files.isValid());
        QFile source(files.filePath("voice.wav"));
        QVERIFY(source.open(QIODevice::WriteOnly));
        QVERIFY(source.write(QByteArray::fromHex("524946462600000057415645666d74201000000001000100401f0000803e00000200100064617461020000000000")) > 0);
        source.close();
        const QFileInfo file(source);
        const ffmpegpp::model::Json item{{"id", "library-media"}, {"path", file.canonicalFilePath().toStdString()},
            {"state", "ready"}, {"metadata", {{"media_type", "audio"}}}, {"size", file.size()},
            {"modified", file.lastModified().toMSecsSinceEpoch()}};
        const ffmpegpp::model::Json project{{"version", 1}, {"items", {item}}};
        QSettings().setValue(project_media::itemsKey, QByteArray::fromStdString(project.dump()));

        MainWindow window;
        window.show();
        auto* media = window.editor();
        auto* other = window.editorWindow()->createDocumentTab();
        QVERIFY(other->createNode("audioVolume", {}, QPointF(310, 210)));
        window.navigateTo(2);
        auto* name = window.findChild<QLineEdit*>("configuration_template_name");
        auto* save = window.findChild<QPushButton*>("configuration_template_save");
        QVERIFY(name && save);
        name->setText("Voice");
        save->click();
        QVERIFY(other->createNode("audioVolume", {}, QPointF(510, 210)));
        const auto unsaved = other->commands()->graph().toJson();

        window.navigateTo(0);
        auto* list = window.findChild<QListWidget*>("project_media_list");
        auto* library = window.findChild<QAction*>("project_media_apply_library");
        QVERIFY(list && library);
        list->setCurrentRow(0);
        QCOMPARE(window.editor(), other);
        library->trigger();
        QCOMPARE(window.editor(), media);
        QCOMPARE(media->mediaId(), QStringLiteral("library-media"));
        auto* templates = window.findChild<QListWidget*>("configuration_templates");
        auto* apply = window.findChild<QPushButton*>("configuration_template_apply");
        QVERIFY(templates && apply && templates->isVisible());
        QCOMPARE(templates->count(), 1);
        templates->setCurrentRow(0);
        QVERIFY(apply->isEnabled());
        apply->click();
        QCOMPARE(media->commands()->graph().nodes.size(), size_t(3));
        QCOMPARE(media->sourcePath(), file.canonicalFilePath());
        QCOMPARE(QSettings().value("project/mediaGraphs/library-media").toByteArray(),
                 QByteArray::fromStdString(media->commands()->graph().toJson().dump()));
        QVERIFY(!media->dirty());
        QVERIFY(other->dirty() && other->commands()->graph().toJson() == unsaved);
    }

    void rapidSectionSwitchesKeepCardOrderAndSearchCancelsEntrance() {
        ffmpegpp::app::MainWindow window;
        window.openSettingsWindow("all");
        auto* dialog = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(dialog && QTest::qWaitForWindowExposed(dialog));
        auto* page = dialog->findChild<QScrollArea*>("settings_page");
        auto* section = dialog->findChild<QComboBox*>("settings_section");
        auto* search = dialog->findChild<QLineEdit*>("settings_search");
        QVERIFY(page && section && search);
        auto* layout = page->widget()->layout();
        auto* canvas = page->findChild<QWidget*>("settings_canvas_panel");
        auto* appearance = page->findChild<QWidget*>("settings_appearance_panel");
        const int position = layout->indexOf(canvas);
        QVERIFY(position >= 0 && appearance);
        for (int i = 0; i < 10; ++i) {
            section->setCurrentIndex(section->findData(i % 2 ? "editor" : "general"));
            QCOMPARE(canvas->isVisible(), bool(i % 2));
            QCOMPARE(appearance->isVisible(), !bool(i % 2));
            QCOMPARE(layout->indexOf(canvas), position);
        }
        QCoreApplication::processEvents();
        auto* viewport = page->viewport();
        QVERIFY(viewport->findChildren<ffmpegpp::theme::Motion*>("entrance", Qt::FindDirectChildrenOnly).size() <= 1);
        search->setText(QStringLiteral("减少动态效果"));
        QVERIFY(!viewport->graphicsEffect());
        QVERIFY(appearance->isVisible() && !canvas->isVisible());
        search->clear();
        QVERIFY(canvas->isVisible() && !appearance->isVisible());
        QCOMPARE(layout->indexOf(canvas), position);
        section->setCurrentIndex(section->findData("all"));
        search->setText(QStringLiteral("草稿保存间隔"));
        QCoreApplication::processEvents();
        QVERIFY(!viewport->graphicsEffect());
        search->clear();
        QVERIFY(appearance->isVisible() && canvas->isVisible());
        QVERIFY(page->findChild<QWidget*>("settings_language_panel")->isVisible());
        QCOMPARE(layout->indexOf(canvas), position);
    }

    void reducedMotionAppliesBeforeVisitingSettings() {
        QSettings().setValue("ui/reducedMotion", true);
        qApp->setProperty("ffmpegppReducedMotion", false);
        ffmpegpp::app::MainWindow window;
        QVERIFY(!window.findChild<QWidget*>("settings_page"));
        QVERIFY(qApp->property("ffmpegppReducedMotion").toBool());
        QVERIFY(!QApplication::isEffectEnabled(Qt::UI_AnimateMenu));
    }

    void textActionsHaveNoDecorativeIcon() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(2);
        QCoreApplication::processEvents();
        auto* open = window.findChild<QPushButton*>("configuration_open");
        QVERIFY(open && open->isVisible());
        QVERIFY(open->icon().isNull());
        auto* close = window.menuBar()->findChild<QToolButton*>("window_close");
        QVERIFY(close && !close->icon().isNull());
    }

    void compactNavigationCentersLogo() {
        ffmpegpp::app::MainWindow window;
        window.resize(800, 740);
        window.show();
        window.navigateTo(0);
        auto* sidebar = window.findChild<QAction*>("shell_show_sidebar");
        QVERIFY(sidebar && !sidebar->isChecked());
        sidebar->trigger();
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

    void clickingTasksFromEditorOpensMediaList() {
        QSettings().setValue("ui/showSidebar", true);
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        QCoreApplication::processEvents();
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation"));
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        QVERIFY(navigation && navigation->isVisible() && router);
        QCOMPARE(router->currentIndex(), 4);
        QVERIFY(window.editorWindow()->isVisible());
        const auto matches = navigation->model()->match(navigation->model()->index(0, 0), Qt::UserRole, 0, 1, Qt::MatchExactly);
        QCOMPARE(matches.size(), 1);
        auto* tasks = navigation->item(matches.first().row());
        QTest::mouseClick(navigation->viewport(), Qt::LeftButton, Qt::NoModifier, navigation->visualItemRect(tasks).center());
        QCOMPARE(router->currentIndex(), 0);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 任务"));
        QVERIFY(window.editorWindow()->isVisible());
    }

    void navigationAndShortcutsFollowRouteIds() {
        QSettings().setValue("ui/showSidebar", true);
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
            QVERIFY(navigation->isVisible());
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
            QCOMPARE(queue->activeCount(), 0);
            QVERIFY(!queue->isScheduling());
            QCOMPARE(queue->tasks().last().status, TaskStatus::pending);
        }
        auto* table = window.findChild<QTableWidget*>("task_queue_table");
        QVERIFY(table);
        const auto directory = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        if (!directory.isEmpty()) {
            QVERIFY(QDir().mkpath(directory));
            for (const auto& size : {QSize(1180, 760), QSize(760, 620)}) {
                window.resize(size);
                table->clearSelection();
                QTest::qWait(150);
                QVERIFY(window.grab().save(directory + QStringLiteral("/queue-shell-%1.png").arg(size.width())));
                table->selectRow(0);
                QTest::qWait(80);
                QVERIFY(window.grab().save(directory + QStringLiteral("/queue-selected-%1.png").arg(size.width())));
            }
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
        auto* quick = window.findChild<QAction*>("project_media_quick_config");
        auto* menu = window.findChild<QMenu*>("project_media_card_menu");
        auto* modes = window.findChild<QStackedWidget*>("editing_modes");
        auto* toolbar = window.findChild<QToolBar*>("main_toolbar");
        auto* plain = window.findChild<QPushButton*>("editor_enqueue_graph");
        auto* action = window.findChild<QAction*>("action_enqueue_graph");
        QVERIFY(queue && list && quick && menu && modes && toolbar && plain && action);
        QVERIFY(queue->tasks().isEmpty());
        const auto cleanup = qScopeGuard([queue] {
            const auto tasks = queue->tasks();
            for (const auto& task : tasks) queue->removeTask(task.id);
        });
        QCOMPARE(list->count(), 1);
        list->setCurrentRow(0);
        QVERIFY(quick->isEnabled());
        const auto bounds = list->visualItemRect(list->item(0));
        const auto more = bounds.bottomRight() - QPoint(70, 29);
        QVERIFY(list->viewport()->rect().contains(more));
        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, more);
        QTRY_VERIFY(menu->isVisible());
        QVERIFY(menu->actions().contains(quick));
        const auto entry = menu->actionGeometry(quick).center();
        QCOMPARE(menu->actionAt(entry), quick);
        QSignalSpy activated(quick, &QAction::triggered);
        // Offscreen popups have no native pointer grab. Navigate the real
        // action list by keyboard after opening the card menu with the mouse.
        for (int i = 0; i < menu->actions().size() && menu->activeAction() != quick; ++i)
            QTest::keyClick(menu, Qt::Key_Down);
        QCOMPARE(menu->activeAction(), quick);
        QTest::keyClick(menu, Qt::Key_Return);
        QCOMPARE(activated.size(), 1);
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
        QCOMPARE(draftName->text(), QStringLiteral("Speech"));
        QVERIFY(!QApplication::activePopupWidget());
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

    void configurationTemplateRenamePreservesData() {
        using namespace ffmpegpp::app;
        using ffmpegpp::model::Json;
        QSettings settings;
        const auto key = QStringLiteral("configuration/templates/demo");
        const auto index = QStringLiteral("configuration/templates/index");
        const auto raw = QStringLiteral(R"({"format_version":1,"id":"demo","name":"Podcast","graph":{"nodes":[],"connections":[],"custom":[7,8]},"future":{"flag":true}})");
        settings.setValue(index, QStringList{"demo"});
        settings.setValue(key, raw);
        MainWindow window;
        window.resize(760, 500);
        window.show();
        window.navigateTo(2);
        window.activateWindow();
        QTRY_VERIFY(window.isActiveWindow());
        auto* page = window.findChild<QScrollArea*>("configuration_page");
        auto* list = window.findChild<QListWidget*>("configuration_templates");
        auto* rename = window.findChild<QPushButton*>("configuration_template_rename");
        auto* draft = window.findChild<QLineEdit*>("configuration_template_name");
        QVERIFY(page && list && rename && draft);
        list->setCurrentRow(0);
        QVERIFY(rename->isEnabled());
        draft->setText("Other draft");
        const auto graph = window.editor()->commands()->graph().toJson();
        for (const auto* lang : {"en", "zh"}) {
            QVERIFY(applyApplicationLanguage(lang));
            QCoreApplication::processEvents();
            QCOMPARE(page->horizontalScrollBar()->maximum(), 0);
            for (const auto* id : {"rename", "duplicate", "remove", "apply"}) {
                auto* button = page->findChild<QPushButton*>(QStringLiteral("configuration_template_") + id);
                QVERIFY(button && button->isVisible());
                page->ensureWidgetVisible(button);
                QVERIFY(button->visibleRegion().contains(button->rect()));
                QVERIFY(button->width() >= button->minimumSizeHint().width());
            }
        }
        page->ensureWidgetVisible(rename);
        QTest::mouseClick(rename, Qt::LeftButton);
        auto* dialog = page->findChild<QDialog*>("configuration_template_rename_dialog");
        QVERIFY(dialog && dialog->isVisible());
        auto* input = dialog->findChild<QLineEdit*>("configuration_template_rename_input");
        auto* submit = dialog->findChild<QPushButton*>("configuration_template_rename_save");
        QVERIFY(input && submit);
        QCOMPARE(input->text(), QStringLiteral("Podcast"));
        input->setText("   ");
        QVERIFY(!submit->isEnabled());
        input->setText("Cancel this");
        QTest::keyClick(input, Qt::Key_Escape);
        QTRY_VERIFY(!page->findChild<QDialog*>("configuration_template_rename_dialog"));
        QCOMPARE(settings.value(key).toString(), raw);
        window.activateWindow();
        list->setFocus();
        QTRY_VERIFY(list->hasFocus());
        QTest::keyClick(list, Qt::Key_F2);
        dialog = page->findChild<QDialog*>("configuration_template_rename_dialog");
        QVERIFY(dialog && dialog->isVisible());
        input = dialog->findChild<QLineEdit*>("configuration_template_rename_input");
        QVERIFY(input);
        const auto name = QStringLiteral("音频 %1 & Mix");
        input->setText("  " + name + "  ");
        QTest::keyClick(input, Qt::Key_Return);
        QTRY_VERIFY(!page->findChild<QDialog*>("configuration_template_rename_dialog"));
        QCOMPARE(settings.value(index).toStringList(), QStringList{"demo"});
        QCOMPARE(list->count(), 1);
        QVERIFY(list->currentItem());
        QCOMPARE(list->currentItem()->data(Qt::UserRole).toString(), QStringLiteral("demo"));
        QCOMPARE(list->currentItem()->text(), name);
        QCOMPARE(draft->text(), QStringLiteral("Other draft"));
        QVERIFY(window.editor()->commands()->graph().toJson() == graph);
        auto updated = Json::parse(settings.value(key).toString().toStdString());
        QCOMPARE(updated.erase("updated_at"), std::size_t(1));
        auto expected = Json::parse(raw.toStdString());
        expected["name"] = name.toStdString();
        QVERIFY(updated == expected);
    }

    void configurationTemplateRenameHandlesInvalidOrChangedRecords() {
        QSettings settings;
        const auto key = QStringLiteral("configuration/templates/demo");
        settings.setValue("configuration/templates/index", QStringList{"bad", "demo"});
        settings.setValue("configuration/templates/bad", "broken");
        settings.setValue(key, QStringLiteral(R"({"format_version":1,"name":"Before","graph":{}})"));
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(2);
        auto* list = window.findChild<QListWidget*>("configuration_templates");
        auto* rename = window.findChild<QPushButton*>("configuration_template_rename");
        QVERIFY(list && rename);
        list->setCurrentRow(0);
        QVERIFY(!rename->isEnabled());
        list->setCurrentRow(1);
        rename->click();
        auto* input = window.findChild<QLineEdit*>("configuration_template_rename_input");
        auto* error = window.findChild<QLabel*>("configuration_template_rename_error");
        QVERIFY(input && error);
        const auto changed = QStringLiteral(R"({"format_version":1,"name":"Other change","graph":{}})");
        settings.setValue(key, changed);
        input->setText("New name");
        QTest::keyClick(input, Qt::Key_Return);
        QVERIFY(error->isVisible());
        QCOMPARE(settings.value(key).toString(), changed);
        QCOMPARE(list->currentItem()->text(), QStringLiteral("Other change"));
        QCOMPARE(settings.value("configuration/templates/bad").toString(), QStringLiteral("broken"));
    }

    void configurationTemplateRenameSurvivesWriteFailure() {
        const auto raw = QStringLiteral(R"({"format_version":1,"name":"Before","graph":{}})");
        const auto key = QStringLiteral("configuration/templates/demo");
        QSettings().setValue("configuration/templates/index", QStringList{"demo"});
        QSettings().setValue(key, raw);
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(2);
        auto* list = window.findChild<QListWidget*>("configuration_templates");
        auto* rename = window.findChild<QPushButton*>("configuration_template_rename");
        QVERIFY(list && rename);
        list->setCurrentRow(0);
        rename->click();
        auto* input = window.findChild<QLineEdit*>("configuration_template_rename_input");
        auto* submit = window.findChild<QPushButton*>("configuration_template_rename_save");
        auto* error = window.findChild<QLabel*>("configuration_template_rename_error");
        QVERIFY(input && submit && error);
        input->setText("Retry this");
        {
            // Fail the settings write deterministically, including on elevated CI runners.
            const auto format = QSettings::registerFormat("renamefail",
                [](QIODevice& file, QSettings::SettingsMap& values) {
                    values["configuration/templates/index"] = QStringList{"demo"};
                    values["configuration/templates/demo"] = QString::fromUtf8(file.readAll());
                    return true;
                }, [](QIODevice&, const QSettings::SettingsMap&) { return false; });
            QVERIFY(format != QSettings::InvalidFormat);
            QSettings::setPath(format, QSettings::UserScope, settingsDirectory_.path());
            const auto reset = qScopeGuard([] { QSettings::setDefaultFormat(QSettings::IniFormat); });
            QSettings::setDefaultFormat(format);
            QFile seed(QSettings().fileName());
            QVERIFY(QDir().mkpath(QFileInfo(seed).absolutePath()));
            QVERIFY(seed.open(QIODevice::WriteOnly));
            QVERIFY(seed.write(raw.toUtf8()) > 0);
            seed.close();
            QSettings current;
            current.sync();
            QCOMPARE(current.value(key).toString(), raw);
            submit->click();
            QVERIFY(error->isVisible());
            QCOMPARE(input->text(), QStringLiteral("Retry this"));
            QCOMPARE(current.value(key).toString(), raw);
            QCOMPARE(list->currentItem()->text(), QStringLiteral("Before"));
        }
        submit->click();
        QCOMPARE(list->currentItem()->text(), QStringLiteral("Retry this"));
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
        QTRY_VERIFY(empty->isVisible() && !clear->isEnabled());
        const auto message = QStringLiteral("Probe %1 · /tmp/测试.wav");
        emit window.editor()->message(message);
        QTRY_VERIFY(entries->isVisible() && entries->isReadOnly() && clear->isEnabled());
        QVERIFY(entries->toPlainText().contains(message));
        search->setFocus();
        QTest::keyClicks(search, "unmatched");
        QVERIFY(empty->isVisible() && !entries->isVisible());
        QVERIFY(empty->text().contains(QStringLiteral("关键字")));
        search->setText(QStringLiteral("probe"));
        QVERIFY(entries->isVisible() && entries->toPlainText().contains(message));
        QVERIFY(search->hasFocus());
        for (int step = 0; step < 8 && !settings->hasFocus(); ++step) QTest::keyClick(QApplication::focusWidget(), Qt::Key_Tab);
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
                window.navigateTo(2);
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
                summary->setFocus();
                QTest::keyClick(summary, Qt::Key_C, Qt::ControlModifier);
                QCOMPARE(QApplication::clipboard()->text(), savedMessage);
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
        auto* focus = window.findChild<QPushButton*>(QStringLiteral("home_tasks"));
        auto* queue = window.findChild<ffmpegpp::app::TaskQueue*>();
        QVERIFY(router && modes && focus && queue);
        QVERIFY(queue->tasks().isEmpty());
        QVERIFY(!queue->isScheduling());
        QVERIFY(!window.findChild<QWidget*>(QStringLiteral("ai_chat_panel")));
        QCOMPARE(router->currentIndex(), 7);
        QVERIFY(focus->isVisible());
        focus->setFocus();
        QTest::keyClick(focus, Qt::Key_1, Qt::ControlModifier);
        QCOMPARE(router->currentIndex(), 0);
        QVERIFY(window.findChild<QWidget*>(QStringLiteral("project_media_page")));
        auto* search = window.findChild<QLineEdit*>(QStringLiteral("project_media_search"));
        QVERIFY(search);
        QTest::keyClick(&window, Qt::Key_F, Qt::ControlModifier);
        QTRY_VERIFY(search->isVisible() && search->hasFocus());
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
