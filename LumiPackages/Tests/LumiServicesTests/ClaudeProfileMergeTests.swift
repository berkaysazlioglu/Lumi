import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 190 — `settings.json` üç yönlü senkronu ve `.claude.json` paylaşımı:
/// kullanıcı yapılandırması paylaşılır, kimlik/auth hiçbir yönde sızmaz.
final class ClaudeProfileMergeTests: XCTestCase {
    // MARK: - settings.json (saf)

    func testWithoutARecordTheDefaultWinsButTheAccountKeepsItsOwnSignInKeys() {
        let defaults = ClaudeProfileSettings.shared([
            "model": "opus", "forceLoginOrgUUID": "personal-org", "env": ["ANTHROPIC_API_KEY": "k", "FOO": "1"],
        ])
        let merged = ClaudeProfileSettings.merge(
            defaults: defaults,
            current: ["model": "sonnet", "forceLoginOrgUUID": "work-org", "env": ["ANTHROPIC_AUTH_TOKEN": "t"]],
            lastSync: nil
        )
        XCTAssertEqual(merged["model"] as? String, "opus")
        XCTAssertEqual(merged["forceLoginOrgUUID"] as? String, "work-org", "hesabın giriş anahtarı korunur")
        let env = merged["env"] as? [String: String]
        XCTAssertEqual(env?["FOO"], "1")
        XCTAssertEqual(env?["ANTHROPIC_AUTH_TOKEN"], "t")
        XCTAssertNil(env?["ANTHROPIC_API_KEY"], "varsayılanın auth env'i profile sızmaz")
    }

    func testSharedSettingsNeverCarryAuthKeysOrAuthHeaders() {
        let shared = ClaudeProfileSettings.shared([
            "apiKeyHelper": "/bin/key", "forceLoginMethod": "claudeai", "hooks": ["Stop": []],
            "env": ["CLAUDE_CODE_OAUTH_TOKEN": "x", "ANTHROPIC_CUSTOM_HEADERS": "Authorization: Bearer y", "X": "1"],
        ])
        XCTAssertNil(shared["apiKeyHelper"])
        XCTAssertNil(shared["forceLoginMethod"])
        XCTAssertNotNil(shared["hooks"], "Lumi hook'ları settings senkronuyla iner")
        XCTAssertEqual(shared["env"] as? [String: String], ["X": "1"])
    }

    func testOnlyKeysTheDefaultChangedSinceTheLastSyncAreApplied() {
        let old = ClaudeProfileSettings.shared(["model": "opus", "theme": "dark"])
        let record = old.mapValues(ClaudeProfileSettings.digest)
        let newDefaults = ClaudeProfileSettings.shared(["model": "opus", "theme": "light"])
        let merged = ClaudeProfileSettings.merge(
            defaults: newDefaults, current: ["model": "haiku", "theme": "dark"], lastSync: record
        )
        XCTAssertEqual(merged["model"] as? String, "haiku", "hesabın kendi /model'i korunur")
        XCTAssertEqual(merged["theme"] as? String, "light", "değişen varsayılan uygulanır")
    }

    func testKeysRemovedFromTheDefaultAreRemovedFromTheProfile() {
        let record = ClaudeProfileSettings.shared(["hooks": ["Stop": []]]).mapValues(ClaudeProfileSettings.digest)
        let merged = ClaudeProfileSettings.merge(defaults: [:], current: ["hooks": ["Stop": []]], lastSync: record)
        XCTAssertNil(merged["hooks"], "hook'lar kapatılınca profillerden de kalkar")
    }

