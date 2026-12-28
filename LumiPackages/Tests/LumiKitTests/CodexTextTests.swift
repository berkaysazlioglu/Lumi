import Foundation
import Testing
@testable import LumiKit

/// Karar 214: Codex metinlerinin saf dönüşümleri.
@Suite struct CodexTextTests {
    @Test(arguments: [
        ("swift test", "swift test"),
        ("cd /work/app && swift test", "swift test"),
        ("cd \"/work/my app\"; make", "make"),
        ("cd \"$(git rev-parse --show-toplevel)\" && make", "cd \"$(git rev-parse --show-toplevel)\" && make"),
        ("set -euo pipefail\n# build\nmake all", "make all"),
        ("CI=1 LANG=C swift test", "swift test"),
        ("export PATH=/x:$HOME\nrun", "run"),
        ("OUT=$(mktemp) && run", "OUT=$(mktemp) && run"),
        ("python3 - <<'PY'\nprint(1)\nPY", "python3 - <<'PY' …"),
        ("swift build \\\n  -c release", "swift build -c release"),
        ("cd /work/app", "cd /work/app"),
        ("", ""),
    ])
    func commandTitle(script: String, title: String) {
        #expect(CodexCommandSummary.title(script) == title)
    }

    @Test func shellWrapperIsRemoved() {
        #expect(CodexCommandSummary.script(["/bin/zsh", "-lc", "ls -la"]) == "ls -la")
        #expect(CodexCommandSummary.script(["git", "commit", "-m", "a b"]) == "git commit -m 'a b'")
    }

    @Test func hugeScriptsAreSummarisedFromTheirHead() {
        let script = "echo start; echo " + String(repeating: "A", count: 3_000_000)
        #expect(CodexCommandSummary.title(script).count == CodexCommandSummary.titleLimit + 1)
        let clipped = CodexText.output(String(repeating: "x", count: 1_000_000))
        #expect(clipped.hasSuffix("(996000 more characters)"))
    }

    @Test func scriptSketchReadsTheFirstShownTool() {
        let escaped = CodexScriptSketch.sketch(script: #"text(await tools.exec_command({"cmd":"echo \"a\"\n\u00e7"}))"#)
        #expect(escaped == CodexScriptSketch(tool: .command, literal: "echo \"a\"\nç"))
        let template = CodexScriptSketch.sketch(script: "tools.exec_command({cmd:`cat ${file}`})")
        #expect(template == CodexScriptSketch(tool: .command, literal: "cat ", isPartial: true))
        let patch = CodexScriptSketch.sketch(script: #"tools.apply_patch("*** Begin Patch\n*** Update File: src/a.swift\n@@")"#)
        #expect(patch == CodexScriptSketch(tool: .patch, literal: "src/a.swift"))
        let integration = CodexScriptSketch.sketch(script: "await tools.view_image({path}); await tools.mcp__linear__list_issues({})")
        #expect(integration == CodexScriptSketch(tool: .mcp(server: "linear", tool: "list_issues")))
        #expect(CodexScriptSketch.sketch(script: "text(1)") == nil)
    }

    @Test func injectedTextIsHiddenAndRealMarkupIsKept() {
        #expect(CodexMessageText.display(userText: "<environment_context>\n<cwd>/x</cwd>") == nil)
        #expect(CodexMessageText.display(userText: "# AGENTS.md instructions for /x\n") == nil)
        #expect(CodexMessageText.display(userText: "<task>do it</task>") == "<task>do it</task>")
        #expect(CodexMessageText.display(userText: "<realtime_delegation>\n  <input>open it</input>\n</realtime_delegation>") == "open it")
    }

    @Test func patchEnvelopeCoversAddMoveAndDelete() {
        let envelope = """
        *** Begin Patch
        *** Add File: new.txt
        +one
        +two
        *** Update File: a.txt
        *** Move to: b.txt
        @@ func x
         keep
        -old
        +new
        *** End of File
        *** Delete File: gone.txt
        *** End Patch
        """
        let changes = CodexPatch.changes(envelopeIn: envelope, cwd: "/work")
        #expect(changes.map(\.path) == ["/work/new.txt", "/work/b.txt", "/work/gone.txt"])
        #expect(changes.map(\.kind) == [.added, .renamed, .deleted])
        #expect(changes.map(\.additions) == [2, 1, 0])
        #expect(changes[1].diff?.hunks.first?.lines.first?.oldLineNumber == nil, "zarfta satır numarası yok")
        #expect(CodexPatch.changes(envelopeIn: "*** Begin Patch\n*** Add File: a", cwd: "/work").isEmpty)
    }

    @Test func lineHeadIsReadWithoutParsingTheBody() throws {
        let line = #"{"timestamp":"2026-12-24T13:02:36.123Z","ordinal":12,"type":"response_item","payload":{"type":"custom_tool_call_output","id":"x","call_id":"call_9","output":"Script running with cell ID 7\nWall"#
        let head = try #require(CodexRolloutLineHead(Data(line.utf8)))
        #expect(head.ordinal == 12 && head.type == "response_item" && head.payloadType == "custom_tool_call_output")
        #expect(head.value(for: "call_id") == "call_9")
        #expect(head.outputFirstLine == "Script running with cell ID 7")
        #expect(CodexRolloutLineHead(Data(#"{"type":"event_msg"}"#.utf8)) == nil)
    }
}
