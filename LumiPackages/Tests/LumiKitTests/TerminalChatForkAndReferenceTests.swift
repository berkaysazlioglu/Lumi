import Foundation
@testable import LumiKit
import XCTest

/// Karar 214: dallanma komutu, sağ tıkın kod/link listesi, alt ajan listesi.
final class TerminalChatForkAndReferenceTests: XCTestCase {
    private func meta(_ provider: AgentProvider, claudeDirectory: String? = nil, codexHome: String? = nil) -> TerminalMeta {
        TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/r", createdAt: Date(), claudeSessionID: provider == .claude ? "c1" : nil,
            codexSessionID: provider == .codex ? "x1" : nil, codexHome: codexHome, claudeConfigDir: claudeDirectory, provider: provider
        )
    }

    func testClaudeForkCopiesTheSessionUnderANewKnownID() {
        XCTAssertEqual(
            TerminalChatForkCommand.command(
                provider: .claude, sessionID: "old", arguments: ["--model", "opus", "--add-dir", "/a b"], newSessionID: { "new" }
            ),
            "claude --model opus --add-dir '/a b' --session-id new --resume old --fork-session"
        )
    }

    func testCodexForkAndUnsafeIDs() {
        XCTAssertEqual(TerminalChatForkCommand.command(provider: .codex, sessionID: "019a-bc"), "codex fork 019a-bc")
        XCTAssertNil(TerminalChatForkCommand.command(provider: .codex, sessionID: "x; rm -rf ~"))
        XCTAssertNil(TerminalChatForkCommand.command(provider: .claude, sessionID: ""))
    }

    /// Yeni terminal kaynağın hesabında doğar, o an seçili hesapta değil.
    func testForkKeepsTheAccountOfTheSourceTerminal() {
        XCTAssertEqual(TerminalChatForkCommand.environment(for: meta(.claude, claudeDirectory: "/acc")), ["CLAUDE_CONFIG_DIR": "/acc"])
        XCTAssertEqual(TerminalChatForkCommand.environment(for: meta(.claude)), ["CLAUDE_CONFIG_DIR": ""], "System default açıkça yazılır")
        XCTAssertEqual(TerminalChatForkCommand.environment(for: meta(.codex, codexHome: "/home")), ["CODEX_HOME": "/home"])
        XCTAssertEqual(TerminalChatForkCommand.environment(for: meta(.codex)), [:])
    }

    func testReferencesCollectCodeAndDistinctLinks() {
        let link = MarkdownInline.link(destination: "https://a.dev", content: [.text("a")])
        let document = MarkdownDocument(blocks: [
            .paragraph([.text("bkz "), .strong([link]), link]),
            .list(MarkdownList(startIndex: nil, items: [
                MarkdownListItem(checkbox: nil, blocks: [.codeBlock(language: "sh", code: "ls")]),
            ])),
            .blockQuote([.paragraph([.link(destination: "src/a.swift", content: [.code("a.swift")])])]),
            .codeBlock(language: nil, code: "pwd"),
        ])

        let references = TerminalChatReferences(document)

        XCTAssertEqual(references.codeBlocks, ["ls", "pwd"])
        XCTAssertEqual(references.links.map(\.destination), ["https://a.dev", "src/a.swift"])
        XCTAssertEqual(references.links.last?.title, "a.swift")
    }

    func testSubagentsAreListedWithOrdinalsAndFoundByEitherID() {
        func entry(_ call: String, _ agent: String?, _ name: String) -> TerminalChatEntry {
            TerminalChatEntry(
                id: call, author: .assistant, text: "", timestamp: nil, kind: .agent,
                agent: TerminalChatAgentRun(toolUseID: call, agentID: agent, description: name)
            )
        }
        let entries = [entry("t1", "a1", "Review"), entry("t2", nil, "Review"), entry("t3", "a3", "")]

        XCTAssertEqual(TerminalChatSubagents.items(in: entries).map(\.title), ["Review", "Review (2)", "Subagent"])
        XCTAssertEqual(TerminalChatSubagents.items(in: entries).map(\.id), ["a1", "t2", "a3"])
        XCTAssertEqual(TerminalChatSubagents.run("a1", in: entries)?.toolUseID, "t1")
        XCTAssertEqual(TerminalChatSubagents.run("t1", in: entries)?.agentID, "a1")
        XCTAssertNil(TerminalChatSubagents.run("yok", in: entries))
        XCTAssertEqual(TerminalChatSubagents.placeholder(nil), "This subagent ran before the chat was cleared")
    }
}
