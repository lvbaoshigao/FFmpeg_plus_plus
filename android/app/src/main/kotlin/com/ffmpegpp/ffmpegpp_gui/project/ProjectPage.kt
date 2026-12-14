package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.PlaylistAdd
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.io.File
import kotlinx.coroutines.flow.MutableSharedFlow

private val projectKeys = MutableSharedFlow<String>(extraBufferCapacity = 4)

fun projectShortcut(action: String) { projectKeys.tryEmit(action) }

private fun MobileApp.enqueueProject(items: List<MediaItem>, groups: List<ProjectContainer>, byId: Map<String, MediaItem>) {
    val requests = items.toMutableList()
    for (group in groups) {
        val members = group.ids.mapNotNull(byId::get)
        if (members.isEmpty() || group.graph.optJSONArray("nodes")?.length().let { it == null || it == 0 }) {
            toast(t("请先为容器“${group.name}”添加文件并编辑节点图", "Add files and a workflow to “${group.name}” first"))
            return
        }
        if (members.size != group.ids.size) {
            toast(t("容器中有丢失的文件，请检查后重试", "Check missing container files before continuing"))
            return
        }
        try {
            requests.addAll(projectContainerTasks(group, members))
        } catch (_: IllegalArgumentException) {
            toast(t("检查合并节点中的手动顺序，序号范围为 1–${members.size}", "Check merge order. Use positions 1–${members.size}."))
            return
        }
    }
    if (requests.isNotEmpty()) runJob { queue.enqueue(requests) }
}

