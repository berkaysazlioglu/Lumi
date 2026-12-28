import AppKit
import LumiKit
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Karar 212: chat görünümünden açılan menüler chat'in nötr paletindedir; aynı
/// `PopoverMenu` Lumi kabuğunda lacivert kalır.
///
/// Test gerçek chat görünümünü bir pencerede çizer, composer'ın seçicisine
/// tıklar ve açılan popover'ın zeminini okur: stil köke yazılır, menüye ortamla
/// ulaşır — aradaki bağ koparsa menü sessizce Lumi rengine döner.
@MainActor
final class TerminalChatMenuStyleTests: XCTestCase {
    private static let size = NSSize(width: 900, height: 600)
    private var fixture: ShellContextFixture!

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    func testComposerMenusUseTheChatPalette() async throws {
        let shell = fixture.context
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid",
            launchedClaudeDirectly: true, provider: .claude
        )
        shell.terminals.apply(.spawned(meta))
        shell.terminalChat.composer(for: meta.id).permissionMode = .manual

        // Soldan ilk düğme `+` (dosya paneli açar): izin düğmesinin tam ortasına
        // tıklanır, sağdan tarama ona hiç varmaz.
        typealias Dock = Theme.Chat.Dock
        let row = Theme.Spacing.xl + Dock.cardPadding + Dock.controlSide / 2
        let cardLeft = max(Theme.Spacing.xl, (Self.size.width - Theme.Chat.columnWidth) / 2)
        let mode = cardLeft + Dock.cardPadding + Dock.controlSide + Theme.Spacing.xxs + Dock.iconSide / 2
        let fromRight = stride(from: Self.size.width - cardLeft - Dock.controlSide - Theme.Spacing.xl, to: 500, by: -15)
        for (name, columns) in [("mode", [mode]), ("model", Array(fromRight))] {
            let color = try await menuBackground(at: columns.map { NSPoint(x: $0, y: row) }, name: name) {
                TerminalChatView(meta: meta, store: shell.terminalChat).environment(\.shell, shell)
            }
            XCTAssertLessThan(blueCast(color), 0.02, "\(name): chat menüsü nötr olmalı — \(color)")
        }
    }

    /// Ölçünün kendisi: stil verilmeyen menü Lumi lacivertindedir.
    func testMenusOutsideTheChatKeepTheLumiPalette() async throws {
        let color = try await menuBackground(at: [NSPoint(x: Self.size.width / 2, y: Self.size.height / 2)], name: "lumi") {
            MenuButton()
        }
        XCTAssertGreaterThan(blueCast(color), 0.04, "\(color)")
    }

    private struct MenuButton: View {
        @State private var isOpen = false

        var body: some View {
            Button { isOpen = true } label: { Color.gray }
                .buttonStyle(.plain)
                .popover(isPresented: $isOpen) { PopoverMenu(items: [.section("Model"), .action("Opus", action: {})]) }
        }
    }

    // MARK: - Yardımcılar

    /// Lacivert zeminde mavi kırmızıdan belirgin yüksektir; nötrde eşittir.
    /// Fark, ekranın renk profilinden bağımsız kalır.
    private func blueCast(_ color: NSColor) -> CGFloat { color.blueComponent - color.redComponent }

    /// Noktalara sırayla tıklar; ilk açılan popover'ın sol kenar rengi.
    private func menuBackground(
        at points: [NSPoint], name: String, @ViewBuilder _ content: () -> some View
    ) async throws -> NSColor {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content().frame(width: Self.size.width, height: Self.size.height))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(150))

        for point in points {
            click(point, in: window)
            try await Task.sleep(for: .milliseconds(30))
            if window.childWindows?.isEmpty == false { break }
        }
        let popover = try XCTUnwrap(window.childWindows?.first, "\(name): menü açılmadı")
        // Açılış animasyonu bitsin.
        try await Task.sleep(for: .milliseconds(300))
        let view = try XCTUnwrap(popover.contentView)
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        return try XCTUnwrap(image.colorAt(x: 4, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    private func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { continue }
            window.sendEvent(event)
        }
    }
}
