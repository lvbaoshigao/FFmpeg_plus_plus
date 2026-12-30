# 编译并运行第一个插件

> 本页保留 Flutter `main` 宿主与共享 SDK 的历史参考。Qt `qt-ui-port` 的安装入口、声明式宿主节点与执行边界以 [Qt 插件系统](./index.md) 和 [Qt 能力与开发](./qt-capabilities.md) 为准。Qt 通用 WASM 队列执行、宿主 I/O 与媒体分析续调尚未接通，不能按下文 Flutter 执行步骤推断可用。

本教程面向会运行终端命令的插件作者，使用当前工作区 **6.0.0-beta3+2** 的 SDK。目标是编译现成 Audio Gain 节点，把测试音频降低 6 dB，再了解如何开始修改。若只想制作主题、语言或图标，从[数据包教程](./contributions.md)开始，无需编译器。

## 1. 取得 SDK 并保留目录结构

在应用插件页点击“新建插件 · 导出 SDK”，选择 ZIP 保存位置并解压。仓库开发者可以直接进入 plugin_sdk 目录。以下命令都在 **SDK 根目录**执行，即同时有 include、schema、examples、tools 的目录。

SDK 带 ABI 头文件、有界 JSON/FFmpeg 计划 helper、源码示例、数据包示例、Schema 和构建工具；它不捆绑编译器、Flutter、FFmpeg、libc、WASI 或凭据。导出的 SDK 不需要完整应用源码即可构建示例。

## 2. 准备工具链

| 工具 | 要求与用途 |
| --- | --- |
| Python | 3.9+，运行标准库构建脚本和 ZIP 打包 |
| clang 与 wasm-ld | 支持 wasm32 的 LLVM 工具；可来自 LLVM、WASI SDK 或 Emscripten |
| Node.js | 执行 Wasm 自测；编译本身不需要，运行应用也不依赖它 |
| FFmpeg 命令行 | 仅用于下面在开发机生成/分析测试媒体；与插件编译无关 |

先检查当前工具：

~~~sh
python3 --version
clang --version
wasm-ld --version
node --version
~~~

工具链不在 PATH 时可显式传路径：

~~~sh
python3 tools/build_plugin.py --clang /opt/wasi-sdk/bin/clang --wasm-ld /opt/wasi-sdk/bin/wasm-ld --self-test
~~~

Windows PowerShell 可将 python3 换成 py -3，并使用本机路径：

~~~powershell
py -3 tools/build_plugin.py --clang "C:/tools/wasi-sdk/bin/clang.exe" --self-test
~~~

builder 也识别 WASI_SDK_PATH/bin/clang 与 EMSDK/upstream/bin/clang。使用 Emscripten 时传 clang，不能用 emcc 默认生成的 JS 胶水。实际目标固定 --target=wasm32 -nostdlib；不会生成普通 WASI 可执行文件，不调用 _start。C++ 为 C++17，无标准库、异常或 RTTI。

## 3. 编译、自测与打包

~~~sh
python3 tools/build_plugin.py --self-test
~~~

默认选择 examples/audio-gain，输出 dist/audio-gain.fppplugin。脚本从清单生成元数据头，在临时目录编译及链接，然后真实实例化 Wasm 自测；编译/测试失败返回非零退出码，不自动下载依赖。

成功时应看到 PASS 与 Package 路径。当前示例有 16 个用例，覆盖元数据、表单、合法增益、越界值、错误媒体/节点和过长请求。需要保留原始模块与请求/预期响应时：

~~~sh
python3 tools/build_plugin.py --output dist/audio-gain.fppplugin --emit-wasm dist/audio-gain.wasm --self-test --fixtures dist/audio-gain-selftest.json
~~~

如果提示找不到链接器，给 --wasm-ld 传实际路径，例如 wasm-ld-19。不要仅把手写清单压进 ZIP 后声称已有节点，包必须包含匹配元数据的真实模块。

## 4. 安装并启用

1. 在设置的实验性功能中打开“启用插件系统”，进入插件页。
2. 点击“导入插件”，选择 dist/audio-gain.fppplugin。检查安装预览并确认，新包保持禁用。
3. 点击“启用插件”，核对来源，确认风险和预览版稳定性提示。示例声明文件读写为 false、network 为空，无需额外授权。
4. 确认卡片显示已启用。“节点配置”中 Audio Gain 应处于可用状态。

启用时，宿主调用 Basic_info/Node_info 并与安装清单比较。后端未提供 Wasm、声明的版本不兼容或元数据不符都会失败，按实际错误处理；开关开启不等于后端已经可用。详细授权与生命周期见[使用指南](./usage.md)。

