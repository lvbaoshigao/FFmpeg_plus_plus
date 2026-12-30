#include "runtime_settings.h"
#include "runtime_install.h"

#include "backend_runtime.h"
#include "editor_workspace.h"
#include "general_settings.h"
#include "node_form_schema.h"
#include "property_panel.h"

#include <QCoreApplication>
#include <QDesktopServices>
#include <QDir>
#include <QFileDialog>
#include <QFileInfo>
#include <QFrame>
#include <QFutureWatcher>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QMetaObject>
#include <QPointer>
#include <QPushButton>
#include <QSettings>
#include <QShowEvent>
#include <QSpinBox>
#include <QStandardPaths>
#include <QStyleOptionButton>
#include <QStylePainter>
#include <QUrl>
#include <QUuid>
#include <QVBoxLayout>
#include <QtConcurrent>

#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <exception>
#include <functional>
#include <limits>
#include <map>
#include <mutex>
#include <optional>
#include <utility>

namespace ffmpegpp::app {
namespace {
using Json = model::Json;
using NativeBackend = std::shared_ptr<backend::CAbiBackend>;
using StatusRenderer = std::function<QString()>;
using namespace std::chrono_literals;

// Preserve native button behavior while allowing long translated actions to
// grow vertically inside narrow settings pages.
class WrappingActionButton final : public QPushButton {
public:
    explicit WrappingActionButton(const QString& text, QWidget* parent = nullptr) : QPushButton(text, parent) {
        QSizePolicy policy(QSizePolicy::Preferred, QSizePolicy::Preferred);
        policy.setHeightForWidth(true);
        setSizePolicy(policy);
    }
    bool hasHeightForWidth() const override { return true; }
    QSize sizeHint() const override {
        auto natural = QPushButton::sizeHint();
        natural.setHeight(heightForWidth(natural.width()));
        return natural;
    }
    QSize minimumSizeHint() const override {
        const auto natural = sizeHint();
        return {qMin(160, natural.width()), natural.height()};
    }
    int heightForWidth(int width) const override {
        QStyleOptionButton option;
        initStyleOption(&option);
        option.rect = QRect(0, 0, qMax(1, width), QPushButton::sizeHint().height());
        const auto area = style()->subElementRect(QStyle::SE_PushButtonContents, &option, this);
        const auto bounds = fontMetrics().boundingRect(
            QRect(0, 0, qMax(1, area.width()), std::numeric_limits<int>::max()), textFlags(), text());
        return qMax(QPushButton::sizeHint().height(), bounds.height() + qMax(0, option.rect.height() - area.height()));
    }
protected:
    void changeEvent(QEvent* event) override {
        QPushButton::changeEvent(event);
        if (event->type() == QEvent::FontChange || event->type() == QEvent::StyleChange ||
            event->type() == QEvent::LanguageChange) updateGeometry();
    }
    void paintEvent(QPaintEvent*) override {
        QStyleOptionButton option;
        initStyleOption(&option);
        auto area = style()->subElementRect(QStyle::SE_PushButtonContents, &option, this);
        auto chrome = option;
        chrome.text.clear();
        QStylePainter painter(this);
        painter.drawControl(QStyle::CE_PushButton, chrome);
        if (option.state & (QStyle::State_Sunken | QStyle::State_On))
            area.translate(style()->pixelMetric(QStyle::PM_ButtonShiftHorizontal, &option, this),
                           style()->pixelMetric(QStyle::PM_ButtonShiftVertical, &option, this));
        style()->drawItemText(&painter, area, textFlags(), option.palette, isEnabled(), text(), QPalette::ButtonText);
    }
private:
    int textFlags() const {
        return Qt::AlignCenter | Qt::TextWordWrap | Qt::TextShowMnemonic;
    }
};

QString normalizedPath(const QString& path) {
    auto value = path.trimmed();
    if (value.isEmpty()) return {};
    if (value == QStringLiteral("~")) value = QDir::homePath();
    else if (value.startsWith(QStringLiteral("~/"))) value = QDir::home().filePath(value.mid(2));
    return QDir::cleanPath(QDir::fromNativeSeparators(value));
}

QString normalizedToolPath(const QString& path) {
    // Preserve explicit directory components such as ./ before cleanPath removes them.
    const auto value = normalizedPath(path);
    if (QDir::fromNativeSeparators(path).contains(QLatin1Char('/')) && QDir::isRelativePath(value))
        return QFileInfo(value).absoluteFilePath();
    return value;
}

bool invalidPath(const QString& path) {
    return path.contains(QChar::Null) || path.contains(QLatin1Char('\n')) || path.contains(QLatin1Char('\r'));
}

bool executableFile(const QString& path) {
    const QFileInfo file(path);
    return file.isFile() && file.isExecutable();
}

QString toolName(const QString& name) {
#ifdef Q_OS_WIN
    return name + QStringLiteral(".exe");
#else
    return name;
#endif
}

QString discoverTool(const QString& name) {
    const auto binaryName = toolName(name);
    const auto managed = managedRuntimeTools();
    if (managed.valid()) return name == QStringLiteral("ffmpeg") ? managed.ffmpeg : managed.ffprobe;
    const auto bundled = QDir(QCoreApplication::applicationDirPath()).filePath(binaryName);
    if (executableFile(bundled)) return QFileInfo(bundled).absoluteFilePath();
    const auto fromPath = QStandardPaths::findExecutable(binaryName);
    if (!fromPath.isEmpty()) return fromPath;
#ifdef Q_OS_WIN
    const QStringList locations {QStringLiteral("C:/ffmpeg/bin"), QStringLiteral("C:/Program Files/ffmpeg/bin"),
                                  QDir::home().filePath(QStringLiteral("ffmpeg/bin")),
                                  QDir::home().filePath(QStringLiteral("AppData/Local/ffmpeg/bin"))};
#else
    const QStringList locations {QStringLiteral("/usr/bin"), QStringLiteral("/usr/local/bin"),
                                  QStringLiteral("/snap/bin"), QDir::home().filePath(QStringLiteral(".local/bin"))};
#endif
    for (const auto& location : locations) {
        const auto path = QDir(location).filePath(binaryName);
        if (executableFile(path)) return path;
    }
    // Non-empty also resets a previously configured custom path in set_paths.
    return binaryName;
}

QString configuredTool(const QString& configured, const QString& name) {
    const auto value = normalizedToolPath(configured);
    if (value.isEmpty()) return discoverTool(name);
    if (!value.contains(QLatin1Char('/'))) {
        const auto resolved = QStandardPaths::findExecutable(value);
        if (!resolved.isEmpty()) return resolved;
        return value;
    }
    const auto absolute = QFileInfo(value).absoluteFilePath();
    (void)retainManagedRuntimePath(absolute);
    return absolute;
}

Json failure(const QString& message, const char* code = "runtime_settings_error") {
    return {{"success", false}, {"error", message.toStdString()}, {"error_code", code}};
}

bool successful(const Json& response) {
    const auto value = response.find("success");
    return response.is_object() && value != response.end() && value->is_boolean() && value->get<bool>();
}

QString jsonString(const Json& object, const char* key) {
    const auto value = object.find(key);
    return value != object.end() && value->is_string() ? QString::fromStdString(value->get<std::string>()) : QString();
}

using Clock = RuntimeRequestContext::Clock;
constexpr auto waitSlice = 10ms;
constexpr auto cancelGrace = 500ms;
constexpr auto actionCancelGrace = 1s;

bool stopped(const RuntimeRequestContext& context) {
    return context.cancelled() || Clock::now() >= context.deadline();
}

Json stoppedResponse(const RuntimeRequestContext& context) {
    return context.cancelled() ? failure(localize(QStringLiteral("源文件探测已取消")), "cancelled")
                               : failure(localize(QStringLiteral("源文件探测超时")), "timeout");
}

bool waitForResponse(backend::BackendFuture& future, const RuntimeRequestContext& context) {
    while (!stopped(context)) {
        if (future.wait_until(std::min(context.deadline(), Clock::now() + waitSlice)) == std::future_status::ready)
            return !stopped(context);
    }
    return false;
}

// A transport timeout does not prove that native work stopped. Keep its path
// configuration pinned until a terminal reply or a new native session.
struct RuntimeResponse {
    Json value;
    bool terminal = false;
};

RuntimeResponse consumeResponse(backend::BackendFuture& future) {
    try {
        const auto result = future.get();
        if (!result.ok()) {
            const auto* error = result.failure();
            return {failure(error ? QString::fromStdString(error->message) : localize(QStringLiteral("后端没有返回结果")),
                            error ? backend::backendErrorCodeName(error->code) : "invalid_response"),
                    error && (error->code == backend::BackendErrorCode::request_rejected ||
                              error->code == backend::BackendErrorCode::duplicate_id ||
                              error->code == backend::BackendErrorCode::backend_unavailable)};
        }
        auto parsed = Json::parse(result.value()->json, nullptr, false);
        if (!parsed.is_object() || !parsed.contains("success") || !parsed["success"].is_boolean())
            return {failure(localize(QStringLiteral("后端返回了无效的结果")), "invalid_response"), false};
        return {std::move(parsed), true};
    } catch (const std::exception& error) {
        return {failure(QString::fromUtf8(error.what()), "backend_error"), false};
    }
}

backend::BackendFuture submit(const NativeBackend& backend, const char* action, Json parameters,
                              backend::BackendTimeout timeout, std::string id = {}) {
    if (id.empty()) id = QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString();
    return backend->request(Json {{"id", std::move(id)},
                                  {"action", action}, {"params", std::move(parameters)}}.dump(), timeout);
}

struct DeferredRuntimeWork {
    backend::BackendFuture future;
    std::uint64_t session;
    std::optional<Json> configuration;
};

struct RuntimeBackendState {
    std::mutex mutex;
    std::condition_variable changed;
    Json parameters;
    std::uint64_t session = 0;
    std::size_t active = 0;
    bool configuring = false;
    std::uint64_t uncertainSession = 0;
    // These promise futures own neither a backend nor a worker. Lease callers
    // reap them without blocking; no QtConcurrent reaper can delay pool exit.
    std::vector<DeferredRuntimeWork> deferred;
};

void reapDeferred(RuntimeBackendState& state, std::uint64_t session) {
    std::erase_if(state.deferred, [&](auto& work) {
        if (work.session != session) {
            if (work.configuration) state.configuring = false;
            return true; // Native re-init joins all work from the old session.
        }
        if (work.future.wait_for(0ms) != std::future_status::ready) return false;
        const auto completed = consumeResponse(work.future);
        if (!completed.terminal) state.uncertainSession = session;
        if (work.configuration) {
            state.configuring = false;
            if (successful(completed.value)) {
                state.parameters = *work.configuration;
                state.session = session;
            }
        }
        return true;
    });
}

std::shared_ptr<RuntimeBackendState> stateFor(const NativeBackend& backend) {
    static std::mutex registryMutex;
    static std::map<std::weak_ptr<backend::CAbiBackend>, std::shared_ptr<RuntimeBackendState>,
                    std::owner_less<std::weak_ptr<backend::CAbiBackend>>> registry;
    const std::scoped_lock lock(registryMutex);
    std::erase_if(registry, [](const auto& entry) { return entry.first.expired(); });
    auto& state = registry[std::weak_ptr<backend::CAbiBackend>(backend)];
    if (!state) state = std::make_shared<RuntimeBackendState>();
    return state;
}

class RuntimeLease {
public:
    explicit RuntimeLease(std::shared_ptr<RuntimeBackendState> state) : state_(std::move(state)) {}
    RuntimeLease(RuntimeLease&& other) noexcept : state_(std::move(other.state_)) {}
    RuntimeLease& operator=(RuntimeLease&&) = delete;
    RuntimeLease(const RuntimeLease&) = delete;
    RuntimeLease& operator=(const RuntimeLease&) = delete;
    void defer(backend::BackendFuture future, std::uint64_t session) {
        const std::scoped_lock lock(state_->mutex);
        state_->deferred.push_back({std::move(future), session, std::nullopt});
    }
    void markUncertain(std::uint64_t session) {
        const std::scoped_lock lock(state_->mutex);
        state_->uncertainSession = session;
    }
    ~RuntimeLease() {
        if (!state_) return;
        {
            const std::scoped_lock lock(state_->mutex);
            --state_->active;
        }
        state_->changed.notify_all();
    }
private:
    std::shared_ptr<RuntimeBackendState> state_;
};

struct LeaseResult {
    std::optional<RuntimeLease> lease;
    Json result;
};
LeaseResult configuredLease(const NativeBackend& backend, const RuntimeSettings& settings,
                            const RuntimeRequestContext& context) {
    if (!backend) return {std::nullopt, failure(localize(QStringLiteral("当前没有可用的后端")), "backend_unavailable")};
    if (stopped(context)) return {std::nullopt, stoppedResponse(context)};
    const auto parameters = runtimePathParameters(settings);
    for (const auto& key : {"ffmpeg", "ffprobe", "temp_dir"})
        if (invalidPath(QString::fromStdString(parameters.at(key).get<std::string>())))
            return {std::nullopt, failure(localize(QStringLiteral("路径不能包含换行符或空字符")), "invalid_path")};
    const auto state = stateFor(backend);
    std::unique_lock lock(state->mutex);
    for (;;) {
        if (stopped(context)) return {std::nullopt, stoppedResponse(context)};
        if (!ensureBackend(backend))
            return {std::nullopt, failure(localize(QStringLiteral("无法加载真实后端，请检查后端库路径")), "backend_unavailable")};
        const auto session = backend->sessionGeneration();
        reapDeferred(*state, session);
        if (!state->configuring && state->deferred.empty() && state->uncertainSession != session &&
            state->session == session && state->parameters == parameters) {
            ++state->active;
            return {RuntimeLease(state), Json {{"success", true}, {"data", {{"message", "paths already configured"}}}}};
        }
        if (!state->configuring && state->active == 0 && state->deferred.empty() && state->uncertainSession != session) break;
        // Cancellation and deadlines also apply to configuration contention.
        state->changed.wait_until(lock, std::min(context.deadline(), Clock::now() + waitSlice));
    }
    if (stopped(context)) return {std::nullopt, stoppedResponse(context)};
    const auto tempDirectory = QString::fromStdString(parameters.at("temp_dir").get<std::string>());
    if (!QDir().mkpath(tempDirectory))
        return {std::nullopt, failure(localize(QStringLiteral("无法创建中间文件目录：%1")).arg(tempDirectory), "invalid_directory")};
    const auto session = backend->sessionGeneration();
    state->configuring = true;
    lock.unlock(); // Other cancelled callers must not wait behind set_paths.
    auto future = submit(backend, "set_paths", parameters, 5s);
    const bool ready = waitForResponse(future, context);
    lock.lock();
    if (!ready) {
        state->deferred.push_back({std::move(future), session, parameters});
        return {std::nullopt, stoppedResponse(context)};
    }
    auto configured = consumeResponse(future);
    state->configuring = false;
    if (!configured.terminal) state->uncertainSession = session;
    state->changed.notify_all();
    if (!successful(configured.value)) return {std::nullopt, std::move(configured.value)};
    if (!backend->isInitialized() || backend->sessionGeneration() != session)
        return {std::nullopt, failure(localize(QStringLiteral("后端已重启，请重试当前操作")), "backend_restarted")};
    state->parameters = parameters;
    state->session = session;
    ++state->active;
    return {RuntimeLease(state), std::move(configured.value)};
}

QLabel* runtimeLabel(const QString& text, QWidget* parent, const QString& name, bool muted = false) {
    auto* label = new QLabel(parent);
    if (!text.isEmpty()) setLocalizedText(label, text);
    label->setObjectName(name);
    label->setTextFormat(Qt::PlainText);
    label->setMinimumWidth(0);
    label->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    label->setWordWrap(true);
    if (muted) label->setProperty("role", QStringLiteral("muted"));
    return label;
}

QString environmentDescription(const Json& result) {
    if (!successful(result)) return localize(QStringLiteral("检测失败：%1")).arg(jsonString(result, "error"));
    const auto data = result.find("data");
    if (data == result.end() || !data->is_object()) return localize(QStringLiteral("检测失败：后端没有返回工具信息"));
    QStringList lines;
    for (const auto& key : {"ffmpeg", "ffprobe"}) {
        const auto tool = data->find(key);
        if (tool == data->end() || !tool->is_object()) {
            lines << localize(QStringLiteral("%1：缺少检测信息")).arg(QString::fromLatin1(key));
            continue;
        }
        const bool found = tool->contains("found") && (*tool)["found"].is_boolean() && (*tool)["found"].get<bool>();
        lines << QStringLiteral("%1：%2").arg(QString::fromLatin1(key), found ? localize(QStringLiteral("可执行")) : localize(QStringLiteral("未就绪")));
        const auto path = jsonString(*tool, "path");
        if (!path.isEmpty()) lines << QDir::toNativeSeparators(path);
        const auto version = jsonString(*tool, "version");
        if (!version.isEmpty()) lines << version;
        const auto error = jsonString(*tool, "error");
        if (!error.isEmpty()) lines << error;
    }
    const auto guide = data->find("install_guide");
    if (guide != data->end() && guide->is_object()) {
        const auto steps = guide->find("steps");
        if (steps != guide->end() && steps->is_array())
            for (const auto& step : *steps) if (step.is_string()) lines << QString::fromStdString(step.get<std::string>());
    }
    return lines.join(QLatin1Char('\n'));
}

QString featuresDescription(const Json& result) {
    if (!successful(result)) return localize(QStringLiteral("查询失败：%1")).arg(jsonString(result, "error"));
    const auto data = result.find("data");
    if (data == result.end() || !data->is_object()) return localize(QStringLiteral("查询失败：后端没有返回能力信息"));
    QStringList accelerators;
    const auto list = data->find("hwaccels");
    if (list != data->end() && list->is_array())
        for (const auto& entry : *list) if (entry.is_string()) accelerators << QString::fromStdString(entry.get<std::string>());
    return localize(QStringLiteral("FFmpeg 构建支持的硬件加速接口：%1\n此列表不保证本机驱动或设备可用。"))
        .arg(accelerators.isEmpty() ? localize(QStringLiteral("没有返回可用列表，请先检测工具环境")) : accelerators.join(QStringLiteral("、")));
}

// A tool change never commits, validates or normalizes unrelated form fields.
bool saveToolPaths(const QString& ffmpeg, const QString& ffprobe) {
    QSettings settings;
    const auto ffmpegKey = QLatin1String(runtime_keys::ffmpegPath);
    const auto probeKey = QLatin1String(runtime_keys::ffprobePath);
    const auto previous = loadRuntimeSettings(settings);
    const auto oldFfmpeg = settings.value(ffmpegKey);
    const auto oldProbe = settings.value(probeKey);
    if (previous.ffmpegPath != ffmpeg) settings.setValue(ffmpegKey, ffmpeg);
    if (previous.ffprobePath != ffprobe) settings.setValue(probeKey, ffprobe);
    settings.sync();
    if (settings.status() == QSettings::NoError) return true;

    // QSettings instances share pending values even when sync fails.
    const auto restore = [&](QLatin1String key, const QVariant& value) {
        if (value.isValid()) settings.setValue(key, value);
        else settings.remove(key);
    };
    if (previous.ffmpegPath != ffmpeg) restore(ffmpegKey, oldFfmpeg);
    if (previous.ffprobePath != ffprobe) restore(probeKey, oldProbe);
    settings.sync();
    return false;
}

QString toolSaveError() {
    return localize(QStringLiteral("无法保存运行环境设置，请检查配置目录权限。"));
}

StatusRenderer runtimeSettingsValidationError(const RuntimeSettings& value) {
    for (const auto& path : {value.ffmpegPath, value.ffprobePath, value.defaultOutputDir, value.intermediateDir}) {
        if (invalidPath(path)) return [] { return localize(QStringLiteral("路径不能包含换行符或空字符。")); };
    }
    for (const auto& path : {value.defaultOutputDir, value.intermediateDir}) {
        const QFileInfo file(normalizedPath(path));
        if (!path.trimmed().isEmpty() && file.exists() && !file.isDir())
            return [path] { return localizedText(QStringLiteral("所选目录是文件，请选择文件夹：%1"), {path}); };
    }
    return {};
}

RuntimeInstallResult uninstallConfiguredRuntime(const QString& saveError) {
    const auto saved = loadRuntimeSettings();
    const auto ffmpeg = isManagedRuntimePath(saved.ffmpegPath) ? QString{} : saved.ffmpegPath;
    const auto ffprobe = isManagedRuntimePath(saved.ffprobePath) ? QString{} : saved.ffprobePath;
    if (ffmpeg == saved.ffmpegPath && ffprobe == saved.ffprobePath) return uninstallManagedRuntime();

    // Clear references before retiring the release, even if the panel closes during removal.
    if (!saveToolPaths(ffmpeg, ffprobe)) return {{}, saveError, QStringLiteral("write_failed"), false};
    auto result = uninstallManagedRuntime();
    if (!result.ok()) {
        const auto current = loadRuntimeSettings();
        if (current.ffmpegPath == ffmpeg && current.ffprobePath == ffprobe &&
            !saveToolPaths(saved.ffmpegPath, saved.ffprobePath)) result.error += QLatin1Char('\n') + saveError;
    }
    return result;
}

class RuntimeSettingsPanel final : public QFrame {
public:
    RuntimeSettingsPanel(EditorWorkspace* editor, QWidget* parent) : QFrame(parent), editor_(editor) {
        setObjectName(QStringLiteral("settings_runtime_panel"));
        setProperty("role", QStringLiteral("surface"));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(20, 20, 20, 20);
        layout->setSpacing(12);
        layout->addWidget(runtimeLabel(localize(QStringLiteral("FFmpeg 与文件路径")), this, QStringLiteral("panel_heading")));
        layout->addWidget(runtimeLabel(localize(QStringLiteral("工具路径留空时自动查找；ffprobe 留空时优先使用所选 FFmpeg 同目录的工具。")), this, QStringLiteral("panel_description"), true));
        form_ = new QWidget(this);
        auto* formLayout = new QVBoxLayout(form_);
        formLayout->setContentsMargins(0, 0, 0, 0);
        formLayout->setSpacing(12);
        ffmpeg_ = pathField(formLayout, QStringLiteral("FFmpeg 路径"), QStringLiteral("settings_ffmpeg_path"), false);
        ffprobe_ = pathField(formLayout, QStringLiteral("ffprobe 路径"), QStringLiteral("settings_ffprobe_path"), false);
        output_ = pathField(formLayout, QStringLiteral("默认输出目录"), QStringLiteral("settings_default_output_dir"), true);
        output_->setPlaceholderText(localize(QStringLiteral("留空使用源文件目录")));
        intermediate_ = pathField(formLayout, QStringLiteral("中间文件目录"), QStringLiteral("settings_intermediate_dir"), true);
        intermediate_->setPlaceholderText(localize(QStringLiteral("留空使用系统临时目录")));
        formLayout->addWidget(runtimeLabel(localize(QStringLiteral("输出目录立即用于输出节点的预计路径；中间目录传给后端的 concat 与图片序列列表文件。")), form_, QStringLiteral("settings_runtime_paths_hint"), true));
        auto* probeRow = new QHBoxLayout;
        auto* probeLabel = runtimeLabel(localize(QStringLiteral("批量源探测并行数")), form_, QStringLiteral("setting_label"));
        probeThreads_ = new QSpinBox(form_);
        probeThreads_->setObjectName(QStringLiteral("settings_probe_threads"));
        probeThreads_->setAccessibleName(localize(QStringLiteral("批量源探测并行数")));
        probeThreads_->setRange(1, 8);
        probeLabel->setBuddy(probeThreads_);
        probeRow->addWidget(probeLabel, 1);
        probeRow->addWidget(probeThreads_);
        formLayout->addLayout(probeRow);
        formLayout->addWidget(runtimeLabel(localize(QStringLiteral("控制容器导入时同时探测的文件数，最多 8 个。")), form_, QStringLiteral("settings_probe_threads_hint"), true));
        layout->addWidget(form_);
        auto* actions = new QHBoxLayout;
        save_ = action(actions, QStringLiteral("保存设置"), QStringLiteral("settings_runtime_save"));
        reset_ = action(actions, QStringLiteral("恢复默认"), QStringLiteral("settings_runtime_reset"));
        actions->addStretch();
        layout->addLayout(actions);
        auto* checks = new QHBoxLayout;
        check_ = action(checks, localize(QStringLiteral("检测 FFmpeg / ffprobe")), QStringLiteral("settings_runtime_check"));
        checks->addStretch();
        layout->addLayout(checks);
        auto* capabilities = new QHBoxLayout;
        features_ = action(capabilities, localize(QStringLiteral("查询硬件加速接口")), QStringLiteral("settings_runtime_features"));
        capabilities->addStretch();
        layout->addLayout(capabilities);
        auto* installation = new QHBoxLayout;
        install_ = action(installation, localize(QStringLiteral("安装应用自带 FFmpeg…")), QStringLiteral("settings_runtime_install"));
        installation->addStretch();
        layout->addLayout(installation);
        auto* uninstallation = new QHBoxLayout;
        uninstall_ = action(uninstallation, localize(QStringLiteral("仅卸载应用自带 FFmpeg…")), QStringLiteral("settings_runtime_uninstall"));
        uninstallation->addStretch();
        layout->addLayout(uninstallation);
        cancel_ = new WrappingActionButton(localize(QStringLiteral("取消安装 / 验证")), this);
        cancel_->setObjectName(QStringLiteral("settings_runtime_cancel"));
        cancel_->setVisible(false);
        layout->addWidget(cancel_, 0, Qt::AlignLeft);
        auto* installHint = runtimeLabel({}, this, QStringLiteral("settings_runtime_install_hint"), true);
        setLocalizedText(installHint, QStringLiteral("自带版本存储于 %1。仅在点击安装并确认后联网下载，不使用系统包管理器。升级或卸载后，使用中的旧文件会在应用进程全部退出后的下次启动清理。"), {managedRuntimeDirectory()});
        layout->addWidget(installHint);
        install_->setEnabled(!defaultRuntimeInstallSource().archiveUrl.isEmpty());
        auto* download = new WrappingActionButton(localize(QStringLiteral("打开 FFmpeg 下载页面")), this);
        download->setObjectName(QStringLiteral("settings_runtime_download"));
        layout->addWidget(download, 0, Qt::AlignLeft);
        status_ = runtimeLabel({}, this, QStringLiteral("settings_runtime_status"), true);
        // Render templates ourselves; paths, versions and backend diagnostics
        // must never be reverse-matched against the UI vocabulary.
        status_->setProperty(general_settings::translationDataProperty, true);
        setLocalizedText(status_, QStringLiteral("运行环境设置状态"), {}, "accessibleName");
        setStatus(QStringLiteral("环境检测会运行所选工具的版本查询。"));
        status_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        layout->addWidget(status_);
        connect(save_, &QPushButton::clicked, this, [this] { apply(Operation::configure); });
        connect(check_, &QPushButton::clicked, this, [this] { apply(Operation::check); });
        connect(features_, &QPushButton::clicked, this, [this] { apply(Operation::features); });
        connect(reset_, &QPushButton::clicked, this, [this] { populate({}); apply(Operation::configure); });
        connect(install_, &QPushButton::clicked, this, [this] { confirmInstall(); });
        connect(uninstall_, &QPushButton::clicked, this, [this] { confirmUninstall(); });
        connect(cancel_, &QPushButton::clicked, this, [this] {
            if (installContext_) installContext_->cancel();
            if (requestContext_) requestContext_->cancel();
            cancel_->setEnabled(false);
            setStatus(QStringLiteral("正在取消；等待当前下载或工具进程结束…"));
        });
        connect(download, &QPushButton::clicked, this, [this] {
            const auto url = runtimeDownloadPage();
            if (QDesktopServices::openUrl(url))
                setStatus(QStringLiteral("已请求浏览器打开 FFmpeg Linux 下载页面。"));
            else setStatus(QStringLiteral("无法打开浏览器，请访问 %1"), {url.toString()});
        });
        for (auto* field : {ffmpeg_, ffprobe_, output_, intermediate_})
            connect(field, &QLineEdit::textChanged, this, [this] { updatePendingChanges(); });
        connect(probeThreads_, &QSpinBox::valueChanged, this, [this] { updatePendingChanges(); });
        populate(loadRuntimeSettings());
    }

