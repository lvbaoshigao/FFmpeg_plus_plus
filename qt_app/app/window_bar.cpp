#include "window_bar.h"

#include "general_settings.h"
#include "shell_shortcuts.h"
#include "icons.h"
#include <QApplication>
#include <QAbstractTextDocumentLayout>
#include <QFrame>
#include <QHBoxLayout>
#include <QGridLayout>
#include <QMainWindow>
#include <QDialog>
#include <QDockWidget>
#include <QDynamicPropertyChangeEvent>
#include <QLayout>
#include <QLabel>
#include <QLineEdit>
#include <QPointer>
#include <QTimer>
#include <QKeyEvent>
#include <QMenu>
#include <QMessageBox>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QStyleOptionFrame>
#include <QToolButton>
#include <QTextDocument>
#include <QWindow>
#include <QScreen>

namespace ffmpegpp::app {
namespace {
constexpr int cornerRadius = 16;
constexpr int resizeGrip = 5;
constexpr int controlWidth = 46;
}

class WindowBar::ResizeHandle final : public QWidget {
public:
    ResizeHandle(QWidget* parent, Qt::Edges edges) : QWidget(parent), edges_(edges) {
        const bool horizontal = edges & (Qt::LeftEdge | Qt::RightEdge);
        const bool vertical = edges & (Qt::TopEdge | Qt::BottomEdge);
        corner_ = horizontal && vertical;
        const bool forward = edges.testFlag(Qt::LeftEdge) == edges.testFlag(Qt::TopEdge);
        setCursor(!horizontal ? Qt::SizeVerCursor : !vertical ? Qt::SizeHorCursor
                         : forward ? Qt::SizeFDiagCursor : Qt::SizeBDiagCursor);
    }

    void shareCornerWith(QToolButton* close) {
        // Paint the cutout over Close, but let the button receive every click.
        setAttribute(Qt::WA_TransparentForMouseEvents);
        close->installEventFilter(this);
    }

    void place(int captionHeight) {
        const auto area = parentWidget()->rect();
        const int grip = corner_ ? cornerRadius : resizeGrip;
        // The right resize strip starts below Close. Its entire trailing edge
        // is clickable, including the last pixel of a maximized window.
        const int top = edges_ == Qt::RightEdge ? captionHeight : cornerRadius;
        const int x = edges_ & Qt::LeftEdge ? 0 : edges_ & Qt::RightEdge ? area.width() - grip : cornerRadius;
        const int y = edges_ & Qt::TopEdge ? 0 : edges_ & Qt::BottomEdge ? area.height() - grip : top;
        const int right = edges_ == Qt::TopEdge ? controlWidth : cornerRadius;
        setGeometry(x, y, edges_ & (Qt::LeftEdge | Qt::RightEdge) ? grip : area.width() - cornerRadius - right,
                    edges_ & (Qt::TopEdge | Qt::BottomEdge) ? grip : area.height() - top - cornerRadius);
        raise();
    }

protected:
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (!isVisible()) return false;
        auto* button = static_cast<QToolButton*>(watched);
        if (event->type() == QEvent::MouseButtonPress) {
            auto* mouse = static_cast<QMouseEvent*>(event);
            start_ = mouse->globalPosition().toPoint();
            const auto point = mapFromGlobal(start_);
            draggingCorner_ = mouse->button() == Qt::LeftButton && rect().contains(point) &&
                QLineF(QPointF(0, height()), point).length() >= cornerRadius - resizeGrip;
            resizing_ = false;
        } else if (event->type() == QEvent::MouseMove && draggingCorner_) {
            auto* mouse = static_cast<QMouseEvent*>(event);
            if (!resizing_) {
                if ((mouse->globalPosition().toPoint() - start_).manhattanLength() < QApplication::startDragDistance())
                    return false;
                button->setDown(false);
                auto* handle = window()->windowHandle();
                resizing_ = !handle || !handle->startSystemResize(edges_);
                draggingCorner_ = resizing_;
                initial_ = window()->geometry();
            }
            mouseMoveEvent(mouse);
            return true;
        } else if (event->type() == QEvent::MouseButtonRelease) {
            draggingCorner_ = false;
        }
        return false;
    }

