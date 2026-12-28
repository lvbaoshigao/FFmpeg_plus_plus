#include "model.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <iomanip>
#include <limits>
#include <random>
#include <sstream>
#include <stdexcept>

namespace ffmpegpp::model {
namespace {
using TypeName = std::pair<PipelineStepType, const char*>;
constexpr TypeName kPipelineTypes[] = {
    {PipelineStepType::start,"start"},{PipelineStepType::avProcess,"avProcess"},{PipelineStepType::subtitle,"subtitle"},
    {PipelineStepType::clip,"clip"},{PipelineStepType::frame,"frame"},{PipelineStepType::speed,"speed"},
    {PipelineStepType::imageConvert,"imageConvert"},{PipelineStepType::audioConvert,"audioConvert"},
    {PipelineStepType::audioQuality,"audioQuality"},{PipelineStepType::audioSpeed,"audioSpeed"},
    {PipelineStepType::audioVolume,"audioVolume"},{PipelineStepType::audioCompressor,"audioCompressor"},
    {PipelineStepType::audioMetadata,"audioMetadata"},{PipelineStepType::extractAudio,"extractAudio"},
    {PipelineStepType::concatMedia,"concatMedia"},{PipelineStepType::imageToVideo,"imageToVideo"},
    {PipelineStepType::imageCrop,"imageCrop"},{PipelineStepType::imageRotate,"imageRotate"},
    {PipelineStepType::imageScale,"imageScale"},{PipelineStepType::imageBrightness,"imageBrightness"},
    {PipelineStepType::imageNoise,"imageNoise"},{PipelineStepType::imageSharpen,"imageSharpen"},
    {PipelineStepType::imageDenoise,"imageDenoise"},{PipelineStepType::imageChannelExtract,"imageChannelExtract"},
    {PipelineStepType::videoCrop,"videoCrop"},{PipelineStepType::videoFilter,"videoFilter"},
    {PipelineStepType::videoGeometry,"videoGeometry"},{PipelineStepType::videoOverlay,"videoOverlay"},
    {PipelineStepType::audioFade,"audioFade"},{PipelineStepType::imageAdjust,"imageAdjust"},
    {PipelineStepType::mediaConvert,"mediaConvert"},{PipelineStepType::mediaScale,"mediaScale"},
    {PipelineStepType::mediaCrop,"mediaCrop"},{PipelineStepType::mediaRotate,"mediaRotate"},
    {PipelineStepType::mediaColor,"mediaColor"},{PipelineStepType::mediaSharpen,"mediaSharpen"},
    {PipelineStepType::mediaOverlay,"mediaOverlay"},{PipelineStepType::output,"output"},
    {PipelineStepType::imageCompress,"imageCompress"},{PipelineStepType::audioNormalize,"audioNormalize"},
    {PipelineStepType::audioNoiseGate,"audioNoiseGate"},{PipelineStepType::videoFrameRate,"videoFrameRate"},
    {PipelineStepType::metadataStrip,"metadataStrip"},{PipelineStepType::audioDenoise,"audioDenoise"},
    {PipelineStepType::audioSilenceTrim,"audioSilenceTrim"},{PipelineStepType::videoDeinterlace,"videoDeinterlace"},
    {PipelineStepType::unknown,"unknown"},{PipelineStepType::audioSpectrum,"audioSpectrum"},
    {PipelineStepType::audioWaveform,"audioWaveform"},{PipelineStepType::audioReverse,"audioReverse"},
    {PipelineStepType::videoReverse,"videoReverse"},{PipelineStepType::audioEqualizer,"audioEqualizer"},
    {PipelineStepType::videoFade,"videoFade"},{PipelineStepType::plugin,"plugin"},
    {PipelineStepType::mediaCompress,"mediaCompress"}
};
constexpr std::pair<LogicGateType,const char*> kGateTypes[] = {
    {LogicGateType::and_,"and"},{LogicGateType::or_,"or"},{LogicGateType::not_,"not"},
    {LogicGateType::nand_,"nand"},{LogicGateType::nor_,"nor"},{LogicGateType::xor_,"xor"},
    {LogicGateType::xnor_,"xnor"},{LogicGateType::const1,"const1"},{LogicGateType::const0,"const0"},
    {LogicGateType::timeTrigger,"timeTrigger"},{LogicGateType::random,"random"},
    {LogicGateType::filenameMatch,"filenameMatch"},{LogicGateType::extensionMatch,"extensionMatch"}
};
constexpr std::pair<LogicBlockType,const char*> kBlockTypes[] = {
    {LogicBlockType::group,"group"},{LogicBlockType::loop,"loop"},
    {LogicBlockType::selectiveLoop,"selectiveLoop"},{LogicBlockType::condition,"condition"},
    {LogicBlockType::unknown,"unknown"}
};

[[noreturn]] void formatError(const std::string& message) { throw std::invalid_argument(message); }
const Json& required(const Json& j, const char* key) {
    if (!j.is_object() || !j.contains(key)) formatError(std::string(key) + " is required");
    return j.at(key);
}
std::string requiredString(const Json& j, const char* key) {
    const Json& v = required(j,key);
    if (!v.is_string() || v.get_ref<const std::string&>().empty()) formatError(std::string(key) + " must be a non-empty string");
    return v.get<std::string>();
}
std::optional<std::string> optionalString(const Json& j, const char* key) {
    if (!j.contains(key)) return std::nullopt;
    if (!j.at(key).is_string()) formatError(std::string(key) + " must be a string");
    return j.at(key).get<std::string>();
}
double numberField(const Json& j, const char* key, double fallback) {
    if (!j.contains(key)) return fallback;
    const Json& v = j.at(key);
    if (!v.is_number()) formatError(std::string(key) + " must be a finite number");
    const double d = v.get<double>();
    if (!std::isfinite(d)) formatError(std::string(key) + " must be a finite number");
    return d;
}
Json objectField(const Json& j, const char* key) {
    if (!j.contains(key)) return Json::object();
    if (!j.at(key).is_object()) formatError(std::string(key) + " must be an object with string keys");
    return PipelineNode::deepCopyMap(j.at(key));
}
Json collectExtraFields(const Json& j, std::initializer_list<const char*> known) {
    Json result = Json::object();
    if (!j.is_object()) formatError("record must be an object");
    for (auto it=j.begin(); it!=j.end(); ++it) {
        bool recognized = false;
        for (const char* key : known) if (it.key() == key) { recognized=true; break; }
        if (!recognized) result[it.key()] = PipelineNode::deepCopyJson(it.value());
    }
    return result;
}
std::vector<Json> listField(const Json& j, const char* key) {
    if (!j.contains(key)) return {};
    const Json& v=j.at(key);
    if (!v.is_array()) formatError(std::string(key) + " must be an array");
    return std::vector<Json>(v.begin(),v.end());
}
std::string newUuid() {
    static thread_local std::mt19937_64 rng(std::random_device{}());
    std::array<unsigned char,16> bytes{};
    for (auto& b : bytes) b=static_cast<unsigned char>(rng() & 0xff);
    bytes[6]=static_cast<unsigned char>((bytes[6]&0x0f)|0x40);
    bytes[8]=static_cast<unsigned char>((bytes[8]&0x3f)|0x80);
    std::ostringstream out; out<<std::hex<<std::setfill('0');
    for (std::size_t i=0;i<bytes.size();++i) {
        out<<std::setw(2)<<static_cast<unsigned>(bytes[i]);
        if (i==3||i==5||i==7||i==9) out<<'-';
    }
    return out.str();
}
RawTypeId readRawTypeId(const Json& j) {
    if (j.is_string()) return j.get<std::string>();
    if (j.is_number_unsigned()) return j.get<std::uint64_t>();
    if (j.is_number_integer()) return j.get<std::int64_t>();
    formatError("type_id must be an integer or exact string, never a floating-point number");
}
Json writeRawTypeId(const RawTypeId& id) {
    return std::visit([](const auto& v)->Json { return Json(v); },id);
}
Json cloneParams(const Json& source) {
    if (!source.is_object()) formatError("params must be an object with string keys");
    return PipelineNode::deepCopyMap(source);
}
std::set<MediaType> setOf(std::initializer_list<MediaType> values) { return {values}; }

} // namespace

std::string mediaTypeName(MediaType type) {
    switch(type) { case MediaType::video:return "video"; case MediaType::image:return "image"; case MediaType::audio:return "audio"; }
    return "video";
}
std::optional<MediaType> mediaTypeFromName(std::string_view name) {
    if(name=="video") return MediaType::video; if(name=="image") return MediaType::image; if(name=="audio") return MediaType::audio; return std::nullopt;
}
MediaType detectMediaType(std::string_view filepath) {
    const auto dot=filepath.rfind('.');
    std::string extension(filepath.substr(dot==std::string_view::npos ? 0 : dot+1));
    std::transform(extension.begin(),extension.end(),extension.begin(),[](unsigned char ch){return static_cast<char>(std::tolower(ch));});
    static const std::set<std::string> imageExtensions{"png","jpg","jpeg","bmp","webp","tiff","tif"};
    static const std::set<std::string> audioExtensions{"mp3","wav","flac","aac","m4a","ogg","opus","wma","ac3"};
    if(imageExtensions.contains(extension)) return MediaType::image;
    if(audioExtensions.contains(extension)) return MediaType::audio;
    return MediaType::video;
}
std::string pipelineTypeName(PipelineStepType type) { for(auto [t,n]:kPipelineTypes) if(t==type) return n; return "unknown"; }
std::optional<PipelineStepType> pipelineTypeFromName(std::string_view name) { for(auto [t,n]:kPipelineTypes) if(name==n) return t; return std::nullopt; }
std::string logicGateName(LogicGateType type) { for(auto [t,n]:kGateTypes) if(t==type) return n; return "and"; }
std::optional<LogicGateType> logicGateFromName(std::string_view name) { for(auto [t,n]:kGateTypes) if(name==n) return t; return std::nullopt; }
int logicGateInputCount(LogicGateType type) {
    switch(type) {
    case LogicGateType::const1: case LogicGateType::const0: case LogicGateType::timeTrigger:
    case LogicGateType::random: case LogicGateType::filenameMatch: case LogicGateType::extensionMatch: return 0;
    case LogicGateType::not_: return 1;
    default: return 2;
    }
}
std::string logicBlockTypeName(LogicBlockType type) { for(auto [t,n]:kBlockTypes) if(t==type) return n; return "unknown"; }
std::optional<LogicBlockType> logicBlockTypeFromName(std::string_view name) { for(auto [t,n]:kBlockTypes) if(name==n) return t; return std::nullopt; }

PipelineNode::PipelineNode(std::string nodeId, PipelineStepType nodeType, Json nodeParams, double nodeX, double nodeY,
                           std::optional<std::string> gate, std::optional<std::int64_t> legacyTypeId,
                           std::optional<RawTypeId> rawId, std::optional<std::string> unknownName, Json extras)
    : id(std::move(nodeId)), type(nodeType), params(cloneParams(nodeParams)), x(nodeX), y(nodeY), gateType(std::move(gate)),
      unknownTypeId(legacyTypeId), rawTypeId(std::move(rawId)), unknownTypeName(std::move(unknownName)),
      extraFields(deepCopyMap(extras)) {
    if (type==PipelineStepType::mediaCompress && !params.contains("level")) params["level"]="balanced";
}
Json PipelineNode::deepCopyJson(const Json& value) {
    if(value.is_object()) {
        for(auto it=value.begin();it!=value.end();++it) {
            if(it.key().empty() && it.key().data()==nullptr) formatError("object keys must be strings");
            (void)deepCopyJson(it.value());
        }
    } else if(value.is_array()) for(const auto& v:value) (void)deepCopyJson(v);
    return value;
}
Json PipelineNode::deepCopyMap(const Json& value) {
    if(!value.is_object()) formatError("object keys must be strings");
    return deepCopyJson(value);
}
PipelineNode PipelineNode::copy(std::optional<std::string> newId) const {
    return PipelineNode(newId.value_or(newUuid()),type,params,x,y,gateType,unknownTypeId,rawTypeId,unknownTypeName,extraFields);
}
PipelineNode PipelineNode::deepCopy() const { return copy(id); }
bool PipelineNode::isGate() const { return type!=PipelineStepType::plugin && gateType.has_value(); }
bool PipelineNode::hasGateInput() const { auto g=gateType?logicGateFromName(*gateType):std::nullopt; return isGate()&&g&&logicGateInputCount(*g)>0; }
bool PipelineNode::hasGateOutput() const { return isGate(); }
namespace {
const Json* pluginSnapshot(const Json& params) {
    if (!params.is_object() || !params.contains("_plugin") || !params.at("_plugin").is_object()) return nullptr;
    const auto& envelope=params.at("_plugin");
    if (!envelope.contains("snapshot") || !envelope.at("snapshot").is_object()) return nullptr;
    return &envelope.at("snapshot");
}
bool pluginLogic(const Json& params) {
    const auto* snapshot=pluginSnapshot(params);
    return snapshot && snapshot->contains("IsLogic") && snapshot->at("IsLogic").is_boolean() && snapshot->at("IsLogic").get<bool>();
}
bool pluginPortCountIsOne(const Json& params, const char* port) {
    const auto* snapshot=pluginSnapshot(params);
    if (!snapshot || !snapshot->contains("IO") || !snapshot->at("IO").is_object()) return false;
    const auto& io=snapshot->at("IO");
    return io.contains(port) && io.at(port).is_number_integer() && io.at(port).get<int>()==1;
}
}
bool PipelineNode::hasControlInput() const { return !isGate()&&type!=PipelineStepType::start&&(type!=PipelineStepType::plugin||pluginLogic(params)); }
bool PipelineNode::hasControlOutput() const { return !isGate()&&type!=PipelineStepType::start&&(type!=PipelineStepType::plugin||pluginLogic(params)); }
bool PipelineNode::hasInput() const { return !isGate()&&type!=PipelineStepType::start&&(type!=PipelineStepType::plugin||pluginPortCountIsOne(params,"inputs")); }
bool PipelineNode::hasOutput() const { return !isGate()&&type!=PipelineStepType::output&&(type!=PipelineStepType::plugin||pluginPortCountIsOne(params,"outputs")); }
bool PipelineNode::isGenericMedia() const { return genericMediaTypes().contains(type); }
std::optional<MediaType> PipelineNode::mediaKind() const {
    if(!isGenericMedia()||!params.contains(mediaTypeParamKey.data())||!params.at(mediaTypeParamKey.data()).is_string()) return std::nullopt;
    return mediaTypeFromName(params.at(mediaTypeParamKey.data()).get<std::string>());
}
void PipelineNode::adoptGenericMediaType(MediaType kind) { if(isGenericMedia()&&!mediaKind()) params[mediaTypeParamKey.data()]=mediaTypeName(kind); }
void PipelineNode::setGenericMediaType(MediaType kind) {
    if(!isGenericMedia()) return;
    params[mediaTypeParamKey.data()]=mediaTypeName(kind);
    const auto typeIt=genericParamKeys().find(type);
    std::set<std::string> allowed;
    std::set<std::string> known;
    if(typeIt!=genericParamKeys().end()) {
        const auto current=typeIt->second.find(kind);
        if(current!=typeIt->second.end()) allowed=current->second;
        for(const auto& [media, keys]:typeIt->second) {
            (void)media;
            known.insert(keys.begin(), keys.end());
        }
    }
    static const std::set<std::string> reserved{"node_name","node_color","container_file_select","container_selected_indices"};
    // Remove only recognised processing keys that belong to another media
    // form. Unknown vendor extensions and annotation fields remain round-trip safe.
    for(auto it=params.begin();it!=params.end();) {
        if(known.contains(it.key()) && !allowed.contains(it.key()) && !reserved.contains(it.key())) it=params.erase(it); else ++it;
    }
}
const std::set<PipelineStepType>& PipelineNode::genericMediaTypes() {
    static const std::set<PipelineStepType> value{PipelineStepType::metadataStrip,PipelineStepType::mediaCompress,PipelineStepType::mediaConvert,
        PipelineStepType::mediaScale,PipelineStepType::mediaCrop,PipelineStepType::mediaRotate,PipelineStepType::mediaColor,PipelineStepType::mediaSharpen,PipelineStepType::mediaOverlay}; return value;
}
const std::map<PipelineStepType,std::vector<MediaType>>& PipelineNode::genericSupportedKinds() {
    static const std::map<PipelineStepType,std::vector<MediaType>> value{
        {PipelineStepType::mediaCompress,{MediaType::video,MediaType::audio,MediaType::image}},
        {PipelineStepType::metadataStrip,{MediaType::video,MediaType::image,MediaType::audio}},
        {PipelineStepType::mediaConvert,{MediaType::video,MediaType::image,MediaType::audio}},
        {PipelineStepType::mediaScale,{MediaType::video,MediaType::image}},
        {PipelineStepType::mediaCrop,{MediaType::video,MediaType::image}},
        {PipelineStepType::mediaRotate,{MediaType::video,MediaType::image}},
        {PipelineStepType::mediaColor,{MediaType::video,MediaType::image}},
        {PipelineStepType::mediaSharpen,{MediaType::video,MediaType::image}},
        {PipelineStepType::mediaOverlay,{MediaType::video}}}; return value;
}
const std::map<PipelineStepType,std::map<MediaType,std::set<std::string>>>& PipelineNode::genericParamKeys() {
    using K=std::set<std::string>; using M=MediaType; using T=PipelineStepType;
    static const std::map<T,std::map<M,K>> value{
      {T::mediaCompress,{{M::video,{"level"}},{M::audio,{"level"}},{M::image,{"level"}}}},
      {T::metadataStrip,{{M::video,{"keep_chapters"}},{M::image,{}},{M::audio,{"remove_cover"}}}},
      {T::mediaConvert,{{M::video,{"video_codec","audio_codec","preset","gpu","resolution","resolution_w","resolution_h","rate_mode","crf","video_bitrate","vf_filters","af_filters","overwrite","sample_rate","pix_fmt","fps","fps_value","audio_bitrate","audio_bitrate_mode","audio_channels"}},
        {M::image,{"output_format","quality"}},{M::audio,{"audio_codec","output_format"}}}},
      {T::mediaScale,{{M::video,{"scale_mode","scale_width","scale_height","scale_percent","flip","rotate"}},
        {M::image,{"scale_mode","scale_factor","random_min","random_max","target_w","target_h","fit"}}}},
      {T::mediaCrop,{{M::video,{"crop_w","crop_h","crop_x","crop_y"}},{M::image,{"crop_w","crop_h","crop_x","crop_y"}}}},
      {T::mediaRotate,{{M::video,{"scale_mode","scale_width","scale_height","scale_percent","flip","rotate"}},
        {M::image,{"rotate_mode","angle","random_min","random_max"}}}},
      {T::mediaColor,{{M::video,{"presets","eq_brightness","eq_contrast","eq_saturation","eq_gamma","hue_degrees","vignette_angle","denoise_strength","unsharp_amount"}},
        {M::image,{"saturation","gamma","contrast"}}}},
      {T::mediaSharpen,{{M::video,{"presets","eq_brightness","eq_contrast","eq_saturation","eq_gamma","hue_degrees","vignette_angle","denoise_strength","unsharp_amount"}},
        {M::image,{"sharpen_mode","sharpen_strength","random_min","random_max"}}}},
      {T::mediaOverlay,{{M::video,{"overlay_path","position","opacity","margin","overlay_scale"}}}}
    }; return value;
}
std::set<MediaType> PipelineNode::inputTypes() const {
    if(isGenericMedia()) { auto k=mediaKind(); return k?setOf({*k}):std::set<MediaType>{}; }
    switch(type) {
    case PipelineStepType::start:return {};
    case PipelineStepType::avProcess: case PipelineStepType::subtitle: case PipelineStepType::clip: case PipelineStepType::frame: case PipelineStepType::speed: case PipelineStepType::extractAudio: case PipelineStepType::videoCrop: case PipelineStepType::videoFilter: case PipelineStepType::videoGeometry: case PipelineStepType::videoOverlay: case PipelineStepType::videoFrameRate: case PipelineStepType::videoDeinterlace: case PipelineStepType::videoReverse: case PipelineStepType::videoFade:return setOf({MediaType::video});
    case PipelineStepType::imageConvert: case PipelineStepType::imageToVideo: case PipelineStepType::imageCrop: case PipelineStepType::imageRotate: case PipelineStepType::imageScale: case PipelineStepType::imageBrightness: case PipelineStepType::imageNoise: case PipelineStepType::imageSharpen: case PipelineStepType::imageDenoise: case PipelineStepType::imageChannelExtract: case PipelineStepType::imageCompress: case PipelineStepType::imageAdjust:return setOf({MediaType::image});
    case PipelineStepType::audioConvert: case PipelineStepType::audioQuality: case PipelineStepType::audioSpeed: case PipelineStepType::audioVolume: case PipelineStepType::audioCompressor: case PipelineStepType::audioMetadata: case PipelineStepType::audioFade: case PipelineStepType::audioNormalize: case PipelineStepType::audioNoiseGate: case PipelineStepType::audioDenoise: case PipelineStepType::audioSilenceTrim: case PipelineStepType::audioSpectrum: case PipelineStepType::audioWaveform: case PipelineStepType::audioReverse: case PipelineStepType::audioEqualizer:return setOf({MediaType::audio});
    case PipelineStepType::concatMedia:return setOf({MediaType::video,MediaType::audio});
    case PipelineStepType::output:return setOf({MediaType::video,MediaType::image,MediaType::audio});
    case PipelineStepType::plugin: {
        std::set<MediaType> result;
        const auto* snapshot=pluginSnapshot(params);
        if(snapshot&&snapshot->contains("input_types")&&snapshot->at("input_types").is_array())
            for(const auto& v:snapshot->at("input_types")) if(v.is_string()) { auto kind=mediaTypeFromName(v.get<std::string>()); if(kind)result.insert(*kind); }
        return result;
    }
    case PipelineStepType::unknown:return {};
    default:return {};
    }
}
std::optional<MediaType> PipelineNode::outputType() const {
    if(isGenericMedia()) return mediaKind();
    switch(type) {
    case PipelineStepType::plugin: {
        const auto* snapshot=pluginSnapshot(params);
        if(snapshot&&snapshot->contains("output_type")&&snapshot->at("output_type").is_string()) return mediaTypeFromName(snapshot->at("output_type").get<std::string>());
        return std::nullopt;
    }
    case PipelineStepType::start: { if(params.contains("file_media_type")&&params.at("file_media_type").is_string()) { auto kind=mediaTypeFromName(params.at("file_media_type").get<std::string>()); if(kind)return kind; } return MediaType::video; }
    case PipelineStepType::avProcess: case PipelineStepType::subtitle: case PipelineStepType::clip: case PipelineStepType::speed: case PipelineStepType::concatMedia: case PipelineStepType::imageToVideo: case PipelineStepType::videoCrop: case PipelineStepType::videoFilter: case PipelineStepType::videoGeometry: case PipelineStepType::videoOverlay: case PipelineStepType::videoFrameRate: case PipelineStepType::videoDeinterlace: case PipelineStepType::videoReverse: case PipelineStepType::videoFade:return MediaType::video;
    case PipelineStepType::frame: case PipelineStepType::imageConvert: case PipelineStepType::imageCrop: case PipelineStepType::imageRotate: case PipelineStepType::imageScale: case PipelineStepType::imageBrightness: case PipelineStepType::imageNoise: case PipelineStepType::imageSharpen: case PipelineStepType::imageDenoise: case PipelineStepType::imageChannelExtract: case PipelineStepType::imageCompress: case PipelineStepType::audioSpectrum: case PipelineStepType::audioWaveform: case PipelineStepType::imageAdjust:return MediaType::image;
    case PipelineStepType::audioConvert: case PipelineStepType::audioQuality: case PipelineStepType::audioSpeed: case PipelineStepType::audioVolume: case PipelineStepType::audioCompressor: case PipelineStepType::audioMetadata: case PipelineStepType::extractAudio: case PipelineStepType::audioFade: case PipelineStepType::audioNormalize: case PipelineStepType::audioNoiseGate: case PipelineStepType::audioDenoise: case PipelineStepType::audioSilenceTrim: case PipelineStepType::audioReverse: case PipelineStepType::audioEqualizer:return MediaType::audio;
    default:return std::nullopt;
    }
}
Json PipelineNode::toJson() const {
    Json result=deepCopyMap(extraFields); result["id"]=id; result["type"]=(type==PipelineStepType::unknown&&unknownTypeName)?*unknownTypeName:pipelineTypeName(type);
    result["params"]=deepCopyMap(params); result["x"]=x; result["y"]=y;
    if(gateType) result["gate"]=*gateType;
    if(rawTypeId) result["type_id"]=writeRawTypeId(*rawTypeId); else if(unknownTypeId) result["type_id"]=*unknownTypeId;
    return result;
}
PipelineNode PipelineNode::fromJson(const Json& j) {
    if(!j.is_object())formatError("nodes[] must be an object");
    const auto typeName=requiredString(j,"type"); const auto parsedType=pipelineTypeFromName(typeName);
    std::optional<RawTypeId> raw; std::optional<std::int64_t> legacy;
    if(j.contains("type_id")) {
        raw=readRawTypeId(j.at("type_id"));
        if(std::holds_alternative<std::int64_t>(*raw)) legacy=std::get<std::int64_t>(*raw);
        else if(std::holds_alternative<std::uint64_t>(*raw) && std::get<std::uint64_t>(*raw)<=static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max())) legacy=static_cast<std::int64_t>(std::get<std::uint64_t>(*raw));
    }
    auto gate=optionalString(j,"gate"); if(!gate)gate=optionalString(j,"gateType");
    return PipelineNode(requiredString(j,"id"),parsedType.value_or(PipelineStepType::unknown),objectField(j,"params"),numberField(j,"x",0),numberField(j,"y",0),gate,legacy,raw,
      parsedType?std::nullopt:std::optional<std::string>(typeName),collectExtraFields(j,{"id","type","params","x","y","gate","gateType","type_id"}));
}

