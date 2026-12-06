import 'package:ffmpegpp_gui/widgets/app_search_field.dart';
import 'package:ffmpegpp_gui/widgets/mobile_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'mobile settings hint stays centered with inherited field height',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            inputDecorationTheme: const InputDecorationTheme(
              constraints: BoxConstraints(minHeight: 56),
              contentPadding: EdgeInsets.symmetric(vertical: 12),
            ),
          ),
          home: Scaffold(
            body: Center(
              child: MobileSearchPill(
                controller: controller,
                hint: '搜索设置…',
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final hint = tester.getRect(find.text('搜索设置…'));
      final pill = tester.getRect(find.byType(MobileSearchPill));
      expect((hint.center.dy - pill.center.dy).abs(), lessThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings field keeps its baseline when clear action appears', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: AppSearchField(
                controller: controller,
                focusNode: focus,
                hint: '搜索设置…',
                clearLabel: '清除搜索',
                onChanged: (_) {},
                onClear: controller.clear,
              ),
            ),
          ),
        ),
      ),
    );
    final emptyHeight = tester.getSize(find.byType(TextField)).height;
    final hintCenter = tester.getCenter(find.text('搜索设置…')).dy;
    await tester.enterText(find.byType(TextField), 'theme');
    await tester.pump();
    expect(tester.getSize(find.byType(TextField)).height, emptyHeight);
    expect(
      (tester.getCenter(find.byType(EditableText)).dy - hintCenter).abs(),
      lessThanOrEqualTo(2),
    );
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pump();
    expect(controller.text, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
