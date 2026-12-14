#pragma once

#include "../backend/backend_client.h"
#include "../model/model.hpp"

#include <QStringList>
#include <QTimer>
#include <QWidget>

#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace ffmpegpp::persistence {

using Json = model::Json;

struct PersistenceError {
    std::string message;
    [[nodiscard]] bool empty() const noexcept { return message.empty(); }
};

struct Document {
    model::PipelineGraph graph;
    Json extraFields = Json::object();
    std::string description;
    int formatVersion = 3;
    bool readOnly = false;

    [[nodiscard]] Json toJson() const;
    static Document fromJson(const Json& json);
};

struct ExportOptions {
    std::string description;
    bool encrypted = false;
    std::string password;
    int encryptAlgo = 0x02; // AES-256-CBC; selected by the native backend.
    int formatVersion = 3;
};

struct ExportReport {
    bool success = false;
    bool cancelled = false;
    int formatVersion = 0;
    std::string error;
    std::vector<std::string> errors;
    std::vector<std::string> warnings;
};

struct ImportOptions {
    std::string password;
    bool force = false;
    // Compatibility callback; empty cancels. May be called again after a wrong password.
    std::function<std::string()> passwordPrompt;
    // Called only when unknown_type_ids require explicit force confirmation.
    std::function<bool(const std::vector<std::string>&)> forcePrompt;
    // Preview remains immutable until conversion is explicitly accepted.
    std::function<bool(const model::PipelineGraph&, const std::string&)> legacyPrompt;
    // Receives the last backend error; nullopt/empty means cancel. Called again
    // after wrong passwords so a UI can keep one dialog open for retries.
    std::function<std::optional<std::string>(const std::string&)> passwordRetryPrompt;
};

struct ImportReport {
    bool success = false;
    bool needPassword = false;
    bool encrypted = false;
    bool readOnly = false;
    bool forced = false;
    bool cancelled = false;
    bool retryPassword = false;
    bool legacyConversionRequired = false;
    bool legacyConfirmed = false;
    int formatVersion = 0;
    int mode = 0;
    std::string description;
    std::vector<std::string> errors;
    std::vector<std::string> warnings;
    std::vector<std::string> unknownTypeIds;
    std::optional<model::PipelineGraph> graph;
    Json data = Json::object();
    std::string error;

    [[nodiscard]] bool canApply() const noexcept {
        return success && !cancelled && !needPassword && !readOnly && mode == 1 &&
               (!legacyConversionRequired || legacyConfirmed) && graph.has_value() &&
               (unknownTypeIds.empty() || forced);
    }
};

class PersistenceService final {
public:
    explicit PersistenceService(backend::BackendClient* backend = nullptr);
    ~PersistenceService();

    PersistenceService(const PersistenceService&) = delete;
    PersistenceService& operator=(const PersistenceService&) = delete;

    [[nodiscard]] const model::PipelineGraph& currentGraph() const noexcept { return graph_; }
    void setCurrentGraph(model::PipelineGraph graph);
    [[nodiscard]] const std::string& description() const noexcept { return description_; }
    void setDescription(std::string description);
    [[nodiscard]] const PersistenceError& lastError() const noexcept { return lastError_; }

    // Integrity only: incomplete graphs and unknown types remain saveable.
    [[nodiscard]] static std::vector<std::string> validateDocument(const model::PipelineGraph& graph);
    bool saveJson(const QString& path) const;
    bool saveJson(const QString& path, const model::PipelineGraph& graph,
                  std::string description = {}) const;
    bool saveDocument(const QString& path, const Document& document) const;
    [[nodiscard]] std::optional<Document> loadJson(const QString& path) const;

    ExportReport exportFppx(const QString& path, const ExportOptions& options = {}) const;
    ImportReport importFppx(const QString& path, ImportOptions options = {}) const;
    ImportReport importAndApply(const QString& path, ImportOptions options = {});

    // Applies one imported graph as one undo transaction. A subsequent undo()
    // restores exactly the pre-import snapshot and consumes that transaction.
    bool applyImport(const ImportReport& report);
    bool undoImport();
    [[nodiscard]] bool canUndoImport() const noexcept { return importUndo_.has_value(); }

    // Autosave is deliberately independent of FPPX encryption. It is a local,
    // short-lived recovery document and never invokes a cipher in this layer.
    void setAutosavePath(QString path);
    // Configure before setting the object's live graph; switching flushes any
    // pending old-object draft first and fails without switching if that fails.
    bool setAutosaveIdentity(const QString& kind, const QString& objectId,
                             const QString& directory = {});
    static QString fileIdentity(const QString& path, const QString& fallbackId = {});
    static QString containerIdentity(const QString& name, const QStringList& orderedSources);
    void setAutosaveEnabled(bool enabled);
    void setAutosaveIntervalMs(int intervalMs);
    [[nodiscard]] int autosaveIntervalMs() const noexcept { return autosaveIntervalMs_; }
    bool clearAutosave();
    [[nodiscard]] QString autosavePath() const;
    void markDirty();
    void cancelAutosave();
    bool saveAutosaveNow();
    // Called synchronously after committing a draft, before any identity switch.
    void setAutosaveWrittenCallback(std::function<void(const QString&)> callback);
    [[nodiscard]] bool hasAutosave() const;
    bool restoreAutosave();
    bool recoverAutosave(const std::function<bool()>& shouldRestore);
    [[nodiscard]] bool autosavePending() const noexcept { return autosaveTimer_.isActive(); }
    static constexpr int autosaveDelayMs = 1200;

    // UI adapters keep policy in this layer without forcing persistence tests
    // to instantiate dialogs. Production callers may pass the main window.
    static void showError(QWidget* parent, const QString& title,
                          const PersistenceError& error);

private:
    backend::BackendClient* backend_ = nullptr;
    model::PipelineGraph graph_;
    std::string description_;
    std::optional<model::PipelineGraph> importUndo_;
    std::string importUndoDescription_;
    mutable PersistenceError lastError_;
    QTimer autosaveTimer_;
    std::function<void(const QString&)> autosaveWritten_;
    QString autosavePathOverride_;
    QString autosaveIdentity_;
    QString autosaveDirectory_;
    QString anonymousDraftId_;
    bool autosaveEnabled_ = true;
    int autosaveIntervalMs_ = autosaveDelayMs;

    static Json readJsonFile(const QString& path);
    static bool writeJsonFile(const QString& path, const Json& json,
                             PersistenceError* error);
    static std::string nextRequestId();
    backend::BackendResult request(const Json& request) const;
    ExportReport exportResponse(const backend::BackendResult& response,
                                int expectedVersion) const;
    ImportReport importResponse(const backend::BackendResult& response,
                                const ImportOptions& options) const;
    bool setError(std::string message) const;
    static std::vector<std::string> strings(const Json& value);
    static Json responseData(const backend::BackendResult& response,
                             PersistenceError* error);
    Json autosaveJson() const;
};

} // namespace ffmpegpp::persistence
