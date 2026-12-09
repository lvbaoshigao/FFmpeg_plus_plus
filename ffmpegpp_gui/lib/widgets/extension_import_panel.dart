import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../pages/ai_settings_mobile.dart';
import '../plugins/plugin_contributions.dart';
import '../plugins/plugin_skill_pack.dart';
import '../providers/app_state.dart';
import '../services/file_picker_gate.dart';
import 'app_alert_dialog.dart';
import 'app_icon.dart';
import 'option_menu_bar.dart';
import 'toast.dart';

/// Shared by standalone settings imports and plugin contribution actions.
/// [beforeApply] lets a plugin host recheck activation after a modal is closed.
Future<bool> showSkillPackImport(
  BuildContext context,
  PluginSkillPack pack, {
  VoidCallback? beforeApply,
}) => _showSkillPackImport(context, pack, beforeApply: beforeApply);

Future<bool> showAiCatalogImport(
  BuildContext context,
  PluginAiCatalog catalog, {
  VoidCallback? beforeApply,
}) => _showAiCatalogImport(context, catalog, beforeApply: beforeApply);

Future<bool> _showSkillPackImport(
  BuildContext context,
  PluginSkillPack pack, {
  VoidCallback? beforeApply,
}) async {
  final state = context.read<AppState>();
  final zh = state.config.language == 'zh';
  final existing = state.config.agentSkills.map((entry) => entry['id']).toSet();
  String? error;
  try {
    pack.mergeInto(state.config.agentSkills);
  } on FormatException catch (problem) {
    error = problem.message;
  }
  final added = pack.skills
      .where((skill) => !existing.contains(skill.id))
      .length;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AppAlertDialog(
      key: const ValueKey('skill_import_preview'),
      scrollable: true,
      title: Text(zh ? '技能导入预览' : 'Preview skill import'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(pack.name, style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              zh
                  ? '新增 $added 项，跳过 ${pack.skills.length - added} 项已有技能。新技能默认禁用；启用后正文会发送给 AI 服务。'
                  : '$added new skills; ${pack.skills.length - added} existing IDs skipped. New skills start disabled. Enabling sends their instructions to your AI provider.',
            ),
            const SizedBox(height: 12),
            for (final skill in pack.skills) ...[
              Text(skill.name, style: Theme.of(ctx).textTheme.titleSmall),
              if (skill.description.isNotEmpty) Text(skill.description),
              Text('${skill.id} · ${skill.instructionsBytes} B'),
              if (existing.contains(skill.id))
                Text(zh ? '保留已有技能' : 'Keep existing skill'),
              const SizedBox(height: 6),
              SelectableText(skill.instructions),
              const Divider(height: 24),
            ],
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm_skill_import'),
          onPressed: error != null || added == 0
              ? null
              : () => Navigator.pop(ctx, true),
          child: Text(zh ? '导入' : 'Import'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    await state.updateConfigAndFlush((config) {
      beforeApply?.call();
      config.agentSkills = pack.mergeInto(config.agentSkills);
      return config;
    });
  } catch (_) {
    if (context.mounted) {
      _reportImportFailure(context, zh);
    }
    rethrow;
  }
  return true;
}

Future<bool> _showAiCatalogImport(
  BuildContext context,
  PluginAiCatalog catalog, {
  VoidCallback? beforeApply,
}) async {
  final state = context.read<AppState>();
  final zh = state.config.language == 'zh';
  final mergeTargets = <String, String>{};
  final selected = await showDialog<PluginAiImportPlan>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        PluginAiImportPlan? plan;
        String? error;
        try {
          plan = catalog.preview(state.config, mergeTargets: mergeTargets);
        } on FormatException catch (problem) {
          error = problem.message;
        }
        return AppAlertDialog(
          key: const ValueKey('ai_import_preview'),
          scrollable: true,
          title: Text(zh ? 'API 配置导入预览' : 'Preview API import'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  catalog.displayName(state.pluginLocale),
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  zh ? '新配置默认禁用。现有密钥和当前供应商保持不变；合并只追加缺失的模型。导入后可在 AI 设置中编辑。' : 'New profiles start disabled. Existing keys and the active provider are preserved. Merging adds missing models. Edit imported profiles in AI settings.',
                ),
                const SizedBox(height: 12),
                for (final source in catalog.profiles) ...[
                  Text(source.name, style: Theme.of(ctx).textTheme.titleSmall),
                  SelectableText('${source.apiUrl}${source.apiPath}'),
                  Text(
                    zh
                        ? '${source.models.length} 个模型'
                        : '${source.models.length} models',
                  ),
                  const SizedBox(height: 8),
                  OptionMenuBar<String>(
                    key: ValueKey('extension_ai_target_${source.sourceId}'),
                    value: mergeTargets[source.sourceId] ?? '',
                    label: zh ? '导入方式' : 'Import target',
                    semanticLabel: zh
                        ? '${source.name} 导入方式'
                        : 'Import target for ${source.name}',
                    expand: true,
                    wrapTriggerText: true,
                    itemLabelMaxLines: null,
                    items: [
                      OptionItem('', zh ? '新增禁用配置' : 'New disabled profile'),
                      for (final target in state.config.aiProfiles)
                        OptionItem(
                          target.id,
                          zh
                              ? '合并到 ${target.name}'
                              : 'Merge into ${target.name}',
                        ),
                    ],
                    onChanged: (target) => refresh(() {
                      if (target.isEmpty) {
                        mergeTargets.remove(source.sourceId);
                      } else {
                        mergeTargets[source.sourceId] = target;
                      }
                    }),
                  ),
                  const Divider(height: 24),
                ],
                if (plan != null)
                  Text(
                    zh
                        ? '新增 ${plan.newProfileCount} 个配置，合并 ${plan.mergedProfileCount} 个配置，追加 ${plan.addedModelCount} 个模型'
                        : '${plan.newProfileCount} new profiles, ${plan.mergedProfileCount} merged profiles, ${plan.addedModelCount} added models',
                  ),
                if (plan != null)
                  for (final item in plan.items)
                    Text(
                      '${item.name}: ${item.addedModelIds.take(20).join(', ')}${item.addedModelIds.length > 20 ? ' …' : ''}',
                    ),
                if (error != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              key: const ValueKey('confirm_ai_import'),
              onPressed: plan == null ? null : () => Navigator.pop(ctx, plan),
              child: Text(zh ? '导入' : 'Import'),
            ),
          ],
        );
      },
    ),
  );
  if (selected == null || !context.mounted) return false;
  try {
    await state.updateConfigAndFlush((config) {
      beforeApply?.call();
      return selected.applyTo(config);
    });
  } catch (_) {
    if (context.mounted) {
      _reportImportFailure(context, zh);
    }
    rethrow;
  }
  return true;
}

