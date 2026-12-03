import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/crash_report_page.dart';
import '../services/crash_report_service.dart';

/// Displays recovery above the app while retaining its current theme.
class CrashReportHost extends StatefulWidget {
  const CrashReportHost({super.key, required this.child, this.service});

  final Widget child;
  final CrashReportService? service;

  @override
  State<CrashReportHost> createState() => _CrashReportHostState();
}

class _CrashReportHostState extends State<CrashReportHost> {
  CrashReportService get _service =>
      widget.service ?? CrashReportService.instance;
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _service.reports.addListener(_onReportsChanged);
  }

  @override
  void didUpdateWidget(CrashReportHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldService = oldWidget.service ?? CrashReportService.instance;
    if (!identical(oldService, _service)) {
      oldService.reports.removeListener(_onReportsChanged);
      _service.reports.addListener(_onReportsChanged);
    }
  }

  void _onReportsChanged() {
    if (!mounted) return;
    // Flutter reports build/layout/paint failures while the tree is locked.
    // Updating the recovery host synchronously would itself throw and recurse.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_refreshScheduled) return;
      _refreshScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _refreshScheduled = false;
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _service.reports.removeListener(_onReportsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reports = _service.reports.value;
    final report = reports.isEmpty ? null : reports.last;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (report != null) ...[
          const ModalBarrier(color: Color(0x66000000), dismissible: false),
          Positioned.fill(
            child: Overlay(
              key: ValueKey(report.id),
              initialEntries: [
                OverlayEntry(
                  builder: (context) => CrashReportPage(
                    report: report,
                    service: _service,
                    onDismiss: () => _service.dismiss(report.id),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
