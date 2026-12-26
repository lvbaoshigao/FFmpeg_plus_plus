# 原生后端 FFI 与 JSON 协议

本页记录宿主开发使用的共享库接口及常用请求，是当前实现参考，未承诺独立于应用版本的完整稳定媒体 SDK。插件作者使用[插件 API](../plugins/api.md)，外部 AI 客户端使用[MCP](../features/mcp.md)。版本边界见[版本与迁移](../reference/versions.md)。

## C ABI 与生命周期

声明位于[ffmpegpp_exports.h](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/server_cpp/src/ffmpegpp_exports.h)，实现位于[dll_main.cpp](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/server_cpp/src/dll_main.cpp)。函数使用 C 链接；整数为 32 位，字符串为 NUL 结尾的 UTF-8。

| 函数 | 返回值与所有权 |
| --- | --- |
| `int ffmpegpp_init(void)` | 启动工作线程；0 成功，-1 失败；启动后输出 ready 事件 |
| `int ffmpegpp_request(const char *json_utf8)` | 同步读取/复制请求；0 表示接受或已处理内联控制，不表示业务成功；-1 表示拒绝。输入缓冲在返回后可释放 |
| `char *ffmpegpp_poll(void)` | 非阻塞取下一条消息；无消息时 NULL；非空返回调用方拥有的副本 |
| `void ffmpegpp_free(char *ptr)` | 释放 poll 返回的地址；不能混用调用方 CRT/free 或 Python 自动字符串转换 |
| `void ffmpegpp_shutdown(void)` | 请求取消、解除暂停并等待工作与辅助线程退出；返回后才能卸载库 |

顺序为加载库 → init → 持续 poll 并按 ID 分发 → 停止提交 → shutdown → 释放剩余消息 → 卸载。JSON action `shutdown` 只发起关闭，不能替代负责 join 的 C 函数。关闭请求发出后，必须先调用 `ffmpegpp_shutdown()` 结束旧会话，再重新初始化。Windows 外部宿主必须在 `FreeLibrary` 之前显式调用 shutdown，不能依赖 DllMain 持锁兜底。FFI 调用共享进程级状态，不应为每个任务重新初始化库。

## 请求与响应

```json
{"id":"check-1","action":"ping","params":{}}
```

普通请求使用唯一非空字符串 id（UTF-8 最多 1024 字节，保留 `unknown` 用于无法关联的错误）、字符串 action 和对象 params。内联控制、媒体工作队列与辅助线程共享 ID 空间：运行或排队中的 ID 不能重复使用。部分内联控制历史上允许省略 id；新客户端应统一提供。单条请求必须小于 4 MiB，JSON 容器嵌套最多 64 层。

成功响应：`{"id":"check-1","success":true,"data":{"pong":true}}`。失败使用 `success:false` 和 error；data 可包含结构化错误/警告。请求返回 -1 时不能无限等待回复；重复活跃 ID 只返回 -1，不排入同 ID 错误，以免误完成原请求。其他拒绝可能在返回前已同步排入错误响应，立即重用 ID 前须先消费这些响应，同时继续分发其他 ID 的回复。

| 消息 | 分发方式 |
| --- | --- |
| `{type:"ready",version:...}` | 初始化事件；版本字符串不是全部能力证明 |
| `{id,success,data?,error?}` | 按请求 ID 完成等待者 |
| `{type:"progress",task_id,...}` | 任务进度；不能当最终成功响应 |
| `{type:"audit",task_id,warnings:[...]}` | 任务警告；结合最终结果判断 |
| `{type:"transport_error",error:...}` | 至少一条响应已丢失；失败全部等待者、停止提交并调用 C shutdown，再重新 init |

轮询应由单个接收器集中分发，避免一个请求消费另一个请求的响应。短请求应设置超时；长媒体请求必须在终态、传输失败或关闭时完成等待者。当前[消息队列](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/server_cpp/src/message_queues.h)限制输入 1024 条/16 MiB、输出 4096 条/32 MiB、单条输出 16 MiB，输出积压会丢弃最旧消息，并在下一次 poll 优先返回可靠的 transport_error 事件。该事件位于有界队列之外，不会被后续积压淘汰；poll 分配失败或无法序列化失败回复时也使用该通知。宿主收到后必须失败全部等待者并 shutdown，不能继续信任剩余消息构成完整结果；重新 init 会清空队列及丢失标志。超大单条业务结果会优先转为关联失败回复。超时或关闭应清理等待者，不能把“尚未收到”认作“未曾执行”。

## 常用 action

| action | params / 结果用途 |
| --- | --- |
| `ping` | 空对象；返回 pong |
| `check_env` | 空对象；检测 FFmpeg 环境，不能替代真实处理 |
| `set_paths` | ffmpeg、ffprobe；可选 temp_dir，所有参数通过类型检查后再更新路径 |
| `probe` | filepath；返回媒体探测信息 |
| `query_ffmpeg_features` | FFmpeg 能力查询；与插件安全允许列表分别处理 |
| `pause` / `resume` | task_ids 字符串数组（也支持 task_id）；目标须在工作队列中或正在执行 |
| `cancel` | task_ids 或 task_id 指定目标。空数组且没有 task_id 时拒绝请求。仅同时省略这两个字段才会全局取消 |
| `transcode` / `subtitle` | input、output 与对应 options / subtitle_options |
| `extract_frame` | input、output、time（秒） |
| `concat` / `image_sequence` | files、output 及各自模式、framerate / options |
| `plugin_capabilities` | 发现当前后端的插件支持；应先检查再配置运行时或调用 |

