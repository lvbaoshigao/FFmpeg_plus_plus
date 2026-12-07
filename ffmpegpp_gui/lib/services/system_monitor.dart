import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'android_platform.dart';
import 'gpu_info.dart';
import 'preview/bounded_preview_process.dart';

/// 实时系统监控：CPU / 内存 / GPU 使用率
class SystemMonitor {
  double cpuPercent = 0;
  double ramUsedGb = 0;
  double ramTotalGb = 0;
  double ramPercent = 0;
  String gpuName = '';
  double gpuPercent = 0;

  /// Creates a monitor. An alternate native reader allows deterministic sampling.
  SystemMonitor({
    Future<Map<String, dynamic>?> Function()? readNativeStats,
    BoundedPreviewProcess Function()? createProcess,
  }) : _readNativeStats = readNativeStats ??
          (Platform.isAndroid ? AndroidPlatformBridge.systemStats : null),
       _createProcess = createProcess ?? (() => BoundedPreviewProcess(
         timeout: const Duration(seconds: 5), maxOutputBytes: 64 * 1024));

  final Future<Map<String, dynamic>?> Function()? _readNativeStats;
  final BoundedPreviewProcess Function() _createProcess;
  final _probes = <BoundedPreviewProcess>{};
  Future<Map<String, dynamic>?>? _nativeRead;
  Future<Map<String, dynamic>?>? _nativeReadTimeout;
  final _warmUpTimers = <Timer>[];
  Timer? _timer;
  int _generation = 0;
  bool _gpuNameCached = false;
  bool _gpuNameDetectionAttempted = false;
  bool _busy = false;
  DateTime? _lastWindowsGpuSampleAt;

  /// GPU telemetry is slower-changing than CPU/RAM and launching nvidia-smi is
  /// a short-lived but relatively large Windows child-process allocation.
  /// Keep CPU/RAM at the normal 2s cadence while bounding GPU subprocess churn.
  static const windowsGpuSampleInterval = Duration(seconds: 10);

  @visibleForTesting
  static bool isWindowsGpuSampleDue(DateTime now, DateTime? lastSampleAt) =>
      lastSampleAt == null ||
      now.isBefore(lastSampleAt) ||
      now.difference(lastSampleAt) >= windowsGpuSampleInterval;

  // Linux CPU 上一次采样值
  int _prevCpuTotal = 0;
  int _prevCpuIdle = 0;

