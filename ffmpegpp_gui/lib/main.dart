import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:oc_liquid_glass/oc_liquid_glass.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'models/models.dart' show CardMaterial;
// 独立面板窗口（真·第二引擎）：main() 里检测到本进程是面板窗口时，
// 直接跑这个子应用并早退，绝不创建 AppState / 后端。
import 'pages/detached_window_page.dart';
import 'platform/app_platform.dart';
import 'providers/app_state.dart';
import 'services/crash_report_service.dart';
import 'services/gpu_info.dart';
import 'services/imported_font_loader.dart';
import 'services/integrity.dart';
import 'services/multi_window.dart';
// 高刷新率（Android 专用）：在支持 90/120/144Hz 的屏幕上按设置请求最高刷新率
import 'services/refresh_rate.dart';
import 'services/static_file_image.dart';
import 'theme/app_glass_theme.dart';
import 'theme/app_motion_binding.dart';
// shaderGlassSupported：玻璃 shader 是否被当前后端支持（Skia/Windows 为 false）。
// 用于门控下面的 shader 预加载，避免在永远走不到 shader 分支的平台上白编译。
import 'widgets/crash_report_host.dart';
import 'widgets/liquid_glass_fallback.dart';

final String _sep = Platform.pathSeparator;

/// 日志目录（用户可写，避免 Program Files 权限问题）— 缓存避免重复创建
final String _logDir = () {
  final String base;
  if (Platform.isAndroid) {
    // Android 无 HOME/APPDATA；systemTemp 即应用缓存目录（可写）
    base = Directory.systemTemp.path;
  } else if (Platform.isWindows) {
    base = Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
  } else if (Platform.isMacOS) {
    base =
        '${Platform.environment['HOME'] ?? '/tmp'}/Library/Application Support';
  } else {
    base =
        Platform.environment['XDG_DATA_HOME'] ??
        '${Platform.environment['HOME'] ?? '/tmp'}$_sep.local${_sep}share';
  }
  final dir = '$base${_sep}FFmpeg++';
  Directory(dir).createSync(recursive: true);
  return dir;
}();

/// 写启动日志到文件
void _startupLog(String msg) {
  try {
    final f = File('$_logDir${_sep}startup.log');
    final ts = DateTime.now().toIso8601String().substring(11, 23);
    f.writeAsStringSync('[$ts] $msg\n', mode: FileMode.append);
  } catch (_) {}
}

void main(List<String> arguments) async {
  AppWidgetsFlutterBinding();
  final crashService = CrashReportService.instance;
  crashService.installHandlers();
  await crashService.runGuardedStartup(
    () async {
      await crashService.prepareStorage();
      await _runMain(arguments);
    },
    onError: (error, stack) {
      runApp(
        MaterialApp(
          title: 'FFmpeg++',
          builder: (context, child) =>
              CrashReportHost(child: child ?? const SizedBox.shrink()),
          home: const Scaffold(
            body: Center(
              child: Text(
                'FFmpeg++ could not complete startup. See the recovery report.',
              ),
            ),
          ),
        ),
      );
    },
  );
}

