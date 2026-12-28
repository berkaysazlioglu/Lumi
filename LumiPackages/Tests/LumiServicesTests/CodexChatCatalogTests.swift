import Foundation
import LumiKit
import Testing
@testable import LumiServices

/// Karar 214: Codex'in model ve skill listeleri, dosyalarından.
@Suite struct CodexChatCatalogTests {
    private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-catalog-\(UUID().uuidString)")
        deinit { try? FileManager.default.removeItem(at: root) }

        var home: URL { root.appendingPathComponent("home") }
        var codex: URL { root.appendingPathComponent("codex") }
        var repo: URL { root.appendingPathComponent("repo") }

        func write(_ text: String, to file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }

        func skill(_ folder: URL, name: String?, description: String) throws {
            let nameLine = name.map { "name: \($0)\n" } ?? ""
            try write("---\n\(nameLine)description: \(description)\n---\n# Body\n", to: folder.appendingPathComponent("SKILL.md"))
        }
    }

    @Test func modelsFollowPriorityAndHideInternalOnes() async throws {
        let fixture = Fixture()
        try fixture.write("""
        {"models":[
          {"slug":"b","display_name":"B","visibility":"list","priority":2,"default_reasoning_level":"low","supported_reasoning_levels":[{"effort":"low"},{"effort":"ultra"}]},
          {"slug":"hidden","display_name":"H","visibility":"hide","priority":0,"supported_reasoning_levels":[]},
          {"slug":"a","visibility":"list","priority":1}
        ]}
        """, to: fixture.codex.appendingPathComponent("models_cache.json"))
        let catalog = CodexChatCatalog(home: fixture.home, environment: [:])
        #expect(await catalog.models(codexHome: fixture.codex.path) == [
            CodexModel(id: "a", displayName: "a", efforts: []),
            CodexModel(id: "b", displayName: "B", efforts: ["low", "ultra"], defaultEffort: "low"),
        ])
        #expect(await catalog.models(codexHome: nil).isEmpty)
    }

    @Test func skillsComeFromEveryRootWithTheirScope() async throws {
        let fixture = Fixture()
        try fixture.skill(fixture.repo.appendingPathComponent(".codex/skills/release"), name: "release", description: "Ship: it")
        try fixture.skill(fixture.codex.appendingPathComponent("skills/release"), name: "release", description: "Personal copy")
        try fixture.skill(fixture.codex.appendingPathComponent("skills/group/notes"), name: nil, description: "\"Quoted\"")
        try fixture.skill(fixture.codex.appendingPathComponent("skills/.system/imagegen"), name: "imagegen", description: "Draw")
        try fixture.skill(fixture.home.appendingPathComponent(".agents/skills/orca"), name: "orca", description: ">\n  folded\n  text")
        for version in ["1.9.0", "1.10.0"] {
            try fixture.skill(
                fixture.codex.appendingPathComponent("plugins/cache/market/pages/\(version)/skills/write"),
                name: "write-page", description: version
            )
        }
        let catalog = CodexChatCatalog(home: fixture.home, environment: ["CODEX_HOME": fixture.codex.path])
        #expect(await catalog.skills(codexHome: nil, repoPath: fixture.repo.path) == [
            TerminalChatSkill(name: "release", summary: "Ship: it", scope: .project),
            TerminalChatSkill(name: "notes", summary: "Quoted", scope: .personal),
            TerminalChatSkill(name: "orca", summary: "folded text", scope: .personal),
            TerminalChatSkill(name: "imagegen", summary: "Draw", scope: .builtIn),
            TerminalChatSkill(name: "pages:write-page", summary: "1.10.0", scope: .plugin),
        ])
    }
}
