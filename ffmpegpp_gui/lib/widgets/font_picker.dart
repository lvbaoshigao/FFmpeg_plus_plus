import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_alert_dialog.dart';
import 'app_search_field.dart';
import 'app_slider.dart';

/// 通用字体选择器 — 点击弹出字体列表对话框
class FontPicker extends StatelessWidget {
  final String currentFont;
  final ValueChanged<String> onSelected;
  final bool showImport;
  final VoidCallback? onImport;
  final String language;

  const FontPicker({
    super.key,
    required this.currentFont,
    required this.onSelected,
    this.showImport = false,
    this.onImport,
    this.language = 'zh',
  });

  static List<(String, String)> get _builtinFonts => Platform.isWindows
      ? _windowsFonts
      : Platform.isMacOS
      ? _macFonts
      : _linuxFonts;

  static const _windowsFonts = <(String, String)>[
    ('微软雅黑', 'Microsoft YaHei'),
    ('黑体', 'SimHei'),
    ('宋体', 'SimSun'),
    ('楷体', 'KaiTi'),
    ('仿宋', 'FangSong'),
    ('微軟正黑體', 'Microsoft JhengHei'),
    ('新細明體', 'MingLiU'),
    ('新宋体', 'NSimSun'),
    ('標楷體', 'DFKai-SB'),
    ('华文中宋', 'STZhongsong'),
    ('华文彩云', 'STCaiyun'),
    ('华文行楷', 'STXingkai'),
    ('华文细黑', 'STXihei'),
    ('隶书', 'LiSu'),
    ('幼圆', 'YouYuan'),
    ('Arial', 'Arial'),
    ('Arial Black', 'Arial Black'),
    ('Bahnschrift', 'Bahnschrift'),
    ('Calibri', 'Calibri'),
    ('Calibri Light', 'Calibri Light'),
    ('Cambria', 'Cambria'),
    ('Candara', 'Candara'),
    ('Consolas', 'Consolas'),
    ('Constantia', 'Constantia'),
    ('Corbel', 'Corbel'),
    ('Courier New', 'Courier New'),
    ('Ebrima', 'Ebrima'),
    ('Georgia', 'Georgia'),
    ('Impact', 'Impact'),
    ('Ink Free', 'Ink Free'),
    ('Lucida Console', 'Lucida Console'),
    ('Malgun Gothic', 'Malgun Gothic'),
    ('MS Gothic', 'MS Gothic'),
    ('Nirmala UI', 'Nirmala UI'),
    ('Palatino Linotype', 'Palatino Linotype'),
    ('Segoe Print', 'Segoe Print'),
    ('Segoe Script', 'Segoe Script'),
    ('Segoe UI', 'Segoe UI'),
    ('Segoe UI Black', 'Segoe UI Black'),
    ('Segoe UI Light', 'Segoe UI Light'),
    ('Segoe UI Semibold', 'Segoe UI Semibold'),
    ('Sitka', 'Sitka'),
    ('Sylfaen', 'Sylfaen'),
    ('Tahoma', 'Tahoma'),
    ('Times New Roman', 'Times New Roman'),
    ('Trebuchet MS', 'Trebuchet MS'),
    ('Verdana', 'Verdana'),
    ('Yu Gothic', 'Yu Gothic'),
    ('Yu Gothic UI', 'Yu Gothic UI'),
    ('Noto Sans', 'Noto Sans'),
    ('Noto Serif', 'Noto Serif'),
    ('Noto Sans CJK SC', 'Noto Sans CJK SC'),
    ('Noto Serif CJK SC', 'Noto Serif CJK SC'),
    ('Source Han Sans CN', 'Source Han Sans CN'),
    ('Source Han Serif CN', 'Source Han Serif CN'),
    ('思源黑体', 'Source Han Sans CN'),
    ('思源宋体', 'Source Han Serif CN'),
    ('Roboto', 'Roboto'),
    ('Open Sans', 'Open Sans'),
    ('Lato', 'Lato'),
    ('Montserrat', 'Montserrat'),
    ('Oswald', 'Oswald'),
    ('Raleway', 'Raleway'),
    ('Ubuntu', 'Ubuntu'),
    ('Fira Code', 'Fira Code'),
    ('JetBrains Mono', 'JetBrains Mono'),
  ];

