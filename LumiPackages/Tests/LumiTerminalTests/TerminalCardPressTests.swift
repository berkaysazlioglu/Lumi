import AppKit
import LumiKit
import XCTest
@testable import LumiTerminal

/// Karta basış kartı seçer — üstü chat'le kaplıyken de. Chat örtüsünün yüzeyleri
/// fareyi kendileri tüketir ve altındaki terminal first responder olamaz; kimlik
/// örtünün en üstündeki sensörden (`TerminalPressSensorView`) okunur.
@MainActor
final class TerminalCardPressTests: XCTestCase {
    private static let windowFrame = NSRect(x: 0, y: 0, width: 800, height: 400)
    private static let leftPoint = NSPoint(x: 100, y: 200)
    private static let rightPoint = NSPoint(x: 600, y: 200)

    private var monitor: TerminalEventMonitor!
    private var focusedViews: [NSView] = []
    private var pressedCards: [TerminalID] = []

    override func setUp() async throws {
        monitor = TerminalEventMonitor()
        focusedViews = []
        pressedCards = []
        monitor.start(
            onViewFocused: { [weak self] in self?.focusedViews.append($0) },
            onCardPressed: { [weak self] in self?.pressedCards.append($0) }
        )
    }

    override func tearDown() async throws {
        monitor.stop()
        monitor = nil
    }

    // MARK: - Düzenek

    private func makeTerminalView(frame: NSRect) -> DropAwareTerminalView {
        DropAwareTerminalView(frame: frame, font: .monospacedSystemFont(ofSize: 13, weight: .regular))
    }

    /// Solda ve sağda birer terminal (grid paritesi).
    private func makeWindow() -> (NSWindow, DropAwareTerminalView, DropAwareTerminalView) {
        let window = NSWindow(contentRect: Self.windowFrame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: Self.windowFrame)
        let left = makeTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let right = makeTerminalView(frame: NSRect(x: 400, y: 0, width: 400, height: 400))
        window.contentView?.addSubview(left)
        window.contentView?.addSubview(right)
        return (window, left, right)
    }

    /// Terminalin üstünü kaplayan chat örtüsünün sensörü.
    @discardableResult
    private func cover(_ terminal: NSView, in window: NSWindow, as id: TerminalID) -> TerminalPressSensorView {
        let sensor = TerminalPressSensorView(frame: terminal.frame)
        sensor.terminalID = id
        window.contentView?.addSubview(sensor)
        return sensor
    }

    /// Yayın bir runloop turu ertelenir (first responder dağıtımdan sonra değişir).
    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    // MARK: - Sensör

    func testSensorIsBlindOutsideTheProbe() {
        let (window, _, right) = makeWindow()
        cover(right, in: window, as: TerminalID())

        XCTAssertTrue(
            TerminalEventMonitor.terminalView(at: Self.rightPoint, in: window) === right, "tık altındaki görünüme gitmeli"
        )
        _ = TerminalPressSensorView.terminalID(at: Self.rightPoint, in: window)
        XCTAssertTrue(
            TerminalEventMonitor.terminalView(at: Self.rightPoint, in: window) === right, "yoklama bitince sensör yine kör"
        )
    }

    func testProbeFindsTheCardUnderThePointer() {
        let (window, _, right) = makeWindow()
        let id = TerminalID()
        cover(right, in: window, as: id)

        XCTAssertEqual(TerminalPressSensorView.terminalID(at: Self.rightPoint, in: window), id)
        XCTAssertNil(TerminalPressSensorView.terminalID(at: Self.leftPoint, in: window), "örtüsüz kartta sensör yok")
    }

    func testOverlayAboveTheCoverTakesThePress() {
        let (window, _, right) = makeWindow()
        cover(right, in: window, as: TerminalID())
        let overlay = NSView(frame: Self.windowFrame) // Settings / dosya görüntüleyici analogu
        window.contentView?.addSubview(overlay)

        monitor.notePress(at: Self.rightPoint, in: window, isPrimary: true)
        settle()

        XCTAssertEqual(pressedCards, [], "örtünün altındaki kart seçildi")
    }

    // MARK: - Sol basış

