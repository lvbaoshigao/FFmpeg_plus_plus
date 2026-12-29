#pragma once

#include <QLineEdit>

class QListWidget;
class QListWidgetItem;

namespace ffmpegpp::app {
class HomeSearch final : public QLineEdit {
    Q_OBJECT
public:
    explicit HomeSearch(QWidget* bar);
signals:
    void pluginRequested(const QString& query);
    void fileRequested(const QString& path);
    void settingRequested(const QString& query, const QString& panel);
protected:
    bool event(QEvent* event) override;
    bool eventFilter(QObject* watched, QEvent* event) override;
private:
    void refresh();
    void positionResults();
    void activateResult(QListWidgetItem* item, bool complete);
    QListWidget* results_;
};
} // namespace ffmpegpp::app
