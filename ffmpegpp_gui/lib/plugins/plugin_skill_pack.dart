import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

/// Host-owned, data-only instructions. Import never grants tools or executes files.
final class PluginAgentSkill {
  const PluginAgentSkill._({
    required this.id,
    required this.name,
    required this.description,
    required this.instructions,
    required this.enabled,
  });

  static const maxInstructionsBytes = 32 * 1024;
  static const maxInstalledSkills = 128;
  static const maxTotalInstructionsBytes = 128 * 1024;

  factory PluginAgentSkill.fromJson(Map<String, dynamic> json) {
    _keys(json, const {'id', 'name', 'description', 'instructions', 'enabled'});
    final enabled = json['enabled'];
    if (enabled != null && enabled is! bool) {
      throw const FormatException('Skill enabled must be a boolean.');
    }
    return PluginAgentSkill._(
      id: _identifier(json['id']),
      name: _text(json['name'], 'name', 256),
      description: _text(
        json['description'] ?? '',
        'description',
        4096,
        empty: true,
      ),
      instructions: _text(
        json['instructions'],
        'instructions',
        maxInstructionsBytes,
      ),
      enabled: enabled == true,
    );
  }

  final String id;
  final String name;
  final String description;
  final String instructions;
  final bool enabled;
  int get instructionsBytes => utf8.encode(instructions).length;

  PluginAgentSkill copyWith({bool? enabled}) => PluginAgentSkill._(
    id: id,
    name: name,
    description: description,
    instructions: instructions,
    enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'instructions': instructions,
    'enabled': enabled,
  };
}

/// Portable skill packs have no enable flag; all new host copies start disabled.
final class PluginSkillPack {
  PluginSkillPack._(this.id, this.name, Iterable<PluginAgentSkill> skills)
    : skills = List<PluginAgentSkill>.unmodifiable(skills);

  static const maxSkills = 32;
  static const maxImportBytes = 2 * 1024 * 1024;
  static const maxArchiveEntries = 256;
  static const maxMarkdownBytes =
      PluginAgentSkill.maxInstructionsBytes + 8 * 1024;

