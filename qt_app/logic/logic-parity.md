# 连线与逻辑对齐清单（R2 续做）

任务 t3，attempt_id 651ae16b-4740-4843-bfa0-fb0e5024d2f3。仅维护 logic 域；本文件是实现交付和接线合同，不是整机独立验收通过。

## 功能核对来源

先读取原矩阵 L-01–04、G-01–03、B-01–04，以及 Flutter 的 graph_connection_policy.dart、models.dart:1489–1679、pipeline_editor_page.dart:3218–3382/6214–6397、logic_block_editor.dart 和 graph_executor.dart:1070–1144；规则以 docs/nodes/connections.md、logic.md 为准。创建循环默认值使用 countMode=count；Flutter 表单旧 fixed 与 count 都属于固定次数（仅 range 进入区间模式），Qt 保留旧 fixed 兼容且新选择写 count。

| 核对域 | 实现与证据 |
| --- | --- |
| L-01/02 端口与非法线 | 数据/控制隔离；拒绝缺端点、自连、未知类型/门/线、具名端口、重复、媒体不匹配、第二数据输入、门超量和数据/控制混合环。propose 失败无 Connection，reason 为中文；测试比较失败前后整图 JSON。未选媒体的通用节点拒绝数据连接。 |
| L-03 未定型源 | 目标恰为一种媒体时推定；非空类型集合不相交分支拒绝；文件绑定源沿用声明媒体。 |
| L-04 插件目录 | 默认空启用目录拒绝插件。仅调用方显式提供当前启用目录后，临时图以该声明替换显示快照来检验 IO/媒体/控制能力/邻接 deny；不会修改保存图。停用或缺目录拒绝，快照既不能绕过新限制也不能附加旧限制。 |
| G-01 13 门 | 全部创建、gate 字段往返与输入容量测试；六种二输入门全部 24 格真值，NOT 两格。 |
| G-02/03 设计值 | 悬空使能默认启用、多输入 OR、全 false 才禁用、未知不可靠禁用；普通状态为 1 设计值。时间/随机/文本探测永远 unknown；递归环/缺源 unknown。无系统时间、随机抽样或实时执行状态伪装。 |
| B-01 成员 | 四类型均可图级创建；空、端点/门、未知节点、缺节点、重复归属拒绝，失败不写图。低层 create 仅构造草稿，正式写图必须经过图级接口。 |
| B-02 默认与计数 | loop/selectiveLoop countMode=count/count=10，selective mode=all；group=1；condition extension/eq/mp4/skip。count 1/10000 接受，0/10001/超大无符号值拒绝。range from/to 0–10000、step 1–1000；3→10 step2 为4轮、末序号9，反向范围按 Flutter 为1轮，最多10000轮。 |
| B-03 编辑/折叠/移动/删除 | draft 支持名称、固定/区间、累积、失败策略、重试、手动成员、全部条件参数和折叠；确认校验、取消不改源、未知条件保留并显示错误。图级移动整体同偏移且保留边；删除仅移除框。hiddenNodeIds 为画布过滤折叠成员提供接口。 |
| B-04 参数语义 | selectedNodeIds 在 manual 有勾选时只返回所选；空手动与 random 均按 Flutter 当前等同全部。group 有效次数恒1。evaluateCondition 只收任务源路径/字节数：扩展名/文件名/大小/原路径/直接父目录；忽略大小写、目标 trim、数字失败 false、未知字段/比较返回无值和原因。属于设计预览，不构建媒体执行任务。 |

## 主窗口接线合同

- ConnectionPolicy::validate(graph, request, catalog={}) / propose(graph, request, newId, catalog={})。PluginCatalog 是 vector<EnabledPlugin>，每项为 {pluginId,nodeId,definition}；definition 必须来自当前启用主机目录，含 version、schema_version、IO、IsLogic、input_types、output_type、category、connection_rules，不得从保存 snapshot 构造。version 由主窗从 provider 的 entry.pluginVersion 拷入，schema_version 沿用真实 Node_info；精确匹配与拒绝原因见下方 R4f 合同。propose 成功后由命令快照追加其 connection，失败显示 result.reason。
- LogicGateEngine::evaluate 是三值**设计探测**。显示 1/0/? 时标明设计值；普通状态“1/成功（设计值）”。不要把此接口连接到任务进度。
- LogicBlockController::create 仅构造草稿；createInGraph(graph, block) 才正式加入。编辑使用 LogicBlockEditorDialog(source, childNodes, parent)，仅 exec()==Accepted 后以 draft() 调用 replaceInGraph；两接口均检查成员唯一归属和参数。旧 Dialog(source,parent) 仍兼容，成员标签回退 ID。
- 图级 moveInGraph(graph,id,dx,dy) 和 removeFromGraph(graph,id) 返回 {ok,reason}，失败无修改。所有写图操作应在 GraphCommandStack 的一次快照事务内完成，由主窗刷新正式模型、画布和属性。删除框保留节点/边。
- setCollapsed 修改块草稿；hiddenNodeIds 汇总折叠成员。画布命中、框选、全选需排除隐藏成员；主窗提供块入口、拖动端点重绘与撤销回写。此类整机行为留 R4/R5 验收。
- SourceFileMetadata 必须由主窗提供原任务源 inputPath 和真实 fileSize（读失败按0），不能传上游临时产物。条件预览不代表后端执行结果；最终步骤豁免、警告、产物与整条链执行保留既有执行路径边界，不在本域伪造执行器。

