import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 190 — profil home'unun kurulumu: paylaşılan/paylaşılmayan girdiler,
/// symlink/kopya ayrımı, kullanıcı verisinin korunması, yarım kurulum, yol güvenliği.
final class ClaudeProfileSetupTests: XCTestCase {
    private var sandbox: ClaudeProfileSandbox!
    private let id = "11111111-2222-3333-4444-555555555555"

    override func setUpWithError() throws {
        sandbox = try ClaudeProfileSandbox()
    }

    override func tearDown() {
        sandbox.cleanUp()
    }

    private var setup: ClaudeProfileSetup { ClaudeProfileSetup(locations: sandbox.locations) }
    private var home: URL { sandbox.locations.home(id)! }

    // MARK: - Paylaşım

    func testDirectoriesAreLinkedAndFilesAreCopied() throws {
        try sandbox.write("skill", to: "skills/a/SKILL.md")
        try sandbox.write("{}", to: "keybindings.json")
        _ = try setup.run(accountID: id)

        XCTAssertTrue(sandbox.isSymlink(home.appendingPathComponent("skills")))
        XCTAssertEqual(sandbox.read(home.appendingPathComponent("skills/a/SKILL.md")), "skill")
        XCTAssertFalse(sandbox.isSymlink(home.appendingPathComponent("keybindings.json")), "dosya kopyadır")
        XCTAssertEqual(sandbox.read(home.appendingPathComponent("keybindings.json")), "{}")
    }

    func testRuntimeStateCredentialsAndSecretsAreNeverShared() throws {
        try sandbox.write("secret", to: ".credentials.json")
        try sandbox.write("DEEPSEEK_API_KEY=x", to: "deepseek.env")
        try sandbox.write("log", to: "cost-tracker.log")
        try sandbox.write("{}", to: "settings.json.bak")
        try sandbox.write("{}", to: "policy-limits.json")
        try sandbox.write("x", to: "sessions/1.json")
        try sandbox.write("x", to: "daemon/state")
        try sandbox.write("{}", to: "remote-settings.json.signature.json")
        _ = try setup.run(accountID: id)

        for name in [".credentials.json", "deepseek.env", "cost-tracker.log", "settings.json.bak",
                     "policy-limits.json", "daemon", "remote-settings.json.signature.json"] {
            XCTAssertFalse(ClaudeProfileFiles.exists(home.appendingPathComponent(name)), "\(name) paylaşılmamalı")
        }
        XCTAssertFalse(sandbox.isSymlink(home.appendingPathComponent("sessions")), "sessions home'a özeldir")
    }

    func testHistoryDirectoriesAndPromptHistoryAreLinkedToTheDefaultHome() throws {
        try sandbox.write("{}\n", to: "projects/-p/s.jsonl")
        _ = try setup.run(accountID: id)

        for name in ClaudeProfileHistory.directories {
            XCTAssertTrue(sandbox.isSymlink(home.appendingPathComponent(name)), "\(name) linklenmeli")
        }
        XCTAssertTrue(sandbox.isSymlink(home.appendingPathComponent("history.jsonl")))
        XCTAssertEqual(sandbox.read(home.appendingPathComponent("projects/-p/s.jsonl")), "{}\n")
    }

    func testProfileHistoryEntriesMoveIntoTheDefaultHomeWithoutOverwriting() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try sandbox.write("mine", to: "projects/-p/shared.jsonl")
        try sandbox.write("theirs", to: "projects/-p/shared.jsonl", in: home)
        try sandbox.write("new", to: "projects/-p/only-profile.jsonl", in: home)

        var report = ClaudeProfileReport()
        ClaudeProfileHistory.share(profileHome: home, defaultHome: sandbox.defaultHome, report: &report)

