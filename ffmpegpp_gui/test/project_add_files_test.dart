import 'dart:ui' as ui;

import 'package:ffmpegpp_gui/pages/project_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_design_tokens.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/glass_panel.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _addKey = ValueKey('project_add_files');

class _CancelingPicker extends FilePickerPlatform {
  int calls = 0;
  FileType? requestedType;
  List<String>? requestedExtensions;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    calls++;
    requestedType = type;
    requestedExtensions = allowedExtensions;
    return [];
  }
}

Future<AppState> _pumpProject(
  WidgetTester tester, {
  required bool mobile,
  required Size size,
  double textScale = 1,
  Brightness brightness = Brightness.dark,
  String surfaceStyle = 'gray',
  bool borderEnabled = false,
}) async {
  final previousMobile = debugIsMobilePlatformOverride;
  debugIsMobilePlatformOverride = mobile;
  addTearDown(() => debugIsMobilePlatformOverride = previousMobile);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final state = AppState();
  state.config
    ..language = 'en'
    ..editMode = 0
    ..cardStyle = surfaceStyle
    ..glassEffect = surfaceStyle
    ..menuStyle = surfaceStyle
    ..pillStyle = 'theme'
    ..borderEnabled = borderEnabled
    ..borderColor = Colors.black.toARGB32();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? AppTheme.dark()
            : AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: const RepaintBoundary(
          key: ValueKey('project_background'),
          child: ColoredBox(color: Color(0xFF627985), child: ProjectPage()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<int> _pixelAt(
  WidgetTester tester,
  Finder boundary,
  Offset globalPoint,
) async {
  final render = tester.renderObject<RenderRepaintBoundary>(boundary);
  final point = render.globalToLocal(globalPoint);
  return (await tester.runAsync(() async {
    final image = await render.toImage();
    try {
      final rgba = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      return rgba.getUint32(
        (point.dy.floor() * image.width + point.dx.floor()) * 4,
      );
    } finally {
      image.dispose();
    }
  }))!;
}

void main() {
  for (final brightness in Brightness.values) {
    for (final style in ['theme', 'blur', 'liquid']) {
      testWidgets(
        'mobile empty state has no plate or border in $brightness / $style',
        (tester) async {
          await _pumpProject(
            tester,
            mobile: true,
            size: const Size(320, 720),
            textScale: 2,
            brightness: brightness,
            surfaceStyle: style,
            borderEnabled: true,
          );

          final icon = find.byIcon(Icons.movie_creation_outlined);
          expect(icon, findsOneWidget);
          // Sample the empty space inside the former mobile plate. A themed
          // fill or configurable border must not paint over the page backdrop.
          final sample = tester.getTopLeft(icon) + const Offset(-16, 12);
          expect(
            await _pixelAt(
              tester,
              find.byKey(const ValueKey('project_background')),
              sample,
            ),
            0x627985FF, // rawRgba is read in RGBA byte order.
          );
          expect(
            find.ancestor(of: icon, matching: find.byType(DecoratedBox)),
            findsNothing,
          );
          expect(
            tester.widget<Icon>(icon).color,
            Theme.of(tester.element(icon)).colorScheme.onSurface,
          );
          expect(find.byKey(_addKey).hitTestable(), findsOneWidget);
          expect(
            find.byKey(const ValueKey('project_empty_add_files')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('Add File is tappable without scrolling on a narrow phone', (
    tester,
  ) async {
    final previousPicker = FilePickerPlatform.instance;
    final picker = _CancelingPicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final state = await _pumpProject(
      tester,
      mobile: true,
      size: const Size(320, 720),
      textScale: 2,
    );

    final add = find.byKey(_addKey);
    expect(tester.widget(add), isA<MobileGlassPillAction>());
    expect(add.hitTestable(), findsOneWidget);
    expect(tester.getSize(add).shortestSide, greaterThanOrEqualTo(44));
    await tester.tap(add);
    await tester.pumpAndSettle();

    expect(picker.calls, 1);
    expect(picker.requestedType, FileType.custom);
    expect(picker.requestedExtensions, containsAll(['mp4', 'mp3', 'png']));
    expect(state.videos, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final width in [1200.0, 320.0]) {
    testWidgets('Add File uses a shared filled action at desktop width $width', (
      tester,
    ) async {
      final previousPicker = FilePickerPlatform.instance;
      final picker = _CancelingPicker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previousPicker);
      final state = await _pumpProject(
        tester,
        mobile: false,
        size: Size(width, 800),
        textScale: width < 600 ? 2 : 1,
      );
      final add = find.byKey(_addKey);
      final button = tester.widget<FilledButton>(add);
      final scheme = Theme.of(tester.element(add)).colorScheme;
      expect(add.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: add, matching: find.text('Add File')),
        findsOneWidget,
      );
      expect(
        tester.getSize(add).height,
        greaterThanOrEqualTo(AppDesignTokens.minimumTouchTarget),
      );
      expect(button.style!.backgroundColor!.resolve({}), scheme.primary);
      expect(button.style!.foregroundColor!.resolve({}), scheme.onPrimary);
      final surfaces = find.ancestor(
        of: add,
        matching: find.byType(GlassPanel),
      );
      // A regular toolbar has one panel; compact actions sit below it. Neither
      // variant introduces an extra glass layer just for the primary action.
      expect(surfaces, width >= 600 ? findsOneWidget : findsNothing);
      if (width >= 600) {
        expect(tester.widget<GlassPanel>(surfaces).style, 'gray');
      }
      final material = tester.widget<Material>(
        find.descendant(of: add, matching: find.byType(Material)).first,
      );
      final shape = material.shape! as RoundedRectangleBorder;
      expect(
        shape.borderRadius,
        BorderRadius.circular(AppDesignTokens.controlRadius),
      );
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(picker.calls, 1);
      expect(picker.requestedType, FileType.custom);
      expect(picker.requestedExtensions, containsAll(['mp4', 'mp3', 'png']));
      expect(state.videos, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a colored mobile action disk shows pressed feedback', (
    tester,
  ) async {
    final previousMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = true;
    addTearDown(() => debugIsMobilePlatformOverride = previousMobile);
    const boundaryKey = ValueKey('pressed_action_boundary');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: MobileGlassPillAction(
                key: _addKey,
                icon: Icons.add,
                tooltip: 'Add File',
                color: Colors.black,
                bg: Colors.white,
                size: 44,
                padding: EdgeInsets.zero,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    final boundary = find.byKey(boundaryKey);
    final center = tester.getCenter(find.byKey(_addKey));
    final sample = center + const Offset(12, 0);
    final idlePixel = await _pixelAt(tester, boundary, sample);
    final gesture = await tester.startGesture(center);
    // The recognizer's tap-down deadline starts the InkHighlight animation.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    final pressedPixel = await _pixelAt(tester, boundary, sample);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(pressedPixel, isNot(idlePixel));
  });
}
