# Tabler Icons

The SVGs in [outline/](outline/) come from [Tabler Icons at revision 85e870d](https://github.com/tabler/tabler-icons/tree/85e870dbe8680c2d6deefd062122d30ef1544a41/icons/outline). They are bundled under the [MIT License](LICENSE) and retain the upstream filenames and content.

The [TablerIcon widget](../../lib/widgets/tabler_icon.dart) applies Flutter theme colors to this subset for primary navigation and pipeline node types. The [AppIcon widget](../../lib/widgets/app_icon.dart) also maps common Material action identifiers to these assets for project files, queue controls, configuration libraries, logs, plugins and AI settings, while retaining custom/plugin icon fallbacks and accessibility semantics. To add an icon, copy the SVG from the pinned upstream revision into [outline/](outline/) and register its filename in `TablerGlyph`.

## Logic gates

The seven SVGs in [rele/logic_gates/](../../rele/logic_gates/) use the same Tabler artwork as the pinned revision. The local filenames omit the upstream `logic-` prefix. Search tags in XML comments differ, but the drawing elements and attributes match.

| Local file | Upstream file in `icons/outline/` |
| --- | --- |
| `and.svg` | `logic-and.svg` |
| `nand.svg` | `logic-nand.svg` |
| `nor.svg` | `logic-nor.svg` |
| `not.svg` | `logic-not.svg` |
| `or.svg` | `logic-or.svg` |
| `xnor.svg` | `logic-xnor.svg` |
| `xor.svg` | `logic-xor.svg` |

Both sets of SVGs retain the upstream MIT terms and Paweł Kuna's copyright. Keep the [MIT notice](LICENSE) with the artwork when copying either set. The [asset synchronizer](../../../plugin_sdk/tools/sync_assets.py) mirrors it [beside the logic gates](../../rele/logic_gates/LICENSE). The FFmpeg++ license applies separately to the project's Dart wrappers and mappings.
