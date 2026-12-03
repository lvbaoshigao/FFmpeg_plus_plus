import 'package:ffmpegpp_gui/theme/app_semantic_colors.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/app_slider.dart';
import 'package:ffmpegpp_gui/widgets/ffmpeg_status_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _version = 'ffmpeg version 8.0-full_build Copyright FFmpeg developers';
const _path = '/home/user/Applications/FFmpeg tools/bin/ffmpeg';

Widget _host(
  Widget child, {
  ThemeData? theme,
  double width = 520,
  double scale = 1,
}) => MaterialApp(
  theme: theme ?? AppTheme.light(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, child: child),
      ),
    ),
  ),
);

FfmpegStatusPanel _panel({
  AppStrings strings = AppStrings.en,
  bool checking = false,
  bool found = true,
  bool mobileBundled = false,
  String version = _version,
  String path = _path,
  VoidCallback? onDetect,
  VoidCallback? onInstall,
  VoidCallback? onBrowse,
  VoidCallback? onDelete,
  List<Widget> links = const [],
}) => FfmpegStatusPanel(
  strings: strings,
  checking: checking,
  found: found,
  version: version,
  path: path,
  mobileBundled: mobileBundled,
  onDetect: onDetect ?? () {},
  onInstall: onInstall,
  onBrowse: onBrowse,
  onDelete: onDelete,
  links: links,
);

Finder _button(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    )
    .first;

