import AppKit
import LumiKit
import SwiftUI

/// Sohbetin sağ kenarındaki mesaj rayı (karar 214): kullanıcının her mesajı bir
/// çentik, tık o mesaja gider. İmleç durunca yanında mesajın ve cevabının başı
/// görünür; tekerlek ve oklar mesajlar arasında gezinir.
struct TerminalChatRailView: View {
    let prompts: [TerminalChatRail.Prompt]
    /// Cevap önizlemesi için katlanmamış satırlar.
    let entries: [TerminalChatEntry]
    let listHeight: CGFloat
    let navigator: TerminalChatNavigator
    let onJump: (String) -> Void
    let onFind: () -> Void

    /// Üstünde durulan / gezilen mesajın `prompts` indeksi.
    @State private var browsed: Int?
    @State private var isOpen = false
    /// Açma niyeti ya da kapanma payı.
    @State private var pending: Task<Void, Never>?
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: Int? {
        guard !navigator.isAtEnd else { return prompts.indices.last }
        let id = TerminalChatRail.activePrompt(topRowID: navigator.topRowID, in: entries)
        return prompts.firstIndex { $0.id == id } ?? prompts.indices.last
    }

    private var isBrowsing: Bool { isOpen || isFocused }

    var body: some View {
        let active = active
        let shown = isBrowsing ? browsed ?? active : active
        let ticks = TerminalChatRail.ticks(
            count: prompts.count, active: shown,
            capacity: TerminalChatRail.capacity(listHeight: listHeight, pitch: Theme.Chat.railPitch)
        )
        ZStack(alignment: .trailing) {
            if isBrowsing, let shown { preview(shown, ticks: ticks) }
            VStack(spacing: Theme.Spacing.xs) {
                counter(shown ?? 0)
                marks(ticks, active: active, shown: shown)
                counter(shown.map { prompts.count - 1 - $0 } ?? 0)
            }
            .padding(.trailing, Theme.Chat.railInset)
        }
        .frame(maxHeight: .infinity)
        .onHover { if !$0 { closeSoon() } }
        .onDisappear { pending?.cancel() }
    }

    // MARK: - Çentikler

    private func marks(_ ticks: [Int], active: Int?, shown: Int?) -> some View {
        VStack(spacing: 0) {
            ForEach(ticks, id: \.self) { index in
                Button { jump(index) } label: {
                    TerminalChatRailTick(isActive: index == active, isShown: isBrowsing && index == shown, isOpen: isBrowsing)
                }
                .buttonStyle(.plain)
                .onHover { if $0 { hover(index) } }
            }
        }
        .animation(reduceMotion ? nil : Theme.Motion.quickEase, value: isBrowsing)
        .animation(reduceMotion ? nil : Theme.Motion.quickEase, value: shown)
        .overlay { TerminalChatRailWheel { step($0) } }
        // Yalnız klavye gezinmesiyle odaklanır: tık composer'ın odağını almaz.
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
        .onKeyPress(.home) { browse(0); return .handled }
        .onKeyPress(.end) { browse(prompts.count - 1); return .handled }
        .onKeyPress(.return) { (browsed ?? active).map(jump); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your messages")
        .accessibilityValue(shown.map { "\($0 + 1) of \(prompts.count): \(prompts[$0].title)" } ?? "")
        .accessibilityAdjustableAction { direction in
            step(direction == .increment ? 1 : -1)
            (browsed ?? active).map(jump)
        }
    }

    /// Çentiklerin üstünde / altında kalan mesaj sayısı; yeri hep ayrılıdır.
    private func counter(_ count: Int) -> some View {
        Text("\(count)")
            .font(Theme.Typography.ui(.caption))
            .monospacedDigit()
            .foregroundStyle(Theme.Chat.textMuted)
            .frame(width: Theme.Chat.railWidth, alignment: .trailing)
            .opacity(isBrowsing && count > 0 ? 1 : 0)
            .accessibilityHidden(true)
    }

    // MARK: - Önizleme

    private func preview(_ index: Int, ticks: [Int]) -> some View {
        let window = TerminalChatRail.neighbours(of: index, count: prompts.count, radius: Self.previewRadius)
        let slot = ticks.firstIndex(of: index) ?? 0
        let offset = (CGFloat(slot) - CGFloat(ticks.count - 1) / 2) * Theme.Chat.railPitch
        return TerminalChatRailPreview(
            prompts: prompts, window: window, index: index,
            reply: TerminalChatRail.reply(to: prompts[index].id, in: entries), onPick: jump, onFind: onFind
        )
        .modifier(TerminalChatRailPlacement(
            offset: offset, before: index - window.lowerBound, after: window.upperBound - 1 - index
        ))
        .onHover { if $0 { pending?.cancel() } }
        .padding(.trailing, Theme.Chat.railPreviewInset)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: Theme.Spacing.xs)))
    }

    private static let previewRadius = 3

    // MARK: - Gezinme

    private func hover(_ index: Int) {
        pending?.cancel()
        guard !isOpen else { return browse(index) }
        pending = Task { @MainActor in
            try? await Task.sleep(for: Theme.Motion.railOpenDelay)
            guard !Task.isCancelled else { return }
            browsed = index
            withAnimation(Theme.Motion.standardOut) { isOpen = true }
        }
    }

    private func closeSoon() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: Theme.Motion.railCloseDelay)
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.standardOut) { isOpen = false }
            browsed = nil
        }
    }

    private func browse(_ index: Int) {
        guard prompts.indices.contains(index), browsed != index else { return }
        browsed = index
    }

    private func step(_ steps: Int) {
        guard let current = browsed ?? active else { return }
        browse(min(max(current + steps, 0), prompts.count - 1))
    }

    private func jump(_ index: Int) {
        guard prompts.indices.contains(index) else { return }
        pending?.cancel()
        withAnimation(Theme.Motion.standardOut) { isOpen = false }
        browsed = nil
        onJump(prompts[index].id)
    }
}

