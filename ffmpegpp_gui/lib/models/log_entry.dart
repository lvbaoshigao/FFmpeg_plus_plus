/// An explicit event family whose changing samples may share a presentation row.
///
/// Producers opt in with a stable namespace/event pair. Category and source/run
/// identity still isolate groups; message text and every raw value stay intact.
class LogGroupingKey {
  const LogGroupingKey({required this.namespace, required this.event});

  final String namespace;
  final String event;

  /// Invalid or oversized metadata must fall back to exact-message grouping,
  /// rather than truncating keys and accidentally combining unrelated events.
  bool get isValid =>
      namespace.isNotEmpty &&
      event.isNotEmpty &&
      namespace.length <= 128 &&
      event.length <= 128;

  int get characterCount => namespace.length + event.length;

  @override
  bool operator ==(Object other) =>
      other is LogGroupingKey &&
      namespace == other.namespace &&
      event == other.event;

  @override
  int get hashCode => Object.hash(namespace, event);
}

/// One raw in-memory diagnostic record. Independent of native app services.
class LogEntry {
  final DateTime timestamp;
  final String message;
  final String category;

  /// Opaque producer/run identity. Progress from unrelated tasks must not merge.
  final String? source;

  /// Optional presentation identity for a known family of changing samples.
  /// Omit it for ordinary messages, including task progress and error details.
  final LogGroupingKey? groupingKey;

  int get characterCount =>
      message.length +
      (source?.length ?? 0) +
      (groupingKey?.characterCount ?? 0);

  LogEntry({
    required this.timestamp,
    required this.message,
    this.category = 'general',
    this.source,
    this.groupingKey,
  });
}
