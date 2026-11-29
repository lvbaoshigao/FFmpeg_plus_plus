import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
// ValueListenable 只由 foundation.dart 导出：widgets.dart 对 foundation 的再导出
// 被收窄成 `show Brightness, UniqueKey`（见 flutter/lib/widgets.dart:18），
// 所以 material.dart 拿不到它 —— 而 _GridPainter.transformCtrl 需要这个类型。
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart' as ai;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../models/node_picker_options.dart';
import '../platform/app_platform.dart';
import '../plugins/plugin_node_catalog.dart';
import '../providers/app_state.dart';
import '../services/ai_chat_attachments.dart';
import '../services/ai_chat_history.dart';
import '../services/ai_stream_client.dart';
import '../services/diagnostic_trace.dart';
import '../services/fppx2_service.dart';
import '../services/graph_executor.dart';
// 独立面板系统窗口（desktop_multi_window，另一个 Flutter 引擎）：
// 编辑器是它的宿主，负责快照生成与请求转发，见该文件顶部的协议说明。
import '../services/multi_window.dart';
import '../services/pipeline_autosave.dart';
import '../services/thumbnail_service.dart';
// 控件高度档位令牌：顶栏 AI 药丸、AI 面板的批准/拒绝与发送按钮统一取档位高度，
// 不再各自写 32 / 36 / 40 这些互不相干的数字
import '../theme/app_accent_surface.dart';
import '../theme/app_control_size.dart';
import '../theme/app_neutral_surface.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/app_strings.dart';
import '../theme/app_text_scale.dart';
import '../theme/app_theme.dart';
import '../theme/mobile_visual_theme.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/ai_workflow_card.dart';
import '../widgets/animated_popup.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_animated_size.dart';
import '../widgets/app_card.dart';
import '../widgets/app_date_time_picker.dart';
import '../widgets/app_dropdown.dart';
// 统一滑块：条件门「命中概率」也走 AppSlider，否则这一条没有玻璃轨道与
// 彗星拖尾，与属性面板里其它滑块外观不一致（见 app_slider.dart 文件头）。
import '../widgets/app_slider.dart';
// 模型 / 供应商品牌 logo（本地 SVG 单色着色）：模型选择器每行左侧的图标
import '../widgets/brand_logo.dart';
import '../widgets/desktop_resize_scope.dart';
import '../widgets/fppx_password.dart';
import '../widgets/gate_symbol_painter.dart';
import '../widgets/glass_panel.dart';
import '../widgets/liquid_glass_fallback.dart';
import '../widgets/mobile_glass_pill.dart';
import '../widgets/mobile_top_bar.dart';
import '../widgets/mobile_ui.dart';
// 节点图标/配色表：与独立面板窗口共用（见该文件顶部说明）
import '../widgets/node_category_filter.dart';
import '../widgets/node_editor_chrome.dart';
import '../widgets/node_icons.dart';
import '../widgets/option_menu_bar.dart';
import '../widgets/step_editors/audio_compressor_step_editor.dart';
import '../widgets/step_editors/audio_convert_step_editor.dart';
import '../widgets/step_editors/audio_denoise_step_editor.dart';
import '../widgets/step_editors/audio_equalizer_step_editor.dart';
import '../widgets/step_editors/audio_fade_step_editor.dart';
import '../widgets/step_editors/audio_metadata_step_editor.dart';
import '../widgets/step_editors/audio_noise_gate_step_editor.dart';
import '../widgets/step_editors/audio_normalize_step_editor.dart';
import '../widgets/step_editors/audio_quality_step_editor.dart';
import '../widgets/step_editors/audio_reverse_step_editor.dart';
import '../widgets/step_editors/audio_silence_trim_step_editor.dart';
import '../widgets/step_editors/audio_spectrum_step_editor.dart';
import '../widgets/step_editors/audio_speed_step_editor.dart';
import '../widgets/step_editors/audio_volume_step_editor.dart';
import '../widgets/step_editors/audio_waveform_step_editor.dart';
import '../widgets/step_editors/av_process_step_editor.dart';
import '../widgets/step_editors/clip_step_editor.dart';
import '../widgets/step_editors/concat_media_step_editor.dart';
import '../widgets/step_editors/extract_audio_step_editor.dart';
import '../widgets/step_editors/frame_step_editor.dart';
import '../widgets/step_editors/generic_step_editor.dart';
import '../widgets/step_editors/image_adjust_step_editor.dart';
import '../widgets/step_editors/image_brightness_step_editor.dart';
import '../widgets/step_editors/image_channel_extract_step_editor.dart';
import '../widgets/step_editors/image_compress_step_editor.dart';
import '../widgets/step_editors/image_convert_step_editor.dart';
import '../widgets/step_editors/image_crop_step_editor.dart';
import '../widgets/step_editors/image_denoise_step_editor.dart';
import '../widgets/step_editors/image_noise_step_editor.dart';
import '../widgets/step_editors/image_rotate_step_editor.dart';
import '../widgets/step_editors/image_scale_step_editor.dart';
import '../widgets/step_editors/image_sharpen_step_editor.dart';
import '../widgets/step_editors/image_to_video_step_editor.dart';
import '../widgets/step_editors/logic_block_editor.dart';
import '../widgets/step_editors/output_step_editor.dart';
import '../widgets/step_editors/plugin_step_editor.dart';
import '../widgets/step_editors/speed_step_editor.dart';
import '../widgets/step_editors/start_step_editor.dart';
import '../widgets/step_editors/subtitle_step_editor.dart';
import '../widgets/step_editors/video_crop_step_editor.dart';
import '../widgets/step_editors/video_deinterlace_step_editor.dart';
import '../widgets/step_editors/video_fade_step_editor.dart';
import '../widgets/step_editors/video_filter_step_editor.dart';
import '../widgets/step_editors/video_frame_rate_step_editor.dart';
import '../widgets/step_editors/video_geometry_step_editor.dart';
import '../widgets/step_editors/video_overlay_step_editor.dart';
import '../widgets/step_editors/video_reverse_step_editor.dart';
import '../widgets/tabler_icon.dart';
import '../widgets/toast.dart';
import '../widgets/wallpaper_background.dart';
// 全应用统一的 Linux 自绘窗口修饰（CSD）：编辑器不再自己画 36px 标题栏，
// 否则 AI 抽屉 / 右侧面板会与窗口按钮重叠，且二级路由页会叠出两条标题栏。
import '../widgets/window_chrome.dart';

const _uuid = Uuid();

const _nodeW = 200.0;
const _nodeWNarrow = 150.0;
const _nodeH = 68.0;

/// 真无限画布：世界框是固定超大平面（不再随内容包围盒扩张/平移），
/// 节点在任何坐标都不会引起画面跳变；网格铺满可视区随缩放/平移重绘。
/// InteractiveViewer 本身 boundaryMargin=∞ 可无限平移；
/// 唯一软限制：节点坐标超出平面范围（距画布原点 ±10 万像素）后不再可命中——
/// 正常使用不可能触及。
const _spawnCenter = Offset(3000, 3000); // 新节点默认落点（= 固定世界框中心）
const _worldExtent = Size(200000, 200000); // 固定世界平面（±10 万像素）
const _portZoneW = 18.0;

/// 无限画布网格步长（画布坐标，px）
const _gridStep = 40.0;

/// 右下角小地图尺寸（逻辑像素）
const _kMiniMapW = 156.0;
const _kMiniMapH = 106.0;

/// 内嵌小窗（元素/属性面板、AI 面板拖出后）的默认尺寸。
///
/// 面板「拖出主界面」= 变为应用内自由浮动的小窗（与 PS 的面板拖出同一种交互）：
/// 自带标题栏、可最小化、可隐藏、可吸附回主栏。真正脱离应用的独立系统窗口需要
/// 额外引入多窗口插件（独立引擎 + 跨窗口状态同步），见提交说明。
const double _kFloatPanelW = 360.0;
const double _kFloatPanelH = 560.0;
const double _kFloatAiW = 360.0;

/// 最小化后剩下的高度（标题栏 + 外边距）
const double _kFloatTitleH = 48.0;

double _nodeWFor(PipelineStepType type) =>
    (type == PipelineStepType.start || type == PipelineStepType.output)
    ? _nodeWNarrow
    : _nodeW;
double _totalNodeWFor(PipelineStepType type) =>
    _portZoneW + _nodeWFor(type) + _portZoneW;

/// 逻辑门固定尺寸（正方形，标准逻辑符号比例）
const _gateW = 64.0;
const _gateH = 64.0;

/// 单个节点的总宽度（含端口），逻辑门使用固定小尺寸
double _totalNodeWidth(PipelineNode n) =>
    n.isGate ? _gateW + _portZoneW * 2 : _totalNodeWFor(n.type);

/// 桌面编辑器侧栏的可见面板与空间分配。
///
/// 独立窗口逐个接管元素 / 属性区；剩余区域必须铺满原侧栏，而两个窗口都
/// 外置时画布应回收分割线占用的宽度。把状态计算集中在此，避免渲染分支
/// 逐渐偏离。
@visibleForTesting
class EditorPanelLayout {
  const EditorPanelLayout._({
    required this.sidebarVisible,
    required this.elementsVisible,
    required this.propertiesVisible,
  });

  factory EditorPanelLayout.fromState({
    required bool hidden,
    required bool floating,
    required bool combinedExternal,
    required bool elementsExternal,
    required bool propertiesExternal,
  }) {
    final elementsVisible = !elementsExternal;
    final propertiesVisible = !propertiesExternal;
    return EditorPanelLayout._(
      sidebarVisible:
          !hidden &&
          !floating &&
          !combinedExternal &&
          (elementsVisible || propertiesVisible),
      elementsVisible: elementsVisible,
      propertiesVisible: propertiesVisible,
    );
  }

  final bool sidebarVisible;
  final bool elementsVisible;
  final bool propertiesVisible;

  bool get showDivider => elementsVisible && propertiesVisible;

  double canvasWidth({
    required double maxWidth,
    required double canvasFraction,
    required double dividerWidth,
  }) {
    if (!sidebarVisible) return maxWidth;
    final availableWidth = math.max(0.0, maxWidth - dividerWidth).toDouble();
    final fraction = canvasFraction.clamp(0.0, 1.0).toDouble();
    return availableWidth * fraction;
  }

  double sidebarWidth({
    required double maxWidth,
    required double canvasFraction,
    required double dividerWidth,
  }) {
    final availableWidth = math.max(0.0, maxWidth - dividerWidth).toDouble();
    final fraction = canvasFraction.clamp(0.0, 1.0).toDouble();
    return availableWidth * (1 - fraction);
  }

  ({double elements, double properties, double divider}) sectionHeights({
    required double maxHeight,
    required double elementsFraction,
    required double dividerHeight,
    bool elementsExpanded = true,
    bool propertiesExpanded = true,
    double headerHeight = 44,
    double minimumExpandedHeight = 140,
  }) {
    final totalHeight = math.max(0.0, maxHeight).toDouble();
    if (!showDivider) {
      return (
        elements: elementsVisible
            ? (elementsExpanded
                  ? totalHeight
                  : math.min(headerHeight, totalHeight))
            : 0.0,
        properties: propertiesVisible
            ? (propertiesExpanded
                  ? totalHeight
                  : math.min(headerHeight, totalHeight))
            : 0.0,
        divider: 0.0,
      );
    }
    final header = math.min(headerHeight, totalHeight / 2);
    if (!elementsExpanded || !propertiesExpanded) {
      return (
        elements: !elementsExpanded ? header : totalHeight - header,
        properties: !propertiesExpanded ? header : totalHeight - header,
        divider: 0.0,
      );
    }
    final divider = math.min(dividerHeight, totalHeight).toDouble();
    final usableHeight = math.max(0.0, totalHeight - divider).toDouble();
    final minimum = math.min(minimumExpandedHeight, usableHeight / 2);
    final elements = (usableHeight * elementsFraction.clamp(0.0, 1.0))
        .clamp(minimum, usableHeight - minimum)
        .toDouble();
    return (
      elements: elements,
      properties: usableHeight - elements,
      divider: divider,
    );
  }
}

/// 单个节点的总高度，逻辑门使用固定小尺寸
double _nodeHeight(PipelineNode n) => n.isGate ? _gateH : _nodeH;

class PipelineEditorPage extends StatefulWidget {
  final VideoFile video;
  final void Function(PipelineGraph graph) onSave;
  final PipelineGraph? initialGraph;
  final ({
    String name,
    int fileCount,
    Map<MediaType, int> typeCounts,
    List<String> fileIds,
  })?
  containerInfo;

  /// 配置库模式下该配置的导出格式：'legacy'（默认）| 'v2'（新版模块化二进制）。
  /// 仅影响导出 .fppx 时走哪条路径（均由 C++ 端写盘）。
  final String configFormat;
  const PipelineEditorPage({
    super.key,
    required this.video,
    required this.onSave,
    this.initialGraph,
    this.containerInfo,
    this.configFormat = 'legacy',
  });
  @override
  State<PipelineEditorPage> createState() => _PipelineEditorPageState();
}

/// 按 keyBindings 的「修饰键 + 单键」格式匹配一次按键事件。
///
/// 空绑定（未配置）一律返回 false —— 不能让未配置项把所有按键都吃掉。
/// 修饰键必须**精确相等**：绑 Ctrl+A 时按 Ctrl+Shift+A 不算命中。
/// 放在文件级是因为画布 State 与 AI 面板 State 都要用它。
bool _matchesKeyBinding(List<String> binding, KeyEvent event) {
  if (binding.isEmpty) return false;
  const mods = {'Control', 'Shift', 'Alt', 'Meta'};
  final nonMods = binding.where((b) => !mods.contains(b)).toList();
  if (nonMods.length != 1) return false;
  final want = binding.where(mods.contains).toSet();
  final held = <String>{};
  for (final k in HardwareKeyboard.instance.logicalKeysPressed) {
    if (k == LogicalKeyboardKey.controlLeft ||
        k == LogicalKeyboardKey.controlRight) {
      held.add('Control');
    }
    if (k == LogicalKeyboardKey.shiftLeft ||
        k == LogicalKeyboardKey.shiftRight) {
      held.add('Shift');
    }
    if (k == LogicalKeyboardKey.altLeft || k == LogicalKeyboardKey.altRight) {
      held.add('Alt');
    }
    if (k == LogicalKeyboardKey.metaLeft || k == LogicalKeyboardKey.metaRight) {
      held.add('Meta');
    }
  }
  if (held.length != want.length || !held.containsAll(want)) return false;
  final label = event.logicalKey.keyLabel;
  return label.isNotEmpty && label.toLowerCase() == nonMods.first.toLowerCase();
}

class _PipelineEditorPageState extends State<PipelineEditorPage>
    implements PanelHostDelegate {
  final List<PipelineNode> _nodes = [];
  final List<PipelineConnection> _connections = [];
  Set<String> _selectedNodeIds = {};
  String? _lastSelectedId;

  String? _dragFromNodeId;

  /// 拖拽的起点端口类型：'dataIn'/'dataOut' 数据端口，
  /// 'enableIn' 使能输入端(顶部)，'statusOut' 状态输出端(底部)，
  /// 'gateIn'/'gateOut' 逻辑门输入/输出端口。
  String _dragPort = 'dataOut';
  Offset? _dragLineEnd;

  // ── 高频瞬时状态（每帧变化），改由 ValueNotifier 驱动 ──
  // 原实现把这些状态放在 State 字段里用 setState 更新，导致拖动/框选/连线
  // 期间以 60~120Hz 重建整棵画布子树（全部节点 widget + 连线 + 工具面板）。
  // 现改为 notifier 驱动局部的 ValueListenableBuilder / CustomPaint(repaint:)，
  // 只更新受影响的那一小块；拖动结束才走一次 setState 提交到模型。
  //
  // 拖动中节点的累计位移（按节点 id），null = 未在拖动。
  final ValueNotifier<Map<String, Offset>?> _dragDeltas =
      ValueNotifier<Map<String, Offset>?>(null);
  // 临时拖拽连线的终点（画布坐标），null = 未在连线。
  final ValueNotifier<Offset?> _dragLineEndNotifier = ValueNotifier<Offset?>(
    null,
  );
  // 框选矩形（画布坐标），null = 未在框选。
  final ValueNotifier<Rect?> _boxSelectRectNotifier = ValueNotifier<Rect?>(
    null,
  );
  // 当前缩放（驱动节点文字大小等）。用 notifier 避免每次缩放 setState 全页。
  final ValueNotifier<double> _scaleNotifier = ValueNotifier<double>(1.0);

  // ── 拖动吸附（对齐网格）──
  //
  // 多选拖动时以「用户真正抓住的那个节点」为锚点做吸附，所有被拖节点共用同一
  // 修正量 —— 若每个节点各自就近吸附，整排的等距关系会被打乱。
  // 修正量直接写回 _dragDeltas，因此渲染、连线跟随、松手提交三处都不用改。
  String? _dragAnchorId;

  /// 锚点的**未吸附**累计位移。吸附修正必须基于它算，否则会被上一帧
  /// 已经修正过的值带偏（误差逐帧累积，节点会漂走）。
  Offset _dragRaw = Offset.zero;

  // Box-select state
  Offset? _boxSelectStart;
  Rect? _boxSelectRect;
  bool _isBoxSelecting = false;

  // Right-click drag-to-pan state
  Offset? _rightClickStart;
  Offset? _rightClickGlobal;
  bool _isRightDragging = false;

  String? _thumbPath;
  bool _isAudioNoCover = false;
  bool _toolboxExpanded = true;
  bool _editorExpanded = true;
  bool _mobileToolboxOpen = false;

  /// 移动端顶部工具栏恒显（右下折叠按钮已移除，工具迁移到顶部栏）。
  final bool _mobileTopBarVisible = true;
  double _toolboxFraction = 0.4;

  /// 工具箱搜索：控制器与查询串共用（桌面右面板与移动端弹层同时只会有一个在树里）。
  final TextEditingController _toolboxSearchCtrl = TextEditingController();
  String _toolboxQuery = '';
  NodePickerCategory _toolboxCategory = NodePickerCategory.video;
  NodePickerSort _toolboxSort = NodePickerSort.name;
  StateSetter? _canvasPickerSetState;
  Map<String, int> _nodePickerUsage = const {};
  final Set<String> _countedControlUsageIds = {};
  // 画布 / 右面板 水平分割比例（默认画布占 60%）
  double _canvasFraction = 0.6;
  // 分割比例 notifier：拖动分割线时只重建受影响的两个 SizedBox，
  // 不重建画布与右侧面板内容。
  final ValueNotifier<double> _canvasFractionNotifier = ValueNotifier<double>(
    0.6,
  );
  final ValueNotifier<double> _toolboxFractionNotifier = ValueNotifier<double>(
    0.4,
  );
  // 移动端横竖屏切换（默认竖屏）
  bool _isLandscape = false;
  // AI 侧边面板是否展开（左侧 ">" 按钮）
  bool _aiDrawerOpen = false;
  // 当前 AI 会话标题（对话后自动总结生成）
  String _aiSessionTitle = '';

  // ── 自动保存草稿 ──
  // 稳定 key：容器模式用「容器名 + 文件id 列表」，单文件模式用 video id。
  String _autosaveKey = ''; // 空 = 未启用自动保存（config 模式）
  Timer? _autosaveTimer; // 防抖定时器，避免每次拖动都落盘
  bool _autosaveIndicator = false; // 显示"已自动保存"提示

  final TransformationController _transformCtrl = TransformationController();
  final GlobalKey _canvasKey = GlobalKey();
  late final AppState _appState;
  double _currentScale = 1.0;
  int _sourceAnchorIndex = 0;
  PipelineStepType? _previewedToolboxType;
  LogicBlockType? _previewedLogicType;
  final List<LogicBlock> _logicBlocks = [];
  bool _isLogicBoxSelecting = false;
  LogicBlockType? _pendingLogicType;
  String? _selectedLogicBlockId;

  /// 世界框（承载节点的可命中平面）—— 固定超大尺寸、永不重算：
  /// 节点拖到任何位置都不会再触发世界框扩张/平移（此前随内容包围盒
  /// 重算会导致整幅画面跳变）。节点坐标不受其影响（画布坐标原点固定）。
  final Rect _world = Rect.fromCenter(
    center: _spawnCenter,
    width: _worldExtent.width,
    height: _worldExtent.height,
  );

  // 探测模式：悬停端口显示信号值提示
  bool _probeMode = false;
  String? _probeTooltip;
  Offset? _probeTooltipPos;
  // 隐藏逻辑：隐藏控制连线/逻辑门/红色逻辑端口
  bool _hideLogic = false;

  // Undo/redo
  final List<PipelineGraph> _undoStack = [];
  final List<PipelineGraph> _redoStack = [];

  // ── 本次改动新增的状态 ──
  /// 小地图左上角在画布视口内的自定义位置（null = 停在默认右下角）。
  /// 仅 PC 端可按住小地图右上角的握把拖动改变。
  Offset? _miniMapFloat;

  /// 「元素」选择框：只展示源媒体及跨类型链路闭包可达的节点。
  bool _showOnlyAvailable = false;

  /// 右侧「元素 / 属性」面板：隐藏（菜单栏图标可恢复）。
  bool _panelHidden = false;

  /// 面板已被拖出为应用内浮动小窗（吸附回右栏时置回 false）。
  bool _panelDetached = false;

  /// 面板最小化：只留标题栏。
  bool _panelMinimized = false;

  /// 浮动面板左上角（相对画布视口）；null = 拖出时按默认位置摆放。
  Offset? _panelFloatPos;
  double _panelFloatWidth = _kFloatPanelW;
  final double _panelFloatHeight = _kFloatPanelH;
  final GlobalKey _panelViewportKey = GlobalKey(
    debugLabel: 'editor-panel-viewport',
  );
  final GlobalKey _rightPanelKey = GlobalKey(debugLabel: 'editor-right-panel');

  /// PC 端 AI 面板：拖出为浮动小窗 / 最小化。
  bool _aiDetached = false;
  bool _aiMinimized = false;
  Offset? _aiFloatPos;

  /// 面板已被拖到**真正的系统窗口**里（desktop_multi_window 另起一个 Flutter
  /// 引擎）。这是比 [_panelDetached]（应用内浮动小窗）更外面的一层状态：外置
  /// 期间主窗口里连浮动小窗都不该再画，否则同一份面板会同时出现在两处。
  bool _panelExternal = false;
  bool _elementsExternal = false;
  bool _propertiesExternal = false;
  bool _aiExternal = false;

  /// 上一次推给独立窗口的「结构指纹」。拖动滑块时 `setState` 会高频触发同步，
  /// 指纹不变就只推选中节点的参数（几十字节），避免每帧整图重发。
  String? _pushedShape;

  /// 上一次推给独立窗口的「参数指纹」（`节点 id + 参数 JSON`），同上。
  String? _pushedParams;
  Timer? _panelSyncTimer;
  int _panelConfigRevision = 0;

  void _onPanelAppStateChanged() {
    _panelConfigRevision++;
    _syncOpenPanels();
  }

  /// AI 面板的窄接口句柄：外置交接会话（导出 / 导入消息）时要用。
  /// 面板 unmount 后它会被置空，所以另有 [_aiSessionCache] 兜底。
  AiPanelApi? _aiPanelApi;
  final GlobalKey _aiPanelKey = GlobalKey(debugLabel: 'editor-ai-session');
  final OverlayPortalController _mobileAiPortal = OverlayPortalController(
    debugLabel: 'editor-mobile-ai',
  );
  LocalHistoryEntry? _mobileAiHistory;
  final ValueNotifier<bool> _mobileAiVisible = ValueNotifier(false);

  /// 已从 AI 面板导出的会话消息。抽屉 / 浮窗一旦让位给系统窗口，面板就会
  /// unmount，会话必须提前落在内存里，否则独立窗口里的对话会从空白开始。
  List<Map<String, dynamic>>? _aiSessionCache;

  /// 小窗标题栏的拖动累计量：元素/属性面板与 AI 面板共用
  /// （同一时刻只可能有一个标题栏在被拖）
  Offset _winDragAccum = Offset.zero;
  Offset _winDragOrigin = Offset.zero;

  /// 移动端属性卡片被手动关闭时记下「当时选中的对象 id」：
  /// 换选别的节点时卡片自动回来，选回同一个对象则保持关闭
  /// （此时顶部菜单栏会出现一枚图标可随时恢复）。
  String? _mobilePropsHiddenFor;

  /// 移动端属性卡片是否应当显示。
  bool get _mobilePropsShown {
    final id = _selectedNode?.id ?? _selectedLogicBlockId;
    if (id == null) return false;
    return _mobilePropsHiddenFor != id;
  }

  /// 本次会话的写入格式（覆盖 widget.configFormat，可在编辑器内切换）：
  /// 'legacy' = 旧版 JSON，'v2' = 新版模块化二进制。
  late String _writeFormat = widget.configFormat;

  /// 图 JSON 的缓存签名：每次提交（_commitChange / undo / redo）+1。
  int _sizeTick = 0;
  int _sizeTickCached = -1;
  String _graphJsonSizeCached = '';
  int? _lastExportedFppxSize;
  String? _lastExportedGraphJson;
  String? _lastExportedFormat;
  String? _inputSizePath;
  Future<int?>? _inputSizeFuture;

  // 直接对对象做深拷贝，避免节点 params 是活引用导致 undo 快照被后续参数编辑回溯改写。
  // 原先走 jsonEncode→jsonDecode 往返：一次快照需序列化整图 + 反序列化重建全部对象，
  // 在 50 步栈深、大图（数百节点）场景下是明确的卡顿源；改为模型层 deepCopy() 后省去
  // 字符串编解码、字段名 hash 查找与 num/String 装箱转换，同时保住 id（含未知类型节点）。
  PipelineGraph _snapshot() => PipelineGraph(
    nodes: List.of(_nodes),
    connections: List.of(_connections),
    logicBlocks: List.of(_logicBlocks),
  ).deepCopy();

  /// 撤销栈深度上限（[FIX M2]）。
  ///
  /// 快照是**整图深拷贝**（_snapshot → PipelineGraph.deepCopy → 每个节点递归复制
  /// 全部 params），所以栈深不能固定 —— 实测（RSS 增量，压满 50 份）：
  ///   20 节点 1.6MB / 120 节点 10.6MB / **400 节点 23.1MB**，单份 ≈ JSON 行长的 2.8 倍。
  /// 移动端的 ImageCache 预算只有 24MB（main.dart），固定 50 步的大图会话光撤销
  /// 历史就能吃掉同等量级。这里按图规模分档：小图维持原体验，大图换取常驻内存。
  int get _undoDepthLimit {
    final n = _nodes.length + _connections.length;
    if (n <= 40) return 50;
    if (n <= 120) return 24;
    if (n <= 300) return 12;
    return 6;
  }

  void _pushUndo() {
    _undoStack.add(_snapshot());
    // 只在栈满后裁剪；图变大时（例如删掉一半节点再来一步）按当前上限收敛
    if (_undoStack.length > _undoDepthLimit) {
      _undoStack.removeRange(0, _undoStack.length - _undoDepthLimit);
    }
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_snapshot());
    _restoreSnapshot(_undoStack.removeLast());
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_snapshot());
    _restoreSnapshot(_redoStack.removeLast());
  }

  void _restoreSnapshot(PipelineGraph g) {
    setState(() {
      _nodes.clear();
      _nodes.addAll(g.nodes);
      _connections.clear();
      _connections.addAll(g.connections);
      _logicBlocks.clear();
      _logicBlocks.addAll(g.logicBlocks);
      _selectedNodeIds.clear();
      _lastSelectedId = null;
      _selectedLogicBlockId = null;
    });
    _commitChange();
  }

  void _saveGraph() {
    final graph = _currentGraph();
    widget.onSave(graph);
    context.read<AppState>().setCurrentPipeline(graph);
    // 防抖自动保存草稿：编辑后 1.2s 无新动作才落盘，避免拖动/快速连续操作时频繁写磁盘。
    _scheduleAutosave(graph);
  }

  /// 编辑动作后的内部提交：只同步 AI/MCP 工具可见的实时画布（_currentPipelineGraph）
  /// 和防抖草稿，不触发父级持久化（widget.onSave）。
  /// 此前所有编辑动作都直接调 _saveGraph → 画布被逐次写入配置库/视频，
  /// 「放弃更改」形同虚设；现在只有显式保存（保存按钮 / AI·MCP save 工具）才持久化。
  void _commitChange() {
    final graph = _currentGraph();
    context.read<AppState>().setCurrentPipeline(graph);
    _scheduleAutosave(graph);
    // 图 JSON 的缓存签名：任何一次提交都可能改变配置内容
    _sizeTick++;
  }

  /// 每次 `setState` 之后同步一次独立面板窗口。
  ///
  /// 独立窗口是另一个引擎，看不到这边的任何内存。选中节点、增删节点、连线、
  /// 甚至只改了一个参数，都必须显式经方法通道推过去 —— 而 `setState` 是这些
  /// 变化唯一的共同出口（画布点选、拖拽连线、属性面板编辑最终都会落到它），
  /// 在这里兜底最不容易漏。没有外置面板时 [_syncOpenPanels] 立刻返回，零开销。
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _syncOpenPanels();
  }

  PipelineGraph _currentGraph() => PipelineGraph(
    nodes: _nodes,
    connections: _connections,
    logicBlocks: _logicBlocks,
  );

  void _scheduleAutosave(PipelineGraph graph) {
    _autosaveTimer?.cancel();
    if (_autosaveKey.isEmpty) return; // config 模式不自动保存
    final cfg = context.read<AppState>().config;
    if (!cfg.autosaveEnabled) return; // 用户在设置中禁用了自动保存
    _autosaveTimer = Timer(const Duration(milliseconds: 1200), () {
      final g = graph.toJson();
      PipelineAutosave.save(_autosaveKey, g);
      if (!mounted) return;
      // 调试模式：记录自动保存事件
      if (context.read<AppState>().config.debugMode) {
        context.read<AppState>().addLog(
          '[自动保存] 草稿已保存, key: $_autosaveKey',
          category: 'info',
        );
      }
      setState(() => _autosaveIndicator = true);
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _autosaveIndicator = false);
      });
    });
  }

  /// 参数编辑 / 节点拖拽等"非结构变更"的内部提交。
  ///
  /// 与 _commitChange 完全同义：只同步 AI/MCP 可见的实时画布
  /// （_currentPipelineGraph）+ 防抖草稿，不触发父组件持久化。
  /// 此前这里**只**调 _scheduleAutosave、漏了 setCurrentPipeline，于是参数面板
  /// 改完参数后 MCP 的 error_check / pipeline://current / get_graph_stats 读到的
  /// 仍是上一次结构化变更前的旧图，AI 可能据此把刚调好的值覆盖掉。
  /// 直接委托给 _commitChange，避免两处实现再次跑偏。
  void _markDirty() => _commitChange();

  /// 仅「显式保存」或「确认放弃」时清除草稿；普通退出（窗口关闭/崩溃）保留草稿供恢复。
  void _clearDraft() {
    _autosaveTimer?.cancel();
    if (_autosaveKey.isNotEmpty) {
      PipelineAutosave.clear(_autosaveKey);
    }
  }

  /// 计算稳定的草稿 key，并在打开编辑器时检测上一份未保存的草稿：
  /// 若存在草稿，则用草稿覆盖当前图并提示「已恢复未保存的草稿」。
  void _setupAutosave(bool isConfigMode) {
    if (isConfigMode) return; // 配置模板模式不做自动保存恢复
    final name = widget.containerInfo?.name;
    if (name != null && name.isNotEmpty) {
      final fileIds = widget.containerInfo?.fileIds ?? const [];
      _autosaveKey = 'container:$name:${fileIds.join(',')}';
    } else {
      _autosaveKey = 'video:${widget.video.id}';
    }
    _tryRestoreDraft();
  }

  Future<void> _tryRestoreDraft() async {
    final draft = await PipelineAutosave.load(_autosaveKey);
    if (!mounted || draft == null) return;
    try {
      final restored = PipelineGraph.fromJson(draft);
      // 草稿存在说明上次编辑会话异常退出（干净退出会在 dispose 里清除草稿）。
      // 只有草稿确实记录了内容时才恢复，避免把空白草稿盖上正式图。
      if (restored.nodes.isEmpty && restored.connections.isEmpty) return;
      setState(() {
        _nodes.clear();
        _nodes.addAll(restored.nodes);
        _connections.clear();
        _connections.addAll(restored.connections);
        _logicBlocks.clear();
        _logicBlocks.addAll(restored.logicBlocks);
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('检测到未保存的草稿，已自动恢复')));
    } catch (_) {
      // 草稿损坏则忽略
    }
  }

  @override
  void initState() {
    super.initState();
    // _appState 必须最先赋值：initState 中段的 _genThumb() 会同步读取
    // _appState.config.ffmpegPath（async 函数在第一个 await 之前是同步执行的），
    // 而此前这一行排在它之后 → 每次打开编辑器都在 _genThumb 里抛
    // LateInitializationError，initState 就此中断：后面 12 个 MCP 回调赋值与
    // 横竖屏初始化全部跳过。更糟的是 dispose() 同样要访问 _appState，关闭编辑器
    // 时再抛一次会让它中断、super.dispose() 被跳过，Element 无法正常 unmount，
    // 整页子树（玻璃图层、RenderObject、图片引用）就此泄漏 —— 反复进出编辑器
    // 即反复泄漏，这是「用一段时间后内存涨到几百 MB」的来源之一。
    _appState = context.read<AppState>();
    _toolboxCategory = switch (widget.video.fileMediaType) {
      MediaType.audio => NodePickerCategory.audio,
      MediaType.image => NodePickerCategory.image,
      MediaType.video => NodePickerCategory.video,
    };
    _appState.addListener(_onPanelAppStateChanged);
    // 编辑器不再监听 window_manager 的 maximize 状态：窗口按钮与最大化图标
    // 统一由 widgets/window_chrome.dart 维护（见本文件 build() 的 WindowChrome
    // 包裹）。这样也去掉了 windowManager 对本 State 的强引用。
    final g = widget.initialGraph ?? widget.video.pipelineGraph;
    final isConfigMode = widget.video.filepath.isEmpty;
    if (g.nodes.isNotEmpty) {
      final copied = g.copy();
      _nodes.addAll(copied.nodes);
      _connections.addAll(copied.connections);
      _logicBlocks.addAll(copied.logicBlocks);
    } else {
      final cx = _spawnCenter.dx;
      final cy = _spawnCenter.dy;
      final startNode = PipelineNode(
        id: _uuid.v4(),
        type: PipelineStepType.start,
        x: cx - 100,
        y: cy,
        params: isConfigMode
            ? {}
            : {'file_media_type': widget.video.fileMediaType.name},
      );
      final outputNode = PipelineNode(
        id: _uuid.v4(),
        type: PipelineStepType.output,
        x: cx + 200,
        y: cy,
      );
      _nodes.addAll([startNode, outputNode]);
      _connections.add(
        PipelineConnection(
          id: _uuid.v4(),
          fromNodeId: startNode.id,
          toNodeId: outputNode.id,
        ),
      );
    }
    if (!isConfigMode) {
      for (final n in _nodes) {
        if (n.type == PipelineStepType.start && !n.isGate) {
          n.params['file_media_type'] = widget.video.fileMediaType.name;
        }
      }
    }
    _setupAutosave(isConfigMode);
    _genThumb();
    // 逆矩阵缓存：变换任何变化（平移或缩放）都必须失效，与只关心缩放的
    // _onScaleChanged 分开注册，避免平移时缓存变陈旧。
    _transformCtrl.addListener(_invalidateTransformCache);
    _transformCtrl.addListener(_onScaleChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 世界框本地坐标 = 画布坐标 - 世界偏移；目标：把 spawn 中心放到屏幕 (300,200)
      _transformCtrl.value = Matrix4.identity()
        ..translateByDouble(
          -_spawnCenter.dx + 300 + _world.left,
          -_spawnCenter.dy + 200 + _world.top,
          0,
          1,
        );
    });
    // _appState 已在 initState 开头赋值（见上方注释）。
    // 初始化横竖屏偏好
    if (isMobilePlatform) {
      _isLandscape = _appState.config.useNodeEditorLandscape;
      if (_isLandscape) {
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        // 横屏默认进入：隐藏系统状态栏，画布铺满
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    }
    _appState.mcpOnClearAll = () {
      _pushUndo();
      setState(() {
        _nodes.clear();
        _connections.clear();
        _logicBlocks.clear();
        _selectedNodeIds.clear();
        _commitChange();
      });
    };
    _appState.mcpOnUndo = _undo;
    _appState.mcpOnRedo = _redo;
    _appState.mcpOnSave = _saveGraph;
    _appState.mcpOnModifyNode = (nodeId, params) {
      // 节点不存在时返回 false，让 MCP 工具把失败信息回填给 AI（原来静默改写第一个节点）
      final idx = _nodes.indexWhere((n) => n.id == nodeId);
      if (idx < 0) return false;
      _pushUndo();
      setState(() {
        params.forEach((k, v) {
          _nodes[idx].params[k] = v;
        });
      });
      _commitChange();
      return true;
    };
    _appState.mcpOnAddNode = (typeName, x, y) {
      final type = PipelineStepType.values.firstWhere(
        (t) => t.name == typeName,
        orElse: () => throw ArgumentError('Unknown type: $typeName'),
      );
      final node = PipelineNode(id: _uuid.v4(), type: type, x: x, y: y);
      _pushUndo();
      setState(() => _nodes.add(node));
      _commitChange();
      _trackUsage(type);
      return node.id;
    };
    _appState.mcpOnAddGate = (gateName, x, y) {
      LogicGateType? gate;
      for (final t in LogicGateType.values) {
        if (t.name == gateName) {
          gate = t;
          break;
        }
      }
      if (gate == null) throw ArgumentError('Unknown gate type: $gateName');
      final node = PipelineNode(
        id: _uuid.v4(),
        type: PipelineStepType.start,
        gateType: gate.name,
        x: x,
        y: y,
      );
      _pushUndo();
      setState(() => _nodes.add(node));
      _commitChange();
      _trackControlUsage(nodePickerGateUsageKey(gate.name), node.id);
      return node.id;
    };
    _appState.mcpOnDeleteNode = (nodeId) {
      if (!_nodes.any((n) => n.id == nodeId)) {
        throw ArgumentError('Node not found: $nodeId');
      }
      _deleteNode(nodeId);
      _commitChange();
    };
    _appState.mcpOnConnect = (fromId, toId) {
      if (fromId == toId) return false;
      if (!_nodes.any((n) => n.id == fromId) ||
          !_nodes.any((n) => n.id == toId)) {
        return false;
      }
      if (_connections.any(
        (c) => c.fromNodeId == fromId && c.toNodeId == toId,
      )) {
        return false;
      }
      _pushUndo();
      setState(
        () => _connections.add(
          PipelineConnection(
            id: _uuid.v4(),
            fromNodeId: fromId,
            toNodeId: toId,
          ),
        ),
      );
      _commitChange();
      return true;
    };
    _appState.mcpOnDisconnect = (connId) {
      final idx = _connections.indexWhere((c) => c.id == connId);
      if (idx < 0) return false;
      _pushUndo();
      setState(() => _connections.removeAt(idx));
      _commitChange();
      return true;
    };
    _appState.mcpOnListNodes = () => _nodes.map((n) => n.toJson()).toList();
    _appState.mcpOnListConnections = () =>
        _connections.map((c) => c.toJson()).toList();
    // 独立面板窗口的宿主：方法通道在 main() 里已注册好，这里补上「谁来处理」。
    // 不挂委托时子窗口的请求一律返回 null（面板会永远停在「连接中」）。
    if (!isMobilePlatform) {
      MultiWindowService.delegate = this;
    }
  }

  /// 移动端横竖屏切换：切换时调用系统 Orientation API，离开页面时恢复竖屏。
  void _toggleOrientation() {
    final newVal = !_isLandscape;
    setState(() {
      _isLandscape = newVal;
    });
    // 持久化到配置
    _appState.updateConfig((c) => c..useNodeEditorLandscape = newVal);
    if (newVal) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      // 横屏：隐藏系统状态栏/导航栏，画布铺满整个屏幕
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      // 竖屏：恢复系统栏
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  @override
  void dispose() {
    _mobileAiHistory?.remove();
    _mobileAiHistory = null;
    _mobileAiVisible.dispose();
    _panelSyncTimer?.cancel();
    _appState.removeListener(_onPanelAppStateChanged);
    // 离开页面时恢复竖屏 + 恢复系统栏
    if (isMobilePlatform) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _transformCtrl.removeListener(_invalidateTransformCache);
    _transformCtrl.removeListener(_onScaleChanged);
    _transformCtrl.dispose();
    // 释放高频状态 notifier
    _dragDeltas.dispose();
    _dragLineEndNotifier.dispose();
    _boxSelectRectNotifier.dispose();
    _scaleNotifier.dispose();
    _canvasFractionNotifier.dispose();
    _toolboxFractionNotifier.dispose();
    _toolboxSearchCtrl.dispose();
    // 独立面板窗口：编辑器一关宿主就不在了。先摘委托再让子窗口自毁 ——
    // 反过来的话，子窗口在自毁前发出的请求会打到一个已经销毁的 State 上。
    if (!isMobilePlatform) {
      if (identical(MultiWindowService.delegate, this)) {
        MultiWindowService.delegate = null;
      }
      unawaited(MultiWindowService.closeAll());
    }
    // 只取消定时器，不在此清除草稿：草稿改为在「显式保存／确认放弃」时清除。
    // 经窗口关闭按钮、崩溃等未确认路径退出时草稿保留，下次打开可恢复。
    _autosaveTimer?.cancel();
    // 清空 MCP 侧的"当前画布"引用：编辑器已关闭，否则 error_check /
    // get_graph_stats / pipeline://current 会继续返回这份陈旧图。
    //
    // 整段必须包 try/catch：_appState 是 late 字段，任何让它未初始化的路径
    // （历史上 _genThumb 在赋值前抢跑就触发过）都会使这里抛
    // LateInitializationError，进而跳过 super.dispose() —— Element 无法正常
    // unmount，整页子树连同玻璃图层、图片引用一起泄漏。宁可少清几个回调，
    // 也必须保证 super.dispose() 一定执行。
    try {
      _appState.setCurrentPipeline(null);
      _appState.mcpOnClearAll = null;
      _appState.mcpOnUndo = null;
      _appState.mcpOnRedo = null;
      _appState.mcpOnSave = null;
      _appState.mcpOnModifyNode = null;
      _appState.mcpOnAddNode = null;
      _appState.mcpOnAddGate = null;
      _appState.mcpOnDeleteNode = null;
      _appState.mcpOnConnect = null;
      _appState.mcpOnDisconnect = null;
      _appState.mcpOnListNodes = null;
      _appState.mcpOnListConnections = null;
    } catch (_) {}
    super.dispose();
  }

  void _onScaleChanged() {
    final s = _transformCtrl.value.getMaxScaleOnAxis();
    if ((s - _currentScale).abs() > 0.01) {
      _currentScale = s;
      _scaleNotifier.value = s; // 只通知订阅缩放值的那部分（节点文字大小）
    }
  }

  /// 变换/逆变换缓存：`_screenToCanvas` 等热路径（指针事件、悬停每帧）原本
  /// 每次调用都做一次 4×4 `Matrix4.inverted`。现在仅在变换变化时重算一次。
  Matrix4? _cachedInverse;

  /// 缓存的逆矩阵；按需重算（变换未变时零成本）。
  Matrix4 get _inverseTransform {
    final cached = _cachedInverse;
    if (cached != null) return cached;
    return _cachedInverse = Matrix4.inverted(_transformCtrl.value);
  }

  void _invalidateTransformCache() => _cachedInverse = null;

  Future<void> _genThumb() async {
    final fp = widget.video.filepath;
    final isAudio = widget.video.fileMediaType == MediaType.audio;
    final p = await ThumbnailService.ensureThumbnail(
      fp,
      ffmpeg: _appState.config.ffmpegPath,
      isAudio: isAudio,
      trace: _appState.diagnosticTrace,
    );
    if (!mounted) return;
    if (p != null) {
      setState(() {
        _thumbPath = p;
        _isAudioNoCover = false;
      });
    } else if (isAudio) {
      setState(() => _isAudioNoCover = true);
    }
  }

  PipelineNode? get _selectedNode {
    if (_lastSelectedId == null) return null;
    final idx = _nodes.indexWhere((n) => n.id == _lastSelectedId);
    return idx >= 0 ? _nodes[idx] : null;
  }

  TablerGlyph _stepIcon(PipelineStepType t) => stepIconFor(t);

  Color _nodeColor(
    PipelineStepType t,
    ColorScheme scheme, {
    int? customColor,
  }) => nodeAccentColor(t, scheme, customColor: customColor);

  // ── 节点操作 ──

  String? _addPluginNode(
    String pluginId,
    String nodeId,
    Offset canvasPos, {
    String? requestedId,
  }) {
    if (!context.read<AppState>().config.pluginsEnabled) return null;
    final catalog = PluginNodeCatalog.instance;
    final manifest = catalog.plugin(pluginId);
    final definition = catalog.lookup(pluginId, nodeId);
    if (manifest == null || definition == null) return null;
    final existing = _nodes.where((node) => node.id == requestedId).firstOrNull;
    if (existing != null) {
      return existing.type == PipelineStepType.plugin &&
              existing.pluginId == pluginId &&
              existing.pluginNodeId == nodeId
          ? existing.id
          : null;
    }
    final node = PipelineNode(
      id: requestedId ?? _uuid.v4(),
      type: PipelineStepType.plugin,
      x: canvasPos.dx - _totalNodeWFor(PipelineStepType.plugin) / 2,
      y: canvasPos.dy - _nodeH / 2,
      params: PipelineNode.pluginParams(
        pluginId: pluginId,
        pluginVersion: manifest.version,
        definition: definition,
      ),
    );
    _pushUndo();
    setState(() {
      _nodes.add(node);
      _selectedNodeIds
        ..clear()
        ..add(node.id);
      _lastSelectedId = node.id;
      _mobileToolboxOpen = false;
    });
    _commitChange();
    final key = 'plugin:$pluginId/$nodeId';
    context.read<AppState>().updateConfig((config) {
      config.nodeUsageCount[key] =
          math.max(0, config.nodeUsageCount[key] ?? 0) + 1;
      config.recentNodeTypes
        ..remove(key)
        ..insert(0, key);
      if (config.recentNodeTypes.length > AppConfig.recentNodeLimit) {
        config.recentNodeTypes.removeRange(
          AppConfig.recentNodeLimit,
          config.recentNodeTypes.length,
        );
      }
      return config;
    });
    return node.id;
  }

  String _addNodeAt(PipelineStepType type, Offset canvasPos) {
    _pushUndo();
    final node = PipelineNode(
      id: _uuid.v4(),
      type: type,
      x: canvasPos.dx - _totalNodeWFor(type) / 2,
      y: canvasPos.dy - _nodeH / 2,
    );
    if (type == PipelineStepType.start && widget.video.filepath.isNotEmpty) {
      node.params['file_media_type'] = widget.video.fileMediaType.name;
    }
    setState(() => _nodes.add(node));
    _commitChange();
    _trackUsage(type);
    if (context.read<AppState>().config.debugMode) {
      context.read<AppState>().addLog(
        '[节点] 添加 ${type.name} @ (${canvasPos.dx.toStringAsFixed(0)}, ${canvasPos.dy.toStringAsFixed(0)}) id=${node.id.substring(0, 8)}',
        category: 'info',
      );
    }
    return node.id;
  }

  String _addGateAt(LogicGateType gate, Offset canvasPos) {
    _pushUndo();
    final node = PipelineNode(
      id: _uuid.v4(),
      type: PipelineStepType.start, // 使用 start 作为占位类型，gateType 标识逻辑门
      x: canvasPos.dx - (_gateW + _portZoneW * 2) / 2,
      y: canvasPos.dy - _gateH / 2,
      gateType: gate.name,
    );
    setState(() => _nodes.add(node));
    _commitChange();
    _trackControlUsage(nodePickerGateUsageKey(gate.name), node.id);
    if (context.read<AppState>().config.debugMode) {
      context.read<AppState>().addLog(
        '[逻辑门] 添加 ${gate.name} @ (${canvasPos.dx.toStringAsFixed(0)}, ${canvasPos.dy.toStringAsFixed(0)}) id=${node.id.substring(0, 8)}',
        category: 'info',
      );
    }
    return node.id;
  }

  /// [FIX H-5] 取画布可视中心（画布局部坐标系）；用画布自身 RenderBox 避免页面级 context 偏移。
  Offset _canvasCenterCanvasPos() {
    final rb = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    final center = rb == null
        ? (context.findRenderObject() as RenderBox).size.center(Offset.zero)
        : rb.size.center(Offset.zero);
    return _screenToCanvas(center);
  }

  void _addNodeAtCenter(PipelineStepType type) {
    final canvasPos = _canvasCenterCanvasPos(); // [FIX H-5]
    _addNodeAt(type, canvasPos);
  }

  // ── 移动端「点按即添加」 ──
  // 移动端工具箱是全屏弹出层，盖在画布上方：Draggable 的拖拽落点永远命中不到
  // 画布下方的 DragTarget（被弹层拦截），所以拖拽添加在手机上天然无效；
  // 同时弹出层是竖向滚动列表，竖向拖拽手势会被 ScrollView 抢走。
  // 因此移动端改为：点击工具项 → 添加到画布可视中心 → 收起工具箱 → 选中新节点
  // （选中后右侧属性卡片自动弹出，可立即编辑）。
  void _mobileAddNode(PipelineStepType type) {
    final id = _addNodeAt(type, _canvasCenterCanvasPos()); // [FIX H-5]
    setState(() {
      _mobileToolboxOpen = false;
      _previewedToolboxType = null;
      _previewedLogicType = null;
      _selectedNodeIds
        ..clear()
        ..add(id);
      _lastSelectedId = id;
    });
  }

  void _mobileAddGate(LogicGateType gate) {
    final id = _addGateAt(gate, _canvasCenterCanvasPos()); // [FIX H-5]
    setState(() {
      _mobileToolboxOpen = false;
      _previewedToolboxType = null;
      _previewedLogicType = null;
      _selectedNodeIds
        ..clear()
        ..add(id);
      _lastSelectedId = id;
    });
  }

  void _trackControlUsage(String key, String id) {
    if (!_countedControlUsageIds.add(id)) return;
    context.read<AppState>().updateConfig((config) {
      config.nodeUsageCount[key] =
          math.max(0, config.nodeUsageCount[key] ?? 0) + 1;
      return config;
    });
  }

  void _trackUsage(PipelineStepType type) {
    final state = context.read<AppState>();
    state.updateConfig((c) {
      if (type == PipelineStepType.unknown) return c;
      c.nodeUsageCount[type.name] =
          math.max(0, c.nodeUsageCount[type.name] ?? 0) + 1;
      // 「最近使用」记的是**最后用过**的顺序而不是次数：大图编辑时用户脑子里
      // 想的是「我刚才用了什么」，而不是统计意义上最常用的那几种。
      c.recentNodeTypes.remove(type.name);
      c.recentNodeTypes.insert(0, type.name);
      if (c.recentNodeTypes.length > AppConfig.recentNodeLimit) {
        c.recentNodeTypes.removeRange(
          AppConfig.recentNodeLimit,
          c.recentNodeTypes.length,
        );
      }
      return c;
    });
  }

  void _deleteNode(String nodeId) {
    _pushUndo();
    setState(() {
      _nodes.removeWhere((n) => n.id == nodeId);
      _connections.removeWhere(
        (c) => c.fromNodeId == nodeId || c.toNodeId == nodeId,
      );
      _selectedNodeIds.remove(nodeId);
      if (_lastSelectedId == nodeId) {
        _lastSelectedId = _selectedNodeIds.isEmpty
            ? null
            : _selectedNodeIds.last;
      }
      _purgeDeletedFromLogicBlocks({nodeId}); // [FIX H-6] 清理悬空的逻辑块引用
    });
    _commitChange();
  }

  void _deleteSelectedNodes() {
    if (_selectedNodeIds.isEmpty) return;
    _pushUndo();
    setState(() {
      final ids = Set<String>.from(_selectedNodeIds);
      for (final id in ids) {
        _nodes.removeWhere((n) => n.id == id);
        _connections.removeWhere((c) => c.fromNodeId == id || c.toNodeId == id);
      }
      _selectedNodeIds.clear();
      _lastSelectedId = null;
      _purgeDeletedFromLogicBlocks(ids); // [FIX H-6] 清理悬空的逻辑块引用
    });
    _commitChange();
  }

  // ══════ 批量编辑：复制 / 粘贴 / 对齐 / 分布 ══════
  //
  // 剪贴板存**快照**而非节点引用：复制之后用户继续拖原节点，粘贴出来的副本
  // 不应该跟着动。
  //
  // 连线只保留选区**内部**的那些：跨选区连线的另一端没被复制，粘回来要么指向
  // 不存在的节点、要么在导出时被丢成悬空线。

  List<PipelineNode> _clipNodes = const [];
  List<PipelineConnection> _clipConns = const [];

  /// 连续粘贴的阶梯代数：第 n 次偏移 n 格，避免每次都叠在同一处。
  int _pasteRound = 0;

  bool get _hasClipboard => _clipNodes.isNotEmpty;

  void _copySelectedNodes() {
    if (_selectedNodeIds.isEmpty) return;
    final s = AppStrings.of(context.read<AppState>().config.language);
    final ids = _selectedNodeIds;
    _clipNodes = [
      for (final n in _nodes)
        if (ids.contains(n.id)) n.deepCopy(),
    ];
    _clipConns = [
      for (final c in _connections)
        if (ids.contains(c.fromNodeId) && ids.contains(c.toNodeId))
          c.deepCopy(),
    ];
    _pasteRound = 0;
    showToast(
      context,
      s.isZh
          ? '已复制 ${_clipNodes.length} 个元素'
          : 'Copied ${_clipNodes.length} element(s)',
      type: ToastType.info,
    );
  }

  /// 粘贴。[atCanvas] 给出时把选区左上角落到该画布坐标（右键 / 长按菜单里的
  /// 「粘贴」就是这么用的）；否则相对原位置按格阶梯错开。
  void _pasteNodes({Offset? atCanvas}) {
    if (_clipNodes.isEmpty) return;
    final s = AppStrings.of(context.read<AppState>().config.language);
    _pushUndo();

    double minX = double.infinity, minY = double.infinity;
    for (final n in _clipNodes) {
      minX = math.min(minX, n.x);
      minY = math.min(minY, n.y);
    }
    Offset shift;
    if (atCanvas != null) {
      shift = Offset(atCanvas.dx - minX, atCanvas.dy - minY);
    } else {
      _pasteRound++;
      shift = Offset(_gridStep * _pasteRound, _gridStep * _pasteRound);
    }

    // 新节点必须显式构造（而不是 copy() + 改字段）：copy() 的 params 是浅拷贝，
    // 嵌套 Map/List 参数会与源节点共享，改副本等于改原件。
    final idMap = <String, String>{};
    final pasted = <PipelineNode>[];
    for (final src in _clipNodes) {
      final node = PipelineNode(
        id: _uuid.v4(),
        type: src.type,
        params: PipelineNode.deepCopyMap(src.params),
        x: src.x + shift.dx,
        y: src.y + shift.dy,
        gateType: src.gateType,
        unknownTypeId: src.unknownTypeId,
      );
      idMap[src.id] = node.id;
      pasted.add(node);
    }
    final newConns = <PipelineConnection>[];
    for (final c in _clipConns) {
      final from = idMap[c.fromNodeId];
      final to = idMap[c.toNodeId];
      if (from == null || to == null) continue;
      newConns.add(
        PipelineConnection(
          id: _uuid.v4(),
          fromNodeId: from,
          toNodeId: to,
          kind: c.kind,
        ),
      );
    }

    setState(() {
      _nodes.addAll(pasted);
      _connections.addAll(newConns);
      _selectedNodeIds = {for (final n in pasted) n.id};
      _lastSelectedId = pasted.isEmpty ? null : pasted.last.id;
      _selectedLogicBlockId = null;
    });
    _commitChange();
    for (final node in pasted) {
      if (!node.isGate) _trackUsage(node.type);
    }
    showToast(
      context,
      s.isZh
          ? '已粘贴 ${pasted.length} 个元素'
          : 'Pasted ${pasted.length} element(s)',
      type: ToastType.info,
    );
  }

  /// 对齐选中节点。[mode] ∈ left / hcenter / right / top / vcenter / bottom。
  ///
  /// 用 switch **表达式**而不是 switch 语句：语句的 case 结尾语义在
  /// 各语言版本里容易踩坑（fallthrough / break），表达式没有这个歧义。
  void _alignSelectedNodes(String mode) {
    final ns = _nodes.where((n) => _selectedNodeIds.contains(n.id)).toList();
    if (ns.length < 2) return;
    _pushUndo();
    setState(() {
      if (mode == 'left' || mode == 'hcenter' || mode == 'right') {
        final lefts = ns.map((n) => n.x).reduce(math.min);
        final rights = ns.map((n) => n.x + _totalNodeWidth(n)).reduce(math.max);
        final center = (lefts + rights) / 2;
        for (final n in ns) {
          n.x = switch (mode) {
            'left' => lefts,
            'right' => rights - _totalNodeWidth(n),
            _ => center - _totalNodeWidth(n) / 2,
          };
        }
      } else {
        final tops = ns.map((n) => n.y).reduce(math.min);
        final bottoms = ns.map((n) => n.y + _nodeHeight(n)).reduce(math.max);
        final center = (tops + bottoms) / 2;
        for (final n in ns) {
          n.y = switch (mode) {
            'top' => tops,
            'bottom' => bottoms - _nodeHeight(n),
            _ => center - _nodeHeight(n) / 2,
          };
        }
      }
    });
    _commitChange();
  }

  /// 等距分布：首尾不动，中间节点均匀铺开。
  /// 少于 3 个节点时「分布」没有意义（两个点之间的间距已被锁定）。
  void _distributeSelectedNodes({required bool horizontal}) {
    final ns = _nodes.where((n) => _selectedNodeIds.contains(n.id)).toList();
    if (ns.length < 3) return;
    _pushUndo();
    setState(() {
      if (horizontal) {
        ns.sort((a, b) => a.x.compareTo(b.x));
        final start = ns.first.x;
        final end = ns.last.x + _totalNodeWidth(ns.last);
        var used = 0.0;
        for (final n in ns) {
          used += _totalNodeWidth(n);
        }
        final gap = (end - start - used) / (ns.length - 1);
        var cursor = start;
        for (final n in ns) {
          n.x = cursor;
          cursor += _totalNodeWidth(n) + gap;
        }
      } else {
        ns.sort((a, b) => a.y.compareTo(b.y));
        final start = ns.first.y;
        final end = ns.last.y + _nodeHeight(ns.last);
        var used = 0.0;
        for (final n in ns) {
          used += _nodeHeight(n);
        }
        final gap = (end - start - used) / (ns.length - 1);
        var cursor = start;
        for (final n in ns) {
          n.y = cursor;
          cursor += _nodeHeight(n) + gap;
        }
      }
    });
    _commitChange();
  }

  void _selectAllNodes() {
    // 折叠块里被隐藏的节点不参与全选：看不见却被选上，随后一次「删除选中」
    // 会把它们一起删掉，用户根本无从察觉。
    final hidden = _collapsedHiddenNodeIds;
    setState(() {
      _selectedNodeIds = {
        for (final n in _nodes)
          if (!hidden.contains(n.id)) n.id,
      };
      _lastSelectedId = _selectedNodeIds.isEmpty ? null : _selectedNodeIds.last;
      _selectedLogicBlockId = null;
    });
  }

  /// [FIX H-6] 删除节点后：移除逻辑块对已删节点的悬空引用、删除因此变空的逻辑块、
  /// 清理失效的选择态，并重算剩余逻辑块虚框尺寸。必须在 setState 内调用。
  void _purgeDeletedFromLogicBlocks(Set<String> deletedIds) {
    for (final b in _logicBlocks) {
      b.childNodeIds.removeWhere(deletedIds.contains);
    }
    _logicBlocks.removeWhere((b) => b.childNodeIds.isEmpty);
    if (_selectedLogicBlockId != null &&
        !_logicBlocks.any((b) => b.id == _selectedLogicBlockId)) {
      _selectedLogicBlockId = null; // [FIX H-6] 避免 UI 引用已不存在的逻辑块
    }
    _recomputeLogicBlockRects();
  }

  /// [FIX H-6] 依据当前子节点位置重算逻辑块虚框包围盒（建块时算定后需随删除刷新）。
  void _recomputeLogicBlockRects() {
    const padding = 20.0;
    for (final b in _logicBlocks) {
      final ns = _nodes.where((n) => b.childNodeIds.contains(n.id)).toList();
      if (ns.isEmpty) continue;
      var minX = double.infinity, minY = double.infinity;
      var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
      for (final n in ns) {
        minX = math.min(minX, n.x);
        minY = math.min(minY, n.y);
        maxX = math.max(maxX, n.x + _totalNodeWidth(n));
        maxY = math.max(maxY, n.y + _nodeHeight(n));
      }
      b.x = minX - padding;
      b.y = minY - padding - 20;
      b.width = maxX - minX + padding * 2;
      b.height = maxY - minY + padding * 2 + 20;
    }
  }

  /// 折叠的逻辑块里被隐藏的节点 id。
  ///
  /// 渲染节点 / 渲染连线 / 命中测试**三处都要用**：只过滤渲染的话，折叠后还能
  /// 点到「看不见的节点」，连线也会画到空白处。
  Set<String> get _collapsedHiddenNodeIds {
    final out = <String>{};
    for (final b in _logicBlocks) {
      if (b.params['collapsed'] == true) out.addAll(b.childNodeIds);
    }
    return out;
  }

  /// 折叠 / 展开一个逻辑块。
  void _toggleLogicBlockCollapsed(LogicBlock block) {
    final collapsing = block.params['collapsed'] != true;
    setState(() {
      block.params['collapsed'] = collapsing;
      if (collapsing) {
        // 折叠后子节点不可见，继续留在选区里会让「删除选中」误删看不见的节点，
        // 多选工具条的计数也对不上。
        _selectedNodeIds.removeAll(block.childNodeIds);
        if (_lastSelectedId != null &&
            block.childNodeIds.contains(_lastSelectedId)) {
          _lastSelectedId = _selectedNodeIds.isEmpty
              ? null
              : _selectedNodeIds.last;
        }
      }
    });
    _commitChange();
  }

  /// 拖动整个逻辑块（批量移动框内节点）。
  ///
  /// 复用节点拖动的那套 notifier：位移只写进 `_dragDeltas`，框内节点与逻辑块虚框
  /// 各自订阅重绘，松手才提交模型。
  void _beginGroupDrag(LogicBlock block) {
    if (block.childNodeIds.isEmpty) return;
    _pushUndo();
    _dragAnchorId = block.childNodeIds.first;
    _dragRaw = Offset.zero;
    _dragDeltas.value = {for (final id in block.childNodeIds) id: Offset.zero};
  }

  String _mediaTypeName(MediaType t, bool zh) => switch (t) {
    MediaType.video => zh ? '视频' : 'video',
    MediaType.image => zh ? '图片' : 'image',
    MediaType.audio => zh ? '音频' : 'audio',
  };

  void _addConnection(String fromId, String toId, [String kind = 'data']) {
    if (fromId == toId) return;
    final fromIdx = _nodes.indexWhere((n) => n.id == fromId);
    final toIdx = _nodes.indexWhere((n) => n.id == toId);
    if (fromIdx < 0 || toIdx < 0) return;
    final fromNode = _nodes[fromIdx];
    final toNode = _nodes[toIdx];
    if (_connections.any((c) => c.fromNodeId == fromId && c.toNodeId == toId)) {
      return;
    }
    final zh = context.read<AppState>().config.language == 'zh';

    if (kind == 'control') {
      // 控制连线验证：逻辑门 ↔ 逻辑门 / 逻辑门 → 使能端 / 状态端 → 使能端
      // 非逻辑节点不能直接接收逻辑门连线（只能连到使能端口，由端口拖拽保证）

      // 源端：必须有控制输出能力（逻辑门输出 / 非起始节点的状态输出）
      final fromOk = fromNode.isGate
          ? fromNode.hasGateOutput
          : fromNode.hasControlOutput;
      if (!fromOk) {
        showToast(
          context,
          zh ? '该节点没有控制输出端口' : 'Node has no control output',
          type: ToastType.error,
        );
        return;
      }

      // 目标端：逻辑门需要检查输入数上限；非逻辑节点只允许连到使能端（非起始节点）
      if (toNode.isGate) {
        final gate = toNode.gate;
        if (gate == null || !toNode.hasGateInput) {
          showToast(
            context,
            zh ? '该逻辑门不支持输入' : 'Gate does not accept input',
            type: ToastType.error,
          );
          return;
        }
        // 检查已有的控制连线数是否达到上限
        final existingInputs = _connections
            .where((c) => c.toNodeId == toNode.id && c.kind == 'control')
            .length;
        if (existingInputs >= gate.inputCount) {
          showToast(
            context,
            zh
                ? '${gate.symbol(true)} 最多 ${gate.inputCount} 个输入，已满'
                : '${gate.symbol(false)} allows max ${gate.inputCount} input(s)',
            type: ToastType.error,
          );
          return;
        }
      } else {
        // 非逻辑节点的红色逻辑输入端（使能端）：接受逻辑门输出或上游节点的状态输出（状态端 → 使能端）。
        // 语义与顶部注释一致：红色端口只传播 1/0，普通节点的状态输出可级联控制下游节点。
        if (!toNode.hasControlInput) {
          showToast(
            context,
            zh ? '源节点没有使能输入端' : 'Source node has no enable input',
            type: ToastType.error,
          );
          return;
        }
      }

      _pushUndo();
      setState(() {
        _connections.add(
          PipelineConnection(
            id: _uuid.v4(),
            fromNodeId: fromId,
            toNodeId: toId,
            kind: 'control',
          ),
        );
      });
      _commitChange();
      return;
    }

    // 数据连线验证
    if (!fromNode.hasOutput || !toNode.hasInput) return;
    if (toNode.type == PipelineStepType.plugin &&
        _connections.any(
          (connection) =>
              connection.kind == 'data' && connection.toNodeId == toNode.id,
        )) {
      showToast(
        context,
        zh ? '插件节点 v1 仅支持一个数据输入' : 'Plugin v1 nodes accept one data input',
        type: ToastType.error,
      );
      return;
    }

    // Container-aware connection check
    if (fromNode.type == PipelineStepType.start &&
        toNode.inputTypes.isNotEmpty &&
        widget.containerInfo != null) {
      final tc = widget.containerInfo!.typeCounts;
      final neededTypes = toNode.inputTypes;
      final matchCount = neededTypes
          .map((t) => tc[t] ?? 0)
          .fold<int>(0, (a, b) => a + b);
      if (matchCount == 0) {
        showToast(
          context,
          zh
              ? '容器内没有${neededTypes.map((t) => _mediaTypeName(t, zh)).join("/")}类型的文件'
              : 'Container has no ${neededTypes.map((t) => t.name).join("/")} files',
          type: ToastType.error,
        );
        return;
      }
      if (matchCount >= 2) {
        toNode.params['container_file_select'] ??= 'all';
      }
    }

    // Source node connecting to a processing node: auto-detect and lock media type
    if (fromNode.type == PipelineStepType.start &&
        toNode.inputTypes.isNotEmpty) {
      final currentMediaType = fromNode.params['file_media_type'] as String?;
      final neededTypes = toNode.inputTypes;

      if (currentMediaType != null && currentMediaType.isNotEmpty) {
        final currentType = MediaType.values.firstWhere(
          (t) => t.name == currentMediaType,
          orElse: () => MediaType.video,
        );
        if (!neededTypes.contains(currentType)) {
          // Source already locked to a different type
          final existingConns = _connections
              .where((c) => c.fromNodeId == fromId)
              .toList();
          if (existingConns.isNotEmpty) {
            showToast(
              context,
              zh
                  ? '源文件已连接${_mediaTypeName(currentType, zh)}类型节点，不能同时连接${_mediaTypeName(neededTypes.first, zh)}类型节点'
                  : 'Source is connected to ${currentType.name} nodes, cannot also connect to ${neededTypes.first.name} nodes',
              type: ToastType.error,
            );
            return;
          }
        }
      } else {
        // Config mode: auto-set source media type from first connection
        fromNode.params['file_media_type'] = neededTypes.first.name;
      }
    }

    // Check existing connections from same source node to prevent mixed types
    if (fromNode.type == PipelineStepType.start) {
      final existingConns = _connections
          .where((c) => c.fromNodeId == fromId)
          .toList();
      for (final ec in existingConns) {
        final existingTarget = _nodes.firstWhere(
          (n) => n.id == ec.toNodeId,
          orElse: () => PipelineNode(id: '', type: PipelineStepType.output),
        );
        if (existingTarget.inputTypes.isNotEmpty &&
            toNode.inputTypes.isNotEmpty) {
          final existingNeeds = existingTarget.inputTypes;
          final newNeeds = toNode.inputTypes;
          if (existingNeeds.intersection(newNeeds).isEmpty &&
              existingTarget.type != PipelineStepType.output &&
              toNode.type != PipelineStepType.output) {
            showToast(
              context,
              zh
                  ? '源文件不能同时连接不同媒体类型的处理节点'
                  : 'Source cannot connect to different media type nodes',
              type: ToastType.error,
            );
            return;
          }
        }
      }
    }

    final outType = fromNode.outputType;
    final inTypes = toNode.inputTypes;
    if (outType != null && inTypes.isNotEmpty && !inTypes.contains(outType)) {
      showToast(
        context,
        zh
            ? '类型不兼容：${fromNode.label} 输出 ${outType.name}，${toNode.label} 需要 ${inTypes.map((t) => t.name).join("/")}'
            : 'Incompatible: ${fromNode.labelEn} outputs ${outType.name}, ${toNode.labelEn} needs ${inTypes.map((t) => t.name).join("/")}',
        type: ToastType.error,
      );
      return;
    }
    // 通用节点：按上游输出类型自动回填媒体类型（仅未选时生效，不覆盖用户显式选择）
    if (toNode.isGenericMedia && toNode.mediaKind == null && !fromNode.isGate) {
      toNode.adoptGenericMediaType(outType ?? MediaType.video);
    }
    _pushUndo();
    setState(() {
      _connections.add(
        PipelineConnection(
          id: _uuid.v4(),
          fromNodeId: fromId,
          toNodeId: toId,
          kind: kind,
        ),
      );
    });
    _commitChange();
  }

  void _deleteConnection(String connId) {
    // 连线不存在时不压入无变化的撤销快照
    if (!_connections.any((c) => c.id == connId)) return;
    _pushUndo();
    final conn = _connections.firstWhere((c) => c.id == connId);
    setState(() {
      _connections.removeWhere((c) => c.id == connId);
    });
    if (widget.video.filepath.isEmpty && conn.fromNodeId.isNotEmpty) {
      final fromNode = _nodes.where((n) => n.id == conn.fromNodeId).firstOrNull;
      if (fromNode != null &&
          fromNode.type == PipelineStepType.start &&
          !fromNode.isGate) {
        final remaining = _connections
            .where((c) => c.fromNodeId == conn.fromNodeId)
            .toList();
        final hasProcessingConn = remaining.any((c) {
          final target = _nodes.where((n) => n.id == c.toNodeId).firstOrNull;
          return target != null && target.type != PipelineStepType.output;
        });
        if (!hasProcessingConn) {
          fromNode.params.remove('file_media_type');
        }
      }
    }
    _commitChange();
  }

  PipelineConnection? _hitTestConnection(Offset pos) {
    // 移动端手指热区 ~24-32px；桌面端保持 8px 的精确判定。
    final threshold = isMobilePlatform ? 28.0 : 8.0;
    // [FIX L-15] 循环外预计算每个目标节点的控制连线列表，避免循环内 O(n) 过滤 + indexOf（原 O(n²)）。
    final ctrlByTarget = <String, List<PipelineConnection>>{};
    for (final c in _connections) {
      if (c.kind == 'control') {
        ctrlByTarget.putIfAbsent(c.toNodeId, () => []).add(c);
      }
    }
    for (final conn in _connections) {
      final fi = _nodes.indexWhere((n) => n.id == conn.fromNodeId);
      final ti = _nodes.indexWhere((n) => n.id == conn.toNodeId);
      if (fi < 0 || ti < 0) continue;
      final from = _nodes[fi];
      final to = _nodes[ti];
      final isControl = conn.kind == 'control';
      // 与 _ConnectionPainter 一致：控制连线到逻辑门目标时，按顺序计算第几个输入
      final inputIdx = (isControl && to.isGate)
          ? (ctrlByTarget[conn.toNodeId]?.indexOf(conn) ?? -1)
          : 0;
      if (inputIdx < 0) continue;
      final p1 = _hitPortPos(from, isOutput: true, isControl: isControl);
      final p2 = _hitPortPos(
        to,
        isOutput: false,
        isControl: isControl,
        gateInputIndex: inputIdx,
      );
      final dist = _distToWire(pos, p1, p2, orthogonal: isControl);
      if (dist < threshold) return conn;
    }
    return null;
  }

  /// 端口坐标（与 _ConnectionPainter._portPos 保持一致；改动端口布局时需同步两处）。
  Offset _hitPortPos(
    PipelineNode n, {
    required bool isOutput,
    required bool isControl,
    int gateInputIndex = 0,
  }) {
    if (n.isGate) {
      final g = n.gate;
      final inputCount = g?.inputCount ?? 0;
      if (isOutput) {
        return Offset(
          n.x + _portZoneW + _gateW + _portZoneW / 2,
          n.y + _gateH / 2,
        );
      }
      if (inputCount == 0) {
        return Offset(n.x + _portZoneW / 2, n.y + _gateH / 2);
      }
      final idx = gateInputIndex.clamp(0, inputCount - 1);
      return Offset(
        n.x + _portZoneW / 2,
        n.y + _gateH * (idx + 1) / (inputCount + 1),
      );
    }
    final colTop = n.y + (_nodeH - 38) / 2;
    final dot1Y = colTop + 8;
    final dot2Y = colTop + 30;
    if (isControl) {
      return isOutput
          ? Offset(n.x + 16 + _nodeWFor(n.type) + 8, dot2Y)
          : Offset(n.x + 8, dot2Y);
    }
    return isOutput
        ? Offset(n.x + 16 + _nodeWFor(n.type) + 8, dot1Y)
        : Offset(n.x + 8, dot1Y);
  }

  /// 点到连线的距离：数据连线为贝塞尔曲线，控制连线为正交折线（与 _ConnectionPainter 一致）。
  double _distToWire(
    Offset pt,
    Offset p1,
    Offset p2, {
    required bool orthogonal,
  }) {
    if (orthogonal) {
      const lead = 20.0;
      final dx = p2.dx - p1.dx;
      final midX = p2.dx - (dx >= 0 ? lead : -lead);
      var minDist = _distToSeg(pt, p1, Offset(midX, p1.dy));
      final d2 = _distToSeg(pt, Offset(midX, p1.dy), Offset(midX, p2.dy));
      if (d2 < minDist) minDist = d2;
      final d3 = _distToSeg(pt, Offset(midX, p2.dy), p2);
      if (d3 < minDist) minDist = d3;
      return minDist;
    }
    // 数据贝塞尔：弹性系数 0.4 与 _ConnectionPainter._bezierPath 一致
    final dx = p2.dx - p1.dx;
    final ctrlOffset = dx.abs() * 0.4;
    final sign = dx >= 0 ? 1.0 : -1.0;
    final c1 = Offset(p1.dx + ctrlOffset * sign, p1.dy);
    final c2 = Offset(p2.dx - ctrlOffset * sign, p2.dy);
    var minDist = double.infinity;
    for (var t = 0.0; t <= 1.0; t += 0.05) {
      final u = 1 - t;
      final x =
          u * u * u * p1.dx +
          3 * u * u * t * c1.dx +
          3 * u * t * t * c2.dx +
          t * t * t * p2.dx;
      final y =
          u * u * u * p1.dy +
          3 * u * u * t * c1.dy +
          3 * u * t * t * c2.dy +
          t * t * t * p2.dy;
      final d = (Offset(x, y) - pt).distance;
      if (d < minDist) minDist = d;
    }
    return minDist;
  }

  double _distToSeg(Offset pt, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (pt - a).distance;
    final t = (((pt.dx - a.dx) * ab.dx + (pt.dy - a.dy) * ab.dy) / len2)
        .clamp(0.0, 1.0)
        .toDouble();
    return (pt - (a + ab * t)).distance;
  }

  void _showConnectionMenu(Offset screenPos, PipelineConnection conn) {
    final s = AppStrings.of(context.read<AppState>().config.language);
    // 右键菜单也统一走 showAnimatedMenu：圆角 14 浮层 + 缩放展开，
    // 不再使用系统 showMenu（直角、瞬时弹出、与 AppDropdown 不一致）。
    showAnimatedMenu<String>(
      context: context,
      position: screenPos,
      width: isMobilePlatform ? 160 : 200,
      items: [
        AnimatedMenuEntry<String>(
          value: 'delete',
          child: Row(
            children: [
              Icon(
                Icons.link_off,
                size: 16,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(width: 8),
              Text(
                s.isZh ? '删除连线' : 'Delete Link',
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    ).then((action) {
      if (action == 'delete') _deleteConnection(conn.id);
    });
  }

  /// 保存按钮统一样式：实心主题色底 + 反色图标。
  ///
  /// 改造前同一功能在 PC 上出现两种配色（Windows 顶栏走 IconButton.filled 的默认
  /// primary/onPrimary，非 Windows 工具栏与移动端却是裸 onSurface 图标），深色
  /// 主题下软盘图标压在半透明底上边界几乎看不出（用户反馈「配色杂乱、对比不足」）。
  /// 这里收成一份，三处调用点共用。
  ButtonStyle _saveButtonStyle(
    ColorScheme scheme, {
    double radius = 8,
    EdgeInsetsGeometry? padding,
  }) => IconButton.styleFrom(
    backgroundColor: scheme.primary,
    foregroundColor: scheme.onPrimary,
    highlightColor: scheme.onPrimary.withAlpha(40),
    padding: padding ?? const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
  );

  void _save() {
    final graph = PipelineGraph(
      nodes: _nodes,
      connections: _connections,
      logicBlocks: _logicBlocks,
    );
    final errors = GraphExecutor.validateGraph(graph);
    if (errors.isNotEmpty) {
      final scheme = Theme.of(context).colorScheme;
      final s = AppStrings.of(context.read<AppState>().config.language);
      showDialog(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (ctx) => AppAlertDialog(
          title: Row(
            children: [
              Icon(Icons.error_outline, color: scheme.error, size: 22),
              const SizedBox(width: 8),
              Text(
                s.isZh ? '节点逻辑错误' : 'Node Logic Error',
                style: TextStyle(color: scheme.onSurface, fontSize: 16),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: errors
                .map(
                  (e) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '• ',
                          style: TextStyle(
                            color: scheme.error,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            e,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.isZh ? '知道了' : 'OK'),
            ),
          ],
        ),
      );
      return;
    }
    widget.onSave(graph);
    _clearDraft();
    Navigator.pop(context);
  }

  Future<void> _exportConfig(AppStrings s) async {
    final appState = context.read<AppState>();
    final graph = PipelineGraph(
      nodes: _nodes,
      connections: _connections,
      logicBlocks: _logicBlocks,
    );
    // 新版格式由 C++ 端写前校验（允许未知节点原样导出），本地预检会误拦；
    // 旧版沿用本地预检保持历史行为。
    // 格式取**本次会话的写入格式**：以前写死在配置创建时选的 configFormat，
    // 编辑器内无法改（用户反馈要能在编辑器内切换）。
    final errors = _writeFormat == 'v2'
        ? <String>[]
        : GraphExecutor.validateGraph(graph);
    if (errors.isNotEmpty) {
      final scheme = Theme.of(context).colorScheme;
      final zh = s.isZh;
      showDialog(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (ctx) => AppAlertDialog(
          title: Row(
            children: [
              Icon(Icons.error_outline, size: 20, color: scheme.error),
              const SizedBox(width: 8),
              Text(
                zh ? '无法导出' : 'Cannot Export',
                style: TextStyle(color: scheme.onSurface),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                zh
                    ? '配置存在逻辑错误，请先修复：'
                    : 'Config has logic errors. Fix them first:',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              ...errors.map(
                (e) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '• ',
                        style: TextStyle(
                          color: scheme.error,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          e,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '知道了' : 'OK'),
            ),
          ],
        ),
      );
      return;
    }

    final scheme = Theme.of(context).colorScheme;
    final zh = s.isZh;

    // 导出选项由一个自管状态的对话框收集：加密开关会动态显隐口令与算法选择，
    // 内联构建的 AlertDialog 无法重建自己。对话框是独立路由，页面的 setState
    // 不会重建它，所以格式变化仍要通过 onFormatChanged 同步回页面。
    final opts = await showDialog<_ExportDialogResult>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => _ExportConfigDialog(
        initialFormat: _writeFormat,
        nodeCount: _nodes.length,
        linkCount: _connections.length,
        zh: zh,
        onFormatChanged: (v) {
          if (mounted) setState(() => _writeFormat = v);
        },
      ),
    );

    if (opts == null) return;

    final desc = opts.description;

    // v13 起 saveFile 必填 bytes 且返回 Uri（不再返回可写路径）：
    // 先让 C++ 写到临时文件，读回字节后再交给 saveFile 落盘。
    final exportName =
        '${widget.video.filename.replaceAll(RegExp(r'\.[^.]+$'), '')}_config.fppx';
    final tmpPath =
        '${Directory.systemTemp.path}${Platform.pathSeparator}export_$exportName';

    // 写盘由 C++ 端完成（写前完整校验；失败不落盘并带回 errors）
    // 这里重新读一次 _writeFormat：上面那个对话框里可以直接改写入格式
    final exportFormat = _writeFormat;
    final exportRes = await FppxService(appState.backend).exportGraph(
      graph,
      tmpPath,
      description: desc,
      newFormat: exportFormat == 'v2',
      encrypted: opts.encrypted,
      password: opts.password,
      encryptAlgo: opts.encryptAlgo,
    );
    if (!mounted) return;
    if (!exportRes.success) {
      // 清理临时文件用 unawaited：本分支紧接 showDialog(context:...)，
      // 若在这里 await 就形成新的异步间隙，会触发 use_build_context_synchronously。
      unawaited(File(tmpPath).delete().then((_) {}, onError: (Object _) {}));
      showDialog(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (ctx) => AppAlertDialog(
          title: Row(
            children: [
              Icon(Icons.error_outline, size: 20, color: scheme.error),
              const SizedBox(width: 8),
              Text(
                zh ? '无法导出' : 'Cannot Export',
                style: TextStyle(color: scheme.onSurface),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...exportRes.errors.map(
                (e) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '• ',
                        style: TextStyle(
                          color: scheme.error,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          e,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '知道了' : 'OK'),
            ),
          ],
        ),
      );
      return;
    }
    for (final w in exportRes.warnings) {
      appState.addLog('[导出] $w', category: 'info');
    }

    final exportBytes = await File(tmpPath).readAsBytes();
    final saved = await FilePicker.saveFile(
      dialogTitle: zh ? '保存配置文件' : 'Save Config File',
      fileName: exportName,
      mimeType: 'application/octet-stream',
      bytes: exportBytes,
    );
    try {
      await File(tmpPath).delete();
    } catch (_) {}
    if (saved == null) return; // 用户取消
    final result = saved.scheme == 'file'
        ? saved.toFilePath()
        : saved.toString();

    if (mounted) {
      setState(() {
        _lastExportedFppxSize = exportBytes.length;
        _lastExportedGraphJson = jsonEncode(graph.toJson());
        _lastExportedFormat = exportFormat;
      });
      showToast(
        context,
        zh ? '已导出: $result' : 'Exported: $result',
        type: ToastType.success,
      );
    }
  }

  /// 导入 .fppx（含加密口令流程）。返回 null 表示已中止（取消 / 已提示失败）。
  ///
  /// 首次调用不带口令：C++ 端若发现文件已加密会返回 need_password（不是错误），
  /// 这里再弹「输入口令」框。按规范 §6.9，口令错误时对话框**保持打开**并显示
  /// 统一文案（"口令错误，或文件已损坏 / 被篡改"），允许直接重试；用户取消则给
  /// 「已取消」提示，不当错误弹。
  /// 导入 .fppx（含加密口令流程；实现见 widgets/fppx_password.dart）。
  /// 返回 null 表示已中止（取消 / 已提示失败）。
  Future<FppxImportResult?> _importWithPassword(
    String path,
    AppStrings s, {
    bool force = false,
  }) {
    return importFppxWithPassword(
      context,
      FppxService(context.read<AppState>().backend),
      path,
      force: force,
      zh: s.isZh,
    );
  }

  /// 从 .fppx 文件加载节点配置到画布（覆盖当前画布）。
  /// 新旧格式均由 C++ 端解析；[force]=true 表示用户已确认强制导入未知节点。
  Future<void> _importConfig(AppStrings s, {bool force = false}) async {
    final zh = s.isZh;
    final scheme = Theme.of(context).colorScheme;
    // Android 上 fppx 无 MIME 映射，FileType.custom 会失效（文件选择器不显示
    // 任何文件）。与项目页/配置库一致：FileType.any + Dart 侧校验扩展名。
    final picked = await FilePicker.pickFile(
      dialogTitle: zh ? '选择配置文件' : 'Select Config File',
      type: FileType.any,
    );
    if (picked?.path == null) return;
    if (!mounted) return;
    final path = picked!.path!;
    if (!picked.name.endsWith('.fppx')) {
      showToast(
        context,
        zh ? '请选择 .fppx 文件' : 'Please select a .fppx file',
        type: ToastType.warning,
      );
      return;
    }

    try {
      final imported = await _importWithPassword(path, s, force: force);
      if (!mounted) return;
      if (imported == null) return;
      if (!imported.success) {
        final detail = imported.errors.isNotEmpty
            ? imported.errors.join('\n')
            : (imported.error ?? '');
        showDialog(
          context: context,
          animationStyle: MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : null,
          builder: (ctx) => AppAlertDialog(
            title: Text(
              zh ? '配置加载失败' : 'Load Failed',
              style: TextStyle(color: scheme.onSurface),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '• $detail',
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(s.isZh ? '知道了' : 'OK'),
              ),
            ],
          ),
        );
        return;
      }
      // 存在未知节点类型且尚未确认强制导入
      if (imported.needsForceConfirm) {
        final ids = imported.unknownTypeIds.join(', ');
        final goOn = await showDialog<bool>(
          context: context,
          animationStyle: MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : null,
          builder: (ctx) => AppAlertDialog(
            title: Row(
              children: [
                Icon(Icons.help_outline, size: 20, color: context.sem.warning),
                const SizedBox(width: 8),
                Text(
                  zh ? '发现未知节点' : 'Unknown Node Type',
                  style: TextStyle(color: scheme.onSurface),
                ),
              ],
            ),
            content: Text(
              zh
                  ? '程序找不到ID为$ids节点的具体含义，可能是因为版本太旧，你可以尝试强制导入，但这可能会发生意料之外的事情'
                  : 'The program cannot resolve node ID $ids (possibly created by a newer version). You can force-import, but unexpected behavior may occur.',
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(zh ? '强制导入' : 'Force Import'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (goOn == true) {
          await _importConfigPath(path, s, force: true);
        }
        return;
      }
      if (imported.mode == FppxService.modeQuick) {
        showToast(
          context,
          zh
              ? '这是快速模式配置，请在配置库导入（会存为快捷配置）'
              : 'This is a quick-mode config; import it from the config library',
          type: ToastType.warning,
        );
        return;
      }
      final graph = imported.graph;
      if (graph == null) {
        showToast(
          context,
          zh ? '配置里没有节点图' : 'No node graph in this config',
          type: ToastType.warning,
        );
        return;
      }
      if (imported.warnings.isNotEmpty) {
        showToast(
          context,
          imported.warnings.join('\n'),
          type: ToastType.warning,
        );
      }
      // 覆盖当前画布
      _pushUndo();
      setState(() {
        _nodes.clear();
        _nodes.addAll(graph.nodes);
        _connections.clear();
        _connections.addAll(graph.connections);
        _logicBlocks.clear();
        _logicBlocks.addAll(graph.logicBlocks);
        _selectedNodeIds.clear();
        _lastSelectedId = null;
      });
      if (mounted) {
        showToast(
          context,
          zh ? '已加载 ${_nodes.length} 个节点' : 'Loaded ${_nodes.length} nodes',
          type: ToastType.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          zh ? '加载失败: $e' : 'Load failed: $e',
          type: ToastType.error,
        );
      }
    }
  }

  /// 强制导入确认后对同一文件重试（免得让用户再选一次文件）
  Future<void> _importConfigPath(
    String path,
    AppStrings s, {
    bool force = false,
  }) async {
    final zh = s.isZh;
    try {
      final imported = await _importWithPassword(path, s, force: force);
      if (!mounted) return;
      if (imported == null) return;
      if (!imported.success || imported.graph == null) {
        final detail = imported.errors.isNotEmpty
            ? imported.errors.join('\n')
            : (imported.error ?? '');
        showToast(
          context,
          zh ? '配置加载失败: $detail' : 'Load failed: $detail',
          type: ToastType.error,
        );
        return;
      }
      final graph = imported.graph!;
      _pushUndo();
      setState(() {
        _nodes.clear();
        _nodes.addAll(graph.nodes);
        _connections.clear();
        _connections.addAll(graph.connections);
        _logicBlocks.clear();
        _logicBlocks.addAll(graph.logicBlocks);
        _selectedNodeIds.clear();
        _lastSelectedId = null;
      });
      showToast(
        context,
        zh ? '已加载 ${_nodes.length} 个节点' : 'Loaded ${_nodes.length} nodes',
        type: ToastType.success,
      );
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          zh ? '加载失败: $e' : 'Load failed: $e',
          type: ToastType.error,
        );
      }
    }
  }

  Future<bool> _onWillPop() async {
    if (_mobileAiVisible.value) {
      _closeMobileAi();
      return false;
    }
    if (_nodes.isEmpty) return true;
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(context.read<AppState>().config.language);
    final result = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => AppAlertDialog(
        // 不写 shape：继承主题 dialogTheme（圆角 22 + 0.6 描边）。
        // 原先写死 BorderRadius.circular(16)，两个问题叠在一起：
        //   1. 比全应用其它对话框少 6px 圆角，同一个应用里两种圆角；
        //   2. RoundedRectangleBorder 的 side 默认是 none，会**把主题那条细描边
        //      一并抹掉** —— 半透明玻璃底上没有了描边，边界直接糊进壁纸，
        //      视觉上就成了「圆角没生效 / 是个方形块」。
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 20, color: scheme.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.isZh ? '放弃更改?' : 'Discard changes?',
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        // 副标题与正文同一档小字（13 + 1.4 行距）：原来靠主题默认字号（22），
        // 比全应用其它对话框的正文大一截，破窗感明显。
        content: Text(
          s.isZh ? '你有未保存的更改，确定要退出吗？' : 'You have unsaved changes. Discard?',
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: scheme.onSurfaceVariant,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          // 破坏性动作统一 error 色实心（与任务卡「移除」、项目页删除同一约定）；
          // 原先它是主题主色实心按钮，和「保存」这类正向动作长得一模一样。
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.isZh ? '放弃' : 'Discard'),
          ),
        ],
      ),
    );
    if (result == true) _clearDraft();
    return result ?? false;
  }

  Offset _screenToCanvas(Offset screen) {
    final inv = _inverseTransform; // 缓存的逆矩阵，避免每次调用重复求逆
    final x =
        inv.storage[0] * screen.dx +
        inv.storage[4] * screen.dy +
        inv.storage[12];
    final y =
        inv.storage[1] * screen.dx +
        inv.storage[5] * screen.dy +
        inv.storage[13];
    // 逆变换给出的是世界框（IV 子空间）坐标；画布坐标原点固定在世界(0,0)，
    // 需加回世界框左上角偏移
    return Offset(x + _world.left, y + _world.top);
  }

  // ── 缩放/整理/定位 ──

  void _zoomTo(double newScale) {
    final rb = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (rb == null) return;
    final viewCenter = rb.size.center(Offset.zero);
    final canvasCenter = _screenToCanvas(viewCenter);
    final clamped = newScale.clamp(0.3, 2.0);
    _transformCtrl.value = Matrix4.identity()
      ..translateByDouble(viewCenter.dx, viewCenter.dy, 0, 1)
      ..scaleByDouble(clamped, clamped, 1, 1)
      ..translateByDouble(
        -canvasCenter.dx + _world.left,
        -canvasCenter.dy + _world.top,
        0,
        1,
      );
  }

  void _zoomToFit() {
    if (_nodes.isEmpty) return;
    final rb = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (rb == null) return;
    final viewSize = rb.size;
    double minX = double.infinity, minY = double.infinity;
    double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final n in _nodes) {
      if (n.x < minX) minX = n.x;
      if (n.y < minY) minY = n.y;
      if (n.x + _totalNodeWidth(n) > maxX) maxX = n.x + _totalNodeWidth(n);
      if (n.y + _nodeHeight(n) > maxY) maxY = n.y + _nodeHeight(n);
    }
    final contentW = maxX - minX + 80;
    final contentH = maxY - minY + 80;
    final scale = math
        .min(viewSize.width / contentW, viewSize.height / contentH)
        .clamp(0.3, 2.0);
    final cx = (minX + maxX) / 2;
    final cy = (minY + maxY) / 2;
    _transformCtrl.value = Matrix4.identity()
      ..translateByDouble(viewSize.width / 2, viewSize.height / 2, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-cx + _world.left, -cy + _world.top, 0, 1);
  }

  // ── 画布导航辅助（小地图 / 缩放读数共用）──

  /// 把某个画布坐标点移到视口正中（保持当前缩放）。
  void _centerOnCanvasPoint(Offset canvasPoint) {
    final rb = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (rb == null) return;
    final viewCenter = rb.size.center(Offset.zero);
    _transformCtrl.value = Matrix4.identity()
      ..translateByDouble(viewCenter.dx, viewCenter.dy, 0, 1)
      ..scaleByDouble(_currentScale, _currentScale, 1, 1)
      ..translateByDouble(
        -canvasPoint.dx + _world.left,
        -canvasPoint.dy + _world.top,
        0,
        1,
      );
  }

  /// 当前视口在画布坐标系里覆盖的矩形。
  Rect _visibleCanvasRect(Size viewSize) {
    if (viewSize.isEmpty) return Rect.zero;
    final inv = _inverseTransform;
    final tl = MatrixUtils.transformPoint(inv, Offset.zero);
    final br = MatrixUtils.transformPoint(
      inv,
      Offset(viewSize.width, viewSize.height),
    );
    return Rect.fromPoints(
      tl + Offset(_world.left, _world.top),
      br + Offset(_world.left, _world.top),
    );
  }

  /// 全图内容包围盒（节点 ∪ 逻辑块，各留 40px 余量）。空图给一个默认视野，
  /// 否则小地图的投影比例会除到 0 / 无穷。
  Rect _graphContentBounds() {
    double minX = double.infinity, minY = double.infinity;
    double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final n in _nodes) {
      minX = math.min(minX, n.x);
      minY = math.min(minY, n.y);
      maxX = math.max(maxX, n.x + _totalNodeWidth(n));
      maxY = math.max(maxY, n.y + _nodeHeight(n));
    }
    for (final b in _logicBlocks) {
      minX = math.min(minX, b.x);
      minY = math.min(minY, b.y);
      maxX = math.max(maxX, b.x + b.width);
      maxY = math.max(maxY, b.y + b.height);
    }
    if (!minX.isFinite || !minY.isFinite || maxX <= minX || maxY <= minY) {
      return Rect.fromCenter(center: _spawnCenter, width: 1200, height: 800);
    }
    return Rect.fromLTRB(minX - 40, minY - 40, maxX + 40, maxY + 40);
  }

  /// 拖动吸附：把 [value]（画布坐标）就近对齐到 [_gridStep]，返回需要补的修正量。
  /// 关闭吸附时恒为 0 —— 调用点不必分叉。
  double _snapAdjust(double value) {
    if (!context.read<AppState>().config.nodeSnap) return 0;
    return (value / _gridStep).round() * _gridStep - value;
  }

  // ── 节点拖动（普通节点 / 逻辑门 / 逻辑门中心）三条路径共用 ──
  //
  // 原来三处各自内联 8 行相同逻辑，加吸附时若只改一处就会「有的节点吸、有的不吸」。
  //
  // 拖动期间**不写模型**：位移只进 _dragDeltas，由节点的 Positioned 与连线层
  // 局部订阅重绘；松手才一次性提交 —— 这是本编辑器维持 60fps 的关键前提。

  /// 开始拖动。[anchorId] 是被用户实际抓住的那个节点（吸附基准）。
  void _beginNodeDrag(String anchorId) {
    _pushUndo();
    _dragAnchorId = anchorId;
    _dragRaw = Offset.zero;
    _dragDeltas.value = {
      for (final n in _nodes)
        if (_selectedNodeIds.contains(anchorId)
            ? _selectedNodeIds.contains(n.id)
            : n.id == anchorId)
          n.id: Offset.zero,
    };
  }

  /// 拖动中。[screenDelta] 是屏幕坐标增量，先按当前缩放折回画布坐标。
  void _onDragMove(Offset screenDelta) {
    final cur = _dragDeltas.value;
    if (cur == null || cur.isEmpty) return;
    final scale = _transformCtrl.value.getMaxScaleOnAxis();
    _dragRaw += Offset(screenDelta.dx / scale, screenDelta.dy / scale);
    final anchor = _dragAnchorId == null
        ? null
        : _nodes.where((n) => n.id == _dragAnchorId).firstOrNull;
    // 吸附修正只由锚点算一次，再整体施加给所有被拖节点：多选拖动时相对间距
    // 得以保持（各吸各的会把等距的一排节点挤到一起）。
    final target = anchor == null
        ? _dragRaw
        : _dragRaw +
              Offset(
                _snapAdjust(anchor.x + _dragRaw.dx),
                _snapAdjust(anchor.y + _dragRaw.dy),
              );
    _dragDeltas.value = {for (final id in cur.keys) id: target};
  }

  /// 结束拖动：把累计位移提交到模型，清空吸附基准。
  void _endNodeDrag() {
    final deltas = _dragDeltas.value;
    _dragDeltas.value = null;
    _dragAnchorId = null;
    _dragRaw = Offset.zero;
    if (deltas == null || deltas.isEmpty) return;

    // [FIX B5] 拖动落点落在某个逻辑块虚框内的节点，自动加入该块。
    //
    // 背景：LogicBlock.childNodeIds 只在建块时一次性算定，之后**只会**因删除节点
    // 而缩小（见 _purgeDeletedFromLogicBlocks），没有任何"拖进框就加入"的逻辑。
    // 于是把节点拖进虚线框后：框视觉上包住了它，执行时却不参与该块的重复/条件 ——
    // 用户完全看不出来。这里按「节点中心落在框内」补齐成员关系，并 toast 告知。
    //
    // 已在别的块里的节点不抢（一个节点只能属于一个块）；整块拖动时成员已全部在
    // 块内，_adopt 自然为空，不会误伤。
    final moved = <(PipelineNode, Offset)>[
      for (final n in _nodes)
        if (deltas[n.id] != null) (n, deltas[n.id]!),
    ];
    final adopt = <String, LogicBlock>{};
    for (final (n, d) in moved) {
      // 只认「真的被拖动过」的节点：单击节点会产生一个 Offset.zero 的位移项，
      // 不加这道判断的话「点一下节点」就会把它收编进所在框 —— 点击不该改图。
      if (d.distance < 0.5) continue;
      if (_logicBlocks.any((b) => b.childNodeIds.contains(n.id))) continue;
      final cx = n.x + d.dx + _totalNodeWidth(n) / 2;
      final cy = n.y + d.dy + _nodeHeight(n) / 2;
      final target = _logicBlocks
          .where(
            (b) =>
                cx >= b.x &&
                cx <= b.x + b.width &&
                cy >= b.y &&
                cy <= b.y + b.height,
          )
          .firstOrNull;
      if (target != null) adopt[n.id] = target;
    }

    // 先压撤销栈（必须在修改模型之前），再落状态
    if (adopt.isNotEmpty) _pushUndo();
    setState(() {
      for (final (n, d) in moved) {
        n.x += d.dx;
        n.y += d.dy;
      }
      for (final e in adopt.entries) {
        e.value.childNodeIds.add(e.key);
      }
      // 虚框跟着框内节点走：拖动分组时框必须同步平移，否则「框住了什么」
      // 会与实际位置脱节。
      _recomputeLogicBlockRects();
    });
    if (adopt.isNotEmpty) {
      final names = adopt.values
          .map(
            (b) =>
                b.name.isNotEmpty ? b.name : logicBlockTypeLabel(b.type, true),
          )
          .toSet()
          .join('、');
      showToast(
        context,
        '${adopt.length} 个节点已加入逻辑块「$names」（可撤销）',
        type: ToastType.info,
      );
    }
    _markDirty();
  }

  void _autoLayout() {
    if (_nodes.isEmpty) return;
    _pushUndo();
    final adj = <String, List<String>>{};
    final inDeg = <String, int>{};
    for (final n in _nodes) {
      adj[n.id] = [];
      inDeg[n.id] = 0;
    }
    for (final c in _connections) {
      adj[c.fromNodeId]?.add(c.toNodeId);
      inDeg[c.toNodeId] = (inDeg[c.toNodeId] ?? 0) + 1;
    }
    // BFS topo layers
    final layers = <List<String>>[];
    var queue = [
      for (final n in _nodes)
        if (inDeg[n.id] == 0) n.id,
    ];
    final visited = <String>{};
    while (queue.isNotEmpty) {
      layers.add(queue);
      visited.addAll(queue);
      final next = <String>[];
      for (final id in queue) {
        for (final to in adj[id]!) {
          inDeg[to] = (inDeg[to] ?? 1) - 1;
          if (inDeg[to] == 0 && !visited.contains(to)) next.add(to);
        }
      }
      queue = next;
    }
    // Append any unvisited nodes (cycles/disconnected)
    final remaining = _nodes
        .where((n) => !visited.contains(n.id))
        .map((n) => n.id)
        .toList();
    if (remaining.isNotEmpty) layers.add(remaining);

    const gapX = 300.0;
    const gapY = 100.0;
    final startX = _spawnCenter.dx - (layers.length * gapX) / 2;
    setState(() {
      for (var col = 0; col < layers.length; col++) {
        final layer = layers[col];
        final startY = _spawnCenter.dy - (layer.length * (_nodeH + gapY)) / 2;
        for (var row = 0; row < layer.length; row++) {
          final node = _nodes.firstWhere((n) => n.id == layer[row]);
          node.x = startX + col * gapX;
          node.y = startY + row * (_nodeH + gapY);
        }
      }
    });
    _commitChange();
    WidgetsBinding.instance.addPostFrameCallback((_) => _zoomToFit());
  }

  void _goToSource(AppStrings s) {
    final startNodes = _nodes
        .where((n) => n.type == PipelineStepType.start && !n.isGate)
        .toList();
    if (startNodes.isEmpty) {
      showToast(
        context,
        s.isZh ? '没有源文件节点' : 'No source nodes',
        type: ToastType.info,
      );
      return;
    }
    final target = startNodes[_sourceAnchorIndex % startNodes.length];
    _sourceAnchorIndex++;
    final rb = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (rb == null) return;
    final viewCenter = rb.size.center(Offset.zero);
    final nodeCenterX = target.x + _totalNodeWFor(target.type) / 2;
    final nodeCenterY = target.y + _nodeH / 2;
    _transformCtrl.value = Matrix4.identity()
      ..translateByDouble(viewCenter.dx, viewCenter.dy, 0, 1)
      ..scaleByDouble(_currentScale, _currentScale, 1, 1)
      ..translateByDouble(
        -nodeCenterX + _world.left,
        -nodeCenterY + _world.top,
        0,
        1,
      );
    setState(() {
      _selectedNodeIds = {target.id};
      _lastSelectedId = target.id;
    });
  }

  // ── 右键菜单 ──

  void _startLogicBoxSelect(LogicBlockType type, AppStrings s) {
    setState(() {
      _isLogicBoxSelecting = true;
      _pendingLogicType = type;
      _selectedNodeIds.clear();
      _lastSelectedId = null;
    });
    showToast(
      context,
      s.isZh ? '请在画布中框选要包含的元素' : 'Box-select elements on canvas to include',
      type: ToastType.info,
    );
  }

  void _finishLogicBoxSelect(AppStrings s) {
    final type = _pendingLogicType;
    if (type == null) return;
    final validIds = _selectedNodeIds.where((id) {
      final n = _nodes.firstWhere(
        (n) => n.id == id,
        orElse: () => PipelineNode(id: '', type: PipelineStepType.start),
      );
      return n.id.isNotEmpty &&
          n.type != PipelineStepType.start &&
          n.type != PipelineStepType.output;
    }).toList();

    if (validIds.isEmpty) {
      setState(() {
        _isLogicBoxSelecting = false;
        _pendingLogicType = null;
      });
      showToast(
        context,
        s.isZh ? '未选中有效的处理元素' : 'No valid processing elements selected',
        type: ToastType.warning,
      );
      return;
    }

    // Check if any selected node is already in a logic block
    for (final block in _logicBlocks) {
      if (validIds.any((id) => block.childNodeIds.contains(id))) {
        setState(() {
          _isLogicBoxSelecting = false;
          _pendingLogicType = null;
        });
        showToast(
          context,
          s.isZh
              ? '选中的元素已在其他逻辑块中'
              : 'Selected elements are already in another logic block',
          type: ToastType.warning,
        );
        return;
      }
    }

    // Calculate bounding box of selected nodes
    double minX = double.infinity, minY = double.infinity;
    double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final id in validIds) {
      final n = _nodes.firstWhere((n) => n.id == id);
      minX = math.min(minX, n.x);
      minY = math.min(minY, n.y);
      maxX = math.max(maxX, n.x + _totalNodeWidth(n));
      maxY = math.max(maxY, n.y + _nodeHeight(n));
    }
    const padding = 20.0;

    // 只有循环类逻辑块才有「次数」可问。分组 / 条件直接创建 —— 它们的参数
    // （条件字段、比较方式、目标值）本来就在属性面板里调，弹一个次数框只会误导。
    final needsCount =
        type == LogicBlockType.loop || type == LogicBlockType.selectiveLoop;
    if (!needsCount) {
      _commitLogicBlock(
        type,
        validIds,
        minX,
        minY,
        maxX,
        maxY,
        padding,
        const {},
      );
      return;
    }

    _showLoopCountDialog(s).then((count) {
      if (count != null && count > 0) {
        _commitLogicBlock(type, validIds, minX, minY, maxX, maxY, padding, {
          'count': count,
        });
      } else {
        setState(() {
          _isLogicBoxSelecting = false;
          _pendingLogicType = null;
        });
      }
    });
  }

  /// 真正落一个逻辑块并结束框选态。[extraParams] 覆盖 [LogicBlockType] 的默认参数。
  ///
  /// 必须走 `_commitChange()`：它同步 `_currentPipelineGraph`（MCP 读取）并触发草稿
  /// 防抖保存 —— 删除逻辑块那条路径早已这么做，新建路径此前漏了，导致刚框出来的
  /// 逻辑块在 MCP 视角里不存在。
  void _commitLogicBlock(
    LogicBlockType type,
    List<String> childIds,
    double minX,
    double minY,
    double maxX,
    double maxY,
    double padding,
    Map<String, dynamic> extraParams,
  ) {
    final id = _uuid.v4();
    _pushUndo();
    setState(() {
      _logicBlocks.add(
        LogicBlock(
          id: id,
          type: type,
          childNodeIds: childIds,
          params: {..._defaultLogicParams(type), ...extraParams},
          x: minX - padding,
          y: minY - padding - 20,
          width: maxX - minX + padding * 2,
          height: maxY - minY + padding * 2 + 20,
        ),
      );
      _isLogicBoxSelecting = false;
      _pendingLogicType = null;
      _selectedNodeIds.clear();
    });
    _commitChange();
    _trackControlUsage(nodePickerBlockUsageKey(type.name), id);
  }

  /// 各类逻辑块的初始参数。
  ///
  /// 条件块预置「扩展名 = mp4，不满足则跳过」这一最常用形态：条件为空时
  /// `GraphExecutor._evalCondition` 对任何输入都不成立，整框静默白跑，
  /// 新建后必须让用户立刻看到一条能改的具体规则。
  static Map<String, dynamic> _defaultLogicParams(LogicBlockType type) =>
      switch (type) {
        LogicBlockType.loop => const {'countMode': 'count', 'count': 10},
        // [FIX B4] 默认模式改 'all'：'random' 尚未实现（执行层按全量跑），
        // 把它设为默认会让用户以为选了"每轮随机挑几个"，实际是"全部跑 N 遍"。
        LogicBlockType.selectiveLoop => const {
          'countMode': 'count',
          'count': 10,
          'mode': 'all',
        },
        LogicBlockType.group => const {'count': 1},
        LogicBlockType.condition => const {
          'count': 1,
          'condField': 'extension',
          'condOp': 'eq',
          'condValue': 'mp4',
          'condElse': 'skip',
        },
      };

  Future<int?> _showLoopCountDialog(AppStrings s) {
    int count = 10;
    final scheme = Theme.of(context).colorScheme;
    return showDialog<int>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => AppAlertDialog(
        title: Text(
          s.isZh ? '设置循环次数' : 'Set Loop Count',
          style: TextStyle(fontSize: 16, color: scheme.onSurface),
        ),
        content: TextFormField(
          initialValue: '10',
          autofocus: true,
          style: TextStyle(color: scheme.onSurface, fontSize: 14),
          decoration: InputDecoration(
            labelText: s.isZh ? '循环次数' : 'Loop Count',
            labelStyle: TextStyle(color: scheme.onSurfaceVariant),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          keyboardType: TextInputType.number,
          onChanged: (v) {
            count = int.tryParse(v) ?? 10;
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, count),
            child: Text(s.isZh ? '确定' : 'OK'),
          ),
        ],
      ),
    );
  }

  // ── 通用节点（跨 音/视频/图片，创建后在属性里选择媒体类型）──
  static const _genericTypes = nodePickerGenericTypes;
  static const _videoTypes = nodePickerVideoTypes;
  static const _audioTypes = nodePickerAudioTypes;
  static const _imageTypes = nodePickerImageTypes;
  static const _containerTypes = nodePickerContainerTypes;
  static const _allNodeTypes = [
    PipelineStepType.start,
    ..._genericTypes,
    ..._videoTypes,
    ..._audioTypes,
    ..._imageTypes,
    PipelineStepType.output,
  ];

  /// 当前画布源文件的媒体类型集合（容器模式取容器内文件的类型并集）。
  ///
  /// 单文件模式看扩展名（mp4→video / png→image / mp3→audio）。
  Set<MediaType> _sourceMediaTypes() {
    final info = widget.containerInfo;
    if (info != null && info.typeCounts.isNotEmpty) {
      final set = <MediaType>{
        for (final e in info.typeCounts.entries)
          if (e.value > 0) e.key,
      };
      if (set.isNotEmpty) return set;
    }
    return {detectMediaType(widget.video.filename)};
  }

  /// 跨媒体类型的「入口节点」：它们把一种媒体转成另一种，所以源媒体可用时，
  /// 也要把它们的产出类型一并放开（用户举例：视频源经「提取音频」后应当能用
  /// 整套音频节点）。
  ///
  /// 只登记可继续处理的文件产出；帧提取的批量目录不作为媒体类型入口。
  /// 频谱图与波形图产出单张图片，可继续连接图片处理或图片转视频。
  static const Map<PipelineStepType, MediaType> _crossTypeEntries = {
    PipelineStepType.extractAudio: MediaType.audio,
    PipelineStepType.imageToVideo: MediaType.video,
    PipelineStepType.audioSpectrum: MediaType.image,
    PipelineStepType.audioWaveform: MediaType.image,
  };

  /// 将跨类型入口迭代到闭包，再展示输入类型可达的节点。
  /// 例如视频 → 提取音频 → 频谱图/波形图 → 图片处理，支持多步转换。
  Set<PipelineStepType> _availableTypes() {
    final usable = <MediaType>{..._sourceMediaTypes()};
    var expanded = true;
    while (expanded) {
      expanded = false;
      for (final entry in _crossTypeEntries.entries) {
        final step = PipelineNode(id: '', type: entry.key);
        if (step.inputTypes.any(usable.contains) && usable.add(entry.value)) {
          expanded = true;
        }
      }
    }
    final out = <PipelineStepType>{
      PipelineStepType.start,
      PipelineStepType.output,
    };
    for (final t in _allNodeTypes) {
      if (t == PipelineStepType.start || t == PipelineStepType.output) continue;
      // 通用节点的媒体类型由属性选择（未选时 inputTypes 为空集），不受源媒体约束，恒可用
      if (PipelineNode.genericMediaTypes.contains(t)) {
        out.add(t);
        continue;
      }
      if (PipelineNode(id: '', type: t).inputTypes.any(usable.contains)) {
        out.add(t);
      }
    }
    return out;
  }

  /// 「全部元素」菜单与工具箱要展示的类型（开启「显示可用」时按媒体类型过滤）。
  List<PipelineStepType> _visibleNodeTypes() {
    if (!_showOnlyAvailable) return _allNodeTypes;
    final avail = _availableTypes();
    return [
      for (final t in _allNodeTypes)
        if (avail.contains(t)) t,
    ];
  }

  List<PipelineStepType> _top5Types() {
    final counts = context.read<AppState>().config.nodeUsageCount;
    final sorted = List<PipelineStepType>.from(_allNodeTypes)
      ..sort((a, b) => (counts[b.name] ?? 0).compareTo(counts[a.name] ?? 0));
    final top = sorted.take(5).toList();
    if (!top.contains(PipelineStepType.start)) top[4] = PipelineStepType.start;
    if (!top.contains(PipelineStepType.output)) {
      final idx = top.indexWhere(
        (t) => t != PipelineStepType.start && (counts[t.name] ?? 0) == 0,
      );
      if (idx >= 0) {
        top[idx] = PipelineStepType.output;
      } else {
        top[3] = PipelineStepType.output;
      }
    }
    return top;
  }

  void _showCanvasMenu(Offset screenPos) {
    final s = AppStrings.of(context.read<AppState>().config.language);
    final scheme = Theme.of(context).colorScheme;
    final canvasPos = _screenToCanvas(screenPos);
    final top5 = _top5Types();

    // 条目内容：色块图标 + 名称 + 媒体标签。名称用 Flexible+ellipsis，
    // 配合菜单宽度约束避免长标签把菜单撑得极宽（PC 端曾出现该问题）。
    Widget rowFor(PipelineStepType t) {
      final dummy = PipelineNode(id: '', type: t);
      return Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: _nodeColor(t, scheme),
              borderRadius: BorderRadius.circular(5),
            ),
            child: TablerIcon(_stepIcon(t), size: 13, color: scheme.onSurface),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              s.isZh ? dummy.label : dummy.labelEn,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (dummy.mediaTag.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(
              dummy.mediaTag,
              style: TextStyle(fontSize: 9, color: scheme.outline),
            ),
          ],
        ],
      );
    }

    AnimatedMenuEntry<PipelineStepType> makeItem(PipelineStepType t) =>
        AnimatedMenuEntry<PipelineStepType>(value: t, child: rowFor(t));

    /// 动作行：没有返回值，点完自己干活（先关菜单再执行，否则 setState 会
    /// 重建出菜单底下的旧画面）。这类行原来只有「全部元素...」一条，
    /// 现在把全选/粘贴/整理/适配也放进来 —— 空白处右键就是最顺手的入口。
    AnimatedMenuEntry<PipelineStepType> actionRow(
      IconData icon,
      String label,
      VoidCallback run, {
      Color? color,
    }) {
      final c = color ?? scheme.onSurface;
      return AnimatedMenuEntry<PipelineStepType>(
        onTap: () {
          Navigator.pop(context);
          run();
        },
        child: Row(
          children: [
            Icon(icon, size: 16, color: c),
            const SizedBox(width: 8),
            Text(label, style: TextStyle(fontSize: 13, color: c)),
          ],
        ),
      );
    }

    // 两级菜单都走 showAnimatedMenu：带淡入+缩放动画，宽度受约束。
    // 「全部元素...」不再用内嵌 PopupMenuButton（此前 offset: Offset(200,0)
    // 在桌面端会把二级菜单甩到很远且宽度不受控），改为关闭一级菜单后在
    // 同一位置弹出完整列表。
    showAnimatedMenu<PipelineStepType>(
      context: context,
      position: screenPos,
      items: [
        ...top5.map(makeItem),
        const AnimatedMenuEntry<PipelineStepType>.divider(),
        actionRow(Icons.more_horiz, s.isZh ? '全部元素...' : 'All elements...', () {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _showCanvasNodePicker(canvasPos);
          });
        }, color: scheme.outline),
        const AnimatedMenuEntry<PipelineStepType>.divider(),
        actionRow(
          Icons.select_all,
          s.isZh ? '全选' : 'Select all',
          _selectAllNodes,
        ),
        if (_hasClipboard)
          actionRow(
            Icons.content_paste,
            s.isZh
                ? '粘贴 (${_clipNodes.length})'
                : 'Paste (${_clipNodes.length})',
            () => _pasteNodes(atCanvas: canvasPos),
          ),
        const AnimatedMenuEntry<PipelineStepType>.divider(),
        actionRow(
          Icons.auto_fix_high,
          s.isZh ? '自动整理' : 'Auto arrange',
          _autoLayout,
        ),
        actionRow(
          Icons.fit_screen_outlined,
          s.isZh ? '适应画布' : 'Fit to canvas',
          _zoomToFit,
        ),
      ],
    ).then((type) {
      if (type != null) _addNodeAt(type, canvasPos);
    });
  }

  void _updateToolbox(VoidCallback change) {
    setState(change);
    _canvasPickerSetState?.call(() {});
  }

  Future<void> _showCanvasNodePicker(Offset canvasPos) async {
    try {
      await showDialog<void>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (dialogContext) => Consumer<AppState>(
          builder: (dialogContext, state, _) => StatefulBuilder(
            builder: (dialogContext, updateDialog) {
              _canvasPickerSetState = updateDialog;
              _nodePickerUsage = Map<String, int>.unmodifiable(
                state.config.nodeUsageCount,
              );
              final s = AppStrings.of(state.config.language);
              final scheme = Theme.of(dialogContext).colorScheme;
              return AppAlertDialog(
                key: const ValueKey('node-picker-dialog'),
                insetPadding: const EdgeInsets.all(16),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                title: Text(s.isZh ? '选择节点类型' : 'Choose a node category'),
                content: SizedBox(
                  width: 420,
                  height: math.min(
                    600,
                    MediaQuery.sizeOf(dialogContext).height * 0.7,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildToolboxSearch(scheme, s, dense: false),
                        _buildToolboxBody(
                          scheme,
                          s,
                          dense: false,
                          atCanvas: canvasPos,
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(
                      MaterialLocalizations.of(dialogContext).closeButtonLabel,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    } finally {
      _canvasPickerSetState = null;
    }
  }

  void _showNodeMenu(Offset screenPos, String nodeId) {
    final s = AppStrings.of(context.read<AppState>().config.language);
    final errorColor = Theme.of(context).colorScheme.error;
    final multiSelected =
        _selectedNodeIds.length > 1 && _selectedNodeIds.contains(nodeId);

    Widget row(
      IconData icon,
      String label, {
      Color? color,
      bool flexible = false,
    }) {
      final c = color ?? Theme.of(context).colorScheme.onSurface;
      final text = Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: c),
      );
      return Row(
        children: [
          Icon(icon, size: 16, color: c),
          const SizedBox(width: 6),
          if (flexible) Flexible(child: text) else text,
        ],
      );
    }

    showAnimatedMenu<String>(
      context: context,
      position: screenPos,
      items: [
        // 移动端没有 Ctrl+C/V，长按节点菜单是唯一的复制入口
        AnimatedMenuEntry<String>(
          value: 'copy',
          child: row(
            Icons.content_copy,
            multiSelected
                ? (s.isZh
                      ? '复制选中 (${_selectedNodeIds.length}个)'
                      : 'Copy Selected (${_selectedNodeIds.length})')
                : (s.isZh ? '复制节点' : 'Copy Node'),
            flexible: true,
          ),
        ),
        if (_hasClipboard)
          AnimatedMenuEntry<String>(
            value: 'paste',
            child: row(
              Icons.content_paste,
              s.isZh
                  ? '粘贴 (${_clipNodes.length})'
                  : 'Paste (${_clipNodes.length})',
              flexible: true,
            ),
          ),
        AnimatedMenuEntry<String>(
          value: 'delete',
          child: row(
            Icons.delete_outline,
            s.isZh ? '删除节点' : 'Delete Node',
            color: errorColor,
          ),
        ),
        if (multiSelected)
          AnimatedMenuEntry<String>(
            value: 'delete_selected',
            child: row(
              Icons.delete_sweep_outlined,
              s.isZh
                  ? '删除选中 (${_selectedNodeIds.length}个)'
                  : 'Delete Selected (${_selectedNodeIds.length})',
              color: errorColor,
              flexible: true,
            ),
          ),
      ],
    ).then((action) {
      if (action == 'delete') {
        _deleteNode(nodeId);
      } else if (action == 'delete_selected') {
        _deleteSelectedNodes();
      } else if (action == 'copy') {
        _ensureNodeSelected(nodeId);
        _copySelectedNodes();
      } else if (action == 'paste') {
        _pasteNodes(atCanvas: _screenToCanvas(screenPos));
      }
    });
  }

  /// 右键/长按某个节点时，若它不在当前选区里就先把它变成唯一选中。
  /// 否则「对着 A 点复制」会把别处选中的 B、C 复制走。
  void _ensureNodeSelected(String nodeId) {
    if (_selectedNodeIds.contains(nodeId)) return;
    setState(() {
      _selectedNodeIds = {nodeId};
      _lastSelectedId = nodeId;
      _selectedLogicBlockId = null;
    });
  }

  // ── 构建步骤编辑器 ──

  String? _resolveSourceImagePath(PipelineNode node) {
    final visited = <String>{};
    String? trace(String nodeId) {
      if (visited.contains(nodeId)) return null;
      visited.add(nodeId);
      for (final conn in _connections.where((c) => c.toNodeId == nodeId)) {
        final srcIdx = _nodes.indexWhere((n) => n.id == conn.fromNodeId);
        if (srcIdx < 0) continue;
        final src = _nodes[srcIdx];
        if (src.type == PipelineStepType.start &&
            src.outputType == MediaType.image) {
          return widget.video.filepath;
        }
        final result = trace(src.id);
        if (result != null) return result;
      }
      return null;
    }

    return trace(node.id);
  }

  String? _resolveUpstreamExtension(PipelineNode node) {
    final visited = <String>{};
    String? trace(String nodeId) {
      if (visited.contains(nodeId)) return null;
      visited.add(nodeId);
      for (final conn in _connections.where((c) => c.toNodeId == nodeId)) {
        final srcIdx = _nodes.indexWhere((n) => n.id == conn.fromNodeId);
        if (srcIdx < 0) continue;
        final src = _nodes[srcIdx];
        if (src.type == PipelineStepType.audioConvert) {
          return src.params['output_format'] as String? ?? 'm4a';
        }
        if (src.type == PipelineStepType.imageConvert) {
          return src.params['output_format'] as String? ?? 'png';
        }
        if (src.type == PipelineStepType.imageCompress) {
          final fmt = (src.params['output_format'] as String? ?? 'keep')
              .toLowerCase();
          if (fmt != 'keep') return fmt == 'jpeg' ? 'jpg' : fmt;
        }
        final result = trace(src.id);
        if (result != null) return result;
      }
      return null;
    }

    return trace(node.id);
  }

  Widget _buildStepEditor(PipelineNode node, bool isZh) {
    // 任何参数编辑变化都会触发自动保存草稿（不持久化到父组件）
    void onChanged() {
      setState(() {});
      _markDirty();
    }

    final v = widget.video;

    // 逻辑门节点：显示门信息编辑器（符号、说明、输入输出）
    if (node.isGate && node.gate != null) {
      if (node.gate == LogicGateType.timeTrigger) {
        return _buildTimeTriggerEditor(node, isZh);
      }
      if (node.gate == LogicGateType.random ||
          node.gate == LogicGateType.filenameMatch ||
          node.gate == LogicGateType.extensionMatch) {
        return _buildConditionGateEditor(node, isZh);
      }
      return _buildGateInfoEditor(node, isZh);
    }

    Widget editor;
    switch (node.type) {
      case PipelineStepType.plugin:
        return PluginStepEditor(node: node, isZh: isZh, onChanged: onChanged);
      case PipelineStepType.start:
        if (widget.containerInfo != null) {
          final cName = widget.containerInfo!.name;
          final cCount = widget.containerInfo!.fileCount;
          final cs = Theme.of(context).colorScheme;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Container(
                  width: double.infinity,
                  height: 80,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer.withAlpha(60),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.folder_special, size: 32, color: cs.primary),
                      const SizedBox(height: 4),
                      Text(
                        cName,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      Text(
                        '$cCount ${isZh ? "个文件" : "files"}',
                        style: TextStyle(fontSize: 11, color: cs.outline),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_thumbPath != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    File(_thumbPath!),
                    width: double.infinity,
                    height: 140,
                    // 缩略图按显示高度 3x 封顶解码（1080p 源 ~8MB/张）
                    cacheWidth: 720,
                    fit: widget.video.fileMediaType == MediaType.audio
                        ? BoxFit.contain
                        : BoxFit.cover,
                  ),
                ),
              )
            else if (_isAudioNoCover)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Container(
                  width: double.infinity,
                  height: 100,
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest.withAlpha(80),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.music_note,
                    size: 48,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            StartStepEditor(
              filename: v.filename,
              resolution: v.resolution,
              durationStr: v.durationStr,
              sizeMb: v.sizeMb,
              codec: v.codec,
              pixFmt: v.pixFmt,
              audioCodec: v.audioCodec,
              audioChannels: v.audioChannels,
              isZh: isZh,
            ),
          ],
        );
      case PipelineStepType.output:
        final resolvedExt = _resolveUpstreamExtension(node);
        return OutputStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
          sourceFilename: resolvedExt != null
              ? v.filename.replaceAll(RegExp(r'\.[^.]+$'), '.$resolvedExt')
              : v.filename,
          defaultOutputDir: context.read<AppState>().config.defaultOutputDir,
        );
      case PipelineStepType.avProcess:
        editor = AvProcessStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.subtitle:
        editor = SubtitleStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
          embeddedSubtitles: v.subtitles,
        );
      case PipelineStepType.clip:
        editor = ClipStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          videoPath: v.filepath,
          videoDuration: v.duration,
          isZh: isZh,
        );
      case PipelineStepType.frame:
        editor = FrameStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          videoPath: v.filepath,
          videoDuration: v.duration,
          isZh: isZh,
        );
      case PipelineStepType.speed:
        editor = SpeedStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageConvert:
        editor = ImageConvertStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioConvert:
        editor = AudioConvertStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioQuality:
        editor = AudioQualityStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioSpeed:
        editor = AudioSpeedStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioVolume:
        editor = AudioVolumeStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioCompressor:
        editor = AudioCompressorStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioMetadata:
        editor = AudioMetadataStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.extractAudio:
        editor = ExtractAudioStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
          videoPath: v.filepath,
          videoDuration: v.duration,
        );
      case PipelineStepType.concatMedia:
        editor = ConcatMediaStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
          containerFileCount: widget.containerInfo?.fileCount ?? 0,
        );
      case PipelineStepType.imageToVideo:
        editor = ImageToVideoStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
          containerFileCount: widget.containerInfo?.fileCount ?? 0,
        );
      case PipelineStepType.imageCrop:
        editor = ImageCropStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
          sourceImagePath: _resolveSourceImagePath(node),
        );
      case PipelineStepType.imageRotate:
        editor = ImageRotateStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageScale:
        editor = ImageScaleStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageBrightness:
        editor = ImageBrightnessStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageNoise:
        editor = ImageNoiseStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageSharpen:
        editor = ImageSharpenStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageDenoise:
        editor = ImageDenoiseStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageChannelExtract:
        editor = ImageChannelExtractStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.videoCrop:
        editor = VideoCropStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
          videoPath: v.filepath,
          videoWidth: v.width,
          videoHeight: v.height,
          fps: v.fps,
        );
      case PipelineStepType.videoFilter:
        editor = VideoFilterStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.videoGeometry:
        editor = VideoGeometryStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.videoOverlay:
        editor = VideoOverlayStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioFade:
        editor = AudioFadeStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioSpectrum:
        editor = AudioSpectrumStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioWaveform:
        editor = AudioWaveformStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioReverse:
        editor = AudioReverseStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.videoReverse:
        editor = VideoReverseStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioEqualizer:
        editor = AudioEqualizerStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.videoFade:
        editor = VideoFadeStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageAdjust:
        editor = ImageAdjustStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.imageCompress:
        editor = ImageCompressStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioNormalize:
        editor = AudioNormalizeStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioNoiseGate:
        editor = AudioNoiseGateStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.videoFrameRate:
        editor = VideoFrameRateStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioDenoise:
        editor = AudioDenoiseStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.audioSilenceTrim:
        editor = AudioSilenceTrimStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.videoDeinterlace:
        editor = VideoDeinterlaceStepEditor(
          key: ValueKey(node.id),
          params: node.params,
          onChanged: onChanged,
          isZh: isZh,
        );
      case PipelineStepType.metadataStrip:
      case PipelineStepType.mediaConvert:
      case PipelineStepType.mediaScale:
      case PipelineStepType.mediaCrop:
      case PipelineStepType.mediaRotate:
      case PipelineStepType.mediaColor:
      case PipelineStepType.mediaSharpen:
      case PipelineStepType.mediaOverlay:
        // 通用节点：媒体类型必选（属性面板顶部选择器），按类型复用既有编辑器
        editor = GenericMediaStepEditor(
          key: ValueKey(node.id),
          node: node,
          onChanged: onChanged,
          isZh: isZh,
          videoPath: v.filepath,
          videoDuration: v.duration,
          videoWidth: v.width,
          videoHeight: v.height,
          fps: v.fps,
          sourceImagePath: _resolveSourceImagePath(node),
        );
      case PipelineStepType.unknown:
        // 新版 .fppx 强制导入的未知节点：不可编辑参数，仅显示类型 ID
        final cs2 = Theme.of(context).colorScheme;
        editor = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs2.surfaceContainerHighest.withAlpha(60),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.help_outline, size: 16, color: cs2.outline),
                  const SizedBox(width: 6),
                  Text(
                    isZh ? '未知节点类型' : 'Unknown node type',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: cs2.onSurface,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                isZh
                    ? '节点类型 ID: ${node.unknownTypeId ?? '?'}'
                    : 'Node type ID: ${node.unknownTypeId ?? '?'}',
                style: TextStyle(fontSize: 12, color: cs2.outline),
              ),
              const SizedBox(height: 4),
              Text(
                isZh
                    ? '可编辑/保存/导出此配置，但不能用于转码任务'
                    : 'Editable/savable/exportable, but cannot run tasks',
                style: TextStyle(
                  fontSize: 11,
                  color: cs2.outline.withAlpha(180),
                ),
              ),
            ],
          ),
        );
    }

    // Wrap with container file-selection header + node naming/coloring footer
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Container file selection (only in container mode with >= 2 matching files)
        if (widget.containerInfo != null &&
            node.params.containsKey('container_file_select'))
          _buildFileSelectHeader(node, isZh, cs, onChanged),
        editor,
        // Node naming & color (not for preview)
        if (node.id != '__preview__')
          _buildNodeCustomSection(node, isZh, cs, onChanged),
      ],
    );
  }

  Widget _buildFileSelectHeader(
    PipelineNode node,
    bool isZh,
    ColorScheme cs,
    VoidCallback onChanged,
  ) {
    final mode = node.params['container_file_select'] as String? ?? 'all';
    final selectedIndices =
        node.params['container_selected_indices'] as String? ?? '';
    final fileCount = widget.containerInfo!.fileCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cs.primaryContainer.withAlpha(40),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cs.primary.withAlpha(60)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.filter_list, size: 14, color: cs.primary),
                const SizedBox(width: 6),
                Text(
                  isZh
                      ? '文件选择 ($fileCount 个可用)'
                      : 'File Selection ($fileCount available)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: 'all',
                  label: Text(
                    isZh ? '全部处理' : 'All',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                ButtonSegment(
                  value: 'select',
                  label: Text(
                    isZh ? '指定文件' : 'Select',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
              selected: {mode},
              onSelectionChanged: (s) {
                setState(() => node.params['container_file_select'] = s.first);
                onChanged();
              },
            ),
            if (mode == 'select') ...[
              const SizedBox(height: 8),
              TextFormField(
                key: ValueKey('${node.id}_selected_indices'),
                initialValue: selectedIndices,
                decoration: InputDecoration(
                  hintText: isZh ? '输入编号，如: 1,3,5' : 'e.g. 1,3,5',
                  hintStyle: TextStyle(color: cs.outline, fontSize: 11),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                style: TextStyle(fontSize: 12, color: cs.onSurface),
                onChanged: (v) {
                  node.params['container_selected_indices'] = v;
                  onChanged();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNodeCustomSection(
    PipelineNode node,
    bool isZh,
    ColorScheme cs,
    VoidCallback onChanged,
  ) {
    final nodeName = node.params['node_name'] as String? ?? '';
    final nodeColorVal = node.params['node_color'] as int?;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withAlpha(40),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isZh ? '自定义' : 'Custom',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: cs.outline,
              ),
            ),
            const SizedBox(height: 6),
            TextFormField(
              key: ValueKey('${node.id}_node_name'),
              initialValue: nodeName,
              decoration: InputDecoration(
                labelText: isZh ? '节点名称' : 'Node Name',
                labelStyle: TextStyle(fontSize: 11, color: cs.outline),
                hintText: isZh ? '可选，显示在节点右下角' : 'Optional, shown bottom-right',
                hintStyle: TextStyle(fontSize: 10, color: cs.outline),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              style: TextStyle(fontSize: 12, color: cs.onSurface),
              onChanged: (v) {
                setState(() => node.params['node_name'] = v);
                onChanged();
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  isZh ? '颜色: ' : 'Color: ',
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
                const SizedBox(width: 4),
                for (final c in [
                  null,
                  0xFFEF4444,
                  0xFF3B82F6,
                  0xFF10B981,
                  0xFFF59E0B,
                  0xFF8B5CF6,
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          if (c == null) {
                            node.params.remove('node_color');
                          } else {
                            node.params['node_color'] = c;
                          }
                        });
                        onChanged();
                      },
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c != null
                              ? Color(c)
                              : cs.surfaceContainerHighest,
                          border: Border.all(
                            color:
                                nodeColorVal == c ||
                                    (c == null && nodeColorVal == null)
                                ? cs.onSurface
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: c == null
                            ? Icon(Icons.block, size: 10, color: cs.outline)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── Build ──

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = AppStrings.of(
      context.select<AppState, String>((st) => st.config.language),
    );
    final (pluginsEnabled, _) = context.select<AppState, (bool, int)>(
      (state) =>
          (state.config.pluginsEnabled, PluginNodeCatalog.instance.revision),
    );
    if (!pluginsEnabled && _toolboxCategory == NodePickerCategory.plugin) {
      _toolboxCategory = NodePickerCategory.video;
    }
    // Snapshot values so resetting or mutating the existing map also refreshes order.
    _nodePickerUsage = context.select<AppState, Map<String, int>>(
      (state) => Map<String, int>.unmodifiable(state.config.nodeUsageCount),
    );

    // 自绘 CSD 统一走 WindowChrome：Linux 上它给内容整体下移 36px 并补窗口
    // 按钮 / 四边缩放热区，非 Linux 是 no-op。必须放在 _withWallpaper **里面**：
    // 壁纸铺满整窗（含标题栏区域），而 WindowChrome 的玻璃标题栏要能采样到壁纸。
    //
    // 旧实现是本页自己 Stack 一条 36px 标题栏盖在内容上，再在 _buildBody 里手工
    // 垫 36px —— 两处各自维护高度，AI 抽屉 / 右侧面板就可能被标题栏压住；而且
    // 二级路由页（本页）会与主窗口标题栏叠出两条。现在高度只有 WindowChrome
    // 一个来源（见 _buildBody 的 topPad 归零）。
    final nav = Navigator.of(context);
    return OverlayPortal(
      controller: _mobileAiPortal,
      overlayChildBuilder: _buildMobileAiOverlay,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          final nav = Navigator.of(context);
          if (await _onWillPop()) nav.pop();
        },
        child: _withWallpaper(
          context,
          WindowChrome(
            // 返回键与旧 CSD 左键行为一致：先走 _onWillPop 的未保存确认。
            onBack: () async {
              if (await _onWillPop()) nav.pop();
            },
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: Column(
                children: [
                  if (Platform.isWindows && !isMobilePlatform)
                    _buildWindowsTopBar(scheme, s),
                  Expanded(child: _buildBody(scheme, s)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWindowsTopBar(ColorScheme scheme, AppStrings s) {
    final title = Text(
      s.isZh
          ? '编辑: ${widget.video.filename}'
          : 'Edit: ${widget.video.filename}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    Future<void> back() async {
      final nav = Navigator.of(context);
      if (await _onWillPop()) nav.pop();
    }

    return AdaptiveTopBar(
      expandedBuilder: (_) => GlassTopBar(
        title: Row(
          children: [
            BackButton(onPressed: back),
            Expanded(child: title),
          ],
        ),
        actions: [
          if (context.read<AppState>().config.aiEnabled)
            withoutAppTextScale(context, _buildTopAiBar(scheme, s)),
          IconButton(
            icon: const Icon(Icons.file_upload_outlined, size: 20),
            tooltip: s.isZh ? '导出配置' : 'Export Config',
            onPressed: _nodes.isEmpty ? null : () => _exportConfig(s),
          ),
          IconButton.filled(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined, size: 18),
            tooltip: s.save,
            style: _saveButtonStyle(scheme),
          ),
        ],
      ),
      compactBuilder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MobileSubPageTopBar(
            title: title,
            onBack: back,
            inlineActionLimit: 2,
            actions: [
              MobileGlassPillAction(
                color: scheme.onSurface,
                icon: Icons.file_upload_outlined,
                tooltip: s.isZh ? '导出配置' : 'Export Config',
                onTap: _nodes.isEmpty ? null : () => _exportConfig(s),
              ),
              MobileGlassPillAction(
                color: scheme.onSurface,
                icon: Icons.save_outlined,
                tooltip: s.save,
                onTap: _save,
              ),
            ],
          ),
          if (context.read<AppState>().config.aiEnabled)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: withoutAppTextScale(context, _buildTopAiBar(scheme, s)),
            ),
        ],
      ),
    );
  }

  /// 画布顶层的 AI 工具条：配置一键选择 + 自动/询问模式 + AI 抽屉开关。
  /// 操作全局配置（AI 面板自动跟随），避免挤在 AI 面板头部。
  /// 顶栏「配置 · 模型」药丸的候选模型：全部来自**供应商配置**
  /// （[AiProfile.models]）。规则见顶层 aiModelOptionsFor —— 与移动端 AI 弹层
  /// 内的模型 chip 共用同一份清单，避免两处漂移。
  List<String> _modelOptionsFor(AppConfig cfg, AiProfile? active) =>
      aiModelOptionsFor(cfg, active);

  /// 顶栏当前显示的模型：配置里选中的 → 全局选中（设置页选过的）→ 空。
  String _currentModelLabel(AppConfig cfg, AiProfile? active) {
    if (active != null) {
      final ids = active.models
          .where((m) => m.enabled)
          .map((m) => m.id.trim())
          .where((id) => id.isNotEmpty)
          .toList();
      if (active.model.isNotEmpty && ids.contains(active.model)) {
        return active.model;
      }
      return ids.firstOrNull ?? '';
    }
    if (cfg.aiProfiles.isNotEmpty) return '';
    if (cfg.aiApiKey.trim().isEmpty || cfg.aiApiUrl.trim().isEmpty) return '';
    return cfg.aiModel;
  }

  /// 选择模型后写回哪里：有「当前生效的配置」就写配置，否则写全局字段。
  ///
  /// 实现见顶层 applyAiModelChoice：宿主顶栏与移动端 AI 弹层内的模型 chip
  /// 共用同一条写回路径（面板内部没有宿主 State，不能各写一份）。
  Future<void> _applyModelChoice(String model) =>
      applyAiModelChoice(context, model);

  Widget _buildTopAiBar(ColorScheme scheme, AppStrings s) {
    final cfg = context.read<AppState>().config;
    final profiles = cfg.aiProfiles.where((p) => p.enabled).toList();
    final activeProfile = profiles
        .where((p) => p.id == cfg.activeAiProfileId)
        .firstOrNull;
    // 模型候选与当前模型都来自供应商配置（见 _modelOptionsFor）
    final modelOptions = _modelOptionsFor(cfg, activeProfile);
    final showModel = _currentModelLabel(cfg, activeProfile);
    // 三颗药丸共用一档度量：高度 32 / 圆角 8 / 水平内边距 12 / 图标 16，全部取自
    // AppControlSize.regular（与设置页的按钮同档）。
    // 改造前高度和圆角本来就一致，但水平内边距是 8 / 8 / 10、前置图标是 16 / 13 / 13
    // —— 并排看左侧那颗明显「胖一圈」、图标明显「大一号」，这就是失衡的来源。
    const pill = AppControlSize.regular;
    BoxDecoration pillDeco(Color background) => BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(pill.radius),
      border: Border.all(color: scheme.outlineVariant.withAlpha(60)),
    );
    // 三颗药丸的前置图标统一走同一个定宽槽：并排时图标纵向对齐、间距一致
    //（用户反馈「顶栏这排图标大小/间距不齐」）。
    Widget pillIcon(IconData icon, {Color? color}) => SizedBox(
      width: pill.iconSize + 2,
      height: pill.iconSize + 2,
      child: Icon(
        icon,
        size: pill.iconSize,
        color: color ?? scheme.onSurfaceVariant,
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // AI 抽屉开关 + 会话标题（可点击，带展开/折叠动画）
        Tooltip(
          message: _aiDetached
              ? (s.isZh ? '吸附回主界面' : 'Dock back')
              : (s.isZh
                    ? (_aiDrawerOpen ? '收起 AI 面板' : '展开 AI 面板')
                    : (_aiDrawerOpen
                          ? 'Collapse AI panel'
                          : 'Expand AI panel')),
          child: InkWell(
            // 已拖出为浮动小窗时，这颗药丸负责把面板吸附回左侧抽屉
            //（否则在浮动状态下点它没有任何可见反馈，用户找不回面板）
            onTap: () => setState(() {
              if (_aiDetached) {
                _aiDetached = false;
                _aiMinimized = false;
                _aiFloatPos = null;
                _aiDrawerOpen = true;
              } else {
                _aiDrawerOpen = !_aiDrawerOpen;
              }
            }),
            borderRadius: BorderRadius.circular(pill.radius),
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: pill.height,
              padding: EdgeInsets.symmetric(horizontal: pill.padH),
              decoration: pillDeco(
                _aiDrawerOpen
                    ? scheme.primaryContainer.withAlpha(140)
                    : scheme.surfaceContainerHighest.withAlpha(90),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    child: SizedBox(
                      key: ValueKey(_aiDrawerOpen ? 'open' : 'closed'),
                      width: pill.iconSize + 2,
                      height: pill.iconSize + 2,
                      child: Icon(
                        _aiDrawerOpen ? Icons.chevron_right : Icons.smart_toy,
                        size: pill.iconSize,
                        color: _aiDrawerOpen
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  // 会话标题（有则显示，AnimatedSize 展开/折叠）
                  AppAnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.centerLeft,
                    child: _aiSessionTitle.isEmpty
                        ? const SizedBox(width: 0)
                        : Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 160),
                              child: Text(
                                _aiSessionTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        // 配置 / 模型一键选择（写入全局 activeAiProfileId，AI 面板跟随）。
        //
        // 旧实现是系统 PopupMenuButton：直角 + 瞬时弹出，与 OptionMenuBar 的
        // 圆角浮层不是一套视觉语言（task-9 F）。换成同一个控件后顺带获得
        // 搜索框与「选中项药丸」；条目语义保持原样（profile: / model: / 自定义）。
        Tooltip(
          message: showModel.isNotEmpty
              ? showModel
              : (activeProfile?.name ?? ''),
          child: SizedBox(
            height: pill.height,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: OptionMenuBar<String>(
                expandable: true,
                searchable: true,
                searchHint: s.isZh ? '搜索配置 / 模型' : 'Search profiles / models',
                itemLabelMaxLines: null,
                menuWidth: _aiModelMenuWidth(context, [
                  ...modelOptions,
                  for (final profile in profiles) profile.name,
                ]),
                triggerHeight: pill.height,
                leadingWidget: pillIcon(Icons.tune, color: scheme.primary),
                // Provider names already appear in menu groups; reserve the
                // trigger's remaining width for the model identifier.
                value: modelOptions.contains(showModel)
                    ? 'model:$showModel'
                    : 'profile:${cfg.activeAiProfileId}',
                items: [
                  for (final p in profiles)
                    OptionItem(
                      'profile:${p.id}',
                      p.name,
                      icon: Icons.folder_outlined,
                    ),
                  OptionItem(
                    'profile:',
                    s.isZh ? '默认配置' : 'Default',
                    icon: Icons.folder_off_outlined,
                  ),
                  for (final m in modelOptions)
                    OptionItem(
                      'model:$m',
                      m,
                      groupLabel:
                          aiModelProviderLabel(cfg, m, activeProfile).isEmpty
                          ? (s.isZh ? '未指定提供商' : 'Unknown provider')
                          : aiModelProviderLabel(cfg, m, activeProfile),
                      leading: brandForModelId(m) == null
                          ? Icon(
                              Icons.memory,
                              size: 15,
                              color: scheme.onSurfaceVariant,
                            )
                          : BrandLogo(
                              brand: brandForModelId(m)!,
                              size: 15,
                              color: scheme.onSurfaceVariant,
                            ),
                      keywords: m,
                    ),
                  if (modelOptions.isEmpty)
                    OptionItem(
                      '',
                      s.isZh
                          ? '未配置模型（设置 → AI 中添加）'
                          : 'No models configured (Settings → AI)',
                    ),
                  OptionItem(
                    '__custom_model__',
                    s.isZh ? '自定义模型...' : 'Custom model...',
                    icon: Icons.add,
                  ),
                ],
                onChanged: (v) {
                  if (v == '__custom_model__') {
                    _promptTopCustomModel(scheme, s);
                  } else if (v.startsWith('model:')) {
                    _applyModelChoice(v.substring(6));
                  } else if (v.startsWith('profile:')) {
                    final id = v.substring(8);
                    context.read<AppState>().updateConfig(
                      (c) => c..activeAiProfileId = id,
                    );
                  }
                },
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        // 自动 / 询问 模式切换（写入全局 aiApproveMode）
        GestureDetector(
          onTap: () => context.read<AppState>().updateConfig((c) {
            c.aiApproveMode = (c.aiApproveMode == 'auto') ? 'ask' : 'auto';
            return c;
          }),
          child: Container(
            height: pill.height,
            padding: EdgeInsets.symmetric(horizontal: pill.padH),
            decoration: pillDeco(
              cfg.aiApproveMode == 'auto'
                  ? scheme.primaryContainer.withAlpha(140)
                  : scheme.secondaryContainer.withAlpha(140),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                pillIcon(
                  cfg.aiApproveMode == 'auto' ? Icons.bolt : Icons.help_outline,
                  color: scheme.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  cfg.aiApproveMode == 'auto'
                      ? (s.isZh ? '自动' : 'Auto')
                      : (s.isZh ? '询问' : 'Ask'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 顶层自定义模型弹窗（写「当前生效的配置」，没有配置时写全局字段）。
  Future<void> _promptTopCustomModel(ColorScheme scheme, AppStrings s) async {
    final appState = context.read<AppState>();
    final cfg = appState.config;
    final pid = cfg.activeAiProfileId;
    final profIdx = pid.isEmpty
        ? -1
        : cfg.aiProfiles.indexWhere((p) => p.id == pid && p.enabled);
    final ctrl = TextEditingController(
      text: profIdx >= 0
          ? cfg.aiProfiles[profIdx].model
          : (cfg.aiApiKey.trim().isNotEmpty && cfg.aiApiUrl.trim().isNotEmpty
                ? cfg.aiModel
                : ''),
    );
    final result = await showDialog<String>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dCtx) => AppAlertDialog(
        title: Text(
          s.isZh ? '自定义模型' : 'Custom Model',
          style: const TextStyle(fontSize: 14),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            isDense: true,
            border: const OutlineInputBorder(),
            hintText: s.isZh
                ? '输入模型名，如 deepseek-reasoner'
                : 'e.g. deepseek-reasoner',
          ),
          onSubmitted: (v) => Navigator.pop(dCtx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: Text(s.isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, ctrl.text.trim()),
            child: Text(s.isZh ? '确定' : 'OK'),
          ),
        ],
      ),
    );
    if (result != null && result.isNotEmpty && mounted) {
      if (profIdx >= 0) {
        await appState.updateConfig(
          (c) => c..aiProfiles[profIdx].model = result,
        );
      } else {
        await appState.updateConfig((c) => c..aiModel = result);
      }
    }
    ctrl.dispose();
  }

  // ── Body ──
  //
  // 注意：Linux 的 36px 标题栏已由 build() 外层的 WindowChrome 统一垫高，
  // 本方法内的 topPad 对桌面端必须保持 0（否则双 36px，会压掉 AI 抽屉高度）。

  Widget _buildBody(ColorScheme scheme, AppStrings s) {
    // 顶部留白只由两处来源：
    //  * 移动端：系统状态栏安全区（横屏沉浸时状态栏已隐藏 → 0）；
    //  * 桌面端：0！Linux 的 36px 已由外层 WindowChrome 统一垫高，这里再垫
    //    一次就会出现「双重 36px」顶部空白，并把 AI 抽屉/右侧面板的可视高度
    //    压掉 36px。Windows/macOS 用系统标题栏，同样不需要内边距 ——
    //    旧实现里 macOS 也误垫了 36px，这里一并修正。
    // Landscape can still report cutouts and gesture insets in immersive mode.
    // Apply them to chrome only; the canvas keeps the full available width.
    final mobileSafe = isMobilePlatform
        ? MediaQuery.paddingOf(context)
        : EdgeInsets.zero;
    final mobileSafeTop = mobileSafe.top;
    final mobileSafeBottom = mobileSafe.bottom;
    final mobileToolbarInset = mobileSafeTop + _mobileToolbarHeight() + 16;
    final content = Padding(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          // 移动端：顶部栏已移除（舍弃最顶层菜单栏），系统返回手势/实体 back 键
          // 由 PopScope 拦截处理；横竖屏切换与返回按钮已移至画布浮动控件。
          Expanded(
            child: Padding(
              padding: isMobilePlatform
                  ? EdgeInsets.zero
                  : const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: LayoutBuilder(
                builder: (ctx, cons) {
                  // 移动端（横竖屏通用）：画布 + 贴右边界的窄竖直 sidebar，
                  // 元素工具箱与属性面板收纳为右侧边栏，宽度约屏幕 1/2。
                  if (isMobilePlatform) {
                    final safeWidth = math.max(
                      0.0,
                      cons.maxWidth - mobileSafe.horizontal,
                    );
                    final zoomScale = _mobileZoomBarScale(safeWidth);
                    final zoomWidth =
                        3 * _kMobileZoomBtnBox * math.min(zoomScale, 1.2) +
                        4 * zoomScale;
                    // 移动端全画布布局：顶部/底部浮动菜单栏，工具箱/属性为弹出层
                    return Stack(
                      children: [
                        _buildCanvas(scheme, s),
                        // 顶部浮动菜单栏（默认收起 → 上滑出屏 + 透明；右下角"≡"按钮展开）
                        Positioned(
                          top: mobileSafeTop,
                          left: mobileSafe.left + 8,
                          right: mobileSafe.right + 8,
                          child: AnimatedSlide(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 240),
                            curve: Curves.easeOutCubic,
                            offset: _mobileTopBarVisible
                                ? Offset.zero
                                : const Offset(0, -1.4),
                            child: AnimatedOpacity(
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : const Duration(milliseconds: 180),
                              opacity: _mobileTopBarVisible ? 1.0 : 0.0,
                              child: IgnorePointer(
                                ignoring: !_mobileTopBarVisible,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: math.max(0.0, safeWidth - 16),
                                      ),
                                      child: _buildMobileTopBar(scheme, s),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // 左下：缩放药丸（唯一保留的底部药丸）
                        Positioned(
                          left: mobileSafe.left + 8,
                          bottom: mobileSafeBottom + 6,
                          child: _buildMobileBottomLeftBar(
                            scheme,
                            s,
                            scale: zoomScale,
                          ),
                        ),
                        // 右下角：节点/文件信息改成**淡文字**，不再占一条药丸，
                        // 也就不会和左下药丸挤在同一行（用户要求「在角落里以淡
                        // 文字显示，不要撞到药丸里」）。
                        Positioned(
                          right: mobileSafe.right + 12,
                          bottom:
                              mobileSafeBottom +
                              8 +
                              math.max(
                                0.0,
                                _kMobileZoomBarHeight * (zoomScale - 1.0),
                              ),
                          child: _buildMobileFileInfo(
                            scheme,
                            s,
                            maxWidth: math.max(0.0, safeWidth - zoomWidth - 28),
                          ),
                        ),
                        // 逻辑块框选提示条（用具箱点按「循环」后出现，引导用户手指框选）
                        if (_isLogicBoxSelecting)
                          Positioned(
                            top: mobileToolbarInset,
                            left: mobileSafe.left + 8,
                            right: mobileSafe.right + 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: context.sem.danger.withAlpha(40),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: context.sem.danger.withAlpha(90),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.info_outline,
                                    size: 15,
                                    color: context.sem.danger,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      s.isZh
                                          ? '请在画布上拖拽框选要包含的元素，松手完成'
                                          : 'Drag a box on the canvas to select elements, then release',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: context.sem.danger,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => setState(() {
                                      _isLogicBoxSelecting = false;
                                      _pendingLogicType = null;
                                    }),
                                    child: Text(
                                      s.isZh ? '取消' : 'Cancel',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        // Preserve the selected editor while hiding its window.
                        if (_selectedNode != null ||
                            _selectedLogicBlockId != null)
                          Positioned(
                            top: mobileToolbarInset,
                            bottom: 12 + mobileSafeBottom,
                            left: mobileSafe.left + 8,
                            right: mobileSafe.right + 8,
                            child: _buildMobilePropertiesWindow(scheme, s),
                          ),
                        if (_mobileToolboxOpen)
                          Positioned.fill(
                            child: _buildMobileToolboxSheet(scheme, s),
                          ),
                      ],
                    );
                  }
                  // Keep one panel host mounted when docking, floating or hiding.
                  // Narrow desktop windows overlay the panel rather than shrinking
                  // both the canvas and parameter forms below usable widths.
                  const dividerW = 12.0;
                  final maxW = cons.maxWidth;
                  final splitW = math.max(0.0, maxW - dividerW);
                  return ValueListenableBuilder<double>(
                    valueListenable: _canvasFractionNotifier,
                    builder: (context, fraction, _) {
                      final layout = EditorPanelLayout.fromState(
                        hidden: _panelHidden,
                        floating: _panelDetached,
                        combinedExternal: _panelExternal,
                        elementsExternal: _elementsExternal,
                        propertiesExternal: _propertiesExternal,
                      );
                      final canDock = maxW >= 720;
                      final docked = layout.sidebarVisible && canDock;
                      final compact = _panelMinimized && !_panelDetached;
                      final maxPanelW = math.min(
                        620.0,
                        math.max(320.0, splitW - 360),
                      );
                      // Leave the canvas tool rail reachable beside floating windows.
                      final floatMaxW = math.max(0.0, maxW - 92);
                      final dockWidth = compact
                          ? 52.0
                          : canDock
                          ? (splitW * (1 - fraction))
                                .clamp(320.0, maxPanelW)
                                .toDouble()
                          : _panelFloatWidth
                                .clamp(math.min(320.0, floatMaxW), floatMaxW)
                                .toDouble();
                      final canvasW = docked
                          ? maxW - dockWidth - dividerW
                          : maxW;
                      final panelW = _panelDetached
                          ? _panelFloatWidth
                                .clamp(math.min(280.0, floatMaxW), floatMaxW)
                                .toDouble()
                          : dockWidth;
                      final overlayTop = !canDock && !_panelDetached
                          ? math.min(
                              cons.maxHeight,
                              MobileUi.contentTopOf(context) +
                                  MediaQuery.paddingOf(context).top,
                            )
                          : 0.0;
                      final panelH = _panelMinimized
                          ? (compact ? 144.0 : _kFloatTitleH)
                          : (_panelDetached
                                ? math.min(_panelFloatHeight, cons.maxHeight)
                                : cons.maxHeight - overlayTop);
                      final floatPos = _clampFloatTo(
                        _panelFloatPos ??
                            Offset(math.max(0, maxW - panelW - 92), 24),
                        Size(math.max(0, maxW - 76), cons.maxHeight),
                        panelW,
                        height: panelH,
                      );
                      final hasPanel =
                          !_panelExternal &&
                          (layout.elementsVisible || layout.propertiesVisible);
                      return Stack(
                        key: _panelViewportKey,
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: canvasW,
                            child: _buildCanvas(
                              scheme,
                              s,
                              controlsRightInset:
                                  !canDock &&
                                      !_panelHidden &&
                                      !_panelDetached &&
                                      !_panelExternal &&
                                      (layout.elementsVisible ||
                                          layout.propertiesVisible)
                                  ? dockWidth + 20
                                  : 10,
                            ),
                          ),
                          if (docked && !compact)
                            Positioned(
                              left: canvasW,
                              top: 0,
                              bottom: 0,
                              width: dividerW,
                              child: NodeEditorResizeHandle(
                                key: const ValueKey('editor-sidebar-resize'),
                                axis: Axis.horizontal,
                                label: s.isZh
                                    ? '拖动调整面板宽度；双击重置'
                                    : 'Drag to resize panel; double-click to reset',
                                onReset: () {
                                  _canvasFraction = 0.6;
                                  _canvasFractionNotifier.value =
                                      _canvasFraction;
                                },
                                onDelta: (delta) {
                                  if (splitW <= 0) return;
                                  final currentWidth =
                                      (splitW * (1 - _canvasFraction)).clamp(
                                        320.0,
                                        maxPanelW,
                                      );
                                  final width = (currentWidth - delta).clamp(
                                    320.0,
                                    maxPanelW,
                                  );
                                  _canvasFraction = 1 - width / splitW;
                                  _canvasFractionNotifier.value =
                                      _canvasFraction;
                                },
                              ),
                            ),
                          if (hasPanel)
                            Positioned(
                              key: const ValueKey('editor-panel-window'),
                              left: _panelDetached
                                  ? floatPos.dx
                                  : maxW - panelW,
                              top: _panelDetached ? floatPos.dy : overlayTop,
                              width: panelW,
                              height: math.min(
                                panelH,
                                cons.maxHeight - overlayTop,
                              ),
                              child: ExcludeFocus(
                                excluding: _panelHidden,
                                child: Visibility(
                                  visible: !_panelHidden,
                                  maintainState: true,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: [
                                        if (_panelDetached || !canDock)
                                          BoxShadow(
                                            color: scheme.shadow.withAlpha(55),
                                            blurRadius: 28,
                                            offset: const Offset(0, 10),
                                          ),
                                      ],
                                    ),
                                    child: Stack(
                                      children: [
                                        Positioned.fill(
                                          child: _buildRightPanel(
                                            scheme,
                                            s,
                                            compact: compact,
                                          ),
                                        ),
                                        if (_panelDetached && !_panelMinimized)
                                          Positioned(
                                            right: 0,
                                            top: _kFloatTitleH,
                                            bottom: 12,
                                            width: 12,
                                            child: NodeEditorResizeHandle(
                                              key: const ValueKey(
                                                'editor-floating-panel-resize',
                                              ),
                                              axis: Axis.horizontal,
                                              label: s.isZh
                                                  ? '调整浮窗宽度'
                                                  : 'Resize floating panel',
                                              onDelta: (delta) => setState(() {
                                                _panelFloatWidth =
                                                    (_panelFloatWidth.clamp(
                                                              math.min(
                                                                280.0,
                                                                floatMaxW,
                                                              ),
                                                              floatMaxW,
                                                            ) +
                                                            delta)
                                                        .clamp(
                                                          math.min(
                                                            280.0,
                                                            floatMaxW,
                                                          ),
                                                          floatMaxW,
                                                        )
                                                        .toDouble();
                                              }),
                                            ),
                                          ),
                                        if (!canDock &&
                                            !_panelDetached &&
                                            !_panelMinimized)
                                          Positioned(
                                            left: 0,
                                            top: _kFloatTitleH,
                                            bottom: 12,
                                            width: 12,
                                            child: NodeEditorResizeHandle(
                                              key: const ValueKey(
                                                'editor-overlay-panel-resize',
                                              ),
                                              axis: Axis.horizontal,
                                              label: s.isZh
                                                  ? '调整面板宽度'
                                                  : 'Resize panel',
                                              onDelta: (delta) => setState(() {
                                                _panelFloatWidth =
                                                    (_panelFloatWidth.clamp(
                                                              math.min(
                                                                320.0,
                                                                floatMaxW,
                                                              ),
                                                              floatMaxW,
                                                            ) -
                                                            delta)
                                                        .clamp(
                                                          math.min(
                                                            320.0,
                                                            floatMaxW,
                                                          ),
                                                          floatMaxW,
                                                        )
                                                        .toDouble();
                                              }),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
          if (!isMobilePlatform) _buildBottomBar(scheme, s),
        ],
      ),
    );
    // Linux 的 36px 标题栏占位由外层 WindowChrome 统一提供（非 Linux no-op），
    // 这里直接返回内容；不再自绘标题栏，也就不会出现「双标题栏 / 重复窗口按钮」。
    return content;
  }

  // ── 壁纸 ──

  Widget _withWallpaper(BuildContext context, Widget child) =>
      withWallpaper(context, child, transparentAppBar: true);

  /// 编辑器玻璃面板（左右侧面板等）。
  ///
  /// 「玻璃细节」必须贯彻到这里：此前是固定 σ6 + 裸 cardOpacity（没用
  /// effectiveGlassSigma / tintScale），于是编辑器面板完全不响应设置里的
  /// 「模糊度 / 通透度」滑块，Windows 上也不做 σ 上限钳制。σ 与 tint alpha
  /// 改走 [tunedGlassSigma] / [tunedGlassAlpha] —— 6 与 255×op 是本面板的
  /// 历史基准，默认参数下逐像素不变（见 liquid_glass_fallback 的换算说明）。
  Widget _glassWrap(Widget child, ColorScheme scheme) => Builder(
    builder: (context) {
      if (isMobilePlatform) {
        return GlassPanel(radius: 12, blur: 6, child: child);
      }
      final op = context.select<AppState, double>((s) => s.config.cardOpacity);
      final tuning = glassTuningOf(context);
      final double sigma = tunedGlassSigma(6, tuning);
      final ca = tunedGlassAlpha((op * 255).round(), tuning);
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: BackdropFilter(
          enabled: sigma > 0 && !DesktopResizeScope.isResizingOf(context),
          // σ 走进程级缓存（见 cachedGlassBlur 说明）。
          filter: cachedGlassBlur(sigma),
          child: Container(
            decoration: BoxDecoration(
              color: scheme.surface.withAlpha(ca),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant.withAlpha(60)),
            ),
            child: child,
          ),
        ),
      );
    },
  );

  // ── 画布 ──

  /// 主焦点是否落在某个文本输入框里。画布级快捷键（Ctrl+C/V）先问这一句：
  /// 在参数输入框里按 Ctrl+C 应该是复制文字，而不是把画布选区复制成节点。
  ///
  /// 文本编辑器的 focus node 挂在 EditableText 内部的 Focus 上，所以它的
  /// context.widget 是 Focus 而不是 EditableText —— 必须向上找祖先，
  /// 只看 `ctx.widget is EditableText` 会永远为 false。
  bool get _editingText {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _isCtrlPressed() {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    if (Platform.isMacOS) {
      // macOS 惯例用 Cmd（meta）而不是 Ctrl
      return keys.contains(LogicalKeyboardKey.metaLeft) ||
          keys.contains(LogicalKeyboardKey.metaRight);
    }
    return keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight);
  }

  // ── 无限画布背景：屏幕空间底层 ──
  // 网格/底色不放进 InteractiveViewer 的变换子树（放进子树则背景随世界框
  // 尺寸受限，「画布无限但背景有边界」），而是作为 IV 下层的屏幕空间
  // CustomPaint，用同一个变换矩阵对齐网格线 —— 背景永远铺满可视区，
  // 与世界框大小彻底无关。

  /// 网格步长见顶层常量 [_gridStep]
  Widget _buildGridUnderlay(ColorScheme scheme, String canvasBg) {
    final canvasFill = switch (canvasBg) {
      'gray' => const Color(0xFF2B2B2B),
      'black' => const Color(0xFF0A0A0A), // 接近纯黑但不刺眼
      'white' => const Color(0xFFF0F0F0), // 比纯白暗一点
      _ => null, // global：透明（透出页面壁纸/玻璃背景）
    };
    // 网格线颜色随背景自适应
    final gridColor = switch (canvasBg) {
      'black' => const Color(0xFF555555).withAlpha(180), // 黑底白偏灰
      'white' => const Color(0xFFBBBBBB).withAlpha(160), // 白底灰线
      'gray' => scheme.outlineVariant.withAlpha(60),
      _ => scheme.outlineVariant.withAlpha(25), // global
    };
    // 每 4 格一条加重线：小格只提供「密」的手感，加重线才是对齐参照
    final gridMajorColor = switch (canvasBg) {
      'black' => const Color(0xFF777777).withAlpha(220),
      'white' => const Color(0xFF999999).withAlpha(200),
      'gray' => scheme.outlineVariant.withAlpha(120),
      _ => scheme.outlineVariant.withAlpha(60),
    };
    return CustomPaint(
      painter: _GridPainter(
        color: gridColor,
        majorColor: gridMajorColor,
        fill: canvasFill,
        transformCtrl: _transformCtrl,
      ),
    );
  }

  // ── 右下角浮层：小地图 + 缩放读数 ──

  /// 小地图：全图缩略 + 当前视口框。点一下 / 拖一下即把视口移过去。
  ///
  /// [viewSize] 是画布视口尺寸，由外层 LayoutBuilder 给出 —— 视口框是在 paint
  /// 时用**实时**变换矩阵算的，所以平移/缩放期间无需重建本 widget。
  Widget _buildMiniMap(ColorScheme scheme, AppStrings s, Size viewSize) =>
      ValueListenableBuilder<Map<String, Offset>?>(
        valueListenable: _dragDeltas,
        builder: (_, _, _) => _buildMiniMapContents(scheme, s, viewSize),
      );

  Widget _buildMiniMapContents(
    ColorScheme scheme,
    AppStrings s,
    Size viewSize,
  ) {
    final proj = _MiniMapProjection(
      _graphContentBounds(),
      const Size(_kMiniMapW, _kMiniMapH),
    );
    // 连线锚点：节点右边缘中点 → 目标节点左边缘中点。拖拽中的节点也要跟着动，
    // 否则小地图的连线会和节点错位。
    final nodeRectsById = <String, Rect>{};
    for (final n in _nodes) {
      nodeRectsById[n.id] = Rect.fromLTWH(
        n.x + (_dragDeltas.value?[n.id]?.dx ?? 0),
        n.y + (_dragDeltas.value?[n.id]?.dy ?? 0),
        _totalNodeWidth(n),
        _nodeHeight(n),
      );
    }
    final connectionStarts = <Offset>[];
    final connectionEnds = <Offset>[];
    final connectionControl = <bool>[];
    for (final c in _connections) {
      final from = nodeRectsById[c.fromNodeId];
      final to = nodeRectsById[c.toNodeId];
      if (from == null || to == null) continue;
      connectionStarts.add(Offset(from.right, from.center.dy));
      connectionEnds.add(Offset(to.left, to.center.dy));
      connectionControl.add(c.kind == 'control');
    }
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) =>
              _centerOnCanvasPoint(proj.toCanvas(d.localPosition)),
          onPanUpdate: (d) =>
              _centerOnCanvasPoint(proj.toCanvas(d.localPosition)),
          child: Tooltip(
            message: s.isZh
                ? '点击或拖动定位视口'
                : 'Click or drag to move the viewport',
            child: Container(
              width: _kMiniMapW,
              height: _kMiniMapH,
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: scheme.outlineVariant),
              ),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: scheme.shadow.withAlpha(36),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                painter: _MiniMapPainter(
                  proj: proj,
                  viewRect: () => _visibleCanvasRect(viewSize),
                  nodeRects: [
                    for (final n in _nodes)
                      Rect.fromLTWH(
                        n.x + (_dragDeltas.value?[n.id]?.dx ?? 0),
                        n.y + (_dragDeltas.value?[n.id]?.dy ?? 0),
                        _totalNodeWidth(n),
                        _nodeHeight(n),
                      ),
                  ],
                  nodeColors: [
                    for (final n in _nodes)
                      _nodeColor(
                        n.type,
                        scheme,
                        customColor: n.params['node_color'] as int?,
                      ),
                  ],
                  connectionStarts: connectionStarts,
                  connectionEnds: connectionEnds,
                  connectionControl: connectionControl,
                  connectionColor: scheme.onSurfaceVariant.withAlpha(120),
                  controlColor: context.sem.info.withAlpha(150),
                  selectedNodes: [
                    for (final n in _nodes) _selectedNodeIds.contains(n.id),
                  ],
                  selectedBlocks: [
                    for (final b in _logicBlocks) b.id == _selectedLogicBlockId,
                  ],
                  selectionColor: scheme.onSurface,
                  selectionHalo: scheme.surface,
                  blockRects: [
                    for (final b in _logicBlocks)
                      Rect.fromLTWH(b.x, b.y, b.width, b.height),
                  ],
                  blockColor: context.sem.danger.withAlpha(150),
                  viewColor: scheme.primary,
                  repaint: _transformCtrl,
                ),
              ),
            ),
          ),
        ),
        // 右上角握把（仅 PC）：按住它拖动 = 移动**小地图本身**（画布内容多时把小
        // 地图挪开，不必先关掉它）；在小地图其它位置按拖仍然是平移视口。
        if (!isMobilePlatform)
          Positioned(
            right: 2,
            top: 2,
            child: Tooltip(
              message: s.isZh
                  ? '按住拖动可移动小地图'
                  : 'Hold and drag to move the minimap',
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (d) {
                    final cur =
                        _miniMapFloat ??
                        Offset(
                          isMobilePlatform ? 0.0 : 10.0,
                          math.max(0.0, viewSize.height - _kMiniMapH - 10),
                        );
                    setState(() {
                      _miniMapFloat = Offset(
                        (cur.dx + d.delta.dx).clamp(
                          0.0,
                          math.max(0.0, viewSize.width - _kMiniMapW),
                        ),
                        (cur.dy + d.delta.dy).clamp(
                          0.0,
                          math.max(0.0, viewSize.height - _kMiniMapH),
                        ),
                      );
                    });
                  },
                  child: Container(
                    width: 22,
                    height: 18,
                    decoration: BoxDecoration(
                      color: scheme.surface.withAlpha(240),
                      borderRadius: const BorderRadius.only(
                        topRight: Radius.circular(9),
                        bottomLeft: Radius.circular(8),
                      ),
                      border: Border.all(
                        color: scheme.outlineVariant.withAlpha(120),
                      ),
                    ),
                    child: Icon(
                      Icons.drag_indicator,
                      size: 13,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 缩放读数 + 一键适应画布。
  ///
  /// 数字必须订阅 `_scaleNotifier`：IV 缩放只改变换控制器、不会重建本 widget，
  /// 直读 `_currentScale` 会永远停在进入页面时那个值。
  Widget _buildZoomPill(ColorScheme scheme, AppStrings s) {
    if (isMobilePlatform) {
      return ValueListenableBuilder<double>(
        valueListenable: _scaleNotifier,
        builder: (context, scale, _) => Text(
          '${(scale * 100).round()}%',
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
        ),
      );
    }
    return Container(
      height: 26,
      decoration: BoxDecoration(
        color: scheme.surface.withAlpha(224),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: scheme.outlineVariant.withAlpha(90)),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withAlpha(30),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: s.isZh ? '点击恢复 100%' : 'Click to reset to 100%',
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _zoomTo(1.0),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                child: ValueListenableBuilder<double>(
                  valueListenable: _scaleNotifier,
                  builder: (context, scale, _) => Text(
                    '${(scale * 100).round()}%',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
          _mobileBarBtn(
            Icons.fit_screen_outlined,
            _zoomToFit,
            scheme,
            size: 14,
            tooltip: s.isZh ? '适应画布' : 'Fit to canvas',
          ),
          const SizedBox(width: 2),
        ],
      ),
    );
  }

  /// 多选浮动工具条：≥2 个节点被选中时出现在画布顶部中间。
  /// 对齐 / 分布 / 批量复制只有在多选时才有意义，所以不做常驻，按需出现。
  Widget _buildSelectionBar(ColorScheme scheme, AppStrings s) {
    final n = _selectedNodeIds.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surface.withAlpha(232),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withAlpha(90)),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withAlpha(36),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Text(
              '$n',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
          ),
          _selBarBtn(
            scheme,
            Icons.align_horizontal_left,
            s.isZh ? '左对齐' : 'Align left',
            () => _alignSelectedNodes('left'),
          ),
          _selBarBtn(
            scheme,
            Icons.align_horizontal_center,
            s.isZh ? '水平居中' : 'Center horizontally',
            () => _alignSelectedNodes('hcenter'),
          ),
          _selBarBtn(
            scheme,
            Icons.align_horizontal_right,
            s.isZh ? '右对齐' : 'Align right',
            () => _alignSelectedNodes('right'),
          ),
          _selBarDivider(scheme),
          _selBarBtn(
            scheme,
            Icons.align_vertical_top,
            s.isZh ? '顶对齐' : 'Align top',
            () => _alignSelectedNodes('top'),
          ),
          _selBarBtn(
            scheme,
            Icons.align_vertical_center,
            s.isZh ? '垂直居中' : 'Center vertically',
            () => _alignSelectedNodes('vcenter'),
          ),
          _selBarBtn(
            scheme,
            Icons.align_vertical_bottom,
            s.isZh ? '底对齐' : 'Align bottom',
            () => _alignSelectedNodes('bottom'),
          ),
          _selBarDivider(scheme),
          // 只有 2 个点时间距已被首尾锁定，分布没有可调空间
          _selBarBtn(
            scheme,
            Icons.horizontal_distribute,
            s.isZh ? '水平等距' : 'Distribute horizontally',
            () => _distributeSelectedNodes(horizontal: true),
            enabled: n >= 3,
          ),
          _selBarBtn(
            scheme,
            Icons.vertical_distribute,
            s.isZh ? '垂直等距' : 'Distribute vertically',
            () => _distributeSelectedNodes(horizontal: false),
            enabled: n >= 3,
          ),
          _selBarDivider(scheme),
          _selBarBtn(
            scheme,
            Icons.content_copy,
            s.isZh ? '复制' : 'Copy',
            _copySelectedNodes,
          ),
          _selBarBtn(
            scheme,
            Icons.delete_sweep_outlined,
            s.isZh ? '删除选中' : 'Delete selected',
            _deleteSelectedNodes,
            danger: true,
          ),
          const SizedBox(width: 2),
        ],
      ),
    );
  }

  Widget _selBarDivider(ColorScheme scheme) => Container(
    width: 1,
    height: 16,
    margin: const EdgeInsets.symmetric(horizontal: 3),
    color: scheme.outlineVariant.withAlpha(90),
  );

  Widget _selBarBtn(
    ColorScheme scheme,
    IconData icon,
    String tip,
    VoidCallback onTap, {
    bool enabled = true,
    bool danger = false,
  }) {
    return Tooltip(
      message: tip,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(
            icon,
            size: 15,
            color: !enabled
                ? scheme.outlineVariant
                : danger
                ? context.sem.danger
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildCanvas(
    ColorScheme scheme,
    AppStrings s, {
    double controlsRightInset = 10,
  }) {
    final aiEnabled = context.read<AppState>().config.aiEnabled;
    // 世界框为固定超大平面（真无限画布）：节点拖动/新增永不触发世界框
    // 重算，画面不再因内容出界而整体跳变；可命中范围见 _worldExtent 注释。
    // 背景（网格/底色）在其下层的屏幕空间绘制，见 _buildGridUnderlay。
    final canvasBg = context.read<AppState>().config.canvasBg;
    // 被折叠的逻辑块藏起来的节点：渲染、连线、命中测试三处共用同一份集合
    final hiddenNodeIds = _collapsedHiddenNodeIds;

    final canvas = Stack(
      children: [
        // 无限网格背景（屏幕空间，永远铺满可视区，见 _buildGridUnderlay）
        Positioned.fill(child: _buildGridUnderlay(scheme, canvasBg)),
        Positioned.fill(
          child: Listener(
            onPointerDown: (e) {
              if (e.kind == PointerDeviceKind.mouse &&
                  e.buttons == kSecondaryMouseButton) {
                // Right-click: record start for drag-to-pan vs menu detection
                _rightClickStart = e.position;
                _rightClickGlobal = e.position;
                _isRightDragging = false;
              } else if ((e.kind == PointerDeviceKind.mouse &&
                      e.buttons == kPrimaryMouseButton) ||
                  (_isLogicBoxSelecting && e.kind == PointerDeviceKind.touch)) {
                // Left-click on empty canvas: start box-select or deselect
                // 移动端：逻辑块框选模式下触摸空白处也可框选（onPointerDown 原来只认
                // 鼠标左键，导致手机上进入框选模式后根本无法画框）。
                final canvasPos = _screenToCanvas(e.localPosition);
                final hitNode = _findNodeAtCanvasPos(canvasPos);
                if (hitNode == null) {
                  final hitConn = _hitTestConnection(canvasPos);
                  if (hitConn == null) {
                    // No node or connection hit: start box-select
                    setState(() {
                      _boxSelectStart = canvasPos;
                      _boxSelectRect = null;
                      // 覆盖层订阅的是 notifier 而非 State 字段：起点同步清空，
                      // 否则上次残留的矩形会先闪现一帧。
                      _boxSelectRectNotifier.value = null;
                      _isBoxSelecting = true;
                      if (!_isCtrlPressed()) {
                        _selectedNodeIds.clear();
                        _lastSelectedId = null;
                      }
                    });
                  }
                }
              }
            },
            onPointerMove: (e) {
              // Right-click drag-to-pan
              if (e.kind == PointerDeviceKind.mouse &&
                  (e.buttons & kSecondaryMouseButton) != 0 &&
                  _rightClickStart != null) {
                if (!_isRightDragging) {
                  if ((_rightClickStart! - e.position).distance > 8) {
                    _isRightDragging = true;
                  }
                }
                if (_isRightDragging) {
                  final delta = e.position - _rightClickGlobal!;
                  _rightClickGlobal = e.position;
                  _transformCtrl.value = _transformCtrl.value.clone()
                    ..translateByDouble(delta.dx, delta.dy, 0, 1);
                }
              }
              // Left-click box-select drag：只更新矩形 notifier，避免每帧整页重建
              if (_isBoxSelecting &&
                  _boxSelectStart != null &&
                  (e.buttons & kPrimaryMouseButton) != 0) {
                final canvasPos = _screenToCanvas(e.localPosition);
                _boxSelectRect = Rect.fromPoints(_boxSelectStart!, canvasPos);
                _boxSelectRectNotifier.value = _boxSelectRect;
              }
              // 探测模式：按下移动时也更新
              if (_probeMode) _updateProbe(e.localPosition);
            },
            // 悬停探测：无按键时鼠标移动触发
            onPointerHover: (e) {
              if (_probeMode) _updateProbe(e.localPosition);
            },
            onPointerUp: (e) {
              // Right-click release
              if (e.kind == PointerDeviceKind.mouse &&
                  _rightClickStart != null) {
                if (!_isRightDragging) {
                  // Was a click, not a drag → show context menu
                  final canvasPos = _screenToCanvas(e.localPosition);
                  final hitNode = _findNodeAtCanvasPos(canvasPos);
                  if (hitNode != null) {
                    // handled by node's onSecondaryTapUp
                  } else {
                    final hitConn = _hitTestConnection(canvasPos);
                    if (hitConn != null) {
                      _showConnectionMenu(e.position, hitConn);
                    } else {
                      _showCanvasMenu(e.position);
                    }
                  }
                }
                _rightClickStart = null;
                _rightClickGlobal = null;
                _isRightDragging = false;
              }
              // Box-select release
              if (_isBoxSelecting) {
                if (_boxSelectRect != null) {
                  final rect = _boxSelectRect!;
                  setState(() {
                    for (final n in _nodes) {
                      final nodeRect = Rect.fromLTWH(
                        n.x,
                        n.y,
                        _totalNodeWidth(n),
                        _nodeHeight(n),
                      );
                      if (rect.overlaps(nodeRect)) {
                        _selectedNodeIds.add(n.id);
                        _lastSelectedId = n.id;
                      }
                    }
                  });
                } else {
                  // Click on empty canvas without drag: deselect all
                  if (!_isCtrlPressed()) {
                    setState(() {
                      _selectedNodeIds.clear();
                      _lastSelectedId = null;
                    });
                  }
                }
                setState(() {
                  _boxSelectStart = null;
                  _boxSelectRect = null;
                  // [FIX] 覆盖层订阅的是 _boxSelectRectNotifier：只清 State 字段不清
                  // notifier，松手后最后一个框选矩形会永久留在画布上（PC 端用户报障）。
                  _boxSelectRectNotifier.value = null;
                  _isBoxSelecting = false;
                });
                if (_isLogicBoxSelecting && _selectedNodeIds.isNotEmpty) {
                  _finishLogicBoxSelect(s);
                }
              }
            },
            onPointerCancel: (e) {
              // 指针被系统抢占（拖出窗口 / 系统手势 / 模态弹出）时 onPointerUp 不会来，
              // 必须做同样的清理，否则框选状态悬挂、矩形残留。
              if (_isBoxSelecting) {
                setState(() {
                  _boxSelectStart = null;
                  _boxSelectRect = null;
                  _boxSelectRectNotifier.value = null;
                  _isBoxSelecting = false;
                });
              }
            },
            child: InteractiveViewer(
              transformationController: _transformCtrl,
              constrained: false,
              panEnabled: !_isBoxSelecting,
              boundaryMargin: const EdgeInsets.all(double.infinity),
              minScale: 0.3,
              maxScale: 2.0,
              child: SizedBox(
                width: _world.width,
                height: _world.height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 连线
                    // 拖动节点时不 setState，节点位置由 _dragDeltas 局部驱动；
                    // 连线层把该 notifier 作为 repaint 监听（每帧重绘），painter
                    // 内部每帧读 .value 做位置补偿，使连线端点实时跟随拖动节点。
                    CustomPaint(
                      size: Size(_world.width, _world.height),
                      painter: _ConnectionPainter(
                        origin: Offset(-_world.left, -_world.top),
                        nodes: _nodes,
                        connections: [
                          for (final c in _connections)
                            if (!(_hideLogic && c.kind == 'control') &&
                                !hiddenNodeIds.contains(c.fromNodeId) &&
                                !hiddenNodeIds.contains(c.toNodeId))
                              c,
                        ],
                        color: scheme.primary.withAlpha(140),
                        controlColor: scheme.tertiary.withAlpha(180),
                        selectedNodeIds: _selectedNodeIds,
                        dragDeltas: _dragDeltas,
                        repaint: _dragDeltas,
                      ),
                    ),
                    // 临时拖拽连线：终点由 notifier 局部驱动，拖动时只重绘这一层
                    if (_dragFromNodeId != null)
                      ValueListenableBuilder<Offset?>(
                        valueListenable: _dragLineEndNotifier,
                        builder: (context, dragEnd, _) {
                          if (dragEnd == null) return const SizedBox.shrink();
                          final isCtrl =
                              _dragPort.contains('gate') ||
                              _dragPort.contains('status') ||
                              _dragPort.contains('enable');
                          return CustomPaint(
                            size: Size(_world.width, _world.height),
                            painter: _TempLinePainter(
                              origin: Offset(-_world.left, -_world.top),
                              from: _dragLineStart(),
                              to: dragEnd,
                              color: isCtrl
                                  ? scheme.tertiary.withAlpha(120)
                                  : scheme.primary.withAlpha(100),
                              isControl: isCtrl,
                            ),
                          );
                        },
                      ),
                    // 节点（画布坐标 → 世界框本地坐标）
                    // 每个节点：RepaintBoundary 独立光栅缓存 + ValueKey 让 Element 按 id 复用；
                    // Positioned 由 _dragDeltas 局部驱动，拖动时只重建被拖动的节点。
                    for (final node in _nodes)
                      if (!(_hideLogic && node.isGate) &&
                          !hiddenNodeIds.contains(node.id))
                        ValueListenableBuilder<Map<String, Offset>?>(
                          key: ValueKey('node-${node.id}'),
                          valueListenable: _dragDeltas,
                          child: RepaintBoundary(
                            child: _buildNodeWidget(node, scheme, s),
                          ),
                          builder: (context, deltas, child) {
                            final d = deltas?[node.id];
                            final dx = d?.dx ?? 0.0;
                            final dy = d?.dy ?? 0.0;
                            // 连接线也要跟着动：拖动期间节点 widget 位置立即变化，
                            // 但模型坐标未变，见 _ConnectionPainter 的 dragDeltas 补偿。
                            return Positioned(
                              left: node.x + dx - _world.left,
                              top: node.y + dy - _world.top,
                              child: child!,
                            );
                          },
                        ),
                    // 逻辑块虚线框：订阅拖动位移，拖动整块时框同步平移
                    for (final block in _logicBlocks)
                      ValueListenableBuilder<Map<String, Offset>?>(
                        key: ValueKey('block-${block.id}'),
                        valueListenable: _dragDeltas,
                        builder: (context, deltas, _) {
                          final d = block.childNodeIds.isEmpty
                              ? null
                              : deltas?[block.childNodeIds.first];
                          return Positioned(
                            left: block.x + (d?.dx ?? 0) - _world.left,
                            top: block.y + (d?.dy ?? 0) - _world.top,
                            child: _buildLogicBlockOverlay(block, scheme, s),
                          );
                        },
                      ),
                    // Box-select overlay：订阅独立 notifier，框选拖动只重绘这一层
                    ValueListenableBuilder<Rect?>(
                      valueListenable: _boxSelectRectNotifier,
                      builder: (context, rect, _) {
                        if (rect == null) return const SizedBox.shrink();
                        return CustomPaint(
                          size: Size(_world.width, _world.height),
                          painter: _BoxSelectPainter(
                            origin: Offset(-_world.left, -_world.top),
                            rect: rect,
                            color: scheme.primary,
                          ),
                        );
                      },
                    ),
                    // 探测模式：在端口位置显示信号提示（画布坐标系，随缩放平移）
                    if (_probeMode &&
                        _probeTooltip != null &&
                        _probeTooltipPos != null)
                      Positioned(
                        left: _probeTooltipPos!.dx - _world.left + 10,
                        top: _probeTooltipPos!.dy - _world.top - 12,
                        child: IgnorePointer(
                          child: Material(
                            color: Colors.transparent,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.inverseSurface.withAlpha(230),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _probeTooltip!,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onInverseSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // ── 画布右下角浮层：小地图 + 缩放读数 ──
        //
        // 必须是「canvas Stack」的最后一个 child（这个 Stack 的尺寸 = 视口）。
        // 注意不能放进上面那个 world Stack —— 它的尺寸是 20 万 × 20 万，
        // Positioned.fill 会跑到世界右下角，离视口十万八千里。
        // 外层 Stack 只让两块控件自身吃事件，空白处照常落到 InteractiveViewer。
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, cons) {
              final viewSize = cons.biggest;
              // 移动端属性卡片停在右侧（宽 ~296），会把浮层整个盖住 ——
              // 与其藏在底下，不如让位（编辑单个节点时本来也不看全图）。
              // 卡片被手动收起时（_mobilePropsHiddenFor）不再让位。
              final sheetOpen = isMobilePlatform && _mobilePropsShown;
              final showMiniMap =
                  context.read<AppState>().config.nodeMiniMap && !sheetOpen;
              // 右下角浮层的基线：移动端与左下缩放条、中央信息条**同一行**
              // （bottom = 8）。原来写死 40，工具条缩放后它仍停在原地，
              // 表现为「位置固定、不随内容自适应」（用户反馈）。
              final cornerBottom =
                  (isMobilePlatform ? 8.0 : 10.0) +
                  (isMobilePlatform && !_isLandscape
                      ? MediaQuery.paddingOf(context).bottom
                      : 0.0);
              final miniFloat = _miniMapFloat;
              final miniMap = _buildMiniMap(scheme, s, viewSize);
              final zoomPill = _buildZoomPill(scheme, s);
              final floatAiW = math.min(
                _kFloatAiW,
                math.max(240.0, viewSize.width - 24),
              );
              final floatAiH = math.min(
                520.0,
                math.max(200.0, viewSize.height - 90),
              );
              return Stack(
                children: [
                  if (showMiniMap && miniFloat == null)
                    Positioned(
                      left: isMobilePlatform ? null : 10,
                      right: isMobilePlatform ? 10 : null,
                      bottom: cornerBottom,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          miniMap,
                          const SizedBox(height: 6),
                          zoomPill,
                        ],
                      ),
                    )
                  else
                    // 小地图被拖走（PC）或在让位时：缩放读数单独停在右下角
                    Positioned(
                      right: 10,
                      bottom: cornerBottom,
                      child: zoomPill,
                    ),
                  // 被拖动过的小地图：停在用户放下的位置（只有 PC 有握把）
                  if (showMiniMap && miniFloat != null)
                    Positioned(
                      left: miniFloat.dx.clamp(
                        0.0,
                        math.max(0.0, viewSize.width - _kMiniMapW),
                      ),
                      top: miniFloat.dy.clamp(
                        0.0,
                        math.max(0.0, viewSize.height - _kMiniMapH),
                      ),
                      child: miniMap,
                    ),
                  // 浮动小窗②：AI 面板（拖出后）
                  if (_aiDetached && aiEnabled && !_aiExternal)
                    _floatingPanelBox(
                      scheme: scheme,
                      pos: _clampFloatTo(
                        _aiFloatPos ??
                            Offset(
                              math.max(0.0, viewSize.width - floatAiW - 16),
                              72,
                            ),
                        viewSize,
                        floatAiW,
                      ),
                      width: floatAiW,
                      height: _aiMinimized ? _kFloatTitleH : floatAiH,
                      child: Column(
                        children: [
                          _aiTitleBar(scheme, s),
                          Expanded(
                            child: ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.topCenter,
                                minHeight: floatAiH - _kFloatTitleH,
                                maxHeight: floatAiH - _kFloatTitleH,
                                child: Visibility(
                                  visible: !_aiMinimized,
                                  maintainState: true,
                                  child: ExcludeFocus(
                                    excluding: _aiMinimized,
                                    child: _buildAiPanel(
                                      s,
                                      key: _aiPanelKey,
                                      startExpanded: true,
                                      initialMessages: _aiSessionCache,
                                      onApiReady: (api) => _aiPanelApi = api,
                                      onTitleGenerated: (title) => setState(
                                        () => _aiSessionTitle = title,
                                      ),
                                      onCollapseRequested: () =>
                                          setState(() => _aiMinimized = true),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // 多选工具条：顶部居中。框选进行中不显示（手指正忙着），
                  // 移动端属性卡片打开时也让位。
                  if (_selectedNodeIds.length >= 2 &&
                      !_isBoxSelecting &&
                      !_isLogicBoxSelecting &&
                      !sheetOpen)
                    Positioned(
                      top: isMobilePlatform ? 52 : 10,
                      left: 0,
                      right: 0,
                      child: Center(child: _buildSelectionBar(scheme, s)),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );

    // Wrap canvas area with Focus for Ctrl+A
    final focusedCanvas = GestureDetector(
      // 移动端：长按画布空白处 = 右键画布菜单
      onLongPressStart: isMobilePlatform
          ? (d) {
              final canvasPos = _screenToCanvas(d.localPosition);
              final hitNode = _findNodeAtCanvasPos(canvasPos);
              if (hitNode != null) return; // 由节点自身的 onLongPressStart 处理
              final hitConn = _hitTestConnection(canvasPos);
              if (hitConn != null) {
                _showConnectionMenu(d.globalPosition, hitConn);
              } else {
                _showCanvasMenu(d.globalPosition);
              }
            }
          : null,
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final bindings = context.read<AppState>().config.keyBindings;

          // Select all (Ctrl+A)
          final selectAll = bindings['canvas_select_all'] ?? ['Control', 'A'];
          if (selectAll.isNotEmpty &&
              _isCtrlPressed() &&
              event.logicalKey == LogicalKeyboardKey.keyA) {
            if (selectAll.contains('Control') && selectAll.contains('A')) {
              _selectAllNodes();
              return KeyEventResult.handled;
            }
          }

          // Copy (Ctrl+C) / Paste (Ctrl+V)
          //
          // 必须挡掉「正在文本框里打字」的情况：参数输入框在节点编辑器里遍地都是，
          // 在输入框里按 Ctrl+C 应该复制文字，而不是把整个选区复制成节点。
          // 键名沿用可配置的 keyBindings 约定，缺省即 Ctrl+C / Ctrl+V。
          if (!_editingText) {
            final copyBinding = bindings['canvas_copy'] ?? ['Control', 'C'];
            if (copyBinding.contains('Control') &&
                _isCtrlPressed() &&
                event.logicalKey == LogicalKeyboardKey.keyC &&
                _selectedNodeIds.isNotEmpty) {
              _copySelectedNodes();
              return KeyEventResult.handled;
            }
            final pasteBinding = bindings['canvas_paste'] ?? ['Control', 'V'];
            if (pasteBinding.contains('Control') &&
                _isCtrlPressed() &&
                event.logicalKey == LogicalKeyboardKey.keyV &&
                _hasClipboard) {
              _pasteNodes();
              return KeyEventResult.handled;
            }
          }

          // Delete selected (Delete key by default)
          final delBinding = bindings['canvas_delete_selected'] ?? ['Delete'];
          if (delBinding.isNotEmpty && _selectedNodeIds.isNotEmpty) {
            final keyLabel = event.logicalKey.keyLabel;
            final nonModifiers = delBinding
                .where(
                  (b) => !const {'Control', 'Shift', 'Alt', 'Meta'}.contains(b),
                )
                .toList();
            final modifiers = delBinding
                .where(
                  (b) => const {'Control', 'Shift', 'Alt', 'Meta'}.contains(b),
                )
                .toSet();
            final pressed = HardwareKeyboard.instance.logicalKeysPressed;
            final heldMods = <String>{};
            for (final k in pressed) {
              if (k == LogicalKeyboardKey.controlLeft ||
                  k == LogicalKeyboardKey.controlRight) {
                heldMods.add('Control');
              }
              if (k == LogicalKeyboardKey.shiftLeft ||
                  k == LogicalKeyboardKey.shiftRight) {
                heldMods.add('Shift');
              }
              if (k == LogicalKeyboardKey.altLeft ||
                  k == LogicalKeyboardKey.altRight) {
                heldMods.add('Alt');
              }
            }
            if (heldMods.length == modifiers.length &&
                heldMods.containsAll(modifiers) &&
                nonModifiers.length == 1 &&
                keyLabel.toLowerCase() == nonModifiers.first.toLowerCase()) {
              _deleteSelectedNodes();
              return KeyEventResult.handled;
            }
          }

          // Undo / Redo
          //
          // [FIX C2] 原来这里**硬编码** Ctrl+Z / Ctrl+Shift+Z，从不读
          // keyBindings['canvas_undo'/'canvas_redo'] —— 用户在「设置 → 快捷键」里
          // 改了这两项不会有任何反应（画布上仍是 Ctrl+Z）。现在改为按绑定匹配。
          // 同时补上 !_editingText：在参数输入框里按 Ctrl+Z 应该撤销**文字**，
          // 而不是撤销整张图（Ctrl+C/V 早就有这个守卫，撤销一直漏了）。
          if (!_editingText) {
            if (_matchesKeyBinding(
              bindings['canvas_undo'] ?? const ['Control', 'Z'],
              event,
            )) {
              _undo();
              return KeyEventResult.handled;
            }
            if (_matchesKeyBinding(
              bindings['canvas_redo'] ?? const ['Control', 'Shift', 'Z'],
              event,
            )) {
              _redo();
              return KeyEventResult.handled;
            }
          }

          // 探测模式 / 隐藏逻辑线
          //
          // [FIX C2] 这两项同样只声明在 defaultKeyBindings 与快捷键页里，编辑器从不
          // 读取（默认值是空数组，页面上显示为「（未配置）」），用户即使绑了键也毫无
          // 反应。这里接上工具栏那两个按钮（_probeMode / _hideLogic）的同一份状态。
          if (_matchesKeyBinding(
            bindings['canvas_probe_mode'] ?? const [],
            event,
          )) {
            setState(() => _probeMode = !_probeMode);
            return KeyEventResult.handled;
          }
          if (_matchesKeyBinding(
            bindings['canvas_hide_logic'] ?? const [],
            event,
          )) {
            setState(() => _hideLogic = !_hideLogic);
            return KeyEventResult.handled;
          }

          return KeyEventResult.ignored;
        },
        child: canvas,
      ),
    );

    final inner = Column(
      children: [
        // 移动端顶部工具栏/分隔线移除：改由浮动菜单栏承载（见 _buildBody 的
        // _buildMobileTopBar），避免新旧两套工具栏在画布顶部互相重叠。
        if (!isMobilePlatform) ...[
          AdaptiveTopBar(
            compactBuilder: (_) => _buildCompactDesktopTopBar(scheme, s),
            expandedBuilder: (_) => _buildExpandedDesktopTopBar(scheme, s),
          ),
          const Divider(height: 1, indent: 12, endIndent: 12),
        ],
        if (_isLogicBoxSelecting)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: context.sem.danger.withAlpha(30),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 14, color: context.sem.danger),
                const SizedBox(width: 8),
                Text(
                  s.isZh
                      ? '请在画布中框选要包含的元素，然后松开鼠标'
                      : 'Box-select elements on canvas, then release',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.sem.danger,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() {
                    _isLogicBoxSelecting = false;
                    _pendingLogicType = null;
                  }),
                  child: Text(
                    s.isZh ? '取消' : 'Cancel',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ClipRRect(
            key: _canvasKey,
            borderRadius: const BorderRadius.only(
              bottomLeft: Radius.circular(12),
              bottomRight: Radius.circular(12),
            ),
            child: DragTarget<Object>(
              onAcceptWithDetails: (details) {
                // [FIX H-5] 改用画布自身的 RenderBox，避免页面级 context 引入顶栏偏移
                final rb =
                    _canvasKey.currentContext?.findRenderObject() as RenderBox?;
                final local = rb == null
                    ? details.offset
                    : rb.globalToLocal(details.offset);
                final canvasPos = _screenToCanvas(local);
                final data = details.data;
                if (data is PipelineStepType) {
                  _addNodeAt(data, canvasPos);
                } else if (data is LogicGateType) {
                  _addGateAt(data, canvasPos);
                }
              },
              builder: (ctx, candidateData, rejectedData) => Stack(
                children: [
                  focusedCanvas,
                  if (context.read<AppState>().config.debugMode)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      right: 80,
                      child: IgnorePointer(
                        child: Text(
                          GraphExecutor.describeGraph(
                            PipelineGraph(
                              nodes: _nodes,
                              connections: _connections,
                              logicBlocks: _logicBlocks,
                            ),
                          ),
                          // 移动端：调试(探测)状态描述不换行，单行省略；桌面端保持原样。
                          maxLines: isMobilePlatform ? 1 : null,
                          overflow: isMobilePlatform
                              ? TextOverflow.ellipsis
                              : null,
                          style: TextStyle(
                            fontSize: 10,
                            color: scheme.onSurface.withAlpha(128),
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),
                  // 移动端：右侧浮动工具列已删除（返回 / AI / 横竖屏 / 整理 / 定位源
                  // 等功能均已迁移到顶部浮动菜单栏与底部工具条，此处不再重复渲染，
                  // 避免与底部/顶部控件重叠。桌面端仍保留右侧浮动控件。
                  if (!isMobilePlatform)
                    Positioned(
                      right: controlsRightInset,
                      top: 12,
                      bottom: aiEnabled ? 60 : 12,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _buildCanvasControls(scheme, s),
                      ),
                    ),
                  // 左侧中间 ">" 按钮：展开/收起 AI 侧边面板（仅桌面端内嵌抽屉；
                  // 移动端改为浮动按钮触发的底部弹层，见 _openAiSheet）
                  if (aiEnabled && !isMobilePlatform)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // AI 侧边抽屉（收起时宽度 0）。
                          //
                          // 高度裁切审计（task-2）：抽屉的 top/bottom 由画布
                          // 视口决定，而画布已在 WindowChrome 之内（顶部整体
                          // 下移 36px），所以抽屉头部不会再被 Linux CSD 压住；
                          // 视口高度扣除了底部工具条，输入框也不会被底栏裁掉。
                          // 桌面端无软键盘 viewInsets，无需额外避让。
                          AnimatedContainer(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            // 拖出为浮动小窗 / 外置到系统窗口时抽屉让位
                            // （同一面板不能同时出现两份）
                            width:
                                (_aiDrawerOpen && !_aiDetached && !_aiExternal)
                                ? 420
                                : 0,
                            // Hiding the drawer must not dispose the request,
                            // tool state, draft, attachments or pending graph.
                            child: !_aiDetached && !_aiExternal
                                ? ClipRect(
                                    child: OverflowBox(
                                      alignment: Alignment.centerLeft,
                                      minWidth: 420,
                                      maxWidth: 420,
                                      child: Visibility(
                                        visible: _aiDrawerOpen,
                                        maintainState: true,
                                        child: ExcludeFocus(
                                          excluding: !_aiDrawerOpen,
                                          child: _buildAiPanel(
                                            s,
                                            key: _aiPanelKey,
                                            startExpanded: true,
                                            onCollapseRequested: () => setState(
                                              () => _aiDrawerOpen = false,
                                            ),
                                            onInlineFloat: () => setState(() {
                                              _aiDrawerOpen = false;
                                              _aiDetached = true;
                                              _aiMinimized = false;
                                              _aiExternal = false;
                                            }),
                                            onFloatOut: () =>
                                                _openExternalPanel(
                                                  DetachedPanel.ai,
                                                ),
                                            initialMessages: _aiSessionCache,
                                            onApiReady: (api) =>
                                                _aiPanelApi = api,
                                            onTitleGenerated: (title) =>
                                                setState(
                                                  () => _aiSessionTitle = title,
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          // 展开/收起切换按钮（左侧中间）
                          //
                          // [UI 统一] 原先 width 18 / height 52 / radius 0，是一个直角窄条：
                          // 与全局 8~12 圆角语言不一致，且贴边的直角在手柄这种"凸出"形态上
                          // 观感生硬。这里统一为 20×56 + 右侧 10 圆角（左侧保持直角，因为它
                          // 始终贴着抽屉右边缘/画布左边缘），图标尺寸走 AppControlSize 令牌，
                          // 与编辑器内其他控件同源，不再出现 16/17/18 混用。
                          // 拖出为浮动小窗 / 外置后，抽屉把手一并隐藏（面板已不在左边缘）
                          if (!_aiDetached && !_aiExternal)
                            Align(
                              alignment: Alignment.center,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  key: const ValueKey('ai-drawer-toggle'),
                                  onTap: () {
                                    setState(
                                      () => _aiDrawerOpen = !_aiDrawerOpen,
                                    );
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: AnimatedContainer(
                                    duration:
                                        MediaQuery.disableAnimationsOf(context)
                                        ? Duration.zero
                                        : const Duration(milliseconds: 160),
                                    curve: Curves.easeOutCubic,
                                    width: 20,
                                    height: 56,
                                    decoration: BoxDecoration(
                                      color: scheme.surface.withAlpha(200),
                                      borderRadius:
                                          const BorderRadius.horizontal(
                                            right: Radius.circular(10),
                                          ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withAlpha(40),
                                          blurRadius: 6,
                                          offset: const Offset(1, 0),
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      _aiDrawerOpen
                                          ? Icons.chevron_left
                                          : Icons.chevron_right,
                                      size: AppControlSize.regular.iconSize,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    return _glassWrap(inner, scheme);
  }

  // ── 节点 Widget ──

  Offset _canvasFromGlobal(Offset global) {
    // [FIX H-5] 改用画布自身的 RenderBox，与 DragTarget 落点修正保持一致
    final rb = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    final local = rb == null ? global : rb.globalToLocal(global);
    return _screenToCanvas(local);
  }

  void _onPortDragStart(String nodeId, String portKind) {
    setState(() {
      _dragFromNodeId = nodeId;
      _dragPort = portKind;
    });
    _dragLineEndNotifier.value = _dragLineEnd;
  }

  void _onPortDragUpdate(Offset globalPos) {
    // 只更新 notifier：临时连线由独立 CustomPaint 订阅重绘，不重建整页
    final p = _canvasFromGlobal(globalPos);
    _dragLineEnd = p;
    _dragLineEndNotifier.value = p;
  }

  /// 探测模式：根据鼠标位置判断悬停在哪个端口上，并给出信号提示
  void _updateProbe(Offset localPos) {
    if (!mounted) return;
    try {
      _updateProbeInner(localPos);
    } catch (_) {
      // 探测异常不影响渲染，避免灰屏
      if (mounted && (_probeTooltip != null || _probeTooltipPos != null)) {
        setState(() {
          _probeTooltip = null;
          _probeTooltipPos = null;
        });
      }
    }
  }

  void _updateProbeInner(Offset localPos) {
    final canvasPos = _screenToCanvas(localPos);
    final zh = context.read<AppState>().config.language == 'zh';
    const hitR = 14.0;

    for (final n in _nodes.reversed) {
      if (n.isGate) {
        final g = n.gate;
        if (g == null) continue;
        // 逻辑门输出端口（右侧端口区中心）
        final go = Offset(
          n.x + _portZoneW + _gateW + _portZoneW / 2,
          n.y + _gateH / 2,
        );
        if ((canvasPos - go).distance <= hitR) {
          final outVal = _gateOutputValue(n);
          setState(() {
            _probeTooltip = zh
                ? '输出: ${g.symbol(true)} = $outVal'
                : 'Output: ${g.symbol(false)} = $outVal';
            _probeTooltipPos = go;
          });
          return;
        }
        // 逻辑门输入端口（spaceEvenly 布局，恒1/恒0 无输入）
        final inputCount = g.inputCount;
        for (var i = 0; i < inputCount; i++) {
          final portY = n.y + _gateH * (i + 1) / (inputCount + 1);
          final gi = Offset(n.x + _portZoneW / 2, portY);
          if ((canvasPos - gi).distance <= hitR) {
            final v = _gateInputValue(n, i);
            setState(() {
              _probeTooltip = zh ? '输入$i: $v' : 'Input$i: $v';
              _probeTooltipPos = gi;
            });
            return;
          }
        }
      } else {
        // 普通节点：端口列垂直居中于 _nodeH，上下两个 16px 圆点
        final colTop = n.y + (_nodeH - 38) / 2;
        const dotR = 8.0;
        const gap = 6.0;
        final dot1Y = colTop + dotR;
        final dot2Y = colTop + 16 + gap + dotR;
        final rx = n.x + 16 + _nodeWFor(n.type) + 8;
        final lx = n.x + 8;
        // 右侧：数据输出(上) / 状态输出(下)
        final dataOut = Offset(rx, dot1Y);
        if ((canvasPos - dataOut).distance <= hitR && n.hasOutput) {
          setState(() {
            _probeTooltip = zh
                ? '数据输出: ${n.outputType?.name ?? '?'}'
                : 'Data out: ${n.outputType?.name ?? '?'}';
            _probeTooltipPos = dataOut;
          });
          return;
        }
        final statusOut = Offset(rx, dot2Y);
        if ((canvasPos - statusOut).distance <= hitR && n.hasControlOutput) {
          setState(() {
            _probeTooltip = zh ? '状态输出: 1 (成功)' : 'Status out: 1 (success)';
            _probeTooltipPos = statusOut;
          });
          return;
        }
        // 左侧：数据输入(上) / 使能输入(下)
        final dataIn = Offset(lx, dot1Y);
        if ((canvasPos - dataIn).distance <= hitR && n.hasInput) {
          setState(() {
            _probeTooltip = zh
                ? '数据输入: ${n.inputTypes.isNotEmpty ? n.inputTypes.first.name : '?'}'
                : 'Data in: ${n.inputTypes.isNotEmpty ? n.inputTypes.first.name : '?'}';
            _probeTooltipPos = dataIn;
          });
          return;
        }
        final enableIn = Offset(lx, dot2Y);
        if ((canvasPos - enableIn).distance <= hitR && n.hasControlInput) {
          setState(() {
            _probeTooltip = zh ? '使能输入: 1 (悬空默认)' : 'Enable in: 1 (default)';
            _probeTooltipPos = enableIn;
          });
          return;
        }
      }
    }
    // 没有悬停在端口上
    if (_probeTooltip != null || _probeTooltipPos != null) {
      setState(() {
        _probeTooltip = null;
        _probeTooltipPos = null;
      });
    }
  }

  /// 计算逻辑门输入信号值（带防环）
  String _gateInputValue(PipelineNode n, int index) {
    final conns = _connections
        .where((c) => c.toNodeId == n.id && c.kind == 'control')
        .toList();
    if (index < conns.length) {
      final src = _nodes
          .where((s) => s.id == conns[index].fromNodeId)
          .firstOrNull;
      if (src != null && src.isGate) {
        return _gateOutputValue(src, <String>{n.id});
      }
      return '1';
    }
    return '?';
  }

  /// 计算逻辑门输出信号值（根据输入与门类型），visited 防止环路导致栈溢出
  String _gateOutputValue(PipelineNode n, [Set<String>? visited]) {
    final v = visited ?? <String>{};
    if (v.contains(n.id)) return '?'; // 检测到环路，返回未知
    v.add(n.id);
    try {
      final g = n.gate;
      if (g == null) return '?';
      if (g.isConstant) {
        return g == LogicGateType.const1 ? '1' : '0';
      }
      if (g == LogicGateType.timeTrigger ||
          g == LogicGateType.random ||
          g == LogicGateType.filenameMatch ||
          g == LogicGateType.extensionMatch) {
        return '?';
      }
      final inputs = _connections
          .where((c) => c.toNodeId == n.id && c.kind == 'control')
          .toList();
      final values = inputs.map((c) {
        final src = _nodes.where((s) => s.id == c.fromNodeId).firstOrNull;
        if (src != null && src.isGate) {
          return int.tryParse(_gateOutputValue(src, v)) ?? 0;
        }
        // 状态输出源视为 1
        return 1;
      }).toList();
      if (values.isEmpty) return '?';
      final all1 = values.every((x) => x == 1);
      final any1 = values.any((x) => x == 1);
      switch (g) {
        case LogicGateType.and:
          return all1 ? '1' : '0';
        case LogicGateType.or:
          return any1 ? '1' : '0';
        case LogicGateType.nand:
          return all1 ? '0' : '1';
        case LogicGateType.nor:
          return any1 ? '0' : '1';
        case LogicGateType.not:
          return values.first == 1 ? '0' : '1';
        case LogicGateType.xor:
          return values.where((x) => x == 1).length % 2 == 1 ? '1' : '0';
        case LogicGateType.xnor:
          return values.where((x) => x == 1).length % 2 == 1 ? '0' : '1';
        case LogicGateType.timeTrigger:
          return _timeTriggerValue(n);
        default:
          return '?';
      }
    } finally {
      v.remove(n.id);
    }
  }

  /// 时间触发器：根据节点参数（日期/起始时间/结束时间）判断当前系统时间是否命中。
  /// 参数：tt_date(yyyy-MM-dd，空=每天), tt_start(HH:mm), tt_end(HH:mm，空=精确时刻)
  String _timeTriggerValue(PipelineNode n) {
    final now = DateTime.now();
    final dateStr = (n.params['tt_date'] as String?) ?? '';
    if (dateStr.isNotEmpty) {
      final today =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      if (today != dateStr) return '0';
    }
    final start = (n.params['tt_start'] as String?) ?? '';
    if (start.isEmpty) return '0';
    final s = _parseHM(start);
    final cur = now.hour * 60 + now.minute;
    final end = (n.params['tt_end'] as String?) ?? '';
    if (end.isEmpty) return cur == s ? '1' : '0';
    final e = _parseHM(end);
    if (s <= e) return (cur >= s && cur <= e) ? '1' : '0';
    // 跨天范围（如 22:00-06:00）
    return (cur >= s || cur <= e) ? '1' : '0';
  }

  int _parseHM(String hm) {
    final parts = hm.split(':');
    if (parts.length != 2) return -1;
    return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
  }

  /// 时间触发器配置对话框：日期选择器 + 时间选择器

  /// 逻辑门信息编辑器（非时间触发器的普通门）：显示 ANSI 符号、功能说明、
  /// 真值表与端口说明。参数不可编辑，仅展示信息。
  Widget _buildGateInfoEditor(PipelineNode node, bool isZh) {
    final scheme = Theme.of(context).colorScheme;
    final gate = node.gate!;
    final iec = context.read<AppState>().config.gateStd == 'iec';
    final zh = isZh;

    final (
      String name,
      String desc,
      List<List<String>> truthTable,
    ) = switch (gate) {
      LogicGateType.and => (
        zh ? '与门 (AND)' : 'AND Gate',
        zh ? '所有输入为 1 时输出 1，否则输出 0' : 'Outputs 1 only when ALL inputs are 1',
        [
          [zh ? '输入' : 'IN', zh ? '输出' : 'OUT'],
          ['0 · 0', '0'],
          ['0 · 1', '0'],
          ['1 · 0', '0'],
          ['1 · 1', '1'],
        ],
      ),
      LogicGateType.or => (
        zh ? '或门 (OR)' : 'OR Gate',
        zh ? '任一输入为 1 时输出 1，否则输出 0' : 'Outputs 1 when ANY input is 1',
        [
          [zh ? '输入' : 'IN', zh ? '输出' : 'OUT'],
          ['0 · 0', '0'],
          ['0 · 1', '1'],
          ['1 · 0', '1'],
          ['1 · 1', '1'],
        ],
      ),
      LogicGateType.not => (
        zh ? '非门 (NOT)' : 'NOT Gate',
        zh ? '输入取反：输入 1 输出 0，输入 0 输出 1' : 'Inverts the input signal',
        [
          [zh ? '输入' : 'IN', zh ? '输出' : 'OUT'],
          ['0', '1'],
          ['1', '0'],
        ],
      ),
      LogicGateType.nand => (
        zh ? '与非门 (NAND)' : 'NAND Gate',
        zh
            ? '与门的取反：所有输入为 1 时输出 0，否则输出 1'
            : 'AND then inverted: outputs 0 only when ALL inputs are 1',
        [
          [zh ? '输入' : 'IN', zh ? '输出' : 'OUT'],
          ['0 · 0', '1'],
          ['0 · 1', '1'],
          ['1 · 0', '1'],
          ['1 · 1', '0'],
        ],
      ),
      LogicGateType.nor => (
        zh ? '或非门 (NOR)' : 'NOR Gate',
        zh
            ? '或门的取反：任一输入为 1 时输出 0，否则输出 1'
            : 'OR then inverted: outputs 0 when ANY input is 1',
        [
          [zh ? '输入' : 'IN', zh ? '输出' : 'OUT'],
          ['0 · 0', '1'],
          ['0 · 1', '0'],
          ['1 · 0', '0'],
          ['1 · 1', '0'],
        ],
      ),
      LogicGateType.xor => (
        zh ? '异或门 (XOR)' : 'XOR Gate',
        zh
            ? '输入不同时输出 1，相同时输出 0'
            : 'Outputs 1 when inputs differ, 0 when they match',
        [
          [zh ? '输入' : 'IN', zh ? '输出' : 'OUT'],
          ['0 · 0', '0'],
          ['0 · 1', '1'],
          ['1 · 0', '1'],
          ['1 · 1', '0'],
        ],
      ),
      LogicGateType.xnor => (
        zh ? '同或门 (XNOR)' : 'XNOR Gate',
        zh
            ? '输入相同时输出 1，不同时输出 0'
            : 'Outputs 1 when inputs match, 0 when they differ',
        [
          [zh ? '输入' : 'IN', zh ? '输出' : 'OUT'],
          ['0 · 0', '1'],
          ['0 · 1', '0'],
          ['1 · 0', '0'],
          ['1 · 1', '1'],
        ],
      ),
      LogicGateType.const1 => (
        zh ? '恒 1 (HIGH)' : 'Constant 1 (HIGH)',
        zh ? '恒定输出 1，无需输入，常用于强制启用下游' : 'Always outputs 1, no inputs needed',
        [
          [zh ? '输出' : 'OUT'],
          ['1'],
        ],
      ),
      LogicGateType.const0 => (
        zh ? '恒 0 (LOW)' : 'Constant 0 (LOW)',
        zh ? '恒定输出 0，无需输入，常用于禁用下游' : 'Always outputs 0, no inputs needed',
        [
          [zh ? '输出' : 'OUT'],
          ['0'],
        ],
      ),
      // [FIX C1] 时间触发器走的是 _buildTimeTriggerEditor（见 _buildStepEditor 的
      // 提前 return），这一支实际不可达。但 switch 必须穷尽枚举，所以保留为
      // **防御性兜底**：真被以别的方式调用到时也应给出可读文案，而不是原来的
      // 空描述 + 空真值表。真值表由 _buildTimeTriggerEditor 负责展示。
      LogicGateType.timeTrigger => (
        zh ? '时间触发器' : 'Time Trigger',
        zh
            ? '系统时间命中设定区间时输出 1，否则输出 0'
            : 'Outputs 1 while the system clock is inside the configured window',
        const [],
      ),
      LogicGateType.random => (
        zh ? '随机门' : 'Random Gate',
        zh
            ? '按设定概率输出信号'
            : 'Outputs a stable signal based on configured probability',
        const [],
      ),
      LogicGateType.filenameMatch => (
        zh ? '文本包含' : 'Text Contains',
        zh ? '待测文本包含匹配文本时输出 1' : 'Outputs 1 when text contains the pattern',
        const [],
      ),
      LogicGateType.extensionMatch => (
        zh ? '文本后缀' : 'Text Suffix',
        zh ? '待测文本以匹配文本结尾时输出 1' : 'Outputs 1 when text ends with the pattern',
        const [],
      ),
    };

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题 + 符号
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer.withAlpha(160),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: scheme.tertiary.withAlpha(100)),
                ),
                child: _gateIcon(gate, iec, scheme, width: 44, height: 44),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      desc,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.outline,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 12),

          // 端口信息
          _infoRow(
            scheme,
            Icons.login,
            zh ? '输入端口' : 'Inputs',
            gate.isConstant
                ? (zh ? '无（恒值输出）' : 'None (constant output)')
                : '${gate.inputCount} × ${zh ? '红色逻辑端口' : 'red logic port'}',
          ),
          const SizedBox(height: 8),
          _infoRow(
            scheme,
            Icons.logout,
            zh ? '输出端口' : 'Output',
            zh ? '1 × 右侧红色逻辑端口' : '1 × red logic port on the right',
          ),

          // 真值表
          if (truthTable.length > 1) ...[
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Text(
              zh ? '真值表' : 'Truth Table',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Center(child: _truthTable(scheme, truthTable)),
          ],
        ],
      ),
    );
  }

  Widget _infoRow(
    ColorScheme scheme,
    IconData icon,
    String label,
    String value,
  ) {
    return Row(
      children: [
        Icon(icon, size: 14, color: scheme.primary),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        const Spacer(),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12, color: scheme.onSurface),
          ),
        ),
      ],
    );
  }

  Widget _truthTable(ColorScheme scheme, List<List<String>> rows) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withAlpha(60),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Table(
        columnWidths: const {0: FlexColumnWidth(), 1: FlexColumnWidth()},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: TableBorder.all(
          color: scheme.outlineVariant.withAlpha(80),
          width: 0.8,
        ),
        children: [
          for (var i = 0; i < rows.length; i++)
            TableRow(
              decoration: BoxDecoration(
                color: i == 0 ? scheme.primaryContainer.withAlpha(120) : null,
              ),
              children: rows[i]
                  .map(
                    (cell) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      child: Text(
                        cell,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: i == 0
                              ? scheme.onPrimaryContainer
                              : scheme.onSurface,
                          fontWeight: i == 0
                              ? FontWeight.w700
                              : FontWeight.w400,
                          fontFamily: AppTheme.monoFont,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
        ],
      ),
    );
  }

  DateTime? _parseDate(String s) {
    final parts = s.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  /// 逻辑门节点的属性面板标题
  String _gatePropertyTitle(PipelineNode node, AppStrings s) {
    final gate = node.gate;
    if (gate == null) return s.isZh ? '逻辑门' : 'Logic Gate';
    return switch (gate) {
      LogicGateType.and => s.isZh ? '与门 (AND)' : 'AND Gate',
      LogicGateType.or => s.isZh ? '或门 (OR)' : 'OR Gate',
      LogicGateType.not => s.isZh ? '非门 (NOT)' : 'NOT Gate',
      LogicGateType.nand => s.isZh ? '与非门 (NAND)' : 'NAND Gate',
      LogicGateType.nor => s.isZh ? '或非门 (NOR)' : 'NOR Gate',
      LogicGateType.xor => s.isZh ? '异或门 (XOR)' : 'XOR Gate',
      LogicGateType.xnor => s.isZh ? '同或门 (XNOR)' : 'XNOR Gate',
      LogicGateType.const1 => s.isZh ? '恒 1' : 'Constant 1',
      LogicGateType.const0 => s.isZh ? '恒 0' : 'Constant 0',
      LogicGateType.timeTrigger => s.isZh ? '时间触发器' : 'Time Trigger',
      LogicGateType.random => s.isZh ? '随机门' : 'Random Gate',
      LogicGateType.filenameMatch => s.isZh ? '文件名匹配' : 'Filename Match',
      LogicGateType.extensionMatch => s.isZh ? '文本后缀匹配' : 'Text Suffix Match',
    };
  }

  /// 时间触发器右面板编辑器（日期/时间选择，实时修改节点参数）
  Widget _buildConditionGateEditor(PipelineNode node, bool isZh) {
    final gate = node.gate!;
    final probability = ((node.params['probability'] as num?)?.toDouble() ?? 50)
        .clamp(0, 100)
        .toDouble();
    final pattern = node.params['pattern'] as String? ?? '';
    final label = switch (gate) {
      LogicGateType.random => isZh ? '命中概率 (%)' : 'Probability (%)',
      LogicGateType.filenameMatch => isZh ? '文本包含' : 'Text contains',
      LogicGateType.extensionMatch => isZh ? '文本后缀' : 'Text suffix',
      _ => '',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isZh ? '条件门' : 'Condition gate',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        if (gate == LogicGateType.random)
          AppSlider(
            value: probability,
            min: 0,
            max: 100,
            divisions: 100,
            label: probability.toStringAsFixed(0),
            onChanged: (value) =>
                setState(() => node.params['probability'] = value),
          )
        else ...[
          TextFormField(
            initialValue: node.params['text'] as String? ?? '',
            decoration: InputDecoration(
              hintText: isZh ? '待测文本' : 'Text to test',
              isDense: true,
            ),
            onChanged: (value) => node.params['text'] = value,
          ),
          const SizedBox(height: 6),
          TextFormField(
            initialValue: pattern,
            decoration: InputDecoration(
              hintText: isZh ? '匹配文本' : 'Match pattern',
              isDense: true,
            ),
            onChanged: (value) => node.params['pattern'] = value,
          ),
        ],
        const SizedBox(height: 6),
        Text(
          isZh ? '通过控制线连接到步骤的使能端。' : 'Connect to a step enable input.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildTimeTriggerEditor(PipelineNode node, bool isZh) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    var dateStr = (node.params['tt_date'] as String?) ?? '';
    final startStr = (node.params['tt_start'] as String?) ?? '09:00';
    final endStr = (node.params['tt_end'] as String?) ?? '';
    final startHM = _parseHM(startStr);
    var startTime = startHM >= 0
        ? TimeOfDay(hour: startHM ~/ 60, minute: startHM % 60)
        : const TimeOfDay(hour: 9, minute: 0);
    final endHM = _parseHM(endStr);
    var endTime = endHM >= 0
        ? TimeOfDay(hour: endHM ~/ 60, minute: endHM % 60)
        : null;

    void doSave() {
      _pushUndo();
      setState(() {
        node.params['tt_date'] = dateStr;
        node.params['tt_start'] =
            '${startTime.hour.toString().padLeft(2, '0')}:${startTime.minute.toString().padLeft(2, '0')}';
        if (endTime != null) {
          node.params['tt_end'] =
              '${endTime!.hour.toString().padLeft(2, '0')}:${endTime!.minute.toString().padLeft(2, '0')}';
        } else {
          node.params.remove('tt_end');
        }
      });
      _commitChange();
    }

    return StatefulBuilder(
      builder: (ctx, setDlg) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 日期卡片
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.primaryContainer.withAlpha(50),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: scheme.primary.withAlpha(60)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.calendar_today_outlined,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isZh ? '日期' : 'Date',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        GestureDetector(
                          onTap: () async {
                            final picked = await showAppDatePicker(
                              context: ctx,
                              initialDate: _parseDate(dateStr) ?? now,
                              firstDate: DateTime(now.year - 1),
                              lastDate: DateTime(now.year + 2),
                            );
                            if (picked != null) {
                              setDlg(
                                () => dateStr =
                                    '${picked.year.toString().padLeft(4, '0')}-'
                                    '${picked.month.toString().padLeft(2, '0')}-'
                                    '${picked.day.toString().padLeft(2, '0')}',
                              );
                              doSave();
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surface.withAlpha(160),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              dateStr.isEmpty
                                  ? (isZh ? '每天（不限日期）' : 'Every day (no date)')
                                  : dateStr,
                              style: TextStyle(
                                fontSize: 12,
                                color: dateStr.isEmpty
                                    ? scheme.outline
                                    : scheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (dateStr.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        setDlg(() => dateStr = '');
                        doSave();
                      },
                      tooltip: isZh ? '清除日期' : 'Clear',
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // 起始时间卡片
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer.withAlpha(50),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: scheme.secondary.withAlpha(60)),
              ),
              child: Row(
                children: [
                  Icon(Icons.play_arrow, size: 18, color: scheme.secondary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isZh ? '起始时间' : 'Start Time',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        GestureDetector(
                          onTap: () async {
                            final t = await showAppTimePicker(
                              context: ctx,
                              initialTime: startTime,
                              initialEntryMode: TimePickerEntryMode.input,
                            );
                            if (t != null) {
                              setDlg(() => startTime = t);
                              doSave();
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surface.withAlpha(160),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.schedule, size: 14),
                                const SizedBox(width: 4),
                                Text(
                                  '${startTime.hour.toString().padLeft(2, '0')}:${startTime.minute.toString().padLeft(2, '0')}',
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // 结束时间卡片
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: endTime != null
                    ? scheme.tertiaryContainer.withAlpha(50)
                    : scheme.surfaceContainerHighest.withAlpha(30),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: endTime != null
                      ? scheme.tertiary.withAlpha(60)
                      : scheme.outlineVariant.withAlpha(60),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.stop,
                    size: 18,
                    color: endTime != null ? scheme.tertiary : scheme.outline,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isZh ? '结束时间' : 'End Time',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        if (endTime == null)
                          GestureDetector(
                            onTap: () {
                              setDlg(
                                () => endTime = TimeOfDay(
                                  hour: startTime.hour,
                                  minute: (startTime.minute + 1) % 60,
                                ),
                              );
                              doSave();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surface.withAlpha(160),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                isZh ? '精确时刻（无结束时间）' : 'Exact moment (no end)',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.outline,
                                ),
                              ),
                            ),
                          )
                        else
                          Row(
                            children: [
                              GestureDetector(
                                onTap: () async {
                                  final t = await showAppTimePicker(
                                    context: ctx,
                                    initialTime: endTime!,
                                    initialEntryMode: TimePickerEntryMode.input,
                                  );
                                  if (t != null) {
                                    setDlg(() => endTime = t);
                                    doSave();
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.surface.withAlpha(160),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.schedule, size: 14),
                                      const SizedBox(width: 4),
                                      Text(
                                        '${endTime!.hour.toString().padLeft(2, '0')}:${endTime!.minute.toString().padLeft(2, '0')}',
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: () {
                                  setDlg(() => endTime = null);
                                  doSave();
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.error.withAlpha(30),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Icon(
                                    Icons.close,
                                    size: 14,
                                    color: scheme.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 说明
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withAlpha(60),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 14, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isZh
                          ? '当系统时间匹配日期和起始时间范围时，输出 1（控制信号高电平），否则输出 0。'
                                '无结束时间时，仅在起始时精确时刻输出 1。'
                          : 'Outputs 1 (control signal HIGH) when system time matches the date and time range. '
                                'Without end time, outputs 1 at the exact start time.',
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.outline,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 计算拖拽连线的起点端口坐标
  /// 端口布局：左侧上方=数据输入，左侧下方=使能输入（红），
  /// 右侧上方=数据输出，右侧下方=状态输出（红）
  Offset _dragLineStart() {
    if (_dragFromNodeId == null) return Offset.zero;
    final node = _nodes.firstWhere(
      (n) => n.id == _dragFromNodeId,
      orElse: () => PipelineNode(id: '', type: PipelineStepType.start),
    );

    // 逻辑门节点
    if (node.isGate) {
      final g = node.gate;
      final inputCount = g?.inputCount ?? 0;
      if (_dragPort == 'gateOut') {
        return Offset(
          node.x + _portZoneW + _gateW + _portZoneW / 2,
          node.y + _gateH / 2,
        );
      }
      // gateIn：第一个输入圆圈位置（spaceEvenly）
      if (inputCount > 0) {
        return Offset(
          node.x + _portZoneW / 2,
          node.y + _gateH / (inputCount + 1),
        );
      }
      return Offset(node.x + _portZoneW / 2, node.y + _gateH / 2);
    }

    // 普通节点：端口列垂直居中于 _nodeH，上下两个 16px 圆点
    final colTop = node.y + (_nodeH - 38) / 2;
    const dotR = 8.0;
    const gap = 6.0;
    final dot1Y = colTop + dotR; // 上方圆点（数据）
    final dot2Y = colTop + 16 + gap + dotR; // 下方圆点（控制）
    switch (_dragPort) {
      case 'dataOut':
        return Offset(node.x + 16 + _nodeWFor(node.type) + 8, dot1Y);
      case 'dataIn':
        return Offset(node.x + 8, dot1Y);
      case 'statusOut':
        return Offset(node.x + 16 + _nodeWFor(node.type) + 8, dot2Y);
      case 'enableIn':
        return Offset(node.x + 8, dot2Y);
      default:
        return Offset(node.x, node.y);
    }
  }

  void _onPortDragEnd() {
    if (_dragFromNodeId != null && _dragLineEnd != null) {
      final target = _findNodeAtCanvasPos(_dragLineEnd!);
      if (target != null && target.id != _dragFromNodeId) {
        // [FIX M-20] 命中目标端口，由「源端口类型 + 目标端口类型」共同决定连线 kind，
        // 不再仅按源端口类型用整节点包围盒判定；无法命中任何端口则取消建连。
        final tgtPort = _hitPortOnNode(target, _dragLineEnd!);
        if (tgtPort != null) {
          final resolved = _resolveConnectionKind(
            _dragPort,
            tgtPort,
            _dragFromNodeId!,
            target.id,
          );
          if (resolved != null) {
            _addConnection(resolved.$1, resolved.$2, resolved.$3);
          }
        }
      }
    }
    setState(() {
      _dragFromNodeId = null;
      _dragLineEnd = null;
    });
    _dragLineEndNotifier.value = null;
  }

  /// [FIX M-20] 命中节点的端口：返回画布坐标系下最近的端口种类（dataOut/dataIn/statusOut/enableIn/gateOut/gateIn），无命中返回 null。
  String? _hitPortOnNode(PipelineNode node, Offset pos) {
    final candidates = <(String, Offset)>[];
    if (node.isGate) {
      if (node.hasGateOutput) {
        candidates.add((
          'gateOut',
          _hitPortPos(node, isOutput: true, isControl: true),
        ));
      }
      if (node.hasGateInput) {
        final inputCount = node.gate?.inputCount ?? 0;
        if (inputCount <= 0) {
          candidates.add((
            'gateIn',
            _hitPortPos(node, isOutput: false, isControl: true),
          ));
        } else {
          for (var i = 0; i < inputCount; i++) {
            candidates.add((
              'gateIn',
              _hitPortPos(
                node,
                isOutput: false,
                isControl: true,
                gateInputIndex: i,
              ),
            ));
          }
        }
      }
    } else {
      if (node.hasOutput) {
        candidates.add((
          'dataOut',
          _hitPortPos(node, isOutput: true, isControl: false),
        ));
      }
      if (node.hasInput) {
        candidates.add((
          'dataIn',
          _hitPortPos(node, isOutput: false, isControl: false),
        ));
      }
      if (node.hasControlOutput) {
        candidates.add((
          'statusOut',
          _hitPortPos(node, isOutput: true, isControl: true),
        ));
        candidates.add((
          'enableIn',
          _hitPortPos(node, isOutput: false, isControl: true),
        ));
      }
    }
    var best = '';
    var bestDist = double.infinity;
    for (final c in candidates) {
      final d = (c.$2 - pos).distance;
      if (d < bestDist) {
        bestDist = d;
        best = c.$1;
      }
    }
    // 触屏手指遮挡端口且坐标转换后更难精确命中，扩大有效热区。
    final portThreshold = isMobilePlatform ? 56.0 : 14.0;
    return bestDist <= portThreshold ? best : null;
  }

  /// [FIX M-20] 由源端口与目标端口类型共同决定连线方向与 kind，复用 _addConnection 的建连校验语义。
  /// 仅「控制输出→控制输入」「数据输出→数据输入」合法；其余组合（如状态端口→数据输入）返回 null 取消建连。
  (String, String, String)? _resolveConnectionKind(
    String srcPort,
    String tgtPort,
    String srcId,
    String tgtId,
  ) {
    final isControlOut = srcPort == 'statusOut' || srcPort == 'gateOut';
    final isControlIn = srcPort == 'enableIn' || srcPort == 'gateIn';
    final tgtControlOut = tgtPort == 'statusOut' || tgtPort == 'gateOut';
    final tgtControlIn = tgtPort == 'enableIn' || tgtPort == 'gateIn';
    if (isControlOut && tgtControlIn) return (srcId, tgtId, 'control');
    if (isControlIn && tgtControlOut) return (tgtId, srcId, 'control');
    if (srcPort == 'dataOut' && tgtPort == 'dataIn') {
      return (srcId, tgtId, 'data');
    }
    if (srcPort == 'dataIn' && tgtPort == 'dataOut') {
      return (tgtId, srcId, 'data');
    }
    return null;
  }

  Widget _buildNodeWidget(PipelineNode node, ColorScheme scheme, AppStrings s) {
    final selected = _selectedNodeIds.contains(node.id);
    if (node.isGate && node.gate != null) {
      return _buildGateWidget(node, node.gate!, selected, scheme, s);
    }

    // 端口构建器：isOutput=true 右侧，false 左侧；isControl=true 红色控制端口
    Widget portCircle(bool isOutput, bool isControl) {
      // 隐藏逻辑模式下不显示红色控制端口
      if (_hideLogic && isControl) return const SizedBox(width: 16, height: 16);
      final hasPort = isControl
          ? (isOutput ? node.hasControlOutput : node.hasControlInput)
          : (isOutput ? node.hasOutput : node.hasInput);
      final portKind = isControl
          ? (isOutput ? 'statusOut' : 'enableIn')
          : (isOutput ? 'dataOut' : 'dataIn');
      final portColor = isControl
          ? const Color(0xFFD32F2F) // 红色控制端口
          : (isOutput ? scheme.primary : scheme.secondary);
      return GestureDetector(
        onPanStart: hasPort ? (_) => _onPortDragStart(node.id, portKind) : null,
        onPanUpdate: hasPort
            ? (d) => _onPortDragUpdate(d.globalPosition)
            : null,
        onPanEnd: hasPort ? (_) => _onPortDragEnd() : null,
        child: MouseRegion(
          cursor: hasPort ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: hasPort ? portColor : Colors.transparent,
              border: hasPort
                  ? Border.all(color: scheme.surface, width: 2)
                  : null,
              boxShadow: hasPort && isControl
                  ? [BoxShadow(color: portColor.withAlpha(60), blurRadius: 4)]
                  : null,
            ),
          ),
        ),
      );
    }

    // 左侧端口列（上方=数据输入，下方=使能输入）
    Widget leftPorts = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        portCircle(false, false), // 数据输入
        const SizedBox(height: 6),
        portCircle(false, true), // 使能输入（红）
      ],
    );

    // 右侧端口列（上方=数据输出，下方=状态输出）
    Widget rightPorts = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        portCircle(true, false), // 数据输出
        const SizedBox(height: 6),
        portCircle(true, true), // 状态输出（红）
      ],
    );

    // 源节点特殊处理：左侧无端口（无数据输入、无使能输入）
    if (node.type == PipelineStepType.start) {
      leftPorts = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          portCircle(false, false), // 数据输入（隐藏）
          const SizedBox(height: 6),
          portCircle(false, true), // 使能输入（隐藏）
        ],
      );
    }
    // 输出节点特殊处理：右侧无端口（无数据输出），但有状态输出
    if (node.type == PipelineStepType.output) {
      rightPorts = Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          portCircle(true, false), // 数据输出（隐藏）
          const SizedBox(height: 6),
          portCircle(true, true), // 状态输出（红）
        ],
      );
    }

    Widget centerZone() {
      return Listener(
        onPointerDown: (_) {},
        behavior: HitTestBehavior.opaque,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() {
              _previewedToolboxType = null;
              _previewedLogicType = null;
              _selectedLogicBlockId = null;
              if (isMobilePlatform) _mobilePropsHiddenFor = null;
              if (_isCtrlPressed()) {
                if (_selectedNodeIds.contains(node.id)) {
                  _selectedNodeIds.remove(node.id);
                  _lastSelectedId = _selectedNodeIds.isEmpty
                      ? null
                      : _selectedNodeIds.last;
                } else {
                  _selectedNodeIds.add(node.id);
                  _lastSelectedId = node.id;
                }
              } else {
                _selectedNodeIds.clear();
                _selectedNodeIds.add(node.id);
                _lastSelectedId = node.id;
              }
            });
          },
          onPanStart: (_) => _beginNodeDrag(node.id),
          onPanUpdate: (d) => _onDragMove(d.delta),
          onPanEnd: (_) => _endNodeDrag(),
          onSecondaryTapUp: (d) => _showNodeMenu(d.globalPosition, node.id),
          onLongPressStart: isMobilePlatform
              ? (d) => _showNodeMenu(d.globalPosition, node.id)
              : null,
          child: Container(
            width: _nodeWFor(node.type),
            height: _nodeH,
            decoration: BoxDecoration(
              color: _nodeColor(
                node.type,
                scheme,
                customColor: node.params['node_color'] as int?,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? scheme.primary
                    : scheme.outlineVariant.withAlpha(100),
                width: selected ? 2 : 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: scheme.shadow.withAlpha(30),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            // 文字大小随缩放变化：订阅 _scaleNotifier，缩放时只重建节点内容，
            // 不再让整个页面 setState。
            child: ValueListenableBuilder<double>(
              valueListenable: _scaleNotifier,
              builder: (context, scale, _) => scale >= 0.6
                  ? Stack(
                      children: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                TablerIcon(
                                  _stepIcon(node.type),
                                  size: 17,
                                  color: selected
                                      ? scheme.primary
                                      : scheme.onSurface,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    s.isZh ? node.label : node.labelEn,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.onSurface,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            if (node.mediaTag.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 22,
                                  top: 2,
                                ),
                                child: Text(
                                  node.mediaTag,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: scheme.outline,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        if ((node.params['node_name'] as String? ?? '')
                            .isNotEmpty)
                          Positioned(
                            right: 0,
                            bottom: 2,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withAlpha(30),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                node.params['node_name'] as String,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                      ],
                    )
                  : Center(
                      child: Text(
                        s.isZh ? node.label : node.labelEn,
                        style: TextStyle(
                          fontSize: scale < 0.4
                              ? (13 / scale * 0.5).clamp(13.0, 40.0)
                              : (13 / scale * 0.7).clamp(13.0, 28.0),
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    ),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [leftPorts, centerZone(), rightPorts],
    );
  }

  /// 逻辑门图标：ANSI/IEEE 使用 tabler-icons 的 outline 矢量图（MIT 许可，出处见「关于 → 引用」），
  /// IEC 及恒1/恒0/时间触发器沿用程序化绘制。
  Widget _gateIcon(
    LogicGateType gate,
    bool iec,
    ColorScheme scheme, {
    required double width,
    required double height,
  }) {
    if (!iec) {
      final name = switch (gate) {
        LogicGateType.and => 'and',
        LogicGateType.or => 'or',
        LogicGateType.not => 'not',
        LogicGateType.nand => 'nand',
        LogicGateType.nor => 'nor',
        LogicGateType.xor => 'xor',
        LogicGateType.xnor => 'xnor',
        _ => null,
      };
      if (name != null) {
        return SvgPicture.asset(
          'rele/logic_gates/$name.svg',
          width: width,
          height: height,
          colorFilter: ColorFilter.mode(
            scheme.onTertiaryContainer,
            BlendMode.srcIn,
          ),
        );
      }
    }
    return CustomPaint(
      size: Size(width, height),
      painter: GateSymbolPainter(
        gate: gate,
        iec: iec,
        color: scheme.onTertiaryContainer,
      ),
    );
  }

  /// 构建逻辑门节点 widget（比常规节点小，ANSI 符号绘制）
  Widget _buildGateWidget(
    PipelineNode node,
    LogicGateType gate,
    bool selected,
    ColorScheme scheme,
    AppStrings s,
  ) {
    final inputCount = gate.inputCount;
    // 符号标准：ANSI/IEEE（特色形状）或 IEC（矩形框）
    final iec = context.read<AppState>().config.gateStd == 'iec';

    return Listener(
      onPointerDown: (_) {},
      behavior: HitTestBehavior.opaque,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() {
            _previewedToolboxType = null;
            _previewedLogicType = null;
            _selectedLogicBlockId = null;
            if (_isCtrlPressed()) {
              if (_selectedNodeIds.contains(node.id)) {
                _selectedNodeIds.remove(node.id);
                _lastSelectedId = _selectedNodeIds.isEmpty
                    ? null
                    : _selectedNodeIds.last;
              } else {
                _selectedNodeIds.add(node.id);
                _lastSelectedId = node.id;
              }
            } else {
              _selectedNodeIds.clear();
              _selectedNodeIds.add(node.id);
              _lastSelectedId = node.id;
            }
          });
        },
        onPanStart: (_) => _beginNodeDrag(node.id),
        onPanUpdate: (d) => _onDragMove(d.delta),
        onPanEnd: (_) => _endNodeDrag(),
        onSecondaryTapUp: (d) => _showNodeMenu(d.globalPosition, node.id),
        onLongPressStart: isMobilePlatform
            ? (d) => _showNodeMenu(d.globalPosition, node.id)
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 左侧输入端口（AND/OR/NAND/NOR=2个，NOT=1个，const=0个）
            if (inputCount > 0)
              SizedBox(
                width: _portZoneW,
                height: _gateH,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(inputCount, (i) {
                    return GestureDetector(
                      onPanStart: (_) => _onPortDragStart(node.id, 'gateIn'),
                      onPanUpdate: (d) => _onPortDragUpdate(d.globalPosition),
                      onPanEnd: (_) => _onPortDragEnd(),
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFD32F2F), // 红色逻辑端口
                          border: Border.all(color: scheme.surface, width: 1.5),
                        ),
                      ),
                    );
                  }),
                ),
              )
            else
              const SizedBox(width: _portZoneW, height: _gateH),
            // 中心：ANSI 符号
            GestureDetector(
              onPanStart: (_) => _beginNodeDrag(node.id),
              onPanUpdate: (d) => _onDragMove(d.delta),
              onPanEnd: (_) => _endNodeDrag(),
              child: Container(
                width: _gateW,
                height: _gateH,
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer.withAlpha(
                    selected ? 220 : 160,
                  ),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: selected
                        ? scheme.tertiary
                        : scheme.tertiary.withAlpha(80),
                    width: selected ? 2 : 1,
                  ),
                ),
                child: gate == LogicGateType.timeTrigger
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _gateIcon(
                            gate,
                            iec,
                            scheme,
                            width: _gateW,
                            height: _gateH - 18,
                          ),
                          const SizedBox(height: 1),
                          // FittedBox.scaleDown：字号被全局放大后仍能等比缩回，避免文字被 64px 容器裁切
                          Flexible(
                            fit: FlexFit.loose,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                s.isZh ? '时间触发' : 'Time Trigger',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: scheme.onTertiaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Center(
                        child: _gateIcon(
                          gate,
                          iec,
                          scheme,
                          width: _gateW,
                          height: _gateH,
                        ),
                      ),
              ),
            ),
            // 右侧输出端口
            SizedBox(
              width: _portZoneW,
              height: _gateH,
              child: Center(
                child: GestureDetector(
                  onPanStart: (_) => _onPortDragStart(node.id, 'gateOut'),
                  onPanUpdate: (d) => _onPortDragUpdate(d.globalPosition),
                  onPanEnd: (_) => _onPortDragEnd(),
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFD32F2F), // 红色逻辑端口
                      border: Border.all(color: scheme.surface, width: 1.5),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  PipelineNode? _findNodeAtCanvasPos(Offset pos) {
    final hidden = _collapsedHiddenNodeIds;
    for (final n in _nodes.reversed) {
      // 折叠块里的节点不可见，也不应该被点到
      if (hidden.contains(n.id)) continue;
      if (pos.dx >= n.x &&
          pos.dx <= n.x + _totalNodeWidth(n) &&
          pos.dy >= n.y &&
          pos.dy <= n.y + _nodeHeight(n)) {
        return n;
      }
    }
    return null;
  }

  // ── 右侧面板 ──

  /// 逻辑块虚框覆盖层。
  ///
  /// 标题栏同时是**批量拖动手柄**：按住它拖 = 框内节点整体平移。这是分组容器
  /// 一半的价值 —— 否则每次都要先框选再拖。
  ///
  /// 折叠后只留标题栏一条，框内节点连同它们的连线一起隐藏
  /// （隐藏集合见 [_collapsedHiddenNodeIds]）。
  Widget _buildLogicBlockOverlay(
    LogicBlock block,
    ColorScheme scheme,
    AppStrings s,
  ) {
    final selected = _selectedLogicBlockId == block.id;
    final collapsed = block.params['collapsed'] == true;
    final danger = context.sem.danger;
    // 折叠态给宽度设上限：逻辑块宽度由子节点包围盒算出，大图里能到上千像素，
    // 直接拿它当标题栏会横穿整个视口。
    final w = collapsed ? math.min(block.width, 280.0) : block.width;
    final h = collapsed ? 30.0 : block.height;

    void selectBlock() {
      setState(() {
        _selectedLogicBlockId = block.id;
        _selectedNodeIds.clear();
        _lastSelectedId = null;
        _previewedToolboxType = null;
      });
    }

    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Dashed border — pass hits through
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _LogicBlockPainter(
                  color: selected ? danger : danger.withAlpha(120),
                  strokeWidth: selected ? 2.0 : 1.0,
                ),
              ),
            ),
          ),
          // 标题栏：点选 + 按下即整块拖动
          Positioned(
            left: 8,
            top: 4,
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: selectBlock,
                onPanStart: (_) => _beginGroupDrag(block),
                onPanUpdate: (d) => _onDragMove(d.delta),
                onPanEnd: (_) => _endNodeDrag(),
                // 右键折叠。桌面刻意不挂 onLongPress：长按是拖拽前的自然停顿，
                // 会误触发；移动端用右上角的折叠按钮。
                onSecondaryTap: () => _toggleLogicBlockCollapsed(block),
                child: Tooltip(
                  message: s.isZh
                      ? '拖动可整体移动框内元素'
                      : 'Drag to move every boxed node',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: danger.withAlpha(selected ? 50 : 30),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _logicTypeIcon(block.type),
                          size: 12,
                          color: danger,
                        ),
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: w - 110),
                          child: Text(
                            block.label(s.isZh),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: danger,
                            ),
                          ),
                        ),
                        if (collapsed) ...[
                          const SizedBox(width: 4),
                          Text(
                            '${block.childNodeIds.length}',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: danger,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 折叠 / 编辑 / 删除
          Positioned(
            right: 8,
            top: 4,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _logicIconBtn(
                  collapsed ? Icons.unfold_more : Icons.unfold_less,
                  () => _toggleLogicBlockCollapsed(block),
                ),
                const SizedBox(width: 2),
                _logicIconBtn(Icons.edit_outlined, selectBlock),
                const SizedBox(width: 2),
                _logicIconBtn(Icons.close, () {
                  _pushUndo(); // [FIX S-1] 真正删除逻辑块（此前只清选择态，块永久驻留落盘）
                  setState(() {
                    _logicBlocks.removeWhere((b) => b.id == block.id);
                    if (_selectedLogicBlockId == block.id) {
                      _selectedLogicBlockId = null;
                    }
                  });
                  _commitChange(); // [FIX S-1] 与其它结构变更一致地落盘
                }),
              ],
            ),
          ),
          // Ports — visual only（折叠时框只剩标题栏，端口没有可对齐的中线）
          if (!collapsed) ...[
            Positioned(
              left: -6,
              top: h / 2 - 6,
              child: IgnorePointer(child: _logicPort(scheme)),
            ),
            Positioned(
              right: -6,
              top: h / 2 - 6,
              child: IgnorePointer(child: _logicPort(scheme)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _logicIconBtn(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: context.sem.danger.withAlpha(30),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Icon(icon, size: 12, color: context.sem.danger),
      ),
    );
  }

  Widget _logicPort(ColorScheme scheme) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: context.sem.danger.withAlpha(180),
        border: Border.all(color: scheme.surface, width: 2),
      ),
    );
  }

  // ── 内嵌小窗（元素/属性面板、AI 面板）的窗口件 ──
  //
  // 「拖出主界面」= 变成画布内的自由浮动小窗（与 PS 的面板拖出同一种交互），
  // 标题栏负责拖动 / 最小化 / 隐藏 / 吸附回主栏。

  /// 把浮动窗位置收进视口：纵向至少给标题栏留出可抓取的高度，
  /// 免得拖出可视区之后再也抓不回来。
  Offset _clampFloatTo(
    Offset p,
    Size view,
    double width, {
    double height = _kFloatTitleH + 8,
  }) => Offset(
    p.dx.clamp(0.0, math.max(0.0, view.width - width)),
    p.dy.clamp(0.0, math.max(0.0, view.height - height)),
  );

  /// 浮动小窗外壳：定位 + 固定尺寸 + 投影。标题栏由内容自带。
  Widget _floatingPanelBox({
    required ColorScheme scheme,
    required Offset pos,
    required double width,
    required double height,
    required Widget child,
  }) {
    return Positioned(
      left: pos.dx,
      top: pos.dy,
      child: SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          // 阴影必须画在裁剪层**外**：ClipRRect 会把 boxShadow 一起裁掉
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withAlpha(90),
                blurRadius: 22,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: child,
          ),
        ),
      ),
    );
  }

  void _winDragStart() => _winDragAccum = Offset.zero;

  /// 标题栏拖动（两个面板共用）：未拖出时累计位移过阈值即切成浮动小窗，
  /// 已拖出则跟随鼠标移动。
  void _winDragUpdate(Offset delta, {required bool ai}) {
    _winDragAccum += delta;
    final alreadyDetached = ai ? _aiDetached : _panelDetached;
    if (!alreadyDetached && _winDragAccum.distance < 24) return;
    final viewport =
        _panelViewportKey.currentContext?.findRenderObject() as RenderBox?;
    setState(() {
      if (ai) {
        if (!_aiDetached) {
          _aiDetached = true;
          _aiMinimized = false;
          _aiFloatPos ??= Offset(
            math.max(0.0, MediaQuery.sizeOf(context).width - _kFloatAiW - 40),
            96,
          );
        } else {
          _aiFloatPos = (_aiFloatPos ?? Offset.zero) + delta;
        }
        return;
      }
      final viewportSize = viewport?.size ?? MediaQuery.sizeOf(context);
      final view = isMobilePlatform
          ? viewportSize
          : Size(math.max(0, viewportSize.width - 76), viewportSize.height);
      final maxW = math.max(0.0, view.width - 16);
      final width = _panelFloatWidth
          .clamp(math.min(280.0, maxW), maxW)
          .toDouble();
      final height = _panelMinimized
          ? _kFloatTitleH
          : math.min(_panelFloatHeight, view.height);
      if (!_panelDetached) {
        final pointer =
            viewport?.globalToLocal(_winDragOrigin + _winDragAccum) ??
            const Offset(40, 40);
        _panelDetached = true;
        _panelMinimized = false;
        _panelFloatPos = _clampFloatTo(
          pointer - Offset(width / 2, 24),
          view,
          width,
          height: height,
        );
      } else {
        final current = _clampFloatTo(
          _panelFloatPos ?? const Offset(24, 24),
          view,
          width,
          height: height,
        );
        _panelFloatPos = _clampFloatTo(
          current + delta,
          view,
          width,
          height: height,
        );
      }
    });
  }

  Widget _panelAction(
    ColorScheme scheme,
    IconData icon,
    String tooltip,
    VoidCallback onTap,
  ) => IconButton(
    tooltip: tooltip,
    onPressed: onTap,
    icon: Icon(icon, size: 17),
    style: IconButton.styleFrom(
      foregroundColor: scheme.onSurfaceVariant,
      minimumSize: const Size.square(44),
      maximumSize: const Size.square(44),
      padding: const EdgeInsets.all(10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: const CircleBorder(),
    ),
  );

  /// 内嵌小窗的统一标题栏：左侧图标 + 标题，右侧最小化 / 拖出吸附 / 隐藏。
  Widget _windowTitleBar(
    ColorScheme scheme, {
    required bool zh,
    required IconData icon,
    required String title,
    required bool detached,
    required bool minimized,
    required VoidCallback onMinimize,
    required VoidCallback onToggleDetach,
    required VoidCallback onHide,
    required void Function(Offset delta) onDrag,

    /// 拖出为**真正的系统窗口**（再往外一层）。为空时不渲染这个按钮
    /// （移动端没有多窗口，面板外置也只在桌面端可用）。
    VoidCallback? onExternal,
    String? hideTooltip,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (details) {
        _winDragStart();
        _winDragOrigin = details.globalPosition;
      },
      onPanUpdate: (d) => onDrag(d.delta),
      child: Container(
        height: _kFloatTitleH,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withAlpha(35),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.outlineVariant.withAlpha(70)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 13, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ),
            _panelAction(
              scheme,
              minimized ? Icons.expand_more : Icons.remove,
              minimized ? (zh ? '展开' : 'Expand') : (zh ? '最小化' : 'Minimize'),
              onMinimize,
            ),
            _panelAction(
              scheme,
              detached ? Icons.close_fullscreen : Icons.open_in_new,
              detached
                  ? (zh ? '吸附回主界面' : 'Dock back')
                  : (zh ? '拖出为内嵌小窗' : 'Float out'),
              onToggleDetach,
            ),
            if (onExternal != null)
              _panelAction(
                scheme,
                Icons.desktop_windows_outlined,
                zh ? '拖出为独立系统窗口' : 'Open in system window',
                onExternal,
              ),
            _panelAction(
              scheme,
              Icons.close,
              hideTooltip ?? (zh ? '隐藏' : 'Hide'),
              onHide,
            ),
          ],
        ),
      ),
    );
  }

  /// 元素 / 属性面板的标题栏。
  Widget _panelTitleBar(ColorScheme scheme, AppStrings s) => _windowTitleBar(
    scheme,
    zh: s.isZh,
    icon: _panelDetached ? Icons.open_in_new : Icons.widgets_outlined,
    title: s.isZh ? '元素 / 属性' : 'Elements / Properties',
    detached: _panelDetached,
    minimized: _panelMinimized,
    onMinimize: () => setState(() => _panelMinimized = !_panelMinimized),
    onToggleDetach: () => setState(() {
      _panelDetached = !_panelDetached;
      _panelHidden = false;
      _panelMinimized = false;
    }),
    onHide: () => setState(() => _panelHidden = true),
    onDrag: (d) => _winDragUpdate(d, ai: false),
  );

  /// AI 面板的标题栏（拖出为浮动小窗后使用）。
  Widget _aiTitleBar(ColorScheme scheme, AppStrings s) => _windowTitleBar(
    scheme,
    zh: s.isZh,
    icon: Icons.smart_toy,
    title: _aiSessionTitle.isEmpty
        ? (s.isZh ? 'AI 助手' : 'AI Assistant')
        : _aiSessionTitle,
    detached: _aiDetached,
    minimized: _aiMinimized,
    onMinimize: () => setState(() => _aiMinimized = !_aiMinimized),
    onToggleDetach: () => setState(() {
      if (_aiDetached) _stashAiSession();
      _aiDetached = !_aiDetached;
      if (!_aiDetached) {
        _aiDrawerOpen = true;
        _aiFloatPos = null;
        _aiMinimized = false;
      }
    }),
    onExternal: _aiExternal ? null : () => _openExternalPanel(DetachedPanel.ai),
    onHide: () => setState(() {
      _aiDetached = false;
      _aiMinimized = false;
      _aiFloatPos = null;
      _aiDrawerOpen = false;
    }),
    onDrag: (d) => _winDragUpdate(d, ai: true),
  );

  Widget _buildRightPanel(
    ColorScheme scheme,
    AppStrings s, {
    bool compact = false,
  }) {
    final node = _selectedNode;
    final previewType = _previewedToolboxType;
    final showPreview = node == null && previewType != null;
    final panelLayout = EditorPanelLayout.fromState(
      hidden: _panelHidden,
      floating: _panelDetached,
      combinedExternal: _panelExternal,
      elementsExternal: _elementsExternal,
      propertiesExternal: _propertiesExternal,
    );
    final showElements = panelLayout.elementsVisible;
    final showProperties = panelLayout.propertiesVisible;
    final showBoth = panelLayout.showDivider;
    final logicBlock = _selectedLogicBlockId != null
        ? _logicBlocks.where((b) => b.id == _selectedLogicBlockId).firstOrNull
        : null;
    final headerH = math.max(
      44.0,
      MediaQuery.textScalerOf(context).scale(14) + 24,
    );
    return NodeEditorPanelFrame(
      key: _rightPanelKey,
      collapsed: _panelMinimized,
      headerHeight: compact ? 144 : _kFloatTitleH,
      header: compact
          ? _buildCompactPanelHandle(scheme, s)
          : _panelTitleBar(scheme, s),
      child: NodeEditorPanelViewport(
        child: LayoutBuilder(
          builder: (context, constraints) {
            const dividerH = 12.0;
            final minHeight =
                (showElements ? headerH + (_toolboxExpanded ? 96 : 0) : 0) +
                (showProperties ? headerH + (_editorExpanded ? 96 : 0) : 0) +
                (showBoth && _toolboxExpanded && _editorExpanded
                    ? dividerH
                    : 0);
            final totalH = math
                .max(constraints.maxHeight, minHeight)
                .toDouble();
            return SingleChildScrollView(
              primary: false,
              child: SizedBox(
                height: totalH,
                child: ValueListenableBuilder<double>(
                  valueListenable: _toolboxFractionNotifier,
                  builder: (context, fraction, _) {
                    final sections = panelLayout.sectionHeights(
                      maxHeight: totalH,
                      elementsFraction: fraction,
                      dividerHeight: dividerH,
                      elementsExpanded: _toolboxExpanded,
                      propertiesExpanded: _editorExpanded,
                      headerHeight: headerH,
                      minimumExpandedHeight: headerH + 96,
                    );
                    return Column(
                      children: [
                        if (showElements)
                          SizedBox(
                            height: sections.elements,
                            child: NodeEditorPanelSection(
                              key: const ValueKey('editor-elements-section'),
                              headerHeight: headerH,
                              expanded: _toolboxExpanded,
                              header: _buildCollapsibleHeader(
                                scheme: scheme,
                                icon: const Icon(Icons.widgets_outlined),
                                title: s.isZh ? '元素' : 'Elements',
                                expanded: _toolboxExpanded,
                                onToggle: () => setState(
                                  () => _toolboxExpanded = !_toolboxExpanded,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!isMobilePlatform)
                                      IconButton(
                                        tooltip: s.isZh
                                            ? '元素独立窗口'
                                            : 'Open elements window',
                                        visualDensity: VisualDensity.compact,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                              width: 24,
                                              height: 24,
                                            ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () => _openExternalPanel(
                                          DetachedPanel.elements,
                                        ),
                                        icon: const Icon(
                                          Icons.desktop_windows_outlined,
                                          size: 14,
                                        ),
                                      ),
                                    Text(
                                      _showOnlyAvailable
                                          ? '${_visibleNodeTypes().length}'
                                          : '${_allNodeTypes.length}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: scheme.outline,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    // 「显示可用」：按当前文件的媒体类型只留下接得上的节点
                                    //（视频文件 → 视频节点 + 提取音频后可用的音频节点）
                                    Tooltip(
                                      message: _showOnlyAvailable
                                          ? (s.isZh
                                                ? '显示全部元素'
                                                : 'Show all elements')
                                          : (s.isZh
                                                ? '只显示当前文件可用的元素'
                                                : 'Only show elements usable for this file'),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () => setState(
                                          () => _showOnlyAvailable =
                                              !_showOnlyAvailable,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.all(2),
                                          child: Icon(
                                            _showOnlyAvailable
                                                ? Icons.filter_alt
                                                : Icons.filter_alt_outlined,
                                            size: 14,
                                            color: _showOnlyAvailable
                                                ? scheme.primary
                                                : scheme.outline,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                // 搜索框 + 内容都由 _buildToolboxBody 提供，移动端弹层共用同一份
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildToolboxSearch(scheme, s, dense: true),
                                    _buildToolboxBody(scheme, s, dense: true),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        if (sections.divider > 0)
                          SizedBox(
                            height: sections.divider,
                            child: NodeEditorResizeHandle(
                              key: const ValueKey('editor-sections-resize'),
                              axis: Axis.vertical,
                              label: s.isZh
                                  ? '调整元素与属性的高度'
                                  : 'Resize elements and properties',
                              onReset: () {
                                _toolboxFraction = 0.4;
                                _toolboxFractionNotifier.value =
                                    _toolboxFraction;
                              },
                              onDelta: (delta) {
                                final usable = totalH - sections.divider;
                                if (usable <= 0) return;
                                _toolboxFraction =
                                    (((usable * _toolboxFraction).clamp(
                                                  headerH + 96,
                                                  usable - headerH - 96,
                                                ) +
                                                delta) /
                                            usable)
                                        .clamp(0.0, 1.0);
                                _toolboxFractionNotifier.value =
                                    _toolboxFraction;
                              },
                            ),
                          ),
                        if (showProperties)
                          SizedBox(
                            height: sections.properties,
                            child: NodeEditorPanelSection(
                              key: const ValueKey('editor-properties-section'),
                              headerHeight: headerH,
                              expanded: _editorExpanded,
                              header: _buildCollapsibleHeader(
                                scheme: scheme,
                                icon: logicBlock != null
                                    ? Icon(_logicTypeIcon(logicBlock.type))
                                    : node != null
                                    ? TablerIcon(_stepIcon(node.type))
                                    : (showPreview
                                          ? TablerIcon(_stepIcon(previewType))
                                          : const Icon(Icons.tune_outlined)),
                                title: logicBlock != null
                                    ? logicBlock.label(s.isZh)
                                    : node != null
                                    ? (node.isGate && node.gate != null
                                          ? _gatePropertyTitle(node, s)
                                          : (s.isZh
                                                ? node.label
                                                : node.labelEn))
                                    : showPreview
                                    ? (s.isZh
                                          ? PipelineNode(
                                              id: '',
                                              type: previewType,
                                            ).label
                                          : PipelineNode(
                                              id: '',
                                              type: previewType,
                                            ).labelEn)
                                    : (s.isZh ? '属性' : 'Properties'),
                                expanded: _editorExpanded,
                                onToggle: () => setState(
                                  () => _editorExpanded = !_editorExpanded,
                                ),
                                trailing: !isMobilePlatform
                                    ? IconButton(
                                        tooltip: s.isZh
                                            ? '属性独立窗口'
                                            : 'Open properties window',
                                        visualDensity: VisualDensity.compact,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                              width: 24,
                                              height: 24,
                                            ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () => _openExternalPanel(
                                          DetachedPanel.properties,
                                        ),
                                        icon: const Icon(
                                          Icons.desktop_windows_outlined,
                                          size: 14,
                                        ),
                                      )
                                    : null,
                              ),
                              child: logicBlock != null
                                  ? SingleChildScrollView(
                                      padding: const EdgeInsets.all(4),
                                      child: LogicBlockEditor(
                                        key: ValueKey(logicBlock.id),
                                        block: logicBlock,
                                        childNodes: _nodes
                                            .where(
                                              (n) => logicBlock.childNodeIds
                                                  .contains(n.id),
                                            )
                                            .toList(),
                                        onChanged: () {
                                          setState(() {});
                                          _markDirty();
                                        },
                                        isZh: s.isZh,
                                      ),
                                    )
                                  : node != null
                                  ? SingleChildScrollView(
                                      padding: const EdgeInsets.all(4),
                                      child: _buildStepEditor(node, s.isZh),
                                    )
                                  : showPreview
                                  ? SingleChildScrollView(
                                      padding: const EdgeInsets.all(4),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 6,
                                            ),
                                            margin: const EdgeInsets.only(
                                              bottom: 8,
                                              left: 16,
                                              right: 16,
                                              top: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: scheme.primaryContainer
                                                  .withAlpha(60),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.preview_outlined,
                                                  size: 14,
                                                  color: scheme.primary,
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  s.isZh
                                                      ? '预览 · 双击添加到画布'
                                                      : 'Preview · double-click to add',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: scheme.primary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          _buildStepEditor(
                                            PipelineNode(
                                              id: '__preview__',
                                              type: previewType,
                                            ),
                                            s.isZh,
                                          ),
                                        ],
                                      ),
                                    )
                                  : Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.touch_app_outlined,
                                            size: 32,
                                            color: scheme.outline.withAlpha(80),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            s.isZh
                                                ? '选择节点开始编辑'
                                                : 'Select a node to edit',
                                            style: TextStyle(
                                              color: scheme.outline,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildCompactPanelHandle(ColorScheme scheme, AppStrings s) => Column(
    children: [
      _panelAction(
        scheme,
        Icons.chevron_left,
        s.isZh ? '展开元素 / 属性' : 'Expand elements / properties',
        () => setState(() => _panelMinimized = false),
      ),
      _panelAction(
        scheme,
        Icons.open_in_new,
        s.isZh ? '拖出为内嵌小窗' : 'Float out',
        () => setState(() {
          _panelDetached = true;
          _panelMinimized = false;
        }),
      ),
      _panelAction(
        scheme,
        Icons.close,
        s.isZh ? '隐藏' : 'Hide',
        () => setState(() => _panelHidden = true),
      ),
    ],
  );

  Widget _buildCollapsibleHeader({
    required ColorScheme scheme,
    required Widget icon,
    required String title,
    required bool expanded,
    required VoidCallback onToggle,
    Widget? trailing,
  }) {
    return Semantics(
      expanded: expanded,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              IconTheme.merge(
                data: IconThemeData(size: 15, color: scheme.primary),
                child: icon,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (trailing != null) ...[trailing, const SizedBox(width: 6)],
              AnimatedRotation(
                turns: expanded ? 0.0 : 0.5,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                child: Icon(Icons.expand_less, size: 16, color: scheme.outline),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ══════ 工具箱：搜索 / 收藏 / 最近使用 ══════

  bool _isFavoriteType(PipelineStepType t) =>
      context.read<AppState>().config.favoriteNodeTypes.contains(t.name);

  /// 把配置里存的类型名还原成枚举（跳过已失效的名字，并去重）。
  /// 存名字而不是索引：将来增删枚举值时，旧配置只会「少一项」，不会错位。
  List<PipelineStepType> _typesFromNames(List<String> names) {
    final out = <PipelineStepType>[];
    for (final n in names) {
      final t = _allNodeTypes.where((x) => x.name == n).firstOrNull;
      if (t != null && !out.contains(t)) out.add(t);
    }
    return out;
  }

  void _toggleFavoriteType(PipelineStepType t) {
    final state = context.read<AppState>();
    final s = AppStrings.of(state.config.language);
    final wasFav = state.config.favoriteNodeTypes.contains(t.name);
    state.updateConfig((c) {
      if (wasFav) {
        c.favoriteNodeTypes.remove(t.name);
      } else {
        c.favoriteNodeTypes.add(t.name);
      }
      return c;
    });
    // 本页用的是 context.read（不订阅 config 变更），手动刷一次树
    setState(() {});
    final name = s.isZh
        ? PipelineNode(id: '', type: t).label
        : PipelineNode(id: '', type: t).labelEn;
    showToast(
      context,
      wasFav
          ? (s.isZh ? '已取消收藏：$name' : 'Removed from favourites: $name')
          : (s.isZh ? '已收藏并置顶：$name' : 'Pinned to favourites: $name'),
      type: ToastType.info,
    );
  }

  List<PipelineStepType> _toolboxSearchHits(String query) =>
      selectNodePickerTypes(
        [
          for (final type in _visibleNodeTypes()) type,
          if (widget.containerInfo != null) ..._containerTypes,
        ],
        category: _toolboxCategory,
        query: query,
        sort: _toolboxSort,
        usageCounts: _nodePickerUsage,
      );

  /// 工具箱搜索框。桌面右面板（dense）与移动端弹层共用一套。
  Widget _buildToolboxSearch(
    ColorScheme scheme,
    AppStrings s, {
    required bool dense,
  }) {
    final categories = [
      for (final category in NodePickerCategory.values)
        if ((category != NodePickerCategory.container ||
                widget.containerInfo != null) &&
            (category != NodePickerCategory.plugin ||
                context.read<AppState>().config.pluginsEnabled))
          category,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: NodeCategoryFilter(
            categories: categories,
            value: _toolboxCategory,
            isZh: s.isZh,
            dense: dense,
            onChanged: (category) => _updateToolbox(() {
              _toolboxCategory = category;
              _toolboxQuery = '';
              _toolboxSearchCtrl.clear();
            }),
          ),
        ),
        AppDropdown<NodePickerSort>(
          key: const ValueKey('node-picker-sort'),
          value: _toolboxSort,
          label: s.isZh ? '排序' : 'Sort',
          height: dense ? 36 : 44,
          items: [
            AppDropdownItem(
              NodePickerSort.name,
              s.isZh ? '名称 A–Z（英文名）' : 'Name A–Z',
            ),
            AppDropdownItem(
              NodePickerSort.usage,
              s.isZh ? '使用频次' : 'Most used',
            ),
          ],
          onChanged: (value) => _updateToolbox(() => _toolboxSort = value),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: EdgeInsets.only(bottom: dense ? 6 : 8),
          child: TextField(
            key: const ValueKey('node-picker-query'),
            controller: _toolboxSearchCtrl,
            style: TextStyle(
              fontSize: dense ? 11.5 : 13,
              color: scheme.onSurface,
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: scheme.surfaceContainerHighest.withAlpha(90),
              hintText: s.isZh ? '在此类型中筛选…' : 'Filter this category…',
              hintStyle: TextStyle(
                fontSize: dense ? 11 : 12.5,
                color: scheme.outline,
              ),
              prefixIcon: Icon(
                Icons.search,
                size: dense ? 14 : 16,
                color: scheme.outline,
              ),
              // 图标槽位与行高对齐，避免「有眼睛/清除按钮的输入框比同行高几像素」
              prefixIconConstraints: BoxConstraints(
                minWidth: dense ? 28 : 32,
                minHeight: dense ? 28 : 32,
              ),
              suffixIcon: _toolboxQuery.isEmpty
                  ? null
                  : InkWell(
                      onTap: () {
                        _toolboxSearchCtrl.clear();
                        _updateToolbox(() => _toolboxQuery = '');
                      },
                      child: Icon(
                        Icons.close,
                        size: dense ? 14 : 16,
                        color: scheme.outline,
                      ),
                    ),
              suffixIconConstraints: BoxConstraints(
                minWidth: dense ? 28 : 32,
                minHeight: dense ? 28 : 32,
              ),
              contentPadding: EdgeInsets.symmetric(
                horizontal: dense ? 4 : 6,
                vertical: dense ? 7 : 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(
                  color: scheme.outlineVariant.withAlpha(110),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(
                  color: scheme.outlineVariant.withAlpha(110),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: scheme.primary.withAlpha(160)),
              ),
            ),
            onChanged: (v) => _updateToolbox(() => _toolboxQuery = v),
          ),
        ),
      ],
    );
  }

  Widget _buildPluginToolbox(
    ColorScheme scheme,
    AppStrings s, {
    required bool dense,
    Offset? atCanvas,
  }) {
    final state = context.read<AppState>();
    if (!state.config.pluginsEnabled) return const SizedBox.shrink();
    final query = _toolboxQuery.trim().toLowerCase();
    final usable = <MediaType>{
      ..._sourceMediaTypes(),
      for (final node in _nodes) ?node.outputType,
    };
    final entries = PluginNodeCatalog.instance.entries.where((entry) {
      final definition = entry.definition;
      final localizedName = definition.displayName(state.config.language);
      final localizedDescription =
          definition.displayDescription(state.config.language);
      if (query.isNotEmpty &&
          !'$localizedName $localizedDescription ${definition.name} ${definition.fun} ${entry.pluginId} ${definition.id}'
              .toLowerCase()
              .contains(query)) {
        return false;
      }
      return !_showOnlyAvailable ||
          definition.inputTypes.any(
            (name) => usable.any((kind) => kind.name == name),
          );
    }).toList();
    String keyFor(String pluginId, String nodeId) => 'plugin:$pluginId/$nodeId';
    entries.sort((a, b) {
      final ak = keyFor(a.pluginId, a.definition.id);
      final bk = keyFor(b.pluginId, b.definition.id);
      final af = state.config.favoriteNodeTypes.contains(ak);
      final bf = state.config.favoriteNodeTypes.contains(bk);
      if (af != bf) {
        return af ? -1 : 1;
      }
      return compareNodePickerEntries(
        a.definition.displayName(state.config.language),
        b.definition.displayName(state.config.language),
        keyA: ak,
        keyB: bk,
        sort: _toolboxSort,
        usageCounts: state.config.nodeUsageCount,
      );
    });
    if (entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          s.isZh
              ? '暂无已启用且匹配的插件节点，请先在插件页安装并启用。'
              : 'No matching enabled plugin nodes. Install and enable a plugin first.',
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in entries)
          Padding(
            padding: EdgeInsets.only(bottom: dense ? 4 : 6),
            child: Tooltip(
              message: entry.definition.displayDescription(
                state.config.language,
              ),
              child: InkWell(
                key: ValueKey(
                  'node-picker-plugin-${entry.pluginId}/${entry.definition.id}',
                ),
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  _addPluginNode(
                    entry.pluginId,
                    entry.definition.id,
                    atCanvas ?? _canvasCenterCanvasPos(),
                  );
                  if (atCanvas != null) Navigator.pop(context);
                },
                onLongPress: () =>
                    _togglePluginFavorite(entry.pluginId, entry.definition.id),
                onSecondaryTap: () =>
                    _togglePluginFavorite(entry.pluginId, entry.definition.id),
                child: _toolboxListRow(
                  label: entry.definition.displayName(state.config.language),
                  tag:
                      "${entry.definition.inputTypes.join('/')} → ${entry.definition.outputType}",
                  icon: const TablerIcon(TablerGlyph.layersIntersect),
                  accent: scheme.secondaryContainer,
                  scheme: scheme,
                  favorite: state.config.favoriteNodeTypes.contains(
                    keyFor(entry.pluginId, entry.definition.id),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _togglePluginFavorite(String pluginId, String nodeId) {
    final key = 'plugin:$pluginId/$nodeId';
    context.read<AppState>().updateConfig((config) {
      if (!config.favoriteNodeTypes.remove(key))
        config.favoriteNodeTypes.add(key);
      return config;
    });
    setState(() {});
  }

  /// 当前类别内筛选并排序；收藏单独置顶，保留原有预览与拖拽行为。
  ///
  /// 桌面右面板与移动端弹层原本各写一遍同样的分类列表 —— 加一个区块就得改两处，
  /// 迟早漏。这里收成一个方法，只用 [dense] 区隔间距。
  Widget _buildToolboxBody(
    ColorScheme scheme,
    AppStrings s, {
    required bool dense,
    Offset? atCanvas,
  }) {
    if (_toolboxCategory == NodePickerCategory.plugin) {
      return _buildPluginToolbox(scheme, s, dense: dense, atCanvas: atCanvas);
    }
    final gap = dense ? 4.0 : 6.0;
    final sectionGap = dense ? 8.0 : 10.0;
    final state = context.read<AppState>();
    final listLayout = state.config.nodeEditorElementLayout == 'list';
    var listLayoutIndex = 0;

    Widget arrangeItems(List<Widget> items) {
      if (listLayout) {
        return Column(
          key: ValueKey('node-editor-element-list-layout-${listLayoutIndex++}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: i == items.length - 1 ? 0 : gap,
                ),
                child: items[i],
              ),
          ],
        );
      }
      return Wrap(spacing: gap, runSpacing: gap, children: items);
    }

    final hits = _toolboxSearchHits(_toolboxQuery);
    final favourites = hits.where((type) => _isFavoriteType(type)).toList();
    final others = hits.where((type) => !_isFavoriteType(type)).toList();
    final query = _toolboxQuery.trim().toLowerCase();
    final showLogic = _toolboxCategory == NodePickerCategory.control;
    final logicTypes =
        [
          for (final type in LogicBlockType.values)
            if (query.isEmpty ||
                '${logicBlockTypeLabel(type, true)} ${logicBlockTypeLabel(type, false)} ${type.name}'
                    .toLowerCase()
                    .contains(query))
              type,
        ]..sort(
          (a, b) => compareNodePickerEntries(
            logicBlockTypeLabel(a, false),
            logicBlockTypeLabel(b, false),
            keyA: nodePickerBlockUsageKey(a.name),
            keyB: nodePickerBlockUsageKey(b.name),
            sort: _toolboxSort,
            usageCounts: _nodePickerUsage,
          ),
        );
    final gates =
        [
          for (final gate in LogicGateType.values)
            if (query.isEmpty ||
                '${gate.name} ${gate.symbol(true)} ${gate.symbol(false)}'
                    .toLowerCase()
                    .contains(query))
              gate,
        ]..sort(
          (a, b) => compareNodePickerEntries(
            a.name,
            b.name,
            keyA: nodePickerGateUsageKey(a.name),
            keyB: nodePickerGateUsageKey(b.name),
            sort: _toolboxSort,
            usageCounts: _nodePickerUsage,
          ),
        );
    final hasLogic = showLogic && (logicTypes.isNotEmpty || gates.isNotEmpty);
    if (hits.isEmpty && !hasLogic) {
      return Padding(
        key: const ValueKey('node-picker-empty'),
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(
          s.isZh ? '此类型中没有匹配的元素' : 'No matching elements in this category',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      );
    }
    return Column(
      key: const ValueKey('node-picker-results'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (favourites.isNotEmpty) ...[
          _categoryLabel(scheme, Icons.star, s.isZh ? '收藏' : 'Favourites'),
          SizedBox(height: gap),
          arrangeItems([
            for (final type in favourites)
              _buildToolboxItem(type, scheme, s, atCanvas: atCanvas),
          ]),
          SizedBox(height: sectionGap),
        ],
        if (others.isNotEmpty) ...[
          _categoryLabel(
            scheme,
            Icons.category_outlined,
            nodePickerCategoryLabel(_toolboxCategory, isZh: s.isZh),
          ),
          SizedBox(height: gap),
          arrangeItems([
            for (final type in others)
              _buildToolboxItem(type, scheme, s, atCanvas: atCanvas),
          ]),
        ],
        if (hasLogic) ...[
          SizedBox(height: sectionGap),
          _categoryLabel(
            scheme,
            Icons.account_tree_outlined,
            s.isZh ? '逻辑' : 'Logic',
          ),
          SizedBox(height: gap),
          arrangeItems([
            for (final type in logicTypes)
              _buildLogicToolboxItem(type, scheme, s),
          ]),
          SizedBox(height: gap),
          arrangeItems([
            for (final gate in gates) _buildGateToolboxItem(gate, scheme, s),
          ]),
        ],
      ],
    );
  }

  Widget _buildToolboxItem(
    PipelineStepType t,
    ColorScheme scheme,
    AppStrings s, {
    Offset? atCanvas,
  }) {
    final dummy = PipelineNode(id: '', type: t);
    final tag = dummy.mediaTag;
    final listLayout =
        context.read<AppState>().config.nodeEditorElementLayout == 'list';
    Widget visual({
      bool selected = false,
      bool favorite = false,
      double opacity = 1,
    }) => listLayout
        ? _toolboxListRow(
            label: s.isZh ? dummy.label : dummy.labelEn,
            tag: tag,
            icon: TablerIcon(_stepIcon(t)),
            accent: _nodeColor(t, scheme),
            scheme: scheme,
            selected: selected,
            favorite: favorite,
            opacity: opacity,
          )
        : _toolboxChip(
            t,
            dummy,
            tag,
            scheme,
            s,
            isSelected: selected,
            isFav: favorite,
            opacity: opacity,
          );
    if (atCanvas != null) {
      return InkWell(
        key: ValueKey('node-picker-item-${t.name}'),
        onTap: () {
          _addNodeAt(t, atCanvas);
          Navigator.pop(context);
        },
        onSecondaryTap: () => _toggleFavoriteType(t),
        child: visual(favorite: _isFavoriteType(t)),
      );
    }
    // 移动端：工具箱是全屏弹层盖在画布上，拖拽落点被弹层拦截、竖向拖拽又被
    // 列表滚动抢走 —— 拖拽在手机上不可用。改为「点按即添加到画布中心」。
    if (isMobilePlatform) {
      return GestureDetector(
        key: ValueKey('node-picker-item-${t.name}'),
        onTap: () => _mobileAddNode(t),
        // 长按 = 收藏 / 取消收藏。触摸设备没有右键，而「收藏」需要一个入口
        // —— 长按工具箱元素不会与点按（添加到画布）冲突。
        onLongPress: () => _toggleFavoriteType(t),
        child: visual(favorite: _isFavoriteType(t)),
      );
    }
    return Draggable<Object>(
      key: ValueKey('node-picker-item-${t.name}'),
      data: t,
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          // 移动端：芯片保持比例（方正胶囊，不压扁），字号/内边距仍可读。
          padding: EdgeInsets.symmetric(
            horizontal: isMobilePlatform ? 8 : 10,
            vertical: isMobilePlatform ? 6 : 6,
          ),
          decoration: BoxDecoration(
            color: _nodeColor(t, scheme),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TablerIcon(
                _stepIcon(t),
                size: isMobilePlatform ? 12 : 14,
                color: scheme.onSurface,
              ),
              SizedBox(width: isMobilePlatform ? 3 : 4),
              Text(
                s.isZh ? dummy.label : dummy.labelEn,
                style: TextStyle(
                  fontSize: isMobilePlatform ? 9 : 11,
                  color: scheme.onSurface,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: visual(
        selected: _previewedToolboxType == t,
        favorite: _isFavoriteType(t),
        opacity: 0.3,
      ),
      child: GestureDetector(
        onTap: () {
          setState(() {
            _previewedLogicType = null;
            if (_previewedToolboxType == t) {
              _previewedToolboxType = null;
            } else {
              _previewedToolboxType = t;
              _selectedNodeIds.clear();
              _lastSelectedId = null;
              _selectedLogicBlockId = null;
            }
          });
        },
        onDoubleTap: () => _addNodeAtCenter(t),
        // 右键切换收藏。桌面端刻意不挂 onLongPress：长按是拖拽前的自然停顿，
        // 会误触发收藏。
        onSecondaryTap: () => _toggleFavoriteType(t),
        child: visual(
          selected: _previewedToolboxType == t,
          favorite: _isFavoriteType(t),
        ),
      ),
    );
  }

  Widget _toolboxListRow({
    required String label,
    required Widget icon,
    required Color accent,
    required ColorScheme scheme,
    String tag = '',
    bool selected = false,
    bool favorite = false,
    double opacity = 1,
  }) {
    final alpha = (opacity.clamp(0.0, 1.0) * 255).round();
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: selected
            ? scheme.primary.withAlpha(40 * alpha ~/ 255)
            : scheme.surfaceContainerLow.withAlpha(150 * alpha ~/ 255),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color:
              (selected
                      ? scheme.primary
                      : favorite
                      ? scheme.primary.withAlpha(150)
                      : scheme.outlineVariant.withAlpha(90))
                  .withAlpha(alpha),
          width: selected ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          IconTheme.merge(
            data: IconThemeData(size: 15, color: accent.withAlpha(alpha)),
            child: icon,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isMobilePlatform ? 11 : 12,
                color: scheme.onSurface.withAlpha(alpha),
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
          if (tag.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(
              tag,
              style: TextStyle(
                fontSize: 9,
                color: scheme.outline.withAlpha(alpha),
              ),
            ),
          ],
          if (favorite) ...[
            const SizedBox(width: 6),
            Icon(Icons.star, size: 12, color: scheme.primary.withAlpha(alpha)),
          ],
        ],
      ),
    );
  }

  Widget _categoryLabel(ColorScheme scheme, IconData icon, String label) {
    return Row(
      children: [
        Icon(icon, size: 12, color: scheme.outline),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: scheme.outline,
            ),
          ),
        ),
      ],
    );
  }

  /// 逻辑块类型图标：画布覆盖层 / 属性面板标题 / 工具箱三处共用。
  /// 新增类型只需在这里加一行，否则会全部退化成 shuffle 图标。
  static IconData _logicTypeIcon(LogicBlockType type) => switch (type) {
    LogicBlockType.loop => Icons.repeat,
    LogicBlockType.selectiveLoop => Icons.shuffle,
    LogicBlockType.group => Icons.folder_special_outlined,
    LogicBlockType.condition => Icons.rule,
  };

  Widget _buildLogicToolboxItem(
    LogicBlockType type,
    ColorScheme scheme,
    AppStrings s,
  ) {
    final label = logicBlockTypeLabel(type, s.isZh);
    final icon = _logicTypeIcon(type);
    final isSelected = _previewedLogicType == type;
    final listLayout =
        context.read<AppState>().config.nodeEditorElementLayout == 'list';
    Widget visual() {
      if (listLayout) {
        return _toolboxListRow(
          label: label,
          icon: Icon(icon),
          accent: context.sem.danger,
          scheme: scheme,
          tag: s.isZh ? '逻辑块' : 'Logic',
          selected: isSelected,
        );
      }
      return AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected
              ? context.sem.danger.withAlpha(60)
              : context.sem.danger.withAlpha(30),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected
                ? context.sem.danger
                : context.sem.danger.withAlpha(80),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: context.sem.danger.withAlpha(40),
                    blurRadius: 6,
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: context.sem.danger),
            const SizedBox(width: 3),
            Text(label, style: TextStyle(fontSize: 9, color: scheme.onSurface)),
          ],
        ),
      );
    }

    // 移动端：逻辑块必须先框选画布上的元素才能创建。旧实现要求「双击」工具项
    // 才进入框选模式，且工具箱弹层仍然盖在画布上方 —— 双击无效、拖动更不可能，
    // 逻辑块在移动端完全加不上。改为：点按即收起弹层并直接进入框选模式，
    // 画布上方会出现红色提示条引导手指框选。
    if (isMobilePlatform) {
      return GestureDetector(
        key: ValueKey('node-picker-block-${type.name}'),
        onTap: () {
          setState(() => _mobileToolboxOpen = false);
          _startLogicBoxSelect(type, s);
        },
        child: visual(),
      );
    }
    return GestureDetector(
      key: ValueKey('node-picker-block-${type.name}'),
      onTap: () {
        setState(() {
          _previewedLogicType = _previewedLogicType == type ? null : type;
          _previewedToolboxType = null;
          _selectedNodeIds.clear();
          _lastSelectedId = null;
          _selectedLogicBlockId = null;
        });
      },
      onDoubleTap: () => _startLogicBoxSelect(type, s),
      child: visual(),
    );
  }

  /// 构建逻辑门工具箱项（桌面端可拖拽到画布；移动端点按即添加）
  Widget _buildGateToolboxItem(
    LogicGateType gate,
    ColorScheme scheme,
    AppStrings s,
  ) {
    final sym = gate.symbol(s.isZh);
    final listLayout =
        context.read<AppState>().config.nodeEditorElementLayout == 'list';
    Widget visual({double opacity = 1}) => listLayout
        ? _toolboxListRow(
            label: gate.name.toUpperCase(),
            tag: sym,
            icon: const Icon(Icons.rule),
            accent: scheme.tertiary,
            scheme: scheme,
            opacity: opacity,
          )
        : _gateChip(gate, scheme, s, opacity: opacity);
    if (isMobilePlatform) {
      // 与 _buildToolboxItem 同理：弹层遮挡画布，拖拽不可用 → 点按即添加。
      return GestureDetector(
        key: ValueKey('node-picker-gate-${gate.name}'),
        onTap: () => _mobileAddGate(gate),
        child: visual(),
      );
    }
    return Draggable<Object>(
      key: ValueKey('node-picker-gate-${gate.name}'),
      data: gate,
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: isMobilePlatform ? 7 : 8,
            vertical: isMobilePlatform ? 4 : 4,
          ),
          decoration: BoxDecoration(
            color: scheme.tertiaryContainer.withAlpha(180),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: scheme.tertiary.withAlpha(120)),
          ),
          child: Text(
            sym,
            style: TextStyle(
              fontSize: isMobilePlatform ? 10 : 11,
              fontWeight: FontWeight.w700,
              color: scheme.onTertiaryContainer,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
      childWhenDragging: visual(opacity: 0.3),
      child: visual(),
    );
  }

  Widget _gateChip(
    LogicGateType gate,
    ColorScheme scheme,
    AppStrings s, {
    double opacity = 1.0,
  }) {
    final sym = gate.symbol(s.isZh);
    final name = gate.name.toUpperCase();
    // 透明度预乘进颜色，避免 childWhenDragging 外包 Opacity 触发 saveLayer。
    final o = opacity.clamp(0.0, 1.0);
    Color fade(Color c) => o >= 1.0 ? c : c.withAlpha((c.a * 255 * o).round());
    return Tooltip(
      message: name,
      waitDuration: const Duration(milliseconds: 500),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: isMobilePlatform ? 6 : 7,
          vertical: isMobilePlatform ? 3 : 3,
        ),
        decoration: BoxDecoration(
          color: fade(
            scheme.tertiaryContainer.withAlpha(gate.isConstant ? 120 : 80),
          ),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: fade(scheme.tertiary.withAlpha(60))),
        ),
        child: Text(
          sym,
          style: TextStyle(
            fontSize: isMobilePlatform ? 9 : 10,
            fontWeight: FontWeight.w700,
            color: fade(scheme.onTertiaryContainer),
          ),
        ),
      ),
    );
  }

  /// [opacity] 用于拖拽占位（childWhenDragging）时的淡化：把透明度预乘进
  /// 各颜色，而不是外包一层 `Opacity`——后者在非 0/1 值时会触发 saveLayer
  /// 离屏渲染，每个芯片一层，代价明显。
  Widget _toolboxChip(
    PipelineStepType t,
    PipelineNode dummy,
    String tag,
    ColorScheme scheme,
    AppStrings s, {
    bool isSelected = false,
    bool isFav = false,
    double opacity = 1.0,
  }) {
    final o = opacity.clamp(0.0, 1.0);
    Color fade(Color c) => o >= 1.0 ? c : c.withAlpha((c.a * 255 * o).round());
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      padding: EdgeInsets.symmetric(
        horizontal: isMobilePlatform ? 8 : 10,
        vertical: isMobilePlatform ? 5 : 5,
      ),
      decoration: BoxDecoration(
        color: fade(
          isSelected
              ? scheme.primary.withAlpha(40)
              : _nodeColor(t, scheme).withAlpha(180),
        ),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: fade(
            isSelected
                ? scheme.primary
                : isFav
                ? scheme.primary.withAlpha(130)
                : scheme.outlineVariant.withAlpha(60),
          ),
          width: isSelected ? 2 : 1,
        ),
        boxShadow: isSelected
            ? [
                BoxShadow(
                  color: fade(scheme.primary.withAlpha(40)),
                  blurRadius: 6,
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TablerIcon(
            _stepIcon(t),
            size: isMobilePlatform ? 12 : 14,
            color: fade(scheme.onSurface),
          ),
          SizedBox(width: isMobilePlatform ? 3 : 4),
          Text(
            s.isZh ? dummy.label : dummy.labelEn,
            style: TextStyle(
              fontSize: isMobilePlatform ? 9 : 12,
              color: fade(scheme.onSurface),
            ),
          ),
          if (tag.isNotEmpty) ...[
            SizedBox(width: isMobilePlatform ? 2 : 4),
            Text(
              tag,
              style: TextStyle(
                fontSize: isMobilePlatform ? 5 : 9,
                color: fade(scheme.outline),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          // 收藏标记：只在收藏项上出现，不给所有芯片加宽度
          if (isFav) ...[
            SizedBox(width: isMobilePlatform ? 2 : 3),
            Icon(
              Icons.star,
              size: isMobilePlatform ? 8 : 10,
              color: fade(scheme.primary),
            ),
          ],
        ],
      ),
    );
  }

  /// 构造 AI 面板的图操作回调。
  ///
  /// 应用内面板（[_buildAiPanel]）与独立窗口的宿主转发（[_handlePanelRequest]）
  /// **共用这一份**实现，保证「AI 改图」在两处语义完全一致。
  AiGraphOps _buildAiGraphOps() => AiGraphOps(
    apply: (nodes, connections) {
      _pushUndo();
      setState(() {
        _nodes.clear();
        _connections.clear();
        _nodes.addAll(nodes);
        _connections.addAll(connections);
      });
      _commitChange();
    },
    merge: (aiNodes, aiConns) {
      _pushUndo();
      setState(() {
        final idRemap = <String, String>{};
        for (final n in aiNodes) {
          final existing = _nodes.indexWhere(
            (e) => e.type == n.type && !idRemap.containsValue(e.id),
          );
          if (existing >= 0) {
            _nodes[existing].params.addAll(n.params);
            idRemap[n.id] = _nodes[existing].id;
          } else {
            _nodes.add(n);
            idRemap[n.id] = n.id;
          }
        }
        final newConns = <PipelineConnection>[];
        for (final c in aiConns) {
          final fromId = idRemap[c.fromNodeId] ?? c.fromNodeId;
          final toId = idRemap[c.toNodeId] ?? c.toNodeId;
          if (!_connections.any(
            (e) => e.fromNodeId == fromId && e.toNodeId == toId,
          )) {
            newConns.add(
              PipelineConnection(
                id: _uuid.v4(),
                fromNodeId: fromId,
                toNodeId: toId,
              ),
            );
          }
        }
        final remappedConns = aiConns
            .map(
              (c) => (
                from: idRemap[c.fromNodeId] ?? c.fromNodeId,
                to: idRemap[c.toNodeId] ?? c.toNodeId,
              ),
            )
            .toSet();
        final aiNodeIds = remappedConns.expand((c) => [c.from, c.to]).toSet();
        _connections.removeWhere((c) {
          if (!aiNodeIds.contains(c.fromNodeId) ||
              !aiNodeIds.contains(c.toNodeId)) {
            return false;
          }
          if (remappedConns.any(
            (r) => r.from == c.fromNodeId && r.to == c.toNodeId,
          )) {
            return false;
          }
          return true;
        });
        _connections.addAll(newConns);
      });
      _commitChange();
    },
    modifyParams: (nodeId, params) {
      // 与另一处 AiPanelView 构造（桌面/移动）共用同一约定：
      // 找不到节点返回 false，不再静默改写 _nodes.first
      final idx = _nodes.indexWhere((n) => n.id == nodeId);
      if (idx < 0) return false;
      _pushUndo();
      setState(() {
        params.forEach((k, v) {
          _nodes[idx].params[k] = v;
        });
      });
      _commitChange();
      return true;
    },
    clearAll: () {
      _pushUndo();
      setState(() {
        _nodes.clear();
        _connections.clear();
        _logicBlocks.clear();
        _selectedNodeIds.clear();
        _commitChange();
      });
    },
    undo: _undo,
    redo: _redo,
    save: _saveGraph,
    addNode: (type, x, y) {
      final stepType = PipelineStepType.values.firstWhere(
        (t) => t.name == type,
        orElse: () => throw ArgumentError('Unknown type: $type'),
      );
      final node = PipelineNode(id: _uuid.v4(), type: stepType, x: x, y: y);
      _pushUndo();
      setState(() => _nodes.add(node));
      _commitChange();
      _trackUsage(stepType);
      return node.id;
    },
    addGate: (gateName, x, y) {
      final gate = LogicGateType.values.asNameMap()[gateName];
      if (gate == null) throw ArgumentError('Unknown gate type: $gateName');
      final node = PipelineNode(
        id: _uuid.v4(),
        type: PipelineStepType.start,
        x: x,
        y: y,
        gateType: gate.name,
      );
      _pushUndo();
      setState(() => _nodes.add(node));
      _commitChange();
      _trackControlUsage(nodePickerGateUsageKey(gate.name), node.id);
      return node.id;
    },
    setGateParams: (nodeId, params) {
      final idx = _nodes.indexWhere((n) => n.id == nodeId);
      if (idx < 0) return false;
      _pushUndo();
      setState(() {
        params.forEach((k, v) {
          _nodes[idx].params[k] = v;
        });
      });
      _commitChange();
      return true;
    },
    deleteNode: (nodeId) {
      _deleteNode(nodeId);
      _commitChange();
    },
    connectNodes: (fromId, toId) {
      if (fromId == toId) return false;
      if (!_nodes.any((n) => n.id == fromId) ||
          !_nodes.any((n) => n.id == toId)) {
        return false;
      }
      if (_connections.any(
        (c) => c.fromNodeId == fromId && c.toNodeId == toId,
      )) {
        return false;
      }
      _pushUndo();
      setState(
        () => _connections.add(
          PipelineConnection(
            id: _uuid.v4(),
            fromNodeId: fromId,
            toNodeId: toId,
          ),
        ),
      );
      _commitChange();
      return true;
    },
    disconnectNodes: (connId) {
      final idx = _connections.indexWhere((c) => c.id == connId);
      if (idx < 0) return false;
      _pushUndo();
      setState(() => _connections.removeAt(idx));
      _commitChange();
      return true;
    },
    cancelTasks: () => context.read<AppState>().cancelProcessing(),
  );

  /// 惰性缓存：图操作回调只在第一次需要时构造一次（每次构造 14 个闭包）。
  AiGraphOps? _aiOpsCache;
  AiGraphOps get _aiOps => _aiOpsCache ??= _buildAiGraphOps();

  // ══════════════════════════════════════════════════════════════════════
  // 独立面板窗口（真正的系统窗口）宿主
  // ══════════════════════════════════════════════════════════════════════
  //
  // 子窗口是 `desktop_multi_window` 另起的**一个独立 Flutter 引擎**，看不到这里
  // 的任何内存。于是职责只有两条：
  //   * 子窗口要什么 → [panelSnapshot]（首次报到 / 主动刷新）与
  //     [onPanelRequest]（全部改动请求）；
  //   * 这边变了什么 → [_syncOpenPanels]（由 [setState] 兜底触发）。
  // 子窗口侧的对应实现见 pages/detached_window_page.dart。

  /// 把 AI 会话暂存到 [_aiSessionCache]。
  ///
  /// 应用内收起、最小化、吸附均保留同一个面板状态。只有交给另一个 Flutter
  /// 引擎的系统窗口时需要导出消息快照，供其 initialMessages 继续会话。
  void _stashAiSession() {
    final api = _aiPanelApi;
    if (api == null) return;
    final messages = api.exportMessages();
    if (messages.isNotEmpty) _aiSessionCache = messages;
  }

  /// 打开（唤起）某个面板的系统窗口。
  ///
  /// 打开期间主窗口把该面板**整体让位**（侧栏 / 应用内浮窗 / AI 抽屉都不再画），
  /// 否则同一份面板会同时出现在两处。起不来（插件未注册 / 平台不支持）时回退到
  /// 应用内形态 —— 宁可回到旧行为，也不能让面板凭空消失。
  Future<void> _openExternalPanel(DetachedPanel panel) async {
    if (isMobilePlatform) return;
    // Linux 系统窗口会卡死主线程：直接使用应用内浮窗（仍然可拖动/最小化）。
    if (!MultiWindowService.supported) {
      setState(() {
        if (panel == DetachedPanel.ai) {
          _aiExternal = false;
          _aiDetached = true;
          _aiDrawerOpen = false;
        } else {
          _panelExternal = false;
          _panelDetached = true;
        }
      });
      return;
    }
    final isAi = panel == DetachedPanel.ai;
    final isElements = panel == DetachedPanel.elements;
    final isProperties = panel == DetachedPanel.properties;
    // 抽屉 / 浮窗一让位，里面的 AiPanelView 就 unmount 了，会话随之丢失。
    // 先把消息导出来落在 _aiSessionCache 上，交给子窗口续上。
    if (isAi) _stashAiSession();
    final lang = _appState.config.language;
    setState(() {
      if (isAi) {
        _aiExternal = true;
        _aiDetached = false;
        _aiMinimized = false;
        _aiFloatPos = null;
      } else {
        if (isElements) {
          _elementsExternal = true;
        } else if (isProperties) {
          _propertiesExternal = true;
        } else {
          _panelExternal = true;
          _panelDetached = false;
          _panelMinimized = false;
          _panelFloatPos = null;
          _panelHidden = false;
        }
      }
    });
    final id = await MultiWindowService.openPanel(
      panel,
      lang: lang,
      width: isAi ? 420 : 360,
      height: 780,
    );
    if (id == null && mounted) {
      // 子窗口起不来：退回应用内，别让面板凭空消失。
      setState(() {
        if (isAi) {
          _aiExternal = false;
          _aiDrawerOpen = true;
        } else if (isElements) {
          _elementsExternal = false;
        } else if (isProperties) {
          _propertiesExternal = false;
        } else {
          _panelExternal = false;
          _panelDetached = true;
        }
      });
    }
  }

  /// 把外置面板收回应用内。
  ///
  /// `fromWindow: true` 表示是子窗口点了「吸附回主窗口」/ 按了系统标题栏的 X：
  /// 除了收回面板，还得把那个系统窗口关掉（插件只暴露 show/hide，没有「按 id
  /// 销毁窗口」的 API，只能发指令让子窗口自毁）。关窗指令延后几十毫秒发出：
  /// 本请求的返回值还要先送回子窗口，立刻销毁会让那次回包没有接收方。
  void _dockExternalPanel(DetachedPanel? panel, {bool fromWindow = false}) {
    if (panel == null) return;
    final isAi = panel == DetachedPanel.ai;
    final isElements = panel == DetachedPanel.elements;
    final isProperties = panel == DetachedPanel.properties;
    final live = isAi
        ? _aiExternal
        : isElements
        ? _elementsExternal
        : isProperties
        ? _propertiesExternal
        : _panelExternal;
    if (live && mounted) {
      setState(() {
        if (isAi) {
          _aiExternal = false;
          _aiDrawerOpen = true; // 收回后直接展开，用户能立刻看到内容
        } else if (isElements) {
          _elementsExternal = false;
        } else if (isProperties) {
          _propertiesExternal = false;
        } else {
          _panelExternal = false;
          _panelDetached = false; // 一路收回右栏，不留中间态
          _panelHidden = false;
        }
      });
    }
    _pushedShape = null;
    _pushedParams = null;
    if (fromWindow) {
      final p = panel;
      Future.delayed(
        const Duration(milliseconds: 80),
        () => Platform.isLinux
            ? MultiWindowService.parkPanel(p)
            : MultiWindowService.closePanel(p),
      );
    }
  }

  /// 结构指纹：只包含「独立窗口需要重画」的东西，刻意**不含**节点坐标 ——
  /// 拖动节点不该触发整图重发（独立窗口里根本没有画布）。配置也记进来，
  /// 但只取几个会影响独立窗口外观 / AI 选路的标量，避免整份 config 序列化。
  String _graphShape() {
    final b = StringBuffer();
    for (final n in _nodes) {
      b.write(n.id);
      b.write(':');
      b.write(n.isGate ? 'gate:${n.gateType}' : n.type.name);
      b.write(';');
    }
    b.write('#');
    for (final c in _connections) {
      b.write(c.fromNodeId);
      b.write('>');
      b.write(c.toNodeId);
      b.write(';');
    }
    b.write('#');
    b.write(_lastSelectedId ?? '');
    b.write('#');
    b.write(_logicBlocks.length);
    final cfg = _appState.config;
    b.write('#');
    b.write(cfg.language);
    b.write('|');
    b.write(cfg.darkMode);
    b.write('|');
    b.write(cfg.themeColor.hashCode);
    b.write('|');
    b.write(cfg.aiModel);
    b.write('|');
    b.write(cfg.aiProfiles.length);
    b.write('|$_panelConfigRevision');
    b.write('|${cfg.pluginsEnabled}|${PluginNodeCatalog.instance.revision}');
    return b.toString();
  }

  /// 把当前状态同步给已打开的外置面板窗口（由 `setState` 兜底调用）。
  ///
  /// 分两档，避免高频 `setState`（拖动滑块、AI 流式输出）把整图反复推过去：
  ///  * 结构指纹变了（选中节点 / 增删节点 / 连线 / 换主题）→ 推整份快照；
  ///  * 只有参数动了 → 只推选中节点的参数。
  void _syncOpenPanels() {
    if (isMobilePlatform ||
        (!_panelExternal &&
            !_elementsExternal &&
            !_propertiesExternal &&
            !_aiExternal)) {
      return;
    }
    _panelSyncTimer ??= Timer(const Duration(milliseconds: 50), () {
      _panelSyncTimer = null;
      if (mounted) _flushOpenPanels();
    });
  }

  void _flushOpenPanels() {
    if (isMobilePlatform) return;
    final openPanels = <DetachedPanel>[
      if (_panelExternal && MultiWindowService.isOpen(DetachedPanel.props))
        DetachedPanel.props,
      if (_elementsExternal &&
          MultiWindowService.isOpen(DetachedPanel.elements))
        DetachedPanel.elements,
      if (_propertiesExternal &&
          MultiWindowService.isOpen(DetachedPanel.properties))
        DetachedPanel.properties,
      if (_aiExternal && MultiWindowService.isOpen(DetachedPanel.ai))
        DetachedPanel.ai,
    ];
    if (openPanels.isEmpty) return;
    final shape = _graphShape();
    if (shape != _pushedShape) {
      _pushedShape = shape;
      _pushedParams = null;
      for (final panel in openPanels) {
        unawaited(
          MultiWindowService.push(
            panel,
            PanelPush.snapshot,
            panelSnapshot(panel),
          ),
        );
      }
      return;
    }
    final node = _selectedNode;
    if (node == null) return;
    final sig = '${node.id}|${jsonEncode(node.params)}';
    if (sig == _pushedParams) return;
    _pushedParams = sig;
    final payload = <String, dynamic>{'nodeId': node.id, 'params': node.params};
    for (final panel in openPanels) {
      unawaited(MultiWindowService.push(panel, PanelPush.nodeParams, payload));
    }
  }

  // ── PanelHostDelegate ──────────────────────────────────────────────────

  String get _detachedAppDataDir {
    final sep = Platform.pathSeparator;
    final env = Platform.environment;
    final base = Platform.isWindows
        ? (env['APPDATA'] ?? Directory.systemTemp.path)
        : Platform.isMacOS
        ? "${env['HOME'] ?? '/tmp'}/Library/Application Support"
        : (env['XDG_DATA_HOME'] ??
              "${env['HOME'] ?? '/tmp'}$sep.local${sep}share");
    return '$base${sep}FFmpeg++';
  }

  /// 独立面板要的完整快照（子窗口首次报到与主动刷新时取）。
  @override
  Map<String, dynamic> panelSnapshot(DetachedPanel panel) {
    final cfg = _appState.config;
    final node = _selectedNode;
    final includeElements =
        panel == DetachedPanel.props || panel == DetachedPanel.elements;
    final includeProperties =
        panel == DetachedPanel.props || panel == DetachedPanel.properties;
    final includeEditorData = includeElements || includeProperties;
    final isAi = panel == DetachedPanel.ai;
    final resolvedExt = includeProperties && node != null
        ? _resolveUpstreamExtension(node)
        : null;
    return <String, dynamic>{
      'panel': panel.id,
      'config': cfg.toJson(),
      if (isAi)
        // 配置 JSON 不含 Key（落盘安全），但独立 AI 窗口必须能发请求。
        // 凭据只经本机通道传递，不写文件。
        'aiCredentials': aiCredentialsOf(cfg),
      'appDataDir': _detachedAppDataDir,
      'appData': panelAppDataSnapshot(
        panel,
        () => <String, dynamic>{
          'videos': [
            for (final video in _appState.videos)
              {
                'id': video.id,
                'filename': video.filename,
                'sizeMb': video.sizeMb,
                'parsed': video.parsed,
              },
          ],
          'containers': [
            for (final container in _appState.containers) container.toJson(),
          ],
          'tasks': [for (final task in _appState.tasks) task.toJson()],
        },
      ),
      if (isAi)
        'graph': <String, dynamic>{
          'nodes': [for (final n in _nodes) n.toJson()],
          'connections': [for (final c in _connections) c.toJson()],
        },
      if (includeElements) 'toolbox': _buildToolboxDescriptors(),
      if (includeEditorData)
        // Include media tracks as well as display metadata for detached editors.
        'video': <String, dynamic>{
          'id': widget.video.id,
          'filepath': widget.video.filepath,
          'filename': widget.video.filename,
          'resolution': widget.video.resolution,
          'duration': widget.video.duration,
          'durationStr': widget.video.durationStr,
          'sizeMb': widget.video.sizeMb,
          'codec': widget.video.codec,
          'pixFmt': widget.video.pixFmt,
          'audioCodec': widget.video.audioCodec,
          'audioChannels': widget.video.audioChannels,
          'width': widget.video.width,
          'height': widget.video.height,
          'fps': widget.video.fps,
          'fileMediaType': widget.video.fileMediaType.name,
          'subtitles': [
            for (final track in widget.video.subtitles)
              {
                'index': track.index,
                'codec': track.codec,
                'language': track.language,
                'title': track.title,
                'forced': track.forced,
                'default': track.isDefault,
              },
          ],
        },
      if (includeProperties || includeElements)
        'props': <String, dynamic>{
          if (includeProperties) ...{
            'thumbPath': _thumbPath,
            if (node?.type == PipelineStepType.plugin) ...{
              'pluginEditable':
                  cfg.pluginsEnabled && node!.pluginCompatibilityIssue == null,
              'pluginIssue': node!.pluginUnavailableReason,
            },
            'outputName': resolvedExt == null
                ? widget.video.filename
                : widget.video.filename.replaceAll(
                    RegExp(r'\.[^.]+$'),
                    '.$resolvedExt',
                  ),
            'sourceImagePath': node == null
                ? null
                : _resolveSourceImagePath(node),
            'containerFileCount': widget.containerInfo?.fileCount ?? 0,
            'isAudioNoCover': _isAudioNoCover,
          },
          if (includeElements || includeProperties)
            'containerName': widget.containerInfo?.name,
        },
      if (includeProperties) 'selection': node?.toJson(),
      if (isAi)
        'ai': <String, dynamic>{
          'session':
              _aiPanelApi?.exportMessages() ?? _aiSessionCache ?? const [],
        },
    };
  }

  /// 元素工具箱的描述符列表（独立窗口按这份清单渲染芯片）。
  ///
  /// 语义与主窗口 `_buildToolbox` 一致：只在「显示可用」时过滤，收藏 / 最近 /
  /// 输入输出 / 视频 / 音频 / 图片 / 容器分组同源；门使用既有新增门协议。
  /// 逻辑块依赖主画布框选，仍保留在主窗口的控制分类内。
  List<Map<String, dynamic>> _buildToolboxDescriptors() {
    final avail = _showOnlyAvailable ? _availableTypes() : null;
    bool vis(PipelineStepType t) => avail == null || avail.contains(t);

    Map<String, dynamic> desc(PipelineStepType t, String group) {
      final dummy = PipelineNode(id: '', type: t);
      return <String, dynamic>{
        'id': t.name,
        'kind': 'node',
        'label': dummy.label,
        'labelEn': dummy.labelEn,
        'tag': dummy.mediaTag,
        'group': group,
      };
    }

    final out = <Map<String, dynamic>>[];
    void addAll(List<PipelineStepType> types, String group) {
      for (final t in types) {
        if (vis(t)) out.add(desc(t, group));
      }
    }

    final favs = _typesFromNames(
      _appState.config.favoriteNodeTypes,
    ).where(vis).toList();
    // 已经置顶在「收藏」里的不再重复出现在「最近使用」里（与主窗口同规则）
    final recents = _typesFromNames(
      _appState.config.recentNodeTypes,
    ).where((t) => !favs.contains(t)).where(vis).toList();
    addAll(favs, 'fav');
    addAll(recents, 'recent');
    addAll(const [PipelineStepType.start, PipelineStepType.output], 'io');
    addAll(_genericTypes, 'generic');
    addAll(_videoTypes, 'video');
    addAll(_audioTypes, 'audio');
    addAll(_imageTypes, 'image');
    if (_appState.config.pluginsEnabled) {
      for (final entry in PluginNodeCatalog.instance.entries) {
        out.add({
          'id': 'plugin:${entry.pluginId}/${entry.definition.id}',
          'kind': 'plugin',
          'label': entry.definition.displayName(_appState.config.language),
          'labelEn': entry.definition.displayName('en'),
          'tag':
              "${entry.definition.inputTypes.join('/')} → ${entry.definition.outputType}",
          'group': 'plugin',
        });
      }
    }
    if (widget.containerInfo != null) addAll(_containerTypes, 'container');
    for (final gate in LogicGateType.values) {
      out.add({
        'id': gate.name,
        'kind': 'gate',
        'gateType': gate.name,
        'label': gate.symbol(true),
        'labelEn': gate.name.toUpperCase(),
        'tag': gate.symbol(false),
        'group': 'control',
      });
    }
    return out;
  }

  /// 子窗口的请求总入口。返回值必须是可 JSON 序列化的（会原样回给子窗口）。
  @override
  Future<dynamic> onPanelRequest(
    String method,
    Map<String, dynamic> args,
  ) async {
    final panel = DetachedPanel.fromId(args['panel'] as String?);
    switch (method) {
      case PanelMethod.ready:
      case PanelMethod.refresh:
        {
          if (panel == null) return null;
          // 子窗口刚起来：记下当前指纹，之后只有真的变了才整图重发。
          _pushedShape = _graphShape();
          _pushedParams = null;
          return panelSnapshot(panel);
        }

      case PanelMethod.dockBack:
        {
          if (panel == DetachedPanel.ai) {
            final messages = args['messages'];
            if (messages is List) {
              _aiSessionCache = [
                for (final item in messages)
                  if (item is Map) Map<String, dynamic>.from(item),
              ];
            }
          }
          _dockExternalPanel(panel, fromWindow: true);
          return true;
        }

      case PanelMethod.setParams:
        {
          final nodeId = args['nodeId'] as String?;
          final params = args['params'];
          if (nodeId == null || params is! Map) return false;
          final idx = _nodes.indexWhere((n) => n.id == nodeId);
          if (idx < 0) return false;
          if (_nodes[idx].type == PipelineStepType.plugin) {
            final current = _nodes[idx];
            final proposed = PipelineNode(
              id: current.id,
              type: current.type,
              params: Map<String, dynamic>.from(params),
            );
            if (!_appState.config.pluginsEnabled ||
                jsonEncode(proposed.pluginEnvelope) !=
                    jsonEncode(current.pluginEnvelope) ||
                proposed.pluginUnavailableReason != null) {
              return false;
            }
          }
          setState(() {
            _nodes[idx].params
              ..clear()
              ..addAll(Map<String, dynamic>.from(params));
          });
          _commitChange();
          return true;
        }

      case PanelMethod.addNode:
        return _addNodeFromPanel(args);

      case PanelMethod.graphAddGate:
        return _addGateFromPanel(args);

      case PanelMethod.probe:
        {
          final path = args['path'] as String? ?? '';
          if (path.isEmpty) return <String, dynamic>{'success': false};
          return _appState.probeMedia(path);
        }

      case PanelMethod.updateConfig:
        {
          final json = args['config'];
          if (json is! Map) return false;
          final next = AppConfig.fromJson(Map<String, dynamic>.from(json));
          // 主窗口是新配置的持久化归属：子窗口发来的 JSON 不含 Key，
          // 必须把凭据合并回去，否则一次面板内改模型就会把主窗口的 Key 清空。
          final creds = args['aiCredentials'];
          applyAiCredentials(next, creds ?? aiCredentialsOf(_appState.config));
          await _appState.updateConfig((_) => next);
          return true;
        }

      case PanelMethod.aiTitle:
        {
          final title = args['title'] as String? ?? '';
          if (mounted) setState(() => _aiSessionTitle = title);
          return true;
        }

      case PanelMethod.graphApply:
        {
          final nodes = _nodesFromJson(args['nodes']);
          final conns = _connectionsFromJson(args['connections']);
          if (args['merge'] == true) {
            _aiOps.merge(nodes, conns);
          } else {
            _aiOps.apply(nodes, conns);
          }
          return true;
        }

      case PanelMethod.graphModify:
      case PanelMethod.graphSetGateParams:
        {
          final nodeId = args['nodeId'] as String? ?? '';
          final params = args['params'];
          if (params is! Map) return false;
          return _aiOps.modifyParams(nodeId, Map<String, dynamic>.from(params));
        }

      case PanelMethod.graphDeleteNode:
        _aiOps.deleteNode(args['nodeId'] as String? ?? '');
        return true;

      case PanelMethod.graphConnect:
        return _aiOps.connectNodes(
          args['fromId'] as String? ?? '',
          args['toId'] as String? ?? '',
        );

      case PanelMethod.graphDisconnect:
        return _aiOps.disconnectNodes(args['connId'] as String? ?? '');

      case PanelMethod.graphClearAll:
        _aiOps.clearAll();
        return true;

      case PanelMethod.graphUndo:
        _aiOps.undo();
        return true;

      case PanelMethod.graphRedo:
        _aiOps.redo();
        return true;

      case PanelMethod.graphSave:
        _aiOps.save();
        return true;

      case PanelMethod.graphCancelTasks:
        _aiOps.cancelTasks();
        return true;
    }
    return null;
  }

  /// 子窗口消失：面板必须回到主窗口，否则会进入「两边都不在」的死状态。
  @override
  void onPanelWindowGone(DetachedPanel panel) {
    final isAi = panel == DetachedPanel.ai;
    final isElements = panel == DetachedPanel.elements;
    final isProperties = panel == DetachedPanel.properties;
    final live = isAi
        ? _aiExternal
        : isElements
        ? _elementsExternal
        : isProperties
        ? _propertiesExternal
        : _panelExternal;
    _pushedShape = null;
    _pushedParams = null;
    if (!live || !mounted) return;
    setState(() {
      if (isAi) {
        _aiExternal = false;
        _aiDrawerOpen = true;
      } else if (isElements) {
        _elementsExternal = false;
      } else if (isProperties) {
        _propertiesExternal = false;
      } else {
        _panelExternal = false;
        _panelDetached = false;
        _panelHidden = false;
      }
    });
  }

  /// 独立窗口请求在画布上加一个节点。
  ///
  /// `nodeId` 是子窗口**本地生成**的 id，必须原样采用：子窗口的工具箱 / AI 面板
  /// 是同步拿到返回值的（方法通道是异步的），主窗口这边换成自己生成的 id 就会
  /// 与子窗口后续引用的 id 对不上。
  dynamic _addNodeFromPanel(Map<String, dynamic> args) {
    final typeId = args['typeId'] as String? ?? '';
    if (typeId.startsWith('plugin:')) {
      final parts = typeId.substring(7).split('/');
      if (parts.length != 2) return false;
      return _addPluginNode(
            parts[0],
            parts[1],
            Offset(
              (args['x'] as num?)?.toDouble() ?? _spawnCenter.dx,
              (args['y'] as num?)?.toDouble() ?? _spawnCenter.dy,
            ),
            requestedId: args['nodeId'] as String?,
          ) ??
          false;
    }
    PipelineStepType? type;
    for (final t in PipelineStepType.values) {
      if (t.name == typeId) {
        type = t;
        break;
      }
    }
    if (type == null ||
        type == PipelineStepType.unknown ||
        type == PipelineStepType.plugin)
      return false;
    final requestedId = args['nodeId'] as String?;
    final existing = _nodes.where((node) => node.id == requestedId).firstOrNull;
    if (existing != null) {
      return !existing.isGate && existing.type == type ? existing.id : false;
    }
    final node = PipelineNode(
      id: requestedId ?? _uuid.v4(),
      type: type,
      x: (args['x'] as num?)?.toDouble() ?? _spawnCenter.dx,
      y: (args['y'] as num?)?.toDouble() ?? _spawnCenter.dy,
    );
    _pushUndo();
    setState(() => _nodes.add(node));
    _commitChange();
    _trackUsage(type);
    return node.id;
  }

  /// 独立窗口请求加一个逻辑门节点（同样采用子窗口给的 id）。
  dynamic _addGateFromPanel(Map<String, dynamic> args) {
    final gate = LogicGateType.values
        .asNameMap()[args['gate'] as String? ?? ''];
    if (gate == null) return false;
    final requestedId = args['nodeId'] as String?;
    final existing = _nodes.where((node) => node.id == requestedId).firstOrNull;
    if (existing != null) {
      return existing.isGate && existing.gate == gate ? existing.id : false;
    }
    final node = PipelineNode(
      id: requestedId ?? _uuid.v4(),
      type: PipelineStepType.start,
      x: (args['x'] as num?)?.toDouble() ?? _spawnCenter.dx,
      y: (args['y'] as num?)?.toDouble() ?? _spawnCenter.dy,
      gateType: gate.name,
    );
    _pushUndo();
    setState(() => _nodes.add(node));
    _commitChange();
    _trackControlUsage(nodePickerGateUsageKey(gate.name), node.id);
    return node.id;
  }

  static List<PipelineNode> _nodesFromJson(Object? raw) {
    if (raw is! List) return const <PipelineNode>[];
    final out = <PipelineNode>[];
    for (final item in raw) {
      if (item is! Map) continue;
      try {
        out.add(PipelineNode.fromJson(Map<String, dynamic>.from(item)));
      } catch (_) {}
    }
    return out;
  }

  static List<PipelineConnection> _connectionsFromJson(Object? raw) {
    if (raw is! List) return const <PipelineConnection>[];
    final out = <PipelineConnection>[];
    for (final item in raw) {
      if (item is! Map) continue;
      try {
        out.add(PipelineConnection.fromJson(Map<String, dynamic>.from(item)));
      } catch (_) {}
    }
    return out;
  }

  // ── AI 面板构建（移动端底部弹层复用同一套回调接线） ──

  Widget _buildAiPanel(
    AppStrings s, {
    Key? key,
    bool startExpanded = false,
    VoidCallback? onCollapseRequested,
    ValueChanged<String>? onTitleGenerated,
    bool hideHeader = false,
    bool mobileSheet = false,
    VoidCallback? onCloseRequested,
    List<Map<String, dynamic>>? initialMessages,
    VoidCallback? onFloatOut,
    VoidCallback? onInlineFloat,
    bool standaloneWindow = false,
    void Function(AiPanelApi api)? onApiReady,
  }) {
    final ops = _aiOps;
    return AiPanelView(
      key: key,
      startExpanded: startExpanded,
      onCollapseRequested: onCollapseRequested,
      onTitleGenerated: onTitleGenerated,
      hideHeader: hideHeader,
      mobileSheet: mobileSheet,
      onCloseRequested: onCloseRequested,
      initialMessages: initialMessages,
      onFloatOut: onFloatOut,
      onInlineFloat: onInlineFloat,
      standaloneWindow: standaloneWindow,
      onApiReady: onApiReady,
      strings: s,
      existingNodes: _nodes,
      existingConnections: _connections,
      onApplyGraph: ops.apply,
      onMergeGraph: ops.merge,
      onModifyNodeParams: ops.modifyParams,
      onClearAll: ops.clearAll,
      onUndo: ops.undo,
      onRedo: ops.redo,
      onSave: ops.save,
      onAddNode: ops.addNode,
      onAddGate: ops.addGate,
      onSetGateParams: ops.setGateParams,
      onDeleteNode: ops.deleteNode,
      onConnectNodes: ops.connectNodes,
      onDisconnectNodes: ops.disconnectNodes,
      onCancelTasks: ops.cancelTasks,
    );
  }

  /// The portal is anchored to the editor's route OverlayEntry, so dialogs and
  /// pages pushed later paint above it. Keep the portal shown after first use;
  /// Visibility retains the chat when its sheet/sidebar is dismissed.
  Widget _buildMobileAiOverlay(
    BuildContext overlayContext,
  ) => ValueListenableBuilder<bool>(
    valueListenable: _mobileAiVisible,
    builder: (context, visible, _) {
      final media = MediaQuery.of(context);
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final language = context.select<AppState, String>(
        (state) => state.config.language,
      );
      final strings = AppStrings.of(language);
      final landscape = media.orientation == Orientation.landscape;
      final insets = media.viewInsets.bottom;
      final available = math.max(
        0.0,
        media.size.height - media.viewPadding.top - 12 - insets,
      );
      final panelHeight = insets > 0
          ? available
          : math.min(media.size.height * 0.88, available);
      final panelWidth = math.min(
        media.size.width,
        (media.size.width * 0.42).clamp(280.0, 360.0),
      );
      return Positioned.fill(
        child: Visibility(
          visible: visible,
          maintainState: true,
          child: ExcludeFocus(
            excluding: !visible,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ModalBarrier(
                    color: scheme.scrim.withAlpha(76),
                    dismissible: true,
                    onDismiss: _closeMobileAi,
                    semanticsLabel: MaterialLocalizations.of(
                      context,
                    ).modalBarrierDismissLabel,
                  ),
                ),
                Align(
                  alignment: landscape
                      ? Alignment.centerLeft
                      : Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: insets),
                    child: Material(
                      color:
                          theme.bottomSheetTheme.backgroundColor ??
                          scheme.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: landscape
                            ? const BorderRadius.horizontal(
                                right: Radius.circular(20),
                              )
                            : const BorderRadius.vertical(
                                top: Radius.circular(22),
                              ),
                        side: BorderSide(
                          color: scheme.outlineVariant.withAlpha(100),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: SizedBox(
                        key: const ValueKey('ai-mobile-retained-sheet'),
                        width: landscape ? panelWidth : media.size.width,
                        height: landscape
                            ? math.max(0.0, media.size.height - insets)
                            : panelHeight,
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: landscape ? media.viewPadding.left : 0,
                            top: landscape ? media.viewPadding.top : 0,
                            bottom: media.padding.bottom,
                          ),
                          child: Column(
                            children: [
                              if (!landscape)
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onVerticalDragEnd: (details) {
                                    if ((details.primaryVelocity ?? 0) > 180) {
                                      _closeMobileAi();
                                    }
                                  },
                                  child: SizedBox(
                                    height: 18,
                                    child: Center(
                                      child: Container(
                                        width: 40,
                                        height: 4,
                                        decoration: BoxDecoration(
                                          color: scheme.outlineVariant,
                                          borderRadius: BorderRadius.circular(
                                            2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: _buildAiPanel(
                                  strings,
                                  key: _aiPanelKey,
                                  startExpanded: true,
                                  mobileSheet: true,
                                  onCloseRequested: _closeMobileAi,
                                  onApiReady: (api) => _aiPanelApi = api,
                                  onTitleGenerated: (title) {
                                    if (mounted) {
                                      setState(() => _aiSessionTitle = title);
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  void _openAiSheet(AppStrings s) {
    if (_mobileAiVisible.value) return;
    if (!_mobileAiPortal.isShowing) _mobileAiPortal.show();
    _mobileAiVisible.value = true;
    final route = ModalRoute.of(context);
    if (route != null) {
      _mobileAiHistory = LocalHistoryEntry(
        onRemove: () {
          _mobileAiHistory = null;
          _mobileAiVisible.value = false;
          FocusManager.instance.primaryFocus?.unfocus();
        },
      );
      route.addLocalHistoryEntry(_mobileAiHistory!);
    }
  }

  void _closeMobileAi() {
    _mobileAiVisible.value = false;
    _mobileAiHistory?.remove();
    _mobileAiHistory = null;
    FocusManager.instance.primaryFocus?.unfocus();
  }

  // ── 画布浮动控件 ──

  Widget _buildCanvasControls(ColorScheme scheme, AppStrings s) {
    Widget divider() => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: SizedBox(
        width: 28,
        child: Divider(height: 1, color: scheme.outlineVariant.withAlpha(100)),
      ),
    );
    return NodeEditorToolRail(
      key: const ValueKey('editor-canvas-tool-rail'),
      children: [
        if (!_panelExternal && !(_elementsExternal && _propertiesExternal)) ...[
          _controlBtn(
            _panelHidden || _panelMinimized
                ? Icons.view_sidebar_outlined
                : Icons.view_sidebar_rounded,
            _panelHidden || _panelMinimized
                ? (s.isZh ? '展开元素 / 属性' : 'Expand elements / properties')
                : (s.isZh ? '收起元素 / 属性' : 'Hide elements / properties'),
            scheme,
            () => setState(() {
              if (_panelHidden || _panelMinimized) {
                _panelHidden = false;
                _panelMinimized = false;
              } else {
                _panelHidden = true;
              }
            }),
            selected: !_panelHidden && !_panelMinimized,
          ),
          divider(),
        ],
        _controlBtn(
          Icons.auto_fix_high,
          s.isZh ? '整理' : 'Arrange',
          scheme,
          _autoLayout,
        ),
        const SizedBox(height: 2),
        _controlBtn(
          Icons.my_location,
          s.isZh ? '定位源' : 'Source',
          scheme,
          () => _goToSource(s),
        ),
        divider(),
        _controlBtn(
          Icons.zoom_out,
          s.isZh ? '缩小' : 'Zoom out',
          scheme,
          () => _zoomTo(_currentScale - 0.15),
        ),
        const SizedBox(height: 2),
        _controlBtn(
          Icons.zoom_in,
          s.isZh ? '放大' : 'Zoom in',
          scheme,
          () => _zoomTo(_currentScale + 0.15),
        ),
        const SizedBox(height: 2),
        _controlBtn(
          Icons.fit_screen_outlined,
          s.isZh ? '适应画布' : 'Fit',
          scheme,
          _zoomToFit,
        ),
        divider(),
        _controlBtn(
          Icons.search,
          s.isZh ? '探测模式' : 'Probe',
          scheme,
          () => setState(() => _probeMode = !_probeMode),
          selected: _probeMode,
        ),
        const SizedBox(height: 2),
        _controlBtn(
          Icons.route,
          s.isZh ? '隐藏逻辑线' : 'Hide logic',
          scheme,
          () => setState(() => _hideLogic = !_hideLogic),
          selected: _hideLogic,
          color: scheme.error,
        ),
      ],
    );
  }

  Widget _controlBtn(
    IconData icon,
    String tooltip,
    ColorScheme scheme,
    VoidCallback onTap, {
    Color? color,
    bool selected = false,
  }) => Semantics(
    toggled: selected ? true : null,
    child: Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 250),
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, size: 20),
        style: IconButton.styleFrom(
          foregroundColor: selected
              ? (color ?? scheme.primary)
              : scheme.onSurfaceVariant,
          backgroundColor: selected
              ? (color ?? scheme.primary).withAlpha(24)
              : Colors.transparent,
          hoverColor: scheme.primary.withAlpha(20),
          highlightColor: scheme.primary.withAlpha(30),
          minimumSize: const Size.square(44),
          maximumSize: const Size.square(44),
          padding: const EdgeInsets.all(10),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          side: selected
              ? BorderSide(color: (color ?? scheme.primary).withAlpha(45))
              : BorderSide.none,
        ),
      ),
    ),
  );

  // ── 底栏 ──

  String _currentGraphJsonForSize() {
    if (_sizeTickCached != _sizeTick) {
      _graphJsonSizeCached = jsonEncode(_currentGraph().toJson());
      _sizeTickCached = _sizeTick;
    }
    return _graphJsonSizeCached;
  }

  Future<int?> _inputFileSize() {
    final path = widget.video.filepath.trim();
    if (_inputSizeFuture == null || path != _inputSizePath) {
      _inputSizePath = path;
      _inputSizeFuture = path.isEmpty
          ? Future<int?>.value()
          : File(path).length();
    }
    return _inputSizeFuture!;
  }

  String _formatExactBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(2)} MB';
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }

  String _inputSizeLabel(AppStrings s, AsyncSnapshot<int?> snapshot) {
    if (snapshot.hasError) return s.isZh ? '不可用' : 'Unavailable';
    if (snapshot.connectionState != ConnectionState.done) return '…';
    final bytes = snapshot.data;
    if (bytes == null) return '—';
    return _formatExactBytes(bytes);
  }

  String _fppxSizeLabel(AppStrings s) {
    final size = _lastExportedFppxSize;
    if (size == null ||
        _lastExportedGraphJson != _currentGraphJsonForSize() ||
        _lastExportedFormat != _writeFormat) {
      return s.isZh ? '.fppx 未导出' : '.fppx not exported';
    }
    return '.fppx ${_formatExactBytes(size)}';
  }

  Widget _buildBottomBar(ColorScheme scheme, AppStrings s) {
    final v = widget.video;
    final srcCount = _nodes
        .where((n) => n.type == PipelineStepType.start && !n.isGate)
        .length;
    final outCount = _nodes
        .where((n) => n.type == PipelineStepType.output)
        .length;
    final countsText = s.isZh
        ? '${_nodes.length} 节点  |  $srcCount 源  |  $outCount 输出  |  ${_connections.length} 连线'
        : '${_nodes.length} nodes  |  $srcCount src  |  $outCount out  |  ${_connections.length} links';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withAlpha(50)),
        ),
      ),
      // 移动端：左半文件信息条 + 右半最右为节点/源/输出/连线数据（底部信息条约 1/2 + 数据右置）。
      child: isMobilePlatform
          ? Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, size: 13, color: scheme.outline),
                      const SizedBox(width: 5),
                      Expanded(
                        child: FutureBuilder<int?>(
                          future: _inputFileSize(),
                          builder: (context, snapshot) => Text(
                            '${v.resolution}  |  ${v.durationStr}  |  ${s.isZh ? '源' : 'Source'} ${_inputSizeLabel(s, snapshot)}  |  ${_fppxSizeLabel(s)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.outline,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                      if (_autosaveIndicator) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.cloud_done_outlined,
                          size: 13,
                          color: context.sem.success,
                        ),
                      ],
                    ],
                  ),
                ),
                Flexible(
                  child: Text(
                    countsText,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.outline, fontSize: 11),
                  ),
                ),
              ],
            )
          : Row(
              children: [
                Icon(Icons.info_outline, size: 14, color: scheme.outline),
                const SizedBox(width: 6),
                Flexible(
                  child: FutureBuilder<int?>(
                    future: _inputFileSize(),
                    builder: (context, snapshot) => Text(
                      '${v.resolution}  |  ${v.durationStr}  |  ${s.isZh ? '源' : 'Source'} ${_inputSizeLabel(s, snapshot)}  |  ${_fppxSizeLabel(s)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: scheme.outline, fontSize: 12),
                    ),
                  ),
                ),
                if (_autosaveIndicator) ...[
                  const SizedBox(width: 12),
                  Icon(
                    Icons.cloud_done_outlined,
                    size: 14,
                    color: context.sem.success,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    s.isZh ? '已自动保存' : 'Auto-saved',
                    style: TextStyle(fontSize: 10, color: context.sem.success),
                  ),
                ],
                const Spacer(),
                Text(
                  countsText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.outline, fontSize: 11),
                ),
              ],
            ),
    );
  }

  Widget _desktopToolbarButton(
    ColorScheme scheme, {
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool? selected,
    Color? selectedColor,
  }) {
    final activeColor = selectedColor ?? scheme.primary;
    return SizedBox.square(
      dimension: 34,
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, size: 18),
        isSelected: selected,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: selected == true
              ? activeColor
              : scheme.onSurfaceVariant,
          disabledForegroundColor: scheme.onSurface.withAlpha(97),
          backgroundColor: selected == true ? activeColor.withAlpha(30) : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
    );
  }

  List<Widget> _desktopToolbarEditActions(ColorScheme scheme, AppStrings s) => [
    _desktopToolbarButton(
      scheme,
      icon: Icons.undo,
      tooltip: s.isZh ? '撤销' : 'Undo',
      onPressed: _undoStack.isEmpty ? null : _undo,
    ),
    _desktopToolbarButton(
      scheme,
      icon: Icons.redo,
      tooltip: s.isZh ? '重做' : 'Redo',
      onPressed: _redoStack.isEmpty ? null : _redo,
    ),
  ];

  List<Widget> _desktopToolbarViewActions(ColorScheme scheme, AppStrings s) => [
    _desktopToolbarButton(
      scheme,
      icon: Icons.search,
      tooltip: s.isZh
          ? '探测模式：悬停端口显示信号'
          : 'Probe: hover ports to inspect signals',
      selected: _probeMode,
      onPressed: () => setState(() => _probeMode = !_probeMode),
    ),
    _desktopToolbarButton(
      scheme,
      icon: Icons.route,
      tooltip: s.isZh
          ? '隐藏逻辑线（控制连线、逻辑门、逻辑端口）'
          : 'Hide logic (control wires, gates, logic ports)',
      selected: _hideLogic,
      selectedColor: scheme.error,
      onPressed: () => setState(() => _hideLogic = !_hideLogic),
    ),
    if (_panelHidden)
      _desktopToolbarButton(
        scheme,
        icon: Icons.widgets_outlined,
        tooltip: s.isZh ? '显示元素 / 属性面板' : 'Show elements / properties',
        onPressed: () => setState(() {
          _panelHidden = false;
          _panelDetached = false;
          _panelFloatPos = null;
        }),
      ),
  ];

  Widget _desktopToolbarFormatButton(ColorScheme scheme, AppStrings s) {
    final label = _writeFormat == 'v2'
        ? (s.isZh ? '新版 Beta' : 'New Beta')
        : (s.isZh ? '旧版' : 'Legacy');
    return Tooltip(
      message: s.isZh
          ? '写入格式：$label（点击切换）'
          : 'Write format: $label (click to switch)',
      child: OutlinedButton.icon(
        key: const ValueKey('editor-desktop-write-format'),
        onPressed: () => setState(
          () => _writeFormat = _writeFormat == 'v2' ? 'legacy' : 'v2',
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.onSurfaceVariant,
          backgroundColor: scheme.surfaceContainerLow,
          side: BorderSide(color: scheme.outlineVariant),
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
        icon: const Icon(Icons.save_as_outlined, size: 16),
        label: Text(label, maxLines: 1),
      ),
    );
  }

  List<Widget> _desktopToolbarFileActions(ColorScheme scheme, AppStrings s) => [
    _desktopToolbarButton(
      scheme,
      icon: Icons.file_download_outlined,
      tooltip: s.importConfig,
      onPressed: () => _importConfig(s),
    ),
    const SizedBox(width: 4),
    _desktopToolbarButton(
      scheme,
      icon: Icons.file_upload_outlined,
      tooltip: s.isZh ? '导出配置' : 'Export Config',
      onPressed: _nodes.isEmpty ? null : () => _exportConfig(s),
    ),
    const SizedBox(width: 8),
    Tooltip(
      message: s.save,
      child: FilledButton.icon(
        key: const ValueKey('editor-desktop-save'),
        onPressed: _save,
        style:
            _saveButtonStyle(
              scheme,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const WidgetStatePropertyAll(
                TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
        icon: const Icon(Icons.save_outlined, size: 18),
        label: Text(s.save),
      ),
    ),
  ];

  Widget _buildExpandedDesktopTopBar(ColorScheme scheme, AppStrings s) {
    Widget group(String key, List<Widget> actions) => DecoratedBox(
      key: ValueKey(key),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withAlpha(110),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Row(mainAxisSize: MainAxisSize.min, children: actions),
      ),
    );
    return Padding(
      key: const ValueKey('editor-desktop-toolbar'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          if (!Platform.isWindows) ...[
            _desktopToolbarButton(
              scheme,
              icon: Icons.arrow_back,
              tooltip: s.isZh ? '返回' : 'Back',
              onPressed: () async {
                final nav = Navigator.of(context);
                if (await _onWillPop()) nav.pop();
              },
            ),
            const SizedBox(width: 8),
          ],
          // Scroll only secondary tools; format and save stay visible at 600dp.
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              primary: false,
              child: Row(
                children: [
                  Icon(
                    Icons.account_tree_outlined,
                    size: 16,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    s.isZh ? '节点编辑器' : 'Node Editor',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 14),
                  group(
                    'editor-desktop-edit-actions',
                    _desktopToolbarEditActions(scheme, s),
                  ),
                  const SizedBox(width: 8),
                  group(
                    'editor-desktop-view-actions',
                    _desktopToolbarViewActions(scheme, s),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _desktopToolbarFormatButton(scheme, s),
          const SizedBox(width: 12),
          if (!Platform.isWindows) ...[
            Container(width: 1, height: 24, color: scheme.outlineVariant),
            const SizedBox(width: 8),
            ..._desktopToolbarFileActions(scheme, s),
          ] else
            Text(
              s.isZh ? '右键添加节点' : 'Right-click to add',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Widget _buildCompactDesktopTopBar(ColorScheme scheme, AppStrings s) {
    final actions = <Widget>[
      ..._desktopToolbarEditActions(scheme, s),
      const MobileActionGroupBreak(),
      ..._desktopToolbarViewActions(scheme, s),
      const MobileActionGroupBreak(),
      _desktopToolbarFormatButton(scheme, s),
      if (!Platform.isWindows) ...[
        const MobileActionGroupBreak(),
        ..._desktopToolbarFileActions(scheme, s),
      ],
    ];
    final title = Text(s.isZh ? '节点编辑器' : 'Node Editor');
    if (Platform.isWindows) {
      return MobilePillTopBar(title: title, actions: actions);
    }
    return MobileSubPageTopBar(
      title: title,
      actions: actions,
      onBack: () async {
        final nav = Navigator.of(context);
        if (await _onWillPop()) nav.pop();
      },
    );
  }

  // ── 移动端专用：顶部浮动菜单栏 ──

  double _mobileToolbarHeight() =>
      _kMobileBarHeight *
      context.read<AppState>().config.editorToolbarScale.clamp(1.0, 1.1);

  Widget _buildMobileTopBar(ColorScheme scheme, AppStrings s) {
    final cfg = context.read<AppState>().config;
    // 按功能拆成三颗药丸（Apple HIG 工具栏分组）：
    //   返回 | 撤销 · 重做 | 工具箱 ·（属性）·（AI）· 保存 · 更多
    // 「整理 / 定位源」收进「更多」，常见手机宽度下一行就放下全部操作，
    // 不再是一条 330dp 宽、要横向滑动才能找到按钮的长药丸；
    // 只有极窄屏 / 属性恢复按钮也出现时才整排横向滚动兜底。
    // 图标统一中性色，不混入莫奈主题色（保存也不再是主题色实心圆）。
    final height = _mobileToolbarHeight();
    final ink = scheme.onSurfaceVariant;
    final selectedId = _selectedNode?.id ?? _selectedLogicBlockId;
    final propsHidden =
        selectedId != null && _mobilePropsHiddenFor == selectedId;
    Widget pill(List<Widget> children) {
      final circular = children.length == 1;
      final surface = MobileGlassPill(
        height: height,
        radius: height / 2,
        padding: EdgeInsets.symmetric(
          horizontal: circular ? 0 : _kMobileBarBtnPad,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
      return circular ? SizedBox(width: height, child: surface) : surface;
    }

    final back = _mobileBarBtn(
      Icons.arrow_back,
      () async {
        final nav = Navigator.of(context);
        if (await _onWillPop()) nav.pop();
      },
      scheme,
      tooltip: s.isZh ? '返回' : 'Back',
    );
    final history = <Widget>[
      _mobileBarBtn(
        Icons.undo,
        _undoStack.isEmpty ? null : _undo,
        scheme,
        color: _undoStack.isEmpty ? scheme.outlineVariant : ink,
        tooltip: s.isZh ? '撤销' : 'Undo',
      ),
      _mobileBarBtn(
        Icons.redo,
        _redoStack.isEmpty ? null : _redo,
        scheme,
        color: _redoStack.isEmpty ? scheme.outlineVariant : ink,
        tooltip: s.isZh ? '重做' : 'Redo',
      ),
    ];
    final tools = <Widget>[
      _mobileBarBtn(
        _mobileToolboxOpen ? Icons.close : Icons.add,
        () => setState(() => _mobileToolboxOpen = !_mobileToolboxOpen),
        scheme,
        color: scheme.onSurface,
        tooltip: s.isZh ? '工具箱' : 'Toolbox',
      ),
      // 属性卡片被收起后，用这枚图标恢复（仅当当前选中的对象正是被收起的那个）
      if (propsHidden)
        _mobileBarBtn(
          Icons.tune,
          () => setState(() => _mobilePropsHiddenFor = null),
          scheme,
          color: scheme.onSurface,
          tooltip: s.isZh ? '显示属性面板' : 'Show properties',
        ),
      if (cfg.aiEnabled)
        _mobileBarBtn(
          Icons.smart_toy,
          () => _openAiSheet(s),
          scheme,
          color: scheme.onSurface,
          tooltip: s.isZh ? 'AI 助手' : 'AI Assistant',
        ),
      _mobileBarBtn(
        Icons.save_outlined,
        _save,
        scheme,
        color: scheme.onSurface,
        tooltip: s.save,
      ),
      SizedBox(
        width: _kMobileBarBtnBox,
        height: _kMobileBarBtnBox,
        child: ScaleMenuButton<String>(
          icon: Icons.more_vert,
          tooltip: s.isZh ? '更多操作' : 'More actions',
          size: _kMobileBarBtnBox,
          iconSize: 18,
          menuWidth: 230,
          items: [
            OptionItem(
              'arrange',
              s.isZh ? '整理' : 'Arrange',
              icon: Icons.auto_fix_high,
            ),
            OptionItem(
              'source',
              s.isZh ? '定位源' : 'Source',
              icon: Icons.my_location,
            ),
            OptionItem(
              'export',
              s.isZh ? '导出配置' : 'Export Config',
              icon: Icons.file_upload_outlined,
            ),
            OptionItem(
              'import',
              s.importConfig,
              icon: Icons.file_download_outlined,
            ),
            OptionItem(
              'probe',
              s.isZh ? '探测模式' : 'Probe',
              icon: Icons.search,
              subtitle: _probeMode
                  ? (s.isZh ? '已开启' : 'On')
                  : (s.isZh ? '已关闭' : 'Off'),
            ),
            OptionItem(
              'hide',
              s.isZh ? '隐藏逻辑线' : 'Hide logic',
              icon: Icons.route,
              subtitle: _hideLogic
                  ? (s.isZh ? '已隐藏' : 'Hidden')
                  : (s.isZh ? '显示中' : 'Shown'),
            ),
            OptionItem(
              'format',
              s.isZh ? '写入格式' : 'Write format',
              icon: Icons.save_as_outlined,
              subtitle: _writeFormat == 'v2' ? 'v2' : 'legacy',
            ),
            OptionItem(
              'orientation',
              _isLandscape
                  ? (s.isZh ? '切换到竖屏' : 'Switch to portrait')
                  : (s.isZh ? '切换到横屏' : 'Switch to landscape'),
              icon: Icons.screen_rotation,
            ),
          ],
          onSelected: (v) {
            switch (v) {
              case 'arrange':
                _autoLayout();
                break;
              case 'source':
                _goToSource(s);
                break;
              case 'export':
                if (_nodes.isNotEmpty) _exportConfig(s);
                break;
              case 'import':
                _importConfig(s);
                break;
              case 'probe':
                setState(() => _probeMode = !_probeMode);
                break;
              case 'hide':
                setState(() => _hideLogic = !_hideLogic);
                break;
              case 'format':
                setState(
                  () => _writeFormat = _writeFormat == 'v2' ? 'legacy' : 'v2',
                );
                break;
              case 'orientation':
                _toggleOrientation();
                break;
            }
          },
        ),
      ),
    ];
    return LayoutBuilder(
      key: const ValueKey('editor-mobile-toolbar'),
      builder: (context, constraints) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: constraints.maxWidth),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              pill([back]),
              const SizedBox(width: _kMobileBarPillGap),
              pill(history),
              const SizedBox(width: _kMobileBarPillGap),
              pill(tools),
            ],
          ),
        ),
      ),
    );
  }

  // ── 移动端画布悬浮药丸（顶部工具栏 / 左下缩放条）的统一尺寸 ──
  //
  // Both bars retain 48px touch targets; narrow toolbars scroll horizontally.
  // The surface includes 2dp vertical padding around each 44dp action.
  static const double _kMobileBarHeight = 44;
  static const double _kMobileBarBtnIcon = 18;
  static const double _kMobileBarBtnPad = 1;

  /// 顶部工具栏药丸之间的间距（三颗药丸 + 两个间距在 360dp 宽屏内放得下）。
  static const double _kMobileBarPillGap = 6;

  /// 左下缩放条：次要控件，比顶部工具栏小一档（40 高、40 可点）。
  static const double _kMobileZoomBarHeight = 40;
  static const double _kMobileZoomBtnBox = 40;
  static const double _kMobileZoomBtnIcon = 17;

  /// Minimum touch target for mobile action buttons, including overflow menus.
  static const double _kMobileBarBtnBox = 44;

  /// 移动端底部缩放药丸的**实际**缩放系数（唯一来源）。
  ///
  /// 药丸用 [Transform.scale] 放大，布局盒仍是 [_kMobileBarHeight] 高，而绘制
  /// 高度是 [_kMobileBarHeight] × scale —— 任何需要「排在这颗药丸上方」的悬浮
  /// 元素都必须用这个系数算偏移，否则药丸调大 / 调小后就会重叠或飘走。
  ///
  /// 历史上文件信息条错用了 editorToolbarScale（顶部工具栏的系数），于是用户把
  /// 「缩放条大小」调大后药丸长高、信息条不动，看起来就是
  /// 「节点文件描述偏移到上方去了」。
  double _mobileZoomBarScale(double availableWidth) {
    return math.min(
      context.read<AppState>().config.editorZoomScale.clamp(1.0, 1.6),
      math.max(1.0, (availableWidth - 106) / 156),
    );
  }

  // ── 移动端专用：底部左侧缩放条 ──

  Widget _buildMobileBottomLeftBar(
    ColorScheme scheme,
    AppStrings s, {
    required double scale,
  }) {
    // 缩放条大小可在设置中调节（editorZoomScale），直接放大布局盒（不用
    // Transform.scale），点击区域与相邻元素的避让都按真实尺寸计算。
    // 默认比顶部工具栏小一档：40 高、按钮紧贴，不再是一条 48 高的大药丸。
    final height = _kMobileZoomBarHeight * scale;
    final iconSize = _kMobileZoomBtnIcon * math.min(scale, 1.25);
    final btnBox = _kMobileZoomBtnBox * math.min(scale, 1.2);
    return MobileGlassPill(
      height: height,
      radius: height / 2,
      padding: EdgeInsets.symmetric(horizontal: 2 * scale),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _mobileZoomBarBtn(
            Icons.zoom_out,
            () => _zoomTo(_currentScale - 0.15),
            scheme,
            iconSize: iconSize,
            box: btnBox,
            tooltip: s.isZh ? '缩小' : 'Zoom out',
          ),
          _mobileZoomBarBtn(
            Icons.zoom_in,
            () => _zoomTo(_currentScale + 0.15),
            scheme,
            iconSize: iconSize,
            box: btnBox,
            tooltip: s.isZh ? '放大' : 'Zoom in',
          ),
          _mobileZoomBarBtn(
            Icons.fit_screen_outlined,
            _zoomToFit,
            scheme,
            iconSize: iconSize,
            box: btnBox,
            tooltip: s.isZh ? '适应画布' : 'Fit to canvas',
          ),
        ],
      ),
    );
  }

  Widget _mobileZoomBarBtn(
    IconData icon,
    VoidCallback? onTap,
    ColorScheme scheme, {
    required double iconSize,
    required double box,
    required String tooltip,
  }) {
    return MobileGlassPillAction(
      icon: icon,
      tooltip: tooltip,
      color: scheme.onSurfaceVariant,
      size: box,
      iconSize: iconSize,
      padding: EdgeInsets.zero,
      minTarget: box,
      onTap: onTap,
    );
  }

  // ── 移动端专用：底部中央文件信息 ──

  Widget _buildMobileFileInfo(
    ColorScheme scheme,
    AppStrings s, {
    required double maxWidth,
  }) {
    final v = widget.video;
    final nodesLabel = s.isZh ? '节点' : 'nodes';
    // 右下角的**淡文字**：只常驻最常看的「分辨率 · 时长 · 节点数」。
    //
    // 之前是通长 34dp 的近黑药丸（用户说的「雷霆大黑边」），合并成一行后仍和
    // 缩放药丸抢横向空间；现在彻底去容器，改成角落里的低对比度文字 —— 看得见
    // 但不抢画面，也不会撞到药丸。完整信息（源大小 / FPPX）仍然长按查看。
    final summary =
        '${v.resolution} · ${v.durationStr} · ${_nodes.length} $nodesLabel';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => _showMobileFileInfoSheet(s),
      child: ConstrainedBox(
        key: const ValueKey('editor-mobile-file-info'),
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: withoutAppTextScale(
          context,
          Text(
            summary,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              height: 1.2,
              color: scheme.onSurface.withAlpha(96),
            ),
          ),
        ),
      ),
    );
  }

  /// 长按底部信息药丸 -> 完整文件信息。
  ///
  /// 之所以把「源大小 / FPPX 大小」搬到这里：它们不是随画面变化的实时值，
  /// 常驻在画布下沿只会把信息条撑成两行（也就撑成了那条「大黑边」）。
  Future<void> _showMobileFileInfoSheet(AppStrings s) async {
    final v = widget.video;
    final int? bytes = await _inputFileSize();
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    final rows = <(String, String)>[
      (s.isZh ? '分辨率' : 'Resolution', v.resolution),
      (s.isZh ? '时长' : 'Duration', v.durationStr),
      (s.isZh ? '节点' : 'Nodes', '${_nodes.length}'),
      (
        s.isZh ? '源大小' : 'Source size',
        bytes == null ? '—' : _formatExactBytes(bytes),
      ),
      ('.fppx', _fppxSizeLabel(s)),
    ];
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    Flexible(
                      child: Text(
                        value,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _mobileBarBtn(
    IconData icon,
    VoidCallback? onTap,
    ColorScheme scheme, {
    Color? color,
    Color? bg,
    double size = _kMobileBarBtnIcon,
    String? tooltip,
  }) {
    return MobileGlassPillAction(
      icon: icon,
      tooltip: tooltip ?? '',
      color: color ?? scheme.onSurfaceVariant,
      bg: bg,
      size: _kMobileBarBtnBox,
      iconSize: size,
      padding: EdgeInsets.zero,
      onTap: onTap,
    );
  }

  // ── 移动端专用：工具箱弹出层 ──

  Widget _buildMobileToolboxSheet(ColorScheme scheme, AppStrings s) {
    return GestureDetector(
      onTap: () => setState(() => _mobileToolboxOpen = false),
      child: Container(
        color: Colors.black.withAlpha(120),
        child: GestureDetector(
          onTap: () {},
          child: Center(
            child: Container(
              width: math.min(320, MediaQuery.sizeOf(context).width - 32),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.7,
              ),
              margin: const EdgeInsets.all(16),
              child: GlassPanel(
                radius: 24,
                padding: const EdgeInsets.all(12),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.widgets_outlined,
                            size: 16,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            s.isZh ? '添加节点' : 'Add Node',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          const Spacer(),
                          // 「显示可用」：与桌面端「元素」面板同一个开关，移动端也能用
                          MobileGlassPillAction(
                            icon: _showOnlyAvailable
                                ? Icons.filter_alt
                                : Icons.filter_alt_outlined,
                            tooltip: _showOnlyAvailable
                                ? (s.isZh ? '显示全部元素' : 'Show all elements')
                                : (s.isZh
                                      ? '只显示当前文件可用的元素'
                                      : 'Only show elements usable for this file'),
                            color: _showOnlyAvailable
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            onTap: () => setState(
                              () => _showOnlyAvailable = !_showOnlyAvailable,
                            ),
                          ),
                          MobileGlassPillAction(
                            icon: Icons.close,
                            tooltip: MaterialLocalizations.of(
                              context,
                            ).closeButtonTooltip,
                            color: scheme.onSurfaceVariant,
                            onTap: () =>
                                setState(() => _mobileToolboxOpen = false),
                          ),
                        ],
                      ),
                      // 移动端操作说明：点击=添加到画布中心；逻辑块需要先在画布框选元素
                      Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 6),
                        child: Row(
                          children: [
                            Icon(
                              Icons.touch_app_outlined,
                              size: 11,
                              color: scheme.outline,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                s.isZh
                                    ? '点击节点即添加到画布中心；循环/选择循环需在画布框选元素'
                                    : 'Tap a node to add it at canvas center; loops require box-selecting elements',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  color: scheme.outline,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildToolboxSearch(scheme, s, dense: false),
                              _buildToolboxBody(scheme, s, dense: false),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── 移动端专用：属性编辑底部弹层 ──

  Widget _buildMobilePropertiesWindow(ColorScheme scheme, AppStrings s) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final maxW = math.max(0.0, constraints.maxWidth - 12);
          final width = _panelFloatWidth
              .clamp(math.min(280.0, maxW), maxW)
              .toDouble();
          final height = _panelMinimized
              ? _kFloatTitleH
              : (_panelDetached
                    ? math.min(_panelFloatHeight, constraints.maxHeight)
                    : constraints.maxHeight);
          final pos = _clampFloatTo(
            _panelFloatPos ?? Offset(constraints.maxWidth - width, 0),
            constraints.biggest,
            width,
            height: height,
          );
          return Stack(
            key: _panelViewportKey,
            children: [
              Positioned(
                left: _panelDetached ? pos.dx : constraints.maxWidth - width,
                top: _panelDetached ? pos.dy : 0,
                width: width,
                height: math.min(height, constraints.maxHeight),
                child: ExcludeFocus(
                  excluding: !_mobilePropsShown,
                  child: Visibility(
                    visible: _mobilePropsShown,
                    maintainState: true,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: _buildMobilePropertiesSheet(scheme, s),
                        ),
                        if (!_panelMinimized)
                          Positioned(
                            left: _panelDetached ? null : 0,
                            right: _panelDetached ? 0 : null,
                            top: _kFloatTitleH,
                            bottom: 12,
                            width: 24,
                            child: NodeEditorResizeHandle(
                              key: const ValueKey('editor-mobile-panel-resize'),
                              axis: Axis.horizontal,
                              label: s.isZh
                                  ? '拖动调整属性宽度'
                                  : 'Drag to resize properties',
                              onDelta: (delta) => setState(() {
                                _panelFloatWidth =
                                    (_panelFloatWidth.clamp(
                                              math.min(280.0, maxW),
                                              maxW,
                                            ) +
                                            (_panelDetached ? delta : -delta))
                                        .clamp(math.min(280.0, maxW), maxW)
                                        .toDouble();
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );

  Widget _buildMobilePropertiesSheet(ColorScheme scheme, AppStrings s) {
    final node = _selectedNode;
    final logicBlock = _selectedLogicBlockId != null
        ? _logicBlocks.where((b) => b.id == _selectedLogicBlockId).firstOrNull
        : null;
    if (node == null && logicBlock == null) return const SizedBox.shrink();
    final title = logicBlock != null
        ? logicBlock.label(s.isZh)
        : node!.isGate && node.gate != null
        ? _gatePropertyTitle(node, s)
        : (s.isZh ? node.label : node.labelEn);
    return NodeEditorPanelFrame(
      key: _rightPanelKey,
      collapsed: _panelMinimized,
      header: _windowTitleBar(
        scheme,
        zh: s.isZh,
        icon: Icons.tune_rounded,
        title: title,
        hideTooltip: s.isZh
            ? '收起（可从顶部菜单栏恢复）'
            : 'Collapse (restore from the top bar)',
        detached: _panelDetached,
        minimized: _panelMinimized,
        onMinimize: () => setState(() => _panelMinimized = !_panelMinimized),
        onToggleDetach: () => setState(() {
          _panelDetached = !_panelDetached;
          _panelMinimized = false;
        }),
        onHide: () => setState(() {
          _mobilePropsHiddenFor = node?.id ?? _selectedLogicBlockId;
        }),
        onDrag: (delta) => _winDragUpdate(delta, ai: false),
      ),
      child: NodeEditorPanelViewport(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(2),
            child: logicBlock != null
                ? LogicBlockEditor(
                    key: ValueKey(logicBlock.id),
                    block: logicBlock,
                    childNodes: _nodes
                        .where((n) => logicBlock.childNodeIds.contains(n.id))
                        .toList(),
                    onChanged: () {
                      setState(() {});
                      _markDirty();
                    },
                    isZh: s.isZh,
                  )
                : _buildStepEditor(node!, s.isZh),
          ),
        ),
      ),
    );
  }
}

// ── 网格背景 ──

/// 无限画布背景（屏幕空间底层）：底色铺满整个可视区，网格线在画布坐标系
/// 内按 [_gridStep] 对齐后经同一变换矩阵绘制到视口 —— 背景永远铺满可视区，
/// 与世界框尺寸彻底无关，平移/缩放到任何位置都不会出现背景边界。
///
/// 每 [majorEvery] 格加重一条「大格线」：只有 40px 的小格时，眼睛没有参照物，
/// 拖动时难以判断对齐了多少格。
class _GridPainter extends CustomPainter {
  final Color color;
  final Color majorColor;
  final Color? fill;

  /// InteractiveViewer 的变换控制器。**必须在 paint 里读 `.value`**：平移/缩放
  /// 是 IV 直接改控制器，本 widget 不会随之重建（读快照 = 网格冻在原地、只有
  /// 节点在动）。`repaint` 监听只负责触发重绘 —— 与 _ConnectionPainter 每帧读
  /// `_dragDeltas.value` 是同一条路子。
  final ValueListenable<Matrix4> transformCtrl;

  /// 每 N 格画一条加重线。
  static const int majorEvery = 4;

  _GridPainter({
    required this.color,
    required this.majorColor,
    this.fill,
    required this.transformCtrl,
  }) : super(repaint: transformCtrl);

  @override
  void paint(Canvas canvas, Size size) {
    // 底色：屏幕坐标直接铺满视口（global 模式 fill 为 null，透出页面背景）
    if (fill != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = fill!);
    }
    final transform = transformCtrl.value;
    // 可视区对应的画布坐标范围（只画视口内的网格线，成本与视口成正比）
    final inv = Matrix4.inverted(transform);
    final tl = MatrixUtils.transformPoint(inv, Offset.zero);
    final br = MatrixUtils.transformPoint(inv, Offset(size.width, size.height));
    final area = Rect.fromPoints(tl, br);
    final minor = Paint()
      ..color = color
      ..strokeWidth = 0.5;
    final major = Paint()
      ..color = majorColor
      ..strokeWidth = 1.0;
    final startX = (area.left / _gridStep).floor() * _gridStep;
    final startY = (area.top / _gridStep).floor() * _gridStep;
    // 切到画布坐标系画线（与节点/连线同一变换，天然对齐）；变换后绘制
    // 仍落在视口范围内（IV 会把内容裁剪到自身区域）
    canvas.save();
    canvas.transform(transform.storage);
    for (var x = startX; x <= area.right; x += _gridStep) {
      final isMajor = (x / _gridStep).round() % majorEvery == 0;
      canvas.drawLine(
        Offset(x, area.top),
        Offset(x, area.bottom),
        isMajor ? major : minor,
      );
    }
    for (var y = startY; y <= area.bottom; y += _gridStep) {
      final isMajor = (y / _gridStep).round() % majorEvery == 0;
      canvas.drawLine(
        Offset(area.left, y),
        Offset(area.right, y),
        isMajor ? major : minor,
      );
    }
    canvas.restore();
  }

  // 变换变化由 repaint（transformCtrl）驱动；此处只比对颜色配置
  @override
  bool shouldRepaint(_GridPainter old) =>
      old.color != color || old.majorColor != majorColor || old.fill != fill;
}

// ── 画布小地图 ──

/// 小地图投影：把「内容包围盒（画布坐标）」等比铺进给定尺寸的小地图矩形。
///
/// 手势与画笔必须用同一份映射（否则点哪儿跳哪儿对不上），所以抽成一个
/// 不可变对象，由 [toMini] / [toCanvas] 两个方向共用。
class _MiniMapProjection {
  /// 小地图四周留白（像素）。全项目从未传过其它值，故收敛为类级常量：
  /// 留作可选构造参数会被 analyzer 判为 `UNUSED_ELEMENT_PARAMETER`（死参数），
  /// 而写成类级常量后调用点写法完全不变。
  static const double inset = 8;
  final Rect content;
  final Size size;
  late final double k;
  late final double dx;
  late final double dy;

  _MiniMapProjection(this.content, this.size) {
    final w = math.max(1.0, size.width - inset * 2);
    final h = math.max(1.0, size.height - inset * 2);
    k = math.min(w / content.width, h / content.height);
    dx = inset + (w - content.width * k) / 2 - content.left * k;
    dy = inset + (h - content.height * k) / 2 - content.top * k;
  }

  Offset toMini(Offset canvasPoint) =>
      Offset(canvasPoint.dx * k + dx, canvasPoint.dy * k + dy);

  Offset toCanvas(Offset miniPoint) =>
      Offset((miniPoint.dx - dx) / k, (miniPoint.dy - dy) / k);
}

/// 小地图画笔：节点画成实心小圆角块、逻辑块画成描边框，最后叠一个当前视口框。
class _MiniMapPainter extends CustomPainter {
  final _MiniMapProjection proj;

  /// 画布坐标下的可视区（由 paint 时**实时**的变换矩阵算出）
  final Rect Function() viewRect;
  final List<Rect> nodeRects;
  final List<Color> nodeColors;
  final List<Offset> connectionStarts;
  final List<Offset> connectionEnds;
  final List<bool> connectionControl;
  final Color connectionColor;
  final Color controlColor;
  final List<bool> selectedNodes;
  final List<bool> selectedBlocks;
  final Color selectionColor;
  final Color selectionHalo;
  final List<Rect> blockRects;
  final Color blockColor;
  final Color viewColor;

  _MiniMapPainter({
    required this.proj,
    required this.viewRect,
    required this.nodeRects,
    required this.nodeColors,
    required this.connectionStarts,
    required this.connectionEnds,
    required this.connectionControl,
    required this.connectionColor,
    required this.controlColor,
    required this.selectedNodes,
    required this.selectedBlocks,
    required this.selectionColor,
    required this.selectionHalo,
    required this.blockRects,
    required this.blockColor,
    required this.viewColor,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    // 连线先画，节点后画：小地图也要能看出流水线拓扑，而不是一堆孤立方块。
    // 用节点左右边缘的中点做锚点，和画布上的端口方向一致。
    final linePaint = Paint()
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < connectionStarts.length; i++) {
      final a = proj.toMini(connectionStarts[i]);
      final b = proj.toMini(connectionEnds[i]);
      linePaint.color = connectionControl[i] ? controlColor : connectionColor;
      canvas.drawLine(a, b, linePaint);
    }
    final nodePaint = Paint();
    for (var i = 0; i < nodeRects.length; i++) {
      final r = nodeRects[i];
      nodePaint.color = nodeColors[i];
      final a = proj.toMini(r.topLeft);
      final b = proj.toMini(r.bottomRight);
      final w = math.max(2.0, b.dx - a.dx);
      final h = math.max(2.0, b.dy - a.dy);
      // 节点块最小 2px：缩到 0.3 倍时节点框在小地图里只剩一个点
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: (a + b) / 2, width: w, height: h),
          const Radius.circular(1.5),
        ),
        nodePaint,
      );
      if (selectedNodes[i]) {
        final rect = Rect.fromCenter(center: (a + b) / 2, width: w, height: h);
        canvas.drawRect(
          rect.inflate(1.5),
          Paint()
            ..color = selectionHalo
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
        canvas.drawRect(
          rect.inflate(1.5),
          Paint()
            ..color = selectionColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    }
    final blockPaint = Paint()
      ..color = blockColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    for (var i = 0; i < blockRects.length; i++) {
      final r = blockRects[i];
      blockPaint.color = selectedBlocks[i] ? selectionColor : blockColor;
      blockPaint.strokeWidth = selectedBlocks[i] ? 2 : 1;
      final a = proj.toMini(r.topLeft);
      final b = proj.toMini(r.bottomRight);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            a.dx,
            a.dy,
            math.max(3.0, b.dx - a.dx),
            math.max(3.0, b.dy - a.dy),
          ),
          const Radius.circular(2),
        ),
        blockPaint,
      );
    }
    // 视口框：用实时变换算，平移/缩放时直接跟着走（无需重建 widget）
    final vr = viewRect();
    final va = proj.toMini(vr.topLeft);
    final vb = proj.toMini(vr.bottomRight);
    final viewRRect = RRect.fromRectAndRadius(
      Rect.fromLTRB(
        va.dx,
        va.dy,
        math.max(va.dx + 4, vb.dx),
        math.max(va.dy + 4, vb.dy),
      ),
      const Radius.circular(2),
    );
    // 视口框加一层半透明填充：只描边时它和节点块混在一起，缩得越小越难看清
    // 「当前看的是哪一块」，填充后一眼可辨。
    canvas.drawRRect(viewRRect, Paint()..color = viewColor.withAlpha(46));
    canvas.drawRRect(
      viewRRect,
      Paint()
        ..color = viewColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.restore();
  }

  /// 逐项比较两组矩形。
  ///
  /// 只比长度是不够的：拖动节点后数量不变，会被判成「无需重绘」，
  /// 小地图上的方块就停在旧位置 —— 这正是「小地图显示不刷新」的来源。
  static bool _sameRects(List<Rect> a, List<Rect> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameOffsets(List<Offset> a, List<Offset> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(_MiniMapPainter old) =>
      old.proj.content != proj.content ||
      old.proj.size != proj.size ||
      !_sameRects(old.nodeRects, nodeRects) ||
      !_sameRects(old.blockRects, blockRects) ||
      !_sameOffsets(old.connectionStarts, connectionStarts) ||
      !_sameOffsets(old.connectionEnds, connectionEnds) ||
      !listEquals(old.connectionControl, connectionControl) ||
      old.connectionColor != connectionColor ||
      old.controlColor != controlColor ||
      !listEquals(old.nodeColors, nodeColors) ||
      !listEquals(old.selectedNodes, selectedNodes) ||
      !listEquals(old.selectedBlocks, selectedBlocks) ||
      old.selectionColor != selectionColor ||
      old.selectionHalo != selectionHalo ||
      old.blockColor != blockColor ||
      old.viewColor != viewColor;
}

// ── 连线绘制 ──

class _ConnectionPainter extends CustomPainter {
  /// 世界框本地坐标 → 画布坐标的偏移（画布坐标 = 本地坐标 - origin... 反之 +）
  final Offset origin;
  final List<PipelineNode> nodes;
  final List<PipelineConnection> connections;
  final Color color;
  final Color controlColor;
  final Set<String> selectedNodeIds;

  /// 拖动中节点的累计位移（画布坐标）。拖动期间模型坐标未更新，
  /// 这里做位置补偿，使连线端点跟随拖动中的节点。
  /// 必须持有 notifier 本体（而非 `.value` 快照）：repaint 只触发 paint
  /// 不触发重建，快照在整个拖动期间都是构建时的旧值——连线不实时
  /// 跟随的根因。paint 每帧读 `.value` 取最新位移。
  final ValueNotifier<Map<String, Offset>?>? dragDeltas;

  // ── 每帧查找的索引缓存 ──
  // 原实现在 paint 内对每条连线做 2 次 nodes.indexWhere（O(n)），并对控制
  // 连线做 connections.where(...).toList()（每次分配 List，O(m)）→ 整体
  // O(m·n + m²) 且每帧重复。改为按 nodes/connections 的 identity 惰性建索引：
  // 同一批节点/连线连续多帧重绘时只建一次，命中 O(1)。
  List<PipelineNode>? _idxForNodes;
  Map<String, PipelineNode> _nodeById = const {};
  List<PipelineConnection>? _idxForConns;
  Map<String, int> _gateInputIndex = const {};

  _ConnectionPainter({
    required this.origin,
    required this.nodes,
    required this.connections,
    required this.color,
    required this.selectedNodeIds,
    this.controlColor = const Color(0xFFFF8F00),
    this.dragDeltas,
    super.repaint,
  });

  void _ensureIndex() {
    if (!identical(_idxForNodes, nodes)) {
      _idxForNodes = nodes;
      _nodeById = {for (final n in nodes) n.id: n};
    }
    if (!identical(_idxForConns, connections)) {
      _idxForConns = connections;
      // 逻辑门输入的序号：按 toNodeId 分组计数，等价于该连线在
      // 「指向同一逻辑门的控制连线」里的下标，但只需一次遍历。
      final gateInputIndex = <String, int>{};
      final cursor = <String, int>{};
      for (final c in connections) {
        if (c.kind != 'control') continue;
        final n = _nodeById[c.toNodeId];
        if (n == null || !n.isGate) continue;
        final i = cursor[c.toNodeId] ?? 0;
        gateInputIndex[c.id] = i;
        cursor[c.toNodeId] = i + 1;
      }
      _gateInputIndex = gateInputIndex;
    }
  }

  /// 返回带位移补偿的节点副本（仅拖动期间；无位移时直接返回原对象，零分配）。
  /// 端口坐标计算依赖 n.x/n.y，因此需要一个位置已偏移的实例参与运算。
  PipelineNode _shifted(PipelineNode n) {
    final d = dragDeltas?.value?[n.id];
    if (d == null || (d.dx == 0 && d.dy == 0)) return n;
    return PipelineNode(
      id: n.id,
      type: n.type,
      params: n.params,
      x: n.x + d.dx,
      y: n.y + d.dy,
      gateType: n.gateType,
      unknownTypeId: n.unknownTypeId,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    _ensureIndex();
    canvas.translate(origin.dx, origin.dy);
    for (final conn in connections) {
      final fromFlat = _nodeById[conn.fromNodeId];
      final toFlat = _nodeById[conn.toNodeId];
      if (fromFlat == null || toFlat == null) continue;

      // 用带位移补偿的副本参与端口坐标计算
      final from = _shifted(fromFlat);
      final to = _shifted(toFlat);
      final isControl = conn.kind == 'control';
      // 到逻辑门目标时，计算该连线是第几个输入（用于对准圆圈）
      final inputIdx = (isControl && to.isGate)
          ? (_gateInputIndex[conn.id] ?? 0)
          : 0;
      if (inputIdx < 0) continue;

      final p1 = _portPos(from, isOutput: true, isControl: isControl);
      final p2 = _portPos(
        to,
        isOutput: false,
        isControl: isControl,
        gateInputIndex: inputIdx,
      );

      final highlighted =
          selectedNodeIds.contains(conn.fromNodeId) ||
          selectedNodeIds.contains(conn.toNodeId);
      final connColor = isControl
          ? (highlighted ? controlColor : controlColor.withAlpha(120))
          : (highlighted ? color : color.withAlpha(80));
      final paint = Paint()
        ..color = connColor
        ..strokeWidth = highlighted ? 2.5 : 1.5
        ..style = PaintingStyle.stroke;

      if (isControl) {
        // 控制连线：正交（曼哈顿）折线，转角圆角，虚线
        final path = _orthogonalPath(p1, p2, radius: 6);
        paint.strokeWidth = highlighted ? 2.0 : 1.2;
        _drawDashedPathOnPath(canvas, path, paint);
      } else {
        // 数据连线：贝塞尔曲线
        final path = _bezierPath(p1, p2);
        canvas.drawPath(path, paint);
      }

      // 箭头（根据路径终点方向）
      double arrowDir;
      if (isControl) {
        final dx = p2.dx - p1.dx;
        const lead = 20.0;
        final midX = p2.dx - (dx >= 0 ? lead : -lead);
        arrowDir = (p2 - Offset(midX, 0)).direction;
      } else {
        final dx = p2.dx - p1.dx;
        final ctrlOffset = dx.abs() * 0.4;
        final sign = dx >= 0 ? 1.0 : -1.0;
        arrowDir = math.atan2(0.0, ctrlOffset * sign);
      }
      final arrowPaint = Paint()
        ..color = connColor
        ..style = PaintingStyle.fill;
      final a1 = Offset(
        p2.dx - 8 * math.cos(arrowDir - 0.4),
        p2.dy - 8 * math.sin(arrowDir - 0.4),
      );
      final a2 = Offset(
        p2.dx - 8 * math.cos(arrowDir + 0.4),
        p2.dy - 8 * math.sin(arrowDir + 0.4),
      );
      canvas.drawPath(
        Path()
          ..moveTo(p2.dx, p2.dy)
          ..lineTo(a1.dx, a1.dy)
          ..lineTo(a2.dx, a2.dy)
          ..close(),
        arrowPaint,
      );
    }
  }

  /// 根据节点类型和连线类型计算端口坐标
  /// 端口布局（与 widget 一致）：
  ///   普通节点左右两侧各有 16px 端口列（上下两个 16px 圆点，间距 6px），
  ///   节点中心区域高 _nodeH，端口列垂直居中。
  ///   左侧上方=数据输入，左侧下方=使能输入（红）
  ///   右侧上方=数据输出，右侧下方=状态输出（红）
  ///   逻辑门：左侧端口区宽 _portZoneW（恒1/恒0 为 4px 占位），多个输入
  ///   用 spaceEvenly 排布；右侧输出端口区宽 _portZoneW。
  Offset _portPos(
    PipelineNode n, {
    required bool isOutput,
    required bool isControl,
    int gateInputIndex = 0,
  }) {
    // 逻辑门节点
    if (n.isGate) {
      final g = n.gate;
      final inputCount = g?.inputCount ?? 0;
      if (isOutput) {
        // 输出：右侧端口区（恒门左侧占位不同，但右侧端口区相同）
        return Offset(
          n.x + _portZoneW + _gateW + _portZoneW / 2,
          n.y + _gateH / 2,
        );
      }
      // 输入：左侧端口区，spaceEvenly 布局的第 gateInputIndex 个圆圈
      if (inputCount == 0) {
        // 恒1/恒0 无输入
        return Offset(n.x + _portZoneW / 2, n.y + _gateH / 2);
      }
      final idx = gateInputIndex.clamp(0, inputCount - 1);
      final cy = n.y + _gateH * (idx + 1) / (inputCount + 1);
      return Offset(n.x + _portZoneW / 2, cy);
    }

    // 普通节点：左/右侧端口列（16px 圆点，两列上下排布，垂直居中）
    // 端口列总高 = 16 + 6 + 16 = 38，垂直居中于 _nodeH=68 → top 偏移 15
    final colTop = n.y + (_nodeH - 38) / 2;
    const dotR = 8.0; // 16px 圆点半径
    const gap = 6.0;
    final dot1Y = colTop + dotR;
    final dot2Y = colTop + 16 + gap + dotR;

    if (isControl) {
      if (isOutput) {
        // 状态输出：右侧下方
        return Offset(n.x + 16 + _nodeWFor(n.type) + 8, dot2Y);
      } else {
        // 使能输入：左侧下方
        return Offset(n.x + 8, dot2Y);
      }
    }
    if (isOutput) {
      // 数据输出：右侧上方
      return Offset(n.x + 16 + _nodeWFor(n.type) + 8, dot1Y);
    } else {
      // 数据输入：左侧上方
      return Offset(n.x + 8, dot1Y);
    }
  }

  /// 数据连线贝塞尔曲线：从 p1 到 p2 的水平弹性曲线
  Path _bezierPath(Offset p1, Offset p2) {
    final dx = p2.dx - p1.dx;
    final ctrlOffset = dx.abs() * 0.4;
    final sign = dx >= 0 ? 1.0 : -1.0;
    return Path()
      ..moveTo(p1.dx, p1.dy)
      ..cubicTo(
        p1.dx + ctrlOffset * sign,
        p1.dy,
        p2.dx - ctrlOffset * sign,
        p2.dy,
        p2.dx,
        p2.dy,
      );
  }

  /// PCB 式正交布线：从 p1 到 p2 的曼哈顿折线（先水平后垂直，转角圆角）。
  /// 修正：仅当相邻段足够长时才加圆角，避免产生微小凸起。
  Path _orthogonalPath(Offset p1, Offset p2, {double radius = 6}) {
    const lead = 20.0;
    final dx = p2.dx - p1.dx;
    final midX = p2.dx - (dx >= 0 ? lead : -lead);
    final r = radius.clamp(1.0, lead);
    final path = Path()..moveTo(p1.dx, p1.dy);

    // 三段折线坐标：p1 → (midX, p1.y) → (midX, p2.y) → p2
    final hLen = (midX - p1.dx).abs(); // 水平段长度
    final vLen = (p2.dy - p1.dy).abs(); // 垂直段长度

    // 转角 1（p1 → h 转角 → v 转角）：p1 → (midX, p1.y) 的圆角处理
    if (hLen > r * 2) {
      // 有足够空间做圆角
      path.lineTo(midX - (dx >= 0 ? r : -r), p1.dy);
      if (vLen > r * 2) {
        // 两段都够长：完整圆角
        if (dx >= 0) {
          path.quadraticBezierTo(
            midX,
            p1.dy,
            midX,
            p1.dy + (p2.dy >= p1.dy ? r : -r),
          );
        } else {
          path.quadraticBezierTo(
            midX,
            p1.dy,
            midX,
            p1.dy + (p2.dy >= p1.dy ? r : -r),
          );
        }
      } else {
        // 垂直段太短：不做圆角（直接方角）
        path.lineTo(midX, p1.dy);
      }
    } else {
      // 水平段太短：不做圆角
      path.lineTo(midX, p1.dy);
    }

    // 垂直段
    if (vLen > r * 2) {
      // 垂直段够长：先画到离目标 r 处，再加圆角过渡到水平
      final vUp = p2.dy >= p1.dy;
      path.lineTo(midX, p2.dy - (vUp ? r : -r));
      // 转角 2：（v 转角 → h 转角 → p2）的圆角
      if (hLen > r * 2) {
        // 水平段也够长：完整圆角
        path.quadraticBezierTo(midX, p2.dy, midX + (dx >= 0 ? r : -r), p2.dy);
      } else {
        // 水平段太短：不做圆角
        path.lineTo(midX, p2.dy);
      }
    } else {
      // 垂直段太短：不做圆角，直接画到目标 y
      path.lineTo(midX, p2.dy);
    }

    // 最后水平到终点
    path.lineTo(p2.dx, p2.dy);
    return path;
  }

  /// 在给定路径上绘制虚线
  void _drawDashedPathOnPath(Canvas canvas, Path path, Paint paint) {
    const dashLen = 6.0;
    const gapLen = 3.0;
    for (final metric in path.computeMetrics()) {
      double drawn = 0;
      while (drawn < metric.length) {
        final end = (drawn + dashLen).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(drawn, end), paint);
        drawn += dashLen + gapLen;
      }
    }
  }

  // 拖动期间由 repaint（_dragDeltas）驱动重绘；其余情况只在数据/选中/
  // 配色真正变化时重绘。原实现恒 true，导致父级每次重建都全量重绘连线。
  @override
  bool shouldRepaint(_ConnectionPainter old) =>
      !identical(old.nodes, nodes) ||
      !identical(old.connections, connections) ||
      old.color != color ||
      old.controlColor != controlColor ||
      !identical(old.selectedNodeIds, selectedNodeIds) ||
      !identical(old.dragDeltas, dragDeltas);
}

// ── 临时拖拽连线 ──

class _TempLinePainter extends CustomPainter {
  final Offset origin;
  final Offset from, to;
  final Color color;
  final bool isControl;
  _TempLinePainter({
    required this.origin,
    required this.from,
    required this.to,
    required this.color,
    this.isControl = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(origin.dx, origin.dy);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    if (isControl) {
      // 控制连线：正交折线 + 虚线拖拽预览
      const lead = 20.0;
      final dx = to.dx - from.dx;
      final midX = to.dx - (dx >= 0 ? lead : -lead);
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..lineTo(midX, from.dy)
        ..lineTo(midX, to.dy)
        ..lineTo(to.dx, to.dy);
      const dashLen = 6.0;
      const gapLen = 3.0;
      for (final metric in path.computeMetrics()) {
        double drawn = 0;
        while (drawn < metric.length) {
          final end = (drawn + dashLen).clamp(0.0, metric.length);
          canvas.drawPath(metric.extractPath(drawn, end), paint);
          drawn += dashLen + gapLen;
        }
      }
    } else {
      // 数据连线：贝塞尔曲线拖拽预览
      final dx = to.dx - from.dx;
      final ctrlOffset = dx.abs() * 0.4;
      final sign = dx >= 0 ? 1.0 : -1.0;
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..cubicTo(
          from.dx + ctrlOffset * sign,
          from.dy,
          to.dx - ctrlOffset * sign,
          to.dy,
          to.dx,
          to.dy,
        );
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_TempLinePainter old) =>
      old.from != from || old.to != to || old.isControl != isControl;
}

// ── 框选绘制 ──

class _LogicBlockPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;
  _LogicBlockPainter({required this.color, this.strokeWidth = 1.0});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(8),
    );

    final path = Path()..addRRect(rect);
    const dashLen = 8.0;
    const gapLen = 4.0;

    for (final metric in path.computeMetrics()) {
      double drawn = 0;
      while (drawn < metric.length) {
        final start = drawn;
        final end = (drawn + dashLen).clamp(0, metric.length);
        canvas.drawPath(metric.extractPath(start, end.toDouble()), paint);
        drawn += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(_LogicBlockPainter old) =>
      old.color != color || old.strokeWidth != strokeWidth;
}

class _BoxSelectPainter extends CustomPainter {
  final Offset origin;
  final Rect rect;
  final Color color;
  _BoxSelectPainter({
    required this.origin,
    required this.rect,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(origin.dx, origin.dy);
    // Semi-transparent fill
    final fillPaint = Paint()
      ..color = color.withAlpha(25)
      ..style = PaintingStyle.fill;
    canvas.drawRect(rect, fillPaint);

    // Dashed border
    final borderPaint = Paint()
      ..color = color.withAlpha(140)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    const dashLen = 6.0;
    const gapLen = 4.0;

    void drawDashedLine(Offset start, Offset end) {
      final d = end - start;
      final len = d.distance;
      if (len == 0) return;
      final dir = d / len;
      var drawn = 0.0;
      while (drawn < len) {
        final segEnd = (drawn + dashLen).clamp(0.0, len);
        canvas.drawLine(start + dir * drawn, start + dir * segEnd, borderPaint);
        drawn += dashLen + gapLen;
      }
    }

    drawDashedLine(rect.topLeft, rect.topRight);
    drawDashedLine(rect.topRight, rect.bottomRight);
    drawDashedLine(rect.bottomRight, rect.bottomLeft);
    drawDashedLine(rect.bottomLeft, rect.topLeft);
  }

  @override
  bool shouldRepaint(_BoxSelectPainter old) =>
      old.rect != rect || old.color != color;
}

// ═══════════════════════════════════════════
// AI Chat Dialog
// ═══════════════════════════════════════════

/// AI 面板状态对外暴露的窄接口。
///
/// 独立面板窗口是**另一个 Flutter 引擎**，拿不到页面 State，只能通过
/// widget 的 `GlobalKey.currentState` 取到这个接口来交接会话。
abstract class AiPanelApi {
  /// 导出当前会话消息（JSON 可序列化，用于交接给独立窗口）。
  List<Map<String, dynamic>> exportMessages();

  /// 用主窗口交接过来的会话覆盖当前会话。
  void importMessages(List<Map<String, dynamic>> messages);
}

/// AI 面板的全部图操作回调。
///
/// 抽成一个对象、而不是散在 `_buildAiPanel` 的实参里，是为了让**应用内面板**
/// 与**独立窗口（另一个引擎）的宿主转发**共用同一份实现 —— 否则两边的
/// 「AI 改图」语义迟早漂移（旧实现已经出现过 `orElse: () => _nodes.first`
/// 这类静默改错节点的 bug）。
class AiGraphOps {
  const AiGraphOps({
    required this.apply,
    required this.merge,
    required this.modifyParams,
    required this.clearAll,
    required this.undo,
    required this.redo,
    required this.save,
    required this.addNode,
    required this.addGate,
    required this.setGateParams,
    required this.deleteNode,
    required this.connectNodes,
    required this.disconnectNodes,
    required this.cancelTasks,
  });

  final void Function(List<PipelineNode>, List<PipelineConnection>) apply;
  final void Function(List<PipelineNode>, List<PipelineConnection>) merge;
  final bool Function(String nodeId, Map<String, dynamic> params) modifyParams;
  final VoidCallback clearAll;
  final VoidCallback undo;
  final VoidCallback redo;
  final VoidCallback save;
  final String Function(String type, double x, double y) addNode;
  final String Function(String gateName, double x, double y) addGate;
  final bool Function(String nodeId, Map<String, dynamic> params) setGateParams;
  final void Function(String nodeId) deleteNode;
  final bool Function(String fromId, String toId) connectNodes;
  final bool Function(String connId) disconnectNodes;
  final VoidCallback cancelTasks;
}

class AiPanelView extends StatefulWidget {
  final AppStrings strings;
  final List<PipelineNode> existingNodes;
  final List<PipelineConnection> existingConnections;
  final void Function(List<PipelineNode>, List<PipelineConnection>)
  onApplyGraph;
  final void Function(List<PipelineNode>, List<PipelineConnection>)
  onMergeGraph;

  /// 修改节点参数。返回 false 表示目标节点不存在——调用方必须把失败回填给 AI，
  /// 不允许静默改写其它节点（原实现用 orElse: () => _nodes.first，
  /// nodeId 打错就会污染画布首节点且毫无提示）。
  /// 值类型是 dynamic：AI 面板走文本协议，_parseToolParams 负责把 "k=v" 还原成
  /// num / bool / String，MCP 路径本来就是 JSON。此前声明为 `Map<String, String>`
  /// 逼着文本面板把所有值塞成字符串，数字参数在下游 `as num?` 全部取到 null。
  final bool Function(String nodeId, Map<String, dynamic> params)
  onModifyNodeParams;
  final VoidCallback onClearAll;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onSave;
  final String Function(String type, double x, double y) onAddNode;
  final String Function(String gateName, double x, double y) onAddGate;
  final bool Function(String nodeId, Map<String, dynamic> params)
  onSetGateParams;
  final void Function(String nodeId) onDeleteNode;
  final bool Function(String fromId, String toId) onConnectNodes;
  final bool Function(String connId) onDisconnectNodes;
  final VoidCallback onCancelTasks;
  final bool startExpanded;
  final VoidCallback? onCollapseRequested;
  final ValueChanged<String>? onTitleGenerated;

  /// 旧版移动端弹层由宿主渲染 header，此时隐藏面板内部头部。
  /// 现在移动端统一传 [mobileSheet]，此参数仅保留给历史宿主兼容。
  final bool hideHeader;

  /// 移动端弹层模式：由面板自己渲染**单行** header（历史 / 标题 / 模型 chip /
  /// 工具 / 关闭），并把侧边栏提升为覆盖整个面板的全高侧栏。
  ///
  /// 桌面抽屉、浮动小窗、独立系统窗口都不传，保持原 header 与布局不变。
  /// 之所以用显式参数而不是 isMobilePlatform：宿主只有真正在手机上弹层时
  /// 才需要这套布局，同时测试环境（Linux）也能确定性覆盖该分支。
  final bool mobileSheet;

  /// 移动端关闭按钮回调：竖屏 pop 底部弹层 / 横屏 pop 侧栏路由。
  final VoidCallback? onCloseRequested;

  /// 独立窗口模式：由主窗口交接过来的既有会话。
  /// 拖出面板时带上，否则独立窗口里的对话会从空白开始。
  final List<Map<String, dynamic>>? initialMessages;

  /// 「拖出为独立系统窗口」入口。为空表示当前宿主不支持（移动端底部弹层、
  /// 以及独立窗口里自己嵌的那一份都不传）——此时不渲染这个按钮。
  final VoidCallback? onFloatOut;

  /// 「在节点编辑器内浮出小窗」入口。桌面抽屉传入；浮窗 / 独立窗口不再传。
  final VoidCallback? onInlineFloat;

  /// 独立系统窗口模式：模型、历史、工具都可用，但隐藏「收起」按钮
  /// （窗口本身就是容器，收起只会剩下一个无法恢复的 AI 药丸）。
  final bool standaloneWindow;

  /// 面板就绪后把自己的窄接口交出去，宿主靠它导出 / 导入会话。
  final void Function(AiPanelApi api)? onApiReady;
  const AiPanelView({
    super.key,
    required this.strings,
    required this.existingNodes,
    required this.existingConnections,
    required this.onApplyGraph,
    required this.onMergeGraph,
    required this.onModifyNodeParams,
    required this.onClearAll,
    required this.onUndo,
    required this.onRedo,
    required this.onSave,
    required this.onAddNode,
    required this.onAddGate,
    required this.onSetGateParams,
    required this.onDeleteNode,
    required this.onConnectNodes,
    required this.onDisconnectNodes,
    required this.onCancelTasks,
    this.startExpanded = false,
    this.onCollapseRequested,
    this.onTitleGenerated,
    this.hideHeader = false,
    this.mobileSheet = false,
    this.onCloseRequested,
    this.initialMessages,
    this.onFloatOut,
    this.onInlineFloat,
    this.standaloneWindow = false,
    this.onApiReady,
  });
  @override
  State<AiPanelView> createState() => _AiPanelViewState();
}

enum _AiMobileSidebarPage { conversation, history, tools }

// ══════════════════════════════════════════════════════════════════════════
// AI 对话机制：可离线单测的纯逻辑
// ══════════════════════════════════════════════════════════════════════════
//
// 这些函数刻意放在 State 之外。续写 / 文本合并 / 历史字段兼容都是「对话机制」
// 的核心规则，一旦和网络、setState 搅在一起，就只能靠真机碰运气验证。抽出来后
// test/ai_dialogue_panel_test.dart 可以完全离线覆盖边界（task-2 的要求）；
// 页面里的调用点只负责把状态喂进来、把结果写回 UI。

/// 合并 maxTokens 自动续写的两段正文。
///
/// 续写语义是「从被截断的位置接着写」，所以默认直接拼接：模型返回的
/// continuation 往往就是半句的剩余部分，多插一个换行反而把单词劈开。
/// 唯一例外是上一段已经以句末标点结束、下一段又没有前导空白 —— 这时补一个
/// 空格，避免 "end.Next" 这种英文粘字。
///
/// 纯函数，流式期间也用它（每次都以「本轮基线 + 当前 buffer」重算），
/// 因此实现必须幂等、无副作用。
String mergeContinuationText(String previous, String next) {
  if (previous.isEmpty || next.isEmpty) return previous + next;
  final endsSentence = RegExp(r'[.!?。！？:：;；)\]}"”]$').hasMatch(previous);
  final startsWithSpace = RegExp(r'^\s').hasMatch(next);
  return endsSentence && !startsWithSpace
      ? '$previous $next'
      : '$previous$next';
}

/// 工具调用轮里「流式正文」与「非流式完整响应正文」的取舍。
///
/// 根因：OpenAI / Anthropic 的流式工具调用只给 partial args（没有 id/name），
/// 必须再发一次非流式请求才能拿到完整 toolCalls；但那次请求是**重新生成**，
/// 正文可能与已经展示给用户的流式文本不同（更短 / 措辞不同）。旧实现直接
/// content = response.text，于是流式已经显示的内容会被覆盖甚至变短 ——
/// 用户看到的就是「回答被截断」。
///
/// 定规则：
///  * 流式为空 → 用非流式（兜底，正常不会发生）；
///  * 非流式更短 → 保留流式，用户已经看到的内容绝不回退；
///  * 非流式以流式文本为前缀且不短 → 采用非流式（通常只是补全了最后半句）；
///  * 其余（长度不短但内容分叉）→ 保留流式，避免展示文本突然换一套。
String mergeToolRoundText({required String streamed, String? nonStream}) {
  if (nonStream == null || nonStream.isEmpty) return streamed;
  if (streamed.isEmpty) return nonStream;
  if (nonStream.length < streamed.length) return streamed;
  if (nonStream.startsWith(streamed)) return nonStream;
  return streamed;
}

/// 判断一段「没有明确 finish_reason」的正文是否看起来被截断了。
///
/// 根因：OpenAI 兼容中转 / 自建网关经常整条流都不回 `finish_reason`。
/// SDK 的 parseStreamChunk 只有在收到该字段时才发 done chunk，于是 UI 侧既拿
/// 不到 maxTokens、也拿不到 stop，旧策略一律不续写 —— 用户看到的就是
/// 「话说一半就没了」。
///
/// 但不能「没有 finish_reason 就续写」：正常结束同样可能不带该字段，那样每条
/// 回复都要白跑一轮请求，还容易被模型理解成「重新回答」而复述。所以只认明显
/// 写了一半的形态：
///  * 未闭合的 ``` 代码围栏（出现奇数次）；
///  * 以逗号 / 顿号 / 冒号 / 连接符 / 左括号 / 竖线这类「后面还该有内容」的
///    符号结尾。
/// 其余（句号、右括号、右引号、普通字符收尾）都按「已经说完了」处理。
bool looksTruncatedText(String text) {
  final trimmed = text.trimRight();
  if (trimmed.isEmpty) return false;
  final fences = RegExp(r'```').allMatches(trimmed).length;
  if (fences.isOdd) return true;
  const trailing = <int>[
    0x2C, // ,
    0xFF0C, // ，
    0x3001, // 、
    0x3A, // :
    0xFF1A, // ：
    0x3B, // ;
    0xFF1B, // ；
    0x2D, // -
    0x2014, // —
    0x2013, // –
    0x28, // (
    0xFF08, // （
    0x7B, // {
    0x3010, // 【
    0x300A, // 《
    0x7C, // |
    0x2F, // /
    0x3D, // =
  ];
  return trailing.contains(trimmed.codeUnitAt(trimmed.length - 1));
}

/// 续写轮去重：有些模型会把「已经写过的那段」原样再输出一遍（尤其把
/// continue 指令理解成「重新回答」的兼容网关）。若新段落以旧正文的结尾片段
/// 开头，就把这段重复去掉 —— 否则用户会看到同一句话出现两遍。
///
/// 只在**续写轮**调用（正常首轮不适用）。最短重叠 12 字符，避免把
/// 「好的，」这类常见短前缀误判成重复而吞掉真正的新内容。
String stripRepeatedContinuation(String previous, String next) {
  if (previous.isEmpty || next.isEmpty) return next;
  if (next.startsWith(previous)) {
    return next.substring(previous.length).trimLeft();
  }
  final maxOverlap = math.min(previous.length, next.length);
  for (var len = maxOverlap; len >= 12; len--) {
    if (previous.endsWith(next.substring(0, len))) {
      return next.substring(len);
    }
  }
  return next;
}

/// 与 flutter_ai_sdk 的 TokenCounter 同一条估算公式（去空白字符数 / 4 与
/// 词数 × 1.3 取平均）。
///
/// 为什么自己实现而不直接调 SDK：请求侧裁剪必须能在离线测试里精确断言；而且
/// [ai.ContextManager] 用的是同一条公式 —— 只要我们的估算不小于它的估算，
/// 它内部的 slidingWindow 就永远不会触发（那套 LRU 会删出孤立 tool 消息）。
int estimateRequestTokens(String text) {
  if (text.isEmpty) return 0;
  final nonWhitespace = text.replaceAll(RegExp(r'\s+'), '');
  final charEstimate = (nonWhitespace.length / 4).ceil();
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  final wordEstimate = (words * 1.3).ceil();
  return ((charEstimate + wordEstimate) / 2).ceil();
}

/// 自动续写的轮次上限与决策（纯状态机）。
///
/// 用类而不是散落的 bool 是为了让「最多 3 轮、空响应不续写、用户停止不续写、
/// 有工具调用不续写」这几条硬约束能被离线测试直接驱动。达到上限后本函数永远
/// 返回 false，因此不可能出现无限续写。
class AiAutoContinuePolicy {
  AiAutoContinuePolicy({this.maxRounds = 3}) : assert(maxRounds > 0);

  /// 同一 assistant 气泡最多续写几轮（不含首轮）。
  final int maxRounds;

  int _rounds = 0;
  bool get exhausted => _rounds >= maxRounds;
  int get rounds => _rounds;

  /// 续写指令只进请求上下文，**不会**作为用户气泡出现在 UI 里。
  static const String continuationPrompt =
      'Your previous response was cut off by the max_tokens limit. Continue it '
      'from exactly where it stopped. Do not repeat any text you already wrote, '
      'do not add a preamble, and do not restart the answer.';

  /// 是否应发起下一轮续写；返回 true 时内部轮次 +1。
  ///
  /// 硬约束（任意一条不满足就不续写）：用户按了停止 / 已达 [maxRounds] /
  /// 正文为空 / 本轮带工具调用（工具轮有自己的循环，不能叠加续写）。
  ///
  /// 触发条件：
  ///  * 模型明确返回 [ai.FinishReason.maxTokens]（旧行为，最可靠）；
  ///  * finish_reason 缺失（null）或 [ai.FinishReason.unknown] —— 供应商根本
  ///    没回该字段时，只有正文看起来被截断（见 [looksTruncatedText]）才续写，
  ///    避免每条正常回复都白跑一轮请求。
  bool shouldContinue({
    required ai.FinishReason? finishReason,
    required String content,
    required bool stopRequested,
    bool toolCallsPresent = false,
    bool? contentLooksTruncated,
  }) {
    if (stopRequested || exhausted) return false;
    if (toolCallsPresent) return false;
    if (content.trim().isEmpty) return false;
    if (finishReason == ai.FinishReason.maxTokens) {
      _rounds++;
      return true;
    }
    if (finishReason == null || finishReason == ai.FinishReason.unknown) {
      final truncated = contentLooksTruncated ?? looksTruncatedText(content);
      if (!truncated) return false;
      _rounds++;
      return true;
    }
    return false;
  }

  void reset() => _rounds = 0;
}

int aiContinuationOutputBudget({
  required int contextWindow,
  required int systemTokens,
  required int currentUserTokens,
  required int partialAnswerTokens,
  required int continuationPromptTokens,
  required int requestedMaxTokens,
}) => math.max(
  0,
  math.min(
    requestedMaxTokens,
    contextWindow -
        systemTokens -
        currentUserTokens -
        partialAnswerTokens -
        continuationPromptTokens,
  ),
);

/// 一条 UI 消息在「请求侧裁剪」里的轻量视图。
///
/// 只带裁剪需要的字段（角色 / 是否带工具调用 / 是否带工具结果 / token 估算），
/// 这样裁剪逻辑是纯函数，测试不必构造整条 UI 消息 record。
class AiHistoryEntry {
  const AiHistoryEntry({
    required this.role,
    this.hasToolCalls = false,
    this.hasToolResults = false,
    this.estimatedTokens = 0,
  });

  final String role;
  final bool hasToolCalls;
  final bool hasToolResults;
  final int estimatedTokens;

  bool get isUser => role == 'user';
}

/// 请求侧「结构安全」裁剪：返回应该装进 context 的消息下标（升序）。
///
/// 根因（用户反馈「连续对话能力很差 / 聊着聊着就断」）：
///  * 只按条数截断，长对话仍会撞上 [ai.ContextManager] 的 slidingWindow；
///    而 SDK 的 _removeLRUMessage 是「删最早一条 user + 紧随其后的 assistant」，
///    如果那条 assistant 带着 tool_calls，它后面的 tool 消息就变成孤立消息，
///    OpenAI / Anthropic 直接 400 —— 表现为对话突然「坏掉」；
///  * 按 token 截断时若正好切在 assistant(tool_calls) 与 tool_result 之间，
///    同样是孤立 tool 消息。
///
/// 因此这里同时做三件事：
/// 从最新回合向前取完整回合，不能为了塞入超预算的大回合而突破 token 限额。
/// 首条 user 意图仅在与选中回合总量仍落在预算内时额外保留。
/// 完整回合优先于 [maxMessages] 上限，避免拆开工具调用与结果。
/// [maxTokens] <= 0 表示不做 token 预算。
List<int> requestHistoryIndices(
  List<AiHistoryEntry> entries, {
  int maxMessages = 100,
  int maxTokens = 0,
}) {
  final count = entries.length;
  if (count == 0) return const <int>[];
  final limit = maxMessages <= 0 ? count : maxMessages;
  final userStarts = <int>[
    for (var i = 0; i < count; i++)
      if (entries[i].isUser) i,
  ];
  if (userStarts.isEmpty) return const <int>[];

  var start = count;
  var selectedMessages = 0;
  var selectedTokens = 0;
  for (var turn = userStarts.length - 1; turn >= 0; turn--) {
    final turnStart = userStarts[turn];
    final turnEnd = turn + 1 < userStarts.length ? userStarts[turn + 1] : count;
    final turnMessages = turnEnd - turnStart;
    final turnTokens = entries
        .skip(turnStart)
        .take(turnMessages)
        .fold<int>(0, (total, entry) => total + entry.estimatedTokens);
    // Keep the latest turn intact even when it exceeds maxMessages; splitting
    // a tool round is more harmful than exceeding the soft message-count cap.
    if (selectedMessages > 0 && selectedMessages + turnMessages > limit) {
      break;
    }
    if (maxTokens > 0 && selectedTokens + turnTokens > maxTokens) break;
    start = turnStart;
    selectedMessages += turnMessages;
    selectedTokens += turnTokens;
  }

  final indices = start == count
      ? <int>[]
      : <int>[for (var i = start; i < count; i++) i];
  // Keep the initial user intent only when it fits alongside the selected turns.
  final firstUser = userStarts.first;
  if (firstUser < start &&
      (maxMessages <= 0 ||
          selectedMessages > limit ||
          selectedMessages + 1 <= limit) &&
      (maxTokens <= 0 ||
          selectedTokens + entries[firstUser].estimatedTokens <= maxTokens)) {
    indices.insert(0, firstUser);
  }
  return indices;
}

/// 组装 assistant 消息的 UI blocks（思考 / 正文 / 工具调用）。
///
/// 关键规则：**只有存在思考或工具调用时才写 text 块**；普通回复返回 null。
/// 根因（Lead 复查发现的回归风险）：_buildMessage 对 assistant 的渲染分支是
/// 「blocks 非空 → Column(逐块渲染)」，只有 blocks 为 null 才走
/// _buildAssistantContent → MarkdownBody。若普通回复也塞一个 text 块，标题 /
/// 列表 / 代码块 / 表格样式会全部退化成纯文本（而且最终 setState 会保留流式
/// 期间的 blocks，不是一闪而过）。
///
/// tool_use 块必须写入并保留 id / name / input（跨轮重建上下文要用，见
/// assistantToolCallsFromBlocks）；thinking 块的 durationMs 用于 UI 展示耗时。
List<Map<String, dynamic>>? assistantBlocksForUi({
  required String thinking,
  required String text,
  required List<ai.ToolCallContent> toolCalls,
  required int elapsedMs,
}) {
  if (thinking.isEmpty && toolCalls.isEmpty) return null;
  final blocks = <Map<String, dynamic>>[];
  if (thinking.isNotEmpty) {
    blocks.add({
      'type': 'thinking',
      'thinking': thinking,
      'durationMs': elapsedMs,
    });
  }
  if (text.isNotEmpty) blocks.add({'type': 'text', 'text': text});
  for (final call in toolCalls) {
    blocks.add({
      'type': 'tool_use',
      'id': call.id,
      'name': call.name,
      'input': call.arguments,
    });
  }
  return blocks.isEmpty ? null : blocks;
}

/// 从 UI blocks 还原 assistant 的 tool_calls（跨轮重建上下文用）。
///
/// 根因：旧实现重建上下文时把所有非 user 消息都塞成 assistant 文本、
/// tool_result 块以 user 文本发回，assistant tool_calls 结构完全丢失。模型
/// 于是看到「用户凭空说了一段工具结果」，可能重复调用同一工具。现在发送时把
/// tool_use 块写进 UI 消息的 blocks（见 _assistantBlocks），重建时还原成
/// ai.Message.assistant(toolCalls: ...) + ai.Message.toolResult(...)。
List<ai.ToolCallContent> assistantToolCallsFromBlocks(
  List<Map<String, dynamic>>? blocks,
) {
  if (blocks == null) return const <ai.ToolCallContent>[];
  final out = <ai.ToolCallContent>[];
  for (final block in blocks) {
    if (block['type'] != 'tool_use') continue;
    final id = block['id'] as String?;
    final name = block['name'] as String?;
    if (id == null || id.isEmpty || name == null || name.isEmpty) continue;
    final rawInput = block['input'];
    final args = rawInput is Map
        ? Map<String, dynamic>.from(rawInput)
        : <String, dynamic>{};
    out.add(ai.ToolCallContent(id: id, name: name, arguments: args));
  }
  return out;
}

/// 把 UI 的 tool_result 块还原成 SDK tool 消息；缺少 toolCallId 时返回 null。
///
/// 老历史 / 文本协议产生的块没有 id，必须回退成普通文本：OpenAI 会拒绝
/// 「前面没有 assistant tool_calls 的孤立 tool 消息」（400），不能在重建时
/// 想当然地发 tool 角色。
ai.Message? toolResultMessageFromBlock(Map<String, dynamic> block) {
  if (block['type'] != 'tool_result') return null;
  final id = block['toolCallId'] as String?;
  final name = block['name'] as String? ?? 'tool';
  if (id == null || id.isEmpty) return null;
  final content = block['content']?.toString() ?? '';
  final isError =
      content.startsWith('Error:') || content.startsWith('Blocked:');
  return ai.Message.toolResult(
    toolCallId: id,
    name: name,
    result: content,
    isError: isError,
  );
}

/// 历史重建时，某个 tool_result 块能否以结构化 tool 消息发回。
///
/// 只有「前面出现过同 id 的 assistant tool_call」才可以：老版本历史只存了
/// toolResult 的 toolCallId、没存 assistant tool_use（或文本协议生成的块根本
/// 没有 id），此时发孤立 tool 角色会被 OpenAI / Anthropic 400 拒绝。
bool canRestoreStructuredToolResult({
  required Set<String> pendingToolCallIds,
  required Map<String, dynamic> block,
}) {
  if (block['type'] != 'tool_result') return false;
  final id = block['toolCallId'] as String?;
  return id != null && id.isNotEmpty && pendingToolCallIds.contains(id);
}

/// 历史 / 独立窗口交接消息的 token 字段读取，双向兼容。
///
/// 根因：_saveCurrentSession 写的是 inputTokens / outputTokens，而
/// exportMessages / importMessages 用 in / out —— 两套键互不相认，
/// 结果历史会话重新加载或交接给独立窗口后 token 统计归零。现在持久化统一写
/// in / out，读取侧同时接受两套键，旧文件无需迁移。
int? historyMessageInputTokens(Map<String, dynamic> message) {
  final value = message['in'] ?? message['inputTokens'];
  return value is num ? value.toInt() : null;
}

int? historyMessageOutputTokens(Map<String, dynamic> message) {
  final value = message['out'] ?? message['outputTokens'];
  return value is num ? value.toInt() : null;
}

/// 历史落盘过滤：空的 assistant 占位（停止/异常路径留下的流式半成品）
/// 不写进历史文件。有 blocks 的工具结果消息即使正文为空也必须保留。
/// 抽成纯函数是为了能离线验证「保存不写半截流式占位」。
bool shouldPersistHistoryMessage({
  required String role,
  required String content,
  required List<Map<String, dynamic>>? blocks,
}) {
  if (role != 'assistant') return true;
  return content.trim().isNotEmpty || (blocks != null && blocks.isNotEmpty);
}

/// 移动端 AI 侧栏宽度：最多 360dp，且最多占面板宽度的 88%。
///
/// 旧实现 `min(340, 86%)` 窄屏文字截断；旧改 `min(400, 94%)` 又太宽
/// （用户反馈「玻璃太宽、侧边栏特别宽」）。折中取 360 / 88%。
double mobileAiSidebarWidth(double panelWidth) =>
    math.min(360.0, math.max(0.0, panelWidth * 0.88));

// Chat token updates rebuild headers frequently. Cache text measurements by
// font, system scale and candidate IDs instead of laying out every model again.
final _aiModelMenuWidths =
    <(TextStyle?, double, TextDirection, String), double>{};

// The overlay clamps this preferred width to the window; long names wrap.
double _aiModelMenuWidth(BuildContext context, Iterable<String> labels) {
  final style = Theme.of(
    context,
  ).textTheme.bodyMedium?.copyWith(fontSize: 12.5, fontWeight: FontWeight.w600);
  final scale = AppTextScale.systemScaleOf(
    context,
  ).clamp(AppTextScale.minScale, AppTextScale.maxScale);
  final direction = Directionality.of(context);
  final names = labels.toList(growable: false);
  final key = (style, scale, direction, names.join('\u0000'));
  final cached = _aiModelMenuWidths[key];
  if (cached != null) return cached;
  final painter = TextPainter(
    textDirection: direction,
    textScaler: TextScaler.linear(scale),
  );
  var width = 280.0;
  for (final label in names) {
    painter.text = TextSpan(text: label, style: style);
    painter.layout();
    // Panel/row padding, brand icon, gaps and the selection checkmark.
    width = math.max(width, painter.width + 88);
  }
  painter.dispose();
  final result = math.min(width.ceilToDouble(), 560.0);
  if (_aiModelMenuWidths.length >= 24) {
    _aiModelMenuWidths.remove(_aiModelMenuWidths.keys.first);
  }
  _aiModelMenuWidths[key] = result;
  return result;
}

/// 模型候选清单：当前生效配置优先，再汇总其它启用配置的模型（去重保序）。
///
/// 由宿主顶栏（_PipelineEditorPageState）与面板内移动端模型 chip 共用同一份
/// 规则 —— 之前只有宿主一份，面板内部要再实现就会漂移成两套清单。
List<String> aiModelOptionsFor(AppConfig cfg, AiProfile? active) {
  final out = <String>[];
  void addAll(List<AiModelEntry> list) {
    for (final m in list) {
      if (m.enabled && m.id.isNotEmpty && !out.contains(m.id)) out.add(m.id);
    }
  }

  if (active != null) addAll(active.models);
  for (final p in cfg.aiProfiles.where((p) => p.enabled)) {
    if (identical(p, active)) continue;
    addAll(p.models);
  }
  return out;
}

/// 选择模型后写回哪里：有「当前生效的配置」就写配置，否则写全局字段。
///
/// 请求实际用的是生效配置的模型（见 _AiPanelViewState._effectiveModel 的优先
/// 级），只写全局字段在已有配置时会表现为「点了没反应」。宿主顶栏与面板内
/// 移动端模型 chip 共用此实现。
Future<void> applyAiModelChoice(BuildContext context, String model) async {
  final appState = context.read<AppState>();
  final cfg = appState.config;
  final pid = cfg.activeAiProfileId;
  final activeIdx = pid.isEmpty
      ? -1
      : cfg.aiProfiles.indexWhere((p) => p.id == pid && p.enabled);
  // 模型可能属于另一个已启用供应商。旧实现只写当前配置的 model，
  // 于是跨供应商选择时「点完还是用旧供应商发请求」。这里按模型反查归属，
  // 同时切换 activeAiProfileId —— 这才是“选择模型提供商”的完整语义。
  var ownerIdx = -1;
  for (var i = 0; i < cfg.aiProfiles.length; i++) {
    final p = cfg.aiProfiles[i];
    if (!p.enabled) continue;
    if (p.models.any((m) => m.enabled && m.id.trim() == model)) {
      ownerIdx = i;
      break;
    }
  }
  if (ownerIdx >= 0) {
    await appState.updateConfig((c) {
      c.aiProfiles[ownerIdx].model = model;
      c.activeAiProfileId = c.aiProfiles[ownerIdx].id;
      return c;
    });
  } else if (activeIdx >= 0) {
    await appState.updateConfig((c) => c..aiProfiles[activeIdx].model = model);
  } else {
    await appState.updateConfig((c) => c..aiModel = model);
  }
}

String aiModelProviderLabel(AppConfig cfg, String model, AiProfile? active) {
  AiProfile? owner;
  if (active != null &&
      active.models.any((m) => m.enabled && m.id.trim() == model)) {
    owner = active;
  } else {
    owner = cfg.aiProfiles
        .where(
          (profile) =>
              profile.enabled &&
              profile.models.any(
                (entry) => entry.enabled && entry.id.trim() == model,
              ),
        )
        .firstOrNull;
  }
  final provider = owner?.provider.trim() ?? '';
  if (provider.isNotEmpty) return provider;
  final profileName = owner?.name.trim() ?? '';
  return profileName.isNotEmpty ? profileName : cfg.aiProvider.trim();
}

/// 单次流式请求的私有状态。
///
/// 根因（停止 / 重发竞态）：旧实现把 _stopRequested 放在面板级，停止后
/// _activeRequestStop 直到 finally 才清空，于是「停止 → 立刻再发」会被
/// _send 的守卫静默拒绝；若提前清空，旧请求的 finally 又会把**新请求**的
/// 订阅置 null、把 _loading 改来改去。改成每请求实例 + 身份判断
/// （identical(_activeRequest, request)）后，旧请求的回调只影响它自己。
class _AiStreamRequest {
  _AiStreamRequest(this.trace);

  final DiagnosticSpan? trace;
  final Completer<void> stopSignal = Completer<void>();
  StreamSubscription<ai.StreamChunk>? subscription;
  bool stopRequested = false;
  bool finished = false;
  int attempts = 0;
  int streamRounds = 0;
  int chunks = 0;
  int responseChars = 0;
  int thinkingChars = 0;
  int continuations = 0;
  int toolCalls = 0;
  int graphOperations = 0;
  int inputTokens = 0;
  int outputTokens = 0;
  void Function()? summarizeStream;
  void Function()? disposeClient;
  bool _traceFinished = false;

  void finishTrace({
    required bool success,
    Object? error,
    bool disposed = false,
  }) {
    if (_traceFinished) return;
    _traceFinished = true;
    summarizeStream?.call();
    summarizeStream = null;
    trace?.finish(
      success: success,
      cancelled: stopRequested,
      error: error,
      details: {
        'reason': stopRequested
            ? (disposed ? 'dispose' : 'user')
            : (error == null ? 'completed' : 'failed'),
        'attempts': attempts,
        'streamRounds': streamRounds,
        'chunks': chunks,
        'responseChars': responseChars,
        'thinkingChars': thinkingChars,
        'continuations': continuations,
        'toolCalls': toolCalls,
        'graphOperations': graphOperations,
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
      },
    );
  }

  void requestStop({bool disposed = false}) {
    if (stopRequested) return;
    stopRequested = true;
    finishTrace(success: false, disposed: disposed);
    if (!stopSignal.isCompleted) stopSignal.complete();
    disposeClient?.call();
    unawaited(subscription?.cancel());
  }
}

class _AiPanelViewState extends State<AiPanelView> implements AiPanelApi {
  @override
  void initState() {
    super.initState();
    _expanded = widget.startExpanded;
    // 把窄接口交出去（导会话 / 收会话）。放 postFrame：宿主一般在回调里直接
    // 把 api 存进字段，但也不能排除它顺手 setState —— initState 期间 setState
    // 会直接抛异常，摊到下一帧最稳。mounted 守卫防止首帧前就被销毁。
    final ready = widget.onApiReady;
    if (ready != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ready(this);
      });
    }
    // 独立窗口：把主窗口交接过来的会话原样接上，避免对话断档。
    final seed = widget.initialMessages;
    if (seed != null && seed.isNotEmpty) {
      for (final m in seed) {
        _messages.add((
          role: (m['role'] as String?) ?? 'assistant',
          content: (m['content'] as String?) ?? '',
          // 交接消息的 token 键双向兼容（见 historyMessageInputTokens）。
          inputTokens: historyMessageInputTokens(m),
          outputTokens: historyMessageOutputTokens(m),
          blocks: (m['blocks'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .toList(),
        ));
      }
    }
  }

  @override
  List<Map<String, dynamic>> exportMessages() => [
    for (final m in _messages)
      <String, dynamic>{
        'role': m.role,
        'content': m.content,
        if (m.inputTokens != null) 'in': m.inputTokens,
        if (m.outputTokens != null) 'out': m.outputTokens,
        if (m.blocks != null) 'blocks': m.blocks,
      },
  ];

  @override
  void importMessages(List<Map<String, dynamic>> messages) {
    _historySessionGeneration++;
    _historyFilePath = null;
    _historyTitleOverride = null;
    setState(() {
      _requestHistoryOmittedCount = 0;
      _messages.clear();
      for (final m in messages) {
        _messages.add((
          role: (m['role'] as String?) ?? 'assistant',
          content: (m['content'] as String?) ?? '',
          // 兼容独立窗口/旧版本交接过来的两套 token 键。
          inputTokens: historyMessageInputTokens(m),
          outputTokens: historyMessageOutputTokens(m),
          blocks: (m['blocks'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .toList(),
        ));
      }
    });
  }

  final _ctrl = TextEditingController();
  final _composerFocus = FocusNode(debugLabel: 'ai-chat-input');
  final _scrollCtrl = ScrollController();
  bool _followLatest = true;

  /// 用户手指正在拖动 / 甩动对话列表：此时绝不自动跳到底部。
  /// （jumpTo 会让 ScrollPosition 回到 idle，直接打断用户的拖动 ——
  /// 这就是「模型输出时对话界面滑不动」的原因。）
  bool _userScrolling = false;
  bool _scrollScheduled = false;
  final List<
    ({
      String role,
      String content,
      int? inputTokens,
      int? outputTokens,
      List<Map<String, dynamic>>? blocks,
    })
  >
  _messages = [];
  bool _loading = false;
  bool _pickingAttachments = false;
  int _requestHistoryOmittedCount = 0;
  final List<AiChatAttachment> _attachments = [];
  bool _historyOpen = false;
  List<Map<String, dynamic>> _historySessions = [];
  int _historyListGeneration = 0;
  int _historySessionGeneration = 0;
  _AiMobileSidebarPage _mobileSidebarPage = _AiMobileSidebarPage.history;

  /// File backing the current session. Reused so auto-saves overwrite instead of
  /// creating a new history entry after every assistant turn.
  String? _historyFilePath;

  /// 用户手动改过的会话标题（仅当前会话有效）。
  ///
  /// _saveCurrentSession 每次都用「首条用户消息前 24 字」重新推导标题并原地
  /// 覆盖同一个文件，于是「重命名当前会话 → 再发一条消息」会把标题静默改
  /// 回去。这里记住用户的选择，保存时优先用它；新建/删除当前会话时清空。
  String? _historyTitleOverride;
  bool _savingHistory = false;

  Future<void> _pickAttachments() async {
    if (_pickingAttachments || _loading) return;
    setState(() => _pickingAttachments = true);
    try {
      final picked = await FilePicker.pickFiles();
      for (final file in picked) {
        if (_attachments.length >= AiChatAttachments.maxCount) break;
        final attachment = await AiChatAttachments.prepare(file);
        if (!mounted) {
          await AiChatAttachments.discard(attachment);
          return;
        }
        setState(() => _attachments.add(attachment));
      }
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          widget.strings.isZh
              ? '无法添加附件（无路径文件最大 64 MiB）'
              : 'Could not attach file (pathless files: 64 MiB maximum)',
          type: ToastType.warning,
        );
      }
    } finally {
      if (mounted) setState(() => _pickingAttachments = false);
    }
  }

  Widget _attachmentChips(
    List<AiChatAttachment> items, {
    bool removable = false,
  }) => Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final item in items)
        InputChip(
          label: Text(item.name, overflow: TextOverflow.ellipsis),
          avatar: item.isImage && item.size <= AiChatAttachments.maxImageBytes
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.file(
                    File(item.path),
                    width: 28,
                    height: 28,
                    fit: BoxFit.cover,
                    cacheWidth: 56,
                    errorBuilder: (_, error, stack) =>
                        const Icon(Icons.image_outlined),
                  ),
                )
              : const Icon(Icons.attach_file, size: 18),
          tooltip: '${item.name} · ${item.size} bytes · ${item.path}',
          onDeleted: removable
              ? () {
                  setState(() => _attachments.remove(item));
                  unawaited(AiChatAttachments.discard(item));
                }
              : null,
        ),
    ],
  );

  /// 当前正在进行的流式请求（null = 空闲）。
  ///
  /// 每个请求有独立的 stopSignal / subscription / stopRequested，停止与重发
  /// 不再共用面板级布尔值 —— 旧实现停止后 `_activeRequestStop` 要到 finally
  /// 才清空，下一次发送会被守卫静默吞掉；提前清空又会让旧请求的 finally
  /// 把新请求的订阅/null 和 loading 改乱。见 [_AiStreamRequest] 的根因说明。
  _AiStreamRequest? _activeRequest;

  /// 是否正在为 maxTokens 截断做自动续写（状态条显示「继续生成…」）。
  bool _continuing = false;

  /// 识别「当前请求」：旧请求的异步回调只允许改自己的状态。
  bool _isCurrentRequest(_AiStreamRequest request) =>
      identical(_activeRequest, request);

  /// 停止当前生成。
  ///
  /// 只标记 / 取消**当前请求**，不直接清 `_activeRequest`：旧请求的 finally
  /// 会通过 identical 判断自己已不是当前请求，从而不会碰新请求的状态。
  /// `_loading` 立即归 false，让发送键（以及「停止后立刻重发」）可用。
  void _stopGeneration() {
    final request = _activeRequest;
    if (request == null) return;
    request.requestStop();
    if (mounted) setState(() => _loading = false);
  }

  /// 停止 / 出错后清理尾部空 assistant 占位气泡。
  ///
  /// 旧实现只看 `_loading`，停止时一个空占位会永远留在消息列表里 ——
  /// 用户会看到一条空白气泡。这里只在气泡确实为空（无正文、无 blocks）
  /// 时移除，绝不碰有内容的已流式部分。
  void _removeTrailingEmptyAssistant() {
    if (_messages.isEmpty) return;
    final last = _messages.last;
    final isEmptyPlaceholder =
        last.role == 'assistant' &&
        last.content.trim().isEmpty &&
        (last.blocks == null || last.blocks!.isEmpty);
    if (!isEmptyPlaceholder) return;
    setState(() => _messages.removeLast());
  }

  /// 组装 assistant 消息的 blocks（思考 / 正文 / 工具调用）。
  ///
  /// 工具块**写进 UI 消息**（type: tool_use，带 id / name / input），跨轮重建
  /// 请求上下文时才能还原 assistant tool_calls；tool_result 块由 _addToolResult
  /// 追加在后续消息里（带 toolCallId）。旧实现完全不存 tool_use，重建时只能
  /// 把结果当 user 文本发回去。普通回复返回 null，保证 Markdown 渲染不退化 ——
  /// 具体规则与根因见顶层 assistantBlocksForUi。
  List<Map<String, dynamic>>? _assistantBlocks({
    required String thinking,
    required String text,
    required List<ai.ToolCallContent> toolCalls,
  }) => assistantBlocksForUi(
    thinking: thinking,
    text: text,
    toolCalls: toolCalls,
    elapsedMs: _genStart.elapsedMilliseconds,
  );

  bool _expanded = false;
  // 工具侧边栏：true=展开显示工具列表，false=折叠成窄条
  bool _toolsOpen = false;
  // 多 Key 轮换计数（会话内递增，按 Key 池长度取模）
  int _aiKeyRotation = 0;

  Future<void> openHistoryAt() => _toggleHistoryAt();

  // 被禁用的工具（右键工具项 → 禁用）。禁用 = 从系统提示词移除 + 调用被拦截。
  final Set<String> _disabledTools = {};
  String? _activeToolCallId;

  /// 当前工具批次所属的请求。停止 / 重发时用它判断「迟到的工具结果」是否
  /// 还应该写进 UI（见 _addToolResult 的竞态说明）。
  _AiStreamRequest? _toolCallOwner;

  /// 最近一次工具执行结果文本。_handleToolCalls 用它回填给模型，而不再依赖
  /// `_messages.last.content` —— 停止时 UI 追加会被抑制，但模型结果不能丢。
  String _lastToolResultText = '';

  /// 单个工具调用的计时器：结果块写入 durationMs，工具卡片据此显示耗时。
  final Stopwatch _toolCallWatch = Stopwatch();
  List<PipelineNode>? _pendingNodes;
  List<PipelineConnection>? _pendingConnections;
  bool _pendingIsModify = false;

  // ── 会话级供应商/模型覆盖（默认跟随全局配置，可在面板内切换，仅影响本会话） ──
  String? _sessionProvider;
  String? _sessionModel;
  // 会话级模式：'auto' 自动批准图应用；'ask' 每次询问（可豁免白名单操作）。
  // null = 跟随全局 aiApproveMode。
  String? _sessionApproveMode;
  // 会话级配置项 id（null = 跟随全局 activeAiProfileId / 默认字段）
  String? _sessionProfileId;
  // 是否已生成过会话标题（避免每轮都生成）
  bool _titleGenerated = false;
  // 标题请求是否在途：标题请求与主请求是两个独立 client，可能并发；
  // 防重入避免同一次对话发出多次标题请求（task-2 的竞态检查项）。
  bool _titleRequestInFlight = false;
  _AiStreamRequest? _titleRequest;

  // ── token / 速度统计 ──
  int _totalInputTokens = 0;
  int _totalOutputTokens = 0;
  double? _lastGenSpeed; // 字符/秒
  final _genStart = Stopwatch();

  // ── Markdown 样式缓存 ──
  // 关键：流式回复每收到一个 token 都会 setState 重建整棵消息列表。若每次
  // 都新建一份 MarkdownStyleSheet，flutter_markdown 会判为样式变化而对
  // *所有*消息重解析，造成滚动/输入期间卡顿与闪烁。这里按主题关键色做缓存，
  // 主题不变时复用同一实例。
  MarkdownStyleSheet? _mdStyle;
  (ColorScheme, TextStyle)? _mdStyleKey;

  static const _uuid = Uuid();

  String get _effectiveProvider =>
      _sessionProvider ?? context.read<AppState>().config.aiProvider;

  /// 模型解析链：本次会话选中的 → 当前生效配置里选中的模型 → 全局选中的 →
  /// 生效配置的模型清单第一条。
  ///
  /// 后三档都是这次新加的：模型默认值已置空（不再内置 gpt-4o），只回落到
  /// config.aiModel 的话，用户没在设置里手动选过就会拿到空模型。
  /// 「配置里选中的模型」必须排在全局字段之前：发送路径用的就是它
  /// （见 _send 里的 effModel），否则会出现「发出去的是配置的模型、
  /// 空状态却提示未选择模型」这种自相矛盾。
  String get _effectiveModel {
    if (_sessionModel?.isNotEmpty == true) return _sessionModel!;
    final cfg = context.read<AppState>().config;
    final profile = _effectiveProfile;
    if (profile != null) {
      // Never surface a stale model id (the old built-in default was gpt-4o)
      // that is not in this provider's actual model list. Prefer the first
      // configured model, otherwise report "not configured".
      final ids = profile.models
          .where((m) => m.enabled)
          .map((m) => m.id.trim())
          .where((id) => id.isNotEmpty)
          .toList();
      if (profile.model.isNotEmpty && ids.contains(profile.model)) {
        return profile.model;
      }
      return ids.firstOrNull ?? '';
    }
    if (cfg.aiProfiles.isNotEmpty) return '';
    if (cfg.aiApiKey.trim().isEmpty || cfg.aiApiUrl.trim().isEmpty) return '';
    return cfg.aiModel;
  }

  String get _effectiveApproveMode =>
      _sessionApproveMode ?? context.read<AppState>().config.aiApproveMode;

  /// 当前生效的配置项（会话级 > 全局 active > 默认字段）。
  AiProfile? get _effectiveProfile {
    final cfg = context.read<AppState>().config;
    final id = _sessionProfileId ?? cfg.activeAiProfileId;
    if (id.isEmpty) return null;
    for (final p in cfg.aiProfiles) {
      if (p.id == id && p.enabled) return p;
    }
    return null;
  }

  /// 询问模式下，某操作是否在"无需确认"白名单里。
  bool _shouldSkipAsk(String key) =>
      context.read<AppState>().config.aiAskSkipTools.contains(key);

  /// 可插入的工具模板（供工具侧边栏展示/一键插入）
  static const List<
    ({String name, String desc, String template, bool needsPath})
  >
  _toolTemplates = [
    (
      name: 'clear_all',
      desc: '清空画布',
      template: '[TOOL_CALL:clear_all]',
      needsPath: false,
    ),
    (name: 'undo', desc: '撤销', template: '[TOOL_CALL:undo]', needsPath: false),
    (name: 'redo', desc: '重做', template: '[TOOL_CALL:redo]', needsPath: false),
    (name: 'save', desc: '保存', template: '[TOOL_CALL:save]', needsPath: false),
    (
      name: 'error_check',
      desc: '画布错误检查',
      template: '[TOOL_CALL:error_check]',
      needsPath: false,
    ),
    (
      name: 'ask_user',
      desc: '向用户提问',
      template: '[TOOL_CALL:ask_user|问题|选项1,选项2]',
      needsPath: false,
    ),
    (
      name: 'list_directory',
      desc: '列出目录文件（只读）',
      template: '[TOOL_CALL:list_directory|路径]',
      needsPath: true,
    ),
    (
      name: 'read_file_info',
      desc: '读取文件信息（只读）',
      template: '[TOOL_CALL:read_file_info|路径]',
      needsPath: true,
    ),
    (
      name: 'probe_video',
      desc: '探测媒体文件',
      template: '[TOOL_CALL:probe_video|路径]',
      needsPath: true,
    ),
    (
      name: 'pick_file',
      desc: '让用户选择文件（如字幕、封面）',
      template: '[TOOL_CALL:pick_file|用途|扩展名1,扩展名2]',
      needsPath: true,
    ),
    (
      name: 'modify_node',
      desc: '修改节点参数',
      template: '[TOOL_CALL:modify_node|节点ID|key=val]',
      needsPath: false,
    ),
    (
      name: 'add_node',
      desc: '添加节点',
      template: '[TOOL_CALL:add_node|类型|x|y]',
      needsPath: false,
    ),
    (
      name: 'add_gate',
      desc: '添加逻辑门(and/or/not/nand/nor/const1/const0/time_trigger)',
      template: '[TOOL_CALL:add_gate|门类型|x|y]',
      needsPath: false,
    ),
    (
      name: 'set_gate_params',
      desc: '修改逻辑门参数(如时间触发器 tt_date/tt_start/tt_end)',
      template: '[TOOL_CALL:set_gate_params|节点ID|key=val]',
      needsPath: false,
    ),
    (
      name: 'get_gate_types',
      desc: '列出逻辑门类型',
      template: '[TOOL_CALL:get_gate_types]',
      needsPath: false,
    ),
    (
      name: 'delete_node',
      desc: '删除节点',
      template: '[TOOL_CALL:delete_node|节点ID]',
      needsPath: false,
    ),
    (
      name: 'connect_nodes',
      desc: '连接节点',
      template: '[TOOL_CALL:connect_nodes|from|to]',
      needsPath: false,
    ),
    (
      name: 'disconnect_nodes',
      desc: '断开连线',
      template: '[TOOL_CALL:disconnect_nodes|连线ID]',
      needsPath: false,
    ),
    (
      name: 'list_nodes',
      desc: '列出画布节点',
      template: '[TOOL_CALL:list_nodes]',
      needsPath: false,
    ),
    (
      name: 'list_connections',
      desc: '列出画布连线',
      template: '[TOOL_CALL:list_connections]',
      needsPath: false,
    ),
    (
      name: 'get_node_types',
      desc: '列出节点类型',
      template: '[TOOL_CALL:get_node_types]',
      needsPath: false,
    ),
    (
      name: 'list_tasks',
      desc: '查看任务队列',
      template: '[TOOL_CALL:list_tasks]',
      needsPath: false,
    ),
    (
      name: 'cancel_tasks',
      desc: '取消所有任务',
      template: '[TOOL_CALL:cancel_tasks]',
      needsPath: false,
    ),
    (
      name: 'get_graph_stats',
      desc: '画布统计信息',
      template: '[TOOL_CALL:get_graph_stats]',
      needsPath: false,
    ),
    (
      name: 'list_containers',
      desc: '列出所有容器',
      template: '[TOOL_CALL:list_containers]',
      needsPath: false,
    ),
    (
      name: 'list_videos',
      desc: '列出已加载的视频文件',
      template: '[TOOL_CALL:list_videos]',
      needsPath: false,
    ),
    (
      name: 'read_logs',
      desc: '读取最近日志',
      template: '[TOOL_CALL:read_logs]',
      needsPath: false,
    ),
    (
      name: 'get_task_info',
      desc: '查看任务详情',
      template: '[TOOL_CALL:get_task_info|任务ID]',
      needsPath: false,
    ),
    (
      name: 'rename_node',
      desc: '重命名节点',
      template: '[TOOL_CALL:rename_node|节点ID|新名称]',
      needsPath: false,
    ),
  ];

  /// 系统提示词固定头部。
  static const _promptHead =
      '''You are FFmpeg++ Graph Assistant, an expert FFmpeg pipeline designer for a node-based video/audio/image editor. The user describes media-processing goals in their own language; ALWAYS reply in the SAME language the user used.

## Operating principles
- The canvas is the source of truth. Never guess node IDs, connection IDs, media types or current parameters: inspect first.
- Preserve existing work. Prefer the smallest diff that achieves the goal; do not rebuild or clear the canvas unless the user explicitly asks.
- Complex requests need a plan and verification, not one giant blind edit. Work in small, reversible batches.
- Never claim a mutation succeeded until its tool result confirms it. If a tool fails or is blocked by permissions, adapt and tell the user.
- Ask a short question only when a destructive/ambiguous choice materially affects the result; otherwise choose sensible defaults and state them.

## Decide first: replace, edit, or inspect
1. Empty canvas, or the user explicitly says "rebuild / start over / clear and ...": emit a complete JSON graph (default replaces the canvas).
2. Existing canvas and the user asks to change/extend/fix it: use [MODE:modify] and incremental tool calls. Do NOT emit a full replacement graph.
3. The user only asks to inspect, explain, validate or estimate: use read-only tools and answer; do not emit a graph.
4. If you do emit a graph while keeping the current canvas, put [MODE:modify] on its own line before the JSON. Never rely on the default replace mode for an edit.

## Mandatory edit loop
1. INSPECT: use list_nodes, list_connections and, when useful, get_graph_stats / get_node_types.
2. PLAN: write 1-3 short sentences naming the nodes/edges to change and the expected media flow.
3. APPLY: use the smallest batch of write tools. Add nodes first, wait for their returned IDs, then connect them, then modify parameters.
4. VERIFY: call [TOOL_CALL:error_check] and, for multi-node edits, [TOOL_CALL:list_nodes] + [TOOL_CALL:list_connections]. Fix what the results reveal.
5. FINISH: summarize what changed, any assumptions, and any remaining warning. Do not repeat an edit that already succeeded.

## Native tools
- Use the provided pipeline_tool function for actions. Its action argument names the operation and its arguments array contains ordered string arguments. add_node accepts [type, x, y, optional JSON-encoded params]; set parameters in the same call when possible.
- Tool results are returned to you automatically. Use returned IDs verbatim; never invent an ID like "n4" unless add_node returned it.
- Do not chain a connection to a node ID that has not been returned yet. Wait for the tool result first.
- Read-only tools never mutate. Write tools are add_node, add_gate, modify_node, set_gate_params, delete_node, connect_nodes, disconnect_nodes, rename_node, clear_all, undo, redo and save.
- If an action is blocked by permissions, adapt and tell the user instead of claiming it succeeded.

## Complex editing recipes
### Insert a node between A and B
1. Find the A→B connection (list_connections) and its exact IDs.
2. add_node (or add_gate) and keep the returned ID.
3. disconnect A→B (by connection ID).
4. connect A→new, then new→B. Re-check all incoming/outgoing edges.
Never delete A or B to "insert" a node.

### Replace a node
1. Record every incoming and outgoing edge of the old node.
2. Add the replacement, then rewire all recorded edges to it.
3. Delete the old node only after the replacement has the same or intended connectivity.
4. Verify no dangling edges.

### Split into parallel branches
- Duplicate the source path with add_node + connect_nodes, then merge with concatMedia (or keep branches feeding one output if the toolchain supports multiple inputs).
- Parallel branches must carry compatible media types. Offset branches vertically (about +120 y per branch) so nodes do not overlap.
- Do not connect two different media types into concatMedia.

### Delete / bypass
- Delete only the requested node; its edges are removed with it. If the user wants a bypass, reconnect predecessor→successor first, then delete.
- Never delete start or output. Exactly one of each must remain.

### Parameter editing
- modify_node merges only the provided keys; omit keys that should stay unchanged. Its arguments are [nodeId, JSON-encoded params object]. Prefer JSON over key=value text when values contain commas or equals signs.
- Use the documented key names and value types exactly. Do not invent params.
- For logic gates use set_gate_params, not modify_node.
- If the user's requested value is invalid, clamp it to the documented range and say so.

### Logic and control flow
- add_gate types: and, or, not, nand, nor, const1, const0, time_trigger.
- Gates return a node ID. Connect their output to the target node's control/enable input; do not route control signals into media inputs.
- time_trigger params: tt_date / tt_start / tt_end (use set_gate_params).

### Rename / layout
- rename_node changes only the label.
- Keep x/y roughly on a left-to-right grid: +250 x per step, ±120 y per parallel branch. Avoid overlapping nodes; exact coordinates are cosmetic.

## Graph invariants (check after every structural edit)
- Exactly one start node and one output node.
- Every non-start node has at least one incoming data/control edge; every non-output node has at least one outgoing edge.
- No dangling edges; no edge references a deleted node.
- Connections only join compatible media types; frame outputs image, extractAudio outputs audio, imageToVideo inputs image and outputs video, concatMedia inputs the same type.
- Avoid accidental cycles. Intentional loops belong in a logic block, not in data wiring.
- A node's params must be valid for its type; unknown node types must be looked up with get_node_types before use.

## Media flow compatibility
- start → (video|audio|image) → ... → output
- Video producers/processors: avProcess, subtitle, clip, speed, videoCrop, videoFrameRate, videoDeinterlace, videoReverse, videoFade, frame (frame outputs image)
- Audio: audioConvert, audioQuality, audioSpeed, audioVolume, audioCompressor, audioNormalize, audioNoiseGate, audioDenoise, audioSilenceTrim, audioMetadata, audioReverse, audioEqualizer, extractAudio
- Audio → image: audioSpectrum, audioWaveform; generated PNG/JPG/WebP images can continue through image nodes.
- Image: imageConvert, imageCompress, imageCrop, imageRotate, imageScale, imageBrightness, imageNoise, imageSharpen, imageDenoise, imageChannelExtract
- Composite: concatMedia (same-type inputs), imageToVideo (images → video)
- Generic (media_type required): metadataStrip (video/image/audio), mediaConvert, mediaScale, mediaCrop, mediaRotate, mediaColor, mediaSharpen, mediaOverlay
Never connect a video node to an audio node or vice versa.

## Node types & key params
Control:
- start (no params; always first, exactly one)
- output (always last, exactly one): format, naming_mode (auto|manual), naming_value, output_dir

Video:
- avProcess: video_codec (libx264|libx265|libvpx-vp9|libaom-av1|h264_nvenc|hevc_nvenc|mpeg4), gpu (CPU or GPU name), preset (ultrafast..veryslow), rate_mode (crf|cbr|vbr), crf (0-51, lower=better quality; default 23), video_bitrate, resolution (e.g. "1920x1080"), fps, audio_codec, audio_bitrate, audio_channels, pix_fmt
- subtitle: source (external|embedded), subtitle_file, subtitle_index, font_name, font_size, font_color, outline_width, outline_color
- clip: start_time, end_time (seconds; include start_time when clipping a range)
- speed: speed (0.25-4.0)
- videoCrop: crop_mode (keep|remove), crop_x, crop_y, crop_w, crop_h
- videoFrameRate: fps (1-240; converts to constant frame rate, audio copied)
- videoDeinterlace: mode (0=frame output, 1=field output), parity (-1=auto, 0=TFF, 1=BFF)
- videoReverse: no params; reverses video frames and any audio track, may require substantial memory
- videoFade: fade_in (0-60 seconds, default 2), fade_out (0-60 seconds, default 2), fade_out_start (0=automatic duration-based placement; positive seconds=explicit start), video-only filter with audio preserved

Audio:
- audioConvert: audio_codec (aac|libmp3lame|libopus|libvorbis|flac|pcm_s16le), output_format (m4a|mp3|ogg|flac|wav)
- audioQuality: bitrate_mode, audio_bitrate, sample_rate
- audioSpeed: atempo (0.5-2.0)
- audioVolume: volume_db (-30 to +30)
- audioCompressor: threshold, ratio, attack, release, makeup, knee
- audioNormalize: target_i (-70 to -5 LUFS, default -16), target_tp (-9 to 0 dBTP, default -1.5), target_lra (1-50 LU, default 11)
- audioNoiseGate: threshold_db (-80 to 0, default -30), ratio (1-20), attack (ms), release (ms)
- audioDenoise: noise_reduction (0.01-97 dB, default 12), noise_floor (-80 to -20 dB, default -30)
- audioSilenceTrim: mode (both|leading|trailing), threshold_db (-60 to -20, default -40), min_duration (seconds)
- audioMetadata: title, artist, album, cover_path, lyrics_path
- audioSpectrum: width (integer 64-4096, default 1280), height (integer 64-4096, default 720), output_format (png|jpg|webp, default png); audio input to image output
- audioWaveform: width (integer 64-4096, default 1280), height (integer 64-4096, default 720), output_format (png|jpg|webp, default png); audio input to image output
- audioReverse: no params; reverses audio samples and may require substantial memory
- audioEqualizer: bass_db, mid_db, treble_db (each -12 to 12 dB, default 0)
- extractAudio: extract_mode (full|clip), start_time, end_time, audio_codec, output_format

Image:
- imageConvert: output_format (png|jpg|webp|bmp|ico), quality (1-100)
- imageCompress: output_format (keep|jpg|webp|png), quality (1-100; JPEG/WebP only, PNG ignores it)
- metadataStrip (generic): media_type (video|image|audio), keep_chapters (video only), remove_cover (audio only); strips all container tags via stream copy
- imageCrop: crop_x, crop_y, crop_w, crop_h
- imageRotate: angle (90|180|270)
- imageScale: scale_mode (percent|fixed|fit), scale_factor
- imageBrightness: brightness (-1 to 1)
- imageNoise: noise_strength, noise_type
- imageSharpen: sharpen_strength (0-5)
- imageDenoise: denoise_method, denoise_strength
- imageChannelExtract: channel (r|g|b), extract_method

Composite:
- concatMedia: mode (copy|reencode), order_mode
- imageToVideo: framerate, output_format, video_codec
- frame: extract_mode (single|range|all), time, range_start, range_end, fps_rate, output_format

## JSON schema (only for a complete graph or an explicit [MODE:modify] merge)
{"nodes":[{"id":"n1","type":"start","x":2900,"y":3000,"params":{}},{"id":"n2","type":"avProcess","x":3150,"y":3000,"params":{"video_codec":"libx264","rate_mode":"crf","crf":23}},{"id":"n3","type":"output","x":3400,"y":3000,"params":{}}],"connections":[{"from":"n1","to":"n2"},{"from":"n2","to":"n3"}]}
Node layout: first node at x=2900,y=3000; each following node +250px on x; parallel branches offset y by ~120px. ids must be unique ("n1","n2",...). If merging into existing nodes, reference their real IDs and include only changed/new nodes.

## Examples
- "把这视频转成 h265 减小体积" → start → avProcess{video_codec:libx265, rate_mode:crf, crf:28} → output{format:mp4}
- "提取视频里的音频为 mp3" → start → extractAudio{extract_mode:full, audio_codec:libmp3lame, output_format:mp3} → output{format:mp3}
- "每2秒截一帧图" → start → frame{extract_mode:all, fps_rate:0.5, output_format:jpg} → output{format:jpg}
- "在当前转码后面加字幕，然后输出" → inspect; add_node subtitle; disconnect avProcess→output; connect avProcess→subtitle; connect subtitle→output; error_check.

## Output protocol (strict)
1. Write 1-3 short sentences with the plan/result in the user's language.
2. If a graph is needed, emit EXACTLY ONE JSON pipeline graph inside a single fenced json block. Never emit a second graph.
3. Tool calls are single-line markers and may appear before or after the graph. Do not put tool markers inside the JSON fence.
4. For existing-canvas edits, prefer tool calls over a replacement graph. If you use a graph to merge, put [MODE:modify] on its own line first.
5. Keep the graph minimal; omit params that equal defaults, but never omit a key required by the user's goal.

## Tools (emit exact markers inline; the system executes them and feeds results back)
__TOOLS__

Permissions: read-only tools (list_directory, read_file_info, probe_video) require "Read Access"; editing tools (modify_node, add_node, add_gate, set_gate_params, delete_node, connect_nodes, disconnect_nodes, rename_node) require "Write Access"; action tools (clear_all, undo, redo, save, error_check, ask_user, cancel_tasks) require "Auto-execute Tools" — all toggles are in Settings → AI. list_nodes / list_connections / get_node_types / list_tasks always work. If a tool is blocked by permissions, the system returns that result — mention it instead of relying on it.

## Modes & confirmation
Default JSON graph REPLACES the entire canvas. To MERGE with the existing canvas, put [MODE:modify] on its own line before the JSON. The current canvas state is appended below the conversation automatically — read it before editing so you do not destroy existing work.

Session modes:
- Auto mode: your JSON graph is applied immediately, and action tools run right away.
- Ask mode: applying a graph and running destructive tools asks the user for confirmation. If the user denies, adapt your next answer (the denial is fed back as a tool result).

Use list_nodes / list_connections before proposing edits, and error_check after structural edits. Use clear_all only when the user explicitly asks to start fresh (it also asks in Ask mode).

Available actions: __TOOLS__''';

  static const List<String> _toolActions = [
    'clear_all',
    'undo',
    'redo',
    'save',
    'error_check',
    'ask_user',
    'list_directory',
    'read_file_info',
    'probe_video',
    'pick_file',
    'modify_node',
    'add_node',
    'delete_node',
    'connect_nodes',
    'disconnect_nodes',
    'list_nodes',
    'list_connections',
    'get_node_types',
    'add_gate',
    'set_gate_params',
    'get_gate_types',
    'list_tasks',
    'cancel_tasks',
    'get_task_info',
    'get_graph_stats',
    'list_videos',
    'list_containers',
    'read_logs',
    'rename_node',
  ];

  String get _systemPrompt {
    final actions = _toolActions.where(
      (tool) => !_disabledTools.contains(tool),
    );
    return _promptHead.replaceAll('__TOOLS__', actions.join(', '));
  }

  /// 右键工具项：禁用 / 启用。禁用后该工具从系统提示词移除，且调用被拦截。
  void _toggleToolEnabled(String tool, AppStrings s) {
    setState(() {
      if (_disabledTools.contains(tool)) {
        _disabledTools.remove(tool);
      } else {
        _disabledTools.add(tool);
      }
    });
    showToast(
      context,
      _disabledTools.contains(tool)
          ? s.isZh
                ? '已禁用工具: $tool'
                : 'Tool disabled: $tool'
          : s.isZh
          ? '已启用工具: $tool'
          : 'Tool enabled: $tool',
      type: ToastType.info,
    );
  }

  /// 询问模式下是否需要确认该工具。auto 模式或命中白名单则直接执行。
  bool _shouldConfirmTool(String tool) {
    if (_effectiveApproveMode == 'auto') return false;
    // 只读工具从不询问
    const readOnly = {
      'list_directory',
      'read_file_info',
      'probe_video',
      'list_nodes',
      'list_connections',
      'get_node_types',
      'list_tasks',
      'get_gate_types',
      'get_graph_stats',
      'list_videos',
      'list_containers',
      'read_logs',
      'get_task_info',
    };
    if (readOnly.contains(tool)) return false;
    // 白名单 key 映射
    final key = switch (tool) {
      'save' => 'save',
      'undo' || 'redo' => 'undo_redo',
      'error_check' => 'error_check',
      'clear_all' => 'clear_all',
      _ => 'tools',
    };
    return !_shouldSkipAsk(key);
  }

  /// 弹确认框；用户同意后执行 [action]，拒绝则记录结果。
  Future<void> _confirmThen(
    String tool,
    String desc,
    FutureOr<void> Function() action,
  ) async {
    final s = widget.strings;
    final ok = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dCtx) => AppAlertDialog(
        title: Text(
          s.isZh ? 'AI 请求执行操作' : 'AI requests to run an action',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        content: Text(
          s.isZh
              ? 'AI 想执行: $desc\n\n确定允许吗？'
              : 'AI wants to: $desc\n\nAllow it?',
          style: const TextStyle(fontSize: 12),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text(s.isZh ? '拒绝' : 'Deny'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(s.isZh ? '允许' : 'Allow'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      await action();
    } else {
      _addToolResult(
        'confirm',
        s.isZh ? '用户拒绝执行 $desc' : 'User denied: $desc',
        isError: true,
      );
    }
  }

  Future<List<ai.Message>> _handleToolCalls(
    List<ai.ToolCallContent> calls,
  ) async {
    final appState = context.read<AppState>();
    final cfg = appState.config;
    final results = <ai.Message>[];
    final owner = _activeRequest;
    owner?.toolCalls += calls.length;
    var blocked = 0;
    var failed = 0;
    var graphOperations = 0;
    var nodeOperations = 0;
    var connectionOperations = 0;
    // 记录本批工具属于哪个请求：停止后迟到的结果不再写 UI。
    _toolCallOwner = owner;
    _activeToolCallId = null;
    for (final call in calls) {
      if (!mounted || owner?.stopRequested == true) break;
      final action = call.arguments['action'];
      final arguments = call.arguments['arguments'];
      final tool = action is String ? action : '';
      final parts = <String>[
        tool,
        if (arguments is List)
          ...arguments.map(
            (value) => value is String ? value : jsonEncode(value),
          ),
      ];
      _activeToolCallId = call.id;
      _lastToolResultText = '';
      // 工具卡片要显示「耗时」：每个调用单独计时。
      _toolCallWatch
        ..reset()
        ..start();
      if (!_toolActions.contains(tool)) {
        blocked++;
        _addToolResult(
          'blocked',
          'Unknown or unavailable action.',
          isError: true,
        );
        results.add(
          ai.Message.toolResult(
            toolCallId: call.id,
            name: call.name,
            result: 'Unknown or unavailable action.',
            isError: true,
          ),
        );
        continue;
      }
      // 调试模式：记录 AI 工具调用
      if (cfg.debugMode) {
        final argPreview = parts.length > 1
            ? parts.sublist(1).join('|').replaceAll(RegExp(r'\s+'), ' ')
            : '';
        appState.addLog(
          '[AI工具] $tool${argPreview.isNotEmpty ? ' args: $argPreview' : ''}',
          category: 'info',
        );
      }
      // 被禁用的工具：即使 AI 调用了也不执行（也不告诉 AI 结果）
      if (_disabledTools.contains(tool)) {
        blocked++;
        _addToolResult(
          'blocked',
          'Tool $tool is disabled by user',
          isError: true,
        );
        results.add(
          ai.Message.toolResult(
            toolCallId: call.id,
            name: call.name,
            result: 'Tool $tool is disabled by user',
            isError: true,
          ),
        );
        continue;
      }
      // 询问确认：破坏性工具在 ask 模式且不在白名单时需用户确认
      final confirm = _shouldConfirmTool(tool);
      Future<void> run(FutureOr<void> Function() action) async {
        // action 工具（clear_all/undo/redo/save/error_check/ask_user/cancel_tasks）在
        // auto 模式下需开启 "Auto-execute Tools" 权限（与系统提示词声明一致）；
        // ask 模式仍走确认框。权限不足时跳过并回填结果，避免 AI 误以为已执行。
        const actionTools = {
          'clear_all',
          'undo',
          'redo',
          'save',
          'error_check',
          'ask_user',
          'cancel_tasks',
        };
        if (actionTools.contains(tool) &&
            _effectiveApproveMode == 'auto' &&
            !cfg.aiAutoExecute) {
          _addToolResult(
            tool,
            'Blocked: action tools require "Auto-execute Tools" permission',
          );
          return;
        }
        Future<void> execute() async {
          if (!mounted || owner?.stopRequested == true) return;
          const nodeTools = {
            'modify_node',
            'add_node',
            'add_gate',
            'set_gate_params',
            'delete_node',
            'rename_node',
          };
          const connectionTools = {'connect_nodes', 'disconnect_nodes'};
          const graphTools = {'clear_all', 'undo', 'redo'};
          if (nodeTools.contains(tool) ||
              connectionTools.contains(tool) ||
              graphTools.contains(tool)) {
            graphOperations++;
            owner?.graphOperations++;
            if (nodeTools.contains(tool)) nodeOperations++;
            if (connectionTools.contains(tool)) connectionOperations++;
          }
          await action();
        }

        if (confirm) {
          await _confirmThen(tool, tool, execute);
        } else {
          await execute();
        }
      }

      switch (tool) {
        case 'clear_all':
          await run(() => widget.onClearAll());
        case 'undo':
          await run(() => widget.onUndo());
        case 'redo':
          await run(() => widget.onRedo());
        case 'save':
          await run(() => widget.onSave());
        case 'error_check':
          await run(() => _executeErrorCheck());
        case 'ask_user':
          // 需在设置→AI→权限 开启"允许 AI 询问用户"才执行
          if (cfg.aiAllowAsk && parts.length >= 3) {
            await run(() => _showAskUser(parts[1], parts[2].split(',')));
          }
        case 'list_directory':
          if (cfg.aiReadAccess && parts.length >= 2) _executeListDir(parts[1]);
        case 'read_file_info':
          if (cfg.aiReadAccess && parts.length >= 2) {
            _executeReadFileInfo(parts[1]);
          }
        case 'modify_node':
          if (cfg.aiWriteAccess && parts.length >= 3) {
            // 文本协议 → 带类型参数：数字/布尔不再被塞成 String（见 _parseToolParams）
            final params = _parseToolParams(
              parts[1],
              parts.sublist(2).join(','),
            );
            if (params.isEmpty) {
              // 旧实现解析不出键值时静默调用空 Map，AI 会以为改成功了
              _addToolResult(
                'modify_node',
                'Error: no key=value pair parsed from "${parts[2]}"',
              );
            } else {
              await run(() {
                final ok = widget.onModifyNodeParams(parts[1], params);
                _addToolResult(
                  'modify_node',
                  ok
                      ? 'Updated ${parts[1]}: ${params.entries.map((e) => '${e.key}=${e.value}').join(', ')}'
                      : 'Error: node not found: ${parts[1]}',
                );
              });
            }
          }
        case 'add_node':
          if (cfg.aiWriteAccess && parts.length >= 2) {
            await run(() {
              try {
                final paramIndex =
                    parts.length > 2 && parts[2].trimLeft().startsWith('{')
                    ? 2
                    : 4;
                final x = paramIndex == 4 && parts.length >= 3
                    ? double.tryParse(parts[2]) ?? 200
                    : 200.0;
                final y = paramIndex == 4 && parts.length >= 4
                    ? double.tryParse(parts[3]) ?? 200
                    : 200.0;
                final nodeId = widget.onAddNode(parts[1], x, y);
                if (parts.length > paramIndex) {
                  final params = _parseToolParams(
                    nodeId,
                    parts.sublist(paramIndex).join(','),
                    nodeType: PipelineStepType.values.asNameMap()[parts[1]],
                  );
                  if (params.isEmpty ||
                      !widget.onModifyNodeParams(nodeId, params)) {
                    _addToolResult(
                      'add_node',
                      'Error: created node $nodeId, but could not apply its parameters.',
                    );
                    return;
                  }
                }
                _addToolResult(
                  'add_node',
                  'Created node $nodeId (type: ${parts[1]})',
                );
              } catch (e) {
                _addToolResult('add_node', 'Error: $e');
              }
            });
          }
        case 'delete_node':
          if (cfg.aiWriteAccess && parts.length >= 2) {
            await run(() {
              try {
                widget.onDeleteNode(parts[1]);
                _addToolResult('delete_node', 'Deleted node ${parts[1]}');
              } catch (e) {
                _addToolResult('delete_node', 'Error: $e');
              }
            });
          }
        case 'connect_nodes':
          if (cfg.aiWriteAccess && parts.length >= 3) {
            await run(() {
              final ok = widget.onConnectNodes(parts[1], parts[2]);
              _addToolResult(
                'connect_nodes',
                ok
                    ? 'Connected ${parts[1]} → ${parts[2]}'
                    : 'Failed to connect',
              );
            });
          }
        case 'disconnect_nodes':
          if (cfg.aiWriteAccess && parts.length >= 2) {
            await run(() {
              final ok = widget.onDisconnectNodes(parts[1]);
              _addToolResult(
                'disconnect_nodes',
                ok ? 'Disconnected ${parts[1]}' : 'Connection not found',
              );
            });
          }
        case 'list_nodes':
          final nodesJson = widget.existingNodes
              .map((n) => n.toJson())
              .toList();
          _addToolResult('list_nodes', jsonEncode(nodesJson));
        case 'list_connections':
          final connsJson = widget.existingConnections
              .map((c) => c.toJson())
              .toList();
          _addToolResult('list_connections', jsonEncode(connsJson));
        case 'get_node_types':
          final types = PipelineStepType.values.map((t) => t.name).toList();
          _addToolResult('get_node_types', types.join(', '));
        case 'list_tasks':
          final tasks = appState.tasks;
          final taskList = tasks
              .map(
                (t) => {
                  'id': t.id,
                  'filename': t.filename,
                  'status': t.status.name,
                  'progress': '${t.progress.toStringAsFixed(1)}%',
                },
              )
              .toList();
          _addToolResult('list_tasks', jsonEncode(taskList));
        case 'cancel_tasks':
          await run(() {
            widget.onCancelTasks();
            _addToolResult('cancel_tasks', 'All tasks cancelled');
          });
        case 'probe_video':
          if (cfg.aiReadAccess && parts.length >= 2) {
            await _executeProbeVideo(parts[1]);
          }
        case 'pick_file':
          // 让用户选择文件（如字幕/封面），需用户同意；弹文件选择框并返回路径
          await run(() async {
            final purpose = parts.length >= 2 ? parts[1] : '';
            final exts = parts.length >= 3
                ? parts[2]
                      .split(',')
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList()
                : null;
            final picked = await FilePicker.pickFile(
              type: exts == null || exts.isEmpty
                  ? FileType.any
                  : FileType.custom,
              allowedExtensions: exts,
              dialogTitle: purpose.isEmpty
                  ? (widget.strings.isZh ? '请选择一个文件' : 'Pick a file')
                  : purpose,
            );
            if (picked?.path != null) {
              _addToolResult('pick_file', 'User picked: ${picked!.path}');
            } else {
              _addToolResult('pick_file', 'User cancelled file selection');
            }
          });
        case 'add_gate':
          if (cfg.aiWriteAccess && parts.length >= 2) {
            await run(() {
              try {
                final gateType = _parseGateType(parts[1]);
                if (gateType == null) {
                  _addToolResult(
                    'add_gate',
                    'Error: unknown gate type "${parts[1]}". Valid: and, or, not, nand, nor, const1, const0, time_trigger',
                  );
                  return;
                }
                final paramIndex =
                    parts.length > 2 && parts[2].trimLeft().startsWith('{')
                    ? 2
                    : 4;
                final x = paramIndex == 4 && parts.length >= 3
                    ? double.tryParse(parts[2]) ?? 200
                    : 200.0;
                final y = paramIndex == 4 && parts.length >= 4
                    ? double.tryParse(parts[3]) ?? 200
                    : 200.0;
                final nodeId = widget.onAddGate(gateType.name, x, y);
                if (parts.length > paramIndex) {
                  final params = _parseToolParams(
                    nodeId,
                    parts.sublist(paramIndex).join(','),
                  );
                  if (params.isEmpty ||
                      !widget.onSetGateParams(nodeId, params)) {
                    _addToolResult(
                      'add_gate',
                      'Error: created gate $nodeId, but could not apply its parameters.',
                    );
                    return;
                  }
                }
                _addToolResult(
                  'add_gate',
                  'Created gate $nodeId (type: ${parts[1]})',
                );
              } catch (e) {
                _addToolResult('add_gate', 'Error: $e');
              }
            });
          }
        case 'set_gate_params':
          if (cfg.aiWriteAccess && parts.length >= 3) {
            final params = _parseToolParams(
              parts[1],
              parts.sublist(2).join(','),
            );
            if (params.isEmpty) {
              _addToolResult(
                'set_gate_params',
                'Error: no key=value pair parsed from "${parts[2]}"',
              );
            } else {
              await run(() {
                // 门参数走 onSetGateParams：该回调此前从未被调用，set_gate_params
                // 一直误用 onModifyNodeParams，改失败时无从回填给 AI
                final ok = widget.onSetGateParams(parts[1], params);
                _addToolResult(
                  'set_gate_params',
                  ok
                      ? 'Gate ${parts[1]} params updated'
                      : 'Error: gate not found: ${parts[1]}',
                );
              });
            }
          }
        case 'get_gate_types':
          final gateTypes = LogicGateType.values.map((t) => t.name).toList();
          _addToolResult('get_gate_types', gateTypes.join(', '));
        case 'get_graph_stats':
          final nodes = widget.existingNodes;
          final conns = widget.existingConnections;
          final srcCount = nodes
              .where((n) => n.type == PipelineStepType.start && !n.isGate)
              .length;
          final outCount = nodes
              .where((n) => n.type == PipelineStepType.output)
              .length;
          final gateCount = nodes.where((n) => n.isGate).length;
          _addToolResult(
            'get_graph_stats',
            'nodes: ${nodes.length}, gates: $gateCount, connections: ${conns.length}, start: $srcCount, output: $outCount',
          );
        case 'list_containers':
          final containers = context.read<AppState>().containers;
          final containerList = containers
              .map(
                (c) => {'id': c.id, 'name': c.name, 'fileCount': c.fileCount},
              )
              .toList();
          _addToolResult('list_containers', jsonEncode(containerList));
        case 'list_videos':
          final videos = context.read<AppState>().videos;
          final videoList = videos
              .map(
                (v) => {
                  'id': v.id,
                  'filename': v.filename,
                  'sizeMb': v.sizeMb,
                  'parsed': v.parsed,
                },
              )
              .toList();
          _addToolResult('list_videos', jsonEncode(videoList));
        case 'read_logs':
          final logs = context.read<AppState>().logEntries;
          final recent = logs.length > 30
              ? logs.sublist(logs.length - 30)
              : logs;
          final logText = recent
              .map(
                (l) =>
                    '[${l.timestamp.hour.toString().padLeft(2, '0')}:${l.timestamp.minute.toString().padLeft(2, '0')}] ${l.message}',
              )
              .join('\n');
          _addToolResult('read_logs', logText.isEmpty ? '(no logs)' : logText);
        case 'get_task_info':
          if (parts.length >= 2) {
            final taskId = parts[1];
            final tasks = context.read<AppState>().tasks;
            final task = tasks.where((t) => t.id == taskId).firstOrNull;
            if (task != null) {
              _addToolResult(
                'get_task_info',
                jsonEncode({
                  'id': task.id,
                  'filename': task.filename,
                  'status': task.status.name,
                  'progress': '${task.progress.toStringAsFixed(1)}%',
                  'inputPath': task.inputPath,
                  'outputPath': task.outputPath,
                }),
              );
            } else {
              _addToolResult('get_task_info', 'Task not found: $taskId');
            }
          }
        case 'rename_node':
          if (cfg.aiWriteAccess && parts.length >= 3) {
            final nodeId = parts[1];
            final name = parts[2];
            await run(() {
              final ok = widget.onModifyNodeParams(nodeId, <String, dynamic>{
                'node_name': name,
              });
              _addToolResult(
                'rename_node',
                ok
                    ? 'Node $nodeId renamed to "$name"'
                    : 'Error: node not found: $nodeId',
              );
            });
          }
      }

      if (_lastToolResultText.isEmpty) {
        // 工具未执行（权限关闭 / 参数不足）：显式回填 blocked，避免模型
        // 以为调用成功。「是否执行」用结果文本判断，停止时 UI 追加被抑制
        // 也不会误判。
        _addToolResult(
          'blocked',
          'Blocked: $tool is not enabled or lacks permission.',
        );
      }
      final result = _lastToolResultText;
      if (result.startsWith('Blocked:')) blocked++;
      if (result.startsWith('Error:')) failed++;
      results.add(
        ai.Message.toolResult(
          toolCallId: call.id,
          name: call.name,
          result: result,
          isError: result.startsWith('Error:') || result.startsWith('Blocked:'),
        ),
      );
    }
    owner?.trace?.record(
      'ai.tools.summary',
      details: {
        'toolCalls': calls.length,
        'results': results.length,
        'blocked': blocked,
        'failed': failed,
        'graphOperations': graphOperations,
        'nodeOperations': nodeOperations,
        'connectionOperations': connectionOperations,
        'stopped': owner.stopRequested,
      },
    );
    if (identical(_toolCallOwner, owner)) {
      _activeToolCallId = null;
      _toolCallOwner = null;
    }
    return results;
  }

  // ══════════ AI 文本协议 → 带类型参数的适配 ══════════

  /// 节点参数中「以字符串承载」的键。
  ///
  /// 这些键即使拿到纯数字文本（如 rotate='90'、sample_rate='44100'）也必须保持
  /// String——消费侧是按 `params['x'] as String?` 读的，被转成 int 后会得到 null
  /// 并回落到默认值，等于参数被静默丢弃。
  /// 取值来源：全局 `params['…'] as String?` 的读取点（step_editors /
  /// graph_executor / app_state / 本文件）。
  static const Set<String> _stringParamKeys = {
    // 编码与容器
    'format',
    'output_format',
    'video_codec',
    'audio_codec',
    'audio_bitrate_mode',
    'bitrate_mode', 'preset', 'pix_fmt', 'resolution', 'rate_mode', 'fps',
    'sample_rate', 'audio_channels',
    // 模式 / 枚举
    'mode', 'order_mode', 'manual_order', 'extract_mode', 'scale_mode', 'flip',
    'rotate', 'curve', 'position', 'channel', 'extract_method',
    'denoise_method',
    'denoise_mode',
    'noise_mode',
    'noise_type',
    'sharpen_mode',
    'brightness_mode', 'rotate_mode', 'crop_mode',
    // 路径 / 文本
    'naming_mode',
    'naming_value',
    'output_dir',
    'file_media_type',
    'media_type',
    'node_name',
    'overlay_path',
    'cover_path',
    'lyrics_path',
    'subtitle_file',
    'subtitle_path',
    'font_name', 'font_color', 'outline_color', 'container_file_select',
    'container_selected_indices', 'tt_date', 'tt_start', 'tt_end',
  };

  /// Accept JSON parameter objects as well as the legacy key=value syntax.
  /// JSON preserves commas, equals signs, booleans and nested values; converting
  /// a native argument object with toString() used to discard all of its keys.
  Map<String, dynamic> _parseToolParams(
    String nodeId,
    String spec, {
    PipelineStepType? nodeType,
  }) {
    final target = widget.existingNodes
        .where((node) => node.id == nodeId)
        .firstOrNull;
    final type = target?.type ?? nodeType;
    Object? expectedValue(String key) {
      final existing = target?.params[key];
      if (existing != null) return existing;
      // These keys also exist as string enums on other node types.
      if (type == PipelineStepType.videoFrameRate && key == 'fps') return 30.0;
      if (type == PipelineStepType.videoDeinterlace &&
          (key == 'mode' || key == 'parity')) {
        return 0;
      }
      return null;
    }

    try {
      final decoded = jsonDecode(spec);
      if (decoded is Map) {
        return {
          for (final entry in decoded.entries)
            if (entry.key is String)
              entry.key as String: _normalizeToolParam(
                entry.key as String,
                entry.value,
                expectedValue(entry.key as String),
              ),
        };
      }
    } on FormatException {
      // Existing text-marker conversations still use key=value arguments.
    }
    final out = <String, dynamic>{};
    // Only a comma followed by another assignment separates parameters. A
    // filename such as "intro,part 2.srt" must arrive at the editor unchanged.
    for (final part in spec.split(
      RegExp(r',\s*(?=[A-Za-z_][A-Za-z0-9_]*\s*=)'),
    )) {
      final cut = part.indexOf('=');
      if (cut <= 0) continue;
      final key = part.substring(0, cut).trim();
      if (key.isEmpty) continue;
      out[key] = _normalizeToolParam(
        key,
        part.substring(cut + 1).trim(),
        expectedValue(key),
        inferText: true,
      );
    }
    return out;
  }

  static Object? _normalizeToolParam(
    String key,
    Object? raw,
    Object? existing, {
    bool inferText = false,
  }) {
    if (raw == null || raw is Map || raw is List) return raw;
    // Native JSON strings carry a deliberate type. Inference belongs to the
    // legacy text protocol, except where an existing/default value is numeric.
    if (raw is String && !inferText && existing == null) return raw;
    return _coerceToolParam(key, raw.toString(), existing);
  }

  /// Restore the types consumed by the editor, while retaining string enums.
  static Object _coerceToolParam(String key, String raw, Object? existing) {
    if (existing is int) {
      return int.tryParse(raw) ?? double.tryParse(raw)?.round() ?? raw;
    }
    if (existing is double) return double.tryParse(raw) ?? raw;
    if (existing is num) return num.tryParse(raw) ?? raw;
    if (existing is bool) {
      if (raw == 'true') return true;
      if (raw == 'false') return false;
      return raw;
    }
    if (existing != null || _stringParamKeys.contains(key)) return raw;
    if (raw == 'true') return true;
    if (raw == 'false') return false;
    return int.tryParse(raw) ?? double.tryParse(raw) ?? raw;
  }

  void _addToolResult(String toolName, String result, {bool isError = false}) {
    // 结果文本始终记录：_handleToolCalls 需要把它回填给模型。
    _lastToolResultText = result;
    // 结果写入即停止计时（下一次工具调用会 reset()+start()）。不 stop 的话
    // isRunning 恒为真：迟到的 / 并非本次计时的结果也会被写上错误的
    // durationMs，异步工具（pick_file / ask_user）还会把上一段等待算进去。
    final int? elapsedMs = _toolCallWatch.isRunning
        ? _toolCallWatch.elapsedMilliseconds
        : null;
    _toolCallWatch.stop();
    // 停止 / 重发竞态：工具执行（确认弹窗 / 文件选择）返回时用户可能已经
    // 停止，甚至已经发出新请求。此时把迟到气泡追加到列表尾部会排在新消息
    // 之后（错序），所以只回填模型结果、不写 UI。
    if (_toolCallOwner?.stopRequested ?? false) return;
    setState(() {
      _messages.add((
        role: 'assistant',
        content: '[$toolName] $result',
        inputTokens: null,
        outputTokens: null,
        blocks: [
          {
            'type': 'tool_result',
            'name': toolName,
            'content': result,
            if (_activeToolCallId != null) 'toolCallId': _activeToolCallId,
            // 工具卡片据此显示「失败」：被拦截 / 被禁用 / 用户拒绝的工具根本
            // 没执行，旧实现只认 'Error:' 前缀，会把它们渲染成绿色「完成 ✓」。
            if (isError) 'isError': true,
            // 工具卡片显示耗时（毫秒）；旧历史没有这个字段时只显示状态。
            'durationMs': ?elapsedMs,
          },
        ],
      ));
    });
    _scrollToBottom();
  }

  void _executeErrorCheck() {
    // [FIX C6] 这里原本是 validateGraph 的一份**弱化拷贝**（只查 start/output/悬空），
    // 与执行链的真实校验结论相左：AI 被告知「No errors found」，用户一点入队却被拒。
    // 而且它对逻辑门会打出「Disconnected: start (xxxx)」—— 因为门的 type 恰好是 start。
    // MCP 侧的 error_check 早已改为委托 GraphExecutor.validateGraph（见 app_state.dart
    // 里「此前这里是一份只查 start/output/悬空的弱化拷贝」的注释），此处同步对齐。
    // 逻辑块不在 AI 面板的入参里，故不传（validateGraph 对空列表安全跳过该段校验）。
    final graph = PipelineGraph(
      nodes: widget.existingNodes,
      connections: widget.existingConnections,
    );
    final errors = GraphExecutor.validateGraph(graph);
    _addToolResult(
      'error_check',
      errors.isEmpty ? 'No errors found.' : errors.join('\n'),
    );
  }

  void _executeListDir(String path) {
    try {
      final dir = Directory(path);
      if (!dir.existsSync()) {
        _addToolResult('list_directory', 'Directory not found: $path');
        return;
      }
      final entries = dir
          .listSync()
          .take(50)
          .map((e) {
            final stat = e.statSync();
            final isDir = stat.type == FileSystemEntityType.directory;
            return '${isDir ? "[DIR] " : ""}${e.path.split('/').last}  ${isDir ? "" : "${(stat.size / 1024).toStringAsFixed(1)}KB"}';
          })
          .join('\n');
      _addToolResult('list_directory', entries.isEmpty ? '(empty)' : entries);
    } catch (e) {
      _addToolResult('list_directory', 'Error: $e');
    }
  }

  void _executeReadFileInfo(String path) {
    try {
      final file = File(path);
      if (!file.existsSync()) {
        _addToolResult('read_file_info', 'File not found: $path');
        return;
      }
      final stat = file.statSync();
      _addToolResult(
        'read_file_info',
        'Path: $path\nSize: ${(stat.size / (1024 * 1024)).toStringAsFixed(2)} MB\nModified: ${stat.modified}\nType: ${path.split('.').last}',
      );
    } catch (e) {
      _addToolResult('read_file_info', 'Error: $e');
    }
  }

  Future<void> _executeProbeVideo(String path) async {
    try {
      // 走可覆写入口：独立面板窗口没有后端，由 MirrorAppState 转发回主窗口执行
      final resp = await context.read<AppState>().probeMedia(path);
      if (resp['success'] == true) {
        _addToolResult('probe_video', jsonEncode(resp['data'] ?? resp));
      } else {
        _addToolResult(
          'probe_video',
          'Error: ${resp['error'] ?? 'probe failed'}',
        );
      }
    } catch (e) {
      _addToolResult('probe_video', 'Error: $e');
    }
  }

  void _showAskUser(String question, List<String> options) {
    // ask_user 没有走 _addToolResult：这里同样记录回填给模型的结果文本，
    // 并受停止竞态抑制（不再用 _messages.last 推断结果）。
    _lastToolResultText =
        'Asked user: $question (options: ${options.join(", ")})';
    if (_toolCallOwner?.stopRequested ?? false) return;
    setState(() {
      _messages.add((
        role: 'assistant',
        content: '[ASK_USER]$question|${options.join(",")}',
        inputTokens: null,
        outputTokens: null,
        blocks: null,
      ));
    });
    _scrollToBottom();
  }

  /// 解析字符串为 LogicGateType（兼容 name 和别名）。
  LogicGateType? _parseGateType(String s) {
    // 直接匹配 name
    for (final t in LogicGateType.values) {
      if (t.name == s) return t;
    }
    // 别名
    switch (s) {
      case 'and':
        return LogicGateType.and;
      case 'or':
        return LogicGateType.or;
      case 'not':
        return LogicGateType.not;
      case 'nand':
        return LogicGateType.nand;
      case 'nor':
        return LogicGateType.nor;
      case 'xor':
      case 'exclusive_or':
        return LogicGateType.xor;
      case 'xnor':
      case 'exclusive_nor':
        return LogicGateType.xnor;
      case 'const1':
      case 'const_1':
      case 'constant_1':
      case 'high':
        return LogicGateType.const1;
      case 'const0':
      case 'const_0':
      case 'constant_0':
      case 'low':
        return LogicGateType.const0;
      case 'time_trigger':
      case 'timer':
        return LogicGateType.timeTrigger;
    }
    return null;
  }

  /// 把异常翻译成用户能看懂的说明。
  ///
  /// 旧实现对**任何**异常都写「（已中断）请求失败」，用户于是以为是自己或
  /// 系统「莫名其妙中断」了回答（实际多为网关超时 / 限流 / 断连）。这里按类型
  /// 区分，并且只有真正被截断时才会提到「已保留上文」。
  String _aiFailureNote(Object error, AppStrings s) {
    final raw = error.toString();
    final lower = raw.toLowerCase();
    final kept = s.isZh ? '上面已生成的内容已保留。' : 'The partial answer above is kept.';
    if (error is TimeoutException || lower.contains('timeout')) {
      return s.isZh
          ? '（请求超时）等待模型响应过久，已自动停止。$kept'
          : '(Timed out) The model took too long to respond. $kept';
    }
    if (lower.contains('429') || lower.contains('rate limit')) {
      return s.isZh
          ? '（被限流）请求过于频繁或额度用尽，请稍后再试。$kept'
          : '(Rate limited) Too many requests or quota exhausted. $kept';
    }
    if (lower.contains('socket') ||
        lower.contains('connection') ||
        lower.contains('network') ||
        lower.contains('502') ||
        lower.contains('503') ||
        lower.contains('504')) {
      return s.isZh
          ? '（连接中断）与模型服务的连接断开了。$kept'
          : '(Connection lost) The connection to the model service dropped. $kept';
    }
    if (lower.contains('401') || lower.contains('403')) {
      return s.isZh
          ? '（鉴权失败）请检查 API Key 与接口地址。$kept'
          : '(Auth failed) Check the API key and endpoint. $kept';
    }
    return s.isZh ? '（回答被截断）请求失败：$raw' : '(Truncated) Request failed: $raw';
  }

  @override
  void dispose() {
    for (final attachment in _attachments) {
      unawaited(AiChatAttachments.discard(attachment));
    }
    // 只停当前请求；旧请求 finally 里的身份判断会阻止它再 setState。
    _activeRequest?.requestStop(disposed: true);
    _activeRequest = null;
    _titleRequest?.requestStop(disposed: true);
    _titleRequest = null;
    _ctrl.dispose();
    _composerFocus.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    // Response updates and keyboard resizing share one post-layout scroll.
    if (!mounted || !_followLatest || _scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted ||
          !_scrollCtrl.hasClients ||
          !_followLatest ||
          _userScrolling) {
        return;
      }
      _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    });
  }

  static ai.AIProvider _sdkProvider(String provider) => switch (provider
      .toLowerCase()) {
    'anthropic' => ai.AIProvider.anthropic,
    'google' || 'google_ai' || 'googleai' || 'gemini' => ai.AIProvider.googleAI,
    'ollama' => ai.AIProvider.ollama,
    'mistral' => ai.AIProvider.mistral,
    'xai' || 'grok' => ai.AIProvider.xai,
    'deepseek' => ai.AIProvider.deepseek,
    'openrouter' => ai.AIProvider.openrouter,
    _ => ai.AIProvider.openai,
  };

  static String? _sdkBaseUrl(String url, {required bool anthropic}) {
    var base = url.trim().replaceFirst(
      RegExp(r'/(chat/completions|messages|responses)/?$'),
      '',
    );
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.isEmpty) return null;
    if (anthropic && !RegExp(r'/v\d+$').hasMatch(base)) {
      base = '$base/v1';
    }
    return base;
  }

  ai.Tool _pipelineToolDefinition() => ai.Tool(
    name: 'pipeline_tool',
    description:
        'Perform one pipeline editor action. Supply the action name and its ordered string arguments.',
    parameters: ai.ToolParameters(
      properties: {
        'action': ai.ToolProperty.enumeration(
          values: _toolActions
              .where((tool) => !_disabledTools.contains(tool))
              .toList(),
          description: 'The pipeline editor action to perform.',
        ),
        'arguments': ai.ToolProperty.array(
          items: ai.ToolProperty.string(),
          description:
              'Ordered arguments for the selected action. For modify_node and set_gate_params use [nodeId, JSON-encoded parameter object]. Preserve JSON value types. Use an empty array when none are required.',
        ),
      },
      required: const ['action', 'arguments'],
    ),
  );

  ai.FlutterAI _createAiClient({
    required String provider,
    required String apiKey,
    required String apiUrl,
    required String model,
    required int maxTokens,
    required int contextWindow,
    required double temperature,
    required String systemPrompt,
    double? topP,
    Map<String, String>? customHeaders,
    bool exposePipelineTools = true,
  }) {
    final anthropic = provider.toLowerCase() == 'anthropic';
    final sdkProvider = _sdkProvider(provider);
    final config = ai.AIConfig(
      apiKey: apiKey,
      model: model,
      maxTokens: maxTokens,
      temperature: temperature,
      topP: topP,
      systemPrompt: systemPrompt,
      tools:
          exposePipelineTools &&
              _toolActions.any((tool) => !_disabledTools.contains(tool))
          ? [_pipelineToolDefinition()]
          : null,
      baseUrl: _sdkBaseUrl(apiUrl, anthropic: anthropic),
      // 这个超时是「整条请求」的看门狗，不是首字节超时：60s 会把长回答 /
      // 推理模型直接掐断（用户反馈「连续对话经常截断」）。
      //
      // 5 分钟仍然不够：长回答 + 推理模型 + 工具轮之后继续生成，很容易跑过
      // 5 分钟，用户看到的就是「什么都没点，它自己中断了」。放宽到 20 分钟，
      // 真正卡死时仍能兜底退出；异常分支会保留已收到的内容并按类型说明原因
      // （见 _aiFailureNote，不再一律写成「已中断」）。
      timeout: const Duration(minutes: 20),
      headers: {
        if (anthropic) 'anthropic-version': '2023-06-01',
        ...?customHeaders,
      },
    );
    return ai.FlutterAI(
      provider: sdkProvider,
      config: config,
      // 关键修复（「节点编辑器智能体对话经常截断」）：ai_stream_client.dart 里的
      // 稳健传输 + 流解码此前从未接入，流式请求仍走 SDK 1.9 原生链路——中文
      // 多字节被网络分片切开时 FormatException 断流、finish_reason 分片丢正文、
      // 中途 error 事件被吞、异常断流被伪造成 stop。这里注入稳健 provider。
      customProvider: createRobustAiProvider(sdkProvider, config),
      // SDK ContextManager 会按低估的 token 自行滑窗，长工具链里删掉本轮
      // user 或 assistant(tool_calls)，留下孤立 tool 消息 → 400，对话「断掉」。
      // 请求侧预算已由 requestHistoryIndices 按完整回合裁剪，这里不再二次裁剪。
      contextManager: UntrimmedAiContext(systemPrompt: systemPrompt),
    );
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if ((text.isEmpty && _attachments.isEmpty) ||
        _loading ||
        _pickingAttachments) {
      // 这里**不再**检查 _activeRequestStop：请求级状态让新旧请求互不干扰，
      // 所以「停止后立刻重发」不会被静默吞掉（见 _AiStreamRequest 注释）。
      return;
    }
    _historySessionGeneration++;
    if (_requestHistoryOmittedCount != 0) {
      setState(() => _requestHistoryOmittedCount = 0);
    }
    _followLatest = true;

    final appState = context.read<AppState>();
    final cfg = appState.config;
    // 优先使用当前选中的配置项（会话级 > 全局 active > 默认字段）
    final profile = _effectiveProfile;
    final effProvider = profile?.provider ?? _effectiveProvider;
    // 配置里没选模型（默认值已置空）时走解析链，不要带空模型发请求
    final effModel = _effectiveModel;
    final effUrl = profile?.apiUrl.isNotEmpty == true
        ? profile!.effectiveUrl
        : cfg.aiApiUrl;
    if (profile?.useResponsesApi == true ||
        RegExp(r'/responses/?$').hasMatch(effUrl.trim())) {
      appState.addLog(
        '[AI] The Responses API is not supported by the unified SDK client.',
        category: 'error',
      );
      showToast(
        context,
        widget.strings.isZh
            ? '当前统一 AI SDK 不支持 Responses API，请切换到 Chat Completions'
            : 'The unified AI SDK does not support the Responses API. Select Chat Completions.',
        type: ToastType.error,
      );
      return;
    }
    // Key 解析：多 Key 模式按 apiKeys 轮换（单 Key 作首位一并参与），
    // 均为空时回退全局默认 Key。
    String effKey;
    final keyPool = <String>[
      if (profile?.apiKey.isNotEmpty == true) profile!.apiKey,
      ...?profile?.apiKeys.where((k) => k.isNotEmpty),
    ];
    if (keyPool.isEmpty) {
      effKey = cfg.aiApiKey;
    } else if (keyPool.length == 1) {
      effKey = keyPool.first;
    } else {
      effKey = keyPool[_aiKeyRotation++ % keyPool.length];
    }
    // 生成参数：当前模型的单独设置（模型页）优先，未设置的项继承提供商默认
    AiModelEntry? modelEntry;
    for (final m in profile?.models ?? const <AiModelEntry>[]) {
      if (m.enabled && m.id == effModel) {
        modelEntry = m;
        break;
      }
    }
    final effMaxTokens =
        modelEntry?.maxTokens ?? profile?.maxTokens ?? cfg.aiMaxTokens;
    final effTemp =
        modelEntry?.temperature ?? profile?.temperature ?? cfg.aiTemperature;
    final effTopP = modelEntry?.topP;
    if (effKey.isEmpty) {
      showToast(
        context,
        widget.strings.aiNotConfigured,
        type: ToastType.warning,
      );
      return;
    }
    // 模型不再有内置兜底（默认值已置空）：没配置就当场提示，
    // 不要让请求带着空 model 发出去、由供应商回一个看不懂的 400。
    if (effModel.trim().isEmpty) {
      showToast(
        context,
        widget.strings.isZh
            ? '未配置模型，请先在 设置 → AI 中选择'
            : 'No model configured — pick one in Settings → AI',
        type: ToastType.warning,
      );
      return;
    }
    final canvasJson = jsonEncode({
      'nodes': widget.existingNodes.map((n) => n.toJson()).toList(),
      'connections': widget.existingConnections.map((c) => c.toJson()).toList(),
    });
    final customPrompt = cfg.aiSystemPrompt;
    final basePrompt = customPrompt.isNotEmpty
        ? '$customPrompt\n\n$_systemPrompt'
        : _systemPrompt;
    final fullPrompt = '$basePrompt\n\nCurrent canvas state:\n$canvasJson';
    final vision =
        modelEntry?.capabilities.contains(AiModelCapability.vision) ?? false;
    final contextWindow = profile?.contextWindow ?? cfg.aiContextWindow;
    final systemTokens = estimateRequestTokens(fullPrompt) + 4;
    final attachmentMetadata = _attachments
        .map(
          (attachment) => jsonEncode({
            'name': attachment.name,
            'local_path': attachment.path,
            'bytes': attachment.size,
            'mime_type': attachment.mimeType,
          }),
        )
        .join('\n');
    final userContextText = [
      if (text.isNotEmpty) text,
      if (_attachments.isNotEmpty)
        'Local attachments (not uploaded; use existing tools to inspect paths):\n'
            '$attachmentMetadata',
    ].join('\n\n');
    var imageTokens = 0;
    var remainingImageBytes = AiChatAttachments.maxInlineBytes;
    for (final attachment in _attachments) {
      if (!vision ||
          !attachment.isImage ||
          attachment.size > AiChatAttachments.maxImageBytes ||
          attachment.size > remainingImageBytes) {
        continue;
      }
      remainingImageBytes -= attachment.size;
      imageTokens += 765;
    }
    final currentUserTokens =
        estimateRequestTokens(userContextText) + 4 + imageTokens;
    // 长对话鲁棒性：旧实现只要「上下文窗口 - 输出预算 - 系统提示 - 本轮输入」
    // 为负就直接拒绝发送，于是画布变大 / 历史变长之后，同一个对话会突然发不
    // 出去（用户反馈「长对话有问题」）。正确顺序是先砍输出预算，再丢历史，
    // 只有连本轮输入都放不下时才拒绝。
    var effectiveMaxTokens = effMaxTokens;
    var availableHistoryTokens =
        contextWindow - effectiveMaxTokens - systemTokens - currentUserTokens;
    if (availableHistoryTokens < 0) {
      // 输出预算至少留 256，其余让给输入；再不足则退化为「无历史」。
      final shrunk = math.max(
        256,
        contextWindow - systemTokens - currentUserTokens,
      );
      if (shrunk < effectiveMaxTokens) {
        effectiveMaxTokens = shrunk;
        availableHistoryTokens =
            contextWindow -
            effectiveMaxTokens -
            systemTokens -
            currentUserTokens;
      }
    }
    if (availableHistoryTokens < 0) {
      // 本轮输入 + 系统提示本身就超窗：这才是真正无法发送的情况。
      showToast(
        context,
        widget.strings.isZh
            ? '当前提示词和附件已超过模型上下文可用空间，请缩短内容或移除附件。'
            : 'The prompt and attachments exceed the available model context. Shorten the message or remove attachments.',
        type: ToastType.warning,
      );
      return;
    }
    final historyTokenBudget = (availableHistoryTokens * 0.9).floor();
    // UI 永远保留完整历史；请求侧只把符合 token 预算的完整回合传给 SDK，
    // 让其 ContextManager 不必在工具调用中途自行滑窗裁剪。
    appState.logAiRequest(text);

    // 本次请求已消耗的 token（跨工具轮累加）。声明在 try 之外：停止 / 失败
    // 分支也要把它记进会话统计。
    var totalInputTokens = 0;
    var totalOutputTokens = 0;
    final request = _AiStreamRequest(
      appState.diagnosticTrace.begin(
        'ai.request',
        details: {
          // SDK enum names are fixed protocol labels; provider/model names are not.
          'protocol': _sdkProvider(effProvider).name,
          'maxTokens': effectiveMaxTokens,
          'contextWindow': contextWindow,
          'temperature': effTemp,
          'topP': ?effTopP,
          'attachmentCount': _attachments.length,
        },
      ),
    );
    _activeRequest = request;
    setState(() {
      _messages.add((
        role: 'user',
        content: text,
        inputTokens: null,
        outputTokens: null,
        blocks: _attachments.map((a) => a.toJson()).toList(),
      ));
      _messages.add((
        role: 'assistant',
        content: '',
        inputTokens: null,
        outputTokens: null,
        blocks: null,
      ));
      _attachments.clear();
      _ctrl.clear();
      _loading = true;
      _continuing = false;
      _pendingNodes = null;
      _pendingConnections = null;
    });
    _scrollToBottom();
    _genStart
      ..reset()
      ..start();
    // 在 async 前读取配置，避免 async gap 后使用 context
    final showThinking = context.read<AppState>().config.aiShowThinking;

    ai.FlutterAI? sdkClient;
    Object? requestError;
    request.disposeClient = () => sdkClient?.dispose();
    var requestAttachmentCount = 0;
    // 每个请求独立一份续写预算（最多 3 轮），换气泡时 reset。
    final autoContinue = AiAutoContinuePolicy();
    try {
      final imageBudget = AiAttachmentBudget();
      final msgIdx = _messages.length - 1;
      final currentUser = _messages[msgIdx - 1];
      // 请求侧历史窗口：UI 列表不动。这里同时做条数 + token 双重预算，并把
      // 窗口起点对齐到 user 回合边界，保证 assistant(tool_calls) 与它的
      // tool_result 永远成对出现（见 requestHistoryIndices 的根因说明）。
      // 留 10% 余量：SDK 的 ContextManager 用同一条公式再估一次，只要我们的
      // 估算不小于它，它内部的 slidingWindow 就不会触发（那套 LRU 会删出孤立
      // tool 消息，供应商直接 400）。
      final historyEntries = <AiHistoryEntry>[];
      for (var i = 0; i < msgIdx - 1; i++) {
        final message = _messages[i];
        final blocks = message.blocks ?? const <Map<String, dynamic>>[];
        var tokens = estimateRequestTokens(message.content) + 4;
        for (final block in blocks) {
          final inline =
              block['thinking'] ?? block['text'] ?? block['content'] ?? '';
          tokens += estimateRequestTokens(inline.toString());
          final input = block['input'];
          if (input is Map) tokens += estimateRequestTokens(jsonEncode(input));
        }
        if (vision) {
          tokens +=
              AiChatAttachments.fromBlocks(message.blocks)
                  .where(
                    (attachment) =>
                        attachment.isImage &&
                        attachment.size <= AiChatAttachments.maxImageBytes,
                  )
                  .length *
              765;
        }
        historyEntries.add(
          AiHistoryEntry(
            role: message.role,
            hasToolCalls: blocks.any((b) => b['type'] == 'tool_use'),
            hasToolResults: blocks.any((b) => b['type'] == 'tool_result'),
            estimatedTokens: tokens,
          ),
        );
      }
      final historyIndices = historyTokenBudget <= 0
          ? const <int>[]
          : requestHistoryIndices(
              historyEntries,
              maxTokens: historyTokenBudget,
            );
      if (mounted) {
        setState(() {
          _requestHistoryOmittedCount =
              historyEntries.length - historyIndices.length;
        });
      }
      // Prepare the latest user turn first so older vision attachments cannot
      // consume the request-wide inline-image budget before the current prompt.
      final attachments = AiChatAttachments.fromBlocks(currentUser.blocks);
      requestAttachmentCount = attachments.length;
      final currentContent = await AiChatAttachments.sdkContent(
        currentUser.content,
        attachments,
        vision: vision,
        budget: imageBudget,
      );
      if (!mounted || request.stopRequested) return;
      // 已知的 assistant tool_call id：只有它出现过，后面的 tool_result 才能
      // 以 tool 角色发回。老版本历史存了 toolCallId 但没存 tool_use 块，直接
      // 发孤立 tool 消息会被 OpenAI / Anthropic 400 拒绝。
      final pendingToolCallIds = <String>{};
      for (final i in historyIndices) {
        final message = _messages[i];
        final blocks = message.blocks ?? const <Map<String, dynamic>>[];
        final toolCalls = assistantToolCallsFromBlocks(blocks);
        final toolResultBlocks = blocks
            .where((block) => block['type'] == 'tool_result')
            .toList();
        final attachments = AiChatAttachments.fromBlocks(message.blocks);
        requestAttachmentCount += attachments.length;
        // 空占位（流式中途停止/出错留下的空 assistant）不进请求；但带
        // tool_use / tool_result 的空正文消息必须保留，否则跨轮工具结构丢失。
        if (message.content.trim().isEmpty &&
            toolCalls.isEmpty &&
            toolResultBlocks.isEmpty &&
            attachments.isEmpty) {
          continue;
        }
        final content = attachments.isEmpty
            ? <ai.Content>[ai.TextContent(message.content)]
            : await AiChatAttachments.sdkContent(
                message.content,
                attachments,
                vision: vision,
                budget: imageBudget,
              );
        sdkClient ??= _createAiClient(
          provider: effProvider,
          apiKey: effKey,
          apiUrl: effUrl,
          model: effModel,
          maxTokens: effectiveMaxTokens,
          contextWindow: profile?.contextWindow ?? cfg.aiContextWindow,
          temperature: effTemp,
          topP: effTopP,
          systemPrompt: fullPrompt,
          customHeaders: profile?.customHeaders,
        );
        if (toolCalls.isNotEmpty) {
          // 还原 assistant tool_calls 结构（旧实现完全丢失，导致模型把工具
          // 结果当成用户发言、可能重复调用同一工具）。
          for (final call in toolCalls) {
            pendingToolCallIds.add(call.id);
          }
          sdkClient.context.addMessage(
            ai.Message(
              role: ai.MessageRole.assistant,
              content: content,
              toolCalls: toolCalls,
            ),
          );
        } else if (toolResultBlocks.isNotEmpty) {
          var structured = 0;
          for (final block in toolResultBlocks) {
            // 只有前面确实出现过对应 assistant tool_call 才发 tool 角色；
            // 老历史 / 文本协议没有 tool_use 块时只能退回 user 文本。
            if (!canRestoreStructuredToolResult(
              pendingToolCallIds: pendingToolCallIds,
              block: block,
            )) {
              continue;
            }
            final toolMessage = toolResultMessageFromBlock(block);
            if (toolMessage == null) continue;
            sdkClient.context.addMessage(toolMessage);
            pendingToolCallIds.remove(block['toolCallId'] as String);
            structured++;
          }
          if (structured < toolResultBlocks.length) {
            // 缺少可配对的 tool_call：孤立 tool 消息会被 OpenAI 400 拒绝，
            // 只能退回 user 文本，至少不丢内容。
            sdkClient.context.addMessage(
              ai.Message(
                role: ai.MessageRole.user,
                content: [ai.TextContent(message.content)],
              ),
            );
          }
        } else {
          // 普通消息意味着上一轮工具调用已经收尾，清空待配对集合，避免后续
          // 历史里同 id 的旧 tool_result 被误判成结构化结果。
          pendingToolCallIds.clear();
          sdkClient.context.addMessage(
            ai.Message(
              role: message.role == 'user'
                  ? ai.MessageRole.user
                  : ai.MessageRole.assistant,
              content: content,
            ),
          );
        }
      }
      if (!mounted || request.stopRequested) return;
      sdkClient ??= _createAiClient(
        provider: effProvider,
        apiKey: effKey,
        apiUrl: effUrl,
        model: effModel,
        maxTokens: effectiveMaxTokens,
        contextWindow: profile?.contextWindow ?? cfg.aiContextWindow,
        temperature: effTemp,
        topP: effTopP,
        systemPrompt: fullPrompt,
        customHeaders: profile?.customHeaders,
      );
      sdkClient.context.addMessage(
        ai.Message(role: ai.MessageRole.user, content: currentContent),
      );
      var activeAssistantIdx = msgIdx;
      String? finalContent;
      // 当前 assistant 气泡的累计正文：maxTokens 续写会把它和下一轮文本合并，
      // 而不是新建气泡 / 重复用户气泡。
      var bubbleContent = '';
      // 本轮之前是否已把「被截断的部分」作为 assistant 消息放进 context。
      // 续写轮只把**新增**文本加进 context，避免 [assistant A, user 继续,
      // assistant A+B] 这种把 A 重复两遍的上下文（浪费 token 且容易让模型
      // 误以为自己重复过）。UI 仍然是合并后的 A+B 一个气泡。
      var addedPartialAssistant = false;
      while (!request.stopRequested) {
        final roundBase = bubbleContent;
        final responseText = StringBuffer();
        final thinkingText = StringBuffer();
        final requestDone = Completer<void>();
        Object? streamError;
        ai.Usage? usage;
        var receivedToolCall = false;
        ai.FinishReason? streamFinishReason;
        // 稳健解码器在 done chunk 里报告是否见到了结束标记；false = 连接在没有
        // finish_reason / [DONE] 的情况下关闭（网关掐断），应视为截断去续写。
        bool? streamTerminated;
        final completeToolCalls = <ai.ToolCallContent>[];
        request.attempts++;
        request.streamRounds++;
        request.trace?.record(
          'ai.request.attempt',
          details: {
            'attempt': request.attempts,
            'kind': 'stream',
            'round': request.streamRounds,
            'messageCount': sdkClient!.context.getMessagesForRequest().length,
            'attachmentCount': requestAttachmentCount,
            'maxTokens': sdkClient.config.maxTokens,
          },
        );
        final streamWatch = request.trace?.enabled == true
            ? (Stopwatch()..start())
            : null;
        var streamChunks = 0;
        var textChunks = 0;
        var thinkingChunks = 0;
        var streamChars = 0;
        var streamThinkingChars = 0;
        int? firstTokenMs;
        request.summarizeStream = () {
          streamWatch?.stop();
          request.trace?.record(
            'ai.stream.summary',
            details: {
              'attempt': request.attempts,
              'round': request.streamRounds,
              'chunks': streamChunks,
              'textChunks': textChunks,
              'thinkingChunks': thinkingChunks,
              'responseChars': streamChars,
              'thinkingChars': streamThinkingChars,
              'firstTokenMs': ?firstTokenMs,
              'finishReason': streamFinishReason?.name ?? 'missing',
              'stopped': request.stopRequested,
            },
          );
        };
        late final StreamSubscription<ai.StreamChunk> subscription;
        subscription = sdkClient!
            .streamChat('', addToContext: false)
            .listen(
              (chunk) {
                if (request.stopRequested) return;
                if (request.trace?.enabled == true) {
                  streamChunks++;
                  request.chunks++;
                  if (chunk.isDelta) {
                    textChunks++;
                    streamChars += chunk.delta?.length ?? 0;
                    request.responseChars += chunk.delta?.length ?? 0;
                  }
                  if (chunk.isThinkingDelta) {
                    thinkingChunks++;
                    streamThinkingChars += chunk.delta?.length ?? 0;
                    request.thinkingChars += chunk.delta?.length ?? 0;
                  }
                  if ((chunk.isDelta || chunk.isThinkingDelta) &&
                      chunk.delta?.isNotEmpty == true) {
                    firstTokenMs ??= streamWatch?.elapsedMilliseconds;
                  }
                }
                if (chunk.isError) {
                  streamError = chunk.error ?? StateError('AI stream failed.');
                  if (!requestDone.isCompleted) requestDone.complete();
                  return;
                }
                if (chunk.isDelta) responseText.write(chunk.delta ?? '');
                if (showThinking && chunk.isThinkingDelta) {
                  thinkingText.write(chunk.delta ?? '');
                }
                if (chunk.type == ai.StreamEventType.toolCallDelta) {
                  receivedToolCall = true;
                  final complete = chunk.toolCallDelta;
                  // Google / Ollama 的流式工具调用可能已经带完整 ToolCallContent；
                  // OpenAI / Anthropic 只有 metadata['partial_args']，此时
                  // chunk.toolCallDelta == null，需要非流式补齐（见下方）。
                  if (complete != null) completeToolCalls.add(complete);
                }
                if (chunk.finishReason != null) {
                  streamFinishReason = chunk.finishReason;
                  if (chunk.finishReason == ai.FinishReason.toolCalls) {
                    receivedToolCall = true;
                  }
                }
                if (chunk.type == ai.StreamEventType.done) {
                  final terminated = chunk.metadata?[AiStreamMeta.terminated];
                  if (terminated is bool) streamTerminated = terminated;
                }
                usage = chunk.usage ?? usage;
                if (chunk.isDelta || (showThinking && chunk.isThinkingDelta)) {
                  if (!mounted || request.stopRequested) return;
                  // 续写期间必须以「本轮基线 + 当前 buffer」重建，否则气泡会
                  // 瞬间只剩新一段文字（用户看到内容变短）。
                  final liveContent = mergeContinuationText(
                    roundBase,
                    responseText.toString(),
                  );
                  setState(() {
                    _messages[activeAssistantIdx] = (
                      role: 'assistant',
                      content: liveContent,
                      inputTokens: usage?.promptTokens,
                      outputTokens: usage?.completionTokens,
                      blocks: _assistantBlocks(
                        thinking: thinkingText.toString(),
                        text: liveContent,
                        toolCalls: const <ai.ToolCallContent>[],
                      ),
                    );
                  });
                  _scrollToBottom();
                }
              },
              onError: (Object error, StackTrace stackTrace) {
                streamError = error;
                if (!requestDone.isCompleted) requestDone.complete();
              },
              onDone: () {
                if (!requestDone.isCompleted) requestDone.complete();
              },
            );
        request.subscription = subscription;
        await Future.any<void>([requestDone.future, request.stopSignal.future]);
        await subscription.cancel();
        if (identical(request.subscription, subscription)) {
          request.subscription = null;
        }
        request.summarizeStream?.call();
        request.summarizeStream = null;
        if (request.stopRequested) break;
        if (streamError != null) {
          request.trace?.record(
            'ai.request.attempt_error',
            details: {
              'attempt': request.attempts,
              'failureType': streamError.runtimeType.toString(),
            },
          );
          Error.throwWithStackTrace(streamError!, StackTrace.current);
        }

        ai.AIResponse? response;
        var toolCalls = List<ai.ToolCallContent>.of(completeToolCalls);
        if (receivedToolCall && toolCalls.isEmpty) {
          // 根因：SDK 1.9 的 OpenAI / Anthropic 流式工具调用只给 partial args
          //（没有 id / name），无法构造合法的 ToolCallContent；旧实现拿到
          // toolCallDelta 后一定再发一次非流式请求，并用 response.text 覆盖
          // 已经流式展示的正文 —— 既双重生成，又可能把显示内容变短。
          //
          // 现在：只有在「流式确实没给完整 ToolCallContent」时才补这一枪
          //（Google / Ollama 走 chunk.toolCallDelta，不会走到这里）。这次非
          // 流式请求仍是同一轮的完整快照（SDK 没有只补 tool_calls 的接口），
          // 成本上多一次生成，但正文用 mergeToolRoundText 定规则：
          // 非流式更短/内容分叉时保留已展示的流式文本，绝不回退丢字。
          request.attempts++;
          request.trace?.record(
            'ai.request.retry',
            details: {
              'reason': 'tool_call_completion',
              'attempt': request.attempts,
            },
          );
          request.trace?.record(
            'ai.request.attempt',
            details: {
              'attempt': request.attempts,
              'kind': 'tool_completion',
              'messageCount': sdkClient.context.getMessagesForRequest().length,
              'attachmentCount': requestAttachmentCount,
              'maxTokens': sdkClient.config.maxTokens,
            },
          );
          response = await Future.any<ai.AIResponse?>([
            sdkClient.chatWithContent(const [], addToContext: false),
            request.stopSignal.future.then<ai.AIResponse?>((_) => null),
          ]);
          if (response == null || request.stopRequested) break;
          toolCalls = response.toolCalls ?? const <ai.ToolCallContent>[];
          if (request.trace?.enabled == true) {
            request.responseChars += response.text.length;
          }
        }

        final rawRoundText = mergeToolRoundText(
          streamed: responseText.toString(),
          nonStream: response?.text,
        );
        // 续写轮去重：模型把已经写过的内容又输出一遍时先剥掉重复前缀，
        // 否则用户会看到同一段话出现两次（「续写绝不重复内容」）。
        final roundText = addedPartialAssistant
            ? stripRepeatedContinuation(roundBase, rawRoundText)
            : rawRoundText;
        bubbleContent = mergeContinuationText(roundBase, roundText);
        final inTok = response?.usage?.promptTokens ?? usage?.promptTokens;
        final outTok =
            response?.usage?.completionTokens ?? usage?.completionTokens;
        // usage 字段在不同供应商/SDK 版本里可能是 num：统一收敛成 int 再累加。
        totalInputTokens += (inTok as num?)?.toInt() ?? 0;
        totalOutputTokens += (outTok as num?)?.toInt() ?? 0;
        request.inputTokens = totalInputTokens;
        request.outputTokens = totalOutputTokens;
        // 续写轮只追加新增文本（见 addedPartialAssistant 注释）。
        final contextAssistantText = addedPartialAssistant
            ? roundText
            : bubbleContent;
        // 正文为空时不带空 text 块（Anthropic 会拒绝空白 text 块）。
        sdkClient.context.addMessage(
          aiAssistantMessage(contextAssistantText, toolCalls: toolCalls),
        );
        addedPartialAssistant = false;

        final thinking = showThinking
            ? response?.thinking ?? thinkingText.toString()
            : '';
        if (!mounted || request.stopRequested) break;
        setState(() {
          _messages[activeAssistantIdx] = (
            role: 'assistant',
            content: bubbleContent,
            inputTokens: (inTok as num?)?.toInt(),
            outputTokens: (outTok as num?)?.toInt(),
            blocks: _assistantBlocks(
              thinking: thinking,
              text: bubbleContent,
              toolCalls: toolCalls,
            ),
          );
        });
        _scrollToBottom();

        if (toolCalls.isEmpty) {
          // 关键修复（输出被 maxTokens 截断）：done chunk 的 finishReason 会
          // 明确给出 maxTokens；此时把「继续」指令只放进请求上下文，下一轮
          // 合并进同一个气泡。空正文 / 用户停止 / 达到 3 轮上限都不续写，
          // 因此不会无限循环。
          // finishReason 取舍：非流式补全（工具轮）的 response 更权威；纯流式
          // 时 response 为 null，用 done chunk 的 streamFinishReason。两者都缺失
          //（中转 / 自建网关根本不回 finish_reason）时用 looksTruncatedText
          // 判定「是否看起来被截断」，不再一律放弃续写。
          final finishReason = response?.finishReason ?? streamFinishReason;
          // 流在没有任何结束标记时被关闭：即使正文「看起来」完整也续写一轮。
          final abruptEnd =
              response == null &&
              streamTerminated == false &&
              (finishReason == null || finishReason == ai.FinishReason.unknown);
          if (autoContinue.shouldContinue(
            finishReason: finishReason,
            content: bubbleContent,
            stopRequested: request.stopRequested,
            toolCallsPresent: toolCalls.isNotEmpty,
            contentLooksTruncated: abruptEnd ? true : null,
          )) {
            if (!mounted || request.stopRequested) break;
            final continuationMaxTokens = aiContinuationOutputBudget(
              contextWindow: contextWindow,
              systemTokens: systemTokens,
              currentUserTokens: currentUserTokens,
              partialAnswerTokens: estimateRequestTokens(bubbleContent) + 4,
              continuationPromptTokens:
                  estimateRequestTokens(
                    AiAutoContinuePolicy.continuationPrompt,
                  ) +
                  4,
              requestedMaxTokens: effectiveMaxTokens,
            );
            if (continuationMaxTokens == 0) {
              request.trace?.record(
                'ai.request.continue_skipped',
                details: {
                  'reason': 'context_full',
                  'continuations': request.continuations,
                },
              );
              final notice = widget.strings.isZh
                  ? '（上下文窗口已满，回答可能不完整。）'
                  : '(The context window is full; this answer may be incomplete.)';
              finalContent = '$bubbleContent\n\n$notice';
              break;
            }
            request.continuations++;
            request.trace?.record(
              'ai.request.continue',
              details: {
                'reason': finishReason == ai.FinishReason.maxTokens
                    ? 'max_tokens'
                    : 'truncated',
                'continuation': request.continuations,
                'maxTokens': continuationMaxTokens,
              },
            );
            requestAttachmentCount = attachments.length;
            // Rebuild a compact continuation context. The SDK's sliding window
            // counts the partial answer as input for the next round and could
            // otherwise evict the current user turn before the continuation.
            final continuationClient = _createAiClient(
              provider: effProvider,
              apiKey: effKey,
              apiUrl: effUrl,
              model: effModel,
              maxTokens: continuationMaxTokens,
              contextWindow: contextWindow,
              temperature: effTemp,
              topP: effTopP,
              systemPrompt: fullPrompt,
              customHeaders: profile?.customHeaders,
            );
            continuationClient.context.addMessage(
              ai.Message(role: ai.MessageRole.user, content: currentContent),
            );
            continuationClient.context.addMessage(
              ai.Message.assistant(bubbleContent),
            );
            sdkClient.dispose();
            sdkClient = continuationClient;
            addedPartialAssistant = true;
            setState(() => _continuing = true);
            sdkClient.context.addMessage(
              ai.Message.user(AiAutoContinuePolicy.continuationPrompt),
            );
            continue;
          }
          finalContent =
              autoContinue.exhausted &&
                  (finishReason == ai.FinishReason.maxTokens ||
                      looksTruncatedText(bubbleContent))
              ? '$bubbleContent\n\n${widget.strings.isZh ? '（回答可能不完整。）' : '(The answer may be incomplete.)'}'
              : bubbleContent;
          break;
        }

        // 工具轮：本轮正文 + tool_use 已写进当前气泡；工具结果各自成为
        // 独立 UI 消息（blocks 带 toolCallId），下一轮回答换新气泡。
        final messageCountBeforeTools = _messages.length;
        final toolResults = await _handleToolCalls(toolCalls);
        if (request.stopRequested) {
          // 停止 / 重发竞态：工具可能含确认弹窗 / 文件选择，await 期间用户
          // 完全可能按了停止并立刻重发。此时迟到的工具结果不能追加到对话
          // 尾部（新请求的消息已经排在后面）；仅当仍是同一请求时，把本次
          // 工具执行产生的 UI 消息回滚掉，保证画面收敛、不出现错序气泡。
          if (_isCurrentRequest(request) &&
              _messages.length > messageCountBeforeTools) {
            setState(() {
              _messages.removeRange(messageCountBeforeTools, _messages.length);
            });
          }
          break;
        }
        for (final result in toolResults) {
          sdkClient.context.addMessage(result);
        }
        if (!mounted) break;
        setState(() {
          _continuing = false;
          _messages.add((
            role: 'assistant',
            content: '',
            inputTokens: null,
            outputTokens: null,
            blocks: null,
          ));
          activeAssistantIdx = _messages.length - 1;
        });
        bubbleContent = '';
        addedPartialAssistant = false;
        autoContinue.reset();
      }

      // 已被新请求取代（停止后立刻重发）：不要再碰共享的 _genStart，
      // 否则会把新请求的速度计时停掉。
      if (!_isCurrentRequest(request)) return;
      _genStart.stop();
      if (request.stopRequested) {
        appState.logAiResponse('(stopped by user)');
        if (!mounted || !_isCurrentRequest(request)) return;
        _removeTrailingEmptyAssistant();
        setState(() {
          _loading = false;
          _continuing = false;
          // 停止前已经跑完的轮次同样消耗了 token：旧实现只在成功收尾累加，
          // 于是「聊到一半点停止」会让本次统计凭空变少（用户反馈统计不准）。
          _totalInputTokens += totalInputTokens;
          _totalOutputTokens += totalOutputTokens;
        });
        _scrollToBottom();
        return;
      }
      final content = finalContent ?? '';
      appState.logAiResponse(content);
      final elapsedMs = _genStart.elapsedMilliseconds;
      final speed = elapsedMs > 0 ? (content.length * 1000 / elapsedMs) : null;
      if (!mounted || !_isCurrentRequest(request)) return;
      // 空响应兜底：模型什么都没回时不要留下一个空白 assistant 气泡
      // （停止/异常路径同样会清占位，见 _removeTrailingEmptyAssistant）。
      final isEmptyResponse =
          content.trim().isEmpty &&
          (_messages[activeAssistantIdx].blocks == null ||
              _messages[activeAssistantIdx].blocks!.isEmpty);
      if (isEmptyResponse) _removeTrailingEmptyAssistant();
      setState(() {
        if (!isEmptyResponse) {
          _messages[activeAssistantIdx] = (
            role: 'assistant',
            content: content,
            inputTokens: _messages[activeAssistantIdx].inputTokens,
            outputTokens: _messages[activeAssistantIdx].outputTokens,
            blocks: _messages[activeAssistantIdx].blocks,
          );
        }
        _loading = false;
        _continuing = false;
        _lastGenSpeed = speed;
        _totalInputTokens += totalInputTokens;
        _totalOutputTokens += totalOutputTokens;
      });
      _scrollToBottom();
      _tryParseGraph(content);
      // 自动总结：首轮对话后生成会话标题。_maybeGenerateTitle 内部有
      // _titleRequestInFlight 防重入，避免和下一轮主请求并发时重复发标题请求。
      unawaited(_maybeGenerateTitle());
    } catch (e) {
      requestError = e;
      // 用户主动停止时 close() 会让 stream 抛 HttpException —— 那不是真错误，
      // 气泡里已经有部分内容，不再追加 "Error: ..."（否则「停止」看起来像失败）。
      if (request.stopRequested) {
        appState.logAiResponse('(stopped by user)');
        if (!mounted || !_isCurrentRequest(request)) return;
        _removeTrailingEmptyAssistant();
        setState(() {
          _loading = false;
          _continuing = false;
        });
        _scrollToBottom();
        return;
      }
      appState.logAiResponse('AI request failed', error: true);
      if (!mounted || !_isCurrentRequest(request)) return;
      // 关键：超时 / 断流时**不能**丢掉已经流式收到的内容。旧实现先清掉占位
      // 再追加一条「请求失败」，用户看到的是「写了半屏的回答凭空消失」——
      // 这正是「连续对话总是截断」的第二个来源（第一个是 60s 超时）。
      final partialContent =
          _messages.isNotEmpty && _messages.last.role == 'assistant'
          ? _messages.last.content.trim()
          : '';
      // 只有占位确实是空的时候才移除，避免「空白气泡 + 提示气泡」并排。
      if (partialContent.isEmpty) _removeTrailingEmptyAssistant();
      setState(() {
        _messages.add((
          role: 'assistant',
          content: partialContent.isNotEmpty
              ? _aiFailureNote(e, widget.strings)
              : (widget.strings.isZh
                    ? '请求失败，请检查连接与模型设置。'
                    : 'Request failed. Check connection and model settings.'),
          inputTokens: null,
          outputTokens: null,
          blocks: null,
        ));
        _loading = false;
        _continuing = false;
        // 失败/超时前已跑完的轮次同样计入统计。
        _totalInputTokens += totalInputTokens;
        _totalOutputTokens += totalOutputTokens;
      });
      _scrollToBottom();
    } finally {
      request.finishTrace(
        success: !request.stopRequested && requestError == null,
        error: request.stopRequested ? null : requestError,
      );
      sdkClient?.dispose();
      request.disposeClient = null;
      unawaited(request.subscription?.cancel());
      request.subscription = null;
      request.finished = true;
      // 工具批次若因异常/停止没走到正常收尾，这里兜底释放归属，避免后续
      // 工具结果被错误抑制。
      if (identical(_toolCallOwner, request)) {
        _toolCallOwner = null;
        _activeToolCallId = null;
      }
      // 只有「仍是当前请求」才允许收尾：旧请求（被停止后用户已重发）的
      // finally 不得把新请求的 _loading / 订阅 / 保存时机改乱。
      if (identical(_activeRequest, request)) {
        request.finished = true;
        _activeRequest = null;
        if (mounted) {
          setState(() {
            _loading = false;
            _continuing = false;
          });
        }
        // 生成结束才保存；半截流式占位由 _saveCurrentSession 内部过滤。
        if (mounted) unawaited(_saveCurrentSession());
      }
    }
  }

  /// 对话后自动生成会话标题（开启 aiAutoTitle 时，首轮对话触发一次）。
  ///
  /// 修复两处：
  ///  * 旧实现取 `_messages.take(6)` —— 取的是**最早** 6 条，长会话里生成的
  ///    标题概括的是开头的寒暄而不是当前话题；改为「最近 6 条有正文的消息」。
  ///  * 标题请求是独立 client，会和下一轮主请求 / 用户停止并发。加
  ///    [_titleRequestInFlight] 防重入，并在 await 之后重新检查 mounted，
  ///    避免面板已收起/销毁后仍回调 onTitleGenerated。
  Future<void> _maybeGenerateTitle() async {
    if (_titleGenerated || _titleRequestInFlight || !mounted) return;
    final appState = context.read<AppState>();
    final cfg = appState.config;
    if (!cfg.aiAutoTitle || _messages.isEmpty) return;
    final profile = _effectiveProfile;
    final key = profile?.effectiveKeys.firstOrNull ?? cfg.aiApiKey;
    if (key.isEmpty) return;
    final provider = profile?.provider ?? cfg.aiProvider;
    final url = profile?.apiUrl.isNotEmpty == true
        ? profile!.effectiveUrl
        : cfg.aiApiUrl;
    // 模型不再有内置兜底：一个可用模型都没有就别浪费一次请求
    final model = profile?.model.isNotEmpty == true
        ? profile!.model
        : (profile?.models.firstOrNull?.id ??
              (cfg.aiApiKey.trim().isNotEmpty && cfg.aiApiUrl.trim().isNotEmpty
                  ? cfg.aiModel
                  : ''));
    if (model.isEmpty) return;
    // 最近的 6 条正文（按时间正序）。跳过空占位 / 纯工具消息，避免标题
    // 被 "[tool] ..." 这类内容主导。
    final recentMessages = _messages.reversed
        .where((m) => m.content.trim().isNotEmpty)
        .take(6)
        .toList()
        .reversed;
    final recent = recentMessages
        .map((m) {
          final content = m.content;
          final clipped = content.length > 120
              ? content.substring(0, 120)
              : content;
          return '${m.role}: $clipped';
        })
        .join('\n');
    if (recent.isEmpty) return;
    _titleGenerated = true;
    _titleRequestInFlight = true;
    final request = _AiStreamRequest(
      appState.diagnosticTrace.begin(
        'ai.title',
        details: {
          'protocol': _sdkProvider(provider).name,
          'messageCount': 2,
          'sourceMessageCount': recentMessages.length,
          'maxTokens': 32,
          'contextWindow': profile?.contextWindow ?? cfg.aiContextWindow,
        },
      ),
    );
    request.attempts = 1;
    _titleRequest = request;
    ai.FlutterAI? client;
    Object? titleError;
    request.disposeClient = () => client?.dispose();
    try {
      client = _createAiClient(
        provider: provider,
        apiKey: key,
        apiUrl: url,
        model: model,
        maxTokens: 32,
        contextWindow: profile?.contextWindow ?? cfg.aiContextWindow,
        temperature: 0,
        systemPrompt: cfg.aiTitlePrompt,
        customHeaders: profile?.customHeaders,
        exposePipelineTools: false,
      );
      final response = await Future.any<ai.AIResponse?>([
        client
            .chat('Summarize this conversation:\n$recent')
            .timeout(const Duration(seconds: 15)),
        request.stopSignal.future.then<ai.AIResponse?>((_) => null),
      ]);
      if (response == null || !mounted || request.stopRequested) return;
      request.responseChars = response.text.length;
      request.inputTokens = response.usage?.promptTokens ?? 0;
      request.outputTokens = response.usage?.completionTokens ?? 0;
      final title = response.text.trim().replaceAll(RegExp(r'[\n"]+'), '');
      if (title.isNotEmpty) widget.onTitleGenerated?.call(title);
    } catch (error) {
      titleError = error;
      if (mounted && !request.stopRequested) {
        appState.addLog('[AI] Title generation failed.', category: 'warn');
      }
    } finally {
      request.finishTrace(
        success: !request.stopRequested && titleError == null,
        error: request.stopRequested ? null : titleError,
      );
      request.disposeClient = null;
      _titleRequestInFlight = false;
      if (identical(_titleRequest, request)) _titleRequest = null;
      client?.dispose();
    }
  }

  void _tryParseGraph(String content) {
    final jsonMatch = RegExp(r'```json\s*([\s\S]*?)```').firstMatch(content);
    if (jsonMatch == null) return;
    try {
      final graph = jsonDecode(jsonMatch.group(1)!);
      final nodesList = graph['nodes'] as List;
      final connsList = graph['connections'] as List;
      final idMap = <String, String>{};
      final nodes = <PipelineNode>[];
      final connections = <PipelineConnection>[];

      for (final n in nodesList) {
        final newId = _uuid.v4();
        idMap[n['id'] as String] = newId;
        final typeStr = n['type'] as String;
        final type = PipelineStepType.values.firstWhere(
          (t) => t.name == typeStr,
          orElse: () => PipelineStepType.avProcess,
        );
        final params = <String, dynamic>{};
        if (n['params'] != null) {
          params.addAll(
            _parseToolParams('', jsonEncode(n['params']), nodeType: type),
          );
        }
        nodes.add(
          PipelineNode(
            id: newId,
            type: type,
            x: (n['x'] as num?)?.toDouble() ?? 2900 + nodes.length * 250.0,
            y: (n['y'] as num?)?.toDouble() ?? 3000,
            params: params,
          ),
        );
      }

      for (final c in connsList) {
        final fromId = idMap[c['from'] as String];
        final toId = idMap[c['to'] as String];
        if (fromId != null && toId != null) {
          connections.add(
            PipelineConnection(
              id: _uuid.v4(),
              fromNodeId: fromId,
              toNodeId: toId,
            ),
          );
        }
      }

      if (nodes.isNotEmpty) {
        final cfg = context.read<AppState>().config;
        final isModify =
            content.contains('[MODE:modify]') || cfg.aiGraphMode == 'modify';
        // 会话模式：auto = 直接应用；ask = 生成后询问确认（图应用默认询问，
        // 白名单只影响工具类操作）。
        final autoApply = _effectiveApproveMode == 'auto' || cfg.aiAutoExecute;
        if (autoApply) {
          context.read<AppState>().logAiGraphApplied(
            nodes.length,
            connections.length,
          );
          if (isModify) {
            widget.onMergeGraph(nodes, connections);
          } else {
            widget.onApplyGraph(nodes, connections);
          }
        } else {
          setState(() {
            _pendingNodes = nodes;
            _pendingConnections = connections;
            _pendingIsModify = isModify;
          });
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (panelStyle, cardStyle) = context.select<AppState, (String, String)>(
      (state) => (state.config.menuStyle, state.config.cardStyle),
    );
    return _expanded
        ? _buildExpanded(scheme, panelStyle, cardStyle)
        : _buildCollapsed(scheme, panelStyle);
  }

  Widget _buildCollapsed(ColorScheme scheme, String style) => GlassPanel(
    radius: 14,
    blur: 12,
    style: style,
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => _expanded = true),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chat_bubble_outline, size: 18, color: scheme.onSurface),
            const SizedBox(width: 6),
            Text('AI', style: TextStyle(color: scheme.onSurface)),
          ],
        ),
      ),
    ),
  );

  Widget _buildExpanded(
    ColorScheme scheme,
    String panelStyle,
    String cardStyle,
  ) {
    final strings = widget.strings;
    final mobile = widget.mobileSheet;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final content = LayoutBuilder(
      builder: (context, constraints) {
        final compactHeight = mobile && constraints.maxHeight < 165;
        return Column(
          children: [
            if ((!widget.hideHeader || mobile) && !compactHeight)
              _buildChatHeader(scheme, strings),
            if (!compactHeight &&
                (_loading ||
                    _totalInputTokens > 0 ||
                    _totalOutputTokens > 0 ||
                    _requestHistoryOmittedCount > 0 ||
                    _lastGenSpeed != null))
              _buildStatusRow(scheme, strings),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!mobile)
                    AnimatedContainer(
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      width: _toolsOpen
                          ? math.min(156, constraints.maxWidth * 0.39)
                          : 0,
                      clipBehavior: Clip.hardEdge,
                      decoration: BoxDecoration(
                        border: BorderDirectional(
                          end: BorderSide(color: scheme.outlineVariant),
                        ),
                      ),
                      child: _toolsOpen
                          ? _buildToolsSidebar(scheme, strings)
                          : const SizedBox.shrink(),
                    ),
                  Expanded(child: _buildChatBody(scheme, strings, cardStyle)),
                ],
              ),
            ),
          ],
        );
      },
    );
    if (mobile) {
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: _historyOpen,
            child: ExcludeSemantics(excluding: _historyOpen, child: content),
          ),
          _buildMobileSidebar(scheme, strings, cardStyle),
        ],
      );
    }
    // 对话面板**不再用玻璃透出壁纸**（用户反馈：聊天框直接拿壁纸当背景，
    // 壁纸的亮块/花纹从气泡与文字底下透出来 → 正文糊、对比度不足）。
    // 改为应用自己的不透明「对话表面」：中性卡底 + 一条细描边 + 柔和外阴影，
    // 让消息区成为可读的实体面板，壁纸只出现在面板之外。
    // 保留 panelStyle 参数：调用方与折叠态（GlassPanel）仍需要它，
    // 玻璃观感留给折叠药丸，展开后的对话区必须是实心底。
    return _chatPanelSurface(scheme, content);
  }

  /// 展开态 AI 对话面板的实体表面（不透明，不透壁纸）。
  ///
  /// 圆角 16 与原先的 GlassPanel 一致，因此面板在画布上的位置/尺寸不变，
  /// 只是「透壁纸的玻璃」换成了「实心卡片」。
  Widget _chatPanelSurface(ColorScheme scheme, Widget content) {
    final dark = scheme.brightness == Brightness.dark;
    const radius = 16.0;
    final br = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: br,
        color: dark
            ? AppNeutralSurface.darkCardHigh
            : AppNeutralSurface.lightCardHigh,
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: 0.10)
              : scheme.outlineVariant.withValues(alpha: 0.55),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.10),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(borderRadius: br, child: content),
    );
  }

  Widget _buildChatHeader(ColorScheme scheme, AppStrings strings) {
    final mobile = widget.mobileSheet;
    final zh = strings.isZh;
    final controlSize = mobile ? 44.0 : 36.0;
    final tools = _toolsOpen;
    return Padding(
      key: ValueKey(mobile ? 'ai-mobile-sheet-header' : 'ai-desktop-header'),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Row(
        children: [
          SizedBox.square(
            dimension: controlSize,
            child: IconButton(
              tooltip: zh ? '历史记录' : 'History',
              padding: EdgeInsets.zero,
              onPressed: () => unawaited(openHistoryAt()),
              icon: const Icon(Icons.history, size: 20),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: mobile
                ? LayoutBuilder(
                    builder: (context, constraints) => _buildMobileModelChip(
                      scheme,
                      strings,
                      width: constraints.maxWidth,
                    ),
                  )
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _buildModelSelector(scheme, strings),
                  ),
          ),
          const SizedBox(width: 6),
          ScaleMenuButton<VoidCallback>(
            key: const ValueKey('ai-chat-actions'),
            icon: Icons.more_horiz,
            iconSize: 20,
            size: controlSize,
            menuWidth: 224,
            tooltip: zh ? '聊天操作' : 'Chat actions',
            items: [
              OptionItem(
                _startNewChat,
                zh ? '新建会话' : 'New chat',
                icon: Icons.add_comment_outlined,
              ),
              OptionItem(
                () {
                  if (mobile) {
                    unawaited(
                      openMobileSidebarPage(_AiMobileSidebarPage.tools),
                    );
                  } else {
                    setState(() {
                      _toolsOpen = !_toolsOpen;
                      if (_toolsOpen) {
                        _historyOpen = false;
                        _discardHistorySessions();
                      }
                    });
                  }
                },
                zh
                    ? (tools ? '收起工具面板' : '工具')
                    : (tools ? 'Hide tools' : 'Tools'),
                icon: Icons.extension_outlined,
              ),
              if (widget.onInlineFloat case final onFloat?)
                OptionItem(
                  onFloat,
                  zh ? '浮出为内嵌小窗' : 'Float as inline window',
                  icon: Icons.picture_in_picture_alt_outlined,
                ),
              if (widget.onFloatOut case final onFloat?)
                OptionItem(
                  onFloat,
                  zh ? '拖出为独立窗口' : 'Open in separate window',
                  icon: Icons.desktop_windows_outlined,
                ),
              if (!mobile && !widget.standaloneWindow)
                OptionItem(
                  widget.onCollapseRequested ??
                      () => setState(() => _expanded = false),
                  zh ? '收起' : 'Collapse',
                  icon: Icons.remove,
                ),
            ],
            onSelected: (action) => action(),
          ),
          if (mobile)
            SizedBox.square(
              dimension: controlSize,
              child: IconButton(
                tooltip: zh ? '关闭' : 'Close',
                padding: EdgeInsets.zero,
                onPressed: _requestMobileSheetClose,
                icon: const Icon(Icons.close, size: 20),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMobileModelChip(
    ColorScheme scheme,
    AppStrings s, {
    required double width,
  }) {
    final cfg = context.read<AppState>().config;
    final options = aiModelOptionsFor(cfg, _effectiveProfile);
    final raw = _effectiveModel;
    final current = options.contains(raw)
        ? raw
        : (options.isNotEmpty ? options.first : '');
    // Size the menu independently of the compact trigger. Keep brand icons
    // consistent with the desktop selector.
    Widget leadingFor(String model) {
      final brand = brandForModelId(model);
      return brand == null
          ? Icon(Icons.memory, size: 13, color: scheme.primary)
          : BrandLogo(brand: brand, size: 13, color: scheme.primary);
    }

    return Tooltip(
      message: current,
      child: SizedBox(
        width: width,
        height: 44,
        child: OptionMenuBar<String>(
          key: const ValueKey('ai-mobile-model-chip'),
          expandable: true,
          searchable: options.length > 4,
          searchHint: s.isZh ? '搜索模型' : 'Search models',
          itemLabelMaxLines: null,
          menuWidth: _aiModelMenuWidth(context, options),
          triggerHeight: 44,
          leadingWidget: current.isEmpty ? null : leadingFor(current),
          value: current,
          items: [
            for (final model in options)
              OptionItem(
                model,
                model,
                groupLabel:
                    aiModelProviderLabel(cfg, model, _effectiveProfile).isEmpty
                    ? (s.isZh ? '未指定提供商' : 'Unknown provider')
                    : aiModelProviderLabel(cfg, model, _effectiveProfile),
                leading: leadingFor(model),
                keywords: model,
              ),
            if (options.isEmpty) OptionItem('', s.isZh ? '未配置' : 'No model'),
          ],
          onChanged: (model) {
            if (model.isEmpty) return;
            // 与 PC 顶栏同一写回路径：既更新配置又同步会话级覆盖，避免
            // 「点了没反应」或「发出去还是旧模型」。
            unawaited(applyAiModelChoice(context, model));
            setState(() => _sessionModel = model);
          },
        ),
      ),
    );
  }

  /// 新建会话：清空当前对话、断开历史文件绑定，回到「未开始」状态。
  ///
  /// 不这么做的话，清空消息后 _historyFilePath 仍指向旧文件，下一轮自动保存
  /// 会把新话题写回旧会话里（两个话题混成一条历史）。
  void _startNewChat() {
    _historySessionGeneration++;
    if (_loading) _stopGeneration();
    setState(() {
      _messages.clear();
      _historyFilePath = null;
      _historyTitleOverride = null;
      // 注意：_historySessions 是 listSessions() 读出来的「已保存会话」，
      // 新建会话没有理由清空它（清空会让侧栏当场显示「暂无历史记录」，
      // 而磁盘上的会话文件都还在，用户以为被删了）。
      _totalInputTokens = 0;
      _totalOutputTokens = 0;
      _requestHistoryOmittedCount = 0;
      _lastGenSpeed = null;
      _pendingNodes = null;
      _pendingConnections = null;
      _titleGenerated = false;
      _ctrl.clear();
      _attachments.clear();
    });
    widget.onTitleGenerated?.call('');
  }

  /// 关闭移动端弹层 / 侧栏：优先用宿主传入的 onCloseRequested，退化为折叠或 pop。
  void _requestMobileSheetClose() {
    if (_historyOpen) _closeHistory();
    final close = widget.onCloseRequested;
    if (close != null) {
      close();
      return;
    }
    final collapse = widget.onCollapseRequested;
    if (collapse != null) {
      collapse();
      return;
    }
    unawaited(Navigator.of(context).maybePop());
  }

  /// 移动端状态条：生成中 / token / 速度统一成紧凑 chips。
  Widget _buildStatusRow(ColorScheme scheme, AppStrings s) {
    final chips = <Widget>[
      if (_loading)
        _statusChip(
          scheme,
          leading: SizedBox(
            width: 10,
            height: 10,
            child: AppCircularProgressIndicator(
              strokeWidth: 1.4,
              color: scheme.primary,
            ),
          ),
          text: _continuing
              ? (s.isZh ? '继续生成…' : 'Continuing…')
              : (s.isZh ? '生成中…' : 'Generating…'),
          emphasize: true,
        ),
      if (_totalInputTokens > 0 || _totalOutputTokens > 0)
        _statusChip(
          scheme,
          leading: Icon(Icons.data_usage, size: 10, color: scheme.outline),
          text: s.isZh
              ? (widget.mobileSheet
                    ? '输入 $_totalInputTokens · 输出 $_totalOutputTokens'
                    : '输入 $_totalInputTokens / 输出 $_totalOutputTokens token')
              : (widget.mobileSheet
                    ? '$_totalInputTokens in · $_totalOutputTokens out'
                    : 'In $_totalInputTokens / Out $_totalOutputTokens tokens'),
        ),
      // 移动端只留两枚 chip（生成中 / token 用量）。
      // 「省略了多少条旧消息」「字符/秒」属于诊断信息，在只有 60~80% 屏高的
      // 弹层里会占掉输入框上方整整一行的视觉重量；桌面宽度足够，保持原样。
      if (!widget.mobileSheet && _requestHistoryOmittedCount > 0)
        _statusChip(
          scheme,
          leading: Icon(
            Icons.history_toggle_off,
            size: 10,
            color: scheme.outline,
          ),
          text: s.isZh
              ? '本轮使用近期上下文，省略 $_requestHistoryOmittedCount 条旧消息'
              : 'Recent context only · $_requestHistoryOmittedCount older messages omitted',
        ),
      if (!widget.mobileSheet && _lastGenSpeed != null)
        _statusChip(
          scheme,
          leading: Icon(Icons.speed, size: 10, color: scheme.outline),
          text: s.isZh
              ? '${_lastGenSpeed!.toStringAsFixed(0)} 字符/秒'
              : '${_lastGenSpeed!.toStringAsFixed(0)} chars/s',
        ),
    ];
    final content = widget.mobileSheet
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                for (var i = 0; i < chips.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  chips[i],
                ],
              ],
            ),
          )
        : Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: chips,
          );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.mobileSheet ? 12 : 16,
        0,
        widget.mobileSheet ? 12 : 16,
        widget.mobileSheet ? 0 : 6,
      ),
      child: content,
    );
  }

  Widget _statusChip(
    ColorScheme scheme, {
    required Widget leading,
    required String text,
    bool emphasize = false,
  }) => Container(
    // 移动端抬到 24 / 11：9.5px 在 3x 屏上比正文（13）小 26%，是这一屏里
    // 唯一「蚂蚁字」，读起来和整体不成比例。
    height: widget.mobileSheet ? 24 : 22,
    padding: EdgeInsets.symmetric(horizontal: widget.mobileSheet ? 9 : 8),
    decoration: BoxDecoration(
      color: emphasize
          ? scheme.primary.withAlpha(24)
          : scheme.surfaceContainerHighest.withAlpha(70),
      borderRadius: BorderRadius.circular(11),
      border: Border.all(
        color: (emphasize ? scheme.primary : scheme.outlineVariant).withAlpha(
          70,
        ),
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        leading,
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            fontSize: widget.mobileSheet ? 11 : 9.5,
            color: emphasize ? scheme.primary : scheme.outline,
            fontWeight: emphasize ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    ),
  );

  Widget _buildModelSelector(ColorScheme scheme, AppStrings s) {
    final profile = _effectiveProfile;
    final cfg = context.read<AppState>().config;
    final models = <String>[];
    void addModels(List<AiModelEntry> entries) {
      for (final model in entries) {
        final id = model.id.trim();
        if (model.enabled && id.isNotEmpty && !models.contains(id)) {
          models.add(id);
        }
      }
    }

    if (profile != null) addModels(profile.models);
    for (final candidate in cfg.aiProfiles.where((p) => p.enabled)) {
      if (candidate.id != profile?.id) addModels(candidate.models);
    }
    if (cfg.aiProfiles.isEmpty && cfg.aiModel.trim().isNotEmpty) {
      models.add(cfg.aiModel.trim());
    }
    final selected = _effectiveModel;
    if (models.isEmpty) {
      return Container(
        constraints: const BoxConstraints(maxWidth: 190),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: scheme.surface.withAlpha(60),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.outlineVariant.withAlpha(90)),
        ),
        child: Text(
          s.isZh ? '请先配置模型' : 'Configure a model first',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
        ),
      );
    }
    final selectedModel = models.contains(selected) ? selected : models.first;
    // The compact trigger shares header space with chat actions. Measure the
    // menu separately so desktop, floating and detached windows show full IDs.
    //
    // 左侧图标按模型 id 判定品牌（本地 SVG）；判不出来才用 memory 图标。
    // 旧 OptionMenuBar 用 Icons.circle_outlined 兜底，于是「模型选择框左边
    // 一直有个圆圈」——现在没有品牌就不渲染圆圈。
    Widget leadingFor(String model) {
      final brand = brandForModelId(model);
      return brand == null
          ? Icon(Icons.memory, size: 15, color: scheme.onSurfaceVariant)
          : BrandLogo(brand: brand, size: 15, color: scheme.onSurfaceVariant);
    }

    return Tooltip(
      message: selectedModel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: OptionMenuBar<String>(
          expandable: true,
          searchable: true,
          searchHint: s.isZh ? '搜索模型' : 'Search models',
          itemLabelMaxLines: null,
          menuWidth: _aiModelMenuWidth(context, models),
          triggerHeight: 34,
          leadingWidget: leadingFor(selectedModel),
          value: selectedModel,
          items: [
            for (final model in models)
              OptionItem(
                model,
                model,
                groupLabel: aiModelProviderLabel(cfg, model, profile).isEmpty
                    ? (s.isZh ? '未指定提供商' : 'Unknown provider')
                    : aiModelProviderLabel(cfg, model, profile),
                leading: leadingFor(model),
                keywords: model,
              ),
          ],
          onChanged: (model) {
            unawaited(applyAiModelChoice(context, model));
            setState(() => _sessionModel = model);
          },
        ),
      ),
    );
  }

  /// AI 面板聊天区（消息列表 + 待批准图 + 输入框）。
  /// 独立成方法，便于桌面端「内联工具侧栏 + 聊天区」与移动端
  /// 「聊天区 + 侧栏页面」两种布局复用同一段内容。
  Widget _buildChatBody(ColorScheme scheme, AppStrings s, String cardStyle) {
    const btn = AppControlSize.comfortable;
    // 强调块（待批准卡 / 批准按钮 / 发送按钮）的统一配色：主题色只做倾向，
    // 不做整块纯色铺底。见 AppAccentSurface 文件头的理由。
    final accent = AppAccentSurface.of(context);
    // 移动端输入框做成多行自适应。桌面端有物理 Enter（onSubmitted 直接发送）更快；
    // 移动端软键盘换行只能靠 ↵ 键，写死单行等于「长描述只能挤成一行横着滚」。
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 225;
        final Widget messageArea = _messages.isEmpty
            ? _buildEmptyState(scheme, s)
            : ListView.builder(
                controller: _scrollCtrl,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                // 移动端与输入框统一左右 12、底部 10 的留白（task-6 视觉整理）。
                padding: EdgeInsets.fromLTRB(
                  isMobilePlatform ? 12 : 12,
                  12,
                  isMobilePlatform ? 12 : 12,
                  10,
                ),
                itemCount: _messages.length,
                itemBuilder: (_, i) {
                  final message = _messages[i];
                  if (message.role == 'assistant') {
                    if (i > 0 && _messages[i - 1].role == 'assistant') {
                      return const SizedBox.shrink();
                    }
                    var end = i + 1;
                    while (end < _messages.length &&
                        _messages[end].role == 'assistant') {
                      end++;
                    }
                    // 过程块跨消息配对：tool_use 与紧随其后的 tool_result 合并成
                    // 一张工具卡片（见 _buildProcessWidgets）。
                    final process = <Widget>[
                      ..._buildProcessWidgets(
                        start: i,
                        end: end,
                        scheme: scheme,
                      ),
                    ];
                    final answers = <Widget>[];
                    for (var j = i; j < end; j++) {
                      final current = _messages[j];
                      final blocks = current.blocks ?? <Map<String, dynamic>>[];
                      final resultOnly =
                          blocks.isNotEmpty &&
                          blocks.every((b) => b['type'] == 'tool_result');
                      final calls = RegExp(
                        r'\[TOOL_CALL:([^\]]+)\]',
                      ).allMatches(current.content);
                      for (final call in calls) {
                        final parts = call.group(1)!.split('|');
                        process.add(
                          _buildBlock({
                            'type': 'tool_use',
                            'name': parts.first,
                            'input': {'args': parts.skip(1).join(' | ')},
                          }, scheme),
                        );
                      }
                      if (!resultOnly) {
                        final answer = current.content
                            .replaceAll(RegExp(r'\[TOOL_CALL:[^\]]+\]'), '')
                            .trim();
                        if (answer.isNotEmpty) {
                          answers.add(
                            current.content.startsWith('[ASK_USER]')
                                ? _buildMessage(
                                    current,
                                    scheme,
                                    showAvatar: false,
                                  )
                                : _buildAssistantContent(answer, scheme),
                          );
                        } else if (current.content.isEmpty) {
                          for (final block in blocks.where(
                            (b) => b['type'] == 'text',
                          )) {
                            answers.add(_buildBlock(block, scheme));
                          }
                        }
                      }
                    }
                    final active = _loading && end == _messages.length;
                    // 没有思考/工具过程的普通回答不套「处理记录 0 项」的空壳，
                    // 保持历史消息、错误消息和寒暄回复的原生气泡。
                    if (process.isEmpty && !active) {
                      if (end == i + 1) {
                        return RepaintBoundary(
                          key: ValueKey('ai-msg-$i'),
                          child: _buildMessage(_messages[i], scheme),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _assistantEnvelope(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: answers,
                          ),
                          scheme,
                        ),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _assistantEnvelope(
                        AiWorkflowCard(
                          key: ValueKey('workflow-$i'),
                          active: active,
                          // AI 界面玻璃固定中性灰（防「串色」），不随全局 cardStyle。
                          style: cardStyle,
                          summary: active
                              ? (s.isZh ? '正在处理' : 'Working')
                              : (s.isZh
                                    ? '已完成 · ${process.length} 步'
                                    : 'Completed · ${process.length} steps'),
                          process: process.isEmpty
                              ? Text(
                                  s.isZh
                                      ? '等待模型响应'
                                      : 'Waiting for model response',
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: process,
                                ),
                          answer: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: answers,
                          ),
                        ),
                        scheme,
                      ),
                    );
                  }
                  return RepaintBoundary(
                    key: ValueKey('ai-msg-$i'),
                    child: _buildMessage(message, scheme),
                  );
                },
              );
        return Column(
          children: [
            Expanded(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  // Only follow new content when the user is already at the
                  // bottom. A content-size change while the user is reading
                  // older messages must never yank the viewport back down.
                  if (_followLatest && !_userScrolling) _scrollToBottom();
                  return false;
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification.depth != 0) return false;
                    if (notification is ScrollStartNotification &&
                        notification.dragDetails != null) {
                      // 手指一按下就停止跟随，整个拖动 / 甩动期间都不自动滚动。
                      _userScrolling = true;
                      _followLatest = false;
                    } else if (notification is UserScrollNotification) {
                      if (notification.direction != ScrollDirection.idle) {
                        _userScrolling = true;
                        _followLatest = false;
                      }
                    } else if (notification is ScrollEndNotification) {
                      // 停稳后：停在底部附近才恢复跟随最新输出。
                      _userScrolling = false;
                      _followLatest = notification.metrics.extentAfter < 40;
                    }
                    return false;
                  },
                  child: Stack(
                    children: [
                      Positioned.fill(child: messageArea),
                      // 移动端侧栏已经提升到 _buildExpanded 的全高覆盖层
                      //（能盖住 header 与输入框）；这里只保留桌面端在消息区内部
                      // 的历史侧栏，桌面布局逐像素不变。
                      if (!isMobilePlatform && !widget.mobileSheet)
                        Positioned.fill(
                          child: _buildHistorySidebar(s, cardStyle),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_attachments.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight:
                      constraints.maxHeight *
                      (widget.mobileSheet ? 0.12 : 0.22),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _attachmentChips(_attachments, removable: true),
                ),
              ),
            // 待批准的图：补一层说明卡。改造前两颗按钮凭空出现在输入框上方，
            // 没有任何文字说明它们要批准什么 —— 用户刚看完消息流，突然多出两个按钮，
            // 不知道点下去会改动画布还是只改当前节点（移动端尤其容易误触）。
            if (_pendingNodes != null)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(
                    0,
                    constraints.maxHeight * (widget.mobileSheet ? 0.2 : 0.35),
                  ),
                ),
                child: SingleChildScrollView(
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                    // 待批准卡的底色同样走克制着色：主题色若非常高饱和
                    // （琥珀 / 亮黄），primaryContainer 70/255 的整块底会明显泛黄，
                    // 与对话区的中性实体面不协调。
                    decoration: BoxDecoration(
                      color: accent.fill,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: accent.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.account_tree_outlined,
                              size: 14,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _pendingIsModify
                                    ? (s.isZh
                                          ? 'AI 建议修改现有节点'
                                          : 'AI suggests editing existing nodes')
                                    : (s.isZh
                                          ? 'AI 生成了新的处理流程'
                                          : 'AI generated a new pipeline'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          s.isZh
                              ? '${_pendingNodes!.length} 个节点 · ${_pendingConnections?.length ?? 0} 条连线'
                              : '${_pendingNodes!.length} nodes · ${_pendingConnections?.length ?? 0} links',
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            // 两颗按钮等宽等高：改造前「批准」是 Expanded 吃掉剩余宽度、「拒绝」只占
                            // 内容宽度，两颗宽度差近一倍；高度也各自跟着主题默认走，一高一矮
                            Expanded(
                              child: FilledButton.icon(
                                // 「批准」不再铺满主题色（主题色是琥珀时整块发黄、
                                // 又没有边界）：改成主题色低透明度混入中性表面 +
                                // 同色系描边，保留强调语义但有轮廓与层次。
                                style: accent.style(
                                  minimumSize: Size(0, btn.height),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      btn.radius,
                                    ),
                                  ),
                                ),
                                onPressed: () {
                                  context.read<AppState>().logAiGraphApplied(
                                    _pendingNodes!.length,
                                    _pendingConnections!.length,
                                  );
                                  if (_pendingIsModify) {
                                    widget.onMergeGraph(
                                      _pendingNodes!,
                                      _pendingConnections!,
                                    );
                                  } else {
                                    widget.onApplyGraph(
                                      _pendingNodes!,
                                      _pendingConnections!,
                                    );
                                  }
                                  setState(() {
                                    _pendingNodes = null;
                                    _pendingConnections = null;
                                  });
                                },
                                icon: Icon(Icons.check, size: btn.iconSize),
                                label: Text(s.isZh ? '批准' : 'Approve'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: btn.buttonStyle(),
                                onPressed: () => setState(() {
                                  _pendingNodes = null;
                                  _pendingConnections = null;
                                }),
                                icon: Icon(Icons.close, size: btn.iconSize),
                                label: Text(s.isZh ? '拒绝' : 'Reject'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.min(
                  constraints.maxHeight,
                  math.max(60, constraints.maxHeight * 0.62),
                ),
              ),
              child: SingleChildScrollView(
                child: _buildComposer(
                  scheme,
                  s,
                  compact: compact || constraints.maxWidth < 224,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 空对话时的引导：说明文字 + 几个可一键发送的示例提示（点击直接发起请求）。
  Widget _buildComposer(
    ColorScheme scheme,
    AppStrings strings, {
    required bool compact,
  }) {
    final mobile = widget.mobileSheet;
    final zh = strings.isZh;
    final side = mobile ? 44.0 : 36.0;
    final accent = AppAccentSurface.of(context);
    final editingStyle = Theme.of(context).textTheme.bodyMedium;
    final field = TextField(
      key: const ValueKey('ai-chat-input'),
      controller: _ctrl,
      focusNode: _composerFocus,
      minLines: 1,
      maxLines: compact ? 1 : (mobile ? 4 : 5),
      textInputAction: mobile && !compact
          ? TextInputAction.newline
          : TextInputAction.send,
      onSubmitted: mobile && !compact ? null : (_) => unawaited(_send()),
      onTap: () {
        _followLatest = true;
        _scrollToBottom();
      },
      style: editingStyle?.copyWith(height: 1.4, color: scheme.onSurface),
      decoration: InputDecoration(
        filled: false,
        hintText: strings.aiChatHint,
        hintMaxLines: 1,
        hintStyle: editingStyle?.copyWith(color: scheme.onSurfaceVariant),
        isDense: true,
        contentPadding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 12,
          vertical: compact ? 8 : 12,
        ),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );
    final attach = SizedBox.square(
      dimension: side,
      child: IconButton.filledTonal(
        style: IconButton.styleFrom(
          backgroundColor: scheme.surfaceContainerHighest.withAlpha(130),
          foregroundColor: scheme.onSurfaceVariant,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        tooltip: zh ? '添加附件' : 'Add attachments',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.attach_file, size: 20),
        onPressed: _loading || _pickingAttachments ? null : _pickAttachments,
      ),
    );
    final send = ValueListenableBuilder<TextEditingValue>(
      valueListenable: _ctrl,
      builder: (context, draft, _) {
        final label = _loading
            ? (zh ? '停止生成' : 'Stop generating')
            : (zh ? '发送消息' : 'Send message');
        final glyph = Icon(
          _loading ? Icons.stop_rounded : Icons.arrow_upward,
          size: 19,
        );
        final action = _loading
            ? _stopGeneration
            : (draft.text.trim().isEmpty && _attachments.isEmpty ||
                      _pickingAttachments
                  ? null
                  : _send);
        // 发送按钮同样是「不去依附主题色」的一处：原先用
        // FilledButton.tonal，主题色高饱和时整块泛黄且无描边；
        // 现在统一成克制着色 + 描边，禁用态自动降透明度。
        final style = accent.style(
          padding: compact
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 14),
          minimumSize: Size.square(side),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        );
        if (compact) {
          return Tooltip(
            message: label,
            child: SizedBox.square(
              dimension: side,
              child: FilledButton(
                onPressed: action,
                style: style,
                child: glyph,
              ),
            ),
          );
        }
        return Tooltip(
          message: label,
          child: FilledButton.icon(
            onPressed: action,
            style: style,
            icon: glyph,
            label: Text(_loading ? (zh ? '停止' : 'Stop') : (zh ? '发送' : 'Send')),
          ),
        );
      },
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListenableBuilder(
            listenable: _composerFocus,
            builder: (context, child) => Material(
              key: const ValueKey('ai-chat-composer'),
              color: scheme.surfaceContainerLow,
              animationDuration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: _composerFocus.hasFocus
                      ? scheme.primary.withAlpha(160)
                      : scheme.outlineVariant,
                  width: _composerFocus.hasFocus ? 1.25 : 1,
                ),
              ),
              child: child,
            ),
            child: Padding(
              padding: EdgeInsets.all(compact ? 5 : 8),
              child: compact
                  ? Row(
                      children: [
                        attach,
                        Expanded(child: field),
                        send,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        field,
                        Row(children: [attach, const Spacer(), send]),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(ColorScheme scheme, AppStrings s) {
    final hints = <String>[
      s.isZh
          ? '把这个视频转成 H.265 减小体积'
          : 'Transcode this video to H.265 to shrink it',
      s.isZh ? '提取视频里的音频为 MP3' : 'Extract the audio as MP3',
      s.isZh ? '每 2 秒截取一帧图片' : 'Extract a frame every 2 seconds',
    ];
    // 会话级覆盖优先，其次全局配置 —— 让用户一眼看到这段话会由哪个模型回答。
    // 「AI 答非所问」里最常见的一类就是模型选错了，而空状态是唯一能提前告知的位置。
    final provider = _effectiveProvider;
    final model = _effectiveModel;
    final modelLabel = model.isEmpty
        ? (s.isZh ? '未选择模型' : 'No model selected')
        : '$provider · $model';
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isMobilePlatform ? 16 : 20,
          vertical: 16,
        ),
        child: ConstrainedBox(
          // 面板很宽时（桌面 420 / 平板横屏）不让引导文字被拉成一整行
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: isMobilePlatform ? 60 : 52,
                height: isMobilePlatform ? 60 : 52,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withAlpha(90),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.smart_toy_outlined,
                  size: isMobilePlatform ? 28 : 24,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                s.aiChatHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: scheme.outline,
                  fontSize: isMobilePlatform ? 13 : 12,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 10),
              // 当前生效模型
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withAlpha(110),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.memory, size: 12, color: scheme.primary),
                    const SizedBox(width: 5),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        modelLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: isMobilePlatform ? 11.5 : 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              // 示例建议改成等宽整行（左对齐图标 + 两行文案 + 右上箭头）：
              // 旧实现是一排参差的 ActionChip，长短不同的中文会在 380 宽的容器
              // 里各自折成 1~2 行，右缘参差不齐、高度也不一致，整块看着很乱。
              // 整行按钮同时把点击目标从 ~30px 提到 44px，命中率也顺带解决。
              for (final h in hints)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    // 底色与描边直接交给 Material：InkWell 的水波纹是画在 Material
                    // 自身上的，若再套一层带填充色的 Container，波纹会被完全盖住，
                    // 点上去没有任何反馈。
                    color: scheme.surfaceContainerHighest.withAlpha(60),
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: scheme.outlineVariant.withAlpha(110),
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        _ctrl.text = h;
                        _send();
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                        child: Row(
                          children: [
                            Icon(Icons.bolt, size: 16, color: scheme.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                h,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.35,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.north_east,
                              size: 14,
                              color: scheme.outline,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // Invalidate in-flight listings as soon as the list is hidden.
  void _discardHistorySessions() {
    _historyListGeneration++;
    _historySessions = [];
  }

  void _closeHistory() {
    setState(() {
      _historyOpen = false;
      _discardHistorySessions();
    });
  }

  /// Both embedded and external mobile headers toggle this same sidebar.
  Future<void> _toggleHistoryAt() async {
    if (_historyOpen) {
      _closeHistory();
      return;
    }
    if (!isMobilePlatform) {
      setState(() {
        _toolsOpen = false;
        _mobileSidebarPage = _AiMobileSidebarPage.history;
        _discardHistorySessions();
        _historyOpen = true;
      });
      await _loadHistorySessions();
      return;
    }
    await openMobileSidebarPage(_AiMobileSidebarPage.history);
  }

  Future<void> _loadHistorySessions() async {
    if (!_historyOpen || _mobileSidebarPage != _AiMobileSidebarPage.history) {
      return;
    }
    final generation = ++_historyListGeneration;
    bool cancelled() =>
        !mounted ||
        generation != _historyListGeneration ||
        !_historyOpen ||
        _mobileSidebarPage != _AiMobileSidebarPage.history;
    final sessions = await AiChatHistory.listSessions(isCancelled: cancelled);
    if (!cancelled()) setState(() => _historySessions = sessions);
  }

  Future<void> openMobileSidebarPage(_AiMobileSidebarPage page) async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _mobileSidebarPage = page;
      _discardHistorySessions();
      _historyOpen = true;
    });
    if (page == _AiMobileSidebarPage.history) {
      await _loadHistorySessions();
    }
  }

  /// 移动端 AI 侧边栏（task-6）：覆盖整个面板的全高抽屉。
  ///
  /// 旧实现挂在 _buildChatBody 的 Stack 里 —— 高度只有消息区，header 与输入框
  /// 都露在外面；宽度 min(340, 86%) 在 320dp 上只剩 275dp，历史标题 / 工具名
  /// 被截断。现在：
  ///  * 由 _buildExpanded 的顶层 Stack 承载，top/bottom = 0（全高，盖住 header
  ///    与输入框）；
  ///  * 宽度 mobileAiSidebarWidth：最多 400 且占面板 94%；
  ///  * 自带标题 + 关闭 + 分段标签，内容页全部可滚动（历史/工具把操作项做成
  ///    列表尾项，不再用固定 Column 挤压滚动区）。
  Widget _buildMobileSidebar(
    ColorScheme scheme,
    AppStrings strings,
    String cardStyle,
  ) {
    if (!_historyOpen) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              excludeFromSemantics: true,
              onTap: _closeHistory,
              child: ColoredBox(color: scheme.scrim.withAlpha(68)),
            ),
          ),
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: mobileAiSidebarWidth(constraints.maxWidth),
            child: AppCard(
              key: const ValueKey('ai-mobile-sidebar'),
              style: cardStyle,
              radius: 16,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                children: [
                  if (_mobileSidebarPage == _AiMobileSidebarPage.history)
                    _historyHeader(strings, mobile: true)
                  else
                    Row(
                      children: [
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            strings.aiChatTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        IconButton(
                          tooltip: strings.isZh ? '关闭侧栏' : 'Close sidebar',
                          onPressed: _closeHistory,
                          icon: const Icon(Icons.close, size: 19),
                        ),
                      ],
                    ),
                  _buildMobileSidebarTabs(scheme, strings),
                  Expanded(
                    child: switch (_mobileSidebarPage) {
                      _AiMobileSidebarPage.conversation =>
                        _buildCurrentConversationSidebar(scheme, strings),
                      _AiMobileSidebarPage.history => _buildHistoryList(
                        strings,
                        mobile: true,
                      ),
                      _AiMobileSidebarPage.tools => _buildToolsSidebar(
                        scheme,
                        strings,
                      ),
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileSidebarTabs(ColorScheme scheme, AppStrings strings) {
    final labels = strings.isZh
        ? const ['对话', '历史', '工具']
        : const ['Chat', 'History', 'Tools'];
    return Padding(
      key: const ValueKey('ai-mobile-sidebar-tabs'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          for (final page in _AiMobileSidebarPage.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: page == _mobileSidebarPage,
                child: Material(
                  color: page == _mobileSidebarPage
                      ? scheme.secondaryContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => unawaited(openMobileSidebarPage(page)),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Center(
                        child: Text(
                          labels[page.index],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: page == _mobileSidebarPage
                                ? scheme.onSecondaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCurrentConversationSidebar(ColorScheme scheme, AppStrings s) {
    String? latestPrompt;
    for (final message in _messages.reversed) {
      if (message.role == 'user') {
        latestPrompt = message.content;
        break;
      }
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.forum_outlined, size: 36, color: scheme.primary),
          const SizedBox(height: 12),
          Text(
            s.isZh ? '当前对话' : 'Current conversation',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            _messages.isEmpty
                ? (s.isZh ? '尚未开始对话' : 'No messages yet')
                : (s.isZh
                      ? '${_messages.length} 条消息 · $_effectiveModel'
                      : '${_messages.length} messages · $_effectiveModel'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (latestPrompt != null && latestPrompt.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              s.isZh ? '最近提问' : 'Latest prompt',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: 6),
            // 不再 maxLines:5 截断 —— 外层已是可滚动容器，长提问完整可读。
            Text(
              latestPrompt,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _closeHistory,
            icon: const Icon(Icons.chat_bubble_outline),
            label: Text(s.isZh ? '返回当前对话' : 'Return to conversation'),
          ),
        ],
      ),
    );
  }

  /// 移动端历史页：整个页面就是一个 ListView，保存 / 清空作为列表尾项。
  ///
  /// 旧实现是 Column[Expanded(ListView), 保存按钮, 清空按钮]：底部两颗按钮固定
  /// 吃掉高度，小屏 / 大字号时列表可视区被压得很短，且历史标题 maxLines 2 仍
  /// 可能因宽度不足而显示不全。现在侧栏加宽 + 全高 + 单一滚动结构。
  Widget _buildHistoryList(AppStrings strings, {required bool mobile}) {
    if (_historySessions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            strings.isZh ? '暂无历史记录' : 'No history yet',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return ListView.builder(
      key: ValueKey(
        mobile ? 'ai-mobile-history-list' : 'ai-desktop-history-list',
      ),
      padding: mobile
          ? const EdgeInsets.only(bottom: 12)
          : const EdgeInsets.fromLTRB(6, 6, 6, 12),
      itemCount: _historySessions.length,
      itemBuilder: (_, index) => _buildHistorySessionTile(
        _historySessions[index],
        strings,
        mobile: mobile,
      ),
    );
  }

  Widget _buildHistorySidebar(AppStrings strings, String _) {
    if (!_historyOpen) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Reserve room for the dismiss target even in a narrow docked panel.
        final width = math.min(288.0, math.max(0.0, constraints.maxWidth - 24));
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                excludeFromSemantics: true,
                onTap: _closeHistory,
                child: ColoredBox(color: scheme.scrim.withAlpha(60)),
              ),
            ),
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: width,
              // A local opaque Material keeps chat text behind the drawer from
              // showing through and gives selected/hovered tiles their own ink.
              child: Material(
                key: const ValueKey('ai-desktop-history'),
                color: scheme.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(6),
                      child: _historyHeader(strings, mobile: false),
                    ),
                    Divider(height: 1, color: scheme.outlineVariant),
                    Expanded(child: _buildHistoryList(strings, mobile: false)),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _historyHeader(AppStrings strings, {required bool mobile}) {
    final zh = strings.isZh;
    final size = mobile ? 44.0 : 34.0;
    return Row(
      key: ValueKey(
        mobile ? 'ai-mobile-history-heading' : 'ai-desktop-history-heading',
      ),
      children: [
        const SizedBox(width: 8),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              zh ? '历史会话' : 'History',
              style: Theme.of(context).textTheme.titleSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        ScaleMenuButton<VoidCallback>(
          tooltip: zh ? '历史记录操作' : 'History actions',
          icon: Icons.more_horiz,
          size: size,
          menuWidth: 198,
          items: [
            if (!_loading)
              OptionItem(
                () => unawaited(_saveHistoryFromSidebar(strings)),
                zh ? '保存当前会话' : 'Save current chat',
                icon: Icons.save_outlined,
              ),
            if (_historySessions.isNotEmpty)
              OptionItem(
                () => unawaited(_clearChatHistory()),
                zh ? '清空历史' : 'Clear history',
                icon: Icons.delete_outline,
                danger: true,
              ),
          ],
          onSelected: (action) => action(),
        ),
        SizedBox.square(
          dimension: size,
          child: IconButton(
            tooltip: zh ? '关闭历史' : 'Close history',
            padding: EdgeInsets.zero,
            onPressed: _closeHistory,
            icon: const Icon(Icons.close, size: 18),
          ),
        ),
      ],
    );
  }

  Future<void> _saveHistoryFromSidebar(AppStrings strings) async {
    final saved = await _saveCurrentSession();
    await _loadHistorySessions();
    if (!mounted) return;
    showToast(
      context,
      saved == null
          ? (strings.isZh ? '无法保存会话' : 'Could not save session')
          : (strings.isZh ? '会话已保存' : 'Session saved'),
    );
  }

  Future<void> _clearChatHistory() async {
    _historySessionGeneration++;
    _historyListGeneration++;
    await AiChatHistory.clearAll();
    if (!mounted) return;
    setState(() {
      _historyFilePath = null;
      _historyTitleOverride = null;
      _discardHistorySessions();
    });
  }

  List<OptionItem<VoidCallback>> _sessionActions(
    Map<String, dynamic> session,
    AppStrings strings,
  ) => [
    OptionItem(
      () => unawaited(_renameHistorySession(session)),
      strings.isZh ? '重命名' : 'Rename',
      icon: Icons.edit_outlined,
    ),
    OptionItem(
      () => unawaited(_deleteHistorySession(session)),
      strings.isZh ? '删除此对话' : 'Delete chat',
      icon: Icons.delete_outline,
      danger: true,
    ),
  ];

  Widget _buildHistorySessionTile(
    Map<String, dynamic> session,
    AppStrings strings, {
    required bool mobile,
  }) {
    final theme = Theme.of(context);
    final file = session['_file'] as String?;
    final enabled = !_loading && _activeRequest == null;
    final items = enabled && file != null && file.isNotEmpty
        ? _sessionActions(session, strings)
        : const <OptionItem<VoidCallback>>[];
    final model = session['model'] as String? ?? '';
    final selected = file != null && file == _historyFilePath;
    final title =
        session['title'] as String? ??
        (strings.isZh ? '未命名会话' : 'Untitled chat');
    final titleText = Text(
      title,
      maxLines: mobile ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: mobile
          ? theme.textTheme.bodyMedium
          : theme.textTheme.bodyMedium?.copyWith(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? theme.colorScheme.onSecondaryContainer
                  : theme.colorScheme.onSurface,
            ),
    );
    return GestureDetector(
      // The primary action menu matches other application dropdowns.
      onSecondaryTapDown: items.isEmpty
          ? null
          : (details) => unawaited(
              _showSessionContextMenu(items, details.globalPosition),
            ),
      onLongPressStart: items.isEmpty
          ? null
          : (details) => unawaited(
              _showSessionContextMenu(items, details.globalPosition),
            ),
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.only(start: 10, end: 2),
        minVerticalPadding: mobile ? 6 : 8,
        minTileHeight: mobile ? null : 56,
        horizontalTitleGap: mobile ? null : 8,
        dense: mobile ? null : true,
        // Desktop rows stay compact; hovering still reveals the full title.
        title: mobile ? titleText : Tooltip(message: title, child: titleText),
        subtitle: model.isEmpty
            ? null
            : Text(
                model,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: mobile ? null : 11,
                  color: !mobile && selected
                      ? theme.colorScheme.onSecondaryContainer
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
        selected: selected,
        selectedTileColor: theme.colorScheme.secondaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        trailing: ScaleMenuButton<VoidCallback>(
          tooltip: strings.isZh ? '对话操作' : 'Session actions',
          size: mobile ? 44 : 30,
          icon: Icons.more_horiz,
          menuWidth: 188,
          items: items,
          onSelected: (action) => action(),
        ),
        enabled: enabled,
        onTap: enabled
            ? () {
                unawaited(_loadHistorySession(session, strings));
                _closeHistory();
              }
            : null,
      ),
    );
  }

  Future<void> _showSessionContextMenu(
    List<OptionItem<VoidCallback>> items,
    Offset position,
  ) async {
    final theme = Theme.of(context);
    final action = await showAnimatedMenu<VoidCallback>(
      context: context,
      position: position,
      width: 188,
      items: [
        for (final item in items)
          AnimatedMenuEntry(
            value: item.value,
            child: Row(
              children: [
                Icon(
                  item.icon,
                  size: 16,
                  color: item.danger ? theme.colorScheme.error : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.label,
                    style: item.danger
                        ? TextStyle(color: theme.colorScheme.error)
                        : null,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (mounted) action?.call();
  }

  Future<void> _deleteHistorySession(Map<String, dynamic> session) async {
    final file = session['_file'] as String?;
    if (file == null || file.isEmpty) return;
    _historySessionGeneration++;
    _historyListGeneration++;
    await AiChatHistory.deleteSession(file);
    final wasCurrent = _historyFilePath == file;
    if (wasCurrent) {
      // 先断开正在进行的生成：否则流式回调会在清空后的 _messages 上按
      // activeAssistantIdx 赋值（越界 RangeError，且异常不在 _send 的
      // try 里，会变成未捕获异常）。
      if (_loading || _activeRequest != null) _stopGeneration();
      _historyFilePath = null;
      _historyTitleOverride = null;
      if (mounted) {
        setState(() {
          _messages.clear();
          _totalInputTokens = 0;
          _totalOutputTokens = 0;
          _requestHistoryOmittedCount = 0;
          _lastGenSpeed = null;
          _pendingNodes = null;
          _pendingConnections = null;
          _titleGenerated = false;
        });
      }
      widget.onTitleGenerated?.call('');
    }
    await _loadHistorySessions();
    if (!mounted) return;
    showToast(context, widget.strings.isZh ? '对话已删除' : 'Chat deleted');
  }

  /// 重命名单条历史会话：改标题后原地覆盖同一个文件（消息原样回写）。
  Future<void> _renameHistorySession(Map<String, dynamic> session) async {
    final file = session['_file'] as String?;
    if (file == null || file.isEmpty) return;
    final s = widget.strings;
    final ctrl = TextEditingController(text: session['title'] as String? ?? '');
    final title = await showDialog<String>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dialogContext) => AppAlertDialog(
        title: Text(s.isZh ? '重命名对话' : 'Rename chat'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: s.isZh ? '标题' : 'Title'),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(s.isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(ctrl.text.trim()),
            child: Text(s.isZh ? '确定' : 'OK'),
          ),
        ],
      ),
    );
    // 对话框退场动画（~150ms）期间 TextField 仍可能重建，立刻 dispose 会命中
    // 「A TextEditingController was used after being disposed」。
    Future<void>.delayed(const Duration(milliseconds: 300), ctrl.dispose);
    if (!mounted || title == null || title.isEmpty) return;
    // The list only owns metadata. Reload at confirmation time so renaming
    // cannot overwrite the saved body (or cumulative token counts) with empties.
    final entry = await AiChatHistory.loadSession(file);
    if (!mounted || entry == null) return;
    final saved = await AiChatHistory.saveSession(
      title: title,
      provider: (entry['provider'] as String?) ?? _effectiveProvider,
      model: (entry['model'] as String?) ?? _effectiveModel,
      messages: ((entry['messages'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(),
      filePath: file,
      totalInputTokens: (entry['total_in'] as num?)?.toInt(),
      totalOutputTokens: (entry['total_out'] as num?)?.toInt(),
    );
    if (!mounted || saved == null) return;
    if (file == _historyFilePath) {
      // 当前会话：记住新标题，否则下一次自动保存会按首条用户消息重新推导
      // 并原地覆盖（用户的重命名静默丢失）；同时同步顶部标题。
      _historyTitleOverride = title;
      widget.onTitleGenerated?.call(title);
    }
    await _loadHistorySessions();
    if (!mounted) return;
    showToast(context, s.isZh ? '已重命名' : 'Renamed');
  }

  /// 加载一条历史会话到当前面板。
  ///
  /// token 字段用 historyMessage*Tokens 读取：本文件此前保存写
  /// inputTokens/outputTokens、导出用 in/out，两套键互不相认，加载后 token
  /// 统计会归零。现在读取侧同时兼容两套（旧历史文件无需迁移）。
  Future<void> _loadHistorySession(
    Map<String, dynamic> summary,
    AppStrings s,
  ) async {
    final file = summary['_file'] as String?;
    if (file == null || file.isEmpty || _loading || _activeRequest != null)
      return;
    final generation = ++_historySessionGeneration;
    final entry = await AiChatHistory.loadSession(file);
    if (!mounted ||
        generation != _historySessionGeneration ||
        _loading ||
        _activeRequest != null) {
      return;
    }
    if (entry == null) {
      showToast(context, s.isZh ? '无法读取会话' : 'Could not load session');
      return;
    }
    final msgs = ((entry['messages'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>();
    _historyFilePath = entry['_file'] as String?;
    // 换会话了：上一个会话的手动标题不能带过来。
    _historyTitleOverride = entry['title'] as String?;
    setState(() {
      _requestHistoryOmittedCount = 0;
      _messages.clear();
      _messages.addAll(
        msgs.map((mm) {
          return (
            role: (mm['role'] as String?) ?? 'assistant',
            content: (mm['content'] as String?) ?? '',
            inputTokens: historyMessageInputTokens(mm),
            outputTokens: historyMessageOutputTokens(mm),
            blocks: (mm['blocks'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .toList(),
          );
        }),
      );
      _sessionProvider = (entry['provider'] as String?) ?? _sessionProvider;
      _sessionModel = (entry['model'] as String?) ?? _sessionModel;
      // 恢复 token 统计：优先用保存时的会话累计值（多轮工具调用 / 续写轮的
      // 消耗只体现在累计值里）；旧会话文件没有该字段时回退按消息求和。
      final storedIn = (entry['total_in'] as num?)?.toInt();
      final storedOut = (entry['total_out'] as num?)?.toInt();
      if (storedIn != null || storedOut != null) {
        _totalInputTokens = storedIn ?? 0;
        _totalOutputTokens = storedOut ?? 0;
      } else {
        _totalInputTokens = 0;
        _totalOutputTokens = 0;
        for (final m in _messages) {
          _totalInputTokens += m.inputTokens ?? 0;
          _totalOutputTokens += m.outputTokens ?? 0;
        }
      }
    });
    _scrollToBottom();
  }

  /// 保存当前会话到历史。已有文件时原地覆盖，避免每轮自动保存都新建一份。
  ///
  /// 修复：
  ///  * token 键统一为 `in`/`out`（与 exportMessages / importMessages 一致，
  ///    读取侧 historyMessage*Tokens 兼容旧键），避免独立窗口交接丢 token；
  ///  * 生成中不落盘（避免把半截流式占位写进历史），并过滤空 assistant 占位；
  ///  * 保存动作发生在 _send 的 finally（生成已结束）以及用户手动保存时。
  Future<String?> _saveCurrentSession() async {
    if (_savingHistory) return _historyFilePath;
    // 生成还在进行时不保存：此时 assistant 气泡是流式中的半成品。
    if (_loading) return _historyFilePath;
    // 过滤空 assistant 占位（停止/异常路径可能残留），但保留有 blocks 的
    // 工具结果消息（content 可能为空，blocks 不为空）。
    final persistable =
        <
          ({
            String role,
            String content,
            int? inputTokens,
            int? outputTokens,
            List<Map<String, dynamic>>? blocks,
          })
        >[];
    for (final m in _messages) {
      if (!shouldPersistHistoryMessage(
        role: m.role,
        content: m.content,
        blocks: m.blocks,
      )) {
        continue;
      }
      persistable.add(m);
    }
    final userMsgs = persistable.where((m) => m.role == 'user').toList();
    if (userMsgs.isEmpty) return null;
    final title = userMsgs.first.content.replaceAll(RegExp(r'\s+'), ' ').trim();
    // 用户手动重命名过就不要再推导（否则原地覆盖会把新标题改回去）。
    final t =
        _historyTitleOverride ??
        (title.isEmpty
            ? (userMsgs.first.blocks?.firstOrNull?['name'] as String? ??
                  'Attachments')
            : (title.length > 24 ? '${title.substring(0, 24)}…' : title));
    _savingHistory = true;
    try {
      final path = await AiChatHistory.saveSession(
        title: t,
        provider: _effectiveProvider,
        model: _effectiveModel,
        messages: persistable
            .map(
              (m) => {
                'role': m.role,
                'content': m.content,
                // 统一新键；_loadHistorySession / importMessages 读取时兼容旧键。
                'in': m.inputTokens,
                'out': m.outputTokens,
                'blocks': m.blocks,
              },
            )
            .toList(),
        filePath: _historyFilePath,
        // 会话级累计用量：消息里的 in/out 只是最后一轮，重开统计会变少。
        totalInputTokens: _totalInputTokens,
        totalOutputTokens: _totalOutputTokens,
      );
      if (path != null) _historyFilePath = path;
      return path;
    } finally {
      _savingHistory = false;
    }
  }

  /// 工具侧边栏：列出全部工具，点击插入模板到输入框。
  /// 插入模板本身不需要任何权限（权限只约束 AI 自动执行时是否放行），
  /// 因此工具始终可点击；若对应权限未开启，仅显示一个小锁标记提示。
  /// 工具侧边栏（桌面内联 / 移动端全高侧栏共用）。
  ///
  /// task-6 起改成**单一 ListView**：原来的 Column[固定 header + Expanded(ListView)
  /// + 固定 footer] 在小屏 / 大字号下把列表可视高度压得很短；现在 header 与
  /// footer 都是列表项，整块内容一起滚动。
  ///
  /// 移动端每行显示「名称 + 简短说明（t.desc，最多 2 行）」：此前窄侧栏里只剩
  /// 一个 11-12px 的名称，工具一多就分不清；桌面保持单行名称，观感不变。
  Widget _buildToolsSidebar(ColorScheme scheme, AppStrings s) {
    final cfg = context.read<AppState>().config;
    return ListView(
      key: const ValueKey('ai-tools-list'),
      padding: const EdgeInsets.only(bottom: 8),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(isMobilePlatform ? 12 : 12, 8, 12, 4),
          child: Row(
            children: [
              Text(
                s.isZh ? '工具' : 'Tools',
                style: TextStyle(
                  fontSize: isMobilePlatform ? 12 : 11,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
              const Spacer(),
              Text(
                '${_toolTemplates.length}',
                style: TextStyle(
                  fontSize: isMobilePlatform ? 10 : 9,
                  color: scheme.outline,
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: scheme.outlineVariant.withAlpha(40)),
        for (final t in _toolTemplates) _buildToolRow(t, cfg, scheme, s),
        Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            // 移动端补一句「长按禁用」：这是个隐藏手势，不写出来没人会发现
            isMobilePlatform
                ? (s.isZh
                      ? '点击插入 · 长按禁用'
                      : 'Tap to insert · long-press to disable')
                : (s.isZh ? '点击工具插入到输入框' : 'Tap a tool to insert'),
            style: TextStyle(
              fontSize: isMobilePlatform ? 10 : 9,
              color: scheme.outline,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  /// 单个工具行：状态图标 + 名称 +（移动端）简短说明 + 禁用/权限标记。
  Widget _buildToolRow(
    ({String name, String desc, String template, bool needsPath}) t,
    AppConfig cfg,
    ColorScheme scheme,
    AppStrings s,
  ) {
    // 该工具是否属于只读/写操作（仅用于权限提示，不阻断插入）
    final readOnly =
        t.name == 'list_directory' ||
        t.name == 'read_file_info' ||
        t.name == 'probe_video' ||
        t.name == 'pick_file' ||
        t.name == 'list_nodes' ||
        t.name == 'list_connections' ||
        t.name == 'get_node_types' ||
        t.name == 'list_tasks';
    final needsWrite =
        t.name == 'clear_all' ||
        t.name == 'undo' ||
        t.name == 'redo' ||
        t.name == 'save' ||
        t.name == 'modify_node' ||
        t.name == 'add_node' ||
        t.name == 'delete_node' ||
        t.name == 'connect_nodes' ||
        t.name == 'disconnect_nodes' ||
        t.name == 'cancel_tasks' ||
        t.name == 'error_check' ||
        t.name == 'ask_user';
    final permitted = readOnly
        ? cfg.aiReadAccess
        : (needsWrite ? cfg.aiWriteAccess : true);
    final isDisabled = _disabledTools.contains(t.name);
    // 提示文案要跟着输入方式走：移动端没有右键
    final String enableHint = isMobilePlatform
        ? (s.isZh ? '长按可启用' : 'long-press to enable')
        : (s.isZh ? '右键可启用' : 'right-click to enable');
    final double rowFont = isMobilePlatform ? 12 : 11;
    return Tooltip(
      message:
          (isDisabled
              ? (s.isZh ? '已禁用 - $enableHint' : 'Disabled - $enableHint')
              : '${t.desc}\n${t.template}') +
          (permitted
              ? ''
              : '\n⚠ ${s.isZh ? 'AI 自动执行需要开启相应权限' : 'AI auto-execution needs permission'} (设置→AI)'),
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        // 右键：禁用 / 启用 该工具
        onSecondaryTap: () => _toggleToolEnabled(t.name, s),
        // 移动端没有右键 —— 长按是同一个入口。原实现下这个功能在手机上
        // 完全不可达（工具列表里却会显示「已禁用」的划线与状态图标）。
        onLongPress: isMobilePlatform
            ? () => _toggleToolEnabled(t.name, s)
            : null,
        onTap: isDisabled
            ? null
            : () {
                // 点击插入模板到输入框并聚焦
                final cur = _ctrl.selection;
                final text = _ctrl.text;
                final start = cur.isValid ? cur.start : text.length;
                final next =
                    text.substring(0, start) +
                    t.template +
                    text.substring(start);
                _ctrl.value = TextEditingValue(
                  text: next,
                  selection: TextSelection.collapsed(
                    offset: start + t.template.length,
                  ),
                );
                if (isMobilePlatform) {
                  _closeHistory();
                }
              },
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: isMobilePlatform ? 12 : 10,
            vertical: isMobilePlatform ? 8 : 7,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  // 每个工具只显示一个状态图标：禁用→block，只读→visibility，可写→build。
                  Icon(
                    isDisabled
                        ? Icons.block
                        : (readOnly
                              ? Icons.visibility_outlined
                              : Icons.build_outlined),
                    size: isMobilePlatform ? 15 : 13,
                    color: isDisabled
                        ? scheme.error.withAlpha(180)
                        : scheme.primary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: rowFont,
                        color: isDisabled
                            ? scheme.outline.withAlpha(90)
                            : scheme.onSurface,
                        fontWeight: FontWeight.w500,
                        decoration: isDisabled
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  ),
                  if (isDisabled)
                    Icon(
                      Icons.block,
                      size: isMobilePlatform ? 12 : 10,
                      color: scheme.error.withAlpha(160),
                    )
                  else if (!permitted)
                    Tooltip(
                      message: s.isZh
                          ? 'AI 自动执行需要权限 (设置→AI)'
                          : 'Needs permission (Settings→AI)',
                      child: Icon(
                        Icons.lock_outline,
                        size: isMobilePlatform ? 12 : 10,
                        color: scheme.outline.withAlpha(70),
                      ),
                    ),
                ],
              ),
              // 移动端第二行：简短说明。旧版只有名称，用户反馈「文字显示不全/
              // 分不清工具」；说明最多两行，超出省略，行高与触控目标保持可点。
              if (isMobilePlatform && t.desc.isNotEmpty) ...[
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.only(left: 22),
                  child: Text(
                    t.desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.35,
                      color: isDisabled
                          ? scheme.outline.withAlpha(90)
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 单条消息气泡。
  ///
  /// [showAvatar] 由调用方按「是否与上一条同角色」传入：同角色的后续消息不再
  /// 重复画头像（改为等宽占位），移动端窄屏上一屏内能少掉一半头像。
  /// [gapAfter] 同理按「是否还有同角色的下一条」收窄间距，形成消息分组。
  /// 助手消息统一左对齐，并留出与普通气泡相同的头像列；工作流卡片不再
  /// 独占整行。用户消息靠右、助手消息靠左，形成稳定的非对称对话节奏。
  Widget _assistantEnvelope(Widget child, ColorScheme scheme) {
    if (widget.mobileSheet) {
      return SizedBox(width: double.infinity, child: child);
    }
    const avatarR = 14.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: avatarR,
          backgroundColor: scheme.primaryContainer,
          child: Icon(Icons.smart_toy, size: avatarR, color: scheme.primary),
        ),
        const SizedBox(width: 8),
        Flexible(flex: 4, child: child),
        const Spacer(),
      ],
    );
  }

  Widget _buildMessage(
    ({
      String role,
      String content,
      int? inputTokens,
      int? outputTokens,
      List<Map<String, dynamic>>? blocks,
    })
    msg,
    ColorScheme scheme, {
    bool showAvatar = true,
    double gapAfter = 10,
  }) {
    final isUser = msg.role == 'user';
    // 移动端正文与气泡整体放大一档：12px 正文 + 28px 头像在手机上偏小，
    // 中文长段落读起来吃力（桌面端维持原尺寸，观感逐像素不变）。
    final mobile = widget.mobileSheet;
    // 正文基准固定为移动端 13 / 桌面端 12（原先取 bodyMedium = 14，
    // 用户反馈「AI 输出的字太大」）；系统字号缩放仍由 MediaQuery 生效。
    final fs = isMobilePlatform ? 13.0 : 12.0;
    final messageStyle =
        (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
          fontSize: fs,
        );
    const avatarR = 14.0;
    // 头像列宽（直径 + 与气泡的 8px 间隙），同组后续消息用它占位。
    final avatarSlot = mobile ? 0.0 : avatarR * 2 + 8;
    // 气泡圆角：靠头像那一角收小（聊天气泡的通用语言）。四个角一律 12 时，
    // 一组对话看上去像几块并列的卡片，方向感全靠头像硬撑。
    const Radius rTail = Radius.circular(4);
    final Radius rBig = Radius.circular(
      MobileVisualTheme.of(context).bubbleRadius(isMobilePlatform ? 15 : 14),
    );
    final BorderRadius bubbleRadius = isUser
        ? BorderRadius.only(
            topLeft: rBig,
            topRight: showAvatar ? rTail : rBig,
            bottomLeft: rBig,
            bottomRight: rBig,
          )
        : BorderRadius.only(
            topLeft: showAvatar ? rTail : rBig,
            topRight: rBig,
            bottomLeft: rBig,
            bottomRight: rBig,
          );
    Widget bodyWidget;
    if (!isUser && msg.content.startsWith('[ASK_USER]')) {
      final raw = msg.content.substring(10);
      final pipe = raw.indexOf('|');
      final question = pipe >= 0 ? raw.substring(0, pipe) : raw;
      final options = pipe >= 0
          ? raw.substring(pipe + 1).split(',')
          : <String>[];
      bodyWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(
            question,
            style: TextStyle(
              fontSize: fs,
              color: scheme.onSurface,
              height: 1.5,
            ),
          ),
          if (options.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: options
                  .map(
                    (opt) => ActionChip(
                      label: Text(
                        opt.trim(),
                        style: TextStyle(fontSize: fs - 1),
                      ),
                      // 移动端把选项做成胶囊 + 更大触摸区：这些是 AI 主动提问的
                      // 「快捷回答」，点错一次就要重来，27px 的行高太容易误触。
                      shape: const StadiumBorder(),
                      side: BorderSide(
                        color: scheme.outlineVariant.withAlpha(120),
                      ),
                      labelPadding: EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: isMobilePlatform ? 4 : 0,
                      ),
                      materialTapTargetSize: isMobilePlatform
                          ? MaterialTapTargetSize.padded
                          : MaterialTapTargetSize.shrinkWrap,
                      onPressed: () {
                        _ctrl.text = opt.trim();
                        _send();
                      },
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
      );
    } else if (!isUser && msg.blocks != null && msg.blocks!.isNotEmpty) {
      bodyWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: msg.blocks!.map((b) => _buildBlock(b, scheme)).toList(),
      );
    } else {
      bodyWidget = isUser
          ? SelectableText(
              msg.content,
              style: messageStyle.copyWith(
                color: scheme.onSecondaryContainer,
                height: 1.5,
              ),
            )
          : _buildAssistantContent(msg.content, scheme);
    }
    if (isUser && AiChatAttachments.fromBlocks(msg.blocks).isNotEmpty) {
      bodyWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          bodyWidget,
          _attachmentChips(AiChatAttachments.fromBlocks(msg.blocks)),
        ],
      );
    }
    // 占位只替代头像本身；下面仍会统一添加头像与气泡间距。
    const avatarGap = SizedBox(width: avatarR * 2);
    return Padding(
      padding: EdgeInsets.only(bottom: gapAfter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: double.infinity,
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 桌面端面板可能非常宽（独立窗口 / 大屏）。纯按比例取 80% 会让
                // 正文每行长度失控（用户反馈「PC 端会话过宽」），这里再压一个
                // 可读行宽上限：860 逻辑像素约等于 60~70 个中文字符 / 90 个西文
                // 字符，接近排版惯例（45~75 字符/行）。
                const desktopBubbleCap = 860.0;
                // 移动端放宽到 86%：80% 在 360 宽的弹层上只剩 ~258px，
                // 中文长段落被折成一根窄柱，纵向拉得很长；86% 能少折 1~2 行。
                final proportional =
                    math.max(0.0, constraints.maxWidth - avatarSlot) *
                    (mobile ? (isUser ? 0.90 : 1) : 0.8);
                final maxBubbleWidth = mobile
                    ? proportional
                    : math.min(proportional, desktopBubbleCap);
                final bubble = ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isMobilePlatform ? 13 : 12,
                      vertical: isMobilePlatform ? 9 : 8,
                    ),
                    decoration: BoxDecoration(
                      color: isUser
                          ? scheme.secondaryContainer
                          : scheme.surfaceContainerHigh,
                      borderRadius: bubbleRadius,
                    ),
                    child: bodyWidget,
                  ),
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!mobile && !isUser) ...[
                      if (showAvatar)
                        CircleAvatar(
                          radius: avatarR,
                          backgroundColor: scheme.surfaceContainerHighest,
                          child: Icon(
                            Icons.smart_toy,
                            size: avatarR,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      else
                        avatarGap,
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Align(
                        alignment: isUser
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: bubble,
                      ),
                    ),
                    if (!mobile && isUser) ...[
                      const SizedBox(width: 8),
                      if (showAvatar)
                        CircleAvatar(
                          radius: avatarR,
                          backgroundColor: scheme.primary,
                          child: Icon(
                            Icons.person,
                            size: avatarR,
                            color: scheme.onPrimary,
                          ),
                        )
                      else
                        avatarGap,
                    ],
                  ],
                );
              },
            ),
          ),
          if (!isUser &&
              msg.inputTokens != null &&
              msg.content.trim().isNotEmpty)
            Padding(
              // 与气泡左缘对齐：头像列（直径+间隙）+ 8px 气泡内边距
              padding: EdgeInsets.only(left: avatarSlot, top: 3),
              child: Text(
                '${msg.inputTokens}+${msg.outputTokens}=${(msg.inputTokens ?? 0) + (msg.outputTokens ?? 0)} tokens',
                style: TextStyle(
                  fontSize: isMobilePlatform ? 10 : 9,
                  color: scheme.outline,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 按主题关键色缓存的 Markdown 样式（主题不变即复用同一实例）。
  MarkdownStyleSheet _markdownStyle(ColorScheme scheme) {
    final body =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final key = (scheme, body);
    if (_mdStyleKey != key) {
      _mdStyleKey = key;
      // 正文基准字号：移动端比桌面端大一档（12 → 13）。助手回复的主体是
      // Markdown，字号全写死 12 时手机上正文偏小，而标题比它大 2~4px 又显得
      // 层级过陡。这里改成相对基准，两端层级比例一致。
      // 该值只依赖 isMobilePlatform（进程内恒定），因此不必进缓存键。
      final fs = isMobilePlatform ? 13.0 : 12.0;
      _mdStyle = MarkdownStyleSheet(
        p: body.copyWith(fontSize: fs, color: scheme.onSurface, height: 1.5),
        h1: body.copyWith(
          fontSize: fs + 4,
          fontWeight: FontWeight.w700,
          color: scheme.primary,
          height: 1.3,
        ),
        h2: body.copyWith(
          fontSize: fs + 3,
          fontWeight: FontWeight.w700,
          color: scheme.primary,
          height: 1.3,
        ),
        h3: body.copyWith(
          fontSize: fs + 2,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          height: 1.3,
        ),
        h4: body.copyWith(
          fontSize: fs + 1,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          height: 1.3,
        ),
        listBullet: body.copyWith(fontSize: fs, color: scheme.primary),
        blockquote: body.copyWith(
          fontSize: fs,
          color: scheme.onSurfaceVariant,
          fontStyle: FontStyle.italic,
          height: 1.5,
        ),
        blockquoteDecoration: BoxDecoration(
          color: scheme.primaryContainer.withAlpha(40),
          border: Border(
            left: BorderSide(color: scheme.primary.withAlpha(180), width: 3),
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        blockquotePadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 4,
        ),
        code: body.copyWith(
          fontSize: fs - 1,
          color: scheme.primary,
          backgroundColor: scheme.surfaceContainerHighest,
          fontFamily: AppTheme.monoFont,
        ),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withAlpha(80),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant.withAlpha(60)),
        ),
        a: body.copyWith(
          fontSize: fs,
          color: scheme.primary,
          decoration: TextDecoration.underline,
          decorationColor: scheme.primary.withAlpha(120),
        ),
        strong: body.copyWith(
          fontSize: fs,
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
        em: body.copyWith(
          fontSize: fs,
          color: scheme.onSurface,
          fontStyle: FontStyle.italic,
        ),
        tableHead: body.copyWith(
          fontSize: fs - 1,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
        tableBody: body.copyWith(fontSize: fs - 1, color: scheme.onSurface),
        tableBorder: TableBorder.all(
          color: scheme.outlineVariant.withAlpha(80),
        ),
        // 根因（宽表格被裁切）：FlexColumnWidth 会把表格强行压进气泡宽度，
        // 列一多/单元格里是 URL 这类长 token 时，Table 没有横向滚动、内容只能
        // 溢出被裁。flutter_markdown_plus 的 builder 只在 columnWidth 是
        // FixedColumnWidth / IntrinsicColumnWidth 时才给 <table> 套横向
        // SingleChildScrollView（见其 builder.dart 的 table 分支）；
        // IntrinsicColumnWidth 让列按内容定宽，宽表格因此**只在表格局部**可
        // 横向滚动，普通段落仍正常换行（不会把整条消息变成横向滚动）。
        // 代码块（pre）在 flutter_markdown_plus 1.0.12 里本来就是横向滚动 +
        // Scrollbar，无需再包一层。
        tableColumnWidth: const IntrinsicColumnWidth(),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: scheme.outlineVariant.withAlpha(80)),
          ),
        ),
      );
    }
    return _mdStyle!;
  }

  /// 渲染助手回复：把 [TOOL_CALL:...] 标记转成可视的工具调用块，其余为 Markdown。

  Widget _buildAssistantContent(String content, ColorScheme scheme) {
    final toolRe = RegExp(r'\[TOOL_CALL:([^\]]+)\]');
    final matches = toolRe.allMatches(content).toList();
    final mdStyle = _markdownStyle(scheme);
    Widget markdownBody(String data) =>
        MarkdownBody(data: data, selectable: true, styleSheet: mdStyle);
    if (matches.isEmpty) return markdownBody(content);
    // 与 _markdownStyle 的正文基准保持一致（移动端大一档）
    final double bodyFs = isMobilePlatform ? 13 : 12;
    // 有工具调用：拆成 [文本, 工具块, 文本, ...] 交替
    final children = <Widget>[];
    var last = 0;
    for (final m in matches) {
      if (m.start > last) {
        final text = content.substring(last, m.start).trim();
        if (text.isNotEmpty) {
          children.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SelectableText(
                text,
                style: TextStyle(
                  fontSize: bodyFs,
                  color: scheme.onSurface,
                  height: 1.5,
                ),
              ),
            ),
          );
        }
      }
      final parts = m.group(1)!.split('|');
      final tool = parts[0];
      final argsText = parts.length > 1 ? parts.sublist(1).join(' | ') : '';
      children.add(
        _buildBlock({
          'type': 'tool_use',
          'name': tool,
          'input': {'args': argsText},
        }, scheme),
      );
      last = m.end;
    }
    final tail = content.substring(last).trim();
    if (tail.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: SelectableText(
            tail,
            style: TextStyle(
              fontSize: bodyFs,
              color: scheme.onSurface,
              height: 1.5,
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  /// 过程块入口：text 走 Markdown，thinking 走思考条，tool_use / tool_result
  /// 走工具卡片。真正的「配对」发生在 _buildProcessWidgets（它能看到同一段
  /// assistant 消息里的全部块）；这里只处理单个块（文本协议 [TOOL_CALL:] 与
  /// 老历史落单的工具结果都会走到这条路径）。
  Widget _buildBlock(Map<String, dynamic> block, ColorScheme scheme) {
    final type = block['type'] as String? ?? 'text';
    if (type == 'text') {
      // 正文块也必须走 Markdown 渲染：assistant 消息为了跨轮保留 tool_use
      // 结构会带 blocks（thinking / text / tool_use），若这里退回 SelectableText，
      // 带 blocks 的回复就会丢掉标题/列表/表格/代码块，宽表格的横向滚动修复
      // 也会失效。
      return _buildAssistantContent(block['text'] as String? ?? '', scheme);
    }
    if (type == 'thinking') return _buildThinkingBlock(block, scheme);
    if (type == 'tool_use' || type == 'tool_result') {
      return _buildToolCard(
        use: type == 'tool_use' ? block : null,
        result: type == 'tool_result' ? block : null,
        scheme: scheme,
      );
    }
    // 未知块：保持等宽纯文本兜底，别把整条消息渲染崩掉。
    return _ProcessTile(
      icon: Icons.info_outline,
      accent: scheme.outline,
      title: type,
      child: SelectableText(
        block.toString(),
        style: TextStyle(
          fontSize: isMobilePlatform ? 12 : 11,
          height: 1.45,
          fontFamily: AppTheme.monoFont,
          color: scheme.onSurface.withAlpha(190),
        ),
      ),
    );
  }

  /// 把一段连续 assistant 消息里的「过程块」拍平并配对。
  ///
  /// 关键点：tool_use 与它的 tool_result 在 UI 里是**两条消息**（工具结果各占
  /// 一条，带 toolCallId），所以配对必须跨消息做；按 toolCallId 匹配，老历史
  /// 没有 id 时退化成「紧随其后的第一个 tool_result」。
  List<Widget> _buildProcessWidgets({
    required int start,
    required int end,
    required ColorScheme scheme,
  }) {
    final flat = <Map<String, dynamic>>[];
    for (var j = start; j < end; j++) {
      for (final block
          in _messages[j].blocks ?? const <Map<String, dynamic>>[]) {
        final type = block['type'] as String? ?? 'text';
        if (type == 'text' || type == 'attachment') continue;
        flat.add(block);
      }
    }
    final consumed = <int>{};
    final widgets = <Widget>[];
    for (var i = 0; i < flat.length; i++) {
      if (consumed.contains(i)) continue;
      final block = flat[i];
      final type = block['type'] as String? ?? 'text';
      if (type == 'thinking') {
        widgets.add(_buildThinkingBlock(block, scheme));
        continue;
      }
      if (type == 'tool_use') {
        final id = block['id'] as String?;
        int? resultIdx;
        for (var k = i + 1; k < flat.length; k++) {
          if (consumed.contains(k)) continue;
          if (flat[k]['type'] != 'tool_result') continue;
          final resultId = flat[k]['toolCallId'] as String?;
          // 有 id 时严格匹配；任一侧缺 id（老历史 / 文本协议）则接受最近一条。
          if (id != null && resultId != null && resultId != id) continue;
          resultIdx = k;
          break;
        }
        if (resultIdx != null) consumed.add(resultIdx);
        widgets.add(
          _buildToolCard(
            use: block,
            result: resultIdx == null ? null : flat[resultIdx],
            scheme: scheme,
          ),
        );
        continue;
      }
      if (type == 'tool_result') {
        // 落单的工具结果（老历史没有 tool_use 块）：单独一张卡。
        widgets.add(_buildToolCard(use: null, result: block, scheme: scheme));
        continue;
      }
      widgets.add(_buildBlock(block, scheme));
    }
    return widgets;
  }

  /// 思考块：**靠左、限宽**的紧凑折叠条。
  ///
  /// 旧实现是全宽 ExpansionTile：和工具卡片并排时整行都被「思考」占满，视觉上
  /// 像卡住不动（用户反馈「折叠后宽度也比较大」+「看着像卡死」）。现在折叠
  /// 标题只有「图标 + 思考 + 耗时」，宽度随内容收缩（上限 480），生成中默认
  /// 展开（能实时看到思考在动），结束后自动收回。
  Widget _buildThinkingBlock(Map<String, dynamic> block, ColorScheme scheme) {
    final s = widget.strings;
    final body = block['thinking'] as String? ?? '';
    final durationMs = (block['durationMs'] as num?)?.toInt();
    return _ProcessTile(
      icon: Icons.psychology_outlined,
      accent: scheme.primary,
      title: s.isZh ? '思考' : 'Thinking',
      trailing: durationMs == null ? null : _formatProcessDuration(durationMs),
      initiallyExpanded: _loading,
      maxWidth: 480,
      maxBodyHeight: isMobilePlatform ? 220 : 160,
      child: SelectableText(
        body,
        style: TextStyle(
          fontSize: isMobilePlatform ? 12 : 11,
          height: 1.45,
          fontFamily: AppTheme.monoFont,
          color: scheme.onSurface.withAlpha(190),
        ),
      ),
    );
  }

  /// 工具卡片：把 tool_use 与紧随其后的 tool_result 合并成一张卡。
  ///
  /// 旧实现是两块各自独立的 ExpansionTile：tool_use 只显示一坨静态 JSON、
  /// 完全没有运行状态，和思考块并排时整段看着像卡死。现在：
  ///  * 运行中 → 小 spinner + 「执行中」；
  ///  * 完成 → ✓ / ✗ + 耗时；
  ///  * 默认折叠，展开才看参数与结果（运行中默认展开，方便看正在干什么）。
  Widget _buildToolCard({
    Map<String, dynamic>? use,
    Map<String, dynamic>? result,
    required ColorScheme scheme,
  }) {
    final s = widget.strings;
    final name = (use?['name'] ?? result?['name'] ?? 'tool').toString();
    final args = use?['input'];
    final resultText = result?['content']?.toString() ?? '';
    final running = result == null && _loading;
    final failed =
        result != null &&
        (resultText.startsWith('Error:') ||
            resultText.startsWith('Blocked:') ||
            (result['isError'] as bool? ?? false));
    final durationMs = (result?['durationMs'] as num?)?.toInt();
    final status = running
        ? (s.isZh ? '执行中' : 'Running')
        : (failed ? (s.isZh ? '失败' : 'Failed') : (s.isZh ? '完成' : 'Done'));
    final accent = running
        ? scheme.primary
        : (failed ? scheme.error : scheme.outline);
    final fs = isMobilePlatform ? 12.0 : 11.0;
    final hasArgs = args is Map && args.isNotEmpty;
    return _ProcessTile(
      accent: accent,
      icon: Icons.handyman_outlined,
      title: '$name · $status',
      trailing: durationMs == null ? null : _formatProcessDuration(durationMs),
      leading: running
          ? SizedBox(
              width: 11,
              height: 11,
              child: AppCircularProgressIndicator(
                strokeWidth: 1.5,
                color: accent,
              ),
            )
          : Icon(
              failed ? Icons.close_rounded : Icons.check_rounded,
              size: 13,
              color: accent,
            ),
      initiallyExpanded: running,
      maxWidth: 520,
      maxBodyHeight: isMobilePlatform ? 220 : 180,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasArgs) ...[
            Text(
              s.isZh ? '参数' : 'Arguments',
              style: TextStyle(fontSize: fs - 1, color: scheme.outline),
            ),
            const SizedBox(height: 2),
            SelectableText(
              const JsonEncoder.withIndent('  ').convert(args),
              style: TextStyle(
                fontSize: fs,
                height: 1.45,
                fontFamily: AppTheme.monoFont,
                color: scheme.onSurface.withAlpha(190),
              ),
            ),
          ],
          if (resultText.isNotEmpty) ...[
            if (hasArgs) const SizedBox(height: 6),
            Text(
              s.isZh ? '结果' : 'Result',
              style: TextStyle(fontSize: fs - 1, color: scheme.outline),
            ),
            const SizedBox(height: 2),
            SelectableText(
              resultText,
              style: TextStyle(
                fontSize: fs,
                height: 1.45,
                fontFamily: AppTheme.monoFont,
                color: failed ? scheme.error : scheme.onSurface.withAlpha(190),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 过程耗时文案：<1s 用毫秒，否则一位小数的秒。
  static String _formatProcessDuration(int ms) =>
      ms >= 1000 ? '${(ms / 1000).toStringAsFixed(1)}s' : '${ms}ms';
}

/// 「过程条目」的紧凑折叠条（思考块 / 工具卡片共用）。
///
/// 为什么不用 ExpansionTile：它由 ListTile 派生，标题行会被强制拉满宿主宽度
/// （用户反馈「思考过程折叠后宽度也比较大」），而且默认带 ListTile 的 16px
/// 左右内边距与 56px 最小高度，两条并排就显得又宽又空。
///
/// 这里自己画一条 28~32px 高的圆角行：左图标、中间标题、右侧状态/耗时、最右
/// 展开箭头；整条**靠左收缩**（Align + maxWidth），点一下展开内容，内容区自带
/// 滚动与高度上限，长 JSON / 长思考都不会把气泡撑爆。
class _ProcessTile extends StatefulWidget {
  const _ProcessTile({
    required this.icon,
    required this.title,
    required this.accent,
    required this.child,
    this.leading,
    this.trailing,
    this.initiallyExpanded = false,
    this.maxWidth = 520,
    this.maxBodyHeight = 180,
  });

  final IconData icon;
  final String title;
  final Color accent;
  final Widget child;

  /// 覆盖左侧图标（运行中用 spinner，完成用 ✓ / ✗）。
  final Widget? leading;

  /// 右侧文字（耗时 / 状态）。
  final String? trailing;

  final bool initiallyExpanded;

  /// 折叠行与展开内容的最大宽度：让整块靠左收缩，而不是占满整行。
  final double maxWidth;

  /// 展开内容的最大高度（超出内部滚动）。
  final double maxBodyHeight;

  @override
  State<_ProcessTile> createState() => _ProcessTileState();
}

class _ProcessTileState extends State<_ProcessTile> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  void didUpdateWidget(covariant _ProcessTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从「运行中」变「已完成」时自动收回：完成后的过程不该继续占满屏幕。
    if (oldWidget.initiallyExpanded && !widget.initiallyExpanded && _expanded) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final double fs = isMobilePlatform ? 13 : 12;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                button: true,
                expanded: _expanded,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Container(
                    constraints: BoxConstraints(
                      minHeight: isMobilePlatform ? 32 : 28,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withAlpha(60),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: scheme.outlineVariant.withAlpha(60),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        widget.leading ??
                            Icon(widget.icon, size: 13, color: widget.accent),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: fs - 1,
                              color: widget.accent,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ),
                        if (widget.trailing != null) ...[
                          const SizedBox(width: 6),
                          Text(
                            widget.trailing!,
                            style: TextStyle(
                              fontSize: fs - 3,
                              color: scheme.outline,
                            ),
                          ),
                        ],
                        const SizedBox(width: 2),
                        Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 14,
                          color: scheme.outline,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_expanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: widget.maxBodyHeight,
                    ),
                    child: SingleChildScrollView(child: widget.child),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「写入格式」选择器：旧版 JSON / 新版模块化二进制。
///
/// 自己持有选中态并把结果回调出去 —— 它出现在导出对话框（独立路由）里，
/// 页面的 setState 不会重建对话框，所以选中高亮必须由它自己维护。
/// 导出配置对话框的返回值。
class _ExportDialogResult {
  const _ExportDialogResult({
    required this.description,
    required this.encrypted,
    required this.password,
    required this.encryptAlgo,
  });

  final String description;
  final bool encrypted;
  final String password;
  final int encryptAlgo;
}

/// 导出配置对话框（写入格式 + 介绍 + 加密）。
///
/// 加密仅在「新版 (Beta)」下可开：旧版格式结构上没有任何位置存放加密字段，
/// 协议层也会拒收"旧版 + 加密"（规范 §10）。导出侧必须二次确认口令 ——
/// 打错一个字符文件就永久打不开，必须挡在写盘之前。
class _ExportConfigDialog extends StatefulWidget {
  const _ExportConfigDialog({
    required this.initialFormat,
    required this.nodeCount,
    required this.linkCount,
    required this.zh,
    required this.onFormatChanged,
  });

  final String initialFormat;
  final int nodeCount;
  final int linkCount;
  final bool zh;
  final ValueChanged<String> onFormatChanged;

  @override
  State<_ExportConfigDialog> createState() => _ExportConfigDialogState();
}

class _ExportConfigDialogState extends State<_ExportConfigDialog> {
  late String _format = widget.initialFormat;
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _pwdCtrl = TextEditingController();
  final TextEditingController _pwd2Ctrl = TextEditingController();
  bool _encrypt = false;
  int _algo = FppxService.algoAes256Cbc;
  String? _err;

  bool get _isV2 => _format == 'v2';
  bool get _willEncrypt => _encrypt && _isV2;

  @override
  void dispose() {
    _descCtrl.dispose();
    _pwdCtrl.dispose();
    _pwd2Ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final zh = widget.zh;
    if (_willEncrypt) {
      if (_pwdCtrl.text.isEmpty) {
        setState(() => _err = zh ? '口令不能为空' : 'Password cannot be empty');
        return;
      }
      if (_pwdCtrl.text != _pwd2Ctrl.text) {
        setState(() => _err = zh ? '两次输入的口令不一致' : 'Passwords do not match');
        return;
      }
    }
    Navigator.pop(
      context,
      _ExportDialogResult(
        description: _descCtrl.text,
        encrypted: _willEncrypt,
        password: _willEncrypt ? _pwdCtrl.text : '',
        encryptAlgo: _algo,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final zh = widget.zh;
    return AppAlertDialog(
      title: Row(
        children: [
          Icon(Icons.file_upload_outlined, size: 20, color: scheme.primary),
          const SizedBox(width: 8),
          Text(
            zh ? '导出配置' : 'Export Config',
            style: TextStyle(color: scheme.onSurface),
          ),
        ],
      ),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                zh
                    ? '将当前节点配置导出为 .fppx 文件，可应用于其他视频。'
                    : 'Export current node config as .fppx file for reuse.',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withAlpha(80),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 14, color: scheme.outline),
                    const SizedBox(width: 6),
                    Text(
                      '${widget.nodeCount} ${zh ? '节点' : 'nodes'}  •  ${widget.linkCount} ${zh ? '连线' : 'links'}',
                      style: TextStyle(fontSize: 12, color: scheme.outline),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _WriteFormatSelector(
                value: _format,
                zh: zh,
                onChanged: (v) {
                  setState(() {
                    _format = v;
                    // 切回旧版时把加密状态收掉，避免"选了旧版却还勾着加密"
                    if (!_isV2) {
                      _encrypt = false;
                      _err = null;
                    }
                  });
                  widget.onFormatChanged(v);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: zh ? '配置介绍（可选）' : 'Description (optional)',
                  labelStyle: TextStyle(color: scheme.onSurfaceVariant),
                  hintText: zh
                      ? '描述这个配置的用途...'
                      : 'Describe what this config does...',
                  hintStyle: TextStyle(color: scheme.outline),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignLabelWithHint: true,
                ),
                style: TextStyle(fontSize: 13, color: scheme.onSurface),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withAlpha(60),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: scheme.outlineVariant.withAlpha(120),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _isV2 ? Icons.lock_outline : Icons.lock_clock,
                          size: 16,
                          color: _isV2 ? scheme.primary : scheme.outline,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                zh ? '加密配置文件' : 'Encrypt config',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: _isV2
                                      ? scheme.onSurface
                                      : scheme.outline,
                                ),
                              ),
                              Text(
                                _isV2
                                    ? (zh
                                          ? '仅数据区被加密；介绍文本与元数据保持明文'
                                          : 'Only the data region is encrypted; description stays plain')
                                    : (zh
                                          ? '旧版格式不支持加密'
                                          : 'Legacy format does not support encryption'),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.outline,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _willEncrypt,
                          onChanged: _isV2
                              ? (v) => setState(() {
                                  _encrypt = v;
                                  _err = null;
                                })
                              : null,
                        ),
                      ],
                    ),
                    if (_willEncrypt) ...[
                      const SizedBox(height: 4),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(
                              value: FppxService.algoAes256Cbc,
                              label: Text('AES-256'),
                            ),
                            ButtonSegment(
                              value: FppxService.algoAes128Cbc,
                              label: Text('AES-128'),
                            ),
                          ],
                          selected: {_algo},
                          showSelectedIcon: false,
                          onSelectionChanged: (v) =>
                              setState(() => _algo = v.first),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _pwdCtrl,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: zh ? '口令' : 'Password',
                          labelStyle: TextStyle(color: scheme.onSurfaceVariant),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          isDense: true,
                        ),
                        style: TextStyle(fontSize: 13, color: scheme.onSurface),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _pwd2Ctrl,
                        obscureText: true,
                        onSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          labelText: zh ? '再次输入口令' : 'Confirm password',
                          labelStyle: TextStyle(color: scheme.onSurfaceVariant),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          isDense: true,
                        ),
                        style: TextStyle(fontSize: 13, color: scheme.onSurface),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 13,
                            color: context.sem.warning,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              zh
                                  ? '口令一旦丢失，文件将无法恢复'
                                  : 'If the password is lost, the file cannot be recovered',
                              style: TextStyle(
                                fontSize: 11,
                                color: context.sem.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 4),
                  ],
                ),
              ),
              if (_err != null) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline, size: 14, color: scheme.error),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _err!,
                        style: TextStyle(fontSize: 12, color: scheme.error),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(zh ? '导出' : 'Export')),
      ],
    );
  }
}

class _WriteFormatSelector extends StatefulWidget {
  const _WriteFormatSelector({
    required this.value,
    required this.zh,
    required this.onChanged,
  });

  final String value;
  final bool zh;
  final ValueChanged<String> onChanged;

  @override
  State<_WriteFormatSelector> createState() => _WriteFormatSelectorState();
}

class _WriteFormatSelectorState extends State<_WriteFormatSelector> {
  late String _value = widget.value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text(
          widget.zh ? '写入格式' : 'Write format',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SegmentedButton<String>(
            segments: [
              ButtonSegment<String>(
                value: 'legacy',
                label: Text(
                  widget.zh ? '旧版 (JSON)' : 'Legacy (JSON)',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              ButtonSegment<String>(
                value: 'v2',
                label: Text(
                  widget.zh ? '新版 (Beta)' : 'New (Beta)',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
            selected: {_value},
            showSelectedIcon: false,
            onSelectionChanged: (sel) {
              setState(() => _value = sel.first);
              widget.onChanged(sel.first);
            },
          ),
        ),
      ],
    );
  }
}
