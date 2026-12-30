#pragma once

#include <QLineEdit>
#include <QPointer>
#include <functional>

class QListWidget;
class QListWidgetItem;
class QDialog;

namespace ffmpegpp::app {
struct HomeSearchResult {
    QString command;
    QString title;
    QString hint;
    QString id;
};
class HomeSearch final : public QLineEdit {
    Q_OBJECT
public:
    explicit HomeSearch(QWidget* bar);
    using ContentSearch = std::function<QList<HomeSearchResult>(const QString&, const QString&)>;
    void setContentSearch(ContentSearch search) { contentSearch_ = std::move(search); }
signals:
    void searchActivated();
    void pluginRequested(const QString& query);
    void fileRequested(const QString& path);
    void settingRequested(const QString& query, const QString& panel);
    void resourceRequested(const QString& command, const QString& id, const QString& query);
protected:
    bool event(QEvent* event) override;
    bool eventFilter(QObject* watched, QEvent* event) override;
private:
    void refresh();
    void positionResults();
    void activateResult(QListWidgetItem* item, bool complete);
    void showHelp();
    QListWidget* results_;
    ContentSearch contentSearch_;
    QPointer<QDialog> help_;
};
} // namespace ffmpegpp::app