  static const _linuxFonts = <(String, String)>[
    ('Noto Sans CJK SC', 'Noto Sans CJK SC'),
    ('Noto Serif CJK SC', 'Noto Serif CJK SC'),
    ('Noto Sans CJK TC', 'Noto Sans CJK TC'),
    ('Noto Serif CJK TC', 'Noto Serif CJK TC'),
    ('思源黑体', 'Source Han Sans CN'),
    ('思源宋体', 'Source Han Serif CN'),
    ('文泉驿微米黑', 'WenQuanYi Micro Hei'),
    ('文泉驿等宽微米黑', 'WenQuanYi Micro Hei Mono'),
    ('文泉驿正黑', 'WenQuanYi Zen Hei'),
    ('DejaVu Sans', 'DejaVu Sans'),
    ('DejaVu Serif', 'DejaVu Serif'),
    ('DejaVu Sans Mono', 'DejaVu Sans Mono'),
    ('Liberation Sans', 'Liberation Sans'),
    ('Liberation Serif', 'Liberation Serif'),
    ('Liberation Mono', 'Liberation Mono'),
    ('Noto Sans', 'Noto Sans'),
    ('Noto Serif', 'Noto Serif'),
    ('Noto Mono', 'Noto Mono'),
    ('Ubuntu', 'Ubuntu'),
    ('Ubuntu Mono', 'Ubuntu Mono'),
    ('Roboto', 'Roboto'),
    ('Open Sans', 'Open Sans'),
    ('Lato', 'Lato'),
    ('Montserrat', 'Montserrat'),
    ('Fira Code', 'Fira Code'),
    ('JetBrains Mono', 'JetBrains Mono'),
    ('Droid Sans Fallback', 'Droid Sans Fallback'),
    ('Arial', 'Arial'),
    ('Times New Roman', 'Times New Roman'),
    ('Courier New', 'Courier New'),
  ];

  static const _macFonts = <(String, String)>[
    ('苹方-简', 'PingFang SC'),
    ('苹方-繁', 'PingFang TC'),
    ('苹方-港', 'PingFang HK'),
    ('华文黑体', 'STHeiti'),
    ('华文楷体', 'STKaiti'),
    ('华文宋体', 'STSong'),
    ('华文仿宋', 'STFangsong'),
    ('冬青黑体', 'Hiragino Sans GB'),
    ('Noto Sans CJK SC', 'Noto Sans CJK SC'),
    ('Noto Serif CJK SC', 'Noto Serif CJK SC'),
    ('思源黑体', 'Source Han Sans CN'),
    ('思源宋体', 'Source Han Serif CN'),
    ('SF Pro', 'SF Pro'),
    ('SF Mono', 'SF Mono'),
    ('Helvetica Neue', 'Helvetica Neue'),
    ('Helvetica', 'Helvetica'),
    ('Arial', 'Arial'),
    ('Georgia', 'Georgia'),
    ('Menlo', 'Menlo'),
    ('Monaco', 'Monaco'),
    ('Avenir', 'Avenir'),
    ('Avenir Next', 'Avenir Next'),
    ('Futura', 'Futura'),
    ('Gill Sans', 'Gill Sans'),
    ('Times New Roman', 'Times New Roman'),
    ('Courier New', 'Courier New'),
    ('Roboto', 'Roboto'),
    ('Open Sans', 'Open Sans'),
    ('Fira Code', 'Fira Code'),
    ('JetBrains Mono', 'JetBrains Mono'),
  ];

  @visibleForTesting
  static Future<List<(String, String)>> Function()? fontLoaderOverride;

  static List<(String, String)>? _cachedFonts;

  /// 正在进行中的枚举 Future。
  /// 同时打开的选择器共享枚举，避免重复的系统字体查询。
  static Future<List<(String, String)>>? _loading;

  static Future<List<(String, String)>> _getAllFonts() {
    final loader = fontLoaderOverride;
    if (loader != null) return loader();
    final cached = _cachedFonts;
    if (cached != null) return Future.value(cached);
    // whenComplete 里清空在途标记：枚举失败后允许下次重试，
    // 否则一次异常会把后续所有调用都钉死在同一个失败的 Future 上。
    return _loading ??= _enumerateFonts()
        .then((fonts) {
          _cachedFonts = fonts;
          return fonts;
        })
        .whenComplete(() => _loading = null);
  }

