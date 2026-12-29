#pragma once

#include <QIcon>

namespace ffmpegpp::theme {
// Small, bundled outline icons: no platform icon theme or font dependency.
enum class Icon {
    Menu, Projects, Queue, Library, Settings, Plugin, NewFile, Open, Save,
    Undo, Redo, Import, Export, Search, Plus, Minus, Fit, Grid, Info, Check,
    Video, Audio, Image, Node, Link, ChevronLeft, ChevronRight, External,
    Clock, Copy, Trash, Close, Warning, Sliders, PanelLeft, PanelRight, Play, Stop,
    Minimize, Maximize, Restore, WindowClose, Pause, More, Upload, Refresh, Market, Select, Keyboard,
    Assistant, Storage, Updates, Logs, Exit
};
[[nodiscard]] QIcon icon(Icon symbol);
[[nodiscard]] QIcon primaryIcon(Icon symbol);
[[nodiscard]] QIcon appIcon();
}
