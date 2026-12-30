# 在 Windows 上构建

本页适用于 qt-ui-port，在 Windows x64 原生宿主上构建。Qt 界面与 C++ 后端由根 CMake 一起配置，先完成[通用工具链准备](./index.md)。

## 准备工具链

安装 Visual Studio 的“使用 C++ 的桌面开发”、MSVC x64 和 Windows SDK，以及 CMake 3.21+、Ninja、Python 3、Node.js、Git Bash 和 Qt 6.8+。当前工作流固定 Qt 6.8.2 的 win64_msvc2022_64。不要混用 MinGW 版 Qt 与 MSVC 后端。

完整本地测试需要 LLVM 的 clang.exe 与 wasm-ld.exe，以及 FFmpeg、ffprobe。工作流使用 vcpkg 的 zlib:x64-windows-static-md，应用保持 MSVC 动态运行库。以下示例假设 vcpkg 位于 C:/vcpkg，请按实际安装修改。

在 PowerShell 中运行 MSVC 初始化脚本，保持同一终端继续构建。脚本校验 x64 编译器与 Windows SDK，并只导出构建需要的环境。

```powershell
& ./build/windows/setup_msvc.ps1
& C:/vcpkg/vcpkg.exe install zlib:x64-windows-static-md
if ($LASTEXITCODE -ne 0) { throw 'zlib 安装失败' }
qmake -query QT_VERSION
cmake --version
```

将 Qt、LLVM、Python 和 Ninja 放入 PATH。插件测试通过 CLANG 指定 WASM 工具，普通 C++ 编译由 MSVC 完成。

## 构建与启动

以下在同一个 PowerShell 终端调用 Git Bash，明确设置安装目录。

```powershell
$GitBash = 'C:/Program Files/Git/bin/bash.exe'
$env:FFMPEGPP_DESKTOP_STAGE = Join-Path $PWD 'artifacts/qt-stage'
$CMakeArguments = @(
    '-DCMAKE_TOOLCHAIN_FILE=C:/vcpkg/scripts/buildsystems/vcpkg.cmake'
    '-DVCPKG_TARGET_TRIPLET=x64-windows-static-md'
)
& $GitBash build/build_desktop.sh windows @CMakeArguments
if ($LASTEXITCODE -ne 0) { throw 'Qt 桌面构建失败' }
& ./artifacts/qt-stage/bin/ffmpegpp_qt.exe
```

脚本默认 Release、插件开启并运行完整 CTest，随后执行 windeployqt。最终目录包含 bin/ffmpegpp_qt.exe、后端 DLL、Qt DLL、platforms 与 TLS 插件。Schannel TLS 后端使用 Windows 系统证书库。

保持完整 staging 相对路径，单独复制 EXE 无法保留全部依赖。

## Windows 随包 FFmpeg

Qt 安装包工作流通过 MSYS2 UCRT64 从固定源码归档编译 FFmpeg 8.0.2，包含 H.264、HEVC、MP3、Opus 与 AAC 编码。源码下载和运行库分别缓存，运行库缓存键包含构建脚本、验收脚本与完整工具链包版本。命中后仍校验文件摘要。

体积控制采用共享 FFmpeg DLL、体积优化与符号剥离，不打包 ffplay、开发头文件、导入库或中间对象。媒体运行库有 180 MiB 体积门限，源码与许可单独统计并随安装包保留。

本地需要相同随包媒体工具时，在已安装工作流所列编译依赖的 MSYS2 UCRT64 终端，从仓库根执行。

```sh
export FFMPEGPP_MEDIA_CACHE="$PWD/artifacts/windows-media-cache"
bash build/windows/build_ffmpeg.sh
```

回到构建应用的 PowerShell 终端，设置 FFMPEGPP_BUNDLED_MEDIA 指向该缓存的 runtime 子目录，再运行桌面脚本。脚本会复制工具、DLL、源码和许可。普通本地构建也可以通过 PATH 或应用设置使用已有 FFmpeg，需同时提供 ffmpeg 与 ffprobe。

## 制作安装器

先完成部署和本地验收，再安装 Inno Setup 6。安装器递归收集 SourceRoot 指定的 staging，保留 Qt 与媒体工具的子目录。

```powershell
$Iscc = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6/ISCC.exe'
$Languages = Join-Path (Split-Path $Iscc) 'Languages'
Copy-Item ./make/ChineseSimplified.isl "$Languages/ChineseSimplified.isl" -Force
Copy-Item ./make/ChineseTraditional.isl "$Languages/ChineseTraditional.isl" -Force
$Stage = (Resolve-Path ./artifacts/qt-stage).Path
& $Iscc '/DMyAppVersion=6.0.0-beta3' "/DSourceRoot=$Stage" ./make/setup.iss
if ($LASTEXITCODE -ne 0) { throw '安装器构建失败' }
```

输出为 dist/ffmpegplusplus_6.0.0-beta3_windows_setup.exe。安装包 Actions 默认 Release，跳过执行测试，仅上传安装器。编译缓存和独立 Quality Gate 见[构建入口](./index.md#actions-与缓存)。

旧文档中的 Flutter Release 目录和单独复制后端步骤属于 main。mobile_UI 是独立原生 Android 分支。Windows 实际安装、启动与短素材处理需在目标机验证，继续参阅[构建排障](./troubleshooting.md)。
