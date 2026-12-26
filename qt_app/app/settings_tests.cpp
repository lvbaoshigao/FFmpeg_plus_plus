#include "ai_chat.h"
#include "ai_provider_store.h"
#include "ai_settings.h"
#include "credential_store.h"
#include "editor_preferences.h"
#include "canvas_view.h"
#include "editor_workspace.h"
#include "editor_window.h"
#include "extension_settings.h"
#include "general_settings.h"
#include "main_window.h"
#include "maintenance_settings.h"
#include "mcp_settings.h"
#include "settings_search.h"
#include "task_queue.h"
#include "theme.h"
#include "update_settings.h"
#include "workbench_pages.h"

#include <QCheckBox>
#include <QComboBox>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QMessageBox>
#include <QTcpServer>
#include <QTcpSocket>
#include <QScrollArea>
#include <QScrollBar>
#include <QTimer>
#include <QUuid>
#include <QSettings>
#include <QStackedWidget>
#include <QApplication>
#include <QColor>
#include <QPalette>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QStatusBar>
#include <QTableWidget>
#include <QTabWidget>
#include <QToolButton>
#include <QTemporaryDir>
#include <QThreadPool>
#include <QtTest>
#include <algorithm>
#include <cmath>
#include <cstring>

using namespace ffmpegpp::app;

namespace {
// Installed before any widget is constructed. No test accesses the OS keyring.
class MemoryCredentials final : public CredentialBackend {
public:
    bool read(const QString&, const QString& account, QString* value, QString*) override {
        *value = entries.value(account);
        return true;
    }
    bool write(const QString&, const QString& account, const QString& value, QString* error) override {
        if (denyWrites) { *error = value; return false; } // Even backend errors must be discarded.
        entries.insert(account, value);
        return true;
    }
    bool remove(const QString&, const QString& account, QString*) override { entries.remove(account); return true; }
    QHash<QString, QString> entries;
    bool denyWrites = false;
};

void capture(QWidget& window, const QString& name) {
    const QString base = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
    if (base.isEmpty()) return;
    const auto directory = QDir(base).filePath("settings");
    QVERIFY(QDir().mkpath(directory));
    QVERIFY(window.grab().save(QDir(directory).filePath(name + ".png")));
}

void fits(QPushButton* button) {
    QVERIFY(button && button->isVisible());
    QVERIFY2(button->width() >= button->minimumSizeHint().width(), qPrintable(button->objectName()));
    QVERIFY(button->parentWidget()->rect().contains(button->geometry()));
    for (auto* sibling : button->parentWidget()->findChildren<QPushButton*>(QString(), Qt::FindDirectChildrenOnly))
        if (sibling != button && sibling->isVisible()) QVERIFY(!sibling->geometry().intersects(button->geometry()));
}
}

