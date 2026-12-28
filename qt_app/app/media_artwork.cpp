#include "media_artwork.h"

#include <QPainter>
#include <QPainterPath>

namespace ffmpegpp::app {
MediaArtwork::MediaArtwork(Scene scene, QWidget* parent) : QWidget(parent), scene_(scene) {
    setAttribute(Qt::WA_TransparentForMouseEvents);
    setSizePolicy(QSizePolicy::Preferred, QSizePolicy::Preferred);
    setMaximumHeight(sizeHint().height());
}

void MediaArtwork::paintEvent(QPaintEvent*) {
    if (height() < 42) return;
    QPainter p(this);
    p.setRenderHint(QPainter::Antialiasing);
    const qreal scale = qMin(width() / 236., height() / 108.);
    p.translate(width() / 2., height() / 2.);
    p.scale(scale, scale);
    p.translate(-118, -54);
    const QColor base = palette().base().color();
    const QColor primary = palette().link().color();
    const QColor supporting = palette().color(QPalette::LinkVisited);
    const auto tint = [](QColor c, int alpha) { c.setAlpha(alpha); return c; };
    const auto tile = [&](QRectF rect, QColor color) {
        p.setPen(QPen(tint(color, 185), 1.4));
        p.setBrush(base);
        p.drawRoundedRect(rect, 6, 6);
        p.setPen(Qt::NoPen);
        p.setBrush(tint(color, 35));
        p.drawRoundedRect(rect, 6, 6);
    };
    const auto play = [&](qreal x, qreal y) {
        p.setBrush(primary);
        p.drawPolygon(QPolygonF{{x - 4, y - 6}, {x + 6, y}, {x - 4, y + 6}});
    };
    const auto wave = [&](int x, int y, int count) {
        constexpr int heights[] = {2, 4, 3, 7, 5, 8, 4, 2, 3, 5, 3, 6, 4, 3, 2, 4};
        p.setPen(QPen(supporting, 2, Qt::SolidLine, Qt::RoundCap));
        for (int i = 0; i < count; ++i) {
            const int h = heights[i % 16];
            p.drawLine(x + 4 * i, y - h, x + 4 * i, y + h);
        }
    };
    if (scene_ == Graph) {
        for (int y : {30, 78}) {
            QPainterPath cable(QPointF(78, y));
            cable.cubicTo(116, y, 120, 54, 158, 54);
            p.setPen(QPen(y == 30 ? primary : supporting, 2));
            p.drawPath(cable);
        }
        tile({30, 14, 48, 32}, primary);
        play(54, 30);
        tile({30, 62, 48, 32}, supporting);
        wave(40, 78, 8);
        tile({158, 34, 48, 40}, primary);
        p.setPen(QPen(primary, 2, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        p.drawPolyline(QPolygonF{{174, 54}, {180, 60}, {190, 48}});
        return;
    }
    // A timeline ruler, two clips, a waveform and a single playhead.
    p.setPen(QPen(palette().mid().color(), 1));
    for (int x = 18; x <= 218; x += 5) p.drawLine(x, 21, x, x % 25 == 18 ? 14 : 18);
    tile({28, 29, 96, 28}, primary);
    play(76, 43);
    tile({129, 29, 69, 28}, primary);
    play(163, 43);
    tile({50, 62, 164, 26}, supporting);
    wave(60, 75, 37);
    const int cursor = scene_ == Queue ? 148 : 90;
    p.setPen(QPen(primary, 2));
    p.drawLine(cursor, 16, cursor, 96);
    p.setPen(Qt::NoPen);
    p.setBrush(primary);
    p.drawPolygon(QPolygonF{{-5, 0}, {5, 0}, {5, 6}, {0, 11}, {-5, 6}}.translated(cursor, 9));
}
}
