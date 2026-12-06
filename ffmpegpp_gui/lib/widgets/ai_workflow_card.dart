import 'package:material_ui/material_ui.dart';

import 'ai_workflow_content.dart';
import 'app_card.dart';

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
  final String style;

  @override
  State<AiWorkflowCard> createState() => _AiWorkflowCardState();
}

class _AiWorkflowCardState extends State<AiWorkflowCard> {
  @override
  Widget build(BuildContext context) => AppCard(
    style: widget.style,
    padding: const EdgeInsets.all(12),
    child: AiWorkflowContent(
      active: widget.active,
      summary: widget.summary,
      process: widget.process,
      answer: widget.answer,
    ),
  );
}
