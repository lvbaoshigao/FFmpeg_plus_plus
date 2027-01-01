#include "icons.h"

#include <QApplication>
#include <algorithm>
#include <QCache>
#include <QFile>
#include <QIconEngine>
#include <QPainter>
#include <QPainterPath>
#include <QPalette>
#include <QPixmap>
#include <QResource>
#include <QSvgRenderer>
#include <initializer_list>
#include <mutex>

static void initializeFfmpegppThemeAppIconResource() {
    static std::once_flag initialized;
    std::call_once(initialized, [] { Q_INIT_RESOURCE(ffmpegpp_theme_app_icon); });
}

namespace ffmpegpp::theme {
namespace {
// Keep the parsed vectors so that each display uses its own device scale.
void paintTabler(QPainter* painter, Icon symbol, const char* name, const char* variant = "outline") {
    const auto color = painter->pen().color();
    const auto key = (quint64(symbol) << 32) | color.rgba();
    static thread_local QCache<quint64, QSvgRenderer> renderers(64);
    auto* renderer = renderers.object(key);
    if (!renderer) {
        initializeFfmpegppThemeAppIconResource();
        QFile file(QStringLiteral(":/ffmpegpp/tabler/%1/%2.svg").arg(QLatin1String(variant), QLatin1String(name)));
        if (!file.open(QIODevice::ReadOnly)) return;
        renderer = new QSvgRenderer(file.readAll().replace("currentColor", color.name().toLatin1()));
        renderers.insert(key, renderer);
    }
    renderer->render(painter, QRectF(0, 0, 24, 24));
}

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
        case Icon::Menu: paintTabler(painter, symbol_, "list-details"); break;
        case Icon::Projects: paintTabler(painter, symbol_, "layout-grid"); break;
        case Icon::Queue: paintTabler(painter, symbol_, "playlist"); break;
        case Icon::Library: paintTabler(painter, symbol_, "cards"); break;
        case Icon::Settings: paintTabler(painter, symbol_, "settings"); break;
        case Icon::Plugin: paintTabler(painter, symbol_, "puzzle"); break;
        case Icon::Open: paintTabler(painter, symbol_, "folder-open"); break;
        case Icon::Search: paintTabler(painter, symbol_, "search"); break;
        case Icon::Sliders: paintTabler(painter, symbol_, "adjustments-horizontal"); break;
        case Icon::Keyboard: paintTabler(painter, symbol_, "keyboard"); break;
        case Icon::Node: paintTabler(painter, symbol_, "sitemap"); break;
        case Icon::PanelLeft: paintTabler(painter, symbol_, "layout-sidebar"); break;
        case Icon::Assistant: paintTabler(painter, symbol_, "robot"); break;
        case Icon::Storage: paintTabler(painter, symbol_, "database"); break;
        case Icon::Updates: paintTabler(painter, symbol_, "cloud-download"); break;
        case Icon::Logs: box(5,3,14,18); line(8,8,16,8); line(8,12,16,12); line(8,16,13,16); break;
        case Icon::Exit: paintTabler(painter, symbol_, "power"); break;
        case Icon::Star: paintTabler(painter, symbol_, "star"); break;
        case Icon::StarFilled: paintTabler(painter, symbol_, "star", "filled"); break;
        case Icon::LogicAnd: paintTabler(painter, symbol_, "logic-and"); break;
        case Icon::LogicOr: paintTabler(painter, symbol_, "logic-or"); break;
        case Icon::LogicNot: paintTabler(painter, symbol_, "logic-not"); break;
        case Icon::LogicNand: paintTabler(painter, symbol_, "logic-nand"); break;
        case Icon::LogicNor: paintTabler(painter, symbol_, "logic-nor"); break;
        case Icon::LogicXor: paintTabler(painter, symbol_, "logic-xor"); break;
        case Icon::LogicXnor: paintTabler(painter, symbol_, "logic-xnor"); break;

