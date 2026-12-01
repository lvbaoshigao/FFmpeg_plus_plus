# SDK 构建、测试与发布

本页对应[当前开发工作区](../reference/versions.md)。应用插件页导出的是源码 SDK；站点已有插件包是单独维护的历史下载产物，两者不会自动同步。清单字段和 ABI 以 [API 参考](./api.md)为准。

## 编译示例

以下命令均在**解压后的 SDK 根目录**执行；仓库开发者可进入仓库的 `plugin_sdk/` 后使用相同命令：

```sh
python3 tools/build_plugin.py --self-test
python3 tools/build_plugin.py --example examples/media-toolkit --output dist/media-toolkit.fppplugin --emit-wasm dist/media-toolkit.wasm --self-test --fixtures dist/media-toolkit-selftest.json
python3 tools/build_plugin.py --example examples/theme-ai --output dist/theme-ai.fppplugin
```

第一条默认输出 `dist/audio-gain.fppplugin`，第二条在本地生成 Media Toolkit 模块、包和 fixture，第三条只打包数据，无需编译器。工具链安装和 Windows 用法见[入门教程](./getting-started.md)。Python 需 3.9+；运行显式自测、指定 fixture 或示例自动选择的测试文件时需要 Node.js。

编译器通过参数传入，不执行 shell 字符串，也不自动下载依赖。C/C++ 使用 freestanding WASM；支持的 import/export、helper 和禁止项见 [API 的 WASM ABI](./api.md#wasm-abi)。`--source` 相对选定示例目录，`--example`、显式输出及外部测试文件的相对路径按当前命令目录解析。

## 示例与 fixture

| SDK 目录 | 展示内容 |
| --- | --- |
| `examples/audio-gain` | 最小音频操作，宿主字段与参数拒绝 |
| `examples/video-flip` | 视频操作和 select 字段 |
| `examples/media-toolkit` | C/C++ 多源三节点、受限 FFmpeg 计划、跨媒体输出及扩展声明 |
| `examples/theme-ai` | 无 WASM 的主题/AI 数据包，含背景透明度和移动主题声明 |

Media Toolkit 的清单声明设置、默认颜色、分类、连接限制和可选输出能力；当前 guest 业务仍返回 FFmpeg 计划，不能把这一示例当作全部扩展行为已被端到端覆盖的证据。无产物、设置与上下文形状另可查看[协议 fixture](/examples/plugin-fixtures/protocol-fixture.json)，它只含 JSON 契约测试数据，没有可执行模块。

示例的 `build.json` 选择源文件，`selftest.json` 存在时会自动运行；`--test-cases` 可选择外部套件。每个单步用例包含名称、导出、请求和预期响应；多步用例逐轮给出请求，步骤可继承用例导出。每次调用均用新 WASM 实例，因此续调状态必须明确写入请求。即使使用自定义套件，也会独立比较清单元数据。

### 历史下载产物

截至本次核对，站点保留以下下载供基础流程演示：

| 下载 | 与当前 SDK 的关系 |
| --- | --- |
| [Audio Gain](/examples/plugin-demo.fppplugin) 与 [Video Flip](/examples/video-flip.fppplugin) | 包内清单仍与对应 SDK 示例一致；本次没有重编译或证明字节级可复现 |
| [Media Toolkit](/examples/media-toolkit.fppplugin) 与[公开 fixture](/examples/plugin-fixtures/media-toolkit-selftest.json) | 保留三种基础媒体操作；缺少当前清单的设置、必需能力与新增节点元数据，不演示这些扩展 |
| [主题/AI 数据包](/examples/plugin-theme-ai.fppplugin) | 保留玻璃主题和 AI 目录；未包含当前源码新增的背景透明度与移动主题字段，也未携带壁纸 |

公开 Media Toolkit fixture 与 SDK 同为 57 组用例，其中节点元数据用例已与当前清单不同。请使用上方命令在本地生成与当前 SDK 匹配的一组清单、WASM、包和 fixture；不要只更新 JSON 预期而沿用旧模块，也不要把历史包写成“由当前 SDK 生成”。

## 资产镜像与导出

以下只用于**仓库维护者**，下载的 SDK 不含仓库测试与同步工具。在**仓库根目录**执行：

```sh
python3 plugin_sdk/tools/sync_assets.py --check
python3 -B -m unittest discover -s plugin_sdk/tests -p 'test_*.py' -v
```

SDK 源文件是唯一编辑源。维护 headers、Schema、examples 或 tools 后，先更新同步工具的源文件列表，再在仓库根目录运行 `python3 plugin_sdk/tools/sync_assets.py` 并重新执行只读 `--check`。该同步同时维护 Flutter 资产与公开 Schema，不能只手工改镜像文件。同步不会重编译站点已有示例包。

Flutter 的 `PluginSdk.createArchive()` 从资产索引逐字节生成 ZIP，扁平资产名里的双下划线会恢复为原目录路径。安装 Flutter 并把 `flutter` 加入 PATH 后，从**仓库的 `ffmpegpp_gui/` 目录**验证实际导出：

```sh
flutter test --no-pub --reporter expanded ../plugin_sdk/tests/sdk_export_test.dart
```

这条命令使用已解析的依赖；首次运行先按项目开发说明准备依赖。Flutter 安装路径由开发环境决定。

## 发布前检查

1. 用目标宿主实际构建检查清单语义、版本范围和必需能力，不把示例 `app_version` 当作发布支持证明。
2. 同时更新清单与生成元数据，运行 guest 自测，再在应用内安装、启用并处理可重复的测试媒体。
3. 需要 FFmpeg 计划时，验证实际后端能力以及所选编码器/滤镜；检查权限拒绝、预算、取消和插件状态变化。
4. 需要无产物行为时，检查依赖支路、独立分支、循环和重试；计划路径不能代替本次真实产物。
5. 含壁纸时，将引用的资源放进 ZIP 并验证扩展名、magic、解码及资源预算。当前构建脚本只自动收集清单、模块和声明图标，**不会自动收集主题壁纸**；仅在清单加入引用会在导入时因缺资源失败。详见[安全预算](./security.md#壁纸主题)。
6. 记录工具链、宿主构建、命令退出码、fixture hash 和未覆盖平台，核对下载资源与说明一起更新。

SDK 源码沿用仓库 MIT 许可证。发布包不应携带凭据或与插件无关的工具链和运行时。
