import 'package:ffmpegpp_gui/widgets/app_icon.dart';
import 'package:ffmpegpp_gui/widgets/tabler_icon.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Settings and AI actions must resolve to semantic artwork rather than silently
// falling back to a Material font glyph after a call site adopts AppIcon.
const _settingsAndAiIcons = <(String, IconData, TablerGlyph)>[
  ('style_outlined', Icons.style_outlined, TablerGlyph.cards),
  (
    'view_sidebar_outlined',
    Icons.view_sidebar_outlined,
    TablerGlyph.layoutSidebar,
  ),
  ('playlist_play', Icons.playlist_play, TablerGlyph.playlist),
  ('receipt_long_outlined', Icons.receipt_long_outlined, TablerGlyph.fileText),
  (
    'system_update_alt_outlined',
    Icons.system_update_alt_outlined,
    TablerGlyph.download,
  ),
  (
    'swipe_left_alt_outlined',
    Icons.swipe_left_alt_outlined,
    TablerGlyph.swipeLeft,
  ),
  (
    'screenshot_monitor_outlined',
    Icons.screenshot_monitor_outlined,
    TablerGlyph.deviceDesktop,
  ),
  (
    'shutter_speed_outlined',
    Icons.shutter_speed_outlined,
    TablerGlyph.aperture,
  ),
  ('bug_report_outlined', Icons.bug_report_outlined, TablerGlyph.bug),
  ('bar_chart_outlined', Icons.bar_chart_outlined, TablerGlyph.chartBar),
  ('memory_outlined', Icons.memory_outlined, TablerGlyph.cpu),
  ('movie_filter_outlined', Icons.movie_filter_outlined, TablerGlyph.movie),
  ('tune_outlined', Icons.tune_outlined, TablerGlyph.adjustmentsHorizontal),
  ('handyman_outlined', Icons.handyman_outlined, TablerGlyph.tools),
  ('keyboard_outlined', Icons.keyboard_outlined, TablerGlyph.keyboard),
  ('view_module_outlined', Icons.view_module_outlined, TablerGlyph.layoutGrid),
  ('upload_file_outlined', Icons.upload_file_outlined, TablerGlyph.fileUpload),
  ('keyboard', Icons.keyboard, TablerGlyph.keyboard),
  (
    'manage_search_outlined',
    Icons.manage_search_outlined,
    TablerGlyph.listSearch,
  ),
  (
    'notification_add_outlined',
    Icons.notification_add_outlined,
    TablerGlyph.bellPlus,
  ),
  (
    'notifications_active_outlined',
    Icons.notifications_active_outlined,
    TablerGlyph.bellRinging,
  ),
  ('shield_outlined', Icons.shield_outlined, TablerGlyph.shield),
  ('speed_outlined', Icons.speed_outlined, TablerGlyph.gauge),
  ('code', Icons.code, TablerGlyph.code),
  ('event_outlined', Icons.event_outlined, TablerGlyph.calendarEvent),
  ('favorite_outline', Icons.favorite_outline, TablerGlyph.heart),
  ('campaign_outlined', Icons.campaign_outlined, TablerGlyph.speakerphone),
  ('system_update', Icons.system_update, TablerGlyph.download),
  ('key', Icons.key, TablerGlyph.keyIcon),
  ('delete_forever', Icons.delete_forever, TablerGlyph.trashX),
  ('my_location', Icons.my_location, TablerGlyph.currentLocation),
  ('play_circle_fill', Icons.play_circle_fill, TablerGlyph.playerPlay),
  ('search_off', Icons.search_off, TablerGlyph.searchOff),
  ('vpn_key_outlined', Icons.vpn_key_outlined, TablerGlyph.keyIcon),
  ('copy_rounded', Icons.copy_rounded, TablerGlyph.copy),
  ('link', Icons.link, TablerGlyph.link),
  ('power_settings_new', Icons.power_settings_new, TablerGlyph.power),
  ('wifi_tethering', Icons.wifi_tethering, TablerGlyph.accessPoint),
  ('http', Icons.http, TablerGlyph.api),
  (
    'account_balance_wallet_outlined',
    Icons.account_balance_wallet_outlined,
    TablerGlyph.wallet,
  ),
  (
    'cloud_download_outlined',
    Icons.cloud_download_outlined,
    TablerGlyph.cloudDownload,
  ),
  (
    'cloud_sync_outlined',
    Icons.cloud_sync_outlined,
    TablerGlyph.cloudDataConnection,
  ),
  ('delete_sweep_outlined', Icons.delete_sweep_outlined, TablerGlyph.trash),
  (
    'filter_alt_off_outlined',
    Icons.filter_alt_off_outlined,
    TablerGlyph.filterOff,
  ),
  ('graphic_eq_rounded', Icons.graphic_eq_rounded, TablerGlyph.waveform),
  ('label_outline', Icons.label_outline, TablerGlyph.tag),
  (
    'question_answer_outlined',
    Icons.question_answer_outlined,
    TablerGlyph.messages,
  ),
  ('radio_button_off', Icons.radio_button_off, TablerGlyph.circle),
  ('text_fields_rounded', Icons.text_fields_rounded, TablerGlyph.lineHeight),
  (
    'visibility_off_outlined',
    Icons.visibility_off_outlined,
    TablerGlyph.eyeOff,
  ),
  ('visibility_outlined', Icons.visibility_outlined, TablerGlyph.eye),
];

