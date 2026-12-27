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
#include <cmath>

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

MaterialSeeds savedSeeds() {
    QSettings settings;
    return {storedColor(settings, primaryKey), storedColor(settings, secondaryKey),
            settings.value(QLatin1String(useColorsKey), true).toBool(),
            monetSeed(settings.value(QLatin1String(sourceKey)).toString())};
}

bool saveAppearanceSettings(const QVariantMap& changes) {
    QSettings settings;
    if (settings.status() != QSettings::NoError) return false;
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
    colors.page = black ? QColor(Qt::black) : primary.tone(light ? 96 : 7, 4);
    colors.surface = primary.tone(light ? 99 : black ? 6 : 12, 3);
    colors.raised = primary.tone(light ? 93 : black ? 14 : 19, 6);
    colors.text = primary.tone(light ? 12 : 91, 3);
    colors.muted = primary.tone(light ? 30 : 79, 6);
    colors.outline = primary.tone(light ? 79 : black ? 28 : 35, 7);
    // Filled controls keep white text in every mode. Foreground accents and
    // selected rows adapt independently to their surrounding surfaces.
    colors.accent = primary.tone(light ? 40 : 46, 60);
    colors.accentHover = primary.tone(light ? 34 : 39, 60);
    colors.focus = primary.tone(light ? 36 : 80, 60);
    colors.selection = primary.tone(light ? 90 : black ? 21 : 26, 24);
    colors.supporting = secondary.tone(light ? 40 : 76, supportingSeed.isValid() ? 52 : 18);
    return colors;
}

Mode savedMode() {
    return modeFromId(QSettings().value(QLatin1String(settingsKey)).toString());
}

