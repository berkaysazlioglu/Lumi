import AppKit
import Observation
import SwiftUI
import XCTest
@testable import LumiUI

/// Mesaj kutusu klavyeyi ne zaman ALMAZ. Odak isteği bir tur sonra oturur
/// (`ComposerScrollView.focusSoon`); o arada üstünü bir modal kaplamış ya da
/// kullanıcı bir metne basmış olabilir. Modalın altındaki kutuya oturan klavye
/// görünmeyen taslağa yazar, ↩ onu ajana yollar.
@MainActor
final class ComposerKeyboardGateTests: XCTestCase {
    private static let size = NSSize(width: 480, height: 320)

    @Observable
    final class Model {
        /// İki kartın mesaj kutusu, sohbetlerin sırasıyla.
        var focusRequests = [0, 0]
        var isViewerOpen = false
        var isSettingsOpen = false
    }

    /// Altta mesaj kutuları; üstte klavyeyi devralan modallar (dosya
    /// görüntüleyici ve Settings ile aynı bileşen).
    private struct Surface: View {
        let model: Model

        var body: some View {
            ZStack {
                HStack {
                    composer(0)
                    composer(1)
                }
                if model.isViewerOpen {
                    ModalOverlay(onDismiss: { model.isViewerOpen = false }, capturesKeyboard: true) { Text("Viewer").padding() }
                }
                if model.isSettingsOpen {
                    ModalOverlay(onDismiss: { model.isSettingsOpen = false }, capturesKeyboard: true) { Text("Settings").padding() }
                }
            }
        }

        private func composer(_ index: Int) -> some View {
            ComposerTextView(
                text: .constant(""), font: .systemFont(ofSize: NSFont.systemFontSize), maxLines: 4,
                focusRequest: model.focusRequests[index], focusesWhenShown: false, onSubmit: {}, onEscape: { false }
            )
            .padding()
        }
    }

    private var model: Model!
    private var window: NSWindow!