    ~RuntimeSettingsPanel() override {
        if (installContext_) installContext_->cancel();
        if (requestContext_) requestContext_->cancel();
    }

protected:
    void changeEvent(QEvent* event) override {
        QFrame::changeEvent(event);
        if (event->type() != QEvent::LanguageChange) return;
        for (auto* button : findChildren<QPushButton*>()) {
            const auto source = button->property("runtimePathTitle").toString();
            if (!source.isEmpty()) setLocalizedText(button, QStringLiteral("选择%1"), {localize(source)}, "accessibleName");
        }
        refreshStatus();
    }
    void showEvent(QShowEvent* event) override {
        QFrame::showEvent(event);
        if (!running_ && !modified()) populate(loadRuntimeSettings());
    }

private:
    enum class Operation { configure, check, features };

    void refreshStatus() {
        if (status_ && statusRenderer_) status_->setText(statusRenderer_());
    }

    void setStatus(StatusRenderer renderer) {
        statusRenderer_ = std::move(renderer);
        refreshStatus();
    }

    void setStatus(const QString& source, const QStringList& arguments = {}) {
        setStatus([source, arguments] { return localizedText(source, arguments); });
    }

    void setOpaqueStatus(const QString& text) {
        setStatus([text] { return text; });
    }

    QLineEdit* pathField(QVBoxLayout* layout, const QString& title, const QString& name, bool directory) {
        auto* label = runtimeLabel(title, form_, QStringLiteral("setting_label"));
        layout->addWidget(label);
        auto* row = new QHBoxLayout;
        auto* field = new QLineEdit(form_);
        field->setObjectName(name);
        setLocalizedText(field, title, {}, "accessibleName");
        field->setMinimumWidth(0);
        field->setPlaceholderText(localize(QStringLiteral("留空自动查找")));
        label->setBuddy(field);
        row->addWidget(field, 1);
        auto* browse = new WrappingActionButton(localize(QStringLiteral("选择…")), form_);
        browse->setObjectName(name + QStringLiteral("_browse"));
        browse->setProperty("runtimePathTitle", title);
        setLocalizedText(browse, QStringLiteral("选择%1"), {localize(title)}, "accessibleName");
        row->addWidget(browse);
        layout->addLayout(row);
        connect(browse, &QPushButton::clicked, this, [this, field, title, directory] {
            const auto selected = directory ? QFileDialog::getExistingDirectory(this, localize(title), field->text())
                                            : QFileDialog::getOpenFileName(this, localize(title), field->text());
            if (selected.isEmpty()) return;
            if (field == ffmpeg_) validateSelection(selected);
            else field->setText(QDir::toNativeSeparators(selected));
        });
        return field;
    }