  static Future<List<(String, String)>> _enumerateFonts() async {
    final builtinFamilies = <String>{for (final (_, f) in _builtinFonts) f};
    final merged = <(String, String)>[..._builtinFonts];

    if (Platform.isWindows) {
      try {
        final result = await Process.run('reg', [
          'query',
          r'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts',
        ]);
        if (result.exitCode == 0) {
          final lines = result.stdout.toString().split('\n');
          for (final line in lines) {
            final trimmed = line.trim();
            if (trimmed.isEmpty || trimmed.startsWith('HKEY_')) continue;
            final regMatch = RegExp(r'^(.+?)\s+REG_SZ\s+').firstMatch(trimmed);
            if (regMatch == null) continue;
            var displayName = regMatch.group(1)!.trim();
            displayName = displayName
                .replaceAll(
                  RegExp(r'\s*\(TrueType\)', caseSensitive: false),
                  '',
                )
                .replaceAll(
                  RegExp(r'\s*\(OpenType\)', caseSensitive: false),
                  '',
                )
                .replaceAll(
                  RegExp(r'\s*\(TrueType Collection\)', caseSensitive: false),
                  '',
                )
                .trim();
            if (displayName.isEmpty) continue;
            if (!builtinFamilies.contains(displayName)) {
              builtinFamilies.add(displayName);
              merged.add((displayName, displayName));
            }
          }
        }
      } catch (_) {}
    } else if (Platform.isMacOS) {
      // macOS 没有 fc-list，用 system_profiler 枚举字体族
      try {
        final result = await Process.run('system_profiler', [
          'SPFontsDataType',
        ]);
        if (result.exitCode == 0) {
          final families = RegExp(r'Family:\s+(.+)')
              .allMatches(result.stdout.toString())
              .map((m) => m.group(1)!.trim())
              .where((s) => s.isNotEmpty);
          for (final family in families) {
            if (!builtinFamilies.contains(family)) {
              builtinFamilies.add(family);
              merged.add((family, family));
            }
          }
        }
      } catch (_) {}
      // 兜底：扫描系统字体目录
      try {
        for (final dirPath in ['/System/Library/Fonts', '/Library/Fonts']) {
          final dir = Directory(dirPath);
          if (!dir.existsSync()) continue;
          await for (final f in dir.list(recursive: true)) {
            if (f is! File) continue;
            if (!f.path.endsWith('.ttf') &&
                !f.path.endsWith('.otf') &&
                !f.path.endsWith('.ttc')) {
              continue;
            }
            final name = f.path
                .split('/')
                .last
                .replaceAll(RegExp(r'\.[^.]+$'), '')
                .replaceAll(RegExp(r'\s+'), ' ');
            if (name.isNotEmpty && !builtinFamilies.contains(name)) {
              builtinFamilies.add(name);
              merged.add((name, name));
            }
          }
        }
      } catch (_) {}
    } else {
      // Linux: 使用 fc-list 枚举字体
      try {
        final result = await Process.run('fc-list', [':lang=zh', 'family']);
        if (result.exitCode == 0) {
          for (final line in result.stdout.toString().split('\n')) {
            final families = line
                .split(',')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty);
            for (final family in families) {
              if (!builtinFamilies.contains(family)) {
                builtinFamilies.add(family);
                merged.add((family, family));
              }
            }
          }
        }
        // 也获取非中文字体
        final result2 = await Process.run('fc-list', ['family']);
        if (result2.exitCode == 0) {
          for (final line in result2.stdout.toString().split('\n')) {
            final families = line
                .split(',')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty);
            for (final family in families) {
              if (!builtinFamilies.contains(family)) {
                builtinFamilies.add(family);
                merged.add((family, family));
              }
            }
          }
        }
      } catch (_) {}
    }

    merged.sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
    return merged;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String displayName = currentFont.isEmpty
        ? (language == 'en' ? 'System font (default)' : '系统字体（默认）')
        : currentFont;
    for (final (label, family) in _builtinFonts) {
      if (family == currentFont) {
        displayName = label;
        break;
      }
    }

    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            key: const ValueKey('font_picker_trigger'),
            onPressed: () => _openPicker(context),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              alignment: AlignmentDirectional.centerStart,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: scheme.onSurface),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.expand_more,
                  size: 18,
                  applyTextScaling: false,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        if (showImport && onImport != null) ...[
          const SizedBox(width: 8),
          IconButton(
            tooltip: language == 'zh' ? '导入字体' : 'Import font',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onImport,
            icon: const Icon(
              Icons.file_open,
              size: 18,
              applyTextScaling: false,
            ),
          ),
        ],
      ],
    );
  }

  void _openPicker(BuildContext context) {
    showDialog(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dialogContext) => _FontPickerDialog(
        currentFont: currentFont,
        language: language,
        onSelected: (v) {
          onSelected(v);
          Navigator.pop(dialogContext);
        },
      ),
    );
  }
}

