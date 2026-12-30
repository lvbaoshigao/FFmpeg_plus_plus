#pragma once

#include <QWidget>
#include <QTime>
#include <functional>

class QVBoxLayout;
class QLabel;
namespace ffmpegpp::app {
[[nodiscard]] QString homeGreeting(QTime localTime, int variation = 0);
// Kept alongside the editor so returning home never invalidates a document.
class HomePage final : public QWidget {
public:
    HomePage(QWidget* parent, std::function<void(int)> navigate,
             std::function<void(const QString&)> openFile);
    void refreshRecent();
protected:
    void resizeEvent(QResizeEvent*) override;
private:
    std::function<void(const QString&)> openFile_;
    QVBoxLayout* recent_ = nullptr;
    QWidget* body_ = nullptr;
    int visibleCount_ = 0;
    QLabel* greeting_ = nullptr;
    int greetingVariation_ = 0;
};
}
