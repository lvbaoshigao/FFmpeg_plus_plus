# FPPX V3 二进制格式规范

状态：2026-12-03，实现与本轮约定范围内的定向集成回归已完成。本页按当前 [格式常量](../src/fppx3_format.h)、[编解码](../src/fppx3.cpp)、[CBOR 预检](../src/fppx3_cbor.cpp) 与 [结构校验](../src/fppx_validate.cpp) 核对；验证记录及 GUI 测试边界见第 9 节与[交付审计记录](fppx-next-format-audit-plan.md)。软件版本声明不代表已发布安装包。

## 1. 软件版本与文件版本

应用声明为 `6.0.0-beta3+2`，运行时软件文本版本为 `6.0.0-beta3`，用于安装包、诊断和更新比较。FPPX 容器版本独立决定解码器；不能从应用版本推算。MCP/插件协议与 SDK API 版本不因本轮升级而改变。

| 文件族 | 文件头识别与载荷 |
| --- | --- |
| legacy | 沿用冻结头与读取器；图载荷为 gzip 压缩的 JSON |
| V2 | `FPPX` + `FF` + 模式；无全局显式文件版本，节点属性等仍有 JSON 文本载荷 |
| V3 | `FPPX` + `FE` + 大端 `u16(3)`；完整图和快速参数采用受限 CBOR 编码 |

UTF-8 名称、说明、路径和用户输入仍是合法字符串字段。“二进制”指结构、类型与数值编码；搜索大括号不能证明存在 JSON 序列化。GUI/C++ 请求、内存诊断、本地配置库与草稿仍可使用 JSON，均与对外 `.fppx` 文件编码分开。

## 2. 固定头与文件边界

长度按字节计。所有固定头和模块帧的多字节整数均为无符号大端；后续 CBOR 数值遵循其自身编码。

```text
固定头 20 B | salt | IV | stored body | tag 32 B
```

| 偏移 | 长度 | 字段 | 取值 |
| --- | --- | --- | --- |
| 0 | 4 | magic | ASCII `FPPX`，`46 50 50 58` |
| 4 | 1 | marker | `FE` |
| 5 | 2 | container version | `00 03`；其他版本拒绝 |
| 7 | 1 | mode | `1` 节点图，`2` 快速参数；其他值拒绝 |
| 8 | 1 | algorithm | `0` 明文，`1` AES-128-CBC，`2` AES-256-CBC |
| 9 | 1 | KDF | 明文为 `0`，加密为 `1`（PBKDF2-HMAC-SHA256） |
| 10 | 4 | iterations | 明文为 0；加密写出 200000，读入接受 1～1000000 |
| 14 | 1 | salt length | 明文为 0，加密为 16 |
| 15 | 1 | IV length | 明文为 0，加密为 16 |
| 16 | 4 | stored body length | 明文时为模块序列长度，加密时为密文长度 |

加密文件在固定头后顺序保存 salt、IV，各 16 字节。body 不得为空；文件总长度必须精确等于 `20 + saltLength + ivLength + storedBodyLength + 32`。截断、长度不匹配和尾随字节均拒绝。V3 不使用 V2 的索引、CRC32 模块或结束模块，模块序列由 body 边界结束。

## 3. 完整性与加密

明文文件的 tag 是 `SHA256(header || body)`，用于检测损坏；它不提供发送者认证。加密文件的 tag 是 `HMAC-SHA256(macKey, header || salt || IV || ciphertext)`。读取先通过常量时间比较检查认证，再解密和解析任何语义模块。没有口令的加密导入返回 `need_password: true`；错误口令或认证失败不返回可用文档。

PBKDF2-HMAC-SHA256 输出由 `AES key || MAC key` 组成。AES-128 使用前 16 字节作 AES key，AES-256 使用前 32 字节；后续 32 字节作 MAC key。加密写出使用安全随机 salt/IV、200000 轮 PBKDF2，默认 AES-256-CBC。CBC 采用 PKCS#7，总是增加 1～16 字节填充。

**整个模块序列均在加密 body 内，包括 manifest、介绍和文档。** 这与 V2 的明文介绍不同。头、salt、IV、密文及其长度仍然可见，且全部纳入认证。原有 V2 加密读取行为不改变。

## 4. 模块与 manifest

解密后的 body 按顺序读取模块，帧头固定 9 字节：

```text
moduleId u16 | moduleVersion u16 | flags u8 | payloadLength u32 | payload
```

