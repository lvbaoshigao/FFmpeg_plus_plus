import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/app.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/log_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_neutral_surface.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/wallpaper_background.dart';
import 'package:ffmpegpp_gui/widgets/window_chrome.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _LogState extends AppState {
  @override
  final List<LogEntry> logEntries = [];
}

void main() {
  group('LogPage', () {
    late AppState state;

    setUp(() {
      state = _LogState();
      state.config
        ..autoCheckUpdate = false
        ..language = 'en'
        ..cardStyle = 'gray'
        ..menuStyle = 'gray';
    });
    tearDown(() => state.dispose());

    Future<void> showPage(WidgetTester tester, Widget page) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(home: page),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> showMobilePage(
      WidgetTester tester, {
      Size size = const Size(320, 700),
      double textScale = 1,
      String language = 'en',
    }) async {
      debugIsMobilePlatformOverride = true;
      addTearDown(() => debugIsMobilePlatformOverride = null);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      state.config
        ..language = language
        ..pillStyle = 'gray';
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const LogPage(embedded: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'mobile filters use a compact surface and natural label widths',
      (tester) async {
        await showMobilePage(tester);
        final surface = find.byKey(const ValueKey('log-mobile-filter-surface'));
        expect(tester.widget<MobileGlassPill>(surface).height, 32);
        expect(tester.getSize(surface).height, 32);
        final all = find.byKey(const ValueKey('log-mobile-filter-all'));
        final progress = find.byKey(
          const ValueKey('log-mobile-filter-progress'),
        );
        expect(
          tester.getSize(all).width,
          lessThan(tester.getSize(progress).width),
        );
        expect(
          tester
              .getSize(find.byKey(const ValueKey('log-mobile-filters')))
              .height,
          52,
        );
        expect(tester.takeException(), isNull);
      },
    );

    for (final scenario in [
      (size: const Size(320, 700), scale: 2.0, language: 'en'),
      (size: const Size(700, 320), scale: 2.0, language: 'en'),
      (size: const Size(320, 700), scale: 2.0, language: 'zh'),
    ]) {
      testWidgets(
        'mobile ${scenario.size} ${scenario.language} large labels stay readable and tappable',
        (tester) async {
          state.logEntries.addAll([
            LogEntry(
              timestamp: DateTime(2026),
              message: 'Progress message',
              category: 'progress',
            ),
            LogEntry(
              timestamp: DateTime(2026),
              message: 'Trace message',
              category: 'trace',
            ),
          ]);
          await showMobilePage(
            tester,
            size: scenario.size,
            textScale: scenario.scale,
            language: scenario.language,
          );
          final filters = find.byKey(const ValueKey('log-mobile-filters'));
          expect(
            tester.getTopLeft(find.text('Progress message')).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(filters).dy),
          );
          for (final category in [
            'all',
            'info',
            'ffmpeg',
            'progress',
            'error',
            'trace',
          ]) {
            final target = find.byKey(ValueKey('log-mobile-filter-$category'));
            final label = find.descendant(
              of: target,
              matching: find.byType(Text),
            );
            final paragraph = tester.renderObject<RenderParagraph>(label);
            expect(paragraph.didExceedMaxLines, isFalse, reason: category);
            expect(tester.getSize(target).width, greaterThanOrEqualTo(44));
            expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
            expect(
              tester.getSize(target).width,
              greaterThanOrEqualTo(paragraph.size.width + 16),
              reason: category,
            );
          }
          final trace = find.byKey(const ValueKey('log-mobile-filter-trace'));
          await tester.ensureVisible(trace);
          await tester.pumpAndSettle();
          final bounds = tester.getRect(trace);
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(scenario.size.width));
          await tester.tap(trace);
          await tester.pumpAndSettle();
          expect(find.text('Trace message'), findsOneWidget);
          expect(find.text('Progress message'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('should use only the desktop shell window chrome', (
      tester,
    ) async {
      state.config.veryVerboseLogs = true;
      state.selectNav(4);
      await showPage(tester, const AppShell(mobile: false));
      final slots = tester.widgetList<CachedPageSlot>(
        find.byType(CachedPageSlot, skipOffstage: false),
      );
      expect(state.selectedNav, 4);
      expect(slots.where((slot) => slot.active).single.child, isA<LogPage>());
      expect(find.byType(LogPage, skipOffstage: false), findsOneWidget);
      expect(find.byType(WallpaperBackground), findsOneWidget);
      expect(
        find.byType(WindowChromeBar),
        usesWindowChrome ? findsOneWidget : findsNothing,
      );
    });

    testWidgets('should keep the window chrome for a standalone route', (
      tester,
    ) async {
      await showPage(tester, const LogPage());
      expect(find.byType(WallpaperBackground), findsOneWidget);
      expect(
        find.byType(WindowChromeBar),
        usesWindowChrome ? findsOneWidget : findsNothing,
      );
    });

    for (final dark in [false, true]) {
      testWidgets('desktop filters share glass without opaque chips ($dark)', (
        tester,
      ) async {
        final theme = dark ? AppTheme.dark() : AppTheme.light();
        state.config.pillStyle = 'gray';
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: theme,
              builder: (context, child) => RepaintBoundary(
                key: const ValueKey('log-filter-capture'),
                child: child,
              ),
              home: const LogPage(embedded: true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('log-desktop-filter-surface')),
          findsOneWidget,
        );
        final info = tester.widget<FilterChip>(
          find.byKey(const ValueKey('log-desktop-filter-info')),
        );
        expect(info.color!.resolve({}), Colors.transparent);
        // Check painted pixels too: a transparent Ink alone still left the
        // native chip's default canvas Material visibly black.
        final chip = tester.getRect(
          find.byKey(const ValueKey('log-desktop-filter-info')),
        );
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('log-filter-capture')),
        );
        final painted = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            final x = (chip.left + 8).round();
            final y = chip.center.dy.round();
            final offset = (y * image.width + x) * 4;
            return Color.fromARGB(
              data!.getUint8(offset + 3),
              data.getUint8(offset),
              data.getUint8(offset + 1),
              data.getUint8(offset + 2),
            );
          } finally {
            image.dispose();
          }
        });
        expect(painted, AppNeutralSurface.card(theme.brightness));
        final selected = tester.widget<FilterChip>(
          find.byKey(const ValueKey('log-desktop-filter-all')),
        );
        expect(
          selected.color!.resolve({WidgetState.selected}),
          isNot(Colors.transparent),
        );
        await tester.tap(find.byKey(const ValueKey('log-desktop-filter-info')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilterChip>(
                find.byKey(const ValueKey('log-desktop-filter-info')),
              )
              .selected,
          isTrue,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('should filter diagnostic entries separately from errors', (
      tester,
    ) async {
      final timestamp = DateTime(2026);
      state.logEntries.addAll([
        LogEntry(
          timestamp: timestamp,
          message: '[process] start',
          category: 'trace',
        ),
        LogEntry(
          timestamp: timestamp,
          message: 'An unrelated failure',
          category: 'error',
        ),
      ]);
      await showPage(tester, const LogPage());
      expect(find.text('[process] start'), findsOneWidget);
      expect(find.text('An unrelated failure'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilterChip, 'Trace'));
      await tester.pumpAndSettle();
      expect(find.text('[process] start'), findsOneWidget);
      expect(find.text('An unrelated failure'), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
    });
  });
}
