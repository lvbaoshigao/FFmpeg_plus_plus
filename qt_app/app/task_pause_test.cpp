#include "general_settings.h"
#include "quick_mode.h"
#include "task_queue.h"
#include "task_queue_worker.h"

#include <QAction>
#include <QFile>
#include <QLabel>
#include <QPushButton>
#include <QScopeGuard>
#include <QSemaphore>
#include <QSettings>
#include <QStandardPaths>
#include <QTableWidget>
#include <QTemporaryDir>
#include <QThreadPool>
#include <QtConcurrent/QtConcurrentRun>
#include <QtTest>

using namespace ffmpegpp;
using namespace ffmpegpp::app;

class TaskPauseTest final : public QObject {
    Q_OBJECT
    QTemporaryDir config_;
    model::PipelineGraph graph_;
private slots:
    void initTestCase() {
        QVERIFY(config_.isValid());
        QCoreApplication::setOrganizationName(QStringLiteral("ffmpegpp-task-pause-tests"));
        QStandardPaths::setTestModeEnabled(true);
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, config_.path());
        QSettings::setPath(QSettings::IniFormat, QSettings::SystemScope, config_.filePath("system"));
        auto sequence = emptyQuickSequence(model::MediaType::audio);
        auto volume = createQuickConfigNode(model::PipelineStepType::audioVolume, model::MediaType::audio).value();
        volume.params["volume_db"] = 1;
        sequence.steps.push_back({volume, true});
        sequence.output.params = {{"naming_mode", "suffix"}, {"naming_value", "_out"}};
        const auto compiled = graphFromQuickSequence(sequence);
        QVERIFY(compiled);
        graph_ = *compiled.graph;
    }

    void pauseDuringDispatch_data() {
        QTest::addColumn<bool>("startAll");
        QTest::newRow("resume-selected-batch") << false;
        QTest::newRow("start-all-including-unselected") << true;
    }
    void pauseDuringDispatch() {
        QFETCH(bool, startAll);
        QTemporaryDir files;
        QVERIFY(files.isValid());
        TaskQueue queue(std::make_shared<backend::CAbiBackend>(), files.filePath("queue.json"));
        QVERIFY(queue.setSettings({2, false}));
        // Missing sources finish deterministically without invoking any native tools.
        for (const auto* name : {"first.wav", "waiting.wav", "unselected.wav"})
            QCOMPARE(queue.enqueueGraph(graph_, files.filePath(name)).size(), 1);
        QSignalSpy finished(&queue, &TaskQueue::taskFinished);
        bool requested = false;
        connect(&queue, &TaskQueue::tasksChanged, &queue, [&] {
            if (!requested && queue.activeCount() == 1) {
                requested = true;
                queue.pauseScheduling();
            }
        });
        queue.startTasks({queue.tasks().at(0).id, queue.tasks().at(1).id});
        QVERIFY(queue.isPaused());
        QVERIFY(!queue.isScheduling());
        QCOMPARE(queue.activeCount(), 1);
        QCOMPARE(queue.tasks().at(1).status, TaskStatus::pending);
        QVERIFY(queue.setSettings({4, false}));
        QTRY_COMPARE(queue.activeCount(), 0);
        QCOMPARE(finished.size(), 1);
        QCOMPARE(queue.tasks().at(0).status, TaskStatus::failed);
        QVERIFY(!queue.canStartTask(queue.tasks().at(1)));
        QVERIFY(queue.canStartTask(queue.tasks().at(2)));
        QVERIFY(queue.isPaused());
        QSignalSpy changes(&queue, &TaskQueue::tasksChanged);
        queue.pauseScheduling();
        QCOMPARE(changes.size(), 0);
        if (startAll) queue.startAll();
        else queue.resumeScheduling();
        QVERIFY(!changes.isEmpty());
        QVERIFY(!queue.isPaused());
        QTRY_VERIFY(!queue.isScheduling());
        QCOMPARE(finished.size(), startAll ? 3 : 2);
        QCOMPARE(queue.tasks().at(1).status, TaskStatus::failed);
        QCOMPARE(queue.tasks().at(2).status, startAll ? TaskStatus::failed : TaskStatus::pending);
    }

    void preserveRunningStepAndProgress() {
        auto state = std::make_shared<task_detail::RunState>();
        const auto current = state->beginStep("first", "transcode");
        state->setPaused(true);
        QVERIFY(!current->cancelled());
        state->completed.store(1);
        auto next = QtConcurrent::run(&task_detail::workerPool(), [state] {
            return state->beginStep("second", "_file_copy");
        });
        const auto cleanup = qScopeGuard([&] { state->setPaused(false); });
        const auto stage = [&] {
            const std::scoped_lock lock(state->mutex);
            return state->stage;
        };
        QTRY_COMPARE(stage(), QStringLiteral("paused"));
        QVERIFY(!next.isFinished());
        QVERIFY(!current->cancelled());
        state->setPaused(false);
        QTRY_VERIFY(next.isFinished());
        QVERIFY(!next.result()->cancelled());
        QCOMPARE(stage(), QStringLiteral("_file_copy"));
        QCOMPARE(state->completed.load(), 1);
    }

    void pauseAtWorkerBoundary_data() {
        QTest::addColumn<QString>("action");
        QTest::newRow("resume") << QStringLiteral("resume");
        QTest::newRow("stop") << QStringLiteral("stop");
        QTest::newRow("destroy") << QStringLiteral("destroy");
    }
    void pauseAtWorkerBoundary() {
        QFETCH(QString, action);
        QVERIFY(applyApplicationLanguage("zh"));
        QTemporaryDir files;
        QVERIFY(files.isValid());
        RuntimeSettings runtime;
        runtime.intermediateDir = files.filePath("work");
        QVERIFY(saveRuntimeSettings(runtime));
        QFile source(files.filePath("source.wav"));
        QVERIFY(source.open(QIODevice::WriteOnly));
        QCOMPARE(source.write("placeholder"), 11);
        source.close();

        // Hold the only pool slot until the UI has paused the dispatched task.
        auto& pool = task_detail::workerPool();
        const auto originalLimit = pool.maxThreadCount();
        pool.setMaxThreadCount(1);
        QSemaphore gate;
        auto blocker = QtConcurrent::run(&pool, [&gate] { gate.acquire(); });
        const auto cleanup = qScopeGuard([&] {
            gate.release();
            blocker.waitForFinished();
            pool.setMaxThreadCount(originalLimit);
        });
        auto backend = std::make_shared<backend::CAbiBackend>(files.filePath("missing-library").toStdString());
        auto queue = std::make_unique<TaskQueue>(backend, files.filePath("queue.json"));
        QVERIFY(queue->setSettings({1, false}));
        QCOMPARE(queue->enqueueGraph(graph_, source.fileName()).size(), 1);
        QCOMPARE(queue->enqueueGraph(graph_, files.filePath("waiting.wav")).size(), 1);
        std::unique_ptr<QWidget> page(createTaskQueuePage(queue.get(), nullptr));
        page->resize(688, 431);
        page->show();
        auto* start = page->findChild<QPushButton*>("task_queue_start");
        auto* pause = page->findChild<QPushButton*>("task_queue_pause");
        auto* stop = page->findChild<QAction*>("task_queue_stop");
        auto* summary = page->findChild<QLabel*>("task_queue_summary");
        auto* table = page->findChild<QTableWidget*>("task_queue_table");
        auto* clearAll = page->findChild<QAction*>("task_queue_clear_all");
        QVERIFY(start && pause && stop && summary && table && clearAll);
        QVERIFY(!pause->isEnabled() && clearAll->isEnabled());
        start->click();
        QVERIFY(pause->isEnabled() && !clearAll->isEnabled());
        pause->click();
        QVERIFY(queue->isPaused() && !clearAll->isEnabled());
        gate.release();
        QTRY_COMPARE(queue->tasks().first().activeStage, QStringLiteral("paused"));
        QCOMPARE(queue->tasks().first().status, TaskStatus::running);
        QCOMPARE(queue->tasks().last().status, TaskStatus::pending);
        QCOMPARE(table->item(0, 1)->text(), QStringLiteral("已暂停"));
        QVERIFY(applyApplicationLanguage("en"));
        QCOMPARE(table->item(0, 1)->text(), QStringLiteral("Paused"));
        QCOMPARE(pause->text(), QStringLiteral("Resume queue"));
        QVERIFY(summary->text().contains("Queue paused"));
        // A paused task must not block a different queue sharing the pool.
        auto unrelated = QtConcurrent::run(&pool, [] {});
        QTRY_VERIFY(unrelated.isFinished());
        if (action == "destroy") {
            queue.reset();
            QVERIFY(pool.waitForDone(5000));
            return;
        }
        if (action == "stop") {
            stop->trigger();
            QVERIFY(!clearAll->isEnabled());
        } else pause->click();
        QVERIFY(!queue->isPaused());
        QTRY_COMPARE(queue->activeCount(), 0);
        const auto expected = action == "stop" ? TaskStatus::cancelled : TaskStatus::failed;
        for (const auto& task : queue->tasks()) QCOMPARE(task.status, expected);
        QVERIFY(!pause->isEnabled() && clearAll->isEnabled());
        QCOMPARE(pause->text(), QStringLiteral("Pause all"));
    }
};

QTEST_MAIN(TaskPauseTest)
#include "task_pause_test.moc"
