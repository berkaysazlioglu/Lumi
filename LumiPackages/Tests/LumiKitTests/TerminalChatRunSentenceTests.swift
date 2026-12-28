import LumiKit
import XCTest

/// Karar 214: araç satırının cümlesi ve üye satırlarının sözcükleri.
final class TerminalChatRunSentenceTests: XCTestCase {
    private func call(
        _ category: TerminalChatToolCategory, name: String = "Tool", label: String = "x", detail: String = "",
        isFinished: Bool = true, isError: Bool = false, isInterrupted: Bool = false,
        summary: String? = nil, server: String? = nil, path: String? = nil, changes: [TerminalChatFileChange] = []
    ) -> TerminalChatToolCall {
        TerminalChatToolCall(
            id: UUID().uuidString, name: name, label: label, filePath: path, detail: detail, isError: isError,
            category: category, server: server, summary: summary, isFinished: isFinished, isInterrupted: isInterrupted,
            changes: changes
        )
    }

    private func steps(_ categories: TerminalChatToolCategory...) -> [TerminalChatRunStep] {
        categories.map { .call(call($0)) }
    }

    private func text(_ steps: [TerminalChatRunStep], isLive: Bool = false) -> String {
        TerminalChatRunSentence(steps, isLive: isLive).text
    }

    // MARK: - Cümle

    func testCategoriesAreCountedInFirstUseOrder() {
        XCTAssertEqual(text(steps(.read, .search, .read, .command, .read, .search)), "Read 3 files, searched 2 times, and ran 1 command")
        XCTAssertEqual(text(steps(.search, .read)), "Searched 1 time and read 1 file")
        XCTAssertEqual(text(steps(.read)), "Read 1 file")
        XCTAssertEqual(text(steps(.read, .command, .command), isLive: true), "Reading 1 file and running 2 commands")
    }

    func testEveryCategoryHasSingularAndPluralWords() {
        let expected: [(TerminalChatToolCategory, String, String)] = [
            (.listFiles, "Listed 1 directory", "Listed 2 directories"),
            (.fileChange, "Edited 1 file", "Edited 2 files"),
            (.webSearch, "Searched the web 1 time", "Searched the web 2 times"),
            (.webFetch, "Searched the web 1 time", "Searched the web 2 times"),
            (.browser, "Used the browser", "Used the browser 2 times"),
            (.mcp, "Used 1 integration", "Used 2 integrations"),
            (.subagent, "Ran 1 agent", "Ran 2 agents"),
            (.other, "Used 1 tool", "Used 2 tools"),
        ]
        for (category, one, many) in expected {
            XCTAssertEqual(text(steps(category)), one)
            XCTAssertEqual(text(steps(category, category)), many)
        }
        let plan = TerminalChatRunStep.plan(TerminalChatPlanUpdate(id: "p", list: TerminalChatTaskList(items: [])))
        XCTAssertEqual(text([plan]), "Updated the plan")
        XCTAssertEqual(text([plan, plan], isLive: true), "Updating the plan 2 times")
    }

    /// Codex tek yamada birden çok dosya değiştirir.
    func testOnePatchCountsItsFiles() {
        let changes = ["a", "b", "c"].map { TerminalChatFileChange(path: $0, kind: .edited) }
        XCTAssertEqual(text([.call(call(.fileChange, changes: changes))]), "Edited 3 files")
    }

    func testThoughtsAreNotCounted() {
        let thought = TerminalChatRunStep.thought(TerminalChatReasoning(id: "t", text: "x"))
        XCTAssertEqual(text([thought] + steps(.read, .read)), "Read 2 files")
        XCTAssertEqual(text([thought]), "Thought")
    }

    /// Tek komutluk bitmiş satır komutun kendisini yazar; koşarken sayım kalır.
    func testLoneCommandNamesItself() {
        let command = TerminalChatRunStep.call(call(.command, detail: "cd /repo && pnpm test"))
        let settled = TerminalChatRunSentence([command], isLive: false)
        XCTAssertEqual(settled.text, "pnpm test")
        XCTAssertTrue(settled.isCommandText)
        XCTAssertNil(settled.latest)
        let live = TerminalChatRunSentence([command], isLive: true)
        XCTAssertEqual(live.text, "Running 1 command")
        XCTAssertEqual(live.latest, "pnpm test")
    }

