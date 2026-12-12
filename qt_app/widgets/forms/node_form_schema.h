#pragma once

#include "model.hpp"
#include <QString>
#include <QStringList>
#include <QList>
#include <optional>
#include <vector>

namespace ffmpegpp::widgets {

enum class FieldKind { text, number, integer, boolean, choice, file, directory, json, checklist };
struct FormField {
    std::string key;
    QString label;
    FieldKind kind = FieldKind::text;
    model::Json defaultValue = "";
    std::optional<double> minimum;
    std::optional<double> maximum;
    bool required = false;
    QStringList options;
    QString conditionKey;
    QStringList conditionValues;
    bool operator==(const FormField&) const = default;
};

// Only measured values supplied by the host. nullopt means unknown, never an estimate.
struct SourceMediaMetadata {
    std::optional<double> durationSeconds;
    std::optional<qint64> frameCount;
    std::optional<int> width;
    std::optional<int> height;
};

// Fields are descriptors, not mutations: selecting a node never changes the graph.
class NodeFormSchema {
public:
    static bool hasForm(model::PipelineStepType type);
    static std::vector<FormField> fields(const model::PipelineNode& node, const SourceMediaMetadata& source = {});
    static QString validateContext(const model::PipelineNode& node, const FormField& field,
                                   const SourceMediaMetadata& source,
                                   const std::optional<QList<qint64>>& containerNumbers);
    static std::vector<FormField> pluginFields(const model::Json& definitions);
    static QString validate(const FormField& field, const model::Json& value);
    static model::Json value(const model::PipelineNode& node, const FormField& field);
};

// Text preview only. No filesystem writes or media processing occur here.
QString outputPathPreview(const model::Json& params, const QString& sourcePath,
                          const QString& defaultDirectory);
QString jsonDisplayText(const model::Json& value);

} // namespace ffmpegpp::widgets