    QPushButton* action(QHBoxLayout* layout, const QString& title, const QString& name) {
        auto* button = new WrappingActionButton(title, this);
        button->setObjectName(name);
        button->setAccessibleName(title);
        layout->addWidget(button);
        return button;
    }

    RuntimeSettings draft() const {
        return {normalizedToolPath(ffmpeg_->text()), normalizedToolPath(ffprobe_->text()), normalizedPath(output_->text()),
                normalizedPath(intermediate_->text()), probeThreads_->value()};
    }

    bool modified() const {
        return draft() != loaded_;
    }

    void updatePendingChanges() { setProperty("settingsPendingChanges", running_ || modified()); }

    void populate(const RuntimeSettings& settings) {
        loaded_ = settings;
        ffmpeg_->setText(QDir::toNativeSeparators(settings.ffmpegPath));
        ffprobe_->setText(QDir::toNativeSeparators(settings.ffprobePath));
        output_->setText(QDir::toNativeSeparators(settings.defaultOutputDir));
        intermediate_->setText(QDir::toNativeSeparators(settings.intermediateDir));
        probeThreads_->setValue(std::clamp(settings.probeThreads, 1, 8));
        updatePendingChanges();
    }

    void setBusy(bool busy, bool cancellable = false) {
        running_ = busy;
        form_->setEnabled(!busy);
        for (auto* button : {save_, reset_, check_, features_, uninstall_}) button->setEnabled(!busy);
        install_->setEnabled(!busy && !defaultRuntimeInstallSource().archiveUrl.isEmpty());
        cancel_->setVisible(busy && cancellable);
        cancel_->setEnabled(true);
        updatePendingChanges();
    }

