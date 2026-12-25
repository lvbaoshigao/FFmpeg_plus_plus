package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class QueueFolderTest {
    @Test fun treeOutputsUseExplicitParentsEvenWhenIdsAreOpaque() {
        val tree = Uri.parse("content://provider/tree/chosen%2Fdir")
        fun entry(id: String, directory: Boolean = false) = QueueOutput(
            DocumentsContract.buildDocumentUriUsingTree(tree, id).toString(), id, 10, directory)
        val file = entry("opaque:31")
        assertEquals("chosen/dir", DocumentsContract.getDocumentId(file.containingFolder()!!))
        val frames = entry("frames:21", true)
        assertEquals(frames.location, file.containingFolder(frames).toString())
        assertNull(file.containingFolder(frames.copy(location = frames.location.replace("provider", "other"))))
        assertNull(file.copy(location = "content://provider/document/item").containingFolder())
        assertNull(frames.containingFolder())
    }

    @Test fun sharedStorageRevealsOnlyTheFolderAndSkipsPrivatePaths() {
        val primary = Environment.getExternalStorageDirectory()
        fun folder(path: String) = QueueOutput(path, "video.mp4", 10).containingFolder()
        assertEquals("primary:Movies/片段", DocumentsContract.getDocumentId(folder(File(primary, "Movies/片段/video.mp4").path)!!))
        assertEquals("0123-ABCD:Movies", DocumentsContract.getDocumentId(folder("/storage/0123-ABCD/Movies/video.mp4")!!))
        assertNull(folder(File(primary, "Android/data/private/video.mp4").path))
        assertNull(folder("/data/user/0/app/files/outputs/video.mp4"))
        assertNull(folder("/storage/0123-ABCD/../secret/video.mp4"))
    }
}
