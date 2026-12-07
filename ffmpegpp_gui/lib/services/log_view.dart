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

/// Groups adjacent repeats and correlated progress without crossing event
/// boundaries. Unknown progress sources remain separate unless exactly equal.
List<LogEntryGroup> groupLogEntries(
  Iterable<LogEntry> entries, {
  bool merge = true,
}) {
  final result = <LogEntryGroup>[];
  var current = <LogEntry>[];
  for (final entry in entries) {
    final previous = current.lastOrNull;
    final gap = previous == null
        ? Duration.zero
        : entry.timestamp.difference(previous.timestamp);
    final related =
        previous != null &&
        entry.category == previous.category &&
        entry.source == previous.source &&
        !gap.isNegative &&
        gap <= const Duration(seconds: 5) &&
        (entry.message == previous.message ||
            entry.category == 'progress' && entry.source != null);
    if (current.isNotEmpty && (!merge || !related)) {
      result.add(LogEntryGroup(current));
      current = <LogEntry>[];
    }
    current.add(entry);
  }
  if (current.isNotEmpty) result.add(LogEntryGroup(current));
  return result;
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