## 5. 用实际音频检查效果

在装有 FFmpeg 的开发机生成 1 秒测试音频：

~~~sh
ffmpeg -f lavfi -i "sine=frequency=440:duration=1" -c:a pcm_s16le input.wav
~~~

1. 在应用导入 input.wav，打开节点编辑器，添加 Audio Gain。
2. 连接“音频开始 → Audio Gain → 输出”。选择不同的输出名，避免把输入当作输出。
3. 将 Gain (dB) 设为 -6，通过普通任务队列运行。
4. 另外运行一次 0 dB，保存为另一文件，用听感、波形或音量分析比较实际结果。

Wasm 返回的业务 JSON 是：

~~~json
{"operation":"audio.volume","decibels":-6}
~~~

宿主把它校验为音频音量操作，再提交现有处理任务；guest 不接收输入/输出路径，也不会直接启动 FFmpeg。可用下列命令检查两个文件的 mean_volume/最大音量差：

~~~sh
ffmpeg -i output-minus6.wav -af volumedetect -f null -
ffmpeg -i output-0.wav -af volumedetect -f null -
~~~

在同样编码设置下，前者应比后者降低约 6 dB。节点出现或包导入成功只证明前半流程，不代替产物检查。IsLogic=true 表示该节点接受现有使能控制连接，不是新的逻辑门类型。

## 6. 阅读示例，再修改一处行为

依次查看清单的 Basic_info、Node_info.fields 和插件源码的 Node_execute。Audio Gain 的 decibels 范围为 -60..12，默认 -6；业务只读取此参数并返回安全操作。

第一次可以仅把字段默认值从 -6 改为 -3，保留 ID、参数范围和源码逻辑，重新编译、自测，再在新节点中检查默认值。已保存节点已有自己的参数，不会因为改默认值自动变成 -3。

要与已安装示例并存，先修改插件 ID 和名称；要覆盖自己已安装的同 ID 包，则必须提高 Basic_info.Version，安装后重新启用。不要只改增益范围而忘记源码和用例的相应校验。新建最小源码节点、增加字段、声明共享设置的细分步骤见[开发教程](./development.md)。

## 7. 再试多节点 C/C++ 示例

~~~sh
python3 tools/build_plugin.py --example examples/media-toolkit --output dist/media-toolkit.fppplugin --emit-wasm dist/media-toolkit.wasm --self-test --fixtures dist/media-toolkit-selftest.json
~~~

此示例从 build.json 读取 C++ 分派与 C 滤镜源文件，自动发现 selftest.json 并执行当前 57 个用例。安装并启用后可分别验证：

| 节点图 | 实际目标 |
| --- | --- |
| 视频开始 → Video Tone → 输出 | 调亮度、对比度、饱和度或灰度 |
| 音频开始 → Audio Normalize → 输出 | 按 podcast/broadcast/streaming 生成响度规范计划 |
| 音频开始 → Audio Waveform → 输出 | 从音频生成一张 PNG 波形 |

这些业务依赖后端开放 ffmpeg.execute，且 FFmpeg 包含 eq/hue/loudnorm/showwavespic。清单还展示插件设置、颜色、分类、连接限制及可选产物声明；当前示例业务仍总是返回媒体计划，不是所有扩展行为的端到端演示。

## 8. 试用需要真实分析的节点

Media Toolkit 的 Audio Normalize 仍是单遍目标滤镜示例。两遍响度、只裁首尾静音和自动黑边裁切使用三个独立包：Loudness Normalize、Silence Trim、Auto Crop。它们要求当前宿主/后端提供 media_analysis.v1；只有插件开关开启、包安装成功或ffmpeg.execute列表存在并不足够。

从已导出的SDK根目录按[三个分析插件how-to](./sdk.md#构建并运行三个分析插件)分别构建并自测，再导入应用运行真实媒体。新增[分析helper](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/include/ffmpegpp_media_analysis.h)仍使用ABI v1两导入；guest只得到当前输入的有界测量摘要，文件权限仍全部为false。Node自测中的数值标为synthetic，不会调用FFmpeg；最终响度、内部停顿、裁切尺寸与取消/发布仍要在目标宿主核验。

源码依据：[Audio Gain 清单](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/examples/audio-gain/manifest.json)、[Audio Gain 源码](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/examples/audio-gain/plugin.c)、[Media Toolkit](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/plugin_sdk/examples/media-toolkit)、[构建器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/tools/build_plugin.py)。
