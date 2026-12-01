#include "fppx_validate.h"

#include <iostream>
#include <stdexcept>

using namespace ffmpegpp;
using namespace ffmpegpp::fppx_detail;

namespace {
int checks = 0;
void require(bool value, const char* message) {
    if (!value) throw std::runtime_error(message);
    ++checks;
}
json snapshot() {
    return {{"IO", {{"inputs", 1}, {"outputs", 1}}},
            {"input_types", {"audio"}}, {"output_type", "audio"}, {"IsLogic", false}};
}
bool accepts(const json& value, uint8_t expected = MK_AUDIO) {
    VNode node;
    node.spec = findTypeByName("plugin");
    node.label = "test plugin";
    std::vector<std::string> errors;
    resolveGenericMediaPorts(node, {{"_plugin", {{"snapshot", value}}}}, errors);
    return errors.empty() && node.mediaIn == expected && node.mediaOut == MK_AUDIO;
}
}

int main() {
    try {
        require(accepts(snapshot()), "legacy plugin snapshot must remain compatible");
        auto omitted = snapshot();
        omitted.erase("input_types");
        require(accepts(omitted, MK_AUDIO | MK_IMAGE | MK_VIDEO), "omission must default to all media");
        for (const auto& invalid : {json(nullptr), json::array(), json({"audio", "audio"}), json({"bogus"}), json("audio")}) {
            auto value = snapshot(); value["input_types"] = invalid;
            require(!accepts(value), "explicit invalid media declarations must fail");
        }
        auto valid = snapshot();
        valid["default_color"] = "#12aB34";
        valid["output_policy"] = "optional";
        valid["category"] = "analyze";
        valid["connection_rules"] = {
            {"upstream", {{"deny", {{{"builtin_type", "extractAudio"}}, {{"category", "control"}}}}}},
            {"downstream", {{"deny", {{{"plugin_id", "org.demo.plugin"}, {"node_id", "copy"}}}}}},
        };
        require(accepts(valid), "new metadata must parse without authorizing snapshot rules");
        for (const auto& change : {
                 json{{"default_color", "#1234"}}, json{{"default_color", "#80123456"}},
                 json{{"default_color", nullptr}}, json{{"output_policy", nullptr}},
                 json{{"output_policy", "none"}}, json{{"category", "video"}},
                 json{{"connection_rules", nullptr}},
                 json{{"connection_rules", {{"default", "allow"}}}},
                 json{{"connection_rules", {{"upstream", {{"deny", {{{"builtin_type", "plugin"}}}}}}}}},
                 json{{"connection_rules", {{"upstream", {{"deny", {{{"category", "transform"}, {"builtin_type", "clip"}}}}}}}}},
                 json{{"connection_rules", {{"downstream", {{"deny", {{{"plugin_id", "../../path"}, {"node_id", "copy"}}}}}}}}},
             }) {
            auto value = valid; value.update(change);
            require(!accepts(value), "malformed new metadata must fail");
        }
        auto duplicate = valid;
        duplicate["connection_rules"]["upstream"]["deny"].push_back({{"category", "control"}});
        require(!accepts(duplicate), "duplicate deny selectors must fail");
        auto oversized = valid;
        oversized["connection_rules"]["upstream"]["deny"] = json::array();
        for (int i = 0; i < 65; ++i) {
            oversized["connection_rules"]["upstream"]["deny"].push_back(
                {{"plugin_id", "org.demo.plugin"}, {"node_id", "node" + std::to_string(i)}});
        }
        require(!accepts(oversized), "oversized selector lists must fail");
        std::vector<VNode> nodes;
        std::vector<std::string> errors, warnings;
        buildVNodesFromJson(json::array({{{"id", "forged"}, {"type", "plugin"}, {"gate", "const1"}}}),
                            nodes, errors, warnings);
        require(!errors.empty(), "plugin carriers must not impersonate logic gates");
        std::cout << "plugin graph metadata: " << checks << " admission checks passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << "\n";
        return 1;
    }
}
