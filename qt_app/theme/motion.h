#pragma once

#include <QVariantAnimation>
#include <QWidget>

namespace ffmpegpp::theme {
// Animations change presentation only. The widget's current selection, focus
// and checked state remain authoritative, including during an interruption.
class Motion final : public QVariantAnimation {
    Q_OBJECT
public:
    Motion(QWidget* widget, const QString& name);
    static bool reduced();
    void play(qreal from, qreal to, int milliseconds);
    qreal valueOr(qreal settled) const;

protected:
    bool eventFilter(QObject* watched, QEvent* event) override;
    void updateState(State now, State before) override;
};

class Sidebar final : public QWidget {
public:
    explicit Sidebar(QWidget* parent);
    QWidget* contents() const { return contents_; }
    void setPanelWidth(int width, bool animate);
private:
    QWidget* contents_;
    Motion resize_{this, "sidebar_width"};
};

void reveal(QWidget* widget);
// Drop a cached entrance frame before showing new interactive content.
void finishReveal(QWidget* widget);
} // namespace ffmpegpp::theme
