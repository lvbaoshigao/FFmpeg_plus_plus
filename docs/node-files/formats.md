# 容器格式、版本与兼容性

`.fppx` 是一组二进制文件格式使用的后缀。当前导入器根据文件头选择 legacy、V2 或 V3 读取器；当前 GUI 的新版导出使用 **V3**。本页用于识别文件和实现读写工具，实际图字段见[字段参考](./schema.md)。

## 三类文件的区别

| 项目 | legacy 1.2 | V2 | V3（当前新版） |
| --- | --- | --- | --- |
| 起始字节 | `46 50 50 58 01 02` | `46 50 50 58 FF` 后接模式 | `46 50 50 58 FE 00 03` 后接模式 |
| 图数据 | gzip 压缩的 UTF-8 JSON | 类型 ID、节点记录、连接块；属性等有 JSON 文本 | 完整图对象的受限 CBOR |
| 顶层结构 | 固定字段与长度 | 模块帧、索引、结束模块 | 20 字节头、模块 body、32 字节 tag |
| 压缩 | gzip | 当前写出不压缩数据模块 | 当前写出不使用 gzip 或其他压缩 |
| 完整性 | gzip 自身校验与长度检查 | CRC32；加密时另有 HMAC | 明文 SHA-256；加密 HMAC-SHA256 |
| 加密 | 不支持 | 仅数据模块加密，介绍明文 | 整个模块 body 加密，包括介绍与 manifest |
| 连接 ID | 图 JSON 内保存 | 读取时可能重建为 `conn_0` 等 | 直接保留完整连接对象和 ID |

应用声明版本 `6.0.0-beta3+2`、容器版本 3、manifest 的 `document_schema_version: 1` 分别承担不同职责。图根自带的 `schemaVersion` 也不能替代任何一个文件头字段。

## legacy：冻结的旧结构

legacy 已由新版取代。当前应用只读预览旧图，确认转换后才载入新版编辑器；旧条目的兼容导出和底层旧编码器仍保留。编写新工具应优先写 V3。教程 Python 工具利用下面的冻结结构，为手写 JSON 提供迁移入口。

所有长度都按字节计，多字节整数用大端序：

| 偏移 | 长度 | legacy 1.2 字段 |
| --- | --- | --- |
| 0 | 4 | ASCII `FPPX` |
| 4 | 1 | 配置主版本 `1` |
| 5 | 1 | 配置次版本 `2` |
| 6 | 1 | 最低软件兼容主值 `3` |
| 7 | 1 | 兼容范围增量 `2`，即范围 3～5 |
| 8 | 1 | 模式 `1`，节点图 |
| 9 | 2 | 介绍的 UTF-8 字节数 D |
| 11 | D | 介绍 |
| 11 + D | 4 | gzip 数据字节数 L |
| 15 + D | L | gzip 压缩的图 JSON |

例如，空介绍的文件先写 `46 50 50 58 01 02 03 02 01 00 00`，随后是 4 字节压缩长度和 gzip 数据。不要直接在后面拼接未压缩 JSON。

旧格式的内部当前软件兼容值冻结为 **5**，不能因应用版本为 6 就把头部改为 6。介绍长度限制为 65535 个 UTF-8 字节，中文字符可能占多个字节。gzip 提供压缩和损坏检查，不提供保密；解压即可恢复图。

## V2：历史模块容器

V2 前 6 字节为 `FPPX + FF + mode`；`mode=1` 是节点图，`mode=2` 是快速参数。`FF` 是文件族标记，后面没有独立的全局版本号。

每个模块是 `u8 ID + u32 载荷长度 + 载荷`，长度用大端序。当前 V2 写出顺序为：

```text
文件头 → 00 索引 → 01 介绍 → 02 加密信息 → 03 数据
       → [05 HMAC] → 04 CRC32 → FF 结束
```

CRC32 覆盖文件开头到 CRC 模块之前的全部字节。读取器也兼容没有索引的早期 V2；索引不改变图的执行能力。类型使用注册表中的 16 字节 ID，文件内节点数字编号用于连接引用，节点属性和逻辑块仍包含 JSON 文本。V2 并不是只给 legacy 更换 JSON schema，也不是完整图所有字段的通用二进制编码。

V2 不完整保留所有来源信息。普通 V2 可以在当前 GUI 编辑，保存或导出时使用 V3；含未知模块、不能完整表达的属性外层字段或载荷尾随扩展时会只读保护。V2 以前已经丢失的连接 ID 或字段，升级无法恢复。

