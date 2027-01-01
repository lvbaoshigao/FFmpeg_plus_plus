#include "theme.h"
#include "combo_row.h"
#include "icons.h"
#include "material_switch.h"
#include "wrapping_checkbox.h"
#include "flow_layout.h"

#include <QAbstractItemView>
#include <QComboBox>
#include <QDir>
#include <QFile>
#include <QImage>
#include <QLabel>
#include <QMenu>
#include <QPushButton>
#include <QPainter>
#include <QElapsedTimer>
#include <QToolButton>
#include <QScreen>
#include <QSettings>
#include <QStyledItemDelegate>
#include <QTemporaryDir>
#include <QTest>

using namespace ffmpegpp::theme;

class CountedPage final : public QWidget {
public:
    int paints = 0;
    QColor background;
    using QWidget::QWidget;
protected:
    void paintEvent(QPaintEvent*) override {
        ++paints;
        QPainter painter(this);
        painter.fillRect(rect(), background.isValid() ? QBrush(background) : palette().window());
        for (int i = 0; i < 200; ++i)
            painter.drawText(16 + (i % 6) * 140, 24 + (i / 6) * 20, QStringLiteral("设置文字 Settings"));
    }
};

class ThemeTest final : public QObject {
    Q_OBJECT
    QTemporaryDir settings_;

