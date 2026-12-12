#include "property_panel.h"

#include <QCheckBox>
#include <QComboBox>
#include <QFileDialog>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QScrollArea>
#include <QSignalBlocker>
#include <QTimer>
#include <QVBoxLayout>
#include <algorithm>
#include <cmath>

namespace ffmpegpp::widgets {
namespace {
using J=model::Json;
QString optionLabel(const QString& option) {
    static const std::map<QString,QString> labels{{"keep","保持原样"},{"suffix","添加后缀"},{"custom","自定义"},{"video","视频"},{"audio","音频"},{"image","图片"},{"external","外挂字幕"},{"embedded","内嵌字幕"},{"index","按编号"},{"manual","手动"},{"copy","流复制"},{"reencode","重新编码"},{"full","完整"},{"range","范围"},{"single","单帧"},{"all","全部"},{"none","不启用"},{"light","轻度"},{"balanced","均衡"},{"strong","强力"},{"brightness","亮度"},{"contrast","对比度"},{"saturation","饱和度"},{"gamma","伽马"},{"hue","色相"},{"vignette","暗角"},{"denoise","降噪"},{"sharpen","锐化"},{"grayscale","黑白"}};
    const auto i=labels.find(option);return i==labels.end()?option:i->second;
}
FormField annotation(const char* key,const char* label) {FormField f;f.key=key;f.label=QString::fromUtf8(label);return f;}
}

PropertyPanel::PropertyPanel(QWidget* parent):QWidget(parent) {
    setObjectName("property_panel"); setMinimumWidth(240);
    auto* layout=new QVBoxLayout(this); layout->setContentsMargins(8,8,8,8);layout->setSpacing(6);
    title_=new QLabel(QStringLiteral("属性"),this);title_->setObjectName("properties_title");
    auto font=title_->font();font.setBold(true);title_->setFont(font);layout->addWidget(title_);
    hint_=new QLabel(this);hint_->setObjectName("properties_hint");hint_->setWordWrap(true);layout->addWidget(hint_);
    scroll_=new QScrollArea(this);scroll_->setWidgetResizable(true);scroll_->setFrameShape(QFrame::NoFrame);layout->addWidget(scroll_,1);
    rebuild();
}
void PropertyPanel::setGraph(model::PipelineGraph* graph) {
    if (graph_!=graph) { sourcePath_.clear(); sourceMetadata_={}; containerNumbers_.reset(); }
    graph_=graph;pluginDefinitions_.clear();selectedIds_.clear();rebuild();
}
void PropertyPanel::setSelectedNodeIds(const QStringList& ids) {selectedIds_=ids;selectedIds_.removeDuplicates();rebuild();}
void PropertyPanel::setSourcePath(const QString& path) {
    if (sourcePath_!=path) sourceMetadata_={};
    sourcePath_=path;
    if (auto* label=body_->findChild<QLabel*>("source_path")) label->setText(path.isEmpty()?QStringLiteral("尚未绑定源文件"):path);
    updateOutputPreview(selectedNodes()); updateValidation();
}
void PropertyPanel::setSourceMediaMetadata(const SourceMediaMetadata& metadata) {
    sourceMetadata_=metadata;
    if (sourceMetadata_.durationSeconds && (!std::isfinite(*sourceMetadata_.durationSeconds) || *sourceMetadata_.durationSeconds<0)) sourceMetadata_.durationSeconds.reset();
    if (sourceMetadata_.frameCount && *sourceMetadata_.frameCount<0) sourceMetadata_.frameCount.reset();
    if (sourceMetadata_.width && *sourceMetadata_.width<=0) sourceMetadata_.width.reset();
    if (sourceMetadata_.height && *sourceMetadata_.height<=0) sourceMetadata_.height.reset();
    updateValidation();
}
void PropertyPanel::clearSourceMediaMetadata() {setSourceMediaMetadata({});}
void PropertyPanel::setContainerNumbers(const QList<qint64>& numbers) {containerNumbers_=numbers;updateValidation();}
void PropertyPanel::clearContainerContext() {containerNumbers_.reset();updateValidation();}
void PropertyPanel::setDefaultOutputDirectory(const QString& path) {defaultOutputDirectory_=path;rebuild();}
void PropertyPanel::refresh() {rebuild();}
void PropertyPanel::setPluginFields(const QString& id,const J& fields,bool editable) {pluginDefinitions_[id.toStdString()]={fields,editable};rebuild();}
model::PipelineNode* PropertyPanel::findNode(const QString& id) const {
    if(!graph_)return nullptr;
    const auto i=std::find_if(graph_->nodes.begin(),graph_->nodes.end(),[&](const auto& n){return n.id==id.toStdString();});return i==graph_->nodes.end()?nullptr:&*i;
}
std::vector<model::PipelineNode*> PropertyPanel::selectedNodes() const {
    std::vector<model::PipelineNode*> nodes; for(const auto& id:selectedIds_)if(auto* n=findNode(id))nodes.push_back(n);return nodes;
}
void PropertyPanel::addNodeHeader(const std::vector<model::PipelineNode*>& nodes) {
    const auto* descriptor=model::NodeCatalog::find(nodes.front()->type);
    title_->setText(nodes.size()==1?(descriptor?QString::fromStdString(descriptor->label):QStringLiteral("未知类型")):QStringLiteral("已选 %1 个节点 · 共同属性").arg(nodes.size()));
}
void PropertyPanel::rebuild() {
    if(rebuilding_)return;
    rebuilding_=true;++generation_;
    auto* old=scroll_->takeWidget(); delete old;
    body_=new QWidget(scroll_);form_=new QFormLayout(body_);form_->setContentsMargins(2,2,2,2);form_->setSpacing(7);form_->setRowWrapPolicy(QFormLayout::WrapAllRows);form_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);scroll_->setWidget(body_);
    outputPreview_.clear();const auto nodes=selectedNodes();
    hint_->setText(QStringLiteral("修改即时保存到当前图"));title_->setText(QStringLiteral("属性"));
    if(nodes.empty()) {hint_->setText(QStringLiteral("选择一个节点以编辑属性"));rebuilding_=false;return;}
    addNodeHeader(nodes);
    if(std::any_of(nodes.begin(),nodes.end(),[](const auto* n){return n->type==model::PipelineStepType::unknown;})) {
        hint_->setText(QStringLiteral("未知类型 · 只读保留原始数据"));
        for(const auto* n:nodes){auto* raw=new QLabel(QString::fromStdString(n->toJson().dump(2)),body_);raw->setObjectName("unknown_raw_json");raw->setTextFormat(Qt::PlainText);raw->setWordWrap(true);raw->setTextInteractionFlags(Qt::TextSelectableByMouse|Qt::TextSelectableByKeyboard);form_->addRow(raw);}
        rebuilding_=false;return;
    }
    auto fieldsFor=[this](const model::PipelineNode& node) {
        auto fields=NodeFormSchema::fields(node,sourceMetadata_);
        if(node.type==model::PipelineStepType::plugin) {
            const auto p=pluginDefinitions_.find(node.id);
            if(p!=pluginDefinitions_.end()&&p->second.editable)fields=NodeFormSchema::pluginFields(p->second.fields);
        }
        if(node.type!=model::PipelineStepType::start) {fields.insert(fields.begin(),annotation("node_color","节点颜色"));fields.insert(fields.begin(),annotation("node_name","自定义名称"));}
        return fields;
    };
    auto fields=fieldsFor(*nodes.front());
    for(std::size_t index=1;index<nodes.size();++index) {
        const auto other=fieldsFor(*nodes[index]);
        std::erase_if(fields,[&](const auto& f){return std::none_of(other.begin(),other.end(),[&](const auto& o){return f.key==o.key&&f.kind==o.kind&&f.options==o.options&&f.minimum==o.minimum&&f.maximum==o.maximum&&f.conditionKey==o.conditionKey&&f.conditionValues==o.conditionValues;});});
    }
    for(const auto& f:fields) {
        if(!f.conditionKey.isEmpty()) {
            bool active=true;
            for(const auto* n:nodes) {
                const auto own=fieldsFor(*n);const auto i=std::find_if(own.begin(),own.end(),[&](const auto& v){return v.key==f.conditionKey.toStdString();});
                if(i==own.end() || !f.conditionValues.contains(jsonDisplayText(NodeFormSchema::value(*n,*i))))active=false;
            }
            if(!active)continue;
        }
        addField(nodes,f);
    }
    if(nodes.size()==1&&nodes.front()->type==model::PipelineStepType::start) {
        auto* source=new QLabel(sourcePath_.isEmpty()?QStringLiteral("尚未绑定源文件"):sourcePath_,body_);source->setObjectName("source_path");source->setWordWrap(true);source->setTextFormat(Qt::PlainText);form_->addRow(QStringLiteral("源文件"),source);
        auto* metadata=new QLabel(QString::fromStdString(nodes.front()->params.dump(2)),body_);metadata->setTextFormat(Qt::PlainText);metadata->setWordWrap(true);form_->addRow(QStringLiteral("源媒体信息"),metadata);
    }
    if(nodes.size()==1&&nodes.front()->type==model::PipelineStepType::plugin) {
        const auto p=pluginDefinitions_.find(nodes.front()->id);
        if(p==pluginDefinitions_.end()||!p->second.editable) {
            auto* raw=new QLabel(QString::fromStdString(nodes.front()->params.dump(2)),body_);raw->setTextFormat(Qt::PlainText);raw->setWordWrap(true);form_->addRow(QStringLiteral("插件不可用 · 参数只读"),raw);
        }
    }
    if(std::all_of(nodes.begin(),nodes.end(),[](const auto* n){return n->type==model::PipelineStepType::output;})) {
        auto* preview=new QLabel(body_);preview->setObjectName("output_path_preview");preview->setWordWrap(true);preview->setTextFormat(Qt::PlainText);preview->setTextInteractionFlags(Qt::TextSelectableByMouse);form_->addRow(QStringLiteral("预计路径（尚未生成文件）"),preview);updateOutputPreview(nodes);
    }
    if(nodes.size()==1&&(nodes.front()->type==model::PipelineStepType::audioReverse||nodes.front()->type==model::PipelineStepType::videoReverse))form_->addRow(new QLabel(QStringLiteral("倒放整个媒体，无额外参数"),body_));
    auto* contextHint=new QLabel(body_);contextHint->setObjectName("context_validation_hint");
    contextHint->setWordWrap(true);contextHint->setTextFormat(Qt::PlainText);form_->addRow(contextHint);
    rebuilding_=false;updateValidation();
}

