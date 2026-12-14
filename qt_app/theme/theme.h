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
    static const SemanticColors black{QColor(0x28, 0x78, 0xbf), QColor(0x22, 0x69, 0xa6),
                                     QColor(0x79, 0xb8, 0xef), QColor(0x17, 0x34, 0x4d)};
    static const SemanticColors gray{QColor(0x28, 0x6f, 0xb4), QColor(0x20, 0x5f, 0x9d),
                                    QColor(0x7c, 0xb4, 0xe5), QColor(0x23, 0x39, 0x4e)};
    static const SemanticColors light{QColor(0x16, 0x5b, 0xa6), QColor(0x10, 0x4b, 0x8b),
                                     QColor(0x16, 0x5b, 0xa6), QColor(0xdf, 0xee, 0xff)};
    if (mode == Mode::black) return black;
    if (mode == Mode::light) return light;
    return gray;
}

[[nodiscard]] Mode savedMode();
void apply(QApplication& application, Mode mode);
inline void applyDark(QApplication& application) { apply(application, Mode::gray); }
} // namespace ffmpegpp::theme
