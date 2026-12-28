import Foundation
import LumiKit

/// Gerçek Codex 0.180 / Claude Code 2.1.358 ekranlarından alınmış, içeriği
/// uydurulmuş örnekler (karar 214).
///
/// Biçim işaretleri: `▓` zeminli satır (Codex'in mesaj kutusu) · `~` ile
/// başlayan satır sohbetteki eski mesaj (işareti soluk) · `«…»` soluk ·
/// `⟦…⟧` ters renk · `‸` imleç. Baştaki `›`, `»`, `!` kalındır.
public enum TerminalScreenFixture {
    public static func screen(_ text: String, columns: Int = 100, rows: Int = 24) -> TerminalScreen {
        var cursor: TerminalScreen.Position?
        var cells = text.components(separatedBy: "\n").enumerated().map { index, line in
            row(line, index: index, columns: columns, cursor: &cursor)
        }
        while cells.count < rows { cells.append(Array(repeating: .init(" "), count: columns)) }
        return TerminalScreen(rows: cells, cursor: cursor ?? .init(column: columns, row: rows - 1))
    }

    private static func row(
        _ line: String, index: Int, columns: Int, cursor: inout TerminalScreen.Position?
    ) -> [TerminalScreen.Cell] {
        var rest = Substring(line)
        let isFilled = rest.first == "▓"
        if isFilled { rest = rest.dropFirst() }
        let isTranscript = rest.first == "~"
        if isTranscript { rest = rest.dropFirst() }
        var style: TerminalScreen.Style = isFilled ? [.filled] : []
        var cells: [TerminalScreen.Cell] = []
        for character in rest {
            switch character {
            case "«": style.insert(.dim)
            case "»" where style.contains(.dim): style.remove(.dim)
            case "⟦": style.insert(.inverse)
            case "⟧": style.remove(.inverse)
            case "‸": cursor = .init(column: cells.count, row: index)
            default:
                let isGlyph = cells.allSatisfy { $0.character == " " } && "›»!".contains(character)
                let glyphStyle: TerminalScreen.Style = isTranscript ? [.bold, .dim] : [.bold]
                cells.append(.init(character, style: isGlyph ? style.union(glyphStyle) : style))
            }
        }
        let filler = TerminalScreen.Cell(" ", style: isFilled ? [.filled] : [])
        return cells + Array(repeating: filler, count: max(0, columns - cells.count))
    }
}

public enum CodexScreens {
    public static let footer = "\n\n  GPT-6 Astra low · ~/demo\n  ← for agents · ? for shortcuts"

    /// Boş kutu; yer tutucu soluk, çevrede gezen yıldızlar Braille.
    public static let idle = TerminalScreenFixture.screen(
        "  >_ OpenAI Codex (v0.180.0)\n     ~/demo\n\n~› say hello\n\n• Hello.\n\n▓\n▓›⠁‸«Ask Codex to do anything»   ⠈      ⠂\n▓" + footer
    )

    public static func composer(_ text: String, footer: String = footer, glyph: String = "›") -> TerminalScreen {
        let rows = text.components(separatedBy: "\n")
        let box = rows.enumerated().map { index, row in
            "▓" + (index == 0 ? glyph + " " : "  ") + row + (index == rows.count - 1 ? "‸" : "")
        }
        return TerminalScreenFixture.screen("• Hello.\n\n▓\n" + box.joined(separator: "\n") + "\n▓" + footer)
    }

    public static func approval(command: String = "touch demo.txt", reason: String = "Create the marker file?", hasRule: Bool = true) -> TerminalScreen {
        let rule = hasRule ? ["  2. Yes, and don't ask again for commands that start with `touch` (p)"] : []
        let no = "  \(hasRule ? 3 : 2). No, and tell Codex what to do differently (esc)"
        return TerminalScreenFixture.screen(([
            "~› please do it", "", "    ▸ Running touch other.txt", "", "",
            "  Would you like to run the following command?", "", "  Environment: local", "", "  Reason: \(reason)", "",
            "  $ \(command)", "", "", "▓› 1. Yes, proceed (y)",
        ] + rule + [no, "‸", "  Press enter to confirm or esc to cancel"]).joined(separator: "\n"))
    }

    public static let narrowApproval = TerminalScreenFixture.screen("""
      Would you like to run the following command?

      $ touch demo.txt && echo ok > /tmp/demo-none


    ▓› 1. Yes, proceed (y)
      2. Yes, and don't ask again for commands that start with `touch demo.txt && echo ok > /tmp/demo-
         none` (p)
      3. No, and tell Codex what to do differently (esc)
    ‸
      Press enter to confirm or esc to cancel
    """)