void main() {
  for (final brightness in Brightness.values) {
    final theme = brightness == Brightness.dark
        ? AppTheme.dark()
        : AppTheme.light();

    testWidgets('ready status has readable hierarchy in $brightness', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_panel(), theme: theme));

      final title = tester.widget<Text>(find.text('FFmpeg detected'));
      final version = tester.widget<Text>(find.text(_version));
      final path = tester.widget<Text>(find.text(_path));
      expect(title.style?.fontSize, 17);
      expect(title.style?.fontWeight, FontWeight.w700);
      expect(title.style?.color, theme.colorScheme.onSurface);
      expect(version.style?.fontSize, 14);
      expect(version.style?.color, theme.colorScheme.onSurface);
      expect(path.style?.fontSize, 12);
      expect(path.style?.color, theme.colorScheme.onSurfaceVariant);
      expect(version.maxLines, isNull);
      expect(path.maxLines, isNull);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.check_circle_outline)).color,
        theme.colorScheme.sem.success,
      );
      expect(
        tester.getTopLeft(find.text(_version)).dy,
        greaterThan(tester.getTopLeft(find.text('FFmpeg detected')).dy),
      );
      expect(
        tester.getTopLeft(find.text(_path)).dy,
        greaterThan(tester.getTopLeft(find.text(_version)).dy),
      );
      expect(
        tester.getSize(_button('Re-check')).width,
        lessThan(tester.getSize(find.byType(FfmpegStatusPanel)).width / 2),
      );
      expect(tester.takeException(), isNull);
    });

    for (final strings in [AppStrings.en, AppStrings.zh]) {
      for (final status in ['ready', 'missing', 'checking']) {
        testWidgets(
          'narrow large text keeps $status actions within $brightness ${strings.lang}',
          (tester) async {
            await tester.pumpWidget(
              _host(
                _panel(
                  strings: strings,
                  checking: status == 'checking',
                  found: status == 'ready',
                  version: status == 'ready' ? _version : '',
                  path: status == 'ready' ? _path : '',
                  onInstall: () {},
                  onBrowse: () {},
                  onDelete: () {},
                ),
                width: 220,
                scale: 2.6,
                theme: theme,
              ),
            );
            final panelRect = tester.getRect(find.byType(FfmpegStatusPanel));
            final buttons = find.byWidgetPredicate(
              (widget) => widget is ButtonStyleButton,
            );
            expect(buttons, findsWidgets);
            for (final element in buttons.evaluate()) {
              final rect = tester.getRect(find.byWidget(element.widget));
              expect(rect.left, greaterThanOrEqualTo(panelRect.left - 0.5));
              expect(rect.right, lessThanOrEqualTo(panelRect.right + 0.5));
              expect(rect.height, greaterThanOrEqualTo(40));
            }
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }

  testWidgets('ready actions keep recheck and bundled uninstall separate', (
    tester,
  ) async {
    var detections = 0;
    var deletions = 0;
    await tester.pumpWidget(
      _host(
        _panel(
          onDetect: () => detections++,
          onDelete: () => deletions++,
          onInstall: () {},
          onBrowse: () {},
        ),
      ),
    );
    expect(find.text('Install FFmpeg'), findsNothing);
    expect(find.text('Manual'), findsNothing);
    await tester.tap(_button('Re-check'));
    await tester.tap(_button('Delete'));
    expect(detections, 1);
    expect(deletions, 1);

    await tester.pumpWidget(_host(_panel()));
    expect(find.text('Delete'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'missing state preserves install detect manual and resource links',
    (tester) async {
      final actions = <String>[];
      await tester.pumpWidget(
        _host(
          _panel(
            found: false,
            version: '',
            path: '',
            onDetect: () => actions.add('detect'),
            onInstall: () => actions.add('install'),
            onBrowse: () => actions.add('browse'),
            links: [
              TextButton(
                onPressed: () => actions.add('official'),
                child: const Text('ffmpeg.org'),
              ),
            ],
          ),
        ),
      );
      expect(find.text('FFmpeg not found'), findsOneWidget);
      expect(find.text('Version'), findsNothing);
      expect(find.text('FFmpeg path'), findsNothing);
      await tester.tap(_button('Install FFmpeg'));
      await tester.tap(_button('Detect'));
      await tester.tap(_button('Manual'));
      await tester.tap(_button('ffmpeg.org'));
      expect(actions, ['install', 'detect', 'browse', 'official']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'checking disables repeat operations and recovers when complete',
    (tester) async {
      var detections = 0;
      Widget content(bool checking) => _host(
        _panel(
          checking: checking,
          found: false,
          version: '',
          path: '',
          onDetect: () => detections++,
          onInstall: () {},
          onBrowse: () {},
        ),
      );

      await tester.pumpWidget(content(true));
      expect(find.text('Detecting FFmpeg…'), findsOneWidget);
      expect(find.byType(AppCircularProgressIndicator), findsOneWidget);
      for (final element
          in find
              .byWidgetPredicate((widget) => widget is ButtonStyleButton)
              .evaluate()) {
        expect((element.widget as ButtonStyleButton).onPressed, isNull);
      }
      final announcements = tester.widgetList<Semantics>(
        find.ancestor(
          of: find.text('Detecting FFmpeg…'),
          matching: find.byType(Semantics),
        ),
      );
      expect(
        announcements.any((node) => node.properties.liveRegion == true),
        isTrue,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(content(false));
      expect(find.byType(AppCircularProgressIndicator), findsNothing);
      expect(
        tester.widget<ButtonStyleButton>(_button('Detect')).onPressed,
        isNotNull,
      );
      await tester.tap(_button('Detect'));
      expect(detections, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'rechecking keeps the last result and disables bundled deletion',
    (tester) async {
      await tester.pumpWidget(_host(_panel(checking: true, onDelete: () {})));
      expect(find.text(_version), findsOneWidget);
      expect(find.text(_path), findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(_button('Re-check')).onPressed,
        isNull,
      );
      expect(
        tester.widget<ButtonStyleButton>(_button('Delete')).onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('mobile bundled status only offers recheck in every state', (
    tester,
  ) async {
    for (final found in [true, false]) {
      await tester.pumpWidget(
        _host(
          _panel(
            found: found,
            mobileBundled: true,
            onInstall: () {},
            onBrowse: () {},
            onDelete: () {},
          ),
        ),
      );
      expect(
        find.text(
          'FFmpeg is bundled with the app on mobile — no installation needed',
        ),
        findsOneWidget,
      );
      expect(find.text('Install FFmpeg'), findsNothing);
      expect(find.text('Manual'), findsNothing);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Re-check'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
