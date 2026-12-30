#include "logic_block_dialog.hpp"
#include "combo_row.h"
#include <QCheckBox>
#include <QComboBox>
#include <QDialogButtonBox>
#include <QFormLayout>
#include <QLabel>
#include <QLineEdit>
#include <QScrollArea>
#include <QSpinBox>
#include <QVBoxLayout>
#include <algorithm>

namespace ffmpegpp::logic {
LogicBlockEditorDialog::LogicBlockEditorDialog(const model::LogicBlock& source, QWidget* parent)
    : LogicBlockEditorDialog(source, {}, parent) {}
LogicBlockEditorDialog::LogicBlockEditorDialog(const model::LogicBlock& source, const std::vector<model::PipelineNode>& childNodes, QWidget* parent)
    : QDialog(parent), draft_(source.deepCopy()) {
    setWindowTitle(QStringLiteral("编辑逻辑块"));
    resize(520, 620);
    auto* layout = new QVBoxLayout(this);
    auto* scroll = new QScrollArea(this);
    scroll->setWidgetResizable(true);
    auto* contents = new QWidget(scroll);
    form_ = new QFormLayout(contents);
    form_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    scroll->setWidget(contents);
    layout->addWidget(scroll);
    name_ = new QLineEdit(QString::fromStdString(draft_.name), contents);
    name_->setObjectName("blockName");
    form_->addRow(QStringLiteral("名称"), name_);
    auto note = [this, contents](const QString& text) {
        auto* label = new QLabel(text, contents); label->setWordWrap(true); form_->addRow(label);
    };
    auto combo = [this, contents](const char* key, const QString& label, const std::vector<std::pair<QString, QString>>& items, const std::string& fallback) {
        auto* box = new QComboBox(contents); box->setProperty("ffmpegpp.i18nItems", true); box->setObjectName(QString::fromLatin1(key));
        for (const auto& [text, value] : items) box->addItem(text, value);
        auto current = draft_.params.value(key, fallback);
        if (std::string_view(key) == "countMode" && current == "fixed") current = "count";
        int index = box->findData(QString::fromStdString(current));
        if (index < 0) { box->addItem(QStringLiteral("未知值：") + QString::fromStdString(current), QString::fromStdString(current)); index = box->count() - 1; }
        box->setCurrentIndex(index);
        form_->addRow(theme::comboRow(box, label));
        connect(box, &QComboBox::currentIndexChanged, this, [this, box, key] { draft_.params[key] = box->currentData().toString().toStdString(); });
        return box;
    };
    auto spin = [this, contents](const char* key, const QString& label, int minimum, int maximum, int fallback) {
        auto* field = new QSpinBox(contents); field->setObjectName(QString::fromLatin1(key)); field->setRange(minimum, maximum);
        field->setValue(draft_.params.value(key, fallback)); form_->addRow(label, field);
        connect(field, &QSpinBox::valueChanged, this, [this, key](int value) { draft_.params[key] = value; });
        return field;
    };
    const bool repeats = draft_.type == model::LogicBlockType::loop || draft_.type == model::LogicBlockType::selectiveLoop;
    if (repeats) {
        auto* countMode = combo("countMode", QStringLiteral("次数模式"), {{"固定次数", "count"}, {"次数区间", "range"}}, "count");
        auto* count = spin("count", QStringLiteral("次数"), 1, 10000, 10);
        auto* from = spin("from", QStringLiteral("起始"), 0, 10000, 1);
        auto* to = spin("to", QStringLiteral("结束"), 0, 10000, 10);
        auto* step = spin("step", QStringLiteral("步长"), 1, 1000, 1);
        auto updateCountMode = [countMode, count, from, to, step] {
            const bool range = countMode->currentData() == "range";
            count->setEnabled(!range); from->setEnabled(range); to->setEnabled(range); step->setEnabled(range);
        };
        connect(countMode, &QComboBox::currentIndexChanged, this, updateCountMode); updateCountMode();
        auto* accumulate = new QCheckBox(QStringLiteral("每轮承接上一轮输出"), contents); accumulate->setObjectName("accumulate");
        accumulate->setChecked(draft_.params.value("accumulate", false)); form_->addRow(QStringLiteral("链式累积"), accumulate);
        connect(accumulate, &QCheckBox::toggled, this, [this](bool value) { draft_.params["accumulate"] = value; });
        combo("onError", QStringLiteral("失败策略"), {{"中止任务", "stop"}, {"跳过并继续", "continue"}}, "stop");
        spin("retries", QStringLiteral("失败重试"), 0, 10, 0);
        note(QStringLiteral("迭代变量：{i} 序号、{i0} 从 0 开始、{n} 总轮数、{i:03} 补零。使用后请确保输出名唯一。"));
        if (draft_.type == model::LogicBlockType::selectiveLoop) {
            auto* mode = combo("mode", QStringLiteral("执行模式"), {{"全部执行", "all"}, {"手动选择", "manual"}, {"随机选择（暂等同全部执行）", "random"}}, "all");
            auto* selections = new QWidget(contents); auto* choices = new QVBoxLayout(selections); choices->setContentsMargins(0, 0, 0, 0);
            for (const auto& id : draft_.childNodeIds) {
                const auto node = std::find_if(childNodes.begin(), childNodes.end(), [&](const auto& n) { return n.id == id; });
                const auto label = node == childNodes.end() ? id : node->params.value("node_name", model::pipelineTypeName(node->type)) + " (" + id + ")";
                auto* choice = new QCheckBox(QString::fromStdString(label), selections); choice->setProperty("ffmpegpp.i18nData", true); choice->setObjectName(QString::fromStdString("member:" + id));
                const auto selected = draft_.params.value("selections", model::Json::array());
                choice->setChecked(std::any_of(selected.begin(), selected.end(), [&](const auto& item) { return item.is_object() && item.value("nodeId", std::string{}) == id; }));
                choices->addWidget(choice);
                connect(choice, &QCheckBox::toggled, this, [this, id](bool checked) {
                    auto values = draft_.params.value("selections", model::Json::array());
                    values.erase(std::remove_if(values.begin(), values.end(), [&](const auto& item) { return item.is_object() && item.value("nodeId", std::string{}) == id; }), values.end());
                    if (checked) values.push_back({{"nodeId", id}});
                    draft_.params["selections"] = std::move(values);
                });
            }
            form_->addRow(QStringLiteral("手动成员"), selections);
            auto updateMode = [mode, selections] { selections->setVisible(mode->currentData() == "manual"); };
            connect(mode, &QComboBox::currentIndexChanged, this, updateMode); updateMode();
            note(QStringLiteral("手动选择每轮使用同一列表；空选当前等同全部执行。随机模式尚未实现抽样。"));
        }
    }
    if (draft_.type == model::LogicBlockType::condition) {
        combo("condField", QStringLiteral("条件字段"), {{"扩展名", "extension"}, {"文件名", "filename"}, {"文件大小", "fileSize"}, {"完整路径", "inputPath"}, {"所在目录", "parentDir"}}, "extension");
        combo("condOp", QStringLiteral("比较方式"), {{"等于", "eq"}, {"不等于", "ne"}, {"包含", "contains"}, {"以…开头", "startsWith"}, {"以…结尾", "endsWith"}, {"大于", "gt"}, {"小于", "lt"}, {"不小于", "ge"}, {"不大于", "le"}}, "eq");
        conditionValue_ = new QLineEdit(QString::fromStdString(draft_.params.value("condValue", std::string("mp4"))), contents); conditionValue_->setObjectName("condValue");
        form_->addRow(QStringLiteral("目标值"), conditionValue_);
        combo("condElse", QStringLiteral("不满足时"), {{"跳过框内操作", "skip"}, {"中止任务", "stop"}}, "skip");
        note(QStringLiteral("条件依据任务源文件元数据，忽略大小写，目标值去除首尾空白；不读取上游临时文件或实时画面。最后处理步骤仍受原执行路径的豁免规则约束。"));
    }
    if (draft_.type == model::LogicBlockType::group) note(QStringLiteral("分组只组织、整体移动和折叠；成员仍按普通连线执行一次。"));
    auto* collapsed = new QCheckBox(QStringLiteral("折叠成员"), contents); collapsed->setObjectName("collapsed"); collapsed->setChecked(LogicBlockController::isCollapsed(draft_));
    form_->addRow(QStringLiteral("画布显示"), collapsed);
    connect(collapsed, &QCheckBox::toggled, this, [this](bool value) { draft_.params["collapsed"] = value; });
    error_ = new QLabel(this); error_->setObjectName("validationError"); error_->setWordWrap(true); layout->addWidget(error_);
    auto* buttons = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, this);
    connect(buttons, &QDialogButtonBox::accepted, this, [this] {
        applyFields();
        const auto result = LogicBlockController::validate(draft_);
        error_->setText(QString::fromStdString(result.reason));
        if (result) accept();
    });
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
    layout->addWidget(buttons);
}
void LogicBlockEditorDialog::applyFields() {
    draft_.name = name_->text().toStdString();
    if (conditionValue_) draft_.params["condValue"] = conditionValue_->text().toStdString();
}
} // namespace ffmpegpp::logic
