import 'package:ffmpegpp_gui/plugins/plugin_manifest.dart';
import 'package:ffmpegpp_gui/plugins/plugin_node_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> nodeJson() => {
  'id': 'volume',
  'name': 'Volume',
  'fun': 'Change audio level',
  'IsLogic': true,
  'IO': {'inputs': 1, 'outputs': 1},
  'input_types': ['audio'],
  'output_type': 'audio',
  'schema_version': 1,
  'fields': [
    {
      'key': 'gain',
      'label': 'Gain',
      'type': 'number',
      'default': 0,
      'min': -60,
      'max': 24,
    },
    {
      'key': 'count',
      'label': 'Count',
      'type': 'integer',
      'default': 2,
      'min': 1,
      'max': 8,
    },
    {'key': 'enabled', 'label': 'Enabled', 'type': 'boolean', 'default': true},
    {'key': 'title', 'label': 'Title', 'type': 'string', 'default': ''},
    {
      'key': 'mode',
      'label': 'Mode',
      'type': 'select',
      'default': 'soft',
      'options': ['soft', 'hard'],
    },
  ],
};

Map<String, dynamic> manifestJson({String id = 'org.example.volume'}) => {
  'format_version': 1,
  'id': id,
  'api_version': 1,
  'app_version': '>=6.0.0-beta2 <7.0.0',
  'Basic_info': {
    'Name': 'Volume',
    'Version': '1.2.0-beta.2+test',
    'IsPreview': true,
    'Summary': 'Example plugin',
  },
  'module': 'plugin.wasm',
  'Node_info': [nodeJson()],
};

