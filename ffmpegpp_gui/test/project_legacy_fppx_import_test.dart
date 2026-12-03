import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/pages/legacy_pipeline_preview_page.dart';
import 'package:ffmpegpp_gui/pages/project_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/backend_client.dart';
import 'package:ffmpegpp_gui/services/native_process.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

PipelineGraph _importGraph() => PipelineGraph(
  nodes: [
    PipelineNode(id: 'source', type: PipelineStepType.start),
    PipelineNode(
      id: 'convert',
      type: PipelineStepType.imageConvert,
      params: {
        'nested': {
          'values': [1, 2],
        },
      },
    ),
    PipelineNode(id: 'output', type: PipelineStepType.output),
  ],
  connections: [
    PipelineConnection(id: 'a', fromNodeId: 'source', toNodeId: 'convert'),
    PipelineConnection(id: 'b', fromNodeId: 'convert', toNodeId: 'output'),
  ],
);

class _ImportBackend extends BackendClient {
  _ImportBackend({required this.isNewFormat, this.importData = const {}})
    : super(NativeProcessManager());

  final bool isNewFormat;
  final Map<String, dynamic> importData;

  @override
  Future<Map<String, dynamic>> fppxImport(
    String path, {
    bool force = false,
    String password = '',
  }) async => {
    'success': true,
    'data': {
      'mode': 1,
      'is_new_format': isNewFormat,
      'description': 'Imported graph description',
      'graph': _importGraph().toJson(),
      ...importData,
    },
  };
}

class _ProjectState extends AppState {
  _ProjectState({
    required bool isNewFormat,
    Map<String, dynamic> importData = const {},
  }) : importBackend = _ImportBackend(
         isNewFormat: isNewFormat,
         importData: importData,
       ) {
    config
      ..language = 'en'
      ..editMode = 0
      ..cardStyle = 'gray'
      ..pillStyle = 'gray'
      ..menuStyle = 'gray'
      ..glassEffect = 'gray';
  }

  final _ImportBackend importBackend;
  final List<VideoFile> files = [
    for (final id in ['first', 'second'])
      VideoFile(
        id: id,
        filename: '$id.png',
        filepath: '/tmp/$id.png',
        parsed: true,
        fileMediaType: MediaType.image,
      ),
  ];
  final List<PipelineGraph> applied = [];

  @override
  BackendClient get backend => importBackend;

  @override
  List<VideoFile> get videos => files;

  @override
  List<VideoFile> get standaloneVideos => files;

  @override
  VideoFile? videoById(String id) =>
      files.where((file) => file.id == id).firstOrNull;

  @override
  void updateVideoPipeline(String id, PipelineGraph graph) {
    final index = files.indexWhere((file) => file.id == id);
    if (index < 0) return;
    files[index] = files[index].copyWith(pipelineGraph: graph);
    applied.add(graph);
    notifyListeners();
  }
}

final class _FppxFile extends PlatformFile {
  _FppxFile([this.filePath = '/tmp/workflow.fppx']);
  final String filePath;

  @override
  String get name => 'workflow.fppx';
  @override
  Uri get uri => Uri.file(filePath);
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => 0;
  @override
  Future<int?> length() async => 0;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List(0);
  @override
  Stream<Uint8List> readAsByteStream() => const Stream.empty();
}

class _ImportPicker extends FilePickerPlatform {
  _ImportPicker([this.sourcePath]);
  final String? sourcePath;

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
  }) async => _FppxFile(sourcePath ?? '/tmp/workflow.fppx');
}

