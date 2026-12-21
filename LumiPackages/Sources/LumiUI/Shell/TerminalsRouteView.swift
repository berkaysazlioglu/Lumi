import LumiKit
import LumiState
import SwiftUI

/// Terminal yüzeyi route'larının içeriği (Faz 6.3 — eski `RootView.repoContent`).
///
/// Minimize şeridi, boş durum ve maximized ⇄ grid seçimi route'un İÇ
/// meselesidir; kabuk yalnız "hangi route" sorusunu bilir.
///
/// Karar 103: aynı görünüm hem repo route'unu hem All Terminals'ı çizer —
/// fark yalnız `TerminalScope`'tadır. Grid, maximize, minimize, kapatma ve
/// Edit modu kapsamın intent'lerine gider; All Terminals'ta kartlar checkout
/// etiketini taşır. All Terminals boşken iki kare buton durur (karar 119):
/// `Add Project Root` ve seçili konumda (varsayılan `~`) serbest Claude
/// terminali açan `New Claude` (karar 108).
public struct TerminalsRouteView: View {
    private let scope: TerminalScope?

    @Shell private var shell

    /// Repo route'u (`ContentRouteID.terminals`) — `nil` = açık tab yok.
    public init(repoPath: String?) {
        self.scope = repoPath.map(TerminalScope.repo)
    }

    public init(scope: TerminalScope) {
        self.scope = scope
    }

    public var body: some View {
        if let scope {
            content(scope)
                .padding(Theme.Spacing.lg)
                .environment(\.terminalCheckoutLabels, checkoutLabels(for: scope))
                // Karar 120: iki kapsamda da (repo + All Terminals) aynı kapı.
                .environment(\.terminalProjectColors, shell.terminalProjectColors)
        } else {
            WelcomeView()
        }
    }

    /// Karar 207: route yalnız YAPIYI okur (hangi kartlar, hangi sırada).
    /// Durum, başlık, seçim ve dikkat her kartın kendi hücresinden okunur —
    /// bir terminalin değişimi route'u ve öteki kartları yeniden hesaplatmaz.
    @ViewBuilder
    private func content(_ scope: TerminalScope) -> some View {
        let visible = shell.terminals.visibleIDs(in: scope)
        let maximizedID = shell.layout.maximizedTerminal(in: scope)
        VStack(spacing: Theme.Spacing.md) {
            if shell.terminals.hasMinimized(in: scope) {
                MinimizedTerminalsStrip(scope: scope)
            }
            if visible.isEmpty {
                emptyState(scope)
            } else if let maximizedID, visible.contains(maximizedID) {
                MaximizedTerminalHost(id: maximizedID, otherIDs: visible.filter { $0 != maximizedID }, scope: scope)
            } else {
                gridView(visible, scope: scope)
            }
        }
    }

    private func gridView(_ visible: [TerminalID], scope: TerminalScope) -> some View {
        TerminalGridView(
            terminalIDs: visible,
            layout: shell.layout.gridLayout(for: scope),
            viewProvider: shell.viewProvider,
            onFocus: { shell.terminals.focus($0) },
            onMinimize: { shell.terminals.minimize($0) },
            onMaximize: { shell.layout.maximize($0, in: scope) },
            onClose: { shell.terminals.close($0) },
            isArranging: shell.layout.isArranging(in: scope),
            onSwap: { shell.terminals.swap($0, $1, in: scope) },
            onEndArranging: { shell.toggleArrangingTerminals(in: scope) },
            onArrangeFocusLost: { shell.layout.endArranging() }
        )
    }

    @ViewBuilder
    private func emptyState(_ scope: TerminalScope) -> some View {
        if scope == .all {
            EmptyStatePlaceholder("No terminals yet", density: .full) {
                allTerminalsStartTiles
            }
        } else if scope.customViewID != nil {
            // Karar 135: boş view yoktur — görünür kart yoksa hepsi minimize'dır.
            EmptyStatePlaceholder("All terminals in this view are minimized", density: .full)
        } else {
            // Topbar ile aynı split-button (DRY): chevron dropdown'u açar.
            EmptyStatePlaceholder("No terminals in this repo", density: .full) {
                ScopedNewTerminalButton(scope: scope)
            }
        }
    }

    /// Karar 119: projeler kökü onboarding'den kalktı — projesiz kullanıcının
    /// iki başlangıç kapısı.
    private var allTerminalsStartTiles: some View {
        HStack(spacing: Theme.Spacing.lg) {
            TileButton("Add Project Root", action: { Task { await shell.addProjectRoot() } }) {
                Image(systemName: "folder.badge.plus")
                    .font(Theme.Typography.ui(.display))
            }
            TileButton(
                "New Claude",
                subtitle: NewTerminalMenu.locationLabel(shell: shell, scope: .all).map { "in \($0)" },
                action: {
                    shell.spawnTerminal(in: .all, command: AgentProvider.claude.launchCommand)
                }
            ) {
                ProviderIcon(provider: .claude, size: .display)
            }
        }
        .padding(.top, Theme.Spacing.md)
    }

    /// Yalnız All Terminals ve Custom View'lar etiket taşır — repo görünümünde
    /// her kart aynı checkout'tadır.
    private func checkoutLabels(for scope: TerminalScope) -> [String: String] {
        guard scope.repoPath == nil else { return [:] }
        let paths = shell.terminals.checkoutPaths
        return Dictionary(uniqueKeysWithValues: paths.map { ($0, shell.checkoutLabel(for: $0)) })
    }
}

/// Minimize şeridi: tıklama yalnız restore eder, odak vermez. Çiplerin
/// başlığı / durumu burada okunur — route'un kendisi bunlara bağlanmaz.
private struct MinimizedTerminalsStrip: View {
    let scope: TerminalScope
    @Shell private var shell

    var body: some View {
        TerminalChipStrip(label: "Minimized:", items: shell.terminals.minimizedTerminals(in: scope)) {
            shell.terminals.restore($0)
        }
    }
}

/// Maximize edilen terminal + altındaki çipler; kendi terminallerinin
/// hücrelerini okur.
private struct MaximizedTerminalHost: View {
    let id: TerminalID
    let otherIDs: [TerminalID]
    let scope: TerminalScope
    @Shell private var shell

    var body: some View {
        if let cell = shell.terminals.cell(for: id) {
            MaximizedTerminalView(
                maximized: cell.meta,
                others: otherIDs.compactMap { shell.terminals.meta(for: $0) },
                isStalled: cell.isStalled,
                isAwaitingDecision: cell.isAwaitingDecision,
                needsAttention: cell.needsAttention,
                viewProvider: shell.viewProvider,
                onSwitch: { shell.layout.maximize($0, in: scope) },
                onMinimize: { shell.terminals.minimize($0) },
                onClose: { shell.terminals.close($0) },
                onRestore: { shell.layout.restoreMaximize(in: scope) }
            )
        }
    }
}
