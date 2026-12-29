import AppKit
import LumiKit
import LumiTestSupport
import SwiftUI
import XCTest
@testable import LumiState
@testable import LumiUI

/// Uzak hub görünümlerini gerçek pencerede kuran düzenek: tıklar uygulamanın olay
/// kuyruğundan geçer (`RightClickCatcher` `NSApp.currentEvent`'e bakar). Konumlar sol
/// ÜST köşeden ölçülür.
@MainActor
final class RemoteSidebarStage {
    let window: NSWindow
    let host: NSView
    let size: NSSize

    init(shell: ShellContext, size: NSSize, @ViewBuilder content: () -> some View) {
        _ = NSApplication.shared
        self.size = size
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        host = NSHostingView(rootView: content()
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Theme.bgSurface)
            .environment(\.shell, shell))
        window.contentView = host
        window.orderFrontRegardless()
    }

    func close() {
        popover?.close()
        window.close()
    }

    // MARK: - Bekleme

    /// Store olayları `AsyncStream`'den geçer: ana kuyruk bloklanmadan beklenir.
    func settle(_ duration: Duration = .milliseconds(150)) async { try? await Task.sleep(for: duration) }

    func waitUntil(
        _ message: String = "koşul sağlanmadı", timeout: TimeInterval = 5,
        file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail(message, file: file, line: line) }
            await settle(.milliseconds(10))
        }
    }

    // MARK: - Olaylar

    func click(x: CGFloat, y: CGFloat, secondary: Bool = false) throws {
        let point = NSPoint(x: x, y: size.height - y)
        for type in secondary ? [NSEvent.EventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
            try send(type, at: point, in: window)
        }
    }

    /// `x` sütununu yukarıdan aşağı tıklar.
    func sweep(
        x: CGFloat, step: CGFloat = 4, secondary: Bool = false, pause: Duration = .milliseconds(4),
        _ visit: (CGFloat) -> Void = { _ in }
    ) async throws {
        for y in stride(from: step / 2, to: size.height, by: step) {
            try click(x: x, y: y, secondary: secondary)
            await settle(pause)
            visit(y)
        }
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        NSApp.postEvent(event, atStart: true)
        NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(
            matching: NSEvent.EventTypeMask(rawValue: 1 << type.rawValue),
            until: Date().addingTimeInterval(1), inMode: .default, dequeue: true)))
    }

    // MARK: - Popover

    var popover: NSWindow? { window.childWindows?.first { $0.isVisible } }

    /// Popover'ın SwiftUI içeriği (penceresi ok payını da taşır).
    var popoverContent: NSView? {
        popover?.contentView.flatMap { root in
            Self.views(NSView.self, in: root).first { String(describing: type(of: $0)).contains("HostingView") } ?? root
        }
    }

    /// Popover içindeki tık; konum içeriğin sol üst köşesinden (görünüm okun payını da taşır).
    func clickInPopover(x: CGFloat, y: CGFloat) throws {
        let popover = try XCTUnwrap(popover, "popover açık değil"), view = try XCTUnwrap(popoverContent)
        let insets = view.safeAreaInsets
        let point = view.convert(
            NSPoint(x: insets.left + x, y: view.isFlipped ? insets.top + y : view.bounds.height - insets.top - y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { try send(type, at: point, in: popover) }
    }

    /// `PopoverMenu`'nün satırı; ayraçlar sayılmaz, üstündekilerin sayısı verilir.
    func clickMenuRow(_ index: Int, dividersAbove: Int = 0) throws {
        let row = PopoverMenuStyle.lumi.rowHeight + Theme.Spacing.xxxs
        let divider = Theme.Stroke.hairline + Theme.Spacing.xs * 2 + Theme.Spacing.xxxs
        try clickInPopover(
            x: 60, y: Theme.Spacing.sm + CGFloat(index) * row + CGFloat(dividersAbove) * divider + row / 2)
    }

    /// Popover'daki metin alanları (şifre, ad, adres formu).
    var popoverFields: [NSTextField] { popoverContent.map { Self.views(NSTextField.self, in: $0).filter(\.isEditable) } ?? [] }

    /// Formun ilk alanına yazar; `submit` Enter'a basar.
    func enter(_ text: String, submit: Bool = true) throws {
        let field = try XCTUnwrap(popoverFields.first, "popover'da alan yok")
        try XCTUnwrap(popover).makeFirstResponder(field)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        if submit { editor.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    }

    private static func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    // MARK: - Görüntü

    static func bitmap(of view: NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    static func write(_ view: NSView, to url: URL) throws {
        try XCTUnwrap(try bitmap(of: view).representation(using: .png, properties: [:])).write(to: url)
    }
}

/// İki hub'lı örnek veri: renkli / emojili projeler, kök başlığı, birden çok ajan, `Other`.
enum RemoteSample {
    static let build = RemoteHubInfo(id: "build", name: "Build Mac", isOnline: true, controllerCount: 1)
    static let studio = RemoteHubInfo(
        id: "lan-studio", name: "Studio", isOnline: false, address: "192.168.1.20:47600",
        fingerprint: "3F2A-91BC-77D0-4E18-A1B2")
    static let office = RemoteHubInfo(id: "office", name: "Office iMac", isOnline: false)

    static func session(
        _ id: String, _ title: String?, status: TerminalStatus = .idle, provider: AgentProvider? = .claude,
        awaiting: Bool = false, repo: String = "rocket", minutesAgo: Double = 3
    ) -> RemoteSessionInfo {
        RemoteSessionInfo(id: id, title: title, repoName: repo, status: status.rawValue, provider: provider,
                          awaitingDecision: awaiting, lastActivityAt: Date().addingTimeInterval(-60 * minutesAgo))
    }

    static let buildSnapshot = RemoteHubSnapshot(
        sessions: [
            session("s1", "Fix the login crash on cold start", status: .working, minutesAgo: 0),
            session("s2", "Release notes", status: .waitingUnseen, awaiting: true),
            session("s3", "Inventory UI", status: .waitingSeen, provider: .codex, minutesAgo: 95),
            session("s4", nil, provider: nil, minutesAgo: 1500),
        ],
        projects: [
            RemoteProjectNode(
                path: "/p/rocket", name: "Rocket", checkouts: [
                    RemoteCheckoutNode(path: "/p/rocket", title: "main", kind: "original", branch: "develop",
                                       agentIds: ["s1", "s2"]),
                    RemoteCheckoutNode(path: "/w/rocket/inventory", title: "inventory", kind: "workspace",
                                       branch: "feat/inventory", agentIds: ["s3"]),
                ],
                color: "orange", icon: "emoji:🚀", rootTitle: "Launch pad"),
            RemoteProjectNode(path: "/p/tools", name: "Tools", checkouts: [
                RemoteCheckoutNode(path: "/p/tools", title: "main", kind: "original"),
            ], color: "teal"),
        ],
        others: [RemoteOtherGroup(path: "/Users/build/Desktop", label: "~/Desktop", agentIds: ["s4"])])

    static let studioSnapshot = RemoteHubSnapshot(
        sessions: [session("t1", "Render queue", status: .working, repo: "studio")],
        projects: [RemoteProjectNode(path: "/p/studio", name: "Film", checkouts: [
            RemoteCheckoutNode(path: "/p/studio", title: "main", kind: "original", branch: "main", agentIds: ["t1"]),
        ], color: "pink")])
}
