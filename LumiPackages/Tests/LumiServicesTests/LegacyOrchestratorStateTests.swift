import Foundation
import XCTest
import LumiKit
@testable import LumiServices

/// Orchestrator kaldırıldı (karar 114/123/124/126 geri alındı): onun yazdığı
/// `config.json` / `ui-state.json` anahtarları okumayı bozmaz, artık
/// okunmaz/yazılmaz ve karar 9 gereği bilinmeyen anahtar olarak diskte korunur.
final class LegacyOrchestratorStateTests: XCTestCase {
    private var tempHome: URL!
    private var paths: LumiPaths!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempHome = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumi-test-\(UUID().uuidString)")
        paths = LumiPaths(mode: .development, homeDirectory: tempHome)
        try paths.ensureDirectoriesExist()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempHome)
        try super.tearDownWithError()
    }

    private func write(_ content: String, to url: URL) throws {
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    private func readJSON(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testLegacyUIStateLoadsAndKeepsOrchestratorKeysUntouched() async throws {
        try write("""
        {
          "openTabs": [],
          "activeTab": null,
          "leftSidebarOpen": true,
          "rightSidebarOpen": false,
          "orchestratorCodexThreadID": "thread-1",
          "orchestratorWatchedSessions": ["s-1"],
          "orchestratorActivityCollapsed": true,
          "panelLayout": {
            "slots": {"left": ["tasks", "projects"], "right": ["projectTools"], "bottom": [], "innerRight": ["orchestrator"]},
            "widths": {"left": 280, "right": 340, "bottom": 280, "innerRight": 520},
            "autoReveal": ["innerRight"],
            "exclusiveRight": false
          },
          "visibleSlots": ["left", "innerRight"]
        }
        """, to: paths.uiStateFile)
        let service = ConfigService(paths: paths, writeDebounce: .milliseconds(20))

        let state = await service.uiState()
        XCTAssertEqual(state.panelLayout?.visibleSlots, [.left], "innerRight görünürlüğü düşer")
        XCTAssertEqual(state.panelLayout?.autoRevealSlots, [])
        XCTAssertEqual(state.panelLayout?.items(in: .left), [.tasks, .projects])

        await service.updateUIState { $0.leftSidebarOpen = false }
        await service.flushPendingWrites()

        let written = try readJSON(paths.uiStateFile)
        XCTAssertEqual(written["orchestratorCodexThreadID"] as? String, "thread-1", "bilinmeyen anahtar korunur (karar 9)")
        XCTAssertEqual(written["orchestratorWatchedSessions"] as? [String], ["s-1"])
        XCTAssertEqual(written["orchestratorActivityCollapsed"] as? Bool, true)
        XCTAssertEqual(written["visibleSlots"] as? [String], ["left"])
        let panel = try XCTUnwrap(written["panelLayout"] as? [String: Any])
        XCTAssertNil(panel["exclusiveRight"], "yerleşim Lumi'nindir — baştan yazılır")
        XCTAssertNil((panel["slots"] as? [String: Any])?["innerRight"])
        XCTAssertNil((panel["widths"] as? [String: Any])?["innerRight"])
    }

    func testLegacyDigestsKeyLoadsAndIsPreservedOnWrite() async throws {
        try write("""
        {
          "projectsRoot": "",
          "aiProvider": "claude",
          "terminalFontSize": 13,
          "orchestratorDigestsEnabled": false
        }
        """, to: paths.configFile)
        let service = ConfigService(paths: paths)

        let config = await service.config()
        XCTAssertEqual(config.terminalFontSize, 13)

        try await service.updateConfig { $0.terminalFontSize = 14 }

        let written = try readJSON(paths.configFile)
        XCTAssertEqual(written["terminalFontSize"] as? Int, 14)
        XCTAssertEqual(written["orchestratorDigestsEnabled"] as? Bool, false, "okunmaz ama silinmez (karar 9)")
    }
}
