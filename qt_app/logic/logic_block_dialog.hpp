#pragma once
#include "logic_blocks.hpp"
#include <QDialog>
class QFormLayout;
class QLineEdit;
class QLabel;
namespace ffmpegpp::logic {
class LogicBlockEditorDialog final : public QDialog {
public:
    explicit LogicBlockEditorDialog(const model::LogicBlock&, QWidget* parent = nullptr);
    LogicBlockEditorDialog(const model::LogicBlock&, const std::vector<model::PipelineNode>& childNodes, QWidget* parent = nullptr);
    [[nodiscard]] const model::LogicBlock& draft() const { return draft_; }
private:
    void applyFields();
    model::LogicBlock draft_;
    QFormLayout* form_ = nullptr;
    QLineEdit* name_ = nullptr;
    QLineEdit* conditionValue_ = nullptr;
    QLabel* error_ = nullptr;
};
} // namespace ffmpegpp::logic
