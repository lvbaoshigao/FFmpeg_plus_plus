import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ffmpegpp_gui/models/models.dart';
import 'package:ffmpegpp_gui/plugins/plugin_skill_pack.dart';
import 'package:ffmpegpp_gui/services/ai_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _skill(
  String id, {
  String instructions = 'Inspect before editing.',
}) => {
  'id': id,
  'name': id,
  'description': 'Graph guidance',
  'instructions': instructions,
};
Map<String, dynamic> _pack(List<Map<String, dynamic>> skills) => {
  'kind': 'ffmpegpp.agent-skills',
  'schema_version': 1,
  'id': 'video-skills',
  'name': 'Video skills',
  'skills': skills,
};
String _markdown(String name) =>
    '---\nname: $name\ndescription: >-\n  Inspect a graph\n  before editing it.\nlicense: MIT\nmetadata:\n  author: Example\nallowed-tools: shell\n---\n# Instructions\nInspect first.';
List<int> _zip(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.add(ArchiveFile.string(entry.key, entry.value));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  test(
    'real request helper appends enabled skills once and preserves base prompt',
    () {
      final source = [
        {..._skill('off', instructions: 'DISABLED BODY'), 'enabled': false},
        {..._skill('on', instructions: 'ENABLED BODY'), 'enabled': true},
        {..._skill('on', instructions: 'DUPLICATE BODY'), 'enabled': true},
        {..._skill('invalid'), 'enabled': 'true'},
      ];
      final prompt = composeAgentSkillPrompt('custom\nprotocol', source);
      expect(prompt.startsWith('custom\nprotocol'), isTrue);
      expect(prompt, contains('ENABLED BODY'));
      expect(prompt, isNot(contains('DISABLED BODY')));
      expect(prompt, isNot(contains('DUPLICATE BODY')));
      source[1]['enabled'] = false;
      expect(composeAgentSkillPrompt('base', [source[1]]), 'base');
      expect(composeAgentSkillPrompt('base', []), 'base');
    },
  );

  test(
    'request skill section bounds total serialized bytes and scanned rows',
    () {
      final entries = List.generate(
        5,
        (i) => {
          ..._skill('large$i', instructions: '界' * 10922),
          'enabled': true,
        },
      );
      final prompt = composeAgentSkillPrompt('base', entries);
      expect(
        utf8.encode(prompt.substring(4)).length,
        lessThanOrEqualTo(131072),
      );
      expect(prompt, contains('large0'));
      expect(prompt, isNot(contains('large4')));
      final many = List.generate(
        129,
        (i) => {..._skill('s$i'), 'enabled': true},
      );
      expect(composeAgentSkillPrompt('base', many), isNot(contains('(s128)')));
    },
  );

  test(
    'skill JSON round trips enable choice while portable packs cannot enable',
    () {
      final pack = PluginSkillPack.fromJson(_pack([_skill('inspect')]));
      expect(pack.skills.single.enabled, isFalse);
      expect(
        PluginSkillPack.fromJson(pack.toJson()).skills.single.id,
        'inspect',
      );
      final skill = pack.skills.single.copyWith(enabled: true);
      expect(PluginAgentSkill.fromJson(skill.toJson()).enabled, isTrue);
      expect(
        () => PluginSkillPack.fromJson(
          _pack([
            {..._skill('bad'), 'enabled': true},
          ]),
        ),
        throwsFormatException,
      );
      expect(
        () => PluginSkillPack.fromJson({...pack.toJson(), 'commands': []}),
        throwsFormatException,
      );
      expect(
        () =>
            PluginSkillPack.fromJson({...pack.toJson(), 'schema_version': 1.0}),
        throwsFormatException,
      );
    },
  );

  test('skill IDs, counts and UTF-8 instruction budgets are enforced', () {
    expect(
      () => PluginSkillPack.fromJson(_pack([_skill('same'), _skill('same')])),
      throwsFormatException,
    );
    expect(
      () => PluginSkillPack.fromJson(_pack([_skill('x' * 129)])),
      throwsFormatException,
    );
    expect(
      () => PluginSkillPack.fromJson(
        _pack(List.generate(33, (i) => _skill('s$i'))),
      ),
      throwsFormatException,
    );
    expect(
      () => PluginSkillPack.fromJson(
        _pack([_skill('unicode', instructions: '界' * 10923)]),
      ),
      throwsFormatException,
    );
    final full = List.generate(
      4,
      (i) => _skill('s$i', instructions: 'a' * 32768),
    );
    expect(PluginSkillPack.fromJson(_pack(full)).instructionsBytes, 131072);
    expect(
      () => PluginSkillPack.fromJson(_pack([...full, _skill('overflow')])),
      throwsFormatException,
    );
  });

  test(
    'stable merge preserves host settings, deduplicates and owns copies',
    () {
      final original = {
        ..._skill('inspect', instructions: 'Local body'),
        'enabled': true,
      };
      final pack = PluginSkillPack.fromJson(
        _pack([_skill('inspect'), _skill('verify')]),
      );
      final merged = pack.mergeInto([original, Map.of(original)]);
      expect(merged.map((s) => s['id']), ['inspect', 'verify']);
      expect(merged.first['instructions'], 'Local body');
      expect(merged.first['enabled'], isTrue);
      expect(merged.last['enabled'], isFalse);
      merged.first['name'] = 'Changed';
      expect(original['name'], 'inspect');
      expect(pack.mergeInto(merged), merged);
      final config = AppConfig.fromJson(
        AppConfig(agentSkills: merged).toJson(),
      );
      expect(config.agentSkills, merged);
    },
  );

  test(
    'installed budgets reject atomically without modifying existing entries',
    () {
      final existing = List.generate(
        128,
        (i) => {..._skill('existing$i'), 'enabled': false},
      );
      final snapshot = jsonEncode(existing);
      expect(
        () =>
            PluginSkillPack.fromJson(_pack([_skill('new')]))
                .mergeInto(existing),
        throwsFormatException,
      );
      expect(jsonEncode(existing), snapshot);
      final large = List.generate(
        4,
        (i) => {
          ..._skill('full$i', instructions: 'a' * 32768),
          'enabled': false,
        },
      );
      expect(
        () => PluginSkillPack.fromJson(_pack([_skill('new')])).mergeInto(large),
        throwsFormatException,
      );
    },
  );

  test(
    'restricted frontmatter accepts common metadata and folded description',
    () {
      final skill = PluginSkillPack.fromMarkdown(_markdown('graph-check'))
          .skills
          .single;
      expect(skill.id, 'graph-check');
      expect(skill.description, 'Inspect a graph before editing it.');
      expect(skill.instructions, '# Instructions\nInspect first.');
      expect(skill.enabled, isFalse);
      expect(
        PluginSkillPack.fromMarkdown(
          '# Plain body',
          fileName: 'inspect/SKILL.md',
        ).skills.single.name,
        'inspect',
      );
      expect(
        () => PluginSkillPack.fromMarkdown(
          '---\nname: first\nname: second\n---\nbody',
        ),
        throwsFormatException,
      );
      expect(
        () => PluginSkillPack.fromMarkdown('---\nname: *alias\n---\nbody'),
        throwsFormatException,
      );
      expect(
        () => PluginSkillPack.fromMarkdown('---\nname: unterminated'),
        throwsFormatException,
      );
      expect(
        () => PluginSkillPack.fromMarkdown('---\nname: blank\n---\n '),
        throwsFormatException,
      );
    },
  );

  test(
    'ZIP supports root, nested and multiple skills while ignoring companions',
    () {
      final bytes = _zip({
        'SKILL.md': _markdown('root'),
        'skills/crop/SKILL.md': _markdown('crop'),
        'skills/trim/SKILL.md': _markdown('trim'),
        'skills/trim/scripts/run.sh': 'exit 99',
      });
      final pack = PluginSkillPack.fromZip(bytes);
      expect(pack.skills.map((s) => s.id), ['root', 'crop', 'trim']);
      expect(pack.skills.every((s) => !s.enabled), isTrue);
      expect(
        PluginSkillPack.fromBytes(bytes, fileName: 'skills.zip').skills.length,
        3,
      );
      expect(
        PluginSkillPack.fromBytes(
          utf8.encode(_markdown('single')),
          fileName: 'SKILL.md',
        ).skills.single.id,
        'single',
      );
      expect(
        PluginSkillPack.fromBytes(
          utf8.encode(jsonEncode(_pack([_skill('json')]))),
          fileName: 'skills.json',
        ).skills.single.id,
        'json',
      );
    },
  );

  test('ZIP rejects unsafe paths anywhere, aliases, duplicates and links', () {
    for (final path in [
      '../bad.txt',
      '/bad.txt',
      'a/../../b',
      'C:/bad',
      'a//bad',
      './bad',
    ]) {
      expect(
        () => PluginSkillPack.fromZip(
          _zip({'SKILL.md': _markdown('safe'), path: 'bad'}),
        ),
        throwsFormatException,
        reason: path,
      );
    }
    // ZipEncoder normalizes backslashes; alter raw filename bytes to exercise a real hostile ZIP.
    final backslash = Uint8List.fromList(
      _zip({'a/b.txt': 'ignored', 'SKILL.md': _markdown('safe')}),
    );
    for (var i = 0; i + 7 <= backslash.length; i++) {
      if (ascii.decode(backslash.sublist(i, i + 7), allowInvalid: true) ==
          'a/b.txt') {
        backslash[i + 1] = 92;
      }
    }
    expect(() => PluginSkillPack.fromZip(backslash), throwsFormatException);
    expect(
      () => PluginSkillPack.fromZip(
        _zip({
          'a/SKILL.md': _markdown('same'),
          'b/SKILL.md': _markdown('same'),
        }),
      ),
      throwsFormatException,
    );
    expect(
      () => PluginSkillPack.fromZip(
        _zip({'a/SKILL.md': _markdown('a'), 'a/skill.md': _markdown('b')}),
      ),
      throwsFormatException,
    );
    final archive = Archive()
      ..add(ArchiveFile.string('SKILL.md', _markdown('linked'))..mode = 0xa1ff);
    expect(
      () => PluginSkillPack.fromZip(ZipEncoder().encode(archive)),
      throwsFormatException,
    );
  });

  test(
    'ZIP validates local and central checksums for stored and deflate entries',
    () {
      for (final compression in [
        CompressionType.none,
        CompressionType.deflate,
      ]) {
        final archive = Archive()
          ..add(
            ArchiveFile.string('SKILL.md', _markdown('checksum'))
              ..compression = compression,
          );
        final original = Uint8List.fromList(ZipEncoder().encode(archive));
        final directory = ZipDirectory()..read(InputMemoryStream(original));
        expect(
          directory.fileHeaders.single.compressionMethod,
          compression == CompressionType.none ? 0 : 8,
        );
        expect(PluginSkillPack.fromZip(original).skills.single.id, 'checksum');
        for (final central in [false, true]) {
          final corrupt = Uint8List.fromList(original);
          final data = ByteData.sublistView(corrupt);
          final signature = central ? 0x02014b50 : 0x04034b50;
          final crcOffset = central ? 16 : 14;
          var changed = false;
          for (var offset = 0; offset + 46 <= corrupt.length; offset++) {
            if (data.getUint32(offset, Endian.little) == signature) {
              final crc = data.getUint32(offset + crcOffset, Endian.little);
              data.setUint32(offset + crcOffset, crc ^ 1, Endian.little);
              changed = true;
              break;
            }
          }
          expect(changed, isTrue);
          expect(
            () => PluginSkillPack.fromZip(corrupt),
            throwsFormatException,
            reason: '${compression.name}, ${central ? 'central' : 'local'} CRC',
          );
        }
      }
    },
  );

  test('ZIP rejects deflate streams without a final block', () {
    // A single uncompressed deflate block makes BFINAL deterministic. Clearing
    // it leaves exactly the same plaintext, CRC and size but no final block.
    final body = utf8.encode(_markdown('unfinished'));
    final archive = Archive()
      ..add(
        ArchiveFile.string('SKILL.md', utf8.decode(body))
          ..compression = CompressionType.none,
      );
    final original = Uint8List.fromList(ZipEncoder().encode(archive));
    final originalData = ByteData.sublistView(original);
    final directory = ZipDirectory()..read(InputMemoryStream(original));
    final header = directory.fileHeaders.single;
    final local = header.localHeaderOffset;
    final payload =
        local +
        30 +
        originalData.getUint16(local + 26, Endian.little) +
        originalData.getUint16(local + 28, Endian.little);
    final block = Uint8List(body.length + 5);
    final blockData = ByteData.sublistView(block);
    block[0] = 1; // BFINAL=1, BTYPE=00.
    blockData.setUint16(1, body.length, Endian.little);
    blockData.setUint16(3, body.length ^ 0xffff, Endian.little);
    block.setRange(5, block.length, body);
    final bytes = Uint8List.fromList([
      ...original.sublist(0, payload),
      ...block,
      ...original.sublist(payload + body.length),
    ]);
    final data = ByteData.sublistView(bytes);
    final central = directory.centralDirectoryOffset + 5;
    final end = directory.filePosition + 5;
    data.setUint16(local + 8, 8, Endian.little);
    data.setUint32(local + 18, block.length, Endian.little);
    data.setUint16(central + 10, 8, Endian.little);
    data.setUint32(central + 20, block.length, Endian.little);
    data.setUint32(end + 16, central, Endian.little);
    expect(PluginSkillPack.fromZip(bytes).skills.single.id, 'unfinished');
    bytes[payload] = 0; // BFINAL=0, no next block.
    expect(() => PluginSkillPack.fromZip(bytes), throwsFormatException);
  });

  test('ZIP rejects corrupt, oversized, high-entry and declared decompression bombs', () {
    expect(() => PluginSkillPack.fromZip([1, 2, 3]), throwsFormatException);
    expect(
      () => PluginSkillPack.fromZip(
        Uint8List(PluginSkillPack.maxImportBytes + 1),
      ),
      throwsFormatException,
    );
    expect(
      () => PluginSkillPack.fromZip(
        _zip({
          'SKILL.md': _markdown('large'),
          'resource': 'a' * (2 * 1024 * 1024),
        }),
      ),
      throwsFormatException,
    );
    expect(
      () => PluginSkillPack.fromZip(
        _zip({for (var i = 0; i < 257; i++) '$i/SKILL.md': _markdown('s$i')}),
      ),
      throwsFormatException,
    );
    final bytes = Uint8List.fromList(_zip({'SKILL.md': _markdown('bomb')}));
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i + 46 < bytes.length; i++) {
      if (data.getUint32(i, Endian.little) == 0x02014b50) {
        data.setUint32(i + 24, 0x40000000, Endian.little);
        break;
      }
    }
    expect(() => PluginSkillPack.fromZip(bytes), throwsFormatException);

    // A ~1 MiB deflate stream is tiny on disk. Forge both size claims to 40 KiB
    // so a decoder that checks only the directory after inflation would allocate
    // the full payload before noticing the mismatch.
    final zipBomb = Uint8List.fromList(_zip({'SKILL.md': 'A' * (1024 * 1024)}));
    final bombData = ByteData.sublistView(zipBomb);
    var patchedLocal = false;
    var patchedCentral = false;
    for (var i = 0; i + 46 < zipBomb.length; i++) {
      final signature = bombData.getUint32(i, Endian.little);
      if (signature == 0x04034b50 && !patchedLocal) {
        bombData.setUint32(i + 22, 40 * 1024, Endian.little);
        patchedLocal = true;
      } else if (signature == 0x02014b50 && !patchedCentral) {
        bombData.setUint32(i + 24, 40 * 1024, Endian.little);
        patchedCentral = true;
      }
    }
    expect(patchedLocal && patchedCentral, isTrue);
    expect(
      () => PluginSkillPack.fromZip(zipBomb),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'write-time limit',
          'SKILL.md expands beyond its declared limit.',
        ),
      ),
    );
  });
}
