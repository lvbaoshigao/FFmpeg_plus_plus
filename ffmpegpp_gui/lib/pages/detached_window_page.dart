import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:window_manager/window_manager.dart';

import '../models/models.dart';
import '../models/node_picker_options.dart';
import '../providers/app_state.dart';
import '../services/ai_graph_edit.dart';
import '../services/crash_report_service.dart';
import '../services/imported_font_loader.dart';
import '../services/multi_window.dart';
import '../theme/app_control_style.dart';
import '../theme/app_glass_theme.dart';
import '../theme/app_motion.dart';
import '../theme/app_press_feedback.dart';
import '../theme/app_strings.dart';
import '../theme/app_text_scale.dart';
import '../theme/app_theme.dart';
// 独立窗口里的条件门滑块同样走统一实现（玻璃轨道 + 中性甜甜圈把手）
import '../widgets/app_card.dart';
import '../widgets/app_date_time_picker.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/app_slider.dart';
import '../widgets/crash_report_host.dart';
import '../widgets/desktop_resize_scope.dart';
import '../widgets/gate_symbol_painter.dart';
import '../widgets/node_category_filter.dart';
import '../widgets/node_icons.dart';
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
import '../widgets/step_editors/media_compress_step_editor.dart';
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
import '../widgets/wallpaper_background.dart';
// Linux CSD：独立面板窗口复用全应用唯一的 WindowChromeBar（见 _PanelActionBar）。
import '../widgets/window_chrome.dart';
import 'pipeline_editor_page.dart' show AiPanelApi, AiPanelView;

/// ════════════════════════════════════════════════════════════════════════
/// 独立面板窗口（真正脱离主窗口的系统窗口）的 UI
/// ════════════════════════════════════════════════════════════════════════
///
/// 本面板没有自己的 AppState、画布或后端；Linux 由独立进程承载，Windows/macOS
/// 由独立 Flutter 引擎承载。一切数据都来自主窗口推送
/// （见 services/multi_window.dart 的协议说明），
/// 一切修改都回推给主窗口执行。
///
/// 能复用的就复用：
///  * 属性编辑器直接用 `lib/widgets/step_editors/*` 的同一批 widget；
///  * AI 面板直接用 `AiPanelView`（它就是靠 `context.read<AppState>()` 取数的，
///    这里用 MirrorAppState 顶上，UI 一行都不用改）。
/// 逻辑门的信息与时间触发器参数同样可在这里编辑；端口连线仍由主画布处理。

/// 面板窗口里的数据总线：镜像 AppState + 主窗口推来的快照。
class PanelWindowStore extends ChangeNotifier {
  PanelWindowStore(this.args, {this.send = MultiWindowService.invokeHost});

  final DetachedWindowArgs args;
  final Future<dynamic> Function(String method, [Map<String, dynamic>? args])
  send;

  /// AI 面板内部固定是 `context.read<AppState>()`，所以镜像必须是 AppState
  /// 的子类（见 MirrorAppState 的说明）。
  late final MirrorAppState app = MirrorAppState(send: send);

  AppConfig get config => app.config;
  bool get isZh => config.language == 'zh';
  AppStrings get strings => AppStrings.of(config.language);

  final List<PipelineNode> _nodes = <PipelineNode>[];
  final List<PipelineConnection> _connections = <PipelineConnection>[];

  List<PipelineNode> get nodes => _nodes;
  List<PipelineConnection> get connections => _connections;

  /// 当前选中节点（属性窗口的主体）。
  PipelineNode? selected;

  /// 元素清单（主窗口按「显示可用」算好的描述符）。
  List<Map<String, dynamic>> toolbox = const <Map<String, dynamic>>[];

  /// 源文件信息（步骤编辑器要用的视频/图片元数据）。
  Map<String, dynamic> video = const <String, dynamic>{};

  /// 属性窗口专用的补充字段（缩略图、输出名、源图路径等）。
  Map<String, dynamic> props = const <String, dynamic>{};

  /// 大图路径（start 节点的缩略图；与主窗口共用同一份磁盘文件）。
  String? get thumbPath => props['thumbPath'] as String?;

  /// 交接过来的 AI 会话消息。
  List<Map<String, dynamic>> aiSeed = const <Map<String, dynamic>>[];

  /// 本窗口里 AI 面板的窄接口。由 [_AiWindow] 在面板就绪后回填，
  /// 「吸附回主窗口」时用它把对话原样交还 —— 否则一收回去对话就断档了。
  AiPanelApi? aiApi;

  /// 宿主要求关窗时的动作，由 [_DetachedPanelAppState] 注入。
  ///
  /// 关窗逻辑不能写在这里：它要用 window_manager，还要区分「用户点的 X」与
  /// 「我们自己发起的关闭」（见 _closeSelf 的说明）。
  Future<void> Function()? closeRequested;

  bool _ready = false;
  bool _disposed = false;
  bool _closeQueued = false;
  Future<void>? _dockingBack;
  bool get ready => _ready;
  bool suspended = false;
  String? appDataDir;

  /// Saving requires a positive host acknowledgement after persistence.
  Future<void> saveGraph() async {
    if (_disposed) throw StateError('Save failed: panel is closed');
    final result = await send(PanelMethod.graphSave, const {});
    if (result != true) {
      throw StateError('Save failed: the host did not confirm persistence');
    }
  }

  /// A commit is complete only after the host confirms and its exact resulting
  /// snapshot has hydrated the live lists. Push broadcasts are only a fallback.
  Future<Map<String, dynamic>> commitGraph(Map<String, dynamic> request) async {
    if (_disposed) throw StateError('Graph edit failed: panel is closed');
    final response = await send(PanelMethod.graphApply, request);
    if (_disposed) throw StateError('Graph edit failed: panel is closed');
    if (response is! Map ||
        response['applied'] != true ||
        response['snapshot'] is! Map) {
      throw StateError(
        'Graph edit failed: the host did not confirm the change',
      );
    }
    _hydrateCommittedGraph(response['snapshot']);
    return Map<String, dynamic>.from(response)..remove('snapshot');
  }

  Future<Map<String, dynamic>> commitGraphOperations(Object? operations) =>
      commitGraph({'operations': operations});

  Future<void> commitGraphProposal(AiGraphProposal proposal) async {
    await commitGraph({
      'proposal': proposal.graph,
      'merge': proposal.merge,
      'appendOnly': proposal.appendOnly,
      'existingIds': proposal.existingIds.toList(),
    });
  }

  Future<void> commitGraphAction(String method) async {
    if (_disposed) throw StateError('Graph action failed: panel is closed');
    final result = await send(method, const {});
    if (_disposed) throw StateError('Graph action failed: panel is closed');
    if (result != true) {
      throw StateError('Graph action was not confirmed by the host');
    }
    final snapshot = await send(PanelMethod.ready, {'panel': args.panel.id});
    if (_disposed) throw StateError('Graph action failed: panel is closed');
    _hydrateCommittedGraph(snapshot);
  }

