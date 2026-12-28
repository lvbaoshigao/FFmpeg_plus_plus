#include "node_registry.h"

#include <cstdio>

namespace ffmpegpp {

NodeTypeId makeTypeId(uint64_t v) {
    NodeTypeId id{};
    for (int i = 15; i >= 0; --i) {
        id[i] = static_cast<uint8_t>(v & 0xFF);
        v >>= 8;
    }
    return id;
}

std::string typeIdToDec(const NodeTypeId& id) {
    std::string decimal = "0";
    for (uint8_t byte : id) {
        unsigned int carry = byte;
        for (auto it = decimal.rbegin(); it != decimal.rend(); ++it) {
            const unsigned int value = static_cast<unsigned int>(*it - '0') * 256 + carry;
            *it = static_cast<char>('0' + value % 10);
            carry = value / 10;
        }
        while (carry != 0) {
            decimal.insert(decimal.begin(), static_cast<char>('0' + carry % 10));
            carry /= 10;
        }
    }
    return decimal;
}

namespace {

// 通用媒体处理节点的参数键（所有节点都允许 node_name 显示别名）
#define COMMON_KEYS "node_name"

// 注意：同一个键名**可以**登记在多个节点类型名下，这不是笔误。
// 不同节点的同名参数语义各自独立（如 output_format 在 imageConvert 是出图格式、
// 在 imageToVideo 是视频容器格式、在 audioConvert 是音频容器格式），而张冠李戴
// 检查按「该键是否登记在本节点名下」判定（classifyParamKey），因此**每个节点
// 实际会写入的参数键都必须登记**，漏登记会被判成 PKC_MISMATCH 而拒绝写盘。
// 新增节点参数的流程：先在 GUI 侧（step_editors / quick_config_pipeline）落键，
// 再回到这里补登记，否则该节点的配置无法导出为 FPPX v2。

// ── 媒体处理节点（数据流）──────────────────────────────────────
const NodeTypeSpec kTypes[] = {
    // ID 按整数顺序分配；avProcess=0x1（历史约定），其余按 GUI 枚举序
    {makeTypeId(0x1), "avProcess", nullptr, "音视频处理",
     MK_VIDEO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "video_codec", "audio_codec", "preset", "gpu", "resolution",
      "resolution_w", "resolution_h", "rate_mode", "crf", "video_bitrate",
      "vf_filters", "af_filters", "overwrite", "sample_rate",
      "pix_fmt", "fps", "fps_value", "audio_bitrate", "audio_bitrate_mode",
      "audio_channels"}},
    {makeTypeId(0x2), "subtitle", nullptr, "字幕烧录",
     MK_VIDEO, MK_VIDEO, false, 0, {COMMON_KEYS, "source"}},
    {makeTypeId(0x3), "clip", nullptr, "片段截取",
     MK_VIDEO, MK_VIDEO, false, 0, {COMMON_KEYS, "start_time", "end_time"}},
    {makeTypeId(0x4), "frame", nullptr, "帧提取",
     MK_VIDEO, MK_IMAGE, false, 0,
     {COMMON_KEYS, "extract_mode", "time", "range_start", "range_end", "fps_rate",
      "output_format" /* 提取帧的图片格式 png/jpg/bmp，与 imageConvert 同名不同义 */}},
    {makeTypeId(0x5), "speed", nullptr, "变速",
     MK_VIDEO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "speed", "custom_speed", "custom_speed_value"}},
    {makeTypeId(0x6), "imageConvert", nullptr, "图片转换",
     MK_IMAGE, MK_IMAGE, false, 0, {COMMON_KEYS, "output_format"}},
    {makeTypeId(0x7), "audioConvert", nullptr, "音频转换",
     MK_AUDIO, MK_AUDIO, false, 0, {COMMON_KEYS, "audio_codec", "output_format"}},
    {makeTypeId(0x8), "audioQuality", nullptr, "音质调整",
     MK_AUDIO, MK_AUDIO, false, 0, {COMMON_KEYS, "audio_bitrate", "sample_rate"}},
    {makeTypeId(0x9), "audioSpeed", nullptr, "调整速度",
     MK_AUDIO, MK_AUDIO, false, 0, {COMMON_KEYS, "atempo"}},
    {makeTypeId(0xA), "audioVolume", nullptr, "调整音量",
     MK_AUDIO, MK_AUDIO, false, 0, {COMMON_KEYS, "volume_db"}},
    {makeTypeId(0xB), "audioCompressor", nullptr, "压缩动态范围",
     MK_AUDIO, MK_AUDIO, false, 0, {COMMON_KEYS, "threshold", "ratio"}},
    {makeTypeId(0xC), "audioMetadata", nullptr, "元信息编辑",
     MK_AUDIO, MK_AUDIO, false, 0,
     {COMMON_KEYS, "cover_path", "lyrics_path", "remove_cover", "remove_lyrics"}},
    {makeTypeId(0xD), "extractAudio", nullptr, "提取音频",
     MK_VIDEO, MK_AUDIO, false, 0,
     {COMMON_KEYS, "extract_mode", "start_time", "end_time", "audio_codec",
      "output_format"}},
    {makeTypeId(0xE), "concatMedia", nullptr, "合并媒体",
     MK_VIDEO | MK_AUDIO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "mode", "order_mode", "manual_order"}},
    {makeTypeId(0xF), "imageToVideo", nullptr, "图片合成视频",
     MK_IMAGE, MK_VIDEO, false, 0,
     {COMMON_KEYS, "framerate", "output_format", "video_codec", "order_mode",
      "manual_order"}},
    {makeTypeId(0x10), "imageCrop", nullptr, "图片裁剪",
     MK_IMAGE, MK_IMAGE, false, 0,
     {COMMON_KEYS, "crop_w", "crop_h", "crop_x", "crop_y"}},
    {makeTypeId(0x11), "imageRotate", nullptr, "图片旋转",
     MK_IMAGE, MK_IMAGE, false, 0, {COMMON_KEYS, "angle", "rotate_mode", "random_min", "random_max"}},
    {makeTypeId(0x12), "imageScale", nullptr, "图片缩放",
     MK_IMAGE, MK_IMAGE, false, 0,
     {COMMON_KEYS, "scale_factor", "scale_mode", "target_w", "target_h", "fit", "random_min", "random_max"}},
    {makeTypeId(0x13), "imageBrightness", nullptr, "图片亮度",
     MK_IMAGE, MK_IMAGE, false, 0, {COMMON_KEYS, "brightness", "brightness_mode", "range_min", "range_max"}},
    {makeTypeId(0x14), "imageNoise", nullptr, "图片噪声",
     MK_IMAGE, MK_IMAGE, false, 0, {COMMON_KEYS, "noise_strength", "noise_mode", "noise_type", "random_min", "random_max"}},
    {makeTypeId(0x15), "imageSharpen", nullptr, "图片锐化",
     MK_IMAGE, MK_IMAGE, false, 0, {COMMON_KEYS, "sharpen_strength", "sharpen_mode", "random_min", "random_max"}},
    {makeTypeId(0x16), "imageDenoise", nullptr, "图片降噪",
     MK_IMAGE, MK_IMAGE, false, 0,
     {COMMON_KEYS, "denoise_method", "denoise_mode", "denoise_strength", "random_min", "random_max"}},
    {makeTypeId(0x17), "imageChannelExtract", nullptr, "通道提取",
     MK_IMAGE, MK_IMAGE, false, 0, {COMMON_KEYS, "channel", "extract_method"}},
    {makeTypeId(0x18), "videoCrop", nullptr, "视频裁剪",
     MK_VIDEO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "crop_w", "crop_h", "crop_x", "crop_y"}},

    // ── 扩展节点（v5.4 新增；ID 自 0x19 顺延，勿插队以免破坏既有文件往返）──
    {makeTypeId(0x19), "videoFilter", nullptr, "视频滤镜",
     MK_VIDEO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "presets", "eq_brightness", "eq_contrast", "eq_saturation",
      "eq_gamma", "hue_degrees", "vignette_angle", "denoise_strength",
      "unsharp_amount"}},
    {makeTypeId(0x1A), "videoGeometry", nullptr, "画面变换",
     MK_VIDEO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "scale_mode", "scale_width", "scale_height", "scale_percent",
      "flip", "rotate"}},
    {makeTypeId(0x1B), "videoOverlay", nullptr, "画面叠加",
     MK_VIDEO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "overlay_path", "position", "opacity", "margin",
      "overlay_scale"}},
    {makeTypeId(0x1C), "audioFade", nullptr, "音频淡入淡出",
     MK_AUDIO, MK_AUDIO, false, 0,
     {COMMON_KEYS, "fade_in", "fade_out", "fade_out_start", "curve"}},
    {makeTypeId(0x1D), "imageAdjust", nullptr, "图片调整",
     MK_IMAGE, MK_IMAGE, false, 0,
     {COMMON_KEYS, "saturation", "gamma", "contrast"}},

    // ── 通用节点（ID 自 0x1E 顺延，勿插队以免破坏既有文件往返）──
    // 语义跨 音/视频/图片，实际媒体类型由 params["media_type"]（video/image/audio）
    // 决定；paramKeys = 各媒体类型下所用编辑器键的并集（与 GUI models.dart 的
    // genericParamKeys 保持一致，GUI 切换媒体类型时会清掉不适用键）。
    {makeTypeId(0x1E), "mediaConvert", nullptr, "格式转换",
     MK_VIDEO | MK_IMAGE | MK_AUDIO, MK_VIDEO | MK_IMAGE | MK_AUDIO /*实际由 media_type 决定*/, false, 0,
     {COMMON_KEYS, "media_type",
      "video_codec", "audio_codec", "preset", "gpu", "resolution",
      "resolution_w", "resolution_h", "rate_mode", "crf", "video_bitrate",
      "vf_filters", "af_filters", "overwrite", "sample_rate",
      "pix_fmt", "fps", "fps_value", "audio_bitrate", "audio_bitrate_mode",
      "audio_channels", "output_format", "quality"}},
    {makeTypeId(0x1F), "mediaScale", nullptr, "缩放",
     MK_VIDEO | MK_IMAGE, MK_VIDEO | MK_IMAGE /*实际由 media_type 决定*/, false, 0,
     {COMMON_KEYS, "media_type", "scale_mode", "scale_width", "scale_height",
      "scale_percent", "flip", "rotate", "scale_factor", "random_min", "random_max",
      "target_w", "target_h", "fit"}},
    {makeTypeId(0x20), "mediaCrop", nullptr, "裁剪",
     MK_VIDEO | MK_IMAGE, MK_VIDEO | MK_IMAGE /*实际由 media_type 决定*/, false, 0,
     {COMMON_KEYS, "media_type", "crop_w", "crop_h", "crop_x", "crop_y"}},
    {makeTypeId(0x21), "mediaRotate", nullptr, "旋转翻转",
     MK_VIDEO | MK_IMAGE, MK_VIDEO | MK_IMAGE /*实际由 media_type 决定*/, false, 0,
     {COMMON_KEYS, "media_type", "rotate_mode", "angle", "random_min", "random_max",
      "scale_mode", "scale_width", "scale_height", "scale_percent", "flip", "rotate"}},
    {makeTypeId(0x22), "mediaColor", nullptr, "色彩调整",
     MK_VIDEO | MK_IMAGE, MK_VIDEO | MK_IMAGE /*实际由 media_type 决定*/, false, 0,
     {COMMON_KEYS, "media_type", "saturation", "gamma", "contrast", "presets",
      "eq_brightness", "eq_contrast", "eq_saturation", "eq_gamma", "hue_degrees",
      "vignette_angle", "denoise_strength", "unsharp_amount"}},
    {makeTypeId(0x23), "mediaSharpen", nullptr, "锐化降噪",
     MK_VIDEO | MK_IMAGE, MK_VIDEO | MK_IMAGE /*实际由 media_type 决定*/, false, 0,
     {COMMON_KEYS, "media_type", "sharpen_mode", "sharpen_strength", "random_min",
      "random_max", "presets", "eq_brightness", "eq_contrast", "eq_saturation",
      "eq_gamma", "hue_degrees", "vignette_angle", "denoise_strength", "unsharp_amount"}},
    {makeTypeId(0x24), "mediaOverlay", nullptr, "叠加",
     MK_VIDEO, MK_VIDEO, false, 0,
     {COMMON_KEYS, "media_type", "overlay_path", "position", "opacity", "margin",
      "overlay_scale"}},

    // ── 媒体功能节点（ID 自 0x25 顺延，勿插队以免破坏既有文件往返）──
    {makeTypeId(0x25), "imageCompress", nullptr, "图片压缩",
     MK_IMAGE, MK_IMAGE, false, 0,
     {COMMON_KEYS, "output_format", "quality"}},
    {makeTypeId(0x26), "audioNormalize", nullptr, "响度标准化",
     MK_AUDIO, MK_AUDIO, false, 0,
     {COMMON_KEYS, "target_i", "target_tp", "target_lra"}},
    {makeTypeId(0x27), "audioNoiseGate", nullptr, "音频噪声门",
     MK_AUDIO, MK_AUDIO, false, 0,
     {COMMON_KEYS, "threshold_db", "ratio", "attack", "release"}},
    {makeTypeId(0x28), "videoFrameRate", nullptr, "帧率转换",
     MK_VIDEO, MK_VIDEO, false, 0, {COMMON_KEYS, "fps"}},

    // ── 媒体功能节点（第二轮，ID 自 0x29 顺延）──
    {makeTypeId(0x29), "metadataStrip", nullptr, "元数据删除",
     MK_VIDEO | MK_IMAGE | MK_AUDIO, MK_VIDEO | MK_IMAGE | MK_AUDIO /*实际由 media_type 决定*/,
     false, 0, {COMMON_KEYS, "media_type", "keep_chapters", "remove_cover"}},
    {makeTypeId(0x2A), "audioDenoise", nullptr, "音频降噪",
     MK_AUDIO, MK_AUDIO, false, 0,
     {COMMON_KEYS, "noise_reduction", "noise_floor"}},
    {makeTypeId(0x2B), "audioSilenceTrim", nullptr, "静音裁剪",
     MK_AUDIO, MK_AUDIO, false, 0,
     {COMMON_KEYS, "mode", "threshold_db", "min_duration"}},
    {makeTypeId(0x2C), "videoDeinterlace", nullptr, "视频去隔行",
     MK_VIDEO, MK_VIDEO, false, 0, {COMMON_KEYS, "mode", "parity"}},

    // ── 音频可视化、倒放、均衡器与视频淡变（ID 自 0x2D 顺延）──
    {makeTypeId(0x2D), "audioSpectrum", nullptr, "音频频谱图",
     MK_AUDIO, MK_IMAGE, false, 0, {COMMON_KEYS, "width", "height", "output_format"}},
    {makeTypeId(0x2E), "audioWaveform", nullptr, "音频波形图",
     MK_AUDIO, MK_IMAGE, false, 0, {COMMON_KEYS, "width", "height", "output_format"}},
    {makeTypeId(0x2F), "audioReverse", nullptr, "音频倒放",
     MK_AUDIO, MK_AUDIO, false, 0, {COMMON_KEYS}},
    {makeTypeId(0x30), "videoReverse", nullptr, "视频倒放",
     MK_VIDEO, MK_VIDEO, false, 0, {COMMON_KEYS}},
    {makeTypeId(0x31), "audioEqualizer", nullptr, "音频均衡器",
     MK_AUDIO, MK_AUDIO, false, 0, {COMMON_KEYS, "bass_db", "mid_db", "treble_db"}},
    {makeTypeId(0x32), "videoFade", nullptr, "视频淡入淡出",
     MK_VIDEO, MK_VIDEO, false, 0, {COMMON_KEYS, "fade_in", "fade_out", "fade_out_start"}},
    // Stable carrier; plugin identities and private values stay in JSON.
    {makeTypeId(0x33), "plugin", nullptr, "插件节点",
     MK_VIDEO | MK_IMAGE | MK_AUDIO, MK_VIDEO | MK_IMAGE | MK_AUDIO,
     false, 0, {COMMON_KEYS, "_plugin", "values"}},
    {makeTypeId(0x34), "mediaCompress", nullptr, "体积压缩",
     MK_VIDEO | MK_IMAGE | MK_AUDIO, MK_VIDEO | MK_IMAGE | MK_AUDIO,
     false, 0, {COMMON_KEYS, "media_type", "level"}},
};

