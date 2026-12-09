# Android 任务进度通知与厂商胶囊

FFmpeg++ 的进度内容来自真实任务快照：处理阶段、百分比、文件名、有效速度、剩余时间和等待数量。并发任务保持同一张卡，优先展示正在处理的任务；暂停、等待和未知时长不伪造进度。普通通知始终使用系统标准样式，厂商卡片的最终形状、字号和展示位置由系统控制。

## 从应用内检查

在 **设置 → 任务 → 通知** 找到 **OPPO 流体云**，也可搜索“OPPO”“流体云”或“Live Update”。此项只在识别为 OPPO、OnePlus、realme / OPlus 系统时出现。Provider 不可达或接入未配置会保留诊断入口，并解释原因。

1. 先检查“通知权限”和“系统通知开关”；Android 13+ 需要允许应用通知。
2. 查看流体云的模式：正式接入标识、调试样例，或 Android 标准 Live Update。
3. 点击 **单独测试流体云（20 秒）**。它使用独立实体/通知 ID，停止测试不会取消真实任务卡。测试不悄悄替换成普通完成通知。
4. 展开 **诊断详情（可复制）**，保存返回码、原文及发送路径。**已提交系统只表示接口接收，不能确认胶囊已经展示。**
5. Android 16+ 可进入 **实时更新设置** 检查系统是否允许提升通知。该开关与普通通知权限分开；回到应用会重新检查状态。

通用“发送测试通知”仍按 ROM 自动选路；OPPO 专用测试提供更明确的失败原因。

## 两条接入路径

| 路径 | 条件 | 能够确认的结果 |
| --- | --- | --- |
| OPPO 端侧意图共享 | IntelligentIntent Provider 可达、OPPO 下发的标识和包名授权、用户服务授权 | ShareResult 的 code=0 表示接收；实际出卡仍由系统决定 |
| Android 标准 Live Update | Android API 36+、正常通知权限、允许提升通知、合规 ongoing 通知、有效通知渠道 | 向系统请求 promoted ongoing；不能据此声称取得 OPPO 私有授权或已展示 |
| 普通进度通知 | 正常通知权限与开启的进度通知渠道 | 降级显示系统进度条；它不是流体云接入成功的证据 |

API 26–35 不具备这条 Android 标准 Live Update 路径。OPPO 私有授权缺失时，应用代码无法强制其显示胶囊。关闭通知总开关或“转码进度”渠道时，标准通知也不会出现。

## OPPO 调测环境与正式配置

官方 Example.Progress 与服务 ID 999800001 / 999900001 是**调测环境示例**。Debug 构建只在正式标识未配置时使用它们；已配置的正式标识在 Debug 构建中也优先生效。Release 不会将公开示例当成正式接入。

官方调测要求联系 OPPO 获取调测系统 APK，在“智慧建议服务”App 中切换测试环境，并启用小布建议用户授权。没有找到可证实的通用“系统开发者选项 → 流体云测试”开关，应用不提供这种误导性指引。正式接入需 OPPO 配置包名白名单、完成联调和上线流程；普通用户的系统设置不能替开发者取得该权限。

开发者将 OPPO 下发的三个值放入本地 Gradle 属性或 CI 参数中，不应提交真实接入值：

```properties
# 替换为 OPPO 下发的值；以下占位符不能直接使用。
oppoFluidCloudIntentName=YOUR_APPROVED_INTENT
oppoFluidCloudLauncherServiceId=YOUR_LAUNCHER_SERVICE_ID
oppoFluidCloudServiceId=YOUR_FLUID_CLOUD_SERVICE_ID
# ColorOS 14 需要真实可访问的 HTTPS 图标资源。
oppoFluidCloudLegacyIconUrl=https://your.example/assets/notification-icon.png
```

三个标识是否配置齐全不等于平台已授权。ColorOS 14 还要求 capsule.legacyImg 与 legacyText；应用会输出 legacyText，图源由开发者配置，未配置时诊断会提示。不会使用假的远程图片或未经验证的本地 URI。

## 关键修复与返回码

TASK 里程碑按官方表发送：10/task_start、20/in_progress，未知进度为 11/task_start_no_progress、21/in_progress_no_progress；完成为 30/finished，actionStatus=2 使用同一实体立即销卡。旧实现的 0/processing 和 100/done 不属于官方 TASK 表。失败不会伪装为成功里程碑，会保留普通失败通知。

