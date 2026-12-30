#include "plugins/plugin_catalog_service.h"
#include "manifest_validation.h"
#include <QCoreApplication>
#include <QTemporaryDir>
#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <functional>
#include <future>
#include <iostream>
#include <map>
#include <string>
using namespace ffmpegpp;
using Json=nlohmann::json;
namespace fs=std::filesystem;
int checks=0,failures=0;
void check(bool pass,const std::string& description) {
    ++checks;
    if(!pass) {
        ++failures;
        std::cerr<<"FAIL "<<description<<'\n';
    }
}
Json readJson(const fs::path& p) {
    std::ifstream in(p);
    return Json::parse(in);
}
void writeJson(const fs::path& p,const Json& j) {
    std::ofstream(p)<<j.dump();
}
struct Fixture  {
    QTemporaryDir dir;
    fs::path root;
    Json registry;
    Fixture():root(dir.path().toStdString())  {
        fs::copy(PLUGIN_FIXTURE_ROOT,root,fs::copy_options::recursive|fs::copy_options::overwrite_existing);
        registry=readJson(root/"registry.json");
    }
    Json& record() {
        return registry["plugins"][0];
    }
    Json& manifest() {
        return record()["version"]["manifest"];
    }
    fs::path package() {
        return root/"packages"/record()["version"]["directory"].get<std::string>();
    }
    void save(bool disk=true) {
        writeJson(root/"registry.json",registry);
        if(disk)writeJson(package()/"manifest.json",manifest());
    }
    plugins::CatalogOptions options() {
        return  {
            true,root.string(),"6.0.0-beta2","en"
        };
    }
};
// Controlled transport: exercises policy and malformed replies only, never WAMR.
class ScriptBackend final:public backend::BackendClient  {
    public:     Json manifest;
    int calls=0,invokes=0;
    std::function<void(const Json&,Json&)> alter;
    explicit ScriptBackend(Json m):manifest(std::move(m)) {
    }
    bool init()override {
        return true;
    }
    void shutdown()noexcept override {
    }
    backend::BackendFuture request(std::string payload,backend::BackendTimeout)override {
        ++calls;
        auto req=Json::parse(payload);
        Json data;
        auto action=req["action"];
        if(action=="plugin_capabilities")data= {
            {
                "available",true
            }, {
                "api_version",1
            }
        };
        else if(action=="plugin_set_root")data= {
            {
                "configured",true
            }
        };
        else  {
            ++invokes;
            data=req["params"]["entry"]=="Basic_info"?manifest["Basic_info"]:Json {
                {
                    "nodes",manifest["Node_info"]
                }
            };
        }
        Json reply= {
            {
                "id",req["id"]
            }, {
                "success",true
            }, {
                "data",data
            }
        };
        if(alter)alter(req,reply);
        std::promise<backend::BackendResult> p;
        p.set_value( {
            backend::BackendResponse {
                req["id"].get<std::string>(),reply.dump()
            },std::nullopt
        });
        return p.get_future();
    }
};
bool diagnostic(const plugins::CatalogSnapshot& s,const std::string& code) {
    for(auto& d:s.diagnostics)if(d.code==code)return true;
    return false;
}
void negative(const std::string& name,const std::function<void(Fixture&)>& mutate,const std::string& code,bool save=true) {
    Fixture f;
    mutate(f);
    if(save)f.save();
    ScriptBackend b(f.manifest());
    plugins::CatalogService service;
    auto result=service.refresh(&b,f.options());
    check(result.entries.empty()&&diagnostic(result,code),name);
    if(!result.entries.empty()||!diagnostic(result,code))for(auto& d:result.diagnostics)std::cerr<<d.code<<": "<<d.message<<'\n';
}
void supersededRefresh(bool changeRoot) {
    Fixture original, replacement;
    replacement.manifest()["id"] = "org.example.replacement";
    replacement.save();
    ScriptBackend first(original.manifest()), second(replacement.manifest());
    plugins::CatalogService service;
    std::promise<void> entered, release;
    auto released = release.get_future().share();
    first.alter = [&](const Json& request, Json&) {
        if (request["action"] == "plugin_invoke" && request["params"]["entry"] == "Basic_info") {
            entered.set_value();
            released.wait();
        }
    };
    auto previous = std::async(std::launch::async, [&] { return service.refresh(&first, original.options()); });
    const bool started = entered.get_future().wait_for(std::chrono::seconds(2)) == std::future_status::ready;
    check(started, "superseded refresh reaches bounded metadata gate");
    auto options = changeRoot ? replacement.options() : original.options();
    options.featureEnabled = changeRoot;
    const auto current = service.refresh(&second, options);
    check(changeRoot ? current.entries.size() == 1 && current.entries.front().pluginId == "org.example.replacement"
                     : current.entries.empty() && second.calls == 0,
          changeRoot ? "new root publishes its own catalog" : "disable refresh publishes empty catalog without backend calls");
    release.set_value();
    const auto late = previous.get();
    const auto snapshot = service.snapshot();
    check(late.revision == current.revision && snapshot.revision == current.revision &&
          (changeRoot ? snapshot.entries.size() == 1 && snapshot.entries.front().pluginId == "org.example.replacement"
                      : snapshot.entries.empty()),
          changeRoot ? "older root refresh cannot refill replacement catalog" : "older refresh cannot refill after disable");
}
void publicationRecheck() {
    for (const std::string target : {"module", "manifest", "registry"}) {
        Fixture fixture;
        const auto primaryId = fixture.manifest()["id"].get<std::string>();
        auto dependency = fixture.record();
        const auto directory = "v_22222222-2222-4222-8222-222222222222";
        dependency["version"]["directory"] = directory;
        dependency["version"]["manifest"]["id"] = "org.example.base";
        fixture.manifest()["dependencies"] = Json::array({{{"id", "org.example.base"}, {"version", "*"}}});
        const auto package = fixture.root / "packages" / directory;
        fs::copy(fixture.package(), package, fs::copy_options::recursive);
        writeJson(package / "manifest.json", dependency["version"]["manifest"]);
        fixture.registry["plugins"].push_back(dependency);
        fixture.save();
        ScriptBackend backend(fixture.manifest());
        backend.alter = [&](const Json& request, Json&) {
            if (request["action"] != "plugin_invoke" || request["params"]["entry"] != "Node_info" ||
                request["params"]["request"]["plugin_id"] != primaryId) return;
            if (target == "module") std::ofstream(package / "plugin.wasm", std::ios::app) << 'x';
            else if (target == "manifest") {
                auto changed = dependency["version"]["manifest"];
                changed["Basic_info"]["Name"] = "changed after dependency verification";
                writeJson(package / "manifest.json", changed);
            } else {
                fixture.registry["plugins"][1]["enabled"] = false;
                fixture.save(false);
            }
        };
        plugins::CatalogService service;
        const auto snapshot = service.refresh(&backend, fixture.options());
        check(backend.invokes == 4 && snapshot.entries.empty() && diagnostic(snapshot, "package_changed"),
              "publication rechecks already verified dependency " + target);
    }
}
void themeContributions() {
    const Json names{{"en", "Jade"}, {"zh", "青玉"}, {"zh_Hant", "青玉繁體"}};
    const Json values{{"theme_preset", "material"}, {"theme_color", "#FF006a61"}, {"theme_color2", nullptr},
                      {"use_theme_color", true}, {"dark_mode", false}, {"canvas_bg", "white"}};
    const Json theme{{"kind", "ffmpegpp.theme"}, {"schema_version", 1}, {"id", "jade"}, {"name", names}, {"values", values}};
    check(plugins::detail::themeName(names, "zh-HANT-TW") == "青玉繁體" &&
          plugins::detail::themeName(names, "zh_CN") == "青玉" &&
          plugins::detail::themeName(names, "fr") == "Jade", "theme names resolve by locale, parent language and English");

    Fixture fixture;
    fixture.manifest()["themes"] = Json::array({theme});
    fixture.save();
    ScriptBackend backend(fixture.manifest());
    plugins::CatalogService service;
    const auto mixed = service.refresh(&backend, fixture.options());
    check(mixed.entries.size() == 1 && mixed.diagnostics.empty() && backend.invokes == 2,
          "theme and nodes in one package retain full runtime metadata checks");
    fixture.manifest().erase("module");
    fixture.manifest().erase("Node_info");
    fixture.record()["version"].erase("module_sha256");
    fixture.save();
    const auto pure = service.refresh(nullptr, fixture.options());
    check(pure.entries.empty() && pure.diagnostics.empty(), "theme-only package needs no runtime and publishes no nodes");

    const auto rejected = [&](const std::string& message, const std::function<void(Json&)>& mutate,
                              const std::string& code = "invalid_manifest") {
        negative(message, [&](Fixture& x) {
            auto bad = theme;
            mutate(bad);
            x.manifest()["themes"] = Json::array({bad});
        }, code);
    };
    rejected("theme schema version", [](Json& t) { t["schema_version"] = 2; });
    rejected("theme ID is a stable token", [](Json& t) { t["id"] = "../jade"; });
    rejected("theme names reject controls", [](Json& t) { t["name"]["en"] = "Jade\n"; });
    rejected("duplicate normalized locale", [](Json& t) { t["name"]["ZH-hant"] = "Jade"; });
    rejected("empty theme values", [](Json& t) { t["values"] = Json::object(); });
    rejected("nonopaque primary color", [](Json& t) { t["values"]["theme_color"] = "#44006A61"; });
    rejected("invalid secondary color", [](Json& t) { t["values"]["theme_color2"] = "red"; });
    rejected("strict bool", [](Json& t) { t["values"]["dark_mode"] = 1; });
    rejected("unsupported canvas color", [](Json& t) { t["values"]["canvas_bg"] = "blue"; });
    rejected("arbitrary QSS", [](Json& t) { t["values"]["qss"] = "QLabel {}"; }, "capability_unavailable");
    rejected("unsupported preset", [](Json& t) { t["values"]["theme_preset"] = "liquidGlass"; }, "capability_unavailable");
    rejected("unsupported wallpaper", [](Json& t) { t["wallpaper"] = {{"path", "wall.png"}}; }, "capability_unavailable");
    negative("duplicate theme ID", [&](Fixture& x) { x.manifest()["themes"] = Json::array({theme, theme}); }, "invalid_manifest");
    negative("unsupported contribution in mixed package", [&](Fixture& x) {
        x.manifest()["themes"] = Json::array({theme});
        x.manifest()["ai_configs"] = Json::array({Json::object()});
    }, "capability_unavailable");
    negative("unsupported wallpaper capability", [&](Fixture& x) {
        x.manifest()["themes"] = Json::array({theme});
        x.manifest()["required_capabilities"] = {"theme_wallpaper.v1"};
    }, "capability_unavailable");
}
void hostToolContracts() {
    const auto crop = Json::parse(R"({"id":"crop","name":"Crop","fun":"Reuse the host crop editor","IsLogic":true,
        "IO":{"inputs":1,"outputs":1},"input_types":["video"],"output_type":"video","schema_version":1,
        "host_action":"video.crop","editor":"visual_crop","fields":[
        {"key":"crop_x","label":"X","type":"integer","min":0,"max":16384,"default":0},
        {"key":"crop_y","label":"Y","type":"integer","min":0,"max":16384,"default":0},
        {"key":"crop_w","label":"Width","type":"integer","min":1,"max":16384,"default":640},
        {"key":"crop_h","label":"Height","type":"integer","min":1,"max":16384,"default":360}]})");
    const auto flip = Json::parse(R"({"id":"flip","name":"Flip","fun":"Flip video","IsLogic":true,
        "IO":{"inputs":1,"outputs":1},"input_types":["video"],"output_type":"video","schema_version":1,
        "host_action":"video.flip","fields":[{"key":"axis","label":"Axis","type":"select",
        "options":["horizontal","vertical"],"default":"horizontal"}]})");
    Fixture fixture;
    fixture.manifest().erase("module");
    fixture.record()["version"].erase("module_sha256");
    fixture.manifest()["required_capabilities"] = {"host_nodes.v1", "settings.v1"};
    fixture.manifest()["Node_info"] = {crop, flip};
    fixture.manifest()["settings"] = {{"schema_version", 1}, {"fields", flip.at("fields")}};
    fixture.record()["settings"] = {{"axis", "vertical"}};
    fixture.save();
    plugins::CatalogService catalog;
    const auto result = catalog.refresh(nullptr, fixture.options());
    check(result.diagnostics.empty() && result.entries.size() == 2,
          "crop and flip host tools publish without a WASM runtime");
    const auto mirrored = std::find_if(result.entries.begin(), result.entries.end(), [](const auto& entry) {
        return entry.nodeId == "flip";
    });
    check(mirrored != result.entries.end() && mirrored->definition.at("fields")[0].at("default") == "vertical",
          "validated plugin settings seed host tool fields");
    fixture.record()["disabled_nodes"] = {"crop"};
    fixture.save();
    const auto disabled = catalog.refresh(nullptr, fixture.options());
    check(disabled.diagnostics.empty() && disabled.entries.size() == 1 && disabled.entries[0].nodeId == "flip",
          "disabling a host tool revokes its editor declaration");
    negative("a WASM module cannot mix declarative host actions", [&](Fixture& value) {
        value.manifest()["required_capabilities"] = {"host_nodes.v1"};
        value.manifest()["Node_info"] = {crop};
    }, "invalid_manifest");
    negative("unknown host tools cannot silently become crop", [&](Fixture& value) {
        value.manifest().erase("module");
        value.record()["version"].erase("module_sha256");
        auto unknown = crop;
        unknown["host_action"] = "video.rotate";
        value.manifest()["required_capabilities"] = {"host_nodes.v1"};
        value.manifest()["Node_info"] = {unknown};
    }, "invalid_manifest");
    negative("unknown host editor is rejected", [&](Fixture& value) {
        auto unknown = crop;
        unknown.erase("host_action");
        unknown["editor"] = "arbitrary_window";
        value.manifest()["required_capabilities"] = {"host_nodes.v1"};
        value.manifest()["Node_info"] = {unknown};
    }, "invalid_manifest");
    negative("backend analysis support does not claim a Qt execution adapter", [](Fixture& value) {
        value.manifest()["required_capabilities"] = {"media_analysis.v1"};
    }, "capability_unavailable");
}
void controlled() {
    themeContributions();
    hostToolContracts();
    Fixture f;
    ScriptBackend b(f.manifest());
    plugins::CatalogService service;
    check(service.snapshot().entries.empty(),"startup empty");
    auto options=f.options();
    options.featureEnabled=false;
    check(service.refresh(&b,options).entries.empty()&&b.calls==0,"feature OFF never calls backend");
    options=f.options();
    options.root.clear();
    check(service.refresh(&b,options).entries.empty()&&b.calls==0,"no root never calls backend");
    auto ready=service.refresh(&b,f.options());
    check(ready.entries.size()==1&&ready.diagnostics.empty()&&b.invokes==2,"controlled valid registry requires both metadata calls");
    if(!ready.entries.empty()) {
        auto& e=ready.entries.front();
        check(e.pluginId==f.manifest()["id"].get<std::string>()&&e.nodeId=="audio_gain"&&e.pluginVersion=="1.0.0"&&e.definition["schema_version"]==1&&e.definition["fields"][0]["default"]==-6&&e.definition["plugin_version"]=="1.0.0","identities/version/schema/defaults preserved");
    }
    f.record()["enabled"]=false;
    f.save();
    check(service.refresh(&b,f.options()).entries.empty(),"registry disabled revokes previous catalog");
    f.record()["enabled"]=true;
    f.record()["disabled_nodes"]= {
        "audio_gain"
    };
    f.save();
    check(service.refresh(&b,f.options()).entries.empty(),"per-node disabled revokes");
    f.record().erase("disabled_nodes");
    f.save();
    check(service.refresh(&b,f.options()).entries.size()==1,"refresh restores explicitly enabled node");
    service.clear();
    check(service.snapshot().entries.empty(),"clear revokes synchronously");
    std::promise<void> entered,release;
    auto released=release.get_future().share();
    b.alter=[&](const Json& req,Json&) {
        if(req["action"]=="plugin_invoke") {
            entered.set_value();
            released.wait();
        }
    };
    auto work=std::async(std::launch::async,[&] {
        return service.refresh(&b,f.options());
    });
    entered.get_future().wait();
    check(service.snapshot().entries.empty(),"refresh clears before metadata completes");
    service.clear();
    release.set_value();
    auto late=work.get();
    check(late.entries.empty()&&service.snapshot().entries.empty(),"clear rejects in-flight publication");
    b.alter= {
    };
    supersededRefresh(false);
    supersededRefresh(true);
    publicationRecheck();
    negative("module digest rejects",[](Fixture& x) {
        std::ofstream(x.package()/"plugin.wasm",std::ios::app)<<"x";
    },"package_changed");
    negative("manifest mismatch rejects",[](Fixture& x) {
        auto m=x.manifest();m["Basic_info"]["Name"]="changed";writeJson(x.package()/"manifest.json",m);
    },"package_changed",false);
    {
        Fixture x;
        x.record()["enabled"]=false;
        x.manifest()["enabled"]=true;
        x.save();
        ScriptBackend backend(x.manifest());
        check(service.refresh(&backend,x.options()).entries.empty()&&backend.invokes==0,"arbitrary manifest enabled cannot authorize disabled record");
    }
    negative("unknown manifest field rejects",[](Fixture& x) {
        x.manifest()["enabled"]=true;
    },"invalid_manifest");
    negative("module traversal rejects",[](Fixture& x) {
        x.manifest()["module"]="../plugin.wasm";
    },"unsafe_path");
    negative("unknown field schema rejects",[](Fixture& x) {
        x.manifest()["Node_info"][0]["fields"][0]["type"]="script";
    },"invalid_manifest");
    negative("out of range default rejects",[](Fixture& x) {
        x.manifest()["Node_info"][0]["fields"][0]["default"]=999;
    },"invalid_manifest");
    negative("schema version rejects",[](Fixture& x) {
        x.manifest()["Node_info"][0]["schema_version"]=2;
    },"invalid_manifest");
    negative("API incompatible rejects",[](Fixture& x) {
        x.manifest()["api_version"]=2;
    },"invalid_manifest");
    negative("application incompatible rejects",[](Fixture& x) {
        x.manifest()["app_version"]=">=7.0.0";
    },"app_incompatible");
    negative("missing required capability rejects",[](Fixture& x) {
        x.manifest()["required_capabilities"]= {
            "native_exec.v1"
        };
    },"capability_unavailable");
    negative("missing permission grant rejects",[](Fixture& x) {
        x.manifest()["permissions"]["files"]["read"]=true;
    },"permission_denied");
    negative("undeclared grant rejects",[](Fixture& x) {
        x.record()["granted_permissions"]= {
            "files.read"
        };
    },"permission_denied");
    negative("missing dependency rejects",[](Fixture& x) {
        x.manifest()["dependencies"]=Json::array( {
            {
                {
                    "id","org.example.base"
                }, {
                    "version","*"
                }
            }
        });
    },"dependency_missing");
    negative("duplicate registry ID rejects",[](Fixture& x) {
        auto r=x.record();r["version"]["directory"]="v_22222222-2222-4222-8222-222222222222";x.registry["plugins"].push_back(r);
    },"invalid_storage");
    negative("invalid installation directory rejects",[](Fixture& x) {
        x.record()["version"]["directory"]="../bad";x.save(false);
    },"invalid_storage",false);
    {
        Fixture x;
        auto path=x.package()/"plugin.wasm";
        fs::rename(path,path.string()+".real");
        fs::create_symlink(path.string()+".real",path);
        x.save();
        ScriptBackend backend(x.manifest());
        auto s=service.refresh(&backend,x.options());
        check(s.entries.empty()&&diagnostic(s,"unsafe_path"),"module symbolic link rejected");
    }
    {
        Fixture x;
        fs::create_directory_symlink(x.root,x.root.string()+"-link");
        auto o=x.options();
        o.root=x.root.string()+"-link/";
        ScriptBackend backend(x.manifest());
        auto s=service.refresh(&backend,o);
        check(s.entries.empty()&&diagnostic(s,"unsafe_path"),"root symlink with trailing separator rejected");
        fs::remove(x.root.string()+"-link");
    }
    {
        Fixture x;
        std::ofstream out(x.package()/"manifest.json");
        out<<std::string(256*1024+1,' ');
        out.close();
        ScriptBackend backend(x.manifest());
        auto s=service.refresh(&backend,x.options());
        check(s.entries.empty()&&diagnostic(s,"size_limit"),"manifest size bounded");
    }
    for(auto entry: {
        "Basic_info","Node_info"
    }) {
        Fixture x;
        ScriptBackend backend(x.manifest());
        backend.alter=[&](const Json& request,Json& reply) {
            if(request["action"]=="plugin_invoke"&&request["params"]["entry"]==entry) {
                if(std::string(entry)=="Basic_info")reply["data"]["Name"]="forged";
                else reply["data"]["nodes"][0]["name"]="forged";
            }
        };
        auto s=service.refresh(&backend,x.options());
        check(s.entries.empty()&&diagnostic(s,"metadata_mismatch"),std::string("runtime ")+entry+" mismatch rejected");
    }
    {
        Fixture x;
        ScriptBackend backend(x.manifest());
        backend.alter=[](const Json& request,Json& reply) {
            if(request["action"]=="plugin_capabilities")reply["data"]["available"]=false;
        };
        auto s=service.refresh(&backend,x.options());
        check(s.entries.empty()&&backend.invokes==0&&diagnostic(s,"runtime_unavailable"),"runtime OFF skips metadata");
    }
    {
        Fixture x;
        ScriptBackend backend(x.manifest());
        backend.alter=[&](const Json& request,Json&) {
            if(request["action"]=="plugin_invoke") {
                x.record()["enabled"]=false;
                x.save();
            }
        };
        auto s=service.refresh(&backend,x.options());
        check(s.entries.empty()&&diagnostic(s,"package_changed"),"registry changed in-flight rejects publication");
    }
    negative("invalid field key rejects", [](Fixture& x) { x.manifest()["Node_info"][0]["fields"][0]["key"] = "../bad"; }, "invalid_manifest");
    negative("duplicate node ids reject", [](Fixture& x) { auto n = x.manifest()["Node_info"][0]; x.manifest()["Node_info"].push_back(n); }, "invalid_manifest");
    negative("duplicate media types reject", [](Fixture& x) { x.manifest()["Node_info"][0]["input_types"] = {"audio", "audio"}; }, "invalid_manifest");
    negative("invalid selector rejects", [](Fixture& x) {
        x.manifest()["required_capabilities"] = {"connection_rules.v1"};
        x.manifest()["Node_info"][0]["connection_rules"] = {{"upstream", {{"deny", Json::array({{{"builtin_type", "unknown"}}})}}}};
    }, "invalid_manifest");
    negative("invalid HTTPS permission rejects", [](Fixture& x) { x.manifest()["permissions"]["network"] = {"https://example.org/private"}; }, "invalid_manifest");
    negative("excessive native limits reject", [](Fixture& x) { x.manifest()["limits"]["memory_mb"] = 65; }, "invalid_manifest");
    {
        Fixture x;
        std::ofstream(x.root / "registry.json") << R"({"format_version":1,"format_version":1,"plugins":[]})";
        ScriptBackend backend(x.manifest());
        auto s = service.refresh(&backend, x.options());
        check(s.entries.empty() && diagnostic(s, "invalid_storage") && backend.calls == 0, "duplicate registry JSON keys reject before backend");
    }
    {
        Fixture x;
        std::ofstream(x.package() / "plugin.wasm", std::ios::binary) << std::string(8 * 1024 * 1024 + 1, 'x');
        ScriptBackend backend(x.manifest());
        auto s = service.refresh(&backend, x.options());
        check(s.entries.empty() && diagnostic(s, "size_limit") && backend.invokes == 0, "module size bounded before metadata");
    }
    {
        Fixture x;
        ScriptBackend backend(x.manifest());
        backend.alter = [](const Json& request, Json& reply) {
            if (request["action"] == "plugin_invoke") reply["id"] = "unrelated-id";
        };
        auto s = service.refresh(&backend, x.options());
        check(s.entries.empty() && diagnostic(s, "invalid_response"), "unrelated metadata envelope rejected");
    }
    {
        Fixture x;
        auto s = service.refresh(nullptr, x.options());
        check(s.entries.empty() && diagnostic(s, "runtime_unavailable"), "missing native backend fails closed");
    }
    {
        Fixture x;
        auto second = x.record();
        const auto secondDir = "v_22222222-2222-4222-8222-222222222222";
        second["version"]["directory"] = secondDir;
        second["version"]["manifest"]["id"] = "org.example.base";
        x.manifest()["dependencies"] = Json::array({{{"id", "org.example.base"}, {"version", ">=1.0.0 <2.0.0"}}});
        fs::copy(x.package(), x.root / "packages" / secondDir, fs::copy_options::recursive);
        writeJson(x.root / "packages" / secondDir / "manifest.json", second["version"]["manifest"]);
        x.registry["plugins"].push_back(second);
        x.save();
        ScriptBackend backend(x.manifest());
        auto s = service.refresh(&backend, x.options());
        check(s.entries.size() == 2 && s.diagnostics.empty() && backend.invokes == 4, "compatible enabled dependency independently validates and publishes");
        x.registry["plugins"][1]["enabled"] = false;
        x.save();
        s = service.refresh(&backend, x.options());
        check(s.entries.empty() && diagnostic(s, "dependency_missing"), "disabling dependency revokes dependent catalog");
    }
    for(bool cycle: {
        false,true
    }) {
        Fixture x;
        auto second=x.record();
        second["version"]["directory"]="v_22222222-2222-4222-8222-222222222222";
        second["version"]["manifest"]["id"]="org.example.base";
        x.manifest()["dependencies"]=Json::array( {
            {
                {
                    "id","org.example.base"
                }, {
                    "version",cycle?"*":">=2.0.0"
                }
            }
        });
        if(cycle)second["version"]["manifest"]["dependencies"]=Json::array( {
            {
                {
                    "id",x.manifest()["id"]
                }, {
                    "version","*"
                }
            }
        });
        x.registry["plugins"].push_back(second);
        x.save();
        ScriptBackend backend(x.manifest());
        auto s=service.refresh(&backend,x.options());
        check(s.entries.empty()&&diagnostic(s,cycle?"dependency_cycle":"dependency_version"),cycle?"dependency cycle rejected":"dependency version rejected");
    }
    check(plugins::detail::versionMatches("6.0.0-beta2",">=6.0.0-beta2 <7.0.0")&&!plugins::detail::versionMatches("6.0.0-beta1",">=6.0.0-beta2")&&plugins::detail::versionMatches("999999999999999999999999999.0.0",">2.0.0"),"Flutter semver prerelease and arbitrary precision ordering");
}
std::string realMetadata(backend::CAbiBackend& backend, Fixture& fixture, const std::string& entry) {
    const auto id = "catalog-real-wire-" + entry;
    const Json params = {{"entry", entry}, {"module_path", (fixture.package() / "plugin.wasm").string()},
                         {"limits", fixture.manifest()["limits"]},
                         {"request", {{"api_version", 1}, {"plugin_id", fixture.manifest()["id"]},
                                      {"settings", Json::object()},
                                      {"host", {{"language", "en"}, {"locale", "en"}, {"capabilities", Json::array()}}}}}};
    auto pending = backend.request(Json{{"id", id}, {"action", "plugin_invoke"}, {"params", params}}.dump(),
                                   std::chrono::milliseconds(25000));
    const bool ready = pending.wait_for(std::chrono::seconds(26)) == std::future_status::ready;
    check(ready, "REAL " + entry + " completes within metadata deadline");
    if (!ready) return {};
    const auto result = pending.get();
    check(result.ok() && result.response->id == id, "REAL " + entry + " correlates to root request id");
    if (!result.ok()) return {};
    std::cout << "REAL " << entry << " wire " << result.response->json << '\n';
    return result.response->json;
}
void real() {
    const char* library=std::getenv("FFMPEGPP_LIB");
    if(!library) {
        std::cout<<"SKIP real backend: FFMPEGPP_LIB absent\n";
        return;
    }
    Fixture f;
    backend::CAbiBackend backend(library);
    check(backend.init(),"real original C ABI backend initializes");
    std::cout << "REAL CAbiBackend library " << backend.libraryPath() << '\n';
    plugins::CatalogService service;
    auto s=service.refresh(&backend,f.options());
    bool on=std::string(std::getenv("PLUGIN_CATALOG_REAL_ON")?std::getenv("PLUGIN_CATALOG_REAL_ON"):"1")=="1";
    for(auto& d:s.diagnostics)std::cout<<"real diagnostic "<<d.code<<": "<<d.message<<'\n';
    check(on?s.entries.size()==1&&s.diagnostics.empty():s.entries.empty()&&diagnostic(s,"runtime_unavailable"),on?"REAL WAMR compiled SDK audio_gain directory publishes":"REAL plugin OFF backend rejects directory");
    if(on) {
        if (!s.entries.empty()) {
            const auto& entry = s.entries.front();
            check(entry.pluginId == f.manifest()["id"].get<std::string>() && entry.nodeId == "audio_gain" && entry.pluginVersion == "1.0.0" &&
                  entry.definition["schema_version"] == 1 && entry.definition["fields"][0]["default"] == -6,
                  "REAL identity version schema and fields come from verified installed WASM");
            const auto basicWire = realMetadata(backend, f, "Basic_info");
            if (!basicWire.empty()) {
                const auto reply = Json::parse(basicWire);
                check(reply.value("success", false) && plugins::detail::basic(reply.at("data")) == plugins::detail::basic(f.manifest()["Basic_info"]),
                      "REAL Basic_info matches installed declaration");
            }
            const auto nodeWire = realMetadata(backend, f, "Node_info");
            if (!nodeWire.empty()) {
                const auto reply = Json::parse(nodeWire);
                check(reply.value("success", false) && reply.at("data").at("nodes") == f.manifest()["Node_info"],
                      "REAL original Node_info nodes match installed declaration");
                const auto nestedId = nodeWire.find(R"("id":"audio_gain")");
                const auto rootId = nodeWire.find(R"("id":"catalog-real-wire-Node_info")");
                check(nestedId != std::string::npos && rootId != std::string::npos && nestedId < rootId,
                      "REAL original Node_info nested node id precedes root id on wire");
            }
        }
        f.record()["enabled"]=false;
        f.save();
        check(service.refresh(&backend,f.options()).entries.empty(),"REAL refresh disabled registry revokes");
    }
    backend.shutdown();
}
int main(int argc,char** argv) {
    QCoreApplication app(argc,argv);
    try {
        controlled();
        std::cout << "CONTROLLED policy: " << checks << " checks, " << failures << " failures; no WAMR claim\n";
        real();
    }
    catch(const std::exception& e) {
        check(false,std::string("unexpected exception: ")+e.what());
    }
    std::cout<<checks<<" checks, "<<failures<<" failures\n";
    return failures?1:0;
}