Connection::Connection(std::string connectionId,std::string from,std::string to,std::string connectionKind,std::optional<std::string> sourcePort,std::optional<std::string> targetPort,std::optional<int> inputOrder,Json extras)
 :id(std::move(connectionId)),fromNodeId(std::move(from)),toNodeId(std::move(to)),kind(std::move(connectionKind)),fromPort(std::move(sourcePort)),toPort(std::move(targetPort)),order(inputOrder),extraFields(PipelineNode::deepCopyMap(extras)){}
Connection Connection::copy(std::optional<std::string> newId,std::optional<std::string> from,std::optional<std::string> to)const{return Connection(newId.value_or(newUuid()),from.value_or(fromNodeId),to.value_or(toNodeId),kind,fromPort,toPort,order,extraFields);}
Connection Connection::deepCopy()const{return copy(id);}
Json Connection::toJson()const{Json j=PipelineNode::deepCopyMap(extraFields);j["id"]=id;j["from"]=fromNodeId;j["to"]=toNodeId;if(kind!="data")j["kind"]=kind;if(fromPort)j["fromPort"]=*fromPort;if(toPort)j["toPort"]=*toPort;if(order)j["order"]=*order;return j;}
Connection Connection::fromJson(const Json& j){if(!j.is_object())formatError("connections[] must be an object");std::string kind="data";if(j.contains("kind"))kind=requiredString(j,"kind");auto port1=optionalString(j,"fromPort"),port2=optionalString(j,"toPort");std::optional<int> order;if(j.contains("order")){const auto& v=j.at("order");if(!v.is_number_integer() || (v.is_number_unsigned() ? v.get<std::uint64_t>()>static_cast<std::uint64_t>(std::numeric_limits<int>::max()) : (v.get<std::int64_t>()<0 || v.get<std::int64_t>()>std::numeric_limits<int>::max())))formatError("order must be a non-negative integer");order=v.get<int>();}return Connection(requiredString(j,"id"),requiredString(j,"from"),requiredString(j,"to"),kind,port1,port2,order,collectExtraFields(j,{"id","from","to","kind","fromPort","toPort","order"}));}

