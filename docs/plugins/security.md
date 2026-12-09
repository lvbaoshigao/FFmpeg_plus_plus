# 插件安全、权限与兼容性

本页按当前工作区 **6.0.0-beta3+2** 解释宿主实际执行的边界。插件系统在 6.0.0 beta 开发阶段引入；历史 beta1/beta2 标签不含该系统。用户操作见[安装与使用](./usage.md)，精确字段见[API](./api.md)。

## 执行边界

Wasm guest 只通过 request_read、response_write 两个导入交换 JSON。它可以计算参数、读取无路径元信息、提交已允许的媒体操作，或在 Node_execute 请求受限私有文件/HTTPS GET。它没有 shell、任意 FFmpeg 参数、原生 DLL/SO、Widget 注入、WASI 或系统文件描述符。

原生后端使用 WAMR 解释执行，隔离方式是**同进程 Wasm 陷阱与限额**，不是独立操作系统进程沙箱。包格式和权限检查不等于代码审计；启用前核对来源与实际功能。宿主会重新检查执行时的已安装声明、版本、节点开关和依赖，图中快照不授予执行能力。

## 资源预算与异常隔离

| 项目 | 默认值 | 当前上限 |
| --- | --- | --- |
| Wasm 线性内存 | 16 MiB | 64 MiB，同时受模块自身声明最大值约束 |
| guest 执行与宿主 I/O/续调 time_ms | 1000 ms | 5000 ms，整轮累计 |
| 单次 guest fuel | 1,000,000 | 10,000,000，重实例化时仍受整轮时间/I/O预算 |
| 请求与响应 JSON | — | 各 256 KiB |
| 每次入口 request_read / response_write | — | 最多读 16 次；恰好写 1 次 |
| 宿主 I/O 请求 | — | 整轮 16 次，请求 ID 不重复 |
| 单次内容，Base64 前 | — | 128 KiB |
| 整轮读/写/下载内容合计 | — | 2 MiB |
| 私有 data | — | 每插件 16 MiB、256 文件 |
| 插件设置 JSON | — | 64 KiB |
| ZIP 压缩/展开 | — | 16 MiB / 32 MiB |
| ZIP 条目 | — | 256 |
| manifest JSON / 单文件或模块 | — | 256 KiB / 8 MiB |
| Basic_info.Icon 封面 | — | 512 KiB，PNG/JPEG/WebP/GIF |

原生宿主排队、准备与传输另有预算：队列 10 秒、模块准备 5 秒、回复传输预留 5 秒；它们不应写成全算入 guest time_ms。当前后端报告可信 guest_us，管理器累计 guest 时间，再加宿主 I/O/处理；旧后端无 timing 时保守累计等待墙钟。重启实例、等待网络或继续回调不会重置逻辑调用预算。

模块还限制有界表、函数、局部变量及 JSON 深度；不允许 Core start、自动初始化、共享内存、线程或 SIMD。异常、非法内存范围、无效 UTF-8/JSON、无限循环、递归耗尽、超时和 fuel 耗尽均以插件错误结束。异步 I/O 应返回 continuation，不能靠忙等实现。

### 包路径

包内只允许最长 240 字符的可移植 ASCII 相对路径：字母、数字、下划线、点、连字符和斜杠。拒绝绝对路径、反斜线、drive/UNC、URL、空段、.、..、末尾点、Windows 设备名、大小写折叠后重复、符号链接与特殊文件。不要把平台自动规范化当作清理不可信路径的方法。

## 文件权限

清单声明 files.read/files.write，用户启用时逐项选择。未选即拒绝；声明本身不是授权，读与写分开检查。范围只在插件私有 data 内，不包括当前媒体、输出、应用配置或任意本地目录。相对路径、符号链接及容量每次检查；卸载会移除私有 data。

media.copy、audio.volume 等媒体操作使用图中当前输入及宿主管理输出，不需要因此授予 file.read/write。guest 不取得这些绝对路径；不能把路径塞进参数后要求后端按任意文件处理。应用内部 plugin_ffmpeg action 的路径只由宿主绑定，拒绝 URL、序列、相同输入输出和不安全目标，输出目录须已存在。

## 网络权限

network 只接受去重精确 HTTPS origin，例如 https://api.example.org；不能带通配符、凭据、查询、fragment 或实际路径。端口是 origin 的一部分。用户授权后也只有 http.get：没有自定义头、POST、Cookie、AI Key 或环境凭据。

宿主不跟随 3xx 重定向、不自动解压响应，并限制内容、时间和累计次数；一次 origin 授权不能跳转到另一来源。HTTP 4xx/5xx 可以作为有 status 的结果返回，guest 必须检查状态。权限、路径和普通网络错误以 host_response.ok=false 返回；超时、内容预算或取消则终止整轮，不能继续 guest。

AI 目录的服务端点只是用户准备导入的配置，不会授予 guest 网络权限，也不会在解析时请求服务。市场下载使用应用自己的下载流程和仓库令牌，与插件 http.get 授权分开。

## 媒体操作与能力协商

宿主用本次 host.operations、host.ffmpeg 公布允许语法。ffmpeg.execute 的参数最多 128 项，每项 8192 UTF-8 字节、总计 32768 字节，输入/输出路径由宿主绑定。允许列表不代表 FFmpeg 二进制一定含某编码器或滤镜；执行仍可能因缺实现而失败。

