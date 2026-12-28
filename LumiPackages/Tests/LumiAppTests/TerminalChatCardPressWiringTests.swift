import AppKit
import LumiKit
@testable import LumiState
@testable import LumiTerminal
import LumiTestSupport
@testable import LumiUI
import SwiftUI
import XCTest

/// Chat'le kaplı karta basışın uçtan uca zinciri, gerçek parçalarla: uygulama
/// monitörü fare olayını görür → sensörden kart okunur → manager `.viewFocused`
/// yayar → store kartı seçer → örtülü terminale istenen klavye sohbete gider.
/// Gerçek PTY oturumları, gerçek `NSEvent`. Sohbet görünümünün kendisi burada
/// kurulamaz (`ShellContext` ister; `TerminalChatCardSelectionTests` onu kilitler):
/// yerinde sensör, ya da sensörü taşıyan küçük bir SwiftUI yüzeyi durur.
@MainActor
final class TerminalChatCardPressWiringTests: XCTestCase {
    private static let cardSize = NSSize(width: 400, height: 300)

    private var manager: TerminalSessionManager!
    private var terminals: TerminalListStore!
    private var chat: TerminalChatStore!
    private var window: NSWindow!

    override func setUp() async throws {
        _ = NSApplication.shared
        manager = TerminalSessionManager() // gerçek olay monitörüyle
        terminals = TerminalListStore(service: manager, toasts: ToastStore(autoDismissAfter: 60))
        terminals.start()
        chat = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            screens: manager.viewRegistry
        )
        // `TerminalFeatureAssembly`'nin kurduğu iki köprü.
        let registry = manager.viewRegistry
        chat.onCoverageChange = { [weak registry] id, isCovered in registry?.setCovered(isCovered, for: id) }
        registry.onCoveredFocusRequest = { [weak chat] in chat?.takeKeyboard($0) }
        // Sol tuşun durumu donanımdan okunur; sentetik olay onu değiştirmez.
        registry.isPrimaryMouseDown = { false }
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.cardSize.width * 2, height: Self.cardSize.height),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
    }

    override func tearDown() async throws {
        terminals?.stop()
        manager?.killAll()
        manager?.shutdown()
        window = nil
    }

    // MARK: - Düzenek

    /// Terminali açar ve kartını pencerenin `column`'uncu yarısına bağlar.
    private func spawnCard(column: Int) async throws -> TerminalID {
        let meta = try manager.spawn(repoPath: FileManager.default.temporaryDirectory.path, task: nil, command: nil)
        let terminals = self.terminals!
        await waitUntil("terminal store'a ulaşmadı") { terminals.meta(for: meta.id) != nil }
        let card = NSView(frame: NSRect(origin: NSPoint(x: CGFloat(column) * Self.cardSize.width, y: 0), size: Self.cardSize))
        window.contentView?.addSubview(card)
        manager.viewRegistry.attachView(for: meta.id, into: card)
        // Host'un yaptığı: terminal kartının alanına oturur.
        manager.viewRegistry.view(for: meta.id)?.frame = card.bounds
        return meta.id
    }

    /// Kartın üstünü kaplayan sohbet: en üstte sensör.
    @discardableResult
    private func coverWithChat(_ id: TerminalID, column: Int) -> NSView {
        chat.toggle(id)
        let sensor = TerminalPressSensorView(
            frame: NSRect(origin: NSPoint(x: CGFloat(column) * Self.cardSize.width, y: 0), size: Self.cardSize)
        )
        sensor.terminalID = id
        window.contentView?.addSubview(sensor)
        return sensor
    }

    private func point(column: Int) -> NSPoint {
        NSPoint(x: (CGFloat(column) + 0.5) * Self.cardSize.width, y: Self.cardSize.height / 2)
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// Olay uygulamanın `sendEvent`'inden geçer: yerel monitörler orada çağrılır.
    /// Bırakış önceden kuyruktadır — basışı alan görünüm fareyi kendi döngüsünde izleyebilir.
    private func press(_ type: NSEvent.EventType, at point: NSPoint) throws {
        let release: NSEvent.EventType = type == .leftMouseDown ? .leftMouseUp : .rightMouseUp
        NSApp.postEvent(try event(release, at: point), atStart: false)
        NSApp.sendEvent(try event(type, at: point))
        NSApp.discardEvents(matching: NSEvent.EventTypeMask(rawValue: 1 << release.rawValue), before: nil)
    }

    // MARK: - Zincir

    func testPressOnACoveredCardSelectsItAndHandsTheKeyboardToItsChat() async throws {
        let a = try await spawnCard(column: 0)
        let b = try await spawnCard(column: 1)
        coverWithChat(b, column: 1)
        terminals.focus(a)
        let terminalA = try XCTUnwrap(manager.viewRegistry.view(for: a))
        XCTAssertTrue(window.firstResponder === terminalA, "klavye A'nın terminalinde")
        let requests = chat.composer(for: b).focusRequest

        try press(.leftMouseDown, at: point(column: 1))
        let terminals = self.terminals!
        await waitUntil("basılan kart seçilmedi") { terminals.activeTerminalID == b }

        XCTAssertFalse(window.firstResponder === terminalA, "klavye önceki kartta kaldı")
        XCTAssertEqual(chat.composer(for: b).focusRequest, requests + 1, "sohbet klavyeyi almadı")
    }

    /// Tık sohbetin bir alanına düştüyse klavye orada kalır: mesaj kutusu odağı geri çekmez.
    func testPressOnAFieldInsideTheChatKeepsTheKeyboardThere() async throws {
        let a = try await spawnCard(column: 0)
        let b = try await spawnCard(column: 1)
        let sensor = coverWithChat(b, column: 1)
        terminals.focus(a)
        // Sohbetin içindeki bir alan (arama, seçilen metin): sensörün altında durur.
        let field = NSTextView(frame: NSRect(x: Self.cardSize.width + 40, y: 40, width: 80, height: 20))
        window.contentView?.addSubview(field, positioned: .below, relativeTo: sensor)
        XCTAssertTrue(window.makeFirstResponder(field))
        let requests = chat.composer(for: b).focusRequest

        try press(.leftMouseDown, at: NSPoint(x: field.frame.midX, y: field.frame.midY))
        let terminals = self.terminals!
        await waitUntil("basılan kart seçilmedi") { terminals.activeTerminalID == b }

        XCTAssertTrue(window.firstResponder === field, "tıklanan alan odağı kaybetti")
        XCTAssertEqual(chat.composer(for: b).focusRequest, requests)
    }

    func testSecondaryPressSelectsBothKindsOfCard() async throws {
        let a = try await spawnCard(column: 0)
        let b = try await spawnCard(column: 1)
        coverWithChat(b, column: 1)
        let terminals = self.terminals!

        terminals.focus(a)
        try press(.rightMouseDown, at: point(column: 1))
        await waitUntil("sağ basış chat kartını seçmedi") { terminals.activeTerminalID == b }

        try press(.rightMouseDown, at: point(column: 0))
        await waitUntil("sağ basış terminal kartını seçmedi") { terminals.activeTerminalID == a }
    }

    /// Mesaj metnine tek tık salt okunur alan editörünü odağa alır
    /// (`TerminalChatMessageTextClickTests`). Kart seçilir ve klavye orada
    /// kalmaz: yazılan harfler düşerdi.
    func testClickOnMessageTextSelectsTheCardAndHandsTheKeyboardToItsChat() async throws {
        let a = try await spawnCard(column: 0)
        let b = try await spawnCard(column: 1)
        let sensor = coverWithChat(b, column: 1)
        terminals.focus(a)
        let text = NSTextView(frame: NSRect(x: Self.cardSize.width + 40, y: 120, width: 200, height: 40))
        text.string = "Paragraph of the answer"
        text.isEditable = false
        window.contentView?.addSubview(text, positioned: .below, relativeTo: sensor)
        XCTAssertTrue(window.makeFirstResponder(text)) // tıkın first responder'a etkisi
        let requests = chat.composer(for: b).focusRequest

        try press(.leftMouseDown, at: NSPoint(x: text.frame.midX, y: text.frame.midY))
        let (terminals, chat) = (self.terminals!, self.chat!)
        await waitUntil("basılan kart seçilmedi") { terminals.activeTerminalID == b }
        await waitUntil("sohbet klavyeyi almadı") { chat.composer(for: b).focusRequest == requests + 1 }

        XCTAssertFalse(window.firstResponder === text, "klavye salt okunur metinde kaldı")
    }

    // MARK: - SwiftUI yüzeyi

    private final class Taps {
        var count = 0
    }

    /// Sohbetin iki tür yüzeyi, en üstte gerçek sensörle: SwiftUI düğmesi ve
    /// seçilebilir metin. Kartın üst 120 pt'sini kaplar.
    private struct ChatSurface: View {
        static let rowHeight: CGFloat = 60
        let id: TerminalID
        let taps: Taps

        var body: some View {
            VStack(spacing: 0) {
                Button("Run") { taps.count += 1 }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, maxHeight: Self.rowHeight)
                    .background(Color.gray)
                Text("selectable words of an answer")
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: Self.rowHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay { TerminalChatPressSensor(terminalID: id) }
        }
    }

    /// B kartının üstünü SwiftUI yüzeyiyle kaplar; pencere ekrana gelir (SwiftUI
    /// yerleşimi ve hit-test'i için). Düğmenin ve metnin ortalarını döndürür.
    private func coverWithSwiftUI(_ id: TerminalID, taps: Taps) async throws -> (button: NSPoint, text: NSPoint) {
        chat.toggle(id)
        let frame = NSRect(origin: NSPoint(x: Self.cardSize.width, y: 0), size: Self.cardSize)
        let host = NSHostingView(rootView: ChatSurface(id: id, taps: taps))
        host.frame = frame
        window.contentView?.addSubview(host)
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor [window] in window?.close() }
        try await Task.sleep(for: .milliseconds(300))
        let row = ChatSurface.rowHeight
        return (NSPoint(x: frame.midX, y: frame.maxY - row / 2), NSPoint(x: frame.midX, y: frame.maxY - row * 1.5))
    }

    private func click(_ point: NSPoint) throws {
        NSApp.sendEvent(try event(.leftMouseDown, at: point))
        NSApp.sendEvent(try event(.leftMouseUp, at: point))
    }

    /// Seçilebilir metin fareyi kendi olay döngüsünde izler: bırakış önceden kuyruktadır.
    private func clickText(_ point: NSPoint, clickCount: Int = 1) throws {
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
            ))
        }
        NSApp.postEvent(try mouse(.leftMouseUp), atStart: false)
        NSApp.sendEvent(try mouse(.leftMouseDown))
        NSApp.discardEvents(matching: .leftMouseUp, before: nil)
    }

    /// Gerçek monitör her basışta sensörü yoklar; AYNI olay sonra SwiftUI
    /// düğmesine gider. Düğme işini görür ve kart seçilir.
    func testProbedPressStillReachesTheSwiftUIButton() async throws {
        let a = try await spawnCard(column: 0)
        let b = try await spawnCard(column: 1)
        let taps = Taps()
        let spots = try await coverWithSwiftUI(b, taps: taps)
        terminals.focus(a)

        try click(spots.button)
        let terminals = self.terminals!
        await waitUntil("basılan kart seçilmedi") { terminals.activeTerminalID == b }
        XCTAssertEqual(taps.count, 1, "yoklanan basış düğmeye ulaşmadı")

        try click(spots.button)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(taps.count, 2, "ikinci basış düğmeye ulaşmadı")
    }

    /// Tek tık klavyeyi mesaj kutusuna geçirir; çift tık yine kelimeyi seçer ve
    /// seçim klavyeyi tutar (⌘C, `Add to Chat`).
    func testSingleClickOnTextMovesTheKeyboardAndDoubleClickStillSelectsAWord() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere seçimi güvenilir değil")
        let a = try await spawnCard(column: 0)
        let b = try await spawnCard(column: 1)
        let spots = try await coverWithSwiftUI(b, taps: Taps())
        // Mesaj kutusunun yerinde: sohbet klavyeyi alınca odaklanan alan.
        let composer = NSTextView(frame: NSRect(x: Self.cardSize.width + 40, y: 20, width: 200, height: 24))
        window.contentView?.addSubview(composer)
        manager.viewRegistry.onCoveredFocusRequest = { [weak window, weak composer] _ in window?.makeFirstResponder(composer) }
        terminals.focus(a)
        let window = self.window!

        try clickText(spots.text)
        await waitUntil("tek tık klavyeyi mesaj kutusuna geçirmedi") { window.firstResponder === composer }

        try clickText(spots.text, clickCount: 2)
        await waitUntil("çift tık kelime seçmedi") { Self.selectedLength(in: window) > 0 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertGreaterThan(Self.selectedLength(in: window), 0, "seçim klavyeyi tutmadı")
    }

    // MARK: - Metindeki link görüntüleyiciyi açar

    @Observable
    final class ViewerModel {
        var isOpen = false
    }

    /// Seçilebilir metin, gerçek mesaj kutusu ve üstlerine açılan, klavyeyi
    /// devralan modal (dosya görüntüleyiciyle aynı bileşen).
    private struct LinkSurface: View {
        static let rowHeight: CGFloat = 60
        let id: TerminalID
        let composer: TerminalChatComposer
        let viewer: ViewerModel

        var body: some View {
            ZStack {
                VStack(spacing: 0) {
                    Text("selectable words of an answer")
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, maxHeight: Self.rowHeight)
                    Spacer()
                    ComposerTextView(
                        text: .constant(""), font: .systemFont(ofSize: NSFont.systemFontSize), maxLines: 1,
                        focusRequest: composer.focusRequest, focusesWhenShown: false, onSubmit: {}, onEscape: { false }
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
                .overlay { TerminalChatPressSensor(terminalID: id) }
                if viewer.isOpen {
                    ModalOverlay(onDismiss: { viewer.isOpen = false }, capturesKeyboard: true) { Text("Viewer") }
                }
            }
        }
    }

    /// Metindeki dosya linkine tık: basış kartı seçer, bırakış görüntüleyiciyi
    /// açar. Dosya devirden önce de sonra da okunmuş olabilir (`opensBeforeHandover`).
    private func clickLink(opensBeforeHandover: Bool) async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere odağı güvenilir değil")
        let a = try await spawnCard(column: 0)
        let b = try await spawnCard(column: 1)
        chat.toggle(b)
        let viewer = ViewerModel()
        let host = NSHostingView(rootView: LinkSurface(id: b, composer: chat.composer(for: b), viewer: viewer))
        host.frame = NSRect(origin: NSPoint(x: Self.cardSize.width, y: 0), size: Self.cardSize)
        window.contentView?.addSubview(host)
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor [window] in window?.close() }
        try await Task.sleep(for: .milliseconds(300))
        terminals.focus(a)
        var isMouseDown = true
        manager.viewRegistry.isPrimaryMouseDown = { isMouseDown }
        let (window, terminals) = (self.window!, self.terminals!)

        try clickText(NSPoint(x: host.frame.midX, y: host.frame.maxY - LinkSurface.rowHeight / 2))
        await waitUntil("basılan kart seçilmedi") { terminals.activeTerminalID == b }
        if opensBeforeHandover {
            viewer.isOpen = true
            try await Task.sleep(for: .milliseconds(200))
            isMouseDown = false
        } else {
            isMouseDown = false
            await waitUntil("klavye mesaj kutusuna geçmedi") { window.firstResponder is ComposerNSTextView }
            viewer.isOpen = true
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(window.firstResponder is ModalKeyboardSink.SinkView, "klavye görüntüleyicide değil: \(String(describing: window.firstResponder))")

        viewer.isOpen = false
        await waitUntil("görüntüleyici kapanınca klavye mesaj kutusuna gelmedi") { window.firstResponder is ComposerNSTextView }
    }

    func testViewerOpenedBeforeTheHandoverKeepsTheKeyboard() async throws {
        try await clickLink(opensBeforeHandover: true)
    }

    func testViewerOpenedAfterTheHandoverTakesTheKeyboard() async throws {
        try await clickLink(opensBeforeHandover: false)
    }

    // MARK: - Yardımcılar

    /// İlk yanıtlayıcı salt okunur bir metin editörüyse seçiminin boyu.
    private static func selectedLength(in window: NSWindow) -> Int {
        guard let editor = window.firstResponder as? NSTextView, !editor.isEditable else { return 0 }
        return editor.selectedRange().length
    }
}