  factory PluginSkillPack.fromJson(Map<String, dynamic> json) {
    _keys(json, const {'kind', 'schema_version', 'id', 'name', 'skills'});
    if (json['kind'] != 'ffmpegpp.agent-skills' ||
        json['schema_version'] is! int ||
        json['schema_version'] != 1) {
      throw const FormatException(
        'Unsupported agent skill kind or schema version.',
      );
    }
    final raw = json['skills'];
    if (raw is! List || raw.isEmpty || raw.length > maxSkills) {
      throw const FormatException('A skill pack must contain 1 to 32 skills.');
    }
    final skills = <PluginAgentSkill>[];
    final seen = <String>{};
    var total = 0;
    for (final item in raw) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Each skill must be an object.');
      }
      _keys(item, const {'id', 'name', 'description', 'instructions'});
      final skill = PluginAgentSkill.fromJson(item);
      if (!seen.add(skill.id)) {
        throw FormatException('Duplicate skill ID: ${skill.id}.');
      }
      total += skill.instructionsBytes;
      if (total > PluginAgentSkill.maxTotalInstructionsBytes) {
        throw const FormatException('Skill pack instructions exceed 128 KiB.');
      }
      skills.add(skill);
    }
    return PluginSkillPack._(
      _identifier(json['id']),
      _text(json['name'], 'pack name', 256),
      skills,
    );
  }

  /// Reads restricted YAML metadata, including folded/literal descriptions.
  /// Unknown metadata (license, compatibility, allowed-tools, etc.) is ignored.
  /// YAML tags, aliases and collections are never interpreted.
  factory PluginSkillPack.fromMarkdown(
    String markdown, {
    String fileName = 'SKILL.md',
  }) {
    final skill = _markdownSkill(markdown, fileName);
    return PluginSkillPack._(skill.id, skill.name, [skill]);
  }

  /// Checks every archive path and central-directory entry before decompression.
  /// Only SKILL.md bodies are read; companion scripts/resources are never run or
  /// extracted. No archive member is ever written to the filesystem.
  factory PluginSkillPack.fromZip(
    List<int> bytes, {
    String name = 'Imported skills',
  }) {
    if (bytes.isEmpty || bytes.length > maxImportBytes) {
      throw const FormatException('Skill ZIP must be at most 2 MiB.');
    }
    try {
      final directory = ZipDirectory()
        ..read(InputMemoryStream(bytes), verify: true);
      if (directory.filePosition < 0 ||
          directory.fileHeaders.isEmpty ||
          directory.fileHeaders.length > maxArchiveEntries ||
          directory.numberOfThisDisk != 0 ||
          directory.diskWithTheStartOfTheCentralDirectory != 0) {
        throw const FormatException('Invalid ZIP or more than 256 entries.');
      }
      final seenPaths = <String>{};
      final candidates = <ZipFileHeader>[];
      var totalBytes = 0;
      for (final header in directory.fileHeaders) {
        final path = _archivePath(header.filename);
        if (!seenPaths.add(path.toLowerCase())) {
          throw const FormatException('ZIP contains duplicate file paths.');
        }
        final mode = (header.externalFileAttributes >> 16) & 0xf000;
        if ((mode != 0 && mode != 0x8000 && mode != 0x4000) ||
            header.generalPurposeBitFlag & 1 != 0 ||
            header.diskNumberStart != 0 ||
            !const {0, 8}.contains(header.compressionMethod)) {
          throw const FormatException(
            'ZIP links, encryption or unsupported compression.',
          );
        }
        if (header.uncompressedSize < 0 ||
            header.compressedSize < 0 ||
            header.uncompressedSize > maxImportBytes ||
            header.compressedSize > bytes.length) {
          throw const FormatException('ZIP entry exceeds size limits.');
        }
        totalBytes += header.uncompressedSize;
        if (totalBytes > maxImportBytes) {
          throw const FormatException('Uncompressed skill ZIP exceeds 2 MiB.');
        }
        if (!header.filename.endsWith('/') &&
            path.split('/').last == 'SKILL.md') {
          if (mode == 0x4000 || header.uncompressedSize > maxMarkdownBytes) {
            throw const FormatException('Invalid or oversized SKILL.md.');
          }
          candidates.add(header);
        }
      }
      if (candidates.isEmpty || candidates.length > maxSkills) {
        throw const FormatException('ZIP must contain 1 to 32 SKILL.md files.');
      }
      // Sort by portable path so repeated imports have the same visible order.
      candidates.sort((a, b) => a.filename.compareTo(b.filename));
      final skills = <PluginAgentSkill>[];
      for (final header in candidates) {
        final content = _readBoundedSkillEntry(header);
        skills.add(_markdownSkill(utf8.decode(content), header.filename));
      }
      return PluginSkillPack.fromJson({
        'kind': 'ffmpegpp.agent-skills',
        'schema_version': 1,
        'id': 'zip-${sha256.convert(bytes).toString().substring(0, 24)}',
        'name': name,
        'skills': [for (final skill in skills) _portableSkill(skill)],
      });
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Invalid or corrupt skill ZIP.');
    }
  }

  factory PluginSkillPack.fromBytes(
    List<int> bytes, {
    required String fileName,
  }) {
    if (bytes.length > maxImportBytes) {
      throw const FormatException('Skill import exceeds 2 MiB.');
    }
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.zip')) {
      return PluginSkillPack.fromZip(bytes, name: fileName);
    }
    final text = utf8.decode(bytes);
    if (lower.endsWith('.md')) {
      return PluginSkillPack.fromMarkdown(text, fileName: fileName);
    }
    if (lower.endsWith('.json')) {
      final data = jsonDecode(text);
      if (data is Map<String, dynamic>) return PluginSkillPack.fromJson(data);
    }
    throw const FormatException('Choose a skill JSON, SKILL.md or ZIP file.');
  }

  final String id;
  final String name;
  final List<PluginAgentSkill> skills;
  int get instructionsBytes =>
      skills.fold(0, (sum, skill) => sum + skill.instructionsBytes);

  /// Stable, atomic merge. Existing IDs win, including their enable choice.
  /// The result contains independent JSON copies rather than pack references.
  List<Map<String, dynamic>> mergeInto(List<Map<String, dynamic>> existing) {
    final merged = <Map<String, dynamic>>[];
    final seen = <String>{};
    var total = 0;
    void add(PluginAgentSkill skill) {
      if (!seen.add(skill.id)) return;
      total += skill.instructionsBytes;
      if (merged.length >= PluginAgentSkill.maxInstalledSkills ||
          total > PluginAgentSkill.maxTotalInstructionsBytes) {
        throw const FormatException(
          'Installed skills exceed 128 entries or 128 KiB.',
        );
      }
      merged.add(skill.toJson());
    }

    for (final raw in existing) {
      add(PluginAgentSkill.fromJson(raw));
    }
    for (final skill in skills) {
      add(skill.copyWith(enabled: false));
    }
    return merged;
  }

  Map<String, dynamic> toJson() => {
    'kind': 'ffmpegpp.agent-skills',
    'schema_version': 1,
    'id': id,
    'name': name,
    'skills': [for (final skill in skills) _portableSkill(skill)],
  };
}

