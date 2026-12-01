import LumiKit
import SwiftUI

/// Kabuğun kendi toolbar öğelerinin view'ları — descriptor'lar ve sıralar
/// `ShellToolbarItems`'tadır (kompozisyon verisi view'dan ayrık durur).

/// Bir panel yuvasının görünürlük toggle'ı (eski hamburger + git ikonu).
struct PanelToggleToolbarItem: View {
    let slot: PanelSlot
    let icon: String

    @Shell private var shell

    var body: some View {
        IconButton(
            systemName: icon,
            label: "\(slot.accessibilityName) panel",
            size: .body,
            weight: .regular,
            side: TopBarMetrics.controlHeight,
            role: .toggle,
            isActive: shell.layout.isSlotVisible(slot),
            action: { shell.layout.toggleSlot(slot) }
        )
        // `IconButton` toggle durumunu yalnız renkle söylüyor.
        .accessibilityValue(shell.layout.isSlotVisible(slot) ? "Shown" : "Hidden")
    }
}

private extension PanelSlot {
    /// Toggle'ın erişilebilirlik adı (ikon tek başına anlamsız).
    var accessibilityName: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .bottom: return "Bottom"
        case .innerRight: return "Orchestrator"
        }
    }
}

/// Logo + ürün adı (ince bar: 18×18 mascot + ad 12/600).
struct LogoToolbarItem: View {
    /// Dev (debug) build'de "dev", release'de "Lumi".
    static let appName: String = {
        #if DEBUG
        return "dev"
        #else
        return "Lumi"
        #endif
    }()

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            if let logo = LumiAssets.logo {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: Theme.Typography.Size.headline.scaledPoints,
                           height: Theme.Typography.Size.headline.scaledPoints)
                    .accessibilityHidden(true)
            }
            Text(Self.appName)
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
        }
    }
}

/// Focus mode toggle (chrome'u gizler; hover-reveal bar devralır).
struct FocusModeToolbarItem: View {
    @Shell private var shell

    var body: some View {
        IconButton(
            systemName: "arrow.up.left.and.arrow.down.right",
            label: "Focus mode",
            size: .body,
            weight: .regular,
            side: TopBarMetrics.controlHeight,
            role: .toggle,
            isActive: shell.layout.isFocusMode,
            action: { shell.layout.toggleFocusMode() }
        )
        .accessibilityValue(shell.layout.isFocusMode ? "On" : "Off")
    }
}

/// Ayarlar overlay'ini açar (alt bar, sol grup — karar 43).
struct SettingsToolbarItem: View {
    @Shell private var shell

    var body: some View {
        IconButton(
            systemName: "gearshape",
            label: "Settings",
            size: .label,
            weight: .regular,
            side: StatusBarMetrics.controlHeight,
            role: .toggle,
            isActive: shell.dialogs.isSettingsOpen,
            action: { shell.dialogs.isSettingsOpen = true }
        )
    }
}
