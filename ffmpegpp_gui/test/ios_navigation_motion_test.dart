import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransition, CupertinoPageTransitionsBuilder;
import 'package:ffmpegpp_gui/theme/app_motion.dart';
import 'package:ffmpegpp_gui/theme/app_page_transitions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    for (final materialRoute in [false, true]) {
      final routeName = materialRoute ? 'MaterialPageRoute' : 'AppPageRoute';
      testWidgets(
        '$platform $routeName uses Cupertino push and pop hierarchy',
        (tester) async {
          final fixture = await _openDetail(
            tester,
            platform: platform,
            materialRoute: materialRoute,
            settle: false,
          );
          const cupertino = CupertinoPageTransitionsBuilder();
          expect(
            fixture.route.transitionDuration,
            cupertino.transitionDuration,
          );
          expect(
            fixture.route.reverseTransitionDuration,
            cupertino.reverseTransitionDuration,
          );
          expect(find.byType(CupertinoPageTransition), findsWidgets);
          expect(tester.getRect(_detail).left, closeTo(800, 0.001));
          await tester.pump(const Duration(milliseconds: 100));
          final entering = tester.getRect(_detail);
          final covered = tester.getRect(_home);
          expect(entering.left, inExclusiveRange(0, 800));
          expect(covered.left, inExclusiveRange(-800 / 3, 0));
          expect(entering.width, 800);
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.getRect(_detail).left, lessThan(entering.left));
          expect(tester.getRect(_home).left, lessThan(covered.left));
          await tester.pumpAndSettle();
          expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));

          fixture.navigator.currentState!.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.getRect(_detail).left, inExclusiveRange(0, 800));
          expect(tester.getRect(_home).left, inExclusiveRange(-800 / 3, 0));
          await tester.pumpAndSettle();
          expect(_detail, findsNothing);
          expect(tester.getRect(_home), const Rect.fromLTWH(0, 0, 800, 600));
          expect(fixture.observer.starts, 0);
        },
      );
    }

    for (final direction in TextDirection.values) {
      testWidgets(
        '$platform $direction edge back cancels and commits smoothly',
        (tester) async {
          final fixture = await _openDetail(
            tester,
            platform: platform,
            direction: direction,
          );
          final sign = direction == TextDirection.ltr ? 1.0 : -1.0;
          final deactivations = fixture.log.deactivations;
          final gesture = await _startEdgeDrag(tester, direction);
          final start = tester.getRect(_detail);
          final homeStart = tester.getRect(_home);
          await gesture.moveBy(Offset(sign * 160, 0));
          await tester.pump();
          final dragging = tester.getRect(_detail);
          expect(dragging.left - start.left, closeTo(sign * 160, 0.001));
          expect(
            tester.getRect(_home).left - homeStart.left,
            closeTo(sign * 160 / 3, 0.001),
          );
          expect(dragging.width, 800);
          expect(fixture.navigator.currentState!.userGestureInProgress, isTrue);
          await tester.pump(const Duration(milliseconds: 200));
          await gesture.up();
          await tester.pump();
          expect(tester.getRect(_detail).left, closeTo(dragging.left, 0.001));
          await tester.pump(const Duration(milliseconds: 32));
          expect(
            tester.getRect(_detail).left.abs(),
            lessThan(dragging.left.abs()),
          );
          await tester.pumpAndSettle();
          expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
          expect(
            fixture.navigator.currentState!.userGestureInProgress,
            isFalse,
          );
          expect(fixture.observer.starts, 1);
          expect(fixture.observer.stops, 1);

          final committing = await _startEdgeDrag(tester, direction);
          await committing.moveBy(Offset(sign * 520, 0));
          await tester.pump();
          final beforeRelease = tester.getRect(_detail);
          await tester.pump(const Duration(milliseconds: 200));
          await committing.up();
          await tester.pump();
          expect(
            tester.getRect(_detail).left,
            closeTo(beforeRelease.left, 0.001),
          );
          await tester.pump(const Duration(milliseconds: 32));
          expect(
            tester.getRect(_detail).left.abs(),
            greaterThan(beforeRelease.left.abs()),
          );
          await tester.pumpAndSettle();
          expect(_detail, findsNothing);
          expect(
            fixture.navigator.currentState!.userGestureInProgress,
            isFalse,
          );
          expect(fixture.observer.starts, 2);
          expect(fixture.observer.stops, 2);
          expect(fixture.log.deactivations, deactivations + 1);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('$platform ignores Android predictive gesture delivery', (
      tester,
    ) async {
      final fixture = await _openDetail(tester, platform: platform);
      expect(await _back('startBackGesture'), isFalse);
      expect(fixture.route.animation!.value, 1);
      expect(fixture.navigator.currentState!.userGestureInProgress, isFalse);
      expect(fixture.observer.starts, 0);
    });

    for (final materialRoute in [false, true]) {
      for (final preference in ['app', 'platform']) {
        testWidgets(
          '$platform $materialRoute $preference reduced motion keeps Cupertino back',
          (tester) async {
            final fixture = await _openDetail(
              tester,
              platform: platform,
              materialRoute: materialRoute,
              appDisabled: preference == 'app',
              platformDisabled: preference == 'platform',
            );
            expect(fixture.route.transitionDuration, Duration.zero);
            expect(fixture.route.reverseTransitionDuration, Duration.zero);
            expect(find.byType(CupertinoPageTransition), findsWidgets);
            final gesture = await _startEdgeDrag(tester, TextDirection.ltr);
            await gesture.moveBy(const Offset(160, 0));
            await tester.pump();
            expect(fixture.route.animation!.value, lessThan(1));
            expect(
              tester.getRect(_detail),
              const Rect.fromLTWH(0, 0, 800, 600),
            );
            expect(tester.getRect(_home), const Rect.fromLTWH(0, 0, 800, 600));
            await tester.pump(const Duration(milliseconds: 200));
            await gesture.up();
            await tester.pumpAndSettle();
            expect(fixture.navigator.currentState!.canPop(), isTrue);
            expect(
              fixture.navigator.currentState!.userGestureInProgress,
              isFalse,
            );

            final committing = await _startEdgeDrag(tester, TextDirection.ltr);
            await committing.moveBy(const Offset(520, 0));
            await tester.pump();
            expect(
              tester.getRect(_detail),
              const Rect.fromLTWH(0, 0, 800, 600),
            );
            await tester.pump(const Duration(milliseconds: 200));
            await committing.up();
            await tester.pumpAndSettle();
            expect(_detail, findsNothing);
            expect(fixture.observer.starts, 2);
            expect(fixture.observer.stops, 2);
          },
        );
      }
    }
  }

  testWidgets(
    'Android normal push has full width entrance and old page parallax',
    (tester) async {
      final fixture = await _openDetail(
        tester,
        platform: TargetPlatform.android,
        settle: false,
      );
      expect(tester.getRect(_detail).left, closeTo(800, 0.001));
      await tester.pump(const Duration(milliseconds: 84));
      final entering = tester.getRect(_detail);
      expect(entering.left, inExclusiveRange(0, 800));
      expect(
        tester.getRect(_home).left,
        closeTo(-(800 - entering.left) / 3, 0.001),
      );
      await tester.pump(const Duration(milliseconds: 56));
      expect(tester.getRect(_home).left, lessThan(-100));
      await tester.pumpAndSettle();
      expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
      expect(fixture.observer.starts, 0);
    },
  );

  testWidgets('reversing a normal Android push preserves both page positions', (
    tester,
  ) async {
    final fixture = await _openDetail(
      tester,
      platform: TargetPlatform.android,
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 100));
    final detailBefore = tester.getRect(_detail);
    final homeBefore = tester.getRect(_home);
    fixture.navigator.currentState!.pop();
    await tester.pump();
    expect(tester.getRect(_detail).left, closeTo(detailBefore.left, 0.001));
    expect(tester.getRect(_home).left, closeTo(homeBefore.left, 0.001));
    await tester.pump(const Duration(milliseconds: 32));
    expect(tester.getRect(_detail).left, greaterThan(detailBefore.left));
    expect(tester.getRect(_home).left, greaterThan(homeBefore.left));
    await tester.pumpAndSettle();
    expect(_detail, findsNothing);
    expect(fixture.navigator.currentState!.userGestureInProgress, isFalse);
  });

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.android,
  ]) {
    testWidgets('$platform reduced motion toggles without reparenting a drag', (
      tester,
    ) async {
      final motion = ValueNotifier(false);
      addTearDown(motion.dispose);
      final fixture = await _openDetail(
        tester,
        platform: platform,
        motion: motion,
      );
      final deactivations = fixture.log.deactivations;
      TestGesture? gesture;
      if (platform == TargetPlatform.android) {
        expect(await _back('startBackGesture'), isTrue);
        await _back('updateBackGestureProgress', progress: 0.4);
      } else {
        gesture = await _startEdgeDrag(tester, TextDirection.ltr);
        await gesture.moveBy(const Offset(160, 0));
      }
      await tester.pump();
      final before = tester.getRect(_detail);
      expect(fixture.navigator.currentState!.userGestureInProgress, isTrue);
      motion.value = true;
      await tester.pump();
      expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
      expect(fixture.navigator.currentState!.userGestureInProgress, isTrue);
      motion.value = false;
      await tester.pump();
      expect(tester.getRect(_detail).left, closeTo(before.left, 0.001));
      expect(tester.getRect(_detail).width, closeTo(before.width, 0.001));
      expect(fixture.log.deactivations, deactivations);
      if (gesture == null) {
        await _back('cancelBackGesture');
      } else {
        await tester.pump(const Duration(milliseconds: 200));
        await gesture.up();
      }
      await tester.pumpAndSettle();
      expect(fixture.navigator.currentState!.userGestureInProgress, isFalse);
      expect(fixture.observer.starts, 1);
      expect(fixture.observer.stops, 1);
      expect(fixture.log.deactivations, deactivations);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Android touch edge drag stays separate from system predictive back',
    (tester) async {
      final fixture = await _openDetail(
        tester,
        platform: TargetPlatform.android,
      );
      final gesture = await _startEdgeDrag(tester, TextDirection.ltr);
      await gesture.moveBy(const Offset(520, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
      expect(fixture.observer.starts, 0);
      expect(await _back('startBackGesture'), isTrue);
      await _back('updateBackGestureProgress', progress: 0.4);
      await tester.pump();
      expect(tester.getRect(_detail).width, lessThan(800));
      await _back('cancelBackGesture');
      await tester.pumpAndSettle();
      expect(fixture.observer.starts, 1);
      expect(fixture.observer.stops, 1);
    },
  );

  testWidgets(
    'Cupertino PopScope veto preserves the visible page and ownership',
    (tester) async {
      final fixture = await _openDetail(
        tester,
        platform: TargetPlatform.iOS,
        canPop: false,
      );
      final gesture = await _startEdgeDrag(tester, TextDirection.ltr);
      await gesture.moveBy(const Offset(520, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
      expect(fixture.observer.starts, 0);
      expect(fixture.observer.stops, 0);
    },
  );

  testWidgets('real modal bottom sheet retains vertical drag dismissal', (
    tester,
  ) async {
    final fixture = await _openDetail(tester, platform: TargetPlatform.iOS);
    final result = showModalBottomSheet<void>(
      context: tester.element(_detail),
      builder: (_) => const SizedBox(
        key: ValueKey('sheet'),
        height: 200,
        child: Center(child: Text('Sheet action')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final sheet = find.byKey(const ValueKey('sheet'));
    expect(fixture.observer.lastPush, isA<ModalBottomSheetRoute<void>>());
    expect(tester.getRect(sheet).top, inExclusiveRange(400, 600));
    expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
    await tester.pumpAndSettle();
    expect(tester.getRect(sheet).top, closeTo(400, 0.001));
    await tester.drag(sheet, const Offset(0, 350));
    await tester.pumpAndSettle();
    await result;
    expect(sheet, findsNothing);
    expect(fixture.navigator.currentState!.canPop(), isTrue);
  });
}

final _detail = find.byKey(const ValueKey('detail'), skipOffstage: false);
final _home = find.byKey(const ValueKey('home'), skipOffstage: false);

Future<TestGesture> _startEdgeDrag(
  WidgetTester tester,
  TextDirection direction,
) async {
  final sign = direction == TextDirection.ltr ? 1.0 : -1.0;
  final gesture = await tester.startGesture(
    Offset(direction == TextDirection.ltr ? 1 : 799, 300),
  );
  await gesture.moveBy(Offset(sign * 24, 0));
  await tester.pump();
  return gesture;
}

Future<Object?> _back(String method, {double progress = 0}) async {
  Object? response;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        SystemChannels.backGesture.name,
        SystemChannels.backGesture.codec.encodeMethodCall(
          MethodCall(method, {
            'progress': progress,
            'swipeEdge': SwipeEdge.left.index,
            'touchOffset': [16.0 + progress * 600.0, 240.0],
          }),
        ),
        (data) {
          response = SystemChannels.backGesture.codec.decodeEnvelope(data!);
        },
      );
  return response;
}

Future<_Fixture> _openDetail(
  WidgetTester tester, {
  required TargetPlatform platform,
  bool materialRoute = false,
  bool appDisabled = false,
  bool platformDisabled = false,
  ValueNotifier<bool>? motion,
  bool canPop = true,
  bool settle = true,
  TextDirection direction = TextDirection.ltr,
}) async {
  final navigator = GlobalKey<NavigatorState>();
  final observer = _GestureObserver();
  final log = _PageLog();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [observer],
      theme: ThemeData(
        platform: platform,
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: AppPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          },
        ),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: platformDisabled),
        child: ValueListenableBuilder<bool>(
          valueListenable: motion ?? AlwaysStoppedAnimation(appDisabled),
          child: Directionality(textDirection: direction, child: child!),
          builder: (context, disabled, child) =>
              AppMotion(disabled: disabled, child: child!),
        ),
      ),
      home: const SizedBox.expand(
        key: ValueKey('home'),
        child: ColoredBox(color: Colors.white),
      ),
    ),
  );
  Widget page(BuildContext context) =>
      PopScope<void>(canPop: canPop, child: _ProbePage(log));
  final route = materialRoute
      ? MaterialPageRoute<void>(builder: page, allowSnapshotting: false)
      : AppPageRoute<void>(builder: page);
  navigator.currentState!.push(route);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return _Fixture(navigator, route, observer, log);
}

class _Fixture {
  _Fixture(this.navigator, this.route, this.observer, this.log);

  final GlobalKey<NavigatorState> navigator;
  final MaterialPageRoute<void> route;
  final _GestureObserver observer;
  final _PageLog log;
}

class _GestureObserver extends NavigatorObserver {
  int starts = 0;
  int stops = 0;
  Route<dynamic>? lastPush;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    lastPush = route;
  }

  @override
  void didStartUserGesture(
    Route<dynamic> route,
    Route<dynamic>? previousRoute,
  ) {
    starts++;
  }

  @override
  void didStopUserGesture() {
    stops++;
  }
}

class _PageLog {
  int deactivations = 0;
}

class _ProbePage extends StatefulWidget {
  const _ProbePage(this.log);

  final _PageLog log;

  @override
  State<_ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<_ProbePage> {
  @override
  void deactivate() {
    widget.log.deactivations++;
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) {
    MediaQuery.sizeOf(context);
    return SizedBox.expand(
      key: const ValueKey('detail'),
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: const Center(child: Text('Detail')),
      ),
    );
  }
}
