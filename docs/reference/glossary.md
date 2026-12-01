# 7.3 术语表

本节定义 FFmpeg++ 界面与文档中的常用术语。解释以本应用中的具体含义为准；相关操作与限制见对应章节。

## 项目、流程与任务

| 术语 | 定义 | 适用范围与限制 |
| --- | --- | --- |
| 项目/媒体列表 | 当前加入应用、准备处理的媒体 | 添加成功不等于解析成功 |
| 探测/解析 | 读取媒体编码、时长、尺寸、轨道等信息 | 不会因此生成转码成品 |
| 节点 | 一个处理、输入输出或逻辑步骤 | 节点外观不是实际视频效果预览 |
| 管线/流程/节点图 | 节点及连线定义的处理关系 | 执行顺序由连线决定，不能仅按画布位置判断 |
| 串行链 | 按顺序依次执行的处理步骤 | 快捷配置不支持任意分支 |
| 容器 | 应用内的一组文件及其共用流程 | 与 MP4/MKV 等媒体封装格式中的容器概念不同 |
| 独立文件流程 | 绑定某一个文件的配置 | 容器整体运行仍用容器流程 |
| 配置库 | 可重复应用的模板集合 | 不是媒体素材库 |
| FPPX | 配置交换文件 | 不自动包含全部媒体与外部依赖 |
| 草稿自动保存 | 编辑器留存未提交图的恢复信息，具体触发方式见[保存与草稿](../nodes/saving.md) | 不是完整项目备份或编码断点续传 |
| 入队 | 创建等待执行的任务 | 不等于立即开始 |
| 终态 | 完成、失败与取消等任务结束状态 | “清除已完成”会清理这些终态记录 |
| 无产物 | optional 插件显式结束且本次运行没有终端新文件的完成结果 | 不等于失败，不提供打开旧目标文件的入口 |
| live 插件声明 | 当前已安装、启用且兼容的节点声明 | 决定执行能力；图中的 snapshot 仅作显示与保留数据 |

## 媒体处理

| 术语 | 定义与说明 |
| --- | --- |
| FFmpeg / FFprobe | 前者负责实际媒体处理，后者用于读取媒体信息；具体流程可能还会调用其他探测能力 |
| 编码器 | 将媒体编码成特定压缩格式的实现，例如 H.264 的 x264、NVENC、MediaCodec |
| 编码格式与封装格式 | H.264/HEVC/AAC 属于编码格式；MP4/MKV 等封装格式用于组织媒体流。仅修改扩展名不会完成转码 |
| 复制流（copy） | 尽量不重新编码地复制压缩数据；需要滤镜或不兼容封装时不能一概使用 |
| 硬编 | 使用设备专用编码能力进行处理，仍依赖 FFmpeg 编译支持、驱动与参数 |
| NVENC / AMF / QSV | 桌面 NVIDIA / AMD / Intel 对应硬编接口名称 |
| MediaCodec | Android 媒体编解码接口，本应用当前提供 H.264/HEVC 编码选项 |
| 分辨率 | 图像宽高的像素数；不等同于码率或文件大小 |
| 帧率（fps） | 视频每秒帧数；与应用界面高刷新率不是同一设置 |
| 码率 | 每秒数据量；与输出体积有关，但不等于质量的唯一指标 |
| 中间文件 | 多步骤之间暂存的产物，会占用额外磁盘 |
| 多帧提取 | 一次输出多张帧图，可能以目录形式传递，不能直接作为单张图片处理 |

## 插件与协议

| 术语 | 定义与边界 |
| --- | --- |
| 宿主 / guest | 宿主是 FFmpeg++ 及其后端；guest 是受限运行时中的 WASM 模块 |
| SDK | 插件开发用头文件、Schema、示例与构建工具，不捆绑编译器或 FFmpeg |
| capability | 宿主实际公布的能力标识；与应用版本范围、用户文件/网络授权分别检查 |
| required / optional 产物 | 默认要求生成产物；仅声明 optional 的插件可显式报告无产物 |
| format_version / api_version | 插件包格式与 WASM ABI 版本，不等于应用版本或插件自身版本 |

精确字段见[插件 API](../plugins/api.md)，发布边界见[版本与迁移](versions.md)。

## AI 与平台

| 术语 | 本应用中的用法 |
| --- | --- |
| 提供商 | 一份模型服务连接与管理配置 |
| API Key | 模型服务凭据，不是 MCP 访问令牌 |
| 模型能力标记 | 指示客户端如何构造请求，不会增加服务端实际支持的能力 |
| 上下文窗口 | 一轮请求能携带的信息预算，包含提示、画布、历史等 |
| token | 模型计量文本及请求预算的单位，与汉字数不存在固定等价关系 |
| 询问模式 | 应用节点图等操作执行前需要确认；列入跳过询问列表的操作可能直接执行 |
| MCP | 外部兼容客户端访问本机工具/资源的协议入口，与内置聊天分开 |
| 回环地址 | 例如 127.0.0.1，指向发起连接的设备本机 |
| Bearer token | 非回环 MCP 连接可用的认证方式之一，需随请求发送令牌 |
| SAF / content URI | Android 文档访问机制返回的引用，不一定是 FFmpeg 能直接打开的文件路径 |
| 预加载/预热 | 启动时提前构建页面、枚举字体、解码壁纸等准备工作 |
| 流体云 / 超级岛 | 厂商特色进度通知，受 ROM、协议、接入及权限限制 |

相关功能说明见[快捷配置](../features/quick-config.md)、[配置库](../features/library.md)、[AI 助手](../features/ai.md)与[平台差异](../settings/platforms.md)。

### 实现核对入口

- [快捷串行链的类型约束](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/quick_config_pipeline.dart)
- [容器任务与合并路径](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart)
- [编码器分组](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/av_process_step_editor.dart)
- [MCP 与文件路径边界](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/directory_picker.dart)
