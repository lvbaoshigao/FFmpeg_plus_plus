#pragma once

#include <QList>
#include <QString>
#include <QStringList>

class QWidget;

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

struct SettingsSearchHit {
    QString panelId;
    QString title;
    int score;
    QString section;
};

// Uses only the static panel index. No settings widgets need to exist.
[[nodiscard]] QList<SettingsSearchHit> searchSettingsPanels(const QString& query);
[[nodiscard]] QString settingsPanelKeywords(const QString& panelId);
// Capture static translated labels and fixed options once, excluding user data.
void prepareSettingsSearch(QWidget* panel);
// Return the best score and filter any nested groups on an existing page.
[[nodiscard]] int filterSettingsPanel(QWidget* panel, const QString& query);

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
