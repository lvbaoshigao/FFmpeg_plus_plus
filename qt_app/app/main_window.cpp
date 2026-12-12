#include "main_window.h"
#include "editor_workspace.h"
#include "canvas_view.h"
#include "library_panel.hpp"
#include "property_panel.h"
#include <QCloseEvent>
#include <QFileDialog>
#include <QFileInfo>
#include <QFontMetrics>
#include <QSettings>
#include <QStandardPaths>

#include <QAction>
#include <QActionGroup>
#include <QApplication>
#include <QDockWidget>
#include <QDialog>
#include <QDialogButtonBox>
#include <QEasingCurve>
#include <QFrame>
#include <QHBoxLayout>
#include <QKeySequence>
#include <QLabel>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QPropertyAnimation>
#include <QPlainTextEdit>
#include <QMouseEvent>
#include <QResizeEvent>
#include <QRegularExpression>
#include <QPushButton>
#include <QSignalBlocker>
#include <QSizePolicy>
#include <QStackedWidget>
#include <QStatusBar>
#include <QToolBar>
#include <QVBoxLayout>
#include <QWidget>

namespace ffmpegpp::app {
namespace {
// A permanent label reserves the complete message area, keeping QStatusBar
// from painting its unbounded currentMessage behind the visible summary.
class StatusResultLabel final : public QLabel {
public:
    explicit StatusResultLabel(QWidget* parent) : QLabel(parent) {
        setObjectName(QStringLiteral("status_result_summary"));
        setTextFormat(Qt::PlainText);
        setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        setMinimumWidth(0);
        setContextMenuPolicy(Qt::ActionsContextMenu);
        auto* details = new QAction(QStringLiteral("查看完整结果…"), this);
        addAction(details);
        connect(details, &QAction::triggered, this, [this] { showDetails(); });
        hide();
    }
    void setResult(const QString& text) {
        fullText_ = text;
        setToolTip(text + QStringLiteral("\n双击查看完整结果"));
        setAccessibleDescription(text);
        setVisible(!text.isEmpty());
        updateSummary();
    }
protected:
    void resizeEvent(QResizeEvent* event) override {
        QLabel::resizeEvent(event);
        updateSummary();
    }
    void mouseDoubleClickEvent(QMouseEvent* event) override {
        if (event->button() == Qt::LeftButton && !fullText_.isEmpty()) {
            showDetails();
            event->accept();
        } else QLabel::mouseDoubleClickEvent(event);
    }
private:
    QString fullText_;
    void updateSummary() {
        const int available = contentsRect().width();
        const auto metrics = fontMetrics();
        QString summary = fullText_;
        if (metrics.horizontalAdvance(summary) > available) {
            static const QRegularExpression result(QStringLiteral("^(.+?)：(.+)（([0-9]+ 个节点)）(.*)$"));
            const auto match = result.match(fullText_);
            if (match.hasMatch()) {
                const auto prefix = match.captured(1) + QStringLiteral("（") + match.captured(3) + QStringLiteral("）：");
                const auto suffix = match.captured(4);
                const auto name = QFileInfo(match.captured(2)).fileName();
                const int room = qMax(0, available - metrics.horizontalAdvance(prefix + suffix));
                summary = prefix + metrics.elidedText(name, Qt::ElideMiddle, room) + suffix;
            }
        }
        setText(metrics.elidedText(summary, Qt::ElideRight, available));
    }
    void showDetails() {
        if (fullText_.isEmpty()) return;
        auto* dialog = new QDialog(this);
        dialog->setObjectName(QStringLiteral("status_result_details"));
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        dialog->setWindowTitle(QStringLiteral("完整操作结果"));
        dialog->resize(680, 260);
        auto* layout = new QVBoxLayout(dialog);
        auto* text = new QPlainTextEdit(fullText_, dialog);
        text->setObjectName(QStringLiteral("status_result_full_text"));
        text->setReadOnly(true);
        text->setLineWrapMode(QPlainTextEdit::WidgetWidth);
        layout->addWidget(text);
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
        connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
        layout->addWidget(buttons);
        dialog->open();
    }
};

constexpr int kNavigationExpandedWidth = 190;
constexpr int kNavigationCollapsedWidth = 72;
constexpr auto kNavigationStyle =
    "QListWidget { background: #242428; color: #c5c5ce; padding: 8px 6px; border: 0; }"
    "QListWidget::item { padding: 9px 10px; margin: 2px 0; border-radius: 5px; }"
    "QListWidget::item:selected { background: #5e6ad2; color: #ffffff; }";
}

MainWindow::MainWindow(QWidget* parent) : QMainWindow(parent) {
    setWindowTitle(QStringLiteral("FFmpeg++"));
    setObjectName(QStringLiteral("ffmpegpp_main_window"));
    resize(1180, 760);
    setMinimumSize(760, 500);

    editor_ = new EditorWorkspace(this);
    createActions();
    createNavigation();
    createEditorRouter();
    createDocks();
    createMenus();
    createToolbar();

    documentLabel_ = new QLabel(QStringLiteral("未命名图文档"), this);
    documentLabel_->setObjectName(QStringLiteral("document_status"));
    zoomLabel_ = new QLabel(QStringLiteral("100%"), this);
    zoomLabel_->setObjectName(QStringLiteral("zoom_status"));
    statusBar()->addWidget(documentLabel_, 1);
    auto* resultLabel = new StatusResultLabel(statusBar());
    statusBar()->addPermanentWidget(resultLabel, 1);
    statusBar()->addPermanentWidget(zoomLabel_);
    connect(statusBar(), &QStatusBar::messageChanged, this, [this, resultLabel](const QString& text) {
        documentLabel_->setVisible(text.isEmpty());
        resultLabel->setResult(text);
        statusBar()->setToolTip(text);
    });
    statusBar()->showMessage(QStringLiteral("就绪"));
    connect(editor_, &EditorWorkspace::message, this, [this](const QString& text) { statusBar()->showMessage(text, 10000); });
    connect(editor_, &EditorWorkspace::documentChanged, this, [this] {
        const auto path = editor_->documentPath();
        const auto identity = path.isEmpty() ? QStringLiteral("未命名图文档") : QFileInfo(path).fileName();
        documentLabel_->setText(identity + (editor_->busy() ? QStringLiteral(" — 正在处理文件…") : editor_->dirty() ? QStringLiteral(" — 未保存更改 *") : QString()));
        documentLabel_->setToolTip(path);
    });
    connect(editor_->canvas(), &canvas::CanvasView::viewportChanged, this, [this](double scale, QPointF) { zoom_=qRound(scale*100); const auto text=QStringLiteral("%1%").arg(zoom_); zoomLabel_->setText(text); findChild<QLabel*>("toolbar_zoom")->setText(text); });
    navigateTo(4);
}

void MainWindow::createActions() {
    const auto addAction = [this](const QString& text, const QString& name, QKeySequence shortcut = {}) {
        auto* action = new QAction(text, this);
        action->setObjectName(name);
        if (!shortcut.isEmpty()) action->setShortcut(shortcut);
        this->addAction(action);
        return action;
    };

    auto* newAction = addAction(QStringLiteral("新建"), QStringLiteral("action_new"), QKeySequence::New);
    connect(newAction, &QAction::triggered, this, [this] { if(editor_->confirmDiscard())editor_->newDocument(); });
    for (const auto& item : {qMakePair(QStringLiteral("打开..."), QStringLiteral("action_open")),
                              qMakePair(QStringLiteral("保存"), QStringLiteral("action_save")),
                              qMakePair(QStringLiteral("另存为..."), QStringLiteral("action_save_as")),
                              qMakePair(QStringLiteral("导入 FPPX..."), QStringLiteral("action_import_fppx")),
                              qMakePair(QStringLiteral("导出 FPPX..."), QStringLiteral("action_export_fppx"))}) {
        addAction(item.first, item.second, item.second == QStringLiteral("action_save") ? QKeySequence::Save : QKeySequence{});
    }
    auto* validate = addAction(QStringLiteral("整图任务校验…"), QStringLiteral("action_validate_graph"));
    validate->setToolTip(QStringLiteral("检查执行计划的节点、连线和参数（不执行媒体处理）"));
    connect(editor_, &EditorWorkspace::documentChanged, validate, [this, validate] { validate->setEnabled(!editor_->busy()); });
    connect(validate, &QAction::triggered, this, [this] {
        if (editor_->busy()) return;
        const auto errors = editor_->taskValidationErrors();
        auto* dialog = new QDialog(this);
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        dialog->setObjectName(QStringLiteral("graph_validation_dialog"));
        dialog->setWindowTitle(QStringLiteral("整图任务校验 — 执行计划"));
        dialog->resize(720, 440);
        auto* layout = new QVBoxLayout(dialog);
        auto* scope = new QLabel(QStringLiteral("文档保存只检查完整性。本次检查执行计划的节点、连线、逻辑块和部分参数；未知的上游时长、尺寸和运行环境需另行核对。未运行 FFmpeg，也未生成媒体产物。"), dialog);
        scope->setObjectName(QStringLiteral("graph_validation_scope"));
        scope->setWordWrap(true);
        layout->addWidget(scope);
        auto* summary = new QLabel(errors.isEmpty()
            ? QStringLiteral("执行计划校验通过：%1 个节点（尚未执行）").arg(editor_->commands()->graph().nodes.size())
            : QStringLiteral("执行计划校验未通过：%1 项错误").arg(errors.size()), dialog);
        summary->setObjectName(QStringLiteral("graph_validation_summary"));
        summary->setWordWrap(true);
        layout->addWidget(summary);
        auto* list = new QListWidget(dialog);
        list->setObjectName(QStringLiteral("graph_validation_errors"));
        list->setWordWrap(true);
        list->addItems(errors);
        for (int row = 0; row < list->count(); ++row) list->item(row)->setToolTip(list->item(row)->text());
        layout->addWidget(list, 1);
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
        buttons->button(QDialogButtonBox::Close)->setText(QStringLiteral("关闭"));
        connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
        layout->addWidget(buttons);
        // A source/catalog/file result can arrive while the dialog is open.
        // Close the old result instead of leaving a stale validation on screen.
        connect(editor_, &EditorWorkspace::documentChanged, dialog, &QDialog::reject);
        connect(editor_, &EditorWorkspace::operationFinished, dialog, &QDialog::reject);
        dialog->open();
    });
    auto* exitAction = addAction(QStringLiteral("退出"), QStringLiteral("action_exit"));
    connect(exitAction, &QAction::triggered, this, &QWidget::close);

    for(const auto& item : {qMakePair("undo","action_undo"), qMakePair("redo","action_redo"),qMakePair("delete","action_delete"),qMakePair("selectAll","action_select_all"),qMakePair("copy","action_copy"),qMakePair("paste","action_paste")}) editor_->commands()->action(item.first)->setObjectName(item.second);
    connect(findChild<QAction*>("action_open"), &QAction::triggered, editor_, &EditorWorkspace::chooseOpen);
    connect(findChild<QAction*>("action_save"), &QAction::triggered, this, [this]{editor_->chooseSave();});
    connect(findChild<QAction*>("action_save_as"), &QAction::triggered, this, [this]{editor_->chooseSave(true);});
    connect(findChild<QAction*>("action_import_fppx"), &QAction::triggered, editor_, &EditorWorkspace::chooseImport);
    connect(findChild<QAction*>("action_export_fppx"), &QAction::triggered, editor_, &EditorWorkspace::chooseExport);
    for (const auto& item : {qMakePair(QStringLiteral("适应画布"), QStringLiteral("view_fit_canvas")),
                              qMakePair(QStringLiteral("重置缩放"), QStringLiteral("view_reset_zoom")),
                              qMakePair(QStringLiteral("100%"), QStringLiteral("view_zoom_100"))}) {
        addAction(item.first, item.second);
    }
    for (const auto& item : {qMakePair(QStringLiteral("显示网格"), QStringLiteral("view_toggle_grid")),
                              qMakePair(QStringLiteral("显示小地图"), QStringLiteral("view_toggle_minimap"))}) {
        auto* action = addAction(item.first, item.second);
        action->setCheckable(true);
        action->setChecked(item.second == QStringLiteral("view_toggle_grid"));
    }
    auto* fullScreen = addAction(QStringLiteral("全屏"), QStringLiteral("view_fullscreen"), QKeySequence::FullScreen);
    fullScreen->setCheckable(true);
    connect(fullScreen, &QAction::toggled, this, [this](bool enabled) {
        if (enabled) showFullScreen(); else showNormal();
    });
    addAction(QStringLiteral("快捷键"), QStringLiteral("help_shortcuts"));
    addAction(QStringLiteral("关于 FFmpeg++"), QStringLiteral("help_about"));
}

void MainWindow::createMenus() {
    auto* file = menuBar()->addMenu(QStringLiteral("文件(&F)"));
    file->setObjectName(QStringLiteral("menu_file"));
    for (const auto& name : {"action_new", "action_open", "action_save", "action_save_as", "action_import_fppx", "action_export_fppx"})
        file->addAction(findChild<QAction*>(QString::fromLatin1(name)));
    file->addAction(QStringLiteral("恢复上次自动草稿…"),editor_,&EditorWorkspace::restoreLastDraft);
    file->addSeparator();
    file->addAction(findChild<QAction*>(QStringLiteral("action_exit")));

    auto* edit = menuBar()->addMenu(QStringLiteral("编辑(&E)"));
    edit->setObjectName(QStringLiteral("menu_edit"));
    for (const auto& name : {"action_undo", "action_redo", "action_delete", "action_select_all", "action_copy", "action_paste"})
        edit->addAction(findChild<QAction*>(QString::fromLatin1(name)));

    edit->addSeparator();
    edit->addAction(findChild<QAction*>(QStringLiteral("action_validate_graph")));

    auto* view = menuBar()->addMenu(QStringLiteral("视图(&V)"));
    view->setObjectName(QStringLiteral("menu_view"));
    for (const auto& name : {"view_fit_canvas", "view_reset_zoom", "view_zoom_100", "view_toggle_grid", "view_toggle_minimap"})
        view->addAction(findChild<QAction*>(QString::fromLatin1(name)));
    view->addSeparator();
    auto* propertiesAction = propertiesDock_->toggleViewAction();
    propertiesAction->setObjectName(QStringLiteral("view_toggle_properties"));
    auto* toolboxAction = toolboxDock_->toggleViewAction();
    toolboxAction->setObjectName(QStringLiteral("view_toggle_node_library"));
    view->addAction(propertiesAction);
    view->addAction(toolboxAction);
    view->addSeparator();
    view->addAction(findChild<QAction*>(QStringLiteral("view_fullscreen")));

    auto* layoutMenu = edit->addMenu(QStringLiteral("对齐与布局"));
    using Stack=commands::GraphCommandStack;
    for(const auto& pair : {qMakePair(QStringLiteral("左对齐"),Stack::Alignment::left),qMakePair(QStringLiteral("水平居中"),Stack::Alignment::horizontalCenter),qMakePair(QStringLiteral("右对齐"),Stack::Alignment::right),qMakePair(QStringLiteral("顶对齐"),Stack::Alignment::top),qMakePair(QStringLiteral("垂直居中"),Stack::Alignment::verticalCenter),qMakePair(QStringLiteral("底对齐"),Stack::Alignment::bottom)})layoutMenu->addAction(pair.first,this,[this,pair]{editor_->commands()->alignSelection(pair.second);});
    layoutMenu->addAction(QStringLiteral("水平分布"),this,[this]{editor_->commands()->distributeSelection(Stack::Distribution::horizontal);});
    layoutMenu->addAction(QStringLiteral("垂直分布"),this,[this]{editor_->commands()->distributeSelection(Stack::Distribution::vertical);});
    auto* autoLayout=layoutMenu->addAction(QStringLiteral("自动布局"),this,[this]{editor_->commands()->autoLayout();});autoLayout->setObjectName("action_auto_layout");
    auto* logicVisible=view->addAction(QStringLiteral("显示逻辑线与门"));logicVisible->setCheckable(true);logicVisible->setChecked(true);connect(logicVisible,&QAction::toggled,editor_->canvas(),&canvas::CanvasView::setLogicVisible);
    connect(findChild<QAction*>("view_toggle_minimap"),&QAction::toggled,editor_->canvas(),&canvas::CanvasView::setMiniMapVisible);
    connect(findChild<QAction*>("view_toggle_grid"),&QAction::toggled,editor_->canvas(),&canvas::CanvasView::setGridVisible);
    file->addAction(QStringLiteral("绑定源文件…"),this,[this]{const auto path=QFileDialog::getOpenFileName(this,QStringLiteral("绑定任务源文件"));if(!path.isEmpty())editor_->setSource(path);});

    file->addAction(QStringLiteral("新建媒体容器…"),this,[this]{const auto paths=QFileDialog::getOpenFileNames(this,QStringLiteral("选择容器源文件（按编号顺序）"));if(!paths.isEmpty()&&editor_->confirmDiscard()){editor_->newDocument();editor_->setContainerSources(paths);}});
    auto* pluginMenu=menuBar()->addMenu(QStringLiteral("插件"));
    pluginMenu->addAction(QStringLiteral("启用并校验已有安装目录…"),this,[this]{const auto root=QFileDialog::getExistingDirectory(this,QStringLiteral("选择已有插件安装根"),QSettings().value("plugins/root",QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)+"/plugins").toString());if(!root.isEmpty()){QSettings().setValue("plugins/root",root);setPluginsEnabled(true);editor_->refreshPlugins(root,true);}});
    pluginMenu->addAction(QStringLiteral("刷新当前启用目录"),this,[this]{editor_->refreshPlugins(QSettings().value("plugins/root").toString(),pluginsEnabled_);});
    pluginMenu->addAction(QStringLiteral("停用插件"),this,[this]{setPluginsEnabled(false);});
    auto* help = menuBar()->addMenu(QStringLiteral("帮助(&H)"));
    help->setObjectName(QStringLiteral("menu_help"));
    help->addAction(findChild<QAction*>(QStringLiteral("help_about")));
    help->addAction(findChild<QAction*>(QStringLiteral("help_shortcuts")));
}

