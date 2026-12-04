import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 182: Ollama araçları `OllamaStore` üzerinden — sormak başlatmaz,
/// indirme hemen döner ve bitince kayıt doğar, hatalar ajana döner, Lumi
/// Ollama'yı kurmaz.
@MainActor
final class LumiOllamaToolboxTests: XCTestCase {
    private var ollama: FakeOllamaService!
    private var records: FakeCustomModelService!
    private var models: CustomModelStore!
    private var toolbox: LumiOllamaToolbox!

    private func make(
        status: OllamaStatus = .running(version: "0.40.0"),
        installed: [OllamaInstalledModel] = [],
        loaded: [OllamaLoadedModel] = [],
        records existing: [CustomModel] = []
    ) async {
        ollama = FakeOllamaService(status: status, installed: installed, loaded: loaded)
        records = FakeCustomModelService(models: existing)
        models = CustomModelStore(service: records, ollama: ollama, toasts: ToastStore(autoDismissAfter: 60))
        await models.load()
        toolbox = LumiOllamaToolbox(models: models)
    }

    private func run(_ tool: String, _ args: [String: Any] = [:]) async -> MCPToolResult {
        await toolbox.call(name: tool, arguments: try! JSONSerialization.data(withJSONObject: args))
    }

    private func object(_ result: MCPToolResult) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
    }

    private func waitUntil(_ condition: @escaping @MainActor () async -> Bool) async {
        for _ in 0 ..< 300 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("koşul zamanında gerçekleşmedi")
    }

    private static func ollamaRecord(_ name: String, model: String) -> CustomModel {
        CustomModel(envFilePath: "\(FakeCustomModelService.directory)/\(name).env",
                    definition: .ollama(name: name, model: model))
    }

    // MARK: - ollama_status / ollama_start

    func testStatusOfAStoppedServerDoesNotStartIt() async throws {
        await make(status: .stopped(installation: FakeOllamaService.installedApp))

        let payload = try object(await run(LumiOllamaTools.status))

        XCTAssertEqual(payload["state"] as? String, "stopped")
        let suggested = try XCTUnwrap(payload["suggested"] as? [[String: Any]])
        XCTAssertEqual(suggested.map { $0["tag"] as? String }, OllamaCatalogEntry.qwen.map(\.tag))
        let startCount = await ollama.startCount
        XCTAssertEqual(startCount, 0, "sormak başlatmaz")
    }

    func testMissingOllamaOffersTheInstallAndNothingIsPulled() async throws {
        await make(status: .stopped(installation: nil))

        let payload = try object(await run(LumiOllamaTools.status))
        XCTAssertEqual(payload["state"] as? String, "not-installed")
        let note = try XCTUnwrap(payload["note"] as? String)
        XCTAssertTrue(note.contains("ollama_install"), note)
        XCTAssertTrue(note.contains(OllamaStatus.downloadPageURL.absoluteString))

        let download = await run(LumiOllamaTools.download, ["model": "qwen3.8:27b"])
        XCTAssertTrue(download.isError)
        let start = await run(LumiOllamaTools.start)
        XCTAssertTrue(start.isError)
        let (pulled, startCount) = (await ollama.pulled, await ollama.startCount)
        XCTAssertTrue(pulled.isEmpty)
        XCTAssertEqual(startCount, 0, "kurulu olmayanı başlatmayı denemez")
    }

    func testStatusShowsTheInstallLumiUses() async throws {
        await make(status: .stopped(installation: .cli("/opt/homebrew/bin/ollama")))

        let payload = try object(await run(LumiOllamaTools.status))

        XCTAssertEqual(payload["state"] as? String, "stopped")
        let installation = try XCTUnwrap(payload["installation"] as? [String: String])
        XCTAssertEqual(installation, ["kind": "cli", "path": "/opt/homebrew/bin/ollama"])
    }

    // MARK: - ollama_install

    func testInstallReferencesAnExistingInstallInsteadOfInstalling() async {
        await make(status: .stopped(installation: .app("/Users/me/Tools/Ollama.app")))

        let result = await run(LumiOllamaTools.install)

        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("/Users/me/Tools/Ollama.app"), result.text)
        let count = await ollama.installCount
        XCTAssertEqual(count, 0)
    }

    func testInstallStartsInTheBackgroundAndStatusFollowsIt() async throws {
        await make(status: .stopped(installation: nil))
        await ollama.setInstallHangs(true)

        let result = await run(LumiOllamaTools.install)
        XCTAssertFalse(result.isError, result.text)
        await waitUntil { self.models.ollama.installProgress?.stage == .verifying }

        let payload = try object(await run(LumiOllamaTools.status))
        XCTAssertEqual(payload["state"] as? String, "installing")
        XCTAssertNotNil(payload["installing"])
        let download = await run(LumiOllamaTools.download, ["model": "qwen3.8:27b"])
        XCTAssertTrue(download.isError, "kurulum bitmeden indirme yok")
        XCTAssertTrue(download.text.contains("being installed"), download.text)

        models.ollama.cancelInstall()
        await waitUntil { !self.models.ollama.isInstalling }
    }

    func testInstallFailureShowsUpInStatus() async throws {
        await make(status: .stopped(installation: nil))
        await ollama.setInstallFailure(LumiError.ollamaFailed(operation: "install Ollama", detail: "not signed"))

        _ = await run(LumiOllamaTools.install)
        await waitUntil { !self.models.ollama.isInstalling }

        let payload = try object(await run(LumiOllamaTools.status))
        XCTAssertTrue((payload["installFailure"] as? String)?.contains("not signed") == true, "\(payload)")
    }

    func testStartFailureReachesTheAgent() async {
        await make(status: .stopped(installation: FakeOllamaService.installedApp))
        await ollama.setFailure(LumiError.ollamaFailed(operation: "start Ollama", detail: "no answer in 20 s"))

        let result = await run(LumiOllamaTools.start)

        XCTAssertTrue(result.isError)
        XCTAssertTrue(result.text.contains("no answer in 20 s"), result.text)
    }

    func testStartRunsAStoppedServer() async {
        await make(status: .stopped(installation: FakeOllamaService.installedApp))

        let result = await run(LumiOllamaTools.start)

        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("0.40.0"))
        let again = await run(LumiOllamaTools.start)
        XCTAssertTrue(again.text.contains("already running"))
        let startCount = await ollama.startCount
        XCTAssertEqual(startCount, 1)
    }

    // MARK: - ollama_download / ollama_cancel_download

    func testDownloadReturnsAtOnceAndFinishesWithARecord() async throws {
        await make()

        let result = await run(LumiOllamaTools.download, ["model": "qwen3.6:35b"])

        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("Qwen 3.6 35B"), "beklenen kayıt adı söylenir")
        await waitUntil { self.models.ollamaRecord(for: "qwen3.6:35b") != nil }
        let payload = try object(await run(LumiOllamaTools.status))
        let downloaded = try XCTUnwrap(payload["downloaded"] as? [[String: Any]])
        XCTAssertEqual(downloaded.first?["record"] as? String, "Qwen 3.6 35B")
    }

    func testDownloadingAnInstalledModelOnlyAddsItsRecord() async {
        await make(installed: [OllamaInstalledModel(name: "qwen3.8:27b", sizeBytes: 18)])

        let result = await run(LumiOllamaTools.download, ["model": "qwen3.8:27b"])

        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("already downloaded"))
        let pulled = await ollama.pulled
        XCTAssertTrue(pulled.isEmpty)
        XCTAssertEqual(models.ollamaRecord(for: "qwen3.8:27b")?.name, "Qwen 3.8 27B")
    }

    func testModelNamesAreValidatedBeforeAnythingRuns() async {
        await make()

        for bad in ["qwen; rm -rf ~", "-qwen", "qwen 3", "qwen$(x)"] {
            let result = await run(LumiOllamaTools.download, ["model": bad])
            XCTAssertTrue(result.isError, bad)
        }
        let pulled = await ollama.pulled
        XCTAssertTrue(pulled.isEmpty)
    }

    func testFailedDownloadShowsUpInStatus() async throws {
        await make()
        await ollama.setPullFailure(LumiError.ollamaFailed(operation: "download", detail: "manifest not found"))

        _ = await run(LumiOllamaTools.download, ["model": "qwen9:1b"])
        await waitUntil { !self.models.ollama.failedDownloads.isEmpty }

        let payload = try object(await run(LumiOllamaTools.status))
        let failed = try XCTUnwrap(payload["failedDownloads"] as? [String: String])
        XCTAssertTrue(failed["qwen9:1b"]?.contains("manifest not found") == true, "\(failed)")
        XCTAssertNil(models.ollamaRecord(for: "qwen9:1b"))
    }

    func testCancelStopsARunningDownload() async {
        await make()
        await ollama.setPullHangs(true)
        _ = await run(LumiOllamaTools.download, ["model": "qwen3-coder-next"])

        let wrong = await run(LumiOllamaTools.cancelDownload, ["model": "qwen3.8:27b"])
        XCTAssertTrue(wrong.isError)
        XCTAssertTrue(wrong.text.contains("qwen3-coder-next"), "süren indirmeler sayılır")

        let result = await run(LumiOllamaTools.cancelDownload, ["model": "qwen3-coder-next:latest"])
        XCTAssertFalse(result.isError, result.text)
        await waitUntil { !self.models.ollama.isDownloading("qwen3-coder-next") }
        XCTAssertNil(models.ollamaRecord(for: "qwen3-coder-next"))
    }

    // MARK: - ollama_unload / ollama_delete

    func testUnloadMatchesTheLatestTag() async {
        await make(loaded: [OllamaLoadedModel(name: "qwen3-coder-next:latest", sizeBytes: 52)])

        let result = await run(LumiOllamaTools.unload, ["model": "qwen3-coder-next"])

        XCTAssertFalse(result.isError, result.text)
        let unloaded = await ollama.unloaded
        XCTAssertEqual(unloaded, ["qwen3-coder-next:latest"])
        let miss = await run(LumiOllamaTools.unload, ["model": "qwen3-coder-next"])
        XCTAssertTrue(miss.isError, "artık RAM'de değil")
    }

    func testDeleteRemovesTheModelAndTheRecordsThatOpenIt() async {
        await make(
            installed: [OllamaInstalledModel(name: "qwen3.8:27b", sizeBytes: 18)],
            records: [Self.ollamaRecord("Qwen 3.8 27B", model: "qwen3.8:27b")]
        )

        let result = await run(LumiOllamaTools.delete, ["model": "qwen3.8:27b"])

        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("Qwen 3.8 27B"), "kaldırılan kayıtlar söylenir")
        let deleted = await ollama.deleted
        XCTAssertEqual(deleted, ["qwen3.8:27b"])
        XCTAssertTrue(models.models.isEmpty)
    }

    func testDeleteFailureReachesTheAgentAndKeepsTheRecord() async {
        await make(
            installed: [OllamaInstalledModel(name: "qwen3.8:27b", sizeBytes: 18)],
            records: [Self.ollamaRecord("Qwen 3.8 27B", model: "qwen3.8:27b")]
        )
        await ollama.setFailure(LumiError.ollamaFailed(operation: "delete qwen3.8:27b", detail: "busy"))

        let result = await run(LumiOllamaTools.delete, ["model": "qwen3.8:27b"])

        XCTAssertTrue(result.isError)
        XCTAssertTrue(result.text.contains("busy"), result.text)
        XCTAssertEqual(models.models.count, 1)
    }
}
