#include "library_panel.hpp"

#include <QCheckBox>
#include <QComboBox>
#include <QDrag>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QListWidgetItem>
#include <QMimeData>
#include <QPushButton>
#include <QSettings>
#include <QSignalBlocker>
#include <QScopedValueRollback>
#include <QStandardItemModel>
#include <QStyle>
#include <QVBoxLayout>
#include <QWidget>
#include <algorithm>
#include <array>
#include <functional>
#include <memory>

namespace ffmpegpp::widgets {
namespace {
using model::LogicBlockType;
using model::LogicGateType;
using model::MediaType;
using model::PipelineNode;
using model::PipelineStepType;

QString categoryLabel(const QString& key) {
    if (key == "video") return QStringLiteral("视频");
    if (key == "audio") return QStringLiteral("音频");
    if (key == "image") return QStringLiteral("图像");
    if (key == "generic") return QStringLiteral("通用");
    if (key == "control") return QStringLiteral("控制");
    if (key == "container") return QStringLiteral("容器");
    return QStringLiteral("插件");
}

QIcon categoryIcon(QWidget* widget, const QString& category) {
    QStyle::StandardPixmap pixmap = QStyle::SP_FileIcon;
    if (category == "video") pixmap = QStyle::SP_MediaPlay;
    else if (category == "audio") pixmap = QStyle::SP_MediaVolume;
    else if (category == "image") pixmap = QStyle::SP_FileDialogContentsView;
    else if (category == "control") pixmap = QStyle::SP_CommandLink;
    else if (category == "container") pixmap = QStyle::SP_DirIcon;
    else if (category == "plugin") pixmap = QStyle::SP_DriveNetIcon;
    return widget->style()->standardIcon(pixmap);
}

QString chineseLabel(const QString& type) {
    static const QHash<QString, QString> labels{
        {"start", "开始"}, {"output", "输出"}, {"avProcess", "音视频处理"},
        {"subtitle", "字幕烧录"}, {"clip", "片段截取"}, {"frame", "帧提取"},
        {"speed", "变速"}, {"extractAudio", "提取音频"}, {"videoFrameRate", "帧率转换"},
        {"videoDeinterlace", "视频去隔行"}, {"videoReverse", "视频倒放"}, {"videoFade", "视频淡入淡出"},
        {"audioQuality", "音质调整"}, {"audioSpeed", "调整速度"}, {"audioVolume", "调整音量"},
        {"audioCompressor", "压缩动态范围"}, {"audioMetadata", "元信息编辑"}, {"audioFade", "音频淡入淡出"},
        {"audioNormalize", "响度标准化"}, {"audioNoiseGate", "音频噪声门"}, {"audioDenoise", "音频降噪"},
        {"audioSilenceTrim", "静音裁剪"}, {"audioSpectrum", "音频频谱图"}, {"audioWaveform", "音频波形图"},
        {"audioReverse", "音频倒放"}, {"audioEqualizer", "音频均衡器"}, {"imageBrightness", "亮度调节"},
        {"imageNoise", "添加噪点"}, {"imageDenoise", "图片降噪"}, {"imageChannelExtract", "通道提取"},
        {"imageCompress", "图片压缩"}, {"metadataStrip", "元数据删除"}, {"mediaCompress", "体积压缩"},
        {"mediaConvert", "格式转换"}, {"mediaScale", "缩放"}, {"mediaCrop", "裁剪"},
        {"mediaRotate", "旋转翻转"}, {"mediaColor", "色彩调整"}, {"mediaSharpen", "锐化降噪"},
        {"mediaOverlay", "叠加"}, {"concatMedia", "合并媒体"}, {"imageToVideo", "图片合成视频"},
        {"group", "分组"}, {"loop", "循环"}, {"selectiveLoop", "选择性循环"}, {"condition", "条件"}
    };
    return labels.value(type, type);
}

QString englishLabel(const QString& type) {
    static const QHash<QString, QString> labels{
        {"start", "Start"}, {"output", "Output"}, {"avProcess", "AV Process"},
        {"subtitle", "Subtitle"}, {"clip", "Clip"}, {"frame", "Frame"}, {"speed", "Speed"},
        {"extractAudio", "Extract Audio"}, {"videoFrameRate", "Frame Rate"}, {"videoDeinterlace", "Deinterlace"},
        {"videoReverse", "Video Reverse"}, {"videoFade", "Video Fade"}, {"audioQuality", "Audio Quality"},
        {"audioSpeed", "Audio Speed"}, {"audioVolume", "Audio Volume"}, {"audioCompressor", "Dynamic Range"},
        {"audioMetadata", "Metadata"}, {"audioFade", "Audio Fade"}, {"audioNormalize", "Loudness Normalize"},
        {"audioNoiseGate", "Noise Gate"}, {"audioDenoise", "Audio Denoise"}, {"audioSilenceTrim", "Silence Trim"},
        {"audioSpectrum", "Audio Spectrum"}, {"audioWaveform", "Audio Waveform"}, {"audioReverse", "Audio Reverse"},
        {"audioEqualizer", "Audio Equalizer"}, {"imageBrightness", "Brightness"}, {"imageNoise", "Add Noise"},
        {"imageDenoise", "Image Denoise"}, {"imageChannelExtract", "Channel Extract"}, {"imageCompress", "Image Compress"},
        {"metadataStrip", "Metadata Strip"}, {"mediaCompress", "Media Compression"}, {"mediaConvert", "Convert"},
        {"mediaScale", "Scale"}, {"mediaCrop", "Crop"}, {"mediaRotate", "Rotate & Flip"},
        {"mediaColor", "Color Adjust"}, {"mediaSharpen", "Sharpen & Denoise"}, {"mediaOverlay", "Overlay"},
        {"concatMedia", "Concat Media"}, {"imageToVideo", "Image to Video"}, {"group", "Group"},
        {"loop", "Loop"}, {"selectiveLoop", "Selective Loop"}, {"condition", "Condition"}
    };
    return labels.value(type, type);
}

QString descriptionFor(const QString& type) {
    static const QHash<QString, QString> descriptions{
        {"start", "工作流的媒体输入端点。"}, {"output", "工作流的媒体输出端点。"},
        {"avProcess", "配置常见音视频处理参数。"}, {"subtitle", "将字幕轨道烧录到视频。"},
        {"clip", "按时间范围截取媒体片段。"}, {"frame", "从视频中提取指定帧。"},
        {"speed", "调整视频播放速度。"}, {"extractAudio", "从视频中提取音频。"},
        {"videoFrameRate", "调整视频帧率。"}, {"videoDeinterlace", "去除隔行扫描效果。"},
        {"videoReverse", "反转视频播放顺序。"}, {"videoFade", "设置视频淡入淡出。"},
        {"audioQuality", "设置音频编码质量。"}, {"audioSpeed", "调整音频播放速度。"},
        {"audioVolume", "调整音频音量。"}, {"audioCompressor", "压缩音频动态范围。"},
        {"audioMetadata", "编辑音频元信息。"}, {"audioFade", "设置音频淡入淡出。"},
        {"audioNormalize", "标准化音频响度。"}, {"audioNoiseGate", "抑制低电平背景噪声。"},
        {"audioDenoise", "降低音频噪声。"}, {"audioSilenceTrim", "裁去音频静音区段。"},
        {"audioSpectrum", "生成静态音频频谱图。"}, {"audioWaveform", "生成静态音频波形图。"},
        {"audioReverse", "反转音频播放顺序。"}, {"audioEqualizer", "调整多段音频频率。"},
        {"imageBrightness", "调整图片亮度。"}, {"imageNoise", "向图片添加噪点。"},
        {"imageDenoise", "降低图片噪点。"}, {"imageChannelExtract", "提取图片颜色通道。"},
        {"imageCompress", "压缩图片文件体积。"}, {"metadataStrip", "移除媒体元数据。"},
        {"mediaCompress", "压缩媒体文件体积。"}, {"mediaConvert", "转换媒体格式。"},
        {"mediaScale", "调整媒体尺寸。"}, {"mediaCrop", "裁剪媒体画面。"},
        {"mediaRotate", "旋转或翻转媒体。"}, {"mediaColor", "调整媒体色彩。"},
        {"mediaSharpen", "锐化或降噪。"}, {"mediaOverlay", "叠加媒体内容。"},
        {"concatMedia", "合并容器中的媒体文件。"}, {"imageToVideo", "将图片序列合成为视频。"}
    };
    if (type.startsWith("gate:")) return QStringLiteral("逻辑控制节点，可连接控制端口。");
    if (type.startsWith("block:")) return QStringLiteral("将画布中的节点组织为逻辑块。");
    return descriptions.value(type, QStringLiteral("节点配置详情。"));
}

QString gateLabel(LogicGateType type) {
    switch (type) {
    case LogicGateType::and_: return QStringLiteral("与门");
    case LogicGateType::or_: return QStringLiteral("或门");
    case LogicGateType::not_: return QStringLiteral("非门");
    case LogicGateType::nand_: return QStringLiteral("与非门");
    case LogicGateType::nor_: return QStringLiteral("或非门");
    case LogicGateType::xor_: return QStringLiteral("异或门");
    case LogicGateType::xnor_: return QStringLiteral("同或门");
    case LogicGateType::const1: return QStringLiteral("常量真");
    case LogicGateType::const0: return QStringLiteral("常量假");
    case LogicGateType::timeTrigger: return QStringLiteral("时间触发");
    case LogicGateType::random: return QStringLiteral("随机");
    case LogicGateType::filenameMatch: return QStringLiteral("文件名匹配");
    case LogicGateType::extensionMatch: return QStringLiteral("扩展名匹配");
    }
    return QString::fromStdString(model::logicGateName(type));
}

QString gateEnglish(LogicGateType type) {
    return QString::fromStdString(model::logicGateName(type)).toUpper();
}

bool oneOf(const QString& key, std::initializer_list<const char*> values) {
    return std::any_of(values.begin(), values.end(), [&key](const char* value) {
        return key == QLatin1String(value);
    });
}

class MimeListWidget final : public QListWidget {
public:
    using QListWidget::QListWidget;
    std::function<QMimeData*(const QString&)> mimeFactory;
protected:
    void startDrag(Qt::DropActions) override {
        if (!mimeFactory || !currentItem()) return;
        auto* mime = mimeFactory(currentItem()->data(Qt::UserRole).toString());
        if (!mime) return;
        auto* drag = new QDrag(this);
        drag->setMimeData(mime);
        drag->setPixmap(currentItem()->icon().pixmap(24, 24));
        drag->exec(Qt::CopyAction, Qt::CopyAction);
    }
};
} // namespace

NodeLibraryPanel::NodeLibraryPanel(QWidget* parent, QString settingsScope)
    : QDockWidget(QStringLiteral("节点库"), parent), settingsScope_(std::move(settingsScope)) {
    setObjectName(QStringLiteral("node_library_dock"));
    setFeatures(QDockWidget::DockWidgetClosable | QDockWidget::DockWidgetMovable |
                QDockWidget::DockWidgetFloatable);
    setAllowedAreas(Qt::AllDockWidgetAreas);
    setMinimumWidth(260);

    auto* body = new QWidget(this);
    auto* layout = new QVBoxLayout(body);
    layout->setContentsMargins(8, 8, 8, 8);
    layout->setSpacing(6);

    categoryCombo_ = new QComboBox(body);
    categoryCombo_->setObjectName(QStringLiteral("library_category"));
    for (const auto* key : {"video", "audio", "image", "generic", "control", "container", "plugin"})
        categoryCombo_->addItem(categoryLabel(QString::fromLatin1(key)), QString::fromLatin1(key));
    layout->addWidget(categoryCombo_);

    searchEdit_ = new QLineEdit(body);
    searchEdit_->setObjectName(QStringLiteral("library_search"));
    searchEdit_->setPlaceholderText(QStringLiteral("搜索中文名、英文名或类型…"));
    layout->addWidget(searchEdit_);

    availableOnlyCheck_ = new QCheckBox(QStringLiteral("显示可用"), body);
    availableOnlyCheck_->setObjectName(QStringLiteral("library_available_only"));
    availableOnlyCheck_->setToolTip(QStringLiteral("按源媒体与可达转换筛选目录；仍需检查连线和整图。"));
    layout->addWidget(availableOnlyCheck_);
    connect(availableOnlyCheck_, &QCheckBox::toggled, this, [this] { rebuildList(); });

    auto* entriesList = new MimeListWidget(body);
    list_ = entriesList;
    list_->setObjectName(QStringLiteral("library_entries"));
    list_->setSelectionMode(QAbstractItemView::SingleSelection);
    list_->setDragEnabled(true);
    list_->setDragDropMode(QAbstractItemView::DragOnly);
    list_->setDefaultDropAction(Qt::CopyAction);
    entriesList->mimeFactory = [this](const QString& key) { return mimeDataFor(key); };
    layout->addWidget(list_, 1);

    previewTitle_ = new QLabel(QStringLiteral("选择节点查看预览"), body);
    previewTitle_->setObjectName(QStringLiteral("library_preview_title"));
    previewTitle_->setWordWrap(true);
    auto titleFont = previewTitle_->font();
    titleFont.setBold(true);
    previewTitle_->setFont(titleFont);
    layout->addWidget(previewTitle_);

    previewDescription_ = new QLabel(body);
    previewDescription_->setObjectName(QStringLiteral("library_preview_description"));
    previewDescription_->setWordWrap(true);
    layout->addWidget(previewDescription_);

    previewType_ = new QLabel(body);
    previewType_->setObjectName(QStringLiteral("library_preview_type"));
    previewType_->setTextInteractionFlags(Qt::TextSelectableByMouse);
    layout->addWidget(previewType_);

    mediaTypeCombo_ = new QComboBox(body);
    mediaTypeCombo_->setObjectName(QStringLiteral("library_media_type"));
    mediaTypeCombo_->addItem(QStringLiteral("先选择媒体类型"), QVariant());
    mediaTypeCombo_->addItem(QStringLiteral("视频"), QStringLiteral("video"));
    mediaTypeCombo_->addItem(QStringLiteral("图像"), QStringLiteral("image"));
    mediaTypeCombo_->addItem(QStringLiteral("音频"), QStringLiteral("audio"));
    mediaTypeCombo_->setVisible(false);
    layout->addWidget(mediaTypeCombo_);

    favoriteButton_ = new QPushButton(QStringLiteral("☆ 收藏"), body);
    favoriteButton_->setObjectName(QStringLiteral("library_favorite"));
    layout->addWidget(favoriteButton_);
    setWidget(body);

    entries_ = makeBuiltinEntries();
    loadSettings();
    connect(categoryCombo_, qOverload<int>(&QComboBox::currentIndexChanged), this, &NodeLibraryPanel::categoryChanged);
    connect(searchEdit_, &QLineEdit::textChanged, this, &NodeLibraryPanel::searchChanged);
    connect(list_, &QListWidget::currentItemChanged, this, &NodeLibraryPanel::currentEntryChanged);
    connect(list_, &QListWidget::itemDoubleClicked, this, &NodeLibraryPanel::createCurrentEntry);
    connect(favoriteButton_, &QPushButton::clicked, this, &NodeLibraryPanel::toggleCurrentFavorite);
    connect(mediaTypeCombo_, qOverload<int>(&QComboBox::currentIndexChanged), this, [this] {
        if (findEntry(selectedKey_)) updatePreview(selectedKey_);
    });
    rebuildList();
    hide();
}

QVector<NodeLibraryEntry> NodeLibraryPanel::makeBuiltinEntries() const {
    QVector<NodeLibraryEntry> result;
    for (const auto& descriptor : model::NodeCatalog::builtInNodes()) {
        if (!descriptor.nodeType) continue;
        const auto key = QString::fromStdString(descriptor.id);
        QString group;
        if (oneOf(key, {"avProcess", "subtitle", "clip", "frame", "speed", "extractAudio", "videoFrameRate", "videoDeinterlace", "videoReverse", "videoFade"})) group = "video";
        else if (oneOf(key, {"audioQuality", "audioSpeed", "audioVolume", "audioCompressor", "audioMetadata", "audioFade", "audioNormalize", "audioNoiseGate", "audioDenoise", "audioSilenceTrim", "audioSpectrum", "audioWaveform", "audioReverse", "audioEqualizer"})) group = "audio";
        else if (oneOf(key, {"imageBrightness", "imageNoise", "imageDenoise", "imageChannelExtract", "imageCompress"})) group = "image";
        else if (oneOf(key, {"metadataStrip", "mediaCompress", "mediaConvert", "mediaScale", "mediaCrop", "mediaRotate", "mediaColor", "mediaSharpen", "mediaOverlay"})) group = "generic";
        else if (oneOf(key, {"concatMedia", "imageToVideo"})) group = "container";
        else if (key == "start" || key == "output") group = "control";
        else continue; // Old compatibility types stay out of the create catalogue.
        result.push_back({key, key, chineseLabel(key), englishLabel(key), descriptionFor(key), group, {}, categoryIcon(const_cast<NodeLibraryPanel*>(this), group)});
    }
    for (const auto& descriptor : model::NodeCatalog::logicGates()) {
        if (!descriptor.gateType) continue;
        const auto name = QString::fromStdString(model::logicGateName(*descriptor.gateType));
        const auto key = QStringLiteral("gate:") + name;
        result.push_back({key, key, gateLabel(*descriptor.gateType), gateEnglish(*descriptor.gateType), descriptionFor(key), "control",
                          {{QStringLiteral("gate_type"), name}}, categoryIcon(const_cast<NodeLibraryPanel*>(this), "control")});
    }
    for (const auto& descriptor : model::NodeCatalog::logicBlocks()) {
        if (!descriptor.blockType || *descriptor.blockType == LogicBlockType::unknown) continue;
        const auto name = QString::fromStdString(model::logicBlockTypeName(*descriptor.blockType));
        const QString label = name == "group" ? QStringLiteral("分组") : name == "loop" ? QStringLiteral("循环") :
                              name == "selectiveLoop" ? QStringLiteral("选择性循环") : QStringLiteral("条件");
        const QString english = name == "selectiveLoop" ? QStringLiteral("Selective Loop") : name.left(1).toUpper() + name.mid(1);
        const auto key = QStringLiteral("block:") + name;
        result.push_back({key, key, label, english, descriptionFor(key), "control",
                          {{QStringLiteral("block_type"), name}}, categoryIcon(const_cast<NodeLibraryPanel*>(this), "control")});
    }
    return result;
}

QSettings* NodeLibraryPanel::createSettings() const {
    if (settingsScope_.isEmpty()) return new QSettings;
    return new QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("FFmpeg++"), QStringLiteral("NodeLibrary-%1").arg(settingsScope_));
}

