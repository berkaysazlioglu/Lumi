import LumiTestSupport
import XCTest
@testable import LumiKit

/// Karar 214: Codex TUI'sinin ekranı — gerçek 0.180 ekranlarından alınmış örnekler.
final class CodexScreenTests: XCTestCase {
    // MARK: - Mesaj kutusu

    func testIdleComposerIsEmptyDespiteThePlaceholderAndTheStars() {
        XCTAssertEqual(CodexScreen.promptLine(in: CodexScreens.idle), .empty)
        XCTAssertEqual(CodexScreen.status(in: CodexScreens.idle), .init(modelTitle: "GPT-6 Astra", effortID: "low"))
        XCTAssertEqual(CodexScreen.isPlanMode(in: CodexScreens.idle), false)
    }

    func testDraftsAreReadWithTheirLines() {
        XCTAssertEqual(CodexScreen.promptLine(in: CodexScreens.composer("fix it")), .draft("fix it", isComplete: true))
        XCTAssertEqual(
            CodexScreen.promptLine(in: CodexScreens.composer("one\n\nthree")), .draft("one\n\nthree", isComplete: true)
        )
        XCTAssertEqual(
            CodexScreen.promptLine(in: CodexScreens.composer("max it", glyph: "»")), .draft("max it", isComplete: true),
            "Ultra seviyesinde işaret değişir"
        )
    }

    func testSoftWrappedWordsAreJoinedWithASpace() {
        let first = String(repeating: "word ", count: 19) + "x"   // 96 sütun; sıradaki kelime sığmaz
        let line = CodexScreen.promptLine(in: CodexScreens.composer(first + "\nwrapped here"))
        XCTAssertEqual(line, .draft(first + " wrapped here", isComplete: true))
    }

    func testChipsAndScrolledDraftsAreIncomplete() {
        for text in ["[Pasted Content 1400 chars]", "[Image #1] look", "row 22                    «↑»\nrow 23"] {
            guard case .draft(_, let isComplete) = CodexScreen.promptLine(in: CodexScreens.composer(text)) else {
                return XCTFail(text)
            }
            XCTAssertFalse(isComplete, text)
        }
    }

    /// Bu ekranlarda yazılan metin kaybolur ya da bir seçimi onaylardı.
    func testScreensThatHoldTheKeyboardBlockWriting() {
        let screens: [(String, TerminalScreen)] = [
            ("izin", CodexScreens.approval()), ("dar izin", CodexScreens.narrowApproval), ("dosya izni", CodexScreens.editApproval),
            ("soru", CodexScreens.question()), ("plan", CodexScreens.planMenu), ("izin seçici", CodexScreens.permissions),
            ("pencere", CodexScreens.fullAccessWarning), ("model", CodexScreens.models), ("effort", CodexScreens.efforts),
            ("geri sarma", CodexScreens.browsing), ("klasör onayı", CodexScreens.folderTrust),
            ("ipuçsuz menü", CodexScreens.serverSettings), ("resume", CodexScreens.resumePicker), ("yan sohbet", CodexScreens.sideChat),
            ("shell modu", CodexScreens.composer("ls", glyph: "!")),
            ("shell", TerminalScreenFixture.screen("me@mac demo % ‸")),
        ]
        for (name, screen) in screens { XCTAssertEqual(CodexScreen.promptLine(in: screen), .blocked, name) }
    }

    func testMentionPopupDoesNotHoldTheKeyboard() {
        XCTAssertEqual(CodexScreen.promptLine(in: CodexScreens.mentionPopup), .draft("use $demo", isComplete: true))
    }

    /// Kullanıcının numaralı listesi menü değildir: kutu zeminlidir.
    func testNumberedDraftIsNotAMenu() {
        XCTAssertEqual(CodexScreen.promptLine(in: CodexScreens.composer("1. foo\n2. bar")), .draft("1. foo\n2. bar", isComplete: true))
        XCTAssertNil(CodexScreen.menu(in: CodexScreens.composer("1. foo\n2. bar")))
    }

