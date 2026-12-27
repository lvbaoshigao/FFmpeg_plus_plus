# 属性面板真实上下文接口

主窗绑定顺序：`setGraph(graph)` → `setSourcePath(path)` → `setSourceMediaMetadata(metadata)` / `setContainerNumbers(numbers)` → `setSelectedNodeIds(ids)`。使用现有 `property_panel.h` 即可；`SourceMediaMetadata` 在其包含的 `node_form_schema.h` 中定义。

```cpp
ffmpegpp::widgets::SourceMediaMetadata metadata;
metadata.durationSeconds = measuredDuration; // optional<double>，秒
metadata.width = measuredWidth;             // optional<int>，像素
metadata.height = measuredHeight;           // optional<int>，像素
// optional<qint64> frameCount：只接受真实精确帧数，不能用 fps × duration 猜测。
panel->setSourceMediaMetadata(metadata);
panel->setContainerNumbers(QList<qint64>{2, 7, 42}); // 实际完整编号集合
```

所有元数据成员默认 `std::nullopt`。非法元数据（非有限/负时长、负帧数、非正尺寸）归为未知；已知零时长/零帧数与未知不同。`clearSourceMediaMetadata()` 清全部媒体范围；也可重新提交只含部分已知成员的结构。`setContainerNumbers({})` 是已知空集合，`clearContainerContext()` 是未知完整集合。容器编号来自当前真实 records，允许非连续编号，不从文件名或文件数量构造集合；重复上下文编号会明确提示无法校验。

修改这些上下文立即重验当前控件，不发出 `parametersAboutToChange` / `parametersChanged`，不改任何图参数。缺省结束时间和裁剪宽高在已知上下文下显示真实时长/尺寸；它们仍遵循既有 schema 的显示默认值合同，选择节点或刷新元数据不插入参数、不覆盖显式值。路径变更清媒体元数据，图指针变更清媒体元数据、路径及容器编号。原图同一指针上替换文档时，主窗必须显式 clear 或重新绑定全部上下文；异步 probe 回调须由主窗按当前文档/路径身份丢弃过期结果。

字段与错误合同：

- `concatMedia` / `imageToVideo` 的 `order_mode=index` 不要求手填；`manual` 使用原有 `manual_order` 英文逗号整数编号字符串，原文即时回写，不改成数组。提示空输入、语法/整数溢出、重复、无效编号、缺失编号，列出具体编号。只有已知完整集合时才能确认集合相等；未知时显示校验限制，不显示“编号有效”。
- `clip` 和 `extractAudio(clip)` 的 `start_time`、`end_time`，以及 `frame(single)` 的 `time`、`frame(range)` 的 `range_start` 和 `range_end` 使用非负秒数。结束必须晚于开始，已知源时长时允许等于时长，不能超出。没有假定 86400 秒上限。
- 提取音频时，旧 Qt 文档的 `range` 与主线的 `clip` 都表示截取片段。起止时间也能读取 `mm:ss` 或 `hh:mm:ss.sss`，支持点号和逗号小数。查看或入队保留原图，编辑时间后使用 `clip` 和数字秒。完整音轨模式 `full` 忽略隐藏的起止时间。
- `imageCrop` / `videoCrop` / `mediaCrop` 保留 `crop_x/y/w/h` 像素整数；坐标非负、宽高正，分别按已知宽高检查 `x+w` / `y+h`。`videoCrop.frame_number` 从 0 开始且小于已知精确 frameCount；未知不使用假定帧数。原 `regions` JSON 数组继续使用每项 `x/y/w/h`，校验形状、有限正尺寸和已知轴边界，不重算或转换后端参数。
- 错误在 `error_<field>` 和控件 tooltip 即时显示，多选时保留所有节点错误并带节点 id。`context_validation_hint` 说明未知时长/帧数/尺寸/容器集合的限制。普通 index 模式不显示手动顺序限制。

非法输入继续遵循现有 Qt 实时回写合同：保留输入并显示错误，不静默钳制/修复或弹出 Apply/确认页面。原 Flutter 手动顺序同样保存原文再报错；Flutter 时间输入会 clamp，本移植继续已有数字秒字段及可见错误策略，以免静默重写用户参数。未知/插件只读、通用清参数、多选混合显示继续由原面板处理。这是编辑校验，不能替代后端执行校验，也不推断上游处理后范围。

回归入口：`properties_tests` / CTest `properties_panel`。真实 QLineEdit/QComboBox 和键盘输入覆盖完整非连续集合、非法文本、更新/清空重验、时间/帧号/裁剪边界、JSON 区域、混合多选、路径/图切换隔离以及不改图信号；原目录覆盖/实时写回/通用切换/unknown/插件只读/输出预览测试保留。
