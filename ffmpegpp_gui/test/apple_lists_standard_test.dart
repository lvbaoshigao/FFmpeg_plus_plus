import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/log_page.dart';
import 'package:ffmpegpp_gui/pages/plugins_page.dart';
import 'package:ffmpegpp_gui/pages/queue_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/theme/app_control_style.dart';
import 'package:ffmpegpp_gui/theme/app_strings.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:ffmpegpp_gui/widgets/ffmpeg_status_panel.dart';
import 'package:ffmpegpp_gui/widgets/task_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _ListsState extends AppState {
  _ListsState(String language) {
    config
      ..language = language
      ..autoCheckUpdate = false
      ..pluginsEnabled = true
      ..cardStyle = 'gray'
      ..pillStyle = 'gray'
      ..menuStyle = 'gray';
  }

  final records = <LogEntry>[];
  final events = <String>[];
  PluginManager? manager;

  @override
  List<LogEntry> get logEntries => records;
  @override
  PluginManager? get plugins => manager;
  @override
  void selectNav(int index) => events.add('nav:$index');
  @override
  Future<bool> pauseTask(String id) async {
    events.add('pause:$id');
    return true;
  }

  @override
  Future<bool> resumeTask(String id) async {
    events.add('resume:$id');
    return true;
  }

  @override
  void cancelTask(String id) => events.add('stop:$id');
}

class _ListsManager extends PluginManager {
  _ListsManager(this.record)
    : super(
        root: Directory.systemTemp,
        runtime: const UnavailablePluginRuntime(),
        appVersion: '6.0.0-beta2',
      );

  final InstalledPlugin record;
  @override
  bool get featureEnabled => true;
  @override
  List<InstalledPlugin> get plugins => [record];
}

Widget _host(
  Widget child, {
  _ListsState? state,
  double scale = 2,
  ThemeData? theme,
  bool scroll = false,
}) {
  final app = MaterialApp(
    theme: theme ?? AppTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(body: scroll ? SingleChildScrollView(child: child) : child),
  );
  return state == null
      ? app
      : ChangeNotifierProvider<AppState>.value(value: state, child: app);
}

void _view(WidgetTester tester, Size size) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Finder _button(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    )
    .first;

TaskInfo _task(TaskStatus status) => TaskInfo(
  id: 'list-task',
  videoId: 'video',
  filename: 'A recognisable media file.mp4',
  inputPath: '/missing/list-source.mp4',
  outputPath: '/missing/list-output.mp4',
  config: TranscodeConfig(),
  status: status,
  elapsed: '00:12:34',
  remaining: '00:01:23',
  pipelineCalls: [BackendCall(action: 'transcode', params: {})],
  callProgresses: const [0.25],
);

