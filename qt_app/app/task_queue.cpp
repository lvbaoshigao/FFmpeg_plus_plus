#include <QCoreApplication>
#include "wrapping_checkbox.h"
#include "task_queue.h"
#include "task_queue_worker.h"
#include "runtime_install.h"
#include "editor_workspace.h"
#include "editor_window.h"
#include "project_media.h"
#include "general_settings.h"
#include "media_artwork.h"
#include "icons.h"
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDesktopServices>
#include <QDialog>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFont>
#include <QFrame>
#include <QFutureWatcher>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QHash>
#include <QDynamicPropertyChangeEvent>
#include <QHeaderView>
#include <QLabel>
#include <QLineEdit>
#include <QLocale>
#include <QMessageBox>
#include <QMenu>
#include <QToolButton>
#include "flow_layout.h"
#include <QMimeDatabase>
#include <QPointer>
#include <QProgressBar>
#include <QPushButton>
#include <QSaveFile>
#include <QScrollArea>
#include <QScrollBar>
#include <QSettings>
#include <QSignalBlocker>
#include <QSpinBox>
#include <QStandardPaths>
#include <QStyle>
#include <QSystemTrayIcon>
#include <QTableWidget>
#include <QItemSelectionModel>
#include <QTimer>
#include <QUrl>
#include <QVBoxLayout>
#include <QUuid>
#include <QtConcurrent/QtConcurrentRun>
#include <algorithm>
#include <initializer_list>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>

namespace ffmpegpp::app {

QString taskStatusDisplay(const QString& rawStatus, const QString& stage);
QString taskStageText(const QString& stage);
QString taskQueueSummary(int total, int shown, int pending, int scheduled, int active, int limit);

namespace {
using Json = model::Json;
bool live(TaskStatus s) { return s == TaskStatus::running || s == TaskStatus::cancelling || s == TaskStatus::uncertain; }
bool finished(TaskStatus s) { return s == TaskStatus::completed || s == TaskStatus::failed || s == TaskStatus::cancelled; }
// Display-only history and unknown formats must never launch an associated application.
bool canOpenMedia(const QueueTask& task) {
    if (task.status != TaskStatus::completed || !task.executable) return false;
    const QFileInfo output(task.plan.outputPath);
    if (!output.isAbsolute() || output.isSymLink() || !output.isFile() || !output.isReadable()) return false;
    const auto mime = QMimeDatabase().mimeTypeForFile(output, QMimeDatabase::MatchExtension).name();
    return mime.startsWith("audio/") || mime.startsWith("video/") || mime.startsWith("image/");
}
QStringList uniqueTaskIds(const QStringList& ids) {
    QStringList unique;
    std::set<QString> seen;
    for (const auto& id : ids)
        if (!id.isEmpty() && seen.insert(id).second) unique.push_back(id);
    return unique;
}
QString qs(const std::string& s) { return QString::fromStdString(s); }
QString pathKey(const QString& path) {
    const QFileInfo info(path); const auto dir = QFileInfo(info.absolutePath()).canonicalFilePath();
    auto normalized = QDir::cleanPath(dir.isEmpty() ? info.absoluteFilePath() : QDir(dir).filePath(info.fileName()));
#ifdef Q_OS_WIN
    normalized = normalized.toCaseFolded();
#endif
    return normalized;
}
void setFinalOutput(TaskPlan& plan, const QString& target) {
    // Input and output may initially have the same spelling (output name=keep).
    // Rewrite output positions only; never redirect an input or an arbitrary arg.
    for (auto& step : plan.steps) {
        auto& output = step.params.at("output");
        if (output != plan.outputPath.toStdString()) continue;
        output = target.toStdString();
        if (step.action == QStringLiteral("_ffmpeg")) {
            auto& args = step.params.at("args");
            if (!args.is_array() || args.empty() || args.back() != plan.outputPath.toStdString())
                throw std::runtime_error(QCoreApplication::translate("FppUi", "FFmpeg 输出位置无效").toStdString());
            args.back() = target.toStdString();
        }
    }
    plan.outputPath = target;
}
void reserveOutput(TaskPlan& plan, std::set<QString>& reserved) {
    const QFileInfo original(plan.outputPath); auto candidate = original.absoluteFilePath(); int counter = 1;
    while (reserved.contains(pathKey(candidate)) || QFileInfo::exists(candidate) || QFileInfo(candidate).isSymLink()) {
        if (++counter > 100000) throw std::runtime_error(QCoreApplication::translate("FppUi", "输出路径冲突过多，请修改输出名称").toStdString());
        candidate = original.dir().filePath(original.completeBaseName()+QStringLiteral("_%1").arg(counter)+'.'+original.suffix());
    }
    setFinalOutput(plan,candidate); reserved.insert(pathKey(candidate));
}
Json runtimeJson(const RuntimeSettings& s) {
    return {{"ffmpeg",s.ffmpegPath.toStdString()},{"ffprobe",s.ffprobePath.toStdString()},
        {"output",s.defaultOutputDir.toStdString()},{"temp",s.intermediateDir.toStdString()},{"probe_threads",s.probeThreads}};
}
RuntimeSettings parseRuntime(const Json& j) {
    RuntimeSettings value {qs(j.value("ffmpeg",std::string())),qs(j.value("ffprobe",std::string())),qs(j.value("output",std::string())),
        qs(j.value("temp",std::string())),std::clamp(j.value("probe_threads",1),1,8)};
    for (const auto& path : {value.ffmpegPath,value.ffprobePath,value.defaultOutputDir,value.intermediateDir})
        if (path.contains(QChar::Null) || path.contains('\n') || path.contains('\r')) throw std::runtime_error(QCoreApplication::translate("FppUi", "运行路径无效").toStdString());
    return value;
}
Json planSteps(const TaskPlan& plan) {
    Json steps = Json::array();
    for (const auto& step : plan.steps)
        steps.push_back({{"action",step.action.toStdString()},{"params",step.params},{"node",step.nodeId.toStdString()}});
    return steps;
}
bool reservedVariant(const QString& original, const QString& candidate) {
    const QFileInfo base(original), actual(candidate);
    if (!actual.isAbsolute() || QDir::cleanPath(candidate) != candidate || base.absolutePath() != actual.absolutePath() || base.suffix() != actual.suffix()) return false;
    if (original == candidate) return true;
    const auto prefix = base.completeBaseName()+QLatin1Char('_');
    if (!actual.completeBaseName().startsWith(prefix)) return false;
    const auto suffix = actual.completeBaseName().mid(prefix.size()); bool ok = false; const auto count = suffix.toInt(&ok);
    return ok && count>=2 && count<=100000 && suffix == QString::number(count);
}
Json taskJson(const QueueTask& t) {
    const auto steps = planSteps(t.plan);
    return {{"id",t.id.toStdString()},{"input",t.plan.inputPath.toStdString()},{"output",t.plan.outputPath.toStdString()},
        {"label",t.plan.label.toStdString()},{"steps",steps},{"runtime",runtimeJson(t.plan.runtime)},
        {"graph",t.plan.sourceGraph},{"output_node",t.plan.outputNodeId.toStdString()},
        {"status",static_cast<int>(t.status)},{"error",t.error.toStdString()},{"completed_steps",t.completedSteps},
        {"output_bytes",t.outputBytes},{"created",t.createdAt.toString(Qt::ISODateWithMs).toStdString()},
        {"finished",t.finishedAt.toString(Qt::ISODateWithMs).toStdString()}};
}
QueueTask parseTask(const Json& j) {
    QueueTask t; t.id = qs(j.at("id").get<std::string>());
    if (t.id.isEmpty() || t.id.size()>128) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务身份无效").toStdString());
    t.plan.inputPath = qs(j.at("input").get<std::string>()); t.plan.outputPath = qs(j.at("output").get<std::string>());
    for (const auto& path : {t.plan.inputPath,t.plan.outputPath})
        if (path.isEmpty() || !QFileInfo(path).isAbsolute() || path.contains(QChar::Null) || path.contains('\n') || path.contains('\r'))
            throw std::runtime_error(QCoreApplication::translate("FppUi", "任务路径无效").toStdString());
    if (pathKey(t.plan.inputPath) == pathKey(t.plan.outputPath)) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务输出覆盖源文件").toStdString());
    t.plan.label = qs(j.at("label").get<std::string>()); t.plan.runtime = parseRuntime(j.at("runtime"));
    const auto& status = j.at("status");
    if (!status.is_number_integer() || status < 0 || status > static_cast<int>(TaskStatus::uncertain))
        throw std::runtime_error(QCoreApplication::translate("FppUi", "任务状态无效").toStdString());
    t.status = static_cast<TaskStatus>(status.get<int>()); t.error = qs(j.value("error",std::string()));
    const auto graph = j.find("graph");
    if (graph == j.end() || graph->is_null()) {
        // Old histories contained executable requests without their source graph.
        // Keep useful records, but never execute those untrusted requests/argv.
        t.executable = false;
        if (!finished(t.status)) {
            t.status = TaskStatus::failed;
            t.finishedAt = QDateTime::currentDateTimeUtc();
        }
        t.error = QCoreApplication::translate("FppUi", "旧任务缺少可验证的图，请从编辑器重新入队");
    } else {
        try {
            if (!graph->is_object()) throw std::runtime_error(QCoreApplication::translate("FppUi", "持久化图无效").toStdString());
            const auto outputNode = qs(j.at("output_node").get<std::string>());
            const auto source = model::PipelineGraph::fromJson(*graph);
            const auto& recorded = j.at("steps");
            const auto verifiedPlan = [&](bool legacyImages) -> std::optional<TaskPlan> {
                auto compiled = task_detail::compileGraphPlan(source, t.plan.inputPath, t.plan.runtime, legacyImages);
                if (!compiled.ok()) return std::nullopt;
                auto selected = std::find_if(compiled.plans.begin(), compiled.plans.end(), [&](const auto& plan) {
                    return plan.outputNodeId == outputNode;
                });
                if (selected == compiled.plans.end() || !reservedVariant(selected->outputPath, t.plan.outputPath)) return std::nullopt;
                setFinalOutput(*selected, t.plan.outputPath);
                if (planSteps(*selected) == recorded ||
                    (task_detail::rebuildLegacyVideoFilters(*selected) && planSteps(*selected) == recorded)) return std::move(*selected);
                return std::nullopt;
            };
            auto plan = verifiedPlan(false);
            if (!plan && std::ranges::any_of(source.nodes, [](const auto& node) {
                using Type = model::PipelineStepType;
                return node.type == Type::imageCompress || node.type == Type::imageAdjust || node.type == Type::imageConvert ||
                       node.type == Type::mediaColor || node.type == Type::mediaConvert;
            })) plan = verifiedPlan(true);
            if (!plan) throw std::runtime_error(QCoreApplication::translate("FppUi", "持久化动作或参数与图不匹配").toStdString());
            auto& verified = *plan;
            // A history file is not authority to select an arbitrary executable.
            // Use the current saved tool selection after process restart; live/pending
            // tasks in this process retain their original pinned absolute paths.
            const auto trusted = resolvedRuntimePaths(loadRuntimeSettings());
            verified.runtime.ffmpegPath = trusted.ffmpeg; verified.runtime.ffprobePath = trusted.ffprobe;
            for (const auto& tool : {trusted.ffmpeg,trusted.ffprobe}) (void)retainManagedRuntimePath(tool);
            t.plan = std::move(verified);
        } catch (const std::exception& e) {
            // An obsolete or mismatched plan is display-only. Never trust its
            // recorded actions, and keep independently verified siblings usable.
            t.executable = false;
            t.status = TaskStatus::failed;
            t.finishedAt = QDateTime::currentDateTimeUtc();
            t.error = QCoreApplication::translate("FppUi", "任务方案无法验证，请重新入队：%1").arg(QString::fromUtf8(e.what()));
        }
    }
    t.completedSteps = std::clamp(j.value("completed_steps",0),0,static_cast<int>(t.plan.steps.size()));
    t.outputBytes = std::max<qint64>(0,j.value("output_bytes",qint64(0)));
    t.createdAt = QDateTime::fromString(qs(j.value("created",std::string())),Qt::ISODateWithMs);
    t.finishedAt = QDateTime::fromString(qs(j.value("finished",std::string())),Qt::ISODateWithMs);
    if (t.status == TaskStatus::failed && !t.finishedAt.isValid())
        t.finishedAt = QDateTime::currentDateTimeUtc();
    if (live(t.status)) { t.status = TaskStatus::failed; t.error = QCoreApplication::translate("FppUi", "上次运行被中断，请检查输出后重试"); t.finishedAt = QDateTime::currentDateTimeUtc(); }
    return t;
}
// Persist the staged additions before publishing them to observers. An I/O
// failure must leave the visible queue and the previous file unchanged.
QString writeHistory(const QString& path, const QVector<QueueTask>& tasks, const QVector<QueueTask>& added = {}) {
    try {
        if (!QDir().mkpath(QFileInfo(path).absolutePath())) throw std::runtime_error(QCoreApplication::translate("FppUi", "无法创建任务历史目录").toStdString());
        Json entries = Json::array();
        for (const auto& task : tasks) entries.push_back(taskJson(task));
        for (const auto& task : added) entries.push_back(taskJson(task));
        const auto text = Json{{"version", 1}, {"tasks", std::move(entries)}}.dump();
        if (text.size() > 32 * 1024 * 1024) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务历史超过 32 MiB，请先清理已结束任务").toStdString());
        const auto length = static_cast<qint64>(text.size());
        QSaveFile file(path);
        if (!file.open(QIODevice::WriteOnly) || file.write(text.data(), length) != length || !file.commit())
            throw std::runtime_error(file.errorString().toStdString());
        return {};
    } catch (const std::exception& e) {
        return QCoreApplication::translate("FppUi", "任务历史保存失败：%1").arg(QString::fromUtf8(e.what()));
    }
}
QLabel* label(const QString& text, QWidget* parent, const QString& object = {}) {
    auto* w = new QLabel(text, parent);
    w->setObjectName(object);
    w->setTextFormat(Qt::PlainText);
    w->setMinimumWidth(0);
    w->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    w->setWordWrap(true);
    return w;
}
// Keep related commands together. Wrap the trailing group based on the actual
// translated button widths and current font metrics.
QWidget* queueBar(QWidget* parent, std::initializer_list<QWidget*> left, std::initializer_list<QWidget*> right) {
    auto* bar = new QWidget(parent);
    auto* layout = new QFormLayout(bar);
    layout->setContentsMargins(0, 0, 0, 0);
    layout->setSpacing(12);
    layout->setLabelAlignment(Qt::AlignLeft | Qt::AlignVCenter);
    layout->setRowWrapPolicy(QFormLayout::WrapLongRows);
    layout->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    auto* leading = new QHBoxLayout;
    leading->setSpacing(8);
    for (auto* widget : left) leading->addWidget(widget);
    auto* trailing = new QHBoxLayout;
    trailing->setSpacing(8);
    trailing->addStretch();
    for (auto* widget : right) trailing->addWidget(widget);
    layout->setLayout(0, QFormLayout::LabelRole, leading);
    layout->setLayout(0, QFormLayout::FieldRole, trailing);
    return bar;
}
void queueMessage(QLabel* label, const QString& message) {
    label->setText(message);
    label->setVisible(!message.isEmpty());
}

// Queue notifications can remove or reorder rows. Only retain the task ID,
// never a row, an item or a pointer into the queue's replaceable snapshot.
class QueueDetails final : public QDialog {
public:
    QueueDetails(TaskQueue* queue, QWidget* parent) : QDialog(parent), queue_(queue) {
        setObjectName(QStringLiteral("task_queue_detail_dialog"));
        setWindowTitle(QStringLiteral("任务详情"));
        resize(590, 510);
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(18, 16, 18, 14);
        layout->setSpacing(10);
        scroll_ = new QScrollArea(this);
        scroll_->setWidgetResizable(true);
        scroll_->setFrameShape(QFrame::NoFrame);
        layout->addWidget(scroll_, 1);
        auto* body = new QWidget(scroll_);
        auto* content = new QVBoxLayout(body);
        content->setContentsMargins(2, 2, 6, 2);
        content->setSpacing(10);
        scroll_->setWidget(body);
        const auto field = [](QWidget* parent, const char* name) {
            auto* value = label({}, parent, QString::fromLatin1(name));
            value->setProperty(general_settings::translationDataProperty, true);
            value->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
            return value;
        };
        title_ = field(body, "task_detail_title");
        auto font = title_->font();
        font.setPointSizeF(14);
        font.setWeight(QFont::DemiBold);
        title_->setFont(font);
        content->addWidget(title_);
        auto* statusRow = new QHBoxLayout;
        status_ = field(body, "task_detail_status");
        count_ = new QLabel(body);
        count_->setProperty("role", "muted");
        statusRow->addWidget(status_, 1);
        statusRow->addWidget(count_);
        content->addLayout(statusRow);
        progress_ = new QProgressBar(body);
        progress_->setObjectName(QStringLiteral("task_detail_progress"));
        progress_->setAccessibleName(QStringLiteral("处理步骤"));
        progress_->setTextVisible(false);
        progress_->setFixedHeight(6);
        content->addWidget(progress_);
        error_ = field(body, "task_detail_error");
        error_->setProperty("role", "error");
        content->addWidget(error_);
        files_ = new QFrame(body);
        files_->setProperty("role", "surface");
        auto* form = new QFormLayout(files_);
        form->setContentsMargins(16, 14, 16, 14);
        form->setHorizontalSpacing(20);
        form->setVerticalSpacing(8);
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        const auto addField = [&](const QString& caption, const char* name) {
            auto* key = new QLabel(caption, files_);
            key->setProperty("role", "muted");
            auto* value = field(files_, name);
            key->setBuddy(value);
            form->addRow(key, value);
            return value;
        };
        input_ = addField(QStringLiteral("源文件"), "task_detail_input");
        output_ = addField(QStringLiteral("输出文件"), "task_detail_output");
        size_ = addField(QStringLiteral("输出大小"), "task_detail_size");
        created_ = addField(QStringLiteral("入队时间"), "task_detail_created");
        finished_ = addField(QStringLiteral("结束时间"), "task_detail_finished");
        content->addWidget(files_);
        steps_ = new QTableWidget(0, 2, body);
        steps_->setObjectName(QStringLiteral("task_detail_steps"));
        steps_->setAccessibleName(QStringLiteral("处理步骤"));
        steps_->setHorizontalHeaderLabels({QStringLiteral("处理步骤"), QStringLiteral("状态")});
        steps_->horizontalHeader()->setDefaultAlignment(Qt::AlignLeft | Qt::AlignVCenter);
        steps_->horizontalHeader()->setSectionResizeMode(0, QHeaderView::Stretch);
        steps_->horizontalHeader()->setSectionResizeMode(1, QHeaderView::ResizeToContents);
        steps_->verticalHeader()->hide();
        steps_->verticalHeader()->setDefaultSectionSize(steps_->fontMetrics().height() + 16);
        steps_->setMinimumHeight(steps_->horizontalHeader()->sizeHint().height() + 2 * steps_->verticalHeader()->defaultSectionSize() + 12);
        steps_->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Ignored);
        steps_->setEditTriggers(QAbstractItemView::NoEditTriggers);
        steps_->setSelectionBehavior(QAbstractItemView::SelectRows);
        steps_->setWordWrap(false);
        steps_->setShowGrid(false);
        steps_->setAlternatingRowColors(true);
        content->addWidget(steps_, 1);
        auto* close = new QPushButton(QStringLiteral("关闭"), this);
        layout->addWidget(close, 0, Qt::AlignRight);
        connect(close, &QPushButton::clicked, this, &QDialog::accept);
        connect(queue, &TaskQueue::tasksChanged, this, [this] { if (isVisible()) refresh(); });
        connect(queue, &QObject::destroyed, this, &QDialog::reject);
        connect(this, &QDialog::finished, this, [this] { id_.clear(); });
    }

