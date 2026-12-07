import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'graph_connection_policy.dart';
import 'graph_executor.dart';

/// A generated graph stays a proposal until the user approves it. Exact canvas
/// IDs bind existing nodes; local IDs bind new nodes and are always remapped.
/// Re-stage on approval so unrelated edits made while waiting are preserved.
class AiGraphProposal {
  AiGraphProposal._(this.graph, this.merge, this.appendOnly, this.existingIds);

  final Map<String, dynamic> graph;
  final bool merge;
  final bool appendOnly;
  final Set<String> existingIds;

  factory AiGraphProposal.parse({
    required Object? graph,
    required List<PipelineNode> nodes,
    required bool merge,
    bool appendOnly = false,
  }) {
    if (graph is! Map ||
        graph['nodes'] is! List ||
        graph['connections'] is! List) {
      throw const FormatException(
        'A graph needs nodes and connections arrays.',
      );
    }
    final payload = PipelineNode.deepCopyMap(Map<String, dynamic>.from(graph));
    final ids = nodes.map((node) => node.id).toSet();
    final bound = <String>{};
    for (final item in payload['nodes'] as List) {
      if (item is! Map) throw const FormatException('Invalid graph node.');
      final explicit = item['existing_id'];
      if (explicit != null &&
          (!merge || appendOnly || !ids.contains(explicit))) {
        throw FormatException('Existing node not found: $explicit');
      }
      if (merge && !appendOnly) {
        if (explicit is String) bound.add(explicit);
        if (ids.contains(item['id'])) bound.add(item['id'] as String);
      }
    }
    if (merge && !appendOnly) {
      for (final item in payload['connections'] as List) {
        if (item is! Map) {
          throw const FormatException('Invalid graph connection.');
        }
        for (final endpoint in [item['from'], item['to']]) {
          if (ids.contains(endpoint)) bound.add(endpoint as String);
        }
      }
    }
    return AiGraphProposal._(payload, merge, appendOnly, bound);
  }

