#include "plugins/plugin_catalog_service.h"
#include "manifest_validation.h"
#include <QCryptographicHash>
#include <QFile>
#include <QString>
#include <algorithm>
#include <atomic>
#include <filesystem>
#include <functional>
#include <map>
#include <regex>
#include <set>
namespace ffmpegpp::plugins  {
    namespace  {
        using namespace detail;
        namespace fs=std::filesystem;
        fs::path utf8Path(const std::string& value) {
            return fs::path(std::u8string(value.begin(), value.end()));
        }
        std::string pathUtf8(const fs::path& value) {
            const auto utf8 = value.u8string();
            return std::string(utf8.begin(), utf8.end());
        }
        // Reject links at every component, including ancestors of the explicit root.
        fs::path checkedPath(const fs::path& root,const std::string& relative,bool directory=false) {
            relativePath(relative);
            fs::path p=root;
            for(auto& part:utf8Path(relative)) {
                p/=part;
                auto s=fs::symlink_status(p);
                require(!fs::is_symlink(s),"Symbolic links are forbidden: "+pathUtf8(p),"unsafe_path");
            }
            require(directory?fs::is_directory(p):fs::is_regular_file(p),"Missing file or directory: "+pathUtf8(p),"invalid_storage");
            return p;
        }
        std::string bounded(const fs::path& p,qint64 max) {
            QFile f(QString::fromStdString(pathUtf8(p)));
            require(f.open(QIODevice::ReadOnly),"Cannot open: "+pathUtf8(p),"invalid_storage");
            require(f.size()>=0 && f.size()<=max,"File exceeds byte limit: "+pathUtf8(p),"size_limit");
            auto bytes=f.read(max+1);
            require(bytes.size()<=max && f.error()==QFileDevice::NoError,"Read exceeds byte limit","size_limit");
            return bytes.toStdString();
        }
        Json parse(const std::string& bytes) {
            // Keep nesting bounded before DOM allocation; reject duplicate object keys.
            std::vector<std::set<std::string>> objects;
            return Json::parse(bytes,[&](int depth,Json::parse_event_t event,Json& value) {
                require(depth<=64,"JSON nesting limit exceeded","invalid_storage");if(event==Json::parse_event_t::object_start)objects.emplace_back();if(event==Json::parse_event_t::key)require(objects.back().insert(value.get<std::string>()).second,"Duplicate JSON object key","invalid_storage");if(event==Json::parse_event_t::object_end)objects.pop_back();return true;
            });
        }
        std::string hash(const std::string& bytes) {
            return QCryptographicHash::hash(QByteArray::fromStdString(bytes),QCryptographicHash::Sha256).toHex().toStdString();
        }
        struct Record  {
            Json manifest;
            Json settings;
            std::string dir;
            std::string sha;
            std::set<std::string> disabled;
            std::set<std::string> grants;
            bool enabled=false;
        };
        void versionRecord(const Json& v) {
            keys(v, {
                "directory","manifest","module_sha256"
            });
            require(std::regex_match(text(v.at("directory"),38),std::regex("^v_[a-f0-9-]{36}$")),"Invalid version directory","invalid_storage");
            require(v.at("manifest").is_object(),"Invalid stored manifest","invalid_storage");
            if(v.contains("module_sha256"))require(std::regex_match(text(v["module_sha256"],64),std::regex("^[a-f0-9]{64}$")),"Invalid module digest","invalid_storage");
        }
        std::map<std::string,Record> records(const Json& registry,const CatalogOptions& options) {
            keys(registry, {
                "format_version","plugins"
            });
            require(registry.at("format_version").is_number_integer()&&registry["format_version"]==1,"Unsupported registry format","invalid_storage");
            array(registry.at("plugins"),256);
            std::map<std::string,Record> out;
            std::set<std::string> dirs;
            for(auto& r:registry["plugins"]) {
                keys(r, {
                    "version","previous","enabled","granted_permissions","disabled_nodes","settings","last_error"
                });
                versionRecord(r.at("version"));
                auto& v=r["version"];
                require(dirs.insert(v["directory"].get<std::string>()).second,"Duplicate package directory","invalid_storage");
                if(r.contains("previous")&&!r["previous"].is_null()) {
                    versionRecord(r["previous"]);
                    require(dirs.insert(r["previous"]["directory"].get<std::string>()).second,"Duplicate previous directory","invalid_storage");
                }
                auto m=v.at("manifest");
                identifier(m.at("id"),true);
                auto id=m["id"].get<std::string>();
                require(!out.contains(id),"Duplicate plugin identity","invalid_storage");
                require(r.at("enabled").is_boolean(),"Missing enabled boolean","invalid_storage");
                auto grants=r.at("granted_permissions");
                array(grants,64);
                std::set<std::string> granted;
                for(auto& g:grants)require(granted.insert(text(g,2048)).second,"Duplicate grant","invalid_storage");
                auto disabled=r.value("disabled_nodes",Json::array());
                array(disabled,128);
                Record record;
                for(auto& n:disabled) {
                    identifier(n);
                    require(record.disabled.insert(n.get<std::string>()).second,"Duplicate disabled node","invalid_storage");
                }
                if(r.contains("last_error")&&!r["last_error"].is_null())text(r["last_error"],8*1024*1024,true);
                record.grants=std::move(granted);
                record.manifest=m;
                record.dir=v["directory"].get<std::string>();
                record.sha=v.value("module_sha256",std::string {
                });
                record.enabled=r["enabled"].get<bool>();
                record.settings=r.value("settings",Json::object());
                require(record.settings.is_object()&&record.settings.size()<=64&&record.settings.dump().size()<=65536,"Invalid stored settings","invalid_storage");
                for(auto& [k,value]:record.settings.items()) {
                    identifier(k);
                    require(value.is_string()||value.is_boolean()||value.is_number(),"Invalid stored setting value","invalid_storage");
                }
                // Validate active records independently later; disabled records cannot grant nodes.
                (void)options;
                out.emplace(id,std::move(record));
            }
            return out;
        }
        void disk(const fs::path& root,const Record& r) {
            auto base="packages/"+r.dir;
            checkedPath(root,base,true);
            auto m=parse(bounded(checkedPath(root,base+"/manifest.json"),256*1024));
            require(m==r.manifest,"Installed manifest differs from registry","package_changed");
            if(r.manifest.contains("module")) {
                auto bytes=bounded(checkedPath(root,base+"/"+r.manifest["module"].get<std::string>()),8*1024*1024);
                require(!r.sha.empty()&&hash(bytes)==r.sha,"Installed module digest differs from registry","package_changed");
            }
        }
        Json call(backend::BackendClient* backend,const std::string& action,Json params) {
            require(backend!=nullptr,"Native backend is unavailable","runtime_unavailable");
            static std::atomic<std::uint64_t> serial {
                0
            };
            auto id="plugin-catalog-"+std::to_string(++serial);
            const auto operation = action == "plugin_invoke"
                ? action + "/" + params.value("entry", std::string{}) : action;
            auto future=backend->request(Json {
                {
                    "id",id
                }, {
                    "action",action
                }, {
                    "params",std::move(params)
                }
            }
            .dump(),std::chrono::milliseconds(25000));
            require(future.wait_for(std::chrono::seconds(26))==std::future_status::ready,"Backend metadata request timed out","host_timeout");
            auto result=future.get();
            require(result.ok(), operation + ": " + (result.error ? result.error->message : "Invalid backend reply"), "backend_error");
            require(result.response->json.size()<=512*1024,"Backend envelope too large","invalid_response");
            auto reply=parse(result.response->json);
            require(reply.is_object()&&reply.value("id",std::string {
            })==id,"Mismatched backend response","invalid_response");
            require(reply.value("success",false),reply.value("error",std::string("Plugin request failed")),reply.value("error_code",std::string("runtime_failure")));
            require(reply.contains("data")&&reply["data"].is_object()&&reply["data"].dump().size()<=256*1024,"Invalid backend data","invalid_response");
            return reply["data"];
        }
        Json settings(const Record& r) {
            Json out=Json::object();
            if(!r.manifest.contains("settings")) {
                require(r.settings.empty(),"Settings provided without schema");
                return out;
            }
            std::set<std::string> known;
            for(auto& f:r.manifest["settings"]["fields"]) {
                auto key=f["key"].get<std::string>();
                known.insert(key);
                auto test=f;
                if(r.settings.contains(key))test["default"]=r.settings[key];
                auto n=Json {
                    {
                        "id","settings"
                    }, {
                        "name","settings"
                    }, {
                        "fun",""
                    }, {
                        "IsLogic",false
                    }, {
                        "IO", {
                            {
                                "inputs",1
                            }, {
                                "outputs",1
                            }
                        }
                    }, {
                        "output_type","audio"
                    }, {
                        "fields",Json::array( {
                            test
                        })
                    }
                };
                node(n);
                out[key]=test["default"];
            }
            for(auto& [key,value]:r.settings.items()) {
                (void)value;
                require(known.contains(key),"Unknown saved setting");
            }
            return out;
        }
    }
    void CatalogService::clear() {
        std::scoped_lock lock(mutex_);
        current_= {
            current_.revision+1, {
            }, {
            }
        };
    }
    CatalogSnapshot CatalogService::snapshot() const  {
        std::scoped_lock lock(mutex_);
        return current_;
    }
    CatalogSnapshot CatalogService::refresh(backend::BackendClient* backend,const CatalogOptions& options) {
        std::uint64_t generation;
        {
            std::scoped_lock lock(mutex_);
            generation=current_.revision+1;
            current_= {
                generation, {
                }, {
                }
            };
        }
        CatalogSnapshot next {
            generation, {
            }, {
            }
        };
        auto active=[&]() {
            std::scoped_lock lock(mutex_);
            require(current_.revision==generation,"Catalog refresh superseded","cancelled");
        };
        try  {
            if(!options.featureEnabled||options.root.empty()) {
                if(options.featureEnabled)next.diagnostics.push_back( {
                    {
                    },"root_required","Select an existing plugin installation root."
                });
            }
            else  {
                text(options.root,32768);
                auto root=utf8Path(options.root);
                require(root.is_absolute()&&root!=root.root_path(),"Plugin root must be an absolute private directory","unsafe_path");
                for(auto p=root;!p.empty()&&p!=p.root_path();p=p.parent_path())require(!fs::is_symlink(fs::symlink_status(p)),"Root or ancestor is symbolic link","unsafe_path");
                require(fs::is_directory(root),"Plugin root does not exist","invalid_storage");
                root=fs::canonical(root);
                auto registryBytes=bounded(checkedPath(root,"registry.json"),8*1024*1024);
                auto all=records(parse(registryBytes),options);
                // Host actions and data packs remain usable when an unrelated
                // WASM module cannot start. Cache the runtime result per refresh.
                bool runtimeChecked = false, runtimeReady = false;
                std::map<std::string,int> state;
                std::function<bool(const std::string&)> verify;
                verify=[&](const std::string& id) {
                    auto it=all.find(id);
                    require(it!=all.end()&&it->second.enabled,"Missing or disabled dependency: "+id,"dependency_missing");
                    auto& r=it->second;
                    if(state[id]==2)return true;
                    if(state[id]==3)return false;
                    require(state[id]!=1,"Cyclic dependency: "+id,"dependency_cycle");
                    state[id]=1;
                    try  {
                        active();
                        manifest(r.manifest,options.appVersion);
                        require(supportsPlatform(r.manifest), "Unsupported operating system", "platform_incompatible");
                        auto granted=requiredGrants(r.manifest.value("permissions",Json::object()));
                        require(r.grants==granted,"Declared permissions must exactly match explicit grants","permission_denied");
                        for(auto& d:r.manifest.value("dependencies",Json::array())) {
                            auto dependency=d["id"].get<std::string>();
                            require(all.contains(dependency)&&all.at(dependency).enabled,"Missing or disabled dependency: "+dependency,"dependency_missing");
                            require(versionMatches(all.at(dependency).manifest.at("Basic_info").at("Version").get<std::string>(),d["version"].get<std::string>()),"Dependency version mismatch: "+dependency,"dependency_version");
                            require(verify(dependency),"Dependency validation failed: "+dependency,"dependency_missing");
                        }
                        disk(root,r);
                        auto effective=settings(r);
                        if(r.manifest.contains("module")) {
                            if (!runtimeChecked) {
                                runtimeChecked = true;
                                const auto caps = call(backend, "plugin_capabilities", Json::object());
                                require(caps.value("available", false) && caps.value("api_version", 0) == hostApiVersion,
                                        "Backend plugin runtime is unavailable", "runtime_unavailable");
                                active();
                                runtimeReady = call(backend, "plugin_set_root", {{"root", pathUtf8(root)}}).value("configured", false);
                            }
                            require(runtimeReady, "Backend plugin runtime is unavailable", "runtime_unavailable");
                            Json request =  {
                                {
                                    "api_version", hostApiVersion
                                },  {
                                    "plugin_id", id
                                },  {
                                    "settings", effective
                                },                              {
                                    "host",  {
                                        {
                                            "language", options.locale.substr(0, options.locale.find_first_of("-_"))
                                        },                                  {
                                            "locale", options.locale
                                        },                                  {
                                            "capabilities",  {
                                                "settings.v1", "default_color.v1", "file_context.v1",                                                   "optional_output.v1", "connection_rules.v1", "host_nodes.v1", "plugin_languages.v1", "language_packs.v1", qtUiStringsCapability
                                            }
                                        }
                                    }
                                }
                            };
                            auto params=Json {
                                {
                                    "module_path",pathUtf8(root/"packages"/r.dir/r.manifest["module"].get<std::string>())
                                }, {
                                    "limits",r.manifest.value("limits",Json::object())
                                }, {
                                    "request",request
                                }
                            };
                            params["entry"]="Basic_info";
                            auto actualBasic=basic(call(backend,"plugin_invoke",params));
                            require(actualBasic==basic(r.manifest["Basic_info"]),"Basic_info differs from installed declaration","metadata_mismatch");
                            active();
                            auto declared=r.manifest.value("Node_info",Json::array());
                            if(!declared.empty()) {
                                params["entry"]="Node_info";
                                auto response=call(backend,"plugin_invoke",params);
                                keys(response, {
                                    "nodes"
                                });
                                auto& nodes=response.at("nodes");
                                array(nodes,128);
                                require(nodes.size()==declared.size(),"Node_info node count differs","metadata_mismatch");
                                Json actual=Json::object(),expected=Json::object();
                                for(auto& n:nodes) {
                                    auto normalized=node(n);
                                    auto key=normalized["id"].get<std::string>();
                                    require(!actual.contains(key),"Duplicate runtime node","metadata_mismatch");
                                    actual[key]=normalized;
                                }
                                for(auto& n:declared)expected[n["id"].get<std::string>()]=node(n);
                                require(actual==expected,"Node_info differs from installed declaration","metadata_mismatch");
                            }
                        }
                        active();
                        disk(root,r);
                        state[id]=2;
                        return true;
                    }
                    catch(const Error& e) {
                        state[id]=3;
                        next.diagnostics.push_back( {
                            id,e.code,e.what()
                        });
                        return false;
                    }
                    catch(const std::exception& e) {
                        state[id]=3;
                        next.diagnostics.push_back( {
                            id,"invalid_manifest",e.what()
                        });
                        return false;
                    }
                };
                for(auto& [id,r]:all)if(r.enabled)verify(id);
                active();
                require(bounded(checkedPath(root,"registry.json"),8*1024*1024)==registryBytes,"Registry changed during validation; refresh again","package_changed");
                for(auto& [id,r]:all)if(state[id]==2) {
                    disk(root, r); // Recheck dependencies as well immediately before publication.
                    auto version=r.manifest["Basic_info"]["Version"].get<std::string>();
                    for(auto& n:r.manifest.value("Node_info",Json::array()))if(!r.disabled.contains(n["id"].get<std::string>())) {
                        auto definition=node(n);
                        definition["plugin_version"]=version;
                        const auto localize = [&](Json& object, const std::string& key) {
                            if (!object.contains("localizations")) return;
                            Json labels = Json::object();
                            for (const auto& [tag, values] : object.at("localizations").items())
                                if (values.contains(key)) labels[tag] = values.at(key);
                            if (!labels.contains("en")) labels["en"] = object.at(key);
                            auto tag = QString::fromStdString(options.locale).replace('_', '-').toLower();
                            while (!tag.isEmpty()) {
                                for (const auto& [name, value] : labels.items()) if (QString::fromStdString(name).replace('_', '-').toLower() == tag) {
                                    object[key] = value; return;
                                }
                                if (!tag.contains('-')) break;
                                tag.truncate(tag.lastIndexOf('-'));
                            }
                            object[key] = labels["en"];
                        };
                        localize(definition, "name");
                        localize(definition, "fun");
                        for (auto& field : definition["fields"]) {
                            localize(field, "label");
                            const auto key = field.at("key").get<std::string>();
                            if (!definition.contains("host_action") || !r.settings.contains(key)) continue;
                            auto candidate = field;
                            candidate["default"] = r.settings.at(key);
                            auto check = n;
                            for (auto& entry : check["fields"]) if (entry["key"] == key) entry = candidate;
                            try { node(check); field = candidate; } catch (const std::exception&) { /* retain the node default */ }
                        }
                        next.entries.push_back( {
                            id,n["id"].get<std::string>(),version,std::move(definition)
                        });
                    }
                }
            }
        }
        catch(const Error& e) {
            next.entries.clear();
            next.diagnostics.push_back( {
                {
                },e.code,e.what()
            });
        }
        catch(const std::exception& e) {
            next.entries.clear();
            next.diagnostics.push_back( {
                {
                },"invalid_storage",e.what()
            });
        }
        std::scoped_lock lock(mutex_);
        if(current_.revision==generation)current_=std::move(next);
        return current_;
    }
}
// namespace ffmpegpp::plugins