| 码 | 含义与下一步 |
| --- | --- |
| integration_unconfigured | 构建缺少正式接入标识；开发者配置后重新构建，或检查 Android 16 标准路径 |
| provider_unavailable | 系统服务不可达；检查 ROM 支持和厂商服务 |
| 10101001 | 无意图共享权限；需开发者联系 OPPO 配置包名白名单 |
| 10101002 | 共享权限过期；由开发者联系 OPPO 处理 |
| 10102001 | 参数错误；保留原文，核对平台联调配置 |
| 10103002 | 调用频次受限；等待并避免连续发送 |
| 10103003 | 共享开关关闭；检查小布建议/厂商授权 |
| 10103004 | 活跃实体数量超限；清理独立测试或旧卡 |
| 10103005 | 服务/系统版本不支持 |
| promotion_disabled | 标准实时更新未允许；进入“实时更新设置” |
| progress_channel_blocked | “转码进度”通知渠道关闭；进入应用通知设置 |
| progress_channel_minimized | 渠道被最小化，普通通知可用但不能成为实时更新；取消最小化或恢复默认重要性 |

进度发送使用一个串行发送器，每秒合并普通心跳、跳过相同内容，任务/场景切换及时更新。结束会等在途发送返回后再销卡；关闭进度开关和释放状态也会清理。Provider IPC 在后台串行线程执行。

## 小米展示

保留官方模板组合，不自行拼接系统未定义的组件：

- 大岛：左侧彩色图标和状态，右侧百分比与圆环 progressTextInfo。
- 小岛：combinePicInfo，图标与环形进度。
- 展开态：有确定进度时采用模板 5（baseInfo.type=1 + picInfo + progressInfo），底部线性进度；排队、未知进度和结果采用模板 2，不伪造进度条。
- 普通通知继续使用单色 smallIcon；岛图片使用独立的 192×192 品牌 Bitmap，同时支持浅深背景。
- 文件名、步骤、有效速度、剩余时间和队列放在展开内容，长文本按应用策略截断；百分比到 100% 后仍处于处理时显示“正在收尾”，不提前宣布成功。

## 验证

```sh
# 纯 Kotlin/JVM 官方 JSON 协议和模板回归（自动缓存固定版本 Maven 依赖）
bash tool/verify_android_notifications.sh --jvm

# 已有官方 android.jar 时，编译通知类；不安装 SDK/NDK，不生成 APK
FFMPEGPP_ANDROID_JAR=/path/to/android.jar bash tool/verify_android_notifications.sh --compile-android

# Flutter 通知生命周期、桥接和诊断界面
cd ffmpegpp_gui
flutter test --no-pub test/fluid_cloud_progress_test.dart test/island_progress_test.dart test/fluid_cloud_settings_test.dart test/progress_feature_availability_test.dart
```

完整 APK 仍按 [Android 构建说明](./android.md) 进行。以上离线协议、编译和 WidgetTester 结果不能代替 OPPO/小米真机验收，尤其是平台白名单、用户授权、熄屏/后台行为及系统最终布局。

## 官方资料

- [OPPO 端侧共享](https://open.oppomobile.com/documentation/page/info?id=13558)、[进度模板](https://open.oppomobile.com/documentation/page/info?id=13567) 与 [TASK 里程碑表](https://open.oppomobile.com/documentation/page/info?id=13568)。
- [OPPO 调测环境](https://open.oppomobile.com/documentation/page/info?id=13590)、[接入准备](https://open.oppomobile.com/documentation/page/info?id=13572) 和 [常见问题](https://open.oppomobile.com/documentation/page/info?id=13570)。
- 用户提供的 [OPPO 模板设计页](https://open.oppomobile.com/documentation/page/info?id=12658) 和 ZIP 属于 UPK/OML 模板路线，不能据此认为 IntelligentIntent 无需授权。
- [小米超级岛开发指南](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2131) 链接的新版模板库、[展开态规范](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2142) 与 [FAQ](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2146)。
- [Android Live Updates](https://developer.android.com/develop/ui/views/notifications/live-update) 与 [推广通知设置入口](https://developer.android.com/reference/android/provider/Settings#ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)。
