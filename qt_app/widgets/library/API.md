# 节点库集成合同

节点库继续由 NodeLibraryPanel 承担目录、预览、收藏、MIME 和使用历史；主窗只通过公共方法提供上下文、执行命令并确认结果。现有 nodeRequested(type, params, scenePos) 是唯一创建命令信号。

## 上下文

| 公共 API | 语义 |
| --- | --- |
| setContainerContext(bool) / isContainerContext() | 默认 false。普通文件上下文隐藏且拒绝创建 concatMedia / imageToVideo；true 才允许这两个条目。切换不清分类/查询。 |
| setSourceMediaType(optional<MediaType>) | 设置真实源媒体类型；nullopt 为未知，目录不收窄。与通用节点创建时的媒体选择无关。 |
| setSourceMediaTypes(set<MediaType>) | 容器文件的源类型并集；空集合为未知。 |
| setShowAvailableOnly(bool) / showAvailableOnly() | 默认 false，与库内“显示可用”复选框同步。分类内搜索规则不变；切分类仍清查询。 |
| setGenericMediaType(optional<MediaType>) | 保留原用途：通用节点创建时选择具体媒体。支持集合仍校验，未选择不能创建。 |
| setElementLayout(ElementLayout) / elementLayout() | 默认 Traditional 为随宽度换行的紧凑卡片；List 为全宽双行。只消费偏好、不读写设置。切换保留 item/model/selection 与搜索、收藏和 MIME，维持 Static + DragOnly + CopyAction，仅向外拖出。 |
| setPluginEntries(QVector<NodeLibraryEntry>) | 调用方传入当前启用的真实目录；每次整体替换插件项。不会从图、保存快照或 MIME 推导授权。空/重名 key 不录入，不能覆盖内置项。 |

“显示可用”沿用 Flutter 的全局媒体闭包：extractAudio → audio，audioSpectrum / audioWaveform → image，imageToVideo → video，迭代至不再扩展。frame 的批量目录不作为入口。普通图片源也可经全局 imageToVideo 入口扩展到视频、音频目录，但普通文件仍不提供这两个容器专用条目；容器准入与全局媒体闭包相互独立。这是兼容行为，并不表示普通文件存在图片合成任务或全图可执行。

通用节点按原实现恒可见，具体媒体在创建时检查支持集合；控制/端点/门/块不按媒体隐藏。插件项只来自调用方启用目录，不使用保存的 plugin_snapshot 判定启用或扩展闭包。当前三种已知源媒体均可通过上述多步闭包到达全部三种媒体，开启过滤后媒体目录可能保持相同，这是预期结果。未知源不凭空禁用目录。目录过滤不是连线检查、执行授权或整图通过标记。

## 成功确认与计次

requestCreate(key, scenePosition) 和 handleCanvasDrop(mimeData, scenePosition) 返回 true 仅表示通过库准入且已发出一次 nodeRequested。主窗必须执行真实创建命令，再确认成功；不能将这个返回值当成命令成功。

defaultParams 和原版本 1 的 application/x-ffmpegpp-node MIME 协议保留。拖放校验结构、已知 key/type 对、当前上下文、通用媒体类型，并使用当前目录默认身份拒绝伪造 gate_type / block_type / 插件身份。移除插件目录后旧拖放载荷不能创建。收藏和搜索不会赋予额外创建权限。

同线程主窗接线示例：

```cpp
connect(library, &NodeLibraryPanel::nodeRequested, workspace,
        [library, workspace](const QString& type, const QVariantMap& params, const QPointF& pos) {
    const quint64 requestId = library->activeCreationRequestId();
    const bool created = workspace->createNode(type, params, pos);
    library->confirmCreation(requestId, created);
});
```

activeCreationRequestId() 仅在直接同步信号槽中为当前请求的非零 ID。需要异步对话框时在这个槽中先捕获 ID，随后仍在 GUI 线程调用 confirmCreation(id, success)；不能用 queued connection 延后读取 active ID。重入创建会拥有独立 ID，返回外层槽后恢复外层 ID。

confirmCreation 返回值表示是否消费了一个尚未确认的 ID；success=false 消费但不计数，success=true 计最近/频次各一次并保存。重复 ID、未知 ID、0 返回 false。预览不会建立请求；拒绝/取消调用 false；undo/redo 只重放命令历史，不重发库请求也不再确认。未确认请求不写使用历史，集成者应对每个请求显式确认或取消。主窗只能连接一次执行命令，不能同时在拖放回调和 nodeRequested 槽重复执行。

单击继续预览；双击按 setSceneCenter 指定的位置请求创建；MIME 拖放按传入画布位置请求创建。现有收藏、最近六种、频次、英文名称排序保持原顺序。

维护设置可读取 `usageStatistics()` 的正次数节点类型数、总次数和 `hasData`。`resetUsageCounts()` 只写入空的 `usageCounts` 并同步设置，成功后清当前计数、重新排序和发出 `usageCountsChanged()`；失败返回 false 并保留当前计数。它不重写收藏、最近六种记录、序号或其它偏好，之后成功创建的次数从 1 重新累计。正常成功计次也发出该变化信号。同一设置作用域的已打开节点库会同步清空内存计数，避免其它窗口下次添加节点时写回重置前的旧次数。
