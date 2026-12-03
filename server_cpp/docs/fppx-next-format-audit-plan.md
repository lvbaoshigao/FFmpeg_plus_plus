# 节点编辑器配置格式审查与下一版改进计划

审查日期：2026-12-03。状态：本轮约定范围内的实现和针对性集成回归已完成；最终验证边界见第 8 节。第 1～7 节保留修复前的发现、设计提案和基线验证；它们不是本轮完成声明。本轮交付状态见第 8 节，实际 V3 布局见 [V3 格式规范](fppx-v3-format.md)。

初始审查对象是修复前工作区中 V2 的 fppx2Export/fppx2Import、Dart 图模型、配置库和自动保存链路，同时核对 legacy 兼容边界。发现章节的代码行号指向当时基线，后续实现会改变行号和行为；当前交付结论以第 8 节及 V3 独立规范为准。下文的后续设计建议不等同于本轮已实现功能。

## 0. 版本与“全二进制”的范围说明

本轮主要审查的是当前 V2 实现。当前 V2 的文件头、模块帧、索引、节点类型 ID、文件内节点 ID 和连线采用二进制编码；节点属性、逻辑块和快速参数项仍有 JSON 文本落盘。它尚不满足“配置的结构化数据也不使用 JSON 文本编码”的全二进制目标。