  AiGraphEditBatch stage({
    required List<PipelineNode> nodes,
    required List<PipelineConnection> connections,
    String Function()? createId,
    bool Function(String action)? isActionEnabled,
  }) {
    final live = {for (final node in nodes) node.id: node};
    for (final id in existingIds) {
      if (!live.containsKey(id)) {
        throw FormatException(
          'Node no longer exists: $id. Request a new proposal.',
        );
      }
    }
    final operations = <Map<String, dynamic>>[];
    final ids = <String, String>{};
    final positions = <String, (Object?, Object?)>{};
    for (final raw in graph['nodes'] as List) {
      if (raw is! Map ||
          raw['id'] is! String ||
          (raw['id'] as String).isEmpty) {
        throw const FormatException('Graph IDs must be unique and non-empty.');
      }
      final localId = raw['id'] as String;
      if (ids.containsKey(localId)) {
        throw const FormatException('Graph IDs must be unique and non-empty.');
      }
      final targetId = raw['existing_id'] ?? localId;
      final target = merge && !appendOnly && existingIds.contains(targetId)
          ? live[targetId]
          : null;
      final typeName = raw['type'] ?? target?.type.name;
      final type = PipelineStepType.values.asNameMap()[typeName];
      if (type == null ||
          type == PipelineStepType.unknown ||
          type == PipelineStepType.plugin) {
        throw FormatException('Unknown or unsupported node type: $typeName');
      }
      final params = raw['params'] ?? <String, dynamic>{};
      if (params is! Map || params.keys.any((key) => key is! String)) {
        throw const FormatException('Node parameters must be a JSON object.');
      }
      if (target != null) {
        if (target.type != type ||
            (raw['gateType'] != null && raw['gateType'] != target.gateType)) {
          throw const FormatException(
            'An existing ID cannot change node type. Use a new node.',
          );
        }
        ids[localId] = target.id;
        if (params.isNotEmpty) {
          operations.add({
            'action': target.isGate ? 'set_gate_params' : 'modify_node',
            'arguments': [target.id, params],
          });
        }
      } else {
        final ref = 'generated${ids.length}';
        ids[localId] = r'$' + ref;
        operations.add({
          'action': raw['gateType'] == null ? 'add_node' : 'add_gate',
          'arguments': [
            raw['gateType'] ?? typeName,
            raw['x'],
            raw['y'],
            params,
          ],
          'ref': ref,
        });
      }
      positions[localId] = (raw['x'], raw['y']);
    }
    if (ids.isEmpty) {
      throw const FormatException('A generated graph needs at least one node.');
    }
    String endpoint(Object? raw) {
      final id = ids[raw];
      if (id != null) return id;
      if (raw is String && merge && !appendOnly && existingIds.contains(raw)) {
        return raw;
      }
      throw FormatException(
        'A generated edge references an unknown node: $raw',
      );
    }

    for (final raw in graph['connections'] as List) {
      if (raw is! Map) throw const FormatException('Invalid graph connection.');
      final from = endpoint(raw['from']);
      final to = endpoint(raw['to']);
      final kind = raw['kind'];
      if (merge &&
          connections.any(
            (edge) =>
                edge.fromNodeId == from &&
                edge.toNodeId == to &&
                (kind == null || edge.kind == kind),
          )) {
        continue;
      }
      operations.add({
        'action': 'connect_nodes',
        'arguments': [from, to, ?kind],
      });
    }
    final draft = operations.isEmpty
        ? AiGraphEditBatch._(
            nodes.map((node) => node.deepCopy()).toList(),
            connections.map((edge) => edge.deepCopy()).toList(),
            {},
            [],
          )
        : AiGraphEditBatch.prepare(
            nodes: merge ? nodes : [],
            connections: merge ? connections : [],
            operations: operations,
            createId: createId,
            isActionEnabled: isActionEnabled,
          );
    for (final entry in positions.entries) {
      var id = ids[entry.key]!;
      if (id.startsWith(r'$')) id = draft.references[id.substring(1)]!;
      final node = draft.nodes.firstWhere((node) => node.id == id);
      double coordinate(Object? value, double fallback) {
        if (value == null) return fallback;
        if (value is! num || !value.isFinite) {
          throw const FormatException('Coordinates must be finite numbers.');
        }
        return value.toDouble();
      }

      node.x = coordinate(entry.value.$1, node.x);
      node.y = coordinate(entry.value.$2, node.y);
    }
    return draft;
  }
}

/// A validated draft. The caller commits it once, after confirmation; failures
/// never mutate live nodes, nested parameters, connections or the undo stack.
class AiGraphEditBatch {
  AiGraphEditBatch._(
    this.nodes,
    this.connections,
    this.references,
    this.results,
  );

  final List<PipelineNode> nodes;
  final List<PipelineConnection> connections;
  final Map<String, String> references;
  final List<Map<String, dynamic>> results;
  List<String> validationErrors = const [];

  static const supportedActions = {
    'add_node',
    'add_gate',
    'modify_node',
    'set_gate_params',
    'rename_node',
    'delete_node',
    'connect_nodes',
    'disconnect_nodes',
  };
  static const maxOperations = 64;

  static AiGraphEditBatch prepare({
    required List<PipelineNode> nodes,
    required List<PipelineConnection> connections,
    required Object? operations,
    String Function()? createId,
    bool Function(String action)? isActionEnabled,
  }) {
    if (operations is! List ||
        operations.isEmpty ||
        operations.length > maxOperations) {
      throw const FormatException('Provide 1-$maxOperations graph operations.');
    }
    final draft = AiGraphEditBatch._(
      nodes.map((n) => n.deepCopy()).toList(),
      connections.map((c) => c.deepCopy()).toList(),
      {},
      [],
    );
    final nextId = createId ?? const Uuid().v4;
    String resolve(Object? raw) {
      if (raw is! String || raw.isEmpty) {
        throw const FormatException('A node/connection ID is required.');
      }
      if (!raw.startsWith(r'$')) return raw;
      final id = draft.references[raw.substring(1)];
      if (id == null) {
        throw FormatException('Unknown or forward reference: $raw');
      }
      return id;
    }

    PipelineNode node(Object? raw) {
      final id = resolve(raw);
      return draft.nodes.where((n) => n.id == id).firstOrNull ??
          (throw FormatException('Node not found: $id'));
    }

    Map<String, dynamic> params(Object? raw, {bool allowEmpty = false}) {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map ||
          (!allowEmpty && decoded.isEmpty) ||
          decoded.keys.any((key) => key is! String)) {
        throw FormatException(
          'Parameters must be ${allowEmpty ? 'a' : 'a non-empty'} JSON object.',
        );
      }
      return PipelineNode.deepCopyMap(Map<String, dynamic>.from(decoded));
    }