    func testUnstyledScreenIsUnknown() {
        XCTAssertEqual(CodexScreen.promptLine(in: TerminalScreen(lines: ["› hi"])), .unknown)
    }

    // MARK: - Menüler

    func testApprovalMenuKeepsLabelsWithoutShortcuts() throws {
        let menu = try XCTUnwrap(CodexScreen.menu(in: CodexScreens.approval()))
        XCTAssertEqual(menu.title, "Would you like to run the following command?")
        XCTAssertEqual(menu.context, "Environment: local\nReason: Create the marker file?\n$ touch demo.txt")
        XCTAssertEqual(menu.options.map(\.number), [1, 2, 3])
        XCTAssertEqual(menu.options.map(\.label), [
            "Yes, proceed", "Yes, and don't ask again for commands that start with `touch`",
            "No, and tell Codex what to do differently",
        ])
        XCTAssertEqual(CodexScreen.menu(in: CodexScreens.approval(hasRule: false))?.options.count, 2)
    }

    func testWrappedOptionStaysOneOption() {
        XCTAssertEqual(
            CodexScreen.menu(in: CodexScreens.narrowApproval)?.options.map(\.label)[1],
            "Yes, and don't ask again for commands that start with `touch demo.txt && echo ok > /tmp/demo- none`"
        )
    }

    /// Plan metnindeki numaralı liste seçenek sayılmaz.
    func testPlanMenuReadsOnlyItsOwnRows() throws {
        let menu = try XCTUnwrap(CodexScreen.planMenu(in: CodexScreens.planMenu))
        XCTAssertEqual(menu.options.map(\.label), [
            "Yes, implement this plan", "Yes, clear context and implement", "No, stay in Plan mode",
        ])
        XCTAssertEqual(menu.options[1].detail, "Fresh thread with this plan")
        XCTAssertNil(CodexScreen.planMenu(in: CodexScreens.approval()))
    }

    /// Pencere sohbetin üstündedir: satırların solunda sohbetin artığı kalır.
    func testMenuInsideAWindowIsReadFromItsOwnColumn() throws {
        let menu = try XCTUnwrap(CodexScreen.menu(in: CodexScreens.fullAccessWarning))
        XCTAssertEqual(menu.title, "Enable full access?")
        XCTAssertEqual(menu.options.map(\.label), ["Yes, continue anyway", "Cancel"])
        XCTAssertTrue(menu.context.contains("without your approval."))
    }

    func testQuestionScreen() throws {
        let question = try XCTUnwrap(CodexScreen.question(in: CodexScreens.question(2, of: 3, title: "Which name fits?")))
        XCTAssertEqual(question, .init(index: 2, total: 3, title: "Which name fits?", isTypingNote: false))
        XCTAssertEqual(CodexScreen.question(in: CodexScreens.question(typing: true))?.isTypingNote, true)
        XCTAssertNil(CodexScreen.question(in: CodexScreens.idle))
        XCTAssertTrue(CodexScreen.asksToSubmitUnanswered(CodexScreens.submitUnanswered))
        XCTAssertFalse(CodexScreen.asksToSubmitUnanswered(CodexScreens.question()))
    }

    // MARK: - Seçiciler

    func testPickersNameTheMarkedRow() {
        XCTAssertEqual(CodexScreen.picker(in: CodexScreens.permissions), .permissions)
        XCTAssertEqual(CodexScreen.markedLabel(in: CodexScreens.permissions), "Ask for approval")
        XCTAssertEqual(CodexScreen.picker(in: CodexScreens.models), .model)
        XCTAssertEqual(CodexScreen.markedLabel(in: CodexScreens.models), "GPT-5.6 Terra", "dokuzuncudan sonrası numarasız")
        XCTAssertEqual(CodexScreen.picker(in: CodexScreens.efforts), .effort)
        XCTAssertEqual(CodexScreen.markedLabel(in: CodexScreens.efforts), "Medium")
        XCTAssertTrue(CodexScreen.offersSessionOnly(CodexScreens.efforts))
        XCTAssertFalse(CodexScreen.offersSessionOnly(CodexScreens.models))
        XCTAssertNil(CodexScreen.picker(in: CodexScreens.idle))
        XCTAssertNil(CodexScreen.markedLabel(in: CodexScreens.idle))
    }

