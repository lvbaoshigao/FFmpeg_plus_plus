import 'dart:io';

import 'package:ffmpegpp_gui/services/preview/bounded_preview_process.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final hasPython = Platform.isLinux && File('/usr/bin/python3').existsSync();
  final hasFfmpeg = Platform.isLinux && File('/usr/bin/ffmpeg').existsSync();
  final guard = Platform.environment['FFMPEGPP_LINUX_PREVIEW_GUARD'];

  test('real child drains both noisy pipes with bounded retention', () async {
    final process = BoundedPreviewProcess(maxOutputBytes: 4096);
    final result = await process.run('/usr/bin/python3', [
      '-c',
      'import os; os.write(1,b"x"*2097152); os.write(2,b"y"*2097152)',
    ]);
    expect(result.succeeded, isTrue);
    expect(result.stdout.length, 4096);
    expect(result.stderr.length, 4096);
    expect(result.stdoutBytes, 2097152);
    expect(result.stderrBytes, 2097152);
    expect(process.pid, isNull);
  }, skip: !hasPython);

  test('cancellation during spawn reaps a real child', () async {
    final process = BoundedPreviewProcess();
    final result = process.run('/usr/bin/python3', [
      '-c',
      'import time; time.sleep(60)',
    ]);
    await process.cancel();
    expect((await result).cancelled, isTrue);
    expect(process.pid, isNull);
  }, skip: !hasPython);

  test('timeout escalates past an ignored TERM and reaps child', () async {
    final process = BoundedPreviewProcess(
      timeout: const Duration(milliseconds: 300),
    );
    final clock = Stopwatch()..start();
    final pending = process.run('/usr/bin/python3', [
      '-c',
      'import signal,time; signal.signal(signal.SIGTERM,signal.SIG_IGN); time.sleep(60)',
    ]);
    while (process.pid == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final pid = process.pid!;
    final result = await pending;
    expect(result.timedOut, isTrue);
    expect(result.succeeded, isFalse);
    expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
    expect(File('/proc/$pid/status').existsSync(), isFalse);
  }, skip: !hasPython);

  test('real runner guard owns and cancels FFmpeg process group', () async {
    final process = BoundedPreviewProcess(linuxGuardExecutable: guard);
    final pending = process.run('/usr/bin/ffmpeg', [
      '-hide_banner',
      '-loglevel',
      'error',
      '-nostdin',
      '-re',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=48000',
      '-t',
      '60',
      '-f',
      'null',
      '-',
    ]);
    while (process.pid == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final pid = process.pid!;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final stat = File(
      '/proc/$pid/stat',
    ).readAsStringSync().split(') ').last.split(' ');
    expect(int.parse(stat[2]), pid);
    expect(int.parse(stat[3]), pid);
    await process.cancel();
    expect((await pending).cancelled, isTrue);
    expect(File('/proc/$pid/status').existsSync(), isFalse);
  }, skip: !hasFfmpeg || guard == null || !File(guard).existsSync());

  test('cancelling before start never spawns', () async {
    final process = BoundedPreviewProcess();
    await process.cancel();
    final result = await process.run('/nonexistent/ffmpeg', []);
    expect(result.cancelled, isTrue);
    expect(process.pid, isNull);
  });

  test('real FFmpeg preview extraction is cancelled and awaited', () async {
    final process = BoundedPreviewProcess();
    final pending = process.run('/usr/bin/ffmpeg', [
      '-hide_banner',
      '-loglevel',
      'error',
      '-nostdin',
      '-re',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=48000',
      '-t',
      '60',
      '-f',
      'null',
      '-',
    ]);
    while (process.pid == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final pid = process.pid!;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await process.cancel();
    expect((await pending).cancelled, isTrue);
    expect(File('/proc/$pid/status').existsSync(), isFalse);
  }, skip: !hasFfmpeg);
}
