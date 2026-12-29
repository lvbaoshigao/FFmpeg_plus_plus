#pragma once
#include <QColor>
#include <QDialog>
class QLineEdit;
class QPushButton;
namespace ffmpegpp::app {
class MonetPicker final : public QDialog {
    Q_OBJECT
public:
    MonetPicker(QColor color, QWidget* parent);
    QColor currentColor() const { return color_; }
    void setCurrentColor(QColor color);
signals:
    void currentColorChanged(QColor color);
private:
    void sync();
    QColor color_;
    int hue_ = 0, saturation_ = 0, value_ = 0;
    QLineEdit* hex_;
    QPushButton* apply_;
    QPushButton* swatch_;
    QWidget* field_;
    QWidget* spectrum_;
};
}