  /// Starts one sampler, including the short CPU baseline warm-up.
  void start() {
    if (_timer != null) return;
    final generation = ++_generation;
    // Do not average CPU usage over the time the monitor was hidden.
    _prevCpuTotal = _prevCpuIdle = _wPrevTotal = _wPrevIdle = 0;
    _timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_tick(generation)),
    );
    for (final delay in const [120, 400]) {
      _warmUpTimers.add(Timer(
        Duration(milliseconds: delay),
        () => unawaited(_tick(generation)),
      ));
    }
    unawaited(_tick(generation));
  }

  /// Cancels scheduled samples and invalidates any in-flight read.
  void stop() {
    _timer?.cancel();
    _timer = null;
    for (final timer in _warmUpTimers) {
      timer.cancel();
    }
    _warmUpTimers.clear();
    for (final probe in _probes.toList()) {
      unawaited(probe.cancel());
    }
  }

  bool _isCurrent(int generation) =>
      _timer != null && generation == _generation;

  Future<void> _tick(int generation) async {
    if (!_isCurrent(generation) || _busy) return;
    _busy = true;
    try {
      final readNativeStats = _readNativeStats;
      if (readNativeStats != null) {
        await _updateAndroid(generation, readNativeStats);
      } else {
        await Future.wait([
          _updateCpuRam(generation),
          _updateGpu(generation),
        ]);
      }
    } catch (_) {
      if (_isCurrent(generation)) {
        cpuPercent = ramUsedGb = ramTotalGb = ramPercent = gpuPercent = -1;
      }
    } finally {
      _busy = false;
    }
  }

  /// Android：通过原生 MethodChannel 一次取回 CPU / 内存 / GPU（含 GPU 名称）。
  /// - 内存走 ActivityManager，所有 ROM 都可靠（dart:io 读 /proc/meminfo 在
  ///   部分 ROM 上会被 SELinux 拦截）；
  /// - CPU 走原生侧 /proc/stat 差值，GPU 走 sysfs 探测 + EGL 读型号；
  /// - 通道不可用（如热重载后旧进程）时回退到 /proc 读取，能读到什么算什么。
  Future<void> _updateAndroid(
    int generation,
    Future<Map<String, dynamic>?> Function() readStats,
  ) async {
    var pending = _nativeRead;
    if (pending == null) {
      pending = Future<Map<String, dynamic>?>.sync(readStats);
      _nativeRead = pending;
      _nativeReadTimeout = pending.timeout(const Duration(seconds: 5));
      void clear() {
        if (identical(_nativeRead, pending)) {
          _nativeRead = null;
          _nativeReadTimeout = null;
        }
      }
      unawaited(pending.then<void>((_) => clear(),
        onError: (Object _, StackTrace _) => clear()));
    }
    // A platform call cannot be cancelled. Reuse both the request and its
    // timeout across samples/restarts: each new timeout would retain another
    // listener on a platform future that may never complete.
    final stats = await _nativeReadTimeout!;
    if (!_isCurrent(generation)) return;
    if (stats == null) {
      await _updateCpuRamLinux(generation);
      return;
    }
    cpuPercent = stats['cpuPercent'] as double;
    ramUsedGb = stats['ramUsedGb'] as double;
    ramTotalGb = stats['ramTotalGb'] as double;
    ramPercent = (ramTotalGb > 0 && ramUsedGb >= 0)
        ? (ramUsedGb / ramTotalGb * 100).clamp(0, 100)
        : -1;
    gpuPercent = stats['gpuPercent'] as double;
    final name = stats['gpuName'] as String;
    if (name.isNotEmpty) gpuName = name;
  }

  Future<void> _updateCpuRam(int generation) async {
    if (Platform.isWindows) {
      await _updateCpuRamWindows();
    } else if (Platform.isMacOS) {
      await _updateCpuRamMacOS(generation);
    } else {
      await _updateCpuRamLinux(generation);
    }
  }

  Future<void> _updateGpu(int generation) async {
    if (Platform.isWindows) {
      await _updateGpuWindows(generation);
    } else if (Platform.isMacOS) {
      await _updateGpuMacOS(generation);
    } else {
      await _updateGpuLinux(generation);
    }
  }

  Future<ProcessResult> _runProbe(String executable, List<String> arguments) async {
    if (_timer == null) return ProcessResult(0, -1, '', '');
    final probe = _createProcess();
    _probes.add(probe);
    try {
      final result = await probe.run(executable, arguments);
      return ProcessResult(probe.pid ?? 0, result.succeeded ? 0 : -1,
        result.stdout, result.stderr);
    } finally {
      _probes.remove(probe);
    }
  }

  // ── Windows ──
  //
  // 内存/CPU 优化：此前每 2 秒启动 2 个 powershell.exe（CPU/内存 + GPU 各一，
  // 其中 GPU 的 CIM 查询单次要 1~3 秒）。每次 PowerShell 启动都是几十 MB 的
  // 子进程 + 秒级 CPU 占用，长期运行下是内存与电量的隐形大户。
  // 现在 CPU/内存直接走 kernel32 FFI（GetSystemTimes / GlobalMemoryStatusEx，
  // 微秒级、零子进程）；GPU 型号只在首次用一次 CIM 查询并缓存，占用率优先
  // 用 nvidia-smi（几十毫秒），拿不到时显示 "--"，不再每 2 秒空转一个慢查询。

  // CPU 时间基线（FILETIME 100ns 刻，自 1601 年起）
  int _wPrevIdle = 0;
  int _wPrevTotal = 0;

  // FFI 绑定（late final 惰性初始化：仅 Windows 路径首次访问时才加载
  // kernel32，其它平台构造 SystemMonitor 不会触发加载失败）
  late final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');
  late final int Function(Pointer<Int32>, Pointer<Int32>, Pointer<Int32>) _getSystemTimes =
      _kernel32.lookupFunction<
          Int32 Function(Pointer<Int32>, Pointer<Int32>, Pointer<Int32>),
          int Function(Pointer<Int32>, Pointer<Int32>, Pointer<Int32>)>(
          'GetSystemTimes');
  late final int Function(Pointer<WindowsMemoryStatusEx>) _globalMemoryStatusEx =
      _kernel32.lookupFunction<
          Int32 Function(Pointer<WindowsMemoryStatusEx>),
          int Function(Pointer<WindowsMemoryStatusEx>)>(
          'GlobalMemoryStatusEx');

  /// FILETIME（2×DWORD）→ 100ns 刻度 64 位整数
  int _fileTime64(Pointer<Int32> p) =>
      (p[1].toUnsigned(32) << 32) | p[0].toUnsigned(32);

  Future<void> _updateCpuRamWindows() async {
    try {
      final idle = calloc<Int32>(2);
      final kernel = calloc<Int32>(2);
      final user = calloc<Int32>(2);
      try {
        if (_getSystemTimes(idle, kernel, user) == 0) return;
        final idleT = _fileTime64(idle);
        final totalT = _fileTime64(kernel) + _fileTime64(user);
        final dTotal = totalT - _wPrevTotal;
        final dIdle = idleT - _wPrevIdle;
        // [FIX L-3] 在覆盖基线前先判断上一轮是否为 0：首帧无基线时不计算增量百分比，
        // 保持 cpuPercent 现状（仍为 0），避免基于 0 基线算出虚假 CPU 值。
        // 原写法在上一行已把 _wPrevTotal 赋为新值，导致 `_wPrevTotal > 0` 恒为真、
        // 首次采样即误算。对齐 Linux 分支 _readCpuLinux（221 行）的正确顺序。
        final hasPrev = _wPrevTotal > 0;
        _wPrevIdle = idleT;
        _wPrevTotal = totalT;
        if (dTotal > 0 && hasPrev) {
          cpuPercent = (100.0 * (1 - dIdle / dTotal)).clamp(0.0, 100.0);
        }
      } finally {
        calloc.free(idle);
        calloc.free(kernel);
        calloc.free(user);
      }

      final ms = calloc<WindowsMemoryStatusEx>();
      try {
        ms.ref.dwLength = sizeOf<WindowsMemoryStatusEx>();
        if (_globalMemoryStatusEx(ms) != 0) {
          ramTotalGb = ms.ref.ullTotalPhys / 1073741824;
          ramUsedGb = (ms.ref.ullTotalPhys - ms.ref.ullAvailPhys) / 1073741824;
          ramPercent = ms.ref.dwMemoryLoad.toDouble();
        }
      } finally {
        calloc.free(ms);
      }
    } catch (_) {}
  }

  bool _gpuQueryUnavailable = false;

  Future<void> _updateGpuWindows(int generation) async {
    final now = DateTime.now();
    if (!isWindowsGpuSampleDue(now, _lastWindowsGpuSampleAt)) return;
    _lastWindowsGpuSampleAt = now;

    // GPU 型号：仅首次查询一次（GpuInfo 内部：nvidia-smi 优先，失败走一次
    // CIM；结果全局缓存，启动时的低配检测与这里共用同一次探测）
    if (!_gpuNameCached && !_gpuNameDetectionAttempted) {
      // Cache the attempt as well as a non-empty result. GpuInfo deliberately
      // leaves empty results retryable across app launches, but the live monitor
      // used to spawn nvidia-smi + PowerShell again every sampling cycle.
      _gpuNameDetectionAttempted = true;
      final name = await GpuInfo.detectName();
      if (!_isCurrent(generation)) return;
      if (name != null && name.isNotEmpty) {
        gpuName = name;
        _gpuNameCached = true;
      }
    }
    if (_gpuQueryUnavailable) {
      gpuPercent = -1; // UI 显示 "--"（非 NVIDIA 显卡或无 nvidia-smi）
      return;
    }
    try {
      final result = await _runProbe('nvidia-smi',
          ['--query-gpu=utilization.gpu', '--format=csv,noheader,nounits']);
      if (!_isCurrent(generation)) return;
      if (result.exitCode == 0) {
        gpuPercent =
            double.tryParse(result.stdout.toString().trim().split('\n').first) ??
                -1;
      } else {
        // nvidia-smi 不存在/不可用：不再反复尝试，占用率显示 "--"
        _gpuQueryUnavailable = true;
        gpuPercent = -1;
      }
    } catch (_) {
      if (!_isCurrent(generation)) return;
      _gpuQueryUnavailable = true;
      gpuPercent = -1;
    }
  }

  // ── Linux ──

  Future<void> _updateCpuRamLinux(int generation) async {
    // CPU 与内存独立容错：部分 Android ROM 用 SELinux 拦截 /proc/stat，
    // 不能让 CPU 读取失败把本可正常读取的 /proc/meminfo 也拖成 -1。
    await _readCpuLinux(generation);
    if (_isCurrent(generation)) await _readRamLinux(generation);
  }

  Future<void> _readCpuLinux(int generation) async {
    try {
      // CPU: 解析 /proc/stat
      final statContent = await File('/proc/stat').readAsString();
      if (!_isCurrent(generation)) return;
      final cpuLine = statContent.split('\n').firstWhere((l) => l.startsWith('cpu '), orElse: () => '');
      if (cpuLine.isNotEmpty) {
        final parts = cpuLine.split(RegExp(r'\s+')).skip(1).map((s) => int.tryParse(s) ?? 0).toList();
        if (parts.length >= 4) {
          final total = parts.fold(0, (a, b) => a + b);
          final idle = parts[3];
          final totalDiff = total - _prevCpuTotal;
          final idleDiff = idle - _prevCpuIdle;
          if (totalDiff > 0 && _prevCpuTotal > 0) {
            cpuPercent = ((totalDiff - idleDiff) / totalDiff * 100).clamp(0, 100);
          }
          _prevCpuTotal = total;
          _prevCpuIdle = idle;
        }
      }
    } catch (_) {
      // 读取失败（Android 上 /proc/stat 可能被 SELinux 拦截）：
      // 标记 -1，UI 显示 "--" 而非误导性的 0%。
      if (_isCurrent(generation)) cpuPercent = -1;
    }
  }

  Future<void> _readRamLinux(int generation) async {
    try {
      // 内存: 解析 /proc/meminfo
      final memContent = await File('/proc/meminfo').readAsString();
      if (!_isCurrent(generation)) return;
      double totalKB = 0, availKB = 0;
      for (final line in memContent.split('\n')) {
        if (line.startsWith('MemTotal:')) {
          totalKB = double.tryParse(line.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
        } else if (line.startsWith('MemAvailable:')) {
          availKB = double.tryParse(line.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
        }
      }
      if (totalKB > 0) {
        ramTotalGb = totalKB / 1024 / 1024;
        ramUsedGb = (totalKB - availKB) / 1024 / 1024;
        if (ramUsedGb < 0) ramUsedGb = 0;
        ramPercent = ramUsedGb / ramTotalGb * 100;
      } else {
        // /proc/meminfo 读取失败（部分 ROM/SELinux 限制）：标记不可用
        ramTotalGb = -1;
        ramUsedGb = -1;
      }
    } catch (_) {
      if (!_isCurrent(generation)) return;
      ramTotalGb = -1;
      ramUsedGb = -1;
    }
  }

  Future<void> _updateGpuLinux(int generation) async {
    try {
      // 尝试 nvidia-smi
      final result = await _runProbe('nvidia-smi', [
        '--query-gpu=utilization.gpu,name',
        '--format=csv,noheader,nounits',
      ]);
      if (!_isCurrent(generation)) return;
      if (result.exitCode == 0) {
        final line = result.stdout.toString().trim().split('\n').first;
        final parts = line.split(',').map((s) => s.trim()).toList();
        if (parts.isNotEmpty) {
          gpuPercent = double.tryParse(parts[0]) ?? 0;
        }
        if (!_gpuNameCached && parts.length > 1) {
          gpuName = parts[1];
          _gpuNameCached = true;
        }
        return;
      }
    } catch (_) {}

    // nvidia-smi 不可用时，尝试读取 sysfs
    if (_isCurrent(generation) && !_gpuNameCached) {
      try {
        final result = await _runProbe('lspci', []);
        if (!_isCurrent(generation)) return;
        if (result.exitCode == 0) {
          for (final line in result.stdout.toString().split('\n')) {
            if (line.contains('VGA') || line.contains('3D controller')) {
              gpuName = line.split(':').last.trim();
              _gpuNameCached = true;
              break;
            }
          }
        }
      } catch (_) {}
    }
  }

  // ── macOS ──

  static final _macOsMemoryPattern = RegExp(
    r'^\s*PhysMem:\s+(\d+(?:\.\d+)?)\s*([KMGT]?)B?\s+used\b[^\r\n]*?,\s*(\d+(?:\.\d+)?)\s*([KMGT]?)B?\s+unused\b',
    caseSensitive: false,
    multiLine: true,
  );

  /// Converts top's independently scaled used/unused quantities to GiB.
  @visibleForTesting
  static ({double usedGb, double totalGb})? parseMacOsMemory(String output) {
    final match = _macOsMemoryPattern.firstMatch(output);
    if (match == null) return null;

    double? inGb(String amount, String unit) {
      final value = double.tryParse(amount);
      if (value == null || !value.isFinite) return null;
      final scale = switch (unit.toUpperCase()) {
        'T' => 1024.0,
        'G' => 1.0,
        'M' => 1 / 1024,
        'K' => 1 / (1024 * 1024),
        _ => 1 / (1024 * 1024 * 1024),
      };
      final result = value * scale;
      return result.isFinite ? result : null;
    }

    final used = inGb(match.group(1)!, match.group(2)!);
    final unused = inGb(match.group(3)!, match.group(4)!);
    if (used == null || unused == null || !(used + unused).isFinite) {
      return null;
    }
    return (usedGb: used, totalGb: used + unused);
  }

  Future<void> _updateCpuRamMacOS(int generation) async {
    try {
      final result = await _runProbe('top', ['-l', '1', '-n', '0', '-s', '0']);
      if (!_isCurrent(generation)) return;
      if (result.exitCode == 0) {
        final output = result.stdout.toString();
        // CPU usage: parse "CPU usage: X% user, Y% sys, Z% idle"
        final cpuMatch = RegExp(r'(\d+\.?\d*)% idle').firstMatch(output);
        if (cpuMatch != null) {
          cpuPercent = (100.0 - (double.tryParse(cpuMatch.group(1)!) ?? 0)).clamp(0.0, 100.0).toDouble();
        }
        final memory = parseMacOsMemory(output);
        if (memory != null) {
          ramUsedGb = memory.usedGb;
          ramTotalGb = memory.totalGb;
          if (ramTotalGb > 0) ramPercent = ramUsedGb / ramTotalGb * 100;
        }
      }
    } catch (_) {}
  }

  Future<void> _updateGpuMacOS(int generation) async {
    if (_gpuNameCached) return;
    try {
      final result = await _runProbe('system_profiler', ['SPDisplaysDataType']);
      if (!_isCurrent(generation)) return;
      if (result.exitCode == 0) {
        final match = RegExp(r'Chipset Model:\s*(.+)').firstMatch(result.stdout.toString());
        if (match != null) {
          gpuName = match.group(1)!.trim();
          _gpuNameCached = true;
        }
      }
    } catch (_) {}
  }
}

/// Win32 MEMORYSTATUSEX 结构（kernel32!GlobalMemoryStatusEx）。
///
/// All fields are required: dwLength must report the full 64-byte native layout.
@visibleForTesting
final class WindowsMemoryStatusEx extends Struct {
  @Uint32()
  external int dwLength;
  @Uint32()
  external int dwMemoryLoad;
  @Uint64()
  external int ullTotalPhys;
  @Uint64()
  external int ullAvailPhys;
  @Uint64()
  external int ullTotalPageFile;
  @Uint64()
  external int ullAvailPageFile;
  @Uint64()
  external int ullTotalVirtual;
  @Uint64()
  external int ullAvailVirtual;
  @Uint64()
  external int ullAvailExtendedVirtual;
}
