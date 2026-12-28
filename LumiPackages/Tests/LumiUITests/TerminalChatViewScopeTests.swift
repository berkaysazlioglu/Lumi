import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import Observation
import SwiftUI
import XCTest

/// Chat görünümünün kimliği ve terminal kimliğinin indiği kapsam.
@MainActor
final class TerminalChatViewScopeTests: XCTestCase {
    private static let size = NSSize(width: 900, height: 700)

    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }
    private var store: TerminalChatStore { fixture.context.terminalChat }

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    // MARK: - Düzenek

    private func openChat() -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), provider: .codex)
        shell.terminals.apply(.spawned(meta))
        var session = TerminalChatStore.Session()
        session.isOpen = true
        session.isLoaded = true
        store.sessions[meta.id] = session
        return meta
    }

    private func stage<Content: View>(_ content: Content) -> NSView {
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 60, y: 60), size: Self.size), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: content.frame(width: Self.size.width, height: Self.size.height).environment(\.shell, shell)
        )
        window.contentView = host
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        settle(0.3)
        return host
    }

    private func settle(_ interval: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// İç içe olanlar dahil (kod bloğu panelin kaydırma alanının içindedir).
    private func scrollViewCount(in view: NSView) -> Int {
        (view is NSScrollView ? 1 : 0) + view.subviews.reduce(0) { $0 + scrollViewCount(in: $1) }
    }

    // MARK: - Maximize: kart yuvası terminal değiştirir

    @Observable
    final class Slot {
        var meta: TerminalMeta
        init(_ meta: TerminalMeta) { self.meta = meta }
    }

    /// Maximize görünümündeki tek kart yuvası (`MaximizedTerminalView`).
    private struct MaximizedSlot: View {
        let slot: Slot
        var body: some View { TerminalChatOverlay(meta: slot.meta) }
    }

    /// Yuva başka terminale geçince chat görünümü baştan kurulur: görünümün
    /// durumu, takip görevleri ve ilk-değer gözlemleri öncekinden kalmaz.
    func testOverlayIsRebuiltWhenTheSlotSwitchesTerminals() throws {
        let (a, b) = (openChat(), openChat())
        let slot = Slot(a)
        let host = stage(MaximizedSlot(slot: slot))
        let first = try XCTUnwrap(views(ComposerNSTextView.self, in: host).first)
        XCTAssertEqual(views(TerminalPressSensorView.self, in: host).map(\.terminalID), [a.id])

        slot.meta = b
        settle(0.4)

        let second = try XCTUnwrap(views(ComposerNSTextView.self, in: host).first)
        XCTAssertFalse(first === second, "görünüm önceki terminalden yeniden kullanıldı")
        XCTAssertEqual(views(TerminalPressSensorView.self, in: host).map(\.terminalID), [b.id])
    }

    // MARK: - Terminal kimliği listenin dışına da iner

    private static let code = "let answer = 42"

    private struct CodeBlockParser: MarkdownParsing {
        func parse(_ text: String) -> MarkdownDocument {
            MarkdownDocument(blocks: [.codeBlock(language: "swift", code: text)])
        }
    }

    /// Yan soru panelindeki kod bloğu satır kaydırma durumunu terminalin açılır
    /// kayıtlarından okur. Kimlik panele inmeyince durum sabit kalıyor, düğme
    /// hiçbir şey değiştirmiyordu. Sarılmamış kod yatay kayar: bir kaydırma
    /// görünümü fazladır.
    func testCodeBlockInTheSidePanelFollowsItsWrapState() throws {
        let meta = openChat()
        let exchange = TerminalChatSideThread.Exchange(id: UUID(), question: "nasıl?", state: .answered(Self.code))
        let thread = store.composer(for: meta.id).sideThread
        thread.isOpen = true
        thread.exchanges = [exchange]
        // Test ayrıştırıcısı yalnız paragraf üretir: cevap kod bloğu olarak önbelleğe konur.
        _ = store.documents(for: meta.id).document(id: "btw:\(exchange.id)", text: Self.code, parser: CodeBlockParser())
        let host = stage(TerminalChatView(meta: meta, store: store))
        let unwrapped = scrollViewCount(in: host)

        store.disclosures(for: meta.id).set("wrap::\(Self.code.hashValue)", isOpen: true)
        settle(0.3)

        XCTAssertEqual(scrollViewCount(in: host), unwrapped - 1, "kod bloğu sarılmadı")
    }
}