直接证据：[节点属性写入](../src/fppx2.cpp#L444) 调用 attr.dump() 后以长度加 rawStr 写入；[逻辑块写入](../src/fppx2.cpp#L472) 同样调用 dump()；[快速参数写入](../src/fppx2.cpp#L1029) 也写入 JSON 字符串。[读取端](../src/fppx2.cpp#L587) 实际调用 JSON 解析器恢复属性。这些是文件载荷里的 JSON，不只是 GUI 与 C++ 之间的传输对象。加密保护这些字节，不改变解密后的编码。

| 格式 | 当前结构化载荷编码 |
| --- | --- |
| legacy | 整张图序列化为 JSON，再 gzip 压缩 |
| 当前 V2 | 二进制结构、类型和连线，加局部 JSON 属性/逻辑块/快速参数 |
| 本计划修订后的下一版目标 | 节点、属性、逻辑块、连接和快速参数全部采用类型化二进制编码 |

配置库和草稿当前另外保存为本地 JSON，需与对外 .fppx 文件的编码分别说明。内存对象、AI/MCP 接口或独立诊断输出采用 JSON，也不能作为 .fppx 内部包含 JSON 的理由。

修订说明：初版计划建议使用 UTF-8 JSON 作为新文件图载荷；依据“全二进制、内部不含 JSON”的目标，已删除该落盘建议，改为第 4 节的类型化二进制方案。新版本名称暂称 v3，最终命名可单独确定；不能把新载荷直接交给现有 V2 读取器按原规则解释。

## 1. 结论与优先级

现有格式具备可继续使用的基础：模块长度、CRC、加密认证、导入预算、图校验和后端原子写入均有实现。主要设计缺口在于：**编辑文档缺少独立的演进契约，未知语义会被默认解释，读写接口没有统一表达“未保存”和“无法读取”，且图的扩展信息不能完整往返。**

推荐先发布兼容当前格式的维护版本，解决错误执行与数据丢失风险；然后引入显式版本化的新文档格式，暂称 FPPX v3。不要直接更改 v2 固定记录的解释方式来塞入新功能。

| 编号 | 优先级 | 问题 | 性质 |
| --- | --- | --- | --- |
| F1 | P0 | 未知逻辑块类型变成循环，默认 10 次 | 当前可触发的语义错误 |
| F2 | P0 | 配置库写入失败没有返回给调用方，编辑器先退出、清草稿 | 当前持久化缺陷 |
| F3 | P0 | 配置库读取失败伪装成空库，后续保存可覆盖原始内容 | 当前可触发的数据保留缺陷 |
| F4 | P1 | 缺少文档/节点语义版本和必需能力声明 | 格式演进缺陷 |
| F5 | P1 | 未知模块、额外字段、原连接 ID 不能完整往返 | 当前有损读写及扩展限制 |
| F6 | P1 | 手动保存依赖执行校验，模板编辑又没有草稿恢复 | 当前文档保存能力缺口 |
| F7 | P1 | 连接只描述节点对，没有命名端口与有序输入 | 当前表示能力限制 |
| F8 | P1 | 外部素材只存路径，配置缺少可移植资源契约 | 当前跨机器复用限制 |
| F9 | P1 | 基本参数类型与两端校验不一致，后端成功导出的文件可能被 GUI 拒绝 | 当前互操作缺陷 |
| F10 | P2 | 内层索引识别固定、使用文件绝对偏移，未形成独立版本边界 | 后续扩展限制 |

P0 表示维护版本优先解决；P1 表示下一版格式的基础要求；P2 表示需在规范中明确，但不值得单独阻塞维护版本。

## 2. 发现与依据

### F1：未知逻辑块被当成循环

[图模型](../../ffmpegpp_gui/lib/models/models.dart#L1443) 对不认识的逻辑块类型使用 `LogicBlockType.loop` 作为兜底。[默认循环次数](../../ffmpegpp_gui/lib/models/models.dart#L1473) 是 10。[执行计划](../../ffmpegpp_gui/lib/services/graph_executor.dart#L622) 随后读取这个次数；原始未知类型已经丢失，执行校验无法再区分它与合法循环。

[C++ 逻辑块校验](../src/fppx_validate.cpp#L433) 接受字符串类型，并未把未知类型变成不执行的占位对象。未来新块、拼写错误或外部生成的配置因此可能改变处理次数，而非得到“不支持此类型”的明确诊断。

改进：保存原始类型字符串和原始字段，引入 unknown 逻辑块；允许查看、备份与保留，但阻止执行。未知条件字段、操作符和将来的执行枚举应遵守同一原则，禁止用可能改变语义的默认值代替。

### F2：失败的保存可能表现为已完成

[配置库保存接口](../../ffmpegpp_gui/lib/services/config_service.dart#L399) 捕获异常后正常完成 Future；它不返回保存结果，也没有设置供配置库调用方使用的错误状态。[编辑器回调](../../ffmpegpp_gui/lib/pages/config_library_page.dart#L766) 不等待落盘。[编辑器保存](../../ffmpegpp_gui/lib/pages/pipeline_editor_page.dart#L2231) 调用同步 onSave 后立即清草稿并关闭页面。

因此磁盘不可用、权限变化或替换失败时，内存可以更新而磁盘仍为旧版本；退出前没有可靠的保存确认。[新建配置](../../ffmpegpp_gui/lib/pages/config_library_page.dart#L214) 已增加重读核对，但现有编辑、重命名、复制并未普遍使用同等保证。

[草稿服务](../../ffmpegpp_gui/lib/services/pipeline_autosave.dart#L118) 同样吞掉失败，[自动保存提示](../../ffmpegpp_gui/lib/pages/pipeline_editor_page.dart#L714) 在未等待结果时显示已保存。

改进：统一返回 SaveResult，包含成功状态、revision、实际提交时间与可展示的错误；或抛出明确异常。onSave 改成可等待的异步契约，保存成功后才清草稿和退出。失败保留脏状态，允许重试。自动保存提示必须基于提交结果。

### F3：读失败与空库没有区分

[普通加载](../../ffmpegpp_gui/lib/services/config_service.dart#L333) 将 JSON 解析或 I/O 失败转换成空列表。[配置库页面](../../ffmpegpp_gui/lib/pages/config_library_page.dart#L125) 使用此接口，加载失败或无法解析的条目不会进入内存列表，随后 [整库保存](../../ffmpegpp_gui/lib/pages/config_library_page.dart#L148) 可以只写回当前可见条目。

已经存在 [严格读取接口](../../ffmpegpp_gui/lib/services/config_service.dart#L376)，但它没有成为配置库全部修改操作的前置条件。

改进：加载结果区分 missing、loaded、partiallyLoaded、failed。failed 时保留原文件并禁止整库替换；坏条目放入隔离区或作为原始记录保留。所有增删改都通过存储服务的事务接口提交，避免页面把一个不完整视图当成整个库。

### F4：模块化没有覆盖语义版本兼容

[v2 格式定义](../src/fppx2_format.h#L5) 明确取消全局版本号，文件头只区分模式。未知模块能够按长度跳过，但不能说明该模块是否改变主图的执行方式。内置节点参数也没有独立的 schemaVersion，默认值或单位变化缺少可执行的迁移契约。

插件节点已有 [插件版本、schema 版本和快照](../../ffmpegpp_gui/lib/models/models.dart#L1000)，并通过当前安装目录授权执行；这部分能力应保留。当前 [兼容判断](../../ffmpegpp_gui/lib/models/models.dart#L1047) 要求插件版本与 schema 版本均相等，缺少明确的兼容升级/迁移路径，应作为后续能力改进，不能简单删除校验。

改进：区分 containerVersion、documentSchemaVersion、nodeSchemaVersion；声明 requiredCapabilities 与 optionalCapabilities。未知必需能力禁止执行和有损保存，未知可选显示信息按无损保留规则处理。生产者版本仅用于诊断，不能替代格式版本。

### F5：打开成功不代表再次保存不丢信息

[C++ 节点序列化](../src/fppx2.cpp#L444) 只构造 id、params、x、y；[节点解析](../src/fppx2.cpp#L645) 同样选择性重建。[Dart 模型](../../ffmpegpp_gui/lib/models/models.dart#L745) 和 [图根对象](../../ffmpegpp_gui/lib/models/models.dart#L1620) 也只保留已知字段。params 内未知键有一定保留能力，不等于任意节点/图字段均可保留。

[未知模块读取](../src/fppx2.cpp#L1434) 仅警告并跳过；[结果对象](../src/fppx2.h#L24) 不携带这些原始模块，[导出模块列表](../src/fppx2.cpp#L1074) 重新生成固定集合。未来的资源清单、注释、子图或能力信息，如果只作为未知扩展加入，就可能在旧客户端重存时消失。

[连接解析](../src/fppx2.cpp#L675) 排序、去重对端列表；[输出图 JSON](../src/fppx2.cpp#L794) 重新生成 conn_0 等 ID。现有连接 UUID 也不是稳定的跨文件标识。

改进：统一原始文档树与模型的保留策略，给 graph/node/edge/block 定义 extensions；未知类型保留完整对象，未知模块保留 bytes、类型、版本和保留策略。对无法确认位置独立或语义可选的扩展，降级为只读或另存明确的兼容副本，不能盲目搬运后宣称无损。连接单独保存稳定 ID。

### F6：文档必须完整可运行才能手动保存

[保存按钮](../../ffmpegpp_gui/lib/pages/pipeline_editor_page.dart#L2163) 直接调用完整执行校验，后者拒绝缺少源节点、输出、未连线和不可用插件等情况。[模板模式](../../ffmpegpp_gui/lib/pages/pipeline_editor_page.dart#L755) 又明确不启用草稿恢复。新建的空模板虽然已经持久化，后续未完成的编辑仍缺少可靠保存路径。

此外，[执行校验关于未知节点的说明](../../ffmpegpp_gui/lib/services/graph_executor.dart#L146) 声称可以保存，但手动保存入口仍被同一错误列表拦截，入口之间的契约不一致。

改进：分开结构校验、可执行性检查和目标版本导出校验。结构合法但未完成的图可以保存为 draft；ready 状态需要通过运行检查。保存文档不应依赖本机是否安装所有插件。模板按 documentId 自动保存并提供恢复入口。

### F7：图连接缺少端口身份和顺序

[连接模型](../../ffmpegpp_gui/lib/models/models.dart#L1279) 只有 from、to 和 data/control，二进制中又在两端各存一次节点对列表。它能描述现有粗粒度连线，但不能区分主画面/叠加画面、左右声道、字幕流、成功/失败、逻辑门第几个输入，也无法明确表达 concat 的输入顺序。

当前 [执行器明确拒绝一般多数据输入](../../ffmpegpp_gui/lib/services/graph_executor.dart#L182)，因此这里是表示能力限制，不能据此宣称现有合法多路合流已经执行错误。

改进：以独立 edge 为唯一持久化事实，保存 source.node/source.port、target.node/target.port、kind、order 和稳定 id。双向邻接表与索引都由 edges 派生。先迁移已有单端口节点，再在执行器具备对应能力后开放多输入与多流。

### F8：配置不能独立携带资源依赖

[叠加编辑器](../../ffmpegpp_gui/lib/widgets/step_editors/video_overlay_step_editor.dart#L36) 将文件选择结果直接写入 overlay_path，[执行器](../../ffmpegpp_gui/lib/services/graph_executor.dart#L1584) 按该路径使用资源。换机器、移动文件或由 Android 分享后，配置文件本身不能说明如何找到相同素材。

改进：新增 resources 清单，以 resourceId 绑定相对 URI、内容哈希、媒体类型及 optional/required；允许外部绑定与可选嵌入，提供丢失资源定位/批量重映射。源视频默认保持运行时输入，不把所有原始媒体强行打入预设。大媒体使用旁置资源或外部引用，避免突破现有导入预算。

### F9：基本参数类型没有一致的读写契约

已复现将 concatMedia 节点的 params 设为数组 []，C++ 导出与重新导入都返回成功、没有错误，返回的节点参数仍为数组。[C++ 节点建模](../src/fppx_validate.cpp#L226) 在部分校验中使用空对象替代非对象参数，但 [序列化](../src/fppx2.cpp#L447) 又写入原始值；[Dart 读取](../../ffmpegpp_gui/lib/models/models.dart#L761) 则要求 Map，最终无法解析。

这说明“写前校验 + 写后可解析自检”目前没有验证 GUI 文档契约。参数名白名单也不能替代参数类型、取值范围、单位和引用类型校验。

改进：维护版本先统一 params 必须为对象等基本结构规则；下一版以共享 schema 校验字段基本类型、有限数值、范围、枚举与引用，并让 C++ 和 Dart 使用相同的有效/无效样例。后端成功输出必须能由 GUI 文档模型接受。

### F10：内层索引的扩展边界与收益不明确

[内层索引识别](../src/fppx2.cpp#L183) 只接受固定版本、固定步长及零保留位；不符合时回到“无内层索引”的解析方式。未来改索引版本或步长，会把索引头误作节点数量，不能依靠“可跳过未知字段”自然兼容。

[现有设计规范](fppx-v2-format.md#L154) 的内层索引只有节点区/逻辑块区或参数区入口，并非逐节点索引；[绝对偏移设计](fppx-v2-format.md#L190) 还让内层内容与文件布局绑定。目前读取主要是跳过索引后顺序解析，不应把它描述为已经提供逐节点随机加载。

改进：v3 使用显式 section header 和长度边界，内部偏移相对本 section；索引可选、可重建。只有资源包或实测大图需要时才引入更细索引。容量字段的位宽与最大文件/节点/JSON 数量在规范中明确；使用 64 位长度不代表放宽实际资源预算。

补充边界：[16 字节类型 ID](../src/fppx2_format.h#L48) 当前对未知类型实际只支持低 64 位；[读取端](../src/fppx2.cpp#L631) 会拒绝高 64 位非零，避免静默截断。这是现有明确限制，下一版磁盘字段建议保留完整 16 字节 ID；Dart/接口中可用 32 个十六进制字符表示，避免把完整 ID 传入有位宽限制的数值类型。

## 3. 建议保留的现有设计

- 保留 C++ 统一编解码与写前校验入口，避免 GUI 各写一套二进制。
- 保留 [同目录独占临时文件、flush、原子替换](../src/fppx_atomic_file.h#L29) 和 [提交前重新读取自检](../src/fppx2.cpp#L1154)。自检还应增加语义等价比较，因为“能够再次解析”不能证明字段没丢。
- 保留 [整段前缀 HMAC](../src/fppx2.cpp#L1118)：当前覆盖文件头、索引、介绍、加密参数和密文；读取先验 MAC 再解密。不能把它误报成“只认证密文、元数据未认证”。介绍仍是明文，保密性与认证完整性需分开说明。
- 保留 [导入内存预算与取消](../src/fppx_import_budget.h#L13)、JSON 深度/长度与节点/连线数量保护。配置资源打包后仍需累积预算。
- 保留未知节点占位、插件显示快照与当前安装目录授权执行的分离。
- 保留现有循环、选择循环、分组、条件、失败继续和重试能力；这些功能已经存在，升级重点是规范化与扩展，不能重复列为“尚未实现”。

AES-CBC + encrypt-then-MAC 并非本轮必须替换的问题。采用 AEAD、增加签名或新的 KDF 如有产品需求，应在独立版本与经过验证的密码库上实施，不能影响旧文件解密。

另有 P2 扩展边界：当前 [模块顺序校验](../src/fppx2.cpp#L1316) 和 [兼容测试](../tests/fppx_test.cpp#L845) 允许被忽略的未知模块出现在 MAC/CRC 之后。这些尾随扩展不享有主数据相同的认证覆盖；当前它们不参与执行。下一版若将资源或能力声明变成已消费模块，必须将其纳入最终认证范围，不能直接继承“未知模块可任意尾随”的规则。

## 4. 下一版文档结构

### 4.1 一个文档模型，多个存储入口

配置库、草稿、对外导出和 AI/MCP 共用一个版本化、具有明确字段类型的 WorkflowDocument 逻辑模型。逻辑模型不绑定 JSON；对外 .fppx 由二进制编解码器持久化，其他存储或接口通过适配层转换。文档语义不依赖 Flutter 控件、当前文件绝对路径或临时执行结果。

建议组成：

| 部分 | 内容 |
| --- | --- |
| manifest | 容器/文档版本、文档 ID、revision、名称/说明、生产者、必需/可选能力、迁移来源 |
| graph | 节点、端口连接、逻辑作用域、子图引用与执行参数 |
| resources | 外部/嵌入素材清单、哈希、相对定位和绑定方式 |
| editor | 节点布局、折叠、注释、视图、颜色；不参与执行语义哈希 |
| extensions | 明确命名空间、版本和保留策略的扩展 |

运行日志、进度、缓存文件路径与秘密凭据不写入可共享预设；需要环境绑定时用资源/凭据引用，运行时解析。

### 4.2 本轮 V3 类型化二进制方案

本轮采用完整图/快速参数的 CBOR 编码，不再把对象 dump 成 JSON 文本。下面是已确定的实现契约；最终字节布局和预算以 [V3 独立规范](fppx-v3-format.md) 及落地代码为准。第 4.1 节的完整 WorkflowDocument 与资源包仍是后续建议，本轮不实现。

```text
File
  Header: FPPX | marker FE | explicit version 3 | mode | crypto metadata | bodyLength
  Salt/IV: 仅加密文件存在
  Body: 完整模块序列（加密时整体保护）
    Manifest: CBOR 对象
    Description: CBOR 字符串
    Document: CBOR 完整 graph 或 quick_items
    Optional opaque modules: 仅可只读检查，不允许有损重存
  Integrity/authentication tag: 覆盖此前全部字节
```

| CBOR 值域 | 本轮契约 |
| --- | --- |
| null、bool | 直接编码 |
| 整数 | 公开文档范围限有符号 int64；CBOR major 0 的正数也不得超过 `INT64_MAX`，不提供 uint64 扩展值域 |
| 浮点 | 必须为有限数；拒绝 NaN 与无穷值 |
| UTF-8 字符串 | 保存名称、说明、路径及用户文本 |
| 列表、字符串键对象 | 逐项类型化编码，受深度、数量及累积预算限制 |
| CBOR byte-string | 不支持；不引入 typed-byte JSON 桥，不声明资源原始字节/打包能力 |

完整图直接保留原节点、连接和逻辑块字段，连接 ID 不通过两端邻接表重建。未知必需格式语义拒绝导入；未知可选模块/manifest 信息触发只读，保留原文件，不宣称可以无损编辑重存。

接口、内存诊断或独立调试输出可以继续采用 JSON；它们不属于 `.fppx` 的持久化编码。

### 4.3 必须先确定的格式规则

1. 新容器采用可明确识别的新标识与显式版本，保留 .fppx 扩展名；不得让现有 v2 解码器把新载荷当作旧结构。最终字节布局在独立规范中冻结。
2. 节点类型与 schemaVersion 稳定；默认值、范围、单位、枚举、路径/资源类型、稳定字段 ID 与迁移函数由同一声明来源生成 Dart/C++ 编解码和校验代码；需要 JSON 接口时另行生成对应 Schema，减少各端漂移。
3. 未知字段与未知类型有明确保留规则；未知执行语义禁止运行。仅在必要能力均满足时给出 ready 状态。
4. 连接只保存一份，固定端口名称；用于集合的数组与用于有序输入的数组严格区分，不通过“当前数组碰巧有序”定义执行含义。
5. 结构校验覆盖 ID 唯一性、引用、参数基本类型、有限数值与尺寸；执行检查另做插件/媒体/能力/可达性校验。
6. 模块具有 type、version、payloadLength 和必需/可选语义；本轮 V3 不认识的必需模块或能力拒绝导入，未知可选格式信息只读。内部引用使用逻辑 ID 或相对 section 偏移。
7. 明文区与受保护区清楚标注；完整性覆盖 manifest 与执行所需所有内容，资源清单与资源实体要通过哈希绑定。
8. 固定规范化规则：对象键顺序、数值表达、UTF-8、稳定 ID；区分文档哈希与执行语义哈希。相同文档在未加密导出时应稳定，随机盐/IV 的加密导出不能要求字节相等。

## 5. 功能路线与价值

### 第一阶段：当前格式维护版

目标：先解决已经会影响数据和执行含义的问题，不要求用户迁移全部配置。

- 未知逻辑块/执行枚举作为占位保留并阻止运行。
- 统一 params 必须为对象等基本结构校验，后端成功输出能被 GUI 接受。
- 保存错误传播到界面；等待提交成功后才退出、清草稿。
- 加载失败保留原库、提供恢复/重试；坏条目不会在其他修改时消失。
- 所有模板获得稳定 documentId 和草稿恢复；允许保存未完成图，运行时再严格检查。
- 使用独立临时导出路径并在 finally 清理，统一 GUI 与后端的提交结果契约。

验收：模拟写入中断、不可写路径、坏 JSON、缺插件、未连完图及应用退出；失败不报告成功，不删除最后一份可恢复内容，重新打开能找到修改或得到明确错误。

### 第二阶段：v3 基础格式与迁移

目标：建立可靠的演进和无损往返契约。

- 冻结 manifest、graph、editor、extensions、节点/连接的二进制记录、字段 ID、类型编码与长度/版本边界。
- 为内置节点生成统一参数 schema 与可复现迁移；稳定 node/edge/block ID。
- 提供二进制 inspect/dump/validate 工具和机器可读诊断 code + 字段路径 + 节点/连接 ID；可选 JSON 调试表示独立于 .fppx 持久化编码。
- 旧文件转换保存为副本，迁移前生成备份和报告；默认不覆盖源文件。
- 明确 required/optional 扩展、未知对象保留和只读规则。

验收：v1/v2/v3 样例跨 Dart/C++ 往返；已知执行语义等价；未知字段保留或明确拒绝有损写入；旧客户端明确拒绝需要新语义的文档。

### 第三阶段：可移植模板与参数化

价值较高、较可能近期需要：

- 资源打包/相对引用、缺失定位、批量重映射，便于跨桌面和 Android 共享水印/字幕等配置。
- 在现有输出命名/循环变量基础上，模板公开输入参数、类型、单位与默认值；输入文件、分辨率、码率、输出目录可在应用模板时绑定。
- 补齐可持久化的节点启用/旁路状态和注释；把已有节点命名/颜色、预设说明与分类/搜索元数据纳入明确字段。UI 信息放入 editor，执行启用状态留在 graph，减少与处理参数白名单混用。
- 插件依赖清单、兼容范围与经校验的迁移；运行前检查 FFmpeg 编码器/滤镜能力和 GPU 可用性，并给出明确替代方案。
- 草稿历史、版本比较与恢复；revision 冲突检测服务于已有多窗口和 AI/MCP 编辑，避免整库最后写入覆盖他人修改。

验收：同一预设在两台机器或桌面/Android 间重绑定后运行；路径不写死，缺资源/插件在运行前可定位；仅移动节点布局不会改变执行语义哈希。

### 第四阶段：需要执行器配合的扩展

格式先具备表示空间，执行器实现并通过测试后才标记支持，避免只画出连线却没有相应执行语义。

- 命名端口与多输入/多输出：有序拼接、视频叠加、音频混合、多音轨/字幕流选择、成功/失败分支。
- 可复用子图与宏：明确输入输出、实例参数和局部作用域，支持受控嵌套循环/条件；避免简单把 childNodeIds 允许重复就当作嵌套。
- 可重复执行：记录随机选择的 seed、节点实现版本和实际环境摘要；随机循环与批处理可以复现。
- 节点级预览和调试：运行到指定节点、显示中间产物；运行缓存与配置文档分离。
- 执行检查点、缓存与恢复：语义哈希绑定输入和实现版本；恢复前校验产物。适合耗时批处理，不能把历史临时路径直接写回预设。
- AI/MCP 以带 expectedRevision 的图补丁编辑，显示变更预览，失败原子回滚；需要稳定连接 ID 与结构化诊断先到位。

远期再评估增量大图加载、资源去重、签名发布与团队协作。没有实测规模/分发需求时，不把复杂索引、签名或协同协议列入 v3.0 的必做项。

## 6. 兼容、迁移与回滚

| 输入 | 新版行为 | 保存策略 |
| --- | --- | --- |
| 旧版 legacy | 保持读取/只读预览，按现有冻结规则处理 | 转换为新副本，保留原文件 |
| v2 无索引或有索引 | 走现有读取适配器，记录来源 | 普通已知内容转 V3 副本；未知来源扩展触发只读，不改变 v2 字段含义 |
| v2 含未保留来源扩展 | 未知模块、属性外层键、连接块扩展或载荷尾随信息等返回 read_only | 保留原文件；legacy/V2/V3 写出器均拒绝 marker/只读参数/非空扩展诊断 |
| v2 加密 | 按现有口令流程解密并验证 | 迁移后由用户选择新文件保护；不保留口令到配置库 |
| v3 已支持 schema | 读取完整图或快速参数；结构校验与执行检查分离 | GUI 显式导出 V3；旧文件迁移为副本，不声明 revision 冲突检测已经实现 |
| v3 含未知可选模块/manifest 信息 | 只读导入并提供诊断元数据 | 保留原文件；不允许有损编辑、入库或重存，诊断对象不含完整 opaque bytes |
| v3 含未知必需能力/模块或不支持 schema | 拒绝导入 | 使用理解其语义的读取器；不绕过必需能力检查 |

本轮迁移边界：旧文件继续按原读取器处理，显式导出 V3 副本，保留源文件；V3 写出先写独占临时文件，再重读比较图/快速参数及说明，最后原子替换目标。未知可选格式信息仅以原文件完整保留。原有文件已丢失的未知字段无法通过迁移恢复。

后续完整迁移流水线可增加逐版本迁移报告、语义哈希和 revision 冲突检测；本轮没有交付这些能力。`format_version: 2` 保留旧写出器的兼容行为，不能把它当成 V3 文档无损降级保证；不提供自动 V3→V2 迁移。

## 7. 验证记录与后续测试要求

已完成的现有回归检查：

- Flutter：8 个相关测试文件，共 67 项通过。覆盖图模型、草稿、配置库存储、保存顺序、恢复、legacy 转换、应用配置和执行校验。
- C++：FPPX 相关 CTest 目标及自动加入的样例生成共 4/4 通过；其中 FPPX 断言 551/551、导入内存断言 108/108、插件图元数据准入检查 22 项。已核对三个测试目标全部编译依赖，当前源码/依赖均不晚于对应对象文件。
- 持久化最小复现：2/2 确认当前缺陷，包括“写失败仍正常返回且磁盘保留旧值”和“坏 JSON 读成空库后被新库覆盖”。
- 模型最小复现：3/3 确认未知逻辑块通过校验并生成 loopCount=10、params=[] 触发 Dart 类型错误，以及图/节点/连接额外字段在往返后消失。独立模型审查还用标准 JSON 输入复核了未知逻辑块的相同行为。
- 后端格式最小复现：未知 0x70 扩展模块重存消失；连接顺序与 ID 重建；内层索引版本/步长扩展解析失败；concatMedia.params=[] 可被后端导出/导入但不符合 Dart 模型类型要求。

回归通过说明现有受测路径成立，不代表这些额外复现的问题已修复。临时复现脚本位于系统临时目录，不属于新增产品测试。

本轮命令（Flutter 第一条为实际运行命令，后续重复验证建议加 --no-pub）：

	cd ffmpegpp_gui
	flutter test --reporter expanded test/fppx2_model_test.dart test/services/pipeline_autosave_test.dart test/services/config_service_persistence_test.dart test/services/config_service_save_order_test.dart test/editor_autosave_recovery_test.dart test/config_library_legacy_test.dart test/saved_config_application_test.dart test/graph_executor_audit_test.dart
	flutter test --no-pub --reporter expanded /tmp/ffmpegpp_config_audit_repro_test.dart
	flutter test --no-pub --reporter expanded /tmp/ffmpegpp_model_audit_repro_test.dart
	cd ..
	ctest --test-dir build/media-compress -R '^(fppx_test|fppx_import_memory_test|plugin_graph_validation_test)$' --output-on-failure

临时复现文件只用于本次检查，后续应将相应用例纳入正式回归。

后续实现至少覆盖以下验收：

- 未知节点、未知逻辑块、未知字段、未知模块、未来 schema 版本的往返或明确拒绝；未知执行语义绝不变成已知动作。
- 保存失败、读取失败、坏条目、磁盘满、原子替换失败、进程中断、草稿恢复和 revision 冲突。
- ID 唯一性、端口引用、顺序敏感输入、子图引用与迁移引用重写。
- 参数默认值/单位变更前后执行计划对比，而非只检查导出文件可被再次解析。
- 对节点属性、逻辑块、快速参数逐项验证实际 CBOR 编码，覆盖空值、布尔、有符号 int64 范围整数、有限浮点、UTF-8 字符串、列表与字符串键对象；拒绝超出 int64 的正数、非有限浮点和 byte-string。禁止把整个结构 dump 成 JSON 文本后包装写入。用户字符串内容本身可以包含大括号，不能以搜索字符来判断是否满足要求。
- 加密旧样例可读，认证失败拒绝，资源内容/清单不一致拒绝；导入预算、深度限制、取消和并发预算继续生效。
- 结构化诊断能定位到字段和节点，UI、CLI、AI/MCP 共享同一结果。

以上为修复前的审查结论与分阶段建议；本轮实现状态单独记录如下，未列为完成的提案不能视为产品能力。

## 8. 本轮交付状态（2026-12-03）

本轮软件版本定稿为 `6.0.0-beta3+2`；运行时和打包使用 `6.0.0-beta3`。沿用项目 `betaN` 序列，构建号由 1 递增到 2。FPPX 容器版本另设为 V3；MCP/插件协议和 SDK API 版本不因本次应用升级而变化。历史版本及最低应用版本约束保持原有含义。

| 范围 | 当前状态 | 核对边界 |
| --- | --- | --- |
| 应用/原生/更新/崩溃/构建版本 | 已完成当前源码声明静态核对，AppState 两处已由集成分块同步 | `beta3+2` / `beta3` 一致；Android 版本名/号由 Flutter 派生；不代表已重建或发布安装包 |
| V3 类型化二进制、旧格式路由 | 格式/预算已冻结；Release CTest 1/1 + 4/4、最终独立对抗 CTest 1/1 通过；针对性 GUI 集成回归完成 | [独立 V3 规范](fppx-v3-format.md) 已按最终代码核对；legacy/V2 读取保留；V2 未保留来源扩展与 V3 未知可选格式信息只读并保留原文件 |
| 模型未知语义与扩展信息 | 分块实现及模型回归完成（57 项），完成当前集成核对 | 保留未知原名/raw ID/各层额外字段；文档结构校验独立，执行入口拒绝未知语义/只读标记；端口元数据不开放新执行能力 |
| 配置库与草稿错误传播 | 分块实现与回归完成（45 项），完成当前集成核对 | 失败抛出、坏库锁覆盖、坏条目原样合并、显式恢复前备份；草稿失败保留旧值 |
| 编辑器异步保存及新版导入导出 | 针对性集成回归完成；最终静态分析仅有 info 级诊断（见下文） | 新增 23 项分批通过；一次含 persistence 用例的组合运行因测试 helper 声明顺序退出 1，修复后该 persistence 用例单独 3/3 通过；不将组合运行记作全绿 |

V3 初版采用完整图/快速参数的 CBOR 编码，不实现本报告第 4～6 节提出的完整 WorkflowDocument、共享参数 schema 生成器、资源打包或新执行器能力。未知可选格式扩展触发只读：原文件继续作为全部未知内容的保留载体；诊断元数据不等于可以无损重存。

模型边界：保存和快照保留稳定 ID 与各层额外字段；复制成新文档时生成新元素 ID，并重写已知连线/逻辑块引用，opaque 扩展不猜测重写。未知逻辑块、未知门/执行枚举和只读格式标记禁止执行；命名端口和多输入元数据仅可保留，不新增多路执行能力。

存储边界：配置库公开 missing/loaded/partiallyLoaded/failed 等加载状态，读取失败时普通保存被拒绝；显式成功重读或 recoverLibrary 才解除保护。recoverLibrary 先保存并核对原始字节备份，再替换。部分坏条目隔离但在后续保存中自动合并。LibraryConflictException 基于写前磁盘文本与已知快照作 best-effort 冲突检查，不是跨进程锁或 atomic CAS，不宣称多窗口更新绝不丢失。草稿 save/load/clear 的真实失败均向调用方传播。

已完成的本轮分块验证（与第 7 节基线记录分开）：

- 版本：8 组当前软件声明及 AppState 的 2 处软件标识静态核对一致，Android/Windows/macOS 继续从 Flutter 派生；CI 未设置覆盖 pubspec 的 build-name/build-number。安装器 numeric 仍按既有规则为 `6.0.0.0`，软件文本版本为 `6.0.0-beta3`。
- 文档：原有 `cd docs && npm run docs:build` 记录通过；本次交付状态修改后的文档构建与限定文档 diff 检查结果见本节末。
- 编解码分块：Release 配置 `build/fppx3-codec`，`FFMPEGPP_ENABLE_PLUGINS=OFF`；四个相关目标编译通过。`ctest --test-dir build/fppx3-codec -R '^fppx3_test$' --output-on-failure` 为 1/1（20.15 秒）；`ctest --test-dir build/fppx3-codec -R '^(fppx_test|fppx_import_memory_test|plugin_graph_validation_test)$' --parallel 2 --output-on-failure` 含 fixture 为 4/4（10.57 秒），导入预算 108 项/插件图元数据 22 项。以上由编解码分块执行并回报，精确配置命令见 V3 规范第 9 节。
- 模型分块：`flutter test --no-pub test/graph_document_model_test.dart test/fppx2_model_test.dart test/logic_nodes_test.dart test/graph_executor_audit_test.dart --reporter expanded`，57/57 通过；限定 6 文件 `flutter analyze --no-pub --no-fatal-infos` 退出 0、无 error/warning，范围内 diff 检查通过（由模型分块执行并回报）。
- 存储分块：`flutter test --no-pub --reporter expanded test/services/config_service_library_test.dart test/services/config_service_persistence_test.dart test/services/config_service_save_order_test.dart test/services/config_service_trace_test.dart test/services/pipeline_autosave_test.dart`，45 项通过，退出码 0（由存储分块执行并回报）。

独立 C++ QA：干净 configure/build 均退出 0；最终 `cmake --build build/fppx3-codec --target fppx3_adversarial_test -j2` 退出 0，`ctest --test-dir build/fppx3-codec -R '^fppx3_adversarial_test$' --output-on-failure` 为 1/1（2.03 秒），直接运行报告 69 项通过、0 失败，覆盖 CBOR/预算、必需与可选扩展、整 body 加密、坏 wire、V2 golden 和未知来源信息只读迁移；未发现核心缺陷，冻结后核心无修改。

最终集成与边界记录：

- GUI/API 新增定向回归分批执行，均有成功运行证据：`bash-209044f605b743fa` 执行 `sha256sum -c source.sha256 && TMPDIR=/tmp flutter test --no-pub --concurrency=1 --reporter expanded test/workflow_format_integration_test.dart test/workflow_persistence_integration_test.dart test/services/update_trace_test.dart test/services/crash_report_service_test.dart test/crash_report_test.dart`，20 项通过（format 5、update trace 2、crash service 8、crash page 5），但组合 runner 因 persistence 测试 fixture 的 helper 声明顺序编译错误退出 1，不能记为整体通过。修复仅限测试 fixture 后，`TMPDIR=/tmp flutter test --no-pub --concurrency=1 --reporter expanded test/workflow_persistence_integration_test.dart` 在 `bash-407abb473916499f` 退出 0，3/3 通过；23 项合计来自成功子集及修复后重跑，不代表曾有一次包含全部项目的 exit 0 运行。格式测试 stub `BackendClient` native API；持久化测试运行真实 `PipelineEditorPage` 与 `PipelineAutosave` 文件 I/O，但使用受控 `onSave` 和内存 `ConfigService`/`AppState` test double；未新增 GUI 到 C++ 进程端到端测试。持久化 widget 使用 1600×1000 桌面视口。
- 最终分析覆盖 39 个显式 Dart 路径；命令为 `TMPDIR=/tmp flutter analyze --no-pub` 加 QA 收据中列出的 39 个文件参数，退出 1（3.4 秒）：0 error、0 warning、9 info。五条 info 已在 HEAD 中存在：`models.dart:999,1141`、`app_state.dart:2723,3171`、`config_library_legacy_test.dart:129`；四条为本任务范围内的非阻断 style/info：`pipeline_autosave.dart:182` 的 null-aware 写法建议、`pipeline_save_target_test.dart:1` 的 `unnecessary_import`、`fppx2_service_test.dart:156` 的 null-aware 写法建议、`pipeline_autosave_test.dart:71` 的花括号风格建议。两个新增 workflow 测试文件为 0 诊断。此结果不是零诊断或 exit 0；没有 analyzer error/warning，也没有待修产品错误，本轮不为纯 style info 扩大改动范围。
- 既有 editor GUI 验收另有 98 个去重用例通过；其中 51 项与 28 项批次互有重复，不相加为总数。QA 快照对共有文件逐项 SHA 核对一致，23 行 `source.sha256` 清单检查退出 0（含刷新 3 条旧记录及新增两项 workflow 测试）；快照依赖锁定文件与 `package_config` 亦匹配。
- 本轮验证是工作区源码、格式和定向测试记录；未重建或发布目标平台安装包，也不证明各平台安装器已验收。
- 文档：本次状态修改后 `cd docs && npm run docs:build` 通过；两份本交付文档 `git diff --check` 通过。
