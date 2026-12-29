#pragma once
#include <QRect>
#include <QString>
#include <optional>
class QWidget;
namespace ffmpegpp::app {
std::optional<QRect> selectCrop(QWidget* parent, const QString& path, QSize source, QRect initial);
}