FFmpeg 媒体预算独立于 Wasm：墙钟最多 600 秒、输出 512 MiB、需缓冲媒体准入 256 MiB。长媒体反转、全音频可视化或无法可靠估算的扩张链可在准入阶段拒绝。这些是时间、输出和已知缓冲预算，不是全平台绝对 RSS 保证。guest 不能通过参数关闭限制。

节点 optional_output 必须先声明，再显式返回合法 none。错误、缺输入、零字节/旧输出和取消不能改为“无产物成功”；无产物只停止依赖数据支路，独立支路及本次已发布的真实循环产物保留。

新增能力通过 required_capabilities 协商，能力列表与权限独立。未知必需能力拒绝，不能用宽 app_version 或图快照绕过；完整 10 项见[宿主能力](./api.md#宿主能力)。

## 壁纸主题

wallpaper 只引用包内静态 PNG/JPEG/WebP。插件包的**单文件 8 MiB**先于壁纸处理层 16 MiB 源字节上限，所以不能打包更大的图片。压缩包 16 MiB、展开 32 MiB、256 条目仍生效；管理器按去重壁纸路径再计源资源合计 32 MiB。

检查包括扩展名、签名、真实解码格式、单帧与源像素不超过 32 × 1024 × 1024。宿主优化到 PNG，输出不超过 2 × 1024 × 1024 像素、16 MiB；解码/优化失败拒绝，没有直接复制原图回退。

builder 已自动收集 wallpaper.path 和图标等引用资源。预览只在内存，不写文件或配置；确认后生成宿主 background 副本。禁用或卸载插件不删除副本，也不覆盖用户之后修改的背景。主题只使用白名单设置，无法获得 AppConfig 引用或新渲染器。

## 语言、图标与技能

| 数据 | 校验与生命周期 |
| --- | --- |
| 语言 | strings 最多 4096 项、紧凑 UTF-8 JSON 192 KiB；单条最多 8192 UTF-16 code unit、禁 NUL。启用时发布，禁用时回退；未翻译入口仍使用内置文本 |
| 图标 | 静态 PNG/JPEG/WebP，每张 512 KiB、每边 1024 像素，每包 128 项/4 MiB；选择前完整解码，动画拒绝，失败或禁用使用内置图标 |
| 技能 | 每包 32 项、每条正文 32 KiB、总正文 128 KiB；新副本默认禁用，已有同 ID 保留。启用仅附加提示词，不运行脚本或授予工具 |
| 独立技能 ZIP | 压缩/展开最多 2 MiB、256 条目、1–32 个 SKILL.md；只读文档，不提取或执行伴随资源 |

图标与语言仍受插件包的清单/资源总预算约束。导入 AI 配置和技能会生成宿主独立副本；用户之后编辑的内容不能在卸载来源插件时被一并删除。技能启用后正文发给所选 AI 服务，应在预览中检查实际文本。

## 版本、依赖与生命周期

format_version 是包格式，api_version 是插件 ABI，Basic_info.Version 是插件版本，app_version 是应用兼容范围。当前前两者均为 1；应用包是 6.0.0-beta3+2，插件管理器范围匹配使用 6.0.0-beta3。历史示例的 beta2 下界只是兼容声明，不是发行支持证明。

依赖必须已经安装、启用、验证且满足版本，缺失/禁用/循环都会拒绝。宿主不自动下载、安装或授权依赖；依赖禁用、卸载、升级或回滚会使受影响使用方禁用并要求复核。

- 安装只保存并检查包，不运行节点，不自动应用主题或导入配置；新包保持禁用。
- 启用要求风险确认、预览版确认、选择权限，并检查兼容、依赖和模块元数据。
- 禁用停止后续调用、清除授予并移除可用贡献；图节点、参数和插件设置保留。
- 卸载移除安装、设置和私有 data，图引用保留为缺失节点；已确认的主题、壁纸、AI 与技能副本保留。
- 关闭实验开关使插件贡献与执行停用；重新打开仍受当前状态检查。

## 升级、回滚与持久化

仅更高的同 ID 语义版本可替换当前安装；安装后禁用，不自动继承新代码授权。管理器保留上一版本，可回滚并重新启用检查。回滚不是任意版本下载，也不运行 guest 迁移脚本。

节点 ID、schema_version 和参数意义是图文件长期契约；在同 schema_version 下改参数含义可能破坏用户图。当前只接受 schema_version=1，不提供自动任意迁移。历史值若不符合实时声明应显式失败；插件设置另会保留兼容值、其余使用新默认。运行前、应用计划前和媒体完成后复查版本/代次/节点状态，升级或卸载不会让旧调用继续获得授权。

发布前用真实目标宿主检查参数拒绝、权限拒绝、取消、预算、依赖变化、缺失插件和产物；SDK 自测的边界见[SDK 验证](./sdk.md#本轮验证与实际边界)。

源码依据：[权限与累计预算](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_permissions.dart)、[包与私有目录](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_storage.dart)、[生命周期](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manager.dart)、[原生 Wasm](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/plugin_runtime.cpp)、[FFmpeg 计划](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/plugin_ffmpeg.cpp)。
