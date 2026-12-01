# Linux 音频预览回归

本目录覆盖受宿主控制的预览流程。没有为插件开放进程、shell、任意路径或网络权限。

- `audio_preview_session_test.dart`：提取预算、非空输出、取消／关闭／迟到加载、播放 Future 错误、桌面后端立即确认播放，以及文件释放。
- `bounded_preview_process_test.dart`：实际子进程同时排空 stdout/stderr，每个管道只保留 64 KiB；启动竞态取消、超时升级 KILL、实际 FFmpeg 回收。设置 `FFMPEGPP_LINUX_PREVIEW_GUARD` 为已构建 Linux runner 的绝对路径时，额外验证真实 guard 的 PGID/SID 及取消。
- `../audio_preview_lifecycle_test.dart`：Stop 按钮、加载中关闭、模式切换、关闭文本连接后的可分离回调。
- `linux_audio_smoke.dart`：真实 Linux bundle 独立入口，使用真实 FFmpeg、just_audio/media_kit/libmpv 和音频输出，执行三轮提取/load/play/stop/dispose。
- `linux_audio_editor_smoke.dart`：真实编辑器入口，成功→损坏输入失败→成功，编辑文本并释放页面后停留，供 VM Service `getAllocationProfile(gc:true)` 检查。

运行定向测试：

```sh
/opt/flutter/bin/flutter test --no-pub --concurrency=1 \
  test/audio/audio_preview_session_test.dart \
  test/audio/bounded_preview_process_test.dart \
  test/audio_preview_lifecycle_test.dart \
  test/step_editor_lifecycle_test.dart
```

真实验证必须在独立 staging 工程构建，避免和其他工作者写同一个 build 目录：

```sh
flutter build linux --debug --no-pub --target=test/audio/linux_audio_smoke.dart
# 为产物提供 DISPLAY 和实际音频服务；CI 可用 Xvfb + PulseAudio null sink。
```

2026-11-30 实测：Flutter 3.50.1 / Dart 3.14.0、Linux x86_64 Debian 13、系统 libmpv 0.40.0、真实 PulseAudio null sink。定向回归 19 项通过，包含显式 runner guard。隔离 Debug bundle 三轮时长均为 4000 ms，实际播放位置为 259 / 258 / 260 ms，退出码 0，无 MissingPluginException。不是 fake player，也不代表物理声卡听感测试。

旧 Linux RPC 的 GLib 原生弱引用测试位于 `third_party/desktop_multi_window/linux/test/window_channel_ownership_test.cc`，100 组引擎配对、10000 个响应均完成析构，包含关闭时 RPC 尚排队的路径。

已知实测限制：容器的 PipeWire 自动探测缺少 client.conf，libmpv 默认磁盘缓存也有警告；实际 PulseAudio 播放仍推进。Ubuntu 22.04 ABI、Windows/macOS、物理设备与长时 soak 尚未在本机验证。Linux 系统需要 libmpv2 或 libmpv1；Flutter 的 media_kit_libs_linux 包本身不打包 libmpv。