Future<void> _pumpImport(
  WidgetTester tester,
  _ProjectState state, {
  bool selectTargets = true,
  String? sourcePath,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final previousPicker = FilePickerPlatform.instance;
  final previousMobile = debugIsMobilePlatformOverride;
  FilePickerPlatform.instance = _ImportPicker(sourcePath);
  debugIsMobilePlatformOverride = false;
  addTearDown(() async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
    FilePickerPlatform.instance = previousPicker;
    debugIsMobilePlatformOverride = previousMobile;
    state.dispose();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const ProjectPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Import Config'));
  await tester.pumpAndSettle();
  if (!selectTargets) return;
  expect(find.byType(CheckboxListTile), findsNWidgets(2));
  for (var index = 0; index < 2; index++) {
    await tester.tap(find.byType(CheckboxListTile).at(index));
    await tester.pumpAndSettle();
  }
}

Future<File> _sourceFile(WidgetTester tester, List<int> bytes) async {
  final source = await tester.runAsync(() async {
    final directory = await Directory.systemTemp.createTemp(
      'project_import_preservation_',
    );
    final file = File('${directory.path}/workflow.fppx');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  });
  addTearDown(
    () => tester.runAsync(() => source!.parent.delete(recursive: true)),
  );
  return source!;
}

void main() {
  for (final convert in [false, true]) {
    testWidgets(
      'legacy project import requires conversion confirmation: $convert',
      (tester) async {
        final state = _ProjectState(isNewFormat: false);
        await _pumpImport(tester, state);
        await tester.tap(
          find.widgetWithText(FilledButton, 'Convert and apply new format'),
        );
        await tester.pumpAndSettle();

        final previewFinder = find.byType(LegacyPipelinePreviewPage);
        expect(previewFinder, findsOneWidget);
        final preview = tester.widget<LegacyPipelinePreviewPage>(previewFinder);
        expect(preview.name, 'workflow');
        expect(preview.description, 'Imported graph description');
        expect(
          find.byKey(const ValueKey('legacy-convert-keep-original')),
          findsNothing,
        );
        expect(state.applied, isEmpty);
        Navigator.of(tester.element(previewFinder)).pop(
          LegacyPipelineConversionResult(convert: convert, keepOriginal: true),
        );
        await tester.pumpAndSettle();

        if (!convert) {
          expect(state.applied, isEmpty);
          expect(find.text('Convert and apply new format'), findsOneWidget);
        } else {
          expect(state.applied, hasLength(2));
          final first = state.applied.first;
          final second = state.applied.last;
          expect(first.nodes.first.params['file_media_type'], 'image');
          final firstValues =
              (first.nodes[1].params['nested'] as Map)['values'] as List;
          firstValues.add(3);
          expect((second.nodes[1].params['nested'] as Map)['values'], [1, 2]);
          expect((preview.graph.nodes[1].params['nested'] as Map)['values'], [
            1,
            2,
          ]);
        }
        expect(state.tasks, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final version in [2, 3]) {
    testWidgets(
      'read-only V$version project import preserves the source and refuses application',
      (tester) async {
        final original = <int>[0x46, 0x50, 0x50, 0x58, version, 0, 0xff];
        final source = await _sourceFile(tester, original);
        final state = _ProjectState(
          isNewFormat: true,
          importData: {'format_version': version, 'read_only': true},
        );
        await _pumpImport(
          tester,
          state,
          selectTargets: false,
          sourcePath: source.path,
        );
        expect(find.textContaining('read-only'), findsOneWidget);
        expect(find.byType(CheckboxListTile), findsNothing);
        expect(find.widgetWithText(FilledButton, 'Apply'), findsNothing);
        expect(state.applied, isEmpty);
        expect(state.tasks, isEmpty);
        expect(await tester.runAsync(source.readAsBytes), original);
        expect(tester.takeException(), isNull);
      },
    );
  }

  final unsafeQuickItems = <String, Map<String, dynamic>>{
    'unknown operation': {
      'key': 'future_operation',
      'params': <String, dynamic>{},
    },
    'extra item field': {
      'key': 'compress',
      'params': <String, dynamic>{},
      'future_field': true,
    },
  };
  for (final entry in unsafeQuickItems.entries) {
    testWidgets(
      'V3 project quick import refuses an ${entry.key} without changing source or targets',
      (tester) async {
        final original = <int>[0x46, 0x50, 0x50, 0x58, 3, 2, 0xff];
        final source = await _sourceFile(tester, original);
        final state = _ProjectState(
          isNewFormat: true,
          importData: {
            'format_version': 3,
            'mode': 2,
            'graph': null,
            'quick_items': [entry.value],
          },
        );
        final before = state.files
            .map((file) => file.pipelineGraph.toJson())
            .toList();
        await _pumpImport(
          tester,
          state,
          selectTargets: false,
          sourcePath: source.path,
        );
        expect(find.textContaining('cannot be preserved'), findsOneWidget);
        expect(find.byType(CheckboxListTile), findsNothing);
        expect(find.widgetWithText(FilledButton, 'Apply'), findsNothing);
        expect(state.applied, isEmpty);
        expect(state.tasks, isEmpty);
        expect(
          state.files.map((file) => file.pipelineGraph.toJson()).toList(),
          before,
        );
        expect(await tester.runAsync(source.readAsBytes), original);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('new-format project import applies without legacy preview', (
    tester,
  ) async {
    final state = _ProjectState(isNewFormat: true);
    await _pumpImport(tester, state);
    expect(find.text('Convert and apply new format'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();

    expect(find.byType(LegacyPipelinePreviewPage), findsNothing);
    expect(state.applied, hasLength(2));
    expect(tester.takeException(), isNull);
  });
}