    func testModelNamesMatchAcrossSpellings() {
        XCTAssertTrue(CodexScreen.isSameName("GPT-6-Astra", "GPT-6 Astra"))
        XCTAssertFalse(CodexScreen.isSameName("GPT-6.1-Sol", "GPT-6 Sol"))
        XCTAssertEqual(CodexEffort.title("xhigh"), "Extra high")
        XCTAssertTrue(CodexEffort.isAdvanced("ultra"))
    }

    func testPlanModeIsReadFromTheFooter() {
        let screen = CodexScreens.composer("", footer: "\n\n  GPT-6 Astra medium · ~/demo\n  ← for agents      Plan mode (⇧tab to cycle)")
        XCTAssertEqual(CodexScreen.isPlanMode(in: screen), true)
        XCTAssertEqual(CodexScreen.status(in: screen)?.effortID, "medium")
        XCTAssertNil(CodexScreen.isPlanMode(in: CodexScreens.approval()), "kutu yokken bilinmez")
    }

    // MARK: - Geri sarma

    func testRewindScreens() {
        XCTAssertTrue(CodexScreen.isRewindArmed(CodexScreens.rewindArmed))
        XCTAssertFalse(CodexScreen.isRewindArmed(CodexScreens.idle))
        XCTAssertTrue(CodexScreen.isBrowsingPrompts(CodexScreens.browsing))
        XCTAssertEqual(CodexScreen.selectedPrompt(in: CodexScreens.browsing), "fix the parser\nwith a second line")
        XCTAssertNil(CodexScreen.selectedPrompt(in: CodexScreens.idle))
    }

    func testRejectedCommand() {
        XCTAssertTrue(CodexScreen.rejectedCommand(in: CodexScreens.rejected("/nope"), "/nope"))
        XCTAssertFalse(CodexScreen.rejectedCommand(in: CodexScreens.idle, "/nope"))
    }

    // MARK: - Claude

    func testClaudePromptIgnoresTheSuggestion() {
        XCTAssertEqual(ClaudePromptScreen.promptLine(in: ClaudeScreens.prompt("")), .empty)
        XCTAssertEqual(ClaudePromptScreen.promptLine(in: ClaudeScreens.suggestion), .empty)
        XCTAssertEqual(ClaudePromptScreen.promptLine(in: ClaudeScreens.prompt("half typed")), .draft("half typed", isComplete: true))
        XCTAssertEqual(
            ClaudePromptScreen.promptLine(in: ClaudeScreens.prompt("[Pasted text #1 +3 lines]")),
            .draft("[Pasted text #1 +3 lines]", isComplete: false)
        )
        XCTAssertEqual(ClaudePromptScreen.promptLine(in: TerminalScreen(lines: ["❯ hi"])), .unknown, "biçimsiz ekran")
    }

