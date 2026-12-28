import AppKit
import LumiKit
import SwiftUI

/// Süren turun saati: `Working for 42s`, saniyede bir (karar 214).
///
/// SwiftUI metni olsaydı her saniye listenin yerleşimi (tembel olmayan bütün
/// satırlar) baştan ölçülürdü. Kutu satırın tamamıdır ve hiç değişmez; saniye
/// geçince yalnız bu view kendini yeniden çizer.
struct TerminalChatClockLabel: NSViewRepresentable {
    let prefix: String
    let startedAt: Date

    func makeNSView(context: Context) -> ClockLabelView { ClockLabelView() }

    func updateNSView(_ view: ClockLabelView, context: Context) {
        view.configure(
            prefix: prefix, startedAt: startedAt,
            font: .monospacedDigitSystemFont(ofSize: Theme.Chat.bodySize.scaledPoints, weight: .regular),
            color: NSColor(Theme.Chat.textMuted)
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ClockLabelView, context: Context) -> CGSize? {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: nsView.lineHeight)
    }
}

final class ClockLabelView: NSView {
    private static let interval: TimeInterval = 1
    private static let tolerance: TimeInterval = 0.1

    private var prefix = ""
    private var startedAt = Date()
    private var attributes: [NSAttributedString.Key: Any] = [:]
    private(set) var lineHeight: CGFloat = 0
    private var timer: Timer?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(prefix: String, startedAt: Date, font: NSFont, color: NSColor) {
        self.prefix = prefix
        self.startedAt = startedAt
        attributes = [.font: font, .foregroundColor: color]
        lineHeight = (font.ascender - font.descender).rounded(.up)
        needsDisplay = true
    }

    func text(at date: Date) -> String {
        "\(prefix) \(TerminalChatFormat.clock(seconds: Int(date.timeIntervalSince(startedAt))))"
    }

    override func draw(_ dirtyRect: NSRect) {
        text(at: Date()).draw(at: .zero, withAttributes: attributes)
    }

    /// Ekranda olmayan saat tik atmaz.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
        timer.tolerance = Self.tolerance
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { text(at: Date()) }
}
