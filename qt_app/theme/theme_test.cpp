#include "theme.h"
#include "combo_row.h"
#include "icons.h"

#include <QAbstractItemView>
#include <QComboBox>
#include <QDir>
#include <QImage>
#include <QLabel>
#include <QMenu>
#include <QScreen>
#include <QSettings>
#include <QStyledItemDelegate>
#include <QTemporaryDir>
#include <QTest>

using namespace ffmpegpp::theme;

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
    void initTestCase() {
        QVERIFY(settings_.isValid());
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, settings_.path());
        qApp->setOrganizationName("FFmpegppThemeTest");
        qApp->setApplicationName("Monet");
        QSettings().setValue(sourceKey, "jade");
    }

    void menuAndCombo() {
        for (const auto mode : {Mode::light, Mode::gray}) {
            apply(*qApp, mode);
            const auto suffix = "-" + modeId(mode);
            QMenu menu;
            auto* file = menu.addMenu(icon(Icon::NewFile), QStringLiteral("新建"));
            file->addAction(QStringLiteral("任务"));
            auto* open = menu.addAction(icon(Icon::Open), QStringLiteral("打开项目…"));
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
            QVERIFY(menu.actionGeometry(open).height() >= menu.fontMetrics().height() + 24);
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
            QVERIFY(list->visualRect(index).height() >= 48);
            list->setCurrentIndex(index);
            QCOMPARE(box.currentIndex(), 2);
            const auto image = list->viewport()->grab().toImage();
            const auto color = [&image](int x, int y) {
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
            QCOMPARE(color(x, checked.bottom()), surface);
            QCOMPARE(color(x, hovered.top()), surface);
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
        QVERIFY(compact->width() >= 144 && compact->width() <= 184);
        QVERIFY(editable->width() > compact->width());
        QVERIFY(longText->width() > compact->width());
        const auto smallWidth = compact->width();
        const auto largeWidth = longText->width();
        for (auto* field : {compact, editable, longText}) {
            QCOMPARE(field->geometry().right(), layout->contentsRect().right());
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
