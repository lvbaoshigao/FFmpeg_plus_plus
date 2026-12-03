import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/legacy_pipeline_preview_page.dart';
import 'package:ffmpegpp_gui/pages/pipeline_editor_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/services/fppx2_service.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:ffmpegpp_gui/theme/app_theme.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

PipelineGraph _graph(String prefix) => PipelineGraph(
  nodes: [
    PipelineNode(
      id: '$prefix-in',
      type: PipelineStepType.start,
      x: 2900,
      y: 3000,
    ),
    PipelineNode(
      id: '$prefix-out',
      type: PipelineStepType.output,
      x: 3200,
      y: 3000,
    ),
  ],
  connections: [
    PipelineConnection(
      id: '$prefix-link',
      fromNodeId: '$prefix-in',
      toNodeId: '$prefix-out',
    ),
  ],
);

class _MigrationBackend extends BackendClient {
  _MigrationBackend() : super(NativeProcessManager());
  bool newFormat = false;
  int importVersion = 2;
  bool readOnly = false;
  int? exportedVersion;
  int currentExports = 0;
  int legacyExports = 0;
  final imported = _graph('imported');
  Map<String, dynamic>? exportedGraph;

  @override
  Future<Map<String, dynamic>> fppxImport(
    String path, {
    bool force = false,
    String password = '',
  }) async => {
    'success': true,
    'data': {
      'is_new_format': newFormat,
      'format_version': newFormat ? importVersion : 1,
      'read_only': readOnly,
      'mode': FppxService.modeNodeEditor,
      'graph': imported.toJson(),
      'description': 'Legacy fixture',
    },
  };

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
    currentExports++;
    exportedVersion = formatVersion;
    exportedGraph = graph;
    return {
      'success': false,
      'data': {
        'errors': ['Captured current-format export'],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> fppxLegacyExport(
    String path, {
    required Map<String, dynamic> graph,
    required String description,
  }) async {
    legacyExports++;
    return {'success': false};
  }
}

class _MemoryConfig extends ConfigService {
  final fixture = AppConfig()
    ..language = 'en'
    ..aiEnabled = false
    ..autosaveEnabled = false
    ..disableAnimations = true
    ..cardStyle = 'gray'
    ..pillStyle = 'gray';
  @override
  AppConfig get config => fixture;
  @override
  Future<void> update(AppConfig Function(AppConfig) transform) async { transform(fixture); }
  @override
  void dispose() {}
}

class _MigrationState extends AppState {
  final settings = _MemoryConfig();
  final native = _MigrationBackend();
  @override
  ConfigService get configService => settings;
  @override
  BackendClient get backend => native;
}

final class _PickedFile extends PlatformFile {
  @override
  String get name => 'migration.fppx';
  @override
  Uri get uri => Uri.file('/tmp/migration.fppx');
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int lengthSync() => 0;
  @override
  Future<int> length() async => 0;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List(0);
  @override
  Stream<Uint8List> readAsByteStream() => const Stream.empty();
}

class _MigrationPicker extends FilePickerPlatform {
  @override
  Future<PlatformFile?> pickFile({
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
  }) async => _PickedFile();
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump();
}

Future<_MigrationState> _mount(WidgetTester tester) async {
  final state = _MigrationState();
  final previousMobile = debugIsMobilePlatformOverride;
  final previousPicker = FilePickerPlatform.instance;
  debugIsMobilePlatformOverride = false;
  FilePickerPlatform.instance = _MigrationPicker();
  tester.view.physicalSize = const Size(1440, 960);
  tester.view.devicePixelRatio = 1;
  const window = MethodChannel('window_manager');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(window, (_) async => false);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    state.dispose();
    debugIsMobilePlatformOverride = previousMobile;
    FilePickerPlatform.instance = previousPicker;
    tester.view.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(window, null);
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: PipelineEditorPage(
          video: VideoFile(id: 'format-migration', filename: 'Template'),
          initialGraph: _graph('original'),
          onSave: (_) => fail('Import and preview must not save automatically'),
        ),
      ),
    ),
  );
  await _settle(tester);
  return state;
}

Set<String> _ids(_MigrationState state) =>
    state.mcpOnListNodes!().map((node) => node['id'] as String).toSet();

void main() {
  testWidgets(
    'legacy import stays in compatibility view until conversion is accepted',
    (tester) async {
      final state = await _mount(tester);
      final before = _ids(state);
      await tester.tap(find.byTooltip('Load Config'));
      await _settle(tester);
      expect(find.byType(LegacyPipelinePreviewPage), findsOneWidget);
      expect(_ids(state), before);
      await tester.pageBack();
      await _settle(tester);
      expect(find.byType(LegacyPipelinePreviewPage), findsNothing);
      expect(_ids(state), before);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'accepting legacy conversion loads a current-format editable graph',
    (tester) async {
      final state = await _mount(tester);
      final originalImport = state.native.imported.toJson();
      await tester.tap(find.byTooltip('Load Config'));
      await _settle(tester);
      expect(find.byType(LegacyPipelinePreviewPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('legacy-convert-keep-original')),
        findsNothing,
      );
      final preview = tester.element(find.byType(LegacyPipelinePreviewPage));
      Navigator.of(
        preview,
      ).pop(const LegacyPipelineConversionResult(convert: true));
      await _settle(tester);
      expect(_ids(state), {'imported-in', 'imported-out'});
      expect(state.native.imported.toJson(), originalImport);
      expect(
        find.byKey(const ValueKey('editor-desktop-write-format')),
        findsNothing,
      );
      expect(find.textContaining('Beta'), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Export Config'));
        await _settle(tester);
        await tester.tap(find.widgetWithText(FilledButton, 'Export'));
        for (var i = 0; i < 20 && state.native.currentExports == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await _settle(tester);
      });
      expect(state.native.currentExports, 1);
      expect(state.native.exportedVersion, 3);
      expect(state.native.legacyExports, 0);
      expect(
        (state.native.exportedGraph!['nodes'] as List).map(
          (node) => node['id'],
        ),
        ['imported-in', 'imported-out'],
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('V3 import retains root metadata through editing and undo', (tester) async {
    final state = await _mount(tester);
    state.native.newFormat = true;
    state.native.importVersion = 3;
    state.native.imported.extraFields['metadata'] = {'future': [1, true, null]};
    await tester.tap(find.byTooltip('Load Config'));
    await _settle(tester);
    state.mcpOnAddNode!('audioVolume', 0, 0);
    state.mcpOnUndo!();
    // Export observes the complete current document after import and undo.
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Export Config'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Export'));
      for (var i = 0; i < 20 && state.native.currentExports == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await _settle(tester);
    });
    expect(state.native.exportedVersion, 3);
    expect(state.native.exportedGraph!['metadata'], {'future': [1, true, null]});
    expect(_ids(state), {'imported-in', 'imported-out'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only V3 import preserves the existing editable document', (tester) async {
    final state = await _mount(tester);
    final original = _ids(state);
    state.native.newFormat = true;
    state.native.importVersion = 3;
    state.native.readOnly = true;
    await tester.tap(find.byTooltip('Load Config'));
    await _settle(tester);
    expect(_ids(state), original);
    expect(find.textContaining('read-only'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'current-format imports open for editing without a legacy conversion prompt',
    (tester) async {
      final state = await _mount(tester);
      state.native.newFormat = true;
      await tester.tap(find.byTooltip('Load Config'));
      await _settle(tester);
      expect(find.byType(LegacyPipelinePreviewPage), findsNothing);
      expect(_ids(state), {'imported-in', 'imported-out'});
      expect(tester.takeException(), isNull);
    },
  );
}
