#pragma once

#include <QMainWindow>
#include <QMetaObject>
#include <QPointer>
#include <QString>

class QAction;
class QLabel;
class QLineEdit;
class QListWidget;
class QNetworkAccessManager;
class QStackedWidget;
class QDockWidget;
class QTimer;

namespace ffmpegpp::theme { class Sidebar; }

namespace ffmpegpp::app {
class HomePage;
class EditorWorkspace;
class TaskQueue;
class EditorWindow;
class MainWindow final : public QMainWindow {
    Q_OBJECT
public:
    explicit MainWindow(QWidget* parent = nullptr, QNetworkAccessManager* marketplaceNetwork = nullptr);
    ~MainWindow() override;
    void navigateTo(int index);
    void openPlugins(const QString& query = {});
    void setPluginsEnabled(bool enabled);
    void openSettingsWindow(const QString& section = {});
    EditorWorkspace* editor() const;
    EditorWindow* editorWindow() const { return editorWindow_; }
protected:
    void closeEvent(QCloseEvent*) override;
    void changeEvent(QEvent*) override;
    void resizeEvent(QResizeEvent*) override;
    bool eventFilter(QObject*, QEvent*) override;

private:
    void createNavigation();
    void openRecentProject(QString path);
    void showNodeEditor(EditorWorkspace* target);
    void createEditorRouter();
    void createActions();
    void createMenus();
    void showSettingsFor(QWidget* origin, const QString& section);
    void toggleNavigation();
    void updateNavigationWidth(bool animate = false);
    void updateEditorHeader();
    void updateEditorZoom(double scale);
    void showReadyStatus();
    void toggleLogPanel();
    void updateEditingMode();
    void ensureQuickModePage();
    void openConfiguredEditor();
    void openQuickConfiguredEditor();
    void enqueueEditorGraph(EditorWorkspace* workspace);
    void ensureRoute(int index);
    void trimRouteCache(int activeIndex, bool releaseInactive = false);
    void updateEditorLayout();
    bool quickEditorActive() const;
    QWidget* makeEditorPage();

    EditorWorkspace* editor_ = nullptr;
    EditorWindow* editorWindow_ = nullptr;
    QMetaObject::Connection documentConnection_;
    QMetaObject::Connection viewportConnection_;
    QMetaObject::Connection messageConnection_;
    TaskQueue* taskQueue_ = nullptr;
    QStackedWidget* editingModes_ = nullptr;
    QDockWidget* aiDock_ = nullptr;
    QDockWidget* logDock_ = nullptr;
    QPointer<QLineEdit> settingsSearch_;
    QPointer<QLineEdit> extensionSearch_;
    QPointer<QWidget> settingsWindow_;
    QTimer* idleCleanup_ = nullptr;
    QWidget* settingsOrigin_ = nullptr;
    HomePage* home_ = nullptr;
    theme::Sidebar* navigationPane_ = nullptr;
    QListWidget* navigation_ = nullptr;
    QStackedWidget* router_ = nullptr;
    QLabel* zoomLabel_ = nullptr;
    QLabel* documentLabel_ = nullptr;
    QAction* collapseNavigationAction_ = nullptr;
    bool showingReady_ = false;
    bool navigationCollapsed_ = false;
    bool compactNavigation_ = false;
    bool expandNarrowNavigation_ = false;
    bool pluginsEnabled_ = false;
    QPointer<QNetworkAccessManager> marketplaceNetwork_;
    QString pluginLocale_;
    bool temporaryQuickMode_ = false;
    bool followCanvasFit_ = true;
    QList<int> routeCache_;
};
}
