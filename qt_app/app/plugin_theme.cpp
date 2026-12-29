#include "plugin_theme.h"
#include "combo_row.h"
#include "editor_preferences.h"
#include "extension_settings.h"
#include "general_settings.h"
#include "theme.h"
#include "workbench_pages.h"

#include <QApplication>
#include <QComboBox>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QLabel>
#include <QPainter>
#include <QPushButton>
#include <QSettings>
#include <QStandardPaths>
#include <QVBoxLayout>
#include <algorithm>

namespace ffmpegpp::app {
namespace {
using extensions::PluginTheme;
QString rootPath() {
    return QSettings().value("plugins/root", QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)
        + QStringLiteral("/plugins")).toString();
}

QString trTheme(const char* zh, const char* en) {
    return QString::fromUtf8(applicationLanguage() == "en" ? en : zh);
}

struct Preset {
    theme::Mode mode;
    QString canvas;
    theme::MaterialSeeds seeds;
    QVariantMap appearance;
    bool operator==(const Preset&) const = default;
};

bool changesPalette(const QJsonObject& values) {
    return values.contains("theme_color") || values.contains("theme_color2") || values.contains("use_theme_color");
}

Preset preset(const QJsonObject& values) {
    auto mode = theme::savedMode();
    if (values.contains("dark_mode")) mode = values.value("dark_mode").toBool() ? theme::preferredDarkMode() : theme::Mode::light;
    if (mode != theme::Mode::light && values.contains("pure_black_background"))
        mode = values.value("pure_black_background").toBool() ? theme::Mode::black : theme::Mode::gray;
    const auto bg = values.value("canvas_bg").toString();
    const auto canvas = bg.isEmpty() ? QString{} : theme::modeId(bg == "global" ? mode : theme::modeFromId(bg));
    // A partial plugin palette inherits its own last colors, never either of
    // the user's hand-picked colors. Mode-only presets retain the active pair.
    auto seeds = changesPalette(values) ? theme::pluginSeeds() : theme::savedSeeds();
    if (values.contains("theme_color")) seeds.primary = QColor::fromString(values.value("theme_color").toString());
    if (values.contains("theme_color2")) {
        const auto secondary = values.value("theme_color2");
        seeds.secondary = secondary.isNull() ? QColor{} : QColor::fromString(secondary.toString());
    }
    seeds.enabled = values.value("use_theme_color").toBool(values.contains("theme_color") || seeds.enabled);
    auto appearance = QSettings().value(theme::appearanceKey).toMap();
    if (values.contains("theme_preset")) appearance.clear();
    for (auto it = values.begin(); it != values.end(); ++it) {
        const auto& key = it.key();
        if (key == "font_weight") appearance.insert("font_weight_index", it.value().toInt());
        else if ((key.endsWith("_color") && key != "theme_color" && key != "use_theme_color") || key.endsWith("_radius") || key.startsWith("font_"))
            appearance.insert(key, it.value().toVariant());
    }
    if (values.contains("dark_mode") && (!appearance.isEmpty() && (values.contains("theme_preset") || values.contains("surface_color") || values.contains("page_color"))))
        appearance.insert("dark_mode", values.value("dark_mode").toBool());
    return {mode, canvas, seeds, appearance};
}

bool savePreset(const Preset& p, const QJsonObject& values) {
    QVariantMap changes;
    // Import only normalized local settings. Disabling a plugin later never
    // gives its replacement an opportunity to modify the user's palette.
    if (values.contains("dark_mode") || values.contains("pure_black_background")) changes.insert(theme::settingsKey, theme::modeId(p.mode));
    if (values.contains("pure_black_background")) changes.insert("ui/pureBlackBackground", values.value("pure_black_background").toBool());
    if (values.contains("disable_animations")) changes.insert("ui/reducedMotion", values.value("disable_animations").toBool());
    changes.insert(theme::appearanceKey, p.appearance.isEmpty() ? QVariant{} : QVariant(p.appearance));
    if (changesPalette(values)) changes.insert(theme::duotoneEnabledKey, QVariant{});
    if (values.contains("theme_color")) changes.insert(theme::primaryKey, p.seeds.primary.name());
    if (values.contains("theme_color2"))
        changes.insert(theme::secondaryKey, p.seeds.secondary.isValid() ? QVariant(p.seeds.secondary.name()) : QVariant{});
    if (values.contains("use_theme_color") || values.contains("theme_color")) changes.insert(theme::useColorsKey, p.seeds.enabled);
    if (!p.canvas.isEmpty()) changes.insert(QStringLiteral("editor/canvasBackground"), p.canvas);
    if (!theme::saveAppearanceSettings(changes)) return false;
    theme::apply(*qApp, p.mode);
    if (values.contains("disable_animations")) applySavedMotionPreference();
    if (!p.canvas.isEmpty()) notifyEditorPreferencesChanged();
    return true;
}

class Preview final : public QWidget {
public:
    explicit Preview(QWidget* parent) : QWidget(parent) { setFixedHeight(86); }
    Preset colors{};
protected:
    void paintEvent(QPaintEvent*) override {
        const auto tones = theme::styledPalette(colors.mode, colors.seeds, colors.appearance);
        const auto& primary = tones.focus;
        const auto& secondary = tones.supporting;
        QPainter painter(this);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setPen(Qt::NoPen);
        painter.setBrush(tones.page);
        const auto radius = colors.appearance.value("card_radius",16).toInt();
        painter.drawRoundedRect(rect(), radius, radius);
        painter.setBrush(tones.surface);
        painter.drawRoundedRect(rect().adjusted(5,5,-5,-5), radius, radius);
        painter.setBrush(primary);
        painter.drawEllipse(QRect(18, 17, 52, 52));
        painter.setBrush(secondary);
        painter.drawEllipse(QRect(52, 17, 52, 52));
        painter.setPen(tones.text);
        painter.drawText(QRect(124, 14, width() - 136, 28), Qt::AlignVCenter,
                         primary.name().toUpper() + (secondary != primary ? "   " + secondary.name().toUpper() : QString()));
        const auto modeName = [](theme::Mode mode) {
            return localize(mode == theme::Mode::light ? QStringLiteral("亮色") :
                            mode == theme::Mode::black ? QStringLiteral("黑色") : QStringLiteral("深灰"));
        };
        const auto canvas = colors.canvas.isEmpty() ? trTheme("不变", "Unchanged") : modeName(theme::modeFromId(colors.canvas));
        painter.drawText(QRect(124, 43, width() - 136, 28), Qt::AlignVCenter,
            modeName(colors.mode) + trTheme("   ·   画布 ", "   ·   Canvas ") + canvas);
    }
};
} // namespace

