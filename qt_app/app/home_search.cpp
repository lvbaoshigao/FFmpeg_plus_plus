#include "home_search.h"

#include "general_settings.h"
#include "icons.h"
#include "motion.h"
#include "settings_search.h"
#include "workbench_pages.h"
#include <QApplication>
#include <QDir>
#include <QDialog>
#include <QDialogButtonBox>
#include <QTextBrowser>
#include <QVBoxLayout>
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
enum Kind { Command, File, Setting, Plugin, Resource, Empty };
struct SearchCommand {
    const char* name;
    const char* zh;
    const char* en;
    const char* usage;
    theme::Icon icon;
    bool plugin = false;
};
// Completion and help are generated from this list. Add new commands here.
const QList<SearchCommand>& commands() {
    static const QList<SearchCommand> values{
        {"help", "命令帮助与简易教程", "Command help and tutorial", "/help", theme::Icon::Info},
        {"settings", "查找设置并定位选项", "Find and locate a setting", "/settings [关键词]", theme::Icon::Settings},
        {"recent", "搜索最近打开的节点文件", "Find recent graph files", "/recent [文件名]", theme::Icon::Clock},
        {"config", "搜索节点文件与命名模板", "Find graph files and templates", "/config [名称]", theme::Icon::Node},
        {"task", "搜索任务列表中的媒体", "Find media tasks", "/task [名称]", theme::Icon::Projects},
        {"queue", "查找队列任务与状态", "Find queued tasks and their status", "/queue [名称或状态]", theme::Icon::Queue},
        {"log", "搜索本次运行的日志内容", "Search this session's log entries", "/log [关键词]", theme::Icon::Logs},
        {"plugin", "打开插件页或定位插件", "Open plugins or find an installed plugin", "/plugin [名称]", theme::Icon::Plugin, true},
        {"plugin search", "按名称搜索插件市场", "Search marketplace by plugin name", "/plugin search <名称>", theme::Icon::Search, true},
        {"plugin update", "检查插件更新", "Check for plugin updates", "/plugin update", theme::Icon::Refresh, true},
        {"home", "返回首页", "Open home", "/home", theme::Icon::Projects},
        {"editor", "打开节点编辑器", "Open node editor", "/editor", theme::Icon::Node},
        {"about", "打开版本信息与检查更新", "Open version information and updates", "/about", theme::Icon::Info},
    };
    return values;
}
QString commandDescription(const SearchCommand& command, bool english) {
    return QString::fromUtf8(english ? command.en : command.zh);
}
QString commandUsage(const SearchCommand& command, bool english) {
    if (!english) return QString::fromUtf8(command.usage);
    const auto name = QString::fromLatin1(command.name);
    if (name == "plugin search") return "/plugin search <name>";
    if (name == "help" || name == "home" || name == "editor" || name == "about" || name == "plugin update") return "/" + name;
    return "/" + name + " [query]";
}
enum Role { KindRole = Qt::UserRole, Payload, Hint, Query, Scope, Completion };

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

QString commandHelpHtml() {
    const bool en = applicationLanguage() == "en";
    QString html = en ? QStringLiteral("<h2>Find what you need</h2><p>Type / in the home search field to see commands. Use ↑ and ↓ to select, Tab to complete, Enter to open, and Esc to dismiss.</p><p>Words without / search files, templates, tasks, settings and session logs. Search results open their page without starting a task or applying a configuration.</p>") :
        QStringLiteral("<h2>从搜索开始</h2><p>在首页搜索框输入 / 展开命令列表。↑ 和 ↓ 选择，Tab 补全，回车打开，Esc 收起。</p><p>直接输入关键词可搜索文件、节点模板、任务、设置及本次运行的日志。打开结果会定位对应页面，不会启动任务或应用配置。</p>");
    for (const auto& entry : commands()) {
        if (entry.plugin && !pluginsEnabled()) continue;
        html += QStringLiteral("<p><b><code>%1</code></b><br>%2</p>").arg(commandUsage(entry,en).toHtmlEscaped(), commandDescription(entry,en).toHtmlEscaped());
    }
    html += en ? QStringLiteral("<p>Examples<br><code>/settings grid</code><br><code>/log TLS</code><br><code>/config H.264</code><br><code>/queue interview</code></p><p>Brackets indicate optional text. Plugin commands are available when experimental plugins are enabled. Marketplace names can be completed after a catalog is loaded. No name match is shown as an empty result.</p>") :
        QStringLiteral("<p>可以试试<br><code>/settings 网格</code><br><code>/log TLS</code><br><code>/config H.264</code><br><code>/queue 访谈</code></p><p>方括号表示可选关键词。启用实验性插件功能后可使用插件命令。读取插件市场列表后可补全市场内的名称，没有匹配名称时显示无结果。</p>");
    return html;
}

