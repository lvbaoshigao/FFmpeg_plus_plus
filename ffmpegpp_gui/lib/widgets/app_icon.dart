import 'package:material_ui/material_ui.dart';

import 'tabler_icon.dart';

/// Shared artwork for actions, menus and media types throughout the app.
///
/// Keep Material identifiers at call sites so controls can still compare their
/// actions and plugins can supply any IconData. Symbols without bundled artwork
/// continue to use Flutter's icon renderer.
TablerGlyph? appGlyphFor(IconData? icon) => switch (icon) {
  Icons.add || Icons.add_rounded => TablerGlyph.plus,
  Icons.add_circle_outline => TablerGlyph.circlePlus,
  Icons.remove_circle_outline => TablerGlyph.circleMinus,
  Icons.close || Icons.close_rounded => TablerGlyph.x,
  Icons.check || Icons.check_rounded || Icons.done => TablerGlyph.check,
  Icons.check_circle || Icons.check_circle_outline => TablerGlyph.circleCheck,
  Icons.error || Icons.error_outline => TablerGlyph.alertCircle,
  Icons.warning_amber ||
  Icons.warning_amber_rounded => TablerGlyph.alertTriangle,
  Icons.info || Icons.info_outline => TablerGlyph.infoCircle,
  Icons.help || Icons.help_outline => TablerGlyph.helpCircle,
  Icons.delete ||
  Icons.delete_outline ||
  Icons.delete_sweep ||
  Icons.delete_sweep_outlined => TablerGlyph.trash,
  Icons.cleaning_services_outlined => TablerGlyph.eraser,
  Icons.play_arrow ||
  Icons.play_arrow_rounded ||
  Icons.play_circle_filled ||
  Icons.play_circle_outline => TablerGlyph.playerPlay,
  Icons.pause || Icons.pause_circle_outline => TablerGlyph.playerPause,
  Icons.stop || Icons.stop_circle_outlined => TablerGlyph.playerStop,
  Icons.refresh ||
  Icons.replay ||
  Icons.restart_alt ||
  Icons.sync => TablerGlyph.refresh,
  Icons.save || Icons.save_outlined => TablerGlyph.deviceFloppy,
  Icons.edit ||
  Icons.edit_outlined ||
  Icons.drive_file_rename_outline => TablerGlyph.pencil,
  Icons.copy ||
  Icons.copy_all ||
  Icons.copy_outlined ||
  Icons.copy_rounded ||
  Icons.content_copy ||
  Icons.file_copy_outlined => TablerGlyph.copy,
  Icons.search || Icons.search_rounded => TablerGlyph.search,
  Icons.filter_alt || Icons.filter_alt_outlined => TablerGlyph.filter,
  Icons.file_upload || Icons.file_upload_outlined => TablerGlyph.fileExport,
  Icons.file_download || Icons.file_download_outlined => TablerGlyph.fileImport,
  Icons.cloud_upload_outlined || Icons.upload => TablerGlyph.upload,
  Icons.folder ||
  Icons.folder_outlined ||
  Icons.folder_open ||
  Icons.folder_open_outlined => TablerGlyph.folderOpen,
  Icons.create_new_folder_outlined => TablerGlyph.folderPlus,
  Icons.movie ||
  Icons.movie_outlined ||
  Icons.movie_creation_outlined ||
  Icons.movie_filter_outlined => TablerGlyph.movie,
  Icons.videocam ||
  Icons.videocam_outlined ||
  Icons.video_file_outlined => TablerGlyph.video,
  Icons.image ||
  Icons.image_outlined ||
  Icons.photo_outlined => TablerGlyph.photo,
  Icons.audiotrack ||
  Icons.audiotrack_outlined ||
  Icons.music_note => TablerGlyph.music,
  Icons.audio_file_outlined => TablerGlyph.fileMusic,
  Icons.access_time || Icons.schedule => TablerGlyph.clock,
  Icons.history => TablerGlyph.history,
  Icons.bolt || Icons.bolt_outlined => TablerGlyph.bolt,
  Icons.account_tree || Icons.account_tree_outlined => TablerGlyph.sitemap,
  Icons.storefront_outlined => TablerGlyph.buildingStore,
  Icons.hub_outlined => TablerGlyph.topologyStar3,
  Icons.extension || Icons.extension_outlined => TablerGlyph.puzzle,
  Icons.science_outlined => TablerGlyph.flask,
  Icons.fact_check_outlined => TablerGlyph.listCheck,
  Icons.smart_toy || Icons.smart_toy_outlined => TablerGlyph.robot,
  Icons.person || Icons.person_outline => TablerGlyph.user,
  Icons.verified_user_outlined => TablerGlyph.shieldCheck,
  Icons.tune ||
  Icons.tune_rounded ||
  Icons.tune_outlined => TablerGlyph.adjustmentsHorizontal,
  Icons.settings || Icons.settings_outlined => TablerGlyph.settings,
  Icons.auto_awesome || Icons.auto_awesome_outlined => TablerGlyph.sparkles,
  Icons.palette || Icons.palette_outlined => TablerGlyph.palette,
  Icons.brightness_6_outlined => TablerGlyph.brightness,
  Icons.wallpaper_outlined => TablerGlyph.photo,
  Icons.text_fields || Icons.text_fields_rounded => TablerGlyph.lineHeight,
  Icons.translate || Icons.language_outlined => TablerGlyph.language,
  Icons.hourglass_empty ||
  Icons.hourglass_empty_rounded ||
  Icons.hourglass_top_rounded => TablerGlyph.hourglass,
  Icons.more_vert => TablerGlyph.dotsVertical,
  Icons.more_horiz => TablerGlyph.dots,
  Icons.undo => TablerGlyph.arrowBackUp,
  Icons.arrow_upward => TablerGlyph.arrowUp,
  Icons.arrow_downward => TablerGlyph.arrowDown,
  Icons.arrow_back => TablerGlyph.arrowLeft,
  Icons.chevron_left => TablerGlyph.chevronLeft,
  Icons.chevron_right => TablerGlyph.chevronRight,
  Icons.expand_more ||
  Icons.keyboard_arrow_down ||
  Icons.keyboard_arrow_down_rounded => TablerGlyph.chevronDown,
  Icons.expand_less ||
  Icons.keyboard_arrow_up ||
  Icons.keyboard_arrow_up_rounded => TablerGlyph.chevronUp,
  Icons.arrow_forward => TablerGlyph.arrowRight,
  Icons.cancel || Icons.cancel_outlined => TablerGlyph.circleX,
  Icons.open_in_new => TablerGlyph.externalLink,
  Icons.timer_outlined => TablerGlyph.stopwatch,
  Icons.terminal => TablerGlyph.terminal,
  Icons.speed || Icons.speed_outlined => TablerGlyph.gauge,
  Icons.article_outlined || Icons.receipt_long_outlined => TablerGlyph.fileText,
  Icons.trending_up => TablerGlyph.chartLine,
  Icons.playlist_add || Icons.playlist_add_rounded => TablerGlyph.playlistAdd,
  Icons.select_all => TablerGlyph.selectAll,
  Icons.deselect => TablerGlyph.deselect,
  Icons.inbox_outlined => TablerGlyph.inbox,
  Icons.memory || Icons.memory_outlined => TablerGlyph.cpu,
  Icons.storage => TablerGlyph.database,
  Icons.flip => TablerGlyph.flipHorizontal,
  Icons.widgets || Icons.widgets_outlined => TablerGlyph.layersIntersect,
  Icons.list_alt_outlined ||
  Icons.format_list_bulleted => TablerGlyph.listDetails,
  Icons.camera_alt_outlined => TablerGlyph.camera,
  Icons.style_outlined => TablerGlyph.cards,
  Icons.view_sidebar_outlined => TablerGlyph.layoutSidebar,
  Icons.playlist_play => TablerGlyph.playlist,
  Icons.system_update ||
  Icons.system_update_alt_outlined => TablerGlyph.download,
  Icons.swipe_left_alt_outlined => TablerGlyph.swipeLeft,
  Icons.screenshot_monitor_outlined => TablerGlyph.deviceDesktop,
  Icons.shutter_speed_outlined => TablerGlyph.aperture,
  Icons.bug_report_outlined => TablerGlyph.bug,
  Icons.bar_chart_outlined => TablerGlyph.chartBar,
  Icons.handyman_outlined => TablerGlyph.tools,
  Icons.keyboard || Icons.keyboard_outlined => TablerGlyph.keyboard,
  Icons.view_module_outlined => TablerGlyph.layoutGrid,
  Icons.upload_file_outlined => TablerGlyph.fileUpload,
  Icons.manage_search_outlined => TablerGlyph.listSearch,
  Icons.notification_add_outlined => TablerGlyph.bellPlus,
  Icons.notifications_active_outlined => TablerGlyph.bellRinging,
  Icons.shield_outlined => TablerGlyph.shield,
  Icons.code => TablerGlyph.code,
  Icons.event_outlined => TablerGlyph.calendarEvent,
  Icons.favorite_outline => TablerGlyph.heart,
  Icons.campaign_outlined => TablerGlyph.speakerphone,
  Icons.key || Icons.vpn_key_outlined => TablerGlyph.keyIcon,
  Icons.delete_forever => TablerGlyph.trashX,
  Icons.my_location => TablerGlyph.currentLocation,
  Icons.search_off => TablerGlyph.searchOff,
  Icons.link => TablerGlyph.link,
  Icons.power_settings_new => TablerGlyph.power,
  Icons.wifi_tethering => TablerGlyph.accessPoint,
  Icons.http => TablerGlyph.api,
  Icons.account_balance_wallet_outlined => TablerGlyph.wallet,
  Icons.cloud_download_outlined => TablerGlyph.cloudDownload,
  Icons.cloud_sync_outlined => TablerGlyph.cloudDataConnection,
  Icons.filter_alt_off_outlined => TablerGlyph.filterOff,
  Icons.graphic_eq_rounded => TablerGlyph.waveform,
  Icons.label_outline => TablerGlyph.tag,
  Icons.question_answer_outlined => TablerGlyph.messages,
  Icons.radio_button_off => TablerGlyph.circle,
  Icons.visibility_off_outlined => TablerGlyph.eyeOff,
  Icons.visibility_outlined => TablerGlyph.eye,
  _ => null,
};

