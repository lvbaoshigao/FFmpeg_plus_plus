#pragma once

#include "appearance.h"
#include <QColor>
#include <QVariantMap>

class QApplication;

namespace ffmpegpp::theme {
inline constexpr auto settingsKey = "ui/theme";

struct SemanticColors {
    QColor accent;
    QColor accentHover;
    QColor focus;
    QColor selection;
};

[[nodiscard]] inline const SemanticColors& semanticColors(Mode mode) {
    // Keep white foreground text legible while the same blue remains visible on
    // black and gray canvas backgrounds. Selection surfaces use restrained tints.
    static const SemanticColors black{QColor("#155dc0"), QColor("#0e50ac"), QColor("#a8c7fa"), QColor("#12345f")};
    static const SemanticColors gray{QColor("#155dc0"), QColor("#0e50ac"), QColor("#a8c7fa"), QColor("#1b3965")};
    static const SemanticColors light{QColor("#0b57d0"), QColor("#0842a0"), QColor("#0b57d0"), QColor("#d3e3fd")};
    if (mode == Mode::black) return black;
    if (mode == Mode::light) return light;
    return gray;
}

// The desktop has one Monet palette. Canvas markers keep their independent
// semantic roles above, including when the canvas and window modes differ.
inline constexpr auto appearanceKey = "ui/pluginAppearance";
inline constexpr auto sourceKey = "ui/monetSource";
inline constexpr auto primaryKey = "ui/materialPrimary";
inline constexpr auto secondaryKey = "ui/materialSecondary";
inline constexpr auto useColorsKey = "ui/useMaterialColors";
// User-picked colors and imported plugin colors have independent lifetimes.
inline constexpr auto duotoneEnabledKey = "ui/duotoneEnabled";
inline constexpr auto duotonePrimaryKey = "ui/duotonePrimary";
inline constexpr auto duotoneSecondaryKey = "ui/duotoneSecondary";
struct MaterialSeeds {
    QColor primary, secondary;
    bool enabled = true;
    QColor base = QColor("#1a73e8");
    bool operator==(const MaterialSeeds&) const = default;
    [[nodiscard]] QColor activePrimary() const { return enabled && primary.isValid() ? primary : base; }
    [[nodiscard]] QColor activeSecondary() const { return enabled ? secondary : QColor{}; }
};
struct MonetPalette {
    QColor page, surface, raised, text, muted, outline;
    QColor accent, accentHover, focus, selection, supporting;
};
[[nodiscard]] QColor monetSeed(QStringView source);
[[nodiscard]] MonetPalette monetPalette(Mode mode, const MaterialSeeds& seeds);
[[nodiscard]] MonetPalette styledPalette(Mode mode, const MaterialSeeds& seeds, const QVariantMap& overrides);
[[nodiscard]] MaterialSeeds savedSeeds();
[[nodiscard]] MaterialSeeds pluginSeeds();
[[nodiscard]] MaterialSeeds duotoneSeeds();
[[nodiscard]] bool saveAppearanceSettings(QVariantMap changes);
[[nodiscard]] Mode savedMode();
[[nodiscard]] Mode preferredDarkMode();
void apply(QApplication& application, Mode mode);
void apply(QApplication& application, Mode mode, const MaterialSeeds& colors);
inline void applyDark(QApplication& application) { apply(application, Mode::gray); }
} // namespace ffmpegpp::theme
