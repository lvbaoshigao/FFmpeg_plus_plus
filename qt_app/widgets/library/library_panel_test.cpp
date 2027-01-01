#include "library_panel.hpp"
#include "commands.hpp"
#include "theme.h"

#include <QComboBox>
#include <QDockWidget>
#include <QDir>
#include <QCheckBox>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QPersistentModelIndex>
#include <QItemSelectionModel>
#include <QListWidget>
#include <QScrollBar>
#include <QScrollArea>
#include <QMainWindow>
#include <QMimeData>
#include <QScopeGuard>
#include <QSettings>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QUuid>
#include <memory>
#include <QtTest>

using ffmpegpp::model::MediaType;
using ffmpegpp::widgets::NodeLibraryEntry;
using ffmpegpp::widgets::NodeLibraryPanel;

// Deliver actual Qt drag-enter/drop events through a canvas-like public entry.
class LibraryDropTarget final : public QWidget {
public:
    explicit LibraryDropTarget(NodeLibraryPanel& panel) : panel_(panel) { setAcceptDrops(true); }
protected:
    void dragEnterEvent(QDragEnterEvent* event) override {
        if (NodeLibraryPanel::decodeNodeMimeData(*event->mimeData(), nullptr, nullptr, nullptr)) event->acceptProposedAction();
    }
    void dropEvent(QDropEvent* event) override {
        if (panel_.handleCanvasDrop(*event->mimeData(), event->position())) event->acceptProposedAction();
    }
private:
    NodeLibraryPanel& panel_;
};