// ── 结构性节点（源/输出）──────────────────────────────────────
const NodeTypeSpec kStart{
    makeTypeId(0xF0), "start", nullptr, "源文件",
    MK_NONE, MK_VIDEO | MK_IMAGE | MK_AUDIO /*实际由 file_media_type 决定*/,
    false, 0, {COMMON_KEYS, "file_media_type", "filepath", "filename"}};

const NodeTypeSpec kOutput{
    makeTypeId(0xF1), "output", nullptr, "输出",
    MK_VIDEO | MK_IMAGE | MK_AUDIO, MK_NONE, false, 0, {COMMON_KEYS, "filename"}};

// ── 逻辑门（控制流节点；GUI 中 type 恒为 "start" + gate 字段）──
const NodeTypeSpec kGates[] = {
    {makeTypeId(0x101), "start", "and", "与门", MK_NONE, MK_NONE, true, 2, {COMMON_KEYS}},
    {makeTypeId(0x102), "start", "or", "或门", MK_NONE, MK_NONE, true, 2, {COMMON_KEYS}},
    {makeTypeId(0x103), "start", "not", "非门", MK_NONE, MK_NONE, true, 1, {COMMON_KEYS}},
    {makeTypeId(0x104), "start", "nand", "与非门", MK_NONE, MK_NONE, true, 2, {COMMON_KEYS}},
    {makeTypeId(0x105), "start", "nor", "或非门", MK_NONE, MK_NONE, true, 2, {COMMON_KEYS}},
    {makeTypeId(0x106), "start", "xor", "异或门", MK_NONE, MK_NONE, true, 2, {COMMON_KEYS}},
    {makeTypeId(0x107), "start", "xnor", "同或门", MK_NONE, MK_NONE, true, 2, {COMMON_KEYS}},
    {makeTypeId(0x108), "start", "const1", "恒 1", MK_NONE, MK_NONE, true, 0, {COMMON_KEYS}},
    {makeTypeId(0x109), "start", "const0", "恒 0", MK_NONE, MK_NONE, true, 0, {COMMON_KEYS}},
    {makeTypeId(0x10A), "start", "timeTrigger", "时间触发器", MK_NONE, MK_NONE, true, 0,
     {COMMON_KEYS, "date", "start_time", "end_time"}},
};

