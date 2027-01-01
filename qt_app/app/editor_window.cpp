#include "editor_window.h"
#include "window_bar.h"
#include "shell_shortcuts.h"
#include <QApplication>
#include <QKeyEvent>

#include "editor_workspace.h"
#include "editor_preferences.h"
#include "general_settings.h"
#include "canvas_view.h"
#include "icons.h"
#include "motion.h"
#include "library_panel.hpp"
#include "property_panel.h"

#include <QAction>
#include <QCloseEvent>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDockWidget>
#include <QFileDialog>
#include <QFileInfo>
#include <QTextBrowser>
#include <QHBoxLayout>
#include <QHideEvent>
#include <QLabel>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QMessageBox>
#include <QPushButton>
#include <QSettings>
#include <QScopedValueRollback>
#include <QSignalBlocker>
#include <QSizePolicy>
#include <QStackedWidget>
#include <QStatusBar>
#include <QTabBar>
#include <QTabWidget>
#include <QToolBar>
#include <QToolButton>
#include <QVBoxLayout>
#include <QWidget>

namespace ffmpegpp::app {
namespace {
QString documentName(const EditorWorkspace* editor, quint64 ordinal) {
    const auto path = editor->documentPath();
    if (!path.isEmpty()) return QFileInfo(path).fileName();
    return QStringLiteral("%1 %2").arg(localize(QStringLiteral("未命名图文档"))).arg(ordinal);
}
}

EditorWindow::EditorWindow(EditorWorkspace* initial, QWidget* owner)
    : QMainWindow(owner, Qt::Window) {
    if (!initial) initial = new EditorWorkspace(nullptr);
    pinnedEditor_ = initial;

    setObjectName(QStringLiteral("node_editor_window"));
    setWindowTitle(QStringLiteral("节点编辑器"));
    setWindowIcon(theme::appIcon());
    setAttribute(Qt::WA_DeleteOnClose, false);
    setMinimumSize(760, 520);
    resize(1180, 760);

    tabs_ = new QTabWidget(this);
    tabs_->setObjectName(QStringLiteral("editor_document_tabs"));
    // Document names are user data. Only the generated name and title prefix are translated.
    tabs_->setProperty(general_settings::translationDataProperty, true);
    tabs_->setDocumentMode(true);
    tabs_->setMovable(true);
    tabs_->setTabsClosable(true);
    tabs_->setTabPosition(QTabWidget::North);
    setCentralWidget(tabs_);

    createDocks();
    createActions();
    auto* caption = new WindowBar(this);
    connect(caption, &WindowBar::settingsRequested, this, &EditorWindow::settingsRequested);
    createMenus();
    createToolbar();
    refreshWindowShortcuts();
    qApp->installEventFilter(this);

    auto* bar = tabs_->tabBar();
    bar->setContextMenuPolicy(Qt::CustomContextMenu);
    connect(bar, &QWidget::customContextMenuRequested, this, [this, bar](const QPoint& position) {
        const int index = bar->tabAt(position);
        if (auto* menu = createTabContextMenu(index)) {
            menu->exec(bar->mapToGlobal(position));
            menu->deleteLater();
        }
    });
    connect(bar, &QTabBar::tabMoved, this, [this](int, int) { updatePinnedTabButton(); });
    connect(tabs_, &QTabWidget::currentChanged, this, [this](int index) {
        activateEditor(qobject_cast<EditorWorkspace*>(tabs_->widget(index)));
        theme::reveal(tabs_->currentWidget());
    });
    connect(tabs_, &QTabWidget::tabCloseRequested, this, [this](int index) {
        (void)closeDocumentTab(index);
    });

    registerDocument(initial, true);
    const int index = tabs_->addTab(initial, theme::icon(theme::Icon::Node), {});
    updateTabTitle(initial);
    updatePinnedTabButton();
    tabs_->setCurrentIndex(index);
    activateEditor(initial);

    statusBar()->setObjectName(QStringLiteral("editor_status_bar"));
    statusBar()->setSizeGripEnabled(false);

    // Restore only after all docks (including the initial document's library) exist.
    QSettings settings;
    const auto geometry = settings.value(QStringLiteral("editor/windowGeometry")).toByteArray();
    if (!geometry.isEmpty()) restoreGeometry(geometry);
    const auto dockState = settings.value(QStringLiteral("editor/dockState")).toByteArray();
    if (!dockState.isEmpty()) restoreState(dockState, 1);

    if (auto it = documentUi_.find(activeEditor_); it != documentUi_.end()) {
        it->propertiesVisible = !propertiesDock_->isHidden();
        it->libraryVisible = it->libraryDock && !it->libraryDock->isHidden();
        // AI chats are transient and are not restored with the editor window.
        it->aiVisible = false;
    }
    syncAiDock();
    syncViewActions();
    const QSignalBlocker fullScreenBlocker(fullScreenAction_);
    fullScreenAction_->setChecked(isFullScreen());
}

EditorWorkspace* EditorWindow::activeEditor() const noexcept {
    return activeEditor_.data();
}

EditorWindow::~EditorWindow() {
    if (qApp) qApp->removeEventFilter(this);
    saveWindowLayout();
    const auto editors = documentUi_.keys();
    for (auto* editor : editors) {
        if (editor) unregisterDocument(editor);
    }
}

void EditorWindow::createDocks() {
    propertiesDock_ = new QDockWidget(QStringLiteral("属性"), this);
    propertiesDock_->setObjectName(QStringLiteral("properties_dock"));
    propertiesDock_->setFeatures(QDockWidget::DockWidgetClosable |
                                 QDockWidget::DockWidgetMovable |
                                 QDockWidget::DockWidgetFloatable);
    propertiesStack_ = new QStackedWidget(propertiesDock_);
    propertiesStack_->setObjectName(QStringLiteral("editor_properties_pages"));
    propertiesDock_->setWidget(propertiesStack_);
    addDockWidget(Qt::RightDockWidgetArea, propertiesDock_);
    propertiesDock_->hide();
    connect(propertiesDock_, &QDockWidget::visibilityChanged, this, [this](bool visible) {
        if (syncingDocks_ || !isVisible() || !activeEditor_) return;
        auto it = documentUi_.find(activeEditor_);
        if (it != documentUi_.end()) it->propertiesVisible = visible;
        syncViewActions();
    });

    aiDock_ = new QDockWidget(QStringLiteral("AI 助手"), this);
    aiDock_->setObjectName(QStringLiteral("ai_chat_dock"));
    aiDock_->setAllowedAreas(Qt::LeftDockWidgetArea | Qt::RightDockWidgetArea);
    aiStack_ = new QStackedWidget(aiDock_);
    aiStack_->setObjectName(QStringLiteral("editor_ai_chat_pages"));
    aiDock_->setWidget(aiStack_);
    addDockWidget(Qt::RightDockWidgetArea, aiDock_);
    aiDock_->hide();
    // The shared dock's built-in toggle bypasses lazy creation and targets every chat.
    aiDock_->toggleViewAction()->setVisible(false);
}

QAction* EditorWindow::addWindowAction(const QString& text, const QString& name) {
    auto* action = new QAction(text, this);
    action->setObjectName(name);
    addAction(action);
    return action;
}

QAction* EditorWindow::createCommandAction(const QString& key) {
    auto* action = addWindowAction(QString(), QStringLiteral("editor_action_%1").arg(key));
    commandActions_.insert(key, action);
    connect(action, &QAction::triggered, this, [this, key](bool) {
        if (!activeEditor_) return;
        if (auto* source = activeEditor_->commands()->action(key)) source->trigger();
    });
    return action;
}

void EditorWindow::createActions() {
    newTabAction_ = addWindowAction(QStringLiteral("新建标签"), QStringLiteral("editor_action_new_tab"));
    newTabAction_->setIcon(theme::icon(theme::Icon::NewFile));
    connect(newTabAction_, &QAction::triggered, this, [this] { (void)createDocumentTab(); });

    openAction_ = addWindowAction(QStringLiteral("打开"), QStringLiteral("editor_action_open"));
    openAction_->setIcon(theme::icon(theme::Icon::Open));
    connect(openAction_, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->chooseOpen();
    });

