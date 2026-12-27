#include "home_page.h"
#include "general_settings.h"
#include "icons.h"
#include "workbench_pages.h"

#include <QApplication>
#include <QDir>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QLabel>
#include <QPainter>
#include <QPainterPath>
#include <QPushButton>
#include <QResizeEvent>
#include <QTextDocument>
#include <QVBoxLayout>
#include <utility>

namespace ffmpegpp::app {
namespace {
QColor tint(QColor color, int alpha) {
    color.setAlpha(alpha);
    return color;
}

// Draw in logical coordinates. Curves and lettering stay sharp when the
// window moves between displays, including fractional device pixel ratios.
class Destination final : public QPushButton {
public:
    Destination(bool tasks, QWidget* parent) : QPushButton(parent), tasks_(tasks) {
        setObjectName(tasks ? "home_tasks" : "home_configurations");
        setLocalizedText(this, tasks ? QStringLiteral("任务") : QStringLiteral("配置"));
        setLocalizedText(this, subtitle(), {}, "accessibleDescription");
        setCursor(Qt::PointingHandCursor);
        setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Expanding);
        setMinimumHeight(124);
        setMaximumHeight(172);
    }
    QSize sizeHint() const override { return {360, 158}; }
    QSize minimumSizeHint() const override { return {285, 124}; }
private:
    QString subtitle() const {
        return tasks_ ? QStringLiteral("导入媒体与管理队列") : QStringLiteral("管理节点图与模板");
    }
    void paintEvent(QPaintEvent*) override {
        QPainter p(this);
        p.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing);
        const auto pal = palette();
        const bool light = pal.base().color().lightness() > 128;
        const QColor accent = tasks_ ? pal.link().color() : QColor(light ? "#08786c" : "#5ad2ba");
        const auto bounds = QRectF(rect()).adjusted(1.5, 1.5, -1.5, -1.5);
        const bool hot = underMouse() || hasFocus();
        const auto base = pal.base().color();
        QPainterPath clip;
        clip.addRoundedRect(bounds, 16, 16);
        p.fillPath(clip, base);
        QLinearGradient wash(bounds.topLeft(), bounds.bottomRight());
        wash.setColorAt(0, tint(accent, isDown() ? 36 : hot ? 18 : 3));
        wash.setColorAt(1, tint(accent, isDown() ? 74 : hot ? 50 : 26));
        p.fillPath(clip, wash);
        p.save();
        p.setClipPath(clip);
        const bool compact = width() < 355;
        const int inset = compact ? 20 : 28;
        const int center = height() / 2;
        auto heading = font();
        heading.setWeight(QFont::DemiBold);
        heading.setPointSizeF(compact ? 16 : 18);
        p.setFont(heading);
        p.setPen(pal.windowText().color());
        p.drawText(QRect(inset, center - 36, width() - 2*inset, 39), Qt::AlignVCenter, text());
        p.setFont(font());
        p.setPen(QApplication::palette().color(QPalette::PlaceholderText));
        const auto description = localize(subtitle());
        const bool wrap = p.fontMetrics().horizontalAdvance(description) > width() - inset - 108;
        p.drawText(QRect(inset, center + 6, width() - inset - (wrap ? 90 : 108), center - 8),
                   Qt::AlignLeft | Qt::AlignTop | Qt::TextWordWrap, description);
        const qreal factor = qMin((height() - 20) / 124., compact || wrap ? .62 : .94);
        p.translate(width() - (compact || wrap ? 46 : 76), center);
        p.scale(factor, factor);
        p.setPen(Qt::NoPen);
        p.setBrush(tint(accent, 34));
        for (int i = -5; i <= 6; ++i) for (int j = -5; j <= 5; ++j)
            p.drawEllipse(QPointF(i*12, j*12), 1, 1);
        if (tasks_) {
            constexpr int peaks[] = {5,12,9,17,27,20,35,43,30,16,12,24,28,18,9,14,6};
            for (int i = 0; i < 17; ++i) {
                const qreal x = (i-8)*6;
                p.setPen(QPen(tint(accent, 235 - qAbs(i-7)*13), 3.5, Qt::SolidLine, Qt::RoundCap));
                p.drawLine(QPointF(x,-peaks[i]), QPointF(x,peaks[i]));
            }
        } else {
            for (int y : {-26,26}) {
                QPainterPath wire(QPointF(-19,y));
                wire.cubicTo(8,y,-9,0,18,0);
                p.setPen(QPen(tint(accent, 190), 2.4));
                p.setBrush(Qt::NoBrush);
                p.drawPath(wire);
                p.setBrush(base);
                p.drawRoundedRect(QRectF(-48,y-11,29,22),5,5);
                p.drawLine(QPointF(-40,y), QPointF(-27,y));
            }
            p.setBrush(accent);
            p.drawRoundedRect(QRectF(18,-14,32,28),6,6);
            p.setPen(QPen(base,2.5,Qt::SolidLine,Qt::RoundCap,Qt::RoundJoin));
            p.drawPolyline(QPolygonF{{28,0},{32,4},{40,-4}});
        }
        p.restore();
        p.setPen(QPen(hot ? accent : tint(accent, light ? 64 : 76), hasFocus() ? 2 : 1));
        p.setBrush(Qt::NoBrush);
        p.drawPath(clip);
    }
    bool tasks_;
};

