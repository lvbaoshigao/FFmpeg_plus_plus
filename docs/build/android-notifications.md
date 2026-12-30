# Android 任务进度通知与厂商胶囊

> 本页保留 main 分支的 Flutter Android 通知实现与验收说明。当前 Qt 桌面分支不提供这些 Android 接口，mobile_UI 的原生实现请在对应分支核对。

本页是 [Android 构建](./android.md)的通知集成附录，供本地调试、厂商配置和真机验收使用。通知内容来自真实任务快照：阶段、百分比、文件名、有效速度、剩余时间和等待数量。并发任务保持同一张进度卡，优先展示正在处理的任务；暂停、等待和未知时长不生成假的百分比。

普通通知使用系统标准样式，厂商卡片的形状、字号和展示位置由系统决定。接口返回成功只说明系统接收请求，不能据此确认胶囊或岛已经显示。

## 先在应用中做一次检查

在 **设置 → 处理 → 任务 → 通知** 找到通知配置，也可在设置搜索“OPPO”“流体云”或“Live Update”。OPPO 流体云诊断仅面向识别为 OPPO、OnePlus、realme / OPlus 的设备；识别系统品牌与服务可达、平台授权是三件不同的事。

1. 检查“通知权限”和“系统通知开关”。Android 13+ 需要允许应用通知，进度通知渠道也应开启。
2. 查看流体云模式是正式接入、调试样例还是 Android 标准 Live Update。Provider 不可达或构建缺少标识时，诊断入口会解释原因。
3. 点击 **单独测试流体云（20 秒）**。它使用独立的实体与通知 ID，停止测试不会取消真实任务卡；不可用时返回原因。
4. 展开 **诊断详情（可复制）**，保留返回码、原文和实际发送路径。以真机上看到的结果记录“展示成功”，不要只记录“已提交系统”。
5. Android 16+ 如使用标准路径，进入 **实时更新设置** 检查允许提升通知。它与普通通知权限分开；回到应用会重新读取状态。

通用的 **发送测试通知** 会按 ROM 自动选择超级岛、流体云、Live Update 或普通通知，因此它适合检查通知通路。要定位 OPPO 原因，使用前面的专用测试和诊断。

## 三种路径的前提

| 路径 | 必要条件 | 接口成功能说明什么 |
| --- | --- | --- |
| OPPO 端侧意图共享 | IntelligentIntent Provider 可达，配置 OPPO 下发的标识与包名授权，用户服务授权 | ShareResult 的 code=0 表示接收；实际出卡仍由系统决定 |
| Android 标准 Live Update | API 36+，正常通知权限，允许提升通知，合规 ongoing 通知与有效渠道 | 已向系统请求 promoted ongoing；不等于取得 OPPO 私有接入授权 |
| 普通进度通知 | 正常通知权限，进度通知渠道开启 | 可显示系统进度条，不能作为流体云授权成功的证据 |

API 26–35 没有上述标准 Live Update 路径。普通通知渠道关闭或重要性被最小化时，需要先修复系统设置；OPPO 的包名授权缺失则需要开发者处理，应用内开关不能授予该权限。

## 构建时配置 OPPO 标识

`Example.Progress` 与服务 ID `999800001` / `999900001` 是代码内的调测示例。没有完整的正式标识时，Debug 构建才会采用示例；已提供的正式标识在 Debug 中也优先生效。Release 不会把这些公开示例当成正式接入。

调测还要求 OPPO 提供相应调测系统服务，应用诊断会提示在“智慧建议服务”App 中切换测试环境、开启小布建议授权。不存在可由应用保证生效的通用“开发者选项 → 流体云测试”流程。正式接入仍需完成平台联调和包名授权。

开发者可将平台下发的值放入本地 Gradle 属性或私有 CI 参数中。例如在自己的 `GRADLE_USER_HOME/gradle.properties` 中配置：

```properties
# 以下值必须替换为平台批准的真实标识。
oppoFluidCloudIntentName=YOUR_APPROVED_INTENT
oppoFluidCloudLauncherServiceId=YOUR_LAUNCHER_SERVICE_ID
oppoFluidCloudServiceId=YOUR_FLUID_CLOUD_SERVICE_ID
# ColorOS 14 需要实际可访问的 HTTPS 图标。
oppoFluidCloudLegacyIconUrl=https://your.example/assets/notification-icon.png
```

重新执行 APK 构建后，这些属性会写入 Android BuildConfig。前三项完整不代表服务端已授权；最后的 HTTPS 图标也必须是真实资源。ColorOS 14 的 legacy 文本由应用生成，未配置有效图源时诊断会提示，不会用假的远程图或未经验证的本地 URI 代替。

## 常见诊断结果

