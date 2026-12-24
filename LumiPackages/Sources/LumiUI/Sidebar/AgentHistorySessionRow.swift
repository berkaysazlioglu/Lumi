import LumiKit
import SwiftUI

/// Agent History'nin tek oturum satırı (Orca `AiVaultSessionRow` düzeni):
/// üstte başlık + eylemler (Resume ve Copy Command yalnız hover'da belirir),
/// altında son turun rol etiketli önizlemesi ve metadata; açıkken
/// `AgentHistoryDetailCard`.
///
/// Hover durumu satırın kendi `HoverReader`ındadır: eskiden listenin
/// `@State`'indeydi ve her fare geçişi bütün listeyi (filtre dahil) yeniden
/// hesaplatıyordu.
struct AgentHistorySessionRow: View {
    /// Satırın üst görünüme bildirdiği eylemler.
    struct Actions {
        let toggle: () -> Void
        let resume: () -> Void
        let copyCommand: () -> Void
        let revealPath: (String) -> Void
        let export: () -> Void
    }

    let entry: AgentHistoryEntry
    let isExpanded: Bool
    /// `⋯` / sağ tık menüsü — aynı anda tek satırda açık olsun diye durum
    /// üst görünümdedir (karar 53).
    @Binding var isMenuPresented: Bool
    let menuItems: () -> [PopoverMenu.Item]
    let actions: Actions

    var body: some View {
        HoverReader { isHovered in
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    HStack(alignment: .center, spacing: Theme.Spacing.xs) {
                        title
                        rowActions(showsHoverActions: isHovered || isMenuPresented)
                    }
                    if !isExpanded { preview }
                    metadata
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: actions.toggle)
                if isExpanded {
                    AgentHistoryDetailCard(
                        entry: entry,
                        onResume: actions.resume,
                        onCopyCommand: actions.copyCommand,
                        onRevealPath: actions.revealPath,
                        onExport: actions.export
                    )
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.sm)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered && !isExpanded ? Theme.bgElevated.opacity(Self.hoverTint) : Color.clear)
            .onRightClick { isMenuPresented = true }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline).allowsHitTesting(false)
            }
        }
    }

    private static let hoverTint = 0.55
    private static let roleOpacity = 0.85

    private var title: some View {
        Text(entry.title)
            .font(Theme.Typography.ui(.base, weight: .medium))
            .foregroundStyle(Theme.textPrimary)
            .lineLimit(isExpanded ? 2 : 1)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(entry.title)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(entry.title), \(isExpanded ? "collapse" : "expand")")
            .accessibilityAction { actions.toggle() }
    }

    private func rowActions(showsHoverActions: Bool) -> some View {
        HStack(spacing: Theme.Spacing.xxs) {
            if showsHoverActions {
                IconButton(systemName: "play", label: "Resume session", size: .body, weight: .medium, action: actions.resume)
                    .disabled(entry.resumeCommand == nil)
                IconButton(systemName: "terminal", label: "Copy resume command", size: .body, weight: .medium, action: actions.copyCommand)
                    .disabled(entry.resumeCommand == nil)
            }
            IconButton(
                systemName: isExpanded ? "chevron.up" : "chevron.down",
                label: isExpanded ? "Hide details" : "Show details", size: .body, weight: .medium,
                action: actions.toggle
            )
            IconButton(systemName: "ellipsis", label: "Session actions", size: .body, weight: .medium) {
                isMenuPresented.toggle()
            }
            .popover(isPresented: $isMenuPresented, arrowEdge: .bottom) {
                PopoverMenu(items: menuItems(), dismiss: { isMenuPresented = false })
            }
        }
        .fixedSize()
    }

    /// "**Agent**: son tur metni" — iki satır, satır sonları boşluğa iner.
    /// Tur yoksa eski tek metin önizlemesi, o da yoksa yer tutucu.
    private var preview: some View {
        let latest = entry.recentTurns.last
        let body = (latest?.text ?? entry.preview)?
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        let text: Text
        if let body, !body.isEmpty {
            let role = latest.map { $0.role == .user ? "You" : "Agent" }
            text = role.map {
                Text($0).fontWeight(.semibold).foregroundColor(Theme.textPrimary.opacity(Self.roleOpacity))
                    + Text(": \(body)")
            } ?? Text(body)
        } else {
            text = Text("No conversation preview available")
        }
        return text
            .font(Theme.Typography.ui(.body))
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "✳ Claude · 52 msgs · 3 subagents · 1h ago · opus-4-1" — sabit öğeler
    /// kısalmaz, sığmazsa önce model, sonra sağlayıcı adı kırpılır.
    private var metadata: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ProviderIcon(provider: entry.provider, size: .label)
            Text(entry.provider.rawValue.capitalized).lineLimit(1).layoutPriority(-1)
            if entry.messageCount > 0 {
                separator
                Text("\(entry.messageCount) msgs").monospacedDigit().fixedSize()
            }
            if !entry.subagents.isEmpty {
                separator
                Text("\(entry.subagents.count) \(entry.subagents.count == 1 ? "subagent" : "subagents")")
                    .fixedSize()
            }
            separator
            Text(RelativeTimeFormatter.label(entry.updatedAt)).fixedSize()
            if let model = entry.modelLabel {
                separator
                Text(model).lineLimit(1).truncationMode(.tail).layoutPriority(-2).help(model)
            }
        }
        .font(Theme.Typography.ui(.label))
        .foregroundStyle(Theme.textSecondary)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var separator: some View {
        Text("·").foregroundStyle(Theme.textMuted).fixedSize().accessibilityHidden(true)
    }
}