  void _hydrateCommittedGraph(Object? snapshot) {
    final graph = snapshot is Map ? snapshot['graph'] : null;
    if (graph is! Map ||
        graph['nodes'] is! List ||
        graph['connections'] is! List) {
      throw StateError(
        'Graph edit failed: the host did not return the current canvas',
      );
    }
    // Push snapshots tolerate older optional data. A commit receipt must decode
    // every graph record before touching the mirror, never silently drop one.
    try {
      PipelineGraph.fromJson(Map<String, dynamic>.from(graph));
    } catch (error) {
      throw StateError(
        'Graph edit failed: the host returned an invalid canvas: $error',
      );
    }
    hydrate(Map<String, dynamic>.from(snapshot as Map));
  }

  /// 向主窗口报到并取首份快照。
  Future<void> bootstrap() async {
    if (_disposed) return;
    final snap = await send(PanelMethod.ready, <String, dynamic>{
      'panel': args.panel.id,
    });
    if (_disposed) return;
    if (snap is Map) hydrate(Map<String, dynamic>.from(snap));
    _ready = true;
    notifyListeners();
  }

  /// 主窗口推消息进来。
  Future<dynamic> onPush(String method, Map<String, dynamic> a) async {
    if (_disposed || _closeQueued) return null;
    switch (method) {
      case PanelPush.snapshot:
        hydrate(a);
        break;
      case PanelPush.nodeParams:
        // 主窗口改了参数（可能是 AI 改的）：就地刷新选中的那个节点
        final id = a['nodeId'] as String?;
        final params = a['params'];
        final node = selected;
        if (id != null && params is Map && node != null && node.id == id) {
          node.params
            ..clear()
            ..addAll(Map<String, dynamic>.from(params));
          notifyListeners();
        }
        break;
      case PanelPush.aiSession:
        final list = a['messages'];
        aiSeed = list is List
            ? list
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
            : const <Map<String, dynamic>>[];
        notifyListeners();
        break;
      case PanelPush.suspend:
        aiSeed = aiApi?.exportMessages() ?? aiSeed;
        aiApi = null;
        suspended = true;
        notifyListeners();
        // Dispose the actual panel before acknowledging the host's hide request.
        await WidgetsBinding.instance.endOfFrame;
        break;
      case PanelPush.reactivate:
        hydrate(a);
        suspended = false;
        notifyListeners();
        break;
      case PanelPush.closeWindow:
        _closeQueued = true;
        // Reply before native close tears down this engine's method channel.
        unawaited(
          Future<void>.delayed(Duration.zero, () async {
            if (_disposed) return;
            try {
              await closeRequested?.call();
            } catch (error, stack) {
              _closeQueued = false;
              CrashReportService.instance.captureException(
                error,
                stack,
                context: 'detached panel close',
              );
            }
          }),
        );
        break;
      case PanelPush.showWindow:
        await windowManager.show();
        await windowManager.focus();
        break;
    }
    return null;
  }

  void hydrate(Map<String, dynamic> snapshot) {
    if (_disposed) return;
    appDataDir = snapshot['appDataDir'] as String? ?? appDataDir;
    app.hydrate(snapshot);

    final graph = snapshot['graph'];
    if (graph is Map) {
      // Keep the lists passed to AiPanelView live even before its next frame.
      _nodes
        ..clear()
        ..addAll(_parseNodes(graph['nodes']));
      _connections
        ..clear()
        ..addAll(_parseConnections(graph['connections']));
    }

    final tb = snapshot['toolbox'];
    toolbox = tb is List
        ? tb.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];

    final v = snapshot['video'];
    video = v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

    final p = snapshot['props'];
    props = p is Map ? Map<String, dynamic>.from(p) : const <String, dynamic>{};

    final sel = snapshot['selection'];
    selected = sel is Map
        ? PipelineNode.fromJson(Map<String, dynamic>.from(sel))
        : null;

    final ai = snapshot['ai'];
    if (ai is Map) {
      final session = ai['session'];
      if (session is List) {
        aiSeed = session
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    }
    notifyListeners();
  }