class ResultDelegate final : public QStyledItemDelegate {
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    QSize sizeHint(const QStyleOptionViewItem& option, const QModelIndex& index) const override {
        if (index.data(KindRole).toInt() != Setting && index.data(KindRole).toInt() != Resource) return QStyledItemDelegate::sizeHint(option, index);
        const auto* list = qobject_cast<QListWidget*>(parent());
        const int width = qMax(1, (list ? list->viewport()->width() : option.rect.width()) - 58);
        const int titleHeight = option.fontMetrics.boundingRect(QRect(0, 0, width, 100000),
            Qt::TextWordWrap | Qt::TextWrapAnywhere, index.data().toString()).height();
        return {0, titleHeight + option.fontMetrics.height() + 12};
    }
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
        if (index.data(KindRole).toInt() == Setting || index.data(KindRole).toInt() == Resource) {
            auto title = area.adjusted(0, 5, 0, -opt.fontMetrics.height() - 6);
            p->setFont(opt.font);
            p->setPen(selected ? opt.palette.link().color() : opt.palette.text().color());
            p->drawText(title, Qt::AlignLeading | Qt::AlignTop | Qt::TextWordWrap | Qt::TextWrapAnywhere, index.data().toString());
            p->setFont(small);
            p->setPen(opt.palette.color(QPalette::PlaceholderText));
            p->drawText(area.adjusted(0, area.height() - opt.fontMetrics.height() - 3, 0, 0),
                        Qt::AlignLeading | Qt::AlignVCenter, p->fontMetrics().elidedText(hint, Qt::ElideMiddle, area.width()));
            p->restore();
            return;
        }
        p->setFont(small);
        const int titleWidth = opt.fontMetrics.horizontalAdvance(index.data().toString());
        const int hintWidth = qMax(0, qMin(area.width()/2, area.width() - titleWidth - 10));
        const auto elided = p->fontMetrics().elidedText(hint, Qt::ElideLeft, hintWidth);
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
    setAccessibleName(QStringLiteral("搜索任务、节点配置、日志和设置"));
    setPlaceholderText(QStringLiteral("搜索任务、节点配置、日志和设置"));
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
    results_->resize(w, results_->height());
    int h = 14;
    for (int row = 0; row < qMin(results_->count(), 7); ++row) h += results_->sizeHintForRow(row);
    h = qMin(h, host->height() - start.y() - 12);
    results_->setGeometry(qBound(12, start.x() - w/2, host->width()-12-w), start.y(), w, h);
    results_->raise();
}