@Composable
fun ProjectPage(app: MobileApp) {
    val settings = app.settings
    val groups = remember(settings) { projectContainers(settings) }
    val media = app.media.toList()
    val byId = remember(media) { media.associateBy { it.id } }
    val grouped = remember(groups) { groups.flatMap { it.ids }.toSet() }
    var opened by rememberSaveable { mutableStateOf<String?>(null) }
    val container = groups.firstOrNull { it.id == opened }
    val files = remember(media, container, grouped) {
        if (container == null) media.filterNot { it.id in grouped } else container.ids.mapNotNull(byId::get)
    }
    val indexes = remember(container) { container?.ids?.withIndex()?.associate { it.value to it.index + 1 }.orEmpty() }
    var selected by rememberSaveable { mutableStateOf(listOf<String>()) }
    val checked = remember(selected) { selected.toSet() }
    val selecting = selected.isNotEmpty()
    var searching by rememberSaveable { mutableStateOf(false) }
    var search by rememberSaveable { mutableStateOf("") }
    val query = search.trim()
    val shownGroups = if (container != null) emptyList() else groups.filter { group ->
        query.isEmpty() || group.name.contains(query, true) || group.ids.any { byId[it]?.name?.contains(query, true) == true }
    }
    val shown = if (query.isEmpty()) files else files.filter { it.name.contains(query, true) }
    val visibleIds = shownGroups.map { it.id } + shown.map { it.id }
    val groupSelection = groups.filter { it.id in checked }
    val fileSelection = files.filter { it.id in checked }
    val targets = fileSelection + groupSelection.flatMap { it.ids.mapNotNull(byId::get) }
    val dialogs = remember { ProjectDialogs() }
    val listState = rememberLazyListState()
    val quickMode = settings.optInt("editMode") == 1
    var pickerTarget by rememberSaveable { mutableStateOf<String?>(null) }
    var pickerNewName by rememberSaveable { mutableStateOf<String?>(null) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isNotEmpty()) importProjectFiles(app, uris, pickerTarget, pickerNewName)
        pickerTarget = null
        pickerNewName = null
    }
    val folder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) importProjectFolder(app, uri)
    }
    var configTargets by rememberSaveable { mutableStateOf(listOf<String>()) }
    val config = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            val items = configTargets.mapNotNull(byId::get)
            if (items.isEmpty()) app.toast(app.t("目标已移除，配置未导入", "The target was removed. Import cancelled."))
            else {
                app.projectTarget(items)
                app.library.importConfig(uri)
            }
        }
        configTargets = emptyList()
    }
    fun addFiles(target: String? = container?.id, newName: String? = null) {
        pickerTarget = target
        pickerNewName = newName
        app.runJob { pick.launch(arrayOf("video/*", "audio/*", "image/*", "application/octet-stream", "application/ogg")) }
    }
    fun importConfig(items: List<MediaItem>) {
        if (items.isEmpty()) {
            app.toast(app.t("请先添加文件再导入配置", "Add files before importing a configuration"))
            return
        }
        configTargets = items.map { it.id }
        app.runJob { config.launch(arrayOf("*/*")) }
    }
    fun toggle(id: String) { selected = if (id in checked) selected - id else selected + id }
    fun clearSearch() { searching = false; search = "" }
    fun enter(id: String?) { clearSearch(); selected = emptyList(); opened = id }
    fun up() {
        when {
            selecting -> selected = emptyList()
            searching -> clearSearch()
            else -> enter(null)
        }
    }
    fun create(ids: List<String> = emptyList(), pickFiles: Boolean = false) {
        dialogs.entry = ProjectDialogs.Entry(app.t("新建容器", "New container"), app.t("容器 ", "Container ") + (groups.size + 1)) { name ->
            if (pickFiles) addFiles(target = null, newName = name)
            else enter(app.newProjectContainer(name, ids).id)
        }
    }
    fun rename(group: ProjectContainer) {
        dialogs.entry = ProjectDialogs.Entry(app.t("重命名容器", "Rename container"), group.name) { name ->
            app.updateProjectContainer(group.id) { it.copy(name = name) }
        }
    }
    fun editGroup(group: ProjectContainer) {
        val first = group.ids.firstNotNullOfOrNull(byId::get)
        if (first == null) app.toast(app.t("请先添加文件", "Add a file first"))
        else app.editProjectContainer(group, first)
    }
    fun groupActions(group: ProjectContainer) = listOf(
        ProjectAction(app.t("添加文件", "Add files"), Icons.Outlined.Add) { addFiles(group.id) },
        ProjectAction(app.t("编辑容器节点图", "Edit container workflow"), Icons.Outlined.AccountTree, group.ids.isNotEmpty()) { editGroup(group) },
        ProjectAction(app.t("容器加入队列", "Queue container"), Icons.AutoMirrored.Outlined.PlaylistAdd, group.ids.isNotEmpty()) {
            app.enqueueProject(emptyList(), listOf(group), byId)
        },
        ProjectAction(app.t("重命名", "Rename"), Icons.Outlined.Edit) { rename(group) },
        ProjectAction(app.t("解散容器并保留文件", "Ungroup and keep files"), Icons.Outlined.FolderOpen) {
            dialogs.confirm = ProjectDialogs.Confirmation(app.t("解散容器？", "Ungroup files?"),
                app.t("容器节点图将被移除，各文件的独立配置保留。", "The container workflow will be removed. Individual workflows are kept.")) {
                app.saveProjectContainers(projectContainers(app.settings).filterNot { it.id == group.id })
                enter(null)
            }
        },
        ProjectAction(app.t("移除容器及文件", "Remove container and files"), Icons.Outlined.Delete) {
            dialogs.remove(app, emptySet(), setOf(group.id)) { enter(null) }
        }
    )
    fun sort(compare: Comparator<MediaItem>) {
        if (container != null) app.updateProjectContainer(container.id) { group ->
            group.copy(ids = group.ids.mapNotNull(byId::get).sortedWith(compare).map { it.id })
        }
    }
    val rootActions = buildList {
        add(ProjectAction(app.t("全选", "Select all"), Icons.Outlined.SelectAll, visibleIds.isNotEmpty()) { selected = visibleIds })
        add(ProjectAction(app.t("导入配置", "Import configuration"), Icons.Outlined.FileOpen, media.isNotEmpty()) {
            importConfig(if (container == null) media else files)
        })
        if (container == null) {
            add(ProjectAction(app.t("新建空容器", "New empty container"), Icons.Outlined.CreateNewFolder) { create() })
            add(ProjectAction(app.t("从文件新建容器", "Container from files"), Icons.Outlined.FolderCopy) { create(pickFiles = true) })
            add(ProjectAction(app.t("从文件夹导入", "Import folder"), Icons.Outlined.FolderOpen) { app.runJob { folder.launch(null) } })
            add(ProjectAction(app.t("清理未使用的副本", "Clean unused copies"), Icons.Outlined.CleaningServices) {
                dialogs.confirm = ProjectDialogs.Confirmation(app.t("清理本地副本？", "Clean local copies?"),
                    app.t("仅清理项目和队列不再使用的导入副本。", "Only imported copies unused by projects and queue tasks will be deleted.")) {
                    cleanProjectCopies(app)
                }
            })
            add(ProjectAction(app.t("清空项目", "Clear project"), Icons.Outlined.DeleteSweep, media.isNotEmpty() || groups.isNotEmpty()) {
                dialogs.remove(app, media.map { it.id }.toSet(), groups.map { it.id }.toSet()) { enter(null) }
            })
        } else {
            addAll(groupActions(container))
            add(ProjectAction(app.t("按名称排序", "Sort by name"), Icons.Outlined.SortByAlpha) { sort(compareBy { it.name.lowercase() }) })
            add(ProjectAction(app.t("按大小排序", "Sort by size"), Icons.Outlined.DataUsage) { sort(compareBy { it.projectBytes }) })
            add(ProjectAction(app.t("按时长排序", "Sort by duration"), Icons.Outlined.Schedule) { sort(compareBy { it.projectSeconds }) })
        }
    }
    val selectionActions = buildList {
        add(ProjectAction(app.t("全选可见项", "Select all visible"), Icons.Outlined.SelectAll) {
            selected = projectSelection(selected, visibleIds, false)
        })
        add(ProjectAction(app.t("反选可见项", "Invert visible selection"), Icons.Outlined.Deselect) {
            selected = projectSelection(selected, visibleIds, true)
        })
        add(ProjectAction(app.t("批量编辑文件", "Edit selected files"), Icons.Outlined.AccountTree, targets.isNotEmpty()) {
            app.projectTarget(targets, "editor")
        })
        add(ProjectAction(app.t("快捷配置", "Quick setup"), Icons.Outlined.Bolt, targets.isNotEmpty()) { app.projectTarget(targets, "quick") })
        add(ProjectAction(app.t("从配置库应用", "Apply from library"), Icons.Outlined.FolderOpen, targets.isNotEmpty()) {
            app.projectTarget(targets, "library")
        })
        add(ProjectAction(app.t("导入配置", "Import configuration"), Icons.Outlined.FileOpen, targets.isNotEmpty()) { importConfig(targets) })
        if (container == null && groupSelection.isEmpty()) {
            add(ProjectAction(app.t("移到新容器", "Move to new container"), Icons.Outlined.CreateNewFolder) { create(selected) })
        }
        add(ProjectAction(app.t("移除所选项", "Remove selection"), Icons.Outlined.Delete) {
            dialogs.remove(app, fileSelection.map { it.id }.toSet(), groupSelection.map { it.id }.toSet()) { selected = emptyList() }
        })
    }
    val canGoUp = selecting || searching || container != null
    BackHandler(enabled = canGoUp) { up() }
    var previousFilter by rememberSaveable { mutableStateOf(opened.orEmpty() + "/" + query) }
    LaunchedEffect(opened, query) {
        val filter = opened.orEmpty() + "/" + query
        if (previousFilter != filter) listState.scrollToItem(0)
        previousFilter = filter
    }
    LaunchedEffect(media, groups) {
        if (app.active == null && media.isNotEmpty()) app.activeId = media.first().id
        val existing = byId.keys + groups.map { it.id }
        if (selected.any { it !in existing }) selected = selected.filter { it in existing }
        if (opened != null && container == null) enter(null)
    }
    // The navigation bar can open the config library directly while a batch is selected.
    LaunchedEffect(selected, targets) {
        val ids = targets.map { it.id }
        if (app.selected.toList() != ids) {
            app.selected.clear()
            app.selected.addAll(ids)
        }
        if (ids.isNotEmpty()) app.activeId = ids.first()
    }
    val keyHandler by rememberUpdatedState<(String) -> Unit> { action ->
        when (action) {
            "search" -> searching = true
            "select_all" -> selected = projectSelection(selected, visibleIds, false)
            "add" -> addFiles()
            "clear" -> if (media.isNotEmpty() || groups.isNotEmpty()) {
                dialogs.remove(app, media.map { it.id }.toSet(), groups.map { it.id }.toSet()) { enter(null) }
            }
        }
    }
    LaunchedEffect(Unit) { projectKeys.collect { keyHandler(it) } }
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        val count = selected.size
        val total = if (container == null) media.size else files.size
        PageHeader(
            if (selecting) app.t("已选 $count 项", "$count selected") else container?.name ?: app.t("项目", "Projects"),
            if (selecting) null else app.t("$total 个文件", "$total files"),
            if (canGoUp) ::up else null
        ) {
            if (selecting) {
                IconButton(onClick = { app.enqueueProject(fileSelection, groupSelection, byId) }, enabled = targets.isNotEmpty()) {
                    Icon(Icons.AutoMirrored.Outlined.PlaylistAdd, app.t("批量加入队列", "Queue selection"))
                }
                ProjectMenu(app.t("批量操作", "Selection actions"), selectionActions)
            } else {
                IconButton(onClick = { if (searching) clearSearch() else searching = true }) {
                    if (searching) Icon(Icons.Outlined.Close, app.t("关闭搜索", "Close search"))
                    else Icon(Icons.Outlined.Search, app.t("搜索文件和容器", "Search files and containers"))
                }
                FilledIconButton(onClick = { addFiles() }) { Icon(Icons.Outlined.Add, app.t("添加文件", "Add files")) }
                ProjectMenu(app.t("项目操作", "Project actions"), rootActions)
            }
        }
        if (searching) {
            val focus = remember { FocusRequester() }
            val manager = LocalFocusManager.current
            OutlinedTextField(search, { search = it }, Modifier.widthIn(max = 760.dp).fillMaxWidth()
                .padding(horizontal = 12.dp).focusRequester(focus), singleLine = true,
                label = { Text(app.t("搜索文件和容器", "Search files and containers")) },
                trailingIcon = { IconButton(onClick = { search = "" }) { Icon(Icons.Outlined.Clear, app.t("清除搜索", "Clear search")) } },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { manager.clearFocus() }))
            LaunchedEffect(Unit) { focus.requestFocus() }
        }
        ProjectImportProgress(app)
        LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxWidth().weight(1f), state = listState,
            contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (visibleIds.isEmpty()) item("empty") {
                val noMatch = query.isNotEmpty()
                Column(Modifier.fillParentMaxWidth().padding(horizontal = 24.dp, vertical = 40.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(if (noMatch) Icons.Outlined.SearchOff else Icons.Outlined.VideoLibrary, null, Modifier.size(56.dp),
                        tint = MaterialTheme.colorScheme.primary)
                    Text(if (noMatch) app.t("没有匹配的项目", "No matching items")
                    else app.t("添加视频、音频或图片", "Add video, audio or images"), textAlign = TextAlign.Center,
                        style = MaterialTheme.typography.titleMedium)
                    if (!noMatch) Text(app.t("可在文件选择器中多选。原文件不会被更改。", "Select multiple files in the picker. Originals are kept intact."),
                        textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Button(onClick = { if (noMatch) clearSearch() else addFiles() }) {
                        Text(if (noMatch) app.t("清除搜索", "Clear search") else app.t("添加文件", "Add files"))
                    }
                }
            }
            items(shownGroups, key = { it.id }) { group ->
                val n = group.ids.size
                ProjectListRow(app, group.name, app.t("容器 · $n 个文件", "Container · $n files"), null,
                    group.graph.optJSONArray("nodes")?.length() ?: 0, selecting, group.id in checked,
                    { toggle(group.id) }, { enter(group.id) }, groupActions(group),
                    edit = if (n > 0) ({ editGroup(group) }) else null,
                    enqueue = if (n > 0) ({ app.enqueueProject(emptyList(), listOf(group), byId) }) else null)
            }
            items(shown, key = { it.id }) { file ->
                fun go(route: String) = app.projectTarget(listOf(file), route)
                val number = indexes[file.id]
                fun changeIndex(to: Int) {
                    if (container != null) app.updateProjectContainer(container.id) { group ->
                        group.copy(ids = projectMove(group.ids, file.id, to))
                    }
                }
                fun enterIndex() {
                    dialogs.entry = ProjectDialogs.Entry(app.t("序号 (1–${files.size})", "Order (1–${files.size})"), number.toString()) { value ->
                        val position = value.toIntOrNull()
                        if (position != null && position in 1..files.size) changeIndex(position)
                        else app.toast(app.t("序号超出范围", "Position out of range"))
                    }
                }
                val options = buildList {
                    add(ProjectAction(app.t("预览与详情", "Preview and details"), Icons.Outlined.Info) { go("detail") })
                    add(ProjectAction(app.t("选择", "Select"), Icons.Outlined.CheckCircle) { toggle(file.id) })
                    add(ProjectAction(app.t("编辑节点图", "Edit workflow"), Icons.Outlined.AccountTree) { go("editor") })
                    add(ProjectAction(app.t("快捷配置", "Quick setup"), Icons.Outlined.Bolt) { go("quick") })
                    add(ProjectAction(if (container == null) app.t("从配置库应用", "Apply from library")
                        else app.t("仅应用到文件", "Apply to this file only"), Icons.Outlined.FolderOpen) { go("library") })
                    add(ProjectAction(app.t("导入配置", "Import configuration"), Icons.Outlined.FileOpen) { importConfig(listOf(file)) })
                    if (number != null) {
                        add(ProjectAction(app.t("上移", "Move up"), Icons.Outlined.ArrowUpward, number > 1) { changeIndex(number - 1) })
                        add(ProjectAction(app.t("下移", "Move down"), Icons.Outlined.ArrowDownward, number < files.size) { changeIndex(number + 1) })
                        add(ProjectAction(app.t("编辑序号", "Edit order"), Icons.Outlined.Numbers) { enterIndex() })
                    }
                    add(ProjectAction(app.t("更改显示名称", "Rename in project"), Icons.Outlined.Edit) { dialogs.rename(app, file) })
                    add(ProjectAction(app.t("分享文件", "Share file"), Icons.Outlined.Share) { app.share(File(file.path)) })
                    add(ProjectAction(app.t("移除", "Remove"), Icons.Outlined.Delete) { dialogs.remove(app, setOf(file.id)) })
                }
                ProjectListRow(app, file.name, app.projectSummary(file), file, file.projectNodeCount, selecting,
                    file.id in checked, { toggle(file.id) }, { go(if (quickMode) "quick" else "detail") }, options,
                    number, ::enterIndex, { go(if (quickMode) "quick" else "editor") },
                    { app.enqueueProject(listOf(file), emptyList(), byId) })
            }
        }
    }
    dialogs.Show(app)
}