`flags & 0x01` 表示 required；其他标志位非法。模块 ID 不得重复。前三个模块必须按 `1 → 2 → 3` 排列，版本均为 1，flags 均为 1，不能缺少或在前面插入其他模块。其后的未知 optional 模块可以检查，处理规则见第 7 节。

| ID | 名称 | CBOR 载荷 |
| --- | --- | --- |
| 1 | manifest | 下述固定对象 |
| 2 | description | UTF-8 字符串，可空，最多 1 MiB |
| 3 | document | mode 1 为完整 graph 对象，mode 2 为完整 quick_items 数组 |

节点图模式写出的 manifest：

```json
{
  "document_schema_version": 1,
  "required_capabilities": ["typed-values-v1", "graph-document-v1"],
  "optional_capabilities": []
}
```

以上是便于阅读的接口/诊断表示，文件中实际编码为 CBOR。快速模式把 `graph-document-v1` 换成 `quick-items-v1`。schema 必须为整数 1；required 集合必须恰为该模式的两项基础能力。每个能力列表最多 64 项，名称为非空 UTF-8 字符串，最长 128 字节，同一列表内不得重复。未知 required 能力或缺失基础能力拒绝；未知 optional 能力和 manifest 额外键触发只读。

## 5. 受限 CBOR 值域与文档结构

| 值 | 支持范围 |
| --- | --- |
| null、bool | 支持 |
| 整数 | `-2^63`～`2^63-1`；CBOR major 0 的正数也必须不超过 `INT64_MAX`，不开放 uint64 全值域 |
| 浮点 | 读入有限的 binary16/32/64 值；拒绝 NaN 与正负无穷 |
| 字符串 | 长度明确且 UTF-8 合法 |
| 数组、映射 | 仅确定长度；映射键必须为 UTF-8 文本且不得重复 |
| byte-string、语义标签、undefined、其他简单值、不定长值 | 拒绝 |

每个已知模块的载荷必须恰好包含一个完整 CBOR 值，拒绝尾随值或字节。导出先检查相同值域再编码；不引入 typed-byte JSON 桥，也不包含媒体/资源原始字节或资源打包。格式不要求所有可接受的 CBOR 输入使用同一种数值宽度，不能以逐字节相等代替语义往返检查。

C++ 直接编码完整图及快速参数，不重建节点、连接或逻辑块，不重排连接数组，也不再生成 `conn_0` 一类替代连接 ID。图根、节点、连接、逻辑块和参数的额外字段作为同一 CBOR 对象的一部分保留。

graph 必须是对象；存在的 nodes、connections、logicBlocks 必须为数组，缺省按空集合处理。节点、连线和逻辑块均为对象，各自 ID 为非空字符串且同类内唯一。已知字段按对象类别校验：

| 类别 | 结构检查 |
| --- | --- |
| 节点 | type 为非空字符串；存在的 params 为对象，x/y 为有限数值；gate、gateType 存在时为字符串；type_id 存在时为整数或精确字符串 |
| 连线 | from/to 为非空字符串并指向已有节点；kind 存在时为非空字符串；fromPort/toPort 存在时为字符串（允许空串）；order 存在时为非负整数 |
| 逻辑块 | type 为非空字符串；name 存在时为字符串；存在的 params 为对象、x/y/width/height 为有限数值；存在的 childNodeIds 及选择循环 selections 引用已有节点 |
| 快速参数 | 整体为对象数组；每项 key 为非空字符串，存在的 params 为对象、enabled 为布尔值 |

上述存在时须满足类型的字段不接受显式 null。节点的 enabled/width/height、快速参数的坐标等未声明为该类别已知语义的字段，作为额外 CBOR 字段保留，不套用其他类别的类型规则；它们仍须通过全局 CBOR 值域和预算检查。端口字段的保存不增加端口执行能力。结构校验与执行检查分开：空图、未连完图、未知节点/逻辑块可以作为文档保存；读取成功不代表插件、节点语义、端口或实际媒体可执行。

## 6. 导入导出 API

| 接口 | 行为 |
| --- | --- |
| `fppx_import` | 自动路由：文件标记 `FE` → V3、`FF` → V2，其余交给 legacy 读取器；魔数和后续结构仍须通过对应检查 |
| `fppx2_import` | 保留 V2 直接读取接口，不作为 V3 自动路由 |
| `fppx2_export` | 整数 `format_version: 3` 选择 V3；缺省或整数 `2` 保留 V2，其他值拒绝 |
| `fppx_legacy_import` / `fppx_legacy_export` | 保留原有 legacy 入口与编码 |

