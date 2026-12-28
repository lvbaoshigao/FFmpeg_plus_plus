import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../theme/app_control_style.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_neutral_surface.dart';
import '../theme/app_surface_style.dart';
import '../theme/app_text_scale.dart';
import '../theme/mobile_visual_theme.dart';
import 'app_icon.dart';
import 'app_menu_morph_surface.dart';
import 'app_menu_transition.dart';
import 'liquid_glass_fallback.dart';
import 'mobile_bottom_nav.dart' show appNavigationGlassSettingsOf;

// Reduced motion can settle a reverse from didChangeDependencies. Portal
// teardown and callbacks must wait until the current build has finished.
void _invokeMenuCallback(BuildContext context, VoidCallback? callback) {
  if (callback == null) return;
  if (WidgetsBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) callback();
    });
  } else {
    callback();
  }
}

/// An option shared by popup selection menus, action menus and inline segments.
class OptionItem<T> {
  final T value;
  final String label;
  final String? subtitle;
  final String? groupLabel;
  final IconData? icon;

  /// 自定义前置控件（品牌 SVG logo 之类）—— 有它时优先于 [icon]。
  final Widget? leading;

  /// 危险操作（删除等）：文字/图标用 error 色。
  final bool danger;

  /// 额外的搜索关键词（label/subtitle 之外，例如英文名、别名）。
  final String? keywords;

  /// 条目文字颜色（null = 跟随主题的 onSurfaceVariant；选中时仍用主题色）。
  /// 供「硬编编码器标紫 / 软编标灰」这类语义分组使用。
  final Color? textColor;

  /// 条目文字字重（null = 跟随主题 bodyMedium；选中时仍加粗）。
  final FontWeight? fontWeight;

  const OptionItem(
    this.value,
    this.label, {
    this.subtitle,
    this.groupLabel,
    this.icon,
    this.leading,
    this.danger = false,
    this.keywords,
    this.textColor,
    this.fontWeight,
  });

  /// 搜索匹配：忽略空格/连字符/下划线/点/斜杠/冒号，避免
  /// 「deepseek chat」搜不到「deepseek-chat」。
  bool matchesQuery(String query) {
    final needle = _normalizeForSearch(query);
    if (needle.isEmpty) return true;
    return _normalizeForSearch(label).contains(needle) ||
        _normalizeForSearch(subtitle ?? '').contains(needle) ||
        _normalizeForSearch(groupLabel ?? '').contains(needle) ||
        _normalizeForSearch(keywords ?? '').contains(needle);
  }
}

final _searchSeparators = RegExp(r'[\s\-_./:（）()]');

String _normalizeForSearch(String value) =>
    value.toLowerCase().replaceAll(_searchSeparators, '');

/// All menu materials share one continuous outer contour.
double _effectiveMenuRadius(
  BuildContext context,
  String appearance,
  double base,
) {
  return math.max(base, 20.0);
}

/// 浮层面板的公共外观。OptionMenuBar 与 ScaleMenuButton 共用，
/// 保证「所有下拉/弹出菜单」视觉统一。
///
/// 菜单用中性材质承托文字，主题色仅用于状态标记。
/// Liquid preserves edge optics; frosted uses a matte backdrop.
Widget optionMenuPanel({
  required BuildContext context,
  required ColorScheme scheme,
  required Widget child,
  required String appearance,
  double radius = AppDesignTokens.menuRadius,
  GlassTuning tuning = const GlassTuning(),
  bool gpuGlass = false,
  bool liveGlass = true,
}) => Builder(
  builder: (context) {
    final dark = scheme.brightness == Brightness.dark;
    final accessibility = lg.GlassAccessibilityData.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final opaqueFallback = highContrast || accessibility.reduceTransparency;
    final effectsReduced =
        opaqueFallback ||
        (isMobilePlatform && mobileGlassEffectsReducedOf(context));
    final palette = context.select<AppState?, ({bool follow, bool themed})>(
      (state) => (
        follow: state?.config.glassFollowTheme ?? false,
        themed: state?.config.useThemeColor ?? true,
      ),
    );
    final style = AppSurfaceTheme.normalize(appearance);
    final liquid = style == 'liquid';
    final frosted = style == 'blur';
    final glassRequested = liquid || frosted;
    final neutral = MobileVisualTheme.of(context).enabled || style == 'gray'
        ? AppNeutralSurface.cardHigh(scheme.brightness)
        : AppDesignTokens.content(scheme.brightness);
    final tint =
        palette.themed &&
            (style == 'theme' || (glassRequested && palette.follow))
        ? AppDesignTokens.menuSurface(scheme)
        : liquid
        ? AppDesignTokens.liquidGlassBase(scheme, neutral)
        : neutral;
    // The menu samples the actual page, with a regular reading wash and local
    // text protection. A worst-case full-screen contrast film made every
    // material look like the same opaque black popup. Accessibility stays solid.
    final density = frosted ? (dark ? 0.64 : 0.76) : (dark ? 0.50 : 0.64);
    final fill = glassRequested && !effectsReduced
        ? tint.withValues(alpha: (density * tuning.tintScale).clamp(0.35, 0.90))
        : (opaqueFallback ? neutral : tint).withAlpha(255);
    final menuRadius = _effectiveMenuRadius(context, appearance, radius);
    final corners = BorderRadius.circular(menuRadius);
    final border = BorderSide(
      color: highContrast
          ? AppDesignTokens.separator(scheme.brightness, highContrast: true)
          : scheme.outlineVariant.withValues(alpha: 0.5),
      width: highContrast ? 1.5 : 0.6,
    );
    final foreground = Opacity(
      key: const ValueKey('app-menu-foreground'),
      opacity: AppMenuRevealScope.contentOpacityOf(context),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          shadows: glassRequested && !effectsReduced
              ? [
                  Shadow(
                    color: dark
                        ? const Color(0xB3000000)
                        : const Color(0xCCFFFFFF),
                    blurRadius: 3,
                    offset: const Offset(0, 0.5),
                  ),
                ]
              : const [],
        ),
        child: child,
      ),
    );
    final sigma = glassRequested && !effectsReduced && liveGlass
        ? tunedGlassSigma(frosted ? 18 : 12, tuning)
        : 0.0;
    Widget material(Widget content, {bool drawRim = true}) {
      Widget result = Material(
        color: fill,
        child: drawRim
            ? DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: ShapeDecoration(
                  shape: RoundedSuperellipseBorder(
                    borderRadius: corners,
                    side: border,
                  ),
                ),
                child: content,
              )
            : content,
      );
      if (liquid && liveGlass && !effectsReduced) {
        result = lg.GlassContainer(
          shape: lg.LiquidRoundedSuperellipse(borderRadius: menuRadius),
          settings: appNavigationGlassSettingsOf(context, tuning: tuning)
              .copyWith(
                blur: sigma,
                glassColor: Colors.transparent,
                frostOpacity: 0,
              ),
          quality: lg.GlassQuality.standard,
          useOwnLayer: true,
          child: result,
        );
      } else if (sigma > 0) {
        result = BackdropFilter(filter: cachedGlassBlur(sigma), child: result);
      }
      return result;
    }

    final motion = AppMenuRevealScope.maybeOf(context);
    if (motion?.sourceRectForSize != null) {
      return AppMenuMorphSurface(
        key: const ValueKey('app-menu-panel'),
        time: motion!.time,
        sourceRectForSize: motion.sourceRectForSize!,
        radius: menuRadius,
        border: border,
        shadowColor: Colors.black.withValues(alpha: dark ? 0.20 : 0.10),
        surface: material(const SizedBox.expand(), drawRim: false),
        child: Material(type: MaterialType.transparency, child: foreground),
      );
    }
    final panel = material(foreground);
    return DecoratedBox(
      key: const ValueKey('app-menu-panel'),
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.20 : 0.10),
            blurRadius: 24,
            spreadRadius: -4,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRSuperellipse(borderRadius: corners, child: panel),
    );
  },
);

TextStyle _menuSubtitleStyle(BuildContext context) => TextStyle(
  fontSize: isMobilePlatform ? 12 : 11.5,
  height: 1.3,
  color: Theme.of(context).colorScheme.onSurfaceVariant,
);

TextStyle _menuGroupStyle(BuildContext context) => TextStyle(
  fontSize: isMobilePlatform ? 12 : 11.5,
  height: 1.3,
  fontWeight: FontWeight.w600,
  color: Theme.of(context).colorScheme.onSurfaceVariant,
);