## V3 固定头与文件边界

V3 节点图前 8 字节为：

```text
46 50 50 58 FE 00 03 01
F  P  P  X  标记 版本3 模式1
```

固定头共 20 字节；多字节字段为无符号大端整数。

| 偏移 | 长度 | 字段 | 允许值 |
| --- | --- | --- | --- |
| 0 | 4 | magic | ASCII `FPPX` |
| 4 | 1 | marker | `0xFE` |
| 5 | 2 | container version | `3`，字节为 `00 03` |
| 7 | 1 | mode | `1` 节点图，`2` 快速参数 |
| 8 | 1 | algorithm | `0` 明文，`1` AES-128-CBC，`2` AES-256-CBC |
| 9 | 1 | KDF | 明文 `0`；加密 `1`，PBKDF2-HMAC-SHA256 |
| 10 | 4 | iterations | 明文 `0`；加密写出 200000，读入接受 1～1000000 |
| 14 | 1 | salt length | 明文 `0`，加密 `16` |
| 15 | 1 | IV length | 明文 `0`，加密 `16` |
| 16 | 4 | stored body length | 明文模块序列长度，或加密后的密文长度 |

```text
固定头 20 B | salt | IV | stored body | tag 32 B
```

明文没有 salt、IV。body 不得为空，总文件长度必须精确等于 `20 + saltLength + ivLength + storedBodyLength + 32`。截断、尾随数据和长度不匹配均拒绝。V3 没有 V2 的索引、CRC32 或结束模块，由 body 的边界确定模块结束。

## V3 模块和 manifest

解密后的 body 是模块序列，每个帧头 9 字节：

```text
moduleId u16 | moduleVersion u16 | flags u8 | payloadLength u32 | payload
```

`flags & 1` 表示必需；其他 flag 位非法。模块 ID 不能重复，前三个模块固定如下，不能在其前面插入其他模块：

| 顺序 / ID | 版本 | flags | CBOR 载荷 |
| --- | --- | --- | --- |
| 1：manifest | 1 | 1 | 文档 schema 与能力对象 |
| 2：description | 1 | 1 | UTF-8 字符串，可以为空 |
| 3：document | 1 | 1 | mode 1 的完整 graph 对象；或 mode 2 的 quick_items 数组 |

节点模式的 manifest 以下列 JSON 形式展示，**文件内实际是 CBOR**：

```json
{
  "document_schema_version": 1,
  "required_capabilities": ["typed-values-v1", "graph-document-v1"],
  "optional_capabilities": []
}
```

快速模式把 `graph-document-v1` 换为 `quick-items-v1`。schema 必须是整数 1，required 集合必须恰好包含该模式的两项基础能力。每个能力列表最多 64 项，名称是非空 UTF-8 字符串，最长 128 字节，同一列表不能重复。

未知必需模块、能力，或不支持的基础模块版本/schema 会拒绝导入。未知可选模块、manifest 额外键、未知可选能力使整个文档只读；不能把“可选”理解为可以丢弃后重存。

## CBOR 支持的值与图保留规则

| 值 | 支持范围 |
| --- | --- |
| null、布尔 | 支持；已知结构字段的具体约束仍生效 |
| 整数 | `-2^63`～`2^63-1` |
| 浮点 | 有限的 binary16/32/64 值；不接受 NaN、正负无穷 |
| 字符串 | 长度明确、合法 UTF-8 |
| 数组、对象 | 确定长度；对象键必须为 UTF-8 文本且不能重复 |
| 字节串、语义标签、undefined、不定长值 | 不支持 |

每个已知模块必须恰好包含一个完整 CBOR 值。V3 后端直接编码完整对象，不拆开重建节点、连线或逻辑块；保留根、节点、边、逻辑块与参数中的额外字段。GUI 模型也保留扩展字段，但会按模型序列化已知字段，例如补默认坐标、把逻辑门别名统一为 `gate`、省略默认数据线的 `kind`；不能用文件字节完全相同来判断语义是否保留。

UTF-8 文本仍然是合法数据，名称、路径中出现大括号也正常。“采用二进制编码”不等于删除全部字符串。V3 不打包媒体资源，不因能够保存 `fromPort`、`schemaVersion` 或自定义对象就增加新的执行语义。

## 校验、加密与压缩

