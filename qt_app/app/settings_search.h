#pragma once

#include <QString>
#include <QStringList>

namespace ffmpegpp::app {

// Only supply static UI labels, descriptions, and curated keywords. Never add
// edit contents, credentials, file paths, user model names, or saved drafts.
struct SettingsSearchDocument {
    QString title;
    QString alternateTitle;
    QStringList keywords;
    QString section;
    QString alternateSection;
};

// Case/width/diacritic folding and punctuation normalization. Known compound
// aliases stay together; remaining terms use AND semantics. Terms are unique.
[[nodiscard]] QStringList settingsSearchTerms(const QString& query);
// -1 means no match, 0 means an empty query, positive scores rank best first.
// Exact text outranks aliases, which outrank one ASCII edit (length >= 4).
[[nodiscard]] int settingsSearchScore(const QString& document, const QString& query);
[[nodiscard]] int settingsSearchScore(const SettingsSearchDocument& document, const QString& query);
[[nodiscard]] bool settingsSearchMatches(const QString& document, const QString& query);
[[nodiscard]] bool settingsSearchMatches(const SettingsSearchDocument& document, const QString& query);

} // namespace ffmpegpp::app