        XCTAssertEqual(sandbox.read(sandbox.defaultHome.appendingPathComponent("projects/-p/shared.jsonl")), "mine",
                       "kullanıcının dosyası ezilmez")
        XCTAssertEqual(sandbox.read(sandbox.defaultHome.appendingPathComponent("projects/-p/only-profile.jsonl")), "new")
        XCTAssertFalse(sandbox.isSymlink(home.appendingPathComponent("projects")), "çakışma varken link olmaz")
        XCTAssertEqual(sandbox.read(home.appendingPathComponent("projects/-p/shared.jsonl")), "theirs",
                       "çakışan girdi profilde kalır")
        XCTAssertTrue(report.warnings.contains { $0.hasPrefix("projects") })
    }

    func testExistingPromptHistoryIsMergedWithoutDuplicates() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try sandbox.write("{\"a\":1}\n{\"b\":2}\n", to: "history.jsonl")
        try sandbox.write("{\"b\":2}\n{\"c\":3}\n", to: "history.jsonl", in: home)
        _ = try ClaudeProfileHistory.shareHistoryFile(profileHome: home, defaultHome: sandbox.defaultHome)

        XCTAssertEqual(sandbox.read(sandbox.defaultHome.appendingPathComponent("history.jsonl")),
                       "{\"a\":1}\n{\"b\":2}\n{\"c\":3}\n")
        XCTAssertTrue(sandbox.isSymlink(home.appendingPathComponent("history.jsonl")))
    }

    func testUserOwnedEntriesInTheProfileAreLeftAlone() throws {
        try sandbox.write("skill", to: "skills/a/SKILL.md")
        try sandbox.write("{\"x\":1}", to: "keybindings.json")
        try sandbox.write("own", to: "skills/mine.md", in: home)
        let elsewhere = sandbox.root.appendingPathComponent("elsewhere.json")
        try Data("other".utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent("keybindings.json"), withDestinationURL: elsewhere
        )
        let report = try setup.run(accountID: id)

        XCTAssertEqual(report.outcomes["skills"], .userOwned)
        XCTAssertEqual(report.outcomes["keybindings.json"], .userOwned)
        XCTAssertEqual(sandbox.read(elsewhere), "other", "symlink hedefi ezilmez")
    }

    func testClaudeMdImportsTheDefaultMemoryInsteadOfCopying() throws {
        try sandbox.write("# my rules", to: "CLAUDE.md")
        _ = try setup.run(accountID: id)
        XCTAssertEqual(sandbox.read(home.appendingPathComponent("CLAUDE.md")), "@~/.claude/CLAUDE.md\n")
    }

    // MARK: - İşaret ve yeniden deneme

    func testMarkerIsWrittenOnlyAfterSetupAndRunsAreIdempotent() throws {
        XCTAssertFalse(sandbox.locations.isPrepared(id))
        _ = try setup.prepareDirectory(accountID: id)
        XCTAssertFalse(sandbox.locations.isPrepared(id), "yarım kurulum hazır sayılmaz")

        _ = try setup.run(accountID: id)
        XCTAssertTrue(sandbox.locations.isPrepared(id))
        let second = try setup.run(accountID: id)
        XCTAssertTrue(second.warnings.isEmpty, "\(second.warnings)")
        XCTAssertTrue(second.outcomes.values.allSatisfy { $0 != .linked }, "ikinci tur yeniden linklemez")
    }

    func testAMarkerOfAnotherAccountRefusesSetup() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data(#"{"version":1,"accountId":"99999999-2222-3333-4444-555555555555"}"#.utf8)
            .write(to: sandbox.locations.marker(id)!)
        XCTAssertThrowsError(try setup.run(accountID: id))
    }

    // MARK: - Yol güvenliği

    func testNonUUIDIdentifiersHaveNoPath() {
        XCTAssertNil(sandbox.locations.home("../../etc"))
        XCTAssertNil(sandbox.locations.configDirectory("not-a-uuid"))
        XCTAssertThrowsError(try setup.run(accountID: "../escape"))
    }

    func testSymlinkedAccountFolderIsRefusedBeforeAnyWrite() throws {
        let target = sandbox.root.appendingPathComponent("redirect")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sandbox.accountsRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: sandbox.accountsRoot.appendingPathComponent(id), withDestinationURL: target
        )
        XCTAssertThrowsError(try setup.run(accountID: id))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [], "hiçbir şey yazılmamalı")
    }

    func testProfileOverlappingTheDefaultHomeIsRefused() throws {
        let locations = ClaudeProfileLocations(
            root: sandbox.defaultHome.appendingPathComponent("accounts"),
            userHome: sandbox.userHome, userConfigDirectory: nil
        )
        XCTAssertFalse(locations.isTrusted(id))
        XCTAssertThrowsError(try ClaudeProfileSetup(locations: locations).run(accountID: id))
    }

    // MARK: - Silme

    func testRemovalDeletesOnlyTheAccountFolderAndNeverFollowsLinks() throws {
        try sandbox.write("keep", to: "projects/-p/s.jsonl")
        try sandbox.write("keep", to: "skills/a/SKILL.md")
        try sandbox.write("keep\n", to: "history.jsonl")
        _ = try setup.run(accountID: id)

        try ClaudeProfileRemoval.remove(accountID: id, locations: sandbox.locations)

        XCTAssertFalse(ClaudeProfileFiles.exists(sandbox.locations.accountDirectory(id)!))
        XCTAssertEqual(sandbox.read(sandbox.defaultHome.appendingPathComponent("projects/-p/s.jsonl")), "keep")
        XCTAssertEqual(sandbox.read(sandbox.defaultHome.appendingPathComponent("skills/a/SKILL.md")), "keep")
        XCTAssertEqual(sandbox.read(sandbox.defaultHome.appendingPathComponent("history.jsonl")), "keep\n")
    }
}
