import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../platform/app_platform.dart';
import '../../theme/app_control_size.dart';
import '../../theme/app_design_tokens.dart';
import '../app_dropdown.dart';
import '../app_slider.dart';

/// 步骤编辑器公共组件库（editor_kit）。
///
/// 抽取各 `*_step_editor.dart` 中逐字重复的脚手架代码：
/// - [ParamsStepEditor] + [StepEditorState]：`params`/`isZh` 字段、`p` 参数表、
///   `update`（原 `_update`）、`initDefaults`（原 initState 里的 putIfAbsent 排）
/// - [StepEditorScaffold]：标题 + 内容 + 底部信息框（[EditorInfoBox]）骨架
/// - [EditorDropdown]：统一样式的下拉（内部委托 AppDropdown，dense / 普通两种形态）
/// - [NumberRangeFields]：「最小值/最大值」双数字输入行
/// - [LabeledSlider]：「标签: 值」文本 + 滑杆行
/// - [editorDenseField]：统一的高密度 InputDecoration
///
/// 默认值键序与 onChanged 触发时机保持不变；共享布局统一标题与帮助层级。

/// Compact density produces 40px mobile chip targets. Comfortable density
/// retains a 44px target while preserving the existing dense desktop forms.
VisualDensity get editorControlDensity => isMobilePlatform
    ? VisualDensity.comfortable
    : VisualDensity.compact;

/// 带参数表的步骤编辑器 widget 基类。
///
/// 各编辑器 widget 改为继承本类并转发构造参数：
/// `const XxxStepEditor({super.key, required super.params, required super.onChanged, super.isZh});`
/// 外部调用点（pipeline_editor_page.dart 等）使用命名参数，签名保持不变。
abstract class ParamsStepEditor extends StatefulWidget {
  final Map<String, dynamic> params;
  final VoidCallback onChanged;
  final bool isZh;

  const ParamsStepEditor({
    super.key,
    required this.params,
    required this.onChanged,
    this.isZh = true,
  });
}

/// 步骤编辑器 State 公共 mixin。
///
/// 用法：`class _XxxState extends State<Xxx> with StepEditorState<Xxx> { ... }`
mixin StepEditorState<W extends ParamsStepEditor> on State<W> {
  /// 参数表（等价原各编辑器逐字重复的 `Map<String, dynamic> get p => widget.params;`）
  Map<String, dynamic> get p => widget.params;

  /// 中英文开关（等价原 build 里逐文件重复的 `final zh = widget.isZh;`）
  bool get zh => widget.isZh;

  /// initState 中批量写入默认值（putIfAbsent 语义）。
  ///
  /// 等价原 initState 里的一排 `p.putIfAbsent(key, () => value);`，
  /// Map 字面量按插入序遍历，与原逐条 putIfAbsent 的键序一致。
  /// 依赖 widget 字段的默认值（如 `() => widget.videoDuration`）请保持原写法，不要塞进这里。
  void initDefaults(Map<String, dynamic> defaults) {
    defaults.forEach((key, value) => p.putIfAbsent(key, () => value));
  }

  /// 页面级提交（[ParamsStepEditor.onChanged]）的节流窗口。
  ///
  /// 拖动滑块时每个 tick 都会 [update]，而页面级 onChanged 会 setState
  /// 整页（画布 + 全部节点）并同步外置面板 —— 逐帧重建会掉帧、滑条
  /// 「不随拖动自然跟随」。首个 tick 立即提交（离散编辑保持即时），
  /// 窗口内的 tick 只标脏，窗口到期补一次收最终值。
  /// 编辑器自身的 setState 不受影响（参数标签仍逐帧跟值）。
  Timer? _pageCommitTimer;
  bool _pageCommitDirty = false;
  static const Duration _pageCommitThrottle = Duration(milliseconds: 80);

  /// 更新参数并通知外部（等价原逐字重复的：
  /// `void _update(String key, dynamic value) { setState(() => p[key] = value); widget.onChanged(); }`）
  void update(String key, dynamic value) {
    setState(() => p[key] = value);
    _schedulePageCommit();
  }

  @override
  void dispose() {
    _pageCommitTimer?.cancel();
    _pageCommitTimer = null;
    super.dispose();
  }

  void _schedulePageCommit() {
    if (_pageCommitTimer != null) {
      _pageCommitDirty = true;
      return;
    }
    widget.onChanged();
    _pageCommitTimer = Timer(_pageCommitThrottle, () {
      _pageCommitTimer = null;
      if (!_pageCommitDirty || !mounted) return;
      _pageCommitDirty = false;
      widget.onChanged();
    });
  }
}

/// 步骤编辑器统一骨架：外边距 16 + 标题 + 内容 + 底部信息框。
///
/// - [title]：顶部语义标题，沿用主题 titleMedium，可省略。
/// - [description]：可选的简短用途说明，放在参数前。
/// - [infoText]：底部说明文字，非空时在内容后追加 16px 间距 + [EditorInfoBox]
/// - [scrollable]：true 时整体包 SingleChildScrollView（extract_audio / subtitle 等长表单）
class StepEditorScaffold extends StatelessWidget {
  const StepEditorScaffold({
    super.key,
    this.title,
    this.description,
    required this.children,
    this.infoText,
    this.scrollable = false,
  });

  final String? title;
  final String? description;
  final List<Widget> children;
  final String? infoText;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Semantics(
            header: true,
            child: Text(
              title!,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (description != null) ...[
          Text(
            description!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
        ],
        ...children,
        if (infoText != null) ...[
          const SizedBox(height: 16),
          EditorInfoBox(infoText!),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: scrollable
          ? SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: column,
            )
          : column,
    );
  }
}

/// 底部说明信息框（原 19 个编辑器逐字重复的整段 Container widget 树）。
///
/// 使用主题次要文字色与 bodySmall，提高帮助文字可读性。
/// [color]/[background]/[borderColor] 供特殊变体使用（如 logic_block 的红色警示框）。
class EditorInfoBox extends StatelessWidget {
  const EditorInfoBox(
    this.text, {
    super.key,
    this.color,
    this.background,
    this.borderColor,
  });

