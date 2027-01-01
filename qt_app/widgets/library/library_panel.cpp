#include "library_panel.hpp"
#include "combo_row.h"
#include "icons.h"
#include "wrapping_checkbox.h"

#include <QScrollArea>
#include <QTextLayout>

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDrag>
#include <QKeyEvent>
#include <QPainter>
#include <QResizeEvent>
#include <QScrollBar>
#include <QStackedWidget>
#include <QStyledItemDelegate>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QListWidgetItem>
#include <QMimeData>
#include <QPointer>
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

QString uiText(const QString& source) {
    const auto bytes = source.toUtf8();
    const auto translated = QCoreApplication::translate("NodeLibrary", bytes.constData());
    // The standalone library target can run without the application's translator.
    if (translated == source && qApp->property("ffmpegpp.applicationLanguage").toString() == QLatin1String("en")) {
        static const QHash<QString, QString> fallback{
            {QStringLiteral("节点列表"), QStringLiteral("Node list")},
            {QStringLiteral("方向键选择节点，Enter 添加到画布。"), QStringLiteral("Select a node with the arrow keys and press Enter to add it to the canvas.")},
            {QStringLiteral("收藏"), QStringLiteral("Favorite")}
        };
        return fallback.value(source, source);
    }
    return translated;
}

QString categoryLabel(const QString& key) {
    if (key == "video") return QStringLiteral("视频");
    if (key == "audio") return QStringLiteral("音频");
    if (key == "image") return QStringLiteral("图像");
    if (key == "generic") return QStringLiteral("通用");
    if (key == "control") return QStringLiteral("控制");
    if (key == "container") return QStringLiteral("容器");
    return QStringLiteral("插件");
}

