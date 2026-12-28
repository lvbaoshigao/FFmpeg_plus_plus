#pragma once

#include <QHBoxLayout>
#include <QString>

class QComboBox;
class QLabel;

namespace ffmpegpp::theme {
// Keep the label and selector in the same row, including on narrow docks.
[[nodiscard]] QHBoxLayout* comboRow(QComboBox* combo, QLabel* label);
[[nodiscard]] QHBoxLayout* comboRow(QComboBox* combo, const QString& title);
} // namespace ffmpegpp::theme
