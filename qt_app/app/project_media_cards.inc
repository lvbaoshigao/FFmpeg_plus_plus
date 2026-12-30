// Included by project_media.cpp inside the private implementation namespace.
// A single delegate paints only visible cards. No child buttons, images or
// asynchronous requests are allocated for off-screen rows.
namespace media_cards {
constexpr int idRole = Qt::UserRole + 3;
constexpr int detailsRole = Qt::UserRole + 4;
constexpr int durationRole = Qt::UserRole + 5;
constexpr int thumbnailRole = Qt::UserRole + 6;
constexpr int configuredRole = Qt::UserRole + 7;

enum class Hit { None, Remove, Configure, Edit, More, Play };

QString durationText(const MediaRecord& record) {
    const auto value = record.metadata.value(QStringLiteral("duration")).toDouble();
    if (!std::isfinite(value) || value <= 0 || value > 1.e9) return {};
    const auto seconds = qRound64(value);
    const auto hours = seconds / 3600;
    return (hours ? QString::number(hours) + QLatin1Char(':') : QString{}) +
        QStringLiteral("%1:%2").arg(seconds / 60 % 60, 2, 10, QLatin1Char('0')).arg(seconds % 60, 2, 10, QLatin1Char('0'));
}

QString detailsText(const MediaRecord& record) {
    QStringList parts;
    const auto resolution = record.metadata.value(QStringLiteral("resolution")).toString();
    const auto codec = record.metadata.value(QStringLiteral("codec")).toString();
    if (!resolution.isEmpty()) parts << resolution;
    parts << (codec.isEmpty() ? QFileInfo(record.path).suffix() : codec).toUpper();
    if (record.size > 0) parts << QLocale().formattedDataSize(record.size, 1, QLocale::DataSizeSIFormat);
    return parts.join(QStringLiteral("  ·  "));
}

// Decode one local frame in a worker. Keep the thumbnail in memory and never
// open network inputs. A failed or timed-out decode falls back to a type icon.
QImage thumbnail(const QString& path, const QString& program, const std::shared_ptr<std::atomic_bool>& cancelled) {
    if (cancelled->load()) return {};
    const QSize bounds(192, 128);
    if (extensionKind(path) == QStringLiteral("image")) {
        QImageReader reader(path);
        const auto size = reader.size();
        if (size.isEmpty()) return {};
        // Decoders without scaled decoding may allocate the full source first.
        // Very large artwork uses the media-tool path below with a bounded frame.
        if (reader.supportsOption(QImageIOHandler::ScaledSize) || qint64(size.width()) * size.height() <= 16 * 1024 * 1024) {
            reader.setAutoTransform(true);
            reader.setScaledSize(size.scaled(bounds, Qt::KeepAspectRatio));
            return reader.read();
        }
    }
    if (program.isEmpty() || cancelled->load()) return {};
    QProcess ffmpeg;
    ffmpeg.setStandardInputFile(QProcess::nullDevice());
    ffmpeg.setStandardErrorFile(QProcess::nullDevice());
    ffmpeg.start(program, {"-nostdin", "-v", "error", "-threads", "1", "-protocol_whitelist", "file,pipe",
                           "-i", path, "-map", "0:v:0", "-an", "-frames:v", "1", "-vf",
                           "scale=192:128:force_original_aspect_ratio=decrease", "-threads", "1", "-c:v", "png",
                           "-f", "image2pipe", "pipe:1"});
    QElapsedTimer elapsed;
    elapsed.start();
    while (!ffmpeg.waitForFinished(100)) {
        if (cancelled->load() || elapsed.elapsed() >= 5000 || ffmpeg.state() == QProcess::NotRunning) {
            ffmpeg.kill();
            ffmpeg.waitForFinished(1000);
            return {};
        }
    }
    if (cancelled->load()) return {};
    return ffmpeg.exitStatus() == QProcess::NormalExit && ffmpeg.exitCode() == 0
        ? QImage::fromData(ffmpeg.readAllStandardOutput(), "PNG") : QImage{};
}

struct Layout {
    QRect card, artwork, remove, configure, edit, more, play;
    explicit Layout(const QRect& cell, bool split) {
        card = cell.adjusted(6, 6, -6, -6);
        artwork = QRect(card.left() + 14, card.top() + 14, 56, 42);
        remove = QRect(card.left() + 8, card.bottom() - 38, 32, 32);
        play = QRect(card.right() - 42, remove.top(), 34, 32);
        more = play.translated(-39, 0);
        configure = QRect(remove.right() + 4, remove.top(), more.left() - remove.right() - 8, 32);
        if (split) {
            const int half = std::min(88, (configure.width() - 12) / 2);
            configure.setWidth(half);
            edit = configure.translated(half + 12, 0);
        }
    }
    Hit hit(QPoint p) const {
        if (remove.contains(p)) return Hit::Remove;
        if (configure.contains(p)) return Hit::Configure;
        if (edit.contains(p)) return Hit::Edit;
        if (more.contains(p)) return Hit::More;
        if (play.contains(p)) return Hit::Play;
        return Hit::None;
    }
};

class Delegate final : public QStyledItemDelegate {
public:
    explicit Delegate(QListWidget* view) : QStyledItemDelegate(view), view_(view) {
        view->installEventFilter(this);
    }
    ~Delegate() override { if (cancelled_) cancelled_->store(true); }
    void releaseFrames() {
        if (cancelled_) cancelled_->store(true);
        frames_.clear();
        view_->setProperty("thumbnailCacheKiB", 0);
    }
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched == view_ && event->type() == QEvent::Hide) releaseFrames();
        return QStyledItemDelegate::eventFilter(watched, event);
    }
    bool selecting = false;
    QString confirming;
    Hit pressed = Hit::None;
    QString pressedId;
    bool hasQueue = false;
    bool hasManualEditor = false;
    Layout layoutFor(const QRect& cell, const QModelIndex& index) const {
        return Layout(cell, hasManualEditor && !selecting && confirming != index.data(idRole).toString() &&
                      index.data(project_media::stateRole).toString() == QStringLiteral("ready") &&
                      !index.data(configuredRole).toBool());
    }
    QSize sizeHint(const QStyleOptionViewItem&, const QModelIndex&) const override { return view_->gridSize(); }
    void paint(QPainter* p, const QStyleOptionViewItem& option, const QModelIndex& index) const override {
        using enum theme::Icon;
        const auto layout = layoutFor(option.rect, index);
        const auto& card = layout.card;
        const auto& image = layout.artwork;
        const auto palette = QApplication::palette();
        const auto text = palette.color(QPalette::Text);
        const auto muted = palette.color(QPalette::PlaceholderText);
        const auto accent = palette.color(QPalette::Link);
        const auto danger = palette.color(QPalette::Window).lightness() > 128 ? QColor("#b32639") : QColor("#ffb4ab");
        const bool focus = option.state.testFlag(QStyle::State_HasFocus);
        const bool checked = index.data(Qt::CheckStateRole).toInt() == Qt::Checked;
        const bool ready = index.data(project_media::stateRole).toString() == QStringLiteral("ready");
        const bool configured = index.data(configuredRole).toBool();
        const auto id = index.data(idRole).toString();
        const bool confirm = !confirming.isEmpty() && id == confirming;
        const auto cursor = view_->viewport()->mapFromGlobal(QCursor::pos());
        const auto hover = option.state.testFlag(QStyle::State_MouseOver);
        const auto active = hover ? layout.hit(cursor) : Hit::None;
        p->save();
        p->setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing | QPainter::SmoothPixmapTransform);
        const auto surface = QRectF(card).adjusted(1, 1, -1, -1);
        p->setPen(focus ? QPen(accent, 1.5) : QPen(Qt::NoPen));
        p->setBrush(palette.base());
        p->drawRoundedRect(surface, 18, 18);
        if (checked || hover) {
            auto tint = accent;
            tint.setAlpha((checked ? 32 : 0) + (hover ? 14 : 0));
            p->setPen(Qt::NoPen);
            p->setBrush(tint);
            p->drawRoundedRect(surface, 18, 18);
        }
        const auto thumbnailKey = index.data(thumbnailRole).toString();
        const auto* frame = frames_.object(thumbnailKey);
        p->setPen(Qt::NoPen);
        p->setBrush(palette.alternateBase());
        p->drawRoundedRect(image, 7, 7);
        if (frame && !frame->isNull()) {
            QPainterPath clip;
            clip.addRoundedRect(image, 7, 7);
            p->save();
            p->setClipPath(clip, Qt::IntersectClip);
            const QSizeF scaled = QSizeF(frame->size()).scaled(image.size(), Qt::KeepAspectRatioByExpanding);
            QRectF target(QPointF(), scaled);
            target.moveCenter(QRectF(image).center());
            p->drawImage(target, *frame);
            p->restore();
        } else {
            index.data(Qt::DecorationRole).value<QIcon>().paint(p, image.adjusted(15, 8, -15, -8));
            if (!frame && !thumbnailKey.isEmpty() && !decoding_) {
                fetchFrame(thumbnailKey, index.data(project_media::pathRole).toString());
            }
        }
        QFont small = option.font;
        if (small.pointSizeF() > 0) small.setPointSizeF(std::max(9., small.pointSizeF() - 1.5));
        p->setFont(small);
        p->setPen(muted);
        const int left = image.right() + 12, right = card.right() - 14;
        const auto duration = index.data(durationRole).toString();
        const auto durationWidth = duration.isEmpty() ? 0 : p->fontMetrics().horizontalAdvance(duration) + 10;
        const auto half = (layout.remove.top() - image.top() - 4) / 2;
        const QRect titleRow(left, image.top() - 2, std::max(0, right - left), half);
        const auto elide = [p](const QRect& r, const QString& value, Qt::TextElideMode mode) {
            p->drawText(r, Qt::AlignLeft | Qt::AlignVCenter, p->fontMetrics().elidedText(value, mode, r.width()));
        };
        p->drawText(titleRow, Qt::AlignRight | Qt::AlignVCenter, duration);
        if (index.data(project_media::stateRole).toString() == QStringLiteral("failed")) p->setPen(danger);
        elide(titleRow.translated(0, half), index.data(detailsRole).toString(), Qt::ElideRight);
        auto titleFont = option.font;
        titleFont.setWeight(QFont::DemiBold);
        p->setFont(titleFont);
        p->setPen(text);
        elide(titleRow.adjusted(0, 0, -durationWidth, 0), QFileInfo(index.data(project_media::pathRole).toString()).fileName(), Qt::ElideMiddle);
        p->setFont(small);
        if (selecting) {
            const auto box = layout.remove.adjusted(7, 7, -7, -7);
            p->setBrush(checked ? palette.highlight() : palette.base());
            p->setPen(QPen(checked ? palette.color(QPalette::Highlight) : muted, 1.4));
            p->drawEllipse(box);
            if (checked) theme::primaryIcon(Check).paint(p, box.adjusted(1, 1, -1, -1));
            p->setPen(checked ? accent : muted);
            p->drawText(layout.configure, Qt::AlignLeft | Qt::AlignVCenter,
                        projectMediaText(checked ? QStringLiteral("已选择") : QStringLiteral("选择")));
        } else {
            const auto feedback = [&](const QRect& bounds, Hit action, bool primary = false) {
                p->setPen(Qt::NoPen);
                if (primary) {
                    p->setBrush(palette.highlight());
                    p->drawRoundedRect(bounds, 16, 16);
                }
                const bool removing = action == Hit::Remove;
                if (active != action && !(removing && confirm)) return;
                auto color = primary ? palette.highlightedText().color() : removing ? danger : accent;
                color.setAlpha(pressed == action && id == pressedId ? 52 : 28);
                p->setBrush(color);
                p->drawRoundedRect(bounds, 16, 16);
            };
            const auto glyph = [&](const QRect& bounds, theme::Icon icon, Hit action, bool enabled, bool primary = false) {
                if (enabled) feedback(bounds, action, primary);
                const auto image = primary ? theme::primaryIcon(icon) : theme::icon(icon);
                const QRect rect(bounds.center() - QPoint(9, 9), QSize(20, 20));
                image.paint(p, rect, Qt::AlignCenter, enabled ? QIcon::Normal : QIcon::Disabled);
            };
            glyph(layout.remove, confirm ? Check : Trash, Hit::Remove, true);
            glyph(layout.more, More, Hit::More, true);
            glyph(layout.play, Play, Hit::Play, ready && hasQueue, ready && configured && hasQueue);
            if (ready || confirm) {
                feedback(layout.configure, Hit::Configure);
                p->setPen(confirm ? danger : active == Hit::Configure ? accent : muted);
                elide(layout.configure.adjusted(6, 0, -6, 0), projectMediaText(confirm ? QStringLiteral("再次点击确认移除") :
                    configured ? QStringLiteral("编辑节点") : layout.edit.isValid() ? QStringLiteral("节点文件…") :
                    QStringLiteral("应用节点文件…")), Qt::ElideRight);
                if (layout.edit.isValid()) {
                    feedback(layout.edit, Hit::Edit);
                    const auto center = layout.edit.topLeft() + QPoint(-6, 16);
                    p->setPen(palette.color(QPalette::Mid));
                    p->drawLine(center - QPoint(0, 6), center + QPoint(0, 6));
                    p->setPen(active == Hit::Edit ? accent : muted);
                    elide(layout.edit.adjusted(6, 0, -6, 0), applicationLanguage() == QStringLiteral("en") ? QStringLiteral("Edit") :
                          QStringLiteral("手动编辑"), Qt::ElideRight);
                }
            }
        }
        p->restore();
    }