void MainWindow::createToolbar() {
    auto* toolbar = addToolBar(QStringLiteral("主工具栏"));
    toolbar->setObjectName(QStringLiteral("main_toolbar"));
    toolbar->setMovable(false);
    toolbar->setToolButtonStyle(Qt::ToolButtonTextOnly);
    for (const auto& name : {"action_new", "action_save", "action_undo", "action_redo"})
        toolbar->addAction(findChild<QAction*>(QString::fromLatin1(name)));
    toolbar->addAction(findChild<QAction*>(QStringLiteral("action_validate_graph")));
    toolbar->addSeparator();
    auto* zoomOut = toolbar->addAction(QStringLiteral("−"));
    zoomOut->setObjectName(QStringLiteral("view_zoom_out"));
    zoomOut->setToolTip(QStringLiteral("缩小画布"));
    connect(zoomOut, &QAction::triggered, this, [this] { setZoom(zoom_ - 10); });
    auto* zoomLabel = new QLabel(QStringLiteral("100%"), toolbar);
    zoomLabel->setObjectName(QStringLiteral("toolbar_zoom"));
    zoomLabel->setMinimumWidth(48);
    zoomLabel->setAlignment(Qt::AlignCenter);
    toolbar->addWidget(zoomLabel);
    auto* zoomIn = toolbar->addAction(QStringLiteral("+"));
    zoomIn->setObjectName(QStringLiteral("view_zoom_in"));
    zoomIn->setToolTip(QStringLiteral("放大画布"));
    connect(zoomIn, &QAction::triggered, this, [this] { setZoom(zoom_ + 10); });
    connect(findChild<QAction*>(QStringLiteral("view_zoom_100")), &QAction::triggered, this, [this] { setZoom(100); });
    connect(findChild<QAction*>(QStringLiteral("view_reset_zoom")), &QAction::triggered, this, [this] { setZoom(100); });
    connect(findChild<QAction*>(QStringLiteral("view_fit_canvas")), &QAction::triggered, editor_->canvas(), &canvas::CanvasView::fitToContent);
    connect(findChild<QAction*>(QStringLiteral("help_about")), &QAction::triggered, this, [this] {
        statusBar()->showMessage(QStringLiteral("FFmpeg++ Qt6 节点编辑器"), 3000);
    });
}

