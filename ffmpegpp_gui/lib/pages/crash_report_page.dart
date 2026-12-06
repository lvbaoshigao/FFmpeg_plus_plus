import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/crash_report_service.dart';
import '../services/file_picker_gate.dart';
import '../theme/app_control_style.dart';
import '../theme/app_design_tokens.dart';

/// Neutral recovery surface for one captured crash report.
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
    final opened = await widget.service.openReport();
    if (mounted) {
      setState(() {
        _busy = false;
        _feedback = opened ? '已请求打开日志' : '日志尚未保存，可复制或另存为报告';
      });
    }
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.report.text));
      if (mounted) setState(() => _feedback = '报告已复制');
    } catch (_) {
      if (mounted) setState(() => _feedback = '无法复制报告');
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final saved = await FilePickerGate.run<Uri?>(() => FilePicker.saveFile(
        dialogTitle: '保存崩溃报告',
        fileName: 'ffmpegpp-crash-report.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList(utf8.encode(widget.report.text)),
      ));
      if (saved == null) return;
      if (mounted) setState(() => _feedback = '报告已保存');
    } catch (_) {
      if (mounted) setState(() => _feedback = '无法保存报告');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final report = widget.report;
    if (_detailsOpen) {
      // The host lives above MaterialApp's Navigator; keep this detail surface
      // local so reporting also works before routing has initialized.
      return Material(
        color: scheme.surface,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('崩溃报告详情', style: theme.textTheme.titleLarge),
                const SizedBox(height: 16),
                Expanded(
                  child: SingleChildScrollView(
                    child: SelectableText(
                      report.text,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => setState(() => _detailsOpen = false),
                  child: const Text('返回崩溃页'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    const title = 'flutter崩溃啦';
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = (constraints.maxWidth - 32).clamp(0.0, 640.0);
          final height = (constraints.maxHeight - 32).clamp(0.0, 760.0);
          return Center(
            child: SizedBox(
              width: width,
              height: height,
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(
                    AppDesignTokens.cardRadius,
                  ),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.7),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.20),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 16, 12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              color: scheme.error,
                              size: 26,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    report.timestamp.toLocal().toString(),
                                    style: labelStyle,
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '关闭崩溃报告',
                              onPressed: widget.onDismiss,
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          '我们遇到了一些问题，所以发生不可避免的错误',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: (height - 280).clamp(96.0, 440.0),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 20),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.55,
                              ),
                            ),
                          ),
                          child: AppControl(
                            borderRadius: BorderRadius.circular(8),
                            key: const ValueKey('crash-report-details'),
                            onTap: () => setState(() => _detailsOpen = true),
                            child: SingleChildScrollView(
                              child: Text(
                                report.text,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontFamily: 'monospace',
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('以下是崩溃日志路径，您可以点击查看', style: labelStyle),
                            TextButton.icon(
                              key: const ValueKey('crash-report-log-path'),
                              onPressed: _busy ? null : _openLog,
                              icon: const Icon(Icons.open_in_new, size: 16),
                              label: Text(
                                widget.service.reportPath,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (_feedback != null)
                              Semantics(
                                liveRegion: true,
                                child: Text(_feedback!, style: labelStyle),
                              ),
                            const SizedBox(height: 8),
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                TextButton.icon(
                                  onPressed: _busy ? null : _copy,
                                  icon: const Icon(Icons.copy_outlined),
                                  label: const Text('复制'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _busy ? null : _save,
                                  icon: _busy
                                      ? const SizedBox.square(
                                          dimension: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.save_alt),
                                  label: const Text('另存为'),
                                ),
                                FilledButton(
                                  onPressed: widget.onDismiss,
                                  child: const Text('关闭'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
