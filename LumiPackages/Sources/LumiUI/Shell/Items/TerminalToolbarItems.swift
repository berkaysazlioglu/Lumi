import LumiKit
import SwiftUI

/// Üretim bölgesi öğeleri (terminal feature'ının katkısı, Faz 6.4).
///
/// Grid ayarı, Edit ve `New <Provider>` **terminal yüzeyinde** (repo route'u
/// ya da All Terminals — karar 103) görünür; All Terminals'ta `New` serbest
/// terminali seçili konumda açar (karar 108). Descriptor'ların `isVisible`
/// kapısı `TerminalFeatureAssembly`'de yazılıdır; view'lar aynı koşulu
/// yapısal olarak tekrarlar (eski `if let active = shell.activeRepoPath`).
public struct GridSettingsToolbarItem: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let scope = shell.activeTerminalScope {
            GridSettingsControl(
                layout: shell.layout.gridLayout(for: scope),
                onChange: { shell.layout.setGridLayout($0, for: scope) }
            )
        }
    }
}

/// Terminal kartlarını elle sıralama modu (karar 97): `Edit` ↔ `Done`.
/// Yüzeyde sıralanacak en az iki terminal yoksa (gizliler dahil) çizilmez;
/// mod açıkken her durumda görünür ki çıkış kapısı kaybolmasın. Dar pencerede
/// yalnız ikonu kalır (`ToolbarDensity.compact`).
public struct ArrangeTerminalsToolbarItem: View {
    @Shell private var shell
    @Environment(\.toolbarDensity) private var density

    public init() {}

    public var body: some View {
        if let scope = shell.activeTerminalScope {
            let isArranging = shell.layout.isArranging(in: scope)
            if isArranging || shell.terminals.terminals(in: scope).count > 1 {
                Button { shell.toggleArrangingTerminals(in: scope) } label: {
                    ToolbarControlLabel(
                        icon: isArranging ? "checkmark" : "square.grid.2x2",
                        title: isArranging ? "Done" : "Edit",
                        showsTitle: density.showsLabels
                    )
                }
                .buttonStyle(ToolbarControlStyle.outlined)
                .foregroundStyle(isArranging ? Theme.accentPrimary : Theme.textSecondary)
                .toolbarControlOutline(isArranging ? Theme.accentPrimary : Theme.border)
                .help(isArranging ? "Finish arranging terminals (Esc)" : "Arrange terminals — drag a card onto another to swap")
                .accessibilityLabel(isArranging ? "Done arranging terminals" : "Arrange terminals")
            }
        }
    }
}

/// Birincil CTA (New <Provider>).
///
/// Karar 55: üretim ↔ durum ayracı (dikey çizgi + payı) kaldırıldı — bar üç
/// parçaya bölündüğünden grubun sonunu artık bölge sınırı işaret ediyor,
/// butonun sağındaki çizgi ve boşluk gereksizdi.
///
/// Dar pencerede (`ToolbarDensity.compact`) All Terminals'ın konum etiketi
/// (karar 108, 140 pt'ye kadar) düşer; konum dropdown'un `Open in` bölümünde
/// ve butonun ipucunda kalır. CTA'nın kendisi hiçbir kademede küçülmez.
public struct NewTerminalToolbarItem: View {
    @Shell private var shell
    @Environment(\.toolbarDensity) private var density

    public init() {}

    public var body: some View {
        if let scope = shell.activeTerminalScope {
            if density.showsLabels {
                ScopedNewTerminalButton(scope: scope)
            } else {
                compactButton(scope)
            }
        }
    }

    /// `ScopedNewTerminalButton`'ın konum etiketsiz hâli.
    private func compactButton(_ scope: TerminalScope) -> some View {
        let provider = shell.settings.current.aiProvider
        return NewTerminalButton(
            provider: provider,
            locationLabel: nil,
            onNewProvider: { shell.spawnTerminal(in: scope, command: provider.launchCommand) },
            items: NewTerminalMenu.items(shell: shell, scope: scope),
            modelItems: NewTerminalMenu.modelItems(shell: shell, scope: scope),
            locationItems: NewTerminalMenu.locationItems(shell: shell, scope: scope)
        )
        .help(NewTerminalMenu.locationLabel(shell: shell, scope: scope).map {
            "New \(provider.displayName) terminal in \($0)"
        } ?? "New \(provider.displayName) terminal")
    }
}