void apply(QApplication& application, Mode mode) {
    constexpr auto currentMode = "ffmpegpp.uiTheme";
    const auto previous = application.property(currentMode);
    // Capture the platform accent even when starting with a built-in source.
    if (!previous.isValid()) (void)monetSeed(u"system");
    const auto colors = savedSeeds();
    const auto secondary = colors.activeSecondary();
    const QStringList seeds{colors.activePrimary().name(), secondary.isValid() ? secondary.name() : QString()};
    if (previous.toString() == modeId(mode) && application.property("ffmpegpp.uiSeeds").toStringList() == seeds) return;
    if (!previous.isValid()) {
        application.installEventFilter(new ComboInputFilter(&application));
        application.setStyle(new WorkbenchStyle);
        auto font = application.font();
        font.setPointSizeF((std::max)(11.0, font.pointSizeF()));
        font.setStyleStrategy(QFont::PreferAntialias);
        application.setFont(font);
    }
    const bool light = mode == Mode::light;
    const auto [page, surface, raised, text, muted, outline, accent, accentHover, focus, selected, supporting]
        = monetPalette(mode, colors);
    const QColor error(light ? "#b3261e" : "#f2b8b5");
    const QColor hover = mix(raised, text, .075);
    const QColor disabled(light ? "#767b82" : "#8c929c");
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
QWidget[role="surface"] { background: @surface; border: none; border-radius: 16px; }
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
    background: @surface; border: none; border-radius: 16px;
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
QWidget#navigation_pane { background: @surface; border: none; }
QWidget#settings_sidebar { background: @surface; border: none; }
QListWidget#main_navigation, QListWidget#settings_categories { background: transparent; border: 0; outline: 0; padding: 0; }
QListWidget#main_navigation::item, QListWidget#settings_categories::item { padding: 6px 8px; margin: 2px 0; border: 1px solid transparent; border-radius: 16px; }
QListWidget#main_navigation::item:hover, QListWidget#settings_categories::item:hover { background: @raised; }
QListWidget#main_navigation::item:selected { background: @selected; color: @focus; border: 1px solid transparent; border-radius: 16px; font-weight: 600; }
QListWidget#settings_categories::item:selected { background: @selected; color: @focus; border: 1px solid transparent; border-radius: 16px; font-weight: 600; }
QListWidget#main_navigation::item:focus { border: 1px solid @focus; border-radius: 16px; }
QListWidget#settings_categories::item:focus { border: 1px solid @focus; border-radius: 10px; }
QMenuBar { background: @surface; color: @text; padding: 3px 8px; border: none; }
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
QMenu { background: @popup; color: @text; border: 1px solid @rim; padding: 8px; }
QMenu::item { padding: 9px 28px 9px 16px; border-radius: 10px; }
QMenu::item:selected { background: @selected; color: @text; }
QMenu::item:disabled { color: @disabled; }
QMenu::separator { height: 1px; background: @rim; margin: 5px 8px; }
QToolBar { background: @surface; border: 0; border-bottom: 1px solid @rim; spacing: 4px; padding: 5px 8px; }
QToolBar::separator { width: 1px; background: @rim; margin: 6px; }
QPushButton, QToolButton { background: @raised; color: @text; border: 1px solid transparent; border-radius: 16px; min-height: 22px; padding: 5px 14px; }
QToolButton { padding: 5px; border-radius: 14px; }
QToolBar QToolButton { background: transparent; border-color: transparent; border-radius: 9px; }
QToolBar QToolButton:hover { background: @buttonHover; }
QToolBar QToolButton:checked { background: @selected; border-color: transparent; }
QToolBar QToolButton:focus { border-color: @focus; }
QToolBar QToolButton:disabled { background: transparent; border-color: transparent; }
QPushButton#navigation_collapse_button { background: transparent; border-color: transparent; color: @muted; }
QPushButton#navigation_collapse_button:hover { background: @raised; color: @text; }
QPushButton#navigation_collapse_button:focus { border-color: @focus; }
QPushButton:hover, QToolButton:hover { background: @buttonHover; border-color: transparent; }
QPushButton:pressed, QToolButton:pressed, QToolButton:checked { background: @selected; border-color: transparent; }
QPushButton:focus, QToolButton:focus { border-color: @focus; }
QPushButton[role="primary"] { background: @accent; border-color: @accent; color: white; }
QPushButton[role="primary"]:hover { background: @hover; border-color: @hover; }
QPushButton[role="primary"]:pressed { background: @hover; border-color: @hover; }
QPushButton[role="primary"]:focus { border-color: white; }
QPushButton[role="primary"]:disabled { background: @disabledSurface; border-color: transparent; color: @disabled; }
QPushButton:disabled, QToolButton:disabled { background: @disabledSurface; border-color: transparent; color: @disabled; }
QLineEdit, QAbstractSpinBox, QComboBox, QPlainTextEdit, QTextEdit { background: @well; color: @text; border: 1px solid transparent; border-radius: 10px; padding: 6px 12px; selection-background-color: @accent; selection-color: white; }
QLineEdit, QAbstractSpinBox, QComboBox { min-height: 24px; }
/* QLineEdit positions embedded search and clear buttons using its own icon metrics. */
QLineEdit QToolButton { min-height: 0; padding: 0; border: none; background: transparent; }
QLineEdit QToolButton:hover, QLineEdit QToolButton:pressed, QLineEdit QToolButton:focus { background: transparent; border: none; }
QLineEdit:focus, QAbstractSpinBox:focus, QComboBox:focus, QPlainTextEdit:focus, QTextEdit:focus { border-color: @focus; }
QLineEdit:disabled, QAbstractSpinBox:disabled, QComboBox:disabled, QPlainTextEdit:disabled, QTextEdit:disabled { background: @disabledSurface; border-color: transparent; color: @disabled; }
QWidget[invalid="true"] { border-color: @error; }
QLineEdit#home_search { min-height: 0; padding: 1px 10px; border-radius: 14px; font-size: 10pt; }
QLineEdit#home_search QToolButton { min-height: 0; padding: 0; border: 0; background: transparent; }
QListWidget#home_search_results { background: @surface; border: 1px solid @outline; border-radius: 9px; padding: 6px; outline: none; }
QComboBox { padding-right: 9px; }
QComboBox::drop-down { border: 0; width: 25px; subcontrol-origin: padding; subcontrol-position: top right; }
QComboBox::down-arrow { image: url(:/ffmpegpp/chevron.png); width: 10px; height: 6px; }
QComboBox:hover { background: @buttonHover; }
QComboBox QAbstractItemView { background: @surface; color: @text; border: 1px solid @outline; selection-background-color: @selected; selection-color: @text; padding: 4px; }
QAbstractItemView { background: @surface; alternate-background-color: @stripe; color: @text; border: 1px solid transparent; border-radius: 12px; selection-background-color: @selected; selection-color: @text; }
QAbstractItemView:focus { border-color: @focus; }
QAbstractItemView::item { padding: 5px 10px; }
QAbstractItemView::item:hover { background: @raised; }
QCheckBox { spacing: 9px; padding: 5px 0; }
QCheckBox::indicator { width: 18px; height: 18px; }
QCheckBox:focus { color: @focus; }
QCheckBox:disabled { color: @disabled; }
QTabWidget::pane { border: none; border-radius: 12px; background: transparent; }
QTabBar::tab { background: @surface; color: @muted; padding: 8px 12px; margin-right: 3px; border: 1px solid transparent; border-bottom: 2px solid transparent; border-top-left-radius: 9px; border-top-right-radius: 9px; }
QTabBar::tab:selected { color: @focus; border-color: transparent; border-bottom-color: @focus; }
QTabBar::tab:hover { background: @buttonHover; color: @text; }
QTabBar::tab:disabled { color: @disabled; }
QGroupBox { background: @group; border: none; border-radius: 14px; margin-top: 4px; padding: 32px 12px 12px; }
QGroupBox::title { subcontrol-origin: padding; subcontrol-position: top left; left: 12px; top: 10px; padding: 0 3px; color: @focus; font-weight: 600; }
QFrame#extensionCard { background: @surface; border: none; border-radius: 16px; }
QFrame#extensionRail { background: @surface; border: none; border-radius: 22px; }
QToolButton[extensionAction="true"] { background: transparent; border: 1px solid transparent; padding: 0; min-height: 34px; max-height: 34px; border-radius: 18px; }
QToolButton[extensionAction="true"]:hover { background: @raised; }
QToolButton[extensionAction="true"]:checked, QToolButton[extensionAction="true"]:pressed { background: @selected; }
QToolButton[extensionAction="true"]:focus { border-color: @focus; }
QToolButton#extensionInstallModule:enabled { background: @selected; }
QToolButton#extensionInstallModule:hover { background: @installHover; }
QLabel#extensionVersion { background: @raised; color: @muted; font-size: 11px; font-weight: 500; border: none; border-radius: 8px; padding: 2px 7px; }
QLabel#extensionOrigin, QLabel#extensionStatus { color: @muted; font-size: 9pt; }
QLabel#extensionSummary { color: @muted; font-size: 10pt; }
QLabel#extensionTitle { font-size: 12pt; font-weight: 600; }
QLabel#extensionHeading { font-size: 15pt; font-weight: 600; }
QLabel#extensionCount { color: @muted; font-size: 10pt; }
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
QSlider::handle:horizontal:pressed { background: @selected; border-color: transparent; }
QSlider::groove:vertical { width: 4px; background: @well; border: 1px solid @outline; border-radius: 3px; }
QSlider::handle:vertical { background: @surface; border: 1px solid @outline; width: 14px; height: 14px; margin: 0 -5px; border-radius: 8px; }
QSlider::handle:vertical:hover { background: @raised; border-color: @focus; }
QSlider::handle:vertical:pressed { background: @selected; border-color: transparent; }
QDockWidget { color: @text; background: @surface; }
QDockWidget::title { background: @surface; padding: 10px 12px; border-bottom: 1px solid @rim; }
QMainWindow::separator { background: @rim; width: 4px; height: 4px; }
QMainWindow::separator:hover { background: @accent; }
QStatusBar { background: @surface; color: @muted; border-top: 1px solid @rim; padding: 0 4px; }
QStatusBar::item { border: 0; }
QToolTip { background: @raised; color: @text; border: 1px solid @rim; padding: 8px 12px; }
)QSS");
    const auto rim = mix(surface, text, .105);
    const auto well = mix(surface, text, light ? .062 : .082);
    style.replace("@rim", rim.name()).replace("@well", well.name())
         .replace("@stripe", mix(surface, text, .032).name()).replace("@group", mix(surface, text, .025).name())
         .replace("@popup", mix(surface, raised, .40).name()).replace("@disabledSurface", mix(surface, text, .035).name())
         .replace("@installHover", mix(selected, focus, .14).name());
    style.replace("@page", page.name()).replace("@surface", surface.name()).replace("@raised", raised.name())
         .replace("@text", text.name()).replace("@muted", muted.name()).replace("@outline", outline.name())
         .replace("@hover", accentHover.name()).replace("@accent", accent.name())
         .replace("@focus", focus.name()).replace("@error", error.name());
    style.replace("@selected", selected.name()).replace("@buttonHover", hover.name())
         .replace("@disabled", disabled.name());
    application.setStyleSheet(style);
    application.setProperty("ffmpegpp.uiSeeds", seeds);
    application.setProperty(currentMode, modeId(mode));
}
}
