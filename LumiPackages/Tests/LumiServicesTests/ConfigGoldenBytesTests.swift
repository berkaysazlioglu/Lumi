import Foundation
import XCTest
import LumiKit
@testable import LumiServices

/// **Byte-byte format kilidi** (karar 9). `ConfigCodec` bölündüğünde (refactor
/// 5.7) diske yazılan metnin TEK bir baytı bile değişmemeli: anahtar sırası
/// (`.sortedKeys`), girinti (`.prettyPrinted`), `/` kaçışsızlığı
/// (`.withoutEscapingSlashes`), tam sayı biçimi (580, 580.0 değil) ve bilinmeyen
/// anahtarların korunması dahil.
///
/// Diğer golden testler alan-alan bakar; bu test dosyanın TAMAMINA bakar.
final class ConfigGoldenBytesTests: XCTestCase {
    private var tempHome: URL!
    private var paths: LumiPaths!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempHome = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumi-golden-\(UUID().uuidString)")
        paths = LumiPaths(mode: .development, homeDirectory: tempHome)
        try paths.ensureDirectoriesExist()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempHome)
        try super.tearDownWithError()
    }

    /// Bilinmeyen/legacy anahtarlar (`maxTerminals`, `activeView`, `gridColumns`)
    /// dahil gerçek Electron çıktısı. Karar 198: kaldırılan Tasks'ın anahtarları
    /// (`taskSources`, `taskLinks`, `taskCollapsedColumns`) artık okunmaz ama
    /// eski dosyada durur — yazımdan sonra AYNEN korunmalıdır. Karar 205'te
    /// kalkan oturum sunucusunun `sessionServer` anahtarı da aynı kuralla.
    private let configFixture = """
    {
      "projectsRoot": "/Users/dev/wkspaces/Unity",
      "aiProvider": "claude",
      "maxTerminals": 12,
      "theme": "dark",
      "terminalFontSize": 13,
      "taskSources": [
        { "id": "ts-1", "name": "Team", "kind": "custom", "baseURL": "https://tasks.example.com" }
      ],
      "sessionServer": { "id": "ss-1", "name": "Team sessions", "baseURL": "https://sessions.example.com" }
    }
    """

    private let uiStateFixture = """
    {
      "openTabs": [],
      "activeTab": null,
      "leftSidebarOpen": true,
      "rightSidebarOpen": false,
      "gridColumns": "auto",
      "activeView": "terminals",
      "windowMaximized": false,
      "taskLinks": [ { "source": "s", "taskID": "1" } ],
      "taskCollapsedColumns": { "*/done": true }
    }
    """

    func testConfigFileBytesAreStable() async throws {
        try configFixture.write(to: paths.configFile, atomically: true, encoding: .utf8)
        let service = ConfigService(paths: paths, writeDebounce: .zero)
        try await service.updateConfig { config in
            config.projectsRoot = "/Users/dev/wkspaces/Unity"
            config.additionalPaths = [
                AdditionalPath(id: "id-1", path: "/Users/dev/extra", type: .root, label: "Extra"),
                AdditionalPath(id: "id-2", path: "/Users/dev/solo", type: .repo),
            ]
            config.sidebarProjectPaths = ["/Users/dev/selected", "/Users/dev/another"]
            config.aiProvider = .codex
            config.theme = "light"
            config.terminalFontSize = 17
            config.terminalFontFamily = "Menlo"
            config.terminalCursorStyle = "bar"
            config.terminalCursorBlink = false
            // Karar 197 additive anahtar.
            config.terminalScrollSpeed = 0.5
            // Karar 206 additive anahtar.
            config.terminalFontLigatures = true
            // `agentFinished`/`needsInput`/`sound` additive anahtarlar (karar 145).
            config.notifications = NotificationSettings(
                agentFinished: false, needsInput: true, sound: false,
                unseenEnabled: false, unseenIntervalMinutes: 7,
                seenEnabled: false, seenIntervalMinutes: 11
            )
            config.autoMinimizeOnSend = true
            config.sessionTrigger = SessionTrigger(enabled: true, hour: 22, minute: 45, prompt: "go")
            config.usageAutoRefresh = UsageAutoRefresh(enabled: true, intervalMinutes: 5)
            // `deepseek` additive anahtar (karar 75) — yazılan biçim kilitlenir.
            config.usageIndicators = UsageIndicators(claude: false, codex: true, deepseek: true)
            config.computerAwakeMode = .auto
            config.agentHooksEnabled = false
            config.terminalLinkActionsEnabled = false
            // Karar 121 additive anahtar.
            config.claudeModelShortcutsEnabled = false
            // Karar 208 additive anahtarlar (seçilmemiş değer `null` yazılır).
            config.claudeDefaultModel = .opus
            config.claudeDefaultEffort = .high
            // Karar 160 additive anahtar.
            config.sidebarAgentsSortedByStatus = true
            // Karar 195 additive anahtar.
            config.claudeChatViewByDefault = true
            // Karar 214 additive bölüm.
            config.chat.opensCodexByDefault = true
            config.chat.lineHeight = 1.6
            config.chat.width = .wide
            config.chat.sendShortcut = .commandEnter
            // Karar 142 additive anahtar: mod klasörü adı → açık mı.
            config.claudeMods = ["image-preview": false]
            // Karar 143 additive anahtar: hub paylaşılırken askıya alınan modların önceki değeri.
            config.hubSuspendedClaudeMods = ["image-preview": true]
            // Karar 120 additive anahtar: proje yolu → görünüm (boş alan yazılmaz).
            config.projectAppearance = [
                "/Users/dev/selected": ProjectAppearance(color: .teal, icon: .symbol("star"), rootTitle: "dev"),
                "/Users/dev/another": ProjectAppearance(color: .pink),
            ]
        }

        let text = try String(contentsOf: paths.configFile, encoding: .utf8)
        XCTAssertEqual(text, Self.expectedConfigJSON)
    }

    func testUIStateFileBytesAreStable() async throws {
        try uiStateFixture.write(to: paths.uiStateFile, atomically: true, encoding: .utf8)
        let service = ConfigService(paths: paths, writeDebounce: .zero)
        await service.updateUIState { state in
            state.openTabs = ["/r/alpha", "/r/beta"]
            state.activeTab = "/r/beta"
            state.leftSidebarOpen = false
            state.rightSidebarOpen = true
            state.projectGridLayouts = [
                "/r/alpha": GridLayout(mode: .columns, count: 3, heightMode: .fit, heightRatio: .third),
            ]
            state.windowBounds = WindowBounds(x: 580, y: 214.5, width: 1400, height: 900)
            state.windowMaximized = true
            state.resumeSessions = [ResumeSession(repoPath: "/r/alpha", sessionID: "s-1")]
            state.activeRoute = "remote"
            // K34 (additive): iki yeni anahtar — `panelLayout` + `visibleSlots`.
            // Eski `leftSidebarOpen`/`rightSidebarOpen` PROJEKSİYON olarak
            // yazılmaya devam eder (yukarıda set edildi).
            state.panelLayout = PanelLayout.defaults
                .moving(.projectTools, to: .right, index: 0)
                .settingVisible(.left, false)
                .settingVisible(.right, true)
                .settingWidth(320, for: .right)
                .settingAutoReveal(.left, true)
        }
        await service.flushPendingWrites()

        let text = try String(contentsOf: paths.uiStateFile, encoding: .utf8)
        XCTAssertEqual(text, Self.expectedUIStateJSON)
    }

    private static let expectedConfigJSON = """
    {
      "activeClaudeAccountId" : null,
      "activeCodexAccountId" : null,
      "additionalPaths" : [
        {
          "id" : "id-1",
          "label" : "Extra",
          "path" : "/Users/dev/extra",
          "type" : "root"
        },
        {
          "id" : "id-2",
          "path" : "/Users/dev/solo",
          "type" : "repo"
        }
      ],
      "agentHooksEnabled" : false,
      "aiProvider" : "codex",
      "autoMinimizeOnSend" : true,
      "chat" : {
        "codeSize" : 12,
        "lineHeight" : 1.6,
        "marksNewMessages" : true,
        "opensCodexByDefault" : true,
        "queuesFollowUps" : true,
        "scrollsToLatestOnSend" : true,
        "sendShortcut" : "commandEnter",
        "showsTurnFileChanges" : true,
        "textSize" : 13,
        "width" : "wide"
      },
      "claudeAccounts" : [

      ],
      "claudeChatViewByDefault" : true,
      "claudeDefaultEffort" : "high",
      "claudeDefaultModel" : "opus",
      "claudeModelShortcutsEnabled" : false,
      "claudeMods" : {
        "image-preview" : false
      },
      "codexAccounts" : [

      ],
      "computerAwakeMode" : "auto",
      "hubSuspendedClaudeMods" : {
        "image-preview" : true
      },
      "indexShortcutStyle" : "repoOnControl",
      "lidSleepDisabledByLumi" : false,
      "maxTerminals" : 12,
      "notifications" : {
        "agentFinished" : false,
        "needsInput" : true,
        "seenEnabled" : false,
        "seenIntervalMinutes" : 11,
        "sound" : false,
        "unseenEnabled" : false,
        "unseenIntervalMinutes" : 7
      },
      "onboardingCompleted" : true,
      "projectAppearance" : {
        "/Users/dev/another" : {
          "color" : "pink"
        },
        "/Users/dev/selected" : {
          "color" : "teal",
          "icon" : "sf:star",
          "title" : "dev"
        }
      },
      "projectFavoriteFiles" : [

      ],
      "projectQuickCommands" : [

      ],
      "projectsRoot" : "/Users/dev/wkspaces/Unity",
      "sessionServer" : {
        "baseURL" : "https://sessions.example.com",
        "id" : "ss-1",
        "name" : "Team sessions"
      },
      "sessionTrigger" : {
        "enabled" : true,
        "hour" : 22,
        "minute" : 45,
        "prompt" : "go"
      },
      "sidebarAgentsSortedByStatus" : true,
      "sidebarProjectPaths" : [
        "/Users/dev/selected",
        "/Users/dev/another"
      ],
      "taskSources" : [
        {
          "baseURL" : "https://tasks.example.com",
          "id" : "ts-1",
          "kind" : "custom",
          "name" : "Team"
        }
      ],
      "terminalCursorBlink" : false,
      "terminalCursorStyle" : "bar",
      "terminalFontFamily" : "Menlo",
      "terminalFontLigatures" : true,
      "terminalFontSize" : 17,
      "terminalLinkActionsEnabled" : false,
      "terminalScrollSpeed" : 0.5,
      "theme" : "light",
      "usageAutoRefresh" : {
        "enabled" : true,
        "intervalMinutes" : 5
      },
      "usageIndicators" : {
        "claude" : false,
        "codex" : true,
        "deepseek" : true
      },
      "workspaces" : [

      ]
    }
    """
    private static let expectedUIStateJSON = """
    {
      "activeRoute" : "remote",
      "activeTab" : "/r/beta",
      "activeView" : "terminals",
      "gridColumns" : "auto",
      "leftSidebarOpen" : false,
      "openTabs" : [
        "/r/alpha",
        "/r/beta"
      ],
      "panelLayout" : {
        "autoReveal" : [
          "left"
        ],
        "slots" : {
          "bottom" : [

          ],
          "left" : [
            "tasks",
            "projects"
          ],
          "right" : [
            "projectTools"
          ]
        },
        "widths" : {
          "bottom" : 280,
          "left" : 280,
          "right" : 320
        }
      },
      "projectGridLayouts" : {
        "/r/alpha" : {
          "count" : 3,
          "heightMode" : "fit",
          "heightRatio" : "third",
          "mode" : "columns"
        }
      },
      "resumeSessions" : [
        {
          "provider" : "claude",
          "repoPath" : "/r/alpha",
          "sessionID" : "s-1"
        }
      ],
      "rightSidebarOpen" : true,
      "taskCollapsedColumns" : {
        "*/done" : true
      },
      "taskLinks" : [
        {
          "source" : "s",
          "taskID" : "1"
        }
      ],
      "visibleSlots" : [
        "right"
      ],
      "windowBounds" : {
        "height" : 900,
        "width" : 1400,
        "x" : 580,
        "y" : 214.5
      },
      "windowMaximized" : true
    }
    """
}