宿主通过预定义的 action 调用媒体处理功能。请求发送与响应分发见 [NativeBackend](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/NativeBackend.kt)，媒体参数和路径校验见[处理器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/server_cpp/src/handlers.cpp)。图快照和内部清理步骤由宿主管理。

### 像素格式与图片序列

转码和字幕烧录优先使用显式指定的 `pix_fmt`。输入存在多条视频轨时，FFV1 和 libx265 会根据 FFmpeg 实际选中的视频轨协商像素格式。后端只在能确认单条视频轨为 10 位且输出格式为 8 位时提示降位。音频提取和直接复制视频流不会触发该提示。

`image_sequence` 使用 FFV1 时保留原图尺寸，未指定像素格式时允许保留 RGB 和透明通道。`concat` 和 `image_sequence` 均支持文件夹或文件名中包含单引号，仍拒绝含换行符的路径。

## 配置文件接口

优先使用 `fppx_import`，由后端按文件头自动选择格式：

```json
{"id":"import-1","action":"fppx_import","params":{"path":"/absolute/path/flow.fppx","force":false,"password":""}}
```

path 是调用进程可访问的本地路径，示例须替换。data 包含 mode、is_new_format、description、encrypted、need_password、graph、quick_items、errors、warnings、unknown_type_ids、forced 等结果；不能假设成功时 graph 总是对象。

- 加密文件未提供口令时，success=false 且 data.need_password=true；收集口令后重试，不将口令写日志。
- 新版包含未知类型且 force=false 时，可返回 success=true、unknown_type_ids 非空、graph=null。确认保留结构后用 force=true 重试；未知类型仍不可执行。
- mode=1 为节点图，mode=2 为快速模式；历史非节点载荷不能直接视为 PipelineGraph。
- `fppx2_export` 接受 path、mode、description、encrypted、password、encrypt_algo 和 graph 或 quick_items。mode=1 传 graph，mode=2 传 quick_items；encrypted=true 要求非空口令，encrypt_algo 为 1（AES-128-CBC）或默认 2（AES-256-CBC）。可选 `format_version` 指定外层格式；工具作者需显式传 `3` 生成当前 V3，遗漏时底层导出器仍默认为 V2。
- `fppx2_import`、`fppx_legacy_import` 和 `fppx_legacy_export` 专用 action 仍保留；后者接受 path、graph、description。节点编辑器导出新版，配置库旧条目仍可按原旧格式导出；旧版编码器没有因此移除。

写出时后端做文档结构检查；V3 可接受结构正确但尚未可执行的图。图形编辑器运行前再做连接、媒体、逻辑、插件等执行校验。实际媒体、路径和编码器仍需在任务运行阶段核验。当前工作区导入采用有界解压及共享在途预算，资源不足和取消应按失败处理；这些阈值不是全进程 RSS 保证。格式见[文件兼容性](../node-files/formats.md)，字段依据见[fppx2.h](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/server_cpp/src/fppx2.h)。

## 最小 Python 调用示例

保存为本地脚本，以 Python 3.9+ 运行并传入当前平台后端库的绝对路径。此例只执行 ping，不处理媒体。

```python
import ctypes
import json
import sys
import time

lib = ctypes.CDLL(sys.argv[1])
lib.ffmpegpp_init.argtypes = []
lib.ffmpegpp_init.restype = ctypes.c_int32
lib.ffmpegpp_request.argtypes = [ctypes.c_char_p]
lib.ffmpegpp_request.restype = ctypes.c_int32
lib.ffmpegpp_poll.argtypes = []
lib.ffmpegpp_poll.restype = ctypes.c_void_p  # 保留原始地址，不能设为 c_char_p
lib.ffmpegpp_free.argtypes = [ctypes.c_void_p]
lib.ffmpegpp_free.restype = None
lib.ffmpegpp_shutdown.argtypes = []
lib.ffmpegpp_shutdown.restype = None

if lib.ffmpegpp_init() != 0:
    raise RuntimeError("backend init failed")
try:
    request = {"id": "ping-1", "action": "ping", "params": {}}
    if lib.ffmpegpp_request(json.dumps(request).encode("utf-8")) != 0:
        raise RuntimeError("request rejected")
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        pointer = lib.ffmpegpp_poll()
        if not pointer:
            time.sleep(0.01)
            continue
        try:
            message = json.loads(ctypes.string_at(pointer).decode("utf-8"))
        finally:
            lib.ffmpegpp_free(pointer)
        if message.get("id") == "ping-1":
            if not message.get("success"):
                raise RuntimeError(message.get("error", "ping failed"))
            print(message)
            break
    else:
        raise TimeoutError("ping timed out")
finally:
    lib.ffmpegpp_shutdown()
```

应用内优先复用 NativeBackend，避免另建轮询器与请求关联表。此例展示内存所有权和退出顺序，不处理多任务重试、事件订阅或版本协商。
