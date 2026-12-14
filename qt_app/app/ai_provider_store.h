#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QString>

namespace ffmpegpp::app {

// Runtime-only credentials are restored from the system credential store.
// models remains a string array; model_settings contains per-model metadata and
// nullable generation overrides. Loading explicitly refreshes credential caches,
// never rotates a key or makes HTTP calls. Cold loads and stores may block on the
// system credential service and must run off the GUI thread. Runtime routing and
// aiCredential reuse restored credentials until the next load/backend replacement.
// Detects known credential query names, including percent-encoded variants.
// Shared by persistence, runtime routing and explicit settings requests.
[[nodiscard]] bool hasAiCredentialQuery(const QString& address);
[[nodiscard]] QJsonObject activeAiProvider();
[[nodiscard]] QJsonArray loadAiProviders();
[[nodiscard]] bool storeAiProviders(const QJsonArray& providers, const QString& selectedId, QString* error = nullptr);
// Returns the next effective key for this profile. Multi-key mode rotates across
// nonempty api_keys, falling back to api_key when that list is empty.
[[nodiscard]] QString aiCredential(const QString& profileId);
// Error/warning from the last operation on this thread. A successful save may
// report deferred cleanup of obsolete secure records without undoing the save.
[[nodiscard]] QString aiProviderStoreError();

} // namespace ffmpegpp::app
