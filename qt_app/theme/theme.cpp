#include "theme.h"

#include <QAbstractItemView>
#include <QApplication>
#include <QColor>
#include <QComboBox>
#include <QFont>
#include <QKeyEvent>
#include <QKeySequence>
#include <QPainter>
#include <QPalette>
#include <QProxyStyle>
#include <QStyleOption>
#include <QSettings>
#include <QStyleFactory>
#include <algorithm>

namespace ffmpegpp::theme {
namespace {
// Filter the combo and its own popup only. Menus, search suggestions and
// independent list views keep their normal keyboard navigation.
class ComboInputFilter final : public QObject {
public:
    using QObject::QObject;
    bool eventFilter(QObject* watched, QEvent* event) override {
        const auto type = event->type();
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
        // An open combo commits Return, F4 and Alt+Down during ShortcutOverride,
        // before the key press reaches the list. Keep other app shortcuts intact.
        if (!popup && type == QEvent::ShortcutOverride) return false;
        auto* key = static_cast<QKeyEvent*>(event);
        const auto code = key->key();
        if (code == Qt::Key_Escape || key->matches(QKeySequence::Cancel)) return false;
        if (code == Qt::Key_Tab || code == Qt::Key_Backtab) {
            if (!popup || type != QEvent::KeyPress) return false;
            combo->hidePopup();
        } else if (code != Qt::Key_Up && code != Qt::Key_Down && code != Qt::Key_PageUp &&
                   code != Qt::Key_PageDown && code != Qt::Key_F4 && code != Qt::Key_Select &&
                   code != Qt::Key_Enter && code != Qt::Key_Return) {
            if (!popup && combo->isEditable()) return false;
            if (code != Qt::Key_Home && code != Qt::Key_End && code != Qt::Key_Left &&
                code != Qt::Key_Right && code != Qt::Key_Space &&
                (key->text().isEmpty() || !key->text().front().isPrint())) return false;
        }
        event->accept();
        return true;
    }
};

// Paint check and mixed states at the device scale with the active palette.
class WorkbenchStyle final : public QProxyStyle {
public:
    WorkbenchStyle() : QProxyStyle(QStyleFactory::create("Fusion")) {}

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
        const bool active = enabled && (option->state & (State_MouseOver | State_HasFocus));
        const auto border = active ? palette.color(QPalette::Link) : palette.color(QPalette::Disabled, QPalette::WindowText);
        const auto fill = palette.color(group, marked ? QPalette::Highlight : QPalette::Base);
        const qreal scale = qMin(option->rect.width(), option->rect.height()) / 18.0;
        painter->scale(scale, scale);
        painter->setPen(QPen(marked && !active ? fill : border, active ? 1.5 : 1.0));
        painter->setBrush(fill);
        painter->drawRoundedRect(QRectF(-8, -8, 16, 16), 4, 4);
        if (marked) {
            painter->setPen(QPen(palette.color(group, QPalette::HighlightedText), 1.8, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
            if (partial) painter->drawLine(QPointF(-4, 0), QPointF(4, 0));
            else painter->drawPolyline(QPolygonF{{-4, 0}, {-1, 3}, {4.5, -3}});
        }
        painter->restore();
    }
};
} // namespace

Mode savedMode() {
    return modeFromId(QSettings().value(QLatin1String(settingsKey)).toString());
}

void apply(QApplication& application, Mode mode) {
    constexpr auto currentMode = "ffmpegpp.uiTheme";
    const auto previous = application.property(currentMode);
    if (previous.toString() == modeId(mode)) return;
    if (!previous.isValid()) {
        application.installEventFilter(new ComboInputFilter(&application));
        application.setStyle(new WorkbenchStyle);
        auto font = application.font();
        font.setPointSizeF((std::max)(11.0, font.pointSizeF()));
        font.setStyleStrategy(QFont::PreferAntialias);
        application.setFont(font);
    }
    const bool light = mode == Mode::light;
    const bool black = mode == Mode::black;
    const QColor page(light ? "#f4f6fa" : black ? "#000000" : "#15191f");
    const QColor surface(light ? "#ffffff" : black ? "#101216" : "#1d232c");
    const QColor raised(light ? "#f0f3f8" : black ? "#202126" : "#2a323e");
    const QColor text(light ? "#192135" : "#edf2f9"), muted(light ? "#526079" : "#a8b5c7");
    const QColor outline(light ? "#b2bed1" : black ? "#42454e" : "#495565");
    const auto& semantic = semanticColors(mode);
    const auto& accent = semantic.accent;
    const auto& accentHover = semantic.accentHover;
    const auto& focus = semantic.focus;
    const QColor error(light ? "#af2734" : "#ffb4ab");
    const auto& selected = semantic.selection;
    const QColor hover(light ? "#e5ebf5" : black ? "#2a2d35" : "#353f4f");
    const QColor disabled(light ? "#748199" : "#8392a6");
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
    palette.setColor(QPalette::LinkVisited, focus);
    palette.setColor(QPalette::Dark, page);
    palette.setColor(QPalette::Light, outline);
    for (const auto role : {QPalette::WindowText, QPalette::Text, QPalette::ButtonText})
        palette.setColor(QPalette::Disabled, role, disabled);
    palette.setColor(QPalette::Disabled, QPalette::Highlight, outline);
    application.setPalette(palette);
    // Static styling and inexpensive native painting, without blur or per-frame effects.
    // Every surface stays opaque; rounded cards/pills use a translucent-looking rim and tone
    // rather than sampling content behind the widget (which QSS cannot do).
    auto style = QStringLiteral(R"QSS(
QMainWindow, QDialog { background: @page; }
QWidget[role="surface"] { background: @surface; border: 1px solid @rim; border-radius: 10px; }
QLabel { background: transparent; }
QLabel#status_result_summary { border: 1px solid transparent; }
QLabel#status_result_summary:focus { border-color: @focus; }
QLabel[role="muted"], QLabel#page_description, QLabel#panel_description, QLabel#ai_behavior_description, QLabel#panel_empty_state { color: @muted; }
QLabel[role="error"] { color: @error; }
QLabel[role="heading"] { font-weight: 600; }
QLabel[role="secondary"], QLabel#panel_heading { font-weight: 600; }
QLabel#panel_heading, QLabel#ai_heading { font-size: 13pt; font-weight: 600; }
QLabel#page_heading { font-size: 18pt; font-weight: 600; }
QLabel#editor_title { font-size: 15pt; font-weight: 600; }
QLabel#brand_name { font-size: 13pt; font-weight: 600; }
QLabel#editor_document, QLabel#editor_window_landing_message { color: @muted; }
QLabel#navigation_section_label { font-size: 10pt; font-weight: 600; }
QFrame#navigation_divider { background: @rim; border: 0; }
QFrame#project_media_drop, QFrame#task_queue_empty_state, QWidget#editor_window_landing {
    background: @surface; border: 1px solid @rim; border-radius: 10px;
}
QFrame#project_media_drop, QListWidget#project_media_list { background: transparent; border: none; padding: 0; }
QFrame#project_media_drop[dragActive="true"], QListWidget#project_media_list[dragActive="true"] {
    border: 1px solid @focus; background: @selected;
}
QLabel#project_media_empty, QLabel#task_queue_empty { font-size: 14pt; font-weight: 600; }
QLabel#project_media_status, QLabel#task_queue_selection_summary, QLabel#editor_hint { font-size: 10pt; }
QStatusBar, QStatusBar QLabel { color: @muted; font-size: 9pt; }
QLabel#zoom_status { padding: 0 3px; }
QHeaderView::section { background: @raised; color: @muted; font-weight: 600; border: 0; border-bottom: 1px solid @rim; padding: 6px 9px; }
QTableView { gridline-color: @rim; }
QListWidget#project_media_list::item { padding: 0; background: transparent; }
QLabel#editor_graph_summary, QLabel#navigation_footer { color: @muted; font-size: 10pt; }
QWidget#navigation_pane { background: @surface; border-right: 1px solid @rim; }
QWidget#settings_sidebar { background: @surface; border-right: 1px solid @rim; }
QListWidget#main_navigation, QListWidget#settings_categories { background: transparent; border: 0; outline: 0; padding: 0; }
QListWidget#main_navigation::item, QListWidget#settings_categories::item { padding: 6px 8px; margin: 2px 0; border: 1px solid transparent; border-radius: 10px; }
QListWidget#main_navigation::item:hover, QListWidget#settings_categories::item:hover { background: @raised; }
QListWidget#main_navigation::item:selected { background: @selected; color: @focus; border: 1px solid @pillRim; border-radius: 10px; font-weight: 600; }
QListWidget#settings_categories::item:selected { background: @selected; color: @focus; border: 1px solid @pillRim; border-radius: 10px; font-weight: 600; }
QListWidget#main_navigation::item:focus { border: 1px solid @focus; border-radius: 10px; }
QListWidget#settings_categories::item:focus { border: 1px solid @focus; border-radius: 10px; }
QMenuBar { background: @surface; color: @text; padding: 3px 8px; border-bottom: 1px solid @rim; }
QMenuBar::item { padding: 5px 10px; border-radius: 7px; }
QMenuBar::item:selected { background: @raised; }
QMenuBar#window_bar { padding: 0 0 0 7px; }
QMenuBar#window_bar::item { padding: 6px 10px; margin: 3px 0; border-radius: 5px; }
QMenuBar#window_bar::item:selected { background: @buttonHover; }
QMenuBar#window_bar::item:pressed { background: @selected; }
QMenuBar#window_bar QToolButton {
    padding: 0; min-height: 36px; border: 1px solid transparent; border-radius: 0; background: transparent;
}
QMenuBar#window_bar QToolButton:hover { background: @buttonHover; }
QMenuBar#window_bar QToolButton:pressed { background: @selected; }
QMenuBar#window_bar QToolButton[routeTab="true"] { padding: 0 12px; border: none; border-bottom: 2px solid transparent; }
QMenuBar#window_bar QToolButton[routeTab="true"]:checked { color: @focus; border-bottom-color: @focus; font-weight: 600; }
QMenuBar#window_bar QToolButton:focus { border-color: @focus; }
QMenuBar#window_bar QToolButton#window_close:hover { background: #c42b35; }
QMenuBar#window_bar QToolButton#window_close:pressed { background: #a81e2b; }
QFrame#window_controls_divider { background: @outline; border: 0; }
QMenu { background: @surface; color: @text; border: 1px solid @outline; padding: 6px; }
QMenu::item { padding: 7px 28px 7px 12px; border-radius: 7px; }
QMenu::item:selected { background: @selected; color: @text; }
QMenu::item:disabled { color: @disabled; }
QMenu::separator { height: 1px; background: @rim; margin: 5px 8px; }
QToolBar { background: @surface; border: 0; border-bottom: 1px solid @rim; spacing: 4px; padding: 5px 8px; }
QToolBar::separator { width: 1px; background: @rim; margin: 6px; }
QPushButton, QToolButton { background: @raised; color: @text; border: 1px solid @rim; border-radius: 8px; min-height: 22px; padding: 5px 12px; }
QToolButton { padding: 5px; }
QToolBar QToolButton { background: transparent; border-color: transparent; border-radius: 9px; }
QToolBar QToolButton:hover { background: @buttonHover; }
QToolBar QToolButton:checked { background: @selected; border-color: @pillRim; }
QToolBar QToolButton:focus { border-color: @focus; }
QToolBar QToolButton:disabled { background: transparent; border-color: transparent; }
QPushButton#navigation_collapse_button { background: transparent; border-color: transparent; color: @muted; }
QPushButton#navigation_collapse_button:hover { background: @raised; color: @text; }
QPushButton#navigation_collapse_button:focus { border-color: @focus; }
QPushButton:hover, QToolButton:hover { background: @buttonHover; border-color: @outline; }
QPushButton:pressed, QToolButton:pressed, QToolButton:checked { background: @selected; border-color: @accent; }
QPushButton:focus, QToolButton:focus { border-color: @focus; }
QPushButton[role="primary"] { background: @accent; border-color: @accent; color: white; }
QPushButton[role="primary"]:hover { background: @hover; border-color: @hover; }
QPushButton[role="primary"]:pressed { background: @hover; border-color: @hover; }
QPushButton[role="primary"]:focus { border-color: white; }
QPushButton[role="primary"]:disabled { background: @surface; border-color: @rim; color: @disabled; }
QPushButton:disabled, QToolButton:disabled { background: @surface; border-color: @rim; color: @disabled; }
QLineEdit, QAbstractSpinBox, QComboBox, QPlainTextEdit, QTextEdit { background: @well; color: @text; border: 1px solid @outline; border-radius: 8px; padding: 5px 9px; selection-background-color: @accent; selection-color: white; }
QLineEdit, QAbstractSpinBox, QComboBox { min-height: 24px; }
/* QLineEdit positions embedded search and clear buttons using its own icon metrics. */
QLineEdit QToolButton { min-height: 0; padding: 0; border: none; background: transparent; }
QLineEdit QToolButton:hover, QLineEdit QToolButton:pressed, QLineEdit QToolButton:focus { background: transparent; border: none; }
QLineEdit:focus, QAbstractSpinBox:focus, QComboBox:focus, QPlainTextEdit:focus, QTextEdit:focus { border-color: @focus; }
QLineEdit:disabled, QAbstractSpinBox:disabled, QComboBox:disabled, QPlainTextEdit:disabled, QTextEdit:disabled { background: @surface; border-color: @rim; color: @disabled; }
QWidget[invalid="true"] { border-color: @error; }
QLineEdit#home_search { min-height: 0; padding: 1px 5px; border-radius: 7px; font-size: 10pt; }
QLineEdit#home_search QToolButton { min-height: 0; padding: 0; border: 0; background: transparent; }
QListWidget#home_search_results { background: @surface; border: 1px solid @outline; border-radius: 9px; padding: 6px; outline: none; }
QComboBox { padding-right: 9px; }
QComboBox::drop-down { border: 0; width: 25px; subcontrol-origin: padding; subcontrol-position: top right; }
QComboBox::down-arrow { image: url(:/ffmpegpp/chevron.png); width: 10px; height: 6px; }
QComboBox:hover { border-color: @muted; }
QComboBox QAbstractItemView { background: @surface; color: @text; border: 1px solid @outline; selection-background-color: @selected; selection-color: @text; padding: 4px; }
QAbstractItemView { background: @surface; alternate-background-color: @raised; color: @text; border: 1px solid @rim; border-radius: 10px; selection-background-color: @selected; selection-color: @text; }
QAbstractItemView:focus { border-color: @focus; }
QAbstractItemView::item { padding: 6px; }
QAbstractItemView::item:hover { background: @raised; }
QCheckBox { spacing: 9px; padding: 5px 0; }
QCheckBox::indicator { width: 18px; height: 18px; }
QCheckBox:focus { color: @focus; }
QCheckBox:disabled { color: @disabled; }
QTabWidget::pane { border: 1px solid @rim; border-radius: 10px; background: transparent; }
QTabBar::tab { background: @surface; color: @muted; padding: 8px 12px; margin-right: 3px; border: 1px solid transparent; border-bottom: 2px solid transparent; border-top-left-radius: 9px; border-top-right-radius: 9px; }
QTabBar::tab:selected { color: @text; border-color: @rim; border-bottom-color: @focus; }
QTabBar::tab:hover { background: @buttonHover; color: @text; }
QTabBar::tab:disabled { color: @disabled; }
QGroupBox { border: 1px solid @rim; border-radius: 10px; margin-top: 14px; padding: 16px 10px 10px; }
QGroupBox::title { subcontrol-origin: margin; left: 12px; padding: 0 5px; color: @muted; font-weight: 600; }
QScrollArea { border: 0; background: transparent; }
QScrollBar:vertical { background: transparent; width: 10px; margin: 2px; }
QScrollBar:horizontal { background: transparent; height: 10px; margin: 2px; }
QScrollBar::handle { background: @outline; border-radius: 4px; min-height: 24px; min-width: 24px; }
QScrollBar::handle:hover { background: @muted; }
QScrollBar::handle:pressed { background: @accent; }
QScrollBar::add-line, QScrollBar::sub-line { width: 0; height: 0; }
QScrollBar::add-page, QScrollBar::sub-page { background: transparent; }
QSlider { min-height: 20px; min-width: 20px; border: 1px solid transparent; border-radius: 10px; }
QSlider:focus { border-color: @focus; }
QSlider::groove:horizontal { height: 4px; background: @well; border: 1px solid @outline; border-radius: 3px; }
QSlider::sub-page:horizontal { background: @accent; border-radius: 3px; }
QSlider::handle:horizontal { background: @surface; border: 1px solid @outline; width: 14px; height: 14px; margin: -5px 0; border-radius: 8px; }
QSlider::handle:horizontal:hover { background: @raised; border-color: @focus; }
QSlider::handle:horizontal:pressed { background: @selected; border-color: @accent; }
QSlider::groove:vertical { width: 4px; background: @well; border: 1px solid @outline; border-radius: 3px; }
QSlider::handle:vertical { background: @surface; border: 1px solid @outline; width: 14px; height: 14px; margin: 0 -5px; border-radius: 8px; }
QSlider::handle:vertical:hover { background: @raised; border-color: @focus; }
QSlider::handle:vertical:pressed { background: @selected; border-color: @accent; }
QDockWidget { color: @text; background: @surface; }
QDockWidget::title { background: @surface; padding: 10px 12px; border-bottom: 1px solid @rim; }
QMainWindow::separator { background: @rim; width: 4px; height: 4px; }
QMainWindow::separator:hover { background: @accent; }
QStatusBar { background: @surface; color: @muted; border-top: 1px solid @rim; padding: 0 4px; }
QStatusBar::item { border: 0; }
QToolTip { background: @raised; color: @text; border: 1px solid @outline; padding: 6px; }
)QSS");
    // Opaque, theme-derived layers: recessed wells, subtle panel rims and tinted selection edges.
    const QColor rim(light ? "#d0d8e4" : black ? "#262931" : "#323d4b");
    const QColor well(light ? "#ffffff" : black ? "#0b0c10" : "#181f28");
    const QColor pillRim(light ? "#b6d1f0" : black ? "#4a7fae" : "#395c82");
    style.replace("@rim", rim.name()).replace("@pillRim", pillRim.name()).replace("@well", well.name());
    style.replace("@page", page.name()).replace("@surface", surface.name()).replace("@raised", raised.name())
         .replace("@text", text.name()).replace("@muted", muted.name()).replace("@outline", outline.name())
         .replace("@hover", accentHover.name()).replace("@accent", accent.name())
         .replace("@focus", focus.name()).replace("@error", error.name());
    style.replace("@selected", selected.name()).replace("@buttonHover", hover.name())
         .replace("@disabled", disabled.name());
    application.setStyleSheet(style);
    application.setProperty(currentMode, modeId(mode));
}
}