    void validateSelection(const QString& path) {
        if (running_) return;
        installContext_ = std::make_shared<RuntimeInstallContext>();
        const auto context = installContext_;
        setBusy(true, true);
        const auto probe = normalizedToolPath(ffprobe_->text());
        setStatus(QStringLiteral("正在验证所选 FFmpeg 和 ffprobe…"));
        auto* watcher = new QFutureWatcher<RuntimeToolPair>(this);
        connect(watcher, &QFutureWatcher<RuntimeToolPair>::finished, this, [this, watcher, probe] {
            const auto tools = watcher->result();
            watcher->deleteLater();
            installContext_.reset();
            setBusy(false);
            if (!tools.valid()) {
                if (!probe.isEmpty() && tools.errorCode == QStringLiteral("invalid_pair"))
                    setStatus(QStringLiteral("所选 FFmpeg 和 ffprobe 都必须是可执行文件。"));
                else setOpaqueStatus(tools.error);
                return;
            }
            selectTools(tools, [version = tools.version] {
                return localizedText(QStringLiteral("已验证 FFmpeg / ffprobe %1。"), {version});
            });
        });
        watcher->setFuture(QtConcurrent::run([path, probe, context] {
            const auto explicitProbe = probe.isEmpty() ? QString{} : configuredTool(probe, QStringLiteral("ffprobe"));
            return validateRuntimeToolPair(path, explicitProbe, context);
        }));
    }

