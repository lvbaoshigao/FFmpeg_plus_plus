#pragma once

#include <QApplication>
#include <QCheckBox>
#include <QPainter>
#include <QVariantAnimation>

namespace ffmpegpp::theme {
class MaterialSwitch final : public QCheckBox {
public:
    explicit MaterialSwitch(QWidget* parent) : QCheckBox(parent) {
        setFixedSize(46, 32);
        setCursor(Qt::PointingHandCursor);
        setAttribute(Qt::WA_Hover);
        press_.setEasingCurve(QEasingCurve::OutCubic);
        connect(&press_, &QVariantAnimation::valueChanged, this, [this](const QVariant& value) {
            progress_ = value.toReal();
            update();
        });
        connect(this, &QAbstractButton::pressed, this, [this] { animatePress(true); });
        connect(this, &QAbstractButton::released, this, [this] { animatePress(false); });
    }
protected:
    bool hitButton(const QPoint& point) const override { return rect().contains(point); }
    void paintEvent(QPaintEvent*) override {
        QPainter painter(this);
        painter.setRenderHint(QPainter::Antialiasing);
        const auto group = isEnabled() ? QPalette::Active : QPalette::Disabled;
        const auto pal = palette();
        const auto track = pal.color(group, isChecked() ? QPalette::Highlight : QPalette::AlternateBase);
        const auto thumb = pal.color(group, isChecked() ? QPalette::HighlightedText : QPalette::PlaceholderText);
        const auto focus = pal.color(group, QPalette::Link);
        if (hasFocus()) {
            painter.setPen(QPen(focus, 1.5));
            painter.setBrush(Qt::NoBrush);
            painter.drawRoundedRect(QRectF(1, 2, 44, 28), 14, 14);
        }
        painter.setPen(isChecked() ? QPen(Qt::NoPen) : QPen(thumb, 1.4));
        painter.setBrush(track);
        painter.drawRoundedRect(QRectF(4, 5, 38, 22), 11, 11);
        painter.setPen(Qt::NoPen);
        const QPointF center(isChecked() != isRightToLeft() ? 31 : 15, 16);
        if (isEnabled() && (underMouse() || isDown())) {
            auto tint = focus;
            tint.setAlpha(isDown() ? 36 : 20);
            painter.setBrush(tint);
            painter.drawEllipse(center, 15, 15);
        }
        const auto radius = (isChecked() ? 8.5 : 6.) + progress_ * (isChecked() ? 1. : 3.5);
        painter.setBrush(thumb);
        painter.drawEllipse(center, radius, radius);
    }
private:
    void animatePress(bool pressed) {
        press_.stop();
        const auto target = pressed ? 1. : 0.;
        if (qApp->property("ffmpegppReducedMotion").toBool()) {
            progress_ = target;
            update();
            return;
        }
        press_.setDuration(pressed ? 100 : 160);
        press_.setStartValue(progress_);
        press_.setEndValue(target);
        press_.start();
    }
    QVariantAnimation press_;
    qreal progress_ = 0.;
};

} // namespace ffmpegpp::theme