Future<void> _runMain(List<String> arguments) async {
  // Include native window/shader preflight in the two-second startup deadline.
  final startupClock = Stopwatch()..start();
  // Every Windows/macOS panel owns a separate engine and image cache. Apply
  // the same budget before the detached-window early return as well.
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 12 << 20
    ..maximumSize = 64;
  // Each detached engine needs the same official glass shaders before its
  // early-return branch; the legacy desktop adapter shares the warmed cache.
  await initializeAppGlass();
  await initializeDesktopGlass();

  // ── 本进程是不是「独立面板窗口」？──
  // 必须在**任何主窗口逻辑之前**判定，三个理由：
  //  1. `_killOldProcesses()` 的 Linux 分支会按进程名杀掉同名的 ffmpegpp_gui
  //     —— 那正是主窗口自己，子窗口一启动就会把主窗口干掉；
  //  2. 下面第一件事是清空 startup.log，子窗口会把主窗口的启动日志抹掉；
  //  3. 子窗口绝不能创建 AppState（会 dlopen 第二份 C++ 后端 + 再起一个
  //     Python 进程），它只用镜像状态，数据全部通过受限 IPC 转发。
  if (!isMobilePlatform) {
    if (Platform.isLinux &&
        arguments.firstOrNull == MultiWindowService.linuxProcessArgument) {
      final panelArgs = arguments.length > 1
          ? DetachedWindowArgs.tryParse(arguments[1])
          : null;
      if (panelArgs == null || panelArgs.ipcSocketPath == null) {
        stderr.writeln('Invalid Linux detached panel launch arguments');
        return;
      }
      final token = await MultiWindowService.readLinuxGuestToken();
      MultiWindowService.configureLinuxGuest(
        socketPath: panelArgs.ipcSocketPath!,
        token: token,
      );
      await runDetachedPanelWindow(panelArgs);
      return;
    }
    if (MultiWindowService.isDesktopWindowEntrypoint(arguments)) {
      final panelArgs = MultiWindowService.panelArgsFromEntrypoint(arguments);
      if (panelArgs == null) {
        stderr.writeln('Invalid desktop detached panel launch arguments');
        return;
      }
      await runDetachedPanelWindow(panelArgs);
      return;
    }
    final panelArgs = await MultiWindowService.currentWindowArgs();
    if (panelArgs != null) {
      await runDetachedPanelWindow(panelArgs);
      return;
    }
  }

  // Only the main engine consumes the previous native crash marker.
  CrashReportService.instance.loadPendingNativeCrash();

  // 清空旧日志
  try {
    File('$_logDir${_sep}startup.log').writeAsStringSync('');
  } catch (_) {}

  _startupLog('=== APP START ===');

  // 杀残留进程 — fire-and-forget，不阻塞启动（移动端无此概念，跳过）
  if (!isMobilePlatform) {
    _killOldProcesses();
  }

  // Binding 已在 main() 开头初始化（面板窗口判定需要它）
  _startupLog('1-Binding OK');
  _startupLog('1a-ImageCache capped at 12MiB / 64 entries');

  // 完整性校验 — 后台执行，失败不退出（策略：写日志 + 记录原因，不阻断启动）
  IntegrityCheck.verify().then((ok) {
    _startupLog(
      'IntegrityCheck(assets): ${ok ? "PASS" : "FAIL"}'
      '${ok ? "" : " - ${IntegrityCheck.lastFailure}"}',
    );
  });
  IntegrityCheck.verifyCritical().then((ok) {
    _startupLog(
      'IntegrityCheck(critical): ${ok ? "PASS" : "FAIL"}'
      '${ok ? "" : " - ${IntegrityCheck.lastFailure}"}',
    );
  });

  _startupLog('2-ErrorHandlers OK');

  // 并行执行：窗口初始化（仅桌面）+ 字体加载（互相无依赖）。
  // 读取配置后只注册选中的导入字体，不把整个 fonts/ 目录载入引擎。
  final serverPath = _findServer();
  _startupLog('3-server: $serverPath');

  if (!isMobilePlatform) {
    await _initWindow();
    // 独立面板窗口的宿主通道：子窗口用它把「改参数 / 改图 / 吸附回主栏」等
    // 请求发回本进程。必须早于任何子窗口的报到，否则子窗口第一次请求会拿到
    // CHANNEL_NOT_FOUND（详见 services/multi_window.dart 的协议说明）。
    await MultiWindowService.installHost();
  }
  _startupLog('4-window OK');

  final appState = AppState();
  CrashReportService.instance.diagnosticAttachmentProvider = () {
    final trace = appState.logEntries
        .where((entry) => entry.category == 'trace')
        .toList(growable: false);
    final recent = trace.length <= 120
        ? trace
        : trace.sublist(trace.length - 120);
    return recent
        .map((entry) => '${entry.timestamp.toIso8601String()} ${entry.message}')
        .join('\n');
  };
  _startupLog('5-AppState created');

  _startupLog('7-calling runApp');
  // 预加载液态玻璃 shader：Impeller 平台（移动端 / macOS / 开启
  // --enable-impeller 的 Windows）上首块玻璃不用等异步加载，避免闪烁。
  //
  // 必须用 shaderGlassSupported 门控：Skia 平台（Windows 默认）下
  // `ImageFilter.isShaderFilterSupported == false`，玻璃渲染**永远不会走到**
  // shader 分支（见 liquid_glass_fallback.gpuGlassEnabledOf），但
  // FragmentProgram.fromAsset 仍会真的加载并编译 SkSL 运行时效应 —— 一份
  // 永远用不到的编译产物白占内存。（原注释称「加载即被短路，无开销」是错的：
  // 短路的是渲染路径，不是这次预加载本身。）
  //
  // 为什么这一处**不**受「关闭预加载」门控：它必须在 `runApp` 之前发起，而此刻
  // 配置还没读出来（`AppState.init` 在下面立即开始）；而它编译的是首帧过去
  // 之后马上就会用到的 shader，推迟到 init 之后再加载会真的闪一下（先走无 shader 的
  // 回退路径再切换）。代价侧：一次编译、一个程序对象，且在**不支持 shader 玻璃的
  // 平台整块跳过** —— 而「关闭预加载」主要使用的 Windows 桌面端正是这一类。
  if (shaderGlassSupported) {
    unawaited(OCLiquidGlassGroup.precacheShader().catchError((_) {}));
  }
  // 立即初始化，不等加载动画；门限沿用 main 入口时钟，包含首帧前的预检。
  final initialization = appState.init(serverPath);
  runApp(
    // 必须用 create: 而不是 .value：`.value` 的语义是「借用，不负责释放」，
    // Provider 不会 dispose 它 —— 而全仓没有任何地方调用 appState.dispose()，
    // 于是 AppState.dispose() 里的整条收尾链（_disposed 释放守卫、configService
    // 的最后一次兜底落盘、backend/pythonProcess.dispose、_auditSub.cancel）
    // 全是死代码。create: 会让 Provider 在根元素卸载时释放这个实例。
    ChangeNotifierProvider<AppState>(
      create: (_) => appState,
      child: FfmpegppApp(startupElapsed: () => startupClock.elapsed),
    ),
  );
  _startupLog('8-runApp done');
  // 初始化与首帧并行；启动页不会阻塞初始化或强制停留两秒。
  await initialization;
  // 后续字体/壁纸及高刷新率设置仍等首帧，确保窗口 Surface 已 attach。
  await WidgetsBinding.instance.endOfFrame;
  _startupLog('6-AppState.init OK');
  _watchConfiguredFont(appState);

  // Font names are enumerated when the picker is opened, not on startup.
  // Optional prefetch only prepares the bounded current wallpaper.
  final warmupEnabled = !appState.config.noPreload;
  if (!warmupEnabled) {
    _startupLog('6b-warmup: skipped wallpaper prefetch');
  }

  // 高刷新率：在支持 90 / 120 / 144Hz 的设备上按设置请求屏幕的最高刷新率。
  // 必须等到窗口已 attach 之后再调用（原生侧 setFrameRate 作用于已挂载的
  // SurfaceView 的 Surface），所以放在这里而不是 main() 开头。
  // Android 专用，其它平台 no-op。
  // 注意：这不是预热 —— 不调用就真的跑不到高刷，所以不受 warmupEnabled 门控。
  unawaited(
    RefreshRate.applyEnabled(appState.config.highRefreshRate).then((ok) {
      _startupLog(
        '6a-highRefreshRate: '
        '${appState.config.highRefreshRate ? "max" : "system default"} -> $ok',
      );
    }),
  );

  if (warmupEnabled) {
    unawaited(_precacheWallpaper(appState));
  }

  // 低配/软件渲染显卡自动降级玻璃效果（后台探测，不阻塞启动）
  unawaited(_autoTuneGlass(appState));
}