void NodeLibraryPanel::loadSettings() {
    std::unique_ptr<QSettings> settings(createSettings());
    favorites_ = settings->value(QStringLiteral("favorites")).toStringList();
    const auto usage = settings->value(QStringLiteral("usageCounts")).toMap();
    for (auto it = usage.cbegin(); it != usage.cend(); ++it) usageCounts_.insert(it.key(), qMax(0, it.value().toInt()));
    const auto recent = settings->value(QStringLiteral("recentSequence")).toMap();
    for (auto it = recent.cbegin(); it != recent.cend(); ++it) recentSequence_.insert(it.key(), it.value().toLongLong());
    nextSequence_ = qMax<qint64>(1, settings->value(QStringLiteral("nextSequence"), 1).toLongLong());
}

void NodeLibraryPanel::saveSettings() const {
    std::unique_ptr<QSettings> settings(createSettings());
    QVariantMap usage;
    for (auto it = usageCounts_.cbegin(); it != usageCounts_.cend(); ++it) usage.insert(it.key(), it.value());
    QVariantMap recent;
    for (auto it = recentSequence_.cbegin(); it != recentSequence_.cend(); ++it) recent.insert(it.key(), QVariant::fromValue<qlonglong>(it.value()));
    settings->setValue(QStringLiteral("favorites"), favorites_);
    settings->setValue(QStringLiteral("usageCounts"), usage);
    settings->setValue(QStringLiteral("recentSequence"), recent);
    settings->setValue(QStringLiteral("nextSequence"), QVariant::fromValue<qlonglong>(nextSequence_));
    settings->sync();
}

