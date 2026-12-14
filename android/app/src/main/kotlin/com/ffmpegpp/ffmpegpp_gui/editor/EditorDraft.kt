package com.ffmpegpp.ffmpegpp_gui

import android.util.AtomicFile
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.util.UUID

private val draftIo = Mutex()

internal fun editorDraftKey(item: MediaItem, template: Boolean, container: Boolean): String {
    val key = when {
        template -> "document:${item.id}"
        container -> "container:${item.id}"
        else -> "media:${item.path.ifBlank { item.id }}"
    }
    return UUID.nameUUIDFromBytes(key.toByteArray()).toString()
}

/** Drafts back up the live project. A library/AI replacement must never be overwritten on entry. */
internal class EditorDraft(private val session: EditorSession) {
    private val key = editorDraftKey(session.item, session.template, session.container)
    private val file = File(session.app.context.filesDir, "editor-drafts/$key.json")
    private val atomic = AtomicFile(file)

    suspend fun read(): JSONObject? = draftIo.withLock {
        withContext(Dispatchers.IO) {
            if (!file.isFile && !File(file.path + ".bak").isFile) return@withContext null
            val saved = DocumentStore(file, 32 shl 20).load { JSONObject(it) } ?: return@withContext null
            val graph = saved.getJSONObject("graph")
            require(saved.optString("key") == key && graph.optJSONArray("nodes") != null && graph.optJSONArray("connections") != null)
            graph.takeUnless { it.toString() == session.item.graph.toString() }
        }
    }

    suspend fun write(snapshot: EditorGraph) = draftIo.withLock {
        withContext(Dispatchers.IO) {
            val saved = JSONObject().put("key", key).put("graph", snapshot.document())
            DocumentStore(file, 32 shl 20).write(saved.toString())
        }
    }

    fun discard() {
        session.recovery = null
        session.saved()
        session.app.runJob { draftIo.withLock { withContext(Dispatchers.IO) { atomic.delete() } } }
    }
}

@Composable
internal fun rememberEditorDraft(s: EditorSession): EditorDraft {
    val draft = remember(s) { EditorDraft(s) }
    val enabled = s.app.settings.optBoolean("autosaveEnabled", true)
    LaunchedEffect(s) {
        try {
            val pending = draft.read()
            if (pending != null && s.revision == 0) {
                s.recovery = pending
                if (s.panel == null) s.panel = EditorPanel.Recovery
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { s.app.log(e.message.orEmpty(), "error", "editor") }
    }
    val interval = s.app.settings.editorDraftInterval()
    val dirty = s.revision != s.checkpoint
    LaunchedEffect(s, enabled, dirty, interval) {
        if (!enabled || !dirty) return@LaunchedEffect
        // Keep a fixed deadline across edits, even while typing or dragging continuously.
        var written = s.checkpoint
        while (s.revision != s.checkpoint) {
            delay(interval)
            val revision = s.revision
            if (revision == written || revision == s.checkpoint) continue
            try { draft.write(s.graph); written = revision }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { s.app.log(e.message.orEmpty(), "error", "editor") }
        }
    }
    DisposableEffect(s) {
        onDispose {
            if (s.app.settings.optBoolean("autosaveEnabled", true) && s.revision != s.checkpoint) {
                val last = s.graph
                s.app.runJob { draft.write(last) }
            }
        }
    }
    return draft
}
