import '../models/models.dart';
import '../plugins/plugin_manifest.dart';

/// Shared host policy for drag, AI/MCP, imported graphs and execution.
/// Only the enabled catalog supplies plugin restrictions; snapshots are display-only.
class GraphConnectionPolicy {
  /// Persist future port metadata, but do not silently execute a graph whose
  /// named port routing has no implementation in this executor.
  static String? metadataError(PipelineConnection edge) {
    if (edge.fromPort != null || edge.toPort != null) {
      return 'Named connection ports are not supported for execution: ${edge.id}';
    }
    if (edge.kind != 'data' && edge.kind != 'control') {
      return 'Unknown connection kind: ${edge.kind}';
    }
    return null;
  }

  static String categoryOf(PipelineNode node) {
    if (node.isGate) return 'control';
    if (node.type == PipelineStepType.start) return 'source';
    if (node.type == PipelineStepType.output) return 'output';
    return node.pluginDefinition?.category ?? 'transform';
  }

  static bool _matches(PluginConnectionSelector selector, PipelineNode peer) {
    if (selector.builtinType != null) {
      return !peer.isGate &&
          peer.type != PipelineStepType.plugin &&
          peer.type != PipelineStepType.unknown &&
          peer.type.name == selector.builtinType;
    }
    if (selector.pluginId != null) {
      return peer.type == PipelineStepType.plugin &&
          peer.pluginId == selector.pluginId &&
          peer.pluginNodeId == selector.nodeId;
    }
    return selector.category == categoryOf(peer);
  }

  static String? restrictionError(PipelineNode from, PipelineNode to) {
    final downstream =
        from.pluginDefinition?.connectionRules?.downstream ??
        const <PluginConnectionSelector>[];
    final upstream =
        to.pluginDefinition?.connectionRules?.upstream ??
        const <PluginConnectionSelector>[];
    if (downstream.any((selector) => _matches(selector, to)) ||
        upstream.any((selector) => _matches(selector, from))) {
      return 'Plugin connection denied: ${from.id} -> ${to.id}';
    }
    return null;
  }

  /// Edge-local checks also used by the indexed whole-graph validator.
  static String? endpointError(
    PipelineNode from,
    PipelineNode to,
    String kind, {
    bool zh = false,
  }) {
    if (from.type == PipelineStepType.unknown ||
        to.type == PipelineStepType.unknown) {
      return 'Unknown node types cannot be connected for execution.';
    }
    if ((from.isGate && from.gate == null) || (to.isGate && to.gate == null)) {
      return 'Unknown gate type cannot be connected for execution.';
    }
    if (from.id == to.id) return 'Self connections are not allowed.';
    final restriction = restrictionError(from, to);
    if (restriction != null) return restriction;
    if (kind == 'control') {
      if (!(from.isGate ? from.hasGateOutput : from.hasControlOutput) ||
          !(to.isGate ? to.hasGateInput : to.hasControlInput)) {
        return 'Invalid control ports.';
      }
    } else if (kind == 'data') {
      if (from.isGate || to.isGate || !from.hasOutput || !to.hasInput) {
        return 'Invalid media ports.';
      }
      final untypedSource =
          from.type == PipelineStepType.start &&
          !from.params.containsKey('file_media_type');
      final output = untypedSource
          ? (to.inputTypes.length == 1 ? to.inputTypes.single : null)
          : from.outputType;
      if (output != null &&
          to.inputTypes.isNotEmpty &&
          !to.inputTypes.contains(output)) {
        if (zh) {
          return '"${from.label}" 输出 ${output.name}，无法连接到 "${to.label}"（需要 ${to.inputTypes.map((t) => t.name).join("/")}）';
        }
        return 'Incompatible media: ${from.id} outputs ${output.name}; ${to.id} accepts ${to.inputTypes.map((t) => t.name).join(", ")}.';
      }
    } else {
      return 'Unknown connection kind: $kind';
    }
    return null;
  }

  static String? connectionError(
    List<PipelineNode> nodes,
    List<PipelineConnection> connections,
    String fromId,
    String toId, {
    String? kind,
  }) {
    final from = nodes.where((n) => n.id == fromId).firstOrNull;
    final to = nodes.where((n) => n.id == toId).firstOrNull;
    if (from == null || to == null) {
      return 'Connection endpoint not found: $fromId -> $toId';
    }
    final restriction = restrictionError(from, to);
    if (restriction != null) return restriction;
    if (fromId == toId) return 'Self connections are not allowed.';
    kind ??= from.isGate || to.isGate ? 'control' : 'data';
    final endpoint = endpointError(from, to, kind);
    if (endpoint != null) return endpoint;
    if (connections.any(
      (c) => c.fromNodeId == fromId && c.toNodeId == toId && c.kind == kind,
    )) {
      return 'Connection already exists: $fromId -> $toId ($kind).';
    }
    if (kind == 'control') {
      if (!(from.isGate ? from.hasGateOutput : from.hasControlOutput) ||
          !(to.isGate ? to.hasGateInput : to.hasControlInput)) {
        return 'Invalid control ports.';
      }
      if (to.isGate &&
          connections
                  .where((c) => c.toNodeId == toId && c.kind == kind)
                  .length >=
              to.gate!.inputCount) {
        return 'Gate input ports are full: $toId';
      }
    } else if (kind == 'data') {
      if (from.isGate || to.isGate || !from.hasOutput || !to.hasInput) {
        return 'Invalid media ports.';
      }
      final untypedSource =
          from.type == PipelineStepType.start &&
          !from.params.containsKey('file_media_type');
      final output = untypedSource
          ? (to.inputTypes.length == 1 ? to.inputTypes.single : null)
          : from.outputType;
      if (untypedSource &&
          connections
              .where((c) => c.fromNodeId == fromId && c.kind == 'data')
              .any((c) {
                final target = nodes
                    .where((n) => n.id == c.toNodeId)
                    .firstOrNull;
                return target != null &&
                    target.inputTypes.isNotEmpty &&
                    to.inputTypes.isNotEmpty &&
                    target.inputTypes.intersection(to.inputTypes).isEmpty;
              })) {
        return 'Source cannot feed incompatible media branches.';
      }
      if (output != null &&
          to.inputTypes.isNotEmpty &&
          !to.inputTypes.contains(output)) {
        return 'Incompatible media: $fromId outputs ${output.name}; $toId accepts ${to.inputTypes.map((t) => t.name).join(", ")}.';
      }
      if (connections.any((c) => c.toNodeId == toId && c.kind == kind)) {
        return 'Media nodes accept one data input; use a supported concatenation recipe instead of a diamond merge.';
      }
    } else {
      return 'Unknown connection kind: $kind';
    }
    final seen = <String>{};
    final pending = <String>[toId];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (id == fromId) return 'Connection would create a $kind cycle.';
      if (seen.add(id)) {
        pending.addAll(
          connections.where((c) => c.fromNodeId == id).map((c) => c.toNodeId),
        );
      }
    }
    return null;
  }
}
