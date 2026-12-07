/// One raw in-memory diagnostic record. Independent of native app services.
class LogEntry {
  final DateTime timestamp;
  final String message;
  final String category;

  /// Opaque producer/run identity. Progress from unrelated tasks must not merge.
  final String? source;

  LogEntry({
    required this.timestamp,
    required this.message,
    this.category = 'general',
    this.source,
  });
}
