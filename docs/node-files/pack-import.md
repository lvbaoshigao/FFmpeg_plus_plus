# 封装、导入、迁移与排障

本页把图 JSON 变成应用能够读取的文件。当前推荐 V3：可以先下载真实示例熟悉导入，也可从界面创建，或用当前原生后端封装手写图。只安装 Python 标准库的旧教程工具仍可生成 legacy 1.2，再由应用转换。

## 先导入一份真实 V3 示例

下载[音频波形图 V3 文件](/examples/audio-waveform-v3.fppx)，其图内容对应[波形图 JSON 源稿](/examples/audio-waveform.json)。这是由当前后端生成的 V3 二进制文件，不是改了后缀的 JSON。

1. 打开“配置库”，点“导入配置”，选择下载的 `.fppx`。
2. 确认它被识别为节点图。普通 V3 会作为可编辑配置入库，不需要 legacy 转换。
3. 打开条目，核对 3 个节点、2 条数据线：源文件 → 音频波形图 → 输出。
4. 确认波形图参数为 1280×720、PNG，输出名后缀为 `_waveform`。
5. 在项目中应用到一份音频，检查最终输出位置，再手动加入队列。预期输出是一张静态 PNG。

直接在节点编辑器“导入配置”也能读取 `.fppx`，但会替换当前画布。先保存已有工作；导入后的画布还需要显式保存才写回当前配置或项目。快速模式文件 `mode=2` 应在配置库导入，不是节点画布。

::: warning 图 JSON 不是快捷配置 JSON
配置库的 `.json` 入口读取快捷配置结构，不能直接导入本章的裸 graph JSON。也不要把图 JSON 重命名为 `.fppx`；文件头、模块和完整性标签缺一不可。
:::

## 直接用当前后端生成 V3

