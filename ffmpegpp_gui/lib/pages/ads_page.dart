import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_strings.dart';
import '../widgets/adaptive_top_bar.dart';
import '../widgets/app_card.dart';
import '../widgets/glass_panel.dart';
import '../widgets/mobile_top_bar.dart';
import '../widgets/mobile_ui.dart';
import '../widgets/wallpaper_background.dart';
// Linux 自绘窗口修饰（CSD）：全屏路由页统一套 WindowChrome。
import '../widgets/window_chrome.dart';

/// 一条广告数据。
///
/// 目前没有任何广告投放（见 [kAds] 为空），因此页面展示「哦先生目前并没有放广告」空状态。
/// 后续接入广告时只需往 [kAds] 里加数据，UI 会自动渲染成卡片列表 ——
/// 页面骨架、样式（壁纸背景 + 玻璃卡片 + 与其它三级页一致的顶栏）都已就位。
class AdItem {
  /// 标题
  final String title;

  /// 简介正文
  final String body;

  /// 可选：点击后打开的链接（空 = 卡片不可点击）
  final String url;

  const AdItem({required this.title, required this.body, this.url = ''});
}

/// 广告投放位（当前为空：暂不增加广告）。
const List<AdItem> kAds = <AdItem>[];

/// 「设置 → 关于 → 广告」三级页面。
///
/// 结构与 CreditsPage（引用页）保持一致：有壁纸铺壁纸 + 背景不透明度遮罩，
/// 移动端用 MobileSubPageTopBar，桌面端用 GlassTopBar；内容卡片统一走 AppCard，
/// 因此会跟随「主题 → 样式 → 卡片样式」的全局设置，不需要单独一套 UI。
class AdsPage extends StatelessWidget {
  const AdsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = AppStrings.of(
      context.select<AppState, String>((st) => st.config.language),
    );
    final cardStyle = context.select<AppState, String>(
      (st) => st.config.cardStyle,
    );

    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.campaign_outlined, size: 20, color: scheme.primary),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            s.isZh ? '广告' : 'Ads',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    // Linux 客户端修饰（CSD）：二级 / 三级全屏路由统一套 WindowChrome。
    // 顺序：WindowChrome 必须在 withWallpaper 的**内层** —— 标题栏玻璃用
    // BackdropFilter 采样同一棵树里更早绘制的像素，若套在壁纸外层，标题栏
    // 下方没有任何已绘制内容，只会透出窗口底色。
    // 不传 title / onBack：本页自带 GlassTopBar / MobileSubPageTopBar。
    // 内容区提取：移动端沉浸（ImmersiveTopBar，列表钻到药丸顶栏底下）与
    // 桌面端 Column 布局共用同一棵内容树。移动端列表顶部留白必须含顶栏高度
    // （ImmersiveTopBar.insetOf），否则首屏第一条被药丸压住。
    final Widget content = Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isMobilePlatform ? double.infinity : 960,
        ),
        child: kAds.isEmpty
            ? _emptyState(context, scheme, s)
            : ListView.separated(
                // 开窗卡所在列表必须关：子项若被自动套上 RepaintBoundary，
                // 滚动时会直接复用旧图层平移，卡内壁纸跟着卡走（见 app_card 的
                // _WallpaperWindowPainter）。
                addRepaintBoundaries: false,
                padding: isMobilePlatform
                    ? MobileUi.subListPadding(
                        top: ImmersiveTopBar.insetOf(context) + 10,
                        bottom: 24,
                      )
                    : const EdgeInsets.fromLTRB(16, 10, 16, 24),
                itemCount: kAds.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (ctx, i) => AppCard(
                  style: cardStyle,
                  radius: AppDesignTokens.cardRadius,
                  padding: const EdgeInsets.all(AppDesignTokens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kAds[i].title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        kAds[i].body,
                        style: TextStyle(
                          fontSize: 14,
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                      if (kAds[i].url.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          kAds[i].url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: scheme.primary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );

    return withWallpaper(
      context,
      WindowChrome(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          // 移动端：沉浸式浮动药丸顶栏（滚动条目从底下穿过）；
          // 桌面端保持 Column，顶栏按页面可用宽度切换长条 / 药丸。
          body: isMobilePlatform
              ? ImmersiveTopBar(
                  bar: MobileSubPageTopBar(
                    title: title,
                    onBack: () => Navigator.of(context).maybePop(),
                  ),
                  child: content,
                )
              : Column(
                  children: [
                    AdaptiveTopBar(
                      compactBuilder: (context) => MobileSubPageTopBar(
                        title: title,
                        onBack: () => Navigator.of(context).maybePop(),
                      ),
                      expandedBuilder: (context) => GlassTopBar(
                        title: title,
                        actions: [
                          IconButton(
                            tooltip: s.aboutClose,
                            icon: Icon(
                              Icons.close,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: content),
                  ],
                ),
        ),
      ),
    );
  }

  /// 空状态：暂无广告内容（用户要求「没有广告显示哦先生目前并没有放广告」）。
  /// 用 AppCard 承载，样式与其它三级页的卡片完全一致。
  Widget _emptyState(BuildContext context, ColorScheme scheme, AppStrings s) {
    final cardStyle = context.select<AppState, String>(
      (st) => st.config.cardStyle,
    );
    return Center(
      child: SingleChildScrollView(
        padding: isMobilePlatform
            ? MobileUi.subListPadding(top: 8, bottom: 24)
            : const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: AppCard(
          style: cardStyle,
          radius: AppDesignTokens.cardRadius,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.inbox_outlined,
                size: 44,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: AppDesignTokens.spacing16),
              Text(
                s.isZh ? '哦先生目前并没有放广告' : 'Nothing here yet',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppDesignTokens.spacing8),
              Text(
                s.isZh ? '暂时没有广告内容' : 'No ads available for now',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
