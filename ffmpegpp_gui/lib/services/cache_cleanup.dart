import 'dart:io';

/// Persistent imports require a separate, explicit destructive action.
enum CacheCleanupScope { caches, importedAssets }

/// Counts only successfully deleted files; failures and protected files stay visible.
final class CacheCleanupResult {
  const CacheCleanupResult({
    this.freedBytes = 0,
    this.deletedFiles = 0,
    this.retainedFiles = 0,
    this.failedOperations = 0,
    this.memoryBytes = 0,
    this.removedPaths = const [],
  });

  final int freedBytes;
  final int deletedFiles;
  final int retainedFiles;
  final int failedOperations;
  final int memoryBytes;
  final List<String> removedPaths;

  bool get hasFailures => failedOperations > 0;
  bool get didRemoveAnything => deletedFiles > 0 || memoryBytes > 0;

  CacheCleanupResult withMemoryBytes(int bytes) => CacheCleanupResult(
    freedBytes: freedBytes,
    deletedFiles: deletedFiles,
    retainedFiles: retainedFiles,
    failedOperations: failedOperations,
    memoryBytes: bytes,
    removedPaths: removedPaths,
  );

  CacheCleanupResult withFailure() => CacheCleanupResult(
    freedBytes: freedBytes,
    deletedFiles: deletedFiles,
    retainedFiles: retainedFiles,
    failedOperations: failedOperations + 1,
    memoryBytes: memoryBytes,
    removedPaths: removedPaths,
  );

  bool removed(String path) => removedPaths.any(
    (removed) =>
        CacheCleanupService.normalizePath(removed) ==
        CacheCleanupService.normalizePath(path),
  );
}

/// Manual cleanup with a narrow ownership boundary, independent of Flutter.
///
/// Temporary roots are scanned shallowly. Only the isolated file_picker and
/// legacy import directories are traversed; no symlinks or FFmpeg staging
/// directories are followed. Directory providers are injected so Android's
/// actual path_provider cache directory need not equal Directory.systemTemp.
final class CacheCleanupService {
  CacheCleanupService({
    required this.cacheDirectories,
    required this.importedAssetsDirectory,
    this.documentsDirectory,
    this.referencedPaths,
    this.importsInProgress,
    Future<void> Function(File file)? deleteFile,
  }) : _deleteFile = deleteFile ?? _delete;

  final List<Future<Directory> Function()> cacheDirectories;
  final Future<Directory> Function() importedAssetsDirectory;
  final Future<Directory> Function()? documentsDirectory;

  /// Return an immutable reference snapshot. Reusing the same set while its
  /// contents are unchanged avoids a set comparison, but equal new sets are
  /// supported. A content change during alias resolution retains the file.
  final Set<String> Function()? referencedPaths;
  final bool Function()? importsInProgress;
  final Future<void> Function(File file) _deleteFile;

  static Future<void> _delete(File file) async => file.delete();

  static String normalizePath(String path) {
    final normalized = File(path).absolute.uri.normalizePath().toFilePath();
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  Future<CacheCleanupResult> clear(CacheCleanupScope scope) async {
    var freed = 0;
    var deleted = 0;
    var retained = 0;
    var failures = 0;
    final removed = <String>[];
    final visited = <String>{};
    final startedAt = DateTime.now();
    // A stable snapshot gives O(1) membership checks. Resolve each newly seen
    // alias once, including /data/user/0 vs /data/data paths on Android.
    Set<String>? previousReferences;
    var activeReferences = <String>{};
    final canonicalByPath = <String, String>{};
    bool sameSnapshot(Set<String>? previous, Set<String> current) =>
        identical(previous, current) ||
        (previous != null &&
            previous.length == current.length &&
            previous.containsAll(current));

    Future<void> refreshReferences() async {
      final current = referencedPaths?.call() ?? const <String>{};
      if (sameSnapshot(previousReferences, current)) {
        previousReferences = current;
        return;
      }
      previousReferences = current;
      final next = <String>{};
      for (final path in current) {
        if (path.isEmpty) continue;
        final normalized = normalizePath(path);
        next.add(normalized);
        var canonical = canonicalByPath[normalized];
        if (canonical == null) {
          try {
            canonical = normalizePath(await File(path).resolveSymbolicLinks());
            canonicalByPath[normalized] = canonical;
          } on FileSystemException {
            // Pending outputs may not exist yet; normalized paths still count.
          }
        }
        if (canonical != null) next.add(canonical);
      }
      activeReferences = next;
    }

    bool isReferenced(String path) =>
        activeReferences.contains(normalizePath(path));

    Future<void> removeFile(File file, {required bool imported}) async {
      final path = normalizePath(file.path);
      if (!visited.add(path)) return;
      try {
        // Recheck after asynchronous enumeration; never delete a replacement link.
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
          return;
        }
        final stat = await file.stat();
        if (scope == CacheCleanupScope.caches) await refreshReferences();
        if (scope == CacheCleanupScope.caches &&
            (isReferenced(file.path) ||
                (imported && (importsInProgress?.call() ?? false)) ||
                !stat.modified.isBefore(startedAt))) {
          retained++;
          return;
        }
        // No await between the final reference check and issuing the deletion.
        if (scope == CacheCleanupScope.caches &&
            (isReferenced(file.path) ||
                !sameSnapshot(
                  previousReferences,
                  referencedPaths?.call() ?? const <String>{},
                ))) {
          retained++;
          return;
        }
        await _deleteFile(file);
        freed += stat.size;
        deleted++;
        removed.add(file.path);
      } on FileSystemException {
        // Another cleanup may already have removed this file.
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          failures++;
        }
      } catch (_) {
        failures++;
      }
    }

