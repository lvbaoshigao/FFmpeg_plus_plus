import 'package:ffmpegpp_gui/services/system_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows GPU subprocess cadence is bounded independently', () {
    final first = DateTime.utc(2026, 1, 1);
    expect(SystemMonitor.isWindowsGpuSampleDue(first, null), isTrue);
    expect(
      SystemMonitor.isWindowsGpuSampleDue(
        first.add(const Duration(seconds: 9)),
        first,
      ),
      isFalse,
    );
    expect(
      SystemMonitor.isWindowsGpuSampleDue(
        first.add(SystemMonitor.windowsGpuSampleInterval),
        first,
      ),
      isTrue,
    );
  });

  test('macOS top normalizes mixed G/M units before adding unused memory', () {
    final memory = SystemMonitor.parseMacOsMemory(
      'CPU usage: 10.0% user, 5.0% sys, 85.0% idle\n'
      'PhysMem: 12G used (1234M wired, 456M compressor), 512M unused.\n'
      'VM: 100T vsize, 0B swapins.',
    );

    expect(memory, isNotNull);
    expect(memory!.usedGb, 12);
    expect(memory.totalGb, 12.5);
    expect(memory.usedGb / memory.totalGb * 100, 96);
  });

  for (final fixture in <({String line, double used, double total})>[
    (line: 'PhysMem: 1536M used, 512M unused.', used: 1.5, total: 2),
    (line: 'PhysMem: 1048576K used, 1G unused.', used: 1, total: 2),
    (line: 'PhysMem: 1.25T used, 512G unused.', used: 1280, total: 1792),
    (line: 'PhysMem: 1073741824B used, 512MB unused.', used: 1, total: 1.5),
    (line: 'PhysMem: 1073741824 used, 0B unused.', used: 1, total: 1),
    (
      line: '  PhysMem: 1.5g used (0k wired), 512m unused.',
      used: 1.5,
      total: 2,
    ),
  ]) {
    test('macOS top parses ${fixture.line}', () {
      final memory = SystemMonitor.parseMacOsMemory(fixture.line);

      expect(memory, isNotNull);
      expect(memory!.usedGb, closeTo(fixture.used, 1e-12));
      expect(memory.totalGb, closeTo(fixture.total, 1e-12));
    });
  }

  test('macOS top ignores missing, unsupported or nonfinite memory values', () {
    for (final output in [
      '',
      'PhysMem: unknown used, 512M unused.',
      'PhysMem: 12P used, 512M unused.',
      'PhysMem: 12G used, -1M unused.',
      'PhysMem: 12G used\nVM: 512M unused.',
      'PhysMem: ${'9' * 400}G used, 512M unused.',
    ]) {
      expect(SystemMonitor.parseMacOsMemory(output), isNull, reason: output);
    }
  });
}
