import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../services/ai_prompt.dart';
import '../services/ai_settings_validation.dart';
import '../theme/app_control_size.dart';
import '../theme/app_control_style.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/app_strings.dart';
import '../theme/settings_typography.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_animated_size.dart';
import '../widgets/app_card.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_search_field.dart';
import '../widgets/app_slider.dart';
import '../widgets/brand_logo.dart';
import '../widgets/glass_panel.dart';
import '../widgets/liquid_glass_mobile_nav.dart';
import '../widgets/liquid_modality_pills.dart';
import '../widgets/masonry_grid.dart';
import '../widgets/mobile_glass_pill.dart';
import '../widgets/mobile_top_bar.dart';
import '../widgets/mobile_ui.dart';
import '../widgets/model_editor_sheet.dart';
import '../widgets/option_menu_bar.dart';
import '../widgets/toast.dart';
import '../widgets/wallpaper_background.dart';
import '../widgets/window_chrome.dart';
import 'settings_page.dart'
    show applyProfilePreset, fetchAiBalance, listAiModels, pingAi;

/// 询问模式下可选「无需确认」的操作内部 key —— 与桌面端一致。
///
/// 只存 key，显示名在 build 时按当前语言取：此前常量里固化了中文显示名，
/// 英文界面下这几个 chip 仍是中文（与主设置语言不符）。
const _askSkipKeys = <String>[
  'save',
  'undo_redo',
  'error_check',
  'clear_all',
  'tools',
];

/// 无需确认的操作 key → 当前语言下的显示名。
String _askSkipLabel(String key, bool isZh) => switch (key) {
  'save' => isZh ? '保存' : 'Save',
  'undo_redo' => isZh ? '撤销/重做' : 'Undo/Redo',
  'error_check' => isZh ? '错误检查' : 'Error Check',
  'clear_all' => isZh ? '清空画布' : 'Clear Canvas',
  'tools' => isZh ? '工具执行' : 'Run Tools',
  // 未知 key（如后端新增）直接显示 key，避免出现空白 chip
  _ => key,
};

/// 提供商图标 / 品牌色的统一映射。
///
/// 品牌色只作为图标块的点缀：块本身仍用主题的玻璃/表面色，因此切主题、
/// 切亮暗时不会出现「一整块固定绿色贴在深色界面上」的割裂感。
class _ProviderLook {
  final IconData icon;
  final Color color;
  const _ProviderLook(this.icon, this.color);
}

_ProviderLook _providerLook(AiProfile p, ColorScheme scheme) {
  final key = '${p.name} ${p.provider}'.toLowerCase();
  if (key.contains('anthropic') || key.contains('claude')) {
    return const _ProviderLook(
      Icons.psychology_alt_outlined,
      Color(0xFFD97757),
    );
  }
  if (key.contains('deepseek')) {
    return const _ProviderLook(Icons.waves, Color(0xFF5B7CFF));
  }
  if (key.contains('ollama')) {
    return const _ProviderLook(Icons.dns_outlined, Color(0xFF9A7BFF));
  }
  if (key.contains('google') || key.contains('gemini')) {
    return const _ProviderLook(Icons.auto_awesome, Color(0xFF4285F4));
  }
  if (key.contains('openai') || key.contains('gpt')) {
    return const _ProviderLook(Icons.blur_on, Color(0xFF10A37F));
  }
  return _ProviderLook(Icons.view_in_ar_outlined, scheme.tertiary);
}

bool _useMobileAiLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 700;

// Desktop chrome must also respect the app's mobile platform abstraction so
// mobile previews and tests use the same edge-to-edge viewport as real phones.
Widget _aiSettingsChrome({required Widget child}) =>
    isMobilePlatform ? child : WindowChrome(child: child);

/// 提供商下所有模型 id（去重，含当前选中的 [AiProfile.model]）。
List<String> _allModelIds(AiProfile p) {
  final ids = <String>[];
  final seen = <String>{};
  void add(String id) {
    final v = id.trim();
    if (v.isEmpty) return;
    if (!seen.add(v.toLowerCase())) return;
    ids.add(v);
  }

  for (final m in p.models) {
    add(m.id);
  }
  add(p.model);
  return ids;
}

int _modelCount(AiProfile p) => _allModelIds(p).length;

/// 搜索归一化：忽略空格、连字符、点、下划线、冒号与斜杠。
///
/// 设计稿里输入 "gpt4" 能命中 "GPT-4o"、"claude35" 能命中
/// "claude-3.5-sonnet" —— 用户不会严格复刻模型 id 的分隔符。
String _normSearch(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[ \-_.:/]+'), '');

bool _providerMatches(AiProfile p, String query) {
  final q = _normSearch(query.trim());
  if (q.isEmpty) return true;
  if (_normSearch(p.name).contains(q)) return true;
  if (_normSearch(p.group).contains(q)) return true;
  if (_normSearch(p.provider).contains(q)) return true;
  if (_normSearch(p.apiUrl).contains(q)) return true;
  if (_normSearch(p.model).contains(q)) return true;
  for (final m in p.models) {
    if (_normSearch(m.id).contains(q)) return true;
    for (final cap in m.capabilities) {
      if (_normSearch(cap).contains(q)) return true;
    }
  }
  return false;
}

/// 搜索时显示在卡片底部的模型 chip：优先展示命中关键词的模型，
/// 只命中提供商名称时退化为前 3 个模型。
List<String> _chipModels(AiProfile p, String query) {
  final q = _normSearch(query.trim());
  if (q.isEmpty) return const [];
  final all = _allModelIds(p);
  final hits = [
    for (final id in all)
      if (_normSearch(id).contains(q)) id,
  ];
  final picked = hits.isNotEmpty ? hits : all;
  return picked.take(3).toList();
}

/// PC 与移动端共用的「MCP / AI」设置内容。
///
/// 结构：
/// - 首屏「服务」卡：AI 助手 / MCP 服务两个总开关（选项行）+ 统计；
/// - 玻璃搜索胶囊：支持名称 / 模型搜索，带筛选、清空、加载态与无结果态；
/// - 提供商卡片列表 + 添加提供商（全部走 AppCard，跟随全局卡片玻璃）；
/// - MCP 服务 / 权限 / 高级设置（搜索态下自动收起，专注结果）。
Widget aiSettingsContent(BuildContext ctx, AppState state) {
  return LayoutBuilder(
    builder: (context, constraints) => Consumer<AppState>(
      builder: (context, state, _) => constraints.maxWidth >= 700
          ? _DesktopAiSettingsOverview(state: state)
          : _MobileAiSettingsOverview(state: state),
    ),
  );
}

/// PC 端「MCP / AI」总览（设置 → AI / MCP 的桌面布局）。
///
/// 设计目标：与 PC 设置页同一套设计语言 —— AppCard 玻璃卡 + 12/14px 间距 +
/// 1180 宽度上限，而不是把移动端卡片上下堆叠后放大。结构：
///
///  * 不再有顶部状态带与统计 chips：AI 总开关在右栏服务卡头，MCP 开关在
///    唯一的 MCP 卡头，提供商 / 模型数量由「提供商管理」卡自身表达；
///  * 主区左：「提供商管理」——响应式 2 列卡网格（名称 / provider / 模型数 /
///    启用状态 / 「当前」徽标，点卡直达详情），带「管理」「添加提供商」入口；
///  * 主区右：AI 助手服务卡 / MCP 服务卡 / 权限 / 高级设置（宽度 < 900 时
///    下移成单列）。
///
/// 功能区一个不少：AI 开关、MCP 开关、提供商列表与添加入口、权限四项、
/// MCP 端口/地址/应用/令牌/两个开关、高级设置入口全部保留。
class _DesktopAiSettingsOverview extends StatelessWidget {
  final AppState state;

  const _DesktopAiSettingsOverview({required this.state});

  @override
  Widget build(BuildContext context) {
    final cfg = state.config;
    final s = AppStrings.of(cfg.language);
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final providerPanel = _DesktopProviderManagementPanel(
          state: state,
          cfg: cfg,
          s: s,
          scheme: scheme,
        );
        // flush: true —— 两列布局的间距由本页控制，分组卡不再各加 12px
        // 横向内缩（否则右栏会比左栏窄一圈，出现「手机卡片放大」的错位感）。
        final sideRail = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // AI 总开关放在右栏最上方：与主设置界面同款的选项行，
            // 不再是两颗并排的大块按钮。
            _AiServiceOptionsCard(
              cfg: cfg,
              s: s,
              state: state,
              scheme: scheme,
              flush: true,
            ),
            const SizedBox(height: 12),
            _McpSection(
              cfg: cfg,
              s: s,
              state: state,
              scheme: scheme,
              flush: true,
            ),
            const SizedBox(height: 12),
            _PermissionsSection(cfg: cfg, s: s, state: state, flush: true),
            const SizedBox(height: 12),
            _AdvancedSection(cfg: cfg, s: s, scheme: scheme, flush: true),
          ],
        );

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: providerPanel),
                        const SizedBox(width: 14),
                        Expanded(flex: 2, child: sideRail),
                      ],
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        providerPanel,
                        const SizedBox(height: 14),
                        sideRail,
                      ],
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// PC 端「提供商管理」面板：标题 + 管理 / 添加入口 + 响应式提供商卡网格。
class _DesktopProviderManagementPanel extends StatelessWidget {
  final AppState state;
  final AppConfig cfg;
  final AppStrings s;
  final ColorScheme scheme;

