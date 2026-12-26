package com.ffmpegpp.ffmpegpp_gui

import java.io.ByteArrayOutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class QueueModelTest {
    private val item = MediaItem("source", "/a/my clip.mp4", "my clip.mp4", "video",
        graph = JSONObject("""{"nodes":[{"params":{"files":["/b/one.mp4","/b/two.mp4"]}}]}"""))

    @Test fun fractionalPercentInEachStepIsMonotoneAndCapped() {
        val task = QueueTask("a", item, QueueStatus.RUNNING, steps = listOf("a", "b"))
        val low = task.updateProgress(JSONObject().put("progress", 0.8).put("speed", "1.2x"))
        assertEquals(0.004f, low.progress, 0.00001f)
        val next = low.copy(step = 1).updateProgress(JSONObject().put("progress", 33))
        assertEquals(0.665f, next.progress, 0.00001f)
        assertEquals("1.2x", next.stats.speed)
        assertEquals(next.progress, next.updateProgress(JSONObject().put("progress", -1)).progress)
        assertEquals(1f, next.updateProgress(JSONObject().put("progress", 400)).progress)
        assertFalse(task.updateProgress(JSONObject().put("progress", "N/A")).known)
        val paused = task.copy(status = QueueStatus.PAUSED)
        assertSame(paused, paused.updateProgress(JSONObject().put("progress", 100)))
    }

    @Test fun eachStepAndRetryWaitsForItsOwnProgressSignal() {
        val first = QueueTask("id", item, QueueStatus.RUNNING, steps = listOf("a", "b"))
            .updateProgress(JSONObject().put("progress", 100).put("speed", "2x"))
        val second = first.beginStep(1)
        assertEquals(.5f, second.progress, 0f)
        assertFalse(second.known)
        assertEquals(QueueStats(), second.stats)
        val unknown = second.updateProgress(JSONObject().put("progress", 0).put("remaining", "00:10"))
        assertNull(queueNotice(listOf(unknown))!!.percent)
        assertEquals("", queueNotice(listOf(unknown))!!.remaining)
        val measured = second.updateProgress(JSONObject().put("progress", 70).put("remaining", "unknown"))
        assertEquals(.85f, measured.progress, .0001f)
        assertEquals("", measured.stats.remaining)
        val retried = measured.beginStep(1)
        assertFalse(retried.known)
        assertEquals(.55f, retried.updateProgress(JSONObject().put("progress", 10)).progress, .0001f)
    }

    @Test fun mixedHistoryKeepsValidRowsAndPublishedFilesAfterInterruption() {
        val interrupted = QueueTask("saving", item, QueueStatus.SAVING, progress = 1f, known = true,
            stats = QueueStats(speed = "2x"), outputs = listOf(QueueOutput("/done", "done", 100)))
        val row = interrupted.toJson()
        row.getJSONArray("outputs").put(JSONObject()).put(interrupted.outputs.single().toJson())
        val saved = JSONArray().put(JSONObject().put("id", "saving").put("state", "unknown"))
            .put(row).put(QueueTask("pending", item).toJson())
        val tasks = restoredQueue(saved, false)
        assertEquals(listOf("saving", "pending"), tasks.map { it.id })
        assertEquals(QueueStatus.CANCELLED, tasks.first().status)
        assertEquals(interrupted.outputs, tasks.first().outputs)
        assertFalse(tasks.first().known)
        assertEquals(0f, tasks.first().progress, 0f)
        assertEquals(QueueStats(), tasks.first().stats)
        assertThrows(IllegalArgumentException::class.java) { restoredQueue(JSONArray().put(JSONObject()), false) }
    }

    @Test fun restoresOnlySafeStatesAndKeepsOutputMetadataAndLastFiftyLogs() {
        val tasks = QueueStatus.entries.map { status ->
            QueueTask(status.name, item, status, progress = .7f, steps = listOf("transcode"),
                outputs = listOf(QueueOutput("content://provider/document/1", "my clip.mp4", 700)),
                logs = List(90) { "line $it" })
        }
        val saved = JSONArray((tasks + tasks.first()).map { it.toJson() })
        val restored = restoredQueue(JSONArray(saved.toString()), false).associateBy { it.id }
        assertEquals(tasks.size, restored.size)
        assertEquals(QueueStatus.WAITING, restored.getValue("PAUSED").status)
        assertEquals(0f, restored.getValue("PAUSED").progress)
        for (state in listOf("RUNNING", "CANCELLING", "SAVING")) {
            assertEquals(QueueStatus.CANCELLED, restored.getValue(state).status)
            assertTrue(restored.getValue(state).message.contains("Interrupted"))
        }
        assertEquals("line 40", restored.getValue("DONE").logs.first())
        assertEquals(700L, restored.getValue("DONE").outputs.single().bytes)
        assertTrue(restored.getValue("WAITING").references("/b/two.mp4"))
    }

    @Test fun legacyHistoryMaintainsOutputsWithoutReplayingUnrecoverableCalls() {
        val row = JSONObject().put("id", "old").put("input_path", item.path).put("filename", item.name)
            .put("status", 2).put("output_path", "/video/out.mp4").put("output_size", 4700)
        val restored = restoredQueue(JSONArray().put(row), true).single()
        assertTrue(restored.legacy)
        assertEquals(QueueStatus.DONE, restored.status)
        assertEquals("/video/out.mp4", restored.outputs.single().location)
        row.put("status", 0)
        assertEquals(QueueStatus.CANCELLED, restoredQueue(JSONArray().put(row), true).single().status)
    }

    @Test fun boundsKeepAllNonterminalItemsAndNewestFinishedTasks() {
        val tasks = listOf(QueueStatus.DONE, QueueStatus.PAUSED, QueueStatus.CANCELLING,
            QueueStatus.FAILED, QueueStatus.WAITING, QueueStatus.SAVING, QueueStatus.RUNNING)
            .mapIndexed { i, s -> QueueTask(i.toString(), item, s) }
        assertEquals(listOf("1", "2", "3", "4", "5", "6"), boundedQueue(tasks, 6).map { it.id })
        assertEquals(5, boundedQueue(tasks, 2).size)
        assertEquals(listOf(2, 2, 1, 5, 8), listOf(-1, 0, 1, 5, 90).map(::queueLimit))
    }

    @Test fun cancelledAndPausedSlotsStayOccupiedAndOnlyRequestedTasksCanJumpTheQueue() {
        val rows = listOf(QueueStatus.PAUSED, QueueStatus.CANCELLING, QueueStatus.WAITING, QueueStatus.WAITING)
            .mapIndexed { index, state -> QueueTask(index.toString(), item, state) }
        assertNull(nextQueueTask(rows, 2, 2, true, listOf("3")))
        assertNull(nextQueueTask(rows, 2, 3, false, emptyList()))
        assertEquals("3", nextQueueTask(rows, 2, 3, false, listOf("unknown", "3"))!!.id)
        assertEquals("2", nextQueueTask(rows, 2, 3, true, emptyList())!!.id)
        assertNull(nextQueueTask(rows, 2, 1, true, listOf("2")))
    }

    @Test fun batchPauseBlocksBackfillAfterASavingWorkerFinishes() {
        val paused = QueueTask("a", item, QueueStatus.PAUSED)
        val waiting = QueueTask("b", item)
        val rows = listOf(paused, waiting)
        assertNull(nextQueueTask(rows, 1, 2, true, emptyList(), batchPaused = true))
        assertNull(nextQueueTask(rows, 1, 8, false, listOf("b"), batchPaused = true))
        assertEquals(waiting, nextQueueTask(rows, 1, 2, true, emptyList()))
        val saving = QueueTask("c", item, QueueStatus.SAVING)
        assertTrue(queueNotice(listOf(saving, waiting), batchPaused = true)!!.canResume)
        assertFalse(queueNotice(listOf(saving, waiting))!!.canResume)
    }

    @Test fun everyQueueStepGetsItsOwnNativeIdForProgressAndControl() {
        var next = 0
        val ids = QueueRequestIds { "native-${++next}" }
        val first = ids.next()
        assertEquals("native-1", first)
        assertEquals(first, ids.current())
        val second = ids.next()
        assertEquals("native-2", second)
        assertNotEquals(first, second)
        assertEquals(second, ids.current())
        ids.clear()
        assertNull(ids.current())
    }

    @Test fun pluginCheckpointsWaitForPauseAcknowledgementAndStayWithTheOwningRun() = runBlocking {
        val owner = QueuePauseGate()
        val other = QueuePauseGate()
        val pendingPause = CompletableDeferred<Unit>()
        var advanced = false
        val plugin = launch(start = CoroutineStart.UNDISPATCHED) {
            owner.checkpoint(pendingPause) {}
            advanced = true
        }
        assertTrue(owner.waiting)
        owner.pause()
        pendingPause.complete(Unit)
        yield()
        other.checkpoint(null) {}
        other.resume()
        assertFalse(advanced)
        owner.resume()
        plugin.join()
        assertTrue(advanced)
        assertFalse(owner.waiting)
    }

    @Test fun pluginMediaCopyPausesBetweenChunksWithoutAnActiveNativeRequest() = runBlocking {
        val gate = QueuePauseGate()
        val source = ByteArray(800_000) { it.toByte() }
        val destination = ByteArrayOutputStream()
        var requested = false
        var nativeSignals = 0
        suspend fun signal() = gate.signalIfNeeded { nativeSignals++; false }
        val copy = launch(start = CoroutineStart.UNDISPATCHED) {
            copyPluginMedia(source.inputStream(), destination) { copying ->
                if (!requested && destination.size() > 0) {
                    requested = true
                    if (signal()) gate.pause()
                }
                gate.checkpoint(null, copying) {}
            }
            gate.checkpoint(null) {}
        }
        assertTrue(gate.waiting)
        val stoppedAt = destination.size()
        assertTrue(stoppedAt in 1 until source.size)
        yield()
        assertEquals(stoppedAt, destination.size())
        assertTrue(signal())
        gate.resume()
        copy.join()
        assertArrayEquals(source, destination.toByteArray())
        assertEquals(0, nativeSignals)
        // A following transcode needs a real acknowledgement again.
        assertFalse(signal())
        assertEquals(1, nativeSignals)
    }

    @Test fun failedPluginCopyDoesNotHideNativeControlFailuresOnRetry() = runBlocking {
        val gate = QueuePauseGate()
        gate.checkpoint(null, copying = true) {}
        gate.reset()
        assertFalse(gate.signalIfNeeded { false })
        val failure = IllegalStateException("Native control failed")
        assertSame(failure, runCatching { gate.signalIfNeeded { throw failure } }.exceptionOrNull())
    }

    @Test fun cancellingAPausedPluginNeverStartsItsNextOperation() = runBlocking {
        val gate = QueuePauseGate()
        var cancelled = false
        gate.pause()
        val plugin = launch(start = CoroutineStart.UNDISPATCHED) {
            gate.checkpoint(null) { if (cancelled) throw CancellationException("Stopped") }
            fail("Cancelled plugin advanced")
        }
        cancelled = true
        gate.resume()
        plugin.join()
        assertTrue(plugin.isCancelled)
        assertFalse(gate.waiting)
    }

    @Test fun completedBatchExpiresItsControlsEvenBeforeTheNextBatchStarts() {
        val gate = ForegroundServiceRequestGate()
        assertTrue(gate.begin())
        val first = gate.batch
        assertTrue(first.isNotEmpty())
        assertFalse(gate.begin())
        assertEquals(first, gate.batch)
        gate.reset()
        assertTrue(gate.batch.isEmpty())
        assertTrue(gate.begin())
        assertNotEquals(first, gate.batch)
    }

    @Test fun failedForegroundServiceStartCanBeRetriedForTheNextQueueItem() {
        val gate = ForegroundServiceRequestGate()
        assertTrue(gate.begin())
        assertFalse(gate.begin())
        gate.reset() // startForegroundService threw for the current item
        assertTrue(gate.begin())
        assertFalse(gate.begin())
        gate.reset() // the queue drained normally
        assertTrue(gate.begin())
    }

    @Test fun finishedWorkflowStillRecordsOmittedStepsSeparately() {
        val task = QueueTask("steps", item, QueueStatus.DONE, step = 2,
            steps = listOf("plugin_node", "concat", "transcode"), skippedSteps = setOf(1))
        val restored = restoredQueue(JSONArray().put(task.toJson()), false).single()
        assertEquals(setOf(1), restored.skippedSteps)
        assertFalse(restored.stepCompleted(1))
        assertTrue(restored.stepCompleted(2))
        assertFalse(restored.copy(status = QueueStatus.FAILED).stepCompleted(2))
    }

    @Test fun protectsContainerInputsAndSkipsDependentCallsOnly() {
        val task = QueueTask("a", item)
        assertTrue(task.references(item.path))
        assertTrue(task.references("/b/one.mp4"))
        assertFalse(task.references("/b/one"))
        val params = JSONObject().put("input", "/input").put("files", JSONArray().put("/other"))
        assertTrue(queueDependsOnMissing(params, setOf("/input")))
        assertTrue(queueDependsOnMissing(params, setOf("/other")))
        assertFalse(queueDependsOnMissing(params, setOf("/other2")))
    }
}