/// A themed application icon using the bundled Tabler outline artwork.
///
/// Preserves Icon's public contract, including semantic labels, text scaling,
/// directional mirroring and the Material fallback for custom/plugin icons.
class AppIcon extends Icon {
  const AppIcon(
    super.icon, {
    super.key,
    super.size,
    super.fill,
    super.weight,
    super.grade,
    super.opticalSize,
    super.color,
    super.shadows,
    super.semanticLabel,
    super.textDirection,
    super.applyTextScaling,
    super.blendMode,
    super.fontWeight,
  });

  @override
  Widget build(BuildContext context) {
    final glyph = appGlyphFor(icon);
    final theme = IconTheme.of(context);
    // Preserve explicit font styling and non-default inherited variations.
    // IconTheme.of supplies defaults (weight 400, grade 0, optical size 48).
    if (glyph == null ||
        (fill ?? theme.fill ?? 0) != 0 ||
        weight != null ||
        (theme.weight != null && theme.weight != 400) ||
        grade != null ||
        (theme.grade != null && theme.grade != 0) ||
        opticalSize != null ||
        (theme.opticalSize != null && theme.opticalSize != 48) ||
        fontWeight != null ||
        blendMode != null ||
        (shadows ?? theme.shadows)?.isNotEmpty == true) {
      return super.build(context);
    }
    final direction = textDirection ?? Directionality.of(context);
    Widget artwork = TablerIcon(
      glyph,
      size: size,
      color: color,
      applyTextScaling: applyTextScaling,
      textDirection: direction,
    );
    if (icon!.matchTextDirection && direction == TextDirection.rtl) {
      artwork = Transform.flip(flipX: true, child: artwork);
    }
    return Semantics(
      label: semanticLabel,
      textDirection: direction,
      child: artwork,
    );
  }
}
