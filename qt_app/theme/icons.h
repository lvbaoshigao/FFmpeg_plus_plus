#pragma once

#include <QIcon>
#include <QColor>
#include <QRectF>
class QPainter;

namespace ffmpegpp::theme {
// Bundled MIT Tabler artwork shared by controls and canvas glyphs.
enum class Icon {
    Menu, Projects, Queue, Library, Settings, Plugin, NewFile, Open, Save,
    Undo, Redo, Import, Export, Search, Plus, Minus, Fit, Grid, Info, Check,
    Video, Audio, Image, Node, Link, ChevronLeft, ChevronRight, External,
    Clock, Copy, Trash, Close, Warning, Sliders, PanelLeft, PanelRight, Play, Stop,
    Minimize, Maximize, Restore, WindowClose, Pause, More, Upload, Refresh, Market, Select, Keyboard,
    Assistant, Storage, Updates, Logs, Exit, Star, StarFilled,
    LogicAnd, LogicOr, LogicNot, LogicNand, LogicNor, LogicXor, LogicXnor
};
[[nodiscard]] QIcon icon(Icon symbol);
void drawIcon(QPainter& painter, Icon symbol, const QRectF& bounds, QColor color);
// Tabler Icons v3.36.0, MIT; the same SVGs are used by favorite badges and controls.
void drawFavoriteStar(QPainter& painter, const QRectF& bounds, QColor color, bool filled);
[[nodiscard]] QIcon primaryIcon(Icon symbol);
[[nodiscard]] QIcon appIcon();
[[nodiscard]] QIcon logicGateIcon(const QString& name);
// Uses the main Flutter UI's seven MIT-licensed Tabler SVGs. Cached parsing is bounded.
[[nodiscard]] bool drawLogicGate(QPainter& painter, const QString& name, const QRectF& bounds, QColor color);
}
