#include "home_search.h"

#include "general_settings.h"
#include "icons.h"
#include "motion.h"
#include "settings_search.h"
#include "workbench_pages.h"
#include <QApplication>
#include <QDir>
#include <QDynamicPropertyChangeEvent>
#include <QFileInfo>
#include <QKeyEvent>
#include <QListWidget>
#include <QPainter>
#include <QStyledItemDelegate>
#include <QTextDocument>
#include <algorithm>

namespace ffmpegpp::app {
namespace {
enum Kind { Command, File, Setting, Plugin, Empty };
enum Role { KindRole = Qt::UserRole, Payload, Hint, Query };

// Match initials and skipped characters while ranking full words above them.
bool orderedMatch(QStringView name, QStringView query) {
    qsizetype next = 0;
    for (const QChar c : query) {
        if (c.isSpace()) continue;
        next = name.indexOf(c, next, Qt::CaseInsensitive);
        if (next < 0) return false;
        ++next;
    }
    return true;
}

class ResultDelegate final : public QStyledItemDelegate {
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    void paint(QPainter* p, const QStyleOptionViewItem& opt, const QModelIndex& index) const override {
        p->save();
        p->setRenderHint(QPainter::Antialiasing);
        const auto row = opt.rect.adjusted(1, 1, -1, -1);
        const bool selected = opt.state.testFlag(QStyle::State_Selected);
        const bool hovered = opt.state.testFlag(QStyle::State_MouseOver) && opt.state.testFlag(QStyle::State_Enabled);
        if (selected || hovered) {
            p->setPen(Qt::NoPen);
            auto fill = opt.palette.link().color();
            fill.setAlpha((selected ? 32 : 0) + (hovered ? 18 : 0));
            p->setBrush(fill);
            p->drawRoundedRect(row, 13, 13);
        }
        index.data(Qt::DecorationRole).value<QIcon>().paint(p, QRect(row.left()+12, row.center().y()-8, 18, 18));
        auto area = row.adjusted(42, 0, -14, 0);
        const auto hint = index.data(Hint).toString();
        auto small = opt.font;
        small.setPointSizeF(qMax(9., small.pointSizeF()-1));
        p->setFont(small);
        const auto elided = p->fontMetrics().elidedText(hint, Qt::ElideLeft, area.width()/2);
        p->setPen(QApplication::palette().color(QPalette::PlaceholderText));
        p->drawText(area, Qt::AlignRight | Qt::AlignVCenter, elided);
        area.setRight(area.right() - p->fontMetrics().horizontalAdvance(elided) - 10);
        p->setFont(opt.font);
        p->setPen(selected ? opt.palette.link().color() : opt.palette.text().color());
        p->drawText(area, Qt::AlignLeft | Qt::AlignVCenter,
                    opt.fontMetrics.elidedText(index.data().toString(), Qt::ElideMiddle, area.width()));
        p->restore();
    }
};
} // namespace

HomeSearch::HomeSearch(QWidget* bar) : QLineEdit(bar), results_(new QListWidget(bar->window())) {
    setObjectName("home_search");
    setAccessibleName(QStringLiteral("搜索文件、设置和插件"));
    setPlaceholderText(QStringLiteral("搜索文件、设置和插件"));
    setToolTip(QStringLiteral("输入 / 查看命令，按 Tab 补全"));
    setMaxLength(256);
    setClearButtonEnabled(true);
    addAction(theme::icon(theme::Icon::Search), QLineEdit::LeadingPosition);
    results_->setObjectName("home_search_results");
    results_->setAccessibleName(QStringLiteral("搜索结果"));
    results_->setItemDelegate(new ResultDelegate(results_));
    results_->setMouseTracking(true);
    results_->setFocusPolicy(Qt::NoFocus);
    results_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    results_->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    results_->hide();
    connect(this, &QLineEdit::textChanged, this, [this] { if (hasFocus()) refresh(); });
    connect(results_, &QListWidget::itemClicked, this, [this](QListWidgetItem* item) { activateResult(item, false); });
    qApp->installEventFilter(this);
}

void HomeSearch::positionResults() {
    auto* host = window();
    const auto start = mapTo(host, QPoint(width()/2, height()+8));
    const int w = qMin(host->width()-24, qMax(width(), 390));
    const int h = qMin(results_->count(), 7) * results_->sizeHintForRow(0) + 14;
    results_->setGeometry(qBound(12, start.x() - w/2, host->width()-12-w), start.y(), w, h);
    results_->raise();
}

void HomeSearch::refresh() {
    if (!isVisible()) return;
    const bool en = applicationLanguage() == "en";
    const auto raw = text().normalized(QString::NormalizationForm_KC);
    QString query = raw.simplified();
    const bool scoped = query.startsWith('/');
    const auto command = scoped ? query.section(' ', 0, 0).mid(1).toLower() : QString();
    if (scoped) query = query.section(' ', 1);
    const bool completing = scoped && query.isEmpty() && !raw.back().isSpace();
    const auto matches = [&command](const QString& name) {
        return orderedMatch(name, command) || settingsSearchScore(name, command) > 0;
    };
    const bool settings = matches(QStringLiteral("settings"));
    const bool recent = matches(QStringLiteral("recent"));
    const int height = qMax(40, fontMetrics().height()+16);
    results_->clear();
    const auto add = [this,height](Kind kind, theme::Icon icon, const QString& label, const QString& hint,
                                   const QString& payload = {}, const QString& filter = {}) {
        auto* item = new QListWidgetItem(theme::icon(icon), label, results_);
        item->setSizeHint({0, height});
        item->setData(KindRole, kind);
        item->setData(Hint, hint);
        item->setData(Payload, payload);
        item->setData(Query, filter);
        item->setData(Qt::AccessibleTextRole, label + QStringLiteral("  ") + hint);
        if (kind == File) item->setToolTip(Qt::convertFromPlainText(QDir::toNativeSeparators(payload)));
        if (kind == Empty) item->setFlags(Qt::NoItemFlags);
    };
    if (command != "plugin" && (completing || raw.trimmed().isEmpty())) {
        if (settings) add(Command, theme::Icon::Settings, "/settings", en ? "Settings   Tab" : QStringLiteral("设置项   Tab"));
        if (recent) add(Command, theme::Icon::Clock, "/recent", en ? "Recent files   Tab" : QStringLiteral("最近文件   Tab"));
    }
    if (pluginsEnabled() && command == "plugin") {
        add(Plugin, theme::Icon::Plugin, query.isEmpty() ? "/plugin" : "/plugin " + query,
            query.isEmpty() ? (en ? "Open plugins" : "打开插件页") : query.compare("update", Qt::CaseInsensitive) == 0 ?
                (en ? "Check for updates" : "检查插件更新") : (en ? "Find plugin" : "定位插件"), query);
        if (query.isEmpty()) add(Plugin, theme::Icon::Refresh, "/plugin update", en ? "Check for updates" : "检查插件更新", "update");
    } else if (pluginsEnabled() && (raw.trimmed().isEmpty() || (completing && matches("plugin")))) {
        add(Command, theme::Icon::Plugin, "/plugin", en ? "Plugins   Tab" : "插件   Tab");
    }
    if (!completing && recent && command != "plugin") {
        QList<QPair<int, QString>> files;
        for (const auto& path : recentGraphPaths()) {
            const auto name = QFileInfo(path).fileName();
            int rank = query.isEmpty() ? 0 : settingsSearchScore(name, query);
            if (rank < 0 && orderedMatch(name, query)) rank = 12;
            if (rank < 0 && path.contains(query, Qt::CaseInsensitive)) rank = 8;
            if (rank >= 0) files.append({rank, path});
        }
        std::stable_sort(files.begin(), files.end(), [](const auto& a, const auto& b) { return a.first > b.first; });
        for (const auto& [score, path] : files) {
            const QFileInfo file(path);
            add(File, theme::Icon::Node, file.fileName(), QDir::toNativeSeparators(file.path()), path);
        }
    }
    if (command != "plugin" && !completing && settings && (scoped || !query.isEmpty())) {
        for (const auto& hit : searchSettingsPanels(query))
            add(Setting, theme::Icon::Settings, hit.title, hit.section, hit.panelId, query);
    }
    if (!results_->count()) add(Empty, theme::Icon::Search, en ? "No matching results" : QStringLiteral("没有匹配的结果"), {});
    else results_->setCurrentRow(0);
    results_->scrollToTop();
    positionResults();
    const bool opening = !results_->isVisible();
    results_->show();
    if (opening) theme::reveal(results_);
}

void HomeSearch::activateResult(QListWidgetItem* item, bool complete) {
    if (!item) return;
    const auto kind = item->data(KindRole).toInt();
    if (kind == Empty || ((kind == Plugin || item->text() == "/plugin") && !pluginsEnabled())) return;
    if (kind == Command || complete) {
        const auto prefix = kind == File ? "/recent " : kind == Setting ? "/settings " : "";
        const auto value = prefix + item->text() + (kind == Command || (kind == Plugin && item->text() == "/plugin") ? QStringLiteral(" ") : QString());
        setText(value);
        return;
    }
    const auto payload = item->data(Payload).toString();
    const auto query = item->data(Query).toString();
    clearFocus();
    clear();
    if (kind == Plugin) emit pluginRequested(payload);
    else if (kind == File) emit fileRequested(payload);
    else emit settingRequested(query, payload);
}

bool HomeSearch::eventFilter(QObject* watched, QEvent* event) {
    if (watched == qApp && event->type() == QEvent::DynamicPropertyChange &&
        static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == general_settings::pluginsEnabledProperty && results_->isVisible()) refresh();
    if (event->type() == QEvent::MouseButtonPress && isVisible() && results_->isVisible()) {
        auto* widget = qobject_cast<QWidget*>(watched);
        if (widget && widget != this && !isAncestorOf(widget) && widget != results_ && !results_->isAncestorOf(widget))
            results_->hide();
    }
    return false;
}

bool HomeSearch::event(QEvent* event) {
    if (event->type() == QEvent::KeyPress) {
        const auto* key = static_cast<QKeyEvent*>(event);
        if (key->key() == Qt::Key_Escape) {
            clearFocus();
            clear();
            return true;
        }
        if (results_->isVisible() && key->modifiers() == Qt::NoModifier) {
            if (key->key() == Qt::Key_Tab && results_->currentItem() && !text().isEmpty()) {
                activateResult(results_->currentItem(), true);
                return true;
            }
            if (key->key() == Qt::Key_Return || key->key() == Qt::Key_Enter) {
                activateResult(results_->currentItem(), false);
                return true;
            }
            if (key->key() == Qt::Key_Down || key->key() == Qt::Key_Up) {
                const int step = key->key() == Qt::Key_Down ? 1 : -1;
                results_->setCurrentRow((results_->currentRow()+step+results_->count()) % results_->count());
                return true;
            }
        }
    }
    const bool handled = QLineEdit::event(event);
    switch (event->type()) {
    case QEvent::FocusIn:
    case QEvent::MouseButtonPress: refresh(); break;
    case QEvent::FocusOut:
    case QEvent::Hide: results_->hide(); break;
    case QEvent::Move:
    case QEvent::Resize: if (results_->isVisible()) positionResults(); break;
    default: break;
    }
    return handled;
}
} // namespace ffmpegpp::app