void MainWindow::createNavigation() {
    navigationPane_ = new QWidget(this);
    navigationPane_->setObjectName(QStringLiteral("navigation_pane"));
    navigationPane_->setMinimumWidth(kNavigationCollapsedWidth);
    navigationPane_->setMaximumWidth(kNavigationExpandedWidth);
    navigationPane_->setSizePolicy(QSizePolicy::Fixed, QSizePolicy::Expanding);
    auto* layout = new QVBoxLayout(navigationPane_);
    layout->setContentsMargins(8, 10, 8, 10);
    layout->setSpacing(8);
    collapseNavigationAction_ = new QAction(QStringLiteral("收起导航"), this);
    collapseNavigationAction_->setObjectName(QStringLiteral("navigation_toggle_collapse"));
    auto* collapse = new QPushButton(collapseNavigationAction_->text(), navigationPane_);
    collapse->setObjectName(QStringLiteral("navigation_collapse_button"));
    collapse->setToolTip(QStringLiteral("收起或展开导航栏"));
    connect(collapse, &QPushButton::clicked, this, &MainWindow::toggleNavigation);
    layout->addWidget(collapse);

    navigation_ = new QListWidget(navigationPane_);
    navigation_->setObjectName(QStringLiteral("main_navigation"));
    navigation_->setStyleSheet(QString::fromLatin1(kNavigationStyle));
    navigation_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    navigation_->setSpacing(2);
    layout->addWidget(navigation_, 1);
    auto addDestination = [this](const QString& label, int route, const QString& tip) {
        auto* item = new QListWidgetItem(label, navigation_);
        item->setData(Qt::UserRole, route);
        item->setToolTip(tip);
    };
    addDestination(QStringLiteral("项目"), 4, QStringLiteral("项目与节点编辑器"));
    addDestination(QStringLiteral("队列"), 1, QStringLiteral("处理队列"));
    addDestination(QStringLiteral("配置库"), 2, QStringLiteral("配置库"));
    addDestination(QStringLiteral("设置"), 3, QStringLiteral("设置"));
    connect(navigation_, &QListWidget::currentRowChanged, this, [this](int row) {
        if (row < 0) return;
        navigateTo(navigation_->item(row)->data(Qt::UserRole).toInt());
    });
    navigationAnimation_ = new QPropertyAnimation(navigationPane_, "maximumWidth", this);
    navigationAnimation_->setDuration(260);
    navigationAnimation_->setEasingCurve(QEasingCurve::InOutCubic);
}

