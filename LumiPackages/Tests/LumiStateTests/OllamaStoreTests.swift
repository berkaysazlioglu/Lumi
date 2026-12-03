import Foundation
import LumiKit
@testable import LumiState
import LumiTestSupport
import XCTest

/// Karar 178: Ollama bölümünün durumu — tazeleme, indirme → kayıt, iptal,
/// silme → kaydın düşmesi, boşaltma, launch öncesi başlatma.
@MainActor
final class OllamaStoreTests: XCTestCase {
    private var ollama: FakeOllamaService!
    private var records: FakeCustomModelService!
    private var toasts: ToastStore!
    private var models: CustomModelStore!
    private var store: OllamaStore { models.ollama }

    override func setUp() async throws {
        ollama = FakeOllamaService(status: .running(version: "0.40.0"))
        records = FakeCustomModelService()
        toasts = ToastStore(autoDismissAfter: 60)
        models = CustomModelStore(service: records, ollama: ollama, toasts: toasts)
    }

    func testCreatingTheStoreDoesNotTouchOllama() async {
        let count = await ollama.statusCount
        XCTAssertEqual(count, 0, "açılışta Ollama'ya istek atılmaz")
        XCTAssertEqual(store.status, .unknown)
    }

    func testRefreshWhileStoppedClearsTheLists() async {
        await ollama.setStatus(.stopped(isInstalled: true))
        await store.refresh()
        XCTAssertEqual(store.status, .stopped(isInstalled: true))
        XCTAssertTrue(store.installed.isEmpty)
    }

    func testDownloadedCatalogModelBecomesARecordNamedAfterTheCatalog() async {
        store.download("qwen3.6:35b")
        XCTAssertTrue(store.isDownloading("qwen3.6:35b"))
        await waitUntil { !self.store.isDownloading("qwen3.6:35b") && !self.models.models.isEmpty }

        XCTAssertTrue(store.isInstalled("qwen3.6:35b"))
        XCTAssertEqual(models.models.map(\.name), ["Qwen 3.6 35B"])
        let record = try? XCTUnwrap(models.ollamaRecord(for: "qwen3.6:35b"))
        XCTAssertEqual(record?.definition.baseURL, "http://localhost:11434")
        XCTAssertEqual(record?.definition.model, "qwen3.6:35b")
    }

    func testDownloadStartsAStoppedServerFirst() async {
        await ollama.setStatus(.stopped(isInstalled: true))
        store.download("qwen3.8:27b")
        await waitUntil { !self.store.isDownloading("qwen3.8:27b") }

        let startCount = await ollama.startCount
        XCTAssertEqual(startCount, 1)
        XCTAssertTrue(store.isInstalled("qwen3.8:27b"))
    }

    func testCancelledDownloadLeavesNoRecord() async {
        await ollama.setPullHangs(true)
        store.download("qwen3-coder:30b")
        await waitUntil { await self.ollama.pulled == ["qwen3-coder:30b"] }

        store.cancelDownload("qwen3-coder:30b")
        await waitUntil { !self.store.isDownloading("qwen3-coder:30b") }

        XCTAssertTrue(models.models.isEmpty)
        XCTAssertEqual(toasts.toasts.last?.title, "Download cancelled")
    }

    func testFailedDownloadShowsTheErrorAndLeavesNoRecord() async {
        await ollama.setPullFailure(LumiError.ollamaFailed(operation: "download", detail: "file does not exist"))
        store.download("qwen9:1b")
        await waitUntil { !self.store.isDownloading("qwen9:1b") }

        XCTAssertTrue(models.models.isEmpty)
        XCTAssertEqual(toasts.toasts.last?.kind, .error)
    }

    func testAnExistingRecordIsNotDuplicated() async {
        await models.addOllamaRecord(for: "qwen3.6:35b")
        await models.addOllamaRecord(for: "qwen3.6:35b")
        XCTAssertEqual(models.models.count, 1)
    }

    func testDeletingAModelRemovesItsRecords() async {
        await models.addOllamaRecord(for: "qwen3.6:35b")
        await models.addOllamaRecord(for: "qwen3.8:27b")

        await store.delete("qwen3.6:35b")

        let deleted = await ollama.deleted
        XCTAssertEqual(deleted, ["qwen3.6:35b"])
        XCTAssertEqual(models.models.map(\.name), ["Qwen 3.8 27B"])
    }

    func testUnloadEmptiesMemory() async {
        await ollama.setLoaded([OllamaLoadedModel(name: "qwen3.6:35b", sizeBytes: 26_000_000_000)])
        await store.refresh()
        XCTAssertEqual(store.loaded.count, 1)

        await store.unload("qwen3.6:35b")

        XCTAssertTrue(store.loaded.isEmpty)
    }

    func testPrepareLaunchStartsOllamaOnlyForLocalRecords() async {
        await ollama.setStatus(.stopped(isInstalled: true))
        let remote = CustomModel(envFilePath: "/tmp/d.env", definition: CustomModelPreset.deepSeek.definition)
        await models.prepareLaunch(remote)
        var startCount = await ollama.startCount
        XCTAssertEqual(startCount, 0)

        let local = CustomModel(envFilePath: "/tmp/q.env", definition: .ollama(name: "Q", model: "qwen3.6:35b"))
        await models.prepareLaunch(local)
        startCount = await ollama.startCount
        XCTAssertEqual(startCount, 1)
    }

    func testMemoryWarningThreshold() {
        let small = OllamaStore(service: ollama, toasts: toasts, physicalMemoryBytes: 32_000_000_000)
        XCTAssertFalse(small.exceedsMemory(23_000_000_000))
        XCTAssertTrue(small.exceedsMemory(52_000_000_000))
    }

    func testTagsWithoutAVersionMatchLatest() {
        XCTAssertTrue(OllamaStore.sameModel("qwen3-coder-next", "qwen3-coder-next:latest"))
        XCTAssertFalse(OllamaStore.sameModel("qwen3.6:35b", "qwen3.6:27b"))
    }

    private func waitUntil(_ condition: @escaping @MainActor () async -> Bool) async {
        for _ in 0 ..< 300 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("koşul zamanında gerçekleşmedi")
    }
}
