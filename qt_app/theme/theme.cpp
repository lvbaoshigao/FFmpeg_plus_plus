#include "theme.h"

#include <QApplication>
#include <QColor>
#include <QFont>
#include <QPalette>
#include <QSettings>
#include <QStyleFactory>
#include <algorithm>

namespace ffmpegpp::theme {
Mode savedMode() {
    return modeFromId(QSettings().value(QLatin1String(settingsKey)).toString());
}

void apply(QApplication& application, Mode mode) {
    constexpr auto currentMode = "ffmpegpp.uiTheme";
    const auto previous = application.property(currentMode);
    if (previous.toString() == modeId(mode)) return;
    if (!previous.isValid()) {
        application.setStyle(QStyleFactory::create("Fusion"));
        auto font = application.font();
        font.setPointSizeF((std::max)(12.0, font.pointSizeF()));
        application.setFont(font);
    }
    const bool light = mode == Mode::light;
    const bool black = mode == Mode::black;
    const QColor page(light ? "#eef1f6" : black ? "#000000" : "#191b21");
    const QColor surface(light ? "#ffffff" : black ? "#101114" : "#24272f");
    const QColor raised(light ? "#f1f4f9" : black ? "#202126" : "#323640");
    const QColor text(light ? "#192135" : "#f4f6fc"), muted(light ? "#526079" : "#bcc4d4");
    const QColor outline(light ? "#b2bed1" : black ? "#42454e" : "#515867");
    const auto& semantic = semanticColors(mode);
    const auto& accent = semantic.accent;
    const auto& accentHover = semantic.accentHover;
    const auto& focus = semantic.focus;
    const QColor error(light ? "#af2734" : "#ffb4ab");
    const auto& selected = semantic.selection;
    const QColor hover(light ? "#e5ebf5" : black ? "#2a2d35" : "#3d4351");
    const QColor disabled(light ? "#748199" : "#929bac");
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
    auto style = QStringLiteral(R"QSS(
QMainWindow, QDialog { background: @page; }
QWidget[role="surface"] { background: @surface; border-radius: 8px; }
QLabel { background: transparent; }
QLabel#status_result_summary { border: 1px solid transparent; }
QLabel#status_result_summary:focus, QAbstractItemView:focus { border-color: @focus; }
QLabel[role="muted"], QLabel#page_description, QLabel#panel_description, QLabel#panel_empty_state { color: @muted; }
QLabel[role="error"] { color: @error; }
QLabel[role="secondary"], QLabel#panel_heading { font-weight: 600; }
QLabel#panel_heading { font-size: 13pt; }
QLabel#page_heading { font-size: 21pt; font-weight: 600; }
QLabel#editor_title { font-size: 16pt; font-weight: 600; }
QLabel#brand_name { font-size: 14pt; font-weight: 600; }
QLabel#editor_document { color: @muted; }
QLabel#editor_graph_summary, QLabel#navigation_footer { color: @muted; font-size: 10pt; }
QWidget#navigation_pane { background: @surface; border-right: 1px solid @raised; }
QWidget#settings_sidebar { background: @surface; border-right: 1px solid @raised; }
QListWidget#main_navigation { background: transparent; border: 0; outline: 0; padding: 0; }
QListWidget#settings_categories { background: transparent; border: 0; outline: 0; padding: 0; }
QListWidget#main_navigation::item { padding: 6px 8px; margin: 2px 0; border: 1px solid transparent; border-radius: 8px; }
QListWidget#settings_categories::item { padding: 6px 8px; margin: 2px 0; border: 1px solid transparent; border-radius: 8px; }
QListWidget#main_navigation::item:hover { background: @raised; }
QListWidget#settings_categories::item:hover { background: @raised; }
QListWidget#main_navigation::item:selected { background: @selected; color: @text; border-left: 3px solid @focus; }
QListWidget#settings_categories::item:selected { background: @selected; color: @text; border-left: 3px solid @focus; }
QListWidget#main_navigation::item:focus { border: 1px solid @focus; }
QListWidget#settings_categories::item:focus { border: 1px solid @focus; }
QMenuBar { background: @surface; color: @text; padding: 3px 8px; }
QMenuBar::item { padding: 5px 10px; border-radius: 6px; }
QMenuBar::item:selected { background: @raised; }
QMenu { background: @surface; color: @text; border: 1px solid @outline; padding: 6px; }
QMenu::item { padding: 7px 28px 7px 12px; border-radius: 6px; }
QMenu::item:selected { background: @selected; }
QMenu::separator { height: 1px; background: @outline; margin: 5px 8px; }
QToolBar { background: @surface; border: 0; border-bottom: 1px solid @raised; spacing: 4px; padding: 5px 8px; }
QToolBar::separator { width: 1px; background: @outline; margin: 6px; }
QPushButton, QToolButton { background: @raised; color: @text; border: 1px solid transparent; border-radius: 6px; min-height: 22px; padding: 6px 12px; }
QToolButton { padding: 6px; }
QToolBar QToolButton { background: transparent; }
QToolBar QToolButton:hover { background: @buttonHover; }
QToolBar QToolButton:checked { background: @selected; border-color: @focus; }
QPushButton:hover, QToolButton:hover { background: @buttonHover; }
QPushButton:pressed, QToolButton:pressed, QToolButton:checked { background: @selected; border-color: @accent; }
QPushButton:focus, QToolButton:focus { border-color: @focus; }
QPushButton[role="primary"] { background: @accent; color: white; }
QPushButton[role="primary"]:hover { background: @hover; }
QPushButton[role="primary"]:focus { border-color: @focus; }
QPushButton[role="primary"]:disabled { background: @surface; color: @disabled; }
QPushButton:disabled, QToolButton:disabled { background: @surface; color: @disabled; }
QLineEdit, QAbstractSpinBox, QComboBox, QPlainTextEdit, QTextEdit { background: @raised; color: @text; border: 1px solid @outline; border-radius: 8px; padding: 6px 9px; selection-background-color: @accent; }
QLineEdit, QAbstractSpinBox, QComboBox { min-height: 24px; }
/* QLineEdit positions embedded search and clear buttons using its own icon metrics. */
QLineEdit QToolButton { min-height: 0; padding: 0; border: none; background: transparent; }
QLineEdit:focus, QAbstractSpinBox:focus, QComboBox:focus, QPlainTextEdit:focus, QTextEdit:focus { border-color: @focus; }
QLineEdit:disabled, QAbstractSpinBox:disabled, QComboBox:disabled { color: @disabled; }
QWidget[invalid="true"] { border-color: @error; }
QComboBox { padding-right: 24px; }
QComboBox QAbstractItemView { background: @raised; color: @text; selection-background-color: @selected; padding: 4px; }
QAbstractItemView { background: @surface; alternate-background-color: @raised; color: @text; border: 1px solid @outline; border-radius: 7px; selection-background-color: @selected; selection-color: @text; }
QAbstractItemView::item { padding: 6px; }
QAbstractItemView::item:hover { background: @raised; }
QCheckBox { spacing: 9px; padding: 5px 0; }
QCheckBox:focus { color: @focus; }
QTabWidget::pane { border: 1px solid @outline; border-radius: 8px; }
QTabBar::tab { background: @surface; color: @muted; padding: 8px 12px; border-bottom: 2px solid transparent; }
QTabBar::tab:selected { color: @text; border-bottom-color: @focus; }
QTabBar::tab:hover { background: @raised; }
QGroupBox { border: 1px solid @outline; border-radius: 7px; margin-top: 14px; padding: 16px 10px 10px; }
QGroupBox::title { subcontrol-origin: margin; left: 12px; padding: 0 5px; color: @muted; }
QScrollArea { border: 0; background: transparent; }
QScrollBar:vertical { background: transparent; width: 10px; margin: 2px; }
QScrollBar:horizontal { background: transparent; height: 10px; margin: 2px; }
QScrollBar::handle { background: @outline; border-radius: 4px; min-height: 24px; min-width: 24px; }
QScrollBar::handle:hover { background: @muted; }
QScrollBar::add-line, QScrollBar::sub-line { width: 0; height: 0; }
QScrollBar::add-page, QScrollBar::sub-page { background: transparent; }
QDockWidget { color: @text; background: @surface; }
QDockWidget::title { background: @surface; padding: 10px 12px; border-bottom: 1px solid @raised; }
QMainWindow::separator { background: @raised; width: 4px; height: 4px; }
QMainWindow::separator:hover { background: @accent; }
QStatusBar { background: @surface; color: @muted; border-top: 1px solid @raised; padding: 3px 8px; }
QStatusBar::item { border: 0; }
QToolTip { background: @raised; color: @text; border: 1px solid @outline; padding: 6px; }
)QSS");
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
