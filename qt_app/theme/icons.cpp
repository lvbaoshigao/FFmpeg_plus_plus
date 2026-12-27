#include "icons.h"

#include <QApplication>
#include <algorithm>
#include <QIconEngine>
#include <QPainter>
#include <QPainterPath>
#include <QPalette>
#include <QPixmap>
#include <QResource>
#include <initializer_list>
#include <mutex>

static void initializeFfmpegppThemeAppIconResource() {
    Q_INIT_RESOURCE(ffmpegpp_theme_app_icon);
}

namespace ffmpegpp::theme {
namespace {
class OutlineIconEngine final : public QIconEngine {
public:
    explicit OutlineIconEngine(Icon symbol, bool primary = false) : symbol_(symbol), primary_(primary) {}
    QIconEngine* clone() const override { return new OutlineIconEngine(symbol_, primary_); }
    void paint(QPainter* painter, const QRect& rect, QIcon::Mode mode, QIcon::State) override {
        painter->save();
        const qreal side = std::min(rect.width(), rect.height());
        painter->translate(rect.x() + (rect.width() - side) / 2.0, rect.y() + (rect.height() - side) / 2.0);
        painter->scale(side / 24.0, side / 24.0);
        painter->setRenderHint(QPainter::Antialiasing);
        const auto palette = QApplication::palette();
        const auto group = mode == QIcon::Disabled ? QPalette::Disabled : QPalette::Active;
        const auto role = primary_ && mode != QIcon::Disabled ? QPalette::HighlightedText : QPalette::WindowText;
        painter->setPen(QPen(palette.color(group, role), 1.7, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        painter->setBrush(Qt::NoBrush);
        const auto line = [painter](qreal x1, qreal y1, qreal x2, qreal y2) { painter->drawLine(QPointF(x1,y1), QPointF(x2,y2)); };
        const auto path = [painter](std::initializer_list<QPointF> points) {
            QPainterPath shape; bool first = true;
            for (const auto point : points) { if (first) { shape.moveTo(point); first = false; } else shape.lineTo(point); }
            painter->drawPath(shape);
        };
        const auto box = [painter](qreal x,qreal y,qreal w,qreal h,qreal r=2) { painter->drawRoundedRect(QRectF(x,y,w,h),r,r); };
        switch (symbol_) {
        case Icon::Keyboard:
            box(2,5,20,14,2);
            for (int y : {9,12}) for (int x : {6,10,14,18}) line(x-0.3,y,x+0.3,y);
            line(8,15,16,15); break;
        case Icon::Menu: for (const int y : {6,12,18}) line(4,y,20,y); break;
        case Icon::Projects: box(3,3,7,7); box(14,3,7,7); box(3,14,7,7); box(14,14,7,7); break;
        case Icon::Queue: for (const int y : {6,12,18}) { line(8,y,21,y); painter->drawEllipse(QPointF(3,y),0.6,0.6); } break;
        case Icon::Library: box(5,7,16,14); path({{3,17},{3,3},{17,3}}); line(10,12,16,12); line(10,16,18,16); break;
        case Icon::Settings: {
            QPainterPath gear;
            for (int i = 0; i < 8; ++i) {
                QTransform rotate;
                rotate.translate(12, 12).rotate(i * 45);
                if (!i) gear.moveTo(rotate.map(QPointF(-2.3, -7.6)));
                gear.lineTo(rotate.map(QPointF(-1.6, -10)));
                gear.lineTo(rotate.map(QPointF(1.6, -10)));
                gear.lineTo(rotate.map(QPointF(2.3, -7.6)));
                gear.lineTo(rotate.map(QPointF(3.75, -7)));
            }
            gear.closeSubpath();
            painter->drawPath(gear);
            painter->drawEllipse(QPointF(12,12),3.2,3.2);
            break;
        }
        case Icon::Plugin: path({{4,9},{9,9},{9,6}}); painter->drawArc(QRectF(9,2,6,6),180*16,-270*16); path({{15,6},{15,9},{21,9},{21,15},{18,15}}); painter->drawArc(QRectF(15,15,6,6),90*16,270*16); path({{18,21},{4,21},{4,9}}); break;
        case Icon::NewFile: path({{14,3},{5,3},{5,21},{19,21},{19,8},{14,3},{14,8},{19,8}}); line(9,14,15,14); line(12,11,12,17); break;
        case Icon::Open: path({{3,18},{3,5},{9,5},{11,8},{21,8},{21,11}}); path({{3,20},{6,11},{22,11},{19,20},{3,20}}); break;
        case Icon::Save: path({{4,3},{17,3},{21,7},{21,21},{3,21},{3,3},{4,3}}); box(7,3,9,6,0); box(7,14,10,7,1); break;
        case Icon::Undo: path({{8,4},{3,9},{8,14}}); path({{3,9},{14,9}}); painter->drawArc(QRectF(8,9,12,12),90*16,-200*16); break;
        case Icon::Redo: path({{16,4},{21,9},{16,14}}); line(21,9,10,9); painter->drawArc(QRectF(4,9,12,12),90*16,200*16); break;
        case Icon::Import: box(3,3,18,18); line(12,5,12,15); path({{8,11},{12,15},{16,11}}); line(7,18,17,18); break;
        case Icon::Export: box(3,3,18,18); line(12,16,12,6); path({{8,10},{12,6},{16,10}}); line(7,18,17,18); break;
        case Icon::Search: painter->drawEllipse(QPointF(10.5,10.5),6.5,6.5); line(15,15,21,21); break;
        case Icon::Plus: line(5,12,19,12); line(12,5,12,19); break;
        case Icon::Play: path({{6,4},{20,12},{6,20},{6,4}}); break;
        case Icon::Stop: box(5,5,14,14,2); break;
        case Icon::Pause: line(8,5,8,19); line(16,5,16,19); break;
        case Icon::More:
            painter->setBrush(painter->pen().color()); painter->setPen(Qt::NoPen);
            for (const int x : {5,12,19}) painter->drawEllipse(QPointF(x,12),1.55,1.55);
            break;
        case Icon::Upload: path({{4,15},{4,20},{20,20},{20,15}}); line(12,15,12,3); path({{6,9},{12,3},{18,9}}); break;
        case Icon::Refresh:
            painter->drawArc(QRectF(4,4,16,16), 35*16, 275*16);
            path({{19,3},{19,8},{14,8}}); break;
        case Icon::Market:
            path({{4,12},{4,21},{20,21},{20,12}}); path({{3,9},{5,4},{19,4},{21,9}});
            for (const int x : {3,9,15}) painter->drawArc(QRectF(x,6,6,6),0,-180*16);
            line(9,9,10,4); line(15,9,14,4); path({{10,21},{10,16},{14,16},{14,21}}); break;
        case Icon::Select: box(3,3,18,18,5); path({{7,12},{10,15},{17,8}}); break;
        case Icon::Minus: line(5,12,19,12); break;
        case Icon::Fit: path({{3,8},{3,3},{8,3}}); path({{16,3},{21,3},{21,8}}); path({{21,16},{21,21},{16,21}}); path({{8,21},{3,21},{3,16}}); box(8,8,8,8,1); break;
        case Icon::Grid: box(3,3,18,18); line(9,3,9,21); line(15,3,15,21); line(3,9,21,9); line(3,15,21,15); break;
        case Icon::Info: painter->drawEllipse(QPointF(12,12),9,9); line(12,11,12,17); painter->drawPoint(QPointF(12,7)); break;
        case Icon::Check: path({{4,12},{9,17},{20,6}}); break;
        case Icon::Video: box(3,5,13,14); path({{16,10},{21,7},{21,17},{16,14}}); break;
        case Icon::Audio: path({{9,17},{9,5},{20,3},{20,15}}); line(9,9,20,7); painter->drawEllipse(QRectF(3,15,6,5)); painter->drawEllipse(QRectF(14,13,6,5)); break;
        case Icon::Image: box(3,3,18,18); painter->drawEllipse(QPointF(8,8),1.5,1.5); path({{3,17},{9,11},{14,16},{17,13},{21,17}}); break;
        case Icon::Node: box(3,4,7,6); box(14,14,7,6); path({{10,7},{17,7},{17,14}}); path({{7,10},{7,17},{14,17}}); break;
        case Icon::Link: painter->save(); painter->translate(12,12); painter->rotate(-40); box(-10,-4,12,8,4); box(-2,-4,12,8,4); painter->restore(); break;
        case Icon::ChevronLeft: path({{15,5},{8,12},{15,19}}); break;
        case Icon::ChevronRight: path({{9,5},{16,12},{9,19}}); break;
        case Icon::External: path({{10,4},{4,4},{4,20},{20,20},{20,14}}); path({{14,3},{21,3},{21,10}}); line(21,3,11,13); break;
        case Icon::Clock: painter->drawEllipse(QPointF(12,12),9,9); path({{12,6},{12,12},{16,15}}); break;
        case Icon::Copy: box(8,8,13,13); path({{4,16},{3,16},{3,3},{16,3},{16,4}}); break;
        case Icon::Trash: line(3,6,21,6); path({{8,6},{8,3},{16,3},{16,6}}); path({{5,6},{6,21},{18,21},{19,6}}); line(10,10,10,17); line(14,10,14,17); break;
        case Icon::Close: line(5,5,19,19); line(19,5,5,19); break;
        case Icon::WindowClose:
            if (mode == QIcon::Active) painter->setPen(QPen(Qt::white, 1.7));
            line(5,5,19,19); line(19,5,5,19); break;
        case Icon::Minimize: line(5,12,19,12); break;
        case Icon::Maximize: box(5,5,14,14,0.8); break;
        case Icon::Restore: box(5,8,11,11,0.8); path({{8,8},{8,5},{19,5},{19,16},{16,16}}); break;
        case Icon::Warning: path({{12,3},{22,21},{2,21},{12,3}}); line(12,9,12,14); painter->drawPoint(QPointF(12,18)); break;
        case Icon::Sliders: line(3,6,8,6); line(12,6,21,6); box(8,3,4,6,1); line(3,18,14,18); line(18,18,21,18); box(14,15,4,6,1); break;
        case Icon::PanelLeft: box(3,3,18,18); line(9,3,9,21); break;
        case Icon::PanelRight: box(3,3,18,18); line(15,3,15,21); break;
        }
        painter->restore();
    }
    QPixmap pixmap(const QSize& size, QIcon::Mode mode, QIcon::State state) override {
        if (size.isEmpty()) return {};
        // Smooth the small, diagonal strokes before compositing on any theme.
        const int factor = qMax(size.width(), size.height()) <= 48 ? 3 : 1;
        QPixmap result(size * factor);
        result.fill(Qt::transparent);
        QPainter painter(&result);
        paint(&painter, result.rect(), mode, state);
        painter.end();
        return factor == 1 ? result : result.scaled(size, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    }
    QPixmap scaledPixmap(const QSize& size, QIcon::Mode mode, QIcon::State state, qreal scale) override {
        // Qt 6.8+ supplies the requested logical size. Rasterize at device resolution.
        auto result = pixmap(size * scale, mode, state);
        result.setDevicePixelRatio(scale);
        return result;
    }
private:
    Icon symbol_;
    bool primary_;
};
}
QIcon appIcon() {
    static std::once_flag resourceInitialized;
    std::call_once(resourceInitialized, [] {
        initializeFfmpegppThemeAppIconResource();
    });
    return QIcon(QStringLiteral(":/ffmpegpp/app-icon.png"));
}

QIcon icon(Icon symbol) { return QIcon(new OutlineIconEngine(symbol)); }
QIcon primaryIcon(Icon symbol) { return QIcon(new OutlineIconEngine(symbol, true)); }
}
