#pragma once

#include <QString>

namespace ffmpegpp::theme {
// Stable identifiers shared by two independent preferences. Never persist a
// translated label or a combo index.
enum class Mode { gray, black, light };

inline Mode modeFromId(QStringView id) {
    if (id == u"black") return Mode::black;
    if (id == u"light" || id == u"white") return Mode::light;
    return Mode::gray;
}
inline QString modeId(Mode mode) {
    if (mode == Mode::black) return QStringLiteral("black");
    if (mode == Mode::light) return QStringLiteral("light");
    return QStringLiteral("gray");
}
} // namespace ffmpegpp::theme
