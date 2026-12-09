import 'dart:math' as math;

// Esc 收起溢出操作（桌面端键盘可达）；只取需要的两个名字，避免整包 services 泄漏到本文件。
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassBackdropGroup;
import 'package:material_ui/material_ui.dart';

import '../theme/app_control_style.dart';
import '../theme/mobile_ui.dart';
import 'app_icon.dart';
import 'mobile_glass_pill.dart';
import 'option_menu_bar.dart' show ScaleMenuButton;

/// 移动端顶栏组件集：药丸布局层 [MobilePillBarLayout] + 二级页顶栏
/// [MobileSubPageTopBar]（主 Tab 页用的 `MobilePillTopBar` 在 mobile_ui.dart）。
///
/// 原 `MobileTopBar`（全宽背景模糊 + 标题 + 操作）已于 2026-09-18 删除：
/// 它只是 [GlassTopBar] 的移动端分支，而全部 `GlassTopBar` 调用点都先按
/// `isMobilePlatform` 分流，该分支永远不可达（死代码）；且它用的是裸
/// `scheme.primary` / `surfaceContainerHigh`，与全局 harmonizedAccent /
/// neutralGray 约定不一致，留着只会误导后来者照抄。

/// 药丸顶栏里各药丸之间的横向间距（标题药丸 ↔ 操作药丸、返回钮 ↔ 标题药丸）。
const double _pillBarGap = MobileUi.pillGap;

/// 溢出展开 / 收起动画时长：落在「180~220ms」区间，与仓库其它顶栏过渡同拍。
const Duration _overflowDuration = Duration(milliseconds: 200);

/// 标题药丸在「是否溢出」判定里的保底可读宽度 = 44 × 2 = 88（约 4 个中文字符）。
/// 低于它标题就只剩省略号，此时宁可把操作收进「…」也不挤掉标题。
const double _titlePillMinWidth = MobileUi.pillHeight * 2;

/// 右半「行内直排操作」的最大数量：超过它就把操作全部收进「…」。
///
/// 用户规则（优先于宽度判定，条数上限见 [MobilePillBarLayout.inlineActionLimit]）：
/// * 不超过上限 → 左标题 / 右操作，左右排布，直接平铺；
/// * 超过上限 → 左半只保留一个药丸（存在返回按钮时优先保留返回按钮），
///   右半只保留一颗「…」，其余操作收进浮层；点「…」后左半滑出隐藏、
///   全部操作自右向左滑入，图标 … 变 →，再点收起。
///
/// 宽度判定依然保留（作为兜底）：极窄屏 / 超长标题时即使条数没超，
/// 也会收进「…」，避免标题被挤成一个省略号。（`collapseActions = false` 时
/// 这两条规则都不生效，见该字段说明。）
const int _maxInlineActions = 2;

