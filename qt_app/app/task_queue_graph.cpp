#include <QCoreApplication>
#include "task_queue.h"
#include "extension_settings.h"
#include "general_settings.h"
#include "plugins/manifest_validation.h"
#include <QJsonDocument>
#include <QSettings>
#include "task_queue_worker.h"
#include "editor_workspace.h"
#include "logic.hpp"
#include "persistence.h"
#include "node_form_schema.h"
#include <QDir>
#include <QFileInfo>
#include <QRegularExpression>
#include <algorithm>
#include <cmath>
#include <functional>
#include <limits>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <utility>
#include <vector>

namespace ffmpegpp::app {
namespace {
using Json = model::Json;
using Type = model::PipelineStepType;
using Node = model::PipelineNode;
QString str(const Json& p, const char* k, const QString& fallback = {}) {
    const auto i = p.find(k);
    if (i == p.end() || i->is_null()) return fallback;
    if (i->is_string()) return QString::fromStdString(i->get<std::string>());
    if (i->is_number()) return QString::fromStdString(i->dump());
    throw std::runtime_error(std::string(k) + QCoreApplication::translate("FppUi", " 必须为字符串或数字").toStdString());
}
double num(const Json& p, const char* k, double fallback, double low = -1e9, double high = 1e9) {
    const auto i = p.find(k);
    if (i == p.end() || i->is_null()) return fallback;
    bool valid = true;
    const double n = i->is_number() ? i->get<double>() : str(p, k).toDouble(&valid);
    if (!valid || !std::isfinite(n) || n < low || n > high)
        throw std::runtime_error(std::string(k) + QCoreApplication::translate("FppUi", " 超出有效范围").toStdString());
    return n;
}
QString f(double n) { return QString::number(n, 'g', 12); }
bool flag(const Json& p, const char* k, bool fallback = false) {
    const auto i = p.find(k);
    if (i == p.end()) return fallback;
    if (!i->is_boolean()) throw std::runtime_error(std::string(k) + QCoreApplication::translate("FppUi", " 必须为布尔值").toStdString());
    return i->get<bool>();
}
bool invalidPath(const QString& p) { return p.contains(QChar::Null) || p.contains('\n') || p.contains('\r'); }
QString extension(const QString& p) { return QFileInfo(p).suffix().toLower(); }
QString validExtension(const QString& ext) {
    if (!QRegularExpression(QStringLiteral("\\A[a-zA-Z0-9]{1,16}\\z")).match(ext).hasMatch())
        throw std::runtime_error(QCoreApplication::translate("FppUi", "输出格式无效").toStdString());
    return ext;
}
std::string audioCodec(const QString& ext) {
    static const std::map<QString, std::string> codecs {{"mp3","libmp3lame"},{"ogg","libvorbis"},{"flac","flac"},
        {"wav","pcm_s16le"},{"aac","aac"},{"m4a","aac"},{"opus","libopus"},{"ac3","ac3"},{"wma","wmav2"}};
    const auto i = codecs.find(ext); return i == codecs.end() ? "aac" : i->second;
}
Json videoOptions(const QString& output) {
    if (extension(output) == "webm") return {{"video_codec","libvpx-vp9"},{"audio_codec","libopus"},{"gpu","CPU"},{"overwrite",true}};
    return {{"video_codec","h264"},{"audio_codec","aac"},{"gpu","CPU"},{"preset","medium"},{"overwrite",true}};
}
bool supplied(const Json& p, const char* key) {
    const auto i=p.find(key);
    return i!=p.end() && !i->is_null() && (!i->is_string() || !QString::fromStdString(i->get<std::string>()).trimmed().isEmpty());
}
Json filters(const Json& p, const char* key) {
    const auto i=p.find(key); Json result=Json::array();
    if (i==p.end() || i->is_null()) return result;
    const auto add=[&](const Json& filter) {
        if (!filter.is_string()) throw std::runtime_error(std::string(key)+QCoreApplication::translate("FppUi", " 必须为文本或文本数组").toStdString());
        const auto text=QString::fromStdString(filter.get<std::string>()).trimmed();
        if (invalidPath(text)) throw std::runtime_error(std::string(key)+QCoreApplication::translate("FppUi", " 不能包含换行或空字符").toStdString());
        if (!text.isEmpty()) result.push_back(text.toStdString());
    };
    if (i->is_array()) for (const auto& item : *i) add(item);
    else add(*i);
    return result;
}
Json avOptions(const Json& p) {
    Json o {{"video_codec",str(p,"video_codec","h264").toStdString()},{"audio_codec",str(p,"audio_codec","aac").toStdString()},
            {"gpu",str(p,"gpu","CPU").toStdString()},{"preset",str(p,"preset","medium").toStdString()},{"overwrite",true}};
    if (p.contains("overwrite") && !flag(p,"overwrite",true)) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务输出使用唯一文件名；不支持覆盖模式").toStdString());
    const auto rate = str(p,"rate_mode","keep");
    if (rate == "crf") o["crf"] = num(p,"crf",23,0,63);
    else if (rate == "bitrate") o["video_bitrate"] = num(p,"video_bitrate",4000,1);
    else if (rate != "keep") throw std::runtime_error(QCoreApplication::translate("FppUi", "rate_mode 不支持").toStdString());
    const auto res = str(p,"resolution","original");
    static const std::map<QString,Json> sizes {{"2160p",{3840,2160}},{"1080p",{1920,1080}},
        {"720p",{1280,720}},{"480p",{854,480}},{"360p",{640,360}}};
    if (res == "custom") o["resolution"] = {num(p,"resolution_w",0,1,16384),num(p,"resolution_h",0,1,16384)};
    else if (sizes.contains(res)) o["resolution"] = sizes.at(res);
    else if (res != "original") throw std::runtime_error(QCoreApplication::translate("FppUi", "resolution 不支持").toStdString());
    const auto fps = str(p,"fps","keep");
    if (fps != "keep") { bool ok = true; const auto n = fps == "custom" ? num(p,"fps_value",30,0.01,1000) : fps.toDouble(&ok);
        if (!ok || n <= 0 || n > 1000) throw std::runtime_error(QCoreApplication::translate("FppUi", "fps 无效").toStdString());
        o["framerate"] = n; }
    const auto audioRateMode = str(p,"audio_bitrate_mode",supplied(p,"audio_bitrate") ? "custom" : "keep");
    if (audioRateMode == "custom") o["audio_bitrate"] = num(p,"audio_bitrate",192,1,10000);
    else if (audioRateMode != "keep") throw std::runtime_error(QCoreApplication::translate("FppUi", "audio_bitrate_mode 不支持").toStdString());
    const auto sample = str(p,"sample_rate","keep").trimmed();
    if (!sample.isEmpty() && sample != "keep") o["sample_rate"] = num(p,"sample_rate",44100,1,768000);
    const auto channels = str(p,"audio_channels","keep");
    if (channels != "keep") o["audio_channels"] = num(p,"audio_channels",2,1,64);
    const auto pix = str(p,"pix_fmt","auto"); if (pix != "auto" && !pix.isEmpty()) o["pix_fmt"] = pix.toStdString();
    for (const auto* key : {"vf_filters","af_filters"}) { auto values=filters(p,key); if (!values.empty()) o[key]=std::move(values); }
    return o;
}
QString tempo(double speed) {
    QStringList parts;
    while (speed > 2) { parts << "atempo=2"; speed /= 2; }
    while (speed < .5) { parts << "atempo=0.5"; speed *= 2; }
    parts << "atempo=" + f(speed); return parts.join(',');
}
Type effectiveType(const Node& n) {
    if (!n.isGenericMedia()) return n.type;
    const auto media = n.mediaKind();
    if (!media) throw std::runtime_error(QCoreApplication::translate("FppUi", "通用媒体节点未选择媒体类型").toStdString());
    switch (n.type) {
    case Type::mediaConvert: return *media == model::MediaType::video ? Type::avProcess : *media == model::MediaType::audio ? Type::audioConvert : Type::imageConvert;
    case Type::mediaCrop: return *media == model::MediaType::image ? Type::imageCrop : Type::videoCrop;
    case Type::mediaScale: return *media == model::MediaType::video ? Type::videoGeometry : Type::imageScale;
    case Type::mediaRotate: return *media == model::MediaType::video ? Type::videoGeometry : Type::imageRotate;
    case Type::mediaColor: return *media == model::MediaType::video ? Type::videoFilter : Type::imageAdjust;
    case Type::mediaSharpen: return *media == model::MediaType::video ? Type::videoFilter : Type::imageSharpen;
    case Type::mediaOverlay: return *media == model::MediaType::image ? Type::unknown : Type::videoOverlay;
    default: break;
    }
    return n.type;
}
QString cropFilter(const Json& p) {
    return QStringLiteral("crop=%1:%2:%3:%4").arg(f(num(p,"crop_w",0,1,16384)),f(num(p,"crop_h",0,1,16384)),
        f(num(p,"crop_x",0,0)),f(num(p,"crop_y",0,0)));
}
QString geometryFilter(const Json& p) {
    QStringList filters;
    const auto mode = str(p,"scale_mode","none");
    if (mode == "width") filters << "scale=" + f(num(p,"scale_width",1280,16,7680)) + ":-2";
    else if (mode == "height") filters << "scale=-2:" + f(num(p,"scale_height",720,16,4320));
    else if (mode == "percent") filters << "scale=trunc(iw*" + f(num(p,"scale_percent",100,1,400)/100) + "/2)*2:-2";
    else if (mode != "none") throw std::runtime_error(QCoreApplication::translate("FppUi", "画面缩放模式不支持").toStdString());
    const auto flip = str(p,"flip","none");
    if (flip == "hflip" || flip == "both") filters << "hflip";
    if (flip == "vflip" || flip == "both") filters << "vflip";
    if (flip != "none" && flip != "hflip" && flip != "vflip" && flip != "both") throw std::runtime_error(QCoreApplication::translate("FppUi", "翻转模式不支持").toStdString());
    const auto rotate = str(p,"rotate","none");
    if (rotate == "90") filters << "transpose=1";
    else if (rotate == "180") filters << "transpose=1" << "transpose=1";
    else if (rotate == "270") filters << "transpose=2";
    else if (rotate != "none") throw std::runtime_error(QCoreApplication::translate("FppUi", "旋转模式不支持").toStdString());
    return filters.isEmpty() ? "null" : filters.join(',');
}
QString colorFilter(const Json& p, bool legacy = false) {
    const auto presets = p.value("presets",Json::array());
    if (!presets.is_array()) throw std::runtime_error(QCoreApplication::translate("FppUi", "presets 必须为数组").toStdString());
    // The document stores a selection, not a sequence of filters. Apply each
    // preset once in the same order as the mobile and Flutter executors.
    std::set<std::string> enabled;
    for (const auto& item : presets) {
        if (!item.is_string()) throw std::runtime_error(QCoreApplication::translate("FppUi", "滤镜预设无效").toStdString());
        enabled.insert(item.get<std::string>());
    }
    QStringList filters;
    std::map<std::string, QString> previous;
    const auto emitFilter = [&](const char* preset, const QString& filter) {
        if (legacy) previous.emplace(preset, filter);
        else filters << filter;
    };
    const auto adjustment = [&](const char* preset, const char* key, double fallback, double low, double high,
                                double neutral, int precision, const QString& prefix) {
        if (!enabled.erase(preset)) return;
        const auto value = num(p, key, fallback, low, high);
        if (legacy || value != neutral)
            emitFilter(preset, prefix + (legacy ? f(value) : QString::number(value, 'f', precision)));
    };
    adjustment("brightness", "eq_brightness", 0, -1, 1, 0, 3, "eq=brightness=");
    adjustment("contrast", "eq_contrast", 1, 0, legacy ? 3 : 4, 1, 3, "eq=contrast=");
    adjustment("saturation", "eq_saturation", 1, 0, 3, 1, 3, "eq=saturation=");
    adjustment("gamma", "eq_gamma", 1, .1, 10, 1, 3, "eq=gamma=");
    adjustment("hue", "hue_degrees", 0, -180, 180, 0, 1, "hue=h=");
    adjustment("vignette", "vignette_angle", .62831853, 0, 3.14159265, 0, 4, "vignette=angle=");
    if (enabled.erase("denoise")) {
        const auto amount = num(p, "denoise_strength", 6, 0, 30);
        const auto strength = legacy ? f(amount) : QString::number(amount, 'f', 2);
        emitFilter("denoise", "hqdn3d=luma_spatial=" + strength + ":chroma_spatial=" + strength);
    }
    adjustment("sharpen", "unsharp_amount", 1, 0, 5, 0, 3, "unsharp=luma_msize_x=5:luma_msize_y=5:luma_amount=");
    if (enabled.erase("grayscale")) emitFilter("grayscale", "hue=s=0");
    if (!enabled.empty()) throw std::runtime_error(QCoreApplication::translate("FppUi", "未知视频滤镜预设: ").toStdString() + *enabled.begin());
    if (legacy) {
        // Older pending tasks kept duplicate entries, neutral values and the
        // original selection order. Only reconstruct them when loading history.
        for (const auto& item : presets) filters << previous.at(item.get_ref<const std::string&>());
    }
    return filters.isEmpty() ? "null" : filters.join(',');
}
QString overlayFilter(const Json& p) {
    const auto margin = QString::number(qRound(num(p,"margin",16,0,500)));
    const auto position = str(p,"position","bottom-right");
    const QString x = position.endsWith("left") ? margin : "W-w-" + margin;
    const QString y = position.startsWith("top") ? margin : "H-h-" + margin;
    const auto offset = position == "center" ? QStringLiteral("(W-w)/2:(H-h)/2") : x + ':' + y;
    const auto scale = QString::number(num(p,"overlay_scale",100,1,100) / 100., 'f', 4);
    const auto opacity = num(p,"opacity",1,0,1);
    QString filter = "[1:v]scale=iw*" + scale + ":-2";
    if (opacity < 1) filter += ",format=rgba,colorchannelmixer=aa=" + QString::number(opacity, 'f', 3);
    return filter + "[ovr];[0:v][ovr]overlay=" + offset + "[v]";
}
QString outputExtension(const Node& n, const QString& inputExt, bool legacyImages) {
    const auto type = effectiveType(n); const auto& p = n.params;
    switch (type) {
    case Type::imageConvert: return str(p,"output_format","png");
    case Type::imageCompress: {
        const auto fmt = str(p,"output_format","keep");
        if (fmt != "keep") return fmt;
        if (legacyImages || inputExt == "jpg" || inputExt == "jpeg" || inputExt == "webp" || inputExt == "png") return inputExt;
        return "jpg";
    }
    case Type::audioConvert: case Type::extractAudio: return str(p,"output_format","m4a");
    case Type::frame: return str(p,"output_format","png");
    case Type::imageToVideo: case Type::audioSpectrum: case Type::audioWaveform: return str(p,"output_format","mp4");
    default: return inputExt;
    }
}
TaskStep makeStep(const Node& n, const QString& input, const QString& output, bool legacyImages) {
    const auto type = effectiveType(n); const auto& p = n.params;
    TaskStep s {"transcode",{{"input",input.toStdString()},{"output",output.toStdString()}},QString::fromStdString(n.id)};
    Json o = videoOptions(output); QStringList vf, af;
    bool audio = false;
    switch (type) {
    case Type::avProcess: o = avOptions(p); break;
    case Type::subtitle: {
        s.action = "subtitle";
        Json sub {{"source",str(p,"source","external").toStdString()},{"subtitle_index",num(p,"subtitle_index",0,0)},
            {"style",{{"font_name",str(p,"font_name","Arial").toStdString()},{"font_size",num(p,"font_size",24,1,1000)},
            {"font_color",str(p,"font_color","#FFFFFF").toStdString()},{"outline_width",num(p,"outline_width",2,0,50)},
            {"outline_color",str(p,"outline_color","#000000").toStdString()}}}};
        if (p.contains("subtitle_file")) sub["subtitle_file"] = str(p,"subtitle_file").toStdString();
        s.params["subtitle_options"] = sub; s.params["video_options"] = o; return s;
    }
    case Type::clip:
        o = {{"video_codec","copy"},{"audio_codec","copy"},{"overwrite",true}};
        o["start_time"] = num(p,"start_time",0,0);
        if (p.contains("end_time") && !p["end_time"].is_null()) { const auto end = num(p,"end_time",0,0);
            if (end <= o["start_time"].get<double>()) throw std::runtime_error("结束时间必须大于开始时间");
            o["end_time"] = end; }
        break;
    case Type::speed: { const double speed = flag(p,"custom_speed") ? num(p,"custom_speed_value",10,.01,100) : num(p,"speed",1,.01,100);
        vf << "setpts=PTS/"+f(speed); af << tempo(speed); break; }
    case Type::audioConvert: case Type::extractAudio:
        audio = true; o["audio_codec"] = str(p,"audio_codec",type == Type::extractAudio ? "copy" : "aac").toStdString();
        if (p.contains("audio_bitrate")) o["audio_bitrate"] = num(p,"audio_bitrate",192,1);
        if (str(p,"sample_rate","keep") != "keep") o["sample_rate"] = num(p,"sample_rate",44100,1,768000);
        if (type == Type::extractAudio) {
            const auto mode = str(p,"extract_mode","full");
            if (mode == "clip") {
                const auto start = num(p,"start_time",0,0);
                if (!p.contains("end_time")) throw std::runtime_error(QCoreApplication::translate("FppUi", "提取范围需要结束时间").toStdString());
                const auto end = num(p,"end_time",0,0);
                if (end <= start) throw std::runtime_error("结束时间必须大于开始时间");
                o["start_time"] = start; o["end_time"] = end;
            } else if (mode != "full") throw std::runtime_error(QCoreApplication::translate("FppUi", "音频提取范围不支持").toStdString());
        }
        break;
    case Type::audioQuality:
        audio = true; o["audio_codec"] = "copy";
        if (str(p,"bitrate_mode",supplied(p,"audio_bitrate") ? "custom" : "keep") == "custom") {
            o["audio_codec"] = audioCodec(extension(output)); o["audio_bitrate"] = num(p,"audio_bitrate",192,1); }
        if (str(p,"sample_rate","keep") != "keep") { o["audio_codec"] = audioCodec(extension(output)); o["sample_rate"] = num(p,"sample_rate",44100,1,768000); } break;
    case Type::audioSpeed: audio = true; af << tempo(num(p,"atempo",1,.01,100)); break;
    case Type::audioVolume: audio = true; af << "volume="+f(num(p,"volume_db",0,-30,30))+"dB"; break;
    case Type::audioReverse: audio = true; af << "areverse" << "asetpts=PTS-STARTPTS"; break;
    case Type::videoReverse: vf << "reverse" << "setpts=PTS-STARTPTS"; af << "areverse" << "asetpts=PTS-STARTPTS"; break;
    case Type::audioCompressor:
        audio = true; af << QStringLiteral("acompressor=threshold=%1dB:ratio=%2:attack=%3:release=%4:makeup=%5:knee=%6")
            .arg(f(num(p,"threshold",-20,-60,0)),f(num(p,"ratio",3,1,20)),f(num(p,"attack",10,.01,2000)),
                f(num(p,"release",100,.01,9000)),f(num(p,"makeup",4,1,64)),f(num(p,"knee",2.8,1,8))); break;
    case Type::audioNormalize: audio = true;
        af << QStringLiteral("loudnorm=I=%1:TP=%2:LRA=%3").arg(f(num(p,"target_i",-16,-70,-5)),f(num(p,"target_tp",-1.5,-9,0)),f(num(p,"target_lra",11,1,50))); break;
    case Type::audioNoiseGate: audio = true;
        af << QStringLiteral("agate=threshold=%1:ratio=%2:attack=%3:release=%4").arg(f(std::pow(10,num(p,"threshold_db",-30,-80,0)/20)),
            f(num(p,"ratio",2,1,20)),f(num(p,"attack",20,.01,2000)),f(num(p,"release",250,.01,9000))); break;
    case Type::audioDenoise: audio = true;
        af << "afftdn=nr="+f(num(p,"noise_reduction",12,.01,97))+":nf="+f(num(p,"noise_floor",-30,-80,-20)); break;
    case Type::audioEqualizer: audio = true;
        af << "equalizer=f=100:t=o:w=1:g="+f(num(p,"bass_db",0,-12,12)) << "equalizer=f=1000:t=o:w=1:g="+f(num(p,"mid_db",0,-12,12))
           << "equalizer=f=8000:t=o:w=1:g="+f(num(p,"treble_db",0,-12,12)); break;
    case Type::audioSilenceTrim: { audio = true; const auto mode = str(p,"mode","both");
        const bool leading = mode == "start" || mode == "leading" || mode == "both";
        const bool trailing = mode == "end" || mode == "trailing" || mode == "both";
        if (!leading && !trailing) throw std::runtime_error(QCoreApplication::translate("FppUi", "静音裁剪模式不支持").toStdString());
        const auto trim = QStringLiteral("silenceremove=start_periods=1:start_threshold=%1dB:start_silence=%2")
            .arg(f(num(p,"threshold_db",-40,-60,-20)), f(num(p,"min_duration",.1,0,10)));
        if (leading) af << trim;
        // A negative stop_periods also removes silence between words. Trim
        // only the trailing edge by treating it as the start of reversed audio.
        if (trailing) af << "areverse" << trim << "areverse" << "asetpts=PTS-STARTPTS";
        break; }
    case Type::audioFade: {
        audio = true; const auto in = num(p,"fade_in",0,0,600), out = num(p,"fade_out",0,0,600), start = num(p,"fade_out_start",0,0,86400);
        const auto curve = str(p,"curve","tri");
        const std::set<QString> curves {"tri","qsin","exp","log","par","qua","cbr","squ"};
        if (!curves.contains(curve)) throw std::runtime_error(QCoreApplication::translate("FppUi", "音频淡化曲线不支持").toStdString());
        if (in > 0) af << "afade=t=in:st=0:d="+f(in)+":curve="+curve;
        if (out > 0) af << "afade=t=out:st="+f(start)+":d="+f(out)+":curve="+curve;
        break; }
    case Type::videoFade:
        if (num(p,"fade_in",2,0,60) > 0) vf << "fade=t=in:st=0:d="+f(num(p,"fade_in",2,0,60));
        if (num(p,"fade_out",2,0,60) > 0) s.params["auto_video_fade_out"] = {{"duration",num(p,"fade_out",2,0,60)},{"start",num(p,"fade_out_start",0,0)}};
        break;
    case Type::videoCrop:
        if (str(p,"crop_mode","keep") != "keep" || num(p,"frame_number",0,0) != 0 || p.value("regions",Json::array()) != Json::array())
            throw std::runtime_error(QCoreApplication::translate("FppUi", "移除区域裁剪尚未接入当前执行器").toStdString());
        vf << cropFilter(p); break;
    case Type::videoOverlay: {
        const auto path = str(p,"overlay_path").trimmed();
        if (invalidPath(path) || !QFileInfo(path).isAbsolute()) throw std::runtime_error(QCoreApplication::translate("FppUi", "水印素材需要有效的本地绝对路径").toStdString());
        o["overlay_input"] = path.toStdString();
        vf << overlayFilter(p);
        break;
    }
    case Type::videoFilter: vf << colorFilter(p); break;
    case Type::videoGeometry: vf << geometryFilter(p); break;
    case Type::videoFrameRate: o["framerate"] = num(p,"fps",30,1,240); o["audio_codec"] = "copy"; break;
    case Type::videoDeinterlace: o["audio_codec"] = "copy";
        vf << "yadif=mode="+f(num(p,"mode",0,0,1))+":parity="+f(num(p,"parity",-1,-1,1))+":deint=0"; break;
    case Type::mediaCompress:
        s.action = "media_compress"; s.params["level"] = str(p,"level","balanced").toStdString();
        if (s.params["level"] != "light" && s.params["level"] != "balanced" && s.params["level"] != "strong") throw std::runtime_error(QCoreApplication::translate("FppUi", "压缩程度无效").toStdString());
        if (!n.mediaKind()) throw std::runtime_error(QCoreApplication::translate("FppUi", "体积压缩缺少媒体类型").toStdString());
        s.params["media_type"] = model::mediaTypeName(*n.mediaKind()); return s;
    case Type::metadataStrip:
        s.action = "remove_metadata"; s.params["keep_chapters"] = flag(p,"keep_chapters"); s.params["remove_cover"] = flag(p,"remove_cover"); return s;
    case Type::frame:
        if (str(p,"extract_mode","single") != "single") throw std::runtime_error(QCoreApplication::translate("FppUi", "当前 Qt 消费者尚不支持范围/全部分帧节点").toStdString());
        s.action = "extract_frame"; s.params["time"] = num(p,"time",0,0); return s;
    case Type::imageScale: case Type::imageRotate: case Type::imageBrightness: case Type::imageNoise:
    case Type::imageSharpen: case Type::imageDenoise: case Type::imageChannelExtract: {
        // Freeze the validated settings, not a random draw or dimensions from a
        // previous step. Recompiling queue history must yield the identical plan.
        Json options = Json::object();
        for (const auto& field : widgets::NodeFormSchema::fields(n)) {
            if (field.key == "media_type") continue;
            const auto value = widgets::NodeFormSchema::value(n, field);
            if (value != "") options[field.key] = value;
        }
        if (type == Type::imageScale && options.at("scale_mode") == "absolute" &&
            !options.contains("target_w") && !options.contains("target_h"))
            throw std::runtime_error("请至少填写目标宽度或高度");
        s.action = "_image_filter";
        s.params["operation"] = model::pipelineTypeName(type);
        s.params["options"] = std::move(options);
        return s;
    }
    case Type::imageConvert: case Type::imageCompress: case Type::imageCrop: case Type::imageAdjust: {
        QStringList args {"-hide_banner","-nostdin","-y","-i",input}; QString filter;
        if (type == Type::imageCrop) filter = cropFilter(p);
        if (type == Type::imageAdjust) {
            const auto saturation = num(p,"saturation",1,0,3), gamma = num(p,"gamma",1,.1,10);
            const auto contrast = num(p,"contrast",1,0,4);
            if (!legacyImages && saturation == 1 && gamma == 1 && contrast == 1) {
                s.action = "_file_copy";
                return s;
            }
            filter = "eq=saturation=" + f(saturation) + ":gamma=" + f(gamma) + ":contrast=" + f(contrast);
        }
        if (!legacyImages && type == Type::imageConvert && extension(output) == "ico")
            filter = "scale=256:256:force_original_aspect_ratio=decrease";
        if (!filter.isEmpty()) args << "-vf" << filter;
        if (type == Type::imageConvert || type == Type::imageCompress) {
            const auto quality = num(p,"quality",type == Type::imageCompress ? 75 : 95,1,100);
            if (extension(output) == "webp") args << "-quality" << f(quality);
            else if (extension(output) == "jpg" || extension(output) == "jpeg") args << "-q:v" << QString::number(qRound(31-(quality/100)*29));
        }
        args << "-frames:v" << "1" << output;
        s.action = "_ffmpeg"; s.params["args"] = Json::array(); for (const auto& a : args) s.params["args"].push_back(a.toStdString()); return s; }
    default: throw std::runtime_error(QCoreApplication::translate("FppUi", "当前 Qt 任务消费者不支持节点 ").toStdString() + model::pipelineTypeName(n.type) + " (" + n.id + ")");
    }
    if (audio) { o["video_codec"] = "none";
        if (type != Type::audioConvert && type != Type::extractAudio && (!o.contains("audio_codec") || o["audio_codec"] == "aac")) o["audio_codec"] = audioCodec(extension(output)); }
    if (!vf.isEmpty()) { auto& a = o["vf_filters"]; if (!a.is_array()) a = Json::array(); for (const auto& filter : vf) a.push_back(filter.toStdString()); }
    if (!af.isEmpty()) { o["af_filters"] = Json::array(); for (const auto& filter : af) o["af_filters"].push_back(filter.toStdString()); }
    s.params["options"] = std::move(o); return s;
}
} // namespace

bool task_detail::rebuildLegacyVideoFilters(TaskPlan& plan) {
    std::map<QString, TaskStep*> steps;
    for (auto& step : plan.steps) steps.emplace(step.nodeId, &step);
    bool changed = false;
    for (const auto& node : plan.sourceGraph.at("nodes")) {
        if (node.at("type") != "videoFilter") continue;
        const auto match = steps.find(QString::fromStdString(node.at("id").get<std::string>()));
        if (match == steps.end()) continue;
        const auto filter = colorFilter(node.at("params"), true);
        match->second->params.at("options").at("vf_filters") = Json::array({filter.toStdString()});
        changed = true;
    }
    return changed;
}

widgets::SourceMediaMetadata taskOutputMetadata(const Node& node, widgets::SourceMediaMetadata input) {
    if (node.type == Type::start) {
        widgets::SourceMediaMetadata source;
        const auto data = node.params.find("source_metadata");
        if (data == node.params.end() || !data->is_object()) return source;
        if (data->contains("duration") && (*data)["duration"].is_number()) {
            const auto duration = (*data)["duration"].get<double>();
            if (std::isfinite(duration) && duration >= 0) source.durationSeconds = duration;
        }
        const auto dimension = [&](const char* key) -> std::optional<int> {
            const auto value = data->find(key);
            if (value == data->end() || !value->is_number_integer() || *value <= 0 || *value > std::numeric_limits<int>::max())
                return std::nullopt;
            return value->get<int>();
        };
        source.width = dimension("width");
        source.height = dimension("height");
        return source;
    }
    // Only a clip gives us a range ceiling. Other transforms may change duration.
    if (node.type != Type::clip) return {};
    const auto start = node.params.value("start_time", Json(0));
    const auto end = node.params.find("end_time");
    if (!start.is_number() || (end != node.params.end() && !end->is_number())) return {};
    if (end != node.params.end()) input.durationSeconds = end->get<double>();
    if (input.durationSeconds && *input.durationSeconds > start.get<double>())
        *input.durationSeconds -= start.get<double>();
    else input.durationSeconds.reset();
    input.frameCount.reset();
    return input;
}

bool activeTaskField(const Node& node, const widgets::FormField& field,
                     const std::vector<widgets::FormField>& fields, const widgets::SourceMediaMetadata& metadata) {
    // An open-ended clip with unknown input length has no measured end time.
    if (node.type == Type::clip && field.key == "end_time" && !node.params.contains(field.key) && !metadata.durationSeconds)
        return false;
    if (field.conditionKey.isEmpty()) return true;
    const auto condition = std::ranges::find_if(fields, [&](const auto& f) { return f.key == field.conditionKey.toStdString(); });
    return condition != fields.end() && field.conditionValues.contains(
        widgets::jsonDisplayText(widgets::NodeFormSchema::value(node, *condition)));
}

// A saved snapshot never authorizes an action. Resolve the live declarations
// once per plan and validate their own connection rules before lowering them.
static void resolveHostNodes(model::PipelineGraph& graph) {
    if (std::none_of(graph.nodes.begin(), graph.nodes.end(), [](const auto& n){ return n.type == Type::plugin; })) return;
    if (!pluginsEnabled()) throw std::runtime_error(QCoreApplication::translate("FppUi", "插件系统未启用").toStdString());
    logic::PluginCatalog catalog;
    const auto packages = extensions::enabledContributions(QSettings().value("plugins/root").toString());
    for (const auto& p : packages) {
        const auto m = Json::parse(QJsonDocument(p.manifest).toJson(QJsonDocument::Compact).toStdString());
        for (const auto& info : m.value("Node_info", Json::array())) {
            auto definition = plugins::detail::node(info);
            const auto id = definition.at("id").get<std::string>();
            if (p.disabledNodes.contains(QString::fromStdString(id))) continue;
            definition["plugin_version"] = definition["version"] = m.at("Basic_info").at("Version");
            catalog.push_back({m.at("id").get<std::string>(), id, definition});
        }
    }
    auto policy = graph;
    policy.connections.clear();
    for (const auto& e : graph.connections) {
        const auto check = logic::ConnectionPolicy::validate(policy,{e.fromNodeId,e.toNodeId,e.kind,e.fromPort,e.toPort},catalog);
        if (!check) throw std::runtime_error(check.reason);
        policy.connections.push_back(e);
    }
    for (auto& n : graph.nodes) {
        if (n.type != Type::plugin) continue;
        const auto& ref = n.params.at("_plugin");
        const auto found = std::find_if(catalog.begin(), catalog.end(), [&](const auto& entry) {
            return ref.at("id") == entry.pluginId && ref.at("node") == entry.nodeId &&
                ref.at("version") == entry.definition.at("version") && ref.at("schema_version") == entry.definition.at("schema_version");
        });
        if (found == catalog.end()) throw std::runtime_error(QCoreApplication::translate("FppUi", "插件未启用、版本不匹配或未声明可执行的宿主操作").toStdString());
        const auto& definition = found->definition;
        if (!definition.contains("host_action"))
            throw std::runtime_error(applicationLanguage() == "en"
                ? "The Qt task queue cannot execute WASM plugin nodes yet. The graph can still be edited and saved."
                : QCoreApplication::translate("FppUi", "当前 Qt 任务队列尚不支持执行 WASM 插件节点，仍可编辑和保存节点图。").toStdString());
        const auto& snapshot = ref.at("snapshot");
        const auto& values = n.params.at("values");
        const auto& action = definition.at("host_action");
        if (snapshot.at("host_action") != action || !values.is_object() || values.size() != definition.at("fields").size())
            throw std::runtime_error(QCoreApplication::translate("FppUi", "插件节点定义已变更，请重新添加").toStdString());
        auto checked = definition;
        checked.erase("version"); checked.erase("plugin_version");
        for (auto& field : checked["fields"]) field["default"] = values.at(field.at("key").get<std::string>());
        plugins::detail::node(checked);
        if (action == "video.crop") {
            n.type = Type::videoCrop;
            auto crop = values;
            n.params = std::move(crop);
        } else if (action == "video.flip") {
            n.type = Type::videoGeometry;
            n.params = Json{{"flip", values.at("axis") == "vertical" ? "vflip" : "hflip"}};
        } else throw std::runtime_error(QCoreApplication::translate("FppUi", "不支持的宿主操作").toStdString());
    }
}

TaskCompileResult compileTaskGraph(const model::PipelineGraph& graph, const QString& inputPath, const RuntimeSettings& runtime) {
    return task_detail::compileGraphPlan(graph, inputPath, runtime, false);
}

TaskCompileResult task_detail::compileGraphPlan(const model::PipelineGraph& graph, const QString& inputPath,
                                                const RuntimeSettings& runtime, bool legacyImages) {
    TaskCompileResult result;
    auto fail = [&](const QString& e) { result.errors << e; };
    if (inputPath.isEmpty() || invalidPath(inputPath)) fail(QCoreApplication::translate("FppUi", "请选择有效源文件路径"));
    if (graph.nodes.size() > 5000 || graph.connections.size() > 20000) fail(QCoreApplication::translate("FppUi", "图超出任务编译大小限制"));
    for (const auto& e : persistence::PersistenceService::validateDocument(graph)) fail(QString::fromStdString(e));
    if (!result.errors.isEmpty()) return result;
    if (!graph.extraFields.is_object()) { fail(QCoreApplication::translate("FppUi", "图扩展必须是对象")); return result; }
    for (const auto& [key, value] : graph.extraFields.items()) {
        Q_UNUSED(value);
        if (key != "_fppx3_read_only" && key != "_ffmpegpp_quick_sequence_v1" && key != "container_sources")
            fail(QCoreApplication::translate("FppUi", "不支持的图扩展：%1").arg(QString::fromStdString(key)));
    }
    if (graph.extraFields.value("_fppx3_read_only",Json(false)) != false) fail(QCoreApplication::translate("FppUi", "只读文档含当前版本不支持的执行能力"));
    if (graph.extraFields.contains("container_sources")) fail(QCoreApplication::translate("FppUi", "多文件容器尚未接入 Qt 单媒体任务消费者"));
    if (!graph.logicBlocks.empty()) fail(QCoreApplication::translate("FppUi", "当前 Qt 任务消费者尚不支持逻辑块；不会忽略循环、条件或错误策略"));
    // Resolve input-dependent defaults only in the working copy. History stores
    // the original graph and verifies the resulting steps by recompiling it.
    model::PipelineGraph checked = graph;
    try { resolveHostNodes(checked); }
    catch (const std::exception& e) { fail(QString::fromUtf8(e.what())); return result; }
    checked.connections.clear();
    std::map<std::string, Node*> nodes;
    std::map<std::string,std::vector<const model::Connection*>> incoming, outgoing;
    std::vector<std::pair<Node*, widgets::SourceMediaMetadata>> pending;
    for (auto& n : checked.nodes) {
        nodes.emplace(n.id,&n);
        if (n.type == Type::start) pending.emplace_back(&n, widgets::SourceMediaMetadata{});
        if (n.isGate() || n.gateType) fail(QCoreApplication::translate("FppUi", "当前 Qt 消费者尚不支持逻辑门：%1").arg(QString::fromStdString(n.id)));
        if (n.type == Type::unknown || n.type == Type::plugin) fail(QCoreApplication::translate("FppUi", "当前 Qt 消费者不支持节点：%1 (%2)").arg(QString::fromStdString(model::pipelineTypeName(n.type)),QString::fromStdString(n.id)));
        if (!n.extraFields.empty()) fail(QCoreApplication::translate("FppUi", "节点 %1 含未知扩展字段，不能安全执行").arg(QString::fromStdString(n.id)));
        const auto fields = widgets::NodeFormSchema::fields(n);
        for (auto&& [key, value] : n.params.items()) {
            const bool appearance = key == "node_name" || key == "node_color";
            const bool sourceData = n.type == Type::start &&
                (key == "source_path" || key == "filepath" || key == "filename" || key == "file_media_type" || key == "source_metadata");
            const auto field = std::ranges::find_if(fields, [&](const auto& entry) { return entry.key == key; });
            if (!appearance && !sourceData && field == fields.end())
                fail(QCoreApplication::translate("FppUi", "节点 %1 含当前执行器不能识别的参数：%2").arg(QString::fromStdString(n.id), QString::fromStdString(key)));
            if (sourceData && (key == "source_metadata" ? !value.is_object() : !value.is_string()))
                fail(QCoreApplication::translate("FppUi", "源节点参数类型无效：%1").arg(QString::fromStdString(key)));
            if (field != fields.end()) {
                if (n.type == Type::imageChannelExtract || n.type == Type::imageCompress ||
                    n.type == Type::imageScale || n.type == Type::mediaScale)
                    value = widgets::NodeFormSchema::value(n, *field);
                if (n.type == Type::extractAudio) {
                    // Use the editor's interpretation of imported time strings and legacy modes.
                    if (!activeTaskField(n, *field, fields, {})) continue;
                    value = widgets::NodeFormSchema::value(n, *field);
                }
                const bool legacyTrim = n.type == Type::audioSilenceTrim && key == "mode" && (value == "leading" || value == "trailing");
                if (legacyTrim) continue;
                const auto error = widgets::NodeFormSchema::validate(*field, value);
                if (!error.isEmpty()) fail(QCoreApplication::translate("FppUi", "节点 %1 · %2：%3").arg(QString::fromStdString(n.id), field->label, error));
                if (n.type == Type::output && !value.is_string())
                    fail(QCoreApplication::translate("FppUi", "输出节点参数必须是文本：%1").arg(field->label));
            }
        }
        if (n.type == Type::start) {
            const auto matchesInput = [&](const char* key) {
                const auto value = n.params.find(key);
                if (value == n.params.end() || !value->is_string() || value->get_ref<const std::string&>().empty()) return true;
                const QFileInfo source(QString::fromStdString(value->get<std::string>()));
                const QFileInfo input(inputPath);
                const auto canonicalSource = source.canonicalFilePath();
                const auto canonicalInput = input.canonicalFilePath();
                const auto sourcePath = canonicalSource.isEmpty() ? QDir::cleanPath(source.absoluteFilePath()) : canonicalSource;
                const auto inputFile = canonicalInput.isEmpty() ? QDir::cleanPath(input.absoluteFilePath()) : canonicalInput;
                return sourcePath == inputFile;
            };
            if (!matchesInput("source_path") || !matchesInput("filepath"))
                fail(QCoreApplication::translate("FppUi", "源图绑定了其他文件，拒绝用当前输入路径替换"));
            const auto filename = n.params.find("filename");
            if (filename != n.params.end() && filename->is_string() && !filename->get_ref<const std::string&>().empty() &&
                QString::fromStdString(filename->get<std::string>()) != QFileInfo(inputPath).fileName())
                fail(QCoreApplication::translate("FppUi", "源图中的文件名与当前输入不匹配"));
        }
    }
    if (pending.size() != 1) fail(QCoreApplication::translate("FppUi", "当前消费者要求恰好一个源节点（实际 %1）").arg(pending.size()));
    for (const auto& e : graph.connections) {
        if (e.kind != "data") { fail(QCoreApplication::translate("FppUi", "当前 Qt 消费者尚不支持控制连线")); continue; }
        if (!e.extraFields.empty()) { fail(QCoreApplication::translate("FppUi", "连线 %1 含未知扩展，不能安全执行").arg(QString::fromStdString(e.id))); continue; }
        const auto validation = logic::ConnectionPolicy::validate(checked,{e.fromNodeId,e.toNodeId,e.kind,e.fromPort,e.toPort});
        if (!validation) fail(QString::fromStdString(validation.reason));
        checked.connections.push_back(e); incoming[e.toNodeId].push_back(&e); outgoing[e.fromNodeId].push_back(&e);
    }
    if (!result.errors.isEmpty()) return result;
    // Validated data edges are acyclic and single-input. Check shared prefixes
    // once, in data-flow order, before expanding individual output plans.
    while (!pending.empty()) {
        const auto [node, input] = pending.back();
        pending.pop_back();
        const bool crop = node->type == Type::mediaCrop || node->type == Type::videoCrop || node->type == Type::imageCrop;
        const bool timed = node->type == Type::clip || node->type == Type::extractAudio || node->type == Type::frame;
        if (crop || (timed && input.durationSeconds)) {
            const auto fields = widgets::NodeFormSchema::fields(*node, input);
            for (const auto& field : fields) {
                if (!activeTaskField(*node, field, fields, input)) continue;
                const bool cropSize = crop && (field.key == "crop_w" || field.key == "crop_h");
                const bool rangeEnd = node->type == Type::extractAudio && field.key == "end_time";
                QString error;
                if ((cropSize || rangeEnd) && !node->params.contains(field.key)) {
                    // An unknown dimension has a zero placeholder, invalid for execution.
                    error = widgets::NodeFormSchema::validate(field, field.defaultValue);
                    if (error.isEmpty()) node->params[field.key] = field.defaultValue;
                }
                if (error.isEmpty()) error = widgets::NodeFormSchema::validateContext(*node, field, input, std::nullopt);
                if (!error.isEmpty()) fail(QCoreApplication::translate("FppUi", "节点 %1 · %2：%3").arg(QString::fromStdString(node->id), field.label, error));
            }
        }
        const auto output = taskOutputMetadata(*node, input);
        for (const auto* edge : outgoing[node->id]) pending.emplace_back(nodes.at(edge->toNodeId), output);
    }
    if (!result.errors.isEmpty()) return result;
    std::set<std::string> consumed;
    for (const auto& output : graph.nodes) {
        if (output.type != Type::output) continue;
        try {
            std::vector<const Node*> chain; std::set<std::string> visiting; const Node* n = &output;
            while (n->type != Type::start) {
                if (!visiting.insert(n->id).second) throw std::runtime_error(QCoreApplication::translate("FppUi", "图包含环路").toStdString());
                const auto& ins = incoming[n->id];
                if (ins.size() != 1) throw std::runtime_error(QCoreApplication::translate("FppUi", "当前消费者仅支持串行媒体链和多输出分支，不能合并多输入或执行未连接节点").toStdString());
                chain.push_back(n); n = nodes.at(ins.front()->fromNodeId);
            }
            chain.push_back(n); std::reverse(chain.begin(),chain.end());
            for (const auto* node : chain) consumed.insert(node->id);
            // Bypass an empty overlay before assigning temp/final paths. An empty
            // chain still goes through the regular collision-safe file copy.
            std::erase_if(chain, [](const Node* node) {
                return effectiveType(*node) == Type::videoOverlay && str(node->params,"overlay_path").trimmed().isEmpty();
            });
            TaskPlan plan; plan.inputPath = QFileInfo(inputPath).absoluteFilePath(); plan.runtime = runtime;
            plan.sourceGraph = graph.toJson(); plan.outputNodeId = QString::fromStdString(output.id);
            plan.label = QFileInfo(inputPath).fileName();
            auto ext = extension(inputPath); QString finalExt;
            for (std::size_t i = 1; i+1 < chain.size(); ++i) ext = outputExtension(*chain[i],ext,legacyImages);
            const bool converts = chain.size()>2 && effectiveType(*chain[chain.size()-2]) == Type::avProcess;
            const auto requested = str(output.params,"format","keep");
            if (!converts && requested != "keep" && requested != ext)
                throw std::runtime_error(QCoreApplication::translate("FppUi", "当前末步不支持切换输出容器，请使用转换节点设置格式").toStdString());
            finalExt = requested == "keep" ? ext : requested;
            finalExt = validExtension(finalExt);
            auto outputParams = output.params; outputParams["format"] = finalExt.toStdString();
            if (str(output.params,"naming_mode","keep") == "suffix") {
                const auto suffix=str(output.params,"naming_value","_processed");
                if (suffix.contains('/') || suffix.contains('\\') || invalidPath(suffix)) throw std::runtime_error(QCoreApplication::translate("FppUi", "文件后缀不能包含路径分隔符").toStdString());
            }
            plan.outputPath = QFileInfo(runtimeOutputPath(plan.inputPath,outputParams,runtime)).absoluteFilePath();
            if (plan.outputPath.isEmpty() || invalidPath(plan.outputPath)) throw std::runtime_error(QCoreApplication::translate("FppUi", "输出路径无效").toStdString());
            if (extension(plan.outputPath) != finalExt.toLower())
                throw std::runtime_error(QCoreApplication::translate("FppUi", "自定义名称的扩展名与输出格式不符").toStdString());
            QString current = plan.inputPath; ext = extension(current);
            for (std::size_t i = 1; i+1 < chain.size(); ++i) {
                const auto nextExt = validExtension(outputExtension(*chain[i],ext,legacyImages));
                const auto next = i+2 == chain.size() ? plan.outputPath : QStringLiteral("{task_temp}/step_%1.%2").arg(i).arg(nextExt);
                plan.steps.push_back(makeStep(*chain[i],current,next,legacyImages)); current = next; ext = nextExt;
            }
            if (plan.steps.isEmpty()) plan.steps.push_back({"_file_copy",{{"input",plan.inputPath.toStdString()},{"output",plan.outputPath.toStdString()}},QString::fromStdString(output.id)});
            result.plans.push_back(std::move(plan));
        } catch (const std::exception& e) { fail(QCoreApplication::translate("FppUi", "输出 %1：%2").arg(QString::fromStdString(output.id),QString::fromUtf8(e.what()))); }
    }
    if (result.plans.isEmpty() && result.errors.isEmpty()) fail(QCoreApplication::translate("FppUi", "未找到完整的源文件 → 输出任务"));
    for (const auto& n : graph.nodes) if (!consumed.contains(n.id)) fail(QCoreApplication::translate("FppUi", "节点 %1 未进入完整输出链，已阻止整图入队").arg(QString::fromStdString(n.id)));
    if (!result.errors.isEmpty()) result.plans.clear();
    if (!result.plans.isEmpty()) {
        // Resolve once for the entire enqueue operation. Managed resolution pins
        // immutable generations; pending plans never rediscover a newer install.
        const auto paths = resolvedRuntimePaths(runtime);
        for (auto& plan : result.plans) {
            plan.runtime.ffmpegPath = paths.ffmpeg;
            plan.runtime.ffprobePath = paths.ffprobe;
            plan.runtime.intermediateDir = paths.tempDirectory;
        }
    }
    return result;
}
} // namespace ffmpegpp::app
