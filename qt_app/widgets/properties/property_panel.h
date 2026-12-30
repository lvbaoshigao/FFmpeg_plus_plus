#pragma once

#include "model.hpp"
#include "node_form_schema.h"
#include <QWidget>
#include <QStringList>

class QFormLayout;
class QLabel;
class QScrollArea;

namespace ffmpegpp::widgets {

[[nodiscard]] QString optionLabel(const QString& option);

class PropertyPanel final : public QWidget {
    Q_OBJECT
public:
    explicit PropertyPanel(QWidget* parent = nullptr);

    void setGraph(model::PipelineGraph* graph);
    model::PipelineGraph* graph() const { return graph_; }
    void setSelectedNodeIds(const QStringList& ids);
    QStringList selectedNodeIds() const { return selectedIds_; }
    // Host binding order: graph, path, measured metadata/container numbers, selection.
    // Graph/path changes invalidate source metadata; changing graph also clears container context.
    void setSourcePath(const QString& path);
    void setSourceMediaMetadata(const SourceMediaMetadata& metadata);
    void clearSourceMediaMetadata();
    // Empty list is a known empty container; clear means the complete set is unknown.
    void setContainerNumbers(const QList<qint64>& numbers);
    void clearContainerContext();
    void setDefaultOutputDirectory(const QString& path);
    QString outputPreview() const { return outputPreview_; }
    void refresh();

signals:
    void cropRequested(const QString& path, QSize source, QRect current);
    void parametersAboutToChange();
    void parametersChanged(const QStringList& nodeIds);

protected:
    void changeEvent(QEvent* event) override;

private:
    void rebuild();
    void addNodeHeader(const std::vector<model::PipelineNode*>& nodes);
    void addField(const std::vector<model::PipelineNode*>& nodes, const FormField& field);
    void writeField(const FormField& field, const model::Json& value);
    std::vector<model::PipelineNode*> selectedNodes() const;
    void updateValidation();
    void updateOutputPreview(const std::vector<model::PipelineNode*>& nodes);
    model::PipelineNode* findNode(const QString& id) const;

    model::PipelineGraph* graph_ = nullptr;
    QStringList selectedIds_;
    QStringList displayedSelection_;
    QString sourcePath_;
    SourceMediaMetadata sourceMetadata_;
    std::optional<QList<qint64>> containerNumbers_;
    QString defaultOutputDirectory_;
    QString outputPreview_;
    QWidget* body_ = nullptr;
    QFormLayout* form_ = nullptr;
    QScrollArea* scroll_ = nullptr;
    QLabel* title_ = nullptr;
    QLabel* hint_ = nullptr;
    QLabel* typeTag_ = nullptr;
    QLabel* status_ = nullptr;
    bool rebuilding_ = false;
    int generation_ = 0;
    struct PluginDefinition { model::Json fields; bool editable = false; bool crop = false; };
    std::map<std::string, PluginDefinition> pluginDefinitions_;
public:
    // Current host catalog only; snapshots are display data and never grant edit permission.
    void setPluginFields(const QString& nodeId, const model::Json& fields, bool editable, bool crop = false);
    // A modal dialog can outlive a catalog change, a new document or a new selection.
    int revision() const { return generation_; }
    bool applyCrop(int revision, const QString& path, QRect area);
};

} // namespace ffmpegpp::widgets