void PropertyPanel::addField(const std::vector<model::PipelineNode*>& nodes,const FormField& field) {
    const auto value=NodeFormSchema::value(*nodes.front(),field);
    const bool mixed=std::any_of(nodes.begin()+1,nodes.end(),[&](const auto* n){return NodeFormSchema::value(*n,field)!=value;});
    const auto generation=generation_;
    auto* row=new QWidget(body_);auto* layout=new QVBoxLayout(row);layout->setContentsMargins(0,0,0,0);layout->setSpacing(2);
    auto* error=new QLabel(row);error->setObjectName("error_"+QString::fromStdString(field.key));error->setWordWrap(true);error->setStyleSheet(QStringLiteral("color: #d9534f"));
    auto commit=[this,field,generation](const J& next){if(generation==generation_)writeField(field,next);};
    QWidget* control=nullptr;
    if(field.kind==FieldKind::choice) {
        auto* combo=new QComboBox(row);combo->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);combo->setMinimumContentsLength(8);
        combo->addItem(mixed?QStringLiteral("多个值"):QStringLiteral("请选择"),QVariant());
        for(const auto& o:field.options)combo->addItem(optionLabel(o),o);
        int index=mixed?0:combo->findData(jsonDisplayText(value));
        if(index<0){combo->addItem(jsonDisplayText(value),jsonDisplayText(value));index=combo->count()-1;}
        combo->setCurrentIndex(index);control=combo;
        connect(combo,&QComboBox::currentIndexChanged,this,[commit,combo](int i){if(i>0)commit(combo->itemData(i).toString().toStdString());});
    } else if(field.kind==FieldKind::boolean) {
        auto* box=new QCheckBox(mixed?QStringLiteral("多个值"):QStringLiteral("启用"),row);box->setTristate(mixed);box->setCheckState(mixed?Qt::PartiallyChecked:(value.is_boolean()&&value.get<bool>()?Qt::Checked:Qt::Unchecked));control=box;
        connect(box,&QCheckBox::checkStateChanged,this,[commit,box](int state){if(state!=Qt::PartiallyChecked){box->setTristate(false);commit(state==Qt::Checked);}});
    } else if(field.kind==FieldKind::checklist) {
        auto* group=new QWidget(row);auto* list=new QVBoxLayout(group);list->setContentsMargins(0,0,0,0);control=group;
        for(const auto& option:field.options) {
            auto* box=new QCheckBox(optionLabel(option),group);box->setObjectName("preset_"+option);list->addWidget(box);
            bool all=true,any=false;
            for(const auto* n:nodes){const auto v=NodeFormSchema::value(*n,field);const bool selected=v.is_array()&&std::find(v.begin(),v.end(),J(option.toStdString()))!=v.end();all&=selected;any|=selected;}
            box->setTristate(any&&!all);box->setCheckState(all?Qt::Checked:(any?Qt::PartiallyChecked:Qt::Unchecked));
            connect(box,&QCheckBox::checkStateChanged,this,[this,field,option,generation,box](int state){
                if(generation!=generation_||state==Qt::PartiallyChecked)return;
                emit parametersAboutToChange();const auto current=selectedNodes();
                for(auto* node:current){auto v=NodeFormSchema::value(*node,field);if(!v.is_array())v=J::array();const auto item=J(option.toStdString());auto it=std::find(v.begin(),v.end(),item);if(state==Qt::Checked&&it==v.end())v.push_back(item);else if(state==Qt::Unchecked&&it!=v.end())v.erase(it);node->params[field.key]=v;}
                box->setTristate(false);emit parametersChanged(selectedIds_);updateValidation();
            });
        }
    } else {
        auto* line=new QLineEdit(row);line->setText(mixed?QString():jsonDisplayText(value));line->setPlaceholderText(mixed?QStringLiteral("多个值"):QStringLiteral("请输入"));line->setClearButtonEnabled(true);control=line;
        connect(line,&QLineEdit::textChanged,this,[commit,field](const QString& input){
            J next=input.toStdString();
            if(field.kind==FieldKind::number||field.kind==FieldKind::integer){bool ok=false;const auto n=input.toDouble(&ok);if(ok&&std::isfinite(n)){if(field.kind==FieldKind::integer){bool intOk=false;const auto integer=input.toLongLong(&intOk);if(intOk)next=integer;else next=n;}else next=n;}}
            else if(field.kind==FieldKind::json){auto parsed=J::parse(input.toStdString(),nullptr,false);if(!parsed.is_discarded())next=std::move(parsed);}
            commit(next);
        });
        if(field.kind==FieldKind::file||field.kind==FieldKind::directory){
            auto* pathRow=new QWidget(row);auto* pathLayout=new QHBoxLayout(pathRow);pathLayout->setContentsMargins(0,0,0,0);pathLayout->addWidget(line,1);auto* browse=new QPushButton(QStringLiteral("浏览…"),pathRow);browse->setObjectName("browse_"+QString::fromStdString(field.key));pathLayout->addWidget(browse);layout->addWidget(pathRow);
            connect(browse,&QPushButton::clicked,this,[this,line,field,generation]{const auto chosen=field.kind==FieldKind::directory?QFileDialog::getExistingDirectory(this,QStringLiteral("选择目录"),line->text()):QFileDialog::getOpenFileName(this,QStringLiteral("选择文件"),line->text());if(generation==generation_&&!chosen.isEmpty())line->setText(chosen);});
        }else layout->addWidget(line);
    }
    control->setObjectName("field_"+QString::fromStdString(field.key));control->setAccessibleName(field.label);control->setProperty("fieldKey",QString::fromStdString(field.key));control->setProperty("mixedValue",mixed);
    if(field.kind==FieldKind::choice||field.kind==FieldKind::boolean||field.kind==FieldKind::checklist)layout->addWidget(control);
    layout->addWidget(error);error->setVisible(false);form_->addRow(field.label,row);
}

