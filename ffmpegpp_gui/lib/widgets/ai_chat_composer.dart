import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';
import '../theme/app_interaction_motion.dart';
import '../theme/app_strings.dart';

/// The platform-independent AI draft editor. The host owns requests, attachments,
/// the controller and focus, so resizing never replaces the editing session.
class AiChatComposer extends StatelessWidget {
  const AiChatComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.strings,
    required this.onSend,
    required this.onStop,
    required this.onAttach,
    this.loading = false,
    this.pickingAttachments = false,
    this.hasAttachments = false,
    this.awaitingAnswer = false,
    this.mobile = false,
    this.compact = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final AppStrings strings;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onAttach;
  final bool loading;
  final bool pickingAttachments;
  final bool hasAttachments;

  /// A running tool can ask the user a question without ending its request.
  final bool awaitingAnswer;
  final bool mobile;

  /// A short host may request one row; narrow or enlarged text still stacks.
  final bool compact;

  bool get _isComposing {
    final composing = controller.value.composing;
    return composing.isValid && !composing.isCollapsed;
  }

  bool get _canSend {
    final hasText = controller.text.trim().isNotEmpty;
    return !_isComposing &&
        !pickingAttachments &&
        (hasText || hasAttachments) &&
        (!loading || awaitingAnswer && hasText);
  }

  void _submit() {
    if (_canSend) onSend();
  }

