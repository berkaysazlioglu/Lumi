import LumiKit
import LumiState
import SwiftUI

/// Pencerenin kök view'ı (Faz 6.1).
///
/// Tek parametresi kayıt defteridir; **tüm store'lar, köprüler ve aksiyonlar
/// `@Environment(\.shell)`'den gelir** — eski 15 parametreli prop-drilling
/// (RootView → HeaderBar → RepoTabStrip, `usageStores`'un iki yoldan taşınması)
/// tamamen kalktı. Kurulum `RootViewFactory`'dedir:
///
/// ```swift
/// NSHostingView(rootView: RootView(registries: registries).environment(\.shell, context))
/// ```
public struct RootView: View {
    private let registries: ShellRegistries

    public init(registries: ShellRegistries) {
        self.registries = registries
    }

    @Shell private var shell

    public var body: some View {
        Group {
            if shell.dialogs.isOnboardingActive {
                OnboardingView(store: shell.onboarding)
            } else {
                AppShellView(registries: registries)
            }
        }
        .preferredColorScheme(.dark)
        // Karar 169: sistemin kalın scrollbar'ı hiçbir listede çizilmez.
        .lumiScrollIndicators()
    }
}

/// Kabuğun iskeleti: header + (sol panel · route · sağ panel) + alt bar + overlay host.
///
/// Hiçbir özel görünüm adı geçmez — panel öğeleri, orta alan ve overlay'ler
/// registry'den gelir (Faz 6.2/6.3/6.5).
struct AppShellView: View {
    let registries: ShellRegistries

    @Shell private var shell

    var body: some View {
        VStack(spacing: 0) {
            // Focus mode: header gizlenir, hover-reveal bar (overlay) devralır
            if !shell.layout.isFocusMode {
                HeaderBarView(registry: registries.toolbar)
                Rectangle()
                    .fill(Theme.border)
                    .frame(height: Theme.scaled(1))
            }
            HStack(spacing: 0) {
                PanelHostView(slot: .left, registry: registries.panels)
                ContentRouterView(registry: registries.routes)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                PanelHostView(slot: .right, registry: registries.panels)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Karar 125: panel sürüklemesi orta alanı belli bir genişliğin
            // altına indiremez — sınır kabuğun o anki genişliğinden hesaplanır.
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { shell.layout.containerWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in
                        shell.layout.containerWidth = width
                    }
            })
            // Alt bar (karar 43): focus mode'da header gibi gizlenir.
            if !shell.layout.isFocusMode {
                StatusBarView(registry: registries.toolbar)
            }
        }
        .background(Theme.bgDeep)
        .overlay {
            OverlayHost(registry: registries.overlays)
        }
    }
}

/// Orta alanın çözümlenemeyen route'u: route `.none` (yükleme öncesi) ya da
/// diskte kalmış, artık kayıtlı olmayan bir route kimliği.
///
/// Kullanıcı buraya normal akışta düşmez — son checkout kapanınca ve hiçbir
/// şey hatırlanmıyorken route All Terminals'a döner (karar 119'un evi). Yine
/// de gelinirse çıkmaz değildir: iki kapı All Terminals ve ⌘O'dur. Eski
/// "Open a repo and start a terminal" metni karar 65 (Projects) ve karar 108
/// (serbest terminal) öncesindendi.
public struct WelcomeView: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        VStack(spacing: Theme.Spacing.lg) {
            Text("Lumi")
                .font(Theme.Typography.mono(.display, weight: .semibold))
                .foregroundStyle(Theme.accentPrimary)
            Text("Pick a project or see all of your terminals")
                .font(Theme.Typography.mono(.base))
                .foregroundStyle(Theme.textMuted)
            HStack(spacing: Theme.Spacing.md) {
                Button(AllTerminalsRoute.title) {
                    shell.navigation.setRoute(AllTerminalsRoute.route)
                }
                .buttonStyle(.bordered)
                Button("Go to Project") {
                    shell.dialogs.isRepoSelectorOpen = true
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentVivid)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
#Preview("WelcomeView") {
    WelcomeView()
        .frame(width: 640, height: 400)
        .background(Theme.bgDeep)
        .environment(\.shell, ShellContext.preview())
}
#endif
