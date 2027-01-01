#include "json_qdebug.h"
#include "editor_window.h"
#include "editor_workspace.h"
#include "general_settings.h"
#include "home_page.h"
#include "home_search.h"
#include "main_window.h"
#include "project_media.h"
#include "property_panel.h"
#include "quick_mode.h"
#include "task_queue.h"
#include "task_queue_worker.h"
#include "task_image_filters.h"
#include "theme.h"

#include <QMenu>
#include <QPainter>

#include <QAction>
#include <QComboBox>
#include <QDesktopServices>
#include <QDir>
#include <QDragEnterEvent>
#include <QDragLeaveEvent>
#include <QMimeData>
#include <QFileDialog>
#include <QJsonDocument>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QProcess>
#include <QProgressBar>
#include <QPushButton>
#include <QScopeGuard>
#include <QScrollArea>
#include <QScrollBar>
#include <QSettings>
#include <QStandardPaths>
#include <QTableWidget>
#include <QTemporaryDir>
#include <QTimer>
#include <QUrl>
#include <QtTest>
#include <array>
#include <memory>

using namespace ffmpegpp;
using namespace ffmpegpp::app;
using Type = model::PipelineStepType;
using Media = model::MediaType;
using Json = model::Json;

namespace {
QuickSequence volume(double db) {
    auto sequence = emptyQuickSequence(Media::audio);
    auto node = createQuickConfigNode(Type::audioVolume, Media::audio).value();
    node.params["volume_db"] = db;
    sequence.steps.push_back({node, true});
    sequence.output.params = {{"naming_mode", "suffix"}, {"naming_value", "_out"}};
    return sequence;
}

bool canRunNative() {
    return !qEnvironmentVariableIsEmpty("FFMPEGPP_LIB") &&
        !QStandardPaths::findExecutable("ffmpeg").isEmpty() && !QStandardPaths::findExecutable("ffprobe").isEmpty();
}

bool generateAudio(const QString& path, int seconds = 1) {
    return QProcess::execute(QStringLiteral("ffmpeg"), {"-nostdin", "-v", "error", "-f", "lavfi", "-i",
        QStringLiteral("sine=frequency=440:sample_rate=44100:duration=%1").arg(seconds), "-c:a", "pcm_s16le", path}) == 0;
}
}

class OutputUrlRecorder final : public QObject {
    Q_OBJECT
public:
    QList<QUrl> urls;
public slots:
    void record(const QUrl& url) { urls.append(url); }
};

