#include "window_bar.h"

#include "general_settings.h"
#include "shell_shortcuts.h"
#include "icons.h"
#include <QApplication>
#include <QFrame>
#include <QHBoxLayout>
#include <QMainWindow>
#include <QKeyEvent>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>
#include <QToolButton>
#include <QWindow>

namespace ffmpegpp::app {
class WindowBar::ResizeHandle final : public QWidget {
public:
    ResizeHandle(QWidget* parent, Qt::Edges edges) : QWidget(parent), edges_(edges) {
        const bool horizontal = edges & (Qt::LeftEdge | Qt::RightEdge);
        const bool vertical = edges & (Qt::TopEdge | Qt::BottomEdge);
        const bool forward = edges.testFlag(Qt::LeftEdge) == edges.testFlag(Qt::TopEdge);
        setCursor(!horizontal ? Qt::SizeVerCursor : !vertical ? Qt::SizeHorCursor
                         : forward ? Qt::SizeFDiagCursor : Qt::SizeBDiagCursor);
    }

    void place() {
        constexpr int grip = 5;
        const auto area = parentWidget()->rect();
        const int x = edges_ & Qt::LeftEdge ? 0 : edges_ & Qt::RightEdge ? area.width() - grip : grip;
        const int y = edges_ & Qt::TopEdge ? 0 : edges_ & Qt::BottomEdge ? area.height() - grip : grip;
        setGeometry(x, y, edges_ & (Qt::LeftEdge | Qt::RightEdge) ? grip : area.width() - 2 * grip,
                    edges_ & (Qt::TopEdge | Qt::BottomEdge) ? grip : area.height() - 2 * grip);
        raise();
    }

protected:
    void mousePressEvent(QMouseEvent* event) override {
        if (event->button() != Qt::LeftButton) return;
        auto* handle = window()->windowHandle();
        resizing_ = !handle || !handle->startSystemResize(edges_);
        initial_ = window()->geometry();
        start_ = event->globalPosition().toPoint();
    }
    void mouseMoveEvent(QMouseEvent* event) override {
        // Some platform plugins lack native interactive resizing.
        if (!resizing_ || !(event->buttons() & Qt::LeftButton)) return;
        const auto delta = event->globalPosition().toPoint() - start_;
        const auto minimum = window()->minimumSize().expandedTo(window()->minimumSizeHint());
        auto area = initial_;
        if (edges_ & Qt::LeftEdge) area.setLeft(qMin(initial_.left() + delta.x(), initial_.right() + 1 - minimum.width()));
        if (edges_ & Qt::TopEdge) area.setTop(qMin(initial_.top() + delta.y(), initial_.bottom() + 1 - minimum.height()));
        if (edges_ & Qt::RightEdge) area.setWidth(qMax(initial_.width() + delta.x(), minimum.width()));
        if (edges_ & Qt::BottomEdge) area.setHeight(qMax(initial_.height() + delta.y(), minimum.height()));
        window()->setGeometry(area);
    }
private:
    Qt::Edges edges_;
    QRect initial_;
    QPoint start_;
    bool resizing_ = false;
};

namespace {
void setLabel(QToolButton* button, const QString& source) {
    const auto label = localize(source);
    button->setAccessibleName(label);
    button->setToolTip(label);
}

QToolButton* control(QWidget* parent, const QString& id, const QString& label, theme::Icon symbol) {
    auto* button = new QToolButton(parent);
    button->setObjectName(id);
    button->setFixedSize(46, 38);
    button->setIconSize(QSize(18, 18));
    button->setIcon(theme::icon(symbol));
    button->setFocusPolicy(Qt::TabFocus);
    setLabel(button, label);
    return button;
}
} // namespace

WindowBar::WindowBar(QMainWindow* owner, Mode mode) : QMenuBar(owner) {
    owner->setWindowFlag(Qt::FramelessWindowHint);
    setNativeMenuBar(false);
    setObjectName(QStringLiteral("window_bar"));
    auto* controls = new QWidget(this);
    controls->setFixedHeight(38);
    auto* row = new QHBoxLayout(controls);
    row->setContentsMargins(0, 0, 0, 0);
    row->setSpacing(0);
    if (mode == Mode::Workspace) {
        auto* settings = control(controls, "window_settings", QStringLiteral("设置"), theme::Icon::Settings);
        settings->setIconSize(QSize(20, 20));
        row->addWidget(settings);
        connect(settings, &QToolButton::clicked, this, &WindowBar::settingsRequested);
        auto* divider = new QFrame(controls);
        divider->setObjectName(QStringLiteral("window_controls_divider"));
        divider->setFixedSize(1, 18);
        row->addWidget(divider);
    } else {
        auto* back = control(this, "window_back", QStringLiteral("返回"), theme::Icon::ChevronLeft);
        back->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
        back->setText(back->accessibleName());
        back->setFixedWidth(94);
        setCornerWidget(back, Qt::TopLeftCorner);
        connect(back, &QToolButton::clicked, this, &WindowBar::backRequested);
    }
    auto* minimize = control(controls, "window_minimize", QStringLiteral("最小化"), theme::Icon::Minimize);
    maximize_ = control(controls, "window_maximize", QStringLiteral("最大化"), theme::Icon::Maximize);
    auto* close = control(controls, "window_close", QStringLiteral("关闭"), theme::Icon::WindowClose);
    close->setAutoRaise(true);
    row->addWidget(minimize);
    row->addWidget(maximize_);
    row->addWidget(close);
    connect(minimize, &QToolButton::clicked, owner, &QWidget::showMinimized);
    connect(maximize_, &QToolButton::clicked, this, &WindowBar::toggleMaximized);
    connect(close, &QToolButton::clicked, owner, &QWidget::close);
    setCornerWidget(controls, Qt::TopRightCorner);
    setMinimumHeight(39);
    owner->setMenuBar(this);
    for (auto edges : {Qt::Edges(Qt::TopEdge), Qt::Edges(Qt::BottomEdge), Qt::Edges(Qt::LeftEdge), Qt::Edges(Qt::RightEdge),
                       Qt::TopEdge | Qt::LeftEdge, Qt::TopEdge | Qt::RightEdge,
                       Qt::BottomEdge | Qt::LeftEdge, Qt::BottomEdge | Qt::RightEdge})
        handles_.append(new ResizeHandle(owner, edges));
    qApp->installEventFilter(this);
}

void WindowBar::toggleMaximized() {
    if (window()->isMaximized() || window()->isFullScreen()) window()->showNormal();
    else window()->showMaximized();
}

void WindowBar::updateFrame(bool stateChanged) {
    const bool expanded = window()->isMaximized() || window()->isFullScreen();
    if (stateChanged) {
        maximize_->setIcon(theme::icon(expanded ? theme::Icon::Restore : theme::Icon::Maximize));
        setLabel(maximize_, expanded ? QStringLiteral("还原") : QStringLiteral("最大化"));
    }
    for (auto* handle : handles_) {
        if (stateChanged) handle->setVisible(!expanded);
        if (!expanded) handle->place();
    }
}

bool WindowBar::eventFilter(QObject* watched, QEvent* event) {
    // Existing user shortcuts are resolved before KeyPress. Never steal text
    // input, keys belonging to another window, or keys in a popup menu.
    if (event->type() == QEvent::KeyPress && isVisible()) {
        auto* key = static_cast<QKeyEvent*>(event);
        auto* target = qobject_cast<QWidget*>(watched);
        if (target && target->window() == parentWidget() && key->modifiers() == Qt::NoModifier &&
            !key->isAutoRepeat() && !QApplication::activePopupWidget() &&
            !QApplication::activeModalWidget() && !isTextInput(target) && !isTextInput(QApplication::focusWidget())) {
            for (auto* action : actions()) {
                if (!action->isVisible() || !action->isEnabled() || !action->menu()) continue;
                const auto label = action->text();
                const auto marker = label.indexOf(QLatin1Char('&'));
                if (marker < 0 || marker + 1 >= label.size() || label.at(marker + 1).toUpper().unicode() != key->key()) continue;
                setActiveAction(action);
                return true;
            }
        }
    }
    if (watched == parentWidget()) {
        switch (event->type()) {
        case QEvent::WindowStateChange:
        case QEvent::Show: updateFrame(true); break;
        case QEvent::Resize: updateFrame(false); break;
        case QEvent::WindowTitleChange: update(); break;
        default: break;
        }
    }
    return QMenuBar::eventFilter(watched, event);
}

void WindowBar::setBrandVisible(bool visible) {
    if (brandVisible_ == visible) return;
    brandVisible_ = visible;
    update();
}

void WindowBar::setCaptionVisible(bool visible) {
    if (captionVisible_ == visible) return;
    captionVisible_ = visible;
    update();
}

void WindowBar::setCenterWidget(QWidget* widget) {
    center_ = widget;
    widget->setParent(this);
    updateCenter();
}

void WindowBar::setCenterVisible(bool visible) {
    centerVisible_ = visible;
    updateCenter();
    update();
}

bool WindowBar::event(QEvent* event) {
    const bool handled = QMenuBar::event(event);
    if (center_ && (event->type() == QEvent::Resize || event->type() == QEvent::LayoutRequest ||
                    event->type() == QEvent::Show || event->type() == QEvent::ActionChanged ||
                    event->type() == QEvent::FontChange || event->type() == QEvent::StyleChange))
        updateCenter();
    return handled;
}

QRect WindowBar::captionArea() const {
    // Protect both the menu hit areas and the caption controls as text scales.
    int left = 0;
    for (auto* action : actions())
        if (action->isVisible()) left = qMax(left, actionGeometry(action).right());
    if (auto* back = cornerWidget(Qt::TopLeftCorner); back && back->isVisible()) left = qMax(left, back->geometry().right());
    const auto right = cornerWidget(Qt::TopRightCorner)->x();
    return {left + 12, 0, qMax(0, right - left - 24), height()};
}

void WindowBar::updateCenter() {
    if (!center_) return;
    const QRect area = captionArea();
    if (!centerVisible_ || area.width() < 70) {
        center_->hide();
        return;
    }
    // Keep a drag target beside the field even at the minimum window width.
    const int w = qMin(400, area.width() - (area.width() >= 185 ? 28 : 0));
    const int x = qBound(area.left(), (width() - w) / 2, area.right() - w + 1);
    center_->setGeometry(x, (height() - 28) / 2, w, 28);
    center_->show();
}

void WindowBar::paintEvent(QPaintEvent* event) {
    QMenuBar::paintEvent(event);
    if (!captionVisible_ || (center_ && !center_->isHidden())) return;
    const auto area = captionArea();
    const int room = area.width();
    if (room <= 0) return;
    auto title = window()->windowTitle();
    const QString prefix = QStringLiteral("FFmpeg++ - ");
    if (brandVisible_ && title.startsWith(prefix)) title.remove(0, prefix.size());
    if (title.startsWith(prefix) && fontMetrics().horizontalAdvance(title) > room)
        title.remove(0, prefix.size());
    if (fontMetrics().horizontalAdvance(title) > room) return;
    const auto titleWidth = qMin(room, fontMetrics().horizontalAdvance(title));
    const int x = qBound(area.left(), (width() - titleWidth) / 2, area.right() - titleWidth + 1);
    QPainter painter(this);
    painter.setPen(palette().color(QPalette::PlaceholderText));
    painter.drawText(QRect(x, 0, titleWidth, height()), Qt::AlignCenter | Qt::TextSingleLine, title);
}

void WindowBar::mousePressEvent(QMouseEvent* event) {
    pressed_ = moving_ = false;
    if (event->button() != Qt::LeftButton || actionAt(event->position().toPoint()))
        return QMenuBar::mousePressEvent(event);
    if (window()->isFullScreen()) return;
    pressed_ = true;
    dragOffset_ = event->globalPosition().toPoint() - window()->pos();
}

void WindowBar::mouseMoveEvent(QMouseEvent* event) {
    if (!pressed_ || !(event->buttons() & Qt::LeftButton)) return QMenuBar::mouseMoveEvent(event);
    const auto global = event->globalPosition().toPoint();
    if (!moving_) {
        // Leave single and double clicks with Qt until the pointer starts dragging.
        if ((global - window()->pos() - dragOffset_).manhattanLength() < QApplication::startDragDistance()) return;
        if (auto* handle = window()->windowHandle(); handle && handle->startSystemMove()) {
            pressed_ = false;
            return;
        }
        moving_ = true;
        if (window()->isMaximized()) {
            const auto ratio = qreal(dragOffset_.x()) / window()->width();
            window()->showNormal();
            dragOffset_.setX(qRound(ratio * window()->width()));
        }
    }
    window()->move(global - dragOffset_);
}

void WindowBar::mouseReleaseEvent(QMouseEvent* event) {
    pressed_ = moving_ = false;
    QMenuBar::mouseReleaseEvent(event);
}

void WindowBar::mouseDoubleClickEvent(QMouseEvent* event) {
    if (event->button() == Qt::LeftButton && !actionAt(event->position().toPoint())) toggleMaximized();
    else QMenuBar::mouseDoubleClickEvent(event);
}

} // namespace ffmpegpp::app