QString NodeLibraryPanel::currentCategory() const { return currentCategory_; }
void NodeLibraryPanel::setCategory(const QString& category) {
    const int index = categoryCombo_->findData(category);
    if (index >= 0 && index != categoryCombo_->currentIndex()) categoryCombo_->setCurrentIndex(index);
}
QString NodeLibraryPanel::searchText() const { return searchEdit_->text(); }
void NodeLibraryPanel::setSearchText(const QString& text) { searchEdit_->setText(text); }
QStringList NodeLibraryPanel::visibleEntryKeys() const {
    QStringList keys;
    for (int row = 0; row < list_->count(); ++row) keys.push_back(list_->item(row)->data(Qt::UserRole).toString());
    return keys;
}
QString NodeLibraryPanel::selectedEntryKey() const { return selectedKey_; }
int NodeLibraryPanel::useCount(const QString& key) const { return usageCounts_.value(key, 0); }
bool NodeLibraryPanel::isFavorite(const QString& key) const { return favorites_.contains(key); }
void NodeLibraryPanel::setSceneCenter(const QPointF& position) { sceneCenter_ = position; }
QComboBox* NodeLibraryPanel::categorySelector() const { return categoryCombo_; }
QLineEdit* NodeLibraryPanel::searchEditor() const { return searchEdit_; }
QListWidget* NodeLibraryPanel::entryList() const { return list_; }
QLabel* NodeLibraryPanel::previewTitle() const { return previewTitle_; }
QComboBox* NodeLibraryPanel::mediaTypeSelector() const { return mediaTypeCombo_; }