    override func setUp() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere odağı güvenilir değil")
        _ = NSApplication.shared
        model = Model()
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: Self.size), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Surface(model: model).frame(width: Self.size.width, height: Self.size.height))
        window.orderFrontRegardless()
        settle(0.3)
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        model = nil
    }

    private func settle(_ interval: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func composers() -> [ComposerScrollView] {
        func find(_ view: NSView) -> [ComposerScrollView] {
            (view as? ComposerScrollView).map { [$0] } ?? view.subviews.flatMap(find)
        }
        let found = window.contentView.map(find) ?? []
        return found.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    private var composerHasKeyboard: Bool { window.firstResponder is ComposerNSTextView }
    private var modalHasKeyboard: Bool { window.firstResponder is ModalKeyboardSink.SinkView }

    private func assertComposerHasKeyboard(_ index: Int, _ message: String = "", line: UInt = #line) {
        XCTAssertTrue(window.firstResponder === composers()[index].textView, message, line: line)
    }

    /// Mesaj metnine basışın izi: salt okunur alan editörü ilk yanıtlayıcı olur
    /// (`TerminalChatMessageTextClickTests` bu davranışı kilitler).
    private func pressMessageText(selecting range: NSRange = NSRange(location: 4, length: 0)) -> NSTextView {
        let text = NSTextView(frame: NSRect(x: 20, y: 200, width: 200, height: 40))
        text.string = "Paragraph of the answer"
        text.isEditable = false
        text.isFieldEditor = true
        window.contentView?.addSubview(text)
        XCTAssertTrue(window.makeFirstResponder(text))
        text.setSelectedRange(range)
        return text
    }

    // MARK: - Modalın altındaki mesaj kutusu

    func testFocusRequestReachesTheComposer() {
        model.focusRequests[0] += 1
        settle()
        assertComposerHasKeyboard(0)
    }

    func testComposerUnderAnOpenModalDoesNotTakeTheKeyboard() {
        model.isViewerOpen = true
        settle()
        XCTAssertTrue(modalHasKeyboard, "ön koşul: modal klavyeyi devraldı")

        model.focusRequests[0] += 1
        settle()

        XCTAssertTrue(modalHasKeyboard, "klavye modalın altına geçti")
    }

    /// İstek ile modal aynı turda: odak bir tur sonra oturacakken modal açılmıştır.
    func testModalOpeningWithTheRequestWinsTheKeyboard() {
        model.focusRequests[0] += 1
        model.isViewerOpen = true
        settle()

        XCTAssertFalse(composerHasKeyboard, "klavye modalın altındaki mesaj kutusuna geçti")
    }

    /// Metindeki dosya linkine tık: basış salt okunur editörü odağa alır, bırakış
    /// görüntüleyiciyi açar (modal alan editörüne dokunmaz), sonra registry
    /// klavyeyi bırakıp sohbete devreder. Görüntüleyici açıkken klavye modalındır;
    /// kapanınca devredildiği mesaj kutusuna gelir.
    func testHandoverAfterALinkOpenedTheViewerWaitsForItToClose() {
        _ = pressMessageText()
        model.isViewerOpen = true
        settle()

        window.makeFirstResponder(nil)
        model.focusRequests[0] += 1
        settle()
        XCTAssertFalse(composerHasKeyboard, "klavye görüntüleyicinin altındaki mesaj kutusuna geçti")
        XCTAssertTrue(modalHasKeyboard, "boşa düşen klavyeyi modal almadı")

        model.isViewerOpen = false
        settle()
        assertComposerHasKeyboard(0, "görüntüleyici kapanınca klavye mesaj kutusuna gelmedi")
    }

    func testKeyboardReturnsToTheComposerWhenTheModalCloses() {
        model.focusRequests[0] += 1
        settle()
        model.isViewerOpen = true
        settle()
        XCTAssertTrue(modalHasKeyboard)

        model.isViewerOpen = false
        settle()
        assertComposerHasKeyboard(0, "modal kapanınca klavye mesaj kutusuna dönmedi")
    }

    /// Modal açıkken başka kart seçildi (kısayol, bildirim): modal kapanınca
    /// klavye önceki karta değil seçilene gider.
    func testKeyboardReturnsToTheCardSelectedUnderTheModal() {
        model.focusRequests[0] += 1
        settle()
        model.isViewerOpen = true
        settle()

        model.focusRequests[1] += 1
        settle()
        XCTAssertTrue(modalHasKeyboard, "klavye modalın altına geçti")

        model.isViewerOpen = false
        settle()
        assertComposerHasKeyboard(1, "klavye seçili olmayan kartın kutusuna döndü")
    }

    /// Görüntüleyicinin üstünde Settings: üstteki kapanınca klavye alttaki modalındır.
    func testClosingTheUpperOfTwoModalsKeepsTheKeyboardInTheLower() {
        model.isViewerOpen = true
        settle()
        model.isSettingsOpen = true
        settle()
        model.focusRequests[0] += 1
        settle()

        model.isSettingsOpen = false
        settle()
        XCTAssertTrue(modalHasKeyboard, "alttaki modal açıkken klavye mesaj kutusuna geçti")

        model.isViewerOpen = false
        settle()
        assertComposerHasKeyboard(0)
    }

    /// Tab, pencerenin odak halkasında modalın altındaki kutuya geçmez.
    func testTabUnderAnOpenModalDoesNotReachTheComposer() throws {
        model.isViewerOpen = true
        settle()
        for _ in 0..<3 {
            window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                isARepeat: false, keyCode: 48
            )))
            settle(0.05)
            XCTAssertFalse(composerHasKeyboard, "Tab klavyeyi modalın altına geçirdi")
        }
    }

    // MARK: - İstekten sonra basılan metin

    /// Çift tıkın ikinci basışı bekleyen odak isteğinin önüne düşerse seçim korunur.
    func testPendingRequestYieldsToTextPressedAfterIt() {
        composers()[0].focusSoon()
        let text = pressMessageText(selecting: NSRange(location: 0, length: 9))
        settle()

        XCTAssertTrue(window.firstResponder === text, "seçim düştü")
    }

    /// Seçim dururken gelen istek kazanır (`Add to Chat` mesaj kutusuna geçirir).
    func testRequestMadeOverAnExistingSelectionWins() {
        _ = pressMessageText(selecting: NSRange(location: 0, length: 9))
        model.focusRequests[0] += 1
        settle()

        assertComposerHasKeyboard(0)
    }

    // MARK: - Karar kartı

    /// Karar kartı boştaki klavyeyi alır; modal açıkken almaz — rakam görünmeyen
    /// bir izni verirdi.
    func testDecisionCardUnderAnOpenModalDoesNotTakeTheFreeKeyboard() {
        model.isViewerOpen = true
        settle()
        window.makeFirstResponder(nil)
        let card = TerminalChatPromptKeys.KeyView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        card.update(isActive: true, focusRequest: 0, handover: 0)
        window.contentView?.addSubview(card)
        settle()
        XCTAssertFalse(window.firstResponder === card, "klavye modalın altındaki karar kartına geçti")

        model.isViewerOpen = false
        settle()
        XCTAssertTrue(window.firstResponder === card, "modal kapanınca klavye karta gelmedi")
    }
}