    void inspect(const QString& id) {
        if (id.isEmpty()) return;
        id_ = id;
        language_.clear();
        translateWidgetTree(this);
        refresh();
        scroll_->verticalScrollBar()->setValue(0);
        show();
        raise();
        activateWindow();
    }

    void refresh() {
        if (!queue_ || id_.isEmpty()) return;
        const auto& tasks = queue_->tasks();
        const auto task = std::find_if(tasks.cbegin(), tasks.cend(), [this](const QueueTask& t) { return t.id == id_; });
        const bool found = task != tasks.cend();
        title_->setText(found ? task->plan.label : localize(QStringLiteral("任务已移除")));
        files_->setVisible(found);
        status_->setVisible(found);
        const bool hasSteps = found && !task->plan.steps.empty();
        count_->setVisible(hasSteps);
        progress_->setVisible(hasSteps);
        steps_->setVisible(hasSteps);
        queueMessage(error_, found && task->error != QStringLiteral("任务已取消") ? task->error : QString());
        if (!found) return;
        const auto& plan = task->plan;
        const auto when = [](const QDateTime& time) {
            return time.isValid() ? time.toLocalTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss")) : QStringLiteral("—");
        };
        const auto status = taskStatusDisplay(taskStatusText(task->status),
            task->status == TaskStatus::pending && task->executable && !queue_->canStartTask(*task)
                ? QStringLiteral("scheduled") : task->activeStage);
        // Notifications also cover unrelated tasks. Keep selections and scroll
        // positions intact and avoid walking long plans on every such update.
        const auto selectedLanguage = qApp ? qApp->property(general_settings::languageProperty).toString() : applicationLanguage();
        if (language_ == selectedLanguage && status_->text() == status && progress_->value() == task->completedSteps)
            return;
        status_->setText(status);
        input_->setText(QDir::toNativeSeparators(plan.inputPath));
        output_->setText(QDir::toNativeSeparators(plan.outputPath));
        size_->setText(task->status == TaskStatus::completed && task->outputBytes > 0
            ? QLocale().formattedDataSize(task->outputBytes, 1) : QStringLiteral("—"));
        created_->setText(when(task->createdAt));
        finished_->setText(when(task->finishedAt));
        const int total = static_cast<int>(plan.steps.size());
        count_->setText(QStringLiteral("%1 / %2").arg(task->completedSteps).arg(total));
        progress_->setMaximum(std::max(1, total));
        progress_->setValue(task->completedSteps);
        if (language_ != selectedLanguage) {
            language_ = selectedLanguage;
            loadSteps(plan);
        }
        const auto complete = localize(QStringLiteral("已完成"));
        const auto remaining = localize(ffmpegpp::app::finished(task->status) ? QStringLiteral("未完成") : QStringLiteral("等待开始"));
        for (int row = 0; row < total; ++row) {
            auto* item = steps_->item(row, 1);
            if (row < task->completedSteps) item->setText(complete);
            else if (row == task->completedSteps && live(task->status)
                     && task->activeStage == plan.steps.at(row).action)
                item->setText(localize(taskStatusText(task->status)));
            else item->setText(remaining);
        }
    }
private:
    void loadSteps(const TaskPlan& plan) {
        // Read only the built-in node types from the verified graph. Never show
        // raw arguments, temporary paths or the contents of node parameters.
        QHash<QString, QString> labels;
        const auto nodes = plan.sourceGraph.find("nodes");
        if (nodes != plan.sourceGraph.end() && nodes->is_array()) {
            for (const auto& node : *nodes) {
                if (const auto* descriptor = model::NodeCatalog::find(node.at("type").get<std::string>()))
                    labels.insert(qs(node.at("id").get<std::string>()), localize(qs(descriptor->label)));
            }
        }
        steps_->setHorizontalHeaderLabels({localize(QStringLiteral("处理步骤")), localize(QStringLiteral("状态"))});
        steps_->setRowCount(static_cast<int>(plan.steps.size()));
        for (int row = 0; row < steps_->rowCount(); ++row) {
            const auto& step = plan.steps.at(row);
            const auto name = step.action == QStringLiteral("_file_copy") ? taskStageText(step.action)
                : labels.value(step.nodeId, taskStageText(step.action));
            auto* item = new QTableWidgetItem(QStringLiteral("%1    %2").arg(row + 1, 2, 10, QLatin1Char('0')).arg(name));
            item->setToolTip(name);
            steps_->setItem(row, 0, item);
            steps_->setItem(row, 1, new QTableWidgetItem);
        }
        steps_->scrollToTop();
    }
    QPointer<TaskQueue> queue_;
    QString id_, language_;
    QScrollArea* scroll_;
    QLabel *title_, *status_, *count_, *error_, *input_, *output_, *size_, *created_, *finished_;
    QFrame* files_;
    QProgressBar* progress_;
    QTableWidget* steps_;
};

class QueuePage final : public QScrollArea {
public:
    explicit QueuePage(QWidget* parent) : QScrollArea(parent) {
        setWidgetResizable(true);
        setFrameShape(QFrame::NoFrame);
        if (qApp) qApp->installEventFilter(this);
    }
    void inspect(TaskQueue* queue, const QString& id) {
        if (!details_) details_ = new QueueDetails(queue, this);
        details_->inspect(id);
    }
    void setupEnqueue(QPushButton* button, TaskQueue* queue, EditorWorkspace* editor, QLabel* status) {
        enqueue_ = button;
        connect(button, &QPushButton::clicked, this, [this, queue, status] {
            if (!editor_) return;
            QString error;
            if (queue->enqueueCurrentSource(editor_, &error).isEmpty()) queueMessage(status, error);
        });
        if (auto* host = editor ? qobject_cast<EditorWindow*>(editor->window()) : nullptr) {
            connect(host, &EditorWindow::activeEditorChanged, this, &QueuePage::bindEditor);
            bindEditor(host->activeEditor());
        } else {
            bindEditor(editor);
        }
    }
    void retranslate() {
        translateWidgetTree(this);
        auto* empty = findChild<QLabel*>("task_queue_empty");
        auto* table = findChild<QTableWidget*>("task_queue_table");
        if (!empty || !table) return;
        const auto ui = [](const QString& chinese, const QString&) { return localize(chinese); };
        if (auto* search = findChild<QLineEdit*>("task_queue_search")) {
            search->setPlaceholderText(ui(QStringLiteral("搜索任务、状态或路径"), QStringLiteral("Search queue")));
            search->setToolTip(ui(QStringLiteral("搜索任务、状态、输入或输出路径"),
                                  QStringLiteral("Search tasks, status, input or output path")));
            search->setAccessibleName(ui(QStringLiteral("搜索队列任务"), QStringLiteral("Search queue tasks")));
        }
        if (auto* filter = findChild<QComboBox*>("task_queue_status_filter")) {
            filter->setAccessibleName(ui(QStringLiteral("队列状态筛选"), QStringLiteral("Queue status filter")));
            const QStringList labels {
                ui(QStringLiteral("全部状态"), QStringLiteral("All statuses")),
                ui(QStringLiteral("等待开始"), QStringLiteral("Pending")),
                ui(QStringLiteral("处理中"), QStringLiteral("Running")),
                ui(QStringLiteral("正在取消"), QStringLiteral("Cancelling")),
                ui(QStringLiteral("已完成"), QStringLiteral("Completed")),
                ui(QStringLiteral("失败"), QStringLiteral("Failed")),
                ui(QStringLiteral("已取消"), QStringLiteral("Cancelled")),
                ui(QStringLiteral("等待后端确认"), QStringLiteral("Awaiting backend confirmation"))
            };
            for (int index = 0; index < labels.size() && index < filter->count(); ++index)
                filter->setItemText(index, labels.at(index));
        }
        for (const auto& item : {qMakePair("task_queue_enqueue", qMakePair(QStringLiteral("加入当前源文件"), QStringLiteral("Add current source"))),
                                 qMakePair("task_queue_start", qMakePair(QStringLiteral("开始等待任务"), QStringLiteral("Start pending"))),
                                 qMakePair("task_queue_stop", qMakePair(QStringLiteral("全部停止"), QStringLiteral("Stop all"))),
                                 qMakePair("task_queue_clear", qMakePair(QStringLiteral("清理已结束"), QStringLiteral("Clear finished"))),
                                 qMakePair("task_queue_clear_all", qMakePair(QStringLiteral("清空队列"), QStringLiteral("Clear queue")))}) {
            if (auto* button = findChild<QPushButton*>(QLatin1String(item.first))) button->setText(ui(item.second.first, item.second.second));
            if (auto* action = findChild<QAction*>(QLatin1String(item.first))) action->setText(ui(item.second.first, item.second.second));
        }
        if (auto* clear = findChild<QAction*>("task_queue_clear_all")) {
            clear->setToolTip(clear->isEnabled()
                ? ui(QStringLiteral("移除所有任务记录，保留源文件和输出文件。"),
                     QStringLiteral("Remove all tasks and keep source and output files."))
                : ui(QStringLiteral("请先停止队列，等待所有任务结束。"),
                     QStringLiteral("Stop the queue and wait for all tasks to finish first.")));
        }
        if (auto* pause = findChild<QPushButton*>("task_queue_pause")) {
            const bool paused = pause->property("paused").toBool();
            pause->setText(paused ? ui(QStringLiteral("继续队列"), QStringLiteral("Resume queue"))
                                  : ui(QStringLiteral("暂停所有"), QStringLiteral("Pause all")));
            pause->setToolTip(paused
                ? ui(QStringLiteral("只继续暂停前已启动的任务。"), QStringLiteral("Resume only the batch that was paused."))
                : ui(QStringLiteral("当前步骤完成后暂停。最后一步完成的任务会正常保存。"),
                     QStringLiteral("Pause after the current step. Tasks on their last step will finish and save.")));
        }
        table->setHorizontalHeaderLabels({ui(QStringLiteral("任务"), QStringLiteral("Task")),
            ui(QStringLiteral("状态 / 阶段"), QStringLiteral("Status / stage")),
            ui(QStringLiteral("步骤"), QStringLiteral("Steps")), ui(QStringLiteral("输出文件"), QStringLiteral("Output file"))});
        table->horizontalHeaderItem(2)->setTextAlignment(Qt::AlignCenter);
        for (int row = 0; row < table->rowCount(); ++row) {
            auto* item = table->item(row, 1);
            if (!item) continue;
            item->setText(taskStatusDisplay(item->data(Qt::UserRole).toString(),
                                            item->data(Qt::UserRole + 1).toString()));
            const auto error = item->data(Qt::UserRole + 2).toString();
            item->setToolTip(error.isEmpty() ? item->text() : item->text() + QLatin1Char('\n') + error);
        }
        if (auto* summary = findChild<QLabel*>("task_queue_summary")) {
            if (summary->property("paused").toBool()) {
                auto text = ui(QStringLiteral("队列已暂停 · 处理中 %1 · 已暂停 %2 · 等待 %3"),
                               QStringLiteral("Queue paused · running %1 · paused %2 · pending %3"))
                    .arg(summary->property("finishingSteps").toInt()).arg(summary->property("pausedCount").toInt())
                    .arg(summary->property("pendingCount").toInt() + summary->property("scheduledCount").toInt());
                if (summary->property("finishingSteps").toInt() > 0)
                    text += ui(QStringLiteral("\n当前步骤完成后暂停。最后一步完成的任务会正常保存。"),
                               QStringLiteral("\nCurrent steps will finish. Tasks on their last step will save."));
                summary->setText(text);
            } else {
                summary->setText(taskQueueSummary(summary->property("taskCount").toInt(),
                    summary->property("visibleCount").toInt(), summary->property("pendingCount").toInt(),
                    summary->property("scheduledCount").toInt(), summary->property("activeCount").toInt(), summary->property("concurrencyLimit").toInt()));
            }
        }
        if (auto* selection = findChild<QLabel*>("task_queue_selection_summary")) {
            const int selected = selection->property("selectedCount").toInt();
            selection->setText(selected == 0
                ? ui(QStringLiteral("选择任务后可对适用项目执行操作"), QStringLiteral("Select tasks to see available actions"))
                : ui(QStringLiteral("已选 %1 项"), QStringLiteral("%1 selected")).arg(selected));
        }
        for (const auto& item : {qMakePair("task_queue_start_selected", qMakePair(QStringLiteral("开始（%1）"), QStringLiteral("Start (%1)"))),
                                 qMakePair("task_queue_cancel", qMakePair(QStringLiteral("取消（%1）"), QStringLiteral("Cancel (%1)"))),
                                 qMakePair("task_queue_retry", qMakePair(QStringLiteral("重试（%1）"), QStringLiteral("Retry (%1)"))),
                                 qMakePair("task_queue_remove", qMakePair(QStringLiteral("移除（%1）"), QStringLiteral("Remove (%1)")))}) {
            if (auto* button = findChild<QPushButton*>(QLatin1String(item.first)))
                button->setText(ui(item.second.first, item.second.second).arg(button->property("eligibleCount").toInt()));
        }
        if (auto* file = findChild<QPushButton*>("task_queue_open_file"))
            file->setText(ui(QCoreApplication::translate("FppUi", "打开文件"), QStringLiteral("Open file")));
        if (auto* open = findChild<QPushButton*>("task_queue_open_output"))
            open->setText(ui(QStringLiteral("打开输出目录"), QStringLiteral("Open output folder")));
        empty->setText(table->rowCount() == 0
            ? ui(QStringLiteral("尚未添加任务"), QStringLiteral("No tasks yet"))
            : ui(QStringLiteral("没有匹配的任务，请调整搜索或状态筛选。"),
                 QStringLiteral("No tasks match these filters. Adjust the search or status filter.")));
        if (auto* tip = findChild<QLabel*>("task_queue_empty_hint"))
            tip->setText(ui(QStringLiteral("在任务页将方案加入队列，再点击“开始等待任务”。"),
                            QStringLiteral("Add plans from Tasks, then click Start pending.")));
        if (auto* hint = findChild<QLabel*>("task_queue_manual_hint"))
            hint->setText(ui(QStringLiteral("加入后等待手动开始。运行中新增的任务也会等待。"),
                             QStringLiteral("Added tasks wait for Start, including tasks added during a run.")));
        if (auto* more = findChild<QToolButton*>("task_queue_more")) {
            const auto text = ui(QCoreApplication::translate("FppUi", "更多"), QStringLiteral("More"));
            more->setText(text); more->setAccessibleName(text);
        }
    }
protected:
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
            static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == general_settings::revisionProperty) {
            retranslate();
            if (details_) details_->refresh();
        }
        return QScrollArea::eventFilter(watched, event);
    }