void NodeLibraryPanel::setFavorite(const QString& key, bool favorite) {
    if (!findEntry(key)) return;
    favorites_.removeAll(key);
    if (favorite) favorites_.prepend(key);
    saveSettings();
    rebuildList();
}

void NodeLibraryPanel::setPluginEntries(QVector<NodeLibraryEntry> entries) {
    entries_.erase(std::remove_if(entries_.begin(), entries_.end(), [](const auto& entry) { return entry.category == "plugin"; }), entries_.end());
    for (auto& entry : entries) {
        if (entry.key.isEmpty() || entry.type.isEmpty() || findEntry(entry.key)) continue;
        entry.category = QStringLiteral("plugin");
        if (entry.englishLabel.isEmpty()) entry.englishLabel = entry.label;
        if (entry.description.isEmpty()) entry.description = QStringLiteral("插件节点。");
        if (entry.icon.isNull()) entry.icon = categoryIcon(this, entry.category);
        entries_.push_back(std::move(entry));
    }
    rebuildList();
}

void NodeLibraryPanel::setGenericMediaType(std::optional<model::MediaType> type) {
    if (!type) { mediaTypeCombo_->setCurrentIndex(0); return; }
    const auto name = QString::fromStdString(model::mediaTypeName(*type));
    const int index = mediaTypeCombo_->findData(name);
    if (index >= 0 && mediaTypeCombo_->model()->flags(mediaTypeCombo_->model()->index(index, 0)).testFlag(Qt::ItemIsEnabled))
        mediaTypeCombo_->setCurrentIndex(index);
}