void _reportImportFailure(BuildContext context, bool zh) {
  if (!context.mounted) return;
  showToast(
    context,
    zh ? '导入保存失败，请重试。' : 'Could not save the import. Please try again.',
    type: ToastType.error,
  );
}

/// Embeddable settings content. Its parent owns the outer page's scrolling.
class ExtensionImportPanel extends StatefulWidget {
  const ExtensionImportPanel({super.key});

  static Future<bool> showSkillPackImport(
    BuildContext context,
    PluginSkillPack pack, {
    VoidCallback? beforeApply,
  }) => _showSkillPackImport(context, pack, beforeApply: beforeApply);

  static Future<bool> showAiCatalogImport(
    BuildContext context,
    PluginAiCatalog catalog, {
    VoidCallback? beforeApply,
  }) => _showAiCatalogImport(context, catalog, beforeApply: beforeApply);

  @override
  State<ExtensionImportPanel> createState() => _ExtensionImportPanelState();
}

class _ExtensionImportPanelState extends State<ExtensionImportPanel> {
  bool _busy = false;
  String? _error;
  bool get _zh => context.read<AppState>().config.language == 'zh';

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is FormatException
              ? error.message
              : _zh
              ? '导入或保存失败，请重试。'
              : 'Could not import or save. Please try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick(bool skills) => _run(() async {
    final file = await FilePickerGate.run<PlatformFile?>(
      () => FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: skills ? ['json', 'md', 'zip'] : ['json'],
      ),
    );
    if (file == null || !mounted) return;
    final length = file.lengthSync();
    if (length != null && length > PluginSkillPack.maxImportBytes) {
      throw const FormatException('Import files must be at most 2 MiB.');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in file.readAsByteStream()) {
      if (builder.length + chunk.length > PluginSkillPack.maxImportBytes) {
        throw const FormatException('Import files must be at most 2 MiB.');
      }
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    if (!mounted) return;
    if (skills) {
      await showSkillPackImport(
        context,
        PluginSkillPack.fromBytes(bytes, fileName: file.name),
      );
    } else {
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, dynamic>) {
        throw const FormatException('API JSON must be an object.');
      }
      await showAiCatalogImport(context, PluginAiCatalog.fromJson(data));
    }
  });

  Future<bool> _confirmDelete(String name) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AppAlertDialog(
          scrollable: true,
          title: Text(_zh ? '删除 $name？' : 'Delete $name?'),
          content: Text(
            _zh ? '将删除本机保存的副本。' : 'The locally saved copy will be removed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              key: const ValueKey('confirm_extension_delete'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_zh ? '删除' : 'Delete'),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _toggleSkill(int index, PluginAgentSkill skill, bool enabled) =>
      _run(() async {
        await context.read<AppState>().updateConfigAndFlush((config) {
          if (index >= config.agentSkills.length ||
              config.agentSkills[index]['id'] != skill.id) {
            throw const FormatException('Skill changed; please try again.');
          }
          config.agentSkills = [
            for (var i = 0; i < config.agentSkills.length; i++)
              i == index
                  ? PluginAgentSkill.fromJson(config.agentSkills[i])
                        .copyWith(enabled: enabled)
                        .toJson()
                  : config.agentSkills[i],
          ];
          return config;
        });
      });

  Future<void> _deleteSkill(int index, String name) => _run(() async {
    final state = context.read<AppState>();
    final entry = state.config.agentSkills[index];
    if (!await _confirmDelete(name) || !mounted) return;
    await state.updateConfigAndFlush((config) {
      if (index >= config.agentSkills.length ||
          !identical(config.agentSkills[index], entry)) {
        throw const FormatException('Skill changed; please try again.');
      }
      config.agentSkills = [...config.agentSkills]..removeAt(index);
      return config;
    });
  });

  Future<void> _updateProfile(
    String id, {
    bool? enabled,
    bool delete = false,
  }) => _run(() async {
    final state = context.read<AppState>();
    final profile = state.config.aiProfiles
        .where((p) => p.id == id)
        .firstOrNull;
    if (profile == null) return;
    if (delete && (!await _confirmDelete(profile.name) || !mounted)) return;
    await state.updateConfigAndFlush((config) {
      config.aiProfiles = [
        for (final p in config.aiProfiles)
          if (p.id != id) p else if (!delete) p.copyWith(enabled: enabled),
      ];
      final active = config.aiProfiles
          .where((p) => p.id == config.activeAiProfileId)
          .firstOrNull;
      if (config.activeAiProfileId.isNotEmpty &&
          (active == null || !active.enabled)) {
        config.activeAiProfileId =
            config.aiProfiles.where((p) => p.enabled).firstOrNull?.id ?? '';
      }
      return config;
    });
  });

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final zh = state.config.language == 'zh';
    return Column(
      key: const ValueKey('extension_import_panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _heading(zh ? 'API 与 Agent 技能' : 'API & agent skills'),
        Text(
          zh ? '导入配置或技能后，先查看内容，再选择是否启用。' : 'Preview imported configuration and instructions before enabling them.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('import_api_file'),
              onPressed: _busy ? null : () => _pick(false),
              icon: const AppIcon(Icons.api_outlined),
              label: Text(zh ? '导入 API JSON' : 'Import API JSON'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('import_skill_file'),
              onPressed: _busy ? null : () => _pick(true),
              icon: const AppIcon(Icons.description_outlined),
              label: Text(zh ? '导入技能' : 'Import skills'),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        _heading(zh ? 'Agent 技能' : 'Agent skills'),
        Text(
          zh ? '仅启用的技能会附加到 AI 请求。技能不执行脚本，也不授予工具权限。' : 'Enabled skills are appended to AI requests. Skills do not run scripts or grant tool access.',
        ),
        if (state.config.agentSkills.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(zh ? '尚未导入技能' : 'No imported skills'),
          ),
        for (var i = 0; i < state.config.agentSkills.length; i++)
          _skillCard(i, state.config.agentSkills[i], zh),
        _heading(zh ? 'AI 供应商' : 'AI providers'),
        for (final profile in state.config.aiProfiles)
          Padding(
            key: ValueKey('extension_api_${profile.id}'),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  profile.name,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  '${profile.apiUrl} · ${profile.models.length} ${zh ? '个模型' : 'models'}',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(
                      label: zh
                          ? '启用 ${profile.name}'
                          : 'Enable ${profile.name}',
                      child: Switch(
                        key: ValueKey('extension_api_enabled_${profile.id}'),
                        value: profile.enabled,
                        onChanged: _busy
                            ? null
                            : (value) =>
                                  _updateProfile(profile.id, enabled: value),
                      ),
                    ),
                    Text(
                      profile.enabled
                          ? (zh ? '已启用' : 'Enabled')
                          : (zh ? '已禁用' : 'Disabled'),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => MobileAiProviderDetailPage(
                                  profileId: profile.id,
                                ),
                              ),
                            ),
                      child: Text(zh ? '编辑' : 'Edit'),
                    ),
                    TextButton(
                      key: ValueKey('extension_api_delete_${profile.id}'),
                      onPressed: _busy
                          ? null
                          : () => _updateProfile(profile.id, delete: true),
                      child: Text(zh ? '删除' : 'Delete'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _skillCard(int index, Map<String, dynamic> raw, bool zh) {
    PluginAgentSkill? skill;
    try {
      skill = PluginAgentSkill.fromJson(raw);
    } on FormatException {
      /* Recoverable local entry. */
    }
    final parsed = skill;
    final name = parsed?.name ?? (zh ? '无效技能' : 'Invalid skill');
    return Padding(
      key: ValueKey('extension_skill_$index'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(name, style: Theme.of(context).textTheme.titleSmall),
          if (parsed != null && parsed.description.isNotEmpty)
            Text(parsed.description),
          if (parsed == null)
            Text(
              zh
                  ? '这项技能无法读取，可删除后重新导入。'
                  : 'This skill cannot be read. Delete and import it again.',
            ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (parsed != null)
                Semantics(
                  label: zh ? '启用 $name' : 'Enable $name',
                  child: Switch(
                    key: ValueKey('extension_skill_enabled_$index'),
                    value: parsed.enabled,
                    onChanged: _busy
                        ? null
                        : (enabled) => _toggleSkill(index, parsed, enabled),
                  ),
                ),
              if (parsed != null)
                Text(
                  parsed.enabled
                      ? (zh ? '已启用' : 'Enabled')
                      : (zh ? '已禁用' : 'Disabled'),
                ),
              TextButton(
                key: ValueKey('extension_skill_delete_$index'),
                onPressed: _busy ? null : () => _deleteSkill(index, name),
                child: Text(zh ? '删除' : 'Delete'),
              ),
            ],
          ),
          if (parsed != null)
            ExpansionTile(
              key: ValueKey('extension_skill_body_$index'),
              tilePadding: EdgeInsets.zero,
              title: Text(
                zh
                    ? '查看正文（${parsed.instructionsBytes} B）'
                    : 'View instructions (${parsed.instructionsBytes} B)',
              ),
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SelectableText(parsed.instructions),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