LogicBlock::LogicBlock(std::string blockId,LogicBlockType blockType,std::string blockName,std::vector<std::string> children,Json blockParams,double blockX,double blockY,double blockWidth,double blockHeight,std::optional<std::string> unknownName,Json extras)
 :id(std::move(blockId)),type(blockType),unknownTypeName(std::move(unknownName)),extraFields(PipelineNode::deepCopyMap(extras)),name(std::move(blockName)),childNodeIds(std::move(children)),params(cloneParams(blockParams)),x(blockX),y(blockY),width(blockWidth),height(blockHeight){}
LogicBlock LogicBlock::copy(std::optional<std::string> newId)const{return LogicBlock(newId.value_or(newUuid()),type,name,childNodeIds,params,x,y,width,height,unknownTypeName,extraFields);}
LogicBlock LogicBlock::deepCopy()const{return copy(id);}
Json LogicBlock::toJson()const{Json j=PipelineNode::deepCopyMap(extraFields);j["id"]=id;j["type"]=(type==LogicBlockType::unknown&&unknownTypeName)?*unknownTypeName:logicBlockTypeName(type);j["name"]=name;j["childNodeIds"]=childNodeIds;j["params"]=PipelineNode::deepCopyMap(params);j["x"]=x;j["y"]=y;j["width"]=width;j["height"]=height;return j;}
LogicBlock LogicBlock::fromJson(const Json& j){if(!j.is_object())formatError("logicBlocks[] must be an object");const auto tn=requiredString(j,"type");std::vector<std::string> children;for(const auto& value:listField(j,"childNodeIds")){if(!value.is_string()||value.get_ref<const std::string&>().empty())formatError("childNodeIds must contain non-empty strings");children.push_back(value.get<std::string>());}return LogicBlock(requiredString(j,"id"),logicBlockTypeFromName(tn).value_or(LogicBlockType::unknown),optionalString(j,"name").value_or(""),std::move(children),objectField(j,"params"),numberField(j,"x",0),numberField(j,"y",0),numberField(j,"width",200),numberField(j,"height",100),logicBlockTypeFromName(tn)?std::nullopt:std::optional<std::string>(tn),collectExtraFields(j,{"id","type","name","childNodeIds","params","x","y","width","height"}));}

