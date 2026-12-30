#include <QCoreApplication>
#include "task_queue_worker.h"
#include "task_image_filters.h"
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QSaveFile>
#include <QScopeGuard>
#include <QTemporaryDir>
#include <QThreadPool>
#include <QUuid>
#include <chrono>
#include <limits>
#include <stdexcept>
#include <string_view>

namespace ffmpegpp::app::task_detail {
namespace {
using Json = model::Json;
using namespace std::chrono_literals;
struct Cancelled {};
void check(const std::shared_ptr<RunState>& state) { if (state->cancelled.load()) throw Cancelled{}; }
bool success(const Json& j) { return j.is_object() && j.contains("success") && j["success"].is_boolean() && j["success"].get<bool>(); }
QString errorText(const Json& j) { const auto i = j.find("error"); return i != j.end() && i->is_string() ? QString::fromStdString(i->get<std::string>()) : QCoreApplication::translate("FppUi", "后端没有返回有效结果"); }
} // namespace

bool taskInputMediaTypeMatches(const TaskPlan& plan, const Json& probe) {
    // Older display-only plans may not carry a source media type. Their graph
    // was already validated at admission, so only enforce the check when the
    // saved graph contains an explicit type.
    const auto graph = model::PipelineGraph::fromJson(plan.sourceGraph);
    const auto source = std::ranges::find_if(graph.nodes, [](const auto& node) {
        return node.type == model::PipelineStepType::start && !node.isGate();
    });
    if (source == graph.nodes.end() || !source->params.is_object()) return true;
    const auto expected = source->params.find("file_media_type");
    if (expected == source->params.end() || !expected->is_string() || expected->get_ref<const std::string&>().empty()) return true;
    const auto data = probe.is_object() ? probe.find("data") : probe.end();
    if (data == probe.end() || !data->is_object()) return false;
    const auto actual = data->find("media_type");
    return actual != data->end() && actual->is_string() && actual->get_ref<const std::string&>() == expected->get_ref<const std::string&>();
}

namespace {
QString string(const Json& j, const char* key) { return QString::fromStdString(j.at(key).get<std::string>()); }
void replacePaths(TaskStep& step, const QString& temp, const QString& final, const QString& staging) {
    // Only the primary input and output can contain placeholders. Leave overlay
    // and subtitle filenames (and all other options) exactly as supplied.
    for (const auto* key : {"input", "output"}) {
        auto path = string(step.params, key);
        if (key == std::string_view("output") && path == final) path = staging;
        else if (path.startsWith(QStringLiteral("{task_temp}/"))) path.replace(0,11,temp);
        step.params[key] = path.toStdString();
    }
}
int imageDimension(const Json& data, const char* key) {
    const auto it = data.find(key);
    if (it == data.end() || !it->is_number_integer() || *it <= 0 || *it > std::numeric_limits<int>::max())
        throw std::runtime_error(QCoreApplication::translate("FppUi", "无法读取缩放前的图片尺寸").toStdString());
    return it->get<int>();
}
QStringList imageArguments(const TaskStep& step, const Json& metadata) {
    const auto& p = step.params;
    const auto input = string(p, "input"), output = string(p, "output");
    QStringList args;
    if (step.action == "_image_filter") {
        const auto type = model::pipelineTypeFromName(p.at("operation").get<std::string>());
        if (!type) throw std::runtime_error(QCoreApplication::translate("FppUi", "无法识别图片处理步骤").toStdString());
        const auto filter = imageFilter(*type, p.at("options"),
            metadata.is_null() ? 0 : imageDimension(metadata, "width"),
            metadata.is_null() ? 0 : imageDimension(metadata, "height"));
        args = {"-hide_banner", "-nostdin", "-y", "-i", input, "-vf", filter, "-frames:v", "1"};
    } else {
        // The stored argv is verified against the graph at load time. Resolve
        // its two path slots only after the task has private directories.
        for (const auto& a : p.at("args")) args << QString::fromStdString(a.get<std::string>());
        if (args.size() < 6 || args.at(3) != "-i") throw std::runtime_error(QCoreApplication::translate("FppUi", "图片步骤参数无效").toStdString());
        args[4] = input;
        args.removeLast();
    }
    const auto still = [](const QString& path) {
        static const QStringList extensions {"png", "jpg", "jpeg", "bmp", "webp", "tif", "tiff"};
        return extensions.contains(QFileInfo(path).suffix(), Qt::CaseInsensitive);
    };
    // A literal percent in a filename must never select a numbered sequence.
    if (input.contains('%') && still(input)) args = args.mid(0,3) + QStringList{"-f", "image2", "-pattern_type", "none"} + args.mid(3);
    args << "-threads:v" << "1";
    if (still(output)) args << "-f" << "image2" << "-update" << "1";
    args << output;
    return args;
}
struct Directories {
    QTemporaryDir temp;
    QTemporaryDir output;
    Directories(const QString& tempRoot, const QString& outputRoot)
        : temp(QDir(tempRoot).filePath(QStringLiteral("ffmpegpp-task-XXXXXX"))),
          output(QDir(outputRoot).filePath(QStringLiteral(".ffmpegpp-task-XXXXXX"))) {}
    void retain() { temp.setAutoRemove(false); output.setAutoRemove(false); }
};
void copyFile(const QString& input, const QString& output, const std::shared_ptr<RunState>& state) {
    QFile source(input); QSaveFile destination(output);
    if (!source.open(QIODevice::ReadOnly)) throw std::runtime_error(source.errorString().toStdString());
    if (!destination.open(QIODevice::WriteOnly)) throw std::runtime_error(destination.errorString().toStdString());
    while (!source.atEnd()) {
        check(state); const auto bytes = source.read(1024*1024);
        if (bytes.isEmpty() && source.error() != QFile::NoError) throw std::runtime_error(source.errorString().toStdString());
        if (destination.write(bytes) != bytes.size()) throw std::runtime_error(destination.errorString().toStdString());
    }
    check(state); if (!destination.commit()) throw std::runtime_error(destination.errorString().toStdString());
}
void runLocal(const QString& program, const QStringList& args, const std::shared_ptr<RunState>& state) {
    check(state); QProcess process; process.setProgram(program); process.setArguments(args);
    process.setProcessChannelMode(QProcess::MergedChannels); process.start();
    if (!process.waitForStarted(5000)) throw std::runtime_error((QCoreApplication::translate("FppUi", "无法启动 FFmpeg：")+process.errorString()).toStdString());
    QByteArray diagnostics; QElapsedTimer elapsed; elapsed.start(); bool terminating = false; qint64 stoppedAt = 0;
    while (process.state() != QProcess::NotRunning) {
        process.waitForFinished(40); diagnostics += process.readAll(); diagnostics = diagnostics.right(32768);
        if (state->cancelled.load() && !terminating) { process.terminate(); terminating = true; stoppedAt = elapsed.elapsed(); }
        if (terminating && elapsed.elapsed()-stoppedAt >= 1000) process.kill();
        if (elapsed.elapsed() >= 24*60*60*1000LL) { process.kill(); process.waitForFinished(3000); throw std::runtime_error(QCoreApplication::translate("FppUi", "FFmpeg 超过 24 小时任务时限").toStdString()); }
    }
    diagnostics += process.readAll(); check(state);
    if (process.exitStatus() != QProcess::NormalExit || process.exitCode() != 0)
        throw std::runtime_error((QCoreApplication::translate("FppUi", "FFmpeg 失败（%1）：%2").arg(process.exitCode()).arg(QString::fromUtf8(diagnostics.right(12000)))).toStdString());
}
} // namespace

QThreadPool& workerPool() {
    static const auto pool = [] {
        auto workers = std::make_unique<QThreadPool>();
        // Scheduling enforces each queue's limit; never resize the global pool.
        workers->setMaxThreadCount(8);
        return workers;
    }();
    return *pool;
}

void RunState::cancel() noexcept {
    cancelled.store(true);
    {
        const std::scoped_lock lock(mutex);
        if (context) context->cancel();
    }
    resumed_.notify_one();
}
void RunState::setPaused(bool paused) {
    {
        const std::scoped_lock lock(mutex);
        paused_ = paused;
    }
    if (!paused) resumed_.notify_one();
}
std::shared_ptr<RuntimeRequestContext> RunState::beginStep(const QString& id, const QString& action) {
    std::unique_lock lock(mutex);
    if (paused_ && !cancelled.load()) {
        context.reset();
        requestId.clear();
        stage = QStringLiteral("paused");
        // Keep the task's private directories alive, but let other queues use
        // our pool slot while waiting. Cancellation also wakes this worker.
        auto& pool = workerPool();
        pool.releaseThread();
        const auto reclaim = qScopeGuard([&pool] { pool.reserveThread(); });
        resumed_.wait(lock, [this] { return !paused_ || cancelled.load(); });
    }
    if (cancelled.load()) throw Cancelled{};
    requestId = id;
    stage = action;
    context = std::make_shared<RuntimeRequestContext>(RuntimeRequestContext::Clock::now() + 24h);
    return context;
}

RunResult executeTask(const TaskPlan& plan, const QString& id, const std::shared_ptr<backend::CAbiBackend>& backend,
                      const std::shared_ptr<RunState>& state) {
    try {
        check(state);
        if (!backend) throw std::runtime_error(QCoreApplication::translate("FppUi", "当前没有可用的共享原生后端").toStdString());
        const QFileInfo input(plan.inputPath), output(plan.outputPath);
        if (!input.exists() || !input.isFile()) throw std::runtime_error(QCoreApplication::translate("FppUi", "源文件不存在或不是文件").toStdString());
        if (QFileInfo::exists(plan.outputPath) || output.isSymLink()) throw std::runtime_error(QCoreApplication::translate("FppUi", "输出路径已被占用，请重新入队以选择新路径").toStdString());
        if (!QDir().mkpath(output.absolutePath())) throw std::runtime_error(QCoreApplication::translate("FppUi", "无法创建输出目录").toStdString());
        const auto paths = resolvedRuntimePaths(plan.runtime);
        if (!QDir().mkpath(paths.tempDirectory)) throw std::runtime_error(QCoreApplication::translate("FppUi", "无法创建中间文件目录").toStdString());
        Directories directories(paths.tempDirectory,output.absolutePath());
        if (!directories.temp.isValid() || !directories.output.isValid()) throw std::runtime_error(QCoreApplication::translate("FppUi", "无法创建任务独占临时目录").toStdString());
        const auto staged = QDir(directories.output.path()).filePath(QStringLiteral("result.")+output.suffix());
        // Each request gets a fresh deadline after any pause between steps.
        const auto probeContext = state->beginStep(id + QStringLiteral("-probe"), QStringLiteral("probe_source"));
        auto probe = requestRuntimeAction(backend,plan.runtime,"probe",{{"filepath",plan.inputPath.toStdString()}},24h,probeContext,(id+"-probe").toStdString());
        if (!probe.value("runtime_terminal",true)) { directories.retain(); return {TaskStatus::failed,errorText(probe)+QCoreApplication::translate("FppUi", "；后端终态不确定，保留临时文件，恢复后端后才能继续"),0,false}; }
        check(state); if (!success(probe)) throw std::runtime_error(errorText(probe).toStdString());
        if (!taskInputMediaTypeMatches(plan, probe))
            throw std::runtime_error(QCoreApplication::translate("FppUi", "源文件媒体类型与已保存方案不匹配，请重新探测并入队").toStdString());
        for (qsizetype index=0; index<plan.steps.size(); ++index) {
            check(state); auto step = plan.steps[index]; replacePaths(step,directories.temp.path(),plan.outputPath,staged);
            const auto requestId = id+QStringLiteral("-%1-").arg(index)+QUuid::createUuid().toString(QUuid::WithoutBraces);
            const bool sizeNeeded = step.action == "_image_filter" && step.params.at("operation") == "imageScale" &&
                                    step.params.at("options").at("scale_mode") == "absolute";
            const bool durationNeeded = step.params.contains("auto_video_fade_out") || step.params.contains("auto_audio_fade_out");
            Json data;
            if (sizeNeeded && index == 0) data = probe.at("data");
            else if (sizeNeeded || durationNeeded) {
                const auto probeId = requestId + (sizeNeeded ? "-size" : "-duration");
                const auto context = state->beginStep(probeId, sizeNeeded ? "probe_image" : "probe_duration");
                const auto result = requestRuntimeAction(backend,plan.runtime,"probe",{{"filepath",step.params.at("input")}},24h,context,probeId.toStdString());
                if (!result.value("runtime_terminal",true)) { directories.retain(); return {TaskStatus::failed,errorText(result),0,false}; }
                check(state); if (!success(result)) throw std::runtime_error(errorText(result).toStdString());
                data = result.value("data",Json::object());
            }
            if (durationNeeded) {
                double duration = 0; const auto value = data.find("duration");
                if (value != data.end()) { if (value->is_number()) duration = value->get<double>();
                    else if (value->is_string()) duration = QString::fromStdString(value->get<std::string>()).toDouble(); }
                for (const auto* key : {"auto_video_fade_out","auto_audio_fade_out"}) {
                    const auto fade = step.params.find(key); if (fade == step.params.end()) continue;
                    const auto amount = fade->at("duration").get<double>(); auto start = fade->at("start").get<double>();
                    if (start <= 0) { if (!(duration>0)) throw std::runtime_error(QCoreApplication::translate("FppUi", "媒体时长不可用，无法定位淡出").toStdString()); start = std::max(0.,duration-amount); }
                    auto& filters = step.params["options"][std::string(key)=="auto_audio_fade_out" ? "af_filters" : "vf_filters"];
                    if (!filters.is_array()) filters = Json::array();
                    filters.push_back((QString(std::string(key)=="auto_audio_fade_out" ? "afade=t=out:st=" : "fade=t=out:st=")+QString::number(start,'g',12)+":d="+QString::number(amount,'g',12)).toStdString());
                    step.params.erase(key);
                }
            }
            const auto context = state->beginStep(requestId, step.action);
            if (step.action == "_file_copy") copyFile(string(step.params,"input"),string(step.params,"output"),state);
            else if (step.action == "_ffmpeg" || step.action == "_image_filter") {
                runLocal(paths.ffmpeg,imageArguments(step,data),state);
            } else {
                const auto response = requestRuntimeAction(backend,plan.runtime,step.action.toStdString(),step.params,24h,context,requestId.toStdString());
                if (!response.value("runtime_terminal",true)) { directories.retain(); return {TaskStatus::failed,errorText(response)+QCoreApplication::translate("FppUi", "；后端终态不确定，保留临时文件，恢复后端后才能继续"),0,false}; }
                check(state); if (!success(response)) throw std::runtime_error(errorText(response).toStdString());
            }
            check(state);
            const QFileInfo produced(string(step.params,"output"));
            if (!produced.isFile() || produced.size() <= 0) throw std::runtime_error(QCoreApplication::translate("FppUi", "处理步骤没有生成非空输出文件").toStdString());
            state->completed.store(static_cast<int>(index+1));
        }
        check(state);
        { const std::scoped_lock lock(state->mutex); state->stage = QStringLiteral("publish_output"); }
        const QFileInfo produced(staged); if (!produced.isFile() || produced.size()<=0) throw std::runtime_error(QCoreApplication::translate("FppUi", "任务没有生成非空输出文件").toStdString());
        // Qt rename refuses an occupied destination. Never silently replace the
        // source or another application's output created since enqueue.
        if (!QFile::rename(staged,plan.outputPath)) throw std::runtime_error(QCoreApplication::translate("FppUi", "无法发布输出（目标已存在或目录不可写）").toStdString());
        return {TaskStatus::completed,{},QFileInfo(plan.outputPath).size(),true};
    } catch (const Cancelled&) { return {TaskStatus::cancelled,QStringLiteral("任务已取消"),0,true}; }
      catch (const std::exception& e) { return {state->cancelled.load() ? TaskStatus::cancelled : TaskStatus::failed,QString::fromUtf8(e.what()),0,true}; }
}
} // namespace ffmpegpp::app::task_detail