private:
    void bindEditor(EditorWorkspace* editor) {
        disconnect(documentConnection_);
        disconnect(destroyedConnection_);
        editor_ = editor;
        if (editor_) {
            documentConnection_ = connect(editor_, &EditorWorkspace::documentChanged, this, &QueuePage::updateEnqueue);
            destroyedConnection_ = connect(editor_, &QObject::destroyed, this, [this] { enqueue_->setEnabled(false); });
        }
        updateEnqueue();
    }
    void updateEnqueue() {
        enqueue_->setEnabled(editor_ && !editor_->busy() && !editor_->sourcePath().isEmpty());
    }
    QPushButton* enqueue_ = nullptr;
    QueueDetails* details_ = nullptr;
    QPointer<EditorWorkspace> editor_;
    QMetaObject::Connection documentConnection_;
    QMetaObject::Connection destroyedConnection_;
};
} // namespace

int effectiveTaskConcurrency(int requested) noexcept { return requested <= 0 ? 4 : std::clamp(requested,1,8); }
TaskSettings loadTaskSettings(QSettings& s) {
    bool ok = false; const auto count = s.value(QLatin1String(task_keys::maxConcurrentTasks),1).toInt(&ok);
    return {ok ? std::clamp(count,0,8) : 1,s.value(QLatin1String(task_keys::enableSystemNotification),false).toBool()};
}
TaskSettings loadTaskSettings() { QSettings s; return loadTaskSettings(s); }
bool saveTaskSettings(const TaskSettings& s, QSettings& storage, QString* error) {
    if (error) error->clear();
    storage.setValue(QLatin1String(task_keys::maxConcurrentTasks),std::clamp(s.maxConcurrentTasks,0,8));
    storage.setValue(QLatin1String(task_keys::enableSystemNotification),s.enableSystemNotification); storage.sync();
    if (storage.status() == QSettings::NoError) return true;
    if (error) *error = QCoreApplication::translate("FppUi", "无法保存任务设置，请检查配置目录权限");
    return false;
}
bool saveTaskSettings(const TaskSettings& s, QString* error) { QSettings storage; return saveTaskSettings(s,storage,error); }
QString taskStatusText(TaskStatus s) {
    switch (s) {
    case TaskStatus::pending: return QStringLiteral("等待开始"); case TaskStatus::running: return QStringLiteral("处理中");
    case TaskStatus::cancelling: return QStringLiteral("正在取消"); case TaskStatus::completed: return QStringLiteral("已完成");
    case TaskStatus::failed: return QStringLiteral("失败"); case TaskStatus::cancelled: return QStringLiteral("已取消");
    case TaskStatus::uncertain: return QStringLiteral("等待后端确认");
    }
    return {};
}
QString queueUiText(const QString& chinese, const QString& english) {
    Q_UNUSED(english);
    return localize(chinese);
}
QString taskStatusKey(TaskStatus status) {
    switch (status) {
    case TaskStatus::pending: return QStringLiteral("pending");
    case TaskStatus::running: return QStringLiteral("running");
    case TaskStatus::cancelling: return QStringLiteral("cancelling");
    case TaskStatus::completed: return QStringLiteral("completed");
    case TaskStatus::failed: return QStringLiteral("failed");
    case TaskStatus::cancelled: return QStringLiteral("cancelled");
    case TaskStatus::uncertain: return QStringLiteral("uncertain");
    }
    return {};
}
QString taskStageText(const QString& stage) {
    if (stage == QStringLiteral("paused")) return queueUiText(QCoreApplication::translate("FppUi", "已暂停"), QStringLiteral("Paused"));
    if (stage == QStringLiteral("probe_source")) return queueUiText(QStringLiteral("探测源文件"), QStringLiteral("Probing source file"));
    if (stage == QStringLiteral("probe_image")) return queueUiText(QStringLiteral("读取图片尺寸"), QStringLiteral("Reading image dimensions"));
    if (stage == QStringLiteral("_image_filter")) return queueUiText(QStringLiteral("处理图片"), QStringLiteral("Filtering image"));
    if (stage == QStringLiteral("probe_duration")) return queueUiText(QStringLiteral("读取媒体时长"), QStringLiteral("Reading media duration"));
    if (stage == QStringLiteral("publish_output")) return queueUiText(QStringLiteral("发布输出文件"), QStringLiteral("Publishing output file"));
    if (stage == QStringLiteral("transcode")) return queueUiText(QStringLiteral("转码媒体"), QStringLiteral("Transcoding media"));
    if (stage == QStringLiteral("subtitle")) return queueUiText(QStringLiteral("处理字幕"), QStringLiteral("Processing subtitles"));
    if (stage == QStringLiteral("extract_frame")) return queueUiText(QStringLiteral("提取视频帧"), QStringLiteral("Extracting video frame"));
    if (stage == QStringLiteral("media_compress")) return queueUiText(QStringLiteral("压缩媒体"), QStringLiteral("Compressing media"));
    if (stage == QStringLiteral("remove_metadata")) return queueUiText(QStringLiteral("移除元数据"), QStringLiteral("Removing metadata"));
    if (stage == QStringLiteral("_file_copy")) return queueUiText(QStringLiteral("复制文件"), QStringLiteral("Copying file"));
    if (stage == QStringLiteral("_ffmpeg")) return queueUiText(QStringLiteral("运行 FFmpeg"), QStringLiteral("Running FFmpeg"));
    if (stage.isEmpty()) return {};
    return queueUiText(QStringLiteral("处理步骤：%1"), QStringLiteral("Processing step: %1")).arg(stage);
}
QString taskStatusDisplay(const QString& rawStatus, const QString& stage) {
    const auto status = localize(rawStatus);
    if (rawStatus == taskStatusText(TaskStatus::pending) && stage == QStringLiteral("scheduled"))
        return queueUiText(QStringLiteral("排队中"), QStringLiteral("Queued to run"));
    if (stage == QStringLiteral("paused"))
        return rawStatus == taskStatusText(TaskStatus::running) ? taskStageText(stage) : status;
    if (stage.isEmpty() || (rawStatus != taskStatusText(TaskStatus::running) && rawStatus != taskStatusText(TaskStatus::cancelling)))
        return status;
    return queueUiText(QStringLiteral("%1 · %2"), QStringLiteral("%1 · %2"))
        .arg(status).arg(taskStageText(stage));
}
QString taskQueueSummary(int total, int shown, int pending, int scheduled, int active, int limit) {
    if (total == shown)
        return queueUiText(QStringLiteral("共 %1 项 · 等待开始 %2 · 排队中 %3 · 处理中 %4 / %5"),
                           QStringLiteral("Total %1 · pending %2 · queued %3 · active %4 / %5"))
            .arg(total).arg(pending).arg(scheduled).arg(active).arg(limit);
    return queueUiText(QStringLiteral("共 %1 项 · 显示 %2 · 等待开始 %3 · 排队中 %4 · 处理中 %5 / %6"),
                       QStringLiteral("%1 tasks · showing %2 · pending %3 · queued %4 · active %5 / %6"))
        .arg(total).arg(shown).arg(pending).arg(scheduled).arg(active).arg(limit);
}
struct TaskQueue::Impl {
    struct Running {
        std::shared_ptr<task_detail::RunState> state;
        QFutureWatcher<task_detail::RunResult>* watcher = nullptr;
        std::uint64_t session = 0;
        bool uncertain = false;
    };
    std::shared_ptr<backend::CAbiBackend> backend;
    QVector<QueueTask> tasks;
    std::map<QString,Running> running;
    // Only pending tasks included in a start request can be dispatched.
    std::set<QString> scheduled;
    bool scheduling = false;
    bool paused = false;
    void setPaused(bool value) {
        paused = value;
        for (const auto& [id, run] : running) run.state->setPaused(value);
    }
    void settleIfIdle() {
        if (running.empty() && scheduled.empty()) {
            scheduling = false;
            paused = false;
        }
    }
    TaskSettings settings = loadTaskSettings();
    QString historyPath;
    QString lastError;
    // A failed load must keep blocking writes even if another operation changes lastError.
    QString historyReadError;
    QString persist(const QVector<QueueTask>& snapshot, const QVector<QueueTask>& added = {}) const {
        if (!historyReadError.isEmpty()) return historyReadError;
        return writeHistory(historyPath, snapshot, added);
    }
    bool commit(TaskQueue& queue, QVector<QueueTask>& staged, const QString& unschedule = {}) {
        const auto failure = persist(staged);
        if (!failure.isEmpty()) {
            lastError = failure;
            emit queue.message(failure);
            return false;
        }
        if (!unschedule.isEmpty()) scheduled.erase(unschedule);
        tasks.swap(staged);
        settleIfIdle();
        emit queue.tasksChanged();
        return true;
    }
    qsizetype rowFor(const QString& id) const {
        const auto it = std::ranges::find(tasks, id, &QueueTask::id);
        return it == tasks.cend() ? -1 : it - tasks.cbegin();
    }
    void cancelRunning(QueueTask& task) {
        const auto run = running.find(task.id);
        if (run != running.end()) run->second.state->cancel();
        task.status = TaskStatus::cancelling;
    }
    static void cancelPending(QueueTask& task, const QDateTime& now) {
        task.status = TaskStatus::cancelled;
        task.finishedAt = now;
        task.error = QStringLiteral("任务已取消");
    }
    bool presentation = true;
    QSystemTrayIcon* tray = nullptr;
    QTimer* progress = nullptr;
};
TaskQueue::TaskQueue(EditorWorkspace* editor, QObject* parent)
    : TaskQueue(editor ? editor->runtimeBackend() : std::shared_ptr<backend::CAbiBackend>(),{},parent) {}