void NodeLibraryPanel::setContainerContext(bool container) {
    if (containerContext_ == container) return;
    containerContext_ = container;
    rebuildList();
}
bool NodeLibraryPanel::isContainerContext() const { return containerContext_; }
void NodeLibraryPanel::setSourceMediaType(std::optional<MediaType> type) {
    setSourceMediaTypes(type ? std::set<MediaType>{*type} : std::set<MediaType>{});
}
void NodeLibraryPanel::setSourceMediaTypes(std::set<MediaType> types) {
    sourceMediaTypes_ = std::move(types);
    rebuildList();
}
void NodeLibraryPanel::setShowAvailableOnly(bool enabled) { availableOnlyCheck_->setChecked(enabled); }
bool NodeLibraryPanel::showAvailableOnly() const { return availableOnlyCheck_->isChecked(); }

std::set<MediaType> NodeLibraryPanel::reachableMediaTypes() const {
    auto usable = sourceMediaTypes_;
    // Only file-producing conversions are catalogue entrances. Frame's batch
    // directory is deliberately excluded; this is not a graph execution check.
    // Match Flutter: imageToVideo expands the global closure even when its
    // catalogue entry is hidden outside a container editing context.
    const std::array entrances{PipelineStepType::extractAudio, PipelineStepType::audioSpectrum,
                               PipelineStepType::audioWaveform, PipelineStepType::imageToVideo};
    bool expanded;
    do {
        expanded = false;
        for (const auto type : entrances) {
            const PipelineNode node("", type);
            const auto inputs = node.inputTypes();
            const auto output = type == PipelineStepType::imageToVideo ? std::optional{MediaType::video} : node.outputType();
            if (output && std::any_of(inputs.begin(), inputs.end(), [&usable](MediaType kind) { return usable.contains(kind); }))
                expanded = usable.insert(*output).second || expanded;
        }
    } while (expanded);
    return usable;
}

