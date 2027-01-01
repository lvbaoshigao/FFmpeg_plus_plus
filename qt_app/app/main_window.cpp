#include <QCoreApplication>
#include "main_window.h"
#include "maintenance_settings.h"
#include "update_settings.h"
#include "window_bar.h"
#include "home_page.h"
#include "home_search.h"
#include "settings_search.h"
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QTableWidget>
#include <QTextCursor>
#include "editor_window.h"
#include "editor_workspace.h"
#include "canvas_view.h"
#include "library_panel.hpp"
#include "property_panel.h"
#include "workbench_pages.h"
#include "icons.h"
#include "motion.h"
#include "media_artwork.h"
#include "general_settings.h"
#include "editor_preferences.h"
#include "task_queue.h"
#include "quick_mode.h"
#include "ai_chat.h"
#include "extension_settings.h"
#include "project_media.h"
#include "shell_shortcuts.h"
#include "mcp_settings.h"
#include <QCloseEvent>
#include <memory>
#include <optional>
#include <vector>
#include <QDir>
#include <QToolButton>
#include <QFileDialog>
#include <QFileInfo>
#include <QFontMetrics>
#include <QSettings>
#include <QSysInfo>
#include <QPushButton>
#include <QStandardPaths>

#include <QAction>
#include <QApplication>
#include <QDockWidget>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDynamicPropertyChangeEvent>
#include <QEvent>
#include <QFrame>
#include <QHBoxLayout>
#include <QKeyEvent>
#include <QComboBox>
#include <QLineEdit>
#include <QListWidget>
#include <QLabel>
#include <QMenuBar>
#include <QMenu>
#include <QMessageBox>
#include <QNetworkAccessManager>
#include <QShortcut>
#include <QPlainTextEdit>
#include <QPointer>
#include <QStylePainter>
#include <QMouseEvent>
#include <QResizeEvent>
#include <QRegularExpression>
#include <QPushButton>
#include <QSignalBlocker>
#include <QScrollArea>
#include <QScrollBar>
#include <QTimer>
#include <QSizePolicy>
#include <QStackedWidget>
#include <QStatusBar>
#include <QClipboard>
#include <QVBoxLayout>
#include <QWidget>

