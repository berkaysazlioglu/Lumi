import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Karar 211: chat görünümünün kabuk eylemleri (kod seçimi, linkler) ve
/// mesaj kutusunun imleç / dosya davranışı.
@MainActor
final class TerminalChatShellActionsTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var directory: URL!

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("chat-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("src"), withIntermediateDirectories: true)
        try Data("let a = 1".utf8).write(to: directory.appendingPathComponent("src/a.swift"))
        addTeardownBlock { [directory] in try? FileManager.default.removeItem(at: directory!) }
    }

    private func spawnClaude() -> TerminalMeta {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid", provider: .claude
        )
        fixture.context.terminals.apply(.spawned(meta))
        return meta
    }

    /// Referans chat açıkken composer'a, kapalıyken terminale gider.
    func testPastedImageReferenceGoesWhereTheUserIsWriting() {
        let meta = spawnClaude()
        let image = ClaudePastedImage(number: 3, path: "/tmp/3.png")
        fixture.context.mentionPastedImage(image, in: meta)
        XCTAssertEqual(fixture.terminalService.writtenTexts.count, 1)

        fixture.context.terminalChat.toggle(meta.id)
        fixture.context.mentionPastedImage(image, in: meta)
        XCTAssertEqual(fixture.terminalService.writtenTexts.count, 1, "görünmeyen prompt'a yapıştırılmaz")
        XCTAssertEqual(fixture.context.terminalChat.composer(for: meta.id).draft, image.reference + " ")
    }

    func testChatLinksOpenWhereTheyBelong() async throws {
        let shell = fixture.context
        shell.openChatLink(try XCTUnwrap(URL(string: "https://example.com")), workingDirectory: directory.path)
        XCTAssertEqual(fixture.recorder.openedURLs.map(\.absoluteString), ["https://example.com"])

        shell.openChatLink(try XCTUnwrap(URL(string: "src")), workingDirectory: directory.path)
        XCTAssertEqual(fixture.recorder.revealedPaths, [directory.path + "/src"], "klasör Finder'da")

        shell.openChatLink(try XCTUnwrap(URL(string: "yok.txt")), workingDirectory: directory.path)
        XCTAssertEqual(shell.toasts.toasts.last?.message, directory.path + "/yok.txt")

        shell.openChatLink(try XCTUnwrap(URL(string: "src/a.swift:1")), workingDirectory: directory.path)
        for _ in 0..<50 where shell.fileViewer.filePath.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(shell.fileViewer.filePath, "src/a.swift")
        XCTAssertEqual(shell.fileViewer.repoPath, directory.path)
    }

    // MARK: - Mesaj kutusu

    private func textView(in view: NSView) -> ComposerNSTextView? {
        if let found = view as? ComposerNSTextView { return found }
        return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    func testCaretIsReportedAndPlacedWhereTheCompletionEnds() throws {
        let composer = TerminalChatComposer()
        composer.setDraft("@per ve devam", caret: 4)
        let host = NSHostingView(rootView: ComposerHost(composer: composer))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        addTeardownBlock { @MainActor in window.close() }
        host.layoutSubtreeIfNeeded()
        let field = try XCTUnwrap(textView(in: host))

        composer.setDraft("@perm.txt  ve devam", caret: 10)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(field.string, "@perm.txt  ve devam")
        XCTAssertEqual(field.selectedRange().location, 10)
        XCTAssertNil(composer.requestedCaret, "uygulanan istek tüketilir")

        field.setSelectedRange(NSRange(location: 2, length: 0))
        XCTAssertEqual(composer.caret, 2)
    }

    private struct ComposerHost: View {
        let composer: TerminalChatComposer

        var body: some View {
            ComposerTextView(
                text: Binding(get: { composer.draft }, set: { composer.draft = $0 }),
                font: .systemFont(ofSize: 13), maxLines: 5, focusesWhenShown: false, onSubmit: {}, onEscape: { false },
                onCaret: { composer.caretMoved(to: $0) }, requestedCaret: composer.requestedCaret,
                onCaretApplied: { composer.caretApplied() }
            )
        }
    }
}
