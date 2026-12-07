import '../models/models.dart';

/// Bounds allocations made when a compact loop plan becomes executable calls.
/// Validate both newly built plans and restored tasks before expanding them.
abstract final class PipelineMemoryBudget {
  static const int maxExpandedSteps = 50000;
  static const int maxExpandedValues = 1000000;
  static const int maxExpandedStringChars = 8 * 1024 * 1024;
  static const int maxDepth = 128;

  static void validate(Iterable<BackendCall> calls) {
    var steps = 0;
    var values = 0;
    var stringChars = 0;

    Never exceeded(String detail) => throw FormatException(
      'Pipeline expansion exceeds the memory budget ($detail). '
      'Reduce loop iterations or split this workflow into smaller tasks.',
    );

    void countValue(Object? value, int repetitions, int depth) {
      if (depth > maxDepth) exceeded('parameter nesting');
      if (repetitions > maxExpandedValues - values) {
        exceeded('parameter values');
      }
      values += repetitions;
      if (value is String) {
        if (value.length >
            (maxExpandedStringChars - stringChars) ~/ repetitions) {
          exceeded('parameter text');
        }
        stringChars += value.length * repetitions;
      } else if (value is Map) {
        for (final entry in value.entries) {
          countValue(entry.key, repetitions, depth + 1);
          countValue(entry.value, repetitions, depth + 1);
        }
      } else if (value is List) {
        for (final item in value) {
          countValue(item, repetitions, depth + 1);
        }
      }
    }

    for (final call in calls) {
      final repetitions = call.action == '_cleanup' || call.loopCount <= 1
          ? 1
          : call.loopCount;
      if (repetitions > maxExpandedSteps - steps) {
        exceeded('more than $maxExpandedSteps steps');
      }
      steps += repetitions;
      // Paths, dependency IDs, and nested values are copied during substitution.
      // Count strings directly instead of encoding a second full JSON document.
      countValue(call.params, repetitions, 0);
      countValue(call.dependencyIds, repetitions, 0);
      countValue(call.producerId, repetitions, 0);
    }
  }
}