    static void capture(QWidget& popup, const QString& name) {
        const auto path = qEnvironmentVariable("FFPP_THEME_PREVIEWS");
        if (path.isEmpty()) return;
        QVERIFY(QDir().mkpath(path));
        QVERIFY(popup.grab().save(QDir(path).filePath(name + ".png")));
    }

private slots:
    void longCheckboxLabelsWrapAndRemainInteractive() {
        apply(*qApp, Mode::gray);
        QWidget window;
        auto* layout = new QVBoxLayout(&window);
        auto* check = new WrappingCheckBox(QStringLiteral("任务完成或失败时发送系统通知，保留完整的设置名称。 Show notifications when tasks finish or fail."), &window);
        layout->addWidget(check);
        auto font = check->font();
        font.setPointSize(18);
        check->setFont(font);
        window.resize(300, 400);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        QVERIFY(check->hasHeightForWidth());
        QVERIFY(check->heightForWidth(280) > check->heightForWidth(600));
        QVERIFY(check->height() >= check->heightForWidth(check->width()));
        QTest::mouseClick(check, Qt::LeftButton, Qt::NoModifier, check->rect().bottomRight() - QPoint(4, 4));
        QVERIFY(check->isChecked());
        check->setFocus();
        QTest::keyClick(check, Qt::Key_Space);
        QVERIFY(!check->isChecked());
        capture(window, "wrapped-checkbox");
    }
    void actionRowsWrapWithoutClippingButtons() {
        QWidget window;
        auto* outer = new QVBoxLayout(&window);
        auto* flow = new FlowLayout;
        outer->addLayout(flow);
        auto* first = new QPushButton(QStringLiteral("Restore default colors"), &window);
        auto* second = new QPushButton(QStringLiteral("Manage plugin themes"), &window);
        flow->addWidget(first);
        flow->addWidget(second);
        window.resize(280, 220);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        QVERIFY(first->geometry().bottom() < second->y());
        for (auto* button : {first, second}) {
            QVERIFY(window.rect().contains(button->geometry()));
            QVERIFY(button->width() >= button->minimumSizeHint().width());
        }
        window.resize(800, 220);
        QTRY_COMPARE(first->y(), second->y());
    }
    void initTestCase() {
        QVERIFY(settings_.isValid());
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, settings_.path());
        qApp->setOrganizationName("FFmpegppThemeTest");
        qApp->setApplicationName("Monet");
        QSettings().setValue(sourceKey, "jade");
    }

    void textButtonsKeepFunctionalIconsOnly() {
        apply(*qApp, Mode::gray);
        QWidget window;
        auto* layout = new QVBoxLayout(&window);
        auto* text = new QPushButton(icon(Icon::Save), "保存", &window);
        auto* tool = new QToolButton(&window);
        tool->setText("安装");
        tool->setIcon(icon(Icon::Import));
        tool->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
        auto* upload = new QPushButton(icon(Icon::Import), QString(), &window);
        auto* navigation = new QPushButton(icon(Icon::PanelLeft), "收起侧边栏", &window);
        navigation->setProperty("retainIcon", true);
        auto* swatch = new QPushButton(icon(Icon::Info), "#ffffff", &window);
        swatch->setProperty("colorSwatch", true);
        for (auto* button : {text, upload, swatch, navigation}) layout->addWidget(button);
        layout->addWidget(tool);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        window.grab();
        QVERIFY(text->icon().isNull());
        QVERIFY(tool->icon().isNull());
        QVERIFY(!upload->icon().isNull());
        QVERIFY(!swatch->icon().isNull());
        QVERIFY(!navigation->icon().isNull());
        navigation->repaint();
        QVERIFY(!navigation->icon().isNull());
        text->setText({});
        tool->setToolButtonStyle(Qt::ToolButtonIconOnly);
        text->grab(); tool->grab();
        QVERIFY(!text->icon().isNull());
        QVERIFY(!tool->icon().isNull());
        text->setText("保存");
        text->grab();
        QVERIFY(text->icon().isNull());
    }
    void bundledIconsFollowPalette() {
        for (auto mode : {Mode::light, Mode::gray, Mode::black}) {
            apply(*qApp, mode);
            for (auto symbol : {Icon::Menu, Icon::Projects, Icon::Queue, Icon::Library, Icon::Settings,
                                Icon::Plugin, Icon::Open, Icon::Search, Icon::Sliders, Icon::Keyboard,
                                Icon::Node, Icon::PanelLeft, Icon::Assistant, Icon::Storage, Icon::Updates,
                                Icon::Logs, Icon::Exit, Icon::Import, Icon::Export, Icon::Market, Icon::Star, Icon::StarFilled}) {
                for (bool primary : {false, true}) for (auto state : {QIcon::Normal, QIcon::Disabled}) {
                    const auto source = primary ? primaryIcon(symbol) : icon(symbol);
                    const auto image = source.pixmap({20, 20}, 2., state).toImage();
                    QCOMPARE(image.size(), QSize(40, 40));
                    const auto expected = qApp->palette().color(state == QIcon::Disabled ? QPalette::Disabled : QPalette::Active,
                        primary && state == QIcon::Normal ? QPalette::HighlightedText : QPalette::WindowText);
                    int ink = 0;
                    for (int y = 0; y < image.height(); ++y) for (int x = 0; x < image.width(); ++x) {
                        if (image.pixelColor(x, y) == expected) ++ink;
                    }
                    QVERIFY2(ink > 10, qPrintable(QString::number(int(symbol))));
                }
            }
        }
        QVERIFY(!appIcon().pixmap(32, 32).isNull());
        QVERIFY(QFile::exists(":/ffmpegpp/tabler/LICENSE"));
    }

    void mainlineLogicGateVectorsStayInsideBounds() {
        QSet<QByteArray> sourceFiles;
        const QColor ink("#e58b82");
        for (const auto* name : {"and","or","not","nand","nor","xor","xnor"}) {
            QFile source(QStringLiteral(":/ffmpegpp/tabler/outline/logic-%1.svg").arg(QLatin1String(name)));
            QVERIFY(source.open(QIODevice::ReadOnly));
            const auto bytes = source.readAll();
            QVERIFY(bytes.contains("currentColor") && bytes.contains("viewBox"));
            QVERIFY(!sourceFiles.contains(bytes)); sourceFiles.insert(bytes);
            for (const auto ratio : {1.,1.25,1.5,2.}) {
                QImage image(QSize(88,64)*ratio,QImage::Format_ARGB32_Premultiplied);
                image.setDevicePixelRatio(ratio);
                image.fill(Qt::transparent);
                QPainter painter(&image);
                QVERIFY(drawLogicGate(painter,QLatin1String(name),QRectF(8,8,72,48),ink));
                painter.end();
                int pixels=0;
                for (int y=0;y<image.height();++y) for (int x=0;x<image.width();++x) {
                    if (!image.pixelColor(x,y).alpha()) continue;
                    ++pixels;
                    QVERIFY(x>=8*ratio && x<80*ratio && y>=8*ratio && y<56*ratio);
                }
                QVERIFY(pixels>80);
            }
        }
    }

    void switchReversalAndReducedMotion() {
        apply(*qApp, Mode::light);
        const auto reset = qScopeGuard([] { qApp->setProperty("ffmpegppReducedMotion", false); });
        for (auto direction : {Qt::LeftToRight, Qt::RightToLeft}) {
            qApp->setProperty("ffmpegppReducedMotion", false);
            MaterialSwitch toggle(nullptr);
            toggle.setLayoutDirection(direction);
            toggle.show();
            QVERIFY(QTest::qWaitForWindowExposed(&toggle));
            auto* slide = toggle.findChild<Motion*>("switch_slide");
            QVERIFY(slide);
            const auto initial = toggle.grab().toImage();
            toggle.setChecked(true);
            QCOMPARE(slide->state(), Motion::Running);
            slide->setCurrentTime(slide->duration() / 4);
            const auto frame = toggle.grab().toImage();
            QVERIFY(frame != initial);
            toggle.setChecked(false);
            QCOMPARE(toggle.grab().toImage(), frame);
            qApp->setProperty("ffmpegppReducedMotion", true);
            QCOMPARE(slide->state(), Motion::Stopped);
            QCOMPARE(toggle.grab().toImage(), initial);
            toggle.setChecked(true);
            QCOMPARE(slide->state(), Motion::Stopped);
            QVERIFY(toggle.grab().toImage() != frame);
        }
    }

    void checkboxFramesFollowState() {
        apply(*qApp, Mode::gray);
        QCheckBox check(QStringLiteral("选项"));
        check.show();
        QVERIFY(QTest::qWaitForWindowExposed(&check));
        const auto off = check.grab().toImage();
        check.setChecked(true);
        auto* motion = check.findChild<Motion*>("check_mark");
        QVERIFY(motion && motion->state() == Motion::Running);
        motion->setCurrentTime(motion->duration() / 3);
        const auto frame = check.grab().toImage();
        QVERIFY(frame != off);
        QTRY_COMPARE(motion->state(), Motion::Stopped);
        QVERIFY(frame != check.grab().toImage());
    }

    void entrancesReuseArtworkAndReleaseIt() {
        apply(*qApp, Mode::gray);
        QVERIFY(!QApplication::isEffectEnabled(Qt::UI_AnimateMenu));
        QVERIFY(!QApplication::isEffectEnabled(Qt::UI_FadeMenu));
        QVERIFY(!QApplication::isEffectEnabled(Qt::UI_AnimateCombo));
        for (bool popup : {false, true}) {
            CountedPage page(nullptr, popup ? Qt::Popup : Qt::Window);
            page.resize(900, 600);
            page.show();
            QVERIFY(QTest::qWaitForWindowExposed(&page));
            for (int repeat = 0; repeat < 8; ++repeat) {
                reveal(&page);
                auto* motion = page.findChild<Motion*>("entrance");
                QVERIFY(motion && motion->state() == Motion::Running);
                page.grab();
                const int count = page.paints;
                QElapsedTimer elapsed;
                elapsed.start();
                for (int frame = 1; frame < 10; ++frame) {
                    motion->setCurrentTime(frame * motion->duration() / 10);
                    page.grab();
                }
                qInfo() << "cached entrance" << popup << "frames=9 ms=" << elapsed.elapsed()
                        << "source paints=" << page.paints - count;
                QVERIFY(page.paints - count <= 1);
                motion->setCurrentTime(motion->duration());
                QVERIFY(!page.graphicsEffect());
                QCOMPARE(page.findChildren<Motion*>("entrance").size(), 1);
            }
            reveal(&page);
            QTest::mouseClick(&page, Qt::LeftButton);
            QVERIFY(!page.graphicsEffect());
            page.hide();
            QVERIFY(!page.graphicsEffect());
        }
    }

    void consecutiveSelectionsKeepProgressAndShowLatestFrame() {
        apply(*qApp, Mode::gray);
        CountedPage page;
        page.resize(320, 240);
        page.show();
        QVERIFY(QTest::qWaitForWindowExposed(&page));
        page.background = Qt::red;
        reveal(&page);
        auto* motion = page.findChild<Motion*>("entrance");
        QVERIFY(motion && page.graphicsEffect());
        const auto progress = motion->duration() / 3;
        motion->setCurrentTime(progress);
        const auto first = page.grab().toImage();
        const int paints = page.paints;
        page.background = Qt::green;
        page.update();
        for (int i = 0; i < 16; ++i) reveal(&page);
        QCOMPARE(motion->currentTime(), progress);
        const auto latest = page.grab().toImage();
        QVERIFY(first != latest);
        QCOMPARE(page.paints - paints, 1);
        QCOMPARE(page.findChildren<Motion*>("entrance").size(), 1);
        finishReveal(&page);
        QVERIFY(!page.graphicsEffect());
        QCOMPARE(motion->state(), Motion::Stopped);
    }
    void nestedRevealsReleaseTheOuterSnapshot() {
        apply(*qApp, Mode::gray);
        const auto restore = qScopeGuard([] { qApp->setProperty("ffmpegppReducedMotion", false); });
        QWidget window;
        QWidget panel(&window);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        reveal(&window);
        QVERIFY(window.graphicsEffect());
        window.grab();
        reveal(&panel);
        QVERIFY(!window.graphicsEffect());
        QVERIFY(panel.graphicsEffect());
        qApp->setProperty("ffmpegppReducedMotion", true);
        QVERIFY(!panel.graphicsEffect());
        reveal(&panel);
        QVERIFY(!panel.graphicsEffect());
    }
    void closedSelectorWrapsLongValuesWithoutChangingTheModel() {
        apply(*qApp, Mode::gray);
        QWidget window;
        auto* layout = new QVBoxLayout(&window);
        auto* combo = new QComboBox(&window);
        layout->addLayout(comboRow(combo, QStringLiteral("Default mode")));
        const auto choice = QStringLiteral("Process all selected media files in the queue");
        combo->addItems({QString(), choice});
        window.resize(620, 130);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        const auto empty = combo->grab().toImage();
        combo->setCurrentIndex(1);
        const auto wrapped = combo->grab().toImage();
        QCOMPARE(wrapped.size(), empty.size());
        QCOMPARE(combo->currentText(), choice);
        QVERIFY(combo->height() >= combo->fontMetrics().lineSpacing() * 2);
        // Ink must span two lines, including in a fractional scale backing store.
        int top = wrapped.height(), bottom = -1;
        for (int y = 0; y < wrapped.height(); ++y)
            for (int x = 0; x < wrapped.width(); ++x)
                if (empty.pixel(x, y) != wrapped.pixel(x, y)) {
                    top = qMin(top, y);
                    bottom = qMax(bottom, y);
                }
        QVERIFY(bottom - top > combo->fontMetrics().height() * wrapped.devicePixelRatio());
        capture(window, "wrapped-combo-closed");
    }
    void longChoicesWrapInsideCompactPopup() {
        apply(*qApp, Mode::gray);
        QComboBox combo;
        const QString choice = QStringLiteral("完整的下拉选项 Longer option that must remain readable ") + QString(25, QLatin1Char('W'));
        combo.addItems({QStringLiteral("短选项"), choice});
        combo.resize(200, 44);
        combo.show();
        combo.showPopup();
        auto* view = combo.view();
        QTRY_VERIFY(view->isVisible());
        QCOMPARE(view->textElideMode(), Qt::ElideNone);
        const auto shortItem = view->model()->index(0, 0);
        const auto longItem = view->model()->index(1, 0);
        QTRY_VERIFY(view->visualRect(longItem).height() > view->visualRect(shortItem).height() * 2);
        QVERIFY(view->window()->width() <= combo.width() + 8);
        QCOMPARE(combo.itemText(1), choice);
        QTRY_VERIFY(!view->window()->graphicsEffect());
        capture(*view->window(), "wrapped-combo-options");
        combo.hidePopup();
    }

    void menuAndCombo() {
        for (const auto mode : {Mode::light, Mode::gray}) {
            apply(*qApp, mode);
            const auto suffix = "-" + modeId(mode);
            QMenu menu;
            auto* file = menu.addMenu(icon(Icon::NewFile), QStringLiteral("新建"));
            file->addAction(QStringLiteral("任务"));
            auto* open = menu.addAction(icon(Icon::Open), QStringLiteral("打开项目"));
            open->setShortcut(QKeySequence::Open);
            menu.addAction(icon(Icon::Save), QStringLiteral("保存"))->setEnabled(false);
            menu.addSeparator();
            auto* show = menu.addAction(QStringLiteral("显示状态栏"));
            show->setCheckable(true);
            show->setChecked(true);
            menu.popup({30, 30});
            QTRY_VERIFY(menu.isVisible());
            menu.setActiveAction(open);
            QVERIFY(menu.testAttribute(Qt::WA_TranslucentBackground));
            const int height = menu.actionGeometry(open).height();
            QVERIFY(height >= menu.fontMetrics().height() + 8);
            QVERIFY(height <= menu.fontMetrics().height() + 18);
            QTRY_VERIFY(!menu.graphicsEffect());
            capture(menu, "menu" + suffix);
            menu.close();

            QComboBox box;
            box.addItems({QStringLiteral("系统强调色"), QStringLiteral("蓝色"), QStringLiteral("青玉"),
                          QStringLiteral("紫罗兰"), QStringLiteral("琥珀")});
            box.setCurrentIndex(2);
            box.resize(168, 44);
            box.show();
            box.showPopup();
            auto* list = box.view();
            QTRY_VERIFY(list->isVisible());
            QVERIFY(list->window()->testAttribute(Qt::WA_TranslucentBackground));
            auto index = list->model()->index(3, 0);
            QVERIFY(list->visualRect(index).height() >= 32);
            QVERIFY(list->visualRect(index).height() <= qMax(36, list->fontMetrics().height() + 12));
            list->setCurrentIndex(index);
            QCOMPARE(box.currentIndex(), 2);
            const auto image = list->viewport()->grab().toImage();
            const auto color = [&image](qreal x, qreal y) {
                return image.pixelColor(qFloor((x + .5) * image.devicePixelRatio()),
                                        qFloor((y + .5) * image.devicePixelRatio()));
            };
            const auto checked = list->visualRect(list->model()->index(2, 0));
            const auto hovered = list->visualRect(index);
            const int x = checked.center().x();
            const auto surface = color(x, checked.top());
            const auto selected = color(x, checked.top() + 6);
            const auto hover = color(x, hovered.top() + 6);
            QCOMPARE(selected, list->palette().color(QPalette::Highlight));
            QVERIFY(surface != selected && surface != hover && hover != selected);
            // The selected row has rounded corners and a gap before the hover layer.
            QCOMPARE(color(checked.left() + 1, checked.top() + 2), surface);
            // Sample the middle of the gap, avoiding a fractional-DPI antialiased edge.
            QCOMPARE(color(x, checked.bottom() + .5), surface);
            QVERIFY(color(x, hovered.top()) != hover);
            QTRY_VERIFY(!list->window()->graphicsEffect());
            capture(*list->window(), "combo" + suffix);
            QTest::mouseClick(list->viewport(), Qt::LeftButton, Qt::NoModifier, list->visualRect(index).center());
            QTRY_COMPARE(box.currentIndex(), 3);
        }
    }

    void fieldWidthsFollowContentAndAvailableSpace() {
        apply(*qApp, Mode::gray);
        QWidget window;
        auto* layout = new QVBoxLayout(&window);
        auto add = [&](bool editable, const QString& option) {
            auto* box = new QComboBox(&window);
            box->setEditable(editable);
            box->addItem(option);
            layout->addLayout(comboRow(box, QStringLiteral("描述文字")));
            return box;
        };
        auto* compact = add(false, QStringLiteral("应用语言"));
        auto* longText = add(false, QString(100, 'W'));
        auto* editable = add(true, QStringLiteral("m1"));
        window.resize(720, 230);
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));
        QTRY_VERIFY(layout->contentsRect().isValid());
        QVERIFY(compact->width() >= 144 && compact->width() <= 184);
        QVERIFY(editable->width() > compact->width());
        QVERIFY(longText->width() > compact->width());
        const auto smallWidth = compact->width();
        const auto largeWidth = longText->width();
        for (auto* field : {compact, editable, longText}) {
            QTRY_COMPARE(field->geometry().right(), layout->contentsRect().right());
            QVERIFY(field->width() <= 264);
        }
        compact->addItem(QString(90, 'M'));
        QTRY_COMPARE(compact->width(), largeWidth);
        compact->removeItem(1);
        QTRY_COMPARE(compact->width(), smallWidth);
        window.resize(224, 230);
        for (auto* field : {compact, editable, longText}) {
            QTRY_VERIFY(field->width() < smallWidth);
            QVERIFY(field->width() >= 80);
            QCOMPARE(field->geometry().right(), layout->contentsRect().right());
        }
        QCOMPARE(longText->currentText(), QString(100, 'W'));
        editable->setEditText(QStringLiteral("custom-model-id"));
        window.resize(720, 230);
        QTRY_COMPARE(longText->width(), largeWidth);
        QCOMPARE(editable->currentText(), QStringLiteral("custom-model-id"));
    }

    void arrowTracksPopupAtDeviceScale() {
        for (const auto mode : {Mode::light, Mode::gray}) {
            apply(*qApp, mode);
            QComboBox box;
            box.addItems({"A", "B"});
            box.resize(168, 44);
            box.show();
            for (bool open : {false, true}) {
                if (open) box.showPopup();
                QTRY_COMPARE(box.view()->isVisible(), open);
                if (open) {
                    auto* turn = box.findChild<Motion*>("combo_arrow");
                    QVERIFY(turn && turn->state() == Motion::Running);
                    turn->setCurrentTime(turn->duration() / 4);
                    const auto middle = box.grab().toImage();
                    QTRY_COMPARE(turn->state(), Motion::Stopped);
                    QVERIFY(box.grab().toImage() != middle);
                }
                for (qreal ratio : {1., 1.25, 1.5, 2., 3., 4.}) {
                    QImage image(box.size() * ratio, QImage::Format_RGB32);
                    image.setDevicePixelRatio(ratio);
                    image.fill(box.palette().window().color());
                    box.render(&image);
                    // Only sample the chevron's tip. Its two ends point in the
                    // opposite direction and should not contribute to this check.
                    int upper = 0, lower = 0;
                    const auto mid = image.height() / 2.;
                    const auto base = image.pixelColor(qRound(128 * ratio), int(mid));
                    if (open) QCOMPARE(base, monetPalette(mode, savedSeeds()).selection);
                    else QVERIFY(base != box.palette().color(QPalette::Base));
                    for (int y = qFloor(mid - 4 * ratio); y <= qCeil(mid + 4 * ratio); ++y)
                        for (int x = qFloor(147 * ratio); x < qCeil(149 * ratio); ++x) {
                            const auto pixel = image.pixelColor(x, y);
                            const int ink = qAbs(pixel.lightness() - base.lightness());
                            if (y + .5 < mid) upper += ink;
                            if (y + .5 > mid) lower += ink;
                        }
                    QVERIFY2(open ? upper > lower : lower > upper, qPrintable(QString::number(ratio)));
                }
            }
            box.hidePopup();
        }
    }

    void selectorStaysAnchoredAtScreenEdges() {
        apply(*qApp, Mode::light);
        QWidget window(nullptr, Qt::FramelessWindowHint);
        auto* layout = new QVBoxLayout(&window);
        auto* box = new QComboBox(&window);
        auto* label = new QLabel(QStringLiteral("节点来源和默认处理方式"), &window);
        layout->addLayout(comboRow(box, label));
        box->addItems({"A", "B", QString(100, 'W'), "D"});
        box->setCurrentIndex(2);
        const auto screen = window.screen()->availableGeometry();
        for (bool above : {false, true}) {
            window.resize(above ? 248 : 394, 112);
            window.move(screen.left() + 16, above ? screen.bottom() - window.height() - 16 : screen.top() + 16);
            window.show();
            QVERIFY(QTest::qWaitForWindowExposed(&window));
            QTRY_VERIFY(window.rect().contains(box->geometry()));
            QVERIFY(label->geometry().right() < box->x());
            QCOMPARE(label->buddy(), box);
            QVERIFY(label->geometry().contains(label->x(), box->geometry().center().y()));
            QVERIFY(window.rect().contains(box->geometry()));
            QTest::mouseClick(box, Qt::LeftButton);
            auto* popup = box->view()->window();
            QTRY_VERIFY(popup->isVisible());
            const QRect anchor(box->mapToGlobal(QPoint()), box->size());
            QCOMPARE(popup->x(), anchor.x());
            QCOMPARE(popup->width(), anchor.width());
            const int gap = above ? anchor.top() - popup->geometry().bottom() - 1
                                  : popup->y() - anchor.bottom() - 1;
            QVERIFY2(gap >= 0 && gap <= 6, qPrintable(QString::number(gap)));
            QVERIFY(screen.contains(popup->geometry()));
            QTest::keyClick(box->view(), Qt::Key_Escape);
            QTRY_VERIFY(!popup->isVisible());
            QCOMPARE(box->currentIndex(), 2);
        }
    }

    void themeChangeKeepsComboState() {
        apply(*qApp, Mode::light);
        QComboBox box;
        box.addItems({"A", "B"});
        box.insertSeparator(1);
        box.setCurrentIndex(2);
        box.show();
        auto* delegate = box.itemDelegate();
        QComboBox custom;
        auto* customDelegate = new QStyledItemDelegate(&custom);
        custom.setItemDelegate(customDelegate);
        custom.show();
        apply(*qApp, Mode::black);
        box.showPopup();
        auto* list = box.view();
        QTRY_VERIFY(list->isVisible());
        QCOMPARE(box.currentIndex(), 2);
        QCOMPARE(box.itemDelegate(), delegate);
        QCOMPARE(custom.itemDelegate(), customDelegate);
        QVERIFY(list->sizeHintForRow(1) < list->sizeHintForRow(2));
        box.hidePopup();
    }
};

QTEST_MAIN(ThemeTest)
#include "theme_test.moc"
