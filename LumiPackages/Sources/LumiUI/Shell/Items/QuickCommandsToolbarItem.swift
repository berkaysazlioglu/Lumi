import LumiKit
import SwiftUI

/// Aktif checkout'un hızlı komutları (karar 96 — Orca `Run` split-button
/// paritesi). Üretim bölgesinde grid ayarı + New <Provider>'ın SOLUNDA durur.
///
/// Start App doluysa `▶ Start App | ⌄`: sol yarı arka planda başlatır, chevron
/// diğer komutları ve yönetimi açar. Boşsa tek bir `⚡ Actions ⌄` butonu
/// listeyi açar. Çerçeveli ve dolgusuzdur — birincil CTA (mor New <Provider>)
/// ile yarışmasın. Dar pencerede metinler düşer (`ToolbarDensity.compact`).
///
/// Başlatma sürerken ve hemen ardından (`QuickCommandStore.launchSettle`)
/// Start App kapalıdır: karar 93 `open -n` şart koştuğu için çift tık
/// uygulamanın iki kopyasını açıyordu.
public struct QuickCommandsToolbarItem: View {
    @Shell private var shell
    @Environment(\.toolbarDensity) private var density
    @State private var isMenuOpen = false

    public init() {}

    public var body: some View {
        if let target = QuickCommandTarget.active(in: shell) {
            control(target)
                .toolbarControlOutline()
                .popover(isPresented: $isMenuOpen, arrowEdge: .bottom) {
                    PopoverMenu(
                        items: QuickCommandMenu.items(target: target, shell: shell),
                        dismiss: { isMenuOpen = false }
                    )
                }
        }
    }

    @ViewBuilder
    private func control(_ target: QuickCommandTarget) -> some View {
        if let startApp = QuickCommandMenu.startApp(target: target, shell: shell) {
            HStack(spacing: 0) {
                startAppButton(startApp, target: target)
                Rectangle()
                    .fill(Theme.border)
                    .frame(width: Theme.Stroke.hairline, height: Theme.Spacing.lg)
                    .accessibilityHidden(true)
                Button { isMenuOpen.toggle() } label: {
                    ToolbarChevron()
                        .padding(.horizontal, Theme.Spacing.sm)
                        .frame(height: TopBarMetrics.controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ToolbarControlStyle.outlined())
                .help("More actions")
                .accessibilityLabel("More actions")
            }
        } else {
            Button { isMenuOpen.toggle() } label: {
                ToolbarControlLabel(icon: "bolt", title: "Actions", showsTitle: density.showsLabels, hasChevron: true)
            }
            .buttonStyle(ToolbarControlStyle.outlined())
            .help("Project actions")
            .accessibilityLabel("Project actions")
        }
    }

    private func startAppButton(_ command: ProjectQuickCommand, target: QuickCommandTarget) -> some View {
        let isLaunching = shell.quickCommands.isLaunching(command, in: target.context)
        let name = target.context.name
        return Button {
            QuickCommandMenu.runStartApp(command, target: target, shell: shell)
        } label: {
            ToolbarControlLabel(
                icon: "play.fill",
                title: isLaunching ? "Starting…" : QuickCommandRole.startAppName,
                showsTitle: density.showsLabels
            )
        }
        .buttonStyle(ToolbarControlStyle.outlined())
        .disabled(target.isMissing || isLaunching)
        .help(isLaunching ? "Starting \(name)…" : "Start App in \(name) (runs in the background)")
        .accessibilityLabel(isLaunching ? "Starting \(name)" : "Start App in \(name)")
    }
}