PipelineGraph::PipelineGraph(std::vector<PipelineNode> graphNodes,std::vector<Connection> graphConnections,std::vector<LogicBlock> graphBlocks,Json extras,std::optional<std::string> id)
 :nodes(std::move(graphNodes)),connections(std::move(graphConnections)),logicBlocks(std::move(graphBlocks)),extraFields(PipelineNode::deepCopyMap(extras)),documentId(std::move(id)){}
PipelineGraph PipelineGraph::copy()const{
    std::map<std::string,std::string> ids;std::vector<PipelineNode> nn;nn.reserve(nodes.size());for(const auto& n:nodes){auto cp=n.copy();ids[n.id]=cp.id;nn.push_back(std::move(cp));}
    std::vector<Connection> cc;cc.reserve(connections.size());for(const auto& c:connections)cc.push_back(c.copy(std::nullopt,ids.contains(c.fromNodeId)?ids[c.fromNodeId]:c.fromNodeId,ids.contains(c.toNodeId)?ids[c.toNodeId]:c.toNodeId));
    std::vector<LogicBlock> bb;bb.reserve(logicBlocks.size());for(const auto& b:logicBlocks){auto cp=b.copy();for(auto& child:cp.childNodeIds)if(ids.contains(child))child=ids[child];
       if(b.type!=LogicBlockType::unknown&&cp.params.contains("selections")&&cp.params["selections"].is_array()) for(auto& selection:cp.params["selections"]) if(selection.is_object()&&selection.contains("nodeId")&&selection["nodeId"].is_string()){auto old=selection["nodeId"].get<std::string>();if(ids.contains(old))selection["nodeId"]=ids[old];}
       bb.push_back(std::move(cp));}
    Json metadata=PipelineNode::deepCopyMap(extraFields);std::optional<std::string> newDocumentId;if(documentId){newDocumentId=newUuid();metadata["documentId"]=*newDocumentId;}return PipelineGraph(std::move(nn),std::move(cc),std::move(bb),std::move(metadata),newDocumentId);
}
PipelineGraph PipelineGraph::deepCopy()const{std::vector<PipelineNode> nn;for(const auto& n:nodes)nn.push_back(n.deepCopy());std::vector<Connection> cc;for(const auto& c:connections)cc.push_back(c.deepCopy());std::vector<LogicBlock> bb;for(const auto& b:logicBlocks)bb.push_back(b.deepCopy());return PipelineGraph(std::move(nn),std::move(cc),std::move(bb),extraFields,documentId);}
PipelineGraph PipelineGraph::copyWith(std::optional<std::vector<PipelineNode>> n,std::optional<std::vector<Connection>> c,std::optional<std::vector<LogicBlock>> b,std::optional<Json> e)const{return PipelineGraph(n.value_or(nodes),c.value_or(connections),b.value_or(logicBlocks),e.value_or(extraFields),documentId);}
Json PipelineGraph::toJson()const{Json j=PipelineNode::deepCopyMap(extraFields);if(documentId)j["documentId"]=*documentId;j["nodes"]=Json::array();for(const auto& n:nodes)j["nodes"].push_back(n.toJson());j["connections"]=Json::array();for(const auto& c:connections)j["connections"].push_back(c.toJson());if(!logicBlocks.empty()){j["logicBlocks"]=Json::array();for(const auto& b:logicBlocks)j["logicBlocks"].push_back(b.toJson());}else j.erase("logicBlocks");return j;}
PipelineGraph PipelineGraph::fromJson(const Json& j){if(!j.is_object())formatError("graph must be an object");std::vector<PipelineNode> nn;for(const auto& v:listField(j,"nodes"))nn.push_back(PipelineNode::fromJson(v));std::vector<Connection> cc;for(const auto& v:listField(j,"connections"))cc.push_back(Connection::fromJson(v));std::vector<LogicBlock> bb;for(const auto& v:listField(j,"logicBlocks"))bb.push_back(LogicBlock::fromJson(v));auto doc=optionalString(j,"documentId");return PipelineGraph(std::move(nn),std::move(cc),std::move(bb),collectExtraFields(j,{"nodes","connections","logicBlocks","documentId"}),doc);}