    void paintEvent(QPaintEvent*) override {
        if (!corner_) return;
        // Cut only the four small corner tiles out of the backing store, after
        // the menu bar, dock panels and status bar have painted their backgrounds.
        QPainter painter(this);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setCompositionMode(QPainter::CompositionMode_DestinationOut);
        const QPointF center(edges_ & Qt::LeftEdge ? width() : 0, edges_ & Qt::TopEdge ? height() : 0);
        QPainterPath outside;
        // Extend beyond the backing store so a fractional last device pixel
        // (e.g. 522 logical pixels at 125%) is cleared in full. The widget's
        // system clip still restricts painting to this corner.
        outside.addRect(QRectF(rect()).adjusted(-1, -1, 1, 1));
        outside.addEllipse(center, cornerRadius, cornerRadius);
        painter.fillPath(outside, Qt::black);
    }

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
    bool draggingCorner_ = false;
    bool corner_ = false;
};

namespace {
void fitSearchPlaceholder(QLineEdit* field) {
    // Plugin and skill searches share a field with a context-dependent prompt
    // owned by their page. Only adapt the two static caption prompts here.
    QString full;
    if (field->objectName() == QLatin1String("settings_search"))
        full = localize(QStringLiteral("搜索设置…"));
    else if (field->objectName() == QLatin1String("home_search"))
        full = localize(QStringLiteral("搜索任务、节点配置、日志和设置"));
    else return;

    QStyleOptionFrame frame;
    frame.initFrom(field);
    const auto* style = field->style();
    frame.lineWidth = style->pixelMetric(QStyle::PM_DefaultFrameWidth, &frame, field);
    const auto contents = style->subElementRect(QStyle::SE_LineEditContents, &frame, field);
    // QLineEdit::textMargins() excludes action buttons. Reserve both the
    // leading search icon and trailing clear action, plus Qt's text insets.
    const int action = style->pixelMetric(QStyle::PM_LineEditIconSize, &frame, field)
                     + 2 * style->pixelMetric(QStyle::PM_LineEditIconMargin, &frame, field);
    const auto margins = field->textMargins();
    const int room = contents.width() - margins.left() - margins.right() - 2 * action - 4;
    const auto metrics = field->fontMetrics();
    if (metrics.horizontalAdvance(full) > room) {
        full = localize(QStringLiteral("搜索"));
        if (metrics.horizontalAdvance(full) > room) full.clear();
    }
    // Preserve the page's full accessible name, tooltip and any typed query.
    if (field->placeholderText() != full) field->setPlaceholderText(full);
}

void setLabel(QToolButton* button, const QString& source) {
    const auto label = localize(source);
    button->setAccessibleName(label);
    button->setToolTip(label);
}

QToolButton* control(QWidget* parent, const QString& id, const QString& label, theme::Icon symbol) {
    auto* button = new QToolButton(parent);
    button->setObjectName(id);
    button->setFixedSize(controlWidth, WindowBar::workspaceHeight);
    button->setIconSize(QSize(18, 18));
    button->setIcon(theme::icon(symbol));
    button->setFocusPolicy(Qt::TabFocus);
    setLabel(button, label);
    return button;
}
} // namespace