private struct TerminalChatRailTick: View {
    let isActive: Bool
    let isShown: Bool
    let isOpen: Bool

    var body: some View {
        Capsule()
            .fill(Theme.Chat.railText.opacity(opacity))
            .frame(width: width, height: Theme.Chat.railTickHeight)
            .frame(width: Theme.Chat.railWidth, height: Theme.Chat.railPitch, alignment: .trailing)
            .contentShape(Rectangle())
    }

    private var width: CGFloat {
        if isShown { return Theme.Chat.railHoverActiveTickWidth }
        if isOpen { return Theme.Chat.railHoverTickWidth }
        return isActive ? Theme.Chat.railActiveTickWidth : Theme.Chat.railTickWidth
    }

    private var opacity: Double {
        if isShown { return Theme.Chat.railHoverTickOpacity }
        return isActive ? Theme.Chat.railActiveTickOpacity : Theme.Chat.railTickOpacity
    }
}

/// Gezilen mesaj ortada (iki satır + cevabının başı), komşuları tek satır.
private struct TerminalChatRailPreview: View {
    let prompts: [TerminalChatRail.Prompt]
    let window: Range<Int>
    let index: Int
    let reply: String?
    let onPick: (Int) -> Void
    let onFind: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(window, id: \.self) { position in
                if position == index { focus } else { neighbour(position) }
            }
        }
        .padding(TerminalChatRailPlacement.inset)
        .frame(minWidth: Theme.Chat.railPreviewMinimumWidth, maxWidth: Theme.Chat.railPreviewWidth, alignment: .leading)
        .chatFloatingSurface(showsBorder: false)
        .overlay(alignment: .topTrailing) {
            IconButton(systemName: "magnifyingglass", label: "Find in chat", size: .caption, action: onFind)
                .padding(Theme.Spacing.xs)
        }
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
        .accessibilityHidden(true)
    }

    private var focus: some View {
        Button { onPick(index) } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(prompts[index].title)
                    .font(Theme.Typography.ui(.base, weight: .medium))
                    .foregroundStyle(Theme.Chat.textStrong)
                    .lineLimit(2)
                if let reply {
                    Text(reply)
                        .font(Theme.Typography.ui(.body))
                        .foregroundStyle(Theme.Chat.textSecondary)
                        .lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Chat.railRowHover, in: RoundedRectangle(cornerRadius: Theme.Chat.floatingRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func neighbour(_ position: Int) -> some View {
        Button { onPick(position) } label: {
            Text(prompts[position].title)
                .font(Theme.Typography.ui(.body))
                .lineLimit(1)
                .padding(.horizontal, Theme.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: TerminalChatRailPlacement.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textStrong,
            background: .clear,
            hoverBackground: .clear
        ))
        // Uzaktaki komşular silikleşir.
        .opacity(1 - Self.fadeStep * Double(abs(position - index) - 1))
    }

    private static let fadeStep = 0.3
}

/// Önizlemenin ortadaki satırını çentiğiyle hizalar; kart listenin dışına taşmaz.
private struct TerminalChatRailPlacement: ViewModifier {
    /// Çentiğin rayın ortasına uzaklığı.
    let offset: CGFloat
    let before: Int
    let after: Int

    static var rowHeight: CGFloat { Theme.scaled(24) }
    static var inset: CGFloat { Theme.Spacing.sm }

    func body(content: Content) -> some View {
        Placement(
            offset: offset, inset: Self.inset,
            above: CGFloat(before) * Self.rowHeight, below: CGFloat(after) * Self.rowHeight
        ) { content }
    }

    private struct Placement: Layout {
        let offset: CGFloat
        let inset: CGFloat
        let above: CGFloat
        let below: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
            let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
            return CGSize(width: size.width, height: proposal.height ?? size.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
            guard let child = subviews.first else { return }
            let size = child.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let focus = size.height - above - below - 2 * inset
            let top = bounds.midY + offset - inset - above - focus / 2
            let limit = max(bounds.minY, bounds.maxY - size.height)
            child.place(at: CGPoint(x: bounds.minX, y: min(max(top, bounds.minY), limit)), proposal: ProposedViewSize(size))
        }
    }
}

/// Çentiklerin üstündeki tekerlek: mesajlar arasında gezinir, listeyi kaydırmaz.
private struct TerminalChatRailWheel: NSViewRepresentable {
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.onStep = onStep
        return view
    }

    func updateNSView(_ view: WheelView, context: Context) { view.onStep = onStep }

    final class WheelView: NSView {
        /// Trackpad'de bir mesajlık yol.
        private static var preciseStep: CGFloat { Theme.scaled(24) }
        var onStep: (Int) -> Void = { _ in }
        private var travel: CGFloat = 0

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            guard event.scrollingDeltaY != 0 else { return }
            guard event.hasPreciseScrollingDeltas else { return onStep(event.scrollingDeltaY > 0 ? -1 : 1) }
            if event.phase == .began { travel = 0 }
            travel += event.scrollingDeltaY
            let steps = Int(travel / Self.preciseStep)
            guard steps != 0 else { return }
            travel -= CGFloat(steps) * Self.preciseStep
            onStep(-steps)
        }
    }
}
