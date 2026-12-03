import '../models/models.dart';
import 'backend_client.dart';
import 'diagnostic_trace.dart';
import 'graph_connection_policy.dart';

/// FPPX 配置文件的统一导入/导出入口。
///
/// 导入路由完全由 C++ 端完成（`fppx_import` action 按文件头判别新旧格式后分发），
/// Dart 不读配置文件的任何字节；导出时 Dart 只传目标路径与图 JSON，
/// 格式编解码、校验、写盘全部在 C++。
class FppxService {
  final BackendClient backend;
  FppxService(this.backend);

  // ── 导入结果 ──

  static const int modeNodeEditor = 0x01;
  static const int modeQuick = 0x02;

  // ── 加密算法族（与 C++ fppx2_format.h 的 FPPX2_ALGO_* 一一对应）──
  static const int algoAes128Cbc = 0x01; // AES-128-CBC + PKCS#7 + HMAC-SHA256
  static const int algoAes256Cbc = 0x02; // AES-256-CBC + PKCS#7 + HMAC-SHA256（默认）

  /// 导入 .fppx（新旧格式由 C++ 自动路由）。
  ///
  /// 当 [FppxImportResult.unknownTypeIds] 非空且 [FppxImportResult.graph] 为 null 时，
  /// 表示存在未知节点类型 ID 且用户尚未确认强制导入——GUI 应弹确认框后带
  /// force=true 重新调用。
  /// [password] 仅在文件已加密时需要。首次调用不传口令时，C++ 端若检测到
  /// 文件已加密会返回 [FppxImportResult.needPassword]=true（不是错误），
  /// GUI 据此弹出「输入口令」框，用户提交后带 [password] 重新调用本方法。
  /// 口令错误时 success=false 且 error 为统一文案，可保持对话框打开重试。
  Future<FppxImportResult> importFile(String path,
      {bool force = false, String password = ''}) async {
    final span = backend.diagnosticTrace?.begin(
      'fppx.import',
      details: {'forced': force},
    );
    try {
      final resp =
          await backend.fppxImport(path, force: force, password: password);
      final respData = resp['data'] as Map<String, dynamic>?;

      // 需要口令：不是错误，交由 GUI 弹框（规范 §6.9）
      if (resp['success'] != true && respData?['need_password'] == true) {
        return _finishImport(span, FppxImportResult(
          success: false,
          needPassword: true,
          encrypted: true,
          errors: _strList(respData?['errors']),
          warnings: _strList(respData?['warnings']),
        ));
      }

      if (resp['success'] != true) {
        final dataErrors = _strList(respData?['errors']);
        return _finishImport(span, FppxImportResult(
          success: false,
          error: (resp['error'] as String?) ?? dataErrors.firstOrNull ?? '导入失败',
          errors: dataErrors,
          warnings: _strList(respData?['warnings']),
        ));
      }

      final data = (resp['data'] as Map<String, dynamic>?) ?? const {};
      final graphJson = data['graph'];
      PipelineGraph? graph;
      if (graphJson is Map<String, dynamic>) {
        try {
          graph = PipelineGraph.fromJson(graphJson);
        } catch (_) {
          return _finishImport(
            span,
            const FppxImportResult(success: false, error: '节点图数据解析失败'),
            failureKind: 'graph_parse_failed',
          );
        }
      }
      final quickItems = (data['quick_items'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .toList() ??
          const <Map<String, dynamic>>[];

      // Native snapshots describe a file, not the currently enabled plugins.
      // Preserve portable graphs, but show restrictions from the live catalog.
      final warnings = List<String>.of(_strList(data['warnings']));
      if (graph != null) {
        final nodes = {for (final node in graph.nodes) node.id: node};
        for (final edge in graph.connections) {
          final from = nodes[edge.fromNodeId];
          final to = nodes[edge.toNodeId];
          if (from == null || to == null) continue;
          final restriction = GraphConnectionPolicy.restrictionError(from, to);
          if (restriction != null) {
            warnings.add('已保留导入配置，当前启用插件禁止连接：$restriction');
          }
        }
      }

      return _finishImport(span, FppxImportResult(
        success: true,
        isNewFormat: data['is_new_format'] == true,
        formatVersion: (data['format_version'] as num?)?.toInt() ??
            (data['is_new_format'] == true ? 2 : 1),
        readOnly: data['read_only'] == true,
        formatExtensions: data['format_extensions'] is Map<String, dynamic>
            ? PipelineNode.deepCopyMap(data['format_extensions'] as Map<String, dynamic>)
            : const {},
        mode: (data['mode'] as num?)?.toInt() ?? 0,
        description: (data['description'] as String?) ?? '',
        encrypted: data['encrypted'] == true,
        graph: graph,
        quickItems: quickItems,
        errors: _strList(data['errors']),
        warnings: warnings,
        unknownTypeIds: _strList(data['unknown_type_ids']),
        forced: data['forced'] == true,
      ));
    } catch (error) {
      _finishFailure(span, error);
      rethrow;
    }
  }

  // ── 导出 ──

  /// 导出节点图为 .fppx。[newFormat]=true 默认走 V3 全二进制，false 保持旧版。
  /// C++ 写盘前校验：V3 验证文档结构，V2/legacy 保持原有运行约束。
  ///
  /// [encrypted] 仅对 [newFormat]=true 有效；旧版会直接拒收（结构上无位置放）。
  /// V3 加密整个文档模块序列（含介绍与 manifest）；旧 V2 仅加密数据区。
  Future<FppxExportResult> exportGraph(
    PipelineGraph graph,
    String path, {
    required String description,
    required bool newFormat,
    bool encrypted = false,
    String password = '',
    int encryptAlgo = algoAes256Cbc,
    int formatVersion = 3,
  }) async {
    return _traceExport('fppx.export_graph', {
      'mode': modeNodeEditor,
      'newFormat': newFormat,
      'encrypted': newFormat && encrypted,
      'nodeCount': graph.nodes.length,
    }, () async {
      final graphJson = graph.toJson();
      if (graphJson.containsKey('_fppx3_read_only') && graphJson['_fppx3_read_only'] != false) {
        return const FppxExportResult(success: false,
          error: 'This document contains unsupported extensions and is read-only',
          errors: ['This document contains unsupported extensions and is read-only']);
      }
      final resp = newFormat
          ? await backend.fppx2Export(path,
              mode: modeNodeEditor,
              formatVersion: formatVersion,
              description: description,
              graph: graphJson,
              encrypted: encrypted,
              password: password,
              encryptAlgo: encryptAlgo)
          : await backend.fppxLegacyExport(
              path, graph: graphJson, description: description);

      return _toExportResult(resp, expectedFormatVersion: newFormat ? formatVersion : null);
    });
  }

  /// 导出快速模式参数项为新版 .fppx（0x02，逻辑块无节点 ID，只存命令参数）。
  Future<FppxExportResult> exportQuickItems(
    String path, {
    required String description,
    required List<Map<String, dynamic>> items,
    bool encrypted = false,
    String password = '',
    int encryptAlgo = algoAes256Cbc,
    int formatVersion = 3,
  }) async {
    return _traceExport('fppx.export_quick', {
      'mode': modeQuick,
      'newFormat': true,
      'encrypted': encrypted,
      'itemCount': items.length,
    }, () async {
      final resp = await backend.fppx2Export(path,
          mode: modeQuick,
          formatVersion: formatVersion,
          description: description,
          quickItems: items,
          encrypted: encrypted,
          password: password,
          encryptAlgo: encryptAlgo);
      return _toExportResult(resp, expectedFormatVersion: formatVersion);
    });
  }

  FppxImportResult _finishImport(
    DiagnosticSpan? span,
    FppxImportResult result, {
    String? failureKind,
  }) {
    if (span?.enabled != true || backend.diagnosticTrace == null) return result;
    span!.finish(success: result.success, details: {
      'mode': result.mode,
      'newFormat': result.isNewFormat,
      'encrypted': result.encrypted,
      'needPassword': result.needPassword,
      'forced': result.forced,
      'unknownCount': result.unknownTypeIds.length,
      'nodeCount': result.graph?.nodes.length ?? 0,
      'itemCount': result.quickItems.length,
      'warningCount': result.warnings.length,
      'errorCount': result.errors.length,
      if (failureKind != null)
        'failureKind': failureKind
      else if (result.needsPassword)
        'failureKind': 'password_required'
      else if (result.needsForceConfirm)
        'failureKind': 'unknown_nodes'
      else if (!result.success)
        'failureKind': result.errors.isEmpty ? 'backend_rejected' : 'validation_failed',
    });
    return result;
  }

  Future<FppxExportResult> _traceExport(
    String operation,
    Map<String, Object?> details,
    Future<FppxExportResult> Function() export,
  ) async {
    final span = backend.diagnosticTrace?.begin(operation, details: details);
    if (span == null) return export();
    try {
      final result = await export();
      if (backend.diagnosticTrace != null) {
        span.finish(success: result.success, details: {
          ...details,
          'warningCount': result.warnings.length,
          'errorCount': result.errors.length,
          if (!result.success)
            'failureKind': result.errors.isEmpty ? 'backend_rejected' : 'validation_failed',
        });
      }
      return result;
    } catch (error) {
      _finishFailure(span, error);
      rethrow;
    }
  }

  void _finishFailure(DiagnosticSpan? span, Object error) {
    if (backend.diagnosticTrace == null) return;
    span?.finish(success: false, details: {
      'failureKind': error is TypeError || error is FormatException
          ? 'malformed_response'
          : 'transport_failure',
    });
  }

  FppxExportResult _toExportResult(Map<String, dynamic> resp, {int? expectedFormatVersion}) {
    final data = (resp['data'] as Map<String, dynamic>?) ?? const {};
    if (resp['success'] == true && expectedFormatVersion == 3 && data['format_version'] != 3) {
      const error = '后端未确认 FPPX V3，请更新后端后重试 (Backend did not confirm V3).';
      return FppxExportResult(success: false, error: error, errors: const [error],
          warnings: _strList(data['warnings']));
    }
    return FppxExportResult(
      success: resp['success'] == true,
      error: (resp['error'] as String?) ?? _strList(data['errors']).firstOrNull,
      errors: _strList(data['errors']),
      warnings: _strList(data['warnings']),
    );
  }

  static List<String> _strList(dynamic v) =>
      (v as List?)?.whereType<String>().toList() ?? const <String>[];
}

/// [FppxService.importFile] 的返回。
class FppxImportResult {
  final bool success;
  final String? error;
  /// C++ 端检测到文件已加密且本次未提供口令：GUI 应弹口令框后带口令重调，
  /// 这不是错误（[error] 为空、[errors] 为空）。
  final bool needPassword;
  final bool isNewFormat;
  final int formatVersion;
  final bool readOnly;
  final Map<String, dynamic> formatExtensions;
  final int mode;
  final String description;
  final bool encrypted;
  final PipelineGraph? graph;
  final List<Map<String, dynamic>> quickItems;
  final List<String> errors;
  final List<String> warnings;
  final List<String> unknownTypeIds;
  final bool forced;

  const FppxImportResult({
    required this.success,
    this.error,
    this.needPassword = false,
    this.isNewFormat = false,
    this.formatVersion = 1,
    this.readOnly = false,
    this.formatExtensions = const {},
    this.mode = 0,
    this.description = '',
    this.encrypted = false,
    this.graph,
    this.quickItems = const [],
    this.errors = const [],
    this.warnings = const [],
    this.unknownTypeIds = const [],
    this.forced = false,
  });

  bool get isReadOnlyDocument => readOnly ||
      (graph?.extraFields.containsKey('_fppx3_read_only') == true &&
          graph!.extraFields['_fppx3_read_only'] != false);

  /// V3 quick documents may enter the typed quick editor only when every
  /// field and operation can be retained through its application/export path.
  String? get quickImportIssue {
    if (formatVersion < 3 || mode != FppxService.modeQuick) return null;
    const fields = {'key', 'params', 'enabled', 'title', 'title_zh', 'title_en'};
    const parameters = <String, Set<String>>{
      'compress': {'codec', 'preset', 'format', 'quality'},
      'bitrate': {'crf', 'bitrate'},
      'crop': {'w', 'h', 'x', 'y'},
      'rotate': {'angle'},
      'subtitle': {'subtitle_path', 'index'},
      'resize': {'w', 'h', 'fit'},
      'convert_format': {'format'},
      'filters': {'brightness', 'contrast', 'saturation'},
      'sample_rate': {'rate'},
      'watermark': {}, 'channels': {}, 'normalize': {},
    };
    final seen = <String>{};
    for (final item in quickItems) {
      final key = item['key'];
      if (key is! String || !parameters.containsKey(key)) return 'Unsupported quick item: $key';
      if (!seen.add(key)) return 'Repeated quick item cannot be represented safely: $key';
      final unknown = item.keys.where((field) => !fields.contains(field)).toList();
      if (unknown.isNotEmpty) return 'Unsupported quick fields in $key: ${unknown.join(', ')}';
      try { QuickConfigItem.fromJson(item); }
      catch (_) { return 'Invalid quick item fields: $key'; }
      final params = item['params'];
      if (params is Map) {
        final unknownParams = params.keys.where((field) => !parameters[key]!.contains(field)).toList();
        if (unknownParams.isNotEmpty) return 'Unsupported quick parameters in $key: ${unknownParams.join(', ')}';
      }
    }
    return null;
  }

  /// 是否需要弹"强制导入"确认框（存在未知节点类型且尚未确认）。
  bool get needsForceConfirm => success && graph == null && unknownTypeIds.isNotEmpty;

  /// 是否需要弹「输入口令」框（文件已加密，尚未提供口令）。
  bool get needsPassword => !success && needPassword;
}

/// [FppxService.exportGraph] / [FppxService.exportQuickItems] 的返回。
class FppxExportResult {
  final bool success;
  final String? error;
  final List<String> errors;
  final List<String> warnings;

  const FppxExportResult({
    required this.success,
    this.error,
    this.errors = const [],
    this.warnings = const [],
  });
}