WindowBar::WindowBar(QWidget* owner, Mode mode) : QMenuBar(owner) {
    owner->setProperty("ffmpegpp.auxiliaryWindow", mode != Mode::Workspace);
    owner->setWindowFlag(Qt::FramelessWindowHint);
    owner->setAttribute(Qt::WA_TranslucentBackground);
    setNativeMenuBar(false);
    setObjectName(QStringLiteral("window_bar"));
    const bool compact = mode == Mode::Dialog;
    const int captionHeight = compact ? dialogHeight : workspaceHeight;
    setProperty("compactCaption", compact);
    auto* controls = new QWidget(this);
    controls->setObjectName(QStringLiteral("window_controls"));
    controls->setFixedHeight(captionHeight);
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
    } else if (mode == Mode::Settings) {
        auto* backGroup = new QWidget(this);
        backGroup->setFixedSize(94, captionHeight);
        auto* backRow = new QHBoxLayout(backGroup);
        backRow->setContentsMargins(0, 0, 0, 0);
        auto* back = control(backGroup, "window_back", QStringLiteral("返回"), theme::Icon::ChevronLeft);
        backRow->addWidget(back);
        back->setToolButtonStyle(Qt::ToolButtonTextOnly);
        back->setText(back->accessibleName());
        back->setFixedWidth(94);
        setCornerWidget(backGroup, Qt::TopLeftCorner);
        connect(back, &QToolButton::clicked, this, &WindowBar::backRequested);
    }
    auto* minimize = control(controls, "window_minimize", QStringLiteral("最小化"), theme::Icon::Minimize);
    maximize_ = control(controls, "window_maximize", QStringLiteral("最大化"), theme::Icon::Maximize);
    auto* close = control(controls, "window_close", QStringLiteral("关闭"), theme::Icon::WindowClose);
    close->setAutoRaise(true);
    if (!compact) {
        row->addWidget(minimize);
        row->addWidget(maximize_);
    } else {
        minimize->hide();
        maximize_->hide();
        close->setFixedSize(32, captionHeight);
        close->setIconSize({14, 14});
        auto compactFont = font();
        compactFont.setPixelSize(13);
        setFont(compactFont);
    }
    row->addWidget(close);
    connect(minimize, &QToolButton::clicked, owner, &QWidget::showMinimized);
    connect(maximize_, &QToolButton::clicked, this, &WindowBar::toggleMaximized);
    connect(close, &QToolButton::clicked, owner, &QWidget::close);
    setCornerWidget(controls, Qt::TopRightCorner);
    setFixedHeight(captionHeight);
    if (auto* main = qobject_cast<QMainWindow*>(owner)) main->setMenuBar(this);
    else if (owner->layout()) owner->layout()->setMenuBar(this);
    for (auto edges : {Qt::Edges(Qt::TopEdge), Qt::Edges(Qt::BottomEdge), Qt::Edges(Qt::LeftEdge), Qt::Edges(Qt::RightEdge),
                       Qt::TopEdge | Qt::LeftEdge, Qt::TopEdge | Qt::RightEdge,
                       Qt::BottomEdge | Qt::LeftEdge, Qt::BottomEdge | Qt::RightEdge}) {
        auto* handle = new ResizeHandle(owner, edges);
        if (edges == (Qt::TopEdge | Qt::RightEdge)) handle->shareCornerWith(close);
        handles_.append(handle);
    }
    qApp->installEventFilter(this);
    updateMetrics();
}

void WindowBar::toggleMaximized() {
    if (window()->isMaximized() || window()->isFullScreen()) window()->showNormal();
    else window()->showMaximized();
}

void WindowBar::updateFrame(bool stateChanged) {
    const bool expanded = window()->isMaximized() || window()->isFullScreen();
    // X11 window managers without compositing display alpha as black. Keep a
    // native shape there as well, with room for the antialiased edge pixels.
    if (QGuiApplication::platformName() == QStringLiteral("xcb")) {
        if (expanded) window()->clearMask();
        else {
            QPainterPath frame;
            frame.addRoundedRect(QRectF(window()->rect()), cornerRadius - 1, cornerRadius - 1);
            window()->setMask(QRegion(frame.toFillPolygon().toPolygon()));
        }
    }
    if (stateChanged) {
        maximize_->setIcon(theme::icon(expanded ? theme::Icon::Restore : theme::Icon::Maximize));
        setLabel(maximize_, expanded ? QStringLiteral("还原") : QStringLiteral("最大化"));
    }
    for (auto* handle : handles_) {
        if (stateChanged) handle->setVisible(!expanded);
        if (!expanded) handle->place(height());
    }
}

