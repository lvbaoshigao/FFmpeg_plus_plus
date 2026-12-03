import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final dark in [false, true]) {
    for (final language in ['en', 'zh']) {
      testWidgets(
        'Markdown inherits the migrated theme and localized selection menu ($dark/$language)',
        (tester) async {
          final theme = dark ? AppTheme.dark() : AppTheme.light();
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              locale: Locale(language),
              supportedLocales: const [Locale('en'), Locale('zh')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: const Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 360,
                    child: MarkdownBody(
                      data: 'Selectable response',
                      selectable: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final selectable = find.byType(SelectableText);
          expect(
            selectable,
            findsOneWidget,
            reason:
                'Markdown must use the same Material widget family as the app',
          );
          final text = tester.widget<SelectableText>(selectable);
          final spanStyle = text.textSpan?.style;
          expect(spanStyle?.color, theme.textTheme.bodyMedium!.color);
          expect(spanStyle?.fontSize, theme.textTheme.bodyMedium!.fontSize);
          expect(
            Theme.of(tester.element(selectable)).colorScheme.brightness,
            theme.brightness,
          );

          await tester.longPress(selectable);
          await tester.pumpAndSettle();
          final copyLabel = MaterialLocalizations.of(tester.element(selectable))
              .copyButtonLabel;
          expect(copyLabel, language == 'zh' ? '复制' : 'Copy');
          expect(
            find.text(copyLabel),
            findsWidgets,
            reason:
                'the selected Markdown text must open a localized context menu',
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
      );
    }
  }
}
