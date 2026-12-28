#include "model.hpp"

#include <cassert>
#include <iostream>
#include <stdexcept>

using namespace ffmpegpp::model;

int main() {
    const Json golden = Json::parse(R"JSON({
      "documentId":"doc-128-safe", "schemaVersion":7, "futureRoot":{"enabled":true,"list":[1,{"x":"y"}]},
      "nodes":[
        {"id":"n-source","type":"start","params":{"file_media_type":"video"},"x":1.25,"y":2,"vendor":{"a":[1,2]}},
        {"id":"n-unknown","type":"futureNode","params":{"complex":{"deep":["keep",{"z":9}]}},"x":3,"y":4,"type_id":"340282366920938463463374607431768211455","opaque":false}
      ],
      "connections":[{"id":"edge","from":"n-source","to":"n-unknown","fromPort":"out","order":0,"extension":{"opaque":true}}],
      "logicBlocks":[{"id":"block","type":"loop","name":"Repeat","childNodeIds":["n-source","n-unknown"],"params":{"selections":[{"nodeId":"n-unknown","selected":true}]},"x":5,"y":6,"width":200,"height":100,"vendorBlock":"kept"}]
    })JSON");
    const auto graph=PipelineGraph::fromJson(golden);
    const auto roundTrip=graph.toJson();
    assert(roundTrip==golden);
    assert(graph.nodes.size()==2&&graph.connections.size()==1&&graph.logicBlocks.size()==1);
    assert(std::get<std::string>(*graph.nodes[1].rawTypeId)=="340282366920938463463374607431768211455");
    assert(graph.nodes[1].unknownTypeName=="futureNode");
    assert(graph.nodes[1].extraFields.at("opaque")==false);
    assert(graph.extraFields.at("futureRoot").at("list").size()==2);

    auto duplicate=graph.copy();
    assert(duplicate.nodes[0].id!=graph.nodes[0].id);
    assert(duplicate.nodes[1].id!=graph.nodes[1].id);
    assert(duplicate.connections[0].id!=graph.connections[0].id);
    assert(duplicate.connections[0].fromNodeId==duplicate.nodes[0].id);
    assert(duplicate.connections[0].toNodeId==duplicate.nodes[1].id);
    assert(duplicate.logicBlocks[0].childNodeIds[0]==duplicate.nodes[0].id);
    assert(duplicate.logicBlocks[0].childNodeIds[1]==duplicate.nodes[1].id);
    assert(duplicate.logicBlocks[0].params["selections"][0]["nodeId"]==duplicate.nodes[1].id);
    assert(duplicate.documentId&&duplicate.documentId!=graph.documentId);
    const auto snapshot=graph.deepCopy();
    assert(snapshot.nodes[0].id==graph.nodes[0].id);
    assert(snapshot.connections[0].id==graph.connections[0].id);
    assert(snapshot.documentId==graph.documentId);
    assert(snapshot.toJson()==golden);

    auto mutableSnapshot=graph.deepCopy();
    mutableSnapshot.nodes[1].params["complex"]["deep"][1]["z"]=10;
    mutableSnapshot.nodes[1].extraFields["opaque"]=true;
    assert(graph.nodes[1].params["complex"]["deep"][1]["z"]==9);
    assert(graph.nodes[1].extraFields["opaque"]==false);

    PipelineNode generic("g",PipelineStepType::mediaConvert,{{"media_type","image"},{"output_format","png"},{"crf",22},{"node_name","mine"}});
    assert(generic.isGenericMedia());
    assert(generic.mediaKind()==MediaType::image);
    generic.setGenericMediaType(MediaType::image);
    assert(generic.params.contains("output_format")&&!generic.params.contains("crf"));
    assert(generic.params.contains("node_name"));
    PipelineNode extensible("ext", PipelineStepType::mediaConvert, Json{
        {"media_type", "image"}, {"output_format", "png"}, {"node_name", "label"},
        {"node_color", "#123456"}, {"vendor_extension", {{"raw", Json::array({1, "keep"})}}}});
    extensible.setGenericMediaType(MediaType::video);
    assert(!extensible.params.contains("output_format"));
    assert(extensible.params["node_color"] == "#123456");
    assert(extensible.params["vendor_extension"]["raw"] == Json::array({1, "keep"}));
    assert(PipelineNode::fromJson(extensible.toJson()).toJson() == extensible.toJson());
    assert(PipelineNode::genericMediaTypes().size()==9);
    assert(PipelineNode::genericSupportedKinds().size()==9);
    assert(PipelineNode::genericParamKeys().size()==9);
    using KeySet=std::set<std::string>;
    const std::map<PipelineStepType,std::map<MediaType,KeySet>> expectedKeys{
      {PipelineStepType::mediaCompress,{{MediaType::video,{"level"}},{MediaType::audio,{"level"}},{MediaType::image,{"level"}}}},
      {PipelineStepType::metadataStrip,{{MediaType::video,{"keep_chapters"}},{MediaType::image,{}},{MediaType::audio,{"remove_cover"}}}},
      {PipelineStepType::mediaConvert,{{MediaType::video,{"video_codec","audio_codec","preset","gpu","resolution","resolution_w","resolution_h","rate_mode","crf","video_bitrate","vf_filters","af_filters","overwrite","sample_rate","pix_fmt","fps","fps_value","audio_bitrate","audio_bitrate_mode","audio_channels"}},
        {MediaType::image,{"output_format","quality"}},{MediaType::audio,{"audio_codec","output_format"}}}},
      {PipelineStepType::mediaScale,{{MediaType::video,{"scale_mode","scale_width","scale_height","scale_percent","flip","rotate"}},{MediaType::image,{"scale_mode","scale_factor","random_min","random_max","target_w","target_h","fit"}}}},
      {PipelineStepType::mediaCrop,{{MediaType::video,{"crop_w","crop_h","crop_x","crop_y"}},{MediaType::image,{"crop_w","crop_h","crop_x","crop_y"}}}},
      {PipelineStepType::mediaRotate,{{MediaType::video,{"scale_mode","scale_width","scale_height","scale_percent","flip","rotate"}},{MediaType::image,{"rotate_mode","angle","random_min","random_max"}}}},
      {PipelineStepType::mediaColor,{{MediaType::video,{"presets","eq_brightness","eq_contrast","eq_saturation","eq_gamma","hue_degrees","vignette_angle","denoise_strength","unsharp_amount"}},{MediaType::image,{"saturation","gamma","contrast"}}}},
      {PipelineStepType::mediaSharpen,{{MediaType::video,{"presets","eq_brightness","eq_contrast","eq_saturation","eq_gamma","hue_degrees","vignette_angle","denoise_strength","unsharp_amount"}},{MediaType::image,{"sharpen_mode","sharpen_strength","random_min","random_max"}}}},
      {PipelineStepType::mediaOverlay,{{MediaType::video,{"overlay_path","position","opacity","margin","overlay_scale"}}}}
    };
    assert(PipelineNode::genericParamKeys()==expectedKeys);
    const std::map<PipelineStepType,std::vector<MediaType>> expectedKinds{
      {PipelineStepType::mediaCompress,{MediaType::video,MediaType::audio,MediaType::image}},
      {PipelineStepType::metadataStrip,{MediaType::video,MediaType::image,MediaType::audio}},
      {PipelineStepType::mediaConvert,{MediaType::video,MediaType::image,MediaType::audio}},
      {PipelineStepType::mediaScale,{MediaType::video,MediaType::image}},
      {PipelineStepType::mediaCrop,{MediaType::video,MediaType::image}},
      {PipelineStepType::mediaRotate,{MediaType::video,MediaType::image}},
      {PipelineStepType::mediaColor,{MediaType::video,MediaType::image}},
      {PipelineStepType::mediaSharpen,{MediaType::video,MediaType::image}},
      {PipelineStepType::mediaOverlay,{MediaType::video}}
    };
    assert(PipelineNode::genericSupportedKinds()==expectedKinds);
    assert(PipelineNode::mediaTypeParamKey=="media_type");
    assert(mediaTypeName(MediaType::audio)=="audio");
    assert(detectMediaType("C:/video/PHOTO.JPEG")==MediaType::image);
    assert(detectMediaType("track.Mp3")==MediaType::audio);
    assert(detectMediaType("no-extension")==MediaType::video);
    const auto integerTypeId=PipelineNode::fromJson(Json::parse(R"({"id":"int","type":"future","type_id":7})"));
    assert(integerTypeId.unknownTypeId==7);

    PipelineNode imageToVideo("image-video",PipelineStepType::imageToVideo);
    assert(imageToVideo.inputTypes()==std::set<MediaType>({MediaType::image}));
    assert(imageToVideo.outputType()==MediaType::video);

    PipelineNode start("s",PipelineStepType::start,{{"file_media_type","image"}});
    PipelineNode gate("gate",PipelineStepType::unknown,Json::object(),0,0,"timeTrigger");
    assert(!start.hasInput()&&start.hasOutput()&&!start.hasControlInput());
    assert(gate.isGate()&&!gate.hasGateInput()&&gate.hasGateOutput());
    PipelineNode plugin("plugin",PipelineStepType::plugin,{{"_plugin",{{"snapshot",{{"IsLogic",true},{"IO",{{"inputs",1},{"outputs",1}}},{"input_types",{"audio","image"}},{"output_type","audio"}}}}}});
    assert(plugin.hasControlInput()&&plugin.hasControlOutput());
    assert(plugin.hasInput()&&plugin.hasOutput());
    assert(plugin.inputTypes()==std::set<MediaType>({MediaType::audio,MediaType::image}));
    assert(plugin.outputType()==MediaType::audio);
    assert(NodeCatalog::builtInNodes().size()==54);
    assert(NodeCatalog::logicGates().size()==13);
    assert(NodeCatalog::logicBlocks().size()==4);
    assert(NodeCatalog::find(PipelineStepType::mediaCompress)!=nullptr);
    assert(NodeCatalog::find("plugin:placeholder")->kind==CatalogEntryKind::pluginPlaceholder);

    bool rejected=false;
    try { PipelineNode invalid("bad",PipelineStepType::clip,Json::array()); }
    catch(const std::invalid_argument&) { rejected=true; }
    assert(rejected);
    rejected=false;
    try { (void)PipelineNode::fromJson(Json::parse(R"({"id":"bad","type":"clip","type_id":1.0})")); }
    catch(const std::invalid_argument&) { rejected=true; }
    assert(rejected);

    const auto noBlocks=PipelineGraph::fromJson(Json::parse(R"({"nodes":[],"connections":[]})"));
    assert(!noBlocks.toJson().contains("logicBlocks"));
    std::cout << "model graph roundtrip/copy/catalog/ports: PASS\n";
    return 0;
}