/// 低配/软件渲染显卡自动降级玻璃效果。
///
/// BackdropFilter 高斯模糊依赖 GPU 光栅化。在软件渲染环境（llvmpipe /
/// Microsoft Basic Render Driver / 远程桌面基础适配器）上，每块玻璃面板都是
/// CPU 光栅化，低端设备会明显卡顿。探测到这类环境时，把所有会触发模糊的
/// 表面样式一次性切到纯色，写入配置并记录日志；用户可在设置里手动重新开启。
/// 真实 GPU 环境不受影响。
///
/// 自动降级对每个安装只**主动**执行一次（写入 config.glassAutoTuned）：
/// 之后用户手动重新开启的玻璃样式不会再被自动降级 —— 详见字段注释。
///
/// 各字段的「无模糊」取值（兼容新旧两套样式体系共存期）：
///  - glassEffect（GlassPanel 系非卡片表面）：'liquid'/'blur' → 'none'
///  - cardMaterial（独立卡片材质）：→ solid（仅这次主动降级；手动切预设不覆盖）
///  - cardStyle 保留旧消费者的纯色投影。
///  - navStyle/pillStyle（移动端菜单栏/药丸，新四值体系）：→ 'gray'
///  - menuStyle（桌面端左侧菜单栏/顶部菜单栏，新四值体系）：→ 'gray'
Future<void> _autoTuneGlass(AppState state) async {
  try {
    final name = await GpuInfo.detectName();
    if (!GpuInfo.isSoftwareRendered(name)) return;
    final c = state.config;
    final needsGlass = c.glassEffect == 'liquid' || c.glassEffect == 'blur';
    final needsCard = c.cardMaterial != CardMaterial.solid;
    final needsNav = c.navStyle == 'liquid' || c.navStyle == 'blur';
    final needsPill = c.pillStyle == 'liquid' || c.pillStyle == 'blur';
    final needsMenu = c.menuStyle == 'liquid' || c.menuStyle == 'blur';
    if (!needsGlass && !needsCard && !needsNav && !needsPill && !needsMenu) {
      return;
    }
    // 自动降级只主动执行一次：若上次已降级、而现在玻璃样式又是开启状态，
    // 说明用户在设置里手动重新开启了 —— 尊重用户选择，不再每次启动都改回去。
    // （旧行为：每次启动都重新降级，「可在设置中重新开启」的承诺实际不成立。）
    if (c.glassAutoTuned) {
      _startupLog(
        'autoTuneGlass: software GPU ($name) but glass re-enabled by user, skip',
      );
      return;
    }
    state.addLog(
      '检测到软件/基础渲染显卡（$name），已自动关闭玻璃模糊效果（改为纯色）以保证流畅，可在「设置」中重新开启（重新开启后不会再被自动关闭）',
      category: 'info',
    );
    await state.updateConfig((c) {
      if (c.glassEffect == 'liquid' || c.glassEffect == 'blur') {
        c.glassEffect = 'none';
      }
      c.cardStyle = 'flat';
      if (c.navStyle == 'liquid' || c.navStyle == 'blur') {
        c.navStyle = 'gray';
      }
      if (c.pillStyle == 'liquid' || c.pillStyle == 'blur') {
        c.pillStyle = 'gray';
      }
      if (c.menuStyle == 'liquid' || c.menuStyle == 'blur') {
        c.menuStyle = 'gray';
      }
      c.glassAutoTuned = true;
      return c;
    });
    _startupLog('autoTuneGlass: disabled glass for software GPU: $name');
  } catch (e) {
    _startupLog('autoTuneGlass error: $e');
  }
}

