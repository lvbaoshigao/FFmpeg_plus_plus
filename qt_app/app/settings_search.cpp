#include "settings_search.h"
#include "general_settings.h"

#include <QHash>
#include <QAbstractButton>
#include <QComboBox>
#include <QLabel>
#include <QLineEdit>
#include <QPointer>
#include <QRegularExpression>
#include <QStringView>
#include <QWidget>

#include <algorithm>
#include <array>

namespace ffmpegpp::app {
namespace {
QString normalize(const QString& value) {
    QString result;
    const auto folded = value.normalized(QString::NormalizationForm_KD).toCaseFolded();
    result.reserve(folded.size());
    for (const auto character : folded) {
        if (character.isLetterOrNumber()) result.append(character);
    }
    return result;
}

const QHash<QString, QStringList>& aliases() {
    static const auto result = [] {
        // Each group describes one setting or concept; aliases do not turn a
        // multi-term query into OR. Keep this independent of the current locale.
        const auto groups = std::to_array<const char*>({
            "快捷键|热键|键位|shortcuts|shortcut|hotkey|keybinding|keybindings",
            "编辑器|节点编辑器|editor|node editor",
            "自动保存|自动存储|草稿|autosave|auto save|draft|drafts",
            "预加载|预热|preload|prewarm",
            "缓存|清缓存|cache|cleanup|purge",
            "语言|语种|language|locale",
            "应用语言|界面语言|application language|interface language|ui language",
            "插件语言|plugin language",
            "插件|扩展|plugin|plugins|extension|extensions",
            "减少动态效果|减少动画|reduce motion|reduced motion",
            "节点库排列|节点排列|node library layout|node layout",
            "逻辑门符号标准|逻辑门|logic gate symbols|logic gates",
            "后端|处理环境|运行环境|backend|runtime",
            "应用数据目录|数据目录|application data directory|data directory",
            "日志|诊断|logs|log|diagnostics",
            "版本更新|检查更新|更新|updates|update|check updates",
            "赞助|捐赠|sponsor|sponsorship|donate|donation",
            "引用|致谢|credits|references|acknowledgements",
            "广告|ads|advertisements",
            "模型|model|models",
            "提供商|服务商|provider|providers",
            "接口地址|端点|endpoint|api endpoint",
            "密钥|秘钥|api key|apikey|credentials",
            "系统提示词|system prompt",
            "任务队列|队列|task queue|queue",
            "并发|并行|concurrency|parallel",
            "快速模式|快捷模式|quick mode",
            "项目|projects|project",
            "播放器|播放|player|playback|ffplay",
            "媒体探测|探测|media probe|probe|ffprobe",
            "最大输出|输出上限|max tokens|output budget",
            "上下文窗口|context window",
        });
        QHash<QString, QStringList> entries;
        for (const auto* group : groups) {
            QStringList values;
            for (const auto& value : QString::fromUtf8(group).split(QLatin1Char('|'))) {
                const auto term = normalize(value);
                if (!values.contains(term)) values.append(term);
            }
            for (const auto& value : values) entries.insert(value, values);
        }
        return entries;
    }();
    return result;
}

bool asciiWord(QStringView word) {
    return std::all_of(word.begin(), word.end(), [](QChar character) {
        return character >= QLatin1Char('a') && character <= QLatin1Char('z');
    });
}

// One insertion, deletion, substitution, or adjacent transposition. Linear
// work and a small ASCII-only query bound avoid fuzzy matches on CJK or IDs.
bool oneEditApart(QStringView first, QStringView second) {
    if (qAbs(first.size() - second.size()) > 1) return false;
    const auto shorter = first.size() <= second.size() ? first : second;
    const auto longer = first.size() <= second.size() ? second : first;
    qsizetype start = 0;
    while (start < shorter.size() && shorter.at(start) == longer.at(start)) ++start;
    if (start == shorter.size()) return longer.size() > shorter.size();
    if (shorter.size() != longer.size()) return shorter.mid(start) == longer.mid(start + 1);
    if (shorter.mid(start + 1) == longer.mid(start + 1)) return true;
    return start + 1 < shorter.size() && shorter.at(start) == longer.at(start + 1)
        && shorter.at(start + 1) == longer.at(start)
        && shorter.mid(start + 2) == longer.mid(start + 2);
}

struct SearchField {
    explicit SearchField(const QString& text) : value(normalize(text)) {
        static const QRegularExpression separators(QStringLiteral("[^\\p{L}\\p{N}]+"));
        for (const auto& word : text.split(separators, Qt::SkipEmptyParts)) words.append(normalize(word));
    }
    int match(const QString& term, bool fuzzy) const {
        const auto at = value.indexOf(term);
        if (at >= 0) return value == term ? 90 : at == 0 ? 80 : 70;
        int best = -1;
        const auto alternatives = aliases().value(term);
        for (const auto& alias : alternatives) {
            if (alias == term) continue;
            const auto offset = value.indexOf(alias);
            if (offset >= 0) best = (std::max)(best, value == alias ? 48 : offset == 0 ? 42 : 36);
        }
        if (best >= 0 || !fuzzy || term.size() < 4 || term.size() > 64 || !asciiWord(term)) return best;
        if (asciiWord(value) && oneEditApart(term, value)) return 20;
        for (const auto& word : words) {
            if (asciiWord(word) && oneEditApart(term, word)) return 18;
        }
        return -1;
    }
    QString value;
    QStringList words;
};

struct WeightedField {
    SearchField field;
    int bonus = 0;
    bool fuzzy = true;
};

int score(const QList<WeightedField>& fields, const QStringList& terms) {
    int total = 0;
    for (const auto& term : terms) {
        int best = -1;
        for (const auto& field : fields) {
            const int hit = field.field.match(term, field.fuzzy);
            if (hit >= 0) best = (std::max)(best, hit + field.bonus);
        }
        if (best < 0) return -1;
        total += best;
    }
    return total;
}

// Use the same static documents for the home search and the settings page.
// Nested cards are individual destinations. Their parent takes the best score
// of its children, so terms from unrelated cards cannot produce a false match.
struct IndexedPanel {
    QString id;
    SettingsSearchDocument document;
    QString parent;
};

const QList<IndexedPanel>& panels() {
    static const QList<IndexedPanel> entries = [] {
        QList<IndexedPanel> result;
        const auto add = [&result](const char* id, const char* title, const char* english,
                                   const char* keywords, const char* section, const char* alternate,
                                   const char* parent = "") {
            result.append({QString::fromLatin1(id), {QString::fromUtf8(title), QString::fromUtf8(english),
                QString::fromUtf8(keywords).split(QLatin1Char('|')), QString::fromUtf8(section),
                QString::fromUtf8(alternate)}, QString::fromLatin1(parent)});
        };
        add("settings_appearance_panel", "界面", "Interface",
            "自定义双色 主色 辅色 颜色选择器 取色器 色盘 HEX custom two-tone primary color secondary color color picker "
            "外观 界面主题 插件主题 插件配色 莫奈取色 系统强调色 海蓝 青绿 鸢紫 琥珀 明暗模式 深灰 黑色 亮色 暗色 浅色 深色 纯黑背景 pure black background 减少动态效果 动画 插件主题 恢复默认配色 "
            "monet material system accent color source ocean blue jade violet amber plugin themes palette color mode appearance interface theme dark gray black light reduced motion animations",
            "通用", "General");
        add("settings_language_panel", "语言", "Language",
            "应用语言 界面语言 插件语言 跟随 中文 英文 interface application language plugin language locale follow Chinese English zh en",
            "通用", "General", "settings_general_panel");
        add("settings_behavior_panel", "行为", "Behavior",
            "关闭预加载 页面回收 内存 缓存 no preload unload inactive pages memory cache lifecycle",
            "通用", "General", "settings_general_panel");
        add("settings_experimental_panel", "实验性功能", "Experimental features",
            "插件 开关 启用插件系统 插件安装位置 更改目录 路径 plugin plugins installation folder directory path enable disable experimental /plugin", "实验性功能", "Experimental features");
        add("settings_about_panel", "关于与常用链接", "About and useful links",
            "开源地址 博客 版本发布 更新 version source GitHub repository blog links releases updates",
            "通用", "General", "settings_general_panel");
        add("settings_runtime_panel", "FFmpeg 与文件路径", "FFmpeg and file paths",
            "FFmpeg 路径 FFprobe 默认输出目录 中间文件目录 临时 批量源探测并行数 并发 解析 安装 卸载 选择 检测 硬件加速 下载 "
            "probe threads default output directory path runtime intermediate temporary install uninstall environment hardware acceleration download",
            "处理环境", "Processing tools");
        add("settings_task_panel", "任务队列与通知", "Task queue and notifications",
            "最大并行任务数 并发 自动 系统通知 托盘 完成 失败 保存设置 恢复默认 tasks concurrent concurrency system notification tray complete fail reset",
            "处理环境", "Processing tools");
        add("settings_editing_mode_panel", "编辑模式", "Editing mode",
            "默认编辑方式 节点模式 快速模式 快速配置 default editor mode quick mode configuration nodes", "节点编辑器", "Node editor");
        add("settings_canvas_panel", "画布显示", "Canvas display",
            "节点|node|画布与网格 Canvas and grid 画布背景 深灰 黑色 亮色 显示网格 网格样式 线网格 点网格 点阵 网格线 吸附网格 自由拖动 拖动对齐网格 多选 显示小地图 "
            "grid style lines dots snap to grid free drag dragging minimap canvas display background gray black light", "节点编辑器", "Node editor");
        add("settings_interaction_panel", "鼠标操作", "Mouse controls",
            "拖动画布按键 平移 框选 左键 右键 滚轮 缩放 canvas mouse pan selection zoom drag",
            "节点编辑器", "Node editor", "settings_editor_preferences");
        add("settings_node_style_panel", "节点与逻辑门", "Nodes and logic gates",
            "节点库排列 传统 列表 元素布局 逻辑门符号标准 node library layout list traditional logic gate symbols ansi ieee iec",
            "节点编辑器", "Node editor", "settings_editor_preferences");
        add("settings_recovery_panel", "本地草稿", "Local drafts",
            "自动保存恢复草稿 草稿保存间隔 10秒 30秒 1分钟 2分钟 5分钟 停止编辑 本地恢复 autosave draft interval recovery seconds minutes idle", "节点编辑器", "Node editor", "settings_editor_preferences");
        add("settings_shell_shortcuts", "快捷键", "Keyboard shortcuts",
            "自定义快捷键 键盘 热键 主界面 导航 节点编辑器 画布快捷键 全选 反选 复制 粘贴 删除 撤销 重做 适应画布 自动布局 对齐 分布 隐藏逻辑 端口探测 "
            "搜索素材 任务 队列 启动 暂停 停止 配置库 插件 日志 keyboard shortcuts hotkeys canvas editor navigation task queue presets plugins "
            "select copy paste duplicate delete undo redo fit arrange align logic probe", "快捷键", "Keyboard shortcuts");
        add("ai_settings_panel", "AI 提供商", "AI providers",
            "API 密钥 模型 接口地址 端点 上下文窗口 最大输出 轮换 请求头 代理 超时 余额 测试连接 "
            "OpenAI Anthropic provider models api key endpoint context window max tokens rotation headers proxy timeout balance connection",
            "AI 与 MCP", "AI and MCP");
        add("ai_behavior_settings_panel", "AI 聊天行为", "AI chat behavior",
            "助手 权限 工具 读取 写入 自动批准 思考 系统提示词 标题提示词 批准模式 图应用方式 "
            "chat access tools approve thinking system prompt title prompt approval mode permissions graph mode", "AI 与 MCP", "AI and MCP");
        add("mcp_settings_panel", "MCP 服务", "MCP service",
            "本地 主机 端口 JSON RPC 监听地址 访问令牌 认证 文件系统 连接 权限 tools server listen host port token authentication filesystem access permissions",
            "AI 与 MCP", "AI and MCP");
        add("maintenance_settings_panel", "诊断与维护", "Diagnostics and maintenance",
            "诊断与日志 调试 日志保存目录 非常详细的日志 清理缓存 节点使用频次 重置使用次数 缩略图 波形 "
            "保存日志到文件 当前窗口日志 轮转备份 内存日志 波形图片 清空当前日志 logs directory debug verbose cache cleanup node usage frequency thumbnails waveform rotate export", "存储与诊断", "Storage and diagnostics");
        add("update_settings_panel", "版本与更新", "Version and updates",
            "检查更新来源 更新源 Beta 预发布 GitHub 蓝奏云 update source version releases", "版本更新", "Updates");
        add("settings_environment_panel", "环境与存储", "Environment and storage",
            "应用数据目录 后端库路径 backend library path application data directory", "存储与诊断", "Storage and diagnostics");
        return result;
    }();
    return entries;
}
// Registered documents contain UI vocabulary only and have the fixed panel IDs
// above as keys. Rebuilding settings replaces their entries instead of growing a cache.
QHash<QString, QList<SearchField>>& fieldVocabulary() {
    static QHash<QString, QList<SearchField>> documents;
    return documents;
}
QString staticVocabulary(QWidget* widget) {
    const auto sources = widget->property("ffmpegpp.i18nSources").toMap();
    const auto templates = widget->property("ffmpegpp.i18nTemplates").toMap();
    const bool data = widget->property(general_settings::translationDataProperty).toBool();
    QStringList texts;
    for (const auto* name : {"text", "toolTip", "accessibleName", "accessibleDescription", "placeholderText"}) {
        const QString key = QLatin1String(name);
        if ((data && (key == "text" || key == "toolTip")) || (qobject_cast<QLineEdit*>(widget) && key == "text")) continue;
        const auto specification = templates.value(key).toMap();
        const auto source = specification.isEmpty() ? sources.value(key).toString() : specification.value("source").toString();
        if (source.isEmpty()) continue;
        texts << builtInUiVocabulary(source);
    }
    if (const auto* combo = qobject_cast<QComboBox*>(widget); combo &&
        widget->property(general_settings::translationItemsProperty).toBool() && !data)
        for (int index=0; index<combo->count(); ++index) texts << builtInUiVocabulary(combo->itemText(index));
    texts.removeDuplicates();
    return texts.join(' ');
}
int panelScore(const IndexedPanel& panel, const QString& query) {
    if (query.trimmed().isEmpty()) return 0;
    int best = settingsSearchScore(panel.document, query);
    const auto terms = settingsSearchTerms(query);
    const auto& document = panel.document;
    QList<WeightedField> context{{SearchField(document.title),12,true}, {SearchField(document.alternateTitle),8,true},
        {SearchField(document.section),-5,false}, {SearchField(document.alternateSection),-6,false}};
    const auto fields = fieldVocabulary().value(panel.id);
    for (const auto& field : fields) {
        // Reuse normalized fields. Keep terms from unrelated fields separate.
        context.append({field,0,true});
        best = qMax(best, score(context,terms));
        context.removeLast();
    }
    return best;
}
int filterSinglePanel(QWidget* panel, const IndexedPanel& entry, const QString& query) {
    if (query.isEmpty()) {
        panel->setProperty("settingsSearchTarget", {});
        return 0;
    }
    int best = panelScore(entry, query);
    int targetScore = -1;
    QWidget* target = nullptr;
    for (auto* field : panel->findChildren<QWidget*>()) {
        const auto text = field->property("settingsSearchStaticText").toString();
        if (text.isEmpty()) continue;
        // The field must contribute a match. A panel title alone should not
        // select an arbitrary control at the bottom of a long card.
        const int score = settingsSearchScore(text, query);
        if (score < 0) continue;
        const auto* label = qobject_cast<QLabel*>(field);
        auto* candidate = label && label->buddy() ? label->buddy() : field;
        if (candidate->isHidden()) continue;
        if (score > targetScore) { targetScore=score; target=candidate; }
    }
    panel->setProperty("settingsSearchTarget", QVariant::fromValue<QObject*>(target));
    return best;
}
} // namespace

QStringList settingsSearchTerms(const QString& query) {
    const auto normalized = normalize(query);
    if (normalized.isEmpty()) return {};
    if (aliases().contains(normalized)) return {normalized};
    static const QRegularExpression separators(QStringLiteral("[\\s,，、;；]+"));
    QStringList parts;
    for (const auto& part : query.normalized(QString::NormalizationForm_KC).split(separators, Qt::SkipEmptyParts)) {
        const auto term = normalize(part);
        if (!term.isEmpty()) parts.append(term);
    }
    QStringList terms;
    for (qsizetype index = 0; index < parts.size();) {
        QString term = parts.at(index);
        qsizetype consumed = 1;
        QString phrase = term;
        // Curated aliases contain at most four words. Greedy longest phrases
        // preserve "auto save cache" as two concepts with AND semantics.
        for (qsizetype length = 2; length <= 4 && index + length <= parts.size(); ++length) {
            phrase += parts.at(index + length - 1);
            if (aliases().contains(phrase)) { term = phrase; consumed = length; }
        }
        if (!terms.contains(term)) terms.append(term);
        index += consumed;
    }
    return terms;
}

int settingsSearchScore(const QString& document, const QString& query) {
    return score({{SearchField(document), 0, true}}, settingsSearchTerms(query));
}

int settingsSearchScore(const SettingsSearchDocument& document, const QString& query) {
    QList<WeightedField> fields{{SearchField(document.title), 12, true},
        {SearchField(document.alternateTitle), 8, true},
        {SearchField(document.section), -5, false}, {SearchField(document.alternateSection), -6, false}};
    for (const auto& keyword : document.keywords) fields.append({SearchField(keyword), 0, true});
    return score(fields, settingsSearchTerms(query));
}

bool settingsSearchMatches(const QString& document, const QString& query) {
    return settingsSearchScore(document, query) >= 0;
}

bool settingsSearchMatches(const SettingsSearchDocument& document, const QString& query) {
    return settingsSearchScore(document, query) >= 0;
}

QList<SettingsSearchHit> searchSettingsPanels(const QString& query) {
    QList<SettingsSearchHit> hits;
    const bool english = applicationLanguage() == QStringLiteral("en");
    for (const auto& panel : panels()) {
        const int score = panelScore(panel, query);
        if (score >= 0) hits.append({panel.id, english ? panel.document.alternateTitle : localize(panel.document.title), score,
                                     english ? panel.document.alternateSection : localize(panel.document.section)});
    }
    std::stable_sort(hits.begin(), hits.end(), [](const auto& a, const auto& b) { return a.score > b.score; });
    return hits;
}

QString settingsPanelKeywords(const QString& panelId) {
    for (const auto& panel : panels()) {
        if (panel.id != panelId) continue;
        const auto& doc = panel.document;
        return doc.title + QLatin1Char(' ') + doc.alternateTitle + QLatin1Char(' ') + doc.keywords.join(QLatin1Char(' '));
    }
    return {};
}

void prepareSettingsSearch(QWidget* root) {
    translateWidgetTree(root);
    for (const auto& entry : panels()) {
        auto* panel = root->objectName() == entry.id ? root : root->findChild<QWidget*>(entry.id);
        if (!panel) continue;
        QList<SearchField> texts;
        for (auto* widget : panel->findChildren<QWidget*>()) {
            auto text = staticVocabulary(widget);
            if (const auto* label = qobject_cast<QLabel*>(widget); label && label->buddy())
                text += ' ' + staticVocabulary(label->buddy());
            text = text.simplified();
            widget->setProperty("settingsSearchStaticText", text);
            if (!text.isEmpty()) texts.emplaceBack(text);
        }
        fieldVocabulary().insert(entry.id, texts);
    }
}

int filterSettingsPanel(QWidget* panel, const QString& query) {
    int best = -1;
    QWidget* target = nullptr;
    for (const auto& entry : panels()) {
        if (entry.id == panel->objectName()) return filterSinglePanel(panel, entry, query);
        if (entry.parent != panel->objectName()) continue;
        if (auto* group = panel->findChild<QWidget*>(entry.id, Qt::FindDirectChildrenOnly)) {
            const int score = filterSinglePanel(group, entry, query);
            group->setVisible(score >= 0);
            if (score > best) {
                best = score;
                target = qobject_cast<QWidget*>(group->property("settingsSearchTarget").value<QObject*>());
                if (!target) target = group;
            }
        }
    }
    panel->setProperty("settingsSearchTarget", QVariant::fromValue<QObject*>(target));
    return best;
}
} // namespace ffmpegpp::app
