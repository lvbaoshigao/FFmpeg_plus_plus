#include "wrapping_checkbox.h"
#include "maintenance_settings.h"
#include "backend_client.h"

#include "editor_workspace.h"
#include "general_settings.h"
#include "library_panel.hpp"

#include <QApplication>
#include <QAbstractButton>
#include <QMenu>
#include <QComboBox>
#include <QCheckBox>
#include <QDateTime>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QDynamicPropertyChangeEvent>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QFrame>
#include <QFutureWatcher>
#include <QLabel>
#include <QLineEdit>
#include <QLocale>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QPointer>
#include <QPushButton>
#include <QRegularExpression>
#include <QScrollBar>
#include <QSet>
#include <QSettings>
#include <QShowEvent>
#include <QSignalBlocker>
#include <QStandardPaths>
#include <QSysInfo>
#include <QTimer>
#include <QUrl>
#include <QVBoxLayout>
#include <QtConcurrentRun>

#include <algorithm>
#include <cerrno>
#include <memory>
#include <utility>
#include <atomic>
#include <cstdio>
#include <deque>
#include <mutex>

#ifdef Q_OS_UNIX
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace ffmpegpp::app {
namespace {
constexpr auto serviceName = "maintenance_log_service";
constexpr auto preferencesRevision = "ffmpegppMaintenancePreferencesRevision";
constexpr auto diagnosticsKey = "maintenance/diagnostics";
constexpr auto verboseKey = "maintenance/veryVerboseLogs";
constexpr auto saveLogsKey = "maintenance/saveLogs";
constexpr auto logDirectoryKey = "maintenance/logDirectory";
constexpr qsizetype maximumRetainedCharacters = 256 * 1024; // At most 512 KiB of UTF-16 text.
struct FrontendDiagnostic { quint64 sequence; QString message, source, level; };
std::mutex frontendLogMutex;
std::deque<FrontendDiagnostic> frontendLogs;
quint64 frontendLogSequence = 0;
std::atomic<QtMessageHandler> previousMessageHandler{nullptr};
constexpr auto debugLoggingProperty = "ffmpegpp.debugLogging";
class UiDiagnostics final : public QObject {
public:
    using QObject::QObject;
    static QString identifier(QObject* object) {
        static const QRegularExpression safeId(QStringLiteral("^[A-Za-z][A-Za-z0-9_]{0,79}$"));
        const auto id = object->objectName();
        return safeId.match(id).hasMatch() ? id : QString::fromLatin1(object->metaObject()->className());
    }
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (event->type() == QEvent::Polish) {
            if (auto* button = qobject_cast<QAbstractButton*>(watched))
                connect(button, &QAbstractButton::clicked, this, [button] {
                    if (qApp->property(debugLoggingProperty).toBool())
                        recordApplicationLog(QStringLiteral("UI action control=%1 checked=%2 enabled=%3")
                            .arg(identifier(button)).arg(button->isChecked()).arg(button->isEnabled()), "frontend", "debug");
                });
            if (auto* combo = qobject_cast<QComboBox*>(watched))
                connect(combo, &QComboBox::activated, this, [combo](int index) {
                    if (qApp->property(debugLoggingProperty).toBool())
                        recordApplicationLog(QStringLiteral("UI selection control=%1 index=%2 options=%3")
                            .arg(identifier(combo)).arg(index).arg(combo->count()), "frontend", "debug");
                });
        }
        if (qApp->property(debugLoggingProperty).toBool() && (event->type() == QEvent::Show || event->type() == QEvent::Hide)) {
            if (auto* widget = qobject_cast<QWidget*>(watched); widget && widget->isWindow() && widget->windowType() != Qt::ToolTip)
                recordApplicationLog(QStringLiteral("UI window=%1 state=%2 width=%3 height=%4")
                    .arg(identifier(widget), event->type() == QEvent::Show ? QStringLiteral("show") : QStringLiteral("hide"))
                    .arg(widget->width()).arg(widget->height()), "frontend", "debug");
        }
        return false;
    }
};

QString cleanAbsolute(const QString& path) {
    if (path.isEmpty() || !QFileInfo(path).isAbsolute()) return {};
    return QDir::cleanPath(path);
}

bool hasParentTraversal(const QString& path) {
    return QDir::fromNativeSeparators(path).split(QLatin1Char('/')).contains(QStringLiteral(".."));
}

// Reject every symlink component, including a replaced or dangling root.
// UNIX deletion additionally resolves each component through openat(O_NOFOLLOW).
bool hasLinkedComponent(const QString& path) {
    auto current = cleanAbsolute(path);
    while (!current.isEmpty()) {
        const QFileInfo info(current);
        if (info.isSymbolicLink() || info.isJunction()) return true;
        const auto parent = info.dir().absolutePath();
        if (parent == current) break;
        current = parent;
    }
    return false;
}

MaintenancePreferences loadPreferences() {
    QSettings settings;
    return {settings.value(QLatin1String(diagnosticsKey), false).toBool(),
            settings.value(QLatin1String(verboseKey), false).toBool(),
            settings.value(QLatin1String(saveLogsKey), false).toBool(),
            settings.value(QLatin1String(logDirectoryKey)).toString()};
}

QString safeMessage(const QString& message) {
    // Workspace producers emit human-readable status, never serialized requests.
    // Drop whole credential/payload-bearing messages before retaining or writing
    // anything. This also covers multiline values and JSON password variants.
    static const QRegularExpression sensitive(
        QStringLiteral(R"((password|passwd|passphrase|\btoken\b|\bpwd\b|api[ _-]?(key|token)|access[ _-]?token|refresh[ _-]?token|authorization|bearer|cookie|secret|credential|密码|口令|密钥|令牌|凭据|payload|ciphertext|base64|raw[ _-]?fppx|fppx[ _-]?(raw|data|content)|fppx\s*[:=]))"),
        QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression encoded(QStringLiteral(R"([A-Za-z0-9+/_=-]{80,})"));
    static const QRegularExpression networkUrl(QStringLiteral(R"((?:https?|wss?)://[^\s]+)"),
                                                QRegularExpression::CaseInsensitiveOption);
    if (message.size() > 64 * 1024 || message.contains(sensitive) || message.contains(encoded) ||
        message.contains(QLatin1Char('{')) || message.contains(QLatin1Char('}')) ||
        message.contains(QLatin1Char('[')) || message.contains(QLatin1Char(']')))
        return localize(QStringLiteral("[已隐藏可能包含凭据或原始载荷的消息]"));
    auto result = message;
    result.replace(networkUrl, localize(QStringLiteral("[网络地址已隐藏]")));
    result = result.simplified();
    for (auto& character : result) if (!character.isPrint()) character = QLatin1Char(' ');
    if (result.size() > MaintenanceLogService::maximumMessageCharacters) {
        result.truncate(MaintenanceLogService::maximumMessageCharacters - 1);
        if (!result.isEmpty() && result.back().isHighSurrogate()) result.chop(1);
        result += QChar(0x2026);
    }
    return result;
}

QLabel* textLabel(const QString& text, QWidget* parent, const QString& name, bool muted = false) {
    auto* result = new QLabel(text, parent);
    result->setObjectName(name);
    result->setTextFormat(Qt::PlainText);
    result->setMinimumWidth(0);
    result->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    result->setWordWrap(true);
    if (muted) result->setProperty("role", QStringLiteral("muted"));
    return result;
}

QVBoxLayout* card(QVBoxLayout* body, const QString& name, const QString& title, const QString& description) {
    auto* frame = new QFrame(body->parentWidget());
    frame->setObjectName(name);
    frame->setProperty("role", QStringLiteral("surface"));
    auto* layout = new QVBoxLayout(frame);
    layout->setContentsMargins(20, 20, 20, 20);
    layout->setSpacing(12);
    layout->addWidget(textLabel(title, frame, QStringLiteral("panel_heading")));
    if (!description.isEmpty()) layout->addWidget(textLabel(description, frame, QStringLiteral("panel_description"), true));
    body->addWidget(frame);
    return layout;
}

QPushButton* actionButton(const QString& text, QWidget* parent, const QString& name) {
    auto* result = new QPushButton(text, parent);
    result->setObjectName(name);
    result->setAccessibleName(text);
    result->setMinimumHeight(36);
    return result;
}

bool confirm(QWidget* parent, const QString& name, const QString& title, const QString& description, const QString& action) {
    QMessageBox dialog(QMessageBox::Question, title, description, QMessageBox::NoButton, parent);
    dialog.setObjectName(name);
    dialog.setTextFormat(Qt::PlainText);
    dialog.addButton(QStringLiteral("取消"), QMessageBox::RejectRole);
    auto* accepted = dialog.addButton(action, QMessageBox::AcceptRole);
    dialog.setDefaultButton(qobject_cast<QPushButton*>(dialog.buttons().first()));
    dialog.setEscapeButton(qobject_cast<QPushButton*>(dialog.buttons().first()));
    dialog.exec();
    return dialog.clickedButton() == accepted;
}

bool isGeneratedCacheFile(const QString& name) {
    // The Flutter filenames are accepted when located inside the Qt app cache.
    // A directory name alone never makes arbitrary user media eligible.
    static const QRegularExpression generated(QStringLiteral(
        R"(^ffmpegpp_(?:thumb|preview|full|waveform)_[A-Za-z0-9_-]{1,160}\.(?:jpg|jpeg|png|webp)$)"));
    return generated.match(name).hasMatch();
}

bool isProtectedDirectoryName(const QString& name) {
    static const QSet<QString> protectedNames{QStringLiteral("fonts"), QStringLiteral("theme"),
        QStringLiteral("themes"), QStringLiteral("wallpaper"), QStringLiteral("wallpapers"),
        QStringLiteral("background"), QStringLiteral("backgrounds"), QStringLiteral("config"),
        QStringLiteral("configuration"), QStringLiteral("drafts"), QStringLiteral("pipeline_autosave")};
    return protectedNames.contains(name.toLower());
}

QSet<QString> normalizedProtectedPaths(const QStringList& paths) {
    QSet<QString> result;
    for (const auto& path : paths) {
        const auto clean = cleanAbsolute(path);
        if (clean.isEmpty()) continue;
        result.insert(clean);
        const auto canonical = QFileInfo(clean).canonicalFilePath();
        if (!canonical.isEmpty()) result.insert(canonical);
    }
    return result;
}

bool isProtectedPath(const QString& path, const QSet<QString>& protectedPaths) {
    return std::any_of(protectedPaths.cbegin(), protectedPaths.cend(), [&path](const QString& protectedPath) {
        return path == protectedPath || path.startsWith(protectedPath + QLatin1Char('/'));
    });
}

#ifdef Q_OS_UNIX
class FileDescriptor final {
public:
    explicit FileDescriptor(int value = -1) : value_(value) {}
    ~FileDescriptor() { if (value_ >= 0) ::close(value_); }
    FileDescriptor(const FileDescriptor&) = delete;
    FileDescriptor& operator=(const FileDescriptor&) = delete;
    FileDescriptor(FileDescriptor&& other) noexcept : value_(std::exchange(other.value_, -1)) {}
    FileDescriptor& operator=(FileDescriptor&& other) noexcept {
        if (this != &other) {
            if (value_ >= 0) ::close(value_);
            value_ = std::exchange(other.value_, -1);
        }
        return *this;
    }
    [[nodiscard]] int get() const { return value_; }
private:
    int value_ = -1;
};

FileDescriptor openCacheRoot(const QString& path) {
    FileDescriptor current(::open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
    for (const auto& part : path.split(QLatin1Char('/'), Qt::SkipEmptyParts)) {
        const auto encoded = QFile::encodeName(part);
        const int next = ::openat(current.get(), encoded.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
        if (next < 0) return FileDescriptor{};
        current = FileDescriptor(next);
    }
    return current;
}

void scanCache(int directory, const QString& path, bool managed, int depth,
               const QSet<QString>& protectedPaths, MaintenanceCacheResult& result) {
    if (depth > 32) { ++result.retainedEntries; return; }
    const int duplicate = ::dup(directory);
    if (duplicate < 0) { ++result.failedOperations; return; }
    const auto closeDirectory = [](DIR* value) { if (value) ::closedir(value); };
    std::unique_ptr<DIR, decltype(closeDirectory)> stream(::fdopendir(duplicate), closeDirectory);
    if (!stream) { ::close(duplicate); ++result.failedOperations; return; }
    while (true) {
        errno = 0;
        const auto* entry = ::readdir(stream.get());
        if (!entry) { if (errno != 0) ++result.failedOperations; break; }
        const QByteArray name(entry->d_name);
        if (name == "." || name == "..") continue;
        const auto decodedName = QFile::decodeName(name);
        const auto childPath = QDir(path).filePath(decodedName);
        struct stat info{};
        if (::fstatat(directory, name.constData(), &info, AT_SYMLINK_NOFOLLOW) != 0) {
            if (errno != ENOENT) ++result.failedOperations;
            continue;
        }
        if (S_ISLNK(info.st_mode)) { ++result.rejectedLinks; ++result.retainedEntries; continue; }
        if (isProtectedPath(childPath, protectedPaths)) { ++result.retainedEntries; continue; }
        if (S_ISDIR(info.st_mode)) {
            if (isProtectedDirectoryName(decodedName) || (!managed && !regenerableCacheSubdirectories().contains(decodedName))) {
                ++result.retainedEntries;
                continue;
            }
            FileDescriptor child(::openat(directory, name.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
            struct stat opened{};
            if (child.get() < 0 || ::fstat(child.get(), &opened) != 0 ||
                opened.st_dev != info.st_dev || opened.st_ino != info.st_ino) {
                ++result.failedOperations;
                continue;
            }
            // Keep directories: deleting only generated leaves prevents a recursive
            // remove from ever crossing into user-owned or newly replaced content.
            scanCache(child.get(), childPath, true, depth + 1, protectedPaths, result);
        } else if (S_ISREG(info.st_mode) && info.st_nlink == 1 && isGeneratedCacheFile(decodedName)) {
            struct stat rechecked{};
            if (::fstatat(directory, name.constData(), &rechecked, AT_SYMLINK_NOFOLLOW) != 0 ||
                !S_ISREG(rechecked.st_mode) || rechecked.st_nlink != 1 ||
                rechecked.st_dev != info.st_dev || rechecked.st_ino != info.st_ino) {
                ++result.failedOperations;
                continue;
            }
            if (::unlinkat(directory, name.constData(), 0) == 0) {
                ++result.deletedFiles;
                result.freedBytes += rechecked.st_size;
            } else if (errno != ENOENT) { ++result.failedOperations; }
        } else { ++result.retainedEntries; }
    }
}
#endif

void collectJsonPaths(const model::Json& value, QStringList& result) {
    if (value.is_string()) {
        const auto text = QString::fromStdString(value.get_ref<const std::string&>());
        if (QFileInfo(text).isAbsolute()) result.append(text);
        else if (const auto url = QUrl(text); url.isLocalFile()) result.append(url.toLocalFile());
    } else if (value.is_structured()) {
        for (const auto& child : value) collectJsonPaths(child, result);
    }
}

QStringList workspaceProtectedPaths() {
    QStringList result;
    for (auto* topLevel : QApplication::topLevelWidgets()) {
        auto workspaces = topLevel->findChildren<EditorWorkspace*>();
        if (auto* workspace = qobject_cast<EditorWorkspace*>(topLevel)) workspaces.append(workspace);
        for (auto* workspace : workspaces) {
            result.append(workspace->documentPath());
            result.append(workspace->persistence()->autosavePath());
            const auto& graph = workspace->commands()->graph();
            collectJsonPaths(graph.extraFields, result);
            for (const auto& node : graph.nodes) { collectJsonPaths(node.params, result); collectJsonPaths(node.extraFields, result); }
        }
    }
    // Logs remain outside cache by default; a user-selected cache subdirectory
    // must also be protected even when a generated-looking filename is present.
    const auto logDirectory = loadPreferences().logDirectory;
    if (!logDirectory.isEmpty()) result.append(logDirectory);
    result.removeDuplicates();
    return result;
}

class MaintenancePanel final : public QWidget {
public:
    MaintenancePanel(EditorWorkspace* workspace, QWidget* parent) : QWidget(parent), editor_(workspace) {
        setObjectName(QStringLiteral("maintenance_settings_panel"));
        setAccessibleName(QStringLiteral("诊断与维护"));
        setMinimumWidth(0);
        auto* body = new QVBoxLayout(this);
        body->setContentsMargins(0, 0, 0, 0);
        body->setSpacing(20);
        service_ = maintenanceLogService(workspace);
        auto* logs = card(body, QStringLiteral("maintenance_logs_card"), QStringLiteral("诊断与日志"),
            QStringLiteral("记录本窗口的操作结果。日志会隐藏带有凭据、网络地址或原始载荷的消息；分享前请检查内容。"));
        diagnostics_ = new theme::WrappingCheckBox(QStringLiteral("开启诊断信息"), logs->parentWidget());
        diagnostics_->setObjectName(QStringLiteral("maintenance_diagnostics"));
        diagnostics_->setToolTip(QStringLiteral("在操作完成时记录结果与节点数量，便于排查问题。"));
        logs->addWidget(diagnostics_);
        verbose_ = new theme::WrappingCheckBox(QStringLiteral("非常详细的日志"), logs->parentWidget());
        verbose_->setObjectName(QStringLiteral("maintenance_very_verbose_logs"));
        logs->addWidget(verbose_);
        logs->addWidget(textLabel(QStringLiteral("汇总记录图结构变化和撤销历史数量，可能增加资源开销与日志体积，仅建议调试时开启。不会逐帧记录绘制或进度。"),
                                  logs->parentWidget(), QStringLiteral("maintenance_verbose_hint"), true));
        save_ = new theme::WrappingCheckBox(QStringLiteral("保存日志到文件"), logs->parentWidget());
        save_->setObjectName(QStringLiteral("maintenance_save_logs"));
        logs->addWidget(save_);
        pathContainer_ = new QWidget(logs->parentWidget());
        auto* pathLayout = new QVBoxLayout(pathContainer_);
        pathLayout->setContentsMargins(0, 0, 0, 0);
        pathLayout->setSpacing(8);
        auto* pathLabel = textLabel(QStringLiteral("日志保存目录"), pathContainer_, QStringLiteral("maintenance_log_directory_label"));
        path_ = new QLineEdit(pathContainer_);
        path_->setObjectName(QStringLiteral("maintenance_log_directory"));
        path_->setAccessibleName(QStringLiteral("日志保存目录"));
        path_->setPlaceholderText(QStringLiteral("留空使用应用数据目录中的 logs"));
        path_->setMinimumWidth(0);
        pathLabel->setBuddy(path_);
        pathLayout->addWidget(pathLabel);
        pathLayout->addWidget(path_);
        auto* choose = actionButton(QStringLiteral("选择目录…"), pathContainer_, QStringLiteral("maintenance_choose_log_directory"));
        pathLayout->addWidget(choose);
        auto* revert = actionButton(QStringLiteral("还原更改"), pathContainer_, QStringLiteral("maintenance_revert_directory"));
        // A mouse press must not commit the line edit before Revert is clicked.
        revert->setFocusPolicy(Qt::TabFocus);
        pathLayout->addWidget(revert);
        connect(revert, &QPushButton::clicked, this, [this] {
            repairingDirectory_ = false;
            setProperty("settingsPendingChanges", false);
            refreshPreferences();
            showStatus(QStringLiteral("已还原为保存的配置。"));
        });
        diskPath_ = textLabel({}, pathContainer_, QStringLiteral("maintenance_log_file"), true);
        diskPath_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        pathLayout->addWidget(diskPath_);
        logs->addWidget(pathContainer_);
        openLogs_ = actionButton(QStringLiteral("查看日志"), logs->parentWidget(), QStringLiteral("maintenance_open_logs"));
        logs->addWidget(openLogs_);

        auto* usage = card(body, QStringLiteral("maintenance_usage_card"), QStringLiteral("节点使用频次"),
            QStringLiteral("统计节点库确认成功添加至画布的次数，按节点类型汇总，用于频次排序。"));
        usageSummary_ = textLabel({}, usage->parentWidget(), QStringLiteral("maintenance_usage_summary"));
        usageSummary_->setAccessibleName(QStringLiteral("节点使用频次统计"));
        usage->addWidget(usageSummary_);
        usage->addWidget(textLabel(QStringLiteral("仅清除使用次数，保留收藏、最近使用、项目和其它设置。"),
                                   usage->parentWidget(), QStringLiteral("maintenance_usage_hint"), true));
        resetUsage_ = actionButton(QStringLiteral("重置使用次数…"), usage->parentWidget(), QStringLiteral("maintenance_reset_usage"));
        usage->addWidget(resetUsage_);

        auto* cache = card(body, QStringLiteral("maintenance_cache_card"), QStringLiteral("可再生成缓存"),
            QStringLiteral("清理应用缓存目录内生成的缩略图、帧预览与波形图片。当前 Qt 页面尚未生成这类磁盘缓存，没有文件可清理时会显示 0。用户源文件、配置、草稿、字体、主题和壁纸均保留。"));
        cache->addWidget(textLabel(QDir::toNativeSeparators(maintenanceCacheDirectory()), cache->parentWidget(),
                                   QStringLiteral("maintenance_cache_directory"), true));
        clearCache_ = actionButton(QStringLiteral("清理缓存…"), cache->parentWidget(), QStringLiteral("maintenance_clear_cache"));
        cache->addWidget(clearCache_);
        status_ = textLabel({}, this, QStringLiteral("maintenance_status"));
        status_->setAccessibleName(QStringLiteral("维护操作结果"));
        status_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        status_->hide();
        body->addWidget(status_);

        connect(diagnostics_, &QCheckBox::toggled, this, [this] { persist(); });
        connect(save_, &QCheckBox::toggled, this, [this] { persist(); });
        connect(verbose_, &QCheckBox::toggled, this, [this](bool enabled) {
            if (enabled && !confirm(this, QStringLiteral("maintenance_verbose_confirmation"),
                    QStringLiteral("开启非常详细的日志？"),
                    QStringLiteral("额外的诊断记录可能增加资源开销和日志体积。仅在排查问题时开启；不会逐帧写入日志。"), QStringLiteral("开启"))) {
                const QSignalBlocker block(verbose_);
                verbose_->setChecked(false);
                return;
            }
            persist();
        });
        connect(path_, &QLineEdit::textChanged, this, [this] {
            setProperty("settingsPendingChanges", service_ && path_->text() != service_->preferences().logDirectory);
        });
        // Tab reaches Choose before Revert. Keep the draft until focus leaves
        // the editor and both buttons, or the user explicitly presses Enter.
        const auto finishDirectoryEdit = [this, choose, revert](const QWidget* next) {
            directorySaveDeferred_ = next == choose || next == revert;
            if (!directorySaveDeferred_ && property("settingsPendingChanges").toBool()) persist(true);
        };
        connect(path_, &QLineEdit::editingFinished, this, [finishDirectoryEdit] {
            finishDirectoryEdit(QApplication::focusWidget());
        });
        connect(qApp, &QApplication::focusChanged, this, [this, finishDirectoryEdit](QWidget*, QWidget* next) {
            if (directorySaveDeferred_ && next != path_) finishDirectoryEdit(next);
        });
        connect(choose, &QPushButton::clicked, this, [this] {
            const auto directory = QFileDialog::getExistingDirectory(this, QStringLiteral("选择日志保存目录"), path_->text());
            if (directory.isEmpty()) return;
            path_->setText(directory);
            persist(true);
        });
        connect(openLogs_, &QPushButton::clicked, this, [this] { showLogs(); });
        connect(resetUsage_, &QPushButton::clicked, this, [this] { resetUsage(); });
        connect(clearCache_, &QPushButton::clicked, this, [this] { clearCache(); });
        if (service_) {
            connect(service_, &MaintenanceLogService::preferencesChanged, this, [this] { refreshPreferences(); });
            connect(service_, &MaintenanceLogService::errorOccurred, this, [this](const QString& error) { showStatus(error); });
        }
        if (workspace) {
            connect(workspace->library(), &widgets::NodeLibraryPanel::usageCountsChanged, this, [this] { refreshUsage(); });
            connect(workspace, &EditorWorkspace::operationFinished, this, [this] { refreshAvailability(); });
            connect(workspace, &QObject::destroyed, this, [this] {
                editor_.clear();
                service_.clear();
                refreshAvailability();
                refreshUsage();
            });
        }
        refreshPreferences();
        refreshUsage();
        refreshAvailability();
    }

protected:
    void showEvent(QShowEvent* event) override {
        QWidget::showEvent(event);
        if (service_) service_->reloadPreferences();
        refreshPreferences();
        refreshUsage();
        refreshAvailability();
    }

private:
    void showStatus(const QString& text) { setLocalizedText(status_, text); status_->show(); }
    void refreshAvailability() {
        const bool enabled = editor_ && service_;
        diagnostics_->setEnabled(enabled); verbose_->setEnabled(enabled); save_->setEnabled(enabled);
        pathContainer_->setEnabled(enabled); openLogs_->setEnabled(enabled);
        clearCache_->setEnabled(enabled && !cleaning_ && !editor_->busy());
        resetUsage_->setEnabled(enabled && editor_->library()->usageStatistics().hasData);
    }
    void refreshPreferences() {
        if (!service_) return;
        const auto preferences = service_->preferences();
        const QSignalBlocker diagnosticBlock(diagnostics_), verboseBlock(verbose_), saveBlock(save_);
        diagnostics_->setChecked(preferences.diagnostics);
        verbose_->setChecked(preferences.veryVerboseLogs);
        save_->setChecked(preferences.saveLogs);
        if (!property("settingsPendingChanges").toBool()) path_->setText(preferences.logDirectory);
        pathContainer_->setVisible(preferences.saveLogs || repairingDirectory_ || property("settingsPendingChanges").toBool());
        setLocalizedText(diskPath_, QStringLiteral("当前文件：%1\n最多 4 MiB，保留一份轮转备份；关闭保存后不再写入。"),
                         {QDir::toNativeSeparators(service_->logFilePath())});
    }
    void persist(bool directoryEdited = false) {
        if (!service_) return;
        const bool applyDirectory = directoryEdited || save_->isChecked();
        const MaintenancePreferences preferences{diagnostics_->isChecked(), verbose_->isChecked(), save_->isChecked(),
            applyDirectory ? path_->text().trimmed() : service_->preferences().logDirectory};
        if (service_->setPreferences(preferences)) {
            if (applyDirectory) {
                repairingDirectory_ = false;
                setProperty("settingsPendingChanges", false);
            }
            showStatus(service_->lastError().isEmpty() ? QStringLiteral("设置已保存") : service_->lastError());
        } else {
            if (preferences.saveLogs && !service_->preferences().saveLogs) repairingDirectory_ = true;
            showStatus(service_->lastError());
        }
        refreshPreferences();
    }
    void refreshUsage() {
        if (!editor_) { usageSummary_->setText(QStringLiteral("当前没有可用的编辑器")); resetUsage_->setEnabled(false); return; }
        const auto statistics = editor_->library()->usageStatistics();
        setLocalizedText(usageSummary_, QStringLiteral("已记录 %1 种节点，共 %2 次使用"),
                         {QString::number(statistics.nodeTypes), QString::number(statistics.totalUses)});
        resetUsage_->setEnabled(statistics.hasData);
    }
    void resetUsage() {
        if (!editor_ || !confirm(this, QStringLiteral("maintenance_usage_confirmation"), QStringLiteral("重置节点使用频次？"),
                QStringLiteral("清除本机记录的全部节点使用次数，之后重新累计。收藏、最近使用、项目与其它设置保持不变。此操作无法撤销。"), QStringLiteral("重置"))) return;
        if (!editor_) return;
        showStatus(editor_->library()->resetUsageCounts() ? QStringLiteral("节点使用次数已重置")
                   : QStringLiteral("无法保存重置结果，请检查配置目录权限；当前计数已保留。"));
        refreshUsage();
    }
    void clearCache() {
        if (!editor_ || cleaning_ || editor_->busy()) return;
        if (!confirm(this, QStringLiteral("maintenance_cache_confirmation"), QStringLiteral("清理可再生成缓存？"),
                QStringLiteral("仅删除应用缓存目录内已识别的缩略图、帧预览与波形图片。仍被已打开文档引用的文件、未知文件和符号链接均保留。\n源文件、配置、草稿、主题、字体与壁纸不参与清理。"), QStringLiteral("清理"))) return;
        if (!editor_ || editor_->busy()) return;
        cleaning_ = true;
        refreshAvailability();
        showStatus(QStringLiteral("正在检查并清理缓存…"));
        const auto protectedPaths = workspaceProtectedPaths();
        auto* watcher = new QFutureWatcher<MaintenanceCacheResult>(this);
        connect(watcher, &QFutureWatcher<MaintenanceCacheResult>::finished, this, [this, watcher] {
            const auto result = watcher->result();
            watcher->deleteLater();
            cleaning_ = false;
            refreshAvailability();
            const auto summary = QStringLiteral("已清理 %1 个文件，释放 %2；保留 %3 项，拒绝 %4 个符号链接。")
                .arg(result.deletedFiles).arg(QLocale().formattedDataSize(result.freedBytes)).arg(result.retainedEntries).arg(result.rejectedLinks);
            showStatus(result.error.isEmpty() ? summary + (result.failedOperations ? QStringLiteral(" 部分操作未完成，请稍后重试。") : QString())
                       : summary + QLatin1Char(' ') + result.error);
        });
        watcher->setFuture(QtConcurrent::run([protectedPaths] { return clearRegenerableCache({}, protectedPaths); }));
    }
    void showLogs() {
        if (!service_) return;
        if (viewer_) { viewer_->show(); viewer_->raise(); viewer_->activateWindow(); return; }
        auto* dialog = new QDialog(this);
        viewer_ = dialog;
        dialog->setObjectName(QStringLiteral("maintenance_log_viewer"));
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        dialog->setWindowTitle(QStringLiteral("日志"));
        dialog->resize(800, 560);
        auto* layout = new QVBoxLayout(dialog);
        layout->setContentsMargins(20, 20, 20, 20);
        layout->setSpacing(12);
        layout->addWidget(textLabel(QStringLiteral("本窗口最近 1000 条日志，文本上限约 512 KiB。清空只影响当前查看记录，已保存的日志文件保留。"),
                                    dialog, QStringLiteral("maintenance_logs_hint"), true));
        auto* text = new QPlainTextEdit(dialog);
        text->setObjectName(QStringLiteral("maintenance_log_text"));
        text->setAccessibleName(QStringLiteral("当前窗口日志"));
        text->setReadOnly(true);
        text->setMaximumBlockCount(static_cast<int>(MaintenanceLogService::maximumEntries));
        layout->addWidget(text, 1);
        const QPointer<MaintenanceLogService> service(service_);
        const auto refresh = [service, text] {
            if (!service) return;
            const bool atEnd = text->verticalScrollBar()->value() >= text->verticalScrollBar()->maximum();
            const auto oldPosition = text->verticalScrollBar()->value();
            text->setPlainText(service->entries().join(QLatin1Char('\n')));
            text->verticalScrollBar()->setValue(atEnd ? text->verticalScrollBar()->maximum() : oldPosition);
        };
        auto* update = new QTimer(dialog);
        update->setSingleShot(true);
        update->setInterval(80);
        connect(service_, &MaintenanceLogService::entriesChanged, dialog, [update] { if (!update->isActive()) update->start(); });
        connect(update, &QTimer::timeout, dialog, refresh);
        refresh();
        auto* clear = actionButton(QStringLiteral("清空当前日志…"), dialog, QStringLiteral("maintenance_clear_logs"));
        layout->addWidget(clear);
        connect(clear, &QPushButton::clicked, dialog, [service, dialog] {
            if (service && confirm(dialog, QStringLiteral("maintenance_logs_confirmation"), QStringLiteral("清空当前日志？"),
                    QStringLiteral("清空本窗口当前查看的日志。已保存到磁盘的日志文件仍会保留。"), QStringLiteral("清空"))) {
                if (service) service->clear();
            }
        });
        connect(service_, &QObject::destroyed, dialog, [clear] { clear->setEnabled(false); });
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
        connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::close);
        layout->addWidget(buttons);
        dialog->show();
    }

    QPointer<EditorWorkspace> editor_;
    QPointer<MaintenanceLogService> service_;
    QPointer<QDialog> viewer_;
    QCheckBox* diagnostics_ = nullptr;
    QCheckBox* verbose_ = nullptr;
    QCheckBox* save_ = nullptr;
    QWidget* pathContainer_ = nullptr;
    QLineEdit* path_ = nullptr;
    QLabel* diskPath_ = nullptr;
    QLabel* usageSummary_ = nullptr;
    QLabel* status_ = nullptr;
    QPushButton* openLogs_ = nullptr;
    QPushButton* resetUsage_ = nullptr;
    QPushButton* clearCache_ = nullptr;
    bool directorySaveDeferred_ = false;
    bool repairingDirectory_ = false;
    bool cleaning_ = false;
};
} // namespace

void recordApplicationLog(const QString& message, const QString& source, const QString& level) {
    const auto sanitized = safeMessage(message);
    if (sanitized.isEmpty()) return;
    const auto category = source == "backend" || source == "plugins" || source == "queue" ? source : QStringLiteral("frontend");
    const auto severity = level == "error" || level == "warning" || level == "debug" ? level : QStringLiteral("info");
    std::lock_guard lock(frontendLogMutex);
    frontendLogs.push_back({++frontendLogSequence, sanitized, category, severity});
    while (frontendLogs.size() > 512) frontendLogs.pop_front();
}

QString sanitizedLogMessage(const QString& message) { return safeMessage(message); }

void installApplicationLogCapture() {
    static std::once_flag installed;
    std::call_once(installed, [] {
        const auto preferences = loadPreferences();
        qApp->setProperty(debugLoggingProperty, preferences.diagnostics || preferences.veryVerboseLogs);
        qApp->installEventFilter(new UiDiagnostics(qApp));
        previousMessageHandler.store(qInstallMessageHandler([](QtMsgType type, const QMessageLogContext& context, const QString& message) {
            const auto level = type == QtCriticalMsg || type == QtFatalMsg ? QStringLiteral("error") : type == QtWarningMsg ? QStringLiteral("warning") :
                type == QtDebugMsg ? QStringLiteral("debug") : QStringLiteral("info");
            recordApplicationLog(message, QStringLiteral("frontend"), level);
            if (const auto handler = previousMessageHandler.load()) handler(type, context, message);
            else std::fprintf(stderr, "%s\n", qPrintable(safeMessage(message)));
        }));
    });
}

MaintenanceLogService::MaintenanceLogService(EditorWorkspace* workspace) : QObject(workspace), preferences_(loadPreferences()) {
    setObjectName(QLatin1String(serviceName));
    if (qApp) qApp->installEventFilter(this);
    if (!workspace) return;
    connect(workspace, &EditorWorkspace::message, this, [this](const QString& message) { record(message); });
    const auto transport = workspace->runtimeBackend();
    quint64 frontendCursor;
    { std::lock_guard lock(frontendLogMutex); frontendCursor = frontendLogSequence; }
    auto* backendLogs = new QTimer(this);
    backendLogs->setInterval(250);
    connect(backendLogs, &QTimer::timeout, this, [this, transport, frontendCursor, cursor = std::uint64_t{0}]() mutable {
        std::vector<FrontendDiagnostic> frontend;
        {
            std::lock_guard lock(frontendLogMutex);
            for (const auto& entry : frontendLogs) if (entry.sequence > frontendCursor) frontend.push_back(entry);
            frontendCursor = frontendLogSequence;
        }
        for (const auto& entry : frontend) record(entry.message, entry.source, entry.level);
        if (!transport) return;
        for (const auto& event : transport->diagnosticsAfter(cursor)) {
            const auto level = event.level == backend::DiagnosticLevel::error ? QStringLiteral("error") :
                event.level == backend::DiagnosticLevel::warning ? QStringLiteral("warning") :
                event.level == backend::DiagnosticLevel::trace ? QStringLiteral("debug") : QStringLiteral("info");
            record(QString::fromStdString(event.message), QStringLiteral("backend"), level);
        }
    });
    backendLogs->start();
    const QPointer<commands::GraphCommandStack> commands(workspace->commands());
    connect(workspace, &EditorWorkspace::operationFinished, this, [this, commands](bool success) {
        if (!commands || (!preferences_.diagnostics && !preferences_.veryVerboseLogs)) return;
        append(localize(QStringLiteral("操作%1；节点 %2，连线 %3")).arg(success ? localize(QStringLiteral("成功")) : QStringLiteral("未完成"))
                   .arg(commands->graph().nodes.size()).arg(commands->graph().connections.size()), localize(QStringLiteral("诊断")));
    });
    auto* graphSummary = new QTimer(this);
    graphSummary->setSingleShot(true);
    graphSummary->setInterval(300);
    connect(workspace->commands(), &commands::GraphCommandStack::graphChanged, this, [this, graphSummary] {
        if (preferences_.veryVerboseLogs) graphSummary->start();
        else graphSummary->stop();
    });
    connect(graphSummary, &QTimer::timeout, this, [this, commands] {
        if (!commands || !preferences_.veryVerboseLogs) return;
        append(localize(QStringLiteral("图变更汇总；节点 %1，连线 %2，撤销记录 %3"))
                   .arg(commands->graph().nodes.size()).arg(commands->graph().connections.size())
                   .arg(commands->undoCount()), localize(QStringLiteral("详细诊断")));
    });
}

MaintenancePreferences MaintenanceLogService::preferences() const { return preferences_; }
QStringList MaintenanceLogService::entries() const { return entries_; }
QString MaintenanceLogService::lastError() const { return lastError_; }

QString MaintenanceLogService::logFilePath() const {
    const auto directory = preferences_.logDirectory.isEmpty()
        ? QDir(QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation)).filePath(QStringLiteral("logs"))
        : preferences_.logDirectory;
    return QDir(directory).filePath(QStringLiteral("ffmpegpp_%1.log").arg(QDate::currentDate().toString(Qt::ISODate)));
}

bool MaintenanceLogService::setPreferences(const MaintenancePreferences& requested) {
    auto preferences = requested;
    preferences.logDirectory = preferences.logDirectory.trimmed();
    // A previously saved directory can disappear or be replaced while logging is off.
    // Validate every new path and every attempt to use a path for writing.
    if (!preferences.logDirectory.isEmpty() && (preferences.saveLogs || preferences.logDirectory != preferences_.logDirectory)) {
        if (hasParentTraversal(preferences.logDirectory) || cleanAbsolute(preferences.logDirectory).isEmpty() ||
            hasLinkedComponent(preferences.logDirectory) ||
            (QFileInfo::exists(preferences.logDirectory) && !QFileInfo(preferences.logDirectory).isDir())) {
            reportError(QStringLiteral("日志目录必须是绝对路径且不能经过符号链接。设置未更改。"));
            return false;
        }
        preferences.logDirectory = cleanAbsolute(preferences.logDirectory);
    }
    QSettings settings;
    settings.setValue(QLatin1String(diagnosticsKey), preferences.diagnostics);
    settings.setValue(QLatin1String(verboseKey), preferences.veryVerboseLogs);
    settings.setValue(QLatin1String(saveLogsKey), preferences.saveLogs);
    settings.setValue(QLatin1String(logDirectoryKey), preferences.logDirectory);
    settings.sync();
    if (settings.status() != QSettings::NoError) {
        reportError(QStringLiteral("无法保存诊断偏好，请检查配置目录权限。"));
        return false;
    }
    const bool diagnosticsBecameEnabled = !preferences_.diagnostics && preferences.diagnostics;
    const bool verboseBecameEnabled = !preferences_.veryVerboseLogs && preferences.veryVerboseLogs;
    preferences_ = preferences;
    if (qApp) qApp->setProperty(debugLoggingProperty, preferences.diagnostics || preferences.veryVerboseLogs);
    lastError_.clear();
    emit preferencesChanged();
    if (qApp) qApp->setProperty(preferencesRevision, qApp->property(preferencesRevision).toULongLong() + 1);
    if (diagnosticsBecameEnabled || verboseBecameEnabled) append(localize(QStringLiteral("诊断已开启；Qt %1；%2；%3"))
        .arg(QString::fromLatin1(qVersion()), QSysInfo::prettyProductName(), QSysInfo::currentCpuArchitecture()), localize(QStringLiteral("诊断")));
    return true;
}

void MaintenanceLogService::reloadPreferences() {
    const auto preferences = loadPreferences();
    if (preferences_ == preferences) return;
    preferences_ = preferences;
    if (qApp) qApp->setProperty(debugLoggingProperty, preferences.diagnostics || preferences.veryVerboseLogs);
    emit preferencesChanged();
}

bool MaintenanceLogService::eventFilter(QObject* watched, QEvent* event) {
    if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
        static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == preferencesRevision) reloadPreferences();
    return QObject::eventFilter(watched, event);
}

void MaintenanceLogService::clear() { entries_.clear(); retainedCharacters_ = 0; emit entriesChanged(); }

void MaintenanceLogService::record(const QString& message, const QString& source, const QString& level) {
    if (level == QStringLiteral("debug") && !preferences_.diagnostics && !preferences_.veryVerboseLogs) return;
    const auto category = (source == "backend" || source == "plugins" || source == "queue") ? source : QStringLiteral("frontend");
    const auto severity = (level == "error" || level == "warning" || level == "debug") ? level : QStringLiteral("info");
    append(message, category + '/' + severity);
}

void MaintenanceLogService::append(const QString& message, const QString& category) {
    const auto sanitized = safeMessage(message);
    if (sanitized.isEmpty()) return;
    const auto line = QStringLiteral("%1 · %2 · %3").arg(QDateTime::currentDateTime().toString(Qt::ISODateWithMs), category, sanitized);
    entries_.append(line);
    retainedCharacters_ += line.size();
    while (entries_.size() > maximumEntries || retainedCharacters_ > maximumRetainedCharacters) retainedCharacters_ -= entries_.takeFirst().size();
    if (preferences_.saveLogs) writeLine(line + QLatin1Char('\n'));
    emit entriesChanged();
}

void MaintenanceLogService::reportError(const QString& message) {
    if (lastError_ == message) return;
    lastError_ = message;
    emit errorOccurred(message);
}

void MaintenanceLogService::writeLine(const QString& line) {
    const auto filePath = logFilePath();
    const auto directory = QFileInfo(filePath).absolutePath();
    if (cleanAbsolute(directory).isEmpty() || hasLinkedComponent(filePath) || !QDir().mkpath(directory) || hasLinkedComponent(filePath)) {
        reportError(QStringLiteral("无法写入日志：目录不可用或包含符号链接。内存日志仍可查看。"));
        return;
    }
    const auto backup = filePath + QStringLiteral(".1");
    const auto bytes = line.toUtf8();
    QFile file(filePath);
    if (QFileInfo::exists(filePath) && (!QFileInfo(filePath).isFile() || QFileInfo(filePath).isSymbolicLink())) {
        reportError(localize(QStringLiteral("无法写入日志：目标不是普通文件。内存日志仍可查看。")));
        return;
    }
    if (file.size() + bytes.size() > maximumLogFileBytes) {
        if (hasLinkedComponent(backup) || (QFileInfo::exists(backup) && (!QFileInfo(backup).isFile() || !QFile::remove(backup))) || !file.rename(backup)) {
            reportError(localize(QStringLiteral("日志轮转未完成，已暂停本次文件写入。内存日志仍可查看。")));
            return;
        }
        file.setFileName(filePath);
    }
    const bool existed = QFileInfo::exists(filePath);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Append)) {
        reportError(localize(QStringLiteral("无法打开日志文件，请检查目录权限。内存日志仍可查看。")));
        return;
    }
    if (!existed) file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    if (file.write(bytes) != bytes.size() || !file.flush()) {
        reportError(localize(QStringLiteral("日志文件写入失败，请检查可用空间和目录权限。内存日志仍可查看。")));
        return;
    }
    lastError_.clear();
}

