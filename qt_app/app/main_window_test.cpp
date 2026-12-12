#include "main_window.h"
#include "editor_workspace.h"

#include <QAction>
#include <QDockWidget>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QLabel>
#include <QListWidget>
#include <QSignalSpy>
#include <QStatusBar>
#include <QTemporaryDir>
#include <QStackedWidget>
#include <QtTest>

class MainWindowTest final : public QObject {
    Q_OBJECT
private slots:
    void startsOnEditorAndHidesOptionalSurfaces() {
        ffmpegpp::app::MainWindow window;
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation"));
        QVERIFY(router);
        QVERIFY(navigation);
        QCOMPARE(router->currentIndex(), 4);
        QCOMPARE(navigation->count(), 4);
        QVERIFY(!window.findChild<QAction*>(QStringLiteral("action_save"))->shortcut().isEmpty());
        QVERIFY(!window.findChild<QAction*>(QStringLiteral("action_undo"))->shortcut().isEmpty());
        QVERIFY(!window.findChild<QAction*>(QStringLiteral("action_select_all"))->shortcut().isEmpty());
        QVERIFY(!window.findChild<QDockWidget*>(QStringLiteral("properties_dock"))->isVisible());
        QVERIFY(!window.findChild<QDockWidget*>(QStringLiteral("node_library_dock"))->isVisible());
    }

    void navigationRoutesAndPluginVisibility() {
        ffmpegpp::app::MainWindow window;
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation"));
        navigation->setCurrentRow(1);
        QCOMPARE(router->currentIndex(), 1);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 队列"));
        navigation->setCurrentRow(2);
        QCOMPARE(router->currentIndex(), 2);
        navigation->setCurrentRow(3);
        QCOMPARE(router->currentIndex(), 3);
        navigation->setCurrentRow(0);
        QCOMPARE(router->currentIndex(), 4);
        window.setPluginsEnabled(true);
        QCOMPARE(navigation->count(), 5);
        navigation->setCurrentRow(4);
        QCOMPARE(router->currentIndex(), 5);
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 插件"));
    }

    void statusResultAndDocumentIdentityDoNotOverlap() {
        QTemporaryDir fallback;
        const auto out = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS", fallback.path());
        QVERIFY(QDir().mkpath(out));
        ffmpegpp::model::Json geometry = ffmpegpp::model::Json::array();
        for (const auto width : {1440, 1024}) {
            for (const auto longPath : {false, true}) {
                QTemporaryDir dir;
                ffmpegpp::app::MainWindow window;
                window.resize(width, 900);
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

    void dockToggleActionStaysSynchronized() {
        ffmpegpp::app::MainWindow window;
        window.show();
        QCoreApplication::processEvents();
        auto* dock = window.findChild<QDockWidget*>(QStringLiteral("properties_dock"));
        auto* action = window.findChild<QAction*>(QStringLiteral("view_toggle_properties"));
        QVERIFY(dock && action);
        QVERIFY(!dock->isVisible());
        action->trigger();
        QVERIFY(dock->isVisible());
        QVERIFY(action->isChecked());
        action->trigger();
        QVERIFY(!dock->isVisible());
        QVERIFY(!action->isChecked());
    }
};

QTEST_MAIN(MainWindowTest)
#include "main_window_test.moc"
