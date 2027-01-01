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
#include "window_bar.h"
#include "motion.h"
#include "maintenance_settings.h"
#include "mcp_settings.h"
#include "settings_search.h"
#include "shell_shortcuts.h"
#include <QKeySequenceEdit>
#include "task_queue.h"
#include "theme.h"
#include "update_settings.h"
#include "workbench_pages.h"

#include <QCheckBox>
#include <QClipboard>
#include <QFileDialog>
#include <QCryptographicHash>
#include <QDialogButtonBox>
#include <QComboBox>
#include <QIcon>
#include <QInputMethodEvent>
#include <QInputDialog>
#include <QLabel>
#include <QLayout>
#include <QLineEdit>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPainter>
#include <QPlainTextEdit>
#include <QProgressBar>
#include <QPushButton>
#include <QMessageBox>
#include <QTcpServer>
#include <QTcpSocket>
#include <QScrollArea>
#include <QScrollBar>
#include <QScreen>
#include <QTimer>
#include <QUuid>
#include <QUrlQuery>
#include <QSettings>
#include <QStackedWidget>
#include <QApplication>
#include <QDataStream>
#include <QColor>
#include "monet_picker.h"
#include "visual_crop.h"
#include "home_search.h"
#include "plugins/plugin_catalog_service.h"
#include "quick_mode.h"
#include <QPalette>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QStatusBar>
#include <QStyleOptionViewItem>
#include <QTableWidget>
#include <QTabWidget>
#include <QToolButton>
#include <QTemporaryDir>
#include <QThreadPool>
#include <QTextDocument>
#include <QtTest>
#include <QtTest/qtestwheel.h>
#include <algorithm>
#include <cmath>
#include <cstring>

using namespace ffmpegpp::app;

namespace {
// Installed before any widget is constructed. No test accesses the OS keyring.
class MemoryCredentials final : public CredentialBackend {
public:
    bool read(const QString&, const QString& account, QString* value, QString*) override {
        if (denyReads) return false;
        *value = entries.value(account);
        return true;
    }
    bool write(const QString&, const QString& account, const QString& value, QString* error) override {
        if (denyWrites) { *error = value; return false; } // Even backend errors must be discarded.
        if (discardWrites) return true;
        entries.insert(account, value);
        return true;
    }
    bool remove(const QString&, const QString& account, QString*) override { entries.remove(account); return true; }
    QHash<QString, QString> entries;
    bool denyWrites = false;
    bool discardWrites = false;
    bool denyReads = false;
};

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
    void setRedirect(const QUrl& target) { setAttribute(QNetworkRequest::RedirectionTargetAttribute, target); }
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
        requests << request;
        const auto index = next;
        const bool available = next < responses.size();
        const int status = statuses.value(next, available ? 200 : 500);
        auto* reply = new FixtureReply(operation, request,
            available ? responses.at(next++) : QByteArray("{}"), status, this);
        if (redirects.contains(index)) reply->setRedirect(redirects.value(index));
        if (!hanging.contains(index)) reply->respond();
        return reply;
    }
    QMap<qsizetype, int> statuses;
    QMap<qsizetype, QUrl> redirects;
    QSet<qsizetype> hanging;
    QList<QByteArray> responses;
    QList<QNetworkRequest> requests;
    QStringList urls;
    qsizetype next = 0;
};

QJsonObject fixtureThemeManifest(QString version = QStringLiteral("1.0.0")) {
    const QJsonObject values{{"theme_preset", "material"}, {"theme_color", "#FF006A61"}, {"theme_color2", "#FFA2E8D3"},
                             {"use_theme_color", true}, {"dark_mode", false}, {"canvas_bg", "white"}};
    const QJsonObject theme{{"kind", "ffmpegpp.theme"}, {"schema_version", 1}, {"id", "jade"},
                            {"name", QJsonObject{{"zh", "青玉"}, {"en", "Jade"}}}, {"values", values}};
    return {{"format_version", 1}, {"id", "org.example.tones"}, {"api_version", 1}, {"app_version", "*"},
            {"Basic_info", QJsonObject{{"Name", "Studio"}, {"Version", version}, {"IsPreview", false}, {"Summary", "Colors"}}},
            {"themes", QJsonArray{theme}}};
}

// A single stored ZIP entry exercises the same import path as a local .fppplugin.
QByteArray fixtureThemePackage(const QJsonObject& manifest) {
    const auto data = QJsonDocument(manifest).toJson(QJsonDocument::Compact);
    const auto name = QByteArrayLiteral("manifest.json");
    const quint32 size = quint32(data.size());
    quint32 crc = 0xffffffffu;
    for (unsigned char byte : data) {
        crc ^= byte;
        for (int bit = 0; bit < 8; ++bit) crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320u : 0u);
    }
    QByteArray bytes;
    QDataStream zip(&bytes, QIODevice::WriteOnly);
    zip.setByteOrder(QDataStream::LittleEndian);
    const auto header = [&] {
        zip << quint16(20) << quint16(0) << quint16(0) << quint32(0) << quint32(~crc)
            << size << size << quint16(name.size()) << quint16(0);
    };
    zip << quint32(0x04034b50);
    header();
    zip.writeRawData(name.constData(), name.size());
    zip.writeRawData(data.constData(), data.size());
    const auto directory = quint32(bytes.size());
    zip << quint32(0x02014b50) << quint16(20);
    header();
    zip << quint16(0) << quint16(0) << quint16(0) << quint32(0) << quint32(0);
    zip.writeRawData(name.constData(), name.size());
    const auto directorySize = quint32(bytes.size()) - directory;
    zip << quint32(0x06054b50) << quint32(0) << quint16(1) << quint16(1) << directorySize << directory << quint16(0);
    return bytes;
}

QJsonObject studioManifest() {
    QFile file(QFINDTESTDATA("../../plugin_sdk/examples/studio-tools/manifest.json"));
    if (!file.open(QFile::ReadOnly)) return {};
    return QJsonDocument::fromJson(file.readAll()).object();
}

