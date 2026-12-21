import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 155: ayar araçları yalnız izin listesindeki anahtarları okur/yazar;
/// geçersiz tek bir değer bütün çağrıyı değişikliksiz reddeder.
@MainActor
final class LumiSettingsToolboxTests: XCTestCase {
    private var config: FakeConfigService!
    private var shared: SharedStores!
    private var usage: UsageStore!
    private var toolbox: LumiSettingsToolbox!

    override func setUp() async throws {
        config = FakeConfigService()
        shared = SharedStores.make(config: config, terminal: FakeTerminalService(), toastAutoDismissAfter: 60)
        let window = UsageWindow(percentUsed: 42, resetsAt: nil, resetsRaw: "3pm", timezone: nil)
        let snapshot = UsageSnapshot(
            limits: [UsageLimit(kind: .session, rawLabel: "Current session", window: window)],
            mode: .subscription, fetchedAt: Date(timeIntervalSince1970: 0)
        )
        usage = UsageStore(service: FakeUsageService(outcome: .success(snapshot)))
        toolbox = LumiSettingsToolbox(
            settings: shared.settings, layout: shared.layout,
            usageStores: { [unowned self] in [.claude: self.usage] }
        )
    }

    private func run(_ tool: String, _ args: [String: Any] = [:]) async -> MCPToolResult {
        await toolbox.call(name: tool, arguments: try! JSONSerialization.data(withJSONObject: args))
    }

