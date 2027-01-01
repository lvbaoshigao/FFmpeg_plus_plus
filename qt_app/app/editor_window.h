#pragma once

#include <QHash>
#include <QKeySequence>
#include <QList>
#include <QMainWindow>
#include <QMetaObject>
#include <QPointer>
#include <QString>

class QAction;
class QCloseEvent;
class QDockWidget;
class QHideEvent;
class QLabel;
class QMenu;
class QStackedWidget;
class QTabWidget;
class QToolBar;
class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;

// Independent, owner-associated editor window. Closing the native window hides
// it so its documents can be reopened; tab removal is the document close action.
class EditorWindow final : public QMainWindow {
    Q_OBJECT
public:
    explicit EditorWindow(EditorWorkspace* initial, QWidget* owner = nullptr);
    ~EditorWindow() override;

    [[nodiscard]] QTabWidget* tabs() const noexcept { return tabs_; }
    [[nodiscard]] EditorWorkspace* activeEditor() const noexcept;

    [[nodiscard]] EditorWorkspace* createDocumentTab();
    [[nodiscard]] EditorWorkspace* openProjectTab(const QString& path, QString* error);
    void activateEditor(EditorWorkspace* editor);
    [[nodiscard]] bool confirmCloseAllDocuments();
    void refreshPlugins(const QString& root, bool enabled);
    void applyPreferencesToDocuments();
    void setPluginMenuAvailable(bool enabled);
    // The window takes ownership of the supplied chat widget.
    void setAiChatForActive(QWidget* chat);

    // Returned menu is owned by this window; callers may inspect it before use.
    [[nodiscard]] QMenu* createTabContextMenu(int index);
    QMenu* createPopupMenu() override;

signals:
    void activeEditorChanged(ffmpegpp::app::EditorWorkspace* editor);
    void enqueueRequested(ffmpegpp::app::EditorWorkspace* editor);
    void navigateRequested(int route);
    void settingsRequested();
    void enablePluginsRequested();
    void disablePluginsRequested();
    void refreshPluginsRequested();
    void aiChatRequested(ffmpegpp::app::EditorWorkspace* editor);

protected:
    void closeEvent(QCloseEvent* event) override;
    void hideEvent(QHideEvent* event) override;
    void changeEvent(QEvent* event) override;
    bool eventFilter(QObject* watched, QEvent* event) override;

private:
    struct DocumentUi {
        QPointer<EditorWorkspace> editor;
        QPointer<QDockWidget> libraryDock;
        QPointer<QWidget> propertyPanel;
        QString originalLibraryObjectName;
        quint64 ordinal = 0;
        bool propertiesVisible = false;
        bool libraryVisible = false;
        bool aiVisible = false;
    };
    struct HiddenNavigationWidget {
        QPointer<QWidget> widget;
        Qt::Edge edge;
    };

    void createDocks();
    void saveWindowLayout();
    void createActions();
    void createMenus();
    void createToolbar();
    void registerDocument(EditorWorkspace* editor, bool pinned);
    void unregisterDocument(EditorWorkspace* editor);
    [[nodiscard]] bool closeDocumentTab(int index);
    void closeOtherTabs(EditorWorkspace* keep);
    void closeTabsToRight(EditorWorkspace* boundary);
    void updatePinnedTabButton();
    void updateTabTitle(EditorWorkspace* editor);
    void updateWindowTitle();
    void syncCommandActions();
    void syncCommandAction(const QString& key);
    void syncViewActions();
    void syncZoomValue();
    void hideNavigationChrome();
    void revealNavigationChrome(Qt::Edge edge);
    void restoreNavigationChrome();
    void syncCanvasRevealEdges();
    void syncAiDock();
    void syncFileActions();
    void validateActiveEditor();
    void refreshWindowShortcuts();
    QAction* addWindowAction(const QString& text, const QString& name);
    QAction* createCommandAction(const QString& key);

    QPointer<EditorWorkspace> pinnedEditor_;
    QPointer<EditorWorkspace> activeEditor_;
    QTabWidget* tabs_ = nullptr;
    QDockWidget* propertiesDock_ = nullptr;
    QStackedWidget* propertiesStack_ = nullptr;
    QDockWidget* aiDock_ = nullptr;
    QStackedWidget* aiStack_ = nullptr;
    QToolBar* toolbar_ = nullptr;
    QLabel* zoomValue_ = nullptr;
    QAction* newTabAction_ = nullptr;
    QAction* openAction_ = nullptr;
    QAction* saveAction_ = nullptr;
    QAction* saveAsAction_ = nullptr;
    QAction* importAction_ = nullptr;
    QAction* exportAction_ = nullptr;
    QAction* enqueueAction_ = nullptr;
    QAction* closeWindowAction_ = nullptr;
    QAction* gridAction_ = nullptr;
    QAction* miniMapAction_ = nullptr;
    QAction* propertiesAction_ = nullptr;
    QAction* libraryAction_ = nullptr;
    QAction* aiAction_ = nullptr;
    QAction* navigatePluginsAction_ = nullptr;
    QAction* refreshPluginsAction_ = nullptr;
    QAction* fullScreenAction_ = nullptr;
    QHash<QString, QAction*> commandActions_;
    QHash<QString, QMetaObject::Connection> commandActionConnections_;
    QHash<EditorWorkspace*, DocumentUi> documentUi_;
    QHash<EditorWorkspace*, QPointer<QWidget>> aiChats_;
    QList<HiddenNavigationWidget> hiddenNavigationWidgets_;
    QString pluginRoot_;
    quint64 nextDocumentOrdinal_ = 1;
    bool pluginStateKnown_ = false;
    bool pluginsEnabled_ = false;
    bool syncingDocks_ = false;
};

} // namespace ffmpegpp::app
