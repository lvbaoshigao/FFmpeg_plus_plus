#pragma once
#include "commands.hpp"
#include "persistence.h"
#include "logic.hpp"
#include <QWidget>
#include <QVariantMap>
#include <QPointer>
#include <QStringList>
class QInputDialog;
#include <memory>
#include <vector>
namespace ffmpegpp::plugins { class CatalogService; }
namespace ffmpegpp::canvas { class CanvasView; struct PortHit; }
namespace ffmpegpp::widgets { class NodeLibraryPanel; class PropertyPanel; struct FormField; struct SourceMediaMetadata; }
namespace ffmpegpp::backend { class CAbiBackend; }

namespace ffmpegpp::app {
// Shared by editor diagnostics and compilation of saved project graphs.
[[nodiscard]] widgets::SourceMediaMetadata taskOutputMetadata(const model::PipelineNode&, widgets::SourceMediaMetadata input);
[[nodiscard]] bool activeTaskField(const model::PipelineNode&, const widgets::FormField&,
                                   const std::vector<widgets::FormField>&, const widgets::SourceMediaMetadata&);
class RuntimeRequestContext;
class EditorWorkspace final : public QWidget {
    Q_OBJECT
public:
    explicit EditorWorkspace(QWidget* parent = nullptr, std::shared_ptr<backend::CAbiBackend> sharedBackend = {});
    ~EditorWorkspace() override;
    commands::GraphCommandStack* commands() { return &commands_; }
    canvas::CanvasView* canvas() { return canvas_; }
    widgets::PropertyPanel* properties() { return properties_; }
    widgets::NodeLibraryPanel* library() { return library_; }
    persistence::PersistenceService* persistence() { return &persistence_; }
    bool dirty() const;
    [[nodiscard]] bool canSaveDraft() const;
    bool busy() const { return busy_; }
    QString documentPath() const { return path_; }
    [[nodiscard]] bool documentReadOnly() const { return document_.readOnly || document_.formatVersion > 3; }
    [[nodiscard]] QString sourcePath() const { return sourcePath_; }
    [[nodiscard]] QString mediaId() const { return mediaId_; }
    // Project media use their own draft identity. A snapshot is clean only after
    // the media store has acknowledged the exact saved graph.
    bool openMediaGraph(const QString& mediaId, const model::PipelineGraph& graph, bool restoreDraft = false);
    [[nodiscard]] bool canSaveMediaGraph(const QString& mediaId, const model::PipelineGraph& graph) const;
    bool acknowledgeMediaSave(const QString& mediaId, const model::PipelineGraph& saved);
    bool createNode(const QString&, const QVariantMap&, QPointF);
    bool connectPorts(const canvas::PortHit&, const canvas::PortHit&);
    bool createBlock(model::LogicBlockType);
    void goToSource();
    QString designProbe() const;
    [[nodiscard]] QString probePort(const canvas::PortHit& port) const;
    [[nodiscard]] QStringList taskValidationErrors() const;
    void newDocument();
    bool openDocument(const QString&, bool restoreDraft = false);
    // Interactive entry points share both prompts. Cancellation leaves error empty.
    bool openDocumentWithPrompt(const QString& path, QString* error = nullptr);
    void saveDocument(const QString&);
    void exportFppx(const QString&, persistence::ExportOptions = {});
    void importFppx(const QString&, persistence::ImportOptions = {});
    bool applyImport(const persistence::ImportReport&);
    bool confirmDiscard();
    void chooseOpen();
    void chooseSave(bool saveAs = false);
    void chooseImport();
    void chooseExport();
    void restoreLastDraft();
    void setSource(const QString& path, bool container = false);
    void setContainerSources(const QStringList& paths);
    void setPluginCatalog(const logic::PluginCatalog&);
    // Borrow only on the GUI thread; current host authorization, never snapshots.
    [[nodiscard]] const logic::PluginCatalog& enabledPluginCatalog() const noexcept { return plugins_; }
    QString backendPath() const;
    [[nodiscard]] std::shared_ptr<backend::CAbiBackend> runtimeBackend() const { return backend_; }
    void refreshPlugins(const QString& root, bool enabled);
signals:
    void message(const QString&);
    void documentChanged();
    // Successful document replacement invalidates in-flight tools/approvals.
    void documentIdentityChanged();
    void operationFinished(bool success);
protected:
    bool eventFilter(QObject*, QEvent*) override;
    void showEvent(QShowEvent*) override;
private:
    void replaceDocument(persistence::Document document, const QString& path, const QString& mediaId, bool restoreDraft);
    [[nodiscard]] static persistence::Document blankDocument();
    [[nodiscard]] static QString containerDraftKey(const model::Json& sources);
    [[nodiscard]] bool matchesDraftBinding(const model::PipelineGraph& graph) const;
    [[nodiscard]] bool rejectOccupiedPath(const QString& path, QString* error = nullptr);
    void syncGraph();
    void syncSelection();
    void syncSourceContext();
    void cancelSourceProbe();
    void contextMenu(QPointF, QPoint);
    void editBlock(const QString&);
    void setBusy(bool);
    void beginImport(const QString&, persistence::ImportOptions, quint64);
    QPointer<QInputDialog> passwordDialog_;
    void finishImport(const QString&, persistence::ImportOptions, persistence::ImportReport, quint64);
    commands::GraphCommandStack commands_;
    model::PipelineGraph propertyGraph_;
    std::shared_ptr<backend::CAbiBackend> backend_;
    persistence::PersistenceService persistence_;
    persistence::Document document_;
    std::string savedJson_;
    QString path_;
    QString pendingSavePath_;
    QString mediaId_;
    QString sourcePath_;
    quint64 generation_ = 0;
    bool busy_ = false;
    bool switchingFileIdentity_ = false;
    bool propertyCommit_ = false;
    canvas::CanvasView* canvas_ = nullptr;
    widgets::PropertyPanel* properties_ = nullptr;
    widgets::NodeLibraryPanel* library_ = nullptr;
    logic::PluginCatalog plugins_;
    std::shared_ptr<plugins::CatalogService> catalogService_;
    quint64 catalogGeneration_ = 0;
    bool initializing_ = true;
    bool fitOnShow_ = true;
    std::size_t sourceAnchorIndex_ = 0;
    std::shared_ptr<RuntimeRequestContext> sourceProbe_;
    quint64 sourceGeneration_ = 0;
    std::string sourceContext_;
};
}
