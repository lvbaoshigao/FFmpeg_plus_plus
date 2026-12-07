import '../models/log_entry.dart';

/// A presentation-only group; raw entries remain available for search and copy.
class LogEntryGroup {
  LogEntryGroup(Iterable<LogEntry> entries)
    : entries = List.unmodifiable(entries);

  final List<LogEntry> entries;
  LogEntry get first => entries.first;
  LogEntry get latest => entries.last;
  int get count => entries.length;
  bool get isProgress => latest.category == 'progress';
}

/// Coalesces exact events across the retained log history, including interleaved
/// repeats. Category (severity), opaque source/run identity and the complete
/// message (including details) must all match. Changing progress values are
/// separate events. No timestamp threshold can hide otherwise equal repeats.
///
/// Rows follow their latest occurrence, so the last row remains the latest log.
/// Original identities, timestamps and per-group order are preserved. Consumers
/// copying across groups must use raw input order, not flatten these rows.
List<LogEntryGroup> groupLogEntries(
  Iterable<LogEntry> entries, {
  bool merge = true,
}) {
  if (!merge) {
    return [
      for (final entry in entries) LogEntryGroup([entry]),
    ];
  }
  // Dart maps retain insertion order. Reinserting a repeated event places its
  // row at its latest occurrence without sorting or replacing any raw record.
  final groups = <(String, String?, String), List<LogEntry>>{};
  for (final entry in entries) {
    final key = (entry.category, entry.source, entry.message);
    final group = groups.remove(key) ?? <LogEntry>[];
    group.add(entry);
    groups[key] = group;
  }
  return [for (final group in groups.values) LogEntryGroup(group)];
}

bool logEntryMatches(LogEntry entry, String query) {
  final term = query.trim().toLowerCase();
  return term.isEmpty ||
      entry.message.toLowerCase().contains(term) ||
      entry.category.toLowerCase().contains(term) ||
      (entry.source?.toLowerCase().contains(term) ?? false);
}

String logTimestamp(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  final millis = time.millisecond.toString().padLeft(3, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.$millis';
}

String formatLogEntry(LogEntry entry) {
  final source = entry.source == null ? '' : ' [${entry.source}]';
  return '[${entry.timestamp.toIso8601String()}] '
      '[${entry.category.toUpperCase()}]$source ${entry.message}';
}