        case Icon::Import: paintTabler(painter, symbol_, "file-import"); break;
        case Icon::Export: paintTabler(painter, symbol_, "file-export"); break;
        case Icon::Market: paintTabler(painter, symbol_, "building-store"); break;
        case Icon::NewFile: path({{14,3},{5,3},{5,21},{19,21},{19,8},{14,3},{14,8},{19,8}}); line(9,14,15,14); line(12,11,12,17); break;
        case Icon::Save: path({{4,3},{17,3},{21,7},{21,21},{3,21},{3,3},{4,3}}); box(7,3,9,6,0); box(7,14,10,7,1); break;
        case Icon::Undo: path({{8,4},{3,9},{8,14}}); path({{3,9},{14,9}}); painter->drawArc(QRectF(8,9,12,12),90*16,-200*16); break;
        case Icon::Redo: path({{16,4},{21,9},{16,14}}); line(21,9,10,9); painter->drawArc(QRectF(4,9,12,12),90*16,200*16); break;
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
        case Icon::Select: box(3,3,18,18,5); path({{7,12},{10,15},{17,8}}); break;
        case Icon::Minus: line(5,12,19,12); break;
        case Icon::Fit: path({{3,8},{3,3},{8,3}}); path({{16,3},{21,3},{21,8}}); path({{21,16},{21,21},{16,21}}); path({{8,21},{3,21},{3,16}}); box(8,8,8,8,1); break;
        case Icon::Grid: box(3,3,18,18); line(9,3,9,21); line(15,3,15,21); line(3,9,21,9); line(3,15,21,15); break;
        case Icon::Info: painter->drawEllipse(QPointF(12,12),9,9); line(12,11,12,17); painter->drawPoint(QPointF(12,7)); break;
        case Icon::Check: path({{4,12},{9,17},{20,6}}); break;
        case Icon::Video: box(3,5,13,14); path({{16,10},{21,7},{21,17},{16,14}}); break;
        case Icon::Audio: path({{9,17},{9,5},{20,3},{20,15}}); line(9,9,20,7); painter->drawEllipse(QRectF(3,15,6,5)); painter->drawEllipse(QRectF(14,13,6,5)); break;
        case Icon::Image: box(3,3,18,18); painter->drawEllipse(QPointF(8,8),1.5,1.5); path({{3,17},{9,11},{14,16},{17,13},{21,17}}); break;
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
    initializeFfmpegppThemeAppIconResource();
    return QIcon(QStringLiteral(":/ffmpegpp/app-icon.png"));
}

namespace {
const char* gateResource(const QString& name, Icon* symbol) {
    static constexpr const char* names[] = {"and", "or", "not", "nand", "nor", "xor", "xnor"};
    for (int i=0; i<7; ++i) if (name == QLatin1String(names[i])) {
        *symbol = static_cast<Icon>(int(Icon::LogicAnd) + i);
        static constexpr const char* resources[] = {"logic-and", "logic-or", "logic-not", "logic-nand", "logic-nor", "logic-xor", "logic-xnor"};
        return resources[i];
    }
    return nullptr;
}
}
QIcon logicGateIcon(const QString& name) {
    Icon symbol;
    return gateResource(name, &symbol) ? icon(symbol) : icon(Icon::Node);
}
bool drawLogicGate(QPainter& painter, const QString& name, const QRectF& bounds, QColor color) {
    Icon symbol;
    const auto* resource = gateResource(name, &symbol);
    if (!resource || bounds.isEmpty()) return false;
    painter.save();
    const auto side = qMin(bounds.width(), bounds.height());
    painter.translate(bounds.center() - QPointF(side/2, side/2));
    painter.scale(side/24., side/24.);
    painter.setPen(color);
    paintTabler(&painter, symbol, resource);
    painter.restore();
    return true;
}

void drawFavoriteStar(QPainter& painter, const QRectF& bounds, QColor color, bool filled) {
    painter.save();
    const qreal side = qMin(bounds.width(), bounds.height());
    painter.translate(bounds.x() + (bounds.width() - side) / 2, bounds.y() + (bounds.height() - side) / 2);
    painter.scale(side / 24, side / 24);
    painter.setPen(color);
    paintTabler(&painter, filled ? Icon::StarFilled : Icon::Star, "star", filled ? "filled" : "outline");
    painter.restore();
}
QIcon icon(Icon symbol) { return QIcon(new OutlineIconEngine(symbol)); }
QIcon primaryIcon(Icon symbol) { return QIcon(new OutlineIconEngine(symbol, true)); }
}
