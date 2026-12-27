package com.ffmpegpp.ffmpegpp_gui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneOffset

class DiagnosticDataTest {
    private val log = AppLog(123, "输出 Únicode\nnext line", "warn", "FFmpeg:batch")

    @Test fun filtersSearchRawLevelSourceAndMessageIgnoringCaseAndOuterSpaces() {
        assertTrue(appLogMatches(log, " úNiCode "))
        assertTrue(appLogMatches(log, "WARN", "warning"))
        assertTrue(appLogMatches(log, "fFmPeG:"))
        assertTrue(appLogMatches(log, "输出", "WARN"))
        assertFalse(appLogMatches(log, "batch", "info"))
        assertFalse(appLogMatches(log, "missing"))
        assertEquals("error", diagnosticLevel("FATAL"))
        assertEquals("general", diagnosticLevel(""))
    }

    @Test fun exportsRawMessagesWithTimestampAndNoEmptySource() {
        assertEquals("[1970-01-01T00:00:00.123Z] [WARN] [FFmpeg:batch] 输出 Únicode\nnext line",
            formatAppLog(log, ZoneOffset.UTC))
        assertEquals("[1970-01-01T08:00:00.123+08:00] [WARN] text",
            formatAppLog(log.copy(message = "text", source = ""), ZoneOffset.ofHours(8)))
    }

    @Test fun equalValuedLogsNeverShareSelectionAndEvictionDoesNotReassignIt() {
        val index = DiagnosticIndex()
        val second = log.copy()
        val firstBatch = index.snapshot(listOf(log, second))
        assertNotEquals(firstBatch.first().id, firstBatch.last().id)
        val next = index.snapshot(listOf(second, log.copy()))
        assertEquals(firstBatch.last().id, next.first().id)
        assertFalse(next.any { it.id == firstBatch.first().id })
    }

    @Test fun groupsFollowLastOccurrenceWhileExportKeepsOriginalOrder() {
        val rows = DiagnosticIndex().snapshot(listOf(
            log.copy(message = "frame=1"), log.copy(message = "frame=2"),
            log.copy(message = "frame=1", source = "another"),
            log.copy(message = "frame=1", level = "error"), log.copy(message = "frame=1"),
        ))
        val groups = diagnosticGroups(rows, true)
        assertEquals(listOf(2L, 3L, 4L, 5L), groups.map { it.latest.id })
        assertEquals(listOf(1L, 5L), groups.last().entries.map { it.id })
        assertEquals(5, diagnosticGroups(rows, false).size)
        assertEquals(rows.map { it.log.message }, diagnosticText(rows, ZoneOffset.UTC).lines().map { it.substringAfterLast(' ') })
    }

    @Test fun repeatedMessagesCrossingMidnightShowBothDatesAndElapsedTime() {
        val rows = DiagnosticIndex().snapshot(listOf(log.copy(time = 86_399_123), log.copy(time = 86_460_123)))
        val group = diagnosticGroups(rows, true).single()
        assertEquals("1970-01-01 23:59:59.123 – 1970-01-02 00:01:00.123 · 1m 1s", group.timeRange(false, ZoneOffset.UTC))
        assertTrue(group.timeRange(true, ZoneOffset.UTC).endsWith("1分1秒"))
    }

    @Test fun longReportsSplitBetweenLinesAndKeepSurrogatePairsIntact() {
        val text = "line\n1234567🚀 abcdefghijklmn\nend."
        val parts = diagnosticChunks(text, 8)
        assertEquals("line\n", parts.first())
        assertTrue(parts.none { it.length > 8 || it.last().isHighSurrogate() || it.first().isLowSurrogate() })
        assertEquals(text, parts.joinToString(""))
        assertTrue(diagnosticChunks("").isEmpty())
    }

    @Test fun cpuDropsGuestCountersAndRequiresValidMonotonicDifferences() {
        val first = parseCpuTicks("cpu  10 0 20 60 10 0 0 0 10 5")
        assertEquals(CpuTicks(100, 70), first)
        assertEquals(70.0, cpuPercent(first, CpuTicks(200, 100))!!, .01)
        assertNull(cpuPercent(first, first))
        assertNull(cpuPercent(null, first))
        assertNull(cpuPercent(first, CpuTicks(120, 60)))
        assertNull(cpuPercent(first, CpuTicks(120, 100)))
        assertNull(parseCpuTicks("cpu1 1 2 3 4"))
        assertNull(parseCpuTicks("cpu 1 2 bad 4"))
        assertNull(parseCpuTicks("cpu 0 0 0 0"))
        assertNull(parseCpuTicks("cpu 9223372036854775807 1 2 3"))
    }

    @Test fun compactQueueMetricsKeepZeroDistinctFromUnavailableReadings() {
        assertEquals("0%", compactPercent(0.0))
        assertEquals("99%", compactPercent(98.6))
        assertEquals("—", compactPercent(null))
        assertEquals("—", compactPercent(Double.NaN))
        assertEquals("—", compactPercent(-1.0))
        assertEquals("—", compactMemory(null))
        assertEquals("1.5 GiB", compactMemory(1536L shl 20))
    }

    @Test fun parsesAppProcessCountersAndVendorGpuFormatsWithoutFabricatingMissingData() {
        assertEquals(50L, processCpuTicks("123 (ff mpeg)) R 1 2 3 4 5 6 7 8 9 10 30 20 0 0"))
        assertNull(processCpuTicks("broken"))
        assertEquals(37.0, parseGpuPercent("37 %")!!, .01)
        assertEquals(0.0, parseGpuPercent("0%")!!, .01)
        assertEquals(72.5, parseGpuPercent(" 72.5 12 ")!!, .01)
        listOf(null, "", "NaN", "101", "-1", "∞").forEach { assertNull(parseGpuPercent(it)) }
    }
}
