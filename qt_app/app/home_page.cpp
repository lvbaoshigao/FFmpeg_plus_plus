#include "home_page.h"
#include "general_settings.h"
#include "icons.h"
#include "motion.h"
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
#include <QRandomGenerator>
#include <QTextDocument>
#include <QStaticText>
#include <QVBoxLayout>
#include <cmath>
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
        setLocalizedText(this, subtitle(), {}, "toolTip");
        setCursor(Qt::PointingHandCursor);
        QSizePolicy policy(QSizePolicy::Expanding, QSizePolicy::Expanding);
        policy.setHeightForWidth(true);
        setSizePolicy(policy);
        setMinimumHeight(124);
        setMaximumHeight(172);
        connect(this, &QAbstractButton::pressed, this, [this] { press_.play(press_.valueOr(0.), 1., 90); });
        connect(this, &QAbstractButton::released, this, [this] { press_.play(press_.valueOr(1.), 0., 170); });
    }
    QSize sizeHint() const override { return {360, 158}; }
    QSize minimumSizeHint() const override { return {285, 124}; }
    int heightForWidth(int width) const override {
        prepareText(width, maximumHeight());
        return qBound(minimumHeight(), qCeil(textHeight_) + 28, maximumHeight());
    }
private:
    void enterEvent(QEnterEvent* event) override {
        QPushButton::enterEvent(event);
        hover_.play(hover_.valueOr(0.), 1., 280);
    }
    void leaveEvent(QEvent* event) override {
        QPushButton::leaveEvent(event);
        hover_.play(hover_.valueOr(1.), 0., 190);
    }
    QString subtitle() const {
        return tasks_ ? QStringLiteral("导入媒体与管理队列") : QStringLiteral("管理节点图与模板");
    }
    // Hover moves the text by four pixels. Reserve this space up front so
    // line breaks stay fixed and text shaping is reused for the entire motion.
    void prepareText(int width, int height) const {
        if (textArea_ == QSize(width, height) && bodyFont_ == font() &&
            title_.text() == text() && description_.text() == accessibleDescription()) return;
        textArea_ = {width, height};
        bodyFont_ = font();
        headingFont_ = bodyFont_;
        headingFont_.setWeight(QFont::DemiBold);
        headingFont_.setPointSizeF(width < 355 ? 16 : 18);
        inset_ = width < 355 ? 20 : 28;
        const int available = width - inset_ - 4;
        smallArt_ = width < 355 || fontMetrics().horizontalAdvance(accessibleDescription()) > available - 136;
        const auto prepare = [&](QStaticText& caption, const QString& value, const QFont& font, int space) {
            QTextOption option;
            option.setWrapMode(QTextOption::WrapAtWordBoundaryOrAnywhere);
            caption.setTextFormat(Qt::PlainText);
            caption.setText(value);
            caption.setTextOption(option);
            caption.setTextWidth(qMax(1, space));
            caption.prepare(QTransform(), font);
        };
        const auto measure = [&](int space) {
            prepare(title_, text(), headingFont_, space);
            prepare(description_, accessibleDescription(), bodyFont_, space);
            textHeight_ = title_.size().height() + 6 + description_.size().height();
        };
        measure(available - (smallArt_ ? 90 : 136));
        // The illustration is decorative. Reclaim its column for large type.
        hideArt_ = textHeight_ + 20 > height;
        if (hideArt_) measure(available - inset_);
    }
    void paintEvent(QPaintEvent*) override {
        QPainter p(this);
        p.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing);
        const auto pal = palette();
        const QColor accent = tasks_ ? pal.link().color() : pal.linkVisited().color();
        const auto hover = hover_.valueOr(underMouse() ? 1. : 0.);
        const auto press = press_.valueOr(isDown() ? 1. : 0.);
        const qreal inset = 1.5 + 3. * press;
        const auto bounds = QRectF(rect()).adjusted(inset, inset, -inset, -inset);
        const auto intensity = hasFocus() ? 1. : hover;
        const auto radius = 24. + 5. * hover - 8. * press;
        const auto base = pal.base().color();
        QPainterPath clip;
        clip.addRoundedRect(bounds, radius, radius);
        p.fillPath(clip, base);
        QLinearGradient wash(bounds.topLeft(), bounds.bottomRight());
        wash.setColorAt(0, tint(accent, qRound(16 + 16 * intensity + 16 * press)));
        wash.setColorAt(1, tint(accent, qRound(30 + 16 * intensity + 20 * press)));
        p.fillPath(clip, wash);
        p.save();
        p.setClipPath(clip);
        prepareText(width(), height());
        const int textInset = inset_ + qRound(4 * hover);
        const int center = height() / 2;
        const int top = qRound((height() - textHeight_) / 2);
        p.setFont(headingFont_);
        p.setPen(pal.windowText().color());
        p.drawStaticText(QPointF(textInset, top), title_);
        p.setFont(bodyFont_);
        p.setPen(QApplication::palette().color(QPalette::PlaceholderText));
        p.drawStaticText(QPointF(textInset, top + title_.size().height() + 6), description_);
        if (!hideArt_) drawIllustration(p, accent, base, center, hover, press);
        p.restore();
        if (!hasFocus()) return;
        p.setPen(QPen(accent, 2));
        p.setBrush(Qt::NoBrush);
        p.drawPath(clip);
    }
    void drawIllustration(QPainter& p, const QColor& accent, const QColor& base, int center, qreal hover, qreal press) const {
        const qreal factor = qMin((height() - 20) / 124., smallArt_ ? .62 : .94) * (1. + .08 * hover - .1 * press);
        p.translate(width() - (smallArt_ ? 46 : 76), center);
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
                const auto amplitude = peaks[i] * (1. + .28 * hover * std::sin(i * .85 - hover * 7.));
                p.drawLine(QPointF(x,-amplitude), QPointF(x,amplitude));
            }
        } else {
            for (int y : {-26,26}) {
                QPainterPath wire(QPointF(-19,y));
                wire.cubicTo(8,y,-9,0,18,0);
                p.setPen(QPen(tint(accent, 190), 2.4));
                p.setBrush(Qt::NoBrush);
                p.drawPath(wire);
                if (hover > 0. && hover < 1.) {
                    p.setBrush(accent);
                    p.drawEllipse(wire.pointAtPercent(hover), 2.3, 2.3);
                }
                p.setBrush(base);
                p.drawRoundedRect(QRectF(-48,y-11,29,22),5,5);
                p.drawLine(QPointF(-40,y), QPointF(-27,y));
            }
            p.setBrush(accent);
            p.drawRoundedRect(QRectF(18,-14,32,28),6,6);
            p.setPen(QPen(base,2.5,Qt::SolidLine,Qt::RoundCap,Qt::RoundJoin));
            p.drawPolyline(QPolygonF{{28,0},{32,4},{40,-4}});
        }
    }
    mutable QStaticText title_, description_;
    mutable QFont headingFont_, bodyFont_;
    mutable QSize textArea_;
    mutable qreal textHeight_ = 0;
    mutable int inset_ = 0;
    mutable bool smallArt_ = false, hideArt_ = false;
    bool tasks_;
    theme::Motion hover_{this, "card_hover"};
    theme::Motion press_{this, "card_press"};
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
        setFixedHeight(rowHeight());
    }
