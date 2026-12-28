import AppKit
import Foundation
import LumiKit
import SwiftTerm
import XCTest
@testable import LumiTerminal

/// Karar 214: chat görünümünün kapladığı terminal çizilmez ama yaşar — süreç,
/// baytlar, onay (ack) ve boyut etkilenmez; dönüşte ilk kare güncel ekrandır.
@MainActor
final class TerminalCoveredDisplayTests: XCTestCase {
    /// Ne zaman ve neresi için yeniden çizim istendiğini kaydeder.
    private final class SpyTerminalView: TerminalView {
        var invalidated: [NSRect] = []
        var drawCount = 0

        override func setNeedsDisplay(_ invalidRect: NSRect) {
            invalidated.append(invalidRect)
            super.setNeedsDisplay(invalidRect)
        }

        override func viewWillDraw() {
            drawCount += 1
            super.viewWillDraw()
        }
    }

    private struct SpyViewMaker: TerminalViewMaking {
        func makeView(frame: NSRect, font: NSFont) -> TerminalView { SpyTerminalView(frame: frame, font: font) }
    }

    private func makeSession(
        _ recorder: PTYRecorder = PTYRecorder(), viewMaker: any TerminalViewMaking = DropAwareTerminalViewMaker()
    ) throws -> TerminalSession {
        let session = try TerminalSession(
            repoPath: FileManager.default.temporaryDirectory.path, name: "covered-test", task: nil,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular),
            ptySpawner: RecordingPTYSpawner(executable: "/bin/cat", recorder: recorder), viewMaker: viewMaker
        )
        addTeardownBlock { @MainActor in session.terminate() }
        return session
    }

    private func host(_ session: TerminalSession) -> NSWindow {
        let frame = NSRect(x: 0, y: 0, width: 640, height: 320)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: frame)
        window.contentView = container
        session.terminalView.frame = frame
        container.addSubview(session.terminalView)
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        return window
    }

    private func screenText(_ session: TerminalSession) -> String {
        let terminal = session.terminalView.getTerminal()
        return (0..<terminal.rows)
            .compactMap { terminal.getLine(row: $0)?.translateToString(trimRight: true) }
            .joined(separator: "\n")
    }

    /// Terminalin buffer'dan baştan sona çizimi.
    private func pixels(_ session: TerminalSession) throws -> Data {
        let view = session.terminalView
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        return try XCTUnwrap(image.tiffRepresentation)
    }

    /// Renkli, kayan ve ekranı baştan boyayan bir TUI akışı.
    private func output(_ part: Int) -> Data {
        var text = part % 3 == 0 ? "\u{1B}[2J\u{1B}[H" : ""
        for line in 0..<12 {
            text += "\u{1B}[3\(line % 7 + 1)mpart \(part) line \(line)\u{1B}[0m \(String(repeating: "x", count: line * 3))\r\n"
        }
        return Data((text + "\u{1B}[\(part % 9 + 1);5Hhere").utf8)
    }

    /// Dönüşte görünen, hiç kapanmamış bir terminalin göstereceğiyle birebir aynıdır.
    func testReturningShowsExactlyWhatAnUncoveredTerminalShows() throws {
        let covered = try makeSession()
        let visible = try makeSession()
        for session in [covered, visible] {
            _ = host(session)
            session.setSurfaceState(.foreground, isFocused: false)
            session.injectFlushBatch(output(0))
        }

        for round in 1...4 {
            covered.setDisplaySuspended(true, reason: .covered)
            for part in 0..<5 {
                covered.injectFlushBatch(output(round * 5 + part))
                visible.injectFlushBatch(output(round * 5 + part))
            }
            covered.setDisplaySuspended(false, reason: .covered)

            XCTAssertEqual(screenText(covered), screenText(visible))
            XCTAssertEqual(try pixels(covered), try pixels(visible), "tur \(round)")
        }
    }

    /// Kapalıyken tek çizim istenmez; dönüşte, sohbet kalkmadan ÖNCE (aynı çağrıda)
    /// view'ın tamamı kirli işaretlenir — ilk karede bayat satır kalamaz.
    func testCoveredTerminalIsNotDrawnAndReturnsWithOneFullRedraw() throws {
        let session = try makeSession(viewMaker: SpyViewMaker())
        let window = host(session)
        let view = try XCTUnwrap(session.terminalView as? SpyTerminalView)
        session.setSurfaceState(.foreground, isFocused: false)
        session.injectFlushBatch(output(0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.displayIfNeeded()

        session.setDisplaySuspended(true, reason: .covered)
        view.invalidated = []
        let drawn = view.drawCount
        for part in 1...20 { session.injectFlushBatch(output(part)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(view.invalidated, [])
        XCTAssertEqual(view.drawCount, drawn)
        XCTAssertTrue(screenText(session).contains("part 20 line 1"), "ayrıştırma sürer")

        session.setDisplaySuspended(false, reason: .covered)
        XCTAssertTrue(view.invalidated.contains { $0.contains(view.bounds) })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertGreaterThan(view.drawCount, drawn)
    }

    /// İki neden birbirini ezmez: çizim ancak ikisi de kalkınca döner.
    func testDrawingReturnsOnlyWhenEveryReasonIsGone() throws {
        let session = try makeSession()
        session.setSurfaceState(.foreground, isFocused: false)

        session.setDisplaySuspended(true, reason: .covered)
        session.setDisplaySuspended(true, reason: .offscreen)
        session.setDisplaySuspended(false, reason: .covered)
        XCTAssertFalse(session.isRendering, "chat kapandı ama pencere örtülü")

        session.setDisplaySuspended(true, reason: .covered)
        session.setDisplaySuspended(false, reason: .offscreen)
        XCTAssertFalse(session.isRendering, "pencere döndü ama chat açık")

        session.setDisplaySuspended(false, reason: .covered)
        XCTAssertTrue(session.isRendering)
    }

    /// Geçiş sürece dokunmaz: aynı pid, aynı boyut, PTY'ye yazım / yeniden boyut yok.
    func testTogglingNeverTouchesTheProcess() async throws {
        let recorder = PTYRecorder()
        let session = try makeSession(recorder)
        _ = host(session)
        session.setSurfaceState(.foreground, isFocused: true)
        try await Task.sleep(for: .milliseconds(300))
        let pid = session.processID
        let size = session.terminalView.getTerminal().getDims()
        let writes = recorder.totalBytes
        let resizes = recorder.resizeCount

        for part in 0..<50 {
            session.setDisplaySuspended(part.isMultiple(of: 2), reason: .covered)
            session.injectFlushBatch(output(part))
        }
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(session.processID, pid)
        XCTAssertNotNil(pid)
        XCTAssertEqual(session.terminalView.getTerminal().getDims().cols, size.cols)
        XCTAssertEqual(session.terminalView.getTerminal().getDims().rows, size.rows)
        XCTAssertEqual(recorder.totalBytes, writes)
        XCTAssertEqual(recorder.resizeCount, resizes)
    }

    private final class FocusableView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    /// Örtülü terminale klavye verilmez: kısayolla o karta geçince tuşlar
    /// görünmeyen prompt'a değil üstündeki sohbete gider.
    func testCoveredTerminalNeverTakesTheKeyboard() {
        let registry = TerminalViewRegistry()
        let id = TerminalID()
        let view = FocusableView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let card = NSView(frame: view.frame)
        window.setContentSize(NSSize(width: 400, height: 50))
        window.contentView?.addSubview(card)
        registry.register(view: view, for: id, onVisibilityChange: { _ in })
        registry.attachView(for: id, into: card)
        var redirected: [TerminalID] = []
        registry.onCoveredFocusRequest = { redirected.append($0) }

        registry.requestKeyboardFocus(for: id)
        XCTAssertTrue(window.firstResponder === view)

        registry.setCovered(true, for: id)
        XCTAssertFalse(window.firstResponder === view, "chat açılınca bırakır")
        registry.requestKeyboardFocus(for: id)
        XCTAssertFalse(window.firstResponder === view)
        XCTAssertEqual(redirected, [id])

        // Üstündeki sohbetin yazı alanı odağı kaybetmez; başka kartınki kaybeder.
        let field = FocusableView(frame: NSRect(x: 5, y: 5, width: 20, height: 10))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        registry.requestKeyboardFocus(for: id)
        XCTAssertTrue(window.firstResponder === field)
        field.setFrameOrigin(NSPoint(x: 200, y: 5))
        registry.requestKeyboardFocus(for: id)
        XCTAssertFalse(window.firstResponder === field)
        redirected = [id]

        registry.setCovered(false, for: id)
        registry.requestKeyboardFocus(for: id)
        XCTAssertTrue(window.firstResponder === view, "chat kapanınca klavye terminaldedir")
        XCTAssertEqual(redirected, [id])
    }

    /// Kart yeniden kurulurken (grid ⇄ maximize) ekran durumu sıfırlanır, chat'in
    /// kapladığı bilgisi kalır.
    func testReattachingTheViewKeepsItCovered() {
        let registry = TerminalViewRegistry()
        let id = TerminalID()
        var onscreen: [Bool] = []
        var covered: [Bool] = []
        registry.register(
            view: NSView(), for: id, onVisibilityChange: { _ in },
            onOnscreenChange: { onscreen.append($0) }, onCoveredChange: { covered.append($0) }
        )

        registry.setCovered(true, for: id)
        registry.attachView(for: id, into: NSView())
        registry.attachView(for: id, into: NSView())

        XCTAssertEqual(onscreen, [true, true])
        XCTAssertEqual(covered, [true])
    }
}
