package com.ffmpegpp.ffmpegpp_gui

import org.junit.Assert.*
import org.junit.Test

class QueueNoticeTest {
    private fun task(state: QueueStatus, name: String = "a") = QueueTask(name,
        MediaItem(name, name, name, "audio"), status = state, stats = QueueStats(speed = "2x", remaining = "00:37"))

    @Test fun unknownDurationAndPausedTasksNeverInventRunningMetrics() {
        val running = task(QueueStatus.RUNNING)
        assertNull(queueNotice(listOf(running))!!.percent)
        val paused = running.copy(status = QueueStatus.PAUSED, progress = 0.5f, known = true)
        val notice = queueNotice(listOf(paused))!!
        assertEquals(50, notice.percent)
        assertEquals("paused", notice.scene)
        assertTrue(notice.canResume)
        assertFalse(notice.canPause)
        assertTrue(notice.speed.isEmpty() && notice.remaining.isEmpty())
        assertFalse(queueNotice(listOf(running), batchPaused = true)!!.canPause)
    }

    @Test fun sameFileInANewBatchRefreshesTheNotificationActions() {
        val rows = listOf(task(QueueStatus.RUNNING))
        val first = queueNotice(rows, batch = "first")!!
        val next = queueNotice(rows, batch = "second")!!
        assertNotEquals(first, next)
        assertEquals(first.copy(batch = next.batch), next)
    }

    @Test fun foregroundFocusPrefersActiveWorkAndDisappearsWhenNoWorkersRemain() {
        val waiting = task(QueueStatus.WAITING)
        val finished = task(QueueStatus.DONE)
        assertNull(queueNotice(listOf(waiting, finished)))
        val paused = task(QueueStatus.PAUSED)
        val running = task(QueueStatus.RUNNING, "live")
        val mixed = queueNotice(listOf(paused, waiting, running, finished))!!
        assertTrue(mixed.canPause && mixed.canResume)
        assertEquals("live", mixed.name)
        assertEquals(2, mixed.count)
        assertEquals(1, mixed.pending)
        assertEquals("2x", mixed.speed)
        val saving = queueNotice(listOf(task(QueueStatus.SAVING)))!!
        assertEquals("finalizing", saving.scene)
        assertEquals(100, saving.percent)
        assertTrue(saving.speed.isBlank() && saving.remaining.isBlank())
    }
}
