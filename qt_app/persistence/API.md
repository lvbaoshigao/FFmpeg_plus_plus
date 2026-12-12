# 持久化服务接线合同（R3）

任务 t4，attempt_id：9dd83f83-72e7-4947-9cb6-59203f2e0128。本目录复用已有服务，只补齐文档校验、导入决策和草稿隔离；产品界面验收由 R4/R5/R6 完成。

## 保存与打开

- validateDocument(graph) 只校验文档完整性：各类 ID、引用、有限数值、JSON 值/深度，以及选择性循环成员引用。空图、未连完图、未知节点/线型和缺失插件允许保存；不做端口、媒体、环路或执行可用性判断。
- loadJson(path) 返回独立 Document，不改当前图；失败返回空并设置 lastError()。必须保留返回对象的 extraFields，修改其 graph/description 后用 saveDocument 保存，才能保留文档封装层的未知字段。只保存裸 graph 的 saveJson 不负责调用方丢弃的封装层元数据。
- 保存采用 QSaveFile 原子替换，验证/编码/I/O 失败返回 false；失败及空路径取消均不改变当前图、已存在文件或草稿。未来版本、显式只读或图内 _fppx3_read_only 标记不能保存/导出覆盖。JSON 读写上限 16 MiB；参数、图/节点/边/块扩展和精确字符串形式的 128 位 type_id 均保留。
- 显式保存不隐式清理草稿。UI 在保存开始时冻结独立 Document 和当前编辑代次；成功后仅在当前图/代次仍相同时更新正式态并 clearAutosave()。失败或保存期间新编辑必须留在页面。脏态、关闭/返回确认、最近文件及错误展示由主窗维护。

## FPPX 导入与导出

- exportFppx(path, options) 默认 formatVersion=3；action 为原后端 fppx2_export，传 format_version=3。AES 算法 1/2 分别为 AES-128/AES-256；加密、格式及文件写入完全由既有 C ABI 完成。版本 1 的兼容导出调用 fppx_legacy_export，保留后端的旧格式约束，不保证任意新版文档可降级。UI 的常规导出固定新版。
- 文件选择器取消时可直接返回；空路径也返回 success=false/cancelled=true，不向后端提交。不以 options 对象构造成功推断导出成功。
- importFppx 仅接收 .fppx（扩展名大小写不敏感），调用路由 fppx_import 以支持旧格式/V2/V3。它返回报告，不替换当前图；保留 data、警告、版本及只读信息供预览。
- 无回调时不会弹模态框。UI 可在 needPassword/retryPassword 时保留自己的口令对话框，显示 errors/error，再带 password 对同一路径重试。错误口令不改变图。也可提供 passwordRetryPrompt(lastError)->optional<string>，每次失败后回调；nullopt/空字符串取消。旧 passwordPrompt()->string 仍兼容，空字符串取消。口令不写入文档/草稿/日志。
- 未知节点需要 forcePrompt 明确同意后重试 force=true；V3 后端直接保留原始图，服务补充扫描未知节点，保证仍有相同确认门。拒绝返回 cancelled 或不可 apply 报告；原始类型 ID、参数和扩展可往返，执行层继续拒绝未知节点。
- 旧格式返回 legacyConversionRequired=true，先展示独立只读图及说明；legacyPrompt(const PipelineGraph&, const string&)->bool 同意后 legacyConfirmed=true。没有回调时留在预览，UI 也可在明确确认后对本地报告置 legacyConfirmed=true。源文件不改写。
- canApply() 同时要求解析成功、有 graph、mode==1、非只读、非取消、不待口令、未知类型已 force、旧格式已确认。mode==2 为快捷模式，提示从配置库导入。未来版本或不支持可选扩展保留只读报告，不允许进入可覆盖编辑流程。
- UI 必须用 canApply 判断，不能只判断 success。确认后通过 commands.edit 将 graph **整体替换**，在统一历史中建立一次撤销；同时同步 description/正式文档元数据。服务 applyImport/undoImport 提供独立图和说明快照，不能代替主窗统一 Ctrl+Z。

服务的后端请求同步等待最多 30 秒；与 QTimer 相关的服务对象应留在其创建线程。主窗需在独立工作对象/线程上执行可能较慢的 FPPX 请求并通过 queued 回调回到 UI；不要从工作线程触碰主窗 PersistenceService 的定时器或当前图。采用冻结图的临时服务执行请求，完成后检查 UI 编辑代次再由 UI 线程 apply。对话框应由 UI 驱动逐次 importFppx 调用，从而保持同一个口令框显示错误并重试。

## 自动草稿

1. 创建图之前配置稳定对象身份：文档用 setAutosaveIdentity("document", stableDocumentId)，无源模板必须生成并保留 documentId；文件用 setAutosaveIdentity("file", fileIdentity(sourcePath, fallbackStableId))，有路径时不依赖本次导入 UUID；容器用 setAutosaveIdentity("container", containerIdentity(name, orderedSourceKeys))，每个 sourceKey 使用 fileIdentity，顺序属于身份。第三个 directory 参数隔离测试/配置目录；默认使用 AppDataLocation/pipeline_autosave。标识以结构化 JSON 编码后用 Qt SHA-256 生成安全文件名，此哈希仅用于文件名，与 FPPX 加密无关。
2. 同一实例切换身份会先写入旧对象 pending 草稿；失败返回 false 并保留旧路径和当前图，调用方必须停止切换。在更换 graph 前检查返回值。未配置身份的匿名实例使用互不共享的随机文件名；重开恢复必须由调用方提供稳定身份。
3. 每次实际编辑调用 setCurrentGraph/setDescription，或 markDirty。使用单次精确定时器 1200ms，连续修改重新计时。setAutosaveEnabled(false) 停止后续定时写入并保留已有草稿；显式 saveAutosaveNow 仍可用。
4. setAutosavePath 保留为原有显式路径/测试适配，变更时停止旧 timer；它不替调用方管理文档身份或自动刷新旧对象。生产上下文切换优先用 setAutosaveIdentity。
5. hasAutosave 后用 recoverAutosave(confirmation) 或 restoreAutosave；只有解析及结构校验均通过、身份匹配且非只读才替换图。损坏/非法/外来草稿不改图，保留文件及 lastError 供提示。恢复会停计时器，不提交正式图。
6. cancelAutosave 只停计时器；普通关闭/析构保留已落盘草稿。明确放弃或成功且期间无新编辑的保存才 clearAutosave；只删除本对象文件。恢复提示选择“不恢复”不等同于明确放弃，recoverAutosave(false) 不删除。关闭前若要保留尚未到 1.2s 的编辑，UI 显式调用 saveAutosaveNow 并检查结果。

## 验证边界

自动回归入口为 `persistence_core`，测试源码见 [persistence_tests.cpp](persistence_tests.cpp)。配置原生后端后，真实 C ABI 用例覆盖 V3 明文、AES-128/256 正确/错误口令、重复输入/取消、旧格式输出/解析与转换确认、未知 128 位 ID 和图/边/块扩展往返。FakeBackend 覆盖 V2、未来版本、可选扩展只读和快捷模式结果策略；未来容器/未知可选模块的二进制解析不是本服务测试重新实现的能力。真实后端原样编译，server_cpp/plugin_sdk 无改动。此处不声称主窗口 UX 已接通或整机独立验收通过。
