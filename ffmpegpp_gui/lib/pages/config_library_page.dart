import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../app.dart';
import '../models/models.dart';
import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../services/config_service.dart';
import '../services/fppx2_service.dart';
import '../services/quick_config_json_codec.dart';
import '../services/quick_config_pipeline.dart';
import '../services/quick_config_storage.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/app_strings.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_card.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_slider.dart';
import '../widgets/fppx_password.dart';
import '../widgets/glass_panel.dart';
import '../widgets/liquid_glass_mobile_nav.dart';
import '../widgets/mobile_glass_pill.dart';
// 生效的菜单栏位置（底部 ↔ 左右竖排导轨）：列表底部留白随之在 96 / 20 间切换
import '../widgets/mobile_nav_scope.dart';
import '../widgets/mobile_ui.dart';
// 统一下拉/弹出菜单样式（圆角 14 + 200ms 缩放展开，替代 PopupMenuButton）
import '../widgets/option_menu_bar.dart';
import '../widgets/toast.dart';
import 'legacy_pipeline_preview_page.dart';
import 'pipeline_editor_page.dart';
import 'quick_config_page.dart';

const _uuid = Uuid();

// 底部「节点 / 快捷」切换器：高度与图标按主菜单栏同一档放大到 44 / 18。
// 旧值 36px 高、最宽又被拉到 160px，在宽屏手机上接近 4.4:1 的细长条，
// 与 52px 的主菜单栏和内容卡片明显不成比例（用户反馈「长宽比异常」）。
const _kCompactMobileTabStyle = LiquidGlassTabBarStyle(
  capsuleHeight: 44,
  capsuleInset: 3,
  horizontalMargin: 0,
  bottomGap: 0,
  iconSize: 18,
);

class _ConfigEntry {
  final String id;
  String name;
  PipelineGraph graph;
  String description;
  DateTime updatedAt;

  /// 导出格式：legacy 只读兼容，v2 历史二进制，v3 当前全二进制。
  /// legacy 仅可兼容查看；转换为当前格式副本后才能编辑。
  String format;

  // Keep loaded legacy records intact, including fields this version cannot read.
  Map<String, dynamic>? _storedJson;

  _ConfigEntry({
    required this.id,
    required this.name,
    required this.graph,
    this.description = '',
    DateTime? updatedAt,
    this.format = 'v3',
  }) : updatedAt = updatedAt ?? DateTime.now();

  bool get isEditable => format == 'v2' || format == 'v3';
  String get documentId {
    final value = graph.extraFields['documentId'];
    return value is String && value.isNotEmpty ? value : id;
  }

  Map<String, dynamic> toJson() => !isEditable && _storedJson != null
      ? PipelineNode.deepCopyMap(_storedJson!)
      : {
          ...?_storedJson,
          'id': id,
          'name': name,
          'graph': _storedJson?['graph'] ?? graph.toJson(),
          'description': description,
          'updated_at': updatedAt.toIso8601String(),
          'format': format,
        };

  factory _ConfigEntry.fromJson(Map<String, dynamic> json) {
    final entry = _ConfigEntry(
      id: json['id'] as String? ?? _uuid.v4(),
      name: json['name'] as String? ?? '',
      graph: json['graph'] != null
          ? PipelineGraph.fromJson(json['graph'] as Map<String, dynamic>)
          : PipelineGraph(),
      description: json['description'] as String? ?? '',
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'] as String) ?? DateTime.now()
          : DateTime.now(),
      format: json['format'] as String? ?? 'legacy',
    );
    entry._storedJson = PipelineNode.deepCopyMap(json);
    return entry;
  }
}

class ConfigLibraryPage extends StatefulWidget {
  const ConfigLibraryPage({super.key});
  @override
  State<ConfigLibraryPage> createState() => _ConfigLibraryPageState();
}

class _ConfigLibraryPageState extends State<ConfigLibraryPage> {
  final List<_ConfigEntry> _configs = [];
  final List<QuickConfig> _quickConfigs = [];
  bool _loaded = false;
  bool _libraryLoading = false;
  bool _savingNewEntry = false;
  bool _librarySaving = false;
  Object? _libraryError;
  int _tabIndex = 0; // 0=节点编辑器配置, 1=快捷配置

  @override
  void initState() {
    super.initState();
    _loadLibrary();
  }

