import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';
import 'ai_workflow_content.dart';

@Preview(
  name: 'Working · compact light',
  group: 'AI workflow',
  size: Size(375, 420),
  brightness: Brightness.light,
)
@Preview(
  name: 'Working · wide dark',
  group: 'AI workflow',
  size: Size(720, 320),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Working · compact 2x',
  group: 'AI workflow',
  size: Size(375, 620),
  textScaleFactor: 2,
  brightness: Brightness.dark,
)
Widget workingWorkflowPreview() => const _WorkflowPreviewFrame(
  active: true,
  summary: 'Working · probing source',
  process: 'Reading media metadata: codec, resolution and audio tracks.',
  answer: 'I am checking the source before proposing any canvas changes.',
);

@Preview(
  name: 'Completed · compact light',
  group: 'AI workflow',
  size: Size(375, 420),
  brightness: Brightness.light,
)
@Preview(
  name: 'Completed · wide dark',
  group: 'AI workflow',
  size: Size(720, 320),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Completed · compact 2x',
  group: 'AI workflow',
  size: Size(375, 620),
  textScaleFactor: 2,
  brightness: Brightness.dark,
)
Widget completedWorkflowPreview() => const _WorkflowPreviewFrame(
  active: false,
  summary: 'Completed · 2 steps',
  process: 'Read the source metadata and connected the encoder to the output.',
  answer:
      'The pipeline is ready to export H.265 while keeping the original audio.',
);

@Preview(
  name: 'Needs attention · compact light',
  group: 'AI workflow',
  size: Size(375, 420),
  brightness: Brightness.light,
)
@Preview(
  name: 'Needs attention · wide dark',
  group: 'AI workflow',
  size: Size(720, 320),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Needs attention · compact 2x',
  group: 'AI workflow',
  size: Size(375, 620),
  textScaleFactor: 2,
  brightness: Brightness.dark,
)
Widget attentionWorkflowPreview() => const _WorkflowPreviewFrame(
  active: false,
  summary: 'Needs attention · 1 failed step',
  process: 'The output folder could not be opened. No export was started.',
  answer:
      'Choose an accessible output folder, then send a revised request. '
      'Existing nodes are unchanged.',
);

@Preview(
  name: 'Stopped · compact light',
  group: 'AI workflow',
  size: Size(375, 420),
  brightness: Brightness.light,
)
@Preview(
  name: 'Stopped · wide dark',
  group: 'AI workflow',
  size: Size(720, 320),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Stopped · compact 2x',
  group: 'AI workflow',
  size: Size(375, 620),
  textScaleFactor: 2,
  brightness: Brightness.dark,
)
Widget stoppedWorkflowPreview() => const _WorkflowPreviewFrame(
  active: false,
  summary: 'Stopped · partial result kept',
  process: 'Media metadata was read before generation stopped.',
  answer:
      'Generation stopped. The partial answer remains available; '
      'inspect the canvas before continuing.',
);

/// Only the host surface is simulated. The interactive content is the same
/// component used by AiWorkflowCard, with no AppState or native dependencies.
class _WorkflowPreviewFrame extends StatelessWidget {
  const _WorkflowPreviewFrame({
    required this.active,
    required this.summary,
    required this.process,
    required this.answer,
  });

  final bool active;
  final String summary;
  final String process;
  final String answer;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final scheme = AppDesignTokens.applySurfaces(
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF267E74),
        brightness: brightness,
      ),
    );
    return Theme(
      data: ThemeData(colorScheme: scheme),
      child: Material(
        color: scheme.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Material(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(AppDesignTokens.cardRadius),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: AiWorkflowContent(
                active: active,
                summary: summary,
                process: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(process),
                ),
                answer: Text(answer),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
