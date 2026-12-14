#pragma once

#include <QString>
#include <memory>

namespace ffmpegpp::app {

// A successful read of a missing record produces an empty value. Errors never
// contain credential contents. No operation falls back to ordinary settings.
class CredentialBackend {
public:
    virtual ~CredentialBackend() = default;
    virtual bool read(const QString& service, const QString& account, QString* value, QString* error) = 0;
    virtual bool write(const QString& service, const QString& account, const QString& value, QString* error) = 0;
    virtual bool remove(const QString& service, const QString& account, QString* error) = 0;
};

[[nodiscard]] bool readCredential(const QString& service, const QString& account, QString* value, QString* error = nullptr);
[[nodiscard]] bool writeCredential(const QString& service, const QString& account, const QString& value, QString* error = nullptr);
[[nodiscard]] bool removeCredential(const QString& service, const QString& account, QString* error = nullptr);
// Tests must explicitly inject an isolated backend before reading providers.
// Passing nullptr restores the system backend. The previous backend is returned.
std::shared_ptr<CredentialBackend> setCredentialBackendForTesting(std::shared_ptr<CredentialBackend> backend);
// Changes whenever a fixture backend is replaced; consumers must invalidate caches.
[[nodiscard]] quint64 credentialBackendGeneration();

} // namespace ffmpegpp::app