  Future<void> _loadLibrary() async {
    if (_libraryLoading || _librarySaving) return;
    setState(() { _libraryLoading = true; _loaded = false; });
    final state = context.read<AppState>();
    try {
      final list = await state.configService.loadLibrary();
      // Storage keeps damaged records quarantined. Never silently omit another
      // record here and then replace the library with that incomplete view.
      final entries = list.map(_ConfigEntry.fromJson).toList();
      if (!mounted) return;
      setState(() {
        _configs..clear()..addAll(entries);
        _libraryError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _libraryError = error);
    }
    try {
      final quick = await QuickConfigStorage.loadAll(null);
      if (mounted) setState(() { _quickConfigs..clear()..addAll(quick); });
    } catch (error) {
      if (mounted) _showPersistenceError(error);
    } finally {
      if (mounted) setState(() { _loaded = true; _libraryLoading = false; });
    }
  }

  Future<void> _commitLibrary(List<_ConfigEntry> entries) async {
    if (!_loaded || _libraryError != null) {
      throw StateError('Library could not be loaded; retry loading before saving');
    }
    if (_librarySaving) throw StateError('Library save in progress; please wait');
    final storage = context.read<AppState>().configService;
    final snapshot = entries.map((entry) => PipelineNode.deepCopyMap(entry.toJson())).toList();
    setState(() => _librarySaving = true);
    try {
      await storage.saveLibrary(snapshot);
      if (mounted) setState(() { _configs..clear()..addAll(entries); });
    } catch (error) {
      if (mounted && storage.libraryLoadState == LibraryLoadState.failed) {
        setState(() => _libraryError = error);
      }
      rethrow;
    } finally {
      if (mounted) setState(() => _librarySaving = false);
    }
  }

  List<_ConfigEntry> _replacing(_ConfigEntry updated) => [
    for (final entry in _configs) entry.id == updated.id ? updated : entry,
  ];

  void _showPersistenceError(Object error) {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    showToast(context, zh ? '配置保存失败，原内容已保留：$error' :
        'Could not save config; the original was kept: $error', type: ToastType.error);
  }

  Future<void> _newConfig() async {
    if (!_loaded || _libraryError != null || _librarySaving) {
      _showPersistenceError(_libraryError ?? StateError('Library is busy'));
      return;
    }
    final scheme = Theme.of(context).colorScheme;
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    var name = zh ? '新配置' : 'New Config';
    final result = await showDialog<String>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => AppAlertDialog(
        scrollable: true,
        icon: AppIcon(Icons.add_circle_outline, color: scheme.primary),
        title: Text(zh ? '新建配置' : 'New Config'),
        content: SizedBox(
          width: 360,
          // Let the field own its controller until the closing route unmounts.
          child: TextFormField(
            initialValue: name,
            onChanged: (value) => name = value,
            autofocus: true,
            decoration: InputDecoration(
              labelText: zh ? '配置名称' : 'Config Name',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            style: TextStyle(fontSize: 14, color: scheme.onSurface),
            onFieldSubmitted: (value) => Navigator.pop(ctx, value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, name),
            child: Text(zh ? '创建' : 'Create'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    await _createEntry(result, zh);
  }

  Future<void> _createEntry(String rawName, bool zh) async {
    final name = rawName.trim().isEmpty
        ? (zh ? '新配置' : 'New Config')
        : rawName.trim();
    final entry = _ConfigEntry(
      id: _uuid.v4(),
      name: name,
      graph: PipelineGraph(),
      format: 'v3',
    );
    if (await _persistNewEntry(entry, zh) && mounted) _openEditor(entry);
  }

  Future<bool> _persistNewEntry(_ConfigEntry entry, bool zh) async {
    if (_savingNewEntry) return false;
    _savingNewEntry = true;
    try {
      await _commitLibrary([..._configs, entry]);
      if (!mounted) return false;
      return true;
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          zh ? '配置保存失败，请重试' : 'Could not save config. Please retry.',
          type: ToastType.error,
        );
      }
      return false;
    } finally {
      _savingNewEntry = false;
    }
  }

  Future<void> _importQuickConfigJson(
    PlatformFile file, {
    required bool zh,
  }) async {
    final codec = QuickConfigJsonCodec(
      FppxService(context.read<AppState>().backend),
    );
    try {
      final source = utf8.decode(await file.readAsBytes());
      if (!mounted) return;
      // Importing never overwrites a local preset with the same ID.
      final id = _uuid.v4();
      QuickConfig? config;
      try {
        config = await codec.decode(source, id: id);
      } on QuickConfigJsonPasswordRequired {
        if (!mounted) return;
        final password = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          animationStyle: MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : null,
          builder: (_) => FppxPasswordDialog(
            zh: zh,
            attempt: (password) async {
              try {
                config = await codec.decode(source, password: password, id: id);
                return null;
              } on QuickConfigJsonPasswordException {
                return zh
                    ? '口令错误，或文件已损坏 / 被篡改'
                    : 'Wrong password, or the file is corrupted';
              } on FormatException catch (error) {
                return error.message;
              }
            },
          ),
        );
        if (!mounted) return;
        if (password == null) {
          showToast(context, zh ? '已取消' : 'Cancelled', type: ToastType.info);
          return;
        }
      }
      final imported = config;
      if (imported == null) return;
      if (imported.name.isEmpty) {
        imported.name = file.name.replaceFirst(
          RegExp(r'\.json$', caseSensitive: false),
          '',
        );
      }
      await QuickConfigStorage.save(imported);
      if (!mounted) return;
      setState(() {
        _quickConfigs.insert(0, imported);
        _tabIndex = 1;
      });
      showToast(
        context,
        zh
            ? '已导入快捷配置: ${imported.name}'
            : 'Imported quick config: ${imported.name}',
        type: ToastType.success,
      );
    } catch (error) {
      if (mounted) {
        _showImportErrors(zh ? '导入失败' : 'Import Failed', [
          error is FormatException
              ? error.message
              : (zh
                    ? '无法读取或保存快捷配置'
                    : 'Could not read or save quick configuration'),
        ]);
      }
    }
  }

  Future<void> _exportQuickConfigJson(
    QuickConfig config,
    _ExportOptions opts, {
    required bool zh,
  }) async {
    final codec = QuickConfigJsonCodec(
      FppxService(context.read<AppState>().backend),
    );
    try {
      final encoded = await codec.encode(
        config,
        encrypted: opts.encrypted,
        password: opts.password,
        encryptAlgo: opts.algo,
      );
      if (!mounted) return;
      final saved = await FilePicker.saveFile(
        dialogTitle: zh ? '保存快捷配置 JSON' : 'Save Quick Config JSON',
        fileName: '${config.name}.json',
        mimeType: 'application/json',
        bytes: Uint8List.fromList(utf8.encode(encoded)),
      );
      if (saved == null || !mounted) return;
      showToast(
        context,
        zh ? '已导出快捷配置 JSON' : 'Quick config JSON exported',
        type: ToastType.success,
      );
    } catch (error) {
      if (mounted) {
        _showImportErrors(zh ? '导出失败' : 'Export Failed', [
          error is FormatException
              ? error.message
              : (zh
                    ? '无法导出快捷配置 JSON'
                    : 'Could not export quick configuration JSON'),
        ]);
      }
    }
  }

  Future<void> _importFppx({bool force = false}) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final scheme = Theme.of(context).colorScheme;
    // Android 上 fppx 无 MIME 映射，FileType.custom 会失效（文件选择器不显示任何文件）。
    // 改用 FileType.any 并在 Dart 侧校验扩展名。
    final picked = await FilePicker.pickFile(
      type: FileType.any,
      dialogTitle: zh ? '导入配置' : 'Import Config',
    );
    if (picked == null) return;
    final name = picked.name;
    if (name.toLowerCase().endsWith('.json')) {
      if (mounted) await _importQuickConfigJson(picked, zh: zh);
      return;
    }
    if (!name.toLowerCase().endsWith('.fppx')) {
      if (mounted) {
        showToast(
          context,
          zh ? '请选择 .fppx 或 .json 文件' : 'Please select a .fppx or .json file',
          type: ToastType.warning,
        );
      }
      return;
    }
    if (picked.path == null) return;
    final path = picked.path!;
    if (!mounted) return; // pickFile 异步间隙后的首个 context 使用点
    final state = context.read<AppState>();

    // 新旧格式由 C++ 端解析（第 5 字节 0xFF = 新版），导入与校验行为完全一致。
    // 加密文件的口令流程由共享组件处理（首次不带口令 → need_password → 弹框重试）。
    final result = await importFppxWithPassword(
      context,
      FppxService(state.backend),
      path,
      force: force,
      zh: zh,
    );
    if (!mounted) return;
    if (result == null) return;
    if (_rejectReadOnlyImport(result, zh)) return;

    if (!result.success) {
      _showImportErrors(
        zh ? '导入失败' : 'Import Failed',
        result.errors.isEmpty ? [result.error ?? ''] : result.errors,
      );
      return;
    }

    // 存在未知节点类型且尚未确认强制导入：弹确认框（文案与交互按规格固定）
    if (result.needsForceConfirm) {
      final ids = result.unknownTypeIds.join(', ');
      final goOn = await showDialog<bool>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (ctx) => AppAlertDialog(
          // 同 project_page：不再覆盖 shape（否则会连主题的细描边一起丢掉）
          title: Row(
            children: [
              AppIcon(Icons.help_outline, size: 20, color: scheme.sem.warning),
              const SizedBox(width: 8),
              Text(
                zh ? '发现未知节点' : 'Unknown Node Type',
                style: TextStyle(color: scheme.onSurface),
              ),
            ],
          ),
          content: Text(
            zh
                ? '程序找不到ID为$ids节点的具体含义，可能是因为版本太旧，你可以尝试强制导入，但这可能会发生意料之外的事情'
                : 'The program cannot resolve node ID $ids (possibly created by a newer version). You can force-import, but unexpected behavior may occur.',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '强制导入' : 'Force Import'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (goOn == true) {
        // 重新选同一个文件强制导入
        await _importFppxPath(path, force: true);
      }
      return;
    }

    if (result.warnings.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (ctx) => AppAlertDialog(
          title: Row(
            children: [
              AppIcon(Icons.warning_amber, size: 20, color: scheme.sem.warning),
              const SizedBox(width: 8),
              Text(
                zh ? '版本警告' : 'Version Warning',
                style: TextStyle(color: scheme.onSurface),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final w in result.warnings)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '• $w',
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                zh ? '是否继续导入？' : 'Continue importing?',
                style: TextStyle(fontSize: 13, color: scheme.onSurface),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '继续' : 'Continue'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }

    final baseName = name.replaceAll(RegExp(r'\.[^.]+$'), '');

    // 快速模式（0x02）：导入为快捷配置（逻辑块无节点 ID，只存命令参数）
    if (result.mode == FppxService.modeQuick) {
      if (result.formatVersion >= 3 && _rejectUnsupportedQuickItems(result, zh)) return;
      final now = DateTime.now();
      final cfg = QuickConfig(
        id: _uuid.v4(),
        // 旧 0x02 文件没有 file_type；按 quick_items 的参数签名推断，
        // 不能像以前那样一律当视频（图片/音频配置会被贴错标签）。
        fileType: inferQuickFileTypeFromMaps(result.quickItems),
        name: baseName,
        description: result.description,
        createdAt: now,
        updatedAt: now,
        items: [
          for (final item in result.quickItems)
            QuickConfigItem.fromJson(PipelineNode.deepCopyMap(item)),
        ],
      );
      try {
        await QuickConfigStorage.save(cfg);
      } catch (_) {
        if (mounted) {
          showToast(
            context,
            zh ? '快捷配置保存失败，请重试' : 'Could not save quick config. Please retry.',
            type: ToastType.error,
          );
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _quickConfigs.insert(0, cfg);
        _tabIndex = 1; // 跳到快捷配置标签页
      });
      showToast(
        context,
        zh ? '已导入为快捷配置: $baseName' : 'Imported as quick config: $baseName',
        type: ToastType.success,
      );
      return;
    }

    final graph = result.graph;
    if (graph == null) {
      if (mounted) {
        showToast(
          context,
          zh ? '该文件不是节点编辑器配置' : 'Not a node editor config',
          type: ToastType.warning,
        );
      }
      return;
    }
    final entry = _ConfigEntry(
      id: _uuid.v4(),
      name: baseName,
      graph: graph,
      description: result.description,
      format: result.isNewFormat ? (result.formatVersion >= 3 ? 'v3' : 'v2') : 'legacy',
    );
    if (!await _persistNewEntry(entry, zh) || !mounted) return;
    if (mounted) {
      showToast(
        context,
        zh ? '已导入: $baseName' : 'Imported: $baseName',
        type: ToastType.success,
      );
    }
  }

  /// 强制导入确认后对同一文件重试（免得让用户再选一次文件）
  Future<void> _importFppxPath(String path, {bool force = false}) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final state = context.read<AppState>();
    final result = await importFppxWithPassword(
      context,
      FppxService(state.backend),
      path,
      force: force,
      zh: zh,
    );
    if (!mounted) return;
    if (result == null) return;
    if (_rejectReadOnlyImport(result, zh)) return;
    if (!result.success) {
      _showImportErrors(
        zh ? '导入失败' : 'Import Failed',
        result.errors.isEmpty ? [result.error ?? ''] : result.errors,
      );
      return;
    }
    final graph = result.graph;
    if (graph == null) {
      if (mounted) {
        showToast(
          context,
          zh ? '配置解析失败' : 'Config parse failed',
          type: ToastType.warning,
        );
      }
      return;
    }
    final baseName = path
        .split(Platform.pathSeparator)
        .last
        .replaceAll(RegExp(r'\.[^.]+$'), '');
    final entry = _ConfigEntry(
      id: _uuid.v4(),
      name: baseName,
      graph: graph,
      description: result.description,
      format: result.isNewFormat ? (result.formatVersion >= 3 ? 'v3' : 'v2') : 'legacy',
    );
    if (!await _persistNewEntry(entry, zh) || !mounted) return;
    showToast(
      context,
      zh ? '已导入: $baseName' : 'Imported: $baseName',
      type: ToastType.success,
    );
  }

  bool _rejectUnsupportedQuickItems(FppxImportResult result, bool zh) {
    final issue = result.quickImportIssue;
    if (issue == null) return false;
    _showImportErrors(zh ? '无法安全导入快捷配置' : 'Cannot safely import quick configuration', [
      zh ? '含未支持的快捷项或字段，未写入配置库。原文件已保留。' :
          'Unsupported quick items or fields were not saved. The original file was kept.',
      issue,
    ]);
    return true;
  }

  bool _rejectReadOnlyImport(FppxImportResult result, bool zh) {
    if (!result.isReadOnlyDocument) return false;
    _showImportErrors(zh ? '只读配置' : 'Read-only configuration', [
      zh ? '含未支持的扩展，仅可读取，无法安全重新保存。原文件已保留。' :
          'Unsupported extensions make this file read-only; it cannot be safely resaved. The original file was kept.',
      if (result.formatExtensions.isNotEmpty) jsonEncode(result.formatExtensions),
    ]);
    return true;
  }

  void _showImportErrors(String title, List<String> errors) {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final scheme = Theme.of(context).colorScheme;
    showDialog(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) {
        return AppAlertDialog(
          title: Row(
            children: [
              AppIcon(Icons.error_outline, size: 20, color: scheme.error),
              const SizedBox(width: 8),
              Text(title, style: TextStyle(color: scheme.onSurface)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in errors)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '• $e',
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '知道了' : 'OK'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openEditor(_ConfigEntry entry) async {
    if (!entry.isEditable) {
      final conversion = await Navigator.of(context)
          .push<LegacyPipelineConversionResult>(
            smoothRoute<LegacyPipelineConversionResult>(
              LegacyPipelinePreviewPage(
                graph: entry.graph,
                name: entry.name,
                description: entry.description,
              ),
            ),
          );
      if (conversion?.convert == true && mounted) {
        await _convertEntry(entry, keepOriginal: conversion!.keepOriginal);
      }
      return;
    }
    _openV2Editor(entry);
  }

  Future<void> _convertEntry(
    _ConfigEntry source, {
    required bool keepOriginal,
  }) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final copy = _ConfigEntry(
      id: _uuid.v4(),
      name: '${source.name} ${zh ? '(新版副本)' : '(new format copy)'}',
      graph: source.graph.deepCopy(),
      description: source.description,
      format: 'v3',
    );
    copy._storedJson = source.toJson();
    if (!await _persistNewEntry(copy, zh) || !mounted) return;
    if (!keepOriginal) await _removeConvertedLegacyEntry(source, copy, zh);
    if (mounted) _openV2Editor(copy);
  }

  Future<bool> _removeConvertedLegacyEntry(
    _ConfigEntry source,
    _ConfigEntry copy,
    bool zh,
  ) async {
    if (source.isEditable ||
        !_configs.any((entry) => entry.id == source.id)) {
      return true;
    }
    final remaining = _configs.where((entry) => entry.id != source.id).toList();
    try {
      await _commitLibrary(remaining);
      if (!mounted) return false;
      return true;
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          zh
              ? '新版副本已保存，旧版条目未删除'
              : 'New-format copy saved; the legacy entry was kept.',
          type: ToastType.warning,
        );
      }
      return false;
    }
  }

  void _openV2Editor(_ConfigEntry entry) {
    final dummyVideo = VideoFile(
      id: 'config_${entry.id}',
      filename: entry.name,
    );
    Navigator.of(context).push(
      smoothRoute(
        PipelineEditorPage(
          video: dummyVideo.copyWith(pipelineGraph: entry.graph.deepCopy()),
          documentId: entry.documentId,
          onSave: (graph) async {
            final updated = _ConfigEntry.fromJson(entry.toJson())
              ..graph = graph.deepCopy()
              ..format = 'v3'
              ..updatedAt = DateTime.now();
            updated._storedJson?['graph'] = updated.graph.toJson();
            await _commitLibrary(_replacing(updated));
            entry = updated;
          },
        ),
      ),
    );
  }

  Future<void> _renameEntry(_ConfigEntry entry) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final scheme = Theme.of(context).colorScheme;
    var name = entry.name;
    final result = await showDialog<String>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => AppAlertDialog(
        title: Text(
          zh ? '重命名' : 'Rename',
          style: TextStyle(color: scheme.onSurface),
        ),
        content: TextFormField(
          initialValue: name,
          onChanged: (value) => name = value,
          autofocus: true,
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          style: TextStyle(fontSize: 14, color: scheme.onSurface),
          onFieldSubmitted: (value) => Navigator.pop(ctx, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, name),
            child: Text(zh ? '确认' : 'Confirm'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    await _doRename(entry, result, zh);
  }

  Future<void> _doRename(_ConfigEntry entry, String rawName, bool zh) async {
    final name = rawName.trim();
    if (name.isEmpty || name == entry.name) return;
    final updated = _ConfigEntry.fromJson(entry.toJson())
      ..name = name
      ..updatedAt = DateTime.now();
    updated._storedJson?['name'] = updated.name;
    updated._storedJson?['updated_at'] = updated.updatedAt.toIso8601String();
    try { await _commitLibrary(_replacing(updated)); }
    catch (error) { if (mounted) _showPersistenceError(error); }
  }

  Future<void> _duplicateEntry(_ConfigEntry entry) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final copy = _ConfigEntry(
      id: _uuid.v4(),
      name: '${entry.name} ${zh ? '(副本)' : '(copy)'}',
      graph: entry.isEditable ? entry.graph.copy() : entry.graph.deepCopy(),
      description: entry.description,
      format: entry.format,
    );
    copy._storedJson = entry.toJson()
      ..['id'] = copy.id
      ..['name'] = copy.name
      ..['updated_at'] = copy.updatedAt.toIso8601String();
    if (copy.isEditable) copy._storedJson?['graph'] = copy.graph.toJson();
    if (!await _persistNewEntry(copy, zh) || !mounted) return;
    showToast(context, zh ? '已复制' : 'Duplicated', type: ToastType.success);
  }

  Future<void> _exportEntry(_ConfigEntry entry) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final newFormat = entry.isEditable;
    final opts = await _askExportOptions(
      zh: zh,
      title: zh ? '导出配置' : 'Export Config',
      initialDescription: entry.description,
      allowEncryption: newFormat,
      readOnlyDescription: !newFormat,
    );
    if (opts == null || !mounted) return;

    if (newFormat && entry.description != opts.description) {
      final updated = _ConfigEntry.fromJson(entry.toJson())..description = opts.description;
      try { await _commitLibrary(_replacing(updated)); }
      catch (error) { if (mounted) _showPersistenceError(error); return; }
      entry = updated;
    }
    if (!mounted) return;

    // 写盘由 C++ 端完成（写前完整校验，失败不落盘）。
    // v13 起 saveFile 的 bytes 是必填参数且返回 Uri（不再返回可写路径），
    // 因此桌面端与移动端统一成一条流程：C++ 先写到临时文件 → 读回字节 →
    // 交给 saveFile 落盘。（移动端 SAF 本来就只接受字节流，桌面端因此也照此走。）
    final state = context.read<AppState>();
    String? result;
    Directory? tmpDirectory;
    try {
      tmpDirectory = await _tempExportDirectory();
      final tmpPath = '${tmpDirectory.path}${Platform.pathSeparator}document.fppx';
      final exportRes = await FppxService(state.backend).exportGraph(
        entry.graph,
        tmpPath,
        description: entry.description,
        newFormat: newFormat,
        encrypted: opts.encrypted,
        password: opts.password,
        encryptAlgo: opts.algo,
      );
      if (!mounted) return;
      if (!exportRes.success) {
        _showImportErrors(
          zh ? '无法导出' : 'Cannot Export',
          exportRes.errors.isEmpty ? [exportRes.error ?? ''] : exportRes.errors,
        );
        return;
      }
      final saved = await FilePicker.saveFile(
        dialogTitle: zh ? '保存配置' : 'Save Config',
        fileName: '${entry.name}.fppx',
        mimeType: 'application/octet-stream',
        bytes: await File(tmpPath).readAsBytes(),
      );
      if (saved == null) return; // 用户取消
      result = saved.scheme == 'file' ? saved.toFilePath() : saved.toString();
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          zh ? '导出失败: $e' : 'Export failed: $e',
          type: ToastType.error,
        );
      }
      return;
    } finally {
      if (tmpDirectory != null) {
        try {
          await tmpDirectory.delete(recursive: true);
        } catch (_) {}
      }
    }
    if (mounted) {
      showToast(
        context,
        zh ? '已导出: $result' : 'Exported: $result',
        type: ToastType.success,
      );
    }
  }

  /// 导出选项：介绍、是否加密、口令、算法。
  ///
  /// 加密只在 v2 格式可用；旧版 v1 结构上没有加密字段。口令必须二次确认，
  /// 打错一个字符文件就永久打不开。
  Future<_ExportOptions?> _askExportOptions({
    required bool zh,
    required String title,
    required String initialDescription,
    required bool allowEncryption,
    bool quickFormats = false,
    bool readOnlyDescription = false,
  }) async {
    final scheme = Theme.of(context).colorScheme;
    var description = initialDescription;
    var password = '';
    var confirmPassword = '';
    var encrypt = false;
    var jsonFormat = quickFormats;
    var algo = FppxService.algoAes256Cbc;
    String? err;

    return showDialog<_ExportOptions>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final width = MediaQuery.sizeOf(ctx).width;
          return AppAlertDialog(
            title: Row(
              children: [
                AppIcon(
                  Icons.file_upload_outlined,
                  size: 20,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Text(title, style: TextStyle(color: scheme.onSurface)),
              ],
            ),
            content: SizedBox(
              width: width < 480 ? width - 64 : 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (quickFormats) ...[
                      OptionMenuBar<bool>(
                        value: jsonFormat,
                        label: zh ? '文件格式' : 'File format',
                        items: const [
                          OptionItem(true, 'JSON (.json)'),
                          OptionItem(false, 'FPPX (.fppx)'),
                        ],
                        onChanged: (value) =>
                            setDialogState(() => jsonFormat = value),
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      initialValue: description,
                      onChanged: (value) => description = value,
                      readOnly: readOnlyDescription,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: zh ? '介绍（可选）' : 'Description',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (!allowEncryption)
                      Text(
                        zh
                            ? '旧版按原格式导出。转换为新版副本后可编辑或加密。'
                            : 'Export keeps the legacy format. Convert a new-format copy to edit or encrypt.',
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: encrypt,
                        title: Text(
                          zh ? '加密导出（AES）' : 'Encrypt export (AES)',
                          style: const TextStyle(fontSize: 13),
                        ),
                        subtitle: Text(
                          zh
                              ? 'V3 加密整个文档（含介绍和元数据）'
                              : 'V3 encrypts the whole document, including description and metadata',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        onChanged: (v) => setDialogState(() {
                          encrypt = v;
                          err = null;
                        }),
                      ),
                      if (encrypt) ...[
                        TextFormField(
                          initialValue: password,
                          onChanged: (value) => password = value,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: zh ? '口令' : 'Password',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          initialValue: confirmPassword,
                          onChanged: (value) => confirmPassword = value,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: zh ? '再次输入口令' : 'Confirm password',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // 统一下拉样式：OptionMenuBar（圆角 14 浮层 + 200ms 缩放展开）。
                        // 原来的 InputDecoration.labelText 由 OptionMenuBar.label 承接。
                        OptionMenuBar<int>(
                          value: algo,
                          label: zh ? '加密算法' : 'Cipher',
                          items: [
                            OptionItem(
                              FppxService.algoAes256Cbc,
                              zh ? 'AES-256（推荐）' : 'AES-256 (recommended)',
                            ),
                            const OptionItem(
                              FppxService.algoAes128Cbc,
                              'AES-128',
                            ),
                          ],
                          onChanged: (v) => setDialogState(() => algo = v),
                        ),
                      ],
                    ],
                    if (err != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        err!,
                        style: TextStyle(fontSize: 11, color: scheme.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (allowEncryption && encrypt) {
                    if (password.isEmpty) {
                      setDialogState(
                        () => err = zh ? '口令不能为空' : 'Password cannot be empty',
                      );
                      return;
                    }
                    if (password != confirmPassword) {
                      setDialogState(
                        () =>
                            err = zh ? '两次输入的口令不一致' : 'Passwords do not match',
                      );
                      return;
                    }
                  }
                  Navigator.pop(
                    ctx,
                    _ExportOptions(
                      description: description,
                      encrypted: allowEncryption && encrypt,
                      password: allowEncryption && encrypt ? password : '',
                      algo: algo,
                      jsonFormat: jsonFormat,
                    ),
                  );
                },
                child: Text(zh ? '导出' : 'Export'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 移动端导出用的临时文件路径（应用缓存目录，C++ 可直接写）
  Future<Directory> _tempExportDirectory() async {
    final dir = await getTemporaryDirectory();
    return dir.createTemp('fppx_export_');
  }

  /// JSON 保留完整编辑配置；FPPX 使用带媒体类型、可快速编辑的串行图。
  Future<void> _exportQuickConfig(QuickConfig cfg) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final opts = await _askExportOptions(
      zh: zh,
      title: zh ? '导出快捷配置' : 'Export Quick Config',
      initialDescription: cfg.description,
      allowEncryption: true,
      quickFormats: true,
    );
    if (opts == null || !mounted) return;
    cfg = cfg.deepCopy()..description = opts.description;
    if (opts.jsonFormat) {
      await _exportQuickConfigJson(cfg, opts, zh: zh);
      return;
    }
    final state = context.read<AppState>();
    String? result;
    Directory? tmpDirectory;
    try {
      // 同 _exportConfig：v13 的 saveFile 必填 bytes 且返回 Uri，
      // 桌面/移动统一为「先写临时文件 → 读回字节 → saveFile 落盘」。
      tmpDirectory = await _tempExportDirectory();
      final tmpPath = '${tmpDirectory.path}${Platform.pathSeparator}document.fppx';
      final service = FppxService(state.backend);
      // Legacy quick_items omit file_type (e.g. audio bitrate-only presets are
      // inferred as video on import). Preserve source media and the executable
      // sequence as a serial graph that can reopen in the quick editor.
      final exportRes = await service.exportGraph(
        buildApplicableQuickConfigGraph(cfg, isZh: zh),
        tmpPath,
        description: cfg.description,
        newFormat: true,
        encrypted: opts.encrypted,
        password: opts.password,
        encryptAlgo: opts.algo,
      );
      if (!mounted) return;
      if (!exportRes.success) {
        _showImportErrors(
          zh ? '无法导出' : 'Cannot Export',
          exportRes.errors.isEmpty ? [exportRes.error ?? ''] : exportRes.errors,
        );
        return;
      }
      final saved = await FilePicker.saveFile(
        dialogTitle: zh ? '保存配置' : 'Save Config',
        fileName: '${cfg.name}.fppx',
        mimeType: 'application/octet-stream',
        bytes: await File(tmpPath).readAsBytes(),
      );
      if (saved == null) return; // 用户取消
      result = saved.scheme == 'file' ? saved.toFilePath() : saved.toString();
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          zh ? '导出失败: $e' : 'Export failed: $e',
          type: ToastType.error,
        );
      }
      return;
    } finally {
      if (tmpDirectory != null) {
        try {
          await tmpDirectory.delete(recursive: true);
        } catch (_) {}
      }
    }
    if (mounted) {
      showToast(
        context,
        zh ? '已导出: $result' : 'Exported: $result',
        type: ToastType.success,
      );
    }
  }

  Future<void> _deleteEntry(int index) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final entry = _configs[index];
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) {
        final colors = Theme.of(ctx).colorScheme;
        return AppAlertDialog(
          scrollable: true,
          icon: AppIcon(Icons.delete_outline, color: colors.error),
          title: Text(zh ? '确认删除' : 'Confirm Delete'),
          content: Text(
            zh ? '确定要删除「${entry.name}」吗？' : 'Delete "${entry.name}"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '删除' : 'Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    try {
      await _commitLibrary(_configs.where((item) => item.id != entry.id).toList());
    } catch (error) { if (mounted) _showPersistenceError(error); }
  }

  // ── 快捷配置 (Quick Config) ──

  void _openQuickEditor(QuickConfig cfg) {
    showDialog(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      barrierDismissible: false,
      builder: (_) => QuickConfigPage(
        config: cfg,
        onSave: (updated) async {
          updated.updatedAt = DateTime.now();
          await QuickConfigStorage.save(updated);
          if (!mounted) return;
          setState(() {
            final i = _quickConfigs.indexWhere((c) => c.id == updated.id);
            if (i >= 0) {
              _quickConfigs[i] = updated;
            } else {
              _quickConfigs.insert(0, updated);
            }
          });
        },
      ),
    );
  }

  Future<void> _deleteQuickConfig(QuickConfig cfg) async {
    final zh = AppStrings.of(context.read<AppState>().config.language).isZh;
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) {
        final colors = Theme.of(ctx).colorScheme;
        return AppAlertDialog(
          scrollable: true,
          icon: AppIcon(Icons.delete_outline, color: colors.error),
          title: Text(zh ? '确认删除' : 'Confirm Delete'),
          content: Text(zh ? '确定要删除「${cfg.name}」吗？' : 'Delete "${cfg.name}"?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '删除' : 'Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;
    try {
      await QuickConfigStorage.delete(cfg.id);
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          zh ? '快捷配置删除失败，请重试' : 'Could not delete quick config. Please retry.',
          type: ToastType.error,
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => _quickConfigs.removeWhere((c) => c.id == cfg.id));
    showToast(
      context,
      zh ? '已删除快捷配置' : 'Quick config deleted',
      type: ToastType.success,
    );
  }

  Widget _buildEmptyState(ColorScheme scheme, bool zh) {
    return Padding(
      padding: const EdgeInsets.only(top: 48, bottom: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              Icons.folder_open_outlined,
              size: 48,
              color: scheme.outline.withAlpha(80),
            ),
            const SizedBox(height: 12),
            Text(
              zh ? '还没有配置' : 'No configs yet',
              style: TextStyle(color: scheme.outline, fontSize: 14),
            ),
            const SizedBox(height: 6),
            Text(
              zh
                  ? '点击「新建」创建节点编辑器配置模板'
                  : 'Click "New" to create a node editor config',
              style: TextStyle(
                color: scheme.outline.withAlpha(120),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 6),
            // 原先这里有一颗裸 `OutlinedButton.icon`（Material 描边按钮），与整页的
            // 玻璃药丸 + 纯文字指路风格明显割裂（用户反馈「配置库的导入 ffpx 按钮比较
            // 与其他 UI 割裂」）。导入入口本就是顶栏那颗玻璃药丸，这里改成与
            // _buildQuickEmptyState 完全同款的文案指路，不再单开一个异类按钮。
            Text(
              zh
                  ? '或点上栏「⬇」导入 .fppx / .json 文件'
                  : 'Or use ⬇ in the top bar to import .fppx / .json',
              style: TextStyle(
                color: scheme.outline.withAlpha(120),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _newConfig,
              icon: const AppIcon(Icons.add, size: 18),
              label: Text(zh ? '新建配置' : 'New Config'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickEmptyState(ColorScheme scheme, bool zh) {
    return Padding(
      padding: const EdgeInsets.only(top: 48, bottom: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              Icons.bolt_outlined,
              size: 48,
              color: scheme.outline.withAlpha(80),
            ),
            const SizedBox(height: 12),
            Text(
              zh ? '还没有快捷配置' : 'No quick configs yet',
              style: TextStyle(color: scheme.outline, fontSize: 14),
            ),
            const SizedBox(height: 6),
            Text(
              zh
                  ? '在项目中选择文件，点击编辑即可配置串行处理流程'
                  : 'Select a project file and edit its serial workflow',
              style: TextStyle(
                color: scheme.outline.withAlpha(120),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickConfigCard(QuickConfig cfg, ColorScheme scheme, bool zh) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      // 左侧图标/文字与右侧操作按钮显式居中对齐（Row 默认即 center，写明意图）：
      // 配合标题的「单行省略」，大字号下文字不会换成两行把图标与按钮顶偏。
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: AppIcon(
              _quickTypeIcon(cfg.fileType),
              size: 20,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 名称单行省略：字号调大时不再折成两行，卡片高度与图标中心线保持稳定
                Text(
                  cfg.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                // 元信息行：Row 内文本不换行，只能溢出（debug 下黄黑条纹）。
                // 用 FittedBox 等比缩小而不是省略，三段信息在任何字号下都完整可见。
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      AppIcon(
                        _quickTypeIcon(cfg.fileType),
                        size: 11,
                        color: scheme.outline.withAlpha(100),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        cfg.fileType.label(zh),
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${cfg.nodes?.length ?? cfg.items.length} ${zh ? '项' : 'items'}',
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: AppIcon(Icons.edit_outlined, size: 18, color: scheme.outline),
            tooltip: zh ? '编辑' : 'Edit',
            onPressed: () => _openQuickEditor(cfg),
          ),
          IconButton(
            icon: AppIcon(
              Icons.file_upload_outlined,
              size: 18,
              color: scheme.outline,
            ),
            tooltip: zh
                ? '导出快捷配置 (JSON / FPPX)'
                : 'Export quick config (JSON / FPPX)',
            onPressed: () => _exportQuickConfig(cfg),
          ),
          IconButton(
            icon: AppIcon(
              Icons.delete_outline,
              size: 18,
              color: scheme.outline,
            ),
            tooltip: zh ? '删除' : 'Delete',
            onPressed: () => _deleteQuickConfig(cfg),
          ),
        ],
      ),
    );

    // 卡片样式由「主题→样式→卡片样式」（AppConfig.cardStyle）接管
    return Selector<AppState, String>(
      selector: (_, state) => state.config.cardStyle,
      child: content,
      builder: (_, cardStyle, child) => AppCard(
        style: cardStyle,
        radius: 16,
        margin: const EdgeInsets.only(bottom: 8),
        child: child!,
      ),
    );
  }

  IconData _quickTypeIcon(QuickFileType type) => switch (type) {
    QuickFileType.video => Icons.videocam_outlined,
    QuickFileType.image => Icons.image_outlined,
    QuickFileType.audio => Icons.audiotrack_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 只订阅语言字段：进度心跳/日志等无关通知不再重建本页
    final zh = AppStrings.of(
      context.select<AppState, String>((s) => s.config.language),
    ).isZh;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // 标签页内容：顶部标签切换「节点编辑器 / 快捷配置」，
          // 不再用上下两块区域堆叠（原方案）—— 二者用标签区分。
          isMobilePlatform
              ? Padding(
                  padding: EdgeInsets.only(
                    top: MobileUi.pageTopPadding(context),
                  ),
                  child: !_loaded
                      ? const Center(child: AppCircularProgressIndicator())
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final placement = MobileNavPlacementScope.of(
                              context,
                            );
                            final handSide = context.select<AppState, String>(
                              (state) => state.config.mobileBottomActionSide,
                            );
                            final leftHanded = handSide == 'left';
                            // 宽度不再按屏幕 1/3 拉伸（宽屏上会拉成细长条）：
                            // 两个选项各 76，总宽固定 152。
                            final selectorWidth =
                                (constraints.maxWidth -
                                        2 *
                                            kAppLiquidTabBarStyle
                                                .horizontalMargin)
                                    .clamp(0.0, 152.0);
                            // Reserve the same geometry that AppLiquidTabBar
                            // actually paints. This follows the active text scaler,
                            // including the top droplet room and configured gap.
                            final selectorHeight = AppLiquidTabBar.heightOf(
                              context,
                              _kCompactMobileTabStyle,
                            );
                            final safeBottom = MediaQuery.paddingOf(
                              context,
                            ).bottom;
                            final selectorBottom =
                                placement == MobileNavPlacement.bottom
                                // Keep a small breathing room after the main
                                // navigation, whose height also grows with text.
                                ? AppLiquidTabBar.clearanceOf(
                                        context,
                                        kAppLiquidTabBarStyle,
                                      ) +
                                      4
                                // Side navigation does not cover the selector,
                                // but the gesture area still needs clearance.
                                : 12.0 + safeBottom;
                            final listPadding = MobileUi.mainListPadding(
                              context: context,
                              placement: placement,
                            );

                            return Stack(
                              children: [
                                Positioned.fill(
                                  child: ListView(
                                    addRepaintBoundaries: false,
                                    padding: listPadding.copyWith(
                                      bottom:
                                          selectorBottom + selectorHeight + 12,
                                    ),
                                    children: _buildTabContent(scheme, zh),
                                  ),
                                ),
                                Positioned(
                                  left: leftHanded
                                      ? kAppLiquidTabBarStyle.horizontalMargin
                                      : null,
                                  right: leftHanded
                                      ? null
                                      : kAppLiquidTabBarStyle.horizontalMargin,
                                  bottom: selectorBottom,
                                  width: selectorWidth,
                                  height: selectorHeight,
                                  // 安全区已在 selectorBottom 里算过一次；组件内部
                                  // 还会按 MediaQuery.padding.bottom 再预留一次，
                                  // 这里必须把它清零，否则盒子里再被吃掉一份高度。
                                  child: MediaQuery.removePadding(
                                    context: context,
                                    removeBottom: true,
                                    child: _buildMobileTabSelector(context, zh),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                )
              // 与项目页共用内容区宽度及字号断点。
              : AppTopBarLayout(
                  builder: (context, compact) {
                    return Column(
                      children: [
                        if (compact)
                          _buildCompactDesktopTopBar(scheme, zh)
                        else
                          GlassTopBar(
                            // 顶栏高度固定 56：标题必须单行省略，否则大字号下换行会顶出栏外
                            title: Text(
                              zh ? '配置库' : 'Config Library',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            actions: _buildTopActions(scheme, zh),
                          ),
                        _buildTabSelector(scheme, zh, compact: compact),
                        Expanded(
                          child: !_loaded
                              ? const Center(
                                  child: AppCircularProgressIndicator(),
                                )
                              : ListView(
                                  // 开窗卡所在列表必须关（见 app_card 的
                                  // _WallpaperWindowPainter）
                                  addRepaintBoundaries: false,
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    8,
                                    16,
                                    16,
                                  ),
                                  children: _buildTabContent(scheme, zh),
                                ),
                        ),
                      ],
                    );
                  },
                ),
          // 移动端顶栏浮层（不影响滚动）
          if (isMobilePlatform)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _buildMobileTopBar(scheme, zh),
            ),
        ],
      ),
    );
  }

  /// 窄窗口（桌面端 compact）顶栏：与项目页同一套结构 ——
  /// 第一行 [MobilePillTopBar]（左标题药丸 + 右操作药丸），
  /// 第二行 [Wrap] 放换行文字按钮，窗口继续变窄时按钮自动换行/横向滚动，
  /// 不再是「一排图标硬挤」或「标题被挤成省略号」。
  Widget _buildCompactDesktopTopBar(ColorScheme scheme, bool zh) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobilePillTopBar(
          title: Text(zh ? '配置库' : 'Config Library'),
          // 桌面端紧凑态没有搜索层，操作只有这三颗固定的高频入口；
          // 窄桌面窗口允许收纳多余动作，避免标题与三颗按钮互相挤压。
          actions: _buildTopActions(scheme, zh),
          collapseActions: true,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: _buildCompactDesktopActions(scheme, zh),
          ),
        ),
      ],
    );
  }

  /// 紧凑态第二行的文字按钮：导入 / 新建节点配置。
  /// 与项目页 `_buildMobileActions` 同一套 TextButton 规格（高 48、水平 12），
  /// 主 CTA 复用项目页「添加文件」那颗玻璃主按钮的外观。
  List<Widget> _buildCompactDesktopActions(ColorScheme scheme, bool zh) {
    final secondaryStyle = TextButton.styleFrom(
      foregroundColor: scheme.onSurface,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    );
    return [
      _compactPrimaryButton(
        key: const ValueKey('configs_new_config'),
        icon: Icons.add,
        label: zh ? '新建配置' : 'New Config',
        onTap: _newConfig,
      ),
      TextButton.icon(
        key: const ValueKey('configs_import_fppx'),
        onPressed: _importFppx,
        style: secondaryStyle,
        icon: const AppIcon(Icons.file_download_outlined, size: 20),
        label: Text(zh ? '导入配置' : 'Import Config'),
      ),
    ];
  }

  /// 主 CTA：玻璃面板 + 透明描边按钮（项目页「添加文件」的唯一实现风格）。
  /// 浮层样式跟随「顶部药丸样式」（pillStyle），与它所处的顶栏一致。
  Widget _compactPrimaryButton({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    const radius = 16.0;
    return Builder(
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        final pillStyle = context.select<AppState, String>(
          (s) => s.config.pillStyle,
        );
        return GlassPanel(
          radius: radius,
          style: pillStyle,
          child: OutlinedButton.icon(
            key: key,
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.onSurface,
              backgroundColor: Colors.transparent,
              side: BorderSide.none,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(radius)),
              ),
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            icon: AppIcon(icon, size: 20),
            label: Text(label, textAlign: TextAlign.center),
          ),
        );
      },
    );
  }

  /// 标签切换器：节点编辑器 / 快捷配置，各自带数量角标。
  /// 统一改用 [MobileSegmentedPills]（玻璃药丸外壳 + 主题色滑动指示器），
  /// 不再本页自绘 LayoutBuilder + Stack + AnimatedPositioned。
  Widget _buildTabSelector(
    ColorScheme scheme,
    bool zh, {
    bool compact = false,
  }) {
    return MobileSegmentedPills(
      tabs: [
        MobilePillTab(
          zh ? '节点编辑器' : 'Node Editor',
          icon: Icons.account_tree,
          badge: '${_configs.length}',
        ),
        MobilePillTab(
          zh ? '快捷配置' : 'Quick Config',
          icon: Icons.bolt,
          badge: '${_quickConfigs.length}',
        ),
      ],
      selectedIndex: _tabIndex,
      onSelected: (i) => setState(() => _tabIndex = i),
      // 紧凑态顶栏第二行已经是贴边的文字按钮（左右各 8），分段控件跟着收到 8：
      // 两条内容左边缘对齐，不会出现「按钮在 8、标签在 16」的错位。
      margin: EdgeInsets.fromLTRB(
        isMobilePlatform || compact ? 8 : 16,
        compact ? 8 : 12,
        isMobilePlatform || compact ? 8 : 16,
        6,
      ),
    );
  }

  /// 紧凑标签切换器贴近底部，并按左右手偏好靠边；仍复用主导航的液态玻璃栏。
  Widget _buildMobileTabSelector(BuildContext context, bool zh) {
    return AppLiquidTabBar(
      currentIndex: _tabIndex,
      onTap: (i) => setState(() => _tabIndex = i),
      style: _kCompactMobileTabStyle,
      items: [
        LiquidGlassTabItem(
          icon: const AppIcon(Icons.account_tree_outlined),
          label: zh ? '节点' : 'Nodes',
        ),
        LiquidGlassTabItem(
          icon: const AppIcon(Icons.bolt_outlined),
          label: zh ? '快捷' : 'Quick',
        ),
      ],
    );
  }

  /// 当前标签页的内容列表（节点编辑器配置 or 快捷配置）。
  List<Widget> _buildTabContent(ColorScheme scheme, bool zh) {
    if (_tabIndex == 1) {
      return [
        if (_quickConfigs.isEmpty)
          _buildQuickEmptyState(scheme, zh)
        else
          for (final q in _quickConfigs) _buildQuickConfigCard(q, scheme, zh),
      ];
    }
    if (_libraryError != null) {
      return [
        ListTile(
          key: const ValueKey('config-library-load-error'),
          leading: Icon(Icons.error_outline, color: scheme.error),
          title: Text(zh ? '配置库读取失败，修改已暂停' : 'Could not load the library; changes are paused'),
          subtitle: Text('$_libraryError'),
          trailing: TextButton(onPressed: _loadLibrary, child: Text(zh ? '重试' : 'Retry')),
        ),
      ];
    }
    final quarantined = context.read<AppState>().configService.quarantinedLibraryEntryCount;
    return [
      if (quarantined > 0) ListTile(
        leading: Icon(Icons.warning_amber, color: scheme.error),
        title: Text(zh ? '$quarantined 条损坏配置已隔离保留' : '$quarantined damaged entries were retained separately'),
      ),
      if (_librarySaving) ListTile(
        leading: const Icon(Icons.save_outlined),
        title: Text(zh ? '正在保存…' : 'Saving…'),
      ),
      if (_configs.isEmpty)
        _buildEmptyState(scheme, zh)
      else
        for (var i = 0; i < _configs.length; i++)
          _buildCard(_configs[i], i, scheme, zh),
    ];
  }

  /// 顶栏操作按钮（桌面端与移动端共用）。
  /// 全部用 MobileGlassPillAction（透明 InkWell 紧凑圆形按钮）替代 Material IconButton，
  /// 避免主题色 splash/focus 出现在液态玻璃药丸内；同时与项目页"+/导入/容器"
  /// 按钮完全一致的尺寸与风格。
  ///
  /// 桌面端不画主题色圆盘（[MobileGlassPillAction.showDisk] = false）：圆形底色
  /// 直径比药丸内边距更宽，套在玻璃顶栏里会顶到圆角边缘，动态主题色也会混进
  /// 中性玻璃面。用户要求「PC 端去掉外面那个带颜色的圆圈」，所以桌面端三颗
  /// 按钮统一只用中性前景色图标；移动端药丸顶栏本来就不画圆盘，行为不变。
  List<Widget> _buildTopActions(ColorScheme scheme, bool zh) {
    return [
      MobileGlassPillAction(
        icon: Icons.file_download_outlined,
        tooltip: zh ? '导入配置' : 'Import Config',
        color: scheme.onSurface,
        showDisk: false,
        onTap: _importFppx,
      ),
      // 分组（仅移动端药丸顶栏）：导入 | 新建节点配置。
      // 桌面端 GlassTopBar 共用这份列表，不插分隔符。
      if (isMobilePlatform) const MobileActionGroupBreak(),
      // 主 CTA「新建配置」：去掉圆盘后靠图标本身承担强调（主题色图标），
      // 与项目页"+"的层级一致，但不再出现一整颗实心圆。
      MobileGlassPillAction(
        icon: Icons.add,
        tooltip: zh ? '新建配置' : 'New Config',
        color: scheme.onSurface,
        showDisk: false,
        onTap: _newConfig,
      ),
    ];
  }

  /// 移动端顶栏：统一走 [MobilePillTopBar]（标题药丸 16/w600 + 操作药丸 +
  /// 安全区内边距全部由顶栏提供），不再本页拼 Row/Flexible/Align。
  Widget _buildMobileTopBar(ColorScheme scheme, bool zh) {
    return MobilePillTopBar(
      // 药丸高度固定（MobileUi.pillHeight）：标题单行省略；顶栏内部已用
      // DefaultTextStyle.maxLines 兜底，这里再显式声明一次意图，避免以后回归。
      title: Text(
        zh ? '配置库' : 'Config Library',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: _buildTopActions(scheme, zh),
      // 配置库右上角有两个固定操作（导入 .fppx / 新建节点配置），
      // 数量固定且都属于高频入口 —— 用户反馈「主界面配置库右上角的药丸不要折叠」，
      // 这里关掉「…」收纳，按钮直接 inline 展示（窄屏由 FittedBox 等比缩小兜底）。
      collapseActions: false,
    );
  }

  String _formatTime(DateTime dt, bool zh) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return zh ? '刚刚' : 'just now';
    if (diff.inHours < 1) {
      return zh ? '${diff.inMinutes} 分钟前' : '${diff.inMinutes}m ago';
    }
    if (diff.inDays < 1) {
      return zh ? '${diff.inHours} 小时前' : '${diff.inHours}h ago';
    }
    if (diff.inDays < 30) {
      return zh ? '${diff.inDays} 天前' : '${diff.inDays}d ago';
    }
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  Widget _buildCard(
    _ConfigEntry entry,
    int index,
    ColorScheme scheme,
    bool zh,
  ) {
    final nodeCount = entry.graph.nodes.length;
    final connCount = entry.graph.connections.length;

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      // 同快捷配置卡片：显式居中对齐 + 单行省略，避免大字号下标签折行把图标顶偏
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: AppIcon(
              Icons.account_tree,
              size: 20,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                // 同快捷配置卡片：FittedBox 等比缩小，节点数/连线数/时间在大字号下
                // 既不会换行也不会溢出卡片，三段信息都保留。
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      AppIcon(
                        Icons.circle,
                        size: 6,
                        color: scheme.outline.withAlpha(100),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$nodeCount ${zh ? '节点' : 'nodes'}',
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                      const SizedBox(width: 8),
                      AppIcon(
                        Icons.circle,
                        size: 6,
                        color: scheme.outline.withAlpha(100),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$connCount ${zh ? '连线' : 'links'}',
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        entry.isEditable
                            ? (zh ? '新版' : 'New format')
                            : (zh ? '旧版 · 只读' : 'Legacy · Read-only'),
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                      const SizedBox(width: 8),
                      AppIcon(
                        Icons.access_time,
                        size: 11,
                        color: scheme.outline.withAlpha(100),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        _formatTime(entry.updatedAt, zh),
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                    ],
                  ),
                ),
                if (entry.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    entry.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.outline.withAlpha(150),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // 统一为 ScaleMenuButton：与其它下拉菜单同一套浮层外观/缩放展开动画，
          // 危险项（删除）走 danger 的 error 色，不再有 PopupMenuDivider 的直角分隔线。
          ScaleMenuButton<String>(
            icon: Icons.more_vert,
            iconSize: 18,
            tooltip: zh ? '更多操作' : 'More',
            items: [
              OptionItem(
                'edit',
                entry.isEditable
                    ? (zh ? '编辑' : 'Edit')
                    : (zh ? '查看旧版' : 'View legacy'),
                icon: entry.isEditable
                    ? Icons.edit_outlined
                    : Icons.visibility_outlined,
              ),
              if (!entry.isEditable)
                OptionItem(
                  'convert',
                  zh ? '转换为新版副本' : 'Convert to new format copy',
                  icon: Icons.auto_awesome,
                ),
              OptionItem(
                'rename',
                zh ? '重命名' : 'Rename',
                icon: Icons.drive_file_rename_outline,
              ),
              OptionItem(
                'duplicate',
                zh ? '复制' : 'Duplicate',
                icon: Icons.copy_outlined,
              ),
              OptionItem(
                'export',
                zh ? '导出' : 'Export',
                icon: Icons.file_upload_outlined,
              ),
              OptionItem(
                'delete',
                zh ? '删除' : 'Delete',
                icon: Icons.delete_outline,
                danger: true,
              ),
            ],
            onSelected: (action) {
              switch (action) {
                case 'edit':
                  _openEditor(entry);
                case 'convert':
                  _openEditor(entry);
                case 'rename':
                  _renameEntry(entry);
                case 'duplicate':
                  _duplicateEntry(entry);
                case 'export':
                  _exportEntry(entry);
                case 'delete':
                  _deleteEntry(index);
              }
            },
          ),
        ],
      ),
    );

    // 卡片样式由「主题→样式→卡片样式」（AppConfig.cardStyle）接管
    return Selector<AppState, String>(
      selector: (_, state) => state.config.cardStyle,
      child: content,
      builder: (_, cardStyle, child) => AppCard(
        style: cardStyle,
        radius: 16,
        margin: const EdgeInsets.only(bottom: 8),
        onTap: () => _openEditor(entry),
        child: child!,
      ),
    );
  }
}

class _ExportOptions {
  const _ExportOptions({
    required this.description,
    required this.encrypted,
    required this.password,
    required this.algo,
    this.jsonFormat = false,
  });

  final String description;
  final bool encrypted;
  final String password;
  final int algo;
  final bool jsonFormat;
}
