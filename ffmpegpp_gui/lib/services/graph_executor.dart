import 'dart:io';
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'audio_visualization.dart';
import 'graph_connection_policy.dart';

class ExecutionStep {
  final String action;
  final List<PipelineNode> nodes;
  int loopCount;
  String? loopMode;
  List<String> selection;

  /// 所属逻辑块的 id（null = 不属于任何逻辑块）。
  ///
  /// [FIX B1] 展平阶段必须靠它区分「不同逻辑块」。原实现只比较相邻 call 的
  /// `loopCount`，于是两个相邻且次数相同的**独立**循环块会被并成一个组：
  ///   · 执行顺序从「A×N 然后 B×N」变成「(A,B)×N」；
  ///   · `{i}` 的基准取组头（块 A）的 loopIndexBase/Step，块 B 自己的
  ///     base/step 明明带在 BackendCall 上却被忽略（5,7,9 会变成 1,2,3）；
  ///   · `usesVars` 取「组内任一成员含 {i}」，于是一块用了变量就会把另一块的
  ///     `_loop_N` 后缀一起抑制 → 本该产出 N 个文件的循环塌缩成 1 个文件覆盖。
  String? blockId;

  /// 跨逻辑块冲突的一次性说明（null = 无冲突）。由 buildBackendCalls 写进
  /// plan.warnings，避免「块参数被静默丢弃」。见 _buildPlanForOutput 的检测逻辑。
  String? blockConflict;

  /// 使能端求值结果（[FIX A1]）：false = 该步骤被逻辑门禁用，应跳过；
  /// true / null = 执行（null = 没有使能连线，或门值未知时 fail-open）。
  /// 由 _buildPlanForOutput 求值、buildBackendCalls 消费。
  bool? enabled;
  bool? gateEnabled;

  /// 链式累积（逻辑块参数 [`LogicBlock.accumulate`]）：每轮迭代的输入承接上一轮输出。
  bool accumulate;

  /// 单轮失败策略：`'stop'`（默认）/ `'continue'`。
  String errorPolicy;

  /// 单轮失败重试次数。
  int retries;

  /// 条件块（[LogicBlockType.condition]）的判定参数；[condField] 为 null 表示无条件。
  LogicConditionField? condField;
  LogicConditionOp? condOp;
  String condValue;

  /// 条件不满足时是否跳过（false = 中止整个任务）。
  bool condSkipWhenFalse;

  /// 迭代序号首值 / 步长（`{i}` 占位符用），见 [LogicBlock.iterationBase]。
  int loopIndexBase;
  int loopIndexStep;

  ExecutionStep(
    this.action,
    this.nodes, {
    this.loopCount = 1,
    this.loopMode,
    this.selection = const [],
    this.blockId,
    this.accumulate = false,
    this.errorPolicy = 'stop',
    this.retries = 0,
    this.condField,
    this.condOp,
    this.condValue = '',
    this.condSkipWhenFalse = true,
    this.loopIndexBase = 1,
    this.loopIndexStep = 1,
  });
}

class ExecutionPlan {
  final PipelineNode startNode;
  final List<ExecutionStep> steps;
  final PipelineNode? outputNode;
  /// 计划构建期间产生的非致命告警（如节点参数非法被忽略）。
  /// 调用方读取后可写入日志，便于用户定位「为什么这一步没生效」。
  final List<String> warnings;
  final PipelineGraph graph;
  ExecutionPlan({required this.startNode, required this.steps, required this.graph, this.outputNode, List<String>? warnings})
      : warnings = warnings ?? [];
}

// Rebuilt for each public operation: the editor mutates graphs in place.
class _GraphIndex {
  final nodesById = <String, PipelineNode>{};
  final outgoing = <String, List<PipelineConnection>>{};
  final dataOutgoing = <String, List<PipelineConnection>>{};
  final dataIncoming = <String, List<PipelineConnection>>{};
  final controlIncoming = <String, List<PipelineConnection>>{};
  final blockByNodeId = <String, LogicBlock>{};

  _GraphIndex(PipelineGraph graph) {
    for (final node in graph.nodes) {
      nodesById.putIfAbsent(node.id, () => node);
    }
    for (final connection in graph.connections) {
      (outgoing[connection.fromNodeId] ??= []).add(connection);
      if (connection.kind == 'data') {
        (dataOutgoing[connection.fromNodeId] ??= []).add(connection);
        (dataIncoming[connection.toNodeId] ??= []).add(connection);
      } else if (connection.kind == 'control') {
        (controlIncoming[connection.toNodeId] ??= []).add(connection);
      }
    }
    for (final block in graph.logicBlocks) {
      for (final nodeId in block.childNodeIds) {
        blockByNodeId.putIfAbsent(nodeId, () => block);
      }
    }
  }
}

class GraphExecutor {
  static const _newMediaNodes = {
    PipelineStepType.mediaCompress,
    PipelineStepType.audioSpectrum,
    PipelineStepType.audioWaveform,
    PipelineStepType.audioReverse,
    PipelineStepType.videoReverse,
    PipelineStepType.audioEqualizer,
    PipelineStepType.videoFade,
  };


  // ── 验证 ──

  /// Validate the editable document, independent of installed plugins and
  /// execution readiness. Empty/incomplete graphs and future semantics can be
  /// saved; malformed identities, references and scalar values cannot.
  static List<String> validateDocument(PipelineGraph graph) {
    final errors = <String>[];
    final nodeIds = <String>{};
    final edgeIds = <String>{};
    final blockIds = <String>{};
    var values = 0;
    var overBudget = false;
    void value(dynamic item, String path, [int depth = 0]) {
      if (overBudget) return;
      if (++values > 1000000) {
        errors.add('Document exceeds 1000000 values');
        overBudget = true;
        return;
      }
      if (depth > 128) {
        errors.add('$path exceeds maximum nesting depth 128');
      } else if (item == null || item is String || item is bool) {
        return;
      } else if (item is num) {
        if (!item.isFinite) errors.add('$path must be finite');
      } else if (item is List) {
        for (var i = 0; i < item.length; i++) {
          value(item[i], '$path[$i]', depth + 1);
        }
      } else if (item is Map) {
        for (final entry in item.entries) {
          if (entry.key is! String) {
            errors.add('$path must use string object keys');
          } else {
            value(entry.value, '$path.${entry.key}', depth + 1);
          }
        }
      } else {
        errors.add(
          '$path must contain only JSON scalar, array or object values',
        );
      }
    }

    void identity(String id, Set<String> seen, String path) {
      if (id.isEmpty) errors.add('$path must be a non-empty string');
      if (!seen.add(id)) errors.add('$path duplicates ID "$id"');
    }

    for (final node in graph.nodes) {
      identity(node.id, nodeIds, 'node.id');
      if (node.type == PipelineStepType.unknown && node.unknownTypeName == '') {
        errors.add('node.type must be a non-empty string');
      }
      if (!node.x.isFinite || !node.y.isFinite) {
        errors.add('node ${node.id} x/y must be finite');
      }
      if (node.rawTypeId != null &&
          node.rawTypeId is! String &&
          node.rawTypeId is! int) {
        errors.add(
          'node ${node.id} type_id must be an integer or exact string',
        );
      }
      value(node.params, 'node ${node.id}.params');
      value(node.extraFields, 'node ${node.id}.extraFields');
    }
    for (final edge in graph.connections) {
      identity(edge.id, edgeIds, 'connection.id');
      if (!nodeIds.contains(edge.fromNodeId)) {
        errors.add(
          'connection ${edge.id} references missing source ${edge.fromNodeId}',
        );
      }
      if (!nodeIds.contains(edge.toNodeId)) {
        errors.add(
          'connection ${edge.id} references missing target ${edge.toNodeId}',
        );
      }
      if (edge.kind.isEmpty) {
        errors.add(
          'connection ${edge.id} kind must be a non-empty string',
        );
      }
      if (edge.order != null && edge.order! < 0) {
        errors.add(
          'connection ${edge.id} order must be a non-negative integer',
        );
      }
      value(edge.extraFields, 'connection ${edge.id}.extraFields');
    }
    for (final block in graph.logicBlocks) {
      identity(block.id, blockIds, 'logicBlock.id');
      if (block.type == LogicBlockType.unknown && block.unknownTypeName == '') {
        errors.add('logicBlock.type must be a non-empty string');
      }
      if (![
        block.x,
        block.y,
        block.width,
        block.height,
      ].every((number) => number.isFinite)) {
        errors.add('logicBlock ${block.id} geometry must be finite');
      }
      for (final child in block.childNodeIds) {
        if (!nodeIds.contains(child)) {
          errors.add(
            'logicBlock ${block.id} references missing node $child',
          );
        }
      }
      final selections = block.params['selections'];
      if (block.type == LogicBlockType.selectiveLoop &&
          block.params.containsKey('selections')) {
        if (selections is! List) {
          errors.add(
            'logicBlock ${block.id}.params.selections must be an array of objects',
          );
        } else {
          for (final selection in selections) {
            if (selection is! Map) {
              errors.add(
                'logicBlock ${block.id}.params.selections[] must be an object',
              );
            } else if (selection.containsKey('nodeId')) {
              final id = selection['nodeId'];
              if (id is! String || !nodeIds.contains(id)) {
                errors.add(
                  'logicBlock ${block.id}.params.selections references missing node $id',
                );
              }
            }
          }
        }
      }
      value(block.params, 'logicBlock ${block.id}.params');
      value(block.extraFields, 'logicBlock ${block.id}.extraFields');
    }
    value(graph.extraFields, 'graph.extraFields');
    return errors;
  }

