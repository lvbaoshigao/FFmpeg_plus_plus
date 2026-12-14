#pragma once

class QWidget;

namespace ffmpegpp::app {

// Parent owns the returned panel. Loading or saving settings never makes a
// network request; only explicit connection, model and balance actions do so.
// Successful saves, deletions and selections increment the application
// property ffmpegpp.aiProviderRevision, even if this panel has closed.
// Provider credentials use the system credential store, never diagnostic output.
// Restoration and persistence run asynchronously. The panel's aiCredentialBusy
// property stays true while either operation is pending; controls are disabled.
[[nodiscard]] QWidget* createAiSettingsPanel(QWidget* parent);

} // namespace ffmpegpp::app
