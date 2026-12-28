package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.PlaylistAdd
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

internal data class ProjectAction(
    val title: String, val icon: ImageVector, val enabled: Boolean = true,
    val section: String? = null, val run: () -> Unit,
)

@Composable
internal fun ProjectMenu(label: String, actions: List<ProjectAction>) {
    var expanded by remember { mutableStateOf(false) }
    OverflowMenu(label, expanded, { expanded = true }, { expanded = false }) {
        @Composable fun item(action: ProjectAction) {
            OverflowItem(
                text = { Text(action.title) },
                leadingIcon = { Icon(action.icon, null) },
                enabled = action.enabled,
                onClick = { expanded = false; action.run() }
            )
        }
        // Adjacent commands in the same section share a disclosure row on glass.
        for ((index, action) in actions.withIndex()) {
            val section = action.section
            if (section == null) item(action)
            else if (actions.getOrNull(index - 1)?.section != section) {
                OverflowSection(section, { Icon(action.icon, null) }) {
                    for (entry in actions.subList(index, actions.size)) {
                        if (entry.section != section) break
                        item(entry)
                    }
                }
            }
        }
    }
}

internal class ProjectDialogs {
    data class Entry(val title: String, val initial: String, val save: (String) -> Unit)
    data class Confirmation(val title: String, val message: String, val accept: () -> Unit)
    var entry by mutableStateOf<Entry?>(null)
    var confirm by mutableStateOf<Confirmation?>(null)

    fun remove(app: MobileApp, ids: Set<String>, groups: Set<String> = emptySet(), after: () -> Unit = {}) {
        confirm = Confirmation(
            app.t("从项目移除所选内容？", "Remove selection from project?"),
            app.t("将移除所选文件、容器及其中的文件，并清理不再使用的本地副本。原始文件和队列任务会保留。",
                "Selected files, containers and their contents will be removed, including unused local copies. Originals and queue tasks are kept.")
        ) {
            removeProjectItems(app, ids, groups)
            after()
        }
    }

    fun rename(app: MobileApp, item: MediaItem) {
        entry = Entry(app.t("更改显示名称", "Rename in project"), item.name) { value ->
            val index = app.media.indexOfFirst { it.id == item.id }
            if (index >= 0) app.media[index] = app.media[index].copy(name = value)
        }
    }

    fun saveGraph(app: MobileApp, item: MediaItem) {
        entry = Entry(app.t("另存为配置", "Save configuration"), item.name.substringBeforeLast('.')) { name ->
            app.runJob { app.library.save(name, item.graph, item.kind) }
        }
    }

    @Composable fun Show(app: MobileApp) {
        entry?.let { prompt ->
            TextEntryDialog(prompt.title, prompt.initial, { entry = null }) { text ->
                if (text.isBlank()) app.toast(app.t("不能为空", "Enter a value"))
                else {
                    entry = null
                    prompt.save(text.trim())
                }
            }
        }
        confirm?.let { prompt ->
            ConfirmDialog(prompt.title, prompt.message, { confirm = null }) {
                confirm = null
                prompt.accept()
            }
        }
    }
}

@Composable
internal fun ProjectListRow(
    app: MobileApp,
    title: String,
    summary: String,
    item: MediaItem?,
    nodeCount: Int,
    selecting: Boolean,
    checked: Boolean,
    toggle: () -> Unit,
    open: () -> Unit,
    more: List<ProjectAction>,
    number: Int? = null,
    editOrder: (() -> Unit)? = null,
    edit: (() -> Unit)? = null,
    enqueue: (() -> Unit)? = null
) {
    val scheme = MaterialTheme.colorScheme
    val selectLabel = app.t("选择", "Select") + " " + title
    Panel(Modifier
        .semantics { if (selecting) selected = checked }
        .rowAction(
            shape = panelShape(),
            role = Role.Button,
            onClickLabel = if (selecting) selectLabel else app.t("打开", "Open"),
            onLongClickLabel = selectLabel,
            onLongClick = toggle,
            onClick = if (selecting) toggle else open
        ), contentPadding = PaddingValues(start = 14.dp, end = 8.dp, top = 12.dp, bottom = 6.dp)) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val compact = maxWidth < 340.dp
            val stacked = maxWidth < 260.dp || (compact && LocalDensity.current.fontScale > 1.3f)
            val details: @Composable (Modifier) -> Unit = { modifier ->
                Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 3, overflow = TextOverflow.Ellipsis)
                    Text(summary, style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
                    if (item != null && item.id in ProjectImports.probing) {
                        Text(app.t("正在探测…", "Probing…"), color = scheme.primary, style = MaterialTheme.typography.labelMedium)
                    } else if (item?.info?.has("probe_error") == true) {
                        Text(app.t("探测不完整，点按查看", "Incomplete probe, open for details"), color = scheme.error,
                            style = MaterialTheme.typography.labelMedium)
                    }
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (item == null) {
                        AppSurface(shape = MaterialTheme.shapes.medium, color = scheme.secondaryContainer) {
                            Box(Modifier.size(56.dp), contentAlignment = Alignment.Center) {
                                Icon(Icons.Outlined.Folder, null, Modifier.size(32.dp))
                            }
                        }
                    } else {
                        ProjectThumbnail(app, item, Modifier.size(width = if (compact) 58.dp else 84.dp, height = 54.dp))
                    }
                    if (stacked) Spacer(Modifier.weight(1f)) else details(Modifier.weight(1f))
                    if (selecting) SelectionMark(checked)
                    else ProjectMenu(app.t("更多操作", "More actions") + " · " + title, more)
                }
                if (stacked) details(Modifier.fillMaxWidth())
            }
        }
        if (!selecting && (number != null || nodeCount > 0 || edit != null || enqueue != null)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                if (number != null && editOrder != null) {
                    TextButton(onClick = editOrder, contentPadding = PaddingValues(horizontal = 8.dp)) {
                        Text("#$number")
                    }
                }
                Text(
                    if (nodeCount > 0) app.t("$nodeCount 个节点", "$nodeCount nodes") else app.t("未配置", "No workflow"),
                    Modifier.weight(1f), style = MaterialTheme.typography.labelMedium,
                    color = if (nodeCount > 0) scheme.primary else scheme.onSurfaceVariant
                )
                if (edit != null) LiquidIconButton(onClick = edit) {
                    Icon(Icons.Outlined.Edit, app.t("编辑", "Edit") + " · " + title)
                }
                if (enqueue != null) LiquidIconButton(onClick = enqueue) {
                    Icon(Icons.AutoMirrored.Outlined.PlaylistAdd, app.t("加入队列", "Add to queue") + " · " + title, tint = scheme.primary)
                }
            }
        }
    }
}

@Composable
internal fun ProjectImportProgress(app: MobileApp) {
    val copies = ProjectImports.pending
    val probes = ProjectImports.probing.size
    if (copies > 0 || probes > 0) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(app.t("待复制 $copies 项，正在探测 $probes 项", "$copies left to copy, $probes probing"),
                style = MaterialTheme.typography.bodySmall)
            AppLinearProgressIndicator(Modifier.fillMaxWidth())
        }
    }
}