QIcon categoryIcon(const QString& category) {
    using theme::Icon;
    if (category == "video") return theme::icon(Icon::Video);
    if (category == "audio") return theme::icon(Icon::Audio);
    if (category == "image") return theme::icon(Icon::Image);
    if (category == "control") return theme::icon(Icon::Link);
    if (category == "container") return theme::icon(Icon::Projects);
    if (category == "plugin") return theme::icon(Icon::Plugin);
    return theme::icon(Icon::Node);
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

bool englishUi() {
    return qApp->property("ffmpegpp.applicationLanguage").toString() == QLatin1String("en");
}

QString descriptionFor(const QString& type, bool english = false) {
    struct Description { QString zh; QString en; };
    static const QHash<QString, Description> descriptions{
        {"start", {"工作流的媒体输入端点。", "Media input for the workflow."}},
        {"output", {"工作流的媒体输出端点。", "Media output for the workflow."}},
        {"avProcess", {"配置常见音视频处理参数。", "Configure video and audio processing."}},
        {"subtitle", {"将字幕轨道烧录到视频。", "Burn subtitles into a video."}},
        {"clip", {"按时间范围截取媒体片段。", "Extract a clip from a time range."}},
        {"frame", {"从视频中提取指定帧。", "Extract selected frames from a video."}},
        {"speed", {"调整视频播放速度。", "Change the video playback speed."}},
        {"extractAudio", {"从视频中提取音频。", "Extract audio from a video."}},
        {"videoFrameRate", {"调整视频帧率。", "Change the video frame rate."}},
        {"videoDeinterlace", {"去除隔行扫描效果。", "Remove interlacing from a video."}},
        {"videoReverse", {"反转视频播放顺序。", "Reverse video playback."}},
        {"videoFade", {"设置视频淡入淡出。", "Fade video in or out."}},
        {"audioQuality", {"设置音频编码质量。", "Set the audio encoding quality."}},
        {"audioSpeed", {"调整音频播放速度。", "Change the audio playback speed."}},
        {"audioVolume", {"调整音频音量。", "Adjust the audio volume."}},
        {"audioCompressor", {"压缩音频动态范围。", "Compress the dynamic range of audio."}},
        {"audioMetadata", {"编辑音频元信息。", "Edit audio metadata."}},
        {"audioFade", {"设置音频淡入淡出。", "Fade audio in or out."}},
        {"audioNormalize", {"标准化音频响度。", "Normalize audio loudness."}},
        {"audioNoiseGate", {"抑制低电平背景噪声。", "Suppress low-level background noise."}},
        {"audioDenoise", {"降低音频噪声。", "Reduce audio noise."}},
        {"audioSilenceTrim", {"裁去音频静音区段。", "Trim silent sections from audio."}},
        {"audioSpectrum", {"生成静态音频频谱图。", "Generate a still image of the audio spectrum."}},
        {"audioWaveform", {"生成静态音频波形图。", "Generate a still image of the audio waveform."}},
        {"audioReverse", {"反转音频播放顺序。", "Reverse audio playback."}},
        {"audioEqualizer", {"调整多段音频频率。", "Adjust multiple audio frequency bands."}},
        {"imageBrightness", {"调整图片亮度。", "Adjust image brightness."}},
        {"imageNoise", {"向图片添加噪点。", "Add noise to an image."}},
        {"imageDenoise", {"降低图片噪点。", "Reduce image noise."}},
        {"imageChannelExtract", {"提取图片颜色通道。", "Extract color channels from an image."}},
        {"imageCompress", {"压缩图片文件体积。", "Reduce the image file size."}},
        {"metadataStrip", {"移除媒体元数据。", "Remove media metadata."}},
        {"mediaCompress", {"压缩媒体文件体积。", "Reduce the media file size."}},
        {"mediaConvert", {"转换媒体格式。", "Convert the media format."}},
        {"mediaScale", {"调整媒体尺寸。", "Resize the media."}},
        {"mediaCrop", {"裁剪媒体画面。", "Crop the media frame."}},
        {"mediaRotate", {"旋转或翻转媒体。", "Rotate or flip the media."}},
        {"mediaColor", {"调整媒体色彩。", "Adjust media colors."}},
        {"mediaSharpen", {"锐化或降噪。", "Sharpen or reduce noise."}},
        {"mediaOverlay", {"叠加媒体内容。", "Overlay media content."}},
        {"concatMedia", {"合并容器中的媒体文件。", "Combine media files in the container."}},
        {"imageToVideo", {"将图片序列合成为视频。", "Create a video from an image sequence."}}
    };
    if (type.startsWith("gate:")) return english ? QStringLiteral("Connect a logic gate to control ports.")
                                                : QStringLiteral("逻辑控制节点，可连接控制端口。");
    if (type.startsWith("block:")) return english ? QStringLiteral("Organize canvas nodes into a logic block.")
                                                 : QStringLiteral("将画布中的节点组织为逻辑块。");
    const auto it = descriptions.constFind(type);
    if (it == descriptions.cend()) return english ? QStringLiteral("Node settings.") : QStringLiteral("节点配置详情。");
    return english ? it->en : it->zh;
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

constexpr int entryLabelRole = Qt::UserRole + 1;
constexpr int entryDescriptionRole = Qt::UserRole + 2;
constexpr int entryFavoriteRole = Qt::UserRole + 3;

struct EntryText {
    QString label;
    QString description;
};

EntryText entryText(const NodeLibraryEntry& entry) {
    if (entry.category == "plugin") return {entry.label, entry.description};
    const auto label = uiText(entry.label);
    const auto description = uiText(entry.description);
    if (!englishUi()) return {label, description};
    return {label == entry.label ? entry.englishLabel : label,
            description == entry.description ? descriptionFor(entry.key, true) : description};
}

void setListAccessibility(QListWidget* list) {
    list->setAccessibleName(uiText(QStringLiteral("节点列表")));
    list->setAccessibleDescription(uiText(QStringLiteral("方向键选择节点，Enter 添加到画布。")));
}

void setEntryText(QListWidgetItem* item, const NodeLibraryEntry& entry) {
    const auto [label, description] = entryText(entry);
    item->setText(label + QLatin1Char(' ') + description);
    item->setData(entryLabelRole, label);
    item->setData(entryDescriptionRole, description);
    item->setData(Qt::AccessibleTextRole, label);
    const bool pluginLanguage = qApp->property("ffmpegpp.applicationLanguage").toString().startsWith("plugin:");
    const bool showAlias = !pluginLanguage && label != entry.englishLabel;
    item->setData(Qt::AccessibleDescriptionRole, showAlias ? description + QLatin1Char(' ') + entry.englishLabel : description);
    const auto title = showAlias ? label + QStringLiteral(" · ") + entry.englishLabel : label;
    item->setToolTip(QStringLiteral("%1 (%2)\n%3").arg(title, entry.type, description));
}

// A plugin may supply a long identifier without word boundaries. Keep the
// original text for accessibility and use the same wrapping for size and paint.
class PreviewLabel final : public QLabel {
public:
    explicit PreviewLabel(QWidget* parent) : QLabel(parent) {
        setTextFormat(Qt::PlainText);
        setWordWrap(true);
        auto policy = sizePolicy();
        policy.setHorizontalPolicy(QSizePolicy::Ignored);
        policy.setHeightForWidth(true);
        setSizePolicy(policy);
    }
    int heightForWidth(int width) const override { return layoutText(width); }
    QSize minimumSizeHint() const override { return {0, fontMetrics().height()}; }
protected:
    void paintEvent(QPaintEvent*) override {
        QPainter painter(this);
        painter.setPen(palette().color(foregroundRole()));
        layoutText(width(), &painter);
    }
private:
    int layoutText(int width, QPainter* painter = nullptr) const {
        QTextOption option;
        option.setWrapMode(QTextOption::WrapAtWordBoundaryOrAnywhere);
        QTextLayout lines(QString(text()).replace(u'\n', QChar::LineSeparator), font());
        lines.setTextOption(option);
        qreal y = 0;
        lines.beginLayout();
        for (auto line = lines.createLine(); line.isValid(); line = lines.createLine()) {
            line.setLineWidth(qMax(1, width));
            line.setPosition({0, y});
            y += line.height();
        }
        lines.endLayout();
        if (painter) lines.draw(painter, {});
        return qCeil(y);
    }
};

// Descriptions may be several screens long. Only that text should scroll,
// keeping the results, media selector and Add action available on short docks.
class PreviewArea final : public QScrollArea {
public:
    explicit PreviewArea(QWidget* parent) : QScrollArea(parent) {
        setObjectName(QStringLiteral("library_preview_scroll"));
        setFrameShape(QFrame::NoFrame);
        setWidgetResizable(true);
        setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        setAutoFillBackground(false);
        viewport()->setAutoFillBackground(false);
    }
    QSize minimumSizeHint() const override { return {0, fontMetrics().height() * 2}; }
    QSize sizeHint() const override {
        const int height = widget()->layout()->heightForWidth(qMax(1, width()));
        // Reserve a stable three-line preview so a first click near the bottom
        // does not move a short row away before the second click arrives.
        return {0, qBound(fontMetrics().height() * 3 + 6, height, fontMetrics().height() * 6)};
    }
protected:
    void resizeEvent(QResizeEvent* event) override {
        QScrollArea::resizeEvent(event);
        if (event->oldSize().width() != width()) updateGeometry();
    }
};

// One delegate paints the visible cards/rows; large plugin catalogues do not
// create a QWidget tree per entry. Both layouts follow the system font.
class EntryDelegate final : public QStyledItemDelegate {
public:
    explicit EntryDelegate(QListWidget* view) : QStyledItemDelegate(view), view_(view) {}

    QSize sizeHint(const QStyleOptionViewItem& option, const QModelIndex& index) const override {
        QStyleOptionViewItem itemOption(option);
        initStyleOption(&itemOption, index);
        auto titleFont = itemOption.font;
        titleFont.setWeight(QFont::DemiBold);
        const QFontMetrics titleMetrics(titleFont);
        const QFontMetrics metrics(itemOption.font);
        const int iconSize = metrics.height() + 4;
        if (view_->viewMode() == QListView::ListMode) {
            int width = qMax(1, view_->viewport()->width() - view_->spacing() * 2 - iconSize - 30);
            if (index.data(entryFavoriteRole).toBool()) {
                const int badge = metrics.horizontalAdvance(uiText(QStringLiteral("收藏"))) + 12;
                if (width > badge * 2 + 8) width -= badge + 8;
            }
            const auto title = titleMetrics.boundingRect(QRect(0, 0, width, 100000),
                Qt::TextWordWrap | Qt::TextWrapAnywhere, index.data(entryLabelRole).toString());
            const auto description = metrics.boundingRect(QRect(0, 0,
                qMax(1, view_->viewport()->width() - view_->spacing() * 2 - iconSize - 30), 100000),
                Qt::TextWordWrap | Qt::TextWrapAnywhere, index.data(entryDescriptionRole).toString());
            return {0, qMax(iconSize, title.height() + description.height() + 6) + 16};
        }

        const int badgeWidth = index.data(entryFavoriteRole).toBool()
            ? metrics.horizontalAdvance(QStringLiteral("★")) + 8 : 0;
        const int naturalWidth = titleMetrics.horizontalAdvance(index.data(entryLabelRole).toString())
            + iconSize + 30 + badgeWidth + 4; // Leave space for fractional glyph advances.
        // IconMode must bound even unbroken plugin names to the current viewport.
        const int availableWidth = qMax(1, view_->viewport()->width() - view_->spacing() * 2);
        const int maximumWidth = qMin(availableWidth, metrics.height() * 14);
        const int width = qMin(naturalWidth, maximumWidth);
        const auto title = titleMetrics.boundingRect(QRect(0, 0, qMax(1, width - iconSize - 30 - badgeWidth), 100000),
            Qt::TextWordWrap | Qt::TextWrapAnywhere, index.data(entryLabelRole).toString());
        return {width, qMax(iconSize, title.height()) + 16};
    }

    void paint(QPainter* painter, const QStyleOptionViewItem& option,
               const QModelIndex& index) const override {
        QStyleOptionViewItem itemOption(option);
        initStyleOption(&itemOption, index);
        const bool traditional = view_->viewMode() == QListView::IconMode;
        const bool selected = option.state.testFlag(QStyle::State_Selected);
        const bool enabled = option.state.testFlag(QStyle::State_Enabled);
        const bool hovered = enabled && option.state.testFlag(QStyle::State_MouseOver);
        const bool focused = option.state.testFlag(QStyle::State_HasFocus);
        const auto group = enabled ? QPalette::Active : QPalette::Disabled;
        const auto foreground = itemOption.palette.color(group, QPalette::Text);
        const auto secondary = itemOption.palette.color(group, QPalette::PlaceholderText);
        const auto accent = itemOption.palette.color(group, QPalette::Link);

        painter->save();
        painter->setClipRect(option.rect, Qt::IntersectClip);
        painter->setRenderHint(QPainter::Antialiasing);
        const auto bounds = QRectF(option.rect).adjusted(1, 1, -1, -1);
        if (traditional || selected || hovered || focused) {
            auto fill = accent;
            fill.setAlpha((selected ? 32 : traditional ? 10 : 0) + (hovered ? 18 : 0));
            painter->setBrush(fill);
            painter->setPen(focused ? QPen(accent, 1.5) : QPen(Qt::NoPen));
            painter->drawRoundedRect(bounds, 14, 14);
        }

        auto content = option.rect.adjusted(10, 8, -10, -8);
        if (content.isEmpty()) { painter->restore(); return; }
        const QFontMetrics metrics(itemOption.font);
        const int iconSize = qMin(metrics.height() + 4, qMin(content.width(), content.height()));
        const QRect iconRect(content.left(), content.center().y() - iconSize / 2, iconSize, iconSize);
        itemOption.icon.paint(painter, QStyle::visualRect(option.direction, option.rect, iconRect), Qt::AlignCenter,
                              enabled ? QIcon::Normal : QIcon::Disabled);
        content.setLeft(content.left() + iconSize + 10);
        if (content.isEmpty()) { painter->restore(); return; }

        auto titleFont = itemOption.font;
        titleFont.setWeight(QFont::DemiBold);
        const QFontMetrics titleMetrics(titleFont);
        QRect titleRect(content.left(), content.top(),
                        content.width(), titleMetrics.height());
        if (index.data(entryFavoriteRole).toBool()) {
            const auto badge = traditional ? QStringLiteral("★")
                : uiText(QStringLiteral("收藏"));
            const int badgeWidth = metrics.horizontalAdvance(badge) + (traditional ? 0 : 12);
            if (titleRect.width() > badgeWidth * 2 + 8) {
                const QRect badgeRect(titleRect.right() - badgeWidth + 1, titleRect.top(), badgeWidth, titleRect.height());
                painter->setFont(itemOption.font);
                const auto badgeArea = QStyle::visualRect(option.direction, option.rect, badgeRect);
                if (!traditional) {
                    auto fill = accent;
                    fill.setAlpha(24);
                    painter->setPen(Qt::NoPen);
                    painter->setBrush(fill);
                    painter->drawRoundedRect(badgeArea.adjusted(0, -2, 0, 2), 10, 10);
                }
                painter->setPen(accent);
                painter->drawText(badgeArea, Qt::AlignCenter, badge);
                titleRect.setRight(badgeRect.left() - 8);
            }
        }
        titleRect.setHeight(titleMetrics.boundingRect(QRect(0, 0, qMax(1, titleRect.width()), 100000),
            Qt::TextWordWrap | Qt::TextWrapAnywhere, index.data(entryLabelRole).toString()).height());
        if (traditional) titleRect.moveTop(content.center().y() - titleRect.height() / 2);
        painter->setFont(titleFont);
        painter->setPen(selected ? accent : foreground);
        painter->drawText(QStyle::visualRect(option.direction, option.rect, titleRect),
                          Qt::AlignLeading | Qt::AlignTop | Qt::TextWordWrap | Qt::TextWrapAnywhere,
                          index.data(entryLabelRole).toString());
        if (!traditional) {
            const QRect descriptionRect(content.left(), titleRect.bottom() + 4, content.width(),
                                        content.bottom() - titleRect.bottom() - 4);
            painter->setFont(itemOption.font);
            painter->setPen(secondary);
            painter->drawText(QStyle::visualRect(option.direction, option.rect, descriptionRect),
                              Qt::AlignLeading | Qt::AlignTop | Qt::TextWordWrap | Qt::TextWrapAnywhere,
                              index.data(entryDescriptionRole).toString());
        }
        painter->restore();
    }
private:
    QListWidget* view_; // QObject parent owns both the view and this delegate.
};

class MimeListWidget final : public QListWidget {
public:
    using QListWidget::QListWidget;
    std::function<QMimeData*(const QString&)> mimeFactory;
    std::function<void(QListWidgetItem*)> keyboardActivate;
protected:
    void resizeEvent(QResizeEvent* event) override {
        // Selecting a node opens its details pane below the results. Keep the
        // clicked card in view, without pulling the list back on manual scroll.
        const auto* selected = currentItem();
        const bool keepVisible = selected && event->size().height() < event->oldSize().height()
            && QRect(QPoint(), event->oldSize()).intersects(visualItemRect(selected));
        QListWidget::resizeEvent(event);
        if (event->oldSize().width() != event->size().width()) scheduleDelayedItemsLayout();
        if (keepVisible && currentItem()) scrollToItem(currentItem());
    }
    void keyPressEvent(QKeyEvent* event) override {
        if ((event->key() == Qt::Key_Return || event->key() == Qt::Key_Enter) &&
            event->modifiers() == Qt::NoModifier) {
            if (!event->isAutoRepeat() && keyboardActivate) keyboardActivate(currentItem());
            event->accept();
            return;
        }
        QListWidget::keyPressEvent(event);
    }

    QStringList mimeTypes() const override {
        return {QString::fromLatin1(NodeLibraryPanel::nodeMimeType)};
    }

    QMimeData* mimeData(const QList<QListWidgetItem*>& items) const override {
        return mimeFactory && !items.isEmpty()
            ? mimeFactory(items.first()->data(Qt::UserRole).toString()) : nullptr;
    }

    void changeEvent(QEvent* event) override {
        QListWidget::changeEvent(event);
        if (event->type() == QEvent::FontChange || event->type() == QEvent::ApplicationFontChange ||
            event->type() == QEvent::StyleChange) scheduleDelayedItemsLayout();
    }

    void startDrag(Qt::DropActions) override {
        if (!currentItem()) return;
        auto* mime = mimeData({currentItem()});
        if (!mime) return;
        auto* drag = new QDrag(this);
        drag->setMimeData(mime);
        drag->setPixmap(currentItem()->icon().pixmap(24, 24));
        drag->exec(Qt::CopyAction, Qt::CopyAction);
    }
};
} // namespace

QString builtInNodeEnglishLabel(const QString& type) {
    static const QHash<QString, QString> labels{
        {"imageConvert", "Image Convert"}, {"audioConvert", "Audio Convert"}, {"imageCrop", "Image Crop"},
        {"imageRotate", "Image Rotate"}, {"imageScale", "Image Scale"}, {"imageSharpen", "Image Sharpen"},
        {"videoCrop", "Video Crop"}, {"videoFilter", "Video Filter"}, {"videoGeometry", "Video Transform"},
        {"videoOverlay", "Video Overlay"}, {"imageAdjust", "Image Adjust"}, {"plugin", "Plugin node"},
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

NodeLibraryPanel::NodeLibraryPanel(QWidget* parent, QString settingsScope)
    : QDockWidget(QStringLiteral("节点库"), parent), settingsScope_(std::move(settingsScope)) {
    setObjectName(QStringLiteral("node_library_dock"));
    setFeatures(QDockWidget::DockWidgetClosable | QDockWidget::DockWidgetMovable |
                QDockWidget::DockWidgetFloatable);
    setAllowedAreas(Qt::AllDockWidgetAreas);
    setMinimumWidth(260);

    auto* body = new QWidget(this);
    body->setObjectName(QStringLiteral("library_body"));
    body->setProperty("role", "surface");
    auto* layout = new QVBoxLayout(body);
    layout->setContentsMargins(12, 10, 12, 10);
    layout->setSpacing(6);

    categoryCombo_ = new QComboBox(body);
    categoryCombo_->setObjectName(QStringLiteral("library_category"));
    categoryCombo_->setProperty("ffmpegpp.i18nItems", true);
    categoryCombo_->setAccessibleName(QStringLiteral("节点分类"));
    categoryCombo_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    categoryCombo_->setMinimumContentsLength(6);
    for (const auto* key : {"video", "audio", "image", "generic", "control", "container", "plugin"}) {
        const auto category = QString::fromLatin1(key);
        categoryCombo_->addItem(categoryIcon(category), uiText(categoryLabel(category)), category);
    }
    layout->addLayout(theme::comboRow(categoryCombo_, categoryCombo_->accessibleName()));

    searchEdit_ = new QLineEdit(body);
    searchEdit_->setObjectName(QStringLiteral("library_search"));
    searchEdit_->setAccessibleName(QStringLiteral("在当前分类中搜索节点"));
    searchEdit_->setPlaceholderText(uiText(QStringLiteral("搜索节点")));
    searchEdit_->setToolTip(uiText(QStringLiteral("按中文名、英文名或类型搜索")));
    searchEdit_->setClearButtonEnabled(true);
    searchEdit_->addAction(theme::icon(theme::Icon::Search), QLineEdit::LeadingPosition);
    layout->addWidget(searchEdit_);

    auto* filterRow = new QHBoxLayout;
    availableOnlyCheck_ = new theme::WrappingCheckBox(uiText(QStringLiteral("显示可用")), body);
    availableOnlyCheck_->setObjectName(QStringLiteral("library_available_only"));
    availableOnlyCheck_->setToolTip(QStringLiteral("按源媒体与可达转换筛选目录；仍需检查连线和整图。"));
    filterRow->addWidget(availableOnlyCheck_);
    resultCount_ = new QLabel(body);
    resultCount_->setObjectName(QStringLiteral("library_result_count"));
    resultCount_->setProperty("role", "muted");
    filterRow->addStretch();
    filterRow->addWidget(resultCount_);
    layout->addLayout(filterRow);
    connect(availableOnlyCheck_, &QCheckBox::toggled, this, [this] { rebuildList(); });

    resultsStack_ = new QStackedWidget(body);
    resultsStack_->setObjectName(QStringLiteral("library_results"));
    // The hidden empty-state panel must not dictate how short the list can be.
    resultsStack_->setMinimumHeight(64);
    auto* entriesList = new MimeListWidget(resultsStack_);
    list_ = entriesList;
    list_->setObjectName(QStringLiteral("library_entries"));
    // Entries carry canonical node IDs and may contain plugin-owned names.
    // This panel renders its built-in labels explicitly on language changes.
    list_->setProperty("ffmpegpp.i18nData", true);
    setListAccessibility(list_);
    list_->setFrameShape(QFrame::NoFrame);
    list_->setMouseTracking(true);
    list_->setSelectionMode(QAbstractItemView::SingleSelection);
    list_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    list_->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    list_->setItemDelegate(new EntryDelegate(list_));
    setElementLayout(ElementLayout::Traditional);
    entriesList->mimeFactory = [this](const QString& key) { return mimeDataFor(key); };
    entriesList->keyboardActivate = [this](QListWidgetItem* item) { createCurrentEntry(item); };
    resultsStack_->addWidget(list_);

    auto* empty = new QWidget(resultsStack_);
    empty->setObjectName(QStringLiteral("panel_empty_state"));
    auto* emptyLayout = new QVBoxLayout(empty);
    emptyLayout->setContentsMargins(16, 20, 16, 20);
    emptyLayout->addStretch();
    auto* emptyTitle = new QLabel(QStringLiteral("暂无可显示的节点"), empty);
    emptyTitle->setAlignment(Qt::AlignCenter);
    emptyTitle->setWordWrap(true);
    emptyLayout->addWidget(emptyTitle);
    emptyDescription_ = new QLabel(empty);
    emptyDescription_->setObjectName(QStringLiteral("library_empty_description"));
    emptyDescription_->setProperty("role", "muted");
    emptyDescription_->setAlignment(Qt::AlignCenter);
    emptyDescription_->setWordWrap(true);
    emptyDescription_->setTextFormat(Qt::PlainText);
    emptyLayout->addWidget(emptyDescription_);
    clearSearchButton_ = new QPushButton(QStringLiteral("清除搜索"), empty);
    clearSearchButton_->setObjectName(QStringLiteral("library_clear_search"));
    emptyLayout->addWidget(clearSearchButton_, 0, Qt::AlignHCenter);
    connect(clearSearchButton_, &QPushButton::clicked, searchEdit_, &QLineEdit::clear);
    emptyLayout->addStretch();
    resultsStack_->addWidget(empty);
    layout->addWidget(resultsStack_, 1);

    auto* preview = new QWidget(body);
    preview->setObjectName(QStringLiteral("library_preview"));
    auto* previewLayout = new QVBoxLayout(preview);
    previewLayout->setContentsMargins(0, 0, 0, 0);
    previewLayout->setSpacing(6);
    details_ = new PreviewArea(preview);
    auto* detailsBody = new QWidget;
    auto* detailsLayout = new QVBoxLayout(detailsBody);
    detailsLayout->setContentsMargins(0, 0, 0, 0);
    detailsLayout->setSpacing(3);
    previewTitle_ = new PreviewLabel(detailsBody);
    previewTitle_->setObjectName(QStringLiteral("library_preview_title"));
    previewTitle_->setProperty("ffmpegpp.i18nData", true);
    auto titleFont = previewTitle_->font();
    titleFont.setWeight(QFont::DemiBold);
    previewTitle_->setFont(titleFont);
    detailsLayout->addWidget(previewTitle_);

    previewDescription_ = new PreviewLabel(detailsBody);
    previewDescription_->setObjectName(QStringLiteral("library_preview_description"));
    previewDescription_->setProperty("ffmpegpp.i18nData", true);
    previewDescription_->setProperty("role", "muted");
    detailsLayout->addWidget(previewDescription_);

    previewType_ = new QLabel(detailsBody);
    previewType_->setObjectName(QStringLiteral("library_preview_type"));
    previewType_->setProperty("ffmpegpp.i18nData", true);
    previewType_->setProperty("role", "secondary");
    previewType_->setTextFormat(Qt::PlainText);
    previewType_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    previewType_->setWordWrap(true);
    previewType_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
    detailsLayout->addWidget(previewType_);
    detailsLayout->addStretch();
    details_->setWidget(detailsBody);
    detailsBody->setAutoFillBackground(false);
    previewLayout->addWidget(details_);

    mediaTypeCombo_ = new QComboBox(preview);
    mediaTypeCombo_->setObjectName(QStringLiteral("library_media_type"));
    mediaTypeCombo_->setProperty("ffmpegpp.i18nItems", true);
    mediaTypeCombo_->setAccessibleName(QStringLiteral("通用节点媒体类型"));
    mediaTypeCombo_->addItem(QStringLiteral("选择"), QVariant());
    mediaTypeCombo_->addItem(QStringLiteral("视频"), QStringLiteral("video"));
    mediaTypeCombo_->addItem(QStringLiteral("图像"), QStringLiteral("image"));
    mediaTypeCombo_->addItem(QStringLiteral("音频"), QStringLiteral("audio"));
    mediaTypeLabel_ = new QLabel(QStringLiteral("媒体类型"), preview);
    mediaTypeLabel_->hide();
    mediaTypeCombo_->hide();
    previewLayout->addLayout(theme::comboRow(mediaTypeCombo_, mediaTypeLabel_));

    auto* actions = new QHBoxLayout;
    favoriteButton_ = new QPushButton(preview);
    favoriteButton_->setProperty("ffmpegpp.i18nData", true);
    favoriteButton_->setObjectName(QStringLiteral("library_favorite"));
    favoriteButton_->setCheckable(true);
    actions->addWidget(favoriteButton_);
    createButton_ = new QPushButton(theme::primaryIcon(theme::Icon::Plus), QStringLiteral("添加到画布"), preview);
    createButton_->setObjectName(QStringLiteral("library_create"));
    createButton_->setProperty("role", "primary");
    actions->addWidget(createButton_, 1);
    previewLayout->addLayout(actions);
    layout->addWidget(preview);
    setWidget(body);

    entries_ = makeBuiltinEntries();
    loadSettings();
    connect(categoryCombo_, qOverload<int>(&QComboBox::currentIndexChanged), this, &NodeLibraryPanel::categoryChanged);
    connect(searchEdit_, &QLineEdit::textChanged, this, &NodeLibraryPanel::searchChanged);
    connect(list_, &QListWidget::currentItemChanged, this, &NodeLibraryPanel::currentEntryChanged);
    connect(list_, &QListWidget::itemDoubleClicked, this, &NodeLibraryPanel::createCurrentEntry);
    connect(favoriteButton_, &QPushButton::clicked, this, &NodeLibraryPanel::toggleCurrentFavorite);
    connect(createButton_, &QPushButton::clicked, this, [this] {
        requestCreate(selectedKey_, sceneCenter_);
    });
    connect(searchEdit_, &QLineEdit::returnPressed, this, [this] {
        if (list_->count() == 0) return;
        if (!list_->currentItem()) list_->setCurrentRow(0);
        list_->setFocus(Qt::ShortcutFocusReason);
    });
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
        result.push_back({key, key, chineseLabel(key), builtInNodeEnglishLabel(key), descriptionFor(key), group, {}, categoryIcon(group)});
    }
    for (const auto& descriptor : model::NodeCatalog::logicGates()) {
        if (!descriptor.gateType) continue;
        const auto name = QString::fromStdString(model::logicGateName(*descriptor.gateType));
        const auto key = QStringLiteral("gate:") + name;
        result.push_back({key, key, gateLabel(*descriptor.gateType), gateEnglish(*descriptor.gateType), descriptionFor(key), "control",
                          {{QStringLiteral("gate_type"), name}}, theme::logicGateIcon(name)});
    }
    for (const auto& descriptor : model::NodeCatalog::logicBlocks()) {
        if (!descriptor.blockType || *descriptor.blockType == LogicBlockType::unknown) continue;
        const auto name = QString::fromStdString(model::logicBlockTypeName(*descriptor.blockType));
        const QString label = name == "group" ? QStringLiteral("分组") : name == "loop" ? QStringLiteral("循环") :
                              name == "selectiveLoop" ? QStringLiteral("选择性循环") : QStringLiteral("条件");
        const QString english = name == "selectiveLoop" ? QStringLiteral("Selective Loop") : name.left(1).toUpper() + name.mid(1);
        const auto key = QStringLiteral("block:") + name;
        result.push_back({key, key, label, english, descriptionFor(key), "control",
                          {{QStringLiteral("block_type"), name}}, categoryIcon("control")});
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

void NodeLibraryPanel::saveUsage() const {
    std::unique_ptr<QSettings> settings(createSettings());
    QVariantMap usage;
    for (auto it = usageCounts_.cbegin(); it != usageCounts_.cend(); ++it) usage.insert(it.key(), it.value());
    QVariantMap recent;
    for (auto it = recentSequence_.cbegin(); it != recentSequence_.cend(); ++it) recent.insert(it.key(), QVariant::fromValue<qlonglong>(it.value()));
    settings->setValue(QStringLiteral("usageCounts"), usage);
    settings->setValue(QStringLiteral("recentSequence"), recent);
    settings->setValue(QStringLiteral("nextSequence"), QVariant::fromValue<qlonglong>(nextSequence_));
    settings->sync();
}

NodeLibraryPanel::ElementLayout NodeLibraryPanel::elementLayout() const { return elementLayout_; }
void NodeLibraryPanel::setElementLayout(ElementLayout layout) {
    const bool traditional = layout == ElementLayout::Traditional;
    const auto mode = traditional ? QListView::IconMode : QListView::ListMode;
    if (elementLayout_ == layout && list_->viewMode() == mode) return;
    elementLayout_ = layout;
    const int previousScroll = list_->verticalScrollBar()->value();
    list_->setViewMode(mode);
    list_->setFlow(traditional ? QListView::LeftToRight : QListView::TopToBottom);
    list_->setWrapping(traditional);
    list_->setMovement(QListView::Static);
    // Both setViewMode and setMovement reset drag/drop flags. Static keeps the
    // catalogue positions fixed; DragOnly restores copying nodes out to canvas.
    list_->setDragDropMode(QAbstractItemView::DragOnly);
    list_->setDefaultDropAction(Qt::CopyAction);
    list_->setResizeMode(QListView::Adjust);
    list_->setGridSize({});
    list_->setUniformItemSizes(false);
    list_->setWordWrap(false);
    list_->setSpacing(3);
    // Keep the model/items, selection, generic-media choice and request identities.
    list_->doItemsLayout();
    list_->verticalScrollBar()->setValue(previousScroll);
    if (auto* current = list_->currentItem()) list_->scrollToItem(current);
    list_->viewport()->update();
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
NodeUsageStatistics NodeLibraryPanel::usageStatistics() const {
    NodeUsageStatistics result;
    result.hasData = !usageCounts_.isEmpty();
    for (const auto count : usageCounts_) {
        if (count <= 0) continue;
        ++result.nodeTypes;
        result.totalUses += count;
    }
    return result;
}

bool NodeLibraryPanel::resetUsageCounts() {
    std::unique_ptr<QSettings> settings(createSettings());
    settings->setValue(QStringLiteral("usageCounts"), QVariantMap{});
    settings->sync();
    if (settings->status() != QSettings::NoError) return false;
    usageCounts_.clear();
    refreshSharedPanels(true);
    return true;
}

void NodeLibraryPanel::refreshSharedPanels(bool countsChanged) {
    // Publish to all tabs before rebuilding or emitting signals: a slot can
    // immediately confirm another creation in a different tab.
    QList<QPointer<NodeLibraryPanel>> peers;
    for (auto* widget : QApplication::allWidgets()) {
        auto* panel = qobject_cast<NodeLibraryPanel*>(widget);
        if (!panel || panel->settingsScope_ != settingsScope_) continue;
        if (countsChanged) {
            panel->usageCounts_ = usageCounts_;
            panel->recentSequence_ = recentSequence_;
            panel->nextSequence_ = nextSequence_;
        } else {
            panel->favorites_ = favorites_;
        }
        peers.append(panel);
    }
    for (const auto& panel : peers) {
        if (!panel) continue;
        panel->rebuildList();
        if (countsChanged && panel) emit panel->usageCountsChanged();
    }
}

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
    std::unique_ptr<QSettings> settings(createSettings());
    settings->setValue(QStringLiteral("favorites"), favorites_);
    settings->sync();
    refreshSharedPanels(false);
}

void NodeLibraryPanel::setPluginEntries(QVector<NodeLibraryEntry> entries) {
    entries_.erase(std::remove_if(entries_.begin(), entries_.end(), [](const auto& entry) { return entry.category == "plugin"; }), entries_.end());
    for (auto& entry : entries) {
        if (entry.key.isEmpty() || entry.type.isEmpty() || findEntry(entry.key)) continue;
        entry.category = QStringLiteral("plugin");
        if (entry.englishLabel.isEmpty()) entry.englishLabel = entry.label;
        if (entry.description.isEmpty()) entry.description = QStringLiteral("插件节点。");
        if (entry.icon.isNull()) entry.icon = categoryIcon(entry.category);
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
    const QSignalBlocker blocker(searchEdit_);
    searchEdit_->clear();
    selectedKey_.clear();
    list_->verticalScrollBar()->setValue(0);
    rebuildList();
}
void NodeLibraryPanel::searchChanged(const QString&) { rebuildList(); }

void NodeLibraryPanel::changeEvent(QEvent* event) {
    QDockWidget::changeEvent(event);
    if (event->type() != QEvent::LanguageChange || !list_) return;
    setListAccessibility(list_);
    searchEdit_->setPlaceholderText(uiText(QStringLiteral("搜索节点")));
    searchEdit_->setToolTip(uiText(QStringLiteral("按中文名、英文名或类型搜索")));
    availableOnlyCheck_->setText(uiText(QStringLiteral("显示可用")));
    createButton_->setText(uiText(QStringLiteral("添加到画布")));
    {
        const QSignalBlocker blocker(categoryCombo_);
        for (int row = 0; row < categoryCombo_->count(); ++row)
            categoryCombo_->setItemText(row, uiText(categoryLabel(categoryCombo_->itemData(row).toString())));
    }
    {
        const QSignalBlocker blocker(mediaTypeCombo_);
        const QStringList sources{QStringLiteral("选择"), QStringLiteral("视频"), QStringLiteral("图像"), QStringLiteral("音频")};
        for (int row = 0; row < sources.size(); ++row) mediaTypeCombo_->setItemText(row, uiText(sources.at(row)));
    }
    rebuildList();
    list_->doItemsLayout();
}

void NodeLibraryPanel::rebuildList() {
    const auto query = searchEdit_->text().trimmed().toLower();
    QVector<const NodeLibraryEntry*> visible;
    for (const auto& entry : entries_) {
        if (entry.category != currentCategory_ || !allowedInContext(entry)) continue;
        if (query.isEmpty()) { visible.push_back(&entry); continue; }
        const auto searchable = (entryText(entry).label + QLatin1Char(' ') + entry.label + QLatin1Char(' ') + entry.englishLabel + QLatin1Char(' ') + entry.type).toLower();
        if (searchable.contains(query)) visible.push_back(&entry);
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
    const int previousScroll = list_->verticalScrollBar()->value();
    bool selectionRestored = false;
    list_->setUpdatesEnabled(false);
    {
        const QSignalBlocker blocker(list_);
        list_->clear();
        for (const auto* entry : visible) {
            auto* item = new QListWidgetItem(entry->icon, QString(), list_);
            item->setData(Qt::UserRole, entry->key);
            item->setData(entryFavoriteRole, favorites_.contains(entry->key));
            setEntryText(item, *entry);
            if (entry->key == previousKey) { list_->setCurrentItem(item); selectionRestored = true; }
        }
    }
    list_->verticalScrollBar()->setValue(previousScroll);
    list_->setUpdatesEnabled(true);
    resultCount_->setText(uiText(QStringLiteral("%1 个节点")).arg(visible.size()));
    resultsStack_->setCurrentIndex(visible.isEmpty() ? 1 : 0);
    clearSearchButton_->setVisible(!query.isEmpty());
    if (currentCategory_ == "container" && !containerContext_)
        emptyDescription_->setText(uiText(QStringLiteral("合并媒体与图片合成视频仅在容器工作流中可用。")));
    else if (!query.isEmpty())
        emptyDescription_->setText(uiText(QStringLiteral("当前分类中没有匹配项。试试其他名称，或清除搜索。")));
    else if (currentCategory_ == "plugin")
        emptyDescription_->setText(uiText(QStringLiteral("当前没有已启用的插件节点。可在插件管理中启用插件。")));
    else
        emptyDescription_->setText(uiText(QStringLiteral("当前分类没有可用节点。试试其他分类，或调整可用筛选。")));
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
    const bool generic = selected && isGeneric(*entry);
    const auto text = selected ? entryText(*entry) : EntryText{uiText(QStringLiteral("选择节点查看预览")),
        uiText(QStringLiteral("单击预览，双击或拖动到画布添加。"))};
    previewTitle_->setText(text.label);
    previewDescription_->setText(text.description);
    previewDescription_->setVisible(!text.description.isEmpty());
    const bool pluginLanguage = qApp && qApp->property("ffmpegpp.applicationLanguage").toString().startsWith(QLatin1String("plugin:"));
    previewType_->setText(selected ? entry->type : QString());
    previewType_->setToolTip(previewType_->text());
    previewType_->setVisible(selected);
    previewTitle_->setToolTip(selected && !pluginLanguage && entry->englishLabel != text.label
        ? entry->englishLabel : QString());
    const bool hasResults = list_->count() > 0;
    details_->setVisible(hasResults);
    if (changed) details_->verticalScrollBar()->setValue(0);
    details_->updateGeometry();
    favoriteButton_->setEnabled(selected);
    favoriteButton_->setChecked(selected && favorites_.contains(key));
    favoriteButton_->setText(favoriteButton_->isChecked() ? QStringLiteral("★") : QStringLiteral("☆"));
    favoriteButton_->setVisible(hasResults);
    createButton_->setVisible(hasResults);
    favoriteButton_->setAccessibleName(uiText(selected && favorites_.contains(key) ? QStringLiteral("取消收藏当前节点") : QStringLiteral("收藏当前节点")));
    favoriteButton_->setToolTip(favoriteButton_->accessibleName());
    mediaTypeLabel_->setVisible(generic);
    mediaTypeCombo_->setVisible(generic);
    if (generic) {
        const QSignalBlocker blocker(mediaTypeCombo_);
        if (changed) mediaTypeCombo_->setCurrentIndex(0);
        auto* items = qobject_cast<QStandardItemModel*>(mediaTypeCombo_->model());
        const std::array<MediaType, 3> kinds{MediaType::video, MediaType::image, MediaType::audio};
        for (int i = 0; i < static_cast<int>(kinds.size()); ++i) {
            const int index = i + 1;
            if (items) items->item(index)->setEnabled(supportsMedia(*entry, kinds[static_cast<std::size_t>(i)]));
        }
    }
    bool ready = selected && allowedInContext(*entry);
    if (generic) {
        const auto media = model::mediaTypeFromName(mediaTypeCombo_->currentData().toString().toStdString());
        ready = ready && media && supportsMedia(*entry, *media);
    }
    createButton_->setEnabled(ready);
    const auto hint = generic && !ready ? uiText(QStringLiteral("先选择此节点支持的媒体类型。")) : QString();
    mediaTypeCombo_->setToolTip(hint);
    createButton_->setToolTip(ready ? uiText(QStringLiteral("添加到当前画布中心")) : selected ? hint : text.label);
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
    saveUsage();
    refreshSharedPanels(true);
}

quint64 NodeLibraryPanel::activeCreationRequestId() const { return activeCreationRequestId_; }

bool NodeLibraryPanel::confirmCreation(quint64 requestId, bool success) {
    const auto it = pendingCreations_.find(requestId);
    if (it == pendingCreations_.end()) return false;
    const auto key = it.value();
    pendingCreations_.erase(it);
    if (success) recordUse(key);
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
