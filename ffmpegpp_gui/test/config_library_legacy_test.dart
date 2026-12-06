import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/config_library_page.dart';
import 'package:ffmpegpp_gui/pages/legacy_pipeline_preview_page.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:ffmpegpp_gui/services/quick_config_storage.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> _clone(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

class _MemoryConfig extends ConfigService {
  final _settings = AppConfig()
    ..language = 'en'
    ..aiEnabled = false
    ..autosaveEnabled = false
    ..nodeMiniMap = false
    ..disableAnimations = true
    ..menuStyle = 'gray'
    ..cardStyle = 'gray'
    ..pillStyle = 'gray';
  List<Map<String, dynamic>> entries = [];
  int saves = 0;
  bool discardSave = false;
  Object? loadFailure;
  Completer<void>? saveGate;

  @override
  AppConfig get config => _settings;
  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async {
    transform(_settings);
  }

  @override
  Future<List<Map<String, dynamic>>> loadLibrary() async {
    if (loadFailure != null) throw loadFailure!;
    return entries.map(_clone).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> loadLibraryStrict() async =>
      entries.map(_clone).toList();
  @override
  Future<void> saveLibrary(List<Map<String, dynamic>> value) async {
    saves++;
    await saveGate?.future;
    if (discardSave) throw const FileSystemException('Simulated save failure');
    entries = value.map(_clone).toList();
  }

  @override
  Future<void> flush() async {}
  @override
  void dispose() {}
}

class _Backend extends BackendClient {
  _Backend() : super(NativeProcessManager());
  int legacyExports = 0;
  int newExports = 0;

  @override
  Future<Map<String, dynamic>> fppxLegacyExport(
    String path, {
    required Map<String, dynamic> graph,
    required String description,
  }) async {
    legacyExports++;
    return {'success': false, 'error': 'No native IO in library tests'};
  }

