import 'package:flutter/material.dart';

import '../pages/crash_report_page.dart';
import '../services/crash_report_service.dart';

/// Place around the MaterialApp builder child to display captured reports above
/// the app while retaining its current theme and navigator.
class CrashReportHost extends StatelessWidget {
  const CrashReportHost({super.key, required this.child, this.service});

  final Widget child;
  final CrashReportService? service;

  @override
  Widget build(BuildContext context) {
    final crashService = service ?? CrashReportService.instance;
    return ValueListenableBuilder<List<CrashReport>>(
      valueListenable: crashService.reports,
      builder: (context, reports, _) {
        final report = reports.isEmpty ? null : reports.last;
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            if (report != null) ...[
              const ModalBarrier(color: Color(0x66000000), dismissible: false),
              Positioned.fill(
                child: CrashReportPage(
                  report: report,
                  service: crashService,
                  onDismiss: () => crashService.dismiss(report.id),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
