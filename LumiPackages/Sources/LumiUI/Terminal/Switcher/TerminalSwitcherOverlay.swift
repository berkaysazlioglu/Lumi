import LumiKit
import LumiState
import SwiftUI

/// ⌃Tab terminal değiştiricisinin paneli (karar 161 — Windows Alt+Tab /
/// Dia paritesi): ekranın ortasında, en son kullanılan terminallerin
/// önizlemeli kartları. Seçim klavyeyle (`TerminalSwitcherMonitor`) sürülür;
/// fareyle tıklanan karta geçilir. Hover seçmez: panel imlecin altında
/// açıldığında seçim kendiliğinden kaymasın.
public struct TerminalSwitcherOverlay: View {
    @Shell private var shell

    public init() {}

    private var store: TerminalSwitcherStore { shell.terminalSwitcher }

    public var body: some View {
        ZStack {
            Color.black.opacity(Self.scrimOpacity)
                .contentShape(Rectangle())
                .onTapGesture { store.cancel() }
                .accessibilityHidden(true)
            Panel(variant: .modal) {
                LazyVGrid(columns: columns, spacing: Theme.Spacing.lg) {
                    ForEach(Array(store.candidates.enumerated()), id: \.element.id) { index, candidate in
                        TerminalSwitcherCard(
                            meta: shell.terminals.meta(for: candidate.id) ?? candidate.meta,
                            lines: candidate.lines,
                            checkout: shell.checkoutLabel(for: candidate.meta.repoPath),
                            projectColor: shell.projectColor(forCheckout: candidate.meta.repoPath),
                            isAwaitingDecision: shell.terminals.awaitingDecisionIDs.contains(candidate.id),
                            isSelected: index == store.selectedIndex
                        )
                        .onTapGesture {
                            store.select(candidate.id)
                            if let id = store.commit() { shell.switchToTerminal(id) }
                        }
                    }
                }
                .padding(Theme.Spacing.xl)
            }
            .padding(Theme.Spacing.xxxl)
        }
        .transition(.opacity)
    }

    private static var scrimOpacity: Double { 0.25 }
    private static let maxColumns = 5

    private var columns: [GridItem] {
        let count = min(max(store.candidates.count, 1), Self.maxColumns)
        return Array(
            repeating: GridItem(.fixed(TerminalSwitcherCard.width), spacing: Theme.Spacing.lg),
            count: count
        )
    }
}

/// Tek terminalin kartı: ekranın son satırlarından küçük bir önizleme +
/// kart header'ıyla aynı dilde durum / kimlik / ad + checkout.
struct TerminalSwitcherCard: View {
    static var width: CGFloat { Theme.scaled(232) }
    static var previewHeight: CGFloat { Theme.scaled(136) }

    let meta: TerminalMeta
    let lines: [String]
    let checkout: String
    let projectColor: ProjectColor?
    let isAwaitingDecision: Bool
    let isSelected: Bool

    private var tint: Color? { projectColor.map(Theme.projectColor) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            preview
            title
        }
        .padding(Theme.Spacing.sm)
        .frame(width: Self.width)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .fill(isSelected ? Theme.bgElevated : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .stroke(isSelected ? (tint ?? Theme.accentPrimary) : .clear, lineWidth: Theme.Stroke.graph)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(meta.displayTitle) in \(checkout)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? " " : line)
                    .font(Theme.Typography.mono(.micro))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(Theme.Spacing.sm)
        .frame(width: Self.width - 2 * Theme.Spacing.sm, height: Self.previewHeight, alignment: .bottomLeading)
        .clipped()
        .background(Theme.bgDeep)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(tint?.opacity(0.5) ?? Theme.border, lineWidth: Theme.Stroke.hairline)
        )
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack(spacing: Theme.Spacing.xs) {
                AgentActivityIcon(
                    state: AgentActivityState(status: meta.status, isAwaitingDecision: isAwaitingDecision)
                )
                TerminalIdentityIcon(provider: meta.provider)
                Text(meta.displayTitle)
                    .font(Theme.Typography.mono(.label, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Text(checkout)
                .font(Theme.Typography.mono(.caption))
                .foregroundStyle(tint ?? Theme.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, Theme.Spacing.xxs)
    }
}

#if DEBUG
#Preview("TerminalSwitcherCard") {
    HStack {
        TerminalSwitcherCard(
            meta: TerminalMeta(id: TerminalID(), name: "claude", repoPath: "/tmp/lumi", createdAt: Date()),
            lines: ["$ swift test", "Executed 3067 tests, with 0 failures", "> "],
            checkout: "lumi",
            projectColor: .teal,
            isAwaitingDecision: false,
            isSelected: true
        )
    }
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
