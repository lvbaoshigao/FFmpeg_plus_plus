import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/log_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/log_view.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_card.dart';
import 'package:ffmpegpp_gui/widgets/log_record_card.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const memoryKey = LogGroupingKey(namespace: 'runtime', event: 'memory');
const captureLogs = bool.fromEnvironment('LOG_CAPTURE');

LogEntry sample(
  int minute,
  String message, {
  LogGroupingKey? key = memoryKey,
  String category = 'info',
}) => LogEntry(
  timestamp: DateTime(2026, 12, 8, 12, minute),
  message: message,
  category: category,
  groupingKey: key,
);

class _LogState extends AppState {
  _LogState(this.raw);
  final List<LogEntry> raw;
  final settings = AppConfig(debugMode: true, language: 'en');

  @override
  AppConfig get config => settings;
  @override
  List<LogEntry> get logEntries => List.unmodifiable(raw);
}

Future<_LogState> _pumpLogs(
  WidgetTester tester,
  List<LogEntry> raw, {
  Brightness brightness = Brightness.dark,
  bool highContrast = false,
  double textScale = 1,
  Size size = const Size(800, 600),
  double? pageWidth,
  bool mobile = true,
  TextDirection direction = TextDirection.ltr,
}) async {
  debugIsMobilePlatformOverride = mobile;
  addTearDown(() => debugIsMobilePlatformOverride = null);
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = _LogState(raw);
  addTearDown(state.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? AppTheme.dark(fontFamily: captureLogs ? 'Noto Sans CJK SC' : '')
            : AppTheme.light(fontFamily: captureLogs ? 'Noto Sans CJK SC' : ''),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            highContrast: highContrast,
            disableAnimations: true,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: Center(
          child: SizedBox(
            width: pageWidth,
            child: const RepaintBoundary(
              key: ValueKey('log-render-boundary'),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0xFFFF70DC),
                      Color(0xFF80FF39),
                      Color(0xFF0024FF),
                    ],
                  ),
                ),
                child: LogPage(embedded: true),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return state;
}

Future<void> _pumpLogUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> chooseAction(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('log-actions')));
  await _pumpLogUi(tester);
  await tester.tap(find.text(label));
  await _pumpLogUi(tester);
}

Future<void> _openLogFilters(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('log-actions')));
  await _pumpLogUi(tester);
  await tester.tap(find.byKey(const ValueKey('log-filter-toggle')));
  await _pumpLogUi(tester);
}

Future<void> _chooseLogFilter(WidgetTester tester, String category) async {
  await _openLogFilters(tester);
  final option = find.byKey(ValueKey('log-filter-option-$category'));
  await tester.ensureVisible(option);
  await _pumpLogUi(tester);
  await tester.tap(option);
  await _pumpLogUi(tester);
}

double contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!captureLogs) return;
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('log-render-boundary')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('test/log_artifacts/$name.png');
    await file.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!captureLogs) return;
    for (final (family, path) in [
      (
        'Noto Sans CJK SC',
        '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      ),
      ('monospace', '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf'),
    ]) {
      final loader = FontLoader(family);
      loader.addFont(
        Future.value(ByteData.sublistView(await File(path).readAsBytes())),
      );
      await loader.load();
    }
  });
  testWidgets(
    'narrow desktop uses page constraints for filters and a round menu',
    (tester) async {
      await _pumpLogs(
        tester,
        [sample(0, 'A log entry', key: null)],
        mobile: false,
        size: const Size(1200, 800),
        pageWidth: 360,
      );
      expect(find.byKey(const ValueKey('log-desktop-filters')), findsNothing);
      final menu = find.byKey(const ValueKey('log-actions'));
      expect(menu, findsOneWidget);
      final bubble = find.ancestor(
        of: menu,
        matching: find.byType(MobileGlassPill),
      );
      expect(bubble, findsOneWidget);
      expect(tester.getSize(bubble), const Size(44, 44));
      await _chooseLogFilter(tester, 'info');
      expect(find.text('Logs · Info'), findsOneWidget);
      expect(find.text('A log entry'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('desktop filter selection survives shrinking and expanding', (
    tester,
  ) async {
    await _pumpLogs(
      tester,
      [
        sample(0, 'Error entry', key: null, category: 'error'),
        sample(1, 'Info entry', key: null),
      ],
      mobile: false,
      size: const Size(1200, 800),
    );
    expect(find.byKey(const ValueKey('log-desktop-filters')), findsOneWidget);
    expect(find.byType(FilterChip), findsNWidgets(9));
    await tester.tap(find.byKey(const ValueKey('log-desktop-filter-error')));
    await _pumpLogUi(tester);
    expect(find.text('Error entry'), findsOneWidget);
    expect(find.text('Info entry'), findsNothing);

    tester.view.physicalSize = const Size(420, 800);
    await _pumpLogUi(tester);
    expect(find.byKey(const ValueKey('log-desktop-filters')), findsNothing);
    expect(find.text('Logs · Error'), findsOneWidget);
    await _chooseLogFilter(tester, 'info');
    expect(find.text('Info entry'), findsOneWidget);
    expect(find.text('Error entry'), findsNothing);

    tester.view.physicalSize = const Size(1200, 800);
    await _pumpLogUi(tester);
    expect(find.byKey(const ValueKey('log-desktop-filters')), findsOneWidget);
    expect(
      tester
          .widget<FilterChip>(
            find.byKey(const ValueKey('log-desktop-filter-info')),
          )
          .selected,
      isTrue,
    );
    expect(find.text('Info entry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final mobile in [false, true]) {
    testWidgets('all nine filters stay selectable at 320px on mobile=$mobile', (
      tester,
    ) async {
      const labels = {
        'error': 'Error',
        'warn': 'Warning',
        'info': 'Info',
        'ffmpeg': 'FFmpeg',
        'progress': 'Progress',
        'trace': 'Trace',
        'audit': 'Audit',
        'general': 'General',
      };
      await _pumpLogs(
        tester,
        [
          for (final category in labels.keys)
            sample(0, 'Entry for $category', category: category, key: null),
        ],
        mobile: mobile,
        size: const Size(320, 760),
      );
      expect(find.byKey(const ValueKey('log-desktop-filters')), findsNothing);
      for (final filter in labels.entries) {
        await _chooseLogFilter(tester, filter.key);
        expect(find.text('Logs · ${filter.value}'), findsOneWidget);
        expect(find.byType(LogRecordCard), findsOneWidget);
        expect(find.text('Entry for ${filter.key}'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await _chooseLogFilter(tester, 'all');
      expect(find.text('Logs'), findsOneWidget);
      expect(find.byType(LogRecordCard), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('single log action stays circular with enlarged text', (
    tester,
  ) async {
    await _pumpLogs(
      tester,
      [sample(0, 'A log entry')],
      mobile: false,
      textScale: 2.6,
      size: const Size(320, 760),
    );
    final bubble = find.ancestor(
      of: find.byKey(const ValueKey('log-actions')),
      matching: find.byType(MobileGlassPill),
    );
    expect(tester.getSize(bubble), const Size(44, 44));
    await _chooseLogFilter(tester, 'general');
    expect(find.text('Logs · General'), findsOneWidget);
    expect(find.text('No logs yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the scrollable log region shares one public reading card', (
    tester,
  ) async {
    await _pumpLogs(tester, [sample(0, 'RSS 240.1MB')]);
    final list = find.byKey(const ValueKey('log-list'));
    expect(list, findsOneWidget);
    expect(
      find.ancestor(of: list, matching: find.byType(AppCard)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('log-reading-surface')), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('log-list')),
        matching: find.byType(AppCard),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'merged row displays latest values, count and retained time range',
    (tester) async {
      final first = sample(0, 'RSS 240.1MB · 图片缓存 4.1MB/2张');
      final latest = sample(2, 'RSS 263.7MB · 图片缓存 6.2MB/4张');
      await _pumpLogs(tester, [first, latest]);
      expect(find.byType(LogRecordCard), findsOneWidget);
      expect(find.text(latest.message), findsOneWidget);
      expect(find.text(first.message), findsNothing);
      expect(find.textContaining('×2', findRichText: true), findsOneWidget);
      expect(find.text('12:00:00.000 – 12:02:00.000 · 2m 0s'), findsOneWidget);
      await _capture(tester, 'merged-dark-800');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('group details preserve each original message and timestamp', (
    tester,
  ) async {
    final raw = [sample(0, 'RSS 240.1MB'), sample(2, 'RSS 263.7MB')];
    await _pumpLogs(tester, raw);
    await tester.tap(find.byTooltip('Expand log'));
    await tester.pump();
    await tester.tap(find.byTooltip('View full log'));
    await _pumpLogUi(tester);
    expect(find.byKey(const ValueKey('log-details-list')), findsOneWidget);
    final details = find.byKey(const ValueKey('log-details-list'));
    expect(
      find.descendant(
        of: details,
        matching: find.text(formatLogEntry(raw.first)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: details,
        matching: find.text(formatLogEntry(raw.last)),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('copy all and group copy preserve raw chronology and values', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final first = sample(0, 'RSS 240.1MB');
    final unrelated = sample(1, '任务 2 完成', key: null);
    final latest = sample(2, 'RSS 263.7MB');
    final raw = [first, unrelated, latest];
    await _pumpLogs(tester, raw);
    await chooseAction(tester, 'Copy all');
    expect(copied, raw.map(formatLogEntry).join('\n'));
    final memoryRow = find.byType(LogRecordCard).last;
    await tester.tap(
      find.descendant(of: memoryRow, matching: find.byTooltip('Expand log')),
    );
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: memoryRow,
        matching: find.byTooltip('Copy original logs'),
      ),
    );
    await tester.pump();
    expect(copied, [first, latest].map(formatLogEntry).join('\n'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'individual mode reveals samples without merging numeric messages',
    (tester) async {
      final raw = [sample(0, 'RSS 240.1MB'), sample(2, 'RSS 263.7MB')];
      await _pumpLogs(tester, raw);
      await chooseAction(tester, 'Show individual logs');
      expect(find.byType(LogRecordCard), findsNWidgets(2));
      expect(find.text(raw.first.message), findsOneWidget);
      expect(find.text(raw.last.message), findsOneWidget);
      expect(find.byKey(const ValueKey('log-group-time-range')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      '$brightness reading film protects body and secondary contrast over any wallpaper',
      (tester) async {
        await _pumpLogs(tester, [
          sample(0, 'RSS 240.1MB'),
        ], brightness: brightness);
        final film = tester
            .widget<ColoredBox>(find.byKey(const ValueKey('log-reading-wash')))
            .color;
        final scheme =
            (brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light())
                .colorScheme;
        await _capture(tester, 'reading-${brightness.name}-800');
        expect(
          film.a,
          lessThan(1),
          reason: 'The local wash must retain visible glass transmission.',
        );
        for (final background in [
          Colors.black,
          Colors.white,
          const Color(0xFFFF70DC),
          const Color(0xFF80FF39),
        ]) {
          final surface = Color.alphaBlend(film, background);
          for (final ink in [scheme.onSurface, scheme.onSurfaceVariant]) {
            expect(contrast(ink, surface), greaterThanOrEqualTo(4.5));
          }
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$brightness high contrast stays readable at 320px and 2.6x text in RTL',
      (tester) async {
        await _pumpLogs(
          tester,
          [
            sample(0, 'RSS 240.1MB · 图片缓存 4.1MB/2张'),
            sample(2, 'RSS 263.7MB · 图片缓存 6.2MB/4张'),
          ],
          brightness: brightness,
          highContrast: true,
          textScale: 2.6,
          size: const Size(320, 760),
          direction: TextDirection.rtl,
        );
        final card = find.byKey(const ValueKey('log-reading-surface'));
        expect(
          find.descendant(of: card, matching: find.byType(BackdropFilter)),
          findsNothing,
        );
        expect(
          find.text('12:00:00.000 – 12:02:00.000 · 2m 0s'),
          findsOneWidget,
        );
        await _capture(tester, 'high-contrast-${brightness.name}-320');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'long retained history stays lazy and scrolls inside one surface',
    (tester) async {
      await _pumpLogs(
        tester,
        [for (var i = 0; i < 1500; i++) sample(i, '任务 $i 的完整日志信息', key: null)],
        size: const Size(1200, 800),
        mobile: false,
      );
      expect(find.byKey(const ValueKey('log-reading-surface')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('log-list')),
          matching: find.byType(AppCard),
        ),
        findsOneWidget,
      );
      expect(find.byType(LogRecordCard).evaluate().length, lessThan(40));
      await tester.drag(
        find.byKey(const ValueKey('log-list')),
        const Offset(0, -500),
      );
      await _pumpLogUi(tester);
      expect(find.byType(LogRecordCard).evaluate().length, lessThan(40));
      expect(find.byKey(const ValueKey('log-reading-surface')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('log-list')),
          matching: find.byType(AppCard),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
