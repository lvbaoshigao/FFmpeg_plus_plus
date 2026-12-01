import 'dart:io';

/// GPU 型号探测 + 软件渲染判定。
///
/// 用途：启动时自动降级玻璃效果。BackdropFilter 高斯模糊依赖 GPU 光栅化，
/// 在软件渲染环境（llvmpipe / Microsoft Basic Render Driver / 远程桌面
/// 基础显示适配器）上整个 UI 会非常卡。检测到这类环境后自动把玻璃效果
/// 切到 'none'（无玻璃），保证流畅；用户可在设置中手动重新开启。
///
/// 探测策略（全部一次性 + 缓存，失败静默）：
///  - Windows：优先 nvidia-smi（~50ms，无 NVIDIA 时直接失败），
///    失败再走一次 CIM 查询（1~3s，后台执行不阻塞启动）
///  - Linux：glxinfo；若缺少诊断工具且没有可直连 GPU 设备，则按软件渲染处理
///  - macOS / 移动端：不探测（直接返回 null，保持现状）
class GpuInfo {
  GpuInfo._();

  static String? _cachedName;
  static Future<String?>? _inflight;

  /// GPU 型号名；探测不到返回 null
  static Future<String?> detectName() {
    final cached = _cachedName;
    if (cached != null) return Future.value(cached);
    final running = _inflight;
    if (running != null) return running;
    _inflight = _detect();
    return _inflight!;
  }

  static Future<String?> _detect() async {
    try {
      String? name;
      if (Platform.isWindows) {
        name = await detectWindowsName();
      } else if (Platform.isLinux) {
        name = await detectLinuxName();
      }
      // 空结果不缓存（下次启动可重试），避免临时故障永久屏蔽检测
      if (name != null && name.isNotEmpty) _cachedName = name;
      return name;
    } catch (_) {
      return null;
    }
  }

  /// Detects the Linux renderer, including headless hosts without glxinfo.
  ///
  /// Runner images and remote sessions often omit glxinfo. If neither DRM nor
  /// NVIDIA devices are exposed, Mesa cannot use a direct-rendering GPU and
  /// falls back to a software renderer; report that to the glass auto-tuner.
  static Future<String?> detectLinuxName({
    Future<ProcessResult> Function(String, List<String>)? runner,
    bool? hasGpuDevice,
    String? rendererOverride,
  }) async {
    final renderer =
        (rendererOverride ?? Platform.environment['FLUTTER_LINUX_RENDERER'])
            ?.trim()
            .toLowerCase();
    if (renderer == 'software') return 'Flutter software renderer';

    final run = runner ?? Process.run;
    try {
      final glx = await run('glxinfo', ['-B']);
      if (glx.exitCode == 0) {
        final line = glx.stdout
            .toString()
            .split('\n')
            .firstWhere(
              (value) => value.contains('OpenGL renderer string'),
              orElse: () => '',
            );
        final name = line.split(':').last.trim();
        if (name.isNotEmpty) return name;
      }
    } catch (_) {
      // glxinfo is optional; use platform/device signals below.
    }

    // Some proprietary NVIDIA installations expose /dev/nvidia0 without DRM.
    final hasGpu =
        hasGpuDevice ??
        (Directory('/dev/dri').existsSync() ||
            File('/dev/nvidia0').existsSync());
    if (!hasGpu) return 'Software renderer (no GPU device)';
    return null;
  }

  /// Detects a Windows GPU without using the shared platform cache.
  ///
  /// [runner] allows testing the Windows probes on any host platform.
  static Future<String?> detectWindowsName({
    Future<ProcessResult> Function(String, List<String>)? runner,
  }) async {
    final run = runner ?? Process.run;
    try {
      final nvidia = await run('nvidia-smi', [
        '--query-gpu=name',
        '--format=csv,noheader,nounits',
      ]);
      if (nvidia.exitCode == 0) {
        return nvidia.stdout.toString().trim().split('\n').first;
      }
    } catch (_) {
      // NVIDIA's optional utility may be missing; still query Windows via CIM.
    }

    try {
      final cim = await run('powershell', [
        '-NoProfile',
        '-Command',
        r'(Get-CimInstance Win32_VideoController).Name',
      ]);
      if (cim.exitCode == 0) {
        return cim.stdout.toString().trim().split('\n').first;
      }
    } catch (_) {
      // Detection is best-effort, including when PowerShell is unavailable.
    }
    return null;
  }

  /// 是否为软件/基础渲染器（玻璃模糊在这些环境下极慢，应自动降级）
  static bool isSoftwareRendered(String? name) {
    if (name == null || name.isEmpty) return false;
    final n = name.toLowerCase();
    return n.contains('basic render') ||
        n.contains('basic display adapter') ||
        n.contains('llvmpipe') ||
        n.contains('swrast') ||
        n.contains('software renderer') ||
        n.contains('microsoft remote desktop');
  }
}
