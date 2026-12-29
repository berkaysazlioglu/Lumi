import Foundation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Projects ▸ `Remote` bölümünün kalıcı daraltma durumu (`LayoutStore+RemoteSidebar`).
@MainActor
final class LayoutStoreRemoteSidebarTests: XCTestCase {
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

    func testRemoteSidebarCollapsePersistsAndRestores() async throws {
        XCTAssertFalse(store.isSidebarRemoteCollapsed, "varsayılan açık")
        XCTAssertFalse(store.isRemoteHubCollapsed("hub-1"), "varsayılan açık")
        store.toggleSidebarRemoteCollapsed()
        store.toggleRemoteHubCollapsed("hub-1")
        store.toggleRemoteProjectCollapsed(hubId: "hub-1", path: "/r/alpha")
        store.toggleRemoteOtherCollapsed(hubId: "hub-1")
        store.toggleRemoteAgentListCollapsed(hubId: "hub-1", path: "/r/beta")
        try await waitForPersist(minimumCount: 5)
        let written = await config.uiState()

        let reloaded = LayoutStore(config: config) { _, _ in false }
        reloaded.load(state: written, openTabs: [])
        XCTAssertTrue(reloaded.isSidebarRemoteCollapsed)
        XCTAssertTrue(reloaded.isRemoteHubCollapsed("hub-1"))
        XCTAssertTrue(reloaded.isRemoteProjectCollapsed(hubId: "hub-1", path: "/r/alpha"))
        XCTAssertTrue(reloaded.isRemoteOtherCollapsed(hubId: "hub-1"))
        XCTAssertTrue(reloaded.isRemoteAgentListCollapsed(hubId: "hub-1", path: "/r/beta"))
        // Kök checkout'un yolu proje yoluyla aynı — iki küme ayrıdır.
        XCTAssertFalse(reloaded.isRemoteAgentListCollapsed(hubId: "hub-1", path: "/r/alpha"))
        // Aynı yol başka Mac'te bağımsızdır; yerel panelin kümelerine de sızmaz.
        XCTAssertFalse(reloaded.isRemoteProjectCollapsed(hubId: "hub-2", path: "/r/alpha"))
        XCTAssertFalse(reloaded.isRemoteOtherCollapsed(hubId: "hub-2"))
        XCTAssertFalse(reloaded.isSidebarProjectCollapsed("/r/alpha"))
    }

    /// Hiç dokunulmamış anahtar yazılmaz (karar 9); yazılmış olan boş / `false` da yazılır.
    func testRemoteSidebarKeysAreAdditive() async throws {
        store.setRemoteHubCollapsed("hub-1", false)
        store.setProjectToolsTab(.agentHistory)
        try await waitForPersist()
        var written = await config.uiState()
        let updates = await config.uiStateUpdateCount
        XCTAssertEqual(updates, 1, "değişmeyen değer yazılmaz")
        XCTAssertNil(written.sidebarRemoteCollapsed)
        XCTAssertNil(written.collapsedRemoteHubs)
        XCTAssertNil(written.collapsedRemoteProjects)
        XCTAssertNil(written.collapsedRemoteAgentLists)

        store.toggleSidebarRemoteCollapsed()
        store.setRemoteHubCollapsed("hub-1", true)
        store.toggleSidebarRemoteCollapsed()
        store.setRemoteHubCollapsed("hub-1", false)
        try await waitForPersist(minimumCount: 5)
        written = await config.uiState()
        XCTAssertEqual(written.sidebarRemoteCollapsed, false)
        XCTAssertEqual(written.collapsedRemoteHubs, [])
        XCTAssertNil(written.collapsedRemoteProjects, "dokunulmayan küme anahtar üretmez")
    }

    func testForgettingARemoteHubDropsOnlyItsKeys() async throws {
        for hub in ["hub-1", "hub-2"] {
            store.setRemoteHubCollapsed(hub, true)
            store.toggleRemoteProjectCollapsed(hubId: hub, path: "/r/alpha")
            store.toggleRemoteOtherCollapsed(hubId: hub)
            store.toggleRemoteAgentListCollapsed(hubId: hub, path: "/r/alpha")
        }
        store.forgetRemoteHub("hub-1")
        try await waitForPersist(minimumCount: 9)
        let written = await config.uiState()
        XCTAssertEqual(written.collapsedRemoteHubs, ["hub-2"])
        XCTAssertEqual(written.collapsedRemoteProjects, [
            RemoteSidebarKey.project(hubId: "hub-2", path: "/r/alpha"), RemoteSidebarKey.other(hubId: "hub-2"),
        ].sorted())
        XCTAssertEqual(written.collapsedRemoteAgentLists, [RemoteSidebarKey.agentList(hubId: "hub-2", checkoutPath: "/r/alpha")])
    }
}
