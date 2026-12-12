#pragma once

#include <nlohmann/json.hpp>

#include <cstdint>
#include <map>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <variant>
#include <vector>

namespace ffmpegpp::model {

using Json = nlohmann::json;
using RawTypeId = std::variant<std::int64_t, std::uint64_t, std::string>;

enum class MediaType { video, image, audio };
std::string mediaTypeName(MediaType type);
std::optional<MediaType> mediaTypeFromName(std::string_view name);
MediaType detectMediaType(std::string_view filepath);

enum class PipelineStepType {
    start, avProcess, subtitle, clip, frame, speed, imageConvert, audioConvert,
    audioQuality, audioSpeed, audioVolume, audioCompressor, audioMetadata,
    extractAudio, concatMedia, imageToVideo, imageCrop, imageRotate, imageScale,
    imageBrightness, imageNoise, imageSharpen, imageDenoise, imageChannelExtract,
    videoCrop, videoFilter, videoGeometry, videoOverlay, audioFade, imageAdjust,
    mediaConvert, mediaScale, mediaCrop, mediaRotate, mediaColor, mediaSharpen,
    mediaOverlay, output, imageCompress, audioNormalize, audioNoiseGate,
    videoFrameRate, metadataStrip, audioDenoise, audioSilenceTrim,
    videoDeinterlace, unknown, audioSpectrum, audioWaveform, audioReverse,
    videoReverse, audioEqualizer, videoFade, plugin, mediaCompress
};
std::string pipelineTypeName(PipelineStepType type);
std::optional<PipelineStepType> pipelineTypeFromName(std::string_view name);

enum class LogicGateType {
    and_, or_, not_, nand_, nor_, xor_, xnor_, const1, const0,
    timeTrigger, random, filenameMatch, extensionMatch
};
std::string logicGateName(LogicGateType type);
std::optional<LogicGateType> logicGateFromName(std::string_view name);
int logicGateInputCount(LogicGateType type);

enum class LogicBlockType { group, loop, selectiveLoop, condition, unknown };
std::string logicBlockTypeName(LogicBlockType type);
std::optional<LogicBlockType> logicBlockTypeFromName(std::string_view name);

class PipelineNode {
public:
    std::string id;
    PipelineStepType type = PipelineStepType::unknown;
    Json params = Json::object();
    double x = 0.0;
    double y = 0.0;
    std::optional<std::string> gateType;
    std::optional<std::int64_t> unknownTypeId;
    std::optional<RawTypeId> rawTypeId;
    std::optional<std::string> unknownTypeName;
    Json extraFields = Json::object();

    PipelineNode() = default;
    PipelineNode(std::string nodeId, PipelineStepType nodeType,
                 Json nodeParams = Json::object(), double nodeX = 0.0,
                 double nodeY = 0.0, std::optional<std::string> gate = std::nullopt,
                 std::optional<std::int64_t> legacyTypeId = std::nullopt,
                 std::optional<RawTypeId> rawId = std::nullopt,
                 std::optional<std::string> unknownName = std::nullopt,
                 Json extras = Json::object());

    PipelineNode copy(std::optional<std::string> newId = std::nullopt) const;
    PipelineNode deepCopy() const;
    static Json deepCopyJson(const Json& value);
    static Json deepCopyMap(const Json& value);

    bool isGate() const;
    bool hasGateInput() const;
    bool hasGateOutput() const;
    bool hasControlInput() const;
    bool hasControlOutput() const;
    bool hasInput() const;
    bool hasOutput() const;
    bool isGenericMedia() const;
    std::optional<MediaType> mediaKind() const;
    void adoptGenericMediaType(MediaType kind);
    void setGenericMediaType(MediaType kind);
    std::set<MediaType> inputTypes() const;
    std::optional<MediaType> outputType() const;

    Json toJson() const;
    static PipelineNode fromJson(const Json& json);

