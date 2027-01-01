#include "manifest_validation.h"
#include "host_version.h"
#include "model/model.hpp"
#include <QUrl>
#include <QString>
#include <algorithm>
#include <cmath>
#include <map>
#include <regex>
#include <sstream>
namespace ffmpegpp::plugins::detail  {
    void require(bool ok, const std::string& message, const std::string& code)  {
        if (!ok) throw Error(code,message);
    }
    std::string text(const Json& j, std::size_t max, bool empty)  {
        require(j.is_string(), "Expected string");
        const auto s=j.get<std::string>();
        const auto q=QString::fromUtf8(s.data(),static_cast<qsizetype>(s.size()));
        require(static_cast<std::size_t>(q.size())<=max && (empty || !q.trimmed().isEmpty()) && s.find('\0')==std::string::npos,"Invalid text or text exceeds size limit");
        return s;
    }
    void keys(const Json& j, std::initializer_list<const char*> allowed)  {
        require(j.is_object(),"Expected object");
        for(const auto& [k,v]:j.items())  {
            (void)v;
            require(std::any_of(allowed.begin(),allowed.end(),[&](auto a) {
                return k==a;
            }),"Unknown field: "+k);
        }
    }
    void array(const Json& j, std::size_t max)  {
        require(j.is_array() && j.size()<=max,"Invalid array or too many entries");
    }
    void identifier(const Json& j, bool plugin)  {
        auto s=text(j,128);
        require(std::regex_match(s,std::regex(plugin?R"(^[a-z][a-z0-9]*([.-][a-z0-9]+)*[.][a-z0-9]+([.-][a-z0-9]+)*$)":R"(^[A-Za-z][A-Za-z0-9_.-]*$)")),"Invalid identifier: "+s);
    }
    void relativePath(const std::string& s)  {
        require(!s.empty() && s.size()<=240 && s.front()!='/' && std::regex_match(s,std::regex(R"(^[A-Za-z0-9_./-]+$)")),"Unsafe relative path","unsafe_path");
        std::istringstream stream(s);
        std::string part;
        require(s.back()!='/',"Unsafe trailing separator","unsafe_path");
        while(std::getline(stream,part,'/')) require(!part.empty() && part!="." && part!=".." && part.back()!='.' && !std::regex_search(part,std::regex(R"(^(con|prn|aux|nul|com[1-9]|lpt[1-9])([.]|$))",std::regex::icase)),"Unsafe path component","unsafe_path");
    }
    namespace  {
        std::vector<std::string> split(const std::string& s,char delimiter)  {
            std::istringstream in(s);
            std::string p;
            std::vector<std::string> out;
            while(std::getline(in,p,delimiter))out.push_back(p);
            return out;
        }
        bool numeric(const std::string& s) {
            return std::all_of(s.begin(),s.end(),[](char c) {
                return c>='0' && c<='9';
            });
        }
        int numberCompare(const std::string& a,const std::string& b) {
            if(a.size()!=b.size())return a.size()<b.size()?-1:1;
            return a==b?0:(a<b?-1:1);
        }
        struct Version  {
            std::vector<std::string> core,pre;
        };
        Version version(const std::string& s)  {
            require(s.size()<=256,"Version too long");
            std::smatch m;
            static const std::regex semanticVersion(R"(^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$)");
            require(std::regex_match(s,m,semanticVersion),"Invalid semantic version: "+s);
            Version v {
                {
                    m[1],m[2],m[3]
                },  {
                }
            };
            if(m[5].matched)v.pre=split(m[5],'.');
            for(auto& p:v.pre)require(!numeric(p)||p.size()==1||p.front()!='0',"Leading zero in prerelease");
            return v;
        }
        int compare(const Version& a,const Version& b)  {
            for(std::size_t i=0;i<3;i++)if(int c=numberCompare(a.core[i],b.core[i]);c)return c;
            if(a.pre.empty()||b.pre.empty())return a.pre.empty()==b.pre.empty()?0:(a.pre.empty()?1:-1);
            for(std::size_t i=0;i<std::min(a.pre.size(),b.pre.size());i++)  {
                auto& x=a.pre[i];
                auto& y=b.pre[i];
                int c=numeric(x)&&numeric(y)?numberCompare(x,y):(numeric(x)!=numeric(y)?(numeric(x)?-1:1):(x==y?0:(x<y?-1:1)));
                if(c)return c;
            }
            return a.pre.size()==b.pre.size()?0:(a.pre.size()<b.pre.size()?-1:1);
        }
        void integer(const Json& j,int low,int high) {
            require(j.is_number_integer() && j>=low && j<=high,"Invalid integer range");
        }
        void boolean(const Json& j) {
            require(j.is_boolean(),"Expected boolean");
        }
        void media(const Json& j) {
            require(j=="audio"||j=="video"||j=="image","Unknown media type");
        }
        void localizations(Json& j,std::initializer_list<const char*> names,std::initializer_list<int> sizes)  {
            if(!j.contains("localizations"))return;
            if(j["localizations"].is_null()) {
                j.erase("localizations");
                return;
            }
            auto& l=j["localizations"];
            require(l.is_object() && l.size()<=32,"Invalid localizations");
            Json normalized=Json::object();
            for(auto& [tag,values]:l.items()) {
                require(tag.size()<=63 && std::regex_match(tag,std::regex(R"(^[A-Za-z]{2,8}([-_][A-Za-z0-9]{1,8})*$)")),"Invalid locale");
                std::string canonical;
                auto parts=split(std::regex_replace(tag,std::regex("_"),"-"),'-');
                for(std::size_t i=0;i<parts.size();i++) {
                    auto p=parts[i];
                    std::transform(p.begin(),p.end(),p.begin(),[](unsigned char c) {
                        return static_cast<char>(std::tolower(c));
                    });
                    if(i && p.size()==2)std::transform(p.begin(),p.end(),p.begin(),[](unsigned char c) {
                        return static_cast<char>(std::toupper(c));
                    });
                    else if(i&&p.size()==4)p[0]=static_cast<char>(std::toupper(static_cast<unsigned char>(p[0])));
                    if(i)canonical+='-';
                    canonical+=p;
                }
                require(!normalized.contains(canonical),"Duplicate normalized locale");
                keys(values,names);
                require(!values.empty(),"Locale must contain display text");
                auto size=sizes.begin();
                for(auto name:names) {
                    if(values.contains(name))text(values[name],*size,std::string(name)=="fun"||std::string(name)=="Summary");
                    ++size;
                }
                normalized[canonical]=values;
            }
            if(normalized.empty())j.erase("localizations");
            else l=std::move(normalized);
        }
        void field(const Json& f) {
            keys(f, {
                "key","label","type","default","min","max","options","localizations"
            });
            identifier(f.at("key"));
            text(f.at("label"),256);
            auto type=text(f.at("type"),16);
            require(f.contains("default"),"Missing field default");
            const auto& d=f.at("default");
            if(type=="number"||type=="integer") {
                require(d.is_number()&&std::isfinite(d.get<double>()),"Invalid numeric default");
                auto exact=[](const Json& v) {
                    require(v.is_number()&&std::isfinite(v.get<double>())&&std::floor(v.get<double>())==v.get<double>()&&(v.is_number_integer()||std::abs(v.get<double>())<=9007199254740991.0),"Expected exact integer");
                };
                if(type=="integer")exact(d);
                for(auto bound: {
                    "min","max"
                })if(f.contains(bound)) {
                    require(f[bound].is_number()&&std::isfinite(f[bound].get<double>()),"Invalid bound");
                    if(type=="integer")exact(f[bound]);
                }
                if(f.contains("min"))require(d>=f["min"],"Default below minimum");
                if(f.contains("max"))require(d<=f["max"],"Default above maximum");
                if(f.contains("min")&&f.contains("max"))require(f["min"]<=f["max"],"Reversed bounds");
            }
            else  {
                require(!f.contains("min")&&!f.contains("max"),"Bounds on nonnumeric field");
                if(type=="boolean")boolean(d);
                else if(type=="string")text(d,16384,true);
                else if(type=="select") {
                    array(f.at("options"),128);
                    require(!f["options"].empty(),"Empty select options");
                    std::set<std::string> seen;
                    for(auto& o:f["options"])require(seen.insert(text(o,1024)).second,"Duplicate option");
                    require(seen.contains(text(d,1024)),"Invalid select default");
                }
                else require(false,"Unknown field type");
            }
            require(type=="select"||!f.contains("options"),"Options on nonselect field");
            auto copy=f;
            localizations(copy, {
                "label"
            }, {
                256
            });
        }
        void fields(const Json& list) {
            array(list,64);
            std::set<std::string> seen;
            for(auto& f:list) {
                field(f);
                require(seen.insert(f.at("key").get<std::string>()).second,"Duplicate field key");
            }
        }
    }
    bool versionMatches(const std::string& candidate,const std::string& constraint)  {
        auto v=version(candidate);
        require(!constraint.empty()&&constraint.size()<=1024,"Invalid constraint");
        std::istringstream in(constraint);
        std::string t;
        std::vector<std::string> tokens;
        while(in>>t)tokens.push_back(t);
        require(!tokens.empty()&&tokens.size()<=16,"Invalid comparator count");
        if(tokens==std::vector<std::string> {
            "*"
        })return true;
        bool result=true;
        for(auto& token:tokens) {
            std::smatch m;
            static const std::regex comparator(R"(^(>=|<=|>|<|=)?(.+)$)");
            require(std::regex_match(token,m,comparator),"Invalid comparator");
            auto c=compare(v,version(m[2]));
            std::string op=m[1];
            result=result&&(op==">="?c>=0:op=="<="?c<=0:op==">"?c>0:op=="<"?c<0:c==0);
        }
        return result;
    }
    Json basic(Json b) {
        keys(b, {
            "Name","Version","IsPreview","Summary","Author","Icon","localizations"
        });
        text(b.at("Name"),120);
        version(text(b.at("Version"),256));
        boolean(b.at("IsPreview"));
        text(b.at("Summary"),4096,true);
        if(b.contains("Author")) {
            if(b["Author"].is_null())b.erase("Author");
            else  {
                auto s=QString::fromStdString(text(b["Author"],120,true)).trimmed().toStdString();
                if(s.empty())b.erase("Author");
                else b["Author"]=s;
            }
        }
        if(b.contains("Icon")) {
            if(b["Icon"].is_null())b.erase("Icon");
            else  {
                auto p=text(b["Icon"],240);
                relativePath(p);
                require(std::regex_search(p,std::regex(R"([.](png|jpe?g|webp|gif)$)",std::regex::icase)),"Invalid icon extension");
            }
        }
        localizations(b, {
            "Name","Summary"
        }, {
            120,4096
        });
        return b;
    }
    Json node(Json n) {
        keys(n, {
            "id","name","fun","IsLogic","IO","input_types","output_type","schema_version","fields","localizations","default_color","output_policy","category","connection_rules","host_action","editor"
        });
        identifier(n.at("id"));
        text(n.at("name"),120);
        text(n.at("fun"),4096,true);
        boolean(n.at("IsLogic"));
        keys(n.at("IO"), {
            "inputs","outputs"
        });
        integer(n["IO"].at("inputs"),1,1);
        integer(n["IO"].at("outputs"),1,1);
        if(!n.contains("input_types"))n["input_types"]= {
            "video","audio","image"
        };
        array(n["input_types"],3);
        require(!n["input_types"].empty(),"No input types");
        std::set<std::string> seen;
        for(auto& t:n["input_types"]) {
            media(t);
            require(seen.insert(t.get<std::string>()).second,"Duplicate media type");
        }
        media(n.at("output_type"));
        if(!n.contains("schema_version"))n["schema_version"]=1;
        integer(n["schema_version"],1,1);
        if(!n.contains("fields"))n["fields"]=Json::array();
        fields(n["fields"]);
        if (n.contains("editor") || n.contains("host_action")) {
            require(n["input_types"] == Json::array({"video"}) && n["output_type"] == "video", "Expected video input and output");
            if (n.contains("editor")) require(n["editor"] == "visual_crop", "Unsupported host editor");
            const auto action = n.value("host_action", std::string{});
            if (action == "video.flip") {
                require(!n.contains("editor") && n["fields"].size() == 1, "Expected one flip axis");
                const auto& axis = n["fields"][0];
                require(axis.at("key") == "axis" && axis.at("type") == "select" &&
                        axis.at("options").get<std::set<std::string>>() == std::set<std::string>{"horizontal", "vertical"}, "Invalid axis options");
            } else {
                require(!n.contains("host_action") || (action == "video.crop" && n["fields"].size() == 4), "Invalid host action or fields");
                for (auto key : {"crop_x", "crop_y", "crop_w", "crop_h"})
                    require(std::any_of(n["fields"].begin(), n["fields"].end(), [&](const Json& field) {
                        return field.at("key") == key && field.at("type") == "integer";
                    }), "Crop editor requires integer crop_x, crop_y, crop_w and crop_h");
            }
        }
        for(auto& f:n["fields"])localizations(f, {
            "label"
        }, {
            256
        });
        localizations(n, {
            "name","fun"
        }, {
            120,4096
        });
        if(n.contains("default_color"))require(std::regex_match(text(n["default_color"],7),std::regex("^#[0-9A-Fa-f]{6}$")),"Invalid color");
        if(n.contains("output_policy")) {
            require(n["output_policy"]=="required"||n["output_policy"]=="optional","Invalid output policy");
            if(n["output_policy"]=="required")n.erase("output_policy");
        }
        if(n.contains("category")) {
            require(n["category"]=="source"||n["category"]=="analyze"||n["category"]=="output"||n["category"]=="transform"||n["category"]=="control","Invalid category");
            if(n["category"]=="transform")n.erase("category");
        }
        if(n.contains("connection_rules")) {
            auto& rules=n["connection_rules"];
            keys(rules, {
                "upstream","downstream"
            });
            for(auto side: {
                "upstream","downstream"
            })if(rules.contains(side)) {
                keys(rules[side], {
                    "deny"
                });
                auto& deny=rules[side].at("deny");
                array(deny,64);
                std::set<std::string> unique;
                for(auto& selector:deny) {
                    keys(selector, {
                        "builtin_type","plugin_id","node_id","category"
                    });
                    if(selector.size()==1&&selector.contains("builtin_type")) {
                        auto t=text(selector["builtin_type"],128);
                        require(model::pipelineTypeFromName(t).has_value()&&t!="plugin"&&t!="unknown","Invalid builtin selector");
                    }
                    else if(selector.size()==2&&selector.contains("plugin_id")&&selector.contains("node_id")) {
                        identifier(selector["plugin_id"],true);
                        identifier(selector["node_id"]);
                    }
                    else  {
                        require(selector.size()==1&&selector.contains("category"),"Invalid selector");
                        auto c=selector["category"];
                        require(c=="source"||c=="analyze"||c=="output"||c=="transform"||c=="control","Invalid selector category");
                    }
                    require(unique.insert(selector.dump()).second,"Duplicate selector");
                }
                if(deny.empty())rules.erase(side);
            }
        }
        return n;
    }
    std::set<std::string> requiredGrants(const Json& p) {
        keys(p, {
            "files","network"
        });
        auto f=p.value("files",Json::object());
        keys(f, {
            "read","write"
        });
        std::set<std::string> out;
        for(auto key: {
            "read","write"
        }) {
            auto v=f.value(key,Json(false));
            boolean(v);
            if(v==true)out.insert(std::string("files.")+key);
        }
        auto net=p.value("network",Json::array());
        array(net,32);
        for(auto& item:net) {
            auto s=text(item,2048);
            QUrl u(QString::fromStdString(s),QUrl::StrictMode);
            require(u.isValid()&&u.scheme()=="https"&&!u.host().isEmpty()&&!u.host().contains('*')&&u.userInfo().isEmpty()&&!u.hasQuery()&&!u.hasFragment()&&(u.path().isEmpty()||u.path()=="/")&&u.port(443)>0&&u.port(443)<=65535&&s.find('\\')==std::string::npos&&std::none_of(s.begin(),s.end(),[](unsigned char c) {
                return c<=32||c==127;
            }),"Invalid HTTPS origin");
            u.setPath("");
            if(u.port()==443)u.setPort(-1);
            require(out.insert("network:"+u.toString().toStdString()).second,"Duplicate origin");
        }
        return out;
    }
    std::string themeName(const Json& name, const std::string& locale) {
        const auto plain = [](const Json& value) {
            const auto s = text(value, 128);
            require(std::none_of(s.begin(), s.end(), [](unsigned char c) { return c < 32 || c == 127; }),
                    "Theme name must be plain text");
            return QString::fromStdString(s).trimmed().toStdString();
        };
        if (name.is_string()) return plain(name);
        require(name.is_object() && !name.empty() && name.size() <= 32, "Expected 1 to 32 theme names");
        static const std::regex tagPattern(R"(^[A-Za-z]{2,8}([-_][A-Za-z0-9]{1,8})*$)");
        const auto normalize = [](const std::string& tag) {
            return QString::fromStdString(tag).replace('_', '-').toLower().toStdString();
        };
        std::map<std::string, std::string> names;
        for (const auto& [tag, value] : name.items()) {
            require(tag.size() <= 63 && std::regex_match(tag, tagPattern), "Invalid theme name locale");
            require(names.emplace(normalize(tag), plain(value)).second, "Duplicate theme name locale");
        }
        auto tag = locale.size() <= 63 && std::regex_match(locale, tagPattern) ? normalize(locale) : "en";
        for (;;) {
            if (const auto it = names.find(tag); it != names.end()) return it->second;
            const auto separator = tag.rfind('-');
            if (separator == std::string::npos) break;
            tag.resize(separator);
        }
        return names.contains("en") ? names.at("en") : names.begin()->second;
    }
    namespace {
        void themes(const Json& declarations) {
            array(declarations, 64);
            std::set<std::string> ids;
            static const std::regex idPattern(R"(^[A-Za-z0-9][A-Za-z0-9._:-]*$)");
            static const std::regex colorPattern(R"(^#[Ff]{2}[0-9A-Fa-f]{6}$)");
            for (const auto& theme : declarations) {
                require(!theme.contains("wallpaper"), "Qt does not support plugin wallpapers", "capability_unavailable");
                keys(theme, {"kind", "schema_version", "id", "name", "values"});
                require(theme.at("kind") == "ffmpegpp.theme", "Expected an ffmpegpp.theme declaration");
                integer(theme.at("schema_version"), 1, 1);
                const auto id = text(theme.at("id"), 128);
                require(std::regex_match(id, idPattern) && ids.insert(id).second, "Invalid or duplicate theme ID");
                themeName(theme.at("name"), "en");
                const auto& values = theme.at("values");
                require(values.is_object() && !values.empty() && values.size() <= 64, "Expected 1 to 64 theme values");
                for (const auto& [key, value] : values.items()) {
                    if (key == "theme_color" || key == "theme_color2" || key == "surface_color" || key == "page_color" ||
                        key == "raised_color" || key == "text_color" || key == "muted_color" || key == "outline_color" ||
                        key == "selection_color" || key == "focus_color" || key == "accent_color") {
                        if (key == "theme_color2" && value.is_null()) continue;
                        require(value.is_string() && std::regex_match(text(value, 9), colorPattern),
                                "Expected an opaque #FFRRGGBB theme color");
                    } else if (key == "card_radius" || key == "control_radius") {
                        integer(value, 0, 32);
                    } else if (key == "font_size") {
                        require(value.is_number() && value >= 12 && value <= 24, "Invalid font size");
                    } else if (key == "font_weight_index" || key == "font_weight") {
                        integer(value, 0, 4);
                        require(!values.contains("font_weight_index") || values["font_weight_index"] == value, "Conflicting font weight");
                    } else if (key == "font_family") {
                        const auto family = text(value, 120);
                        require(family.find_first_of("\r\n\t") == std::string::npos, "Invalid font family");
                    } else if (key == "use_theme_color" || key == "dark_mode" || key == "pure_black_background" || key == "disable_animations") {
                        boolean(value);
                    } else if (key == "canvas_bg") {
                        require(value == "global" || value == "gray" || value == "black" || value == "white",
                                "Invalid canvas background");
                    } else if (key == "theme_preset") {
                        require(value == "material", "Qt supports only the material theme preset", "capability_unavailable");
                    } else {
                        const auto field = key.size() <= 64 && std::regex_match(key, idPattern) ? ": " + key : "";
                        throw Error("capability_unavailable", "Unsupported Qt theme field" + field);
                    }
                }
            }
        }
    }
    bool supportsPlatform(const Json& m) {
        if (!m.contains("platforms")) return true;
        const auto& targets = m.at("platforms");
        array(targets, 4);
        std::set<std::string> seen;
        require(!targets.empty(), "Empty platforms list");
        for (const auto& os : targets) {
            require(os == "windows" || os == "macos" || os == "linux" || os == "android", "Unknown target platform");
            require(seen.insert(os.get<std::string>()).second, "Duplicate platform");
        }
        return seen.contains(platform);
    }
    void manifest(const Json& m,const std::string& app) {
        keys(m, {
            "format_version","id","api_version","app_version","Basic_info","module","Node_info","permissions","limits","dependencies","settings","required_capabilities","themes","ai_configs","language_packs","icon_packs","skill_packs","languages","platforms"
        });
        integer(m.at("format_version"),1,1);
        integer(m.at("api_version"),hostApiVersion,hostApiVersion);
        identifier(m.at("id"),true);
        basic(m.at("Basic_info"));
        require(versionMatches(app,text(m.at("app_version"),1024)),"Application version incompatible","app_incompatible");
        if (m.contains("themes")) themes(m["themes"]);
        for(auto k: {
            "ai_configs","icon_packs","skill_packs"
        })if(m.contains(k))  {
            array(m[k],64);
            require(m[k].empty(),std::string("Contribution unavailable in node catalog host: ")+k,"capability_unavailable");
        }
        auto caps=m.value("required_capabilities",Json::array());
        array(caps,32);
        std::set<std::string> unique;
        for(auto& c:caps) {
            auto s=text(c,128);
            require(unique.insert(s).second,"Duplicate capability");
            require(s=="settings.v1"||s=="default_color.v1"||s=="file_context.v1"||s=="optional_output.v1"||s=="connection_rules.v1"||s=="host_nodes.v1"||s=="plugin_languages.v1"||s=="language_packs.v1"||s==qtUiStringsCapability,"Unsupported required capability: "+s,"capability_unavailable");
        }
        supportsPlatform(m);
        const auto locale = [](const Json& value) {
            auto tag = text(value, 63);
            static const std::regex pattern(R"(^[a-zA-Z]{2,8}([-_][a-zA-Z0-9]{1,8})*$)");
            require(std::regex_match(tag, pattern), "Invalid language tag");
            return QString::fromStdString(tag).toLower().replace('_', '-').toStdString();
        };
        for (auto key : {"languages", "language_packs"}) {
            const bool packs = std::string_view(key) == "language_packs";
            if (!m.contains(key)) continue;
            const auto& list = m[key];
            array(list, packs ? 64 : 32);
            require(list.empty() || unique.contains(packs ? "language_packs.v1" : "plugin_languages.v1"), "Missing language capability");
            std::set<std::string> tags;
            for (const auto& entry : list) {
                require(tags.insert(locale(packs ? entry.at("locale") : entry)).second, "Duplicate locale");
                if (!packs) continue;
                keys(entry, {"kind","schema_version","locale","name","fallback","direction","strings"});
                require(entry.at("kind") == "ffmpegpp.language", "Invalid language kind");
                integer(entry.at("schema_version"), 1, 1);
                text(entry.at("name"), 120);
                require(!entry.contains("fallback") || entry["fallback"] == "en" || entry["fallback"] == "zh", "Invalid language fallback");
                require(!entry.contains("direction") || entry["direction"] == "rtl" || entry["direction"] == "ltr", "Invalid language direction");
                const auto& strings = entry.at("strings");
                require(strings.is_object() && !strings.empty() && strings.size() <= 4096 && strings.dump().size() <= 192*1024, "Invalid language dictionary");
                static const std::regex name(R"(^[A-Za-z][A-Za-z0-9_]{0,127}$)");
                for (const auto& [id, value] : strings.items()) {
                    require(id.size() <= 128 && std::regex_match(id, name), "Invalid language key");
                    text(value, 8192, true);
                }
            }
        }
        auto nodes=m.value("Node_info",Json::array());
        array(nodes,128);
        unique.clear();
        for(auto& n:nodes) {
            node(n);
            require(m.contains("module") != n.contains("host_action"), "Expected either module or host_action");
            if(n.contains("host_action") || n.contains("editor"))
                require(std::find(caps.begin(), caps.end(), Json("host_nodes.v1")) != caps.end(), "Missing host_nodes.v1 capability");
            require(unique.insert(n.at("id").get<std::string>()).second,"Duplicate node");
            for(auto pair: {
                std::pair {
                    "default_color","default_color.v1"
                }, {
                    "output_policy","optional_output.v1"
                }, {
                    "connection_rules","connection_rules.v1"
                }
            })if(n.contains(pair.first))require(std::find(caps.begin(),caps.end(),Json(pair.second))!=caps.end(),"Missing required capability declaration");
        }
        if(m.contains("module")) {
            auto p=text(m["module"],240);
            relativePath(p);
            require(p.ends_with(".wasm"),"Module must end .wasm");
        }
        requiredGrants(m.value("permissions",Json::object()));
        auto l=m.value("limits",Json::object());
        keys(l, {
            "memory_mb","time_ms","fuel"
        });
        integer(l.value("memory_mb",Json(16)),1,64);
        integer(l.value("time_ms",Json(1000)),1,5000);
        integer(l.value("fuel",Json(1000000)),1,10000000);
        auto deps=m.value("dependencies",Json::array());
        array(deps,32);
        unique.clear();
        for(auto& d:deps) {
            keys(d, {
                "id","version"
            });
            identifier(d.at("id"),true);
            auto id=d["id"].get<std::string>();
            require(id!=m["id"].get<std::string>()&&unique.insert(id).second,"Self or duplicate dependency");
            versionMatches("0.0.0",text(d.at("version"),1024));
        }
        if(m.contains("settings")) {
            auto& s=m["settings"];
            keys(s, {
                "schema_version","fields","name"
            });
            if (s.contains("name")) text(s.at("name"), 120);
            integer(s.at("schema_version"),1,1);
            fields(s.at("fields"));
            require(std::find(caps.begin(),caps.end(),Json("settings.v1"))!=caps.end(),"Settings capability not declared");
        }
    }
}
// namespace ffmpegpp::plugins::detail
