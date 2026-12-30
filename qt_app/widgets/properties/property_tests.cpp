#include "json_qdebug.h"
#include "property_panel.h"
#include "theme.h"
#include <QtTest>
#include <QCheckBox>
#include <QComboBox>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QSignalSpy>
#include <QScrollArea>
#include <QScrollBar>
#include <set>
#include <limits>

using namespace ffmpegpp::model;
using namespace ffmpegpp::widgets;

class PropertiesTest final:public QObject {
    Q_OBJECT
private slots:
    void catalogCoverage() {
        QCOMPARE(NodeCatalog::builtInNodes().size(),std::size_t(54));
        PropertyPanel panel;PipelineGraph graph;panel.setGraph(&graph);
        for(const auto& d:NodeCatalog::builtInNodes()) {
            QVERIFY2(d.nodeType.has_value(),d.id.c_str());QVERIFY2(NodeFormSchema::hasForm(*d.nodeType),d.id.c_str());
            graph.nodes={PipelineNode("node",*d.nodeType)};const auto before=graph.toJson();panel.setSelectedNodeIds({"node"});
            QCOMPARE(panel.findChild<QLabel*>("properties_title")->text(),QString::fromStdString(d.label));
            QVERIFY(graph.toJson()==before);
            for(const auto* button:panel.findChildren<QPushButton*>())QVERIFY(!button->text().contains("Apply"));
            if(graph.nodes.front().isGenericMedia()) {
                for(const auto kind:PipelineNode::genericSupportedKinds().at(*d.nodeType)) {
                    graph.nodes.front().setGenericMediaType(kind);panel.refresh();
                    const auto fields=NodeFormSchema::fields(graph.nodes.front());
                    std::set<std::string> covered;for(const auto& f:fields)covered.insert(f.key);
                    for(const auto& key:PipelineNode::genericParamKeys().at(*d.nodeType).at(kind))QVERIFY2(covered.contains(key),key.c_str());
                }
            }
        }
        QVERIFY(!NodeFormSchema::hasForm(PipelineStepType::unknown));
    }
    void captionsStayVisibleWithoutEmptyFormRows() {
        for (const auto mode : {ffmpegpp::theme::Mode::light, ffmpegpp::theme::Mode::gray}) {
            ffmpegpp::theme::apply(*qApp, mode);
            for (const int width : {280, 640}) {
                PipelineGraph graph({PipelineNode("v", PipelineStepType::audioVolume)});
                PropertyPanel panel;
                panel.resize(width, 520);
                panel.setGraph(&graph);
                panel.setSelectedNodeIds({"v"});
                panel.show();
                QCoreApplication::processEvents();
                for (const auto* key : {"node_name", "node_color", "volume_db"}) {
                    auto* caption = panel.findChild<QLabel*>(QStringLiteral("label_") + key);
                    auto* control = panel.findChild<QLineEdit*>(QStringLiteral("field_") + key);
                    auto* row = panel.findChild<QWidget*>(QStringLiteral("row_") + key);
                    QVERIFY(caption && control && row);
                    QVERIFY(caption->isVisible());
                    QVERIFY(caption->width() > 0);
                    QVERIFY(caption->height() >= caption->fontMetrics().height());
                    QVERIFY(caption->height() <= caption->fontMetrics().height() * 2 + 2);
                    QVERIFY(row->rect().contains(caption->geometry()));
                    QVERIFY(row->rect().contains(control->geometry()));
                    QVERIFY(control->y() >= caption->geometry().bottom());
                    QVERIFY(control->y() - caption->geometry().bottom() <= 8);
                    QVERIFY(row->height() <= caption->height() + control->height() + 16);
                }
                auto* scroll = panel.findChild<QScrollArea*>("properties_scroll");
                QVERIFY(scroll);
                QCOMPARE(scroll->horizontalScrollBar()->maximum(), 0);
                QCOMPARE(scroll->verticalScrollBar()->maximum(), 0);
            }
        }
    }
    void liveWriteAndValidation() {
        PipelineGraph graph({PipelineNode("v",PipelineStepType::audioVolume)});PropertyPanel panel;panel.setGraph(&graph);panel.setSelectedNodeIds({"v"});
        QSignalSpy changed(&panel,&PropertyPanel::parametersChanged);
        auto* edit=panel.findChild<QLineEdit*>("field_volume_db");QVERIFY(edit);edit->setText("-3");QVERIFY(graph.nodes[0].params["volume_db"]==-3);QCOMPARE(changed.count(),1);
        edit->setText("-");QCOMPARE(edit->text(),QString("-"));QVERIFY(graph.nodes[0].params["volume_db"]=="-");QVERIFY(!panel.findChild<QLabel*>("error_volume_db")->text().isEmpty());
        edit->setText("31");QVERIFY(!panel.findChild<QLabel*>("error_volume_db")->text().isEmpty());
        edit->setText("30");QVERIFY(panel.findChild<QLabel*>("error_volume_db")->text().isEmpty());
        panel.setSelectedNodeIds({});panel.setSelectedNodeIds({"v"});QCOMPARE(panel.findChild<QLineEdit*>("field_volume_db")->text(),QString("30.0"));
        // Resolve ids on each edit: vector reallocations cannot leave dangling node pointers.
        graph.nodes.reserve(100);panel.findChild<QLineEdit*>("field_volume_db")->setText("4");QVERIFY(graph.nodes[0].params["volume_db"]==4);
    }
    void validationStatusAndAccessibleErrorFollowLiveInput() {
        PipelineGraph graph({PipelineNode("v", PipelineStepType::audioVolume)});
        PropertyPanel panel;
        panel.setGraph(&graph);
        panel.setSelectedNodeIds({"v"});
        auto* edit = panel.findChild<QLineEdit*>("field_volume_db");
        auto* status = panel.findChild<QLabel*>("properties_status");
        auto* error = panel.findChild<QLabel*>("error_volume_db");
        QVERIFY(edit); QVERIFY(status); QVERIFY(error);
        edit->setText("31");
        QVERIFY(edit->property("invalid").toBool());
        QCOMPARE(edit->accessibleDescription(), error->text());
        QVERIFY(status->text().contains(QStringLiteral("1 项需要检查")));
        edit->setText("-3");
        QVERIFY(!edit->property("invalid").toBool());
        QVERIFY(error->text().isEmpty());
        QVERIFY(edit->accessibleDescription().contains(QStringLiteral("范围")));
        QCOMPARE(status->text(), QStringLiteral("更改即时保存"));
        panel.setSelectedNodeIds({});
        QVERIFY(panel.findChild<QWidget*>("panel_empty_state"));
        QVERIFY(status->isHidden());
    }
    void dropdownPlaceholderDoesNotReplaceAChoice() {
        PipelineGraph graph({PipelineNode("a", PipelineStepType::mediaConvert),
                             PipelineNode("b", PipelineStepType::mediaConvert, {{"media_type", "audio"}})});
        PropertyPanel panel;
        panel.resize(260, 420);
        panel.setGraph(&graph);
        panel.setSelectedNodeIds({"a"});
        panel.show();
        auto* combo = panel.findChild<QComboBox*>("field_media_type");
        QVERIFY(combo);
        QCOMPARE(combo->currentIndex(), -1);
        QCOMPARE(combo->placeholderText(), QStringLiteral("请选择"));
        QCOMPARE(combo->findText(combo->placeholderText()), -1);
        QLabel* label = nullptr;
        for (auto* candidate : combo->parentWidget()->findChildren<QLabel*>())
            if (candidate->buddy() == combo) label = candidate;
        QVERIFY(label && label->buddy() == combo);
        QTRY_VERIFY(label->geometry().right() < combo->x());
        QVERIFY(label->geometry().contains(label->x(), combo->geometry().center().y()));
        panel.setSelectedNodeIds({"a", "b"});
        combo = panel.findChild<QComboBox*>("field_media_type");
        QVERIFY(combo);
        QCOMPARE(combo->currentIndex(), -1);
        QCOMPARE(combo->placeholderText(), QStringLiteral("多个值"));
        QCOMPARE(combo->findText(combo->placeholderText()), -1);
        const auto first = combo->itemData(0).toString();
        QVERIFY(!first.isEmpty());
        combo->setCurrentIndex(0);
        for (const auto& node : graph.nodes) QCOMPARE(node.params.at("media_type"), Json(first.toStdString()));
    }
    void absoluteImageScaleCanClearOneDimension() {
        PipelineGraph graph({PipelineNode("scale", PipelineStepType::imageScale,
            {{"scale_mode", "absolute"}, {"target_w", 1280}, {"target_h", 720}, {"fit", "contain"}})});
        PropertyPanel panel;
        panel.setGraph(&graph);
        panel.setSelectedNodeIds({"scale"});
        auto* height = panel.findChild<QLineEdit*>("field_target_h");
        auto* fit = panel.findChild<QComboBox*>("field_fit");
        QVERIFY(height && fit);
        QCOMPARE(fit->currentText(), QStringLiteral("保持比例适应"));
        height->clear();
        QVERIFY(!graph.nodes.front().params.contains("target_h"));
        QCOMPARE(graph.nodes.front().params.at("target_w"), Json(1280));
        QVERIFY(!height->property("invalid").toBool());
        panel.refresh();
        QVERIFY(panel.findChild<QLineEdit*>("field_target_h")->text().isEmpty());
        auto* width = panel.findChild<QLineEdit*>("field_target_w");
        auto* mode = panel.findChild<QComboBox*>("field_scale_mode");
        QVERIFY(width && mode);
        width->clear();
        QVERIFY(mode->property("invalid").toBool());
        width->setText("640");
        QVERIFY(!mode->property("invalid").toBool());
    }
    void conditionalRebuildPreservesFocusAndScroll() {
        PipelineGraph graph({PipelineNode("v", PipelineStepType::avProcess)});
        PropertyPanel panel;
        panel.resize(360, 520);
        panel.setGraph(&graph);
        panel.setSelectedNodeIds({"v"});
        panel.show();
        auto* scroll = panel.findChild<QScrollArea*>("properties_scroll");
        auto* resolution = panel.findChild<QComboBox*>("field_resolution");
        QVERIFY(scroll); QVERIFY(resolution);
        QTRY_VERIFY(scroll->verticalScrollBar()->maximum() > 0);
        scroll->ensureWidgetVisible(resolution);
        resolution->setFocus();
        QCoreApplication::processEvents();
        QTRY_VERIFY(resolution->hasFocus());
        const int before = scroll->verticalScrollBar()->value();
        resolution->setCurrentIndex(resolution->findData("custom"));
        QTRY_VERIFY(panel.findChild<QLineEdit*>("field_resolution_w"));
        QTRY_VERIFY(panel.findChild<QComboBox*>("field_resolution")->hasFocus());
        QTRY_COMPARE(scroll->verticalScrollBar()->value(), before);
        QCOMPARE(graph.nodes[0].params["resolution"], Json("custom"));
    }
    void manualOrderContext() {
        for (const auto type : {PipelineStepType::concatMedia, PipelineStepType::imageToVideo}) {
            PipelineGraph graph({PipelineNode("c",type,{{"order_mode","manual"}})});
            PropertyPanel panel; panel.setGraph(&graph); panel.setSelectedNodeIds({"c"});
            auto* edit=panel.findChild<QLineEdit*>("field_manual_order");
            auto* error=panel.findChild<QLabel*>("error_manual_order");
            QVERIFY(edit); QVERIFY(error);
            panel.setContainerNumbers({2,7,42});
            edit->setText("42, 2,7"); QVERIFY(error->text().isEmpty());
            QVERIFY(graph.nodes[0].params["manual_order"]=="42, 2,7");
            edit->setText("2,7,7"); QVERIFY(error->text().contains("重复"));
            edit->setText("2,7"); QVERIFY(error->text().contains("缺失")); QVERIFY(error->text().contains("42"));
            edit->setText("2,7,3"); QVERIFY(error->text().contains("无效编号"));
            for (const auto& text : {"", "2,,42", "2，7，42", "2,7,1.5", "2,7,9223372036854775808"}) {
                edit->setText(text); QVERIFY(!error->text().isEmpty());
            }
            edit->setText("42,2,7"); const auto before=graph.toJson();
            QSignalSpy changed(&panel,&PropertyPanel::parametersChanged);
            panel.setContainerNumbers({2,7,99}); QVERIFY(error->text().contains("42"));
            panel.clearContainerContext(); QVERIFY(error->text().isEmpty());
            QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().contains("未知"));
            panel.setContainerNumbers({}); QVERIFY(!error->text().isEmpty());
            panel.setContainerNumbers({2,7,42}); QVERIFY(error->text().isEmpty());
            panel.setContainerNumbers({2,2,42}); QVERIFY(error->text().contains("上下文"));
            QCOMPARE(graph.toJson(),before); QCOMPARE(changed.count(),0);
            auto* mode=panel.findChild<QComboBox*>("field_order_mode"); mode->setCurrentIndex(mode->findData("index"));
            QCoreApplication::processEvents(); QVERIFY(!panel.findChild<QLineEdit*>("field_manual_order"));
            QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().isEmpty());
        }
    }
    void importedAudioRangeShowsTheSelectedClipWithoutEditing() {
        PipelineGraph graph({PipelineNode("audio", PipelineStepType::extractAudio,
            {{"extract_mode", "range"}, {"start_time", "00:01:02,25"}, {"end_time", "1:07.5"}})});
        const auto initial = graph.toJson();
        PropertyPanel panel;
        panel.setGraph(&graph);
        panel.setSelectedNodeIds({"audio"});
        auto* mode = panel.findChild<QComboBox*>("field_extract_mode");
        auto* start = panel.findChild<QLineEdit*>("field_start_time");
        auto* end = panel.findChild<QLineEdit*>("field_end_time");
        auto* error = panel.findChild<QLabel*>("error_end_time");
        QVERIFY(mode && start && end && error);
        QCOMPARE(mode->currentData().toString(), QString("clip"));
        QCOMPARE(mode->findData("range"), -1);
        QCOMPARE(start->text(), QString("62.25"));
        QCOMPARE(end->text(), QString("67.5"));
        QVERIFY(error->text().isEmpty());
        QCOMPARE(graph.toJson(), initial);
        end->setText("00:60:00");
        QVERIFY(!error->text().isEmpty());
        end->setText("00:01:01");
        QVERIFY(error->text().contains("大于"));
        end->setText("00:01:08.750");
        QVERIFY(error->text().isEmpty());
        QCOMPARE(graph.nodes.front().params.at("extract_mode"), Json("clip"));
        QCOMPARE(graph.nodes.front().params.at("end_time"), Json(68.75));
        QCOMPARE(graph.nodes.front().params.at("start_time"), Json("00:01:02,25"));
    }
    void sourceTimeContext() {
        PipelineGraph graph({PipelineNode("clip",PipelineStepType::clip), PipelineNode("frame",PipelineStepType::frame),
                             PipelineNode("audio",PipelineStepType::extractAudio,{{"extract_mode","range"}})});
        PropertyPanel panel; panel.setGraph(&graph); panel.setSourcePath("/real/source.mp4");
        SourceMediaMetadata metadata; metadata.durationSeconds=12.5; panel.setSourceMediaMetadata(metadata);
        for (const auto& id : {"clip","audio"}) {
            panel.setSelectedNodeIds({id});
            auto* start=panel.findChild<QLineEdit*>("field_start_time");
            auto* end=panel.findChild<QLineEdit*>("field_end_time");
            auto* error=panel.findChild<QLabel*>("error_end_time");
            QCOMPARE(end->text(),QString("12.5"));
            end->setText("12.5"); QVERIFY(error->text().isEmpty());
            end->setText("12.501"); QVERIFY(error->text().contains("源时长"));
            end->setText("4"); start->setText("4"); QVERIFY(error->text().contains("大于"));
            start->setText("13"); QVERIFY(!panel.findChild<QLabel*>("error_start_time")->text().isEmpty());
            start->setText("-"); QVERIFY(!panel.findChild<QLabel*>("error_start_time")->text().isEmpty());
            start->setText("0"); end->setText("12");
        }
        panel.setSelectedNodeIds({"frame"});
        auto* time=panel.findChild<QLineEdit*>("field_time"); auto* error=panel.findChild<QLabel*>("error_time");
        time->setText("12.5"); QVERIFY(error->text().isEmpty());
        time->setText("12.6"); QVERIFY(error->text().contains("源时长"));
        panel.setSourcePath("/another/source.mp4"); QVERIFY(error->text().isEmpty());
        QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().contains("未知"));
        time->setText("100000"); QVERIFY(error->text().isEmpty()); // No invented 24-hour source limit.
        metadata.durationSeconds=100001; panel.setSourceMediaMetadata(metadata); QVERIFY(error->text().isEmpty());
        metadata.durationSeconds=10; panel.setSourceMediaMetadata(metadata); QVERIFY(!error->text().isEmpty());
        panel.clearSourceMediaMetadata(); QVERIFY(error->text().isEmpty());
        auto* mode=panel.findChild<QComboBox*>("field_extract_mode"); mode->setCurrentIndex(mode->findData("range"));
        QCoreApplication::processEvents();
        panel.setSourceMediaMetadata(metadata);
        panel.findChild<QLineEdit*>("field_range_start")->setText("8");
        panel.findChild<QLineEdit*>("field_range_end")->setText("8");
        QVERIFY(panel.findChild<QLabel*>("error_range_end")->text().contains("大于"));
        panel.findChild<QLineEdit*>("field_range_end")->setText("11");
        QVERIFY(panel.findChild<QLabel*>("error_range_end")->text().contains("源时长"));
    }
    void cropContextAndDocumentIsolation() {
        PipelineGraph graph({PipelineNode("image",PipelineStepType::imageCrop),PipelineNode("video",PipelineStepType::videoCrop),
                             PipelineNode("generic",PipelineStepType::mediaCrop,{{"media_type","image"}})});
        PropertyPanel panel; panel.setGraph(&graph); panel.setSourcePath("/real/source");
        SourceMediaMetadata metadata; metadata.width=800; metadata.height=600; metadata.frameCount=20;
        panel.setSourceMediaMetadata(metadata);
        for (const auto& id : {"image","video","generic"}) {
            panel.setSelectedNodeIds({id});
            auto enter=[&](const char* key,const char* text){panel.findChild<QLineEdit*>(QString("field_")+key)->setText(text);};
            enter("crop_x","100"); enter("crop_y","50"); enter("crop_w","700"); enter("crop_h","550");
            QVERIFY(panel.findChild<QLabel*>("error_crop_w")->text().isEmpty());
            QVERIFY(panel.findChild<QLabel*>("error_crop_h")->text().isEmpty());
            enter("crop_w","701"); QVERIFY(panel.findChild<QLabel*>("error_crop_w")->text().contains("源宽度"));
            enter("crop_h","551"); QVERIFY(panel.findChild<QLabel*>("error_crop_h")->text().contains("源高度"));
            enter("crop_w","0"); QVERIFY(!panel.findChild<QLabel*>("error_crop_w")->text().isEmpty());
            enter("crop_w","700"); enter("crop_h","550");
        }
        panel.setSelectedNodeIds({"video"});
        auto* frame=panel.findChild<QLineEdit*>("field_frame_number");
        frame->setText("19"); QVERIFY(panel.findChild<QLabel*>("error_frame_number")->text().isEmpty());
        frame->setText("20"); QVERIFY(panel.findChild<QLabel*>("error_frame_number")->text().contains("帧数"));
        metadata.frameCount=21; panel.setSourceMediaMetadata(metadata);
        QVERIFY(panel.findChild<QLabel*>("error_frame_number")->text().isEmpty());
        metadata.frameCount=0; panel.setSourceMediaMetadata(metadata);
        frame->setText("0"); QVERIFY(panel.findChild<QLabel*>("error_frame_number")->text().contains("帧数"));
        metadata.frameCount=20; panel.setSourceMediaMetadata(metadata);
        frame->setText("-1"); QVERIFY(!panel.findChild<QLabel*>("error_frame_number")->text().isEmpty());
        frame->setText("20");
        auto* regions=panel.findChild<QLineEdit*>("field_regions"); QVERIFY(regions);
        regions->setText(R"([{"x":100,"y":50,"w":700,"h":550}])");
        QVERIFY(panel.findChild<QLabel*>("error_regions")->text().isEmpty());
        regions->setText(R"([{"x":100,"y":50,"w":701,"h":550}])");
        QVERIFY(panel.findChild<QLabel*>("error_regions")->text().contains("源宽度"));
        regions->setText(R"([{"x":0,"y":0,"w":0,"h":1}])");
        QVERIFY(!panel.findChild<QLabel*>("error_regions")->text().isEmpty());
        regions->setText(R"([{"x":0}])"); QVERIFY(!panel.findChild<QLabel*>("error_regions")->text().isEmpty());
        regions->setText("{}"); QVERIFY(!panel.findChild<QLabel*>("error_regions")->text().isEmpty());
        panel.clearSourceMediaMetadata(); QVERIFY(panel.findChild<QLabel*>("error_frame_number")->text().isEmpty());
        QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().contains("未知"));
        panel.setSourceMediaMetadata(metadata); panel.setContainerNumbers({2,7});
        const auto before=graph.toJson(); PipelineGraph other({PipelineNode("same",PipelineStepType::clip)});
        panel.setGraph(&other); panel.setSelectedNodeIds({"same"});
        QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().contains("未知"));
        panel.findChild<QLineEdit*>("field_end_time")->setText("100000");
        QVERIFY(panel.findChild<QLabel*>("error_end_time")->text().isEmpty());
        QCOMPARE(graph.toJson(),before);
    }
    void contextRefreshPreservesLiveAndMixedValues() {
        PipelineGraph graph({PipelineNode("bad",PipelineStepType::clip,{{"start_time",0},{"end_time",15}}),
                             PipelineNode("good",PipelineStepType::clip,{{"start_time",0},{"end_time",5}})});
        PropertyPanel panel; panel.setGraph(&graph); panel.setSelectedNodeIds({"bad","good"});
        auto* end=panel.findChild<QLineEdit*>("field_end_time");
        QVERIFY(end->text().isEmpty()); QCOMPARE(end->placeholderText(),QStringLiteral("多个值"));
        QSignalSpy changed(&panel,&PropertyPanel::parametersChanged); const auto before=graph.toJson();
        SourceMediaMetadata metadata; metadata.durationSeconds=10; panel.setSourceMediaMetadata(metadata);
        QVERIFY(panel.findChild<QLabel*>("error_end_time")->text().contains("bad"));
        QVERIFY(end->text().isEmpty()); QCOMPARE(graph.toJson(),before); QCOMPARE(changed.count(),0);
        metadata.durationSeconds=20; panel.setSourceMediaMetadata(metadata);
        QVERIFY(panel.findChild<QLabel*>("error_end_time")->text().isEmpty());
        metadata.durationSeconds=std::numeric_limits<double>::infinity(); panel.setSourceMediaMetadata(metadata);
        QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().contains("未知"));
        metadata.durationSeconds=0; panel.setSourceMediaMetadata(metadata);
        QVERIFY(panel.findChild<QLabel*>("error_end_time")->text().contains("源时长"));
        QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().isEmpty());
        metadata.durationSeconds=-1; panel.setSourceMediaMetadata(metadata);
        QVERIFY(panel.findChild<QLabel*>("context_validation_hint")->text().contains("未知"));
        panel.clearSourceMediaMetadata();
        end->setText("7"); QVERIFY(graph.nodes[0].params["end_time"]==7); QVERIFY(graph.nodes[1].params["end_time"]==7);
        panel.setSelectedNodeIds({"bad"});
        auto* start=panel.findChild<QLineEdit*>("field_start_time"); start->setFocus(); start->selectAll(); QTest::keyClicks(start,"8");
        QVERIFY(panel.findChild<QLabel*>("error_end_time")->text().contains("大于"));
        const auto invalid=graph.toJson(); panel.setSelectedNodeIds({}); panel.setSelectedNodeIds({"bad"});
        QCOMPARE(graph.toJson(),invalid); QVERIFY(panel.findChild<QLabel*>("error_end_time")->text().contains("大于"));
    }
    void mediaSwitchClearsIncompatible() {
        PipelineGraph graph({PipelineNode("g",PipelineStepType::mediaConvert,{{"media_type","video"},{"video_codec","libx264"},{"crf",23},{"node_name","保留名称"},{"node_color","#123456"},{"vendor_extension",{{"keep",true}}},{"output_format","png"}})});
        PropertyPanel panel;panel.setGraph(&graph);panel.setSelectedNodeIds({"g"});auto* combo=panel.findChild<QComboBox*>("field_media_type");QVERIFY(combo);combo->setCurrentIndex(combo->findData("image"));
        QVERIFY(graph.nodes[0].params["media_type"]=="image");QVERIFY(!graph.nodes[0].params.contains("video_codec"));QVERIFY(!graph.nodes[0].params.contains("crf"));QVERIFY(graph.nodes[0].params["output_format"]=="png");QVERIFY(graph.nodes[0].params["node_name"]=="保留名称");QVERIFY(graph.nodes[0].params["node_color"]=="#123456");QVERIFY(graph.nodes[0].params["vendor_extension"]["keep"]==true);QCOMPARE(PipelineGraph::fromJson(graph.toJson()).toJson(),graph.toJson());
        QCoreApplication::processEvents();QVERIFY(panel.findChild<QLineEdit*>("field_quality"));QVERIFY(!panel.findChild<QComboBox*>("field_video_codec"));
        graph.nodes={PipelineNode("missing",PipelineStepType::mediaScale)};panel.setSelectedNodeIds({"missing"});
        QVERIFY(panel.findChild<QComboBox*>("field_media_type"));QVERIFY(!panel.findChild<QLineEdit*>("field_scale_factor"));QVERIFY(!panel.findChild<QLabel*>("error_media_type")->text().isEmpty());
        // Every allowed switch must prune all foreign processing keys.
        for(const auto type:PipelineNode::genericMediaTypes())for(const auto kind:PipelineNode::genericSupportedKinds().at(type)) {
            graph.nodes={PipelineNode("all",type,{{"foreign",123},{"node_name","kept"},{"node_color","#123456"},{"vendor_extension",{{"nested",true}}}})};panel.setSelectedNodeIds({"all"});auto* select=panel.findChild<QComboBox*>("field_media_type");select->setCurrentIndex(select->findData(QString::fromStdString(mediaTypeName(kind))));
            QVERIFY(graph.nodes[0].params.contains("foreign"));QVERIFY(graph.nodes[0].params.contains("node_name"));QVERIFY(graph.nodes[0].params["node_color"]=="#123456");QVERIFY(graph.nodes[0].params["vendor_extension"]["nested"]==true);QVERIFY(graph.nodes[0].mediaKind()==kind);
        }
    }
    void outputPriorityAndNames() {
        Json p={{"format","mkv"},{"naming_mode","suffix"}};
        QCOMPARE(outputPathPreview(p,"/source/clip.mp4","/app"),QString("/app/clip_processed.mkv"));
        p["output_dir"]="/node";QCOMPARE(outputPathPreview(p,"/source/clip.mp4","/app"),QString("/node/clip_processed.mkv"));
        p["output_dir"]="";QCOMPARE(outputPathPreview(p,"/source/clip.mp4",""),QString("/source/clip_processed.mkv"));
        p["naming_mode"]="custom";p["naming_value"]="   ";QCOMPARE(outputPathPreview(p,"/source/clip.mp4",""),QString("/source/clip.mkv"));
        p["naming_value"]="movie.webm";QCOMPARE(outputPathPreview(p,"/source/clip.mp4",""),QString("/source/movie.webm"));
        PipelineGraph graph({PipelineNode("o",PipelineStepType::output)});PropertyPanel panel;panel.setGraph(&graph);panel.setSourcePath("/source/clip.mp4");panel.setDefaultOutputDirectory("/app");panel.setSelectedNodeIds({"o"});
        QCOMPARE(panel.outputPreview(),QString("/app/clip.mp4"));auto* naming=panel.findChild<QComboBox*>("field_naming_mode");naming->setCurrentIndex(naming->findData("suffix"));QCOMPARE(panel.outputPreview(),QString("/app/clip_processed.mp4"));QVERIFY(graph.nodes[0].params["naming_value"]=="_processed");
        QCoreApplication::processEvents();auto* suffix=panel.findChild<QLineEdit*>("field_naming_value");QVERIFY(suffix);suffix->setText("_测试");QCOMPARE(panel.outputPreview(),QString("/app/clip_测试.mp4"));
        panel.findChild<QLineEdit*>("field_output_dir")->setText("/node");QCOMPARE(panel.outputPreview(),QString("/node/clip_测试.mp4"));
    }
    void unknownReadOnly() {
        PipelineGraph graph({PipelineNode::fromJson(Json::parse(R"({"id":"u","type":"future","type_id":"340282366920938463463374607431768211455","params":{"raw":[1,{"nested":true}]}})"))});
        const auto original=graph.toJson();PropertyPanel panel;panel.setGraph(&graph);panel.setSelectedNodeIds({"u"});
        QVERIFY(panel.findChildren<QLineEdit*>().empty());QVERIFY(panel.findChildren<QComboBox*>().empty());QVERIFY(panel.findChildren<QCheckBox*>().empty());QVERIFY(panel.findChildren<QPushButton*>().empty());
        auto* raw=panel.findChild<QLabel*>("unknown_raw_json");QVERIFY(raw);QVERIFY(raw->text().contains("340282366920938463463374607431768211455"));QVERIFY(Json::parse(raw->text().toStdString())==graph.nodes[0].toJson());QVERIFY(original==graph.toJson());
    }
    void multipleSelectionCommonFields() {
        PipelineGraph graph({PipelineNode("a",PipelineStepType::audioVolume,{{"volume_db",1}}),PipelineNode("b",PipelineStepType::audioVolume,{{"volume_db",2}}),PipelineNode("c",PipelineStepType::clip)});
        PropertyPanel panel;panel.setGraph(&graph);panel.setSelectedNodeIds({"a","b"});auto* edit=panel.findChild<QLineEdit*>("field_volume_db");QVERIFY(edit);QCOMPARE(edit->placeholderText(),QStringLiteral("多个值"));QVERIFY(edit->text().isEmpty());edit->setText("-6");QVERIFY(graph.nodes[0].params["volume_db"]==-6);QVERIFY(graph.nodes[1].params["volume_db"]==-6);
        panel.setSelectedNodeIds({"a","c"});QVERIFY(!panel.findChild<QLineEdit*>("field_volume_db"));QVERIFY(!panel.findChild<QLineEdit*>("field_start_time"));QVERIFY(panel.findChild<QLineEdit*>("field_node_name"));
    }
    void pluginSchemaAndReadOnlySnapshot() {
        PipelineGraph graph({PipelineNode("p",PipelineStepType::plugin,{{"_plugin",{{"snapshot",{{"fields",Json::array()}}}}},{"values",{{"gain",2}}}})});PropertyPanel panel;panel.setGraph(&graph);panel.setSelectedNodeIds({"p"});QVERIFY(!panel.findChild<QLineEdit*>("field_values/gain"));
        const auto fields=Json::parse(R"([{"key":"gain","type":"number","label":{"zh":"增益"},"default":1,"min":0,"max":10}])");panel.setPluginFields("p",fields,true);auto* edit=panel.findChild<QLineEdit*>("field_values/gain");QVERIFY(edit);edit->setText("3");QVERIFY(graph.nodes[0].params["values"]["gain"]==3);QVERIFY(graph.nodes[0].params.contains("_plugin"));
        panel.setPluginFields("p",fields,false);QVERIFY(!panel.findChild<QLineEdit*>("field_values/gain"));
    }
};
QTEST_MAIN(PropertiesTest)
#include "property_tests.moc"
