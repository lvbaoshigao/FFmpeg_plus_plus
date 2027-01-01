#include "property_panel.h"
#include "combo_row.h"

#include <QApplication>
#include <QEvent>
#include <QCheckBox>
#include <QComboBox>
#include <QFileDialog>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QScrollArea>
#include <QScrollBar>
#include <QStyle>
#include <QSignalBlocker>
#include <QTimer>
#include <QVBoxLayout>
#include <algorithm>
#include <cmath>

namespace ffmpegpp::widgets {
QString optionLabel(const QString& option) {
    if (option == "clip") return QCoreApplication::translate("PropertyPanel", "截取片段");
    static const std::map<QString,QString> labels{{"keep","保持原样"},{"suffix","添加后缀"},{"custom","自定义"},{"video","视频"},{"audio","音频"},{"image","图片"},{"external","外挂字幕"},{"embedded","内嵌字幕"},{"index","按编号"},{"manual","手动"},{"copy","流复制"},{"reencode","重新编码"},{"full","完整"},{"range","范围"},{"single","单帧"},{"all","全部"},{"none","不启用"},{"light","轻度"},{"balanced","均衡"},{"strong","强力"},{"brightness","亮度"},{"contrast","对比度"},{"saturation","饱和度"},{"gamma","伽马"},{"hue","色相"},{"vignette","暗角"},{"denoise","降噪"},{"sharpen","锐化"},{"grayscale","黑白"},
        {"absolute", "目标尺寸"}, {"contain", "保持比例适应"}, {"cover", "裁剪填满"}, {"fill", "拉伸填满"},
        {"inside", "仅缩小"}, {"outside", "仅放大"}, {"isolate", "灰度提取"}, {"colorize", "保留颜色"},
        {"width", "按宽度"}, {"height", "按高度"}, {"percent", "按百分比"}, {"remove", "移除区域"},
        {"horizontal", "水平"}, {"vertical", "垂直"}, {"hflip", "水平翻转"}, {"vflip", "垂直翻转"}, {"both", "水平和垂直"},
        {"top-left", "左上角"}, {"top-right", "右上角"}, {"bottom-left", "左下角"}, {"bottom-right", "右下角"},
        {"center", "居中"}, {"auto", "自动"}, {"fast", "快速"}, {"slow", "慢速"}, {"medium", "中等"},
        {"high", "高"}, {"low", "低"}, {"default", "默认"}, {"lossless", "无损"}, {"first", "首个"}, {"last", "末个"},
        {"random", "随机"}, {"value", "固定值"}, {"factor", "指定倍数"}, {"preset", "预设"},
        {"bitrate", "指定码率"}, {"original", "原始分辨率"}, {"crf", "恒定质量 (CRF)"}, {"cbr", "恒定码率 (CBR)"},
        {"ultrafast", "最快"}, {"superfast", "极快"}, {"veryfast", "很快"}, {"faster", "较快"}, {"slower", "较慢"}, {"veryslow", "最慢"},
        {"start", "开头"}, {"end", "结尾"}, {"u", "均匀噪点"}, {"t", "动态噪点"}, {"p", "图案噪点"},
        {"r", "红色"}, {"g", "绿色"}, {"b", "蓝色"}, {"tri", "线性"}, {"qsin", "四分之一正弦"},
        {"exp", "指数"}, {"log", "对数"}, {"qua", "二次曲线"}, {"squ", "平方根"}, {"par", "抛物线"},
        {"hqdn3d", "三维降噪 (HQDN3D)"}, {"nlmeans", "非局部均值降噪"}};
    const auto i=labels.find(option);return i==labels.end()?option:QCoreApplication::translate("PropertyPanel",i->second.toUtf8().constData());
}
namespace {
using J=model::Json;
FormField annotation(const char* key,const char* label) {FormField f;f.key=key;f.label=QString::fromUtf8(label);return f;}

enum class ParameterSection { identity, media, video, audio, processing, output, advanced, plugin, appearance };

ParameterSection sectionFor(const FormField& field, const model::PipelineNode& node) {
    if (field.key == "node_name") return ParameterSection::identity;
    if (field.key == "node_color") return ParameterSection::appearance;
    if (field.key == "media_type") return ParameterSection::media;
    if (field.key.starts_with("values/")) return ParameterSection::plugin;
    if (node.type == model::PipelineStepType::output) return ParameterSection::output;
    const bool avProcess = node.type == model::PipelineStepType::avProcess ||
        (node.type == model::PipelineStepType::mediaConvert && node.mediaKind() == model::MediaType::video);
    if (avProcess) {
        if (field.key == "vf_filters" || field.key == "af_filters" || field.key == "overwrite") return ParameterSection::advanced;
        if (field.key.starts_with("audio_") || field.key == "sample_rate") return ParameterSection::audio;
        return ParameterSection::video;
    }
    return ParameterSection::processing;
}

QString sectionLabel(ParameterSection section) {
    switch (section) {
    case ParameterSection::identity: return QCoreApplication::translate("PropertyPanel", "节点信息");
    case ParameterSection::appearance: return QCoreApplication::translate("PropertyPanel", "节点属性");
    case ParameterSection::media: return QCoreApplication::translate("PropertyPanel", "媒体类型");
    case ParameterSection::video: return QCoreApplication::translate("PropertyPanel", "视频参数");
    case ParameterSection::audio: return QCoreApplication::translate("PropertyPanel", "音频参数");
    case ParameterSection::processing: return QCoreApplication::translate("PropertyPanel", "处理参数");
    case ParameterSection::output: return QCoreApplication::translate("PropertyPanel", "输出设置");
    case ParameterSection::advanced: return QCoreApplication::translate("PropertyPanel", "高级参数");
    case ParameterSection::plugin: return QCoreApplication::translate("PropertyPanel", "插件参数");
    }
    return {};
}

QString fieldHelp(const FormField& field) {
    if (field.conditionKey == "extract_mode" && field.conditionValues.contains("clip"))
        return QCoreApplication::translate("PropertyPanel", "输入秒数或时:分:秒.毫秒");
    if (field.key == "node_name") return QCoreApplication::translate("PropertyPanel", "留空使用默认节点名称");
    if (field.key == "node_color") return QCoreApplication::translate("PropertyPanel", "留空使用节点默认颜色");
    if (field.key == "manual_order") return QCoreApplication::translate("PropertyPanel", "按顺序输入容器编号，使用英文逗号分隔，例如 42,2,7");
    if (field.key == "output_dir") return QCoreApplication::translate("PropertyPanel", "留空跟随应用的默认输出目录");
    if (field.key == "target_w" || field.key == "target_h") return QCoreApplication::translate("PropertyPanel", "可留空一项，按原图比例计算");
    if (field.kind == FieldKind::json) return QCoreApplication::translate("PropertyPanel", "输入 JSON，修改会即时保存并校验");
    if (field.minimum && field.maximum) return QCoreApplication::translate("PropertyPanel", "范围：%1 ～ %2").arg(*field.minimum).arg(*field.maximum);
    if (field.minimum) return QCoreApplication::translate("PropertyPanel", "最小值：%1").arg(*field.minimum);
    return {};
}
}

PropertyPanel::PropertyPanel(QWidget* parent) : QWidget(parent) {
    setObjectName("property_panel");
    setProperty("role", "surface");
    setMinimumWidth(240);
    auto* layout = new QVBoxLayout(this);
    layout->setContentsMargins(12, 12, 12, 12);
    layout->setSpacing(8);
    // The enclosing dock already supplies the Properties caption.
    title_ = new QLabel(this);
    title_->setObjectName("properties_title");
    title_->setTextFormat(Qt::PlainText);
    title_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    title_->setWordWrap(true);
    auto font = title_->font();
    font.setWeight(QFont::DemiBold);
    title_->setFont(font);
    layout->addWidget(title_);
    typeTag_ = new QLabel(this);
    typeTag_->setObjectName("properties_type_tag");
    typeTag_->setProperty("role", "secondary");
    typeTag_->setTextFormat(Qt::PlainText);
    typeTag_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    typeTag_->setWordWrap(true);
    layout->addWidget(typeTag_);
    hint_ = new QLabel(this);
    hint_->setObjectName("properties_hint");
    hint_->setProperty("role", "muted");
    hint_->setWordWrap(true);
    layout->addWidget(hint_);
    scroll_ = new QScrollArea(this);
    scroll_->setObjectName("properties_scroll");
    scroll_->setWidgetResizable(true);
    scroll_->setFrameShape(QFrame::NoFrame);
    scroll_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    scroll_->setAlignment(Qt::AlignTop);
    layout->addWidget(scroll_, 1);
    status_ = new QLabel(this);
    status_->setObjectName("properties_status");
    status_->setProperty("role", "muted");
    status_->setWordWrap(true);
    layout->addWidget(status_);
    rebuild();
}
void PropertyPanel::changeEvent(QEvent* event) {
    QWidget::changeEvent(event);
    if (event->type() == QEvent::LanguageChange && body_) rebuild();
}
void PropertyPanel::setGraph(model::PipelineGraph* graph) {
    if (graph_!=graph) { sourcePath_.clear(); sourceMetadata_={}; containerNumbers_.reset(); }
    graph_=graph;pluginDefinitions_.clear();selectedIds_.clear();rebuild();
}
void PropertyPanel::setSelectedNodeIds(const QStringList& ids) {selectedIds_=ids;selectedIds_.removeDuplicates();rebuild();}
void PropertyPanel::setSourcePath(const QString& path) {
    if (sourcePath_!=path) sourceMetadata_={};
    sourcePath_=path;
    if (auto* label=body_->findChild<QLabel*>("source_path")) label->setText(path.isEmpty()?QCoreApplication::translate("PropertyPanel", "尚未绑定源文件"):path);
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
void PropertyPanel::setDefaultOutputDirectory(const QString& path) {
    if (defaultOutputDirectory_ == path) return;
    defaultOutputDirectory_ = path;
    updateOutputPreview(selectedNodes());
}
void PropertyPanel::refresh() {rebuild();}
void PropertyPanel::setPluginFields(const QString& id,const J& fields,bool editable,bool crop) {pluginDefinitions_[id.toStdString()]={fields,editable,crop};rebuild();}
model::PipelineNode* PropertyPanel::findNode(const QString& id) const {
    if(!graph_)return nullptr;
    const auto i=std::find_if(graph_->nodes.begin(),graph_->nodes.end(),[&](const auto& n){return n.id==id.toStdString();});return i==graph_->nodes.end()?nullptr:&*i;
}
std::vector<model::PipelineNode*> PropertyPanel::selectedNodes() const {
    std::vector<model::PipelineNode*> nodes; for(const auto& id:selectedIds_)if(auto* n=findNode(id))nodes.push_back(n);return nodes;
}
bool PropertyPanel::applyCrop(int revision, const QString& path, QRect area) {
    if (revision != generation_ || path != sourcePath_ || selectedIds_.size() != 1 || area.isEmpty() ||
        area.left() < 0 || area.top() < 0 || area.right() >= sourceMetadata_.width.value_or(100000) ||
        area.bottom() >= sourceMetadata_.height.value_or(100000)) return false;
    auto* node = findNode(selectedIds_.first());
    if (!node) return false;
    using Type = model::PipelineStepType;
    const J patch{{"crop_x",area.x()}, {"crop_y",area.y()}, {"crop_w",area.width()}, {"crop_h",area.height()}};
    auto next = node->params;
    if (node->type == Type::plugin) {
        const auto found = pluginDefinitions_.find(node->id);
        if (found == pluginDefinitions_.end() || !found->second.editable || !found->second.crop ||
            !next.contains("values") || !next["values"].is_object()) return false;
        const auto fields = NodeFormSchema::pluginFields(found->second.fields);
        for (const auto& [key, value] : patch.items()) {
            const auto field = std::find_if(fields.begin(), fields.end(), [&](const auto& f) { return f.key == "values/" + key; });
            if (field == fields.end() || !NodeFormSchema::validate(*field,value).isEmpty()) return false;
        }
        next["values"].update(patch);
    } else {
        if (node->type != Type::videoCrop && node->type != Type::imageCrop && node->type != Type::mediaCrop) return false;
        next.update(patch);
        if (node->type == Type::videoCrop) { next["crop_mode"] = "keep"; next["regions"] = J::array(); next["frame_number"] = 0; }
    }
    const auto id = selectedIds_.first();
    emit parametersAboutToChange();
    if (revision != generation_ || !(node = findNode(id))) return false;
    node->params = std::move(next);
    emit parametersChanged({id});
    QTimer::singleShot(0, this, [this] { rebuild(); });
    return true;
}
void PropertyPanel::addNodeHeader(const std::vector<model::PipelineNode*>& nodes) {
    const auto* descriptor=model::NodeCatalog::find(nodes.front()->type);
    title_->setText(nodes.size()==1?(descriptor?tr(descriptor->label.c_str()):tr("未知类型")):QCoreApplication::translate("PropertyPanel", "已选 %1 个节点 · 共同属性").arg(nodes.size()));
    QStringList types;
    for (const auto* node : nodes) {
        const auto type = QString::fromStdString(model::pipelineTypeName(node->type));
        if (!types.contains(type)) types << type;
    }
    typeTag_->setText(types.size() == 1 ? types.front() : QCoreApplication::translate("PropertyPanel", "%1 种节点 · 批量编辑").arg(types.size()));
    typeTag_->setVisible(true);
}
void PropertyPanel::rebuild() {
    if(rebuilding_)return;
    rebuilding_=true;++generation_;
    const bool sameSelection = displayedSelection_ == selectedIds_;
    displayedSelection_ = selectedIds_;
    const int previousScroll = sameSelection ? scroll_->verticalScrollBar()->value() : 0;
    QString focusedName;
    if (sameSelection && body_) {
        if (const auto* focused = QApplication::focusWidget(); focused && body_->isAncestorOf(focused))
            focusedName = focused->objectName();
    }
    auto* old=scroll_->takeWidget(); delete old;
    body_ = new QWidget(scroll_);
    body_->setObjectName("properties_body");
    form_ = new QFormLayout(body_);
    form_->setContentsMargins(4, 4, 8, 12);
    form_->setHorizontalSpacing(8);
    form_->setVerticalSpacing(10);
    form_->setFormAlignment(Qt::AlignTop);
    form_->setRowWrapPolicy(QFormLayout::WrapAllRows);
    form_->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    scroll_->setWidget(body_);
    body_->setAutoFillBackground(false);
    outputPreview_.clear();const auto nodes=selectedNodes();
    hint_->setText(nodes.size() > 1 ? tr("仅显示共同属性；修改会应用到所有选中节点。") : tr("修改即时保存到当前图"));
    title_->setVisible(!nodes.empty());
    hint_->setVisible(!nodes.empty() && !property("ffmpegpp.draftEditor").toBool());
    typeTag_->setVisible(false);
    status_->setVisible(!nodes.empty());
    if(nodes.empty()) {
        title_->clear();
        hint_->clear();
        auto* empty = new QWidget(body_);
        empty->setObjectName("panel_empty_state");
        auto* emptyLayout = new QVBoxLayout(empty);
        emptyLayout->setContentsMargins(16, 28, 16, 28);
        auto* emptyTitle = new QLabel(tr("选择节点开始编辑"), empty);
        emptyTitle->setObjectName("properties_empty_title");
        emptyTitle->setProperty("role", "heading");
        emptyTitle->setAlignment(Qt::AlignCenter);
        emptyTitle->setWordWrap(true);
        emptyLayout->addWidget(emptyTitle);
        auto* emptyDescription = new QLabel(tr("在画布中选择一个或多个节点，便可调整参数和节点外观。"), empty);
        emptyDescription->setProperty("role", "muted");
        emptyDescription->setWordWrap(true);
        emptyDescription->setAlignment(Qt::AlignCenter);
        emptyLayout->addWidget(emptyDescription);
        form_->addRow(empty);
        rebuilding_=false;
        return;
    }
    addNodeHeader(nodes);
    if(std::any_of(nodes.begin(),nodes.end(),[](const auto* n){return n->type==model::PipelineStepType::unknown;})) {
        hint_->setText(QCoreApplication::translate("PropertyPanel", "未知类型 · 只读保留原始数据"));
        status_->setText(QCoreApplication::translate("PropertyPanel", "只读 · 原始数据已保留"));
        for(const auto* n:nodes){auto* raw=new QLabel(QString::fromStdString(n->toJson().dump(2)),body_);raw->setObjectName("unknown_raw_json");raw->setSizePolicy(QSizePolicy::Ignored,QSizePolicy::Preferred);raw->setTextFormat(Qt::PlainText);raw->setWordWrap(true);raw->setTextInteractionFlags(Qt::TextSelectableByMouse|Qt::TextSelectableByKeyboard);form_->addRow(raw);}
        rebuilding_=false;return;
    }
    const auto& first = *nodes.front();
    const auto plugin = pluginDefinitions_.find(first.id);
    using Type = model::PipelineStepType;
    const bool crop = first.type == Type::imageCrop || first.type == Type::videoCrop ||
        (first.type == Type::mediaCrop && first.mediaKind()) || (first.type == Type::plugin &&
        plugin != pluginDefinitions_.end() && plugin->second.editable && plugin->second.crop);
    QPushButton* cropControl = nullptr;
    if (nodes.size() == 1 && crop) {
        auto* select = new QPushButton(tr("框选区域"), body_);
        select->setObjectName("crop_select");
        select->setProperty("role", "primary");
        cropControl = select;
        connect(select, &QPushButton::clicked, this, [this] {
            const auto current = selectedNodes();
            if (current.size() != 1) return;
            const auto& params = current.front()->params;
            const auto& values = current.front()->type == Type::plugin && params.contains("values") ? params.at("values") : params;
            const auto read = [&](const char* key) { return values.contains(key) && values[key].is_number_integer() ? values[key].get<int>() : 0; };
            emit cropRequested(sourcePath_, QSize(sourceMetadata_.width.value_or(0), sourceMetadata_.height.value_or(0)),
                               QRect(read("crop_x"), read("crop_y"), read("crop_w"), read("crop_h")));
        });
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
    std::vector<std::vector<FormField>> nodeFields;
    nodeFields.reserve(nodes.size());
    for (const auto* node : nodes) nodeFields.push_back(fieldsFor(*node));
    auto fields=nodeFields.front();
    for(std::size_t index=1;index<nodes.size();++index) {
        const auto& other=nodeFields[index];
        std::erase_if(fields,[&](const auto& f){return std::none_of(other.begin(),other.end(),[&](const auto& o){return f.key==o.key&&f.kind==o.kind&&f.options==o.options&&f.minimum==o.minimum&&f.maximum==o.maximum&&f.conditionKey==o.conditionKey&&f.conditionValues==o.conditionValues;});});
    }
    std::stable_sort(fields.begin(), fields.end(), [&](const auto& a, const auto& b) {
        return sectionFor(a, *nodes.front()) < sectionFor(b, *nodes.front());
    });
    std::optional<ParameterSection> previousSection = std::nullopt;
    auto addSection = [this](const QString& label) {
        auto* heading = new QLabel(label, body_);
        heading->setObjectName("panel_section_heading");
        heading->setProperty("role", "secondary");
        heading->setWordWrap(true);
        heading->setContentsMargins(0, form_->rowCount() == 0 ? 4 : 14, 0, 4);
        auto font = heading->font();
        font.setWeight(QFont::DemiBold);
        heading->setFont(font);
        form_->addRow(heading);
    };
    for(const auto& f:fields) {
        const auto section = sectionFor(f, *nodes.front());
        // Keep the custom name beside the title and reserve appearance for the
        // final region, after all processing controls and parameter previews.
        if (section == ParameterSection::appearance) continue;
        if(!f.conditionKey.isEmpty()) {
            bool active=true;
            for(std::size_t index=0;index<nodes.size();++index) {
                const auto& own=nodeFields[index];
                const auto i=std::find_if(own.begin(),own.end(),[&](const auto& v){return v.key==f.conditionKey.toStdString();});
                if(i==own.end() || !f.conditionValues.contains(jsonDisplayText(NodeFormSchema::value(*nodes[index],*i))))active=false;
            }
            if(!active)continue;
        }
        if (previousSection != section) {
            if (section != ParameterSection::identity || nodes.size() > 1)
                addSection(sectionLabel(section));
            previousSection = section;
        }
        if (section != ParameterSection::identity && cropControl) {
            form_->addRow(cropControl);
            cropControl = nullptr;
        }
        addField(nodes,f);
    }
    if (cropControl) {
        addSection(sectionLabel(ParameterSection::processing));
        form_->addRow(cropControl);
    }
    if(nodes.size()==1&&nodes.front()->type==model::PipelineStepType::start) {
        addSection(QCoreApplication::translate("PropertyPanel", "源媒体"));
        auto* source=new QLabel(sourcePath_.isEmpty()?QCoreApplication::translate("PropertyPanel", "尚未绑定源文件"):sourcePath_,body_);source->setObjectName("source_path");source->setWordWrap(true);source->setTextFormat(Qt::PlainText);form_->addRow(QCoreApplication::translate("PropertyPanel", "源文件"),source);
        auto* metadata=new QLabel(QString::fromStdString(nodes.front()->params.dump(2)),body_);metadata->setTextFormat(Qt::PlainText);metadata->setWordWrap(true);form_->addRow(QCoreApplication::translate("PropertyPanel", "源媒体信息"),metadata);
    }
    if(nodes.size()==1&&nodes.front()->type==model::PipelineStepType::plugin) {
        const auto p=pluginDefinitions_.find(nodes.front()->id);
        if(p==pluginDefinitions_.end()||!p->second.editable) {
            addSection(QCoreApplication::translate("PropertyPanel", "插件参数 · 只读"));
            auto* raw=new QLabel(QString::fromStdString(nodes.front()->params.dump(2)),body_);raw->setTextFormat(Qt::PlainText);raw->setWordWrap(true);form_->addRow(QCoreApplication::translate("PropertyPanel", "插件不可用 · 参数只读"),raw);
        }
    }
    if(std::all_of(nodes.begin(),nodes.end(),[](const auto* n){return n->type==model::PipelineStepType::output;})) {
        auto* preview=new QLabel(body_);preview->setObjectName("output_path_preview");preview->setWordWrap(true);preview->setTextFormat(Qt::PlainText);preview->setTextInteractionFlags(Qt::TextSelectableByMouse);form_->addRow(QCoreApplication::translate("PropertyPanel", "预计路径（尚未生成文件）"),preview);updateOutputPreview(nodes);
    }
    if(nodes.size()==1&&(nodes.front()->type==model::PipelineStepType::audioReverse||nodes.front()->type==model::PipelineStepType::videoReverse)) {
        addSection(sectionLabel(ParameterSection::processing));
        form_->addRow(new QLabel(QCoreApplication::translate("PropertyPanel", "倒放整个媒体，无额外参数"),body_));
    }
    auto* contextHint=new QLabel(body_);contextHint->setObjectName("context_validation_hint");
    contextHint->setProperty("role", "muted");
    contextHint->setWordWrap(true);contextHint->setTextFormat(Qt::PlainText);form_->addRow(contextHint);
    const auto appearance = std::find_if(fields.begin(), fields.end(), [&](const auto& field) {
        return sectionFor(field, *nodes.front()) == ParameterSection::appearance;
    });
    if (appearance != fields.end()) {
        addSection(sectionLabel(ParameterSection::appearance));
        for (auto field = appearance; field != fields.end(); ++field) addField(nodes, *field);
    }
    for (auto* label : body_->findChildren<QLabel*>()) {
        auto policy = label->sizePolicy();
        int row = -1;
        QFormLayout::ItemRole role;
        form_->getWidgetPosition(label, &row, &role);
        policy.setHorizontalPolicy(row >= 0 && role == QFormLayout::LabelRole
            ? QSizePolicy::Preferred : QSizePolicy::Ignored);
        label->setSizePolicy(policy); // Preserve height-for-width on wrapping labels.
    }
    rebuilding_=false;updateValidation();
    const auto generation = generation_;
    QTimer::singleShot(0, this, [this, generation, previousScroll, focusedName] {
        if (generation != generation_) return;
        if (!focusedName.isEmpty()) {
            auto* focused = QApplication::focusWidget();
            if (!focused || isAncestorOf(focused)) {
                if (auto* replacement = body_->findChild<QWidget*>(focusedName))
                    replacement->setFocus(Qt::OtherFocusReason);
            }
        }
        scroll_->verticalScrollBar()->setValue(previousScroll);
    });
}

void PropertyPanel::addField(const std::vector<model::PipelineNode*>& nodes,const FormField& field) {
    const auto value=NodeFormSchema::value(*nodes.front(),field);
    const bool mixed=std::any_of(nodes.begin()+1,nodes.end(),[&](const auto* n){return NodeFormSchema::value(*n,field)!=value;});
    const auto generation=generation_;
    const auto help = fieldHelp(field);
    auto* row=new QWidget(body_);
    row->setObjectName("row_"+QString::fromStdString(field.key));
    row->setMinimumWidth(0);
    auto* layout=new QVBoxLayout(row);
    layout->setContentsMargins(0,0,0,4);
    layout->setSpacing(4);
    auto* error=new QLabel(row);
    error->setObjectName("error_"+QString::fromStdString(field.key));
    error->setProperty("role", "error");
    error->setTextFormat(Qt::PlainText);
    error->setWordWrap(true);
    auto commit=[this,field,generation](const J& next){if(generation==generation_)writeField(field,next);};
    QWidget* control=nullptr;
    if(field.kind==FieldKind::choice) {
        auto* combo=new QComboBox(row);combo->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);combo->setMinimumContentsLength(8);
        // A placeholder must never be selectable. Selecting it previously left
        // the displayed text out of sync with the actual node parameter.
        combo->setPlaceholderText(mixed ? QCoreApplication::translate("PropertyPanel", "多个值") : QCoreApplication::translate("PropertyPanel", "请选择"));
        for (const auto& o : field.options) combo->addItem(optionLabel(o), o);
        const auto text = jsonDisplayText(value);
        int index = mixed ? -1 : combo->findData(text);
        if (index < 0 && !mixed && !text.isEmpty() && !value.is_null()) {
            combo->addItem(text, text);
            index = combo->count() - 1;
        }
        combo->setCurrentIndex(index);
        control = combo;
        connect(combo, &QComboBox::currentIndexChanged, this, [commit, combo](int i) {
            if (i >= 0) commit(combo->itemData(i).toString().toStdString());
        });
    } else if(field.kind==FieldKind::boolean) {
        auto* box=new QCheckBox(mixed?QCoreApplication::translate("PropertyPanel", "多个值"):QCoreApplication::translate("PropertyPanel", "启用"),row);box->setTristate(mixed);box->setCheckState(mixed?Qt::PartiallyChecked:(value.is_boolean()&&value.get<bool>()?Qt::Checked:Qt::Unchecked));control=box;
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
        auto* line=new QLineEdit(row);line->setText(mixed?QString():jsonDisplayText(value));line->setPlaceholderText(mixed?QCoreApplication::translate("PropertyPanel", "多个值"):QCoreApplication::translate("PropertyPanel", "请输入"));line->setClearButtonEnabled(true);control=line;
        if (!mixed && (field.key == "node_name" || field.key == "node_color" || field.key == "output_dir" ||
                       field.key == "target_w" || field.key == "target_h"))
            line->setPlaceholderText(help);
        line->setMinimumWidth(0);
        connect(line,&QLineEdit::textChanged,this,[commit,field](const QString& input){
            J next=input.toStdString();
            if(field.kind==FieldKind::number||field.kind==FieldKind::integer){bool ok=false;const auto n=input.toDouble(&ok);if(ok&&std::isfinite(n)){if(field.kind==FieldKind::integer){bool intOk=false;const auto integer=input.toLongLong(&intOk);if(intOk)next=integer;else next=n;}else next=n;}}
            else if(field.kind==FieldKind::json){auto parsed=J::parse(input.toStdString(),nullptr,false);if(!parsed.is_discarded())next=std::move(parsed);}
            commit(next);
        });
        if(field.kind==FieldKind::file||field.kind==FieldKind::directory){
            auto* pathRow=new QWidget(row);auto* pathLayout=new QHBoxLayout(pathRow);pathLayout->setContentsMargins(0,0,0,0);pathLayout->addWidget(line,1);auto* browse=new QPushButton(QCoreApplication::translate("PropertyPanel", "浏览…"),pathRow);browse->setObjectName("browse_"+QString::fromStdString(field.key));pathLayout->addWidget(browse);layout->addWidget(pathRow);
            connect(browse,&QPushButton::clicked,this,[this,line,field,generation]{const auto chosen=field.kind==FieldKind::directory?QFileDialog::getExistingDirectory(this,QCoreApplication::translate("PropertyPanel", "选择目录"),line->text()):QFileDialog::getOpenFileName(this,QCoreApplication::translate("PropertyPanel", "选择文件"),line->text());if(generation==generation_&&!chosen.isEmpty())line->setText(chosen);});
        }else layout->addWidget(line);
    }
    control->setObjectName("field_"+QString::fromStdString(field.key));control->setAccessibleName(field.key.starts_with("values/") ? field.label : QCoreApplication::translate("PropertyPanel",field.label.toUtf8().constData()));control->setProperty("fieldKey",QString::fromStdString(field.key));control->setProperty("mixedValue",mixed);
    control->setAccessibleDescription(mixed ? QCoreApplication::translate("PropertyPanel", "选中节点包含多个值。修改将应用到所有选中节点。") : help);
    control->setProperty("fieldHelp", help);
    control->setToolTip(help);
    auto* label = new QLabel((field.key.starts_with("values/") ? field.label : QCoreApplication::translate("PropertyPanel",field.label.toUtf8().constData())) + (field.required ? QStringLiteral(" *") : QString()), row);
    label->setObjectName("label_" + QString::fromStdString(field.key));
    label->setTextFormat(Qt::PlainText);
    label->setWordWrap(true);
    label->setBuddy(control);
    if (auto* combo = qobject_cast<QComboBox*>(control)) layout->addLayout(theme::comboRow(combo, label));
    else {
        // A separate form label with an Ignored width can be measured at zero
        // width. Keep its caption and editor together in one spanning row.
        layout->insertWidget(0, label);
        if (field.kind == FieldKind::boolean || field.kind == FieldKind::checklist) layout->addWidget(control);
    }
    if (field.key == "manual_order" || field.kind == FieldKind::json) {
        auto* helper = new QLabel(help, row);
        helper->setObjectName("help_"+QString::fromStdString(field.key));
        helper->setProperty("role", "muted");
        helper->setWordWrap(true);
        layout->addWidget(helper);
    }
    layout->addWidget(error);error->setVisible(false);
    form_->addRow(row);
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
        else {
            if ((field.key == "target_w" || field.key == "target_h") && value == "")
                node->params.erase(field.key);
            else node->params[field.key] = value;
            if (node->type == model::PipelineStepType::extractAudio && (field.key == "start_time" || field.key == "end_time")) {
                node->params[field.key] = NodeFormSchema::value(*node, field);
                if (node->params.value("extract_mode", J()) == "range") node->params["extract_mode"] = "clip";
            }
            if(field.key=="naming_mode"&&value=="suffix"&&!node->params.contains("naming_value"))node->params["naming_value"]="_processed";
        }
    }
    updateOutputPreview(nodes);updateValidation();emit parametersChanged(ids);
    if(field.kind==FieldKind::choice||field.kind==FieldKind::boolean)QTimer::singleShot(0,this,[this,generation]{if(generation==generation_)rebuild();});
}
void PropertyPanel::updateOutputPreview(const std::vector<model::PipelineNode*>& nodes) {
    auto* preview=body_->findChild<QLabel*>("output_path_preview");if(!preview||nodes.empty())return;
    outputPreview_=outputPathPreview(nodes.front()->params,sourcePath_,defaultOutputDirectory_);
    for(const auto* node:nodes)if(outputPathPreview(node->params,sourcePath_,defaultOutputDirectory_)!=outputPreview_){outputPreview_=QCoreApplication::translate("PropertyPanel", "多个预计路径");break;}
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
            if(f.kind==FieldKind::json&&value.is_string())message=QCoreApplication::translate("PropertyPanel", "请输入有效 JSON");
            if(message.isEmpty())message=NodeFormSchema::validateContext(*node,f,sourceMetadata_,containerNumbers_);
            if(!message.isEmpty()) {
                if(nodes.size()>1)message=QString::fromStdString(node->id)+QStringLiteral("：")+message;
                messages[key]<<message;
            }
            const bool timeField=f.key=="start_time" || f.key=="end_time" || f.key=="range_start" || f.key=="range_end" || f.key=="time";
            if(timeField && !sourceMetadata_.durationSeconds)note(QCoreApplication::translate("PropertyPanel", "源时长未知：仅校验数值和起止关系，无法校验源时间边界"));
            if(f.key.starts_with("crop_") || f.key=="regions") {
                if(!sourceMetadata_.width || !sourceMetadata_.height)note(QCoreApplication::translate("PropertyPanel", "源尺寸未知或不完整：仅校验已知轴与矩形数值，无法确认完整源边界"));
            }
            if(f.key=="frame_number" && !sourceMetadata_.frameCount)note(QCoreApplication::translate("PropertyPanel", "源帧数未知：仅校验参考帧编号为非负整数"));
            if(f.key=="manual_order" && !containerNumbers_)note(QCoreApplication::translate("PropertyPanel", "容器完整编号未知：仅校验语法和重复，无法确认缺失或无效编号"));
        }
    }
    // Aggregate all selected nodes; a later valid value must not hide an earlier error.
    int errorCount = 0;
    for(auto* error : body_->findChildren<QLabel*>()) {
        if(!error->objectName().startsWith("error_"))continue;
        const auto key=error->objectName().mid(6);
        const auto message=messages[key].join(QLatin1Char('\n'));
        error->setText(message);error->setVisible(!message.isEmpty());
        if (!message.isEmpty()) ++errorCount;
        if(auto* control=body_->findChild<QWidget*>("field_"+key)) {
            const bool invalid = !message.isEmpty();
            if (control->property("invalid").toBool() != invalid) {
                control->setProperty("invalid", invalid);
                control->style()->unpolish(control);
                control->style()->polish(control);
                control->update();
            }
            control->setToolTip(invalid ? message : control->property("fieldHelp").toString());
            control->setAccessibleDescription(invalid ? message : control->property("mixedValue").toBool()
                ? QCoreApplication::translate("PropertyPanel", "选中节点包含多个值。修改将应用到所有选中节点。") : control->property("fieldHelp").toString());
        }
    }
    if(auto* label=body_->findChild<QLabel*>("context_validation_hint")) {
        label->setText(limitations.join(QLatin1Char('\n')));label->setVisible(!limitations.isEmpty());
    }
    status_->setText(errorCount > 0 ? QCoreApplication::translate("PropertyPanel", "%1 项需要检查 · 请查看字段提示").arg(errorCount)
        : tr("更改即时保存"));
}
} // namespace ffmpegpp::widgets
