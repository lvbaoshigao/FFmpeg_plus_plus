#include "visual_crop.h"
#include "general_settings.h"
#include "runtime_settings.h"
#include <QDialog>
#include <QDialogButtonBox>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QImageReader>
#include <QLabel>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QProcess>
#include <QPushButton>
#include <QVBoxLayout>
#include <QtConcurrent/QtConcurrentRun>

namespace ffmpegpp::app {
namespace {
struct Preview { QImage image; QSize source; };
Preview frame(const QString& path, QSize source, const QString& ffmpeg) {
    const QFileInfo file(path);
    if (!file.isAbsolute() || !file.isFile()) return {};
    const QSize bounds(1440, 900);
    QImageReader reader(path);
    if (const auto size = reader.size(); !size.isEmpty()) {
        reader.setScaledSize(size.scaled(bounds, Qt::KeepAspectRatio));
        const auto image = reader.read();
        if (!image.isNull()) return {image, source.isEmpty() ? size : source};
    }
    if (ffmpeg.isEmpty() || source.isEmpty()) return {};
    QProcess decoder;
    decoder.setStandardInputFile(QProcess::nullDevice());
    decoder.setStandardErrorFile(QProcess::nullDevice());
    decoder.start(ffmpeg, {"-nostdin", "-v", "error", "-threads", "1", "-protocol_whitelist", "file,pipe",
        "-i", file.absoluteFilePath(), "-map", "0:v:0", "-an", "-frames:v", "1", "-vf",
        "scale=1440:900:force_original_aspect_ratio=decrease", "-threads", "1", "-c:v", "png", "-f", "image2pipe", "pipe:1"});
    if (!decoder.waitForFinished(10000)) { decoder.kill(); decoder.waitForFinished(1000); return {}; }
    if (decoder.exitStatus() != QProcess::NormalExit || decoder.exitCode()) return {};
    return {QImage::fromData(decoder.readAllStandardOutput(), "PNG"), source};
}
class CropView final : public QWidget {
public:
    using QWidget::QWidget;
    Preview preview;
    QRect area;
    QLabel* status = nullptr;
    void select(QRect value) {
        const QRect full(QPoint(), preview.source);
        area = full.contains(value) && !value.isEmpty() ? value : full;
        status->setText(QStringLiteral("X  %1     Y  %2        %3 × %4 px     /     %5 × %6 px")
            .arg(area.x()).arg(area.y()).arg(area.width()).arg(area.height()).arg(full.width()).arg(full.height()));
        update();
    }
private:
    QPoint origin;
    QRectF bounds() const {
        QRectF box(QPointF(), QSizeF(preview.source).scaled(size(), Qt::KeepAspectRatio));
        box.moveCenter(QRectF(rect()).center());
        return box;
    }
    QPoint pixel(QPointF pos) const {
        const auto box = bounds();
        return {qBound(0, qRound((pos.x()-box.left()) / box.width() * preview.source.width()), preview.source.width()),
                qBound(0, qRound((pos.y()-box.top()) / box.height() * preview.source.height()), preview.source.height())};
    }
    void mousePressEvent(QMouseEvent* event) override {
        if (event->button() == Qt::LeftButton && !preview.image.isNull()) origin = pixel(event->position());
    }
    void mouseMoveEvent(QMouseEvent* event) override {
        if (!(event->buttons() & Qt::LeftButton) || preview.image.isNull()) return;
        const auto end = pixel(event->position());
        const QRect next(qMin(origin.x(), end.x()), qMin(origin.y(), end.y()), qAbs(origin.x()-end.x()), qAbs(origin.y()-end.y()));
        if (!next.isEmpty()) select(next);
    }
    void paintEvent(QPaintEvent*) override {
        if (preview.image.isNull()) return;
        QPainter painter(this);
        painter.setRenderHints(QPainter::SmoothPixmapTransform | QPainter::Antialiasing);
        const auto box = bounds();
        painter.drawImage(box, preview.image);
        const auto sx = box.width()/preview.source.width(), sy = box.height()/preview.source.height();
        const QRectF selection(box.x()+area.x()*sx, box.y()+area.y()*sy, area.width()*sx, area.height()*sy);
        QPainterPath shade;
        shade.addRect(box); shade.addRect(selection);
        painter.fillPath(shade, QColor(0,0,0,159));
        painter.setPen(QPen(Qt::white, 2)); painter.drawRect(selection.adjusted(1,1,-1,-1));
        painter.setPen(QPen(QColor(255,255,255,145), 1));
        for (int i : {1,2}) {
            const auto x = selection.left()+i*selection.width()/3, y = selection.top()+i*selection.height()/3;
            painter.drawLine(QPointF(x,selection.top()),QPointF(x,selection.bottom()));
            painter.drawLine(QPointF(selection.left(),y),QPointF(selection.right(),y));
        }
    }
};
}
std::optional<QRect> selectCrop(QWidget* parent, const QString& path, QSize source, QRect initial) {
    const bool en = applicationLanguage() == "en";
    QDialog dialog(parent);
    dialog.setObjectName("visual_crop");
    dialog.setWindowTitle(en ? "Select area" : "框选区域");
    auto* layout = new QVBoxLayout(&dialog);
    layout->setContentsMargins(20,20,20,20); layout->setSpacing(14);
    auto* heading = new QLabel(en ? "Drag on the source frame to select a rectangle" : "在源画面上拖动，框选要保留的区域", &dialog);
    heading->setObjectName("panel_heading");
    layout->addWidget(heading);
    auto* view = new CropView(&dialog);
    view->setObjectName("crop_canvas");
    view->setCursor(Qt::CrossCursor);
    layout->addWidget(view, 1);
    view->status = new QLabel(en ? "Loading preview…" : "正在读取画面…", &dialog);
    view->status->setWordWrap(true);
    layout->addWidget(view->status);
    auto* buttons = new QDialogButtonBox(&dialog);
    auto* reset = buttons->addButton(en ? "Full frame" : "完整画面", QDialogButtonBox::ResetRole);
    auto* apply = buttons->addButton(en ? "Apply" : "应用", QDialogButtonBox::AcceptRole);
    apply->setProperty("role", "primary"); apply->setObjectName("crop_apply");
    apply->setEnabled(false); reset->setEnabled(false);
    buttons->addButton(en ? "Cancel" : "取消", QDialogButtonBox::RejectRole);
    layout->addWidget(buttons);
    QObject::connect(reset, &QPushButton::clicked, &dialog, [view] { view->select({}); });
    QObject::connect(buttons, &QDialogButtonBox::accepted, &dialog, &QDialog::accept);
    QObject::connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    QFutureWatcher<Preview> watcher;
    QObject::connect(&watcher, &QFutureWatcher<Preview>::finished, &dialog, [&] {
        view->preview = watcher.result();
        if (view->preview.image.isNull()) {
            view->status->setText(en ? "Preview unavailable. Bind a local source and check FFmpeg and source dimensions. You can also enter coordinates manually."
                : "无法读取画面，请确认已绑定本地素材、画面尺寸有效且 FFmpeg 可用。也可直接填写坐标。");
            return;
        }
        view->select(initial);
        apply->setEnabled(true); reset->setEnabled(true);
    });
    watcher.setFuture(QtConcurrent::run(frame, path, source, resolvedRuntimePaths(loadRuntimeSettings()).ffmpeg));
    dialog.resize(780, 580);
    if (dialog.exec() != QDialog::Accepted || !apply->isEnabled()) return {};
    return view->area;
}
}
