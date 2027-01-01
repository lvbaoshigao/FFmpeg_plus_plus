#include "main_window.h"
#include "editor_window.h"
#include "theme.h"
#include "motion.h"
#include "general_settings.h"
#include "editor_workspace.h"
#include "canvas_view.h"
#include <QLabel>
#include <QToolBar>
#include <QToolButton>
#include <QLineEdit>
#include <QPushButton>
#include <QStatusBar>
#include <QScrollBar>
#include <QAction>
#include <QCheckBox>
#include <QCoreApplication>
#include <QDir>
#include <QDockWidget>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QListWidget>
#include <QMenu>
#include <QMenuBar>
#include <QProcess>
#include <QProcessEnvironment>
#include <QStackedWidget>
#include <QSettings>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimer>
#include <QPointer>
#include <QtTest>
#include <utility>
namespace {
double nonUniformPixelRatio(const QImage& image) {
    if (image.isNull() || image.width() <= 0 || image.height() <= 0) return 0.0;
    const QColor reference = image.pixelColor(0, image.height() / 2); qsizetype changed = 0;
    const qsizetype total = static_cast<qsizetype>(image.width()) * image.height();
    for (int y = 0; y < image.height(); ++y) for (int x = 0; x < image.width(); ++x)
        if (image.pixelColor(x, y) != reference) ++changed;
    return static_cast<double>(changed) / static_cast<double>(total);
}
QListWidgetItem* itemForRoute(QListWidget* navigation, int route) {
    for (int row = 0; row < navigation->count(); ++row) { auto* item = navigation->item(row); if (item->data(Qt::UserRole) == QVariant(route)) return item; }
    return nullptr;
}
}
class ShellMainWindowTest final : public QObject {
    Q_OBJECT
    QTemporaryDir settingsDirectory_;
private slots:
    void initTestCase() {
        QVERIFY(settingsDirectory_.isValid());
        ffmpegpp::theme::applyDark(*qApp);
        QCoreApplication::setOrganizationName(QStringLiteral("ffmpegpp-shell-tests"));
        QStandardPaths::setTestModeEnabled(true);
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat,QSettings::UserScope,settingsDirectory_.path());
        QSettings::setPath(QSettings::IniFormat,QSettings::SystemScope,settingsDirectory_.filePath("system"));
    }
    void init() { QSettings settings; settings.clear(); settings.sync(); QCOMPARE(settings.status(),QSettings::NoError); }
    void captionTextSharesACentreAndSingleActionButtonsAreRound() {
        QSettings().setValue("ui/reducedMotion", true);
        const auto originalFont = qApp->font();
        const auto restore = qScopeGuard([&] {
            qApp->setFont(originalFont);
            ffmpegpp::app::applyApplicationLanguage("zh");
        });
        for (const auto& language : {QStringLiteral("zh"), QStringLiteral("en")}) {
            QVERIFY(ffmpegpp::app::applyApplicationLanguage(language));
            for (const int points : {11, 18}) {
                auto font = originalFont;
                font.setPointSize(points);
                qApp->setFont(font);
                ffmpegpp::app::MainWindow window;
                window.resize(1180, 700);
                window.show();
                QCoreApplication::processEvents();
                auto* bar = window.menuBar();
                const int centre = bar->rect().center().y();
                for (auto* action : bar->actions()) {
                    if (!action->isVisible()) continue;
                    const auto area = bar->actionGeometry(action);
                    QVERIFY2(bar->rect().contains(area),
                        qPrintable(QStringLiteral("%1 %2pt action=%3 bar=(%4,%5 %6x%7) action=(%8,%9 %10x%11) font=%12 style=%13")
                            .arg(language).arg(points).arg(action->text())
                            .arg(bar->rect().x()).arg(bar->rect().y()).arg(bar->rect().width()).arg(bar->rect().height())
                            .arg(area.x()).arg(area.y()).arg(area.width()).arg(area.height())
                            .arg(bar->fontMetrics().height()).arg(bar->styleSheet())));
                    QVERIFY2(qAbs(area.center().y() - centre) <= 2, qPrintable(action->text()));
                    QVERIFY(area.height() >= bar->fontMetrics().height());
                }
                for (auto corner : {Qt::TopLeftCorner, Qt::TopRightCorner}) {
                    auto* group = bar->cornerWidget(corner);
                    QVERIFY(group);
                    QCOMPARE(group->height(), bar->height());
                    for (auto* button : group->findChildren<QToolButton*>())
                        QVERIFY(qAbs(button->mapTo(bar, button->rect().center()).y() - centre) <= 1);
                }
                for (const auto* id : {"shell_back", "window_settings"}) {
                    auto* button = bar->findChild<QToolButton*>(id);
                    QVERIFY(button);
                    QCOMPARE(button->width(), button->height());
                }
                window.navigateTo(0);
                auto* add = window.findChild<QPushButton*>("project_media_add");
                QVERIFY(add);
                QCOMPARE(add->width(), add->height());
                window.navigateTo(2);
                QCoreApplication::processEvents();
                auto* logs = window.findChild<QToolButton*>("status_logs");
                QVERIFY(logs && logs->isVisible());
                QVERIFY(logs->font().pointSizeF() <= 9.1);
                QVERIFY2(logs->height() <= qMax(logs->fontMetrics().height(), logs->iconSize().height()) + 8,
                         qPrintable(QStringLiteral("button %1 hint %2 font %3 icon %4 bar %5 style %6")
                             .arg(logs->height()).arg(logs->sizeHint().height()).arg(logs->fontMetrics().height())
                             .arg(logs->iconSize().height()).arg(window.statusBar()->height()).arg(logs->styleSheet())));
                const auto directory = qEnvironmentVariable("FFMPEGPP_UI_CAPTURE_DIR");
                if (!directory.isEmpty()) {
                    QDir().mkpath(directory);
                    QVERIFY(window.grab().save(QDir(directory).filePath(
                        QStringLiteral("qt-caption-%1-%2.png").arg(language).arg(points))));
                }
                QVERIFY2(window.statusBar()->height() <= logs->height() + 6,
                         qPrintable(QStringLiteral("bar %1 button %2").arg(window.statusBar()->height()).arg(logs->height())));
            }
        }
    }
    void shell_menu_labels() {
        const auto originalFont = qApp->font();
        const auto restore = qScopeGuard([&] {
            qApp->setFont(originalFont);
            ffmpegpp::app::applyApplicationLanguage("zh");
        });
        for (const auto& language : {QStringLiteral("zh"), QStringLiteral("en")}) {
            QVERIFY(ffmpegpp::app::applyApplicationLanguage(language));
            for (const int points : {11, 18}) {
                auto font = originalFont;
                font.setPointSize(points);
                qApp->setFont(font);
                ffmpegpp::app::MainWindow window;
                window.show();
                auto* task = window.findChild<QAction*>("shell_new_task");
                QVERIFY(task);
                QCOMPARE(task->text(), language == "en" ? QStringLiteral("Task") : QStringLiteral("任务"));
                for (auto* menu : window.findChildren<QMenu*>()) {
                    if (menu->actions().isEmpty()) continue;
                    menu->popup({30, 30});
                    QTRY_VERIFY(menu->isVisible());
                    QTRY_VERIFY(!menu->graphicsEffect());
                    for (auto* action : menu->actions()) {
                        if (!action->isVisible() || action->isSeparator()) continue;
                        // Paths can be shortened explicitly. Command labels must fit
                        // with their icon, shortcut and submenu arrow at every scale.
                        if (!action->data().toString().isEmpty()) continue;
                        auto text = action->text();
                        QVERIFY2(!text.endsWith(QChar(0x2026)) && !text.endsWith("..."), qPrintable(text));
                        text.remove('&');
                        const QFontMetrics metrics(action->font().resolve(menu->font()));
                        int width = metrics.horizontalAdvance(text) + 44;
                        if (!action->icon().isNull() || action->isCheckable()) width += 20;
                        if (!action->shortcut().isEmpty())
                            width += metrics.horizontalAdvance(action->shortcut().toString(QKeySequence::NativeText)) + 20;
                        QVERIFY2(menu->actionGeometry(action).width() >= width,
                            qPrintable(QStringLiteral("%1 requires %2, has %3").arg(text).arg(width).arg(menu->actionGeometry(action).width())));
                    }
                    if (menu->objectName() == "shell_menu_new") {
                        const auto directory = qEnvironmentVariable("FFMPEGPP_T3_ARTIFACTS");
                        if (!directory.isEmpty()) {
                            QVERIFY(QDir().mkpath(directory));
                            QVERIFY(menu->grab().save(directory + QStringLiteral("/new-menu-%1-%2.png").arg(language).arg(points)));
                        }
                    }
                    menu->hide();
                }
            }
        }
    }
    void shell_navigation_routes() {
        ffmpegpp::app::MainWindow window;
        window.show();
        QCoreApplication::processEvents();
        auto* navigation = window.findChild<QListWidget*>("main_navigation");
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        auto* editorWindow = window.editorWindow();
        QVERIFY(navigation && router && editorWindow);
        QVERIFY(!navigation->currentItem() && navigation->selectedItems().isEmpty());
        QVERIFY(!navigation->isVisible());
        QCOMPARE(router->currentIndex(), 7);
        QCOMPARE(router->currentWidget()->objectName(), QStringLiteral("home_page"));
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++"));
        QVERIFY(window.menuBar()->isVisible());
        int visibleMenus = 0;
        for (auto* action : window.menuBar()->actions()) if (action->isVisible()) ++visibleMenus;
        QCOMPARE(visibleMenus, 4);
        QVERIFY(editorWindow->isWindow());
        QVERIFY(!editorWindow->isVisible());
        auto* tasks = window.findChild<QPushButton*>("home_tasks");
        auto* sidebar = window.findChild<QAction*>("shell_show_sidebar");
        QVERIFY(tasks && tasks->isVisible() && sidebar && !sidebar->isChecked());
        QTest::mouseClick(tasks, Qt::LeftButton);
        QCOMPARE(router->currentIndex(), 0);
        QVERIFY(!navigation->isVisible());
        sidebar->trigger();
        QTRY_VERIFY(navigation->isVisible());
        struct Route { int index; QString title; QString page; };
        const QList<Route> routes{
            {0, QStringLiteral("任务"), "project_media_page"},
            {4, QStringLiteral("节点编辑器"), "route_editor"},
            {1, QStringLiteral("队列"), "task_queue_page"},
            {2, QStringLiteral("配置库"), "configuration_page"},
            {6, QStringLiteral("日志"), "log_page"},
            {5, QStringLiteral("插件"), "extension_page"},
        };
        for (bool plugins : {false, true, false}) {
            window.setPluginsEnabled(plugins);
            QCOMPARE(navigation->count(), plugins ? 6 : 5);
            QVERIFY(!itemForRoute(navigation, 3));
            QVERIFY(!itemForRoute(navigation, 7));
            for (const auto& route : routes) {
                if (route.index == 5 && !plugins) continue;
                auto* item = itemForRoute(navigation, route.index);
                QVERIFY(item);
                QCOMPARE(item->data(Qt::AccessibleTextRole).toString(), route.title);
                navigation->scrollToItem(item);
                const auto point = navigation->visualItemRect(item).center();
                QVERIFY(navigation->viewport()->rect().contains(point));
                QTest::mouseClick(navigation->viewport(), Qt::LeftButton, Qt::NoModifier, point);
                QCoreApplication::processEvents();
                QCOMPARE(router->currentIndex(), route.index);
                QCOMPARE(navigation->currentItem(), item);
                QCOMPARE(navigation->selectedItems(), QList<QListWidgetItem*>{item});
                QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - ") + route.title);
                auto* page = window.findChild<QWidget*>(route.page);
                QVERIFY2(page && page->isVisible(), qPrintable(route.page));
                QCOMPARE(window.statusBar()->isVisible(), route.index != 0 && route.index != 1 && route.index != 5);
                auto* back = window.findChild<QToolButton*>("shell_back");
                QVERIFY(back && back->isVisible() && back->isEnabled());
                if (route.index == 4) {
                    QVERIFY(editorWindow->isVisible());
                    QCOMPARE(window.editor()->canvas()->window(), static_cast<QWidget*>(editorWindow));
                }
            }
        }
    }
    void inactivePagesAreReclaimedWithoutDiscardingDrafts() {
        ffmpegpp::app::MainWindow window;
        window.show();
        QVERIFY(window.findChild<QWidget*>("quick_mode_placeholder"));
        QVERIFY(!window.findChild<QWidget*>("quick_mode_page"));
        auto* timer = window.findChild<QTimer*>("inactive_page_cleanup");
        QVERIFY(timer && timer->isSingleShot());
        const auto reclaim = [&] {
            QVERIFY(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
            QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        };
        window.navigateTo(2);
        QPointer<QWidget> presets = window.findChild<QWidget*>("configuration_page");
        QVERIFY(presets);
        presets->setProperty("settingsPendingChanges", true);
        window.navigateTo(7);
        reclaim();
        QVERIFY(presets);
        presets->setProperty("settingsPendingChanges", false);
        reclaim();
        QVERIFY(!presets);
        window.openSettingsWindow();
        QPointer<QWidget> settings = window.findChild<QWidget*>("settings_window");
        auto* body = settings->findChild<QWidget*>("settings_page");
        body->setProperty("settingsPendingChanges", true);
        settings->hide();
        reclaim();
        QVERIFY(settings);
        body->setProperty("settingsPendingChanges", false);
        const auto credentialsIdle = [&] {
            for (const auto* child : settings->findChildren<QWidget*>())
                if (child->property("aiCredentialBusy").toBool()) return false;
            return true;
        };
        QTRY_VERIFY(credentialsIdle());
        reclaim();
        QVERIFY(!settings);
        qsizetype baseline = 0;
        for (int repeat = 0; repeat < 16; ++repeat) {
            window.navigateTo(2);
            QPointer<QWidget> page = window.findChild<QWidget*>("configuration_page");
            QVERIFY(page);
            window.navigateTo(7);
            reclaim();
            QVERIFY(!page);
            if (repeat == 2) baseline = window.findChildren<QWidget*>().size();
            if (repeat > 2) QVERIFY(window.findChildren<QWidget*>().size() <= baseline + 2);
        }
        qInfo() << "Repeated page lifecycle passed with" << window.findChildren<QWidget*>().size() << "resident widgets";
    }

    void shell_motion() {
        using ffmpegpp::theme::Motion;
        const auto restore = qScopeGuard([] { qApp->setProperty("ffmpegppReducedMotion", false); });
        QSettings().setValue("ui/showSidebar", true);
        ffmpegpp::app::MainWindow window;
        window.resize(1100, 720);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        auto* card = window.findChild<QPushButton*>("home_tasks");
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        auto* pane = window.findChild<QWidget*>("navigation_pane");
        auto* collapse = window.findChild<QPushButton*>("navigation_collapse_button");
        QVERIFY(card && router && pane && collapse);
        QTest::mousePress(card, Qt::LeftButton);
        auto* press = card->findChild<Motion*>("card_press");
        QVERIFY(press && press->state() == Motion::Running);
        const auto before = card->grab().toImage();
        press->setCurrentTime(press->duration() / 3);
        QVERIFY(card->grab().toImage() != before);
        QTest::mouseRelease(card, Qt::LeftButton);
        QCOMPARE(router->currentIndex(), 0);
        auto* entrance = router->findChild<Motion*>("entrance", Qt::FindDirectChildrenOnly);
        QVERIFY(entrance && router->graphicsEffect());
        entrance->setCurrentTime(entrance->duration() / 4);
        const auto middle = window.grab().toImage();
        QCOMPARE(middle.pixelColor(middle.rect().center()).alpha(), 255);
        QCOMPARE(middle.pixelColor(middle.width() / 2, qRound(44 * middle.devicePixelRatio())).alpha(), 255);
        QTRY_VERIFY(!router->graphicsEffect());
        QVERIFY(window.grab().toImage() != middle);

        const auto expanded = pane->width();
        collapse->click();
        auto* width = pane->findChild<Motion*>("sidebar_width");
        QVERIFY(width && width->state() == Motion::Running);
        width->setCurrentTime(width->duration() / 3);
        const auto during = pane->width();
        QVERIFY(during > 72 && during < expanded);
        collapse->click();
        QCOMPARE(pane->width(), during);
        QVERIFY(collapse->parentWidget()->minimumWidth() >= expanded);
        QTRY_COMPARE(pane->width(), expanded);
        window.navigateTo(2);
        window.navigateTo(1);
        QCOMPARE(router->currentIndex(), 1);
        QVERIFY(router->graphicsEffect());
        collapse->click();
        qApp->setProperty("ffmpegppReducedMotion", true);
        QVERIFY(!router->graphicsEffect());
        QCOMPARE(pane->width(), 72);
        collapse->click();
        QCOMPARE(pane->width(), expanded);
        window.navigateTo(7);
        QVERIFY(!router->graphicsEffect());
        QCOMPARE(router->currentWidget()->objectName(), QStringLiteral("home_page"));
        auto* close = window.menuBar()->findChild<QToolButton*>("window_close");
        QVERIFY(close);
        const auto point = close->mapTo(&window, QPoint(close->width() - 1, close->height() / 2));
        QTest::mouseMove(window.windowHandle(), point);
        QTRY_VERIFY(close->underMouse());
        const auto hovered = window.grab().toImage();
        const auto edge = hovered.pixelColor(hovered.width() - 1, qRound(point.y() * hovered.devicePixelRatio()));
        QVERIFY(edge.red() > edge.green() + 100 && edge.alpha() == 255);
    }
    void shell_window_controls() {
        ffmpegpp::app::MainWindow window;
        window.resize(760, 500);
        window.show();
        window.activateWindow();
        QCoreApplication::processEvents();
        auto* bar = window.menuBar();
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        QVERIFY(router && bar->isVisible() && !bar->isNativeMenuBar());
        QVERIFY(window.windowFlags().testFlag(Qt::FramelessWindowHint));
        const auto checkFrame = [](QMainWindow* owner, bool rounded) {
            QCoreApplication::processEvents();
            auto* close = owner->menuBar()->findChild<QToolButton*>("window_close");
            QVERIFY(close);
            const QPoint edge = close->mapTo(owner, QPoint(close->width() - 1, close->height() / 2));
            QCOMPARE(edge.x(), owner->width() - 1);
            QCOMPARE(owner->childAt(edge), close);
            QCOMPARE(owner->childAt(close->mapTo(owner, QPoint{close->width() - 10, 5})), close);
            QCOMPARE(owner->childAt(close->mapTo(owner, QPoint{close->width() / 2, 1})), close);
            if (!rounded) QCOMPARE(owner->childAt(owner->rect().topRight()), close);
            const auto image = owner->grab().toImage();
            const auto r = image.rect();
            for (const auto& corner : {r.topLeft(), r.topRight(), r.bottomLeft(), r.bottomRight()}) {
                QVERIFY2(image.pixelColor(corner).alpha() == (rounded ? 0 : 255),
                         qPrintable(QStringLiteral("%1 at %2,%3 alpha %4").arg(owner->objectName()).arg(corner.x()).arg(corner.y())
                                        .arg(image.pixelColor(corner).alpha())));
            }
            QCOMPARE(image.pixelColor(r.center()).alpha(), 255);
            QCOMPARE(image.pixelColor(r.right(), qRound(edge.y() * image.devicePixelRatio())).alpha(), 255);
        };
        checkFrame(&window, true);
        window.resize(762, 502);
        checkFrame(&window, true); // Includes a half-pixel edge at 125% and 175%.
        int right = 0;
        for (auto* action : bar->actions()) {
            if (!action->isVisible()) continue;
            QVERIFY(!bar->actionGeometry(action).isEmpty());
            right = qMax(right, bar->actionGeometry(action).right());
        }
        for (const auto* id : {"window_settings", "window_controls_divider", "window_minimize", "window_maximize", "window_close"}) {
            auto* item = bar->findChild<QWidget*>(id);
            QVERIFY2(item && item->isVisible(), id);
            const int x = item->mapTo(bar, QPoint()).x();
            QVERIFY2(x > right, id);
            right = x + item->width() - 1;
            QVERIFY(right < bar->width());
            if (auto* button = qobject_cast<QToolButton*>(item)) {
                QVERIFY(!button->icon().isNull());
                QVERIFY(!button->accessibleName().isEmpty());
                QVERIFY(button->height() >= 34);
                QVERIFY(qAbs(button->mapTo(bar, button->rect().center()).y() - bar->rect().center().y()) <= 2);
                QCOMPARE(window.childAt(item->mapTo(&window, item->rect().center())), item);
            }
        }
        const QPoint corner(6, 6); // Inside the visible arc, including X11's input mask.
        auto* grip = window.childAt(corner);
        QVERIFY(grip && grip->cursor().shape() == Qt::SizeFDiagCursor);
        if (QGuiApplication::platformName() == QStringLiteral("offscreen")) {
            // With no window manager, exercise the client-side fallback.
            const auto drag = [](QWidget* target, QPoint point, QPoint delta) {
                const auto global = target->mapToGlobal(point);
                QTest::mousePress(target, Qt::LeftButton, Qt::NoModifier, point);
                QMouseEvent move(QEvent::MouseMove, point + delta, global + delta,
                                 Qt::NoButton, Qt::LeftButton, Qt::NoModifier);
                QCoreApplication::sendEvent(target, &move);
                QTest::mouseRelease(target, Qt::LeftButton, Qt::NoModifier, point);
            };
            const auto before = window.geometry();
            drag(bar, bar->rect().center(), QPoint(22, 20));
            QCOMPARE(window.geometry(), before.translated(22, 20));
            drag(grip, corner, QPoint(-12, -10));
            QCOMPARE(window.geometry(), before.translated(22, 20).adjusted(-12, -10, 0, 0));
            auto* close = bar->findChild<QToolButton*>("window_close");
            const auto resized = window.geometry();
            drag(close, QPoint(close->width() - 6, 6), QPoint(16, -12));
            QVERIFY(window.isVisible());
            QCOMPARE(window.geometry(), resized.adjusted(0, -12, 16, 0));
        }
        auto* file = bar->findChild<QMenu*>("shell_menu_file");
        QVERIFY(file);
        QCoreApplication::processEvents(); // Settle the caption after the resize-drag above.
        QTest::mouseClick(bar, Qt::LeftButton, Qt::NoModifier, bar->actionGeometry(file->menuAction()).center());
        QTRY_VERIFY(file->isVisible());
        QTest::keyClick(file, Qt::Key_F);
        QTRY_VERIFY(!file->isVisible());
        window.navigateTo(7);
        QTest::keyClick(&window, Qt::Key_F);
        QTRY_VERIFY(file->isVisible());
        QTest::keyClick(file, Qt::Key_F);
        QTRY_VERIFY(!file->isVisible());
        auto* maximize = bar->findChild<QToolButton*>("window_maximize");
        QTest::mouseClick(maximize, Qt::LeftButton);
        QTRY_VERIFY(window.isMaximized());
        checkFrame(&window, false);
        QVERIFY(!grip->isVisible());
        QCOMPARE(maximize->accessibleName(), ffmpegpp::app::localize(QStringLiteral("还原")));
        QTest::mouseDClick(bar, Qt::LeftButton, Qt::NoModifier, bar->rect().center());
        QTRY_VERIFY(!window.isMaximized() && grip->isVisible());
        checkFrame(&window, true);
        QCOMPARE(maximize->accessibleName(), ffmpegpp::app::localize(QStringLiteral("最大化")));
        QTest::mouseClick(bar->findChild<QToolButton*>("window_minimize"), Qt::LeftButton);
        QTRY_VERIFY(window.isMinimized());
        window.showNormal();
        window.activateWindow();

        auto* edit = bar->findChild<QMenu*>("shell_menu_edit");
        auto* search = bar->findChild<QAction*>("shell_project_search");
        QVERIFY(edit && search);
        QCOMPARE(router->currentIndex(), 7);
        window.navigateTo(0);
        QVERIFY(edit->actions().contains(router->currentWidget()->findChild<QAction*>("project_select_all")));
        window.navigateTo(2);
        window.navigateTo(6); // Project page may now be evicted.
        search->trigger();
        QCOMPARE(router->currentIndex(), 0);
        QVERIFY(edit->actions().contains(router->currentWidget()->findChild<QAction*>("project_select_all")));
        auto* projectSearch = router->currentWidget()->findChild<QLineEdit*>("project_media_search");
        QVERIFY(projectSearch);
        QTRY_VERIFY(projectSearch->hasFocus());
        window.navigateTo(1);
        QTest::mouseClick(bar->findChild<QToolButton*>("window_settings"), Qt::LeftButton);
        auto* settings = window.findChild<QMainWindow*>("settings_window");
        QVERIFY(settings && settings->isWindow() && settings->isVisible());
        checkFrame(settings, true);
        auto* page = settings->findChild<QWidget*>("settings_page");
        QVERIFY(page && page->isVisible());
        auto* navigation = window.findChild<QListWidget*>("main_navigation");
        QVERIFY(navigation && navigation->currentItem() == itemForRoute(navigation, 1));
        auto* back = settings->menuBar()->findChild<QToolButton*>("window_back");
        auto* input = settings->findChild<QLineEdit*>("settings_search");
        QVERIFY(back && back->isVisible() && input);
        QVERIFY(back->height() >= 34);
        QVERIFY(qAbs(back->mapTo(settings->menuBar(), back->rect().center()).y() - settings->menuBar()->rect().center().y()) <= 2);
        QVERIFY(!settings->menuBar()->findChild<QToolButton*>("window_settings"));
        input->setText("FFmpeg");
        QTest::mouseClick(back, Qt::LeftButton);
        QTRY_VERIFY(!settings->isVisible() && window.isActiveWindow());
        QCOMPARE(router->currentIndex(), 1);

        window.navigateTo(4);
        auto* editor = window.editorWindow();
        auto* document = window.editor();
        auto* gear = editor->menuBar()->findChild<QToolButton*>("window_settings");
        QVERIFY(gear && gear->isVisible());
        checkFrame(editor, true);
        auto* minimize = editor->menuBar()->findChild<QToolButton*>("window_minimize");
        QVERIFY(minimize && gear->geometry().right() < minimize->x());
        QTest::mouseClick(gear, Qt::LeftButton);
        QTRY_VERIFY(settings->isActiveWindow());
        QCOMPARE(input->text(), QStringLiteral("FFmpeg"));
        QTest::keyClick(settings, Qt::Key_Escape);
        QTRY_VERIFY(!settings->isVisible() && editor->isActiveWindow());
        QCOMPARE(window.editor(), document);
        auto* fullScreen = editor->findChild<QAction*>("editor_action_fullscreen");
        QVERIFY(fullScreen);
        fullScreen->trigger();
        QTRY_VERIFY(editor->isFullScreen());
        checkFrame(editor, false);
        QTest::mouseClick(editor->menuBar()->findChild<QToolButton*>("window_maximize"), Qt::LeftButton);
        QTRY_VERIFY(!editor->isFullScreen() && !fullScreen->isChecked());
        QTest::mouseClick(editor->menuBar()->findChild<QToolButton*>("window_close"), Qt::LeftButton);
        QVERIFY(!editor->isVisible() && window.isVisible());
        QCOMPARE(window.editor(), document);
        auto* close = bar->findChild<QToolButton*>("window_close");
        QTest::mouseClick(close, Qt::LeftButton, {}, QPoint(close->width() - 1, close->height() / 2));
        QVERIFY(!window.isVisible());
    }
    void shell_plugin_default_hidden() {
        ffmpegpp::app::MainWindow window;
        window.show();
        auto* navigation = window.findChild<QListWidget*>("main_navigation");
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        auto* editorWindow = window.editorWindow();
        QVERIFY(navigation && router && editorWindow);
        auto* action = editorWindow->findChild<QAction*>("editor_action_navigate_plugins");
        QVERIFY(action);
        // The optional route keeps an empty slot so Logs always has index 6.
        QCOMPARE(navigation->count(), 5);
        QCOMPARE(router->count(), 8);
        QVERIFY(!itemForRoute(navigation, 5));
        QVERIFY(!action->isVisible());
        QVERIFY(!action->isEnabled());
        window.navigateTo(5);
        QCOMPARE(router->currentIndex(), 7);
        QVERIFY(!navigation->currentItem());
        QVERIFY(!window.findChild<QWidget*>("extension_page"));

        window.navigateTo(3);
        auto* enable = router->currentWidget()->findChild<QCheckBox*>("settings_plugins_enabled");
        QVERIFY(enable && !enable->isChecked());
        enable->click();
        QVERIFY(ffmpegpp::app::pluginsEnabled());
        QCOMPARE(navigation->count(), 6);
        window.setPluginsEnabled(true); // Re-enabling must not duplicate the route.
        QCOMPARE(navigation->count(), 6);
        QVERIFY(itemForRoute(navigation, 5));
        window.navigateTo(4);
        QVERIFY(editorWindow->isVisible());
        auto* menu = editorWindow->findChild<QMenu*>("menu_plugins");
        QVERIFY(menu && editorWindow->menuBar()->actions().contains(menu->menuAction()));
        QVERIFY(menu->menuAction()->isVisible());
        QVERIFY(menu->actions().contains(action));
        QVERIFY(action->isVisible());
        QVERIFY(action->isEnabled());
        action->trigger();
        QCOMPARE(router->currentIndex(), 5);
        QCOMPARE(navigation->currentItem(), itemForRoute(navigation, 5));
        QVERIFY(window.findChild<QWidget*>("extension_page"));
        QVERIFY(!window.findChild<QToolButton*>("extensionSources"));
        auto* sources = window.menuBar()->findChild<QMenu*>("shell_menu_sources");
        QVERIFY(sources && window.menuBar()->actions().contains(sources->menuAction()));
        QVERIFY(sources->menuAction()->isVisible() && sources->menuAction()->isEnabled());
        sources->popup(window.menuBar()->mapToGlobal(QPoint(30, 40)));
        QTRY_VERIFY(sources->isVisible());
        QVERIFY(!sources->actions().isEmpty());
        sources->hide();
        window.setPluginsEnabled(false);
        QCOMPARE(router->count(), 8);
        sources = window.menuBar()->findChild<QMenu*>("shell_menu_sources");
        QVERIFY(!sources || !sources->menuAction()->isVisible() || !window.menuBar()->actions().contains(sources->menuAction()));
        QCOMPARE(router->currentIndex(), 4);
        QCOMPARE(navigation->currentItem(), itemForRoute(navigation, 4));
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 节点编辑器"));
        QVERIFY(!window.findChild<QWidget*>("extension_page"));
        QVERIFY(!itemForRoute(navigation, 5));
        QVERIFY(!action->isVisible());
        QVERIFY(!action->isEnabled());
        QCOMPARE(navigation->count(), 5);
        window.navigateTo(6);
        QCOMPARE(navigation->currentItem(), itemForRoute(navigation, 6));
        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++ - 日志"));
    }
    void shell_dock_toggles() {
        ffmpegpp::app::MainWindow window;
        window.show();
        window.navigateTo(4);
        QCoreApplication::processEvents();
        auto* editorWindow = window.editorWindow();
        QVERIFY(editorWindow && editorWindow->isVisible());
        auto* menu = editorWindow->findChild<QMenu*>("menu_view");
        auto* toolbar = editorWindow->findChild<QToolBar*>("main_toolbar");
        QVERIFY(menu && toolbar && toolbar->isVisible());
        const QList<std::pair<QString, QString>> docks{
            {QStringLiteral("properties_dock"), QStringLiteral("editor_action_toggle_properties")},
            {QStringLiteral("node_library_dock"), QStringLiteral("editor_action_toggle_node_library")},
        };
        for (const auto& [dockName, actionName] : docks) {
            auto* dock = editorWindow->findChild<QDockWidget*>(dockName);
            auto* action = editorWindow->findChild<QAction*>(actionName);
            QVERIFY2(dock, qPrintable(dockName));
            QVERIFY2(action, qPrintable(actionName));
            QVERIFY(menu->actions().contains(action));
            QVERIFY(toolbar->actions().contains(action));
            QVERIFY(!dock->isVisible());
            QVERIFY(!action->isChecked());
            action->trigger();
            QTRY_VERIFY(dock->isVisible());
            QVERIFY(action->isChecked());
            window.navigateTo(0);
            QCoreApplication::processEvents();
            QVERIFY(editorWindow->isVisible());
            QVERIFY(toolbar->isVisible());
            QVERIFY(dock->isVisible());
            QVERIFY(action->isChecked());
            window.navigateTo(4);
            action->trigger();
            QTRY_VERIFY(!dock->isVisible());
            QVERIFY(!action->isChecked());
        }
    }
    void shell_canvas_language() {
        using namespace ffmpegpp;
        QVERIFY(app::applyApplicationLanguage("zh"));
        canvas::CanvasView view;
        view.resize(760, 300);
        view.setMiniMapVisible(false);
        view.setBackgroundMode(theme::Mode::light);
        view.setPanButton(Qt::LeftButton);
        view.setViewport({{10, 10}, 1.0});
        view.show();
        QCoreApplication::processEvents();
        const auto emptyZh = view.grab().toImage();
        model::PipelineGraph graph;
        graph.nodes.emplace_back("src", model::PipelineStepType::start, model::Json{{"file_media_type", "video"}}, 40, 40);
        graph.nodes.emplace_back("out", model::PipelineStepType::output, model::Json::object(), 280, 40);
        // A user title is data even when it exactly matches a translated key.
        graph.nodes.emplace_back("custom", model::PipelineStepType::output, model::Json{{"node_name", "输出"}}, 520, 40);
        view.setGraph(graph);
        view.setSelection({"src"});
        const auto zh = view.grab().toImage();
        const auto region = [&](const char* id, int y, int height) {
            const auto origin = view.worldToViewport(view.nodeRect(id).topLeft());
            const auto dpr = zh.devicePixelRatio();
            return QRectF((origin + QPointF(29, y)) * dpr, QSizeF(126, height) * dpr).toAlignedRect();
        };
        const auto source = region("src", 10, 24);
        const auto output = region("out", 10, 24);
        const auto badge = region("src", 38, 26);
        const auto custom = region("custom", 10, 24);
        QCOMPARE(zh.copy(output), zh.copy(custom));
        QSignalSpy moved(&view, &canvas::CanvasView::nodesMoveRequested);
        const auto start = view.worldToViewport(view.nodeRect("src").center()).toPoint();
        QTest::mousePress(&view, Qt::RightButton, Qt::NoModifier, start);
        for (int round = 0; round < 2; ++round) {
            QVERIFY(app::applyApplicationLanguage("en"));
            QCoreApplication::processEvents();
            const auto en = view.grab().toImage();
            QVERIFY(en.copy(source) != zh.copy(source));
            QVERIFY(en.copy(output) != zh.copy(output));
            QVERIFY(en.copy(badge) != zh.copy(badge));
            QCOMPARE(en.copy(custom), zh.copy(custom));
            QCOMPARE(view.accessibleName(), QStringLiteral("Node canvas"));
            QVERIFY(view.accessibleDescription().contains("Left"));
            for (const auto& entry : model::NodeCatalog::builtInNodes()) {
                const auto label = canvas::CanvasView::tr(entry.label.c_str());
                QVERIFY2(!label.isEmpty() && !label.contains(QRegularExpression("[一-鿿]")), entry.id.c_str());
            }
            QVERIFY(app::applyApplicationLanguage("zh"));
            QCoreApplication::processEvents();
            QCOMPARE(view.grab().toImage(), zh);
            QCOMPARE(view.backgroundMode(), theme::Mode::light);
            QCOMPARE(view.selection(), QSet<QString>{"src"});
            QCOMPARE(view.viewport().offset, QPointF(10, 10));
            QCOMPARE(view.zoom(), 1.0);
        }
        QTest::mouseRelease(&view, Qt::RightButton, Qt::NoModifier, start + QPoint(40, 0));
        QCOMPARE(moved.size(), 1);
        view.setGraph(model::PipelineGraph{});
        QCOMPARE(view.grab().toImage(), emptyZh);
        QVERIFY(app::applyApplicationLanguage("en"));
        QCoreApplication::processEvents();
        QVERIFY(view.grab().toImage() != emptyZh);
        QVERIFY(app::applyApplicationLanguage("zh"));
    }
    void shell_plugin_messages() {
        using namespace ffmpegpp::app;
        MainWindow window;
        auto* editor = window.editor();
        QSignalSpy done(editor, &EditorWorkspace::operationFinished);
        for (const auto& language : {QStringLiteral("en"), QStringLiteral("zh")}) {
            QVERIFY(applyApplicationLanguage(language));
            done.clear();
            editor->refreshPlugins({}, true);
            QTRY_COMPARE_WITH_TIMEOUT(done.size(), 1, 10000);
            QVERIFY(!done.takeFirst().at(0).toBool());
            const auto expected = language == "en" ? QStringLiteral("Select an existing plugin installation root.")
                                                   : QStringLiteral("请选择已有的插件安装根目录。");
            QCOMPARE(window.statusBar()->currentMessage(), expected);
        }
    }
    void shell_screenshots() {
        QSettings().setValue("ui/reducedMotion", true); // Capture the settled layout for every route.
        const QString output = qEnvironmentVariable("FFMPEGPP_T3_ARTIFACTS"); QVERIFY2(!output.isEmpty(), "FFMPEGPP_T3_ARTIFACTS must point to this run's evidence directory"); QVERIFY(QDir().mkpath(output));
        ffmpegpp::app::MainWindow window; window.show(); QCoreApplication::processEvents();
        const QList<std::pair<QSize, QString>> captures{
            {QSize(1440, 900), QStringLiteral("shell-1440x900.png")},
            {QSize(1024, 768), QStringLiteral("shell-1024x768.png")},
        };
        for (const auto& capture : captures) {
            window.resize(capture.first);
            QCoreApplication::processEvents();
            const QImage image = window.grab().toImage();
            QCOMPARE(window.size(), capture.first);
            QCOMPARE(image.size(), capture.first * window.devicePixelRatioF());
            const double ratio = nonUniformPixelRatio(image);
            qInfo().noquote() << capture.second << "size=" << image.size() << "non_uniform_ratio=" << QString::number(ratio * 100.0, 'f', 2) + "%";
            QVERIFY2(ratio > 0.01, "more than 1% of pixels must differ from the page background");
            const QString path = QDir(output).filePath(capture.second);
            QVERIFY2(image.save(path, "PNG"), qPrintable(path));
            QVERIFY(QFileInfo::exists(path));
            QCOMPARE(QImage(path).size(), image.size());
        }
        QTemporaryDir plugins;
        QVERIFY(plugins.isValid());
        QFile registry(plugins.filePath("registry.json"));
        QVERIFY(registry.open(QIODevice::WriteOnly));
        const QByteArray emptyCatalog = R"({"format_version":1,"plugins":[]})";
        QCOMPARE(registry.write(emptyCatalog), emptyCatalog.size());
        registry.close();
        QSettings().setValue("plugins/root", plugins.path());
        window.setPluginsEnabled(true);
        auto* navigation = window.findChild<QListWidget*>("main_navigation");
        auto* router = window.findChild<QStackedWidget*>("editor_router");
        auto* sidebar = window.findChild<QAction*>("shell_show_sidebar");
        QVERIFY(sidebar && !sidebar->isChecked());
        auto* editorWindow = window.editorWindow();
        QVERIFY(editorWindow && !editorWindow->isVisible());
        auto* toolbar = editorWindow->findChild<QToolBar*>("main_toolbar");
        QVERIFY(toolbar && !toolbar->isVisible());
        QCOMPARE(toolbar->window(), static_cast<QWidget*>(editorWindow));
        auto* canvas = window.editor()->canvas();
        QCOMPARE(canvas->window(), static_cast<QWidget*>(editorWindow));
        auto* summary = window.findChild<QLabel*>("status_result_summary");
        auto* zoom = window.findChild<QLabel*>("zoom_status");
        QVERIFY(navigation && router && summary && zoom);
        for (const auto& language : {QStringLiteral("zh"), QStringLiteral("en")}) {
            QVERIFY(ffmpegpp::app::applyApplicationLanguage(language));
            window.openSettingsWindow();
            auto* settings = window.findChild<QMainWindow*>("settings_window");
            QVERIFY(settings && settings->isVisible());
            for (const auto& size : {QSize(880, 680), QSize(640, 480)}) {
                settings->resize(size);
                QCoreApplication::processEvents();
                QCOMPARE(settings->size(), size);
                const auto file = QStringLiteral("%1-settings-%2x%3.png").arg(language).arg(size.width()).arg(size.height());
                QVERIFY(settings->grab().save(QDir(output).filePath(file)));
            }
            settings->close();
            for (const auto& size : {QSize(1180, 760), QSize(760, 500)}) {
                window.resize(size);
                // The standalone editor needs 20 extra pixels at the shell's minimum height.
                const auto editorSize = size.expandedTo(QSize(760, 520));
                editorWindow->resize(editorSize);
                for (const auto route : {4, 0, 1, 2, 5, 6, 7}) {
                    window.navigateTo(route);
                    QCoreApplication::processEvents();
                    QCOMPARE(router->currentIndex(), route);
                    QVERIFY(editorWindow->isVisible());
                    QVERIFY(toolbar->isVisible());
                    if (route == 4) {
                        QCOMPARE(editorWindow->size(), editorSize);
                        QVERIFY(canvas->isVisible());
                        QVERIFY(canvas->visibleWorldRect().contains(canvas->contentBounds()));
                        const auto editorFile = QStringLiteral("%1-editor-%2x%3.png")
                            .arg(language).arg(editorSize.width()).arg(editorSize.height());
                        const auto editorImage = editorWindow->grab().toImage();
                        QCOMPARE(editorImage.size(), editorSize * editorWindow->devicePixelRatioF());
                        QVERIFY(nonUniformPixelRatio(editorImage) > 0.01);
                        QVERIFY(editorImage.save(QDir(output).filePath(editorFile)));
                    }
                    // Route 4 activates a separate window. Capture the default shell
                    // before explicitly showing the sidebar for its keyboard checks.
                    window.activateWindow();
                    QTRY_VERIFY(window.isActiveWindow());
                    QVERIFY(!navigation->isVisible());
                    QCOMPARE(window.size(), size);
                    const auto file = QStringLiteral("%1-route%2-%3x%4.png").arg(language).arg(route).arg(size.width()).arg(size.height());
                    const auto image = window.grab().toImage();
                    QCOMPARE(image.size(), size * window.devicePixelRatioF());
                    QVERIFY(image.save(QDir(output).filePath(file)));
                    if (route == 7) {
                        QVERIFY(!navigation->currentItem() && navigation->selectedItems().isEmpty());
                        QCOMPARE(window.windowTitle(), QStringLiteral("FFmpeg++"));
                        for (const auto* name : {"home_tasks", "home_configurations"}) {
                            auto* button = window.findChild<QPushButton*>(name);
                            QVERIFY2(button && button->isVisible() && button->isEnabled(), name);
                            QVERIFY2(button->visibleRegion().contains(button->rect()), name);
                        }
                        continue;
                    }
                    if (route == 4) {
                        for (const auto name : {"editor_bind_source", "editor_toggle_mode", "editor_enqueue_graph", "editor_open_window"}) {
                            auto* button = window.findChild<QPushButton*>(QLatin1String(name));
                            QVERIFY(button && button->isVisible());
                            QVERIFY2(button->width() >= button->minimumSizeHint().width(), name);
                            QVERIFY2(button->visibleRegion().contains(button->rect()), name);
                        }
                    }
                    QCOMPARE(navigation->currentItem(), itemForRoute(navigation, route));
                    QCOMPARE(window.statusBar()->isVisible(), route != 0 && route != 1 && route != 5);
                    if (window.statusBar()->isVisible()) QVERIFY(!summary->geometry().intersects(zoom->geometry()));
                    sidebar->trigger();
                    QCoreApplication::processEvents();
                    QVERIFY(navigation->isVisible());
                    navigation->setFocus();
                    QTRY_VERIFY(navigation->hasFocus());
                    QCOMPARE(navigation->verticalScrollBar()->maximum(), 0);
                    for (int row = 0; row < navigation->count(); ++row) {
                        auto* item = navigation->item(row);
                        QVERIFY(!item->data(Qt::AccessibleTextRole).toString().isEmpty());
                        QVERIFY(navigation->viewport()->rect().contains(navigation->visualItemRect(item)));
                    }
                    QCOMPARE(window.size(), size);
                    sidebar->trigger();
                    QVERIFY(!sidebar->isChecked() && !navigation->isVisible());
                }
            }
        }
        window.navigateTo(4);
        canvas->setZoom(1.25);
        window.resize(1180, 760);
        editorWindow->resize(1180, 760);
        QCoreApplication::processEvents();
        QCOMPARE(canvas->zoom(), 1.25);
        window.resize(760, 500);
        editorWindow->resize(760, 520);
        auto* properties = editorWindow->findChild<QAction*>("editor_action_toggle_properties");
        auto* dock = editorWindow->findChild<QDockWidget*>("properties_dock");
        QVERIFY(properties && dock && !dock->isVisible());
        properties->trigger();
        QCoreApplication::processEvents();
        QVERIFY(dock->isVisible() && properties->isChecked());
        QCOMPARE(canvas->zoom(), 1.25);
        QCOMPARE(editorWindow->size(), QSize(760, 520));
        auto* emptyTitle = dock->findChild<QLabel*>("properties_empty_title");
        auto* nodeTitle = dock->findChild<QLabel*>("properties_title");
        QVERIFY(emptyTitle && emptyTitle->isVisible() && nodeTitle && !nodeTitle->isVisible());
        QCOMPARE(emptyTitle->text(), QStringLiteral("Select a node to start editing"));
        QVERIFY(editorWindow->grab().save(QDir(output).filePath("editor-properties-760x520.png")));
        QCOMPARE(window.size(), QSize(760, 500));
        QVERIFY(window.grab().save(QDir(output).filePath("shell-properties-760x500.png")));
        auto* enqueue = window.findChild<QPushButton*>("editor_enqueue_graph");
        QVERIFY(enqueue && enqueue->visibleRegion().contains(enqueue->rect()));
        QVERIFY(enqueue->width() >= enqueue->minimumSizeHint().width());
    }
    void shell_smoke_exit() {
        const QString app = qEnvironmentVariable("FFMPEGPP_QT_APP"); QVERIFY2(!app.isEmpty(), "FFMPEGPP_QT_APP must point to ffmpegpp_qt"); QVERIFY2(QFileInfo::exists(app), qPrintable(app)); QProcess process; auto env = QProcessEnvironment::systemEnvironment(); env.insert(QStringLiteral("QT_QPA_PLATFORM"), QStringLiteral("offscreen")); process.setProcessEnvironment(env); process.start(app, {QStringLiteral("--smoke-exit")}); QVERIFY2(process.waitForFinished(10000), qPrintable(process.errorString())); QCOMPARE(process.exitStatus(), QProcess::NormalExit); QCOMPARE(process.exitCode(), 0);
    }
};
QTEST_MAIN(ShellMainWindowTest)
#include "shell_main_window_test.moc"
