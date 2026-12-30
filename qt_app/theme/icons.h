#pragma once

#include <QIcon>
#include <QColor>
#include <QRectF>
class QPainter;

namespace ffmpegpp::theme {
// Small, bundled outline icons: no platform icon theme or font dependency.
enum class Icon {
    Menu, Projects, Queue, Library, Settings, Plugin, NewFile, Open, Save,
    Undo, Redo, Import, Export, Search, Plus, Minus, Fit, Grid, Info, Check,
    Video, Audio, Image, Node, Link, ChevronLeft, ChevronRight, External,
    Clock, Copy, Trash, Close, Warning, Sliders, PanelLeft, PanelRight, Play, Stop,
    Minimize, Maximize, Restore, WindowClose, Pause, More, Upload, Refresh, Market, Select, Keyboard,
    Assistant, Storage, Updates, Logs, Exit,
    LogicAnd, LogicOr, LogicNot, LogicNand, LogicNor, LogicXor, LogicXnor
};
[[nodiscard]] QIcon icon(Icon symbol);
[[nodiscard]] QIcon primaryIcon(Icon symbol);
[[nodiscard]] QIcon appIcon();
[[nodiscard]] QIcon logicGateIcon(const QString& name);
// Uses the main Flutter UI's seven MIT-licensed Tabler SVGs. Cached parsing is bounded.
[[nodiscard]] bool drawLogicGate(QPainter& painter, const QString& name, const QRectF& bounds, QColor color);
}
