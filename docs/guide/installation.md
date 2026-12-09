# 下载与首次启动

本页带你选对安装包、完成安装，并确认软件能够实际处理媒体。普通使用者直接下载安装包即可；希望自己编译的读者请看[源码编译](../build/index.md)。

## 1. 下载对应平台的安装包

打开[GitHub Releases](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases)，先读该版本说明，再展开 **Assets**，选择与你的系统和处理器架构相符的文件。

| 系统 | 仓库配置的安装包 | 如何选择 |
| --- | --- | --- |
| Windows x64 | `FFmpeg++_v*_setup.exe` | 下载后运行安装向导 |
| Linux x64 | `ffmpegpp_*_amd64.deb` | 常见 Intel / AMD 64 位电脑选 amd64 |
| Linux ARM64 | `ffmpegpp_*_arm64.deb` | ARM64 设备选此包，不能与 amd64 混用 |
| macOS | `FFmpeg++_v*_macOS.dmg` | 发布流程目标为 Intel + Apple Silicon Universal 包 |
| Android | `app-release.apk` | 当前为 arm64-v8a，最低 Android 8.0 |

`*` 表示随版本变化的文件名部分。上表说明仓库的打包目标，实际可下载内容以那次 Release 的附件为准。当前手册对应 `6.0.0-beta3+2` 开发源码，旧安装包的菜单或功能可能不同。

## 2. 安装并启动

### Windows

运行安装程序，按向导完成安装，再从快捷方式打开 FFmpeg++。若使用自行编译的运行目录，应保留程序旁的动态库、Flutter 数据和资源，不要只复制主程序；目录组成见[Windows 编译](../build/windows.md)。

### Linux

在下载目录运行以下命令，将文件名换成实际下载的包名：

```sh
sudo apt install ./ffmpegpp_版本号_amd64.deb
```

ARM64 设备改用对应的 arm64 包。APT 会解析安装所需依赖；单独执行 `dpkg -i` 不会自动下载缺失依赖。若已有安装因依赖问题未完成，可以执行 `sudo apt --fix-broken install`。安装后从应用菜单启动。

音频试听需要 libmpv，当前 Debian 包将 `libmpv2 | libmpv1` 列为推荐依赖。缺少时，试听会提示安装运行库：新版 Ubuntu / Debian 通常使用 `sudo apt install libmpv2`，Ubuntu 22.04 等较旧发行版可使用 `sudo apt install libmpv1`。这项依赖用于试听，不等于 FFmpeg 转码引擎。

### macOS

打开 DMG，将应用拖到“应用程序”后启动。若系统对未签名或未经公证的应用给出提示，应先核对下载来源，再按系统提供的“打开”或“仍要打开”流程操作。源码构建与架构检查见[macOS 编译](../build/macos.md)。

### Android

下载 APK，按系统提示允许当前下载来源安装应用。首次选择文件、发送通知时，按需要授予对应权限。Android 版随 APK 打包原生后端、FFmpeg 和 ffprobe，通常无需另装这些程序。

## 3. 检查媒体处理环境

桌面端需要同时具备三个部分：能启动的应用界面、可连接的原生后端，以及可用的 **FFmpeg 和 ffprobe**。ffprobe 用来读取时长、尺寸和轨道，缺少它也可能导致导入或后续处理失败。

在 **设置 → 处理 → FFmpeg** 中检查状态。缺少工具时，可打开安装助手：

| 系统 | 安装助手提供的方式 |
| --- | --- |
| Windows | Winget，或手动下载并导入 FFmpeg、ffprobe 两份 ZIP |
| Linux | 根据系统使用 apt、dnf 或 pacman |
| macOS | 使用已安装的 Homebrew |

安装助手可能需要联网和系统授权。压缩包导入是 Windows 的入口。若工具已装在终端环境中，可辅助运行：

```sh
ffmpeg -version
ffprobe -version
```

终端找到程序，只说明该终端的 PATH 正确；从桌面菜单启动应用时，环境可能不同，因此还要核对应用内状态。

## 4. 选择输出位置并试跑

1. 在设置中确认语言，选择方便查找、具有写入权限的输出目录。
2. 准备一份十几秒的视频，添加到“项目”，等待时长和媒体信息显示。
3. 按[第一个任务](./first-task.md)截取其中一段。
4. 到队列中开始处理，完成后打开成品，检查时长、内容和输出位置。

Android 文件选择器可能返回云端或文档提供者的引用，应用需要先准备可读副本。容器的部分导入入口仍要求本地路径；遇到此类限制时，先将文件下载到可访问的本地目录，详见[媒体导入](../features/project.md)。

## 遇到问题时

| 现象 | 下一步 |
| --- | --- |
| 界面正常，提示后端未连接 | 检查安装目录是否完整；自行编译者看[构建排障](../build/troubleshooting.md) |
| 文件出现但时长为空、解析失败 | 检查 ffprobe、文件权限和媒体内容 |
| 能保存流程，但队列执行失败 | 展开任务的错误、实际命令和日志，检查编码器与参数 |
| 处理成功但不知道文件在哪 | 在队列任务上选择“打开文件”或“打开所在位置” |

完成首次检查后，继续阅读[界面导览](./interface.md)。
