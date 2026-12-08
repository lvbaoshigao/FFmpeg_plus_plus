#pragma once

#include <functional>
#include <stdexcept>
#include <string>
#include <utility>
#include "nlohmann/json.hpp"

namespace ffmpegpp {
// These run on a backend auxiliary thread. invokePlugin throws std::exception
// on validation/trap/timeout failures; the existing dispatcher serializes errors.
class PluginRuntimeError : public std::runtime_error {
public:
    const std::string code, stage;
    PluginRuntimeError(const std::string& message, std::string code, std::string stage)
        : std::runtime_error(message), code(std::move(code)), stage(std::move(stage)) {}
};
nlohmann::json pluginCapabilities();
nlohmann::json configurePluginRoot(const nlohmann::json& params);
void clearPluginRoot();
nlohmann::json invokePlugin(const nlohmann::json& params,
                            const std::function<bool()>& isCancelled = {},
                            nlohmann::json* execution = nullptr);
} // namespace ffmpegpp
