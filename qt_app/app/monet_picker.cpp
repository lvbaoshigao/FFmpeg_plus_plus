#include "monet_picker.h"
#include "general_settings.h"
#include <QDialogButtonBox>
#include <QHBoxLayout>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QPushButton>
#include <QRegularExpressionValidator>
#include <QSignalBlocker>
#include <QVBoxLayout>
#include <functional>

namespace ffmpegpp::app {
namespace {
class ColorField final : public QWidget {
public:
    ColorField(int& h, int& s, int& v, bool spectrum, QWidget* parent)
        : QWidget(parent), hue(h), saturation(s), value(v), rainbow(spectrum) {
        setCursor(Qt::CrossCursor);
        setFocusPolicy(Qt::StrongFocus);
        setFixedHeight(spectrum ? 38 : 192);
    }
    std::function<void()> changed;
private:
    int &hue, &saturation, &value;
    bool rainbow;
    QRectF bounds() const { return QRectF(rect()).adjusted(11, 11, -11, -11); }
    void paintEvent(QPaintEvent*) override {
        QPainter p(this);
        p.setRenderHint(QPainter::Antialiasing);
        const auto box = bounds();
        QPainterPath path;
        path.addRoundedRect(box, rainbow ? 8 : 18, rainbow ? 8 : 18);
        QLinearGradient gradient(box.topLeft(),box.topRight());
        if (rainbow) {
            for (int i = 0; i <= 6; ++i) gradient.setColorAt(i/6., QColor::fromHsv(i*60%360,255,255));
        } else {
            gradient.setColorAt(0, Qt::white);
            gradient.setColorAt(1, QColor::fromHsv(hue,255,255));
        }
        p.fillPath(path, gradient);
        if (!rainbow) {
            QLinearGradient dark(box.topLeft(),box.bottomLeft());
            dark.setColorAt(0, QColor(0,0,0,0)); dark.setColorAt(1, Qt::black);
            p.fillPath(path, dark);
        }
        if (hasFocus()) { p.setPen(QPen(palette().link().color(),1.5)); p.drawPath(path); }
        const QPointF point(box.left()+box.width()*(rainbow ? hue/359. : saturation/255.),
                            rainbow ? box.center().y() : box.bottom()-box.height()*value/255.);
        p.setPen(QPen(QColor(0,0,0,120), 5)); p.drawEllipse(point, 8., 8.);
        p.setBrush(QColor::fromHsv(hue,rainbow ? 255 : saturation,rainbow ? 255 : value));
        p.setPen(QPen(Qt::white, 2.5)); p.drawEllipse(point, 8., 8.);
    }
    void choose(QPointF pos) {
        const auto box = bounds();
        const auto x = qBound(0., (pos.x()-box.left())/box.width(), 1.);
        if (rainbow) hue = qRound(359*x);
        else {
            saturation = qRound(255*x);
            value = qBound(0, qRound(255*(box.bottom()-pos.y())/box.height()), 255);
        }
        changed();
    }
    void mousePressEvent(QMouseEvent* e) override { if (e->button() == Qt::LeftButton) choose(e->position()); }
    void mouseMoveEvent(QMouseEvent* e) override { if (e->buttons() & Qt::LeftButton) choose(e->position()); }
    void keyPressEvent(QKeyEvent* e) override {
        const int step = e->modifiers().testFlag(Qt::ShiftModifier) ? 10 : 1;
        const int dx = (e->key() == Qt::Key_Right) - (e->key() == Qt::Key_Left);
        const int dy = (e->key() == Qt::Key_Up) - (e->key() == Qt::Key_Down);
        if (!dx && !dy) return QWidget::keyPressEvent(e);
        if (rainbow) hue = (hue+step*(dx+dy)+360)%360;
        else { saturation = qBound(0,saturation+step*dx,255); value = qBound(0,value+step*dy,255); }
        changed();
    }
};
class ColorChip final : public QPushButton {
public:
    ColorChip(QColor color, QWidget* parent) : QPushButton(parent) {
        setAutoDefault(false);
        setCursor(Qt::PointingHandCursor);
        setColor(color);
    }
    void setColor(QColor color) {
        color_ = color;
        setAccessibleName(color.name().toUpper());
        update();
    }
private:
    QColor color_;
    void paintEvent(QPaintEvent*) override {
        QPainter p(this);
        p.setRenderHint(QPainter::Antialiasing);
        const QRectF box = QRectF(rect()).adjusted(2, 2, -2, -2);
        p.setPen(QPen(QColor(128,128,128,65), 1));
        p.setBrush(color_);
        p.drawRoundedRect(box, box.height()/2, box.height()/2);
        if (hasFocus() || underMouse()) {
            p.setBrush(Qt::NoBrush);
            p.setPen(QPen(palette().text().color(), 1.5));
            p.drawRoundedRect(box.adjusted(-1,-1,1,1), height()/2., height()/2.);
        }
    }
};
}
MonetPicker::MonetPicker(QColor color, QWidget* parent) : QDialog(parent) {
    setObjectName("monet_picker");
    setLocalizedText(this, QStringLiteral("选择颜色"), {}, "windowTitle");
    auto* layout = new QVBoxLayout(this);
    layout->setContentsMargins(22,18,22,18); layout->setSpacing(10);
    auto* title = new QLabel(this);
    setLocalizedText(title, QStringLiteral("选择颜色"));
    title->setObjectName("panel_heading");
    layout->addWidget(title);
    const auto field = [&](bool hue) {
        auto* widget = new ColorField(hue_,saturation_,value_,hue,this);
        widget->setObjectName(hue ? "picker_hue" : "picker_sv");
        setLocalizedText(widget, hue ? QStringLiteral("色相") : QStringLiteral("饱和度与明度"), {}, "accessibleName");
        widget->changed = [this] { color_ = QColor::fromHsv(hue_,saturation_,value_).toRgb(); sync(); };
        layout->addWidget(widget);
        return widget;
    };
    field_ = field(false); spectrum_ = field(true);
    auto* choices = new QHBoxLayout;
    choices->setContentsMargins(10,0,10,0);
    for (auto code : {"#1466d6", "#714ec6", "#b94789", "#d94a4a", "#c67e1d", "#4b873f", "#008675", "#367884", "#616479"}) {
        auto* button = new ColorChip(QColor(code), this);
        button->setFixedSize(32,32);
        connect(button,&QPushButton::clicked,this,[this,code]{setCurrentColor(QColor(code));});
        if (choices->count()) choices->addStretch();
        choices->addWidget(button);
    }
    layout->addLayout(choices);
    auto* row = new QHBoxLayout;
    row->setContentsMargins(10,8,10,0);
    auto* old = new ColorChip(color, this);
    old->setFixedSize(46,32);
    setLocalizedText(old, QStringLiteral("恢复原色"), {}, "toolTip");
    setLocalizedText(old, QStringLiteral("恢复原色"), {}, "accessibleName");
    connect(old, &QPushButton::clicked, this, [this,color]{ setCurrentColor(color); });
    row->addWidget(old);
    row->addWidget(new QLabel(QStringLiteral("→"), this));
    swatch_ = new ColorChip(color, this);
    swatch_->setFixedSize(46,32); swatch_->setFocusPolicy(Qt::NoFocus); swatch_->setAttribute(Qt::WA_TransparentForMouseEvents);
    row->addWidget(swatch_); row->addStretch();
    row->addWidget(new QLabel("HEX",this));
    hex_ = new QLineEdit(this); hex_->setObjectName("picker_hex"); hex_->setAccessibleName("HEX");
    hex_->setFixedWidth(134); hex_->setAlignment(Qt::AlignCenter);
    hex_->setValidator(new QRegularExpressionValidator(QRegularExpression("#?[a-fA-F0-9]{6}"),hex_));
    row->addWidget(hex_);
    layout->addLayout(row);
    auto* buttons = new QDialogButtonBox(this);
    apply_ = buttons->addButton(QString{}, QDialogButtonBox::AcceptRole);
    setLocalizedText(apply_, QStringLiteral("应用"));
    apply_->setDefault(true); apply_->setProperty("role","primary");
    setLocalizedText(buttons->addButton(QString{}, QDialogButtonBox::RejectRole), QStringLiteral("取消"));
    layout->addWidget(buttons);
    connect(buttons,&QDialogButtonBox::accepted,this,&QDialog::accept);
    connect(buttons,&QDialogButtonBox::rejected,this,&QDialog::reject);
    connect(hex_,&QLineEdit::textEdited,this,[this](QString value) {
        apply_->setEnabled(hex_->hasAcceptableInput());
        if (!apply_->isEnabled()) return;
        if (!value.startsWith('#')) value.prepend('#');
        setCurrentColor(QColor(value));
    });
    setCurrentColor(color);
    resize(414, sizeHint().height());
}
void MonetPicker::setCurrentColor(QColor color) {
    if (!color.isValid()) return;
    color_ = color.toRgb();
    if (color.hsvHue() >= 0) hue_ = color.hsvHue();
    saturation_ = color.hsvSaturation(); value_ = color.value();
    sync();
}
void MonetPicker::sync() {
    field_->update(); spectrum_->update();
    hex_->setText(color_.name().toUpper());
    static_cast<ColorChip*>(swatch_)->setColor(color_);
    apply_->setEnabled(true);
    emit currentColorChanged(color_);
}
}