/// Selection state occupies the leading slot; action symbols stay at the end.
Widget _optionRow<T>({
  required BuildContext context,
  required OptionItem<T> item,
  required bool selected,
  required bool highlighted,
  required VoidCallback onTap,
  required double menuRadius,
  bool selectionMenu = true,
  int? labelMaxLines = 2,
}) {
  final scheme = Theme.of(context).colorScheme;
  final reduced =
      MediaQuery.disableAnimationsOf(context) ||
      lg.GlassAccessibilityData.of(context).reduceMotion;
  return Semantics(
    key: ValueKey('app-menu-choice-${item.value}'),
    selected: selectionMenu ? selected : null,
    inMutuallyExclusiveGroup: selectionMenu,
    button: true,
    label: [item.label, ?item.subtitle].join('\n'),
    onTap: onTap,
    child: ExcludeSemantics(
      child: AppControl(
        appearance: AppControlAppearance.flat,
        overlay: true,
        borderRadius: BorderRadius.zero,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: highlighted ? scheme.onSurface.withValues(alpha: 0.08) : null,
          child: Row(
            children: [
              if (selectionMenu) ...[
                SizedBox(
                  width: 20,
                  child: AnimatedSwitcher(
                    duration: reduced
                        ? Duration.zero
                        : AppMenuMotion.selectionDuration,
                    transitionBuilder: (child, animation) => ScaleTransition(
                      scale: animation.drive(Tween(begin: 0.6, end: 1.0)),
                      child: FadeTransition(opacity: animation, child: child),
                    ),
                    child: selected
                        ? AppIcon(
                            Icons.check_rounded,
                            key: ValueKey('app-menu-check-${item.value}'),
                            size: 18,
                            color: scheme.onSurface,
                          )
                        : const SizedBox(width: 18, height: 18),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.label,
                      maxLines: labelMaxLines,
                      softWrap: true,
                      overflow: labelMaxLines == null
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: _menuLabelStyle(context, item, selected),
                    ),
                    if (item.subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.subtitle!,
                        softWrap: true,
                        style: _menuSubtitleStyle(context),
                      ),
                    ],
                  ],
                ),
              ),
              if (item.leading != null || item.icon != null) ...[
                const SizedBox(width: 20),
                ExcludeSemantics(
                  child: SizedBox(
                    key: ValueKey('app-menu-icon-${item.value}'),
                    width: 20,
                    height: 20,
                    child: Center(
                      child:
                          item.leading ??
                          AppIcon(
                            item.icon,
                            size: 18,
                            color: item.danger
                                ? scheme.error
                                : scheme.onSurface,
                          ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

bool _sameOptionItems<T>(List<OptionItem<T>> a, List<OptionItem<T>> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i];
    final y = b[i];
    if (x.value != y.value ||
        x.label != y.label ||
        x.subtitle != y.subtitle ||
        x.groupLabel != y.groupLabel ||
        x.icon != y.icon ||
        (x.leading == null) != (y.leading == null) ||
        x.danger != y.danger ||
        x.fontWeight != y.fontWeight ||
        x.textColor != y.textColor ||
        x.keywords != y.keywords) {
      return false;
    }
  }
  return true;
}

/// A variable-height, lazy list shared by selection and action menus.
/// Text extents are cached for this menu so keyboard jumps work off-screen too.
class _MenuOptionList<T> extends StatefulWidget {
  const _MenuOptionList({
    super.key,
    required this.items,
    required this.onPick,
    required this.menuRadius,
    this.selectedIndex = -1,
    this.highlightedIndex,
    this.selectionMenu = true,
    this.labelMaxLines = 2,
    this.emptyLabel = '',
  });
  final List<OptionItem<T>> items;
  final ValueChanged<OptionItem<T>> onPick;
  final double menuRadius;
  final int selectedIndex;
  final int? highlightedIndex;
  final bool selectionMenu;
  final int? labelMaxLines;
  final String emptyLabel;

  @override
  State<_MenuOptionList<T>> createState() => _MenuOptionListState<T>();
}

class _MenuOptionListState<T> extends State<_MenuOptionList<T>> {
  final _scroll = ScrollController();
  int _revealSerial = 0;
  final Map<int, double> _heights = {};
  double _width = 0;
  TextScaler? _scaler;
  TextStyle? _baseStyle;
  TextDirection? _direction;
  (bool, double?, double?, double?, Locale?, TextHeightBehavior?)?
  _textOverrides;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _MenuOptionList<T> old) {
    super.didUpdateWidget(old);
    final itemsChanged = !_sameOptionItems(old.items, widget.items);
    if (itemsChanged ||
        old.labelMaxLines != widget.labelMaxLines ||
        old.selectedIndex != widget.selectedIndex) {
      _heights.clear();
    }
    final changed = old.highlightedIndex != widget.highlightedIndex;
    if (changed || itemsChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final index = widget.highlightedIndex;
        if (index != null) {
          reveal(index);
        } else if (itemsChanged && widget.selectedIndex >= 0) {
          reveal(widget.selectedIndex);
        } else if (itemsChanged && _scroll.hasClients) {
          _scroll.jumpTo(0);
        }
      });
    }
  }

  bool _startsGroup(int index) =>
      widget.items[index].groupLabel != null &&
      (index == 0 ||
          widget.items[index - 1].groupLabel != widget.items[index].groupLabel);

  double _textHeight(
    String text,
    TextStyle style,
    double width,
    int? maxLines,
  ) {
    final overrides = _textOverrides!;
    final effective = _baseStyle!
        .merge(style)
        .merge(
          TextStyle(
            fontWeight: overrides.$1 ? FontWeight.bold : null,
            height: overrides.$2,
            letterSpacing: overrides.$3,
            wordSpacing: overrides.$4,
          ),
        );
    final painter = TextPainter(
      text: TextSpan(text: text, style: effective),
      textDirection: _direction!,
      textScaler: _scaler!,
      locale: overrides.$5,
      textHeightBehavior: overrides.$6,
      maxLines: maxLines,
    )..layout(maxWidth: math.max(1, width));
    final height = painter.height;
    painter.dispose();
    return height;
  }

  int? get _labelMaxLines => MediaQuery.textScalerOf(context).scale(14) > 19
      ? null
      : widget.labelMaxLines;

  double _groupHeight(int index) => !_startsGroup(index)
      ? 0
      : (index > 0 ? 20 : 12) +
            _textHeight(
              widget.items[index].groupLabel!,
              _menuGroupStyle(context),
              _width - 32,
              null,
            );

  double _height(int index) => _heights.putIfAbsent(index, () {
    final item = widget.items[index];
    final hasIcon = item.icon != null || item.leading != null;
    final available =
        _width - 32 - (widget.selectionMenu ? 30 : 0) - (hasIcon ? 40 : 0);
    final style = _menuLabelStyle(context, item, index == widget.selectedIndex);
    var textHeight = _textHeight(item.label, style, available, _labelMaxLines);
    if (item.subtitle != null) {
      textHeight +=
          2 +
          _textHeight(
            item.subtitle!,
            _menuSubtitleStyle(context),
            available,
            null,
          );
    }
    return _groupHeight(index) + math.max(44.0, textHeight + 20).ceilToDouble();
  });

  void reveal(int index) {
    if (!_scroll.hasClients ||
        index < 0 ||
        index >= widget.items.length ||
        _width <= 0) {
      return;
    }
    var top = 6.0;
    for (var i = 0; i < index; i++) {
      top += _height(i);
    }
    final bottom = top + _height(index);
    final position = _scroll.position;
    final offset =
        _height(index) > position.viewportDimension || top < position.pixels
        ? top
        : bottom > position.pixels + position.viewportDimension
        ? bottom - position.viewportDimension
        : position.pixels;
    final target = math.max(0.0, offset);
    final serial = ++_revealSerial;
    // maxScrollExtent is only an average-based estimate before these variable
    // rows have been laid out. Clamping to it can strand a late selected model.
    // Our measured prefix is an exact offset; let the sliver lay out that target.
    _scroll.jumpTo(target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || serial != _revealSerial || !_scroll.hasClients) return;
      // Cancel any ballistic correction created using the old estimated range.
      // Target rows now supply the refreshed scroll metrics.
      _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final base = DefaultTextStyle.of(context).style;
      final direction = Directionality.of(context);
      final overrides = (
        MediaQuery.boldTextOf(context),
        MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
        MediaQuery.maybeLetterSpacingOverrideOf(context),
        MediaQuery.maybeWordSpacingOverrideOf(context),
        Localizations.maybeLocaleOf(context),
        DefaultTextStyle.of(context).textHeightBehavior ??
            DefaultTextHeightBehavior.maybeOf(context),
      );
      if (_width != constraints.maxWidth ||
          _textOverrides != overrides ||
          _scaler != scaler ||
          _baseStyle != base ||
          _direction != direction) {
        _heights.clear();
        _width = constraints.maxWidth;
        _scaler = scaler;
        _baseStyle = base;
        _direction = direction;
        _textOverrides = overrides;
      }
      final empty = widget.items.isEmpty;
      return ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        primary: false,
        padding: const EdgeInsets.symmetric(vertical: 6),
        scrollCacheExtent: const ScrollCacheExtent.pixels(80),
        itemCount: empty ? 1 : widget.items.length,
        // Extents are text-aware; a long identifier never gets a fixed row height.
        itemExtentBuilder: empty ? null : (i, _) => _height(i),
        itemBuilder: (context, row) {
          if (empty) {
            return Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                widget.emptyLabel,
                style: const TextStyle(fontSize: 12),
              ),
            );
          }
          final i = row;
          final item = widget.items[i];
          return SizedBox(
            height: _height(i),
            child: Column(
              children: [
                if (_startsGroup(i))
                  SizedBox(
                    height: _groupHeight(i),
                    child: Column(
                      children: [
                        if (i > 0)
                          Divider(
                            height: 8,
                            thickness: 0.5,
                            color: Theme.of(context).colorScheme.onSurface
                                .withValues(alpha: 0.12),
                          ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Semantics(
                                header: true,
                                child: Text(
                                  item.groupLabel!,
                                  softWrap: true,
                                  style: _menuGroupStyle(context),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border:
                          i < widget.items.length - 1 && !_startsGroup(i + 1)
                          ? Border(
                              bottom: BorderSide(
                                width: 0.5,
                                color: Theme.of(context).colorScheme.onSurface
                                    .withValues(alpha: 0.07),
                              ),
                            )
                          : null,
                    ),
                    child: _optionRow<T>(
                      context: context,
                      item: item,
                      selected: i == widget.selectedIndex,
                      highlighted: i == widget.highlightedIndex,
                      menuRadius: widget.menuRadius,
                      selectionMenu: widget.selectionMenu,
                      labelMaxLines: _labelMaxLines,
                      onTap: () => widget.onPick(item),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}

TextStyle _menuLabelStyle<T>(
  BuildContext context,
  OptionItem<T> item,
  bool selected,
) {
  final scheme = Theme.of(context).colorScheme;
  return TextStyle(
    fontSize: isMobilePlatform ? 14 : 13,
    height: 1.3,
    fontWeight: selected
        ? FontWeight.w600
        : (item.fontWeight ??
              Theme.of(context).textTheme.bodyMedium?.fontWeight ??
              FontWeight.w400),
    color: item.danger ? scheme.error : (item.textColor ?? scheme.onSurface),
  );
}

/// Measure the full menu independently of its compact trigger. Cache text work
/// across keyboard highlights and equivalent option lists rebuilt by a parent.
class _MenuWidthCache<T> {
  Object? _environment;
  List<OptionItem<T>> _items = [];
  int _selectedIndex = -1;
  bool _selectionMenu = true;
  double _width = 64;

  double measure(
    BuildContext context,
    List<OptionItem<T>> items, {
    int selectedIndex = -1,
    bool selectionMenu = true,
  }) {
    final media = MediaQuery.of(context);
    final systemScale = AppTextScale.systemScaleOf(context)
        .clamp(AppTextScale.minScale, AppTextScale.maxScale);
    final scaler = (media.textScaler.scale(14) / 14 - systemScale).abs() < 0.001
        ? media.textScaler
        : TextScaler.linear(systemScale);
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final direction = Directionality.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final overrides = TextStyle(
      fontWeight: media.boldText ? FontWeight.bold : null,
      height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
      letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
      wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
    );
    final environment = (base, direction, locale, scaler, overrides);
    if (_environment == environment &&
        _selectedIndex == selectedIndex &&
        _selectionMenu == selectionMenu &&
        _sameOptionItems(_items, items)) {
      return _width;
    }

    double textWidth(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style).merge(overrides)),
        textDirection: direction,
        locale: locale,
        textScaler: scaler,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    var width = 64.0;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      // Selection slot + horizontal padding; optional symbols occupy the end.
      final chrome =
          (selectionMenu ? 62.0 : 32.0) +
          (item.icon != null || item.leading != null ? 40 : 0);
      width = math.max(
        width,
        chrome +
            textWidth(
              item.label,
              _menuLabelStyle(context, item, i == selectedIndex),
            ),
      );
      if (item.subtitle != null) {
        width = math.max(
          width,
          chrome + textWidth(item.subtitle!, _menuSubtitleStyle(context)),
        );
      }
      if (item.groupLabel != null) {
        width = math.max(
          width,
          24 + textWidth(item.groupLabel!, _menuGroupStyle(context)),
        );
      }
    }
    _environment = environment;
    _items = List.of(items);
    _selectedIndex = selectedIndex;
    _selectionMenu = selectionMenu;
    return _width = width.ceilToDouble();
  }
}

(double, double) _menuHorizontalBounds(BuildContext context) {
  final media = MediaQuery.of(context);
  final left = math.min(
    media.size.width / 2,
    math.max(media.padding.left, media.viewInsets.left) + 12,
  );
  final right = math.max(
    left,
    media.size.width -
        math.max(media.padding.right, media.viewInsets.right) -
        12,
  );
  return (left, right);
}

// Used only to choose a side; the lazy list measures exact wrapped row extents.
double _preferredMenuHeight<T>(
  BuildContext context,
  List<OptionItem<T>> items,
) {
  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
  var height = 12.0;
  String? group;
  for (final item in items) {
    height += (item.subtitle == null ? 44 : 64) * scale;
    if (item.groupLabel != null && group != item.groupLabel) {
      height += 28 * scale;
    }
    group = item.groupLabel;
  }
  return math.min(320 * scale.clamp(1.0, 1.8), height);
}

class OptionMenuBar<T> extends StatefulWidget {
  final List<OptionItem<T>> items;
  final T value;
  final ValueChanged<T> onChanged;
  final bool enabled;

  /// expandable（按钮+展开列表）模式：触发按钮左侧的说明文字（可空）
  final String? label;

  /// Accessible field name when the visible label is placed above the trigger.
  final String? semanticLabel;
  final IconData? leadingIcon;

  /// 触发按钮上的自定义前置控件（例如当前模型对应的品牌 SVG logo）。
  final Widget? leadingWidget;

  /// false = 行内分段药丸；true = 按钮 + 展开选项列表
  final bool expandable;

  /// Expandable trigger only: true fills a bounded form field; false hugs its value.
  /// Compact triggers align to the trailing edge of an allocated settings slot.
  final bool expand;
  final double triggerHeight;

  /// 浮层内显示搜索框（条目多时用，例如模型列表）。
  ///
  /// 只对「条目多 / 名称长」的菜单开启；2~4 个短选项的菜单不加搜索框
  /// （用户要求：选项少的下拉菜单不要搜索框）。
  final bool searchable;
  final String? searchHint;

  /// 搜索无结果时的提示文案（null = 中文默认「无匹配项」）。
  ///
  /// 共享控件不写死语言：英文界面由调用点传 "No matches"。
  final String? emptyLabel;

  /// 浮层固定宽度（null = 按内容与触发按钮测量，受视口约束）。
  ///
  /// 模型选择这类「触发按钮很窄、条目很长」的场景传 320~360，
  /// 让长模型名不再被 200px 截断成省略号。
  final double? menuWidth;

  /// Null allows full wrapping, useful for long model identifiers.
  final int? itemLabelMaxLines;
  final int triggerMaxLines;

  /// Form fields can grow to expose the full selected value.
  final bool wrapTriggerText;

  const OptionMenuBar({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.label,
    this.semanticLabel,
    this.leadingIcon,
    this.leadingWidget,
    this.expandable = true,
    this.expand = false,
    this.triggerHeight = 38,
    this.searchable = false,
    this.searchHint,
    this.emptyLabel,
    this.menuWidth,
    this.itemLabelMaxLines = 2,
    this.triggerMaxLines = 1,
    this.wrapTriggerText = false,
  });

  @override
  State<OptionMenuBar<T>> createState() => _OptionMenuBarState<T>();
}

class _OptionMenuBarState<T> extends State<OptionMenuBar<T>>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  bool _reduceMotion = false;

  /// 浮层控制器：展开的选项列表挂在 Overlay 上（不参与宿主卡的布局）。
  final OverlayPortalController _portal = OverlayPortalController();

  /// 触发按钮与浮层之间的定位链接（滚动时浮层自动跟随按钮）。
  final LayerLink _link = LayerLink();

  /// Measure the actual trigger, not the wider settings slot around it.
  final GlobalKey _triggerKey = GlobalKey();
  final GlobalKey _sourceIconKey = GlobalKey();
  Rect? _sourceRectInTrigger;
  final FocusNode _triggerFocus = FocusNode(debugLabel: 'Option menu trigger');
  final _panelFocus = FocusNode(debugLabel: 'Option menu choices');
  final _searchFocus = FocusNode(debugLabel: 'Option menu search');
  bool _glassPointerDown = false;
  bool _glassHasReported = false;
  T? _glassReportedValue;
  final _menuWidthCache = _MenuWidthCache<T>();

  RenderBox? get _triggerBox {
    final box = _triggerKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box : null;
  }

  /// 键盘高亮项下标（null = 还没开始键盘导航，例如纯鼠标打开）。
  int? _highlightIndex;

  /// 搜索关键字（仅 OptionMenuBar.searchable 生效）。
  String _query = '';
  final TextEditingController _searchCtrl = TextEditingController();

  final _listKey = GlobalKey<_MenuOptionListState<T>>();

  /// A stable controller owns reversible menu motion.
  ///
  /// 必须是 late final + 在 initState 里赋值：若写成 late final ... =
  /// AnimationController(...) 的惰性初始化，从未展开过的实例会在 dispose
  /// 里才第一次建 Ticker —— 那时 element 已 defunct，
  /// TickerMode.getNotifier(context) 的 dependOnInheritedWidgetOfExactType
  /// 会直接抛断言。
  late final AnimationController _ovCtrl;

  // Selection can rebuild or replace the trigger. Commit it only after the
  // overlay has finished reversing and no longer depends on that trigger.
  VoidCallback? _afterClose;
  int _selectionSerial = 0;

  static const Duration _overlayOpenDuration = AppMenuMotion.openDuration;
  static const Duration _overlayCloseDuration = AppMenuMotion.closeDuration;

  @override
  void initState() {
    super.initState();
    _ovCtrl = AnimationController(
      vsync: this,
      duration: _overlayOpenDuration,
      reverseDuration: _overlayCloseDuration,
    );

    _ovCtrl.addListener(_onOverlayTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        lg.GlassAccessibilityData.of(context).reduceMotion;
    if (_reduceMotion) {
      _ovCtrl.value = _expanded ? 1 : 0;
      if (!_expanded && _portal.isShowing) _finishClose();
    }
  }

  OptionItem<T>? _pendingSelection;

  void _onOverlayTick() {
    // Flutter can report reverse for one extra tick after the value reaches 0.
    // Commit on the final visual frame instead of leaving an invisible overlay.
    if (_ovCtrl.value == 0 && !_expanded) _finishClose();
  }

  void _finishClose() {
    _invokeMenuCallback(context, () {
      if (!mounted || _expanded || _ovCtrl.value != 0 || !_portal.isShowing) {
        return;
      }
      if (_portal.isShowing) _portal.hide();
      _resetSearch();
      _pendingSelection = null;
      _triggerFocus.requestFocus();
      final afterClose = _afterClose;
      _afterClose = null;
      afterClose?.call();
    });
  }

  @override
  void didUpdateWidget(covariant OptionMenuBar<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A refresh can remove the chosen item or supply a newer value during
    // the closing animation. A reorder alone should not cancel the choice.
    final pending = _pendingSelection;
    final unavailable =
        !widget.enabled || !widget.expandable || widget.items.isEmpty;
    if (pending != null &&
        (unavailable ||
            widget.value != oldWidget.value ||
            !widget.items.any((item) => item.value == pending.value))) {
      _afterClose = null;
      _pendingSelection = null;
      _selectionSerial++;
    }
    if (_expanded && unavailable) _close();
    // 外部改掉选中值 -> 重置键盘高亮，否则 ↑/↓ 会从旧下标继续走。
    // 旧方案是让调用点把 value 塞进 ValueKey 强制重建 State
    // （ai_settings_mobile 的 _AiDropdown），代价是收起动画中途被卸载。
    if (widget.value != oldWidget.value ||
        !_sameOptionItems(oldWidget.items, widget.items)) {
      _highlightIndex = null;
    }
  }

  @override
  void dispose() {
    _ovCtrl.dispose();
    _searchCtrl.dispose();
    _panelFocus.dispose();
    _searchFocus.dispose();
    _triggerFocus.dispose();
    super.dispose();
  }

  String? _filteredQuery;
  List<OptionItem<T>>? _filteredSource;
  List<OptionItem<T>> _filteredItems = [];

  /// Search only when the query or source changes, not on each arrow key.
  List<OptionItem<T>> get _visibleItems {
    if (!widget.searchable || _query.trim().isEmpty) return widget.items;
    if (_filteredQuery != _query ||
        (_filteredSource == null ||
            !_sameOptionItems(_filteredSource!, widget.items))) {
      _filteredQuery = _query;
      _filteredSource = widget.items;
      _filteredItems = widget.items
          .where((it) => it.matchesQuery(_query))
          .toList();
    }
    return _filteredItems;
  }

  /// 当前选中项下标（没有匹配项时为 -1）。
  int _selectedIndex([List<OptionItem<T>>? items]) =>
      (items ?? _visibleItems).indexWhere(_selected);

  /// 展开浮层（箭头旋转动画由 _expanded 驱动，浮层本身由 _ovCtrl 驱动）。
  void _open() {
    if (!widget.enabled || widget.items.isEmpty || _afterClose != null) return;
    // Capture cross-tree geometry at the interaction boundary, never during
    // RenderAppMenuMorphSurface.performLayout. Keep the source relative to the
    // trigger so a linked overlay can follow later scroll/layout translations.
    final triggerContext = _triggerKey.currentContext;
    final triggerObject = triggerContext?.findRenderObject();
    _sourceRectInTrigger =
        appMenuRectInAncestorOf(
          _sourceIconKey.currentContext,
          triggerContext,
        ) ??
        (triggerObject is RenderBox && triggerObject.hasSize
            ? Offset.zero & triggerObject.size
            : null);
    final wasShowing = _portal.isShowing;
    _portal.show();
    if (!wasShowing) {
      _query = '';
      _searchCtrl.clear();
    }
    final items = _visibleItems;
    // 打开时不做键盘高亮（用户反馈「点击性质的选择框默认框住第一个」）：
    // 选中态由对勾表达，预置高亮会「框住」一行造成误选错觉。
    // ↑/↓ 首次按下时才显示高亮（落在当前选中项上，见 _moveHighlight）。
    setState(() {
      _expanded = true;
      _highlightIndex = null;
    });
    if (_reduceMotion) {
      _ovCtrl.value = 1;
    } else {
      _ovCtrl.forward();
    }
    // 选中项可能在滚动区之外：等浮层首帧布局完成后把它滚进可视区，
    // 否则长列表里看不到「现在选的是什么」。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_expanded) return;
      (widget.searchable ? _searchFocus : _panelFocus).requestFocus();
      _ensureSelectedVisible(items);
    });
  }

  /// 展开/收起浮层。
  ///
  /// 判定用 _expanded 而不是 _portal.isShowing：收起动画期间浮层仍在
  /// Overlay 上（等动画播完才 hide），此时用户再点一下应当「重新展开」，
  /// 而不是被当成第二次收起。
  void _toggle() {
    if (_expanded) {
      _close();
      return;
    }
    _open();
  }

  /// Lazy rows can be unmounted; reveal by measured extents instead of keys.
  void _ensureHighlightVisible() {
    final index = _highlightIndex;
    if (index != null) _listKey.currentState?.reveal(index);
  }

  void _ensureSelectedVisible(List<OptionItem<T>> items) {
    final index = _selectedIndex(items);
    if (index >= 0) _listKey.currentState?.reveal(index);
  }

  /// 收起（先播收起动画，动画结束才真正把浮层从 Overlay 上卸载）。
  void _close() {
    if (!mounted) return;
    if (_expanded || _highlightIndex != null) {
      setState(() {
        _expanded = false;
        _highlightIndex = null;
      });
    }
    if (!_portal.isShowing) {
      _resetSearch();
      return;
    }
    if (_reduceMotion || _ovCtrl.isDismissed) {
      _ovCtrl.value = 0;
      _finishClose();
      return;
    }
    // The final reversed value owns removal. A fixed timer from an earlier
    // close can otherwise cut off a later close after a rapid reopen.
    _ovCtrl.reverse();
  }

  /// 清空搜索态。收起动画结束后调用；_open() 里也会重置一次。
  void _resetSearch() {
    if (!mounted) return;
    if (_query.isEmpty && _highlightIndex == null) return;
    setState(() {
      _query = '';
      _highlightIndex = null;
    });
    _searchCtrl.clear();
  }

  void _searchChanged(String value) {
    setState(() {
      _query = value;
      // Clearing a filter restores the selected item on Enter. A query
      // containing only ignored separators is also an unfiltered search.
      _highlightIndex = _normalizeForSearch(value).isEmpty ? null : 0;
    });
  }

  /// PC 键盘导航：↑/↓ 移动高亮、Enter/Space 选中、Esc 关闭。
  ///
  /// Esc 必须返回 handled：否则按键会继续冒泡到 App 级的 DismissIntent，
  /// 把整个设置子页/对话框关掉，而不是只关这个浮层。
  KeyEventResult _onPanelKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
      return KeyEventResult.handled;
    }
    // 搜索模式下 Enter / Space 归搜索框：Space 是普通字符（要能打出
    // "deepseek chat" 这种带空格的词），Enter 交给 TextField.onSubmitted
    // 选中高亮项。这里必须放行 —— 面板的 Focus 是搜索框的**祖先**，而
    // 按键派发是「叶子 → 根」，不放行就会比 IME 更早吃掉按键：
    //   * Space → 静默选中第一条搜索结果并收起菜单；
    //   * Enter → 先按高亮项选中一次，再被 onSubmitted 用「清空过滤后的
    //     首项」覆盖一次，配置被改两次且最终值不是搜到的那条。
    if (widget.searchable &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space)) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      final items = _visibleItems;
      final index = _highlightIndex;
      if (items.isEmpty) return KeyEventResult.handled;
      // 无高亮时回退到「当前选中项」而不是第 0 项 —— 用户反馈
      //「选择框默认框住第一个」：打开菜单直接回车不应误选首项。
      final fallback = _selectedIndex(items);
      _pick(
        items[(index == null || index < 0 || index >= items.length)
            ? (fallback >= 0 ? fallback : 0)
            : index],
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 移动键盘高亮；首次按键只把高亮显示出来（落在选中项上）。
  void _moveHighlight(int delta) {
    final items = _visibleItems;
    final count = items.length;
    if (count == 0) return;
    final selected = _selectedIndex(items);
    // 没有选中项时：↓ 从首项开始，↑ 从末项开始
    final start = selected >= 0 ? selected : (delta > 0 ? 0 : count - 1);
    final next = _highlightIndex == null
        ? start
        : (((_highlightIndex! + delta) % count) + count) % count;
    setState(() => _highlightIndex = next);
    // 高亮行可能在滚动区之外：等这一帧布局完成再把它滚进可视区。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureHighlightVisible();
    });
  }

  void _pickGlassSegment(OptionItem<T> item) {
    // Vendor 1.17.3 reports both tap-down and tap for the same pointer gesture.
    // Preserve live drag selection while committing each value once per gesture.
    if (_glassHasReported && _glassReportedValue == item.value) return;
    _glassHasReported = true;
    _glassReportedValue = item.value;
    _pick(item);
    if (!_glassPointerDown) {
      Future<void>.microtask(() => _glassHasReported = false);
    }
  }

  void _finishGlassPointer() {
    _glassPointerDown = false;
    Future<void>.microtask(() => _glassHasReported = false);
  }

  bool _selected(OptionItem<T> it) =>
      it.value == (_pendingSelection?.value ?? widget.value);

  void _pick(OptionItem<T> it) {
    if (!widget.enabled ||
        _afterClose != null ||
        (widget.expandable && !_expanded)) {
      return;
    }
    if (_selected(it)) {
      if (widget.expandable) _close();
      return;
    }
    if (!widget.expandable) {
      widget.onChanged(it.value);
      return;
    }
    setState(() => _pendingSelection = it);
    final onChanged = widget.onChanged;
    final serial = ++_selectionSerial;
    _afterClose = () {
      if (mounted && serial == _selectionSerial) onChanged(it.value);
    };
    _close();
  }

  @override
  Widget build(BuildContext context) {
    // The active Theme owns the menu material, including live theme changes.
    // 「字体大小的调整不要应用于选项文字」（用户要求）：下拉按钮与分段药丸的宽度
    // 是固定的（设置页 _kMenuWidth = 116），字号一大框内文字就只剩省略号，
    // 而且「选中了什么」本身也会被字号变化搅乱。整棵控件退回到「只跟系统字号」：
    // 系统字体大小设置照旧生效（见 theme/app_text_scale.dart）。
    return withoutAppTextScale(context, Builder(builder: _buildControl));
  }

  Widget _buildControl(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Display a fallback after an async refresh without marking it selected.
    // Picking that first option still needs to replace the stale stored value.
    final current =
        widget.items.where(_selected).firstOrNull ?? widget.items.firstOrNull;
    final triggerColor =
        Theme.of(context).inputDecorationTheme.fillColor ??
        AppDesignTokens.input(scheme.brightness);
    final enabled = widget.enabled && widget.items.isNotEmpty;
    final foreground = enabled
        ? scheme.onSurface
        : scheme.onSurface.withValues(alpha: 0.38);
    final minimumHeight = math.max(
      widget.triggerHeight,
      AppDesignTokens.minimumTouchTarget,
    );
    final triggerDecoration = BoxDecoration(
      color: triggerColor,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
    );

    if (!widget.expandable) {
      return _buildSegments(context, triggerDecoration, minimumHeight);
    }

    // ── 按钮 + 浮层选项列表 ──
    //
    // 展开的选项列表不再用 AnimatedSize 在**行内**撑开（那会把宿主卡片一起撑高），
    // 而是用 OverlayPortal 弹出一层浮层 —— 宿主卡片高度在展开/收起时完全不变。
    // 浮层用 CompositedTransformFollower 绑定触发按钮：滚动时自动跟随，
    // 点浮层外 / Esc / 选中某项都会关闭；下方空间不足时自动向上弹出。
    return Semantics(
      container: true,
      explicitChildNodes: true,
      button: true,
      enabled: enabled,
      focusable: enabled,
      focused: enabled && _triggerFocus.hasFocus,
      expanded: _expanded,
      label: widget.semanticLabel ?? widget.label ?? current?.label,
      value: widget.semanticLabel != null || widget.label != null
          ? current?.label
          : null,
      onTap: enabled ? _toggle : null,
      child: LayoutBuilder(
        builder: (context, cons) {
          final expands = widget.expand && cons.hasBoundedWidth;
          final trigger = CompositedTransformTarget(
            key: _triggerKey,
            link: _link,
            child: OverlayPortal(
              controller: _portal,
              overlayChildBuilder: _buildOverlay,
              child: ExcludeSemantics(
                child: Material(
                  color: Colors.transparent,
                  child: AppControl(
                    key: const ValueKey('app-menu-trigger'),
                    appearance: AppControlAppearance.flat,
                    borderRadius: BorderRadius.circular(12),
                    color: Colors.transparent,
                    pressMotion: true,
                    pressedScale: 0.97,
                    focusNode: _triggerFocus,
                    onFocusChange: (_) {
                      if (mounted) setState(() {});
                    },
                    excludeFromSemantics: true,
                    onTap: widget.enabled && widget.items.isNotEmpty
                        ? _toggle
                        : null,
                    canRequestFocus: widget.enabled && widget.items.isNotEmpty,
                    child: Container(
                      decoration: triggerDecoration,
                      constraints: BoxConstraints(
                        minHeight: minimumHeight,
                        minWidth: isMobilePlatform
                            ? AppDesignTokens.minimumTouchTarget
                            : 0,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: Row(
                        mainAxisSize: expands
                            ? MainAxisSize.max
                            : MainAxisSize.min,
                        children: [
                          if (widget.leadingWidget != null) ...[
                            widget.leadingWidget!,
                            const SizedBox(width: 7),
                          ] else if (widget.leadingIcon != null) ...[
                            AppIcon(
                              widget.leadingIcon,
                              size: 15,
                              color: foreground,
                            ),
                            const SizedBox(width: 7),
                          ],
                          if (widget.label != null) ...[
                            Flexible(
                              child: Text(
                                widget.label!,
                                maxLines: expands ? null : 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: foreground,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          // Compact fields use loose flex so a short value never
                          // inherits empty width from its surrounding settings slot.
                          Flexible(
                            fit: expands ? FlexFit.tight : FlexFit.loose,
                            child: Text(
                              current?.label ?? '',
                              maxLines: widget.wrapTriggerText
                                  ? null
                                  : AppTextScale.systemScaleOf(context) > 1.3
                                  ? math.max(2, widget.triggerMaxLines)
                                  : widget.triggerMaxLines,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight:
                                    current?.fontWeight ?? FontWeight.w400,
                                color: enabled
                                    ? current?.textColor ?? foreground
                                    : foreground,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          KeyedSubtree(
                            key: _sourceIconKey,
                            child: AppIcon(
                              Icons.unfold_more_rounded,
                              key: const ValueKey('app-menu-chevrons'),
                              size: 16,
                              color: enabled
                                  ? scheme.onSurfaceVariant
                                  : foreground,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          return expands
              ? trigger
              : Align(
                  alignment: AlignmentDirectional.centerEnd,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: trigger,
                );
        },
      ),
    );
  }

  Widget _buildSegments(
    BuildContext context,
    BoxDecoration decoration,
    double minimumHeight,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        var widest = 0.0;
        var lineHeight = 0.0;
        for (final item in widget.items) {
          final painter = TextPainter(
            text: TextSpan(
              text: item.label,
              style: const TextStyle(fontSize: 12),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          widest = math.max(
            widest,
            painter.width +
                (item.icon != null || item.leading != null ? 24 : 0),
          );
          lineHeight = math.max(lineHeight, painter.height);
          painter.dispose();
        }
        final fits =
            constraints.hasBoundedWidth &&
            (widest + 24) * widget.items.length + 6 <= constraints.maxWidth;
        final plainOptions = widget.items.every(
          (item) =>
              !item.danger &&
              item.textColor == null &&
              item.fontWeight == null &&
              item.subtitle == null &&
              item.groupLabel == null,
        );
        // The library owns the transient lifted lens for simple short choices.
        // Rich/disabled options and accessibility layouts retain the mature path.
        if (AppSurfaceTheme.of(context).style == 'liquid' &&
            fits &&
            plainOptions &&
            widget.enabled &&
            widget.items.length >= 2 &&
            widget.items.length <= 6 &&
            !MediaQuery.highContrastOf(context) &&
            !MediaQuery.disableAnimationsOf(context)) {
          return Listener(
            onPointerDown: (_) {
              _glassPointerDown = true;
              _glassHasReported = false;
            },
            onPointerUp: (_) => _finishGlassPointer(),
            onPointerCancel: (_) => _finishGlassPointer(),
            child: lg.GlassSegmentedControl(
              height: math.max(minimumHeight, lineHeight + 16),
              borderRadius: AppDesignTokens.controlRadius,
              indicatorBorderRadius: AppDesignTokens.controlRadius - 2,
              backgroundColor: decoration.color,
              indicatorColor: AppControlStyle.surface(
                scheme,
                selected: true,
                glass: true,
              ),
              activeSelectedColor: scheme.onSurface,
              selectedTextStyle: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
              unselectedTextStyle: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
              ),
              selectedIndex: math.max(0, _selectedIndex(widget.items)),
              onSegmentSelected: (index) =>
                  _pickGlassSegment(widget.items[index]),
              segments: [
                for (final item in widget.items)
                  lg.GlassSegment(
                    label: item.label,
                    semanticLabel: item.label,
                    icon:
                        item.leading ??
                        (item.icon == null
                            ? null
                            : AppIcon(item.icon!, size: 16)),
                  ),
              ],
            ),
          );
        }
        return Container(
          constraints: BoxConstraints(minHeight: minimumHeight),
          decoration: decoration,
          padding: const EdgeInsets.all(3),
          child: fits
              ? Row(
                  children: [
                    for (var i = 0; i < widget.items.length; i++) ...[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        child: _pill(context, widget.items[i], compact: true),
                      ),
                    ],
                  ],
                )
              : Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in widget.items)
                      SizedBox(
                        width: math.min(constraints.maxWidth, widest + 24),
                        child: _pill(context, item, compact: true),
                      ),
                  ],
                ),
        );
      },
    );
  }

  /// Explicit menu widths win; otherwise fit all options and the actual trigger.
  /// A short value stays compact while longer options can use a wider panel.
  double _panelWidth(BuildContext overlayContext) {
    final bounds = _menuHorizontalBounds(overlayContext);
    final maxWidth = bounds.$2 - bounds.$1;
    if (widget.menuWidth != null) return widget.menuWidth!.clamp(0, maxWidth);
    final contentWidth = _menuWidthCache.measure(
      overlayContext,
      widget.items,
      selectedIndex: _selectedIndex(widget.items),
    );
    // Trigger width expresses its selected value, not the menu's content.
    // A wide form control must not inflate a short list to a 220px platter.
    final desired = math.max(widget.searchable ? 200.0 : 44.0, contentWidth);
    return math.min(desired, math.min(360.0, maxWidth));
  }

  double _panelDx(BuildContext overlayContext, double panelWidth) {
    final box = _triggerBox;
    if (box == null) return 0;
    final rtl = Directionality.of(overlayContext) == TextDirection.rtl;
    final left =
        box.localToGlobal(Offset.zero).dx +
        (rtl ? box.size.width - panelWidth : 0);
    final bounds = _menuHorizontalBounds(overlayContext);
    return left.clamp(bounds.$1, math.max(bounds.$1, bounds.$2 - panelWidth)) -
        left;
  }

  /// 浮层选项列表：挂在 Overlay 上，因此**不会**撑高宿主卡片。
  /// 短菜单随文字自然增长；长菜单滚动。点面板外 / Esc / 选中某项关闭。
  Widget _buildOverlay(BuildContext overlayContext) {
    final visual = MobileVisualTheme.of(overlayContext);
    final scheme = visual.applyTo(Theme.of(overlayContext)).colorScheme;
    final media = MediaQuery.of(overlayContext);
    final rtl = Directionality.of(overlayContext) == TextDirection.rtl;
    final topStart = rtl ? Alignment.topRight : Alignment.topLeft;
    final bottomStart = rtl ? Alignment.bottomRight : Alignment.bottomLeft;
    final ro = _triggerBox;
    final hasBox = ro is RenderBox && ro.hasSize;
    final triggerSize = hasBox ? ro.size : Size.zero;
    final triggerTop = hasBox ? ro.localToGlobal(Offset.zero).dy : 0.0;
    final triggerBottom = triggerTop + (hasBox ? ro.size.height : 0.0);
    final safeTop = media.padding.top + 8;
    final safeBottom = math.max(
      safeTop,
      media.size.height -
          math.max(media.padding.bottom, media.viewInsets.bottom) -
          8,
    );
    final aboveEnd = (triggerTop - 4).clamp(safeTop, safeBottom);
    final belowStart = (triggerBottom + 4).clamp(safeTop, safeBottom);
    final above = aboveEnd - safeTop;
    final below = safeBottom - belowStart;
    final textScale = MediaQuery.textScalerOf(overlayContext).scale(14) / 14;
    final preferredHeight = _preferredMenuHeight(overlayContext, widget.items);
    final openUp = below < preferredHeight && above > below;
    final maxHeight = math.min(
      widget.items.length <= 8
          ? double.infinity
          : 320.0 * textScale.clamp(1.0, 1.8),
      openUp ? above : below,
    );
    final panelDy = openUp ? aboveEnd - triggerTop : belowStart - triggerBottom;
    final panelWidth = _panelWidth(overlayContext);
    final panelDx = _panelDx(overlayContext, panelWidth);
    final anchorX = hasBox
        ? (rtl ? panelWidth - ro.size.width / 2 : ro.size.width / 2) - panelDx
        : panelWidth / 2;
    final motionAlignment = Alignment(
      (2 * anchorX / panelWidth - 1).clamp(-1.0, 1.0),
      openUp ? 1 : -1,
    );
    final items = _visibleItems;
    // Keep one search field in the same element position when the IME opens.
    // A separate, bounded scroll area prevents tiny viewports from overflowing.
    final searchHeight = math.min(
      maxHeight * 0.6,
      (isMobilePlatform ? 40 : 32) +
          16 * AppTextScale.systemScaleOf(overlayContext),
    );
    final appearance = MediaQuery.highContrastOf(overlayContext)
        ? 'theme'
        : AppSurfaceTheme.of(overlayContext).menuAppearance;
    final menuRadius = _effectiveMenuRadius(
      overlayContext,
      appearance,
      visual.menuRadius,
    );
    final list = Builder(
      builder: (listContext) => _MenuOptionList<T>(
        key: _listKey,
        items: items,
        menuRadius: menuRadius,
        selectedIndex: _selectedIndex(items),
        highlightedIndex: _highlightIndex,
        labelMaxLines: widget.itemLabelMaxLines,
        emptyLabel: widget.emptyLabel ?? '无匹配项',
        onPick: _pick,
      ),
    );
    final tuning = glassTuningOf(overlayContext);
    final gpu = gpuGlassEnabledOf(overlayContext);
    final panel = optionMenuPanel(
      context: overlayContext,
      scheme: scheme,
      appearance: appearance,
      tuning: tuning,
      radius: visual.menuRadius,
      gpuGlass: gpu,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.searchable)
              SizedBox(
                height: searchHeight,
                child: ClipRect(
                  child: SingleChildScrollView(
                    child: _buildSearchField(overlayContext, scheme),
                  ),
                ),
              ),
            Flexible(child: list),
          ],
        ),
      ),
    );
    return Positioned.fill(
      // 浮层挂在 Overlay 上（不在宿主卡片里），同样要退回到「只跟系统字号」，
      // 否则展开后的选项列表字号会和触发按钮对不上。
      // 注意：MediaQuery 必须包在 Stack **里面** —— Positioned 必须是 Overlay
      // 那个 Stack 的直接子节点，中间夹一层会触发 ParentDataWidget 报错。
      child: withoutAppTextScale(
        overlayContext,
        Stack(
          children: [
            // The barrier also handles a second tap on the original anchor,
            // allowing a closing menu to reopen without falling through the page.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final box = _triggerBox;
                  final rect = box == null
                      ? Rect.zero
                      : box.localToGlobal(Offset.zero) & box.size;
                  if (rect.contains(details.globalPosition)) {
                    _toggle();
                  } else {
                    _close();
                  }
                },
                child: const SizedBox.expand(),
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: openUp ? topStart : bottomStart,
              followerAnchor: openUp ? bottomStart : topStart,
              offset: Offset(panelDx, panelDy),
              child: Align(
                alignment: openUp ? bottomStart : topStart,
                child: SizedBox(
                  width: panelWidth,
                  child: Focus(
                    // 搜索模式下焦点归搜索框，这里只负责 Esc / 方向键兜底
                    focusNode: _panelFocus,
                    canRequestFocus: !widget.searchable,
                    autofocus: !widget.searchable,
                    // PC 键盘：↑/↓ 移动高亮、Enter/Space 选中、Esc 关闭
                    onKeyEvent: _onPanelKey,
                    // Transform a stable panel; no opacity layer around its filter.
                    child: AppMenuTransition(
                      animation: _ovCtrl,
                      reduceMotion: _reduceMotion,
                      alignment: motionAlignment,
                      sourceRectForSize: (size) {
                        final source = _sourceRectInTrigger;
                        if (source == null) return Rect.zero;
                        final panelOffset = Offset(
                          (rtl ? triggerSize.width - panelWidth : 0) + panelDx,
                          openUp
                              ? panelDy - size.height
                              : triggerSize.height + panelDy,
                        );
                        return source.shift(-panelOffset);
                      },
                      child: panel,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 浮层内的搜索框（仅条目多的菜单开启）。
  Widget _buildSearchField(BuildContext context, ColorScheme scheme) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: scheme.outlineVariant.withAlpha(90)),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
      child: TextField(
        controller: _searchCtrl,
        focusNode: _searchFocus,
        autofocus: true,
        style: const TextStyle(fontSize: 12.5),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: scheme.onSurface.withValues(alpha: 0.05),
          hintText: widget.searchHint ?? '搜索',
          hintStyle: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          prefixIcon: AppIcon(
            Icons.search_rounded,
            size: 16,
            color: scheme.outline,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 32,
            minHeight: 32,
          ),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除',
                  iconSize: 14,
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints(
                    minWidth: isMobilePlatform ? 44 : 30,
                    minHeight: isMobilePlatform ? 44 : 30,
                  ),
                  onPressed: () {
                    _searchCtrl.clear();
                    _searchChanged('');
                  },
                  icon: AppIcon(Icons.close_rounded, color: scheme.outline),
                ),
          suffixIconConstraints: BoxConstraints(
            minWidth: isMobilePlatform ? 44 : 30,
            minHeight: isMobilePlatform ? 44 : 30,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 8,
          ),
          border: border,
          enabledBorder: border,
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: scheme.primary.withAlpha(140)),
          ),
        ),
        onChanged: _searchChanged,
        onSubmitted: (_) {
          // 收起后（Esc / 点遮罩 / 选中项）迟到的 IME 提交不应再改配置：
          // 此时 _query 已被清空，_visibleItems 是全量列表，会误选第一项。
          if (!_expanded) return;
          final items = _visibleItems;
          if (items.isEmpty) return;
          final index = _highlightIndex;
          // Opening a searchable menu and submitting without navigation must
          // preserve its selected item, just like the non-search keyboard path.
          final fallback = _selectedIndex(items);
          _pick(
            items[(index == null || index < 0 || index >= items.length)
                ? (fallback >= 0 ? fallback : 0)
                : index],
          );
        },
      ),
    );
  }

  /// 行内药丸（bar 模式条目）
  Widget _pill(BuildContext context, OptionItem<T> it, {bool compact = false}) {
    final scheme = Theme.of(context).colorScheme;
    final sel = _selected(it);
    final weight =
        Theme.of(context).textTheme.bodyMedium?.fontWeight ?? FontWeight.w400;
    return MergeSemantics(
      child: Semantics(
        selected: sel,
        enabled: widget.enabled,
        inMutuallyExclusiveGroup: true,
        button: true,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            AppControl(
              appearance: AppControlAppearance.flat,
              borderRadius: BorderRadius.circular(10),
              color: sel
                  ? AppControlStyle.surface(
                      scheme,
                      selected: true,
                      glass: AppSurfaceTheme.of(context).isTranslucent,
                    )
                  : Colors.transparent,
              selected: sel,
              onTap: widget.enabled ? () => _pick(it) : null,
              canRequestFocus: widget.enabled,
              child: Container(
                constraints: BoxConstraints(
                  minHeight: isMobilePlatform
                      ? AppDesignTokens.minimumTouchTarget
                      : AppDesignTokens.minimumPointerTarget,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 6 : 10,
                  vertical: compact ? 5 : 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (it.leading != null) ...[
                      it.leading!,
                      const SizedBox(width: 4),
                    ] else
                      AnimatedSwitcher(
                        key: ValueKey(MediaQuery.disableAnimationsOf(context)),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        transitionBuilder: (child, anim) =>
                            FadeTransition(opacity: anim, child: child),
                        child: it.icon == null
                            ? const SizedBox.shrink()
                            : AppIcon(
                                it.icon,
                                key: ValueKey(
                                  it.value.toString() + sel.toString(),
                                ),
                                size: 14,
                                color: sel
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                              ),
                      ),
                    if (it.icon != null) const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        it.label,
                        softWrap: true,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: sel
                              ? FontWeight.values[(weight.value ~/ 100).clamp(
                                  0,
                                  8,
                                )]
                              : weight,
                          color: !widget.enabled
                              ? scheme.onSurface.withValues(alpha: 0.38)
                              : sel
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 图标触发的「动作菜单」按钮 —— 替代 PopupMenuButton。
///
/// 为什么不用 PopupMenuButton：系统菜单是「瞬间弹出 + 直角 + 阴影」，在玻璃主题
/// 里显得古老（用户反馈「单个模型右边的更多选项展开样式仍旧过于古老」）。
/// Shares the popup selection menu material, anchored reveal and danger color.
///
/// 用法示例（伪代码）：
///   ScaleMenuButton（泛型 T）(
///     icon: Icons.more_vert,
///     tooltip: '更多操作',
///     items: [OptionItem(Action.use, '设为当前模型'), ...],
///     onSelected: (a) => handle(a),
///   )
class ScaleMenuButton<T> extends StatefulWidget {
  final IconData icon;
  final String? tooltip;
  final double iconSize;

  /// 触发按钮边长（默认 30，与 IconButton 视觉一致）。
  final double size;
  final List<OptionItem<T>> items;
  final ValueChanged<T> onSelected;

  /// 浮层宽度（null = 按内容测量，受视口约束）。
  final double? menuWidth;
  final EdgeInsetsGeometry padding;

  const ScaleMenuButton({
    super.key,
    required this.icon,
    required this.items,
    required this.onSelected,
    this.tooltip,
    this.iconSize = 18,
    this.size = 30,
    this.menuWidth,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<ScaleMenuButton<T>> createState() => _ScaleMenuButtonState<T>();
}

class _ScaleMenuButtonState<T> extends State<ScaleMenuButton<T>>
    with SingleTickerProviderStateMixin {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final _menuWidthCache = _MenuWidthCache<T>();
  final GlobalKey _triggerKey = GlobalKey();
  final GlobalKey _sourceIconKey = GlobalKey();
  Rect? _sourceRectInTrigger;
  bool _expanded = false;
  bool _reduceMotion = false;

  /// 键盘高亮行下标（null = 还没开始键盘导航）。
  ///
  /// 被替换掉的 PopupMenuButton 支持 Esc / ↑↓ / Enter；这里补齐同样的能力，
  /// 否则键盘用户在菜单打开后只能靠鼠标点空白处关闭。
  int? _highlightIndex;
  late final AnimationController _ctrl;

  final _triggerFocus = FocusNode(debugLabel: 'Action menu trigger');
  final _panelFocus = FocusNode(debugLabel: 'Action menu choices');

  VoidCallback? _afterClose;
  int _selectionSerial = 0;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: AppMenuMotion.openDuration,
      reverseDuration: AppMenuMotion.closeDuration,
    );

    _ctrl.addListener(_onMountTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        lg.GlassAccessibilityData.of(context).reduceMotion;
    if (_reduceMotion) {
      _ctrl.value = _expanded ? 1 : 0;
      if (!_expanded && _portal.isShowing) _finishClose();
    }
  }

  void _onMountTick() {
    if (_ctrl.value == 0 && !_expanded) _finishClose();
  }

  void _finishClose() {
    _invokeMenuCallback(context, () {
      if (!mounted || _expanded || _ctrl.value != 0 || !_portal.isShowing) {
        return;
      }
      if (_portal.isShowing) _portal.hide();
      _triggerFocus.requestFocus();
      final afterClose = _afterClose;
      _afterClose = null;
      afterClose?.call();
    });
  }

  void _select(OptionItem<T> item) {
    // The portal stays mounted while closing; cancellation ends interaction now.
    if (!_expanded || _afterClose != null) return;
    final onSelected = widget.onSelected;
    final serial = ++_selectionSerial;
    _afterClose = () {
      if (mounted && serial == _selectionSerial) onSelected(item.value);
    };
    _close();
  }

  @override
  void didUpdateWidget(covariant ScaleMenuButton<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameOptionItems(oldWidget.items, widget.items)) {
      _highlightIndex = null;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _panelFocus.dispose();
    _triggerFocus.dispose();
    super.dispose();
  }

  void _open() {
    if (_afterClose != null || widget.items.isEmpty) return;
    // Read the icon/trigger relationship while handling the tap, not from the
    // render surface layout callback below.
    final triggerContext = _triggerKey.currentContext;
    final triggerObject = triggerContext?.findRenderObject();
    _sourceRectInTrigger =
        appMenuRectInAncestorOf(
          _sourceIconKey.currentContext,
          triggerContext,
        ) ??
        (triggerObject is RenderBox && triggerObject.hasSize
            ? Offset.zero & triggerObject.size
            : null);
    _portal.show();
    setState(() {
      _expanded = true;
      // 不预置高亮：打开就「框住」第一行会被误读为已选中
      // （用户反馈「选择框默认框住第一个」）。↑/↓ 才显示高亮。
      _highlightIndex = null;
    });
    if (_reduceMotion) {
      _ctrl.value = 1;
    } else {
      _ctrl.forward();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _expanded) _panelFocus.requestFocus();
    });
  }

  /// PC 键盘：Esc 关闭、↑/↓ 移动高亮、Enter/Space 选中。
  KeyEventResult _onPanelKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final count = widget.items.length;
      if (count == 0) return KeyEventResult.handled;
      final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      final next = _highlightIndex == null
          ? (delta > 0 ? 0 : count - 1)
          : (((_highlightIndex! + delta) % count) + count) % count;
      setState(() => _highlightIndex = next);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      final index = _highlightIndex;
      if (index == null || index < 0 || index >= widget.items.length) {
        return KeyEventResult.handled;
      }
      _select(widget.items[index]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _close() {
    if (!mounted) return;
    if (_expanded || _highlightIndex != null) {
      setState(() {
        _expanded = false;
        _highlightIndex = null;
      });
    }
    if (!_portal.isShowing) return;
    if (_reduceMotion || _ctrl.isDismissed) {
      _ctrl.value = 0;
      _finishClose();
      return;
    }
    _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return withoutAppTextScale(
      context,
      CompositedTransformTarget(
        key: _triggerKey,
        link: _link,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: _buildOverlay,
          child: Tooltip(
            message:
                widget.tooltip ??
                (Localizations.localeOf(context).languageCode == 'zh'
                    ? '更多操作'
                    : 'More actions'),
            waitDuration: const Duration(milliseconds: 500),
            child: AppControl(
              appearance: AppControlAppearance.flat,
              borderRadius: BorderRadius.circular(widget.size / 2),
              focusNode: _triggerFocus,
              pressMotion: true,
              onTap: widget.items.isEmpty ? null : (_expanded ? _close : _open),
              canRequestFocus: widget.items.isNotEmpty,
              child: Padding(
                padding: widget.padding,
                child: SizedBox(
                  width: math.max(widget.size, isMobilePlatform ? 44 : 28),
                  height: math.max(widget.size, isMobilePlatform ? 44 : 28),
                  child: Center(
                    child: AppIcon(
                      widget.icon,
                      key: _sourceIconKey,
                      size: widget.iconSize,
                      color: _expanded
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  double _panelDx(BuildContext overlayContext, double panelWidth) {
    final ro = context.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize) return 0;
    final rtl = Directionality.of(overlayContext) == TextDirection.rtl;
    final left =
        ro.localToGlobal(Offset.zero).dx +
        (rtl ? 0 : ro.size.width - panelWidth);
    final bounds = _menuHorizontalBounds(overlayContext);
    return left.clamp(bounds.$1, math.max(bounds.$1, bounds.$2 - panelWidth)) -
        left;
  }

  Widget _buildOverlay(BuildContext overlayContext) {
    final visual = MobileVisualTheme.of(overlayContext);
    final scheme = visual.applyTo(Theme.of(overlayContext)).colorScheme;
    final media = MediaQuery.of(overlayContext);
    final rtl = Directionality.of(overlayContext) == TextDirection.rtl;
    final topEnd = rtl ? Alignment.topLeft : Alignment.topRight;
    final bottomEnd = rtl ? Alignment.bottomLeft : Alignment.bottomRight;
    final bounds = _menuHorizontalBounds(overlayContext);
    final width = math.min(
      widget.menuWidth ??
          math.min(
            360.0,
            _menuWidthCache.measure(
              overlayContext,
              widget.items,
              selectionMenu: false,
            ),
          ),
      bounds.$2 - bounds.$1,
    );
    final ro = context.findRenderObject();
    final hasBox = ro is RenderBox && ro.hasSize;
    final triggerSize = hasBox ? ro.size : Size.zero;
    final triggerTop = hasBox ? ro.localToGlobal(Offset.zero).dy : 0.0;
    final triggerBottom = triggerTop + (hasBox ? ro.size.height : 0.0);
    final safeTop = media.padding.top + 8;
    final safeBottom = math.max(
      safeTop,
      media.size.height -
          math.max(media.padding.bottom, media.viewInsets.bottom) -
          8,
    );
    final aboveEnd = (triggerTop - 4).clamp(safeTop, safeBottom);
    final belowStart = (triggerBottom + 4).clamp(safeTop, safeBottom);
    final above = aboveEnd - safeTop;
    final below = safeBottom - belowStart;
    final textScale = MediaQuery.textScalerOf(overlayContext).scale(14) / 14;
    final preferredHeight = _preferredMenuHeight(overlayContext, widget.items);
    final openUp = below < preferredHeight && above > below;
    final maxHeight = math.min(
      widget.items.length <= 8
          ? double.infinity
          : 320.0 * textScale.clamp(1.0, 1.8),
      openUp ? above : below,
    );
    final panelDy = openUp ? aboveEnd - triggerTop : belowStart - triggerBottom;
    final panelDx = _panelDx(overlayContext, width);
    final anchorX = hasBox
        ? (rtl ? ro.size.width / 2 : width - ro.size.width / 2) - panelDx
        : width / 2;
    final motionAlignment = Alignment(
      (2 * anchorX / width - 1).clamp(-1.0, 1.0),
      openUp ? 1 : -1,
    );
    final tuning = glassTuningOf(overlayContext);
    final appearance = MediaQuery.highContrastOf(overlayContext)
        ? 'theme'
        : AppSurfaceTheme.of(overlayContext).menuAppearance;
    final gpu = gpuGlassEnabledOf(overlayContext);
    final panel = optionMenuPanel(
      context: overlayContext,
      scheme: scheme,
      tuning: tuning,
      radius: visual.menuRadius,
      appearance: appearance,
      gpuGlass: gpu,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: _MenuOptionList<T>(
          items: widget.items,
          selectionMenu: false,
          menuRadius: _effectiveMenuRadius(
            overlayContext,
            appearance,
            visual.menuRadius,
          ),
          highlightedIndex: _highlightIndex,
          onPick: _select,
        ),
      ),
    );
    return Positioned.fill(
      child: withoutAppTextScale(
        overlayContext,
        Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final box = context.findRenderObject();
                  final rect = box is RenderBox && box.hasSize
                      ? box.localToGlobal(Offset.zero) & box.size
                      : Rect.zero;
                  if (rect.contains(details.globalPosition)) {
                    _expanded ? _close() : _open();
                  } else {
                    _close();
                  }
                },
                child: const SizedBox.expand(),
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: openUp ? topEnd : bottomEnd,
              followerAnchor: openUp ? bottomEnd : topEnd,
              offset: Offset(panelDx, panelDy),
              child: Align(
                alignment: openUp ? bottomEnd : topEnd,
                child: SizedBox(
                  width: width,
                  // Glass stays live beneath the shared anchored reveal.
                  child: AppMenuTransition(
                    animation: _ctrl,
                    reduceMotion: _reduceMotion,
                    alignment: motionAlignment,
                    sourceRectForSize: (size) {
                      final source = _sourceRectInTrigger;
                      if (source == null) return Rect.zero;
                      final panelOffset = Offset(
                        (rtl ? 0 : triggerSize.width - width) + panelDx,
                        openUp
                            ? panelDy - size.height
                            : triggerSize.height + panelDy,
                      );
                      return source.shift(-panelOffset);
                    },
                    child: Focus(
                      focusNode: _panelFocus,
                      autofocus: true,
                      onKeyEvent: _onPanelKey,
                      child: panel,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