  void _insertNewline() {
    final value = controller.value;
    final start = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final end = value.selection.isValid
        ? value.selection.end
        : value.text.length;
    controller.value = TextEditingValue(
      text: value.text.replaceRange(start, end, '\n'),
      selection: TextSelection.collapsed(offset: start + 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final zh = strings.isZh;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final editingStyle = theme.textTheme.bodyMedium?.copyWith(
      height: 1.5,
      color: scheme.onSurface,
    );
    const target = AppDesignTokens.minimumTouchTarget;
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context);
        final enlarged = textScale.scale(14) > 18;
        // Putting actions beside the field only helps when there is enough room
        // to read a draft. Width alone must never collapse a narrow editor.
        final inline = compact && constraints.maxWidth >= 320 && !enlarged;
        final showActionLabel = !inline && constraints.maxWidth >= 240;
        final showHelp =
            !mobile &&
            !inline &&
            !enlarged &&
            constraints.maxWidth >= (zh ? 420 : 520);
        final textField = TextField(
          key: const ValueKey('ai-chat-input'),
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.multiline,
          minLines: inline || compact ? 1 : 2,
          maxLines: inline ? 1 : 5,
          textInputAction: mobile && !compact
              ? TextInputAction.newline
              : TextInputAction.send,
          onSubmitted: mobile && !compact ? null : (_) => _submit(),
          textAlignVertical: TextAlignVertical.top,
          style: editingStyle,
          decoration: InputDecoration(
            hintText: strings.aiChatHint,
            hintMaxLines: inline ? 1 : 6,
            hintStyle: editingStyle?.copyWith(color: scheme.onSurfaceVariant),
            isDense: true,
            visualDensity: VisualDensity.standard,
            filled: false,
            contentPadding: const EdgeInsets.all(8),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
          ),
        );
        final field = Semantics(
          label: zh ? '向 AI 助手发送消息' : 'Message to AI assistant',
          child: mobile
              ? textField
              : CallbackShortcuts(
                  bindings: {
                    _ComposerActivator(controller): _submit,
                    _ComposerActivator(controller, shift: true): _insertNewline,
                  },
                  child: textField,
                ),
        );
        final attachLabel = pickingAttachments
            ? (zh ? '正在添加附件…' : 'Adding attachments…')
            : (zh ? '添加附件' : 'Add attachments');
        final attach = IconButton.filledTonal(
          key: const ValueKey('ai-chat-attach'),
          tooltip: attachLabel,
          onPressed: loading || pickingAttachments ? null : onAttach,
          icon: pickingAttachments
              ? ExcludeSemantics(
                  child: reduceMotion
                      ? const Icon(Icons.hourglass_top_rounded, size: 20)
                      : const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                )
              : const Icon(Icons.attach_file, size: 20),
          style: (theme.iconButtonTheme.style ?? const ButtonStyle()).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? Color.alphaBlend(
                      scheme.onSurface.withValues(alpha: 0.04),
                      scheme.surfaceContainerLow,
                    )
                  : scheme.surfaceContainerLow,
            ),
            side: WidgetStateProperty.resolveWith(
              (states) => BorderSide(
                color: states.contains(WidgetState.disabled)
                    ? scheme.onSurface.withValues(alpha: 0.10)
                    : scheme.outlineVariant.withValues(alpha: 0.65),
              ),
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? scheme.onSurface.withValues(alpha: 0.38)
                  : scheme.onSurfaceVariant,
            ),
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            minimumSize: const WidgetStatePropertyAll(Size.square(target)),
            maximumSize: const WidgetStatePropertyAll(Size.square(target)),
            shape: WidgetStatePropertyAll(controlShape),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        );
        final send = ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, draft, _) {
            final answering = awaitingAnswer && draft.text.trim().isNotEmpty;
            final generating = loading && !answering;
            final label = generating
                ? (zh ? '停止生成' : 'Stop generating')
                : (zh ? '发送消息' : 'Send message');
            final glyph = Icon(
              generating ? Icons.stop_rounded : Icons.arrow_upward,
              size: 20,
            );
            // Inherit the configured action material, including its focus ring.
            // Geometry belongs here; theme colors stay owned by the host.
            final style = (theme.filledButtonTheme.style ?? const ButtonStyle())
                .copyWith(
                  padding: WidgetStatePropertyAll(
                    showActionLabel
                        ? const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 4,
                          )
                        : EdgeInsets.zero,
                  ),
                  minimumSize: const WidgetStatePropertyAll(
                    Size.square(target),
                  ),
                  maximumSize: showActionLabel
                      ? null
                      : const WidgetStatePropertyAll(Size.square(target)),
                  shape: WidgetStatePropertyAll(controlShape),
                  textStyle: WidgetStatePropertyAll(
                    theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                );
            final action = generating ? onStop : (_canSend ? _submit : null);
            return Tooltip(
              message: label,
              child: showActionLabel
                  ? FilledButton.icon(
                      key: const ValueKey('ai-chat-send'),
                      onPressed: action,
                      style: style,
                      icon: glyph,
                      label: Text(
                        generating
                            ? (zh ? '停止' : 'Stop')
                            : (zh ? '发送' : 'Send'),
                      ),
                    )
                  : FilledButton(
                      key: const ValueKey('ai-chat-send'),
                      onPressed: action,
                      style: style,
                      child: glyph,
                    ),
            );
          },
        );
        final content = Padding(
          padding: const EdgeInsets.all(8),
          child: inline
              ? Row(
                  children: [
                    attach,
                    const SizedBox(width: 4),
                    Expanded(child: field),
                    const SizedBox(width: 8),
                    send,
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field,
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        attach,
                        Expanded(
                          child: showHelp
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Text(
                                    pickingAttachments
                                        ? attachLabel
                                        : loading
                                        ? (awaitingAnswer
                                              ? (zh
                                                    ? '等待你的回复'
                                                    : 'Waiting for your reply')
                                              : (zh ? '正在生成…' : 'Generating…'))
                                        : (zh
                                              ? 'Enter 发送 · Shift+Enter 换行'
                                              : 'Enter to send · Shift+Enter for newline'),
                                    maxLines: 1,
                                    overflow: TextOverflow.fade,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        send,
                      ],
                    ),
                  ],
                ),
        );
        return ListenableBuilder(
          listenable: focusNode,
          child: content,
          builder: (context, child) => Material(
            key: const ValueKey('ai-chat-composer'),
            color: scheme.surfaceContainerLow,
            animationDuration: reduceMotion
                ? Duration.zero
                : AppInteractionMotion.stateDuration,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: focusNode.hasFocus
                    ? scheme.primary
                    : highContrast
                    ? scheme.onSurfaceVariant
                    : scheme.outlineVariant,
                width: focusNode.hasFocus || highContrast ? 1.5 : 1,
              ),
            ),
            child: child,
          ),
        );
      },
    );
  }
}

/// Keep Enter with the platform while a Chinese/Japanese/etc. IME has a candidate.
class _ComposerActivator extends SingleActivator {
  _ComposerActivator(this.controller, {super.shift})
    : super(LogicalKeyboardKey.enter, includeRepeats: false);

  final TextEditingController controller;

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) {
    final composing = controller.value.composing;
    return (!composing.isValid || composing.isCollapsed) &&
        super.accepts(event, state);
  }
}