  static List<String> _semanticErrors(PipelineGraph graph) {
    final errors = <String>[];
    if (graph.extraFields.containsKey('_fppx3_read_only') &&
        graph.extraFields['_fppx3_read_only'] != false) {
      errors.add('Read-only FPPX document contains unsupported capabilities or extensions; execution is unavailable');
    }
    for (final node in graph.nodes) {
      if (node.type == PipelineStepType.mediaCompress &&
          !mediaCompressionLevels.contains(node.params['level'] ?? 'balanced')) {
        errors.add('体积压缩: 压缩程度必须为 light / balanced / strong');
      }
      if (node.type == PipelineStepType.unknown) {
        errors.add(
          '未知节点 ${node.id}: ${node.rawTypeId ??
                      node.unknownTypeId ??
                      node.unknownTypeName ??
                      'unknown'}，无法执行（可以保存或导出）',
        );
      }
      if (node.gateType != null && node.gate == null) {
        errors.add('未知逻辑门 gateType: ${node.gateType!}，无法执行');
      }
      if (node.type == PipelineStepType.plugin) {
        final reason = node.pluginUnavailableReason;
        if (reason != null) errors.add(reason);
        if (node.gateType != null) errors.add('插件媒体节点不能冒充逻辑门');
      }
    }
    for (final block in graph.logicBlocks) {
      if (block.type == LogicBlockType.unknown) {
        errors.add(
          '未知逻辑块类型 ${block.unknownTypeName ?? 'unknown'} (${block.id})，无法执行',
        );
        continue;
      }
      void enumValue(String key, Iterable<String> allowed) {
        if (block.params.containsKey(key) &&
            !allowed.contains(block.params[key])) {
          errors.add(
            '逻辑块 ${block.id} 不支持 $key=${block.params[key]}',
          );
        }
      }

      void integer(String key, {int? min, int? max}) {
        if (!block.params.containsKey(key)) return;
        final number = block.params[key];
        if (number is! num ||
            !number.isFinite ||
            number != number.truncateToDouble() ||
            (min != null && number < min) ||
            (max != null && number > max)) {
          errors.add('逻辑块 ${block.id} 的 $key 必须为有效范围内的整数');
        }
      }

      enumValue('onError', const ['stop', 'continue']);
      integer('retries', min: 0, max: 10);
      if (block.params.containsKey('accumulate') &&
          block.params['accumulate'] is! bool) {
        errors.add('逻辑块 ${block.id} 的 accumulate 必须为布尔值');
      }
      if (block.isRepeating) {
        enumValue('countMode', const ['count', 'fixed', 'range']);
        enumValue('mode', const ['all', 'manual', 'random']);
        integer('count', min: 1, max: 10000);
        integer('from');
        integer('to');
        integer('step', min: 1);
      }
      if (block.type == LogicBlockType.condition) {
        enumValue(
          'condField',
          LogicConditionField.values.map((item) => item.name),
        );
        enumValue('condOp', LogicConditionOp.values.map((item) => item.name));
        enumValue('condElse', const ['skip', 'stop']);
        if (block.params.containsKey('condValue') &&
            block.params['condValue'] is! String) {
          errors.add('逻辑块 ${block.id} 的 condValue 必须为字符串');
        }
      }
    }
    for (final edge in graph.connections) {
      final error = GraphConnectionPolicy.metadataError(edge);
      if (error != null) errors.add(error);
    }
    return errors;
  }

  static List<String> validateGraph(PipelineGraph graph) {
    final errors = validateDocument(graph);
    if (errors.isNotEmpty) return errors;
    errors.addAll(_semanticErrors(graph));
    if (errors.isNotEmpty) return errors;
    if (graph.nodes.isEmpty) {
      errors.add('画布为空，请添加节点');
      return errors;
    }

    final startNodes = graph.nodes.where((n) => n.type == PipelineStepType.start && !n.isGate).toList();
    final outputNodes = graph.nodes.where((n) => n.type == PipelineStepType.output && !n.isGate).toList();
    final gateNodes = graph.nodes.where((n) => n.isGate).toList();
    final index = _GraphIndex(graph);

    if (startNodes.isEmpty) errors.add('缺少源文件节点');
    if (outputNodes.isEmpty) errors.add('缺少输出节点');

    // 数据连线：非起始节点需要有数据输入连线（逻辑门不参与数据流）
    for (final node in graph.nodes) {
      if (node.isGate) continue; // 逻辑门不参与数据流验证
      if (node.type == PipelineStepType.start) continue;
      if (!index.dataIncoming.containsKey(node.id)) {
        errors.add('"${node.label}" 没有输入连线');
      }
    }

    // 执行引擎用单一 currentInput 串行传递：一个节点收到两条及以上数据输入
    // 时，第二条分支的产物会被静默丢弃（M-1）。明确拒绝这种「菱形合流」，
    // 避免用户误以为做了两路合并而实际只处理一路。
    for (final node in graph.nodes) {
      if (node.isGate) continue;
      final cnt = index.dataIncoming[node.id]?.length ?? 0;
      if (cnt > 1) {
        errors.add('"${node.label}" 有 $cnt 条数据输入连线（仅支持单输入串联，'
            '多路合并请用「合并」节点）');
      }
    }

    for (final node in graph.nodes) {
      if (node.isGate) continue; // 逻辑门不参与数据流验证
      if (node.type == PipelineStepType.output) continue;
      if (!index.dataOutgoing.containsKey(node.id)) {
        errors.add('"${node.label}" 没有输出连线');
      }
    }

    // 逻辑门验证：恒定门(恒1/恒0)无输入，非门1输入，其余2输入
    for (final gate in gateNodes) {
      final g = gate.gate;
      if (g == null) continue;
      final inputCount = index.controlIncoming[gate.id]?.length ?? 0;
      final expected = g.inputCount;
      if (expected > 0 && inputCount > expected) {
        errors.add('逻辑门 "${gate.label}" 最多支持 $expected 个输入，当前有 $inputCount 个');
      }
    }

    for (final conn in graph.connections) {
      if (conn.fromNodeId == conn.toNodeId) {
        errors.add('存在自环连线');
      }
      final from = index.nodesById[conn.fromNodeId];
      final to = index.nodesById[conn.toNodeId];
      if (from == null) { errors.add('连线引用了不存在的源节点'); continue; }
      if (to == null) { errors.add('连线引用了不存在的目标节点'); continue; }
      final policyError = GraphConnectionPolicy.endpointError(
        from, to, conn.kind, zh: true,
      );
      if (policyError != null) errors.add(policyError);
      // 数据连线：检查数据端口能力
      if (conn.kind == 'data') {
        if (!from.hasOutput) errors.add('"${from.label}" 不能作为数据连线起点');
        if (!to.hasInput) errors.add('"${to.label}" 不能作为数据连线终点');
      } else {
        // 控制连线：状态输出 / 逻辑门输出 → 使能输入 / 逻辑门输入
        final src = from;
        final dst = to;
        final fromOk = src.isGate ? src.hasGateOutput : src.hasControlOutput;
        if (!fromOk) errors.add('"${src.label}" 不能作为控制连线起点');
        if (dst.isGate) {
          if (!dst.hasGateInput) errors.add('"${dst.label}" 不接收控制输入');
        } else {
          // The editor also permits upstream status -> enable control chaining.
          // Per-node capability getters include the plugin IsLogic declaration.
          if (!dst.hasControlInput) {
            errors.add('"${dst.label}" 没有使能输入端');
          }
        }
      }
    }

    // Kahn's traversal avoids both per-node edge scans and call-stack limits.
    final cycleInDegree = {for (final id in index.nodesById.keys) id: 0};
    for (final connection in graph.connections) {
      if (index.nodesById.containsKey(connection.fromNodeId) &&
          index.nodesById.containsKey(connection.toNodeId)) {
        cycleInDegree[connection.toNodeId] = cycleInDegree[connection.toNodeId]! + 1;
      }
    }
    final pending = cycleInDegree.entries
        .where((entry) => entry.value == 0)
        .map((entry) => entry.key)
        .toList();
    for (var next = 0; next < pending.length; next++) {
      for (final connection in index.outgoing[pending[next]] ?? const <PipelineConnection>[]) {
        final degree = cycleInDegree[connection.toNodeId];
        if (degree == null) continue;
        cycleInDegree[connection.toNodeId] = degree - 1;
        if (degree == 1) pending.add(connection.toNodeId);
      }
    }
    if (pending.length != index.nodesById.length) errors.add('存在循环连线');

    if (errors.isNotEmpty) return errors;

    // 媒体类型兼容校验
    //
    // [FIX 只校验数据连线且跳过逻辑门] 原实现遍历**全部**连线做媒体类型比较，而：
    //   · 控制连线（kind == 'control'）传的是 0/1 使能信号，本就没有媒体类型；
    //   · 逻辑门是以 `type: PipelineStepType.start` + gateType 构造的（见
    //     pipeline_editor_page 的 _addGateAt / _addGateFromPanel），于是
    //     PipelineNode.outputType 会走 start 分支返回默认的 MediaType.video。
    // 两者叠加会让「逻辑门 → 图片/音频节点的红色使能端」这种**画布明确允许**的
    // 连线（见 pipeline_editor_page 的 _connect 控制连线分支）报出
    // 「输出 video，无法连接到 …（需要 image）」，导致任务被永久拒绝入队。
    for (final conn in graph.connections) {
      if (conn.kind != 'data') continue;
      final from = index.nodesById[conn.fromNodeId];
      final to = index.nodesById[conn.toNodeId];
      if (from == null || to == null) continue;
      if (from.isGate || to.isGate) continue;
      final outType = from.outputType;
      final inTypes = to.inputTypes;
      if (outType != null && inTypes.isNotEmpty && !inTypes.contains(outType)) {
        errors.add('"${from.label}" 输出 ${outType.name}，无法连接到 "${to.label}"（需要 ${inTypes.map((t) => t.name).join("/")}）');
      }
    }

    if (errors.isNotEmpty) return errors;

    // Validate block membership once instead of comparing every pair of blocks.
    for (final block in graph.logicBlocks) {
      for (final childId in block.childNodeIds) {
        final node = index.nodesById[childId];
        if (node == null) {
          errors.add('逻辑块引用了不存在的节点');
        } else if (node.type == PipelineStepType.start || node.type == PipelineStepType.output) {
          errors.add('逻辑块内不能包含源文件或输出节点');
        }
        if (index.blockByNodeId[childId]?.id != block.id) {
          errors.add('节点不能同时属于多个逻辑块');
        }
      }
    }

    if (errors.isNotEmpty) return errors;

    // A long chain followed by many outputs is valid, but each output plan
    // copies the whole chain. Count those copies before constructing any plans.
    // The validated data graph has at most one input per node, so reverse
    // topological output counts give the aggregate size without retaining paths.
    const maxPlanNodeReferences = 100000;
    final downstreamOutputs = <String, int>{};
    var planNodeReferences = 0;
    for (final id in pending.reversed) {
      final node = index.nodesById[id]!;
      if (node.isGate) continue;
      var outputs = node.type == PipelineStepType.output ? 1 : 0;
      for (final edge in
          index.dataOutgoing[id] ?? const <PipelineConnection>[]) {
        outputs += downstreamOutputs[edge.toNodeId] ?? 0;
      }
      downstreamOutputs[id] = outputs;
      if (node.type != PipelineStepType.start &&
          node.type != PipelineStepType.output) {
        planNodeReferences += outputs;
        if (planNodeReferences > maxPlanNodeReferences) {
          errors.add('执行计划过大，请减少输出分支或拆分节点图');
          return errors;
        }
      }
    }

    for (final start in startNodes) {
      final plans = <ExecutionPlan>[];
      for (final out in outputNodes) {
        final p = _buildPlanForOutput(graph, start, out, index);
        if (p != null) plans.add(p);
      }
      if (plans.isEmpty) {
        errors.add('源文件节点未连接到输出节点');
        continue;
      }
      for (final plan in plans) {
      double? clipCeiling;
      for (var si = 0; si < plan.steps.length; si++) {
        final step = plan.steps[si];
        final types = step.nodes.map((n) => n.type).toSet();
        final hasMergeable = types.contains(PipelineStepType.avProcess) || types.contains(PipelineStepType.subtitle) || types.contains(PipelineStepType.speed);
        final hasSequential = types.contains(PipelineStepType.clip) || types.contains(PipelineStepType.frame)
            || types.contains(PipelineStepType.imageConvert) || types.contains(PipelineStepType.audioConvert)
            || types.contains(PipelineStepType.imageCrop)
            || types.contains(PipelineStepType.imageRotate) || types.contains(PipelineStepType.imageScale)
            || types.contains(PipelineStepType.imageBrightness) || types.contains(PipelineStepType.imageNoise)
            || types.contains(PipelineStepType.imageSharpen) || types.contains(PipelineStepType.imageDenoise)
            || types.contains(PipelineStepType.imageChannelExtract) || types.contains(PipelineStepType.audioMetadata)
            || types.contains(PipelineStepType.concatMedia) || types.contains(PipelineStepType.imageToVideo)
            || types.contains(PipelineStepType.extractAudio)
            || types.contains(PipelineStepType.videoCrop)
            || types.contains(PipelineStepType.videoFilter)
            || types.contains(PipelineStepType.videoGeometry)
            || types.contains(PipelineStepType.videoOverlay)
            || types.any(_newMediaNodes.contains)
            || types.contains(PipelineStepType.audioFade)
            || types.contains(PipelineStepType.imageAdjust)
            || types.any((t) => PipelineNode.genericMediaTypes.contains(t));
        // 通用节点：媒体类型必选（未选说明属性没配置完，禁止执行）
        for (final g in step.nodes.where((n) => n.isGenericMedia)) {
          if (g.mediaKind == null) {
            errors.add('${g.label}: 请先在属性里选择媒体类型（视频/图片/音频）');
          }
        }
        if (hasMergeable && hasSequential) {
          final names = step.nodes.map((n) => n.label).join(', ');
          errors.add('同层级节点冲突: $names (合并节点不能与独立节点在同一层级)');
        }
        // 同层多个可合并节点（avProcess/subtitle/speed）会被 merged 步骤坍缩，
        // 执行时只取第一个、其余分支静默丢弃——并行分支当前执行模型不支持，明确报错
        for (final t in [PipelineStepType.avProcess, PipelineStepType.subtitle, PipelineStepType.speed]) {
          final sameType = step.nodes.where((n) => n.type == t).toList();
          if (sameType.length > 1) {
            errors.add('同层级存在 ${sameType.length} 个${t.name}节点，并行分支暂不支持，请串行连接');
          }
        }
        if (types.contains(PipelineStepType.clip) && types.length > 1) {
          errors.add('片段截取 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.frame) && types.length > 1) {
          errors.add('帧提取 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageConvert) && types.length > 1) {
          errors.add('图片转换 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageCrop) && types.length > 1) {
          errors.add('图片裁剪 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.audioConvert) && types.length > 1) {
          errors.add('音频转换 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.audioMetadata) && types.length > 1) {
          errors.add('元信息编辑 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.extractAudio) && types.length > 1) {
          errors.add('提取音频 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.concatMedia) && types.length > 1) {
          errors.add('合并媒体 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageToVideo) && types.length > 1) {
          errors.add('图片合成视频 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageRotate) && types.length > 1) {
          errors.add('图片旋转 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageScale) && types.length > 1) {
          errors.add('图片缩放 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageBrightness) && types.length > 1) {
          errors.add('图片亮度 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageNoise) && types.length > 1) {
          errors.add('图片噪声 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageSharpen) && types.length > 1) {
          errors.add('图片锐化 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageDenoise) && types.length > 1) {
          errors.add('图片降噪 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.imageChannelExtract) && types.length > 1) {
          errors.add('通道提取 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.videoCrop) && types.length > 1) {
          errors.add('视频裁剪 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.videoFilter) && types.length > 1) {
          errors.add('视频滤镜 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.videoGeometry) && types.length > 1) {
          errors.add('画面变换 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.videoOverlay) && types.length > 1) {
          errors.add('画面叠加 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.audioFade) && types.length > 1) {
          errors.add('音频淡入淡出 不能与其他操作并行');
        }
        for (final node in step.nodes.where((n) => _newMediaNodes.contains(n.type))) {
          if (step.nodes.length > 1) {
            errors.add('${node.label} 不能与其他操作并行');
          }
        }
        if (types.contains(PipelineStepType.imageAdjust) && types.length > 1) {
          errors.add('图片调整 不能与其他操作并行');
        }
        if (types.contains(PipelineStepType.videoCrop)) {
          final vcNode = step.nodes.firstWhere((n) => n.type == PipelineStepType.videoCrop);
          final cw = (vcNode.params['crop_w'] as num?)?.toInt() ?? 0;
          final ch = (vcNode.params['crop_h'] as num?)?.toInt() ?? 0;
          if (cw <= 0 || ch <= 0) {
            errors.add('视频裁剪: 请先打开选择工具并画出裁剪区域');
          }
        }

        if (types.contains(PipelineStepType.clip)) {
          final clipNode = step.nodes.firstWhere((n) => n.type == PipelineStepType.clip);
          final st = (clipNode.params['start_time'] as num?)?.toDouble() ?? 0;
          final et = (clipNode.params['end_time'] as num?)?.toDouble();
          // 负时间在校验阶段就拦截：原实现要到后端 -ss 参数校验才报错，
          // 用户拿到的提示离根源很远（L-7）。
          if (st < 0) {
            errors.add('片段截取起始时间不能为负（当前 ${st}s）');
          }
          if (et != null && et < 0) {
            errors.add('片段截取结束时间不能为负（当前 ${et}s）');
          }
          if (clipCeiling != null) {
            final duration = clipCeiling;
            if (st > duration) {
              errors.add('片段截取起始时间 ${st}s 超出上游截取范围 ${duration}s');
            }
            if (et != null && et > duration) {
              errors.add('片段截取结束时间 ${et}s 超出上游截取范围 ${duration}s');
            }
          }
          if (et != null && st < et) {
            clipCeiling = et - st;
          }
        }
      }
      }
    }

    return errors;
  }

  // ── 构建执行计划 ──

  static ExecutionPlan? _buildPlanForOutput(PipelineGraph graph, PipelineNode start, PipelineNode output, _GraphIndex index) {
    // Traverse indexed data edges iteratively; control gates stay outside media paths.
    Set<String> reachable(String root, {required bool backwards}) {
      final reached = <String>{root};
      final pending = <String>[root];
      while (pending.isNotEmpty) {
        final id = pending.removeLast();
        final edges = backwards ? index.dataIncoming[id] : index.dataOutgoing[id];
        for (final edge in edges ?? const <PipelineConnection>[]) {
          final nextId = backwards ? edge.fromNodeId : edge.toNodeId;
          final next = index.nodesById[nextId];
          if (next != null && !next.isGate && reached.add(nextId)) pending.add(nextId);
        }
      }
      return reached;
    }

    final forward = reachable(start.id, backwards: false);
    if (!forward.contains(output.id)) return null;
    final pathIds = forward.intersection(reachable(output.id, backwards: true));
    final subNodes = graph.nodes.where((n) => pathIds.contains(n.id) && !n.isGate).toList();
    final inDegree = {for (final node in subNodes) node.id: 0};
    for (final node in subNodes) {
      for (final edge in index.dataIncoming[node.id] ?? const <PipelineConnection>[]) {
        if (pathIds.contains(edge.fromNodeId)) inDegree[node.id] = inDegree[node.id]! + 1;
      }
    }

    final levels = <List<PipelineNode>>[];
    var queue = subNodes.where((n) => inDegree[n.id] == 0).toList();
    while (queue.isNotEmpty) {
      levels.add(queue);
      final nextQueue = <PipelineNode>[];
      for (final node in queue) {
        for (final edge in index.dataOutgoing[node.id] ?? const <PipelineConnection>[]) {
          final degree = inDegree[edge.toNodeId];
          if (degree == null) continue;
          inDegree[edge.toNodeId] = degree - 1;
          if (degree == 1) nextQueue.add(index.nodesById[edge.toNodeId]!);
        }
      }
      queue = nextQueue;
    }

    final steps = <ExecutionStep>[];
    for (final level in levels) {
      final processing = level.where((n) =>
          n.type != PipelineStepType.start && n.type != PipelineStepType.output).toList();
      if (processing.isEmpty) continue;
      final types = processing.map((n) => n.type).toSet();
      if (types.every((t) => t == PipelineStepType.avProcess || t == PipelineStepType.subtitle || t == PipelineStepType.speed)) {
        steps.add(ExecutionStep('merged', processing));
      } else {
        for (final n in processing) {
          final action = switch (n.type) {
            PipelineStepType.plugin => '_plugin',
            PipelineStepType.clip => 'clip',
            PipelineStepType.frame => 'frame',
            PipelineStepType.imageConvert => 'image_convert',
            PipelineStepType.audioConvert => 'audio_convert',
            PipelineStepType.audioQuality => 'audio_quality',
            PipelineStepType.audioSpeed => 'audio_speed',
            PipelineStepType.audioVolume => 'audio_volume',
            PipelineStepType.audioCompressor => 'audio_compressor',
            PipelineStepType.audioMetadata => 'audio_metadata',
            PipelineStepType.extractAudio => 'extract_audio',
            PipelineStepType.concatMedia => 'concat',
            PipelineStepType.imageToVideo => 'image_sequence',
            PipelineStepType.imageCrop => 'image_crop',
            PipelineStepType.imageRotate => 'image_rotate',
            PipelineStepType.imageScale => 'image_scale',
            PipelineStepType.imageBrightness => 'image_brightness',
            PipelineStepType.imageNoise => 'image_noise',
            PipelineStepType.imageSharpen => 'image_sharpen',
            PipelineStepType.imageDenoise => 'image_denoise',
            PipelineStepType.imageChannelExtract => 'image_channel_extract',
            PipelineStepType.videoCrop => 'video_crop',
            PipelineStepType.videoFilter => 'video_filter',
            PipelineStepType.videoGeometry => 'video_geometry',
            PipelineStepType.videoOverlay => 'video_overlay',
            PipelineStepType.audioFade => 'audio_fade',
            PipelineStepType.audioSpectrum => 'audio_spectrum',
            PipelineStepType.audioWaveform => 'audio_waveform',
            PipelineStepType.audioReverse => 'audio_reverse',
            PipelineStepType.videoReverse => 'video_reverse',
            PipelineStepType.audioEqualizer => 'audio_equalizer',
            PipelineStepType.videoFade => 'video_fade',
            PipelineStepType.mediaCompress => 'media_compress',
            PipelineStepType.imageCompress => 'image_compress',
            PipelineStepType.audioNormalize => 'audio_normalize',
            PipelineStepType.audioNoiseGate => 'audio_noise_gate',
            PipelineStepType.videoFrameRate => 'video_frame_rate',
            PipelineStepType.metadataStrip => 'metadata_strip',
            PipelineStepType.audioDenoise => 'audio_denoise',
            PipelineStepType.audioSilenceTrim => 'audio_silence_trim',
            PipelineStepType.videoDeinterlace => 'video_deinterlace',
            PipelineStepType.imageAdjust => 'image_adjust',
            // 通用节点：action 由属性里选的媒体类型决定（复用既有 action，后端零改动）
            PipelineStepType.mediaConvert => switch (n.mediaKind) {
              MediaType.image => 'image_convert',
              MediaType.audio => 'audio_convert',
              _ => 'single', // video 走 avProcess 同款 transcode；未选时在下方安全失败
            },
            PipelineStepType.mediaScale => n.mediaKind == MediaType.video ? 'video_geometry' : 'image_scale',
            PipelineStepType.mediaCrop => n.mediaKind == MediaType.video ? 'video_crop' : 'image_crop',
            PipelineStepType.mediaRotate => n.mediaKind == MediaType.video ? 'video_geometry' : 'image_rotate',
            PipelineStepType.mediaColor => n.mediaKind == MediaType.video ? 'video_filter' : 'image_adjust',
            PipelineStepType.mediaSharpen => n.mediaKind == MediaType.video ? 'video_filter' : 'image_sharpen',
            PipelineStepType.mediaOverlay => 'video_overlay',
            _ => 'single',
          };
          steps.add(ExecutionStep(action, [n]));
        }
      }
    }

    // Tag steps that belong to logic blocks with loop metadata.
    //
    // 逻辑块的全部执行语义都在这里「打标」，由 AppState._processPipelineTask 的
    // 展平段在真正执行前落地 —— 新增类型（分组 / 条件）与循环参数（区间 / 累积 /
    // 失败策略）只需在此处多拷几个字段，后端不需要任何改动。
    // [FIX C3] 原注释把展平写成 `AppState._expandLoopCalls`，该方法**并不存在**
    // （展平逻辑内联在 _processPipelineTask 里），会误导后续维护者。
    for (final step in steps) {
      final firstNode = step.nodes.first;
      final block = index.blockByNodeId[firstNode.id];
      // [FIX B6] 一个 ExecutionStep 只能套用**一个**逻辑块的参数。而 merged 步骤会把
      // 同一层级的多个 avProcess/subtitle/speed 节点合并成一步（见上方 levels→steps），
      // 若这些节点分属两个不同的逻辑块，validateGraph 是**不会报错**的（它只禁止
      // 「同一个节点同时属于两个块」）。结果是非首节点所属块的循环次数/条件/失败策略
      // 被静默丢弃。这里把冲突记下来，由 buildBackendCalls 写进 plan.warnings。
      final otherBlock = step.nodes
          .skip(1)
          .map((n) => index.blockByNodeId[n.id])
          .whereType<LogicBlock>()
          .where((b) => b.id != block?.id)
          .firstOrNull;
      if (otherBlock != null) {
        step.blockConflict = '步骤「${step.action}」的节点分散在逻辑块「'
            '${otherBlock.label(false)}」和「${block?.label(false) ?? "（无）"}」中，'
            '该步骤只会套用「${block?.label(false) ?? "（无）"}」的参数；'
            '请把这一步的节点放进同一个逻辑块';
      }
      if (block == null) continue;
      // effectiveCount：分组 / 条件块恒为 1；循环块按「固定次数」或「区间」折算。
      // 原实现直接读 params['count']，区间模式下会永远得到 10（或任何残留值）。
      step.loopCount = block.effectiveCount;
      step.loopMode = block.isRepeating ? block.params['mode'] as String? ?? 'all' : null;
      step.blockId = block.id; // [FIX B1] 展平阶段按块身份分组
      step.selection = block.type == LogicBlockType.selectiveLoop
          ? (block.params['selections'] as List?)
              ?.map((m) => m is Map ? m['nodeId'] as String? : null)
              .whereType<String>().toList() ?? const []
          : const [];
      step.accumulate = block.accumulate;
      step.errorPolicy = block.errorPolicy;
      step.retries = block.retries;
      step.loopIndexBase = block.isRepeating ? block.iterationBase : 1;
      step.loopIndexStep = block.isRepeating ? block.iterationStep : 1;
      if (block.type == LogicBlockType.condition) {
        step.condField = block.conditionField;
        step.condOp = block.conditionOp;
        step.condValue = block.conditionValue;
        step.condSkipWhenFalse = block.conditionSkipWhenFalse;
      }
    }

    // [FIX A1] 使能端求值：把逻辑门网络算成 0/1，0 的步骤在执行时被跳过。
    //
    // 在此之前逻辑门**完全不参与执行**（本文件只沿 data 连线建计划、resolvePlans 用
    // !isGate 把门整体剔除、AppState 只消费预构建的 pipelineCalls），于是画布上
    // 「恒 0 常用于禁用下游」「与门做条件」这些承诺全部落空。这里补上执行语义。
    //
    // 只影响「有控制线接到使能端」的步骤，且只有**明确算出 0** 才禁用 ——
    // 环路 / 悬空输入 / 未知门值一律 fail-open 按启用处理，不会因为一个说不清的
    // 门把用户原本正常的转码静默停掉（即：无门图的既有行为 100% 不变）。
    final planWarnings = <String>[];

    return ExecutionPlan(
        startNode: start, steps: steps, graph: graph, outputNode: output, warnings: planWarnings);
  }

  // ── 解析所有执行计划 ──

  static List<ExecutionPlan> resolvePlans(PipelineGraph graph) {
    if (validateGraph(graph).isNotEmpty) return [];
    final plans = <ExecutionPlan>[];
    final index = _GraphIndex(graph);
    // 逻辑门是控制流节点，不参与媒体数据流，不计入独立任务
    final dataNodes = graph.nodes.where((n) => !n.isGate).toList();
    final outputNodes = dataNodes.where((n) => n.type == PipelineStepType.output).toList();
    for (final start in dataNodes.where((n) => n.type == PipelineStepType.start)) {
      for (final output in outputNodes) {
        final plan = _buildPlanForOutput(graph, start, output, index);
        if (plan != null) plans.add(plan);
      }
    }
    return plans;
  }

  // ── 逻辑门（使能端）求值 ──
  //
  // [FIX A1] 三值逻辑：true / false / null(未知)。
  //   · 恒定门直接得值；时间触发器按当前系统时间判定；
  //   · 组合门用 Kleene 三值逻辑（AND 有 0 即 0、OR 有 1 即 1，其余含未知则未知）；
  //   · 普通节点的「状态输出」恒为 1 —— 与画布 tooltip「状态输出: 1 (成功)」一致；
  //   · 环路 / 悬空输入 / 未知门 → null（**fail-open**：按启用处理）。
  // 与编辑器 _gateOutputValue 的显示口径保持一致，避免"画布显示 0、执行却照跑"。

  /// 求一个逻辑门的输出值。null = 未知。
  static bool? _gateValue(_GraphIndex index, PipelineNode gate, Set<String> stack) {
    if (stack.contains(gate.id)) return null; // 环路 → 未知
    stack.add(gate.id);
    try {
      final g = gate.gate;
      if (g == null) return null;
      switch (g) {
        case LogicGateType.const1:
          return true;
        case LogicGateType.const0:
          return false;
        case LogicGateType.timeTrigger:
          return _evalTimeTrigger(gate);
        case LogicGateType.random:
          final chance = ((gate.params['probability'] as num?)?.toDouble() ?? 50).clamp(0, 100);
          return _hashPath(gate.id) % 100 < chance;
        case LogicGateType.filenameMatch:
          final text = (gate.params['text'] as String? ?? '').toLowerCase();
          final pattern = (gate.params['pattern'] as String? ?? '').toLowerCase();
          return text.isNotEmpty && pattern.isNotEmpty && text.contains(pattern);
        case LogicGateType.extensionMatch:
          final text = (gate.params['text'] as String? ?? '').toLowerCase();
          final pattern = (gate.params['pattern'] as String? ?? '').toLowerCase();
          return text.isNotEmpty && pattern.isNotEmpty && text.endsWith(pattern);
        case LogicGateType.and:
        case LogicGateType.nand:
        case LogicGateType.or:
        case LogicGateType.nor:
        case LogicGateType.not:
        case LogicGateType.xor:
        case LogicGateType.xnor:
          break; // 组合门：走下方按输入求值
      }

      final inputs = index.controlIncoming[gate.id] ?? const <PipelineConnection>[];
      if (inputs.isEmpty) return null; // 悬空输入 → 未知

      final values = <bool?>[];
      for (final c in inputs) {
        final src = index.nodesById[c.fromNodeId];
        values.add(src == null
            ? null
            : (src.isGate ? _gateValue(index, src, stack) : true));
      }
      final hasUnknown = values.contains(null);

      switch (g) {
        case LogicGateType.and:
          if (values.contains(false)) return false;
          return hasUnknown ? null : true;
        case LogicGateType.nand:
          if (values.contains(false)) return true;
          return hasUnknown ? null : false;
        case LogicGateType.or:
          if (values.contains(true)) return true;
          return hasUnknown ? null : false;
        case LogicGateType.nor:
          if (values.contains(true)) return false;
          return hasUnknown ? null : true;
        case LogicGateType.not:
          final v = values.first;
          return v == null ? null : !v;
        case LogicGateType.xor:
        case LogicGateType.xnor:
          if (hasUnknown) return null;
          final odd = values.where((v) => v == true).length.isOdd;
          return g == LogicGateType.xor ? odd : !odd;
        case LogicGateType.const1:
        case LogicGateType.const0:
        case LogicGateType.timeTrigger:
        case LogicGateType.random:
        case LogicGateType.filenameMatch:
        case LogicGateType.extensionMatch:
          return null; // 已在上方返回，这里仅为穷尽 switch
      }
    } finally {
      stack.remove(gate.id);
    }
  }

  static int _hashPath(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  /// 时间触发器判定，与编辑器 _timeTriggerValue 同款规则.
  /// 参数：tt_date(yyyy-MM-dd，空=每天) / tt_start(HH:mm) / tt_end(HH:mm，空=精确时刻)。
  static bool _evalTimeTrigger(PipelineNode gate) {
    final now = DateTime.now();
    final dateStr = (gate.params['tt_date'] as String?) ?? '';
    if (dateStr.isNotEmpty) {
      final today = '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      if (today != dateStr) return false;
    }
    final start = (gate.params['tt_start'] as String?) ?? '';
    if (start.isEmpty) return false;
    final s = _parseHM(start);
    final cur = now.hour * 60 + now.minute;
    final end = (gate.params['tt_end'] as String?) ?? '';
    if (end.isEmpty) return cur == s;
    final e = _parseHM(end);
    if (s <= e) return cur >= s && cur <= e;
    return cur >= s || cur <= e; // 跨天范围（如 22:00-06:00）
  }

  static int _parseHM(String hm) {
    final parts = hm.split(':');
    if (parts.length != 2) return -1;
    return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
  }

  /// 求某一步骤的使能状态（[FIX A1]）。
  ///
  /// 返回 false 表示「至少一个节点的使能端被逻辑门明确判为 0」→ 整步跳过；
  /// 返回 null 表示启用（没有使能连线 / 门值未知 / 有门给 1）。
  ///
  /// 为什么是「整步」而不是「单个节点」：执行链是单输入单输出的串行链，一个
  /// ExecutionStep 内的多个节点（merged）共享同一次 ffmpeg 调用，无法只跑一部分。
  static bool? _stepEnable(_GraphIndex index, ExecutionStep step) {
    var sawDisabled = false;
    for (final node in step.nodes) {
      final edges = index.controlIncoming[node.id] ?? const <PipelineConnection>[];
      if (edges.isEmpty) continue; // 悬空使能端 = 默认启用（与画布提示一致）
      // 多条控制线接同一个使能端：按「或」合并 —— 任一门给 1 即启用，
      // 全部为 0 才算禁用，出现未知值不会把已确定的 1 抹掉。
      var anyTrue = false;
      var allFalse = true;
      for (final e in edges) {
        final src = index.nodesById[e.fromNodeId];
        final v = src == null
            ? null
            : (src.isGate ? _gateValue(index, src, <String>{}) : true);
        if (v == true) anyTrue = true;
        if (v != false) allFalse = false;
      }
      if (!anyTrue && allFalse) sawDisabled = true;
    }
    return sawDisabled ? false : null;
  }

  // ── 逻辑块条件判定 ──

  /// 条件块（[LogicBlockType.condition]）的运行时判定。
  ///
  /// 只读取**无需解码媒体**的元数据：扩展名 / 文件名 / 文件大小 / 完整路径 /
  /// 所在目录 —— 宽高与时长要起 ffprobe 子进程，而此处是同步构建阶段。
  /// 字符串比较一律忽略大小写（`.MP4` 与 `mp4` 应当等价）；
  /// 数值比较（> < ≥ ≤）在任一操作数不是数字时判为 false。
  static bool _evalCondition(ExecutionStep step, String inputPath) {
    final field = step.condField;
    if (field == null) return true;

    final file = File(inputPath);
    final exists = file.existsSync();
    final name = inputPath.replaceAll('\\', '/').split('/').last;

    String actual = '';
    switch (field) {
      case LogicConditionField.extension:
        final dot = name.lastIndexOf('.');
        actual = dot >= 0 && dot < name.length - 1 ? name.substring(dot + 1) : '';
      case LogicConditionField.filename:
        actual = name;
      case LogicConditionField.fileSize:
        if (exists) {
          try {
            actual = '${file.lengthSync()}';
          } catch (_) {
            // 探测失败按 0 处理，绝不让条件判定把整个构建带崩
            actual = '0';
          }
        } else {
          actual = '0';
        }
      case LogicConditionField.inputPath:
        actual = inputPath;
      case LogicConditionField.parentDir:
        final norm = inputPath.replaceAll('\\', '/');
        final idx = norm.lastIndexOf('/');
        if (idx <= 0) {
          actual = '';
        } else {
          final parent = norm.substring(0, idx);
          final pIdx = parent.lastIndexOf('/');
          actual = pIdx >= 0 ? parent.substring(pIdx + 1) : parent;
        }
    }

    final expect = step.condValue.trim();
    final op = step.condOp ?? LogicConditionOp.eq;

    if (op == LogicConditionOp.gt ||
        op == LogicConditionOp.lt ||
        op == LogicConditionOp.ge ||
        op == LogicConditionOp.le) {
      final a = num.tryParse(actual);
      final b = num.tryParse(expect);
      if (a == null || b == null) return false;
      return switch (op) {
        LogicConditionOp.gt => a > b,
        LogicConditionOp.lt => a < b,
        LogicConditionOp.ge => a >= b,
        LogicConditionOp.le => a <= b,
        _ => false,
      };
    }

    final a = actual.toLowerCase();
    final b = expect.toLowerCase();
    return switch (op) {
      LogicConditionOp.eq => a == b,
      LogicConditionOp.ne => a != b,
      LogicConditionOp.contains => b.isEmpty || a.contains(b),
      LogicConditionOp.startsWith => b.isEmpty || a.startsWith(b),
      LogicConditionOp.endsWith => b.isEmpty || a.endsWith(b),
      _ => true,
    };
  }

  static bool _hasVideoConversion(ExecutionStep step) => step.nodes.any(
    (node) => node.type == PipelineStepType.avProcess ||
        (node.type == PipelineStepType.mediaConvert &&
            node.mediaKind == MediaType.video),
  );

  // ── 将执行计划转为后端调用 ──

  /// 将执行计划转为后端调用。
  /// 返回 null 表示计划构建失败（遇到未知/不支持的节点类型），调用方必须终止
  /// 该任务；返回空列表表示图中无实际处理步骤（仅 源文件→输出），由调用方兜底。
  static List<BackendCall>? buildBackendCalls(
      ExecutionPlan plan, String inputPath, String outputPath) {
    final index = _GraphIndex(plan.graph);
    final calls = <BackendCall>[];
    final tempFiles = <String>[];
    final stepCallRanges = <(int, int, ExecutionStep)>[];
    // 收集本次构建的非致命告警，调用方可通过 plan.warnings 读取。
    // 起点是 _buildPlanForOutput 已经收集的（逻辑块冲突 / 使能端被禁用等）。
    final warnings = <String>[...plan.warnings];

    /// 统一的失败出口：**必须**先把告警写回 plan 再返回 null。
    ///
    /// [FIX] 原实现只在成功路径上 `plan.warnings..clear()..addAll(warnings)`，
    /// 而条件「中止任务」与未知节点这两条 return null 之前 add 的告警从未回传 ——
    /// 调用方 _addTasksFromGraph 读到空列表，只能把原因笼统显示成
    /// 「（可能包含不支持的节点类型）」，用户永远看不到真正的原因。
    List<BackendCall>? fail(String reason) {
      if (reason.isNotEmpty) warnings.add(reason);
      plan.warnings
        ..clear()
        ..addAll(warnings);
      return null;
    }
    final validationErrors = validateGraph(plan.graph);
    if (validationErrors.isNotEmpty) return fail(validationErrors.join("; "));
    // Plans can outlive a catalog/settings change; snapshots cannot waive live rules.
    for (final connection in plan.graph.connections) {
      final from = index.nodesById[connection.fromNodeId];
      final to = index.nodesById[connection.toNodeId];
      if (from == null || to == null) return fail('Connection endpoint not found');
      final restriction = GraphConnectionPolicy.restrictionError(from, to);
      if (restriction != null) return fail(restriction);
    }
    // Keep user-visible frame output naming stable; intermediates belong to
    // this build, even when the same plan is queued repeatedly.
    final outputSalt = _stableHash('${plan.outputNode?.id ?? ''}\u0000$outputPath');
    final tmpSalt = '${const Uuid().v4()}_${++_buildSequence}';

    var currentInput = inputPath;
    final finalMedia = plan.steps.isEmpty
        ? plan.startNode.outputType
        : plan.steps.last.nodes.last.outputType ?? plan.startNode.outputType;
    final compressionFormat = plan.steps.any(
          (step) => step.action == 'media_compress',
        ) &&
        finalMedia == MediaType.video
        ? plan.outputNode?.params['format'] as String?
        : null;

    for (var i = 0; i < plan.steps.length; i++) {
      final step = plan.steps[i];
      if (step.nodes.length > 1 && step.nodes.any((node) => _newMediaNodes.contains(node.type))) {
        return fail('新增媒体节点不能与其他操作并行');
      }
      final isLast = i == plan.steps.length - 1;

      // [FIX A1] 使能端：逻辑门判为 0 的步骤整步跳过（见 _stepEnable）。
      // 末步是写最终产物的那一步，跳过它等于任务没有产物 —— 与其静默产出
      // 一个"没跑任何处理"的结果，不如直接让构建失败并把原因告诉用户。
      step.gateEnabled = _stepEnable(index, step);
      if (step.enabled == false || step.gateEnabled == false) {
        if (isLast) {
          return fail('最后一个处理步骤「${step.action}」被逻辑门禁用（使能端 = 0），'
              '任务不会有任何产物。请检查该步骤的使能连线，或断开它');
        }
        warnings.add('步骤「${step.action}」被逻辑门禁用（使能端 = 0），已跳过');
        continue;
      }
      // [FIX B6] 跨逻辑块的合并步骤：块参数只套用了首节点所属的那一个，必须让用户知道
      if (step.blockConflict != null) warnings.add(step.blockConflict!);
      // selectiveLoop 'manual'：只执行手动勾选的子节点；跳过时保持输入/输出链不变。
      // 末步（接入最终输出）始终执行，避免最终产物链路断裂。
      // 'random' 在编辑器侧已被标注为「暂等同全部执行」——此处不做随机抽样，
      // 因为随机跳过会打断框内多节点之间的输入/输出链（下游节点拿不到上一节点
      // 的产物路径）。要真正实现需先让每个节点各自独立成链路，属独立课题。
      if (step.loopMode == 'manual' && step.selection.isNotEmpty) {
        final run = step.nodes.any((n) => step.selection.contains(n.id));
        if (!run) {
          if (isLast) {
            warnings.add('选择性循环「手动选择」未勾选最后一个处理步骤，'
                '但该步骤不会被跳过（末步跳过等于任务没有产物）');
          } else {
            continue;
          }
        }
      }
      // 条件块：按**任务的源输入文件**属性判定。
      // 只使用扩展名 / 文件名 / 大小 / 路径 —— 全部同步可得；宽高与时长需要起
      // ffprobe 子进程，而这里（以及整个展平阶段）是同步的。
      //
      // [FIX B2] 判定对象必须是 inputPath（源文件），**不是 currentInput**。
      // 原实现传 currentInput，而从第 2 个处理步骤起它就是 _tempPath() 产出的
      // <systemTemp>/ffmpegpp_work_XXXXXX/ffmpegpp_<hash>_<base>_stepN.<ext>：
      //   · 「所在目录」比的是随机临时目录名   → 永远不成立
      //   · 「文件名 等于 xxx.mp4」比的是带 hash 前后缀的临时名 → 永远不成立
      //   · 「完整路径 包含 …」「文件大小」同样落在临时产物上
      // 也就是说不包住第一个处理步骤的条件块，规则基本恒为 false —— 而
      // 属性面板写的是「按输入文件的属性决定是否执行框内操作」。
      // 条件在构建期静态求值一次，源文件是唯一合理的判定对象。
      //
      // 与 manual 一致地对末步豁免：末步是真正写最终产物的那一步，跳过它等于
      // 任务没有产物（该豁免会在下方写入 plan.warnings，避免静默失效）。
      if (step.condField != null) {
        if (isLast) {
          warnings.add('条件块包含了最后一个处理步骤，该步骤不会被跳过'
              '（末步跳过等于任务没有产物）；条件「${step.condValue}」对它不生效');
        } else if (!_evalCondition(step, inputPath)) {
          if (step.condSkipWhenFalse) {
            continue; // 跳过框内节点，链路照常往下走
          }
          return fail('条件不满足（${step.condValue}），已按「中止任务」策略终止: $inputPath');
        }
      }
      final inputExt = currentInput.split('.').last;
      var currentOutput = isLast ? outputPath : _tempPath(inputPath, i, inputExt, tmpSalt);
      // A requested video container belongs to the explicit conversion step.
      // Its intermediate must use that suffix before compression preserves it.
      if (!isLast && _hasVideoConversion(step) &&
          compressionFormat != null && compressionFormat != 'keep') {
        currentOutput = _tempPath(inputPath, i, compressionFormat, tmpSalt);
      } else if (!isLast &&
          _hasVideoConversion(step) &&
          plan.steps.any((candidate) => candidate.action == 'media_compress') &&
          finalMedia != MediaType.video) {
        // The video segment ends at an audio/image extraction; output.format
        // belongs to that later media, not this intermediate video. Matroska
        // safely carries common re-encoded H.264/AAC streams (including from
        // WebM sources) until the downstream media-type conversion.
        currentOutput = _tempPath(inputPath, i, 'mkv', tmpSalt);
      }

      final callsBeforeStep = calls.length;

      switch (step.action) {
        case '_plugin':
          if (step.nodes.length != 1) return fail('插件节点 v1 仅支持单节点串联');
          final node = step.nodes.single;
          if (node.type != PipelineStepType.plugin) return fail('插件步骤必须使用插件承载节点');
          final reason = node.pluginUnavailableReason;
          if (reason != null) return fail(reason);
          final definition = node.pluginDefinition!;
          if (!definition.isLogic && ((index.controlIncoming[node.id]?.isNotEmpty ?? false) ||
              (index.outgoing[node.id]?.any((connection) => connection.kind == 'control') ?? false))) {
            return fail('插件节点未声明 IsLogic 控制能力');
          }
          if (definition.inputCount != 1 || definition.outputCount != 1) {
            return fail('插件节点 v1 只支持一个数据输入和一个数据输出');
          }
          final upstreamId = index.dataIncoming[node.id]?.firstOrNull?.fromNodeId;
          final inputMedia = index.nodesById[upstreamId]?.outputType ?? plan.startNode.outputType;
          if (inputMedia == null || !definition.inputTypes.contains(inputMedia.name)) {
            return fail('插件节点输入媒体类型不兼容');
          }
          Map<String, dynamic> values;
          try {
            values = node.validatedPluginValues();
          } on FormatException catch (error) {
            return fail(error.message);
          }
          if (!isLast && definition.outputType != inputMedia.name) {
            currentOutput = _tempPath(
              inputPath, i, _pluginMediaExtension(definition.outputType), tmpSalt,
            );
          }
          calls.add(BackendCall(action: '_plugin', params: {
            'input': currentInput,
            'output': currentOutput,
            'plugin': PipelineNode.deepCopyMap(node.pluginEnvelope),
            'values': PipelineNode.deepCopyMap(values),
            'media_type': inputMedia.name,
            'input_media_type': inputMedia.name,
            'output_media_type': definition.outputType,
          }));
          break;
        case 'merged':
          final avNodes = step.nodes.where((n) => n.type == PipelineStepType.avProcess).toList();
          final subNodes = step.nodes.where((n) => n.type == PipelineStepType.subtitle).toList();
          final speedNodes = step.nodes.where((n) => n.type == PipelineStepType.speed).toList();

          final speedFilters = speedNodes.isNotEmpty ? _speedFilters(_effectiveSpeed(speedNodes.first.params)) : null;

          if (subNodes.isNotEmpty) {
            final avOpts = avNodes.isNotEmpty ? _avOptions(avNodes.first) : _defaultAvOptions();
            if (speedFilters != null) {
              avOpts['vf_filters'] = [
                ...?avOpts['vf_filters'] as List?, speedFilters.$1,
              ];
              avOpts['af_filters'] = [speedFilters.$2];
            }
            calls.add(BackendCall(
              action: 'subtitle',
              params: {
                'input': currentInput,
                'output': currentOutput,
                'subtitle_options': _subtitleOptions(subNodes.first),
                'video_options': avOpts,
              },
            ));
          } else if (avNodes.isNotEmpty) {
            final opts = _avOptions(avNodes.first);
            if (speedFilters != null) {
              opts['vf_filters'] = [
                ...?opts['vf_filters'] as List?, speedFilters.$1,
              ];
              opts['af_filters'] = [speedFilters.$2];
            }
            calls.add(BackendCall(
              action: 'transcode',
              params: {'input': currentInput, 'output': currentOutput, 'options': opts},
            ));
          } else if (speedNodes.isNotEmpty) {
            final opts = _defaultAvOptions();
            opts['vf_filters'] = [speedFilters!.$1];
            opts['af_filters'] = [speedFilters.$2];
            calls.add(BackendCall(
              action: 'transcode',
              params: {'input': currentInput, 'output': currentOutput, 'options': opts},
            ));
          }
          break;

        case 'clip':
          final node = step.nodes.first;
          final opts = <String, dynamic>{
            'video_codec': 'copy', 'audio_codec': 'copy', 'overwrite': true,
          };
          final p = node.params;
          if (p['start_time'] != null) opts['start_time'] = (p['start_time'] as num).toDouble();
          if (p['end_time'] != null) opts['end_time'] = (p['end_time'] as num).toDouble();
          calls.add(BackendCall(
            action: 'transcode',
            params: {'input': currentInput, 'output': currentOutput, 'options': opts},
          ));
          break;

        case 'frame':
          final node = step.nodes.first;
          final p = node.params;
          final fmt = p['output_format'] as String? ?? 'png';
          final mode = p['extract_mode'] as String? ?? 'single';
          final baseName = isLast
              ? outputPath.replaceAll(RegExp(r'\.[^.]+$'), '')
              : '${outputPath.replaceAll(RegExp(r'\.[^.]+$'), '')}_step$i';
          // Only intermediate frame directories get a fresh build identity.
          // Final frame outputs retain their previous public name.
          final framesDir = '${baseName}_frames_${isLast ? outputSalt : tmpSalt}';

          if (mode == 'single') {
            final time = (p['time'] as num?)?.toDouble() ?? 0;
            final outPath = isLast
                ? outputPath.replaceAll(RegExp(r'\.[^.]+$'), '.$fmt')
                : _tempPath(inputPath, i, fmt, tmpSalt);
            if (!isLast) tempFiles.add(outPath);
            calls.add(BackendCall(
              action: 'extract_frame',
              params: {'input': currentInput, 'output': outPath, 'time': time},
            ));
            currentOutput = outPath;  // 链到实际输出文件
          } else if (mode == 'range') {
            final rs = (p['range_start'] as num?)?.toDouble() ?? 0;
            final re = (p['range_end'] as num?)?.toDouble();
            final fps = (p['fps_rate'] as num?)?.toDouble() ?? 1.0;
            calls.add(BackendCall(
              action: 'extract_frames_range',
              params: {
                'input': currentInput, 'output_dir': framesDir,
                'start_time': rs, 'fps': fps, 'format': fmt,
                'end_time': ?re,
              },
            ));
            currentOutput = framesDir;  // 输出为目录，链到目录而非未创建的文件路径
            if (!isLast) tempFiles.add(framesDir);
          } else {
            final fps = (p['fps_rate'] as num?)?.toDouble() ?? 1.0;
            calls.add(BackendCall(
              action: 'extract_frames_all',
              params: {
                'input': currentInput, 'output_dir': framesDir,
                'fps': fps, 'format': fmt,
              },
            ));
            currentOutput = framesDir;  // 输出为目录，链到目录而非未创建的文件路径
            if (!isLast) tempFiles.add(framesDir);
          }
          break;

        case 'single':
          final node = step.nodes.first;
          if (node.type == PipelineStepType.avProcess ||
              // 通用「格式转换」选视频时与 avProcess 同参同链路（复用 _avOptions）
              (node.type == PipelineStepType.mediaConvert && node.mediaKind == MediaType.video)) {
            calls.add(BackendCall(
              action: 'transcode',
              params: {'input': currentInput, 'output': currentOutput, 'options': _avOptions(node)},
            ));
          } else if (node.type == PipelineStepType.subtitle) {
            calls.add(BackendCall(
              action: 'subtitle',
              params: {
                'input': currentInput, 'output': currentOutput,
                'subtitle_options': _subtitleOptions(node),
                'video_options': _defaultAvOptions(),
              },
            ));
          } else if (node.type == PipelineStepType.speed) {
            final sf = _speedFilters(_effectiveSpeed(node.params));
            final opts = _defaultAvOptions();
            opts['vf_filters'] = [sf.$1];
            opts['af_filters'] = [sf.$2];
            calls.add(BackendCall(
              action: 'transcode',
              params: {'input': currentInput, 'output': currentOutput, 'options': opts},
            ));
          } else {
            // 走到了 'single' 但节点类型不在上面三种之内 —— 说明这是未知/不支持的
            // 节点类型（PipelineStepType.unknown 会被 action 映射降级为 'single'）。
            // 绝不能静默跳过：必须让调用方知道执行计划构建失败，
            // 否则下游会把「预期存在的中间文件」当作已生成继续执行（H-2）。
            return fail('遇到未知/不支持的节点类型，无法构建执行计划');
          }
          break;

        case 'audio_spectrum':
        case 'audio_waveform':
          final node = step.nodes.first;
          final visualization = AudioVisualization.fromParams(node.params);
          final outPath = isLast
              ? AudioVisualization.withExtension(outputPath, visualization.format)
              : _tempPath(inputPath, i, visualization.format, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(action: step.action, params: {
            'input': currentInput,
            'output': outPath,
            'width': visualization.width,
            'height': visualization.height,
            'output_format': visualization.format,
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_reverse':
        case 'audio_equalizer':
          final ext = (isLast ? outputPath : currentInput).split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput,
            'output': outPath,
            'options': {
              'video_codec': 'none',
              'audio_codec': _codecForFormat[ext] ?? 'aac',
              'af_filters': step.action == 'audio_reverse'
                  ? ['areverse', 'asetpts=PTS-STARTPTS']
                  : _audioEqualizerFilters(step.nodes.first.params),
              'overwrite': true,
            },
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'video_reverse':
          calls.add(BackendCall(action: 'video_reverse', params: {
            'input': currentInput,
            'output': currentOutput,
            'options': videoOptionsForPath(currentOutput)
              ..['vf_filters'] = ['reverse', 'setpts=PTS-STARTPTS']
              ..['af_filters'] = ['areverse', 'asetpts=PTS-STARTPTS'],
          }));
          break;

        case 'video_fade':
          final p = step.nodes.first.params;
          // The current intermediate may have been clipped or retimed. Resolve
          // the automatic fade-out position from that file at execution time.
          calls.add(BackendCall(action: 'video_fade', params: {
            'input': currentInput,
            'output': currentOutput,
            'fade_in': AudioVisualization.number(p['fade_in'], 0, 60, 2),
            'fade_out': AudioVisualization.number(p['fade_out'], 0, 60, 2),
            'fade_out_start': AudioVisualization.number(p['fade_out_start'], 0, 86400, 0),
            'options': videoOptionsForPath(currentOutput),
          }));
          break;

        case 'image_convert':
          final node = step.nodes.first;
          final outFmt = node.params['output_format'] as String? ?? 'png';
          final quality = (node.params['quality'] as num?)?.toInt() ?? 95;
          final outPath = isLast
              ? outputPath.replaceAll(RegExp(r'\.[^.]+$'), '.$outFmt')
              : _tempPath(inputPath, i, outFmt, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_convert',
            params: {'input': currentInput, 'output': outPath, 'quality': quality},
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_crop':
          final node = step.nodes.first;
          final cp = node.params;
          final cropX = (cp['crop_x'] as num?)?.toInt() ?? 0;
          final cropY = (cp['crop_y'] as num?)?.toInt() ?? 0;
          final cropW = (cp['crop_w'] as num?)?.toInt() ?? 0;
          final cropH = (cp['crop_h'] as num?)?.toInt() ?? 0;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_crop',
            params: {
              'input': currentInput,
              'output': outPath,
              'crop_x': cropX,
              'crop_y': cropY,
              'crop_w': cropW,
              'crop_h': cropH,
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'video_crop':
          final node = step.nodes.first;
          final cp = node.params;
          final cropX = (cp['crop_x'] as num?)?.toInt() ?? 0;
          final cropY = (cp['crop_y'] as num?)?.toInt() ?? 0;
          final cropW = (cp['crop_w'] as num?)?.toInt() ?? 0;
          final cropH = (cp['crop_h'] as num?)?.toInt() ?? 0;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'video_crop',
            params: {
              'input': currentInput,
              'output': outPath,
              'crop_x': cropX,
              'crop_y': cropY,
              'crop_w': cropW,
              'crop_h': cropH,
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_rotate':
          final node = step.nodes.first;
          final p = node.params;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_rotate',
            params: {
              'input': currentInput,
              'output': outPath,
              if (p['angle'] != null) 'angle': p['angle'],
              if (p['rotate_mode'] != null) 'rotate_mode': p['rotate_mode'],
              if (p['random_min'] != null) 'random_min': p['random_min'],
              if (p['random_max'] != null) 'random_max': p['random_max'],
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_scale':
          final node = step.nodes.first;
          final p = node.params;
          if (p['scale_mode'] == 'absolute') {
            final width = p['target_w'];
            final height = p['target_h'];
            final hasWidth = width is num && width.isFinite && width >= 1;
            final hasHeight = height is num && height.isFinite && height >= 1;
            if (!hasWidth && !hasHeight) {
              return fail('图片绝对缩放缺少有效目标尺寸');
            }
            if ((width != null && (!hasWidth)) ||
                (height != null && (!hasHeight))) {
              return fail('图片绝对缩放目标尺寸必须为正数');
            }
            if (!const {'contain', 'cover', 'fill', 'inside', 'outside'}
                .contains(p['fit'] ?? 'contain')) {
              return fail('图片绝对缩放 fit 无效');
            }
          }
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_scale',
            params: {
              'input': currentInput,
              'output': outPath,
              if (p['target_w'] != null) 'target_w': p['target_w'],
              if (p['target_h'] != null) 'target_h': p['target_h'],
              if (p['fit'] != null) 'fit': p['fit'],
              if (p['scale_factor'] != null) 'scale_factor': p['scale_factor'],
              if (p['scale_mode'] != null) 'scale_mode': p['scale_mode'],
              if (p['random_min'] != null) 'random_min': p['random_min'],
              if (p['random_max'] != null) 'random_max': p['random_max'],
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_brightness':
          final node = step.nodes.first;
          final p = node.params;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_brightness',
            params: {
              'input': currentInput,
              'output': outPath,
              if (p['brightness'] != null) 'brightness': p['brightness'],
              if (p['brightness_mode'] != null) 'brightness_mode': p['brightness_mode'],
              if (p['range_min'] != null) 'range_min': p['range_min'],
              if (p['range_max'] != null) 'range_max': p['range_max'],
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_noise':
          final node = step.nodes.first;
          final p = node.params;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_noise',
            params: {
              'input': currentInput,
              'output': outPath,
              if (p['noise_strength'] != null) 'noise_strength': p['noise_strength'],
              if (p['noise_type'] != null) 'noise_type': p['noise_type'],
              if (p['noise_mode'] != null) 'noise_mode': p['noise_mode'],
              if (p['random_min'] != null) 'random_min': p['random_min'],
              if (p['random_max'] != null) 'random_max': p['random_max'],
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_sharpen':
          final node = step.nodes.first;
          final p = node.params;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_sharpen',
            params: {
              'input': currentInput,
              'output': outPath,
              if (p['sharpen_strength'] != null) 'sharpen_strength': p['sharpen_strength'],
              if (p['sharpen_mode'] != null) 'sharpen_mode': p['sharpen_mode'],
              if (p['random_min'] != null) 'random_min': p['random_min'],
              if (p['random_max'] != null) 'random_max': p['random_max'],
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_denoise':
          final node = step.nodes.first;
          final p = node.params;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_denoise',
            params: {
              'input': currentInput,
              'output': outPath,
              if (p['denoise_method'] != null) 'denoise_method': p['denoise_method'],
              if (p['denoise_strength'] != null) 'denoise_strength': p['denoise_strength'],
              if (p['denoise_mode'] != null) 'denoise_mode': p['denoise_mode'],
              if (p['random_min'] != null) 'random_min': p['random_min'],
              if (p['random_max'] != null) 'random_max': p['random_max'],
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'image_channel_extract':
          final node = step.nodes.first;
          final p = node.params;
          final ext = currentInput.split('.').last;
          final outPath = isLast
              ? outputPath
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_channel_extract',
            params: {
              'input': currentInput,
              'output': outPath,
              if (p['channel'] != null) 'channel': p['channel'],
              if (p['extract_method'] != null) 'extract_method': p['extract_method'],
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 扩展节点：视频滤镜 / 画面变换 / 画面叠加 ──
        // 统一走后端 transcode 的 vf_filters 通道（与 speed 节点同机制），
        // 由后端负责编码器/GPU/pix_fmt 解析，前端只产出滤镜串。
        case 'video_filter':
          final node = step.nodes.first;
          final ext = currentInput.split('.').last;
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': _defaultAvOptions()..['vf_filters'] = [_videoFilterChain(node)],
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'video_geometry':
          final node = step.nodes.first;
          final ext = currentInput.split('.').last;
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': _defaultAvOptions()..['vf_filters'] = [_videoGeometryChain(node)],
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'video_overlay':
          final node = step.nodes.first;
          final ext = currentInput.split('.').last;
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          final overlayPath = (node.params['overlay_path'] as String? ?? '').trim();
          final overlayChain = _videoOverlayChain(node);
          // 未选素材时该节点在链路上跳过：保持输入/输出链不变，不产生空转命令
          if (overlayChain == null || overlayPath.isEmpty) continue;
          if (!isLast) tempFiles.add(outPath);
          // overlay_input 必须显式传给后端，否则滤镜图引用 [1:v] 时输入不存在（C-1）
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': _defaultAvOptions()
              ..['overlay_input'] = overlayPath
              ..['vf_filters'] = [overlayChain],
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 扩展节点：图片调整（色彩/伽马）──
        // 与 image_* 系列一致，由 Dart 端 _runXxx 直接跑 ffmpeg。
        case 'image_adjust':
          final node = step.nodes.first;
          final ext = currentInput.split('.').last;
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_adjust',
            params: {
              'input': currentInput, 'output': outPath,
              'saturation': node.params['saturation'] ?? 1.0,
              'gamma': node.params['gamma'] ?? 1.0,
              'contrast': node.params['contrast'] ?? 1.0,
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // Preserve the actual upstream format, including intermediate conversions.
        // Output-node defaults must never turn compression into a conversion.
        case 'media_compress':
          final node = step.nodes.single;
          final media = node.mediaKind;
          if (media == null) return fail('体积压缩: 请先选择媒体类型');
          final level = node.params['level'] ?? 'balanced';
          if (!mediaCompressionLevels.contains(level)) {
            return fail('体积压缩: 压缩程度必须为 light / balanced / strong');
          }
          final ext = _fileExtension(currentInput);
          if (ext.isEmpty) {
            return fail('体积压缩: 输入文件缺少扩展名，无法保持原格式');
          }
          final outPath = isLast
              ? AudioVisualization.withExtension(outputPath, ext)
              : _tempPath(inputPath, i, ext, tmpSalt);
          if (outPath == currentInput) {
            return fail('体积压缩: 输出路径不能覆盖当前输入文件');
          }
          if (isLast && outPath != outputPath) {
            warnings.add('体积压缩保持输入格式，输出扩展名已改为 .$ext');
          }
          if (!isLast) tempFiles.add(outPath);
          calls.add(
            BackendCall(
              action: 'media_compress',
              params: {
                'input': currentInput,
                'output': outPath,
                'level': level,
                'media_type': media.name,
              },
            ),
          );
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 图片压缩（复用 Dart 端 image_convert 执行器）──
        // 与图片转换共用同一套质量语义：JPEG 用 -q:v（quality 0→最差，100→最佳），
        // WebP 用 -quality，PNG 无质量参数（下面会给出告警，避免"压了但没变化"
        // 被误认为节点失效）。format=keep 时沿用源文件扩展名，保持容器不变。
        case 'image_compress':
          final node = step.nodes.first;
          final p = node.params;
          final srcExt = currentInput.split('.').last.toLowerCase();
          final requested = (p['output_format'] as String? ?? 'keep').toLowerCase();
          // keep：沿用源后缀（.jpeg 就保持 .jpeg，避免输出路径与实际文件不一致）；
          // 显式格式：jpeg/jpg 统一写成 .jpg（_runImageConvert 两者都识别）。
          final String outExt;
          if (requested == 'keep') {
            outExt = (srcExt == 'jpeg' || srcExt == 'jpg' || srcExt == 'webp' || srcExt == 'png')
                ? srcExt
                : 'jpg';
          } else {
            outExt = requested == 'jpeg' ? 'jpg' : requested;
          }
          final quality = ((p['quality'] as num?)?.toInt() ?? 75).clamp(1, 100);
          if (outExt == 'png') {
            warnings.add('图片压缩：PNG 是无损格式，质量参数对它无效（仅 JPEG/WebP 生效）；'
                '需要靠质量压缩时请选择 JPEG 或 WebP');
          }
          final outPath = isLast
              ? outputPath.replaceAll(RegExp(r'\.[^.]+$'), '.$outExt')
              : _tempPath(inputPath, i, outExt, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(
            action: 'image_compress',
            params: {
              'input': currentInput,
              'output': outPath,
              'quality': quality,
            },
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_convert':
          final node = step.nodes.first;
          final p = node.params;
          final rawCodec = p['audio_codec'] as String? ?? 'aac';
          final rawFmt = p['output_format'] as String? ?? 'm4a';
          final codec = rawCodec;
          final outFmt = rawFmt;
          final sr = p['sample_rate'] as String? ?? 'keep';
          final outPath = isLast
              ? outputPath.replaceAll(RegExp(r'\.[^.]+$'), '.$outFmt')
              : _tempPath(inputPath, i, outFmt, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final opts = <String, dynamic>{
            'video_codec': 'none',
            'audio_codec': codec,
            'overwrite': true,
          };
          if (codec != 'flac' && codec != 'pcm_s16le') {
            final bitrateVal = p['audio_bitrate'];
            if (bitrateVal != null) {
              opts['audio_bitrate'] = (bitrateVal as num).toInt();
            }
          }
          if (sr != 'keep') { final v = int.tryParse(sr); if (v != null) opts['sample_rate'] = v; }
          calls.add(BackendCall(
            action: 'transcode',
            params: {'input': currentInput, 'output': outPath, 'options': opts},
          ));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'extract_audio':
          final node = step.nodes.first;
          final p = node.params;
          final rawCodec = p['audio_codec'] as String? ?? 'copy';
          final rawFmt = p['output_format'] as String? ?? 'm4a';
          final mode = p['extract_mode'] as String? ?? 'full';
          final codec = rawCodec;
          final outFmt = rawFmt;
          final outPath = isLast
              ? outputPath.replaceAll(RegExp(r'\.[^.]+$'), '.$outFmt')
              : _tempPath(inputPath, i, outFmt, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final eaParams = <String, dynamic>{
            'input': currentInput,
            'output': outPath,
            'audio_codec': codec,
          };
          if (mode == 'clip') {
            final stRaw = p['start_time'];
            final etRaw = p['end_time'];
            if (stRaw is num) {
              eaParams['start_time'] = stRaw.toDouble();
            } else if (stRaw is String && stRaw.isNotEmpty) {
              final parsed = _parseTimeStr(stRaw);
              if (parsed != null) eaParams['start_time'] = parsed;
            }
            if (etRaw is num) {
              eaParams['end_time'] = etRaw.toDouble();
            } else if (etRaw is String && etRaw.isNotEmpty) {
              final parsed = _parseTimeStr(etRaw);
              if (parsed != null) eaParams['end_time'] = parsed;
            }
          }
          calls.add(BackendCall(action: 'extract_audio', params: eaParams));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_quality':
          final node = step.nodes.first;
          final p = node.params;
          final sr = p['sample_rate'] as String? ?? 'keep';
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final opts = <String, dynamic>{'video_codec': 'none', 'audio_codec': 'copy', 'overwrite': true};
          final bitrateVal = p['audio_bitrate'];
          final brNum = (bitrateVal as num?)?.toInt();
          if (brNum != null && brNum > 0) {
            opts['audio_codec'] = _codecForFormat[ext] ?? 'aac';
            opts['audio_bitrate'] = brNum;
          }
          if (sr != 'keep') {
            // 采样率非法（非数字）时不要静默生成 `-c:a copy` 降级命令，
            // 否则含视频流的输入会被 `-c:v none` 直接丢视频（L-2）。
            final v = int.tryParse(sr);
            if (v == null || v <= 0) {
              warnings.add('音质调整：非法采样率 "$sr"，已忽略该项设置');
            } else {
              opts['audio_codec'] = _codecForFormat[ext] ?? 'aac';
              opts['sample_rate'] = v;
            }
          }
          calls.add(BackendCall(action: 'transcode', params: {'input': currentInput, 'output': outPath, 'options': opts}));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_speed':
          final node = step.nodes.first;
          final tempo = (node.params['atempo'] as num?)?.toDouble() ?? 1.0;
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final filters = <String>[];
          // atempo 有效区间 [0.5, 2.0]；非法值（<=0 / NaN）直接回退 1.0，避免除零死循环
          var remaining = (tempo.isFinite && tempo > 0) ? tempo : 1.0;
          while (remaining > 2.0) { filters.add('atempo=2.0'); remaining /= 2.0; }
          while (remaining < 0.5) { filters.add('atempo=0.5'); remaining /= 0.5; }
          filters.add('atempo=$remaining');
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {'video_codec': 'none', 'audio_codec': _codecForFormat[ext] ?? 'aac', 'af_filters': [filters.join(',')], 'overwrite': true},
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_volume':
          final node = step.nodes.first;
          final db = (node.params['volume_db'] as num?)?.toDouble() ?? 0.0;
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {'video_codec': 'none', 'audio_codec': _codecForFormat[ext] ?? 'aac', 'af_filters': ['volume=${db}dB'], 'overwrite': true},
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_compressor':
          final node = step.nodes.first;
          final p = node.params;
          final threshold = (p['threshold'] as num?)?.toDouble() ?? -20.0;
          final ratio = (p['ratio'] as num?)?.toDouble() ?? 3.0;
          final attack = (p['attack'] as num?)?.toDouble() ?? 10.0;
          final release = (p['release'] as num?)?.toDouble() ?? 100.0;
          final makeup = (p['makeup'] as num?)?.toDouble() ?? 4.0;
          final knee = (p['knee'] as num?)?.toDouble() ?? 2.8;
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final filter = 'acompressor=threshold=${threshold}dB:ratio=$ratio:attack=$attack:release=$release:makeup=$makeup:knee=$knee';
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {'video_codec': 'none', 'audio_codec': _codecForFormat[ext] ?? 'aac', 'af_filters': [filter], 'overwrite': true},
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_fade':
          final node = step.nodes.first;
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final fadeFilters = _audioFadeFilters(node);
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {
              'video_codec': 'none',
              'audio_codec': _codecForFormat[ext] ?? 'aac',
              if (fadeFilters.isNotEmpty) 'af_filters': fadeFilters,
              'overwrite': true,
            },
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 响度标准化（EBU R128 / loudnorm）──
        // 后端 transcode 已支持 af_filters，直接下发 loudnorm 滤镜；
        // 单遍模式（默认）实时完成，不需要额外的测量步骤。
        case 'audio_normalize':
          final node = step.nodes.first;
          final p = node.params;
          final targetI = _clampD(p['target_i'], -70.0, -5.0, -16.0);
          final targetTp = _clampD(p['target_tp'], -9.0, 0.0, -1.5);
          final targetLra = _clampD(p['target_lra'], 1.0, 50.0, 11.0);
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final loudnorm = 'loudnorm=I=${targetI.toStringAsFixed(1)}'
              ':TP=${targetTp.toStringAsFixed(1)}'
              ':LRA=${targetLra.toStringAsFixed(1)}';
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {
              'video_codec': 'none',
              'audio_codec': _codecForFormat[ext] ?? 'aac',
              'af_filters': [loudnorm],
              'overwrite': true,
            },
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 音频噪声门（agate）──
        // 面板上的阈值用 dB 表达更直观，agate 的 threshold 却是 0~1 线性幅度，
        // 这里统一换算（dBFS → 线性），并对参数做范围钳制。
        case 'audio_noise_gate':
          final node = step.nodes.first;
          final p = node.params;
          final thresholdDb = _clampD(p['threshold_db'], -80.0, 0.0, -30.0);
          final linear = math.pow(10.0, thresholdDb / 20.0).toDouble().clamp(0.0001, 1.0);
          final ratio = _clampD(p['ratio'], 1.0, 20.0, 2.0);
          final attack = _clampD(p['attack'], 0.01, 2000.0, 20.0);
          final release = _clampD(p['release'], 0.01, 9000.0, 250.0);
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final gate = 'agate=threshold=${linear.toStringAsFixed(4)}'
              ':ratio=${ratio.toStringAsFixed(1)}'
              ':attack=${attack.toStringAsFixed(0)}'
              ':release=${release.toStringAsFixed(0)}';
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {
              'video_codec': 'none',
              'audio_codec': _codecForFormat[ext] ?? 'aac',
              'af_filters': [gate],
              'overwrite': true,
            },
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 视频帧率转换 ──
        // 后端 transcode 原生支持 options.framerate（输出 -r），
        // 比手拼 fps 滤镜更稳（VFR 源也能收敛到恒定帧率）。
        // 扩展名保持不变，音频直接 copy，避免额外音质损失。
        case 'video_frame_rate':
          final node = step.nodes.first;
          final p = node.params;
          final fps = _clampD(p['fps'], 1.0, 240.0, 30.0);
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final opts = _defaultAvOptions()
            ..['framerate'] = fps
            ..['audio_codec'] = 'copy';
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': opts,
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 元数据删除（图片 / 音频 / 视频三合一）──
        // 走 C++ 原生 remove_metadata：stream copy 清空容器 tags + 章节，
        // 不重新编码，因此对三种媒体都无损、速度只受磁盘复制限制。
        case 'metadata_strip':
          final node = step.nodes.first;
          final p = node.params;
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(action: 'metadata_strip', params: {
            'input': currentInput, 'output': outPath,
            'keep_chapters': p['keep_chapters'] == true,
            'remove_cover': p['remove_cover'] == true,
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 音频降噪（afftdn）──
        // FFT 频域降噪：nr = 噪声衰减量(dB)，nf = 噪声底(dB)。
        case 'audio_denoise':
          final node = step.nodes.first;
          final p = node.params;
          final nr = _clampD(p['noise_reduction'], 0.01, 97.0, 12.0);
          final nf = _clampD(p['noise_floor'], -80.0, -20.0, -30.0);
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final filter =
              'afftdn=nr=${nr.toStringAsFixed(2)}:nf=${nf.toStringAsFixed(0)}';
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {
              'video_codec': 'none',
              'audio_codec': _codecForFormat[ext] ?? 'aac',
              'af_filters': [filter],
              'overwrite': true,
            },
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 首尾静音裁剪（silenceremove）──
        case 'audio_silence_trim':
          final node = step.nodes.first;
          final p = node.params;
          final mode = p['mode'] as String? ?? 'both';
          final threshold = _clampD(p['threshold_db'], -60.0, -20.0, -40.0);
          final minDur = _clampD(p['min_duration'], 0.0, 10.0, 0.1);
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final th = '${threshold.toStringAsFixed(1)}dB';
          final gap = minDur.toStringAsFixed(2);
          final parts = <String>[];
          if (mode != 'trailing') {
            parts
              ..add('start_periods=1')
              ..add('start_threshold=$th')
              ..add('start_silence=$gap');
          }
          if (mode != 'leading') {
            parts
              ..add('stop_periods=-1')
              ..add('stop_threshold=$th')
              ..add('stop_silence=$gap');
          }
          final filter = 'silenceremove=${parts.join(':')}';
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': {
              'video_codec': 'none',
              'audio_codec': _codecForFormat[ext] ?? 'aac',
              'af_filters': [filter],
              'overwrite': true,
            },
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        // ── 视频去隔行（yadif）──
        // mode: 0=每帧输出（send_frame），1=每场输出（send_field）；
        // parity: -1=自动，0=上场优先，1=下场优先。
        case 'video_deinterlace':
          final node = step.nodes.first;
          final p = node.params;
          final yadifMode = ((p['mode'] as num?)?.toInt() ?? 0).clamp(0, 1);
          final parity = ((p['parity'] as num?)?.toInt() ?? -1).clamp(-1, 1);
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          final filter = 'yadif=mode=$yadifMode:parity=$parity:deint=0';
          final opts = _defaultAvOptions()
            ..['audio_codec'] = 'copy'
            ..['vf_filters'] = [filter];
          calls.add(BackendCall(action: 'transcode', params: {
            'input': currentInput, 'output': outPath,
            'options': opts,
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'audio_metadata':
          final node = step.nodes.first;
          final p = node.params;
          final coverPath = p['cover_path'] as String? ?? '';
          final lyricsPath = p['lyrics_path'] as String? ?? '';
          final removeCover = p['remove_cover'] as bool? ?? false;
          final removeLyrics = p['remove_lyrics'] as bool? ?? false;
          final ext = currentInput.split('.').last.toLowerCase();
          final outPath = isLast ? outputPath : _tempPath(inputPath, i, ext, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          calls.add(BackendCall(action: 'audio_metadata', params: {
            'input': currentInput,
            'output': outPath,
            if (coverPath.isNotEmpty) 'cover_path': coverPath,
            if (lyricsPath.isNotEmpty) 'lyrics_path': lyricsPath,
            'remove_cover': removeCover,
            'remove_lyrics': removeLyrics,
          }));
          stepCallRanges.add((callsBeforeStep, calls.length, step));
          currentInput = outPath;
          continue;

        case 'concat':
          final node = step.nodes.first;
          final concatMode = node.params['mode'] as String? ?? 'copy';
          calls.add(BackendCall(
            action: 'concat',
            params: {
              'input': currentInput, 'output': currentOutput,
              'mode': concatMode,
              // reencode 模式不带 options 时后端会静默退回 -c copy，这里补默认编码参数
              if (concatMode != 'copy')
                'options': {'video_codec': 'h264', 'audio_codec': 'aac', 'overwrite': true},
            },
          ));
          break;

        case 'image_sequence':
          final node = step.nodes.first;
          final fmt = node.params['output_format'] as String? ?? 'mp4';
          final outPath = isLast
              ? outputPath.replaceAll(RegExp(r'\.[^.]+$'), '.$fmt')
              : _tempPath(inputPath, i, fmt, tmpSalt);
          if (!isLast) tempFiles.add(outPath);
          currentOutput = outPath;  // 链到实际输出文件
          calls.add(BackendCall(
            action: 'image_sequence',
            params: {
              'input': currentInput, 'output': outPath,
              'framerate': (node.params['framerate'] as num?)?.toDouble() ?? 30.0,
              // 后端从 params.options 读取编码参数（video_codec 放顶层会被忽略）
              'options': {
                'video_codec': node.params['video_codec'] as String? ?? 'h264',
                'gpu': 'CPU',
              },
            },
          ));
          break;

        default:
          // _buildPlanForOutput 的 `_ => 'single'` 兜底会把未知类型映射为 'single'，
          // 这里再兜一层：任何未识别的 action 都视为构建失败，
          // 不再静默产出空链路让下游误以为中间文件已生成（H-2）。
          return fail('无法识别的步骤动作「${step.action}」，请检查该节点类型');
      }

      if (!isLast) tempFiles.add(currentOutput);
      // Record the range of calls generated by this step
      stepCallRanges.add((callsBeforeStep, calls.length, step));

      currentInput = currentOutput;
    }

    // Failure policies and iteration bases also apply to a single execution.
    for (final (start, end, step) in stepCallRanges) {
      for (var ci = start; ci < end; ci++) {
        calls[ci].loopCount = step.loopCount;
        calls[ci].loopMode = step.loopMode;
        // 展平阶段（AppState._processPipelineTask 的展平段）要用的循环参数一并下发
        calls[ci].accumulate = step.accumulate;
        calls[ci].errorPolicy = step.errorPolicy;
        calls[ci].retries = step.retries;
        calls[ci].loopIndexBase = step.loopIndexBase;
        calls[ci].loopIndexStep = step.loopIndexStep;
        calls[ci].blockId = step.blockId; // [FIX B1]
      }
    }

    // Each compiled branch has its own identities even when paths are shared.
    // AppState rewrites these identities for each expanded loop iteration.
    final branchId = '${plan.startNode.id}:${plan.outputNode?.id ?? outputSalt}';
    for (var ci = 0; ci < calls.length; ci++) {
      calls[ci].producerId = '$branchId:call:$ci';
      calls[ci].dependencyIds = ci == 0 ? const [] : [calls[ci - 1].producerId!];
      calls[ci].terminalOutput = ci == calls.length - 1;
    }

    for (final tf in tempFiles) {
      calls.add(BackendCall(action: '_cleanup', params: {'path': tf}));
    }
    // 回传构建期告警（如被忽略的非法参数），供调用方写日志
    plan.warnings
      ..clear()
      ..addAll(warnings);
    return calls;
  }

  // Containers for plugin steps that change the declared media type.
  static String _pluginMediaExtension(String mediaType) => switch (mediaType) {
    'audio' => 'wav',
    'video' => 'mkv',
    'image' => 'png',
    _ => throw FormatException('Unsupported plugin output media type: $mediaType'),
  };

  static String _fileExtension(String path) {
    final separator = math.max(path.lastIndexOf('/'), path.lastIndexOf(r'\'));
    final dot = path.lastIndexOf('.');
    return dot > separator + 1 && dot < path.length - 1
        ? path.substring(dot + 1)
        : '';
  }

  // ── 输出路径 ──

  static String resolveOutputPath(ExecutionPlan plan, VideoFile video, AppConfig config) {
    final p = plan.outputNode?.params ?? {};
    final format = p['format'] as String? ?? 'keep';
    final namingMode = p['naming_mode'] as String? ?? 'keep';
    final namingValue = p['naming_value'] as String? ?? '_processed';
    final outputDir = p['output_dir'] as String?;

    // Determine extension: check if any processing step overrides the format
    String ext;
    final visualizers = plan.steps.where((step) =>
        step.action == 'audio_spectrum' || step.action == 'audio_waveform');
    final hasVisualization = visualizers.isNotEmpty;
    final hasSingleFrame = plan.steps.any((step) => step.action == 'frame' &&
        (step.nodes.first.params['extract_mode'] ?? 'single') == 'single');
    final finalMedia = plan.steps.isEmpty ? null : plan.steps.last.nodes.last.outputType;
    var declaredMedia = plan.startNode.outputType ?? video.fileMediaType;
    var hasPluginImageConversion = false;
    for (final step in plan.steps) {
      final nextMedia = step.nodes.last.outputType ?? declaredMedia;
      if (step.action == '_plugin' && nextMedia == MediaType.image &&
          declaredMedia != MediaType.image) {
        hasPluginImageConversion = true;
      }
      declaredMedia = nextMedia;
    }
    // Retained video output settings must not turn a later image edit into MP4.
    final hasPluginStillOutput = hasPluginImageConversion && finalMedia == MediaType.image;
    final hasImageOutput = (hasVisualization || hasSingleFrame ||
        hasPluginStillOutput) && finalMedia == MediaType.image;
    // Compression alone keeps the original format. A deliberate video conversion
    // can still select an output container; unrelated retained settings cannot.
    final hasCompression = plan.steps.any(
      (step) => step.action == 'media_compress',
    );
    final hasVideoConversion = plan.steps.any(_hasVideoConversion);
    if (format != 'keep' &&
        !hasImageOutput &&
        (!hasCompression || (finalMedia == MediaType.video && hasVideoConversion))) {
      ext = format;
    } else {
      ext = hasCompression
          ? _fileExtension(video.filepath)
          : video.filename.split('.').last;
      var currentMedia = plan.startNode.outputType ?? video.fileMediaType;
      for (final step in plan.steps) {
        final nextMedia = step.nodes.last.outputType ?? currentMedia;
        ext = switch (step.action) {
          '_plugin' when nextMedia != currentMedia =>
            _pluginMediaExtension(nextMedia.name),
          'frame' when (step.nodes.first.params['extract_mode'] ?? 'single') == 'single' =>
            step.nodes.first.params['output_format'] as String? ?? 'png',
          'audio_convert' || 'extract_audio' => step.nodes.first.params['output_format'] as String? ?? 'm4a',
          'audio_spectrum' || 'audio_waveform' => AudioVisualization.fromParams(step.nodes.first.params).format,
          'image_sequence' => step.nodes.first.params['output_format'] as String? ?? 'mp4',
          'image_convert' => step.nodes.first.params['output_format'] as String? ?? 'png',
          'image_compress' when step.nodes.first.params['output_format'] != null &&
              step.nodes.first.params['output_format'] != 'keep' =>
            AudioVisualization.normalizeFormat(step.nodes.first.params['output_format']),
          _ when _hasVideoConversion(step) && format != 'keep' => format,
          _ => ext,
        };
        currentMedia = nextMedia;
      }
    }

    final base = video.filename.replaceAll(RegExp(r'\.[^.]+$'), '');
    final typeSuffix = hasVisualization
        ? (visualizers.last.action == 'audio_spectrum' ? '_spectrum' : '_waveform') : '';
    final defaultBase = hasVisualization ? '$base$typeSuffix' : base;
    final custom = namingValue.trim();
    final fn = namingMode == 'keep' ? '$defaultBase.$ext'
        : namingMode == 'suffix' ? '$base$namingValue.$ext'
        : custom.isEmpty ? '$defaultBase.$ext'
        : (hasVisualization || hasPluginStillOutput)
            ? AudioVisualization.withExtension(custom, ext)
        : '$namingValue.$ext';

    var dir = (outputDir != null && outputDir.isNotEmpty) ? outputDir
        : config.defaultOutputDir.isNotEmpty ? config.defaultOutputDir
        : video.filepath.replaceAll(RegExp(r'[^\\/]+$'), '');
    // filepath 不含任何分隔符时上面的正则返回空串，直接拼分隔符会得到
    // 文件系统根路径（如 "/name.mp4"），可能写到根目录（M-13）。
    if (dir.isEmpty) dir = Directory.current.path;
    if (!dir.endsWith('/') && !dir.endsWith('\\')) dir = '$dir${Platform.pathSeparator}';

    var out = '$dir$fn';
    if (out == video.filepath) out = '$dir${base}_processed.$ext';
    return (hasVisualization || hasPluginStillOutput)
        ? AudioVisualization.uniqueOutput(out, const []) : out;
  }

  // ── 调试描述 ──

  static String describeGraph(PipelineGraph graph) {
    final lines = <String>[];
    final plans = resolvePlans(graph);

    if (plans.isEmpty) {
      if (graph.nodes.isEmpty) return '画布为空';
      lines.add('未解析到有效任务');
      final orphans = graph.nodes.where((n) {
        return !graph.connections.any((c) => c.toNodeId == n.id) &&
            !graph.connections.any((c) => c.fromNodeId == n.id) &&
            n.type != PipelineStepType.start;
      });
      if (orphans.isNotEmpty) lines.add('孤立节点: ${orphans.map((n) => n.label).join(', ')}');
      return lines.join('\n');
    }

    final startCount = graph.nodes.where((n) => n.type == PipelineStepType.start).length;
    lines.add('$startCount 个源文件节点 → ${plans.length} 个独立任务');

    for (var i = 0; i < plans.length; i++) {
      final plan = plans[i];
      lines.add('');
      lines.add('任务${i + 1}: ${plan.steps.length} 步');

      for (var si = 0; si < plan.steps.length; si++) {
        final step = plan.steps[si];
        final descs = <String>[];
        for (final n in step.nodes) {
          switch (n.type) {
            case PipelineStepType.mediaConvert:
              final mk = n.mediaKind;
              descs.add('格式转换(${mk == null ? '未选类型' : mk.name}, ${mk == MediaType.video ? n.params['video_codec'] ?? 'h264' : n.params['output_format'] ?? 'auto'})');
              break;
            case PipelineStepType.mediaScale:
              descs.add('缩放(${n.mediaKind?.name ?? '未选类型'})');
              break;
            case PipelineStepType.mediaCrop:
              descs.add('裁剪(${n.params['crop_w'] ?? '?'}x${n.params['crop_h'] ?? '?'})');
              break;
            case PipelineStepType.mediaRotate:
              descs.add('旋转翻转(${n.mediaKind?.name ?? '未选类型'})');
              break;
            case PipelineStepType.mediaColor:
              descs.add('色彩调整(${n.mediaKind?.name ?? '未选类型'})');
              break;
            case PipelineStepType.mediaSharpen:
              descs.add('锐化降噪(${n.mediaKind?.name ?? '未选类型'})');
              break;
            case PipelineStepType.mediaOverlay:
              descs.add('叠加(${n.params['position'] ?? 'bottom-right'})');
              break;
            case PipelineStepType.avProcess:
              final p = n.params;
              descs.add('编码(${p['video_codec'] ?? 'h264'}/${p['gpu'] ?? 'CPU'}, ${p['resolution'] ?? '原始'})');
              break;
            case PipelineStepType.subtitle:
              descs.add('字幕烧录(${n.params['source'] ?? 'external'})');
              break;
            case PipelineStepType.clip:
              descs.add('截取(${n.params['start_time'] ?? 0}s-${n.params['end_time'] ?? '?'}s)');
              break;
            case PipelineStepType.frame:
              final fm = n.params['extract_mode'] as String? ?? 'single';
              if (fm == 'single') {
                descs.add('提取帧(${n.params['time'] ?? 0}s)');
              } else if (fm == 'range') {
                descs.add('范围分帧(${n.params['range_start'] ?? 0}s-${n.params['range_end'] ?? '?'}s @${n.params['fps_rate'] ?? 1}fps)');
              } else {
                descs.add('全部分帧(@${n.params['fps_rate'] ?? 1}fps)');
              }
              break;
            case PipelineStepType.speed:
              final sp = _effectiveSpeed(n.params);
              descs.add('变速(${sp}x)');
              break;
            case PipelineStepType.imageConvert:
              descs.add('图片转换(→${n.params['output_format'] ?? 'png'})');
              break;
            case PipelineStepType.mediaCompress:
              descs.add(
                '体积压缩(${n.mediaKind?.name ?? '未选类型'}, ${n.params['level'] ?? 'balanced'}, 保持格式)',
              );
              break;
            case PipelineStepType.imageCompress:
              descs.add('图片压缩(→${n.params['output_format'] ?? 'keep'}, 质量 ${n.params['quality'] ?? 75})');
              break;
            case PipelineStepType.audioNormalize:
              descs.add('响度标准化(I=${n.params['target_i'] ?? -16} LUFS)');
              break;
            case PipelineStepType.audioNoiseGate:
              descs.add('噪声门(阈值 ${n.params['threshold_db'] ?? -30}dB)');
              break;
            case PipelineStepType.videoFrameRate:
              descs.add('帧率转换(→${n.params['fps'] ?? 30}fps)');
              break;
            case PipelineStepType.metadataStrip:
              descs.add('元数据删除(${n.mediaKind?.name ?? '未选类型'})');
              break;
            case PipelineStepType.audioDenoise:
              descs.add('音频降噪(${n.params['noise_reduction'] ?? 12}dB)');
              break;
            case PipelineStepType.audioSilenceTrim:
              descs.add('静音裁剪(${n.params['mode'] ?? 'both'}, ${n.params['threshold_db'] ?? -40}dB)');
              break;
            case PipelineStepType.videoDeinterlace:
              descs.add('视频去隔行(mode ${n.params['mode'] ?? 0})');
              break;
            case PipelineStepType.imageCrop:
              descs.add('图片裁剪(${n.params['crop_w'] ?? '?'}x${n.params['crop_h'] ?? '?'})');
              break;
            case PipelineStepType.audioConvert:
              descs.add('音频转换(${n.params['audio_codec'] ?? 'aac'}→${n.params['output_format'] ?? 'm4a'})');
              break;
            case PipelineStepType.audioQuality:
              descs.add('音质调整(${n.params['audio_bitrate'] ?? 'keep'}kbps, ${n.params['sample_rate'] ?? 'keep'})');
              break;
            case PipelineStepType.audioSpeed:
              descs.add('音频变速(${n.params['atempo'] ?? 1.0}x)');
              break;
            case PipelineStepType.audioVolume:
              descs.add('音量调整(${n.params['volume_db'] ?? 0}dB)');
              break;
            case PipelineStepType.audioCompressor:
              descs.add('动态压缩(threshold=${n.params['threshold'] ?? -20}dB, ratio=${n.params['ratio'] ?? 3})');
              break;
            case PipelineStepType.audioMetadata:
              final parts = <String>[];
              if ((n.params['cover_path'] as String? ?? '').isNotEmpty) parts.add('封面');
              if ((n.params['lyrics_path'] as String? ?? '').isNotEmpty) parts.add('歌词');
              if (n.params['remove_cover'] == true) parts.add('删封面');
              if (n.params['remove_lyrics'] == true) parts.add('删歌词');
              descs.add('元信息(${parts.isEmpty ? "无操作" : parts.join("+")})');
              break;
            case PipelineStepType.extractAudio:
              final m = n.params['extract_mode'] as String? ?? 'full';
              descs.add('提取音频(${m == 'clip' ? '${n.params['start_time'] ?? '0'}-${n.params['end_time'] ?? '?'}' : '完整'}, ${n.params['audio_codec'] ?? 'copy'}→${n.params['output_format'] ?? 'm4a'})');
              break;
            case PipelineStepType.concatMedia:
              descs.add('合并媒体(${n.params['mode'] ?? 'copy'})');
              break;
            case PipelineStepType.imageToVideo:
              descs.add('图片→视频(${n.params['framerate'] ?? 30}fps)');
              break;
            case PipelineStepType.imageRotate:
              descs.add('图片旋转(${n.params['angle'] ?? '0'}°)');
              break;
            case PipelineStepType.imageScale:
              descs.add('图片缩放(${n.params['scale_factor'] ?? '1.0'}x)');
              break;
            case PipelineStepType.imageBrightness:
              descs.add('图片亮度(${n.params['brightness'] ?? '0'})');
              break;
            case PipelineStepType.imageNoise:
              descs.add('图片噪声(${n.params['noise_strength'] ?? '0'})');
              break;
            case PipelineStepType.imageSharpen:
              descs.add('图片锐化(${n.params['sharpen_strength'] ?? '0'})');
              break;
            case PipelineStepType.imageDenoise:
              descs.add('图片降噪(${n.params['denoise_method'] ?? 'default'})');
              break;
            case PipelineStepType.imageChannelExtract:
              descs.add('通道提取(${n.params['channel'] ?? 'R'})');
              break;
            case PipelineStepType.videoCrop:
              descs.add('视频裁剪(${n.params['crop_w'] ?? '?'}x${n.params['crop_h'] ?? '?'})');
              break;
            case PipelineStepType.videoFilter:
              final pr = (n.params['presets'] as List?)?.whereType<String>().toList() ?? const <String>[];
              descs.add('视频滤镜(${pr.isEmpty ? "无" : pr.join("/")})');
              break;
            case PipelineStepType.videoGeometry:
              descs.add('画面变换(${n.params['scale_mode'] ?? 'none'}/${n.params['flip'] ?? 'none'}/${n.params['rotate'] ?? 'none'})');
              break;
            case PipelineStepType.videoOverlay:
              descs.add('画面叠加(${n.params['position'] ?? 'bottom-right'}, α=${n.params['opacity'] ?? 1.0})');
              break;
            case PipelineStepType.audioSpectrum:
            case PipelineStepType.audioWaveform:
              final visualization = AudioVisualization.fromParams(n.params);
              descs.add('${n.label}(${visualization.width}×${visualization.height} →${visualization.format})');
              break;
            case PipelineStepType.audioReverse:
            case PipelineStepType.videoReverse:
              descs.add(n.label);
              break;
            case PipelineStepType.audioEqualizer:
              descs.add('音频均衡器(${n.params['bass_db'] ?? 0}/${n.params['mid_db'] ?? 0}/${n.params['treble_db'] ?? 0} dB)');
              break;
            case PipelineStepType.videoFade:
              descs.add('视频淡入淡出(in=${n.params['fade_in'] ?? 2}s, out=${n.params['fade_out'] ?? 2}s)');
              break;
            case PipelineStepType.audioFade:
              descs.add('淡入淡出(in=${n.params['fade_in'] ?? 0}s, out=${n.params['fade_out'] ?? 0}s)');
              break;
            case PipelineStepType.imageAdjust:
              descs.add('图片调整(sat=${n.params['saturation'] ?? 1.0}, γ=${n.params['gamma'] ?? 1.0})');
              break;
            default: break;
          }
        }
        final merged = step.action == 'merged' && step.nodes.length > 1;
        final prefix = merged ? '  ${si + 1}. [合并] ' : '  ${si + 1}. ';
        lines.add('$prefix${descs.join(' + ')}');
        if (merged) lines.add('     → 单条ffmpeg命令');
        if (si < plan.steps.length - 1) lines.add('     → 中间文件传递');
      }
      lines.add('  → 输出');
    }

    lines.add('');
    lines.add('节点: ${graph.nodes.length}  连线: ${graph.connections.length}');
    return lines.join('\n');
  }

  /// Plans the absolute image resize filter without probing or executing FFmpeg.
  static String absoluteImageScaleFilter(
    Map<String, dynamic> params, int sourceWidth, int sourceHeight,
  ) {
    if (sourceWidth <= 0 || sourceHeight <= 0) {
      throw const FormatException('源图片尺寸无效');
    }
    int dimension(String key) {
      final value = params[key];
      if (value == null) return 0;
      if (value is! num || !value.isFinite || value < 1) {
        throw const FormatException('图片目标尺寸必须为正数');
      }
      return value.toInt();
    }
    final width = dimension('target_w');
    final height = dimension('target_h');
    if (width == 0 && height == 0) {
      throw const FormatException('图片绝对缩放缺少有效目标尺寸');
    }
    final fit = params['fit'] ?? 'contain';
    if (!const {'contain', 'cover', 'fill', 'inside', 'outside'}.contains(fit)) {
      throw const FormatException('图片绝对缩放 fit 无效');
    }
    if (fit == 'fill' && width > 0 && height > 0) {
      return 'scale=$width:$height';
    }
    final cover = fit == 'cover' || fit == 'outside';
    // Compare and apply rational scales exactly. Floating point turns e.g.
    // 100 * (29 / 100) into 28.999..., losing a pixel when rounded down.
    // BigInt also prevents overflow in the cross-products for large dimensions.
    final sw = BigInt.from(sourceWidth);
    final sh = BigInt.from(sourceHeight);
    final w = BigInt.from(width);
    final h = BigInt.from(height);
    final useWidth = height == 0 || (width > 0 &&
        (cover ? w * sh >= h * sw : w * sh <= h * sw));
    var numerator = useWidth ? w : h;
    var denominator = useWidth ? sw : sh;
    if ((fit == 'inside' && numerator > denominator) ||
        (fit == 'outside' && numerator < denominator)) {
      numerator = BigInt.one;
      denominator = BigInt.one;
    }
    BigInt scaleDimension(BigInt source) {
      final product = source * numerator;
      final rounded = cover
          ? (product + denominator - BigInt.one) ~/ denominator
          : product ~/ denominator;
      return rounded < BigInt.one ? BigInt.one : rounded;
    }
    final scaledWidth = scaleDimension(sw);
    final scaledHeight = scaleDimension(sh);
    final scale = 'scale=$scaledWidth:$scaledHeight';
    return fit == 'cover' && width > 0 && height > 0
        ? '$scale,crop=$width:$height:(iw-ow)/2:(ih-oh)/2' : scale;
  }

  // ── 参数转译 ──

  static const _codecForFormat = {
    'mp3': 'libmp3lame', 'ogg': 'libvorbis', 'flac': 'flac',
    'wav': 'pcm_s16le', 'aac': 'aac', 'm4a': 'aac', 'opus': 'libopus',
    'ac3': 'ac3', 'wma': 'wmav2',
  };


  static Map<String, dynamic> _avOptions(PipelineNode node) {
    final p = node.params;
    final opts = <String, dynamic>{
      'video_codec': p['video_codec'] ?? 'h264',
      'gpu': p['gpu'] ?? 'CPU',
      'preset': p['preset'] ?? 'medium',
      'audio_codec': p['audio_codec'] ?? 'aac',
      'overwrite': true,
    };
    if (p['vf_filters'] is List) {
      opts['vf_filters'] = List<dynamic>.of(p['vf_filters'] as List);
    }
    final rateMode = p['rate_mode'] as String? ?? 'keep';
    if (rateMode == 'crf' && p['crf'] != null) {
      opts['crf'] = p['crf'];
    } else if (rateMode == 'bitrate' && p['video_bitrate'] != null) {
      opts['video_bitrate'] = p['video_bitrate'];
    }

    switch (p['resolution'] as String? ?? 'original') {
      case '2160p': opts['resolution'] = [3840, 2160]; break;
      case '1080p': opts['resolution'] = [1920, 1080]; break;
      case '720p': opts['resolution'] = [1280, 720]; break;
      case '480p': opts['resolution'] = [854, 480]; break;
      // 此前缺 360p：UI 提供该选项但执行时静默保持原分辨率
      case '360p': opts['resolution'] = [640, 360]; break;
      case 'custom':
        if (p['resolution_w'] != null && p['resolution_h'] != null) opts['resolution'] = [p['resolution_w'], p['resolution_h']];
        break;
    }
    final fps = p['fps'] as String? ?? 'keep';
    if (fps == 'custom' && p['fps_value'] != null) {
      opts['framerate'] = (p['fps_value'] as num).toDouble();
    } else if (fps != 'keep') {
      final fv = double.tryParse(fps); if (fv != null) opts['framerate'] = fv;
    }
    if (p['audio_bitrate'] != null) opts['audio_bitrate'] = p['audio_bitrate'];
    final ch = p['audio_channels'] as String? ?? 'keep';
    if (ch != 'keep') { final cv = int.tryParse(ch); if (cv != null) opts['audio_channels'] = cv; }
    // 像素格式：此前未转发，选了永远不生效。'auto'（默认）不透传，
    // 交给后端按编码器/输入位深自动解析（ffmpeg 无 "auto" 像素格式，
    // 且后端白名单不含该值）；其余值透传（后端有 VALID_PIX_FMTS 白名单）
    final pf = p['pix_fmt'] as String? ?? 'auto';
    if (pf != 'auto' && pf.isNotEmpty) opts['pix_fmt'] = pf;
    return opts;
  }

  static Map<String, dynamic> videoOptionsForPath(String output) => {
    if (output.toLowerCase().endsWith('.webm')) ...{
      'video_codec': 'libvpx-vp9', 'audio_codec': 'libopus',
    } else ...{
      'video_codec': 'h264', 'audio_codec': 'aac', 'preset': 'medium',
    },
    'gpu': 'CPU', 'overwrite': true,
  };

  static Map<String, dynamic> _defaultAvOptions() => {
    'video_codec': 'h264', 'gpu': 'CPU', 'preset': 'medium',
    'audio_codec': 'aac', 'overwrite': true,
  };

  // ── 扩展节点：滤镜串生成 ──

  /// 视频滤镜：按 [PipelineNode] 的 presets 勾选集拼接 vf 链。
  /// 每个 preset 的滤镜串为固定安全字面量（不含用户输入），参数只做数值钳制，
  /// 因此不存在滤镜注入风险。
  static String _videoFilterChain(PipelineNode node) {
    final p = node.params;
    final presets = (p['presets'] as List?)?.whereType<String>().toSet() ?? <String>{};
    final chains = <String>[];

    if (presets.contains('brightness')) {
      final v = _clampD(p['eq_brightness'], -1.0, 1.0, 0.0);
      if (v != 0.0) chains.add('eq=brightness=${v.toStringAsFixed(3)}');
    }
    if (presets.contains('contrast')) {
      final v = _clampD(p['eq_contrast'], 0.0, 4.0, 1.0);
      if (v != 1.0) chains.add('eq=contrast=${v.toStringAsFixed(3)}');
    }
    if (presets.contains('saturation')) {
      final v = _clampD(p['eq_saturation'], 0.0, 3.0, 1.0);
      if (v != 1.0) chains.add('eq=saturation=${v.toStringAsFixed(3)}');
    }
    if (presets.contains('gamma')) {
      final v = _clampD(p['eq_gamma'], 0.1, 10.0, 1.0);
      if (v != 1.0) chains.add('eq=gamma=${v.toStringAsFixed(3)}');
    }
    // 色相/饱和度/明度：hue 滤镜用角度制
    if (presets.contains('hue')) {
      final deg = _clampD(p['hue_degrees'], -180.0, 180.0, 0.0);
      if (deg != 0.0) chains.add('hue=h=${deg.toStringAsFixed(1)}');
    }
    if (presets.contains('vignette')) {
      final a = _clampD(p['vignette_angle'], 0.0, 3.14159265, 0.62831853);
      if (a > 0) chains.add('vignette=angle=${a.toStringAsFixed(4)}');
    }
    if (presets.contains('denoise')) {
      final s = _clampD(p['denoise_strength'], 0.0, 30.0, 6.0);
      chains.add('hqdn3d=luma_spatial=${s.toStringAsFixed(2)}:chroma_spatial=${s.toStringAsFixed(2)}');
    }
    if (presets.contains('sharpen')) {
      final s = _clampD(p['unsharp_amount'], 0.0, 5.0, 1.0);
      if (s > 0) chains.add('unsharp=luma_msize_x=5:luma_msize_y=5:luma_amount=${s.toStringAsFixed(3)}');
    }
    if (presets.contains('grayscale')) chains.add('hue=s=0');
    return chains.isEmpty ? 'null' : chains.join(',');
  }

  /// 画面变换：缩放 → 翻转 → 旋转（顺序固定，保证可预期）。
  static String _videoGeometryChain(PipelineNode node) {
    final p = node.params;
    final chains = <String>[];

    final scaleMode = p['scale_mode'] as String? ?? 'none';
    final hasScale = scaleMode != 'none';
    if (hasScale) {
      if (scaleMode == 'width') {
        final w = _clampD(p['scale_width'], 16, 7680, 1280).round();
        chains.add('scale=$w:-2');
      } else if (scaleMode == 'height') {
        final h = _clampD(p['scale_height'], 16, 4320, 720).round();
        chains.add('scale=-2:$h');
      } else if (scaleMode == 'percent') {
        final pct = _clampD(p['scale_percent'], 1, 400, 100);
        // 宽度按比例，高度 -2 保持偶数且维持宽高比
        chains.add('scale=trunc(iw*${(pct / 100).toStringAsFixed(4)}/2)*2:-2');
      }
    }

    final flip = p['flip'] as String? ?? 'none';
    if (flip == 'hflip') chains.add('hflip');
    if (flip == 'vflip') chains.add('vflip');
    if (flip == 'both') chains.addAll(['hflip', 'vflip']);

    final rotate = p['rotate'] as String? ?? 'none';
    switch (rotate) {
      case '90': chains.add('transpose=1');
      case '180': chains.add('transpose=1,transpose=1');
      case '270': chains.add('transpose=2');
    }

    return chains.isEmpty ? 'null' : chains.join(',');
  }

  /// 画面叠加：主视频 + 叠加图 overlay。
  /// 返回 null 表示未选择叠加素材（调用方跳过该节点）。
  /// 产出的是合法的 filter_complex 滤镜图（含 [0:v]/[1:v] 标签），
  /// 由后端根据是否含 '[' / ';' 自动改走 -filter_complex 通道（C-1）。
  static String? _videoOverlayChain(PipelineNode node) {
    final overlayPath = node.params['overlay_path'] as String? ?? '';
    if (overlayPath.trim().isEmpty) return null;

    final pos = node.params['position'] as String? ?? 'bottom-right';
    final opacity = _clampD(node.params['opacity'], 0.0, 1.0, 1.0);
    final margin = _clampD(node.params['margin'], 0, 500, 16).round();
    final scalePct = _clampD(node.params['overlay_scale'], 1.0, 100.0, 100.0);

    final offset = switch (pos) {
      'top-left' => '$margin:$margin',
      'top-right' => 'W-w-$margin:$margin',
      'bottom-left' => '$margin:H-h-$margin',
      'center' => '(W-w)/2:(H-h)/2',
      _ => 'W-w-$margin:H-h-$margin',
    };

    // 主输入在 filter_complex 中记为 [0:v]，叠加图 [1:v]；透明度用 format=rgba+colorchannelmixer。
    // 注意：叠加图缩放必须按比例缩放后再对齐，scale 的 -2 保证偶数高度。
    final filters = <String>[
      'scale=iw*${(scalePct / 100).toStringAsFixed(4)}:-2',
      if (opacity < 1.0) ...[
        'format=rgba',
        'colorchannelmixer=aa=${opacity.toStringAsFixed(3)}',
      ],
    ];
    // Commas connect filters in a chain; labels name its output. Only the
    // boundary between this chain and the two-input overlay uses a semicolon.
    return '[1:v]${filters.join(',')}[ovr];[0:v][ovr]overlay=$offset[v]';
  }

  static List<String> _audioEqualizerFilters(Map<String, dynamic> params) => [
    for (final (key, frequency) in const [
      ('bass_db', 100), ('mid_db', 1000), ('treble_db', 8000),
    ])
      'equalizer=f=$frequency:t=o:w=1:g=${AudioVisualization.number(params[key], -12, 12, 0).toStringAsFixed(2)}',
  ];

  /// Resolves fade-out against the actual input after upstream processing.
  static List<String> videoFadeFilters(
    Map<String, dynamic> params, {
    double? duration,
    double startTime = 0,
  }) {
    var fadeIn = AudioVisualization.number(params['fade_in'], 0, 60, 2);
    var fadeOut = AudioVisualization.number(params['fade_out'], 0, 60, 2);
    var start = AudioVisualization.number(params['fade_out_start'], 0, 86400, 0);
    final knownDuration = duration != null && duration.isFinite && duration > 0;
    if (knownDuration) {
      fadeIn = math.min(fadeIn, duration);
      fadeOut = math.min(fadeOut, duration);
    }
    if (fadeOut > 0 && start == 0) {
      if (!knownDuration) {
        throw const FormatException('无法读取当前视频时长，请指定淡出开始时间');
      }
      start = math.max(0.0, duration - fadeOut);
    }
    final filterStart = startTime.isFinite ? math.max(0.0, startTime) : 0.0;
    final inStart = filterStart == 0 ? '0' : filterStart.toStringAsFixed(3);
    start += filterStart;
    return [
      if (fadeIn > 0) 'fade=t=in:st=$inStart:d=${fadeIn.toStringAsFixed(3)}',
      if (fadeOut > 0)
        'fade=t=out:st=${start.toStringAsFixed(3)}:d=${fadeOut.toStringAsFixed(3)}',
    ];
  }

  /// 音频淡入/淡出滤镜串（afade）。
  static List<String> _audioFadeFilters(PipelineNode node) {
    final p = node.params;
    final filters = <String>[];
    final fadeIn = _clampD(p['fade_in'], 0.0, 600.0, 0.0);
    final fadeOut = _clampD(p['fade_out'], 0.0, 600.0, 0.0);
    final fadeOutStart = _clampD(p['fade_out_start'], 0.0, 86400.0, 0.0);

    // 曲线：tri(线性) / qsin / exp / log / par / qua / cbr / squ
    final curve = (p['curve'] as String? ?? 'tri');
    const allowed = {'tri', 'qsin', 'exp', 'log', 'par', 'qua', 'cbr', 'squ'};
    final c = allowed.contains(curve) ? curve : 'tri';

    if (fadeIn > 0) {
      filters.add('afade=t=in:st=0:d=${fadeIn.toStringAsFixed(2)}:curve=$c');
    }
    if (fadeOut > 0) {
      filters.add('afade=t=out:st=${fadeOutStart.toStringAsFixed(2)}:d=${fadeOut.toStringAsFixed(2)}:curve=$c');
    }
    return filters;
  }

  /// 数值钳制：非法值（null / NaN / Infinity）回退 fallback。
  static double _clampD(dynamic raw, double lo, double hi, double fallback) {
    final v = raw is num ? raw.toDouble() : null;
    if (v == null || !v.isFinite) return fallback;
    return v.clamp(lo, hi).toDouble();
  }

  static double _effectiveSpeed(Map<String, dynamic> params) {
    final isCustom = params['custom_speed'] as bool? ?? false;
    if (isCustom) {
      return (params['custom_speed_value'] as num?)?.toDouble() ?? 10.0;
    }
    return (params['speed'] as num?)?.toDouble() ?? 1.0;
  }

  static (String, String) _speedFilters(double speed) {
    // 非法倍速（0 / NaN / Infinity）统一回退 1.0，视频 setpts 与音频 atempo 使用同一份有效值
    final safeSpeed = (speed.isFinite && speed > 0) ? speed : 1.0;
    final ptsFactor = (1.0 / safeSpeed).toStringAsFixed(6);
    final vf = 'setpts=$ptsFactor*PTS';

    final afParts = <String>[];
    // atempo 有效区间 [0.5, 2.0]
    var remaining = safeSpeed;
    while (remaining > 2.0) {
      afParts.add('atempo=2.0');
      remaining /= 2.0;
    }
    while (remaining < 0.5) {
      afParts.add('atempo=0.5');
      remaining /= 0.5;
    }
    afParts.add('atempo=${remaining.toStringAsFixed(6)}');
    return (vf, afParts.join(','));
  }

  static Map<String, dynamic> _subtitleOptions(PipelineNode node) {
    final p = node.params;
    return {
      'source': p['source'] ?? 'external',
      if (p['subtitle_file'] != null) 'subtitle_file': p['subtitle_file'],
      'subtitle_index': p['subtitle_index'] ?? 0,
      'style': {
        'font_name': p['font_name'] ?? 'Arial',
        'font_size': p['font_size'] ?? 24,
        'font_color': p['font_color'] ?? '#FFFFFF',
        'outline_width': p['outline_width'] ?? 2,
        'outline_color': p['outline_color'] ?? '#000000',
      },
    };
  }

  static String _tempPath(String inputPath, int step, [String ext = 'mp4', String salt = '']) {
    final originalBase = inputPath.split('\\').last.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    // Keep valid near-limit source names from making generated components exceed
    // the filesystem limit after run identity and step suffixes are appended.
    final base = String.fromCharCodes(originalBase.runes.take(20));
    // A dot in a parent path is not an extension; use a safe intermediate type.
    final safeExt = RegExp(r'^[A-Za-z0-9]{1,16}$').hasMatch(ext) ? ext : 'mkv';
    // String.hashCode 跨运行不稳定且可碰撞；改用稳定的 FNV-1a 摘要。
    // 引入 salt（本计划最终输出路径）区分：同一源文件拆成多个输出计划并发执行时，
    // 各自的中间产物不会互相覆盖。
    final pathHash = _stableHash(salt.isEmpty ? inputPath : '$inputPath\u0000$salt');
    // 中间产物放在系统临时目录下的独占子目录，而不是共享临时根：
    // 32 位哈希盐撞名 + 共享目录的符号链接抢占都是可实现的攻击面（M-6）。
    // 按「本次运行」创建一个随机子目录，目录属主即当前进程，既避免跨会话
    // 撞名，也避免其它用户/进程提前占位。
    final dir = _sessionTempDir();
    // Keep the sequence outside the 32-bit hash so distinct builds cannot
    // collide merely because their hash does. salt is generated internally.
    return '$dir${Platform.pathSeparator}ffmpegpp_${salt}_${pathHash}_${base}_step$step.$safeExt';
  }

  // 进程级独占临时子目录：惰性创建，整个会话复用（每个任务内部仍用哈希+步骤区分，
  // 互不覆盖）。放在 systemTemp 下以继承系统临时目录的清理策略。
  static int _buildSequence = 0;
  static String? _sessionTempDirPath;
  static String _sessionTempDir() {
    final existing = _sessionTempDirPath;
    if (existing != null && Directory(existing).existsSync()) return existing;
    final root = Directory.systemTemp;
    // createTempSync 生成带随机后缀的目录，天然独占且不可预测
    final dir = root.createTempSync('ffmpegpp_work_');
    _sessionTempDirPath = dir.path;
    return dir.path;
  }

  /// FNV-1a 32 位哈希（稳定：同一路径每次运行结果一致）。
  static String _stableHash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static double? _parseTimeStr(String s) {
    try {
      final parts = s.split(':');
      if (parts.length != 3) return double.tryParse(s);
      final h = int.parse(parts[0]);
      final m = int.parse(parts[1]);
      final secParts = parts[2].split('.');
      final sec = int.parse(secParts[0]);
      final ms = secParts.length > 1 ? int.parse(secParts[1].padRight(3, '0').substring(0, 3)) : 0;
      return h * 3600.0 + m * 60.0 + sec + ms / 1000.0;
    } catch (_) {
      return double.tryParse(s);
    }
  }
}
