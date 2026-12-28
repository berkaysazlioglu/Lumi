import AppKit
import LumiKit
import XCTest
@testable import LumiTerminal

/// Üstü chat'le kaplı karta odak istenince klavyenin nereye gittiği. Kart basışla
/// seçildiğinde tık çoğu zaman sohbetin bir alanına düşmüştür (mesaj kutusu, arama,
/// seçilen metin): klavye zaten oradadır ve sohbete devredilmez — devir odağı
/// mesaj kutusuna çekerdi.
@MainActor
final class TerminalCoveredKeyboardTests: XCTestCase {
    private final class FocusableView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private struct Stage {
        let registry: TerminalViewRegistry
        let window: NSWindow
        let id: TerminalID
        /// Sohbetin altında kalan terminal.
        let terminal: NSView
        let mouse: Mouse
    }

    /// Sol tuşun durumu: sentetik düzenekte donanımdan okunmaz.
    private final class Mouse {
        var isDown = false
        /// Registry'nin tuşu kaç kez sorduğu: yoklama sürüyor mu.
        var reads = 0
    }

    /// 400 pt genişliğinde pencerenin sol 50 pt'sinde, chat'le kaplı bir kart.
    private func makeStage() -> Stage {
        let registry = TerminalViewRegistry()
        let id = TerminalID()
        let terminal = FocusableView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        let window = NSWindow(contentRect: terminal.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 400, height: 50))
        let card = NSView(frame: terminal.frame)
        window.contentView?.addSubview(card)
        registry.register(view: terminal, for: id, onVisibilityChange: { _ in })
        registry.attachView(for: id, into: card)
        registry.setCovered(true, for: id)
        let mouse = Mouse()
        registry.isPrimaryMouseDown = {
            mouse.reads += 1
            return mouse.isDown
        }
        return Stage(registry: registry, window: window, id: id, terminal: terminal, mouse: mouse)
    }

    /// Sohbetin seçilebilir metni: basılınca AppKit'in salt okunur alan editörü
    /// odağı alır (`TerminalChatMessageTextClickTests` bu davranışı kilitler).
    private func addMessageText(selecting range: NSRange, isEditable: Bool = false, to window: NSWindow) -> NSTextView {
        let text = NSTextView(frame: NSRect(x: 5, y: 5, width: 40, height: 20))
        text.string = "Paragraph of the answer"
        text.isEditable = isEditable
        text.isSelectable = true
        window.contentView?.addSubview(text)
        XCTAssertTrue(window.makeFirstResponder(text))
        text.setSelectedRange(range)
        return text
    }

    private static let noSelection = NSRange(location: 4, length: 0)
    private static let word = NSRange(location: 0, length: 9)
    /// Bırakış yoklamasının birkaç turu.
    private static let afterRelease: Duration = .milliseconds(250)

    private func addField(at origin: NSPoint, to window: NSWindow) -> NSView {
        let field = FocusableView(frame: NSRect(origin: origin, size: NSSize(width: 20, height: 10)))
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        return field
    }

    func testKeyboardAlreadyInTheChatIsNotHandedOver() {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        let field = addField(at: NSPoint(x: 5, y: 5), to: stage.window)

        stage.registry.requestKeyboardFocus(for: stage.id)

        XCTAssertTrue(stage.window.firstResponder === field, "tıklanan alan odağı kaybetti")
        XCTAssertEqual(redirected, [], "klavye sohbetteyken mesaj kutusuna devredildi")
    }

    func testKeyboardInAnotherCardMovesToTheChat() {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        let field = addField(at: NSPoint(x: 200, y: 5), to: stage.window)

        stage.registry.requestKeyboardFocus(for: stage.id)

        XCTAssertFalse(stage.window.firstResponder === field, "önceki kart odakta kaldı")
        XCTAssertEqual(redirected, [stage.id])
    }

    /// Klavye sahipsizken (tık boşluğa ya da bir düğmeye düştü) sohbet alır.
    func testFreeKeyboardGoesToTheChat() {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }

        stage.registry.requestKeyboardFocus(for: stage.id)

        XCTAssertEqual(redirected, [stage.id])
    }

    // MARK: - Mesaj metnine basış

    /// Mesaj metnine tek tık kartı seçer ama klavyeyi salt okunur editörde
    /// bırakırdı: yazılan harfler düşerdi. Seçim yoksa klavye sohbete geçer.
    func testClickOnMessageTextHandsTheKeyboardToTheChat() {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        let text = addMessageText(selecting: Self.noSelection, to: stage.window)

        stage.registry.requestKeyboardFocus(for: stage.id)

        XCTAssertFalse(stage.window.firstResponder === text, "klavye salt okunur metinde kaldı")
        XCTAssertEqual(redirected, [stage.id])
    }

    /// Seçili metin klavyeyi tutar: ⌘C ve `Add to Chat` ona bakar.
    func testSelectedMessageTextKeepsTheKeyboard() {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        let text = addMessageText(selecting: Self.word, to: stage.window)

        stage.registry.requestKeyboardFocus(for: stage.id)

        XCTAssertTrue(stage.window.firstResponder === text, "seçim odağını kaybetti")
        XCTAssertEqual(redirected, [])
    }

    /// Yazılabilir alan (arama, yan soru) boşken de klavyeyi tutar.
    func testEditableFieldKeepsTheKeyboardWithoutASelection() {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        let field = addMessageText(selecting: Self.noSelection, isEditable: true, to: stage.window)

        stage.registry.requestKeyboardFocus(for: stage.id)

        XCTAssertTrue(stage.window.firstResponder === field)
        XCTAssertEqual(redirected, [])
    }

    /// Fare basılıyken karar ertelenir: sürükleme bir seçim bırakırsa klavye metinde kalır.
    func testDragThatSelectsKeepsTheKeyboardAfterTheRelease() async throws {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        let text = addMessageText(selecting: Self.noSelection, to: stage.window)
        stage.mouse.isDown = true

        stage.registry.requestKeyboardFocus(for: stage.id)
        XCTAssertTrue(stage.window.firstResponder === text, "basılı farede klavye metinden alındı")
        text.setSelectedRange(Self.word)
        stage.mouse.isDown = false
        try await Task.sleep(for: Self.afterRelease)

        XCTAssertTrue(stage.window.firstResponder === text, "sürüklenen seçim düştü")
        XCTAssertEqual(redirected, [])
    }

    /// Fare seçim oluşmadan bırakılırsa klavye sohbete geçer.
    func testReleaseWithoutASelectionHandsTheKeyboardToTheChat() async throws {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        let text = addMessageText(selecting: Self.noSelection, to: stage.window)
        stage.mouse.isDown = true

        stage.registry.requestKeyboardFocus(for: stage.id)
        try await Task.sleep(for: Self.afterRelease)
        XCTAssertEqual(redirected, [], "fare basılıyken klavye devredildi")
        stage.mouse.isDown = false
        try await Task.sleep(for: Self.afterRelease)

        XCTAssertFalse(stage.window.firstResponder === text)
        XCTAssertEqual(redirected, [stage.id])
    }

    // MARK: - Bırakış yoklamasının ömrü

    private func skipWithoutScreen() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere odağı güvenilir değil")
    }

    /// Mesaj metnine basılı farede `change` olur, sonra fare bırakılır. Klavyenin
    /// devredildiği terminalleri ve değişiklikten sonraki yoklama sayısını döndürür.
    private func handover(
        of stage: Stage, when change: (Stage) -> Void
    ) async throws -> (redirected: [TerminalID], polls: Int) {
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        _ = addMessageText(selecting: Self.noSelection, to: stage.window)
        stage.mouse.isDown = true
        stage.registry.requestKeyboardFocus(for: stage.id)
        try await Task.sleep(for: Self.afterRelease)
        XCTAssertGreaterThan(stage.mouse.reads, 1, "ön koşul: bırakış yoklanıyor")

        change(stage)
        let reads = stage.mouse.reads
        try await Task.sleep(for: Self.afterRelease)
        let polls = stage.mouse.reads - reads
        stage.mouse.isDown = false
        try await Task.sleep(for: Self.afterRelease)
        return (redirected, polls)
    }

    /// Fare basılıyken doğan terminal (⌘T) henüz pencerede değildir, odağı
    /// bekletilir. Bırakış klavyeyi eski sohbete vermez.
    func testRequestForATerminalWithoutAWindowEndsTheWatch() async throws {
        try skipWithoutScreen()
        let born = TerminalID()
        let result = try await handover(of: makeStage()) { stage in
            stage.registry.register(view: FocusableView(), for: born, onVisibilityChange: { _ in })
            stage.registry.requestKeyboardFocus(for: born)
        }
        XCTAssertEqual(result.redirected, [], "klavye eski sohbete devredildi")
        XCTAssertEqual(result.polls, 0)
    }

    func testCancelledFocusEndsTheWatch() async throws {
        try skipWithoutScreen()
        let result = try await handover(of: makeStage()) { $0.registry.cancelPendingKeyboardFocus() }
        XCTAssertEqual(result.redirected, [])
        XCTAssertEqual(result.polls, 0)
    }

    func testClosedTerminalEndsItsWatch() async throws {
        try skipWithoutScreen()
        let result = try await handover(of: makeStage()) { $0.registry.unregister($0.id) }
        XCTAssertEqual(result.redirected, [])
        XCTAssertEqual(result.polls, 0, "kapanan terminal yoklanmaya devam ediyor")
    }

    /// Chat kapanıp yeniden açılsa da önceki basışın devri geri gelmez.
    func testUncoveredTerminalEndsItsWatch() async throws {
        try skipWithoutScreen()
        let result = try await handover(of: makeStage()) { stage in
            stage.registry.setCovered(false, for: stage.id)
            stage.registry.setCovered(true, for: stage.id)
        }
        XCTAssertEqual(result.redirected, [])
        XCTAssertEqual(result.polls, 0)
    }

    /// Başka bir terminalin kapanması bu kartın beklediği bırakışı düşürmez.
    func testAnotherTerminalClosingKeepsTheWatch() async throws {
        try skipWithoutScreen()
        let stage = makeStage()
        let other = TerminalID()
        stage.registry.register(view: FocusableView(), for: other, onVisibilityChange: { _ in })
        let result = try await handover(of: stage) { $0.registry.unregister(other) }
        XCTAssertEqual(result.redirected, [stage.id])
    }

    /// Bırakışı hiç görülmeyen basış sonsuza dek yoklanmaz.
    func testWatchGivesUpWhenTheReleaseNeverComes() async throws {
        try skipWithoutScreen()
        let stage = makeStage()
        stage.registry.releaseTimeout = .milliseconds(50)
        let result = try await handover(of: stage) { _ in }
        XCTAssertEqual(result.polls, 0, "yoklama üst sınırı aştı")
        XCTAssertEqual(result.redirected, [])
    }

    // MARK: - Örtünün altındaki terminal

    /// Klavye sohbetin altındaki terminale düşmüşse (key-view döngüsü) tuşlar
    /// görünmeyen prompt'a yazılırdı: "klavye sohbette" sayılmaz, kurtarılır.
    func testCoveredTerminalHoldingTheKeyboardIsRescued() {
        let stage = makeStage()
        var redirected: [TerminalID] = []
        stage.registry.onCoveredFocusRequest = { redirected.append($0) }
        XCTAssertTrue(stage.window.makeFirstResponder(stage.terminal))

        stage.registry.requestKeyboardFocus(for: stage.id)

        XCTAssertFalse(stage.window.firstResponder === stage.terminal, "klavye görünmeyen terminalde kaldı")
        XCTAssertEqual(redirected, [stage.id])
    }
}
