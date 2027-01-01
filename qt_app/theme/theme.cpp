#include "theme.h"
#include "combo_row.h"
#include "motion.h"

#include <QAbstractItemView>
#include <QPushButton>
#include <QToolButton>
#include <QApplication>
#include <QCheckBox>
#include <QColor>
#include <QComboBox>
#include <QFont>
#include <QFontDatabase>
#include <QFocusEvent>
#include <QFrame>
#include <QHelpEvent>
#include <QKeyEvent>
#include <QKeySequence>
#include <QLabel>
#include <QListView>
#include <QMenu>
#include <QPainter>
#include <QPainterPath>
#include <QPalette>
#include <QProxyStyle>
#include <QStyleOption>
#include <QSettings>
#include <QScreen>
#include <QStyleFactory>
#include <QStyledItemDelegate>
#include <QTextLayout>
#include <QToolTip>
#include <algorithm>
#include <cmath>

namespace ffmpegpp::theme {
QHBoxLayout* comboRow(QComboBox* combo, QLabel* label) {
    auto* row = new QHBoxLayout;
    row->setContentsMargins(0, 0, 0, 0);
    row->setSpacing(12);
    label->setTextFormat(Qt::PlainText);
    label->setWordWrap(true);
    label->setBuddy(combo);
    if (combo->accessibleName().isEmpty()) combo->setAccessibleName(label->text());
    // Long labels and options must not push the selector offscreen. Preserve
    // QLabel's height-for-width when changing the horizontal policy.
    auto policy = label->sizePolicy();
    policy.setHorizontalPolicy(QSizePolicy::Ignored);
    policy.setHeightForWidth(true);
    label->setSizePolicy(policy);
    // Allow the field to shrink with a narrow dock. In a wide panel, leave
    // the extra space to the description once the longest option fits.
    combo->setProperty("ffmpegpp.comboRow", true);
    if (!combo->isEditable()) {
        combo->setMinimumContentsLength(0);
        combo->setSizeAdjustPolicy(QComboBox::AdjustToContents);
    }
    combo->setSizePolicy(QSizePolicy::Maximum, QSizePolicy::Fixed);
    combo->setMinimumWidth(80);
    row->addWidget(label, 3);
    row->addWidget(combo, 5);
    return row;
}

QHBoxLayout* comboRow(QComboBox* combo, const QString& title) {
    return comboRow(combo, new QLabel(title, combo->parentWidget()));
}

namespace {
constexpr int fieldInset = 12;
constexpr int trailingIconWidth = 40;
constexpr int fieldHeight = 40;
constexpr int maximumFieldWidth = 264;
constexpr int itemHeight = 32;
constexpr auto pureBlackKey = "ui/pureBlackBackground";

QColor mix(const QColor& a, const QColor& b, double fraction);

// Qt moves the list selection when the pointer moves. Keep a persistent mark
// on the committed value, independent of the temporary hover state.
class ComboRow final : public QStyledItemDelegate {
public:
    explicit ComboRow(QComboBox* combo) : QStyledItemDelegate(combo), combo_(combo) {
        combo_->installEventFilter(this);
    }

    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched != combo_) return QStyledItemDelegate::eventFilter(watched, event);
        if ((event->type() != QEvent::Paint && event->type() != QEvent::ToolTip) ||
            combo_->isEditable() || combo_->itemDelegate() != this) return false;
        const auto text = combo_->currentText();
        const auto icon = combo_->itemIcon(combo_->currentIndex());
        const int iconWidth = icon.isNull() ? 0 : combo_->iconSize().width() + 4;
        const auto metrics = combo_->fontMetrics();
        const int width = combo_->width() - fieldInset - trailingIconWidth - iconWidth - 2;
        if (text.isEmpty() || width <= 0 || metrics.horizontalAdvance(text) <= width) return false;
        if (event->type() == QEvent::ToolTip) {
            if (!combo_->toolTip().isEmpty()) return false;
            QToolTip::showText(static_cast<QHelpEvent*>(event)->globalPos(),
                               QStringLiteral("<span>%1</span>").arg(text.toHtmlEscaped()), combo_);
            return true;
        }
        // QStyleSheetStyle can bypass the proxy's CE_ComboBoxLabel and clip
        // the value. Paint overflowing labels on our own selectors only.
        QStyleOptionComboBox option;
        option.initFrom(combo_);
        if (combo_->view()->isVisible()) option.state |= QStyle::State_On;
        QPainter painter(combo_);
        auto* style = combo_->style();
        style->drawComplexControl(QStyle::CC_ComboBox, &option, &painter, combo_);
        const auto area = [this](int left, int width) {
            return QStyle::visualRect(combo_->layoutDirection(), combo_->rect(), QRect(left, 2, width, combo_->height() - 4));
        };
        if (!icon.isNull()) icon.paint(&painter, area(fieldInset, iconWidth - 4), Qt::AlignCenter,
                                        combo_->isEnabled() ? QIcon::Normal : QIcon::Disabled);
        const auto valueRect = area(fieldInset + iconWidth + 1, width);
        QString display;
        if (valueRect.height() >= metrics.lineSpacing() * 2) {
            QTextLayout layout(text, combo_->font());
            QTextOption wrapping;
            wrapping.setWrapMode(QTextOption::WrapAtWordBoundaryOrAnywhere);
            layout.setTextOption(wrapping);
            layout.beginLayout();
            auto first = layout.createLine();
            first.setLineWidth(width);
            layout.endLayout();
            const int split = first.textLength();
            display = text.left(split).trimmed() + QLatin1Char('\n') +
                      metrics.elidedText(text.mid(split).trimmed(), Qt::ElideRight, width);
        } else display = metrics.elidedText(text, Qt::ElideRight, width);
        style->drawItemText(&painter, valueRect, Qt::AlignLeading | Qt::AlignVCenter, option.palette,
                            combo_->isEnabled(), display, QPalette::ButtonText);
        return true;
    }

    QSize sizeHint(const QStyleOptionViewItem& option, const QModelIndex& index) const override {
        if (separator(index)) return {1, 7};
        auto size = QStyledItemDelegate::sizeHint(option, index);
        size.setWidth(size.width() + 24);
        auto item = option;
        initStyleOption(&item, index);
        // Keep the popup aligned with its field and wrap longer choices.
        const int icon = item.icon.isNull() ? 0 : item.decorationSize.width() + 4;
        const int width = qMax(1, combo_->width() - 8 - 18 - 24 - icon - 4);
        const auto text = item.fontMetrics.boundingRect(QRect(0, 0, width, 100000),
            Qt::TextWordWrap | Qt::TextWrapAnywhere, item.text);
        size.setHeight(qMax(itemHeight, qMax(size.height(), text.height() + 12)));
        return size;
    }

    bool helpEvent(QHelpEvent* event, QAbstractItemView* view, const QStyleOptionViewItem& option,
                   const QModelIndex& index) override {
        if (event->type() == QEvent::ToolTip && !index.data(Qt::ToolTipRole).isValid() &&
            sizeHint(option, index).width() > option.rect.width()) {
            const auto text = QStringLiteral("<span>%1</span>").arg(index.data().toString().toHtmlEscaped());
            QToolTip::showText(event->globalPos(), text, view);
            return true;
        }
        return QStyledItemDelegate::helpEvent(event, view, option, index);
    }