QWidget* MainWindow::makePlaceholder(const QString& title, const QString& detail) {
    auto* page = new QWidget(this);
    page->setObjectName(QStringLiteral("route_%1").arg(title));
    auto* layout = new QVBoxLayout(page);
    layout->setContentsMargins(28, 24, 28, 24);
    layout->setSpacing(10);
    auto* heading = new QLabel(title, page);
    heading->setObjectName(QStringLiteral("page_heading"));
    QFont headingFont = heading->font();
    headingFont.setPointSize(16);
    headingFont.setWeight(QFont::DemiBold);
    heading->setFont(headingFont);
    auto* description = new QLabel(detail, page);
    description->setObjectName(QStringLiteral("page_description"));
    description->setWordWrap(true);
    layout->addWidget(heading);
    layout->addWidget(description);
    layout->addStretch(1);
    return page;
}

QWidget* MainWindow::makeEditorPage() {
    auto* page = new QWidget(this);
    page->setObjectName(QStringLiteral("route_editor"));
    auto* layout = new QVBoxLayout(page);
    layout->setContentsMargins(12, 12, 12, 12);
    layout->addWidget(editor_, 1);
    return page;
}

void MainWindow::createEditorRouter() {
    router_ = new QStackedWidget(this);
    router_->setObjectName(QStringLiteral("editor_router"));
    router_->addWidget(makePlaceholder(QStringLiteral("项目"), QStringLiteral("媒体项目与最近打开的处理流程。")));
    router_->addWidget(makePlaceholder(QStringLiteral("队列"), QStringLiteral("排队中的媒体处理任务。")));
    router_->addWidget(makePlaceholder(QStringLiteral("配置库"), QStringLiteral("保存的处理方案与节点模板。")));
    router_->addWidget(makePlaceholder(QStringLiteral("设置"), QStringLiteral("应用、编辑器与扩展设置。")));
    router_->addWidget(makeEditorPage());

    auto* central = new QWidget(this);
    auto* layout = new QHBoxLayout(central);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(0);
    layout->addWidget(navigationPane_);
    layout->addWidget(router_, 1);
    setCentralWidget(central);
}

