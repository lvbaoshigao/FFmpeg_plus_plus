#pragma once

#include "model.hpp"
#include "../theme/theme.h"
#include <QColor>
#include <optional>

namespace ffmpegpp::canvas::style {
// Cards retain their solid media colours on all three backgrounds.
inline const QColor surface{0x24, 0x24, 0x28};
inline const QColor raised{0x30, 0x30, 0x35};
inline const QColor foreground{0xF5, 0xF5, 0xF7};
inline const QColor muted{0xC5, 0xC5, 0xCE};
inline const QColor outline{0x4A, 0x4A, 0x52};

inline const QColor controlPort{0xE5, 0x8B, 0x82};
// Retain a blue logic-port hue for graph snapshots; painted block accents use
// the active theme token below.
inline const QColor logic = theme::semanticColors(theme::Mode::gray).accent;

inline QColor accent(theme::Mode mode) { return theme::semanticColors(mode).accent; }
inline QColor logicAccent(theme::Mode mode) { return accent(mode); }
inline QColor accentWithAlpha(theme::Mode mode, int alpha) {
    auto color = accent(mode);
    color.setAlpha(alpha);
    return color;
}

struct Background {
    QColor page, gridMinor, gridMajor, text, secondary;
};

inline const Background& background(theme::Mode mode) {
    static const Background gray{0x17171a, 0x26262b, 0x35353d, foreground, muted};
    static const Background black{Qt::black, 0x15161a, 0x2a2c33, foreground, muted};
    static const Background light{0xf8f9fc, 0xe6e9f0, 0xcbd2df, 0x192135, 0x526079};
    if (mode == theme::Mode::black) return black;
    if (mode == theme::Mode::light) return light;
    return gray;
}

// Lines and ports sit directly on the canvas. Darken the same media hues on
// a light grid without recolouring the node, its label, or the minimap.
inline QColor onCanvas(QColor color, theme::Mode mode) {
    return mode == theme::Mode::light ? color.darker(160) : color;
}

inline QColor mediaPort(std::optional<model::MediaType> type) {
    if (type == model::MediaType::audio) return {84, 193, 166};
    if (type == model::MediaType::image) return {229, 177, 97};
    if (type == model::MediaType::video) return {102, 165, 237};
    return muted;
}
} // namespace ffmpegpp::canvas::style
