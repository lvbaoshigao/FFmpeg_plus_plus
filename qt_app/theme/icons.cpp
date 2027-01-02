#include "icons.h"

#include <QApplication>
#include <algorithm>
#include <QCache>
#include <QFile>
#include <QIconEngine>
#include <QPainter>
#include <QPalette>
#include <QPixmap>
#include <QResource>
#include <QSvgRenderer>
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
    painter->save();
    painter->setOpacity(painter->opacity() * color.alphaF());
    renderer->render(painter, QRectF(0, 0, 24, 24));
    painter->restore();
}

// Every application glyph comes from the bundled MIT Tabler sources.
void paintSymbol(QPainter* painter, Icon symbol) {
    const char* name = nullptr;
    switch (symbol) {
    case Icon::Menu: name = "list-details"; break;
    case Icon::Projects: name = "layout-grid"; break;
    case Icon::Queue: name = "playlist"; break;
    case Icon::Library: name = "cards"; break;
    case Icon::Settings: name = "settings"; break;
    case Icon::Plugin: name = "puzzle"; break;
    case Icon::NewFile: name = "folder-plus"; break;
    case Icon::Open: name = "folder-open"; break;
    case Icon::Save: name = "device-floppy"; break;
    case Icon::Undo: name = "arrow-back-up"; break;
    case Icon::Redo: name = "arrow-forward-up"; break;
    case Icon::Import: name = "file-import"; break;
    case Icon::Export: name = "file-export"; break;
    case Icon::Search: name = "search"; break;
    case Icon::Plus: name = "plus"; break;
    case Icon::Minus: name = "minus"; break;
    case Icon::Fit: name = "maximize"; break;
    case Icon::Grid: name = "grid-dots"; break;
    case Icon::Info: name = "info-circle"; break;
    case Icon::Check: name = "check"; break;
    case Icon::Video: name = "video"; break;
    case Icon::Audio: name = "music"; break;
    case Icon::Image: name = "photo"; break;
    case Icon::Node: name = "sitemap"; break;
    case Icon::Link: name = "link"; break;
    case Icon::ChevronLeft: name = "chevron-left"; break;
    case Icon::ChevronRight: name = "chevron-right"; break;
    case Icon::External: name = "external-link"; break;
    case Icon::Clock: name = "clock"; break;
    case Icon::Copy: name = "copy"; break;
    case Icon::Trash: name = "trash"; break;
    case Icon::Close: name = "x"; break;
    case Icon::Warning: name = "alert-triangle"; break;
    case Icon::Sliders: name = "adjustments-horizontal"; break;
    case Icon::PanelLeft: name = "layout-sidebar"; break;
    case Icon::PanelRight: name = "layout-sidebar"; break;
    case Icon::Play: name = "player-play"; break;
    case Icon::Stop: name = "player-stop"; break;
    case Icon::Minimize: name = "minus"; break;
    case Icon::Maximize: name = "maximize"; break;
    case Icon::Restore: name = "layers-intersect"; break;
    case Icon::WindowClose: name = "x"; break;
    case Icon::Pause: name = "player-pause"; break;
    case Icon::More: name = "dots"; break;
    case Icon::Upload: name = "upload"; break;
    case Icon::Refresh: name = "refresh"; break;
    case Icon::Market: name = "building-store"; break;
    case Icon::Select: name = "select-all"; break;
    case Icon::Keyboard: name = "keyboard"; break;
    case Icon::Assistant: name = "robot"; break;
    case Icon::Storage: name = "database"; break;
    case Icon::Updates: name = "cloud-download"; break;
    case Icon::Logs: name = "file-text"; break;
    case Icon::Exit: name = "power"; break;
    case Icon::Star: name = "star"; break;
    case Icon::StarFilled: name = "star"; break;
    case Icon::LogicAnd: name = "logic-and"; break;
    case Icon::LogicOr: name = "logic-or"; break;
    case Icon::LogicNot: name = "logic-not"; break;
    case Icon::LogicNand: name = "logic-nand"; break;
    case Icon::LogicNor: name = "logic-nor"; break;
    case Icon::LogicXor: name = "logic-xor"; break;
    case Icon::LogicXnor: name = "logic-xnor"; break;
    }
    if (!name) return;
    painter->save();
    if (symbol == Icon::PanelRight) {
        painter->translate(24, 0);
        painter->scale(-1, 1);
    }
    paintTabler(painter, symbol, name, symbol == Icon::StarFilled ? "filled" : "outline");
    painter->restore();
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
        if (symbol_ == Icon::WindowClose && mode == QIcon::Active)
            painter->setPen(Qt::white);
        paintSymbol(painter, symbol_);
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
void drawIcon(QPainter& painter, Icon symbol, const QRectF& bounds, QColor color) {
    if (bounds.isEmpty()) return;
    painter.save();
    const auto side = qMin(bounds.width(), bounds.height());
    painter.translate(bounds.center() - QPointF(side / 2, side / 2));
    painter.scale(side / 24, side / 24);
    painter.setPen(color);
    paintSymbol(&painter, symbol);
    painter.restore();
}
QIcon icon(Icon symbol) { return QIcon(new OutlineIconEngine(symbol)); }
QIcon primaryIcon(Icon symbol) { return QIcon(new OutlineIconEngine(symbol, true)); }
}
