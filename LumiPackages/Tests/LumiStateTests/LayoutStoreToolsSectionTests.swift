import Foundation
import Observation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Source Control'ün Changes / History bölümü ve Changes daraltması
/// `LayoutStore`'dadır (karar 72 gerekçesi): sekme değişince, panel kapanıp
/// açılınca ve yeniden açılışta korunur; Git ve Plastic ortak kullanır.
@MainActor
final class LayoutStoreToolsSectionTests: XCTestCase {
    private var config: FakeConfigService!
    private var store: LayoutStore!

    override func setUp() async throws {
        config = FakeConfigService()
        store = LayoutStore(config: config) { _, _ in false }
    }

    private func waitForPersist(minimumCount: Int = 1) async throws {
        let deadline = Date().addingTimeInterval(2)
        while await config.uiStateUpdateCount < minimumCount {
            if Date() > deadline { return XCTFail("persist gerçekleşmedi") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testDefaultsAreChangesAndExpanded() {
        XCTAssertEqual(store.sourceControlSection, .changes)
        XCTAssertFalse(store.isSourceControlChangesCollapsed)
    }

    /// Karar 9: hiç dokunulmamış durum anahtar üretmez.
    func testUntouchedStateWritesNoKeys() async throws {
        store.setProjectToolsTab(.sourceControl)
        try await waitForPersist()
        let written = await config.uiState()
        XCTAssertNil(written.sourceControlSection)
        XCTAssertNil(written.sourceControlChangesCollapsed)
    }

    func testSectionPersistsRestoresAndReturnToChangesIsWritten() async throws {
        store.setSourceControlSection(.history)
        try await waitForPersist()
        var written = await config.uiState()
        XCTAssertEqual(written.sourceControlSection, "history")

        let reloaded = LayoutStore(config: config) { _, _ in false }
        reloaded.load(state: written, openTabs: [])
        XCTAssertEqual(reloaded.sourceControlSection, .history)

        reloaded.setSourceControlSection(.changes)
        try await waitForPersist(minimumCount: 2)
        written = await config.uiState()
        XCTAssertEqual(written.sourceControlSection, "changes", "merge eski History'yi diskte bırakmasın")
    }

    func testChangesCollapsePersistsRestoresAndExpandWritesFalse() async throws {
        store.toggleSourceControlChangesCollapsed()
        try await waitForPersist()
        var written = await config.uiState()
        XCTAssertEqual(written.sourceControlChangesCollapsed, true)

        let reloaded = LayoutStore(config: config) { _, _ in false }
        reloaded.load(state: written, openTabs: [])
        XCTAssertTrue(reloaded.isSourceControlChangesCollapsed)

        reloaded.toggleSourceControlChangesCollapsed()
        try await waitForPersist(minimumCount: 2)
        written = await config.uiState()
        XCTAssertEqual(written.sourceControlChangesCollapsed, false)
    }

    func testUnknownSectionOnDiskFallsBackToChanges() {
        var state = UIState.defaults
        state.sourceControlSection = "blame"
        store.load(state: state, openTabs: [])
        XCTAssertEqual(store.sourceControlSection, .changes)
    }

    /// Değişmeyen değer ne diske yazılır ne gözlemcileri uyandırır.
    func testUnchangedValuesNeitherPersistNorInvalidate() async throws {
        let invalidations = InvalidationCounter()
        withObservationTracking {
            _ = store.sourceControlSection
            _ = store.isSourceControlChangesCollapsed
        } onChange: {
            invalidations.increment()
        }

        store.setSourceControlSection(.changes)
        store.setSourceControlChangesCollapsed(false)
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(invalidations.count, 0)
        let writes = await config.uiStateUpdateCount
        XCTAssertEqual(writes, 0)

        store.setSourceControlSection(.history)
        XCTAssertEqual(invalidations.count, 1)
    }
}

/// `withObservationTracking`'in `@Sendable` onChange'i için sayaç.
private final class InvalidationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int { lock.withLock { value } }

    func increment() { lock.withLock { value += 1 } }
}