bool NodeLibraryPanel::allowedInContext(const NodeLibraryEntry& entry) const {
    if (entry.category == "container" && !containerContext_) return false;
    if (!showAvailableOnly() || sourceMediaTypes_.empty()) return true;
    // Generic media is chosen in the preview. Plugin availability comes only
    // from the caller's current enabled catalogue, never a saved snapshot.
    if (entry.category == "control" || entry.category == "plugin" || isGeneric(entry)) return true;
    const auto type = model::pipelineTypeFromName(entry.type.toStdString());
    if (!type) return false;
    const auto usable = reachableMediaTypes();
    const auto inputs = PipelineNode("", *type).inputTypes();
    return std::any_of(inputs.begin(), inputs.end(), [&usable](MediaType kind) { return usable.contains(kind); });
}

bool NodeLibraryPanel::isGeneric(const NodeLibraryEntry& entry) const {
    const auto type = model::pipelineTypeFromName(entry.type.toStdString());
    return type && PipelineNode::genericMediaTypes().contains(*type);
}

bool NodeLibraryPanel::supportsMedia(const NodeLibraryEntry& entry, model::MediaType type) const {
    const auto pipeline = model::pipelineTypeFromName(entry.type.toStdString());
    if (!pipeline) return false;
    const auto it = PipelineNode::genericSupportedKinds().find(*pipeline);
    if (it == PipelineNode::genericSupportedKinds().end()) return false;
    const auto wanted = model::mediaTypeName(type);
    return std::any_of(it->second.begin(), it->second.end(), [&wanted](auto candidate) { return model::mediaTypeName(candidate) == wanted; });
}

QVariantMap NodeLibraryPanel::paramsFor(const NodeLibraryEntry& entry) const {
    auto params = entry.defaultParams;
    if (isGeneric(entry)) {
        const auto media = mediaTypeCombo_->currentData().toString();
        if (!media.isEmpty()) params.insert(QStringLiteral("media_type"), media);
    }
    return params;
}

void NodeLibraryPanel::categoryChanged(int index) {
    const auto category = categoryCombo_->itemData(index).toString();
    if (category == currentCategory_) return;
    currentCategory_ = category;
    searchEdit_->clear();
    selectedKey_.clear();
    updatePreview({});
    rebuildList();
}
void NodeLibraryPanel::searchChanged(const QString&) { rebuildList(); }