class _FontPickerDialog extends StatefulWidget {
  final String currentFont;
  final String language;
  final ValueChanged<String> onSelected;
  const _FontPickerDialog({
    required this.currentFont,
    required this.language,
    required this.onSelected,
  });
  @override
  State<_FontPickerDialog> createState() => _FontPickerDialogState();
}

class _FontPickerDialogState extends State<_FontPickerDialog> {
  String _filter = '';
  late TextEditingController _ctrl;
  final FocusNode _searchFocus = FocusNode();
  List<(String, String)>? _fonts;
  bool _loading = true;
  // 枚举失败标记：用于给出「可重试」的失败态，而不是永久转圈或谎报无匹配
  bool _failed = false;
  // 悬停预览：鼠标停留的字体（null=未悬停，回退显示当前选中字体）
  String? _hoverFamily;

  /// 过滤结果缓存：只在字体列表或搜索词变化时重算一次。
  /// 之前是在 build 里现算，于是每次重建（包括鼠标在列表上移动触发的
  /// setState）都要对全量系统字体跑一遍 contains 并生成新 List。
  List<(String, String)> _filtered = const [];

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController();
    _loadFonts();
  }

  /// 触发一次字体枚举。失败时 FontPicker 不写缓存、并清掉在途标记，
  /// 所以「重试」能真正重跑一遍枚举。
  void _loadFonts() {
    FontPicker._getAllFonts().then(
      (fonts) {
        if (!mounted) return;
        setState(() {
          _fonts = fonts;
          _failed = false;
          _loading = false;
          _applyFilter();
        });
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() {
          _failed = true;
          _loading = false;
          _applyFilter();
        });
      },
    );
  }

  /// 重算过滤结果（字体列表或 _filter 变化时调用一次）。
  void _applyFilter() {
    final all = <(String, String)>[
      (widget.language == 'zh' ? '系统字体（默认）' : 'System font (default)', ''),
      if (widget.currentFont.isNotEmpty &&
          !(_fonts ?? FontPicker._builtinFonts).any(
            (font) => font.$2 == widget.currentFont,
          ))
        (widget.currentFont, widget.currentFont),
      ..._fonts ?? FontPicker._builtinFonts,
    ];
    final keyword = _filter.trim().toLowerCase();
    _filtered = keyword.isEmpty
        ? all
        : all
              .where(
                (f) =>
                    f.$1.toLowerCase().contains(keyword) ||
                    f.$2.toLowerCase().contains(keyword),
              )
              .toList(growable: false);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isZh = widget.language == 'zh';
    return AppModalSurface(
      key: const ValueKey('font_picker_dialog'),
      insetPadding: const EdgeInsets.all(24),
      constraints: const BoxConstraints(maxWidth: 920, maxHeight: 680),
      child: SizedBox(
        width: 920,
        height: 620,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isZh ? '选择字体' : 'Select font',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (!_loading)
                          Text(
                            isZh
                                ? '${_filtered.length} 款字体'
                                : '${_filtered.length} fonts',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: isZh ? '取消' : 'Cancel',
                    onPressed: () => Navigator.pop(context),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    icon: const Icon(
                      Icons.close,
                      size: 20,
                      applyTextScaling: false,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              AppSearchField(
                fieldKey: const ValueKey('font_picker_search'),
                controller: _ctrl,
                focusNode: _searchFocus,
                hint: isZh ? '搜索字体名称或字体族' : 'Search font name or family',
                clearLabel: isZh ? '清除搜索' : 'Clear search',
                onChanged: (value) => setState(() {
                  _filter = value;
                  _applyFilter();
                }),
                onClear: () => setState(() {
                  _ctrl.clear();
                  _filter = '';
                  _applyFilter();
                }),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide =
                        constraints.maxWidth >= 680 &&
                        MediaQuery.textScalerOf(context).scale(14) <= 21;
                    if (wide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: 3,
                            child: _buildFontList(scheme, isZh),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            flex: 2,
                            child: SingleChildScrollView(
                              child: _buildPreview(theme, isZh),
                            ),
                          ),
                        ],
                      );
                    }
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: math.max(
                              96,
                              math.min(300, constraints.maxHeight * 0.6),
                            ),
                            child: _buildFontList(scheme, isZh),
                          ),
                          const SizedBox(height: 16),
                          _buildPreview(theme, isZh),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFontList(ColorScheme scheme, bool isZh) {
    if (_loading) return const Center(child: AppCircularProgressIndicator());
    if (_failed) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(isZh ? '字体列表读取失败' : 'Failed to read the font list'),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    _loading = true;
                    _failed = false;
                  });
                  _loadFonts();
                },
                icon: const Icon(Icons.refresh),
                label: Text(isZh ? '重试' : 'Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (_filtered.isEmpty) {
      return Center(
        child: Text(
          isZh ? '未找到匹配字体' : 'No matching fonts',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return ListView.builder(
      key: const ValueKey('font_picker_list'),
      itemCount: _filtered.length,
      itemBuilder: (context, index) {
        final (label, family) = _filtered[index];
        final selected = family == widget.currentFont;
        return MouseRegion(
          onEnter: (_) {
            if (_hoverFamily != family) setState(() => _hoverFamily = family);
          },
          onExit: (_) {
            if (_hoverFamily == family) setState(() => _hoverFamily = null);
          },
          child: GestureDetector(
            onSecondaryTap: () => _showFontPreview(context, label, family),
            child: Semantics(
              selected: selected,
              child: ListTile(
                key: ValueKey('font_picker_family_$family'),
                minTileHeight: 56,
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 12,
                  end: 4,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                selected: selected,
                selectedTileColor: scheme.primaryContainer,
                title: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                subtitle: family.isNotEmpty && family != label
                    ? Text(family, maxLines: 2, overflow: TextOverflow.ellipsis)
                    : null,
                onTap: () => widget.onSelected(family),
                onFocusChange: (focused) {
                  if (focused && _hoverFamily != family) {
                    setState(() => _hoverFamily = family);
                  }
                },
                onLongPress: () => _showFontPreview(context, label, family),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (selected)
                      Icon(
                        Icons.check,
                        size: 18,
                        applyTextScaling: false,
                        color: scheme.onPrimaryContainer,
                      ),
                    IconButton(
                      tooltip: isZh ? '预览字体' : 'Preview font',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      icon: const Icon(
                        Icons.visibility_outlined,
                        size: 18,
                        applyTextScaling: false,
                      ),
                      onPressed: () => _showFontPreview(context, label, family),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPreview(ThemeData theme, bool isZh) {
    final family = _hoverFamily ?? widget.currentFont;
    final scheme = theme.colorScheme;
    return Container(
      key: const ValueKey('font_picker_preview'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isZh ? '字体预览' : 'Font preview',
            style: theme.textTheme.labelLarge?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            family.isEmpty
                ? (isZh ? '系统字体（默认）' : 'System font (default)')
                : family,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            isZh ? '视频与音频\n清晰呈现每个细节' : 'Video & audio\nEvery detail, clearly',
            style: TextStyle(
              fontFamily: family.isEmpty ? null : family,
              fontSize: 24,
              height: 1.5,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Aa Bb Cc\n0123456789',
            style: TextStyle(
              fontFamily: family.isEmpty ? null : family,
              fontSize: 18,
              height: 1.5,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            isZh ? '悬停或使用键盘浏览预览；点击字体即可应用。' : 'Hover or browse with the keyboard to preview. Select a font to apply it.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  /// 右键字体：用该字体的真实样式渲染一段示例文字（其他字体不变）。
  void _showFontPreview(BuildContext context, String label, String family) {
    final scheme = Theme.of(context).colorScheme;
    final isZh = widget.language == 'zh';
    showDialog(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (ctx) => AppModalSurface(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 14),
              // 用该字体真实渲染预览文字
              Container(
                width: 320,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withAlpha(90),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '字体预览 Font Preview',
                      style: TextStyle(
                        fontSize: 24,
                        fontFamily: family.isNotEmpty ? family : null,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'ABCDEFG abcdefg 0123456789\n汉字测试：液态玻璃果冻效果',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.6,
                        fontFamily: family.isNotEmpty ? family : null,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              AppDialogAction(
                role: AppDialogActionRole.cancel,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(isZh ? '关闭' : 'Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
