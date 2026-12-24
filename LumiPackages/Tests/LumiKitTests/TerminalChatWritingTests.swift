import XCTest
@testable import LumiKit

/// Karar 211: `@dosya` yazımı, önceki mesajlar ve cevaptaki linkler.
final class TerminalChatWritingTests: XCTestCase {
    // MARK: - @dosya

    func testMentionQueryIsTheWordAtTheCaret() {
        XCTAssertEqual(TerminalChatFileMention.query(in: "bak @src/a", caret: 10)?.text, "src/a")
        XCTAssertEqual(TerminalChatFileMention.query(in: "bak @src/a sonra", caret: 8)?.text, "src", "imlecin solu")
        XCTAssertEqual(TerminalChatFileMention.query(in: "@", caret: 1)?.text, "")
        XCTAssertNil(TerminalChatFileMention.query(in: "a@b.com", caret: 7))
        XCTAssertNil(TerminalChatFileMention.query(in: "@a ", caret: 3))
        XCTAssertNil(TerminalChatFileMention.query(in: "@a", caret: 0))
        XCTAssertNil(TerminalChatFileMention.query(in: "@a", caret: 99))
    }

    func testCompletionReplacesOnlyTheQueryAndPlacesTheCaretAfterIt() throws {
        let draft = "şuna bak: @per ve düzelt"
        let query = try XCTUnwrap(TerminalChatFileMention.query(in: draft, caret: 14))
        let result = TerminalChatFileMention.complete(query, with: "Kaynak/perm.txt", in: draft)
        XCTAssertEqual(result.draft, "şuna bak: @Kaynak/perm.txt  ve düzelt")
        XCTAssertEqual((result.draft as NSString).substring(to: result.caret), "şuna bak: @Kaynak/perm.txt ")
        XCTAssertEqual(TerminalChatFileMention.reference(to: "/x/a b.pdf"), "@\"/x/a b.pdf\"")
        XCTAssertEqual(TerminalChatFileMention.displayPath("/repo/a.txt", relativeTo: "/repo"), "a.txt")
        XCTAssertEqual(TerminalChatFileMention.displayPath("/repo2/a.txt", relativeTo: "/repo"), "/repo2/a.txt")
    }

    // MARK: - Önceki mesajlar

    func testHistoryListsUserPromptsNewestFirst() {
        func entry(_ id: String, _ author: TerminalChatEntry.Author, _ text: String, pending: Bool = false) -> TerminalChatEntry {
            TerminalChatEntry(id: id, author: author, text: text, timestamp: nil, isPending: pending)
        }
        let prompts = TerminalChatPromptHistory.prompts(in: [
            entry("1", .user, "bir"), entry("2", .assistant, "cevap"), entry("3", .user, "iki"), entry("4", .user, "iki"),
            entry("5", .user, "bekleyen", pending: true),
        ])
        XCTAssertEqual(prompts, ["iki", "bir"])
    }

    func testHistoryStepsOnlyFromAnEmptyOrUntouchedDraft() {
        let prompts = ["iki", "bir"]
        XCTAssertEqual(TerminalChatPromptHistory.older(than: nil, draft: "", in: prompts), 0)
        XCTAssertNil(TerminalChatPromptHistory.older(than: nil, draft: "yazdığım", in: prompts), "yazılan ezilmez")
        XCTAssertEqual(TerminalChatPromptHistory.older(than: 0, draft: "iki", in: prompts), 1)
        XCTAssertEqual(TerminalChatPromptHistory.older(than: 1, draft: "bir", in: prompts), 1, "en eskide kalır")
        XCTAssertNil(TerminalChatPromptHistory.older(than: 0, draft: "iki düzenlendi", in: prompts))
        XCTAssertEqual(TerminalChatPromptHistory.newer(than: 0, draft: "iki", in: prompts), -1)
        XCTAssertNil(TerminalChatPromptHistory.newer(than: nil, draft: "", in: prompts))
    }

    // MARK: - Linkler

    private func resolve(_ link: String) throws -> TerminalChatLinkTarget {
        TerminalChatLinkTarget.resolve(try XCTUnwrap(URL(string: link)), workingDirectory: "/repo", home: "/Users/x")
    }

    func testLinksResolveToFilesOrTheWeb() throws {
        XCTAssertEqual(try resolve("https://a.com/x#y"), .external(URL(string: "https://a.com/x#y")!))
        XCTAssertEqual(try resolve("mailto:a@b.com"), .external(URL(string: "mailto:a@b.com")!))
        XCTAssertEqual(try resolve("src/a.swift"), .file("/repo/src/a.swift"))
        XCTAssertEqual(try resolve("src/a.swift:42:7"), .file("/repo/src/a.swift"))
        XCTAssertEqual(try resolve("README.md:12"), .file("/repo/README.md"), "`README.md` şema değildir")
        XCTAssertEqual(try resolve("a.swift#L10-L20"), .file("/repo/a.swift"))
        XCTAssertEqual(try resolve("../diger/b%20c.txt"), .file("/diger/b c.txt"))
        XCTAssertEqual(try resolve("/tmp/x.png"), .file("/tmp/x.png"))
        XCTAssertEqual(try resolve("file:///tmp/x.png"), .file("/tmp/x.png"))
        XCTAssertEqual(try resolve("~/notes.txt"), .file("/Users/x/notes.txt"))
        XCTAssertEqual(try resolve("#bolum"), .invalid)
    }
}