class SettingsTests final : public QObject {
    Q_OBJECT
    QTemporaryDir config_;
    std::shared_ptr<MemoryCredentials> credentials_;
private slots:
    void initTestCase() {
        QVERIFY(config_.isValid());
        QCoreApplication::setOrganizationName("ffmpegpp-settings-tests");
        QStandardPaths::setTestModeEnabled(true);
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, config_.path());
        QSettings::setPath(QSettings::IniFormat, QSettings::SystemScope, config_.filePath("system"));
        ffmpegpp::theme::applyDark(*qApp);
    }
    void init() {
        credentials_ = std::make_shared<MemoryCredentials>();
        setCredentialBackendForTesting(credentials_);
        QSettings settings;
        settings.clear(); settings.sync();
        QCOMPARE(settings.status(), QSettings::NoError);
        initializeGeneralSettings(nullptr);
    }
    void cleanup() {
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        QVERIFY(QThreadPool::globalInstance()->waitForDone(5000));
    }
    void windowsCredentialManagerRoundTrip() {
#ifdef Q_OS_WIN
        const auto service = QStringLiteral("ffmpegpp.settings.test");
        const auto account = QUuid::createUuid().toString(QUuid::WithoutBraces);
        struct RestoreBackend {
            std::shared_ptr<CredentialBackend> previous;
            ~RestoreBackend() { setCredentialBackendForTesting(std::move(previous)); }
        };
        struct RemoveCredential {
            QString service;
            QString account;
            ~RemoveCredential() {
                QString ignored;
                (void)removeCredential(service, account, &ignored);
            }
        };
        RestoreBackend restore{setCredentialBackendForTesting({})};
        RemoveCredential cleanup{service, account};

        QString value;
        QString error;
        QVERIFY2(readCredential(service, account, &value, &error), qPrintable(error));
        QVERIFY(value.isEmpty());
        QVERIFY2(writeCredential(service, account, QStringLiteral("test-secret"), &error), qPrintable(error));
        QVERIFY2(readCredential(service, account, &value, &error), qPrintable(error));
        QCOMPARE(value, QStringLiteral("test-secret"));
        QVERIFY2(removeCredential(service, account, &error), qPrintable(error));
        QVERIFY2(readCredential(service, account, &value, &error), qPrintable(error));
        QVERIFY(value.isEmpty());
#endif
    }
    void extensionSourceLoadsCatalog() {
        using namespace ffmpegpp::app::extensions;
        struct FixtureReply final : QNetworkReply {
            FixtureReply(QNetworkAccessManager::Operation operation, const QNetworkRequest& request, QByteArray body, int status, QObject* parent)
                : QNetworkReply(parent), payload(std::move(body)), responseStatus(status) {
                setRequest(request);
                setUrl(request.url());
                setOperation(operation);
                open(QIODevice::ReadOnly);
            }
            void respond() {
                QTimer::singleShot(0, this, [this] {
                    setAttribute(QNetworkRequest::HttpStatusCodeAttribute, responseStatus);
                    setHeader(QNetworkRequest::ContentLengthHeader, payload.size());
                    setFinished(true);
                    emit readyRead();
                    emit finished();
                });
            }
            void abort() override {
                if (isFinished()) return;
                setError(QNetworkReply::OperationCanceledError, QStringLiteral("canceled"));
                setFinished(true);
                emit finished();
            }
            qint64 bytesAvailable() const override {
                return payload.size() + QNetworkReply::bytesAvailable();
            }
            qint64 readData(char* buffer, qint64 maxSize) override {
                if (payload.isEmpty()) return -1;
                const auto count = qMin<qint64>(maxSize, payload.size());
                std::memcpy(buffer, payload.constData(), static_cast<size_t>(count));
                payload.remove(0, count);
                return count;
            }
            QByteArray payload;
            int responseStatus;
        };
        struct FixtureNetwork final : QNetworkAccessManager {
            QNetworkReply* createRequest(Operation operation, const QNetworkRequest& request, QIODevice*) override {
                urls << request.url().toString();
                const bool available = next < responses.size();
                auto* reply = new FixtureReply(operation, request,
                    available ? responses.at(next++) : QByteArray("{}"), available ? 200 : 500, this);
                reply->respond();
                return reply;
            }
            QList<QByteArray> responses;
            QStringList urls;
            qsizetype next = 0;
        } network;

        const QJsonObject module{
            {QStringLiteral("schema_version"), 1}, {QStringLiteral("id"), QStringLiteral("org.example.fixture")},
            {QStringLiteral("name"), QStringLiteral("Fixture")}, {QStringLiteral("summary"), QStringLiteral("A fixture plugin")},
            {QStringLiteral("author"), QJsonObject{{QStringLiteral("name"), QStringLiteral("Fixture author")}}},
            {QStringLiteral("version"), QStringLiteral("1.0.0")}, {QStringLiteral("license"), QStringLiteral("MIT")},
            {QStringLiteral("api_version"), 1}, {QStringLiteral("app_version"), QStringLiteral("*")},
            {QStringLiteral("tags"), QJsonArray{}},
            {QStringLiteral("source"), QJsonObject{
                {QStringLiteral("repo"), QStringLiteral("https://github.com/example/plugin.git")},
                {QStringLiteral("commit"), QString(40, QLatin1Char('a'))},
                {QStringLiteral("path"), QStringLiteral(".")}}}
        };
        const QJsonObject descriptor{
            {QStringLiteral("schema_version"), 1}, {QStringLiteral("id"), QStringLiteral("org.example.fixture")},
            {QStringLiteral("name"), QStringLiteral("Fixture source")}, {QStringLiteral("description"), QStringLiteral("Test source")},
            {QStringLiteral("homepage"), QStringLiteral("https://fixture.invalid")},
            {QStringLiteral("modules"), QStringLiteral("modules.json")}
        };
        const QJsonObject index{
            {QStringLiteral("schema_version"), 1}, {QStringLiteral("repository"), QStringLiteral("org.example.fixture")},
            {QStringLiteral("modules"), QJsonArray{module}}
        };
        network.responses = {
            QJsonDocument(descriptor).toJson(QJsonDocument::Compact),
            QJsonDocument(index).toJson(QJsonDocument::Compact)
        };

        ExtensionService service(config_.path(), nullptr, &network);
        QSignalSpy catalog(&service, &ExtensionService::catalogReady);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        service.loadSource(RepositorySource::parse(QStringLiteral("https://fixture.invalid/repo.json")));
        QTRY_COMPARE(finished.count(), 1);
        QVERIFY2(finished.at(0).at(0).toBool(), qPrintable(finished.at(0).at(1).toString()));
        QCOMPARE(catalog.count(), 1);
        QCOMPARE(catalog.at(0).at(1).toJsonArray().size(), 1);
        QCOMPARE(network.urls.size(), 2);
        QVERIFY(network.urls.at(0).endsWith(QStringLiteral("/repo.json")));
        QVERIFY(network.urls.at(1).endsWith(QStringLiteral("/modules.json")));
    }
    void readyStatusAndOutputMessages() {
        QVERIFY(applyApplicationLanguage("en"));
        MainWindow window;
        window.resize(760, 500);
        window.show();
        auto* bar = window.statusBar();
        auto* summary = bar->findChild<QLabel*>("status_result_summary");
        auto* queue = window.findChild<TaskQueue*>();
        QVERIFY(summary && queue);
        const auto verifyStatus = [&](const QString& expected) {
            QCoreApplication::processEvents();
            QCOMPARE(bar->currentMessage(), expected);
            QVERIFY(summary->isVisible());
            QCOMPARE(summary->text(), expected);
            QCOMPARE(summary->accessibleDescription(), expected);
            QCOMPARE(bar->toolTip(), expected);
        };
        verifyStatus(QStringLiteral("Ready"));
        for (int round = 0; round < 2; ++round) {
            QVERIFY(applyApplicationLanguage("zh"));
            verifyStatus(QStringLiteral("就绪"));
            QVERIFY(applyApplicationLanguage("en"));
            verifyStatus(QStringLiteral("Ready"));
        }

        // The queue can emit the exact same text as the initial status.
        emit queue->message(QStringLiteral("Ready"));
        QSignalSpy changes(bar, &QStatusBar::messageChanged);
        QVERIFY(applyApplicationLanguage("zh"));
        verifyStatus(QStringLiteral("Ready"));
        QCOMPARE(changes.count(), 0);
        const auto path = QStringLiteral("保存 %1 /tmp/项目/Logs.wav");
        emit window.editor()->message(path);
        changes.clear();
        QVERIFY(applyApplicationLanguage("en"));
        verifyStatus(path);
        QCOMPARE(changes.count(), 0);
        bar->showMessage(QStringLiteral("就绪"), 250);
        QVERIFY(applyApplicationLanguage("zh"));
        QTRY_VERIFY_WITH_TIMEOUT(bar->currentMessage().isEmpty(), 2000);
        QVERIFY(applyApplicationLanguage("en"));
        QCoreApplication::processEvents();
        QVERIFY(bar->currentMessage().isEmpty());
        QVERIFY(summary->isHidden());
    }
    void languageRoundTripsAndLazyPages() {
        MainWindow window;
        window.resize(760, 500);
        window.show();
        auto* fileMenu = window.editorWindow()->findChild<QMenu*>("menu_file");
        auto* shellFile = window.menuBar()->findChild<QMenu*>("shell_menu_file");
        auto* gear = window.menuBar()->findChild<QWidget*>("window_settings");
        auto* navigation = window.findChild<QListWidget*>("main_navigation");
        QVERIFY(fileMenu && navigation && shellFile && gear);
        QVERIFY(window.menuBar()->actions().contains(shellFile->menuAction()));
        QVERIFY(!window.menuBar()->actions().contains(fileMenu->menuAction()));
        const auto raw = QStringLiteral("保存 %1 /tmp/项目/Logs.wav");
        auto* service = maintenanceLogService(window.editor());
        QVERIFY(service);
        service->clear();
        emit window.editor()->message(raw);
        const auto original = service->entries();
        const auto graph = window.editor()->commands()->graph().toJson();
        for (int round = 0; round < 2; ++round) {
            QVERIFY(applyApplicationLanguage("en"));
            for (auto it = shellTranslations().cbegin(); it != shellTranslations().cend(); ++it) {
                QCOMPARE(localize(it.key()), it.value());
                QVERIFY(!it.value().trimmed().isEmpty());
                QVERIFY(!it.value().contains(QRegularExpression(QStringLiteral("[一-鿿]"))));
                const auto placeholders = [](const QString& text) {
                    static const QRegularExpression pattern("%L?[1-9][0-9]?");
                    QStringList result;
                    auto matches = pattern.globalMatch(text);
                    while (matches.hasNext()) result.append(matches.next().captured());
                    result.sort(); return result;
                };
                QCOMPARE(placeholders(it.key()), placeholders(it.value()));
            }
            window.navigateTo(2);
            QCoreApplication::processEvents();
            QCOMPARE(window.size(), QSize(760, 500));
            QCOMPARE(fileMenu->title(), QStringLiteral("&File"));
            QCOMPARE(shellFile->title(), QStringLiteral("&File"));
            QCOMPARE(gear->accessibleName(), QStringLiteral("Settings"));
            QCOMPARE(navigation->currentItem()->toolTip(), QStringLiteral("Configurations"));
            auto* page = window.findChild<QScrollArea*>("configuration_page");
            QVERIFY(page);
            QCOMPARE(page->horizontalScrollBar()->maximum(), 0);
            QCOMPARE(page->findChild<QLabel*>("page_description")->text(), QStringLiteral("Open a saved graph, resume recent work or import FPPX."));
            auto* open = page->findChild<QPushButton*>("configuration_open");
            auto* import = page->findChild<QPushButton*>("configuration_import");
            fits(open); fits(import); fits(page->findChild<QPushButton*>("configuration_restore_draft"));
            QCOMPARE(open->text(), QStringLiteral("Open configuration…"));
            QCOMPARE(import->text(), QStringLiteral("Import FPPX file…"));
            auto* draft = page->findChild<QLineEdit*>("configuration_template_name");
            draft->setText(raw);
            QSignalSpy draftChanged(draft, &QLineEdit::textChanged);
            capture(window, "en-route2-760x500");
            window.navigateTo(6);
            QCoreApplication::processEvents();
            auto* log = window.findChild<QWidget*>("log_page");
            QVERIFY(log);
            QCOMPARE(log->findChild<QLabel*>("page_heading")->text(), QStringLiteral("Application logs"));
            auto* filter = log->findChild<QLineEdit*>("log_search");
            QCOMPARE(filter->placeholderText(), QStringLiteral("Filter logs by keyword…"));
            auto* clear = log->findChild<QPushButton*>("log_clear_current");
            fits(clear); fits(log->findChild<QPushButton*>("log_open_settings"));
            QCOMPARE(clear->text(), QStringLiteral("Clear session logs…"));
            QCOMPARE(log->findChild<QLabel*>("log_summary")->text(), QStringLiteral("Showing 1 of 1 retained entries (limit 1000)"));
            QCOMPARE(log->findChild<QPlainTextEdit*>("log_entries")->toPlainText(), original.join('\n'));
            capture(window, "en-route6-760x500");
            filter->setText("missing");
            QVERIFY(log->findChild<QLabel*>("log_empty_state")->text().startsWith("No matching logs"));
            QSignalSpy filterChanged(filter, &QLineEdit::textChanged);
            QVERIFY(applyApplicationLanguage("zh"));
            QCoreApplication::processEvents();
            QCOMPARE(fileMenu->title(), QStringLiteral("文件(&F)"));
            QCOMPARE(shellFile->title(), QStringLiteral("文件(&F)"));
            QCOMPARE(gear->accessibleName(), QStringLiteral("设置"));
            QCOMPARE(clear->text(), QStringLiteral("清空当前记录…"));
            QCOMPARE(log->findChild<QLabel*>("log_summary")->text(), QStringLiteral("显示 0 条 / 保留 1 条（最多 1000 条）"));
            QCOMPARE(open->text(), QStringLiteral("打开配置…"));
            QCOMPARE(draft->text(), raw);
            QCOMPARE(draftChanged.count(), 0);
            QCOMPARE(filterChanged.count(), 0);
            QCOMPARE(service->entries(), original);
            QVERIFY(window.editor()->commands()->graph().toJson() == graph);
            capture(window, "zh-route6-760x500");
            // Eviction forces new widgets to be constructed with English active.
            window.navigateTo(0); window.navigateTo(1);
            QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
            QVERIFY(!window.findChild<QWidget*>("log_page"));
            QVERIFY(!window.findChild<QWidget*>("configuration_page"));
        }
    }
    void editorDocumentTitlesFollowLanguage() {
        MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* editor = window.editorWindow();
        auto* tabs = editor->tabs();
        auto* second = editor->createDocumentTab();
        QVERIFY(second->createNode(QStringLiteral("audioVolume"), {}, QPointF(320, 260)));
        const auto graph = second->commands()->graph().toJson();
        for (int round = 0; round < 2; ++round) {
            for (const auto& language : {QStringLiteral("en"), QStringLiteral("zh")}) {
                QVERIFY(applyApplicationLanguage(language));
                QCoreApplication::processEvents();
                const auto untitled = localize(QStringLiteral("未命名图文档"));
                QCOMPARE(tabs->tabText(0), untitled + " 1");
                QCOMPARE(tabs->tabText(1), untitled + " 2 *");
                QCOMPARE(tabs->tabToolTip(1), tabs->tabText(1));
                QCOMPARE(second->accessibleName(), tabs->tabText(1));
                QCOMPARE(editor->windowTitle(), localize(QStringLiteral("节点编辑器")) + " — " + tabs->tabText(1));
                QCOMPARE(editor->activeEditor(), second);
                QVERIFY(second->dirty() && second->commands()->graph().toJson() == graph);
            }
        }
    }
    void settingsSearchIconsAreCentered() {
        MainWindow window;
        window.show();
        window.navigateTo(3);
        auto* search = window.findChild<QLineEdit*>("settings_search");
        QVERIFY(search);
        search->setText(QStringLiteral("editor"));
        QCoreApplication::processEvents();
        const auto buttons = search->findChildren<QToolButton*>();
        QVERIFY(!buttons.isEmpty());
        for (auto* button : buttons) {
            QVERIFY2(qAbs(button->geometry().center().y() - search->rect().center().y()) <= 1,
                     qPrintable(QStringLiteral("button top %1, height %2, field height %3")
                                .arg(button->y()).arg(button->height()).arg(search->height())));
        }
    }
    void settingsSidebarReplacesSectionSelector() {
        MainWindow window;
        window.show();
        window.navigateTo(3);
        auto* section = window.findChild<QComboBox*>("settings_section");
        auto* categories = window.findChild<QListWidget*>("settings_categories");
        QVERIFY(section && categories);
        QVERIFY(section->isHidden() && categories->isVisible());
        categories->setCurrentRow(section->findData("general"));
        QCOMPARE(section->currentData().toString(), QStringLiteral("general"));
    }
    void settingsSearchSurvivesResponsiveSidebar() {
        MainWindow window;
        window.resize(760, 500);
        window.show();
        window.navigateTo(3);
        auto* sidebar = window.findChild<QWidget*>("settings_sidebar");
        auto* search = window.findChild<QLineEdit*>("settings_search");
        auto* toggle = window.findChild<QPushButton*>("settings_sidebar_collapse");
        QVERIFY(sidebar && search && toggle);
        QTRY_VERIFY(sidebar->property("collapsed").toBool());
        QVERIFY(search->isVisible() && !sidebar->isAncestorOf(search));
        search->setText("editor");
        window.resize(1280, 720);
        QTRY_VERIFY(sidebar->isAncestorOf(search) && search->isVisible());
        toggle->click();
        QVERIFY(search->isVisible() && !sidebar->isAncestorOf(search));
        QCOMPARE(search->text(), QStringLiteral("editor"));
        toggle->click();
        QVERIFY(sidebar->isAncestorOf(search));
    }
    void independentAppearanceModes() {
        using namespace ffmpegpp::theme;
        MainWindow window;
        window.resize(1024, 700);
        window.show();
        window.navigateTo(4);
        QVERIFY(QTest::qWaitForWindowExposed(window.editorWindow()));
        // Exercise an explicit user viewport after the first fit on show.
        window.editor()->canvas()->setViewport({{83, -61}, 1.35});
        window.navigateTo(3);
        auto* page = window.findChild<QScrollArea*>("settings_page");
        auto* section = window.findChild<QComboBox*>("settings_section");
        auto* ui = window.findChild<QComboBox*>("settings_interface_theme");
        auto* bg = window.findChild<QComboBox*>("settings_canvas_background");
        auto* canvas = window.editor()->canvas();
        QVERIFY(page && section && ui && bg && canvas);
        QCOMPARE(ui->count(), 3);
        QCOMPARE(bg->count(), 3);
        const auto graph = window.editor()->commands()->graph().toJson();
        const auto viewport = canvas->viewport();
        const auto originalDirty = window.editor()->dirty();
        const auto paletteBefore = qApp->palette().color(QPalette::Window);
        QSet<QRgb> windows;
        for (auto mode : {Mode::gray, Mode::black, Mode::light}) {
            section->setCurrentIndex(section->findData("general"));
            QVERIFY(ui->isVisible() && !bg->isVisible());
            const auto canvasBefore = canvas->backgroundMode();
            ui->setCurrentIndex(ui->findData(modeId(mode)));
            QCOMPARE(savedMode(), mode);
            QCOMPARE(canvas->backgroundMode(), canvasBefore);
            const auto windowColor = qApp->palette().color(QPalette::Window);
            windows.insert(windowColor.rgb());
            section->setCurrentIndex(section->findData("editor"));
            QVERIFY(bg->isVisible() && !ui->isVisible());
            for (auto background : {Mode::light, Mode::gray, Mode::black}) {
                bg->setCurrentIndex(bg->findData(modeId(background)));
                QCOMPARE(canvas->backgroundMode(), background);
                QCOMPARE(readEditorPreferences().canvasBackground, background);
                QCOMPARE(qApp->palette().color(QPalette::Window), windowColor);
                QCOMPARE(savedMode(), mode);
                QVERIFY(window.editor()->commands()->graph().toJson() == graph);
                QCOMPARE(window.editor()->dirty(), originalDirty);
                QCOMPARE(canvas->viewport().offset, viewport.offset);
                QCOMPARE(canvas->zoom(), viewport.scale);
            }
            QCoreApplication::processEvents();
            page->ensureWidgetVisible(bg);
            capture(window, QStringLiteral("canvas-settings-") + modeId(mode));
        }
        QCOMPARE(windows.size(), 3);
        QSignalSpy edits(bg, &QComboBox::currentIndexChanged);
        for (int i = 0; i < 2; ++i) {
            QVERIFY(applyApplicationLanguage("en"));
            QCOMPARE(bg->currentText(), QStringLiteral("Black"));
            QCOMPARE(ui->currentText(), QStringLiteral("Light"));
            QVERIFY(applyApplicationLanguage("zh"));
            QCOMPARE(bg->currentText(), QStringLiteral("黑色"));
        }
        QCOMPARE(edits.count(), 0);
        EditorWorkspace reopened;
        QCOMPARE(reopened.canvas()->backgroundMode(), Mode::black);
        QCOMPARE(savedMode(), Mode::light);
        QSettings().setValue("ui/theme", "invalid");
        QSettings().setValue("editor/canvasBackground", "invalid");
        QCOMPARE(savedMode(), Mode::gray);
        QCOMPARE(readEditorPreferences().canvasBackground, Mode::gray);
        apply(*qApp, savedMode());
        QCOMPARE(qApp->palette().color(QPalette::Window), paletteBefore);
    }
    void editorPreferencesReachOpenDocuments() {
        MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* first = window.editor();
        auto* second = window.editorWindow()->createDocumentTab();
        window.navigateTo(3);
        auto* page = window.findChild<QScrollArea*>("settings_page");
        QVERIFY(page);
        auto* section = page->findChild<QComboBox*>("settings_section");
        auto* bg = page->findChild<QComboBox*>("settings_canvas_background");
        auto* grid = page->findChild<QCheckBox*>("settings_show_grid");
        auto* overview = page->findChild<QCheckBox*>("settings_show_minimap");
        auto* gridAction = window.editorWindow()->findChild<QAction*>("editor_action_toggle_grid");
        auto* overviewAction = window.editorWindow()->findChild<QAction*>("editor_action_toggle_minimap");
        QVERIFY(section && bg && grid && overview && gridAction && overviewAction);
        QVERIFY(section->findData("editor") >= 0);
        section->setCurrentIndex(section->findData("editor"));
        QVERIFY(bg->findData("light") >= 0);
        bg->setCurrentIndex(bg->findData("light"));
        QTRY_COMPARE(bg->currentData().toString(), QStringLiteral("light"));
        grid->click();
        overview->click();
        QTRY_VERIFY(gridAction->isChecked() == grid->isChecked());
        QTRY_VERIFY(overviewAction->isChecked() == overview->isChecked());
        for (auto* workspace : {first, second}) {
            QCOMPARE(workspace->canvas()->backgroundMode(), ffmpegpp::theme::Mode::light);
            QVERIFY(!workspace->canvas()->gridVisible());
            QVERIFY(workspace->canvas()->miniMapVisible());
            QVERIFY(!workspace->dirty());
        }
        QVERIFY(!gridAction->isChecked() && overviewAction->isChecked());
        gridAction->trigger();
        overviewAction->trigger();
        QVERIFY(grid->isChecked() && !overview->isChecked());
        QVERIFY(first->canvas()->gridVisible() && !first->canvas()->miniMapVisible());
        QCOMPARE(window.editor(), second);
    }
    void preferencesPersistAndReopen() {
        QVERIFY(!applyApplicationLanguage("unsupported"));
        QVERIFY(setPluginLanguage("en"));
        QVERIFY(setNoPreload(true));
        QVERIFY(setPluginsEnabledPreference(true));
        QVERIFY(!setPluginLanguage("unsupported"));
        EditorWorkspace editor;
        QSettings settings;
        auto preferences = readEditorPreferences(settings);
        QCOMPARE(preferences.autosaveIntervalSec, EditorPreferences::automaticInterval);
        applyEditorPreferences(&editor, preferences);
        QCOMPARE(editor.persistence()->autosaveIntervalMs(), 1200);
        for (int seconds : {10, 30, 60, 120, 300}) {
            preferences.autosaveIntervalSec = seconds;
            QVERIFY(writeEditorPreferences(settings, preferences));
            reloadEditorPreferences(&editor);
            QCOMPARE(editor.persistence()->autosaveIntervalMs(), seconds * 1000);
        }
        preferences.autosaveEnabled = false;
        QVERIFY(writeEditorPreferences(settings, preferences));
        preferences.autosaveIntervalSec = 17;
        QVERIFY(!writeEditorPreferences(settings, preferences));
        std::unique_ptr<QWidget> reopened(createSettingsPage(&editor, nullptr));
        QCOMPARE(reopened->findChild<QComboBox*>("settings_plugin_language_menu")->currentData().toString(), QStringLiteral("en"));
        QVERIFY(reopened->findChild<QCheckBox*>("settings_no_preload")->isChecked());
        QVERIFY(reopened->findChild<QCheckBox*>("settings_plugins_enabled")->isChecked());
        QVERIFY(!reopened->findChild<QCheckBox*>("settings_autosave_enabled")->isChecked());
        auto* interval = reopened->findChild<QComboBox*>("settings_autosave_interval");
        QVERIFY(interval && !interval->isEnabled());
        QCOMPARE(interval->currentData().toInt(), 300);
    }
    void searchAndPendingDraft() {
        MainWindow window;
        QVERIFY(setNoPreload(true));
        window.resize(760, 500); window.show(); window.navigateTo(3);
        auto* section = window.findChild<QComboBox*>("settings_section");
        auto* query = window.findChild<QLineEdit*>("settings_search");
        auto* behavior = window.findChild<QWidget*>("ai_behavior_settings_panel");
        auto* system = window.findChild<QPlainTextEdit*>("ai_system_prompt");
        auto* provider = window.findChild<QWidget*>("ai_settings_panel");
        QVERIFY(section && query && behavior && system && provider);
        QTRY_VERIFY(!provider->property("aiCredentialBusy").toBool());
        section->setCurrentIndex(section->findData("ai"));
        query->setText("API key");
        QVERIFY(provider->isVisible() && behavior->isHidden());
        query->setText(QStringLiteral("系统提示词"));
        QVERIFY(behavior->isVisible());
        const auto raw = QStringLiteral("保存 %1 /tmp/日志 privateDraft123");
        system->setPlainText(raw);
        QVERIFY(behavior->property("settingsPendingChanges").toBool());
        query->setText("privateDraft123");
        QVERIFY(window.findChild<QLabel*>("settings_empty")->isVisible());
        query->setText("MCP");
        QVERIFY(window.findChild<QWidget*>("mcp_settings_panel")->isVisible());
        QSignalSpy sectionChanges(section, &QComboBox::currentIndexChanged);
        QSignalSpy promptChanges(system, &QPlainTextEdit::textChanged);
        for (int round = 0; round < 2; ++round) {
            QVERIFY(applyApplicationLanguage("en"));
            QCOMPARE(section->currentText(), QStringLiteral("AI and MCP"));
            QVERIFY(applyApplicationLanguage("zh"));
            QCOMPARE(section->currentText(), QStringLiteral("AI 与 MCP"));
        }
        QCOMPARE(sectionChanges.count(), 0);
        QCOMPARE(promptChanges.count(), 0);
        window.navigateTo(6); window.navigateTo(1); window.navigateTo(3);
        QCOMPARE(window.findChild<QPlainTextEdit*>("ai_system_prompt"), system);
        QCOMPARE(system->toPlainText(), raw);
        query->clear();
        behavior->findChild<QPushButton*>("ai_behavior_apply")->click();
        QVERIFY(!behavior->property("settingsPendingChanges").toBool());
        window.navigateTo(6); window.navigateTo(3);
        QCOMPARE(window.findChild<QPlainTextEdit*>("ai_system_prompt")->toPlainText(), raw);
        QVERIFY(settingsSearchMatches(QStringLiteral("自动保存"), "auto save"));
        QVERIFY(settingsSearchMatches("language", "langauge"));
        QVERIFY(!settingsSearchMatches("language", "language cache"));
    }
    void providerResultsFollowDraft() {
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        const auto url = QStringLiteral("http://127.0.0.1:%1/v1").arg(server.serverPort());
        const auto profile = [&url](const QString& id) {
            return QJsonObject{{"id", id}, {"name", id}, {"model", "manual"}, {"api_url", url}, {"api_key", "fixture"}};
        };
        QVERIFY(storeAiProviders({profile("first"), profile("second")}, "first"));
        std::unique_ptr<QWidget> panel(createAiSettingsPanel(nullptr));
        QTRY_VERIFY(!panel->property("aiCredentialBusy").toBool());
        auto* status = panel->findChild<QLabel*>("ai_status");
        auto* balance = panel->findChild<QPushButton*>("ai_fetch_balance");
        auto* test = panel->findChild<QPushButton*>("ai_test_connection");
        auto* providers = panel->findChild<QListWidget*>("ai_provider_list");
        QVERIFY(status && balance && test && providers);
        const auto request = [&](QPushButton* action) {
            action->click();
            QTRY_VERIFY(server.hasPendingConnections());
            auto* socket = server.nextPendingConnection();
            QTRY_VERIFY(socket->peek(socket->bytesAvailable()).contains("\r\n\r\n"));
            socket->readAll();
            socket->write("HTTP/1.0 200 OK\r\n\r\n{\"total_available\":32.5}");
            socket->disconnectFromHost();
            QTRY_VERIFY(action->isEnabled());
            QCOMPARE(status->property("state").toString(), QStringLiteral("success"));
        };
        request(balance);
        QVERIFY(status->text().contains("$32.50"));
        providers->setCurrentRow(1);
        QCOMPARE(panel->findChild<QLineEdit*>("ai_provider_name")->text(), QStringLiteral("second"));
        QVERIFY(!status->text().contains("$32.50"));
        QCOMPARE(status->property("state").toString(), QStringLiteral("idle"));
        request(test);
        QVERIFY(status->text().contains("HTTP 200"));
        panel->findChild<QLineEdit*>("ai_base_url")->setText(url + "/changed");
        QVERIFY(!status->text().contains("HTTP 200"));
        QCOMPARE(status->property("state").toString(), QStringLiteral("idle"));
        request(balance);
        QVERIFY(status->text().contains("$32.50"));
        panel->findChild<QLineEdit*>("ai_temperature")->setText("0.5");
        QVERIFY(status->text().contains("$32.50"));
        panel->findChild<QLineEdit*>("ai_api_key")->clear();
        QVERIFY(!status->text().contains("$32.50"));
        QCOMPARE(status->property("state").toString(), QStringLiteral("idle"));
        balance->click();
        QCOMPARE(status->property("state").toString(), QStringLiteral("error"));
        QVERIFY(status->text().contains("API Key"));
        QVERIFY(!status->text().contains(QStringLiteral("未提供余额查询接口")));
    }
    void providerBalanceFallback_data() {
        QTest::addColumn<QByteArrayList>("replies");
        QTest::addColumn<QString>("state");
        QTest::addColumn<QString>("message");
        const QByteArray missing = "HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\n\r\n";
        const QByteArray denied = "HTTP/1.0 401 Unauthorized\r\n\r\nfixture";
        QTest::newRow("unauthorized") << QByteArrayList{denied} << QString("error") << QString("HTTP 401");
        QTest::newRow("truncated") << QByteArrayList{"HTTP/1.0 200 OK\r\nContent-Length: 99\r\n\r\n{\"total_available\":3}"}
                                    << QString("error") << QStringLiteral("失败");
        QTest::newRow("too-large") << QByteArrayList{"HTTP/1.0 200 OK\r\nContent-Length: 2097153\r\n\r\n"}
                                    << QString("error") << QString("2 MiB");
        QTest::newRow("invalid") << QByteArrayList{"HTTP/1.0 200 OK\r\n\r\n{}"}
                                  << QString("error") << QStringLiteral("失败");
        QTest::newRow("fallback-ok") << QByteArrayList{missing, "HTTP/1.0 200 OK\r\n\r\n{\"data\":{\"quota\":1250000}}"}
                                      << QString("success") << QString("$2.50");
        QTest::newRow("fallback-denied") << QByteArrayList{missing, denied} << QString("error") << QString("HTTP 401");
        QTest::newRow("unavailable") << QByteArrayList{"HTTP/1.0 503 Service Unavailable\r\n\r\nfixture"}
                                      << QString("error") << QString("HTTP 503");
        QTest::newRow("unsupported") << QByteArrayList{"HTTP/1.0 405 Method Not Allowed\r\nContent-Length: 0\r\n\r\n",
                                                       "HTTP/1.0 501 Not Implemented\r\nContent-Length: 0\r\n\r\n"}
                                      << QString("idle") << QStringLiteral("未提供余额查询接口");
    }
    void providerBalanceFallback() {
        QFETCH(QByteArrayList, replies);
        QFETCH(QString, state);
        QFETCH(QString, message);
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        std::unique_ptr<QWidget> panel(createAiSettingsPanel(nullptr));
        QTRY_VERIFY(!panel->property("aiCredentialBusy").toBool());
        panel->findChild<QLineEdit*>("ai_base_url")->setText(QStringLiteral("http://127.0.0.1:%1/v1").arg(server.serverPort()));
        panel->findChild<QLineEdit*>("ai_api_key")->setText("fixture");
        auto* balance = panel->findChild<QPushButton*>("ai_fetch_balance");
        auto* status = panel->findChild<QLabel*>("ai_status");
        QVERIFY(balance && status);
        balance->click();
        for (qsizetype i = 0; i < replies.size(); ++i) {
            QTRY_VERIFY(server.hasPendingConnections() || balance->isEnabled());
            QVERIFY(server.hasPendingConnections());
            auto* socket = server.nextPendingConnection();
            QTRY_VERIFY(socket->peek(socket->bytesAvailable()).contains("\r\n\r\n"));
            const auto path = socket->readAll().split(' ').value(1);
            QCOMPARE(path, i == 0 ? QByteArray("/v1/dashboard/billing/credit_grants") : QByteArray("/v1/user/info"));
            socket->write(replies.at(i));
            socket->disconnectFromHost();
        }
        QTRY_VERIFY(balance->isEnabled() || server.hasPendingConnections());
        QVERIFY(!server.hasPendingConnections());
        QCOMPARE(status->property("state").toString(), state);
        QVERIFY(status->text().contains(message));
        QVERIFY(!status->text().contains("fixture"));
    }
    void providerRevisionFollowsSuccessfulChanges() {
        constexpr auto revision = "ffmpegpp.aiProviderRevision";
        const auto initial = qApp->property(revision);
        const auto restore = qScopeGuard([&] { qApp->setProperty(revision, initial); });
        const auto profile = [](const QString& id) {
            return QJsonObject{{"id", id}, {"name", id}, {"api_url", "http://127.0.0.1/v1"}, {"model", "manual"}};
        };
        QVERIFY(storeAiProviders({profile("first"), profile("second")}, "first"));
        std::unique_ptr<QWidget> panel(createAiSettingsPanel(nullptr));
        QTRY_VERIFY(!panel->property("aiCredentialBusy").toBool());
        auto* save = panel->findChild<QPushButton*>("ai_save_provider");
        auto* selected = panel->findChild<QLabel*>("ai_selected_provider");
        auto* providers = panel->findChild<QListWidget*>("ai_provider_list");
        QVERIFY(save && selected && providers);
        panel->findChild<QLineEdit*>("ai_provider_name")->setText("renamed");
        panel->findChild<QLineEdit*>("ai_api_key")->setText("fixture");
        credentials_->denyWrites = true;
        save->click();
        QTRY_VERIFY(!panel->property("aiCredentialBusy").toBool());
        QVERIFY(selected->text().contains("first"));
        QVERIFY(panel->property("settingsPendingChanges").toBool());
        QCOMPARE(qApp->property(revision), initial);
        credentials_->denyWrites = false;
        save->click();
        QTRY_VERIFY(selected->text().contains("renamed"));
        QCOMPARE(qApp->property(revision).toULongLong(), initial.toULongLong() + 1);
        providers->setCurrentRow(1);
        QCOMPARE(qApp->property(revision).toULongLong(), initial.toULongLong() + 1);
        panel->findChild<QPushButton*>("ai_select_provider")->click();
        QTRY_VERIFY(selected->text().contains("second"));
        QCOMPARE(qApp->property(revision).toULongLong(), initial.toULongLong() + 2);
        QTimer::singleShot(0, panel.get(), [] {
            if (auto* box = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                box->button(QMessageBox::Yes)->click();
        });
        panel->findChild<QPushButton*>("ai_delete_provider")->click();
        QTRY_COMPARE(providers->count(), 1);
        QVERIFY(selected->text().contains("renamed"));
        QCOMPARE(qApp->property(revision).toULongLong(), initial.toULongLong() + 3);

        panel->findChild<QLineEdit*>("ai_provider_name")->setText("saved while closing");
        save->click();
        panel.reset();
        QTRY_COMPARE(qApp->property(revision).toULongLong(), initial.toULongLong() + 4);
        QCOMPARE(activeAiProvider().value("name").toString(), QStringLiteral("saved while closing"));
    }
    void isolatedProviderCredentials() {
        const QString secret = QUuid::createUuid().toString(QUuid::WithoutBraces);
        const auto profile = QJsonObject{{"id", "fixture"}, {"name", QStringLiteral("日志")}, {"api_url", "http://localhost:12345/v1"},
            {"model", "manual"}, {"api_key", secret}, {"api_keys", QJsonArray{secret}}, {"multi_key_enabled", true},
            {"headers", QJsonArray{QJsonObject{{"name", "X-Fixture"}, {"value", secret}}}}};
        QString error;
        credentials_->denyWrites = true;
        QVERIFY(!storeAiProviders({profile}, "fixture", &error));
        QVERIFY(!error.isEmpty() && !error.contains(secret));
        credentials_->denyWrites = false;
        QVERIFY(storeAiProviders({profile}, "fixture", &error));
        QVERIFY(!QSettings().value("ai/providersV1").toByteArray().contains(secret.toUtf8()));
        std::unique_ptr<QWidget> panel(createAiSettingsPanel(nullptr));
        QTRY_VERIFY(!panel->property("aiCredentialBusy").toBool());
        for (const auto* id : {"ai_api_key", "ai_rotation_key", "ai_header_value"}) {
            const auto* edit = panel->findChild<QLineEdit*>(id);
            QVERIFY(edit && edit->echoMode() == QLineEdit::Password);
            QVERIFY(edit->text() == secret && !edit->displayText().contains(secret));
        }
        auto* url = panel->findChild<QLineEdit*>("ai_base_url");
        url->setText(QStringLiteral("http://localhost:12345/v1?token=") + secret);
        panel->findChild<QPushButton*>("ai_save_provider")->click();
        auto* status = panel->findChild<QLabel*>("ai_status");
        QCOMPARE(status->property("state").toString(), QStringLiteral("error"));
        QVERIFY(!status->text().contains(secret));
        QVERIFY(panel->property("settingsPendingChanges").toBool());
        panel->findChild<QPushButton*>("ai_revert_provider")->click();
        QVERIFY(!panel->property("settingsPendingChanges").toBool());
        QVERIFY(!url->text().contains(secret));
        EditorWorkspace editor;
        auto* logs = maintenanceLogService(&editor);
        emit editor.message(QStringLiteral("Authorization: Bearer ") + secret);
        QVERIFY(!logs->entries().join(' ').contains(secret));
    }
    void aiChatStatusTracksBehavior() {
        QSettings().setValue("ai/enabled", false);
        EditorWorkspace editor;
        std::unique_ptr<QWidget> chat(createAiChatPanel(&editor));
        std::unique_ptr<QWidget> behavior(createAiBehaviorSettingsPanel(&editor));
        auto* input = chat->findChild<QPlainTextEdit*>("ai_chat_input");
        auto* status = chat->findChild<QLabel*>("ai_chat_status");
        auto* enabled = behavior->findChild<QCheckBox*>("ai_enabled");
        auto* apply = behavior->findChild<QPushButton*>("ai_behavior_apply");
        QVERIFY(input && status && enabled && apply);
        const auto disabledText = localize(QStringLiteral("AI 助手已停用，请在 AI 行为设置中启用。"));
        QCOMPARE(status->text(), disabledText);
        enabled->setChecked(true);
        apply->click();
        QVERIFY(input->isEnabled());
        QCOMPARE(status->text(), localize(QStringLiteral("只有点击发送才会连接提供商。图工具使用本地权限与批准。")));
        input->setPlainText("draft");
        enabled->setChecked(false);
        apply->click();
        QVERIFY(!input->isEnabled());
        QCOMPARE(status->text(), disabledText);
        QCOMPARE(input->toPlainText(), QStringLiteral("draft"));
    }
    void aiChatProviderRequest_data() {
        QTest::addColumn<QString>("address");
        QTest::addColumn<QString>("path");
        QTest::addColumn<QString>("target");
        QTest::addColumn<int>("window");
        QTest::addColumn<bool>("readAccess");
        QTest::newRow("complete-query") << QStringLiteral("/custom/generate?v=1") << QString{} << QStringLiteral("/custom/generate?v=1") << 8192 << false;
        QTest::newRow("complete-path") << QStringLiteral("/gateway/custom") << QString{} << QStringLiteral("/gateway/custom") << 8192 << false;
        QTest::newRow("encoded-path") << QStringLiteral("/gateway%2Fv1") << QString{} << QStringLiteral("/gateway%2Fv1") << 8192 << false;
        QTest::newRow("query-on-version") << QStringLiteral("/v1?mode=chat") << QString{} << QStringLiteral("/v1?mode=chat") << 8192 << false;
        QTest::newRow("root-base") << QString{} << QString{} << QStringLiteral("/chat/completions") << 8192 << false;
        QTest::newRow("small-window-no-tools") << QStringLiteral("/v1/") << QString{} << QStringLiteral("/v1/chat/completions") << 512 << false;
        QTest::newRow("independent-read-approval") << QStringLiteral("/v1") << QStringLiteral("/chat/completions") << QStringLiteral("/v1/chat/completions") << 8192 << true;
    }
    void aiChatProviderRequest() {
        QFETCH(QString, address);
        QFETCH(QString, path);
        QFETCH(QString, target);
        QFETCH(int, window);
        QFETCH(bool, readAccess);
        // Reply only on demand, without contacting a server or opening a socket.
        struct Reply final : QNetworkReply {
            explicit Reply(QObject* parent) : QNetworkReply(parent) { open(ReadOnly); }
            void respond(QByteArray bytes) {
                payload = std::move(bytes);
                setAttribute(QNetworkRequest::HttpStatusCodeAttribute, 200);
                setFinished(true);
                emit finished();
            }
            void abort() override { setFinished(true); emit finished(); }
            qint64 readData(char* buffer, qint64 maxSize) override {
                if (payload.isEmpty()) return -1;
                const auto count = qMin<qint64>(maxSize, payload.size());
                std::copy_n(payload.constData(), count, buffer);
                payload.remove(0, count);
                return count;
            }
            QByteArray payload;
        };
        struct OfflineNetwork final : QNetworkAccessManager {
            QNetworkReply* createRequest(Operation, const QNetworkRequest& request, QIODevice* data) override {
                ++requests;
                url = request.url();
                body = QJsonDocument::fromJson(data->readAll()).object();
                reply = new Reply(this);
                return reply;
            }
            int requests = 0;
            QUrl url;
            QJsonObject body;
            Reply* reply = nullptr;
        } network;
        const auto base = QStringLiteral("https://fixture.invalid");
        const QJsonObject profile{{"id", "a"}, {"name", "A"}, {"api_url", base + address}, {"api_path", path},
                                  {"model", "manual"}, {"context_window", window}, {"max_tokens", 32}};
        const QJsonObject other{{"id", "b"}, {"name", "B"}, {"api_url", base + "/v2"}, {"model", "other"}};
        QVERIFY(storeAiProviders({profile, other}, "a"));
        QSettings().setValue("ai/auto_title", false);
        QSettings().setValue("ai/read_access", readAccess);
        QSettings().setValue("ai/ask_skip_tools", QStringList{"tools"});
        EditorWorkspace editor;
        std::unique_ptr<QWidget> chat(createAiChatPanel(&editor, nullptr, &network));
        auto* input = chat->findChild<QPlainTextEdit*>("ai_chat_input");
        auto* status = chat->findChild<QLabel*>("ai_chat_status");
        auto* approval = chat->findChild<QWidget*>("ai_chat_approval");
        auto* send = chat->findChild<QPushButton*>("ai_chat_send");
        QVERIFY(input && status && approval && send);
        input->setPlainText("hello");
        send->click();
        QTRY_VERIFY(network.requests || !chat->property("ai_chat_busy").toBool());
        QVERIFY2(network.reply, qPrintable(status->text()));
        QCOMPARE(network.url, QUrl(base + target));
        QCOMPARE(network.body.contains("tools"), readAccess);
        QCOMPARE(network.body.value("max_tokens").toInt(), 32);
        if (!readAccess) {
            network.reply->respond(R"({"choices":[{"message":{"content":"OK"},"finish_reason":"stop"}]})");
            QVERIFY(chat->findChild<QTextEdit*>("ai_chat_transcript")->toPlainText().contains("OK"));
            QVERIFY(input->isEnabled());
            return;
        }
        network.reply->respond(R"({"choices":[{"message":{"tool_calls":[{"id":"1","function":{"name":"get_graph","arguments":"{}"}}]},"finish_reason":"tool_calls"}]})");
        QVERIFY(!approval->isHidden());
        std::unique_ptr<QWidget> settings(createAiSettingsPanel(nullptr));
        QTRY_VERIFY(!settings->property("aiCredentialBusy").toBool());
        settings->findChild<QListWidget*>("ai_provider_list")->setCurrentRow(1);
        settings->findChild<QPushButton*>("ai_select_provider")->click();
        QTRY_VERIFY(!settings->property("aiCredentialBusy").toBool());
        QCOMPARE(activeAiProvider().value("id").toString(), QStringLiteral("b"));
        QVERIFY(approval->isHidden());
        QVERIFY(input->isEnabled());
        QCOMPARE(status->text(), localize(QStringLiteral("提供商配置已变更，请重新发送。")));
        QCOMPARE(network.requests, 1);
        input->setPlainText("hello again");
        send->click();
        QTRY_COMPARE(network.requests, 2);
        QCOMPARE(network.url, QUrl(base + "/v2/chat/completions"));
        QCOMPARE(network.body.value("model").toString(), QStringLiteral("other"));
        chat->findChild<QPushButton*>("ai_chat_cancel")->click();
        QVERIFY(input->isEnabled());
    }
    void closingAiChatDockCancelsPendingTurn() {
        QVERIFY(activeAiProvider().isEmpty());
        QSettings().setValue("ai/chatSessionV1", QByteArrayLiteral(
            R"({"version":1,"messages":[{"role":"user","content":"earlier message"}]})"));
        MainWindow window;
        window.show();
        window.navigateTo(4);
        auto* editorWindow = window.editorWindow();
        auto* action = editorWindow->findChild<QAction*>("editor_action_toggle_ai_chat");
        auto* dock = editorWindow->findChild<QWidget*>("ai_chat_dock");
        QVERIFY(action && action->isEnabled() && dock);
        action->trigger();
        auto* chat = dock->findChild<QWidget*>("ai_chat_panel");
        QVERIFY(chat);
        auto* input = chat->findChild<QPlainTextEdit*>("ai_chat_input");
        auto* send = chat->findChild<QPushButton*>("ai_chat_send");
        auto* status = chat->findChild<QLabel*>("ai_chat_status");
        auto* transcript = chat->findChild<QTextEdit*>("ai_chat_transcript");
        QVERIFY(input && send && status && transcript);
        const auto history = transcript->toPlainText();
        QVERIFY(history.contains("earlier message"));
        const auto graph = window.editor()->commands()->graph().toJson();
        const QString draft = QStringLiteral("unsent draft");
        input->setPlainText(draft);
        for (const bool viaMenu : {false, true}) {
            QVERIFY(dock->isVisible() && action->isChecked());
            send->click();
            QVERIFY(chat->property("ai_chat_busy").toBool());
            // Close before the provider preparation result can reach the event loop.
            if (viaMenu) {
                editorWindow->showMinimized();
                editorWindow->showNormal();
                QVERIFY(chat->property("ai_chat_busy").toBool());
                action->trigger();
            } else {
                QVERIFY(dock->setProperty("floating", true));
                QVERIFY(dock->setProperty("floating", false));
                QVERIFY(chat->property("ai_chat_busy").toBool());
                QVERIFY(dock->close());
            }
            QVERIFY(dock->isHidden());
            QVERIFY(!chat->property("ai_chat_busy").toBool());
            const auto stopped = status->text();
            QVERIFY(QThreadPool::globalInstance()->waitForDone(5000));
            QCoreApplication::processEvents();
            action->trigger();
            QVERIFY(dock->isVisible());
            QCOMPARE(dock->findChild<QWidget*>("ai_chat_panel"), chat);
            QVERIFY(!chat->property("ai_chat_busy").toBool());
            QCOMPARE(status->text(), stopped);
            QCOMPARE(input->toPlainText(), draft);
            QCOMPARE(transcript->toPlainText(), history);
            QVERIFY(window.editor()->commands()->graph().toJson() == graph);
        }
    }
    void missingProviderRecordCanBeRepaired() {
        QJsonObject profile{{"id", "lost"}, {"name", "Local fixture"}, {"model", "manual"},
                            {"api_url", "http://localhost:12345/v1"}, {"api_key", "fixture-value"}};
        QVERIFY(storeAiProviders({profile}, "lost"));
        credentials_->entries.clear();
        auto missing = loadAiProviders().first().toObject();
        QVERIFY(missing.contains("_credential_error"));
        QVERIFY(activeAiProvider().isEmpty());
        auto other = profile;
        other.insert("id", "other");
        QVERIFY(storeAiProviders({missing, other}, "other"));
        QVERIFY(loadAiProviders().first().toObject().contains("_credential_error"));
        missing.insert("api_key", "new-fixture-value");
        QVERIFY(storeAiProviders({missing, other}, "lost"));
        QVERIFY(!loadAiProviders().first().toObject().contains("_credential_error"));
        QVERIFY(!activeAiProvider().isEmpty());
        QVERIFY(!QSettings().value("ai/providersV1").toByteArray().contains("fixture-value"));
        QVERIFY(storeAiProviders({missing}, "lost"));
        QCOMPARE(credentials_->entries.size(), 1);
        // A broken record is not the same as a confirmed absence.
        credentials_->entries.begin().value() = "malformed";
        auto damaged = loadAiProviders().first().toObject();
        QVERIFY(damaged.contains("_credential_error"));
        damaged.insert("api_key", "other-fixture-value");
        QVERIFY(!storeAiProviders({damaged}, "lost"));
        QVERIFY(!storeAiProviders({}, {}));
        QCOMPARE(credentials_->entries.size(), 1);
        credentials_->entries.clear();
        QVERIFY(loadAiProviders().first().toObject().contains("_credential_error"));
        QVERIFY(storeAiProviders({}, {}));
        QVERIFY(loadAiProviders().isEmpty());
    }
    void unconfiguredChatAndMcp() {
        EditorWorkspace editor;
        std::unique_ptr<QWidget> chat(createAiChatPanel(&editor));
        auto* input = chat->findChild<QPlainTextEdit*>("ai_chat_input");
        input->setPlainText("draft");
        chat->findChild<QPushButton*>("ai_chat_send")->click();
        QTRY_VERIFY(!chat->property("ai_chat_busy").toBool());
        QCOMPARE(input->toPlainText(), QStringLiteral("draft"));
        QVERIFY(chat->findChild<QLabel*>("ai_chat_status")->text().contains(QStringLiteral("手动")));
        std::unique_ptr<QWidget> mcp(createMcpSettingsPanel(&editor));
        auto* token = mcp->findChild<QLineEdit*>("mcp_bearer_token");
        QVERIFY(token && token->echoMode() == QLineEdit::Password && token->isReadOnly());
        QVERIFY(!editor.property("mcpRunning").toBool());
        auto* port = mcp->findChild<QLineEdit*>("mcp_port");
        auto* apply = mcp->findChild<QPushButton*>("mcp_apply");
        port->setText("65536"); apply->click();
        QVERIFY(mcp->property("settingsPendingChanges").toBool());
        QVERIFY(mcp->findChild<QLabel*>("mcp_status")->text().contains("65535"));
        QVERIFY(!editor.property("mcpRunning").toBool());
        port->setText("12345"); apply->click();
        QVERIFY(!mcp->property("settingsPendingChanges").toBool());
        QCOMPARE(QSettings().value(mcp_keys::port).toInt(), 12345);
        QVERIFY(!editor.property("mcpRunning").toBool());
    }
    void maintenanceAndUpdates() {
        EditorWorkspace editor;
        auto* service = maintenanceLogService(&editor);
        QVERIFY(service);
        const auto initial = service->preferences();
        auto invalid = initial; invalid.logDirectory = "relative";
        QVERIFY(!service->setPreferences(invalid));
        QCOMPARE(service->preferences(), initial);
        QVERIFY(!service->lastError().isEmpty());
        auto next = initial; next.diagnostics = true; next.logDirectory = config_.filePath("logs");
        QVERIFY(service->setPreferences(next));
        service->reloadPreferences();
        QCOMPARE(service->preferences(), next);
        std::unique_ptr<QWidget> updates(createUpdateSettingsPanel(nullptr));
        auto* source = updates->findChild<QComboBox*>("settings_update_source");
        source->setCurrentIndex(source->findData("github"));
        updates->findChild<QCheckBox*>("settings_receive_beta_updates")->setChecked(true);
        updates.reset(createUpdateSettingsPanel(nullptr));
        QCOMPARE(updates->findChild<QComboBox*>("settings_update_source")->currentData().toString(), QStringLiteral("github"));
        QVERIFY(updates->findChild<QCheckBox*>("settings_receive_beta_updates")->isChecked());
        QVERIFY(!updates->findChild<QCheckBox*>("settings_automatic_update_check")->isChecked());
        QVERIFY(!update_settings::errorDescription({.error = update_settings::Error::unsupportedPlatform}).isEmpty());
    }
    void logDirectoryKeyboardEditing_data() {
        QTest::addColumn<Qt::Key>("action");
        QTest::newRow("tab-to-revert-then-space") << Qt::Key_Space;
        QTest::newRow("tab-past-revert") << Qt::Key_Tab;
        QTest::newRow("enter-in-editor") << Qt::Key_Return;
    }
    void logDirectoryKeyboardEditing() {
        QFETCH(Qt::Key, action);
        EditorWorkspace editor;
        auto* service = maintenanceLogService(&editor);
        auto saved = service->preferences();
        saved.saveLogs = true;
        saved.logDirectory = config_.filePath("keyboard-logs");
        const auto draft = saved.logDirectory + QStringLiteral("-draft");
        QVERIFY(QDir().mkpath(saved.logDirectory));
        QVERIFY(QDir().mkpath(draft));
        QVERIFY(service->setPreferences(saved));
        std::unique_ptr<QWidget> panel(createMaintenanceSettingsPanel(&editor));
        panel->show();
        auto* path = panel->findChild<QLineEdit*>("maintenance_log_directory");
        auto* choose = panel->findChild<QPushButton*>("maintenance_choose_log_directory");
        auto* revert = panel->findChild<QPushButton*>("maintenance_revert_directory");
        QVERIFY(path && choose && revert);
        path->setFocus();
        QTRY_VERIFY(path->hasFocus());
        QTest::keyClick(path, Qt::Key_End);
        QTest::keyClicks(path, "-draft");
        QCOMPARE(path->text(), draft);
        if (action == Qt::Key_Return) {
            QTest::keyClick(path, action);
        } else {
            QTest::keyClick(path, Qt::Key_Tab);
            QVERIFY(choose->hasFocus());
            QCoreApplication::processEvents();
            QCOMPARE(service->preferences().logDirectory, saved.logDirectory);
            QTest::keyClick(choose, Qt::Key_Tab);
            QVERIFY(revert->hasFocus());
            QCoreApplication::processEvents();
            QCOMPARE(QSettings().value("maintenance/logDirectory").toString(), saved.logDirectory);
            QTest::keyClick(revert, action);
        }
        QCoreApplication::processEvents();
        const auto expected = action == Qt::Key_Space ? saved.logDirectory : draft;
        QCOMPARE(path->text(), expected);
        QCOMPARE(service->preferences().logDirectory, expected);
        QCOMPARE(QSettings().value("maintenance/logDirectory").toString(), expected);
        QVERIFY(!panel->property("settingsPendingChanges").toBool());
    }
    void clickingRevertDoesNotSaveLogDraft() {
        EditorWorkspace editor;
        auto* service = maintenanceLogService(&editor);
        auto saved = service->preferences();
        saved.saveLogs = true;
        saved.logDirectory = config_.filePath("logs-a");
        const auto draft = config_.filePath("logs-b");
        QVERIFY(QDir().mkpath(saved.logDirectory));
        QVERIFY(QDir().mkpath(draft));
        QVERIFY(service->setPreferences(saved));
        std::unique_ptr<QWidget> panel(createMaintenanceSettingsPanel(&editor));
        panel->show();
        auto* path = panel->findChild<QLineEdit*>("maintenance_log_directory");
        auto* revert = panel->findChild<QPushButton*>("maintenance_revert_directory");
        QVERIFY(path && revert);
        path->setFocus();
        QTRY_VERIFY(path->hasFocus());
        QSignalSpy writes(service, &MaintenanceLogService::preferencesChanged);
        QTest::keyClick(path, Qt::Key_End);
        QTest::keyClick(path, Qt::Key_Backspace);
        QTest::keyClick(path, Qt::Key_B);
        QCOMPARE(path->text(), draft);
        QVERIFY(panel->property("settingsPendingChanges").toBool());
        QTest::mouseClick(revert, Qt::LeftButton);
        QCoreApplication::processEvents();
        QCOMPARE(path->text(), saved.logDirectory);
        QCOMPARE(service->preferences(), saved);
        QCOMPARE(QSettings().value("maintenance/logDirectory").toString(), saved.logDirectory);
        QCOMPARE(writes.count(), 0);
        QVERIFY(!panel->property("settingsPendingChanges").toBool());
    }
    void staleDisabledLogDirectoryCanBeRepaired() {
        QString previous;
        {
            QTemporaryDir directory(config_.filePath("log-directory-XXXXXX"));
            QVERIFY(directory.isValid());
            previous = directory.path();
            EditorWorkspace initial;
            auto* service = maintenanceLogService(&initial);
            auto saved = service->preferences();
            saved.logDirectory = previous;
            saved.saveLogs = true;
            QVERIFY(service->setPreferences(saved));
            saved.saveLogs = false;
            QVERIFY(service->setPreferences(saved));
        }
        QFile replacement(previous);
        QVERIFY(replacement.open(QIODevice::WriteOnly | QIODevice::NewOnly));
        replacement.close();
        EditorWorkspace editor;
        auto* service = maintenanceLogService(&editor);
        std::unique_ptr<QWidget> panel(createMaintenanceSettingsPanel(&editor));
        panel->show();
        auto* save = panel->findChild<QCheckBox*>("maintenance_save_logs");
        auto* diagnostics = panel->findChild<QCheckBox*>("maintenance_diagnostics");
        auto* path = panel->findChild<QLineEdit*>("maintenance_log_directory");
        QVERIFY(save && diagnostics && path);
        QVERIFY(!save->isChecked() && !path->isVisible());
        diagnostics->click();
        QVERIFY(service->preferences().diagnostics);
        QCOMPARE(service->preferences().logDirectory, previous);
        save->click();
        QVERIFY(!save->isChecked() && !service->preferences().saveLogs);
        QVERIFY(!service->lastError().isEmpty());
        QVERIFY(path->isVisible() && path->isEnabled());
        QCOMPARE(path->text(), previous);
        const auto corrected = config_.filePath("repaired-logs");
        path->setText(corrected);
        emit path->editingFinished();
        QCOMPARE(service->preferences().logDirectory, corrected);
        QVERIFY(!panel->property("settingsPendingChanges").toBool());
        save->click();
        QVERIFY(service->preferences().saveLogs);
        QCOMPARE(service->preferences().logDirectory, corrected);
        QVERIFY(QFileInfo(previous).isFile());
    }
    void failedLogDraftCanBeCorrected() {
        EditorWorkspace editor;
        std::unique_ptr<QWidget> panel(createMaintenanceSettingsPanel(&editor));
        panel->show();
        panel->findChild<QCheckBox*>("maintenance_save_logs")->setChecked(true);
        auto* path = panel->findChild<QLineEdit*>("maintenance_log_directory");
        path->setText("not-an-absolute-path");
        emit path->editingFinished();
        QVERIFY(panel->property("settingsPendingChanges").toBool());
        panel->hide(); panel->show();
        QCOMPARE(path->text(), QStringLiteral("not-an-absolute-path"));
        path->setText(config_.filePath("logs"));
        emit path->editingFinished();
        QVERIFY(!panel->property("settingsPendingChanges").toBool());
        QCOMPARE(maintenanceLogService(&editor)->preferences().logDirectory, path->text());
    }
    void providerValidationScrollsToError() {
        MainWindow window;
        window.openSettingsWindow(QStringLiteral("ai"));
        auto* dialog = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(dialog);
        dialog->resize(640, 480);
        auto* page = dialog->findChild<QScrollArea*>("settings_page");
        auto* field = dialog->findChild<QLineEdit*>("ai_base_url");
        auto* save = dialog->findChild<QPushButton*>("ai_save_provider");
        QVERIFY(page && field && save);
        QTRY_VERIFY(save->isEnabled());
        field->setText(QStringLiteral("invalid"));
        page->ensureWidgetVisible(save);
        save->click();
        auto* message = field->parentWidget()->findChild<QLabel*>("ai_field_error");
        QVERIFY(message);
        QTRY_VERIFY(field->hasFocus());
        QTRY_VERIFY(message->isVisible() && !message->text().isEmpty());
        QTRY_VERIFY(message->visibleRegion().contains(message->rect()));
        QVERIFY(field->visibleRegion().contains(field->rect()));
        auto* row = field->parentWidget();
        QTRY_VERIFY(page->viewport()->rect().contains(row->mapTo(page->viewport(), row->rect().topLeft())));
        capture(*dialog, QStringLiteral("zh-provider-error-640x480"));
    }
    void secondarySettingsUseOneScrollArea() {
        MainWindow window;
        window.openSettingsWindow();
        auto* dialog = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(dialog);
        auto* page = dialog->findChild<QScrollArea*>("settings_page");
        auto* section = dialog->findChild<QComboBox*>("settings_section");
        QVERIFY(page && section);
        QVERIFY(page->findChildren<QScrollArea*>().isEmpty());
        for (const auto& language : {QStringLiteral("en"), QStringLiteral("zh")}) {
            QVERIFY(applyApplicationLanguage(language));
            for (const auto& size : {QSize(640, 480), QSize(880, 680)}) {
                dialog->resize(size);
                for (const auto* category : {"ai", "extensions"}) {
                    section->setCurrentIndex(section->findData(category));
                    QCoreApplication::processEvents();
                    QCOMPARE(dialog->size(), size);
                    QCOMPARE(page->verticalScrollBar()->value(), 0);
                    QCOMPARE(page->horizontalScrollBar()->maximum(), 0);
                    capture(*dialog, QStringLiteral("%1-%2-%3x%4").arg(language, category).arg(size.width()).arg(size.height()));
                    for (auto* button : page->findChildren<QPushButton*>()) {
                        if (!button->isVisible()) continue;
                        fits(button);
                        const int left = button->mapTo(page->viewport(), QPoint()).x();
                        QVERIFY2(left >= 0 && left + button->width() <= page->viewport()->width(), qPrintable(button->objectName()));
                    }
                    const auto* last = section->currentData() == "ai" ? "mcp_revert" : "extensionDeleteSkill";
                    auto* action = page->findChild<QPushButton*>(QLatin1String(last));
                    QVERIFY(action && action->isVisible());
                    page->ensureWidgetVisible(action);
                    QVERIFY(page->verticalScrollBar()->value() > 0);
                    QVERIFY(action->visibleRegion().contains(action->rect()));
                }
            }
        }
    }
    void localizedSettingsControls() {
        MainWindow window;
        window.resize(760, 500); window.show(); window.navigateTo(3);
        auto* settings = window.findChild<QScrollArea*>("settings_page");
        auto* section = settings->findChild<QComboBox*>("settings_section");
        auto* provider = settings->findChild<QWidget*>("ai_settings_panel");
        QTRY_VERIFY(!provider->property("aiCredentialBusy").toBool());
        const auto input = QStringLiteral("日志%1");
        auto* model = provider->findChild<QComboBox*>("ai_model");
        model->setEditText(input);
        QSignalSpy edited(model, &QComboBox::editTextChanged);
        for (int round = 0; round < 2; ++round) {
            QVERIFY(applyApplicationLanguage("en"));
            QCoreApplication::processEvents();
            QCOMPARE(section->itemText(section->findData("extensions")), QStringLiteral("Extensions and skills"));
            QCOMPARE(settings->findChild<QLabel*>("mcp_status")->text(), QStringLiteral("Stopped · No listening port"));
            QCOMPARE(settings->findChild<QLabel*>("ai_selected_provider")->text(), QStringLiteral("Current provider: none selected"));
            QVERIFY(settings->findChild<QLabel*>("ai_generation_summary")->text().startsWith("Draft model: " + input));
            QVERIFY(settings->findChild<QLabel*>("maintenance_usage_summary")->text().contains("node types"));
            QVERIFY(settings->findChild<QLabel*>("update_current_version")->text().startsWith("FFmpeg++ Qt desktop"));
            QCOMPARE(settings->findChild<QComboBox*>("settings_update_source")->currentText(), QStringLiteral("Automatic"));
            for (const auto* category : {"general", "ai", "maintenance", "updates", "extensions"}) {
                section->setCurrentIndex(section->findData(category));
                QCoreApplication::processEvents();
                QCOMPARE(window.size(), QSize(760, 500));
                QCOMPARE(settings->horizontalScrollBar()->maximum(), 0);
                capture(window, QStringLiteral("en-settings-%1-760x500").arg(category));
            }
            QVERIFY(applyApplicationLanguage("zh"));
            QCoreApplication::processEvents();
            QCOMPARE(section->itemText(0), QStringLiteral("全部设置"));
            QCOMPARE(settings->findChild<QLabel*>("mcp_status")->text(), QStringLiteral("已停止 · 当前没有监听端口"));
            QVERIFY(settings->findChild<QLabel*>("ai_generation_summary")->text().startsWith(QStringLiteral("草稿模型：") + input));
            QCOMPARE(model->currentText(), input);
            QCOMPARE(edited.count(), 0);
        }
    }
    void failedWriteIsVisible() {
        const auto original = QCoreApplication::organizationName();
        const auto restore = qScopeGuard([&] { QCoreApplication::setOrganizationName(original); });
        QFile blocker(config_.filePath("unwritable"));
        QVERIFY(blocker.open(QIODevice::WriteOnly)); blocker.close();
        QCoreApplication::setOrganizationName("unwritable");
        std::unique_ptr<QWidget> panel(createUpdateSettingsPanel(nullptr));
        panel->findChild<QCheckBox*>("settings_receive_beta_updates")->setChecked(true);
        QVERIFY(panel->findChild<QLabel*>("update_check_status")->text().contains(QStringLiteral("无法保存")));
        EditorWorkspace editor;
        std::unique_ptr<QWidget> mcp(createMcpSettingsPanel(&editor));
        mcp->findChild<QLineEdit*>("mcp_port")->setText("12346");
        mcp->findChild<QPushButton*>("mcp_apply")->click();
        QVERIFY(mcp->findChild<QLabel*>("mcp_status")->text().contains(QStringLiteral("无法保存")));
    }
    void extensionsReflectEffectiveDirectory() {
        QTemporaryDir root;
        QTemporaryDir other;
        QVERIFY(root.isValid() && other.isValid());
        QSettings settings;
        settings.setValue("plugins/root", root.path()); settings.sync();
        std::unique_ptr<QWidget> panel(createExtensionSettingsPanel(nullptr));
        auto* path = panel->findChild<QLineEdit*>("extensionInstalledRoot");
        QCOMPARE(path->text(), root.path());
        QVERIFY(!panel->findChild<QPushButton*>("extensionInstallModule")->isEnabled());
        QVERIFY(!panel->findChild<QPushButton*>("extensionTogglePlugin")->isEnabled());
        settings.setValue("plugins/root", other.path()); settings.sync();
        panel->findChild<QPushButton*>("extensionRefreshInstalled")->click();
        QCOMPARE(path->text(), other.path());
        QCOMPARE(panel->findChild<QTableWidget*>("extensionInstalledPlugins")->rowCount(), 0);
        QVERIFY(!panel->findChild<QLabel*>("extensionStatus")->text().isEmpty());
        const extensions::AgentSkill sample{"example", QStringLiteral("日志"), "offline instructions", true};
        QCOMPARE(extensions::importAgentSkills(settings, {sample}), 1);
        QVERIFY(!extensions::loadAgentSkills(settings).first().enabled);
        extensions::setAgentSkillEnabled(settings, sample.id, true);
        QVERIFY(extensions::loadAgentSkills(settings).first().enabled);
    }
    void themeSurfacesStayOpaqueAndConsistentAcrossModes() {
        using namespace ffmpegpp::theme;
        const auto restore = qScopeGuard([] { applyDark(*qApp); });
        QVERIFY(!QImage(QStringLiteral(":/ffmpegpp/chevron.xpm")).isNull());
        QSet<QString> styles;
        QSet<QRgb> windows;
        auto rule = [](const QString& style, const QString& selector) {
            const int start = style.indexOf(selector + QStringLiteral(" {"));
            if (start < 0) return QString();
            const int end = style.indexOf(QLatin1Char('}'), start);
            return style.mid(start, end - start);
        };
        auto luminance = [](const QColor& color) {
            auto channel = [](int value) {
                const double v = value / 255.0;
                return v <= 0.03928 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4);
            };
            return 0.2126 * channel(color.red()) + 0.7152 * channel(color.green()) + 0.0722 * channel(color.blue());
        };
        auto contrast = [&luminance](const QColor& a, const QColor& b) {
            const double first = luminance(a);
            const double second = luminance(b);
            return ((std::max)(first, second) + 0.05) / ((std::min)(first, second) + 0.05);
        };
        for (auto mode : {Mode::gray, Mode::black, Mode::light}) {
            apply(*qApp, mode);
            const auto style = qApp->styleSheet();
            QVERIFY(!style.isEmpty());
            QVERIFY(!style.contains(QLatin1Char('@')));
            QVERIFY(!style.contains(QStringLiteral("rgba("), Qt::CaseInsensitive));
            const auto palette = qApp->palette();
            const auto surface = palette.color(QPalette::Base);
            const auto text = palette.color(QPalette::Text);
            const auto accent = palette.color(QPalette::Accent);
            const auto focus = palette.color(QPalette::Link);
            windows.insert(palette.color(QPalette::Window).rgb());
            styles.insert(style);
            QVERIFY2(contrast(text, surface) >= 4.5, qPrintable(modeId(mode)));
            QVERIFY2(contrast(Qt::white, accent) >= 4.5, qPrintable(modeId(mode)));
            QVERIFY2(contrast(focus, surface) >= 3.0, qPrintable(modeId(mode)));
            const auto surfaceRule = rule(style, QStringLiteral("QWidget[role=\"surface\"]"));
            QVERIFY(surfaceRule.contains(QStringLiteral("background: ")));
            QVERIFY(surfaceRule.contains(QStringLiteral("border: 1px solid ")));
            QVERIFY(surfaceRule.contains(QStringLiteral("border-radius: 10px")));
            const auto selectedRule = rule(style, QStringLiteral("QListWidget#main_navigation::item:selected"));
            QVERIFY(selectedRule.contains(QStringLiteral("background: ") + semanticColors(mode).selection.name()));
            QVERIFY(selectedRule.contains(QStringLiteral("border: 1px solid ")));
            QVERIFY(selectedRule.contains(QStringLiteral("border-radius: 10px")));
            QVERIFY(!selectedRule.contains(QStringLiteral("border-left")));
            QVERIFY(rule(style, QStringLiteral("QListWidget#main_navigation::item:focus")).contains(focus.name()));
            const auto buttonRule = rule(style, QStringLiteral("QPushButton, QToolButton"));
            QVERIFY(buttonRule.contains(QStringLiteral("border-radius: 8px")));
            QVERIFY(buttonRule.contains(QStringLiteral("border: 1px solid ")));
            QVERIFY(rule(style, QStringLiteral("QPushButton:focus, QToolButton:focus")).contains(focus.name()));
            QVERIFY(rule(style, QStringLiteral("QSlider:focus")).contains(focus.name()));
            QVERIFY(rule(style, QStringLiteral("QSlider::groove:horizontal")).contains(QStringLiteral("border-radius")));
            QVERIFY(rule(style, QStringLiteral("QSlider::sub-page:horizontal")).contains(accent.name()));
            const auto handle = rule(style, QStringLiteral("QSlider::handle:horizontal"));
            QVERIFY(handle.contains(QStringLiteral("border-radius")));
            QVERIFY(handle.contains(QStringLiteral("border: 1px solid ")));
            QVERIFY(rule(style, QStringLiteral("QSplitter::handle")).isEmpty());
            apply(*qApp, mode);
            QCOMPARE(qApp->styleSheet(), style);
        }
        QCOMPARE(styles.size(), 3);
        QCOMPARE(windows.size(), 3);
    }
    void reducedMotionPreferenceAppliesAndKeepsNavigationInstant() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(3);
        QCoreApplication::processEvents();
        auto* page = window.findChild<QScrollArea*>(QStringLiteral("settings_page"));
        auto* motion = page ? page->findChild<QCheckBox*>(QStringLiteral("settings_reduced_motion")) : nullptr;
        auto* router = window.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        auto* navigation = window.findChild<QListWidget*>(QStringLiteral("main_navigation"));
        QVERIFY(page && motion && router && navigation);
        QVERIFY(!motion->isChecked());
        // The offscreen platform reports UI effects as unavailable even when
        // requested, so the persisted preference and the application property
        // consumed by animations are the observable contract here.
        motion->setChecked(true);
        QVERIFY(QSettings().value(QStringLiteral("ui/reducedMotion")).toBool());
        QVERIFY(qApp->property("ffmpegppReducedMotion").toBool());
        for (const auto effect : {Qt::UI_AnimateMenu, Qt::UI_FadeMenu, Qt::UI_AnimateCombo,
                                  Qt::UI_AnimateTooltip, Qt::UI_FadeTooltip})
            QVERIFY(!QApplication::isEffectEnabled(effect));
        for (int route : {1, 2, 6, 0}) {
            window.navigateTo(route);
            QCOMPARE(router->currentIndex(), route);
            QVERIFY(navigation->currentItem());
            QCOMPARE(navigation->currentItem()->data(Qt::UserRole).toInt(), route);
        }
        window.navigateTo(3);
        QCOMPARE(router->currentIndex(), 3);
        ffmpegpp::app::MainWindow reopened;
        reopened.show();
        QVERIFY(qApp->property("ffmpegppReducedMotion").toBool());
        QCOMPARE(qApp->findChild<QWidget*>(QStringLiteral("settings_reduced_motion")), nullptr);
        reopened.navigateTo(3);
        auto* reopenedMotion = reopened.findChild<QCheckBox*>(QStringLiteral("settings_reduced_motion"));
        QVERIFY(reopenedMotion && reopenedMotion->isChecked());
        auto* reopenedRouter = reopened.findChild<QStackedWidget*>(QStringLiteral("editor_router"));
        reopened.navigateTo(0);
        QCOMPARE(reopenedRouter->currentIndex(), 0);
        motion->setChecked(false);
        QVERIFY(!QSettings().value(QStringLiteral("ui/reducedMotion")).toBool());
        QVERIFY(!qApp->property("ffmpegppReducedMotion").toBool());
    }
};

QTEST_MAIN(SettingsTests)
#include "settings_tests.moc"