    public static let editApproval = TerminalScreenFixture.screen("""
    • Added notes.txt (+1 -0)
        1 +hello


      Would you like to make the following edits?

      Description: Apply proposed file edits
      Destination: /work/demo/notes.txt


    ▓› 1. Yes, proceed (y)
      2. Yes, and don't ask again for these files (a)
      3. No, and tell Codex what to do differently (esc)
    ‸
      Press enter to confirm or esc to cancel
    """)

    public static func question(_ index: Int = 1, of total: Int = 2, title: String = "Which scope should I use?", typing: Bool = false) -> TerminalScreen {
        TerminalScreenFixture.screen("""


          Question \(index)/\(total) (\(total) unanswered)
          \(title)

          › 1. Small (Recommended)  Only the parser.
            2. Large                Parser and tests.
            3. None of the above    Optionally, add details in notes (tab)

          \(typing ? "tab or esc to clear notes | enter to submit all" : "tab to add notes | enter to submit answer | ←/→ to navigate questions | esc to interrupt")
        """)
    }

    public static let submitUnanswered = TerminalScreenFixture.screen("""


      Submit with unanswered questions?
      1 unanswered question

      › 1. Proceed  Submit with 1 unanswered question
        2. Go back  Return to the first unanswered question

      Press enter to confirm or esc to go back
    """)

    public static let planMenu = TerminalScreenFixture.screen("""
    • Proposed Plan

      1. Move the file
      2. Update the tests


      Implement this plan?


    ▓› 1. Yes, implement this plan          Switch to Default and start coding
      2. Yes, clear context and implement  Fresh thread with this plan
      3. No, stay in Plan mode             Continue planning with the model

      enter select · esc back
    """)

    public static let permissions = TerminalScreenFixture.screen("""
      Update Model Permissions


    ▓› 1. Ask for approval (current)  Read and edit workspace files and run commands, with approval
                                     required for internet access or edits outside the workspace
      2. Approve for me              Only ask for actions detected as potentially unsafe
      3. Full Access                 Use with caution: Codex can edit files outside this workspace and
                                     access the internet without approval
      4. Read Only                   Read workspace files, with approval required for edits

      enter select · esc back
    """)

    /// Sohbetin üstüne açılan pencere; kutu altta görünür ama klavye onda değildir.
    public static let fullAccessWarning = TerminalScreenFixture.screen("""
    ■ /usage is unavailable for this provider.

    /ps             Enable full access?
                    When Codex runs with full access, it can edit any file on your
    Background ter  computer and run commands with network, without your approval.

    /mcp
                  › 1. Yes, continue anyway  Apply full access for this session
      MCP Tools     2. Cancel                Go back without enabling full access

      • demo_tui:   enter select · esc back‸

    ▓
    ▓› «Ask Codex to do anything»
    ▓\(footer)
    """)

    public static let models = TerminalScreenFixture.screen("""
      Select Model and Effort

    ↑
      7. GPT-6 Sol              Legacy model for coding and everyday work.
      8. GPT-6 Luna             Fast and affordable model for easier tasks.
      9. GPT-5.6 Sol            Legacy model for coding and everyday work.
    ▓›     GPT-5.6 Terra         Legacy balanced model for agentic coding.
    ↓
      enter select · esc back
    """)

    public static let efforts = TerminalScreenFixture.screen("""
      Select Reasoning Level for GPT-6 Sol


      1. Low               Fast responses with lighter reasoning
    ▓› 2. Medium (default)  Balances speed and reasoning depth for everyday tasks
      3. High              Greater reasoning depth for complex problems
      4. Extra high        Extra high reasoning depth for complex problems
      5. More reasoning…   Max and Ultra consume usage limits faster

      enter default · s session · esc back
    """)

    public static let browsing = TerminalScreenFixture.screen("""
    ~› say one

    • One.

    ~› ⟦fix the parser⟧
      ⟦with a second line⟧

    • Fixed.

    ~› fix the tests

    ▓
    ▓› «Ask Codex to do anything»
    ▓

      GPT-6 Astra low · ~/demo
      Browsing transcript · ↑↓/jk scroll · ←→/hl prompts · ⌃t details · ↵ rewind · esc back
    """)

    public static let rewindArmed = TerminalScreenFixture.screen(
        "▓\n▓› ‸«Ask Codex to do anything»\n▓\n\n  GPT-6 Astra low · ~/demo\n  esc again to edit previous message"
    )