  static List<PipelineNode> _parseNodes(Object? raw) {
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

  static List<PipelineConnection> _parseConnections(Object? raw) {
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

  @override
  void dispose() {
    _disposed = true;
    closeRequested = null;
    aiApi = null;
    app.dispose();
    super.dispose();
  }

  // ── 回主窗口的动作 ───────────────────────────────────────────────────

  /// 吸附回主栏：主窗口把面板收回应用内，然后要求本窗口关闭。
  ///
  /// AI 面板的对话必须跟着回去：本窗口一销毁，_AiPanelViewState 里的消息就没了，
  /// 而主窗口的抽屉会重新挂载，只能靠这份消息把对话续上。
  Future<void> dockBack() async {
    if (_disposed) return;
    final pending = _dockingBack;
    if (pending != null) return pending;
    final docking = send(PanelMethod.dockBack, <String, dynamic>{
      'panel': args.panel.id,
      if (args.panel == DetachedPanel.ai)
        'messages': aiApi?.exportMessages() ?? aiSeed,
    }).then<void>((_) {});
    _dockingBack = docking;
    try {
      await docking;
    } finally {
      if (identical(_dockingBack, docking)) _dockingBack = null;
    }
  }

  /// 某个节点的参数变了（编辑器是**原地改 map** 的，所以直接整份回传）。
  Future<void> pushParams(PipelineNode node) => send(
    PanelMethod.setParams,
    <String, dynamic>{'nodeId': node.id, 'params': node.params},
  );

  /// 在画布上加一个节点。id 在本地生成后一并回传，主窗口按这个 id 建节点 ——
  /// 否则主窗口自己生成 id，本窗口拿不到返回值（通道是异步的，而工具箱点按
  /// 需要同步拿到 id）。
  Future<void> addNode(String typeId) {
    final id = const Uuid().v4();
    return send(PanelMethod.addNode, <String, dynamic>{
      'typeId': typeId,
      'nodeId': id,
    });
  }

  /// Asks the host to add a logic gate; its connections remain canvas actions.
  Future<void> addGate(LogicGateType gate) => send(
    PanelMethod.graphAddGate,
    <String, dynamic>{'gate': gate.name, 'nodeId': const Uuid().v4()},
  );
}

/// 由 main.dart 在检测到「本进程是面板窗口」时调用。
Future<void> runDetachedPanelWindow(DetachedWindowArgs args) async {
  CrashReportService.instance.setPanelContext(
    'detached panel · ${args.panel.id}',
  );
  runApp(DetachedPanelApp(args: args));
}

class DetachedPanelApp extends StatefulWidget {
  const DetachedPanelApp({super.key, required this.args});

  final DetachedWindowArgs args;

  @override
  State<DetachedPanelApp> createState() => _DetachedPanelAppState();
}

class _DetachedPanelAppState extends State<DetachedPanelApp>
    with WindowListener {
  late final PanelWindowStore _store = PanelWindowStore(widget.args);

  /// 本次关闭是不是我们自己发起的。
  ///
  /// `windowManager.close()` 会走「先解除拦截、再发原生 close」这条路，而原生
  /// close 事件反过来又会触发 [onWindowClose]。没有这个标志就会自己叫自己，
  /// 无限循环。
  bool _closingSelf = false;
  bool _handlingWindowClose = false;
  String? _loadedFontFamily;

  Future<void> _loadConfiguredFont() async {
    final family = _store.config.fontFamily;
    final dir = _store.appDataDir;
    if (!mounted || family.isEmpty || dir == null || family == _loadedFontFamily) {
      return;
    }
    final sep = Platform.pathSeparator;
    try {
      final loaded = await ImportedFontLoader.shared.ensureLoaded(family, [
        Directory('$dir${sep}fonts'),
        Directory('${Directory(Platform.resolvedExecutable).parent.path}${sep}fonts'),
      ]);
      if (loaded && mounted && family == _store.config.fontFamily) {
        setState(() => _loadedFontFamily = family);
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _store.addListener(_onChanged);
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _store.removeListener(_onChanged);
    _store.dispose();
    if (Platform.isLinux) {
      unawaited(MultiWindowService.disconnectLinuxGuest());
    }
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
      unawaited(_loadConfiguredFont());
    }
  }

  /// 关闭本窗口。
  ///
  /// **绝不能用 `windowManager.destroy()`**：那在 Windows 上是
  /// `PostQuitMessage(0)`、在 macOS 上是 `NSApp.terminate(nil)` —— 而子窗口与
  /// 主窗口共用同一个平台线程 / 同一个 NSApplication。从子窗口调用会把**整个
  /// 应用**一起退掉，主窗口瞬间消失。
  ///
  /// 正确做法是「先解除关窗拦截，再发原生 close」：Windows 走子窗口自己的
  /// WM_CLOSE→DestroyWindow，macOS 走 performClose，Linux 走 gtk_window_close，
  /// 三边都只销毁这一个窗口。
  Future<void> _closeSelf() async {
    if (!mounted || _closingSelf) return;
    _closingSelf = true;
    try {
      await windowManager.setPreventClose(false);
      if (!mounted) return;
      await windowManager.close();
    } catch (_) {
      _closingSelf = false;
      rethrow;
    }
  }

  Future<void> _bootstrap() async {
    _store.closeRequested = _closeSelf;
    try {
      await _installChrome();
      if (!mounted) return;
      // Install the guest receiver before requesting its initial snapshot.
      await MultiWindowService.installGuest(_store.onPush);
      if (!mounted) return;
      await _store.bootstrap();
    } catch (error, stack) {
      CrashReportService.instance.captureException(
        error,
        stack,
        context: 'detached panel channel/window initialization',
      );
    }
  }

  Future<void> _installChrome() async {
    final isAi = widget.args.panel == DetachedPanel.ai;
    final title = switch (widget.args.panel) {
      DetachedPanel.ai =>
        _store.isZh ? 'FFmpeg++ · AI 助手' : 'FFmpeg++ · AI Assistant',
      DetachedPanel.elements =>
        _store.isZh ? 'FFmpeg++ · 元素' : 'FFmpeg++ · Elements',
      DetachedPanel.properties =>
        _store.isZh ? 'FFmpeg++ · 属性' : 'FFmpeg++ · Properties',
      DetachedPanel.props =>
        _store.isZh ? 'FFmpeg++ · 元素 / 属性' : 'FFmpeg++ · Elements / Properties',
    };
    try {
      await windowManager.ensureInitialized();
      if (!mounted) return;
      await windowManager.setPreventClose(true);
      if (!mounted) return;
      windowManager.addListener(this);
      if (Platform.isLinux) {
        await windowManager.setBackgroundColor(Colors.transparent);
      }
      await windowManager.setTitleBarStyle(
        Platform.isLinux ? TitleBarStyle.hidden : TitleBarStyle.normal,
      );
      await windowManager.setMinimumSize(const Size(280, 360));
      await windowManager.setSize(
        Size(
          widget.args.width > 0 ? widget.args.width : (isAi ? 460 : 380),
          widget.args.height > 0 ? widget.args.height : 800,
        ),
      );
      await windowManager.setTitle(title);
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {}
  }

  @override
  void onWindowClose() async {
    // 原生 close 事件既可能来自用户点 X，也可能来自我们自己的 _closeSelf()。
    // 后者不需要（也不能）再走一遍「收回 + 通知」，直接让窗口死掉即可。
    if (!mounted || _closingSelf || _handlingWindowClose) return;
    _handlingWindowClose = true;
    try {
      // 用户点了系统标题栏的 X：语义与「吸附回主窗口」完全一致 —— 面板收回应用内
      // （AI 会话一并交还），本窗口随即关闭。绝不允许出现「面板既不在主窗口、
      // 窗口也没了」的死状态。
      await _store.dockBack();
      if (Platform.isLinux) {
        await _closeSelf();
        return;
      }
      // 再通知一次「窗口已消失」，让主窗口清掉 _openWindows 里的登记 ——
      // 否则下次拖出会去 show() 一个已经不存在的窗口。
      await MultiWindowService.invokeHost(PanelMethod.closed, <String, dynamic>{
        'panel': widget.args.panel.id,
      });
      await _closeSelf();
    } catch (error, stack) {
      CrashReportService.instance.captureException(
        error,
        stack,
        context: 'detached panel close callback',
      );
    } finally {
      _handlingWindowClose = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _store.config;
    return MaterialApp(
      key: const ValueKey('detached-panel'),
      title: 'FFmpeg++',
      themeAnimationDuration: cfg.disableAnimations
          ? Duration.zero
          : kThemeAnimationDuration,
      debugShowCheckedModeBanner: false,
      locale: Locale(_store.isZh ? 'zh' : 'en'),
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // 与主窗口同一套主题工厂：玻璃/配色/字体设置跟随主窗口。
      theme: AppTheme.light(
        seedColor: cfg.themeColor,
        useThemeColor: cfg.useThemeColor,
        fontFamily: cfg.fontFamily,
        fontSize: cfg.fontSize,
        fontWeight: cfg.fontWeightValue,
        predictiveBack: false,
        themePreset: cfg.themePreset,
      ),
      darkTheme: AppTheme.dark(
        seedColor: cfg.themeColor,
        useThemeColor: cfg.useThemeColor,
        fontFamily: cfg.fontFamily,
        fontSize: cfg.fontSize,
        fontWeight: cfg.fontWeightValue,
        predictiveBack: false,
        themePreset: cfg.themePreset,
      ),
      themeMode: cfg.darkMode ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final systemScale = mq.textScaler.scale(14.0) / 14.0;
        final appScale = cfg.fontSize / 14.0;
        final scale = (systemScale * appScale).clamp(
          AppTextScale.minScale,
          AppTextScale.maxScale,
        );
        return CrashReportHost(
          child: DesktopResizeScope(
            child: LinuxWindowFrame(
              child: AppTextScale(
                systemScale: systemScale,
                appScale: appScale,
                child: MediaQuery(
                  data: mq.copyWith(textScaler: TextScaler.linear(scale)),
                  child: ChangeNotifierProvider<AppState>.value(
                    value: _store.app,
                    child: AppMotion(
                      disabled: cfg.disableAnimations,
                      child: AppGlassTheme(child: AppPressTheme(child: child!)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      home: ChangeNotifierProvider<AppState>.value(
        value: _store.app,
        child: Builder(
          builder: (context) {
            if (_store.suspended) return const SizedBox.shrink();
            final panel = withWallpaper(
              context,
              AppCard(
                key: const ValueKey('detached-window-material'),
                style: cfg.cardStyle,
                radius: 0,
                padding: EdgeInsets.zero,
                child: !_store.ready
                    ? const _Connecting()
                    : widget.args.panel == DetachedPanel.ai
                    ? _AiWindow(store: _store)
                    : _PropsWindow(store: _store),
              ),
            );
            // Linux 独立面板窗口和主窗口一样是无边框的（TitleBarStyle.hidden）：
            // 标题栏 / 窗口按钮由 _PanelActionBar 里的 WindowChromeBar 提供，
            // 但那条标题栏只负责「排布」，不包缩放热区，所以根节点补一层
            // 四边 6px 的 DragToResizeArea。Windows / macOS 有系统边框，
            // 绝不能再加（会与系统缩放热区叠加成「鬼影」手感）。
            return Platform.isLinux
                ? DragToResizeArea(resizeEdgeSize: 6, child: panel)
                : panel;
          },
        ),
      ),
    );
  }
}

class _Connecting extends StatelessWidget {
  const _Connecting();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: AppCircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    );
  }
}

/// 独立面板窗口的标题栏 / 动作栏。
///
/// 复用全应用唯一的 [WindowChromeBar]（与主窗口、编辑器、容器详情同一份
/// 玻璃标题栏实现）：
///  * Linux：窗口是无边框的（main.dart 里 TitleBarStyle.hidden），标题栏必须
///    自带拖动区与「最小化 / 最大化 / 关闭」三颗窗口按钮；
///  * Windows / macOS：系统标题栏已有窗口按钮，这里只保留一条应用内动作栏
///    （标题 + 吸附回主窗口），关掉窗口按钮与拖动区，避免出现双份按钮。
///
/// 关闭语义保持不变：
///  * Linux 的关闭按钮走 windowManager.close() → [_DetachedPanelAppState.onWindowClose]
///    → dockBack（面板收回应用内），与旧版「关闭并收回面板」一致；
///  * Windows / macOS 点系统 X 同样走 onWindowClose → dockBack。
/// 最大化图标状态由 [WindowChromeBar] 自己维护，本组件不再需要 WindowListener。
class _PanelActionBar extends StatelessWidget {
  const _PanelActionBar({required this.store, required this.title});

  final PanelWindowStore store;
  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isZh = store.isZh;
    final bool isLinux = Platform.isLinux;
    // WindowChromeBar 的标题不是 Flexible：面板窗口最窄可到 280px（见
    // _installChrome 的 setMinimumSize），「吸附按钮 + 标题 + 三颗窗口按钮」
    // 在窄窗口下会超宽。按窗口宽度给标题一个上限，超出部分省略，
    // 避免 RenderFlex overflow（标题压到窗口按钮下面）。
    final double reservedWidth = 46 + (isLinux ? 46.0 * 3 : 0) + 32;
    final double availableTitleWidth =
        MediaQuery.sizeOf(context).width - reservedWidth;
    return withoutAppTextScale(
      context,
      WindowChromeBar(
        inheritMaterial: true,
        // 标题字色 / 字号由 WindowChromeBar 的 DefaultTextStyle 统一提供。
        title: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: availableTitleWidth < 24 ? 24 : availableTitleWidth,
          ),
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        leading: [
          Tooltip(
            message: isZh ? '吸附回主窗口' : 'Dock back',
            child: WindowChromeButton(
              icon: Icons.close_fullscreen,
              color: scheme.primary,
              onTap: () => unawaited(store.dockBack()),
            ),
          ),
        ],
        showWindowButtons: isLinux,
        dragToMove: isLinux,
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// 元素 / 属性 面板
// ══════════════════════════════════════════════════════════════════════════

/// Filters the host's available elements and sends add requests to the canvas.
class DetachedNodeToolbox extends StatefulWidget {
  const DetachedNodeToolbox({super.key, required this.store});

  final PanelWindowStore store;

  @override
  State<DetachedNodeToolbox> createState() => _DetachedNodeToolboxState();
}

class _DetachedNodeToolboxState extends State<DetachedNodeToolbox> {
  final _search = TextEditingController();
  NodePickerCategory? _category;
  NodePickerSort _sort = NodePickerSort.name;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store;
      final s = store.strings;
      final scheme = Theme.of(context).colorScheme;
      final categories = [
        for (final category in NodePickerCategory.values)
          if ((category != NodePickerCategory.container ||
                  store.props['containerName'] != null) &&
              (category != NodePickerCategory.plugin ||
                  store.config.pluginsEnabled))
            category,
      ];
      final sourceCategory = switch (store.video['fileMediaType']) {
        'audio' => NodePickerCategory.audio,
        'image' => NodePickerCategory.image,
        _ => NodePickerCategory.video,
      };
      final chosenCategory = _category;
      final category =
          chosenCategory != null && categories.contains(chosenCategory)
          ? chosenCategory
          : sourceCategory;
      final query = _search.text.trim().toLowerCase();
      final types = selectNodePickerTypes(
        [
          for (final entry in store.toolbox)
            if (entry['kind'] == null || entry['kind'] == 'node')
              if (entry['id'] case final String id) stepTypeFromId(id),
        ],
        category: category,
        query: query,
        sort: _sort,
        usageCounts: store.config.nodeUsageCount,
      );
      final pluginEntries = [
        if (category == NodePickerCategory.plugin &&
            store.config.pluginsEnabled)
          for (final entry in store.toolbox)
            if (entry['kind'] == 'plugin' &&
                entry['id'] is String &&
                (query.isEmpty ||
                    '${entry['label']} ${entry['id']}'.toLowerCase().contains(
                      query,
                    )))
              entry,
      ];
      pluginEntries.sort(
        (a, b) => compareNodePickerEntries(
          '${a['label']}',
          '${b['label']}',
          keyA: '${a['id']}',
          keyB: '${b['id']}',
          sort: _sort,
          usageCounts: store.config.nodeUsageCount,
        ),
      );
      final gatesByName = LogicGateType.values.asNameMap();
      final gates =
          <LogicGateType>{
            if (category == NodePickerCategory.control)
              for (final entry in store.toolbox)
                if (entry['kind'] == 'gate')
                  if (gatesByName[entry['gateType']] case final gate?)
                    if (query.isEmpty ||
                        '${gate.name} ${gate.symbol(true)} ${gate.symbol(false)}'
                            .toLowerCase()
                            .contains(query))
                      gate,
          }.toList()..sort(
            (a, b) => compareNodePickerEntries(
              a.name,
              b.name,
              keyA: nodePickerGateUsageKey(a.name),
              keyB: nodePickerGateUsageKey(b.name),
              sort: _sort,
              usageCounts: store.config.nodeUsageCount,
            ),
          );
      final favourites = store.config.favoriteNodeTypes.toSet();
      final pinned = types.where((type) => favourites.contains(type.name));
      final others = types.where((type) => !favourites.contains(type.name));
      final listLayout = store.config.nodeEditorElementLayout == 'list';
      final categoryFilter = NodeCategoryFilter(
        key: const ValueKey('detached-node-category'),
        categories: categories,
        value: category,
        isZh: s.isZh,
        keyPrefix: 'detached-node-category',
        onChanged: (value) {
          if (value == category) return;
          setState(() {
            _category = value;
            _search.clear();
          });
        },
      );
      final sortDropdown = AppDropdown<NodePickerSort>(
        key: const ValueKey('detached-node-sort'),
        label: s.isZh ? '排序' : 'Sort',
        value: _sort,
        items: [
          AppDropdownItem(
            NodePickerSort.name,
            s.isZh ? '名称 A–Z（英文名）' : 'Name A–Z',
          ),
          AppDropdownItem(NodePickerSort.usage, s.isZh ? '使用频次' : 'Most used'),
        ],
        onChanged: (value) => setState(() => _sort = value),
      );
      // The combined properties window can leave this pane as little as 90dp.
      // Keep the filters and results reachable within the same scroll view.
      return ListView(
        primary: false,
        padding: const EdgeInsets.all(8),
        children: [
          categoryFilter,
          const SizedBox(height: 8),
          sortDropdown,
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('detached-node-query'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontSize: 12),
            decoration: InputDecoration(
              isDense: true,
              hintText: s.isZh ? '在此类型中筛选…' : 'Filter this category…',
              prefixIcon: Icon(Icons.search, size: 15, color: scheme.outline),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 30,
                minHeight: 30,
              ),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: s.isZh ? '清除搜索' : 'Clear search',
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.close, size: 15),
                    ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (types.isEmpty && gates.isEmpty && pluginEntries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                s.isZh
                    ? '此类型中没有匹配的元素'
                    : 'No matching elements in this category',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          if (pluginEntries.isNotEmpty)
            _arrange([
              for (final entry in pluginEntries)
                _toolboxItem(
                  key: ValueKey('detached-plugin-${entry['id']}'),
                  label: '${entry['label']}',
                  tag: '${entry['tag'] ?? ''}',
                  icon: Icon(
                    Icons.extension_outlined,
                    size: 13,
                    color: scheme.secondary,
                  ),
                  accent: nodeAccentColor(
                    PipelineStepType.plugin,
                    scheme,
                    defaultColor: entry['defaultColor'] as String?,
                  ),
                  scheme: scheme,
                  isZh: s.isZh,
                  listLayout: listLayout,
                  onTap: () => unawaited(store.addNode(entry['id'] as String)),
                ),
            ], listLayout),
          if (pinned.isNotEmpty) ...[
            Text(
              s.isZh ? '收藏' : 'Favourites',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            _arrange([
              for (final type in pinned) _chip(type, scheme, s, listLayout),
            ], listLayout),
            if (others.isNotEmpty || gates.isNotEmpty)
              const SizedBox(height: 8),
          ],
          if (others.isNotEmpty)
            _arrange([
              for (final type in others) _chip(type, scheme, s, listLayout),
            ], listLayout),
          if (gates.isNotEmpty) ...[
            if (others.isNotEmpty) const SizedBox(height: 8),
            Text(
              s.isZh ? '逻辑门' : 'Logic gates',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            _arrange([
              for (final gate in gates)
                _toolboxItem(
                  key: ValueKey('detached-gate-${gate.name}'),
                  label: gate.name.toUpperCase(),
                  tag: gate.symbol(s.isZh),
                  icon: Icon(Icons.rule, size: 13, color: scheme.tertiary),
                  accent: scheme.tertiary,
                  scheme: scheme,
                  isZh: s.isZh,
                  listLayout: listLayout,
                  onTap: () => unawaited(store.addGate(gate)),
                ),
            ], listLayout),
          ],
        ],
      );
    },
  );

  Widget _arrange(List<Widget> items, bool listLayout) {
    if (!listLayout) return Wrap(spacing: 4, runSpacing: 4, children: items);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: items,
    );
  }

  Widget _chip(
    PipelineStepType type,
    ColorScheme scheme,
    AppStrings s,
    bool listLayout,
  ) {
    final node = PipelineNode(id: '', type: type);
    final accent = nodeAccentColor(type, scheme);
    return _toolboxItem(
      key: ValueKey('detached-node-${type.name}'),
      label: s.isZh ? node.label : node.labelEn,
      tag: node.mediaTag,
      icon: TablerIcon(stepIconFor(type), size: 13, color: accent),
      accent: accent,
      scheme: scheme,
      isZh: s.isZh,
      listLayout: listLayout,
      onTap: () => unawaited(widget.store.addNode(type.name)),
    );
  }

  Widget _toolboxItem({
    required Key key,
    required String label,
    required String tag,
    required Widget icon,
    required Color accent,
    required ColorScheme scheme,
    required bool isZh,
    required bool listLayout,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: isZh ? '$label：点按添加到画布' : 'Add $label to canvas',
      excludeFromSemantics: true,
      child: AppControl(
        key: key,
        borderRadius: BorderRadius.circular(6),
        color: listLayout
            ? scheme.surfaceContainerLow.withAlpha(150)
            : accent.withAlpha(180),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: listLayout
                  ? accent.withAlpha(150)
                  : scheme.outlineVariant.withAlpha(60),
            ),
          ),
          child: Row(
            mainAxisSize: listLayout ? MainAxisSize.max : MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: scheme.onSurface),
                ),
              ),
              if (tag.isNotEmpty) ...[
                const SizedBox(width: 4),
                Text(
                  tag,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    color: scheme.outline,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PropsWindow extends StatefulWidget {
  const _PropsWindow({required this.store});

  final PanelWindowStore store;

  @override
  State<_PropsWindow> createState() => _PropsWindowState();
}

class _PropsWindowState extends State<_PropsWindow> {
  double _fraction = 0.42;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final scheme = Theme.of(context).colorScheme;
    final s = store.strings;
    final elementsOnly = store.args.panel == DetachedPanel.elements;
    final propertiesOnly = store.args.panel == DetachedPanel.properties;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          _PanelActionBar(
            store: store,
            title: elementsOnly
                ? (s.isZh ? '元素' : 'Elements')
                : propertiesOnly
                ? (s.isZh ? '属性' : 'Properties')
                : (s.isZh ? '元素 / 属性' : 'Elements / Properties'),
          ),
          Expanded(
            child: elementsOnly
                ? DetachedNodeToolbox(store: store)
                : propertiesOnly
                ? _properties(scheme, s)
                : LayoutBuilder(
                    builder: (ctx, cons) {
                      const dividerH = 10.0;
                      final usable = (cons.maxHeight - dividerH).clamp(
                        0.0,
                        1e9,
                      );
                      final minPaneHeight = usable < 180 ? usable / 2 : 90.0;
                      final topH = (usable * _fraction).clamp(
                        minPaneHeight,
                        usable - minPaneHeight,
                      );
                      return Column(
                        children: [
                          SizedBox(
                            height: topH,
                            child: DetachedNodeToolbox(store: store),
                          ),
                          MouseRegion(
                            cursor: SystemMouseCursors.resizeRow,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragUpdate: (d) {
                                setState(() {
                                  _fraction =
                                      ((_fraction * usable + d.delta.dy) /
                                              usable)
                                          .clamp(0.12, 0.88);
                                });
                              },
                              child: Container(
                                height: dividerH,
                                color: Colors.transparent,
                                child: Center(
                                  child: Container(
                                    width: 44,
                                    height: 4,
                                    decoration: BoxDecoration(
                                      color: scheme.primary.withAlpha(90),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(child: _properties(scheme, s)),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _properties(ColorScheme scheme, AppStrings s) {
    final store = widget.store;
    final node = store.selected;
    if (node == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.touch_app_outlined,
              size: 30,
              color: scheme.outline.withAlpha(80),
            ),
            const SizedBox(height: 8),
            Text(
              s.isZh ? '在主窗口选中节点后在此编辑' : 'Select a node to edit here',
              style: TextStyle(fontSize: 11, color: scheme.outline),
            ),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _nodeHeader(scheme, s, node),
          const SizedBox(height: 6),
          buildDetachedNodeEditor(store, node),
        ],
      ),
    );
  }

  Widget _nodeHeader(ColorScheme scheme, AppStrings s, PipelineNode node) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withAlpha(60),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          IconTheme.merge(
            data: IconThemeData(size: 15, color: scheme.primary),
            child: node.isGate
                ? const Icon(Icons.rule)
                : TablerIcon(stepIconFor(node.type)),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              node.isGate
                  ? (node.gate?.name ?? 'gate')
                  : (s.isZh ? node.label : node.labelEn),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          Text(
            node.id.length > 6 ? node.id.substring(0, 6) : node.id,
            style: TextStyle(fontSize: 9, color: scheme.outline),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// 属性编辑器（复用 lib/widgets/step_editors/* 的同一批 widget）
// ══════════════════════════════════════════════════════════════════════════

/// 节点属性编辑器。
///
/// 与主窗口 `_buildStepEditor` 的 switch **逐分支对应**：这里不重新实现任何
/// 参数语义，只是把同一个 step editor 装配起来。新增节点类型时两处都要加
/// （主窗口那份在 pipeline_editor_page.dart 的 `_buildStepEditor`）。
Widget _buildDetachedConditionGate(
  BuildContext context,
  PanelWindowStore store,
  PipelineNode node,
  bool isZh,
) {
  final gate = node.gate!;
  final probability = ((node.params['probability'] as num?)?.toDouble() ?? 50)
      .clamp(0, 100)
      .toDouble();
  final label = switch (gate) {
    LogicGateType.random => isZh ? '命中概率 (%)' : 'Probability (%)',
    LogicGateType.filenameMatch => isZh ? '文本包含' : 'Text contains',
    LogicGateType.extensionMatch => isZh ? '文本后缀' : 'Text suffix',
    _ => '',
  };
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelMedium),
      if (gate == LogicGateType.random)
        AppSlider(
          value: probability,
          min: 0,
          max: 100,
          divisions: 100,
          onChanged: (value) {
            node.params['probability'] = value;
            store.pushParams(node);
          },
        )
      else ...[
        TextFormField(
          initialValue: node.params['text'] as String? ?? '',
          decoration: InputDecoration(hintText: isZh ? '待测文本' : 'Text to test'),
          onChanged: (value) {
            node.params['text'] = value;
            store.pushParams(node);
          },
        ),
        TextFormField(
          initialValue: node.params['pattern'] as String? ?? '',
          decoration: InputDecoration(
            hintText: isZh ? '匹配文本' : 'Match pattern',
          ),
          onChanged: (value) {
            node.params['pattern'] = value;
            store.pushParams(node);
          },
        ),
      ],
      const SizedBox(height: 6),
      Text(
        isZh ? '连接到步骤的使能端' : 'Connect to a step enable input',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

Widget buildDetachedNodeEditor(PanelWindowStore store, PipelineNode node) {
  final isZh = store.isZh;
  final v = store.video;
  final params = node.params;
  void onChanged() => unawaited(store.pushParams(node));

  if (node.isGate && node.gate != null) {
    return Builder(
      builder: (context) {
        final gate = node.gate!;
        if (gate == LogicGateType.timeTrigger) {
          return _buildDetachedTimeTrigger(context, store, node, isZh);
        }
        if (gate == LogicGateType.random ||
            gate == LogicGateType.filenameMatch ||
            gate == LogicGateType.extensionMatch) {
          return _buildDetachedConditionGate(context, store, node, isZh);
        }
        return _buildDetachedGateInfo(context, store, node, isZh);
      },
    );
  }

  String s(Object? key, [String fallback = '']) {
    final value = v[key];
    return value is String ? value : fallback;
  }

  num n(Object? key) {
    final value = v[key];
    return value is num ? value : 0;
  }

  Widget editor;
  switch (node.type) {
    case PipelineStepType.plugin:
      editor = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PluginStepEditor(
            key: ValueKey(node.id),
            node: node,
            isZh: isZh,
            onChanged: onChanged,
            hostEditable:
                store.config.pluginsEnabled &&
                store.props['pluginEditable'] == true,
            fileContext: store.props['fileContext'] is Map
                ? Map<String, dynamic>.from(store.props['fileContext'] as Map)
                : null,
            loadEditor: () async {
              final response = await store.send('plugin.editorMetadata', {
                'nodeId': node.id,
              });
              return response is Map
                  ? Map<String, dynamic>.from(response)
                  : <String, dynamic>{};
            },
          ),
          NodeCustomizationFooter(node: node, isZh: isZh, onChanged: onChanged),
        ],
      );
    case PipelineStepType.start:
      final containerName = store.props['containerName'] as String?;
      if (containerName != null) {
        return Builder(
          builder: (context) {
            final scheme = Theme.of(context).colorScheme;
            final count =
                (store.props['containerFileCount'] as num?)?.toInt() ?? 0;
            return Container(
              height: 80,
              margin: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: scheme.primaryContainer.withAlpha(60),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.folder_special, size: 32, color: scheme.primary),
                  Text(
                    containerName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '$count ${isZh ? '个文件' : 'files'}',
                    style: TextStyle(fontSize: 11, color: scheme.outline),
                  ),
                ],
              ),
            );
          },
        );
      }
      final thumb = store.thumbPath;
      editor = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (thumb != null && File(thumb).existsSync())
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(thumb),
                  width: double.infinity,
                  height: 140,
                  cacheWidth: 720,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  fit: s('fileMediaType') == MediaType.audio.name
                      ? BoxFit.contain
                      : BoxFit.cover,
                ),
              ),
            ),
          if ((thumb == null || !File(thumb).existsSync()) &&
              store.props['isAudioNoCover'] == true)
            Builder(
              builder: (context) => Container(
                height: 100,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest
                      .withAlpha(80),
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
            filename: s('filename'),
            resolution: s('resolution'),
            durationStr: s('durationStr'),
            sizeMb: n('sizeMb').toDouble(),
            codec: s('codec'),
            pixFmt: s('pixFmt'),
            audioCodec: s('audioCodec'),
            audioChannels: n('audioChannels').toInt(),
            isZh: isZh,
          ),
        ],
      );
    case PipelineStepType.output:
      editor = OutputStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
        sourceFilename: store.props['outputName'] as String? ?? s('filename'),
        defaultOutputDir: store.config.defaultOutputDir,
      );
    case PipelineStepType.avProcess:
      editor = AvProcessStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.subtitle:
      editor = SubtitleStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
        embeddedSubtitles: [
          if (v['subtitles'] is List)
            for (final item in (v['subtitles'] as List).whereType<Map>())
              Map<String, dynamic>.from(item),
        ],
      );
    case PipelineStepType.clip:
      editor = ClipStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        videoPath: s('filepath'),
        videoDuration: n('duration').toDouble(),
        isZh: isZh,
      );
    case PipelineStepType.frame:
      editor = FrameStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        videoPath: s('filepath'),
        videoDuration: n('duration').toDouble(),
        isZh: isZh,
      );
    case PipelineStepType.speed:
      editor = SpeedStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageConvert:
      editor = ImageConvertStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioConvert:
      editor = AudioConvertStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioQuality:
      editor = AudioQualityStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioSpeed:
      editor = AudioSpeedStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioVolume:
      editor = AudioVolumeStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioCompressor:
      editor = AudioCompressorStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioMetadata:
      editor = AudioMetadataStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.extractAudio:
      editor = ExtractAudioStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        videoPath: s('filepath'),
        videoDuration: n('duration').toDouble(),
        isZh: isZh,
      );
    case PipelineStepType.concatMedia:
      editor = ConcatMediaStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
        containerFileCount:
            (store.props['containerFileCount'] as num?)?.toInt() ?? 0,
      );
    case PipelineStepType.imageToVideo:
      editor = ImageToVideoStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
        containerFileCount:
            (store.props['containerFileCount'] as num?)?.toInt() ?? 0,
      );
    case PipelineStepType.imageCrop:
      editor = ImageCropStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
        sourceImagePath: store.props['sourceImagePath'] as String?,
      );
    case PipelineStepType.imageRotate:
      editor = ImageRotateStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageScale:
      editor = ImageScaleStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageBrightness:
      editor = ImageBrightnessStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageNoise:
      editor = ImageNoiseStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageSharpen:
      editor = ImageSharpenStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageDenoise:
      editor = ImageDenoiseStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageChannelExtract:
      editor = ImageChannelExtractStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.videoCrop:
      editor = VideoCropStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        videoPath: s('filepath'),
        videoWidth: n('width').toInt(),
        videoHeight: n('height').toInt(),
        fps: n('fps').toDouble(),
        isZh: isZh,
      );
    case PipelineStepType.videoFilter:
      editor = VideoFilterStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.videoGeometry:
      editor = VideoGeometryStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.videoOverlay:
      editor = VideoOverlayStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioFade:
      editor = AudioFadeStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageAdjust:
      editor = ImageAdjustStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.mediaCompress:
      editor = MediaCompressStepEditor(
        key: ValueKey(node.id),
        node: node,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.imageCompress:
      editor = ImageCompressStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioNormalize:
      editor = AudioNormalizeStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioNoiseGate:
      editor = AudioNoiseGateStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.videoFrameRate:
      editor = VideoFrameRateStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioDenoise:
      editor = AudioDenoiseStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioSilenceTrim:
      editor = AudioSilenceTrimStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.videoDeinterlace:
      editor = VideoDeinterlaceStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioEqualizer:
      editor = AudioEqualizerStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioReverse:
      editor = AudioReverseStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioSpectrum:
      editor = AudioSpectrumStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.audioWaveform:
      editor = AudioWaveformStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.videoFade:
      editor = VideoFadeStepEditor(
        key: ValueKey(node.id),
        params: params,
        onChanged: onChanged,
        isZh: isZh,
      );
    case PipelineStepType.videoReverse:
      editor = VideoReverseStepEditor(
        key: ValueKey(node.id),
        params: params,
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
      // 通用节点：媒体类型必选，按类型复用既有编辑器
      editor = GenericMediaStepEditor(
        key: ValueKey(node.id),
        node: node,
        onChanged: onChanged,
        isZh: isZh,
        videoPath: s('filepath'),
        videoDuration: n('duration').toDouble(),
        videoWidth: n('width').toInt(),
        videoHeight: n('height').toInt(),
        fps: n('fps').toDouble(),
        sourceImagePath: store.props['sourceImagePath'] as String?,
      );
    case PipelineStepType.unknown:
      editor = _DetachedNotice(
        title: isZh ? '未知节点类型' : 'Unknown node type',
        body: isZh
            ? '节点类型 ID：${node.unknownTypeId ?? '?'}（可编辑/保存/导出，但不能用于转码）'
            : 'Node type ID: ${node.unknownTypeId ?? '?'}',
      );
  }
  return editor;
}

class _DetachedNotice extends StatelessWidget {
  const _DetachedNotice({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withAlpha(60),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant.withAlpha(70)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline, size: 15, color: scheme.outline),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(body, style: TextStyle(fontSize: 11, color: scheme.outline)),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════
// AI 面板窗口
// ══════════════════════════════════════════════════════════════════════════

class _AiWindow extends StatelessWidget {
  const _AiWindow({required this.store});

  final PanelWindowStore store;

  @override
  Widget build(BuildContext context) {
    final ops = _RemoteAiOps(store);
    final s = store.strings;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          _PanelActionBar(
            store: store,
            title: s.isZh ? 'AI 助手' : 'AI Assistant',
          ),
          Expanded(
            // AI 面板内部固定 `context.read<AppState>()`，这里用镜像实例顶上：
            // 面板 UI 一行都不用改，数据来自主窗口的推送。
            child: ChangeNotifierProvider<AppState>.value(
              value: store.app,
              child: AiPanelView(
                strings: s,
                existingNodes: store.nodes,
                existingConnections: store.connections,
                initialMessages: store.aiSeed,
                // 把窄接口交回来：dockBack / 关窗时要导出会话交还主窗口
                onApiReady: (api) => store.aiApi = api,
                // 独立窗口就是完整聊天宿主：模型、历史、工具都该可用。
                // 只隐藏「收起」（收起后没有恢复入口），不是隐藏整个 header。
                hideHeader: false,
                standaloneWindow: true,
                // 关键：必须直接展开。AiPanelView.startExpanded 默认 false，
                // 不传就只剩一颗 14px 的「AI」药丸 —— 用户看到「拖出为独立
                // 窗口后 AI 界面只有一个按钮，点击后才进入」就是这个原因。
                startExpanded: true,
                onApplyGraph: ops.apply,
                onMergeGraph: ops.merge,
                onCommitGraphOperations: store.commitGraphOperations,
                onCommitGraphProposal: store.commitGraphProposal,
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
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 把 AI 面板的图操作回调转发给主窗口。
///
/// 除保存必须等待宿主持久化确认外，面板图操作回调仍是同步的（bool / String），
/// 而通道是异步的。这里的原则：
///  * 需要返回 id 的（加节点 / 加逻辑门）—— id 在本地生成后随请求一起回传，
///    主窗口按这个 id 建节点，于是「本地返回值」与「主窗口真实 id」一致；
///  * 需要返回 bool 的 —— 交回主窗口校验，这里返回 true（乐观）。失败时主
///    窗口会写日志，但 AI 这一轮拿不到 false。这是独立窗口的已知取舍。

Widget _buildDetachedGateInfo(
  BuildContext context,
  PanelWindowStore store,
  PipelineNode node,
  bool isZh,
) {
  final scheme = Theme.of(context).colorScheme;
  final gate = node.gate!;
  final iec = store.config.gateStd == 'iec';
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
      zh ? '按概率输出' : 'Outputs according to configured probability',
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

Widget _infoRow(ColorScheme scheme, IconData icon, String label, String value) {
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
                        fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w400,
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

int _parseHM(String hm) {
  final parts = hm.split(':');
  if (parts.length != 2) return -1;
  return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
}

Widget _buildDetachedTimeTrigger(
  BuildContext context,
  PanelWindowStore store,
  PipelineNode node,
  bool isZh,
) {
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
    node.params['tt_date'] = dateStr;
    node.params['tt_start'] =
        '${startTime.hour.toString().padLeft(2, '0')}:${startTime.minute.toString().padLeft(2, '0')}';
    if (endTime != null) {
      node.params['tt_end'] =
          '${endTime!.hour.toString().padLeft(2, '0')}:${endTime!.minute.toString().padLeft(2, '0')}';
    } else {
      node.params.remove('tt_end');
    }
    unawaited(store.pushParams(node));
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
                      AppControl(
                        appearance: AppControlAppearance.surface,
                        borderRadius: BorderRadius.circular(6),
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
                      AppControl(
                        appearance: AppControlAppearance.surface,
                        borderRadius: BorderRadius.circular(6),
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
                        AppControl(
                          borderRadius: BorderRadius.circular(6),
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
                            AppControl(
                              appearance: AppControlAppearance.surface,
                              borderRadius: BorderRadius.circular(6),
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
                            AppControl(
                              color: scheme.error.withAlpha(30),
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                setDlg(() => endTime = null);
                                doSave();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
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

class _RemoteAiOps {
  _RemoteAiOps(this.store);

  final PanelWindowStore store;

  Future<dynamic> _invoke(String method, Map<String, dynamic> args) =>
      store.send(method, args);

  Future<void> apply(
    List<PipelineNode> nodes,
    List<PipelineConnection> connections,
  ) async {
    await store.commitGraph({
      'nodes': [for (final node in nodes) node.toJson()],
      'connections': [for (final edge in connections) edge.toJson()],
      'merge': false,
    });
  }

  Future<void> merge(
    List<PipelineNode> nodes,
    List<PipelineConnection> connections,
  ) async {
    await store.commitGraph({
      'nodes': [for (final node in nodes) node.toJson()],
      'connections': [for (final edge in connections) edge.toJson()],
      'merge': true,
    });
  }

  bool modifyParams(String nodeId, Map<String, dynamic> params) {
    unawaited(
      _invoke(PanelMethod.graphModify, <String, dynamic>{
        'nodeId': nodeId,
        'params': params,
      }),
    );
    return true;
  }

  Future<void> clearAll() => store.commitGraphAction(PanelMethod.graphClearAll);

  Future<void> undo() => store.commitGraphAction(PanelMethod.graphUndo);

  Future<void> redo() => store.commitGraphAction(PanelMethod.graphRedo);

  Future<void> save() => store.saveGraph();

  String addNode(String type, double x, double y) {
    final id = const Uuid().v4();
    unawaited(
      _invoke(PanelMethod.addNode, <String, dynamic>{
        'typeId': type,
        'x': x,
        'y': y,
        'nodeId': id,
      }),
    );
    return id;
  }

  String addGate(String gateName, double x, double y) {
    final id = const Uuid().v4();
    unawaited(
      _invoke(PanelMethod.graphAddGate, <String, dynamic>{
        'gate': gateName,
        'x': x,
        'y': y,
        'nodeId': id,
      }),
    );
    return id;
  }

  bool setGateParams(String nodeId, Map<String, dynamic> params) {
    unawaited(
      _invoke(PanelMethod.graphSetGateParams, <String, dynamic>{
        'nodeId': nodeId,
        'params': params,
      }),
    );
    return true;
  }

  void deleteNode(String nodeId) => unawaited(
    _invoke(PanelMethod.graphDeleteNode, <String, dynamic>{'nodeId': nodeId}),
  );

  bool connectNodes(String fromId, String toId) {
    unawaited(
      _invoke(PanelMethod.graphConnect, <String, dynamic>{
        'fromId': fromId,
        'toId': toId,
      }),
    );
    return true;
  }

  bool disconnectNodes(String connId) {
    unawaited(
      _invoke(PanelMethod.graphDisconnect, <String, dynamic>{'connId': connId}),
    );
    return true;
  }

  void cancelTasks() =>
      unawaited(_invoke(PanelMethod.graphCancelTasks, const {}));
}
