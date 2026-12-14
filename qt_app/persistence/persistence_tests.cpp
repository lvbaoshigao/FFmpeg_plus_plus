#include "persistence.h"

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QFile>
#include <limits>
#include <QTemporaryDir>
#include <QTest>

#include <cassert>
#include <cstdlib>
#include <iostream>

using namespace std::chrono_literals;
using ffmpegpp::backend::FakeBackend;
using ffmpegpp::model::PipelineGraph;
using ffmpegpp::model::PipelineNode;
using ffmpegpp::model::PipelineStepType;
using ffmpegpp::persistence::Document;
using ffmpegpp::persistence::ExportOptions;
using ffmpegpp::persistence::ImportOptions;
using ffmpegpp::persistence::ImportReport;
using ffmpegpp::persistence::PersistenceService;

namespace {
int failures = 0;
int checks = 0;
void check(bool condition, const char* message) {
    ++checks;
    if (!condition) { std::cerr << "FAIL: " << message << '\n'; ++failures; }
}
std::string request(std::string id) {
    return "{\"id\":\"" + std::move(id) + "\",\"action\":\"test\"}";
}
std::string response(const std::string& id, const std::string& data, bool success = true) {
    return "{\"id\":\"" + id + "\",\"success\":" + (success ? "true" : "false") + ",\"data\":" + data + "}";
}
PipelineGraph graphWithId(const std::string& id) {
    return PipelineGraph({PipelineNode(id, PipelineStepType::start, {{"file_media_type", "video"}})});
}
ImportReport importReport(PipelineGraph graph, std::string description = "imported") {
    ImportReport report;
    report.success = true;
    report.mode = 1;
    report.description = std::move(description);
    report.graph = std::move(graph);
    return report;
}
}