    double position(Object? raw, double fallback) {
      if (raw == null) return fallback;
      final value = raw is num ? raw.toDouble() : double.tryParse('$raw');
      if (value == null || !value.isFinite) {
        throw const FormatException('Coordinates must be finite numbers.');
      }
      return value;
    }

    for (var i = 0; i < operations.length; i++) {
      try {
        final operation = operations[i];
        if (operation is! Map) {
          throw const FormatException('Expected an operation object.');
        }
        final action = operation['action'];
        final args = operation['arguments'];
        if (!supportedActions.contains(action) || args is! List) {
          throw const FormatException(
            'Unsupported graph action or missing arguments array.',
          );
        }
        if (isActionEnabled != null && !isActionEnabled(action as String)) {
          throw FormatException('Action is disabled: $action');
        }
        final ref = operation['ref'];
        if (ref != null &&
            (ref is! String ||
                !RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(ref) ||
                draft.references.containsKey(ref) ||
                (action != 'add_node' && action != 'add_gate'))) {
          throw const FormatException(
            'ref must be a unique name on an add operation.',
          );
        }
        final result = <String, dynamic>{'operation': i, 'action': action};
        switch (action) {
          case 'add_node':
          case 'add_gate':
            if (args.isEmpty || args.length > 4) {
              throw const FormatException(
                'Add arguments: [type, x?, y?, params?].',
              );
            }
            final typeName = args[0];
            final type = PipelineStepType.values.asNameMap()[typeName];
            final gateName = switch (typeName) {
              'time_trigger' || 'timer' => 'timeTrigger',
              'const_1' || 'constant_1' || 'high' => 'const1',
              'const_0' || 'constant_0' || 'low' => 'const0',
              'exclusive_or' => 'xor',
              'exclusive_nor' => 'xnor',
              _ => typeName,
            };
            final gate = LogicGateType.values.asNameMap()[gateName];
            if (action == 'add_node' &&
                    (type == null ||
                        type == PipelineStepType.unknown ||
                        type == PipelineStepType.plugin) ||
                action == 'add_gate' && gate == null) {
              throw FormatException('Unknown or unsupported type: $typeName');
            }
            final added = PipelineNode(
              id: nextId(),
              type: action == 'add_gate' ? PipelineStepType.start : type!,
              gateType: action == 'add_gate' ? gate!.name : null,
              x: position(args.length > 1 ? args[1] : null, 2900 + i * 250.0),
              y: position(args.length > 2 ? args[2] : null, 3000),
              params: args.length > 3 ? params(args[3], allowEmpty: true) : {},
            );
            if (draft.nodes.any((n) => n.id == added.id)) {
              throw const FormatException('Generated node ID already exists.');
            }
            validateParams(added);
            draft.nodes.add(added);
            if (ref is String) draft.references[ref] = added.id;
            result['node_id'] = added.id;
          case 'modify_node':
          case 'set_gate_params':
          case 'rename_node':
            if (args.length != 2) {
              throw const FormatException('Expected [nodeId, value].');
            }
            final target = node(args[0]);
            if ((action == 'set_gate_params') != target.isGate &&
                action != 'rename_node') {
              throw const FormatException(
                'Use set_gate_params for gates and modify_node for media nodes.',
              );
            }
            if (action == 'rename_node') {
              if (args[1] is! String || (args[1] as String).trim().isEmpty) {
                throw const FormatException('A non-empty name is required.');
              }
              target.params['node_name'] = args[1];
            } else {
              target.params.addAll(params(args[1]));
            }
            validateParams(target);
            result['node_id'] = target.id;
          case 'delete_node':
            if (args.length != 1) {
              throw const FormatException('Expected [nodeId].');
            }
            final target = node(args[0]);
            draft.nodes.remove(target);
            draft.connections.removeWhere(
              (edge) =>
                  edge.fromNodeId == target.id || edge.toNodeId == target.id,
            );
            result['node_id'] = target.id;
          case 'connect_nodes':
            if (args.length < 2 || args.length > 3) {
              throw const FormatException(
                'Connect arguments: [from, to, optional data|control].',
              );
            }
            final from = node(args[0]);
            final to = node(args[1]);
            final kind = args.length == 3
                ? args[2]
                : (from.isGate || to.isGate ? 'control' : 'data');
            if (kind != 'data' && kind != 'control') {
              throw const FormatException('Unknown connection kind.');
            }
            final error = connectionError(
              draft.nodes,
              draft.connections,
              from.id,
              to.id,
              kind: kind as String,
            );
            if (error != null) throw FormatException(error);
            if (kind == 'data') adoptMediaTypes(from, to);
            final connection = PipelineConnection(
              id: nextId(),
              fromNodeId: from.id,
              toNodeId: to.id,
              kind: kind,
            );
            draft.connections.add(connection);
            result['connection_id'] = connection.id;
            result['kind'] = kind;
          case 'disconnect_nodes':
            if (args.length != 1) {
              throw const FormatException('Expected [connectionId].');
            }
            final id = resolve(args[0]);
            if (!draft.connections.any((c) => c.id == id)) {
              throw FormatException('Connection not found: $id');
            }
            draft.connections.removeWhere((c) => c.id == id);
            result['connection_id'] = id;
        }
        draft.results.add(result);
      } on Object catch (error) {
        throw FormatException(
          'Operation $i failed; no changes applied. $error',
        );
      }
    }
    // A parameter edit later in a batch may invalidate an earlier connection.
    for (final connection in draft.connections) {
      final error = connectionError(
        draft.nodes,
        draft.connections.where((c) => c.id != connection.id).toList(),
        connection.fromNodeId,
        connection.toNodeId,
        kind: connection.kind,
      );
      final previous = connections
          .where((c) => c.id == connection.id)
          .firstOrNull;
      final previousError = previous == null
          ? null
          : connectionError(
              nodes,
              connections.where((c) => c.id != previous.id).toList(),
              previous.fromNodeId,
              previous.toNodeId,
              kind: previous.kind,
            );
      if (error != null && error != previousError) {
        throw FormatException(
          'Invalid final graph; no changes applied. $error',
        );
      }
    }
    List<String> validate(List<PipelineNode> ns, List<PipelineConnection> cs) {
      try {
        return GraphExecutor.validateGraph(
          PipelineGraph(nodes: ns, connections: cs),
        );
      } on Object catch (error) {
        return ['Cannot validate graph parameters: $error'];
      }
    }

