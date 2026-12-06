import 'package:ffmpegpp_gui/theme/app_motion.dart';
import 'package:ffmpegpp_gui/theme/app_page_transitions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('back progress keeps the page mounted in one stable subtree', (
    tester,
  ) async {
    final fixture = await _openDetail(tester);
    final builds = fixture.log.builds;
    final deactivations = fixture.log.deactivations;

    expect(await _back('startBackGesture'), isTrue);
    await tester.pump();
    for (final progress in [
      0.00001,
      0.0001,
      0.001,
      0.003,
      0.2,
      0.4,
      0.8,
      0.1,
      0.0,
    ]) {
      await _back('updateBackGestureProgress', progress: progress);
      await tester.pump();
    }
    expect(
      fixture.log.deactivations,
      deactivations,
      reason: 'Wrapping/unwrapping the route reparents its GlobalKey subtree.',
    );
    expect(
      fixture.log.builds,
      builds,
      reason: 'Gesture frames must not rebuild page content.',
    );
    await _back('cancelBackGesture');
    await tester.pumpAndSettle();
    expect(fixture.navigator.currentState!.userGestureInProgress, isFalse);
  });

  testWidgets('commit continues from a nearly complete drag without a jump', (
    tester,
  ) async {
    final fixture = await _openDetail(tester);
    expect(await _back('startBackGesture'), isTrue);
    await _back('updateBackGestureProgress', progress: 0.9995);
    await tester.pump();
    final before = tester.getRect(_detail);

    await _back('commitBackGesture');
    await tester.pump();
    expect(tester.getRect(_detail).left, closeTo(before.left, 0.001));
    await tester.pumpAndSettle();
    expect(_detail, findsNothing);
    expect(fixture.navigator.currentState!.canPop(), isFalse);
    expect(fixture.observer.stops, 1);
  });

  testWidgets('turning predictive back off mid-drag restores the route', (
    tester,
  ) async {
    final predictive = ValueNotifier(true);
    addTearDown(predictive.dispose);
    final fixture = await _openDetail(tester, predictive: predictive);
    expect(await _back('startBackGesture'), isTrue);
    await _back('updateBackGestureProgress', progress: 0.4);
    await tester.pump();

    predictive.value = false;
    await tester.pumpAndSettle();
    expect(fixture.route.animation!.value, 1.0);
    expect(fixture.navigator.currentState!.userGestureInProgress, isFalse);
    expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
    expect(await _back('startBackGesture'), isFalse);
  });

  testWidgets('cancelling follows the same geometry back to the live page', (
    tester,
  ) async {
    final fixture = await _openDetail(tester);
    expect(await _back('startBackGesture'), isTrue);
    await _back('updateBackGestureProgress', progress: 0.45);
    await tester.pump();
    final before = tester.getRect(_detail);

    await _back('cancelBackGesture');
    await tester.pump();
    expect(tester.getRect(_detail).left, closeTo(before.left, 0.001));
    await tester.pump(const Duration(milliseconds: 32));
    final during = tester.getRect(_detail);
    expect(during.left, inInclusiveRange(0.0, before.left));
    expect(during.width, inInclusiveRange(before.width, 800.0));
    await tester.pumpAndSettle();
    expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));
    expect(fixture.navigator.currentState!.canPop(), isTrue);
    expect(fixture.observer.starts, 1);
    expect(fixture.observer.stops, 1);
  });

  for (final materialRoute in [false, true]) {
    final name = materialRoute ? 'MaterialPageRoute' : 'AppPageRoute';
    for (final direction in TextDirection.values) {
      testWidgets('$name normal push/pop and parallax follow $direction', (
        tester,
      ) async {
        final fixture = await _openDetail(
          tester,
          materialRoute: materialRoute,
          direction: direction,
          settle: false,
        );
        final sign = direction == TextDirection.rtl ? -1.0 : 1.0;
        expect(
          fixture.route.transitionDuration,
          const Duration(milliseconds: 280),
        );
        expect(
          fixture.route.reverseTransitionDuration,
          const Duration(milliseconds: 240),
        );
        expect(tester.getRect(_detail).left, closeTo(sign * 800.0, 0.001));
        await tester.pump(const Duration(milliseconds: 84));
        final early = tester.getRect(_detail).left * sign;
        // An eased entrance starts gently, then covers more ground mid-flight.
        expect(early, inExclusiveRange(560.0, 800.0));
        expect(
          tester.getRect(_home).left,
          closeTo(-sign * (800.0 - early) / 3.0, 0.001),
        );
        await tester.pump(const Duration(milliseconds: 84));
        final middle = tester.getRect(_detail).left * sign;
        expect(early - middle, greaterThan(800.0 - early));
        expect(
          tester.getRect(_home).left,
          closeTo(-sign * (800.0 - middle) / 3.0, 0.001),
        );
        await tester.pumpAndSettle();
        expect(tester.getRect(_detail), const Rect.fromLTWH(0, 0, 800, 600));

        fixture.navigator.currentState!.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final leaving = tester.getRect(_detail).left * sign;
        expect(leaving, inExclusiveRange(0.0, 200.0));
        expect(
          tester.getRect(_home).left,
          closeTo(-sign * (800.0 - leaving) / 3.0, 0.001),
        );
        await tester.pumpAndSettle();
        expect(_detail, findsNothing);
        expect(fixture.observer.starts, 0);
        expect(fixture.observer.stops, 0);
      });
    }

    for (final edge in SwipeEdge.values) {
      testWidgets('$name RTL back from $edge tracks and commits continuously', (
        tester,
      ) async {
        final fixture = await _openDetail(
          tester,
          materialRoute: materialRoute,
          direction: TextDirection.rtl,
        );
        expect(await _back('startBackGesture', edge: edge), isTrue);
        await _back('updateBackGestureProgress', progress: 0.35, edge: edge);
        await tester.pump();
        expect(fixture.route.animation!.value, closeTo(0.65, 0.00001));
        final before = tester.getRect(_detail);
        expect(before.width, lessThan(800));
        if (edge == SwipeEdge.left) {
          expect(before.left, greaterThan(0));
        } else {
          expect(before.right, lessThan(800));
        }
        await _back('commitBackGesture', edge: edge);
        await tester.pump();
        expect(tester.getRect(_detail).left, closeTo(before.left, 0.001));
        expect(tester.getRect(_detail).width, closeTo(before.width, 0.001));
        expect(fixture.route.animation!.value, closeTo(0.65, 0.00001));
        await tester.pump(const Duration(milliseconds: 50));
        final committing = tester.getRect(_detail);
        if (edge == SwipeEdge.left) {
          expect(committing.left, greaterThan(before.left));
        } else {
          expect(committing.right, lessThan(before.right));
        }
        await tester.pumpAndSettle();
        expect(_detail, findsNothing);
        expect(fixture.observer.starts, 1);
        expect(fixture.observer.stops, 1);
      });
    }

    for (final preference in ['app', 'platform']) {
      testWidgets(
        '$name respects $preference reduced motion and keeps back events',
        (tester) async {
          final fixture = await _openDetail(
            tester,
            materialRoute: materialRoute,
            appDisabled: preference == 'app',
            platformDisabled: preference == 'platform',
          );
          expect(fixture.route.transitionDuration, Duration.zero);
          expect(fixture.route.reverseTransitionDuration, Duration.zero);
          expect(
            MediaQuery.accessibleNavigationOf(tester.element(_detail)),
            isTrue,
          );
          expect(await _back('startBackGesture'), isTrue);
          for (final progress in [0.1, 0.45, 0.9]) {
            await _back('updateBackGestureProgress', progress: progress);
            await tester.pump();
            expect(
              tester.getRect(_detail),
              const Rect.fromLTWH(0, 0, 800, 600),
            );
          }
          await _back('cancelBackGesture');
          await tester.pump();
          expect(fixture.route.animation!.value, 1.0);
          expect(
            fixture.navigator.currentState!.userGestureInProgress,
            isFalse,
          );
          expect(await _back('startBackGesture'), isTrue);
          await _back('updateBackGestureProgress', progress: 0.3);
          await _back('commitBackGesture');
          await tester.pumpAndSettle();
          expect(_detail, findsNothing);
          expect(fixture.observer.starts, 2);
          expect(fixture.observer.stops, 2);
        },
      );
    }
  }

  testWidgets('PopScope rejects a gesture and the fallback pop is vetoed', (
    tester,
  ) async {
    final fixture = await _openDetail(tester, canPop: false);
    expect(await _back('startBackGesture'), isFalse);
    await _back('commitBackGesture');
    await tester.pumpAndSettle();
    expect(_detail, findsOneWidget);
    expect(fixture.route.animation!.value, 1.0);
    expect(fixture.observer.starts, 0);
    expect(fixture.observer.stops, 0);
  });

  testWidgets('button events use normal pop and the root rejects gestures', (
    tester,
  ) async {
    final fixture = await _openDetail(tester);
    expect(await _back('startBackGesture', button: true), isFalse);
    await _back('commitBackGesture');
    await tester.pumpAndSettle();
    expect(_detail, findsNothing);
    expect(fixture.observer.starts, 0);
    expect(fixture.observer.stops, 0);
    expect(await _back('startBackGesture'), isFalse);
  });

  testWidgets('repeated cancellation releases each gesture exactly once', (
    tester,
  ) async {
    final fixture = await _openDetail(tester);
    for (var count = 1; count <= 3; count++) {
      expect(await _back('startBackGesture'), isTrue);
      await _back('updateBackGestureProgress', progress: 0.4);
      await tester.pump();
      await _back('cancelBackGesture');
      await tester.pumpAndSettle();
      expect(fixture.observer.starts, count);
      expect(fixture.observer.stops, count);
      expect(fixture.navigator.currentState!.userGestureInProgress, isFalse);
    }
  });

  for (final phase in ['drag', 'cancel', 'commit']) {
    testWidgets('removing a route during $phase releases gesture ownership', (
      tester,
    ) async {
      final fixture = await _openDetail(tester);
      expect(await _back('startBackGesture'), isTrue);
      await _back('updateBackGestureProgress', progress: 0.4);
      await tester.pump();
      if (phase != 'drag') {
        await _back(
          phase == 'cancel' ? 'cancelBackGesture' : 'commitBackGesture',
        );
        await tester.pump();
      }
      fixture.navigator.currentState!.removeRoute(fixture.route);
      await tester.pumpAndSettle();
      expect(fixture.navigator.currentState!.userGestureInProgress, isFalse);
      expect(fixture.observer.stops, 1);
      expect(await _back('startBackGesture'), isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'AppSlideInTransition preserves its child at rest and mirrors RTL',
    (tester) async {
      final controller = AnimationController(vsync: tester, value: 1.0);
      addTearDown(controller.dispose);
      final log = _PageLog();
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: AppSlideInTransition(
              animation: controller,
              child: _ProbePage(log),
            ),
          ),
        ),
      );
      final deactivations = log.deactivations;
      controller.value = 0.5;
      await tester.pump();
      expect(tester.getRect(_detail).left, closeTo(-24.0, 0.001));
      controller.value = 1.0;
      await tester.pump();
      expect(log.deactivations, deactivations);
    },
  );
}

