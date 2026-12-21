import AppKit
import Foundation
import LumiKit
import SwiftTerm
import XCTest
@testable import LumiTerminal

/// Karar 200: görüntülenmeyen terminal (gizli yüzey, örtülü pencere, kaydırma
/// dışındaki kart) yalnız parse edilir; ekran durumu tam kalır ve görünür
/// olunca tek tam çizimle yakalanır.
@MainActor
final class TerminalOffscreenFeedTests: XCTestCase {
    private func makeSession() throws -> TerminalSession {
        try TerminalSession(
            repoPath: FileManager.default.temporaryDirectory.path,
            name: "offscreen-test",
            task: nil,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular),
            ptySpawner: RecordingPTYSpawner(executable: "/bin/cat", recorder: PTYRecorder())
        )
    }

    private func screenText(_ session: TerminalSession) -> String {
        let terminal = session.terminalView.getTerminal()
        return (0 ..< terminal.rows)
            .compactMap { terminal.getLine(row: $0)?.translateToString(trimRight: true) }
            .joined(separator: "\n")
    }

    func testHiddenSessionStillParsesOutputIntoTheEmulator() throws {
        let session = try makeSession()
        defer { session.terminate() }
        XCTAssertFalse(session.isRendering, "spawn anında yüzey arka plandadır")

        session.injectFlushBatch(Data("hidden line\r\n\u{1B}[31mred\u{1B}[0m".utf8))

        XCTAssertTrue(screenText(session).contains("hidden line"))
        XCTAssertTrue(screenText(session).contains("red"))
        XCTAssertEqual(session.terminalView.getTerminal().buffer.y, 1, "imleç ikinci satıra indi")
    }

    func testOutputArrivingAcrossVisibilityChangesIsNeverLost() throws {
        let session = try makeSession()
        defer { session.terminate() }

        session.injectFlushBatch(Data("one ".utf8))
        session.setSurfaceState(.foreground, isFocused: true)
        XCTAssertTrue(session.isRendering)
        session.injectFlushBatch(Data("two ".utf8))
        session.setDisplaySuspended(true)
        XCTAssertFalse(session.isRendering, "örtülü pencere: yüzey görünür ama çizilmiyor")
        session.injectFlushBatch(Data("three ".utf8))
        session.setDisplaySuspended(false)
        session.injectFlushBatch(Data("four".utf8))

        XCTAssertTrue(screenText(session).contains("one two three four"))
    }

    /// Yüzey durumu (odak, okunmamış rozeti) ekran durumundan bağımsızdır.
    func testDisplaySuspensionDoesNotChangeSurfaceState() throws {
        let session = try makeSession()
        defer { session.terminate() }
        session.setSurfaceState(.foreground, isFocused: true)

        session.setDisplaySuspended(true)

        XCTAssertEqual(session.surfaceState, .foreground)
        XCTAssertTrue(session.isDisplaySuspended)
    }

    func testHiddenOutputDropsAStaleSelectionLikeAVisibleFeedWould() throws {
        let session = try makeSession()
        defer { session.terminate() }
        session.setSurfaceState(.foreground, isFocused: true)
        session.injectFlushBatch(Data("select me".utf8))
        session.terminalView.selectAll(nil)
        XCTAssertNotNil(session.terminalView.getSelection())

        session.setSurfaceState(.background, isFocused: false)
        session.injectFlushBatch(Data("\r\nmore output".utf8))

        XCTAssertNil(session.terminalView.getSelection(), "içerik seçimin altından kaydı")
    }
}
