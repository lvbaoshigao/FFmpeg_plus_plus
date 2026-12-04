import 'package:material_ui/material_ui.dart';

import '../../platform/app_platform.dart';
import '../app_dropdown.dart';
import '../app_slider.dart';
import 'editor_kit.dart';

class AvProcessStepEditor extends ParamsStepEditor {
  const AvProcessStepEditor({
    super.key,
    required super.params,
    required super.onChanged,
    super.isZh = true,
  });

  @override
  State<AvProcessStepEditor> createState() => _AvProcessStepEditorState();
}

class _AvProcessStepEditorState extends State<AvProcessStepEditor> with StepEditorState<AvProcessStepEditor> {
  static const _gpuCodecs = {
    'CPU': ['libx264', 'libx265', 'libvpx-vp9', 'libaom-av1', 'libsvtav1', 'libx264rgb', 'copy'],
    'NVIDIA': ['h264_nvenc', 'hevc_nvenc', 'av1_nvenc'],
    'AMD': ['h264_amf', 'hevc_amf', 'av1_amf'],
    'Intel': ['h264_qsv', 'hevc_qsv', 'av1_qsv', 'vp9_qsv'],
    // Android 硬编：内置 ffmpeg 已通过 --enable-mediacodec 启用
    // h264_mediacodec / hevc_mediacodec 编码器（NDK MediaCodec，无需 JVM）。
    'Android': ['h264_mediacodec', 'hevc_mediacodec'],
  };
  static const _codecLabels = {
    'libx264': 'H.264 (x264)',
    'libx265': 'H.265/HEVC (x265)',
    'libvpx-vp9': 'VP9',
    'libaom-av1': 'AV1 (libaom)',
    'libsvtav1': 'AV1 (SVT-AV1)',
    'libx264rgb': 'H.264 RGB',
    'h264_nvenc': 'H.264 (NVENC)',
    'hevc_nvenc': 'H.265 (NVENC)',
    'av1_nvenc': 'AV1 (NVENC)',
    'h264_amf': 'H.264 (AMF)',
    'hevc_amf': 'H.265 (AMF)',
    'av1_amf': 'AV1 (AMF)',
    'h264_qsv': 'H.264 (QSV)',
    'hevc_qsv': 'H.265 (QSV)',
    'av1_qsv': 'AV1 (QSV)',
    'vp9_qsv': 'VP9 (QSV)',
    'h264_mediacodec': 'H.264 (MediaCodec)',
    'hevc_mediacodec': 'H.265 (MediaCodec)',
  };
  static String _copyLabel(bool zh) => zh ? '复制流 (不重编码)' : 'Copy Stream';
  static Map<String, String> _audioCodecLabelsFor(bool zh) => {
    'aac': 'AAC',
    'libmp3lame': 'MP3 (LAME)',
    'libopus': 'Opus',
    'libvorbis': 'Vorbis',
    'flac': zh ? 'FLAC (无损)' : 'FLAC (Lossless)',
    'pcm_s16le': 'PCM 16-bit',
    'ac3': zh ? 'AC3 (杜比)' : 'AC3 (Dolby)',
    'eac3': zh ? 'E-AC3 (杜比+)' : 'E-AC3 (Dolby+)',
    'copy': zh ? '复制流' : 'Copy Stream',
  };
  static const _presets = ['ultrafast', 'superfast', 'veryfast', 'faster', 'fast', 'medium', 'slow', 'slower', 'veryslow'];
  static const _resolutions = ['original', '2160p', '1080p', '720p', '480p', '360p', 'custom'];
  static const _fpsOptions = ['keep', '24', '25', '30', '48', '50', '60', '120', 'custom'];
  static const _audioCodecs = ['aac', 'libmp3lame', 'libopus', 'libvorbis', 'flac', 'pcm_s16le', 'ac3', 'eac3', 'copy'];
  static const _audioBitrates = [64, 96, 128, 160, 192, 256, 320, 512];
  static const _channels = ['keep', '1', '2', '6', '8'];
  static const _pixFmts = ['auto', 'yuv420p', 'yuv422p', 'yuv444p', 'yuv420p10le', 'yuv422p10le', 'nv12', 'p010le', 'rgb24'];

  late TextEditingController _bitrateCtrl, _resWCtrl, _resHCtrl, _fpsCtrl, _audioBitrateCtrl;
  late (Object?, Object?, Object?, Object?, Object?) _fieldValues;