明文 V3 的尾部为 `SHA256(header || body)`，用于发现损坏，不能证明文件来自谁。加密 V3 的尾部为 `HMAC-SHA256(macKey, header || salt || IV || ciphertext)`；读取先校验 HMAC，再解密与解析模块。

加密使用 PBKDF2-HMAC-SHA256 派生 AES key 和 32 字节 MAC key，随机 salt、IV 各 16 字节。AES-CBC 采用 PKCS#7 填充，总会增加 1～16 字节；当前默认 AES-256-CBC，也可选择 AES-128-CBC。GCM 的历史预留常量不代表已实现。整个 V3 body 加密，介绍和 manifest 都在其中；头部、salt、IV 和密文长度仍可见。

V3 不进行 gzip 压缩。不要在 CBOR 前后再自行套 gzip，也不要给 V3 添加 V2 CRC 模块。口令缺失会返回 `need_password: true`，口令错误与认证失败不会产生可用图。强制导入不会绕过认证、结构、预算或必需能力检查。

## 只读保护与安全迁移

| 输入 | 当前 GUI 行为 |
| --- | --- |
| legacy 图 | 只读预览，确认“转换为新版”，创建可编辑副本 |
| 普通 V2 | 直接载入；保存和新版导出使用 V3 |
| V2 含未保留来源扩展 | 提示只读，拒绝入库或编辑，保留原文件 |
| 已知 V3 | 结构合法即可保存；执行单独检查 |
| V3 含未知可选格式信息 | 只读，保留原文件，拒绝有损编辑、入库或重存 |
| V3 含未知必需格式信息 | 拒绝导入，需使用理解该格式的读取器 |

只读返回的 `format_extensions` 只描述 manifest、模块 ID/版本/大小或只读原因，不含未知模块原始载荷。**原文件是这些未知内容的完整载体。**不要删除 `_fppx3_read_only` 或只读诊断以强行重存；legacy、V2、V3 写出器都拒绝这类有损操作。

图内可保留的普通扩展字段，与容器中未知可选格式模块是两件事。未知节点语义通常可以作为文档保存，但不能执行；只读格式扩展则连重新保存都受到保护。当前不提供自动、无损的 V3 → V2 降级。

## 预算与写盘行为

V3 当前限制如下；资源预算还可能在到达理论计数上限前拒绝输入。

| 项目 | 上限 |
| --- | --- |
| 解密后的整个模块 body | 16 MiB |
| 介绍 | 1 MiB UTF-8 字节 |
| 模块 | 64 个，包含 3 个基础模块 |
| 容器嵌套深度 | 从根 0 起，容器 depth 小于 128 |
| 已知 CBOR 值与映射键 | 跨模块累计 1000000 |
| 内存准入记账 | 单请求 128 MiB，全局在途 256 MiB |

明文文件最多 `16 MiB + 52` 字节，加密文件最多 `16 MiB + 100` 字节；API 的 JSON 传输请求还有自己的更小限制。准入记账不等于进程 RSS 上限。

V3 后端在同目录临时文件写入并刷新，重读后比较模式、介绍与完整图/快速参数的语义，检查取消，再原子替换目标；失败会清理本次临时文件，保留旧目标。这描述后端写入路径。GUI 还会经过系统保存对话框，须以最终保存结果为准。

## 工具作者应明确指定版本

- `fppx_import` 自动选择 legacy、V2 或 V3。
- `fppx2_import` 是 V2 专用入口，不是新版自动导入入口。
- `fppx2_export` 指定整数 `format_version: 3` 才写 V3；缺省或整数 `2` 仍写 V2。名字中的 `2` 不限制它选择 V3。
- 返回的 `format_version` 区分 legacy=1、V2=2、V3=3；`is_new_format` 对 V2、V3 都为真。

完整封装示例见[原生后端封装](./pack-import.md#直接用当前后端生成-v3)，图结构与传输请求的 `graph` 外壳区别见[字段参考](./schema.md)。

## 实现依据

- [V3 原始技术规范](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/docs/fppx-v3-format.md)、[V3 常量](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx3_format.h)、[V3 编解码](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx3.cpp)、[CBOR 预检](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx3_cbor.cpp)。
- [旧头常量](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx_legacy.h)、[legacy 编解码](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx_legacy.cpp)、[V2 编解码](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx2.cpp)、[加密实现](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx_crypto.cpp)。
- [文档结构检查](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx_validate.cpp)、[图模型](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/models/models.dart)、[统一文件服务](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/fppx2_service.dart)。
