import 'dart:io';
import 'package:archive/archive.dart';

import 'diagnostic_trace.dart';

class FfmpegInstaller {
  // Keep installer tests inside an isolated directory, away from SDK binaries.
  static Directory? directoryOverride;

  static String get _appDir =>
      directoryOverride?.path ?? Directory(Platform.resolvedExecutable).parent.path;
  static String get ffmpegPath => Platform.isWindows
      ? '$_appDir${Platform.pathSeparator}ffmpeg.exe'
      : '$_appDir${Platform.pathSeparator}ffmpeg';
  static String get ffprobePath => Platform.isWindows
      ? '$_appDir${Platform.pathSeparator}ffprobe.exe'
      : '$_appDir${Platform.pathSeparator}ffprobe';

  static bool get isInstalled => File(ffmpegPath).existsSync() && File(ffprobePath).existsSync();

  /// 解析实际可用的 ffmpeg 可执行路径（供 UI 层的预览/缩略图等本地调用使用）。
  /// 优先级：用户配置的 [configured] 路径 → 程序目录内置二进制 → PATH 上的 `ffmpeg`。
  /// 之前各处硬编码 `'ffmpeg'`，导致通过「内置安装」装好 FFmpeg、但没装进 PATH 的用户，
  /// 缩略图/预览/截取全部静默失败。
  /// Android 上无 PATH 概念：AppState 初始化时把内置 ffmpeg 路径注入 [configuredFfmpeg]。
  static String configuredFfmpeg = '';
  static String resolveFfmpeg({String? configured}) {
    final cfg = (configured ?? configuredFfmpeg).trim();
    if (cfg.isNotEmpty && File(cfg).existsSync()) return cfg;
    if (File(ffmpegPath).existsSync()) return ffmpegPath;
    return 'ffmpeg';
  }

  static Future<bool> checkSystemFfmpeg({DiagnosticTrace? trace}) async {
    final span = trace?.begin('installer.verify', details: {'method': 'system'});
    try {
      final r = await Process.run('ffmpeg', ['-version']);
      span?.finish(success: r.exitCode == 0, details: {
        'checkCount': 1, 'exitCode': r.exitCode,
        if (r.exitCode != 0) 'failureType': 'exit_code',
      });
      return r.exitCode == 0;
    } catch (error) {
      span?.finish(success: false, error: error, details: {'checkCount': 0, 'failureType': 'process_start'});
      return false;
    }
  }

  static Future<void> _withInstallTrace(
    DiagnosticTrace? trace,
    String method,
    Future<void> Function(DiagnosticSpan? span) action,
  ) async {
    final span = trace?.begin('ffmpeg.install', details: {'method': method});
    try {
      await action(span);
      span?.finish(success: true);
    } catch (error) {
      span?.finish(success: false, error: error, details: {'failureType': 'installation'});
      rethrow;
    }
  }

  // ── Linux/macOS 包管理器安装 ──

  static (String, List<String>) _detectPackageManager() {
    if (Platform.isMacOS) {
      if (File('/opt/homebrew/bin/brew').existsSync() || File('/usr/local/bin/brew').existsSync()) {
        return ('brew', ['install', 'ffmpeg']);
      }
      throw Exception('未检测到 Homebrew，请先安装: https://brew.sh');
    }
    if (File('/usr/bin/apt').existsSync()) return ('apt', ['install', '-y', 'ffmpeg']);
    if (File('/usr/bin/dnf').existsSync()) return ('dnf', ['install', '-y', 'ffmpeg']);
    if (File('/usr/bin/pacman').existsSync()) return ('pacman', ['-S', '--noconfirm', 'ffmpeg']);
    throw Exception('未检测到支持的包管理器 (apt/dnf/pacman)');
  }

