import 'package:material_ui/material_ui.dart';

import 'ai_workflow_content.dart';

/// Keeps final output visible independently of expandable generation details.
class AiWorkflowCard extends StatefulWidget {
  const AiWorkflowCard({
    super.key,
    required this.active,
    required this.summary,
    required this.process,
    required this.answer,
    required this.style,
  });
  final bool active;
  final String summary;
  final Widget process;
  final Widget answer;

  /// Compatibility hint; the chat host owns the reading material.
  final String style;

  @override
  State<AiWorkflowCard> createState() => _AiWorkflowCardState();
}

class _AiWorkflowCardState extends State<AiWorkflowCard> {
  @override
  Widget build(BuildContext context) => Material(
    // The chat already supplies a reading surface. Another AppCard inherits
    // solid content style and would hide the selected glass behind every answer.
    type: MaterialType.transparency,
    textStyle: DefaultTextStyle.of(context).style,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(
        color: Theme.of(context).colorScheme.outlineVariant.withAlpha(100),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: AiWorkflowContent(
        active: widget.active,
        summary: widget.summary,
        process: widget.process,
        answer: widget.answer,
      ),
    ),
  );
}