/// 顶栏操作分组分隔符 —— 放进 `actions` 列表里，把前后的操作拆成两颗
/// 独立药丸（HIG「将执行类似操作或影响界面相同部分的项目编组」）。
///
/// 例：`[撤销, 重做, MobileActionGroupBreak(), 画笔, 更多]` → 「↶ ↷」「✎ …」
/// 两颗药丸。只含一个图标的组自动成为 44×44 正圆。
/// 分隔符本身不渲染、不计入操作条数；连续 / 首尾的分隔符与空组会被忽略，
/// 所以条件项（`if (...) action`）全部隐藏时不会留下空药丸。
class MobileActionGroupBreak extends StatelessWidget {
  const MobileActionGroupBreak({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 按 [MobileActionGroupBreak] 把操作切成若干组（丢弃空组）。
List<List<Widget>> mobileActionGroups(List<Widget> actions) {
  final groups = <List<Widget>>[<Widget>[]];
  for (final action in actions) {
    if (action is MobileActionGroupBreak) {
      if (groups.last.isNotEmpty) groups.add(<Widget>[]);
    } else {
      groups.last.add(action);
    }
  }
  if (groups.last.isEmpty) groups.removeLast();
  return groups;
}

/// 透过纯语义 / key 包装找到真正的操作控件（项目页给每个按钮包了 Semantics）。
Widget _unwrapAction(Widget action) {
  var current = action;
  while (true) {
    if (current is Semantics && current.child != null) {
      current = current.child!;
    } else if (current is Tooltip && current.child != null) {
      current = current.child!;
    } else if (current is KeyedSubtree) {
      current = current.child;
    } else {
      return current;
    }
  }
}

/// 估算单个操作控件的自然宽度，供溢出判定使用。
///
/// 为什么是「估算」而不是真测量：顶栏必须在自己的 build 阶段就决定
/// 「全部显示还是收进 …」，此时子控件尚未布局，拿不到真实尺寸；
/// 而顶栏里能出现的操作只有两类，宽度都能从它们的声明参数精确推出：
/// * [MobileGlassPillAction]：固定 [MobileGlassPillAction.size]（34）+ 水平内边距；
/// * [PopupMenuButton]：各调用点都按 34×34 声明（padding: zero + 19px 图标）；
/// 其它未知控件按 [MobileUi.pillHeight]（44，一行里最宽的常规药丸）保守估算 ——
/// 估大只会让「…」更早出现，绝不会横向溢出（RenderFlex overflow）。
double _estimateActionWidth(Widget widget) {
  final action = _unwrapAction(widget);
  if (action is MobileGlassPillAction) {
    // 默认水平内边距移动端 1 / 桌面端 2，这里统一按 2 计，误差 ≤ 2px/项。
    return math.max(
      action.minTarget,
      action.size + (action.padding?.horizontal ?? 2),
    );
  }
  if (action is PopupMenuButton) return MobileUi.pillHeight;
  return MobileUi.pillHeight;
}

/// ═══════════════════════════════════════════════════════════════════════════
/// 药丸顶栏的「左半 / 右半 + 操作溢出收纳」布局 ——
/// [MobileSubPageTopBar] 与 [MobilePillTopBar] 共用的实现，页面不直接使用。
///
/// 硬规则（用户要求的「严格左右原则」）：
/// * 左半只放返回 / 标题文字，右半只放操作 / 设置项，两者永不互换、永不混排；
/// * 操作放不下时右半只保留一颗「…」触发药丸，其余操作全部隐藏；
/// * 点「…」展开：全部操作自右向左滑入，同时左半（返回 + 标题）向左滑出并淡出，
///   触发药丸图标 … 变 →；再点它 / 点空白处 / Esc 均收回原状。
///
/// 为什么不再用 FittedBox 压扁：旧实现让整排按钮等比缩小，动作一多图标就挤成
/// 小点、长标题还会被顶掉 ——「显示得下」并不等于「看得清、点得着」。
///
/// 溢出判定基于 [LayoutBuilder] 给出的**真实可用宽度**，不写死条数阈值：
///   需要宽度 = 左半保底宽度 + 间距 + (各操作估算宽度之和 + 操作药丸左右内边距)
/// ═══════════════════════════════════════════════════════════════════════════
class MobilePillBarLayout extends StatefulWidget {
  /// 左半：返回圆钮（主 Tab 页没有返回，传 null）
  final Widget? leading;

  /// 左半：已完成药丸包装的标题（本组件负责放进 Expanded 并左对齐）
  final Widget titlePill;

  /// 右半：全部操作；放不下时收进「…」
  final List<Widget> actions;

  /// 外部原因强制收起（如主 Tab 页进入搜索态，右侧不允许停留展开态）
  final bool forceCollapsed;

  /// 是否允许把放不下的操作收进「…」。
  ///
  /// 默认 true（条数 > [inlineActionLimit] 一律收起）。**主界面**（各 Tab 主页）
  /// 传 false：操作全部 inline 挤在同一颗药丸里，不再出现「…」—— 用户反馈
  /// 「主界面不要搞...了(右上角药丸样式不用折叠，因为项挤在一个药丸里比较合适)」。
  final bool collapseActions;

  /// 允许直接平铺的操作条数上限（超过就收进「…」）。
  ///
  /// * 主界面（左半无返回键）：取默认值 [_maxInlineActions] = 2；
  /// * 二级页（左半有返回键）：传 1 —— 用户规则「如果有两个就遵循一个放左上一个
  ///   放右上；如大于两个选项就返回键放左上，其他选项折叠起来成...放在右上角」，
  ///   即**返回键本身算一个药丸**，总数 > 2 才折叠。
  final int inlineActionLimit;

  const MobilePillBarLayout({
    super.key,
    this.leading,
    required this.titlePill,
    this.actions = const [],
    this.forceCollapsed = false,
    this.collapseActions = true,
    this.inlineActionLimit = _maxInlineActions,
  });

  @override
  State<MobilePillBarLayout> createState() => _MobilePillBarLayoutState();
}

class _MobilePillBarLayoutState extends State<MobilePillBarLayout>
    with SingleTickerProviderStateMixin {
  /// 右半操作是否已展开（只在「确实放不下」的状态下才可能为 true）
  bool _expanded = false;
  bool _reduceMotion = false;

  /// 0 = 左半可见、操作收在「…」里；1 = 左半已隐藏、全部操作已滑入。
  ///
  /// ⚠️ 不能写成 `late final AnimationController _controller = AnimationController(...)`
  /// —— late 字段是惰性初始化：若 widget 在首次使用动画前就被卸载，
  /// [dispose] 里的访问会在 unmount 阶段触发初始化（`createTicker` → 查询
  /// TickerMode 祖先），抛 "Looking up a deactivated widget's ancestor is unsafe"
  /// （widget 测试整包运行时必现，release 则泄漏一个未挂接的 ticker）。
  AnimationController? _controllerInstance;

  AnimationController get _controller =>
      _controllerInstance ??= AnimationController(
        vsync: this,
        duration: _overflowDuration,
        reverseDuration: _overflowDuration,
      );

  /// 用 drive(CurveTween) 而不是 CurvedAnimation：不需要额外释放，且正反两个
  /// 方向都走同一条 easeOutCubic。
  Animation<double>? _progressInstance;

  Animation<double> get _progress => _progressInstance ??= _controller.drive(
    CurveTween(curve: Curves.easeOutCubic),
  );

  /// Esc 只有在拥有键盘焦点时才会派发到 [Focus.onKeyEvent]，展开时把焦点收过来。
  final FocusNode _focusNode = FocusNode(debugLabel: 'MobilePillBarLayout');

  /// 展开前的主焦点：收起时还回去，避免抢走 App 级快捷键 Focus
  /// （app.dart 的 Focus(autofocus: true, onKeyEvent: _handleGlobalKey)）导致全局快捷键失效。
  FocusNode? _previousFocus;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _controllerInstance?.value = _expanded ? 1 : 0;
  }

  @override
  void didUpdateWidget(covariant MobilePillBarLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部强制收起（搜索态）或操作数量变化：回到收起态。
    // 此处正处在 rebuild 中，改字段即可，不需要（也不应该）再 setState。
    if (_expanded &&
        (widget.forceCollapsed ||
            mobileActionGroups(oldWidget.actions).length != _groups.length ||
            _countOf(oldWidget.actions) != _actionCount)) {
      _collapse(fromUpdate: true);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    // 只释放已创建的实例：未创建过就直接跳过（切勿触发惰性初始化，见上方注释）。
    _controllerInstance?.dispose();
    super.dispose();
  }

  void _expand() {
    if (_expanded) return;
    setState(() => _expanded = true);
    _previousFocus = FocusManager.instance.primaryFocus;
    _focusNode.requestFocus();
    if (_reduceMotion) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  /// 收起。[fromUpdate] = true 表示在 didUpdateWidget 内调用（重建已在进行）。
  void _collapse({bool fromUpdate = false}) {
    if (!_expanded) return;
    if (fromUpdate) {
      _expanded = false;
    } else {
      setState(() => _expanded = false);
    }
    if (_reduceMotion) {
      _controller.value = 0;
    } else {
      _controller.reverse();
    }
    final previous = _previousFocus;
    _previousFocus = null;
    if (previous != null && previous.canRequestFocus) {
      previous.requestFocus();
    } else if (_focusNode.hasFocus) {
      _focusNode.unfocus();
    }
  }

  void _toggle() => _expanded ? _collapse() : _expand();

  /// Esc 收起。必须返回 handled，否则按键继续冒泡到 App 级快捷键 / 页面关闭。
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _collapse();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 左半：返回圆钮（可选）+ 标题药丸；标题药丸占满剩余宽度并左对齐。
  Widget _leadingHalf() => Row(
    children: [
      if (widget.leading != null) ...[
        widget.leading!,
        const SizedBox(width: _pillBarGap),
      ],
      Expanded(
        child: Align(alignment: Alignment.centerLeft, child: widget.titlePill),
      ),
    ],
  );

  /// 分组后的操作（见 [MobileActionGroupBreak]）。
  List<List<Widget>> get _groups => mobileActionGroups(widget.actions);

  static int _countOf(List<Widget> actions) =>
      actions.where((a) => a is! MobileActionGroupBreak).length;

  /// 真实操作条数（不含分隔符）—— 折叠规则按它计数。
  int get _actionCount => _countOf(widget.actions);

  static bool _isCircular(List<Widget> group) {
    if (group.length != 1) return false;
    final action = _unwrapAction(group.single);
    return action is MobileGlassPillAction ||
        action is PopupMenuButton ||
        action is ScaleMenuButton ||
        action is IconButton;
  }

  /// 一组操作的估算宽度：正圆组固定 44，其余 = 内边距 + 各操作宽度。
  static double _groupWidth(List<Widget> group) => _isCircular(group)
      ? MobileUi.pillHeight
      : MobileUi.actionsPillPadH * 2 +
            group.fold<double>(0, (sum, a) => sum + _estimateActionWidth(a));

  /// 单个操作组 → 一颗药丸。单图标保持 44 × 44 正圆；多操作为横向胶囊。
  /// [scrollable] 只在「只有一组」时为 true：多组时由外层统一横向滚动，
  /// 避免嵌套两层同向滚动。
  Widget _groupPill(List<Widget> actions, {bool scrollable = true}) {
    final circular = _isCircular(actions);
    final height = circular
        ? MobileUi.pillHeight
        : MobileUi.pillHeightOf(context);
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final action in actions)
          ConstrainedBox(
            // A Row gives non-flex children unbounded width. Keep a single
            // circular action inside its 44pt host, including its own padding.
            constraints: circular
                ? const BoxConstraints.tightFor(
                    width: MobileUi.pillHeight,
                    height: MobileUi.pillHeight,
                  )
                : const BoxConstraints(
                    minWidth: MobileUi.pillHeight,
                    minHeight: MobileUi.pillHeight,
                  ),
            child: action,
          ),
      ],
    );
    return SizedBox(
      width: circular ? MobileUi.pillHeight : null,
      height: height,
      child: MobileGlassPill(
        radius: height / 2,
        height: height,
        padding: circular
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: MobileUi.actionsPillPadH),
        child: scrollable
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                primary: false,
                child: row,
              )
            : row,
      ),
    );
  }

  /// 右半全部操作：一组 = 一颗药丸（与改动前完全一致）；多组 = 多颗药丸并排，
  /// 间距 [_pillBarGap]。空间不足时整排横向滚动，不缩小图标。
  Widget _actionsPill(List<Widget> actions) {
    final groups = mobileActionGroups(actions);
    if (groups.length <= 1) {
      return _groupPill(groups.isEmpty ? const [] : groups.single);
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      primary: false,
      clipBehavior: Clip.none,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < groups.length; i++) ...[
            if (i > 0) const SizedBox(width: _pillBarGap),
            _groupPill(groups[i], scrollable: false),
          ],
        ],
      ),
    );
  }

  /// 真实可用宽度是否容不下全部操作（= 是否要把操作收进「…」）。
  ///
  /// 判定顺序：
  ///  1. 条数规则（用户要求，优先）：操作多于 [._maxInlineActions] 个 → 收起；
  ///  2. 宽度兜底：即使只有 1~2 个操作，窄屏 + 长标题下也收起，保证标题可读。
  ///
  /// [MobilePillTopBar.collapseActions] 为 false 时**两条规则都不生效**：操作
  /// 一律inline 展示（用户要求「配置库右上角的药丸不要折叠」）。这种页面操作
  /// 数量固定且不多，极窄屏时让操作药丸横向滚动，保留原始点击尺寸。
  bool _needsOverflow(double availableWidth) {
    if (!widget.collapseActions) return false;
    final groups = _groups;
    if (groups.isEmpty || !availableWidth.isFinite) return false;
    if (_actionCount > widget.inlineActionLimit) return true;
    // 每组一颗药丸：组宽之和 + 组间距。
    final actionsWidth =
        groups.fold<double>(0, (sum, g) => sum + _groupWidth(g)) +
        _pillBarGap * (groups.length - 1);
    final titleMinWidth = math.max(
      _titlePillMinWidth,
      MediaQuery.textScalerOf(context).scale(16) * 4 +
          MobileUi.titlePillPadH * 2,
    );
    final leadingMin =
        titleMinWidth +
        (widget.leading == null ? 0.0 : MobileUi.pillHeight + _pillBarGap);
    return leadingMin + _pillBarGap + actionsWidth > availableWidth;
  }

  /// 放得下：保持原来的「左半 + 间距 + 右半」一行，不引入任何额外动画层。
  ///
  /// [availableWidth] 用来给操作药丸设上限：**标题至少要留
  /// [_titlePillMinWidth]**。没有这条约束时，操作药丸会先按自然宽度占位
  /// （队列页的「5 个按钮 + 资源占用条」能吃掉 ~310dp），剩下的 Expanded 标题
  /// 只剩两三个字符 —— 用户看到的「处理队列」变成「处理…」。其他主 Tab 页
  /// （项目 / 配置库 / 设置）是同一套布局，同一处修完一起生效。
  Widget _plainRow(double availableWidth) {
    final double leadingWidth = widget.leading == null
        ? 0.0
        : MobileUi.pillHeight + _pillBarGap;
    final titleMinWidth = math.max(
      _titlePillMinWidth,
      MediaQuery.textScalerOf(context).scale(16) * 4 +
          MobileUi.titlePillPadH * 2,
    );
    final double maxActions = availableWidth.isFinite
        ? math.max(
            MobileUi.pillHeight,
            availableWidth - leadingWidth - titleMinWidth - _pillBarGap,
          )
        : double.infinity;
    return Row(
      children: [
        Expanded(child: _leadingHalf()),
        if (_actionCount > 0) ...[
          const SizedBox(width: _pillBarGap),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxActions),
            // 操作放不下时在药丸内部横向滚动，
            // 而不是把标题压没。
            child: _actionsPill(widget.actions),
          ),
        ],
      ],
    );
  }

  /// 放不下：右半只留「…」；展开后左半滑出、全部操作自右向左滑入。
  Widget _overflowRow() => Row(
    children: [
      Expanded(
        // ClipRect 让滑入的操作「从药丸边缘切进来」而不是飞到药丸外面。
        child: ClipRect(
          child: Stack(
            alignment: Alignment.center,
            children: [
              // 左半：展开时向左滑出 + 淡出（即「隐藏左半边的选项」）
              SlideTransition(
                position: Tween<Offset>(
                  begin: Offset.zero,
                  end: const Offset(-0.35, 0),
                ).animate(_progress),
                child: FadeTransition(
                  opacity: ReverseAnimation(_progress),
                  child: ExcludeFocus(
                    excluding: _expanded,
                    child: ExcludeSemantics(
                      excluding: _expanded,
                      child: IgnorePointer(
                        ignoring: _expanded,
                        child: _leadingHalf(),
                      ),
                    ),
                  ),
                ),
              ),
              // 右半全部操作：收起时停在药丸外侧（被 ClipRect 裁掉），
              // 展开时从右向左滑入 —— 就是「向左切入」。
              SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(1.05, 0),
                  end: Offset.zero,
                ).animate(_progress),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: ExcludeFocus(
                    excluding: !_expanded,
                    child: ExcludeSemantics(
                      excluding: !_expanded,
                      child: IgnorePointer(
                        ignoring: !_expanded,
                        child: _actionsPill(widget.actions),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: _pillBarGap),
      _triggerPill(context),
    ],
  );

  /// 溢出触发药丸：收起时是「…」，展开后变「→」（同一颗药丸，位置固定不动）。
  ///
  /// 为什么不复用 [MobileGlassPillAction]：它内部写死一颗 [Icon]，装不下
  /// 「… ⇄ →」的切换动画；这里按它的同一规格手写按钮（34×34 圆形、共享按压反馈），
  /// 只在图标位放 AnimatedSwitcher，观感与其它操作按钮一致。
  ///
  /// 尺寸：药丸**必须是正圆**（用户反馈「你这个更多选项药丸不是圆的」）。
  /// 做法是让药丸总宽 = 总高：内边距取 (44 - 34) / 2 = 5，5 + 34 + 5 = 44，
  /// 配上 radius = pillHeight / 2 = 22 就是直径 44 的正圆。旧写法用了
  /// [MobileUi.actionsPillPadH]（6）+ 内层 1px 内边距 → 48 × 44，是个扁圆角矩形。
  Widget _triggerPill(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return MobileGlassPill(
      radius: MobileUi.pillRadius,
      height: MobileUi.pillHeight,
      padding: EdgeInsets.zero,
      child: Tooltip(
        message: _expanded
            ? (zh ? '收起' : 'Collapse')
            : (zh ? '更多操作' : 'More actions'),
        child: AppControl(
          onTap: _toggle,
          borderRadius: BorderRadius.circular(MobileUi.pillHeight / 2),
          selected: _expanded,
          child: SizedBox(
            width: MobileUi.pillHeight,
            height: MobileUi.pillHeight,
            child: AnimatedSwitcher(
              key: ValueKey(_reduceMotion),
              duration: _reduceMotion ? Duration.zero : _overflowDuration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeOutCubic,
              transitionBuilder: (child, anim) => ScaleTransition(
                scale: anim,
                child: FadeTransition(opacity: anim, child: child),
              ),
              child: AppIcon(
                _expanded ? Icons.arrow_forward : Icons.more_horiz,
                key: ValueKey<bool>(_expanded),
                size: MobileUi.actionIconSize,
                color: scheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final overflow = _needsOverflow(constraints.maxWidth);
        if (!overflow && _expanded) {
          // 宽度又够了（旋转 / 分屏 / 操作变少）：自动收回。
          // build 阶段不能 setState，推迟到本帧结束。
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _collapse();
          });
        }
        // TapRegion（点空白处收起）与 Focus（Esc 收起）都是纯代理盒子，
        // 不影响布局；常驻可避免展开瞬间才挂载导致 requestFocus 落空。
        return TapRegion(
          onTapOutside: (_) {
            if (_expanded) _collapse();
          },
          child: Focus(
            focusNode: _focusNode,
            skipTraversal: true,
            onKeyEvent: _onKey,
            child: GlassBackdropGroup(
              child: overflow
                  ? _overflowRow()
                  : _plainRow(constraints.maxWidth),
            ),
          ),
        );
      },
    );
  }
}

/// 移动端「二级页面」统一顶栏 —— 与主界面同一套药丸语言：
/// 左圆形玻璃返回按钮 + 标题药丸（**左对齐，与主界面一致**）+ 右操作药丸。
///
/// 用于设置二级菜单、命令、日志、容器详情、AI 设置等 push 出来的子页面。
///
/// 此前标题药丸靠右，与主界面「标题在左」相反，且各二级页各自拼装
/// （日志页甚至手写了一份完全不同的布局）；这里收敛为唯一实现：
/// * 返回按钮：44×44 正圆药丸，内部用 [MobileGlassPillAction]（透明涟漪），
///   不再用自带 48×48 最小尺寸的 Material IconButton；
/// * 标题药丸：44 高、radius 22、内边距 14，占据剩余宽度、超长省略；
/// * 操作药丸：44 高、内边距 6，内部请放 [MobileGlassPillAction]。
///
/// 「左右原则」由 [MobilePillBarLayout] 强制：任何状态下左半只放返回 + 标题、
/// 右半只放操作。
///
/// 折叠阈值 = 1（`inlineActionLimit: 1`）：**返回键算一个药丸**，所以
/// 「返回 + 1 个操作」= 两个 → 一个左上、一个右上，直接平铺；操作 ≥ 2
/// （总数 > 2）→ 返回键留左上，其余全部收进右上「…」。用户原话：
/// 「如果有两个就遵循一个放左上一个放右上。如大于两个选项就返回键放左上，
/// 其他选项折叠起来成...放在右上角」。
class MobileSubPageTopBar extends StatelessWidget {
  final Widget title;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final int inlineActionLimit;

  const MobileSubPageTopBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.onBack,
    this.inlineActionLimit = 1,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final safe = MediaQuery.paddingOf(context);
    final height = MobileUi.pillHeightOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        safe.left + MobileUi.barInsetH,
        safe.top + MobileUi.barInsetTop,
        safe.right + MobileUi.barInsetH,
        MobileUi.barInsetBottom,
      ),
      child: SizedBox(
        height: height,
        child: MobilePillBarLayout(
          // 默认返回键占掉「两个」里的一个；需要把删除/搜索/保存都放右上角时可传 3。
          inlineActionLimit: inlineActionLimit,
          // 左：圆形玻璃返回按钮（44×44、radius 22 = 正圆）
          leading: MobileGlassPill(
            radius: MobileUi.pillRadius,
            padding: EdgeInsets.zero,
            child: MobileGlassPillAction(
              icon: Icons.chevron_left,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              color: scheme.onSurface,
              size: MobileUi.pillHeight,
              iconSize: 22,
              padding: EdgeInsets.zero,
              onTap: onBack ?? () => Navigator.of(context).maybePop(),
            ),
          ),
          // 中：标题药丸，左对齐并占据剩余宽度（与主界面一致）
          titlePill: MobileGlassPill(
            radius: height / 2,
            height: height,
            padding: const EdgeInsets.symmetric(
              horizontal: MobileUi.titlePillPadH,
            ),
            child: DefaultTextStyle.merge(
              style: MobileUi.titleStyle(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: title,
            ),
          ),
          // 右：操作药丸（高度 44，与返回按钮、标题药丸对齐）
          actions: actions,
        ),
      ),
    );
  }
}

/// 二级 / 三级页的「沉浸式」顶栏布局：顶栏**浮**在滚动内容之上。
///
/// 旧写法是 `Column([顶栏, Expanded(列表)])` —— 顶栏独占一行，列表到它下沿就
/// 戛然而止，滚动时条目被硬生生切在顶栏下面（用户原话：「条目能置于底层显示，
/// 而不是被菜单栏截断」）。改成 Stack 之后：
///
/// * 列表铺满整个内容区，顶栏叠在最上层；
/// * 首屏因为 `padding.top` 预留了顶栏高度，第一张卡正好落在药丸下沿；
/// * 一旦往下滑，卡片就**钻到药丸底下**，透过顶栏玻璃显示出来 —— 顶栏是
///   [MobileGlassPill]（BackdropFilter / 液态玻璃），采样的是「同一棵树里更早
///   绘制的像素」，所以能糊出身后滑过的内容。
///
/// 前提：顶栏必须是**浮动药丸**形态（[MobileSubPageTopBar]）。通栏不透明顶栏
/// 没有「透过玻璃看到内容」这一步，钻进去只会被整块遮住，谈不上沉浸。
class ImmersiveTopBar extends StatelessWidget {
  /// 顶栏（通常直接传 [MobileSubPageTopBar]）。
  final Widget bar;

  /// 滚动内容（ListView / SingleChildScrollView / CustomScrollView）。
  ///
  /// 注意把 [insetOf] 加进自己的 `padding.top`，否则首屏第一条会被顶栏压住。
  final Widget child;

  const ImmersiveTopBar({super.key, required this.bar, required this.child});

  /// 顶栏实际占用的高度（**含状态栏**），给滚动体预留顶部留白。
  ///
  /// = 状态栏 + [MobileUi.barInsetTop] + [MobileUi.pillHeight] +
  /// [MobileUi.barInsetBottom]，与 [MobileSubPageTopBar] 内部的 Padding 用的是
  /// 同一组常量，几何改动后这里自动跟上，不必逐页改数字。
  ///
  /// ⚠️ 必须在**与顶栏相同的** BuildContext 里取：页面外层若已有 `SafeArea`
  /// （`MediaQuery.padding.top` 被清零），这里同样读到 0，两边一致；若跑到
  /// SafeArea 外面取，就会多算一条状态栏，首屏第一张卡被白白顶下去一截。
  static double insetOf(BuildContext context) =>
      MediaQuery.paddingOf(context).top +
      MobileUi.barInsetTop +
      MobileUi.pillHeightOf(context) +
      MobileUi.barInsetBottom;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(left: 0, right: 0, top: 0, child: bar),
      ],
    );
  }
}
