import '../models/models.dart';
import 'task_progress_display.dart';

/// Stable wire values shared with the native template-5 renderer.
enum IslandScene {
  processing,
  queued,
  paused,
  finalizing,
  completed,
  failed,
  cancelled,
}

/// Presentation derived from task fields, never from a notification's prose.
class IslandPresentation {
  const IslandPresentation({
    required this.taskId,
    required this.filename,
    required this.scene,
    required this.progress,
    required this.title,
    required this.primaryText,
    this.secondaryText = '',
    this.indeterminate = false,
    this.speed,
    this.remaining,
    this.queueCount = 0,
  });

  final String taskId, filename;
  final IslandScene scene;
  final int progress;
  final String title, primaryText, secondaryText;
  final bool indeterminate;
  final String? speed, remaining;
  final int queueCount;

  factory IslandPresentation.fromTask(TaskInfo task, {int queueCount = 0}) {
    final queued = queueCount < 0 ? 0 : queueCount;
    final finalizing =
        task.status == TaskStatus.processing && _finishedSteps(task);
    final scene = switch (task.status) {
      TaskStatus.pending => IslandScene.queued,
      TaskStatus.processing =>
        finalizing ? IslandScene.finalizing : IslandScene.processing,
      TaskStatus.paused => IslandScene.paused,
      TaskStatus.completed => IslandScene.completed,
      TaskStatus.failed => IslandScene.failed,
      TaskStatus.cancelled => IslandScene.cancelled,
    };
    final measured = TaskProgressDisplay.hasProgressSignal(task);
    final finished = scene == IslandScene.completed || finalizing;
    var percent = (TaskProgressDisplay.overallValue(task) * 100).round().clamp(
      0,
      100,
    );
    // Rounding 99.9% must not claim that the encoder has finished.
    if (scene == IslandScene.processing && !finalizing) {
      percent = percent.clamp(0, 99);
    }
    if (finished) percent = 100;
    final determinate = finished || measured;
    final liveTelemetry = scene == IslandScene.processing && measured;
    final speed = liveTelemetry ? _validSpeed(task.speed) : null;
    final remaining = liveTelemetry ? _validRemaining(task.remaining) : null;
    final label = switch (scene) {
      IslandScene.processing => '正在处理',
      IslandScene.queued => '等待处理',
      IslandScene.paused => '已暂停',
      IslandScene.finalizing => '正在收尾',
      IslandScene.completed => '处理完成',
      IslandScene.failed => '处理失败',
      IslandScene.cancelled => '已取消',
    };
    final steps = task.callProgresses.length;
    final step =
        scene == IslandScene.processing &&
            steps > 1 &&
            task.currentCallIndex >= 0 &&
            task.currentCallIndex < steps
        ? ' · 步骤 ${task.currentCallIndex + 1}/$steps'
        : '';
    final details = <String>[
      ?speed,
      if (remaining != null) '${steps > 1 ? '本步骤剩余' : '剩余'} $remaining',
      if (queued > 0 && scene != IslandScene.queued) '等待 $queued 项',
    ];
    return IslandPresentation(
      taskId: task.id,
      filename: task.filename,
      scene: scene,
      progress: percent,
      title: '$label$step · ${task.filename}',
      primaryText: switch (scene) {
        IslandScene.queued => '${queued > 0 ? queued : 1} 项',
        IslandScene.failed => '失败',
        IslandScene.cancelled => '已取消',
        IslandScene.paused => determinate ? '$percent%' : '已暂停',
        _ => determinate ? '$percent%' : '处理中',
      },
      secondaryText: details.join(' · '),
      indeterminate:
          (scene == IslandScene.processing || scene == IslandScene.paused) &&
          !determinate,
      speed: speed,
      remaining: remaining,
      queueCount: queued,
    );
  }

  /// Compatibility for callers which only know a filename and percentage.
  factory IslandPresentation.fromProgress(String filename, double progress) {
    final known = progress.isFinite && progress > 0;
    final finished = progress.isFinite && progress >= 100;
    final percent = known ? progress.round().clamp(0, finished ? 100 : 99) : 0;
    return IslandPresentation(
      taskId: filename,
      filename: filename,
      scene: finished ? IslandScene.finalizing : IslandScene.processing,
      progress: percent,
      title: '${finished ? '正在收尾' : '正在处理'} · $filename',
      primaryText: known ? '$percent%' : '处理中',
      indeterminate: !known,
    );
  }

  /// Keep a current active task stable; history must never obscure live work.
  static TaskInfo? selectTask(
    Iterable<TaskInfo> tasks, {
    String? preferredTaskId,
  }) {
    for (final status in [
      TaskStatus.processing,
      TaskStatus.paused,
      TaskStatus.pending,
    ]) {
      TaskInfo? first;
      for (final task in tasks) {
        if (task.status != status) continue;
        first ??= task;
        if (task.id == preferredTaskId) return task;
      }
      if (first != null) return first;
    }
    return null;
  }

  bool isTransitionFrom(IslandPresentation other) =>
      taskId != other.taskId ||
      filename != other.filename ||
      scene != other.scene ||
      indeterminate != other.indeterminate ||
      title != other.title ||
      queueCount != other.queueCount ||
      progress < other.progress;

  bool hasSameContentAs(IslandPresentation other) =>
      !isTransitionFrom(other) &&
      progress == other.progress &&
      primaryText == other.primaryText &&
      secondaryText == other.secondaryText &&
      speed == other.speed &&
      remaining == other.remaining;

  static bool _finishedSteps(TaskInfo task) {
    if (task.pipelineCalls?.isNotEmpty == true) {
      return task.callProgresses.isNotEmpty &&
          task.callProgresses.every((value) => value.isFinite && value >= 1);
    }
    return task.progress.isFinite && task.progress >= 100;
  }

  static String? _validSpeed(String raw) {
    final text = raw.trim();
    final match = RegExp(r'^([0-9]+(?:\.[0-9]+)?)x$').firstMatch(text);
    final value = match == null ? null : double.tryParse(match.group(1)!);
    return value != null && value.isFinite && value > 0 ? text : null;
  }

  static String? _validRemaining(String raw) {
    final text = raw.trim();
    if (!RegExp(r'^\d+:[0-5]\d(?::[0-5]\d)?$').hasMatch(text)) return null;
    return text;
  }
}
