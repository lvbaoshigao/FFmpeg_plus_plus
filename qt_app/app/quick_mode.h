#pragma once

#include "model.hpp"

#include <QString>
#include <QStringList>
#include <functional>
#include <optional>
#include <vector>

class QSettings;
class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;
class TaskQueue;

inline constexpr auto editingModeKey = "edit_mode";
inline constexpr auto editingModeRevisionProperty = "ffmpegppEditModeRevision";
inline constexpr auto savedQuickSequenceKey = "quick_mode/sequence_v1";
// A valid property on the workspace identifies the document with a pending
// Quick draft. It survives navigation away from the Quick page until applied.
inline constexpr auto pendingQuickDraftProperty = "ffmpegpp.pendingQuickDraft";

struct QuickStep {
    model::PipelineNode node;
    bool enabled = true;
};

// Values own every parameter and extension field. The original graph retains
// document identity, positions, vector order and unchanged connection metadata.
// A graph extension retains named configuration metadata and disabled steps.
// Disabled snapshots reject external graph edits instead of guessing a merge.
struct QuickSequence {
    QString id;
    QString name;
    model::MediaType mediaType = model::MediaType::video;
    model::PipelineNode source;
    model::PipelineNode output;
    std::vector<QuickStep> steps;
    model::PipelineGraph originalGraph;
    model::Json extraFields = model::Json::object();
};

struct QuickSequenceResult {
    std::optional<QuickSequence> sequence;
    QStringList errors;
    [[nodiscard]] explicit operator bool() const { return sequence.has_value() && errors.isEmpty(); }
};
struct QuickGraphResult {
    std::optional<model::PipelineGraph> graph;
    QStringList errors;
    [[nodiscard]] explicit operator bool() const { return graph.has_value() && errors.isEmpty(); }
};

[[nodiscard]] QuickSequence emptyQuickSequence(model::MediaType = model::MediaType::video);
// Admission follows the chain output (e.g. Extract Audio changes later choices).
// Plugins require a current host catalog; this factory deliberately admits only
// built-ins, and protects plugin graphs by refusing conversion.
[[nodiscard]] std::vector<model::PipelineStepType> availableQuickNodeTypes(const QuickSequence&);
[[nodiscard]] std::optional<model::PipelineNode> createQuickConfigNode(
    model::PipelineStepType, model::MediaType inputType);
[[nodiscard]] QStringList quickSequenceErrors(const QuickSequence&, bool parameters = true);
[[nodiscard]] QuickSequenceResult quickSequenceFromGraph(const model::PipelineGraph&);
[[nodiscard]] QuickGraphResult graphFromQuickSequence(const QuickSequence&);

// Native v1 JSON is lossless, including disabled nodes and all extension fields.
// Modern Flutter QuickConfig JSON with a real nodes list is also accepted.
// Legacy four-field/item templates are rejected explicitly, never approximated.
[[nodiscard]] model::Json quickSequenceToJson(const QuickSequence&);
[[nodiscard]] QuickSequenceResult quickSequenceFromJson(const model::Json&);
[[nodiscard]] bool saveQuickSequenceFile(const QString&, const QuickSequence&, QString* error = nullptr);
[[nodiscard]] QuickSequenceResult loadQuickSequenceFile(const QString&);
[[nodiscard]] bool saveQuickSequence(QSettings&, const QuickSequence&, QString* error = nullptr);
[[nodiscard]] QuickSequenceResult loadQuickSequence(QSettings&);

// Applies one undoable GraphCommandStack::edit. A provided expectedGraph is an
// optimistic concurrency guard. Current workspace source identity/path/metadata
// and document identity remain authoritative when applying a saved template.
[[nodiscard]] bool applyQuickSequence(EditorWorkspace*, const QuickSequence&,
    QString* error = nullptr, const model::PipelineGraph* expectedGraph = nullptr);

// Only 0 (nodes) and 1 (quick) are persisted; removed mode 2 migrates to 0.
[[nodiscard]] bool quickModeEnabled();
[[nodiscard]] bool setQuickModeEnabled(bool, QString* error = nullptr);
[[nodiscard]] bool confirmQuickDraftExit(EditorWorkspace& workspace);
QWidget* createEditingModeSettingsPanel(QWidget* parent = nullptr);
QWidget* createQuickModePage(EditorWorkspace*, QWidget* parent = nullptr,
    std::function<void()> openNodeEditor = {}, TaskQueue* queue = nullptr);
} // namespace ffmpegpp::app
