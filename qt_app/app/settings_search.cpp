#include "settings_search.h"

#include <QHash>
#include <QRegularExpression>
#include <QStringView>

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
} // namespace ffmpegpp::app
