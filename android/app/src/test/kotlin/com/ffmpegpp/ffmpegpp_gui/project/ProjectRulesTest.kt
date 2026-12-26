package com.ffmpegpp.ffmpegpp_gui

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ProjectRulesTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun missingProviderMetadataKeepsTheFileNameAndDoesNotAbortTheBatch() {
        assertEquals("旅行.mp4", importDisplayName("987") { "folder/旅行.mp4" })
        assertEquals("voice.aac", importDisplayName("primary:Audio/voice.aac") { " " })
        val names = listOf("movie.mov", "配置.fppx").mapIndexed { i, name ->
            importDisplayName(name) { if (i == 0) throw UnsupportedOperationException() else null }
        }
        assertEquals(listOf("movie.mov", "配置.fppx"), names)
        assertNull(importDisplayName(null) { null })
    }

    @Test fun pickerUsesFinalExtensionOrMime() {
        assertEquals("image", projectMediaKind("dir.with.dot/封面.TiFF", "application/octet-stream"))
        assertEquals("audio", projectMediaKind("archive.v1/音轨.AC3", "video/mp4"))
        assertEquals("video", projectMediaKind("clip.M2TS", null))
        assertEquals("audio", projectMediaKind("track", "audio/flac"))
        assertNull(projectMediaKind("images.mp4/README", "text/plain"))
        assertNull(projectMediaKind(".jpg", null))
    }

    @Test fun handlesDurationsAboveOneDayAndMissingData() {
        assertEquals("00:01", projectTime(1.98))
        assertEquals("26:01:01", projectTime(93661.5))
        assertEquals("—", projectTime(Double.NaN))
        assertEquals("—", projectTime(-0.5))
        assertEquals("520 B", projectSize(520))
        assertEquals("5.00 GB", projectSize(5L * 1024 * 1024 * 1024))
    }

    @Test fun audioPreviewUsesOnlyTheRequestedRangeAndTheFirstAudioTrack() {
        val source = temp.newFile("声音 1.mp4")
        val output = File(temp.root, "preview.m4a")
        val args = projectAudioArgs(source, output, 12.25, 15.75)
        fun option(key: String) = args[args.indexOf(key) + 1]
        assertEquals(source.absolutePath, option("-i"))
        assertEquals(output.absolutePath, args.last())
        assertEquals("file,pipe", option("-protocol_whitelist"))
        assertEquals("0:a:0", option("-map"))
        assertEquals("12.25", option("-ss"))
        assertEquals("3.5", option("-t"))
        assertEquals("8388608", option("-fs"))
        assertTrue("-vn" in args && "-sn" in args && "-dn" in args)
        val long = projectAudioArgs(source, output, 4.0, 600.0)
        assertEquals("30.0", long[long.indexOf("-t") + 1])
    }

    @Test fun audioPreviewRejectsInvalidRangesAndMissingInput() {
        val source = temp.newFile("clip.mkv")
        val output = File(temp.root, "preview.m4a")
        for ((start, end) in listOf(-1.0 to 5.0, 3.0 to 3.0, 8.0 to 7.0, Double.NaN to 1.0, 1.0 to Double.POSITIVE_INFINITY)) {
            assertThrows(IllegalArgumentException::class.java) { projectAudioArgs(source, output, start, end) }
        }
        assertThrows(IllegalArgumentException::class.java) { projectAudioArgs(output, source, 0.0, 1.0) }
        assertThrows(IllegalArgumentException::class.java) { projectAudioArgs(source, source, 0.0, 1.0) }
    }

    @Test fun filteredSelectionPreservesOtherItems() {
        val visible = listOf("a", "b", "c", "b")
        assertEquals(listOf("hidden", "b", "c"), projectSelection(listOf("hidden", "a"), visible, true))
        assertEquals(listOf("hidden", "a", "b", "c"), projectSelection(listOf("hidden", "a"), visible, false))
    }

    @Test fun repeatedSelectAllTogglesVisibleProjectsAndContainersOnly() {
        val visible = listOf("a", "group", "b", "a")
        val all = toggleVisibleProjects(listOf("hidden", "a"), visible)
        assertEquals(listOf("hidden", "a", "group", "b"), all)
        assertEquals(listOf("hidden"), toggleVisibleProjects(all, visible))
        assertEquals(all, toggleVisibleProjects(all, emptyList()))
        assertTrue(toggleVisibleProjects(visible, visible).isEmpty())
    }

    @Test fun moveReindexesWithoutDuplicates() {
        val ids = listOf("a", "b", "c")
        assertEquals(listOf("c", "a", "b"), projectMove(ids, "c", 1))
        assertEquals(listOf("b", "c", "a"), projectMove(ids, "a", 3))
        assertEquals(ids, projectMove(ids, "c", 4))
        assertEquals(ids, projectMove(ids, "missing", 1))
    }

    @Test fun manualOrderCanRepeatFilesButRejectsInvalidIndexes() {
        val ids = listOf("alpha", "beta", "gamma")
        assertEquals(listOf("gamma", "alpha", "gamma"), projectManualOrder(ids, "3, 1,3"))
        for (input in listOf("", "1,", "1,0", "1,4", "0", "null")) {
            assertThrows(IllegalArgumentException::class.java) { projectManualOrder(ids, input) }
        }
    }

    @Test fun cleanupIsConfinedToOwnedDirectChildren() {
        val root = temp.newFolder("project-media")
        val external = temp.newFile("external.mp4")
        val owned = temp.newFile("project-media/owned.mp4")
        assertTrue(projectOwnedFile(root, owned))
        assertFalse(projectOwnedFile(root, external))
        assertFalse(projectOwnedFile(root, File(root, "../external.mp4")))
        assertFalse(projectOwnedFile(root, temp.newFolder("project-media", "nested")))
        assertFalse(projectOwnedFile(root, File(root, "missing")))
        val symlink = File(root, "link.mp4")
        Files.createSymbolicLink(symlink.toPath(), external.toPath())
        assertFalse(projectOwnedFile(root, symlink))
    }
}