    void confirmInstall() {
        if (running_) return;
        const auto source = defaultRuntimeInstallSource();
        if (source.archiveUrl.isEmpty()) {
            setStatus(QStringLiteral("当前架构没有预设静态包，请打开下载页面后手动选择工具。"));
            return;
        }
        auto* dialog = new QMessageBox(QMessageBox::Question, localize(QStringLiteral("安装应用自带 FFmpeg")),
            {}, QMessageBox::Yes | QMessageBox::Cancel, this);
        setLocalizedText(dialog, QStringLiteral("下载并运行来自 %1 的 Linux 静态工具包（FFmpeg Static Builds by John Van Sickle）。\n安装到：%2\n将验证 FFmpeg / ffprobe 成对可运行后切换版本，保留现有请求使用的旧文件。是否开始下载？"),
            {source.archiveUrl.toString(), managedRuntimeDirectory()});
        dialog->setObjectName(QStringLiteral("settings_runtime_install_confirm"));
        dialog->setDefaultButton(QMessageBox::Cancel);
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        connect(dialog, &QMessageBox::finished, this, [this, source](int answer) {
            if (answer == QMessageBox::Yes && !running_) startInstall(source);
        });
        dialog->open();
    }

    void startInstall(const RuntimeInstallSource& source) {
        installContext_ = std::make_shared<RuntimeInstallContext>();
        const auto context = installContext_;
        const QPointer<RuntimeSettingsPanel> guard(this);
        setBusy(true, true);
        setStatus(QStringLiteral("正在准备应用自带 FFmpeg 安装…"));
        auto* watcher = new QFutureWatcher<RuntimeInstallResult>(this);
        connect(watcher, &QFutureWatcher<RuntimeInstallResult>::finished, this, [this, watcher] {
            const auto result = watcher->result();
            watcher->deleteLater();
            installContext_.reset();
            setBusy(false);
            if (!result.ok()) { setOpaqueStatus(result.error); return; }
            selectTools(result.tools, [version = result.tools.version, retained = result.retainedForRunningRequests] {
                auto message = localizedText(QStringLiteral("应用自带 FFmpeg / ffprobe %1 安装完成。"), {version});
                if (retained) message += localize(QStringLiteral(" 使用中的旧文件会在全部应用进程退出后的下次启动清理。"));
                return message;
            });
        });
        watcher->setFuture(QtConcurrent::run([source, context, guard] {
            return installManagedRuntime(source, context, [guard, context](const QString& phase, qint64 received, qint64 total) {
                // The installer exposes fixed UI phases, never tool output.
                // Capture their canonical source before the selected pack changes.
                auto phaseSource = phase;
                const auto phaseKey = languagePackKey(phase);
                for (const auto& candidate : {QStringLiteral("正在下载 FFmpeg 静态工具包…"),
                         QStringLiteral("正在安全读取压缩包中的工具…"),
                         QStringLiteral("正在验证 FFmpeg / ffprobe 版本配对…"),
                         QStringLiteral("应用自带 FFmpeg 安装完成。")}) {
                    if (languagePackKey(candidate) == phaseKey) { phaseSource = candidate; break; }
                }
                QMetaObject::invokeMethod(QCoreApplication::instance(), [guard, context, phaseSource, received, total] {
                    if (!guard || guard->installContext_ != context || context->cancelled()) return;
                    guard->setStatus([phaseSource, received, total] {
                        const auto phaseText = localize(phaseSource);
                        if (total <= 1) return phaseText;
                        return localizedText(QStringLiteral("%1 %2 / %3 MiB"), {phaseText,
                            QString::number(static_cast<double>(received) / (1024 * 1024), 'f', 1),
                            QString::number(static_cast<double>(total) / (1024 * 1024), 'f', 1)});
                    });
                }, Qt::QueuedConnection);
            });
        }));
    }

