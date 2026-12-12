#include "theme.h"
#include <QApplication>
#include <QColor>
#include <QPalette>
#include <QStyleFactory>
namespace ffmpegpp::theme {
void applyDark(QApplication& application) {
    application.setStyle(QStyleFactory::create("Fusion"));
    QPalette palette;
    palette.setColor(QPalette::Window, QColor("#17171a"));
    palette.setColor(QPalette::Base, QColor("#242428"));
    palette.setColor(QPalette::AlternateBase, QColor("#303035"));
    palette.setColor(QPalette::WindowText, QColor("#f5f5f7"));
    palette.setColor(QPalette::Text, QColor("#f5f5f7"));
    palette.setColor(QPalette::Button, QColor("#303035"));
    palette.setColor(QPalette::ButtonText, QColor("#f5f5f7"));
    palette.setColor(QPalette::BrightText, QColor("#ffffff"));
    palette.setColor(QPalette::ToolTipBase, QColor("#303035"));
    palette.setColor(QPalette::ToolTipText, QColor("#f5f5f7"));
    palette.setColor(QPalette::PlaceholderText, QColor("#8e8e98"));
    palette.setColor(QPalette::Highlight, QColor("#5e6ad2"));
    palette.setColor(QPalette::HighlightedText, QColor("#ffffff"));
    palette.setColor(QPalette::Mid, QColor("#4a4a52"));
    palette.setColor(QPalette::Dark, QColor("#111114"));
    palette.setColor(QPalette::Light, QColor("#3b3b42"));
    application.setPalette(palette);
    application.setStyleSheet(QStringLiteral(
        "QMainWindow { background: #17171a; }"
        "QMenuBar, QToolBar { background: #242428; color: #f5f5f7; border: 0; }"
        "QMenu { background: #303035; color: #f5f5f7; border: 1px solid #4a4a52; }"
        "QMenu::item:selected { background: #5e6ad2; }"
        "QToolButton, QPushButton { min-height: 28px; padding: 4px 10px; }"
        "QDockWidget { color: #f5f5f7; }"
        "QDockWidget::title { background: #242428; padding: 7px 10px; }"
        "QStatusBar { background: #242428; color: #c5c5ce; }"));
}
}