    final oldErrors = validate(nodes, connections).toSet();
    draft.validationErrors = validate(draft.nodes, draft.connections);
    final introduced = draft.validationErrors
        .where(
          (e) =>
              !oldErrors.contains(e) &&
              !e.contains('画布为空，请添加节点') &&
              !e.contains('缺少源文件节点') &&
              !e.contains('缺少输出节点') &&
              !e.contains('没有输入连线') &&
              !e.contains('没有输出连线') &&
              !e.contains('未连接到输出节点') &&
              !e.contains('请先在属性里选择媒体类型'),
        )
        .toList();
    if (introduced.isNotEmpty) {
      throw FormatException(
        'Invalid final graph; no changes applied. ${introduced.join('; ')}',
      );
    }
    return draft;
  }

  static void validateParams(PipelineNode node) {
    void number(
      String key, {
      double? min,
      double? max,
      bool positive = false,
      bool integer = false,
    }) {
      final value = node.params[key];
      if (value == null) return;
      if (value is! num ||
          !value.isFinite ||
          (min != null && value < min) ||
          (max != null && value > max) ||
          (positive && value <= 0) ||
          (integer && value != value.truncateToDouble())) {
        throw FormatException('Invalid numeric parameter $key: $value');
      }
    }

    if (node.type == PipelineStepType.clip) {
      number('start_time', min: 0);
      number('end_time', min: 0);
      final start = (node.params['start_time'] as num?) ?? 0;
      final end = node.params['end_time'] as num?;
      if (end != null && end <= start) {
        throw const FormatException(
          'end_time must be greater than start_time.',
        );
      }
    }
    if (node.type == PipelineStepType.avProcess) {
      number('crf', min: 0, max: 51);
      final crf = node.params['crf'];
      if (crf != null && crf is! int) {
        throw const FormatException('crf must be an integer.');
      }
    }
    if (node.type == PipelineStepType.speed) {
      number('speed', positive: true);
      number('custom_speed_value', positive: true);
      final custom = node.params['custom_speed'];
      if (custom != null && custom is! bool) {
        throw const FormatException('custom_speed must be a boolean.');
      }
    }
    // These bounds are part of the graph assistant's documented contract.
    // Reject invalid edits before execution can clamp or replace their values.
    switch (node.type) {
      case PipelineStepType.videoFrameRate:
        number('fps', min: 1, max: 240);
      case PipelineStepType.videoDeinterlace:
        number('mode', min: 0, max: 1, integer: true);
        number('parity', min: -1, max: 1, integer: true);
      case PipelineStepType.audioVolume:
        number('volume_db', min: -30, max: 30);
      case PipelineStepType.audioNormalize:
        number('target_i', min: -70, max: -5);
        number('target_tp', min: -9, max: 0);
        number('target_lra', min: 1, max: 50);
      case PipelineStepType.audioNoiseGate:
        number('threshold_db', min: -80, max: 0);
        number('ratio', min: 1, max: 20);
      case PipelineStepType.audioDenoise:
        number('noise_reduction', min: 0.01, max: 97);
        number('noise_floor', min: -80, max: -20);
      case PipelineStepType.audioEqualizer:
        for (final key in const ['bass_db', 'mid_db', 'treble_db']) {
          number(key, min: -12, max: 12);
        }
      default:
        break;
    }
    for (final key in const ['subtitle_file', 'overlay_input', 'output_dir']) {
      final path = node.params[key];
      if (path != null &&
          (path is! String ||
              path.contains(String.fromCharCode(0)) ||
              path.contains('\n'))) {
        throw FormatException('Invalid file path in $key.');
      }
    }
    if (node.isGenericMedia &&
        node.params.containsKey('media_type') &&
        node.mediaKind == null) {
      throw const FormatException('media_type must be video, audio or image.');
    }
    if (node.type.name == 'mediaCompress' &&
        !const {
          'light',
          'balanced',
          'strong',
        }.contains(node.params['level'] ?? 'balanced')) {
      throw const FormatException('level must be light, balanced or strong.');
    }
  }

  static void adoptMediaTypes(PipelineNode from, PipelineNode to) {
    if (from.type == PipelineStepType.start &&
        !from.isGate &&
        !from.params.containsKey('file_media_type') &&
        to.inputTypes.length == 1) {
      from.params['file_media_type'] = to.inputTypes.single.name;
    }
    if (to.isGenericMedia && to.mediaKind == null && from.outputType != null) {
      to.adoptGenericMediaType(from.outputType!);
    }
  }

  /// Shared host policy, also used by drag, MCP and execution validation.
  static String? connectionError(
    List<PipelineNode> nodes,
    List<PipelineConnection> connections,
    String fromId,
    String toId, {
    String? kind,
  }) => GraphConnectionPolicy.connectionError(
    nodes,
    connections,
    fromId,
    toId,
    kind: kind,
  );
}