    void confirmUninstall() {
        if (running_) return;
        auto* dialog = new QMessageBox(QMessageBox::Question, localize(QStringLiteral("仅卸载应用自带 FFmpeg")),
            localize(QStringLiteral("撤销本应用托管的 FFmpeg / ffprobe，并清理不再使用的自带文件。\n系统安装和手动选择的工具不会被卸载。正在使用的旧文件会在应用进程退出后的下次启动清理。")),
            QMessageBox::Yes | QMessageBox::Cancel, this);
        dialog->setObjectName(QStringLiteral("settings_runtime_uninstall_confirm"));
        dialog->setDefaultButton(QMessageBox::Cancel);
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        connect(dialog, &QMessageBox::finished, this, [this](int answer) {
            if (answer != QMessageBox::Yes || running_) return;
            setBusy(true);
            setStatus(QStringLiteral("正在卸载应用自带版本…"));
            const bool resetFfmpeg = isManagedRuntimePath(normalizedToolPath(ffmpeg_->text()));
            const bool resetFfprobe = isManagedRuntimePath(normalizedToolPath(ffprobe_->text()));
            auto* watcher = new QFutureWatcher<RuntimeInstallResult>(this);
            connect(watcher, &QFutureWatcher<RuntimeInstallResult>::finished, this, [this, watcher, resetFfmpeg, resetFfprobe] {
                const auto result = watcher->result();
                watcher->deleteLater();
                setBusy(false);
                if (!result.ok()) { setOpaqueStatus(result.error); return; }
                if (resetFfmpeg) ffmpeg_->clear();
                if (resetFfprobe) ffprobe_->clear();
                applySavedTools([retained = result.retainedForRunningRequests] {
                    auto message = localize(QStringLiteral("已卸载应用自带版本；系统和手选工具未改动。"));
                    if (retained) message += localize(QStringLiteral(" 使用中的旧文件会在全部应用进程退出后的下次启动清理。"));
                    return message;
                });
            });
            watcher->setFuture(QtConcurrent::run(uninstallConfiguredRuntime, toolSaveError()));
        });
        dialog->open();
    }

    void selectTools(const RuntimeToolPair& tools, StatusRenderer message) {
        if (!saveToolPaths(tools.ffmpeg, tools.ffprobe)) {
            setStatus([message] { return message() + QLatin1Char('\n') + toolSaveError(); });
            return;
        }
        ffmpeg_->setText(QDir::toNativeSeparators(tools.ffmpeg));
        ffprobe_->setText(QDir::toNativeSeparators(tools.ffprobe));
        applySavedTools(std::move(message));
    }

    void applySavedTools(StatusRenderer message) {
        const auto saved = loadRuntimeSettings();
        loaded_.ffmpegPath = saved.ffmpegPath;
        loaded_.ffprobePath = saved.ffprobePath;
        updatePendingChanges();
        if (!editor_) { setStatus(std::move(message)); return; }
        runBackend(Operation::configure, saved, std::move(message));
    }

    void apply(Operation operation) {
        if (running_) return;
        auto settings = draft();
        if (operation == Operation::configure) {
            if (auto validation = runtimeSettingsValidationError(settings)) {
                setStatus(std::move(validation));
                return;
            }
            QString error;
            if (!saveRuntimeSettings(settings, &error)) {
                if (error == toolSaveError())
                    setStatus([] { return toolSaveError(); });
                else setOpaqueStatus(error);
                return;
            }
            populate(settings);
            if (!editor_) {
                setStatus(QStringLiteral("设置已保存；当前没有编辑器可应用后端路径。"));
                return;
            }
            editor_->properties()->setDefaultOutputDirectory(settings.defaultOutputDir);
        } else {
            if (!editor_) {
                setStatus(QStringLiteral("当前没有可用的后端。"));
                return;
            }
            // Diagnostics lease the draft tools only. Never create an unsaved scratch directory.
            settings.intermediateDir.clear();
        }
        runBackend(operation, settings);
    }