private:
    QFont pathFont() const {
        auto small = font();
        small.setPointSizeF(qMax(9., small.pointSizeF() - 1.5));
        return small;
    }
    int rowHeight() const { return qMax(56, fontMetrics().height() + QFontMetrics(pathFont()).height() + 14); }
    void changeEvent(QEvent* event) override {
        QAbstractButton::changeEvent(event);
        if (event->type() == QEvent::FontChange) setFixedHeight(rowHeight());
    }
    void paintEvent(QPaintEvent*) override {
        QPainter p(this);
        p.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing);
        const auto pal = palette();
        const auto muted = QApplication::palette().color(QPalette::PlaceholderText);
        if (underMouse() || hasFocus() || isDown()) {
            p.setPen(hasFocus() ? QPen(pal.link(), 1.5) : QPen(Qt::NoPen));
            auto fill = pal.link().color();
            fill.setAlpha(isDown() ? 39 : 21);
            p.setBrush(fill);
            p.drawRoundedRect(QRectF(rect()).adjusted(1,1,-1,-1), 16, 16);
        }
        theme::icon(theme::Icon::Node).paint(&p, QRect(10, (height() - 22) / 2, 22, 22));
        theme::icon(theme::Icon::ChevronRight).paint(&p, QRect(width() - 26, (height() - 16) / 2, 16, 16));
        p.setPen(pal.windowText().color());
        const int widthAvailable = width()-80;
        const int titleHeight = fontMetrics().height() + 2;
        p.drawText(QRect(44, 5, widthAvailable, titleHeight), Qt::AlignVCenter,
                   fontMetrics().elidedText(text(), Qt::ElideMiddle, widthAvailable));
        p.setFont(pathFont());
        p.setPen(muted);
        const auto path = QDir::toNativeSeparators(info_.absolutePath());
        p.drawText(QRect(44, titleHeight + 9, widthAvailable, p.fontMetrics().height() + 2), Qt::AlignVCenter,
                   p.fontMetrics().elidedText(path, Qt::ElideLeft, widthAvailable));
    }
    QFileInfo info_;
};
}

