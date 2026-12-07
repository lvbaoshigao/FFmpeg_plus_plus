import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityData;
import 'package:material_ui/material_ui.dart';

import '../services/crash_report_service.dart';
import '../services/file_picker_gate.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_surface_style.dart';

/// A local recovery layer that also works before providers, routing or glass
/// shaders have initialized. Only diagnostic content is progressively revealed.
class CrashReportPage extends StatefulWidget {
  const CrashReportPage({
    super.key,
    required this.report,
    required this.onDismiss,
    required this.service,
  });

  final CrashReport report;
  final VoidCallback onDismiss;
  final CrashReportService service;

  @override
  State<CrashReportPage> createState() => _CrashReportPageState();
}

class _CrashReportPageState extends State<CrashReportPage> {
  bool _busy = false;
  String? _feedback;
  bool _detailsOpen = false;

  Future<void> _openLog() async {
    if (_busy) return;
    setState(() => _busy = true);
    // The service opens its own persisted path, never a path from error text.
    final opened = await widget.service.openReport();
    if (mounted) {
      setState(() {
        _busy = false;
        _feedback = opened ? '已请求打开日志' : '日志尚未保存，可复制或导出报告';
      });
    }
  }

  Future<void> _copy() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Clipboard.setData(ClipboardData(text: widget.report.text));
      if (mounted) setState(() => _feedback = '报告已复制');
    } catch (_) {
      if (mounted) setState(() => _feedback = '无法复制，请尝试导出报告');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = '正在导出报告…';
    });
    try {
      final saved = await FilePickerGate.run<Uri?>(
        () => FilePicker.saveFile(
          dialogTitle: '导出崩溃报告',
          fileName: 'ffmpegpp-crash-report.txt',
          mimeType: 'text/plain',
          bytes: Uint8List.fromList(utf8.encode(widget.report.text)),
        ),
      );
      if (mounted) {
        setState(() => _feedback = saved == null ? '已取消导出' : '报告已保存');
      }
    } catch (_) {
      if (mounted) setState(() => _feedback = '无法导出，请尝试复制报告');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final media = MediaQuery.of(context);
    final accessibility = GlassAccessibilityData.of(context);
    final reducedMotion = media.disableAnimations || accessibility.reduceMotion;
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final controlStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(
        Size(
          AppDesignTokens.minimumTouchTarget,
          AppDesignTokens.minimumTouchTarget,
        ),
      ),
      animationDuration: reducedMotion ? Duration.zero : null,
    );
    final report = widget.report;
    final startupFailure = report.panelContext == 'application startup';
    final timestamp = report.timestamp.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final date =
        '${timestamp.year}-${two(timestamp.month)}-${two(timestamp.day)}'
        '  ${two(timestamp.hour)}:${two(timestamp.minute)}';

    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      label: 'FFmpeg++ 恢复',
      explicitChildNodes: true,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_detailsOpen) {
              setState(() => _detailsOpen = false);
            } else {
              widget.onDismiss();
            }
          },
        },
        child: FocusTraversalGroup(
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
              minimum: const EdgeInsets.all(AppDesignTokens.spacing16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: _RecoverySurface(
                    child: SingleChildScrollView(
                      primary: false,
                      padding: EdgeInsets.all(
                        media.size.width < 400
                            ? AppDesignTokens.spacing16
                            : AppDesignTokens.spacing24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.description_outlined,
                                color: scheme.onSurfaceVariant,
                                size: 22,
                              ),
                              const SizedBox(width: AppDesignTokens.spacing8),
                              Expanded(
                                child: Text('FFmpeg++', style: labelStyle),
                              ),
                              IconButton(
                                tooltip: '关闭崩溃报告',
                                style: controlStyle,
                                onPressed: widget.onDismiss,
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppDesignTokens.spacing12),
                          Semantics(
                            header: true,
                            child: Text(
                              report.previousRun
                                  ? '上次运行意外结束'
                                  : startupFailure
                                  ? '应用未能完成启动'
                                  : '应用遇到了问题',
                              style: theme.textTheme.headlineSmall,
                            ),
                          ),
                          const SizedBox(height: AppDesignTokens.spacing12),
                          Text(
                            report.previousRun
                                ? '已找到上次运行的错误记录。你可以关闭报告继续使用；如果问题再次出现，请附上报告反馈。'
                                : startupFailure
                                ? 'FFmpeg++ 未能完成启动。请先复制或导出报告，再重新打开应用。'
                                : '你可以关闭报告返回应用。如果问题持续出现，请重启 FFmpeg++，并附上报告反馈。',
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: AppDesignTokens.spacing12),
                          Text(
                            '$date · ${report.operatingSystem}',
                            style: labelStyle,
                          ),
                          const SizedBox(height: AppDesignTokens.spacing24),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final stacked =
                                  constraints.maxWidth < 400 ||
                                  media.textScaler.scale(14) > 20;
                              final dismiss = FilledButton(
                                autofocus: true,
                                style: controlStyle,
                                onPressed: widget.onDismiss,
                                child: const Text('关闭报告'),
                              );
                              final copy = OutlinedButton.icon(
                                style: controlStyle,
                                onPressed: _busy ? null : _copy,
                                icon: const Icon(Icons.copy_outlined, size: 18),
                                label: const Text('复制报告'),
                              );
                              final save = TextButton.icon(
                                style: controlStyle,
                                onPressed: _busy ? null : _save,
                                icon: const Icon(
                                  Icons.file_download_outlined,
                                  size: 18,
                                ),
                                label: const Text('导出报告'),
                              );
                              if (stacked) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: AppDesignTokens.spacing8,
                                  children: [dismiss, copy, save],
                                );
                              }
                              return Row(
                                spacing: AppDesignTokens.spacing8,
                                children: [copy, save, const Spacer(), dismiss],
                              );
                            },
                          ),
                          if (_feedback != null) ...[
                            const SizedBox(height: AppDesignTokens.spacing8),
                            Semantics(
                              liveRegion: true,
                              child: Text(_feedback!, style: labelStyle),
                            ),
                          ],
                          const SizedBox(height: AppDesignTokens.spacing16),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Semantics(
                              expanded: _detailsOpen,
                              child: TextButton.icon(
                                key: const ValueKey('crash-report-details'),
                                style: controlStyle,
                                onPressed: () => setState(
                                  () => _detailsOpen = !_detailsOpen,
                                ),
                                icon: Icon(
                                  _detailsOpen
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                ),
                                label: Text(_detailsOpen ? '收起技术详情' : '查看技术详情'),
                              ),
                            ),
                          ),
                          if (_detailsOpen) ...[
                            const SizedBox(height: AppDesignTokens.spacing12),
                            Divider(color: scheme.outlineVariant),
                            const SizedBox(height: AppDesignTokens.spacing12),
                            Text('分享前请检查报告，错误信息可能包含文件路径。', style: labelStyle),
                            const SizedBox(height: AppDesignTokens.spacing16),
                            // Local content only: this host is above Navigator
                            // and must also work during guarded startup.
                            SelectableText(
                              report.text,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                                height: 1.5,
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: AppDesignTokens.spacing16),
                            Text('本地日志', style: theme.textTheme.titleSmall),
                            const SizedBox(height: AppDesignTokens.spacing4),
                            SelectableText(
                              widget.service.reportPath,
                              style: labelStyle,
                            ),
                            const SizedBox(height: AppDesignTokens.spacing8),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton.icon(
                                key: const ValueKey('crash-report-log-path'),
                                style: controlStyle,
                                onPressed: _busy ? null : _openLog,
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 18,
                                ),
                                label: const Text('打开本地日志'),
                              ),
                            ),
                          ],
                        ],
                      ),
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
}

