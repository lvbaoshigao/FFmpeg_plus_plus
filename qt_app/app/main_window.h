#pragma once

#include <QMainWindow>
#include <QString>

class QAction;
class QLabel;
class QListWidget;
class QPropertyAnimation;
class QStackedWidget;
class QDockWidget;

namespace ffmpegpp::app {
class EditorWorkspace;
class MainWindow final : public QMainWindow {
    Q_OBJECT
public:
    explicit MainWindow(QWidget* parent = nullptr);
    void navigateTo(int index);
    void setPluginsEnabled(bool enabled);
    EditorWorkspace* editor() const { return editor_; }
protected:
    void closeEvent(QCloseEvent*) override;

private:
    void createMenus();
    void createToolbar();
    void createNavigation();
    void createEditorRouter();
    void createDocks();
    void createActions();
    void setZoom(int percentage);
    void toggleNavigation();
    QWidget* makePlaceholder(const QString& title, const QString& detail);
    QWidget* makeEditorPage();

    EditorWorkspace* editor_ = nullptr;
    QWidget* navigationPane_ = nullptr;
    QListWidget* navigation_ = nullptr;
    QStackedWidget* router_ = nullptr;
    QDockWidget* propertiesDock_ = nullptr;
    QDockWidget* toolboxDock_ = nullptr;
    QPropertyAnimation* navigationAnimation_ = nullptr;
    QLabel* zoomLabel_ = nullptr;
    QLabel* documentLabel_ = nullptr;
    QAction* collapseNavigationAction_ = nullptr;
    int zoom_ = 100;
    bool navigationCollapsed_ = false;
    bool pluginsEnabled_ = false;
};
}