    saveAction_ = addWindowAction(QStringLiteral("保存"), QStringLiteral("editor_action_save"));
    saveAction_->setIcon(theme::icon(theme::Icon::Save));
    connect(saveAction_, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->chooseSave();
    });

    saveAsAction_ = addWindowAction(QStringLiteral("另存为"), QStringLiteral("editor_action_save_as"));
    saveAsAction_->setIcon(theme::icon(theme::Icon::Save));
    connect(saveAsAction_, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->chooseSave(true);
    });

    importAction_ = addWindowAction(QStringLiteral("导入 FPPX"), QStringLiteral("editor_action_import_fppx"));
    importAction_->setIcon(theme::icon(theme::Icon::Import));
    connect(importAction_, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->chooseImport();
    });

    exportAction_ = addWindowAction(QStringLiteral("导出 FPPX"), QStringLiteral("editor_action_export_fppx"));
    exportAction_->setIcon(theme::icon(theme::Icon::Export));
    connect(exportAction_, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->chooseExport();
    });

    auto* restoreDraft = addWindowAction(QStringLiteral("恢复上次自动草稿"), QStringLiteral("editor_action_restore_draft"));
    connect(restoreDraft, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->restoreLastDraft();
    });

    closeWindowAction_ = addWindowAction(QStringLiteral("隐藏编辑器窗口"), QStringLiteral("editor_action_hide_window"));
    connect(closeWindowAction_, &QAction::triggered, this, [this] { close(); });

    enqueueAction_ = addWindowAction(QStringLiteral("加入任务队列"), QStringLiteral("editor_action_enqueue"));
    connect(enqueueAction_, &QAction::triggered, this, [this] {
        if (activeEditor_) emit enqueueRequested(activeEditor_);
    });

    auto* undo = createCommandAction(QStringLiteral("undo"));
    undo->setIcon(theme::icon(theme::Icon::Undo));
    auto* redo = createCommandAction(QStringLiteral("redo"));
    redo->setIcon(theme::icon(theme::Icon::Redo));
    auto* remove = createCommandAction(QStringLiteral("delete"));
    remove->setIcon(theme::icon(theme::Icon::Trash));
    createCommandAction(QStringLiteral("selectAll"));
    createCommandAction(QStringLiteral("deselect"));
    createCommandAction(QStringLiteral("duplicate"));
    auto* copy = createCommandAction(QStringLiteral("copy"));
    copy->setIcon(theme::icon(theme::Icon::Copy));
    createCommandAction(QStringLiteral("paste"));
    auto* fit = createCommandAction(QStringLiteral("fit"));
    fit->setIcon(theme::icon(theme::Icon::Fit));
    createCommandAction(QStringLiteral("hideLogic"));
    auto* probe = createCommandAction(QStringLiteral("probeMode"));
    probe->setIcon(theme::icon(theme::Icon::Search));

    gridAction_ = addWindowAction(QStringLiteral("显示网格"), QStringLiteral("editor_action_toggle_grid"));
    gridAction_->setCheckable(true);
    gridAction_->setIcon(theme::icon(theme::Icon::Grid));
    connect(gridAction_, &QAction::toggled, this, [this](bool visible) {
        for (auto& document : documentUi_)
            if (document.editor) document.editor->canvas()->setGridVisible(visible);
        QSettings().setValue(QStringLiteral("editor/showGrid"), visible);
        syncViewActions();
    });

    miniMapAction_ = addWindowAction(QStringLiteral("显示小地图"), QStringLiteral("editor_action_toggle_minimap"));
    miniMapAction_->setCheckable(true);
    connect(miniMapAction_, &QAction::toggled, this, [this](bool visible) {
        for (auto& document : documentUi_)
            if (document.editor) document.editor->canvas()->setMiniMapVisible(visible);
        QSettings().setValue(QStringLiteral("editor/showMinimap"), visible);
        syncViewActions();
    });

    propertiesAction_ = addWindowAction(QStringLiteral("显示属性面板"), QStringLiteral("editor_action_toggle_properties"));
    propertiesAction_->setCheckable(true);
    propertiesAction_->setIcon(theme::icon(theme::Icon::PanelRight));
    connect(propertiesAction_, &QAction::toggled, this, [this](bool visible) {
        restoreNavigationChrome();
        if (!activeEditor_) return;
        auto it = documentUi_.find(activeEditor_);
        if (it == documentUi_.end()) return;
        it->propertiesVisible = visible;
        syncingDocks_ = true;
        propertiesDock_->setVisible(visible);
        if (visible) theme::reveal(propertiesDock_->widget());
        if (visible) propertiesDock_->raise();
        syncingDocks_ = false;
    });

    libraryAction_ = addWindowAction(QStringLiteral("显示节点库"), QStringLiteral("editor_action_toggle_node_library"));
    libraryAction_->setCheckable(true);
    libraryAction_->setIcon(theme::icon(theme::Icon::Library));
    connect(libraryAction_, &QAction::toggled, this, [this](bool visible) {
        restoreNavigationChrome();
        if (!activeEditor_) return;
        auto it = documentUi_.find(activeEditor_);
        if (it == documentUi_.end() || !it->libraryDock) return;
        it->libraryVisible = visible;
        syncingDocks_ = true;
        it->libraryDock->setVisible(visible);
        if (visible) theme::reveal(it->libraryDock->widget());
        if (visible) it->libraryDock->raise();
        syncingDocks_ = false;
    });

    aiAction_ = addWindowAction(QStringLiteral("显示 AI 助手"), QStringLiteral("editor_action_toggle_ai_chat"));
    aiAction_->setIcon(theme::icon(theme::Icon::Assistant));
    aiAction_->setCheckable(true);
    connect(aiAction_, &QAction::toggled, this, [this](bool visible) {
        restoreNavigationChrome();
        if (!visible) {
            aiDock_->close();
            return;
        }
        const auto editor = activeEditor_;
        if (!editor) return;
        if (!aiChats_.value(editor)) emit aiChatRequested(editor);
        if (!editor || editor != activeEditor_) return;
        auto it = documentUi_.find(editor);
        if (it == documentUi_.end()) return;
        it->aiVisible = !aiChats_.value(editor).isNull();
        syncAiDock();
    });

    fullScreenAction_ = addWindowAction(QStringLiteral("全屏"), QStringLiteral("editor_action_fullscreen"));
    fullScreenAction_->setCheckable(true);
    connect(fullScreenAction_, &QAction::toggled, this, [this](bool enabled) {
        if (enabled) showFullScreen(); else showNormal();
    });

    auto* zoomOut = addWindowAction(QStringLiteral("缩小画布"), QStringLiteral("editor_action_zoom_out"));
    zoomOut->setIcon(theme::icon(theme::Icon::Minus));
    connect(zoomOut, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->canvas()->zoomOut();
    });
    auto* zoomIn = addWindowAction(QStringLiteral("放大画布"), QStringLiteral("editor_action_zoom_in"));
    zoomIn->setIcon(theme::icon(theme::Icon::Plus));
    connect(zoomIn, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->canvas()->zoomIn();
    });

    for (auto* action : {undo, redo, remove, copy, fit, probe}) {
        action->setToolTip(action->text());
    }
}