void HomeSearch::refresh() {
    if (!isVisible()) return;
    const bool en = applicationLanguage() == "en";
    const auto raw = text().normalized(QString::NormalizationForm_KC);
    const auto input = raw.simplified();
    results_->clear();
    // An empty focused field stays quiet. Only an explicit slash opens commands.
    if (input.isEmpty()) { results_->hide(); return; }
    const bool scoped = input.startsWith('/');
    auto command = scoped ? input.section(' ', 0, 0).mid(1).toLower() : QString();
    auto query = scoped ? input.section(' ', 1) : input;
    const bool hasArguments = scoped && (input.contains(' ') || (!raw.isEmpty() && raw.back().isSpace()));
    const auto matches = [](const QString& name, const QString& needle) {
        return orderedMatch(name, needle) || settingsSearchScore(name, needle) >= 0;
    };
    if (scoped && hasArguments && command != "plugin") {
        // Resolve a unique completed abbreviation or a small spelling mistake.
        QStringList candidates;
        for (const auto& entry : commands()) {
            const auto name = QString::fromLatin1(entry.name);
            if (!name.contains(' ') && (!entry.plugin || pluginsEnabled()) && matches(name, command)) candidates << name;
        }
        if (candidates.contains(command)) candidates = {command};
        if (candidates.size() == 1) command = candidates.first();
    }
    const int height = qMax(40, fontMetrics().height()+16);
    const auto add = [this,height](Kind kind, theme::Icon icon, const QString& label, const QString& hint,
                                   const QString& payload = {}, const QString& filter = {}, const QString& scope = {},
                                   const QString& completion = {}) {
        auto* item = new QListWidgetItem(theme::icon(icon), label, results_);
        if (kind != Setting && kind != Resource) item->setSizeHint({0, height});
        item->setData(KindRole, kind);
        item->setData(Hint, hint);
        item->setData(Payload, payload);
        item->setData(Query, filter);
        item->setData(Scope, scope);
        item->setData(Completion, completion);
        item->setData(Qt::AccessibleTextRole, label + QStringLiteral("  ") + hint);
        item->setToolTip(Qt::convertFromPlainText(label + QStringLiteral("\n") + hint));
        if (kind == Empty) item->setFlags(Qt::NoItemFlags);
    };
    if (scoped && !hasArguments) {
        for (const auto& entry : commands()) {
            const auto name = QString::fromLatin1(entry.name);
            if ((entry.plugin && !pluginsEnabled()) || !matches(name, command)) continue;
            add(Command, entry.icon, "/" + name, commandDescription(entry,en), name, {}, name, "/" + name + " ");
        }
    } else if (scoped && command == "plugin") {
        if (pluginsEnabled()) {
            const auto verb = query.section(' ', 0, 0).toLower();
            const bool search = verb == "search" && (query.contains(' ') || raw.back().isSpace());
            if (search) {
                const auto name = query.section(' ', 1).trimmed();
                if (!name.isEmpty()) add(Plugin, theme::Icon::Search,
                    en ? QStringLiteral("Search plugins for “%1”").arg(name) : QStringLiteral("搜索插件“%1”").arg(name),
                    en ? "Search names in the marketplace" : "在插件市场按名称查询", "search " + name, name, "plugin", "/plugin search " + name);
                else add(Empty, theme::Icon::Search, en ? "Enter a plugin name" : "请输入插件名称", {});
                if (contentSearch_ && !name.isEmpty()) for (const auto& hit : contentSearch_("plugin search", name))
                    add(Plugin, theme::Icon::Plugin, hit.title, hit.hint, hit.id, name, "plugin", "/plugin search " + hit.title);
            } else {
                if (query.isEmpty() || verb == "update")
                    add(Plugin, theme::Icon::Plugin, query.isEmpty() ? "/plugin" : "/plugin update",
                        query.isEmpty() ? (en ? "Open plugins" : "打开插件页") : (en ? "Check for updates" : "检查插件更新"), query);
                for (const auto& entry : commands()) {
                    const auto name = QString::fromLatin1(entry.name);
                    if (!name.startsWith("plugin ") || (!query.isEmpty() && !matches(name.mid(7), query)) || (name == "plugin update" && query == "update")) continue;
                    add(Command, entry.icon, "/" + name, commandDescription(entry,en), name, {}, name, "/" + name + " ");
                }
                if (!query.isEmpty() && verb != "update" && verb != "search") {
                    add(Plugin, theme::Icon::Plugin, "/plugin " + query, en ? "Find installed plugin" : "定位本地插件", query, query, "plugin", "/plugin " + query);
                }
            }
        }
    } else {
        if (scoped && query.isEmpty()) for (const auto& entry : commands()) {
            if (command != entry.name || (entry.plugin && !pluginsEnabled())) continue;
            add(Command, entry.icon, "/" + command, commandDescription(entry,en), command, {}, command, "/" + command + " ");
            break;
        }
        if (!scoped || command == "recent" || command == "config") {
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
                add(File, theme::Icon::Node, file.fileName(), QDir::toNativeSeparators(file.path()), path, query, "recent", "/recent " + file.fileName());
            }
        }
        if (!scoped || command == "settings") {
            for (const auto& hit : searchSettingsPanels(query))
                add(Setting, theme::Icon::Settings, hit.title, hit.section, hit.panelId, query, "settings", "/settings " + hit.title);
        }
        if (contentSearch_) for (const auto& hit : contentSearch_(command, query)) {
            const auto icon = hit.command == "log" ? theme::Icon::Logs : hit.command == "queue" ? theme::Icon::Queue :
                hit.command == "task" ? theme::Icon::Projects : hit.command == "plugin" ? theme::Icon::Plugin : theme::Icon::Node;
            add(Resource, icon, hit.title, hit.hint, hit.id, query, hit.command, "/" + hit.command + " " + hit.title);
        }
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
    // Enter submits the typed marketplace query. Tab completes its first known name.
    if (complete && results_->row(item) == 0 && item->data(Payload).toString().startsWith("search ") &&
        results_->count() > 1 && results_->item(1)->data(KindRole).toInt() == Plugin)
        item = results_->item(1);
    const auto kind = item->data(KindRole).toInt();
    const auto payload = item->data(Payload).toString();
    const auto scope = item->data(Scope).toString();
    const auto query = item->data(Query).toString();
    if (kind == Empty || ((kind == Plugin || scope.startsWith("plugin")) && !pluginsEnabled())) return;
    const auto completion = item->data(Completion).toString();
    const bool exactCommand = kind == Command && text().simplified().compare("/" + payload, Qt::CaseInsensitive) == 0;
    if (complete || (kind == Command && !exactCommand)) {
        if (!completion.isEmpty()) {
            setText(completion);
            for (int row=0; row<results_->count(); ++row)
                if (results_->item(row)->data(Payload).toString() == payload && results_->item(row)->data(KindRole).toInt() == kind)
                    results_->setCurrentRow(row);
        }
        return;
    }
    clearFocus();
    clear();
    if (kind == Command) {
        if (payload == "help") showHelp();
        else if (payload == "settings") emit settingRequested({}, {});
        else if (payload == "plugin" || payload == "plugin update") emit pluginRequested(payload.mid(7));
        else if (payload == "plugin search") { setFocus(); setText("/plugin search "); }
        else emit resourceRequested(payload, {}, {});
    } else if (kind == Plugin) emit pluginRequested(payload);
    else if (kind == File) emit fileRequested(payload);
    else if (kind == Setting) emit settingRequested(query, payload);
    else emit resourceRequested(scope, payload, query);
}

