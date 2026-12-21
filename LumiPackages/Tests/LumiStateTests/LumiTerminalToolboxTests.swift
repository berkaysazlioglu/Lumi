import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 155: bu Mac'in terminal araçları — her sağlayıcıyla çalışır; açma,
/// gönderme, kesme ve kapatma çağrıldığı an uygulanır.
@MainActor
final class LumiTerminalToolboxTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var trust: FakeClaudeWorkspaceTrust!
    private var transcripts: FakeTerminalTranscripts!
    private var screens: [TerminalID: String] = [:]
    private var models: [CustomModel] = []
    private var toolbox: LumiTerminalToolbox!

    private let api = Repo(name: "api", path: "/p/api", isGitRepo: true, source: .standalone)

    override func setUp() async throws {
        let toasts = ToastStore(autoDismissAfter: 60)
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: toasts)
        let repos = RepoStore(service: FakeRepoService(repos: [api]))
        await repos.reload()
        let workspaces = ProjectWorkspaceStore(
            service: FakeWorkspaceService(), config: FakeConfigService(), repos: repos, toasts: toasts
        )
        workspaces.updateSidebarProjects([api.path])
        trust = FakeClaudeWorkspaceTrust()
        transcripts = FakeTerminalTranscripts()
        screens = [:]
        models = []
        toolbox = LumiTerminalToolbox(
            terminals: terminals, workspaces: workspaces, repos: repos, transcripts: transcripts,
            screenText: { [unowned self] id in self.screens[id] ?? "" },
            trust: trust,
            customModels: { [unowned self] in self.models },
            directoryExists: { $0 != "/nope" }
        )
    }

    @discardableResult
    private func terminal(
        _ name: String, path: String = "/p/api", provider: AgentProvider? = .claude,
        status: TerminalStatus = .idle, sessionID: String? = nil
    ) -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: name, repoPath: path, createdAt: Date(),
                                status: status, claudeSessionID: sessionID, provider: provider)
        terminals.apply(.spawned(meta))
        return meta
    }

    private func run(_ tool: String, _ args: [String: Any] = [:]) async -> MCPToolResult {
        await toolbox.call(name: tool, arguments: try! JSONSerialization.data(withJSONObject: args))
    }

    private func rows(_ result: MCPToolResult) throws -> [[String: Any]] {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
        return try XCTUnwrap(object["terminals"] as? [[String: Any]])
    }

    // MARK: - list / read

    func testListCoversEveryAgentKindAndFilters() async throws {
        terminal("login", provider: .claude, status: .working)
        terminal("build", provider: .codex)
        terminal("zsh", path: "/tmp/scratch", provider: nil)

        let all = try rows(await run(LumiTerminalTools.listTerminals))
        XCTAssertEqual(Set(all.compactMap { $0["agent"] as? String }), ["claude", "codex", "shell"])
        XCTAssertEqual(all.first { $0["title"] as? String == "login" }?["status"] as? String, "working")
        XCTAssertEqual(all.first { $0["title"] as? String == "zsh" }?["loose"] as? Bool, true)
        XCTAssertEqual(all.first { $0["title"] as? String == "build" }?["project"] as? String, "api")

        let filtered = try rows(await run(LumiTerminalTools.listTerminals, ["query": "SCRATCH"]))
        XCTAssertEqual(filtered.map { $0["title"] as? String }, ["zsh"])
        let none = await run(LumiTerminalTools.listTerminals, ["query": "nothing-like-this"])
        XCTAssertTrue(none.text.contains("No terminal matches"))
    }

    /// Karar 179: `view` yalnız o Custom View'ın üyelerini view sırasıyla döner;
    /// Claude satırları oturum kimliğini ve konuşmanın boş/başlamış olduğunu taşır.
    func testListFiltersByCustomViewInViewOrderWithConversationState() async throws {
        let fresh = terminal("fresh", sessionID: "s-fresh")
        let busy = terminal("busy", sessionID: "s-busy")
        terminal("outside", sessionID: "s-out")
        let shell = terminal("zsh", provider: nil)
        transcripts.stub(sessionID: "s-busy", cwd: "/p/api", messages: [
            ChatMessage(id: "1", role: .user, blocks: [.text("go", presentation: nil)], timestampMs: nil, turnId: "1"),
        ])
        let view = try XCTUnwrap(terminals.createCustomView(with: busy.id))
        terminals.addToCustomView(fresh.id, view)
        terminals.addToCustomView(shell.id, view)
        let name = try XCTUnwrap(terminals.customViews.view(view)?.name)

        let listed = try rows(await run(LumiTerminalTools.listTerminals, ["view": name.uppercased()]))
        XCTAssertEqual(listed.map { $0["title"] as? String }, ["busy", "fresh", "zsh"])
        XCTAssertEqual(listed[0]["session_id"] as? String, "s-busy")
        XCTAssertEqual(listed[0]["conversation"] as? String, "started")
        XCTAssertEqual(listed[1]["conversation"] as? String, "empty")
        XCTAssertNil(listed[2]["conversation"], "shell has no conversation")

        let all = try rows(await run(LumiTerminalTools.listTerminals))
        XCTAssertNil(all.first { $0["title"] as? String == "busy" }?["conversation"], "only with view")
        XCTAssertEqual(all.first { $0["title"] as? String == "outside" }?["session_id"] as? String, "s-out")

        let missing = await run(LumiTerminalTools.listTerminals, ["view": "No Such View"])
        XCTAssertTrue(missing.isError)
        XCTAssertTrue(missing.text.contains(name), missing.text)
    }

    func testReadReturnsTranscriptForClaudeAndScreenOtherwise() async {
        let claude = terminal("login", sessionID: "s1")
        transcripts.stub(sessionID: "s1", cwd: "/p/api", messages: [
            ChatMessage(id: "1", role: .user, blocks: [.text("selam", presentation: nil)], timestampMs: nil, turnId: "1"),
            ChatMessage(id: "2", role: .assistant, blocks: [.text("merhaba", presentation: nil)], timestampMs: nil, turnId: "2"),
        ])
        let shell = terminal("zsh", provider: nil)
        screens[shell.id] = "one\ntwo\nthree\n\n"

        let conversation = await run(LumiTerminalTools.readTerminal, ["terminal_id": String(claude.id.description.prefix(8))])
        XCTAssertTrue(conversation.text.contains("[assistant] merhaba"), conversation.text)
        let screen = await run(LumiTerminalTools.readTerminal, ["terminal_id": shell.id.description, "limit": 2])
        XCTAssertTrue(screen.text.hasSuffix("Last screen lines:\ntwo\nthree"), screen.text)
        let unknown = await run(LumiTerminalTools.readTerminal, ["terminal_id": "abcdef12"])
        XCTAssertTrue(unknown.isError)
    }

    // MARK: - start

    func testStartOpensEachKindWithItsCommand() async {
        models = [
            CustomModel(envFilePath: "/h/deepseek.env", definition: CustomModelDefinition(
                name: "DeepSeek", baseURL: "https://api.deepseek.com/anthropic", apiKey: "sk-1", model: "deepseek-flash"
            )),
            CustomModel(envFilePath: "/h/lumi-models/qwen.env", definition: CustomModelDefinition(
                name: "Qwen (local)", baseURL: "http://localhost:11434", model: "qwen3.6:35b"
            )),
        ]
        let claude = await run(LumiTerminalTools.startTerminal, ["path": "/p/api/", "model": "opus", "prompt": "it's time"])
        let codex = await run(LumiTerminalTools.startTerminal, ["path": "/p/api", "kind": "codex"])
        let seek = await run(LumiTerminalTools.startTerminal, ["path": "/p/api", "kind": "deepseek"])
        let qwen = await run(LumiTerminalTools.startTerminal, ["path": "/p/api", "kind": "custom", "custom_model": "qwen (LOCAL)"])
        let shell = await run(LumiTerminalTools.startTerminal, ["path": "~", "kind": "shell"])

        for result in [claude, codex, seek, qwen, shell] { XCTAssertFalse(result.isError, result.text) }
        XCTAssertEqual(service.spawnCalls.map(\.2), [
            "claude --model opus " + shellQuoted("it's time"), "codex", "source \"/h/deepseek.env\" && claude",
            "source \"/h/lumi-models/qwen.env\" && claude", nil,
        ])
        XCTAssertEqual(service.spawnCalls.map(\.1), [nil, nil, "DeepSeek", "Qwen (local)", "Bash"])
        XCTAssertEqual(service.spawnCalls.map(\.0), ["/p/api", "/p/api", "/p/api", "/p/api", NSHomeDirectory()])
        XCTAssertEqual(trust.trusted, ["/p/api", "/p/api", "/p/api"], "güven yalnız claude tabanlı terminalde işaretlenir")
        XCTAssertTrue(claude.text.contains(service.spawnedMetas[0].id.description))
    }

    /// Karar 180: `view` verilen terminal o Custom View'ın sonuna eklenir;
    /// bilinmeyen view terminal açmadan reddedilir.
    func testStartJoinsTheNamedCustomView() async throws {
        let first = terminal("first")
        let view = try XCTUnwrap(terminals.createCustomView(with: first.id))
        let name = try XCTUnwrap(terminals.customViews.view(view)?.name)

        let result = await run(LumiTerminalTools.startTerminal, ["path": "/p/api", "view": name.lowercased()])
        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("in view \"\(name)\""), result.text)
        let spawned = try XCTUnwrap(service.spawnedMetas.first)
        terminals.apply(.spawned(spawned))
        XCTAssertEqual(terminals.terminals(in: .custom(view)).map(\.id), [first.id, spawned.id])

        let missing = await run(LumiTerminalTools.startTerminal, ["path": "/p/api", "view": "No Such View"])
        XCTAssertTrue(missing.isError)
        XCTAssertTrue(missing.text.contains(name), missing.text)
        XCTAssertEqual(service.spawnCalls.count, 1, "bilinmeyen view terminal açmaz")
    }

    func testStartRefusesBadArgumentsWithoutSpawning() async {
        let cases: [[String: Any]] = [
            ["path": "/nope"],
            ["path": "/p/api", "kind": "fish"],
            ["path": "/p/api", "kind": "codex", "model": "opus"],
            ["path": "/p/api", "model": "gpt"],
            ["path": "/p/api", "kind": "shell", "prompt": "ls"],
            ["path": "/p/api", "kind": "deepseek"],
            ["path": "/p/api", "kind": "custom"],
            ["path": "/p/api", "kind": "custom", "custom_model": "nope"],
            ["path": "/p/api", "kind": "claude", "custom_model": "DeepSeek"],
            [:],
        ]
        for args in cases {
            let result = await run(LumiTerminalTools.startTerminal, args)
            XCTAssertTrue(result.isError, "\(args)")
        }
        XCTAssertEqual(service.spawnAttempts, 0)
    }

    // MARK: - send / press key / close

    func testSendSubmitsOrPastesAndRefusesBusyAgents() async {
        let idle = terminal("login", status: .waitingSeen)
        let busy = terminal("build", status: .working)
        let deciding = terminal("deploy", status: .waitingSeen)
        terminals.apply(.awaitingDecisionChanged(deciding.id, true))
        let shell = terminal("zsh", provider: nil, status: .working)

        let sent = await run(LumiTerminalTools.sendToTerminal, ["terminal_id": idle.id.description, "text": "devam et"])
        let pasted = await run(LumiTerminalTools.sendToTerminal, ["terminal_id": idle.id.description, "text": "taslak", "submit": false])
        let refusedBusy = await run(LumiTerminalTools.sendToTerminal, ["terminal_id": busy.id.description, "text": "sonra"])
        let refusedDeciding = await run(LumiTerminalTools.sendToTerminal, ["terminal_id": deciding.id.description, "text": "evet"])
        let command = await run(LumiTerminalTools.sendToTerminal, ["terminal_id": shell.id.description, "text": "ls"])

        for result in [sent, pasted, command] { XCTAssertFalse(result.isError, result.text) }
        // Karar 198: prompt kuyruğu yok — meşgul / karar bekleyen ajana hiçbir şey yazılmaz.
        XCTAssertTrue(refusedBusy.isError)
        XCTAssertTrue(refusedBusy.text.contains("working"), refusedBusy.text)
        XCTAssertTrue(refusedDeciding.isError)
        XCTAssertTrue(refusedDeciding.text.contains("awaiting-decision"), refusedDeciding.text)
        XCTAssertEqual(service.writtenTexts.map(\.text), [
            PromptInjection.encode("devam et"), PromptInjection.encodePaste("taslak"), PromptInjection.encode("ls"),
        ])
        let empty = await run(LumiTerminalTools.sendToTerminal, ["terminal_id": idle.id.description, "text": " "])
        XCTAssertTrue(empty.isError)
    }

    func testPressKeyWritesTheKeySequenceAndCloseKills() async {
        let meta = terminal("login", status: .working)

        for key in ["esc", "2", "enter", "ctrl_c"] {
            let pressed = await run(LumiTerminalTools.pressKey, ["terminal_id": meta.id.description, "key": key])
            XCTAssertFalse(pressed.isError, pressed.text)
        }
        XCTAssertEqual(service.writtenTexts.map(\.text), ["\u{1B}", "2", "\r", "\u{03}"])
        let unknown = await run(LumiTerminalTools.pressKey, ["terminal_id": meta.id.description, "key": "f5"])
        XCTAssertTrue(unknown.isError)
        XCTAssertEqual(service.writtenTexts.count, 4)

        let closed = await run(LumiTerminalTools.closeTerminal, ["terminal_id": meta.id.description])
        XCTAssertFalse(closed.isError, closed.text)
        XCTAssertEqual(service.killedIDs, [meta.id])
        let missing = await run(LumiTerminalTools.closeTerminal, [:])
        XCTAssertTrue(missing.isError)
    }
}