## 验证

独立构建目录 .qt-build/resume-logic；Qt 测试由 CTest 配置 QT_QPA_PLATFORM=offscreen。logic_policy 实际运行 policy、inferredSourceAndOr、gatePortsAndPlugins 三个函数（原两个函数未注册，现已纳入）；logic_gates 覆盖全部门与设计边界；logic_blocks 覆盖图级事务、四类默认往返、参数边界、条件和真实 Qt 控件操作。

最终复验命令：

~~~sh
cmake -S . -B .qt-build/resume-logic -G Ninja -DCMAKE_BUILD_TYPE=Debug -DFFMPEGPP_BUILD_BACKEND=OFF -DFFMPEGPP_ENABLE_PLUGINS=OFF
cmake --build .qt-build/resume-logic --target ffmpegpp_logic_tests --parallel 8
ctest --test-dir .qt-build/resume-logic --output-on-failure -R '^logic_'
~~~

源码最后修改后已构建退出0并全量3/3通过；交付前按以上三条再复验，以正式任务 commandsRun 记录末次结果。主窗未在本任务内修改或验收；server_cpp/plugin_sdk 无修改。

## R4f 插件版本授权合同（t16）

EnabledPlugin 的公开结构和 ConnectionPolicy 的函数签名、枚举保持不变。目录项仍为 {pluginId,nodeId,definition}；shell-integrator 已确认主窗将真实 entry.pluginVersion 拷入 definition.version，definition.schema_version 来自 provider 验证后的 Node_info。调用方须传当前启用目录；不得以图中 snapshot 或旧缓存生成目录。

相关插件端点必须满足以下条件：目录项 pluginId/nodeId 非空且与保存 _plugin.id/node 精确相等；保存 _plugin.version 与 definition.version 均为有效的语义版本字符串且逐字相等；_plugin.schema_version 与 definition.schema_version 均为正整数且数值相等。语义版本沿用宿主语法（最长256字节、三段数字、可选预发布/构建后缀、数字预发布标识不能有前导零）。不解析版本区间、不忽略构建后缀、不将浮点数或字符串转换为 schema 整数，也不默认补版本。

缺目录、停用、缺字段、畸形或不匹配均返回现有 ConnectionErrorCode::pluginUnavailable，propose 不产生 Connection。可直接展示 result.reason：

> 插件未在当前启用目录中，或插件版本/schema版本缺失、无效或不兼容，不能连接（显示快照不提供执行资格）

校验在深拷贝内用当前兼容目录声明覆盖 snapshot，IO/控制能力/邻接限制继续来自真实目录。保存图不被修改或迁移；snapshot 自称匹配不能补授权，snapshot 缺失也不妨碍真实目录与完整 envelope 精确匹配。无关不可用插件不会使普通有效连线无条件失败，保持端点检查语义。

新增 pluginCompatibility 数据回归已注册进 logic_policy：444行覆盖源/目标、data/control、version/schema分别不等、两侧缺失/畸形元信息、相同但无效值、伪造快照、停用目录、合法预发布/构建版本、无快照、无关插件和每次前后整图JSON相同。既有插件fixture已补齐真实版本/schema；原 gatePortsAndPlugins 继续验证当前目录 IO、媒体与上下游 deny。params 本身非对象由模型拒绝，畸形 _plugin 包络由本策略拒绝。

修复前同一二进制测试入口实跑四个选定数据行：精确匹配通过，version差、schema差、伪造快照三个拒绝预期失败（实际误授权），退出3。修复后专用目录 .qt-build/resume-logic-version 的配置、ffmpegpp_logic_tests 构建和 ctest -R '^logic_' 均退出0，3/3通过；logic_policy 449项通过（含444数据行、原三个函数和初始化/清理），gates与blocks各3项通过。主窗旧图版本/schema不匹配的整机回归由 shell-integrator 负责，本任务不作整机通过结论。