void PropertyPanel::writeField(const FormField& field,const J& value) {
    if(rebuilding_)return;
    auto nodes=selectedNodes();if(nodes.empty())return;
    if(field.key=="media_type") {
        if(!value.is_string())return;const auto kind=model::mediaTypeFromName(value.get<std::string>());if(!kind)return;
        for(const auto* node:nodes){const auto i=model::PipelineNode::genericSupportedKinds().find(node->type);if(i==model::PipelineNode::genericSupportedKinds().end()||std::find(i->second.begin(),i->second.end(),*kind)==i->second.end())return;}
    }
    const auto ids=selectedIds_;const auto generation=generation_;
    emit parametersAboutToChange();nodes=selectedNodes();
    for(auto* node:nodes) {
        if(node->type==model::PipelineStepType::unknown)continue;
        if(field.key=="media_type")node->setGenericMediaType(*model::mediaTypeFromName(value.get<std::string>()));
        else if(field.key.starts_with("values/")){const auto p=pluginDefinitions_.find(node->id);if(p!=pluginDefinitions_.end()&&p->second.editable){if(!node->params.contains("values")||!node->params["values"].is_object())node->params["values"]=J::object();node->params["values"][field.key.substr(7)]=value;}}
        else {node->params[field.key]=value;if(field.key=="naming_mode"&&value=="suffix"&&!node->params.contains("naming_value"))node->params["naming_value"]="_processed";}
    }
    updateOutputPreview(nodes);updateValidation();emit parametersChanged(ids);
    if(field.kind==FieldKind::choice||field.kind==FieldKind::boolean)QTimer::singleShot(0,this,[this,generation]{if(generation==generation_)rebuild();});
}
void PropertyPanel::updateOutputPreview(const std::vector<model::PipelineNode*>& nodes) {
    auto* preview=body_->findChild<QLabel*>("output_path_preview");if(!preview||nodes.empty())return;
    outputPreview_=outputPathPreview(nodes.front()->params,sourcePath_,defaultOutputDirectory_);
    for(const auto* node:nodes)if(outputPathPreview(node->params,sourcePath_,defaultOutputDirectory_)!=outputPreview_){outputPreview_=QStringLiteral("多个预计路径");break;}
    preview->setText(outputPreview_);
}
void PropertyPanel::updateValidation() {
    const auto nodes=selectedNodes();if(nodes.empty())return;
    std::map<QString,QStringList> messages;
    QStringList limitations;
    auto note=[&](const QString& text){if(!limitations.contains(text))limitations<<text;};
    for(const auto* node:nodes) {
        auto fields=NodeFormSchema::fields(*node,sourceMetadata_);
        const auto p=pluginDefinitions_.find(node->id);
        if(node->type==model::PipelineStepType::plugin&&p!=pluginDefinitions_.end()&&p->second.editable)fields=NodeFormSchema::pluginFields(p->second.fields);
        for(const auto& f:fields) {
            const auto key=QString::fromStdString(f.key);
            if(!body_->findChild<QLabel*>("error_"+key))continue;
            // A conditional field can remain on screen until the queued rebuild.
            if(!f.conditionKey.isEmpty()) {
                const auto condition=std::find_if(fields.begin(),fields.end(),[&](const auto& candidate){return candidate.key==f.conditionKey.toStdString();});
                if(condition==fields.end() || !f.conditionValues.contains(jsonDisplayText(NodeFormSchema::value(*node,*condition))))continue;
            }
            const auto value=NodeFormSchema::value(*node,f);
            // Context defaults are display-only, like all existing schema defaults.
            // Never let a metadata refresh emit textChanged or insert parameters.
            const bool contextDefault=f.key=="end_time" || f.key=="range_end" || f.key=="crop_w" || f.key=="crop_h";
            if(contextDefault && nodes.size()==1 && !node->params.contains(f.key)) {
                if(auto* line=body_->findChild<QLineEdit*>("field_"+key)) {
                    const QSignalBlocker blocker(line);line->setText(jsonDisplayText(value));
                }
            }
            auto message=NodeFormSchema::validate(f,value);
            if(f.kind==FieldKind::json&&value.is_string())message=QStringLiteral("请输入有效 JSON");
            if(message.isEmpty())message=NodeFormSchema::validateContext(*node,f,sourceMetadata_,containerNumbers_);
            if(!message.isEmpty()) {
                if(nodes.size()>1)message=QString::fromStdString(node->id)+QStringLiteral("：")+message;
                messages[key]<<message;
            }
            const bool timeField=f.key=="start_time" || f.key=="end_time" || f.key=="range_start" || f.key=="range_end" || f.key=="time";
            if(timeField && !sourceMetadata_.durationSeconds)note(QStringLiteral("源时长未知：仅校验数值和起止关系，无法校验源时间边界"));
            if(f.key.starts_with("crop_") || f.key=="regions") {
                if(!sourceMetadata_.width || !sourceMetadata_.height)note(QStringLiteral("源尺寸未知或不完整：仅校验已知轴与矩形数值，无法确认完整源边界"));
            }
            if(f.key=="frame_number" && !sourceMetadata_.frameCount)note(QStringLiteral("源帧数未知：仅校验参考帧编号为非负整数"));
            if(f.key=="manual_order" && !containerNumbers_)note(QStringLiteral("容器完整编号未知：仅校验语法和重复，无法确认缺失或无效编号"));
        }
    }
    // Aggregate all selected nodes; a later valid value must not hide an earlier error.
    for(auto* error : body_->findChildren<QLabel*>()) {
        if(!error->objectName().startsWith("error_"))continue;
        const auto key=error->objectName().mid(6);
        const auto message=messages[key].join(QLatin1Char('\n'));
        error->setText(message);error->setVisible(!message.isEmpty());
        if(auto* control=body_->findChild<QWidget*>("field_"+key))control->setToolTip(message);
    }
    if(auto* label=body_->findChild<QLabel*>("context_validation_hint")) {
        label->setText(limitations.join(QLatin1Char('\n')));label->setVisible(!limitations.isEmpty());
    }
}
} // namespace ffmpegpp::widgets
