import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_design_tokens.dart';
import '../theme/app_strings.dart';
import 'ai_chat_composer.dart';

@Preview(
  name: 'Empty · dark · 424px',
  group: 'AI composer',
  size: Size(456, 400),
  brightness: Brightness.dark,
)
@Preview(
  name: 'Empty · light · 424px',
  group: 'AI composer',
  size: Size(456, 400),
  brightness: Brightness.light,
)
@Preview(
  name: 'Empty · narrow · 2x',
  group: 'AI composer',
  size: Size(252, 660),
  brightness: Brightness.dark,
  textScaleFactor: 2,
)
Widget emptyAiComposerPreview() => const AiChatComposerPreview();

@Preview(
  name: 'Ready to send · light',
  group: 'AI composer',
  size: Size(456, 420),
  brightness: Brightness.light,
)
Widget draftAiComposerPreview() =>
    const AiChatComposerPreview(initialState: AiComposerPreviewState.draft);

@Preview(
  name: 'Generating · dark',
  group: 'AI composer',
  size: Size(456, 420),
  brightness: Brightness.dark,
)
Widget generatingAiComposerPreview() => const AiChatComposerPreview(
  initialState: AiComposerPreviewState.generating,
);

@Preview(
  name: 'Attachments · light',
  group: 'AI composer',
  size: Size(456, 480),
  brightness: Brightness.light,
)
Widget attachmentsAiComposerPreview() => const AiChatComposerPreview(
  initialState: AiComposerPreviewState.attachment,
);

@Preview(
  name: 'Adding attachments · reduced motion',
  group: 'AI composer',
  size: Size(456, 420),
  brightness: Brightness.dark,
)
Widget pickingAiComposerPreview() => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: const AiChatComposerPreview(
      initialState: AiComposerPreviewState.picking,
    ),
  ),
);

enum AiComposerPreviewState { empty, draft, attachment, picking, generating }

/// Interactive, web-safe fixtures using the same composer as the editor.
/// Send, stop, attach and remove are local actions; no plugins or network run.
class AiChatComposerPreview extends StatefulWidget {
  const AiChatComposerPreview({
    super.key,
    this.initialState = AiComposerPreviewState.empty,
    this.strings = AppStrings.zh,
  });

  final AiComposerPreviewState initialState;
  final AppStrings strings;

  @override
  State<AiChatComposerPreview> createState() => _AiChatComposerPreviewState();
}

class _AiChatComposerPreviewState extends State<AiChatComposerPreview> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  late AiComposerPreviewState _fixture;
  String _result = '';

  @override
  void initState() {
    super.initState();
    _select(widget.initialState);
  }

  void _select(AiComposerPreviewState value) {
    _fixture = value;
    _controller.text = value == AiComposerPreviewState.draft
        ? (widget.strings.isZh
              ? '把视频转成 H.265，保留原始音轨。'
              : 'Convert the video to H.265 and keep the original audio.')
        : '';
    _result = '';
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.strings.isZh;
    final scheme = AppDesignTokens.applySurfaces(
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF5E6AD2),
        brightness: Theme.brightnessOf(context),
      ),
    );
    final labels = zh
        ? const ['空白', '草稿', '有附件', '添加中', '生成中']
        : const ['Empty', 'Draft', 'Attached', 'Picking', 'Generating'];
    final actionFill = Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.18),
      scheme.surfaceContainerHigh,
    );
    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: scheme,
        // A small, pure theme for the web preview. Production supplies AppTheme.
        filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? scheme.surfaceContainerHigh
                  : actionFill,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? scheme.onSurface.withValues(alpha: 0.38)
                  : scheme.onSurface,
            ),
            side: WidgetStatePropertyAll(
              BorderSide(color: scheme.outlineVariant),
            ),
          ),
        ),
      ),
      child: Material(
        color: scheme.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (_fixture == AiComposerPreviewState.attachment)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: InputChip(
                    avatar: const Icon(Icons.movie_outlined, size: 18),
                    deleteButtonTooltipMessage: zh
                        ? '移除附件'
                        : 'Remove attachment',
                    label: const Text(
                      '旅行片段_1080p.mp4',
                      overflow: TextOverflow.ellipsis,
                    ),
                    onDeleted: () =>
                        setState(() => _fixture = AiComposerPreviewState.empty),
                  ),
                ),
              AiChatComposer(
                controller: _controller,
                focusNode: _focus,
                strings: widget.strings,
                loading: _fixture == AiComposerPreviewState.generating,
                pickingAttachments: _fixture == AiComposerPreviewState.picking,
                hasAttachments: _fixture == AiComposerPreviewState.attachment,
                onAttach: () => setState(
                  () => _fixture = AiComposerPreviewState.attachment,
                ),
                onSend: () => setState(() {
                  _fixture = AiComposerPreviewState.generating;
                  _controller.clear();
                  _result = zh ? '正在生成，可点击停止。' : 'Generating. You can stop it.';
                }),
                onStop: () => setState(() {
                  _fixture = AiComposerPreviewState.empty;
                  _result = zh
                      ? '已停止，可以继续编辑。'
                      : 'Stopped. You can keep editing.';
                }),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final value in AiComposerPreviewState.values)
                    FilterChip(
                      label: Text(labels[value.index]),
                      selected: _fixture == value,
                      onSelected: (_) => setState(() => _select(value)),
                    ),
                ],
              ),
              if (_result.isNotEmpty) Text(_result),
            ],
          ),
        ),
      ),
    );
  }
}
