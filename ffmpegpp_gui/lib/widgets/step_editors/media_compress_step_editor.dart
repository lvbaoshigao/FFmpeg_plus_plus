import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import 'editor_kit.dart';

/// Compresses video, audio, or images without selecting a different format.
class MediaCompressStepEditor extends StatefulWidget {
  const MediaCompressStepEditor({
    super.key,
    required this.node,
    required this.onChanged,
    this.isZh = true,
  });

  final PipelineNode node;
  final VoidCallback onChanged;
  final bool isZh;

  @override
  State<MediaCompressStepEditor> createState() =>
      _MediaCompressStepEditorState();
}

class _MediaCompressStepEditorState extends State<MediaCompressStepEditor> {
  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final zh = widget.isZh;
    final kind = node.mediaKind;
    final rawLevel = node.params['level'];
    final level = mediaCompressionLevels.contains(rawLevel)
        ? rawLevel as String
        : 'balanced';

    return StepEditorScaffold(
      title: zh ? '体积压缩' : 'Media Compression',
      infoText: zh
          ? '保持当前输入文件的格式和扩展名。实际节省取决于源文件，不保证固定压缩率；'
                '若无法安全减小体积，将保留原文件内容。需要更换格式请使用“格式转换”节点。'
          : 'Keeps the current input format and file extension. Savings depend on '
                'the source; no fixed compression ratio is guaranteed. If the file '
                'cannot safely be made smaller, its original contents are retained. '
                'Use a Convert node to change formats.',
      children: [
        EditorDropdown(
          label: zh ? '媒体类型（必选）' : 'Media Type (required)',
          value: kind?.name ?? '',
          items: [
            if (kind == null) ('', zh ? '请选择' : 'Select'),
            ('video', zh ? '视频' : 'Video'),
            ('audio', zh ? '音频' : 'Audio'),
            ('image', zh ? '图片' : 'Image'),
          ],
          onChanged: (value) {
            if (value.isEmpty) return;
            setState(
              () => node.setGenericMediaType(MediaType.values.byName(value)),
            );
            widget.onChanged();
          },
        ),
        const SizedBox(height: 12),
        EditorDropdown(
          label: zh ? '压缩程度' : 'Compression level',
          value: level,
          items: [
            ('light', zh ? '轻度' : 'Light'),
            ('balanced', zh ? '均衡（推荐）' : 'Balanced (recommended)'),
            ('strong', zh ? '强力' : 'Strong'),
          ],
          onChanged: (value) {
            setState(() => node.params['level'] = value);
            widget.onChanged();
          },
        ),
        const SizedBox(height: 8),
        Text(
          switch (level) {
            'light' =>
              zh
                  ? '优先保留质量，温和压缩。'
                  : 'Gentle compression that prioritizes quality.',
            'strong' =>
              zh
                  ? '更积极地压缩，可能降低清晰度或音质。'
                  : 'More aggressive compression may reduce visual or audio quality.',
            _ => zh ? '兼顾质量和文件体积。' : 'Balances quality and file size.',
          },
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (kind == null) ...[
          const SizedBox(height: 12),
          EditorInfoBox(
            zh
                ? '请先选择媒体类型，或从上游节点连线以自动采用媒体类型。'
                : 'Select a media type, or connect an upstream node to adopt its type.',
          ),
        ],
      ],
    );
  }
}
