#pragma once

#include <QMenuBar>
#include <QPointer>

class QMainWindow;
class QToolButton;

namespace ffmpegpp::app {

// Keep real QMenuBar actions, mnemonics and overflow handling in the caption.
class WindowBar final : public QMenuBar {
    Q_OBJECT
public:
    enum class Mode { Workspace, Settings, Dialog };
    static constexpr int workspaceHeight = 34;
    static constexpr int dialogHeight = (workspaceHeight * 3 + 2) / 4;
    explicit WindowBar(QWidget* owner, Mode mode = Mode::Workspace);
    void setBrandVisible(bool visible);
    void setCaptionVisible(bool visible);
    void setCenterWidget(QWidget* widget);
    void setCenterVisible(bool visible);

signals:
    void settingsRequested();
    void backRequested();

protected:
    bool event(QEvent*) override;
    bool eventFilter(QObject* watched, QEvent* event) override;
    void paintEvent(QPaintEvent* event) override;
    void mousePressEvent(QMouseEvent* event) override;
    void mouseMoveEvent(QMouseEvent* event) override;
    void mouseReleaseEvent(QMouseEvent* event) override;
    void mouseDoubleClickEvent(QMouseEvent* event) override;

private:
    class ResizeHandle;
    void toggleMaximized();
    void updateFrame(bool stateChanged);
    void updateMetrics();
    QRect captionArea() const;
    void updateCenter();
    QPointer<QWidget> center_;
    bool centerVisible_ = false;
    QToolButton* maximize_ = nullptr;
    QList<ResizeHandle*> handles_;
    QPoint dragOffset_;
    bool pressed_ = false;
    bool moving_ = false;
    bool brandVisible_ = false;
    bool captionVisible_ = true;
};

void installDialogWindowDecorations();

} // namespace ffmpegpp::app