  (Object?, Object?, Object?, Object?, Object?) get _currentFieldValues =>
      (p['video_bitrate'], p['resolution_w'], p['resolution_h'], p['fps_value'], p['audio_bitrate']);

  @override
  void initState() {
    super.initState();
    p.putIfAbsent('video_codec', () => 'libx264');
    p.putIfAbsent('gpu', () => 'CPU');
    p['gpu'] ??= 'CPU';
    // iOS 无 MediaCodec/NVENC 等硬编，回退 CPU；Android 保留 MediaCodec 选项。
    if (isMobilePlatform && !isAndroidPlatform && p['gpu'] != 'CPU') {
      p['gpu'] = 'CPU';
      if (!(_gpuCodecs['CPU'] ?? []).contains(p['video_codec'])) {
        p['video_codec'] = 'libx264';
      }
    }
    p.putIfAbsent('rate_mode', () => 'keep');
    p.putIfAbsent('preset', () => 'medium');
    p.putIfAbsent('resolution', () => 'original');
    p.putIfAbsent('fps', () => 'keep');
    p.putIfAbsent('audio_codec', () => 'aac');
    p.putIfAbsent('audio_channels', () => 'keep');
    p.putIfAbsent('pix_fmt', () => 'auto');
    // 验证 video_codec 是否有效，无效则重置为默认值
    if (p['video_codec'] == null ||
        !_allCodecs.contains(p['video_codec'])) {
      p['video_codec'] = 'libx264';
    }
    _bitrateCtrl = TextEditingController(text: '${p['video_bitrate'] ?? ''}');
    _resWCtrl = TextEditingController(text: '${p['resolution_w'] ?? ''}');
    _resHCtrl = TextEditingController(text: '${p['resolution_h'] ?? ''}');
    _fpsCtrl = TextEditingController(text: '${p['fps_value'] ?? ''}');
    _audioBitrateCtrl = TextEditingController(text: '${p['audio_bitrate'] ?? ''}');
    _fieldValues = _currentFieldValues;
  }

  @override
  void didUpdateWidget(covariant AvProcessStepEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final values = _currentFieldValues;
    if (values == _fieldValues) return;
    final previous = _fieldValues;
    _fieldValues = values;
    for (final (controller, oldValue, value) in [
      (_bitrateCtrl, previous.$1, values.$1), (_resWCtrl, previous.$2, values.$2),
      (_resHCtrl, previous.$3, values.$3), (_fpsCtrl, previous.$4, values.$4),
      (_audioBitrateCtrl, previous.$5, values.$5),
    ]) {
      if (oldValue == value) continue;
      final text = '${value ?? ''}';
      if (controller.text != text &&
          (value is! num || num.tryParse(controller.text) != value)) {
        controller.text = text;
      }
    }
  }

  @override
  void dispose() {
    _bitrateCtrl.dispose(); _resWCtrl.dispose(); _resHCtrl.dispose(); _fpsCtrl.dispose(); _audioBitrateCtrl.dispose();
    super.dispose();
  }

  static int _crfMaxForCodec(String codec) {
    if (codec.contains('av1') || codec.contains('vp9') || codec == 'libvpx-vp9' || codec == 'libaom-av1' || codec == 'libsvtav1') return 63;
    return 51; // H.264/H.265
  }

  static const _allCodecs = [
    'libx264', 'libx265', 'libvpx-vp9', 'libaom-av1', 'libsvtav1', 'libx264rgb',
    'h264_nvenc', 'hevc_nvenc', 'av1_nvenc',
    'h264_amf', 'hevc_amf', 'av1_amf',
    'h264_qsv', 'hevc_qsv', 'av1_qsv', 'vp9_qsv',
    // Android 硬编（MediaCodec）
    'h264_mediacodec', 'hevc_mediacodec',
    'copy',
  ];

  Set<String> get _gpuAccelerated => Set<String>.from(_gpuCodecs[p['gpu']] ?? []);


  Widget _dropdown({required String label, required String value, required List<String> items,
      List<String>? itemLabels, required ColorScheme cs, required ValueChanged<String> onChanged}) {
    final safe = items.contains(value) ? value : items.first;
    return EditorDropdown(
      label: label,
      value: safe,
      dense: false,
      items: List.generate(items.length, (i) => (items[i], itemLabels != null ? itemLabels[i] : items[i])),
      onChanged: onChanged,
    );
  }