// ── 快速模式参数项 key 白名单（对应 GUI quick_config.dart 的 item key）──
const std::set<std::string> kQuickKeys = {
    // 视频
    "bitrate", "compress", "crop", "rotate", "subtitle", "watermark",
    // 图片
    "resize", "convert_format", "filters",
    // 音频
    "sample_rate", "channels", "normalize",
};

} // namespace

const NodeTypeSpec* findTypeByName(const std::string& name) {
    for (const auto& t : kTypes)
        if (name == t.name) return &t;
    if (name == kStart.name) return &kStart;
    if (name == kOutput.name) return &kOutput;
    return nullptr;
}

const NodeTypeSpec* findGateByName(const std::string& gateName) {
    for (const auto& g : kGates)
        if (gateName == g.gateName) return &g;
    return nullptr;
}

const NodeTypeSpec* findTypeById(const NodeTypeId& id) {
    for (const auto& t : kTypes)
        if (id == t.id) return &t;
    if (id == kStart.id) return &kStart;
    if (id == kOutput.id) return &kOutput;
    return nullptr;
}

const NodeTypeSpec* findGateById(const NodeTypeId& id) {
    for (const auto& g : kGates)
        if (id == g.id) return &g;
    return nullptr;
}

ParamKeyClass classifyParamKey(const std::string& key, const NodeTypeSpec* spec,
                               const char* gateName) {
    if (spec && spec->paramKeys.count(key)) return PKC_OK;
    // 门节点的键属于门自身，不算张冠李戴
    if (gateName) {
        const NodeTypeSpec* g = findGateByName(gateName);
        if (g && g->paramKeys.count(key)) return PKC_OK;
    }
    // 登记在其他节点名下 → 张冠李戴；完全未登记 → 新键（向前兼容）
    for (const auto& t : kTypes)
        if (t.paramKeys.count(key)) return PKC_MISMATCH;
    if (kStart.paramKeys.count(key) || kOutput.paramKeys.count(key)) return PKC_MISMATCH;
    for (const auto& g : kGates)
        if (g.paramKeys.count(key)) return PKC_MISMATCH;
    return PKC_UNLISTED;
}

bool isKnownQuickKey(const std::string& key) { return kQuickKeys.count(key) > 0; }

} // namespace ffmpegpp