void MainWindow::createDocks() {
    propertiesDock_ = new QDockWidget(QStringLiteral("属性"), this);
    propertiesDock_->setObjectName(QStringLiteral("properties_dock"));
    propertiesDock_->setFeatures(QDockWidget::DockWidgetClosable | QDockWidget::DockWidgetMovable | QDockWidget::DockWidgetFloatable);
    propertiesDock_->setWidget(editor_->properties());
    editor_->properties()->show();
    addDockWidget(Qt::RightDockWidgetArea, propertiesDock_);
    propertiesDock_->hide();

    toolboxDock_ = editor_->library();
    addDockWidget(Qt::LeftDockWidgetArea, toolboxDock_);
    toolboxDock_->hide();
}

void MainWindow::navigateTo(int index) {
    if (!router_ || index < 0 || index >= router_->count()) return;
    router_->setCurrentIndex(index);
    if (navigation_) {
        for (int row = 0; row < navigation_->count(); ++row) {
            if (navigation_->item(row)->data(Qt::UserRole).toInt() == index || (index == 4 && row == 0)) {
                const QSignalBlocker blocker(navigation_);
                navigation_->setCurrentRow(row);
                break;
            }
        }
    }
    const auto headings = router_->currentWidget()->findChildren<QLabel*>(QStringLiteral("page_heading"));
    if (!headings.isEmpty()) setWindowTitle(QStringLiteral("FFmpeg++ - %1").arg(headings.first()->text()));
    else setWindowTitle(QStringLiteral("FFmpeg++ - 节点编辑器"));
}

