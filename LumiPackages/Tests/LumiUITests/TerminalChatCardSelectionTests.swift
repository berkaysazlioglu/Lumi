import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Chat görünümündeki karta basış kartı seçer — basış sohbetin hangi yüzeyine
/// düşerse düşsün. Gerçek pencere, gerçek `TerminalChatView`, gerçek fare olayı.
///
/// Üretimde basışı `TerminalEventMonitor` okur ve `TerminalSessionManager`
/// `.viewFocused` olarak yayar (`TerminalCardPressTests`). LumiUI o modülü
/// görmez; aynı iki adımı `TerminalChatPressProbe` kurar: basışta sensörü yokla,
/// seçimi terminal olayı olarak store'a ver.
@MainActor
final class TerminalChatCardSelectionTests: XCTestCase {
    private static let cardWidth: CGFloat = 620
    private static let height: CGFloat = 700

    private var fixture: ShellContextFixture!
    private var pressProbe: TerminalChatPressProbe?
    private var shell: ShellContext { fixture.context }
    private var store: TerminalChatStore { fixture.context.terminalChat }

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = await ShellContextFixture.make()
        pressProbe = TerminalChatPressProbe(terminals: fixture.context.terminals)
    }

    override func tearDown() async throws {
        pressProbe?.stop()
        pressProbe = nil
        fixture?.stop()
        fixture = nil
    }

    // MARK: - Düzenek

    private func conversation(_ turns: Int = 2) -> [TerminalChatEntry] {
        let sentence = String(repeating: "the quick brown fox jumps over the lazy dog ", count: 6)
        return (0..<turns).flatMap { turn in
            [
                TerminalChatEntry(id: "u\(turn)", author: .user, text: "question \(turn)", timestamp: nil, turnID: "u\(turn)"),
                TerminalChatEntry(
                    id: "a\(turn)", author: .assistant, text: "Paragraph: \(sentence)", timestamp: nil, turnID: "u\(turn)"
                ),
            ]
        }
    }

    /// Kimliği olmayan Codex: transkript izlenmez, satırlar testindir.
    private func openChat(_ entries: [TerminalChatEntry]) -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), provider: .codex)
        shell.terminals.apply(.spawned(meta))
        var session = TerminalChatStore.Session()
        session.isOpen = true
        session.isLoaded = true
        session.rawEntries = entries
        session.entries = entries
        session.window = TerminalChatStore.tailWindow(entries)
        store.sessions[meta.id] = session
        return meta
    }

    private struct Stage {
        let window: NSWindow
        let host: NSView
    }

    private func stage<Content: View>(width: CGFloat, @ViewBuilder _ content: () -> Content) -> Stage {
        let size = NSSize(width: width, height: Self.height)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 40, y: 60), size: size), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: content().frame(width: width, height: Self.height).environment(\.shell, shell))
        window.contentView = host
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        settle(0.3)
        return Stage(window: window, host: host)
    }

    /// Solda A, sağda B: iki chat kartı yan yana (grid paritesi).
    private func twoCards(_ a: TerminalMeta, _ b: TerminalMeta) -> Stage {
        stage(width: Self.cardWidth * 2) {
            HStack(spacing: 0) {
                TerminalChatView(meta: a, store: store)
                TerminalChatView(meta: b, store: store)
            }
        }
    }

    private func settle(_ interval: TimeInterval = 0.15) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// Sağdaki kartın (B) içindeki görünümün ortası, pencere koordinatında.
    private func centerInRightCard<View: NSView>(_ type: View.Type, in stage: Stage) throws -> NSPoint {
        let frames = views(type, in: stage.host).map { $0.convert($0.bounds, to: nil) }
        let frame = try XCTUnwrap(frames.first { $0.midX > Self.cardWidth }, "\(type) sağ kartta yok")
        return NSPoint(x: frame.midX, y: frame.midY)
    }

    /// SwiftUI'ın çizdiği düz yüzey: bir metin alanı ya da seçilebilir metin değil.
    private static func isPlainSurface(_ hit: NSView?) -> Bool {
        hit != nil && !(hit is NSTextField) && !(hit is NSText)
    }

    /// Sağdaki kartın listesinde, hit-test'i koşulu sağlayan ilk nokta. Bulunamazsa
    /// test KALIR: düzen değişince kilit sessizce atlanmasın.
    private func pointInRightCard(
        _ stage: Stage, where matches: (NSView?) -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) throws -> NSPoint {
        let ys = stride(from: Self.height - 40, through: 260, by: -10)
        let xs = stride(from: Self.cardWidth + 30, through: Self.cardWidth * 2 - 60, by: 10)
        let points = ys.flatMap { y in xs.map { NSPoint(x: $0, y: y) } }
        return try XCTUnwrap(
            points.first { matches(stage.host.hitTest($0)) }, "aranan yüzey bu düzende bulunamadı", file: file, line: line
        )
    }

    private func event(_ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    private func mask(_ type: NSEvent.EventType) -> NSEvent.EventTypeMask {
        NSEvent.EventTypeMask(rawValue: 1 << type.rawValue)
    }

    /// Bas-bırak, uygulamanın kuyruğundan. Bırakış önceden kuyruğa konur: metin
    /// seçimi ve tutamaç fareyi kendi olay döngülerinde izler.
    private func press(_ point: NSPoint, in window: NSWindow, secondary: Bool = false) throws {
        let (down, up): (NSEvent.EventType, NSEvent.EventType) = secondary
            ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        NSApp.postEvent(try event(up, point, in: window), atStart: false)
        NSApp.postEvent(try event(down, point, in: window), atStart: true)
        NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(matching: mask(down), until: Date().addingTimeInterval(1), inMode: .default, dequeue: true)))
        if let pending = NSApp.nextEvent(matching: mask(up), until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(pending)
        }
        settle()
    }

    private var active: TerminalID? { shell.terminals.activeTerminalID }

    // MARK: - Her yüzey kartı seçer

    func testPressOnTheListBackgroundSelectsTheCard() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let stage = twoCards(a, b)
        shell.terminals.focus(a.id)

        try press(try pointInRightCard(stage, where: Self.isPlainSurface), in: stage.window)

        XCTAssertEqual(active, b.id)
    }

    /// Seçilebilir metin fareyi kendi AppKit alanında tüketir; SwiftUI jesti görmezdi.
    func testPressOnMessageTextSelectsTheCard() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let stage = twoCards(a, b)
        shell.terminals.focus(a.id)

        try press(try pointInRightCard(stage) { $0 is NSTextField }, in: stage.window)

        XCTAssertEqual(active, b.id)
    }

    /// Mesaj kutusu bir `NSTextView`'dır. Pencere anahtar değilken AppKit tıkı
    /// alana iletmez (ilk tık) ama kart yine seçilir.
    func testPressOnTheComposerSelectsTheCard() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let stage = twoCards(a, b)
        shell.terminals.focus(a.id)

        try press(try centerInRightCard(ComposerNSTextView.self, in: stage), in: stage.window)

        XCTAssertEqual(active, b.id)
    }

    /// Kuyruk tutamağı basışı kendisi alır (sürükleme); sensör onu kesmez.
    func testPressOnTheQueueGripSelectsTheCardAndStillReachesTheGrip() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        shell.terminals.apply(.statusChanged(b.id, .working))
        for text in ["bir", "iki"] {
            store.composer(for: b.id).setDraft(text)
            store.enqueueDraft(b.id)
        }
        XCTAssertEqual(store.composer(for: b.id).queue.messages.count, 2)
        let stage = twoCards(a, b)
        shell.terminals.focus(a.id)

        try press(try centerInRightCard(TerminalChatQueueGrip.GripView.self, in: stage), in: stage.window)

        XCTAssertEqual(active, b.id)
        XCTAssertTrue(stage.window.firstResponder is TerminalChatQueueGrip.GripView, "tutamaç basışı almadı")
    }

    /// Alt ajan görünümü sohbetin ve composer'ın üstünü kaplar; eski jest onu kapsamıyordu.
    func testPressOnTheSubagentViewSelectsTheCard() throws {
        let agent = TerminalChatEntry(
            id: "card", author: .assistant, text: "", timestamp: nil, kind: .agent,
            agent: TerminalChatAgentRun(toolUseID: "tool", description: "Review", prompt: "look")
        )
        let (a, b) = (openChat(conversation()), openChat(conversation() + [agent]))
        let stage = twoCards(a, b)
        store.openSubagent("tool", in: b.id)
        settle(0.4)
        XCTAssertFalse(store.reader(for: b.id).subagentPath.isEmpty)
        shell.terminals.focus(a.id)

        try press(NSPoint(x: Self.cardWidth * 1.5, y: Self.height / 2), in: stage.window)

        XCTAssertEqual(active, b.id)
    }

    func testPressOnTheOtherCardLeavesTheSelection() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let stage = twoCards(a, b)
        shell.terminals.focus(a.id)

        try press(NSPoint(x: Self.cardWidth / 2, y: Self.height / 2), in: stage.window)

        XCTAssertEqual(active, a.id, "basılan kart değil komşusu seçildi")
    }

    // MARK: - Sağ basış

    func testSecondaryPressSelectsTheCardAndStillOpensTheMessageMenu() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let stage = twoCards(a, b)
        shell.terminals.focus(a.id)

        try press(try pointInRightCard(stage) { $0 is NSTextField }, in: stage.window, secondary: true)
        let deadline = Date().addingTimeInterval(3)
        while stage.window.childWindows?.isEmpty != false, Date() < deadline { settle(0.05) }

        XCTAssertEqual(active, b.id)
        XCTAssertEqual(stage.window.childWindows?.count, 1, "sağ tık menüsü açılmadı")
    }

    // MARK: - Zaten seçili kart

    /// Seçili karta basış da odağı yeniden bildirir: "görüldü" sayılır ve sarı
    /// vurgu (`waitingUnseen`) düşer. Eski jest seçili kartta hiçbir şey yapmıyordu.
    func testPressOnTheActiveCardReassertsItsFocus() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let stage = twoCards(a, b)
        shell.terminals.focus(b.id)
        let before = fixture.terminalService.focusCalls.count

        try press(try pointInRightCard(stage, where: Self.isPlainSurface), in: stage.window)

        XCTAssertEqual(active, b.id)
        XCTAssertEqual(fixture.terminalService.focusCalls.count, before + 1)
        XCTAssertEqual(fixture.terminalService.focusCalls.last, b.id)
    }

    // MARK: - Pencere içi örtüler

    /// Settings / dosya görüntüleyici / dialog: karartmalı modal üstteyken
    /// alttaki kart seçilmez.
    func testModalAboveTheChatKeepsTheSelection() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let stage = stage(width: Self.cardWidth * 2) {
            ZStack {
                HStack(spacing: 0) {
                    TerminalChatView(meta: a, store: store)
                    TerminalChatView(meta: b, store: store)
                }
                ModalOverlay(onDismiss: {}) { Text("Settings").padding() }
            }
        }
        shell.terminals.focus(a.id)

        try press(NSPoint(x: Self.cardWidth * 1.5, y: Self.height - 80), in: stage.window)

        XCTAssertEqual(active, a.id, "modalın altındaki kart seçildi")
    }

    /// Toast / auto-reveal paneli gibi kartın bir kısmını örten yüzey: üstüne
    /// basış kartı seçmez, yanına basış seçer.
    func testPartialOverlayOnlyBlocksWhatItCovers() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        let panelWidth: CGFloat = 200
        let stage = stage(width: Self.cardWidth * 2) {
            HStack(spacing: 0) {
                TerminalChatView(meta: a, store: store)
                TerminalChatView(meta: b, store: store)
            }
            .overlay(alignment: .trailing) { Color.black.frame(width: panelWidth) }
        }
        shell.terminals.focus(a.id)

        try press(NSPoint(x: Self.cardWidth * 2 - panelWidth / 2, y: Self.height - 80), in: stage.window)
        XCTAssertEqual(active, a.id, "panelin altındaki kart seçildi")

        try press(NSPoint(x: Self.cardWidth + 60, y: Self.height - 80), in: stage.window)
        XCTAssertEqual(active, b.id, "panelin yanındaki basış kartı seçmedi")
    }

    /// Gerçek toast yığını kartın sağ üst köşesinin üstündedir: toast'a basış
    /// (kapatma, terminale gitme) altındaki kartı seçmez.
    func testToastAboveTheChatKeepsTheSelection() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        fixture.shared.toasts.show(.error, title: "Terminal", message: "Write failed")
        let stage = stage(width: Self.cardWidth * 2) {
            HStack(spacing: 0) {
                TerminalChatView(meta: a, store: store)
                TerminalChatView(meta: b, store: store)
            }
            .overlay(alignment: .topTrailing) { ToastOverlay(store: fixture.shared.toasts) }
        }
        shell.terminals.focus(a.id)
        let toast = NSPoint(x: Self.cardWidth * 2 - 150, y: Self.height - 50)
        XCTAssertNil(TerminalPressSensorView.terminalID(at: toast, in: stage.window), "toast bu noktada değil")

        try press(toast, in: stage.window)

        XCTAssertEqual(active, a.id, "toast'un altındaki kart seçildi")
    }

    /// Edit modunda kartın gövdesi sürükleme yüzeyidir (`ArrangeCardOverlay`):
    /// basış kartı seçmez. Mod kapalıyken aynı kart seçilir.
    func testArrangingCardIsNotSelectedByAPress() throws {
        let (a, b) = (openChat(conversation()), openChat(conversation()))
        for arrangement in [TerminalCardView.Arrangement(position: 1, isDropTarget: false), nil] {
            let stage = stage(width: Self.cardWidth) {
                TerminalCardView(
                    meta: b, isActive: false, viewProvider: fixture.viewProvider,
                    onFocus: {}, onMinimize: {}, onMaximize: {}, onClose: {}, arrangement: arrangement
                )
            }
            shell.terminals.focus(a.id)

            try press(NSPoint(x: Self.cardWidth / 2, y: Self.height / 2), in: stage.window)

            XCTAssertEqual(active, arrangement == nil ? b.id : a.id, "Edit modu: \(arrangement != nil)")
            stage.window.close()
        }
    }
}