void HomeSearch::showHelp() {
    if (help_) { help_->show(); help_->raise(); help_->activateWindow(); return; }
    const bool en = applicationLanguage() == "en";
    auto* dialog = new QDialog(window());
    help_ = dialog;
    dialog->setObjectName("command_help_window");
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setWindowTitle(en ? "Search commands" : "搜索命令帮助");
    auto* layout = new QVBoxLayout(dialog);
    auto* body = new QTextBrowser(dialog);
    body->setObjectName("command_help_contents");
    body->setOpenExternalLinks(false);
    body->setHtml(commandHelpHtml());
    layout->addWidget(body);
    auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
    connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::close);
    layout->addWidget(buttons);
    dialog->resize(780, 580);
    dialog->show();
}

bool HomeSearch::eventFilter(QObject* watched, QEvent* event) {
    if (watched == qApp && event->type() == QEvent::DynamicPropertyChange && help_) {
        const auto property = static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName();
        if (property == general_settings::pluginsEnabledProperty || property == general_settings::languageProperty) {
            help_->setWindowTitle(applicationLanguage()=="en" ? "Search commands" : "搜索命令帮助");
            if (auto* body = help_->findChild<QTextBrowser*>("command_help_contents")) body->setHtml(commandHelpHtml());
        }
    }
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
    case QEvent::FocusIn: emit searchActivated(); refresh(); break;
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
