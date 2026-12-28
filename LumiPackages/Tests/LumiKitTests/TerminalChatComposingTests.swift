import XCTest
@testable import LumiKit

/// Karar 214: ↩ birleşimleri, alıntı biçimi ve chat ayarlarının aralıkları.
final class TerminalChatComposingTests: XCTestCase {
    private typealias Key = TerminalChatReturnKey

    // MARK: - ↩

    func testReturnKeysPerSendShortcut() {
        let plain = Key(), shift = Key(isShift: true), option = Key(isOption: true), command = Key(isCommand: true)
        XCTAssertEqual([plain, shift, option, command].map { $0.action(sendingWith: .enter) },
                       [.send, .newline, .newline, .alternate])
        XCTAssertEqual([plain, shift, option, command].map { $0.action(sendingWith: .commandEnter) },
                       [.newline, .newline, .newline, .send])
        XCTAssertEqual([plain, shift, option, command].map { $0.action(sendingWith: .shiftEnter) },
                       [.newline, .send, .newline, .alternate])
        XCTAssertEqual(Key(isCommand: true, isOption: true).action(sendingWith: .commandEnter), .alternate)
    }

    func testCommandShiftReturnAlwaysSteersTheHeadCard() {
        for shortcut in TerminalChatPreferences.SendShortcut.allCases {
            XCTAssertEqual(Key(isCommand: true, isShift: true).action(sendingWith: shortcut), .steerHead)
        }
    }

    func testHeldReturnNeverSends() {
        XCTAssertEqual(Key(isRepeat: true).action(sendingWith: .enter), .ignore)
        XCTAssertEqual(Key(isCommand: true, isRepeat: true).action(sendingWith: .enter), .ignore)
        XCTAssertEqual(Key(isShift: true, isRepeat: true).action(sendingWith: .enter), .newline)
    }

    // MARK: - Alıntı

    func testQuotedPrefixesEveryLine() {
        XCTAssertEqual(TerminalChatQuote.quoted("\nbir\n\niki\n"), "> bir\n>\n> iki")
    }

    func testExcerptDropsMarkdownAndNewlines() {
        let markdown = "## Başlık\n\n- **kalın** ve `kod`\n1. [bağ](https://x.y)\n```swift\nlet a = 1\n```"
        XCTAssertEqual(TerminalChatQuote.excerpt(markdown), "Başlık kalın ve kod bağ let a = 1")
        let long = TerminalChatQuote.excerpt(String(repeating: "a", count: 900))
        XCTAssertEqual(long.count, TerminalChatQuote.excerptLimit + 1)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func testReplyPrefix() {
        let theirs = TerminalChatReply(entryID: "a", isOwn: false, agentName: "Codex", excerpt: "tamam")
        XCTAssertEqual(
            TerminalChatQuote.message(" devam ", replyingTo: theirs),
            "> Replying to the earlier message from Codex:\n> tamam\n\ndevam"
        )
        let mine = TerminalChatReply(entryID: "b", isOwn: true, agentName: "Codex", excerpt: "şunu yap")
        XCTAssertEqual(TerminalChatQuote.message("", replyingTo: mine), "> Replying to my earlier message:\n> şunu yap")
    }

    // MARK: - Ayarlar

    func testPreferencesAreClampedToTheirRanges() {
        var preferences = TerminalChatPreferences()
        preferences.textSize = 100
        preferences.codeSize = 2
        preferences.lineHeight = 9
        let normalized = preferences.normalized()
        XCTAssertEqual(normalized.textSize, 28)
        XCTAssertEqual(normalized.codeSize, 10)
        XCTAssertEqual(normalized.lineHeight, 2.2)
        XCTAssertEqual(TerminalChatPreferences.normalizedLineHeight(.nan), 1.5)
        XCTAssertEqual(TerminalChatPreferences.lineHeightSteps, [1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.9, 2.0, 2.1, 2.2])
    }
}