namespace ffmpegpp::app {
namespace {
// Keep the full name for accessibility. Only the filename may elide.
class DocumentLabel final : public QLabel {
public:
    explicit DocumentLabel(QWidget* parent) : QLabel(parent) {
        setTextFormat(Qt::PlainText);
        setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        setProperty(general_settings::translationDataProperty, true);
        setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    }
protected:
    void paintEvent(QPaintEvent* event) override {
        if (fontMetrics().horizontalAdvance(text()) <= contentsRect().width()) {
            QLabel::paintEvent(event);
            return;
        }
        QStylePainter painter(this);
        painter.drawItemText(contentsRect(), alignment(), palette(), isEnabled(),
                             fontMetrics().elidedText(text(), Qt::ElideMiddle, contentsRect().width()), foregroundRole());
    }
};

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
        setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        setFocusPolicy(Qt::StrongFocus);
        setProperty(general_settings::translationDataProperty, true);
        auto* copy = new QAction(QStringLiteral("复制完整文本"), this);
        copy->setObjectName(QStringLiteral("status_copy_text"));
        addAction(copy);
        connect(copy, &QAction::triggered, this, [this] { QApplication::clipboard()->setText(fullText_); });
        auto* details = new QAction(QStringLiteral("查看完整结果"), this);
        addAction(details);
        connect(details, &QAction::triggered, this, [this] { showDetails(); });
        hide();
    }
    void setResult(const QString& text) {
        fullText_ = text;
        setToolTip(text + QLatin1Char('\n') + localize(QStringLiteral("按回车或双击查看完整结果")));
        setLocalizedText(this, QStringLiteral("%1"), {text}, "accessibleDescription");
        setVisible(!text.isEmpty());
        updateSummary();
    }
protected:
    void resizeEvent(QResizeEvent* event) override {
        QLabel::resizeEvent(event);
        updateSummary();
    }
    void keyPressEvent(QKeyEvent* event) override {
        if (event->matches(QKeySequence::Copy)) {
            QApplication::clipboard()->setText(hasSelectedText() ? selectedText() : fullText_);
            event->accept();
            return;
        }
        if (event->key() == Qt::Key_Return || event->key() == Qt::Key_Enter || event->key() == Qt::Key_Space) {
            showDetails();
            event->accept();
            return;
        }
        QLabel::keyPressEvent(event);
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
        dialog->setWindowTitle(localize(QStringLiteral("完整操作结果")));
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

constexpr int kHome = 7;
constexpr int kNavigationExpandedWidth = 212;
constexpr int kNavigationCollapsedWidth = 72;
}

MainWindow::MainWindow(QWidget* parent, QNetworkAccessManager* marketplaceNetwork)
    : QMainWindow(parent), marketplaceNetwork_(marketplaceNetwork) {
    setWindowTitle(QStringLiteral("FFmpeg++"));
    setObjectName(QStringLiteral("ffmpegpp_main_window"));
    setWindowIcon(theme::appIcon());
    applySavedMotionPreference();
    resize(1180, 760);
    setMinimumSize(760, 500);

    editor_ = new EditorWorkspace(this);
    editorWindow_ = new EditorWindow(editor_, this);
    taskQueue_ = new TaskQueue(editor_, this);
    bindMcpTaskQueue(editor_, taskQueue_);
    createActions();
    createNavigation();
    createEditorRouter();
    auto* caption = new WindowBar(this);
    auto* search = new HomeSearch(caption);
    caption->setCenterWidget(search);
    auto templateNames = std::make_shared<std::optional<std::vector<std::pair<QString, QString>>>>();
    connect(search, &HomeSearch::searchActivated, search, [templateNames] { templateNames->reset(); });
    search->setContentSearch([this, templateNames](const QString& command, const QString& query) {
        QList<HomeSearchResult> hits;
        // Search value snapshots only. Optional pages remain unloaded until a result is opened.
        const bool global = command.isEmpty();
        const auto matches = [&query](const QString& text) { return query.isEmpty() || settingsSearchMatches(text, query); };
        if (global || command == "config") {
            if (!templateNames->has_value()) *templateNames = reusableGraphTemplateNames();
            for (const auto& [id, name] : templateNames->value()) {
                if (matches(name)) hits.append({"config", name, localize(QStringLiteral("节点模板")), id});
                if (hits.size() >= 12) break;
            }
        }
        if (global || command == "task") {
            const auto items = QJsonDocument::fromJson(QSettings().value(QLatin1String(project_media::itemsKey)).toByteArray())
                .object().value("items").toArray();
            int count=0;
            for (const auto& item : items) {
                const auto path = item.toObject().value("path").toString();
                if (matches(QFileInfo(path).fileName())) {
                    hits.append({"task", QFileInfo(path).fileName(), localize(QStringLiteral("媒体任务")), path});
                    if (++count >= 12) break;
                }
            }
        }
        if (global || command == "queue") {
            int count=0;
            for (const auto& task : taskQueue_->tasks()) {
                const auto status = taskStatusText(task.status);
                const auto name = task.plan.label.isEmpty() ? QFileInfo(task.plan.inputPath).fileName() : task.plan.label;
                if (matches(QStringList{name, status, task.id, task.plan.inputPath, task.plan.outputPath, task.error}.join(' '))) {
                    hits.append({"queue", name, localizedText(QStringLiteral("任务队列 · %1"), {status}), task.id});
                    if (++count >= 12) break;
                }
            }
        }
        if (global || command == "log") {
            if (const auto* service = maintenanceLogService(editor_)) {
                const auto entries = service->entries();
                int count=0;
                for (auto it=entries.crbegin(); it!=entries.crend(); ++it) {
                    if (matches(*it)) {
                        hits.append({"log", it->section(QStringLiteral(" · "), 2), it->section(QStringLiteral(" · "), 0, 1), *it});
                        if (++count >= (global ? 4 : 12)) break;
                    }
                }
            }
        }
        if (command == "plugin search") {
            const auto* route = router_->widget(5);
            for (const auto& name : extensionCompletionNames(route->findChild<QWidget*>("extension_page")))
                if (matches(name)) hits.append({"plugin", name, localize(QStringLiteral("插件市场")), "search " + name});
        }
        return hits;
    });
    connect(search, &HomeSearch::resourceRequested, this, [this](const QString& command, const QString& id, const QString& query) {
        if (command == "home") { navigateTo(kHome); return; }
        if (command == "editor") { showNodeEditor(editor()); return; }
        if (command == "about") { if (auto* action = findChild<QAction*>("shell_version")) action->trigger(); return; }
        if (command == "plugin") { openPlugins(id); return; }
        const int route = command == "log" ? 6 : command == "queue" ? 1 : command == "task" ? 0 : 2;
        navigateTo(route);
        auto* page = router_->widget(route);
        const auto fieldName = route == 6 ? "log_search" : route == 1 ? "task_queue_search" : route == 0 ? "project_media_search" : "";
        auto* field = page->findChild<QLineEdit*>(QLatin1String(fieldName));
        if (route == 6) {
            for (const auto* name : {"log_source", "log_level"})
                if (auto* choice = page->findChild<QComboBox*>(name)) choice->setCurrentIndex(0);
        } else if (route == 1) {
            if (auto* choice = page->findChild<QComboBox*>("task_queue_status_filter")) choice->setCurrentIndex(0);
        } else if (route == 0) {
            if (auto* choice = page->findChild<QComboBox*>("project_media_filter")) choice->setCurrentIndex(0);
        }
        if (field) {
            field->setText(route == 1 && !id.isEmpty() ? id : route == 0 && !id.isEmpty() ? QFileInfo(id).fileName() : query);
            field->setFocus();
            field->selectAll();
        }
        if (route == 1 && !id.isEmpty()) {
            if (auto* table = page->findChild<QTableWidget*>("task_queue_table")) {
                for (int row=0; row<table->rowCount(); ++row) if (table->item(row,0)->data(Qt::UserRole).toString() == id) {
                    table->selectRow(row); table->scrollToItem(table->item(row,0)); break;
                }
            }
        } else if (route == 0 && !id.isEmpty()) {
            if (auto* list = page->findChild<QListWidget*>("project_media_list")) {
                for (int row=0; row<list->count(); ++row) if (list->item(row)->data(project_media::pathRole).toString() == id) {
                    list->setCurrentRow(row, QItemSelectionModel::NoUpdate); list->scrollToItem(list->item(row)); break;
                }
            }
        } else if (route == 2 && !id.isEmpty()) {
            if (auto* list = page->findChild<QListWidget*>("configuration_templates")) {
                for (int row=0; row<list->count(); ++row) if (list->item(row)->data(Qt::UserRole).toString() == id) {
                    list->setCurrentRow(row); list->scrollToItem(list->item(row));
                    if (auto* scroll = page->findChild<QScrollArea*>("configuration_page")) scroll->ensureWidgetVisible(list);
                    list->setFocus(); break;
                }
            }
        } else if (route == 6 && !id.isEmpty()) {
            if (auto* text = page->findChild<QPlainTextEdit*>("log_entries")) {
                auto cursor = text->document()->find(id);
                if (!cursor.isNull()) { text->setTextCursor(cursor); text->ensureCursorVisible(); }
            }
        }
    });
    connect(search, &HomeSearch::pluginRequested, this, &MainWindow::openPlugins);
    connect(search, &HomeSearch::fileRequested, this, &MainWindow::openRecentProject);
    connect(search, &HomeSearch::settingRequested, this, [this](const QString& query, const QString& panelId) {
        openSettingsWindow(panelId == "settings_shell_shortcuts" ? QStringLiteral("shortcuts") : QStringLiteral("all"));
        auto* field = settingsWindow_->findChild<QLineEdit*>("settings_search");
        auto* page = settingsWindow_->findChild<QScrollArea*>("settings_page");
        if (!field || !page) return;
        field->setText(query);
        field->setFocus();
        field->selectAll();
        locateSettingsSearchResult(page, panelId);
    });
    connect(caption, &WindowBar::settingsRequested, this, [this] { openSettingsWindow(); });
    aiDock_ = editorWindow_->findChild<QDockWidget*>(QStringLiteral("ai_chat_dock"));
    connect(editorWindow_, &EditorWindow::enqueueRequested, this, &MainWindow::enqueueEditorGraph);
    connect(editorWindow_, &EditorWindow::navigateRequested, this, [this](int route) {
        navigateTo(route);
        // The standalone editor can obscure the entire workspace, including
        // the Sources menu. Bring the requested window forward with its tabs intact.
        if (router_->currentIndex() != route) return;
        setWindowState(windowState() & ~Qt::WindowMinimized);
        show();
        raise();
        activateWindow();
    });
    connect(editorWindow_, &EditorWindow::settingsRequested, this, [this] { showSettingsFor(editorWindow_, {}); });
    connect(editorWindow_, &EditorWindow::enablePluginsRequested, this, [this] {
        showSettingsFor(editorWindow_, QStringLiteral("experimental"));
    });
    connect(editorWindow_, &EditorWindow::disablePluginsRequested, this, [this] { setPluginsEnabled(false); });
    connect(editorWindow_, &EditorWindow::refreshPluginsRequested, this, [this] {
        editorWindow_->refreshPlugins(QSettings().value("plugins/root").toString(), pluginsEnabled_);
    });
    connect(editorWindow_, &EditorWindow::aiChatRequested, this, [this](EditorWorkspace* workspace) {
        QPointer<EditorWorkspace> requested = workspace;
        if (!requested || requested != editor()) return;
        auto* chat = createAiChatPanel(requested, aiDock_);
        if (!requested || requested != editor()) {
            delete chat;
            return;
        }
        editorWindow_->setAiChatForActive(chat);
    });

    documentLabel_ = new DocumentLabel(this);
    documentLabel_->setObjectName(QStringLiteral("document_status"));
    documentLabel_->setText(localize(QStringLiteral("未命名图文档")));
    zoomLabel_ = new QLabel(QStringLiteral("100%"), this);
    zoomLabel_->setObjectName(QStringLiteral("zoom_status"));
    zoomLabel_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
    statusBar()->setSizeGripEnabled(false); // WindowBar owns the rounded corner grip.
    statusBar()->addWidget(documentLabel_, 1);
    auto* resultLabel = new StatusResultLabel(statusBar());
    statusBar()->addPermanentWidget(resultLabel, 1);
    statusBar()->addPermanentWidget(zoomLabel_);
    auto* logs = new QToolButton(statusBar());
    logs->setObjectName(QStringLiteral("status_logs"));
    logs->setProperty("retainIcon", true);
    logs->setIcon(theme::icon(theme::Icon::Logs));
    logs->setIconSize(QSize(14, 14));
    logs->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    logs->setAutoRaise(true);
    logs->setCheckable(true);
    logs->setFocusPolicy(Qt::TabFocus);
    setLocalizedText(logs, QStringLiteral("日志"));
    setLocalizedText(logs, QStringLiteral("日志"), {}, "accessibleName");
    setLocalizedText(logs, QStringLiteral("日志"), {}, "toolTip");
    logs->ensurePolished();
    logs->setFixedHeight(qMax(logs->fontMetrics().height(), logs->iconSize().height()) + 8);
    statusBar()->setFixedHeight(logs->height() + 6);
    statusBar()->addPermanentWidget(logs);
    connect(logs, &QToolButton::clicked, this, &MainWindow::toggleLogPanel);
    statusBar()->setProperty(general_settings::translationDataProperty, true);
    connect(statusBar(), &QStatusBar::messageChanged, this, [this, resultLabel](const QString& text) {
        showingReady_ = false;
        documentLabel_->setVisible(text.isEmpty());
        resultLabel->setResult(text);
        statusBar()->setToolTip(text);
    });
    showReadyStatus();
    const auto showOutput = [this](const QString& text) {
        // QStatusBar emits no change if output happens to equal the initial text.
        showingReady_ = false;
        statusBar()->showMessage(text, 10000);
    };
    connect(taskQueue_, &TaskQueue::message, this, showOutput);
    connect(taskQueue_, &TaskQueue::message, this, [](const QString& message) { recordApplicationLog(message, QStringLiteral("queue")); });
    new ShellShortcutRouter(this, [this] { return router_->currentIndex(); }, [this](const QString& id) {
        if (id == "nav_home") { navigateTo(kHome); return true; }
        if (id == "nav_plugins" && pluginsEnabled_) { navigateTo(5); return true; }
        if (id == QStringLiteral("nav_projects")) { navigateTo(0); return true; }
        if (id == QStringLiteral("nav_queue")) { navigateTo(1); return true; }
        if (id == QStringLiteral("nav_configurations")) { navigateTo(2); return true; }
        if (id == QStringLiteral("nav_settings")) { openSettingsWindow(); return true; }
        if (id == QStringLiteral("nav_editor")) { navigateTo(4); return true; }
        if (id == QStringLiteral("nav_logs")) { navigateTo(6); return true; }
        if (id == "project_media_add") {
            chooseProjectMediaFiles(router_->currentWidget()->findChild<QWidget*>("project_media_page"));
            return true;
        }
        if (id == QStringLiteral("queue_start_all")) { taskQueue_->startAll(); return true; }
        if (id == QStringLiteral("queue_stop_all")) { taskQueue_->stopAll(); return true; }
        auto* current = router_->currentWidget();
        // Page contents may have been evicted and recreated since the last key press.
        auto* scope = router_->currentIndex() == kHome ? static_cast<QWidget*>(menuBar()) : current;
        if (!scope) return false;
        auto* field = id == "extensionSearchField" ? extensionSearch_.data() :
                      id == "settings_search" ? settingsSearch_.data() : scope->findChild<QLineEdit*>(id);
        if (field && field->isVisible() && field->isEnabled()) {
            field->setFocus(Qt::ShortcutFocusReason);
            field->selectAll();
            return true;
        }
        if (auto* button = scope->findChild<QAbstractButton*>(id); button && button->isVisible() && button->isEnabled()) {
            button->click();
            return true;
        }
        auto* action = scope->findChild<QAction*>(id);
        if (!action || !action->isEnabled()) return false;
        action->trigger();
        return true;
    });
    // Only the pinned canvas participates in the shell's initial resize-to-fit.
    connect(editor_->canvas(), &canvas::CanvasView::viewportChanged, this, [this] { followCanvasFit_ = false; });
    const auto bindEditorStatus = [this, showOutput](EditorWorkspace* workspace) {
        disconnect(documentConnection_);
        disconnect(viewportConnection_);
        disconnect(messageConnection_);
        if (!workspace) return;
        documentConnection_ = connect(workspace, &EditorWorkspace::documentChanged, this, &MainWindow::updateEditorHeader);
        viewportConnection_ = connect(workspace->canvas(), &canvas::CanvasView::viewportChanged, this, &MainWindow::updateEditorZoom);
        messageConnection_ = connect(workspace, &EditorWorkspace::message, this, showOutput);
        updateEditorZoom(workspace->canvas()->zoom());
        updateEditorHeader();
    };
    connect(editor_, &EditorWorkspace::documentChanged, this, [this] {
        if (quickEditorActive() && editor() != editor_) updateEditorHeader();
    });
    connect(editorWindow_, &EditorWindow::activeEditorChanged, this, bindEditorStatus);
    bindEditorStatus(editor());
    qApp->installEventFilter(this);
    pluginLocale_ = effectivePluginLanguage();
    if (ffmpegpp::app::pluginsEnabled()) setPluginsEnabled(true);
    translateWidgetTree(this);
    updateEditingMode();
    navigateTo(kHome);
    createMenus();
    navigationCollapsed_ = QSettings().value("ui/navigationCollapsed", false).toBool();
    updateNavigationWidth();
}

EditorWorkspace* MainWindow::editor() const {
    return editorWindow_ ? editorWindow_->activeEditor() : editor_;
}

MainWindow::~MainWindow() {
    if (qApp) qApp->removeEventFilter(this);
    // Return caption fields before QObject destroys the menu bar. Pages can
    // still receive palette changes while waiting for deferred destruction.
    for (const auto index : {3, 5}) {
        auto* route = router_ ? router_->widget(index) : nullptr;
        auto* page = route && route->layout() && route->layout()->count()
            ? route->layout()->itemAt(0)->widget() : nullptr;
        auto* search = index == 3 ? settingsSearch_.data() : extensionSearch_.data();
        if (page && search) search->setParent(page);
    }
    // TaskQueue destruction cancels only active workers. Keep pending tasks for restart.
    disconnect(documentConnection_);
    disconnect(viewportConnection_);
    disconnect(messageConnection_);
    if (taskQueue_) disconnect(taskQueue_, nullptr, this, nullptr);
    if (editor_) disconnect(editor_, nullptr, this, nullptr);
}

void MainWindow::createActions() {
    auto* bindSource = new QAction(theme::icon(theme::Icon::Link), QStringLiteral("绑定源文件"), this);
    bindSource->setObjectName(QStringLiteral("action_bind_source"));
    connect(bindSource, &QAction::triggered, this, [this] {
        QPointer<EditorWorkspace> target = quickEditorActive() ? editor_ : editor();
        if (!target || target->busy()) return;
        const auto path = QFileDialog::getOpenFileName(this, localize(QStringLiteral("绑定任务源文件")));
        if (target && !target->busy() && !path.isEmpty()) target->setSource(path);
    });
    auto* enqueue = new QAction(QStringLiteral("加入任务队列"), this);
    enqueue->setObjectName(QStringLiteral("action_enqueue_graph"));
    connect(enqueue, &QAction::triggered, this, [this] {
        if (!quickEditorActive()) enqueueEditorGraph(editor());
    });
}

void MainWindow::createMenus() {
    auto* bar = menuBar();
    auto* left = new QWidget(bar);
    left->setFixedHeight(WindowBar::workspaceHeight);
    auto* row = new QHBoxLayout(left);
    row->setContentsMargins(0,0,6,0);
    row->setSpacing(0);
    auto* back = new QToolButton(left);
    back->setObjectName("shell_back");
    back->setIcon(theme::icon(theme::Icon::ChevronLeft));
    back->setIconSize({20,20});
    back->setFixedSize(40, WindowBar::workspaceHeight);
    back->setToolTip(QStringLiteral("返回首页"));
    back->setAccessibleName(back->toolTip());
    back->setFocusPolicy(Qt::TabFocus);
    row->addWidget(back);
    connect(back, &QToolButton::clicked, this, [this] { navigateTo(kHome); });
    const auto tab = [this, left, row](const char* id, const QString& label, int route) {
        auto* button = new QToolButton(left);
        button->setObjectName(id);
        button->setProperty("routeTab", true);
        button->setCheckable(true);
        button->setAutoExclusive(true);
        button->setText(label);
        button->setAccessibleName(label);
        button->setFocusPolicy(Qt::TabFocus);
        button->setFixedHeight(WindowBar::workspaceHeight);
        button->setMinimumWidth(66);
        connect(button, &QToolButton::clicked, this, [this, route] { navigateTo(route); });
        row->addWidget(button);
        return button;
    };
    auto* tasks = tab("shell_tasks", QStringLiteral("任务"), 0);
    auto* queue = tab("shell_queue", QStringLiteral("队列"), 1);
    bar->setCornerWidget(left, Qt::TopLeftCorner);

    auto* sources = bar->addMenu(QStringLiteral("软件源(&S)"));
    sources->setObjectName("shell_menu_sources");
    connect(sources, &QMenu::aboutToShow, this, [this, sources] {
        populateExtensionSourceMenu(router_->widget(5)->findChild<QWidget*>("extension_page"), sources);
    });
    auto* file = bar->addMenu(QStringLiteral("文件(&F)"));
    file->setObjectName(QStringLiteral("shell_menu_file"));
    auto* create = file->addMenu(theme::icon(theme::Icon::NewFile), QStringLiteral("新建"));
    create->setObjectName("shell_menu_new");
    auto* task = create->addAction(theme::icon(theme::Icon::Video), QStringLiteral("任务"), this, [this] {
        navigateTo(0);
        chooseProjectMediaFiles(router_->widget(0)->findChild<QWidget*>("project_media_page"));
    });
    task->setObjectName("shell_new_task");
    auto* project = create->addAction(theme::icon(theme::Icon::Node), QStringLiteral("项目"), this, [this] {
        showNodeEditor(editorWindow_->createDocumentTab());
    });
    project->setObjectName("shell_new_project");
    auto* recent = file->addMenu(theme::icon(theme::Icon::Clock), QStringLiteral("最近打开"));
    recent->setObjectName("shell_menu_recent");
    connect(recent, &QMenu::aboutToShow, this, [this,recent] {
        recent->clear();
        const auto paths = recentGraphPaths();
        if (paths.isEmpty()) recent->addAction(localize(QStringLiteral("还没有最近的图文档")))->setEnabled(false);
        for (const auto& path : paths) {
            const auto label = fontMetrics().elidedText(QDir::toNativeSeparators(path), Qt::ElideMiddle, 430);
            auto* action = recent->addAction(QString(label).replace('&', QStringLiteral("&&")), this,
                                             [this,path] { openRecentProject(path); });
            action->setProperty(general_settings::translationDataProperty, true);
            action->setData(path);
        }
    });
    file->addSeparator();
    const auto fileCommand = [this, file](int route, const QString& id, theme::Icon icon, const QString& title) {
        // Pages can be evicted. Resolve the current page only after navigation.
        auto* action = file->addAction(theme::icon(icon), title, this, [this, route, id] {
            navigateTo(route);
            if (auto* button = router_->currentWidget()->findChild<QPushButton*>(id)) button->click();
        });
        action->setObjectName(QStringLiteral("shell_") + id);
    };
    file->addAction(theme::icon(theme::Icon::Open), QStringLiteral("打开项目"), this, [this] { openRecentProject({}); })
        ->setObjectName("shell_open_project");
    fileCommand(2, "configuration_open", theme::Icon::Open, QStringLiteral("打开配置"));
    fileCommand(2, "configuration_import", theme::Icon::Import, QStringLiteral("导入 FPPX"));
    file->addSeparator();
    file->addAction(theme::icon(theme::Icon::Exit), QStringLiteral("退出"), this, &QWidget::close);

    auto* edit = menuBar()->addMenu(QStringLiteral("编辑(&E)"));
    edit->setObjectName(QStringLiteral("shell_menu_edit"));
    auto* search = edit->addAction(theme::icon(theme::Icon::Search), QStringLiteral("搜索素材"), this, [this] {
        navigateTo(0);
        if (auto* action = router_->currentWidget()->findChild<QAction*>("project_search")) action->trigger();
    });
    search->setObjectName(QStringLiteral("shell_project_search"));
    auto* separator = edit->addSeparator();
    edit->addAction(theme::icon(theme::Icon::Settings), QStringLiteral("设置"), this, [this] { openSettingsWindow(); });
    const auto refreshEdit = [this, edit, separator](int route) {
        // Use the page's actions directly so enablement and selection text stay in sync.
        for (auto* action : edit->actions())
            if (action->parent() != edit) edit->removeAction(action);
        if (route != 0) return;
        for (const auto* id : {"project_select_all", "project_invert_selection", "project_clear_all", "queue_add_all"}) {
            if (auto* action = router_->currentWidget()->findChild<QAction*>(id)) edit->insertAction(separator, action);
        }
    };
    connect(router_, &QStackedWidget::currentChanged, edit, refreshEdit);
    refreshEdit(router_->currentIndex());

    auto* view = menuBar()->addMenu(QStringLiteral("视图(&V)"));
    view->setObjectName(QStringLiteral("shell_menu_view"));
    for (int row = 0; row < navigation_->count(); ++row) {
        auto* item = navigation_->item(row);
        const int route = item->data(Qt::UserRole).toInt();
        if (route == 5) continue;
        view->addAction(item->icon(), item->data(Qt::UserRole + 1).toString(), this, [this, route] { navigateTo(route); });
    }
    view->addAction(theme::icon(theme::Icon::ChevronLeft), QStringLiteral("返回首页"), this,
                    [this] { navigateTo(kHome); });
    view->addSeparator();
    auto* plugins = view->addAction(theme::icon(theme::Icon::Plugin), QStringLiteral("插件"), this, [this] { openPlugins(); });
    plugins->setObjectName("shell_plugins");
    plugins->setVisible(pluginsEnabled_);
    auto* marketplace = view->addAction(theme::icon(theme::Icon::Market), QStringLiteral("插件市场"), this, [this] {
        if (!pluginsEnabled_) return;
        navigateTo(5);
        auto* tab = router_->currentWidget()->findChild<QToolButton*>("extensionMarket");
        if (tab && !tab->isChecked()) tab->click();
    });
    marketplace->setObjectName("shell_marketplace");
    marketplace->setVisible(pluginsEnabled_);
    view->addSeparator();
    auto* sidebar = view->addAction(QStringLiteral("显示侧边栏"));
    sidebar->setObjectName("shell_show_sidebar");
    sidebar->setCheckable(true);
    sidebar->setChecked(QSettings().value("ui/showSidebar", false).toBool());
    view->addAction(collapseNavigationAction_);
    connect(sidebar, &QAction::toggled, this, [this](bool visible) {
        QSettings().setValue("ui/showSidebar", visible);
        navigationPane_->setVisible(visible && router_->currentIndex() != kHome);
        collapseNavigationAction_->setEnabled(!navigationPane_->isHidden());
        updateNavigationWidth();
        if (visible) theme::reveal(navigationPane_);
    });

    auto* help = menuBar()->addMenu(QStringLiteral("关于(&A)"));
    help->setObjectName(QStringLiteral("shell_menu_help"));
    auto* version = help->addAction(theme::icon(theme::Icon::Info), QStringLiteral("版本信息"), this, [this] {
        if (auto* current = findChild<QDialog*>("version_window")) {
            current->showNormal(); current->raise(); current->activateWindow(); return;
        }
        auto* dialog = new QDialog(this);
        dialog->setObjectName("version_window");
        dialog->setWindowTitle(localize("版本信息"));
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        auto* layout = new QVBoxLayout(dialog);
        layout->setContentsMargins(28, 24, 28, 24);
        layout->setSpacing(16);
        auto* title = new QLabel("FFmpeg++", dialog);
        title->setObjectName("panel_heading");
        layout->addWidget(title);
        const auto line = [&](const QString& key, const QString& value) {
            auto* row = new QHBoxLayout;
            auto* label = new QLabel(dialog);
            setLocalizedText(label, key);
            label->setProperty("role", "muted");
            row->addWidget(label); row->addSpacing(28); row->addStretch();
            auto* text = new QLabel(value, dialog);
            text->setProperty(general_settings::translationDataProperty, true);
            text->setTextFormat(Qt::PlainText);
            text->setTextInteractionFlags(Qt::TextSelectableByMouse);
            row->addWidget(text); layout->addLayout(row);
        };
        const auto build = qApp->applicationVersion();
        line(QStringLiteral("桌面版本"), build.isEmpty() ? localize("开发构建（未设置发行版本）") : build);
        line(QStringLiteral("插件宿主版本"), QString::fromLatin1(ffmpegpp::plugins::hostVersion));
        line(QStringLiteral("插件接口版本"), QString::number(ffmpegpp::plugins::hostApiVersion));
        line("Qt", QString::fromLatin1(qVersion()));
        line(QStringLiteral("操作系统"), QSysInfo::prettyProductName() + " · " + QSysInfo::currentCpuArchitecture());
        layout->addWidget(createUpdateCheckPanel(dialog));
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
        connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
        layout->addWidget(buttons);
        dialog->setMinimumWidth(500);
        dialog->show();
    });
    version->setObjectName("shell_version");
    help->addAction(QStringLiteral("致谢与引用"), this, [this] {
        QMessageBox::about(this, localize(QStringLiteral("致谢与引用")),
            localize(QStringLiteral("FFmpeg++ 使用 FFmpeg 处理音视频，使用 Qt 构建桌面界面。第三方组件与授权详见安装包中的 THIRD_PARTY_NOTICES.md。")));
    });
    const auto refreshShell = [this, left, tasks, queue, sources, sidebar, file, edit, view, help](int index) {
        const bool home = index == kHome;
        const bool workflow = index == 0 || index == 1;
        const bool market = index == 5;
        tasks->setVisible(workflow);
        queue->setVisible(workflow);
        tasks->setChecked(index == 0);
        queue->setChecked(index == 1);
        left->setVisible(!home);
        sources->menuAction()->setVisible(market);
        if (!market) {
            sources->close();
            sources->clear();
        }
        if (auto* caption = qobject_cast<WindowBar*>(menuWidget()))
            caption->setCaptionVisible(!workflow);
        file->menuAction()->setVisible(!market);
        edit->menuAction()->setVisible(!market);
        view->menuAction()->setVisible(!market);
        help->menuAction()->setVisible(!market && !workflow);
        if (auto* caption = qobject_cast<WindowBar*>(menuWidget())) {
            caption->setCenterWidget(index == 3 ? settingsSearch_.data() :
                                     market ? extensionSearch_.data() : caption->findChild<HomeSearch*>());
            caption->setCenterVisible(home || index == 3 || market);
        }
        navigationPane_->setVisible(!home && sidebar->isChecked());
        collapseNavigationAction_->setEnabled(!navigationPane_->isHidden());
        statusBar()->setVisible(true);
        updateNavigationWidth();
        if (index == 4) updateEditorLayout();
    };
    connect(router_, &QStackedWidget::currentChanged, this, refreshShell);
    connect(router_, &QStackedWidget::currentChanged, this, [this] { theme::reveal(router_); });
    refreshShell(router_->currentIndex());
    translateWidgetTree(menuBar());
}

void MainWindow::showNodeEditor(EditorWorkspace* target) {
    if (!target) return;
    editorWindow_->activateEditor(target);
    editorWindow_->setWindowState(editorWindow_->windowState() & ~Qt::WindowMinimized);
    editorWindow_->show();
    editorWindow_->raise();
    editorWindow_->activateWindow();
}

void MainWindow::openRecentProject(QString path) {
    if (path.isEmpty()) path = QFileDialog::getOpenFileName(this, localize(QStringLiteral("打开图文档")), {},
                                                            localize(QCoreApplication::translate("FppUi", "节点图 (*.json)")));
    if (path.isEmpty()) return;
    QString error;
    if (auto* target = editorWindow_->openProjectTab(path, &error)) showNodeEditor(target);
    else if (!error.isEmpty()) {
        auto* warning = new QMessageBox(QMessageBox::Warning, localize(QStringLiteral("打开图文档")), {}, QMessageBox::Ok, this);
        warning->setAttribute(Qt::WA_DeleteOnClose);
        warning->setTextFormat(Qt::PlainText);
        warning->setText(localizedText(QStringLiteral("无法打开图文档。\n%1\n%2"), {QDir::toNativeSeparators(path),error}));
        warning->open();
    }
}

void MainWindow::createNavigation() {
    navigationPane_ = new theme::Sidebar(this);
    navigationPane_->setObjectName(QStringLiteral("navigation_pane"));
    navigationPane_->setFixedWidth(kNavigationExpandedWidth);
    auto* contents = navigationPane_->contents();
    auto* layout = new QVBoxLayout(contents);
    layout->setContentsMargins(12, 18, 12, 12);
    layout->setSpacing(14);
    auto* brand = new QWidget(contents);
    brand->setObjectName(QStringLiteral("navigation_brand"));
    auto* brandLayout = new QHBoxLayout(brand);
    brandLayout->setContentsMargins(4, 0, 0, 12);
    brandLayout->setSpacing(10);
    auto* mark = new QLabel(brand);
    mark->setObjectName(QStringLiteral("brand_mark"));
    mark->setFixedSize(36, 36);
    mark->setAlignment(Qt::AlignCenter);
    mark->setPixmap(theme::appIcon().pixmap(QSize(30, 30), devicePixelRatioF()));
    mark->setAccessibleName(QStringLiteral("FFmpeg++"));
    brandLayout->addWidget(mark);
    auto* name = new QLabel(QStringLiteral("FFmpeg++"), brand);
    name->setObjectName(QStringLiteral("brand_name"));
    brandLayout->addWidget(name);
    brandLayout->addStretch();
    layout->addWidget(brand);
    auto* section = new QLabel(QStringLiteral("工作区"), contents);
    section->setObjectName(QStringLiteral("navigation_section_label"));
    section->setProperty("role", QStringLiteral("muted"));
    section->setContentsMargins(5, 3, 5, 0);
    layout->addWidget(section);
    navigation_ = new QListWidget(contents);
    navigation_->setObjectName(QStringLiteral("main_navigation"));
    navigation_->setAccessibleName(QStringLiteral("主导航"));
    navigation_->setMinimumWidth(0);
    navigation_->setIconSize(QSize(20, 20));
    navigation_->setSpacing(2);
    navigation_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    navigation_->setUniformItemSizes(true);
    layout->addWidget(navigation_, 1);
    const auto addDestination = [this](const QString& label, int route, theme::Icon symbol) {
        auto* item = new QListWidgetItem(theme::icon(symbol), label, navigation_);
        item->setData(Qt::UserRole, route);
        item->setData(Qt::UserRole + 1, label);
        item->setData(Qt::AccessibleTextRole, label);
        item->setToolTip(label);
        item->setSizeHint(QSize(140, 52));
    };
    addDestination(QStringLiteral("任务"), 0, theme::Icon::Projects);
    addDestination(QStringLiteral("节点编辑器"), 4, theme::Icon::Node);
    addDestination(QStringLiteral("队列"), 1, theme::Icon::Queue);
    addDestination(QStringLiteral("配置库"), 2, theme::Icon::Library);
    addDestination(QStringLiteral("日志"), 6, theme::Icon::Logs);
    connect(navigation_, &QListWidget::currentRowChanged, this, [this](int row) {
        if (row < 0) return;
        const int route = navigation_->item(row)->data(Qt::UserRole).toInt();
        if (route == 4 && quickEditorActive()) openConfiguredEditor();
        else navigateTo(route);
    });
    auto* divider = new QFrame(contents);
    divider->setObjectName(QStringLiteral("navigation_divider"));
    divider->setFrameShape(QFrame::HLine);
    divider->setFixedHeight(1);
    layout->addWidget(divider);
    auto* footer = new QLabel(QStringLiteral("桌面节点工作台"), contents);
    footer->setObjectName(QStringLiteral("navigation_footer"));
    footer->setAlignment(Qt::AlignCenter);
    layout->addWidget(footer);
    collapseNavigationAction_ = new QAction(QStringLiteral("收起导航"), this);
    collapseNavigationAction_->setObjectName(QStringLiteral("navigation_toggle_collapse"));
    collapseNavigationAction_->setIcon(theme::icon(theme::Icon::PanelLeft));
    connect(collapseNavigationAction_, &QAction::triggered, this, &MainWindow::toggleNavigation);
    auto* collapse = new QPushButton(collapseNavigationAction_->icon(), collapseNavigationAction_->text(), contents);
    collapse->setObjectName(QStringLiteral("navigation_collapse_button"));
    collapse->setToolTip(collapseNavigationAction_->text());
    collapse->setAccessibleName(collapseNavigationAction_->text());
    connect(collapse, &QPushButton::clicked, collapseNavigationAction_, &QAction::trigger);
    layout->addWidget(collapse);
}

QWidget* MainWindow::makeEditorPage() {
    auto* page = new QWidget(this);
    page->setObjectName(QStringLiteral("route_editor"));
    auto* layout = new QVBoxLayout(page);
    layout->setContentsMargins(20, 18, 20, 14);
    layout->setSpacing(12);
    auto* titleRow = new QHBoxLayout;
    auto* title = new QLabel(QStringLiteral("节点编辑器"), page);
    title->setObjectName(QStringLiteral("editor_title"));
    titleRow->addWidget(title);
    auto* document = new DocumentLabel(page);
    document->setObjectName(QStringLiteral("editor_document"));
    titleRow->addWidget(document, 1);
    auto* projects = new QPushButton(theme::icon(theme::Icon::Projects), QStringLiteral("媒体任务"), page);
    projects->setObjectName(QStringLiteral("editor_projects"));
    connect(projects, &QPushButton::clicked, this, [this] { navigateTo(0); });
    titleRow->addWidget(projects);
    layout->addLayout(titleRow);
    auto* context = new QHBoxLayout;
    auto* summary = new QLabel(page);
    summary->setObjectName(QStringLiteral("editor_graph_summary"));
    context->addWidget(summary);
    context->addStretch();
    auto* bind = new QPushButton(theme::icon(theme::Icon::Link), QStringLiteral("绑定源文件"), page);
    bind->setObjectName(QStringLiteral("editor_bind_source"));
    bind->setAccessibleName(bind->text());
    bind->setToolTip(bind->text());
    auto* bindAction = findChild<QAction*>(QStringLiteral("action_bind_source"));
    connect(bind, &QPushButton::clicked, bindAction, &QAction::trigger);
    connect(bindAction, &QAction::enabledChanged, bind, &QPushButton::setEnabled);
    context->addWidget(bind);
    auto* mode = new QPushButton(QStringLiteral("切换编辑模式"), page);
    mode->setObjectName(QStringLiteral("editor_toggle_mode"));
    connect(mode, &QPushButton::clicked, this, [this] {
        if (temporaryQuickMode_) { openConfiguredEditor(); return; }
        QString error;
        if (!setQuickModeEnabled(!quickModeEnabled(), &error)) statusBar()->showMessage(error, 10000);
    });
    context->addWidget(mode);
    auto* enqueue = new QPushButton(QStringLiteral("加入队列"), page);
    enqueue->setObjectName(QStringLiteral("editor_enqueue_graph"));
    enqueue->setProperty("role", QStringLiteral("primary"));
    connect(enqueue, &QPushButton::clicked, findChild<QAction*>(QStringLiteral("action_enqueue_graph")), &QAction::trigger);
    context->addWidget(enqueue);
    layout->addLayout(context);
    editingModes_ = new QStackedWidget(page);
    editingModes_->setObjectName(QStringLiteral("editing_modes"));
    auto* editorWindowPage = new QWidget(editingModes_);
    editorWindowPage->setObjectName(QStringLiteral("editor_window_landing"));
    auto* editorWindowLayout = new QVBoxLayout(editorWindowPage);
    editorWindowLayout->setContentsMargins(28, 28, 28, 28);
    auto* editorWindowMessage = new QLabel(QStringLiteral("节点编辑器已移至独立窗口，可在窗口顶部创建多个编辑页。"), editorWindowPage);
    editorWindowMessage->setObjectName(QStringLiteral("editor_window_landing_message"));
    editorWindowMessage->setWordWrap(true);
    editorWindowMessage->setAlignment(Qt::AlignCenter);
    editorWindowLayout->addStretch();
    editorWindowLayout->addWidget(new MediaArtwork(MediaArtwork::Graph, editorWindowPage));
    editorWindowLayout->addWidget(editorWindowMessage);
    auto* openEditorWindow = new QPushButton(theme::primaryIcon(theme::Icon::External), QStringLiteral("打开节点编辑器窗口"), editorWindowPage);
    openEditorWindow->setObjectName(QStringLiteral("editor_open_window"));
    openEditorWindow->setProperty("role", QStringLiteral("primary"));
    openEditorWindow->setAccessibleName(openEditorWindow->text());
    connect(openEditorWindow, &QPushButton::clicked, this, [this] { navigateTo(4); });
    editorWindowLayout->addWidget(openEditorWindow, 0, Qt::AlignHCenter);
    editorWindowLayout->addStretch();
    editingModes_->addWidget(editorWindowPage);
    // Keep an empty slot until Quick mode is first requested. Its property
    // editors and node choices otherwise remain allocated behind the home page.
    auto* quickPlaceholder = new QWidget(editingModes_);
    quickPlaceholder->setObjectName("quick_mode_placeholder");
    editingModes_->addWidget(quickPlaceholder);
    layout->addWidget(editingModes_, 1);
    auto* hint = new QLabel(editor_->canvas()->panButton() == Qt::LeftButton
        ? QStringLiteral("双击节点库添加节点 · 拖动端口连接 · 左键平移 · 滚轮缩放")
        : QStringLiteral("双击节点库添加节点 · 拖动端口连接 · 右键平移 · 滚轮缩放"), page);
    hint->setObjectName(QStringLiteral("editor_hint"));
    hint->setProperty("role", QStringLiteral("muted"));
    hint->setWordWrap(true);
    layout->addWidget(hint);
    return page;
}

void MainWindow::createEditorRouter() {
    router_ = new QStackedWidget(this);
    router_->setObjectName(QStringLiteral("editor_router"));
    idleCleanup_ = new QTimer(this);
    idleCleanup_->setObjectName("inactive_page_cleanup");
    idleCleanup_->setSingleShot(true);
    idleCleanup_->setInterval(30000);
    connect(idleCleanup_, &QTimer::timeout, this, [this] {
        trimRouteCache(router_->currentIndex(), true);
        // Hidden settings can be rebuilt from preferences. Drafts and in-flight
        // credential writes remain owned by the existing page until completed.
        bool pending = false;
        if (settingsWindow_ && !settingsWindow_->isVisible()) {
            for (const auto* widget : settingsWindow_->findChildren<QWidget*>())
                pending = pending || widget->property("settingsPendingChanges").toBool() ||
                    widget->property("aiCredentialBusy").toBool();
            if (!pending) {
                auto* window = settingsWindow_.data();
                settingsWindow_.clear();
                window->deleteLater();
            }
        }
        const int active = routeCache_.contains(router_->currentIndex()) ? 1 : 0;
        if (pending || routeCache_.size() > active) idleCleanup_->start();
    });
    // Reserve the optional plugin slot, so Logs keeps its route across toggles.
    for (int index = 0; index <= 6; ++index) {
        if (index == 4) { router_->addWidget(makeEditorPage()); continue; }
        auto* route = new QWidget(router_);
        route->setObjectName(QStringLiteral("route_container_%1").arg(index));
        auto* layout = new QVBoxLayout(route);
        layout->setContentsMargins(0, 0, 0, 0);
        router_->addWidget(route);
    }
    home_ = new HomePage(router_, [this](int route) { if (route == 5) openPlugins(); else navigateTo(route); },
                         [this](const QString& path) { openRecentProject(path); });
    router_->addWidget(home_);
    auto* central = new QWidget(this);
    auto* layout = new QHBoxLayout(central);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(0);
    layout->addWidget(navigationPane_);
    layout->addWidget(router_, 1);
    setCentralWidget(central);
}

void MainWindow::ensureRoute(int index) {
    if (index == 4 || index == kHome) return;
    auto* container = router_->widget(index);
    if (!container || !container->layout() || container->layout()->count()) return;
    QWidget* page = nullptr;
    if (index == 0) page = createProjectWorkflowPage(editor_, container,
        [this] { openConfiguredEditor(); }, taskQueue_, [this] {
            // The card loaded its media into the pinned workspace. The library follows the active tab.
            editorWindow_->activateEditor(editor_);
            navigateTo(2);
        },
        [this] { openQuickConfiguredEditor(); }, [this] { showNodeEditor(editor_); });
    else if (index == 2) page = createConfigurationPage(editor(), container, [this] {
        navigateTo(4);
        if (quickEditorActive()) {
            editorWindow_->show();
            editorWindow_->raise();
            editorWindow_->activateWindow();
        }
    }, [this] { navigateTo(0); });
    else if (index == 3) {
        page = createSettingsPage(editor_, container, taskQueue_);
        settingsSearch_ = page->findChild<QLineEdit*>("settings_search");
        connect(page, &QObject::destroyed, settingsSearch_, &QObject::deleteLater);
    }
    else if (index == 1) page = createTaskQueuePage(taskQueue_, editor(), container);
    else if (index == 5) {
        page = createExtensionPage(container, {}, marketplaceNetwork_);
        extensionSearch_ = extensionSearchField(page);
        connect(page, &QObject::destroyed, extensionSearch_, &QObject::deleteLater);
    }
    else if (index == 6) page = createLogPage(editor_, container, [this] {
        openSettingsWindow(QStringLiteral("maintenance"));
    });
    container->layout()->addWidget(page);
    translateWidgetTree(page);
}

void MainWindow::trimRouteCache(int activeIndex, bool releaseInactive) {
    if (activeIndex != 4 && activeIndex != kHome) {
        routeCache_.removeAll(activeIndex);
        routeCache_.append(activeIndex);
    }
    const qsizetype retained = releaseInactive ? (routeCache_.contains(activeIndex) ? 1 : 0) : (noPreload() ? 1 : 2);
    while (routeCache_.size() > retained) {
        qsizetype candidate = -1;
        for (qsizetype position = 0; position < routeCache_.size(); ++position) {
            const int index = routeCache_.at(position);
            if (index == activeIndex) continue;
            auto* route = router_->widget(index);
            bool pending = false;
            if (route) for (const auto* widget : route->findChildren<QWidget*>())
                pending = pending || widget->property("settingsPendingChanges").toBool() ||
                    widget->property("ffmpegpp.keepResident").toBool() || widget->property("aiCredentialBusy").toBool();
            if (!pending) { candidate = position; break; }
        }
        // Unsaved settings drafts stay resident until saved or explicitly reverted.
        if (candidate < 0) break;
        const int index = routeCache_.takeAt(candidate);
        auto* route = router_->widget(index);
        if (!route || !route->layout()) continue;
        while (auto* item = route->layout()->takeAt(0)) {
            // Keep the editor itself resident; only ancillary pages are rebuilt.
            if (auto* page = item->widget()) {
                auto* search = index == 3 ? settingsSearch_.data() : index == 5 ? extensionSearch_.data() : nullptr;
                if (search) search->setParent(page);
                page->hide();
                page->setParent(nullptr);
                page->deleteLater();
            }
            delete item;
        }
    }
}

void MainWindow::openPlugins(const QString& query) {
    auto* container = router_->widget(5);
    if (!pluginsEnabled_) return;
    navigateTo(5);
    openExtensionQuery(container->findChild<QWidget*>("extension_page"), query);
}

void MainWindow::navigateTo(int index) {
    if (!router_ || index < 0 || index >= router_->count() || (index == 5 && !pluginsEnabled_)) return;
    if (router_->currentIndex() != index) {
        static const QStringList routes{"projects", "queue", "presets", "settings", "editor", "plugins", "logs", "home"};
        recordApplicationLog(QStringLiteral("Navigate to %1").arg(routes.value(index)), QStringLiteral("frontend"), QStringLiteral("debug"));
    }
    if (idleCleanup_) idleCleanup_->start();
    ensureRoute(index);
    router_->setCurrentIndex(index);
    if (index == kHome) {
        const QSignalBlocker blocker(navigation_);
        navigation_->setCurrentRow(-1);
        navigation_->clearSelection();
        home_->setFocus(Qt::OtherFocusReason);
        setWindowTitle(QStringLiteral("FFmpeg++"));
        trimRouteCache(index);
        return;
    }
    if (index == 4 && !quickEditorActive() && editorWindow_) {
        editorWindow_->setWindowState(editorWindow_->windowState() & ~Qt::WindowMinimized);
        editorWindow_->show();
        editorWindow_->raise();
        editorWindow_->activateWindow();
    }
    if (navigation_) {
        for (int row = 0; row < navigation_->count(); ++row) {
            if (navigation_->item(row)->data(Qt::UserRole).toInt() == index) {
                const QSignalBlocker blocker(navigation_);
                navigation_->setCurrentRow(row);
                break;
            }
        }
    }
    const QMap<int, QString> titles{{0, QStringLiteral("任务")}, {1, QStringLiteral("队列")},
        {2, QStringLiteral("配置库")}, {3, QStringLiteral("设置")}, {5, QStringLiteral("插件")}, {6, QStringLiteral("日志")}};
    const auto title = index == 4
        ? (quickEditorActive() ? QStringLiteral("快速模式") : QStringLiteral("节点编辑器"))
        : titles.value(index, QStringLiteral("项目"));
    setWindowTitle(QStringLiteral("FFmpeg++ - %1").arg(localize(title)));
    trimRouteCache(index);
}

void MainWindow::updateEditorZoom(double scale) {
    if (zoomLabel_) zoomLabel_->setText(QStringLiteral("%1%").arg(qRound(scale * 100)));
}

void MainWindow::toggleNavigation() {
    navigationCollapsed_ = !compactNavigation_;
    expandNarrowNavigation_ = !navigationCollapsed_ && width() < 940;
    QSettings().setValue("ui/navigationCollapsed", navigationCollapsed_);
    updateNavigationWidth(true);
}

void MainWindow::updateNavigationWidth(bool animate) {
    if (!navigationPane_ || !navigation_ || !collapseNavigationAction_) return;
    // Automatic compact mode is transient. Resizing must not write preferences.
    if (width() >= 940) expandNarrowNavigation_ = false;
    compactNavigation_ = navigationCollapsed_ || (width() < 940 && !expandNarrowNavigation_);
    const bool shortWindow = height() < 680;
    const auto* contents = navigationPane_->contents();
    auto* layout = contents->layout();
    layout->setContentsMargins(12, shortWindow ? 6 : 18, 12, shortWindow ? 6 : 12);
    layout->setSpacing(shortWindow ? 6 : 14);
    auto* brand = contents->findChild<QWidget*>("navigation_brand");
    brand->setVisible(!shortWindow);
    if (auto* row = qobject_cast<QHBoxLayout*>(brand->layout())) {
        const auto margin = (kNavigationCollapsedWidth - layout->contentsMargins().left()
                             - layout->contentsMargins().right() - brand->findChild<QLabel*>("brand_mark")->width()) / 2;
        row->setContentsMargins(compactNavigation_ ? margin : 4, 0, 0, compactNavigation_ ? 0 : 12);
    }
    auto* brandName = brand->findChild<QLabel*>("brand_name");
    auto* footer = contents->findChild<QLabel*>("navigation_footer");
    brandName->setVisible(!compactNavigation_);
    if (auto* caption = qobject_cast<WindowBar*>(menuWidget()))
        caption->setBrandVisible(!navigationPane_->isHidden() && !compactNavigation_ && !shortWindow);
    contents->findChild<QLabel*>("navigation_section_label")->setVisible(!shortWindow && !compactNavigation_);
    contents->findChild<QFrame*>("navigation_divider")->setVisible(!shortWindow);
    footer->setVisible(!shortWindow && !compactNavigation_);
    auto* button = contents->findChild<QPushButton*>("navigation_collapse_button");
    const auto title = localize(compactNavigation_ ? QStringLiteral("展开导航") : QStringLiteral("收起导航"));
    collapseNavigationAction_->setText(title);
    button->setText(compactNavigation_ ? QString() : title);
    button->setAccessibleName(title);
    button->setToolTip(title);
    int required = kNavigationExpandedWidth;
    const int outer = layout->contentsMargins().left() + layout->contentsMargins().right();
    auto selectedFont = navigation_->font();
    selectedFont.setWeight(QFont::DemiBold);
    const QFontMetrics metrics(selectedFont);
    const int rowHeight = qMax(shortWindow ? 42 : 46, metrics.height() + 20);
    for (int row = 0; row < navigation_->count(); ++row) {
        auto* item = navigation_->item(row);
        const auto text = localize(item->data(Qt::UserRole + 1).toString());
        item->setText(compactNavigation_ ? QString() : text);
        item->setToolTip(text);
        item->setData(Qt::AccessibleTextRole, text);
        item->setTextAlignment(compactNavigation_ ? Qt::AlignCenter : Qt::AlignLeft | Qt::AlignVCenter);
        item->setSizeHint(QSize(compactNavigation_ ? 44 : 140, rowHeight));
        required = qMax(required, metrics.horizontalAdvance(text) + navigation_->iconSize().width() + 48 + outer);
    }
    required = qMax(required, button->sizeHint().width() + outer);
    if (!shortWindow) {
        required = qMax(required, brandName->sizeHint().width() + outer + 50);
        required = qMax(required, footer->sizeHint().width() + outer);
    }
    navigationPane_->setPanelWidth(compactNavigation_ ? kNavigationCollapsedWidth : required, animate);
}

void MainWindow::resizeEvent(QResizeEvent* event) {
    QMainWindow::resizeEvent(event);
    // The navigation presentation depends on two breakpoints. A resize inside
    // the same range needs no text measurement or list-model updates.
    const auto before = event->oldSize(), after = event->size();
    if (!before.isValid() || (before.width() < 940) != (after.width() < 940) ||
        (before.height() < 680) != (after.height() < 680)) updateNavigationWidth();
}

void MainWindow::enqueueEditorGraph(EditorWorkspace* workspace) {
    if (!workspace || !taskQueue_) return;
    if (workspace == editor_ && editingModes_->widget(1)->property("quickModeDraftDirty").toBool()) {
        const auto notice = localize(QStringLiteral("请先在快速模式中应用或放弃草稿，再加入队列。"));
        statusBar()->showMessage(notice, 10000);
        editorWindow_->statusBar()->showMessage(notice, 10000);
        return;
    }
    QString error;
    if (!workspace->mediaId().isEmpty() && !saveProjectMediaGraph(workspace, &error)) {
        statusBar()->showMessage(error, 10000);
        return;
    }
    const auto ids = taskQueue_->enqueueCurrentSource(workspace, &error);
    const auto notice = ids.isEmpty() ? error : (applicationLanguage().startsWith("en") ? QStringLiteral("Added %1 task(s), waiting for Start.")
        : QStringLiteral("已加入 %1 个任务，等待手动开始。")).arg(ids.size());
    statusBar()->showMessage(notice, 10000);
    editorWindow_->statusBar()->showMessage(notice, 10000);
    if (!ids.isEmpty()) navigateTo(1);
}

void MainWindow::openConfiguredEditor() {
    temporaryQuickMode_ = false;
    updateEditingMode();
    if (editorWindow_) editorWindow_->activateEditor(editor_);
    navigateTo(4);
}

void MainWindow::openQuickConfiguredEditor() {
    temporaryQuickMode_ = !quickModeEnabled();
    updateEditingMode();
    navigateTo(4);
}

void MainWindow::openSettingsWindow(const QString& section) {
    showSettingsFor(this, section);
}

void MainWindow::showSettingsFor(QWidget* origin, const QString& section) {
    settingsOrigin_ = origin;
    if (!settingsWindow_) {
        auto* window = new QMainWindow(this, Qt::Window);
        window->setObjectName(QStringLiteral("settings_window"));
        window->setWindowTitle(QStringLiteral("FFmpeg++ - %1").arg(localize(QStringLiteral("设置"))));
        window->setWindowIcon(theme::appIcon());
        window->resize(880, 680);
        window->setMinimumSize(640, 480);
        window->setCentralWidget(createSettingsPage(editor_, window, taskQueue_));
        auto* caption = new WindowBar(window, WindowBar::Mode::Settings);
        if (auto* search = window->findChild<QLineEdit*>("settings_search")) {
            caption->setCenterWidget(search);
            caption->setCenterVisible(true);
        }
        new ShellShortcutRouter(window, [] { return settingsShortcutScope; }, [window](const QString& id) {
            if (auto* field = window->findChild<QLineEdit*>(id)) {
                field->setFocus(Qt::ShortcutFocusReason);
                field->selectAll();
                return true;
            }
            if (auto* button = window->findChild<QPushButton*>(id)) { button->click(); return true; }
            return false;
        });
        auto* escape = new QShortcut(QKeySequence(Qt::Key_Escape), window);
        connect(escape, &QShortcut::activated, caption, &WindowBar::backRequested);
        connect(caption, &WindowBar::backRequested, this, [this] {
            settingsWindow_->hide(); // Keep unsaved changes when returning to a document.
            auto* target = settingsOrigin_->isVisible() ? settingsOrigin_ : this;
            target->setWindowState(target->windowState() & ~Qt::WindowMinimized);
            target->raise();
            target->activateWindow();
        });
        translateWidgetTree(window);
        settingsWindow_ = window;
    }
    if (!section.isEmpty()) {
        if (auto* search = settingsWindow_->findChild<QLineEdit*>("settings_search")) search->clear();
        if (auto* sections = settingsWindow_->findChild<QComboBox*>("settings_section")) {
            sections->setCurrentIndex(sections->findData(section));
            if (auto* categories = settingsWindow_->findChild<QListWidget*>("settings_categories"))
                categories->setFocus(Qt::OtherFocusReason);
        }
    }
    settingsWindow_->setWindowState(settingsWindow_->windowState() & ~Qt::WindowMinimized);
    settingsWindow_->show();
    settingsWindow_->raise();
    settingsWindow_->activateWindow();
}

bool MainWindow::quickEditorActive() const {
    return temporaryQuickMode_ || quickModeEnabled();
}

void MainWindow::ensureQuickModePage() {
    auto* placeholder = editingModes_->widget(1);
    if (placeholder->objectName() != "quick_mode_placeholder") return;
    auto* page = createQuickModePage(editor_, editingModes_, [this] {
        QString error;
        if (!temporaryQuickMode_ && !setQuickModeEnabled(false, &error)) { statusBar()->showMessage(error, 10000); return; }
        openConfiguredEditor();
    }, taskQueue_);
    editingModes_->removeWidget(placeholder);
    delete placeholder;
    editingModes_->insertWidget(1, page);
    translateWidgetTree(page);
}

void MainWindow::updateEditingMode() {
    const bool quick = quickEditorActive();
    if (quick) ensureQuickModePage();
    // Quick mode owns application and admission of its draft. The graph
    // action cannot queue the previous graph while that draft is on screen.
    findChild<QAction*>("action_enqueue_graph")->setEnabled(!quick);
    findChild<QPushButton*>("editor_enqueue_graph")->setVisible(!quick);
    if (editingModes_->currentIndex() != (quick ? 1 : 0)) {
        editingModes_->setCurrentIndex(quick ? 1 : 0);
        theme::reveal(editingModes_);
    }
    updateEditorHeader();
    if (auto* title = findChild<QLabel*>(QStringLiteral("editor_title")))
        title->setText(localize(quick ? QStringLiteral("快速模式") : QStringLiteral("节点编辑器")));
    updateEditorLayout();
    if (router_ && router_->currentIndex() == 4)
        setWindowTitle(QStringLiteral("FFmpeg++ - %1").arg(localize(quick ? QStringLiteral("快速模式") : QStringLiteral("节点编辑器"))));
}

void MainWindow::showReadyStatus() {
    statusBar()->showMessage(localize(QStringLiteral("就绪")));
    showingReady_ = true;
}

void MainWindow::toggleLogPanel() {
    if (logDock_ && !logDock_->isHidden()) {
        logDock_->hide();
        return;
    }
    if (!logDock_) {
        logDock_ = new QDockWidget(this);
        logDock_->setObjectName(QStringLiteral("log_dock"));
        setLocalizedText(logDock_, QStringLiteral("日志"), {}, "windowTitle");
        logDock_->setAllowedAreas(Qt::LeftDockWidgetArea);
        logDock_->setFeatures(QDockWidget::DockWidgetClosable);
        auto* scroll = new QScrollArea(logDock_);
        scroll->setWidgetResizable(true);
        scroll->setFrameShape(QFrame::NoFrame);
        scroll->setMinimumWidth(280);
        scroll->setWidget(createLogPage(editor_, scroll, [this] {
            openSettingsWindow(QStringLiteral("maintenance"));
        }));
        logDock_->setWidget(scroll);
        addDockWidget(Qt::LeftDockWidgetArea, logDock_);
        auto* button = findChild<QToolButton*>(QStringLiteral("status_logs"));
        connect(logDock_, &QDockWidget::visibilityChanged, button, &QToolButton::setChecked);
        translateWidgetTree(logDock_);
        resizeDocks({logDock_}, {qMin(520, width() / 2)}, Qt::Horizontal);
    }
    logDock_->show();
    logDock_->raise();
    if (auto* search = logDock_->findChild<QLineEdit*>(QStringLiteral("log_search")))
        search->setFocus(Qt::OtherFocusReason);
}

void MainWindow::changeEvent(QEvent* event) {
    QMainWindow::changeEvent(event);
    if (event->type() == QEvent::LanguageChange && showingReady_) showReadyStatus();
    if (event->type() == QEvent::FontChange || event->type() == QEvent::ApplicationFontChange || event->type() == QEvent::LanguageChange) {
        updateNavigationWidth();
        updateEditorLayout();
    }
}

void MainWindow::updateEditorLayout() {
    if (!router_ || !editingModes_ || !router_->widget(4)) return;
    auto* page = router_->widget(4);
    const auto width = router_->width();
    const bool narrow = width < 600;
    auto* bind = page->findChild<QPushButton*>("editor_bind_source");
    bind->setText(narrow ? QString() : localize(QStringLiteral("绑定源文件")));
    page->findChild<QPushButton*>("editor_projects")->setVisible(!narrow);
    auto* summary = page->findChild<QLabel*>("editor_graph_summary");
    const auto* mode = page->findChild<QPushButton*>("editor_toggle_mode");
    const auto* enqueue = page->findChild<QPushButton*>("editor_enqueue_graph");
    const auto needed = bind->sizeHint().width() + mode->sizeHint().width() + enqueue->sizeHint().width()
                      + summary->sizeHint().width() + 100;
    summary->setVisible(!narrow && width >= needed);
    page->findChild<QLabel*>("editor_hint")->setVisible(router_->height() >= 440 && !quickEditorActive());
}

void MainWindow::updateEditorHeader() {
    auto* workspace = quickEditorActive() ? editor_ : editor();
    if (!workspace) return;
    findChild<QAction*>(QStringLiteral("action_bind_source"))->setEnabled(!workspace->busy());
    if (auto* document = findChild<QLabel*>(QStringLiteral("editor_document"))) {
        const auto path = workspace->documentPath();
        const auto name = path.isEmpty() ? localize(QStringLiteral("未命名图文档")) : QFileInfo(path).fileName();
        const auto busy = workspace->busy() ? QStringLiteral(" — ") + localize(QStringLiteral("正在处理文件…")) : QString();
        const auto dirty = !workspace->busy() && workspace->dirty();
        const auto text = name + busy + (dirty ? QStringLiteral("  • ") + localize(QStringLiteral("未保存")) : QString());
        documentLabel_->setText(name + busy + (dirty ? QStringLiteral(" — ") + localize(QStringLiteral("未保存更改 *")) : QString()));
        documentLabel_->setToolTip(path);
        document->setText(text);
        document->setToolTip(path.isEmpty() ? text : path);
        document->setAccessibleName(text);
    }
    if (auto* summary = findChild<QLabel*>(QStringLiteral("editor_graph_summary"))) {
        const auto& graph = workspace->commands()->graph();
        setLocalizedText(summary, QStringLiteral("%1 个节点  /  %2 条连线"),
                         {QString::number(graph.nodes.size()), QString::number(graph.connections.size())});
    }
}

void MainWindow::setPluginsEnabled(bool enabled) {
    const bool changed = pluginsEnabled_ != enabled;
    if (changed) recordApplicationLog(enabled ? QStringLiteral("Plugin system enabled") : QStringLiteral("Plugin system disabled"), QStringLiteral("plugins"));
    pluginsEnabled_ = enabled;
    if (auto* action = findChild<QAction*>("shell_marketplace")) action->setVisible(enabled);
    if (auto* action = findChild<QAction*>("shell_plugins")) action->setVisible(enabled);
    if (home_) if (auto* button = home_->findChild<QPushButton*>("home_plugins")) button->setVisible(enabled);
    editorWindow_->setPluginMenuAvailable(enabled);
    QSettings().setValue("plugins/enabled", enabled);
    reloadPluginLanguages();
    if ((changed || !enabled) && editorWindow_) editorWindow_->refreshPlugins(QSettings().value("plugins/root").toString(), enabled);
    const int existingRow = [&] {
        for (int row = 0; row < navigation_->count(); ++row)
            if (navigation_->item(row)->data(Qt::UserRole).toInt() == 5) return row;
        return -1;
    }();
    if (enabled && existingRow < 0) {
        auto* item = new QListWidgetItem(theme::icon(theme::Icon::Plugin), {}, navigation_);
        item->setData(Qt::UserRole, 5);
        item->setData(Qt::UserRole + 1, QStringLiteral("插件"));
    } else if (!enabled && existingRow >= 0) {
        if (router_->currentIndex() == 5)
            navigateTo(editorWindow_->isVisible() && !(settingsWindow_ && settingsWindow_->isVisible()) ? 4 : kHome);
        delete navigation_->takeItem(existingRow);
        routeCache_.removeAll(5);
        auto* route = router_->widget(5);
        if (route && route->layout()) {
            while (auto* child = route->layout()->takeAt(0)) {
                if (auto* page = child->widget()) {
                    if (extensionSearch_) extensionSearch_->setParent(page);
                    page->hide(); page->setParent(nullptr); page->deleteLater();
                }
                delete child;
            }
        }
    }
    updateNavigationWidth();
}
bool MainWindow::eventFilter(QObject* watched, QEvent* event) {
    if (idleCleanup_ && watched == settingsWindow_ && event->type() == QEvent::Hide)
        idleCleanup_->start();
    if (watched == this && event->type() == QEvent::DevicePixelRatioChange) {
        if (auto* mark = navigationPane_->findChild<QLabel*>("brand_mark"))
            mark->setPixmap(theme::appIcon().pixmap(QSize(30, 30), devicePixelRatioF()));
        if (auto* mark = home_->findChild<QLabel*>("home_mark"))
            mark->setPixmap(theme::appIcon().pixmap(mark->size(), devicePixelRatioF()));
    }
    if (watched == this && event->type() == QEvent::Show && !testAttribute(Qt::WA_Mapped)) {
        // The workspace fits its initial graph in its own show event.
        followCanvasFit_ = true;
    }
    if (event->type() == QEvent::Resize && watched == router_ && router_->currentIndex() == 4) updateEditorLayout();
    if (event->type() == QEvent::Resize && followCanvasFit_ && watched == editor_->canvas()) {
        editor_->canvas()->fitToContent();
        followCanvasFit_ = true;
    }
    if (watched == qApp && event->type() == QEvent::DynamicPropertyChange) {
        const auto name = static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName();
        if (name == "ffmpegppRecentDocumentsRevision" && home_) home_->refreshRecent();
        if (name == "ffmpegpp.uiTheme") {
            if (auto* mark = navigationPane_->findChild<QLabel*>("brand_mark"))
                mark->setPixmap(theme::appIcon().pixmap(QSize(30, 30), devicePixelRatioF()));
        }
        if (name == "ffmpegpp.generalSettingsRevision") {
            translateWidgetTree(this);
            updateEditorHeader();
            updateEditorLayout();
            updateNavigationWidth();
            trimRouteCache(router_->currentIndex());
            const auto locale = effectivePluginLanguage();
            if (pluginLocale_ != locale) {
                pluginLocale_ = locale;
                if (pluginsEnabled_ && editorWindow_) editorWindow_->refreshPlugins(QSettings().value("plugins/root").toString(), true);
            }
        }
        if (name == "ffmpegppPluginCatalogRevision" && editorWindow_)
            editorWindow_->refreshPlugins(QSettings().value("plugins/root").toString(), pluginsEnabled_);
        if (name == editingModeRevisionProperty) {
            temporaryQuickMode_ = false;
            updateEditingMode();
        }
        if (name == "ffmpegppEditorPreferencesRevision") {
            if (editorWindow_) editorWindow_->applyPreferencesToDocuments();
            const auto pan = QSettings().value("editor/panButton", "right").toString();
            if (auto* hint = findChild<QLabel*>(QStringLiteral("editor_hint")))
                hint->setText(localize(pan == "left" ? QStringLiteral("双击节点库添加节点 · 拖动端口连接 · 左键平移 · 滚轮缩放") : QStringLiteral("双击节点库添加节点 · 拖动端口连接 · 右键平移 · 滚轮缩放")));
        }
    }
    return QMainWindow::eventFilter(watched, event);
}

void MainWindow::closeEvent(QCloseEvent* event) {
    // Quick confirmation leaves the draft intact if the graph prompt later cancels.
    if (confirmQuickDraftExit(*editor_) && editorWindow_ && editorWindow_->confirmCloseAllDocuments()) event->accept();
    else event->ignore();
}

}
