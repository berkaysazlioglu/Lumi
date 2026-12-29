import LumiKit
import SwiftUI

/// Checkout kartı: satır + ajan listesini tek zeminde toplar; açık olan
/// checkout'un kartı zemin ve çerçeveyle vurgulanır (karar 51).
struct SidebarCheckoutCard<Content: View>: View {
    var isActive = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(.vertical, Theme.Spacing.xxs)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .fill(isActive ? Theme.textPrimary.opacity(0.10) : .clear)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .strokeBorder(isActive ? Theme.textSecondary.opacity(0.45) : .clear, lineWidth: Theme.Stroke.hairline)
                .allowsHitTesting(false)
        }
    }
}

/// Daraltılmış ajan listesinin satırdaki özeti: en acil durum + sayı.
struct SidebarAgentSummary {
    let state: AgentActivityState
    let count: Int
}

/// Checkout satırı: ikon · ad · dal etiketi, sağda özet ve aksesuar.
///
/// `accessory` satır düğmesinin dışındadır (tıklar karışmaz) ve hover bilgisini
/// alır: yerelde sekme kapatma yalnız hover/aktifken görünür. `action == nil`
/// iken satır tıklanmaz ve hover zemini çizilmez — aydınlanan satır
/// tıklanabilir demektir (`HoverReader`).
struct SidebarCheckoutRow<Accessory: View>: View {
    private let systemImage: String
    private let title: String
    private let branch: String?
    private let isActive: Bool
    private let isMissing: Bool
    private let agentSummary: SidebarAgentSummary?
    private let help: String
    private let accessibilityLabel: String
    private let action: (() -> Void)?
    private let menu: SidebarRowMenu?
    private let accessory: (_ isHovering: Bool) -> Accessory

    /// `isMissing`: klasörü gitmiş checkout — satır pasiftir ve özetin yerini
    /// `Missing` alır.
    init(
        systemImage: String,
        title: String,
        branch: String? = nil,
        isActive: Bool = false,
        isMissing: Bool = false,
        agentSummary: SidebarAgentSummary? = nil,
        help: String,
        accessibilityLabel: String,
        action: (() -> Void)?,
        menu: SidebarRowMenu? = nil,
        @ViewBuilder accessory: @escaping (_ isHovering: Bool) -> Accessory = { _ in EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.branch = branch
        self.isActive = isActive
        self.isMissing = isMissing
        self.agentSummary = agentSummary
        self.help = help
        self.accessibilityLabel = accessibilityLabel
        self.action = action
        self.menu = menu
        self.accessory = accessory
    }

    var body: some View {
        HoverReader { isHovering in
            HStack(spacing: 0) {
                SidebarRowButton(accessibilityLabel: accessibilityLabel, action: action) { label }
                    .disabled(isMissing)
                accessory(isHovering)
                    .padding(.trailing, Theme.Spacing.sm)
                    .padding(.vertical, Theme.Spacing.xs)
            }
            .fixedSize(horizontal: false, vertical: true)
            // Aktif checkout'un kartı zaten vurgulu; diğerleri ajan
            // satırlarıyla aynı hover zeminini alır.
            .background(isHovering && !isActive && action != nil ? Theme.bgElevated : Color.clear)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .help(help)
        .sidebarRowMenu(menu)
    }

    private var label: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: systemImage)
                .foregroundStyle(Theme.textMuted)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.Typography.labelMono)
                .foregroundStyle(isActive ? Theme.accentPrimary : Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let branch {
                Text(branch)
                    .font(Theme.Typography.captionMono)
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            trailingSummary
        }
        .padding(.leading, Theme.Spacing.xl)
        .padding(.trailing, Theme.Spacing.sm)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    /// Sağ uç: eksik uyarısı ya da (liste daraltıldığında) toplu durum + sayı.
    @ViewBuilder
    private var trailingSummary: some View {
        if isMissing {
            Text("Missing").font(Theme.Typography.captionMono).foregroundStyle(Theme.warning)
        } else if let agentSummary {
            HStack(spacing: Theme.Spacing.xs) {
                AgentActivityIcon(state: agentSummary.state, size: .caption)
                Text("\(agentSummary.count)").font(Theme.Typography.captionMono).foregroundStyle(Theme.textMuted)
            }
        }
    }
}

/// Birden çok ajanı olan checkout'un "N agents" daraltıcısı.
struct SidebarAgentListToggle: View {
    let count: Int
    let isCollapsed: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Theme.Spacing.xs) {
                Text("\(count) agents")
                    .font(Theme.Typography.captionMono)
                    .foregroundStyle(Theme.textMuted)
                Spacer(minLength: 0)
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(Theme.Typography.captionMono)
                    .foregroundStyle(Theme.textMuted)
            }
            .padding(.leading, Theme.Spacing.xxl + Theme.Spacing.md)
            .padding(.trailing, Theme.Spacing.sm)
            .padding(.vertical, Theme.Spacing.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCollapsed ? "Show agents" : "Hide agents")
    }
}

#if DEBUG
#Preview("SidebarCheckoutCard") {
    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
        SidebarCheckoutCard(isActive: true) {
            SidebarCheckoutRow(
                systemImage: "house", title: "main", branch: "main", isActive: true,
                help: "/Projects/lumi", accessibilityLabel: "Open lumi", action: {}
            )
            SidebarAgentListToggle(count: 2, isCollapsed: false, onToggle: {})
        }
        SidebarCheckoutCard {
            SidebarCheckoutRow(
                systemImage: "arrow.triangle.branch", title: "review", branch: "feat/review",
                agentSummary: SidebarAgentSummary(state: .running, count: 3),
                help: "/workspaces/review", accessibilityLabel: "review, feat/review", action: nil
            ) { _ in
                IconButton(systemName: "plus", label: "Open a terminal") {}
            }
        }
    }
    .padding(Theme.Spacing.lg)
    .frame(width: 300)
    .background(Theme.bgSurface)
}
#endif