void showPluginThemes(QWidget* parent, const QString& pluginId) {
    QDialog dialog(parent);
    dialog.setObjectName("pluginThemeDialog");
    dialog.setWindowTitle(trTheme("插件主题", "Plugin themes"));
    dialog.setMinimumWidth(416);
    auto* layout = new QVBoxLayout(&dialog);
    layout->setContentsMargins(24, 20, 24, 20);
    layout->setSpacing(16);
    auto* title = new QLabel(dialog.windowTitle(), &dialog);
    title->setObjectName("panel_heading");
    layout->addWidget(title);
    auto* choices = new QComboBox(&dialog);
    choices->setObjectName("pluginThemeChoice");
    choices->setAccessibleName(dialog.windowTitle());
    choices->setProperty(general_settings::translationDataProperty, true);
    choices->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    auto* preview = new Preview(&dialog);
    auto* note = new QLabel(&dialog);
    note->setWordWrap(true);
    note->setTextFormat(Qt::PlainText);
    note->setObjectName("pluginThemeNote");
    auto* buttons = new QDialogButtonBox(&dialog);
    auto* apply = buttons->addButton(trTheme("应用主题", "Apply theme"), QDialogButtonBox::AcceptRole);
    apply->setObjectName("pluginThemeApply");
    apply->setProperty("role", "primary");
    buttons->addButton(trTheme("取消", "Cancel"), QDialogButtonBox::RejectRole);
    auto* choiceLabel = new QLabel(trTheme("配色", "Palette"), &dialog);
    layout->addLayout(theme::comboRow(choices, choiceLabel));
    layout->addWidget(preview);
    layout->addWidget(note);
    layout->addWidget(buttons);
    const auto root = rootPath();
    QList<PluginTheme> themes;
    const auto error = [&](const QString& message) {
        note->setText(message);
        apply->setEnabled(false);
    };
    try {
        if (pluginsEnabled()) {
            for (const auto& entry : extensions::enabledPluginThemes(root, effectivePluginLanguage())) {
                if (!pluginId.isEmpty() && entry.pluginId != pluginId) continue;
                choices->addItem(entry.name + "   ·   " + entry.pluginName);
                themes.append(entry);
            }
        }
        if (themes.isEmpty()) error(trTheme("请先在本地插件中启用主题包。", "Enable a theme pack in Installed plugins first."));
        else note->setText(trTheme("应用后，配色会保存到本机。停用插件不会撤销已应用的配色。",
                                  "The palette is copied to this device. Disabling the plugin keeps the applied colors."));
    } catch (const std::exception& e) { error(QString::fromUtf8(e.what())); }
    choiceLabel->setVisible(!themes.isEmpty());
    choices->setVisible(!themes.isEmpty());
    preview->setVisible(!themes.isEmpty());
    if (!themes.isEmpty()) preview->colors = preset(themes.first().values);
    QObject::connect(choices, &QComboBox::currentIndexChanged, &dialog, [&](int index) {
        if (index < 0 || index >= themes.size()) return;
        preview->colors = preset(themes.at(index).values);
        preview->update();
    });
    QObject::connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    QObject::connect(buttons, &QDialogButtonBox::accepted, &dialog, [&] {
        const auto index = choices->currentIndex();
        if (index < 0 || index >= themes.size()) return;
        const auto& selected = themes.at(index);
        try {
            const auto current = pluginsEnabled() && rootPath() == root ? extensions::enabledPluginThemes(root) : QList<PluginTheme>{};
            if (std::none_of(current.cbegin(), current.cend(), [&](const auto& item) {
                return item.pluginId == selected.pluginId && item.directory == selected.directory &&
                       item.id == selected.id && item.values == selected.values;
            })) return error(trTheme("主题已变更或停用。请重新打开预览。", "Theme changed or disabled. Reopen the preview."));
            if (preset(selected.values) != preview->colors)
                return error(trTheme("本地配色已更改，请重新打开预览。", "Local colors changed. Reopen the preview."));
            if (!savePreset(preview->colors, selected.values)) return error(trTheme("无法保存主题，请检查配置目录权限。", "Cannot save the theme. Check settings folder permissions."));
            dialog.accept();
        } catch (const std::exception& e) { error(QString::fromUtf8(e.what())); }
    });
    dialog.exec();
}
} // namespace ffmpegpp::app
