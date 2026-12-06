import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';

/// The shared, platform-independent interaction inside an AI workflow card.
///
/// The host supplies the surface; both the production card and widget previews
/// use this content so expansion, keyboard access and status semantics stay equal.
class AiWorkflowContent extends StatefulWidget {
  const AiWorkflowContent({
    super.key,
    required this.active,
    required this.summary,
    required this.process,
    required this.answer,
  });

  final bool active;
  final String summary;
  final Widget process;
  final Widget answer;

  @override
  State<AiWorkflowContent> createState() => _AiWorkflowContentState();
}

class _AiWorkflowContentState extends State<AiWorkflowContent> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant AiWorkflowContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final expanded = widget.active || _expanded;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Announce a changed summary once, rather than exposing an indeterminate
        // spinner or every streamed token as a separate live update.
        Semantics(
          key: const ValueKey('ai-workflow-summary'),
          liveRegion: true,
          expanded: expanded,
          button: !widget.active,
          child: InkWell(
            onTap: widget.active
                ? null
                : () => setState(() => _expanded = !_expanded),
            canRequestFocus: !widget.active,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppDesignTokens.minimumTouchTarget,
              ),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: widget.active
                        ? (reduceMotion
                              ? const Icon(Icons.hourglass_empty, size: 18)
                              : const SizedBox.square(
                                  dimension: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ))
                        : const Icon(Icons.account_tree_outlined, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.summary,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (!widget.active)
                    ExcludeSemantics(
                      child: Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: widget.process,
          ),
        widget.answer,
      ],
    );
  }
}
