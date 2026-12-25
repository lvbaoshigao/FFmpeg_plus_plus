#pragma once

#include "appearance.h"
#include <QColor>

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
    static const SemanticColors black{QColor("#256bc6"), QColor("#1d5ebb"), QColor("#86c2ff"), QColor("#142c46")};
    static const SemanticColors gray{QColor("#2269ca"), QColor("#195dbd"), QColor("#80baff"), QColor("#203c5c")};
    static const SemanticColors light{QColor("#185fc1"), QColor("#104ea2"), QColor("#154f9f"), QColor("#dfedff")};
    if (mode == Mode::black) return black;
    if (mode == Mode::light) return light;
    return gray;
}

[[nodiscard]] Mode savedMode();
void apply(QApplication& application, Mode mode);
inline void applyDark(QApplication& application) { apply(application, Mode::gray); }
} // namespace ffmpegpp::theme