int main(int argc, char** argv) {
    QCoreApplication app(argc, argv);
    QTemporaryDir temp;
    check(temp.isValid(), "temporary test directory created");
    const QString dir = temp.path();

    const auto original = graphWithId("original");
    const auto golden = ffmpegpp::model::Json{
        {"format", "ffmpegpp.qt-document"},
        {"format_version", 3},
        {"description", "unknown fields preserved"},
        {"graph", original.toJson()},
        {"vendor", {{"feature", true}, {"values", {1, "keep"}}}},
    };
    Document doc = Document::fromJson(golden);
    check(doc.extraFields.at("vendor").at("values")[1] == "keep", "unknown document fields loaded");
    check(doc.toJson().at("vendor") == golden.at("vendor"), "unknown document fields saved");
    const QString losslessPath = dir + "/lossless.json";
    check(PersistenceService{}.saveDocument(losslessPath, doc), "loaded document saved losslessly");
    const auto losslessReload = PersistenceService{}.loadJson(losslessPath);
    check(losslessReload && losslessReload->toJson().at("vendor") == golden.at("vendor"), "unknown fields survive file save/load");
    Document future = Document::fromJson({
        {"format_version", 999}, {"graph", original.toJson()}, {"future", "preserve"}});
    check(future.readOnly, "future format detected read-only");

    PersistenceService files;
    const QString documentPath = dir + "/roundtrip.json";
    check(files.saveJson(documentPath, original, "round trip"), "JSON document saved");
    const auto loaded = files.loadJson(documentPath);
    check(loaded && loaded->graph.toJson() == original.toJson(), "JSON graph saved and loaded");
    check(loaded && loaded->description == "round trip", "JSON description saved and loaded");

    check(files.saveJson(dir + "/empty.json", PipelineGraph{}), "empty unfinished document can be saved");
    auto duplicate = original;
    duplicate.nodes.push_back(duplicate.nodes.front());
    check(!files.saveJson(documentPath, duplicate), "duplicate node IDs rejected before save");
    check(files.loadJson(documentPath)->graph.toJson() == original.toJson(), "failed validation preserves existing file");
    auto dangling = original;
    dangling.connections.emplace_back("dangling", "original", "missing");
    check(!files.saveJson(dir + "/dangling.json", dangling), "dangling connection rejected");
    auto nonfinite = original;
    nonfinite.nodes.front().params["bad"] = std::numeric_limits<double>::infinity();
    check(!files.saveJson(dir + "/nonfinite.json", nonfinite), "nonfinite parameter rejected before JSON converts it to null");
    Document markedReadOnly;
    markedReadOnly.graph = original;
    markedReadOnly.graph.extraFields["_fppx3_read_only"] = true;
    check(!files.saveDocument(dir + "/readonly.json", markedReadOnly), "graph read-only extension marker cannot bypass save guard");
    check(!files.saveJson({}, original), "empty save path is cancellation, never success");
    check(!files.saveJson(dir, original), "I/O save failure reported");
    check(files.currentGraph().nodes.empty(), "save failures do not replace current graph");
    auto invalidUtf8 = original;
    invalidUtf8.nodes.front().params["invalid_utf8"] = std::string(1, static_cast<char>(0xff));
    check(!files.saveJson(documentPath, invalidUtf8), "encoding failure returned without exception or success");
    check(files.loadJson(documentPath)->graph.toJson() == original.toJson(), "encoding failure preserves existing destination");
    auto invalidBlock = original;
    invalidBlock.logicBlocks.emplace_back("bad-block", ffmpegpp::model::LogicBlockType::group, "", std::vector<std::string>{"missing"});
    check(!files.saveJson(dir + "/bad-block.json", invalidBlock), "missing block member rejected");
    auto duplicateEdge = original;
    duplicateEdge.connections.emplace_back("edge", "original", "original");
    duplicateEdge.connections.push_back(duplicateEdge.connections.front());
    check(!files.saveJson(dir + "/bad-edge.json", duplicateEdge), "duplicate edge IDs rejected independently from execution semantics");
    check(!files.saveDocument(dir + "/future-save.json", future), "future-version document cannot overwrite a file");
    {
        const QString invalidDraft = dir + "/invalid-draft.json";
        QFile file(invalidDraft);
        check(file.open(QIODevice::WriteOnly), "invalid draft fixture opens");
        file.write(QByteArray::fromStdString(Document{dangling}.toJson().dump()));
        file.close();
        PersistenceService recovery;
        recovery.setAutosavePath(invalidDraft);
        recovery.setCurrentGraph(original);
        check(!recovery.restoreAutosave(), "structurally invalid draft rejected");
        check(recovery.currentGraph().toJson() == original.toJson(), "invalid draft preserves current graph");
    }

    auto unknownJson = original.toJson();
    unknownJson["vendor"] = {{"nested", {1, "保留"}}};
    unknownJson["nodes"].push_back({{"id", "future"}, {"type", "future-node"},
        {"type_id", "340282366920938463463374607431768211455"},
        {"params", {{"opaque", {{"array", {true, 42, "值"}}}}}}, {"x", 40}, {"y", 80},
        {"vendor_node", {{"keep", true}}}});
    unknownJson["connections"].push_back({{"id", "unknown-wire"}, {"from", "original"}, {"to", "future"},
        {"kind", "future-wire"}, {"fromPort", "opaque-out"}, {"toPort", "opaque-in"}, {"order", 1},
        {"vendor_edge", {{"keep", "edge"}}}});
    unknownJson["logicBlocks"] = {{{"id", "block"}, {"type", "group"}, {"name", "保留块"},
        {"childNodeIds", {"future"}}, {"params", {{"vendor", {1, 2}}}},
        {"vendor_block", {{"keep", true}}}, {"x", 10}, {"y", 20}, {"width", 200}, {"height", 100}}};
    const auto unknownGraph = PipelineGraph::fromJson(unknownJson);
    check(files.saveJson(dir + "/unknown.json", unknownGraph), "unknown 128-bit type document saved without execution validation");
    check(files.loadJson(dir + "/unknown.json")->graph.toJson() == unknownGraph.toJson(), "unknown ID and nested fields roundtrip through JSON");

    // Future-format snapshots cannot be applied to the editable canvas.
    ImportReport readOnlyImport;
    readOnlyImport.success = true;
    readOnlyImport.readOnly = true;
    readOnlyImport.graph = original;
    check(!files.applyImport(readOnlyImport), "future-format document remains read-only");
    check(files.currentGraph().nodes.empty(), "read-only import did not change graph");

    FakeBackend fake(500ms);
    check(fake.init(), "FakeBackend initialized");
    PersistenceService service(&fake);
    service.setAutosavePath(dir + "/autosave.json");
    service.setCurrentGraph(original);
    service.setDescription("working draft");
    check(service.autosavePending(), "dirty document starts debounce timer");
    check(PersistenceService::autosaveDelayMs == 1200, "autosave debounce is exactly 1.2 seconds");

    // No export encryption is performed by this layer; options are handed to
    // the backend, whose response settles the operation.
    fake.enqueueResponse(response("qt-persistence-1", R"({"format_version":3})"));
    ExportOptions encrypted;
    encrypted.description = "encrypted export";
    encrypted.encrypted = true;
    encrypted.password = "pw";
    const auto exported = service.exportFppx(dir + "/graph.fppx", encrypted);
    check(exported.success && exported.formatVersion == 3, "FPPX V3 export delegates to backend");

    const std::string importedGraph = original.toJson().dump();
    fake.enqueueResponse(response("qt-persistence-2", R"({"need_password":true,"encrypted":true})", false));
    fake.enqueueResponse(response("qt-persistence-3", "{\"mode\":1,\"format_version\":3,\"encrypted\":true,\"description\":\"secret\",\"graph\":" + importedGraph + "}"));
    int passwordPrompts = 0;
    ImportOptions passwordOptions;
    passwordOptions.passwordPrompt = [&] { ++passwordPrompts; return std::string("secret"); };
    const auto passwordImport = service.importFppx(dir + "/encrypted.fppx", passwordOptions);
    check(passwordImport.success && passwordImport.graph.has_value(), "password retry imports graph");
    check(passwordPrompts == 1 && passwordImport.encrypted, "need_password prompts once");

    fake.enqueueResponse(response("qt-persistence-4", R"({"mode":1,"format_version":3,"unknown_type_ids":["future-1"]})"));
    fake.enqueueResponse(response("qt-persistence-5", "{\"mode\":1,\"format_version\":3,\"forced\":true,\"graph\":" + importedGraph + "}"));
    int forcePrompts = 0;
    ImportOptions forceOptions;
    forceOptions.forcePrompt = [&](const std::vector<std::string>& ids) {
        ++forcePrompts;
        return ids == std::vector<std::string>{"future-1"};
    };
    const auto forceImport = service.importFppx(dir + "/unknown.fppx", forceOptions);
    check(forceImport.success && forceImport.forced && forceImport.graph.has_value(), "unknown type force retry succeeds");
    check(forcePrompts == 1, "unknown type prompts force once");

    fake.enqueueResponse(response("qt-persistence-6", R"({"mode":1,"format_version":3,"unknown_type_ids":["future-2"]})"));
    ImportOptions cancelForce;
    cancelForce.forcePrompt = [](const std::vector<std::string>&) { return false; };
    const auto unforced = service.importFppx(dir + "/unknown.fppx", cancelForce);
    check(unforced.success && !unforced.graph && !unforced.canApply(), "cancel force preserves opaque read-only result");

    fake.enqueueResponse(response("qt-persistence-7", R"({"errors":["broken"]})", false));
    const auto failed = service.importFppx(dir + "/bad.fppx");
    check(!failed.success && !failed.error.empty(), "backend import error reported");

    fake.enqueueResponse(response("qt-persistence-8", "{\"mode\":1,\"format_version\":1,\"graph\":" + importedGraph + "}"));
    const auto legacy = service.importFppx(dir + "/legacy.fppx");
    check(legacy.success && legacy.formatVersion == 1 && legacy.graph.has_value(), "automatic import routes legacy FPPX");
    check(!legacy.canApply(), "legacy import remains preview until explicit conversion confirmation");
    fake.enqueueResponse(response("qt-persistence-9", "{\"mode\":1,\"format_version\":2,\"is_new_format\":true,\"graph\":" + importedGraph + "}"));
    const auto v2 = service.importFppx(dir + "/v2.fppx");
    check(v2.success && v2.formatVersion == 2 && v2.graph.has_value(), "automatic import routes V2 FPPX");
    fake.enqueueResponse(response("qt-persistence-10", "{\"mode\":1,\"format_version\":99,\"graph\":" + importedGraph + "}"));
    const auto futureFppx = service.importFppx(dir + "/future.fppx");
    check(futureFppx.success && futureFppx.readOnly && !futureFppx.canApply(), "future FPPX format imports read-only");

    fake.enqueueResponse(response("qt-persistence-11", "{\"mode\":1,\"format_version\":3,\"read_only\":true,\"graph\":" + importedGraph + "}"));
    const auto unsupported = service.importAndApply(dir + "/unsupported.fppx");
    check(unsupported.success && unsupported.readOnly && !unsupported.canApply(), "fake unsupported optional extension is retained read-only");
    fake.enqueueResponse(response("qt-persistence-12", "{\"mode\":2,\"format_version\":3,\"graph\":" + importedGraph + "}"));
    const auto quickFile = service.importAndApply(dir + "/quick.fppx");
    check(!quickFile.canApply() && !quickFile.error.empty(), "fake quick-mode backend report points UI to config library");
    fake.enqueueResponse(response("qt-persistence-13", R"({"errors":["document rejected"]})"));
    check(!service.exportFppx(dir + "/rejected.fppx").success, "backend validation errors cannot be reported as export success");

    ImportReport quickImport = importReport(original);
    quickImport.mode = 0;
    check(!quickImport.canApply() && !service.applyImport(quickImport), "quick-mode file cannot replace node editor");
    check(!service.exportFppx({}).success, "cancelled export never reports success");
    check(!service.importFppx(dir + "/wrong.json").canApply(), "non-FPPX path rejected without replacing graph");

    service.setCurrentGraph(unknownGraph);
    const auto beforeImport = service.currentGraph().toJson();
    const auto target = graphWithId("imported-target");
    check(service.applyImport(importReport(target)), "import applies graph");
    check(service.currentGraph().nodes.size() == 1 && service.currentGraph().nodes[0].id == "imported-target", "import replaces canvas graph atomically");
    check(service.canUndoImport(), "single import undo snapshot created");
    check(service.undoImport(), "import undo succeeds");
    check(service.currentGraph().toJson() == beforeImport, "single undo restores pre-import graph");
    check(!service.canUndoImport(), "undo snapshot consumed exactly once");
    check(service.description() == "working draft", "import undo restores previous description");
    std::cout << "FAKE: transport errors, V2/future/optional extension policies, quick-mode rejection checked\n";

    PersistenceService anonymousA;
    PersistenceService anonymousB;
    check(anonymousA.autosavePath() != anonymousB.autosavePath(), "unidentified documents never share a global draft");

    PersistenceService objectA;
    PersistenceService objectB;
    PersistenceService objectC;
    const auto sourceKey = PersistenceService::fileIdentity(dir + "/a/../source.mp4");
    check(sourceKey == PersistenceService::fileIdentity(dir + "/source.mp4"), "file identity normalizes absolute source path");
    const auto containerKey = PersistenceService::containerIdentity("组:1", {sourceKey, "source:2"});
    check(containerKey != PersistenceService::containerIdentity("组:1", {"source:2", sourceKey}), "container identity includes ordered sources");
    check(objectA.setAutosaveIdentity("document", "same-id", dir + "/drafts"), "document identity configured");
    check(objectB.setAutosaveIdentity("file", "same-id", dir + "/drafts"), "file identity configured");
    check(objectC.setAutosaveIdentity("container", containerKey, dir + "/drafts"), "container identity configured");
    check(objectA.autosavePath() != objectB.autosavePath() && objectA.autosavePath() != objectC.autosavePath(), "document/file/container drafts have separate paths");
    objectA.setCurrentGraph(original);
    objectB.setCurrentGraph(graphWithId("object-b"));
    objectC.setCurrentGraph(graphWithId("object-c"));
    check(objectA.saveAutosaveNow() && objectB.saveAutosaveNow() && objectC.saveAutosaveNow(), "separate object drafts saved");
    PersistenceService reopen;
    check(reopen.setAutosaveIdentity("document", "same-id", dir + "/drafts") && reopen.restoreAutosave(), "stable identity restores across service instances");
    check(reopen.currentGraph().toJson() == original.toJson(), "restored draft belongs to correct object");
    reopen.setCurrentGraph(graphWithId("newer-edit"));
    check(!reopen.saveJson(dir), "failed explicit save reported with pending edit");
    check(reopen.hasAutosave() && reopen.autosavePending() && reopen.currentGraph().nodes.front().id == "newer-edit", "failed explicit save preserves existing draft, timer, editing state");
    check(reopen.setAutosaveIdentity("document", "other-id", dir + "/drafts"), "object switch flushes pending old-object draft before switching");
    check(!reopen.hasAutosave() && !reopen.autosavePending(), "old timer cannot write graph to new identity");
    PersistenceService reopenOld;
    check(reopenOld.setAutosaveIdentity("document", "same-id", dir + "/drafts") && reopenOld.restoreAutosave() &&
          reopenOld.currentGraph().nodes.front().id == "newer-edit", "old object retains latest flushed edit");
    reopenOld.setAutosaveEnabled(false);
    reopenOld.setCurrentGraph(original);
    check(!reopenOld.autosavePending() && reopenOld.hasAutosave(), "disabled autosave stops timer and keeps existing recovery file");
    check(objectA.clearAutosave() && !objectA.hasAutosave() && objectB.hasAutosave() && objectC.hasAutosave(), "explicit discard removes only the matching object's draft");
    check(objectA.clearAutosave(), "clearing missing draft is idempotent");
    check(QFile::copy(objectB.autosavePath(), objectA.autosavePath()), "foreign draft copied to matching-path fixture");
    objectA.setCurrentGraph(original);
    check(!objectA.restoreAutosave() && objectA.currentGraph().toJson() == original.toJson(), "foreign draft identity cannot overwrite current object");
    check(objectA.clearAutosave(), "foreign draft explicit cleanup succeeds");
    PersistenceService switchFailure;
    switchFailure.setAutosavePath(dir);
    switchFailure.setCurrentGraph(original);
    check(!switchFailure.setAutosaveIdentity("document", "blocked-switch", dir + "/drafts") &&
          switchFailure.autosavePath() == dir && switchFailure.currentGraph().toJson() == original.toJson(),
          "failed pending draft flush preserves old identity and live graph");
    {
        PersistenceService closing;
        closing.setAutosavePath(dir + "/closing.json");
        closing.setCurrentGraph(original);
        check(closing.saveAutosaveNow(), "draft saved before ordinary close");
    }
    check(QFile::exists(dir + "/closing.json"), "ordinary destruction preserves existing draft");
    {
        QFile corrupt(dir + "/corrupt.json");
        check(corrupt.open(QIODevice::WriteOnly), "corrupt fixture opens");
        corrupt.write("{broken");
        corrupt.close();
        PersistenceService broken;
        broken.setAutosavePath(corrupt.fileName());
        broken.setCurrentGraph(original);
        check(!broken.restoreAutosave() && broken.currentGraph().toJson() == original.toJson(), "malformed draft cannot overwrite live graph");
        check(broken.hasAutosave() && broken.clearAutosave(), "damaged draft retained until explicit cleanup");
    }
    std::cout << "LOCAL: object-isolated drafts, safe recovery, failed save, enable control, explicit cleanup checked\n";

    // A 1.2 s single-shot timer coalesces multiple dirty events into one file.
    service.setCurrentGraph(original);
    service.markDirty();
    service.markDirty();
    QElapsedTimer timer;
    timer.start();
    QTest::qWait(600);
    service.markDirty();
    while (timer.elapsed() < 1650) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        QTest::qWait(10);
    }
    check(!service.hasAutosave(), "autosave does not fire before debounce window");
    while (!service.hasAutosave() && timer.elapsed() < 2400) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        QTest::qWait(10);
    }
    check(service.hasAutosave(), "autosave writes after restarted debounce window");
    std::cout << "LOCAL: debounce elapsed=" << timer.elapsed() << "ms including 600ms reset\n";

    // Changing the configured delay retimes a pending draft and preserves its contents.
    PersistenceService configurable;
    configurable.setAutosavePath(dir + "/configured-delay.json");
    configurable.setAutosaveIntervalMs(300000);
    configurable.setCurrentGraph(original);
    check(configurable.autosavePending(), "configured autosave is pending");
    configurable.setAutosaveIntervalMs(50);
    check(configurable.autosaveIntervalMs() == 50, "configured interval is applied");
    QElapsedTimer configuredTimer; configuredTimer.start();
    while (!configurable.hasAutosave() && configuredTimer.elapsed() < 1000) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        QTest::qWait(5);
    }
    const auto configuredDraft = configurable.loadJson(configurable.autosavePath());
    check(configuredDraft && configuredDraft->graph.toJson() == original.toJson(), "retimed autosave writes the actual graph");
    configurable.setAutosaveIntervalMs(-4);
    check(configurable.autosaveIntervalMs() == 1, "autosave interval clamps invalid lower bound");
    configurable.setAutosaveIntervalMs(999999);
    check(configurable.autosaveIntervalMs() == 300000, "autosave interval clamps invalid upper bound");

    PersistenceService recovery;
    recovery.setAutosavePath(service.autosavePath());
    check(recovery.hasAutosave(), "autosave is discoverable on startup");
    int asked = 0;
    check(recovery.recoverAutosave([&] { ++asked; return true; }), "startup recovery restores draft");
    check(asked == 1 && recovery.currentGraph().toJson() == original.toJson(), "recovery asks and restores complete graph");
    PersistenceService decline;
    decline.setAutosavePath(service.autosavePath());
    check(!decline.recoverAutosave([] { return false; }), "declined recovery leaves live state unchanged");
    check(decline.currentGraph().nodes.empty(), "declined recovery does not replace graph");

    if (const char* library = std::getenv("FFMPEGPP_LIB"); library && *library) {
        ffmpegpp::backend::CAbiBackend native(library, 30s);
        check(native.init(), "real backend initialized for FPPX roundtrip");
        PersistenceService nativeService(&native);
        nativeService.setCurrentGraph(original);
        const QString path = dir + "/native-roundtrip.fppx";
        ExportOptions options;
        options.description = "native roundtrip";
        const auto nativeExport = nativeService.exportFppx(path, options);
        check(nativeExport.success, "real backend exports V3 graph");
        const auto nativeImport = nativeService.importFppx(path);
        if (!nativeImport.success) std::cerr << "native import error: " << nativeImport.error << '\n';
        check(nativeImport.success && nativeImport.graph.has_value(), "real backend imports exported graph");
        check(nativeImport.graph && nativeImport.graph->toJson() == original.toJson(), "real FPPX V3 export/import graph semantic equality");

        std::cout << "REAL ABI: V3 plain roundtrip passed\n";
        for (const int algorithm : {1, 2}) {
            ExportOptions encryptedOptions;
            encryptedOptions.description = "native encrypted roundtrip";
            encryptedOptions.encrypted = true;
            encryptedOptions.encryptAlgo = algorithm;
            encryptedOptions.password = "correct horse battery staple";
            const QString encryptedPath = dir + "/native-aes-" + QString::number(algorithm) + ".fppx";
            check(nativeService.exportFppx(encryptedPath, encryptedOptions).success, "native backend exports selected AES algorithm");
            ImportOptions wrong;
            wrong.password = "wrong-password";
            const auto before = nativeService.currentGraph().toJson();
            const auto wrongImport = nativeService.importAndApply(encryptedPath, wrong);
            check(!wrongImport.success && wrongImport.retryPassword && !wrongImport.canApply(), "wrong password returns retryable failure");
            check(nativeService.currentGraph().toJson() == before, "wrong password keeps current editing graph");
            ImportOptions passwords;
            int prompts = 0;
            std::string retryError;
            passwords.passwordRetryPrompt = [&](const std::string& error) -> std::optional<std::string> {
                ++prompts;
                if (prompts == 2) retryError = error;
                if (prompts > 2) return std::nullopt;
                return prompts == 1 ? "wrong-password" : "correct horse battery staple";
            };
            const auto unlocked = nativeService.importFppx(encryptedPath, passwords);
            check(unlocked.canApply() && unlocked.graph->toJson() == original.toJson(), "AES wrong-then-correct retry restores complete graph");
            check(prompts == 2 && !retryError.empty(), "password retry receives backend error for same dialog");
            ImportOptions cancelled;
            cancelled.passwordRetryPrompt = [](const std::string&) -> std::optional<std::string> { return std::nullopt; };
            const auto cancel = nativeService.importAndApply(encryptedPath, cancelled);
            check(cancel.cancelled && !cancel.canApply() && nativeService.currentGraph().toJson() == before,
                  "cancelled password leaves live graph intact");
            std::cout << "REAL ABI: AES-" << (algorithm == 1 ? 128 : 256) << " export, wrong password, retry, cancel checked\n";
        }
        nativeService.setCurrentGraph(unknownGraph);
        const QString unknownPath = dir + "/native-unknown.fppx";
        check(nativeService.exportFppx(unknownPath).success, "native V3 exports unknown type and fields losslessly");
        ImportOptions declineUnknown;
        declineUnknown.forcePrompt = [](const auto&) { return false; };
        const auto declinedUnknown = nativeService.importAndApply(unknownPath, declineUnknown);
        check(!declinedUnknown.canApply() && declinedUnknown.cancelled, "native unknown type confirmation cancellation blocks apply");
        ImportOptions acceptUnknown;
        acceptUnknown.forcePrompt = [](const auto& ids) {
            return ids == std::vector<std::string>{"340282366920938463463374607431768211455"};
        };
        const auto forced = nativeService.importFppx(unknownPath, acceptUnknown);
        check(forced.canApply() && forced.forced && forced.graph->toJson() == unknownGraph.toJson(),
              "native V3 confirmed unknown 128-bit ID and nested extensions preserved");
        std::cout << "REAL ABI: unknown 128-bit ID confirmation and V3 semantic equality checked\n";

        auto legacyGraph = graphWithId("11111111-1111-4111-8111-111111111111");
        legacyGraph.nodes.emplace_back("22222222-2222-4222-8222-222222222222", PipelineStepType::output);
        legacyGraph.connections.emplace_back("33333333-3333-4333-8333-333333333333",
            legacyGraph.nodes[0].id, legacyGraph.nodes[1].id);
        nativeService.setCurrentGraph(legacyGraph);
        ExportOptions legacyOptions;
        legacyOptions.formatVersion = 1;
        const QString legacyPath = dir + "/native-legacy.fppx";
        const auto legacyExport = nativeService.exportFppx(legacyPath, legacyOptions);
        if (!legacyExport.success) std::cerr << "legacy export error: " << legacyExport.error << '\n';
        check(legacyExport.success, "real backend creates legacy fixture");
        ImportOptions declineLegacy;
        declineLegacy.legacyPrompt = [](const auto&, const auto&) { return false; };
        const auto declinedLegacy = nativeService.importAndApply(legacyPath, declineLegacy);
        check(declinedLegacy.legacyConversionRequired && declinedLegacy.cancelled && !declinedLegacy.canApply(), "real legacy conversion cancellation keeps graph");
        ImportOptions acceptLegacy;
        acceptLegacy.legacyPrompt = [](const auto&, const auto&) { return true; };
        const auto acceptedLegacy = nativeService.importFppx(legacyPath, acceptLegacy);
        check(acceptedLegacy.canApply() && acceptedLegacy.legacyConfirmed, "real legacy conversion requires explicit acceptance");
        std::cout << "REAL ABI: legacy export/import preview and conversion checked\n";
        native.shutdown();
    }

    else { std::cout << "REAL ABI: SKIPPED (FFMPEGPP_LIB unset); fake/local coverage only\n"; }

    fake.shutdown();
    if (failures != 0) std::cerr << failures << " persistence checks failed\n";
    std::cout << "persistence checks=" << checks << " failures=" << failures << '\n';
    return failures == 0 ? 0 : 1;
}
