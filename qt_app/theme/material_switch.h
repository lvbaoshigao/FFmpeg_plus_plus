#pragma once

#include "motion.h"
#include <QCheckBox>
#include <QPainter>

namespace ffmpegpp::theme {
class MaterialSwitch final : public QCheckBox {
public:
    explicit MaterialSwitch(QWidget* parent) : QCheckBox(parent) {
        setFixedSize(46, 32);
        setCursor(Qt::PointingHandCursor);
        setAttribute(Qt::WA_Hover);
        connect(this, &QAbstractButton::pressed, this, [this] { press_.play(press_.valueOr(0.), 1., 100); });
        connect(this, &QAbstractButton::released, this, [this] { press_.play(press_.valueOr(1.), 0., 160); });
        connect(this, &QAbstractButton::toggled, this, [this](bool checked) {
            slide_.play(slide_.valueOr(checked ? 0. : 1.), checked ? 1. : 0., 200);
        });
    }
protected:
    bool hitButton(const QPoint& point) const override { return rect().contains(point); }
    void paintEvent(QPaintEvent*) override {
        QPainter painter(this);
        painter.setRenderHint(QPainter::Antialiasing);
        const auto group = isEnabled() ? QPalette::Active : QPalette::Disabled;
        const auto pal = palette();
        // Settings can be restored with signals blocked, even during a slide.
        const qreal target = isChecked() ? 1. : 0.;
        const qreal position = slide_.endValue().toReal() == target ? slide_.valueOr(target) : target;
        const qreal press = press_.valueOr(isDown() ? 1. : 0.);
        const auto blend = [&](QPalette::ColorRole off, QPalette::ColorRole on) {
            const auto a = pal.color(group, off), b = pal.color(group, on);
            return QColor::fromRgbF(a.redF() + position * (b.redF() - a.redF()),
                                    a.greenF() + position * (b.greenF() - a.greenF()),
                                    a.blueF() + position * (b.blueF() - a.blueF()));
        };
        const auto track = blend(QPalette::AlternateBase, QPalette::Highlight);
        const auto thumb = blend(QPalette::PlaceholderText, QPalette::HighlightedText);
        const auto focus = pal.color(group, QPalette::Link);
        if (hasFocus()) {
            painter.setPen(QPen(focus, 1.5));
            painter.setBrush(Qt::NoBrush);
            painter.drawRoundedRect(QRectF(1, 2, 44, 28), 14, 14);
        }
        auto outline = pal.color(group, QPalette::PlaceholderText);
        outline.setAlphaF(1. - position);
        painter.setPen(QPen(outline, 1.4));
        painter.setBrush(track);
        painter.drawRoundedRect(QRectF(4, 5, 38, 22), 11, 11);
        painter.setPen(Qt::NoPen);
        const QPointF center(15. + 16. * (isRightToLeft() ? 1. - position : position), 16);
        if (isEnabled() && (underMouse() || press > 0.)) {
            auto tint = focus;
            tint.setAlpha(qRound(underMouse() ? 20 + 16 * press : 36 * press));
            painter.setBrush(tint);
            painter.drawEllipse(center, 15, 15);
        }
        const auto radius = 6. + 2.5 * position + press * (3.5 - 2.5 * position);
        painter.setBrush(thumb);
        painter.drawEllipse(center, radius, radius);
    }
private:
    Motion press_{this, "switch_press"};
    Motion slide_{this, "switch_slide"};
};

} // namespace ffmpegpp::theme