void MainWindow::setZoom(int percentage) {
    zoom_ = qBound(30, percentage, 200);
    editor_->canvas()->setZoom(zoom_/100.0);
    const auto text = QStringLiteral("%1%").arg(zoom_);
    if (zoomLabel_) zoomLabel_->setText(text);
    if (auto* toolbarZoom = findChild<QLabel*>(QStringLiteral("toolbar_zoom"))) toolbarZoom->setText(text);
}

void MainWindow::toggleNavigation() {
    navigationCollapsed_ = !navigationCollapsed_;
    navigationAnimation_->stop();
    navigationAnimation_->setStartValue(navigationPane_->width());
    navigationAnimation_->setEndValue(navigationCollapsed_ ? kNavigationCollapsedWidth : kNavigationExpandedWidth);
    navigationAnimation_->start();
    const auto labels = navigationCollapsed_
        ? QStringList{QStringLiteral("项"), QStringLiteral("队"), QStringLiteral("库"), QStringLiteral("设")}
        : QStringList{QStringLiteral("项目"), QStringLiteral("队列"), QStringLiteral("配置库"), QStringLiteral("设置")};
    for (int row = 0; row < navigation_->count(); ++row) { auto* item=navigation_->item(row); item->setText(item->data(Qt::UserRole).toInt()==5 ? (navigationCollapsed_?QStringLiteral("插"):QStringLiteral("插件")) : labels.at(row)); }
    const auto collapseText = navigationCollapsed_ ? QStringLiteral("展开导航") : QStringLiteral("收起导航");
    collapseNavigationAction_->setText(collapseText);
    if (auto* button = findChild<QPushButton*>(QStringLiteral("navigation_collapse_button"))) button->setText(collapseText);
}

void MainWindow::setPluginsEnabled(bool enabled) {
    pluginsEnabled_ = enabled;
    if(!enabled)editor_->refreshPlugins({},false);
    const int existingRow = [&] {
        for (int row = 0; row < navigation_->count(); ++row)
            if (navigation_->item(row)->data(Qt::UserRole).toInt() == 5) return row;
        return -1;
    }();
    if (enabled && existingRow < 0) {
        auto* item = new QListWidgetItem(navigationCollapsed_?QStringLiteral("插"):QStringLiteral("插件"), navigation_);
        item->setData(Qt::UserRole, 5);
        item->setToolTip(QStringLiteral("插件管理"));
        router_->addWidget(makePlaceholder(QStringLiteral("插件"), QStringLiteral("管理已安装的插件。")));
    } else if (!enabled && existingRow >= 0) {
        if(router_->currentIndex()==5)navigateTo(4);
        delete navigation_->takeItem(existingRow);
        if (router_->count() > 5) {
            auto* pluginPage = router_->widget(5);
            router_->removeWidget(pluginPage);
            pluginPage->deleteLater();
        }
    }
}
void MainWindow::closeEvent(QCloseEvent* event) { if(editor_->confirmDiscard())event->accept();else event->ignore(); }

}