void EditorWindow::createMenus() {
    auto* fileMenu = menuBar()->addMenu(QStringLiteral("文件(&F)"));
    fileMenu->setObjectName(QStringLiteral("menu_file"));
    fileMenu->addAction(newTabAction_);
    fileMenu->addAction(openAction_);
    fileMenu->addAction(saveAction_);
    fileMenu->addAction(saveAsAction_);
    fileMenu->addSeparator();
    fileMenu->addAction(importAction_);
    fileMenu->addAction(exportAction_);
    fileMenu->addAction(findChild<QAction*>(QStringLiteral("editor_action_restore_draft")));
    fileMenu->addSeparator();
    auto* bind = fileMenu->addAction(theme::icon(theme::Icon::Link), QStringLiteral("绑定源文件"), this, [this] {
        const auto target = activeEditor_;
        if (!target || target->busy()) return;
        const auto path = QFileDialog::getOpenFileName(this, localize(QStringLiteral("绑定任务源文件")));
        if (target && !target->busy() && !path.isEmpty()) target->setSource(path);
    });
    bind->setObjectName(QStringLiteral("editor_action_bind_source"));
    auto* container = fileMenu->addAction(QStringLiteral("新建媒体容器"), this, [this] {
        const auto target = activeEditor_;
        if (!target || target->busy()) return;
        const auto paths = QFileDialog::getOpenFileNames(this, localize(QStringLiteral("选择容器源文件（按编号顺序）")));
        if (target && !paths.isEmpty()) target->setContainerSources(paths);
    });
    container->setObjectName(QStringLiteral("editor_action_new_container"));
    fileMenu->addAction(enqueueAction_);
    fileMenu->addSeparator();
    fileMenu->addAction(closeWindowAction_);

    auto* editMenu = menuBar()->addMenu(QStringLiteral("编辑(&E)"));
    editMenu->setObjectName(QStringLiteral("menu_edit"));
    for (const auto& key : {QStringLiteral("undo"), QStringLiteral("redo"), QStringLiteral("delete")})
        editMenu->addAction(commandActions_.value(key));
    editMenu->addSeparator();
    for (const auto& key : {QStringLiteral("selectAll"), QStringLiteral("deselect"), QStringLiteral("copy"), QStringLiteral("paste"), QStringLiteral("duplicate")})
        editMenu->addAction(commandActions_.value(key));
    editMenu->addSeparator();
    auto* layoutMenu = editMenu->addMenu(QStringLiteral("对齐与布局"));
    layoutMenu->setObjectName(QStringLiteral("editor_layout_menu"));
    for (const auto* id : {"align_left", "align_hcenter", "align_right", "align_top", "align_vcenter", "align_bottom",
                           "", "distribute_h", "distribute_v", "", "auto_layout"}) {
        if (!*id) { layoutMenu->addSeparator(); continue; }
        auto* action = createCommandAction(QString::fromLatin1(id));
        action->setParent(layoutMenu);
        layoutMenu->addAction(action);
    }
    auto* validateAction = addWindowAction(QStringLiteral("校验流程"),
                                           QStringLiteral("editor_action_validate_graph"));
    validateAction->setIcon(theme::icon(theme::Icon::Check));
    connect(validateAction, &QAction::triggered, this, &EditorWindow::validateActiveEditor);
    editMenu->addAction(validateAction);

    auto* viewMenu = menuBar()->addMenu(QStringLiteral("视图(&V)"));
    viewMenu->setObjectName(QStringLiteral("menu_view"));
    viewMenu->addAction(commandActions_.value(QStringLiteral("fit")));
    auto* goToSource = addWindowAction(QStringLiteral("定位源节点"), QStringLiteral("editor_action_go_to_source"));
    connect(goToSource, &QAction::triggered, this, [this] {
        if (activeEditor_) activeEditor_->goToSource();
    });
    viewMenu->addAction(goToSource);
    viewMenu->addAction(findChild<QAction*>(QStringLiteral("editor_action_zoom_in")));
    viewMenu->addAction(findChild<QAction*>(QStringLiteral("editor_action_zoom_out")));
    viewMenu->addAction(QStringLiteral("重置缩放"), this, [this] {
        if (activeEditor_) activeEditor_->canvas()->setZoom(1.0);
    })->setObjectName(QStringLiteral("editor_action_zoom_100"));
    viewMenu->addSeparator();
    viewMenu->addAction(gridAction_);
    viewMenu->addAction(miniMapAction_);
    viewMenu->addAction(commandActions_.value(QStringLiteral("hideLogic")));
    viewMenu->addAction(commandActions_.value(QStringLiteral("probeMode")));
    viewMenu->addSeparator();
    viewMenu->addAction(libraryAction_);
    viewMenu->addAction(propertiesAction_);
    viewMenu->addAction(aiAction_);
    viewMenu->addSeparator();
    viewMenu->addAction(fullScreenAction_);

    auto* pluginMenu = menuBar()->addMenu(QStringLiteral("插件(&P)"));
    pluginMenu->setObjectName(QStringLiteral("menu_plugins"));
    navigatePluginsAction_ = addWindowAction(QStringLiteral("插件管理"), QStringLiteral("editor_action_navigate_plugins"));
    connect(navigatePluginsAction_, &QAction::triggered, this, [this] { emit navigateRequested(5); });
    pluginMenu->addAction(QStringLiteral("插件设置"), this, &EditorWindow::enablePluginsRequested)
        ->setObjectName(QStringLiteral("editor_action_choose_plugin_root"));
    pluginMenu->addAction(navigatePluginsAction_);
    refreshPluginsAction_ = addWindowAction(QStringLiteral("刷新当前启用目录"), QStringLiteral("editor_action_refresh_plugins"));
    connect(refreshPluginsAction_, &QAction::triggered, this, &EditorWindow::refreshPluginsRequested);
    pluginMenu->addAction(refreshPluginsAction_);
    pluginMenu->addAction(QStringLiteral("停用插件"), this, &EditorWindow::disablePluginsRequested)
        ->setObjectName(QStringLiteral("editor_action_disable_plugins"));
    setPluginMenuAvailable(false);

    auto* help = menuBar()->addMenu(QStringLiteral("帮助(&H)"));
    help->setObjectName(QStringLiteral("menu_help"));
    help->addAction(QStringLiteral("快捷键"), this, [this] {
        if (!activeEditor_) return;
        auto* dialog = new QDialog(this);
        dialog->setObjectName(QStringLiteral("shortcuts_dialog"));
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        dialog->setWindowTitle(localize(QStringLiteral("快捷键")));
        auto* layout = new QVBoxLayout(dialog);
        auto* text = new QTextBrowser(dialog);
        QString content = QStringLiteral("<h2>%1</h2><table cellspacing=8>").arg(localize(QStringLiteral("键盘与画布操作")));
        for (const auto* action : actions()) {
            if (action->shortcuts().isEmpty()) continue;
            QStringList keys;
            for (const auto& key : action->shortcuts()) keys << key.toString(QKeySequence::NativeText);
            content += QStringLiteral("<tr><td>%1</td><td>%2</td></tr>").arg(action->text().toHtmlEscaped(),
                keys.join(QStringLiteral(" / ")).toHtmlEscaped());
        }
        const auto pan = activeEditor_->canvas()->panButton() == Qt::LeftButton
            ? QStringLiteral("左键平移 · 右键选择和连线") : QStringLiteral("右键平移 · 左键选择和连线");
        content += QStringLiteral("</table><p>%1</p><p>%2</p>").arg(localize(pan),
            localize(QStringLiteral("滚轮缩放。文本框获得焦点时，快捷键优先编辑文字。")));
        text->setHtml(content);
        layout->addWidget(text);
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
        connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
        layout->addWidget(buttons);
        dialog->resize(520, 580);
        dialog->open();
    });
    help->addAction(theme::icon(theme::Icon::Info), QStringLiteral("关于 FFmpeg++"), this, [this] {
        QMessageBox::about(this, localize(QStringLiteral("关于 FFmpeg++")),
            localize(QStringLiteral("Qt 6 桌面节点编辑器\n创建处理流程，配置媒体参数，保存或交换 FPPX 方案。")));
    });
}