    public static let folderTrust = TerminalScreenFixture.screen("""
      Folder access
      /work/demo

      Trust this folder? Codex can read, edit, and run files here.

    ▓› 1. Trust and continue‸
      2. Back to Agent Command Center

      enter continue · esc back · ⌃c quit
    """)

    /// İpucu satırı olmayan menü.
    public static let serverSettings = TerminalScreenFixture.screen("""
      Background server has incompatible feature settings

      1. Run without daemon this time
      2. Restart with these settings (recommended)
    › 3. Cancel‸
    """)

    public static let resumePicker = TerminalScreenFixture.screen("""
      Resume a conversation

     enter resume   ⌃a archive   esc exit   ⌃c exit   tab focus   ←/→ option
     ⌃o comfy   ⌃t preview   ⌃e exp   ↑/↓ browse
    """)

    public static let sideChat = composer("", footer: footer + " · Side from main thread · ⌃/ to switch")

    public static let mentionPopup = TerminalScreenFixture.screen("""
    › Demo Skill  [Skill] Does a demo thing

      enter insert · esc close

    ▓
    ▓› use $demo‸
    ▓

      GPT-6 Astra low · ~/demo
    """)

    public static func rejected(_ command: String) -> TerminalScreen {
        TerminalScreenFixture.screen(
            "• Unrecognized command '\(command)'. Type \"/\" for a list of supported commands.\n\n▓\n▓› ‸\(command)\n▓" + footer
        )
    }
}

public enum ClaudeScreens {
    private static func rule(_ width: Int = 100) -> String { String(repeating: "─", count: width) }

    public static func prompt(_ text: String, mode: String = "⏸ manual mode on") -> TerminalScreen {
        TerminalScreenFixture.screen("⏺ Done.\n\n\(rule())\n❯\u{A0}\(text)‸\n\(rule())\n  \(mode)")
    }

    /// Öneri soluktur; imleç ilk harfini ters renkle kaplar.
    public static let suggestion = TerminalScreenFixture.screen("⏺ Done.\n\(rule())\n❯\u{A0}⟦T⟧«ry \"fix the tests\"»\n\(rule())\n  ⏸ manual mode on")

    /// Dar kart; oturumun adı üst çizgiye yazılır.
    public static func narrow(top: String) -> TerminalScreen {
        TerminalScreenFixture.screen("⏺ Done.\n\(top)\n❯\u{A0}some words‸\n\(rule(top.count))\n  ⏵⏵ auto mode on", columns: top.count, rows: 12)
    }

    public static let tallDraft = TerminalScreenFixture.screen(
        "─── ↑ 35 more " + rule(86) + "\n  row 35\n  row 36‸\n" + rule() + "\n  ⏸ manual mode on"
    )

    public static let commandMenu = TerminalScreenFixture.screen(
        "  /autocompact    Set how full the context gets\n  /background     Free the terminal\n\(rule())\n❯\u{A0}/‸\n\(rule())\n  ⏸ manual mode on"
    )

    public static let shellMode = TerminalScreenFixture.screen("⏺ Done.\n\(rule())\n!\u{A0}ls‸\n\(rule())\n  ! for shell mode")

    public static let sessionList = TerminalScreenFixture.screen("""
      Needs input
    ❯ ✻ current session  demo                                    0s

    \(rule())
    ❯\u{A0}describe a task for a new session‸
    \(rule())
      ⏵⏵ auto mode · enter to return · space to reply · ctrl+x to remove
    """)

    public static let folderTrust = TerminalScreenFixture.screen("""
    \(rule())
     Trust this folder?
     /work/demo

     Files here can run code without asking.

     ❯ No, exit
       Yes, I trust this folder

     enter to confirm · esc to cancel‸
    """)

    public static func permission(_ command: String = "touch demo.txt") -> TerminalScreen {
        TerminalScreenFixture.screen("""
        ❯ please do it

        ⏺ Creating
        \(rule())
         Bash command
         Create the file
         \(command)

         Do you want to proceed?
         ❯ 1. Yes
           2. Yes, and always allow access to demo from this project
           3. No

         tab to amend · esc to cancel‸
        """)
    }

    public static let modelPicker = TerminalScreenFixture.screen("""
    \(String(repeating: "▔", count: 100))
      Select model

      ❯ 1. Default (recommended) ✔  Use the default model
        2. Opus                     For complex work

      ↑/↓ to navigate · s to use this session only · enter to save · esc to cancel‸
    """)

    public static let rewindList = TerminalScreenFixture.screen("""
    \(String(repeating: "▔", count: 100))
      Rewind

        fix the parser
        No code changes

      ❯ (current)

      ↑/↓ to navigate · enter to continue · esc to cancel‸
    """)
}