/// Decodes only the small skill body. Unlike ZipFile.getStream(), this enforces
/// a hard write limit while Inflate emits output, even when an older archive
/// release trusts a forged central-directory uncompressedSize for allocation.
Uint8List _readBoundedSkillEntry(ZipFileHeader header) {
  final file = header.file!
    ..verify = true
    ..throwOnError = true;
  final raw = file.getStream(decompress: false);
  raw.setPosition(0);
  final maxOutput = header.uncompressedSize.clamp(
    0,
    PluginSkillPack.maxMarkdownBytes,
  );
  final output = _BoundedSkillOutput(maxOutput);
  if (header.compressionMethod == 0) {
    output.writeStream(raw);
  } else {
    final inflate = Inflate.stream(
      raw,
      output: output,
      uncompressedSize: maxOutput,
    );
    if (!inflate.isFinished || !raw.isEOS) {
      throw const FormatException(
        'Incomplete or trailing SKILL.md deflate data.',
      );
    }
  }
  final content = output.getBytes();
  if (content.length != header.uncompressedSize ||
      content.length > PluginSkillPack.maxMarkdownBytes ||
      getCrc32(content) != header.crc32 ||
      header.crc32 != file.crc32) {
    throw const FormatException('SKILL.md size or checksum mismatch.');
  }
  return Uint8List.fromList(content);
}

/// Every decompressor write path is checked before OutputMemoryStream allocates.
final class _BoundedSkillOutput extends OutputMemoryStream {
  _BoundedSkillOutput(this.limit) : super(size: limit);

  final int limit;

  void _check(int amount) {
    if (amount < 0 || length + amount > limit) {
      throw const FormatException(
        'SKILL.md expands beyond its declared limit.',
      );
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    super.writeBackReference(distance, count);
  }
}

Map<String, dynamic> _portableSkill(PluginAgentSkill skill) =>
    skill.toJson()..remove('enabled');

void _keys(Map<String, dynamic> data, Set<String> allowed) {
  if (data.keys.any((key) => !allowed.contains(key))) {
    throw const FormatException('Unsupported skill field.');
  }
}

String _identifier(Object? value) {
  final id = _text(value, 'id', 128);
  if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._:-]*$').hasMatch(id)) {
    throw const FormatException(
      'Skill IDs must be portable identifiers, max 128 bytes.',
    );
  }
  return id;
}

String _text(Object? value, String field, int max, {bool empty = false}) {
  if (value is! String ||
      (!empty && value.trim().isEmpty) ||
      utf8.encode(value).length > max ||
      value.contains('\u0000')) {
    throw FormatException('Invalid skill $field (maximum $max UTF-8 bytes).');
  }
  return value;
}