void EditorWindow::createToolbar() {
    toolbar_ = addToolBar(QStringLiteral("节点编辑器"));
    toolbar_->setObjectName(QStringLiteral("main_toolbar"));
    toolbar_->setMovable(false);
    toolbar_->setIconSize(QSize(20, 20));
    toolbar_->setToolButtonStyle(Qt::ToolButtonIconOnly);
    connect(toolbar_->toggleViewAction(), &QAction::triggered, this, [this](bool visible) {
        restoreNavigationChrome();
        toolbar_->setVisible(visible);
    });
    for (auto* action : {newTabAction_, openAction_, saveAction_}) toolbar_->addAction(action);
    toolbar_->addSeparator();
    toolbar_->addAction(commandActions_.value(QStringLiteral("undo")));
    toolbar_->addAction(commandActions_.value(QStringLiteral("redo")));
    toolbar_->addSeparator();
    toolbar_->addAction(gridAction_);
    toolbar_->addAction(commandActions_.value(QStringLiteral("probeMode")));
    toolbar_->addAction(commandActions_.value(QStringLiteral("fit")));
    toolbar_->addAction(findChild<QAction*>(QStringLiteral("editor_action_zoom_out")));
    auto* zoomLabel = new QWidget(toolbar_);
    zoomLabel->setObjectName(QStringLiteral("editor_zoom_status"));
    auto* zoomLayout = new QHBoxLayout(zoomLabel);
    zoomLayout->setContentsMargins(4, 0, 4, 0);
    zoomValue_ = new QLabel(zoomLabel);
    zoomValue_->setObjectName(QStringLiteral("editor_zoom_value"));
    zoomValue_->setMinimumWidth(48);
    zoomValue_->setAlignment(Qt::AlignCenter);
    zoomLayout->addWidget(zoomValue_);
    toolbar_->addWidget(zoomLabel);
    toolbar_->addAction(findChild<QAction*>(QStringLiteral("editor_action_zoom_in")));
    toolbar_->addSeparator();
    auto* spacer = new QWidget(toolbar_);
    spacer->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Preferred);
    toolbar_->addWidget(spacer);
    toolbar_->addAction(libraryAction_);
    toolbar_->addAction(propertiesAction_);

    for (auto* button : toolbar_->findChildren<QToolButton*>()) {
        if (!button->defaultAction()) continue;
        button->setFocusPolicy(Qt::StrongFocus);
        button->setAccessibleName(button->defaultAction()->text());
        if (button->toolTip().isEmpty()) button->setToolTip(button->defaultAction()->text());
    }
}

