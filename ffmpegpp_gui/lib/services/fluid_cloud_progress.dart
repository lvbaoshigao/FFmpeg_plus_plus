import '../models/models.dart';
import '../platform/app_platform.dart';
import 'android_platform.dart';
import 'island_presentation.dart';
import 'island_progress.dart';

/// ColorOS「流体云」的单卡进度流。
///
/// 与超级岛复用任务展示和串行 sender：稳定选择一条活跃任务，每秒合并心跳，
/// 相同内容不重发，失败也占用节流窗口。结束等待在途发送后再销卡，避免迟到
/// 的成功回调留下僵尸卡。1 秒是应用默认合并间隔，并非已确认的系统频次配额。
class FluidCloudProgress {
  FluidCloudProgress._();

  static final _sender = IslandProgressSender(
    send: (value) => AndroidPlatformBridge.fluidCloudProgress(
      filename: value.filename,
      progress: value.progress,
      taskId: value.taskId,
      scene: value.scene.name,
      title: value.title,
      primaryText: value.primaryText,
      secondaryText: value.secondaryText,
      indeterminate: value.indeterminate,
      speed: value.speed,
      remaining: value.remaining,
      queueCount: value.queueCount,
    ),
    end: AndroidPlatformBridge.fluidCloudEnd,
  );

  /// 优先处理中的任务，其次暂停/等待；保留当前任务直到它离开优先级。
  static void syncTasks(Iterable<TaskInfo> tasks) {
    if (!isAndroidPlatform) return;
    _sender.syncTasks(tasks);
  }

  /// 兼容仅持有文件名与百分比的调用方；未知进度使用不定进度展示。
  static void reportProgress(String filename, double progress) {
    if (!isAndroidPlatform) return;
    _sender.report(IslandPresentation.fromProgress(filename, progress));
  }

  /// 队列结束、关闭开关或释放状态时调用；只销毁本 sender 曾尝试发送的卡。
  static void syncQueueIdle(bool hasRunningTasks) {
    if (!isAndroidPlatform || hasRunningTasks) return;
    _sender.end();
  }
}