| 返回码 | 含义与下一步 |
| --- | --- |
| `integration_unconfigured` | 构建缺少可用接入标识，配置后重建；也可检查标准 Live Update 是否可用 |
| `provider_unavailable` | 系统端侧意图服务不可达，检查系统版本与厂商服务 |
| `10101001` | 包名或共享权限未授权，需开发者联系 OPPO 配置 |
| `10101002` | 共享权限过期，需平台续期或重新授权 |
| `10102001` | 参数错误，保留诊断原文核对联调配置 |
| `10103002` | 调用过于频繁，稍后重试并检查发送节奏 |
| `10103003` | 服务或授权开关未启用，检查小布建议等厂商设置 |
| `10103004` | 活跃实体数量达到上限，检查独立测试和旧卡清理 |
| `10103005` | 当前系统或服务版本不支持 |
| `promotion_disabled` | 标准实时更新未允许，进入实时更新设置 |
| `progress_channel_blocked` / `progress_channel_disabled` | 进度通知渠道关闭，在应用系统通知设置开启 |
| `progress_channel_minimized` | 渠道重要性过低，取消最小化或恢复默认重要性 |

协议中有进度的开始 / 处理中分别用 10 / 20，未知进度分别用 11 / 21；完成为 30 / finished，移除使用同一实体的 actionStatus=2。实际失败保留普通失败通知，不伪造成功里程碑。发送器合并普通心跳、跳过相同内容，任务结束等待在途发送后清理；这些仍需要在后台、熄屏和任务切换场景验收。

## 小米超级岛的验收要点

当前实现按系统模板组合展示：大岛使用文字与圆环进度，小岛使用图标与环形进度；展开态有确定进度时使用模板 5 的进度组件，排队、未知时长和结果使用无进度条的模板 2。普通通知保留单色 smallIcon，岛图片使用独立品牌图标。

在真机检查文件名、步骤、速度、剩余时间与队列能否完整理解；长文本按应用策略截断。百分比到 100% 但任务仍在处理时会显示收尾状态，不提前宣布成功。焦点通知权限、ROM 协议支持与系统最终布局仍以目标设备为准。

## 按成本选择验证命令

先确保已经解析 Flutter 依赖。在仓库根目录，纯 Kotlin / JVM 协议测试使用以下入口：

```sh
bash tool/verify_android_notifications.sh --jvm
```

它会在缓存缺失时下载固定版本的 Maven 依赖，需要 Java、jar、curl；**它不是首次执行也完全离线的检查**。默认缓存为临时目录，可通过 `FFMPEGPP_KOTLIN_VERIFY_CACHE` 指定。

已有官方 SDK 的 android.jar 时，可只编译通知类，不安装 SDK / NDK，也不生成 APK：

```sh
FFMPEGPP_ANDROID_JAR=/path/to/android.jar \
  bash tool/verify_android_notifications.sh --compile-android
```

此模式仍会准备前述 Kotlin 依赖。只有另外提供 `FFMPEGPP_FLUTTER_JAR` 与 `FFMPEGPP_ANDROIDX_CORE_JAR` 时，才扩展到 MainActivity 编译；需要的传递 jar 可通过 `FFMPEGPP_ANDROID_EXTRA_CLASSPATH` 补充。不要把单独通知类编译通过当成完整 APK 通过。

Flutter 的生命周期、桥接和诊断界面测试在 GUI 目录执行：

```sh
cd ffmpegpp_gui
flutter test --no-pub test/fluid_cloud_progress_test.dart \
  test/island_progress_test.dart test/fluid_cloud_settings_test.dart \
  test/progress_feature_availability_test.dart
```

协议、编译和 WidgetTester 验证完成后，仍按 [Android 构建](./android.md)安装真实设备，检查平台授权、用户开关、任务开始 / 暂停 / 完成、熄屏 / 后台以及系统最终展示。

## 源码与平台资料

当前行为依据[设置页](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/settings_page.dart)、[流体云诊断](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/fluid_cloud_diagnostics.dart)、[ColorOS 配置与协议](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/ColorOsIntentPayload.kt)、[原生发送](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/ColorOsFluidCloud.kt)、[Live Update](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/LiveUpdateNotifications.kt)、[小米模板](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/XiaomiIslandPayload.kt)与[验证脚本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/tool/verify_android_notifications.sh)。

平台联调可参考 [OPPO 端侧共享](https://open.oppomobile.com/documentation/page/info?id=13558)、[OPPO 调测环境](https://open.oppomobile.com/documentation/page/info?id=13590)、[小米超级岛开发指南](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2131)和 [Android Live Updates](https://developer.android.com/develop/ui/views/notifications/live-update)。平台文档和授权政策可能变化，联调时按当前平台要求核实。