void EditorWindow::registerDocument(EditorWorkspace* editor, bool pinned) {
    if (!editor || documentUi_.contains(editor)) return;
    DocumentUi ui;
    ui.editor = editor;
    ui.propertyPanel = editor->properties();
    ui.libraryDock = editor->library();
    ui.originalLibraryObjectName = editor->library()->objectName();
    ui.ordinal = nextDocumentOrdinal_++;
    ui.propertiesVisible = !editor->properties()->isHidden();
    ui.libraryVisible = !editor->library()->isHidden();

    propertiesStack_->addWidget(editor->properties());
    editor->library()->setObjectName(QStringLiteral("node_library_dock_document_%1").arg(ui.ordinal));
    addDockWidget(Qt::RightDockWidgetArea, editor->library());
    editor->library()->hide();
    for (auto* action : editor->commands()->actions()) editor->canvas()->removeAction(action);

    documentUi_.insert(editor, ui);
    connect(editor, &EditorWorkspace::documentChanged, this, [this, editor] {
        updateTabTitle(editor);
        if (activeEditor_ == editor) {
            syncFileActions();
            syncCommandActions();
        }
    });
    connect(editor->canvas(), &canvas::CanvasView::viewportChanged, this, [this, editor] {
        if (activeEditor_ == editor) syncZoomValue();
    });
    connect(editor->canvas(), &canvas::CanvasView::panStarted, this, [this, editor] {
        if (activeEditor_ == editor) hideNavigationChrome();
    });
    connect(editor->canvas(), &canvas::CanvasView::edgeRevealRequested, this,
            [this, editor](Qt::Edge edge) {
        if (activeEditor_ == editor) revealNavigationChrome(edge);
    });
    connect(editor, &EditorWorkspace::message, this, [this, editor](const QString& message) {
        if (activeEditor_ == editor) statusBar()->showMessage(message, 10000);
    });
    connect(editor->library(), &QDockWidget::visibilityChanged, this, [this, editor](bool visible) {
        if (syncingDocks_ || !isVisible() || activeEditor_ != editor) return;
        auto it = documentUi_.find(editor);
        if (it != documentUi_.end()) it->libraryVisible = visible;
        syncViewActions();
    });
    if (pinned) pinnedEditor_ = editor;
}

void EditorWindow::unregisterDocument(EditorWorkspace* editor) {
    auto it = documentUi_.find(editor);
    if (it == documentUi_.end()) return;
    auto* workspace = it->editor.data();
    if (auto chatIt = aiChats_.find(editor); chatIt != aiChats_.end()) {
        if (chatIt.value()) {
            aiStack_->removeWidget(chatIt.value());
            delete chatIt.value();
        }
        aiChats_.erase(chatIt);
    }
    if (workspace) {
        if (it->propertyPanel) {
            propertiesStack_->removeWidget(it->propertyPanel);
            it->propertyPanel->setParent(workspace);
            it->propertyPanel->hide();
        }
        if (it->libraryDock) {
            removeDockWidget(it->libraryDock);
            it->libraryDock->hide();
            it->libraryDock->setObjectName(it->originalLibraryObjectName);
            it->libraryDock->setParent(workspace);
        }
        workspace->canvas()->addActions(workspace->commands()->actions());
    }
    documentUi_.erase(it);
}

EditorWorkspace* EditorWindow::createDocumentTab() {
    auto* editor = pinnedEditor_ ? new EditorWorkspace(nullptr, pinnedEditor_->runtimeBackend())
                                 : new EditorWorkspace(nullptr);
    registerDocument(editor, false);
    if (pluginStateKnown_) editor->refreshPlugins(pluginRoot_, pluginsEnabled_);
    const int index = tabs_->addTab(editor, theme::icon(theme::Icon::Node), {});
    updateTabTitle(editor);
    tabs_->setCurrentIndex(index);
    activateEditor(editor);
    return editor;
}

EditorWorkspace* EditorWindow::openProjectTab(const QString& path, QString* error) {
    if (error) error->clear();
    // A recent project may already be open, including through a symlink.
    const QFileInfo file(path);
    for (int i = 0; i < tabs_->count(); ++i) {
        auto* tab = qobject_cast<EditorWorkspace*>(tabs_->widget(i));
        if (tab && !tab->documentPath().isEmpty() && QFileInfo(tab->documentPath()) == file) {
            activateEditor(tab);
            return tab;
        }
    }
    const QPointer<EditorWorkspace> previous = activeEditor_;
    auto* target = createDocumentTab();
    if (target->openDocumentWithPrompt(path, error)) return target;
    (void)closeDocumentTab(tabs_->indexOf(target));
    if (previous) activateEditor(previous);
    return nullptr;
}

void EditorWindow::activateEditor(EditorWorkspace* editor) {
    if (editor) {
        const int index = tabs_->indexOf(editor);
        if (index < 0) return;
        if (tabs_->currentIndex() != index) {
            tabs_->setCurrentIndex(index);
            return;
        }
    } else if (tabs_->currentWidget()) {
        return;
    }

    if (activeEditor_ == editor) {
        syncFileActions();
        syncCommandActions();
        syncViewActions();
        updateWindowTitle();
        return;
    }

    restoreNavigationChrome();
    syncingDocks_ = true;
    if (activeEditor_) {
        auto oldUi = documentUi_.find(activeEditor_);
        if (oldUi != documentUi_.end() && oldUi->libraryDock) {
            oldUi->libraryDock->hide();
            oldUi->libraryDock->setObjectName(QStringLiteral("node_library_dock_document_%1").arg(oldUi->ordinal));
        }
    }

    activeEditor_ = editor;
    if (editor) {
        auto it = documentUi_.find(editor);
        if (it != documentUi_.end()) {
            propertiesStack_->setCurrentWidget(it->propertyPanel);
            if (it->libraryDock) {
                it->libraryDock->setObjectName(QStringLiteral("node_library_dock"));
                it->libraryDock->setVisible(it->libraryVisible);
                if (it->libraryVisible) it->libraryDock->raise();
            }
            propertiesDock_->setVisible(it->propertiesVisible);
            if (it->propertiesVisible) propertiesDock_->raise();
        }
    } else {
        propertiesDock_->hide();
        propertiesStack_->setCurrentIndex(-1);
    }
    syncAiDock();
    syncingDocks_ = false;

    syncCommandActions();
    syncFileActions();
    syncViewActions();
    updateWindowTitle();
    if (activeEditor_ != editor) return;
    emit activeEditorChanged(editor);
}