class LibraryPanelTest final : public QObject {
    Q_OBJECT
private slots:
    void initTestCase() {
        QVERIFY(settingsDir_.isValid());
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, settingsDir_.path());
    }
    void favoriteControlUsesDistinctSvgStatesAndKeepsItsMeaning() {
        ffmpegpp::theme::applyDark(*qApp);
        NodeLibraryPanel panel(nullptr, QStringLiteral("favorite-svg-states"));
        panel.resize(520, 640);
        panel.setCategory("video");
        panel.show();
        auto* view = panel.entryList();
        const auto key = QStringLiteral("videoReverse");
        view->setCurrentRow(panel.visibleEntryKeys().indexOf(key));
        auto* favorite = panel.findChild<QPushButton*>("library_favorite");
        QVERIFY(favorite && favorite->isVisible() && favorite->isEnabled());
        QVERIFY(!favorite->isChecked());
        QVERIFY(favorite->text().isEmpty());
        QCOMPARE(favorite->width(), favorite->height());
        const auto outline = favorite->icon().pixmap(24, 24).toImage();
        QVERIFY(!outline.isNull());
        const auto capture = [&](const char* name) {
            const auto directory = qEnvironmentVariable("FFMPEGPP_UI_CAPTURE_DIR");
            if (directory.isEmpty()) return;
            QDir().mkpath(directory);
            QVERIFY(panel.grab().save(QDir(directory).filePath(QString::fromLatin1(name))));
        };
        capture("qt-library-star-outline.png");
        const auto before = favorite->accessibleName();
        QTest::mouseClick(favorite, Qt::LeftButton);
        QTRY_VERIFY(favorite->isChecked());
        QVERIFY(panel.isFavorite(key));
        QVERIFY(favorite->accessibleName() != before);
        QVERIFY(favorite->icon().pixmap(24, 24).toImage() != outline);
        capture("qt-library-star-filled.png");
        QTest::mouseClick(favorite, Qt::LeftButton);
        QTRY_VERIFY(!favorite->isChecked());
        QVERIFY(!panel.isFavorite(key));
    }
    void elementLayoutsHaveDifferentRealGeometryWithoutReplacingItems() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("layout-geometry"));
        panel.resize(760, 760);
        panel.show();
        auto* view = panel.entryList();
        QCOMPARE(panel.elementLayout(), NodeLibraryPanel::ElementLayout::Traditional);
        QTRY_VERIFY(view->viewport()->width() > 600);
        QVERIFY(view->count() > 2);
        auto* first = view->item(0);
        auto* second = view->item(1);
        view->setCurrentItem(second);
        const QPersistentModelIndex selected(view->currentIndex());
        const auto keys = panel.visibleEntryKeys();
        const auto selection = panel.selectedEntryKey();
        QSignalSpy reset(view->model(), &QAbstractItemModel::modelReset);
        QSignalSpy removed(view->model(), &QAbstractItemModel::rowsRemoved);
        QSignalSpy changed(view, &QListWidget::currentItemChanged);
        QTRY_COMPARE(view->visualItemRect(first).top(), view->visualItemRect(second).top());
        const auto card = view->visualItemRect(first);
        QVERIFY(card.width() < view->viewport()->width() / 2);
        QVERIFY(view->visualItemRect(second).left() > card.right());
        bool wraps = false;
        for (int row = 2; row < view->count(); ++row)
            wraps = wraps || view->visualItemRect(view->item(row)).top() > card.top();
        QVERIFY(wraps);

        panel.setElementLayout(NodeLibraryPanel::ElementLayout::List);
        QTRY_VERIFY(view->visualItemRect(second).top() > view->visualItemRect(first).bottom());
        const auto listRow = view->visualItemRect(first);
        QVERIFY(listRow.width() >= view->viewport()->width() - view->spacing() * 2);
        QVERIFY(listRow.width() > card.width());
        QVERIFY(listRow.height() > card.height());
        QCOMPARE(view->currentItem(), second);
        QCOMPARE(view->currentIndex(), QModelIndex(selected));
        QCOMPARE(panel.selectedEntryKey(), selection);
        QCOMPARE(panel.visibleEntryKeys(), keys);

        panel.setElementLayout(NodeLibraryPanel::ElementLayout::Traditional);
        QTRY_COMPARE(view->visualItemRect(first).top(), view->visualItemRect(second).top());
        QCOMPARE(view->item(0), first);
        QCOMPARE(view->currentItem(), second);
        QCOMPARE(reset.size(), 0);
        QCOMPARE(removed.size(), 0);
        QCOMPARE(changed.size(), 0);
    }
    void layoutKeyboardNavigationFollowsItemGeometry_data() {
        QTest::addColumn<bool>("listLayout");
        QTest::newRow("traditional") << false;
        QTest::newRow("list") << true;
    }
    void layoutKeyboardNavigationFollowsItemGeometry() {
        QFETCH(bool, listLayout);
        NodeLibraryPanel panel(nullptr, QStringLiteral("layout-navigation-%1").arg(listLayout));
        panel.setElementLayout(listLayout ? NodeLibraryPanel::ElementLayout::List : NodeLibraryPanel::ElementLayout::Traditional);
        panel.resize(760, 760);
        panel.show();
        auto* view = panel.entryList();
        QTRY_VERIFY(view->viewport()->width() > 600);
        QVERIFY(view->dragEnabled());
        QVERIFY(!view->acceptDrops());
        QVERIFY(!view->viewport()->acceptDrops());
        QCOMPARE(view->movement(), QListView::Static);
        QCOMPARE(view->dragDropMode(), QAbstractItemView::DragOnly);
        QCOMPARE(view->defaultDropAction(), Qt::CopyAction);
        view->setFocus();
        view->setCurrentRow(0);
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        QTest::keyClick(view, listLayout ? Qt::Key_Down : Qt::Key_Right);
        QCOMPARE(view->currentRow(), 1);
        QCOMPARE(panel.selectedEntryKey(), view->item(1)->data(Qt::UserRole).toString());
        QTest::keyClick(view, listLayout ? Qt::Key_Up : Qt::Key_Left);
        QCOMPARE(view->currentRow(), 0);
        QTest::keyClick(view, Qt::Key_End);
        QCOMPARE(view->currentRow(), view->count() - 1);
        const auto lastRect = view->visualItemRect(view->currentItem());
        QVERIFY(view->viewport()->rect().intersects(lastRect));
        QCOMPARE(requested.size(), 0);
    }
    void layoutSwitchKeepsSearchFavoriteAndLiveDragPayload() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("layout-interactions"));
        panel.setCategory("generic");
        panel.setSearchText("media");
        panel.setFavorite("mediaScale", true);
        panel.setSourceMediaType(MediaType::video);
        panel.setShowAvailableOnly(true);
        auto* view = panel.entryList();
        const int row = panel.visibleEntryKeys().indexOf("mediaScale");
        QVERIFY(row >= 0);
        view->setCurrentRow(row);
        panel.setGenericMediaType(MediaType::image);
        auto* selected = view->currentItem();
        const auto keys = panel.visibleEntryKeys();
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel, [&panel] {
            QVERIFY(panel.confirmCreation(panel.activeCreationRequestId(), true));
        });
        QByteArray previousPayload;
        for (const auto mode : {NodeLibraryPanel::ElementLayout::List, NodeLibraryPanel::ElementLayout::Traditional}) {
            panel.setElementLayout(mode);
            QCOMPARE(view->currentItem(), selected);
            QCOMPARE(panel.selectedEntryKey(), QString("mediaScale"));
            QCOMPARE(panel.searchText(), QString("media"));
            QCOMPARE(panel.currentCategory(), QString("generic"));
            QCOMPARE(panel.visibleEntryKeys(), keys);
            QVERIFY(panel.isFavorite("mediaScale"));
            QVERIFY(panel.showAvailableOnly());
            QCOMPARE(panel.mediaTypeSelector()->currentData().toString(), QString("image"));
            QVERIFY(view->dragEnabled());
            QVERIFY(!view->acceptDrops());
            QVERIFY(!view->viewport()->acceptDrops());
            QCOMPARE(view->movement(), QListView::Static);
            QCOMPARE(view->dragDropMode(), QAbstractItemView::DragOnly);
            QCOMPARE(view->defaultDropAction(), Qt::CopyAction);
            QVERIFY(view->model()->mimeTypes().contains(NodeLibraryPanel::nodeMimeType));
            const std::unique_ptr<QMimeData> mime(view->model()->mimeData(view->selectionModel()->selectedIndexes()));
            QVERIFY(mime);
            QString key, type;
            QVariantMap params;
            QVERIFY(NodeLibraryPanel::decodeNodeMimeData(*mime, &key, &type, &params));
            QCOMPARE(key, QString("mediaScale"));
            QCOMPARE(type, QString("mediaScale"));
            QCOMPARE(params.value("media_type").toString(), QString("image"));
            const auto payload = mime->data(NodeLibraryPanel::nodeMimeType);
            if (!previousPayload.isEmpty()) QCOMPARE(payload, previousPayload);
            previousPayload = payload;
            const int count = panel.useCount("mediaScale");
            QVERIFY(panel.handleCanvasDrop(*mime, {15, 27}));
            QCOMPARE(panel.useCount("mediaScale"), count + 1);
            QCOMPARE(panel.selectedEntryKey(), QString("mediaScale"));
            selected = view->currentItem(); // Confirmed creation deliberately refreshes usage sorting.
        }
        QCOMPARE(requested.size(), 2);
        QCOMPARE(requested.last().at(1).toMap().value("media_type").toString(), QString("image"));
        QCOMPARE(requested.last().at(2).toPointF(), QPointF(15, 27));
        panel.setSearchText("裁剪");
        for (const auto mode : {NodeLibraryPanel::ElementLayout::List, NodeLibraryPanel::ElementLayout::Traditional}) {
            panel.setElementLayout(mode);
            QCOMPARE(panel.visibleEntryKeys(), QStringList{"mediaCrop"});
            QVERIFY(panel.isFavorite("mediaScale"));
        }
    }
    void layoutsReflowWithinNarrowViewportAndFollowLargeFont() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("layout-large-font"));
        panel.setPluginEntries({
            {"long", "plugin:long", QString(160, QLatin1Char('W')), "Long", QString(160, QLatin1Char('M')), "plugin", {}, {}},
            {"zh", "plugin:zh", "中文插件名称与说明", "Chinese", "长说明应在列表行中换行并保持完整显示。", "plugin", {}, {}},
            {"short", "plugin:short", "短", "Short", "短说明", "plugin", {}, {}}
        });
        panel.setCategory("plugin");
        panel.resize(760, 760);
        panel.show();
        auto* view = panel.entryList();
        QTRY_VERIFY(view->viewport()->width() > 600);
        for (const auto mode : {NodeLibraryPanel::ElementLayout::Traditional, NodeLibraryPanel::ElementLayout::List}) {
            panel.setElementLayout(mode);
            auto font = view->font();
            font.setPointSize(12);
            view->setFont(font);
            view->doItemsLayout();
            const int normalHeight = view->visualItemRect(view->item(0)).height();
            font.setPointSize(26);
            view->setFont(font); // Exercise runtime font change, including size-hint cache invalidation.
            QTRY_VERIFY(view->visualItemRect(view->item(0)).height() > normalHeight);
            const int lineCount = mode == NodeLibraryPanel::ElementLayout::List ? 2 : 1;
            QVERIFY(view->visualItemRect(view->item(0)).height() >= view->fontMetrics().height() * lineCount + 16);
            for (const int width : {280, 760, 260}) {
                panel.resize(width, 760);
                QTRY_VERIFY(view->visualItemRect(view->item(0)).right() < view->viewport()->width());
                for (int row = 0; row < view->count(); ++row) {
                    const auto rect = view->visualItemRect(view->item(row));
                    QVERIFY(rect.isValid());
                    QVERIFY(rect.left() >= 0);
                    QVERIFY(rect.right() < view->viewport()->width());
                    QVERIFY(!view->itemWidget(view->item(row)));
                    auto titleFont = view->font();
                    titleFont.setWeight(QFont::DemiBold);
                    const int textWidth = qMax(1, rect.width() - view->fontMetrics().height() - 34);
                    const int flags = Qt::TextWordWrap | Qt::TextWrapAnywhere;
                    const int titleHeight = QFontMetrics(titleFont).boundingRect(QRect(0, 0, textWidth, 100000),
                        flags, view->item(row)->data(Qt::UserRole + 1).toString()).height();
                    int expected = titleHeight + 16;
                    if (mode == NodeLibraryPanel::ElementLayout::List)
                        expected += view->fontMetrics().boundingRect(QRect(0, 0, textWidth, 100000),
                            flags, view->item(row)->data(Qt::UserRole + 2).toString()).height() + 6;
                    QVERIFY2(rect.height() >= expected, qPrintable(QStringLiteral("row %1 needs %2, has %3").arg(row).arg(expected).arg(rect.height())));
                }
                QCOMPARE(view->horizontalScrollBar()->maximum(), 0);
            }
        }
    }
    void compactDockKeepsGenericSelectionAndActionsVisible() {
        const auto previous = qApp->property("ffmpegpp.applicationLanguage");
        const auto restore = qScopeGuard([previous] { qApp->setProperty("ffmpegpp.applicationLanguage", previous); });
        qApp->setProperty("ffmpegpp.applicationLanguage", QStringLiteral("en"));
        NodeLibraryPanel panel(nullptr, QStringLiteral("compact-dock"));
        panel.setCategory("generic");
        panel.resize(260, 450);
        panel.show();
        auto* view = panel.entryList();
        auto* media = panel.mediaTypeSelector();
        auto* add = panel.findChild<QPushButton*>("library_create");
        auto* favorite = panel.findChild<QPushButton*>("library_favorite");
        QVERIFY(add && favorite);
        QTRY_VERIFY(view->viewport()->width() > 180);
        for (const auto& key : {"mediaConvert", "mediaCrop"}) {
            const auto* item = view->item(panel.visibleEntryKeys().indexOf(key));
            QVERIFY(item);
            const auto rect = view->visualItemRect(item);
            QVERIFY(rect.height() <= view->fontMetrics().height() + 20);
        }
        view->setCurrentRow(view->count() - 1);
        QTRY_VERIFY(media->isVisible() && add->isVisible() && favorite->isVisible());
        QVERIFY(favorite->text().isEmpty());
        QVERIFY(!favorite->icon().isNull());
        QCOMPARE(favorite->width(), favorite->height());
        QTRY_VERIFY(view->viewport()->rect().contains(view->visualItemRect(view->currentItem())));
        QVERIFY(!add->isEnabled());
        QVERIFY(view->height() >= 2 * view->fontMetrics().height());
        for (auto* control : QList<QWidget*>{media, add, favorite})
            QVERIFY(panel.rect().contains(QRect(control->mapTo(&panel, QPoint()), control->size())));
        panel.setGenericMediaType(MediaType::video);
        QVERIFY(add->isEnabled());
        QSignalSpy resets(view->model(), &QAbstractItemModel::modelReset);
        panel.setSearchText("media");
        resets.clear();
        panel.setCategory("video");
        QCOMPARE(resets.size(), 1);
        QVERIFY(panel.searchText().isEmpty());
        QVERIFY(media->isHidden());
    }
    void longPluginPreviewScrollsWithoutDisplacingResultsOrActions() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("compact-plugin"));
        const QString title(120, QLatin1Char('W'));
        const QString description(540, QLatin1Char('M'));
        panel.setPluginEntries({{"long", "plugin", title, "One", description, "plugin", {}, {}},
                                {"short", "plugin", "短", "Two", "短说明", "plugin", {}, {}}});
        panel.setCategory("plugin");
        panel.resize(260, 450);
        panel.show();
        auto* view = panel.entryList();
        auto* scroll = panel.findChild<QScrollArea*>("library_preview_scroll");
        auto* add = panel.findChild<QPushButton*>("library_create");
        auto* detail = panel.findChild<QLabel*>("library_preview_description");
        QVERIFY(add && scroll && detail);
        view->setCurrentRow(0);
        QTRY_VERIFY(scroll->verticalScrollBar()->maximum() > 0);
        QCOMPARE(scroll->horizontalScrollBar()->maximum(), 0);
        QCOMPARE(panel.previewTitle()->text(), title);
        QCOMPARE(detail->text(), description);
        for (auto* label : {panel.previewTitle(), detail})
            QTRY_VERIFY(label->height() >= label->heightForWidth(label->width()));
        QVERIFY(add->isVisible() && add->isEnabled());
        QVERIFY(view->height() > scroll->height());
        scroll->verticalScrollBar()->setValue(scroll->verticalScrollBar()->maximum());
        view->setCurrentRow(1);
        QTRY_COMPARE(scroll->verticalScrollBar()->maximum(), 0);
        QCOMPARE(scroll->verticalScrollBar()->value(), 0);
    }
    void layoutPreferenceIsConsumedWithoutLibraryPersistence() {
        const auto scope = QStringLiteral("layout-consumer");
        QSettings settings(QSettings::IniFormat, QSettings::UserScope, "FFmpeg++", "NodeLibrary-" + scope);
        settings.setValue("editor/elementLayout", "list");
        settings.setValue("unrelated", 37);
        settings.sync();
        const auto keys = settings.allKeys();
        NodeLibraryPanel panel(nullptr, scope);
        QCOMPARE(panel.elementLayout(), NodeLibraryPanel::ElementLayout::Traditional);
        panel.setElementLayout(NodeLibraryPanel::ElementLayout::List);
        panel.setElementLayout(NodeLibraryPanel::ElementLayout::Traditional);
        settings.sync();
        QCOMPARE(settings.allKeys(), keys);
        QCOMPARE(settings.value("editor/elementLayout").toString(), QString("list"));
        QCOMPARE(settings.value("unrelated").toInt(), 37);
    }

    void rejectedRequestDoesNotCountBeforeCommandAcknowledges() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("unconfirmed-repro"));
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        QVERIFY(panel.requestCreate(QStringLiteral("block:group"), {}));
        QCOMPARE(requested.size(), 1);
        QCOMPARE(panel.useCount(QStringLiteral("block:group")), 0);
    }
    void ordinaryContextDoesNotListContainerOperations() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("container-repro"));
        panel.setCategory(QStringLiteral("container"));
        QVERIFY(panel.visibleEntryKeys().isEmpty());
        QVERIFY(!panel.requestCreate(QStringLiteral("concatMedia"), {}));
    }
    void contextChangesPreserveQueryAndRejectStaleContainerDrag() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("context-switch"));
        panel.setCategory("container");
        panel.setSearchText("图片");
        panel.setContainerContext(true);
        QCOMPARE(panel.visibleEntryKeys(), QStringList{"imageToVideo"});
        QVERIFY(panel.isContainerContext());
        std::unique_ptr<QMimeData> mime(NodeLibraryPanel::createNodeMimeData("imageToVideo", "imageToVideo"));
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        QVERIFY(panel.handleCanvasDrop(*mime, {}));
        QCOMPARE(requested.size(), 1);
        panel.setContainerContext(false);
        QCOMPARE(panel.currentCategory(), QString("container"));
        QCOMPARE(panel.searchText(), QString("图片"));
        QVERIFY(panel.visibleEntryKeys().isEmpty());
        QVERIFY(!panel.handleCanvasDrop(*mime, {}));
        QVERIFY(!panel.requestCreate("imageToVideo", {}));
        QVERIFY(!panel.requestCreate("concatMedia", {}));
        QCOMPARE(requested.size(), 1);
        panel.setContainerContext(true);
        panel.setSearchText({});
        QCOMPARE(panel.visibleEntryKeys().size(), 2);
        QVERIFY(panel.requestCreate("concatMedia", {}));
        panel.setCategory("audio");
        QVERIFY(panel.searchText().isEmpty());
    }
    void availableCheckboxHasPublicStateAndExplainsCatalogueLimit() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("available-ui"));
        auto* check = panel.findChild<QCheckBox*>("library_available_only");
        QVERIFY(check);
        QVERIFY(!panel.showAvailableOnly());
        check->click();
        QVERIFY(panel.showAvailableOnly());
        QVERIFY(check->toolTip().contains("仍需检查连线和整图"));
        panel.setShowAvailableOnly(false);
        QVERIFY(!check->isChecked());
    }
    void reachableFilterMatchesFlutterGlobalClosure_data() {
        QTest::addColumn<int>("source");
        QTest::newRow("video-via-extract-audio-and-spectrum") << static_cast<int>(MediaType::video);
        QTest::newRow("audio-via-spectrum-and-image-to-video") << static_cast<int>(MediaType::audio);
        QTest::newRow("ordinary-image-global-image-to-video-entrance") << static_cast<int>(MediaType::image);
    }
    void reachableFilterMatchesFlutterGlobalClosure() {
        QFETCH(int, source);
        NodeLibraryPanel panel(nullptr, QStringLiteral("closure-%1").arg(source));
        panel.setSourceMediaType(static_cast<MediaType>(source));
        panel.setShowAvailableOnly(true);
        QVERIFY(panel.showAvailableOnly());
        for (const auto& category : {"video", "audio", "image", "generic", "control"}) {
            panel.setCategory(category);
            const auto filtered = panel.visibleEntryKeys();
            QVERIFY(!filtered.isEmpty());
            panel.setShowAvailableOnly(false);
            QCOMPARE(filtered, panel.visibleEntryKeys()); // All three media are reachable in the baseline.
            panel.setShowAvailableOnly(true);
        }
        panel.setCategory("video");
        QVERIFY(panel.visibleEntryKeys().contains("extractAudio"));
        panel.setCategory("audio");
        QVERIFY(panel.visibleEntryKeys().contains("audioVolume"));
        QVERIFY(panel.visibleEntryKeys().contains("audioSpectrum"));
        panel.setSearchText("倒放");
        panel.setSourceMediaTypes({MediaType::audio, MediaType::image});
        QCOMPARE(panel.searchText(), QString("倒放"));
        QCOMPARE(panel.visibleEntryKeys(), QStringList{"audioReverse"});
        panel.setSourceMediaType(std::nullopt);
        QCOMPARE(panel.visibleEntryKeys(), QStringList{"audioReverse"});
        panel.setCategory("container");
        QVERIFY(panel.visibleEntryKeys().isEmpty());
        panel.setContainerContext(true);
        QCOMPARE(panel.visibleEntryKeys().size(), 2);
    }
    void confirmationIsCorrelatedOnceAndSurvivesRealUndoRedo() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("ack-command"));
        ffmpegpp::commands::GraphCommandStack commands;
        quint64 request = 0;
        bool accept = false;
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel,
                [&](const QString& type, const QVariantMap&, const QPointF& point) {
            request = panel.activeCreationRequestId();
            QVERIFY(request != 0);
            if (!accept) return; // Command cancellation or rejection.
            const auto parsed = ffmpegpp::model::pipelineTypeFromName(type.toStdString());
            QVERIFY(parsed.has_value());
            const bool ok = commands.edit([&](auto& graph) {
                graph.nodes.emplace_back(QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString(), *parsed,
                    ffmpegpp::model::Json::object(), point.x(), point.y());
            });
            QVERIFY(panel.confirmCreation(request, ok));
        });
        QVERIFY(panel.requestCreate("block:group", {}));
        const auto cancelled = request;
        QCOMPARE(panel.activeCreationRequestId(), quint64{0});
        QCOMPARE(panel.useCount("block:group"), 0);
        QVERIFY(panel.confirmCreation(cancelled, false));
        QVERIFY(!panel.confirmCreation(cancelled, true));
        QVERIFY(!panel.confirmCreation(0, true));
        accept = true;
        QVERIFY(panel.requestCreate("videoReverse", {1, 2}));
        const auto created = request;
        QVERIFY(created != cancelled);
        QCOMPARE(commands.graph().nodes.size(), std::size_t{1});
        QCOMPARE(panel.useCount("videoReverse"), 1);
        QVERIFY(!panel.confirmCreation(created, true));
        QVERIFY(commands.undo());
        QVERIFY(commands.graph().nodes.empty());
        QVERIFY(commands.redo());
        QCOMPARE(commands.graph().nodes.size(), std::size_t{1});
        QCOMPARE(panel.useCount("videoReverse"), 1);
        NodeLibraryPanel persisted(nullptr, QStringLiteral("ack-command"));
        QCOMPARE(persisted.useCount("videoReverse"), 1);
        QCOMPARE(persisted.useCount("block:group"), 0);
    }
    void deferredAndNestedConfirmationsKeepRequestIdentity() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("nested-ack"));
        quint64 outer = 0, inner = 0;
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel,
                [&](const QString& type, const QVariantMap&, const QPointF&) {
            if (type == "videoReverse") {
                outer = panel.activeCreationRequestId();
                QVERIFY(panel.requestCreate("audioReverse", {}));
                QCOMPARE(panel.activeCreationRequestId(), outer);
            } else {
                inner = panel.activeCreationRequestId();
            }
        });
        QVERIFY(panel.requestCreate("videoReverse", {}));
        QVERIFY(outer != 0 && inner != 0 && outer != inner);
        QCOMPARE(panel.activeCreationRequestId(), quint64{0});
        QCOMPARE(panel.useCount("videoReverse"), 0);
        QCOMPARE(panel.useCount("audioReverse"), 0);
        QVERIFY(panel.confirmCreation(inner, true));
        QVERIFY(panel.confirmCreation(outer, false));
        QCOMPARE(panel.useCount("videoReverse"), 0);
        QCOMPARE(panel.useCount("audioReverse"), 1);
    }
    void searchIsScopedToCategoryAndCategoryChangeClearsQuery() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("search"));
        panel.setCategory(QStringLiteral("audio"));
        panel.setSearchText(QStringLiteral("倒放"));
        QCOMPARE(panel.visibleEntryKeys(), QStringList{QStringLiteral("audioReverse")});
        panel.setSearchText(QStringLiteral("Audio Reverse"));
        QCOMPARE(panel.visibleEntryKeys(), QStringList{QStringLiteral("audioReverse")});
        panel.setSearchText(QStringLiteral("audioReverse"));
        QCOMPARE(panel.visibleEntryKeys(), QStringList{QStringLiteral("audioReverse")});
        panel.setCategory(QStringLiteral("video"));
        QVERIFY(panel.searchText().isEmpty());
        panel.setSearchText(QStringLiteral("倒放"));
        QCOMPARE(panel.visibleEntryKeys(), QStringList{QStringLiteral("videoReverse")});
    }
    void languageChangesRefreshBuiltinEntryTextAndPreservePluginData() {
        const auto previousLanguage = qApp->property("ffmpegpp.applicationLanguage");
        const auto restoreLanguage = qScopeGuard([previousLanguage] {
            qApp->setProperty("ffmpegpp.applicationLanguage", previousLanguage);
        });
        qApp->setProperty("ffmpegpp.applicationLanguage", QStringLiteral("zh"));
        NodeLibraryPanel panel(nullptr, QStringLiteral("entry-language"));
        panel.setSearchText("倒放");
        panel.entryList()->setCurrentRow(0);
        auto* description = panel.findChild<QLabel*>("library_preview_description");
        QVERIFY(description);
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        const auto switchLanguage = [&panel](const QString& language) {
            qApp->setProperty("ffmpegpp.applicationLanguage", language);
            QEvent change(QEvent::LanguageChange);
            QCoreApplication::sendEvent(&panel, &change);
        };
        for (const auto layout : {NodeLibraryPanel::ElementLayout::Traditional, NodeLibraryPanel::ElementLayout::List}) {
            panel.setElementLayout(layout);
            for (const bool english : {true, false}) {
                switchLanguage(english ? "en" : "zh");
                const auto name = english ? QStringLiteral("Video Reverse") : QStringLiteral("视频倒放");
                const auto detail = english ? QStringLiteral("Reverse video playback.") : QStringLiteral("反转视频播放顺序。");
                QCOMPARE(panel.searchText(), QString("倒放"));
                QCOMPARE(panel.selectedEntryKey(), QString("videoReverse"));
                auto* item = panel.entryList()->currentItem();
                QVERIFY(item);
                QCOMPARE(panel.entryList()->accessibleName(), english ? QStringLiteral("Node list") : QStringLiteral("节点列表"));
                QVERIFY(panel.entryList()->accessibleDescription().contains(english ? "arrow keys" : "方向键"));
                QCOMPARE(item->text(), name + QLatin1Char(' ') + detail);
                QCOMPARE(item->data(Qt::UserRole + 1).toString(), name);
                QCOMPARE(item->data(Qt::UserRole + 2).toString(), detail);
                QCOMPARE(item->data(Qt::AccessibleTextRole).toString(), name);
                QVERIFY(item->data(Qt::AccessibleDescriptionRole).toString().contains(detail));
                QVERIFY(item->toolTip().contains(detail));
                QCOMPARE(panel.previewTitle()->text(), name);
                QCOMPARE(description->text(), detail);
            }
        }
        panel.setPluginEntries({{"custom", "plugin", "自定义", "Custom", "原始说明", "plugin", {}, {}}});
        panel.setCategory("plugin");
        panel.entryList()->setCurrentRow(0);
        switchLanguage("en");
        QVERIFY(panel.entryList()->currentItem());
        QCOMPARE(panel.entryList()->currentItem()->text(), QString("自定义 原始说明"));
        QCOMPARE(panel.previewTitle()->text(), QString("自定义"));
        QCOMPARE(requested.size(), 0);
    }
    void emptySearchCanBeClearedWithoutCreatingANode() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("empty-search-recovery"));
        panel.resize(360, 700);
        panel.show();
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        panel.setSearchText(QStringLiteral("no-such-node-91"));
        QVERIFY(panel.visibleEntryKeys().isEmpty());
        auto* clear = panel.findChild<QPushButton*>("library_clear_search");
        auto* description = panel.findChild<QLabel*>("library_empty_description");
        QVERIFY(clear);
        QVERIFY(description);
        QTRY_VERIFY(clear->isVisible());
        QVERIFY(description->text().contains(QStringLiteral("当前分类")));
        QTest::mouseClick(clear, Qt::LeftButton);
        QVERIFY(panel.searchText().isEmpty());
        QVERIFY(!panel.visibleEntryKeys().isEmpty());
        QVERIFY(panel.entryList()->isVisible());
        QCOMPARE(requested.size(), 0);
        panel.setCategory("container");
        QVERIFY(description->text().contains(QStringLiteral("容器工作流")));
    }
    void createActionRequiresAGenericMediaTypeAndKeepsAcknowledgement() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("create-action"));
        panel.setCategory("generic");
        const int row = panel.visibleEntryKeys().indexOf("mediaScale");
        QVERIFY(row >= 0);
        panel.entryList()->setCurrentRow(row);
        auto* create = panel.findChild<QPushButton*>("library_create");
        QVERIFY(create);
        QVERIFY(!create->isEnabled());
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        panel.setGenericMediaType(MediaType::image);
        QVERIFY(create->isEnabled());
        quint64 request = 0;
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel, [&] {
            request = panel.activeCreationRequestId();
        });
        create->click();
        QCOMPARE(requested.size(), 1);
        QCOMPARE(requested.first().at(1).toMap().value("media_type").toString(), QString("image"));
        QCOMPARE(panel.useCount("mediaScale"), 0);
        QVERIFY(panel.confirmCreation(request, true));
        QCOMPARE(panel.useCount("mediaScale"), 1);
        QVERIFY(create->isEnabled());
    }
    void keyboardSearchSelectsAndEnterCreatesExactlyOnce_data() {
        QTest::addColumn<bool>("listLayout");
        QTest::newRow("traditional") << false;
        QTest::newRow("list") << true;
    }
    void keyboardSearchSelectsAndEnterCreatesExactlyOnce() {
        QFETCH(bool, listLayout);
        NodeLibraryPanel panel(nullptr, QStringLiteral("keyboard-create-%1").arg(listLayout));
        panel.setElementLayout(listLayout ? NodeLibraryPanel::ElementLayout::List : NodeLibraryPanel::ElementLayout::Traditional);
        panel.setSceneCenter({21, 34});
        panel.setSearchText("videoReverse");
        panel.resize(360, 700);
        panel.show();
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        panel.searchEditor()->setFocus();
        QTest::keyClick(panel.searchEditor(), Qt::Key_Return);
        QCOMPARE(panel.selectedEntryKey(), QString("videoReverse"));
        QCOMPARE(requested.size(), 0);
        QTest::keyClick(panel.entryList(), Qt::Key_Return);
        QCOMPARE(requested.size(), 1);
        QCOMPARE(requested.first().at(2).toPointF(), QPointF(21, 34));
        QCOMPARE(panel.useCount("videoReverse"), 0);
    }
    void previewDoesNotCountAndDoubleClickRequestUsesCanvasCenter_data() {
        QTest::addColumn<bool>("listLayout");
        QTest::newRow("traditional") << false;
        QTest::newRow("list") << true;
    }
    void previewDoesNotCountAndDoubleClickRequestUsesCanvasCenter() {
        QFETCH(bool, listLayout);
        NodeLibraryPanel panel(nullptr, QStringLiteral("preview-%1").arg(listLayout));
        panel.setElementLayout(listLayout ? NodeLibraryPanel::ElementLayout::List : NodeLibraryPanel::ElementLayout::Traditional);
        panel.setSceneCenter(QPointF(40.0, 60.0));
        panel.setCategory(QStringLiteral("video"));
        const int row = panel.visibleEntryKeys().indexOf(QStringLiteral("videoReverse"));
        QVERIFY(row >= 0);
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        QVERIFY(requested.isValid());
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel, [&panel] {
            QVERIFY(panel.confirmCreation(panel.activeCreationRequestId(), true));
        });
        panel.resize(360, 560);
        panel.show();
        QTRY_VERIFY(panel.entryList()->isVisible());
        panel.entryList()->scrollToItem(panel.entryList()->item(row));
        QCoreApplication::processEvents();
        const auto rect = panel.entryList()->visualItemRect(panel.entryList()->item(row));
        QVERIFY(rect.isValid());
        QTest::mouseClick(panel.entryList()->viewport(), Qt::LeftButton, Qt::NoModifier, rect.center());
        QCOMPARE(panel.previewTitle()->text(), QStringLiteral("视频倒放"));
        QCOMPARE(panel.useCount(QStringLiteral("videoReverse")), 0);
        QTest::mouseDClick(panel.entryList()->viewport(), Qt::LeftButton, Qt::NoModifier, rect.center());
        QCOMPARE(panel.useCount(QStringLiteral("videoReverse")), 1);
        QCOMPARE(requested.size(), 1);
        const auto args = requested.takeFirst();
        QCOMPARE(args.at(0).toString(), QStringLiteral("videoReverse"));
        QCOMPARE(args.at(2).toPointF(), QPointF(40.0, 60.0));
    }
    void dragMimeCarriesTypeParamsAndDropPosition() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("drop"));
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel, [&panel] {
            QVERIFY(panel.confirmCreation(panel.activeCreationRequestId(), true));
        });
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        std::unique_ptr<QMimeData> mime(NodeLibraryPanel::createNodeMimeData(
            QStringLiteral("audioReverse"), QStringLiteral("audioReverse"),
            {{QStringLiteral("quality"), QStringLiteral("high")}}));
        QVERIFY(mime->hasFormat(QString::fromLatin1(NodeLibraryPanel::nodeMimeType)));
        QString key, type;
        QVariantMap params;
        QVERIFY(NodeLibraryPanel::decodeNodeMimeData(*mime, &key, &type, &params));
        QCOMPARE(key, QStringLiteral("audioReverse"));
        QCOMPARE(type, QStringLiteral("audioReverse"));
        QCOMPARE(params.value(QStringLiteral("quality")).toString(), QStringLiteral("high"));
        const QPointF drop(127.5, -22.0);
        QVERIFY(panel.handleCanvasDrop(*mime, drop));
        QCOMPARE(panel.useCount(QStringLiteral("audioReverse")), 1);
        QCOMPARE(requested.size(), 1);
        const auto args = requested.takeFirst();
        QCOMPARE(args.at(0).toString(), QStringLiteral("audioReverse"));
        QCOMPARE(args.at(1).toMap().value(QStringLiteral("quality")).toString(), QStringLiteral("high"));
        QCOMPARE(args.at(2).toPointF(), drop);
        std::unique_ptr<QMimeData> spoof(NodeLibraryPanel::createNodeMimeData(
            QStringLiteral("audioReverse"), QStringLiteral("videoReverse")));
        QVERIFY(!panel.handleCanvasDrop(*spoof, drop));
    }
    void realMimeDropWaitsForSuccessAndRejectsInvalidPayloads() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("real-drop"));
        LibraryDropTarget target(panel);
        target.resize(300, 200);
        target.show();
        quint64 request = 0;
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel, [&] { request = panel.activeCreationRequestId(); });
        const auto deliver = [&](const QMimeData& mime) {
            QDragEnterEvent enter({12, 34}, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
            QApplication::sendEvent(&target, &enter);
            QDropEvent drop({12, 34}, Qt::CopyAction, &mime, Qt::LeftButton, Qt::NoModifier);
            QApplication::sendEvent(&target, &drop);
            return drop.isAccepted();
        };
        std::unique_ptr<QMimeData> mime(NodeLibraryPanel::createNodeMimeData("audioVolume", "audioVolume", {{"volume", -3}}));
        QVERIFY(deliver(*mime));
        QCOMPARE(requested.size(), 1);
        QCOMPARE(requested.last().at(2).toPointF(), QPointF(12, 34));
        QCOMPARE(panel.useCount("audioVolume"), 0);
        QVERIFY(panel.confirmCreation(request, false));
        QCOMPARE(panel.useCount("audioVolume"), 0);
        QVERIFY(deliver(*mime));
        QVERIFY(panel.confirmCreation(request, true));
        QVERIFY(!panel.confirmCreation(request, true));
        QCOMPARE(panel.useCount("audioVolume"), 1);
        const auto calls = requested.size();
        QMimeData invalid;
        invalid.setData(NodeLibraryPanel::nodeMimeType, "{broken");
        QVERIFY(!deliver(invalid));
        invalid.setData(NodeLibraryPanel::nodeMimeType, R"({"version":2,"key":"audioVolume","type":"audioVolume","params":{}})");
        QVERIFY(!deliver(invalid));
        invalid.setData(NodeLibraryPanel::nodeMimeType, R"({"version":1.5,"key":"audioVolume","type":"audioVolume","params":{}})");
        QVERIFY(!deliver(invalid));
        invalid.setData(NodeLibraryPanel::nodeMimeType, R"({"version":1,"key":"audioVolume","type":"audioVolume","params":[]})");
        QVERIFY(!deliver(invalid));
        for (const auto& key : {"concatMedia", "imageToVideo", "unknown", "imageConvert"}) {
            std::unique_ptr<QMimeData> disabled(NodeLibraryPanel::createNodeMimeData(key, key));
            QVERIFY(!deliver(*disabled));
        }
        std::unique_ptr<QMimeData> generic(NodeLibraryPanel::createNodeMimeData("mediaScale", "mediaScale", {{"media_type", "audio"}}));
        QVERIFY(!deliver(*generic));
        std::unique_ptr<QMimeData> gate(NodeLibraryPanel::createNodeMimeData("gate:and", "gate:and", {{"gate_type", "or"}}));
        QVERIFY(!deliver(*gate));
        QCOMPARE(requested.size(), calls);
    }
    void enabledPluginCatalogIsOnlyAuthority() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("plugin-authority"));
        panel.setShowAvailableOnly(true);
        panel.setSourceMediaType(MediaType::image);
        panel.setCategory("plugin");
        const QVariantMap identity{{"plugin_id", "enabled"}, {"node_id", "effect"}};
        const NodeLibraryEntry entry{"plugin:enabled/effect", "plugin", "效果", "Effect", "", "plugin", identity, {}};
        panel.setPluginEntries({entry});
        QCOMPARE(panel.visibleEntryKeys(), QStringList{entry.key});
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        std::unique_ptr<QMimeData> spoof(NodeLibraryPanel::createNodeMimeData(entry.key, entry.type, {{"plugin_id", "disabled"}}));
        QVERIFY(!panel.handleCanvasDrop(*spoof, {}));
        std::unique_ptr<QMimeData> valid(NodeLibraryPanel::createNodeMimeData(entry.key, entry.type, identity));
        QVERIFY(panel.handleCanvasDrop(*valid, {}));
        QCOMPARE(requested.size(), 1);
        panel.setPluginEntries({});
        QVERIFY(panel.visibleEntryKeys().isEmpty());
        QVERIFY(!panel.handleCanvasDrop(*valid, {}));
        QVERIFY(!panel.requestCreate(entry.key, {}));
        QCOMPARE(requested.size(), 1);
    }
    void genericMediaSelectionDisablesUnsupportedAndIsRequired() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("generic"));
        panel.setCategory(QStringLiteral("generic"));
        const int row = panel.visibleEntryKeys().indexOf(QStringLiteral("mediaScale"));
        QVERIFY(row >= 0);
        panel.entryList()->setCurrentRow(row);
        auto* media = panel.mediaTypeSelector();
        QVERIFY(!media->isHidden());
        const int audioIndex = media->findData(QStringLiteral("audio"));
        const int videoIndex = media->findData(QStringLiteral("video"));
        QVERIFY(audioIndex >= 0 && videoIndex >= 0);
        QVERIFY(!media->model()->flags(media->model()->index(audioIndex, 0)).testFlag(Qt::ItemIsEnabled));
        QVERIFY(media->model()->flags(media->model()->index(videoIndex, 0)).testFlag(Qt::ItemIsEnabled));
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        QVERIFY(!panel.requestCreate(QStringLiteral("mediaScale"), QPointF(1, 2)));
        panel.setGenericMediaType(MediaType::video);
        QVERIFY(panel.requestCreate(QStringLiteral("mediaScale"), QPointF(1, 2)));
        QCOMPARE(requested.size(), 1);
        QCOMPARE(requested.takeFirst().at(1).toMap().value(QStringLiteral("media_type")).toString(), QStringLiteral("video"));
    }
    void sortOrderUsesFavoritesRecentUsageNameAndStableKey() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("sorting"));
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel, [&panel] {
            QVERIFY(panel.confirmCreation(panel.activeCreationRequestId(), true));
        });
        panel.setCategory(QStringLiteral("video"));
        for (int i = 0; i < 3; ++i) QVERIFY(panel.requestCreate(QStringLiteral("avProcess"), QPointF()));
        QVERIFY(panel.requestCreate(QStringLiteral("subtitle"), QPointF()));
        // These six displace the older types from Flutter's six-entry recent list.
        for (const auto& key : {"videoFade", "videoFrameRate", "videoReverse", "extractAudio", "frame", "clip"})
            QVERIFY(panel.requestCreate(QString::fromLatin1(key), QPointF()));
        panel.setFavorite(QStringLiteral("videoFade"), true);
        const auto keys = panel.visibleEntryKeys();
        QCOMPARE(keys.first(), QStringLiteral("videoFade")); // Favorite outranks recency.
        QCOMPARE(keys.indexOf(QStringLiteral("clip")), 1); // Most recent is first among non-favourites.
        QVERIFY(keys.indexOf(QStringLiteral("avProcess")) < keys.indexOf(QStringLiteral("subtitle")));

        QVector<NodeLibraryEntry> duplicateLabels{
            {QStringLiteral("zeta-key"), QStringLiteral("plugin:z"), QStringLiteral("插件甲"), QStringLiteral("Same"), QStringLiteral("z"), QStringLiteral("plugin"), {}, {}},
            {QStringLiteral("alpha-key"), QStringLiteral("plugin:a"), QStringLiteral("插件乙"), QStringLiteral("Same"), QStringLiteral("a"), QStringLiteral("plugin"), {}, {}},
            {QStringLiteral("last-key"), QStringLiteral("plugin:last"), QStringLiteral("插件丙"), QStringLiteral("Zulu"), QStringLiteral("last"), QStringLiteral("plugin"), {}, {}},
            {QStringLiteral("first-key"), QStringLiteral("plugin:first"), QStringLiteral("插件丁"), QStringLiteral("Alpha"), QStringLiteral("first"), QStringLiteral("plugin"), {}, {}}
        };
        panel.setPluginEntries(duplicateLabels);
        panel.setCategory(QStringLiteral("plugin"));
        QCOMPARE(panel.visibleEntryKeys(), (QStringList{QStringLiteral("first-key"), QStringLiteral("alpha-key"), QStringLiteral("zeta-key"), QStringLiteral("last-key")}));
    }
    void alternatingEditsShareCountsFavoritesAndRecentOrderWithinScope() {
        const auto scope = QStringLiteral("alternating-edits");
        NodeLibraryPanel first(nullptr, scope), second(nullptr, scope);
        NodeLibraryPanel other(nullptr, QStringLiteral("separate-edits"));
        for (auto* panel : {&first, &second}) {
            connect(panel, &NodeLibraryPanel::nodeRequested, panel, [panel] {
                QVERIFY(panel->confirmCreation(panel->activeCreationRequestId(), true));
            });
        }
        QSignalSpy firstChanged(&first, &NodeLibraryPanel::usageCountsChanged);
        QSignalSpy secondChanged(&second, &NodeLibraryPanel::usageCountsChanged);
        QSignalSpy otherChanged(&other, &NodeLibraryPanel::usageCountsChanged);
        QVERIFY(first.requestCreate("videoReverse", {}));
        QCOMPARE(second.useCount("videoReverse"), 1);
        second.setFavorite("clip", true);
        QVERIFY(first.isFavorite("clip"));
        QVERIFY(second.requestCreate("videoFade", {}));
        first.setFavorite("frame", true);
        QVERIFY(first.requestCreate("videoReverse", {}));
        second.setFavorite("clip", false);
        QCOMPARE(firstChanged.size(), 3);
        QCOMPARE(secondChanged.size(), 3);
        QCOMPARE(otherChanged.size(), 0);
        QVERIFY(!other.usageStatistics().hasData);
        QVERIFY(!other.isFavorite("frame"));

        NodeLibraryPanel reopened(nullptr, scope);
        for (auto* panel : {&first, &second, &reopened}) {
            QCOMPARE(panel->useCount("videoReverse"), 2);
            QCOMPARE(panel->useCount("videoFade"), 1);
            QCOMPARE(panel->usageStatistics().totalUses, qint64{3});
            QVERIFY(panel->isFavorite("frame"));
            QVERIFY(!panel->isFavorite("clip"));
            QCOMPARE(panel->visibleEntryKeys().mid(0, 3), (QStringList{"frame", "videoReverse", "videoFade"}));
        }
        QVERIFY(second.resetUsageCounts());
        QVERIFY(first.requestCreate("videoFade", {}));
        QCOMPARE(second.useCount("videoReverse"), 0);
        QCOMPARE(reopened.useCount("videoFade"), 1);
        QVERIFY(reopened.isFavorite("frame"));
    }
    void resetUsageClearsOnlyCountsAndPersistsWithoutChangingRecentOrder() {
        const auto scope = QStringLiteral("counts-reset");
        NodeLibraryPanel panel(nullptr, scope);
        connect(&panel, &NodeLibraryPanel::nodeRequested, &panel, [&panel] {
            QVERIFY(panel.confirmCreation(panel.activeCreationRequestId(), true));
        });
        QSignalSpy changed(&panel, &NodeLibraryPanel::usageCountsChanged);
        QVERIFY(panel.requestCreate("videoReverse", {}));
        QVERIFY(panel.requestCreate("videoReverse", {}));
        QVERIFY(panel.requestCreate("videoFade", {}));
        panel.setFavorite("videoReverse", true);
        QCOMPARE(panel.usageStatistics().nodeTypes, qsizetype{2});
        QCOMPARE(panel.usageStatistics().totalUses, qint64{3});
        QVERIFY(panel.usageStatistics().hasData);
        QCOMPARE(changed.size(), 3);
        QSettings before(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("FFmpeg++"),
                         QStringLiteral("NodeLibrary-%1").arg(scope));
        before.setValue("unrelated", "keep");
        before.sync();
        const auto favorites = before.value("favorites");
        const auto recent = before.value("recentSequence");
        const auto sequence = before.value("nextSequence");
        panel.setCategory("video");
        panel.setSearchText("倒放");
        NodeLibraryPanel peer(nullptr, scope);
        QCOMPARE(peer.useCount("videoReverse"), 2);
        QSignalSpy peerChanged(&peer, &NodeLibraryPanel::usageCountsChanged);
        QVERIFY(panel.resetUsageCounts());
        QCOMPARE(peer.useCount("videoReverse"), 0);
        QCOMPARE(peerChanged.size(), 1);
        QCOMPARE(changed.size(), 4);
        QCOMPARE(panel.useCount("videoReverse"), 0);
        QCOMPARE(panel.usageStatistics().totalUses, qint64{0});
        QVERIFY(!panel.usageStatistics().hasData);
        QCOMPARE(panel.currentCategory(), QString("video"));
        QCOMPARE(panel.searchText(), QString("倒放"));
        before.sync();
        QCOMPARE(before.value("favorites"), favorites);
        QCOMPARE(before.value("recentSequence"), recent);
        QCOMPARE(before.value("nextSequence"), sequence);
        QCOMPARE(before.value("unrelated").toString(), QString("keep"));
        QVERIFY(before.value("usageCounts").toMap().isEmpty());
        NodeLibraryPanel restored(nullptr, scope);
        QCOMPARE(restored.useCount("videoReverse"), 0);
        QVERIFY(restored.isFavorite("videoReverse"));
        restored.setCategory("video");
        const auto order = restored.visibleEntryKeys();
        QCOMPARE(order.at(0), QString("videoReverse"));
        QCOMPARE(order.at(1), QString("videoFade"));
        connect(&restored, &NodeLibraryPanel::nodeRequested, &restored, [&restored] {
            QVERIFY(restored.confirmCreation(restored.activeCreationRequestId(), true));
        });
        QVERIFY(restored.requestCreate("videoReverse", {}));
        QCOMPARE(restored.useCount("videoReverse"), 1);
    }

    void favoritesPersistAcrossPanelInstances() {
        {
            NodeLibraryPanel first(nullptr, QStringLiteral("favorites-persist"));
            first.setFavorite(QStringLiteral("videoReverse"), true);
            QVERIFY(first.isFavorite(QStringLiteral("videoReverse")));
        }
        NodeLibraryPanel second(nullptr, QStringLiteral("favorites-persist"));
        QVERIFY(second.isFavorite(QStringLiteral("videoReverse")));
        second.setCategory(QStringLiteral("video"));
        QCOMPARE(second.visibleEntryKeys().first(), QStringLiteral("videoReverse"));
    }
    void dockIsHiddenByDefaultAndSupportsDockFloatAndToggle() {
        QMainWindow window;
        auto* panel = new NodeLibraryPanel(&window, QStringLiteral("dock"));
        window.addDockWidget(Qt::LeftDockWidgetArea, panel);
        QVERIFY(panel->isHidden());
        QVERIFY(panel->features().testFlag(QDockWidget::DockWidgetClosable));
        QVERIFY(panel->features().testFlag(QDockWidget::DockWidgetMovable));
        QVERIFY(panel->features().testFlag(QDockWidget::DockWidgetFloatable));
        QVERIFY(panel->allowedAreas().testFlag(Qt::LeftDockWidgetArea));
        QVERIFY(panel->allowedAreas().testFlag(Qt::RightDockWidgetArea));
        QVERIFY(panel->toggleViewAction());
        window.show();
        panel->toggleViewAction()->trigger();
        QVERIFY(panel->isVisible());
        panel->setFloating(true);
        QVERIFY(panel->isFloating());
        panel->setFloating(false);
        panel->toggleViewAction()->trigger();
        QVERIFY(panel->isHidden());
    }
private:
    QTemporaryDir settingsDir_;
};

QTEST_MAIN(LibraryPanelTest)
#include "library_panel_test.moc"