/// 预热壁纸到 ImageCache（共用固定像素预算和解码 key），
/// 避免进入主界面瞬间解码大图卡顿。
Future<void> _precacheWallpaper(AppState state) async {
  WallpaperSnapshotLease? snapshot;
  try {
    final bg = state.config.backgroundImage;
    if (bg.isEmpty || !File(bg).existsSync()) return;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final view = views.first;
    final size = view.physicalSize / view.devicePixelRatio;
    // Use the same admitted private file as visible viewports. Preloading the
    // original path created a second decode that could never hit their cache.
    snapshot = await WallpaperSnapshotCache.acquire(bg);
    if (snapshot == null || state.config.backgroundImage != bg) return;
    final provider = wallpaperImageProvider(
      snapshot.path,
      size.width,
      size.height,
      view.devicePixelRatio,
      disableAnimations:
          state.config.disableAnimations ||
          WidgetsBinding
              .instance
              .platformDispatcher
              .accessibilityFeatures
              .disableAnimations,
    );
    // 触发解码并等待完成，使图片进入 ImageCache（后续同参数请求直接命中）
    final stream = provider.resolve(ImageConfiguration.empty);
    final done = Completer<void>();
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        // Each ImageStream listener receives an owned image handle.
        info.dispose();
        if (!done.isCompleted) done.complete();
      },
      onError: (_, _) {
        if (!done.isCompleted) done.complete();
      },
    );
    stream.addListener(listener);
    try {
      await done.future.timeout(const Duration(seconds: 10), onTimeout: () {});
    } finally {
      stream.removeListener(listener);
    }
    _startupLog('9b-wallpaper precached');
  } catch (e) {
    _startupLog('9b-wallpaper precache error: $e');
  } finally {
    await snapshot?.release();
  }
}

Future<void> _initWindow() async {
  await windowManager.ensureInitialized();
  if (Platform.isWindows || Platform.isMacOS) {
    // Windows / macOS：使用系统默认标题栏（含系统窗口按钮与拖拽/缩放）。
    // Windows 上显式设置是幂等的：即使插件内部残留 hidden 状态也能恢复标题栏。
    // macOS 此前走 hidden + Flutter 自绘标题栏，实测有丢失风险，统一改用系统默认。
    await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    // 运行期防御：标题栏样式设置后立即二次确认一次（时序竞争下首次
    // DwmExtendFrameIntoClientArea/SetWindowPos 可能发生在窗口尚未就绪时）。
    // 真双保险在原生侧 win32_window.cpp 的 EnsureCaptionPresent（WM_ACTIVATE/
    // WM_STYLECHANGED 时强制补回 WS_CAPTION），这里只是尽早把插件状态拉齐。
    unawaited(
      Future.delayed(const Duration(milliseconds: 400), () async {
        try {
          await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        } catch (_) {}
      }),
    );
  } else {
    // Linux 无边框窗口需要透明原生底色，才能露出 Flutter 圆角裁剪外的桌面。
    await windowManager.setBackgroundColor(Colors.transparent);
    // Linux：自定义标题栏（Flutter 自绘 CSD，见 app.dart _buildCsdTitleBar）
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
  }
  await Future.wait([
    windowManager.setMinimumSize(const Size(1100, 700)),
    windowManager.setSize(const Size(1280, 820)),
    windowManager.setTitle('FFmpeg++'),
  ]);
  await windowManager.center();
}