/// Match the application's reading material without reaching into AppState,
/// wallpaper decoding or any asset shader. Native Gaussian blur is the only
/// optional effect, so even glass initialization failures can show recovery.
class _RecoverySurface extends StatelessWidget {
  const _RecoverySurface({required this.child});

  final Widget child;
  static final _blur = ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accessibility = GlassAccessibilityData.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final opaque = highContrast || accessibility.reduceTransparency;
    final style = AppSurfaceTheme.of(context).style;
    final glass = !opaque && (style == 'liquid' || style == 'blur');
    final base = style == 'liquid'
        ? AppDesignTokens.liquidGlassBase(scheme, scheme.primaryContainer)
        : AppDesignTokens.glassReadingBase(scheme, scheme.primaryContainer);
    final alpha = style == 'liquid'
        ? AppDesignTokens.liquidGlassAlpha(scheme, base)
        : AppDesignTokens.glassReadingAlpha(scheme, base);
    final fill = opaque
        ? AppDesignTokens.content(scheme.brightness)
        : glass
        ? base.withAlpha(alpha)
        : style == 'theme'
        ? AppDesignTokens.menuSurface(scheme)
        : AppDesignTokens.contentHigh(scheme.brightness);
    final radius = BorderRadius.circular(AppDesignTokens.cardRadius);
    Widget surface = DecoratedBox(
      key: const ValueKey('crash-report-surface'),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: Border.all(
          color: highContrast
              ? scheme.outline
              : glass
              ? scheme.onSurface.withValues(alpha: 0.16)
              : scheme.outlineVariant,
          width: highContrast ? 1.5 : 0.75,
        ),
      ),
      child: child,
    );
    if (glass) surface = BackdropFilter(filter: _blur, child: surface);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withValues(alpha: 0.16),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(borderRadius: radius, child: surface),
    );
  }
}