    func testPrimaryPressOnACoveredCardSelectsIt() {
        let (window, _, right) = makeWindow()
        let id = TerminalID()
        cover(right, in: window, as: id)

        monitor.notePress(at: Self.rightPoint, in: window, isPrimary: true)
        XCTAssertEqual(pressedCards, [], "yayın dağıtımdan sonradır")
        settle()

        XCTAssertEqual(pressedCards, [id])
        XCTAssertTrue(focusedViews.isEmpty)
    }

    /// Klavye başka kartın terminalinde kalmış olsa da basılan kart seçilir:
    /// SwiftUI yüzeyine tık first responder'ı değiştirmez.
    func testCoveredCardWinsOverAStaleFirstResponder() {
        let (window, left, right) = makeWindow()
        let id = TerminalID()
        cover(right, in: window, as: id)
        XCTAssertTrue(window.makeFirstResponder(left))

        monitor.notePress(at: Self.rightPoint, in: window, isPrimary: true)
        settle()

        XCTAssertEqual(pressedCards, [id])
        XCTAssertTrue(focusedViews.isEmpty, "eski kart yeniden seçildi")
    }

    /// Örtüsüz kartta kural değişmedi: basıştan sonra first responder olan terminal.
    func testPrimaryPressWithoutCoverFollowsTheFirstResponder() {
        let (window, left, _) = makeWindow()
        XCTAssertTrue(window.makeFirstResponder(left))

        monitor.notePress(at: Self.leftPoint, in: window, isPrimary: true)
        settle()

        XCTAssertEqual(focusedViews.count, 1)
        XCTAssertTrue(focusedViews.first === left)
        XCTAssertEqual(pressedCards, [])
    }

    // MARK: - Sağ basış

    func testSecondaryPressOnACoveredCardSelectsIt() {
        let (window, _, right) = makeWindow()
        let id = TerminalID()
        cover(right, in: window, as: id)

        monitor.notePress(at: Self.rightPoint, in: window, isPrimary: false)
        settle()

        XCTAssertEqual(pressedCards, [id])
    }

    /// Sağ tık first responder'ı değiştirmez: terminal imlecin altından bulunur.
    func testSecondaryPressSelectsTheTerminalUnderThePointer() {
        let (window, left, right) = makeWindow()
        XCTAssertTrue(window.makeFirstResponder(left))

        monitor.notePress(at: Self.rightPoint, in: window, isPrimary: false)
        settle()

        XCTAssertEqual(focusedViews.count, 1)
        XCTAssertTrue(focusedViews.first === right)
    }

    func testSecondaryPressOutsideAnyCardSelectsNothing() {
        let (window, left, right) = makeWindow()
        right.removeFromSuperview()
        XCTAssertTrue(window.makeFirstResponder(left))

        monitor.notePress(at: Self.rightPoint, in: window, isPrimary: false)
        settle()

        XCTAssertTrue(focusedViews.isEmpty, "klavyedeki terminal sağ tıkla yeniden seçildi")
        XCTAssertEqual(pressedCards, [])
    }

    // MARK: - Manager: yalnız kendi oturumu

    func testCardPressIsBroadcastOnlyForTheManagersOwnSession() async throws {
        let manager = TerminalSessionManager(eventMonitor: nil)
        defer { manager.killAll(); manager.shutdown() }
        var iterator = manager.events().makeAsyncIterator()
        let meta = try manager.spawn(repoPath: FileManager.default.temporaryDirectory.path, task: nil, command: nil)
        let stranger = TerminalID() // uzak hub terminali (karar 215): yerel oturumu yok

        manager.noteCardPressed(stranger)
        manager.noteCardPressed(meta.id)

        var seen: [TerminalEvent] = []
        while let event = await iterator.next() {
            seen.append(event)
            if event == .viewFocused(meta.id) { break }
            if seen.count > 32 { break }
        }
        XCTAssertEqual(seen.last, .viewFocused(meta.id), "görülenler: \(seen)")
        XCTAssertFalse(seen.contains(.viewFocused(stranger)), "yabancı kimlik yerel seçime sızdı")
    }
}