namespace {
std::vector<NodeDescriptor> makeCatalog() {
    using T=PipelineStepType;using K=CatalogEntryKind;std::vector<NodeDescriptor> out;
    const std::pair<T,const char*> types[]={
      {T::start,"源文件"},{T::avProcess,"音视频处理"},{T::subtitle,"字幕烧录"},{T::clip,"片段截取"},{T::frame,"帧提取"},{T::speed,"变速"},
      {T::imageConvert,"图片转换"},{T::audioConvert,"音频转换"},{T::audioQuality,"音质调整"},{T::audioSpeed,"调整速度"},{T::audioVolume,"调整音量"},
      {T::audioCompressor,"压缩动态范围"},{T::audioMetadata,"元信息编辑"},{T::extractAudio,"提取音频"},{T::concatMedia,"合并媒体"},{T::imageToVideo,"图片合成视频"},
      {T::imageCrop,"图片裁剪"},{T::imageRotate,"图片旋转"},{T::imageScale,"图片缩放"},{T::imageBrightness,"亮度调节"},{T::imageNoise,"添加噪点"},
      {T::imageSharpen,"图片锐化"},{T::imageDenoise,"图片降噪"},{T::imageChannelExtract,"通道提取"},{T::videoCrop,"视频裁剪"},{T::videoFilter,"视频滤镜"},
      {T::videoGeometry,"画面变换"},{T::videoOverlay,"画面叠加"},{T::audioFade,"音频淡入淡出"},{T::imageAdjust,"图片调整"},{T::mediaConvert,"格式转换"},
      {T::mediaScale,"缩放"},{T::mediaCrop,"裁剪"},{T::mediaRotate,"旋转翻转"},{T::mediaColor,"色彩调整"},{T::mediaSharpen,"锐化降噪"},
      {T::mediaOverlay,"叠加"},{T::output,"输出"},{T::imageCompress,"图片压缩"},{T::audioNormalize,"响度标准化"},{T::audioNoiseGate,"音频噪声门"},
      {T::videoFrameRate,"帧率转换"},{T::metadataStrip,"元数据删除"},{T::audioDenoise,"音频降噪"},{T::audioSilenceTrim,"静音裁剪"},{T::videoDeinterlace,"视频去隔行"},
      {T::audioSpectrum,"音频频谱图"},{T::audioWaveform,"音频波形图"},{T::audioReverse,"音频倒放"},{T::videoReverse,"视频倒放"},{T::audioEqualizer,"音频均衡器"},
      {T::videoFade,"视频淡入淡出"},{T::plugin,"插件节点"},{T::mediaCompress,"体积压缩"}};
    for(auto [t,label]:types)out.push_back({pipelineTypeName(t),label,K::node,t,std::nullopt,std::nullopt});
    for(auto [g,name]:kGateTypes)out.push_back({std::string("gate:")+name,name,K::logicGate,std::nullopt,g,std::nullopt});
    for(auto [b,name]:kBlockTypes)if(b!=LogicBlockType::unknown)out.push_back({std::string("block:")+name,name,K::logicBlock,std::nullopt,std::nullopt,b});
    out.push_back({"container:concatMedia","合并媒体",K::container,PipelineStepType::concatMedia,std::nullopt,std::nullopt});
    out.push_back({"container:imageToVideo","图片合成视频",K::container,PipelineStepType::imageToVideo,std::nullopt,std::nullopt});
    out.push_back({"plugin:placeholder","插件节点",K::pluginPlaceholder,PipelineStepType::plugin,std::nullopt,std::nullopt});
    return out;
}
}
const std::vector<NodeDescriptor>& NodeCatalog::all(){static const auto value=makeCatalog();return value;}
const std::vector<NodeDescriptor>& NodeCatalog::builtInNodes(){static const auto value=[](){std::vector<NodeDescriptor> r;for(const auto& d:all())if(d.kind==CatalogEntryKind::node)r.push_back(d);return r;}();return value;}
const std::vector<NodeDescriptor>& NodeCatalog::logicGates(){static const auto value=[](){std::vector<NodeDescriptor> r;for(const auto& d:all())if(d.kind==CatalogEntryKind::logicGate)r.push_back(d);return r;}();return value;}
const std::vector<NodeDescriptor>& NodeCatalog::logicBlocks(){static const auto value=[](){std::vector<NodeDescriptor> r;for(const auto& d:all())if(d.kind==CatalogEntryKind::logicBlock)r.push_back(d);return r;}();return value;}
const NodeDescriptor* NodeCatalog::find(std::string_view id){const auto& values=all();auto it=std::find_if(values.begin(),values.end(),[&](const auto& item){return item.id==id;});return it==values.end()?nullptr:&*it;}
const NodeDescriptor* NodeCatalog::find(PipelineStepType type){const auto& values=all();auto it=std::find_if(values.begin(),values.end(),[&](const auto& item){return item.nodeType==type&&item.kind==CatalogEntryKind::node;});return it==values.end()?nullptr:&*it;}

} // namespace ffmpegpp::model
