import Foundation
import XCTest
import LumiKit
@testable import LumiState

/// Settings yazım yarışı: diske sırayla inen yazımların `configChanged`
/// olayları ARA hâli taşır. Yerel yazım beklerken bu olaylar optimistik
/// değeri ezmemeli — ezdiğinde hızlı yazılan metin alanı harf kaybediyor,
/// ardışık toggle'lar bir an geri sıçrıyordu.
@MainActor
final class SettingsStoreWriteRaceTests: XCTestCase {
    private var config: SequencedConfigService!
    private var store: SettingsStore!

    override func setUp() async throws {
        config = SequencedConfigService()
        store = SettingsStore(config: config, toasts: ToastStore(autoDismissAfter: 60))
        store.start()
        try await waitUntil("abonelik + ilk okuma") { self.config.subscriberCount >= 1 }
    }

    override func tearDown() async throws {
        store.stop()
    }

    func testIntermediateWriteEventDoesNotRevertNewerOptimisticValue() async throws {
        // İlk yazım hemen iner (olayı "a" taşır), ikincisi gecikir.
        await config.setWriteDelays([.zero, .milliseconds(300)])

        store.updateSessionTrigger { $0.prompt = "a" }
        store.updateSessionTrigger { $0.prompt = "ab" }

        try await waitUntil("ilk yazımın olayı yayınlandı") { await self.config.writesCompleted >= 1 }
        try await Task.sleep(for: .milliseconds(50)) // olay tüketicisine zaman tanı
        XCTAssertEqual(store.current.sessionTrigger.prompt, "ab", "ara olay yazılan metni geri almamalı")

        try await waitUntil("son değer diske indi ve uzlaştı") {
            let persisted = await self.config.config().sessionTrigger.prompt
            return persisted == "ab" && self.store.current.sessionTrigger.prompt == "ab"
        }
    }

    func testExternalChangeDuringPendingWriteArrivesAfterReconcile() async throws {
        await config.setWriteDelays([.milliseconds(150)])

        store.setTerminalCursorBlink(false)
        try await waitUntil("yerel yazım başladı") { await self.config.writesStarted >= 1 }
        // Yazım sürerken başka bir yazar (ör. Lumi MCP) font boyutunu değiştirir.
        try await config.updateConfig { $0.terminalFontSize = 18 }

        try await waitUntil("dış değişiklik uzlaşmayla geldi") {
            self.store.current.terminalFontSize == 18 && self.store.current.terminalCursorBlink == false
        }
    }

    func testEventWithoutPendingWriteStillApplies() async throws {
        try await config.updateConfig { $0.terminalFontSize = 20 }
        try await waitUntil("olay uygulandı") { self.store.current.terminalFontSize == 20 }
    }

    func testRefreshDuringPendingWriteKeepsOptimisticValue() async throws {
        await config.setWriteDelays([.milliseconds(200)])
        store.setTerminalFontFamily("Menlo")

        await store.refresh()
        XCTAssertEqual(store.current.terminalFontFamily, "Menlo", "uçan yazımın değeri diskle ezilmez")
        try await waitUntil("diske indi") { await self.config.config().terminalFontFamily == "Menlo" }
    }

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
}

/// Gerçek `ConfigService` gibi her yazımda `configChanged` yayınlayan, yazım
/// başına gecikme sürülebilen çift (paylaşılan `FakeConfigService` olay
/// yayınlamaz).
private actor SequencedConfigService: ConfigServicing {
    private var stored = AppConfig.defaults
    private var delays: [Duration] = []
    private let broadcaster = EventBroadcaster<ConfigEvent>(label: "test-config")
    private let subscriptions = Counter()
    private(set) var writesStarted = 0
    private(set) var writesCompleted = 0

    func setWriteDelays(_ value: [Duration]) { delays = value }

    func config() -> AppConfig { stored }

    func updateConfig(_ mutate: @Sendable (inout AppConfig) -> Void) async throws {
        writesStarted += 1
        let delay = delays.isEmpty ? Duration.zero : delays.removeFirst()
        if delay > .zero { try? await Task.sleep(for: delay) }
        let old = stored
        var updated = old
        mutate(&updated)
        stored = updated
        writesCompleted += 1
        guard updated != old else { return }
        broadcaster.send(.configChanged(old: old, new: updated))
    }

    func uiState() -> UIState { .defaults }
    func updateUIState(_ mutate: @Sendable (inout UIState) -> Void) {}
    func isFirstRun() -> Bool { false }
    func flushPendingWrites() {}

    nonisolated var subscriberCount: Int { subscriptions.value }

    nonisolated func events() -> AsyncStream<ConfigEvent> {
        let stream = broadcaster.stream()
        subscriptions.increment()
        return stream
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func increment() { lock.withLock { count += 1 } }
    }
}