String _findServer() {
  // Android：libffmpegpp.so 随 APK 打包在 native 库目录，直接用库名加载
  // （DynamicLibrary.open('libffmpegpp.so') 会自动在 APK lib 目录中解析）。
  if (Platform.isAndroid) {
    return 'libffmpegpp.so';
  }
  final exeDir = Directory(Platform.resolvedExecutable).parent;
  _startupLog('5a-exeDir: ${exeDir.path}');

  // 仅搜索 exe 目录和上一级目录（防止 DLL 劫持）
  const maxSearchDepth = 2;
  final libName = Platform.isWindows
      ? 'ffmpegpp.dll'
      : Platform.isMacOS
      ? 'libffmpegpp.dylib'
      : 'libffmpegpp.so';

  var dir = exeDir;
  for (var i = 0; i < maxSearchDepth; i++) {
    final candidate = File('${dir.path}${Platform.pathSeparator}$libName');
    if (candidate.existsSync()) {
      _startupLog('5b-FOUND LIB: ${candidate.absolute.path}');
      return candidate.absolute.path;
    }
    // Also check lib/ subdirectory (Linux bundle structure)
    final libSubdir = File(
      '${dir.path}${Platform.pathSeparator}lib${Platform.pathSeparator}$libName',
    );
    if (libSubdir.existsSync()) {
      _startupLog('5b-FOUND LIB: ${libSubdir.absolute.path}');
      return libSubdir.absolute.path;
    }
    dir = dir.parent;
  }

  _startupLog('5b-NOT FOUND');
  return '${exeDir.path}${Platform.pathSeparator}$libName';
}

/// 杀掉残留的旧进程 — fire-and-forget
void _killOldProcesses() {
  if (Platform.isWindows) {
    const names = ['._cache_ffmpegpp_gui.exe', 'HD_ffmpegpp_gui.exe'];
    for (final name in names) {
      Process.run('taskkill', ['/F', '/IM', name], runInShell: true).ignore();
    }
  } else {
    final myPid = pid.toString();
    // [FIX L-9] 收紧匹配，避免误杀无关进程（如 "vim ffmpegpp_gui.log"）。
    // 策略：先用 pgrep -f 取候选 PID，再逐个用 ps -o comm= 二次确认其可执行名 basename
    // 确为 ffmpegpp_gui（或 .exe）才 kill；命令里无用户输入，仅常量，无注入风险。
    // 这样既不会误杀 comm 为 vim 的编辑器进程，也无需依赖 grep -v $$ 排除 bash 自身。
    Process.run('bash', [
      '-c',
      'for p in \$(pgrep -f "ffmpegpp_gui" 2>/dev/null); do '
          '[ "\$p" = "$myPid" ] && continue; '
          'comm=\$(ps -o comm= -p "\$p" 2>/dev/null | tr -d " \\n"); '
          'base=\$(basename "\$comm"); '
          'case "\$base" in '
          'ffmpegpp_gui|ffmpegpp_gui.exe) kill -9 "\$p" 2>/dev/null ;; '
          'esac; '
          'done',
    ]).ignore();
  }
}

/// Font registration is permanent for an engine, so only register chosen faces.
void _watchConfiguredFont(AppState state) {
  String? previous;
  void refresh() {
    final family = state.config.fontFamily;
    if (family == previous) return;
    previous = family;
    unawaited(_loadConfiguredFont(family));
  }

  state.addListener(refresh);
  refresh();
  // AppState.dispose clears listeners with the root Provider.
}

Future<void> _loadConfiguredFont(String family) async {
  try {
    final directories = <Directory>[];
    if (isMobilePlatform) {
      final documents = await getApplicationDocumentsDirectory();
      directories.add(
        Directory('${documents.path}${_sep}FFmpeg++${_sep}fonts'),
      );
    } else {
      directories.add(Directory('$_logDir${_sep}fonts'));
      final executable = Directory(Platform.resolvedExecutable).parent;
      directories.add(Directory('${executable.path}${_sep}fonts'));
    }
    await ImportedFontLoader.shared.ensureLoaded(family, directories);
  } catch (error) {
    _startupLog('Selected custom font unavailable: $error');
  }
}