String _archivePath(String path) {
  if (path.isEmpty ||
      path.length > 512 ||
      path.contains('\\') ||
      path.contains(':') ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(path) ||
      path.startsWith('/')) {
    throw const FormatException('Unsafe skill ZIP path.');
  }
  final normalized = path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
  if (normalized
      .split('/')
      .any((part) => part.isEmpty || part == '.' || part == '..')) {
    throw const FormatException('Unsafe skill ZIP path.');
  }
  return normalized;
}

PluginAgentSkill _markdownSkill(String source, String fileName) {
  if (utf8.encode(source).length > PluginSkillPack.maxMarkdownBytes) {
    throw const FormatException('SKILL.md exceeds 40 KiB.');
  }
  final text = source
      .replaceFirst(RegExp(r'^\uFEFF'), '')
      .replaceAll('\r\n', '\n');
  final lines = text.split('\n');
  var bodyStart = 0;
  final metadata = <String, String>{};
  if (lines.first.trim() == '---') {
    final end = lines.indexWhere((line) => line.trim() == '---', 1);
    if (end < 0 || utf8.encode(lines.take(end).join('\n')).length > 8 * 1024) {
      throw const FormatException('Invalid or oversized YAML frontmatter.');
    }
    for (var i = 1; i < end; i++) {
      final line = lines[i];
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
      if (line.startsWith(' ') || line.startsWith('\t')) continue;
      final match = RegExp(r'^([A-Za-z][A-Za-z0-9_-]*):(?:[ \t]*(.*))?$')
          .firstMatch(line);
      if (match == null) {
        throw const FormatException(
          'Frontmatter must be a simple YAML mapping.',
        );
      }
      final key = match[1]!;
      if (key != 'name' && key != 'description') continue;
      if (metadata.containsKey(key)) {
        throw FormatException('Duplicate skill metadata: $key.');
      }
      var value = match[2]!.trim();
      if (const {'>', '>-', '>+', '|', '|-', '|+'}.contains(value)) {
        final block = <String>[];
        while (i + 1 < end &&
            (lines[i + 1].trim().isEmpty ||
                lines[i + 1].startsWith(' ') ||
                lines[i + 1].startsWith('\t'))) {
          block.add(lines[++i].trim());
        }
        value = block.join(value.startsWith('>') ? ' ' : '\n').trim();
      } else {
        value = _yamlScalar(value);
      }
      metadata[key] = value;
    }
    bodyStart = end + 1;
  }
  final parts = fileName.replaceAll('\\', '/').split('/');
  final fallback = parts.length > 1
      ? parts[parts.length - 2]
      : 'imported-skill';
  final name = metadata['name'] ?? fallback;
  final id = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}$').hasMatch(name)
      ? name
      : 'skill-${sha256.convert(utf8.encode(name)).toString().substring(0, 24)}';
  return PluginAgentSkill.fromJson({
    'id': id,
    'name': name,
    'description': metadata['description'] ?? '',
    'instructions': lines.skip(bodyStart).join('\n').trim(),
  });
}

String _yamlScalar(String raw) {
  if (raw.startsWith('"')) {
    try {
      final value = jsonDecode(raw);
      if (value is String) return value;
    } catch (_) {}
    throw const FormatException('Invalid quoted YAML scalar.');
  }
  if (raw.startsWith("'")) {
    if (!raw.endsWith("'") || raw.length < 2) {
      throw const FormatException('Invalid quoted YAML scalar.');
    }
    return raw.substring(1, raw.length - 1).replaceAll("''", "'");
  }
  if (raw.isEmpty || RegExp(r'^[!&*\[\]{}>|]').hasMatch(raw)) {
    throw const FormatException(
      'Skill metadata must contain plain text scalars.',
    );
  }
  return raw.replaceFirst(RegExp(r'\s+#.*$'), '').trimRight();
}