适合已有当前平台原生后端库、希望批量生成配置的读者。不需要自行实现 CBOR、二进制长度或加密。只希望使用 GUI 的读者可按[从界面创建并保存](./first-file.md#从界面创建并保存)操作。

### 准备三项输入

- 当前平台、确实支持 V3 的原生后端库：Linux 通常为 `libffmpegpp.so`，Windows 为 `ffmpegpp.dll`，macOS 为相应 `.dylib`。使用安装目录或自己构建得到的库；路径和依赖随平台不同。
- 已编写的图 JSON，例如[视频截取源稿](/examples/clip-video.json)。
- 一个尚不存在的输出路径，便于保留已有文件。

应用版本文本不能单独证明库的能力。导出请求必须显式指定整数 `format_version: 3`，并检查结果也为 3；底层 action 名字仍叫 `fppx2_export`，省略格式参数会使用 V2。

### 一个完整的 Python 封装示例

把下面代码保存为 `pack_v3.py`，要求 Python 3.9+，仅使用标准库。本例生成未加密 V3，然后立即导入并比较完整图的语义；不会运行媒体任务。

```python
import ctypes
import json
from pathlib import Path
import sys
import time


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key: " + key)
        result[key] = value
    return result


def reject_constant(value):
    raise ValueError("non-finite JSON number: " + value)


if len(sys.argv) != 4:
    raise SystemExit("usage: python3 pack_v3.py BACKEND GRAPH.json OUTPUT.fppx")
backend_path = Path(sys.argv[1]).resolve()
graph_path = Path(sys.argv[2]).resolve()
output_path = Path(sys.argv[3]).resolve()
if output_path.exists():
    raise SystemExit("output already exists; choose a new path")
graph = json.loads(graph_path.read_text(encoding="utf-8-sig"),
                   object_pairs_hook=unique_object,
                   parse_constant=reject_constant)

lib = ctypes.CDLL(str(backend_path))
lib.ffmpegpp_init.argtypes = []
lib.ffmpegpp_init.restype = ctypes.c_int
lib.ffmpegpp_request.argtypes = [ctypes.c_char_p]
lib.ffmpegpp_request.restype = ctypes.c_int
lib.ffmpegpp_poll.argtypes = []
lib.ffmpegpp_poll.restype = ctypes.c_void_p
lib.ffmpegpp_free.argtypes = [ctypes.c_void_p]
lib.ffmpegpp_free.restype = None
lib.ffmpegpp_shutdown.argtypes = []
lib.ffmpegpp_shutdown.restype = None


def call(ident, action, params):
    raw = json.dumps({"id": ident, "action": action, "params": params},
                     ensure_ascii=False, allow_nan=False).encode("utf-8")
    if len(raw) >= 4 * 1024 * 1024:
        raise ValueError("request must be smaller than 4 MiB")
    if lib.ffmpegpp_request(raw) != 0:
        raise RuntimeError("backend rejected request: " + ident)
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        pointer = lib.ffmpegpp_poll()
        if not pointer:
            time.sleep(0.01)
            continue
        try:
            message = json.loads(ctypes.string_at(pointer).decode("utf-8"))
        finally:
            lib.ffmpegpp_free(pointer)
        if message.get("type") == "transport_error":
            raise RuntimeError(message)
        if message.get("id") != ident:
            continue
        if message.get("success") is not True:
            raise RuntimeError(message)
        return message.get("data", {})
    raise TimeoutError(ident)


if lib.ffmpegpp_init() != 0:
    raise RuntimeError("backend init failed")
try:
    exported = call("doc-export", "fppx2_export", {
        "path": str(output_path), "mode": 1, "format_version": 3,
        "description": "手写节点图", "encrypted": False, "graph": graph
    })
    if exported.get("format_version") != 3:
        raise RuntimeError("backend did not confirm V3; inspect the output")
    imported = call("doc-import", "fppx_import", {"path": str(output_path)})
    if (imported.get("format_version") != 3 or imported.get("mode") != 1
            or imported.get("read_only") is not False
            or imported.get("graph") != graph):
        raise RuntimeError("V3 semantic round-trip did not match")
    print("PASS V3:", output_path)
finally:
    lib.ffmpegpp_shutdown()
```

Linux 命令写法如下，替换库路径；Windows 可使用 `py -3`，并填 Windows 库的绝对路径：

```sh
python3 pack_v3.py /absolute/path/libffmpegpp.so clip-video.json clip-video-v3.fppx
```

预期输出为 `PASS V3: ...`。脚本用 `c_void_p` 保留 poll 返回地址，解析后调用 `ffmpegpp_free`，并在退出前关闭库。不要将返回类型改为 `c_char_p`，否则容易丢失需要释放的原始地址。本例是单进程、顺序请求的独立脚本；应用内应复用已有后端桥，不要再建一个竞争读取消息的轮询器。

文件 body 上限不等于 JSON API 请求上限：该请求要求小于 4 MiB、JSON 容器嵌套最多 64 层；V3 还有自己的大小、深度和内存预算。超限时应缩小图，不要依赖强制导入绕过。C ABI 与消息生命周期详见[原生后端接口](../development/backend-api.md)。

### 导出接口速查

| 参数 | 本例值 / 缺省 | 含义 |
| --- | --- | --- |
| `path` | 本机绝对路径 | 后端可写的目标位置 |
| `format_version` | 显式整数 `3` | 选择 V3；缺省仍为 V2 |
| `mode` | `1` | 节点图；`2` 需要 `quick_items`，不使用 graph |
| `graph` | 图对象 | mode 1 的完整源图 |
| `description` | 字符串，缺省空 | V3 介绍，最多 1 MiB UTF-8 字节 |
| `encrypted` | false | true 时还需非空 password |
| `password` | 字符串 | 加密口令；别写入源图、日志或公开脚本 |
| `encrypt_algo` | 默认 `2` | `1` AES-128-CBC，`2` AES-256-CBC |

需要加密文件时优先使用 GUI 的口令输入与再次确认流程。通过 API 加密时，重新导入也要提供相同口令。V3 加密包括介绍和 manifest；只读扩展状态必须继续传递，不能删除标记重存。

导入统一使用 `fppx_import`，读取 `format_version`、`mode`、`read_only`、`graph`、`errors`、`warnings`；`graph` 并非总是对象。未知 V2 类型可能先要求强制导入确认，未知 V3 执行语义也可能仅作为文档保留，均不能据此允许运行。

## 使用旧教程工具作为迁移入口

仅有 Python、尚不准备调用原生库时，可以先生成 legacy。保存[教程工具](/examples/fppx_tool.py)和[视频截取 JSON](/examples/clip-video.json)到同一目录：

```sh
python3 fppx_tool.py check clip-video.json
python3 fppx_tool.py pack clip-video.json clip-video-legacy.fppx --description "截取视频第2至8秒"
```

`check` 检查图结构、ID、端口、环路和部分参数；`pack` 生成 **legacy 1.2 节点文件**。它不会生成 V2/V3，不处理快速模式或 AES，也不替你运行媒体。输出文件已存在时会失败，请另选名字，例如 `clip-video-revised.fppx`。

工具限制源 JSON/解压后 JSON 为 16 MiB，输入 `.fppx` 为 256 MiB。工具采用已知节点和部分参数约束，比 V3 文档保存更严格；它不计算控制门值、完整逻辑块语义或当前插件声明。不要把工具的拒绝当作应用能力不存在，也不要把它的通过当作执行证明。

### 在应用中转换 legacy

1. 从配置库“导入配置”选择生成的 legacy 文件。
2. 打开旧条目，进入“旧版配置 · 只读预览”。核对节点、连线、逻辑参数和输出规则。
3. 点“转换为新版”，确认“转换”。默认保留旧条目，并创建名称带“(新版副本)”的新条目，随后打开新版编辑器。
4. 检查新图，点“保存”。再从编辑器或配置库导出，得到 V3 文件。
5. 保留源 JSON 和磁盘上的原 legacy 文件，再用短素材验证。截取示例应有 3 个节点、2 条数据线，控制示例为 4 个节点、3 条连线和 1 个分组。

在配置库转换窗口取消“保留原文件”，实际影响的是**旧配置库条目**：先保存新版副本，再移除旧条目，不能理解为删除了磁盘下载的 `.fppx`。若移除失败，新版副本已保留，旧条目也会留下。

直接从节点编辑器导入 legacy 时，同样先只读预览、确认转换；确认前不替换当前画布。该入口不提供删除磁盘源文件的步骤，也不会自动创建独立配置库条目；须保存到当前编辑对象，或另行导出。

### 解包 legacy 检查源图

```sh
python3 fppx_tool.py unpack clip-video-legacy.fppx recovered.json
python3 fppx_tool.py check recovered.json
```

工具仅解包 legacy **1.2** 并打印介绍，不保证读取所有历史变体。V2、V3 需要用应用或 `fppx_import` 读取；不要用修改头部的方法伪装旧格式。

## 迁移普通 V2 和只读扩展文件

普通 V2 导入后可以直接打开编辑，不经过 legacy 转换预览。编辑后保存会将当前配置库条目标为 V3，GUI 新版导出也写 V3；这不会改写原磁盘文件。底层 V2 导出 API 为兼容旧调用方仍保留，GUI 没有把任意 V3 无损降回 V2 的通用选择。

含未知可选格式信息的 V3，以及含不能完整保留来源扩展的 V2，会返回只读结果。当前 GUI 阻止这类结果入库或编辑；写出器也拒绝有损重存。保留原 `.fppx`，使用理解其格式的读取器，不能依据诊断中的模块 ID/大小重建原内容。详见[只读保护](./formats.md#只读保护与安全迁移)。

## 按层排查问题

| 现象 | 检查和处理 |
| --- | --- |
| 魔数不匹配、不是 FPPX | 检查是否只改后缀，或下载成了 HTML；重新获取真实二进制文件 |
| JSON 解析失败 | 去掉注释、尾逗号、重复键，使用普通双引号和 UTF-8；数字不能是 NaN/无穷 |
| 不支持的格式版本、导出未确认 V3 | 核对实际原生库；请求必须为整数 `format_version: 3`，不能填字符串 `"3"` |
| 文件长度、CRC32 或 SHA-256 失败 | 保留损坏文件供排查，从原来源重新获取或重新导出；不要只改校验值 |
| 提示需要口令 | 输入正确口令后重试；首次未提供口令是正常流程 |
| “口令错误，或文件已损坏 / 被篡改” | 检查口令与文件完整性；强制导入不能绕过认证 |
| “只读配置”或不支持的必需能力 | 保留原文件，用支持该格式/扩展的版本处理，不删除只读标记 |
| 连线引用不存在、ID 重复 | 核对 `from/to/childNodeIds/selections.nodeId`，复制节点后同步更新引用 |
| 能保存却不能入队 | 检查未连通图、未知节点/块、命名端口、未知 kind、插件状态与执行警告 |
| 提示多条数据输入 | 普通节点只支持单输入，改为独立输出或受支持的组合流程 |
| 通用节点提示选择媒体类型 | 填适用的 `params.media_type`，核对上游输出类型 |
| 截取时间变成 0 或预览为空 | 空模板无素材时长；在实际视频编辑器设置，或核对 JSON 秒数和媒体范围 |
| 最后处理步骤被门禁用、条件未跳过末步 | 查阅[控制与末步保护](./logic.md)，保留实际产出步骤 |
| 资源不足、超出预算、请求过大 | 缩小或拆分图和扩展字段，分别核对 API 与容器上限 |
| 保存失败或库发生变化 | 保留画布/草稿，按提示重试或重新载入库；成功导出不等于库已保存 |
| 导入成功但真实运行失败 | 查看任务日志、素材、目录权限、外部资源、FFmpeg 和插件能力 |

## 自查结果应记录什么

最少记录实际后端、文件族、导入模式、节点/边/块数、只读与警告状态、导出后再导入的图是否一致。加密文件再核对正确口令成功、错误口令被拒；修改字节后的文件应无法通过完整性检查。最后用短素材单独验证输出，不能用格式往返替代媒体验收。

仓库维护者可从文档目录运行 `npm run docs:check-examples` 检查现有 JSON 教程子集；该命令不验证 V3 二进制或真实媒体。V3 下载文件应另用当前后端导入、核对文件头，并与对应 JSON 比较。更多维护检查见[本地验证](../deployment/local.md#提交前检查)。

## 实现依据

- [统一文件服务](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/fppx2_service.dart)、[原生桥](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/backend_client.dart)、[C ABI](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/ffmpegpp_exports.h)。
- [V3 编解码](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx3.cpp)、[V2/版本选择](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx2.cpp)。
- [配置库](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/config_library_page.dart)、[legacy 预览页](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/legacy_pipeline_preview_page.dart)、[画布导入与保存](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/pipeline_editor_page.dart)。