    Future<void> scan(
      Directory directory, {
      required bool recursive,
      required bool importsOnly,
    }) async {
      try {
        final type = await FileSystemEntity.type(
          directory.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.notFound) return;
        if (type != FileSystemEntityType.directory) {
          failures++;
          return;
        }
        // Manual recursion ensures inaccessible children don't abort siblings,
        // and a symlinked subtree can never escape the owned import directory.
        await for (final entity in directory.list(followLinks: false)) {
          if (entity is Directory && recursive) {
            await scan(entity, recursive: true, importsOnly: importsOnly);
          } else if (entity is File) {
            final name = entity.uri.pathSegments.last;
            final imported = importsOnly || name.startsWith('ffmpegpp_import_');
            final generated =
                name.endsWith('.jpg') &&
                (name.startsWith('ffmpegpp_thumb_') ||
                    name.startsWith('ffmpegpp_preview_') ||
                    name.startsWith('ffmpegpp_full_'));
            if (scope == CacheCleanupScope.importedAssets ||
                imported ||
                generated) {
              await removeFile(entity, imported: imported);
            }
          }
        }
      } catch (_) {
        failures++;
      }
    }

    if (scope == CacheCleanupScope.importedAssets) {
      try {
        final root = await importedAssetsDirectory();
        final rootType = await FileSystemEntity.type(
          root.path,
          followLinks: false,
        );
        if (rootType != FileSystemEntityType.notFound &&
            rootType != FileSystemEntityType.directory) {
          throw FileSystemException(
            'Imported asset root is not a directory',
            root.path,
          );
        }
        // Never remove the whole data directory or an external wallpaper source.
        for (final name
            in rootType == FileSystemEntityType.notFound
                ? const <String>[]
                : const ['fonts', 'background']) {
          await scan(
            Directory('${root.path}${Platform.pathSeparator}$name'),
            recursive: false,
            importsOnly: false,
          );
        }
      } catch (_) {
        failures++;
      }
    } else {
      final roots = <String>{};
      for (final resolve in cacheDirectories) {
        try {
          final directory = await resolve();
          if (await FileSystemEntity.type(directory.path) ==
              FileSystemEntityType.notFound) {
            continue;
          }
          final root = Directory(await directory.resolveSymbolicLinks());
          if (!roots.add(normalizePath(root.path))) continue;
          await scan(root, recursive: false, importsOnly: false);
          await scan(
            Directory('${root.path}${Platform.pathSeparator}file_picker'),
            recursive: true,
            importsOnly: true,
          );
        } catch (_) {
          failures++;
        }
      }
      if (documentsDirectory case final resolve?) {
        try {
          final documents = await resolve();
          await scan(
            Directory(
              '${documents.path}${Platform.pathSeparator}ffmpegpp_imports',
            ),
            recursive: true,
            importsOnly: true,
          );
        } catch (_) {
          failures++;
        }
      }
    }
    return CacheCleanupResult(
      freedBytes: freed,
      deletedFiles: deleted,
      retainedFiles: retained,
      failedOperations: failures,
      removedPaths: List.unmodifiable(removed),
    );
  }
}
