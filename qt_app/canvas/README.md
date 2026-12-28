# 节点画布接口与验证

CanvasView 是 QWidget 自绘视图，namespace 为 ffmpegpp::canvas，链接目标为 ffmpegpp_canvas。

## 对齐清单

- 世界/视口坐标双向映射；无限平移；光标锚定缩放 30%–200%；适应内容。
- 细格间距为 40 世界单位，主格间距为 160。默认使用线网格，也可切换为点阵。两种样式共用世界坐标原点，按重绘区域分批绘制。拖动画布和缩放时，点的直径保持不变。
- 开始和输出使用窄卡，处理节点使用宽卡，逻辑门使用紧凑符号。三种画布背景均配深色节点卡。媒体图标与文字表示类型，左侧色条保留用户指定的颜色。圆形端口传递媒体，方形端口传递控制信号。空画布提供本地化拖入指引。无交互状态的悬停只切换光标，不触发整幅重绘。
- 数据线采用三次贝塞尔曲线，控制线采用虚线。选中连线时加外描边，保留原有媒体颜色与线型。端口命中半径固定为 10 逻辑屏幕像素，重叠命中区域取最近端口。
- 节点拖动、空白框选、Ctrl 点击增减选择（macOS Cmd）、右键/中键/Shift 左键平移、双击空白适应。
- 块标题拖动；双击标题发出折叠请求。折叠块只保留宽度不超过 280、高 30 的标题，子节点和相关连线隐藏且排除命中/选择。
- 小地图 200×140，右下角；等比投影同时用于绘制、点击和拖动定位。只接受 `application/x-ffmpegpp-node` 拖放，并通过 `nodeDropRequested(payload, worldPoint)` 把节点 MIME 内容与 `viewportToWorld` 位置提供给接入层。

参考：ffmpegpp_gui/lib/pages/pipeline_editor_page.dart 的节点几何、_collapsedHiddenNodeIds、端口坐标和 _MiniMapProjection；docs/nodes/canvas.md 与 docs/nodes/logic.md。

## 命令层接入

setGraph(const PipelineGraph&) 或指针重载只生成几何/文字/连线路径缓存，不保存或修改模型。图文档每次改变后都需调用 setGraph，包括模型地址没有变化的情况。可以在同步命令处理槽中调用 setGraph。

- selection()/setSelection() 与 selectionChanged 管理当前可见节点选择。
- selectedConnection()/setSelectedConnection(QString id) 与 selectedConnectionChanged(const QString& id) 管理单条可见连线选择；空字符串表示无选择。设置未知、已删除或隐藏边会清理选择，同值不重复通知。选边清空节点选择；非空有效节点选择清空边选择，setSelection({}) 保留有效边，便于命令层同步空节点选择。
- 左键按小地图、端口、块标题、节点、连线、空白的优先级命中；选边不发起框选。空白、节点、块标题及开始端口连线会清除边选择；平移/缩放保留边 ID，高亮始终使用当前曲线路径。setGraph/rebuildEdges 会清理被删、端点隐藏或逻辑隐藏的选中边，几何更新保留仍有效的 ID。
- 删除选中边由接入层读取 selectedConnection()，通过一次 commands.edit 删除对应 ID，再 setGraph。canvas 不改图，也不保存边对象指针；Delete 仍走 shortcutRequested，右键仍走 contextMenuRequested。
- `setGridStyle(GridStyle)` 和 `gridStyle()` 切换或读取线网格 `GridStyle::lines` 和点阵 `GridStyle::dots`。画布背景色独立设置。
- `setGridVisible(bool)` 控制网格显示，`setSnapToGrid(bool)` 控制拖动吸附。两项默认开启，可独立关闭。吸附以拖动节点或块左上角为基准，多选时整组保持相对位置。关闭吸附后，拖动保留小数坐标。
- viewport()/setViewport()、zoom()/setZoom()、zoomAt()、fitToContent()、centerOn() 管理视野。
- nodesMoveRequested 提供最终绝对坐标 QMap<QString,QPointF>，一次手势只发出一次请求；鼠标拖动期间仅更新视图预览。
- blockMoveRequested 提供块 ID 与位移；命令层应一次性移动块及所有子节点。
- blockCollapseRequested 提供块 ID 与目标折叠状态；更新文档后 setGraph 会清除隐藏子节点的选择。
- connectionRequested 提供起止 PortHit。策略层负责合法性、推断与文档命令；画布不自行添加连接。
- portDragStarted/Updated/Finished 供策略层反馈；setConnectionFeedback 显示中文拒绝原因。
- shortcutRequested 与 contextMenuRequested 供命令层处理菜单和快捷键。

绘制函数只遍历缓存并按视口剔除，不构造节点/连接容器，不复制图文档。路径与文字在 setGraph 或拖动几何变化时准备。

## 原版连线语义依据

原 Flutter pipeline_editor_page.dart 的 5352–5369 行在节点/连线均未命中时才开始空白框选，5411–5418 行右键线命中打开删除连线菜单，2050–2056 行仅对存在的边保存一次撤销快照并删除。原文件没有持久单边选择字段；12423–12431 行高亮来自相邻节点选择。本轮按恢复合同补充可观察单边状态和高亮，不新增边多选，不改变节点 Ctrl/Cmd 多选与拖动。

## 验证

在工作树根目录执行合同命令：

	cmake -S . -B .qt-build/t6 -G Ninja -DCMAKE_BUILD_TYPE=Debug -DFFMPEGPP_BUILD_BACKEND=OFF -DFFMPEGPP_ENABLE_PLUGINS=OFF
	cmake --build .qt-build/t6 -j 8
	ctest --test-dir .qt-build/t6 --output-on-failure -R '^canvas_'

canvas_geometry 覆盖变换、钳制、光标锚定、端口、折叠排除、小地图与网格常量。canvas_interaction 发送真实 Qt 鼠标、滚轮和合成 MIME 拖放事件并验证命令请求与模型不变。canvas_grid_styles 验证点阵与平移缩放的对齐以及独立背景色。canvas_grid_drag 验证单选、多选与块拖动的吸附和自由移动。canvas_render_performance 检查离屏 grab、网格像素和 500 节点/800 连线的完整绘制帧。截图由测试在构建目录内生成，不作为源码或固定性能结论保存。
