import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_permissions.dart';
import 'package:ffmpegpp_gui/plugins/plugin_runtime.dart';
import 'package:ffmpegpp_gui/plugins/plugin_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class ManualClock extends Stopwatch {
  int micros = 0;
  bool running = false;
  void advance(int milliseconds) {
    if (running) micros += milliseconds * 1000;
  }

  @override
  int get elapsedMicroseconds => micros;
  @override
  void start() {
    running = true;
  }

  @override
  void stop() {
    running = false;
  }
}

Matcher code(String value) =>
    isA<PluginException>().having((e) => e.code, 'code', value);
void active() {}

void main() {
  test(
    'trusted guest CPU accumulates across fresh WASM continuations',
    () async {
      final clock = ManualClock();
      final budget = PluginInvocationBudget(1000, clock: clock);
      for (var i = 0; i < 3; i++) {
        await budget.waitForGuest(
          () async {
            clock.advance(8000); // Native queue/transport is excluded.
            return const PluginRuntimeResult({}, 300000);
          },
          const Duration(seconds: 20),
          active,
        );
      }
      expect(budget.remainingMs, 100);
      await expectLater(
        budget.waitForGuest(
          () async => const PluginRuntimeResult({}, 100000),
          const Duration(seconds: 20),
          active,
        ),
        throwsA(code('timeout')),
      );
    },
  );
  test('unmetered runtime and old IO still consume wall time', () async {
    final clock = ManualClock();
    final budget = PluginInvocationBudget(1000, clock: clock);
    await expectLater(
      budget.wait(
        Future<void>(() {
          clock.advance(1000);
        }),
        active,
      ),
      throwsA(code('timeout')),
    );
  });
  test('host continuation IDs and sixteen request limit are cumulative', () {
    final budget = PluginInvocationBudget(5000);
    for (var i = 0; i < 16; i++) {
      budget.beginRequest('io-$i', active);
    }
    expect(
      () => budget.beginRequest('new-id', active),
      throwsA(code('host_budget')),
    );
    final second = PluginInvocationBudget(5000)..beginRequest('failed', active);
    expect(
      () => second.beginRequest('failed', active),
      throwsA(code('host_budget')),
    );
  });
  test('old content budget remains 128KiB per response and 2MiB total', () {
    final budget = PluginInvocationBudget(5000);
    for (var i = 0; i < 16; i++) {
      budget.consume(pluginMaxHostBytes);
    }
    expect(() => budget.consume(1), throwsA(code('host_budget')));
    expect(
      () => PluginInvocationBudget(5000).consume(pluginMaxHostBytes + 1),
      throwsA(code('host_budget')),
    );
  });
  test(
    'analysis excludes long wall time without resetting guest or IO counters',
    () async {
      final host = ManualClock();
      final analysis = ManualClock();
      final budget = PluginInvocationBudget(
        1000,
        clock: host,
        analysisClock: () => analysis,
      );
      host.advance(100);
      await budget.waitForGuest(
        () async => const PluginRuntimeResult({}, 200000),
        const Duration(seconds: 1),
        active,
      );
      budget.beginAnalysis('analysis', 3, active);
      await budget.analyze(
        (timeout, check) async {
          expect(timeout.inMilliseconds, 120000);
          host.advance(60000);
          analysis.advance(60000);
          check();
        },
        maxWallTimeMs: 120000,
        maxTotalWallTimeMs: 240000,
        checkActive: active,
        cancel: active,
      );
      expect(budget.remainingMs, 700);
      expect(
        () => budget.beginRequest('analysis', active),
        throwsA(code('host_budget')),
      );
      host.advance(700);
      expect(() => budget.remainingMs, throwsA(code('timeout')));
    },
  );
  test(
    'analysis failure time accumulates and exact deadline is terminal',
    () async {
      final clocks = <ManualClock>[];
      final budget = PluginInvocationBudget(
        5000,
        analysisClock: () {
          final clock = ManualClock();
          clocks.add(clock);
          return clock;
        },
      );
      for (var i = 0; i < 2; i++) {
        await budget.analyze(
          (timeout, check) async {
            clocks.last.advance(100000);
          },
          maxWallTimeMs: 120000,
          maxTotalWallTimeMs: 240000,
          checkActive: active,
          cancel: active,
        );
      }
      var cancels = 0;
      await expectLater(
        budget.analyze(
          (timeout, check) async {
            expect(timeout.inMilliseconds, 40000);
            clocks.last.advance(40000);
          },
          maxWallTimeMs: 120000,
          maxTotalWallTimeMs: 240000,
          checkActive: active,
          cancel: () {
            cancels++;
          },
        ),
        throwsA(code('analysis_timeout')),
      );
      expect(cancels, 1);
      await expectLater(
        budget.analyze(
          (_, _) async => fail('No dispatch after deadline'),
          maxWallTimeMs: 120000,
          maxTotalWallTimeMs: 240000,
          checkActive: active,
          cancel: active,
        ),
        throwsA(code('analysis_timeout')),
      );
    },
  );
  test('analysis bytes and attempts are independent cumulative ledgers', () {
    final budget = PluginInvocationBudget(5000);
    for (var i = 0; i < 3; i++) {
      budget.beginAnalysis('a$i', 3, active);
      budget.consumeAnalysisResponse(16384, 16384, 49152);
    }
    budget.consume(pluginMaxHostBytes); // Independent old I/O allowance.
    expect(
      () => budget.consumeAnalysisResponse(1, 16384, 49152),
      throwsA(code('host_budget')),
    );
    expect(
      () => budget.beginAnalysis('fourth', 3, active),
      throwsA(code('host_budget')),
    );
    expect(
      () =>
          PluginInvocationBudget(5000)
              .consumeAnalysisResponse(16385, 16384, 49152),
      throwsA(code('host_budget')),
    );
  });
  test('revoked analysis discards even successful late native reply', () async {
    var revoked = false;
    var cancelled = false;
    await expectLater(
      PluginInvocationBudget(5000).analyze(
        (_, _) async {
          revoked = true;
          return 42;
        },
        maxWallTimeMs: 120000,
        maxTotalWallTimeMs: 240000,
        checkActive: () {
          if (revoked) {
            throw const PluginException('revoked', code: 'stale_invocation');
          }
        },
        cancel: () {
          cancelled = true;
        },
      ),
      throwsA(code('stale_invocation')),
    );
    expect(cancelled, isTrue);
  });
  test('file and network permission envelopes remain compatible', () async {
    final root = await Directory.systemTemp.createTemp('fpp-io-budget-');
    addTearDown(() => root.delete(recursive: true));
    final storage = PluginStorage(root);
    await storage.initialize();
    final host = PluginPermissionHost(
      storage,
      httpGet: (_, _) async => PluginHttpResult(200, Uint8List.fromList([9])),
    );
    final permissions = PluginPermissions.fromJson({
      'files': {'read': true, 'write': true},
      'network': ['https://example.com'],
    });
    final grants = permissions.grantKeys;
    final budget = PluginInvocationBudget(5000);
    final write = await host.execute(
      'org.example.test',
      {
        'id': 'w',
        'method': 'file.write',
        'path': 'a.txt',
        'content_base64': 'AQI=',
      },
      permissions,
      grants,
      budget,
      active,
    );
    expect(write, {
      'id': 'w',
      'ok': true,
      'result': {'bytes': 2},
    });
    final read = await host.execute(
      'org.example.test',
      {'id': 'r', 'method': 'file.read', 'path': 'a.txt'},
      permissions,
      grants,
      budget,
      active,
    );
    expect(read['result'], {'content_base64': 'AQI=', 'bytes': 2});
    final http = await host.execute(
      'org.example.test',
      {'id': 'h', 'method': 'http.get', 'url': 'https://example.com/a'},
      permissions,
      grants,
      budget,
      active,
    );
    expect(http['ok'], isTrue);
    final denied = await host.execute(
      'org.example.test',
      {'id': 'd', 'method': 'http.get', 'url': 'https://other.test/a'},
      permissions,
      grants,
      budget,
      active,
    );
    expect(denied['ok'], isFalse);
  });
}