V3 导出参数沿用 path、mode（默认 1）、description（默认空）、encrypted（默认 false）、password、encrypt_algo（默认 2），以及按模式选择的 graph 或 quick_items。GUI 的新版图/快速参数导出显式选择 V3；底层 API 缺省仍为 V2，防止既有调用方被静默改变。

结果保留 success、mode、description、encrypted、need_password、graph、quick_items、errors、warnings 等字段，并提供 `format_version`（legacy=1、V2=2、V3=3；未能路由时可为 0）、`read_only` 和 `format_extensions`。`is_new_format` 对 V2/V3 都为真，不能用于区分二者。`force` 不绕过 V3 的版本、认证、预算、结构或必需能力检查。

## 7. 未知格式语义与只读

### 7.1 V3 可选格式信息

未知 required 模块、未知 required capability、不支持的基础模块版本/schema 或非法 flags 均拒绝。未知 optional 模块、manifest 额外键或未知 optional capability 使整个文件只读，结果中带警告及以下诊断对象：

```json
{
  "manifest": {"...": "原 manifest 对象"},
  "opaque_modules": [{"id": 100, "version": 1, "size": 42}]
}
```

普通可写文件的 `format_extensions` 为 null；只读诊断没有 opaque payload 或 offset，**原文件是全部未知内容的唯一完整保留载体**。GUI 拒绝只读结果的编辑或入库，不能从诊断对象生成所谓无损副本。

### 7.2 V2 来源的未保留扩展

V2 读取器不能完整表达或重存的来源信息也会触发只读；保留旧文件编码不代表允许静默丢弃来源扩展。当前识别规则：

| 原因码 | 触发条件 |
| --- | --- |
| unknown_module | 未知顶层模块 |
| node_attribute_extension | 节点属性出现 id/params/x/y 之外的键 |
| logic_block_extension | 逻辑块出现 id/type/name/params/x/y/width/height/child_ids 之外的键 |
| connection_block_extension | 连接块声明长度超过现有计数与 peer 表所需长度 |
| quick_item_extension | 快速参数项出现 key/params/enabled 之外的键 |
| node_payload_trailing_extension | 节点载荷存在现有解析结束后的尾随数据 |
| quick_payload_trailing_extension | 快速参数载荷存在现有解析结束后的尾随数据 |

params 对象内部的未知键本来就可保留，不单独触发只读。正常 V2 自写自读也不因此变为只读。其诊断 shape 与 V3 分开：

```json
{
  "source_format_version": 2,
  "reasons": ["unknown_module"],
  "opaque_modules": [{"id": 112, "size": 42}]
}
```

opaque_modules 的 V2 id 为 u8，size 为 u32；同样不包含原始 payload。只读结果用于阻止有损迁入 V3，不是恢复完整来源的可写数据包。

### 7.3 所有写出器的保护

只读图在 graph 根设置 `_fppx3_read_only: true`，供模型额外字段往返保留。legacy、V2、V3 写出器均拒绝 graph 中该键存在且不为 false、请求 read_only 存在且不为 false，或非空 format_extensions。快速参数不增加图根标记，由结果 read_only 保护 GUI 入库路径；调用底层写出器的工具必须继续传递只读/扩展状态。普通 V3 图的额外字段保留与“未知格式模块只读”是不同层次；未知执行语义仍由执行检查拒绝。

## 8. 预算、提交与迁移

| 限制 | 当前上限/准入规则 |
| --- | --- |
| 解密后完整模块 body | 16 MiB；密文允许额外最多 16 字节填充 |
| 文件 | 明文最多 `16 MiB + 52`；加密最多 `16 MiB + 100`，且实际长度须精确匹配头 |
| 描述文本 | 1 MiB UTF-8 字节 |
| 模块数 | 64，包含前三个基础模块 |
| 嵌套容器 | 深度从根 0 起，容器 depth 必须小于 128 |
| 已知 CBOR 值/映射键数 | 导入与导出累计最多 1000000，跨所有已知模块共享计数 |
| 内存准入 | 单请求 128 MiB，全局在途 256 MiB；嵌套自检复用同一请求预算 |

