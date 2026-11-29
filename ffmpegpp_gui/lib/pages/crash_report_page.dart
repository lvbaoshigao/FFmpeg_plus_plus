import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/crash_report_service.dart';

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

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.report.text));
      if (mounted) setState(() => _feedback = 'Report copied');
    } catch (_) {
      if (mounted) setState(() => _feedback = 'Could not copy report');
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Save crash report',
        fileName: 'ffmpegpp-crash-report.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList(utf8.encode(widget.report.text)),
      );
      if (saved == null) return;
      if (mounted) setState(() => _feedback = 'Report saved');
    } catch (_) {
      if (mounted) setState(() => _feedback = 'Could not save report');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final report = widget.report;
    final title = report.previousRun
        ? 'Previous crash report'
        : 'FFmpeg++ recovered from an error';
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
                  borderRadius: BorderRadius.circular(16),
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
                child: Column(
                  mainAxisSize: MainAxisSize.max,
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
                                Text(title, style: theme.textTheme.titleLarge),
                                const SizedBox(height: 4),
                                Text(
                                  report.timestamp.toLocal().toString(),
                                  style: labelStyle,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: null,
                            onPressed: widget.onDismiss,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        'A crash report has been saved locally. Copy or save it to share with support.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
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
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _feedback ?? widget.service.reportPath,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: labelStyle,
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
                                label: const Text('Copy'),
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
                                label: const Text('Save'),
                              ),
                              FilledButton(
                                onPressed: widget.onDismiss,
                                child: const Text('Dismiss'),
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
          );
        },
      ),
    );
  }
}