  const _DesktopProviderManagementPanel({
    required this.state,
    required this.cfg,
    required this.s,
    required this.scheme,
  });

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(allowSnapshotting: false, builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final profiles = cfg.aiProfiles;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 面板约 685px 宽时 2 列（每列 ~337）；被拖窄到 560 以下退单列。
        final columns = constraints.maxWidth >= 560 ? 2 : 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 0, 10),
              child: LayoutBuilder(
                builder: (context, headerConstraints) => OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.start,
                  spacing: 12,
                  overflowSpacing: 10,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: headerConstraints.maxWidth,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(
                            Icons.hub_outlined,
                            size: 16,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.aiProviders,
                                  style: TextStyle(
                                    fontSize: 15,
                                    height: 1.2,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  s.aiProvidersSubtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: headerConstraints.maxWidth,
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _AiGlassActionButton(
                            key: const ValueKey('desktop_manage_providers'),
                            size: AppControlSize.regular,
                            icon: Icons.list_alt_outlined,
                            label: s.isZh ? '管理' : 'Manage',
                            onTap: () => _push(
                              context,
                              MobileAiProvidersPage(state: state),
                            ),
                          ),
                          _AiGlassActionButton(
                            key: const ValueKey('desktop_add_provider'),
                            size: AppControlSize.regular,
                            icon: Icons.add,
                            label: s.aiNewProvider,
                            onTap: () => _push(
                              context,
                              const MobileAiProviderDetailPage(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (profiles.isEmpty)
              AppCard(
                style: cfg.cardStyle,
                radius: 16,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 22, 16, 22),
                  child: Column(
                    children: [
                      AppIcon(
                        Icons.auto_awesome_outlined,
                        size: 28,
                        color: scheme.primary,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        s.aiNoProvidersHint,
                        textAlign: TextAlign.center,
                        style: SettingsTypography.description.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              MasonryGrid(
                columns: columns,
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final profile in profiles)
                    _DesktopProviderTile(
                      key: ValueKey('desktop_provider_${profile.id}'),
                      cardStyle: cfg.cardStyle,
                      s: s,
                      scheme: scheme,
                      isDark: isDark,
                      profile: profile,
                      active: profile.id == cfg.activeAiProfileId,
                      onTap: () => _push(
                        context,
                        MobileAiProviderDetailPage(profileId: profile.id),
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// PC 端提供商卡：名称 / provider · 模型数 / 启用状态 / 「当前」徽标。
class _DesktopProviderTile extends StatelessWidget {
  final String cardStyle;
  final AppStrings s;
  final ColorScheme scheme;
  final bool isDark;
  final AiProfile profile;
  final bool active;
  final VoidCallback onTap;

  const _DesktopProviderTile({
    super.key,
    required this.cardStyle,
    required this.s,
    required this.scheme,
    required this.isDark,
    required this.profile,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final modelCount = _modelCount(profile);
    final providerLabel = profile.provider.isEmpty
        ? (s.isZh ? '未指定' : 'Unknown')
        : profile.provider;
    final meta = profile.group.isEmpty
        ? '$providerLabel · ${s.aiModelCount(modelCount)}'
        : '$providerLabel · ${s.aiModelCount(modelCount)} · ${profile.group}';
    return AppCard(
      style: cardStyle,
      radius: 16,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
        child: Row(
          children: [
            _ProviderIconTile(
              profile: profile,
              scheme: scheme,
              isDark: isDark,
              size: 38,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          profile.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      if (active) ...[
                        const SizedBox(width: 6),
                        _CurrentBadge(
                          label: s.aiProviderCurrent,
                          scheme: scheme,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            _AiStatusPill(enabled: profile.enabled, s: s, scheme: scheme),
            AppIcon(Icons.chevron_right, size: 18, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

/// 「MCP / AI」一级页：提供商只保留一个入口，点进去才是提供商列表二级页。
class MobileAiProvidersPage extends StatelessWidget {
  final AppState state;

  const MobileAiProvidersPage({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(state.config.language);
    final desktop = !isMobilePlatform;
    // 移动端沉浸式骨架：药丸顶栏浮在列表上，条目可滑到顶栏底下
    // （列表顶部留白见 _MobileAiSettingsView 内的 insetOf）。
    // 桌面端保持原 Column + _DesktopProviderHeader 布局。
    //
    // ⚠️ 沉浸分支不套 SafeArea：MobileSubPageTopBar 自己处理状态栏
    // （safeTop + barInsetTop），insetOf 与顶栏读同一个 padding.top，两边
    // 口径一致；若把沉浸分支放进 SafeArea 再从外面取 insetOf，会多算一条
    // 状态栏（见 ImmersiveTopBar.insetOf 注释）。
    final Widget page = Scaffold(
      backgroundColor: Colors.transparent,
      body: desktop
          ? SafeArea(
              bottom: false,
              child: Column(
                children: [
                  _DesktopProviderHeader(
                    title: s.aiProviders,
                    subtitle: s.aiProvidersSubtitle,
                    onBack: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    // 移动端不在这里套滚动：_MobileAiSettingsView 自己返回
                    // Stack(ListView + 底部悬浮搜索药丸)，这样药丸才能真正贴在屏幕
                    // 角落，而不是当成列表子项被一起滚走。
                    // PC 端保持原样（一整列卡片，由外层统一滚动）。
                    //
                    // 内容是否自带滚动必须与 _MobileAiSettingsView 的 900 宽度
                    // 分支一致；顶栏宽窄独立使用主界面的共享断点。
                    child:
                        (!isMobilePlatform &&
                            MediaQuery.sizeOf(context).width >= 900)
                        ? SingleChildScrollView(
                            child: Center(
                              child: ConstrainedBox(
                                // 与 PC 设置页 / AI 总览仪表盘同一宽度上限，避免宽屏下
                                // 页面像「手机版放大」一样被拉满。
                                constraints: const BoxConstraints(
                                  maxWidth: 1180,
                                ),
                                child: _MobileAiSettingsView(state: state),
                              ),
                            ),
                          )
                        : _MobileAiSettingsView(state: state),
                  ),
                ],
              ),
            )
          : ImmersiveTopBar(
              bar: MobileSubPageTopBar(
                title: Text(s.aiProviders),
                onBack: () => Navigator.of(context).maybePop(),
              ),
              child: _MobileAiSettingsView(
                state: state,
                topInset: ImmersiveTopBar.insetOf(context) + 4,
              ),
            ),
    );
    // 壁纸 → WindowChrome（Linux 36px 玻璃 CSD）→ Scaffold；非 Linux no-op。
    return withWallpaper(context, _aiSettingsChrome(child: page));
  }
}

class _DesktopProviderHeader extends StatelessWidget {
  final String title;

  /// 标题下的说明行（PC 端标题栏补一句上下文，与设置页顶栏的层级一致）。
  final String? subtitle;
  final VoidCallback onBack;
  final List<Widget> actions;
  final List<Widget>? compactActions;
  final int inlineActionLimit;

  const _DesktopProviderHeader({
    required this.title,
    this.subtitle,
    required this.onBack,
    this.actions = const [],
    this.compactActions,
    this.inlineActionLimit = 1,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AdaptiveTopBar(
      compactBuilder: (_) => MobileSubPageTopBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        onBack: onBack,
        inlineActionLimit: inlineActionLimit,
        actions: compactActions ?? actions,
      ),
      expandedBuilder: (context) => GlassTopBar(
        height: subtitle == null
            ? GlassTopBar.defaultHeight
            : (MediaQuery.textScalerOf(context).scale(15.5 + 11.5) * 1.4 + 8)
                  .clamp(GlassTopBar.defaultHeight, double.infinity),
        title: Row(
          children: [
            IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: onBack,
              icon: const AppIcon(Icons.arrow_back),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15.5, height: 1.4),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        fontWeight: FontWeight.w400,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: actions,
      ),
    );
  }
}

class _MobileAiSettingsOverview extends StatelessWidget {
  final AppState state;

  const _MobileAiSettingsOverview({required this.state});

  @override
  Widget build(BuildContext context) {
    final cfg = state.config;
    final s = AppStrings.of(cfg.language);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AiSectionCard(
            cardStyle: cfg.cardStyle,
            horizontalInset: 0,
            icon: Icons.auto_awesome_outlined,
            title: s.isZh ? 'AI 助手' : 'AI assistant',
            children: [
              _AiToggleRow(
                key: const ValueKey('ai_enabled_toggle'),
                label: s.isZh ? '启用 AI 助手' : 'Enable AI assistant',
                desc: s.isZh
                    ? '在画布中对话、生成与调用工具'
                    : 'Chat, generate graphs and use tools on the canvas',
                value: cfg.aiEnabled,
                onChanged: (value) =>
                    state.updateConfig((config) => config..aiEnabled = value),
              ),
              const Divider(height: 1),
              _AiNavRow(
                icon: Icons.hub_outlined,
                label: s.aiProviders,
                value: cfg.aiProfiles.isEmpty
                    ? s.aiNoProviders
                    : s.aiModelCount(
                        cfg.aiProfiles.fold<int>(
                          0,
                          (sum, profile) => sum + _modelCount(profile),
                        ),
                      ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    allowSnapshotting: false,
                    builder: (_) => MobileAiProvidersPage(state: state),
                  ),
                ),
              ),
              const Divider(height: 1),
              _AiNavRow(
                icon: Icons.tune,
                label: s.aiAdvanced,
                value: s.isZh
                    ? '生成、会话与提示词'
                    : 'Generation, conversations and prompts',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    allowSnapshotting: false,
                    builder: (_) => const MobileAiAdvancedPage(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _PermissionsSection(cfg: cfg, s: s, state: state, flush: true),
          const SizedBox(height: 16),
          _McpSection(
            cfg: cfg,
            s: s,
            state: state,
            scheme: scheme,
            flush: true,
          ),
        ],
      ),
    );
  }
}

class _MobileAiSettingsView extends StatefulWidget {
  final AppState state;

  /// 沉浸式顶栏预留高度（含状态栏）：移动端条目要能滑到药丸顶栏底下，
  /// 列表顶部得先让出这一截（否则首屏第一张卡被药丸压住）。
  /// 桌面 / 无沉浸布局传 0（默认）。
  final double topInset;
  const _MobileAiSettingsView({required this.state, this.topInset = 0});

  @override
  State<_MobileAiSettingsView> createState() => _MobileAiSettingsViewState();
}

class _MobileAiSettingsViewState extends State<_MobileAiSettingsView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'ai_provider_search');
  Timer? _debounce;
  String _query = '';
  bool _searching = false;
  bool _enabledOnly = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    final query = value.trim();
    _debounce?.cancel();
    if (query.isEmpty) {
      // 无条件重建：清空 / 删除到空时哪怕查询本来就是空的，
      // 也要让搜索框右侧的「清空」按钮及时切回「筛选」。
      setState(() {
        _query = '';
        _searching = false;
      });
      return;
    }
    // 本地过滤也保留一个很短的去抖延迟：
    // 1) 连续输入时只处理最后一次，避免每个字符都重建整张提供商列表；
    // 2) 这段极短的时间正好把「正在搜索中…」的加载态呈现出来，
    //    与设计稿的搜索状态一致（而不是一闪而过的空帧）。
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      setState(() {
        _query = query;
        _searching = false;
      });
    });
  }

  void _clearSearch({bool unfocus = false}) {
    _debounce?.cancel();
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _searching = false;
    });
    if (unfocus) _searchFocus.unfocus();
  }

  /// 打开提供商详情。**await + setState**：详情页里可能改名、开关启用、
  /// 增删模型，返回后本页若不强刷，卡片上还是打开前的旧文案（本页没有
  /// Consumer 包裹，不会自己跟着 AppState 重建）。
  Future<void> _openProvider(AiProfile p) async {
    _searchFocus.unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => MobileAiProviderDetailPage(profileId: p.id),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openNewProvider() async {
    _searchFocus.unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => const MobileAiProviderDetailPage(),
      ),
    );
    if (mounted) setState(() {});
  }

  List<AiProfile> _visibleProviders(String query) {
    final cfg = widget.state.config;
    final list = cfg.aiProfiles.where((p) {
      if (_enabledOnly && !p.enabled) return false;
      return _providerMatches(p, query);
    }).toList();
    list.sort((a, b) {
      int rank(AiProfile p) =>
          p.id == cfg.activeAiProfileId ? 0 : (p.enabled ? 1 : 2);
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  /// PC 端提供商列表：工具栏（搜索 / 仅启用 / 添加提供商）+ 响应式 2~3 列网格。
  ///
  /// 复用移动端同一批组件（_AiSearchBar / _AiProviderCard / _AiAddProviderCard /
  /// _AiEmptyState），只改排布密度与入口位置：移动端仍是「服务卡 + 单列列表」。
  Widget _buildDesktopProviderBrowser({
    required AppConfig cfg,
    required AppStrings s,
    required ColorScheme scheme,
    required bool isDark,
    required List<AiProfile> providers,
    required bool noEnabled,
    required bool showResultsHeader,
  }) {
    final state = widget.state;
    Widget emptyAction(IconData icon, String label, VoidCallback onTap) =>
        _AiGlassActionButton(icon: icon, label: label, onTap: onTap);

    final Widget body;
    if (_searching) {
      body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: _AiSearchLoading(
          s: s,
          query: _searchCtrl.text.trim(),
          scheme: scheme,
        ),
      );
    } else if (_query.isNotEmpty && providers.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: _AiEmptyState(
          icon: Icons.search_rounded,
          title: s.aiNoSearchResults,
          hint: s.aiNoSearchResultsHint(_query),
          action: emptyAction(
            Icons.cancel_outlined,
            s.aiClearSearch,
            () => _clearSearch(unfocus: true),
          ),
        ),
      );
    } else if (cfg.aiProfiles.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: _AiEmptyState(
          icon: Icons.auto_awesome_outlined,
          title: s.aiNoProviders,
          hint: s.aiNoProvidersHint,
        ),
      );
    } else if (noEnabled) {
      body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: _AiEmptyState(
          icon: Icons.filter_alt_off_outlined,
          title: s.aiNoEnabledProviders,
          hint: s.aiNoEnabledProvidersHint,
          action: emptyAction(
            Icons.filter_alt_off_outlined,
            s.aiShowAll,
            () => setState(() => _enabledOnly = false),
          ),
        ),
      );
    } else {
      body = LayoutBuilder(
        builder: (context, constraints) {
          // 1180 宽度上限内：>=1040 三列、>=680 两列、更窄单列
          //（例如设置页右侧面板被拖窄时）。
          final columns = constraints.maxWidth >= 1040
              ? 3
              : (constraints.maxWidth >= 680 ? 2 : 1);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: MasonryGrid(
              columns: columns,
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var i = 0; i < providers.length; i++)
                  _AiProviderCard(
                    // 与移动端一致：查询变化时换 key，重新播入场动画。
                    key: ValueKey('${providers[i].id}|$_query|$_enabledOnly'),
                    cardStyle: cfg.cardStyle,
                    s: s,
                    scheme: scheme,
                    isDark: isDark,
                    profile: providers[i],
                    active: providers[i].id == cfg.activeAiProfileId,
                    chips: _chipModels(providers[i], _query),
                    index: i,
                    onTap: () => _openProvider(providers[i]),
                  ),
                // 与移动端列表尾部的「添加提供商」入口对应
                _AiAddProviderCard(
                  cardStyle: cfg.cardStyle,
                  s: s,
                  scheme: scheme,
                  onTap: _openNewProvider,
                ),
              ],
            ),
          );
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: _AiSearchBar(
                  pillStyle: cfg.pillStyle,
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  s: s,
                  scheme: scheme,
                  showClear: _searchCtrl.text.isNotEmpty,
                  filterActive: _enabledOnly,
                  onChanged: _onQueryChanged,
                  onFilter: () => setState(() => _enabledOnly = !_enabledOnly),
                  onClear: () => _clearSearch(),
                ),
              ),
              const SizedBox(width: 10),
              _AiFilterPill(
                active: _enabledOnly,
                label: s.aiEnabledOnly,
                tooltip: _enabledOnly ? s.aiEnabledOnly : s.aiFilter,
                scheme: scheme,
                onTap: () => setState(() => _enabledOnly = !_enabledOnly),
              ),
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                style: AppControlSize.comfortable.buttonStyle(filled: true),
                onPressed: _openNewProvider,
                icon: const AppIcon(Icons.add, size: 17),
                label: Text(
                  s.aiNewProvider,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
        ),
        // 工具栏第二行：AI 总开关（MCP 开关在下方唯一的 MCP 卡头里）。
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _AiServiceOptionsCard(
            cfg: cfg,
            s: s,
            state: state,
            scheme: scheme,
            flush: true,
          ),
        ),
        const SizedBox(height: 14),
        if (showResultsHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Text(
              s.aiSearchResultsCount(providers.length),
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
                color: scheme.onSurface,
              ),
            ),
          ),
        body,
        const SizedBox(height: 24),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final cfg = state.config;
    final s = AppStrings.of(cfg.language);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 本页是 Navigator.push 进来的，外层没有 Consumer 包裹：显式订阅
    // 「底部动作按钮位置」，否则在设置里改完左右手偏好后，底部搜索药丸
    // 仍停在旧的一侧（要退出重进才生效）。
    final bottomActionSide = context.select<AppState, String>(
      (st) => st.config.mobileBottomActionSide,
    );
    // 搜索态：有查询（或正在搜索）时收起服务卡与下半屏设置，把空间让给结果；
    // 不按「输入框是否聚焦」收起 —— 否则用户聚焦后清空内容会找不到退出路径。
    final searchingMode = _searching || _query.isNotEmpty;
    final providers = _visibleProviders(_query);
    final showResultsHeader =
        _query.isNotEmpty && !_searching && providers.isNotEmpty;
    final noEnabled = _enabledOnly && providers.isEmpty && _query.isEmpty;

    // PC 端（宽 ≥ 900 且非移动平台）走「工具栏 + 多列网格」；移动端布局不变。
    if (!isMobilePlatform && MediaQuery.sizeOf(context).width >= 900) {
      return _buildDesktopProviderBrowser(
        cfg: cfg,
        s: s,
        scheme: scheme,
        isDark: isDark,
        providers: providers,
        noEnabled: noEnabled,
        showResultsHeader: showResultsHeader,
      );
    }

    // 内容项先收进一个局部列表：滚动主体与底部悬浮药丸两个位置都要用到它，
    // 这样也不必把整段 children 再缩进一层。
    final List<Widget> content = <Widget>[
      // 服务卡：进入搜索态后收起，把纵向空间让给结果（搜索态没有标题区）。
      AppAnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: searchingMode
            ? const SizedBox(width: double.infinity, height: 0)
            : Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
                child: _AiServiceOptionsCard(
                  cfg: cfg,
                  s: s,
                  state: state,
                  scheme: scheme,
                  flush: true,
                ),
              ),
      ),
      // 搜索框不再占顶部：移动端改到底部的圆形药丸（见页面尾部 _AiSearchPill），
      // 未展开时只占一个圆钮，把纵向空间还给内容。
      const SizedBox(height: 10),
      if (showResultsHeader)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: Text(
            s.aiSearchResultsCount(providers.length),
            style: TextStyle(
              fontSize: 17.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
              color: scheme.onSurface,
            ),
          ),
        ),
      if (_searching)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _AiSearchLoading(
            s: s,
            query: _searchCtrl.text.trim(),
            scheme: scheme,
          ),
        )
      else if (_query.isNotEmpty && providers.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _AiEmptyState(
            icon: Icons.search_rounded,
            title: s.aiNoSearchResults,
            hint: s.aiNoSearchResultsHint(_query),
            action: _AiGlassActionButton(
              icon: Icons.cancel_outlined,
              label: s.aiClearSearch,
              onTap: () => _clearSearch(unfocus: true),
            ),
          ),
        )
      else if (cfg.aiProfiles.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _AiEmptyState(
            icon: Icons.auto_awesome_outlined,
            title: s.aiNoProviders,
            hint: s.aiNoProvidersHint,
          ),
        )
      else if (noEnabled)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _AiEmptyState(
            icon: Icons.filter_alt_off_outlined,
            title: s.aiNoEnabledProviders,
            hint: s.aiNoEnabledProvidersHint,
            action: _AiGlassActionButton(
              icon: Icons.filter_alt_off_outlined,
              label: s.aiShowAll,
              onTap: () => setState(() => _enabledOnly = false),
            ),
          ),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _AiProviderListCard(
            cardStyle: cfg.cardStyle,
            s: s,
            scheme: scheme,
            isDark: isDark,
            providers: providers,
            activeId: cfg.activeAiProfileId,
            query: _query,
            // 只在搜索时展示命中的模型 chip：平时每行只两行文字，列表更紧凑。
            showChips: _query.isNotEmpty,
            chipsOf: (p) => _chipModels(p, _query),
            onTap: _openProvider,
          ),
        ),
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: _AiAddProviderCard(
          cardStyle: cfg.cardStyle,
          s: s,
          scheme: scheme,
          onTap: _openNewProvider,
        ),
      ),
    ];

    // 搜索药丸改成**真正悬浮**在底部：内容区自己滚动，药丸用 Stack + Positioned
    // 贴左下 / 右下角（方向跟「底部动作按钮位置」设置一致），不随列表滚走。
    //
    // 旧实现把药丸当成列表里的一个子项（夹在提供商列表与「添加提供商」卡之间）：
    // 一滑就滚出屏幕，收起态只是颗莫名卡在页面中段的圆钮，与「底部悬浮搜索」的
    // 意图完全不符。为此外层 MobileAiProvidersPage 在移动端不再套
    // SingleChildScrollView —— 滚动交给这里的 ListView。
    final double safeBottom = MediaQuery.paddingOf(context).bottom;
    return Stack(
      children: [
        Positioned.fill(
          child: ListView(
            // 壁纸开窗卡所在列表必须关闭 repaint boundary：开窗 painter 要按当前
            // 变换每帧重算，不能被子项缓存平移。
            addRepaintBoundaries: false,
            // 底部预留药丸高度（48）+ 上下外边距，最后一张卡不会被盖住。
            // 顶部预留沉浸顶栏高度（无沉浸布局时为 0），条目可滑到药丸底下。
            padding: EdgeInsets.only(
              top: widget.topInset,
              bottom: _aiSearchBarExtent(context) + 32 + safeBottom,
            ),
            children: content,
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 16 + safeBottom,
          // 收起态是 48 的圆钮（内部 Align 按 side 贴左/右），展开态占满整行。
          child: _AiSearchPill(
            pillStyle: cfg.pillStyle,
            controller: _searchCtrl,
            focusNode: _searchFocus,
            s: s,
            scheme: scheme,
            showClear: _searchCtrl.text.isNotEmpty,
            filterActive: _enabledOnly,
            onChanged: _onQueryChanged,
            onFilter: () => setState(() => _enabledOnly = !_enabledOnly),
            onClear: () => _clearSearch(),
            side: bottomActionSide,
            forceExpanded: searchingMode,
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════
// 首屏：服务选项 / 搜索 / 提供商卡片 / 空态
// ═══════════════════════════════════════════

/// 搜索胶囊：直接使用顶部药丸渲染器（AppConfig.pillStyle），与顶栏、
/// 提供商详情的「基本/模型」切换保持同一套玻璃语言。
double _aiSearchBarExtent(BuildContext context) =>
    (MediaQuery.textScalerOf(context).scale(15) * 1.4 + 16).clamp(
      52.0,
      double.infinity,
    );

class _AiSearchBar extends StatelessWidget {
  final String pillStyle;
  final TextEditingController controller;
  final FocusNode focusNode;
  final AppStrings s;
  final ColorScheme scheme;
  final bool showClear;
  final bool filterActive;
  final ValueChanged<String> onChanged;
  final VoidCallback onFilter;
  final VoidCallback onClear;

  const _AiSearchBar({
    required this.pillStyle,
    required this.controller,
    required this.focusNode,
    required this.s,
    required this.scheme,
    required this.showClear,
    required this.filterActive,
    required this.onChanged,
    required this.onFilter,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return MobileGlassPill(
      style: pillStyle,
      radius: _aiSearchBarExtent(context) / 2,
      padding: EdgeInsets.zero,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: _aiSearchBarExtent(context)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
          child: Row(
            children: [
              AppIcon(
                Icons.search_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const ValueKey('ai_provider_search'),
                  controller: controller,
                  focusNode: focusNode,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    color: scheme.onSurface,
                  ),
                  cursorColor: scheme.primary,
                  textInputAction: TextInputAction.search,
                  textAlignVertical: TextAlignVertical.center,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintText: s.aiProvidersSearchHint,
                    hintStyle: TextStyle(
                      fontSize: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  onChanged: onChanged,
                  onTapOutside: (_) => focusNode.unfocus(),
                ),
              ),
              const SizedBox(width: 4),
              if (showClear)
                _SearchActionButton(
                  icon: Icons.cancel_outlined,
                  tooltip: s.aiClearSearch,
                  onTap: onClear,
                  color: scheme.onSurfaceVariant,
                  scheme: scheme,
                )
              else
                _SearchActionButton(
                  icon: Icons.tune,
                  tooltip: filterActive ? s.aiEnabledOnly : s.aiFilter,
                  onTap: onFilter,
                  active: filterActive,
                  color: filterActive
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                  scheme: scheme,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// 提供商列表（单卡多行）与底部搜索药丸
// ═══════════════════════════════════════════

/// 提供商列表：**一整张卡**里放多行（参考设置界面「一卡多选项」的做法）。
///
/// 改动原因（用户反馈）：「每个提供商占用宽度过大，改为一个卡片里面有多个选项，
/// 并删除提供商左边奇怪的图标」。旧实现每个提供商一张 AppCard + 左侧 46px 的
/// 字母图标块，纵向排开像一列大按钮；现在合并为一张卡，行内只保留名称 / 模型数 /
/// 状态 / 箭头，不再有图标块。
// Shared geometry for adjacent provider and add-provider entries.
const _providerRowMinHeight = 72.0;
const _providerRowPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 12);

class _AiProviderListCard extends StatelessWidget {
  final String cardStyle;
  final AppStrings s;
  final ColorScheme scheme;
  final bool isDark;
  final List<AiProfile> providers;
  final String activeId;
  final String query;
  final bool showChips;
  final List<String> Function(AiProfile) chipsOf;
  final void Function(AiProfile) onTap;

  const _AiProviderListCard({
    required this.cardStyle,
    required this.s,
    required this.scheme,
    required this.isDark,
    required this.providers,
    required this.activeId,
    required this.query,
    required this.showChips,
    required this.chipsOf,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      style: cardStyle,
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < providers.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Divider(
                  height: 1,
                  thickness: 0.5,
                  color: scheme.outlineVariant.withAlpha(60),
                ),
              ),
            _row(context, providers[i]),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, AiProfile profile) {
    final active = profile.id == activeId;
    final modelCount = _modelCount(profile);
    final countLabel = modelCount == 0
        ? s.aiNoModels
        : s.aiModelCount(modelCount);
    final chips = showChips ? chipsOf(profile) : const <String>[];
    // At enlarged text the identity must keep priority over status badges.
    // Reflow the badges instead of squeezing the name or scaling text down.
    final largeText = MediaQuery.textScalerOf(context).scale(14.5) > 20;
    final name = Text(
      profile.name,
      key: ValueKey('ai_provider_name_${profile.id}'),
      maxLines: largeText ? null : 1,
      overflow: largeText ? TextOverflow.visible : TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14.5,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
    );
    final status = _AiStatusPill(
      enabled: profile.enabled,
      s: s,
      scheme: scheme,
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('ai_provider_row_${profile.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => onTap(profile),
        child: Container(
          constraints: const BoxConstraints(minHeight: _providerRowMinHeight),
          padding: _providerRowPadding,
          alignment: AlignmentDirectional.centerStart,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: largeText
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              name,
                              const SizedBox(height: AppDesignTokens.spacing8),
                              Wrap(
                                spacing: AppDesignTokens.spacing8,
                                runSpacing: AppDesignTokens.spacing4,
                                children: [
                                  if (active)
                                    _CurrentBadge(
                                      label: s.aiProviderCurrent,
                                      scheme: scheme,
                                    ),
                                  status,
                                ],
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Flexible(child: name),
                              if (active) ...[
                                const SizedBox(width: 6),
                                _CurrentBadge(
                                  label: s.aiProviderCurrent,
                                  scheme: scheme,
                                ),
                              ],
                            ],
                          ),
                  ),
                  if (!largeText) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 84),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: status,
                      ),
                    ),
                  ],
                  AppIcon(Icons.chevron_right, size: 19, color: scheme.outline),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                profile.group.isEmpty
                    ? countLabel
                    : '$countLabel  ·  ${profile.group}',
                maxLines: largeText ? null : 1,
                overflow: largeText
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.3,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (chips.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final id in chips)
                      _AiModelChip(label: id, scheme: scheme),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 底部搜索药丸：未激活时是一个圆形搜索图标（贴左/右下角，方向跟
/// 「底部动作按钮位置」设置一致），点一下才展开成完整的搜索框。
///
/// 用户原话：「MCP/AI 对于移动端的搜索框放在下方（以药丸样式出现，未点击时在
/// 左下/右下（依据设置偏好定）以圆形搜索图标展示，点击后才展开为搜索框（要有
/// 动画）」。展开/收起用 AnimatedSize + 对齐方式联动，保证圆钮位置不跳。
class _AiSearchPill extends StatefulWidget {
  final String pillStyle;
  final TextEditingController controller;
  final FocusNode focusNode;
  final AppStrings s;
  final ColorScheme scheme;
  final bool showClear;
  final bool filterActive;
  final ValueChanged<String> onChanged;
  final VoidCallback onFilter;
  final VoidCallback onClear;

  /// 'left' / 'right'：来自 config.mobileBottomActionSide。
  final String side;

  /// 已有搜索词 / 正在搜索时必须保持展开，否则用户清空输入后药丸会莫名收回。
  final bool forceExpanded;

  const _AiSearchPill({
    required this.pillStyle,
    required this.controller,
    required this.focusNode,
    required this.s,
    required this.scheme,
    required this.showClear,
    required this.filterActive,
    required this.onChanged,
    required this.onFilter,
    required this.onClear,
    required this.side,
    this.forceExpanded = false,
  });

  @override
  State<_AiSearchPill> createState() => _AiSearchPillState();
}

class _AiSearchPillState extends State<_AiSearchPill> {
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.forceExpanded;
  }

  @override
  void didUpdateWidget(covariant _AiSearchPill old) {
    super.didUpdateWidget(old);
    if (widget.forceExpanded && !_expanded) _expanded = true;
  }

  void _collapse() {
    widget.controller.clear();
    widget.onChanged('');
    widget.focusNode.unfocus();
    setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    final align = widget.side == 'right'
        ? Alignment.centerRight
        : Alignment.centerLeft;
    // 收起态 = 一颗圆钮；展开态 = 完整搜索框 + 收起键。
    //
    // 两种状态都放在**同一个** AnimatedSize 里：直接 if/else 返回不同子树的话，
    // 首次展开时 AnimatedSize 是新建的，会「啪」地跳到最终尺寸（没有动画）。
    final Widget collapsed = Tooltip(
      key: const ValueKey('ai_search_collapsed'),
      message: widget.s.aiProvidersSearchHint,
      child: MobileGlassPill(
        style: widget.pillStyle,
        radius: 999,
        height: _searchPillCollapsedSize,
        padding: EdgeInsets.zero,
        child: Semantics(
          button: true,
          label: widget.s.aiProvidersSearchHint,
          child: AppControl(
            borderRadius: BorderRadius.circular(999),
            pressMotion: true,
            onTap: () {
              setState(() => _expanded = true);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _expanded) widget.focusNode.requestFocus();
              });
            },
            child: SizedBox(
              width: _searchPillCollapsedSize,
              height: _searchPillCollapsedSize,
              child: AppIcon(
                Icons.search_rounded,
                size: 22,
                color: widget.scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );

    final Widget expanded = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: _AiSearchBar(
            pillStyle: widget.pillStyle,
            controller: widget.controller,
            focusNode: widget.focusNode,
            s: widget.s,
            scheme: widget.scheme,
            showClear: widget.showClear,
            filterActive: widget.filterActive,
            onChanged: widget.onChanged,
            onFilter: widget.onFilter,
            onClear: widget.onClear,
          ),
        ),
        const SizedBox(width: 8),
        // 收起按钮：让用户能把展开的搜索框缩回圆形图标。
        MobileGlassPill(
          style: widget.pillStyle,
          radius: 999,
          height: _searchPillCollapsedSize,
          padding: EdgeInsets.zero,
          child: MobileGlassPillAction(
            icon: Icons.keyboard_arrow_down_rounded,
            tooltip: widget.s.isZh ? '收起搜索' : 'Collapse search',
            color: widget.scheme.onSurfaceVariant,
            size: _searchPillCollapsedSize,
            iconSize: 22,
            padding: EdgeInsets.zero,
            onTap: _collapse,
          ),
        ),
      ],
    );

    // Align must sit outside the size transition: inside it would always fill
    // the dock width, so only the few pixels of height would actually animate.
    // AppAnimatedSize keeps the live input mounted when reduced motion changes.
    return Align(
      alignment: align,
      child: AppAnimatedSize(
        key: const ValueKey('ai_search_transition'),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: align,
        child: _expanded ? expanded : collapsed,
      ),
    );
  }
}

/// 收起的搜索药丸直径：与底部动作按钮同档，避免比导航按钮小一圈。
const double _searchPillCollapsedSize = 48;

class _SearchActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final Color color;
  final ColorScheme scheme;

  const _SearchActionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.color,
    required this.scheme,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: AppControl(
          onTap: onTap,
          selected: active,
          pressMotion: true,
          customBorder: const CircleBorder(),
          child: SizedBox(
            // 44×44：与移动端最小点按目标一致，而不是把 19px 图标
            // 塞进一个 34/40 的窄盒子里。
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AppIcon(icon, size: 19, color: color),
                if (active)
                  Positioned(
                    right: 9,
                    top: 9,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// PC 工具栏里的「仅显示已启用」筛选胶囊（36px 高，与工具条按钮同档）。
///
/// 与 [_SearchActionButton] 的漏斗图标同一状态源（_enabledOnly），桌面端多给
/// 一个带文字的显式入口，避免只有一枚图标时「不知道该筛选什么」。
class _AiFilterPill extends StatelessWidget {
  final bool active;
  final String label;
  final String tooltip;
  final ColorScheme scheme;
  final VoidCallback onTap;

  const _AiFilterPill({
    required this.active,
    required this.label,
    required this.tooltip,
    required this.scheme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: AppControl(
          selected: active,
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            height: AppControlSize.comfortable.height,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: active
                    ? scheme.primary.withAlpha(isDark ? 90 : 70)
                    : scheme.outlineVariant.withAlpha(isDark ? 60 : 80),
                width: 0.7,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  active ? Icons.filter_alt : Icons.filter_alt_outlined,
                  size: 16,
                  color: color,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AiProviderCard extends StatelessWidget {
  final String cardStyle;
  final AppStrings s;
  final ColorScheme scheme;
  final bool isDark;
  final AiProfile profile;
  final bool active;
  final List<String> chips;
  final int index;
  final VoidCallback onTap;

  const _AiProviderCard({
    super.key,
    required this.cardStyle,
    required this.s,
    required this.scheme,
    required this.isDark,
    required this.profile,
    required this.active,
    required this.chips,
    required this.index,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final modelCount = _modelCount(profile);
    final countLabel = modelCount == 0
        ? s.aiNoModels
        : s.aiModelCount(modelCount);
    final duration = reduceMotion
        ? Duration.zero
        : Duration(milliseconds: 220 + index.clamp(0, 5).toInt() * 24);
    final card = AppCard(
      style: cardStyle,
      radius: 20,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _ProviderIconTile(
                  profile: profile,
                  scheme: scheme,
                  isDark: isDark,
                  size: 46,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              profile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          if (active) ...[
                            const SizedBox(width: 6),
                            _CurrentBadge(
                              label: s.aiProviderCurrent,
                              scheme: scheme,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        profile.group.isEmpty
                            ? countLabel
                            : '$countLabel  ·  ${profile.group}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.3,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // 状态胶囊最多占 92：超大字号时整体等比缩小，
                // 而不是把提供商名称挤成零宽 / 把卡片撑破。
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 92),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: _AiStatusPill(
                      enabled: profile.enabled,
                      s: s,
                      scheme: scheme,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                AppIcon(Icons.chevron_right, size: 20, color: scheme.outline),
              ],
            ),
            if (chips.isNotEmpty) ...[
              const SizedBox(height: 11),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final id in chips)
                    _AiModelChip(label: id, scheme: scheme),
                ],
              ),
            ],
          ],
        ),
      ),
    );
    if (duration == Duration.zero) return card;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: duration,
      curve: Curves.easeOutCubic,
      child: card,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: child,
        ),
      ),
    );
  }
}

class _ProviderIconTile extends StatelessWidget {
  final AiProfile profile;
  final ColorScheme scheme;
  final bool isDark;
  final double size;

  const _ProviderIconTile({
    required this.profile,
    required this.scheme,
    required this.isDark,
    this.size = 46,
  });

  @override
  Widget build(BuildContext context) {
    final look = _providerLook(profile, scheme);
    // 品牌识别只看**供应商名字**，且必须全字匹配（用户要求）：
    // 名字正好是 OpenAI / DeepSeek / Anthropic… 才换品牌 logo；
    // 「我的 OpenAI 中转」这类自定义名继续用通用图标，否则所有中转站
    // 都会冒充官方供应商。模型图标另见 _AiModelRow（按模型 id 判定）。
    final brand = brandForProviderName(profile.name);
    final accent = brand?.accent ?? look.color;
    // 低饱和品牌底：品牌色与卡片表面按主题混合，避免 46dp 色块过艳；
    // logo 着色在深色主题里提亮、浅色主题里压暗，保证对比度。
    final ink = isDark
        ? Color.lerp(accent, Colors.white, 0.62)!
        : Color.lerp(accent, Colors.black, 0.34)!;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(accent, scheme.surface, isDark ? 0.55 : 0.68)!,
            Color.lerp(accent, scheme.surface, isDark ? 0.74 : 0.84)!,
          ],
        ),
        borderRadius: BorderRadius.circular(size * 0.32),
        border: Border.all(
          color: Colors.white.withAlpha(isDark ? 34 : 120),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withAlpha(isDark ? 30 : 24),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: brand == null
          ? AppIcon(look.icon, size: size * 0.48, color: ink)
          : BrandLogo(brand: brand, size: size * 0.54, color: ink),
    );
  }
}

class _AiStatusPill extends StatelessWidget {
  final bool enabled;
  final AppStrings s;
  final ColorScheme scheme;

  const _AiStatusPill({
    required this.enabled,
    required this.s,
    required this.scheme,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = enabled ? scheme.sem.success : scheme.onSurfaceVariant;
    final bg = enabled
        ? scheme.sem.success.withAlpha(isDark ? 26 : 18)
        : scheme.surfaceContainerHighest.withAlpha(isDark ? 80 : 110);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withAlpha(
            enabled ? (isDark ? 80 : 70) : (isDark ? 40 : 50),
          ),
          width: 0.7,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              enabled ? s.aiEnabledStatus : s.aiDisabledStatus,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiModelChip extends StatelessWidget {
  final String label;
  final ColorScheme scheme;

  const _AiModelChip({required this.label, required this.scheme});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 170),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withAlpha(isDark ? 70 : 95),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: scheme.outlineVariant.withAlpha(isDark ? 60 : 80),
            width: 0.6,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.5,
            height: 1.2,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _CurrentBadge extends StatelessWidget {
  final String label;
  final ColorScheme scheme;

  const _CurrentBadge({required this.label, required this.scheme});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primary.withAlpha(isDark ? 36 : 24),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: scheme.primary.withAlpha(isDark ? 70 : 55),
          width: 0.6,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
      ),
    );
  }
}

/// 可点选的胶囊 chip（能力标记 / 询问跳过项共用）。
///
/// 不用 Material [FilterChip]：它的选中态、边框、内边距由框架接管，
/// 与本页其余自定义胶囊（模型 chip、状态胶囊）是两套视觉语言。
class _AiToggleChip extends StatelessWidget {
  final String label;
  final bool selected;
  final ColorScheme scheme;
  final bool isDark;
  final VoidCallback? onTap;

  const _AiToggleChip({
    required this.label,
    required this.selected,
    required this.scheme,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = (selected ? scheme.primary : scheme.onSurfaceVariant)
        .withValues(alpha: onTap == null ? 0.5 : 1);
    return Material(
      color: Colors.transparent,
      child: Semantics(
        selected: selected,
        button: true,
        enabled: onTap != null,
        child: AppControl(
          selected: selected,
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            constraints: const BoxConstraints(
              minWidth: AppDesignTokens.minimumTouchTarget,
              minHeight: AppDesignTokens.minimumTouchTarget,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected
                    ? scheme.primary.withAlpha(95)
                    : scheme.outlineVariant.withAlpha(60),
                width: 0.6,
              ),
            ),
            // The surrounding Wrap bounds the chip width. Let the label take
            // that constraint so long translations can grow onto another line.
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                height: 1.15,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AiAddProviderCard extends StatelessWidget {
  final String cardStyle;
  final AppStrings s;
  final ColorScheme scheme;
  final VoidCallback onTap;

  const _AiAddProviderCard({
    required this.cardStyle,
    required this.s,
    required this.scheme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppCard(
      key: const ValueKey('ai_add_provider_card'),
      style: cardStyle,
      radius: 20,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: _providerRowMinHeight),
        padding: _providerRowPadding,
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.primary.withAlpha(isDark ? 34 : 24),
                border: Border.all(
                  color: scheme.primary.withAlpha(isDark ? 100 : 80),
                  width: 0.8,
                ),
              ),
              child: AppIcon(Icons.add, size: 21, color: scheme.primary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                s.aiNewProvider,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ),
            AppIcon(Icons.chevron_right, size: 20, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// 搜索加载 / 无结果 / 无提供商
// ═══════════════════════════════════════════

class _AiSearchLoading extends StatefulWidget {
  final AppStrings s;
  final String query;
  final ColorScheme scheme;

  const _AiSearchLoading({
    required this.s,
    required this.query,
    required this.scheme,
  });

  @override
  State<_AiSearchLoading> createState() => _AiSearchLoadingState();
}

class _AiSearchLoadingState extends State<_AiSearchLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 加载指示必须保留；只有「呼吸脉冲」这层装饰在减弱动态效果时停掉。
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse
        ..stop()
        ..value = 0.5;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = widget.scheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 30, 0, 30),
      child: Center(
        child: Column(
          children: [
            AnimatedBuilder(
              animation: _pulse,
              builder: (context, child) {
                final t = Curves.easeInOut.transform(_pulse.value);
                return Transform.scale(scale: 0.96 + 0.05 * t, child: child);
              },
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: scheme.primary.withAlpha(isDark ? 55 : 35),
                      blurRadius: 30,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: MobileGlassPill(
                  radius: 43,
                  height: 86,
                  padding: EdgeInsets.zero,
                  child: SizedBox(
                    width: 86,
                    height: 86,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 50,
                          height: 50,
                          child: AppCircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: scheme.primary.withAlpha(170),
                          ),
                        ),
                        AppIcon(
                          Icons.auto_awesome,
                          size: 18,
                          color: scheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              widget.s.aiSearching,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.s.aiSearchingHint(widget.query),
              textAlign: TextAlign.center,
              style: SettingsTypography.description.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String hint;
  final Widget? action;

  const _AiEmptyState({
    required this.icon,
    required this.title,
    required this.hint,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 34, 8, 26),
      child: Column(
        children: [
          // 空态图标同样用液态玻璃药丸渲染：搜索/无结果时它悬浮在壁纸上，
          // 用真实折射比「实心渐变圆」更贴合设计稿的玻璃球。
          MobileGlassPill(
            radius: 38,
            height: 76,
            padding: EdgeInsets.zero,
            child: SizedBox(
              width: 76,
              height: 76,
              child: AppIcon(
                icon,
                size: 30,
                color: scheme.primary.withAlpha(isDark ? 210 : 190),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    );
  }
}

/// 玻璃动作按钮：默认用于空态，桌面工具栏可指定紧凑控件档位。
class _AiGlassActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final AppControlSize? size;

  const _AiGlassActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.size,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Text(
      label,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
    );
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(
          icon,
          size: size?.iconSize ?? 16,
          color: scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        if (size == null) text else Flexible(child: text),
      ],
    );
    return MobileGlassPill(
      radius: size?.radius ?? 22,
      // Compact actions grow with text instead of clipping scaled labels.
      height: size == null ? 44 : null,
      padding: EdgeInsets.symmetric(horizontal: size?.padH ?? 18),
      pressable: true,
      onTap: onTap,
      child: size == null
          ? content
          : ConstrainedBox(
              constraints: BoxConstraints(minHeight: size!.height),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: content,
              ),
            ),
    );
  }
}

// ═══════════════════════════════════════════
// 权限 / 高级 / MCP 分组
// ═══════════════════════════════════════════

class _PermissionsSection extends StatelessWidget {
  final AppConfig cfg;
  final AppStrings s;
  final AppState state;

  /// PC 仪表盘的两列布局由外层控制间距，传 true 去掉分组卡自带的 12px
  /// 横向缩进（移动端保持 false，几何规格不变）。
  final bool flush;

  const _PermissionsSection({
    required this.cfg,
    required this.s,
    required this.state,
    this.flush = false,
  });

  @override
  Widget build(BuildContext context) {
    return _AiSectionCard(
      cardStyle: cfg.cardStyle,
      icon: Icons.shield_outlined,
      title: s.aiPermissions,
      horizontalInset: flush ? 0 : 12,
      children: [
        _AiSwitchTile(
          icon: Icons.visibility_outlined,
          title: s.aiReadAccess,
          desc: s.aiReadAccessDesc,
          value: cfg.aiReadAccess,
          onChanged: (v) => state.updateConfig((c) => c..aiReadAccess = v),
        ),
        const _AiDivider(),
        _AiSwitchTile(
          icon: Icons.edit_outlined,
          title: s.aiWriteAccess,
          desc: s.aiWriteAccessDesc,
          value: cfg.aiWriteAccess,
          onChanged: (v) => state.updateConfig((c) => c..aiWriteAccess = v),
        ),
        const _AiDivider(),
        _AiSwitchTile(
          icon: Icons.play_circle_outline,
          title: s.aiAutoExecute,
          desc: s.aiAutoExecuteDesc,
          value: cfg.aiAutoExecute,
          onChanged: (v) => state.updateConfig((c) => c..aiAutoExecute = v),
        ),
        const _AiDivider(),
        _AiSwitchTile(
          icon: Icons.question_answer_outlined,
          title: s.aiAllowAsk,
          desc: s.aiAllowAskDesc,
          value: cfg.aiAllowAsk,
          onChanged: (v) => state.updateConfig((c) => c..aiAllowAsk = v),
        ),
      ],
    );
  }
}

class _AdvancedSection extends StatelessWidget {
  final AppConfig cfg;
  final AppStrings s;
  final ColorScheme scheme;

  /// 见 [_PermissionsSection.flush]。
  final bool flush;

  const _AdvancedSection({
    required this.cfg,
    required this.s,
    required this.scheme,
    this.flush = false,
  });

  @override
  Widget build(BuildContext context) {
    return _AiSectionCard(
      cardStyle: cfg.cardStyle,
      icon: Icons.tune,
      title: s.aiAdvanced,
      horizontalInset: flush ? 0 : 12,
      subtitle: s.isZh ? '图生成模式 / 思考 / 自动命名 / 会话模式 / 系统提示词' : 'Graph mode, thinking display, conversation, prompts and model parameters',
      trailing: AppIcon(Icons.chevron_right, size: 20, color: scheme.outline),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          allowSnapshotting: false,
          builder: (_) => const MobileAiAdvancedPage(),
        ),
      ),
    );
  }
}

class _McpSection extends StatelessWidget {
  final AppConfig cfg;
  final AppStrings s;
  final AppState state;
  final ColorScheme scheme;

  /// 见 [_PermissionsSection.flush]。
  final bool flush;

  const _McpSection({
    required this.cfg,
    required this.s,
    required this.state,
    required this.scheme,
    this.flush = false,
  });

  Future<void> _copy(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      showToast(context, s.qCopied, type: ToastType.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = cfg.mcpEnabled;
    final running = state.mcpRunning;
    final host = cfg.mcpHost.isEmpty ? '127.0.0.1' : cfg.mcpHost;
    final port = cfg.mcpPort;
    final url = 'http://$host:$port';
    return _AiSectionCard(
      cardStyle: cfg.cardStyle,
      icon: Icons.dns_outlined,
      title: s.mcpService,
      horizontalInset: flush ? 0 : 12,
      optionHeader: true,
      // 唯一的 MCP 总开关：放在卡头，关闭时卡内只剩标题 + 一句说明
      //（地址/端口/应用/令牌/写权限等高级项全部隐藏）。
      trailing: Switch(
        key: const ValueKey('mcp_enabled_toggle'),
        value: enabled,
        onChanged: (value) => state.toggleMcpServer(value),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      subtitle: enabled
          ? (s.isZh
                ? '外部 AI 工具可通过 MCP 协议访问本机能力'
                : 'External AI tools can access this machine over MCP')
          : s.mcpEnableDesc,
      children: enabled
          ? [
              _McpStatusRow(
                s: s,
                scheme: scheme,
                url: url,
                running: running,
                error: state.mcpError,
                onCopy: () => _copy(context, url),
              ),
              const SizedBox(height: 8),
              _AiDisclosure(
                key: const ValueKey('mcp_connection_advanced'),
                title: s.isZh ? '连接与认证' : 'Connection and authentication',
                subtitle: s.isZh
                    ? '端口、监听地址与访问令牌'
                    : 'Port, bind address and access token',
                children: [
                  _AiLabeledField(
                    label: s.mcpPort,
                    child: _AiField(
                      value: cfg.mcpPort.toString(),
                      scheme: scheme,
                      keyboardType: TextInputType.number,
                      onCommit: (v) {
                        final port = int.tryParse(v);
                        if (port != null && port > 0 && port < 65536) {
                          state.updateConfig((c) => c..mcpPort = port);
                        }
                      },
                    ),
                  ),
                  _AiLabeledField(
                    label: s.mcpBindHost,
                    hint: s.mcpApplyHint,
                    child: _AiField(
                      value: cfg.mcpHost,
                      scheme: scheme,
                      hint: '127.0.0.1',
                      onCommit: (v) {
                        final h = v.trim();
                        if (h.isEmpty ||
                            RegExp(r'^[A-Za-z0-9.:_-]+$').hasMatch(h)) {
                          state.updateConfig((c) => c..mcpHost = h);
                        }
                      },
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonalIcon(
                      style: AppControlSize.comfortable.buttonStyle(
                        filled: true,
                      ),
                      icon: AppIcon(
                        Icons.refresh,
                        size: AppControlSize.comfortable.iconSize,
                      ),
                      label: Text(
                        s.mcpApply,
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () async {
                        state.mcpError = null;
                        await state.stopMcpServer();
                        await state.startMcpServer();
                      },
                    ),
                  ),
                  if (running && state.mcpToken != null) ...[
                    const SizedBox(height: 14),
                    _McpTokenCard(
                      token: state.mcpToken!,
                      s: s,
                      scheme: scheme,
                      onCopy: () => _copy(context, state.mcpToken!),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              _AiSwitchTile(
                icon: Icons.edit_outlined,
                title: s.mcpAllowWrite,
                desc: s.mcpAllowWriteDesc,
                value: cfg.mcpAllowWrite,
                onChanged: (v) =>
                    state.updateConfig((c) => c..mcpAllowWrite = v),
              ),
              const _AiDivider(),
              _AiSwitchTile(
                icon: Icons.folder_open_outlined,
                title: s.mcpAllowFs,
                desc: s.mcpAllowFsDesc,
                value: cfg.mcpAllowFsAccess,
                onChanged: (v) =>
                    state.updateConfig((c) => c..mcpAllowFsAccess = v),
              ),
            ]
          : const <Widget>[],
    );
  }
}

class _McpStatusRow extends StatelessWidget {
  final AppStrings s;
  final ColorScheme scheme;
  final String url;
  final bool running;
  final String? error;
  final VoidCallback onCopy;

  const _McpStatusRow({
    required this.s,
    required this.scheme,
    required this.url,
    required this.running,
    required this.onCopy,
    this.error,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = error != null
        ? scheme.sem.danger
        : (running ? scheme.sem.success : scheme.sem.neutral);
    final text = error ?? (running ? s.mcpRunning : s.mcpStopped);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: color.withAlpha(isDark ? 22 : 14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: color.withAlpha(isDark ? 62 : 48),
          width: 0.7,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    text,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600, color: color),
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  url,
                  textDirection: TextDirection.ltr,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: s.qCopy,
            icon: AppIcon(Icons.copy_rounded, size: 15, color: scheme.outline),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: AppDesignTokens.minimumTouchTarget,
              minHeight: AppDesignTokens.minimumTouchTarget,
            ),
            visualDensity: VisualDensity.standard,
            onPressed: onCopy,
          ),
        ],
      ),
    );
  }
}

class _McpTokenCard extends StatelessWidget {
  final String token;
  final AppStrings s;
  final ColorScheme scheme;
  final VoidCallback onCopy;

  const _McpTokenCard({
    required this.token,
    required this.s,
    required this.scheme,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: scheme.primary.withAlpha(isDark ? 22 : 14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.primary.withAlpha(isDark ? 58 : 46),
          width: 0.7,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(Icons.vpn_key_outlined, size: 15, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.mcpLanToken,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                SelectableText(
                  token,
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: s.qCopy,
            icon: AppIcon(Icons.copy_rounded, size: 15, color: scheme.primary),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: AppDesignTokens.minimumTouchTarget,
              minHeight: AppDesignTokens.minimumTouchTarget,
            ),
            visualDensity: VisualDensity.standard,
            onPressed: onCopy,
          ),
        ],
      ),
    );
  }
}

class _AiSwitchTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String desc;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _AiSwitchTile({
    required this.icon,
    required this.title,
    required this.desc,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => _AiToggleRow(
    icon: icon,
    label: title,
    desc: desc,
    value: value,
    onChanged: onChanged,
  );
}

/// A labeled toggle and its value form one screen-reader and keyboard stop.
/// Large text gets a separate trailing row instead of squeezing the description.
class _AiToggleRow extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String? desc;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _AiToggleRow({
    super.key,
    this.icon,
    required this.label,
    this.desc,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labelRow = Row(
      children: [
        if (icon != null) ...[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: AppDesignTokens.input(scheme.brightness),
              borderRadius: BorderRadius.circular(9),
            ),
            child: AppIcon(icon, size: 16, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 13, color: scheme.onSurface),
              ),
              if (desc != null) ...[
                const SizedBox(height: AppDesignTokens.spacing4),
                Text(
                  desc!,
                  style: SettingsTypography.description.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final control = ExcludeFocus(
      child: Switch(
        value: value,
        onChanged: onChanged,
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
    return MergeSemantics(
      child: Semantics(
        enabled: onChanged != null,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
          onTap: onChanged == null ? null : () => onChanged!(!value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppDesignTokens.minimumTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: AppDesignTokens.spacing8,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stacked =
                      constraints.maxWidth < 400 &&
                      MediaQuery.textScalerOf(context).scale(13) > 19.5;
                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        labelRow,
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: control,
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: labelRow),
                      const SizedBox(width: AppDesignTokens.spacing8),
                      control,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AiDivider extends StatelessWidget {
  const _AiDivider();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 44),
      child: Divider(
        height: 1,
        thickness: 0.5,
        color: scheme.outlineVariant.withAlpha(60),
      ),
    );
  }
}

/// 「AI 助手」选项卡：整个 AI 功能的唯一总开关。
///
/// 2026-10 二次收敛（用户反馈：AI / MCP 两个大按钮 + 状态带 + 统计 chips
/// 让设置页重复、杂乱）：
///
///  * 只保留 **一个** AI 服务选项行 —— 卡头标题 + 右侧 [Switch]，与主设置
///    界面「选项头 + 开关」的写法一致，Key 仍是 ValueKey('ai_enabled_toggle')；
///  * MCP 总开关移入唯一的 MCP 卡片（[_McpSection]）卡头，同一开关在页面上
///    只出现一次；
///  * 不再带提供商 / 模型统计 chips（数量已在提供商列表与入口卡里）；
///  * [flush] 供 PC 两列布局用（去掉分组卡自带的 12px 横向缩进）。
class _AiServiceOptionsCard extends StatelessWidget {
  final AppConfig cfg;
  final AppStrings s;
  final AppState state;
  final ColorScheme scheme;

  /// true = 不加自带 12px 横向缩进（调用方自己控制，用于 PC 两列布局）。
  final bool flush;

  const _AiServiceOptionsCard({
    required this.cfg,
    required this.s,
    required this.state,
    required this.scheme,
    this.flush = false,
  });

  @override
  Widget build(BuildContext context) {
    final sem = scheme.sem;
    return _AiSectionCard(
      cardStyle: cfg.cardStyle,
      icon: Icons.auto_awesome_outlined,
      title: s.isZh ? '服务' : 'Services',
      subtitle: s.isZh
          ? 'AI 对话、提供商与工具调用的总开关'
          : 'Master switch for AI chat, providers and tool calls',
      optionHeader: true,
      onTap: () => state.updateConfig((c) => c..aiEnabled = !c.aiEnabled),
      horizontalInset: flush ? 0 : 12,
      trailing: Switch(
        key: const ValueKey('ai_enabled_toggle'),
        value: cfg.aiEnabled,
        onChanged: (value) => state.updateConfig((c) => c..aiEnabled = value),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      children: [
        // Keep the actual service name visible inside the consolidated card; the
        // card title describes the group while this row names the AI service.
        Text(
          s.isZh ? 'AI 助手' : 'AI assistant',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: scheme.onSurface,
          ),
        ),
        if (!cfg.aiEnabled)
          Row(
            children: [
              AppIcon(Icons.power_settings_new, size: 13, color: sem.warning),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  s.aiAiDisabledHint,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.3,
                    color: sem.warning,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _AiLabeledField extends StatelessWidget {
  final String label;
  final Widget child;
  final String? hint;

  const _AiLabeledField({required this.label, required this.child, this.hint});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 7),
          Semantics(label: label, child: child),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(
              hint!,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.4,
                color: scheme.outline,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EffectiveUrlPreview extends StatelessWidget {
  final AppStrings s;
  final ColorScheme scheme;
  final String url;

  const _EffectiveUrlPreview({
    required this.s,
    required this.scheme,
    required this.url,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withAlpha(isDark ? 54 : 70),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: scheme.outlineVariant.withAlpha(55),
          width: 0.6,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(Icons.link, size: 14, color: scheme.outline),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '${s.aiEffectiveRequest}: $url',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.35,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════
// 提供商详情页（单独设置某个提供商）
// ═══════════════════════════════════════════

/// 移动端提供商详情页：
/// - [profileId] 非空 = 编辑已有提供商（草稿副本，保存后写回）
/// - [profileId] 为空 = 新建提供商（预设一键填充 + 保存入库并设为当前）
class MobileAiProviderDetailPage extends StatefulWidget {
  final String? profileId;
  final int initialTab;
  const MobileAiProviderDetailPage({
    super.key,
    this.profileId,
    this.initialTab = 0,
  }) : assert(initialTab == 0 || initialTab == 1);

  @override
  State<MobileAiProviderDetailPage> createState() =>
      _MobileAiProviderDetailPageState();
}

class _MobileAiProviderDetailPageState
    extends State<MobileAiProviderDetailPage> {
  bool _loaded = false;
  bool _forcedNew = false; // 打开时配置已被删除 → 按新建处理
  bool get _isNew => widget.profileId == null || _forcedNew;
  AiProfile _draft = AiProfile();
  bool _saving = false;
  bool _closing = false;

  /// 底部分栏：0 = 基本，1 = 模型。
  late int _tab = widget.initialTab;

  /// 「获取模型列表」进行中。
  bool _fetchingModels = false;

  /// Search stays in the bottom dock; edits only filter the local draft.
  final TextEditingController _modelSearchCtrl = TextEditingController();
  final FocusNode _modelSearchFocus = FocusNode();

  /// 「获取账户余额」进行中。
  bool _fetchingBalance = false;

  /// 新建时选中的供应商预设（受控下拉的当前值）。
  String _selectedPreset = 'openai';

  @override
  void didUpdateWidget(MobileAiProviderDetailPage old) {
    super.didUpdateWidget(old);
    // 页面复用于另一个提供商时重新装载草稿
    if (old.profileId != widget.profileId) {
      _loaded = false;
      _forcedNew = false;
      _draft = AiProfile();
      _tab = widget.initialTab;
      _modelSearchCtrl.clear();
      _selectedPreset = 'openai';
    }
  }

  @override
  void dispose() {
    _modelSearchCtrl.dispose();
    _modelSearchFocus.dispose();
    super.dispose();
  }

  void _ensureLoaded(BuildContext context) {
    if (_loaded) return;
    _loaded = true;
    final state = context.read<AppState>();
    if (!_isNew) {
      final p = state.config.aiProfiles
          .where((e) => e.id == widget.profileId)
          .firstOrNull;
      if (p != null) {
        // 编辑草稿副本：直接改配置会污染未保存状态，且触发字段抖动。
        // copyWith 会深拷贝 apiKeys/customHeaders/models，改草稿不影响原配置。
        _draft = p.copyWith();
      } else {
        _draft = AiProfile();
        _forcedNew = true;
        applyProfilePreset(_draft, _selectedPreset);
      }
    } else if (_draft.apiUrl.isEmpty) {
      // 新建提供商时直接带出常用端点和自动请求路径；用户仍可修改。
      applyProfilePreset(_draft, _selectedPreset);
    }
  }

  void _mutateDraft(void Function(AiProfile) fn) {
    fn(_draft);
    setState(() {});
  }

  void _commitProviderEnabled(bool enabled) {
    // Keep edits in the local draft; saving commits both enabled state and active fallback.
    _mutateDraft((draft) => draft.enabled = enabled);
  }

  Future<void> _save() async {
    if (_saving || _closing) return;
    final context = this.context;
    final s = AppStrings.of(context.read<AppState>().config.language);
    final error = aiProfileError(_draft, isZh: s.isZh);
    if (error != null) {
      showToast(context, error, type: ToastType.warning);
      return;
    }
    _draft
      ..name = _draft.name.trim()
      ..apiUrl = _draft.apiUrl.trim()
      ..apiPath = _draft.apiPath.trim()
      ..proxyUrl = _draft.proxyUrl.trim();
    final state = context.read<AppState>();
    final snapshot = _draft.copyWith();
    setState(() => _saving = true);
    try {
      await state.updateConfigAndFlush((c) {
        final idx = c.aiProfiles.indexWhere((e) => e.id == snapshot.id);
        if (idx >= 0) {
          c.aiProfiles[idx] = snapshot;
        } else {
          c.aiProfiles.add(snapshot);
        }
        // Active providers must remain enabled; fall back to another enabled profile.
        final activeProfile = c.aiProfiles
            .where((e) => e.id == c.activeAiProfileId)
            .firstOrNull;
        if (activeProfile == null || !activeProfile.enabled) {
          c.activeAiProfileId =
              c.aiProfiles.where((e) => e.enabled).firstOrNull?.id ?? '';
        }
        return c;
      });
      if (!context.mounted) return;
      showToast(context, s.aiProviderSaved, type: ToastType.success);
      setState(() => _closing = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      });
    } catch (_) {
      if (!context.mounted) return;
      showToast(
        context,
        s.isZh ? '保存提供商失败，请重试' : 'Could not save provider. Please try again.',
        type: ToastType.error,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _delete() {
    final context = this.context;
    final s = AppStrings.of(context.read<AppState>().config.language);
    final scheme = Theme.of(context).colorScheme;
    showDialog<void>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dCtx) => AppAlertDialog(
        title: Text(
          s.aiDeleteProviderConfirm,
          style: TextStyle(color: scheme.onSurface, fontSize: 15),
        ),
        content: Text(_draft.name, style: const TextStyle(fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: Text(s.cancel),
          ),
          TextButton(
            style: AppDialogAction.styleOf(
              dCtx,
              AppDialogActionRole.destructive,
            ),
            onPressed: () {
              Navigator.pop(dCtx);
              context.read<AppState>().updateConfig((c) {
                c.aiProfiles.removeWhere((e) => e.id == _draft.id);
                if (c.activeAiProfileId == _draft.id) {
                  c.activeAiProfileId =
                      c.aiProfiles
                          .where((profile) => profile.enabled)
                          .firstOrNull
                          ?.id ??
                      '';
                }
                return c;
              });
              showToast(context, s.aiProviderDeleted, type: ToastType.success);
              if (context.mounted) Navigator.of(context).pop();
            },
            child: Text(s.remove),
          ),
        ],
      ),
    );
  }

  // Connection tests and discovery receive a snapshot of the unsaved draft.
  // They must not persist credentials or change the active/default provider.
  bool _validateConnection(AppStrings s) {
    final error = aiProfileError(_draft, isZh: s.isZh);
    if (error == null) return true;
    showToast(context, error, type: ToastType.warning);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    _ensureLoaded(context);
    final useMobileLayout = _useMobileAiLayout(context);
    final state = context.read<AppState>();
    // 语言必须用 select 建立依赖：read/initState 只取一次快照，切语言后本页
    // 不会重建，会出现「底部分栏已跟随新语言、标题与表单仍是旧语言」的半中半英。
    final s = AppStrings.of(
      context.select<AppState, String>((st) => st.config.language),
    );
    final scheme = Theme.of(context).colorScheme;
    final title = _isNew
        ? s.aiNewProvider
        : (_draft.name.trim().isEmpty
              ? s.aiProviderDetail
              : _draft.name.trim());

    // Content measures the dock and tab navigation as footers. The immersive
    // toolbar still owns its top inset on mobile platforms.
    final header = _DesktopProviderHeader(
      title: title,
      subtitle: _isNew
          ? (s.isZh ? '新建提供商配置' : 'New provider configuration')
          : '${_draft.provider.isEmpty ? s.aiProviderDetail : _draft.provider}'
                ' · ${s.aiModelCount(_modelCount(_draft))}',
      onBack: () {
        if (!_saving && !_closing) Navigator.of(context).maybePop();
      },
      compactActions: [
        if (!_isNew)
          MobileGlassPillAction(
            key: const ValueKey('provider_delete'),
            icon: Icons.delete_outline,
            tooltip: s.remove,
            color: scheme.error,
            onTap: _delete,
          ),
        const MobileActionGroupBreak(),
        MobileGlassPillAction(
          key: const ValueKey('provider_save'),
          icon: Icons.check_rounded,
          tooltip: s.save,
          color: scheme.primary,
          onTap: _saving || _closing ? null : _save,
        ),
      ],
      inlineActionLimit: 3,
      actions: [
        if (!_isNew)
          IconButton(
            key: const ValueKey('provider_delete'),
            tooltip: s.remove,
            onPressed: _delete,
            icon: AppIcon(Icons.delete_outline, color: scheme.error),
          ),
        const SizedBox(width: 8),
        FilledButton.icon(
          key: const ValueKey('provider_save'),
          onPressed: _saving || _closing ? null : _save,
          icon: const AppIcon(Icons.save_outlined, size: 18),
          label: Text(s.save),
        ),
        const SizedBox(width: 16),
      ],
    );
    final Widget body;
    if (useMobileLayout) {
      final mobileContent = Column(
        children: [
          Expanded(child: _buildProviderTabContent(context, state, s, scheme)),
          _buildBottomTabBar(scheme, s),
        ],
      );
      body = isMobilePlatform
          ? ImmersiveTopBar(bar: header, child: mobileContent)
          : Column(
              children: [
                header,
                Expanded(child: mobileContent),
              ],
            );
    } else {
      body = SafeArea(
        bottom: false,
        child: Column(
          children: [
            header,
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildDesktopProviderSidebar(context, state, s, scheme),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1180),
                        child: _buildProviderTabContent(
                          context,
                          state,
                          s,
                          scheme,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final Widget page = PopScope(
      canPop: !_saving || _closing,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: AbsorbPointer(absorbing: _saving || _closing, child: body),
      ),
    );
    // 壁纸 → WindowChrome（Linux 36px 玻璃 CSD）→ Scaffold：WindowChrome 必须
    // 嵌在 withWallpaper 的内层，标题栏玻璃才能采样到壁纸；非 Linux 平台 no-op。
    return withWallpaper(context, _aiSettingsChrome(child: page));
  }

  Widget _buildProviderTabContent(
    BuildContext context,
    AppState state,
    AppStrings s,
    ColorScheme scheme,
  ) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: Offset(_tab == 0 ? -0.05 : 0.05, 0),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
      child: _tab == 0
          ? _buildBasicTab(context, state, s, scheme)
          : _buildModelsTab(context, state, s, scheme),
    );
  }

  /// PC 详情页左栏：提供商身份 + 「基本 / 模型」导航（常开，不再折叠）。
  ///
  /// 几何与 PC 设置页左栏逐项对齐（190 宽、margin(10,12,6,16)、圆角 18），
  /// 并补上提供商身份区 —— 否则宽屏上只有一个「两个 tab 的窄条」，像把手机
  /// 底栏竖过来放大，而不是 PC 的导航栏。
  ///
  /// 已移除右上角的折叠箭头：折叠态只剩一列图标、可读性差，且用户明确
  /// 要求去掉这个突兀的「<」；左栏固定 190 宽常开。
  Widget _buildDesktopProviderSidebar(
    BuildContext context,
    AppState state,
    AppStrings s,
    ColorScheme scheme,
  ) {
    final cardStyle = state.config.cardStyle;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final displayName = _draft.name.trim().isEmpty
        ? s.aiNewProvider
        : _draft.name.trim();

    Widget item({
      required int index,
      required IconData icon,
      required String title,
    }) {
      final selected = _tab == index;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          color: selected ? scheme.primary.withAlpha(24) : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: () => setState(() => _tab = index),
            child: SizedBox(
              height: 40,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    child: AppIcon(
                      icon,
                      size: 18,
                      color: selected
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? scheme.primary : scheme.onSurface,
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('provider_desktop_sidebar'),
      width: 190,
      margin: const EdgeInsets.fromLTRB(10, 12, 6, 16),
      child: AppCard(
        style: cardStyle,
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 提供商身份：侧栏顶部给出「正在编辑谁」的上下文。
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 4, 10),
              child: Row(
                children: [
                  _ProviderIconTile(
                    profile: _draft,
                    scheme: scheme,
                    isDark: isDark,
                    size: 34,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        _AiStatusPill(
                          enabled: _draft.enabled,
                          s: s,
                          scheme: scheme,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // 分组标题 + 折叠按钮（PC 设置页左栏同一结构）。
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 2, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.isZh ? '配置' : 'Configuration',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            item(index: 0, icon: Icons.tune_rounded, title: s.aiBasic),
            item(index: 1, icon: Icons.widgets_outlined, title: s.aiModelsTab),
          ],
        ),
      ),
    );
  }

  /// Navigation owns its height below the content and model dock.
  Widget _buildBottomTabBar(ColorScheme scheme, AppStrings s) =>
      AppLiquidTabBar(
        key: const ValueKey('ai_provider_top_tabs'),
        currentIndex: _tab,
        selectedColor: scheme.primary,
        unselectedColor: scheme.onSurfaceVariant,
        onTap: (index) {
          if (_tab != index) {
            _modelSearchFocus.unfocus();
            setState(() => _tab = index);
          }
        },
        items: [
          LiquidGlassTabItem(
            icon: const AppIcon(Icons.tune_rounded),
            label: s.aiBasic,
          ),
          LiquidGlassTabItem(
            icon: const AppIcon(Icons.widgets_outlined),
            label: s.aiModelsTab,
          ),
        ],
      );

  // ── Tab 1：基本 ──

  Widget _buildBasicTab(
    BuildContext context,
    AppState state,
    AppStrings s,
    ColorScheme scheme,
  ) {
    final cfg = state.config;
    final desktop = !_useMobileAiLayout(context);
    final isZh = s.isZh;
    final isActive =
        !_isNew && _draft.enabled && cfg.activeAiProfileId == _draft.id;

    return SingleChildScrollView(
      key: const ValueKey('ai_provider_config'),
      // 基本页只有三张卡：一次性布局，避免浅滚动区里惰性构建导致
      // 页尾按钮在窄屏上暂时不存在（无障碍焦点 / 测试都更难命中）。
      // PC 端左右各 16：分组卡 horizontalInset 传 0，避免 12+16 叠成双倍内缩。
      // 移动端左右留白交给卡片的 horizontalInset(12)，这里不再叠一层：
      // 旧值 12+12=24 让本页卡片比设置页窄一圈（用户反馈「卡片宽度参考设置页」）。
      // 上 12 / 下 48 与设置二级页完全一致：顶部与药丸之间留出呼吸区，
      // 底部不会在菜单栏处被「一刀切」（用户反馈的「上下都截断」）。
      // 移动端顶部再加沉浸顶栏高度（insetOf）：条目可滑到药丸底下。
      padding: desktop
          ? const EdgeInsets.fromLTRB(16, 8, 16, 24)
          : EdgeInsets.only(
              top:
                  (isMobilePlatform ? ImmersiveTopBar.insetOf(context) : 0) +
                  12,
              // The tab bar owns its measured footer space.
              bottom: 12,
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── 基本信息：名称 / 启用 / 请求格式 / Response API ──
          _AiSectionCard(
            cardStyle: cfg.cardStyle,
            horizontalInset: desktop ? 0 : 12,
            icon: Icons.badge_outlined,
            title: s.aiBasicInfo,
            children: [
              if (_isNew)
                _AiLabeledField(
                  label: s.aiPreset,
                  // 与「设置-样式」同款选择框（OptionMenuBar 胶囊触发钮 + 浮层列表）
                  child: OptionMenuBar<String>(
                    triggerHeight: AppControlSize.large.height,
                    value: _selectedPreset,
                    items: [
                      const OptionItem<String>('openai', 'OpenAI'),
                      const OptionItem<String>(
                        'anthropic',
                        'Anthropic (Claude)',
                      ),
                      const OptionItem<String>('deepseek', 'DeepSeek'),
                      OptionItem<String>(
                        'ollama',
                        isZh ? 'Ollama (本地)' : 'Ollama (Local)',
                      ),
                    ],
                    onChanged: (preset) {
                      setState(() => _selectedPreset = preset);
                      _mutateDraft((d) => applyProfilePreset(d, preset));
                    },
                  ),
                ),
              _AiLabeledField(
                label: s.aiProviderName,
                child: _AiField(
                  value: _draft.name,
                  scheme: scheme,
                  onCommit: (v) => _mutateDraft((d) => d..name = v),
                ),
              ),
              _AiSwitchRow(
                icon: Icons.power_settings_new,
                label: s.aiProviderEnabled,
                desc: s.aiProviderEnabledDesc,
                value: _draft.enabled,
                onChanged: _commitProviderEnabled,
              ),
              const _AiDivider(),
              // 供应商类型（请求协议）：下拉，与其它设置行统一
              _AiDropdownRow(
                label: s.aiProviderFormat,
                value: _draft.provider,
                entries: [
                  ('openai', isZh ? 'OpenAI 兼容' : 'OpenAI', Icons.hub_outlined),
                  ('anthropic', 'Anthropic', Icons.psychology_outlined),
                ],
                onSelected: (v) =>
                    _mutateDraft((d) => setAiProfileProtocol(d, v)),
              ),
              if (_draft.provider != 'anthropic') ...[
                const _AiDivider(),
                _AiSwitchRow(
                  icon: Icons.api,
                  label: 'Responses API',
                  desc: isZh
                      ? '当前聊天引擎不支持 Responses；旧配置可保留，或关闭以切回 Chat Completions'
                      : 'The current chat engine does not support Responses; turn off to use Chat Completions',
                  value: _draft.useResponsesApi,
                  onChanged: _draft.useResponsesApi
                      ? (v) =>
                            _mutateDraft((d) => setAiProfileResponsesApi(d, v))
                      : null,
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          // ── 连接：API 地址 / 路径 / Key ──
          _AiSectionCard(
            cardStyle: cfg.cardStyle,
            horizontalInset: desktop ? 0 : 12,
            icon: Icons.link_outlined,
            title: s.aiConnection,
            children: [
              _AiLabeledField(
                label: isZh ? 'API 地址' : 'API Base URL',
                child: _AiField(
                  key: const ValueKey('ai_base_url'),
                  value: _draft.apiUrl,
                  scheme: scheme,
                  validator: (v) => aiHttpUrlError(v, isZh: isZh),
                  keyboardType: TextInputType.url,
                  onCommit: (v) => _mutateDraft((d) => d..apiUrl = v),
                ),
              ),
              _AiLabeledField(
                label: s.aiActivePath,
                child: _AiField(
                  key: const ValueKey('ai_request_path'),
                  value: _draft.apiPath,
                  scheme: scheme,
                  hint: _draft.provider == 'anthropic'
                      ? '/messages'
                      : (_draft.useResponsesApi
                            ? '/responses'
                            : '/chat/completions'),
                  validator: (v) => aiApiPathError(v, isZh: isZh),
                  onCommit: (v) => _mutateDraft((d) => d..apiPath = v),
                ),
              ),
              // 实际请求地址预览：Base + 路径拼接结果，避免用户猜
              _EffectiveUrlPreview(
                s: s,
                scheme: scheme,
                url: _draft.effectiveUrl,
              ),
              // 测试连接属于辅助操作，收成一行小文字按钮，不再用整行
              // 主按钮压在页面底部；请求路径此时已经由预设自动填好。
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: const Size(0, 44),
                  ),
                  icon: const AppIcon(Icons.wifi_tethering, size: 14),
                  label: Text(s.aiPing, style: const TextStyle(fontSize: 11)),
                  onPressed: () {
                    if (!_validateConnection(s)) return;
                    pingAi(context, state, s, profile: _draft.copyWith());
                  },
                ),
              ),
              _AiLabeledField(
                label: 'API Key',
                child: _draft.multiKeyEnabled
                    ? _AiNavRow(
                        icon: Icons.vpn_key_outlined,
                        label: isZh
                            ? '管理 API Keys（${_draft.apiKeys.where((k) => k.isNotEmpty).length} 个）'
                            : 'Manage API Keys (${_draft.apiKeys.where((k) => k.isNotEmpty).length})',
                        value: isZh ? '点按进入' : 'Tap to edit',
                        onTap: () => _openMultiKeyPage(context, s),
                      )
                    : _AiField(
                        value: _draft.apiKey,
                        scheme: scheme,
                        obscure: true,
                        hint: 'sk-...',
                        onCommit: (v) => _mutateDraft((d) => d..apiKey = v),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // ── 管理：分组 / 多 Key / 余额 / 代理 / 自定义请求 ──
          _AiSectionCard(
            cardStyle: cfg.cardStyle,
            horizontalInset: desktop ? 0 : 12,
            icon: Icons.tune,
            title: s.isZh ? '高级管理' : 'Advanced management',
            subtitle: s.isZh
                ? '分组、多 Key、余额、代理与自定义请求'
                : 'Groups, multiple keys, balance, proxy and request headers',
            collapsible: true,
            children: [
              _AiNavRow(
                icon: Icons.label_outline,
                label: isZh ? '分组' : 'Group',
                value: _draft.group.isEmpty
                    ? (isZh ? '未分组' : 'Ungrouped')
                    : _draft.group,
                onTap: () => _editGroup(context, s),
              ),
              const _AiDivider(),
              // 多 Key 模式：开启后进入二级菜单管理 Key 列表
              _AiSwitchRow(
                icon: Icons.vpn_key_outlined,
                label: isZh ? '多 Key 模式' : 'Multi-Key Mode',
                desc: isZh
                    ? '多个 Key 轮换请求，规避单 Key 限流'
                    : 'Rotate keys to avoid rate limits',
                value: _draft.multiKeyEnabled,
                onChanged: (v) {
                  _mutateDraft((d) => d..multiKeyEnabled = v);
                  if (v) {
                    // 首次开启：至少放一个空位，直接进二级菜单
                    if (_draft.apiKeys.isEmpty) {
                      _draft.apiKeys.add('');
                    }
                    _openMultiKeyPage(context, s);
                  }
                },
              ),
              const _AiDivider(),
              _AiNavRow(
                icon: Icons.account_balance_wallet_outlined,
                label: isZh ? '获取账户余额' : 'Account Balance',
                value: _fetchingBalance ? (isZh ? '查询中…' : 'Loading…') : '',
                onTap: _fetchingBalance ? null : () => _fetchBalance(s),
              ),
              const _AiDivider(),
              _AiNavRow(
                icon: Icons.wifi_tethering,
                label: isZh ? '网络代理' : 'Network Proxy',
                value: _draft.proxyUrl.isEmpty
                    ? (isZh ? '直连' : 'Direct')
                    : _draft.proxyUrl,
                onTap: () => _editProxy(context, s),
              ),
              const _AiDivider(),
              _AiNavRow(
                icon: Icons.http,
                label: isZh ? '自定义请求' : 'Custom Request',
                value: _draft.customHeaders.isEmpty
                    ? (isZh ? '无' : 'None')
                    : (isZh
                          ? '${_draft.customHeaders.length} 项'
                          : '${_draft.customHeaders.length} items'),
                onTap: () => _editHeaders(context, s),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (!_isNew && _draft.enabled && !isActive) ...[
            // 移动端保持通栏主按钮；PC 端通栏按钮会显得像「手机页放大」，
            // 收成右下角一颗固定宽度的次级主行动（与设置页按钮密度一致）。
            Align(
              alignment: desktop ? Alignment.centerRight : Alignment.center,
              child: SizedBox(
                width: desktop ? 260 : double.infinity,
                child: FilledButton.tonalIcon(
                  style: AppControlSize.large.buttonStyle(filled: true),
                  icon: AppIcon(
                    Icons.radio_button_off,
                    size: AppControlSize.large.iconSize,
                  ),
                  label: Text(
                    s.aiProviderUse,
                    style: const TextStyle(fontSize: 13),
                  ),
                  onPressed: () {
                    state.updateConfig((c) => c..activeAiProfileId = _draft.id);
                    setState(() {});
                    showToast(
                      context,
                      s.aiProviderUse,
                      type: ToastType.success,
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  /// 打开「多 Key 管理」二级菜单：列表增删改，逐项实时写回 [AiProfile.apiKeys]
  ///（详情页草稿），保存仍由顶栏「保存」统一落库。
  Future<void> _openMultiKeyPage(BuildContext context, AppStrings s) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => MobileMultiKeyPage(
          keys: List<String>.of(_draft.apiKeys),
          onChanged: (list) => _mutateDraft((d) => d..apiKeys = list),
        ),
      ),
    );
  }

  /// 编辑单个模型：移动端全屏表单，宽屏保留底部面板。
  Future<void> _openModelSheet(
    BuildContext context,
    AppStrings s, {
    AiModelEntry? entry,
  }) async {
    final isNew = entry == null;
    final original = entry ?? AiModelEntry(id: '');
    final AppState state = context.read<AppState>();
    final immersive = _useMobileAiLayout(context);
    Widget editor() => ChangeNotifierProvider<AppState>.value(
      value: state,
      child: ModelEditorSheet(
        entry: original.copy(),
        isNew: isNew,
        immersive: immersive,
        defaultContextWindow: _draft.contextWindow,
        defaultMaxTokens: _draft.maxTokens,
        defaultTemperature: _draft.temperature,
        isZh: s.isZh,
        cardStyle: state.config.cardStyle,
        pillStyle: state.config.pillStyle,
        takenIds: _draft.models
            .where((m) => isNew || m.id != original.id)
            .map((m) => m.id)
            .toSet(),
      ),
    );
    // A long mobile form needs the whole viewport. Keeping it in a 96% modal
    // sheet leaves a dim strip above the editor and makes two layers negotiate
    // keyboard height. The full-screen route shares the existing wallpaper and
    // page transition; Scaffold inside the editor owns keyboard avoidance once.
    final AiModelEntry? result = immersive
        ? await Navigator.of(context).push<AiModelEntry>(
            MaterialPageRoute<AiModelEntry>(
              allowSnapshotting: false,
              fullscreenDialog: true,
              builder: (routeContext) => withWallpaper(routeContext, editor()),
            ),
          )
        : await showModalBottomSheet<AiModelEntry>(
            context: context,
            sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
                ? AnimationStyle.noAnimation
                : null,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: Colors.transparent,
            barrierColor: Theme.of(context).colorScheme.scrim
                .withValues(alpha: 0.45),
            builder: (_) => editor(),
          );
    if (result == null || !mounted) return;
    final String oldId = original.id;
    _mutateDraft((d) {
      final int target = isNew ? -1 : d.models.indexWhere((m) => m.id == oldId);
      if (isNew || target < 0) {
        d.models.add(result);
      } else {
        d.models[target] = result;
        if (d.model == oldId) d.model = result.id;
      }
    });
  }

  /// 删除单个模型（行尾菜单触发；先确认再写入草稿）。
  Future<void> _removeModel(AppStrings s, AiModelEntry entry) async {
    final scheme = Theme.of(context).colorScheme;
    final bool? ok = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dCtx) => AppAlertDialog(
        title: Text(
          s.isZh ? '删除模型？' : 'Delete model?',
          style: TextStyle(color: scheme.onSurface, fontSize: 15),
        ),
        content: Text(entry.label, style: const TextStyle(fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text(s.cancel),
          ),
          AppDialogAction(
            role: AppDialogActionRole.destructive,
            child: TextButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: Text(s.remove),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final String id = entry.id;
    _mutateDraft((d) {
      d.models.removeWhere((m) => m.id == id);
      if (d.model == id) d.model = d.models.firstOrNull?.id ?? '';
    });
  }

  // ── Tab 2：模型 ──

  Widget _buildModelsTab(
    BuildContext context,
    AppState state,
    AppStrings s,
    ColorScheme scheme,
  ) {
    final cfg = state.config;
    final desktop = !_useMobileAiLayout(context);
    final query = _normSearch(_modelSearchCtrl.text.trim());
    final models = _draft.models;
    final visibleModels = query.isEmpty
        ? models
        : models
              .where(
                (entry) =>
                    _normSearch(entry.label).contains(query) ||
                    _normSearch(entry.id).contains(query),
              )
              .toList(growable: false);
    final noResults = query.isNotEmpty && visibleModels.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView.builder(
            key: const ValueKey('ai_provider_models'),
            addRepaintBoundaries: false,
            addAutomaticKeepAlives: false,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
              desktop ? 16 : 12,
              (isMobilePlatform ? ImmersiveTopBar.insetOf(context) : 0) + 12,
              desktop ? 16 : 12,
              12,
            ),
            itemCount: visibleModels.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SettingsSectionHeading(
                        title: s.aiModelsTab,
                        icon: Icons.widgets_outlined,
                      ),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _fetchingModels
                              ? (s.isZh ? '正在获取模型…' : 'Fetching models…')
                              : noResults
                              ? (s.isZh
                                    ? '没有匹配的模型。清空搜索或换个关键词。'
                                    : 'No matching models. Clear search or try another term.')
                              : models.isEmpty
                              ? (s.isZh
                                    ? '还没有模型。添加自定义模型，或从云端获取。'
                                    : 'No models yet. Add a custom model or fetch from the cloud.')
                              : s.aiModelCount(visibleModels.length),
                          key: noResults
                              ? const ValueKey('provider_models_no_results')
                              : null,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                );
              }
              final entry = visibleModels[index - 1];
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _AiModelRow(
                  cardStyle: cfg.cardStyle,
                  entry: entry,
                  isActive: entry.id == _draft.model,
                  isZh: s.isZh,
                  onOpen: () => _openModelSheet(context, s, entry: entry),
                  onUse: () => _mutateDraft((d) => d..model = entry.id),
                  onDelete: () => _removeModel(s, entry),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          bottom: desktop,
          minimum: EdgeInsets.fromLTRB(
            desktop ? 16 : 12,
            8,
            desktop ? 16 : 12,
            8,
          ),
          child: _buildModelsDock(context, state, s, scheme),
        ),
      ],
    );
  }

  /// Search consumes the remaining width beside compact actions. The footer is
  /// measured by the Column, so text scaling and the keyboard cannot cover rows.
  Widget _buildModelsDock(
    BuildContext context,
    AppState state,
    AppStrings s,
    ColorScheme scheme,
  ) {
    final pillStyle = state.config.pillStyle;
    final side = context.select<AppState, String>(
      (state) => state.config.mobileBottomActionSide,
    );
    Widget action({
      required String key,
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      Color? color,
    }) => MobileGlassPill(
      style: pillStyle,
      radius: 999,
      padding: EdgeInsets.zero,
      child: MobileGlassPillAction(
        key: ValueKey(key),
        icon: icon,
        tooltip: label,
        color: color ?? scheme.onSurface,
        size: 48,
        iconSize: 22,
        padding: EdgeInsets.zero,
        onTap: onTap,
      ),
    );
    final search = Expanded(
      child: MobileGlassPill(
        style: pillStyle,
        radius: 999,
        padding: const EdgeInsets.all(4),
        child: AppSearchField(
          inline: true,
          fieldKey: const ValueKey('provider_model_search_field'),
          controller: _modelSearchCtrl,
          focusNode: _modelSearchFocus,
          hint: s.isZh ? '搜索模型' : 'Search models',
          clearLabel: s.isZh ? '清空搜索' : 'Clear search',
          onChanged: (_) => setState(() {}),
          onClear: () => setState(_modelSearchCtrl.clear),
        ),
      ),
    );
    final add = action(
      key: 'provider_models_add_round',
      icon: Icons.add,
      label: s.isZh ? '添加自定义模型' : 'Add custom model',
      onTap: () => _openModelSheet(context, s),
      color: scheme.primary,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep room to read and edit search on compact windows and at large text.
        // Secondary actions remain reachable in the adjacent shared action menu.
        final compact =
            constraints.maxWidth < 480 ||
            (MediaQuery.textScalerOf(context).scale(13) > 19.5 &&
                constraints.maxWidth < 640);
        final menuItems = <OptionItem<String>>[
          if (!_fetchingModels)
            OptionItem(
              'fetch',
              s.isZh ? '从云端获取模型列表' : 'Fetch models',
              icon: Icons.cloud_download_outlined,
            ),
          if (_draft.models.isNotEmpty)
            OptionItem(
              'clear',
              s.isZh ? '清空模型列表' : 'Clear models',
              icon: Icons.delete_sweep_outlined,
              danger: true,
            ),
        ];
        final actions = Row(
          mainAxisSize: MainAxisSize.min,
          children: compact
              ? [
                  MobileGlassPill(
                    style: pillStyle,
                    radius: 999,
                    padding: EdgeInsets.zero,
                    child: menuItems.isEmpty
                        ? SizedBox.square(
                            dimension: 48,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: CircularProgressIndicator(
                                semanticsLabel: s.isZh
                                    ? '正在获取模型…'
                                    : 'Fetching models…',
                              ),
                            ),
                          )
                        : ScaleMenuButton<String>(
                            key: const ValueKey('provider_models_more'),
                            icon: Icons.more_horiz,
                            tooltip: s.isZh ? '更多模型操作' : 'More model actions',
                            size: 48,
                            iconSize: 22,
                            items: menuItems,
                            onSelected: (value) {
                              if (value == 'fetch') {
                                _fetchModels(context, state, s);
                              } else if (value == 'clear') {
                                _clearModels(s);
                              }
                            },
                          ),
                  ),
                  const SizedBox(width: 8),
                  add,
                ]
              : [
                  action(
                    key: 'provider_models_fetch_round',
                    icon: _fetchingModels
                        ? Icons.cloud_sync_outlined
                        : Icons.cloud_download_outlined,
                    label: _fetchingModels
                        ? (s.isZh ? '正在获取模型…' : 'Fetching models…')
                        : (s.isZh ? '从云端获取模型列表' : 'Fetch models'),
                    onTap: _fetchingModels
                        ? null
                        : () => _fetchModels(context, state, s),
                  ),
                  const SizedBox(width: 8),
                  action(
                    key: 'provider_models_clear_round',
                    icon: Icons.delete_sweep_outlined,
                    label: s.isZh ? '清空模型列表' : 'Clear models',
                    onTap: _draft.models.isEmpty ? null : () => _clearModels(s),
                    color: scheme.error,
                  ),
                  const SizedBox(width: 8),
                  add,
                ],
        );
        return FocusTraversalGroup(
          child: Row(
            key: const ValueKey('provider_models_dock'),
            children: side == 'left'
                ? [actions, const SizedBox(width: 8), search]
                : [search, const SizedBox(width: 8), actions],
          ),
        );
      },
    );
  }

  /// 清空模型列表（先确认，避免误触把云端拉取的数百条一次清掉）。
  Future<void> _clearModels(AppStrings s) async {
    final scheme = Theme.of(context).colorScheme;
    final bool? ok = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dCtx) => AppAlertDialog(
        title: Text(
          s.isZh ? '清空模型列表？' : 'Clear all models?',
          style: TextStyle(color: scheme.onSurface, fontSize: 15),
        ),
        content: Text(
          s.aiModelCount(_draft.models.length),
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text(s.cancel),
          ),
          AppDialogAction(
            role: AppDialogActionRole.destructive,
            child: TextButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: Text(s.remove),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _mutateDraft((d) {
      d.models.clear();
      d.model = '';
    });
  }

  // ── 编辑动作 ──

  /// 分组：单行文本输入。
  Future<void> _editGroup(BuildContext context, AppStrings s) async {
    final v = await _promptText(
      context,
      title: s.isZh ? '分组' : 'Group',
      initial: _draft.group,
      hint: s.isZh ? '例：白嫖 / 生产' : 'e.g. free / production',
      s: s,
    );
    if (v != null) _mutateDraft((d) => d..group = v.trim());
  }

  /// 网络代理：单行文本输入（空 = 直连）。
  Future<void> _editProxy(BuildContext context, AppStrings s) async {
    final v = await _promptText(
      context,
      title: s.isZh ? '网络代理' : 'Network Proxy',
      initial: _draft.proxyUrl,
      hint: 'http://127.0.0.1:7890',
      s: s,
      validator: (v) => aiHttpUrlError(v, isZh: s.isZh, allowEmpty: true),
    );
    if (v != null) _mutateDraft((d) => d..proxyUrl = v.trim());
  }

  /// 自定义请求头：一行一个 Key: Value，便于整体编辑。
  Future<void> _editHeaders(BuildContext context, AppStrings s) async {
    final initial = _draft.customHeaders.entries
        .map((e) => '${e.key}: ${e.value}')
        .join('\n');
    final v = await _promptText(
      context,
      title: s.isZh ? '自定义请求头' : 'Custom Headers',
      initial: initial,
      hint: 'X-Title: FFmpeg++\nHTTP-Referer: https://example.com',
      s: s,
      maxLines: 6,
      validator: (text) {
        try {
          parseAiCustomHeaders(text, isZh: s.isZh);
          return null;
        } on FormatException catch (error) {
          return error.message;
        }
      },
    );
    if (v == null) return;
    final headers = parseAiCustomHeaders(v, isZh: s.isZh);
    _mutateDraft((d) => d..customHeaders = headers);
  }

  /// 从供应商拉取模型列表，合并进草稿（保留已有能力标记）。
  Future<void> _fetchModels(
    BuildContext context,
    AppState state,
    AppStrings s,
  ) async {
    if (!_validateConnection(s)) return;
    final snapshot = _draft.copyWith();
    setState(() => _fetchingModels = true);
    try {
      // 复用设置页的模型列表拉取；onPicked 用于「顺带把选中的设为当前模型」。
      await listAiModels(
        context,
        state,
        s,
        profile: snapshot,
        onPicked: (m) {
          if (mounted) _mutateDraft((d) => d..model = m);
        },
        onListed: (ids) {
          if (!mounted) return;
          _mutateDraft((d) {
            // 供应商一次可能返回数百个模型：先把已有 id 收成 Set，
            // 逐条 any() 查重是 O(N²)，这里改成均摊 O(1)。
            final existing = d.models.map((m) => m.id).toSet();
            for (final id in ids) {
              if (id.trim().isEmpty) continue;
              // add 返回 false 表示已有，顺带过滤 ids 自身的重复项
              if (!existing.add(id)) continue;
              // 依据模型名推断能力，作为初值；模态与能力保持兼容
              // （vision 能力同时把 image 放进输入模态）。
              final List<String> caps = _guessCapabilities(id);
              d.models.add(
                AiModelEntry(
                  id: id,
                  capabilities: caps,
                  inputModalities: caps.contains(AiModelCapability.vision)
                      ? const [LiquidModalities.text, LiquidModalities.image]
                      : const [LiquidModalities.text],
                  outputModalities: const [LiquidModalities.text],
                ),
              );
            }
          });
        },
      );
    } finally {
      if (mounted) setState(() => _fetchingModels = false);
    }
  }

  /// 依据模型名推断能力标记（仅作为初值，用户可改）。
  static List<String> _guessCapabilities(String id) {
    final lower = id.toLowerCase();
    if (lower.contains('embed')) return [AiModelCapability.embedding];
    final caps = <String>[AiModelCapability.chat, AiModelCapability.tools];
    if (lower.contains('vision') ||
        lower.contains('-vl') ||
        lower.contains('4o') ||
        lower.contains('gemini') ||
        lower.contains('claude')) {
      caps.add(AiModelCapability.vision);
    }
    if (lower.contains('think') ||
        lower.contains('reason') ||
        lower.startsWith('o1') ||
        lower.startsWith('o3') ||
        lower.contains('r1')) {
      caps.add(AiModelCapability.reasoning);
    }
    return caps;
  }

  /// 查询账户余额。不同供应商端点差异大，这里按协议尝试常见端点，
  /// 失败时明确告知「该供应商不支持/需手动查询」而不是静默失败。
  Future<void> _fetchBalance(AppStrings s) async {
    setState(() => _fetchingBalance = true);
    try {
      final result = await fetchAiBalance(
        _draft,
        trace: context.read<AppState>().diagnosticTrace,
      );
      if (!mounted) return;
      showToast(
        context,
        result ??
            (s.isZh
                ? '该供应商未提供余额查询接口，请在其控制台查看'
                : 'Provider has no balance endpoint; check its console'),
        type: result != null ? ToastType.success : ToastType.info,
      );
    } catch (e) {
      if (!mounted) return;
      showToast(
        context,
        '${s.isZh ? '查询失败' : 'Failed'}: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) setState(() => _fetchingBalance = false);
    }
  }

  /// 通用文本输入对话框。返回 null = 取消。
  Future<String?> _promptText(
    BuildContext context, {
    required String title,
    required String initial,
    required String hint,
    required AppStrings s,
    int maxLines = 1,
    String? Function(String)? validator,
  }) {
    var text = initial;
    final scheme = Theme.of(context).colorScheme;
    String? validationError;
    return showDialog<String>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, updateDialog) => AppAlertDialog(
          title: Text(
            title,
            style: TextStyle(fontSize: 15, color: scheme.onSurface),
          ),
          content: TextFormField(
            initialValue: text,
            autofocus: true,
            maxLines: maxLines,
            minLines: maxLines > 1 ? maxLines : 1,
            style: const TextStyle(fontSize: 13),
            onChanged: (value) {
              text = value;
              if (validationError != null) {
                updateDialog(() => validationError = validator?.call(text));
              }
            },
            decoration: InputDecoration(
              hintText: hint,
              errorText: validationError,
              errorMaxLines: 3,
              hintStyle: SettingsTypography.description.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (!mounted || !dCtx.mounted) return;
                final error = validator?.call(text);
                if (error != null) {
                  updateDialog(() => validationError = error);
                  return;
                }
                Navigator.pop(dCtx, text);
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「标签 + 右侧值 + 箭头」导航行（点击进入子设置/执行动作）。
class _AiNavRow extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  const _AiNavRow({
    required this.label,
    this.value = '',
    this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                if (icon != null) ...[
                  ExcludeSemantics(
                    child: AppIcon(
                      icon,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final labelWidget = Text(
                        label,
                        style: theme.textTheme.bodyMedium,
                      );
                      if (value.isEmpty) return labelWidget;
                      final detail = Text(
                        value,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      );
                      if (constraints.maxWidth < 420 ||
                          MediaQuery.textScalerOf(context).scale(13) > 18) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            labelWidget,
                            const SizedBox(height: 4),
                            detail,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: labelWidget),
                          const SizedBox(width: 16),
                          Flexible(child: detail),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                ExcludeSemantics(
                  child: AppIcon(
                    Directionality.of(context) == TextDirection.rtl
                        ? Icons.chevron_left
                        : Icons.chevron_right,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 「标签(+说明) + 右侧开关」行。
class _AiSwitchRow extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String? desc;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _AiSwitchRow({
    required this.label,
    this.desc,
    required this.value,
    required this.onChanged,
    this.icon,
  });

  @override
  Widget build(BuildContext context) => _AiToggleRow(
    icon: icon,
    label: label,
    desc: desc,
    value: value,
    onChanged: onChanged,
  );
}

/// 模态 → (显示名, 图标)。模型行摘要与底部编辑面板共用。
(String, IconData) _modalityLabel(
  String modality,
  bool isZh,
) => switch (modality) {
  LiquidModalities.text => (isZh ? '文本' : 'Text', Icons.text_fields_rounded),
  LiquidModalities.image => (isZh ? '图像' : 'Image', Icons.image_outlined),
  LiquidModalities.voice => (isZh ? '语音' : 'Voice', Icons.graphic_eq_rounded),
  _ => (modality, Icons.label_outline),
};

String _modalitySummary(AiModelEntry entry, bool isZh) {
  String join(List<String> values) => values
      .map((value) => _modalityLabel(value, isZh).$1)
      .join(isZh ? ' · ' : ' · ');
  return '${join(entry.inputModalities)} → ${join(entry.outputModalities)}';
}

enum _ModelRowAction { use, edit, delete }

/// 模型行（设计稿的 GPT-6 / Claude-opus 样式）：
/// 显示名称（空则回退 id；两者都有时 id 作为副标题）+ 模态摘要 + kebab 菜单。
///
/// 不做成固定高度：显示名称、副标题、模态摘要都可缺省，行高由内容自然撑开，
/// 也兼容大字号 / 窄屏换行。
class _AiModelRow extends StatelessWidget {
  final String cardStyle;
  final AiModelEntry entry;
  final bool isActive;
  final bool isZh;
  final VoidCallback onOpen;
  final VoidCallback onUse;
  final VoidCallback onDelete;

  const _AiModelRow({
    required this.cardStyle,
    required this.entry,
    required this.isActive,
    required this.isZh,
    required this.onOpen,
    required this.onUse,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final bool hasIdSubtitle = entry.displayName.trim().isNotEmpty;
    // 模型图标按**模型 id** 判定（用户要求）：id 里出现 gpt / deepseek / claude…
    // 就显示对应品牌 logo，与供应商叫什么名字无关 —— 自建中转站下的 gpt-4o
    // 依然显示 OpenAI 图标。认不出的模型（内部代号、微调名）继续用通用机器人图标。
    final brand = brandForModelId(entry.id);
    // 深色主题提亮、浅色主题压暗，保证小尺寸 logo 在 32dp 浅底上的对比度；
    // 非当前模型再往「次要文字色」靠一档，保留原来「当前 / 普通」的视觉区分。
    final brandInk = brand == null
        ? null
        : (isDark
              ? Color.lerp(brand.accent, Colors.white, 0.34)!
              : Color.lerp(brand.accent, Colors.black, 0.12)!);
    final iconInk = brandInk == null
        ? (isActive ? scheme.primary : scheme.onSurfaceVariant)
        : (isActive
              ? brandInk
              : Color.lerp(brandInk, scheme.onSurfaceVariant, 0.45)!);
    return AppCard(
      key: ValueKey('model_row_${entry.id}'),
      style: cardStyle,
      radius: 16,
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: scheme.primary.withAlpha(isDark ? 26 : 16),
                borderRadius: BorderRadius.circular(10),
              ),
              // 尺寸 / 底色与原来的机器人图标块完全一致，只换「画什么」：
              // 认得出品牌就画品牌 logo，认不出才回退通用图标。
              //
              // 必须给 alignment：Container 的 width/height 会折成 tight 约束，
              // 没有 alignment 时 BrandLogo 的 size 参数会被撑成整块 32×32，
              // 而 Icon 自带 Center 仍是 17px —— 相邻行图标一大一小。
              alignment: Alignment.center,
              child: brand == null
                  ? AppIcon(
                      isActive ? Icons.smart_toy : Icons.smart_toy_outlined,
                      size: 17,
                      color: iconInk,
                    )
                  : BrandLogo(brand: brand, size: 18, color: iconInk),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Opacity(
                opacity: entry.enabled ? 1 : 0.6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 5),
                          _CurrentBadge(
                            label: isZh ? '当前' : 'Current',
                            scheme: scheme,
                          ),
                        ],
                        if (!entry.enabled) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: scheme.outlineVariant.withAlpha(90),
                                width: 0.6,
                              ),
                            ),
                            child: Text(
                              isZh ? '已停用' : 'Off',
                              style: TextStyle(
                                fontSize: 9,
                                height: 1.1,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (hasIdSubtitle) ...[
                      const SizedBox(height: 2),
                      Text(
                        entry.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 3),
                    Text(
                      _modalitySummary(entry, isZh),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: scheme.outline),
                    ),
                  ],
                ),
              ),
            ),
            // 更多操作：不再用系统 PopupMenuButton（瞬时弹出 + 直角阴影，
            // 用户反馈「过于古老」），改用与全站下拉同款的缩放展开浮层
            // （0.86→1.0、easeOutBack、圆角 14、危险项 error 色）。
            ScaleMenuButton<_ModelRowAction>(
              key: ValueKey('model_menu_${entry.id}'),
              icon: Icons.more_vert,
              tooltip: isZh ? '更多操作' : 'More actions',
              items: [
                if (!isActive)
                  OptionItem(
                    _ModelRowAction.use,
                    isZh ? '设为当前模型' : 'Use as current',
                    icon: Icons.check_circle_outline,
                  ),
                OptionItem(
                  _ModelRowAction.edit,
                  isZh ? '编辑模型' : 'Edit model',
                  icon: Icons.tune,
                ),
                OptionItem(
                  _ModelRowAction.delete,
                  isZh ? '删除模型' : 'Delete model',
                  icon: Icons.delete_outline,
                  danger: true,
                ),
              ],
              onSelected: (action) {
                switch (action) {
                  case _ModelRowAction.use:
                    onUse();
                  case _ModelRowAction.edit:
                    onOpen();
                  case _ModelRowAction.delete:
                    onDelete();
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// 二级菜单：多 Key 管理 / 单模型生成参数
// ═══════════════════════════════════════════

/// 多 Key 管理二级菜单：Key 列表的增删改，逐项实时写回提供商草稿；
/// 落库仍由详情页顶栏「保存」统一完成。
class MobileMultiKeyPage extends StatefulWidget {
  final List<String> keys;
  final ValueChanged<List<String>> onChanged;
  const MobileMultiKeyPage({
    super.key,
    required this.keys,
    required this.onChanged,
  });

  @override
  State<MobileMultiKeyPage> createState() => _MobileMultiKeyPageState();
}

class _MobileMultiKeyPageState extends State<MobileMultiKeyPage> {
  late final List<String> _keys = List<String>.of(widget.keys);

  void _commit() => widget.onChanged(List<String>.of(_keys));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 同详情页：语言要用 select 订阅，否则切语言后本页不重建。
    final s = AppStrings.of(
      context.select<AppState, String>((st) => st.config.language),
    );
    final filled = _keys.where((k) => k.isNotEmpty).length;
    final header = _DesktopProviderHeader(
      title: s.isZh ? 'API Keys 管理（$filled）' : 'API Keys ($filled)',
      onBack: () => Navigator.of(context).maybePop(),
    );
    final content = ListView(
      // 开窗卡所在列表必须关（见 app_card 的 _WallpaperWindowPainter）
      addRepaintBoundaries: false,
      padding: MobileUi.subListPadding(
        top: (isMobilePlatform ? ImmersiveTopBar.insetOf(context) : 0) + 4,
        bottom: 16,
      ),
      children: [
        _AiSectionCard(
          cardStyle: context.read<AppState>().config.cardStyle,
          icon: Icons.vpn_key_outlined,
          title: s.isZh ? 'Key 列表' : 'Key List',
          children: [
            Text(
              s.isZh
                  ? '请求时按顺序轮换使用这些 Key。清空输入框再返回即删除该 Key。'
                  : 'Keys are rotated in order. Clear a field to remove it.',
              style: SettingsTypography.description.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < _keys.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        label: 'API Key ${i + 1}',
                        child: _AiField(
                          // 绑定索引与内容，删除中间项时不会串位
                          key: ValueKey('mk_${i}_${_keys[i].hashCode}'),
                          value: _keys[i],
                          scheme: scheme,
                          obscure: true,
                          hint: 'sk-...',
                          onCommit: (v) {
                            _keys[i] = v;
                            _commit();
                          },
                        ),
                      ),
                    ),
                    IconButton(
                      icon: AppIcon(
                        Icons.remove_circle_outline,
                        size: 18,
                        color: scheme.error,
                      ),
                      tooltip: s.remove,
                      onPressed: () {
                        setState(() => _keys.removeAt(i));
                        _commit();
                      },
                    ),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const AppIcon(Icons.add, size: 16),
                label: Text(
                  s.isZh ? '添加 Key' : 'Add Key',
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: () => setState(() => _keys.add('')),
              ),
            ),
          ],
        ),
      ],
    );
    final Widget page = Scaffold(
      backgroundColor: Colors.transparent,
      body: isMobilePlatform
          ? ImmersiveTopBar(bar: header, child: content)
          : Column(
              children: [
                header,
                Expanded(child: content),
              ],
            ),
    );
    // 壁纸 → WindowChrome（Linux 36px 玻璃 CSD）→ Scaffold；非 Linux no-op。
    return withWallpaper(context, _aiSettingsChrome(child: page));
  }
}

// ═══════════════════════════════════════════
// 高级设置页（三级菜单）
// ═══════════════════════════════════════════

/// 移动端 AI 高级设置：图生成模式、思考、自动命名、会话模式、
/// 询问跳过项、自定义系统提示词。
class MobileAiAdvancedPage extends StatelessWidget {
  const MobileAiAdvancedPage({super.key});

  Future<void> _showBuiltinPrompt(BuildContext context, AppStrings s) =>
      showDialog<void>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (dialogContext) => AppAlertDialog(
          title: Text(
            s.isZh ? '内置系统提示词（只读）' : 'Built-in system prompt (read only)',
          ),
          content: SizedBox(
            width: 720,
            height: MediaQuery.sizeOf(context).height * 0.6,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.isZh ? '发送时还会加入自定义提示词、当前画布和本会话启用的工具。此处查看不会修改自定义内容。' : 'Each request also includes your custom prompt, current canvas and enabled tools. Viewing this does not modify your prompt.',
                  ),
                  const SizedBox(height: 12),
                  SelectableText(
                    graphAssistantSystemPrompt.replaceAll(
                      '__TOOLS__',
                      s.isZh
                          ? '（由当前会话提供）'
                          : '(provided by the current conversation)',
                    ),
                    style: const TextStyle(fontSize: 12, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(s.isZh ? '关闭' : 'Close'),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    // 壁纸 + 窗口 chrome 放在 Consumer **外面**：旧写法把 withWallpaper 放在
    // Consumer 的 builder 里，于是「点任意元素 → 写配置 → notifyListeners」都会
    // 重建整棵背景层（壁纸 Image + 玻璃标题栏 + 开窗作用域），表现为
    // 「在 MCP/AI 高级界面点任何东西背景都会变一下」（用户反馈的原话）。
    // 现在点击只重建内容树，背景层实例保持不变。
    return withWallpaper(
      context,
      _aiSettingsChrome(
        child: Consumer<AppState>(
          builder: (context, state, _) {
            final cfg = state.config;
            final s = AppStrings.of(cfg.language);
            final scheme = Theme.of(context).colorScheme;
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final mobileLayout = _useMobileAiLayout(context);
            final activeProfile = cfg.aiProfiles
                .where((p) => p.id == cfg.activeAiProfileId && p.enabled)
                .firstOrNull;

            // 内容体抽成局部变量：移动端「沉浸式」骨架（列表浮在顶栏下、条目可
            // 以滑到药丸底下）与桌面端通栏 Column 布局共用同一份列表。
            final Widget content = Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: mobileLayout ? double.infinity : 1180,
                ),
                child: ListView(
                  // 开窗卡所在列表必须关（见 app_card 的 _WallpaperWindowPainter）
                  addRepaintBoundaries: false,
                  padding: mobileLayout
                      ? EdgeInsets.fromLTRB(
                          MobileUi.subPagePaddingH,
                          // 沉浸式顶栏：预留顶栏（含状态栏）高度，
                          // 首屏第一张卡落在药丸下沿，往下滑就钻到药丸底下。
                          (isMobilePlatform
                                  ? ImmersiveTopBar.insetOf(context)
                                  : 0) +
                              4,
                          MobileUi.subPagePaddingH,
                          16,
                        )
                      : const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    _AiSectionCard(
                      cardStyle: cfg.cardStyle,
                      horizontalInset: 0,
                      icon: Icons.tune,
                      title: s.isZh ? '提供商与模型' : 'Provider and model',
                      subtitle: s.isZh
                          ? '此页偏好即时保存；API 地址、模型、上下文和输出预算在提供商详情中单独保存'
                          : 'Preferences here save immediately; API, model, context and output limits are saved in provider details',
                      children: [
                        _AiNavRow(
                          icon: Icons.hub_outlined,
                          label: s.isZh ? 'API 与提供商' : 'API and providers',
                          value:
                              activeProfile?.name ??
                              (s.isZh ? '尚未选择' : 'Not selected'),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              allowSnapshotting: false,
                              builder: (_) =>
                                  MobileAiProvidersPage(state: state),
                            ),
                          ),
                        ),
                        const _AiDivider(),
                        _AiNavRow(
                          icon: Icons.widgets_outlined,
                          label: s.isZh ? '模型与参数' : 'Models and parameters',
                          value: activeProfile?.model.isNotEmpty == true
                              ? activeProfile!.model
                              : (s.isZh ? '选择模型' : 'Choose a model'),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              allowSnapshotting: false,
                              builder: (_) => activeProfile == null
                                  ? MobileAiProvidersPage(state: state)
                                  : MobileAiProviderDetailPage(
                                      profileId: activeProfile.id,
                                      initialTab: 1,
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    // Generation, conversation behavior and prompts each keep
                    // related controls together; rare overrides are disclosed.
                    _AiSectionCard(
                      cardStyle: cfg.cardStyle,
                      horizontalInset: 0,
                      icon: Icons.auto_fix_high_outlined,
                      title: s.isZh ? '图生成' : 'Graph Generation',
                      subtitle: s.isZh
                          ? '生成 JSON 图的默认应用方式：替换画布，或把新节点合并进画布；修改已有节点仍通过工具完成'
                          : 'Default for generated JSON graphs: replace the canvas or merge new nodes; existing nodes are edited through tools',
                      children: [
                        // 图生成模式改为下拉菜单（窄屏下自动换成「标签在上」）
                        _AiDropdownRow(
                          label: s.aiGraphModeLabel,
                          value: cfg.aiGraphMode,
                          entries: [
                            ('redo', s.aiGraphModeRedo, Icons.refresh),
                            (
                              'modify',
                              s.aiGraphModeModify,
                              Icons.edit_outlined,
                            ),
                          ],
                          onSelected: (v) =>
                              state.updateConfig((c) => c..aiGraphMode = v),
                        ),
                        const _AiDivider(),
                        _AiSwitchTile(
                          icon: Icons.psychology_outlined,
                          title: s.aiShowThinking,
                          desc: s.aiShowThinkingDesc,
                          value: cfg.aiShowThinking,
                          onChanged: (v) =>
                              state.updateConfig((c) => c..aiShowThinking = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    // ── 会话命名 ──
                    _AiSectionCard(
                      cardStyle: cfg.cardStyle,
                      horizontalInset: 0,
                      icon: Icons.label_outline,
                      title: s.isZh ? '会话命名' : 'Conversation Title',
                      subtitle: s.isZh ? '首轮对话后额外请求当前模型生成标题；标题提示词不影响图编辑规则' : 'An extra request to the current model names a new chat; its prompt does not change graph editing rules',
                      children: [
                        _AiSwitchTile(
                          icon: Icons.title,
                          title: s.aiAutoTitleLabel,
                          desc: s.aiAutoTitleDesc,
                          value: cfg.aiAutoTitle,
                          onChanged: (v) =>
                              state.updateConfig((c) => c..aiAutoTitle = v),
                        ),
                        // 展开/收起带动画，避免提示词输入框「瞬间出现」的割裂感
                        AppAnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: cfg.aiAutoTitle
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: _AiLabeledField(
                                    label: s.aiTitlePromptLabel,
                                    child: _AiField(
                                      key: const ValueKey('ai_title_prompt'),
                                      value: cfg.aiTitlePrompt,
                                      onlyCommitValid: true,
                                      validator: (v) => v.trim().isEmpty
                                          ? (s.isZh
                                                ? '标题提示词不能为空'
                                                : 'Title prompt cannot be empty')
                                          : null,
                                      scheme: scheme,
                                      minLines: 2,
                                      maxLines: 4,
                                      onCommit: (v) => state.updateConfig(
                                        (c) => c..aiTitlePrompt = v,
                                      ),
                                    ),
                                  ),
                                )
                              : const SizedBox(
                                  width: double.infinity,
                                  height: 0,
                                ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // ── 会话模式 ──
                    // 原来那句 10px 说明放在卡内、紧贴下拉下面，字号比全页
                    // 正文小两档、颜色又是最浅的 outline —— 既不像正文也不像
                    // 注释。抬到卡头字幕位（subtitle），与其它卡的说明同一层。
                    _AiSectionCard(
                      cardStyle: cfg.cardStyle,
                      horizontalInset: 0,
                      icon: Icons.forum_outlined,
                      title: s.aiApproveModeLabel,
                      subtitle: s.isZh
                          ? '工具调用遵循当前模式与权限；单个会话可覆盖默认模式。开启「自动执行工具」也会自动应用生成的图'
                          : 'Tools follow the current mode and permissions; a chat can override this default. Auto-execute Tools also applies generated graphs automatically',
                      children: [
                        _AiDropdownRow(
                          label: s.isZh ? '默认行为' : 'Default behavior',
                          value: cfg.aiApproveMode,
                          entries: [
                            ('ask', s.aiApproveModeAsk, Icons.help_outline),
                            ('auto', s.aiApproveModeAuto, Icons.bolt_outlined),
                          ],
                          onSelected: (v) =>
                              state.updateConfig((c) => c..aiApproveMode = v),
                        ),
                        const Divider(height: 24),
                        _AiDisclosure(
                          key: const ValueKey('ai_ask_skip_advanced'),
                          title: s.aiAskSkipLabel,
                          subtitle: s.isZh
                              ? (cfg.aiApproveMode == 'ask'
                                    ? '勾选的操作跳过确认，但仍受权限限制'
                                    : '自动模式无需确认；保留的勾选项会在切回询问模式后生效')
                              : (cfg.aiApproveMode == 'ask'
                                    ? 'Checked actions skip confirmation and still require permission'
                                    : 'Auto mode needs no confirmation; saved choices apply when you return to Ask mode'),
                          children: [
                            Wrap(
                              key: const ValueKey('ai_skip_confirmation'),
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final key in _askSkipKeys)
                                  _AiToggleChip(
                                    label: _askSkipLabel(key, s.isZh),
                                    selected: cfg.aiAskSkipTools.contains(key),
                                    scheme: scheme,
                                    isDark: isDark,
                                    onTap: cfg.aiApproveMode != 'ask'
                                        ? null
                                        : () {
                                            state.updateConfig((c) {
                                              final set = c.aiAskSkipTools
                                                  .toSet();
                                              if (set.contains(key)) {
                                                set.remove(key);
                                              } else {
                                                set.add(key);
                                              }
                                              c.aiAskSkipTools = set.toList();
                                              return c;
                                            });
                                          },
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    // ── 自定义系统提示词 ──
                    _AiSectionCard(
                      cardStyle: cfg.cardStyle,
                      horizontalInset: 0,
                      icon: Icons.article_outlined,
                      title: s.aiCustomPrompt,
                      collapsible: true,
                      subtitle: s.isZh
                          ? '置于内置规则之前，适合补充语言、偏好和工作约定；留空使用内置规则。不会授予工具权限，也不会更换 API 或模型'
                          : 'Prepended to built-in rules for language, preferences and workflow. Empty uses built-in rules; this cannot grant tools or change the API/model',
                      children: [
                        _AiField(
                          key: const ValueKey('ai_system_prompt'),
                          value: cfg.aiSystemPrompt,
                          scheme: scheme,
                          hint: s.aiCustomPromptHint,
                          minLines: 3,
                          maxLines: 6,
                          onCommit: (v) =>
                              state.updateConfig((c) => c..aiSystemPrompt = v),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const ValueKey('ai_builtin_prompt_preview'),
                            onPressed: () => _showBuiltinPrompt(context, s),
                            icon: const AppIcon(
                              Icons.article_outlined,
                              size: 16,
                            ),
                            label: Text(
                              s.isZh
                                  ? '查看内置系统提示词'
                                  : 'View built-in system prompt',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );

            final header = _DesktopProviderHeader(
              title: s.aiAdvanced,
              onBack: () => Navigator.of(context).maybePop(),
            );
            final Widget page = Scaffold(
              backgroundColor: Colors.transparent,
              body: isMobilePlatform
                  ? ImmersiveTopBar(bar: header, child: content)
                  : SafeArea(
                      child: Column(
                        children: [
                          header,
                          Expanded(child: content),
                        ],
                      ),
                    ),
            );
            // 壁纸与 WindowChrome 已提到外层（见 build 开头）。
            return page;
          },
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// 通用小部件
// ═══════════════════════════════════════════

/// 移动端 AI 设置的分组卡片：图标 + 标题 + 说明 + 内容。
///
/// 统一各二级/三级页面的分层结构：一张卡只承载一个主题的设置项，避免
/// 「一张卡塞十几项」导致的滑动疲劳。几何规格与设置页 _glass、提供商卡片
/// 逐项对齐：圆角 20 / 左右留白 12 / 内边距 16 / 外置分组标题。
class _AiDisclosure extends StatelessWidget {
  const _AiDisclosure({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpansionTile(
      maintainState: true,
      tilePadding: const EdgeInsets.symmetric(vertical: 4),
      childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      shape: const Border(),
      collapsedShape: const Border(),
      backgroundColor: Colors.transparent,
      collapsedBackgroundColor: Colors.transparent,
      expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            ),
      iconColor: theme.colorScheme.onSurfaceVariant,
      collapsedIconColor: theme.colorScheme.onSurfaceVariant,
      title: Text(title, style: theme.textTheme.titleSmall),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      children: children,
    );
  }
}

class _AiSectionCard extends StatelessWidget {
  final String cardStyle;
  final IconData icon;
  final String title;

  /// 标题下的说明行（可选）。
  final String? subtitle;

  /// 标题右侧控件（如整卡开关 / 箭头）。
  final Widget? trailing;

  /// 整卡点按（如「高级」入口）。
  final VoidCallback? onTap;
  final bool optionHeader;
  final bool collapsible;
  final List<Widget> children;

  /// 卡片左右外边距。移动端分组卡固定 12（与二级页内容缩进一致）；
  /// PC 仪表盘两列布局由外层决定间距，传 0 避免双层内缩。
  final double horizontalInset;

  const _AiSectionCard({
    required this.cardStyle,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.optionHeader = false,
    this.collapsible = false,
    this.children = const <Widget>[],
    this.horizontalInset = 12,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (collapsible) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: horizontalInset),
        child: AppCard(
          style: cardStyle,
          radius: AppDesignTokens.cardRadius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: _AiDisclosure(
              title: title,
              subtitle: subtitle,
              children: children,
            ),
          ),
        ),
      );
    }
    // Navigation and whole-card switches are options, not group headings.
    final isOption = optionHeader || onTap != null || trailing is Switch;
    final header = Row(
      children: [
        AppIcon(icon, size: 18, color: scheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle!,
                  style: SettingsTypography.description.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Semantics(label: title, child: trailing!),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isOption)
            SettingsSectionHeading(
              title: title,
              icon: icon,
              trailing: trailing,
            ),
          AppCard(
            style: cardStyle,
            radius: AppDesignTokens.cardRadius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isOption) header,
                  if (!isOption && subtitle != null)
                    Text(
                      subtitle!,
                      style: SettingsTypography.description.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  if ((isOption || subtitle != null) && children.isNotEmpty)
                    const SizedBox(height: 14),
                  ...children,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 移动端 AI 设置下拉**触发钮**的宽度上限（浮层宽度另由 menuWidth 控制）。
/// 触发钮要挤在「标签 + 下拉」一行里，所以压到 156；浮层默认 220，
/// 避免长条目被按钮宽度截成省略号。
const double _kAiMenuWidth = 156;

/// AI 设置用下拉菜单。
/// entries 为 (值, 显示文案, 图标) 三元组。
/// 视觉与「设置-样式」的选择框完全同款：内部直接复用 OptionMenuBar
/// （胶囊触发钮 + OverlayPortal 浮层，宿主卡片高度不随展开变化）。
class _AiDropdown extends StatelessWidget {
  final String value;
  final List<(String, String, IconData)> entries;
  final ValueChanged<String> onSelected;

  /// 浮层宽度：触发钮为了和标签挤一行只占 [_kAiMenuWidth]（156），
  /// 浮层若跟着按钮宽度，长文案（「OpenAI 兼容」「Anthropic (Claude)」）会被
  /// 截成省略号。这里按最长条目自动放宽到 220 / 260，不再传死宽度。
  double get _panelWidth => entries.any((e) => e.$2.length > 14) ? 260 : 220;

  /// 条目多（例如以后接模型列表）才在浮层里加搜索框；
  /// 2~4 个短选项的下拉不加，免得白白多一个输入框。
  bool get _searchable => entries.length > 8;

  const _AiDropdown({
    required this.value,
    required this.entries,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _kAiMenuWidth + 8),
      child: OptionMenuBar<String>(
        // 不再把 value 塞进 key：那会在每次选值后重建 State，收起动画刚起步
        // 就被卸载（浮层「啪」地消失 / 闪一下）。下标高亮的重置已由
        // OptionMenuBar.didUpdateWidget 在 value 变化时统一处理。
        key: ValueKey('aiDropdown_${entries.length}'),
        triggerHeight: AppControlSize.large.height,
        value: value,
        items: [
          for (final e in entries) OptionItem<String>(e.$1, e.$2, icon: e.$3),
        ],
        onChanged: onSelected,
        menuWidth: _panelWidth,
        searchable: _searchable,
        triggerMaxLines: 2,
        wrapTriggerText: true,
        itemLabelMaxLines: null,
        searchHint: _searchable
            ? (AppStrings.of(context.read<AppState>().config.language).isZh
                  ? '搜索'
                  : 'Search')
            : null,
      ),
    );
  }
}

/// 「标签 + 右侧下拉」一行。
class _AiDropdownRow extends StatelessWidget {
  final String label;
  final String value;
  final List<(String, String, IconData)> entries;
  final ValueChanged<String> onSelected;

  const _AiDropdownRow({
    required this.label,
    required this.value,
    required this.entries,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 只在「真的很窄」时退回标签在上：320 宽设备的卡片内容约 240，仍可左右排。
        // 之前 300 的阈值 + 双倍内缩会让正常手机上的「请求格式」也变成上下排布
        //（用户要求该栏固定左文字右下拉）。
        final textSize = MediaQuery.textScalerOf(context).scale(13);
        final compact =
            constraints.maxWidth < 240 ||
            (textSize > 19.5 && constraints.maxWidth < textSize * 9 + 176);
        final dropdown = Semantics(
          label: label,
          child: _AiDropdown(
            value: value,
            entries: entries,
            onSelected: onSelected,
          ),
        );
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    dropdown,
                  ],
                )
              : Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(fontSize: 13, color: scheme.onSurface),
                      ),
                    ),
                    const SizedBox(width: 12),
                    dropdown,
                  ],
                ),
        );
      },
    );
  }
}

/// 移动端 AI 设置用的文本输入框（全宽圆角、失焦提交）。
class _AiField extends StatefulWidget {
  final String value;
  final ColorScheme scheme;
  final bool obscure;
  final String? hint;
  final TextInputType? keyboardType;
  final int minLines;
  final int maxLines;
  final ValueChanged<String> onCommit;
  final String? Function(String)? validator;
  final bool onlyCommitValid;

  /// 控件高度档位：与下拉、导航行和通栏按钮共用 [AppControlSize.large]。本页改造前
  /// 输入框纵向内边距写死 `v10`，算出来约 40，且带「眼睛」后缀图标的字段会被
  /// [InputDecorator] 默认的 48×48 图标约束进一步顶高（移动端 48），于是
  /// 同一张卡里 API Key 字段比端口字段高出近 10px。
  ///
  /// 用「常量 + 同名 getter」而不用可选的构造参数：全页每一处 `_AiField` 都吃
  /// 同一档，可选参数从未被显式传过，等于「看着能改、其实哪都没改」的死参数
  /// （analyzer 报 `UNUSED_ELEMENT_PARAMETER`）。保留 getter 是为了不动 build
  /// 里既有的 `size.xxx` 写法。
  static const AppControlSize _size = AppControlSize.large;
  AppControlSize get size => _size;

  const _AiField({
    super.key,
    required this.value,
    required this.scheme,
    required this.onCommit,
    this.validator,
    this.onlyCommitValid = false,
    this.obscure = false,
    this.hint,
    this.keyboardType,
    this.minLines = 1,
    this.maxLines = 1,
  });

  @override
  State<_AiField> createState() => _AiFieldState();
}

class _AiFieldState extends State<_AiField> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.value,
  );
  late final FocusNode _focus = FocusNode()..addListener(_onFocusChanged);
  bool _visible = false;

  void _commit(String value) {
    setState(() {});
    if (!widget.onlyCommitValid || widget.validator?.call(value) == null) {
      widget.onCommit(value);
    }
  }

  /// 关键修复：焦点丢失时也提交。此前只在键盘「完成」时触发 onCommit，
  /// 移动端用户输入完 API Key 后直接点顶栏「保存」——TextField 仅失焦、
  /// 不触发 onSubmitted/onEditingComplete，最后一次输入丢失（表现为
  /// 「API Key 不保存」）。
  void _onFocusChanged() {
    if (!_focus.hasFocus && _ctrl.text != widget.value) {
      _commit(_ctrl.text);
    }
  }

  @override
  void didUpdateWidget(_AiField old) {
    super.didUpdateWidget(old);
    // 外部值变化同步进输入框（如新建时供应商预设一键填充）；
    // 正在聚焦=用户输入中，不覆盖。
    if (old.value != widget.value &&
        _ctrl.text != widget.value &&
        !_focus.hasFocus) {
      _ctrl.text = widget.value;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = widget.scheme;
    final clr = scheme.onSurface;
    final size = widget.size;
    final s = AppStrings.of(context.read<AppState>().config.language);
    final separator = AppDesignTokens.separator(
      scheme.brightness,
      highContrast: MediaQuery.highContrastOf(context),
    );
    final Widget field = TextField(
      controller: _ctrl,
      focusNode: _focus,
      // 输入即同步草稿：实际请求 URL = Base URL + 请求路径，不能等失焦才更新。
      onChanged: _commit,
      keyboardType: widget.keyboardType,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      obscureText: widget.obscure && !_visible,
      autocorrect: !widget.obscure,
      enableSuggestions: !widget.obscure,
      enableIMEPersonalizedLearning: !widget.obscure,
      style: TextStyle(fontSize: 13.5, height: 1.2, color: clr),
      cursorColor: scheme.primary,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isDense: true,
        hintText: widget.hint,
        errorText: widget.validator?.call(_ctrl.text),
        errorMaxLines: 3,
        hintStyle: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
        filled: true,
        fillColor: AppDesignTokens.input(scheme.brightness),
        contentPadding: size.fieldPadding,
        // 压平桌面端的 -8px 密度偏移，否则同一份 contentPadding 在两端高度不同
        visualDensity: AppControlSize.fieldDensity,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: separator),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: separator),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: scheme.primary.withAlpha(210),
            width: 1.4,
          ),
        ),
        // 不带这个约束，带「眼睛」后缀图标的字段会被 InputDecorator 默认的
        // 48×48 图标盒顶高（移动端 48 / 桌面折算后 40），比同卡其它字段高一截
        suffixIconConstraints: BoxConstraints.tightFor(
          width: size.height,
          height: size.height,
        ),
        suffixIcon: widget.obscure
            ? IconButton(
                tooltip: _visible
                    ? (s.isZh ? '隐藏密钥' : 'Hide API key')
                    : (s.isZh ? '显示密钥' : 'Show API key'),
                visualDensity: VisualDensity.standard,
                icon: AppIcon(
                  _visible
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 17,
                  color: scheme.onSurfaceVariant,
                ),
                padding: EdgeInsets.zero,
                constraints: BoxConstraints.tightFor(
                  width: size.height,
                  height: size.height,
                ),
                onPressed: () => setState(() => _visible = !_visible),
              )
            : null,
      ),
      onTapOutside: (_) => _focus.unfocus(),
      onSubmitted: _commit,
      onEditingComplete: () => _commit(_ctrl.text),
    );
    // 多行字段（标题提示词 2~4 行、系统提示词 3~6 行）不能钉高度，否则只剩一行高
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: size.height),
      child: field,
    );
  }
}