const _existingAppearanceIcons = <(String, IconData, TablerGlyph)>[
  ('translate', Icons.translate, TablerGlyph.language),
  (
    'brightness_6_outlined',
    Icons.brightness_6_outlined,
    TablerGlyph.brightness,
  ),
  ('wallpaper_outlined', Icons.wallpaper_outlined, TablerGlyph.photo),
  ('text_fields', Icons.text_fields, TablerGlyph.lineHeight),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('settings and AI identifiers resolve to semantic Tabler glyphs', () {
    for (final (name, icon, glyph) in _settingsAndAiIcons) {
      expect(appGlyphFor(icon), glyph, reason: name);
    }
    // Flutter aliases play_circle_fill and play_circle_filled to the same icon.
    expect(appGlyphFor(Icons.play_circle_filled), TablerGlyph.playerPlay);
  });

  test('existing appearance mappings remain available', () {
    for (final (name, icon, glyph) in _existingAppearanceIcons) {
      expect(appGlyphFor(icon), glyph, reason: name);
    }
    expect(appGlyphFor(Icons.language_outlined), TablerGlyph.language);
  });

  test(
    'every mapped settings and AI SVG decodes from the asset bundle',
    () async {
      final glyphs = {
        for (final (_, _, glyph) in [
          ..._settingsAndAiIcons,
          ..._existingAppearanceIcons,
        ])
          glyph,
      };
      for (final glyph in glyphs) {
        final picture = await vg.loadPicture(
          SvgAssetLoader(glyph.assetName),
          null,
        );
        try {
          expect(picture.size, const Size(24, 24), reason: glyph.assetName);
        } finally {
          picture.picture.dispose();
        }
      }
    },
  );

  testWidgets('settings and AI AppIcons render their themed SVG artwork', (
    tester,
  ) async {
    const color = Color(0xFF456789);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IconTheme(
            data: const IconThemeData(size: 28, color: color, opacity: 0.5),
            child: Wrap(
              children: [
                for (final (name, icon, _) in _settingsAndAiIcons)
                  AppIcon(icon, key: ValueKey(name)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final (name, _, glyph) in _settingsAndAiIcons) {
      final artwork = find.descendant(
        of: find.byKey(ValueKey(name)),
        matching: find.byType(TablerIcon),
      );
      expect(artwork, findsOneWidget, reason: name);
      expect(tester.widget<TablerIcon>(artwork).glyph, glyph, reason: name);
      final svgArtwork = find.descendant(
        of: artwork,
        matching: find.byType(SvgPicture),
      );
      expect(svgArtwork, findsOneWidget, reason: name);
      final picture = tester.widget<SvgPicture>(svgArtwork);
      expect(
        (picture.bytesLoader as SvgAssetLoader).assetName,
        glyph.assetName,
      );
      expect(picture.width, 28, reason: name);
      expect(picture.height, 28, reason: name);
      expect(
        picture.colorFilter,
        ColorFilter.mode(color.withValues(alpha: 0.5), BlendMode.srcIn),
        reason: name,
      );
    }
    expect(tester.takeException(), isNull);
  });
}