TaskQueue::TaskQueue(std::shared_ptr<backend::CAbiBackend> backend, QString historyPath, QObject* parent)
    : QObject(parent),impl_(std::make_unique<Impl>()) {
    qRegisterMetaType<TaskStatus>(); setObjectName(QStringLiteral("task_queue_service")); impl_->backend = std::move(backend);
    impl_->historyPath = historyPath.isEmpty() ? QDir(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)).filePath(QStringLiteral("task_queue.json")) : std::move(historyPath);
    QFile file(impl_->historyPath);
    if (file.exists() || QFileInfo(file).isSymLink()) {
        try {
            if (!file.open(QIODevice::ReadOnly) || file.size()>32*1024*1024) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务历史无法读取或超过 32 MiB").toStdString());
            const auto bytes = file.readAll();
            if (file.error() != QFile::NoError || bytes.size() != file.size()) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务历史读取不完整").toStdString());
            const auto j = Json::parse(bytes.constData(), bytes.constData()+bytes.size());
            if (!j.is_object() || !j.at("version").is_number_integer() || j.at("version") != 1 ||
                !j.at("tasks").is_array() || j.at("tasks").size() > 1000) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务历史格式不支持").toStdString());
            std::map<QString, qsizetype> rows;
            int skipped = 0;
            QString firstError;
            const auto skip = [&](const QString& error) {
                if (++skipped == 1) firstError = error;
            };
            for (const auto& item : j.at("tasks")) {
                try {
                    auto task = parseTask(item);
                    const auto [row, inserted] = rows.try_emplace(task.id, impl_->tasks.size());
                    if (inserted) {
                        impl_->tasks.push_back(std::move(task));
                    } else {
                        // Keep the first position, but never let a display-only row hide a verified plan.
                        auto& existing = impl_->tasks[row->second];
                        if (!existing.executable && task.executable) existing = std::move(task);
                        skip(QCoreApplication::translate("FppUi", "任务历史身份重复"));
                    }
                } catch (const std::exception& e) {
                    skip(QString::fromUtf8(e.what()));
                }
            }
            if (skipped) {
                impl_->lastError = QCoreApplication::translate("FppUi", "已跳过 %1 条无效任务历史，首个错误：%2").arg(skipped).arg(firstError);
                if (impl_->tasks.isEmpty()) impl_->historyReadError = impl_->lastError;
            }
        } catch (const std::exception& e) {
            impl_->historyReadError = QCoreApplication::translate("FppUi", "无法恢复任务历史：%1").arg(QString::fromUtf8(e.what()));
        }
        if (!impl_->historyReadError.isEmpty()) {
            impl_->historyReadError += QCoreApplication::translate("FppUi", "。为保护原文件，已暂停保存和入队，请修复任务历史后重启。");
            impl_->lastError = impl_->historyReadError;
        }
    }
    impl_->progress = new QTimer(this); impl_->progress->setInterval(100);
    connect(impl_->progress,&QTimer::timeout,this,[this] {
        bool changed = false;
        for (auto& task : impl_->tasks) {
            const auto i = impl_->running.find(task.id); if (i==impl_->running.end()) continue;
            const auto completed = i->second.state->completed.load();
            QString request;
            QString stage;
            {
                const std::scoped_lock lock(i->second.state->mutex);
                request = i->second.state->requestId;
                stage = i->second.state->stage;
            }
            if (task.completedSteps != completed || task.activeRequestId != request || task.activeStage != stage) {
                task.completedSteps = completed;
                task.activeRequestId = request;
                task.activeStage = stage;
                changed = true;
            }
        }
        if (changed) emit tasksChanged();
    }); impl_->progress->start();
}
TaskQueue::~TaskQueue() {
    impl_->scheduling = false;
    for (const auto& [id,run] : impl_->running) { Q_UNUSED(id); run.state->cancel(); }
    // Transitions are persisted as they occur. Closing alone must not rewrite a damaged file.
}
const QVector<QueueTask>& TaskQueue::tasks() const noexcept { return impl_->tasks; }
TaskSettings TaskQueue::settings() const noexcept { return impl_->settings; }
int TaskQueue::activeCount() const noexcept { return static_cast<int>(impl_->running.size()); }
int TaskQueue::concurrencyLimit() const noexcept { return effectiveTaskConcurrency(impl_->settings.maxConcurrentTasks); }
bool TaskQueue::isScheduling() const noexcept { return impl_->scheduling && !impl_->paused; }
bool TaskQueue::isPaused() const noexcept { return impl_->paused; }
QString TaskQueue::lastError() const { return impl_->lastError; }
QString TaskQueue::historyPath() const { return impl_->historyPath; }
std::shared_ptr<backend::CAbiBackend> TaskQueue::runtimeBackend() const { return impl_->backend; }
bool TaskQueue::setSettings(const TaskSettings& settings, QString* error) {
    const TaskSettings normalized {std::clamp(settings.maxConcurrentTasks,0,8),settings.enableSystemNotification};
    if (!saveTaskSettings(normalized,error)) return false;
    const bool changed = impl_->settings != normalized; impl_->settings = normalized;
    if (!normalized.enableSystemNotification && impl_->tray) impl_->tray->hide();
    if (changed) emit settingsChanged();
    schedule();
    return true;
}
QStringList TaskQueue::enqueueCurrentSource(EditorWorkspace* editor, QString* error) {
    if (error) error->clear();
    if (!editor || editor->runtimeBackend() != impl_->backend) { const auto text = QCoreApplication::translate("FppUi", "任务队列必须使用当前编辑器共享的原生后端"); if(error)*error=text; emit message(text); return {}; }
    const auto mediaError = projectMediaQueueError(editor);
    if (!mediaError.isEmpty()) { if (error) *error = mediaError; emit message(mediaError); return {}; }
    const auto errors = editor->taskValidationErrors();
    if (!errors.isEmpty()) { if (error) *error=errors.join('\n'); emit message(errors.join('\n')); return {}; }
    return enqueueGraph(editor->commands()->graph(),editor->sourcePath(),error);
}
QStringList TaskQueue::enqueueGraph(const model::PipelineGraph& graph, const QString& inputPath, QString* error) {
    if (error) error->clear();
    const auto compiled = compileTaskGraph(graph,inputPath,loadRuntimeSettings());
    if (!compiled.ok()) { impl_->lastError=compiled.errors.join('\n'); if(error)*error=impl_->lastError; emit message(impl_->lastError); return {}; }
    if (impl_->tasks.size()+compiled.plans.size()>1000) { impl_->lastError=QCoreApplication::translate("FppUi", "队列最多保留 1000 项，请先清理已结束任务"); if(error)*error=impl_->lastError; emit message(impl_->lastError); return {}; }
    std::set<QString> reserved {pathKey(inputPath)};
    for (const auto& t : impl_->tasks) { reserved.insert(pathKey(t.plan.outputPath)); reserved.insert(pathKey(t.plan.inputPath)); }
    QStringList ids; QVector<QueueTask> added;
    try {
        for (auto plan : compiled.plans) {
            reserveOutput(plan,reserved); QueueTask task; task.id=QUuid::createUuid().toString(QUuid::WithoutBraces);
            task.plan=std::move(plan); task.createdAt=QDateTime::currentDateTimeUtc(); ids << task.id; added.push_back(std::move(task)); }
    } catch (const std::exception& e) { impl_->lastError=QString::fromUtf8(e.what()); if(error)*error=impl_->lastError; emit message(impl_->lastError); return {}; }
    impl_->lastError = impl_->persist(impl_->tasks, added);
    if (!impl_->lastError.isEmpty()) {
        if (error) *error = impl_->lastError;
        emit message(impl_->lastError);
        return {};
    }
    impl_->tasks += added;
    emit tasksChanged();
    emit message(queueUiText(QStringLiteral("已加入 %1 个任务，等待手动开始。"),
                             QStringLiteral("Added %1 task(s), waiting for Start.")).arg(ids.size())); return ids;
}
bool TaskQueue::canStartTask(const QueueTask& task) const {
    return task.status == TaskStatus::pending && task.executable &&
           (!impl_->scheduling || !impl_->scheduled.contains(task.id));
}
void TaskQueue::startAll() {
    QStringList ids;
    for (const auto& task : impl_->tasks) if (canStartTask(task)) ids.push_back(task.id);
    if (isPaused()) resumeScheduling();
    startTasks(ids);
}
void TaskQueue::pauseScheduling() {
    if (!isScheduling()) return;
    impl_->setPaused(true);
    emit tasksChanged();
}
void TaskQueue::resumeScheduling() {
    if (!isPaused()) return;
    impl_->setPaused(false);
    schedule();
    emit tasksChanged();
}
void TaskQueue::startTasks(const QStringList& ids) {
    const auto session = impl_->backend ? impl_->backend->sessionGeneration() : 0;
    bool uncertain = false;
    for (auto i=impl_->running.begin(); i!=impl_->running.end();) {
        if (!i->second.uncertain) { ++i; continue; }
        if (session != i->second.session) {
            const auto id = i->first;
            i = impl_->running.erase(i);
            const auto row = impl_->rowFor(id);
            if (row >= 0 && impl_->tasks[row].status == TaskStatus::uncertain) {
                impl_->tasks[row].status = TaskStatus::failed;
                impl_->tasks[row].error = QCoreApplication::translate("FppUi", "后端会话已恢复；上次请求终态未确认，请检查输出后重试");
                impl_->tasks[row].finishedAt = QDateTime::currentDateTimeUtc();
                saveHistory();
            }
        } else {
            uncertain = true;
            ++i;
        }
    }
    if (uncertain) {
        emit message(queueUiText(QStringLiteral("后端上次请求的终态尚未确认，请先恢复后端会话再启动队列"),
                                 QStringLiteral("Restore the backend session before starting more tasks.")));
        return;
    }
    // A stopped session may still have pending IDs. Only extend a currently active batch.
    if (!impl_->scheduling) impl_->scheduled.clear();
    const std::set<QString> requested(ids.cbegin(), ids.cend());
    for (const auto& task : impl_->tasks)
        if (requested.contains(task.id) && canStartTask(task)) impl_->scheduled.insert(task.id);
    if (!impl_->scheduled.empty()) {
        impl_->scheduling = true;
        schedule();
    }
    emit tasksChanged();
}
void TaskQueue::stopAll() {
    const bool wasScheduling = impl_->scheduling || impl_->paused;
    impl_->scheduling = false;
    impl_->paused = false; // cancelRunning wakes paused workers without starting a new step.
    impl_->scheduled.clear();
    // Issued worker cancellations cannot be rolled back. Keep them visible even
    // when saving the pending cancellations fails, and never dispatch more work.
    bool runningChanged = false;
    bool hasPending = false;
    for (auto& task : impl_->tasks) {
        if (task.status == TaskStatus::running) {
            impl_->cancelRunning(task);
            runningChanged = true;
        } else if (task.status == TaskStatus::pending) {
            hasPending = true;
        }
    }
    if (hasPending) {
        auto staged = impl_->tasks;
        const auto now = QDateTime::currentDateTimeUtc();
        for (auto& task : staged)
            if (task.status == TaskStatus::pending) Impl::cancelPending(task, now);
        if (impl_->commit(*this, staged)) return;
    } else if (runningChanged) {
        saveHistory();
    }
    if (runningChanged || wasScheduling) emit tasksChanged();
}
bool TaskQueue::cancelTask(const QString& id) {
    const auto row = impl_->rowFor(id);
    if (row < 0 || finished(impl_->tasks.at(row).status)) return false;
    if (impl_->tasks.at(row).status == TaskStatus::pending) {
        auto staged = impl_->tasks;
        Impl::cancelPending(staged[row], QDateTime::currentDateTimeUtc());
        return impl_->commit(*this, staged, id);
    }
    if (impl_->tasks.at(row).status == TaskStatus::cancelling) return true;
    impl_->cancelRunning(impl_->tasks[row]);
    saveHistory();
    emit tasksChanged();
    return true;
}
bool TaskQueue::retryTask(const QString& id) {
    const auto row = impl_->rowFor(id);
    if (row < 0 || impl_->running.contains(id)) return false;
    const auto& task = impl_->tasks.at(row);
    if (task.status != TaskStatus::failed && task.status != TaskStatus::cancelled) return false;
    if (!task.executable) { emit message(QCoreApplication::translate("FppUi", "该历史任务不可执行，请从编辑器重新入队")); return false; }
    if (QFileInfo::exists(task.plan.outputPath) || QFileInfo(task.plan.outputPath).isSymLink()) { emit message(QCoreApplication::translate("FppUi", "重试的输出路径已存在，请重新入队")); return false; }
    auto staged = impl_->tasks;
    auto& pending = staged[row];
    pending.status = TaskStatus::pending;
    pending.error.clear();
    pending.completedSteps = 0;
    pending.outputBytes = 0;
    pending.finishedAt = {};
    return impl_->commit(*this, staged);
}
bool TaskQueue::removeTask(const QString& id) {
    const auto row = impl_->rowFor(id);
    if (row < 0 || live(impl_->tasks.at(row).status) || impl_->running.contains(id)) return false;
    auto staged = impl_->tasks;
    staged.removeAt(row);
    return impl_->commit(*this, staged, id);
}
TaskBatchResult TaskQueue::cancelTasks(const QStringList& requestedIds) {
    TaskBatchResult result;
    QStringList pendingIds;
    bool runningChanged = false;
    for (const auto& id : uniqueTaskIds(requestedIds)) {
        const auto row = impl_->rowFor(id);
        if (row < 0) {
            result.skippedIds.push_back(id);
            continue;
        }
        auto& task = impl_->tasks[row];
        if (task.status == TaskStatus::pending) {
            pendingIds.push_back(id);
        } else if (task.status == TaskStatus::running && impl_->running.contains(id)) {
            impl_->cancelRunning(task);
            result.succeededIds.push_back(id);
            runningChanged = true;
        } else {
            result.skippedIds.push_back(id);
        }
    }

    bool tasksChangedEmitted = false;
    if (!pendingIds.isEmpty()) {
        auto staged = impl_->tasks;
        const auto now = QDateTime::currentDateTimeUtc();
        QStringList stagedIds;
        for (const auto& id : pendingIds) {
            const auto row = impl_->rowFor(id);
            if (row < 0 || staged.at(row).status != TaskStatus::pending) {
                result.skippedIds.push_back(id);
                continue;
            }
            Impl::cancelPending(staged[row], now);
            stagedIds.push_back(id);
        }
        if (!stagedIds.isEmpty()) {
            const auto failure = impl_->persist(staged);
            if (!failure.isEmpty()) {
                impl_->lastError = failure;
                result.error = failure;
                result.failedIds = stagedIds;
                emit message(failure);
            } else {
                for (const auto& id : stagedIds) impl_->scheduled.erase(id);
                impl_->settleIfIdle();
                impl_->tasks.swap(staged);
                result.succeededIds += stagedIds;
                emit tasksChanged();
                tasksChangedEmitted = true;
            }
        }
    }
    if (runningChanged && !tasksChangedEmitted) {
        QString historyError;
        if (!saveHistory(&historyError) && result.error.isEmpty()) result.error = historyError;
        emit tasksChanged();
    }
    return result;
}
TaskBatchResult TaskQueue::retryTasks(const QStringList& requestedIds) {
    TaskBatchResult result;
    QStringList eligibleIds;
    for (const auto& id : uniqueTaskIds(requestedIds)) {
        const auto row = impl_->rowFor(id);
        if (row < 0 || impl_->running.contains(id)) {
            result.skippedIds.push_back(id);
            continue;
        }
        const auto& task = impl_->tasks.at(row);
        if (task.status != TaskStatus::failed && task.status != TaskStatus::cancelled) {
            result.skippedIds.push_back(id);
            continue;
        }
        if (!task.executable) {
            result.skippedIds.push_back(id);
            if (result.error.isEmpty()) result.error = QCoreApplication::translate("FppUi", "该历史任务不可执行，请从编辑器重新入队");
            continue;
        }
        const QFileInfo output(task.plan.outputPath);
        if (QFileInfo::exists(task.plan.outputPath) || output.isSymLink()) {
            result.skippedIds.push_back(id);
            if (result.error.isEmpty()) result.error = QCoreApplication::translate("FppUi", "重试的输出路径已存在，请重新入队");
            continue;
        }
        eligibleIds.push_back(id);
    }
    if (eligibleIds.isEmpty()) {
        if (!result.error.isEmpty()) emit message(result.error);
        return result;
    }

    auto staged = impl_->tasks;
    for (const auto& id : eligibleIds) {
        const auto row = impl_->rowFor(id);
        auto& pending = staged[row];
        pending.status = TaskStatus::pending;
        pending.error.clear();
        pending.activeRequestId.clear();
        pending.activeStage.clear();
        pending.completedSteps = 0;
        pending.outputBytes = 0;
        pending.finishedAt = {};
    }
    const auto failure = impl_->persist(staged);
    if (!failure.isEmpty()) {
        impl_->lastError = failure;
        result.error = failure;
        result.failedIds = eligibleIds;
        emit message(failure);
        return result;
    }
    impl_->tasks.swap(staged);
    result.succeededIds = eligibleIds;
    emit tasksChanged();
    if (!result.error.isEmpty()) emit message(result.error);
    return result;
}
TaskBatchResult TaskQueue::removeTasks(const QStringList& requestedIds) {
    TaskBatchResult result;
    QStringList eligibleIds;
    for (const auto& id : uniqueTaskIds(requestedIds)) {
        const auto row = impl_->rowFor(id);
        if (row < 0 || live(impl_->tasks.at(row).status) || impl_->running.contains(id)) {
            result.skippedIds.push_back(id);
            continue;
        }
        eligibleIds.push_back(id);
    }
    if (eligibleIds.isEmpty()) return result;

    const std::set<QString> removalIds(eligibleIds.cbegin(), eligibleIds.cend());
    auto staged = impl_->tasks;
    staged.removeIf([&](const QueueTask& task) { return removalIds.contains(task.id); });
    const auto failure = impl_->persist(staged);
    if (!failure.isEmpty()) {
        impl_->lastError = failure;
        result.error = failure;
        result.failedIds = eligibleIds;
        emit message(failure);
        return result;
    }
    for (const auto& id : eligibleIds) impl_->scheduled.erase(id);
    impl_->settleIfIdle();
    impl_->tasks.swap(staged);
    result.succeededIds = eligibleIds;
    emit tasksChanged();
    return result;
}
void TaskQueue::clearFinished() {
    auto staged = impl_->tasks;
    if (staged.removeIf([&](const auto& task) { return finished(task.status) && !impl_->running.contains(task.id); }))
        impl_->commit(*this, staged);
}
bool TaskQueue::saveHistory(QString* error) {
    const auto failure = impl_->persist(impl_->tasks);
    if (error) *error = failure;
    if (failure.isEmpty()) return true;
    impl_->lastError = failure;
    emit message(failure);
    return false;
}
void TaskQueue::schedule() {
    // A tasksChanged observer may pause this batch synchronously after any dispatch.
    while (isScheduling() && activeCount() < concurrencyLimit() && !impl_->scheduled.empty()) {
        auto task = std::find_if(impl_->tasks.begin(), impl_->tasks.end(), [this](const auto& t) {
            return t.status == TaskStatus::pending && impl_->scheduled.contains(t.id);
        });
        if (task == impl_->tasks.end()) { impl_->scheduled.clear(); break; }
        impl_->scheduled.erase(task->id);
        const auto id=task->id; const auto plan=task->plan; auto state=std::make_shared<task_detail::RunState>();
        const auto& source = plan.sourceGraph;
        if (source.contains("nodes") && std::any_of(source.at("nodes").begin(), source.at("nodes").end(), [](const auto& node) {
                return node.contains("params") && node.at("params").contains("_plugin");
            })) {
            const auto compiled = compileTaskGraph(model::PipelineGraph::fromJson(source), plan.inputPath, plan.runtime);
            if (!compiled.ok()) {
                task->status = TaskStatus::failed;
                task->error = compiled.errors.join('\n');
                task->finishedAt = QDateTime::currentDateTimeUtc();
                saveHistory(); emit tasksChanged(); emit taskFinished(id, TaskStatus::failed);
                continue;
            }
        }
        auto* watcher=new QFutureWatcher<task_detail::RunResult>(this);
        impl_->running.emplace(id,Impl::Running{state,watcher,impl_->backend ? impl_->backend->sessionGeneration() : 0,false});
        task->status = TaskStatus::running;
        task->error.clear();
        task->activeRequestId.clear();
        task->activeStage.clear();
        task->completedSteps = 0;
        connect(watcher,&QFutureWatcher<task_detail::RunResult>::finished,this,[this,watcher,id,state] {
            const auto result=watcher->result(); watcher->deleteLater();
            auto run=impl_->running.find(id); if (run==impl_->running.end() || run->second.state!=state) return;
            if (result.terminal) impl_->running.erase(run);
            else { run->second.uncertain=true; run->second.watcher=nullptr;
                run->second.session=impl_->backend ? impl_->backend->sessionGeneration() : 0; impl_->scheduling=false; }
            impl_->settleIfIdle();
            auto task=std::find_if(impl_->tasks.begin(),impl_->tasks.end(),[&](const auto& t){return t.id==id;});
            if (task!=impl_->tasks.end()) {
                task->status = !result.terminal ? TaskStatus::uncertain
                    : (state->cancelled.load() && result.status != TaskStatus::completed ? TaskStatus::cancelled : result.status);
                task->error = result.error;
                task->outputBytes = result.bytes;
                task->activeRequestId.clear();
                task->activeStage.clear();
                task->completedSteps = state->completed.load();
                if (result.terminal) task->finishedAt = QDateTime::currentDateTimeUtc();
                else task->finishedAt = {};
                const auto snapshot=*task;
                saveHistory(); emit tasksChanged();
                if (result.terminal) { emit taskFinished(id,snapshot.status); notifyFinished(snapshot); }
            }
            schedule();
        });
        const auto sharedBackend=impl_->backend;
        const auto runId=id+'-'+QUuid::createUuid().toString(QUuid::WithoutBraces);
        watcher->setFuture(QtConcurrent::run(&task_detail::workerPool(),[plan,runId,sharedBackend,state]{return task_detail::executeTask(plan,runId,sharedBackend,state);}));
        saveHistory(); emit tasksChanged();
    }
    impl_->settleIfIdle();
}
void TaskQueue::setSystemNotificationPresentationEnabled(bool enabled) { impl_->presentation=enabled; if (!enabled && impl_->tray) impl_->tray->hide(); }
bool TaskQueue::systemNotificationAvailable() { return QSystemTrayIcon::isSystemTrayAvailable() && QSystemTrayIcon::supportsMessages(); }
void TaskQueue::notifyFinished(const QueueTask& task) {
    if (!impl_->settings.enableSystemNotification || (task.status!=TaskStatus::completed && task.status!=TaskStatus::failed)) return;
    const bool success=task.status==TaskStatus::completed;
    const auto body=task.plan.label+(success ? QCoreApplication::translate("FppUi", " 已完成") : QCoreApplication::translate("FppUi", " 处理失败"));
    emit notificationRequested(QStringLiteral("FFmpeg++"),body,success);
    if (!impl_->presentation) { emit notificationDelivery(task.id,false,QStringLiteral("通知展示已由宿主禁用")); return; }
    if (!systemNotificationAvailable()) { emit notificationDelivery(task.id,false,QStringLiteral("当前桌面不支持托盘系统通知")); return; }
    if (!impl_->tray) { impl_->tray=new QSystemTrayIcon(this); impl_->tray->setIcon(QApplication::style()->standardIcon(QStyle::SP_MediaPlay)); impl_->tray->setToolTip(QStringLiteral("FFmpeg++")); }
    impl_->tray->show(); impl_->tray->showMessage(QStringLiteral("FFmpeg++"),body,success ? QSystemTrayIcon::Information : QSystemTrayIcon::Warning,4000);
    emit notificationDelivery(task.id,true,QStringLiteral("已提交系统通知，显示情况由桌面环境决定"));
}