void NodeLibraryPanel::rebuildList() {
    const auto query = searchEdit_->text().trimmed().toLower();
    QVector<const NodeLibraryEntry*> visible;
    for (const auto& entry : entries_) {
        if (entry.category != currentCategory_ || !allowedInContext(entry)) continue;
        const auto searchable = (entry.label + QLatin1Char(' ') + entry.englishLabel + QLatin1Char(' ') + entry.type).toLower();
        if (query.isEmpty() || searchable.contains(query)) visible.push_back(&entry);
    }
    std::sort(visible.begin(), visible.end(), [this](const auto* a, const auto* b) {
        const bool favoriteA = favorites_.contains(a->key), favoriteB = favorites_.contains(b->key);
        if (favoriteA != favoriteB) return favoriteA;
        const bool recentA = recentSequence_.contains(a->key), recentB = recentSequence_.contains(b->key);
        if (recentA != recentB) return recentA;
        if (recentA && recentSequence_.value(a->key) != recentSequence_.value(b->key)) return recentSequence_.value(a->key) > recentSequence_.value(b->key);
        const int countA = usageCounts_.value(a->key), countB = usageCounts_.value(b->key);
        if (countA != countB) return countA > countB;
        const int byName = QString::compare(a->englishLabel.toLower(), b->englishLabel.toLower(), Qt::CaseSensitive);
        return byName == 0 ? a->key < b->key : byName < 0;
    });

    const QString previousKey = selectedKey_;
    bool selectionRestored = false;
    {
        const QSignalBlocker blocker(list_);
        list_->clear();
        for (const auto* entry : visible) {
            auto* item = new QListWidgetItem(entry->icon, entry->label + QLatin1Char(' ') + entry->description, list_);
            item->setData(Qt::UserRole, entry->key);
            item->setToolTip(QStringLiteral("%1 · %2 (%3)").arg(entry->label, entry->englishLabel, entry->type));
            item->setSizeHint(QSize(0, 54));
            if (entry->key == previousKey) { list_->setCurrentItem(item); selectionRestored = true; }
        }
    }
    if (!selectionRestored) selectedKey_.clear();
    updatePreview(selectionRestored ? previousKey : QString());
}

const NodeLibraryEntry* NodeLibraryPanel::findEntry(const QString& key) const {
    const auto it = std::find_if(entries_.cbegin(), entries_.cend(), [&key](const auto& entry) { return entry.key == key; });
    return it == entries_.cend() ? nullptr : &*it;
}

void NodeLibraryPanel::updatePreview(const QString& key) {
    const bool changed = selectedKey_ != key;
    selectedKey_ = key;
    const auto* entry = findEntry(key);
    const bool selected = entry != nullptr;
    previewTitle_->setText(selected ? entry->label : QStringLiteral("选择节点查看预览"));
    previewDescription_->setText(selected ? entry->description : QString());
    previewType_->setText(selected ? QStringLiteral("%1  ·  %2").arg(entry->englishLabel, entry->type) : QString());
    favoriteButton_->setEnabled(selected);
    favoriteButton_->setText(selected && favorites_.contains(key) ? QStringLiteral("★ 已收藏") : QStringLiteral("☆ 收藏"));
    mediaTypeCombo_->setVisible(selected && isGeneric(*entry));
    if (!selected || !isGeneric(*entry)) return;
    const QSignalBlocker blocker(mediaTypeCombo_);
    if (changed) mediaTypeCombo_->setCurrentIndex(0);
    auto* items = qobject_cast<QStandardItemModel*>(mediaTypeCombo_->model());
    const std::array<MediaType, 3> kinds{MediaType::video, MediaType::image, MediaType::audio};
    for (int i = 0; i < static_cast<int>(kinds.size()); ++i) {
        const int index = i + 1;
        if (items) items->item(index)->setEnabled(supportsMedia(*entry, kinds[static_cast<std::size_t>(i)]));
    }
}

void NodeLibraryPanel::currentEntryChanged(QListWidgetItem* current, QListWidgetItem*) {
    updatePreview(current ? current->data(Qt::UserRole).toString() : QString());
}
void NodeLibraryPanel::toggleCurrentFavorite() {
    if (!selectedKey_.isEmpty()) setFavorite(selectedKey_, !favorites_.contains(selectedKey_));
}
void NodeLibraryPanel::createCurrentEntry(QListWidgetItem* item) {
    if (item) requestCreate(item->data(Qt::UserRole).toString(), sceneCenter_);
}

