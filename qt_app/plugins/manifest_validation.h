#pragma once
#include <nlohmann/json.hpp>
#include <set>
#include <stdexcept>
#include <string>
namespace ffmpegpp::plugins::detail {
using Json = nlohmann::json;
struct Error : std::runtime_error { std::string code; Error(std::string c, std::string m):std::runtime_error(std::move(m)),code(std::move(c)){} };
void require(bool, const std::string&, const std::string& code = "invalid_manifest");
std::string text(const Json&, std::size_t max, bool empty = false);
void keys(const Json&, std::initializer_list<const char*>);
void array(const Json&, std::size_t);
void identifier(const Json&, bool plugin = false);
void relativePath(const std::string&);
Json basic(Json);
Json node(Json);
// Validate every translation, then resolve the locale as in the v1 contribution host.
std::string themeName(const Json& name, const std::string& locale);
bool supportsPlatform(const Json&);
void manifest(const Json&, const std::string& appVersion);
bool versionMatches(const std::string&, const std::string&);
std::set<std::string> requiredGrants(const Json&);
}
