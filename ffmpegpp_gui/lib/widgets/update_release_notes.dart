import 'dart:math' as math;

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../services/shell_open.dart';

/// The shared update dialog's bounded, selectable GitHub-flavored release notes.
class UpdateReleaseNotes extends StatelessWidget {
  const UpdateReleaseNotes({
    super.key,
    required this.notes,
    required this.isZh,
    this.releaseUrl,
    this.loadFailed = false,
    this.onOpenLink,
  });

  final String? notes;
  final bool isZh;
  final String? releaseUrl;
  final bool loadFailed;
  final Future<void> Function(String url)? onOpenLink;

  Uri? _externalUri(String? href) {
    if (href == null) return null;
    var uri = Uri.tryParse(href.trim());
    if (uri == null) return null;
    if (!uri.hasScheme) {
      final base = Uri.tryParse(releaseUrl ?? '');
      if (base == null || !base.hasAuthority) return null;
      uri = base.resolveUri(uri);
    }
    if ((uri.scheme != 'https' && uri.scheme != 'http') ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  Future<void> _openLink(String? href) async {
    final uri = _externalUri(href);
    if (uri != null) await (onOpenLink ?? ShellOpen.url)(uri.toString());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = theme.textTheme.bodySmall!.copyWith(
      color: colors.onSurface,
      fontSize: 13,
      height: 1.5,
    );
    final data = notes?.trim() ?? '';
    if (data.isEmpty) {
      return Text(
        loadFailed
            ? (isZh
                  ? '无法获取此版本的更新日志'
                  : 'Release notes could not be loaded for this version')
            : (isZh ? '暂无更新日志' : 'No release notes available'),
        style: body.copyWith(
          color: colors.onSurfaceVariant,
          fontStyle: FontStyle.italic,
        ),
      );
    }
    final media = MediaQuery.of(context);
    final availableHeight = math.max(
      0.0,
      media.size.height - media.viewInsets.vertical - media.padding.vertical,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.min(360, availableHeight * 0.42),
      ),
      child: SingleChildScrollView(
        key: const ValueKey('update-release-notes-scroll'),
        primary: false,
        child: MarkdownBody(
          data: data,
          selectable: true,
          styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
            p: body,
            a: body.copyWith(
              color: colors.primary,
              decoration: TextDecoration.underline,
            ),
            h1: body.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
            h2: body.copyWith(fontSize: 19, fontWeight: FontWeight.w700),
            h3: body.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
            code: body.copyWith(
              fontFamily: 'monospace',
              fontSize: 12,
              backgroundColor: colors.surfaceContainerHighest,
            ),
            codeblockDecoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            blockSpacing: 10,
            listIndent: 20,
            tableHead: body.copyWith(fontWeight: FontWeight.w600),
            tableBody: body,
            tableColumnWidth: const FlexColumnWidth(),
            tableCellsPadding: const EdgeInsets.all(6),
          ),
          onTapLink: (_, href, _) => _openLink(href),
          imageBuilder: (uri, title, alt) {
            final safeUri = _externalUri(uri.toString());
            final description = alt ?? title ?? (isZh ? '图片' : 'Image');
            if (safeUri == null) return Text(description, style: body);
            return ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: Image.network(
                safeUri.toString(),
                semanticLabel: description,
                cacheWidth: 800,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Text(description, style: body),
              ),
            );
          },
        ),
      ),
    );
  }
}