class RecentFile final : public QAbstractButton {
public:
    RecentFile(const QString& path, QWidget* parent) : QAbstractButton(parent), info_(path) {
        setObjectName("home_recent_file");
        setProperty(general_settings::translationDataProperty, true);
        setText(info_.fileName());
        setAccessibleName(info_.fileName());
        setToolTip(Qt::convertFromPlainText(QDir::toNativeSeparators(path)));
        setCursor(Qt::PointingHandCursor);
        setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
        setFocusPolicy(Qt::StrongFocus);
        setAttribute(Qt::WA_Hover);
        setFixedHeight(56);
    }
private:
    void paintEvent(QPaintEvent*) override {
        QPainter p(this);
        p.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing);
        const auto pal = palette();
        const auto muted = QApplication::palette().color(QPalette::PlaceholderText);
        if (underMouse() || hasFocus()) {
            p.setPen(hasFocus() ? QPen(pal.link(), 1.5) : QPen(Qt::NoPen));
            p.setBrush(isDown() ? pal.button() : pal.base());
            p.drawRoundedRect(QRectF(rect()).adjusted(1,1,-1,-1), 9, 9);
        }
        theme::icon(theme::Icon::Node).paint(&p, QRect(10,17,22,22));
        theme::icon(theme::Icon::ChevronRight).paint(&p, QRect(width()-26,20,16,16));
        p.setPen(pal.windowText().color());
        const int widthAvailable = width()-80;
        p.drawText(QRect(44,5,widthAvailable,24), Qt::AlignVCenter,
                   fontMetrics().elidedText(text(), Qt::ElideMiddle, widthAvailable));
        auto small = font();
        small.setPointSizeF(qMax(9., small.pointSizeF()-1.5));
        p.setFont(small);
        p.setPen(muted);
        const auto path = QDir::toNativeSeparators(info_.absolutePath());
        p.drawText(QRect(44,28,widthAvailable,21), Qt::AlignVCenter,
                   p.fontMetrics().elidedText(path, Qt::ElideLeft, widthAvailable));
    }
    QFileInfo info_;
};
}

HomePage::HomePage(QWidget* parent, std::function<void(int)> navigate,
                   std::function<void(const QString&)> openFile)
    : QWidget(parent), openFile_(std::move(openFile)) {
    setObjectName("home_page");
    setFocusPolicy(Qt::ClickFocus);
    auto* outer = new QHBoxLayout(this);
    outer->setContentsMargins(34, 16, 34, 36);
    body_ = new QWidget(this);
    body_->setMaximumSize(980, 442);
    outer->addWidget(body_);
    auto* columns = new QHBoxLayout(body_);
    columns->setContentsMargins(0,0,0,0);
    columns->setSpacing(48);
    auto* left = new QVBoxLayout;
    left->setSpacing(0);
    left->addStretch(1);
    auto* brand = new QHBoxLayout;
    brand->setSpacing(16);
    auto* mark = new QLabel(body_);
    mark->setObjectName("home_mark");
    mark->setFixedSize(58,58);
    mark->setPixmap(theme::appIcon().pixmap(QSize(58,58), devicePixelRatioF()));
    brand->addWidget(mark);
    auto* title = new QLabel(QStringLiteral("FFmpeg++"), body_);
    title->setObjectName("home_brand");
    auto font = title->font();
    font.setPointSizeF(30);
    font.setWeight(QFont::DemiBold);
    title->setFont(font);
    brand->addWidget(title, 1);
    left->addLayout(brand);
    left->addSpacing(12);
    auto* subtitle = new QLabel(QStringLiteral("音视频处理与节点编辑"), body_);
    subtitle->setProperty("role", "muted");
    left->addWidget(subtitle);
    left->addSpacing(32);
    auto* header = new QHBoxLayout;
    auto* recentLabel = new QLabel(QStringLiteral("最近文件"), body_);
    recentLabel->setProperty("role", "heading");
    header->addWidget(recentLabel, 1);
    auto* browse = new QPushButton(theme::icon(theme::Icon::Open), QStringLiteral("打开…"), body_);
    browse->setObjectName("home_open");
    browse->setCursor(Qt::PointingHandCursor);
    connect(browse, &QPushButton::clicked, this, [this] { openFile_({}); });
    header->addWidget(browse);
    left->addLayout(header);
    left->addSpacing(8);
    recent_ = new QVBoxLayout;
    recent_->setSpacing(2);
    left->addLayout(recent_);
    left->addStretch(1);
    columns->addLayout(left, 11);
    auto* right = new QVBoxLayout;
    right->setSpacing(16);
    right->addStretch(1);
    for (const int route : {0,2}) {
        auto* button = new Destination(route == 0, body_);
        connect(button, &QPushButton::clicked, this, [navigate,route] { navigate(route); });
        right->addWidget(button, 12);
    }
    right->addStretch(1);
    columns->addLayout(right, 10);
    refreshRecent();
}

void HomePage::resizeEvent(QResizeEvent* event) {
    QWidget::resizeEvent(event);
    body_->layout()->setSpacing(qBound(32, width()/10 - 44, 94));
    if (visibleCount_ != (height() < 530 ? 3 : 4)) refreshRecent();
}

void HomePage::refreshRecent() {
    visibleCount_ = height() < 530 ? 3 : 4;
    while (auto* item = recent_->takeAt(0)) {
        item->widget()->hide();
        item->widget()->deleteLater();
        delete item;
    }
    const auto paths = recentGraphPaths();
    for (const auto& path : paths.mid(0, visibleCount_)) {
        auto* file = new RecentFile(path, body_);
        connect(file, &QAbstractButton::clicked, this, [this,path] { openFile_(path); });
        recent_->addWidget(file);
    }
    if (paths.isEmpty()) {
        auto* empty = new QLabel(localize(QStringLiteral("打开或保存节点项目后，最近文件会显示在这里。")), body_);
        empty->setObjectName("home_no_recent");
        empty->setProperty("role", "muted");
        empty->setWordWrap(true);
        empty->setMinimumHeight(56);
        recent_->addWidget(empty);
    }
}
} // namespace ffmpegpp::app
