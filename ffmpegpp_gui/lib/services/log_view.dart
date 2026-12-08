import '../models/log_entry.dart';

/// A presentation-only group; raw entries remain available for search and copy.
class LogEntryGroup {
  LogEntryGroup(Iterable<LogEntry> entries)
    : entries = List.unmodifiable(entries);

  final List<LogEntry> entries;
  LogEntry get first => entries.first;
  LogEntry get latest => entries.last;
  int get count => entries.length;
  Duration get timeSpan => latest.timestamp.difference(first.timestamp);
  bool get isProgress => latest.category == 'progress';
}

/// Coalesces events across retained history, including interleaved repeats.
/// Category (severity) and opaque source/run identity must always match. An
/// explicit valid grouping key merges changing samples of that event family.
/// Otherwise the complete message (including all numbers/details) must match.
/// Keyed and unkeyed entries never merge. There is no timestamp threshold.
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
  final groups =
      <(String, String?, LogGroupingKey?, String?), List<LogEntry>>{};
  for (final entry in entries) {
    final groupingKey = entry.groupingKey?.isValid == true
        ? entry.groupingKey
        : null;
    final key = (
      entry.category,
      entry.source,
      groupingKey,
      groupingKey == null ? entry.message : null,
    );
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

/// Visible range of retained samples; include dates when a group crosses a day.
String logGroupTimeRange(LogEntryGroup group, {bool zh = true}) {
  final first = group.first.timestamp;
  final latest = group.latest.timestamp;
  final sameDay =
      first.year == latest.year &&
      first.month == latest.month &&
      first.day == latest.day;
  String stamp(DateTime time) => sameDay
      ? logTimestamp(time)
      : '${time.toIso8601String().substring(0, 10)} ${logTimestamp(time)}';
  final seconds = group.timeSpan.inSeconds.abs();
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  final duration = zh
      ? (minutes == 0 ? '$remainder秒' : '$minutes分$remainder秒')
      : (minutes == 0 ? '${remainder}s' : '${minutes}m ${remainder}s');
  return '${stamp(first)} – ${stamp(latest)} · $duration';
}

String formatLogEntry(LogEntry entry) {
  final source = entry.source == null ? '' : ' [${entry.source}]';
  return '[${entry.timestamp.toIso8601String()}] '
      '[${entry.category.toUpperCase()}]$source ${entry.message}';
}