  static Future<void> installViaPackageManager({
    required void Function(String status) onStatus,
    required void Function(double progress) onProgress,
    DiagnosticTrace? trace,
  }) => _withInstallTrace(trace, 'package_manager', (span) async {
    span?.record('installer.phase', details: {'phase': 'detect'});
    final (cmd, args) = _detectPackageManager();
    span?.record('installer.phase', details: {'phase': 'launch', 'manager': cmd});
    onStatus('正在通过 $cmd 安装 FFmpeg...');
    onProgress(0.1);

    late Process process;
    if (Platform.isMacOS) {
      process = await Process.start(cmd, args);
    } else {
      // pkexec 并非所有发行版都预装（Ubuntu 23.10+/Debian 12+），失败时回退到 sudo
      try {
        process = await Process.start('pkexec', [cmd, ...args]);
      } catch (_) {
        try {
          process = await Process.start('sudo', [cmd, ...args]);
        } catch (_) {
          throw Exception('需要 root 权限安装 FFmpeg，但未找到 pkexec 或 sudo。手动安装: sudo $cmd ${args.join(' ')}');
        }
      }
    }

    process.stdout.transform(const SystemEncoding().decoder).listen((line) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) onStatus(trimmed);
    });

    process.stderr.transform(const SystemEncoding().decoder).listen((line) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) onStatus(trimmed);
    });

    final exitCode = await process.exitCode;
    span?.record('installer.process.exit', details: {'exitCode': exitCode, if (exitCode != 0) 'failureType': 'exit_code'});
    if (exitCode != 0) {
      throw Exception('$cmd 安装失败 (exit code: $exitCode)\n手动安装: sudo $cmd ${args.join(' ')}');
    }

    onProgress(0.8);
    onStatus('正在验证...');
    span?.record('installer.phase', details: {'phase': 'verify', 'checkCount': 1});
    final ok = await checkSystemFfmpeg(trace: trace);
    if (!ok) {
      throw Exception('安装完成但 FFmpeg 验证失败');
    }
    onStatus('安装完成！');
    onProgress(1.0);
  });

  // ── Winget 安装 ──

  static Future<void> installViaWinget({
    required void Function(String status) onStatus,
    required void Function(double progress) onProgress,
    required void Function(bool slow) onSpeedWarning,
    DiagnosticTrace? trace,
  }) => _withInstallTrace(trace, 'winget', (span) async {
    span?.record('installer.phase', details: {'phase': 'launch'});
    onStatus('正在通过 winget 安装 FFmpeg...');
    onProgress(0.1);

    final process = await Process.start('winget', [
      'install', 'Gyan.FFmpeg', '--accept-source-agreements', '--accept-package-agreements',
    ], runInShell: true);

    final sw = Stopwatch()..start();
    var progressVal = 0.1;

    process.stdout.transform(const SystemEncoding().decoder).listen((line) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) onStatus(trimmed);
      final m = RegExp(r'(\d+)%').firstMatch(trimmed);
      if (m != null) {
        progressVal = int.parse(m.group(1)!) / 100;
        onProgress(progressVal);
      }
    });

    process.stderr.transform(const SystemEncoding().decoder).listen((line) {
      if (line.trim().isNotEmpty) onStatus(line.trim());
    });

    Future.delayed(const Duration(seconds: 30), () {
      if (sw.isRunning && progressVal < 0.3) onSpeedWarning(true);
    });

    final exitCode = await process.exitCode;
    span?.record('installer.process.exit', details: {'exitCode': exitCode, if (exitCode != 0) 'failureType': 'exit_code'});
    sw.stop();

    if (exitCode == 0) {
      onStatus('winget 安装完成');
      onProgress(1.0);
    } else {
      throw Exception('winget 安装失败 (exit code: $exitCode)');
    }
  });

  static Future<void> importFromZips({
    required String ffmpegZipPath,
    required String ffprobeZipPath,
    required void Function(String status) onStatus,
    required void Function(double progress) onProgress,
    DiagnosticTrace? trace,
  }) => _withInstallTrace(trace, 'archive', (span) async {
    span?.record('installer.phase', details: {'phase': 'preflight'});
    // [FIX L-4] 保护用户原有可用 ffmpeg：升级前若已存在可运行的版本则先备份，
    // 仅当「本次安装事务内」新二进制验证失败且此前无可用版本时，才清理本次写入的文件。
    // 任何异常都不应删除用户此前可用的 ffmpeg。
    final prevWorking = isInstalled && await verifyInstalled(trace: trace);
    String? backupDir;
    span?.record('installer.phase', details: {'phase': 'backup', 'previousWorking': prevWorking});
    if (prevWorking) {
      backupDir = '$_appDir${Platform.pathSeparator}'
          'ffmpegpp_bak_${DateTime.now().microsecondsSinceEpoch}';
      try {
        Directory(backupDir).createSync(recursive: true);
        final ext = Platform.isWindows ? '.exe' : '';
        File(ffmpegPath).copySync('$backupDir${Platform.pathSeparator}ffmpeg$ext');
        File(ffprobePath).copySync('$backupDir${Platform.pathSeparator}ffprobe$ext');
      } catch (error) {
        // Never replace a working installation without a complete backup.
        try {
          Directory(backupDir).deleteSync(recursive: true);
        } catch (_) {}
        throw Exception('无法备份已安装的 FFmpeg，已取消安装: $error');
      }
    }

    try {
      onStatus('正在解压 ffmpeg...');
      onProgress(0.3);
      final ffmpegExeName = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
      final ffprobeExeName = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
      span?.record('installer.phase', details: {'phase': 'extract', 'binary': 'ffmpeg'});
      await _extractExeFromZip(ffmpegZipPath, ffmpegExeName, ffmpegPath, span);
      onStatus('正在解压 ffprobe...');
      onProgress(0.7);
      span?.record('installer.phase', details: {'phase': 'extract', 'binary': 'ffprobe'});
      await _extractExeFromZip(ffprobeZipPath, ffprobeExeName, ffprobePath, span);
      // 验证提取的二进制是否可正常运行
      onStatus('正在验证...');
      onProgress(0.9);
      span?.record('installer.phase', details: {'phase': 'verify', 'checkCount': 2});
      if (!await verifyInstalled(trace: trace)) {
        // [FIX L-4] 交由下方 catch 统一处理，不再在此直接 uninstall
        throw Exception('提取的 FFmpeg 二进制无法正常运行');
      }
      onStatus('安装完成！');
      onProgress(1.0);
    } catch (e) {
      span?.record('installer.phase', details: {'phase': 'rollback', 'restoreBackup': backupDir != null});
      // [FIX L-4] 本次安装事务失败：
      // - 若此前有可用版本，恢复备份（绝不删除用户原有 ffmpeg）；
      // - 仅当此前不存在可用版本时，才清理本次写入的可能损坏的文件。
      if (backupDir != null) {
        try {
          final ext = Platform.isWindows ? '.exe' : '';
          File('$backupDir${Platform.pathSeparator}ffmpeg$ext').copySync(ffmpegPath);
          File('$backupDir${Platform.pathSeparator}ffprobe$ext').copySync(ffprobePath);
        } catch (restoreError) {
          // Preserve the only complete copy if restoring the installation fails.
          throw Exception(
            'FFmpeg 安装失败: $e\n恢复失败，备份已保留在 $backupDir: $restoreError',
          );
        }
      } else {
        uninstall();
      }
      try {
        if (backupDir != null) Directory(backupDir).deleteSync(recursive: true);
      } catch (_) {}
      throw Exception('FFmpeg 安装失败: $e');
    }
  });

  static Future<void> _extractExeFromZip(String zipPath, String targetName, String destPath, DiagnosticSpan? span) async {
    final bytes = await File(zipPath).readAsBytes();
    span?.record('installer.decode.start', details: {'byteCount': bytes.length});
    // 解压炸弹防护必须在 decodeBytes 之前完成：decodeBytes 会把所有条目一次性
    // 解压到内存，事后再检查 file.size 已经太晚（M-8）。
    // 这里先从中央目录汇总声明的大小，超阈值直接拒绝，不做全量解压。
    final probe = ZipDecoder().decodeBytes(bytes, verify: false);
    var declaredTotal = 0;
    for (final f in probe) {
      if (!f.isFile) continue;
      declaredTotal += f.size;
      if (f.size > 512 * 1024 * 1024) {
        throw Exception('ZIP 条目过大 (${f.name}): ${(f.size / 1024 / 1024).toStringAsFixed(0)}MB');
      }
      // 高压缩比是 zip bomb 的典型特征（ffmpeg 二进制压缩比约 3-4 倍）。
      // [FIX L-4 / M-9] archive 4.x 的 ZipDecoder 产出的是 ArchiveFile，
      // 它本身没有 compressedSize —— 压缩后的字节数在解码时被写进了
      // `ArchiveFile.rawContent`（一个 ZipFile / FileContent），见 zip_decoder.dart 的
      // `ArchiveFile.file(filename, zf.uncompressedSize, zf)`。
      //
      // 旧写法是 `if (f is ZipFile) compressed = f.compressedSize;`：
      // ArchiveFile 与 ZipFile(extends FileContent) 之间**没有继承关系**，
      // 该判断恒为假 —— 既永远做不了炸弹检测，类型提升也失效，
      // 于是 compressedSize 报 undefined_getter。这是一条**编译错误**，
      // 会让 `flutter build` 直接失败（不只是分析告警）。
      // 现在改成判断 rawContent 的类型，既类型安全又确实能拿到压缩比。
      int? compressed;
      try {
        final raw = f.rawContent;
        if (raw is ZipFile) compressed = raw.compressedSize;
      } catch (_) {
        compressed = null;  // [FIX L-4] 读取异常：跳过炸弹检测，不中断解压
      }
      if (compressed != null && compressed > 0 && f.size / compressed > 200) {
        throw Exception('ZIP 条目压缩比异常 (${f.name})，疑似解压炸弹');
      }
    }
    span?.record('installer.decode', details: {'phase': 'probe', 'entryCount': probe.length, 'declaredBytes': declaredTotal});
    const maxTotal = 1024 * 1024 * 1024; // 全部条目解压后合计上限 1GB
    if (declaredTotal > maxTotal) {
      throw Exception('ZIP 解压后总大小过大: ${(declaredTotal / 1024 / 1024).toStringAsFixed(0)}MB');
    }

    final archive = ZipDecoder().decodeBytes(bytes);
    span?.record('installer.decode', details: {'phase': 'extract', 'entryCount': archive.length});
    for (final file in archive) {
      if (file.isFile && file.name.toLowerCase().endsWith(targetName.toLowerCase())) {
        // 安全检查：拒绝包含路径穿越的 ZIP 条目
        if (file.name.contains('..')) {
          throw Exception('ZIP 条目包含不安全路径: ${file.name}');
        }
        final content = file.content as List<int>;
        // 二次防护：声明与实际不符时同样拒绝
        if (content.length > 512 * 1024 * 1024) {
          throw Exception('$targetName 解压后过大 (${content.length} 字节)，已拒绝');
        }
        span?.record('installer.extract', details: {'byteCount': content.length, 'entryCount': 1});
        await File(destPath).writeAsBytes(content);
        // POSIX 平台（macOS/Linux）：提取的二进制需要可执行权限，
        // 否则运行 ffmpeg -version 会 Permission denied。
        if (!Platform.isWindows) {
          await Process.run('chmod', ['+x', destPath]);
        }
        // 提取后验证：文件大小应大于 1MB（合理的 ffmpeg 二进制下限）
        final extractedSize = content.length;
        if (extractedSize < 1024 * 1024) {
          await File(destPath).delete();
          throw Exception('$targetName 文件大小异常 ($extractedSize 字节)，已拒绝');
        }
        return;
      }
    }
    throw Exception('ZIP 中未找到 $targetName');
  }

  /// 验证已安装的 ffmpeg/ffprobe 是否可正常运行
  static Future<bool> verifyInstalled({DiagnosticTrace? trace}) async {
    final span = trace?.begin('installer.verify', details: {'method': 'bundled'});
    var checked = 0;
    try {
      final ffResult = await Process.run(ffmpegPath, ['-version']);
      checked++;
      span?.record('installer.verify.binary', details: {'binary': 'ffmpeg', 'exitCode': ffResult.exitCode});
      final fpResult = await Process.run(ffprobePath, ['-version']);
      checked++;
      span?.record('installer.verify.binary', details: {'binary': 'ffprobe', 'exitCode': fpResult.exitCode});
      final success = ffResult.exitCode == 0 && fpResult.exitCode == 0;
      span?.finish(success: success, details: {'checkCount': checked, if (!success) 'failureType': 'exit_code'});
      return success;
    } catch (error) {
      span?.finish(success: false, error: error, details: {'checkCount': checked, 'failureType': 'process_start'});
      return false;
    }
  }

  static void uninstall() {
    try { if (File(ffmpegPath).existsSync()) File(ffmpegPath).deleteSync(); } catch (_) {}
    try { if (File(ffprobePath).existsSync()) File(ffprobePath).deleteSync(); } catch (_) {}
  }
}
