import 'package:ffmpegpp_gui/widgets/app_icon.dart';
import 'package:ffmpegpp_gui/widgets/tabler_icon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'every bundled Tabler glyph can be decoded from the app asset bundle',
    () async {
      for (final glyph in TablerGlyph.values) {
        final source = await rootBundle.loadString(glyph.assetName);
        final picture = await vg.loadPicture(SvgStringLoader(source), null);
        expect(picture.size, const Size(24, 24), reason: glyph.assetName);
        picture.picture.dispose();
      }
    },
  );

  testWidgets('action artwork inherits theme size, opacity and text scaling', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: IconTheme(
            data: IconThemeData(
              color: Color(0xCC3377AA),
              opacity: 0.5,
              size: 20,
              applyTextScaling: true,
            ),
            child: Center(child: AppIcon(Icons.search)),
          ),
        ),
      ),
    );
    final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect(svg.width, 30);
    expect(svg.height, 30);
    expect(
      svg.colorFilter,
      const ColorFilter.mode(Color(0x663377AA), BlendMode.srcIn),
    );
    expect(tester.getSize(find.byType(TablerIcon)), const Size.square(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'disabled action colors and tooltip semantics survive SVG adaptation',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(colorSchemeSeed: Colors.teal),
            home: const Scaffold(
              body: Center(
                child: IconButton(
                  onPressed: null,
                  tooltip: 'Run selected files',
                  icon: AppIcon(Icons.play_arrow),
                ),
              ),
            ),
          ),
        );
        final iconContext = tester.element(find.byType(TablerIcon));
        final theme = IconTheme.of(iconContext);
        final color = theme.color!.withValues(
          alpha: theme.color!.a * (theme.opacity ?? 1),
        );
        final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
        expect(svg.colorFilter, ColorFilter.mode(color, BlendMode.srcIn));
        expect(find.byTooltip('Run selected files'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('directional artwork mirrors once and announces its label once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        const MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: AppIcon(Icons.arrow_back, semanticLabel: 'Back'),
            ),
          ),
        ),
      );
      final flip = find.descendant(
        of: find.byType(AppIcon),
        matching: find.byType(Transform),
      );
      expect(flip, findsOneWidget);
      expect(tester.widget<Transform>(flip).transform.entry(0, 0), -1);
      expect(find.bySemanticsLabel('Back'), findsOneWidget);
      final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
      expect(svg.excludeFromSemantics, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'custom plugin artwork and explicit font styling keep native rendering',
    (tester) async {
      const customIcon = IconData(0xe000, fontFamily: 'PluginIcons');
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(customIcon, semanticLabel: 'Plugin action'),
                AppIcon(Icons.search, weight: 700),
                IconTheme(
                  data: IconThemeData(fill: 1, weight: 700),
                  child: AppIcon(Icons.search),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(SvgPicture), findsNothing);
      expect(find.byType(RichText), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
  );
}