QString maintenanceCacheDirectory() { return QStandardPaths::writableLocation(QStandardPaths::CacheLocation); }
QStringList regenerableCacheSubdirectories() { return {QStringLiteral("thumbnails"), QStringLiteral("frame-previews"), QStringLiteral("waveforms")}; }

MaintenanceCacheResult clearRegenerableCache(const QString& candidateRoot, const QStringList& protectedPaths) {
    MaintenanceCacheResult result;
    const auto expected = cleanAbsolute(maintenanceCacheDirectory());
    const auto requested = candidateRoot.isEmpty() ? expected : cleanAbsolute(candidateRoot);
    if (expected.isEmpty() || requested.isEmpty() || requested != expected || hasParentTraversal(candidateRoot) || expected == QDir::rootPath()) {
        result.failedOperations = 1;
        result.error = localize(QStringLiteral("拒绝清理：目标必须是本应用的缓存目录。未删除任何文件。"));
        return result;
    }
    if (hasLinkedComponent(requested)) {
        result.failedOperations = 1; result.rejectedLinks = 1;
        result.error = localize(QStringLiteral("拒绝清理：缓存路径包含符号链接。未删除任何文件。"));
        return result;
    }
    const QFileInfo root(requested);
    if (!root.exists()) return result;
    if (!root.isDir() || root.canonicalFilePath() != requested) {
        result.failedOperations = 1;
        result.error = localize(QStringLiteral("拒绝清理：无法确认缓存目录边界。未删除任何文件。"));
        return result;
    }
#ifdef Q_OS_UNIX
    const auto directory = openCacheRoot(requested);
    if (directory.get() < 0) {
        result.failedOperations = 1;
        result.error = localize(QStringLiteral("无法安全打开缓存目录，请检查权限后重试。"));
        return result;
    }
    scanCache(directory.get(), requested, false, 0, normalizedProtectedPaths(protectedPaths), result);
#else
    // Without descriptor-relative no-follow deletion, fail closed rather than
    // permit a directory replacement to redirect deletion outside App Cache.
    result.failedOperations = 1;
    result.error = localize(QStringLiteral("当前平台尚不支持安全缓存清理，已保留全部文件。"));
#endif
    return result;
}

void initializeMaintenance(EditorWorkspace* workspace) { (void)maintenanceLogService(workspace); }
MaintenanceLogService* maintenanceLogService(EditorWorkspace* workspace) {
    if (!workspace) return nullptr;
    if (auto* existing = workspace->findChild<MaintenanceLogService*>(QLatin1String(serviceName), Qt::FindDirectChildrenOnly)) return existing;
    return new MaintenanceLogService(workspace);
}
QWidget* createMaintenanceSettingsPanel(EditorWorkspace* workspace, QWidget* parent) { return new MaintenancePanel(workspace, parent); }

} // namespace ffmpegpp::app