    static constexpr std::string_view mediaTypeParamKey = "media_type";
    static const std::set<PipelineStepType>& genericMediaTypes();
    static const std::map<PipelineStepType, std::vector<MediaType>>& genericSupportedKinds();
    static const std::map<PipelineStepType, std::map<MediaType, std::set<std::string>>>& genericParamKeys();
};

class Connection {
public:
    std::string id;
    std::string fromNodeId;
    std::string toNodeId;
    std::string kind = "data";
    std::optional<std::string> fromPort;
    std::optional<std::string> toPort;
    std::optional<int> order;
    Json extraFields = Json::object();

    Connection() = default;
    Connection(std::string connectionId, std::string from, std::string to,
               std::string connectionKind = "data",
               std::optional<std::string> sourcePort = std::nullopt,
               std::optional<std::string> targetPort = std::nullopt,
               std::optional<int> inputOrder = std::nullopt,
               Json extras = Json::object());
    Connection copy(std::optional<std::string> newId = std::nullopt,
                    std::optional<std::string> from = std::nullopt,
                    std::optional<std::string> to = std::nullopt) const;
    Connection deepCopy() const;
    Json toJson() const;
    static Connection fromJson(const Json& json);
};

class LogicBlock {
public:
    std::string id;
    LogicBlockType type = LogicBlockType::unknown;
    std::optional<std::string> unknownTypeName;
    Json extraFields = Json::object();
    std::string name;
    std::vector<std::string> childNodeIds;
    Json params = Json::object();
    double x = 0.0;
    double y = 0.0;
    double width = 200.0;
    double height = 100.0;

    LogicBlock() = default;
    LogicBlock(std::string blockId, LogicBlockType blockType,
               std::string blockName = {}, std::vector<std::string> children = {},
               Json blockParams = Json::object(), double blockX = 0.0,
               double blockY = 0.0, double blockWidth = 200.0,
               double blockHeight = 100.0,
               std::optional<std::string> unknownName = std::nullopt,
               Json extras = Json::object());
    LogicBlock copy(std::optional<std::string> newId = std::nullopt) const;
    LogicBlock deepCopy() const;
    Json toJson() const;
    static LogicBlock fromJson(const Json& json);
};

class PipelineGraph {
public:
    std::vector<PipelineNode> nodes;
    std::vector<Connection> connections;
    std::vector<LogicBlock> logicBlocks;
    Json extraFields = Json::object();
    std::optional<std::string> documentId;

    PipelineGraph() = default;
    PipelineGraph(std::vector<PipelineNode> graphNodes,
                  std::vector<Connection> graphConnections = {},
                  std::vector<LogicBlock> graphBlocks = {},
                  Json extras = Json::object(),
                  std::optional<std::string> id = std::nullopt);
    PipelineGraph copy() const;
    PipelineGraph deepCopy() const;
    PipelineGraph copyWith(std::optional<std::vector<PipelineNode>> graphNodes = std::nullopt,
                           std::optional<std::vector<Connection>> graphConnections = std::nullopt,
                           std::optional<std::vector<LogicBlock>> graphBlocks = std::nullopt,
                           std::optional<Json> extras = std::nullopt) const;
    Json toJson() const;
    static PipelineGraph fromJson(const Json& json);
};

enum class CatalogEntryKind { node, logicGate, logicBlock, container, pluginPlaceholder };
struct NodeDescriptor {
    std::string id;
    std::string label;
    CatalogEntryKind kind = CatalogEntryKind::node;
    std::optional<PipelineStepType> nodeType;
    std::optional<LogicGateType> gateType;
    std::optional<LogicBlockType> blockType;
};

class NodeCatalog {
public:
    static const std::vector<NodeDescriptor>& all();
    static const std::vector<NodeDescriptor>& builtInNodes();
    static const std::vector<NodeDescriptor>& logicGates();
    static const std::vector<NodeDescriptor>& logicBlocks();
    static const NodeDescriptor* find(std::string_view id);
    static const NodeDescriptor* find(PipelineStepType type);
};

} // namespace ffmpegpp::model