    func testLatestCallIsNamedNextToALiveRun() {
        let run = steps(.command) + [.call(call(.read, name: "Read", path: "/src/auth/session.ts"))]
        XCTAssertEqual(TerminalChatRunSentence(run, isLive: true).latest, "Read session.ts")
    }

    func testIconIsSharedOnlyByOneCategory() {
        XCTAssertEqual(TerminalChatRunSentence(steps(.read, .read), isLive: false).iconName, "eye")
        XCTAssertEqual(TerminalChatRunSentence(steps(.read, .search), isLive: false).iconName, "wrench")
    }

    // MARK: - Sonuç

    func testOutcomeSeparatesFailuresFromInterruptions() {
        let run: [TerminalChatRunStep] = [
            .call(call(.read, isError: true)),
            .call(call(.command, isError: true, isInterrupted: true)),
            .call(call(.command, isInterrupted: true)),
        ]
        let sentence = TerminalChatRunSentence(run, isLive: false)
        XCTAssertEqual(sentence.outcomeText, "· 1 failed, 2 interrupted")
        XCTAssertFalse(sentence.isSucceeded)
    }

    /// Biten turda sonucu gelmemiş çağrı ne tik alır ne hata sayılır.
    func testOrphanCallGetsNoCheckmark() {
        let sentence = TerminalChatRunSentence([.call(call(.read, isFinished: false))], isLive: false)
        XCTAssertFalse(sentence.isSucceeded)
        XCTAssertNil(sentence.outcomeText)
        XCTAssertTrue(TerminalChatRunSentence(steps(.read), isLive: false).isSucceeded)
        XCTAssertFalse(TerminalChatRunSentence(steps(.read), isLive: true).isSucceeded, "canlı satır bitmedi")
    }

    // MARK: - Üye satırları

    func testRowVerbsFollowTheCallState() {
        func verb(_ call: TerminalChatToolCall, running: Bool = false) -> String? {
            TerminalChatToolPhrase(call, isTurnRunning: running).verb
        }
        XCTAssertEqual(verb(call(.read)), "Read")
        XCTAssertEqual(verb(call(.read, isError: true)), "Tried to read")
        XCTAssertEqual(verb(call(.read, isFinished: false), running: true), "Reading")
        XCTAssertEqual(verb(call(.read, name: "Read", isFinished: false)), "Read", "biten turda koşuyor denmez")
        XCTAssertEqual(verb(call(.webFetch, isError: true)), "Tried to fetch")
        XCTAssertEqual(verb(call(.other, name: "Skill")), "Skill")
        XCTAssertNil(verb(call(.command)), "komutun fiili yoktur")
    }

    func testFileRowsNameAndOpenTheFile() {
        let phrase = TerminalChatToolPhrase(call(.read, path: "/repo/Sources/Parser.swift"), isTurnRunning: false)
        XCTAssertEqual(phrase.target, "Parser.swift")
        XCTAssertEqual(phrase.filePath, "/repo/Sources/Parser.swift")
        XCTAssertNil(TerminalChatToolPhrase(call(.search, path: "/repo"), isTurnRunning: false).filePath)
    }

    func testIntegrationNamesAreReadable() {
        func name(_ server: String, _ tool: String) -> String? {
            TerminalChatToolPhrase(call(.mcp, name: tool, server: server), isTurnRunning: false)
                .integration.map { "\($0.server) / \($0.tool)" }
        }
        XCTAssertEqual(name("linear", "list_issues"), "Linear / list issues")
        XCTAssertEqual(name("claude_ai_Google_Drive", "read-file"), "Google Drive / read file")
        XCTAssertEqual(name("plugin_lumi_lumi", "list_terminals"), "Lumi / list terminals")
    }

