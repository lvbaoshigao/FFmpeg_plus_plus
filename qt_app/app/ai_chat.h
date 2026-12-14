#pragma once

class QNetworkAccessManager;
class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;

// Parent owns each panel. Construction, settings changes, and restored sessions
// never connect to a provider. Send starts a bounded turn, including any approved
// tool continuation and its optional title request. Cancel stops the whole turn.
// Changes to the graph, document or provider configuration revoke a pending turn.
// An optional dedicated network manager is borrowed and must outlive the panel.
// The behavior panel exposes settingsPendingChanges and retains failed drafts.
[[nodiscard]] QWidget* createAiChatPanel(EditorWorkspace* editor, QWidget* parent = nullptr,
                                         QNetworkAccessManager* network = nullptr);
[[nodiscard]] QWidget* createAiBehaviorSettingsPanel(EditorWorkspace* editor, QWidget* parent = nullptr);

} // namespace ffmpegpp::app
