# 下载与首次启动

本页对应 `qt-ui-port` 分支的 Qt 桌面版。请先核对发行说明中的分支、版本和平台。`main`、`mobile_UI` 的 Flutter 安装包有不同的文件名和运行环境，Android 也由 Flutter 分支提供。

## 选择安装包

在项目的 GitHub Releases 或对应 Actions 运行中查看附件，以实际提供的文件为准。Qt 草稿发行使用 `qt-版本号` 标签，附件使用 `ffmpegplusplus` 前缀。

| 平台 | Qt 打包文件名 |
| --- | --- |
| Windows x64 | `ffmpegplusplus_版本号_windows_setup.exe` |
| Linux x64 | `ffmpegplusplus_版本号_linux-x64.deb` |
| Linux ARM64 | `ffmpegplusplus_版本号_linux-arm64.deb` |
| macOS | `ffmpegplusplus_版本号_macOS.dmg` |

macOS 工作流按所选构建机的本机架构打包，请阅读发行说明核对架构。安装包扩展名相同不代表同时支持 Intel 与 Apple Silicon。

Qt 的「关于 → 版本信息」还可以读取上游 Flutter 的发行信息，该信息不能用于判断 Qt 构建是否最新。下载前再次核对分支和系统。

## 安装并启动

### Windows

运行安装向导，再从应用快捷方式打开 FFmpeg++。当前 Qt Windows 安装包随包部署 FFmpeg 和 ffprobe。手动复制程序时，应保留完整安装目录及 Qt 平台、TLS 插件和运行库。

### Linux

在下载目录使用对应的 DEB 文件安装。将下面的文件名换成实际下载的名称。

```sh
sudo apt install ./ffmpegplusplus_版本号_linux-x64.deb
```

ARM64 设备选择 `linux-arm64.deb`。APT 会处理系统依赖，当前 DEB 依赖系统 FFmpeg。程序安装后可在应用菜单启动，也可运行 `ffmpegplusplus`。

Debian 包名为 `ffmpegplusplus`，声明替换和冲突关系以处理旧 `ffmpegpp` 包。升级前仍应备份重要文档，核对系统提示的包变更。独立复制或其他渠道安装的旧程序需要按其原有方式卸载。

### macOS

打开 DMG，将应用拖到「应用程序」。若系统提示来源或签名问题，请先核对下载来源，再按系统提供的操作继续。自行编译时保留完整的 `FFmpeg++.app`。

## 检查 FFmpeg 与 ffprobe

打开设置，在标题栏搜索 `FFmpeg`，进入「FFmpeg 与文件路径」。

1. 核对 FFmpeg 和 ffprobe 路径。可选择实际可执行文件，也可使用能被应用找到的工具名称。
2. 选择「检测 FFmpeg / ffprobe」，查看版本检测结果。
3. 需要时调整「默认输出目录」和「中间文件目录」，然后保存设置。

未显式填写路径时，程序会尝试发现应用管理的工具、程序旁的工具和系统 PATH 中的工具。终端能够运行 FFmpeg 并不保证从应用菜单启动时具有相同环境，最终以应用内检测为准。

「安装应用自带 FFmpeg」入口只在有可用安装源时启用。它会在确认后下载到应用管理目录，不会调用系统包管理器。也可以自行安装工具，再在设置中选择路径。

Linux 用户可以先通过发行版的软件管理工具安装 FFmpeg。使用终端辅助确认时，可运行以下命令。

```sh
ffmpeg -version
ffprobe -version
```

## 输出位置与试跑

「默认输出目录」留空时，通常使用源文件目录。输出节点中填写的目录会覆盖此默认值。请选择有写入权限且空间充足的位置。

「中间文件目录」留空时使用系统临时目录。大型视频处理可能需要较多临时空间，开始前应检查磁盘余量。

准备一份十几秒的视频，按[第一个任务](./first-task.md)添加并配置。加入队列后，点击「开始等待任务」手动运行，完成后检查输出内容与位置。

## 遇到问题

| 现象 | 检查方法 |
| --- | --- |
| 界面启动，后端不可用 | 检查安装目录是否完整，并查看日志中的后端初始化结果 |
| 媒体无法解析 | 检查 ffprobe、文件读取权限及媒体内容 |
| 插件源或更新请求失败 | 查看请求日志中的 HTTP 状态、TLS、代理和超时信息 |
| 入队失败 | 根据提示检查不支持的节点、缺失源文件及未应用草稿 |
| 任务完成但找不到成品 | 在队列选中任务，查看详情或打开输出目录 |

不要通过关闭证书校验解决 TLS 错误。出现「没有可用 TLS 后端」时，应使用包含修复的完整安装包。进一步排障见[日志](../features/logs.md)和[构建排障](../build/troubleshooting.md)。