QWidget* createTaskSettingsPanel(TaskQueue* queue, QWidget* parent) {
    auto* panel=new QFrame(parent); panel->setObjectName(QStringLiteral("settings_task_panel")); panel->setProperty("role",QStringLiteral("surface"));
    auto* layout=new QVBoxLayout(panel); layout->setContentsMargins(20,20,20,20); layout->setSpacing(12);
    layout->addWidget(label(QStringLiteral("任务队列与通知"),panel,QStringLiteral("panel_heading")));
    auto* row=new QHBoxLayout; auto* countLabel=label(QStringLiteral("最大并行任务数"),panel);
    auto* count=new QSpinBox(panel); count->setObjectName(QStringLiteral("settings_max_concurrent_tasks")); count->setAccessibleName(QStringLiteral("最大并行任务数"));
    count->setRange(0,8); count->setSpecialValueText(QStringLiteral("自动（桌面 4）")); countLabel->setBuddy(count); row->addWidget(countLabel,1); row->addWidget(count); layout->addLayout(row);
    layout->addWidget(label(QCoreApplication::translate("FppUi", "0 使用桌面自动值 4；1–8 限制同时消费的任务。原生后端使用单工作线程，原生动作按后端顺序执行；该设置不代表 FFmpeg 原生物理并行数。调低时当前任务会先完成。"),panel));
    auto* notification=new theme::WrappingCheckBox(QStringLiteral("任务完成或失败时发送系统通知"),panel); notification->setObjectName(QStringLiteral("settings_enable_system_notification")); layout->addWidget(notification);
    layout->addWidget(label(TaskQueue::systemNotificationAvailable() ? QStringLiteral("当前桌面支持托盘通知。是否展示由系统通知设置决定。") : QStringLiteral("当前桌面没有可用的托盘通知服务；开关会保存，在支持的桌面生效。"),panel,QStringLiteral("settings_task_notification_availability")));
    auto* actions=new QHBoxLayout; auto* save=new QPushButton(QStringLiteral("保存设置"),panel); save->setObjectName(QStringLiteral("settings_task_save"));
    auto* reset=new QPushButton(QStringLiteral("恢复默认"),panel); reset->setObjectName(QStringLiteral("settings_task_reset")); actions->addWidget(save); actions->addWidget(reset); actions->addStretch(); layout->addLayout(actions);
    auto* status=label({},panel,QStringLiteral("settings_task_status")); status->setAccessibleName(QStringLiteral("任务设置状态")); layout->addWidget(status);
    auto populate=[=] { if (!queue) return; const QSignalBlocker a(count), b(notification); count->setValue(queue->settings().maxConcurrentTasks); notification->setChecked(queue->settings().enableSystemNotification); panel->setProperty("settingsPendingChanges",false); };
    auto modified=[=] { if (queue) panel->setProperty("settingsPendingChanges",TaskSettings{count->value(),notification->isChecked()}!=queue->settings()); };
    QObject::connect(count,&QSpinBox::valueChanged,panel,modified); QObject::connect(notification,&QCheckBox::toggled,panel,modified);
    QObject::connect(save,&QPushButton::clicked,panel,[=] { if (!queue)return; QString error;
        if (queue->setSettings({count->value(),notification->isChecked()},&error)) {populate(); status->setText(QStringLiteral("任务设置已保存"));} else status->setText(error); });
    QObject::connect(reset,&QPushButton::clicked,panel,[=] { if (!queue)return; QString error;
        if (queue->setSettings({},&error)) {populate(); status->setText(QStringLiteral("已恢复默认：并行 1，系统通知关闭"));} else status->setText(error); });
    if (queue) {
        QObject::connect(queue,&TaskQueue::settingsChanged,panel,[=] { if (!panel->property("settingsPendingChanges").toBool()) populate(); });
        QObject::connect(queue,&QObject::destroyed,panel,[=]{panel->setEnabled(false);}); populate();
    } else { panel->setEnabled(false); status->setText(QStringLiteral("任务服务尚未就绪")); }
    return panel;
}

