# 维护文档与本地预览

帮助站是仓库中的独立文档子项目，其依赖位于 `docs/`。编写文档无需编译 Flutter 或 C++。

## 初次运行

准备 Node.js 22 或更高版本和 npm，从仓库根目录执行：

```sh
npm --prefix docs ci
npm --prefix docs run docs:dev
```

终端会输出访问地址。默认站点带有 `/FFmpeg_plus_plus/` 前缀，访问时应保留该路径。停止预览时，在终端按 Ctrl+C。

| 操作 | 仓库根目录下的命令 |
| --- | --- |
| 开发预览，保存后自动更新 | `npm --prefix docs run docs:dev` |
| 生成静态站点 | `npm --prefix docs run docs:build` |
| 查看生产构建效果 | `npm --prefix docs run docs:preview` |
| 检查节点图示例 | `npm --prefix docs run docs:check-examples` |

节点示例检查另外需要 Python 3.9+；Windows 可以直接用 `py -3 docs/public/examples/fppx_tool.py check docs/public/examples`。

## 生产构建产物

```sh
npm --prefix docs run docs:build
npm --prefix docs run docs:preview
```

静态文件输出到 `docs/.vitepress/dist/`。这才是部署目录，既不是 Markdown 源目录，也不是整个仓库。

开发服务器能够启动，不代表生产构建一定通过。提交前至少应运行一次 build，并检查修改过的页面。

## 文档职责与适用版本

| 分区 | 负责内容 | 维护边界 |
| --- | --- | --- |
| guide、features、settings | 用户场景、操作步骤、配置条件和结果检查 | 不重复完整 ABI 或内部实现报告 |
| nodes | 画布操作、各节点参数、组合语义和执行限制 | 字段编码链接 node-files，插件契约链接 plugins |
| node-files | 图 JSON、封装和文件格式兼容 | 区分教程 Schema、原生格式校验和实际执行 |
| plugins | 使用入口、开发流程、外部 API、SDK、安全和内部架构 | API 为字段与 ABI 主参考，其他页交叉引用 |
| build、development | 工具链、平台构建、模块分工和原生接口 | 构建成功不等于真实设备验收 |
| reference | 版本与迁移、问题、快捷键和术语 | 版本结论需有标签树或发行证据 |
| deployment | 文档写作、检查与站点部署 | 与应用构建、软件发布分别说明 |

当前手册覆盖开发工作区，版本基线与待核实信息集中在[版本与迁移](../reference/versions.md)。GitHub 的 main 源码链接便于定位当前文件，行号可能随改动变化；历史结论使用提交或标签链接。未提交实现尚无可公开定位的提交，发布时需补上对应证据。

日志、实验采样和本机验证产物不进入源码或公开站点。依赖、缓存、字节码和生成目录不作为正文阅读对象；提交锁文件时仍需检查依赖版本与清单一致。

## 新增一页的顺序

1. 在相应章节目录创建 Markdown，写一个清楚的一级标题。
2. 按“场景 → 操作 → 检查结果 → 限制”组织需要动手的内容。
3. 在 `.vitepress/config.mts` 的侧边栏中加入页面。
4. 用相对 `.md` 链接连接相关页面，检查目标文件存在。
5. 执行构建，再预览长表格、代码块和手机宽度。

代码示例中的字段应与实际模型一致，UI 名称应根据当前中文界面核对。源码依据应链接到仓库页面；不要使用跳出 docs 的相对路径，否则文档站无法定位源码。

## 图片与可下载示例的存放位置

- 图片放在 `docs/public/images/`，Markdown 中用 `/images/文件名` 引用。
- 可下载脚本、JSON 和 .fppx 放在 `docs/public/examples/`。
- 使用普通 Markdown 链接引用 `/examples/文件名`，让 VitePress 处理部署前缀。
- 修改 JSON 后同步重新封装 .fppx，并检查往返；不要仅更新 Markdown 示例片段。

构建会原样复制 public 目录中的文件，因此该目录仅应包含明确需要公开的资源。日志、用户配置、密钥、实验采样和临时输出均不应放入该目录。

## 提交前检查

从仓库根目录运行：

```sh
npm --prefix docs run docs:check-examples
python3 plugin_sdk/tools/sync_assets.py --check
npm --prefix docs run docs:build
git diff --check -- docs
```

这些检查分别验证图示例的基本结构、SDK 与公开 Schema 镜像的一致性、站点死链和渲染、补丁空白。VitePress 构建不能证明标题锚点、下载示例语义或第三方链接长期有效；还须核对页面交叉引用和下载目标。全库审查应逐份记录阅读进度，不能用通过构建替代阅读全文。

基础示例应另做旧版 pack/unpack 往返，比较恢复 JSON 与源文件；已有 .fppx 也要解包比对。涉及新版文件接口时，用实际平台的后端验证导入及新版再导出/导入，并记录库版本和验证范围。插件 fixture、WASM 和插件包应核对清单元数据；SDK 改动后按[SDK 验证](../plugins/sdk.md)重建，不将历史下载包当作当前源码产物。

### 2026-12-09 文档重写的验证范围

本次按 `6.0.0-beta3+2` 当前工作区核对，使用 Node.js 24.22.3、Python 3.13.5 和 VitePress 1.6.4。四份图 JSON 的教程结构检查通过，SDK 的 35 项源资产与 8 份公开 Schema 镜像一致，文档生产构建通过。另使用实际 Markdown 渲染器检查正文的本地链接、标题锚点和 JSON 代码块。

节点文件教程中的 Python 代码已原样提取执行，截取、波形和控制图均完成 V3 语义往返；新增的[波形图 V3 下载文件](/examples/audio-waveform-v3.fppx)与 JSON 源稿一致。现有 Linux 后端还验证了 legacy 迁移、默认 V2、扩展字段、AES-128/256、口令错误、损坏文件和未知扩展保护；这些检查不运行真实媒体。

插件示例验证包括 3 个 Wasm 示例共 85 个 Node 自测及 5 个纯数据包打包，均成功。SDK Python 单元检查为 17 项中 13 通过、4 因未安装可选 jsonschema 跳过，细节见[SDK 验证](../plugins/sdk.md)。平台编译教程按脚本、工具帮助和 CI 核对，未重新进行四平台完整编译、签名或设备验收。构建仍有资源 chunk 大小警告；不影响本次页面生成。

## 修改版本与依赖

本项目默认锁定 VitePress 1.6.4，并使用默认主题。`package-lock.json` 用于复现依赖安装；计划升级依赖时，应同时检查构建、搜索和实际页面，并提交清单文件与锁文件。

VitePress 官网当前主线教程可能使用预发布版本。本帮助站采用稳定版的相同入门结构，并以实际构建通过的配置为准；编写 Markdown 时无需自动采用预发布依赖。

`.vitepress/cache/`、`.vitepress/dist/` 和 node_modules 已列入文档子项目的忽略规则，提交源码时不应包含这些目录。

参考：[VitePress 快速开始](https://vitepress.dev/zh/guide/getting-started)、[稳定版入门](https://vuejs.github.io/vitepress/v1/zh/guide/getting-started)。