    void runBackend(Operation operation, const RuntimeSettings& settings, StatusRenderer toolMessage = {}) {
        const auto backend = editor_->runtimeBackend();
        requestContext_ = std::make_shared<RuntimeRequestContext>();
        const auto context = requestContext_;
        setBusy(true, true);
        setStatus(operation == Operation::check ? QStringLiteral("正在运行真实工具并读取版本…")
            : operation == Operation::features ? QStringLiteral("正在查询所选 FFmpeg 的编译能力…")
            : toolMessage ? QStringLiteral("工具路径已保存，正在应用…")
                          : QStringLiteral("设置已保存，正在应用后端路径…"));
        auto* watcher = new QFutureWatcher<Json>(this);
        connect(watcher, &QFutureWatcher<Json>::finished, this, [this, watcher, operation, toolMessage] {
            const auto result = watcher->result();
            watcher->deleteLater();
            setBusy(false);
            requestContext_.reset();
            setStatus([operation, result, toolMessage] {
                if (operation == Operation::check) return environmentDescription(result);
                if (operation == Operation::features) return featuresDescription(result);
                if (toolMessage) return toolMessage() + QLatin1Char('\n') + (successful(result)
                    ? localize(QStringLiteral("工具路径已保存并应用。"))
                    : localizedText(QStringLiteral("工具路径已保存；后端路径暂未应用：%1"), {jsonString(result, "error")}));
                return successful(result) ? localize(QStringLiteral("设置已保存并应用；输出节点的预计路径已更新。"))
                    : localizedText(QStringLiteral("设置已保存；后端路径暂未应用：%1"), {jsonString(result, "error")});
            });
        });
        watcher->setFuture(QtConcurrent::run([backend, settings, operation, context] {
            if (operation == Operation::check) return checkRuntimeEnvironment(backend, settings, context);
            if (operation == Operation::features) return queryRuntimeFeatures(backend, settings, context);
            return configureRuntimeBackend(backend, settings, context);
        }));
    }

