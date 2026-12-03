import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpegpp_gui/pages/settings_page.dart';
import 'package:ffmpegpp_gui/platform/app_platform.dart';
import 'package:ffmpegpp_gui/providers/app_state.dart';
import 'package:ffmpegpp_gui/services/cache_cleanup.dart';
import 'package:ffmpegpp_gui/services/config_service.dart';
import 'package:ffmpegpp_gui/widgets/cache_cleanup_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _MemoryConfig extends ConfigService {
  int saves = 0;
  Map<String, dynamic>? saved;

  @override
  Future<void> save() async {
    saves++;
    saved = jsonDecode(jsonEncode(config.toJson())) as Map<String, dynamic>;
  }
}

class _SettingsState extends AppState {
  final memory = _MemoryConfig();

  @override
  ConfigService get configService => memory;
}

Future<File> _file(Directory root, String name, [int bytes = 8]) async {
  final file = File('${root.path}/$name');
  await file.parent.create(recursive: true);
  await file.writeAsBytes(List.filled(bytes, 1));
  await file.setLastModified(DateTime(2020));
  return file;
}

Future<void> _showCleanup(
  WidgetTester tester,
  Future<CacheCleanupResult> Function(CacheCleanupScope) cleanup, {
  bool zh = false,
  Size size = const Size(600, 800),
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              animationStyle: AnimationStyle.noAnimation,
              builder: (_) => CacheCleanupDialog(isZh: zh, onCleanup: cleanup),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group('CacheCleanupService', () {
    late Directory sandbox;
    late Directory temp;
    late Directory cache;
    late Directory documents;
    late Directory assets;

    setUp(() async {
      sandbox = await Directory.systemTemp.createTemp('ffmpegpp-cleanup-test-');
      temp = await Directory('${sandbox.path}/temp').create();
      cache = await Directory('${sandbox.path}/android-cache').create();
      documents = await Directory('${sandbox.path}/documents').create();
      assets = await Directory('${documents.path}/FFmpeg++').create();
    });
    tearDown(() async => sandbox.delete(recursive: true));

    CacheCleanupService service({
      Set<String> Function()? references,
      bool Function()? importing,
      Future<void> Function(File)? delete,
      Future<Directory> Function()? assetRoot,
      List<Future<Directory> Function()>? roots,
    }) => CacheCleanupService(
      cacheDirectories:
          roots ?? [() async => temp, () async => cache, () async => temp],
      importedAssetsDirectory: assetRoot ?? () async => assets,
      documentsDirectory: () async => documents,
      referencedPaths: references,
      importsInProgress: importing,
      deleteFile: delete,
    );

    test(
      'cleans actual Android cache and legacy imports without recursing temp or deleting assets',
      () async {
        final removable = [
          await _file(temp, 'ffmpegpp_thumb_old.jpg'),
          await _file(temp, 'ffmpegpp_preview_old.jpg'),
          await _file(cache, 'ffmpegpp_full_old.jpg'),
          await _file(cache, 'ffmpegpp_import_orphan.mp4'),
          await _file(cache, 'file_picker/123/orphan.mp4'),
          await _file(documents, 'ffmpegpp_imports/old.mp4'),
        ];
        final protected = [
          await _file(assets, 'fonts/ffmpegpp_import_font.ttf'),
          await _file(assets, 'background/ffmpegpp_thumb_wallpaper.jpg'),
          await _file(temp, 'FFmpeg++/background/ffmpegpp_thumb_saved.jpg'),
          await _file(cache, 'unrelated/ffmpegpp_import_original.mp4'),
          await _file(cache, 'original.mp4'),
          await _file(
            temp,
            'ffmpegpp_thumbnail_work_live/ffmpegpp_thumb_partial.jpg',
          ),
          await _file(temp, 'fpp_frame_live/frame.jpg'),
        ];
        final result = await service().clear(CacheCleanupScope.caches);
        expect(result.deletedFiles, removable.length);
        expect(result.freedBytes, removable.length * 8);
        expect(result.failedOperations, 0);
        for (final file in removable) {
          expect(await file.exists(), isFalse, reason: file.path);
        }
        for (final file in protected) {
          expect(await file.exists(), isTrue, reason: file.path);
        }
      },
    );

    test(
      'retains input, output and parameter references through normalized paths',
      () async {
        final input = await _file(cache, 'file_picker/1/source.mp4');
        final output = await _file(temp, 'ffmpegpp_import_output.mp4');
        final subtitle = await _file(documents, 'ffmpegpp_imports/caption.srt');
        final refs = {
          '${cache.path}/file_picker/1/../1/source.mp4',
          output.path,
          subtitle.path,
        };
        final result = await service(
          references: () => refs,
        ).clear(CacheCleanupScope.caches);
        expect(result.deletedFiles, 0);
        expect(result.retainedFiles, 3);
        expect(await input.exists(), isTrue);
        expect(await output.exists(), isTrue);
        expect(await subtitle.exists(), isTrue);
      },
    );

    test(
      'resolves Android-style directory aliases before comparing references',
      () async {
        final input = await _file(cache, 'file_picker/1/source.mp4');
        final alias = Link('${sandbox.path}/data-data-alias');
        await alias.create(cache.path);
        final refs = {'${alias.path}/file_picker/1/source.mp4'};
        final result = await service(
          references: () => refs,
        ).clear(CacheCleanupScope.caches);
        expect(result.retainedFiles, 1);
        expect(await input.exists(), isTrue);
      },
      skip: Platform.isWindows,
    );

    test(
      'equal newly allocated reference sets still delete real orphan files',
      () async {
        final used = await _file(cache, 'file_picker/1/used.mp4');
        final firstOrphan = await _file(temp, 'ffmpegpp_thumb_orphan.jpg');
        final secondOrphan = await _file(cache, 'file_picker/2/orphan.mp4');
        final result = await service(
          references: () => {used.path},
        ).clear(CacheCleanupScope.caches);
        expect(result.deletedFiles, 2);
        expect(result.freedBytes, 16);
        expect(result.retainedFiles, 1);
        expect(await firstOrphan.exists(), isFalse);
        expect(await secondOrphan.exists(), isFalse);
        expect(await used.exists(), isTrue);
        final emptyReferences = await service(
          references: () => <String>{},
        ).clear(CacheCleanupScope.caches);
        expect(emptyReferences.deletedFiles, 1);
        expect(emptyReferences.retainedFiles, 0);
        expect(await used.exists(), isFalse);
      },
    );

    test(
      'refreshes reference snapshots when a project is added during cleanup',
      () async {
        final first = await _file(temp, 'ffmpegpp_thumb_first.jpg');
        final newlyUsed = await _file(cache, 'file_picker/1/source.mp4');
        var refs = <String>{};
        final result = await service(
          references: () => refs,
          delete: (file) async {
            await file.delete();
            if (file.path == first.path) refs = {newlyUsed.path};
          },
        ).clear(CacheCleanupScope.caches);
        expect(result.deletedFiles, 1);
        expect(result.retainedFiles, 1);
        expect(await newlyUsed.exists(), isTrue);
      },
    );

    test(
      'retains all media copies during pre-probe import while clearing older previews',
      () async {
        final importing = [
          await _file(temp, 'ffmpegpp_import_first_of_many.mp4'),
          await _file(cache, 'file_picker/1/second.mp4'),
          await _file(documents, 'ffmpegpp_imports/third.mp4'),
        ];
        await _file(temp, 'ffmpegpp_preview_old.jpg');
        final result = await service(
          importing: () => true,
        ).clear(CacheCleanupScope.caches);
        expect(result.retainedFiles, importing.length);
        expect(result.deletedFiles, 1);
        for (final file in importing) {
          expect(await file.exists(), isTrue);
        }
      },
    );

    test('does not remove images published after cleanup began', () async {
      final recent = await _file(temp, 'ffmpegpp_full_recent.jpg');
      await recent.setLastModified(
        DateTime.now().add(const Duration(seconds: 2)),
      );
      final result = await service().clear(CacheCleanupScope.caches);
      expect(result.retainedFiles, 1);
      expect(await recent.exists(), isTrue);
    });

    test(
      'reports partial delete and directory failures without overstating freed bytes',
      () async {
        final locked = await _file(cache, 'ffmpegpp_thumb_locked.jpg', 200);
        final removed = await _file(cache, 'ffmpegpp_full_old.jpg', 13);
        final result = await service(
          roots: [
            () async => throw const FileSystemException('unavailable cache'),
            () async => cache,
          ],
          delete: (file) async {
            if (file.path == locked.path) {
              throw FileSystemException('in use', file.path);
            }
            await file.delete();
          },
        ).clear(CacheCleanupScope.caches);
        expect(result.deletedFiles, 1);
        expect(result.freedBytes, 13);
        expect(result.failedOperations, 2);
        expect(result.removed(removed.path), isTrue);
        expect(result.removed(locked.path), isFalse);
        expect(await locked.exists(), isTrue);
      },
    );

    test(
      'asset removal is explicit, counts only successful deletes and keeps other data',
      () async {
        final font = await _file(assets, 'fonts/My Font.ttf', 17);
        final background = await _file(assets, 'background/wallpaper.jpg', 21);
        final config = await _file(assets, 'settings.json');
        final original = await _file(documents, 'original-wallpaper.jpg');
        final cacheFile = await _file(cache, 'ffmpegpp_thumb_old.jpg');
        final result = await service(
          delete: (file) async {
            if (file.path == font.path) {
              throw FileSystemException('in use', file.path);
            }
            await file.delete();
          },
        ).clear(CacheCleanupScope.importedAssets);
        expect(result.deletedFiles, 1);
        expect(result.freedBytes, 21);
        expect(result.failedOperations, 1);
        expect(result.removed(font.path), isFalse);
        expect(result.removed(background.path), isTrue);
        for (final file in [config, original, cacheFile, font]) {
          expect(await file.exists(), isTrue);
        }
      },
    );

    test(
      'never traverses import links or an asset root pointing outside the app',
      () async {
        final external = await Directory('${sandbox.path}/external').create();
        final externalFont = await _file(external, 'fonts/user.ttf');
        final externalImage = await _file(external, 'background/user.jpg');
        final picker = await Directory('${cache.path}/file_picker').create();
        await Link('${picker.path}/external').create(external.path);
        await Link('${picker.path}/font.ttf').create(externalFont.path);
        final rootLink = Link('${sandbox.path}/linked-assets');
        await rootLink.create(external.path);
        await service().clear(CacheCleanupScope.caches);
        final result = await service(
          assetRoot: () async => Directory(rootLink.path),
        ).clear(CacheCleanupScope.importedAssets);
        expect(result.deletedFiles, 0);
        expect(result.failedOperations, 1);
        expect(await externalFont.exists(), isTrue);
        expect(await externalImage.exists(), isTrue);
      },
      skip: Platform.isWindows,
    );

    test(
      'postprocessing failures preserve successful disk and memory statistics',
      () {
        const initial = CacheCleanupResult(
          freedBytes: 51,
          deletedFiles: 2,
          removedPaths: ['/a'],
        );
        final failed = initial.withFailure().withMemoryBytes(1024);
        expect(failed.deletedFiles, 2);
        expect(failed.freedBytes, 51);
        expect(failed.memoryBytes, 1024);
        expect(failed.failedOperations, 1);
        expect(failed.removedPaths, ['/a']);
      },
    );
  });

  group('CacheCleanupDialog', () {
    testWidgets(
      'requires explicit asset confirmation and cancel never starts cleanup',
      (tester) async {
        final scopes = <CacheCleanupScope>[];
        await _showCleanup(tester, (scope) async {
          scopes.add(scope);
          return const CacheCleanupResult();
        });
        await _tap(tester, 'cache-cleanup-assets');
        expect(scopes, isEmpty);
        await _tap(tester, 'cache-cleanup-cancel-assets');
        expect(scopes, isEmpty);
        await _tap(tester, 'cache-cleanup-assets');
        await _tap(tester, 'cache-cleanup-confirm-assets');
        expect(scopes, [CacheCleanupScope.importedAssets]);
        await _tap(tester, 'cache-cleanup-close');
        expect(find.byType(CacheCleanupDialog), findsNothing);
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await _tap(tester, 'cache-cleanup-cancel');
        expect(scopes, hasLength(1));
      },
    );

    testWidgets(
      'prevents repeated cleanup and back dismissal until result is available',
      (tester) async {
        final pending = Completer<CacheCleanupResult>();
        var calls = 0;
        await _showCleanup(tester, (_) {
          calls++;
          return pending.future;
        });
        final clear = find.byKey(const ValueKey('cache-cleanup-caches'));
        await tester.tap(clear);
        await tester.tap(clear);
        await tester.pump();
        expect(calls, 1);
        expect(find.text('Cleaning up'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(CacheCleanupDialog), findsOneWidget);
        pending.complete(
          const CacheCleanupResult(
            freedBytes: 4096,
            deletedFiles: 2,
            retainedFiles: 3,
            failedOperations: 1,
            memoryBytes: 1024,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Partially cleaned'), findsOneWidget);
        expect(find.textContaining('Kept 3 files'), findsOneWidget);
        expect(find.textContaining('4.0 KB on disk'), findsOneWidget);
        expect(find.textContaining('1.0 KB of image memory'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('cache-cleanup-retry')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('distinguishes empty cleanup from a failed operation', (
      tester,
    ) async {
      var calls = 0;
      await _showCleanup(tester, (_) async {
        if (++calls == 1) return const CacheCleanupResult();
        throw const FileSystemException('denied');
      });
      await _tap(tester, 'cache-cleanup-caches');
      expect(find.text('No removable files'), findsOneWidget);
      expect(find.text('Cleanup complete'), findsNothing);
      await _tap(tester, 'cache-cleanup-close');
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await _tap(tester, 'cache-cleanup-caches');
      expect(find.text('Cleanup could not finish'), findsOneWidget);
      expect(find.textContaining('1 cleanup operations'), findsOneWidget);
    });

    for (final zh in [true, false]) {
      for (final size in [const Size(320, 568), const Size(568, 320)]) {
        testWidgets(
          'scrolls choices, confirmation and result at 2x text ($zh, $size)',
          (tester) async {
            await _showCleanup(
              tester,
              (_) async => const CacheCleanupResult(
                deletedFiles: 1,
                freedBytes: 1024,
                retainedFiles: 12,
                failedOperations: 2,
              ),
              zh: zh,
              size: size,
              scale: 2,
            );
            expect(tester.takeException(), isNull);
            await _tap(tester, 'cache-cleanup-assets');
            expect(tester.takeException(), isNull);
            await _tap(tester, 'cache-cleanup-confirm-assets');
            expect(tester.takeException(), isNull);
            await tester.ensureVisible(
              find.byKey(const ValueKey('cache-cleanup-close')),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('cache-cleanup-close')).hitTestable(),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            await _tap(tester, 'cache-cleanup-close');
          },
        );
      }
    }
  });

  testWidgets(
    'mobile settings search finds navigation labels and toggle persists immediately',
    (tester) async {
      debugIsMobilePlatformOverride = true;
      addTearDown(() => debugIsMobilePlatformOverride = null);
      final state = _SettingsState();
      addTearDown(state.dispose);
      state.config
        ..language = 'en'
        ..cardStyle = 'gray'
        ..menuStyle = 'gray'
        ..pillStyle = 'gray'
        ..disableAnimations = true;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.search).first);
      await tester.pumpAndSettle();
      final search = find.byType(TextField).first;
      for (final removedEffect in ['comet', '彗星拖尾', 'particle']) {
        await tester.enterText(search, removedEffect);
        await tester.pumpAndSettle();
        expect(find.text('Surfaces & effects'), findsNothing);
      }
      for (final query in [
        '隐藏菜单栏文字描述',
        'hide navigation labels',
        'icons only',
      ]) {
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(find.text('Navigation & selection'), findsOneWidget);
      }
      await tester.tap(find.text('Navigation & selection'));
      await tester.pumpAndSettle();
      const key = ValueKey('settings-mobile-nav-hide-labels');
      await tester.ensureVisible(find.byKey(key));
      expect(tester.widget<SwitchListTile>(find.byKey(key)).value, isFalse);
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
      expect(state.config.mobileNavHideLabels, isTrue);
      expect(tester.widget<SwitchListTile>(find.byKey(key)).value, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(state.memory.saves, greaterThan(0));
      expect(state.memory.saved?['mobile_nav_hide_labels'], isTrue);
      await state.updateConfig((config) => config..mobileNavHideLabels = false);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(find.byKey(key)).value, isFalse);
      expect(find.text('Comet trail'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
