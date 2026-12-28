import Foundation
import XCTest
@testable import LumiKit

/// Karar 214: Codex'in kararları, komutları ve gönderilen metnin kuralları.
final class CodexChatRulesTests: XCTestCase {
    private func event(
        _ kind: AgentHookEventKind, tool: String?, input: String? = nil, useID: String? = nil, auto: Bool = false, agent: String? = nil
    ) -> AgentHookEvent {
        AgentHookEvent(
            provider: .codex, terminalID: TerminalID(), kind: kind, sessionID: "t1", agentID: agent, toolName: tool,
            toolInput: input, toolUseID: useID, isApprovalAutoReviewed: auto, receivedAt: Date(timeIntervalSinceReferenceDate: 1)
        )
    }

    // MARK: - Kararlar

    func testApprovalCarriesTheCommandAndTheReason() throws {
        let request = event(
            .permissionRequest, tool: "Bash",
            input: #"{"command":"touch a.txt","description":"Create the marker?","sandbox_permissions":"require_escalated"}"#
        )
        let decision = try XCTUnwrap(TerminalChatDecision.from(request))
        guard case .approval(let approval) = decision.content else { return XCTFail() }
        XCTAssertEqual(approval.detail, "touch a.txt")
        XCTAssertEqual(approval.reason, "Create the marker?")
        XCTAssertTrue(decision.isResolved(by: event(.postToolUse, tool: "Bash", input: #"{"command":"touch a.txt"}"#)), "sonuçta gerekçe yoktur")
        XCTAssertFalse(decision.isResolved(by: event(.postToolUse, tool: "Bash", input: #"{"command":"touch b.txt"}"#)))
    }

    func testAutoReviewedApprovalNeedsNoCard() {
        XCTAssertNil(TerminalChatDecision.from(event(.permissionRequest, tool: "Bash", input: #"{"command":"x"}"#, auto: true)))
    }

    func testPatchApprovalShowsFilesAndDiff() throws {
        let patch = #"*** Begin Patch\n*** Update File: src/a.swift\n@@\n let x = 1\n-let y = 2\n+let y = 3\n*** Add File: b.txt\n+hi\n*** End Patch"#
        let decision = TerminalChatDecision.from(event(.permissionRequest, tool: "apply_patch", input: #"{"command":"\#(patch)"}"#))
        guard case .approval(let approval)? = decision?.content else { return XCTFail() }
        XCTAssertEqual(approval.toolName, "Edit")
        XCTAssertEqual(approval.detail, "src/a.swift\nb.txt")
        XCTAssertEqual(approval.diff?.additions, 2)
        XCTAssertEqual(approval.diff?.deletions, 1)
    }

    func testBlockingAndAsyncQuestions() throws {
        let blocking = try XCTUnwrap(TerminalChatDecision.from(event(
            .preToolUse, tool: "request_user_input",
            input: #"{"questions":[{"id":"s","header":"Scope","question":"Which scope?","options":[{"label":"A","description":"d"}]}]}"#
        )))
        XCTAssertTrue(blocking.isBlocking)
        guard case .questions(let questions) = blocking.content else { return XCTFail() }
        XCTAssertEqual(questions.first?.options.map(\.label), ["A"])

        let input = #"{"questions":[{"title":"Which color?","options":["Red","Blue"]}]}"#
        XCTAssertNil(TerminalChatDecision.from(event(.preToolUse, tool: "request_user_input_async", input: input)), "henüz kabul edilmedi")
        let open = event(.postToolUse, tool: "request_user_input_async", input: input, useID: "call_1")
        let async = try XCTUnwrap(TerminalChatDecision.from(open))
        XCTAssertFalse(async.isBlocking)
        XCTAssertFalse(async.isResolved(by: open), "soruyu açan olay onu kapatmaz")
    }

    // MARK: - İzin ayarı

    func testPermissionModeFromRolloutFields() {
        XCTAssertEqual(CodexPermissionMode.from(approvalPolicy: "on-request", reviewer: "user", profileID: ":workspace"), .ask)
        XCTAssertEqual(CodexPermissionMode.from(approvalPolicy: "on-request", reviewer: "auto_review", profileID: ":workspace"), .autoReview)
        XCTAssertEqual(CodexPermissionMode.from(approvalPolicy: "on-request", reviewer: "guardian_subagent", profileID: nil), .autoReview)
        XCTAssertEqual(CodexPermissionMode.from(approvalPolicy: "never", reviewer: "user", profileID: ":danger-full-access"), .fullAccess)
        XCTAssertEqual(CodexPermissionMode.from(approvalPolicy: "on-request", reviewer: "user", profileID: ":read-only"), .readOnly)
        XCTAssertEqual(CodexPermissionMode.from(approvalPolicy: ["granular": [:]], reviewer: "user", profileID: nil), .ask)
        XCTAssertNil(CodexPermissionMode.from(approvalPolicy: "never", reviewer: "user", profileID: ":workspace"), "özel bileşim adlandırılmaz")
        XCTAssertNil(CodexPermissionMode.from(approvalPolicy: nil, reviewer: nil, profileID: nil))
    }

    // MARK: - Komutlar

    func testCatalogDependsOnTheAgent() {
        typealias Commands = TerminalChatSlashCommands
        let codex = Commands.catalog(provider: .codex, skills: [.init(name: "demo", summary: "s")])
        XCTAssertEqual(codex.last?.typed, "$demo")
        XCTAssertEqual(codex.last?.isMention, true)
        XCTAssertFalse(codex.contains { $0.name == "security-review" })
        XCTAssertEqual(Commands.catalog(provider: .claude, skills: []), Commands.builtIn)
        XCTAssertTrue(Commands.opensTerminalScreen("/model gpt", provider: .codex), "Codex'te her biçimi seçici açar")
        XCTAssertFalse(Commands.opensTerminalScreen("/compact", provider: .codex))
        XCTAssertFalse(Commands.opensTerminalScreen("/clear", provider: .codex))
        XCTAssertTrue(Commands.opensTerminalScreen("/new", provider: .codex), "git deposunda nerede açılacağını sorar")
    }

    func testMentionQuerySkipsShellForms() {
        typealias Commands = TerminalChatSlashCommands
        XCTAssertEqual(Commands.mentionQuery(in: "use $ima"), "ima")
        XCTAssertEqual(Commands.mentionQuery(in: "$"), "")
        for text in ["echo $HOME", "costs $5", "$(date", "a$b", "use $ima "] {
            XCTAssertNil(Commands.mentionQuery(in: text), text)
        }
        let catalog = Commands.catalog(provider: .codex, skills: [.init(name: "imagegen", summary: "")])
        XCTAssertEqual(Commands.mentions(draft: "use $ima", in: catalog)?.map(\.name), ["imagegen"])
    }

    /// Sondaki `$skill` / `@dosya` listesi açık kalır ve Enter göndermezdi.
    func testOutgoingTextClosesMentionPopupsAndNeutralizesEscape() {
        typealias Outgoing = TerminalChatOutgoingText
        XCTAssertEqual(Outgoing.prepared("use $demo", for: .codex), "use $demo ")
        XCTAssertEqual(Outgoing.prepared("look at @a.txt", for: .codex), "look at @a.txt ")
        XCTAssertEqual(Outgoing.prepared("use $demo now", for: .codex), "use $demo now")
        XCTAssertEqual(Outgoing.prepared("use $demo", for: .claude), "use $demo")
        XCTAssertEqual(Outgoing.prepared("a\u{1B}[201~b", for: .claude), "a␛[201~b")
    }

    // MARK: - Claude'un gönderme tuşu

    func testSubmitKeyFollowsKeybindings() {
        func key(_ json: String) -> String { ClaudeSubmitKey.sequence(keybindings: Data(json.utf8)) }
        func chat(_ bindings: String) -> String { #"{"bindings":[{"context":"Chat","bindings":{\#(bindings)}}]}"# }
        XCTAssertEqual(key(chat(#""enter":"chat:newline","ctrl+enter":"chat:submit""#)), "\u{1B}[13;5u")
        XCTAssertEqual(key(chat(#""shift+enter":"chat:newline""#)), "\r", "Enter yerinde duruyor")
        XCTAssertEqual(key(chat(#""enter":"chat:newline""#)), "\r", "gönderen tuş yok: varsayılan")
        XCTAssertEqual(key(chat(#""enter":"chat:newline","s":"chat:submit""#)), "\r", "değiştiricisiz harf metne yazılırdı")
        XCTAssertEqual(key(#"{"bindings":[{"context":"Vim","bindings":{"enter":"x","ctrl+s":"chat:submit"}}]}"#), "\r")
        XCTAssertEqual(key("// yorum\n{}"), "\r")
        XCTAssertEqual(key(#"{"bindings":[{"context":"Chat"}]}"#), "\r")
    }
}
