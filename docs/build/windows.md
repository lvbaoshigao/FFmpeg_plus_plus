# 在 Windows 上构建

本教程在 **Windows x64** 上生成可运行的桌面目录，再说明开发调试与安装器的区别。先完成[获取仓库和 SDK 准备](./index.md)，以下命令从仓库根目录、在 PowerShell 7 中执行。

## 1. 准备 Windows 工具链

安装 Flutter，推荐与 CI 相同的 **3.50.0**。安装 Visual Studio，并选中“使用 C++ 的桌面开发”、MSVC x64 编译工具和 Windows SDK。CMake 至少为 3.20；仓库后端默认生成器是 **NMake Makefiles**，由 MSVC 环境提供 NMake。VS Code 编辑器本身不能替代这些组件。

```powershell
flutter --version
flutter doctor -v
cmake --version
pwsh --version
```

后端脚本会通过 Visual Studio Installer 的 `vswhere` 选择 C++ 工具链、加载 `vcvars64.bat`，不要求你手工猜测编译器安装路径。首次开启 WASM 插件宿主的 CMake 配置还会获取固定版本的 WAMR 源码；离线准备见[构建前准备](./index.md#wasm-插件宿主是否需要额外安装)。

## 2. 编译 C++ 后端

```powershell
pwsh -NoProfile -File ./build/windows/build_backend.ps1
if ($LASTEXITCODE -ne 0) { throw "后端构建失败" }
Test-Path ./server_cpp/build_win/ffmpegpp.dll
```

最后一条应输出 `True`。默认配置是 Release，输出为 `server_cpp/build_win/ffmpegpp.dll`。脚本会核对编译器、SDK、生成器、源码位置的缓存指纹；工具链发生变化时，只清理它识别出的后端构建目录。配置失败会立即停止，不要继续拿旧 DLL 打包。

需要传递 CMake 参数时，在当前 PowerShell 中调用脚本，例如预先准备了对应版本的 WAMR 源码：

```powershell
& ./build/windows/build_backend.ps1 -CMakeArguments @(
    '-DFFMPEGPP_WAMR_SOURCE_DIR=C:/deps/wasm-micro-runtime'
)
```

这里的路径需要替换为真实离线源码目录。常用脚本参数如下：

| 参数 | 默认值与用途 |
| --- | --- |
| `-BuildDir` | `server_cpp/build_win`；自定义时应是后端源码下的独立构建目录 |
| `-Configuration` | `Release` |
| `-Generator` | `NMake Makefiles`；改变生成器会影响缓存与产物位置 |
| `-Parallel` | `0` 表示不另传 CMake 的并行选项 |
| `-CMakeArguments` | 传给配置阶段的字符串数组；标准插件宿主默认已开启 |

后文所有复制命令均按默认目录和生成器编写；调整参数后要对应修改路径。

## 3. 构建界面并组装运行目录

```powershell
Push-Location ./ffmpegpp_gui
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "依赖解析失败" }
    flutter build windows --release --no-pub
    if ($LASTEXITCODE -ne 0) { throw "Windows GUI 构建失败" }
} finally {
    Pop-Location
}

$Release = './ffmpegpp_gui/build/windows/x64/runner/Release'
Copy-Item ./server_cpp/build_win/ffmpegpp.dll "$Release/ffmpegpp.dll" -Force
Get-Item "$Release/ffmpegpp_gui.exe", "$Release/ffmpegpp.dll"
& "$Release/ffmpegpp_gui.exe"
```

最后的文件信息应显示刚构建的文件，应用应能连接后端。完整运行目录为：

```text
ffmpegpp_gui/build/windows/x64/runner/Release/
  ffmpegpp_gui.exe
  ffmpegpp.dll
  flutter_windows.dll
  其他原生插件 DLL
  data/
```

分发时保留目录中的全部文件和子目录。界面程序会在自身附近查找后端；不能只复制 EXE，也不能只把 DLL 留在源码的后端构建目录。

## 4. 准备 FFmpeg 与 ffprobe

桌面构建脚本不编译或下载这两个工具。可用应用的安装助手准备，或先在系统 PATH 上提供适合 Windows x64 的版本：

```powershell
ffmpeg -version
ffprobe -version
```

若分发可移植目录，也可把 `ffmpeg.exe`、`ffprobe.exe` 放在主程序旁，应用会在没有有效自定义路径时检测它们。使用依赖其他 DLL 的 FFmpeg 发行包时，也要携带其依赖。用随包路径直接执行 `-version`，能避免误测到 PATH 上另一份工具。

**当前 Inno Setup 文件清单不会收录额外的 ffmpeg.exe / ffprobe.exe。** 把工具放进 Release 目录可用于可移植运行，但不表示现有安装器会将它们装入用户机器。按仓库当前安装器打包时，仍需由安装后的应用助手、系统 PATH 或用户配置提供工具。

## 开发运行与后端更新

首次调试也要先创建 Debug 目录并复制后端。从仓库根目录执行：

```powershell
Push-Location ./ffmpegpp_gui
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "依赖解析失败" }
    flutter build windows --debug --no-pub
    if ($LASTEXITCODE -ne 0) { throw "Debug 构建失败" }
    Copy-Item ../server_cpp/build_win/ffmpegpp.dll ./build/windows/x64/runner/Debug/ffmpegpp.dll -Force
    flutter run -d windows --no-pub
} finally {
    Pop-Location
}
```

上述方式可复用 Release 后端调试 Dart 界面。修改 C++ 后停止应用、重新运行后端构建、再复制新 DLL；Flutter 热重载不会更新已加载的原生库，运行中 DLL 也可能被系统锁定。

## 可选：制作 Inno Setup 安装器

先确认 Release 目录运行正常，安装 Inno Setup 6，并将仓库提供的简体和繁体语言文件放入该安装的 Languages 目录。下面沿用 CI 的暂存布局：把运行目录内容放进仓库根 `build`，再运行安装器编译器。

```powershell
$Release = './ffmpegpp_gui/build/windows/x64/runner/Release'
Copy-Item "$Release/*" ./build -Recurse -Force
$Iscc = "${env:ProgramFiles(x86)}/Inno Setup 6/ISCC.exe"
$Languages = "${env:ProgramFiles(x86)}/Inno Setup 6/Languages"
Copy-Item ./make/ChineseSimplified.isl "$Languages/ChineseSimplified.isl" -Force
Copy-Item ./make/ChineseTraditional.isl "$Languages/ChineseTraditional.isl" -Force
& $Iscc '/DMyAppVersion=6.0.0-beta3' ./make/setup.iss
if ($LASTEXITCODE -ne 0) { throw "Inno Setup 打包失败" }
```

`build` 目录本身包含项目脚本，**不要为了暂存而清空或删除整个目录**。若 Inno Setup 装在其他路径，修改以上路径；复制到其安装目录可能需要相应写入权限。

输出为 `dist/FFmpeg++_v6.0.0-beta3_setup.exe`。安装器收集主程序、暂存目录顶层的全部 DLL 与 data 资源；它不自动安装目录中缺失的 VC++ 运行时，也不代做代码签名。请在干净的 Windows x64 目标机上检查安装、启动、后端连接和短素材处理。

## 源码依据

[MSVC 初始化](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/windows/setup_msvc.ps1)、[后端构建脚本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/windows/build_backend.ps1)、[Windows CMake](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/windows/CMakeLists.txt)、[原生库查找](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/main.dart)、[Inno Setup 清单](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/make/setup.iss)与[发布工作流](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.github/workflows/build-release.yml)。遇到错误时继续看[构建排障](./troubleshooting.md)。
