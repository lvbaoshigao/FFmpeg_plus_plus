#include "app/main_window.h"
#include "theme/theme.h"
#include "app/editor_workspace.h"
#include "app/update_settings.h"
#include "app/maintenance_settings.h"
#include "app/network_runtime.h"
#include "canvas_view.h"
#include "app/editor_window.h"
#include <QAction>
#include <QApplication>
#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QCoreApplication>
#include <QImage>
#include <QTimer>
#include <cstdio>
namespace {
QSize parseSize(const QString& value, bool* ok) {
    const auto parts = value.split(QLatin1Char('x')); if (parts.size() != 2) { *ok = false; return {}; }
    bool widthOk = false, heightOk = false; const int width = parts.at(0).toInt(&widthOk); const int height = parts.at(1).toInt(&heightOk);
    *ok = widthOk && heightOk && width > 0 && height > 0; return *ok ? QSize(width, height) : QSize{};
}
}
int main(int argc, char* argv[]) {
    QCoreApplication::setAttribute(Qt::AA_DontUseNativeDialogs);
    QApplication application(argc, argv); application.setApplicationName(QStringLiteral("FFmpeg++")); application.setApplicationDisplayName(QStringLiteral("FFmpeg++")); application.setOrganizationName(QStringLiteral("FFmpeg++"));
    application.setDesktopFileName(QStringLiteral("ffmpegplusplus"));
    ffmpegpp::app::installApplicationLogCapture();
    ffmpegpp::theme::apply(application, ffmpegpp::theme::savedMode());
    QCommandLineParser parser; parser.setApplicationDescription(QStringLiteral("FFmpeg++ Qt6 desktop editor")); parser.addHelpOption();
    const QCommandLineOption smokeOption(QStringLiteral("smoke-exit"), QStringLiteral("Show the shell and exit successfully"));
    const QCommandLineOption screenshotOption({QStringLiteral("screenshot")}, QStringLiteral("Write a PNG screenshot to PATH"), QStringLiteral("path"));
    const QCommandLineOption sizeOption({QStringLiteral("size")}, QStringLiteral("Set window size as WIDTHxHEIGHT"), QStringLiteral("WxH"), QStringLiteral("1180x760"));
    const QCommandLineOption backendCheck(QStringLiteral("backend-check"), QStringLiteral("Verify the installed real C ABI backend with a ping"));
    const QCommandLineOption networkCheck(QStringLiteral("network-check"), QStringLiteral("Verify that the installed Qt TLS backend can load"));
    const QCommandLineOption openOption(QStringLiteral("open"),QStringLiteral("Open a saved JSON graph"),QStringLiteral("path"));
    const QCommandLineOption docksOption(QStringLiteral("show-docks"),QStringLiteral("Show editing panels"));
    parser.addOption(backendCheck);parser.addOption(networkCheck);parser.addOption(openOption);parser.addOption(docksOption);
    parser.addOption(smokeOption); parser.addOption(screenshotOption); parser.addOption(sizeOption); parser.process(application);
    if (parser.isSet(networkCheck)) {
        std::printf("%s\n", qPrintable(ffmpegpp::app::networkRuntimeSummary()));
        if (!QSslSocket::supportsSsl()) {
            std::fprintf(stderr, "%s\n", qPrintable(ffmpegpp::app::missingTlsRuntimeMessage()));
            return 7;
        }
        return 0;
    }
    bool sizeOk = false; const QSize requestedSize = parseSize(parser.value(sizeOption), &sizeOk); if (!sizeOk) { std::fprintf(stderr, "Invalid --size; expected WIDTHxHEIGHT\n"); return 2; }
    ffmpegpp::app::MainWindow window; window.resize(requestedSize); window.show(); application.processEvents();
    if (parser.isSet(openOption) && !window.editor()->openDocument(parser.value(openOption))) return 4;
    QWidget* captureWindow = &window;
    if (parser.isSet(openOption) || parser.isSet(docksOption)) {
        auto* editor = window.editorWindow();
        editor->resize(requestedSize);
        editor->show();
        editor->raise();
        editor->activateWindow();
        if (parser.isSet(docksOption)) {
            for (const auto* name : {"editor_action_toggle_node_library", "editor_action_toggle_properties"})
                editor->findChild<QAction*>(QLatin1String(name))->setChecked(true);
        }
        application.processEvents();
        window.editor()->canvas()->fitToContent();
        captureWindow = editor;
    }
    if(parser.isSet(backendCheck)){
        ffmpegpp::backend::CAbiBackend backend(window.editor()->backendPath().toStdString());
        if(!backend.init()){std::fprintf(stderr,"Backend init failed\n");return 5;}
        auto reply=backend.request(R"({"id":"installed-ping","action":"ping"})");
        const auto result=reply.get();
        if(!result.ok()){std::fprintf(stderr,"Backend ping failed\n");return 6;}
        std::printf("backend=%s\nresponse=%s\n",backend.libraryPath().c_str(),result.value()->json.c_str());
        return 0;
    }
    if (!parser.isSet(smokeOption) && !parser.isSet(screenshotOption))
        ffmpegpp::app::scheduleAutomaticUpdateCheck(&window);
    const QString screenshotPath = parser.value(screenshotOption);
    if (!screenshotPath.isEmpty()) {
        QTimer::singleShot(0, &application, [&application, captureWindow, screenshotPath] { application.processEvents(); const QImage image = captureWindow->grab().toImage(); if (image.isNull() || !image.save(screenshotPath, "PNG")) { application.exit(3); return; } application.exit(0); });
    } else if (parser.isSet(smokeOption)) { QTimer::singleShot(0, &application, &QCoreApplication::quit); }
    return application.exec();
}
