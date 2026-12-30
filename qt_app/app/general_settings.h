#pragma once

#include <QString>
#include <QStringList>
#include <QMap>

class QObject;

class QWidget;

namespace ffmpegpp::app {

class EditorWorkspace;

namespace general_settings {
inline constexpr auto languageKey = "ui/language";
inline constexpr auto pluginLanguageKey = "plugins/language";
inline constexpr auto pluginsEnabledKey = "plugins/enabled";
inline constexpr auto noPreloadKey = "ui/noPreload";

// Observe QEvent::DynamicPropertyChange on qApp; revision is published last.
inline constexpr auto languageProperty = "ffmpegpp.applicationLanguage";
inline constexpr auto pluginLanguageProperty = "ffmpegpp.pluginLanguage";
inline constexpr auto effectivePluginLanguageProperty = "ffmpegpp.effectivePluginLanguage";
inline constexpr auto pluginsEnabledProperty = "ffmpegpp.pluginsEnabled";
inline constexpr auto noPreloadProperty = "ffmpegpp.noPreload";
inline constexpr auto revisionProperty = "ffmpegpp.generalSettingsRevision";
inline constexpr auto searchKeywordsProperty = "settingsSearchKeywords";
// Mark user-owned display values; placeholders and accessibility stay translatable.
// Combo items are translated only when explicitly opted in (and not marked data).
inline constexpr auto translationDataProperty = "ffmpegpp.i18nData";
inline constexpr auto translationItemsProperty = "ffmpegpp.i18nItems";
} // namespace general_settings

// Call after EditorWorkspace construction, before constructing translated routes.
// Installs the application translator and publishes the preferences, without
// accessing MainWindow menus, changing graph data, or applying appearance.
void initializeGeneralSettings(EditorWorkspace* editor);

[[nodiscard]] QString applicationLanguage();
[[nodiscard]] QString pluginLanguage(); // Empty means follow the application.
[[nodiscard]] QString effectivePluginLanguage(); // For CatalogOptions::locale.
[[nodiscard]] bool pluginsEnabled();
[[nodiscard]] bool noPreload(); // The MainWindow route cache owns the lifecycle effect.

// Persist immediately; false means invalid language or a QSettings write error.
// Language changes apply to visible UI in this session even if persistence fails.
bool applyApplicationLanguage(const QString& language);
bool setPluginLanguage(const QString& language);
bool setPluginsEnabledPreference(bool enabled);
bool setNoPreload(bool disabled);
// Publish after an existing menu or another settings surface writes these keys.
void notifyGeneralSettingsChanged();
void reloadPluginLanguages();

// Built-in Chinese/English UI dictionary. Unknown strings pass through.
// Verified language packs overlay translated labels with a built-in fallback.
// Localize templates BEFORE substituting user data. Never translate values.
[[nodiscard]] QString localize(const QString& text);
// Complete Qt vocabulary key: qt + first 16 lowercase SHA-256 hex characters
// of the canonical Chinese source's UTF-8 bytes. Named v1 keys remain supported.
[[nodiscard]] QString languagePackKey(const QString& source);
// Canonical Chinese -> built-in English, for auditing full Qt language packs.
[[nodiscard]] QMap<QString, QString> languagePackCatalog();
// Returns built-in bilingual UI vocabulary only. Unknown or user-owned text is rejected.
[[nodiscard]] QString builtInUiVocabulary(const QString& text);
// Render a canonical UI template once and again on LanguageChange. Arguments
// remain opaque, including percent placeholders, paths, model names and drafts.
// Call again whenever the state/arguments change. Does not add search keywords.
void setLocalizedText(QObject* object, const QString& source,
                      const QStringList& arguments = {}, const char* property = "text");
[[nodiscard]] QString localizedText(const QString& source, const QStringList& arguments = {});
// Retranslate display properties, actions, local combo options, navigation rows,
// and tabs, including window titles and accessibility. Does not alter edit text,
// user models, object names, route UserRole, or stored navigation UserRole + 1.
// Call after creating a lazy route or changing a dynamic label.
void translateWidgetTree(QWidget* root);

QWidget* createExperimentalSettingsPanel(EditorWorkspace* editor, QWidget* parent);
QWidget* createGeneralSettingsPanel(EditorWorkspace* editor, QWidget* parent);
// Sections and root expose bilingual settingsSearchKeywords for the page search.
// This optional helper filters this panel's three internal sections.
void filterGeneralSettingsPanel(QWidget* panel, const QString& query);

} // namespace ffmpegpp::app
