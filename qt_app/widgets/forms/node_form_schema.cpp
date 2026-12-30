#include "node_form_schema.h"

#include <QDir>
#include <QCoreApplication>
#include <QFileInfo>
#include <QRegularExpression>
#include <algorithm>
#include <cmath>
#include <limits>
#include <map>
#include <set>

namespace ffmpegpp::widgets {
namespace {
using T = model::PipelineStepType;
using K = FieldKind;
using J = model::Json;
using Fields = std::vector<FormField>;
FormField text(const char* key, const char* label, J value = "", K kind = K::text, bool required = false) {
    FormField f; f.key=key; f.label=QString::fromUtf8(label); f.defaultValue=std::move(value); f.kind=kind; f.required=required; return f;
}
FormField num(const char* key, const char* label, double value, double low, double high, bool integer=false) {
    auto f=text(key,label,value,integer?K::integer:K::number); f.minimum=low; f.maximum=high;
    if(integer) f.defaultValue=static_cast<long long>(value); return f;
}
FormField choice(const char* key, const char* label, const char* value, const QStringList& options) {
    auto f=text(key,label,value,K::choice); f.options=options; return f;
}
FormField flag(const char* key,const char* label,bool value=false) {return text(key,label,value,K::boolean);}
FormField when(FormField f, const char* key, QStringList values) {f.conditionKey=QString::fromUtf8(key);f.conditionValues=std::move(values);return f;}

// Imported audio ranges may store seconds, mm:ss or hh:mm:ss with fractional seconds.
std::optional<double> audioTimestamp(QString text) {
    const auto parts = text.replace(',', '.').split(':');
    if (parts.size() > 3) return std::nullopt;
    double seconds = 0;
    for (qsizetype i = 0; i < parts.size(); ++i) {
        bool ok = false;
        const double component = i + 1 == parts.size() ? parts[i].toDouble(&ok) : parts[i].toInt(&ok);
        if (!ok || !std::isfinite(component) || component < 0 || (i > 0 && component >= 60))
            return std::nullopt;
        seconds = seconds * 60 + component;
    }
    return seconds;
}

const std::map<T,Fields>& schemas() {
    static const auto result=[] {
        std::map<T,Fields> s;
        const Fields crop{num("crop_w","裁剪宽度 (px)",0,1,100000,true),num("crop_h","裁剪高度 (px)",0,1,100000,true),num("crop_x","左边距 (px)",0,0,100000,true),num("crop_y","上边距 (px)",0,0,100000,true)};
        s[T::start]={};
        s[T::output]={choice("format","输出格式","keep",{"keep","mp4","mkv","mov","avi","webm"}),choice("naming_mode","命名方式","keep",{"keep","suffix","custom"}),when(text("naming_value","后缀 / 自定义名称","_processed"),"naming_mode",{"suffix","custom"}),text("output_dir","输出目录（空=跟随设置）","",K::directory)};
        s[T::avProcess]={choice("gpu","硬件加速","CPU",{"CPU","NVIDIA","AMD","Intel"}),choice("video_codec","视频编码器","libx264",{"libx264","libx265","libvpx-vp9","libaom-av1","libsvtav1","libx264rgb","copy","h264_nvenc","hevc_nvenc","av1_nvenc","h264_amf","hevc_amf","av1_amf","h264_qsv","hevc_qsv","av1_qsv","vp9_qsv"}),choice("rate_mode","码率模式","keep",{"keep","crf","bitrate"}),num("crf","CRF",23,0,63,true),text("video_bitrate","视频码率"),choice("preset","编码速度","medium",{"ultrafast","superfast","veryfast","faster","fast","medium","slow","slower","veryslow"}),choice("resolution","分辨率","original",{"original","2160p","1080p","720p","480p","360p","custom"}),when(num("resolution_w","自定义宽度",1920,1,100000,true),"resolution",{"custom"}),when(num("resolution_h","自定义高度",1080,1,100000,true),"resolution",{"custom"}),choice("fps","帧率","keep",{"keep","24","25","30","48","50","60","120","custom"}),when(num("fps_value","自定义帧率",30,1,240),"fps",{"custom"}),choice("audio_codec","音频编码器","aac",{"aac","libmp3lame","libopus","libvorbis","flac","pcm_s16le","ac3","eac3","copy"}),choice("audio_bitrate_mode","音频码率模式","keep",{"keep","custom"}),text("audio_bitrate","音频码率 (kbps)"),choice("audio_channels","声道","keep",{"keep","1","2","6","8"}),choice("pix_fmt","像素格式","auto",{"auto","yuv420p","yuv422p","yuv444p","yuv420p10le","yuv422p10le","nv12","p010le","rgb24"}),text("sample_rate","采样率","keep"),text("vf_filters","视频滤镜"),text("af_filters","音频滤镜"),flag("overwrite","覆盖输出",true)};
        s[T::subtitle]={choice("source","字幕来源","external",{"external","embedded"}),when(text("subtitle_file","外挂字幕文件","",K::file,true),"source",{"external"}),when(num("subtitle_index","内嵌字幕轨道",0,0,1000,true),"source",{"embedded"}),text("font_name","字体","Arial"),num("font_size","字号",24,12,72,true),text("font_color","字体颜色","#FFFFFF"),num("outline_width","描边宽度",2,0,8),text("outline_color","描边颜色","#000000")};
        s[T::clip]={num("start_time","开始时间 (秒)",0,0,86400),num("end_time","结束时间 (秒)",1,0,86400)};
        s[T::frame]={choice("extract_mode","提取方式","single",{"single","range","all"}),when(num("time","取帧时间 (秒)",0,0,86400),"extract_mode",{"single"}),when(num("range_start","范围开始 (秒)",0,0,86400),"extract_mode",{"range"}),when(num("range_end","范围结束 (秒)",1,0,86400),"extract_mode",{"range"}),num("fps_rate","每秒提取帧数",1,0.01,240),choice("output_format","图片格式","png",{"png","jpg","webp","bmp"})};
        s[T::speed]={num("speed","速度倍率",1,0.25,4),flag("custom_speed","使用自定义倍率"),when(num("custom_speed_value","自定义倍率",10,0.01,100),"custom_speed",{"true"})};
        s[T::imageConvert]={choice("output_format","图片格式","png",{"png","jpg","webp","bmp","tiff","ico"}),num("quality","质量",95,1,100,true)};
        s[T::imageCompress]={choice("output_format","图片格式","keep",{"keep","jpg","webp","png"}),num("quality","质量",75,1,100,true)};
        s[T::audioConvert]={choice("audio_codec","音频编码器","aac",{"aac","libmp3lame","libopus","libvorbis","flac","pcm_s16le","ac3","copy"}),choice("output_format","音频格式","m4a",{"m4a","mp3","ogg","opus","flac","wav","aac"})};
        s[T::audioQuality]={choice("bitrate_mode","码率模式","keep",{"keep","custom"}),text("audio_bitrate","音频码率 (kbps)"),choice("sample_rate","采样率","keep",{"keep","22050","32000","44100","48000","96000","192000"})};
        s[T::audioSpeed]={num("atempo","速度倍率",1,0.5,4)};
        s[T::audioVolume]={num("volume_db","音量增益 (dB)",0,-30,30)};
        s[T::audioCompressor]={num("threshold","阈值 (dB)",-20,-60,0),num("ratio","压缩比",3,1,20),num("attack","启动时间 (ms)",10,0.1,200),num("release","释放时间 (ms)",100,10,1000),num("makeup","补偿增益（倍）",4,1,16),num("knee","软拐点",2.8,1,10)};
        s[T::audioMetadata]={text("cover_path","封面路径","",K::file),flag("remove_cover","移除封面"),text("lyrics_path","歌词路径","",K::file),flag("remove_lyrics","移除歌词")};
        s[T::extractAudio]=s[T::audioConvert]; s[T::extractAudio][0].defaultValue="copy";
        s[T::extractAudio].insert(s[T::extractAudio].begin(), {
            choice("extract_mode","提取范围","full",{"full","clip"}),
            when(num("start_time","开始时间 (秒)",0,0,86400),"extract_mode",{"clip"}),
            when(num("end_time","结束时间 (秒)",1,0,86400),"extract_mode",{"clip"})});
        s[T::concatMedia]={choice("mode","合并模式","copy",{"copy","reencode"}),choice("order_mode","文件顺序","index",{"index","manual"}),when(text("manual_order","手动编号顺序（逗号分隔）"),"order_mode",{"manual"})};
        s[T::imageToVideo]={num("framerate","序列帧率",30,1,60),choice("order_mode","图片顺序","index",{"index","manual"}),when(text("manual_order","手动编号顺序（逗号分隔）"),"order_mode",{"manual"}),choice("output_format","视频格式","mp4",{"mp4","mkv","avi","webm"}),choice("video_codec","视频编码器","h264",{"h264","h265","vp9"})};
        s[T::imageCrop]=crop; s[T::videoCrop]=crop;
        s[T::videoCrop].insert(s[T::videoCrop].end(),{choice("crop_mode","裁剪方式","keep",{"keep","remove"}),num("frame_number","参考帧编号",0,0,100000000,true),text("regions","移除区域 (JSON)",J::array(),K::json)});
        s[T::imageRotate]={choice("rotate_mode","旋转模式","preset",{"preset","custom","random"}),num("angle","旋转角度",90,0,360),num("random_min","随机最小角度",0,0,360),num("random_max","随机最大角度",360,0,360)};
        s[T::imageScale]={choice("scale_mode","缩放模式","factor",{"factor","random","absolute"}),
            when(num("scale_factor","固定倍率",1,0.1,10),"scale_mode",{"factor"}),
            when(num("random_min","随机最小倍率",0.5,0.1,10),"scale_mode",{"random"}),
            when(num("random_max","随机最大倍率",2,0.1,10),"scale_mode",{"random"})};
        for (const auto key : {"target_w", "target_h"}) {
            auto dimension = num(key, std::string_view(key)=="target_w" ? "目标宽度 (px)" : "目标高度 (px)",
                                 0, 1, std::numeric_limits<int>::max(), true);
            dimension.defaultValue = ""; // A blank axis preserves the aspect ratio.
            s[T::imageScale].push_back(when(dimension,"scale_mode",{"absolute"}));
        }
        s[T::imageScale].push_back(when(choice("fit","适应方式","contain",{"contain","cover","fill","inside","outside"}),"scale_mode",{"absolute"}));
        s[T::imageBrightness]={choice("brightness_mode","亮度模式","value",{"value","range"}),num("brightness","亮度",0,-1,1),num("range_min","最小亮度",-0.5,-1,1),num("range_max","最大亮度",0.5,-1,1)};
        s[T::imageNoise]={choice("noise_mode","强度模式","value",{"value","random"}),num("noise_strength","噪点强度",10,0,100,true),choice("noise_type","噪点类型","u",{"u","t","p"}),num("random_min","随机最小强度",5,0,100,true),num("random_max","随机最大强度",50,0,100,true)};
        s[T::imageSharpen]={choice("sharpen_mode","锐化模式","value",{"value","random"}),num("sharpen_strength","锐化强度",1,0,5),num("random_min","随机最小强度",0.5,0,5),num("random_max","随机最大强度",3,0,5)};
        s[T::imageDenoise]={choice("denoise_method","降噪算法","nlmeans",{"nlmeans","hqdn3d"}),choice("denoise_mode","强度模式","value",{"value","random"}),num("denoise_strength","降噪强度",3,1,20),num("random_min","随机最小强度",1,1,20),num("random_max","随机最大强度",10,1,20)};
        s[T::imageChannelExtract]={choice("channel","颜色通道","r",{"r","g","b"}),choice("extract_method","提取方式","colorize",{"colorize","isolate"})};
        s[T::videoFilter]={text("presets","启用滤镜",J::array(),K::checklist),num("eq_brightness","亮度",0,-1,1),num("eq_contrast","对比度",1,0,4),num("eq_saturation","饱和度",1,0,3),num("eq_gamma","伽马",1,0.1,10),num("hue_degrees","色相角度",0,-180,180),num("vignette_angle","暗角强度",0.62831853,0,3.14159),num("denoise_strength","降噪强度",6,0,30),num("unsharp_amount","锐化强度",1,0,5)};
        s[T::videoFilter][0].options={"brightness","contrast","saturation","gamma","hue","vignette","denoise","sharpen","grayscale"};
        s[T::videoGeometry]={choice("scale_mode","缩放模式","none",{"none","width","height","percent"}),when(num("scale_width","目标宽度",1280,1,100000,true),"scale_mode",{"width"}),when(num("scale_height","目标高度",720,1,100000,true),"scale_mode",{"height"}),when(num("scale_percent","缩放百分比",100,1,400),"scale_mode",{"percent"}),choice("flip","翻转","none",{"none","hflip","vflip","both"}),choice("rotate","旋转","none",{"none","90","180","270"})};
        s[T::videoOverlay]={text("overlay_path","水印图片路径","",K::file),choice("position","水印位置","bottom-right",{"top-left","top-right","bottom-left","bottom-right","center"}),num("opacity","透明度",1,0,1),num("margin","边缘间距 (px)",16,0,500,true),num("overlay_scale","水印缩放 (%)",100,1,100)};
        s[T::audioFade]={num("fade_in","淡入时长 (秒)",2,0,60),num("fade_out","淡出时长 (秒)",2,0,60),num("fade_out_start","淡出开始 (秒)",0,0,86400),choice("curve","淡变曲线","tri",{"tri","qsin","exp","log","par","qua","cbr","squ"})};
        s[T::videoFade]={num("fade_in","淡入时长 (秒)",2,0,60),num("fade_out","淡出时长 (秒)",2,0,60),num("fade_out_start","淡出开始（0=自动）",0,0,86400)};
        s[T::imageAdjust]={num("saturation","饱和度",1,0,3),num("gamma","伽马",1,0.1,10),num("contrast","对比度",1,0,4)};
        s[T::audioNormalize]={num("target_i","目标响度 (LUFS)",-16,-70,-5),num("target_tp","真峰值 (dBTP)",-1.5,-9,0),num("target_lra","响度范围 (LU)",11,1,50)};
        s[T::audioNoiseGate]={num("threshold_db","阈值 (dB)",-30,-80,0),num("ratio","衰减比",2,1,20),num("attack","启动时间 (ms)",20,0.01,500),num("release","释放时间 (ms)",250,10,2000)};
        s[T::videoFrameRate]={num("fps","目标帧率",30,1,240),text("fps_preset","帧率预设","30")};
        s[T::audioDenoise]={num("noise_reduction","降噪量 (dB)",12,0.01,40),num("noise_floor","噪声底 (dB)",-30,-80,-20)};
        s[T::audioSilenceTrim]={choice("mode","裁剪方式","both",{"start","end","both"}),num("threshold_db","静音阈值 (dB)",-40,-60,-20),num("min_duration","最短静音 (秒)",0.1,0,5)};
        auto mode=num("mode","去隔行输出模式",0,0,1,true); auto parity=num("parity","场序（-1 自动 / 0 顶场 / 1 底场）",-1,-1,1,true); s[T::videoDeinterlace]={mode,parity};
        s[T::audioSpectrum]=s[T::audioWaveform]={num("width","图像宽度 (px)",1280,64,4096,true),num("height","图像高度 (px)",720,64,4096,true),choice("output_format","图像格式","png",{"png","jpg","webp"})};
        s[T::audioReverse]={}; s[T::videoReverse]={};
        s[T::audioEqualizer]={num("bass_db","低频 100 Hz (dB)",0,-12,12),num("mid_db","中频 1 kHz (dB)",0,-12,12),num("treble_db","高频 8 kHz (dB)",0,-12,12)};
        s[T::plugin]={};
        s[T::mediaCompress]={choice("level","压缩程度","balanced",{"light","balanced","strong"})};
        s[T::metadataStrip]={flag("keep_chapters","保留章节"),flag("remove_cover","移除封面")};
        for(auto t : {T::mediaConvert,T::mediaScale,T::mediaCrop,T::mediaRotate,T::mediaColor,T::mediaSharpen,T::mediaOverlay}) s[t]={};
        return s;
    }(); return result;
}
}

bool NodeFormSchema::hasForm(T type) {return schemas().contains(type);}
std::vector<FormField> NodeFormSchema::fields(const model::PipelineNode& node, const SourceMediaMetadata& source) {
    if(!hasForm(node.type)) return {};
    auto t=node.type;
    Fields result;
    if(node.isGenericMedia()) {
        auto media=choice("media_type","媒体类型（必选）","",{}); media.required=true;
        for(auto k:model::PipelineNode::genericSupportedKinds().at(t)) media.options<<QString::fromStdString(model::mediaTypeName(k));
        result.push_back(media);
        const auto kind=node.mediaKind();
        if(!kind || !media.options.contains(QString::fromStdString(model::mediaTypeName(*kind)))) return result;
        const bool video=*kind==model::MediaType::video;
        if(t==T::mediaConvert) t=video?T::avProcess:(*kind==model::MediaType::image?T::imageConvert:T::audioConvert);
        else if(t==T::mediaScale) t=video?T::videoGeometry:T::imageScale;
        else if(t==T::mediaCrop) t=video?T::videoCrop:T::imageCrop;
        else if(t==T::mediaRotate) t=video?T::videoGeometry:T::imageRotate;
        else if(t==T::mediaColor) t=video?T::videoFilter:T::imageAdjust;
        else if(t==T::mediaSharpen) t=video?T::videoFilter:T::imageSharpen;
        else if(t==T::mediaOverlay) t=T::videoOverlay;
        const auto& allowed=model::PipelineNode::genericParamKeys().at(node.type).at(*kind);
        for(auto f:schemas().at(t)) if(allowed.contains(f.key)) result.push_back(std::move(f));
    } else result=schemas().at(t);
    // Time has no invented source ceiling. Actual bounds are checked separately.
    for (auto& f : result) {
        const bool timeField=(t==T::clip || t==T::extractAudio) && (f.key=="start_time" || f.key=="end_time");
        const bool frameTime=t==T::frame && (f.key=="time" || f.key=="range_start" || f.key=="range_end");
        if (timeField || frameTime || f.key=="fade_out_start" || f.key=="frame_number") f.maximum.reset();
        if ((timeField && f.key=="end_time") || (frameTime && f.key=="range_end")) {
            if (source.durationSeconds && std::isfinite(*source.durationSeconds) && *source.durationSeconds>=0)
                f.defaultValue=*source.durationSeconds;
        }
        if ((t==T::imageCrop || t==T::videoCrop) && f.key=="crop_w" && source.width && *source.width>0) f.defaultValue=*source.width;
        if ((t==T::imageCrop || t==T::videoCrop) && f.key=="crop_h" && source.height && *source.height>0) f.defaultValue=*source.height;
    }
    return result;
}

J NodeFormSchema::value(const model::PipelineNode& node,const FormField& field) {
    if(field.key.starts_with("values/")) {
        if(node.params.contains("values") && node.params["values"].is_object()) {const auto key=field.key.substr(7); if(node.params["values"].contains(key))return node.params["values"][key];}
        return field.defaultValue;
    }
    const auto it=node.params.find(field.key);
    if (it == node.params.end()) return field.defaultValue;
    if (node.type == T::imageChannelExtract && field.key == "extract_method" && *it == "gray") return "isolate";
    if (node.type == T::imageCompress && field.key == "output_format" && *it == "jpeg") return "jpg";
    if ((field.key == "target_w" || field.key == "target_h") && it->is_null()) return "";
    if (node.type == T::extractAudio && it->is_string()) {
        // Read older Qt documents without changing the graph or the frame node's range mode.
        if (field.key == "extract_mode" && *it == "range") return "clip";
        if (field.key == "start_time" || field.key == "end_time") {
            if (const auto seconds = audioTimestamp(jsonDisplayText(*it))) return *seconds;
        }
    }
    return *it;
}
QString jsonDisplayText(const J& value) {return value.is_string()?QString::fromStdString(value.get<std::string>()):QString::fromStdString(value.dump());}
QString NodeFormSchema::validate(const FormField& f,const J& value) {
    const auto display=jsonDisplayText(value);
    if(f.required && (value.is_null() || display.trimmed().isEmpty()))return QCoreApplication::translate("NodeFormSchema", "此项必填");
    if ((f.key=="target_w" || f.key=="target_h") && value=="") return {};
    if(f.kind==K::number || f.kind==K::integer) {
        if(!value.is_number())return QCoreApplication::translate("NodeFormSchema", "请输入有效数字");
        const auto n=value.get<double>();
        if(!std::isfinite(n) || (f.kind==K::integer && std::floor(n)!=n)) return QCoreApplication::translate("NodeFormSchema", "请输入有效整数");
        if((f.minimum&&n<*f.minimum)||(f.maximum&&n>*f.maximum)) return QCoreApplication::translate("NodeFormSchema", "范围：%1 ～ %2").arg(f.minimum.value_or(-INFINITY)).arg(f.maximum.value_or(INFINITY));
    }
    if(f.kind==K::choice && !f.options.contains(display))return f.required?QCoreApplication::translate("NodeFormSchema", "请选择有效选项"):QCoreApplication::translate("NodeFormSchema", "当前值不在可选范围内");
    if(f.kind==K::boolean && !value.is_boolean())return QCoreApplication::translate("NodeFormSchema", "需要布尔值");
    if(f.kind==K::checklist && !value.is_array())return QCoreApplication::translate("NodeFormSchema", "需要选项数组");
    if((f.key=="font_color" || f.key=="outline_color") && !QRegularExpression(QStringLiteral("^#[0-9A-Fa-f]{6}$")).match(display).hasMatch()) return QCoreApplication::translate("NodeFormSchema", "颜色格式：#RRGGBB");
    return {};
}

QString NodeFormSchema::validateContext(const model::PipelineNode& node, const FormField& field,
                                        const SourceMediaMetadata& source,
                                        const std::optional<QList<qint64>>& containerNumbers) {
    const auto fields=NodeFormSchema::fields(node,source);
    auto get=[&](const std::string& key) -> J {
        const auto i=std::find_if(fields.begin(),fields.end(),[&](const auto& f){return f.key==key;});
        return i==fields.end()?J():value(node,*i);
    };
    const auto v=value(node,field);
    if (field.key=="scale_mode" && v=="absolute" && !get("target_w").is_number() && !get("target_h").is_number())
        return QCoreApplication::translate("NodeFormSchema", "请至少填写目标宽度或高度");
    if (field.key=="manual_order" && (node.type==T::concatMedia || node.type==T::imageToVideo) && get("order_mode")=="manual") {
        if (!v.is_string() || jsonDisplayText(v).trimmed().isEmpty()) return QCoreApplication::translate("NodeFormSchema", "请输入编号（英文逗号分隔）");
        std::set<qint64> seen;
        QStringList errors;
        for (const auto& part : jsonDisplayText(v).split(',')) {
            bool ok=false; const auto number=part.trimmed().toLongLong(&ok);
            if (!ok) return QCoreApplication::translate("NodeFormSchema", "包含无效数字：请用英文逗号分隔整数编号");
            if (!seen.insert(number).second) errors<<QCoreApplication::translate("NodeFormSchema", "编号重复：%1").arg(number);
        }
        if (containerNumbers) {
            std::set<qint64> actual;
            for (auto number : *containerNumbers) if (!actual.insert(number).second)
                return QCoreApplication::translate("NodeFormSchema", "容器编号上下文含重复编号：%1，无法校验完整顺序").arg(number);
            QStringList invalid,missing;
            for (auto n : seen) if (!actual.contains(n)) invalid<<QString::number(n);
            for (auto n : actual) if (!seen.contains(n)) missing<<QString::number(n);
            if (!invalid.isEmpty()) errors<<QCoreApplication::translate("NodeFormSchema", "无效编号：%1").arg(invalid.join(','));
            if (!missing.isEmpty()) errors<<QCoreApplication::translate("NodeFormSchema", "缺失编号：%1").arg(missing.join(','));
        }
        return errors.join(QStringLiteral("；"));
    }
    if (v.is_number() && std::isfinite(v.get<double>())) {
        const auto n=v.get<double>();
        const bool timeField=(node.type==T::clip || node.type==T::extractAudio) && (field.key=="start_time" || field.key=="end_time");
        const bool frameTime=node.type==T::frame && (field.key=="time" || field.key=="range_start" || field.key=="range_end");
        // A clip duration is a difference of timestamps (e.g. 0.3 - 0.1 rounds below 0.2).
        constexpr double durationToleranceSeconds = 1e-9;
        if ((timeField || frameTime) && source.durationSeconds && std::isfinite(*source.durationSeconds) &&
            *source.durationSeconds>=0 && n - *source.durationSeconds > durationToleranceSeconds)
            return QCoreApplication::translate("NodeFormSchema", "不得超过已知源时长 %1 秒").arg(*source.durationSeconds);
        if (field.key=="end_time" || field.key=="range_end") {
            const auto start=get(field.key=="end_time"?"start_time":"range_start");
            if (start.is_number() && n<=start.get<double>()) return QCoreApplication::translate("NodeFormSchema", "结束时间必须大于开始时间");
        }
        if (field.key=="frame_number" && source.frameCount && *source.frameCount>=0 && static_cast<long double>(n)>=*source.frameCount)
            return QCoreApplication::translate("NodeFormSchema", "参考帧编号从 0 开始，必须小于已知源帧数 %1").arg(*source.frameCount);
    }
    auto rectangleError=[&](const J& x,const J& y,const J& w,const J& h) -> QString {
        for (const auto* part : {&x,&y,&w,&h})
            if (!part->is_number() || !std::isfinite(part->get<double>())) return QCoreApplication::translate("NodeFormSchema", "裁剪矩形需要有效数字 x/y/w/h");
        const auto left=x.get<double>(),top=y.get<double>(),width=w.get<double>(),height=h.get<double>();
        if (left<0 || top<0 || width<=0 || height<=0) return QCoreApplication::translate("NodeFormSchema", "裁剪坐标须非负，宽高必须大于 0");
        if (source.width && *source.width>0 && (left>*source.width || width>*source.width-left))
            return QCoreApplication::translate("NodeFormSchema", "裁剪矩形超出已知源宽度 %1 px").arg(*source.width);
        if (source.height && *source.height>0 && (top>*source.height || height>*source.height-top))
            return QCoreApplication::translate("NodeFormSchema", "裁剪矩形超出已知源高度 %1 px").arg(*source.height);
        return {};
    };
    if (field.key=="crop_w" || field.key=="crop_x") {
        const auto x=get("crop_x"),w=get("crop_w");
        if (x.is_number() && w.is_number() && source.width && *source.width>0 &&
            x.get<double>()>=0 && w.get<double>()>0 && w.get<double>()>*source.width-x.get<double>())
            return QCoreApplication::translate("NodeFormSchema", "裁剪矩形超出已知源宽度 %1 px").arg(*source.width);
    }
    if (field.key=="crop_h" || field.key=="crop_y") {
        const auto y=get("crop_y"),h=get("crop_h");
        if (y.is_number() && h.is_number() && source.height && *source.height>0 &&
            y.get<double>()>=0 && h.get<double>()>0 && h.get<double>()>*source.height-y.get<double>())
            return QCoreApplication::translate("NodeFormSchema", "裁剪矩形超出已知源高度 %1 px").arg(*source.height);
    }
    if (field.key=="regions") {
        if (!v.is_array()) return QCoreApplication::translate("NodeFormSchema", "移除区域需要 JSON 数组，每项含 x/y/w/h");
        for (std::size_t i=0;i<v.size();++i) {
            const auto& r=v[i];
            if (!r.is_object()) return QCoreApplication::translate("NodeFormSchema", "区域 %1 必须是 x/y/w/h 对象").arg(i+1);
            const auto message=rectangleError(r.value("x",J()),r.value("y",J()),r.value("w",J()),r.value("h",J()));
            if (!message.isEmpty()) return QCoreApplication::translate("NodeFormSchema", "区域 %1：%2").arg(i+1).arg(message);
        }
    }
    return {};
}

std::vector<FormField> NodeFormSchema::pluginFields(const J& definitions) {
    Fields result; std::set<std::string> keys;
    if(!definitions.is_array() || definitions.size()>64)return result;
    for(const auto& item:definitions) {
        if(!item.is_object() || !item.contains("key") || !item["key"].is_string())continue;
        const auto key=item["key"].get<std::string>(); if(key.empty()||!keys.insert(key).second)continue;
        auto f=text(("values/"+key).c_str(),key.c_str());
        if(item.contains("label")) {
            auto label=item["label"]; if(label.is_object()) {if(label.contains("zh"))label=label["zh"];else if(label.contains("en"))label=label["en"];}
            if(label.is_string())f.label=jsonDisplayText(label);
        }
        if(item.contains("type")&&!item["type"].is_string())return {};
        const auto type=item.value("type",std::string("text"));
        if(type=="number"||type=="slider")f.kind=K::number;
        else if(type=="integer")f.kind=K::integer;
        else if(type=="bool"||type=="boolean")f.kind=K::boolean;
        else if(type=="select"||type=="choice")f.kind=K::choice;
        else if(type=="file"||type=="path")f.kind=K::file;
        else if(type=="directory")f.kind=K::directory;
        else if(type!="text"&&type!="string"&&type!="color")continue;
        if(item.contains("default"))f.defaultValue=item["default"];
        if(item.contains("min")&&item["min"].is_number())f.minimum=item["min"].get<double>();
        if(item.contains("max")&&item["max"].is_number())f.maximum=item["max"].get<double>();
        if(item.contains("required")&&item["required"].is_boolean())f.required=item["required"].get<bool>();
        if(item.contains("options")&&item["options"].is_array())for(const auto& o:item["options"]) {if(o.is_string()||o.is_number())f.options<<jsonDisplayText(o);else if(o.is_object()&&o.contains("value"))f.options<<jsonDisplayText(o["value"]);}
        result.push_back(std::move(f));
    }
    return result;
}

QString outputPathPreview(const J& p,const QString& sourcePath,const QString& defaultDirectory) {
    auto get=[&](const char* key,const QString& fallback){const auto i=p.find(key);return i!=p.end()&&i->is_string()?jsonDisplayText(*i):fallback;};
    const QFileInfo source(sourcePath);
    auto name=source.completeBaseName(); if(name.isEmpty())name=QCoreApplication::translate("NodeFormSchema", "源文件");
    auto extension=get("format","keep"); if(extension=="keep")extension=source.suffix();
    const auto mode=get("naming_mode","keep"); const auto value=get("naming_value","_processed");
    if(mode=="suffix")name+=value;
    else if(mode=="custom"&&!value.trimmed().isEmpty()) {
        name=QFileInfo(value.trimmed()).fileName();
        if(name.contains('.'))extension.clear();
    }
    if(!extension.isEmpty())name+='.'+extension;
    auto dir=get("output_dir",{}); if(dir.isEmpty())dir=defaultDirectory;
    if(dir.isEmpty())dir=sourcePath.isEmpty()?QCoreApplication::translate("NodeFormSchema", "（源文件目录）"):source.path();
    return QDir::cleanPath(QDir(dir).filePath(name));
}
} // namespace ffmpegpp::widgets