  Widget _codecDropdown(ColorScheme cs, bool zh) {
    final gpu = p['gpu'] as String? ?? 'CPU';
    final accel = _gpuAccelerated;
    final current = p['video_codec'] as String? ?? 'libx264';
    final safe = _allCodecs.contains(current) ? current : _allCodecs.first;

    final items = _allCodecs.map((codec) {
      final label = codec == 'copy' ? _copyLabel(zh) : (_codecLabels[codec] ?? codec);
      final isAccel = accel.contains(codec);
      final isCpu = (_gpuCodecs['CPU'] ?? []).contains(codec);
      final isCopy = codec == 'copy';

      var suffix = '';
      var textColor = cs.onSurfaceVariant;
      var weight = FontWeight.w400;
      if (gpu != 'CPU' && !isCopy) {
        if (isAccel) {
          suffix = ' ⚡$gpu';
          textColor = cs.primary;
          weight = FontWeight.w600;
        } else if (isCpu) {
          suffix = ' (CPU)';
          textColor = cs.onSurfaceVariant;
        }
      }
      return AppDropdownItem<String>(
        codec,
        '$label$suffix',
        textColor: textColor,
        fontWeight: weight,
      );
    }).toList();

    return AppDropdown<String>(
      label: zh ? '编码器' : 'Codec',
      value: safe,
      height: 44,
      searchable: true,
      searchHint: zh ? '搜索编码器' : 'Search codec',
      emptyLabel: zh ? '无匹配编码器' : 'No matching codec',
      items: items,
      onChanged: (v) {
        update('video_codec', v);
        // 切换编码器后按新上限夹取已存的 CRF（AV1/VP9 上限 63，H.26x 上限 51），
        // 否则 Slider 断言崩溃且 ffmpeg 收到超界 CRF
        final maxCrf = _crfMaxForCodec(v);
        final cur = (p['crf'] as num?)?.toInt();
        if (cur != null && cur > maxCrf) p['crf'] = maxCrf;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final zh = widget.isZh;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(zh ? '视频' : 'Video', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.primary)),
        const SizedBox(height: 10),
        // GPU 厂商选择：Android 保留 MediaCodec 硬编选项（内置 ffmpeg 已启用
        // --enable-mediacodec 编码器）；iOS 无硬编方案，仅保留 CPU。
        _dropdown(label: 'GPU',
          value: isMobilePlatform && !isAndroidPlatform
              ? 'CPU'
              : p['gpu'] as String? ?? 'CPU',
          items: isMobilePlatform ? (isAndroidPlatform ? const ['CPU', 'Android'] : const ['CPU']) : const ['CPU', 'NVIDIA', 'AMD', 'Intel'], cs: cs,
          onChanged: (v) {
            p['gpu'] = v;
            // 切换厂商后，若当前编码器不属于新厂商且不可用则回到安全默认值
            if (!(_gpuCodecs[v] ?? []).contains(p['video_codec'])) {
              final newSet = _gpuCodecs[v] ?? const <String>[];
              // 选 Android（MediaCodec）时其编码器集合与桌面厂商完全不相交，
              // 直接切到该集合第一个硬编编码器；其余厂商维持原行为
              // （CPU 软编保留，由下方提示条说明"将使用 CPU 处理"）。
              if (v == 'Android' && newSet.isNotEmpty) {
                p['video_codec'] = newSet.first;
              } else if (!(_gpuCodecs['CPU'] ?? []).contains(p['video_codec']) && newSet.isNotEmpty) {
                p['video_codec'] = newSet.first;
              }
            }
            setState(() {}); widget.onChanged();
          }),
        if (isMobilePlatform && !isAndroidPlatform)
          Padding(padding: const EdgeInsets.only(top: 4), child: Row(children: [
            Icon(Icons.info_outline, size: 13, color: cs.outline),
            const SizedBox(width: 4),
            Expanded(child: Text(
              zh ? '移动端暂不支持 GPU 硬件加速（iOS 无 MediaCodec/NVENC），当前使用 CPU 编码'
                 : 'GPU acceleration is unavailable on mobile; using CPU encoding',
              style: TextStyle(fontSize: 11, color: cs.outline),
            )),
          ])),
        const SizedBox(height: 8),
        _codecDropdown(cs, zh),
        // Android MediaCodec 提示：硬编按码率/CQ 控制（后端会在未设码率时
        // 补默认 8 Mbps，CRF 自动映射为 CQ 质量），避免用户误以为设置无效
        if (p['gpu'] == 'Android' && p['video_codec'] != 'copy')
          Padding(padding: const EdgeInsets.only(top: 4), child: Row(children: [
            Icon(Icons.info_outline, size: 13, color: cs.outline),
            const SizedBox(width: 4),
            Expanded(child: Text(
              zh ? 'MediaCodec 硬编：按码率控制质量（未设置时默认 8 Mbps），CRF 模式映射为硬件 CQ 质量'
                 : 'MediaCodec uses bitrate control (8 Mbps default); CRF maps to hardware CQ quality',
              style: TextStyle(fontSize: 11, color: cs.outline),
            )),
          ])),
        if (p['gpu'] != 'CPU' && !_gpuAccelerated.contains(p['video_codec']) && p['video_codec'] != 'copy')
          Padding(padding: const EdgeInsets.only(top: 4), child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: cs.errorContainer.withAlpha(80), borderRadius: BorderRadius.circular(6)),
            child: Row(children: [
              Icon(Icons.info_outline, size: 13, color: cs.error),
              const SizedBox(width: 4),
              Expanded(child: Text(
                zh ? '当前编码器不支持 ${p['gpu']} 加速，将使用 CPU 处理' : 'Codec not supported by ${p['gpu']}, will use CPU',
                style: TextStyle(fontSize: 11, color: cs.error),
              )),
            ]),
          )),
        const SizedBox(height: 8),
        _dropdown(label: zh ? '码率模式' : 'Rate Mode',
          value: p['rate_mode'] as String? ?? 'keep',
          items: const ['bitrate', 'crf', 'keep'],
          itemLabels: zh ? const ['码率', 'CRF', '保持'] : const ['Bitrate', 'CRF', 'Keep'], cs: cs,
          onChanged: (v) {
            p['rate_mode'] = v;
            if (v == 'bitrate') { p['video_bitrate'] ??= 2000; p.remove('crf'); _bitrateCtrl.text = '${p['video_bitrate']}'; }
            else if (v == 'crf') { p['crf'] ??= 23; p.remove('video_bitrate'); }
            else { p.remove('video_bitrate'); p.remove('crf'); }
            setState(() {}); widget.onChanged();
          }),
        const SizedBox(height: 8),
        if (p['rate_mode'] == 'bitrate')
          Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(
            controller: _bitrateCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: zh ? '码率 (kbps)' : 'Bitrate (kbps)'),
            onChanged: (v) { p['video_bitrate'] = int.tryParse(v); widget.onChanged(); },
          )),
        if (p['rate_mode'] == 'crf')
          Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('CRF: ${p['crf'] ?? 23}', style: TextStyle(fontSize: 13, color: cs.onSurface)),
            AppSlider(value: ((p['crf'] as int? ?? 23)).clamp(0, _crfMaxForCodec(p['video_codec'] as String? ?? 'libx264')).toDouble(), min: 0,
              max: _crfMaxForCodec(p['video_codec'] as String? ?? 'libx264').toDouble(),
              divisions: _crfMaxForCodec(p['video_codec'] as String? ?? 'libx264'),
              label: '${p['crf'] ?? 23}',
              onChanged: (v) => update('crf', v.round())),
          ])),
        if (p['gpu'] == 'CPU') ...[
          _dropdown(label: 'Preset', value: p['preset'] as String? ?? 'medium', items: _presets, cs: cs,
            onChanged: (v) => update('preset', v)),
          const SizedBox(height: 8),
        ],
        _dropdown(label: zh ? '像素格式' : 'Pixel Format', value: p['pix_fmt'] as String? ?? 'auto',
          items: _pixFmts,
          itemLabels: [zh ? '自动' : 'Auto', 'YUV 4:2:0 8bit', 'YUV 4:2:2 8bit', 'YUV 4:4:4 8bit', 'YUV 4:2:0 10bit', 'YUV 4:2:2 10bit', 'NV12', 'P010LE (10bit)', 'RGB 24bit'],
          cs: cs, onChanged: (v) => update('pix_fmt', v)),
        const SizedBox(height: 8),
        _dropdown(label: zh ? '分辨率' : 'Resolution',
          value: p['resolution'] as String? ?? 'original', items: _resolutions,
          itemLabels: zh ? const ['原始', '4K (2160p)', '1080p', '720p', '480p', '360p', '自定义'] : const ['Original', '4K (2160p)', '1080p', '720p', '480p', '360p', 'Custom'],
          cs: cs, onChanged: (v) => update('resolution', v)),
        if (p['resolution'] == 'custom')
          Padding(padding: const EdgeInsets.only(top: 12), child: Row(children: [
            Expanded(child: TextField(controller: _resWCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'W'),
              onChanged: (v) { p['resolution_w'] = int.tryParse(v); widget.onChanged(); })),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text('x', style: TextStyle(color: cs.onSurface))),
            Expanded(child: TextField(controller: _resHCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'H'),
              onChanged: (v) { p['resolution_h'] = int.tryParse(v); widget.onChanged(); })),
          ])),
        const SizedBox(height: 8),
        _dropdown(label: zh ? '帧率' : 'FPS',
          value: p['fps'] as String? ?? 'keep', items: _fpsOptions,
          itemLabels: zh ? const ['保持', '24', '25', '30', '48', '50', '60', '120', '自定义'] : const ['Keep', '24', '25', '30', '48', '50', '60', '120', 'Custom'],
          cs: cs, onChanged: (v) => update('fps', v)),
        if (p['fps'] == 'custom')
          Padding(padding: const EdgeInsets.only(top: 12), child: TextField(
            controller: _fpsCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: zh ? '自定义帧率' : 'Custom FPS'),
            onChanged: (v) { p['fps_value'] = double.tryParse(v); widget.onChanged(); })),

        const SizedBox(height: 8),
        const Divider(),
        const SizedBox(height: 8),
        Text(zh ? '音频' : 'Audio', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.primary)),
        const SizedBox(height: 10),
        _dropdown(label: zh ? '音频编码' : 'Audio Codec', value: p['audio_codec'] as String? ?? 'aac', items: _audioCodecs,
          itemLabels: _audioCodecs.map((c) => _audioCodecLabelsFor(zh)[c] ?? c).toList(),
          cs: cs, onChanged: (v) => update('audio_codec', v)),
        const SizedBox(height: 8),
        // 音频码率：用 audio_bitrate_mode 记录选择（default/keep/preset/custom）。
        // 原实现 custom 分支写 p['audio_bitrate_custom'] ?? 128，128 恰好在预设列表内，
        // 导致自定义输入框永不出现；keep 分支写 -1 会被后端拼成 -b:a -1k。
        Builder(builder: (_) {
          final abMode = p['audio_bitrate_mode'] as String?;
          final abValue = abMode == 'custom'
              ? 'custom'
              : (abMode == 'keep' ? 'keep' : '${p['audio_bitrate'] ?? ''}');
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _dropdown(label: zh ? '音频码率 (kbps)' : 'Audio Bitrate (kbps)',
              value: abValue,
              items: ['', 'keep', ..._audioBitrates.map((b) => '$b'), 'custom'],
              itemLabels: [zh ? '不指定' : 'Default', zh ? '保持原样' : 'Keep Original', ..._audioBitrates.map((b) => '$b kbps'), zh ? '自定义' : 'Custom'],
              cs: cs, onChanged: (v) {
                if (v == 'keep') {
                  update('audio_bitrate_mode', 'keep');
                  update('audio_bitrate', null);
                } else if (v == 'custom') {
                  update('audio_bitrate_mode', 'custom');
                  update('audio_bitrate', null);
                } else {
                  update('audio_bitrate_mode', v.isEmpty ? 'default' : 'preset');
                  update('audio_bitrate', v.isEmpty ? null : int.tryParse(v));
                }
              }),
            if (abValue == 'custom')
              Padding(padding: const EdgeInsets.only(top: 8), child: TextField(
                controller: _audioBitrateCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: zh ? '自定义码率 (kbps)' : 'Custom Bitrate (kbps)'),
                onChanged: (v) { final n = int.tryParse(v); if (n != null && n > 0) { p['audio_bitrate'] = n; widget.onChanged(); } },
              )),
          ]);
        }),
        const SizedBox(height: 8),
        _dropdown(label: zh ? '声道' : 'Channels', value: p['audio_channels'] as String? ?? 'keep', items: _channels,
          itemLabels: zh ? const ['保持', '单声道', '立体声', '5.1 环绕', '7.1 环绕'] : const ['Keep', 'Mono', 'Stereo', '5.1', '7.1'],
          cs: cs, onChanged: (v) => update('audio_channels', v)),
      ]),
    );
  }
}