bool EditorWindow::closeDocumentTab(int index) {
    auto* editor = qobject_cast<EditorWorkspace*>(tabs_->widget(index));
    if (!editor || editor == pinnedEditor_) return false;
    if (!editor->confirmDiscard()) return false;

    const int currentIndex = tabs_->indexOf(editor);
    if (currentIndex < 0) return false;
    tabs_->removeTab(currentIndex);
    unregisterDocument(editor);
    delete editor;
    return true;
}

void EditorWindow::closeOtherTabs(EditorWorkspace* keep) {
    for (int index = tabs_->count() - 1; index >= 0; --index) {
        auto* editor = qobject_cast<EditorWorkspace*>(tabs_->widget(index));
        if (!editor || editor == keep || editor == pinnedEditor_) continue;
        if (!closeDocumentTab(index)) return;
    }
}

void EditorWindow::closeTabsToRight(EditorWorkspace* boundary) {
    const int boundaryIndex = tabs_->indexOf(boundary);
    if (boundaryIndex < 0) return;
    for (int index = tabs_->count() - 1; index > boundaryIndex; --index) {
        auto* editor = qobject_cast<EditorWorkspace*>(tabs_->widget(index));
        if (!editor || editor == pinnedEditor_) continue;
        if (!closeDocumentTab(index)) return;
    }
}

QMenu* EditorWindow::createPopupMenu() {
    // The default QMainWindow menu lists each document's dock, including hidden tabs.
    auto* menu = new QMenu(this);
    menu->addAction(libraryAction_);
    menu->addAction(propertiesAction_);
    menu->addAction(aiAction_);
    menu->addSeparator();
    menu->addAction(toolbar_->toggleViewAction());
    return menu;
}

QMenu* EditorWindow::createTabContextMenu(int index) {
    if (index < 0 || index >= tabs_->count()) return nullptr;
    QPointer<EditorWorkspace> target = qobject_cast<EditorWorkspace*>(tabs_->widget(index));
    if (!target) return nullptr;
    auto* menu = new QMenu(this);
    menu->setObjectName(QStringLiteral("editor_tab_context_menu"));

    auto* newTab = menu->addAction(QStringLiteral("新建标签"));
    newTab->setObjectName(QStringLiteral("editor_action_tab_new"));
    connect(newTab, &QAction::triggered, this, [this] { (void)createDocumentTab(); });

    menu->addSeparator();
    auto* close = menu->addAction(QStringLiteral("关闭标签"));
    close->setObjectName(QStringLiteral("editor_action_tab_close"));
    close->setEnabled(target != pinnedEditor_);
    connect(close, &QAction::triggered, this, [this, target] {
        if (target) (void)closeDocumentTab(tabs_->indexOf(target));
    });

    auto* closeOthers = menu->addAction(QStringLiteral("关闭其他标签"));
    closeOthers->setObjectName(QStringLiteral("editor_action_tab_close_others"));
    closeOthers->setEnabled(tabs_->count() > (target == pinnedEditor_ ? 1 : 2));
    connect(closeOthers, &QAction::triggered, this, [this, target] {
        if (target) closeOtherTabs(target);
    });

    auto* closeRight = menu->addAction(QStringLiteral("关闭右侧标签"));
    closeRight->setObjectName(QStringLiteral("editor_action_tab_close_right"));
    bool hasClosableRightTab = false;
    for (int right = index + 1; right < tabs_->count(); ++right) {
        if (tabs_->widget(right) != pinnedEditor_) {
            hasClosableRightTab = true;
            break;
        }
    }
    closeRight->setEnabled(hasClosableRightTab);
    connect(closeRight, &QAction::triggered, this, [this, target] {
        if (target) closeTabsToRight(target);
    });
    return menu;
}

bool EditorWindow::confirmCloseAllDocuments() {
    for (int index = 0; index < tabs_->count(); ++index) {
        auto* editor = qobject_cast<EditorWorkspace*>(tabs_->widget(index));
        if (editor && !editor->confirmDiscard()) return false;
    }
    return true;
}

void EditorWindow::setPluginMenuAvailable(bool enabled) {
    navigatePluginsAction_->setEnabled(enabled);
    navigatePluginsAction_->setVisible(enabled);
    refreshPluginsAction_->setEnabled(enabled);
    findChild<QAction*>("editor_action_disable_plugins")->setEnabled(enabled);
}

void EditorWindow::refreshWindowShortcuts() {
    const auto shortcuts = readShellShortcuts();
    for (auto* action : actions()) {
        const auto name = action->objectName();
        if (!name.startsWith("editor_action_") || !shortcuts.contains(name)) continue;
        action->setShortcuts(shortcuts.value(name));
        action->setAutoRepeat(false);
    }
}

void EditorWindow::applyPreferencesToDocuments() {
    refreshWindowShortcuts();
    const auto preferences = readEditorPreferences();
    for (auto& document : documentUi_)
        if (document.editor) ffmpegpp::app::applyEditorPreferences(document.editor, preferences);
    syncViewActions();
}

void EditorWindow::refreshPlugins(const QString& root, bool enabled) {
    pluginStateKnown_ = true;
    pluginRoot_ = root;
    pluginsEnabled_ = enabled;
    for (int index = 0; index < tabs_->count(); ++index) {
        if (auto* editor = qobject_cast<EditorWorkspace*>(tabs_->widget(index)))
            editor->refreshPlugins(root, enabled);
    }
}

void EditorWindow::setAiChatForActive(QWidget* chat) {
    if (!activeEditor_) return;
    auto chatIt = aiChats_.find(activeEditor_);
    if (chatIt != aiChats_.end() && chatIt.value() == chat) {
        if (chat) aiStack_->setCurrentWidget(chat);
        syncViewActions();
        return;
    }

    if (chatIt != aiChats_.end()) {
        if (chatIt.value()) {
            aiStack_->removeWidget(chatIt.value());
            delete chatIt.value();
        }
        aiChats_.erase(chatIt);
    }

    if (chat) {
        for (auto it = aiChats_.begin(); it != aiChats_.end();) {
            if (it.value() == chat) it = aiChats_.erase(it);
            else ++it;
        }
        if (aiStack_->indexOf(chat) < 0) aiStack_->addWidget(chat);
        aiChats_.insert(activeEditor_, chat);
        aiStack_->setCurrentWidget(chat);
    }
    syncAiDock();
}

