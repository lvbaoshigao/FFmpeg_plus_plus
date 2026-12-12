#include "library_panel.hpp"
#include "commands.hpp"

#include <QComboBox>
#include <QDockWidget>
#include <QCheckBox>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QLabel>
#include <QListWidget>
#include <QMainWindow>
#include <QMimeData>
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
    void rejectedRequestDoesNotCountBeforeCommandAcknowledges() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("unconfirmed-repro"));
        QSignalSpy requested(&panel, &NodeLibraryPanel::nodeRequested);
        QVERIFY(panel.requestCreate(QStringLiteral("block:group"), {}));
        QCOMPARE(requested.count(), 1);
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
        QCOMPARE(requested.count(), 1);
        panel.setContainerContext(false);
        QCOMPARE(panel.currentCategory(), QString("container"));
        QCOMPARE(panel.searchText(), QString("图片"));
        QVERIFY(panel.visibleEntryKeys().isEmpty());
        QVERIFY(!panel.handleCanvasDrop(*mime, {}));
        QVERIFY(!panel.requestCreate("imageToVideo", {}));
        QVERIFY(!panel.requestCreate("concatMedia", {}));
        QCOMPARE(requested.count(), 1);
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
    void previewDoesNotCountAndDoubleClickRequestUsesCanvasCenter() {
        NodeLibraryPanel panel(nullptr, QStringLiteral("preview"));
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
        const auto rect = panel.entryList()->visualItemRect(panel.entryList()->item(row));
        QVERIFY(rect.isValid());
        QTest::mouseClick(panel.entryList()->viewport(), Qt::LeftButton, Qt::NoModifier, rect.center());
        QCOMPARE(panel.previewTitle()->text(), QStringLiteral("视频倒放"));
        QCOMPARE(panel.useCount(QStringLiteral("videoReverse")), 0);
        QTest::mouseDClick(panel.entryList()->viewport(), Qt::LeftButton, Qt::NoModifier, rect.center());
        QCOMPARE(panel.useCount(QStringLiteral("videoReverse")), 1);
        QCOMPARE(requested.count(), 1);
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
        QCOMPARE(requested.count(), 1);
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
        QCOMPARE(requested.count(), 1);
        QCOMPARE(requested.last().at(2).toPointF(), QPointF(12, 34));
        QCOMPARE(panel.useCount("audioVolume"), 0);
        QVERIFY(panel.confirmCreation(request, false));
        QCOMPARE(panel.useCount("audioVolume"), 0);
        QVERIFY(deliver(*mime));
        QVERIFY(panel.confirmCreation(request, true));
        QVERIFY(!panel.confirmCreation(request, true));
        QCOMPARE(panel.useCount("audioVolume"), 1);
        const auto calls = requested.count();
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
        QCOMPARE(requested.count(), calls);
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
        QCOMPARE(requested.count(), 1);
        panel.setPluginEntries({});
        QVERIFY(panel.visibleEntryKeys().isEmpty());
        QVERIFY(!panel.handleCanvasDrop(*valid, {}));
        QVERIFY(!panel.requestCreate(entry.key, {}));
        QCOMPARE(requested.count(), 1);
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
        QCOMPARE(requested.count(), 1);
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