    /// Gerçek 2.1.358: normal durumların hiçbiri yazmayı engellemez.
    func testClaudePromptIsFoundInEveryNormalState() {
        let states: [(String, TerminalScreen, TerminalPromptLine)] = [
            ("çalışırken", ClaudeScreens.prompt("", mode: "⏵⏵ auto mode on · esc to interrupt"), .empty),
            ("plan modu", ClaudeScreens.prompt("", mode: "⏸ plan mode on (shift+tab to cycle) · ← for agents"), .empty),
            ("özel durum satırı", ClaudeScreens.prompt("hi", mode: "line one\n── two ❯ x\n  ⏸ manual mode on"), .draft("hi", isComplete: true)),
            ("kısayol yardımı", ClaudeScreens.prompt("", mode: "! for shell mode    esc twice to clear input"), .empty),
            ("oturum adı", ClaudeScreens.narrow(top: "─────── a long session name here ─"), .draft("some words", isComplete: true)),
            ("çok dar", ClaudeScreens.narrow(top: " a long session n… ─"), .draft("some words", isComplete: true)),
            ("taşan taslak", ClaudeScreens.tallDraft, .draft("row 35\nrow 36", isComplete: false)),
            ("komut menüsü", ClaudeScreens.commandMenu, .draft("/", isComplete: true)),
        ]
        for (name, screen, expected) in states {
            XCTAssertEqual(ClaudePromptScreen.promptLine(in: screen), expected, name)
            XCTAssertFalse(ClaudePromptScreen.showsDialog(screen), name)
        }
    }

    /// Yazılan Enter bu ekranlarda bir şeyi onaylar ya da mesajı yutardı.
    func testClaudeDialogsBlockWriting() {
        let screens: [(String, TerminalScreen)] = [
            ("klasör onayı", ClaudeScreens.folderTrust), ("izin", ClaudeScreens.permission()), ("model", ClaudeScreens.modelPicker),
            ("rewind", ClaudeScreens.rewindList), ("shell modu", ClaudeScreens.shellMode), ("oturum listesi", ClaudeScreens.sessionList),
        ]
        for (name, screen) in screens {
            XCTAssertEqual(ClaudePromptScreen.promptLine(in: screen), .blocked, name)
            XCTAssertTrue(ClaudePromptScreen.showsDialog(screen), name)
        }
        let starting = TerminalScreenFixture.screen("me@mac demo % claude‸")
        XCTAssertEqual(ClaudePromptScreen.promptLine(in: starting), .blocked)
        XCTAssertFalse(ClaudePromptScreen.showsDialog(starting), "açılış bir diyalog değildir")
    }

    func testOnlyOurTextIsRecognizedAsOurs() {
        let line = TerminalPromptLine.draft("fix it 👩‍💻 now", isComplete: true)
        XCTAssertTrue(line.holdsOnly("fix it 👩 now please"))
        XCTAssertFalse(line.holdsOnly("fix it"), "kullanıcı arkasına yazdı")
        XCTAssertTrue(TerminalPromptLine.draft("[Pasted text #1 +3 lines]", isComplete: false).holdsOnly("a\nb"))
        XCTAssertFalse(TerminalPromptLine.draft("[Pasted text #1 +3 lines]ls", isComplete: false).holdsOnly("a\nb"))
        XCTAssertTrue(TerminalPromptLine.unknown.holdsOnly("x"))
    }

    /// Açılış menüsünde rakam yalnız işareti taşır: kart seçenek sunmaz.
    func testOnlyKnownMenusAreAnswerable() throws {
        XCTAssertTrue(CodexScreen.isAnswerable(try XCTUnwrap(CodexScreen.menu(in: CodexScreens.planMenu))))
        XCTAssertTrue(CodexScreen.isAnswerable(try XCTUnwrap(CodexScreen.menu(in: CodexScreens.approval()))))
        XCTAssertFalse(CodexScreen.isAnswerable(try XCTUnwrap(CodexScreen.menu(in: CodexScreens.folderTrust))))
        XCTAssertTrue(CodexScreen.showsDialog(CodexScreens.folderTrust))
        XCTAssertFalse(CodexScreen.showsDialog(TerminalScreenFixture.screen("me@mac demo % ‸")))
    }

    func testLeftoverComparisonIgnoresWrapping() {
        let line = TerminalPromptLine.draft("one two\nthree", isComplete: true)
        XCTAssertTrue(line.holds("one  two three"))
        XCTAssertTrue(line.contains("two three"))
        XCTAssertFalse(line.holds("one"))
        XCTAssertFalse(TerminalPromptLine.empty.contains(""))
    }
}
