#include "main_window.h"
#include <QAction>
#include <QCoreApplication>
#include <QDir>
#include <QDockWidget>
#include <QFileInfo>
#include <QImage>
#include <QListWidget>
#include <QProcess>
#include <QProcessEnvironment>
#include <QStackedWidget>
#include <QtTest>
namespace {
double nonUniformPixelRatio(const QImage& image) {
    if (image.isNull() || image.width() <= 0 || image.height() <= 0) return 0.0;
    const QColor reference = image.pixelColor(0, 0); qsizetype changed = 0;
    const qsizetype total = static_cast<qsizetype>(image.width()) * image.height();
    for (int y = 0; y < image.height(); ++y) for (int x = 0; x < image.width(); ++x)
        if (image.pixelColor(x, y) != reference) ++changed;
    return static_cast<double>(changed) / static_cast<double>(total);
}
QListWidgetItem* itemForRoute(QListWidget* navigation, int route) {
    for (int row = 0; row < navigation->count(); ++row) { auto* item = navigation->item(row); if (item->data(Qt::UserRole).toInt() == route) return item; }
    return nullptr;
}
}
class ShellMainWindowTest final : public QObject {
    Q_OBJECT
private slots:
    void shell_navigation_routes() {
        ffmpegpp::app::MainWindow window; window.show(); QCoreApplication::processEvents();
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation")); auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        QVERIFY(navigation); QVERIFY(router); QCOMPARE(navigation->count(), 4);
        const QList<int> routes{4, 1, 2, 3}; const QStringList titles{QStringLiteral("FFmpeg++ - 节点编辑器"), QStringLiteral("FFmpeg++ - 队列"), QStringLiteral("FFmpeg++ - 配置库"), QStringLiteral("FFmpeg++ - 设置")};
        for (int row = 0; row < navigation->count(); ++row) { navigation->setCurrentRow(row); QCoreApplication::processEvents(); QCOMPARE(router->currentIndex(), routes.at(row)); QCOMPARE(window.windowTitle(), titles.at(row)); }
        window.setPluginsEnabled(true); QCoreApplication::processEvents(); QCOMPARE(navigation->count(), 5); navigation->setCurrentRow(4); QCoreApplication::processEvents(); QCOMPARE(router->currentIndex(), 5); QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 插件"));
    }
    void shell_plugin_default_hidden() {
        ffmpegpp::app::MainWindow window; auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation")); auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        QVERIFY(navigation); QVERIFY(router); QCOMPARE(navigation->count(), 4); QCOMPARE(router->count(), 5); QVERIFY(!itemForRoute(navigation, 5));
        window.setPluginsEnabled(true); QCoreApplication::processEvents(); QVERIFY(itemForRoute(navigation, 5)); QCOMPARE(router->count(), 6);
        window.setPluginsEnabled(false); QCoreApplication::processEvents(); QVERIFY(!itemForRoute(navigation, 5)); QCOMPARE(navigation->count(), 4); QCOMPARE(router->count(), 5);
    }
    void shell_dock_toggles() {
        ffmpegpp::app::MainWindow window; window.show(); QCoreApplication::processEvents();
        auto* properties = window.findChild<QDockWidget*>(QStringLiteral("properties_dock")); auto* library = window.findChild<QDockWidget*>(QStringLiteral("node_library_dock")); auto* propertiesAction = window.findChild<QAction*>(QStringLiteral("view_toggle_properties")); auto* libraryAction = window.findChild<QAction*>(QStringLiteral("view_toggle_node_library"));
        QVERIFY(properties && library && propertiesAction && libraryAction); QVERIFY(!properties->isVisible()); QVERIFY(!library->isVisible());
        const QList<QPair<QDockWidget*, QAction*>> pairs{{properties, propertiesAction}, {library, libraryAction}};
        for (const auto& pair : pairs) { pair.second->trigger(); QCoreApplication::processEvents(); QVERIFY(pair.first->isVisible()); QVERIFY(pair.second->isChecked()); pair.second->trigger(); QCoreApplication::processEvents(); QVERIFY(!pair.first->isVisible()); QVERIFY(!pair.second->isChecked()); }
    }
    void shell_screenshots() {
        const QString output = qEnvironmentVariable("FFMPEGPP_T3_ARTIFACTS"); QVERIFY2(!output.isEmpty(), "FFMPEGPP_T3_ARTIFACTS must point to this run's evidence directory"); QVERIFY(QDir().mkpath(output));
        ffmpegpp::app::MainWindow window; window.show(); QCoreApplication::processEvents();
        const QList<QPair<QSize, QString>> captures{{QSize(1440, 900), QStringLiteral("shell-1440x900.png")}, {QSize(1024, 768), QStringLiteral("shell-1024x768.png")}};
        for (const auto& capture : captures) { window.resize(capture.first); QCoreApplication::processEvents(); QTest::qWait(40); const QImage image = window.grab().toImage(); QCOMPARE(image.size(), capture.first); const double ratio = nonUniformPixelRatio(image); qInfo().noquote() << capture.second << "size=" << image.size() << "non_uniform_ratio=" << QString::number(ratio * 100.0, 'f', 2) + "%"; QVERIFY2(ratio > 0.01, "more than 1% screenshot pixels must differ from top-left pixel"); const QString path = QDir(output).filePath(capture.second); QVERIFY2(image.save(path, "PNG"), qPrintable(path)); QVERIFY(QFileInfo::exists(path)); QCOMPARE(QImage(path).size(), capture.first); }
    }
    void shell_smoke_exit() {
        const QString app = qEnvironmentVariable("FFMPEGPP_QT_APP"); QVERIFY2(!app.isEmpty(), "FFMPEGPP_QT_APP must point to ffmpegpp_qt"); QVERIFY2(QFileInfo::exists(app), qPrintable(app)); QProcess process; auto env = QProcessEnvironment::systemEnvironment(); env.insert(QStringLiteral("QT_QPA_PLATFORM"), QStringLiteral("offscreen")); process.setProcessEnvironment(env); process.start(app, {QStringLiteral("--smoke-exit")}); QVERIFY2(process.waitForFinished(10000), qPrintable(process.errorString())); QCOMPARE(process.exitStatus(), QProcess::NormalExit); QCOMPARE(process.exitCode(), 0);
    }
};
QTEST_MAIN(ShellMainWindowTest)
#include "shell_main_window_test.moc"
