import 'dart:ui' show PointerDeviceKind;

import 'package:ffmpegpp_gui/theme/app_control_style.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/window_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

BoxDecoration _face(WidgetTester tester, Finder button) =>
    tester
            .widget<Ink>(
              find.descendant(of: button, matching: find.byType(Ink)),
            )
            .decoration!
        as BoxDecoration;

void main() {
  for (final dark in [false, true]) {
    testWidgets(
      'window controls stay flat and preserve close red (dark: $dark)',
      (tester) async {
        var taps = 0;
        final ink = dark ? Colors.white : Colors.black;
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            home: Scaffold(
              body: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final icon in [
                      Icons.remove,
                      Icons.crop_square,
                      Icons.close,
                    ])
                      WindowChromeButton(
                        key: ValueKey(icon),
                        icon: icon,
                        color: ink,
                        hoverColor: icon == Icons.close
                            ? const Color(0xFFE81123)
                            : null,
                        onTap: () => taps++,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        for (final icon in [Icons.remove, Icons.crop_square, Icons.close]) {
          final button = find.byKey(ValueKey(icon));
          expect(tester.getSize(button), const Size(46, kWindowChromeHeight));
          final control = tester.widget<AppControl>(
            find.descendant(of: button, matching: find.byType(AppControl)),
          );
          expect(control.appearance, AppControlAppearance.flat);
          expect(control.overlay, isTrue);
          final face = _face(tester, button);
          expect(face.color, Colors.transparent);
          expect(face.border, isNull);
          expect(face.boxShadow, isNull);
          expect(face.gradient, isNull);
        }
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        final minimize = find.byKey(const ValueKey(Icons.remove));
        await mouse.moveTo(tester.getCenter(minimize));
        await tester.pumpAndSettle();
        expect(_face(tester, minimize).color, ink.withAlpha(30));

        final close = find.byKey(const ValueKey(Icons.close));
        await mouse.moveTo(tester.getCenter(close));
        await tester.pumpAndSettle();
        expect(_face(tester, minimize).color, Colors.transparent);
        expect(_face(tester, close).color, const Color(0xFFE81123));
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: close, matching: find.byType(Icon)),
              )
              .color,
          Colors.white,
        );
        final closeControl = tester.widget<AppControl>(
          find.descendant(of: close, matching: find.byType(AppControl)),
        );
        expect(
          closeControl.overlayColor!.resolve({WidgetState.hovered}),
          Colors.transparent,
          reason: 'the shared ink must not tint the system close red',
        );
        expect(
          closeControl.overlayColor!.resolve({WidgetState.pressed}),
          Colors.white.withAlpha(24),
        );
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(_face(tester, close).color, Colors.transparent);
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: close, matching: find.byType(Icon)),
              )
              .color,
          ink,
        );
        expect(taps, 0, reason: 'hover must not activate a window action');
        await mouse.removePointer();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('window actions keep their hit area and cancel a dragged press', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(
            child: WindowChromeButton(
              icon: Icons.close,
              color: Colors.black,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    final button = find.byType(WindowChromeButton);
    expect(tester.getSize(button), const Size(46, kWindowChromeHeight));
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.moveBy(const Offset(100, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 0);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('window actions can be focused and activated with the keyboard', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: WindowChromeButton(
              icon: Icons.close,
              color: Colors.white,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
    final surface = tester.widget<AppControlSurface>(
      find.descendant(
        of: find.byType(WindowChromeButton),
        matching: find.byType(AppControlSurface),
      ),
    );
    expect(surface.focused, isTrue);
    expect(surface.appearance, AppControlAppearance.flat);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(taps, 2);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });
}