  @override
  Future<Map<String, dynamic>> fppx2Export(
    String path, {
    required int mode,
    required String description,
    Map<String, dynamic>? graph,
    List<dynamic>? quickItems,
    bool encrypted = false,
    String password = '',
    int encryptAlgo = 0x02,
    int? formatVersion,
  }) async {
    newExports++;
    return {'success': false, 'error': 'No native IO in library tests'};
  }
}

class _LibraryState extends AppState {
  final storage = _MemoryConfig();
  final native = _Backend();
  @override
  ConfigService get configService => storage;
  @override
  BackendClient get backend => native;
}

// Keep QuickConfigStorage out of the real user data directory.
class _EmptyQuickDirectory implements Directory {
  @override
  Future<Directory> create({bool recursive = false}) async => this;
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => const Stream<FileSystemEntity>.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _entry({String? format = 'legacy'}) => {
  'id': 'original',
  'name': 'Archive preset',
  'description': 'Keep the original description',
  'updated_at': '2026-01-01T00:00:00.000Z',
  if (format != null) 'format': format,
  'future_entry_data': {
    'preserve': [1, true, null],
  },
  'graph': {
    'nodes': [
      {
        'id': 'future',
        'type': 'unknown',
        'type_id': 219,
        'params': {
          'raw_vendor_data': {
            'levels': [
              1,
              {'keep': 'opaque'},
            ],
          },
        },
        'x': 34.0,
        'y': 56.0,
      },
    ],
    'connections': [],
    'future_graph_data': 'keep source exactly',
  },
};

Future<_LibraryState> _mount(
  WidgetTester tester, {
  List<Map<String, dynamic>> entries = const [],
  bool disableAnimations = true,
  Object? loadFailure,
}) async {
  tester.view.physicalSize = const Size(1800, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _LibraryState();
  state.storage.entries = entries.map(_clone).toList();
  state.storage.loadFailure = loadFailure;
  state.storage.config.disableAnimations = disableAnimations;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 500));
    state.dispose();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(glassEffect: 'none'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: const ConfigLibraryPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<void> _menu(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('More'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _confirmLegacyConversion(
  WidgetTester tester, {
  bool keepOriginal = true,
}) async {
  await tester.tap(find.byKey(const ValueKey('legacy-preview-convert')));
  await tester.pumpAndSettle();
  final checkbox = tester.widget<CheckboxListTile>(
    find.byKey(const ValueKey('legacy-convert-keep-original')),
  );
  expect(checkbox.value, isTrue);
  if (!keepOriginal) {
    await tester.tap(
      find.byKey(const ValueKey('legacy-convert-keep-original')),
    );
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const ValueKey('legacy-convert-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  bool? previousMobile;
  Directory? previousDirectory;
  const windowChannel = MethodChannel('window_manager');
  setUp(() {
    previousMobile = debugIsMobilePlatformOverride;
    debugIsMobilePlatformOverride = false;
    previousDirectory = QuickConfigStorage.directoryOverride;
    QuickConfigStorage.directoryOverride = _EmptyQuickDirectory();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (_) async => false);
  });
  tearDown(() {
    debugIsMobilePlatformOverride = previousMobile;
    QuickConfigStorage.directoryOverride = previousDirectory;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
  });

  testWidgets('library load failure is visible and cannot replace it with an empty library', (tester) async {
    final original = _entry(format: 'v3');
    final state = await _mount(tester, entries: [original],
        loadFailure: const FileSystemException('unreadable library'));
    expect(find.byKey(const ValueKey('config-library-load-error')), findsOneWidget);
    final create = find.byWidgetPredicate(
      (widget) => widget is Tooltip && widget.message == 'New Config',
    ).hitTestable();
    expect(create, findsOneWidget);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(state.storage.saves, 0);
    expect(state.storage.entries, [original]);
    state.storage.loadFailure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('config-library-load-error')), findsNothing);
    expect(find.text('Archive preset'), findsOneWidget);
    expect(state.storage.saves, 0);
  });

  for (final operation in ['Rename', 'Duplicate', 'Delete']) {
    testWidgets('failed $operation keeps the visible and persisted library entry', (tester) async {
      final original = _entry(format: 'v3');
      final state = await _mount(tester, entries: [original]);
      state.storage.discardSave = true;
      await _menu(tester, operation);
      if (operation == 'Rename') {
        await tester.enterText(find.byType(TextField), 'Should not persist');
        await tester.tap(find.text('Confirm'));
      } else if (operation == 'Delete') {
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      }
      await tester.pumpAndSettle();
      expect(state.storage.entries, [original]);
      expect(find.text('Archive preset'), findsOneWidget);
      expect(find.text('Should not persist'), findsNothing);
      expect(find.text('Archive preset (copy)'), findsNothing);
      expect(find.textContaining('Could not save config'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('new config is persisted as v3 without format choice or beta', (
    tester,
  ) async {
    final state = await _mount(tester, disableAnimations: false);
    await tester.tap(find.text('New Config').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Beta'), findsNothing);
    expect(find.text('Legacy'), findsNothing);
    expect(find.text('File format'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Modern preset');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(state.storage.entries.single['format'], 'v3');
    expect(state.storage.entries.single['name'], 'Modern preset');
    expect(find.byType(PipelineEditorPage), findsOneWidget);
    expect(find.byType(LegacyPipelinePreviewPage), findsNothing);
    expect(find.textContaining('Beta'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final disableAnimations in [false, true]) {
    testWidgets(
      'new config accepts keyboard submission, disableAnimations=$disableAnimations',
      (tester) async {
        final state = await _mount(
          tester,
          disableAnimations: disableAnimations,
        );
        await tester.tap(find.text('New Config').first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '  Keyboard preset  ');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(state.storage.saves, 1);
        expect(state.storage.entries.single['name'], 'Keyboard preset');
        expect(find.byType(PipelineEditorPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final dismissal in ['cancel', 'barrier', 'escape']) {
    testWidgets('new config can close and reopen via $dismissal', (
      tester,
    ) async {
      final state = await _mount(tester, disableAnimations: false);
      await tester.tap(find.text('New Config').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Discard this name');
      switch (dismissal) {
        case 'cancel':
          await tester.tap(find.text('Cancel'));
        case 'barrier':
          await tester.tapAt(const Offset(10, 10));
        case 'escape':
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(state.storage.saves, 0);
      expect(state.storage.entries, isEmpty);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('New Config').first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'New Config',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  for (final keyboardSubmit in [false, true]) {
    testWidgets('rename survives animated close, keyboard=$keyboardSubmit', (
      tester,
    ) async {
      final original = _entry(format: 'v2');
      final state = await _mount(
        tester,
        entries: [original],
        disableAnimations: false,
      );
      await _menu(tester, 'Rename');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        original['name'],
      );
      await tester.enterText(find.byType(TextField), '  Renamed preset  ');
      if (keyboardSubmit) {
        await tester.testTextInput.receiveAction(TextInputAction.done);
      } else {
        await tester.tap(find.text('Confirm'));
      }
      await tester.pumpAndSettle();
      expect(state.storage.saves, 1);
      expect(state.storage.entries.single['name'], 'Renamed preset');
      expect(state.storage.entries.single['graph'], original['graph']);
      expect(find.text('Renamed preset'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'encrypted export retains edits across rebuilds and animated cancel',
    (tester) async {
      final original = _entry(format: 'v2');
      final state = await _mount(
        tester,
        entries: [original],
        disableAnimations: false,
      );
      await _menu(tester, 'Export');
      await tester.enterText(find.byType(TextField), 'Edited description');
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Export'));
      await tester.pumpAndSettle();
      expect(find.text('Password cannot be empty'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), 'secret');
      await tester.enterText(find.byType(TextField).at(2), 'mismatch');
      await tester.tap(find.widgetWithText(FilledButton, 'Export'));
      await tester.pumpAndSettle();
      expect(find.text('Passwords do not match'), findsOneWidget);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<TextField>(find.byType(TextField))
            .map((field) => field.controller!.text),
        ['Edited description', 'secret', 'mismatch'],
      );
      await tester.tap(find.byType(TextField).at(2));
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.storage.entries.single, original);
      expect(state.storage.saves, 0);
      expect(state.native.legacyExports + state.native.newExports, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final format in <String?>['legacy', null]) {
    testWidgets(
      'legacy view and cancellation never modify storage, format=$format',
      (tester) async {
        final original = _entry(format: format);
        final state = await _mount(tester, entries: [original]);
        await tester.tap(find.text('Archive preset'));
        await tester.pumpAndSettle();
        expect(find.byType(LegacyPipelinePreviewPage), findsOneWidget);
        expect(find.byType(PipelineEditorPage), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(Switch), findsNothing);
        expect(state.mcpOnSave, isNull);
        expect(state.mcpOnAddNode, isNull);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(state.storage.saves, 0);
        expect(state.storage.entries.single, original);
        expect(state.native.legacyExports + state.native.newExports, 0);
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(find.text('View legacy'), findsOneWidget);
        expect(find.text('Convert to new format copy'), findsOneWidget);
        expect(find.text('Edit'), findsNothing);
      },
    );
  }

  testWidgets(
    'conversion waits for persistence and isolates v3 copy and raw params',
    (tester) async {
      final original = _entry(format: null);
      final state = await _mount(tester, entries: [original]);
      await tester.tap(find.text('Archive preset'));
      await tester.pumpAndSettle();
      final preview = tester.widget<LegacyPipelinePreviewPage>(
        find.byType(LegacyPipelinePreviewPage),
      );
      final sourceGraph = preview.graph;
      final gate = Completer<void>();
      state.storage.saveGate = gate;
      await _confirmLegacyConversion(tester);
      expect(find.byType(PipelineEditorPage), findsNothing);
      expect(state.storage.entries, [original]);
      gate.complete();
      await tester.pumpAndSettle();
      expect(state.storage.entries, hasLength(2));
      expect(state.storage.entries.first, original);
      final copy = state.storage.entries.last;
      expect(copy['id'], isNot('original'));
      expect(copy['format'], 'v3');
      expect(copy['description'], original['description']);
      expect(copy['future_entry_data'], original['future_entry_data']);
      final originalNode = (original['graph']['nodes'] as List).single;
      final copiedNode = (copy['graph']['nodes'] as List).single;
      expect(copiedNode, originalNode);
      final editor = tester.widget<PipelineEditorPage>(
        find.byType(PipelineEditorPage),
      );
      final editable = editor.video.pipelineGraph;
      (editable.nodes.single.params['raw_vendor_data']['levels'] as List).add(
        'changed',
      );
      expect(sourceGraph.nodes.single.params, originalNode['params']);
      expect(state.storage.entries.first, original);
      editor.onSave(editable);
      await tester.pumpAndSettle();
      expect(state.storage.entries.first, original);
      expect(state.storage.entries.last['format'], 'v3');
    },
  );

  testWidgets('unchecked conversion removes legacy only after copy persists', (
    tester,
  ) async {
    final original = _entry();
    final state = await _mount(tester, entries: [original]);
    final gate = Completer<void>();
    state.storage.saveGate = gate;
    await tester.tap(find.text('Archive preset'));
    await tester.pumpAndSettle();
    await _confirmLegacyConversion(tester, keepOriginal: false);
    expect(state.storage.entries, [original]);
    expect(find.byType(PipelineEditorPage), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(state.storage.saves, 2);
    expect(state.storage.entries, hasLength(1));
    expect(state.storage.entries.single['id'], isNot('original'));
    expect(state.storage.entries.single['format'], 'v3');
    expect(find.byType(PipelineEditorPage), findsOneWidget);
  });

  testWidgets('failed conversion does not remove the legacy entry', (
    tester,
  ) async {
    final original = _entry();
    final state = await _mount(tester, entries: [original]);
    state.storage.discardSave = true;
    await _menu(tester, 'Convert to new format copy');
    expect(find.byType(LegacyPipelinePreviewPage), findsOneWidget);
    await _confirmLegacyConversion(tester, keepOriginal: false);
    expect(find.byType(PipelineEditorPage), findsNothing);
    expect(state.storage.entries, [original]);
    expect(find.textContaining('Could not save config'), findsOneWidget);
  });

  testWidgets('v2 opens directly and saves as the current v3 format', (tester) async {
    final state = await _mount(tester, entries: [_entry(format: 'v2')]);
    await tester.tap(find.text('Archive preset'));
    await tester.pumpAndSettle();
    expect(find.byType(LegacyPipelinePreviewPage), findsNothing);
    final editor = tester.widget<PipelineEditorPage>(
      find.byType(PipelineEditorPage),
    );
    editor.onSave(
      PipelineGraph(
        nodes: [PipelineNode(id: 'edited', type: PipelineStepType.start)],
      ),
    );
    await tester.pumpAndSettle();
    expect(state.storage.entries.single['format'], 'v3');
    expect(
      state.storage.entries.single['graph']['nodes'].single['id'],
      'edited',
    );
  });

  for (final format in ['legacy', 'v2', 'v3']) {
    testWidgets('ordinary duplicate keeps format=$format', (tester) async {
      final original = _entry(format: format);
      final state = await _mount(tester, entries: [original]);
      await _menu(tester, 'Duplicate');
      expect(state.storage.entries, hasLength(2));
      expect(state.storage.entries.first, original);
      expect(state.storage.entries.last['format'], format);
      await tester.tap(find.text('Archive preset (copy)'));
      await tester.pumpAndSettle();
      expect(
        find.byType(LegacyPipelinePreviewPage),
        format == 'legacy' ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(PipelineEditorPage),
        format != 'legacy' ? findsOneWidget : findsNothing,
      );
      if (format == 'legacy') {
        final preview = tester.widget<LegacyPipelinePreviewPage>(find.byType(LegacyPipelinePreviewPage));
        expect(preview.graph.nodes.single.id, 'future');
        expect(preview.graph.extraFields['future_graph_data'], 'keep source exactly');
      }
    });
  }

  testWidgets(
    'legacy export description is read-only and cancel keeps source',
    (tester) async {
      final original = _entry();
      final state = await _mount(tester, entries: [original]);
      await _menu(tester, 'Export');
      expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(state.storage.entries.single, original);
      expect(state.storage.saves, 0);
      expect(state.native.legacyExports + state.native.newExports, 0);
    },
  );
}
