import Foundation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// start/stop simetrisi (refactor plan 2.5 + 3.4 `StoreLifecycle` ön koşulu):
/// **`stop()` sonrası gelen event state'i DEĞİŞTİRMEZ.** Bugün üç farklı kalıp
/// var (start/stop, update/stop, hiçbiri); refactor bunları tekilleştirirken bu
/// testler kılavuz olur.
///
/// `RepoStore` ve `SettingsStore` karşılıkları kendi test dosyalarındadır.
@MainActor
final class StoreEventLifecycleTests: XCTestCase {
    private func waitUntil(
        _ description: String,
        _ condition: @MainActor () async -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(2)
        while await !condition() {
            if Date() > deadline { return XCTFail("koşul sağlanmadı: \(description)") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func makeTerminal(repo: String = "/repo") -> TerminalMeta {
        TerminalMeta(id: TerminalID(), name: "t", repoPath: repo, createdAt: Date())
    }

    // MARK: - TerminalListStore

    func testTerminalListStoreConsumesEventsAfterStart() async throws {
        let service = FakeTerminalService()
        let store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        defer { store.stop() }

        store.start()
        service.emit(.spawned(makeTerminal()))
        try await waitUntil("spawn tüketildi") { store.totalCount == 1 }
    }

    func testTerminalListStoreIgnoresEventsAfterStop() async throws {
        let service = FakeTerminalService()
        let store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))

        store.start()
        service.emit(.spawned(makeTerminal()))
        try await waitUntil("akış canlı") { store.totalCount == 1 }

        store.stop()
        service.emit(.spawned(makeTerminal()))
        service.emit(.spawned(makeTerminal()))
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(store.totalCount, 1, "stop sonrası event state'i değiştirmez")
    }

    func testTerminalListStoreStartIsIdempotent() async throws {
        let service = FakeTerminalService()
        let store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        defer { store.stop() }

        store.start()
        store.start()
        service.emit(.spawned(makeTerminal()))
        try await Task.sleep(for: .milliseconds(60))

        XCTAssertEqual(store.totalCount, 1, "iki tüketici olsaydı terminal iki kez eklenirdi")
    }

    func testTerminalListStoreStopThenStartResumes() async throws {
        let service = FakeTerminalService()
        let store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        defer { store.stop() }

        store.start()
        store.stop()
        store.start()
        service.emit(.spawned(makeTerminal()))
        try await waitUntil("yeniden tüketim") { store.totalCount == 1 }
    }

    /// Faz 3.4 (`StoreLifecycle` + `EventConsumer`) düzeltmesi: eskiden
    /// `stop()` yalnız `Task.cancel()` çağırıyordu; tüketici `for await`'te
    /// askıdaysa iptal bir sonraki tura kadar görülmüyor, start-stop-start
    /// penceresinde aynı event İKİ KEZ uygulanabiliyordu. Bu test o yarışı
    /// bilerek açar: hiç uyku yok, üç çağrı arka arkaya, sonra event.
    func testStopIsSynchronousSoRestartDoesNotDoubleApplyEvents() async throws {
        let service = FakeTerminalService()
        let store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        defer { store.stop() }
        let meta = makeTerminal()

        store.start()
        store.stop()
        store.start()
        service.emit(.spawned(meta))

        try await waitUntil("yeniden tüketim") { store.totalCount == 1 }
        // Eski tüketici de uyanıp uygulasaydı sayaç 2 olurdu.
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(store.totalCount, 1, "iptal edilen tüketici event uygulayamaz")
    }

    /// `stop()` DÖNDÜĞÜ anda garanti yürürlüktedir: hemen ardından emit edilen
    /// event hiçbir mutasyon doğurmaz (eskiden iptal gecikirdi).
    func testEventEmittedImmediatelyAfterStopIsIgnored() async throws {
        let service = FakeTerminalService()
        let store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))

        store.start()
        store.stop()
        service.emit(.spawned(makeTerminal()))
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(store.totalCount, 0)
    }
}