class WorkflowTests final : public QObject {
    Q_OBJECT
    QTemporaryDir config_;
private slots:
    void initTestCase() {
        QVERIFY(config_.isValid());
        QCoreApplication::setOrganizationName(QStringLiteral("ffmpegpp-workflow-tests"));
        QStandardPaths::setTestModeEnabled(true);
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, config_.path());
        QSettings::setPath(QSettings::IniFormat, QSettings::SystemScope, config_.filePath("system"));
    }
    void init() {
        QSettings settings;
        settings.clear(); settings.sync();
        QCOMPARE(settings.status(), QSettings::NoError);
        QVERIFY(applyApplicationLanguage("zh"));
    }
    void quickSequenceRoundTrip() {
        QTemporaryDir files;
        auto draft = volume(6);
        draft.name = QStringLiteral("人声");
        draft.steps.push_back({createQuickConfigNode(Type::audioReverse, Media::audio).value(), false});
        const auto path = files.filePath("volume.json");
        QString error;
        QVERIFY2(saveQuickSequenceFile(path, draft, &error), qPrintable(error));
        const auto loaded = loadQuickSequenceFile(path);
        QVERIFY2(loaded, qPrintable(loaded.errors.join('\n')));
        QVERIFY(quickSequenceToJson(*loaded.sequence) == quickSequenceToJson(draft));
        const auto graph = graphFromQuickSequence(*loaded.sequence);
        QVERIFY(graph);
        QCOMPARE(graph.graph->nodes.size(), 3u);
        const auto reopened = quickSequenceFromGraph(model::PipelineGraph::fromJson(graph.graph->toJson()));
        QVERIFY(reopened);
        QCOMPARE(reopened.sequence->name, draft.name);
        QVERIFY(!reopened.sequence->steps.back().enabled);
        const auto compiled = compileTaskGraph(*graph.graph, files.filePath("in.wav"), {});
        QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
        QCOMPARE(compiled.plans.first().steps.size(), 1);
        draft.steps.front().node.params["volume_db"] = 31;
        QVERIFY(!saveQuickSequenceFile(path, draft, &error));
        QVERIFY(!error.isEmpty());
        QVERIFY(quickSequenceToJson(*loadQuickSequenceFile(path).sequence) == quickSequenceToJson(*loaded.sequence));
        QVERIFY(!quickSequenceFromJson({{"quick_mode_version", 9}}));
        QVERIFY(!saveQuickSequenceFile({}, *loaded.sequence, &error));
    }
    void runtimeSettingsValidateAndRoundTrip() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto output = files.filePath("output");
        const auto temp = files.filePath("scratch");
        // This case round-trips explicit paths, even on builders with no FFmpeg installed.
        const auto ffmpeg = files.filePath("tools/ffmpeg");
        const auto ffprobe = files.filePath("tools/ffprobe");
        RuntimeSettings expected {ffmpeg, ffprobe, output, temp, 4};
        QSettings settings;
        QString error;
        QVERIFY2(saveRuntimeSettings(expected, settings, &error), qPrintable(error));
        QCOMPARE(loadRuntimeSettings(settings), expected);
        const auto resolved = resolvedRuntimePaths(expected);
        QCOMPARE(resolved.ffmpeg, QFileInfo(ffmpeg).absoluteFilePath());
        QCOMPARE(resolved.ffprobe, QFileInfo(ffprobe).absoluteFilePath());
        QCOMPARE(resolved.tempDirectory, temp);
        QCOMPARE(runtimePathParameters(expected).size(), 3u);
        const auto file = files.filePath("not-a-directory");
        QFile badTarget(file); QVERIFY(badTarget.open(QIODevice::WriteOnly)); badTarget.write("x"); badTarget.close();
        auto invalid = expected; invalid.defaultOutputDir = file;
        QVERIFY(!saveRuntimeSettings(invalid, settings, &error));
        QVERIFY(!error.isEmpty());
        invalid = expected; invalid.intermediateDir = QStringLiteral("bad\npath");
        QVERIFY(!saveRuntimeSettings(invalid, settings, &error));
        QCOMPARE(loadRuntimeSettings(settings), expected);
        QCOMPARE(effectiveTaskConcurrency(0), 4);
        QCOMPARE(effectiveTaskConcurrency(99), 8);
    }
    void runtimeDiagnosticsKeepDraftUntilExplicitSave() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const RuntimeSettings saved {files.filePath("saved/ffmpeg"), files.filePath("saved/ffprobe"),
                                     files.filePath("saved/output"), files.filePath("saved/temp"), 2};
        auto draft = saved;
        draft.ffmpegPath = files.filePath("draft/ffmpeg");
        draft.defaultOutputDir = files.filePath("draft/output");
        draft.intermediateDir = files.filePath("draft/temp");
        QVERIFY(saveRuntimeSettings(saved));

        // Exercise the asynchronous failure path even on builders with the real backend installed.
        const auto library = qgetenv("FFMPEGPP_LIB");
        const auto restoreLibrary = qScopeGuard([&] {
            if (library.isNull()) qunsetenv("FFMPEGPP_LIB");
            else qputenv("FFMPEGPP_LIB", library);
        });
        QVERIFY(qputenv("FFMPEGPP_LIB", files.filePath("missing-backend").toLocal8Bit()));
        EditorWorkspace editor;
        editor.commands()->setSelection({"output"});
        const auto previewDir = [&] {
            const auto* preview = editor.findChild<QLabel*>("output_path_preview");
            return preview ? QFileInfo(preview->text()).absolutePath() : QString{};
        };
        QCOMPARE(previewDir(), saved.defaultOutputDir);
        std::unique_ptr<QWidget> panel(createRuntimeSettingsPanel(&editor));
        auto* tool = panel->findChild<QLineEdit*>("settings_ffmpeg_path");
        auto* output = panel->findChild<QLineEdit*>("settings_default_output_dir");
        auto* temp = panel->findChild<QLineEdit*>("settings_intermediate_dir");
        auto* check = panel->findChild<QPushButton*>("settings_runtime_check");
        auto* features = panel->findChild<QPushButton*>("settings_runtime_features");
        auto* cancel = panel->findChild<QPushButton*>("settings_runtime_cancel");
        auto* save = panel->findChild<QPushButton*>("settings_runtime_save");
        auto* status = panel->findChild<QLabel*>("settings_runtime_status");
        QVERIFY(tool && output && temp && check && features && cancel && save && status);
        const auto typedPath = QStringLiteral("  %1  ").arg(draft.ffmpegPath);
        tool->setText(typedPath);
        output->setText(draft.defaultOutputDir);
        temp->setText(draft.intermediateDir);
        for (auto* diagnostic : {check, features}) {
            for (const bool cancelRequest : {false, true}) {
                diagnostic->click();
                QVERIFY(!save->isEnabled());
                QCOMPARE(loadRuntimeSettings(), saved);
                QCOMPARE(previewDir(), saved.defaultOutputDir);
                if (cancelRequest) {
                    cancel->click();
                    QVERIFY(!cancel->isEnabled());
                }
                QTRY_VERIFY(save->isEnabled());
                QVERIFY(status->text().contains(QStringLiteral("失败")));
                QCOMPARE(loadRuntimeSettings(), saved);
                QCOMPARE(previewDir(), saved.defaultOutputDir);
                QCOMPARE(tool->text(), typedPath);
                QVERIFY(panel->property("settingsPendingChanges").toBool());
            }
            // Only the draft is invalid. Path validation runs before the missing library is loaded.
            tool->setText(QStringLiteral("bad\npath"));
            diagnostic->click();
            QTRY_VERIFY(save->isEnabled());
            QVERIFY(status->text().contains(QStringLiteral("路径不能包含")));
            tool->setText(typedPath);
        }
        save->click();
        QTRY_VERIFY(save->isEnabled());
        QCOMPARE(loadRuntimeSettings(), draft);
        QCOMPARE(previewDir(), draft.defaultOutputDir);
        QVERIFY(!panel->property("settingsPendingChanges").toBool());
    }
    void explicitRelativeRuntimeToolsStayLocal() {
        RuntimeSettings paths;
        paths.ffmpegPath = QStringLiteral("./ffmpeg");
        paths.ffprobePath = QStringLiteral("tools/../ffprobe");
        const auto expectedFfmpeg = QDir::current().absoluteFilePath(QStringLiteral("ffmpeg"));
        const auto expectedProbe = QDir::current().absoluteFilePath(QStringLiteral("ffprobe"));
        const auto resolved = resolvedRuntimePaths(paths);
        QCOMPARE(resolved.ffmpeg, expectedFfmpeg);
        QCOMPARE(resolved.ffprobe, expectedProbe);
        QVERIFY(saveRuntimeSettings(paths));
        QCOMPARE(loadRuntimeSettings().ffmpegPath, expectedFfmpeg);
        QCOMPARE(loadRuntimeSettings().ffprobePath, expectedProbe);

        paths.ffmpegPath = QStringLiteral("ffmpeg");
        paths.ffprobePath = QStringLiteral("ffprobe");
        QVERIFY(saveRuntimeSettings(paths));
        QCOMPARE(loadRuntimeSettings(), paths);
    }
    void runtimeToolSelectionOnlySavesValidatedPair() {
#ifndef Q_OS_UNIX
        QSKIP("The local version fixtures use POSIX shell scripts.");
#else
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto ffmpeg = files.filePath("ffmpeg");
        const auto sibling = files.filePath("ffprobe");
        const auto custom = files.filePath("alternate/ffprobe");
        QVERIFY(QDir().mkpath(QFileInfo(custom).absolutePath()));
        const auto makeTool = [](const QString& path) {
            QFile file(path);
            const QByteArray script = "#!/bin/sh\necho '" + QFileInfo(path).fileName().toUtf8() + " version fixture-1'\n";
            return file.open(QIODevice::WriteOnly | QIODevice::NewOnly) && file.write(script) == script.size() &&
                   file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
        };
        QVERIFY(makeTool(ffmpeg));
        QVERIFY(makeTool(custom));
        const bool wasNonNative = QCoreApplication::testAttribute(Qt::AA_DontUseNativeDialogs);
        const auto restoreDialogs = qScopeGuard([wasNonNative] {
            QCoreApplication::setAttribute(Qt::AA_DontUseNativeDialogs, wasNonNative);
        });
        QCoreApplication::setAttribute(Qt::AA_DontUseNativeDialogs);
        for (const bool explicitProbe : {true, false}) {
            if (!explicitProbe) QVERIFY(makeTool(sibling));
            RuntimeSettings saved{files.filePath("old/ffmpeg"), files.filePath("old/ffprobe"),
                                  files.filePath("output"), files.filePath("scratch"), 3};
            QVERIFY(saveRuntimeSettings(saved));
            std::unique_ptr<QWidget> panel(createRuntimeSettingsPanel(nullptr));
            auto* tool = panel->findChild<QLineEdit*>("settings_ffmpeg_path");
            auto* probe = panel->findChild<QLineEdit*>("settings_ffprobe_path");
            auto* output = panel->findChild<QLineEdit*>("settings_default_output_dir");
            auto* temp = panel->findChild<QLineEdit*>("settings_intermediate_dir");
            auto* threads = panel->findChild<QWidget*>("settings_probe_threads");
            auto* browse = panel->findChild<QPushButton*>("settings_ffmpeg_path_browse");
            auto* save = panel->findChild<QPushButton*>("settings_runtime_save");
            QVERIFY(tool && probe && output && temp && threads && browse && save);
            QVERIFY(threads->setProperty("value", 5));
            const auto draftOutput = files.filePath("draft-output");
            // A file in the directory field must not block a tool-only change.
            const auto draftTemp = explicitProbe ? ffmpeg : files.filePath("draft-temp");
            output->setText(draftOutput);
            temp->setText(draftTemp);
            probe->setText(explicitProbe ? custom : QString{});
            tool->setText(ffmpeg);
            // Respond to the actual dialog's Show event, even without window-manager focus.
            struct PickFile final : QObject {
                QString path;
                bool eventFilter(QObject* watched, QEvent* event) override {
                    if (event->type() == QEvent::Show) {
                        if (auto* dialog = qobject_cast<QFileDialog*>(watched)) {
                            QMetaObject::invokeMethod(dialog, [dialog, path = path] {
                                dialog->selectFile(path);
                                QDialog* picker = dialog;
                                picker->accept();
                                if (picker->isVisible()) picker->reject();
                            }, Qt::QueuedConnection);
                        }
                    }
                    return false;
                }
            } picker;
            picker.path = ffmpeg;
            QCoreApplication::instance()->installEventFilter(&picker);
            browse->click();
            QCoreApplication::instance()->removeEventFilter(&picker);
            QTRY_VERIFY(save->isEnabled());
            saved.ffmpegPath = ffmpeg;
            saved.ffprobePath = explicitProbe ? custom : sibling;
            QCOMPARE(loadRuntimeSettings(), saved);
            QCOMPARE(probe->text(), saved.ffprobePath);
            QCOMPARE(output->text(), draftOutput);
            QCOMPARE(temp->text(), draftTemp);
            QCOMPARE(threads->property("value").toInt(), 5);
            QVERIFY(panel->property("settingsPendingChanges").toBool());
            temp->setText(saved.intermediateDir);
            save->click();
            saved.defaultOutputDir = draftOutput;
            saved.probeThreads = 5;
            QCOMPARE(loadRuntimeSettings(), saved);
            QVERIFY(!panel->property("settingsPendingChanges").toBool());
        }
#endif
    }
    void runtimeUninstallWithoutManagedToolsPreservesManualDraft() {
        // Isolate AppLocalDataLocation as well as QSettings. There is nothing to remove.
        const auto parent = QFileInfo(QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation)).dir();
        QVERIFY(parent.mkpath("."));
        QTemporaryDir files(parent.filePath("runtime-empty-XXXXXX"));
        QVERIFY(files.isValid());
        const auto original = QCoreApplication::applicationName();
        const auto restore = qScopeGuard([&] { QCoreApplication::setApplicationName(original); });
        QCoreApplication::setApplicationName(QFileInfo(files.path()).fileName());
        QCOMPARE(QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation), files.path());
        QVERIFY(!QFileInfo::exists(files.filePath("runtime")));
        const RuntimeSettings saved{files.filePath("manual/ffmpeg"), files.filePath("manual/ffprobe"),
                                    files.filePath("output"), files.filePath("scratch"), 2};
        QVERIFY(saveRuntimeSettings(saved));
        std::unique_ptr<QWidget> panel(createRuntimeSettingsPanel(nullptr));
        auto* tool = panel->findChild<QLineEdit*>("settings_ffmpeg_path");
        auto* output = panel->findChild<QLineEdit*>("settings_default_output_dir");
        auto* uninstall = panel->findChild<QPushButton*>("settings_runtime_uninstall");
        QVERIFY(tool && output && uninstall);
        const auto draftTool = files.filePath("other/ffmpeg");
        const auto draftOutput = files.filePath("other/output");
        tool->setText(draftTool);
        output->setText(draftOutput);
        uninstall->click();
        auto* confirmation = panel->findChild<QDialog*>("settings_runtime_uninstall_confirm");
        QVERIFY(confirmation);
        const auto buttons = confirmation->findChildren<QPushButton*>();
        QCOMPARE(buttons.size(), 2);
        // Cancel is the default, independent of platform ordering and language.
        for (auto* button : buttons) {
            if (button->isDefault()) continue;
            button->click();
            break;
        }
        QVERIFY(!uninstall->isEnabled());
        QTRY_VERIFY(uninstall->isEnabled());
        QCOMPARE(loadRuntimeSettings(), saved);
        QCOMPARE(tool->text(), draftTool);
        QCOMPARE(output->text(), draftOutput);
        QVERIFY(panel->property("settingsPendingChanges").toBool());
        QVERIFY(!QFileInfo::exists(files.filePath("runtime")));
    }
    void unsupportedGraphAndParameterBoundaries() {
        auto graph = graphFromQuickSequence(volume(0)).graph.value();
        graph.nodes.at(1).params["unexpected_effect"] = "speed";
        const auto unknown = compileTaskGraph(graph, "/data/in.wav", {});
        QVERIFY(!unknown.ok());
        QVERIFY(unknown.errors.join('\n').contains("unexpected_effect"));
        graph.nodes.at(1).params.erase("unexpected_effect");
        graph.nodes.at(1).params["volume_db"] = 35;
        QVERIFY(!compileTaskGraph(graph, "/data/in.wav", {}).ok());
        graph.nodes.at(1).params["volume_db"] = 0;
        graph.nodes.front().params["source_path"] = "/data/other.wav";
        QVERIFY(!compileTaskGraph(graph, "/data/in.wav", {}).ok());
        graph.nodes.front().params.erase("source_path");
        graph.nodes.back().params = {{"naming_mode", "custom"}, {"naming_value", "../bad.wav"}};
        const auto sanitized = compileTaskGraph(graph, "/data/in.wav", {});
        QVERIFY2(sanitized.ok(), qPrintable(sanitized.errors.join('\n')));
        QCOMPARE(QFileInfo(sanitized.plans.first().outputPath).fileName(), QStringLiteral("bad.wav"));
        QCOMPARE(QFileInfo(sanitized.plans.first().outputPath).absolutePath(), QFileInfo("/data/in.wav").absolutePath());
        auto video = emptyQuickSequence(Media::video);
        video.steps.push_back({createQuickConfigNode(Type::avProcess, Media::video).value()});
        const auto videoGraph = graphFromQuickSequence(video);
        QVERIFY(videoGraph);
        auto hostileOutput = *videoGraph.graph;
        hostileOutput.nodes.back().params["format"] = "../escape";
        QVERIFY(!compileTaskGraph(hostileOutput, "/data/input.mp4", {}).ok());
        auto crop = emptyQuickSequence(Media::video);
        auto cropNode = createQuickConfigNode(Type::videoCrop, Media::video).value();
        cropNode.params["crop_w"] = 10; cropNode.params["crop_h"] = 10;
        cropNode.params["crop_mode"] = "remove";
        crop.steps.push_back({cropNode});
        const auto cropGraph = graphFromQuickSequence(crop);
        QVERIFY(cropGraph);
        const auto cropResult = compileTaskGraph(*cropGraph.graph, "/data/input.mp4", {});
        QVERIFY(!cropResult.ok());
        QVERIFY(cropResult.errors.join('\n').contains("移除区域裁剪"));
        graph.nodes.back().params = Json::object();
        graph.extraFields["container_sources"] = Json::array();
        QVERIFY(!compileTaskGraph(graph, "/data/in.wav", {}).ok());
        graph.extraFields.clear();
        graph.connections.front().kind = "control";
        QVERIFY(!compileTaskGraph(graph, "/data/in.wav", {}).ok());
    }
    void fractionalClipDurationAllowsOnlyRoundingError() {
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", Type::start, Json{{"source_metadata", {{"duration", 1}}}});
        graph.nodes.emplace_back("first", Type::clip, Json{{"start_time", 0.1}, {"end_time", 0.3}});
        graph.nodes.emplace_back("second", Type::clip, Json{{"start_time", 0}, {"end_time", 0.2}});
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "source", "first"}, {"b", "first", "second"}, {"c", "second", "sink"}};
        EditorWorkspace editor;
        editor.commands()->setGraph(graph);
        const auto errors = editor.taskValidationErrors();
        QVERIFY2(errors.isEmpty(), qPrintable(errors.join('\n')));
        const auto compiled = compileTaskGraph(graph, "/data/in.mp4", {});
        QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
        QVERIFY(compiled.plans.first().steps.last().params.at("options").at("end_time") == 0.2);

        graph.nodes.at(2).params["end_time"] = 0.200001;
        editor.commands()->setGraph(graph);
        QVERIFY(editor.taskValidationErrors().join('\n').contains("源时长"));
        QVERIFY(compileTaskGraph(graph, "/data/in.mp4", {}).errors.join('\n').contains("源时长"));
    }
    void audioRangeUsesUpstreamDurationWithoutEditing() {
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", Type::start, Json{{"source_metadata", {{"duration", 6.5}}}});
        graph.nodes.emplace_back("clip", Type::clip, Json{{"start_time", 2}});
        graph.nodes.emplace_back("audio", Type::extractAudio, Json{{"extract_mode", "range"}, {"start_time", 1.25}});
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "source", "clip"}, {"b", "clip", "audio"}, {"c", "audio", "sink"}};
        const auto before = graph.toJson();
        EditorWorkspace editor;
        editor.commands()->setGraph(graph);
        const auto errors = editor.taskValidationErrors();
        QVERIFY2(errors.isEmpty(), qPrintable(errors.join('\n')));
        const auto compiled = compileTaskGraph(graph, "/data/in.mp4", {});
        QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
        const auto& plan = compiled.plans.first();
        QVERIFY(!plan.steps.first().params.at("options").contains("end_time"));
        const auto& options = plan.steps.last().params.at("options");
        QVERIFY(options.at("start_time") == 1.25 && options.at("end_time") == 4.5);
        QVERIFY(plan.sourceGraph == before && graph.toJson() == before && editor.commands()->graph().toJson() == before);

        graph.nodes.front().params.erase("source_metadata");
        QVERIFY(!compileTaskGraph(graph, "/data/in.mp4", {}).ok());
    }
    void mediaCropDefaultsRequireKnownDimensions() {
        for (const auto kind : {Media::video, Media::image}) {
            const auto media = model::mediaTypeName(kind);
            const auto path = kind == Media::video ? QStringLiteral("/data/in.mp4") : QStringLiteral("/data/in.png");
            model::PipelineGraph graph;
            graph.nodes.emplace_back("source", Type::start, Json{{"file_media_type", media}, {"source_metadata", {{"width", 640}, {"height", 360}}}});
            graph.nodes.emplace_back("crop", Type::mediaCrop, Json{{"media_type", media}});
            graph.nodes.emplace_back("sink", Type::output);
            graph.connections = {{"a", "source", "crop"}, {"b", "crop", "sink"}};
            if (kind == Media::video) graph.nodes.at(1).params["crop_w"] = 400;
            const auto before = graph.toJson();
            const auto compiled = compileTaskGraph(graph, path, {});
            QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
            const auto& params = compiled.plans.first().steps.first().params;
            if (kind == Media::video) QVERIFY(params.at("options").at("vf_filters").at(0) == "crop=400:360:0:0");
            else QVERIFY(params.at("args").at(6) == "crop=640:360:0:0");
            QVERIFY(graph.toJson() == before && compiled.plans.first().sourceGraph == before);
            graph.nodes.front().params["source_metadata"].erase("height");
            QVERIFY(!compileTaskGraph(graph, path, {}).ok());
            graph.nodes.front().params["source_metadata"]["height"] = 4294967656LL; // Must not narrow to 360.
            QVERIFY(!compileTaskGraph(graph, path, {}).ok());
        }
    }
    void batchChecksUpstreamCropBoundsWithoutEditing() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("in.mp4");
        const auto history = files.filePath("queue.json");
        const auto runtimeBackend = std::make_shared<backend::CAbiBackend>();
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", Type::start, Json{{"source_metadata", {{"width", 640}, {"height", 360}}}});
        graph.nodes.emplace_back("clip", Type::clip);
        graph.nodes.emplace_back("crop", Type::mediaCrop, Json{{"media_type", "video"}, {"crop_x", 240}, {"crop_w", 400}});
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "source", "clip"}, {"b", "clip", "crop"}, {"c", "crop", "sink"}};
        const auto before = graph.toJson();
        {
            TaskQueue queue(runtimeBackend, history);
            QString error;
            // The batch action calls enqueueGraph directly, with no editor validation.
            QVERIFY2(!queue.enqueueGraph(graph, path, &error).isEmpty(), qPrintable(error));
            QVERIFY(graph.toJson() == before);
            auto& crop = graph.nodes.at(2).params;
            crop["crop_x"] = 241;
            QVERIFY(queue.enqueueGraph(graph, path, &error).isEmpty());
            QVERIFY2(error.contains("源宽度"), qPrintable(error));
            crop["crop_x"] = 240;
            crop["crop_y"] = 1;
            QVERIFY(queue.enqueueGraph(graph, path, &error).isEmpty());
            QVERIFY2(error.contains("源高度"), qPrintable(error));
            QCOMPARE(queue.tasks().size(), 1);
        }
        TaskQueue restored(runtimeBackend, history);
        QCOMPARE(restored.tasks().size(), 1);
        const auto& task = restored.tasks().first();
        QVERIFY2(task.executable, qPrintable(task.error));
        QVERIFY(task.plan.sourceGraph == before);
        QVERIFY(task.plan.steps.last().params.at("options").at("vf_filters").at(0) == "crop=400:360:240:0");
    }
    void genericVideoPresetsAreOrderedAndAppliedOnce() {
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", Type::start, Json{{"file_media_type", "video"}});
        graph.nodes.emplace_back("scale", Type::mediaScale, Json{{"media_type", "video"}, {"scale_mode", "width"}, {"scale_width", 640}});
        graph.nodes.emplace_back("rotate", Type::mediaRotate, Json{{"media_type", "video"}, {"flip", "both"}, {"rotate", "90"}});
        graph.nodes.emplace_back("color", Type::mediaColor, Json{{"media_type", "video"}, {"presets", {"grayscale", "hue", "contrast", "brightness", "contrast"}},
            {"eq_contrast", 4}, {"eq_brightness", -.25}, {"hue_degrees", 30}});
        graph.nodes.emplace_back("sharp", Type::mediaSharpen, Json{{"media_type", "video"}, {"presets", {"sharpen", "denoise"}}, {"unsharp_amount", 1.25}});
        graph.nodes.emplace_back("neutral", Type::videoFilter, Json{{"presets", {"brightness", "saturation", "hue", "sharpen", "vignette", "gamma"}},
            {"vignette_angle", 0}, {"unsharp_amount", 0}});
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "source", "scale"}, {"b", "scale", "rotate"}, {"c", "rotate", "color"},
                             {"d", "color", "sharp"}, {"e", "sharp", "neutral"}, {"f", "neutral", "sink"}};
        const auto before = graph.toJson();
        const auto compiled = compileTaskGraph(graph, "/data/in.mp4", {});
        QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
        const auto& steps = compiled.plans.first().steps;
        QCOMPARE(steps.size(), 5);
        const auto filter = [&](int index) {
            return QString::fromStdString(steps.at(index).params.at("options").at("vf_filters").at(0).get<std::string>());
        };
        QCOMPARE(filter(0), "scale=640:-2");
        QCOMPARE(filter(1), "hflip,vflip,transpose=1");
        QCOMPARE(filter(2), "eq=brightness=-0.250,eq=contrast=4.000,hue=h=30.0,hue=s=0");
        QCOMPARE(filter(3), "hqdn3d=luma_spatial=6.00:chroma_spatial=6.00,unsharp=luma_msize_x=5:luma_msize_y=5:luma_amount=1.250");
        QCOMPARE(filter(4), "null");
        QVERIFY(graph.toJson() == before && compiled.plans.first().sourceGraph == before);
        graph.nodes.at(3).params["presets"].push_back("unsupported");
        QVERIFY(!compileTaskGraph(graph, "/data/in.mp4", {}).ok());
    }
    void absoluteImageScaleUsesIntegerFitAndValidatesBothAxes() {
        model::PipelineGraph graph;
        graph.nodes.emplace_back("src", Type::start, Json{{"file_media_type", "image"}});
        graph.nodes.emplace_back("size", Type::mediaScale, Json{{"media_type", "image"}, {"scale_mode", "absolute"}});
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "src", "size"}, {"b", "size", "sink"}};
        auto& p = graph.nodes[1].params;
        const auto compile = [&] { return compileTaskGraph(graph, "/data/in.png", {}); };
        QVERIFY(!compile().ok());
        p["target_h"] = 29;
        const auto height = compile();
        QVERIFY2(height.ok(), qPrintable(height.errors.join('\n')));
        const auto& settings = height.plans.first().steps.first().params.at("options");
        QVERIFY(!settings.contains("target_w"));
        QCOMPARE(task_detail::imageFilter(Type::imageScale, settings, 200, 100), "scale=58:29");
        for (const auto& bad : Json::array({0, -1, 1.5, 4294967297LL, "12", false})) {
            p["target_w"] = bad;
            QVERIFY(!compile().ok());
        }
        p["target_w"] = 120; p["target_h"] = 120;
        const auto checkFit = [&](const char* fit, int width, int height, const char* expected) {
            p["fit"] = fit;
            const auto compiled = compile();
            QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
            const auto& step = compiled.plans.first().steps.first();
            QVERIFY(step.action == "_image_filter" && step.params.at("operation") == "imageScale");
            QCOMPARE(task_detail::imageFilter(Type::imageScale, step.params.at("options"), width, height), expected);
        };
        checkFit("contain", 1920, 1080, "scale=120:67");
        checkFit("cover", 1920, 1080, "scale=214:120,crop=120:120:(iw-ow)/2:(ih-oh)/2");
        checkFit("fill", 1920, 1080, "scale=120:120");
        checkFit("inside", 32, 16, "scale=32:16");
        checkFit("outside", 1920, 1080, "scale=1920:1080");
        checkFit("outside", 32, 16, "scale=240:120");
        p["fit"] = "stretch";
        QVERIFY(!compile().ok());
        p["fit"] = "contain"; p.erase("target_h"); p["target_w"] = 2147483647;
        QVERIFY_THROWS_EXCEPTION(std::runtime_error, (void)task_detail::imageFilter(Type::imageScale, p, 1, 2));
    }
    void imageFormDefaultsAndCompatibility() {
        model::PipelineGraph graph;
        graph.nodes.emplace_back("src", Type::start, Json{{"file_media_type", "image"}});
        graph.nodes.emplace_back("op", Type::imageRotate);
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "src", "op"}, {"b", "op", "sink"}};
        auto& op = graph.nodes[1];
        const auto compile = [&] { return compileTaskGraph(graph, "/data/in.bmp", {}); };
        const auto check = [&](Type type, const QString& expected, const Json& params = Json::object()) {
            op.type = type; op.params = params;
            const auto before = graph.toJson();
            const auto result = compile();
            QVERIFY2(result.ok(), qPrintable(result.errors.join('\n')));
            QVERIFY(result.plans.first().sourceGraph == before && graph.toJson() == before);
            const auto& p = result.plans.first().steps.first().params;
            const auto effective = model::pipelineTypeFromName(p.at("operation").get<std::string>());
            QVERIFY(effective);
            QCOMPARE(task_detail::imageFilter(*effective, p.at("options")), expected);
        };
        check(Type::mediaRotate, "transpose=1", {{"media_type", "image"}});
        check(Type::imageScale, "scale='max(2,trunc(iw*1.000000/2)*2)':'max(2,trunc(ih*1.000000/2)*2)'");
        check(Type::imageNoise, "noise=alls=10:allf=u");
        check(Type::imageNoise, "noise=alls=20:allf=u", {{"noise_mode", "random"}, {"random_min", 20}, {"random_max", 20}});
        check(Type::imageBrightness, "eq=brightness=-0.4000", {{"brightness_mode", "range"}, {"range_min", -.4}, {"range_max", -.4}});
        check(Type::mediaSharpen, "unsharp=5:5:1.000:5:5:0", {{"media_type", "image"}});
        check(Type::imageDenoise, "nlmeans=s=3");
        check(Type::imageDenoise, "hqdn3d=3:3", {{"denoise_method", "hqdn3d"}});
        check(Type::imageChannelExtract, "colorchannelmixer=rr=1:gg=0:bb=0");
        for (const auto* method : {"gray", "isolate"})
            check(Type::imageChannelExtract, "format=rgba,extractplanes=g", {{"channel", "g"}, {"extract_method", method}});
        op.params["extract_method"] = "unknown";
        QVERIFY(!compile().ok());
        op.type = Type::mediaColor; op.params = {{"media_type", "image"}};
        const auto neutral = compile();
        QVERIFY(neutral.ok() && neutral.plans.first().steps.first().action == "_file_copy");
        op.params["contrast"] = 4;
        const auto contrast = compile();
        QVERIFY(contrast.ok() && contrast.plans.first().steps.first().params.at("args").at(6) == "eq=saturation=1:gamma=1:contrast=4");
        op.type = Type::imageCompress;
        for (const auto* format : {"keep", "jpeg"}) {
            op.params = {{"output_format", format}};
            const auto result = compile();
            QVERIFY(result.ok() && result.plans.first().outputPath.endsWith(".jpg"));
        }
        op.type = Type::imageConvert; op.params = {{"output_format", "ico"}};
        const auto ico = compile();
        QVERIFY(ico.ok() && ico.plans.first().steps.first().params.at("args").at(6) == "scale=256:256:force_original_aspect_ratio=decrease");
    }
    void savedImagePlansRebuildRandomSettingsAndLegacyArgv() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("queue.json");
        auto backend = std::make_shared<backend::CAbiBackend>();
        model::PipelineGraph graph;
        graph.nodes.emplace_back("src", Type::start, Json{{"file_media_type", "image"}});
        graph.nodes.emplace_back("fx", Type::imageRotate, Json{{"rotate_mode", "random"}});
        graph.nodes.emplace_back("out", Type::output);
        graph.connections = {{"a", "src", "fx"}, {"b", "fx", "out"}};
        {
            TaskQueue queue(backend, path);
            for (const auto& name : {"random.png", "changed.png"})
                QCOMPARE(queue.enqueueGraph(graph, files.filePath(name)).size(), 1);
            graph.nodes[1].type = Type::imageAdjust; graph.nodes[1].params = Json::object();
            for (const auto& name : {"old.png", "invalid.png"})
                QCOMPARE(queue.enqueueGraph(graph, files.filePath(name)).size(), 1);
        }
        QFile file(path);
        QVERIFY(file.open(QIODevice::ReadOnly));
        auto history = Json::parse(file.readAll().toStdString());
        file.close();
        auto& tasks = history["tasks"];
        tasks[1]["steps"][0]["params"]["options"]["random_max"] = 45;
        for (int i : {2, 3}) {
            auto& step = tasks[i]["steps"][0];
            auto& p = step["params"];
            step["action"] = "_ffmpeg";
            p["args"] = Json::array({"-hide_banner", "-nostdin", "-y", "-i", p.at("input"), "-vf",
                                     "eq=saturation=1:gamma=1:contrast=1", "-frames:v", "1", p.at("output")});
        }
        tasks[3]["steps"][0]["params"]["args"][6] = "null";
        QVERIFY(file.open(QIODevice::WriteOnly | QIODevice::Truncate));
        const auto bytes = QByteArray::fromStdString(history.dump());
        QCOMPARE(file.write(bytes), bytes.size());
        file.close();
        TaskQueue restored(backend, path);
        const auto& saved = restored.tasks();
        QCOMPARE(saved.size(), 4);
        QVERIFY(saved[0].executable && saved[0].plan.steps.first().action == "_image_filter");
        QVERIFY(!saved[1].executable && saved[1].status == TaskStatus::failed);
        QVERIFY(saved[2].executable && saved[2].plan.steps.first().action == "_ffmpeg");
        QVERIFY(!saved[3].executable && saved[3].status == TaskStatus::failed);
    }
    void nativeImageChainMeasuresEachInputAndExtractsRealPixels() {
        if (!canRunNative()) QSKIP("Requires FFMPEGPP_LIB and FFmpeg tools");
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto input = files.filePath("图 100%.png");
        QImage original(80, 40, QImage::Format_RGB32);
        QPainter painter(&original);
        painter.fillRect(0, 0, 40, 20, QColor(35, 93, 11));
        painter.fillRect(40, 0, 40, 20, QColor(16, 195, 165));
        painter.fillRect(0, 20, 40, 20, QColor(253, 222, 95));
        painter.fillRect(40, 20, 40, 20, QColor(210, 42, 80));
        painter.end();
        QVERIFY(original.save(input));
        QFile source(input);
        QVERIFY(source.open(QIODevice::ReadOnly));
        const auto bytes = source.readAll();
        source.close();
        model::PipelineGraph graph;
        graph.nodes.emplace_back("src", Type::start, Json{{"file_media_type", "image"}});
        graph.nodes.emplace_back("turn", Type::mediaRotate, Json{{"media_type", "image"}});
        graph.nodes.emplace_back("size", Type::mediaScale, Json{{"media_type", "image"}, {"scale_mode", "absolute"}, {"target_w", 14}});
        graph.nodes.emplace_back("green", Type::imageChannelExtract, Json{{"channel", "g"}, {"extract_method", "gray"}});
        graph.nodes.emplace_back("channel", Type::output);
        graph.nodes.emplace_back("cover", Type::imageScale, Json{{"scale_mode", "absolute"}, {"target_w", 32}, {"target_h", 32}, {"fit", "cover"}});
        graph.nodes.emplace_back("noise", Type::imageNoise);
        graph.nodes.emplace_back("light", Type::imageBrightness, Json{{"brightness", .05}});
        graph.nodes.emplace_back("denoise", Type::imageDenoise);
        graph.nodes.emplace_back("sharpen", Type::mediaSharpen, Json{{"media_type", "image"}});
        graph.nodes.emplace_back("convert", Type::imageConvert, Json{{"output_format", "bmp"}});
        graph.nodes.emplace_back("square", Type::output);
        graph.nodes.emplace_back("neutral", Type::mediaColor, Json{{"media_type", "image"}});
        graph.nodes.emplace_back("copy", Type::output);
        graph.connections = {{"a", "src", "turn"}, {"b", "turn", "size"}, {"c", "size", "green"}, {"d", "green", "channel"},
            {"e", "src", "cover"}, {"f", "cover", "noise"}, {"g", "noise", "light"}, {"h", "light", "denoise"},
            {"i", "denoise", "sharpen"}, {"j", "sharpen", "convert"}, {"k", "convert", "square"},
            {"l", "src", "neutral"}, {"m", "neutral", "copy"}};
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), files.filePath("queue.json"));
        QString error;
        QVERIFY2(queue.enqueueGraph(graph, input, &error).size() == 3, qPrintable(error));
        queue.startAll();
        QTRY_VERIFY_WITH_TIMEOUT(!queue.isScheduling(), 30000);
        for (const auto& task : queue.tasks()) {
            QVERIFY2(task.status == TaskStatus::completed, qPrintable(task.error));
            QVERIFY(task.plan.outputPath != input);
            const QImage output(task.plan.outputPath);
            if (task.plan.outputNodeId == "channel") {
                QCOMPARE(output.size(), QSize(14, 28));
                for (const auto& [pos, gray] : std::array<std::pair<QPoint, int>, 4>{{
                    {{10, 6}, 93}, {{10, 21}, 195}, {{3, 6}, 222}, {{3, 21}, 42}}})
                    QCOMPARE(output.pixelColor(pos).rgb(), qRgb(gray, gray, gray));
                const auto root = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
                if (!root.isEmpty()) {
                    QDir folder(QDir(root).filePath("image"));
                    QVERIFY(folder.mkpath("."));
                    QVERIFY(original.save(folder.filePath("source.png")));
                    QVERIFY(output.save(folder.filePath("green.png")));
                }
            } else if (task.plan.outputNodeId == "square") {
                QCOMPARE(output.size(), QSize(32, 32));
                QVERIFY(task.plan.outputPath.endsWith(".bmp"));
            } else {
                QCOMPARE(task.plan.outputNodeId, "copy");
                QFile copy(task.plan.outputPath);
                QVERIFY(copy.open(QIODevice::ReadOnly));
                QCOMPARE(copy.readAll(), bytes);
            }
        }
        QVERIFY(source.open(QIODevice::ReadOnly));
        QCOMPARE(source.readAll(), bytes);
    }
    void overlayBypassKeepsTheFinalStepAndNativeWatermarkPosition() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto input = files.filePath("sample.mp4"), logo = files.filePath("a b.png");
        model::PipelineGraph graph;
        graph.nodes.emplace_back("src", Type::start, Json{{"file_media_type", "video"}});
        graph.nodes.emplace_back("logo", Type::mediaOverlay, Json{{"media_type", "video"}, {"overlay_path", " "}});
        graph.nodes.emplace_back("out", Type::output);
        graph.connections = {{"a", "src", "logo"}, {"b", "logo", "out"}};
        const auto empty = compileTaskGraph(graph, input, {});
        QVERIFY(empty.ok() && empty.plans.first().steps.first().action == "_file_copy");
        graph.nodes.emplace_back("empty", Type::videoOverlay);
        graph.connections = {{"a", "src", "logo"}, {"b", "logo", "empty"}, {"c", "empty", "out"}};
        graph.nodes[1].params = {{"media_type", "video"}, {"overlay_path", logo.toStdString()}, {"margin", 12},
            {"position", "top-right"}, {"overlay_scale", 50}, {"opacity", .5}};
        const auto result = compileTaskGraph(graph, input, {});
        QVERIFY2(result.ok(), qPrintable(result.errors.join('\n')));
        const auto& plan = result.plans.first();
        QCOMPARE(plan.steps.size(), 1);
        const auto& params = plan.steps.first().params;
        QVERIFY(params.at("output") == plan.outputPath.toStdString());
        QVERIFY(params.at("options").at("overlay_input") == logo.toStdString());
        QVERIFY(params.at("options").at("vf_filters").at(0) ==
            "[1:v]scale=iw*0.5000:-2,format=rgba,colorchannelmixer=aa=0.500[ovr];[0:v][ovr]overlay=W-w-12:12[v]");
        if (!canRunNative()) QSKIP("Requires FFMPEGPP_LIB and FFmpeg tools");
        QImage artwork(32, 32, QImage::Format_RGB32);
        artwork.fill(Qt::white);
        QVERIFY(artwork.save(logo));
        QCOMPARE(QProcess::execute("ffmpeg", {"-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=black:size=128x96:rate=6:duration=1",
            "-c:v", "mpeg4", input}), 0);
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), files.filePath("queue.json"));
        QString error;
        QVERIFY2(queue.enqueueGraph(graph, input, &error).size() == 1, qPrintable(error));
        queue.startAll();
        QTRY_VERIFY_WITH_TIMEOUT(!queue.isScheduling(), 30000);
        const auto& task = queue.tasks().first();
        QVERIFY2(task.status == TaskStatus::completed, qPrintable(task.error));
        QProcess decode;
        decode.start("ffmpeg", {"-nostdin", "-v", "error", "-i", task.plan.outputPath, "-frames:v", "1", "-pix_fmt", "gray", "-f", "rawvideo", "pipe:1"});
        QVERIFY(decode.waitForFinished(10000));
        QCOMPARE(decode.exitCode(), 0);
        const auto frame = decode.readAllStandardOutput();
        QCOMPARE(frame.size(), 128 * 96);
        const auto pixel = [&](int x, int y) { return static_cast<unsigned char>(frame.at(y * 128 + x)); };
        QVERIFY(qAbs(pixel(108, 20) - 128) < 12);
        QVERIFY(pixel(94, 20) < 10 && pixel(122, 20) < 10 && pixel(108, 32) < 10);
    }
    void nativeVideoTransformAndAudioRange() {
        if (!canRunNative()) QSKIP("Requires FFMPEGPP_LIB and FFmpeg tools");
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto input = files.filePath("sample.mp4");
        QCOMPARE(QProcess::execute("ffmpeg", {"-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=128x96:rate=6:duration=4",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=4", "-c:v", "mpeg4", "-c:a", "aac", input}), 0);
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", Type::start, Json{{"file_media_type", "video"}});
        graph.nodes.emplace_back("turn", Type::mediaRotate, Json{{"media_type", "video"}, {"flip", "hflip"}, {"rotate", "90"}});
        graph.nodes.emplace_back("mono", Type::mediaColor, Json{{"media_type", "video"}, {"presets", {"grayscale"}}});
        graph.nodes.emplace_back("video", Type::output, Json{{"naming_mode", "suffix"}, {"naming_value", "_mono"}});
        graph.nodes.emplace_back("extract", Type::extractAudio, Json{{"extract_mode", "range"}, {"start_time", "00:00:01.250"},
            {"end_time", "00:02,5"}, {"audio_codec", "aac"}});
        graph.nodes.emplace_back("audio", Type::output);
        graph.connections = {{"a", "source", "turn"}, {"b", "turn", "mono"}, {"c", "mono", "video"},
                             {"d", "source", "extract"}, {"e", "extract", "audio"}};
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), files.filePath("queue.json"));
        QString error;
        const auto ids = queue.enqueueGraph(graph, input, &error);
        QVERIFY2(ids.size() == 2, qPrintable(error));
        queue.startAll();
        QTRY_VERIFY_WITH_TIMEOUT(!queue.isScheduling(), 30000);
        for (const auto& task : queue.tasks()) {
            QVERIFY2(task.status == TaskStatus::completed, qPrintable(task.error));
            const auto result = probeRuntimePath(queue.runtimeBackend(), task.plan.outputPath, task.plan.runtime);
            QVERIFY2(result.at("success") == true, result.dump().c_str());
            const auto& data = result.at("data");
            if (task.plan.outputNodeId == "audio") {
                QVERIFY(data.at("media_type") == "audio");
                QVERIFY2(qAbs(data.at("duration").get<double>() - 1.25) < 0.1, data.dump().c_str());
                continue;
            }
            QCOMPARE(task.plan.outputNodeId, "video");
            QVERIFY2(data.at("width") == 96 && data.at("height") == 128, data.dump().c_str());
            QProcess decode;
            decode.start("ffmpeg", {"-nostdin", "-v", "error", "-i", task.plan.outputPath, "-frames:v", "1", "-pix_fmt", "yuv420p", "-f", "rawvideo", "pipe:1"});
            QVERIFY(decode.waitForFinished(10000));
            QCOMPARE(decode.exitCode(), 0);
            const auto frame = decode.readAllStandardOutput();
            constexpr int pixels = 96 * 128;
            QCOMPARE(frame.size(), pixels * 3 / 2);
            // Both chroma planes must be neutral on the grayscale output.
            for (int i = pixels; i < frame.size(); ++i) QVERIFY(qAbs(static_cast<unsigned char>(frame[i]) - 128) <= 2);
        }
    }
    void transformedCropDoesNotReuseSourceDimensions() {
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", Type::start, Json{{"source_metadata", {{"width", 320}, {"height", 180}}}});
        graph.nodes.emplace_back("scale", Type::videoGeometry, Json{{"scale_mode", "width"}, {"scale_width", 640}});
        graph.nodes.emplace_back("crop", Type::mediaCrop, Json{{"media_type", "video"}, {"crop_w", 400}});
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "source", "scale"}, {"b", "scale", "crop"}, {"c", "crop", "sink"}};
        QVERIFY(!compileTaskGraph(graph, "/data/in.mp4", {}).ok());
        graph.nodes.at(2).params["crop_h"] = 200;
        const auto compiled = compileTaskGraph(graph, "/data/in.mp4", {});
        QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
    }
    void batchChecksUpstreamClipDurationWithoutEditing() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        QSettings settings;
        EditorWorkspace editor;
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        Json items = Json::array();
        const Json metadata{{"media_type", "video"}, {"duration", 10}};
        for (const int end : {5, 4}) {
            const auto id = QStringLiteral("clip-%1").arg(end);
            QFile input(files.filePath(id + ".mp4"));
            QVERIFY(input.open(QIODevice::WriteOnly));
            input.close();
            const QFileInfo source(input);
            const auto path = source.canonicalFilePath();
            items.push_back({{"id", id.toStdString()}, {"path", path.toStdString()}, {"state", "ready"},
                             {"metadata", metadata}, {"size", source.size()}, {"modified", source.lastModified().toMSecsSinceEpoch()}});
            model::PipelineGraph graph;
            graph.documentId = id.toStdString();
            graph.nodes.emplace_back("source", Type::start, Json{{"source_path", path.toStdString()}, {"filepath", path.toStdString()},
                {"filename", source.fileName().toStdString()}, {"file_media_type", "video"}, {"source_metadata", metadata}});
            // Storage order need not match the data flow.
            graph.nodes.emplace_back("clip-two", Type::clip, Json{{"start_time", 0}, {"end_time", end}});
            graph.nodes.emplace_back("clip-one", Type::clip, Json{{"start_time", 1}, {"end_time", 5}});
            graph.nodes.emplace_back("sink", Type::output);
            graph.connections = {{"a", "source", "clip-one"}, {"b", "clip-one", "clip-two"}, {"c", "clip-two", "sink"}};
            if (end == 5) { // A shared invalid prefix should be diagnosed only once.
                graph.nodes.emplace_back("second-sink", Type::output);
                graph.connections.emplace_back("d", "clip-two", "second-sink");
            }
            const auto before = graph.toJson();
            settings.setValue("project/mediaGraphs/" + id, QByteArray::fromStdString(before.dump()));
            editor.commands()->setGraph(graph);
            const auto errors = editor.taskValidationErrors();
            const auto compiled = compileTaskGraph(graph, path, {});
            if (end == 5) {
                QVERIFY(compiled.plans.isEmpty());
                for (const auto& diagnostics : {errors, compiled.errors}) {
                    QCOMPARE(diagnostics.size(), 1);
                    QVERIFY(diagnostics.first().contains("clip-two"));
                    QVERIFY(diagnostics.first().contains(QStringLiteral("4 秒")));
                }
            } else {
                QVERIFY2(errors.isEmpty(), qPrintable(errors.join('\n')));
                QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
            }
            QVERIFY(graph.toJson() == before);
            QVERIFY(editor.commands()->graph().toJson() == before);
        }
        settings.setValue(project_media::itemsKey, QByteArray::fromStdString(Json{{"version", 1}, {"items", items}}.dump()));
        const auto rejected = settings.value("project/mediaGraphs/clip-5").toByteArray();
        const auto accepted = settings.value("project/mediaGraphs/clip-4").toByteArray();
        std::unique_ptr<QWidget> page(createProjectWorkflowPage(&editor, nullptr, [] {}, &queue, {}));
        auto* batch = page->findChild<QAction*>("queue_add_all");
        auto* status = page->findChild<QLabel*>("project_media_status");
        QVERIFY(batch && status);
        batch->trigger();
        QVERIFY2(status->text().contains("clip-5.mp4") && status->text().contains(QStringLiteral("4 秒")), qPrintable(status->text()));
        QCOMPARE(queue.tasks().size(), 1);
        QVERIFY(queue.tasks().first().plan.sourceGraph == Json::parse(accepted.toStdString()));
        QCOMPARE(settings.value("project/mediaGraphs/clip-5").toByteArray(), rejected);
        QCOMPARE(settings.value("project/mediaGraphs/clip-4").toByteArray(), accepted);
    }
    void transformedDurationStaysUnknown() {
        model::PipelineGraph graph;
        graph.nodes.emplace_back("source", Type::start, Json{{"source_metadata", {{"duration", 10}}}});
        graph.nodes.emplace_back("slow", Type::speed, Json{{"speed", 0.5}});
        graph.nodes.emplace_back("open", Type::clip);
        graph.nodes.emplace_back("clip", Type::clip, Json{{"start_time", 0}, {"end_time", 15}});
        graph.nodes.emplace_back("sink", Type::output);
        graph.connections = {{"a", "source", "slow"}, {"b", "slow", "open"}, {"c", "open", "clip"}, {"d", "clip", "sink"}};
        EditorWorkspace editor;
        editor.commands()->setGraph(graph);
        const auto errors = editor.taskValidationErrors();
        QVERIFY2(errors.isEmpty(), qPrintable(errors.join('\n')));
        const auto compiled = compileTaskGraph(graph, "/data/video.mp4", {});
        QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
    }
    void rejectIgnoredParametersAndSupportTrimModes() {
        auto audio = graphFromQuickSequence(volume(0)).graph.value();
        auto compile = [&] { return compileTaskGraph(audio, "/data/in.wav", {}); };
        audio.nodes.back().params["format"] = "mkv";
        QVERIFY(!compile().ok());
        audio.nodes.back().params.erase("format");
        audio.nodes.back().params["naming_mode"] = "invalid";
        QVERIFY(!compile().ok());
        audio.nodes.back().params["naming_mode"] = "keep";
        audio.nodes.front().params["source_path"] = false;
        QVERIFY(!compile().ok());
        audio.nodes.front().params.erase("source_path");
        audio.connections.front().extraFields["condition"] = false;
        QVERIFY(!compile().ok());
        audio.connections.front().extraFields.clear();
        audio.extraFields["future_execution_policy"] = "custom";
        QVERIFY(!compile().ok());
        audio.extraFields.clear();
        QVERIFY(compile().ok());
        auto sequence = emptyQuickSequence(Media::audio);
        sequence.steps.push_back({createQuickConfigNode(Type::audioSilenceTrim, Media::audio).value()});
        for (const auto& mode : {QStringLiteral("start"), QStringLiteral("end"), QStringLiteral("both")}) {
            sequence.steps.front().node.params["mode"] = mode.toStdString();
            const auto graph = graphFromQuickSequence(sequence);
            QVERIFY(graph);
            const auto trimmed = compileTaskGraph(*graph.graph, "/data/in.wav", {});
            QVERIFY2(trimmed.ok(), qPrintable(trimmed.errors.join(' ')));
            const auto& filters = trimmed.plans.first().steps.first().params.at("options").at("af_filters");
            const auto expression = QString::fromStdString(filters.dump());
            QCOMPARE(expression.count("start_periods"), mode == "both" ? 2 : 1);
            QCOMPARE(expression.contains("areverse"), mode != "start");
            QVERIFY(!expression.contains("stop_periods=-1")); // Never remove internal pauses.
        }
    }
    void quickPageActionsReflowWithoutEmptySlots() {
        theme::apply(*qApp, theme::Mode::gray);
        EditorWorkspace editor;
        QString error;
        QVERIFY2(applyQuickSequence(&editor, volume(2), &error), qPrintable(error));
        std::unique_ptr<QWidget> page(createQuickModePage(&editor));
        auto* next = page->findChild<QPushButton*>("quick_mode_next");
        auto* back = page->findChild<QPushButton*>("quick_mode_back");
        auto* availableRow = page->findChild<QWidget*>("quick_mode_available_row");
        auto* available = page->findChild<QComboBox*>("quick_mode_available_steps");
        auto* availableLabel = page->findChild<QLabel*>("quick_mode_available_label");
        QVERIFY(next && back && availableRow && available && availableLabel);
        page->show();
        for (const auto& language : {QStringLiteral("zh"), QStringLiteral("en")}) {
            QVERIFY(applyApplicationLanguage(language));
            for (const int width : {1180, 760}) {
                page->resize(width, 700);
                for (const int stage : {1, 2, 1}) {
                    if (page->property("quickModeStage").toInt() != stage)
                        (stage == 2 ? next : back)->click();
                    QCoreApplication::processEvents();
                    QCOMPARE(availableRow->isVisible(), stage == 1);
                    if (stage == 1) {
                        QCOMPARE(availableLabel->buddy(), available);
                        QTRY_VERIFY(availableLabel->geometry().bottom() < available->y());
                        QTRY_COMPARE(available->width(), availableRow->contentsRect().width());
                        QVERIFY(availableRow->rect().contains(available->geometry()));
                        const QRect inPage(available->mapTo(page.get(), QPoint()), available->size());
                        QVERIFY(page->rect().contains(inPage));
                    }
                    auto* group = next->parentWidget();
                    auto buttons = group->findChildren<QPushButton*>(QString(), Qt::FindDirectChildrenOnly);
                    buttons.erase(std::remove_if(buttons.begin(), buttons.end(), [](auto* button) { return !button->isVisible(); }), buttons.end());
                    std::sort(buttons.begin(), buttons.end(), [](auto* a, auto* b) {
                        return a->y() == b->y() ? a->x() < b->x() : a->y() < b->y();
                    });
                    QVERIFY(!buttons.isEmpty());
                    int previousY = -1, previousRight = -1;
                    for (auto* button : buttons) {
                        QVERIFY(group->rect().contains(button->geometry()));
                        QVERIFY(button->width() >= button->minimumSizeHint().width());
                        if (button->y() != previousY) QCOMPARE(button->x(), 0);
                        else QVERIFY(button->x() - previousRight <= 10);
                        previousY = button->y();
                        previousRight = button->geometry().right();
                    }
                    QTRY_VERIFY2(group->height() <= group->heightForWidth(group->width()) + 2,
                        qPrintable(QStringLiteral("group %1x%2, expected %3; language %4, stage %5")
                            .arg(group->width()).arg(group->height()).arg(group->heightForWidth(group->width())).arg(language).arg(stage)));
                    const auto directory = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
                    if (!directory.isEmpty()) {
                        QVERIFY(QDir().mkpath(directory));
                        QVERIFY(page->grab().save(directory + QStringLiteral("/quick-%1-%2-stage%3.png").arg(language).arg(width).arg(stage)));
                    }
                }
            }
        }
    }

    void quickPageStagesAreExplicit() {
        EditorWorkspace editor;
        std::unique_ptr<QWidget> page(createQuickModePage(&editor));
        QVERIFY(page);
        QCOMPARE(page->property("quickModeStage").toInt(), 1);
        auto* list = page->findChild<QListWidget*>("quick_mode_steps");
        auto* available = page->findChild<QComboBox*>("quick_mode_available_steps");
        auto* add = page->findChild<QPushButton*>("quick_mode_add");
        auto* next = page->findChild<QPushButton*>("quick_mode_next");
        auto* back = page->findChild<QPushButton*>("quick_mode_back");
        auto* apply = page->findChild<QPushButton*>("quick_mode_apply");
        auto* enqueue = page->findChild<QPushButton*>("quick_mode_apply_enqueue");
        QVERIFY(list && available && add && next && back && apply && enqueue);
        QVERIFY(!next->isEnabled());
        QVERIFY(available->findData(static_cast<int>(Type::speed)) >= 0);
        available->setCurrentIndex(available->findData(static_cast<int>(Type::speed)));
        const QPersistentModelIndex speed(available->model()->index(available->currentIndex(), 0));
        auto* form = page->findChild<widgets::PropertyPanel*>("quick_mode_parameters");
        QVERIFY(form);
        const int revision = form->revision();
        list->setCurrentRow(0);
        QCOMPARE(form->revision(), revision + 1);
        list->setCurrentRow(1);
        QCOMPARE(form->revision(), revision + 2);
        auto* hint = form->findChild<QLabel*>("properties_hint");
        QVERIFY(hint && hint->isHidden());
        QVERIFY(speed.isValid());
        QCOMPARE(available->currentData().toInt(), static_cast<int>(Type::speed));
        add->click();
        QCOMPARE(list->count(), 3);
        next->click();
        QCOMPARE(page->property("quickModeStage").toInt(), 2);
        QVERIFY(apply->isEnabled());
        QVERIFY(!enqueue->isEnabled());
        back->click();
        QCOMPARE(page->property("quickModeStage").toInt(), 1);
        QVERIFY(!apply->isEnabled());
        QVERIFY(list->isEnabled());
    }
    void audioRangeIsCompiled() {
        auto sequence = emptyQuickSequence();
        auto step = createQuickConfigNode(Type::extractAudio, Media::video).value();
        step.params["extract_mode"] = "range";
        step.params["start_time"] = 1.25;
        step.params["end_time"] = 2.5;
        sequence.steps.push_back({step});
        auto graph = graphFromQuickSequence(sequence);
        QVERIFY(graph);
        const auto compiled = compileTaskGraph(*graph.graph, "/data/a.mp4", {});
        QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
        const auto& options = compiled.plans.first().steps.first().params.at("options");
        QVERIFY(options.contains("start_time") && options.contains("end_time"));
        QCOMPARE(options.at("start_time").get<double>(), 1.25);
        QCOMPARE(options.at("end_time").get<double>(), 2.5);
        graph.graph->nodes.at(1).params["end_time"] = 1;
        QVERIFY(!compileTaskGraph(*graph.graph, "/data/a.mp4", {}).ok());
    }
    void importedAudioExtractionMatchesEditorAndQuickMode() {
        EditorWorkspace editor;
        auto sequence = emptyQuickSequence(Media::video);
        sequence.steps.push_back({createQuickConfigNode(Type::extractAudio, Media::video).value()});
        auto& params = sequence.steps.front().node.params;
        for (const auto* mode : {"clip", "range"}) {
            params = {{"extract_mode", mode}, {"start_time", "00:01:02,25"}, {"end_time", "1:07.5"}};
            auto built = graphFromQuickSequence(sequence);
            QVERIFY2(built, qPrintable(built.errors.join('\n')));
            auto& graph = *built.graph;
            const auto before = graph.toJson();
            editor.commands()->setGraph(graph);
            QVERIFY2(editor.taskValidationErrors().isEmpty(), qPrintable(editor.taskValidationErrors().join('\n')));
            const auto compiled = compileTaskGraph(graph, "/data/in.mp4", {});
            QVERIFY2(compiled.ok(), qPrintable(compiled.errors.join('\n')));
            const auto& plan = compiled.plans.first();
            const auto& options = plan.steps.first().params.at("options");
            QVERIFY(options.at("start_time") == 62.25 && options.at("end_time") == 67.5);
            QVERIFY(plan.sourceGraph == before && graph.toJson() == before && editor.commands()->graph().toJson() == before);
            auto& audio = graph.nodes.at(1).params;
            for (const auto* invalid : {"00:60:00", "01:02.25", "nan", "-1", "1:2:3:4"}) {
                audio["end_time"] = invalid;
                QVERIFY(!compileTaskGraph(graph, "/data/in.mp4", {}).ok());
            }
            audio["extract_mode"] = "all";
            audio["end_time"] = 68;
            QVERIFY(!compileTaskGraph(graph, "/data/in.mp4", {}).ok());
            audio["extract_mode"] = "full";
            audio["end_time"] = "";
            const auto full = compileTaskGraph(graph, "/data/in.mp4", {});
            QVERIFY2(full.ok(), qPrintable(full.errors.join('\n')));
            const auto& fullOptions = full.plans.first().steps.first().params.at("options");
            QVERIFY(!fullOptions.contains("start_time") && !fullOptions.contains("end_time"));
        }
    }
    void quickAdmissionGuards() {
        QTemporaryDir files;
        QFile input(files.filePath("speech.wav"));
        QVERIFY(input.open(QIODevice::WriteOnly));
        const auto pcm = QByteArray::fromHex("524946462600000057415645666d74201000000001000100401f0000803e00000200100064617461020000000000");
        QCOMPARE(input.write(pcm), pcm.size());
        input.close();
        const QFileInfo source(input);
        const Json item{{"id", "workflow-speech"}, {"path", source.canonicalFilePath().toStdString()},
            {"state", "ready"}, {"metadata", {{"media_type", "audio"}}}, {"size", source.size()},
            {"modified", source.lastModified().toMSecsSinceEpoch()}};
        QSettings settings;
        const auto records = QByteArray::fromStdString(Json{{"version", 1}, {"items", {item}}}.dump());
        settings.setValue(project_media::itemsKey, records);
        EditorWorkspace editor;
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        std::unique_ptr<QWidget> project(createProjectWorkflowPage(&editor, nullptr, [] {}, &queue, {}));
        auto* list = project->findChild<QListWidget*>("project_media_list");
        auto* batch = project->findChild<QAction*>("queue_add_all");
        QVERIFY(list && batch);
        list->setCurrentRow(0);
        project->findChild<QAction*>("project_media_open")->trigger();
        QString error;
        QVERIFY2(applyQuickSequence(&editor, volume(4), &error), qPrintable(error));
        QVERIFY2(saveProjectMediaGraph(&editor, &error), qPrintable(error));
        const auto snapshot = settings.value("project/mediaGraphs/workflow-speech").toByteArray();
        QVERIFY(!snapshot.isEmpty());
        std::unique_ptr<QWidget> quick(createQuickModePage(&editor, nullptr, {}, &queue));
        std::unique_ptr<QWidget> tasks(createTaskQueuePage(&queue, &editor));
        auto* direct = tasks->findChild<QPushButton*>("task_queue_enqueue");
        auto* name = quick->findChild<QLineEdit*>("quick_mode_name");
        auto* next = quick->findChild<QPushButton*>("quick_mode_next");
        auto* saveMedia = quick->findChild<QPushButton*>("quick_mode_save_media");
        auto* submit = quick->findChild<QPushButton*>("quick_mode_apply_enqueue");
        auto* message = quick->findChild<QLabel*>("quick_mode_status");
        QVERIFY(direct && name && next && saveMedia && submit && message);
        QTest::keyClicks(name, "Draft");
        QVERIFY(quick->property("quickModeDraftDirty").toBool());
        QVERIFY(!editor.dirty());
        direct->click();
        QVERIFY(queue.tasks().isEmpty());
        batch->trigger();
        QVERIFY(queue.tasks().isEmpty());
        next->click();
        QVERIFY(submit->isEnabled());
        settings.remove(project_media::itemsKey);
        submit->click();
        QVERIFY(message->text().contains(QStringLiteral("保存失败")));
        QVERIFY(queue.tasks().isEmpty());
        QVERIFY(editor.dirty());
        QCOMPARE(settings.value("project/mediaGraphs/workflow-speech").toByteArray(), snapshot);
        direct->click();
        QVERIFY(queue.tasks().isEmpty());
        settings.setValue(project_media::itemsKey, records);
        batch->trigger();
        QVERIFY(queue.tasks().isEmpty());
        next->click();
        QVERIFY(saveMedia->isEnabled());
        saveMedia->click();
        QVERIFY(!editor.dirty());
        QVERIFY(queue.tasks().isEmpty());
        QVERIFY(snapshot != settings.value("project/mediaGraphs/workflow-speech").toByteArray());
        next->click();
        submit->click();
        submit->click();
        QCOMPARE(queue.tasks().size(), 1);
        const auto& only = queue.tasks().first();
        QCOMPARE(only.status, TaskStatus::pending);
        QVERIFY(!queue.isScheduling());
        QVERIFY(!editor.dirty());
        QVERIFY(!QFileInfo::exists(only.plan.outputPath));
        QVERIFY(only.plan.sourceGraph == editor.commands()->graph().toJson());
        QVERIFY(only.plan.sourceGraph == Json::parse(settings.value("project/mediaGraphs/workflow-speech").toByteArray().toStdString()));
    }
    void queuedTaskRejectsChangedMediaType() {
        auto sequence = volume(0);
        TaskPlan plan;
        plan.sourceGraph = graphFromQuickSequence(sequence).graph.value().toJson();
        const auto match = Json{{"success", true}, {"data", {{"media_type", "audio"}}}};
        const auto replacement = Json{{"success", true}, {"data", {{"media_type", "video"}}}};
        QVERIFY(task_detail::taskInputMediaTypeMatches(plan, match));
        QVERIFY(!task_detail::taskInputMediaTypeMatches(plan, replacement));
        QVERIFY(!task_detail::taskInputMediaTypeMatches(plan, Json{{"success", true}}));
    }

    void startSelectedOnlyDispatchesVisiblePendingTasks() {
        QTemporaryDir files;
        const auto graph = graphFromQuickSequence(volume(0)).graph.value();
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), files.filePath("queue.json"));
        QVERIFY(queue.setSettings({1, false}));
        for (const auto* name : {"hidden.wav", "take1.wav", "take2.wav", "take3.wav"})
            QCOMPARE(queue.enqueueGraph(graph, files.filePath(name)).size(), 1);
        QVERIFY(queue.cancelTask(queue.tasks().last().id));
        queue.startTasks({});
        queue.startTasks({QStringLiteral("missing"), queue.tasks().last().id});
        QVERIFY(!queue.isScheduling());
        std::unique_ptr<QWidget> page(createTaskQueuePage(&queue, nullptr));
        auto* table = page->findChild<QTableWidget*>("task_queue_table");
        auto* search = page->findChild<QLineEdit*>("task_queue_search");
        auto* start = page->findChild<QPushButton*>("task_queue_start_selected");
        QVERIFY(table && search && start);
        QVERIFY(!start->isEnabled());
        table->selectAll();
        QCOMPARE(start->property("eligibleCount").toInt(), 3);
        search->setText(QStringLiteral("take"));
        QVERIFY(table->isRowHidden(0));
        QCOMPARE(start->property("eligibleCount").toInt(), 2);
        QSignalSpy finished(&queue, &TaskQueue::taskFinished);
        start->click();
        QVERIFY(!start->isEnabled());
        QCOMPARE(queue.tasks().at(0).status, TaskStatus::pending);
        QCOMPARE(queue.tasks().at(1).status, TaskStatus::running);
        QCOMPARE(queue.tasks().at(2).status, TaskStatus::pending);
        QCOMPARE(table->item(2, 1)->text(), QStringLiteral("排队中"));
        const auto id = queue.tasks().at(2).id;
        queue.startTasks({id, id});
        QTRY_VERIFY(!queue.isScheduling());
        QCOMPARE(finished.size(), 2);
        QCOMPARE(queue.tasks().at(0).status, TaskStatus::pending);
        QCOMPARE(queue.tasks().at(1).status, TaskStatus::failed);
        QCOMPARE(queue.tasks().at(2).status, TaskStatus::failed);
        QCOMPARE(queue.tasks().at(3).status, TaskStatus::cancelled);
    }
    void clearQueueConfirmsWholeSnapshotAndPreservesFiles() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("queue.json");
        const auto graph = graphFromQuickSequence(volume(0)).graph.value();
        const auto backend = std::make_shared<backend::CAbiBackend>();
        TaskQueue queue(backend, path);
        std::unique_ptr<QWidget> page(createTaskQueuePage(&queue, nullptr));
        page->show();
        auto* clear = page->findChild<QAction*>("task_queue_clear_all");
        auto* finished = page->findChild<QAction*>("task_queue_clear");
        auto* search = page->findChild<QLineEdit*>("task_queue_search");
        QVERIFY(clear && finished && search && !clear->isVisible());
        QFile source(files.filePath("first.wav"));
        QVERIFY(source.open(QIODevice::WriteOnly));
        source.close();
        QCOMPARE(queue.enqueueGraph(graph, source.fileName()).size(), 1);
        QVERIFY(clear->isVisible() && clear->isEnabled() && !finished->isEnabled());
        QCOMPARE(queue.enqueueGraph(graph, files.filePath("second.wav")).size(), 1);
        QVERIFY(queue.cancelTask(queue.tasks().last().id));
        QVERIFY(finished->isEnabled());
        QFile output(queue.tasks().last().plan.outputPath);
        QVERIFY(output.open(QIODevice::WriteOnly));
        output.close();
        search->setText("first.wav");
        QStringList prompts, added;
        bool cancelIsDefault = true;
        QTimer response;
        connect(&response, &QTimer::timeout, &response, [&] {
            auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget());
            if (!box) return;
            prompts << box->text();
            cancelIsDefault &= box->defaultButton() == box->button(QMessageBox::Cancel);
            if (prompts.size() == 2) added = queue.enqueueGraph(graph, files.filePath("later.wav"));
            if (auto* button = box->button(prompts.size() == 1 ? QMessageBox::Cancel : QMessageBox::Yes)) button->click();
            else box->reject();
        });
        response.start(5);
        clear->trigger();
        QCOMPARE(prompts.size(), 1);
        QVERIFY(prompts.front().contains(QStringLiteral("全部 2 项任务")));
        QCOMPARE(queue.tasks().size(), 2);
        clear->trigger();
        QCOMPARE(added.size(), 1);
        QCOMPARE(queue.tasks().size(), 1);
        QCOMPARE(queue.tasks().front().id, added.front());
        QVERIFY(clear->isVisible() && clear->isEnabled());
        clear->trigger();
        response.stop();
        QCOMPARE(prompts.size(), 3);
        QVERIFY(cancelIsDefault);
        QVERIFY(!clear->isVisible() && queue.tasks().isEmpty());
        QVERIFY(source.exists() && output.exists());
        TaskQueue restored(backend, path);
        QVERIFY(restored.lastError().isEmpty() && restored.tasks().isEmpty());
    }
    void completedOutputOpensOneVerifiedLocalFile() {
        QTemporaryDir files;
        const auto path = files.filePath("queue.json");
        const auto graph = graphFromQuickSequence(volume(0)).graph.value();
        const auto backend = std::make_shared<backend::CAbiBackend>();
        {
            TaskQueue queue(backend, path);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("clip & 50%.wav")).size(), 1);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("pending.wav")).size(), 1);
        }
        QFile history(path);
        QVERIFY(history.open(QIODevice::ReadOnly));
        auto saved = Json::parse(history.readAll().toStdString());
        history.close();
        saved["tasks"][0]["status"] = static_cast<int>(TaskStatus::completed);
        QVERIFY(history.open(QIODevice::WriteOnly | QIODevice::Truncate));
        const auto bytes = QByteArray::fromStdString(saved.dump());
        QCOMPARE(history.write(bytes), bytes.size());
        history.close();
        TaskQueue queue(backend, path);
        QCOMPARE(queue.tasks().size(), 2);
        QFile file(queue.tasks().first().plan.outputPath);
        QVERIFY(file.open(QIODevice::WriteOnly));
        QCOMPARE(file.write("data"), 4);
        file.close();
        OutputUrlRecorder receiver;
        QDesktopServices::setUrlHandler("file", &receiver, "record");
        const auto cleanup = qScopeGuard([] { QDesktopServices::unsetUrlHandler("file"); });
        std::unique_ptr<QWidget> page(createTaskQueuePage(&queue, nullptr));
        auto* table = page->findChild<QTableWidget*>("task_queue_table");
        auto* open = page->findChild<QPushButton*>("task_queue_open_file");
        auto* folder = page->findChild<QPushButton*>("task_queue_open_output");
        auto* status = page->findChild<QLabel*>("task_queue_status");
        QVERIFY(table && open && folder && status);
        table->selectRow(1);
        QVERIFY(!open->isEnabled());
        table->selectAll();
        QVERIFY(!open->isEnabled());
        table->clearSelection();
        table->selectRow(0);
        QVERIFY(open->isEnabled());
        open->click();
        folder->click();
        QCOMPARE(receiver.urls.size(), 2);
        QCOMPARE(receiver.urls.at(0), QUrl::fromLocalFile(file.fileName()));
        QCOMPARE(receiver.urls.at(1), QUrl::fromLocalFile(QFileInfo(file).absolutePath()));
        // The output can be removed between selection and activation.
        QVERIFY(file.remove());
        open->click();
        QCOMPARE(receiver.urls.size(), 2);
        QVERIFY(!open->isEnabled());
        QVERIFY(status->text().contains(QStringLiteral("输出已不可用")));
    }
    void startAllOnlyRunsExistingTasks() {
        QTemporaryDir files;
        const auto graph = graphFromQuickSequence(volume(0)).graph.value();
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), files.filePath("queue.json"));
        QVERIFY(queue.setSettings({2, false}));
        const auto first = queue.enqueueGraph(graph, files.filePath("missing.wav"));
        QCOMPARE(first.size(), 1);
        QTest::qWait(30);
        QVERIFY(!queue.isScheduling());
        QCOMPARE(queue.activeCount(), 0);
        QCOMPARE(queue.tasks().first().status, TaskStatus::pending);
        queue.startAll();
        QCOMPARE(queue.tasks().first().status, TaskStatus::running);
        const auto later = queue.enqueueGraph(graph, files.filePath("later.wav"));
        QCOMPARE(later.size(), 1);
        QCOMPARE(queue.tasks().last().status, TaskStatus::pending);
        QTRY_VERIFY(!queue.isScheduling());
        QCOMPARE(queue.tasks().first().status, TaskStatus::failed);
        QCOMPARE(queue.tasks().last().status, TaskStatus::pending);
        queue.startAll();
        QTRY_COMPARE(queue.tasks().last().status, TaskStatus::failed);
    }
    void restoredQueueWaitsForManualStart() {
        QTemporaryDir files;
        const auto history = files.filePath("queue.json");
        const auto backend = std::make_shared<backend::CAbiBackend>();
        const auto graph = graphFromQuickSequence(volume(0)).graph.value();
        {
            TaskQueue queue(backend, history);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("pending.wav")).size(), 1);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("retry.wav")).size(), 1);
            QVERIFY(queue.cancelTask(queue.tasks().last().id));
            QVERIFY(queue.retryTask(queue.tasks().last().id));
            QTest::qWait(30);
            QVERIFY(!queue.isScheduling());
            QCOMPARE(queue.activeCount(), 0);
            for (const auto& task : queue.tasks()) QCOMPARE(task.status, TaskStatus::pending);
        }
        TaskQueue restored(backend, history);
        QTest::qWait(30);
        QCOMPARE(restored.tasks().size(), 2);
        QVERIFY(!restored.isScheduling());
        QCOMPARE(restored.activeCount(), 0);
        for (const auto& task : restored.tasks()) QCOMPARE(task.status, TaskStatus::pending);
        restored.startAll();
        QTRY_VERIFY(!restored.isScheduling());
        for (const auto& task : restored.tasks()) QCOMPARE(task.status, TaskStatus::failed);
    }

    void editorTabsRejectOccupiedDocumentPaths() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        EditorWindow window(nullptr);
        auto* owner = window.activeEditor();
        auto* other = window.createDocumentTab();
        const auto path = files.filePath("project.json");
        const auto alias = files.path() + "/./project.json";
        const auto formal = owner->commands()->graph().toJson();
        QVERIFY(owner->persistence()->saveJson(path, owner->commands()->graph()));
        QVERIFY(owner->openDocument(path));
        const auto cleanup = qScopeGuard([owner] { owner->persistence()->clearAutosave(); });
        other->persistence()->setAutosavePath(files.filePath("other-draft.json"));
        QVERIFY(other->createNode("audioReverse", {}, {300, 200}));
        QVERIFY(other->persistence()->saveAutosaveNow());
        const auto before = other->commands()->graph().toJson();
        QVERIFY(owner->createNode("videoReverse", {}, {400, 200}));
        QVERIFY(owner->persistence()->saveAutosaveNow());
        const auto draft = owner->persistence()->autosavePath();
        QCOMPARE(QSettings().value("editor/lastDraftPath").toString(), draft);

        int prompts = 0;
        QTimer response;
        connect(&response, &QTimer::timeout, &response, [&] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget())) {
                ++prompts;
                box->reject();
            }
        });
        response.start(5);
        QSignalSpy replaced(other, &EditorWorkspace::documentIdentityChanged);
        QSignalSpy messages(other, &EditorWorkspace::message);
        QString error;
        QVERIFY(!other->openDocumentWithPrompt(alias, &error));
        QCOMPARE(prompts, 0);
        QVERIFY(error.contains("project.json"));
        QVERIFY(!other->openDocument(alias, true));
        messages.clear();
        other->restoreLastDraft();
        QCOMPARE(prompts, 0);
        QVERIFY(!messages.isEmpty() && messages.last().first().toString().contains("project.json"));
        QSignalSpy done(other, &EditorWorkspace::operationFinished);
        other->saveDocument(alias);
        QCOMPARE(done.count(), 1);
        QVERIFY(!done.first().first().toBool());
        QVERIFY(!other->busy() && other->dirty() && other->documentPath().isEmpty());
        QCOMPARE(replaced.count(), 0);
        QCOMPARE(other->commands()->graph().toJson(), before);
        QVERIFY(other->persistence()->hasAutosave());
        const auto saved = owner->persistence()->loadJson(path);
        const auto retained = owner->persistence()->loadJson(draft);
        QVERIFY(saved && retained);
        QCOMPARE(saved->graph.toJson(), formal);
        QCOMPARE(retained->graph.toJson(), owner->commands()->graph().toJson());

        EditorWindow independent(nullptr);
        QVERIFY(independent.activeEditor()->openDocument(path, true));
        QCOMPARE(independent.activeEditor()->commands()->graph().toJson(), retained->graph.toJson());
    }
    void editorTabsReservePendingSavePaths() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        EditorWindow window(nullptr);
        auto* owner = window.activeEditor();
        auto* other = window.createDocumentTab();
        const auto source = files.filePath("source.json");
        const auto target = files.filePath("target.json");
        persistence::PersistenceService writer;
        QVERIFY(writer.saveJson(source, owner->commands()->graph()));
        QVERIFY(writer.saveJson(target, other->commands()->graph()));
        QVERIFY(owner->openDocument(source));
        QVERIFY(writer.setAutosaveIdentity("file", persistence::PersistenceService::fileIdentity(target), files.path()));
        writer.setCurrentGraph(owner->commands()->graph());
        QVERIFY(writer.saveAutosaveNow());
        QSettings().setValue("editor/lastDraftFile", target);
        QSettings().setValue("editor/lastDraftPath", writer.autosavePath());
        QSignalSpy saved(owner, &EditorWorkspace::operationFinished);
        QSignalSpy rejected(other, &EditorWorkspace::operationFinished);
        QSignalSpy messages(other, &EditorWorkspace::message);
        owner->saveDocument(target);
        // The GUI thread has not delivered the save completion, regardless of disk speed.
        QVERIFY(owner->busy());
        other->restoreLastDraft();
        QVERIFY(other->documentPath().isEmpty());
        QVERIFY(!messages.isEmpty() && messages.last().first().toString().contains("target.json"));
        QVERIFY(!other->openDocument(target));
        QVERIFY(!other->openDocument(source));
        other->saveDocument(files.path() + "/./target.json");
        QCOMPARE(rejected.count(), 1);
        QVERIFY(!rejected.first().first().toBool());
        QTRY_COMPARE(saved.count(), 1);
        QVERIFY(saved.first().first().toBool());
        QCOMPARE(owner->documentPath(), target);
        QVERIFY(other->openDocument(source));
    }
    void editorCloseNamesTabsAndRemembersKeptDraft_data() {
        QTest::addColumn<QString>("language");
        QTest::newRow("Chinese") << QStringLiteral("zh");
        QTest::newRow("English") << QStringLiteral("en");
    }
    void editorCloseNamesTabsAndRemembersKeptDraft() {
        QFETCH(QString, language);
        QTemporaryDir files;
        QVERIFY(files.isValid());
        QSettings settings;
        settings.setValue(general_settings::languageKey, language);
        const auto resetLanguage = qScopeGuard([] { applyApplicationLanguage("zh"); });
        EditorWindow window(nullptr);
        auto* untitled = window.activeEditor();
        auto* named = window.createDocumentTab();
        const auto path = files.filePath("clip_%1&shot.json");
        QVERIFY(named->persistence()->saveJson(path, named->commands()->graph()));
        QVERIFY(named->openDocument(path));
        QVERIFY(untitled->persistence()->setAutosaveIdentity("document",
            QString::fromStdString(*untitled->commands()->graph().documentId), files.path()));
        named->persistence()->setAutosavePath(files.filePath("discarded.json"));
        QVERIFY(untitled->createNode("audioReverse", {}, {300, 200}));
        QVERIFY(named->createNode("videoReverse", {}, {400, 200}));
        QVERIFY(named->persistence()->saveAutosaveNow());
        QCOMPARE(settings.value("editor/lastDraftPath").toString(), named->persistence()->autosavePath());

        QStringList prompts, titles;
        bool plain = true;
        QTimer response;
        connect(&response, &QTimer::timeout, &response, [&] {
            auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget());
            if (!box) return;
            prompts << box->text();
            titles << box->windowTitle();
            plain = plain && box->textFormat() == Qt::PlainText;
            if (auto* button = box->button(prompts.size() == 1 ? QMessageBox::No : QMessageBox::Yes)) button->click();
            else box->reject();
        });
        response.start(5);
        QVERIFY(window.confirmCloseAllDocuments());
        response.stop();
        QCOMPARE(prompts.size(), 2);
        QVERIFY(plain);
        QCOMPARE(titles.first(), language == "en" ? QStringLiteral("Unsaved changes") : QStringLiteral("未保存更改"));
        QVERIFY(!untitled->accessibleName().isEmpty() && prompts.first().contains(untitled->accessibleName()));
        QVERIFY(prompts.last().contains(named->accessibleName()) && prompts.last().contains(QDir::toNativeSeparators(path)));
        QVERIFY(!named->persistence()->hasAutosave());
        QCOMPARE(settings.value("editor/lastDraftPath").toString(), untitled->persistence()->autosavePath());
        QVERIFY(settings.value("editor/lastDraftFile").toString().isEmpty());
        auto* other = window.createDocumentTab();
        const auto before = other->persistence()->autosavePath();
        other->restoreLastDraft();
        QCOMPARE(other->persistence()->autosavePath(), before);
        EditorWindow independent(nullptr);
        independent.activeEditor()->restoreLastDraft();
        QCOMPARE(independent.activeEditor()->commands()->graph().toJson(), untitled->commands()->graph().toJson());
    }
    void mainWindowClosePreservesPendingTasks() {
        // MainWindow uses the default AppDataLocation, independently of QSettings.
        const auto parent = QFileInfo(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)).dir();
        QVERIFY(parent.mkpath("."));
        QTemporaryDir files(parent.filePath("queue-history-XXXXXX"));
        QVERIFY(files.isValid());
        const auto original = QCoreApplication::applicationName();
        const auto restore = qScopeGuard([&] { QCoreApplication::setApplicationName(original); });
        QCoreApplication::setApplicationName(QFileInfo(files.path()).fileName());
        QCOMPARE(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation), files.path());

        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        QString pendingId;
        {
            MainWindow window;
            auto* queue = window.findChild<TaskQueue*>();
            QVERIFY(queue);
            QCOMPARE(queue->historyPath(), files.filePath("task_queue.json"));
            const auto ids = queue->enqueueGraph(graph, files.filePath("input.wav"));
            QCOMPARE(ids.size(), 1);
            pendingId = ids.first();
            QVERIFY(window.close());
        }
        MainWindow reopened;
        auto* queue = reopened.findChild<TaskQueue*>();
        QVERIFY(queue);
        QCOMPARE(queue->tasks().size(), 1);
        QCOMPARE(queue->tasks().first().id, pendingId);
        QCOMPARE(queue->tasks().first().status, TaskStatus::pending);
        QVERIFY(queue->tasks().first().executable);
        QVERIFY(!queue->isScheduling());
        queue->stopAll();
        QCOMPARE(queue->tasks().first().status, TaskStatus::cancelled);
    }
    void duplicateHistoryPrefersVerifiedTasks() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("history.json");
        const auto backend = std::make_shared<backend::CAbiBackend>();
        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        {
            TaskQueue queue(backend, path);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("first.wav")).size(), 1);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("second.wav")).size(), 1);
        }
        QFile history(path);
        QVERIFY(history.open(QIODevice::ReadOnly));
        auto document = Json::parse(history.readAll().toStdString());
        history.close();
        const auto first = document.at("tasks").at(0);
        const auto second = document.at("tasks").at(1);
        auto obsolete = first;
        obsolete["steps"][0]["action"] = "obsolete";
        auto legacy = second;
        legacy.erase("graph");
        document["tasks"] = Json::array({obsolete, second, first, legacy});
        QVERIFY(history.open(QIODevice::WriteOnly | QIODevice::Truncate));
        const auto bytes = QByteArray::fromStdString(document.dump());
        QCOMPARE(history.write(bytes), bytes.size());
        history.close();
        TaskQueue restored(backend, path);
        QVERIFY(!restored.lastError().isEmpty());
        QCOMPARE(restored.tasks().size(), 2);
        QCOMPARE(restored.tasks().first().plan.inputPath, files.filePath("first.wav"));
        QCOMPARE(restored.tasks().last().plan.inputPath, files.filePath("second.wav"));
        for (const auto& task : restored.tasks()) {
            QVERIFY(task.executable);
            QCOMPARE(task.status, TaskStatus::pending);
        }
        QVERIFY(restored.saveHistory());
        TaskQueue reopened(backend, path);
        QVERIFY(reopened.lastError().isEmpty());
        QCOMPARE(reopened.tasks().size(), 2);
        QVERIFY(reopened.tasks().first().executable);
    }
    void reversibleQueueChangesRequireSavedHistory() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("history.json");
        const auto backup = files.filePath("saved.json");
        const auto backend = std::make_shared<backend::CAbiBackend>();
        TaskQueue queue(backend, path);
        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        const auto first = queue.enqueueGraph(graph, files.filePath("first.wav"));
        const auto second = queue.enqueueGraph(graph, files.filePath("second.wav"));
        QCOMPARE(first.size(), 1);
        QCOMPARE(second.size(), 1);
        QVERIFY(queue.cancelTask(second.first()));
        const auto cancelled = queue.tasks().last();
        // A directory at the file path forces QSaveFile to fail even as root.
        QVERIFY(QFile::rename(path, backup));
        QVERIFY(QDir().mkdir(path));
        QSignalSpy changes(&queue, &TaskQueue::tasksChanged);
        QSignalSpy errors(&queue, &TaskQueue::message);
        connect(&queue, &TaskQueue::message, &queue, [&] {
            QCOMPARE(queue.tasks().size(), 2);
            QCOMPARE(queue.tasks().first().id, first.first());
            QCOMPARE(queue.tasks().first().status, TaskStatus::pending);
            QVERIFY(!queue.tasks().first().finishedAt.isValid());
            QVERIFY(queue.tasks().first().error.isEmpty());
            QCOMPARE(queue.tasks().last().id, second.first());
            QCOMPARE(queue.tasks().last().status, TaskStatus::cancelled);
            QCOMPARE(queue.tasks().last().finishedAt, cancelled.finishedAt);
            QCOMPARE(queue.tasks().last().error, cancelled.error);
        });
        QVERIFY(!queue.cancelTask(first.first()));
        QVERIFY(!queue.retryTask(second.first()));
        QVERIFY(!queue.removeTask(first.first()));
        queue.clearFinished();
        queue.stopAll();
        QCOMPARE(errors.size(), 5);
        QCOMPARE(changes.size(), 0);
        QVERIFY(!queue.lastError().isEmpty());
        QVERIFY(QDir().rmdir(path));
        QVERIFY(QFile::rename(backup, path));
        QVERIFY(queue.retryTask(second.first()));
        QVERIFY(queue.removeTask(first.first()));
        TaskQueue reopened(backend, path);
        QCOMPARE(reopened.tasks().size(), 1);
        QCOMPARE(reopened.tasks().first().id, second.first());
        QCOMPARE(reopened.tasks().first().status, TaskStatus::pending);
    }
    void stopAllBatchesQueueChanges_data() {
        QTest::addColumn<bool>("writeFails");
        QTest::newRow("saved") << false;
        QTest::newRow("save-failed") << true;
    }
    void stopAllBatchesQueueChanges() {
        QFETCH(bool, writeFails);
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("history.json");
        const auto backup = files.filePath("saved.json");
        const auto backend = std::make_shared<backend::CAbiBackend>();
        TaskQueue queue(backend, path);
        QVERIFY(queue.setSettings({1, false}));
        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        for (const auto* input : {"missing.wav", "waiting.wav", "later.wav"})
            QCOMPARE(queue.enqueueGraph(graph, files.filePath(input)).size(), 1);
        queue.startAll();
        QCOMPARE(queue.activeCount(), 1);
        QCOMPARE(queue.tasks().first().status, TaskStatus::running);
        if (writeFails) {
            QVERIFY(QFile::rename(path, backup));
            QVERIFY(QDir().mkdir(path));
        }
        QSignalSpy changes(&queue, &TaskQueue::tasksChanged);
        QSignalSpy errors(&queue, &TaskQueue::message);
        queue.stopAll();
        QCOMPARE(changes.size(), 1);
        QCOMPARE(errors.size(), writeFails ? 1 : 0);
        QVERIFY(!queue.isScheduling());
        QCOMPARE(queue.activeCount(), 1);
        QCOMPARE(queue.tasks().first().status, TaskStatus::cancelling);
        const auto expected = writeFails ? TaskStatus::pending : TaskStatus::cancelled;
        for (int row : {1, 2}) QCOMPARE(queue.tasks().at(row).status, expected);
        if (writeFails) {
            QVERIFY(QDir().rmdir(path));
            QVERIFY(QFile::rename(backup, path));
        }
        // Inspect the batch before processing the running worker's completion.
        TaskQueue snapshot(backend, path);
        QCOMPARE(snapshot.tasks().size(), 3);
        for (int row : {1, 2}) QCOMPARE(snapshot.tasks().at(row).status, expected);
        QTRY_COMPARE(queue.activeCount(), 0);
        QCOMPARE(queue.tasks().first().status, TaskStatus::cancelled);
        for (int row : {1, 2}) QCOMPARE(queue.tasks().at(row).status, expected);
    }
    void failedPendingCancelKeepsScheduleAndLiveCancelSettles() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("history.json");
        const auto backup = files.filePath("saved.json");
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), path);
        QVERIFY(queue.setSettings({1, false}));
        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        const auto first = queue.enqueueGraph(graph, files.filePath("missing.wav"));
        const auto second = queue.enqueueGraph(graph, files.filePath("waiting.wav"));
        QCOMPARE(first.size(), 1);
        QCOMPARE(second.size(), 1);
        queue.startAll();
        QVERIFY(QFile::rename(path, backup));
        QVERIFY(QDir().mkdir(path));
        QSignalSpy changes(&queue, &TaskQueue::tasksChanged);
        QSignalSpy errors(&queue, &TaskQueue::message);
        QVERIFY(!queue.cancelTask(second.first()));
        QCOMPARE(queue.tasks().last().status, TaskStatus::pending);
        QVERIFY(queue.cancelTask(first.first()));
        QCOMPARE(queue.tasks().first().status, TaskStatus::cancelling);
        QCOMPARE(queue.activeCount(), 1);
        QCOMPARE(errors.size(), 2);
        QCOMPARE(changes.size(), 1);
        QVERIFY(QDir().rmdir(path));
        QVERIFY(QFile::rename(backup, path));
        QTRY_VERIFY(!queue.isScheduling());
        QCOMPARE(queue.tasks().first().status, TaskStatus::cancelled);
        // The failed cancellation left the second job scheduled. Its input is missing.
        QCOMPARE(queue.tasks().last().status, TaskStatus::failed);
    }
    void savedVideoFiltersRequireExactReconstruction() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        auto backend = std::make_shared<backend::CAbiBackend>();
        const auto path = files.filePath("queue.json");
        model::PipelineGraph graph;
        graph.nodes.emplace_back("src", Type::start, Json{{"file_media_type", "video"}});
        graph.nodes.emplace_back("fx", Type::videoFilter, Json{{"presets", {"grayscale", "contrast", "hue", "contrast"}}, {"eq_contrast", 2}});
        graph.nodes.emplace_back("out", Type::output);
        graph.connections = {{"a", "src", "fx"}, {"b", "fx", "out"}};
        {
            TaskQueue queue(backend, path);
            for (const auto& name : {"current.mp4", "previous.mp4", "invalid.mp4"})
                QCOMPARE(queue.enqueueGraph(graph, files.filePath(name)).size(), 1);
        }
        QFile file(path);
        QVERIFY(file.open(QIODevice::ReadOnly));
        auto history = Json::parse(file.readAll().toStdString());
        file.close();
        const auto legacy = "hue=s=0,eq=contrast=2,hue=h=0,eq=contrast=2";
        for (int i : {1, 2}) history["tasks"][i]["steps"][0]["params"]["options"]["vf_filters"][0] = legacy;
        history["tasks"][2]["steps"][0]["params"]["input"] = files.filePath("other.mp4").toStdString();
        QVERIFY(file.open(QIODevice::WriteOnly | QIODevice::Truncate));
        const auto bytes = QByteArray::fromStdString(history.dump());
        QCOMPARE(file.write(bytes), bytes.size());
        file.close();
        TaskQueue restored(backend, path);
        QCOMPARE(restored.tasks().size(), 3);
        const auto& tasks = restored.tasks();
        QVERIFY(tasks[0].executable && tasks[1].executable);
        QVERIFY(tasks[0].plan.steps.first().params.at("options").at("vf_filters").at(0) == "eq=contrast=2.000,hue=s=0");
        QVERIFY(tasks[1].plan.steps.first().params.at("options").at("vf_filters").at(0) == legacy);
        QVERIFY(!tasks[2].executable && tasks[2].status == TaskStatus::failed);
    }
    void damagedHistoryRecordsPreserveValidTasks() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto path = files.filePath("history.json");
        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        auto backend = std::make_shared<backend::CAbiBackend>();
        {
            TaskQueue queue(backend, path);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("first.wav")).size(), 1);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("last.wav")).size(), 1);
        }
        QFile history(path);
        QVERIFY(history.open(QIODevice::ReadOnly));
        auto document = Json::parse(history.readAll().toStdString());
        history.close();
        const auto first = document.at("tasks").at(0);
        const auto last = document.at("tasks").at(1);
        auto invalid = last;
        invalid["status"] = 99;
        auto fractional = last;
        fractional["id"] = "fractional";
        fractional["status"] = 0.5;
        auto oversized = last;
        oversized["id"] = "oversized";
        oversized["status"] = 4294967296LL;
        auto damaged = last;
        damaged["input"] = nullptr;
        auto duplicate = last;
        duplicate["id"] = first.at("id");
        document["tasks"] = Json::array({first, invalid, fractional, oversized, damaged, duplicate, last});
        QVERIFY(history.open(QIODevice::WriteOnly | QIODevice::Truncate));
        const auto bytes = QByteArray::fromStdString(document.dump());
        QCOMPARE(history.write(bytes), bytes.size());
        history.close();
        {
            TaskQueue restored(backend, path);
            QVERIFY(!restored.lastError().isEmpty());
            QCOMPARE(restored.tasks().size(), 2);
            QCOMPARE(restored.tasks().first().plan.inputPath, files.filePath("first.wav"));
            QCOMPARE(restored.tasks().last().id, QString::fromStdString(last.at("id").get<std::string>()));
            for (const auto& task : restored.tasks()) {
                QCOMPARE(task.status, TaskStatus::pending);
                QVERIFY(task.executable);
            }
            QCOMPARE(restored.enqueueGraph(graph, files.filePath("new.wav")).size(), 1);
        }
        TaskQueue reopened(backend, path);
        QCOMPARE(reopened.tasks().size(), 3);
        QVERIFY(reopened.lastError().isEmpty());
    }
    void unreadableHistoryIsNeverOverwritten_data() {
        QTest::addColumn<QByteArray>("original");
        QTest::newRow("truncated") << QByteArray(R"({"version":1,"tasks":[)");
        QTest::newRow("unsupported-version") << QByteArray(R"({"version":2,"tasks":[]})");
        QTest::newRow("invalid-tasks") << QByteArray(R"({"version":1,"tasks":{}})");
        QTest::newRow("no-valid-records") << QByteArray(R"({"version":1,"tasks":[{}]})");
    }
    void unreadableHistoryIsNeverOverwritten() {
        QFETCH(QByteArray, original);
        QTemporaryDir files;
        QVERIFY(files.isValid());
        QFile history(files.filePath("history.json"));
        QVERIFY(history.open(QIODevice::WriteOnly));
        QCOMPARE(history.write(original), original.size());
        history.close();
        const auto backend = std::make_shared<backend::CAbiBackend>();
        {
            TaskQueue queue(backend, history.fileName());
            QVERIFY(!queue.lastError().isEmpty());
        }
        QVERIFY(history.open(QIODevice::ReadOnly));
        QCOMPARE(history.readAll(), original);
        history.close();
        {
            TaskQueue queue(backend, history.fileName());
            const auto failure = queue.lastError();
            QVERIFY(!failure.isEmpty());
            QSignalSpy messages(&queue, &TaskQueue::message);
            QSignalSpy changes(&queue, &TaskQueue::tasksChanged);
            QString error;
            const auto graph = graphFromQuickSequence(volume(1)).graph.value();
            QVERIFY(queue.enqueueGraph(graph, files.filePath("input.wav"), &error).isEmpty());
            QCOMPARE(error, failure);
            QCOMPARE(messages.size(), 1);
            QCOMPARE(messages.first().first().toString(), failure);
            QVERIFY(queue.tasks().isEmpty());
            QVERIFY(changes.isEmpty());
            error.clear();
            QVERIFY(!queue.saveHistory(&error));
            QCOMPARE(error, failure);
            QCOMPARE(queue.lastError(), failure);
        }
        QVERIFY(history.open(QIODevice::ReadOnly));
        QCOMPARE(history.readAll(), original);
    }
    void queueHistoryFailureDoesNotAdmitTasks() {
        QTemporaryDir files;
        QFile conflict(files.filePath("file"));
        QVERIFY(conflict.open(QIODevice::WriteOnly));
        conflict.close();
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), files.filePath("file/queue.json"));
        QString error;
        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        const auto ids = queue.enqueueGraph(graph, files.filePath("input.wav"), &error);
        QVERIFY(ids.isEmpty());
        QVERIFY(!error.isEmpty());
        QVERIFY(queue.tasks().isEmpty());
        QVERIFY(!queue.isScheduling());
    }
    void incompatibleHistoryCannotRunOrDiscardOtherTasks() {
        QTemporaryDir files;
        const auto path = files.filePath("history.json");
        const auto graph = graphFromQuickSequence(volume(1)).graph.value();
        auto backend = std::make_shared<backend::CAbiBackend>();
        {
            TaskQueue queue(backend, path);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("old.wav")).size(), 1);
            QCOMPARE(queue.enqueueGraph(graph, files.filePath("good.wav")).size(), 1);
        }
        QFile history(path);
        QVERIFY(history.open(QIODevice::ReadOnly));
        auto document = Json::parse(history.readAll().toStdString());
        history.close();
        document["tasks"][0]["steps"][0]["action"] = "obsolete";
        QVERIFY(history.open(QIODevice::WriteOnly | QIODevice::Truncate));
        const auto text = QByteArray::fromStdString(document.dump());
        QCOMPARE(history.write(text), text.size());
        history.close();
        TaskQueue restored(backend, path);
        QCOMPARE(restored.tasks().size(), 2);
        const auto& old = restored.tasks().first();
        QVERIFY(!old.executable);
        QVERIFY(!old.error.isEmpty());
        QCOMPARE(old.status, TaskStatus::failed);
        QVERIFY(!restored.retryTask(old.id));
        const auto& good = restored.tasks().last();
        QCOMPARE(good.status, TaskStatus::pending);
        QVERIFY(good.executable && good.plan.sourceGraph == graph.toJson());
        QVERIFY(!restored.isScheduling());
    }
    void queueCancellationFailureRetryAndHistory() {
        QTemporaryDir files;
        const auto history = files.filePath("queue.json");
        const auto input = files.filePath("missing.wav");
        const auto graph = graphFromQuickSequence(volume(-4)).graph.value();
        const auto backend = std::make_shared<backend::CAbiBackend>();
        QString id;
        {
            TaskQueue queue(backend, history);
            QVERIFY(queue.setSettings({2, false}));
            QCOMPARE(queue.concurrencyLimit(), 2);
            const auto ids = queue.enqueueGraph(graph, input);
            QCOMPARE(ids.size(), 1);
            id = ids.front();
            QCOMPARE(queue.tasks().front().status, TaskStatus::pending);
            QVERIFY(queue.cancelTask(id));
            QCOMPARE(queue.tasks().front().status, TaskStatus::cancelled);
            QVERIFY(queue.retryTask(id));
            QVERIFY(!queue.isScheduling());
            queue.startAll();
            QTRY_COMPARE(queue.tasks().front().status, TaskStatus::failed);
            QVERIFY(!queue.tasks().front().error.isEmpty());
            QVERIFY(!QFileInfo::exists(queue.tasks().front().plan.outputPath));
        }
        TaskQueue restored(backend, history);
        QCOMPARE(restored.tasks().size(), 1);
        QCOMPARE(restored.tasks().front().id, id);
        QVERIFY(restored.tasks().front().plan.sourceGraph == graph.toJson());
        QVERIFY(restored.retryTask(id));
        QCOMPARE(restored.tasks().front().completedSteps, 0);
        QVERIFY(restored.tasks().front().error.isEmpty());
        restored.stopAll();
        QCOMPARE(restored.tasks().front().status, TaskStatus::cancelled);
        restored.clearFinished();
        QVERIFY(restored.tasks().empty());
    }
    void compactEmptyViewsAndLiveQueueTranslation() {
        QTemporaryDir files;
        EditorWorkspace editor;
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        std::unique_ptr<QWidget> project(createProjectWorkflowPage(&editor, nullptr, [] {}, &queue, [] {}, [] {}));
        std::unique_ptr<QWidget> tasks(createTaskQueuePage(&queue, &editor));
        for (auto* page : {project.get(), tasks.get()}) {
            page->resize(688, 431);
            page->show();
        }
        QCoreApplication::processEvents();
        const auto* mediaHint = project->findChild<QLabel*>("project_media_empty");
        const auto* queueHint = tasks->findChild<QLabel*>("task_queue_empty");
        QVERIFY(mediaHint && !mediaHint->visibleRegion().isEmpty());
        QVERIFY(queueHint && !queueHint->visibleRegion().isEmpty());
        auto* table = tasks->findChild<QTableWidget*>("task_queue_table");
        const auto* summary = tasks->findChild<QLabel*>("task_queue_summary");
        const auto* selection = tasks->findChild<QLabel*>("task_queue_selection_summary");
        const auto* tip = tasks->findChild<QLabel*>("task_queue_empty_hint");
        auto* search = tasks->findChild<QLineEdit*>("task_queue_search");
        auto* clearAll = tasks->findChild<QAction*>("task_queue_clear_all");
        QVERIFY(table && summary && selection && tip && search && clearAll);
        QVERIFY(!selection->isVisible() && tip->isVisible());
        const auto graph = graphFromQuickSequence(volume(0)).graph.value();
        const auto file = QStringLiteral("状态 %1.wav");
        const auto ids = queue.enqueueGraph(graph, files.filePath(file));
        QCOMPARE(ids.size(), 1);
        QCOMPARE(table->rowCount(), 1);
        auto* retained = table->item(0, 0);
        queue.tasksChanged();
        QCOMPARE(table->item(0, 0), retained);
        QVERIFY(queueHint->isHidden() && table->isVisible());
        table->selectRow(0);
        QVERIFY(selection->isVisible() && !tip->isVisible());
        for (int round = 0; round < 2; ++round) {
            const QSize requested = round == 0 ? QSize(688, 431) : QSize(1120, 620);
            tasks->resize(requested);
            QVERIFY(applyApplicationLanguage("en"));
            QCoreApplication::processEvents();
            QCOMPARE(tasks->size(), requested);
            QCOMPARE(selection->property("selectedCount").toInt(), 1);
            QCOMPARE(clearAll->text(), QStringLiteral("Clear queue"));
            for (auto name : {"task_queue_enqueue", "task_queue_start", "task_queue_start_selected",
                              "task_queue_cancel", "task_queue_remove"}) {
                auto* action = tasks->findChild<QPushButton*>(QLatin1String(name));
                QVERIFY2(action && action->isVisible(), name);
                QVERIFY2(action->width() >= action->minimumSizeHint().width(), name);
                const int left = action->mapTo(tasks.get(), QPoint()).x();
                QVERIFY2(left >= 0 && left + action->width() <= requested.width(), name);
            }
            QCOMPARE(table->horizontalHeaderItem(1)->text(), QStringLiteral("Status / stage"));
            QCOMPARE(table->item(0, 1)->text(), QStringLiteral("Pending"));
            QCOMPARE(table->item(0, 0)->text(), file);
            QVERIFY(summary->text().contains("pending"));
            QVERIFY(applyApplicationLanguage("zh"));
            QCOMPARE(table->horizontalHeaderItem(1)->text(), QStringLiteral("状态 / 阶段"));
            QCOMPARE(table->item(0, 1)->text(), QStringLiteral("等待开始"));
            QCOMPARE(table->item(0, 0)->text(), file);
        }
        search->setText(QStringLiteral("no-such-queue-entry"));
        QVERIFY(queueHint->isVisible() && !tip->isVisible() && !selection->isVisible());
        search->clear();
        QVERIFY(table->isVisible() && !selection->isVisible());
        QVERIFY(queue.removeTask(ids.first()));
        QVERIFY(!queueHint->isHidden() && table->isHidden());
        QVERIFY(!selection->isVisible() && tip->isVisible());
    }
    void homeCardsAdaptToLargeText() {
        QVERIFY(applyApplicationLanguage("en"));
        HomePage page(nullptr, [](int) {}, [](const QString&) {});
        auto* tasks = page.findChild<QPushButton*>("home_tasks");
        QVERIFY(tasks && tasks->hasHeightForWidth());
        auto font = tasks->font();
        font.setPointSize(18);
        tasks->setFont(font);
        QVERIFY(tasks->heightForWidth(285) > tasks->heightForWidth(700));
        page.resize(760, 440);
        page.show();
        QTRY_VERIFY(tasks->height() >= tasks->heightForWidth(tasks->width()));
        const auto english = tasks->accessibleDescription();
        QVERIFY(applyApplicationLanguage("zh"));
        QTRY_VERIFY(tasks->accessibleDescription() != english);
        QCOMPARE(tasks->accessibleDescription(), tasks->toolTip());
    }
    void homeSearchWrapsAtTheDisplayedWidth() {
        QWidget host;
        host.resize(800, 540);
        auto* search = new HomeSearch(&host);
        search->setGeometry(20, 10, 340, 40);
        auto* results = host.findChild<QListWidget*>("home_search_results");
        QVERIFY(results);
        auto font = results->font();
        font.setPointSize(14);
        results->setFont(font);
        const auto hint = QStringLiteral("Studio recording · interview and audio mix · scene three · take four · final export");
        search->setContentSearch([hint](const QString&, const QString&) {
            return QList<HomeSearchResult>{{"task", "Interview.mp4", hint, "fixture"}};
        });
        host.show();
        host.activateWindow();
        search->setFocus();
        QTRY_VERIFY(search->hasFocus());
        search->setText("/task interview");
        QTRY_VERIFY(results->isVisible() && results->count() == 1);
        const auto rowHeight = [results] { return results->visualItemRect(results->item(0)).height(); };
        QTRY_COMPARE(results->viewport()->height(), rowHeight());
        const auto narrow = rowHeight();
        QVERIFY(narrow > results->fontMetrics().height() * 3);
        search->resize(720, 40);
        QTRY_VERIFY(rowHeight() < narrow);
        QTRY_COMPARE(results->viewport()->height(), rowHeight());
        QCOMPARE(results->verticalScrollBar()->maximum(), 0);
        QVERIFY(results->item(0)->data(Qt::AccessibleTextRole).toString().contains(hint));
        search->resize(340, 40);
        QTRY_COMPARE(rowHeight(), narrow);
    }
    void projectImportAndFilterStates() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        std::unique_ptr<QWidget> page(createProjectWorkflowPage(nullptr, nullptr, {}, nullptr, {}));
        page->resize(688, 431);
        page->show();
        auto* prompt = page->findChild<QWidget*>("project_media_drop");
        auto* captions = page->findChild<QLabel*>("project_media_empty");
        auto* list = page->findChild<QListWidget*>("project_media_list");
        auto* search = page->findChild<QLineEdit*>("project_media_search");
        auto* shortcut = page->findChild<QAction*>("project_search");
        auto* selectAll = page->findChild<QPushButton*>("project_select_all_button");
        auto* invert = page->findChild<QAction*>("project_invert_selection");
        auto* invertButton = page->findChild<QPushButton*>("project_invert_selection_button");
        QVERIFY(prompt && captions && list && search && shortcut && selectAll && invert && invertButton);
        QVERIFY(!invert->isEnabled() && !invertButton->isVisible());
        QVERIFY(search->actions().contains(shortcut));
        QVERIFY(prompt->isVisible() && !selectAll->isVisible());
        QVERIFY(applyApplicationLanguage("en"));
        QVERIFY(captions->text().contains("Drop"));
        QFile file(files.filePath("example.mp4"));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.close();
        QMimeData mime;
        mime.setUrls({QUrl::fromLocalFile(file.fileName())});
        QDragEnterEvent enter(QPoint(60, 100), Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
        QCoreApplication::sendEvent(page.get(), &enter);
        QVERIFY(enter.isAccepted() && prompt->property("dragActive").toBool());
        QDragLeaveEvent leave;
        QCoreApplication::sendEvent(page.get(), &leave);
        QVERIFY(!prompt->property("dragActive").toBool());
        QCOMPARE(importProjectMediaFiles(page.get(), {file.fileName()}), 1);
        QVERIFY(list->isVisible() && !selectAll->isVisible() && !prompt->isVisible());
        auto* mode = page->findChild<QPushButton*>("project_media_select");
        QVERIFY(mode && mode->isVisible());
        mode->click();
        QVERIFY(selectAll->isVisible());
        selectAll->click();
        QCOMPARE(list->item(0)->checkState(), Qt::Checked);
        QVERIFY(invert->isEnabled() && invertButton->isVisible());
        QCOMPARE(invertButton->text(), QStringLiteral("Invert selection"));
        invertButton->click();
        QVERIFY(!mode->isChecked() && !invertButton->isVisible());
        QCOMPARE(list->item(0)->checkState(), Qt::Unchecked);
        invert->trigger();
        QVERIFY(mode->isChecked() && invertButton->isVisible());
        QCOMPARE(list->item(0)->checkState(), Qt::Checked);
        mode->click();
        QCOMPARE(list->item(0)->checkState(), Qt::Unchecked);
        QVERIFY(!selectAll->isVisible());
        search->setText("no-match");
        QVERIFY(prompt->isVisible() && !list->isVisible());
        QVERIFY(!captions->text().contains("Drop"));
        shortcut->trigger();
        QCOMPARE(search->selectedText(), search->text());
        search->clear();
        QVERIFY(list->isVisible() && !prompt->isVisible());
    }
    void cardLayoutSelectionAndDeletion() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        theme::apply(*qApp, theme::Mode::gray);
        Json items = Json::array();
        const QStringList names{QStringLiteral("晨间访谈.wav"), QStringLiteral("海岸线.png"),
            QStringLiteral("片头混剪.mp4"), QStringLiteral("声音素材 · 第三段.wav"),
            QStringLiteral("封面设计.png"), QStringLiteral("离线代理 · 预告片.mov"),
            QStringLiteral("现场录音.wav"), QStringLiteral("背景图.png"), QStringLiteral("延时摄影.mp4")};
        for (const auto& name : names) {
            const auto path = files.filePath(name);
            const auto index = static_cast<int>(items.size());
            const auto kind = index % 3;
            if (kind == 1) {
                QImage image(320, 180, QImage::Format_RGB32);
                QLinearGradient sky(0, 0, 320, 180);
                sky.setColorAt(0, QColor::fromHsv(index * 31, 165, 235));
                sky.setColorAt(1, QColor::fromHsv(210, 205, 143));
                QPainter p(&image);
                p.fillRect(image.rect(), sky);
                p.setPen(Qt::NoPen);
                p.setBrush(QColor(255, 244, 190));
                p.drawEllipse(150 + index * 8, 40, 38, 38);
                p.setBrush(QColor(0, 20, 50, 110));
                p.drawEllipse(-50, 90, 370, 200);
                p.end();
                QVERIFY(image.save(path));
            } else {
                QFile file(path);
                QVERIFY(file.open(QIODevice::WriteOnly));
            }
            const QFileInfo info(path);
            const auto id = QStringLiteral("fixture-%1").arg(index);
            Json metadata{{"media_type", kind == 0 ? "audio" : kind == 1 ? "image" : "video"},
                          {"codec", kind == 0 ? "pcm" : kind == 1 ? "png" : "h264"}};
            if (kind != 1) metadata["duration"] = 145 + index * 37;
            if (kind != 0) metadata["resolution"] = kind == 1 ? "320×180" : "1920×1080";
            items.push_back({{"id", id.toStdString()}, {"path", info.canonicalFilePath().toStdString()},
                             {"state", "ready"}, {"metadata", metadata}, {"size", info.size()},
                             {"modified", info.lastModified().toMSecsSinceEpoch()}});
            if (kind == 0) {
                auto graph = graphFromQuickSequence(volume(index)).graph.value();
                graph.documentId = id.toStdString();
                graph.nodes.front().params["source_path"] = info.canonicalFilePath().toStdString();
                QSettings().setValue("project/mediaGraphs/" + id, QByteArray::fromStdString(graph.toJson().dump()));
            }
        }
        QSettings().setValue(project_media::itemsKey, QByteArray::fromStdString(Json{{"version", 1}, {"items", items}}.dump()));
        MainWindow window;
        window.resize(1120, 660);
        window.show();
        window.navigateTo(0);
        auto* page = window.findChild<QWidget*>("project_media_page");
        auto* list = window.findChild<QListWidget*>("project_media_list");
        auto* mode = window.findChild<QPushButton*>("project_media_select");
        auto* all = window.findChild<QPushButton*>("project_select_all_button");
        auto* start = window.findChild<QPushButton*>("project_media_start");
        auto* menu = window.findChild<QMenu*>("project_media_card_menu");
        QVERIFY(page && list && mode && all && start && menu);
        QTRY_VERIFY(page->isVisible() && list->isVisible());
        QCOMPARE(list->count(), names.size());
        const auto rect = [&](int row) { return list->visualItemRect(list->item(row)); };
        QTRY_VERIFY(rect(0).isValid() && rect(1).left() > rect(0).right());
        auto save = [&window](const QString& name) {
            const auto root = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
            if (root.isEmpty()) return;
            const QDir path(QDir(root).filePath("tasks"));
            QVERIFY(QDir().mkpath(path.path()));
            QVERIFY(window.grab().save(path.filePath(name + ".png")));
        };
        // A themed scrollbar can be narrower than Qt's native metric. Make
        // sure IconMode still lays out a full row after a resize.
        const auto fillsRow = [&] {
            int column = 0;
            while (column + 1 < list->count() && rect(column + 1).top() == rect(0).top()) ++column;
            const auto gap = list->viewport()->width() - rect(column).right() - 1;
            return gap >= 0 && gap <= list->style()->pixelMetric(QStyle::PM_ScrollBarExtent) + column + 1;
        };
        QTest::qWait(150);
        QTRY_VERIFY(fillsRow());
        save("cards");
        // A wider themed scrollbar must shrink the cells instead of wrapping
        // the last card onto a new row. Exercise a live style change too.
        const auto initialStyle = list->styleSheet();
        const int initialWidth = list->gridSize().width();
        int lastColumn = 0;
        while (lastColumn + 1 < list->count() && rect(lastColumn + 1).top() == rect(0).top()) ++lastColumn;
        list->setStyleSheet(QStringLiteral("QScrollBar:vertical { width: 18px; margin: 4px; }"));
        list->doItemsLayout();
        QTRY_COMPARE(rect(lastColumn).top(), rect(0).top());
        if (!list->style()->pixelMetric(QStyle::PM_ScrollView_ScrollBarOverlap, nullptr, list->verticalScrollBar()))
            QVERIFY(list->gridSize().width() < initialWidth);
        list->setStyleSheet(initialStyle);
        QTRY_VERIFY(fillsRow());
        mode->click();
        QCoreApplication::processEvents();
        QVERIFY(all->isVisible() && !start->isEnabled());
        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, rect(0).center());
        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, rect(2).center());
        QCOMPARE(list->selectedItems().size(), 2);
        QCOMPARE(list->item(0)->checkState(), Qt::Checked);
        QVERIFY(start->isEnabled());
        QCOMPARE(start->accessibleName(), QStringLiteral("开始选中"));
        save("selection");
        auto* invert = page->findChild<QPushButton*>("project_invert_selection_button");
        auto* search = page->findChild<QLineEdit*>("project_media_search");
        QVERIFY(invert && search);
        search->setText(names.first());
        QVERIFY(!list->item(0)->isHidden() && list->item(1)->isHidden());
        invert->click();
        search->clear();
        QCOMPARE(list->selectedItems().size(), list->count() - 2);
        for (int i = 0; i < list->count(); ++i)
            QCOMPARE(list->item(i)->checkState(), (i == 0 || i == 2) ? Qt::Unchecked : Qt::Checked);
        invert->click();
        QCOMPARE(list->selectedItems().size(), 2);
        all->click(); QCOMPARE(list->selectedItems().size(), list->count());
        all->click(); QVERIFY(list->selectedItems().isEmpty());
        mode->click();
        QVERIFY(applyApplicationLanguage("en"));
        QCOMPARE(start->accessibleName(), QStringLiteral("Start all"));
        theme::apply(*qApp, theme::Mode::light);
        window.resize(760, 500);
        QCoreApplication::processEvents();
        QTRY_VERIFY(fillsRow());
        for (int row = 0; row < list->count(); ++row)
            QVERIFY(rect(row).left() >= 0 && rect(row).right() < list->viewport()->width());
        save("cards-light");
        QTRY_VERIFY(list->property("thumbnailCacheKiB").toInt() > 0);
        QVERIFY(list->property("thumbnailCacheKiB").toInt() <= 4096);
        const QPersistentModelIndex firstCard(list->model()->index(0, 0));
        page->hide();
        QCOMPARE(list->property("thumbnailCacheKiB").toInt(), 0);
        page->show();
        QCoreApplication::processEvents();
        QVERIFY(firstCard.isValid());

        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, rect(0).bottomRight() - QPoint(70, 29));
        QTRY_VERIFY(menu->isVisible());
        QVERIFY(menu->actions().contains(page->findChild<QAction*>("project_media_node_file")));
        QCOMPARE(page->findChild<QAction*>("project_media_open")->text(), QStringLiteral("Edit in node editor"));
        menu->close();
        const auto trash = rect(0).bottomLeft() + QPoint(30, -29);
        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, trash);
        QCOMPARE(list->count(), names.size());
        QVERIFY(QSettings().contains("project/mediaGraphs/fixture-0"));
        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, trash);
        QCOMPARE(list->count(), names.size() - 1);
        QVERIFY(!QSettings().contains("project/mediaGraphs/fixture-0"));
        QVERIFY(QSettings().contains("project/mediaGraphs/fixture-3"));
        QVERIFY(QFileInfo::exists(files.filePath(names.first())));
        theme::apply(*qApp, theme::Mode::gray);
    }
    void nodeFileAppliesToCurrentMediaOnly() {
        QTemporaryDir files;
        QVERIFY(files.isValid());
        Json items = Json::array();
        for (const auto& id : {QStringLiteral("one"), QStringLiteral("two")}) {
            QFile input(files.filePath(id + ".wav"));
            QVERIFY(input.open(QIODevice::WriteOnly));
            input.close();
            const QFileInfo source(input);
            items.push_back({{"id", id.toStdString()}, {"path", source.canonicalFilePath().toStdString()}, {"state", "ready"},
                {"metadata", {{"media_type", "audio"}}}, {"size", source.size()}, {"modified", source.lastModified().toMSecsSinceEpoch()}});
        }
        QSettings settings;
        settings.setValue(project_media::itemsKey, QByteArray::fromStdString(Json{{"version", 1}, {"items", items}}.dump()));
        EditorWorkspace editor;
        int manual = 0;
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        std::unique_ptr<QWidget> page(createProjectWorkflowPage(&editor, nullptr, [] {}, &queue, {}, {}, [&] { ++manual; }));
        page->resize(720, 440);
        page->show();
        auto* list = page->findChild<QListWidget*>("project_media_list");
        auto* apply = page->findChild<QAction*>("project_media_node_file");
        auto* open = page->findChild<QAction*>("project_media_open");
        QVERIFY(list && apply && open);
        list->setCurrentRow(1);
        const auto graph = graphFromQuickSequence(volume(-1));
        QVERIFY(graph.graph.has_value());
        const auto path = files.filePath(QStringLiteral("减弱音量.json"));
        QVERIFY(editor.persistence()->saveJson(path, *graph.graph));
        apply->trigger();
        auto* picker = page->findChild<QFileDialog*>("project_media_node_picker");
        QVERIFY(picker);
        bool accepted = false;
        QTimer::singleShot(0, page.get(), [&] {
            auto* preview = page->findChild<QDialog*>("project_media_batch_template_dialog");
            if (!preview) return;
            auto* submit = preview->findChild<QPushButton*>("project_media_batch_apply_confirm");
            if (!submit || !submit->isEnabled()) { preview->reject(); return; }
            accepted = true;
            submit->click();
        });
        emit picker->fileSelected(path);
        picker->reject();
        QVERIFY(accepted);
        QVERIFY(!settings.contains("project/mediaGraphs/one"));
        QVERIFY2(settings.contains("project/mediaGraphs/two"), qPrintable(page->findChild<QLabel*>("project_media_status")->text()));
        QVERIFY(queue.tasks().empty());
        list->setCurrentRow(1);
        open->trigger();
        QCOMPARE(manual, 1);
        QCOMPARE(editor.mediaId(), QStringLiteral("two"));
        QCOMPARE(editor.sourcePath(), QFileInfo(files.filePath("two.wav")).canonicalFilePath());
        QCOMPARE(editor.commands()->graph().nodes.size(), 3u);
        QVERIFY(!editor.dirty());
        const auto first = list->visualItemRect(list->item(0));
        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, first.bottomLeft() + QPoint(158, -29));
        QCOMPARE(manual, 2);
        QCOMPARE(editor.mediaId(), QStringLiteral("one"));
        QCOMPARE(editor.commands()->graph().nodes.size(), 2u);
        QVERIFY(!settings.contains("project/mediaGraphs/one"));
        QVERIFY(applyApplicationLanguage("en"));
        page->resize(940, 480);
        QCoreApplication::processEvents();
        const auto translated = list->visualItemRect(list->item(0));
        QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, translated.bottomRight() - QPoint(125, 29));
        QCOMPARE(manual, 3);
    }
    void filePickerCancellationLeavesProjectUntouched() {
        EditorWorkspace editor;
        std::unique_ptr<QWidget> page(createProjectWorkflowPage(&editor, nullptr, [] {}, nullptr, {}));
        const auto* status = page->findChild<QLabel*>("project_media_status");
        auto* choose = page->findChild<QPushButton*>("project_media_import");
        QVERIFY(status && choose);
        const auto before = status->text();
        choose->click();
        auto* picker = page->findChild<QFileDialog*>("project_media_picker");
        QVERIFY(picker);
        QSignalSpy selected(picker, &QFileDialog::filesSelected);
        picker->reject();
        QCoreApplication::processEvents();
        QCOMPARE(selected.count(), 0);
        QCOMPARE(page->findChild<QListWidget*>("project_media_list")->count(), 0);
        QCOMPARE(status->text(), before);
        QVERIFY(editor.sourcePath().isEmpty());
    }
    void nativeFailureCancelAndRetry() {
        if (!canRunNative()) QSKIP("Requires FFMPEGPP_LIB and FFmpeg tools");
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto input = files.filePath("retry.wav");
        QFile bad(input);
        QVERIFY(bad.open(QIODevice::WriteOnly));
        QVERIFY(bad.write("invalid audio") > 0);
        bad.close();
        EditorWorkspace editor;
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        auto sequence = volume(-1);
        // Several serial steps allow the queue to observe a live native request.
        for (int i = 0; i < 7; ++i) sequence.steps.push_back({createQuickConfigNode(Type::audioVolume, Media::audio).value()});
        const auto graph = graphFromQuickSequence(sequence);
        QVERIFY(graph);
        const auto ids = queue.enqueueGraph(*graph.graph, input);
        QCOMPARE(ids.size(), 1);
        const auto id = ids.first();
        const auto output = queue.tasks().first().plan.outputPath;
        queue.startAll();
        QTRY_COMPARE_WITH_TIMEOUT(queue.tasks().first().status, TaskStatus::failed, 15000);
        QVERIFY(!queue.tasks().first().error.isEmpty());
        QCOMPARE(queue.tasks().first().completedSteps, 0);
        QVERIFY(!QFileInfo::exists(output));

        const auto valid = files.filePath("valid.wav");
        QVERIFY(generateAudio(valid));
        QFile audio(valid);
        QVERIFY(audio.open(QIODevice::ReadOnly));
        QVERIFY(bad.open(QIODevice::WriteOnly | QIODevice::Truncate));
        QCOMPARE(bad.write(audio.readAll()), audio.size());
        bad.close();
        QVERIFY(queue.retryTask(id));
        QCOMPARE(queue.tasks().first().status, TaskStatus::pending);
        queue.startAll();
        QTRY_VERIFY_WITH_TIMEOUT(!queue.tasks().first().activeRequestId.isEmpty(), 5000);
        QVERIFY(queue.cancelTask(id));
        QCOMPARE(queue.tasks().first().status, TaskStatus::cancelling);
        QVERIFY(!queue.removeTask(id));
        QTRY_COMPARE_WITH_TIMEOUT(queue.tasks().first().status, TaskStatus::cancelled, 15000);
        QVERIFY(!QFileInfo::exists(output));
        QCOMPARE(queue.activeCount(), 0);
        QVERIFY(queue.retryTask(id));
        QCOMPARE(queue.tasks().first().completedSteps, 0);
        queue.startAll();
        QTRY_VERIFY_WITH_TIMEOUT(!queue.isScheduling(), 30000);
        const auto& task = queue.tasks().first();
        QVERIFY2(task.status == TaskStatus::completed, qPrintable(task.error));
        QCOMPARE(task.completedSteps, 8);
        QVERIFY(task.outputBytes > 0);
        const auto probe = probeRuntimePath(queue.runtimeBackend(), output, task.plan.runtime);
        QVERIFY(probe.at("success") == true && probe.at("data").at("media_type") == "audio");
        QVERIFY(queue.removeTask(id));
        QVERIFY(QFileInfo::exists(output));
    }
    void sameMediaReprobeGuardsSingleAdmissionAndPreservesEdits() {
        QTemporaryDir files;
        QFile input(files.filePath("shorter.mp4"));
        QVERIFY(input.open(QIODevice::WriteOnly));
        input.close();
        const QFileInfo source(input);
        EditorWorkspace editor;
        auto* stack = editor.commands();
        const auto id = QString::fromStdString(stack->graph().documentId.value());
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        QSettings settings;
        // Recreate the project page with the result of a successful same-path probe.
        const auto project = [&](int duration) {
            const Json item{{"id", id.toStdString()}, {"path", source.canonicalFilePath().toStdString()}, {"state", "ready"},
                {"metadata", {{"media_type", "video"}, {"duration", duration}}}, {"size", source.size()},
                {"modified", source.lastModified().toMSecsSinceEpoch()}};
            settings.setValue(project_media::itemsKey, QByteArray::fromStdString(Json{{"version", 1}, {"items", {item}}}.dump()));
            return std::unique_ptr<QWidget>(createProjectWorkflowPage(&editor, nullptr, [] {}, &queue, {}));
        };
        auto page = project(10);
        const auto open = [&] {
            page->findChild<QListWidget*>("project_media_list")->setCurrentRow(0);
            page->findChild<QAction*>("project_media_open")->trigger();
        };
        open();
        QCOMPARE(editor.mediaId(), id);
        auto draft = emptyQuickSequence(Media::video);
        auto clip = createQuickConfigNode(Type::clip, Media::video).value();
        clip.params["end_time"] = 8;
        draft.steps.push_back({clip});
        draft.steps.push_back({createQuickConfigNode(Type::videoReverse, Media::video).value(), false});
        QString error;
        QVERIFY2(applyQuickSequence(&editor, draft, &error), qPrintable(error));
        QVERIFY2(saveProjectMediaGraph(&editor, &error), qPrintable(error));
        QVERIFY(editor.taskValidationErrors().isEmpty());
        QVERIFY(projectMediaQueueError(&editor).isEmpty());
        const auto saved = stack->graph().toJson();
        const auto key = "project/mediaGraphs/" + id;
        const auto snapshot = settings.value(key).toByteArray();
        page = project(4);
        QVERIFY(queue.enqueueCurrentSource(&editor, &error).isEmpty());
        QVERIFY2(error.contains(QStringLiteral("重新打开")), qPrintable(error));
        QVERIFY(stack->graph().toJson() == saved);

        editor.setProperty(pendingQuickDraftProperty, id);
        open();
        QCOMPARE(editor.property(pendingQuickDraftProperty).toString(), id);
        QVERIFY(stack->graph().toJson() == saved);
        editor.setProperty(pendingQuickDraftProperty, {});
        QVERIFY(stack->edit([](auto& graph) { graph.nodes.back().x += 42; }));
        const auto edited = stack->graph().toJson();
        open();
        QVERIFY(editor.dirty());
        QVERIFY(stack->graph().toJson() == edited);
        QVERIFY(stack->undo());
        QVERIFY(!editor.dirty());
        const auto undo = stack->undoCount();
        const auto redo = stack->redoCount();
        QVERIFY(undo > 0 && redo > 0);
        open();
        QCOMPARE(stack->undoCount(), undo);
        QCOMPARE(stack->redoCount(), redo);
        QCOMPARE(settings.value(key).toByteArray(), snapshot);
        const auto refreshed = quickSequenceFromGraph(stack->graph());
        QVERIFY2(refreshed, qPrintable(refreshed.errors.join('\n')));
        QCOMPARE(refreshed.sequence->steps.size(), 2u);
        QVERIFY(!refreshed.sequence->steps.back().enabled);
        QVERIFY(refreshed.sequence->source.params.at("source_metadata").at("duration") == 4);
        QVERIFY2(saveProjectMediaGraph(&editor, &error), qPrintable(error));
        QVERIFY(queue.enqueueCurrentSource(&editor, &error).isEmpty());
        QVERIFY2(error.contains(QStringLiteral("4 秒")), qPrintable(error));
        QVERIFY(queue.tasks().isEmpty());
        QVERIFY(stack->redo());
        QVERIFY(stack->graph().toJson() == edited);
        QVERIFY(stack->undo());
        QVERIFY(!editor.dirty());
    }
    void batchFailureNoticeRetranslatesWithoutChangingData() {
        QTemporaryDir files;
        EditorWorkspace editor;
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        QSettings settings;
        Json items = Json::array();
        const auto name = QStringLiteral("尚未配置 %1.mp4");
        for (const auto& file : {name, QStringLiteral("状态 %2.mp4")}) {
            QFile input(files.filePath(file));
            QVERIFY(input.open(QIODevice::WriteOnly));
            input.close();
            const QFileInfo source(input);
            const auto path = source.canonicalFilePath().toStdString();
            const auto id = source.baseName().toStdString();
            items.push_back({{"id", id}, {"path", path}, {"state", "ready"}, {"metadata", {{"media_type", "video"}}},
                {"size", source.size()}, {"modified", source.lastModified().toMSecsSinceEpoch()}});
            if (file == name) continue;
            model::PipelineGraph graph;
            graph.documentId = id;
            graph.nodes.emplace_back("source", Type::start, Json{{"source_path", path}});
            graph.nodes.emplace_back("clip", Type::clip, Json{{"尚未配置 %1", 1}});
            graph.nodes.emplace_back("sink", Type::output);
            graph.connections = {{"a", "source", "clip"}, {"b", "clip", "sink"}};
            settings.setValue("project/mediaGraphs/" + source.baseName(), QByteArray::fromStdString(graph.toJson().dump()));
        }
        settings.setValue(project_media::itemsKey, QByteArray::fromStdString(Json{{"version", 1}, {"items", items}}.dump()));
        std::unique_ptr<QWidget> page(createProjectWorkflowPage(&editor, nullptr, [] {}, &queue, {}));
        auto* batch = page->findChild<QAction*>("queue_add_all");
        auto* status = page->findChild<QLabel*>("project_media_status");
        QVERIFY(batch && status);
        batch->trigger();
        const auto raw = queue.lastError();
        QVERIFY2(raw.contains(QStringLiteral("尚未配置 %1")), qPrintable(raw));
        const auto chinese = status->text();
        QVERIFY(chinese.contains(QStringLiteral("已加入 0 个任务 · 跳过 2 项")));
        QVERIFY(chinese.contains(name + QStringLiteral(" · 尚未配置")));
        for (int round = 0; round < 2; ++round) {
            QVERIFY(applyApplicationLanguage("en"));
            QVERIFY2(status->text().contains("Added 0 tasks · skipped 2 items"), qPrintable(status->text()));
            QVERIFY(status->text().contains(name + QStringLiteral(" · Not configured")));
            QVERIFY(status->text().contains(QStringLiteral("状态 %2.mp4 · ") + raw));
            QVERIFY(applyApplicationLanguage("zh"));
            QCOMPARE(status->text(), chinese);
        }
        QVERIFY(queue.tasks().isEmpty());
        QCOMPARE(importProjectMediaFiles(page.get(), {files.filePath(name)}), 0);
        QVERIFY(!status->text().contains(name));
        QVERIFY(!status->text().contains(raw));
    }
    void mediaSwitchAndBatchExecution() {
        if (!canRunNative()) QSKIP("Requires FFMPEGPP_LIB and FFmpeg tools");
        QTemporaryDir files;
        const auto a = files.filePath("first.wav");
        const auto b = files.filePath("second.wav");
        const auto c = files.filePath("unconfigured.wav");
        QVERIFY(generateAudio(a));
        QVERIFY(QFile::copy(a, b));
        QVERIFY(QFile::copy(a, c));
        RuntimeSettings runtime;
        runtime.defaultOutputDir = files.filePath("outputs");
        runtime.intermediateDir = files.filePath("scratch");
        runtime.probeThreads = 2;
        QVERIFY(saveRuntimeSettings(runtime));
        EditorWorkspace editor;
        TaskQueue queue(editor.runtimeBackend(), files.filePath("queue.json"));
        int opened = 0, library = 0;
        auto makePage = [&] {
            return std::unique_ptr<QWidget>(createProjectWorkflowPage(&editor, nullptr, [&]{++opened;}, &queue, [&]{++library;}));
        };
        auto page = makePage();
        QCOMPARE(importProjectMediaFiles(page.get(), {}), 0);
        QCOMPARE(importProjectMediaFiles(page.get(), {a, b, c, a, files.filePath("absent.wav")}), 3);
        QTRY_COMPARE_WITH_TIMEOUT(page->property("readyCount").toInt(), 3, 15000);
        auto open = [&](int row, const char* button) {
            page->findChild<QListWidget*>("project_media_list")->setCurrentRow(row);
            page->findChild<QAction*>(button)->trigger();
        };
        open(0, "project_media_open");
        QCOMPARE(opened, 1);
        QCOMPARE(editor.sourcePath(), a);
        const auto firstId = editor.mediaId();
        QVERIFY(!firstId.isEmpty());
        QString error;
        QVERIFY2(applyQuickSequence(&editor, volume(3), &error), qPrintable(error));
        QVERIFY2(saveProjectMediaGraph(&editor, &error), qPrintable(error));
        QVERIFY(!editor.dirty());
        const auto graphA = editor.commands()->graph().toJson();
        open(1, "project_media_apply_library");
        QCOMPARE(library, 1);
        QVERIFY(editor.mediaId() != firstId);
        QCOMPARE(editor.sourcePath(), b);
        QCOMPARE(editor.commands()->graph().nodes.size(), 2u);
        page.reset(); // template application survives the route cache evicting the project
        QVERIFY2(applyQuickSequence(&editor, volume(-8), &error), qPrintable(error));
        QVERIFY2(saveProjectMediaGraph(&editor, &error), qPrintable(error));
        page = makePage();
        open(0, "project_media_open");
        QCOMPARE(editor.mediaId(), firstId);
        QVERIFY(editor.commands()->graph().toJson() == graphA);
        page->findChild<QAction*>("queue_add_all")->trigger();
        QCOMPARE(queue.tasks().size(), 2);
        const auto status = page->findChild<QLabel*>("project_media_status")->text();
        QVERIFY2(status.contains("unconfigured.wav") && status.contains(QStringLiteral("尚未配置")), qPrintable(status));
        QCOMPARE(queue.tasks().at(0).plan.inputPath, a);
        QCOMPARE(queue.tasks().at(1).plan.inputPath, b);
        QVERIFY(queue.tasks().at(0).plan.sourceGraph == graphA);
        QCOMPARE(queue.tasks().at(0).plan.steps.first().params.at("options").at("af_filters").at(0).get<std::string>(), "volume=3dB");
        QCOMPARE(queue.tasks().at(1).plan.steps.first().params.at("options").at("af_filters").at(0).get<std::string>(), "volume=-8dB");
        QCOMPARE(queue.tasks().at(0).status, TaskStatus::pending);
        QCOMPARE(queue.tasks().at(0).plan.outputPath, files.filePath("outputs/first_out.wav"));
        QCOMPARE(queue.tasks().at(1).plan.outputPath, files.filePath("outputs/second_out.wav"));
        QCOMPARE(queue.tasks().first().plan.runtime.intermediateDir, runtime.intermediateDir);
        QVERIFY(queue.setSettings({2, false}));
        // The project action reuses the two existing snapshots, leaving an
        // unrelated plan from another workflow untouched.
        const auto unrelated = queue.enqueueGraph(graphFromQuickSequence(volume(1)).graph.value(), c);
        QCOMPARE(unrelated.size(), 1);
        auto* start = page->findChild<QPushButton*>("project_media_start");
        QVERIFY(start && start->isEnabled());
        start->click();
        QCOMPARE(queue.tasks().size(), 3);
        QCOMPARE(queue.activeCount(), 2);
        QCOMPARE(start->accessibleName(), QStringLiteral("暂停全部"));
        start->click();
        QVERIFY(queue.isPaused());
        QCOMPARE(start->accessibleName(), QStringLiteral("继续任务"));
        start->click();
        QVERIFY(!queue.isPaused());
        QTRY_VERIFY_WITH_TIMEOUT(!queue.isScheduling(), 30000);
        QCOMPARE(queue.tasks().last().status, TaskStatus::pending);
        QVERIFY(queue.removeTask(unrelated.first()));
        for (const auto& task : queue.tasks()) {
            QVERIFY2(task.status == TaskStatus::completed, qPrintable(task.error));
            QVERIFY(task.outputBytes > 0);
            QCOMPARE(QFileInfo(task.plan.outputPath).size(), task.outputBytes);
            QCOMPARE(task.completedSteps, 1);
            qInfo() << task.plan.label << task.plan.outputPath << task.outputBytes << "bytes";
            const auto probe = probeRuntimePath(queue.runtimeBackend(), task.plan.outputPath, runtime);
            QVERIFY(probe.at("success") == true && probe.at("data").at("media_type") == "audio");
        }
        QFile first(queue.tasks().first().plan.outputPath), second(queue.tasks().back().plan.outputPath);
        QVERIFY(first.open(QIODevice::ReadOnly) && second.open(QIODevice::ReadOnly));
        QVERIFY(first.readAll() != second.readAll());
    }
    void queueDetailsFollowTaskAcrossRefreshes() {
        theme::apply(*qApp, theme::Mode::gray);
        QTemporaryDir files;
        QVERIFY(files.isValid());
        const auto historyPath = files.filePath("history.json");
        const auto backend = std::make_shared<backend::CAbiBackend>();
        const auto source = QDir::root().filePath(QStringLiteral("Studio/Inputs/夜航 · 片头.wav"));
        const auto longName = QString(145, 'x') + " & 80%.wav";
        // Fixture history only. None of the paths below are created or executed.
        {
            auto sequence = volume(2);
            for (const auto type : {Type::audioNormalize, Type::audioFade})
                sequence.steps.push_back({createQuickConfigNode(type, Media::audio).value(), true});
            const auto graph = graphFromQuickSequence(sequence).graph.value();
            TaskQueue queue(backend, historyPath);
            for (const auto& input : {files.filePath("other.wav"), source, files.filePath(longName)})
                QCOMPARE(queue.enqueueGraph(graph, input).size(), 1);
        }
        QFile history(historyPath);
        QVERIFY(history.open(QIODevice::ReadOnly));
        auto saved = Json::parse(history.readAll().toStdString());
        history.close();
        auto& done = saved["tasks"][1];
        done["status"] = static_cast<int>(TaskStatus::completed);
        done["completed_steps"] = 3;
        done["output_bytes"] = 8912896;
        done["created"] = "2026-12-19T14:12:06.000Z";
        done["finished"] = "2026-12-19T14:12:24.000Z";
        auto& failed = saved["tasks"][2];
        failed["status"] = static_cast<int>(TaskStatus::failed);
        // A verified plan rebuilds its label from the source file.
        failed["label"] = "<b>ignored</b>";
        failed["error"] = "<a href='file:///example'>Test</a>";
        QVERIFY(history.open(QIODevice::WriteOnly | QIODevice::Truncate));
        const auto bytes = QByteArray::fromStdString(saved.dump());
        QCOMPARE(history.write(bytes), bytes.size());
        history.close();
        TaskQueue queue(backend, historyPath);
        QCOMPARE(queue.tasks().size(), 3);
        const auto otherId = queue.tasks().first().id;
        const auto failedId = queue.tasks().last().id;
        std::unique_ptr<QWidget> page(createTaskQueuePage(&queue, nullptr));
        page->resize(688, 431);
        page->show();
        auto* table = page->findChild<QTableWidget*>("task_queue_table");
        auto* details = page->findChild<QPushButton*>("task_queue_details");
        auto* search = page->findChild<QLineEdit*>("task_queue_search");
        QVERIFY(table && search && details && !details->isEnabled());
        table->selectAll();
        QVERIFY(!details->isEnabled());
        table->clearSelection();
        table->selectRow(1);
        QVERIFY(details->isEnabled());
        details->click();
        auto* dialog = page->findChild<QDialog*>("task_queue_detail_dialog");
        QVERIFY(dialog && dialog->isVisible() && !dialog->isModal());
        auto* title = dialog->findChild<QLabel*>("task_detail_title");
        auto* status = dialog->findChild<QLabel*>("task_detail_status");
        auto* input = dialog->findChild<QLabel*>("task_detail_input");
        auto* size = dialog->findChild<QLabel*>("task_detail_size");
        auto* error = dialog->findChild<QLabel*>("task_detail_error");
        auto* steps = dialog->findChild<QTableWidget*>("task_detail_steps");
        auto* progress = dialog->findChild<QProgressBar*>("task_detail_progress");
        auto* scroll = dialog->findChild<QScrollArea*>();
        QVERIFY(title && status && input && size && error && steps && progress && scroll);
        QCOMPARE(input->text(), QDir::toNativeSeparators(source));
        QCOMPARE(status->text(), QStringLiteral("已完成"));
        QCOMPARE(progress->value(), 3);
        QCOMPARE(steps->rowCount(), 3);
        QCOMPARE(steps->item(2, 1)->text(), QStringLiteral("已完成"));
        QVERIFY(steps->item(0, 0)->text().contains(QStringLiteral("调整音量")));
        QVERIFY(size->text() != QStringLiteral("—") && error->isHidden());
        QCoreApplication::processEvents();
        const auto root = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        if (!root.isEmpty()) {
            const QDir folder(QDir(root).filePath("tasks"));
            QVERIFY(QDir().mkpath(folder.path()));
            QVERIFY(dialog->grab().save(folder.filePath("detail.png")));
        }
        QVERIFY(applyApplicationLanguage("en"));
        QCOMPARE(details->text(), QStringLiteral("Task details"));
        QCOMPARE(status->text(), QStringLiteral("Completed"));
        QVERIFY(steps->item(0, 0)->text().contains("Audio Volume"));
        table->cellActivated(2, 0);
        QCOMPARE(title->text(), longName);
        QCOMPARE(title->textFormat(), Qt::PlainText);
        QCOMPARE(error->textFormat(), Qt::PlainText);
        QVERIFY(error->isVisible() && error->text().startsWith("<a href="));
        dialog->resize(360, 290);
        QCoreApplication::processEvents();
        QCOMPARE(scroll->horizontalScrollBar()->maximum(), 0);
        QVERIFY(scroll->verticalScrollBar()->maximum() > 0);
        search->setText("other.wav");
        QVERIFY(!details->isEnabled());
        QVERIFY(queue.removeTask(otherId));
        QCOMPARE(title->text(), longName);
        QVERIFY(queue.retryTask(failedId));
        QCOMPARE(status->text(), QStringLiteral("Pending"));
        QCOMPARE(progress->value(), 0);
        QVERIFY(error->isHidden());
        QVERIFY(queue.cancelTask(failedId));
        QCOMPARE(status->text(), QStringLiteral("Cancelled"));
        QVERIFY(queue.removeTask(failedId));
        QCOMPARE(title->text(), QStringLiteral("Task removed"));
        QVERIFY(!input->isVisible() && !steps->isVisible() && !error->isVisible());
        QVERIFY(applyApplicationLanguage("zh"));
        QCOMPARE(title->text(), QStringLiteral("任务已移除"));
    }
};

QTEST_MAIN(WorkflowTests)
#include "workflow_tests.moc"
