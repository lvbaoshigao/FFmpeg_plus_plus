package com.ffmpegpp.ffmpegpp_gui

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.CancellationException

class QueueOutputTest {
    @get:Rule val root = TemporaryFolder()

    @Test fun directWorkflowThroughCompilerWorkerProgressAndPublication() = runBlocking {
        val input = root.newFile("input.mp4").apply { writeBytes(ByteArray(280000) { it.toByte() }) }
        val work = root.newFolder("stage")
        val dest = root.newFolder("exports")
        val graph = JSONObject("""{
            "nodes":[{"id":"s","type":"start","params":{}},{"id":"t","type":"output","params":{"format":"keep"}}],
            "connections":[{"id":"wire","from":"s","to":"t"}],"logicBlocks":[]
        }""")
        val item = MediaItem("source", input.path, input.name, "video", graph = graph)
        val call = compileGraph(item, File(work, input.name), work).single()
        assertTrue(call.terminal)
        assertEquals("copy", call.params.getString("operation"))
        var task = QueueTask(uid(), item, QueueStatus.RUNNING, steps = listOf("copy"))
        val response = executeMediaTools(input, input, call, task.id) { task = task.updateProgress(it) }
        assertTrue(response.getBoolean("success"))
        assertEquals(1f, task.progress)
        val source = checkedProduct(work, call.params.getString("output"))
        val output = publishQueueFile(source, dest) {}
        assertEquals(input.length(), output.bytes)
        assertArrayEquals(input.readBytes(), File(output.location).readBytes())
    }

    @Test fun exportRejectsShortReadsAndAcceptsUnknownProviderLength() {
        val body = "abc".toByteArray()
        val out = java.io.ByteArrayOutputStream()
        assertThrows(IllegalStateException::class.java) {
            transferQueueFile(body.inputStream(), out, 4L) {}
        }
        out.reset()
        assertEquals(3L, transferQueueFile(body.inputStream(), out, 0L) {})
        assertArrayEquals(body, out.toByteArray())
        assertThrows(CancellationException::class.java) {
            transferQueueFile(body.inputStream(), out, 3L) { throw CancellationException() }
        }
    }

    @Test fun legacyFrameOutputRestoresAsAnExportableFolder() {
        val dir = root.newFolder("frames")
        File(dir, "1.png").writeText("image")
        File(dir, "2.png").writeText("image")
        val row = JSONObject().put("id", "old").put("input_path", "/input.mp4")
            .put("status", 2).put("output_path", dir.absolutePath).put("output_outcome", "produced")
        val record = restoredQueue(org.json.JSONArray().put(row), false).single().outputs.single()
        assertTrue(record.directory)
        assertEquals(2, record.fileCount)
        assertEquals(10L, record.bytes)
    }

    @Test fun publishingSameNameNeverReplacesExistingMedia() {
        val work = root.newFolder("work")
        val dest = root.newFolder("exports")
        File(dest, "a.mp4").writeText("original")
        val source = File(work, "a.mp4").apply { writeText("encoded") }
        val output = publishQueueFile(source, dest) {}
        assertEquals("original", File(dest, "a.mp4").readText())
        assertEquals("a_2.mp4", output.name)
        assertEquals("encoded", File(output.location).readText())
        assertEquals(7L, output.bytes)
    }

    @Test fun frameDirectoriesAreExportedAndMeasuredAsAUnit() {
        val source = root.newFolder("frames")
        val dest = root.newFolder("published")
        repeat(3) { File(source, "$it.png").writeText("image") }
        val output = publishQueueFile(source, dest) {}
        assertEquals(15L, output.bytes)
        assertTrue(output.directory)
        assertEquals(3, output.fileCount)
        assertEquals("image", File(output.location, "2.png").readText())
    }

    @Test fun cancellationDiscardsOnlyTheNewPartialDirectory() {
        val source = root.newFolder("frames")
        val dest = root.newFolder("published")
        File(dest, "frames").writeText("original")
        repeat(3) { File(source, "$it.png").writeText("image") }
        var count = 0
        assertThrows(CancellationException::class.java) {
            publishQueueFile(source, dest) { if (++count == 2) throw CancellationException() }
        }
        assertEquals("original", dest.listFiles()!!.single().readText())
    }

    @Test fun rejectedDestinationLeavesTheStagedOutputRecoverable() {
        val source = root.newFile("clip.mp4").apply { writeText("encoded") }
        val inaccessible = root.newFile("folder")
        assertThrows(IllegalStateException::class.java) { publishQueueFile(source, inaccessible) {} }
        val copy = publishQueueFile(source, root.newFolder("fallback")) {}
        assertEquals("encoded", File(copy.location).readText())
    }

    @Test fun noEmptyOrUnownedFilesCanBePublished() {
        val work = root.newFolder("work")
        val source = File(work, "a.mp4").apply { createNewFile() }
        assertThrows(IllegalStateException::class.java) { queueProductFiles(source) }
        assertEquals(source, checkedProduct(work, source.path))
        assertThrows(IllegalArgumentException::class.java) { checkedProduct(work, File(work, "..").path) }
        assertThrows(IllegalArgumentException::class.java) { checkedProduct(work, File(work, ".").path) }
        assertThrows(IllegalArgumentException::class.java) { checkedProduct(work, File(work, "../elsewhere.mp4").path) }
        assertEquals("clean.mp4", reserveQueueOutput(work, "../clean.mp4", false).name)
    }
}
