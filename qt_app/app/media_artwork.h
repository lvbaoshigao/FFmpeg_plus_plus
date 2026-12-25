#pragma once

#include <QWidget>

namespace ffmpegpp::app {
// Decorative and resolution independent. Yield space to the action and text in short windows.
class MediaArtwork final : public QWidget {
public:
    enum Scene { Project, Queue, Graph };
    explicit MediaArtwork(Scene scene, QWidget* parent);
    QSize sizeHint() const override { return {236, 108}; }
protected:
    void paintEvent(QPaintEvent*) override;
private:
    Scene scene_;
};
}
