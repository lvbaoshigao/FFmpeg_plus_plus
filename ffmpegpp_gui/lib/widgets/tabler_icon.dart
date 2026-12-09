import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../plugins/plugin_icon_pack.dart';

/// Outline glyphs bundled from Tabler Icons.
enum TablerGlyph {
  arrowRight('arrow-right'),
  chevronDown('chevron-down'),
  chevronUp('chevron-up'),
  circleX('circle-x'),
  externalLink('external-link'),
  stopwatch('stopwatch'),
  terminal('terminal'),
  alertCircle('alert-circle'),
  alertTriangle('alert-triangle'),
  arrowBackUp('arrow-back-up'),
  arrowDown('arrow-down'),
  arrowLeft('arrow-left'),
  arrowUp('arrow-up'),
  bolt('bolt'),
  buildingStore('building-store'),
  check('check'),
  chevronLeft('chevron-left'),
  chevronRight('chevron-right'),
  circleCheck('circle-check'),
  circleMinus('circle-minus'),
  circlePlus('circle-plus'),
  clock('clock'),
  copy('copy'),
  cpu('cpu'),
  database('database'),
  deselect('deselect'),
  deviceFloppy('device-floppy'),
  dots('dots'),
  dotsVertical('dots-vertical'),
  fileImport('file-import'),
  filter('filter'),
  flask('flask'),
  flipHorizontal('flip-horizontal'),
  folderOpen('folder-open'),
  folderPlus('folder-plus'),
  history('history'),
  hourglass('hourglass'),
  inbox('inbox'),
  infoCircle('info-circle'),
  listCheck('list-check'),
  pencil('pencil'),
  photo('photo'),
  playerPause('player-pause'),
  playerPlay('player-play'),
  playerStop('player-stop'),
  playlistAdd('playlist-add'),
  plus('plus'),
  puzzle('puzzle'),
  refresh('refresh'),
  robot('robot'),
  search('search'),
  selectAll('select-all'),
  shieldCheck('shield-check'),
  sitemap('sitemap'),
  topologyStar3('topology-star-3'),
  trash('trash'),
  upload('upload'),
  user('user'),
  x('x'),
  adjustmentsHorizontal('adjustments-horizontal'),
  arrowsJoin('arrows-join'),
  arrowsMinimize('arrows-minimize'),
  aspectRatio('aspect-ratio'),
  brightness('brightness'),
  camera('camera'),
  chartLine('chart-line'),
  clockPlay('clock-play'),
  colorFilter('color-filter'),
  crop('crop'),
  equalizer('adjustments'),
  eraser('eraser'),
  fileExport('file-export'),
  fileMusic('file-music'),
  fileText('file-text'),
  language('language'),
  focus2('focus-2'),
  folders('folders'),
  gauge('gauge'),
  grain('grain'),
  helpCircle('help-circle'),
  layersIntersect('layers-intersect'),
  lineHeight('line-height'),
  listDetails('list-details'),
  movie('movie'),
  music('music'),
  palette('palette'),
  photoCog('photo-cog'),
  resize('resize'),
  rotateClockwise('rotate-clockwise'),
  scissors('scissors'),
  settings('settings'),
  sparkles('sparkles'),
  subtitles('subtitles'),
  switchHorizontal('switch-horizontal'),
  tag('tag'),
  video('video'),
  volume('volume'),
  volume3('volume-3'),
  wand('wand'),
  waveSine('wave-sine'),
  waveSquare('wave-square'),
  accessPoint('access-point'),
  aperture('aperture'),
  api('api'),
  bellPlus('bell-plus'),
  bellRinging('bell-ringing'),
  bug('bug'),
  calendarEvent('calendar-event'),
  cards('cards'),
  chartBar('chart-bar'),
  circle('circle'),
  cloudDataConnection('cloud-data-connection'),
  cloudDownload('cloud-download'),
  code('code'),
  currentLocation('current-location'),
  deviceDesktop('device-desktop'),
  download('download'),
  eye('eye'),
  eyeOff('eye-off'),
  fileUpload('file-upload'),
  filterOff('filter-off'),
  heart('heart'),
  keyIcon('key'),
  keyboard('keyboard'),
  layoutGrid('layout-grid'),
  layoutSidebar('layout-sidebar'),
  link('link'),
  listSearch('list-search'),
  messages('messages'),
  playlist('playlist'),
  power('power'),
  searchOff('search-off'),
  shield('shield'),
  speakerphone('speakerphone'),
  swipeLeft('swipe-left'),
  tools('tools'),
  trashX('trash-x'),
  wallet('wallet'),
  waveform('waveform');

  const TablerGlyph(this._fileName);

  final String _fileName;

  /// Stable declaration key used by plugin icon packs.
  String get key => _fileName;

  /// The SVG's path in the Flutter asset bundle.
  String get assetName => 'assets/tabler_icons/outline/$_fileName.svg';
}

/// A decorative Tabler SVG that inherits size, color and opacity from [IconTheme].
///
/// The enclosing control supplies the accessible label through text or a tooltip.
final class TablerIcon extends StatelessWidget {
  /// Displays a bundled [glyph] with optional overrides for [size] and [color].
  const TablerIcon(
    this.glyph, {
    super.key,
    this.size,
    this.color,
    this.applyTextScaling,
    this.semanticLabel,
    this.textDirection,
    this.useBuiltin = false,
  });

  /// The Tabler artwork to display.
  final TablerGlyph glyph;

  /// The icon's logical size, defaulting to the surrounding [IconTheme].
  final double? size;

  /// The stroke color, defaulting to the surrounding [IconTheme].
  final Color? color;

  /// Whether to follow the text scale, defaulting to the surrounding icon theme.
  final bool? applyTextScaling;

  final String? semanticLabel;
  final TextDirection? textDirection;

  /// Used by the builtin choice preview, independent of the selected pack.
  final bool useBuiltin;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final baseSize = size ?? theme.size ?? 24.0;
    final iconSize = (applyTextScaling ?? theme.applyTextScaling ?? false)
        ? MediaQuery.textScalerOf(context).scale(baseSize)
        : baseSize;
    final baseColor = color ?? theme.color ?? const Color(0xFF000000);
    final opacity = theme.opacity ?? 1.0;
    final iconColor = opacity == 1
        ? baseColor
        : baseColor.withValues(alpha: baseColor.a * opacity);

    Widget builtin() => SvgPicture.asset(
      glyph.assetName,
      width: iconSize,
      height: iconSize,
      colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
      excludeFromSemantics: true,
    );
    final registry = PluginIconRegistry.instance;
    final artwork = useBuiltin
        ? builtin()
        : ListenableBuilder(
            listenable: registry,
            builder: (context, child) {
              final bytes = registry.bytesFor(glyph.key);
              if (bytes == null) return builtin();
              return Image.memory(
                bytes,
                width: iconSize,
                height: iconSize,
                fit: BoxFit.contain,
                color: iconColor,
                colorBlendMode: BlendMode.srcIn,
                excludeFromSemantics: true,
                gaplessPlayback: false,
                errorBuilder: (context, error, stackTrace) => builtin(),
              );
            },
          );
    return Semantics(
      label: semanticLabel,
      textDirection: textDirection,
      child: SizedBox.square(
        dimension: iconSize,
        child: Center(child: artwork),
      ),
    );
  }
}
