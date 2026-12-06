import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpegpp_gui/pages/plugins_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manager.dart';
import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/widgets/mobile_glass_pill.dart';
import 'package:ffmpegpp_gui/widgets/polygon_morph_loader.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _manifest = PluginManifest(
  id: 'org.example.feedback',
  appVersion: '>=6.0.0-beta2 <7.0.0',
  basicInfo: PluginBasicInfo(
    name: 'Feedback plugin',
    version: '1.0.0',
    isPreview: false,
    summary: 'Import feedback regression fixture',
  ),
);
const _statusKey = ValueKey('plugin_operation_status');

final class _PickedPackage extends PlatformFile {
  @override
  String get name => 'feedback.fppplugin';
  @override
  Uri get uri => Uri.parse('content://picker/feedback');
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => 3;
  @override
  Future<int?> length() async => 3;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList([1, 2, 3]);
  @override
  Stream<Uint8List> readAsByteStream() =>
      Stream.value(Uint8List.fromList([1, 2, 3]));
}

class _Picker extends FilePickerPlatform {
  final picked = Completer<PlatformFile?>();
  int calls = 0;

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
  }) {
    calls++;
    return picked.future;
  }
}

class _Manager extends PluginManager {
  _Manager()
    : super(
        root: Directory.systemTemp,
        runtime: const UnavailablePluginRuntime(),
        appVersion: '6.0.0-beta2',
      );

  final inspection = Completer<PluginPackageInspection>();
  final installation = Completer<InstalledPlugin>();
  int inspections = 0;
  int installations = 0;

  @override
  bool get featureEnabled => true;

  @override
  Future<PluginPackageInspection> inspectPackage(Uint8List bytes) {
    inspections++;
    return inspection.future;
  }

  @override
  Future<InstalledPlugin> installPackage(Uint8List bytes) {
    installations++;
    return installation.future;
  }

  void finishInspection() => inspection.complete(
    PluginPackageInspection(
      manifest: _manifest,
      filePaths: ['manifest.json'],
      hasModule: false,
      compressedSize: 3,
      expandedSize: 100,
    ),
  );
}

class _PageState extends AppState {
  _PageState(this.manager) {
    config
      ..language = 'en'
      ..pluginsEnabled = true
      ..cardStyle = 'gray'
      ..glassEffect = 'gray'
      ..menuStyle = 'gray'
      ..pillStyle = 'gray';
  }

  final PluginManager manager;

  @override
  PluginManager get plugins => manager;
}

Future<void> _pumpPage(
  WidgetTester tester,
  _Manager manager,
  _Picker picker, {
  required bool mobile,
  bool reduceMotion = false,
}) async {
  final previousMobile = debugIsMobilePlatformOverride;
  final previousPicker = FilePickerPlatform.instance;
  debugIsMobilePlatformOverride = mobile;
  FilePickerPlatform.instance = picker;
  tester.view
    ..physicalSize = mobile ? const Size(320, 720) : const Size(1200, 800)
    ..devicePixelRatio = 1;
  final state = _PageState(manager);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
    manager.dispose();
    debugIsMobilePlatformOverride = previousMobile;
    FilePickerPlatform.instance = previousPicker;
    tester.view.reset();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(mobile ? 2 : 1),
          ),
          child: child!,
        ),
        home: const Scaffold(body: PluginsPage()),
      ),
    ),
  );
  await _pumpFeedback(tester);
}

Finder _importButton() => find.byWidgetPredicate(
  (widget) =>
      widget is MobileGlassPillAction && widget.tooltip == 'Import plugin',
);

MobileGlassPillAction _importAction(WidgetTester tester) =>
    tester.widget<MobileGlassPillAction>(_importButton());

Future<void> _tapImport(WidgetTester tester) async {
  final button = _importButton().hitTestable();
  expect(button, findsOneWidget);
  expect(_importAction(tester).onTap, isNotNull);
  await tester.tap(button);
}

