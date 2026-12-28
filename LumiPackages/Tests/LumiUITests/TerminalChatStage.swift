import AppKit
import LumiKit
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Chat görünümünü gerçek pencerede kuran test düzeneği: tıklar uygulamanın olay
/// kuyruğundan geçer (yerel izleyiciler ve `NSApp.currentEvent` gerçek tıktaki
/// gibi çalışır), konumlar AppKit'in gördüğü yerden okunur.
@MainActor
struct TerminalChatStage {
    static let size = NSSize(width: 960, height: 700)

    let window: NSWindow
    let host: NSView
    /// Üretimdeki basış yoklaması; yalnız `probesPresses` ile kurulur.
    let pressProbe: TerminalChatPressProbe?

    /// Kimliği olmayan Codex: transkript izlenmez, satırlar testindir.
    static func openChat(_ entries: [TerminalChatEntry], in shell: ShellContext) -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), provider: .codex)
        shell.terminals.apply(.spawned(meta))
        var session = TerminalChatStore.Session()
        session.isOpen = true
        session.isLoaded = true
        session.rawEntries = entries
        session.entries = entries
        session.window = TerminalChatStore.tailWindow(entries)
        shell.terminalChat.sessions[meta.id] = session
        return meta
    }

    /// Ekranı aşan, kaydırılabilir sohbet.
    static func conversation(_ turns: Int) -> [TerminalChatEntry] {
        let sentence = String(repeating: "the quick brown fox jumps over the lazy dog ", count: 12)
        return (0..<turns).flatMap { turn in
            [
                TerminalChatEntry(id: "u\(turn)", author: .user, text: "question \(turn)", timestamp: nil, turnID: "u\(turn)"),
                TerminalChatEntry(
                    id: "a\(turn)", author: .assistant,
                    text: (0..<4).map { "Paragraph \($0): \(sentence)" }.joined(separator: "\n\n"), timestamp: nil, turnID: "u\(turn)"
                ),
            ]
        }
    }

    /// `probesPresses`: her fare basışında üretimdeki gibi sensör yoklanır ve kart
    /// seçilir (`TerminalChatPressProbe`); aynı olay sonra asıl hedefine gider.
    init(_ meta: TerminalMeta, shell: ShellContext, size: NSSize = TerminalChatStage.size, probesPresses: Bool = false) {
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 60, y: 60), size: size), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: TerminalChatView(meta: meta, store: shell.terminalChat).environment(\.shell, shell))
        window.contentView = host
        pressProbe = probesPresses ? TerminalChatPressProbe(terminals: shell.terminals) : nil
        window.orderFrontRegardless()
        settle(0.3)
    }

    func close() {
        pressProbe?.stop()
        window.close()
    }

    // MARK: - Bekleme

    func settle(_ interval: TimeInterval = 0.1) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    @discardableResult
    func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { settle(0.02) }
        return condition()
    }

    // MARK: - Görünümler ve konumlar

    func views<View: NSView>(_ type: View.Type, in view: NSView? = nil) -> [View] {
        let root = view ?? host
        return (root as? View).map { [$0] } ?? root.subviews.flatMap { views(type, in: $0) }
    }

    func pin() throws -> ChatScrollPin.PinView {
        try XCTUnwrap(views(ChatScrollPin.PinView.self).first)
    }

    /// Satırın belgedeki boyu; satır çizilmiyorsa `nil`.
    func height(of rowID: String) -> CGFloat? {
        (try? pin())?.rows?.snapshot.row(id: rowID).map { $0.maxY - $0.minY }
    }

    /// Satırın sol üst köşesinden `offset` uzaktaki nokta, pencere koordinatında.
    func point(_ rowID: String, offset: CGPoint) throws -> NSPoint {
        let pin = try pin()
        let row = try XCTUnwrap(pin.rows?.snapshot.row(id: rowID))
        let document = try XCTUnwrap(pin.enclosingScrollView?.documentView)
        let column = (document.bounds.width - Theme.Chat.columnWidth) / 2
        return document.convert(NSPoint(x: column + offset.x, y: row.minY + pin.rowsTop + offset.y), to: nil)
    }

    // MARK: - Olaylar

    func event(_ type: NSEvent.EventType, _ point: NSPoint, clickCount: Int = 1) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
        ))
    }

    func send(_ event: NSEvent) throws {
        NSApp.postEvent(event, atStart: true)
        NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(
            matching: NSEvent.EventTypeMask(rawValue: 1 << event.type.rawValue),
            until: Date().addingTimeInterval(1), inMode: .default, dequeue: true
        )))
    }

    func click(_ point: NSPoint) throws {
        try send(try event(.leftMouseDown, point))
        try send(try event(.leftMouseUp, point))
    }

    /// Fareyi kendi olay döngüsünde izleyen görünüme (seçilebilir metin, metin
    /// alanı) tık: bırakış önceden kuyruktadır, döngü onu oradan alır.
    func clickTracked(_ point: NSPoint, clickCount: Int = 1) throws {
        NSApp.postEvent(try event(.leftMouseUp, point, clickCount: clickCount), atStart: false)
        try send(try event(.leftMouseDown, point, clickCount: clickCount))
        // Döngüye girilmediyse bırakış kuyrukta kalmıştır.
        if let pending = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(pending)
        }
        settle()
    }
}

/// Üretimdeki basış yoklamasının dizisi, LumiUI'ın göremediği iki parçanın
/// yerine: `TerminalEventMonitor.notePress` (olay dağıtılmadan ÖNCE sensör
/// yoklanır, sonra AYNI olay hedefine gider) ve
/// `TerminalSessionManager.noteCardPressed` (seçim bir tur sonra `.viewFocused`
/// olarak store'a verilir). Gerçek parçaları `TerminalChatCardPressWiringTests` sürer.
@MainActor
final class TerminalChatPressProbe {
    private var monitor: Any?
    /// Yoklamanın bulduğu kartlar, basış sırasıyla.
    private(set) var pressedCards: [TerminalID] = []

    init(terminals: TerminalListStore) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak terminals] event in
            MainActor.assumeIsolated { self?.note(event, terminals: terminals) }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func note(_ event: NSEvent, terminals: TerminalListStore?) {
        guard let window = event.window,
              let id = TerminalPressSensorView.terminalID(at: event.locationInWindow, in: window) else { return }
        pressedCards.append(id)
        DispatchQueue.main.async { [weak terminals] in
            MainActor.assumeIsolated { terminals?.apply(.viewFocused(id)) }
        }
    }
}