QJsonObject fixtureModule() {
    return {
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
}

QJsonObject fixtureDescriptor() {
    return {
        {QStringLiteral("schema_version"), 1}, {QStringLiteral("id"), QStringLiteral("org.example.fixture")},
        {QStringLiteral("name"), QStringLiteral("Fixture source")}, {QStringLiteral("description"), QStringLiteral("Test source")},
        {QStringLiteral("homepage"), QStringLiteral("https://fixture.invalid")},
        {QStringLiteral("modules"), QStringLiteral("modules.json")}
    };
}

QJsonObject fixtureIndex(const QJsonObject& module) {
    return {
        {QStringLiteral("schema_version"), 1}, {QStringLiteral("repository"), QStringLiteral("org.example.fixture")},
        {QStringLiteral("modules"), QJsonArray{module}}
    };
}

extensions::MarketPreferences prepareMarketplace(QSettings& settings, FixtureNetwork& network) {
    using namespace ffmpegpp::app::extensions;
    const auto module = fixtureModule();
    const auto descriptor = fixtureDescriptor();
    const auto index = fixtureIndex(module);
    MarketPreferences prefs;
    prefs.unchecked.insert(prefs.sources.first().key());
    prefs.sources << RepositorySource::parse(QStringLiteral("https://fixture.invalid/repo.json"))
                  << RepositorySource::parse(QStringLiteral("https://mirror.invalid/repo.json"));
    prefs.names.insert(prefs.sources.at(1).key(), QStringLiteral("音频工具"));
    prefs.names.insert(prefs.sources.at(2).key(), QStringLiteral("社区插件"));
    saveMarketPreferences(settings, prefs);
    const QStringList names{QStringLiteral("音量增益"), QStringLiteral("响度标准化"), QStringLiteral("分轨导出"),
        QStringLiteral("字幕时间轴"), QStringLiteral("封面提取"), QStringLiteral("画幅裁剪")};
    const QStringList descriptions{QStringLiteral("精确调整音轨的分贝增益。"), QStringLiteral("统一不同片段的播放响度。"), QStringLiteral("将所选声道分别导出为音频文件。"),
        QStringLiteral("根据偏移量批量调整字幕时间。"), QStringLiteral("从视频中提取指定帧作为封面。"), QStringLiteral("选择输出比例，裁去多余边缘。")};
    for (int source = 0; source < 2; ++source) {
        QJsonArray modules;
        for (int i = source * 3; i < source * 3 + 3; ++i) {
            auto item = module;
            item["id"] = QStringLiteral("org.example.module%1").arg(i % 3);
            item["name"] = names.at(i);
            item["summary"] = descriptions.at(i);
            item["version"] = QStringLiteral("1.%1.0").arg(i);
            item["app_version"] = QStringLiteral(">=5.%1.0").arg(i);
            if (i == 0) item["tags"] = QJsonArray{"gain"};
            if (i == 4) item["author"] = QJsonObject{{"name", "Poster Lab"}};
            if (i == 5) item["api_version"] = 2;
            modules.append(item);
        }
        auto data = index;
        data["modules"] = modules;
        network.responses << QJsonDocument(descriptor).toJson() << QJsonDocument(data).toJson();
    }
    return prefs;
}

void capture(QWidget& window, const QString& name, QWidget* popup = nullptr, QString directory = {}) {
    if (directory.isEmpty()) {
        const QString base = qEnvironmentVariable("FFMPEGPP_RESUME_ARTIFACTS");
        if (base.isEmpty()) return;
        directory = QDir(base).filePath("settings");
    }
    QVERIFY(QDir().mkpath(directory));
    auto image = window.grab();
    if (popup) {
        // Menus and combo lists have their own native windows, even offscreen.
        QVERIFY(popup->isVisible());
        QPainter painter(&image);
        painter.drawPixmap(window.mapFromGlobal(popup->mapToGlobal(QPoint())), popup->grab());
    }
    QVERIFY(image.save(QDir(directory).filePath(name + ".png")));
}

void fits(QPushButton* button) {
    QVERIFY(button && button->isVisible());
    QVERIFY2(button->width() >= button->minimumSizeHint().width(), qPrintable(button->objectName()));
    QVERIFY(button->parentWidget()->rect().contains(button->geometry()));
    for (auto* sibling : button->parentWidget()->findChildren<QPushButton*>(QString(), Qt::FindDirectChildrenOnly))
        if (sibling != button && sibling->isVisible()) QVERIFY(!sibling->geometry().intersects(button->geometry()));
}

void checkCaptionGeometry(QWidget* window, int expectedHeight) {
    auto* caption = window->findChild<WindowBar*>(QString(), Qt::FindDirectChildrenOnly);
    QVERIFY(caption && caption->isVisible());
    QCOMPARE(caption->height(), expectedHeight);
    QCOMPARE(caption->width(), window->width());
    QVERIFY(caption->height() >= caption->fontMetrics().height() + 4);
    auto* close = caption->findChild<QToolButton*>("window_close");
    QVERIFY(close && close->isVisible());
    QCOMPARE(close->height(), caption->height());
    const auto buttonRect = QRect(close->mapTo(caption, QPoint()), close->size());
    QCOMPARE(buttonRect.top(), 0);
    QCOMPARE(buttonRect.bottom(), caption->height() - 1);
    QCOMPARE(buttonRect.right(), caption->width() - 1);
    QCOMPARE(buttonRect.center().y(), caption->rect().center().y());
    QVERIFY(close->height() >= close->iconSize().height() + 8);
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
    void standardDialogButtonsAreLocalizedAndDecorated() {
        const QList<QPair<QDialogButtonBox::StandardButton, QString>> expected{
            {QDialogButtonBox::Ok, "确定"}, {QDialogButtonBox::Save, "保存"}, {QDialogButtonBox::SaveAll, "全部保存"},
            {QDialogButtonBox::Open, "打开"}, {QDialogButtonBox::Yes, "是"}, {QDialogButtonBox::YesToAll, "全部选是"},
            {QDialogButtonBox::No, "否"}, {QDialogButtonBox::NoToAll, "全部选否"}, {QDialogButtonBox::Abort, "中止"},
            {QDialogButtonBox::Retry, "重试"}, {QDialogButtonBox::Ignore, "忽略"}, {QDialogButtonBox::Close, "关闭"},
            {QDialogButtonBox::Cancel, "取消"}, {QDialogButtonBox::Discard, "放弃"}, {QDialogButtonBox::Help, "帮助"},
            {QDialogButtonBox::Apply, "应用"}, {QDialogButtonBox::Reset, "重置"}, {QDialogButtonBox::RestoreDefaults, "恢复默认"}};
        for (const auto& item : expected) {
            QDialog dialog;
            auto* layout = new QVBoxLayout(&dialog);
            auto* box = new QDialogButtonBox(item.first, &dialog);
            layout->addWidget(box);
            dialog.show();
            QCoreApplication::processEvents();
            auto text = box->button(item.first)->text();
            text.remove('&');
            QCOMPARE(text, item.second);
            QVERIFY(box->button(item.first)->icon().isNull());
            QVERIFY(dialog.windowFlags().testFlag(Qt::FramelessWindowHint));
            auto* caption = dialog.findChild<WindowBar*>();
            QVERIFY(caption);
            QCOMPARE(caption->height(), WindowBar::dialogHeight);
            QCOMPARE(WindowBar::dialogHeight, 26);
            checkCaptionGeometry(&dialog, 26);
            QCOMPARE(dialog.layout()->menuBar(), caption);
            const int original = dialog.property("ffmpegpp.originalWidth").toInt();
            QVERIFY(original > 0);
            QTRY_COMPARE(dialog.width(), qMin(qRound(original * 1.5), dialog.screen()->availableGeometry().width() - 32));
            const auto widened = dialog.size();
            dialog.hide(); dialog.show();
            QCOMPARE(dialog.size(), widened);
            if (item.first == QDialogButtonBox::Close) capture(dialog, "standard-close-zh");
        }
        QVERIFY(applyApplicationLanguage("en"));
        QDialog dialog;
        auto* layout = new QVBoxLayout(&dialog);
        auto* box = new QDialogButtonBox(QDialogButtonBox::Close | QDialogButtonBox::Save | QDialogButtonBox::Cancel, &dialog);
        layout->addWidget(box);
        dialog.show();
        QCoreApplication::processEvents();
        QVERIFY(box->button(QDialogButtonBox::Close)->text().contains("Close"));
        QVERIFY(applyApplicationLanguage("zh"));
        QCoreApplication::processEvents();
        QCOMPARE(box->button(QDialogButtonBox::Close)->text().remove('&'), QStringLiteral("关闭"));
        capture(dialog, "standard-buttons-zh");
    }
    void auxiliaryWindowsWidenExactlyOnce_data() {
        QTest::addColumn<QString>("kind");
        for (const auto& kind : {"message", "input", "file", "fixed-layout", "late-layout", "widget-dialog", "settings"})
            QTest::newRow(kind) << QString::fromLatin1(kind);
    }
    void auxiliaryWindowsWidenExactlyOnce() {
        QFETCH(QString, kind);
        std::unique_ptr<QWidget> window;
        if (kind == "message") {
            auto* message = new QMessageBox(QMessageBox::Question, QStringLiteral("删除任务？"),
                QStringLiteral("仅删除队列记录，不会删除源文件。"), QMessageBox::Yes | QMessageBox::Cancel);
            message->setDetailedText(QStringLiteral("保留原始文件和已完成的输出。"));
            window.reset(message);
        } else if (kind == "input") {
            auto* input = new QInputDialog;
            input->setWindowTitle(QStringLiteral("新建配置"));
            input->setLabelText(QStringLiteral("配置名称"));
            window.reset(input);
        } else if (kind == "file") {
            auto* file = new QFileDialog;
            file->setOption(QFileDialog::DontUseNativeDialog);
            file->setWindowTitle(QStringLiteral("导入配置"));
            window.reset(file);
        } else if (kind == "settings") {
            auto* settings = new QMainWindow;
            settings->setWindowTitle(QStringLiteral("设置"));
            settings->resize(480, 380);
            settings->setCentralWidget(new QLabel(QStringLiteral("设置内容"), settings));
            new WindowBar(settings, WindowBar::Mode::Settings);
            window.reset(settings);
        } else {
            window.reset(kind == "widget-dialog" ? new QWidget(nullptr, Qt::Dialog) : new QDialog);
            window->setWindowTitle(QStringLiteral("节点参数"));
            if (kind == "late-layout") window->ensurePolished();
            auto* layout = new QVBoxLayout(window.get());
            layout->addWidget(new QLabel(QStringLiteral("参数与选项"), window.get()));
            layout->addWidget(new QDialogButtonBox(QDialogButtonBox::Close, window.get()));
            if (kind == "fixed-layout") layout->setSizeConstraint(QLayout::SetFixedSize);
            else window->resize(420, 240);
        }
        window->show();
        QTRY_VERIFY(window->isVisible());
        QTRY_VERIFY(window->property("ffmpegpp.originalWidth").toInt() > 0);
        const int original = window->property("ffmpegpp.originalWidth").toInt();
        const auto area = window->screen()->availableGeometry().adjusted(16, 16, -16, -16);
        QTRY_COMPARE(window->width(), qMin(qRound(original * 1.5), area.width()));
        auto* caption = window->findChild<WindowBar*>(QString(), Qt::FindDirectChildrenOnly);
        QVERIFY(caption);
        QCOMPARE(caption->width(), window->width());
        checkCaptionGeometry(window.get(), kind == "settings" ? 34 : 26);
        const auto widened = window->size();
        window->hide(); window->show();
        QTRY_COMPARE(window->size(), widened);
        checkCaptionGeometry(window.get(), kind == "settings" ? 34 : 26);
        if (auto* message = qobject_cast<QMessageBox*>(window.get())) {
            for (auto* button : message->buttons()) {
                if (message->buttonRole(button) != QMessageBox::ActionRole) continue;
                button->click();
                QTRY_VERIFY(message->height() > widened.height());
                QTRY_COMPARE(message->width(), widened.width());
                button->click();
                QTRY_COMPARE(message->size(), widened);
            }
        }
        capture(*window, "auxiliary-" + kind);
    }
    void auxiliaryWindowSizingPreservesWorkspaceAndManualResize() {
        QMainWindow workspace;
        workspace.resize(480, 320);
        auto* bar = new WindowBar(&workspace);
        workspace.show();
        QTest::qWait(10);
        QCOMPARE(workspace.size(), QSize(480, 320));
        QCOMPARE(bar->height(), WindowBar::workspaceHeight);
        QVERIFY(!workspace.property("ffmpegpp.widened").toBool());
        QDialog dialog;
        auto* layout = new QVBoxLayout(&dialog);
        layout->addWidget(new QLabel(QStringLiteral("可调整窗口大小"), &dialog));
        dialog.resize(360, 240);
        dialog.show();
        QTRY_VERIFY(dialog.property("ffmpegpp.widened").toBool());
        dialog.resize(dialog.width() - 40, dialog.height() + 25);
        const auto changed = dialog.size();
        dialog.hide(); dialog.show();
        QTest::qWait(10);
        QCOMPARE(dialog.size(), changed);
    }
    void applicationAuxiliaryWindowsUseSharedSizing() {
        MainWindow window;
        window.show();
        window.openSettingsWindow("general");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings);
        QTRY_VERIFY(settings->property("ffmpegpp.widened").toBool());
        const auto check = [](QWidget* child) {
            const int original = child->property("ffmpegpp.originalWidth").toInt();
            QVERIFY(original > 0);
            const auto area = child->screen()->availableGeometry().adjusted(16, 16, -16, -16);
            QTRY_COMPARE(child->width(), qMin(qRound(original * 1.5), area.width()));
            auto* caption = child->findChild<WindowBar*>(QString(), Qt::FindDirectChildrenOnly);
            QVERIFY(caption);
            QCOMPARE(caption->width(), child->width());
        };
        check(settings);
        checkCaptionGeometry(settings, 34);
        capture(*settings, "application-settings-wide");
        settings->hide();
        auto* version = window.findChild<QAction*>("shell_version");
        QVERIFY(version);
        version->trigger();
        auto* dialog = window.findChild<QDialog*>("version_window");
        QVERIFY(dialog);
        QTRY_VERIFY(dialog->property("ffmpegpp.widened").toBool());
        check(dialog);
        checkCaptionGeometry(dialog, 26);
        capture(*dialog, "application-version-wide");
    }
    void auxiliaryWindowImmediateResizeIsPreserved_data() {
        QTest::addColumn<QString>("kind");
        for (const auto& kind : {"dialog", "widget-dialog", "settings"})
            QTest::newRow(kind) << QString::fromLatin1(kind);
    }
    void auxiliaryWindowImmediateResizeIsPreserved() {
        QFETCH(QString, kind);
        std::unique_ptr<QWidget> window;
        if (kind == "settings") {
            auto* settings = new QMainWindow;
            settings->setCentralWidget(new QLabel(QStringLiteral("设置内容"), settings));
            new WindowBar(settings, WindowBar::Mode::Settings);
            window.reset(settings);
        } else {
            window.reset(kind == "dialog" ? new QDialog : new QWidget(nullptr, Qt::Dialog));
            auto* layout = new QVBoxLayout(window.get());
            layout->addWidget(new QLabel(QStringLiteral("设置内容"), window.get()));
        }
        window->resize(420, 280);
        window->show();
        // Deliberately do not process events between showing and resizing.
        window->resize(600, 360);
        QCoreApplication::processEvents();
        QCOMPARE(window->size(), QSize(600, 360));
        QVERIFY(window->property("ffmpegpp.widened").toBool());
        QTest::qWait(10);
        QCOMPARE(window->size(), QSize(600, 360));
    }
    void auxiliaryWindowsHaveStableLifecycle_data() {
        QTest::addColumn<QString>("kind");
        for (const auto& kind : {"dialog", "late-layout", "fixed-layout", "fixed-width", "message", "message-long", "message-url", "input", "file"})
            QTest::newRow(kind) << QString::fromLatin1(kind);
    }
    void auxiliaryWindowsHaveStableLifecycle() {
        QFETCH(QString, kind);
        std::unique_ptr<QDialog> window;
        if (kind.startsWith("message")) {
            const auto text = kind == "message-long"
                ? QStringLiteral("保留源文件与处理结果，只移除选中的队列记录。").repeated(16)
                : kind == "message-url"
                ? QStringLiteral("https://example.invalid/") + QString(900, QLatin1Char('x'))
                : QStringLiteral("保留源文件与处理结果。");
            auto* message = new QMessageBox(QMessageBox::Question, QStringLiteral("删除任务？"), text,
                                           QMessageBox::Yes | QMessageBox::Cancel);
            message->setDetailedText(QStringLiteral("仅移除队列记录。"));
            window.reset(message);
        } else if (kind == "input") {
            auto* input = new QInputDialog;
            input->setLabelText(QStringLiteral("配置名称"));
            window.reset(input);
        } else if (kind == "file") {
            auto* file = new QFileDialog;
            file->setOption(QFileDialog::DontUseNativeDialog);
            window.reset(file);
        } else {
            window = std::make_unique<QDialog>();
            if (kind == "late-layout") window->ensurePolished();
            auto* layout = new QVBoxLayout(window.get());
            layout->addWidget(new QLabel(QStringLiteral("窗口内容"), window.get()));
            layout->addWidget(new QDialogButtonBox(QDialogButtonBox::Close, window.get()));
            if (kind == "fixed-layout") layout->setSizeConstraint(QLayout::SetFixedSize);
            else window->resize(420, 240);
            if (kind == "fixed-width") window->setFixedWidth(420);
        }
        struct Lifecycle final : QObject {
            QWidget* target = nullptr;
            int shows = 0, hides = 0, resizes = 0, paints = 0, layoutRequests = 0, resizesAfterPaint = 0;
            QSize firstPaintSize;
            bool eventFilter(QObject* watched, QEvent* event) override {
                if (watched != target) return false;
                switch (event->type()) {
                case QEvent::Show: ++shows; break;
                case QEvent::Hide: ++hides; break;
                case QEvent::Resize:
                    ++resizes;
                    if (!firstPaintSize.isEmpty()) ++resizesAfterPaint;
                    break;
                case QEvent::Paint:
                    ++paints;
                    if (firstPaintSize.isEmpty()) firstPaintSize = target->size();
                    break;
                case QEvent::LayoutRequest: ++layoutRequests; break;
                default: break;
                }
                return false;
            }
        } lifecycle;
        lifecycle.target = window.get();
        qApp->installEventFilter(&lifecycle);
        window->show();
        QTest::qWait(250);
        qInfo() << kind << "shows" << lifecycle.shows << "hides" << lifecycle.hides
                << "resizes" << lifecycle.resizes << "paints" << lifecycle.paints
                << "layouts" << lifecycle.layoutRequests;
        QCOMPARE(lifecycle.shows, 1);
        QCOMPARE(lifecycle.hides, 0);
        const auto stableSize = window->size();
        if (kind == "message-url") {
            auto* body = window->findChild<QLabel*>(QStringLiteral("qt_msgbox_label"));
            QVERIFY(body);
            const auto documents = body->findChildren<QTextDocument*>();
            QVERIFY(!documents.isEmpty());
            for (auto* document : documents) {
                QVERIFY(document->size().width() <= body->width() + 1);
                QVERIFY(document->size().height() <= body->height() + 1);
            }
        }
        const int original = window->property("ffmpegpp.originalWidth").toInt();
        QVERIFY(original > 0);
        const int requested = qMin(qRound(original * 1.5), window->screen()->availableGeometry().width() - 32);
        if (qobject_cast<QMessageBox*>(window.get())) {
            // Long text can meet QMessageBox's own screen-dependent cap.
            QVERIFY(stableSize.width() >= qMin(original, requested));
            QVERIFY(stableSize.width() <= qMax(requested, qMin(original, window->screen()->availableGeometry().width())));
            QVERIFY(window->screen()->availableGeometry().contains(window->geometry()));
        } else QCOMPARE(stableSize.width(), requested);
        QCOMPARE(lifecycle.firstPaintSize, stableSize);
        QCOMPARE(lifecycle.resizesAfterPaint, 0);
        lifecycle.resizes = lifecycle.paints = lifecycle.layoutRequests = 0;
        QTest::qWait(250);
        QCOMPARE(window->size(), stableSize);
        QCOMPARE(lifecycle.resizes, 0);
        QCOMPARE(lifecycle.layoutRequests, 0);
        QVERIFY(lifecycle.paints <= 1);
        if (auto* message = qobject_cast<QMessageBox*>(window.get())) {
            QAbstractButton* details = nullptr;
            for (auto* button : message->buttons())
                if (message->buttonRole(button) == QMessageBox::ActionRole) { details = button; break; }
            QVERIFY(details);
            for (int cycle = 0; cycle < 4; ++cycle) {
                details->click();
                QTest::qWait(50);
                QCOMPARE(window->width(), stableSize.width());
                QCOMPARE(window->height() > stableSize.height(), cycle % 2 == 0);
                lifecycle.resizes = lifecycle.layoutRequests = lifecycle.paints = 0;
                QTest::qWait(100);
                QCOMPARE(lifecycle.resizes, 0);
                QCOMPARE(lifecycle.layoutRequests, 0);
                QCOMPARE(lifecycle.paints, 0);
            }
        }
        window->hide();
        lifecycle.shows = lifecycle.hides = 0;
        window->show();
        QTest::qWait(100);
        QCOMPARE(lifecycle.shows, 1);
        QCOMPARE(lifecycle.hides, 0);
        QCOMPARE(window->size(), stableSize);
        if (qobject_cast<QMessageBox*>(window.get()))
            QCOMPARE(window->findChildren<QWidget*>(QStringLiteral("dialog_width_constraint"), Qt::FindDirectChildrenOnly).size(), 1);
        capture(*window, "stable-" + kind);
    }
    void settingsSwitchingKeepsAnimationBounded() {
        MainWindow window;
        window.show();
        window.openSettingsWindow("general");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        auto* section = settings->findChild<QComboBox*>("settings_section");
        auto* page = settings->findChild<QScrollArea*>("settings_page");
        auto* sidebar = settings->findChild<QWidget*>("settings_sidebar");
        QVERIFY(section && page && sidebar);
        QTRY_VERIFY(settings->isVisible());
        QList<qint64> timings;
        for (int repeat = 0; repeat < 24; ++repeat) {
            QElapsedTimer elapsed;
            elapsed.start();
            section->setCurrentIndex(1 + repeat % (section->count() - 1));
            QCoreApplication::processEvents();
            page->viewport()->grab();
            timings.append(elapsed.nsecsElapsed() / 1000);
            QVERIFY(page->viewport()->findChildren<ffmpegpp::theme::Motion*>("entrance").size() <= 1);
        }
        std::sort(timings.begin(), timings.end());
        qInfo() << "Settings switch microseconds median=" << timings.at(timings.size() / 2)
                << "p95=" << timings.at(timings.size() * 95 / 100);
        QTRY_VERIFY(!page->viewport()->graphicsEffect());
        capture(*settings, "settings-switch-final");
    }

    void captionSearchPromptsFollowWidthAndLanguage() {
        QVERIFY(applyApplicationLanguage("en"));
        const auto restore = qScopeGuard([] { applyApplicationLanguage("zh"); });
        MainWindow window;
        window.resize(760, 500);
        window.show();
        auto* home = window.menuBar()->findChild<QLineEdit*>("home_search");
        QVERIFY(home);
        QTRY_VERIFY(home->isVisible());
        QTRY_COMPARE(home->placeholderText(), QStringLiteral("Search"));
        QCOMPARE(home->accessibleName(), QStringLiteral("Search tasks, graphs, logs and settings"));
        QVERIFY(home->toolTip().contains("Tab"));

        window.navigateTo(3);
        auto* settings = window.menuBar()->findChild<QLineEdit*>("settings_search");
        QVERIFY(settings);
        QTRY_VERIFY(settings->isVisible());
        QTRY_COMPARE(settings->placeholderText(), QStringLiteral("Search"));
        QCOMPARE(settings->accessibleName(), QStringLiteral("Search settings"));
        QVERIFY(settings->toolTip().contains("keywords"));
        QTest::qWait(250); // Capture after the settings page entrance.
        capture(window, "settings-caption-en-760");
        settings->setText("editor");
        QVERIFY(applyApplicationLanguage("zh"));
        QTRY_COMPARE(settings->placeholderText(), QStringLiteral("搜索设置…"));
        QVERIFY(applyApplicationLanguage("en"));
        QTRY_COMPARE(settings->placeholderText(), QStringLiteral("Search"));
        window.resize(1180, 720);
        QTRY_COMPARE(settings->placeholderText(), QStringLiteral("Search settings…"));
        QCOMPARE(settings->text(), QStringLiteral("editor"));
        window.navigateTo(7);
        QTRY_VERIFY(home->isVisible());
        QTRY_COMPARE(home->placeholderText(), home->accessibleName());
    }

    void settingsCaptionSearchIsScopedAndStable() {
        MainWindow window;
        window.show();
        window.openSettingsWindow("all");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings);
        auto* search = settings->findChild<QLineEdit*>("settings_search");
        auto* sidebar = settings->findChild<QWidget*>("settings_sidebar");
        auto* collapse = settings->findChild<QPushButton*>("settings_sidebar_collapse");
        QVERIFY(search && sidebar && collapse);
        QTRY_VERIFY(search->isVisible());
        QCOMPARE(search->parentWidget(), settings->menuBar());
        QVERIFY(!qobject_cast<HomeSearch*>(search));
        QVERIFY(sidebar->isAncestorOf(collapse));
        search->setText("/plugin update");
        QTest::keyClick(search, Qt::Key_Return);
        QVERIFY(settings->isVisible());
        QVERIFY(!window.findChild<QWidget*>("extension_page"));
        search->setText("界面");
        collapse->click();
        QCOMPARE(search->text(), QStringLiteral("界面"));
        QTRY_COMPARE(sidebar->width(), sidebar->property("collapsed").toBool() ? 72 : 224);
        QTest::qWait(250);
        capture(*settings, "settings-caption-search-zh");
        search->clear();
        collapse->click();
        settings->resize(640, 480);
        QTest::qWait(250);
        QVERIFY(search->isVisible());
        QVERIFY(settings->menuBar()->rect().contains(search->geometry()));
        capture(*settings, "settings-caption-search-640");
    }
    void settingsSidebarToggleStaysInsideTopRow() {
        MainWindow window;
        window.show();
        window.openSettingsWindow("general");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        // This case exercises expanded navigation. The initial window may
        // correctly collapse it when bounded to a small offscreen display.
        settings->resize(1180, 760);
        auto* sidebar = settings->findChild<QWidget*>("settings_sidebar");
        auto* toggle = sidebar->findChild<QPushButton*>("settings_sidebar_collapse");
        auto* categories = sidebar->findChild<QListWidget*>("settings_categories");
        QVERIFY(toggle && categories);
        QTRY_COMPARE(sidebar->width(), 224);
        QVERIFY(toggle->mapTo(sidebar, toggle->rect().bottomLeft()).y() < categories->mapTo(sidebar, QPoint()).y());
        QVERIFY(sidebar->rect().contains(QRect(toggle->mapTo(sidebar, QPoint()), toggle->size())));
        QCOMPARE(toggle->text(), QStringLiteral("收起侧边栏"));
        QVERIFY(!toggle->icon().isNull());
        QCOMPARE(toggle->iconSize(), categories->iconSize());
        QCOMPARE(toggle->height(), categories->item(0)->sizeHint().height());
        QTest::mouseClick(categories->viewport(), Qt::LeftButton, Qt::NoModifier, categories->visualItemRect(categories->currentItem()).center());
        QVERIFY(!categories->property("keyboardFocus").toBool());
        QTest::keyClick(categories, Qt::Key_Down);
        QVERIFY(categories->property("keyboardFocus").toBool());
        QTest::keyClick(categories, Qt::Key_Up);
        QTest::mouseClick(categories->viewport(), Qt::LeftButton, Qt::NoModifier, categories->visualItemRect(categories->currentItem()).center());
        QVERIFY(!categories->property("keyboardFocus").toBool());
        const int gap = categories->mapTo(sidebar, QPoint()).y() - toggle->mapTo(sidebar, toggle->rect().bottomLeft()).y() - 1;
        QVERIFY(gap >= 0 && gap <= 6);
        capture(*settings, "settings-sidebar-expanded");
        toggle->click();
        auto* widthAnimation = sidebar->findChild<ffmpegpp::theme::Motion*>("sidebar_width", Qt::FindDirectChildrenOnly);
        QVERIFY(widthAnimation && widthAnimation->state() == QAbstractAnimation::Running);
        widthAnimation->setCurrentTime(widthAnimation->duration() / 3);
        QCoreApplication::processEvents();
        QCOMPARE(widthAnimation->state(), QAbstractAnimation::Running);
        QTRY_COMPARE(sidebar->width(), 72);
        QVERIFY(toggle->isVisible() && toggle->text().isEmpty());
        QVERIFY(!toggle->icon().isNull());
        QCOMPARE(toggle->accessibleName(), QStringLiteral("展开侧边栏"));
        capture(*settings, "settings-sidebar-collapsed");
        toggle->setFocus();
        QTest::keyClick(toggle, Qt::Key_Space);
        QCOMPARE(widthAnimation->state(), QAbstractAnimation::Running);
        widthAnimation->setCurrentTime(widthAnimation->duration() / 3);
        QCoreApplication::processEvents();
        QCOMPARE(widthAnimation->state(), QAbstractAnimation::Running);
        QTRY_COMPARE(sidebar->width(), 224);
        QVERIFY(!sidebar->property("collapsed").toBool());
        settings->resize(640, 480);
        QTRY_COMPARE(sidebar->width(), 72);
        QVERIFY(toggle->isVisible());
        QVERIFY(sidebar->rect().contains(QRect(toggle->mapTo(sidebar, QPoint()), toggle->size())));
        QVERIFY(applyApplicationLanguage("en"));
        QTRY_COMPARE(toggle->accessibleName(), QStringLiteral("Expand sidebar"));
        QVERIFY(applyApplicationLanguage("zh"));
    }
    void settingsCardsHaveExternalHeadings() {
        MainWindow window;
        window.show();
        window.openSettingsWindow("all");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings);
        int count = 0;
        for (auto* section : settings->findChildren<QWidget*>()) {
            if (!section->property("settingsCard").toBool()) continue;
            ++count;
            auto* body = section->findChild<QFrame*>("settings_card_body", Qt::FindDirectChildrenOnly);
            QVERIFY2(body, qPrintable(section->objectName()));
            auto* layout = qobject_cast<QVBoxLayout*>(section->layout());
            QVERIFY(layout && layout->count() == 2);
            auto* title = qobject_cast<QLabel*>(layout->itemAt(0)->widget());
            QVERIFY(title && title->property("settingsCardTitle").toBool());
            QCOMPARE(title->parentWidget(), section);
            QCOMPARE(layout->itemAt(1)->widget(), body);
            QCOMPARE(body->property("role").toString(), QStringLiteral("surface"));
            QVERIFY(section->property("role").toString().isEmpty());
            QVERIFY2(title->geometry().bottom() < body->y(), qPrintable(section->objectName()));
        }
        QVERIFY(count >= 20);
        QVERIFY(!settings->findChild<QLabel*>("page_description"));
        auto* appearance = settings->findChild<QWidget*>("settings_appearance_panel");
        QVERIFY(!appearance->findChild<QLabel*>("panel_description"));
        QVERIFY(settings->findChild<QLabel*>("settings_plugins_root_note"));
        capture(*settings, "settings-card-headings");
        auto* section = settings->findChild<QComboBox*>("settings_section");
        section->setCurrentIndex(section->findData("general"));
        auto* interfaceTheme = settings->findChild<QComboBox*>("settings_interface_theme");
        auto* pureBlack = settings->findChild<QCheckBox*>("settings_pure_black_background");
        auto* page = settings->findChild<QScrollArea*>("settings_page");
        QVERIFY(interfaceTheme && pureBlack && page);
        QTest::mouseMove(settings->menuBar(), QPoint(160, settings->menuBar()->height() / 2));
        for (auto mode : {ffmpegpp::theme::Mode::light, ffmpegpp::theme::Mode::gray}) {
            interfaceTheme->setCurrentIndex(interfaceTheme->findData(ffmpegpp::theme::modeId(mode)));
            QCoreApplication::processEvents();
            QCOMPARE(ffmpegpp::theme::savedMode(), mode);
            QCOMPARE(pureBlack->parentWidget()->isVisible(), mode != ffmpegpp::theme::Mode::light);
            QTRY_VERIFY(!page->viewport()->graphicsEffect());
            capture(*settings, "settings-cards-" + ffmpegpp::theme::modeId(mode));
        }
    }
    void visibleTextKeepsItsLayoutHeight_data() {
        QTest::addColumn<QString>("language");
        QTest::addColumn<int>("width");
        QTest::addColumn<int>("pointSize");
        for (const auto& language : {QStringLiteral("zh"), QStringLiteral("en")})
            for (int width : {640, 880, 1180})
                for (int size : {11, 18})
                    QTest::newRow(qPrintable(language + QStringLiteral("-%1-%2pt").arg(width).arg(size))) << language << width << size;
    }
    void visibleTextKeepsItsLayoutHeight() {
        QFETCH(QString, language);
        QFETCH(int, width);
        QFETCH(int, pointSize);
        const auto originalFont = qApp->font();
        const auto restore = qScopeGuard([originalFont] { qApp->setFont(originalFont); (void)applyApplicationLanguage("zh"); });
        auto font = originalFont;
        font.setPointSize(pointSize);
        qApp->setFont(font);
        QVERIFY(applyApplicationLanguage(language));
        FixtureNetwork network;
        MainWindow window(nullptr, &network);
        window.setPluginsEnabled(true);
        window.resize(qMax(760, width), 760);
        window.show();
        window.openSettingsWindow("all");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        settings->resize(width, 680);
        if (auto* advanced = settings->findChild<QToolButton*>("ai_advanced_toggle"); advanced && !advanced->isChecked()) advanced->click();
        QTest::qWait(30);
        auto* page = settings->findChild<QScrollArea*>("settings_page");
        QVERIFY(page);
        if (page->widget()->width() > page->viewport()->width()) {
            for (auto* child : page->findChildren<QWidget*>())
                if (child->isVisible() && child->minimumSizeHint().width() > page->viewport()->width() - 88)
                    qWarning().noquote() << child->metaObject()->className() << child->objectName() << child->minimumSizeHint()
                                         << (qobject_cast<QAbstractButton*>(child) ? qobject_cast<QAbstractButton*>(child)->text() : QString());
        }
        QTRY_VERIFY2_WITH_TIMEOUT(page->widget()->width() <= page->viewport()->width(),
                 qPrintable(QStringLiteral("Settings content %1 exceeds viewport %2").arg(page->widget()->width()).arg(page->viewport()->width())), 1000);
        auto* sidebar = settings->findChild<QWidget*>("settings_sidebar");
        auto* categories = sidebar->findChild<QListWidget*>("settings_categories");
        if (!sidebar->property("collapsed").toBool())
            for (int row = 0; row < categories->count(); ++row) {
                const auto* entry = categories->item(row);
                QStyleOptionViewItem item;
                item.initFrom(categories);
                item.rect = categories->visualItemRect(entry);
                item.text = entry->text();
                item.icon = entry->icon();
                item.decorationSize = categories->iconSize();
                item.features = QStyleOptionViewItem::HasDisplay | QStyleOptionViewItem::HasDecoration;
                item.font = categories->font();
                if (entry->isSelected()) item.font.setWeight(QFont::DemiBold);
                item.fontMetrics = QFontMetrics(item.font);
                auto area = categories->style()->subElementRect(QStyle::SE_ItemViewItemText, &item, categories);
                const int margin = categories->style()->pixelMetric(QStyle::PM_FocusFrameHMargin, &item, categories) + 1;
                area.adjust(margin, 0, -margin, 0);
                QVERIFY2(area.width() >= item.fontMetrics.horizontalAdvance(item.text), qPrintable(item.text));
                QVERIFY2(area.height() >= item.fontMetrics.height(), qPrintable(item.text));
            }
        const auto verifyLabels = [](QWidget* page) {
            for (auto* label : page->findChildren<QLabel*>()) {
                if (!label->isVisible() || !label->wordWrap() || label->text().trimmed().isEmpty()) continue;
                const auto detail = QStringLiteral("%1 (%2), actual %3x%4, required height %5, text %6")
                    .arg(label->objectName(), label->parentWidget()->objectName()).arg(label->width()).arg(label->height())
                    .arg(label->heightForWidth(label->width())).arg(label->text().left(80));
                QVERIFY2(label->sizePolicy().hasHeightForWidth(), qPrintable(detail));
                QTRY_VERIFY2_WITH_TIMEOUT(label->height() >= label->heightForWidth(label->width()), qPrintable(detail), 1000);
            }
            for (auto* check : page->findChildren<QCheckBox*>()) {
                if (!check->isVisible() || check->text().isEmpty() || !check->hasHeightForWidth()) continue;
                QTRY_VERIFY2_WITH_TIMEOUT(check->height() >= check->heightForWidth(check->width()),
                    qPrintable(QStringLiteral("%1 %2x%3 needs %4").arg(check->objectName()).arg(check->width()).arg(check->height()).arg(check->heightForWidth(check->width()))), 1000);
            }
        };
        verifyLabels(settings);
        for (int route : {0, 1, 2, 4, 5, 6, 7}) {
            window.navigateTo(route);
            QCoreApplication::processEvents();
            verifyLabels(&window);
        }
        if (width == 640 && pointSize == 18) capture(*settings, "settings-narrow-" + language);
    }
    void pluginToolsFooterAndTabAnimation() {
        FixtureNetwork network;
        MainWindow window(nullptr, &network);
        window.setPluginsEnabled(true);
        window.show();
        window.activateWindow();
        window.openPlugins();
        auto* browser = window.findChild<QWidget*>("extension_page");
        auto* import = browser->findChild<QToolButton*>("extensionImportPlugin");
        auto* refresh = browser->findChild<QToolButton*>("extensionRefresh");
        auto* logs = browser->findChild<QToolButton*>("extensionRequestLogs");
        auto* status = browser->findChild<QLabel*>("extensionStatus");
        auto* footer = browser->findChild<QWidget*>("extensionFooter");
        auto* rail = browser->findChild<QFrame*>("extensionRail");
        auto* selection = rail->findChild<QWidget*>("extensionSelection");
        auto* slide = rail->findChild<ffmpegpp::theme::Motion*>("extension_tab_slide");
        auto* local = rail->findChild<QToolButton*>("extensionLocal");
        auto* market = rail->findChild<QToolButton*>("extensionMarket");
        auto* skills = rail->findChild<QToolButton*>("extensionSkills");
        QVERIFY(import && refresh && logs && status && footer && selection && slide && local && market && skills);
        QTRY_COMPARE(selection->geometry(), local->geometry());
        for (auto* button : {import, refresh, logs}) {
            QCOMPARE(button->toolButtonStyle(), Qt::ToolButtonIconOnly);
            QVERIFY(!button->icon().isNull());
            QVERIFY(!button->toolTip().isEmpty() && !button->accessibleName().isEmpty());
        }
        QCOMPARE(logs->parentWidget(), footer);
        auto* footerLayout = qobject_cast<QHBoxLayout*>(footer->layout());
        QVERIFY(footerLayout && footerLayout->itemAt(footerLayout->count() - 1)->widget() == logs);
        QVERIFY(logs->height() <= 28);
        QVERIFY(status->textInteractionFlags().testFlag(Qt::TextSelectableByMouse));
        status->setFocus();
        QTest::keyClick(status, Qt::Key_C, Qt::ControlModifier);
        QCOMPARE(QApplication::clipboard()->text(), status->accessibleName());
        status->clearFocus();
        market->click();
        QCOMPARE(slide->state(), QAbstractAnimation::Running);
        QCOMPARE(selection->geometry(), local->geometry());
        slide->setCurrentTime(slide->duration() / 2);
        QVERIFY(selection->x() > local->x() && selection->x() < market->x());
        capture(window, "plugin-tabs-moving");
        if (!qEnvironmentVariableIsEmpty("FFMPEGPP_RESUME_ARTIFACTS"))
            for (int time = 0; time <= slide->duration(); time += 20) {
                slide->setCurrentTime(time);
                capture(window, QStringLiteral("plugin-tabs-motion-%1").arg(time, 3, 10, QLatin1Char('0')));
            }
        skills->click();
        QVERIFY(skills->isChecked());
        QTRY_COMPARE(selection->geometry(), skills->geometry());
        QTRY_COMPARE(slide->state(), QAbstractAnimation::Stopped);
        QCOMPARE(browser->findChild<QStackedWidget*>("extensionContent")->currentIndex(), 1);
        local->click();
        skills->click();
        market->click();
        QTRY_COMPARE(selection->geometry(), market->geometry());
        qApp->setProperty("ffmpegppReducedMotion", true);
        local->click();
        QCOMPARE(selection->geometry(), local->geometry());
        QCOMPARE(slide->state(), QAbstractAnimation::Stopped);
        qApp->setProperty("ffmpegppReducedMotion", false);
        QVERIFY(applyApplicationLanguage("en"));
        QTRY_COMPARE(selection->geometry(), local->geometry());
        QVERIFY(applyApplicationLanguage("zh"));
        QTest::qWait(250);
        capture(window, "plugin-tools-footer");
        logs->click();
        auto* dialog = browser->findChild<QDialog*>("extensionRequestLogDialog");
        if (!dialog) dialog = browser->findChild<QDialog*>();
        QVERIFY(dialog && dialog->isVisible());
        QVERIFY(dialog->findChild<QPlainTextEdit*>("extensionRequestLogText"));
        dialog->close();
        QVERIFY(network.urls.isEmpty());
    }
    void pluginInstallationFolderIsManagedInSettings() {
        QTemporaryDir root, other;
        QVERIFY(root.isValid() && other.isValid());
        QString problem;
        QVERIFY(setPluginInstallationRoot(root.path(), &problem));
        QVERIFY(problem.isEmpty());
        MainWindow window;
        window.show();
        window.openSettingsWindow("experimental");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        auto* path = settings->findChild<QLineEdit*>("settings_plugins_root");
        auto* choose = settings->findChild<QPushButton*>("settings_plugins_choose_root");
        QVERIFY(path && choose && path->isReadOnly());
        QVERIFY(path->isVisible() && choose->isVisible());
        QCOMPARE(path->text(), QDir::toNativeSeparators(root.path()));
        bool shown = false;
        QTimer::singleShot(0, [&] {
            auto* dialog = qobject_cast<QFileDialog*>(QApplication::activeModalWidget());
            if (!dialog) return;
            shown = true;
            dialog->setDirectory(other.path());
            QMetaObject::invokeMethod(dialog, "accept", Qt::QueuedConnection);
        });
        choose->click();
        QVERIFY(shown);
        QCOMPARE(configuredPluginRoot(), other.path());
        QCOMPARE(path->text(), QDir::toNativeSeparators(other.path()));
        QVERIFY(!pluginsEnabled());
        QVERIFY(!setPluginInstallationRoot(other.filePath("missing"), &problem));
        QVERIFY(!problem.isEmpty());
        QCOMPARE(configuredPluginRoot(), other.path());
        QVERIFY(!setPluginInstallationRoot(QStringLiteral("relative/path"), &problem));
        QCOMPARE(configuredPluginRoot(), other.path());
        QVERIFY(QDir(root.path()).entryList(QDir::NoDotAndDotDot | QDir::AllEntries).isEmpty());
        capture(*settings, "plugin-folder-settings");
        QVERIFY(applyApplicationLanguage("en"));
        QTRY_COMPARE(choose->text(), QStringLiteral("Change folder"));
        QCOMPARE(path->text(), QDir::toNativeSeparators(other.path()));
        QVERIFY(applyApplicationLanguage("zh"));
        window.setPluginsEnabled(true);
        settings->hide();
        window.openPlugins();
        auto* browser = window.findChild<QWidget*>("extension_page");
        QVERIFY(!browser->findChild<QWidget*>("extensionInstalledRoot"));
        QVERIFY(!browser->findChild<QWidget*>("extensionChooseRoot"));
        QVERIFY(setPluginInstallationRoot(root.path(), &problem));
        QTRY_COMPARE(browser->findChild<extensions::ExtensionService*>()->installedRoot(), root.path());
        QCOMPARE(path->text(), QDir::toNativeSeparators(root.path()));
        settings->hide();
        window.editorWindow()->findChild<QAction*>("editor_action_choose_plugin_root")->trigger();
        QVERIFY(settings->isVisible());
        QCOMPARE(settings->findChild<QComboBox*>("settings_section")->currentData().toString(), QStringLiteral("experimental"));
        QVERIFY(!QApplication::activeModalWidget());
    }
    void disabledPluginsHaveNoCommandOrEntry() {
        MainWindow window;
        window.show();
        auto* search = window.findChild<HomeSearch*>("home_search");
        auto* results = window.findChild<QListWidget*>("home_search_results");
        QVERIFY(search && results);
        search->setFocus();
        search->setText("/plugin");
        QCoreApplication::processEvents();
        for (int row = 0; row < results->count(); ++row) QVERIFY(!results->item(row)->text().contains("/plugin"));
        window.openPlugins();
        QVERIFY(!window.findChild<QWidget*>("extension_page"));
        QVERIFY(!window.findChild<QPushButton*>("home_plugins")->isVisible());
        QTest::keyClick(search, Qt::Key_Return);
        QVERIFY(!window.findChild<QWidget*>("extension_page"));
    }
    void credentialWriteRequiresReadback() {
        credentials_->discardWrites = true;
        QString error;
        QVERIFY(!writeCredential("test.service", "user", "private-value", &error));
        QVERIFY(!error.contains("private-value"));
        QVERIFY(error.contains("回读"));
        credentials_->discardWrites = false;
        QVERIFY(writeCredential("test.service", "user", "private-value", &error));
        QString value;
        QVERIFY(readCredential("test.service", "user", &value, &error));
        QCOMPARE(value, QStringLiteral("private-value"));
    }
    void publicSourceWorksWithoutSystemKeyring() {
        using namespace extensions;
        credentials_->denyReads = true;
        FixtureNetwork network;
        network.responses = {QJsonDocument(fixtureDescriptor()).toJson(), QJsonDocument(fixtureIndex(fixtureModule())).toJson()};
        ExtensionService service(config_.filePath("public-source"), nullptr, &network);
        QSignalSpy done(&service, &ExtensionService::operationFinished);
        service.loadSource(RepositorySource::parse("https://github.com/example/market"));
        QTRY_COMPARE(done.size(), 1);
        QVERIFY(done.first().first().toBool());
        QVERIFY(network.urls.first().startsWith("https://raw.githubusercontent.com/"));
        QVERIFY(service.requestDiagnostics().join('\n').contains("system keyring"));
    }
    void sourceRequestDiagnosticsDoNotContainSecrets() {
        using namespace extensions;
        FixtureNetwork network;
        network.statuses.insert(0, 403);
        network.responses << "{}";
        const auto source = RepositorySource::parse("https://github.com/example/market");
        QString error;
        QVERIFY(writeCredential("ffmpegpp.marketplace", QString::fromLatin1(QCryptographicHash::hash(source.location.toUtf8(), QCryptographicHash::Sha256).toHex()), "private-value", &error));
        ExtensionService service(config_.filePath("diagnostic-plugins"), nullptr, &network);
        QSignalSpy done(&service, &ExtensionService::operationFinished);
        service.loadSource(source);
        QTRY_COMPARE(done.size(), 1);
        QVERIFY(!done.first().first().toBool());
        QVERIFY(done.first().last().toString().contains("HTTP 403"));
        const auto lines = service.requestDiagnostics().join('\n');
        QVERIFY(lines.contains("HTTP=403"));
        QVERIFY(lines.contains("elapsed_ms="));
        QVERIFY(lines.contains("proxy_candidates="));
        QVERIFY(!lines.contains("private-value"));
        QVERIFY(!lines.contains("Authorization"));
    }
    void sourceDiagnosticsRedactExactSavedSignIn() {
        using namespace extensions;
        FixtureNetwork network;
        network.statuses.insert(0, 403);
        network.responses << "{}";
        const auto source = RepositorySource::parse("https://github.com/example/private-value");
        credentials_->entries.insert(QString::fromLatin1(QCryptographicHash::hash(source.location.toUtf8(), QCryptographicHash::Sha256).toHex()),
                                     QStringLiteral("private-value"));
        ExtensionService service(config_.filePath("exact-sign-in-redaction"), nullptr, &network);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        service.loadSource(source);
        QTRY_COMPARE(finished.size(), 1);
        QVERIFY(!finished.first().first().toBool());
        const auto lines = service.requestDiagnostics().join('\n');
        QVERIFY(lines.contains("<redacted>"));
        QVERIFY(!lines.contains("private-value"));
        QVERIFY(!finished.first().last().toString().contains("private-value"));
    }
    void extensionMissingReleaseUsesPinnedContentsApi() {
        using namespace extensions;
        QTemporaryDir root;
        FixtureNetwork network;
        const auto manifest = fixtureThemeManifest();
        auto module = fixtureModule();
        module["id"] = manifest.value("id");
        network.statuses = {{0, 404}, {1, 404}};
        network.responses = {"{}", "{}", "[]", QJsonDocument(manifest).toJson()};
        const auto source = RepositorySource::parse("https://github.com/example/market");
        // A source cannot expand its saved sign-in to another indexed repository.
        credentials_->entries.insert(QString::fromLatin1(QCryptographicHash::hash(source.location.toUtf8(), QCryptographicHash::Sha256).toHex()),
                                     QStringLiteral("market-test-sign-in"));
        ExtensionService service(root.path(), nullptr, &network);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        service.installModule(source, module);
        QTRY_COMPARE(finished.size(), 1);
        QVERIFY2(finished.first().first().toBool(), qPrintable(finished.first().last().toString()));
        QCOMPARE(network.requests.size(), 4);
        const auto url = network.requests.last().url();
        QCOMPARE(url.host(), QStringLiteral("api.github.com"));
        QCOMPARE(url.path(), QStringLiteral("/repos/example/plugin/contents/manifest.json"));
        QCOMPARE(QUrlQuery(url).queryItemValue("ref"), QString(40, 'a'));
        for (const auto& request : network.requests) QVERIFY(!request.hasRawHeader("Authorization"));
        QCOMPARE(installedPlugins(root.path()).size(), 1);
        const auto lines = service.requestDiagnostics().join('\n');
        QVERIFY(lines.contains("GitHub-Contents-API"));
        QVERIFY(lines.contains("ref=aaaaaaaaaaaa"));
        QVERIFY(lines.contains("resource=/repos/example/plugin/contents/manifest.json"));
        QVERIFY(!lines.contains("market-test-sign-in"));
        QVERIFY(!lines.contains(QStringLiteral("已隐藏")));
    }
    void extensionMissingPackageExplainsReleaseAndRepositoryAccess() {
        using namespace extensions;
        QTemporaryDir root;
        FixtureNetwork network;
        network.statuses = {{0, 404}, {1, 404}, {3, 404}};
        network.responses = {"{}", "{}", "[]", "{}"};
        ExtensionService service(root.path(), nullptr, &network);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        service.installModule(RepositorySource::parse("https://github.com/example/market"), fixtureModule());
        QTRY_COMPARE(finished.size(), 1);
        QVERIFY(!finished.first().first().toBool());
        const auto reason = finished.first().last().toString();
        QVERIFY(reason.contains(QStringLiteral("没有版本 1.0.0")));
        QVERIFY(reason.contains(QStringLiteral("manifest.json")));
        QVERIFY(reason.contains(QStringLiteral("单独认证")));
        QVERIFY(reason.contains("aaaaaaaaaaaa"));
        QVERIFY(installedPlugins(root.path()).isEmpty());
    }
    void extensionPinnedTimeoutNamesTheFailingEndpoint() {
        using namespace extensions;
        QTemporaryDir root;
        FixtureNetwork network;
        network.statuses = {{0, 404}, {1, 404}};
        network.responses = {"{}", "{}", "[]", ""};
        network.hanging.insert(3);
        ExtensionService service(root.path(), ExtensionService::Limits{100}, nullptr, &network);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        service.installModule(RepositorySource::parse("https://github.com/example/market"), fixtureModule());
        QTRY_COMPARE(finished.size(), 1);
        QVERIFY(!finished.first().first().toBool());
        const auto reason = finished.first().last().toString();
        QVERIFY(reason.contains(QStringLiteral("没有版本 1.0.0")));
        QVERIFY(reason.contains("api.github.com"));
        QVERIFY(reason.contains("/contents/manifest.json"));
        QVERIFY(!reason.contains("raw.githubusercontent.com"));
        const auto lines = service.requestDiagnostics().join('\n');
        QVERIFY(lines.contains("Request timeout host=api.github.com resource=/repos/example/plugin/contents/manifest.json"));
        QVERIFY(!lines.contains(QStringLiteral("已隐藏")));
        QVERIFY(!service.busy());
    }
    void extensionAuthenticatedAssetRedirectStripsSignIn_data() {
        QTest::addColumn<QUrl>("destination");
        QTest::addColumn<bool>("allowed");
        QTest::newRow("signed-github-cdn") << QUrl("https://release-assets.githubusercontent.com/github-production-release-asset/123/package.fppplugin?token=fixture-signed-secret") << true;
        QTest::newRow("untrusted-host") << QUrl("https://attacker.invalid/package.fppplugin") << false;
        QTest::newRow("insecure-host") << QUrl("http://release-assets.githubusercontent.com/package.fppplugin") << false;
    }
    void extensionAuthenticatedAssetRedirectStripsSignIn() {
        using namespace extensions;
        QFETCH(QUrl, destination);
        QFETCH(bool, allowed);
        QTemporaryDir root;
        FixtureNetwork network;
        const auto manifest = fixtureThemeManifest();
        const auto bytes = fixtureThemePackage(manifest);
        auto module = fixtureModule();
        module["id"] = manifest.value("id");
        const auto repository = RepositorySource::parse("https://github.com/example/plugin");
        credentials_->entries.insert(QString::fromLatin1(QCryptographicHash::hash(repository.location.toUtf8(), QCryptographicHash::Sha256).toHex()),
                                     QStringLiteral("plugin-test-sign-in"));
        const QJsonObject asset{{"id", 42}, {"name", "plugin.fppplugin"}, {"size", bytes.size()},
            {"browser_download_url", "https://github.com/example/plugin/releases/download/v1.0.0/plugin.fppplugin"}};
        const QJsonObject release{{"tag_name", "v1.0.0"}, {"assets", QJsonArray{asset}}};
        network.responses = {QJsonDocument(release).toJson(), "", bytes};
        network.statuses.insert(1, 302);
        network.redirects.insert(1, destination);
        ExtensionService service(root.path(), nullptr, &network);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        service.installModule(RepositorySource::parse("https://github.com/example/market"), module);
        QTRY_COMPARE(finished.size(), 1);
        QCOMPARE(finished.first().first().toBool(), allowed);
        QCOMPARE(network.requests.size(), allowed ? 3 : 2);
        QVERIFY(network.requests.at(0).hasRawHeader("Authorization"));
        QVERIFY(network.requests.at(1).hasRawHeader("Authorization"));
        if (allowed) {
            QVERIFY(!network.requests.at(2).hasRawHeader("Authorization"));
            QCOMPARE(installedPlugins(root.path()).size(), 1);
        } else QVERIFY(installedPlugins(root.path()).isEmpty());
        const auto lines = service.requestDiagnostics().join('\n');
        QVERIFY(!lines.contains("plugin-test-sign-in"));
        QVERIFY(!lines.contains("fixture-signed-secret"));
    }
    void extensionCanonicalApiRedirectKeepsPinnedResource_data() {
        QTest::addColumn<QUrl>("destination");
        QTest::addColumn<bool>("allowed");
        QTest::addColumn<bool>("authenticated");
        const auto base = QStringLiteral("https://api.github.com/repositories/123/contents/manifest.json?ref=");
        QTest::newRow("canonical-api") << QUrl(base + QString(40, 'a')) << true << true;
        QTest::newRow("different-commit") << QUrl(base + QString(40, 'b')) << false << true;
        QTest::newRow("different-resource") << QUrl(QStringLiteral("https://api.github.com/repositories/123/contents/other.json?ref=") + QString(40, 'a')) << false << true;
        QTest::newRow("anonymous-canonical-api") << QUrl(base + QString(40, 'a')) << true << false;
        QTest::newRow("anonymous-different-commit") << QUrl(base + QString(40, 'b')) << false << false;
        QTest::newRow("anonymous-different-resource") << QUrl(QStringLiteral("https://api.github.com/repositories/123/contents/other.json?ref=") + QString(40, 'a')) << false << false;
        QTest::newRow("anonymous-external-host") << QUrl("https://attacker.invalid/manifest.json") << false << false;
    }
    void extensionCanonicalApiRedirectKeepsPinnedResource() {
        using namespace extensions;
        QFETCH(QUrl, destination);
        QFETCH(bool, allowed);
        QFETCH(bool, authenticated);
        QTemporaryDir root;
        FixtureNetwork network;
        const auto manifest = fixtureThemeManifest();
        auto module = fixtureModule();
        module["id"] = manifest.value("id");
        const auto repository = RepositorySource::parse("https://github.com/example/plugin");
        if (authenticated)
            credentials_->entries.insert(QString::fromLatin1(QCryptographicHash::hash(repository.location.toUtf8(), QCryptographicHash::Sha256).toHex()),
                                         QStringLiteral("plugin-test-sign-in"));
        network.responses = {R"({"tag_name":"v1.0.0","assets":[]})", "", QJsonDocument(manifest).toJson()};
        network.statuses.insert(1, 301);
        network.redirects.insert(1, destination);
        ExtensionService service(root.path(), nullptr, &network);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        service.installModule(RepositorySource::parse("https://github.com/example/market"), module);
        QTRY_COMPARE(finished.size(), 1);
        QCOMPARE(finished.first().first().toBool(), allowed);
        QCOMPARE(network.requests.size(), allowed ? 3 : 2);
        if (allowed) {
            QCOMPARE(network.requests.last().hasRawHeader("Authorization"), authenticated);
            QCOMPARE(network.requests.last().url(), destination);
            QCOMPARE(installedPlugins(root.path()).size(), 1);
        } else QVERIFY(installedPlugins(root.path()).isEmpty());
        QVERIFY(!service.requestDiagnostics().join('\n').contains("plugin-test-sign-in"));
    }
    void extensionRequestLogDialogContainsOnlyTextAndActions() {
        FixtureNetwork network;
        network.responses = {QJsonDocument(fixtureDescriptor()).toJson(), QJsonDocument(fixtureIndex(fixtureModule())).toJson()};
        std::unique_ptr<QWidget> browser(createExtensionPage(nullptr, {}, &network));
        browser->show();
        auto* transport = browser->findChild<extensions::ExtensionService*>();
        QVERIFY(transport);
        QSignalSpy finished(transport, &extensions::ExtensionService::operationFinished);
        transport->loadSource(extensions::RepositorySource::parse("https://fixture.invalid/repo.json"));
        QTRY_COMPARE(finished.size(), 1);
        QVERIFY(finished.first().first().toBool());
        auto* button = browser->findChild<QToolButton*>("extensionRequestLogs");
        QVERIFY(button);
        button->click();
        auto* dialog = browser->findChild<QDialog*>("extensionRequestLog");
        QVERIFY(dialog);
        QTRY_VERIFY(dialog->isVisible());
        QTRY_VERIFY(dialog->property("ffmpegpp.originalWidth").toInt() > 0);
        QTRY_COMPARE(dialog->width(), qMin(qRound(dialog->property("ffmpegpp.originalWidth").toInt() * 1.5),
                                         dialog->screen()->availableGeometry().width() - 32));
        auto* text = dialog->findChild<QPlainTextEdit*>("extensionRequestLogText");
        checkCaptionGeometry(dialog, 26);
        auto* buttons = dialog->findChild<QDialogButtonBox*>();
        QVERIFY(text && text->isReadOnly() && buttons);
        QCOMPARE(buttons->buttons().size(), 2);
        QCOMPARE(buttons->button(QDialogButtonBox::Close)->text().remove('&'), QStringLiteral("关闭"));
        QCOMPARE(dialog->findChildren<QLabel*>(QString(), Qt::FindDirectChildrenOnly).size(), 0);
        QVERIFY(!text->toPlainText().isEmpty());
        dialog->findChild<QPushButton*>("extensionCopyRequestLogs")->click();
        QCOMPARE(QApplication::clipboard()->text(), text->toPlainText());
        capture(*dialog, "source-request-log-simple");
        buttons->button(QDialogButtonBox::Close)->click();
    }
    void sourceContextSubmenuKeepsParentOpen() {
        QSettings().setValue("plugins/enabled", true);
        MainWindow window;
        window.show();
        window.openPlugins();
        auto* sources = window.menuBar()->findChild<QMenu*>("shell_menu_sources");
        QVERIFY(sources);
        sources->popup(window.mapToGlobal(QPoint(100, 70)));
        QTRY_VERIFY(sources->isVisible());
        auto* action = sources->actions().first();
        QVERIFY(action->isCheckable());
        QTest::mouseClick(sources, Qt::RightButton, {}, sources->actionGeometry(action).center());
        QTRY_VERIFY(action->menu() && action->menu()->isVisible());
        QVERIFY(sources->isVisible());
        QVERIFY(action->menu()->findChild<ffmpegpp::theme::Motion*>("entrance"));
        QTest::qWait(200);
        capture(window, "source-submenu-zh", sources);
        action->menu()->hide();
        QVERIFY(sources->isVisible());
        sources->hide();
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
    void pluginSourceCompatibilityAndErrors() {
        using namespace extensions;
        FixtureNetwork network;
        auto valid = fixtureModule();
        valid["app_version"] = "=6.0.0-beta3+2";
        valid["version"] = "1.0.0-preview.1";
        auto source = valid.value("source").toObject();
        source["commit"] = QString(64, 'a');
        valid["source"] = source;
        QCOMPARE(moduleStatus(valid, {}), ModuleStatus::Installable);
        auto bad = valid;
        bad["id"] = "org.example.broken";
        bad["version"] = "bad";
        auto index = fixtureIndex(valid);
        index["modules"] = QJsonArray{bad, valid};
        const auto descriptor = QJsonDocument(fixtureDescriptor()).toJson();
        network.statuses.insert(0, 404);
        network.responses = {"{}", descriptor, QJsonDocument(index).toJson()};
        ExtensionService service(config_.path(), nullptr, &network);
        QSignalSpy catalog(&service, &ExtensionService::catalogReady);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        const auto repository = RepositorySource::parse(defaultRepository);
        service.loadSource(repository);
        QTRY_COMPARE(finished.size(), 1);
        QVERIFY2(finished.first().first().toBool(), qPrintable(finished.first().last().toString()));
        QVERIFY(finished.takeFirst().last().toString().contains("org.example.broken"));
        QCOMPARE(catalog.size(), 1);
        QCOMPARE(catalog.takeFirst().last().toJsonArray(), QJsonArray{valid});
        QCOMPARE(QUrl(network.urls.at(1)), repository.documentUrl("repo.json", true));
        for (const auto& field : {"schema_version", "repository", "modules"}) {
            auto broken = index;
            if (QString(field) == "modules") broken[field] = QJsonArray{valid, valid};
            else broken[field] = "unsupported";
            network.responses << descriptor << QJsonDocument(broken).toJson();
            service.loadSource(repository);
            QTRY_COMPARE(finished.size(), 1);
            QVERIFY(!finished.first().first().toBool());
            const auto reason = finished.takeFirst().last().toString();
            QVERIFY(reason.contains("modules.json"));
            QVERIFY(reason.contains(QString(field) == "modules" ? "重复" : field));
            QVERIFY(catalog.isEmpty());
        }
        network.statuses.insert(network.next, 404);
        network.responses << "{}";
        service.loadSource(RepositorySource::parse("https://fixture.invalid/repo.json"));
        QTRY_COMPARE(finished.size(), 1);
        QVERIFY(finished.first().last().toString().contains("HTTP 404"));
    }

    void pluginHostContributions() {
        using namespace extensions;
        using Type = ffmpegpp::model::PipelineStepType;
        using Json = ffmpegpp::model::Json;
        QTemporaryDir root;
        QVERIFY(root.isValid());
        QSettings().setValue("plugins/root", root.path());
        auto manifest = studioManifest();
        QVERIFY(!manifest.isEmpty());
        auto foreign = manifest;
        foreign["platforms"] = QJsonArray{QString(ffmpegpp::plugins::platform) == "windows" ? "linux" : "windows"};
        const auto restricted = fixtureThemePackage(foreign);
        QVERIFY_THROWS_EXCEPTION(std::runtime_error, (void)installPluginPackage(root.path(), restricted));
        const auto id = installPluginPackage(root.path(), restricted, {}, ffmpegpp::plugins::hostVersion, true);
        const auto installed = installedPlugins(root.path()).first();
        QVERIFY(!installed.enabled && !installed.supported);
        QVERIFY_THROWS_EXCEPTION(std::runtime_error, setPluginEnabled(root.path(), id, true));
        removePlugin(root.path(), id);
        foreign["app_version"] = ">=99.0.0";
        QVERIFY_THROWS_EXCEPTION(std::runtime_error, (void)installPluginPackage(root.path(), fixtureThemePackage(foreign), {}, ffmpegpp::plugins::hostVersion, true));
        QCOMPARE(installPluginPackage(root.path(), fixtureThemePackage(manifest)), id);
        setPluginEnabled(root.path(), id, true);
        QVERIFY(setPluginsEnabledPreference(true));
        QCOMPARE(enabledPluginThemes(root.path(), "zh").first().values["card_radius"].toInt(), 22);
        QVERIFY(applyApplicationLanguage("plugin:" + id + "/ja"));
        QCOMPARE(localize("插件"), QStringLiteral("プラグイン"));
        QCOMPARE(effectivePluginLanguage(), QStringLiteral("ja"));
        QVERIFY(applyApplicationLanguage("zh"));
        bool saved = false;
        QTimer::singleShot(0, this, [&] {
            auto* dialog = qobject_cast<QDialog*>(QApplication::activeModalWidget());
            if (!dialog) return;
            auto* axis = dialog->findChild<QComboBox*>("extensionPluginSetting_axis");
            if (!axis || axis->currentText() != "水平") { dialog->reject(); return; }
            axis->setCurrentIndex(1);
            capture(*dialog, "plugin-options");
            saved = axis->currentText() == "垂直";
            dialog->findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Save)->click();
            if (dialog->isVisible()) dialog->reject();
        });
        showPluginPreferences(nullptr, id);
        QVERIFY(saved);
        QCOMPARE(pluginDetails(root.path(), id).settings["axis"].toString(), QStringLiteral("vertical"));
        ffmpegpp::plugins::CatalogService catalog;
        const auto snapshot = catalog.refresh(nullptr, {true, root.path().toStdString(), ffmpegpp::plugins::hostVersion, "zh"});
        QVERIFY2(snapshot.diagnostics.empty(), snapshot.diagnostics.empty() ? "" : snapshot.diagnostics.front().message.c_str());
        QCOMPARE(snapshot.entries.size(), 2u);
        for (const auto& entry : snapshot.entries) {
            auto seq = emptyQuickSequence();
            seq.steps.push_back({createQuickConfigNode(Type::avProcess, seq.mediaType).value()});
            auto graph = graphFromQuickSequence(seq).graph.value();
            auto& node = graph.nodes.at(1);
            node.type = Type::plugin;
            Json values = Json::object();
            for (const auto& field : entry.definition.at("fields")) values[field.at("key").get<std::string>()] = field.at("default");
            node.params = {{"_plugin", {{"id", entry.pluginId}, {"node", entry.nodeId}, {"version", entry.pluginVersion},
                {"schema_version", 1}, {"snapshot", entry.definition}}}, {"values", values}};
            const auto compile = [&] { return compileTaskGraph(graph, root.filePath("input.mp4"), {}); };
            const auto result = compile();
            QVERIFY2(result.ok(), qPrintable(result.errors.join('\n')));
            const auto plan = result.plans.first();
            QVERIFY(plan.sourceGraph.dump().find("_plugin") != std::string::npos);
            const bool flip = entry.nodeId == "mirror";
            QVERIFY(entry.definition["name"] == (flip ? "镜像翻转" : "画面裁切"));
            QVERIFY(plan.steps.front().params.dump().find(flip ? "vflip" : "crop=640:360:0:0") != std::string::npos);
            setPluginNodeEnabled(root.path(), id, QString::fromStdString(entry.nodeId), false);
            QVERIFY(!compile().ok());
            setPluginNodeEnabled(root.path(), id, QString::fromStdString(entry.nodeId), true);
            node.params["_plugin"]["version"] = "1.1.0";
            QVERIFY(!compile().ok());
            node.params["_plugin"]["version"] = entry.pluginVersion;
            node.params["_plugin"]["snapshot"]["host_action"] = "other";
            QVERIFY(!compile().ok());
            node.params["_plugin"]["snapshot"] = entry.definition;
            node.params["values"][flip ? "axis" : "crop_w"] = "bogus";
            QVERIFY(!compile().ok());
        }
        QVERIFY(applyApplicationLanguage("plugin:" + id + "/ja"));
        setPluginEnabled(root.path(), id, false);
        reloadPluginLanguages();
        QVERIFY(effectivePluginLanguage() != "ja");
        QVERIFY(localize("插件") != "プラグイン");
        QVERIFY(!applyApplicationLanguage("plugin:" + id + "/ja"));
    }

    void pluginHomeCommands() {
        using namespace extensions;
        QTemporaryDir root;
        QVERIFY(root.isValid());
        QSettings settings;
        settings.setValue("plugins/root", root.path());
        const auto id = installPluginPackage(root.path(), fixtureThemePackage(studioManifest()));
        setPluginEnabled(root.path(), id, true);
        MarketPreferences prefs;
        prefs.names.insert(prefs.sources.first().key(), QStringLiteral("测试软件源"));
        saveMarketPreferences(settings, prefs);
        FixtureNetwork network;
        auto module = fixtureModule();
        module["id"] = id;
        module["name"] = "Studio Tools";
        module["summary"] = QStringLiteral("视频裁切、翻转、主题和语言包。");
        module["version"] = "1.1.0";
        auto index = fixtureIndex(module);
        index["modules"] = QJsonArray{module, fixtureModule()};
        network.responses = {QJsonDocument(fixtureDescriptor()).toJson(), QJsonDocument(index).toJson()};
        QVERIFY(setPluginsEnabledPreference(true));
        MainWindow window(nullptr, &network);
        window.resize(1040, 680);
        window.show();
        window.activateWindow();
        QTRY_VERIFY(window.isActiveWindow());
        auto* search = window.findChild<HomeSearch*>("home_search");
        auto* results = window.findChild<QListWidget*>("home_search_results");
        auto* button = window.findChild<QPushButton*>("home_plugins");
        QVERIFY(search && results && button && button->isVisible());
        auto enter = [&](const QString& query) {
            window.navigateTo(7);
            search->setFocus();
            search->setText(query);
            QTest::keyClick(search, Qt::Key_Return);
        };
        QTest::mouseClick(search, Qt::LeftButton);
        QTRY_VERIFY(search->hasFocus());
        QTest::keyClicks(search, "/plu");
        QTest::keyClick(search, Qt::Key_Tab);
        QCOMPARE(search->text(), QStringLiteral("/plugin "));
        QCOMPARE(results->currentItem()->text(), QStringLiteral("/plugin"));
        QTest::qWait(300);
        capture(window, "plugin-command");
        QTest::keyClick(search, Qt::Key_Return);
        auto* browser = window.findChild<QWidget*>("extension_page");
        QVERIFY(browser && pluginsEnabled());
        QTRY_VERIFY(browser->isVisible());
        auto* field = extensionSearchField(browser);
        auto* count = browser->findChild<QLabel*>("extensionCount");
        QVERIFY(field && count);
        QTest::qWait(300);
        QVERIFY(browser->findChild<QToolButton*>("extensionConfigure"));
        capture(window, "plugin-page");
        enter("/plugin Studio Tools");
        QCOMPARE(field->text(), QStringLiteral("Studio Tools"));
        QCOMPARE(count->text(), QStringLiteral("1"));
        enter("/plugin " + id);
        QCOMPARE(field->text(), id);
        enter("/plugin");
        QVERIFY(field->text().isEmpty() && field->isVisible());
        QVERIFY(network.urls.isEmpty());
        enter("/plugin update");
        QTRY_COMPARE(network.urls.size(), 2);
        QTRY_COMPARE(count->text(), QStringLiteral("1"));
        QVERIFY(browser->findChild<QToolButton*>("extensionMarket")->isChecked());
        QCOMPARE(installedPlugins(root.path()).first().version, QStringLiteral("1.0.0"));
        QTest::qWait(300);
        auto* versions = browser->findChild<QLabel*>("extensionUpdateVersions");
        QVERIFY(versions && versions->accessibleName().contains("1.0.0 → 1.1.0"));
        capture(window, "plugin-updates");
        enter("/plugin search Studio");
        QCOMPARE(field->text(),QStringLiteral("Studio"));
        QTRY_COMPARE(count->text(),QStringLiteral("1"));
        QCOMPARE(network.urls.size(),2);
        // Search is restricted to names/IDs, without summary-only matches.
        enter("/plugin search 视频裁切");
        QCOMPARE(count->text(),QStringLiteral("0"));
        enter("/plugin search DefinitelyMissingPlugin");
        QCOMPARE(count->text(),QStringLiteral("0"));
        window.navigateTo(7); search->setFocus(); search->setText("/plugin se");
        QCOMPARE(results->currentItem()->text(),QStringLiteral("/plugin search"));
        QTest::keyClick(search,Qt::Key_Tab);
        QCOMPARE(search->text(),QStringLiteral("/plugin search "));
        search->insert("Stu");
        QVERIFY(!results->findItems(QStringLiteral("Studio Tools"),Qt::MatchExactly).isEmpty());
        QTest::keyClick(search,Qt::Key_Tab);
        QCOMPARE(search->text(),QStringLiteral("/plugin search Studio Tools"));
        QTest::keyClick(search,Qt::Key_Return);
        QCOMPARE(field->text(),QStringLiteral("Studio Tools"));
        QCOMPARE(count->text(),QStringLiteral("1"));

        window.findChild<QAction*>("shell_version")->trigger();
        auto* version = window.findChild<QDialog*>("version_window");
        QVERIFY(version && version->isWindow() && version->isVisible() && !version->isModal());
        capture(*version, "version-window");
        version->close();
    }

    void pluginCropAndPicker() {
        MonetPicker picker(QColor("#6a58cb"), nullptr);
        picker.show();
        auto* hex = picker.findChild<QLineEdit*>("picker_hex");
        QVERIFY(hex);
        hex->selectAll();
        QTest::keyClicks(hex, "ff");
        QVERIFY(!hex->hasAcceptableInput());
        QCOMPARE(picker.currentColor(), QColor("#6a58cb"));
        QTest::keyClicks(hex, "8c36");
        QCOMPARE(picker.currentColor(), QColor("#ff8c36"));
        capture(picker, "plugin-picker");
        picker.reject();
        QTemporaryDir tmp;
        QImage image(960, 540, QImage::Format_RGB32);
        QPainter painter(&image);
        QLinearGradient sky(0, 0, 0, 540);
        sky.setColorAt(0, QColor("#4e629d")); sky.setColorAt(.8, QColor("#ffa884"));
        painter.fillRect(image.rect(), sky);
        painter.setPen(Qt::NoPen);
        painter.setBrush(QColor("#ffe8b9")); painter.drawEllipse(QPoint(610, 272), 84, 84);
        for (int layer = 0; layer < 4; ++layer) {
            painter.setBrush(QColor(90 - 18*layer, 75 - 10*layer, 125 - 16*layer));
            QPolygonF ridge{{0,540}};
            for (int x = 0; x <= 960; x += 12) ridge << QPointF(x, 305 + 50*layer + 52*std::sin(x/125.+layer*2) + 18*std::cos(x/47.+layer));
            ridge << QPointF(960,540);
            painter.drawPolygon(ridge);
        }
        painter.end();
        const auto file = tmp.filePath("frame.png");
        QVERIFY(image.save(file));
        QTimer poll;
        poll.setInterval(30);
        connect(&poll, &QTimer::timeout, this, [&]{
            auto* dialog = qobject_cast<QDialog*>(QApplication::activeModalWidget());
            if (!dialog) return;
            auto* apply = dialog->findChild<QPushButton*>("crop_apply");
            if (!apply || !apply->isEnabled()) return;
            poll.stop();
            capture(*dialog, "plugin-crop");
            apply->click();
        });
        QTimer::singleShot(10000, &poll, []{ if (auto* w = QApplication::activeModalWidget()) w->close(); });
        poll.start();
        const QRect initial(160, 90, 640, 360);
        QCOMPARE(selectCrop(nullptr, file, image.size(), initial).value_or(QRect()), initial);
    }

    void extensionModuleEligibility() {
        using namespace ffmpegpp::app::extensions;
        auto module = fixtureModule();
        module["app_version"] = ">=6.0.0-beta3 <7.0.0";
        QCOMPARE(moduleStatus(module, {}), ModuleStatus::Installable);
        InstalledPlugin local;
        local.id = module.value("id").toString();
        local.version = "1.0.0-rc.1";
        QCOMPARE(moduleStatus(module, {local}), ModuleStatus::UpdateAvailable);
        for (const auto* version : {"1.0.0", "1.0.0+another", "1.0.1", "99999999999999999999.0.0"}) {
            local.version = QString::fromLatin1(version);
            QCOMPARE(moduleStatus(module, {local}), ModuleStatus::AlreadyInstalled);
        }
        local.version = "broken";
        QCOMPARE(moduleStatus(module, {local}), ModuleStatus::Invalid);
        auto source = module.value("source").toObject();
        source["repo"] = "https://example.org/repo.git";
        auto sourceOnly = module;
        sourceOnly["source"] = source;
        QCOMPARE(moduleStatus(sourceOnly, {}), ModuleStatus::SourceOnly);
        module["api_version"] = 2;
        QCOMPARE(moduleStatus(module, {}), ModuleStatus::IncompatibleApi);
        module["api_version"] = 1;
        module["app_version"] = "<6.0.0-beta3";
        QCOMPARE(moduleStatus(module, {}), ModuleStatus::IncompatibleApp);
        module["app_version"] = "bad";
        QCOMPARE(moduleStatus(module, {}), ModuleStatus::Invalid);
    }
    void extensionPinnedModuleUsesHostVersion() {
        using namespace ffmpegpp::app::extensions;
        QTemporaryDir root;
        QVERIFY(root.isValid());
        FixtureNetwork network;
        ExtensionService service(root.path(), nullptr, &network);
        QSignalSpy finished(&service, &ExtensionService::operationFinished);
        const auto source = RepositorySource::parse(QStringLiteral("https://fixture.invalid/repo.json"));
        auto module = fixtureModule();
        module["app_version"] = "<6.0.0-beta3";
        service.installModule(source, module);
        QVERIFY(!service.busy() && network.urls.isEmpty());
        QCOMPARE(finished.size(), 1);
        QVERIFY(!finished.takeFirst().first().toBool());

        // This mock release has no ready-made archive. Exercise the pinned
        // manifest/module path and installation APIs without executing the WASM.
        module["app_version"] = ">=6.0.0-beta3 <7.0.0";
        const auto id = module.value("id").toString();
        const QJsonObject node{{"id", "gain"}, {"name", "Gain"}, {"fun", ""}, {"IsLogic", false},
            {"IO", QJsonObject{{"inputs", 1}, {"outputs", 1}}}, {"output_type", "audio"}};
        const QJsonObject field{{"key", "limit"}, {"label", "Limit"}, {"type", "integer"}, {"default", 1}};
        const QJsonObject manifest{{"format_version", 1}, {"api_version", 1}, {"id", id}, {"app_version", module.value("app_version")},
            {"Basic_info", QJsonObject{{"Name", "Fixture"}, {"Summary", "Test"}, {"Version", "1.0.0"}, {"IsPreview", false}}},
            {"module", "plugin.wasm"}, {"Node_info", QJsonArray{node}}, {"required_capabilities", QJsonArray{"settings.v1"}},
            {"settings", QJsonObject{{"schema_version", 1}, {"fields", QJsonArray{field}}}}};
        network.responses << QByteArrayLiteral(R"({"tag_name":"v1.0.0","assets":[]})")
                          << QJsonDocument(manifest).toJson() << QByteArray::fromHex("0061736d01000000");
        service.installModule(source, module);
        QTRY_COMPARE(finished.size(), 1);
        const auto result = finished.takeFirst();
        QVERIFY2(result.first().toBool(), qPrintable(result.at(1).toString()));
        QCOMPARE(network.urls.size(), 3);
        const auto pinned = QUrl(network.urls.at(1));
        QCOMPARE(pinned.host(), QStringLiteral("api.github.com"));
        QVERIFY(pinned.path().endsWith("/contents/manifest.json"));
        QCOMPARE(QUrlQuery(pinned).queryItemValue("ref"), QString(40, 'a'));
        const auto installed = installedPlugins(root.path());
        QCOMPARE(installed.size(), 1);
        QVERIFY(!installed.first().enabled);
        QCOMPARE(moduleStatus(module, installed), ModuleStatus::AlreadyInstalled);
        service.installModule(source, module);
        QVERIFY(!service.busy());
        QCOMPARE(finished.size(), 1);
        QVERIFY(!finished.takeFirst().first().toBool());
        QCOMPARE(network.urls.size(), 3);
        setPluginEnabled(root.path(), id, true);
        setPluginNodeEnabled(root.path(), id, "gain", false);
        updatePluginSettings(root.path(), id, QJsonObject{{"limit", 3}});
        const auto details = pluginDetails(root.path(), id);
        QCOMPARE(details.disabledNodes, QStringList{QStringLiteral("gain")});
        QCOMPARE(details.settings.value("limit").toInt(), 3);
        resetPluginSettings(root.path(), id);
        QCOMPARE(pluginDetails(root.path(), id).settings.value("limit").toInt(), 1);
    }
    void extensionThemePackageLifecycle() {
        using namespace ffmpegpp::app::extensions;
        QTemporaryDir root;
        QVERIFY(root.isValid());
        const auto first = fixtureThemePackage(fixtureThemeManifest());
        QVERIFY(inspectPluginPackage(first).requestedPermissions.isEmpty());
        const auto id = installPluginPackage(root.path(), first);
        QVERIFY(enabledPluginThemes(root.path()).isEmpty());
        setPluginEnabled(root.path(), id, true);
        const auto themes = enabledPluginThemes(root.path(), "zh-Hans-CN");
        QCOMPARE(themes.size(), 1);
        QCOMPARE(themes.front().name, QStringLiteral("青玉"));
        QCOMPARE(themes.front().values.value("theme_color").toString(), QStringLiteral("#FF006A61"));
        QCOMPARE(enabledPluginThemes(root.path(), "fr").front().name, QStringLiteral("Jade"));
        QCOMPARE(installPluginPackage(root.path(), fixtureThemePackage(fixtureThemeManifest("1.1.0"))), id);
        QVERIFY(enabledPluginThemes(root.path()).isEmpty());
        setPluginEnabled(root.path(), id, true);
        QVERIFY(enabledPluginThemes(root.path()).front().directory != themes.front().directory);
        rollbackPlugin(root.path(), id);
        QVERIFY(enabledPluginThemes(root.path()).isEmpty());
        setPluginEnabled(root.path(), id, true);
        QCOMPARE(enabledPluginThemes(root.path()).front().directory, themes.front().directory);
        QFile file(root.filePath("packages/" + themes.front().directory + "/manifest.json"));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write("{}");
        file.close();
        QVERIFY_THROWS_EXCEPTION(std::runtime_error, (void)enabledPluginThemes(root.path()));
        setPluginEnabled(root.path(), id, false);
        QVERIFY(enabledPluginThemes(root.path()).isEmpty());
        removePlugin(root.path(), id);
        QVERIFY(installedPlugins(root.path()).isEmpty());
    }

    void materialPluginPreviewIsExplicitAndRejectsStalePackages() {
        using namespace ffmpegpp::app::extensions;
        using namespace ffmpegpp::theme;
        QTemporaryDir root;
        QVERIFY(root.isValid());
        QSettings settings;
        settings.setValue("plugins/root", root.path());
        const auto restore = qScopeGuard([] {
            QSettings().clear();
            applyDark(*qApp);
        });
        applyDark(*qApp);
        const auto id = installPluginPackage(root.path(), fixtureThemePackage(fixtureThemeManifest()));
        setPluginEnabled(root.path(), id, true);
        QVERIFY(setPluginsEnabledPreference(true));
        MainWindow window;
        window.show();
        window.openSettingsWindow();
        auto* preferences = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(preferences && preferences->isVisible());
        auto* button = preferences->findChild<QPushButton*>("settings_plugin_themes");
        auto* reset = window.findChild<QPushButton*>("settings_reset_colors");
        QVERIFY(button && reset && button->isVisible() && !reset->isVisible());
        const auto before = qApp->palette().color(QPalette::Accent);
        for (int attempt = 0; attempt < 3; ++attempt) {
            QTimer::singleShot(0, &window, [&] {
                auto* dialog = qobject_cast<QDialog*>(QApplication::activeModalWidget());
                QVERIFY(dialog);
                const auto close = qScopeGuard([&] { if (dialog->isVisible()) dialog->reject(); });
                auto* choices = dialog->findChild<QComboBox*>("pluginThemeChoice");
                auto* accept = dialog->findChild<QPushButton*>("pluginThemeApply");
                QVERIFY(choices && accept && accept->isEnabled());
                QCOMPARE(choices->count(), 1);
                QVERIFY(choices->currentText().contains(QStringLiteral("青玉")));
                QCOMPARE(qApp->palette().color(QPalette::Accent), before);
                if (attempt == 0) {
                    capture(*dialog, "plugin-theme-jade");
                    return;
                }
                if (attempt == 1) setPluginEnabled(root.path(), id, false);
                accept->click();
                if (attempt == 1) QVERIFY(dialog->isVisible() && !accept->isEnabled());
            });
            button->click();
            if (attempt != 2) {
                QVERIFY(!settings.contains(primaryKey));
                QCOMPARE(qApp->palette().color(QPalette::Accent), before);
            }
            if (attempt == 1) setPluginEnabled(root.path(), id, true);
        }
        QCOMPARE(savedMode(), Mode::light);
        QCOMPARE(settings.value(primaryKey).toString(), QStringLiteral("#006a61"));
        QCOMPARE(settings.value(secondaryKey).toString(), QStringLiteral("#a2e8d3"));
        QCOMPARE(settings.value("editor/canvasBackground").toString(), QStringLiteral("light"));
        QCOMPARE(window.editor()->canvas()->backgroundMode(), Mode::light);
        QVERIFY(reset->isVisible());
        const auto jade = qApp->palette().color(QPalette::Accent);
        QVERIFY(jade != before);
        auto* source = preferences->findChild<QComboBox*>("settings_monet_source");
        QVERIFY(source && source->currentData().toString() == "custom");
        auto* modes = preferences->findChild<QComboBox*>("settings_interface_theme");
        QVERIFY(modes);
        const auto modePreview = [modes] {
            return modes->itemIcon(modes->currentIndex()).pixmap(modes->iconSize()).toImage();
        };
        const auto jadePreview = modePreview();
        QVERIFY(!jadePreview.isNull());
        QCoreApplication::processEvents();
        capture(*preferences, "settings-jade");
        source->setCurrentIndex(source->findData("violet"));
        QVERIFY(!savedSeeds().enabled && savedSeeds().primary.isValid());
        QCOMPARE(qApp->palette().color(QPalette::Accent), monetPalette(Mode::light, savedSeeds()).accent);
        QVERIFY(qApp->palette().color(QPalette::Accent) != jade);
        QVERIFY(modePreview() != jadePreview);
        source->setCurrentIndex(source->findData("custom"));
        QCOMPARE(qApp->palette().color(QPalette::Accent), jade);
        QCOMPARE(modePreview(), jadePreview);
        reset->click();
        QVERIFY(!settings.contains(sourceKey) && !settings.contains(useColorsKey));
        QVERIFY(!settings.contains(primaryKey) && !settings.contains(secondaryKey));
        QCOMPARE(qApp->palette().color(QPalette::Accent), monetPalette(Mode::light, savedSeeds()).accent);
        QVERIFY(!reset->isVisible());
    }

    void partialThemePresetsPreserveUndeclaredColors() {
        using namespace ffmpegpp::app::extensions;
        using namespace ffmpegpp::theme;
        QTemporaryDir root;
        QVERIFY(root.isValid());
        QSettings settings;
        const auto restore = qScopeGuard([] { QSettings().clear(); applyDark(*qApp); });
        settings.setValue("plugins/root", root.path());
        settings.setValue(primaryKey, "#006a61");
        settings.setValue(secondaryKey, "#a2e8d3");
        settings.setValue(useColorsKey, false);
        settings.setValue(duotoneEnabledKey, true);
        settings.setValue(duotonePrimaryKey, "#7647ae");
        settings.setValue(duotoneSecondaryKey, "#008675");
        QVERIFY(setPluginsEnabledPreference(true));
        MainWindow window;
        window.show();
        window.openSettingsWindow();
        auto* themes = window.findChild<QPushButton*>("settings_plugin_themes");
        QVERIFY(themes);
        const QList<QJsonObject> patches{{{"dark_mode", false}}, {{"theme_color", "#FF123456"}},
            {{"theme_color2", QJsonValue::Null}}, {{"use_theme_color", false}}};
        int index = 0;
        for (auto patch : patches) {
            auto manifest = fixtureThemeManifest(QStringLiteral("1.0.%1").arg(index));
            auto theme = manifest.value("themes").toArray().first().toObject();
            theme.insert("values", patch);
            manifest.insert("themes", QJsonArray{theme});
            const auto id = installPluginPackage(root.path(), fixtureThemePackage(manifest));
            setPluginEnabled(root.path(), id, true);
            QTimer::singleShot(0, &window, [&] {
                auto* dialog = qobject_cast<QDialog*>(QApplication::activeModalWidget());
                QVERIFY(dialog);
                const auto close = qScopeGuard([&] { if (dialog->isVisible()) dialog->reject(); });
                auto* accept = dialog->findChild<QPushButton*>("pluginThemeApply");
                QVERIFY(accept && accept->isEnabled());
                accept->click();
                QVERIFY(!dialog->isVisible());
            });
            themes->click();
            QCOMPARE(savedMode(), Mode::light);
            QCOMPARE(pluginSeeds().primary, QColor(index == 0 ? "#006a61" : "#123456"));
            QCOMPARE(pluginSeeds().secondary, index < 2 ? QColor("#a2e8d3") : QColor{});
            QCOMPARE(pluginSeeds().enabled, index == 1 || index == 2);
            QCOMPARE(duotoneSeeds().primary, QColor("#7647ae"));
            QCOMPARE(duotoneSeeds().secondary, QColor("#008675"));
            QVERIFY(savedSeeds() == (index == 0 ? duotoneSeeds() : pluginSeeds()));
            QCOMPARE(qApp->palette().color(QPalette::Accent), monetPalette(Mode::light, savedSeeds()).accent);
            ++index;
        }
    }

    void extensionBrowserFollowsExternalChanges() {
        using namespace ffmpegpp::app::extensions;
        FixtureNetwork network;
        QTemporaryDir root, other;
        QVERIFY(root.isValid() && other.isValid());
        QSettings settings;
        settings.setValue("plugins/root", root.path());
        const auto id = installPluginPackage(root.path(), fixtureThemePackage(fixtureThemeManifest()));
        std::unique_ptr<QWidget> browser(createExtensionPage(nullptr, {}, &network));
        browser->resize(900, 540);
        browser->show();
        const auto change = [] {
            constexpr auto name = "ffmpegppPluginCatalogRevision";
            qApp->setProperty(name, qApp->property(name).toULongLong() + 1);
        };
        const auto state = [&] {
            for (auto* item : browser->findChildren<QCheckBox*>("extensionTogglePlugin"))
                if (item->isVisible()) return item->isChecked() ? 1 : 0;
            return -1;
        };
        QTRY_COMPARE(state(), 0);
        setPluginEnabled(root.path(), id, true);
        change();
        QTRY_COMPARE(state(), 1);
        capture(*browser, "installed-themes");
        settings.setValue("plugins/root", other.path());
        change();
        QTRY_COMPARE(state(), -1);
        QCOMPARE(browser->findChild<ExtensionService*>()->installedRoot(), other.path());
        settings.setValue("plugins/root", root.path());
        change();
        QTRY_COMPARE(state(), 1);
        removePlugin(root.path(), id);
        change();
        QTRY_COMPARE(state(), -1);
        QVERIFY(network.urls.isEmpty());
    }

    void marketplaceWindowCaption() {
        using namespace ffmpegpp::app::extensions;
        using ffmpegpp::theme::Mode;
        FixtureNetwork network;
        QTemporaryDir root;
        QVERIFY(root.isValid());
        QSettings settings;
        settings.setValue("plugins/root", root.path());
        const auto prefs = prepareMarketplace(settings, network);
        const auto restore = qScopeGuard([] {
            applyApplicationLanguage("zh");
            ffmpegpp::theme::applyDark(*qApp);
        });
        MainWindow window(nullptr, &network);
        window.move(0, 0);
        window.show();
        window.activateWindow();
        auto* bar = window.menuBar();
        auto* view = bar->findChild<QMenu*>("shell_menu_view");
        auto* market = bar->findChild<QAction*>("shell_marketplace");
        auto* sources = bar->findChild<QMenu*>("shell_menu_sources");
        auto* back = bar->findChild<QToolButton*>("shell_back");
        auto* gear = bar->findChild<QToolButton*>("window_settings");
        QVERIFY(view && market && sources && back && gear);
        QVERIFY(!market->isVisible() && !sources->menuAction()->isVisible());
        gear->click();
        auto* preferences = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(preferences && preferences->isVisible());
        auto* enable = preferences->findChild<QCheckBox*>("settings_plugins_enabled");
        auto* returnToShell = preferences->menuBar()->findChild<QToolButton*>("window_back");
        QVERIFY(enable && !enable->isChecked() && returnToShell);
        enable->click();
        returnToShell->click();
        QTRY_VERIFY(window.isActiveWindow());
        QVERIFY(view->actions().contains(market) && market->isVisible());
        market->trigger();
        auto* browser = window.findChild<QWidget*>("extension_page");
        QVERIFY(browser && browser->isVisible());
        auto* tab = browser->findChild<QToolButton*>("extensionMarket");
        auto* load = browser->findChild<QPushButton*>("extensionPrimary");
        QVERIFY(tab && tab->isChecked() && load && load->isEnabled());
        QVERIFY(network.urls.isEmpty());
        load->click();
        const auto cardCount = [browser] {
            int visible = 0;
            for (auto* card : browser->findChildren<QFrame*>("extensionCard"))
                if (card->isVisible()) ++visible;
            return visible;
        };
        QTRY_COMPARE(cardCount(), 6);
        gear->click();
        QVERIFY(preferences->isVisible());
        returnToShell->click();
        QTRY_VERIFY(window.isActiveWindow());
        QVERIFY(tab->isChecked() && cardCount() == 6);
        for (const auto mode : {Mode::gray, Mode::light}) {
            ffmpegpp::theme::apply(*qApp, mode);
            for (const auto size : {QSize(1100, 570), QSize(760, 500)}) {
                window.resize(size);
                QCoreApplication::processEvents();
                QCOMPARE(window.size(), size);
                QTRY_COMPARE(cardCount(), 6);
                QVERIFY(bar->isVisible() && !bar->isNativeMenuBar() && back->isVisible());
                QVERIFY(sources->menuAction()->isVisible() && !view->menuAction()->isVisible());
                const auto rect = bar->actionGeometry(sources->menuAction());
                QVERIFY(!rect.isEmpty() && bar->rect().contains(rect));
                QVERIFY(back->mapTo(bar, back->rect().topRight()).x() < rect.left());
                int right = rect.right();
                for (const auto* name : {"window_settings", "window_minimize", "window_maximize", "window_close"}) {
                    auto* button = bar->findChild<QToolButton*>(name);
                    QVERIFY(button && button->isVisible());
                    const QRect control(button->mapTo(bar, QPoint()), button->size());
                    QVERIFY(right < control.left() && bar->rect().contains(control));
                    right = control.right();
                }
                const auto filename = QStringLiteral("marketplace-%1-%2").arg(ffmpegpp::theme::modeId(mode)).arg(size.width());
                capture(window, filename);
                QTest::mouseClick(bar, Qt::LeftButton, {}, rect.center());
                QTRY_VERIFY(sources->isVisible());
                const auto actions = sources->actions();
                QCOMPARE(actions.size(), 5);
                for (int i = 0; i < prefs.sources.size(); ++i) {
                    const auto key = prefs.sources[i].key();
                    QCOMPARE(actions[i]->data().toString(), key);
                    QVERIFY(actions[i]->isCheckable() && actions[i]->isEnabled());
                    QCOMPARE(actions[i]->isChecked(), !prefs.unchecked.contains(key));
                }
                QCOMPARE(actions.last()->objectName(), QStringLiteral("extensionAddSource"));
                capture(window, filename + "-sources", sources);
                QTest::keyClick(sources, Qt::Key_Escape);
                QTRY_VERIFY(!sources->isVisible());
            }
        }
        QVERIFY(applyApplicationLanguage("en"));
        QCOMPARE(sources->title(), QStringLiteral("Sources(&S)"));
        // QTranslator posts LanguageChange, which replaces cards on the next event loop.
        QCoreApplication::processEvents();
        QTRY_COMPARE(cardCount(), 6);
        window.activateWindow();
        QTRY_VERIFY(window.isActiveWindow());
        window.setFocus();
        // Give the keyboard-opened popup a known pointer origin, even on
        // platforms that have not received any native mouse events yet.
        const auto origin = bar->actionGeometry(sources->menuAction()).center();
        QTest::mouseMove(window.windowHandle(), bar->mapTo(&window, origin));
        QTest::keyClick(&window, Qt::Key_S);
        QTRY_VERIFY(sources->isVisible());
        QCOMPARE(sources->actions().last()->text(), QStringLiteral("Add source"));
        capture(window, "marketplace-en-sources", sources);
        auto* audioSource = sources->actions().at(1);
        const auto itemCenter = sources->actionGeometry(audioSource).center();
        QVERIFY(audioSource->isChecked() && audioSource->isEnabled());
        QCOMPARE(sources->actionAt(itemCenter), audioSource);
        QSignalSpy toggled(audioSource, &QAction::triggered);
        QVERIFY(QTest::qWaitForWindowExposed(sources));
        QTest::mouseMove(sources->windowHandle(), itemCenter);
        QTRY_COMPARE(sources->activeAction(), audioSource);
        QTest::mouseClick(sources->windowHandle(), Qt::LeftButton, {}, itemCenter);
        QTRY_COMPARE(toggled.size(), 1);
        QTRY_VERIFY(loadMarketPreferences(settings).unchecked.contains(prefs.sources[1].key()));
        QCOMPARE(network.urls.size(), 4);
        back->click();
        QVERIFY(!sources->menuAction()->isVisible() && sources->actions().isEmpty());
        QVERIFY(view->menuAction()->isVisible());
        market->trigger();
        gear->click();
        enable->click();
        QVERIFY(!market->isVisible() && !sources->menuAction()->isVisible());
        QVERIFY(!window.findChild<QWidget*>("extension_page"));
        QVERIFY(!window.editorWindow()->isVisible());
        QCOMPARE(network.urls.size(), 4);
    }

    void extensionCardTextRemainsComplete() {
        using namespace ffmpegpp::app::extensions;
        FixtureNetwork network;
        QSettings settings;
        prepareMarketplace(settings, network);
        const QString name = QStringLiteral("完整插件名称 Full plugin name ") + QString(60, QLatin1Char('W'));
        const QString summary = QStringLiteral("这段描述需要完整显示并随卡片宽度换行。 A detailed plugin description that remains visible. ").repeated(4);
        for (auto& bytes : network.responses) {
            auto object = QJsonDocument::fromJson(bytes).object();
            if (!object.value("modules").isArray()) continue;
            auto modules = object.value("modules").toArray();
            for (qsizetype i = 0; i < modules.size(); ++i) {
                auto module = modules[i].toObject();
                module["name"] = name;
                module["summary"] = summary;
                modules[i] = module;
            }
            object["modules"] = modules;
            bytes = QJsonDocument(object).toJson();
        }
        std::unique_ptr<QWidget> browser(createExtensionPage(nullptr, {}, &network));
        browser->resize(640, 500);
        browser->show();
        browser->findChild<QToolButton*>("extensionMarket")->click();
        browser->findChild<QPushButton*>("extensionPrimary")->click();
        QTRY_COMPARE(browser->findChildren<QFrame*>("extensionCard").size(), 6);
        const auto cards = browser->findChildren<QFrame*>("extensionCard");
        QVERIFY(!cards.isEmpty());
        for (const int points : {12, 18}) {
            auto font = browser->font();
            font.setPointSize(points);
            browser->setFont(font);
            for (const int width : {640, 1070}) {
                browser->resize(width, 600);
                QCoreApplication::processEvents();
                for (auto* card : cards) {
                    auto* title = card->findChild<QLabel*>("extensionTitle");
                    auto* description = card->findChild<QLabel*>("extensionSummary");
                    QCOMPARE(title->text(), name);
                    QCOMPARE(description->text(), summary.simplified());
                    for (auto* label : {title, description}) {
                        QTRY_VERIFY(label->height() >= label->heightForWidth(label->width()));
                        QVERIFY(card->rect().contains(label->geometry()));
                    }
                }
            }
        }
        auto* selectedTab = browser->findChild<QToolButton*>("extensionMarket");
        auto* selection = browser->findChild<QWidget*>("extensionSelection");
        QVERIFY(selectedTab && selection);
        QTRY_COMPARE(selection->geometry(), selectedTab->geometry());
        capture(*browser, "marketplace-wrapped-text");
    }

    void extensionSourceLoadsCatalog() {
        using namespace ffmpegpp::app::extensions;
        FixtureNetwork network;
        const auto module = fixtureModule();
        const auto descriptor = fixtureDescriptor();
        const auto index = fixtureIndex(module);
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

        QSettings settings;
        const auto prefs = prepareMarketplace(settings, network);
        QVERIFY(loadMarketPreferences(settings) == prefs);
        std::unique_ptr<QWidget> browser(createExtensionPage(nullptr, {}, &network));
        browser->resize(1070, 570);
        browser->show();
        browser->findChild<QToolButton*>("extensionMarket")->click();
        QCoreApplication::processEvents();
        QCOMPARE(network.urls.size(), 2); // Routing and switching tabs never access the network.
        auto* transport = browser->findChild<ExtensionService*>();
        QSignalSpy stages(transport, &ExtensionService::stageChanged);
        browser->findChild<QPushButton*>("extensionPrimary")->click();
        QTRY_VERIFY(!transport->busy());
        QCOMPARE(stages.size(), 4);
        QCOMPARE(network.urls.size(), 6);
        QVERIFY(network.urls.at(2).contains("fixture.invalid"));
        QVERIFY(network.urls.at(4).contains("mirror.invalid"));
        const auto count = [&] {
            int shown = 0;
            for (auto* card : browser->findChildren<QFrame*>("extensionCard")) if (card->isVisible()) ++shown;
            return shown;
        };
        QTRY_COMPARE(count(), 6);
        for (auto* card : browser->findChildren<QFrame*>("extensionCard")) {
            if (!card->isVisible()) continue;
            auto* version = card->findChild<QLabel*>("extensionVersion");
            auto* description = card->findChild<QLabel*>("extensionSummary");
            QVERIFY(version && description);
            QCOMPARE(description->text(), description->accessibleName());
            QVERIFY(description->wordWrap() && description->hasHeightForWidth());
            auto* title = card->findChild<QLabel*>("extensionTitle");
            QVERIFY(title && title->wordWrap() && title->hasHeightForWidth());
            QCOMPARE(title->text(), title->accessibleName());
            QVERIFY(version->height() <= 24);
            QVERIFY(version->fontMetrics().height() < description->fontMetrics().height());
            QVERIFY(version->height() >= version->fontMetrics().height() + 3);
            QVERIFY(version->width() >= version->fontMetrics().horizontalAdvance(version->text()) + 12);
            QVERIFY(version->y() >= 14 && card->width() - version->geometry().right() >= 16);
            QVERIFY(description->x() >= 16);
            auto* install = card->findChild<QToolButton*>("extensionInstallModule");
            QVERIFY(install && install->width() == install->height() && install->height() == 36);
            if (install->isEnabled()) {
                QVERIFY(version->text().startsWith("1."));
                QVERIFY(version->toolTip().contains(">=5."));
            }
        }
        capture(*browser, "zh-marketplace");
        {
            const auto restoreTheme = qScopeGuard([] { ffmpegpp::theme::applyDark(*qApp); });
            ffmpegpp::theme::apply(*qApp, ffmpegpp::theme::Mode::light);
            QCoreApplication::processEvents();
            QTRY_COMPARE(count(), 6);
            capture(*browser, "zh-marketplace-light");
        }
        auto* filter = browser->findChild<QLineEdit*>("extensionSearchField");
        filter->setText(QStringLiteral("GAIN"));
        QTRY_COMPARE(count(), 1);
        filter->setText(QStringLiteral("poster lab"));
        QTRY_COMPARE(count(), 1);
        filter->setText(QStringLiteral("画幅裁剪"));
        QTRY_COMPARE(count(), 1);
        for (auto* card : browser->findChildren<QFrame*>("extensionCard")) {
            if (!card->isVisible()) continue;
            QVERIFY(!card->findChild<QToolButton*>("extensionInstallModule")->isEnabled());
            QCOMPARE(card->findChild<QLabel*>("extensionVersion")->text(), QStringLiteral("API 不兼容"));
        }
        filter->setText(QStringLiteral("字幕"));
        QTRY_COMPARE(count(), 1);
        filter->setText(QStringLiteral("org.example.module0"));
        QTRY_COMPARE(count(), 2); // Matching IDs in different catalogs are intentionally distinct.
        filter->clear();
        browser->resize(640, 480);
        QTRY_COMPARE(count(), 6);
        const auto* viewport = browser->findChild<QScrollArea*>();
        QTRY_VERIFY(viewport->verticalScrollBar()->maximum() > 0);
        for (auto* card : browser->findChildren<QFrame*>("extensionCard")) {
            if (!card->isVisible()) continue;
            QVERIFY(viewport->viewport()->width() > card->geometry().right());
            QVERIFY(card->height() >= card->minimumSizeHint().height());
            for (auto* text : {card->findChild<QLabel*>("extensionTitle"), card->findChild<QLabel*>("extensionSummary")}) {
                QCOMPARE(text->text(), text->accessibleName());
                QVERIFY(text->height() >= text->heightForWidth(text->width()));
            }
            QVERIFY(card->rect().contains(card->findChild<QToolButton*>("extensionInstallModule")->geometry()));
        }
        capture(*browser, "zh-marketplace-640");
        QMenu menu;
        populateExtensionSourceMenu(browser.get(), &menu);
        menu.actions().at(1)->trigger();
        QCOMPARE(count(), 0);
        QVERIFY(loadMarketPreferences(settings).unchecked.contains(prefs.sources.at(1).key()));
        QCOMPARE(network.urls.size(), 6);

        QJsonArray batch;
        for (int i = 0; i < 25; ++i) {
            auto item = module;
            item["id"] = QStringLiteral("org.example.plugin%1").arg(i);
            batch.append(item);
        }
        auto data = index;
        data["modules"] = batch;
        network.responses << QJsonDocument(descriptor).toJson() << QJsonDocument(data).toJson();
        auto* refresh = browser->findChild<QToolButton*>("extensionRefresh");
        refresh->click();
        QTRY_COMPARE(count(), 24);
        browser->findChild<QToolButton*>("extensionNext")->click();
        QTRY_COMPARE(count(), 1);
        browser->findChild<QToolButton*>("extensionPrevious")->click();
        QTRY_COMPARE(count(), 24);
        QCOMPARE(network.urls.size(), 8);

        // Cancel the first request before its reply arrives. The second source must stay idle.
        menu.actions().at(1)->trigger();
        refresh->click();
        QVERIFY(transport->busy());
        browser->findChild<QToolButton*>("extensionCancelRequest")->click();
        QCoreApplication::processEvents();
        QVERIFY(!transport->busy() && refresh->isEnabled());
        QCOMPARE(network.urls.size(), 9);
        QCOMPARE(count(), 0);
        auto* status = browser->findChild<QLabel*>("extensionStatus");
        QVERIFY(status->accessibleName().contains(QStringLiteral("已取消")));
        QCOMPARE(browser->findChild<QLabel*>("extensionEmpty")->text(), QStringLiteral("已取消读取"));
        browser->findChild<QToolButton*>("extensionLocal")->click();
        browser->findChild<QToolButton*>("extensionMarket")->click();
        QVERIFY(status->accessibleName().contains("0/2"));
        QVERIFY(status->accessibleName().contains(QStringLiteral("已取消")));

        // One working catalog plus an unavailable mirror. Retain the good cards
        // and the failure state even after leaving and reopening the marketplace.
        network.responses << QJsonDocument(descriptor).toJson() << QJsonDocument(index).toJson();
        refresh->click();
        QTRY_VERIFY(!transport->busy());
        QTRY_COMPARE(count(), 1);
        browser->findChild<QToolButton*>("extensionLocal")->click();
        browser->findChild<QToolButton*>("extensionMarket")->click();
        QTRY_COMPARE(count(), 1);
        QVERIFY(status->accessibleName().contains("1/2"));
        QVERIFY(status->accessibleName().contains(QStringLiteral("失败")));

        // The release descriptor and checksum file must never report a package
        // download percentage. Reject a bad checksum before any installation.
        const QJsonObject package{{"name", "fixture.fppplugin"}, {"size", 1}, {"browser_download_url", "https://fixture.invalid/package"}};
        const QJsonObject checksum{{"name", "fixture.fppplugin.sha256"}, {"size", 64}, {"browser_download_url", "https://fixture.invalid/digest"}};
        const QJsonObject release{{"tag_name", "v1.0.0"}, {"assets", QJsonArray{package, checksum}}};
        network.responses << QJsonDocument(release).toJson() << QByteArray("x") << QByteArray(64, '0');
        auto* progress = browser->findChild<QProgressBar*>();
        QList<int> maxima;
        QStringList descriptionsSeen;
        connect(transport, &ExtensionService::downloadProgress, this, [&] {
            maxima << progress->maximum();
            descriptionsSeen << status->accessibleName();
        });
        QTimer::singleShot(0, browser.get(), [] {
            auto* dialog = qobject_cast<QMessageBox*>(QApplication::activeModalWidget());
            QVERIFY(dialog);
            dialog->button(QMessageBox::Yes)->click();
        });
        for (auto* button : browser->findChildren<QToolButton*>("extensionInstallModule"))
            if (button->isVisible()) { button->click(); break; }
        QTRY_VERIFY(!transport->busy());
        QCOMPARE(maxima, QList<int>({0, 100, 0}));
        QVERIFY(!descriptionsSeen.first().contains('%'));
        QVERIFY(descriptionsSeen.at(1).contains("100%"));
        QVERIFY(!descriptionsSeen.last().contains('%'));
        QVERIFY(status->accessibleName().contains("SHA-256"));
        QVERIFY(progress->isHidden() && refresh->isEnabled());
    }
    void extensionSourceMenuAndEditor() {
        using namespace ffmpegpp::app::extensions;
        QSettings settings;
        settings.setValue(marketPreferencesKey, QByteArrayLiteral(R"({"version":1,"hide_source_warning":false,"sources":[]})"));
        std::unique_ptr<QWidget> browser(createExtensionPage(nullptr, {}));
        browser->show();
        QMenu menu;
        populateExtensionSourceMenu(browser.get(), &menu);
        QCOMPARE(menu.actions().size(), 3);
        QVERIFY(menu.actions().first()->isChecked());
        const auto secret = QUuid::createUuid().toString(QUuid::WithoutBraces);
        QTimer::singleShot(0, browser.get(), [&] {
            auto* dialog = browser->findChild<QDialog*>("extensionSourceEditor");
            QVERIFY(dialog);
            QTimer::singleShot(3000, dialog, &QDialog::reject);
            dialog->findChild<QLineEdit*>("extensionSourceName")->setText("A & B");
            auto* url = dialog->findChild<QLineEdit*>("extensionSourceUrl");
            auto* key = dialog->findChild<QLineEdit*>("extensionSourceKey");
            url->setText("https://fixture.invalid/repo.json");
            QVERIFY(!key->isEnabled());
            url->setText("https://github.com/example/catalog");
            QVERIFY(key->isEnabled());
            QCOMPARE(key->echoMode(), QLineEdit::Password);
            capture(*dialog, "zh-extension-source");
            key->setText(secret);
            dialog->findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Save)->click();
        });
        menu.actions().last()->trigger();
        const auto prefs = loadMarketPreferences(settings);
        QCOMPARE(prefs.sources.size(), 2);
        QCOMPARE(prefs.names.value(prefs.sources.last().key()), QStringLiteral("A & B"));
        QVERIFY(!settings.value(marketPreferencesKey).toByteArray().contains(secret.toUtf8()));
        QCOMPARE(credentials_->entries.size(), 1);
        populateExtensionSourceMenu(browser.get(), &menu);
        QCOMPARE(menu.actions().at(1)->text(), QStringLiteral("A && B"));

        // Another branch of the same repository shares its credential. Neither
        // a stale editor nor a failed keyring write may replace the existing key.
        const auto changedKey = QUuid::createUuid().toString(QUuid::WithoutBraces);
        auto latest = prefs;
        latest.hideSourceWarning = true;
        for (bool conflict : {true, false}) {
            credentials_->denyWrites = !conflict;
            populateExtensionSourceMenu(browser.get(), &menu);
            QTimer::singleShot(0, browser.get(), [&] {
                auto* dialog = browser->findChild<QDialog*>("extensionSourceEditor");
                QVERIFY(dialog);
                QTimer::singleShot(5000, dialog, &QDialog::reject);
                dialog->findChild<QLineEdit*>("extensionSourceUrl")->setText("https://github.com/example/catalog");
                dialog->findChild<QLineEdit*>("extensionSourceRef")->setText("preview");
                dialog->findChild<QLineEdit*>("extensionSourceKey")->setText(changedKey);
                if (conflict) saveMarketPreferences(settings, latest);
                dialog->findChild<QDialogButtonBox*>()->button(QDialogButtonBox::Save)->click();
                QTRY_VERIFY_WITH_TIMEOUT(dialog->isEnabled(), 2000);
                const auto error = dialog->findChild<QLabel*>("extensionSourceError")->text();
                QVERIFY(!error.isEmpty() && !error.contains(changedKey));
                dialog->reject();
            });
            menu.actions().last()->trigger();
            QVERIFY(loadMarketPreferences(settings) == latest);
            QVERIFY(credentials_->entries.size() == 1 && credentials_->entries.cbegin().value() == secret);
            QVERIFY(!settings.value(marketPreferencesKey).toByteArray().contains(changedKey.toUtf8()));
        }
        credentials_->denyWrites = false;
        const auto damaged = QByteArrayLiteral("{\"version\":1,\"hide_source_warning\":false,\"sources\":[{\"location\":\"https://fixture.invalid/repo.json\",\"ref\":\"main\",\"selected\":\"no\"}]}");
        settings.setValue(marketPreferencesKey, damaged);
        populateExtensionSourceMenu(browser.get(), &menu);
        QVERIFY(!menu.actions().last()->isEnabled());
        QCOMPARE(settings.value(marketPreferencesKey).toByteArray(), damaged);
    }
    void extensionInstalledCards() {
        QTemporaryDir root;
        QVERIFY(root.isValid());
        QSettings().setValue("plugins/root", root.path());
        QJsonArray list;
        const QStringList names{QStringLiteral("音量增益"), QStringLiteral("响度标准化"), QStringLiteral("封面提取"), QStringLiteral("分轨导出")};
        const QStringList summaries{QStringLiteral("调整音轨增益"), QStringLiteral("统一片段播放响度"), QStringLiteral("从视频中提取封面"), QStringLiteral("分离并导出多声道音频")};
        for (int i = 0; i < names.size(); ++i) {
            const QJsonObject basic{{"Name", names.at(i)}, {"Summary", summaries.at(i)}, {"Version", QStringLiteral("1.%1.0").arg(i)}};
            const QJsonObject manifest{{"id", QStringLiteral("org.example.plugin%1").arg(i)}, {"Basic_info", basic}};
            const QJsonObject version{{"manifest", manifest}, {"directory", "v_" + QUuid::createUuid().toString(QUuid::WithoutBraces)}};
            list.append(QJsonObject{{"version", version}, {"enabled", i % 2 == 0}, {"granted_permissions", QJsonArray{}}});
        }
        QFile registry(root.filePath("registry.json"));
        QVERIFY(registry.open(QIODevice::WriteOnly));
        registry.write(QJsonDocument(QJsonObject{{"format_version", 1}, {"plugins", list}}).toJson());
        registry.close();
        std::unique_ptr<QWidget> browser(createExtensionPage(nullptr, {}));
        browser->resize(892, 508);
        browser->show();
        QCoreApplication::processEvents();
        capture(*browser, "zh-plugins-local");
        QCheckBox* first = nullptr;
        for (auto* toggle : browser->findChildren<QCheckBox*>("extensionTogglePlugin"))
            if (toggle->isVisible()) { first = toggle; break; }
        QVERIFY(first && first->isChecked());
        first->click();
        QVERIFY(!extensions::installedPlugins(root.path()).first().enabled);
        QVERIFY(applyApplicationLanguage("en"));
        QCoreApplication::processEvents();
        QVERIFY(browser->findChild<QLineEdit*>("extensionSearchField")->placeholderText().startsWith("Search plugins"));
    }
    void readyStatusAndOutputMessages() {
        QVERIFY(applyApplicationLanguage("en"));
        MainWindow window;
        window.resize(760, 500);
        window.show();
        window.navigateTo(2);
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
            QCOMPARE(fileMenu->title(), QStringLiteral("File(&F)"));
            QCOMPARE(shellFile->title(), QStringLiteral("File(&F)"));
            QCOMPARE(gear->accessibleName(), QStringLiteral("Settings"));
            QCOMPARE(navigation->currentItem()->toolTip(), QStringLiteral("Configurations"));
            auto* page = window.findChild<QScrollArea*>("configuration_page");
            QVERIFY(page);
            QCOMPARE(page->horizontalScrollBar()->maximum(), 0);
            QCOMPARE(page->findChild<QLabel*>("page_description")->text(), QStringLiteral("Open a saved graph, resume recent work or import FPPX."));
            auto* open = page->findChild<QPushButton*>("configuration_open");
            auto* import = page->findChild<QPushButton*>("configuration_import");
            fits(open); fits(import); fits(page->findChild<QPushButton*>("configuration_restore_draft"));
            QCOMPARE(open->text(), QStringLiteral("Open configuration"));
            QCOMPARE(import->text(), QStringLiteral("Import FPPX file"));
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
            QCOMPARE(open->text(), QStringLiteral("打开配置"));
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
    void shortcutScopesPreserveLegacyBindings() {
        QSettings settings;
        settings.setValue("editor/shortcuts/fit", QStringList{"F"});
        settings.setValue("editor/shortcuts/probeMode", QStringList{"Ctrl+D"});
        settings.setValue("shortcuts/project_search", QStringList{"Ctrl+I"});
        settings.setValue("shortcuts/queue_stop_all", QStringList{});
        auto all = readShellShortcuts(settings);
        QCOMPARE(all.value("canvas.fit").value(0), QKeySequence("Ctrl+0"));
        QCOMPARE(all.value("canvas.probeMode").value(0), QKeySequence("Ctrl+D"));
        QVERIFY(all.value("canvas.duplicate").isEmpty());
        QCOMPARE(all.value("project_search").value(0), QKeySequence("Ctrl+I"));
        QVERIFY(all.value("project_invert_selection").isEmpty());
        QVERIFY(all.value("queue_stop_all").isEmpty());
        QCOMPARE(readEditorPreferences(settings).shortcuts.value("probeMode").first(), QKeySequence("Ctrl+D"));
        QVERIFY(shellShortcutErrors(all).isEmpty());
        all["editor_action_save"] = {QKeySequence("Ctrl+I")}; // Tasks own this key in a separate window.
        QVERIFY(shellShortcutErrors(all).isEmpty());
        all["editor_action_save"] = {QKeySequence("Ctrl+D")};
        QVERIFY(!shellShortcutErrors(all).isEmpty());
        all["editor_action_save"] = {QKeySequence("Ctrl+S")};
        all["home_search"] = {QKeySequence("F")};
        QVERIFY(!writeShellShortcuts(all));
        all["home_search"] = {QKeySequence("Ctrl+1")};
        QVERIFY(!writeShellShortcuts(all));
        QCOMPARE(readShellShortcuts().value("home_search").first(), QKeySequence("Ctrl+S"));
    }
    void searchDefaultsPreserveSavedBindingsAndSaveScopes() {
        QSettings settings;
        const auto defaults = readShellShortcuts(settings);
        for (const auto* id : {"home_search", "extensionSearchField", "settings_search"})
            QCOMPARE(defaults.value(id).first(), QKeySequence("Ctrl+S"));
        QVERIFY(defaults.value("home_search").contains(QKeySequence("Ctrl+K")));
        QVERIFY(defaults.value("extensionSearchField").contains(QKeySequence("Ctrl+F")));
        QVERIFY(defaults.value("settings_search").contains(QKeySequence("Ctrl+F")));
        QCOMPARE(defaults.value("editor_action_save").first(), QKeySequence("Ctrl+S"));
        QCOMPARE(defaults.value("quick_mode_save").first(), QKeySequence("Ctrl+S"));
        QVERIFY(shellShortcutErrors(defaults).isEmpty());
        settings.setValue("shortcuts/home_search", QStringList{"Ctrl+J"});
        settings.setValue("shortcuts/extensionSearchField", QStringList{});
        settings.setValue("shortcuts/settings_search", QStringList{"Ctrl+F"});
        const auto saved = readShellShortcuts(settings);
        QCOMPARE(saved.value("home_search"), QList<QKeySequence>{QKeySequence("Ctrl+J")});
        QVERIFY(saved.value("extensionSearchField").isEmpty());
        QCOMPARE(saved.value("settings_search"), QList<QKeySequence>{QKeySequence("Ctrl+F")});
    }
    void pluginCaptionSearchTracksPageLifecycle() {
        FixtureNetwork network;
        MainWindow window(nullptr, &network);
        window.resize(1180, 760);
        window.setPluginsEnabled(true);
        window.show();
        window.activateWindow();
        window.openPlugins();
        auto* browser = window.findChild<QWidget*>("extension_page");
        QPointer<QLineEdit> field = extensionSearchField(browser);
        QVERIFY(field && browser);
        QTRY_VERIFY(field->isVisible());
        QCOMPARE(field->parentWidget(), window.menuBar());
        QVERIFY(!browser->findChild<QLineEdit*>("extensionSearchField"));
        QVERIFY(window.menuBar()->rect().contains(field->geometry()));
        QVERIFY(qAbs(field->geometry().center().x() - window.menuBar()->rect().center().x()) <= 2);
        auto* back = window.findChild<QToolButton*>("shell_back");
        QVERIFY(back);
        back->setFocus();
        QTRY_VERIFY(back->hasFocus());
        QTest::keyClick(back, Qt::Key_S, Qt::ControlModifier);
        QTRY_VERIFY(field->hasFocus());
        field->setText("example");
        QTest::keyClick(field, Qt::Key_S, Qt::ControlModifier);
        QCOMPARE(field->selectedText(), QStringLiteral("example"));
        QTest::qWait(200);
        capture(window, "plugin-caption-search");
        window.resize(760, 500);
        QCoreApplication::processEvents();
        QVERIFY(field->isVisible());
        QVERIFY(window.menuBar()->rect().contains(field->geometry()));
        capture(window, "plugin-caption-search-760");
        auto* skills = browser->findChild<QToolButton*>("extensionSkills");
        auto* local = browser->findChild<QToolButton*>("extensionLocal");
        QVERIFY(skills && local);
        skills->click();
        window.resize(1180, 760);
        QTRY_COMPARE(field->placeholderText(), localize(QStringLiteral("搜索技能名称或标识符")));
        local->click();
        window.resize(760, 500);
        QTRY_COMPARE(field->placeholderText(), localize(QStringLiteral("搜索插件、作者或标识符")));
        window.navigateTo(3);
        QVERIFY(field->isHidden());
        auto* settingsSearch = window.findChild<QLineEdit*>("settings_search");
        QVERIFY(settingsSearch && settingsSearch->isVisible());
        back->setFocus();
        QTest::keyClick(back, Qt::Key_S, Qt::ControlModifier);
        QTRY_VERIFY(settingsSearch->hasFocus());
        window.navigateTo(6);
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        QTRY_VERIFY(field.isNull());
        window.openPlugins("Studio");
        auto* replacement = extensionSearchField(window.findChild<QWidget*>("extension_page"));
        QVERIFY(replacement && replacement->isVisible());
        QCOMPARE(replacement->parentWidget(), window.menuBar());
        QCOMPARE(replacement->text(), QStringLiteral("Studio"));
        window.setPluginsEnabled(false);
        // A detached page can receive theme events before deleteLater runs.
        ffmpegpp::theme::apply(*qApp, ffmpegpp::theme::Mode::light);
        ffmpegpp::theme::applyDark(*qApp);
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        QTRY_VERIFY(!window.findChild<QLineEdit*>("extensionSearchField"));
        QVERIFY(network.urls.isEmpty());
    }
    void searchShortcutCanBeChangedFromSettings() {
        MainWindow window;
        window.show();
        window.activateWindow();
        auto* home = window.findChild<QPushButton*>("home_tasks");
        auto* homeSearch = window.findChild<QLineEdit*>("home_search");
        QVERIFY(home && homeSearch);
        home->setFocus();
        QTRY_VERIFY(home->hasFocus());
        QTest::keyClick(home, Qt::Key_S, Qt::ControlModifier);
        QTRY_VERIFY(homeSearch->hasFocus());
        window.openSettingsWindow("shortcuts");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        auto* scopes = settings->findChild<QComboBox*>("shortcut_scope");
        auto* save = settings->findChild<QPushButton*>("shell_shortcuts_save");
        auto* settingsSearch = settings->findChild<QLineEdit*>("settings_search");
        QVERIFY(scopes && save && settingsSearch);
        scopes->setCurrentIndex(scopes->findData(settingsShortcutScope));
        auto* binding = settings->findChild<QKeySequenceEdit*>("shortcut_settings_search");
        QVERIFY(binding);
        QCOMPARE(binding->keySequence(), QKeySequence("Ctrl+S"));
        binding->setFocus();
        QTest::keyClick(binding, Qt::Key_J, Qt::ControlModifier);
        QCOMPARE(binding->keySequence(), QKeySequence("Ctrl+J"));
        QVERIFY(!settingsSearch->hasFocus());
        QVERIFY(save->isEnabled());
        save->click();
        QCOMPARE(readShellShortcuts().value("settings_search").first(), QKeySequence("Ctrl+J"));
        scopes->setFocus();
        QTRY_VERIFY(scopes->hasFocus());
        QTest::keyClick(scopes, Qt::Key_S, Qt::ControlModifier);
        QVERIFY(!settingsSearch->hasFocus());
        QTest::keyClick(scopes, Qt::Key_J, Qt::ControlModifier);
        QTRY_VERIFY(settingsSearch->hasFocus());
        settingsSearch->setText("快捷键");
        QTest::keyClick(settingsSearch, Qt::Key_J, Qt::ControlModifier);
        QCOMPARE(settingsSearch->selectedText(), QStringLiteral("快捷键"));
        settingsSearch->clear();
        QTest::qWait(200);
        capture(*settings, "search-shortcut-settings");
    }
    void scopedShortcutsUpdateOpenWindows() {
        MainWindow window;
        window.show();
        auto* editor = window.editorWindow();
        auto* first = window.editor();
        auto* second = editor->createDocumentTab();
        window.openSettingsWindow("shortcuts");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings);
        auto* section = settings->findChild<QComboBox*>("settings_section");
        auto* scopes = settings->findChild<QComboBox*>("shortcut_scope");
        auto* save = settings->findChild<QPushButton*>("shell_shortcuts_save");
        auto* reset = settings->findChild<QPushButton*>("shell_shortcuts_reset");
        auto* status = settings->findChild<QLabel*>("shell_shortcuts_status");
        auto* filter = settings->findChild<QLineEdit*>("shortcut_filter");
        auto* shortcuts = settings->findChild<QFrame*>("settings_shell_shortcuts");
        QVERIFY(section && scopes && save && reset && status && filter && shortcuts);
        QCOMPARE(section->currentData().toString(), QStringLiteral("shortcuts"));
        QCOMPARE(scopes->currentData().toInt(), 7);
        QTRY_VERIFY(scopes->isVisible() && !scopes->visibleRegion().isEmpty());
        QVERIFY(!settings->findChild<QWidget*>("settings_editor_preferences")->isVisible());
        capture(*settings, "shortcuts-home");
        auto* home = settings->findChild<QKeySequenceEdit*>("shortcut_home_search");
        QVERIFY(home && home->isVisible());
        home->setFocus();
        QTest::keyClick(home, Qt::Key_N, Qt::ControlModifier);
        QTRY_VERIFY(status->text().contains("Ctrl+N") && !save->isEnabled());
        home->setKeySequence(QKeySequence("Ctrl+J"));
        QVERIFY(save->isEnabled());
        scopes->setCurrentIndex(scopes->findData(editorShortcutScope));
        auto* fit = settings->findChild<QKeySequenceEdit*>("shortcut_canvas.fit");
        auto* undo = settings->findChild<QKeySequenceEdit*>("shortcut_canvas.undo");
        auto* grid = settings->findChild<QKeySequenceEdit*>("shortcut_editor_action_toggle_grid");
        QVERIFY(fit && undo && grid);
        filter->setText(QStringLiteral("画布"));
        QVERIFY(!fit->isHidden() && !fit->parentWidget()->isHidden());
        QVERIFY(undo->parentWidget()->isHidden());
        fit->setKeySequence(QKeySequence("Ctrl+J"));
        grid->setKeySequence(QKeySequence("Ctrl+J"));
        QVERIFY(!save->isEnabled());
        grid->setKeySequence(QKeySequence("Ctrl+K"));
        QVERIFY(save->isEnabled());
        save->click();
        QVERIFY(!shortcuts->property("settingsPendingChanges").toBool());
        QCOMPARE(readShellShortcuts().value("home_search").first(), QKeySequence("Ctrl+J"));
        for (auto* document : {first, second}) {
            QCOMPARE(document->commands()->action("fit")->shortcut(), QKeySequence("Ctrl+J"));
            QCOMPARE(document->commands()->action("redo")->shortcuts().size(), 2);
        }
        QCOMPARE(editor->findChild<QAction*>("editor_action_toggle_grid")->shortcut(), QKeySequence("Ctrl+K"));
        QCOMPARE(editor->findChild<QAction*>("editor_action_fit")->shortcut(), QKeySequence("Ctrl+J"));
        settings->hide();
        window.activateWindow();
        auto* tasks = window.findChild<QPushButton*>("home_tasks");
        auto* field = window.findChild<QLineEdit*>("home_search");
        QVERIFY(tasks && field);
        tasks->setFocus();
        QTRY_VERIFY(tasks->hasFocus());
        QTest::keyClick(tasks, Qt::Key_K, Qt::ControlModifier);
        QVERIFY(!field->hasFocus());
        QTest::keyClick(tasks, Qt::Key_J, Qt::ControlModifier);
        QTRY_VERIFY(field->hasFocus());
        window.navigateTo(4);
        editor->activateWindow();
        second->canvas()->setFocus();
        QTRY_VERIFY(second->canvas()->hasFocus());
        const auto previous = second->canvas()->gridVisible();
        QTest::keyClick(second->canvas(), Qt::Key_K, Qt::ControlModifier);
        QCOMPARE(second->canvas()->gridVisible(), !previous);
        QLineEdit property(editor);
        property.show();
        property.setFocus();
        QTRY_VERIFY(property.hasFocus());
        QTest::keyClick(&property, Qt::Key_K, Qt::ControlModifier);
        QCOMPARE(second->canvas()->gridVisible(), !previous);
        property.hide();
        window.openSettingsWindow("shortcuts");
        reset->click();
        QVERIFY(save->isEnabled());
        save->click();
        QCOMPARE(readShellShortcuts().value("home_search").first(), QKeySequence("Ctrl+J"));
        QCOMPARE(editor->findChild<QAction*>("editor_action_fit")->shortcut(), QKeySequence("Ctrl+0"));
        QCoreApplication::processEvents();
        capture(*settings, "shortcuts-editor");
        settings->resize(640,480);
        QVERIFY(applyApplicationLanguage("en"));
        QCoreApplication::processEvents();
        QCOMPARE(scopes->currentText(), QStringLiteral("Node editor"));
        fits(save);
        fits(reset);
        auto* page = settings->findChild<QScrollArea*>("settings_page");
        QVERIFY(page && !page->horizontalScrollBar()->maximum());
        QVERIFY(page->findChildren<QScrollArea*>().isEmpty());
        capture(*settings, "shortcuts-small");
        filter->clear();
        // Wait for the expanded list to reach the outer page before scrolling.
        QTRY_VERIFY(page->verticalScrollBar()->maximum() > page->viewport()->height());
        auto* last = settings->findChild<QKeySequenceEdit*>("shortcut_canvas.undo");
        QVERIFY(last && last->isVisible());
        page->ensureWidgetVisible(last);
        QTRY_VERIFY(last->visibleRegion().contains(last->rect()));
        QCOMPARE(page->horizontalScrollBar()->maximum(), 0);
        QVERIFY(applyApplicationLanguage("zh"));
    }
    void sameShortcutFollowsCurrentPage() {
        MainWindow window;
        window.show();
        window.activateWindow();
        for (const auto& [route, target] : QList<QPair<int, QString>>{
                {0, "project_media_search"}, {1, "task_queue_search"}, {6, "log_search"}}) {
            window.navigateTo(route);
            auto* field = window.findChild<QLineEdit*>(target);
            QVERIFY(field);
            auto* back = window.findChild<QToolButton*>("shell_back");
            QVERIFY(back);
            back->setFocus();
            QTRY_VERIFY(back->hasFocus());
            QTest::keyClick(back, Qt::Key_F, Qt::ControlModifier);
            QTRY_VERIFY(field->hasFocus());
            QTest::keyClicks(field, "Speech");
            QCOMPARE(field->text(), QStringLiteral("Speech"));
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
        QTRY_VERIFY(!sidebar->isAncestorOf(search) && search->isVisible());
        toggle->click();
        QVERIFY(search->isVisible() && !sidebar->isAncestorOf(search));
        QCOMPARE(search->text(), QStringLiteral("editor"));
        toggle->click();
        QVERIFY(!sidebar->isAncestorOf(search));
        QCOMPARE(search->parentWidget(), window.menuBar());
        QVERIFY(qAbs(search->geometry().center().x() - window.menuBar()->rect().center().x()) <= 2);
    }
    void settingsSearchFindsDetailsAcrossSections() {
        MainWindow window;
        window.show();
        window.openSettingsWindow("ai");
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings);
        auto* search = settings->findChild<QLineEdit*>("settings_search");
        auto* section = settings->findChild<QComboBox*>("settings_section");
        QVERIFY(search && section);
        QCOMPARE(section->currentData().toString(),QStringLiteral("ai"));
        search->setText(QStringLiteral("草稿保存间隔"));
        auto* field = settings->findChild<QComboBox*>("settings_autosave_interval");
        auto* highlight = settings->findChild<QFrame*>("settings_search_highlight");
        QTRY_VERIFY(field && field->isVisible() && !field->visibleRegion().isEmpty());
        QTRY_VERIFY(highlight && highlight->isVisible());
        auto* scroll = settings->findChild<QScrollArea*>("settings_page");
        QVERIFY(scroll);
        QVERIFY(highlight->geometry().intersects(QRect(field->mapTo(scroll->viewport(),QPoint()),field->size())));
        search->setText(QStringLiteral("轮转备份"));
        QTRY_VERIFY(settings->findChild<QWidget*>("maintenance_settings_panel")->isVisible());
        QVERIFY(!searchSettingsPanels(QStringLiteral("轮转备份")).isEmpty());
        QSettings().setValue("ai/systemPrompt", "PrivateDraftShouldNeverBeIndexed");
        search->setText("PrivateDraftShouldNeverBeIndexed");
        QVERIFY(settings->findChild<QLabel*>("settings_empty")->isVisible());
        QTRY_VERIFY(!highlight->isVisible() || !highlight->isVisibleTo(settings));
        search->clear();
        QTRY_VERIFY(!field->isVisible());
        QCOMPARE(section->currentData().toString(),QStringLiteral("ai"));
        QVERIFY(builtInUiVocabulary("/tmp/PrivateDraftShouldNeverBeIndexed").isEmpty());
        QVERIFY(builtInUiVocabulary("草稿保存间隔").contains("Draft save interval"));
        capture(*settings,"settings-search-detail");
    }

    void settingsSelectorRowsStayHorizontal() {
        MainWindow window;
        window.show();
        window.openSettingsWindow(QStringLiteral("general"));
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings);
        auto* section = settings->findChild<QComboBox*>("settings_section");
        QVERIFY(section);
        const auto screen = settings->screen()->availableGeometry();
        settings->move(screen.topLeft());
        const QList<QPair<QString, QStringList>> groups{
            {"general", {"settings_monet_source", "settings_interface_theme", "settings_language_menu", "settings_plugin_language_menu"}},
            {"editor", {"settings_edit_mode", "settings_canvas_background", "settings_grid_style", "settings_canvas_pan_button", "settings_element_layout", "settings_gate_standard", "settings_autosave_interval"}},
            {"shortcuts", {"shortcut_scope"}}, {"updates", {"settings_update_source"}},
            {"ai", {"ai_provider_preset", "ai_protocol", "ai_model", "ai_approve_mode", "ai_graph_mode"}}
        };
        for (const int width : {qMin(760, screen.width()), 800, 1000}) {
            settings->resize(width, 640);
            for (const auto& [name, fields] : groups) {
                section->setCurrentIndex(section->findData(name));
                QCoreApplication::processEvents();
                for (const auto& field : fields) {
                    auto* combo = settings->findChild<QComboBox*>(field);
                    QVERIFY2(combo && combo->isVisible(), qPrintable(field));
                    QLabel* label = nullptr;
                    for (auto* candidate : combo->parentWidget()->findChildren<QLabel*>(QString(), Qt::FindDirectChildrenOnly))
                        if (candidate->buddy() == combo) label = candidate;
                    QVERIFY2(label && !label->text().isEmpty(), qPrintable(field));
                    QVERIFY2(label->geometry().right() < combo->x(), qPrintable(field));
                    QVERIFY2(label->geometry().contains(label->x(), combo->geometry().center().y()), qPrintable(field));
                    QVERIFY2(combo->parentWidget()->rect().contains(combo->geometry()), qPrintable(field));
                    QVERIFY2(combo->width() <= 264, qPrintable(field));
                    if (name == "general") {
                        auto* parent = combo->parentWidget();
                        QTRY_COMPARE(combo->geometry().right(), parent->rect().right() - parent->layout()->contentsMargins().right());
                        QVERIFY2(combo->width() >= 144 && combo->width() <= 184, qPrintable(field));
                    }
                    if (field == "settings_monet_source" && width <= screen.width()) {
                        QTest::mouseClick(combo, Qt::LeftButton);
                        auto* popup = combo->view()->window();
                        QTRY_VERIFY(popup->isVisible());
                        QCOMPARE(popup->x(), combo->mapToGlobal(QPoint()).x());
                        QCOMPARE(popup->width(), combo->width());
                        combo->hidePopup();
                    }
                }
            }
        }
    }
    void customMonetColors() {
        using namespace ffmpegpp::theme;
        const auto restore = qScopeGuard([] { QSettings().clear(); applyDark(*qApp); });
        const auto directory = qEnvironmentVariable("FFPP_THEME_PREVIEWS");
        QSettings settings;
        for (const auto& query : {QStringLiteral("自定义双色"), QStringLiteral("颜色选择器"),
                                  QStringLiteral("primary color"), QStringLiteral("secondary color"), QStringLiteral("hex")}) {
            const auto hits = searchSettingsPanels(query);
            QVERIFY(!hits.isEmpty());
            QCOMPARE(hits.first().panelId, QStringLiteral("settings_appearance_panel"));
        }
        const QColor purple("#7946ad"), orange("#cd6700");
        {
            MainWindow window;
            window.show();
            window.openSettingsWindow(QStringLiteral("general"));
            auto* page = window.findChild<QMainWindow*>("settings_window");
            QVERIFY(page);
            auto* source = page->findChild<QComboBox*>("settings_monet_source");
            auto* primary = page->findChild<QPushButton*>("settings_monet_primary");
            auto* secondary = page->findChild<QPushButton*>("settings_monet_secondary");
            QVERIFY(source && primary && secondary && !primary->isVisible() && !secondary->isVisible());
            source->setCurrentIndex(source->findData("duotone"));
            QCOMPARE(source->findData("custom"), -1);
            QCOMPARE(primary->text(), QStringLiteral("#1A73E8"));
            QCOMPARE(secondary->text(), QStringLiteral("#008675"));
            QVERIFY(primary->isVisible() && secondary->isVisible());
            QVERIFY(!primary->icon().isNull() && !secondary->icon().isNull());
            const auto pick = [&](QPushButton* button, const QColor& color, bool accept) {
                const auto prior = savedSeeds();
                auto preview = prior;
                (button == primary ? preview.primary : preview.secondary) = color;
                const auto before = monetPalette(savedMode(), prior);
                const auto after = monetPalette(savedMode(), preview);
                QTimer::singleShot(0, page, [&] {
                    auto* dialog = qobject_cast<MonetPicker*>(QApplication::activeModalWidget());
                    QVERIFY(dialog);
                    const auto close = qScopeGuard([&] { if (dialog->isVisible()) dialog->reject(); });
                    QCOMPARE(dialog->windowTitle(), button->accessibleName());
                    QCOMPARE(dialog->currentColor(), button == primary ? prior.primary : prior.secondary);
                    dialog->setCurrentColor(color);
                    QTRY_COMPARE(button->text(), color.name().toUpper());
                    QCOMPARE(qApp->palette().color(QPalette::Link), after.focus);
                    QCOMPARE(qApp->palette().color(QPalette::LinkVisited), after.supporting);
                    QCOMPARE(qApp->palette().color(QPalette::Window), before.page);
                    QVERIFY(savedSeeds() == prior);
                    if (accept) dialog->accept();
                    else QTest::keyClick(dialog, Qt::Key_Escape);
                });
                button->click();
                QVERIFY(savedSeeds() == (accept ? preview : prior));
                const auto result = accept ? after : before;
                QCOMPARE(qApp->palette().color(QPalette::Accent), result.accent);
                QCOMPARE(qApp->palette().color(QPalette::LinkVisited), result.supporting);
                QCOMPARE(primary->text(), savedSeeds().primary.name().toUpper());
                QCOMPARE(secondary->text(), savedSeeds().secondary.name().toUpper());
                if (button == primary) QVERIFY(before.focus != after.focus && before.selection == after.selection);
                else QVERIFY(before.focus == after.focus && before.selection != after.selection);
            };
            pick(primary, purple, false);
            pick(primary, purple, true);
            pick(secondary, orange, true);
            pick(secondary, QColor("#0098ab"), false);
            QVERIFY(applyApplicationLanguage("en"));
            QCOMPARE(source->currentText(), QStringLiteral("Custom two-tone"));
            QCOMPARE(primary->accessibleName(), QStringLiteral("Choose primary color"));
            QCOMPARE(secondary->accessibleName(), QStringLiteral("Choose secondary color"));
            QTRY_VERIFY(source->width() >= source->fontMetrics().horizontalAdvance(source->currentText()) +
                        source->iconSize().width() + 56);
            if (!directory.isEmpty()) capture(*page, "duotone-settings-en", nullptr, directory);
            QVERIFY(applyApplicationLanguage("zh"));
            QCOMPARE(source->currentText(), QStringLiteral("自定义双色"));
            QCOMPARE(primary->accessibleName(), QStringLiteral("选择主色"));
            source->setCurrentIndex(source->findData("system"));
            QVERIFY(!primary->isVisible() && !secondary->isVisible());
            QCOMPARE(savedSeeds().activePrimary(), monetSeed(u"system"));
            QCOMPARE(source->findData("custom"), -1);
            QVERIFY(!settings.contains(primaryKey) && !settings.contains(secondaryKey));
            source->setCurrentIndex(source->findData("duotone"));
            QCOMPARE(savedSeeds().primary, purple);
            QCOMPARE(savedSeeds().secondary, orange);
        }
        MainWindow reopened;
        reopened.show();
        reopened.openSettingsWindow(QStringLiteral("general"));
        auto* source = reopened.findChild<QComboBox*>("settings_monet_source");
        auto* reset = reopened.findChild<QPushButton*>("settings_reset_colors");
        QVERIFY(source && reset && reset->isVisible());
        QCOMPARE(source->currentData().toString(), QStringLiteral("duotone"));
        QCOMPARE(savedSeeds().primary, purple);
        QCOMPARE(savedSeeds().secondary, orange);
        reset->click();
        QCOMPARE(source->currentData().toString(), QStringLiteral("system"));
        QVERIFY(!reset->isVisible());
        QVERIFY(!settings.contains(duotonePrimaryKey) && !settings.contains(duotoneSecondaryKey));
        QVERIFY(!settings.contains(duotoneEnabledKey));
    }
    void monetPopupPreviews() {
        using namespace ffmpegpp::theme;
        const auto directory = qEnvironmentVariable("FFPP_THEME_PREVIEWS");
        if (directory.isEmpty()) return;
        const auto restore = qScopeGuard([] {
            QSettings().clear();
            applyDark(*qApp);
        });
        QSettings().setValue(sourceKey, "jade");
        for (const auto mode : {Mode::light, Mode::gray, Mode::black}) {
            QSettings().remove(duotoneEnabledKey);
            const auto id = modeId(mode);
            QSettings().setValue(settingsKey, id);
            apply(*qApp, mode);
            MainWindow window;
            window.move(0, 0);
            window.show();
            QVERIFY(QTest::qWaitForWindowExposed(&window));
            auto* bar = window.menuBar();
            auto* file = bar->findChild<QMenu*>("shell_menu_file");
            auto* open = bar->findChild<QAction*>("shell_open_project");
            QVERIFY(file && open && file->menuAction()->isVisible());
            QTest::mouseClick(bar, Qt::LeftButton, {}, bar->actionGeometry(file->menuAction()).center());
            QTRY_VERIFY(file->isVisible());
            file->setActiveAction(open);
            QTRY_VERIFY(!file->graphicsEffect());
            capture(window, "home-menu-" + id, file, directory);
            file->close();

            window.openSettingsWindow(QStringLiteral("general"));
            auto* settings = window.findChild<QMainWindow*>("settings_window");
            QVERIFY(settings);
            const auto screen = settings->screen()->availableGeometry();
            settings->move(screen.topLeft());
            settings->resize(QSize(1000, 720).boundedTo(screen.size()));
            QVERIFY(QTest::qWaitForWindowExposed(settings));
            auto* source = settings->findChild<QComboBox*>("settings_monet_source");
            QVERIFY(source && source->isVisible());
            QCOMPARE(source->currentData().toString(), QStringLiteral("jade"));
            capture(*settings, "settings-closed-" + id, nullptr, directory);
            source->setFocus();
            QTest::mouseClick(source, Qt::LeftButton);
            QTRY_VERIFY(source->view()->isVisible());
            QCoreApplication::processEvents();
            auto* popup = source->view()->window();
            QTRY_VERIFY(!popup->graphicsEffect());
            QCOMPARE(popup->x(), source->mapToGlobal(QPoint()).x());
            QCOMPARE(popup->width(), source->width());
            capture(*settings, "settings-combo-" + id, popup, directory);
            source->hidePopup();
            source->setCurrentIndex(source->findData("duotone"));
            QCoreApplication::processEvents();
            capture(*settings, "duotone-settings-" + id, nullptr, directory);
            auto* button = settings->findChild<QPushButton*>("settings_monet_primary");
            QVERIFY(button && button->isVisible());
            QTimer::singleShot(0, settings, [&] {
                auto* dialog = qobject_cast<MonetPicker*>(QApplication::activeModalWidget());
                QVERIFY(dialog);
                const auto close = qScopeGuard([&] { dialog->reject(); });
                dialog->setCurrentColor(QColor("#7946ad"));
                QTRY_COMPARE(button->text(), QStringLiteral("#7946AD"));
                capture(*settings, "duotone-preview-" + id, dialog, directory);
                capture(*dialog, "duotone-picker-" + id, nullptr, directory);
            });
            button->click();
        }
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
        auto* black = window.findChild<QCheckBox*>("settings_pure_black_background");
        auto* bg = window.findChild<QComboBox*>("settings_canvas_background");
        auto* canvas = window.editor()->canvas();
        QVERIFY(page && section && ui && black && bg && canvas);
        QCOMPARE(ui->count(), 2);
        QCOMPARE(ui->findData("black"), -1);
        QVERIFY(!black->isChecked());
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
            ui->setCurrentIndex(ui->findData(mode == Mode::light ? "light" : "gray"));
            QCOMPARE(black->isVisible(), mode != Mode::light);
            if (mode == Mode::black) black->click();
            QCOMPARE(savedMode(), mode);
            QCOMPARE(canvas->backgroundMode(), canvasBefore);
            const auto windowColor = qApp->palette().color(QPalette::Window);
            windows.insert(windowColor.rgb());
            section->setCurrentIndex(section->findData("editor"));
            QVERIFY(bg->isVisible() && !ui->isVisible());
            for (auto background : {Mode::light, Mode::gray, Mode::black}) {
                bg->setCurrentIndex(bg->findData(modeId(background)));
                QVERIFY(!bg->itemIcon(bg->currentIndex()).isNull());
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
            QCOMPARE(black->accessibleName(), QStringLiteral("Pure black background"));
            QVERIFY(applyApplicationLanguage("zh"));
            QCOMPARE(bg->currentText(), QStringLiteral("黑色"));
            QCOMPARE(ui->currentText(), QStringLiteral("浅色"));
            QCOMPARE(black->accessibleName(), QStringLiteral("纯黑背景"));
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
    void legacyBlackBackgroundSurvivesLightAndReopening() {
        using namespace ffmpegpp::theme;
        const auto restore = qScopeGuard([] { QSettings().clear(); applyDark(*qApp); });
        QSettings().setValue(settingsKey, "black");
        for (bool reopening : {false, true}) {
            apply(*qApp, savedMode());
            MainWindow window;
            window.show();
            window.openSettingsWindow(QStringLiteral("general"));
            auto* settings = window.findChild<QMainWindow*>("settings_window");
            QVERIFY(settings);
            auto* ui = settings->findChild<QComboBox*>("settings_interface_theme");
            auto* black = settings->findChild<QCheckBox*>("settings_pure_black_background");
            QVERIFY(ui && black);
            if (reopening) {
                QCOMPARE(savedMode(), Mode::light);
                QVERIFY(!black->isVisible());
                ui->setCurrentIndex(ui->findData("gray"));
            }
            QCOMPARE(ui->currentText(), QStringLiteral("深色"));
            QVERIFY(black->isVisible() && black->isChecked());
            QCOMPARE(qApp->palette().color(QPalette::Window), QColor(Qt::black));
            if (reopening) {
                black->click();
                QCOMPARE(savedMode(), Mode::gray);
                QCOMPARE(qApp->palette().color(QPalette::Window), QColor("#1c1c1e"));
            }
            ui->setCurrentIndex(ui->findData("light"));
            QVERIFY(!black->isVisible());
            QCOMPARE(qApp->palette().color(QPalette::Window), QColor(Qt::white));
            QCOMPARE(preferredDarkMode(), reopening ? Mode::gray : Mode::black);
        }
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
        auto* style = page->findChild<QComboBox*>("settings_grid_style");
        auto* snap = page->findChild<QCheckBox*>("settings_snap_to_grid");
        auto* overview = page->findChild<QCheckBox*>("settings_show_minimap");
        auto* gridAction = window.editorWindow()->findChild<QAction*>("editor_action_toggle_grid");
        auto* overviewAction = window.editorWindow()->findChild<QAction*>("editor_action_toggle_minimap");
        QVERIFY(section && bg && grid && style && snap && overview && gridAction && overviewAction);
        QVERIFY(section->findData("editor") >= 0);
        section->setCurrentIndex(section->findData("editor"));
        QVERIFY(bg->findData("light") >= 0);
        bg->setCurrentIndex(bg->findData("light"));
        QTRY_COMPARE(bg->currentData().toString(), QStringLiteral("light"));
        QCOMPARE(style->currentData().toString(), QStringLiteral("lines"));
        QVERIFY(snap->isChecked());
        style->setCurrentIndex(style->findData("dots"));
        grid->click();
        QVERIFY(snap->isChecked());
        snap->click();
        overview->click();
        const auto persisted = readEditorPreferences();
        QCOMPARE(persisted.gridStyle, QStringLiteral("dots"));
        QVERIFY(!persisted.snapToGrid && !persisted.showGrid);
        QTRY_VERIFY(gridAction->isChecked() == grid->isChecked());
        QTRY_VERIFY(overviewAction->isChecked() == overview->isChecked());
        for (auto* workspace : {first, second}) {
            QCOMPARE(workspace->canvas()->backgroundMode(), ffmpegpp::theme::Mode::light);
            QTRY_COMPARE(workspace->canvas()->gridStyle(), ffmpegpp::canvas::CanvasView::GridStyle::dots);
            QVERIFY(!workspace->canvas()->snapToGrid());
            QVERIFY(!workspace->canvas()->gridVisible());
            QVERIFY(workspace->canvas()->miniMapVisible());
            QVERIFY(!workspace->dirty());
        }
        QVERIFY(!gridAction->isChecked() && overviewAction->isChecked());
        gridAction->trigger();
        overviewAction->trigger();
        QVERIFY(grid->isChecked() && !overview->isChecked());
        QVERIFY(first->canvas()->gridVisible() && !first->canvas()->miniMapVisible());
        QVERIFY(!snap->isChecked());
        snap->click();
        style->setCurrentIndex(style->findData("lines"));
        for (auto* workspace : {first, second}) {
            QTRY_VERIFY(workspace->canvas()->snapToGrid());
            QCOMPARE(workspace->canvas()->gridStyle(), ffmpegpp::canvas::CanvasView::GridStyle::lines);
            QVERIFY(!workspace->dirty());
        }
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
        QVERIFY(!updates->findChild<QPushButton*>("update_check_now"));
        QVERIFY(!updates->findChild<QCheckBox*>("settings_receive_beta_updates"));
        std::unique_ptr<QWidget> version(createUpdateCheckPanel(nullptr));
        version->findChild<QCheckBox*>("settings_receive_beta_updates")->setChecked(true);
        version.reset(createUpdateCheckPanel(nullptr));
        updates.reset(createUpdateSettingsPanel(nullptr));
        QCOMPARE(updates->findChild<QComboBox*>("settings_update_source")->currentData().toString(), QStringLiteral("github"));
        QVERIFY(version->findChild<QCheckBox*>("settings_receive_beta_updates")->isChecked());
        QVERIFY(!version->findChild<QCheckBox*>("settings_automatic_update_check")->isChecked());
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
                for (const auto* category : {"ai"}) {
                    section->setCurrentIndex(section->findData("all"));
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
                    const auto* last = "mcp_revert";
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
            QCOMPARE(section->findData("extensions"), -1);
            QCOMPARE(section->itemText(section->findData("experimental")), QStringLiteral("Experimental features"));
            QCOMPARE(settings->findChild<QLabel*>("mcp_status")->text(), QStringLiteral("Stopped · No listening port"));
            QCOMPARE(settings->findChild<QLabel*>("ai_selected_provider")->text(), QStringLiteral("Current provider: none selected"));
            QVERIFY(settings->findChild<QLabel*>("ai_generation_summary")->text().startsWith("Draft model: " + input));
            QVERIFY(settings->findChild<QLabel*>("maintenance_usage_summary")->text().contains("node types"));
            QVERIFY(!settings->findChild<QLabel*>("update_current_version"));
            QCOMPARE(settings->findChild<QComboBox*>("settings_update_source")->currentText(), QStringLiteral("Automatic"));
            for (const auto* category : {"general", "ai", "maintenance", "updates", "experimental"}) {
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
        auto* source = panel->findChild<QComboBox*>("settings_update_source");
        QVERIFY(source);
        source->setCurrentIndex(source->findData("github"));
        QVERIFY(panel->findChild<QLabel*>("update_source_status")->text().contains(QStringLiteral("无法保存")));
        std::unique_ptr<QWidget> version(createUpdateCheckPanel(nullptr));
        version->findChild<QCheckBox*>("settings_receive_beta_updates")->setChecked(true);
        QVERIFY(version->findChild<QLabel*>("update_check_status")->text().contains(QStringLiteral("无法保存")));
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
        std::unique_ptr<QWidget> page(createExtensionPage(nullptr, {}));
        QVERIFY(!page->findChild<QLabel*>("extensionInstalledRoot"));
        auto* service = page->findChild<extensions::ExtensionService*>();
        QVERIFY(service && service->installedRoot() == root.path());
        settings.setValue("plugins/root", other.path()); settings.sync();
        page->findChild<QToolButton*>("extensionRefresh")->click();
        QCOMPARE(page->findChild<extensions::ExtensionService*>()->installedRoot(), other.path());
        QVERIFY(page->findChildren<QFrame*>("extensionCard").isEmpty());
        const extensions::AgentSkill sample{"example", QStringLiteral("日志"), "offline instructions", true};
        QCOMPARE(extensions::importAgentSkills(settings, {sample}), 1);
        QVERIFY(!extensions::loadAgentSkills(settings).first().enabled);
        page->findChild<QToolButton*>("extensionSkills")->click();
        auto* skills = page->findChild<QTableWidget*>("extensionAgentSkills");
        QCOMPARE(skills->rowCount(), 1);
        QCOMPARE(skills->item(0, 2)->text(), QStringLiteral("已禁用"));
        skills->selectRow(0);
        QVERIFY(page->findChild<QPushButton*>("extensionToggleSkill")->isEnabled());
        page->findChild<QLineEdit*>("extensionSearchField")->setText("missing");
        QCOMPARE(skills->rowCount(), 0);
        QVERIFY(!page->findChild<QPushButton*>("extensionDeleteSkill")->isEnabled());
        extensions::setAgentSkillEnabled(settings, sample.id, true);
        page->findChild<QLineEdit*>("extensionSearchField")->clear();
        page->findChild<QToolButton*>("extensionRefresh")->click();
        QCOMPARE(skills->item(0, 2)->text(), QStringLiteral("已启用"));
        std::unique_ptr<QWidget> preferences(createSettingsPage(nullptr, nullptr));
        QVERIFY(!preferences->findChild<QWidget*>("extensionSettingsPanel"));
        QVERIFY(!preferences->findChild<QWidget*>("plugin_preferences"));
        auto* experimental = preferences->findChild<QWidget*>("settings_experimental_panel");
        QVERIFY(experimental && experimental->findChild<QCheckBox*>("settings_plugins_enabled"));
        QCOMPARE(experimental->findChildren<QCheckBox*>().size(), 1);
    }
    void comboKeyboardTogglesAndCommitsSelection() {
        QScrollArea page;
        page.resize(340, 180);
        auto* content = new QWidget;
        content->resize(260, 800);
        auto* combo = new QComboBox(content);
        combo->setGeometry(15, 20, 200, 40);
        combo->addItems({"Alpha", "Bravo", "Charlie"});
        combo->setCurrentIndex(1);
        page.setWidget(content);
        page.show();
        combo->setFocus();
        QTRY_VERIFY(combo->isVisible() && page.verticalScrollBar()->maximum() > 0);
        QSignalSpy changed(combo, &QComboBox::currentIndexChanged);
        QTest::wheelEvent(page.windowHandle(), combo->mapTo(&page, combo->rect().center()), {0, -120});
        QTRY_VERIFY(page.verticalScrollBar()->value() > 0);
        page.verticalScrollBar()->setValue(0);
        QCOMPARE(combo->currentIndex(), 1);
        auto* list = combo->view();
        for (auto key : {Qt::Key_F4, Qt::Key_Space, Qt::Key_Down}) {
            const auto modifier = key == Qt::Key_Down ? Qt::AltModifier : Qt::NoModifier;
            QTest::keyClick(combo, key, modifier);
            QTRY_VERIFY(list->isVisible());
            QTest::keyClick(list, key, modifier);
            QTRY_VERIFY(!list->isVisible());
            QCOMPARE(combo->currentIndex(), 1);
        }
        QVERIFY(changed.isEmpty());
        QTest::keyClick(combo, Qt::Key_F4);
        QTRY_VERIFY(list->isVisible());
        QTest::keyClick(list, Qt::Key_Down);
        QCOMPARE(list->currentIndex().row(), 2);
        QTest::keyClick(list, Qt::Key_Return);
        QTRY_VERIFY(!list->isVisible());
        QCOMPARE(combo->currentIndex(), 2);
        QCOMPARE(changed.size(), 1);
        QTest::keyClick(combo, Qt::Key_F4);
        QTest::keyClick(list, Qt::Key_Up);
        QTest::keyClick(list, Qt::Key_Escape);
        QCOMPARE(combo->currentIndex(), 2);
    }
    void editableComboRetainsTextEditing() {
        QComboBox combo;
        combo.setEditable(true);
        combo.setInsertPolicy(QComboBox::NoInsert);
        combo.addItems({"Alpha", "Bravo"});
        combo.show();
        combo.setFocus();
        QSignalSpy changed(&combo, &QComboBox::currentIndexChanged);
        combo.lineEdit()->selectAll();
        QTest::keyClicks(&combo, "my model");
        QTest::keyClick(&combo, Qt::Key_Home);
        QTest::keyClicks(&combo, "test-");
        QTest::keyClick(&combo, Qt::Key_End);
        QInputMethodEvent input;
        input.setCommitString(QStringLiteral("一"));
        QApplication::sendEvent(&combo, &input);
        for (auto key : {Qt::Key_Down, Qt::Key_Up, Qt::Key_PageUp, Qt::Key_PageDown})
            QTest::keyClick(&combo, key);
        QVERIFY(!combo.view()->isVisible());
        QVERIFY(changed.isEmpty());
        QCOMPARE(combo.currentText(), QStringLiteral("test-my model一"));
        QTest::keyClick(&combo, Qt::Key_F4);
        QTRY_VERIFY(combo.view()->isVisible());
        QTest::keyClick(combo.view(), Qt::Key_F4);
        QTRY_VERIFY(!combo.view()->isVisible());
        QCOMPARE(combo.currentText(), QStringLiteral("test-my model一"));
    }
    void themeSurfacesStayOpaqueAndConsistentAcrossModes() {
        using namespace ffmpegpp::theme;
        const auto restore = qScopeGuard([] { applyDark(*qApp); });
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
            const auto initial = qApp->palette();
            apply(*qApp, mode);
            QCOMPARE(qApp->palette().color(QPalette::Accent), initial.color(QPalette::Accent));
            for (const auto seed : {Qt::white, Qt::yellow, Qt::black, Qt::magenta}) {
                const auto tones = monetPalette(mode, MaterialSeeds{QColor(seed), QColor(seed)});
                QCOMPARE(tones.page, mode == Mode::light ? QColor(Qt::white) :
                                     mode == Mode::black ? QColor(Qt::black) : QColor("#1c1c1e"));
                QVERIFY(tones.page != tones.surface && tones.surface != tones.raised);
                QVERIFY(contrast(tones.text, tones.surface) >= 4.5);
                QVERIFY(contrast(tones.muted, tones.raised) >= 4.5);
                QVERIFY(contrast(tones.focus, tones.selection) >= 4.5);
                QVERIFY(contrast(Qt::white, tones.accent) >= 4.5);
                QVERIFY(contrast(tones.supporting, tones.surface) >= 4.5);
            }
            QVERIFY(!style.contains(QLatin1Char('@')));
            QVERIFY(!style.contains(QStringLiteral("rgba("), Qt::CaseInsensitive));
            for (const auto selector : {"QComboBox QAbstractItemView:focus", "QMenu"}) {
                const auto popupRule = rule(style, QString::fromLatin1(selector));
                QVERIFY(popupRule.contains(QStringLiteral("border: none")));
                QVERIFY(popupRule.contains(QStringLiteral("border-radius: 16px")));
                QVERIFY(popupRule.contains(QStringLiteral("padding: 4px")));
            }
            QVERIFY(rule(style, QStringLiteral("QMenu::item:checked")).contains(QStringLiteral("border-radius: 12px")));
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
            QVERIFY(surfaceRule.contains(QStringLiteral("border: none")));
            QVERIFY(surfaceRule.contains(QStringLiteral("border-radius: 16px")));
            const auto selectedRule = rule(style, QStringLiteral("QListWidget#main_navigation::item:selected"));
            QVERIFY(selectedRule.contains(QStringLiteral("background: ") + monetPalette(mode, savedSeeds()).selection.name()));
            QVERIFY(selectedRule.contains(QStringLiteral("border: 1px solid transparent")));
            QVERIFY(selectedRule.contains(QStringLiteral("border-radius: 16px")));
            QVERIFY(!selectedRule.contains(QStringLiteral("border-left")));
            QVERIFY(rule(style, QStringLiteral("QListWidget#main_navigation::item:focus")).contains(focus.name()));
            const auto buttonRule = rule(style, QStringLiteral("QPushButton, QToolButton"));
            QVERIFY(buttonRule.contains(QStringLiteral("border-radius: 16px")));
            QVERIFY(buttonRule.contains(QStringLiteral("border: 1px solid transparent")));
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
