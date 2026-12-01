# 3.12 关于、版本与更新

> 适用范围：本页按[当前开发工作区](/reference/versions)核实；已发布安装包的能力与入口请先核对版本边界。

报告问题时，可在“设置”→“关于”中查看软件版本和界面显示的编译日期。当前版本文本和编译日期均来自源码中的手工常量，开发构建可能沿用旧值，不能单凭它们确认安装包包含哪些后续功能。自行构建时还应记录提交和本地修改；已发布版与开发工作区的边界见[版本说明](/reference/versions)。

## 检查更新

桌面“版本与更新”里有手动检查按钮，也可开“启动时自动检查更新”。自动检查是静默检查，通常只在有新版本时提示。

移动端点更新行在线检查，长按可直达发布页。更新对话框显示新旧版本、发布说明，来源提供时也会显示提取密码。发布说明获取失败不代表没有新版本，版本与说明可能来自不同网络来源。

## 按平台区分下载与安装流程

| 情况 | 界面行为 |
| --- | --- |
| 桌面、GitHub 来源、有匹配资产 | 可提供下载安装 |
| 移动端 | 打开浏览器下载链接或发布页，由系统/用户继续安装 |
| 其他来源或没有匹配包 | 前往下载，不走桌面自动安装 |
| Windows 自动安装 | 启动下载的安装程序并退出当前应用 |
| macOS 自动安装 | 打开 DMG 并退出，仍需按系统流程完成安装 |
| Linux 自动安装 | 走 pkexec + dpkg 安装路径，不是所有发行版通用的包管理入口 |

> **更新前保存配置并等待正在运行的任务结束。** 下载安装流程中的“下载完成”“安装程序已启动”和“新版本已成功运行”是不同状态，不能相互替代。

应用会尝试使用发布资产提供的 SHA-256 摘要校验下载。若发布方未提供摘要，应用仅检查文件非空及扩展名、平台匹配等条件，并显示警告；此时未完成密码学完整性校验。

当前“设置 → 高级 → 更新源”可选择自动、GitHub 或蓝奏云，手动与启动时检查均使用该选择。自动模式在中文界面下优先使用蓝奏来源，其他语言优先 GitHub；首选来源连接失败时尝试另一来源。指定 GitHub 或蓝奏云后不会自动切换下载源，蓝奏云的发布说明仍从 GitHub 获取。此入口以[当前开发工作区](/reference/versions)为准。

手动下载时应核对操作系统和架构；同属 Linux 的软件包不一定兼容。

## 关于页中的其他入口

关于页提供项目和博客链接、赞助及引用信息。移动端还提供广告页面入口；该页面可能没有投放内容，显示入口不表示每次访问都会展示广告。

提交问题报告时，请同时提供版本、系统信息和[日志](../features/logs.md)。平台安装与通知差异见[平台附录](platforms.md)。

### 实现依据

- [关于页及更新源设置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/settings_page.dart)：`_buildAbout`、`kAboutBuildDate`、`_buildUpdateSource`
- [自动安装门控](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/settings_page.dart)
- [版本常量及更新源优先级](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/update_service.dart)：`currentVersion`、`UpdateSourceChoice`、`_checkForUpdate`
- [缺少摘要时的降级检查](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/update_service.dart)
- [实际安装和退出方式](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/update_service.dart)