void EditorWindow::syncAiDock() {
    const auto chat = aiChats_.value(activeEditor_);
    const auto ui = documentUi_.constFind(activeEditor_);
    const bool visible = chat && ui != documentUi_.cend() && ui->aiVisible;
    if (chat) aiStack_->setCurrentWidget(chat);
    aiDock_->setVisible(visible);
    if (visible) theme::reveal(aiDock_->widget());
    if (visible) aiDock_->raise();
    const QSignalBlocker blocker(aiAction_);
    aiAction_->setChecked(visible);
}

bool EditorWindow::eventFilter(QObject* watched, QEvent* event) {
    if (event->type() == QEvent::ShortcutOverride) {
        auto* target = qobject_cast<QWidget*>(watched);
        if (target && target->window() == this && (isTextInput(target) || isTextInput(QApplication::focusWidget()))) {
            // Keep document actions out of property values, AI chat and search fields.
            event->accept();
            return true;
        }
    }
    if (watched == aiDock_ && event->type() == QEvent::Close) {
        // Only explicit dismissal stops the current turn. Hiding a tab or re-docking does not.
        auto it = documentUi_.find(activeEditor_);
        if (it != documentUi_.end()) it->aiVisible = false;
        const QSignalBlocker blocker(aiAction_);
        aiAction_->setChecked(false);
        if (const auto chat = aiChats_.value(activeEditor_)) {
            if (auto* stop = chat->findChild<QPushButton*>(QStringLiteral("ai_chat_cancel"))) stop->click();
        }
    }
    return QMainWindow::eventFilter(watched, event);
}

void EditorWindow::updatePinnedTabButton() {
    const int index = tabs_->indexOf(pinnedEditor_);
    if (index < 0) return;
    tabs_->tabBar()->setTabButton(index, QTabBar::LeftSide, nullptr);
    tabs_->tabBar()->setTabButton(index, QTabBar::RightSide, nullptr);
}

void EditorWindow::changeEvent(QEvent* event) {
    QMainWindow::changeEvent(event);
    if (event->type() == QEvent::WindowStateChange && fullScreenAction_) {
        const QSignalBlocker blocker(fullScreenAction_);
        fullScreenAction_->setChecked(isFullScreen());
    }
    if (event->type() == QEvent::LanguageChange && tabs_) {
        for (int index = 0; index < tabs_->count(); ++index)
            updateTabTitle(qobject_cast<EditorWorkspace*>(tabs_->widget(index)));
    }
}

void EditorWindow::updateTabTitle(EditorWorkspace* editor) {
    if (!editor) return;
    const int index = tabs_->indexOf(editor);
    if (index < 0) return;
    const auto name = documentName(editor, documentUi_.value(editor).ordinal);
    const auto text = name + (editor->dirty() ? QStringLiteral(" *") : QString());
    tabs_->setTabText(index, text);
    const auto path = editor->documentPath();
    tabs_->setTabToolTip(index, path.isEmpty() ? text : path);
    tabs_->setTabWhatsThis(index, path.isEmpty() ? text : path);
    editor->setAccessibleName(text);
    if (activeEditor_ == editor) updateWindowTitle();
}

void EditorWindow::updateWindowTitle() {
    if (!activeEditor_) {
        setWindowTitle(QStringLiteral("节点编辑器"));
        return;
    }
    const auto ordinal = documentUi_.value(activeEditor_).ordinal;
    setWindowTitle(localize(QStringLiteral("节点编辑器 — %1%2"))
                       .arg(documentName(activeEditor_, ordinal), activeEditor_->dirty() ? QStringLiteral(" *") : QString()));
}

void EditorWindow::syncCommandAction(const QString& key) {
    auto* action = commandActions_.value(key, nullptr);
    auto* source = activeEditor_ ? activeEditor_->commands()->action(key) : nullptr;
    if (!action) return;
    const QSignalBlocker blocker(action);
    if (!source) {
        action->setEnabled(false);
        action->setShortcuts(QList<QKeySequence>{});
        return;
    }
    // Icons belong to the window. Document commands only supply state and shortcuts.
    action->setText(localize(source->text()));
    action->setEnabled(source->isEnabled());
    action->setCheckable(source->isCheckable());
    action->setChecked(source->isChecked());
    action->setShortcuts(source->shortcuts());
    action->setAutoRepeat(source->autoRepeat());
    action->setShortcutContext(Qt::WindowShortcut);
    action->setToolTip(source->toolTip().isEmpty() ? action->text() : localize(source->toolTip()));
}

void EditorWindow::syncCommandActions() {
    for (auto it = commandActionConnections_.begin(); it != commandActionConnections_.end(); ++it)
        QObject::disconnect(it.value());
    commandActionConnections_.clear();
    for (auto it = commandActions_.cbegin(); it != commandActions_.cend(); ++it) {
        const auto& key = it.key();
        auto* source = activeEditor_ ? activeEditor_->commands()->action(key) : nullptr;
        if (source) {
            commandActionConnections_.insert(key, connect(source, &QAction::changed, this, [this, key, source] {
                if (activeEditor_ && activeEditor_->commands()->action(key) == source)
                    syncCommandAction(key);
            }));
        }
        syncCommandAction(key);
    }
}

void EditorWindow::syncZoomValue() {
    zoomValue_->setText(activeEditor_ ? QStringLiteral("%1%").arg(qRound(activeEditor_->canvas()->zoom() * 100))
                                     : QString());
}

void EditorWindow::hideNavigationChrome() {
    if (!activeEditor_) return;
    const QScopedValueRollback<bool> guard(syncingDocks_, true);
    const auto hide = [this](QWidget* widget, Qt::Edge edge) {
        if (!widget || widget->isHidden()) return;
        for (const auto& hidden : hiddenNavigationWidgets_) {
            if (hidden.widget == widget) {
                widget->hide();
                return;
            }
        }
        hiddenNavigationWidgets_.append({widget, edge});
        widget->hide();
    };
    for (auto* toolbar : findChildren<QToolBar*>(QString(), Qt::FindDirectChildrenOnly)) {
        if (!toolbar->isFloating() && toolBarArea(toolbar) == Qt::TopToolBarArea)
            hide(toolbar, Qt::TopEdge);
    }
    hide(statusBar(), Qt::BottomEdge);
    for (auto* dock : findChildren<QDockWidget*>(QString(), Qt::FindDirectChildrenOnly)) {
        if (dock->isFloating()) continue;
        const auto area = dockWidgetArea(dock);
        if (area == Qt::LeftDockWidgetArea) hide(dock, Qt::LeftEdge);
        else if (area == Qt::RightDockWidgetArea) hide(dock, Qt::RightEdge);
    }
    syncCanvasRevealEdges();
}

