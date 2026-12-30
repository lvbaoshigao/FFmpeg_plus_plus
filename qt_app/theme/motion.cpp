#include "motion.h"

#include <QApplication>
#include <QDynamicPropertyChangeEvent>
#include <QGraphicsEffect>
#include <QComboBox>
#include <QCursor>
#include <QHBoxLayout>
#include <QPainter>
#include <QWidget>

namespace ffmpegpp::theme {
namespace {
constexpr auto preference = "ffmpegppReducedMotion";

// Keep input and layout on the live page. Qt can reuse the cached source
// pixmap between frames when the content hasn't changed.
class Entrance final : public QGraphicsEffect {
public:
    Entrance(Motion* motion, QWidget* widget, bool popup) : motion_(motion), widget_(widget), popup_(popup) {}
private:
    void draw(QPainter* painter) override {
        QPoint offset;
        QPixmap source;
        // Render complex settings trees and popup delegates once per entrance.
        if (snapshot_.isNull()) snapshot_ = sourcePixmap(Qt::LogicalCoordinates, &snapshotOffset_, NoPad);
        source = snapshot_;
        offset = snapshotOffset_;
        const auto remaining = 1. - motion_->valueOr(1.);
        painter->save();
        painter->setRenderHint(QPainter::SmoothPixmapTransform);
        if (popup_) {
            const auto scale = 1. - .08 * remaining;
            const auto bounds = sourceBoundingRect();
            if (!originCaptured_) {
                auto trigger = widget_->mapFromGlobal(QCursor::pos());
                if (auto* combo = qobject_cast<QComboBox*>(widget_->parentWidget()))
                    trigger = widget_->mapFromGlobal(combo->mapToGlobal(combo->rect().center()));
                origin_ = QPointF(trigger.x() > bounds.center().x() ? bounds.right() : bounds.left(),
                                  trigger.y() > bounds.center().y() ? bounds.bottom() : bounds.top());
                originCaptured_ = true;
            }
            painter->translate(origin_);
            painter->scale(scale, scale);
            painter->translate(-origin_);
        } else {
            // The frameless window's backing store has alpha. An opaque child
            // can exclude this region from the parent background paint.
            painter->fillRect(sourceBoundingRect(), QApplication::palette().window());
            offset.ry() += qRound(12 * remaining);
        }
        if (!popup_) painter->setOpacity(painter->opacity() * (1. - remaining * .76));
        painter->drawPixmap(offset, source);
        painter->restore();
    }
    Motion* motion_;
    QWidget* widget_;
    bool popup_;
    QPixmap snapshot_;
    QPoint snapshotOffset_;
    QPointF origin_;
    bool originCaptured_ = false;
};
}

Motion::Motion(QWidget* widget, const QString& name) : QVariantAnimation(widget) {
    setObjectName(name);
    setEasingCurve(QEasingCurve::OutCubic);
    connect(this, &Motion::valueChanged, widget, [widget] {
        // Effects schedule their own repaints without invalidating the source.
        if (!widget->graphicsEffect()) widget->update();
    });
}

bool Motion::reduced() { return qApp->property(preference).toBool(); }

qreal Motion::valueOr(qreal settled) const {
    return state() == Stopped ? settled : currentValue().toReal();
}

void Motion::play(qreal from, qreal to, int milliseconds) {
    stop();
    auto* widget = static_cast<QWidget*>(parent());
    if (from == to || reduced() || !widget->isVisible()) {
        widget->update();
        return;
    }
    {
        // Do not send a previous endpoint to the control when reversing.
        const QSignalBlocker blocker(this);
        setDuration(milliseconds);
        setStartValue(from);
        setEndValue(to);
        setCurrentTime(0);
    }
    start();
}

void Motion::updateState(State now, State before) {
    QVariantAnimation::updateState(now, before);
    if (now == Running) qApp->installEventFilter(this);
    if (now == Stopped) qApp->removeEventFilter(this);
}

bool Motion::eventFilter(QObject* watched, QEvent* event) {
    const auto type = event->type();
    auto* widget = static_cast<QWidget*>(parent());
    auto* target = qobject_cast<QWidget*>(watched);
    const bool interaction = type == QEvent::MouseButtonPress || type == QEvent::KeyPress ||
                             type == QEvent::Wheel || type == QEvent::InputMethod;
    if ((watched == widget && (type == QEvent::Hide || (type == QEvent::Resize && objectName() == "entrance"))) ||
        (interaction && objectName() == "entrance" && target &&
         (target == widget || widget->isAncestorOf(target))) ||
        (watched == qApp && type == QEvent::DynamicPropertyChange &&
         static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == preference && reduced()))
        setCurrentTime(duration());
    return false;
}

Sidebar::Sidebar(QWidget* parent) : QWidget(parent), contents_(new QWidget(this)) {
    auto* clip = new QHBoxLayout(this);
    clip->setSizeConstraint(QLayout::SetNoConstraint);
    clip->setContentsMargins(0, 0, 0, 0);
    clip->addWidget(contents_);
    connect(&resize_, &Motion::valueChanged, this, [this](const QVariant& value) {
        setFixedWidth(qRound(value.toReal()));
    });
    connect(&resize_, &Motion::finished, this, [this] { contents_->setGraphicsEffect(nullptr); });
}

void Sidebar::setPanelWidth(int target, bool animate) {
    // Reveal a fully laid out row. Reflowing text at every intermediate width
    // would cause overlapping labels and a succession of different ellipses.
    contents_->setMinimumWidth(target);
    contents_->setGraphicsEffect(nullptr);
    resize_.stop();
    if (!animate || Motion::reduced() || !isVisible() || width() == target) {
        setFixedWidth(target);
        return;
    }
    if (width() < target) {
        auto* fade = new QGraphicsOpacityEffect;
        fade->setOpacity(0.);
        contents_->setGraphicsEffect(fade);
        connect(&resize_, &Motion::valueChanged, fade, [fade, target](const QVariant& value) {
            // Start revealing the labels when there is room for the text.
            fade->setOpacity(qBound(0., (value.toReal() / target - .72) / .28, 1.));
        });
    }
    resize_.play(width(), target, 210);
}

void reveal(QWidget* widget) {
    if (!widget || !widget->isVisible() || Motion::reduced()) return;
    auto* motion = widget->findChild<Motion*>("entrance", Qt::FindDirectChildrenOnly);
    if (widget->graphicsEffect() && (!motion || motion->state() == Motion::Stopped)) return;
    if (!motion) motion = new Motion(widget, "entrance");
    const bool popup = widget->windowType() == Qt::Popup;
    auto* effect = new Entrance(motion, widget, popup);
    widget->setGraphicsEffect(effect);
    QObject::connect(motion, &Motion::valueChanged, effect, &QGraphicsEffect::update);
    QObject::connect(motion, &Motion::finished, effect, [widget] { widget->setGraphicsEffect(nullptr); });
    motion->play(0., 1., popup ? 160 : 210);
}
} // namespace ffmpegpp::theme