bool WindowBar::eventFilter(QObject* watched, QEvent* event) {
    if (watched == qApp && event->type() == QEvent::DynamicPropertyChange && center_ &&
        static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == general_settings::revisionProperty)
        updateCenter();
    // Existing user shortcuts are resolved before KeyPress. Never steal text
    // input, keys belonging to another window, or keys in a popup menu.
    if ((event->type() == QEvent::ShortcutOverride || event->type() == QEvent::KeyPress) && isVisible()) {
        auto* key = static_cast<QKeyEvent*>(event);
        auto* popup = QApplication::activePopupWidget();
        auto* active = activeAction();
        if (popup && active && active->menu() &&
            (popup == active->menu() || active->menu()->isAncestorOf(popup)) &&
            (key->modifiers() == Qt::NoModifier || key->modifiers() == Qt::AltModifier)) {
            const auto label = active->text();
            const auto marker = label.indexOf(QLatin1Char('&'));
            if (marker >= 0 && marker + 1 < label.size() && label.at(marker + 1).toUpper().unicode() == key->key()) {
                if (event->type() == QEvent::KeyPress && !key->isAutoRepeat()) {
                    active->menu()->close();
                    setActiveAction(nullptr);
                }
                event->accept();
                return true;
            }
        }
        if (event->type() == QEvent::ShortcutOverride) return false;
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
        case QEvent::Paint: {
            // A translucent window has no implicit background. Keep all page
            // pixels opaque except for the four cutouts painted by the grips.
            QPainter painter(parentWidget());
            painter.fillRect(parentWidget()->rect(), parentWidget()->palette().window());
            break;
        }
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
    if (center_ == widget) return;
    if (center_) center_->hide();
    center_ = widget;
    if (!widget) return;
    widget->setParent(this);
    updateCenter();
}

void WindowBar::setCenterVisible(bool visible) {
    centerVisible_ = visible;
    updateCenter();
    update();
}

void WindowBar::updateMetrics() {
    const bool compact = property("compactCaption").toBool();
    int textHeight = fontMetrics().height();
    // CJK fallback glyphs can be taller than the font's Latin line metrics.
    // QMenuBar sizes each item from its text, so reserve that same height.
    for (const auto* action : actions()) {
        if (!action->isVisible() || action->isSeparator()) continue;
        const QFontMetrics metrics(action->font().resolve(font()));
        textHeight = qMax(textHeight, metrics.size(Qt::TextShowMnemonic, action->text()).height());
    }
    const int barHeight = compact ? dialogHeight : qMax(workspaceHeight, textHeight + 10);
    setFixedHeight(barHeight);
    // Menus, route tabs and the painted document title share one text centre.
    // A QMenuBar normally places short menu items at the top of a taller bar.
    // Fusion reserves four pixels around a menu label before stylesheet
    // padding, plus our two-pixel top/bottom margins.
    const int top = qMax(0, (barHeight - textHeight - 8) / 2);
    const int bottom = qMax(0, barHeight - textHeight - 8 - top);
    const int radius = qMax(0, (barHeight - 4) / 2);
    const auto sheet = QStringLiteral(
        "QMenuBar#window_bar::item { padding: %1px 8px %2px; margin: 2px 0; }"
        "QMenuBar#window_bar QToolButton#shell_back, "
        "QMenuBar#window_bar QToolButton#window_settings { border-radius: %3px; }")
        .arg(top).arg(bottom).arg(radius);
    if (styleSheet() != sheet) setStyleSheet(sheet);
    for (auto corner : {Qt::TopLeftCorner, Qt::TopRightCorner}) {
        auto* group = cornerWidget(corner);
        if (!group) continue;
        group->setFixedHeight(barHeight);
        for (auto* button : group->findChildren<QToolButton*>()) {
            button->setFixedHeight(barHeight);
            if (button->objectName() == QLatin1String("shell_back") ||
                button->objectName() == QLatin1String("window_settings"))
                button->setFixedWidth(barHeight);
        }
    }
}

bool WindowBar::event(QEvent* event) {
    const bool handled = QMenuBar::event(event);
    if (event->type() == QEvent::FontChange || event->type() == QEvent::ApplicationFontChange ||
        event->type() == QEvent::ActionAdded || event->type() == QEvent::ActionChanged ||
        event->type() == QEvent::ActionRemoved ||
        event->type() == QEvent::Show || event->type() == QEvent::StyleChange)
        updateMetrics();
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
    const int h = qMin(28, height() - 4);
    center_->setGeometry(x, (height() - h) / 2, w, h);
    center_->show();
    if (auto* field = qobject_cast<QLineEdit*>(center_.data())) fitSearchPlaceholder(field);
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

namespace {
void preserveMessageWordWrapping(QMessageBox* message) {
    // QLabel can reset its document to word-boundary-only wrapping during
    // size calculations. Preserve long paths and URLs without changing text.
    for (auto* label : message->findChildren<QLabel*>()) {
        for (auto* document : label->findChildren<QTextDocument*>()) {
            auto* layout = document->documentLayout();
            if (layout->property("ffmpegpp.messageWrapping").toBool()) continue;
            layout->setProperty("ffmpegpp.messageWrapping", true);
            auto preserve = [document, busy = false](const QSizeF&) mutable {
                if (busy || document->defaultTextOption().wrapMode() != QTextOption::WordWrap) return;
                busy = true;
                auto option = document->defaultTextOption();
                option.setWrapMode(QTextOption::WrapAtWordBoundaryOrAnywhere);
                document->setDefaultTextOption(option);
                busy = false;
            };
            QObject::connect(layout, &QAbstractTextDocumentLayout::documentSizeChanged, document, preserve);
            preserve({});
        }
    }
}

class DialogDecorations final : public QObject {
public:
    using QObject::QObject;
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (event->type() != QEvent::Polish && event->type() != QEvent::Show)
            return false;
        auto* window = auxiliaryWindow(watched);
        if (!window) return false;
        if (event->type() == QEvent::Polish) {
            // Layouts can be added after ensurePolished(). Prepare native
            // flags now so attaching the caption during Show never remaps it.
            window->setWindowFlag(Qt::FramelessWindowHint);
            window->setAttribute(Qt::WA_TranslucentBackground);
        }
        if (!window->layout()) return false;
        // Some dialogs build their content after ensurePolished(). Retry once
        // the completed window is shown so those captions are covered too.
        if (!window->layout()->menuBar() && !window->property("ffmpegpp.decorated").toBool()) {
            window->setProperty("ffmpegpp.decorated", true);
            const bool showing = event->type() == QEvent::Show;
            auto* caption = new WindowBar(window, WindowBar::Mode::Dialog);
            if (showing) {
                // Widgets inserted after the parent's show traversal stay
                // hidden unless explicitly shown, including menu corners.
                caption->show();
                if (auto* controls = caption->cornerWidget(Qt::TopRightCorner)) controls->show();
            }
        }
        if (event->type() != QEvent::Polish && !window->property("ffmpegpp.widening").toBool()) {
            const bool fixedWidth = window->property("ffmpegpp.fixedWidth").toBool() ||
                window->minimumWidth() == window->maximumWidth() ||
                window->layout()->sizeConstraint() == QLayout::SetFixedSize || qobject_cast<QMessageBox*>(window);
            if (!fixedWidth) {
                // Complete the initial size before show() returns. A caller
                // can resize immediately afterwards without a queued override.
                widenWindow(window);
                return false;
            }
            window->setProperty("ffmpegpp.widening", true);
            // QMessageBox and fixed layouts apply their final geometry in
            // showEvent. Measure and widen only after that geometry settles.
            QTimer::singleShot(0, window, [window] {
                window->setProperty("ffmpegpp.widening", false);
                if (!window->isVisible()) return;
                widenWindow(window);
            });
        }
        return false;
    }
private:
    static QWidget* auxiliaryWindow(QObject* object) {
        auto* window = qobject_cast<QWidget*>(object);
        if (!window || !window->isWindow() || qobject_cast<QDockWidget*>(window)) return nullptr;
        const auto type = window->windowType();
        if (qobject_cast<QDialog*>(window) || window->property("ffmpegpp.auxiliaryWindow").toBool() ||
            type == Qt::Dialog || type == Qt::Sheet || type == Qt::Tool) return window;
        return nullptr;
    }
    static void widenWindow(QWidget* window) {
        const auto area = window->screen()->availableGeometry().adjusted(16, 16, -16, -16);
        const int before = window->width();
        int original = window->property("ffmpegpp.originalWidth").toInt();
        if (original <= 0) {
            original = before;
            window->setProperty("ffmpegpp.originalWidth", original);
            window->setProperty("ffmpegpp.fixedWidth", window->minimumWidth() == window->maximumWidth() ||
                                qobject_cast<QMessageBox*>(window));
            // SetFixedSize would restore the original width on every show or
            // layout pass. Retain the original fixed-width behavior below.
            if (window->layout()->sizeConstraint() == QLayout::SetFixedSize)
                window->layout()->setSizeConstraint(QLayout::SetDefaultConstraint);
        } else if (!window->property("ffmpegpp.fixedWidth").toBool()) {
            // Resizable windows retain user adjustments when reopened.
            return;
        }
        int target = qMin(qRound(original * 1.5), qMax(1, area.width()));
        if (auto* message = qobject_cast<QMessageBox*>(window)) {
            preserveMessageWordWrapping(message);
            // QMessageBox derives its fixed size from the internal grid,
            // ignoring the menu bar's minimum. Include our width in that
            // calculation so details changes settle without resize feedback.
            auto* grid = qobject_cast<QGridLayout*>(window->layout());
            if (grid) {
                auto* constraint = window->findChild<QWidget*>(QStringLiteral("dialog_width_constraint"), Qt::FindDirectChildrenOnly);
                if (!constraint) {
                    constraint = new QWidget(window);
                    constraint->setObjectName(QStringLiteral("dialog_width_constraint"));
                    constraint->setFixedHeight(0);
                }
                const auto margins = grid->contentsMargins();
                constraint->setMinimumWidth(qMax(0, target - margins.left() - margins.right()));
                if (grid->indexOf(constraint) < 0)
                    grid->addWidget(constraint, 0, 0, 1, qMax(1, grid->columnCount()));
                constraint->show();
                // Recalculate wrapped text height before the first paint.
                QEvent layoutRequest(QEvent::LayoutRequest);
                QCoreApplication::sendEvent(window, &layoutRequest);
                // Qt also constrains long message bodies for the current
                // screen. Keep its result, including a full-width body that
                // needs the space reserved by our usual outer margins.
                if (window->width() != target) {
                    target = window->width();
                    constraint->setMinimumWidth(qMax(0, target - margins.left() - margins.right()));
                    QCoreApplication::sendEvent(window, &layoutRequest);
                }
            }
        }
        if (window->property("ffmpegpp.fixedWidth").toBool()) window->setFixedWidth(target);
        else {
            if (window->maximumWidth() < target) window->setMaximumWidth(target);
            window->resize(target, window->height());
        }
        const auto positionArea = target > area.width() ? window->screen()->availableGeometry() : area;
        const int x = qBound(positionArea.left(), window->x() - (target - before) / 2,
                             qMax(positionArea.left(), positionArea.right() - window->width() + 1));
        // Some platform plugins retain a synthetic frame offset even with
        // FramelessWindowHint. Keep the content itself inside the screen.
        const int frameOffset = window->geometry().x() - window->x();
        window->move(x - frameOffset, window->y());
        window->setProperty("ffmpegpp.widened", true);
    }
};
}

void installDialogWindowDecorations() {
    if (!qApp || qApp->findChild<QObject*>("dialog_decorations", Qt::FindDirectChildrenOnly)) return;
    auto* filter = new DialogDecorations(qApp);
    filter->setObjectName("dialog_decorations");
    qApp->installEventFilter(filter);
}

} // namespace ffmpegpp::app
