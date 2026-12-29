import LumiKit
import SwiftUI

/// Tek ajan satırı: durum glifi · kimlik ikonu · başlık · rozet · kısa zaman.
/// Yalnız değer ve closure alır; yerel (`AgentRow`) ve uzak ağaç aynı dili konuşur.
///
/// `labelModifier`: düğme etiketinin tamamına (iç boşluk dahil) uygulanır —
/// yerelde terminalin Claude hesabını söyleyen ipucu (karar 190).
struct SidebarAgentRow<Badge: View, LabelModifier: ViewModifier>: View {
    private let state: AgentActivityState
    private let provider: AgentProvider?
    private let title: String
    private let needsAttention: Bool
    private let isSelected: Bool
    private let lastActivityAt: Date?
    private let accessibilityLabel: String?
    private let onSelect: () -> Void
    private let menu: SidebarRowMenu?
    private let labelModifier: LabelModifier
    private let badge: () -> Badge

    /// - `needsAttention`: karar 77 vurgusu; `isSelected`'ı da ezer.
    /// - `isSelected`: satır hover zemininde ve birincil metin renginde durur.
    /// - `lastActivityAt`: `nil` → zaman etiketi çizilmez.
    /// - `accessibilityLabel`: `nil` → durum + başlık (+ dikkat).
    init(
        state: AgentActivityState,
        provider: AgentProvider?,
        title: String,
        needsAttention: Bool = false,
        isSelected: Bool = false,
        lastActivityAt: Date?,
        accessibilityLabel: String? = nil,
        onSelect: @escaping () -> Void,
        menu: SidebarRowMenu? = nil,
        labelModifier: LabelModifier = EmptyModifier(),
        @ViewBuilder badge: @escaping () -> Badge = { EmptyView() }
    ) {
        self.state = state
        self.provider = provider
        self.title = title
        self.needsAttention = needsAttention
        self.isSelected = isSelected
        self.lastActivityAt = lastActivityAt
        self.accessibilityLabel = accessibilityLabel
        self.onSelect = onSelect
        self.menu = menu
        self.labelModifier = labelModifier
        self.badge = badge
    }

    var body: some View {
        HoverReader { isHovering in
            let isHighlighted = isHovering || isSelected
            Button(action: onSelect) {
                HStack(spacing: Theme.Spacing.sm) {
                    AgentActivityIcon(state: state, size: .caption)
                    TerminalIdentityIcon(provider: provider, size: .caption)
                    Text(title)
                        .font(Theme.Typography.captionMono)
                        .foregroundStyle(titleColor(isHighlighted: isHighlighted))
                        .attentionPulse(needsAttention)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    badge()
                    if let lastActivityAt {
                        Text(RelativeTimeFormatter.shortLabel(lastActivityAt))
                            .font(Theme.Typography.captionMono)
                            .foregroundStyle(Theme.textMuted)
                            .monospacedDigit()
                    }
                }
                .padding(.leading, Theme.Spacing.xxl + Theme.Spacing.md)
                .padding(.trailing, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.xxs)
                .background(isHighlighted ? Theme.bgElevated : .clear)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sm))
                .overlay(alignment: .leading) { attentionBar }
                .contentShape(Rectangle())
                .modifier(labelModifier)
            }
            .buttonStyle(.plain)
        }
        .accessibilityLabel(accessibilityLabel ?? defaultAccessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sidebarRowMenu(menu)
    }

    private var defaultAccessibilityLabel: String {
        needsAttention ? "\(state.title): \(title), needs attention" : "\(state.title): \(title)"
    }

    /// Karar 77 vurgusunun asıl gücü: ajan grubunun girinti hizasında duran
    /// dikey sarı çubuk. Zemini boyamak yerine boş bir kanal kullanır — satır
    /// zemini bu listede "seçili / hover" demektir.
    @ViewBuilder
    private var attentionBar: some View {
        if needsAttention {
            RoundedRectangle(cornerRadius: Theme.Radius.sm)
                .fill(Theme.warning)
                // 2pt: ölçek dışı ara değer — hairline görünmüyor, 3pt bağırıyor.
                .frame(width: Theme.scaled(2))
                .padding(.vertical, Theme.Spacing.xxs)
                .padding(.leading, Theme.Spacing.xxl)
                .attentionPulse(true)
                .accessibilityHidden(true)
        }
    }

    /// Vurgu hover'ı EZER: sarı "ilgilenilmedi" bilgisidir, imleç oradan
    /// geçtiği için kaybolmamalı.
    private func titleColor(isHighlighted: Bool) -> Color {
        if needsAttention { return Theme.warning }
        return isHighlighted ? Theme.textPrimary : Theme.textSecondary
    }
}

#if DEBUG
#Preview("SidebarAgentRow") {
    VStack(alignment: .leading, spacing: 0) {
        SidebarAgentRow(state: .running, provider: .claude, title: "Working", lastActivityAt: Date(), onSelect: {})
        SidebarAgentRow(
            state: .done, provider: .codex, title: "Needs attention", needsAttention: true,
            lastActivityAt: Date(), onSelect: {}
        )
        SidebarAgentRow(state: .done, provider: nil, title: "Selected", isSelected: true, lastActivityAt: nil, onSelect: {})
    }
    .padding(Theme.Spacing.lg)
    .frame(width: 300)
    .background(Theme.bgSurface)
}
#endif