final _detail = find.byKey(const ValueKey('detail'));
final _home = find.byKey(const ValueKey('home'));

// Use the real binding dispatcher: rejected gestures follow Flutter's normal
// pop path, while accepted ones are delivered only to their registered owner.
Future<Object?> _back(
  String method, {
  double progress = 0,
  SwipeEdge edge = SwipeEdge.left,
  bool button = false,
}) async {
  Object? response;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        SystemChannels.backGesture.name,
        SystemChannels.backGesture.codec.encodeMethodCall(
          MethodCall(method, {
            'progress': progress,
            'swipeEdge': edge.index,
            'touchOffset': button ? null : [16.0 + progress * 600.0, 240.0],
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
  ValueNotifier<bool>? predictive,
  bool appDisabled = false,
  bool platformDisabled = false,
  TextDirection direction = TextDirection.ltr,
  bool materialRoute = false,
  bool canPop = true,
  bool settle = true,
}) async {
  final navigator = GlobalKey<NavigatorState>();
  final observer = _GestureObserver();
  final log = _PageLog();
  await tester.pumpWidget(
    ValueListenableBuilder<bool>(
      valueListenable: predictive ?? const AlwaysStoppedAnimation(true),
      builder: (context, enabled, child) => MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [observer],
        theme: ThemeData(
          platform: TargetPlatform.android,
          pageTransitionsTheme: PageTransitionsTheme(
            builders: {
              TargetPlatform.android: AppPageTransitionsBuilder(
                predictiveBack: enabled,
              ),
            },
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: platformDisabled),
          child: AppMotion(
            disabled: appDisabled,
            child: Directionality(textDirection: direction, child: child!),
          ),
        ),
        home: const SizedBox.expand(
          key: ValueKey('home'),
          child: ColoredBox(color: Colors.white),
        ),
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
  int builds = 0;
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
    widget.log.builds++;
    // Reparenting invalidates real pages' Theme/MediaQuery dependencies.
    final color = Theme.of(context).colorScheme.surface;
    MediaQuery.sizeOf(context);
    return SizedBox.expand(
      key: const ValueKey('detail'),
      child: ColoredBox(color: color),
    );
  }
}
