#pragma once
#include "model.hpp"
#include <optional>
#include <string>
#include <string_view>
#include <vector>
namespace ffmpegpp::logic {
enum class ConnectionErrorCode { none, endpointNotFound, selfConnection, unknownKind, unknownNodeType, unknownGateType, namedPortUnsupported, invalidDataPort, invalidControlPort, duplicateConnection, mediaMismatch, singleInputFull, gateInputsFull, pluginRestriction, pluginUnavailable, cycle, incompatibleBranches };
struct ConnectionResult { ConnectionErrorCode code = ConnectionErrorCode::none; std::string reason; [[nodiscard]] bool accepted() const { return code == ConnectionErrorCode::none; } explicit operator bool() const { return accepted(); } };
struct ConnectionRequest { std::string fromNodeId; std::string toNodeId; std::string kind = "data"; std::optional<std::string> fromPort; std::optional<std::string> toPort; };
struct ProposedConnection { ConnectionResult result; std::optional<model::Connection> connection; };
// Entries come only from the current enabled host catalog; saved snapshots are display-only.
struct EnabledPlugin { std::string pluginId; std::string nodeId; model::Json definition; };
using PluginCatalog = std::vector<EnabledPlugin>;
class ConnectionPolicy final { public: [[nodiscard]] static ConnectionResult validate(const model::PipelineGraph&, const ConnectionRequest&, const PluginCatalog& = {}); [[nodiscard]] static ProposedConnection propose(const model::PipelineGraph&, const ConnectionRequest&, std::string, const PluginCatalog& = {}); [[nodiscard]] static ConnectionResult metadataError(const model::Connection&); [[nodiscard]] static std::string chineseReason(ConnectionErrorCode, std::string_view from = {}, std::string_view to = {}); [[nodiscard]] static std::optional<model::MediaType> inferredSourceType(const model::PipelineGraph&, const model::PipelineNode&, const model::PipelineNode&); [[nodiscard]] static bool wouldCycle(const model::PipelineGraph&, std::string_view from, std::string_view to); };
[[nodiscard]] std::optional<bool> mergeControlOr(const std::vector<std::optional<bool>>&); [[nodiscard]] bool effectiveControlEnable(const std::vector<std::optional<bool>>&); [[nodiscard]] bool statusOutput(const model::PipelineNode&);
} // namespace ffmpegpp::logic