    /// Kısaltılan ya da açıklaması yazılan komutun tamamı ayrıca gösterilir.
    func testCommandRowKeepsTheFullCommandOnlyWhenItWasShortened() {
        func phrase(_ command: String, summary: String? = nil) -> TerminalChatToolPhrase {
            TerminalChatToolPhrase(call(.command, detail: command, summary: summary), isTurnRunning: false)
        }
        XCTAssertNil(phrase("pnpm test").fullCommand)
        XCTAssertEqual(phrase("pnpm test", summary: "Run the tests").target, "Run the tests")
        XCTAssertEqual(phrase("pnpm test", summary: "Run the tests").fullCommand, "pnpm test")
        XCTAssertEqual(phrase("cd /a && pnpm test").fullCommand, "cd /a && pnpm test")
        XCTAssertNotNil(phrase(String(repeating: "x", count: 90)).fullCommand, "satıra sığmaz")
    }
}

/// Komutun satırda okunan hâli.
final class TerminalChatCommandTextTests: XCTestCase {
    func testLeadingSetupIsDropped() {
        let cases = [
            "cd /repo && pnpm test": "pnpm test",
            "cd \"/my repo\" && ls": "ls",
            "cd /my\\ repo; ls": "ls",
            "# explain\nset -euo pipefail\nFOO=bar\nmake all": "make all",
            "export A=1\ncd x\nls": "ls",
            "pnpm test \\\n  --watch=false": "pnpm test --watch=false",
            "ls\npwd": "ls …",
            "FOO=bar make": "FOO=bar make",
            "cd /repo": "cd /repo",
        ]
        for (command, row) in cases { XCTAssertEqual(TerminalChatCommandText.row(command), row, command) }
    }

    /// Kod çalıştıran bir `cd` gizlenmez.
    func testSubstitutionsStayVisible() {
        XCTAssertEqual(TerminalChatCommandText.row("cd $(git rev-parse --show-toplevel) && ls"), "cd $(git rev-parse --show-toplevel) && ls")
        XCTAssertEqual(TerminalChatCommandText.row("TOKEN=$(cat x)\nls"), "TOKEN=$(cat x) …")
    }

    func testLoginShellWrapperIsRemoved() {
        let cases = [
            "/bin/zsh -lc 'git status'": "git status",
            "bash -lc \"echo \\\"hi\\\"\"": "echo \"hi\"",
            "bash -c 'echo '\\''x'\\'''": "echo 'x'",
            "bash -lc 'a' | grep 'b'": "bash -lc 'a' | grep 'b'",
            "bash script.sh": "bash script.sh",
        ]
        for (command, unwrapped) in cases { XCTAssertEqual(TerminalChatCommandText.unwrapped(command), unwrapped) }
    }

    func testOutputIsCleanedOfColorsAndRedrawnLines() {
        XCTAssertEqual(TerminalChatOutputText.tidied("\u{1B}[32mok\u{1B}[0m\r\n10%\r50%\r100%\ndone"), "ok\n100%\ndone")
    }
}

/// Cevaptaki inline kodlardan yol olabilecekler.
final class TerminalChatPathCandidateTests: XCTestCase {
    private func candidates(_ codes: String...) -> [String] {
        TerminalChatPathCandidates.candidates(in: [.paragraph(codes.map(MarkdownInline.code))])
    }

    func testPathsAreRecognizedAndCodeIsNot() {
        XCTAssertEqual(
            candidates("src/a.ts", "src/a.ts:42", "a.swift:12:3", "~/x.md", "/tmp/a", "Sources/LumiKit"),
            ["src/a.ts", "src/a.ts:42", "a.swift:12:3", "~/x.md", "/tmp/a", "Sources/LumiKit"]
        )
        XCTAssertEqual(candidates("Token", "foo()", "npm test", "https://a.com/b", "--flag", "@scope/pkg", "a < b", "2.0"), [])
        XCTAssertEqual(candidates("a.md", "a.md"), ["a.md"], "tekrarsız")
    }

    func testNestedBlocksAreSearched() {
        let list = MarkdownList(startIndex: nil, items: [MarkdownListItem(checkbox: nil, blocks: [.paragraph([.strong([.code("a.md")])])])])
        XCTAssertEqual(TerminalChatPathCandidates.candidates(in: [.blockQuote([.list(list)]), .codeBlock(language: nil, code: "b.md")]), ["a.md"])
    }
}