// A pending operation has an intentional repeating loader. Advance UI
// transitions without waiting for that animation to stop.
Future<void> _pumpFeedback(WidgetTester tester) async {
  await tester.pump();
  for (var frame = 0; frame < 5; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _expectBusy(WidgetTester tester, {bool reduceMotion = false}) {
  expect(find.text('Processing, please wait…'), findsOneWidget);
  expect(
    tester.widget<Semantics>(find.byKey(_statusKey)).properties.liveRegion,
    true,
  );
  expect(find.byType(LinearProgressIndicator), findsNothing);
  expect(find.byType(CircularProgressIndicator), findsNothing);
  expect(_importAction(tester).onTap, isNull);
  final loader = find.descendant(
    of: find.byKey(_statusKey),
    matching: find.byType(PolygonMorphLoader),
  );
  expect(loader, findsOneWidget);
  expect(tester.widget<PolygonMorphLoader>(loader).hollow, isFalse);
  expect(
    tester.binding.transientCallbackCount,
    reduceMotion ? 0 : greaterThan(0),
  );
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets(
    'reduced motion keeps plugin waiting feedback static and cancelable',
    (tester) async {
      final manager = _Manager();
      final picker = _Picker();
      await _pumpPage(
        tester,
        manager,
        picker,
        mobile: false,
        reduceMotion: true,
      );
      await _tapImport(tester);
      await _pumpFeedback(tester);
      await tester.pumpAndSettle();
      _expectBusy(tester, reduceMotion: true);
      picker.picked.complete(null);
      await _pumpFeedback(tester);
      expect(find.byKey(_statusKey), findsNothing);
      expect(_importAction(tester).onTap, isNotNull);
    },
  );

  for (final mobile in [false, true]) {
    testWidgets(
      'import shows the solid loader, blocks repeats and reports success (mobile: $mobile)',
      (tester) async {
        final manager = _Manager();
        final picker = _Picker();
        await _pumpPage(tester, manager, picker, mobile: mobile);
        final retry = _importAction(tester).onTap!;
        await _tapImport(tester);
        // A second callback before the toolbar rebuilds must also be ignored.
        retry();
        await _pumpFeedback(tester);
        expect(picker.calls, 1);
        _expectBusy(tester);

        picker.picked.complete(_PickedPackage());
        await _pumpFeedback(tester);
        expect(manager.inspections, 1);
        _expectBusy(tester);

        manager.finishInspection();
        await _pumpFeedback(tester);
        expect(find.text('Install plugin preview'), findsOneWidget);
        expect(manager.installations, 0);
        final install = find.widgetWithText(FilledButton, 'Install disabled');
        await tester.ensureVisible(install);
        await _pumpFeedback(tester);
        expect(install.hitTestable(), findsOneWidget);
        await tester.tap(install);
        await _pumpFeedback(tester);
        expect(manager.installations, 1);
        _expectBusy(tester);
        retry();
        expect(picker.calls, 1);

        manager.installation.complete(InstalledPlugin(manifest: _manifest));
        await _pumpFeedback(tester);
        expect(find.byKey(_statusKey), findsNothing);
        expect(find.text('Plugin installed and disabled'), findsOneWidget);
        expect(_importAction(tester).onTap, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final stage in ['inspection', 'installation']) {
    testWidgets('failed $stage reports the error and releases import', (
      tester,
    ) async {
      final manager = _Manager();
      final picker = _Picker()..picked.complete(_PickedPackage());
      await _pumpPage(tester, manager, picker, mobile: true);
      await _tapImport(tester);
      await _pumpFeedback(tester);
      _expectBusy(tester);
      if (stage == 'installation') {
        manager.finishInspection();
        await _pumpFeedback(tester);
        final install = find.widgetWithText(FilledButton, 'Install disabled');
        await tester.ensureVisible(install);
        await _pumpFeedback(tester);
        expect(install.hitTestable(), findsOneWidget);
        await tester.tap(install);
        await _pumpFeedback(tester);
        manager.installation.completeError(
          const PluginException('Install failed'),
        );
      } else {
        manager.inspection.completeError(
          const PluginException('Inspect failed'),
        );
      }
      await _pumpFeedback(tester);
      expect(find.byKey(_statusKey), findsNothing);
      expect(
        find.text(
          stage == 'installation' ? 'Install failed' : 'Inspect failed',
        ),
        findsOneWidget,
      );
      expect(_importAction(tester).onTap, isNotNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('canceling the picker clears busy feedback without an error', (
    tester,
  ) async {
    final manager = _Manager();
    final picker = _Picker();
    await _pumpPage(tester, manager, picker, mobile: true);
    await _tapImport(tester);
    await _pumpFeedback(tester);
    _expectBusy(tester);
    picker.picked.complete(null);
    await _pumpFeedback(tester);
    expect(find.byKey(_statusKey), findsNothing);
    expect(_importAction(tester).onTap, isNotNull);
    expect(manager.inspections, 0);
    expect(manager.installations, 0);
    expect(find.byIcon(Icons.cancel_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