QWidget* createTaskQueuePage(TaskQueue* queue, EditorWorkspace* editor, QWidget* parent) {
    auto* page = new QueuePage(parent);
    page->setObjectName(QStringLiteral("task_queue_page"));
    auto* content = new QWidget(page);
    auto* layout = new QVBoxLayout(content);
    page->setWidget(content);
    layout->setContentsMargins(24, 24, 24, 24);
    layout->setSpacing(12);
    auto* heading = label(QStringLiteral("队列"), content, QStringLiteral("page_heading"));
    heading->setWordWrap(false);
    heading->setSizePolicy(QSizePolicy::Fixed, QSizePolicy::Preferred);
    const auto button = [content](const QString& text, const QString& name) {
        auto* result = new QPushButton(text, content);
        result->setObjectName(name);
        return result;
    };
    auto* enqueue = button(QStringLiteral("加入当前源文件"), QStringLiteral("task_queue_enqueue"));
    enqueue->setIcon(theme::icon(theme::Icon::Plus));
    auto* more = new QToolButton(content);
    more->setObjectName(QStringLiteral("task_queue_more"));
    more->setIcon(theme::icon(theme::Icon::More));
    more->setPopupMode(QToolButton::InstantPopup);
    more->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    auto* operations = new QMenu(more);
    more->setMenu(operations);
    auto* stop = operations->addAction(theme::icon(theme::Icon::Stop), QStringLiteral("全部停止"));
    stop->setObjectName(QStringLiteral("task_queue_stop"));
    operations->addSeparator();
    auto* pause = button(QStringLiteral("暂停所有"), QStringLiteral("task_queue_pause"));
    pause->setIcon(theme::icon(theme::Icon::Pause));
    auto* start = button(QStringLiteral("开始等待任务"), QStringLiteral("task_queue_start"));
    start->setProperty("role", QStringLiteral("primary"));
    start->setIcon(theme::primaryIcon(theme::Icon::Play));
    layout->addWidget(queueBar(content, {heading, enqueue}, {pause, start, more}));
    auto* manualHint = label({}, content, QStringLiteral("task_queue_manual_hint"));
    manualHint->setProperty("role", QStringLiteral("muted"));
    layout->addWidget(manualHint);

    auto* filters = new QHBoxLayout;
    auto* search = new QLineEdit(content);
    search->setObjectName(QStringLiteral("task_queue_search"));
    search->addAction(theme::icon(theme::Icon::Search), QLineEdit::LeadingPosition);
    search->setClearButtonEnabled(true);
    auto* statusFilter = new QComboBox(content);
    statusFilter->setObjectName(QStringLiteral("task_queue_status_filter"));
    statusFilter->setSizeAdjustPolicy(QComboBox::AdjustToContents);
    statusFilter->setAccessibleName(QStringLiteral("队列状态筛选"));
    statusFilter->addItem(QStringLiteral("全部状态"), -1);
    for (const auto status : {TaskStatus::pending, TaskStatus::running, TaskStatus::cancelling,
                              TaskStatus::completed, TaskStatus::failed, TaskStatus::cancelled, TaskStatus::uncertain})
        statusFilter->addItem(taskStatusText(status), static_cast<int>(status));
    filters->addWidget(search, 1);
    auto* statusLabel = new QLabel(localize(QStringLiteral("队列状态筛选")), content);
    statusLabel->setBuddy(statusFilter);
    filters->addWidget(statusLabel);
    filters->addWidget(statusFilter);
    layout->addLayout(filters);

    auto* summaryRow = new QHBoxLayout;
    auto* summary = label({}, content, QStringLiteral("task_queue_summary"));
    summary->setProperty("role", QStringLiteral("muted"));
    summaryRow->addWidget(summary, 1);
    auto* clear = operations->addAction(QStringLiteral("清理已结束"));
    clear->setObjectName(QStringLiteral("task_queue_clear"));
    auto* clearAll = operations->addAction(theme::icon(theme::Icon::Trash), QStringLiteral("清空队列"));
    clearAll->setObjectName(QStringLiteral("task_queue_clear_all"));
    layout->addLayout(summaryRow);

    auto* table = new QTableWidget(0, 4, content);
    table->setObjectName(QStringLiteral("task_queue_table"));
    table->setAccessibleName(QStringLiteral("队列任务"));
    auto* emptyState = new QFrame(content);
    emptyState->setObjectName(QStringLiteral("task_queue_empty_state"));
    auto* emptyLayout = new QVBoxLayout(emptyState);
    emptyLayout->setContentsMargins(20, 20, 20, 20);
    emptyLayout->setSpacing(10);
    auto* artwork = new MediaArtwork(MediaArtwork::Queue, emptyState);
    auto* empty = label({}, emptyState, QStringLiteral("task_queue_empty"));
    empty->setAlignment(Qt::AlignCenter);
    auto* hint = label({}, emptyState, QStringLiteral("task_queue_empty_hint"));
    hint->setProperty("role", QStringLiteral("muted"));
    hint->setAlignment(Qt::AlignCenter);
    emptyLayout->addStretch(4);
    emptyLayout->addWidget(artwork);
    emptyLayout->addWidget(empty);
    emptyLayout->addWidget(hint);
    emptyLayout->addStretch(5);
    layout->addWidget(emptyState, 1);
    table->setSelectionBehavior(QAbstractItemView::SelectRows);
    table->setSelectionMode(QAbstractItemView::ExtendedSelection);
    table->setEditTriggers(QAbstractItemView::NoEditTriggers);
    table->setShowGrid(false);
    table->setAlternatingRowColors(true);
    table->setWordWrap(true);
    table->setTextElideMode(Qt::ElideNone);
    table->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    auto* header = table->horizontalHeader();
    header->setDefaultAlignment(Qt::AlignLeft | Qt::AlignVCenter);
    header->setMinimumSectionSize(header->fontMetrics().horizontalAdvance(QStringLiteral("Details")) + 24);
    header->setSectionResizeMode(QHeaderView::Stretch);
    header->setSectionResizeMode(1, QHeaderView::ResizeToContents);
    header->setSectionResizeMode(2, QHeaderView::ResizeToContents);
    table->verticalHeader()->setDefaultSectionSize(std::max(36, table->fontMetrics().height() + 16));
    table->verticalHeader()->hide();
    table->setMinimumHeight(header->sizeHint().height() + table->verticalHeader()->defaultSectionSize() + 16);
    layout->addWidget(table, 1);
    auto* rowSizer = new QTimer(table);
    rowSizer->setSingleShot(true);
    rowSizer->setInterval(0);
    QObject::connect(rowSizer, &QTimer::timeout, table, &QTableWidget::resizeRowsToContents);
    QObject::connect(header, &QHeaderView::sectionResized, rowSizer, [rowSizer] { rowSizer->start(); });

    auto* selectionSummary = label({}, content, QStringLiteral("task_queue_selection_summary"));
    selectionSummary->setProperty("role", QStringLiteral("muted"));
    auto* details = button(QStringLiteral("任务详情"), QStringLiteral("task_queue_details"));
    details->setIcon(theme::icon(theme::Icon::Info));
    auto* selectionRow = new QHBoxLayout;
    selectionRow->addWidget(selectionSummary, 1);
    selectionRow->addWidget(details);
    auto* selectionHeader = new QWidget(content);
    selectionHeader->setLayout(selectionRow);
    selectionRow->setContentsMargins(0, 0, 0, 0);
    layout->addWidget(selectionHeader);
    auto* startSelected = button(QStringLiteral("开始所选"), QStringLiteral("task_queue_start_selected"));
    startSelected->setIcon(theme::icon(theme::Icon::Play));
    auto* cancel = button(QStringLiteral("取消所选"), QStringLiteral("task_queue_cancel"));
    auto* retry = button(QStringLiteral("重试所选"), QStringLiteral("task_queue_retry"));
    auto* remove = button(QStringLiteral("移除所选"), QStringLiteral("task_queue_remove"));
    auto* open = button(QStringLiteral("打开输出目录"), QStringLiteral("task_queue_open_output"));
    open->setIcon(theme::icon(theme::Icon::Open));
    auto* openFile = button(QCoreApplication::translate("FppUi", "打开文件"), QStringLiteral("task_queue_open_file"));
    openFile->setIcon(theme::icon(theme::Icon::External));
    auto* selectedActions = new QWidget(content);
    selectedActions->setObjectName(QStringLiteral("task_queue_selected_actions"));
    auto* selectedLayout = new theme::FlowLayout;
    selectedActions->setLayout(selectedLayout);
    auto selectedPolicy = QSizePolicy(QSizePolicy::Preferred, QSizePolicy::Fixed);
    selectedPolicy.setHeightForWidth(true);
    selectedActions->setSizePolicy(selectedPolicy);
    for (auto* action : {startSelected, cancel, retry, remove, open, openFile}) selectedLayout->addWidget(action);
    layout->addWidget(selectedActions);
    auto* status = label({}, content, QStringLiteral("task_queue_status"));
    queueMessage(status, queue ? queue->lastError() : QStringLiteral("任务服务尚未就绪"));
    status->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
    layout->addWidget(status);

    const auto selectedIds = [table] {
        QStringList ids;
        if (!table->selectionModel()) return ids;
        for (const auto& index : table->selectionModel()->selectedRows(0)) {
            const int row = index.row();
            if (table->isRowHidden(row)) continue;
            if (auto* item = table->item(row, 0)) {
                const auto id = item->data(Qt::UserRole).toString();
                if (!id.isEmpty() && !ids.contains(id)) ids.push_back(id);
            }
        }
        return ids;
    };
    const auto selectedMatching = [=](auto predicate) {
        QStringList matches;
        if (!queue) return matches;
        for (const auto& id : selectedIds()) {
            const auto task = std::find_if(queue->tasks().cbegin(), queue->tasks().cend(),
                                           [&](const QueueTask& item) { return item.id == id; });
            if (task != queue->tasks().cend() && predicate(*task)) matches.push_back(id);
        }
        return matches;
    };
    const auto selectedOutput = [queue](const QStringList& ids) -> const QueueTask* {
        if (ids.size() != 1 || !queue) return nullptr;
        const auto task = std::find_if(queue->tasks().cbegin(), queue->tasks().cend(),
                                      [&](const QueueTask& item) { return item.id == ids.front(); });
        return task != queue->tasks().cend() && task->status == TaskStatus::completed ? &*task : nullptr;
    };
    const auto canStart = [queue](const QueueTask& task) { return queue->canStartTask(task); };
    const auto canCancel = [](const QueueTask& task) {
        return task.status == TaskStatus::pending || task.status == TaskStatus::running;
    };
    const auto canRetry = [](const QueueTask& task) {
        if (!task.executable || (task.status != TaskStatus::failed && task.status != TaskStatus::cancelled)) return false;
        const QFileInfo output(task.plan.outputPath);
        return !output.exists() && !output.isSymLink();
    };
    const auto canRemove = [](const QueueTask& task) { return !live(task.status); };
    const auto canClearAll = [queue, canRemove] {
        return queue && !queue->tasks().isEmpty() && !queue->isScheduling() && !queue->isPaused() &&
               queue->activeCount() == 0 && std::ranges::all_of(queue->tasks(), canRemove);
    };

    const auto updateSelection = [=] {
        const auto ids = selectedIds();
        const auto cancellable = selectedMatching(canCancel);
        const auto retryable = selectedMatching(canRetry);
        const auto removable = selectedMatching(canRemove);
        const auto* output = selectedOutput(ids);
        const int startCount = queue && !queue->isPaused() ? static_cast<int>(selectedMatching(canStart).size()) : 0;
        const int selectedCount = static_cast<int>(ids.size());
        details->setEnabled(selectedCount == 1);
        const int cancelCount = static_cast<int>(cancellable.size());
        const int retryCount = static_cast<int>(retryable.size());
        const int removeCount = static_cast<int>(removable.size());
        selectionSummary->setProperty("selectedCount", selectedCount);
        selectionSummary->setProperty("startCount", startCount);
        selectionSummary->setProperty("cancelCount", cancelCount);
        selectionSummary->setProperty("retryCount", retryCount);
        selectionSummary->setProperty("removeCount", removeCount);
        const auto setCountedAction = [](QPushButton* action, int count) {
            action->setProperty("eligibleCount", count);
        };
        setCountedAction(startSelected, startCount);
        startSelected->setEnabled(startCount > 0);
        startSelected->setVisible(startCount > 0);
        setCountedAction(cancel, cancelCount);
        setCountedAction(retry, retryCount);
        setCountedAction(remove, removeCount);
        cancel->setEnabled(!cancellable.isEmpty());
        cancel->setVisible(cancelCount > 0);
        retry->setVisible(retryCount > 0);
        remove->setVisible(removeCount > 0);
        open->setVisible(output != nullptr);
        openFile->setVisible(output && canOpenMedia(*output));
        selectionHeader->setVisible(selectedCount > 0);
        selectedActions->setVisible(selectedCount > 0);
        retry->setEnabled(!retryable.isEmpty());
        remove->setEnabled(!removable.isEmpty());
        open->setEnabled(output != nullptr);
        openFile->setEnabled(output && canOpenMedia(*output));
        page->retranslate();
    };
    const auto refresh = [=] {
        if (!queue) return;
        const auto preservedSelection = selectedIds();
        const auto* currentItem = table->item(table->currentRow(), 0);
        const auto currentId = currentItem ? currentItem->data(Qt::UserRole).toString() : QString();
        const QSignalBlocker blocked(table);
        table->clearSelection();
        table->selectionModel()->setCurrentIndex(QModelIndex(), QItemSelectionModel::NoUpdate);
        const auto query = search->text().trimmed();
        const int selectedStatus = statusFilter->currentData().toInt();
        const bool hasTasks = !queue->tasks().isEmpty();
        int row = 0;
        int pending = 0;
        int scheduled = 0;
        int paused = 0;
        int finishingSteps = 0;
        int visible = 0;
        QVector<int> resizedRows;
        const QSignalBlocker headerBlocked(table->horizontalHeader());
        table->setUpdatesEnabled(false);
        table->setRowCount(static_cast<int>(queue->tasks().size()));
        for (const auto& task : queue->tasks()) {
            const bool ready = task.status == TaskStatus::pending && task.executable && !queue->canStartTask(task);
            if (task.status == TaskStatus::pending) { if (ready) ++scheduled; else ++pending; }
            if (task.status == TaskStatus::running && queue->isPaused()) {
                if (task.activeStage == QStringLiteral("paused")) ++paused;
                else ++finishingSteps;
            }
            const auto rawStatus = taskStatusText(task.status);
            const auto displayedStage = ready ? QStringLiteral("scheduled") : task.activeStage;
            const auto stageLabel = ready ? taskStatusDisplay(rawStatus, displayedStage) : taskStageText(task.activeStage);
            const QString searchable = QStringList {task.id, task.plan.label, taskStatusKey(task.status), rawStatus,
                task.activeStage, task.plan.inputPath, task.plan.outputPath, task.error, stageLabel}.join(QLatin1Char(' '));
            const bool matchesStatus = selectedStatus < 0 || selectedStatus == static_cast<int>(task.status);
            const bool matchesQuery = query.isEmpty() || searchable.contains(query, Qt::CaseInsensitive);
            const bool matches = matchesStatus && matchesQuery;
            table->setRowHidden(row, !matches);
            if (matches) ++visible;
            bool rowChanged = false;
            const QStringList values {task.plan.label, taskStatusDisplay(rawStatus, displayedStage),
                QStringLiteral("%1 / %2").arg(task.completedSteps).arg(task.plan.steps.size()),
                QFileInfo(task.plan.outputPath).fileName()};
            for (int column = 0; column < values.size(); ++column) {
                auto* item = table->item(row, column);
                if (!item) { item = new QTableWidgetItem; table->setItem(row, column, item); }
                if (item->text() != values.at(column)) {
                    item->setText(values.at(column));
                    rowChanged = true;
                }
                item->setToolTip(column == 3 ? QDir::toNativeSeparators(task.plan.outputPath)
                    : column == 1 && !task.error.isEmpty() ? values.at(column) + QLatin1Char('\n') + task.error : values.at(column));
                if (column == 0) item->setData(Qt::UserRole, task.id);
                if (column == 2) item->setTextAlignment(Qt::AlignCenter);
            }
            if (rowChanged) resizedRows.append(row);
            auto* statusItem = table->item(row, 1);
            statusItem->setData(Qt::UserRole, rawStatus);
            statusItem->setData(Qt::UserRole + 1, displayedStage);
            statusItem->setData(Qt::UserRole + 2, task.error);
            if (matches && preservedSelection.contains(task.id))
                table->selectionModel()->select(table->model()->index(row, 0),
                    QItemSelectionModel::Select | QItemSelectionModel::Rows);
            if (matches && task.id == currentId)
                table->selectionModel()->setCurrentIndex(table->model()->index(row, 0), QItemSelectionModel::NoUpdate);
            ++row;
        }
        for (const int changedRow : resizedRows) table->resizeRowToContents(changedRow);
        table->setUpdatesEnabled(true);
        table->setVisible(visible > 0);
        emptyState->setVisible(visible == 0);
        empty->setVisible(visible == 0);
        artwork->setVisible(!hasTasks);
        hint->setVisible(!hasTasks);
        more->setEnabled(hasTasks);
        clear->setVisible(hasTasks);
        clearAll->setVisible(hasTasks);
        clearAll->setEnabled(canClearAll());
        stop->setVisible(hasTasks);
        pause->setVisible(queue->isScheduling() || queue->isPaused());
        start->setVisible(!queue->isPaused());

        const int taskCount = static_cast<int>(queue->tasks().size());
        summary->setProperty("taskCount", taskCount);
        summary->setProperty("visibleCount", visible);
        summary->setProperty("pendingCount", pending);
        summary->setProperty("scheduledCount", scheduled);
        summary->setProperty("activeCount", queue->activeCount());
        summary->setProperty("concurrencyLimit", queue->concurrencyLimit());
        summary->setProperty("paused", queue->isPaused());
        summary->setProperty("pausedCount", paused);
        summary->setProperty("finishingSteps", finishingSteps);
        clear->setEnabled(std::ranges::any_of(queue->tasks(), [](const auto& task) { return finished(task.status); }));
        start->setEnabled(queue->isPaused() || std::ranges::any_of(queue->tasks(), canStart));
        pause->setEnabled(queue->isScheduling() || queue->isPaused());
        if (pause->property("paused").toBool() != queue->isPaused()) {
            pause->setProperty("paused", queue->isPaused());
            pause->setIcon(theme::icon(queue->isPaused() ? theme::Icon::Play : theme::Icon::Pause));
        }
        stop->setEnabled(queue->activeCount() > 0 || ((queue->isScheduling() || queue->isPaused()) && pending > 0));
    };
    const auto confirm = [page](const QString& title, const QString& body) {
        QMessageBox box(QMessageBox::Question, title, body, QMessageBox::Yes | QMessageBox::Cancel, page);
        box.setDefaultButton(QMessageBox::Cancel);
        box.setEscapeButton(QMessageBox::Cancel);
        box.button(QMessageBox::Yes)->setText(queueUiText(QStringLiteral("确认"), QStringLiteral("Confirm")));
        box.button(QMessageBox::Cancel)->setText(queueUiText(QStringLiteral("取消"), QStringLiteral("Cancel")));
        return box.exec() == QMessageBox::Yes;
    };
    const auto reportBatch = [status](const QString& operation, int succeeded, int skipped, int failed, const QString& detail) {
        auto text = queueUiText(QStringLiteral("%1：成功 %2 项，跳过 %3 项，失败 %4 项。"),
                                QStringLiteral("%1: %2 succeeded, %3 skipped, %4 failed."))
            .arg(operation).arg(succeeded).arg(skipped).arg(failed);
        if (!detail.isEmpty()) text += QStringLiteral(" ") + detail;
        queueMessage(status, text);
    };

    QObject::connect(table, &QTableWidget::itemSelectionChanged, page, updateSelection);
    QObject::connect(search, &QLineEdit::textChanged, page, [=] { refresh(); updateSelection(); });
    QObject::connect(statusFilter, QOverload<int>::of(&QComboBox::currentIndexChanged), page, [=] { refresh(); updateSelection(); });
    if (queue) {
        QObject::connect(details, &QPushButton::clicked, queue, [=] {
            const auto ids = selectedIds();
            if (ids.size() == 1) page->inspect(queue, ids.first());
        });
        QObject::connect(table, &QTableWidget::cellActivated, queue, [=](int row, int) {
            if (table->isRowHidden(row)) return;
            if (const auto* item = table->item(row, 0)) page->inspect(queue, item->data(Qt::UserRole).toString());
        });
        QObject::connect(queue, &TaskQueue::tasksChanged, page, [=] { refresh(); updateSelection(); });
        QObject::connect(queue, &TaskQueue::settingsChanged, page, [=] { refresh(); updateSelection(); });
        QObject::connect(queue, &TaskQueue::message, status, [status](const QString& text) { queueMessage(status, text); });
        QObject::connect(queue, &QObject::destroyed, page, [=] { page->setEnabled(false); });
        QObject::connect(start, &QPushButton::clicked, queue, &TaskQueue::startAll);
        QObject::connect(pause, &QPushButton::clicked, queue, [queue] {
            if (queue->isPaused()) queue->resumeScheduling();
            else queue->pauseScheduling();
        });
        QObject::connect(startSelected, &QPushButton::clicked, page, [=] { queue->startTasks(selectedIds()); });
        QObject::connect(stop, &QAction::triggered, queue, &TaskQueue::stopAll);
        const auto clearTasks = [=](bool all) {
            if (all && !canClearAll()) return;
            // Confirm a snapshot of the queue, independent of table filters. Tasks
            // added while the dialog is open must not be part of this deletion.
            QStringList ids;
            for (const auto& task : queue->tasks()) if (all || finished(task.status)) ids.push_back(task.id);
            if (ids.isEmpty()) return;
            const auto question = all
                ? queueUiText(QStringLiteral("将移除全部 %1 项任务，包括尚未开始和被筛选隐藏的任务。源文件和输出文件会保留。此操作不可撤销，是否继续？"),
                              QStringLiteral("Remove all %1 tasks, including pending and filtered-out tasks? Source and output files will be kept. This cannot be undone."))
                : queueUiText(QStringLiteral("将移除 %1 项已结束任务，此操作不可撤销。是否继续？"),
                              QStringLiteral("Remove %1 finished tasks? This cannot be undone."));
            const auto operation = all ? queueUiText(QStringLiteral("清空队列"), QStringLiteral("Clear queue"))
                                       : queueUiText(QStringLiteral("清理已结束"), QStringLiteral("Clear finished"));
            const QPointer<TaskQueue> guard(queue);
            if (!confirm(operation, question.arg(ids.size())) || !guard) return;
            if (all && !canClearAll()) {
                queueMessage(status, queueUiText(QStringLiteral("队列状态已改变，未清空任务。"),
                                                 QStringLiteral("Queue state changed. No tasks were removed.")));
                return;
            }
            const auto result = queue->removeTasks(ids);
            reportBatch(operation, static_cast<int>(result.succeededIds.size()), static_cast<int>(result.skippedIds.size()),
                        static_cast<int>(result.failedIds.size()), result.error);
        };
        QObject::connect(clear, &QAction::triggered, page, [clearTasks] { clearTasks(false); });
        QObject::connect(clearAll, &QAction::triggered, page, [clearTasks] { clearTasks(true); });
        page->setupEnqueue(enqueue, queue, editor, status);

        QObject::connect(cancel, &QPushButton::clicked, page, [=] {
            const auto ids = selectedIds();
            const auto eligible = selectedMatching(canCancel);
            if (eligible.isEmpty()) return;
            const auto question = queueUiText(QStringLiteral("将请求取消 %1 项任务；其余所选项会跳过。是否继续？"),
                                              QStringLiteral("Cancel %1 eligible tasks? Other selected tasks will be skipped."))
                .arg(static_cast<int>(eligible.size()));
            if (!confirm(queueUiText(QStringLiteral("确认取消任务"), QStringLiteral("Confirm task cancellation")), question)) return;
            const auto result = queue->cancelTasks(ids);
            reportBatch(queueUiText(QStringLiteral("取消任务"), QStringLiteral("Cancel tasks")),
                        static_cast<int>(result.succeededIds.size()), static_cast<int>(result.skippedIds.size()),
                        static_cast<int>(result.failedIds.size()), result.error);
        });
        QObject::connect(retry, &QPushButton::clicked, page, [=] {
            const auto ids = selectedIds();
            const auto result = queue->retryTasks(ids);
            reportBatch(queueUiText(QStringLiteral("重试任务"), QStringLiteral("Retry tasks")),
                        static_cast<int>(result.succeededIds.size()), static_cast<int>(result.skippedIds.size()),
                        static_cast<int>(result.failedIds.size()), result.error);
        });
        QObject::connect(remove, &QPushButton::clicked, page, [=] {
            const auto ids = selectedIds();
            const auto eligible = selectedMatching(canRemove);
            if (eligible.isEmpty()) return;
            const auto question = queueUiText(QStringLiteral("将移除 %1 项未运行的任务；其余所选项会保留。此操作不可撤销。是否继续？"),
                                              QStringLiteral("Remove %1 non-running tasks? Other selected tasks will remain. This cannot be undone."))
                .arg(static_cast<int>(eligible.size()));
            if (!confirm(queueUiText(QStringLiteral("确认移除任务"), QStringLiteral("Confirm task removal")), question)) return;
            const auto result = queue->removeTasks(ids);
            reportBatch(queueUiText(QStringLiteral("移除任务"), QStringLiteral("Remove tasks")),
                        static_cast<int>(result.succeededIds.size()), static_cast<int>(result.skippedIds.size()),
                        static_cast<int>(result.failedIds.size()), result.error);
        });
        const auto openOutput = [=](bool folder) {
            const auto* task = selectedOutput(selectedIds());
            if (!task) return;
            const QFileInfo file(task->plan.outputPath);
            if (folder ? !file.absoluteDir().exists() : !canOpenMedia(*task)) {
                queueMessage(status, queueUiText(QStringLiteral("输出已不可用，请检查文件位置。"),
                                                 QStringLiteral("Output unavailable. Check the file location.")));
                updateSelection();
                return;
            }
            const auto path = folder ? file.absolutePath() : file.absoluteFilePath();
            if (!QDesktopServices::openUrl(QUrl::fromLocalFile(path)))
                queueMessage(status, queueUiText(QStringLiteral("无法打开输出，请检查系统默认应用。"),
                                                 QStringLiteral("Unable to open output. Check your default application.")));
        };
        QObject::connect(open, &QPushButton::clicked, page, [=] { openOutput(true); });
        QObject::connect(openFile, &QPushButton::clicked, page, [=] { openOutput(false); });
        refresh();
    } else {
        table->hide();
        selectionSummary->hide();
        details->hide();
        selectedActions->hide();
        summary->hide();
        clear->setVisible(false);
        clearAll->setVisible(false);
        stop->setVisible(false);
        page->setEnabled(false);
    }
    updateSelection();
    return page;
}
} // namespace ffmpegpp::app
