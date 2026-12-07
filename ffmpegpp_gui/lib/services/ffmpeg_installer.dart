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
    const maxEntries = 4096;
    const maxEntryBytes = 512 * 1024 * 1024;
    const maxTotalBytes = 1024 * 1024 * 1024;
    final input = InputFileStream(zipPath);
    try {
      span?.record('installer.decode.start', details: {'byteCount': input.length});
      final directory = ZipDirectory();
      ZipFileHeader? selected;
      var entryCount = 0;
      var declaredTotal = 0;
      // Inspect only central-directory metadata. ZipDecoder also decompresses
      // symlink targets while listing, before application limits can run.
      for (final header in directory.headers(input, verify: true, files: false)) {
        if (++entryCount > maxEntries || directory.totalCentralDirectoryEntries > maxEntries) {
          throw Exception('ZIP 条目数量过多，最多允许 $maxEntries 个');
        }
        final name = header.filename;
        final mode = (header.externalFileAttributes >> 16) & 0xf000;
        if (mode == 0xa000) {
          throw Exception('ZIP 不允许符号链接: $name');
        }
        if (header.compressionMethod != 0 && header.compressionMethod != 8) {
          throw Exception('ZIP 不支持此压缩方法 (${header.compressionMethod}): $name');
        }
        if ((header.generalPurposeBitFlag & 1) != 0) {
          throw Exception('ZIP 不支持加密条目: $name');
        }
        final size = header.uncompressedSize;
        final compressed = header.compressedSize;
        if (size < 0 || compressed < 0 || compressed > input.totalLength) {
          throw Exception('ZIP 条目大小无效: $name');
        }
        if (size > maxEntryBytes) {
          throw Exception('ZIP 条目过大 ($name): ${(size / 1024 / 1024).toStringAsFixed(0)}MB');
        }
        declaredTotal += size;
        if (declaredTotal > maxTotalBytes) {
          throw Exception('ZIP 解压后总大小过大: ${(declaredTotal / 1024 / 1024).toStringAsFixed(0)}MB');
        }
        if (size > 0 && (compressed == 0 || size / compressed > 200)) {
          throw Exception('ZIP 条目压缩比异常 ($name)，疑似解压炸弹');
        }
        final isDirectory = name.endsWith('/') || name.endsWith(r'\') ||
            mode == 0x4000 || (header.externalFileAttributes & 0x10) != 0;
        if (!isDirectory && name.toLowerCase().endsWith(targetName.toLowerCase())) {
          if (name.contains('..')) {
            throw Exception('ZIP 条目包含不安全路径: $name');
          }
          selected ??= header;
        }
      }
      span?.record('installer.decode', details: {'phase': 'probe', 'entryCount': entryCount, 'declaredBytes': declaredTotal});
      if (directory.filePosition < 0) throw Exception('ZIP 中央目录无效');
      if (selected == null) throw Exception('ZIP 中未找到 $targetName');

      input.setPosition(selected.localHeaderOffset);
      final entry = ZipFile(selected)
        ..read(input, verify: true)
        ..verify = true
        ..throwOnError = true;
      // Local headers must not switch to encryption or a memory-heavy codec.
      if ((entry.flags & 1) != 0 ||
          (entry.compressionMethod != CompressionType.none &&
              entry.compressionMethod != CompressionType.deflate) ||
          entry.uncompressedSize != selected.uncompressedSize) {
        throw Exception('ZIP 本地条目与已验证的大小、压缩方法不兼容');
      }
      span?.record('installer.decode', details: {'phase': 'extract', 'entryCount': entryCount});
      final output = OutputFileStream(destPath);
      final int extractedSize;
      try {
        // archive bounds actual decoded bytes to the checked declared size;
        // stream only this binary to disk, including CRC verification.
        entry.decompress(output);
        extractedSize = output.length;
      } finally {
        await output.close();
      }
      span?.record('installer.extract', details: {'byteCount': extractedSize, 'entryCount': 1});
      if (extractedSize < 1024 * 1024) {
        await File(destPath).delete();
        throw Exception('$targetName 文件大小异常 ($extractedSize 字节)，已拒绝');
      }
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', destPath]);
      }
    } finally {
      await input.close();
    }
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