    private func object(_ result: MCPToolResult) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
    }

    /// `SettingsStore.apply` optimistik yazar, kalıcılığı ayrı Task'ta bitirir.
    private func persisted() async throws -> AppConfig {
        for _ in 0 ..< 200 {
            let stored = await config.config()
            if stored == shared.settings.current { return stored }
            try await Task.sleep(for: .milliseconds(5))
        }
        return await config.config()
    }

    func testGetListsEveryCatalogKeyWithValueAndAcceptedValues() async throws {
        let payload = try object(await run(LumiSettingsTools.getSettings))
        let rows = try XCTUnwrap(payload["settings"] as? [String: [String: Any]])

        XCTAssertEqual(Set(rows.keys), Set(LumiSetting.all.map(\.key)))
        XCTAssertEqual(rows["terminalFontSize"]?["value"] as? Int, 13)
        XCTAssertEqual(rows["terminalFontSize"]?["accepts"] as? String, "integer 10–24")
        XCTAssertEqual(rows["computerAwakeMode"]?["accepts"] as? [String], ["on", "auto", "off"])
        XCTAssertEqual(rows["notifications.sound"]?["value"] as? Bool, true)
        XCTAssertEqual(rows["uiScale"]?["value"] as? Double, 1)
    }

    /// İzin listesi: sırlar, hesaplar, dışarı açan ve kod çalıştıran ayarlar yok.
    func testCatalogExposesNoSecretAccountRemoteOrCodeRunningSetting() {
        let keys = LumiSetting.all.map { $0.key.lowercased() }
        XCTAssertEqual(Set(keys).count, keys.count, "anahtarlar tekil")
        let forbidden = ["token", "password", "secret", "account", "remote", "hub", "relay", "server", "mods",
                         "hooks", "quickcommand", "sessiontrigger", "tasksource", "paths", "lidsleep", "onboarding"]
        for key in keys {
            XCTAssertNil(forbidden.first { key.contains($0) }, key)
        }
    }

    func testUpdateWritesConfigAndLayoutThroughTheStores() async throws {
        let result = await run(LumiSettingsTools.updateSettings, ["settings": [
            "terminalFontSize": 16, "notifications.sound": false, "computerAwakeMode": "auto",
            "usageAutoRefresh.intervalMinutes": 1, "aiProvider": "codex", "terminalFontFamily": "Menlo",
            "uiScale": 1.25, "uiFontFamily": "jetbrainsMono", "panels.right": false, "panels.autoRevealLeft": true,
        ] as [String: Any]])

        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("terminalFontSize = 16"), result.text)
        let stored = try await persisted()
        XCTAssertEqual(stored.terminalFontSize, 16)
        XCTAssertFalse(stored.notifications.sound)
        XCTAssertEqual(stored.computerAwakeMode, .auto)
        XCTAssertEqual(stored.usageAutoRefresh.intervalMinutes, 1)
        XCTAssertEqual(stored.aiProvider, .codex)
        XCTAssertEqual(stored.terminalFontFamily, "Menlo")
        XCTAssertEqual(shared.layout.uiScale, 1.25)
        XCTAssertEqual(shared.layout.uiFontFamily, .jetBrainsMono)
        XCTAssertFalse(shared.layout.isSlotVisible(.right))
        XCTAssertTrue(shared.layout.isAutoReveal(.left))
    }

    /// Karar 208: `default` seçimi kaldırır (Claude Code'un kendi varsayılanı).
    func testClaudeLaunchDefaultsCanBeSetAndCleared() async throws {
        var result = await run(LumiSettingsTools.updateSettings, ["settings": [
            "claudeDefaultModel": "opus", "claudeDefaultEffort": "xhigh",
        ]])
        XCTAssertFalse(result.isError, result.text)
        var stored = try await persisted()
        XCTAssertEqual(stored.claudeLaunchDefaults, ClaudeLaunchDefaults(model: .opus, effort: .xhigh))

        result = await run(LumiSettingsTools.updateSettings, ["settings": ["claudeDefaultModel": "default"]])
        XCTAssertFalse(result.isError, result.text)
        stored = try await persisted()
        XCTAssertEqual(stored.claudeLaunchDefaults, ClaudeLaunchDefaults(effort: .xhigh))

        result = await run(LumiSettingsTools.updateSettings, ["settings": ["claudeDefaultEffort": "extreme"]])
        XCTAssertTrue(result.isError, "tanınmayan effort reddedilir")
    }

    func testOneInvalidValueRejectsTheWholeCallWithoutChanges() async throws {
        let before = shared.settings.current
        let cases: [[String: Any]] = [
            ["terminalFontSize": 15, "agentHooksEnabled": false],
            ["terminalFontSize": 99],
            ["terminalFontSize": 12.5],
            ["notifications.sound": 1],
            ["notifications.sound": "false"],
            ["computerAwakeMode": "always"],
            ["usageAutoRefresh.intervalMinutes": 15],
            ["uiScale": 1.3],
            ["terminalCursorBlink": true, "remote.enabled": true],
        ]
        for settings in cases {
            let result = await run(LumiSettingsTools.updateSettings, ["settings": settings])
            XCTAssertTrue(result.isError, "\(settings)")
            XCTAssertTrue(result.text.hasPrefix("Nothing was changed."), result.text)
        }
        XCTAssertEqual(shared.settings.current, before)
        XCTAssertEqual(shared.layout.uiScale, 1)
        let empty = await run(LumiSettingsTools.updateSettings, ["settings": [String: Any]()])
        XCTAssertTrue(empty.isError)
    }

    func testUsageReportsLimitsAndRefreshesOnDemand() async throws {
        let cold = try object(await run(LumiSettingsTools.getUsage))
        XCTAssertNotNil((cold["claude"] as? [String: Any])?["note"], "henüz yüklenmedi")

        let fresh = try object(await run(LumiSettingsTools.getUsage, ["refresh": true]))
        let limits = try XCTUnwrap((fresh["claude"] as? [String: Any])?["limits"] as? [[String: Any]])
        XCTAssertEqual(limits.first?["label"] as? String, "Current session")
        XCTAssertEqual(limits.first?["percentUsed"] as? Int, 42)
        XCTAssertEqual(limits.first?["resets"] as? String, "3pm")
        XCTAssertNil(fresh["deepseek"], "bakiye store'u verilmedi")
    }
}