void main() {
  group('plugin extension declarations', () {
    test(
      'omitted additions preserve legacy metadata and only omitted input types default',
      () {
        final manifest = PluginManifest.fromJson(manifestJson());
        expect(manifest.settings, isNull);
        expect(manifest.requiredCapabilities, isEmpty);
        expect(manifest.toJson(), isNot(contains('settings')));
        expect(manifest.toJson(), isNot(contains('required_capabilities')));
        final node = manifest.nodes.single;
        expect(node.outputPolicy, 'required');
        expect(node.category, 'transform');
        expect(node.defaultColor, isNull);
        expect(node.connectionRules, isNull);
        for (final key in [
          'output_policy',
          'category',
          'default_color',
          'connection_rules',
        ]) {
          expect(node.toJson(), isNot(contains(key)));
        }
        expect(
          PluginNodeDefinition.fromJson(
            nodeJson()..remove('input_types'),
          ).inputTypes,
          ['video', 'audio', 'image'],
        );
        for (final value in [
          null,
          [],
          ['audio', 'audio'],
          ['text'],
          'audio',
        ]) {
          expect(
            () => PluginNodeDefinition.fromJson(
              nodeJson()..['input_types'] = value,
            ),
            throwsFormatException,
          );
        }
      },
    );

    test(
      'settings, colors, optional output and direction rules round trip',
      () {
        final json = manifestJson();
        json['settings'] = {
          'schema_version': 1,
          'fields': nodeJson()['fields'],
        };
        json['required_capabilities'] = pluginSupportedCapabilities.toList();
        final node = (json['Node_info'] as List).single as Map;
        node['default_color'] = '#19aBcD';
        node['output_policy'] = 'optional';
        node['category'] = 'analyze';
        node['connection_rules'] = {
          'upstream': {
            'deny': [
              {'builtin_type': 'extractAudio'},
              {'category': 'control'},
            ],
          },
          'downstream': {
            'deny': [
              {'plugin_id': 'org.example.other', 'node_id': 'sink'},
            ],
          },
        };
        final manifest = PluginManifest.fromJson(json);
        manifest.validateCompatibility('6.0.0-beta2');
        expect(manifest.settings!.defaults['count'], 2);
        expect(manifest.nodes.single.defaultColor, '#19aBcD');
        expect(
          manifest.nodes.single.connectionRules!.upstream.first.builtinType,
          'extractAudio',
        );
        expect(
          manifest.nodes.single.connectionRules!.downstream.single.nodeId,
          'sink',
        );
        expect(
          PluginManifest.fromJson(manifest.toJson()).toJson(),
          manifest.toJson(),
        );
        expect(manifest.withNodes([]).settings, same(manifest.settings));
        expect(
          manifest.withNodes([]).requiredCapabilities,
          manifest.requiredCapabilities,
        );
      },
    );

    test(
      'strict extensions reject nulls, ambiguous colors and unknown policies',
      () {
        for (final key in [
          'default_color',
          'output_policy',
          'category',
          'connection_rules',
        ]) {
          expect(
            () => PluginNodeDefinition.fromJson(nodeJson()..[key] = null),
            throwsFormatException,
          );
        }
        for (final color in [
          '#123',
          '#80123456',
          'red',
          '#gg2233',
          '#11223344',
          ' #112233',
        ]) {
          expect(
            () => PluginNodeDefinition.fromJson(
              nodeJson()..['default_color'] = color,
            ),
            throwsFormatException,
          );
        }
        expect(
          () => PluginNodeDefinition.fromJson(
            nodeJson()..['output_policy'] = 'none',
          ),
          throwsFormatException,
        );
        expect(
          () => PluginNodeDefinition.fromJson(
            nodeJson()..['category'] = 'translated name',
          ),
          throwsFormatException,
        );
      },
    );

    test(
      'deny selectors use exactly one stable identity and bounded directions',
      () {
        for (final selector in [
          {},
          {'builtin_type': 'unknown'},
          {'builtin_type': 'plugin'},
          {'builtin_type': 'renamed'},
          {'builtin_type': 'clip', 'category': 'transform'},
          {'plugin_id': 'org.example.other'},
          {'node_id': 'sink'},
          {'plugin_id': 'invalid', 'node_id': 'sink'},
          {'category': 'video'},
          {'category': 'control', 'display_name': 'logic'},
        ]) {
          expect(
            () => PluginConnectionSelector.fromJson(
              Map<String, dynamic>.from(selector),
            ),
            throwsFormatException,
          );
        }
        for (final rule in [
          {'default': 'allow'},
          {'upstream': null},
          {'upstream': {}},
          {
            'upstream': {'deny': null},
          },
          {
            'upstream': {'allow': [], 'deny': []},
          },
          {
            'upstream': {
              'deny': [
                {'category': 'control'},
                {'category': 'control'},
              ],
            },
          },
          {
            'downstream': {
              'deny': List.generate(65, (_) => {'category': 'output'}),
            },
          },
        ]) {
          expect(
            () =>
                PluginConnectionRules.fromJson(Map<String, dynamic>.from(rule)),
            throwsFormatException,
          );
        }
      },
    );

    test(
      'setting schemas and values share strict ordinary field validation',
      () {
        final definition = PluginSettingsDefinition.fromJson({
          'schema_version': 1,
          'fields': nodeJson()['fields'],
        });
        expect(definition.validateValues({'count': 4})['gain'], 0);
        expect(() => definition.defaults['count'] = 3, throwsUnsupportedError);
        for (final values in [
          <String, dynamic>{'secret': 'no'},
          {'count': 0},
          {'mode': 'invalid'},
          {'enabled': 1},
        ]) {
          expect(
            () => definition.validateValues(values),
            throwsFormatException,
          );
        }
        for (final schema in [
          {'schema_version': 2, 'fields': []},
          {'schema_version': 1, 'fields': null},
          {
            'schema_version': 1,
            'fields': [nodeJson()['fields'][0], nodeJson()['fields'][0]],
          },
          {
            'schema_version': 1,
            'fields': [
              {
                'key': 'password',
                'label': 'Secret',
                'type': 'secret',
                'default': '',
              },
            ],
          },
        ]) {
          expect(
            () => PluginSettingsDefinition.fromJson(schema),
            throwsFormatException,
          );
        }
      },
    );

    test(
      'required capability names are strict and unavailable features reject',
      () {
        for (final value in [
          null,
          'settings.v1',
          ['settings.v1', 'settings.v1'],
          [''],
          ['settings'],
          ['Settings.v1'],
          ['settings.v0'],
        ]) {
          expect(
            () => PluginManifest.fromJson(
              manifestJson()..['required_capabilities'] = value,
            ),
            throwsFormatException,
          );
        }
        final unknown = PluginManifest.fromJson(
          manifestJson()..['required_capabilities'] = ['future.v2'],
        );
        expect(
          () => unknown.validateCompatibility('6.0.0-beta2'),
          throwsFormatException,
        );
        final supported = PluginManifest.fromJson(
          manifestJson()..['required_capabilities'] = ['settings.v1'],
        );
        expect(
          () => supported.validateCompatibility(
            '6.0.0-beta2',
            supportedCapabilities: const {},
          ),
          throwsFormatException,
        );
      },
    );
  });

  group('plugin display localizations', () {
    test('legacy manifests retain their text and serialized shape', () {
      final manifest = PluginManifest.fromJson(manifestJson());
      expect(manifest.supportedLanguages, isEmpty);
      expect(manifest.displayName('zh-CN'), manifest.name);
      expect(manifest.displaySummary('zh-CN'), manifest.summary);
      expect(
        manifest.nodes.single.displayDescription('zh'),
        'Change audio level',
      );
      expect(manifest.nodes.single.fields.first.displayLabel('zh'), 'Gain');
      expect(manifest.basicInfo.toJson(), isNot(contains('localizations')));
      expect(manifest.nodes.single.toJson(), isNot(contains('localizations')));
    });

    test(
      'locale and field fallback preserve canonical metadata and snapshots',
      () {
        final json = manifestJson();
        (json['Basic_info'] as Map)['localizations'] = {
          'zh': {'Name': '音量', 'Summary': '中文说明'},
          'ZH_hant': {'Summary': '繁體說明'},
          'en': {'Summary': 'English description'},
        };
        final node = (json['Node_info'] as List).single as Map;
        node['localizations'] = {
          'zh': {'name': '音量节点', 'fun': '调整音量'},
        };
        (node['fields'] as List).first['localizations'] = {
          'zh': {'label': '增益'},
          'de': {'label': 'Verstärkung'},
        };
        final manifest = PluginManifest.fromJson(json);
        expect(manifest.supportedLanguages, ['zh', 'zh-Hant', 'en', 'de']);
        expect(manifest.displayName('zh-Hant-TW'), '音量');
        expect(manifest.displaySummary('zh_hant_TW'), '繁體說明');
        expect(manifest.displaySummary('zh-CN'), '中文说明');
        expect(manifest.displaySummary('fr'), 'English description');
        expect(manifest.displayName('fr'), 'Volume');
        expect(manifest.displayName('invalid locale'), 'Volume');
        expect(manifest.nodes.single.displayName('zh'), '音量节点');
        expect(manifest.nodes.single.displayDescription('zh-CN'), '调整音量');
        expect(
          manifest.nodes.single.fields.first.displayLabel('de-DE'),
          'Verstärkung',
        );
        expect(manifest.name, 'Volume');
        expect(manifest.nodes.single.fields.first.validateValue(2), 2);
        final restored = PluginManifest.fromJson(manifest.toJson());
        expect(restored.toJson(), manifest.toJson());
        expect(restored.displaySummary('zh-Hant'), '繁體說明');
        final catalog = PluginNodeCatalog()..replaceAll([manifest]);
        expect(
          catalog.lookup(manifest.id, 'volume')!.displayDescription('zh'),
          '调整音量',
        );
        (json['Basic_info'] as Map)['localizations']['zh']['Summary'] =
            'mutated';
        expect(manifest.displaySummary('zh'), '中文说明');
        expect(
          () => manifest.supportedLanguages.add('fr'),
          throwsUnsupportedError,
        );
      },
    );

    test('display translations cannot extend executable declarations', () {
      final invalid = [
        {
          'zh': {'Version': '2.0.0'},
        },
        {
          'zh': {'Summary': 3},
        },
        {
          'zh': {'Name': ' '},
        },
        {
          'zh': {'Summary': 'x' * 4097},
        },
        {
          'zh': {'Summary': 'bad\u0000text'},
        },
        {
          'invalid locale': {'Summary': 'bad'},
        },
        {
          'en-us': {'Summary': 'one'},
          'en_US': {'Summary': 'two'},
        },
        {'zh': <String, dynamic>{}},
        {
          for (var i = 0; i < 33; i++) 'en-$i': {'Summary': 'Too many'},
        },
      ];
      for (final translations in invalid) {
        final json = manifestJson();
        (json['Basic_info'] as Map)['localizations'] = translations;
        expect(() => PluginManifest.fromJson(json), throwsFormatException);
      }
      final node = nodeJson()
        ..['localizations'] = {
          'zh': {'IsLogic': false},
        };
      expect(() => PluginNodeDefinition.fromJson(node), throwsFormatException);
      final field = Map<String, dynamic>.from(
        (nodeJson()['fields'] as List).first,
      );
      field['localizations'] = {
        'zh': {'min': -100},
      };
      expect(
        () => PluginFieldDefinition.fromJson(field),
        throwsFormatException,
      );
    });
  });

  group('manifest v1 contract', () {
    test('round trips declarations and defaults to denied capabilities', () {
      final manifest = PluginManifest.fromJson(manifestJson());
      expect(manifest.name, 'Volume');
      expect(manifest.version, '1.2.0-beta.2+test');
      expect(manifest.isPreview, isTrue);
      expect(manifest.modulePath, 'plugin.wasm');
      expect(manifest.nodes.single.isLogic, isTrue);
      expect(manifest.permissions.grantKeys, isEmpty);
      expect(manifest.limits.toJson(), {
        'memory_mb': 16,
        'time_ms': 1000,
        'fuel': 1000000,
      });
      expect(manifest.dependencies, isEmpty);
      expect(
        PluginManifest.fromJson(manifest.toJson()).toJson(),
        manifest.toJson(),
      );
      expect(manifest.supportsAppVersion('6.0.0-beta1'), isFalse);
      expect(manifest.supportsAppVersion('6.0.0-beta2'), isTrue);
      expect(manifest.supportsAppVersion('6.2.1'), isTrue);
      expect(manifest.supportsAppVersion('7.0.0'), isFalse);
      expect(
        () => manifest.validateCompatibility('7.0.0'),
        throwsFormatException,
      );
      expect(
        () => manifest.validateCompatibility('6.0.0', supportedApiVersion: 2),
        throwsFormatException,
      );
    });

    test('optional author and relative package icon round trip', () {
      final json = manifestJson();
      (json['Basic_info'] as Map)['Author'] = 'Example Studio';
      (json['Basic_info'] as Map)['Icon'] = 'assets/plugin-icon.png';
      final manifest = PluginManifest.fromJson(json);
      expect(manifest.basicInfo.author, 'Example Studio');
      expect(manifest.basicInfo.iconPath, 'assets/plugin-icon.png');
      expect(
        PluginManifest.fromJson(manifest.toJson()).basicInfo.toJson(),
        manifest.basicInfo.toJson(),
      );

      for (final path in [
        '../icon.png',
        '/icon.png',
        r'assets\icon.png',
        'icon.svg',
        'assets/icon.png\u0000',
      ]) {
        final invalid = manifestJson();
        (invalid['Basic_info'] as Map)['Icon'] = path;
        expect(
          () => PluginManifest.fromJson(invalid),
          throwsFormatException,
          reason: path,
        );
      }
    });

    test('data-only manifests do not invent undeclared nodes', () {
      final json = manifestJson()
        ..remove('module')
        ..remove('Node_info');
      final manifest = PluginManifest.fromJson(json);
      expect(manifest.nodes, isEmpty);
      expect(manifest.module, isNull);
      expect(
        () => PluginManifest.fromJson(manifestJson()..remove('module')),
        throwsFormatException,
      );
    });

    test('requires correctly typed Basic_info fields and semver', () {
      for (final key in ['Name', 'Version', 'IsPreview', 'Summary']) {
        final json = manifestJson();
        (json['Basic_info'] as Map).remove(key);
        expect(
          () => PluginManifest.fromJson(json),
          throwsFormatException,
          reason: key,
        );
      }
      final json = manifestJson();
      (json['Basic_info'] as Map)['IsPreview'] = 'false';
      expect(() => PluginManifest.fromJson(json), throwsFormatException);
      (json['Basic_info'] as Map)['IsPreview'] = false;
      (json['Basic_info'] as Map)['Version'] = 'v1';
      expect(() => PluginManifest.fromJson(json), throwsFormatException);
    });

    test(
      'rejects unsupported API/format versions and unknown executable fields',
      () {
        for (final key in ['api_version', 'format_version']) {
          for (final value in [0, 2, 1.0, '1']) {
            expect(
              () => PluginManifest.fromJson(manifestJson()..[key] = value),
              throwsFormatException,
            );
          }
        }
        expect(
          () => PluginManifest.fromJson(manifestJson()..['action'] = 'shell'),
          throwsFormatException,
        );
        for (final id in [
          '../escape',
          'volume',
          'org.example/volume',
          'ORG.Example.Volume',
          'org.example\u0000evil',
        ]) {
          expect(
            () => PluginManifest.fromJson(manifestJson(id: id)),
            throwsFormatException,
          );
        }
      },
    );

    test('rejects module traversal and platform absolute paths', () {
      for (final path in [
        '/plugin.wasm',
        '../plugin.wasm',
        'x/../plugin.wasm',
        './plugin.wasm',
        'x//plugin.wasm',
        r'x\plugin.wasm',
        r'C:\plugin.wasm',
        'plugin.wasm\u0000',
        'plugin.exe',
      ]) {
        expect(
          () => PluginManifest.fromJson(manifestJson()..['module'] = path),
          throwsFormatException,
          reason: path,
        );
      }
      expect(
        PluginManifest.fromJson(
          manifestJson()..['module'] = 'wasm/main.wasm',
        ).modulePath,
        'wasm/main.wasm',
      );
    });

    test(
      'rejects hard resource limit overflows instead of silently clamping',
      () {
        for (final entry in {
          'memory_mb': 65,
          'time_ms': 5001,
          'fuel': 10000001,
        }.entries) {
          expect(
            () => PluginLimits.fromJson({entry.key: entry.value}),
            throwsFormatException,
          );
          expect(
            () => PluginLimits.fromJson({entry.key: 0}),
            throwsFormatException,
          );
          expect(
            () => PluginLimits.fromJson({entry.key: 1.0}),
            throwsFormatException,
          );
        }
        expect(
          () => const PluginLimits(memoryMb: 100).validate(),
          throwsFormatException,
        );
        expect(
          PluginLimits.fromJson({
            'memory_mb': 64,
            'time_ms': 5000,
            'fuel': 10000000,
          }).memoryBytes,
          64 * 1024 * 1024,
        );
      },
    );

    test(
      'canonicalizes exact HTTPS origins and retains separate capability grants',
      () {
        final permissions = PluginPermissions.fromJson({
          'files': {'read': true},
          'network': ['https://EXAMPLE.org:443/'],
        });
        expect(permissions.filesWrite, isFalse);
        expect(permissions.network, ['https://example.org']);
        expect(permissions.grantKeys, {
          'files.read',
          'network:https://example.org',
        });
        for (final origin in [
          'http://example.org',
          'https://u:p@example.org',
          'https://example.org/path',
          'https://example.org?q=1',
          'https://example.org#fragment',
          'https://example.org:0',
          'https://example.org:65536',
          'https://*.example.org',
          r'https://example.org\evil',
        ]) {
          expect(
            () => PluginPermissions.fromJson({
              'network': [origin],
            }),
            throwsFormatException,
            reason: origin,
          );
        }
        expect(
          () => PluginPermissions.fromJson({
            'network': ['https://example.org', 'https://example.org/'],
          }),
          throwsFormatException,
        );
        expect(
          () => PluginPermissions.fromJson({
            'files': {'read': 'true'},
          }),
          throwsFormatException,
        );
        expect(
          () => PluginPermissions.fromJson({'shell': true}),
          throwsFormatException,
        );
      },
    );

    test(
      'validates dependency comparator and rejects self/duplicate dependencies',
      () {
        final json = manifestJson()
          ..['dependencies'] = [
            {'id': 'org.example.base', 'version': '>=1.0.0-beta.2 <2.0.0'},
          ];
        final dependency = PluginManifest.fromJson(json).dependencies.single;
        expect(dependency.matches('1.0.0-beta.11'), isTrue);
        expect(dependency.matches('1.0.0-alpha'), isFalse);
        json['dependencies'] = [
          {'id': json['id'], 'version': '*'},
        ];
        expect(() => PluginManifest.fromJson(json), throwsFormatException);
        json['dependencies'] = [
          {'id': 'org.example.base', 'version': '1.0.0'},
          {'id': 'org.example.base', 'version': '>=1.0.0'},
        ];
        expect(() => PluginManifest.fromJson(json), throwsFormatException);
      },
    );

    test('copies contribution JSON without authorizing application fields', () {
      final theme = <String, dynamic>{
        'id': 'glass',
        'tokens': {'card_style': 'liquid'},
      };
      final ai = <String, dynamic>{
        'providers': [
          {'id': 'example'},
        ],
      };
      final manifest = PluginManifest.fromJson(
        manifestJson()
          ..['themes'] = [theme]
          ..['ai_configs'] = [ai],
      );
      (theme['tokens'] as Map)['card_style'] = 'changed';
      expect((manifest.themes.single['tokens'] as Map)['card_style'], 'liquid');
      expect(
        () => manifest.themes.single['id'] = 'changed',
        throwsUnsupportedError,
      );
      expect(
        () => PluginManifest.fromJson(
          manifestJson()
            ..['themes'] = [
              {'invalid': double.nan},
            ],
        ),
        throwsFormatException,
      );
      Object? nested;
      for (var i = 0; i < 40; i++) {
        nested = [nested];
      }
      expect(
        () => PluginManifest.fromJson(
          manifestJson()
            ..['themes'] = [
              {'deep': nested},
            ],
        ),
        throwsFormatException,
      );
    });
  });

  group('host node field schema and values', () {
    test('validates all field kinds and only applies declared defaults', () {
      final node = PluginNodeDefinition.fromJson(nodeJson());
      expect(node.validateValues({}), {
        'gain': 0,
        'count': 2,
        'enabled': true,
        'title': '',
        'mode': 'soft',
      });
      expect(
        node.validateValues({
          'count': 3.0,
          'enabled': false,
          'title': 'label',
          'mode': 'hard',
        }, fillDefaults: false),
        {'count': 3, 'enabled': false, 'title': 'label', 'mode': 'hard'},
      );
      expect(
        PluginNodeDefinition.fromJson(node.toJson()).toJson(),
        node.toJson(),
      );
      for (final values in [
        <String, dynamic>{'gain': double.infinity},
        {'gain': 25},
        {'gain': '1'},
        {'count': 1.5},
        {'count': 0},
        {'enabled': 1},
        {'title': null},
        {'mode': 'other'},
        {'action': 'shell'},
      ]) {
        expect(
          () => node.validateValues(values),
          throwsFormatException,
          reason: '$values',
        );
      }
    });

    test(
      'does not clamp or lose precision when normalizing integer fields',
      () {
        final field = PluginFieldDefinition.fromJson({
          'key': 'integer',
          'label': 'Integer',
          'type': 'integer',
          'default': 0,
        });
        expect(field.validateValue(9007199254740993), 9007199254740993);
        expect(field.validateValue(3.0), 3);
        expect(() => field.validateValue(1e100), throwsFormatException);
        expect(
          () => PluginFieldDefinition.fromJson({
            'key': 'integer',
            'label': 'Integer',
            'type': 'integer',
            'default': 0,
            'max': 1e100,
          }),
          throwsFormatException,
        );
      },
    );

    test('rejects duplicate nodes, fields, malformed IO and media', () {
      expect(
        () => PluginManifest.fromJson(
          manifestJson()..['Node_info'] = [nodeJson(), nodeJson()],
        ),
        throwsFormatException,
      );
      final node = nodeJson();
      node['fields'] = [node['fields'][0], node['fields'][0]];
      expect(() => PluginNodeDefinition.fromJson(node), throwsFormatException);
      for (final inputs in [0, 2, '1']) {
        expect(
          () => PluginNodeDefinition.fromJson(
            nodeJson()..['IO'] = {'inputs': inputs, 'outputs': 1},
          ),
          throwsFormatException,
        );
      }
      expect(
        () => PluginNodeDefinition.fromJson(
          nodeJson()..['input_types'] = ['audio', 'audio'],
        ),
        throwsFormatException,
      );
      expect(
        () => PluginNodeDefinition.fromJson(
          nodeJson()..['output_type'] = 'shell',
        ),
        throwsFormatException,
      );
      expect(
        () => PluginNodeDefinition.fromJson(nodeJson()..['schema_version'] = 2),
        throwsFormatException,
      );
    });

    test('rejects malformed schemas before the host renders them', () {
      final base = {
        'key': 'n',
        'label': 'Number',
        'type': 'number',
        'default': 0,
      };
      for (final bad in [
        base..['unknown'] = true,
        {
          'key': 'n',
          'label': 'Number',
          'type': 'number',
          'default': 10,
          'max': 2,
        },
        {
          'key': 'n',
          'label': 'Number',
          'type': 'number',
          'default': 0,
          'min': 2,
          'max': 1,
        },
        {
          'key': 'n',
          'label': 'Number',
          'type': 'integer',
          'default': 1,
          'min': 0.5,
        },
        {'key': 'x', 'label': 'X', 'type': 'string', 'default': '', 'min': 0},
        {
          'key': 'x',
          'label': 'X',
          'type': 'select',
          'default': 'a',
          'options': ['a', 'a'],
        },
        {'key': 'x', 'label': 'X', 'type': 'select', 'default': 'a'},
        {'key': 'x', 'label': 'X', 'type': 'widget', 'default': ''},
      ]) {
        expect(
          () => PluginFieldDefinition.fromJson(bad),
          throwsFormatException,
        );
      }
    });
  });

  group('semver precedence and comparator ranges', () {
    test('uses SemVer prerelease precedence and ignores build metadata', () {
      final versions = [
        '1.0.0-alpha',
        '1.0.0-alpha.1',
        '1.0.0-alpha.beta',
        '1.0.0-beta',
        '1.0.0-beta.2',
        '1.0.0-beta.11',
        '1.0.0-rc.1',
        '1.0.0',
      ];
      for (var i = 1; i < versions.length; i++) {
        expect(
          PluginVersion.parse(
            versions[i - 1],
          ).compareTo(PluginVersion.parse(versions[i])),
          lessThan(0),
        );
      }
      expect(
        PluginVersion.parse(
          '1.0.0+a',
        ).compareTo(PluginVersion.parse('1.0.0+b')),
        0,
      );
      expect(
        PluginVersion.parse(
          '999999999999999999999.0.0',
        ).compareTo(PluginVersion.parse('999999999999999999998.0.0')),
        greaterThan(0),
      );
      expect(
        PluginVersionConstraint.parse(
          '>=1.0.0-beta.2 <1.0.0',
        ).matches('1.0.0-beta.11'),
        isTrue,
      );
      expect(
        PluginVersionConstraint.parse('>=1.0.0-beta.2 <1.0.0').matches('1.0.0'),
        isFalse,
      );
      expect(
        PluginVersionConstraint.parse('1.0.0').matches('1.0.0+build'),
        isTrue,
      );
      expect(
        PluginVersionConstraint.parse('*').matches('0.0.0-preview'),
        isTrue,
      );
    });

    test('rejects malformed semver and comparator syntax', () {
      for (final value in [
        '1',
        '1.0',
        'v1.0.0',
        '01.0.0',
        '1.01.0',
        '1.0.0-01',
        '1.0.0-',
        '1.0.0+',
      ]) {
        expect(
          () => PluginVersion.parse(value),
          throwsFormatException,
          reason: value,
        );
      }
      for (final value in [
        '',
        '^1.0.0',
        '>= 1.0.0',
        '>=1.0.0 || <2.0.0',
        '=>1.0.0',
        '**',
      ]) {
        expect(
          () => PluginVersionConstraint.parse(value),
          throwsFormatException,
          reason: value,
        );
      }
    });
  });

  group('enabled node catalog', () {
    test(
      'publishes only live declarations, matching plugin and schema versions',
      () {
        final catalog = PluginNodeCatalog();
        final source = manifestJson();
        final manifest = PluginManifest.fromJson(source);
        catalog.replaceAll([manifest]);
        final entry = catalog.entries.single;
        expect(entry.pluginId, manifest.id);
        expect(entry.pluginVersion, manifest.version);
        expect(entry.definition.id, 'volume');
        expect(
          catalog.isAvailable(
            manifest.id,
            'volume',
            version: manifest.version,
            schemaVersion: 1,
          ),
          isTrue,
        );
        expect(
          catalog.isAvailable(manifest.id, 'volume', version: 'old'),
          isFalse,
        );
        expect(
          catalog.isAvailable(manifest.id, 'volume', schemaVersion: 2),
          isFalse,
        );
        expect(catalog.lookup(manifest.id, 'undeclared'), isNull);
        catalog.clear();
        expect(catalog.lookup(manifest.id, 'volume'), isNull);
        expect(catalog.entries, isEmpty);
        // A stored snapshot remains available to graph code, never to execution.
        expect((source['Node_info'] as List).single['name'], 'Volume');
        expect(catalog.isAvailable(manifest.id, 'volume'), isFalse);
      },
    );

    test(
      'rejects malformed publication atomically and protects live snapshots',
      () {
        final catalog = PluginNodeCatalog();
        final manifest = PluginManifest.fromJson(manifestJson());
        catalog.publish([manifest]);
        final revision = catalog.revision;
        expect(
          () => catalog.replaceAll([manifest, manifest]),
          throwsFormatException,
        );
        expect(catalog.revision, revision);
        expect(catalog.plugin(manifest.id)?.version, manifest.version);
        expect(
          () => catalog.replaceAll([
            PluginManifest(
              id: manifest.id,
              appVersion: '*',
              basicInfo: manifest.basicInfo,
              limits: const PluginLimits(memoryMb: 100),
            ),
          ]),
          throwsFormatException,
        );
        expect(catalog.revision, revision);
        expect(() => catalog.entries.clear(), throwsUnsupportedError);
        expect(
          () => catalog.lookup(manifest.id, 'volume')!.fields.clear(),
          throwsUnsupportedError,
        );
      },
    );
  });
}