CBOR 解析前按编码长度的 4 倍及每个值/映射键 512 字节预先计费，文件、密文/明文和响应等另行计费。导出还用保守长度测量预判再分配。这些限制会在上表理论值/字节数上限之前拒绝高密度输入；计数上限不承诺同等数量任意文档都能导入。准入记账不是进程 RSS 上限。循环读取、模块扫描、值预检、密钥派生前后等设置取消检查。

导出复用 [原子提交器](../src/fppx_atomic_file.h)：独占创建同目录临时文件，写入、刷新并关闭；重读临时文件，比较模式、介绍与完整图/快速参数语义相等且非只读，再检查取消并原子替换目标。失败清理本次临时文件，不先删除旧目标。

| 输入 | 迁移策略 |
| --- | --- |
| legacy | 原读取器及只读预览/转换入口保留；转换为可编辑副本后导出 V3，保留源文件 |
| 普通 V2（含旧索引/加密） | 原读取器保留；已知内容由 GUI 导出 V3 副本，底层缺省 V2 写出仍可用 |
| V2 含上述未保留来源扩展 | 只读并保留原文件；拒绝经 legacy/V2/V3 写出器有损重存 |
| 已知 V3 | 结构合法即可保存；执行条件另行检查 |
| 未知可选格式信息的 V3 | 只读，保留原文件，拒绝有损编辑/入库/重存 |
| 未知必需格式语义的 V3 | 拒绝，使用理解其语义的读取器 |

旧软件不能假定能读 V3。V2 已经丢失的连接 ID、未知模块或额外字段无法通过升级恢复。本轮不提供自动 V3→V2 无损降级；不增加子图、多路合流、资源打包、参数 schema 生成器或 revision 冲突协议。

## 9. 验证记录

源码布局、加密/认证顺序、CBOR 值域、V2/V3 只读诊断、全部写出器保护、预算与提交路径已逐项静态核对。编解码分块已冻结接口/布局/预算，并回报以下 Release 构建及回归：

```sh
cmake -S server_cpp -B build/fppx3-codec -DFFMPEGPP_BUILD_TESTS=ON -DFFMPEGPP_ENABLE_PLUGINS=OFF -DCMAKE_BUILD_TYPE=Release
ctest --test-dir build/fppx3-codec -R '^fppx3_test$' --output-on-failure
ctest --test-dir build/fppx3-codec -R '^(fppx_test|fppx_import_memory_test|plugin_graph_validation_test)$' --parallel 2 --output-on-failure
```

四个目标 fppx3_test、fppx_test、fppx_import_memory_test、plugin_graph_validation_test 编译通过；V3 目标 1/1 通过（20.15 秒），兼容批次含样例 fixture 共 4/4 通过（10.57 秒），其中导入预算 108 项检查、插件图元数据 22 项。以上由编解码分块执行并回报，配置关闭插件运行时，不等同真实插件/目标平台验收。

独立 C++ QA 已从干净配置与构建开始，均退出 0。最终 `cmake --build build/fppx3-codec --target fppx3_adversarial_test -j2` 退出 0；`ctest --test-dir build/fppx3-codec -R '^fppx3_adversarial_test$' --output-on-failure` 为 1/1 通过（2.03 秒），直接运行报告 69 项通过、0 失败。覆盖类型化 CBOR/值域限制、required/optional 模块和能力、整 body 加密、坏 wire、V2 golden 与未知模块/属性只读迁移，以及 params/type_id/gateType。冻结后核心无修改，独立检查未发现核心缺陷。

本轮 GUI/API 新增定向回归共 23 项有成功执行证据：格式 5、持久化 3、更新追踪 2、崩溃报告服务 8、崩溃报告页面 5。首次组合 runner 因 persistence 测试 fixture 的 helper 声明顺序编译问题退出 1（其余四个文件 20 项通过）；修复测试 fixture 后 persistence 单独 3/3、exit 0。详细命令和 analyzer 结果见[交付审计记录第 8 节](fppx-next-format-audit-plan.md)。格式测试使用 BackendClient native API stub；持久化用例执行真实页面与草稿文件 I/O，但保存回调和库/应用状态由 test double 控制；不构成 GUI↔C++ 进程 E2E。最终 39 文件静态分析退出 1，0 error、0 warning、9 style/info（5 条 HEAD 已有，4 条为任务范围非阻断提示）；不声称 analyzer exit 0 或零诊断。未重建或发布任何目标平台安装包，C++/Flutter 测试通过也不替代平台安装器验收。