void NodeLibraryPanel::recordUse(const QString& key) {
    usageCounts_[key] = usageCounts_.value(key) + 1;
    recentSequence_[key] = nextSequence_++;
    // Flutter keeps only the six most recently used distinct node types.
    if (recentSequence_.size() > 6) {
        auto oldest = std::min_element(recentSequence_.cbegin(), recentSequence_.cend(),
            [](qint64 a, qint64 b) { return a < b; });
        if (oldest != recentSequence_.cend()) recentSequence_.remove(oldest.key());
    }
    saveSettings();
}

quint64 NodeLibraryPanel::activeCreationRequestId() const { return activeCreationRequestId_; }

bool NodeLibraryPanel::confirmCreation(quint64 requestId, bool success) {
    const auto it = pendingCreations_.find(requestId);
    if (it == pendingCreations_.end()) return false;
    const auto key = it.value();
    pendingCreations_.erase(it);
    if (success) {
        recordUse(key);
        rebuildList();
    }
    return true;
}

bool NodeLibraryPanel::dispatchCreation(const NodeLibraryEntry& entry, const QVariantMap& params,
                                       const QPointF& scenePosition) {
    if (!allowedInContext(entry)) return false;
    if (isGeneric(entry)) {
        const auto media = model::mediaTypeFromName(params.value(QStringLiteral("media_type")).toString().toStdString());
        if (!media || !supportsMedia(entry, *media)) return false;
    }
    // Copy catalogue values before dispatch: the receiver may replace the
    // enabled plugin catalogue or rebuild this panel during the command.
    const auto type = entry.type;
    const auto requestId = nextCreationRequestId_++;
    pendingCreations_.insert(requestId, entry.key);
    const QScopedValueRollback<quint64> active(activeCreationRequestId_, requestId);
    emit nodeRequested(type, params, scenePosition);
    return true;
}

bool NodeLibraryPanel::requestCreate(const QString& key, const QPointF& scenePosition) {
    const auto* entry = findEntry(key);
    return entry && dispatchCreation(*entry, paramsFor(*entry), scenePosition);
}

QMimeData* NodeLibraryPanel::createNodeMimeData(const QString& key, const QString& type, const QVariantMap& params) {
    auto* mime = new QMimeData;
    const QJsonObject payload{{QStringLiteral("version"), 1}, {QStringLiteral("key"), key},
                              {QStringLiteral("type"), type}, {QStringLiteral("params"), QJsonObject::fromVariantMap(params)}};
    mime->setData(QString::fromLatin1(nodeMimeType), QJsonDocument(payload).toJson(QJsonDocument::Compact));
    return mime;
}

bool NodeLibraryPanel::decodeNodeMimeData(const QMimeData& mimeData, QString* key, QString* type, QVariantMap* params) {
    if (!mimeData.hasFormat(QString::fromLatin1(nodeMimeType))) return false;
    QJsonParseError error;
    const auto document = QJsonDocument::fromJson(mimeData.data(QString::fromLatin1(nodeMimeType)), &error);
    if (error.error != QJsonParseError::NoError || !document.isObject()) return false;
    const auto payload = document.object();
    if (payload.value(QStringLiteral("version")) != QJsonValue(1) || !payload.value(QStringLiteral("key")).isString() ||
        payload.value(QStringLiteral("key")).toString().isEmpty() || !payload.value(QStringLiteral("type")).isString() ||
        payload.value(QStringLiteral("type")).toString().isEmpty() || !payload.value(QStringLiteral("params")).isObject()) return false;
    if (key) *key = payload.value(QStringLiteral("key")).toString();
    if (type) *type = payload.value(QStringLiteral("type")).toString();
    if (params) *params = payload.value(QStringLiteral("params")).toObject().toVariantMap();
    return true;
}

QMimeData* NodeLibraryPanel::mimeDataFor(const QString& key) const {
    const auto* entry = findEntry(key);
    return entry && allowedInContext(*entry) ? createNodeMimeData(entry->key, entry->type, paramsFor(*entry)) : nullptr;
}

bool NodeLibraryPanel::handleCanvasDrop(const QMimeData& mimeData, const QPointF& scenePosition) {
    QString key, type;
    QVariantMap params;
    if (!decodeNodeMimeData(mimeData, &key, &type, &params)) return false;
    const auto* entry = findEntry(key);
    if (!entry || entry->type != type) return false;
    // Preserve processing values from the drag, but identities and defaults
    // belonging to a current plugin/gate/block entry cannot be spoofed.
    for (auto it = entry->defaultParams.cbegin(); it != entry->defaultParams.cend(); ++it) {
        if (params.contains(it.key()) && params.value(it.key()) != it.value()) return false;
        params.insert(it.key(), it.value());
    }
    return dispatchCreation(*entry, params, scenePosition);
}

} // namespace ffmpegpp::widgets