QString homeGreeting(QTime localTime, int variation) {
    if (variation == 3) return QStringLiteral("做些什么？");
    if (variation == 4) return QStringLiteral("开始新的创作？");
    const int hour = localTime.hour();
    return hour >= 5 && hour < 11 ? QStringLiteral("早上好") :
        hour >= 11 && hour < 17 ? QStringLiteral("中午好") : QStringLiteral("晚上好");
}

HomePage::HomePage(QWidget* parent, std::function<void(int)> navigate,
                   std::function<void(const QString&)> openFile)
    : QWidget(parent), openFile_(std::move(openFile)) {
    setObjectName("home_page");
    setFocusPolicy(Qt::ClickFocus);
    auto* outer = new QHBoxLayout(this);
    outer->setContentsMargins(34, 16, 34, 36);
    body_ = new QWidget(this);
    body_->setMaximumWidth(980);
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
    greetingVariation_ = QRandomGenerator::global()->bounded(5);
    auto* title = new QLabel(body_);
    greeting_ = title;
    setLocalizedText(title, homeGreeting(QTime::currentTime(), greetingVariation_));
    title->setWordWrap(true);
    auto titlePolicy = title->sizePolicy();
    titlePolicy.setHorizontalPolicy(QSizePolicy::Ignored);
    titlePolicy.setHeightForWidth(true);
    title->setSizePolicy(titlePolicy);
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
    subtitle->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    subtitle->setWordWrap(true);
    left->addWidget(subtitle);
    left->addSpacing(32);
    auto* header = new QHBoxLayout;
    auto* recentLabel = new QLabel(QStringLiteral("最近文件"), body_);
    recentLabel->setProperty("role", "heading");
    header->addWidget(recentLabel, 1);
    auto* browse = new QPushButton(theme::icon(theme::Icon::Open), QStringLiteral("打开"), body_);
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
    auto* plugins = new QPushButton(theme::icon(theme::Icon::Plugin), localize("插件"), body_);
    plugins->setObjectName("home_plugins");
    plugins->setVisible(pluginsEnabled());
    plugins->setToolTip(localize("管理插件、主题和语言包") + QStringLiteral("   /plugin"));
    plugins->setCursor(Qt::PointingHandCursor);
    connect(plugins, &QPushButton::clicked, this, [navigate] { navigate(5); });
    right->addWidget(plugins);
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
    setLocalizedText(greeting_, homeGreeting(QTime::currentTime(), greetingVariation_));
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