    func testSettingsSyncWritesTheRecordOutsideTheProfileAndIsStable() throws {
        let sandbox = try ClaudeProfileSandbox()
        defer { sandbox.cleanUp() }
        try sandbox.write(#"{"model":"opus"}"#, to: "settings.json")
        let target = sandbox.root.appendingPathComponent("p/home/settings.json")
        let record = sandbox.root.appendingPathComponent("p/settings-sync.json")
        let source = sandbox.defaultHome.appendingPathComponent("settings.json")

        XCTAssertEqual(try ClaudeProfileSettings.sync(source: source, target: target, record: record), .synced)
        XCTAssertEqual(try ClaudeProfileSettings.sync(source: source, target: target, record: record), .unchanged)
        XCTAssertNotNil(sandbox.json(record))
        XCTAssertEqual(sandbox.json(target)?["model"] as? String, "opus")
    }

    func testUnreadableDefaultSettingsAreNeverPropagated() throws {
        let sandbox = try ClaudeProfileSandbox()
        defer { sandbox.cleanUp() }
        try sandbox.write("{ broken", to: "settings.json")
        let target = sandbox.root.appendingPathComponent("p/home/settings.json")
        try sandbox.write(#"{"model":"haiku"}"#, to: "settings.json", in: target.deletingLastPathComponent())
        XCTAssertThrowsError(try ClaudeProfileSettings.sync(
            source: sandbox.defaultHome.appendingPathComponent("settings.json"),
            target: target, record: sandbox.root.appendingPathComponent("p/settings-sync.json")
        ))
        XCTAssertEqual(sandbox.json(target)?["model"] as? String, "haiku")
    }

    // MARK: - .claude.json

    func testIdentityAndUnknownStateAreNeverShared() {
        let shared = ClaudeProfileState.shared([
            "oauthAccount": ["emailAddress": "me@personal.dev"], "userID": "u", "apiKeyHelper": "/bin/key",
            "customApiKeyResponses": ["approved": ["a"], "rejected": ["r"]],
            "theme": "dark", "mcpServers": ["x": ["command": "x"]], "somethingNew": true,
            "env": ["ANTHROPIC_API_KEY": "k", "Y": "2"],
            "projects": ["/repo": ["hasTrustDialogAccepted": true, "history": ["secret prompt"], "lastCost": 3]],
        ])
        XCTAssertNil(shared["oauthAccount"])
        XCTAssertNil(shared["userID"])
        XCTAssertNil(shared["apiKeyHelper"])
        XCTAssertNil(shared["somethingNew"])
        XCTAssertEqual((shared["customApiKeyResponses"] as? [String: Any])?.keys.sorted(), ["rejected"])
        XCTAssertEqual(shared["env"] as? [String: String], ["Y": "2"])
        let project = (shared["projects"] as? [String: Any])?["/repo"] as? [String: Any]
        XCTAssertEqual(project?.keys.sorted(), ["hasTrustDialogAccepted"])
    }

    func testMergeKeepsTheAccountsOwnIdentityAndTrust() {
        let merged = ClaudeProfileState.merge(
            current: [
                "oauthAccount": ["emailAddress": "me@company.dev"],
                "projects": ["/repo": ["hasTrustDialogAccepted": true, "lastCost": 1]],
                "hasCompletedOnboarding": false,
            ],
            shared: [
                "theme": "dark", "hasCompletedOnboarding": true,
                "projects": ["/repo": ["hasTrustDialogAccepted": false], "/other": ["hasTrustDialogAccepted": true]],
            ]
        )
        XCTAssertEqual((merged["oauthAccount"] as? [String: String])?["emailAddress"], "me@company.dev")
        let projects = merged["projects"] as? [String: [String: Any]]
        XCTAssertEqual(projects?["/repo"]?["hasTrustDialogAccepted"] as? Bool, true, "verilmiş güven geri alınmaz")
        XCTAssertEqual(projects?["/repo"]?["lastCost"] as? Int, 1)
        XCTAssertEqual(projects?["/other"]?["hasTrustDialogAccepted"] as? Bool, true)
        XCTAssertEqual(merged["hasCompletedOnboarding"] as? Bool, false, "hesabın kendi değeri korunur")
    }

    func testStateSyncCreatesTheProfileFileWithoutTheUsersIdentity() throws {
        let sandbox = try ClaudeProfileSandbox()
        defer { sandbox.cleanUp() }
        let target = sandbox.root.appendingPathComponent("p/home/.claude.json")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        XCTAssertEqual(try ClaudeProfileState.sync(source: sandbox.locations.defaultStateFile, target: target), .synced)
        XCTAssertNil(sandbox.json(target)?["oauthAccount"], "kullanıcının kimliği profile inmez")
        let mode = ClaudeProfileFiles.posixMode(target).map { $0 & 0o777 }
        XCTAssertEqual(mode, 0o600)
    }
}
