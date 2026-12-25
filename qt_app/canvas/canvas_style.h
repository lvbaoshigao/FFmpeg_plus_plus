#pragma once

#include "model.hpp"
#include "../theme/theme.h"
#include <QColor>
#include <optional>

namespace ffmpegpp::canvas::style {
// Cards retain their solid media colours on all three backgrounds.
inline const QColor surface{0x24, 0x2c, 0x35};
inline const QColor raised{0x29, 0x39, 0x49};
inline const QColor foreground{0xed, 0xf3, 0xfa};
inline const QColor muted{0xb9, 0xc5, 0xd4};
inline const QColor outline{0x48, 0x56, 0x66};

inline const QColor controlPort{0xE5, 0x8B, 0x82};
// Gate symbols sit on dark cards even when the canvas is light.
inline const QColor logic = theme::semanticColors(theme::Mode::gray).focus;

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
    static const Background gray{0x15191f, 0x1e252c, 0x2a3440, foreground, muted};
    static const Background black{Qt::black, 0x101418, 0x212831, foreground, muted};
    static const Background light{0xf8fafc, 0xe9eef3, 0xd3dce6, 0x192135, 0x526079};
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