  final String text;
  final Color? color;
  final Color? background;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = color ?? cs.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background ?? AppDesignTokens.input(cs.brightness),
        borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
        border: borderColor != null || MediaQuery.highContrastOf(context)
            ? Border.all(color: borderColor ?? cs.onSurface)
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: fg, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// 统一的字符串下拉选择框。
///
/// [items] 为 `(参数值, 显示文本)` 列表；[onChanged] 收到的值已做 null 保护。
///
/// 外观统一委托给 [AppDropdown]：触发钮为胶囊按钮、浮层为圆角 14 + 200ms
/// 缩放展开，与工具栏 / 设置页的下拉完全同一套视觉，不再使用系统
/// DropdownButtonFormField 的直角菜单与瞬时弹出。
/// - [dense] = true（默认）：高度 36（属性面板的紧凑行）
/// - [dense] = false：高度 44（常规表单）
/// [labelColor] 供个别带自定义标签颜色的变体。
class EditorDropdown extends StatelessWidget {
  const EditorDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    this.onChanged,
    this.dense = true,
    this.labelColor,
  });

  final String label;
  final String value;
  final List<(String, String)> items;
  final ValueChanged<String>? onChanged;
  final bool dense;
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    return AppDropdown<String>(
      label: label,
      value: value,
      height: dense ? 36 : 44,
      labelColor: labelColor,
      items: [for (final (v, text) in items) AppDropdownItem<String>(v, text)],
      onChanged: onChanged,
    );
  }
}

/// 「最小值/最大值」双数字输入行（原 12 个编辑器逐字重复的模式）。
///
/// 每个字段均为：isDense + 圆角 8 边框 + contentPadding h12 v10 的
/// TextFormField，keyboardType number；[integer] 为 true 时按 int.tryParse
/// 解析（写入 int），否则按 double.tryParse（写入 double），解析失败不触发回调，
/// 与原 `onChanged: (v) { final d = ...tryParse(v); if (d != null) _update(...); }` 一致。
/// [minText]/[maxText] 为 initialValue 字符串，由调用方按原格式拼接。
class NumberRangeFields extends StatelessWidget {
  const NumberRangeFields({
    super.key,
    required this.minLabel,
    required this.maxLabel,
    required this.minText,
    required this.maxText,
    required this.onMinChanged,
    required this.onMaxChanged,
    this.integer = false,
  });

  final String minLabel;
  final String maxLabel;
  final String minText;
  final String maxText;
  final ValueChanged<num> onMinChanged;
  final ValueChanged<num> onMaxChanged;
  final bool integer;

  @override
  Widget build(BuildContext context) {
    Widget field(String label, String text, ValueChanged<num> onChanged) =>
        TextFormField(
          initialValue: text,
          decoration: editorDenseField(label),
          keyboardType: TextInputType.numberWithOptions(
            decimal: !integer,
            signed: true,
          ),
          textInputAction: TextInputAction.next,
          onChanged: (raw) {
            final value = integer ? int.tryParse(raw) : double.tryParse(raw);
            if (value != null && value.isFinite) onChanged(value);
          },
        );
    final first = field(minLabel, minText, onMinChanged);
    final second = field(maxLabel, maxText, onMaxChanged);
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(14) > 18;
        final stacked = constraints.maxWidth < 360 || largeText;
        final fieldWidth = stacked
            ? constraints.maxWidth
            : (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(width: fieldWidth, child: first),
            SizedBox(width: fieldWidth, child: second),
          ],
        );
      },
    );
  }
}

/// A value label and native slider that adapt to text size and available width.
/// [adaptive] additionally stacks at compact widths; long labels always reflow.
class LabeledSlider extends StatelessWidget {
  const LabeledSlider({
    super.key,
    required this.text,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.sliderLabel,
    this.fontSize = 13,
    this.adaptive = false,
  });

  final String text;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final int? divisions;
  final String? sliderLabel;
  final double fontSize;
  final bool adaptive;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: fontSize,
      color: Theme.of(context).colorScheme.onSurface,
    );
    final label = ExcludeSemantics(child: Text(text, style: style));
    final slider = Semantics(
      label: text,
      child: AppSlider(
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        label: sliderLabel,
        onChanged: onChanged,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final labelWidth = painter.width;
        final stacked =
            (adaptive && constraints.maxWidth < 360) ||
            labelWidth > constraints.maxWidth * 0.5 ||
            labelWidth + 132 > constraints.maxWidth;
        painter.dispose();
        // Stable ancestry keeps an in-flight slider edit during resize.
        return Wrap(
          spacing: stacked ? 0 : 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: stacked ? constraints.maxWidth : labelWidth,
              child: label,
            ),
            SizedBox(
              width: stacked
                  ? constraints.maxWidth
                  : constraints.maxWidth - labelWidth - 12,
              child: slider,
            ),
          ],
        );
      },
    );
  }
}

/// Shared editor geometry; height grows naturally with text and validation.
InputDecoration editorDenseField(
  String label, {
  String? hint,
  String? suffixText,
}) => InputDecoration(
  labelText: label,
  isDense: true,
  hintText: hint,
  suffixText: suffixText,
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
  ),
  constraints: const BoxConstraints(
    minHeight: AppDesignTokens.minimumTouchTarget,
  ),
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  visualDensity: AppControlSize.fieldDensity,
);