    QPointer<EditorWorkspace> editor_;
    RuntimeSettings loaded_;
    QWidget* form_ = nullptr;
    QLineEdit* ffmpeg_ = nullptr;
    QLineEdit* ffprobe_ = nullptr;
    QLineEdit* output_ = nullptr;
    QLineEdit* intermediate_ = nullptr;
    QSpinBox* probeThreads_ = nullptr;
    QPushButton* save_ = nullptr;
    QPushButton* reset_ = nullptr;
    QPushButton* check_ = nullptr;
    QPushButton* features_ = nullptr;
    QLabel* status_ = nullptr;
    StatusRenderer statusRenderer_;
    QPushButton* install_ = nullptr;
    QPushButton* uninstall_ = nullptr;
    QPushButton* cancel_ = nullptr;
    std::shared_ptr<RuntimeInstallContext> installContext_;
    std::shared_ptr<RuntimeRequestContext> requestContext_;
    bool running_ = false;
};
} // namespace

RuntimeSettings loadRuntimeSettings(QSettings& settings) {
    bool valid = false;
    const auto threads = settings.value(QLatin1String(runtime_keys::probeThreads), 1).toInt(&valid);
    return {normalizedToolPath(settings.value(QLatin1String(runtime_keys::ffmpegPath)).toString()),
            normalizedToolPath(settings.value(QLatin1String(runtime_keys::ffprobePath)).toString()),
            normalizedPath(settings.value(QLatin1String(runtime_keys::defaultOutputDir)).toString()),
            normalizedPath(settings.value(QLatin1String(runtime_keys::intermediateDir)).toString()),
            valid ? std::clamp(threads, 1, 8) : 1};
}

RuntimeSettings loadRuntimeSettings() {
    QSettings settings;
    return loadRuntimeSettings(settings);
}

bool saveRuntimeSettings(const RuntimeSettings& value, QSettings& settings, QString* error) {
    if (error) error->clear();
    if (const auto validation = runtimeSettingsValidationError(value)) {
        if (error) *error = validation();
        return false;
    }
    settings.setValue(QLatin1String(runtime_keys::ffmpegPath), normalizedToolPath(value.ffmpegPath));
    settings.setValue(QLatin1String(runtime_keys::ffprobePath), normalizedToolPath(value.ffprobePath));
    settings.setValue(QLatin1String(runtime_keys::defaultOutputDir), normalizedPath(value.defaultOutputDir));
    settings.setValue(QLatin1String(runtime_keys::intermediateDir), normalizedPath(value.intermediateDir));
    settings.setValue(QLatin1String(runtime_keys::probeThreads), std::clamp(value.probeThreads, 1, 8));
    settings.sync();
    if (settings.status() == QSettings::NoError) return true;
    if (error) *error = QStringLiteral("无法保存运行环境设置，请检查配置目录权限。");
    return false;
}

bool saveRuntimeSettings(const RuntimeSettings& value, QString* error) {
    QSettings settings;
    return saveRuntimeSettings(value, settings, error);
}

ResolvedRuntimePaths resolvedRuntimePaths(const RuntimeSettings& settings) {
    auto ffmpeg = configuredTool(settings.ffmpegPath, QStringLiteral("ffmpeg"));
    QString ffprobe;
    if (settings.ffprobePath.trimmed().isEmpty() && ffmpeg.contains(QLatin1Char('/'))) {
        const auto sibling = QFileInfo(ffmpeg).dir().filePath(toolName(QStringLiteral("ffprobe")));
        if (executableFile(sibling)) ffprobe = sibling;
    }
    if (ffprobe.isEmpty()) ffprobe = configuredTool(settings.ffprobePath, QStringLiteral("ffprobe"));
    const auto intermediate = normalizedPath(settings.intermediateDir);
    return {std::move(ffmpeg), std::move(ffprobe),
            intermediate.isEmpty() ? QDir::tempPath() : QFileInfo(intermediate).absoluteFilePath()};
}

model::Json runtimePathParameters(const RuntimeSettings& settings) {
    const auto paths = resolvedRuntimePaths(settings);
    return {{"ffmpeg", paths.ffmpeg.toStdString()}, {"ffprobe", paths.ffprobe.toStdString()},
            {"temp_dir", paths.tempDirectory.toStdString()}};
}

QString runtimeOutputDirectory(const QString& inputPath, const RuntimeSettings& settings) {
    const auto configured = normalizedPath(settings.defaultOutputDir);
    if (!configured.isEmpty()) return configured;
    return inputPath.isEmpty() ? QString() : QFileInfo(inputPath).absolutePath();
}

QString runtimeOutputPath(const QString& inputPath, const model::Json& outputParams, const RuntimeSettings& settings) {
    return widgets::outputPathPreview(outputParams, inputPath, normalizedPath(settings.defaultOutputDir));
}

model::Json configureRuntimeBackend(const NativeBackend& backend, const RuntimeSettings& settings,
                                    std::shared_ptr<RuntimeRequestContext> context) {
    if (!context) context = std::make_shared<RuntimeRequestContext>();
    return configuredLease(backend, settings, *context).result;
}

model::Json checkRuntimeEnvironment(const NativeBackend& backend, const RuntimeSettings& settings,
                                   std::shared_ptr<RuntimeRequestContext> context) {
    return requestRuntimeAction(backend, settings, "check_env", Json::object(), 30s, std::move(context));
}

model::Json queryRuntimeFeatures(const NativeBackend& backend, const RuntimeSettings& settings,
                                std::shared_ptr<RuntimeRequestContext> context) {
    return requestRuntimeAction(backend, settings, "query_ffmpeg_features", Json::object(), 75s, std::move(context));
}

model::Json requestRuntimeAction(const NativeBackend& backend, const RuntimeSettings& settings,
                                 const std::string& action, Json parameters, backend::BackendTimeout timeout,
                                 std::shared_ptr<RuntimeRequestContext> context, const std::string& requestId) {
    if (!context) context = std::make_shared<RuntimeRequestContext>(Clock::now() + timeout + 5s);
    const auto terminal = [](Json value, bool complete) { value["runtime_terminal"] = complete; return value; };
    if (action.empty() || action == "set_paths" || action == "cancel" || action == "shutdown" ||
        action == "pause" || action == "resume")
        return terminal(failure(localize(QStringLiteral("该控制动作不能作为运行任务提交")), "invalid_action"), true);
    auto configured = configuredLease(backend, settings, *context);
    if (!configured.lease) return terminal(std::move(configured.result), true);
    if (stopped(*context)) return terminal(stoppedResponse(*context), true);
    const auto session = backend->sessionGeneration();
    const auto id = requestId.empty() ? QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString() : requestId;
    // The native response must outlive the task deadline so a cancelled worker
    // can consume its terminal reply rather than dropping the configuration lease.
    const auto transportTimeout = std::max(1ms, std::chrono::ceil<std::chrono::milliseconds>(context->deadline() - Clock::now()) + 5s);
    auto future = submit(backend, action.c_str(), std::move(parameters), transportTimeout, id);
    std::optional<Clock::time_point> cleanupDeadline;
    while (future.wait_for(waitSlice) != std::future_status::ready) {
        if (!stopped(*context)) continue;
        if (!cleanupDeadline) {
            cleanupDeadline = Clock::now() + actionCancelGrace;
            if (backend->isInitialized() && backend->sessionGeneration() == session) {
                auto cancellation = submit(backend, "cancel", {{"task_ids", Json::array({id})}}, cancelGrace);
            }
        }
        if (Clock::now() < *cleanupDeadline) continue;
        // A cancel ACK never proves the original work is terminal. Keep its future
        // as a barrier, but release this pool worker and its backend capture so
        // closing the application cannot wait for a day-long transport deadline.
        configured.lease->defer(std::move(future), session);
        return terminal(failure(context->cancelled() ? localize(QStringLiteral("任务已请求取消，原生终态尚未确认"))
                                                    : localize(QStringLiteral("任务已超时，原生终态尚未确认")),
                                context->cancelled() ? "cancelled" : "timeout"), false);
    }
    try {
        auto raw = future.get();
        // initialized=false can be published before native shutdown has joined.
        // Only a later successful init proves that the previous session is gone.
        const bool quiescent = backend->sessionGeneration() != session;
        if (!raw.ok()) {
            if (!quiescent) configured.lease->markUncertain(session);
            const auto* error = raw.failure();
            auto result = failure(error ? QString::fromStdString(error->message) : localize(QStringLiteral("后端没有返回终态")),
                                  error ? backend::backendErrorCodeName(error->code) : "backend_error");
            return terminal(std::move(result), quiescent);
        }
        auto result = Json::parse(raw.value()->json, nullptr, false);
        if (!result.is_object() || !result.contains("success") || !result["success"].is_boolean()) {
            if (!quiescent) configured.lease->markUncertain(session);
            return terminal(failure(localize(QStringLiteral("后端没有返回有效终态")), "invalid_response"), quiescent);
        }
        if (stopped(*context)) {
            auto cancelled = failure(context->cancelled() ? localize(QStringLiteral("任务已取消")) : localize(QStringLiteral("任务已超时")),
                                     context->cancelled() ? "cancelled" : "timeout");
            cancelled["native_result"] = std::move(result);
            return terminal(std::move(cancelled), true);
        }
        return terminal(std::move(result), true);
    } catch (const std::exception& error) {
        configured.lease->markUncertain(session);
        return terminal(failure(QString::fromUtf8(error.what()), "backend_error"), false);
    }
}

model::Json probeRuntimePath(const NativeBackend& backend, const QString& path, const RuntimeSettings& settings,
                             std::shared_ptr<RuntimeRequestContext> context) {
    return probeRuntimePaths(backend, {path}, settings, std::move(context)).front();
}

std::vector<model::Json> probeRuntimePaths(const NativeBackend& backend, const QStringList& paths,
                                          const RuntimeSettings& settings,
                                          std::shared_ptr<RuntimeRequestContext> context) {
    if (paths.isEmpty()) return {};
    if (!context) context = std::make_shared<RuntimeRequestContext>();
    auto configured = configuredLease(backend, settings, *context);
    if (!configured.lease) return std::vector<Json>(static_cast<std::size_t>(paths.size()), configured.result);
    const auto session = backend->sessionGeneration();
    std::vector<Json> results(static_cast<std::size_t>(paths.size()));
    const auto concurrency = static_cast<std::size_t>(std::clamp(settings.probeThreads, 1, 8));
    struct PendingProbe {
        qsizetype index;
        std::string id;
        backend::BackendFuture future;
    };
    std::deque<PendingProbe> pending;
    qsizetype next = 0;
    while (next < paths.size() || !pending.empty()) {
        if (stopped(*context)) break;
        while (next < paths.size() && pending.size() < concurrency && !stopped(*context)) {
            const auto index = next++;
            const auto id = QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString();
            // The context, rather than one timeout per item, bounds the batch.
            // Keep the transport future alive through cancellation cleanup.
            const auto timeout = std::max(1ms, std::chrono::ceil<std::chrono::milliseconds>(context->deadline() - Clock::now()) + cancelGrace + 1s);
            pending.push_back({index, id, submit(backend, "probe", {{"filepath", paths[index].toStdString()}}, timeout, id)});
        }
        if (pending.empty() || !waitForResponse(pending.front().future, *context)) break;
        auto completed = consumeResponse(pending.front().future);
        if (!completed.terminal) configured.lease->markUncertain(session);
        results[static_cast<std::size_t>(pending.front().index)] = std::move(completed.value);
        pending.pop_front();
    }
    if (stopped(*context)) {
        const auto result = stoppedResponse(*context);
        for (; next < paths.size(); ++next) results[static_cast<std::size_t>(next)] = result;
        Json ids = Json::array();
        for (auto& probe : pending) {
            results[static_cast<std::size_t>(probe.index)] = result;
            if (probe.future.wait_for(0ms) == std::future_status::ready) {
                if (!consumeResponse(probe.future).terminal) configured.lease->markUncertain(session);
            } else ids.push_back(probe.id);
        }
        if (!ids.empty() && backend->sessionGeneration() == session && backend->isInitialized()) {
            // Never send an empty target list: native interprets that as cancel all.
            auto cancel = submit(backend, "cancel", {{"task_ids", std::move(ids)}}, cancelGrace);
        }
        const auto cleanupDeadline = Clock::now() + cancelGrace;
        for (auto& probe : pending) {
            if (!probe.future.valid()) continue;
            if (probe.future.wait_until(cleanupDeadline) == std::future_status::ready) {
                if (!consumeResponse(probe.future).terminal) configured.lease->markUncertain(session);
            } else {
                // Retain only a promise future as the configuration barrier; the
                // pool worker and its shared backend capture exit after the grace.
                configured.lease->defer(std::move(probe.future), session);
            }
        }
    }
    return results;
}

QWidget* createRuntimeSettingsPanel(EditorWorkspace* editor, QWidget* parent) {
    return new RuntimeSettingsPanel(editor, parent);
}

} // namespace ffmpegpp::app