private:
    void fetchFrame(const QString& key, const QString& path) const {
        if (!view_->isVisible()) return;
        decoding_ = true;
        cancelled_ = std::make_shared<std::atomic_bool>(false);
        const auto cancelled = cancelled_;
        auto* watcher = new QFutureWatcher<QImage>(view_);
        connect(watcher, &QFutureWatcher<QImage>::finished, this, [this, watcher, key, cancelled] {
            if (!cancelled->load() && view_->isVisible()) {
                auto image = watcher->result();
                const int cost = int(qMax<qint64>(1, (image.sizeInBytes() + 1023) / 1024));
                frames_.insert(key, new QImage(std::move(image)), cost);
                view_->setProperty("thumbnailCacheKiB", frames_.totalCost());
            }
            watcher->deleteLater();
            decoding_ = false;
            view_->viewport()->update();
        });
        watcher->setFuture(QtConcurrent::run(thumbnail, path, resolvedRuntimePaths(loadRuntimeSettings()).ffmpeg, cancelled));
    }
    QListWidget* view_;
    mutable QCache<QString, QImage> frames_{4096}; // KiB, bounded by decoded bytes.
    mutable std::shared_ptr<std::atomic_bool> cancelled_;
    mutable bool decoding_ = false;
};

class Grid final : public QListWidget {
public:
    explicit Grid(QWidget* parent) : QListWidget(parent), cards(new Delegate(this)) {
        setViewMode(QListView::IconMode);
        setMovement(QListView::Static);
        setResizeMode(QListView::Adjust);
        setUniformItemSizes(true);
        setVerticalScrollMode(QListView::ScrollPerPixel);
        setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        setSelectionMode(QAbstractItemView::ExtendedSelection);
        setEditTriggers(QAbstractItemView::NoEditTriggers);
        setMouseTracking(true);
        setItemDelegate(cards);
        setMinimumHeight(145);
        updateCellSize();
    }
    Delegate* const cards;
    std::function<void(QString, Hit, QPoint)> onAction;
protected:
    void resizeEvent(QResizeEvent* e) override {
        QListWidget::resizeEvent(e);
        updateCellSize();
    }
    void changeEvent(QEvent* e) override {
        QListWidget::changeEvent(e);
        if (e->type() == QEvent::StyleChange || e->type() == QEvent::FontChange) updateCellSize();
    }
    void mousePressEvent(QMouseEvent* event) override {
        const auto point = event->position().toPoint();
        const auto index = indexAt(point);
        cards->pressed = Hit::None;
        if (event->button() == Qt::LeftButton && index.isValid() && !cards->selecting) {
            cards->pressed = cards->layoutFor(visualRect(index), index).hit(point);
            if (cards->pressed != Hit::None) {
                cards->pressedId = index.data(idRole).toString();
                setCurrentIndex(index);
                viewport()->update(visualRect(index));
                return;
            }
        }
        QListWidget::mousePressEvent(event);
    }
    void mouseDoubleClickEvent(QMouseEvent* event) override {
        const auto point = event->position().toPoint();
        const auto index = indexAt(point);
        if (cards->selecting || (index.isValid() && cards->layoutFor(visualRect(index), index).hit(point) != Hit::None))
            mousePressEvent(event);
        else QListWidget::mouseDoubleClickEvent(event);
    }
    void mouseReleaseEvent(QMouseEvent* event) override {
        const auto hit = std::exchange(cards->pressed, Hit::None);
        if (hit == Hit::None) { QListWidget::mouseReleaseEvent(event); return; }
        viewport()->update(visualRect(currentIndex()));
        const auto point = event->position().toPoint();
        const auto index = indexAt(point);
        if (event->button() == Qt::LeftButton && index.isValid() && index.data(idRole).toString() == cards->pressedId &&
            hit == cards->layoutFor(visualRect(index), index).hit(point) && onAction) {
            onAction(cards->pressedId, hit, event->globalPosition().toPoint());
        }
    }
    void mouseMoveEvent(QMouseEvent* event) override {
        const auto point = event->position().toPoint();
        const auto index = indexAt(point);
        if (index.isValid()) viewport()->update(visualRect(index));
        viewport()->setCursor(index.isValid() && (cards->selecting || cards->layoutFor(visualRect(index), index).hit(point) != Hit::None)
                              ? Qt::PointingHandCursor : Qt::ArrowCursor);
        if (cards->pressed == Hit::None) QListWidget::mouseMoveEvent(event);
    }
    void contextMenuEvent(QContextMenuEvent* event) override {
        if (cards->selecting || !onAction) return;
        const auto index = event->reason() == QContextMenuEvent::Keyboard ? currentIndex() : indexAt(event->pos());
        if (!index.isValid()) return;
        setCurrentIndex(index);
        onAction(index.data(idRole).toString(), Hit::More, event->reason() == QContextMenuEvent::Keyboard
                 ? viewport()->mapToGlobal(visualRect(index).center()) : event->globalPos());
    }
    bool viewportEvent(QEvent* e) override {
        if (e->type() == QEvent::ToolTip && !cards->selecting) {
            auto* event = static_cast<QHelpEvent*>(e);
            const auto index = indexAt(event->pos());
            if (index.isValid()) {
                QString label;
                switch (cards->layoutFor(visualRect(index), index).hit(event->pos())) {
                case Hit::Remove: label = index.data(idRole).toString() == cards->confirming
                    ? QStringLiteral("再次点击确认移除") : QStringLiteral("移除记录"); break;
                case Hit::Configure: label = index.data(configuredRole).toBool()
                    ? QStringLiteral("编辑节点") : QStringLiteral("应用节点文件…"); break;
                case Hit::Edit: label = QStringLiteral("手动编辑"); break;
                case Hit::Play: label = QStringLiteral("开始任务"); break;
                case Hit::More: label = QStringLiteral("更多操作"); break;
                default: break;
                }
                if (!label.isEmpty()) { QToolTip::showText(event->globalPos(), projectMediaText(label), viewport()); return true; }
            }
        }
        return QListWidget::viewportEvent(e);
    }
private:
    void updateCellSize() {
        // IconMode asks for the scrollbar's styled extent, including its margins,
        // before it knows if the scrollbar will be visible. Match that reservation.
        const auto* bar = verticalScrollBar();
        const bool reserve = verticalScrollBarPolicy() == Qt::ScrollBarAsNeeded &&
            !style()->pixelMetric(QStyle::PM_ScrollView_ScrollBarOverlap, nullptr, bar);
        const int extent = reserve ? style()->pixelMetric(QStyle::PM_ScrollBarExtent, nullptr, bar) : 0;
        // A cell exactly on the right edge wraps to the next row.
        const int width = std::max(1, std::min(viewport()->width(), maximumViewportSize().width() - extent) - 1);
        const int columns = std::max(1, width / std::max(286, fontMetrics().height() * 14));
        const QSize size(width / columns, std::max(118, fontMetrics().height() * 2 + 80));
        if (size != gridSize()) setGridSize(size);
    }
};
} // namespace media_cards