void EditorWindow::revealNavigationChrome(Qt::Edge edge) {
    const QScopedValueRollback<bool> guard(syncingDocks_, true);
    for (auto it = hiddenNavigationWidgets_.begin(); it != hiddenNavigationWidgets_.end();) {
        if (!it->widget || it->edge == edge) {
            if (it->widget) it->widget->show();
            it = hiddenNavigationWidgets_.erase(it);
        } else {
            ++it;
        }
    }
    syncCanvasRevealEdges();
}

void EditorWindow::restoreNavigationChrome() {
    const QScopedValueRollback<bool> guard(syncingDocks_, true);
    for (const auto& hidden : hiddenNavigationWidgets_)
        if (hidden.widget) hidden.widget->show();
    hiddenNavigationWidgets_.clear();
    syncCanvasRevealEdges();
}

void EditorWindow::syncCanvasRevealEdges() {
    if (!activeEditor_) return;
    Qt::Edges edges;
    for (const auto& hidden : hiddenNavigationWidgets_)
        if (hidden.widget && hidden.widget->isHidden()) edges |= hidden.edge;
    activeEditor_->canvas()->setRevealEdges(edges);
}

void EditorWindow::syncViewActions() {
    syncZoomValue();
    const bool hasEditor = activeEditor_;
    for (auto* action : {gridAction_, miniMapAction_, propertiesAction_, libraryAction_, aiAction_})
        if (action) action->setEnabled(hasEditor);
    if (!hasEditor) {
        QSignalBlocker gridBlocker(gridAction_);
        QSignalBlocker mapBlocker(miniMapAction_);
        QSignalBlocker propertyBlocker(propertiesAction_);
        QSignalBlocker libraryBlocker(libraryAction_);
        QSignalBlocker aiBlocker(aiAction_);
        gridAction_->setChecked(false);
        miniMapAction_->setChecked(false);
        propertiesAction_->setChecked(false);
        libraryAction_->setChecked(false);
        aiAction_->setChecked(false);
        aiAction_->setEnabled(false);
        return;
    }
    const auto* canvas = activeEditor_->canvas();
    const auto ui = documentUi_.constFind(activeEditor_);
    {
        const QSignalBlocker blocker(gridAction_);
        gridAction_->setChecked(canvas->gridVisible());
    }
    {
        const QSignalBlocker blocker(miniMapAction_);
        miniMapAction_->setChecked(canvas->miniMapVisible());
    }
    {
        const QSignalBlocker blocker(propertiesAction_);
        propertiesAction_->setChecked(ui != documentUi_.cend() && ui->propertiesVisible);
    }
    {
        const QSignalBlocker blocker(libraryAction_);
        libraryAction_->setChecked(ui != documentUi_.cend() && ui->libraryVisible);
    }
}

void EditorWindow::syncFileActions() {
    const bool hasEditor = activeEditor_;
    const bool canStartOperation = hasEditor && !activeEditor_->busy();
    for (auto* action : {openAction_, saveAction_, saveAsAction_, importAction_, exportAction_, enqueueAction_})
        if (action) action->setEnabled(canStartOperation);
    if (newTabAction_) newTabAction_->setEnabled(true);
    if (closeWindowAction_) closeWindowAction_->setEnabled(true);
    for (const auto* name : {"editor_action_validate_graph", "editor_action_bind_source",
                             "editor_action_new_container", "editor_action_restore_draft"})
        findChild<QAction*>(QLatin1String(name))->setEnabled(canStartOperation);
}

void EditorWindow::validateActiveEditor() {
    QPointer<EditorWorkspace> editor = activeEditor_;
    if (!editor || editor->busy()) return;

    const auto errors = editor->taskValidationErrors();
    if (!editor || activeEditor_ != editor) return;

    auto* dialog = new QDialog(this);
    dialog->setObjectName(QStringLiteral("editor_graph_validation_dialog"));
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setWindowTitle(QStringLiteral("整图任务校验 — 执行计划"));
    dialog->resize(720, 440);

    auto* layout = new QVBoxLayout(dialog);
    auto* scope = new QLabel(
        QStringLiteral("本次检查执行计划的节点、连线、逻辑块和部分参数；未知的上游时长、尺寸和运行环境需另行核对。未运行 FFmpeg，也未生成媒体产物。"),
        dialog);
    scope->setObjectName(QStringLiteral("editor_graph_validation_scope"));
    scope->setWordWrap(true);
    layout->addWidget(scope);

    const auto nodeCount = editor->commands()->graph().nodes.size();
    auto* summary = new QLabel(dialog);
    setLocalizedText(summary, errors.isEmpty() ? QStringLiteral("执行计划校验通过：%1 个节点（尚未执行）")
                                                : QStringLiteral("执行计划校验未通过：%1 项错误"),
                     {errors.isEmpty() ? QString::number(nodeCount) : QString::number(errors.size())});
    summary->setObjectName(QStringLiteral("editor_graph_validation_summary"));
    summary->setWordWrap(true);
    layout->addWidget(summary);

    auto* list = new QListWidget(dialog);
    list->setObjectName(QStringLiteral("editor_graph_validation_errors"));
    list->setWordWrap(true);
    list->addItems(errors);
    for (int row = 0; row < list->count(); ++row)
        list->item(row)->setToolTip(list->item(row)->text());
    layout->addWidget(list, 1);

    auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
    connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
    layout->addWidget(buttons);

    connect(editor->commands(), &commands::GraphCommandStack::graphChanged, dialog, &QDialog::reject);
    connect(editor, &EditorWorkspace::documentChanged, dialog, &QDialog::reject);
    connect(editor, &EditorWorkspace::documentIdentityChanged, dialog, &QDialog::reject);
    connect(editor, &EditorWorkspace::operationFinished, dialog, &QDialog::reject);
    connect(editor, &QObject::destroyed, dialog, &QDialog::reject);
    connect(this, &EditorWindow::activeEditorChanged, dialog,
            [dialog, editor](EditorWorkspace* active) {
                if (active != editor) dialog->reject();
            });
    dialog->open();
}

void EditorWindow::saveWindowLayout() {
    restoreNavigationChrome();
    QSettings settings;
    settings.setValue(QStringLiteral("editor/windowGeometry"), saveGeometry());
    settings.setValue(QStringLiteral("editor/dockState"), saveState(1));
}

void EditorWindow::closeEvent(QCloseEvent* event) {
    event->ignore();
    hide();
}

void EditorWindow::hideEvent(QHideEvent* event) {
    QMainWindow::hideEvent(event);
    saveWindowLayout();
}

} // namespace ffmpegpp::app