    void paint(QPainter* painter, const QStyleOptionViewItem& option, const QModelIndex& index) const override {
        const auto& p = option.palette;
        const auto r = option.rect;
        if (separator(index)) {
            painter->fillRect(r.left() + 10, r.center().y(), r.width() - 20, 1, p.color(QPalette::Mid));
            return;
        }
        const bool current = index.row() == combo_->currentIndex() && index.parent() == combo_->rootModelIndex();
        const bool enabled = option.state.testFlag(QStyle::State_Enabled);
        const bool hovered = enabled && (option.state.testFlag(QStyle::State_MouseOver) ||
            (!current && option.state.testFlag(QStyle::State_Selected)));
        painter->save();
        painter->setRenderHint(QPainter::Antialiasing);
        if (current || hovered) {
            // Leave a two-pixel gap between state layers without reducing the hit area.
            const auto shape = rowShape(QRectF(r).adjusted(0, 1, 0, -1), index, current);
            if (current) painter->fillPath(shape, p.color(QPalette::Highlight));
            if (hovered) {
                auto layer = p.color(QPalette::Text);
                layer.setAlphaF(.08f);
                painter->fillPath(shape, layer);
            }
        }
        auto content = option;
        content.features |= QStyleOptionViewItem::WrapText;
        content.textElideMode = Qt::ElideNone;
        const bool rtl = option.direction == Qt::RightToLeft;
        content.rect = rtl ? r.adjusted(24, 0, 0, 0) : r.adjusted(0, 0, -24, 0);
        content.state &= ~(QStyle::State_MouseOver | QStyle::State_Selected | QStyle::State_HasFocus);
        if (current) {
            painter->save();
            painter->translate(rtl ? r.left() + 20 : r.right() - 19, QRectF(r).center().y());
            painter->setPen(QPen(p.color(enabled ? QPalette::Link : QPalette::Text), 2,
                                 Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
            painter->drawPolyline(QPolygonF{{-5, 0}, {-1.5, 3.5}, {5.5, -4}});
            painter->restore();
        }
        // Preserve model-provided fonts, icons, alignment and text elision.
        QStyledItemDelegate::paint(painter, content, index);
        painter->restore();
    }
private:
    static bool separator(const QModelIndex& index) {
        return index.data(Qt::AccessibleDescriptionRole).toString() == u"separator";
    }
    static QPainterPath rowShape(const QRectF& rect, const QModelIndex& index, bool current) {
        // Selected rows keep all four large corners. Hovered rows follow their group.
        const auto radius = [&](int row) {
            if (current) return 12.;
            const auto neighbor = index.siblingAtRow(row);
            return !neighbor.isValid() || separator(neighbor) ? 12. : 4.;
        };
        const auto top = radius(index.row() - 1), bottom = radius(index.row() + 1);
        const auto left = rect.left(), right = rect.right(), y = rect.top(), end = rect.bottom();
        QPainterPath path;
        path.moveTo(left + top, y);
        path.lineTo(right - top, y);
        path.quadTo(right, y, right, y + top);
        path.lineTo(right, end - bottom);
        path.quadTo(right, end, right - bottom, end);
        path.lineTo(left + bottom, end);
        path.quadTo(left, end, left, end - bottom);
        path.lineTo(left, y + top);
        path.quadTo(left, y, left + top, y);
        return path;
    }
    QComboBox* combo_;
};

// The popup's own show/hide events cover mouse, keyboard and programmatic
// changes, including dismissals that leave the current item unchanged.
void fitMenuLabels(QMenu* menu) {
    // QStyleSheetStyle can calculate menu geometry without calling the proxy
    // style's CT_MenuItem. Measure the shared columns before the first frame.
    int labels = 0, shortcuts = 0, iconColumn = 0;
    for (auto* action : menu->actions()) {
        if (!action->isVisible() || action->isSeparator()) continue;
        const QFontMetrics metrics(action->font().resolve(menu->font()));
        auto text = action->text();
        text.replace(QStringLiteral("&&"), QString(QChar(0x1f)));
        text.remove('&');
        text.replace(QChar(0x1f), '&');
        const auto parts = text.split('	');
        labels = qMax(labels, metrics.horizontalAdvance(parts.first()));
        const auto shortcut = parts.size() > 1 ? parts.last()
            : action->shortcut().toString(QKeySequence::NativeText);
        shortcuts = qMax(shortcuts, metrics.horizontalAdvance(shortcut));
        if (!action->icon().isNull() || action->isCheckable()) iconColumn = 20;
    }
    if (!menu->property("ffmpegpp.menuMinimumWidth").isValid())
        menu->setProperty("ffmpegpp.menuMinimumWidth", menu->minimumWidth());
    const int required = labels + iconColumn + 44 + 8 + (shortcuts ? shortcuts + 20 : 0);
    const auto screen = menu->screen()->availableGeometry();
    menu->setMinimumWidth(qMin(screen.width(), qMax(menu->property("ffmpegpp.menuMinimumWidth").toInt(), required)));
    menu->adjustSize();
    menu->move(qBound(screen.left(), menu->x(), qMax(screen.left(), screen.right() - menu->width() + 1)), menu->y());
}

class PopupFilter final : public QObject {
public:
    using QObject::QObject;
    bool eventFilter(QObject* watched, QEvent* event) override {
        const auto type = event->type();
        if (type == QEvent::Show || type == QEvent::ActionChanged || type == QEvent::ActionAdded || type == QEvent::ActionRemoved) {
            if (auto* menu = qobject_cast<QMenu*>(watched); menu && (type == QEvent::Show || menu->isVisible()))
                fitMenuLabels(menu);
        }
        if (type == QEvent::Polish || type == QEvent::Show || type == QEvent::Paint) {
            // Restore the icon when a responsive control becomes icon-only.
            auto* button = qobject_cast<QAbstractButton*>(watched);
            auto* tool = qobject_cast<QToolButton*>(watched);
            if (button && (qobject_cast<QPushButton*>(button) || tool) &&
                !button->property("colorSwatch").toBool() && !button->property("retainIcon").toBool()) {
                const bool textButton = !button->text().isEmpty() && (!tool ||
                    tool->toolButtonStyle() == Qt::ToolButtonTextBesideIcon || tool->toolButtonStyle() == Qt::ToolButtonTextUnderIcon ||
                    tool->toolButtonStyle() == Qt::ToolButtonTextOnly);
                if (textButton && !button->icon().isNull()) {
                    button->setProperty("ffmpegpp.textButtonIcon", button->icon());
                    button->setIcon({});
                } else if (!textButton && button->icon().isNull()) {
                    const auto saved = button->property("ffmpegpp.textButtonIcon").value<QIcon>();
                    if (!saved.isNull()) button->setIcon(saved);
                }
            }
        }
        auto* navigation = type == QEvent::MouseButtonPress || type == QEvent::FocusIn || type == QEvent::KeyPress
            ? qobject_cast<QAbstractItemView*>(watched) : nullptr;
        if (!navigation && type == QEvent::MouseButtonPress)
            navigation = qobject_cast<QAbstractItemView*>(watched->parent());
        if (navigation && navigation->property("settingsNavigation").toBool()) {
            const auto setKeyboardFocus = [navigation](bool visible) {
                if (navigation->property("keyboardFocus").toBool() == visible) return;
                navigation->setProperty("keyboardFocus", visible);
                navigation->style()->unpolish(navigation);
                navigation->style()->polish(navigation);
                navigation->viewport()->update();
            };
            if (type == QEvent::KeyPress) setKeyboardFocus(true);
            if (type == QEvent::MouseButtonPress) setKeyboardFocus(false);
            if (type == QEvent::FocusIn) {
                const auto reason = static_cast<QFocusEvent*>(event)->reason();
                setKeyboardFocus(reason == Qt::TabFocusReason || reason == Qt::BacktabFocusReason ||
                                 reason == Qt::ShortcutFocusReason);
            }
        }
        if (type == QEvent::Show || type == QEvent::Hide) {
            auto* popup = qobject_cast<QWidget*>(watched);
            if (!popup || popup->windowType() != Qt::Popup) return false;
            const bool open = type == QEvent::Show;
            if (qobject_cast<QMenu*>(popup)) {
                if (open) reveal(popup);
            } else if (auto* combo = qobject_cast<QComboBox*>(popup->parentWidget())) {
                if (combo->view()->window() != popup) return false;
                if (open) reveal(popup);
                auto* turn = combo->findChild<Motion*>("combo_arrow", Qt::FindDirectChildrenOnly);
                if (!turn) turn = new Motion(combo, "combo_arrow");
                turn->play(turn->valueOr(open ? 0. : 1.), open ? 1. : 0., 160);
            }
            return false;
        }
        if (type != QEvent::Wheel && type != QEvent::ShortcutOverride &&
            type != QEvent::KeyPress && type != QEvent::InputMethod) return false;
        auto* combo = qobject_cast<QComboBox*>(watched);
        if (type == QEvent::Wheel) {
            if (!combo) return false;
            // Qt propagates ignored wheel events to the enclosing scroll area.
            // Wheels sent to the open list's viewport never reach this branch.
            event->ignore();
            return true;
        }
        const bool popup = !combo;
        if (popup) {
            auto* widget = qobject_cast<QWidget*>(watched);
            auto* window = widget ? widget->window() : nullptr;
            if (!window || window->windowType() != Qt::Popup) return false;
            combo = qobject_cast<QComboBox*>(window->parentWidget());
            if (!combo || combo->view()->window() != window) return false;
        }
        if (type == QEvent::InputMethod) {
            if (!popup && combo->isEditable()) return false;
            event->accept(); // Non-editable combos also use IME commits for type-ahead.
            return true;
        }
        auto* key = static_cast<QKeyEvent*>(event);
        const auto code = key->key();
        const bool toggle = code == Qt::Key_F4 ||
            (code == Qt::Key_Down && key->modifiers().testFlag(Qt::AltModifier)) ||
            (code == Qt::Key_Space && (!combo->isEditable() || popup));
        if (toggle) {
            if (type == QEvent::KeyPress && !key->isAutoRepeat()) {
                if (combo->view()->isVisible()) combo->hidePopup();
                else combo->showPopup();
            }
            event->accept();
            return true;
        }
        if (popup) {
            if (type == QEvent::KeyPress && (code == Qt::Key_Tab || code == Qt::Key_Backtab))
                combo->hidePopup();
            return false;
        }
        if (type == QEvent::ShortcutOverride) return false;
        if (combo->isEditable() && code != Qt::Key_Up && code != Qt::Key_Down &&
            code != Qt::Key_PageUp && code != Qt::Key_PageDown) return false;
        // Closed selectors ignore accidental type-ahead and navigation changes.
        if (code == Qt::Key_Up || code == Qt::Key_Down || code == Qt::Key_Home ||
            code == Qt::Key_End || code == Qt::Key_PageUp || code == Qt::Key_PageDown ||
            (!key->text().isEmpty() && key->text().front().isPrint())) {
            event->accept();
            return true;
        }
        return false;
    }
};

// Paint check and mixed states at the device scale with the active palette.
class WorkbenchStyle final : public QProxyStyle {
public:
    WorkbenchStyle() : QProxyStyle(QStyleFactory::create("Fusion")) {}

    int styleHint(StyleHint hint, const QStyleOption* option = nullptr, const QWidget* widget = nullptr,
                  QStyleHintReturn* data = nullptr) const override {
        // Use the list popup on every desktop, including non-editable combos.
        // The platform menu popup replaces the list delegate and ignores the
        // maximum row count, keyboard filter and viewport scroll controls.
        if (hint == SH_ComboBox_Popup || hint == SH_DialogButtonBox_ButtonsHaveIcons) return 0;
        return QProxyStyle::styleHint(hint, option, widget, data);
    }

    QSize sizeFromContents(ContentsType type, const QStyleOption* option, const QSize& contents,
                           const QWidget* widget = nullptr) const override {
        if (type == CT_MenuItem) {
            auto size = QProxyStyle::sizeFromContents(type, option, contents, widget);
            if (const auto* item = qstyleoption_cast<const QStyleOptionMenuItem*>(option);
                item && item->menuItemType != QStyleOptionMenuItem::Separator) {
                const auto parts = item->text.split('\t');
                int textWidth = 0;
                for (const auto& part : parts) textWidth += item->fontMetrics.horizontalAdvance(part);
                if (parts.size() > 1) textWidth += 20;
                // Include the stylesheet's 44-pixel padding and a small gap
                // between the icon column, text and shortcut/submenu arrow.
                size.setWidth(qMax(size.width(), textWidth + qMax(20, item->maxIconWidth) + 48));
            }
            return size;
        }
        if (type != CT_ComboBox) return QProxyStyle::sizeFromContents(type, option, contents, widget);
        const auto* combo = qstyleoption_cast<const QStyleOptionComboBox*>(option);
        // Qt measures the longest option, including its icon, for AdjustToContents.
        int width = contents.width() + fieldInset + trailingIconWidth + 4;
        int height = qMax(fieldHeight, contents.height() + 16);
        if (widget && widget->property("ffmpegpp.comboRow").toBool()) {
            if (combo && combo->editable) width = 248;
            else {
                // Reserve a stable second line for long localized options, even
                // when the selected value changes while the popup is open.
                if (width > maximumFieldWidth) height = qMax(height, widget->fontMetrics().lineSpacing() * 2 + 12);
                width = qBound(168, (width + 7) / 8 * 8, maximumFieldWidth);
            }
        }
        return {width, height};
    }

    QRect subControlRect(ComplexControl control, const QStyleOptionComplex* option,
                         SubControl part, const QWidget* widget = nullptr) const override {
        // Qt chooses above/below and constrains the popup to the active screen.
        // bottomLeft() is inclusive, so add one pixel below for an equal gap.
        if (control == CC_ComboBox && option) {
            const auto& r = option->rect;
            if (part == SC_ComboBoxListBoxPopup) return r.adjusted(0, -4, 0, 5);
            if (part == SC_ComboBoxArrow)
                return visualRect(option->direction, r, r.adjusted(r.width() - trailingIconWidth, 0, 0, 0));
            if (part == SC_ComboBoxEditField)
                return visualRect(option->direction, r, r.adjusted(fieldInset, 2, -trailingIconWidth, -2));
        }
        return QProxyStyle::subControlRect(control, option, part, widget);
    }

    void drawControl(ControlElement element, const QStyleOption* option, QPainter* painter,
                     const QWidget* widget = nullptr) const override {
        const auto* field = qstyleoption_cast<const QStyleOptionComboBox*>(option);
        if (element == CE_ComboBoxLabel && field && !field->editable) {
            // Elide the displayed value only. Keep the full model text for the
            // menu, tooltips, accessibility and subsequent edits.
            auto label = *field;
            auto width = subControlRect(CC_ComboBox, field, SC_ComboBoxEditField, widget).width();
            if (!field->currentIcon.isNull()) width -= field->iconSize.width() + 4;
            label.currentText = field->fontMetrics.elidedText(field->currentText, Qt::ElideRight, qMax(0, width - 2));
            QProxyStyle::drawControl(element, &label, painter, widget);
            return;
        }
        QProxyStyle::drawControl(element, option, painter, widget);
    }

    void drawComplexControl(ComplexControl control, const QStyleOptionComplex* option, QPainter* painter,
                            const QWidget* widget = nullptr) const override {
        if (control != CC_ComboBox) {
            QProxyStyle::drawComplexControl(control, option, painter, widget);
            return;
        }
        const auto& palette = option->palette;
        const bool enabled = option->state.testFlag(State_Enabled);
        const bool open = option->state.testFlag(State_On);
        const auto* turn = widget ? widget->findChild<Motion*>("combo_arrow", Qt::FindDirectChildrenOnly) : nullptr;
        const qreal expanded = turn ? turn->valueOr(open) : open;
        const bool active = enabled && (open || option->state.testFlag(State_HasFocus));
        const auto surface = palette.color(QPalette::Base);
        const auto text = palette.color(QPalette::Active, QPalette::Text);
        const auto primary = palette.color(QPalette::Link);
        auto fill = mix(surface, text, enabled ? (surface.lightness() > 128 ? .062 : .082) : .035);
        auto border = enabled ? mix(surface, text, .105) : fill;
        if (enabled && option->state.testFlag(State_MouseOver))
            fill = mix(palette.color(QPalette::AlternateBase), text, .075);
        if (enabled) fill = mix(fill, palette.color(QPalette::Highlight), expanded);
        if (active) border = primary;
        if (enabled && widget && widget->property("invalid").toBool())
            border = QColor(surface.lightness() > 128 ? "#b3261e" : "#f2b8b5");
        painter->save();
        painter->setRenderHint(QPainter::Antialiasing);
        painter->setBrush(fill);
        painter->setPen(QPen(border, 1));
        painter->drawRoundedRect(QRectF(option->rect).adjusted(.5, .5, -.5, -.5), 12, 12);
        const auto arrow = subControlRect(control, option, SC_ComboBoxArrow, widget);
        painter->translate(QRectF(arrow).center());
        painter->rotate(180. * expanded);
        const auto ink = active ? primary : palette.color(enabled ? QPalette::PlaceholderText : QPalette::Text);
        painter->setPen(QPen(ink, 1.8, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        painter->drawPolyline(QPolygonF{{-4, -2}, {0, 2}, {4, -2}});
        painter->restore();
    }

    void polish(QWidget* widget) override {
        QProxyStyle::polish(widget);
        if (auto* check = qobject_cast<QCheckBox*>(widget);
            check && !check->findChild<Motion*>(QString(), Qt::FindDirectChildrenOnly)) {
            // Custom switches already animate their own indicator.
            auto* mark = new Motion(check, "check_mark");
            connect(check, &QCheckBox::toggled, mark, [mark](bool on) {
                mark->play(mark->valueOr(on ? 0. : 1.), on ? 1. : 0., 150);
            });
        }
        if (auto* combo = qobject_cast<QComboBox*>(widget)) {
            combo->setAttribute(Qt::WA_Hover);
            // Leave custom views/delegates in control of their model data.
            auto* delegate = combo->itemDelegate();
            if (delegate && delegate->inherits("QComboBoxDelegate"))
                combo->setItemDelegate(new ComboRow(combo));
            if (dynamic_cast<ComboRow*>(combo->itemDelegate())) {
                if (auto* list = qobject_cast<QListView*>(combo->view())) {
                    list->setUniformItemSizes(false);
                    list->setWordWrap(true);
                }
                combo->view()->setTextElideMode(Qt::ElideNone);
            }
        }
        // Rounded QSS surfaces still expose the rectangular window backing
        // unless the popup allows transparent corners before its first show.
        if (widget->windowType() == Qt::Popup && (qobject_cast<QMenu*>(widget) ||
            (qobject_cast<QFrame*>(widget) && qobject_cast<QComboBox*>(widget->parentWidget())))) {
            widget->setAttribute(Qt::WA_TranslucentBackground);
            widget->setAttribute(Qt::WA_StyledBackground);
        }
    }

    void drawPrimitive(PrimitiveElement element, const QStyleOption* option, QPainter* painter,
                       const QWidget* widget = nullptr) const override {
        if (element != PE_IndicatorCheckBox) {
            QProxyStyle::drawPrimitive(element, option, painter, widget);
            return;
        }
        const bool enabled = option->state.testFlag(State_Enabled);
        const auto group = enabled ? QPalette::Active : QPalette::Disabled;
        const auto& palette = option->palette;
        const auto center = QRectF(option->rect).center();
        painter->save();
        painter->setRenderHint(QPainter::Antialiasing);
        painter->translate(center);
        const bool partial = option->state.testFlag(State_NoChange);
        const bool marked = partial || option->state.testFlag(State_On);
        const auto* mark = widget ? widget->findChild<Motion*>("check_mark", Qt::FindDirectChildrenOnly) : nullptr;
        const qreal progress = mark && mark->endValue().toBool() == marked ? mark->valueOr(marked) : marked;
        const bool active = enabled && (option->state & (State_MouseOver | State_HasFocus));
        const auto border = active ? palette.color(QPalette::Link) : palette.color(QPalette::Disabled, QPalette::WindowText);
        const auto fill = mix(palette.color(group, QPalette::Base), palette.color(group, QPalette::Highlight), progress);
        const qreal scale = qMin(option->rect.width(), option->rect.height()) / 18.0;
        painter->scale(scale, scale);
        painter->setPen(QPen(active ? border : mix(border, fill, progress), active ? 1.5 : 1.0));
        painter->setBrush(fill);
        painter->drawRoundedRect(QRectF(-8, -8, 16, 16), 4, 4);
        if (progress > 0.) {
            painter->scale(progress, progress);
            painter->setPen(QPen(palette.color(group, QPalette::HighlightedText), 1.8, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
            if (partial) painter->drawLine(QPointF(-4, 0), QPointF(4, 0));
            else painter->drawPolyline(QPolygonF{{-4, 0}, {-1, 3}, {4.5, -3}});
        }
        painter->restore();
    }
};
QColor mix(const QColor& a, const QColor& b, double fraction) {
    auto channel = [fraction](int x, int y) { return qRound(x + (y - x) * fraction); };
    return QColor(channel(a.red(), b.red()), channel(a.green(), b.green()), channel(a.blue(), b.blue()));
}

// Derive desktop tone scales in CIE L*a*b* with the sRGB D65 white point.
// Keep the requested lightness and hue even for saturated or extreme seeds.
// Reducing chroma before conversion avoids clipping individual sRGB channels.
class ToneScale {
public:
    explicit ToneScale(const QColor& seed) {
        const auto linear = [](double v) { return v <= .04045 ? v / 12.92 : std::pow((v + .055) / 1.055, 2.4); };
        const double r = linear(seed.redF()), g = linear(seed.greenF()), b = linear(seed.blueF());
        const auto curve = [](double t) { return t > 216. / 24389 ? std::cbrt(t) : (903.296296 * t + 16.) / 116.; };
        const double x = curve((.4124564*r + .3575761*g + .1804375*b) / .95047);
        const double y = curve(.2126729*r + .7151522*g + .0721750*b);
        const double z = curve((.0193339*r + .1191920*g + .9503041*b) / 1.08883);
        a_ = 500. * (x - y);
        b_ = 200. * (y - z);
        chroma_ = std::hypot(a_, b_);
    }

    QColor tone(double lightness, double maxChroma) const {
        const auto inverse = [](double f) { return f > 6. / 29. ? f*f*f : (116.*f - 16.) / 903.296296; };
        const auto srgb = [](double v) {
            return qRound(255. * (v <= .0031308 ? 12.92*v : 1.055*std::pow(v, 1./2.4) - .055));
        };
        const double fy = (lightness + 16.) / 116.;
        const double y = inverse(fy);
        double lower = 0., upper = chroma_ > 0. ? (std::min)(1., maxChroma / chroma_) : 0.;
        QColor result = QColor::fromRgb(srgb(y), srgb(y), srgb(y));
        for (int step = 0; step < 10; ++step) {
            const double scale = step == 0 ? upper : (lower + upper) / 2.;
            const double x = .95047 * inverse(fy + a_*scale / 500.);
            const double z = 1.08883 * inverse(fy - b_*scale / 200.);
            const double r = 3.2404542*x - 1.5371385*y - .4985314*z;
            const double g = -.9692660*x + 1.8760108*y + .0415560*z;
            const double b = .0556434*x - .2040259*y + 1.0572252*z;
            if (r < 0. || r > 1. || g < 0. || g > 1. || b < 0. || b > 1.) {
                upper = scale;
                continue;
            }
            result = QColor::fromRgb(srgb(r), srgb(g), srgb(b));
            if (step == 0) break;
            lower = scale;
        }
        return result;
    }
private:
    double a_, b_, chroma_;
};

QColor storedColor(QSettings& settings, const char* key) {
    const auto raw = settings.value(QLatin1String(key)).toString();
    if (raw.size() != 7 || !raw.startsWith('#')) return {};
    return QColor::fromString(raw);
}
} // namespace

QColor monetSeed(QStringView source) {
    if (source == u"blue") return QColor("#1a73e8");
    if (source == u"jade") return QColor("#008675");
    if (source == u"violet") return QColor("#7650c8");
    if (source == u"amber") return QColor("#b56300");
    if (!qApp) return QColor("#1a73e8");
    // Captured once, before installing our proxy style and palette. Reading
    // the running application's Accent on each apply would feed it back in.
    static const auto system = [] {
        const auto accent = QGuiApplication::palette().color(QPalette::Active, QPalette::Accent);
        return accent.isValid() && accent.alpha() == 255 ? accent : QColor("#1a73e8");
    }();
    return system;
}

MaterialSeeds pluginSeeds() {
    QSettings settings;
    return {storedColor(settings, primaryKey), storedColor(settings, secondaryKey),
            settings.value(QLatin1String(useColorsKey), true).toBool(),
            monetSeed(settings.value(QLatin1String(sourceKey)).toString())};
}

MaterialSeeds duotoneSeeds() {
    QSettings settings;
    const auto primary = storedColor(settings, duotonePrimaryKey);
    const auto secondary = storedColor(settings, duotoneSecondaryKey);
    return {primary.isValid() ? primary : monetSeed(u"blue"),
            secondary.isValid() ? secondary : monetSeed(u"jade")};
}

MaterialSeeds savedSeeds() {
    return QSettings().value(duotoneEnabledKey, false).toBool() ? duotoneSeeds() : pluginSeeds();
}

bool saveAppearanceSettings(QVariantMap changes) {
    QSettings settings;
    if (settings.status() != QSettings::NoError) return false;
    // Keep ui/theme readable by earlier builds. A separate preference remembers
    // the dark background across a switch to light, including legacy black users.
    if (changes.contains(settingsKey) && !changes.contains(pureBlackKey)) {
        const auto mode = modeFromId(changes.value(settingsKey).toString());
        changes.insert(pureBlackKey, (mode == Mode::light ? preferredDarkMode() : mode) == Mode::black);
    }
    const auto write = [&settings](const QVariantMap& values) {
        for (auto it = values.cbegin(); it != values.cend(); ++it) {
            if (it.value().isValid()) settings.setValue(it.key(), it.value());
            else settings.remove(it.key());
        }
        settings.sync();
    };
    QVariantMap previous;
    for (auto it = changes.cbegin(); it != changes.cend(); ++it) previous.insert(it.key(), settings.value(it.key()));
    write(changes);
    if (settings.status() == QSettings::NoError) return true;
    write(previous);
    return false;
}

MonetPalette monetPalette(Mode mode, const MaterialSeeds& seeds) {
    const bool light = mode == Mode::light;
    const bool black = mode == Mode::black;
    const ToneScale primary(seeds.activePrimary());
    const auto supportingSeed = seeds.activeSecondary();
    const ToneScale secondary = supportingSeed.isValid() ? ToneScale(supportingSeed) : primary;
    MonetPalette colors;
    // The workspace stays neutral. Cards and menus retain their seed tint.
    colors.page = light ? QColor(Qt::white) : black ? QColor(Qt::black) : QColor("#1c1c1e");
    colors.surface = primary.tone(light ? 96 : black ? 6 : 17, 3);
    colors.raised = primary.tone(light ? 92 : black ? 14 : 23, 6);
    colors.text = primary.tone(light ? 12 : 91, 3);
    colors.muted = primary.tone(light ? 30 : 79, 6);
    colors.outline = primary.tone(light ? 79 : black ? 28 : 35, 7);
    // Filled controls keep white text in every mode. Foreground accents and
    // selected rows adapt independently to their surrounding surfaces.
    colors.accent = primary.tone(light ? 40 : 46, 60);
    colors.accentHover = primary.tone(light ? 34 : 39, 60);
    colors.focus = primary.tone(light ? 36 : 80, 60);
    colors.selection = secondary.tone(light ? 90 : black ? 21 : 26, 24);
    colors.supporting = secondary.tone(light ? 40 : 76, supportingSeed.isValid() ? 52 : 18);
    return colors;
}

MonetPalette styledPalette(Mode mode, const MaterialSeeds& seeds, const QVariantMap& values) {
    auto tones = monetPalette(mode, seeds);
    if (values.isEmpty() || (values.contains("dark_mode") && values.value("dark_mode").toBool() == (mode == Mode::light))) return tones;
    const auto color = [&](const char* key, QColor base) {
        const auto value = QColor::fromString(values.value(key).toString());
        return value.isValid() && value.alpha() == 255 ? value : base;
    };
    const auto luminance = [](QColor c) {
        const auto linear = [](double v) { return v <= .04045 ? v / 12.92 : std::pow((v+.055)/1.055, 2.4); };
        return .2126*linear(c.redF()) + .7152*linear(c.greenF()) + .0722*linear(c.blueF()) + .05;
    };
    const auto readable = [&](QColor ink, QColor paper) {
        const double a = luminance(ink), b = luminance(paper);
        if (qMax(a,b) / qMin(a,b) >= 4.5) return ink;
        return QColor(b > .229 ? Qt::black : Qt::white);
    };
    if (mode != Mode::black) tones.page = color("page_color", tones.page);
    tones.surface = color("surface_color", tones.surface);
    tones.raised = color("raised_color", tones.raised);
    tones.text = readable(color("text_color", tones.text), tones.surface);
    tones.muted = readable(color("muted_color", tones.muted), tones.surface);
    tones.focus = readable(color("focus_color", tones.focus), tones.surface);
    tones.outline = color("outline_color", tones.outline);
    tones.selection = color("selection_color", tones.selection);
    if (values.contains("accent_color")) {
        tones.accent = color("accent_color", tones.accent);
        while (luminance(tones.accent) > 1.05/4.5) tones.accent = tones.accent.darker(110);
        tones.accentHover = tones.accent.darker(112);
    }
    return tones;
}

Mode savedMode() {
    return modeFromId(QSettings().value(QLatin1String(settingsKey)).toString());
}

Mode preferredDarkMode() {
    const auto mode = savedMode();
    if (mode != Mode::light) return mode;
    return QSettings().value(QLatin1String(pureBlackKey), false).toBool() ? Mode::black : Mode::gray;
}

void apply(QApplication& application, Mode mode) {
    apply(application, mode, savedSeeds());
}

void apply(QApplication& application, Mode mode, const MaterialSeeds& colors) {
    constexpr auto currentMode = "ffmpegpp.uiTheme";
    const auto previous = application.property(currentMode);
    // Capture the platform accent even when starting with a built-in source.
    if (!previous.isValid()) (void)monetSeed(u"system");
    const auto secondary = colors.activeSecondary();
    const QStringList seeds{colors.activePrimary().name(), secondary.isValid() ? secondary.name() : QString()};
    const auto overrides = QSettings().value(appearanceKey).toMap();
    if (previous.toString() == modeId(mode) && application.property("ffmpegpp.uiSeeds").toStringList() == seeds &&
        application.property("ffmpegpp.uiOverrides").toMap() == overrides) return;
    if (!previous.isValid()) {
        application.installEventFilter(new PopupFilter(&application));
        application.setStyle(new WorkbenchStyle);
        // Avoid a second platform animation on top of the custom scale effect.
        application.setEffectEnabled(Qt::UI_AnimateMenu, false);
        application.setEffectEnabled(Qt::UI_FadeMenu, false);
        application.setEffectEnabled(Qt::UI_AnimateCombo, false);
        auto font = application.font();
        font.setPointSizeF((std::max)(11.0, font.pointSizeF()));
        font.setStyleStrategy(QFont::PreferAntialias);
        application.setProperty("ffmpegpp.baseFont", font);
    }
    auto font = application.property("ffmpegpp.baseFont").value<QFont>();
    if (overrides.contains("font_size")) font.setPointSizeF(qBound(12., overrides.value("font_size").toDouble(), 24.) * .75);
    if (overrides.contains("font_weight_index")) font.setWeight(QFont::Weight(300+100*qBound(0,overrides.value("font_weight_index").toInt(),4)));
    const auto family = overrides.value("font_family").toString();
    if (family == "monospace") font.setFamily(QFontDatabase::systemFont(QFontDatabase::FixedFont).family());
    else if (family == "serif" || family == "sans-serif" || QFontDatabase::families().contains(family)) font.setFamily(family);
    if (font != application.font()) application.setFont(font);
    const bool light = mode == Mode::light;
    const auto [page, surface, raised, text, muted, outline, accent, accentHover, focus, selected, supporting]
        = styledPalette(mode, colors, overrides);
    const QColor error(light ? "#b3261e" : "#f2b8b5");
    const QColor hover = mix(raised, text, .075);
    const QColor disabled = mix(surface, text, .49);
    QPalette palette;
    palette.setColor(QPalette::Window, page);
    palette.setColor(QPalette::Base, surface);
    palette.setColor(QPalette::AlternateBase, raised);
    palette.setColor(QPalette::WindowText, text);
    palette.setColor(QPalette::Text, text);
    palette.setColor(QPalette::Button, raised);
    palette.setColor(QPalette::ButtonText, text);
    palette.setColor(QPalette::BrightText, Qt::white);
    palette.setColor(QPalette::ToolTipBase, raised);
    palette.setColor(QPalette::ToolTipText, text);
    palette.setColor(QPalette::PlaceholderText, muted);
    palette.setColor(QPalette::Highlight, accent);
    palette.setColor(QPalette::HighlightedText, Qt::white);
    palette.setColor(QPalette::Mid, outline);
    palette.setColor(QPalette::Accent, accent);
    palette.setColor(QPalette::Link, focus);
    palette.setColor(QPalette::LinkVisited, supporting);
    palette.setColor(QPalette::Dark, page);
    palette.setColor(QPalette::Light, outline);
    for (const auto role : {QPalette::WindowText, QPalette::Text, QPalette::ButtonText})
        palette.setColor(QPalette::Disabled, role, disabled);
    palette.setColor(QPalette::Disabled, QPalette::Highlight, outline);
    application.setPalette(palette);
    auto style = QStringLiteral(R"QSS(
QMainWindow, QDialog { background: @page; }
QDialog#monet_picker { background: @surface; }
QWidget[role="surface"] { background: @surface; border: none; border-radius: 16px; }
QLabel { background: transparent; }
QLabel#status_result_summary { border: 1px solid transparent; }
QLabel#status_result_summary:focus { border-color: @focus; }
QLabel[role="muted"], QLabel#page_description, QLabel#panel_description, QLabel#ai_behavior_description, QLabel#panel_empty_state { color: @muted; }
QLabel[role="error"] { color: @error; }
QLabel[role="heading"] { font-weight: 600; }
QLabel[role="secondary"], QLabel#panel_heading { font-weight: 600; }
QLabel#panel_heading, QLabel#ai_heading { font-size: 13pt; font-weight: 600; }
QLabel[settingsCardTitle="true"] { color: @muted; font-size: 11pt; font-weight: 600; }
QLabel#page_heading { font-size: 18pt; font-weight: 600; }
QLabel#editor_title { font-size: 15pt; font-weight: 600; }
QLabel#brand_name { font-size: 13pt; font-weight: 600; }
QLabel#editor_document, QLabel#editor_window_landing_message { color: @muted; }
QLabel#navigation_section_label { font-size: 10pt; font-weight: 600; }
QFrame#navigation_divider { background: @rim; border: 0; }
QFrame#project_media_drop, QFrame#task_queue_empty_state, QWidget#editor_window_landing {
    background: @surface; border: none; border-radius: 16px;
}
QFrame#project_media_drop, QListWidget#project_media_list { background: transparent; border: none; padding: 0; }
QFrame#project_media_drop[dragActive="true"], QListWidget#project_media_list[dragActive="true"] {
    border: 1px solid @focus; background: @selected;
}
QLabel#project_media_empty, QLabel#task_queue_empty { font-size: 14pt; font-weight: 600; }
QLabel#project_media_status, QLabel#task_queue_selection_summary, QLabel#editor_hint { font-size: 10pt; }
QStatusBar, QStatusBar QLabel, QStatusBar QToolButton { color: @muted; font-size: 9pt; }
QLabel#zoom_status { padding: 3px; }
QHeaderView::section { background: @raised; color: @muted; font-weight: 600; border: 0; border-bottom: 1px solid @rim; padding: 6px 9px; }
QTableView { gridline-color: @rim; }
QListWidget#project_media_list::item { padding: 0; background: transparent; }
QLabel#editor_graph_summary, QLabel#navigation_footer { color: @muted; font-size: 10pt; }
QWidget#navigation_pane, QWidget#settings_sidebar { background: @surface; border: none; border-top-right-radius: 20px; border-bottom-right-radius: 20px; margin: 6px 0; }
QListWidget#main_navigation, QListWidget#settings_categories { background: transparent; border: 0; outline: 0; padding: 0; }
QListWidget#main_navigation::item, QListWidget#settings_categories::item { padding: 6px 8px; margin: 2px 0; border: 1px solid transparent; border-radius: 16px; }
QListWidget#main_navigation::item:hover, QListWidget#settings_categories::item:hover { background: @raised; }
QListWidget#main_navigation::item:selected { background: @selected; color: @focus; border: 1px solid transparent; border-radius: 16px; font-weight: 600; }
QListWidget#settings_categories::item:selected { background: @settingsSelected; color: @text; border: 1px solid transparent; border-radius: 16px; font-weight: 600; }
QListWidget#main_navigation::item:focus { border: 1px solid @focus; border-radius: 16px; }
QListWidget#settings_categories::item:focus { border: 1px solid transparent; border-radius: 16px; }
QListWidget#settings_categories[keyboardFocus="true"]::item:focus { border-color: @focus; }
QPushButton#settings_sidebar_collapse { background: transparent; border: 1px solid transparent; border-radius: 16px; padding: 0 10px; min-height: 0; text-align: left; }
QPushButton#settings_sidebar_collapse[collapsed="true"] { padding: 0; text-align: center; }
QPushButton#settings_sidebar_collapse:hover { background: @raised; }
QPushButton#settings_sidebar_collapse:focus { border-color: @focus; }
QMenuBar { background: @surface; color: @text; padding: 3px 8px; border: none; }
QMenuBar::item { background: transparent; padding: 5px 10px; border: none; border-radius: 14px; }
QMenuBar::item:selected { background: @menuHover; }
QMenuBar::item:pressed { background: @selected; color: @focus; }
QMenuBar#window_bar { padding: 0; }
QMenuBar#window_bar::item { padding: 3px 8px; margin: 2px 0; border-radius: 12px; }
QMenuBar#window_bar::item:selected { background: @menuHover; }
QMenuBar#window_bar::item:pressed { background: @selected; color: @focus; }
QMenuBar#window_bar QToolButton {
    padding: 0; min-height: 0; border: 1px solid transparent; border-radius: 0; background: transparent;
}
QMenuBar#window_bar QToolButton:hover { background: @buttonHover; }
QMenuBar#window_bar QToolButton:pressed { background: @selected; }
QMenuBar#window_bar QToolButton[routeTab="true"], QMenuBar#window_bar QToolButton#shell_back,
QMenuBar#window_bar QToolButton#window_back, QMenuBar#window_bar QToolButton#window_settings {
    margin: 2px; min-height: 0; border-radius: 12px;
}
QMenuBar#window_bar QToolButton[routeTab="true"] { padding: 0 12px; }
QMenuBar#window_bar QToolButton[routeTab="true"]:checked { color: @focus; background: @selected; font-weight: 600; }
QMenuBar#window_bar QToolButton:focus { border-color: @focus; }
QMenuBar#window_bar QToolButton#window_close:hover { background: #c42b35; }
QMenuBar#window_bar QToolButton#window_close:pressed { background: #a81e2b; }
QMenuBar#window_bar[compactCaption="true"] { padding: 0; margin: 0; font-size: 13px; }
QMenuBar#window_bar[compactCaption="true"] QToolButton { margin: 0; padding: 0; min-height: 0; border: none; border-radius: 0; }
QLineEdit#settings_search, QMenuBar#window_bar QLineEdit#extensionSearchField { min-height: 0; padding: 2px 12px; border-radius: 14px; }
QFrame#window_controls_divider { background: @outline; border: 0; }
QMenu { background: @popup; color: @text; border: none; border-radius: 16px; padding: 4px; }
QMenu::item { background: transparent; padding: 6px 26px 6px 18px; margin: 0; border: none; border-radius: 10px; }
QMenu::item:selected { background: @menuHover; color: @text; border-radius: 12px; }
QMenu::item:checked { background: @selected; color: @focus; border-radius: 12px; }
QMenu::item:checked:selected { background: @menuSelectedHover; color: @text; }
QMenu::item:disabled { color: @disabled; }
QMenu::icon { margin-left: 16px; }
QMenu::indicator { left: 10px; width: 18px; height: 18px; }
QMenu::right-arrow { right: 9px; width: 18px; height: 18px; }
QMenu::separator { height: 1px; background: @rim; margin: 3px 12px; }
QToolBar { background: @surface; border: 0; border-bottom: 1px solid @rim; spacing: 4px; padding: 5px 8px; }
QToolBar::separator { width: 1px; background: @rim; margin: 6px; }
QPushButton, QToolButton { background: @raised; color: @text; border: 1px solid transparent; border-radius: 16px; min-height: 22px; padding: 5px 14px; }
QToolButton { padding: 5px; border-radius: 14px; }
QToolBar QToolButton { background: transparent; border-color: transparent; border-radius: 14px; }
QToolBar#main_toolbar QToolButton { min-width: 22px; max-width: 22px; min-height: 22px; max-height: 22px; border-radius: 17px; }
QToolBar QToolButton:hover { background: @buttonHover; }
QToolBar QToolButton:checked { background: @selected; border-color: transparent; }
QToolBar QToolButton:focus { border-color: @focus; }
QToolBar QToolButton:disabled { background: transparent; border-color: transparent; }
QPushButton#navigation_collapse_button { background: transparent; border-color: transparent; color: @muted; }
QPushButton#navigation_collapse_button:hover { background: @raised; color: @text; }
QPushButton#navigation_collapse_button:focus { border-color: @focus; }
QPushButton:hover, QToolButton:hover { background: @buttonHover; border-color: transparent; }
QPushButton:checked, QToolButton:checked { background: @selected; color: @focus; border-color: transparent; }
QPushButton:checked:hover, QToolButton:checked:hover { background: @installHover; color: @text; }
QPushButton:pressed, QToolButton:pressed { background: @press; color: @text; border-color: transparent; }
QPushButton:focus, QToolButton:focus { border-color: @focus; }
QPushButton[mediaTool="true"] { padding: 4px; border-radius: 18px; }
QPushButton#library_favorite { min-height: 0; padding: 0; border-radius: 17px; }
QPushButton#project_media_import, QPushButton#project_media_import:hover, QPushButton#project_media_import:pressed, QPushButton#project_media_import:focus { background: transparent; border: none; padding: 0; }
QDialogButtonBox QPushButton { background: transparent; color: @focus; }
QDialogButtonBox QPushButton:hover { background: @menuHover; }
QDialogButtonBox QPushButton:pressed { background: @selected; }
QDialogButtonBox QPushButton:disabled { background: transparent; color: @disabled; }
QPushButton[role="primary"] { background: @accent; border-color: @accent; color: white; }
QPushButton[role="primary"]:hover { background: @hover; border-color: @hover; }
QPushButton[role="primary"]:pressed { background: @primaryPress; border-color: @primaryPress; }
QPushButton[role="primary"]:focus { border-color: white; }
QPushButton[role="primary"]:disabled { background: @disabledSurface; border-color: transparent; color: @disabled; }
QPushButton:disabled, QToolButton:disabled { background: @disabledSurface; border-color: transparent; color: @disabled; }
QLineEdit, QAbstractSpinBox, QPlainTextEdit, QTextEdit { background: @well; color: @text; border: 1px solid transparent; border-radius: 10px; padding: 6px 12px; selection-background-color: @accent; selection-color: white; }
QLineEdit, QAbstractSpinBox { min-height: 24px; }
/* QLineEdit positions embedded search and clear buttons using its own icon metrics. */
QLineEdit QToolButton { min-height: 0; padding: 0; border: none; background: transparent; }
QLineEdit QToolButton:hover, QLineEdit QToolButton:pressed, QLineEdit QToolButton:focus { background: transparent; border: none; }
QLineEdit:focus, QAbstractSpinBox:focus, QPlainTextEdit:focus, QTextEdit:focus { border-color: @focus; }
QLineEdit:disabled, QAbstractSpinBox:disabled, QPlainTextEdit:disabled, QTextEdit:disabled { background: @disabledSurface; border-color: transparent; color: @disabled; }
QWidget[invalid="true"] { border-color: @error; }
QLineEdit#home_search { min-height: 0; padding: 1px 10px; border-radius: 14px; font-size: 10pt; }
QLineEdit#home_search QToolButton { min-height: 0; padding: 0; border: 0; background: transparent; }
QListWidget#home_search_results { background: @popup; border: none; border-radius: 16px; padding: 4px; outline: none; }
QAbstractSpinBox:enabled:hover { background: @buttonHover; }
QComboBox { selection-background-color: @selected; selection-color: @text; }
QComboBox > QLineEdit, QAbstractSpinBox > QLineEdit { background: transparent; border: none; padding: 0; min-height: 0; }
QComboBox > QFrame { background: transparent; border: none; padding: 0; }
QComboBox QAbstractItemView, QComboBox QAbstractItemView:focus { background: @popup; color: @text; border: none; border-radius: 16px; selection-background-color: @selected; selection-color: @text; padding: 4px; outline: 0; }
QComboBox QAbstractItemView::item { background: transparent; padding: 3px 9px; border: none; border-radius: 10px; }
QComboBox QAbstractItemView::item:hover { background: @menuHover; }
QComboBox QAbstractItemView::item:selected { background: @selected; color: @text; border-radius: 12px; }
QAbstractItemView { background: @surface; alternate-background-color: @stripe; color: @text; border: 1px solid transparent; border-radius: 12px; selection-background-color: @selected; selection-color: @text; }
QAbstractItemView:focus { border-color: @focus; }
QAbstractItemView::item { padding: 5px 10px; }
QAbstractItemView::item:hover { background: @raised; }
QListView::item { border-radius: 10px; }
QListView::item:selected { background: @selected; color: @text; }
QListView::item:selected:hover { background: @installHover; }
QTableView::item:selected, QTreeView::item:selected { background: @selected; color: @text; }
QCheckBox, QRadioButton { spacing: 9px; padding: 5px 0; }
QCheckBox::indicator { width: 18px; height: 18px; }
QRadioButton::indicator { width: 18px; height: 18px; }
QCheckBox:focus, QRadioButton:focus { color: @focus; }
QCheckBox:disabled, QRadioButton:disabled { color: @disabled; }
QTabWidget::pane { border: none; border-radius: 12px; background: transparent; }
QTabBar::tab { background: @surface; color: @muted; padding: 6px 12px; margin: 3px 2px; border: 1px solid transparent; border-radius: 14px; }
QTabBar::tab:hover { background: @buttonHover; color: @text; }
QTabBar::tab:selected { color: @focus; background: @selected; }
QTabBar::tab:selected:focus { border-color: @focus; }
QTabBar::tab:disabled { color: @disabled; }
QGroupBox { background: @group; border: none; border-radius: 14px; margin-top: 4px; padding: 2em 12px 12px; }
QGroupBox::title { subcontrol-origin: padding; subcontrol-position: top left; left: 12px; top: 10px; padding: 0 3px; color: @focus; font-weight: 600; }
QFrame#extensionCard { background: @surface; border: none; border-radius: 16px; }
QFrame#extensionRail { background: @surface; border: none; border-radius: 22px; }
QWidget#extensionSelection { background: @selected; border: none; border-radius: 18px; }
QFrame#extensionRail QToolButton:checked { background: transparent; }
QFrame#extensionRail QToolButton:checked:hover { background: @menuHover; }
QToolButton[extensionAction="true"] { background: transparent; border: 1px solid transparent; padding: 0; min-height: 34px; max-height: 34px; border-radius: 18px; }
QToolButton[extensionAction="true"]:hover { background: @raised; }
QToolButton[extensionAction="true"]:checked, QToolButton[extensionAction="true"]:pressed { background: @selected; }
QToolButton[extensionAction="true"]:focus { border-color: @focus; }
QToolButton#extensionRequestLogs { min-height: 0; max-height: 28px; border-radius: 14px; }
QToolButton#extensionInstallModule:enabled { background: @selected; }
QToolButton#extensionInstallModule:hover { background: @installHover; }
QLabel#extensionVersion { background: @raised; color: @muted; font-size: 11px; font-weight: 500; border: none; border-radius: 8px; padding: 2px 7px; }
QLabel#extensionFallbackIcon { background: @raised; border-radius: 12px; }
QLabel#extensionOrigin, QLabel#extensionStatus { color: @muted; font-size: 9pt; }
QLabel#extensionSummary { color: @muted; font-size: 10pt; }
QLabel#extensionTitle { font-size: 12pt; font-weight: 600; }
QLabel#extensionHeading { font-size: 15pt; font-weight: 600; }
QLabel#extensionCount { color: @muted; font-size: 10pt; }
QScrollArea { border: 0; background: transparent; }
QScrollBar:vertical { background: transparent; width: 10px; margin: 2px; border: none; }
QScrollBar:horizontal { background: transparent; height: 10px; margin: 2px; border: none; }
QScrollBar::handle:vertical { background: @thumb; border-radius: 3px; min-height: 28px; }
QScrollBar::handle:horizontal { background: @thumb; border-radius: 3px; min-width: 28px; }
QScrollBar::handle:hover { background: @muted; }
QScrollBar::handle:pressed { background: @focus; }
QScrollBar::add-line, QScrollBar::sub-line { width: 0; height: 0; }
QScrollBar::add-page, QScrollBar::sub-page { background: transparent; }
QSlider { min-height: 20px; min-width: 20px; border: 1px solid transparent; border-radius: 10px; }
QSlider:focus { border-color: @focus; }
QSlider::groove:horizontal { height: 6px; background: @track; border: none; border-radius: 3px; }
QSlider::sub-page:horizontal { background: @accent; border-radius: 3px; }
QSlider::handle:horizontal { background: @focus; border: 1px solid @focus; width: 5px; margin: -7px 0; border-radius: 3px; }
QSlider::groove:vertical { width: 6px; background: @track; border: none; border-radius: 3px; }
QSlider::add-page:vertical { background: @accent; border-radius: 3px; }
QSlider::handle:vertical { background: @focus; border: 1px solid @focus; height: 5px; margin: 0 -7px; border-radius: 3px; }
QSlider::handle:hover, QSlider::handle:pressed { background: @accent; border-color: @accent; }
QSlider::handle:disabled { background: @disabled; border-color: @disabled; }
QProgressBar { background: @track; color: @text; border: none; border-radius: 3px; text-align: center; }
QProgressBar::chunk { background: @accent; border: none; border-radius: 3px; }
QDockWidget { color: @text; background: @surface; }
QDockWidget::title { background: @surface; padding: 10px 12px; border-bottom: 1px solid @rim; }
QMainWindow::separator { background: @rim; width: 4px; height: 4px; }
QMainWindow::separator:hover { background: @accent; }
QStatusBar { background: @surface; color: @muted; border-top: 1px solid @rim; padding: 0; }
QStatusBar::item { border: 0; }
QStatusBar QLabel { padding: 3px; }
QStatusBar QToolButton { min-height: 0; padding: 3px; border-radius: 10px; }
QToolTip { background: @text; color: @surface; border: none; border-radius: 8px; padding: 7px 12px; }
)QSS");
    const auto rim = mix(surface, text, .105);
    const auto well = mix(surface, text, light ? .062 : .082);
    // Keep menus distinct from both the page and cards on desktops without
    // compositor shadows. A tinted layer avoids a hard outline.
    const auto popup = mix(raised, text, light ? .038 : .035);
    style.replace("@rim", rim.name()).replace("@well", well.name())
         .replace("@settingsSelected", mix(surface, selected, .50).name())
         .replace("@thumb", mix(surface, muted, .50).name()).replace("@track", mix(surface, focus, .18).name())
         .replace("@menuSelectedHover", mix(selected, text, .08).name())
         .replace("@menuHover", mix(popup, text, .08).name()).replace("@press", mix(raised, focus, .18).name())
         .replace("@primaryPress", mix(accentHover, Qt::black, .10).name())
         .replace("@stripe", mix(surface, text, .032).name()).replace("@group", mix(surface, text, .025).name())
         .replace("@popup", popup.name()).replace("@disabledSurface", mix(surface, text, .035).name())
         .replace("@installHover", mix(selected, focus, .14).name());
    style.replace("@page", page.name()).replace("@surface", surface.name()).replace("@raised", raised.name())
         .replace("@text", text.name()).replace("@muted", muted.name()).replace("@outline", outline.name())
         .replace("@hover", accentHover.name()).replace("@accent", accent.name())
         .replace("@focus", focus.name()).replace("@error", error.name());
    style.replace("@selected", selected.name()).replace("@buttonHover", hover.name())
         .replace("@disabled", disabled.name());
    if (overrides.contains("card_radius")) {
        const auto radius = qBound(0, overrides.value("card_radius").toInt(), 32);
        style += QStringLiteral("QWidget[role=\"surface\"], QFrame#extensionCard, QGroupBox, QFrame#task_queue_empty_state, QWidget#editor_window_landing { border-radius: %1px; }").arg(radius);
    }
    if (overrides.contains("control_radius")) {
        const auto radius = qBound(0, overrides.value("control_radius").toInt(), 32);
        style += QStringLiteral("QPushButton, QLineEdit, QAbstractSpinBox, QTabBar::tab, QMenu::item, QComboBox QAbstractItemView::item { border-radius: %1px; }").arg(qMin(radius,16));
    }
    application.setProperty("ffmpegpp.uiOverrides", overrides);
    application.setStyleSheet(style);
    application.setProperty("ffmpegpp.uiSeeds", seeds);
    application.setProperty(currentMode, modeId(mode));
}
}