void main() {
  tearDown(() => debugIsMobilePlatformOverride = null);

  for (final language in ['en', 'zh']) {
    for (final status in [TaskStatus.processing, TaskStatus.paused]) {
      testWidgets(
        '320pt $language $status keeps task controls separate and usable',
        (tester) async {
          _view(tester, const Size(320, 800));
          debugIsMobilePlatformOverride = true;
          final state = _ListsState(language);
          addTearDown(state.dispose);
          await tester.pumpWidget(
            _host(
              TaskCard(task: _task(status), detailsInSheet: true),
              state: state,
              scroll: true,
            ),
          );
          await tester.pump();
          final actions = find.byKey(const ValueKey('task-actions-list-task'));
          expect(actions, findsOneWidget);
          final filename = find.text('A recognisable media file.mp4');
          expect(tester.widget<Text>(filename).maxLines, 2);
          expect(
            tester.getTopLeft(actions).dy,
            greaterThan(tester.getBottomLeft(filename).dy),
          );
          final pause = status == TaskStatus.paused
              ? (language == 'zh' ? '继续' : 'Resume')
              : (language == 'zh' ? '暂停' : 'Pause');
          final stop = language == 'zh' ? '停止' : 'Stop';
          for (final label in [pause, stop]) {
            final rect = tester.getRect(_button(label));
            expect(rect.height, greaterThanOrEqualTo(44));
            expect(rect.width, greaterThanOrEqualTo(44));
            expect(rect.right, lessThanOrEqualTo(320));
          }
          await tester.tap(_button(pause));
          await tester.pump();
          await tester.tap(_button(stop));
          expect(state.events, [
            status == TaskStatus.paused
                ? 'resume:list-task'
                : 'pause:list-task',
            'stop:list-task',
          ]);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets(
    'desktop log rows support keyboard selection and large text reflow',
    (tester) async {
      _view(tester, const Size(360, 800));
      debugIsMobilePlatformOverride = false;
      final state = _ListsState('en');
      addTearDown(state.dispose);
      state.records.add(
        LogEntry(
          timestamp: DateTime(2026, 12, 6, 12, 34, 56),
          message: 'A log message with a long /media/source/file.mp4 path',
          category: 'info',
        ),
      );
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _host(const LogPage(embedded: true), state: state),
        );
        await tester.pump();
        final message = find.byType(SelectableText);
        final row = find
            .ancestor(of: message, matching: find.byType(AppControl))
            .first;
        expect(tester.getSize(row).height, greaterThanOrEqualTo(44));
        final surface = find
            .descendant(of: row, matching: find.byType(AppControlSurface))
            .first;
        Focus.of(tester.element(surface)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(tester.widget<AppControl>(row).selected, isTrue);
        expect(
          tester.getSemantics(row).flagsCollection.isSelected,
          Tristate.isTrue,
        );
        // Pill actions use material_ui's Tooltip with excluded tooltip
        // semantics; Flutter's built-in byTooltip cannot match that class.
        final copy = find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Copy selected',
        );
        expect(copy, findsOneWidget);
        final overflow = find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'More actions',
        );
        await tester.tap(overflow);
        await tester.pump();
        expect(copy.hitTestable(), findsOneWidget);
        expect(tester.getSize(copy).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(copy).width, greaterThanOrEqualTo(44));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        Focus.of(tester.element(surface)).requestFocus();
        await tester.pump();
        expect(
          tester.getTopLeft(message).dy,
          greaterThan(tester.getBottomLeft(find.text('Info').last).dy),
        );
        expect(tester.widget<Text>(find.text('Info').last).style?.fontSize, 11);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(tester.widget<AppControl>(row).selected, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('mobile logs use opaque semantic surfaces in $brightness', (
      tester,
    ) async {
      _view(tester, const Size(320, 800));
      debugIsMobilePlatformOverride = true;
      final state = _ListsState('zh');
      addTearDown(state.dispose);
      state.records.add(
        LogEntry(
          timestamp: DateTime(2026),
          message: '读取媒体信息',
          category: 'info',
        ),
      );
      final theme = brightness == Brightness.dark
          ? AppTheme.dark()
          : AppTheme.light();
      await tester.pumpWidget(
        _host(const LogPage(embedded: true), state: state, theme: theme),
      );
      final row = find
          .ancestor(of: find.text('读取媒体信息'), matching: find.byType(AppControl))
          .first;
      expect(
        tester.widget<AppControl>(row).color,
        theme.colorScheme.surfaceContainerLow,
      );
      expect(tester.widget<AppControl>(row).color?.a, 1);
      await tester.tap(row);
      await tester.pump();
      expect(tester.widget<AppControl>(row).selected, isTrue);
      expect(
        tester.widget<AppControl>(row).color,
        theme.colorScheme.surfaceContainerHigh,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'short large-text queue empty state scrolls to the Projects action',
    (tester) async {
      _view(tester, const Size(320, 260));
      debugIsMobilePlatformOverride = true;
      final state = _ListsState('en');
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(const QueuePage(), state: state));
      final action = _button('Go to Projects');
      await tester.ensureVisible(action);
      await tester.pump();
      expect(tester.getSize(action).height, greaterThanOrEqualTo(44));
      await tester.tap(action);
      expect(state.events, ['nav:0']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'plugin contribution actions expose full names at 200 percent text',
    (tester) async {
      _view(tester, const Size(320, 900));
      debugIsMobilePlatformOverride = true;
      const actionName = 'Preview a deliberately long media workspace theme';
      final manifest = PluginManifest.fromJson({
        'format_version': 1,
        'id': 'org.example.lists',
        'api_version': 1,
        'app_version': '>=6.0.0-beta2 <7.0.0',
        'Basic_info': {
          'Name': 'Media tools',
          'Version': '1.0.0',
          'IsPreview': false,
          'Summary': 'Trusted tools',
        },
        'themes': [
          {
            'kind': 'ffmpegpp.theme',
            'schema_version': 1,
            'id': 'workspace',
            'name': actionName,
            'values': {'card_style': 'gray'},
          },
        ],
      });
      final manager = _ListsManager(
        InstalledPlugin(manifest: manifest, enabled: true),
      );
      addTearDown(manager.dispose);
      final state = _ListsState('en')..manager = manager;
      addTearDown(state.dispose);
      await tester.pumpWidget(_host(const PluginsPage(), state: state));
      final label = find.text(actionName);
      expect(label, findsOneWidget);
      expect(tester.widget<Text>(label).maxLines, isNull);
      expect(tester.widget<Text>(label).softWrap, isNot(false));
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
      );
      final action = _button(actionName);
      expect(tester.getSize(action).height, greaterThanOrEqualTo(44));
      expect(tester.getRect(action).right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final strings in [AppStrings.en, AppStrings.zh]) {
    testWidgets('FFmpeg ${strings.lang} status actions retain 44pt targets', (
      tester,
    ) async {
      _view(tester, const Size(260, 900));
      await tester.pumpWidget(
        _host(
          FfmpegStatusPanel(
            strings: strings,
            checking: false,
            found: false,
            version: '',
            path: '',
            onDetect: () {},
            onInstall: () {},
            onBrowse: () {},
          ),
          scroll: true,
        ),
      );
      final buttons = find.byWidgetPredicate(
        (widget) => widget is ButtonStyleButton,
      );
      expect(buttons, findsNWidgets(3));
      for (final element in buttons.evaluate()) {
        final rect = tester.getRect(find.byWidget(element.widget));
        expect(rect.height, greaterThanOrEqualTo(44));
        expect(rect.width, greaterThanOrEqualTo(44));
        expect(rect.right, lessThanOrEqualTo(260));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
