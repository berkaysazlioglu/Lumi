import SwiftUI

/// Settings modal'ının kabuğu (Faz 7.3): karartma + panel + navigasyon +
/// içerik anahtarı. 820 satırlık `SettingsView` burada ~100 satıra indi;
/// sekmelerin gövdeleri `Settings/Tabs/` altında yaşar ve her biri
/// ihtiyacı olan store'u `@Shell`'den okur.
///
/// Kaydetme modeli: macOS anlık uygulama (karar 3) — Save/Cancel footer'ı YOK.
struct SettingsShell: View {
    /// En uzun sekme adı ("Notifications") tek satıra sığmalı — 180'de son
    /// harf alt satıra düşüyordu (karar 55 kullanıcı düzeltmesi).
    private static var navigationWidth: CGFloat { Theme.scaled(200) }

    @Shell private var shell

    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        // Karar 183: panel pencereden türer; ölçüm karartmanın dışında.
        GeometryReader { proxy in
            let size = SettingsPanelGeometry.panelSize(
                in: proxy.size,
                inset: SettingsPanelGeometry.inset
            )
            ModalOverlay(onDismiss: close) {
                panel.frame(width: size.width, height: size.height)
            }
        }
        // Karar 56: popover'daki "Manage Accounts…" paneli doğrudan ilgili
        // sekmede açar; istek bir kez tüketilir.
        .onAppear(perform: applyRequestedTab)
        // Karar 102: panel açıkken menüden `About Lumi` / `Settings…` gelirse
        // de istenen sekmeye geçilir.
        .onChange(of: shell.dialogs.requestedSettingsTab) { _, _ in applyRequestedTab() }
        // Panel hangi yoldan açılırsa açılsın (menü, alt bar dişlisi, usage
        // popover'ı) diskteki taze değeri gösterir — elle düzenlenmiş
        // `config.json` olay üretmez.
        .task { await shell.settings.refresh() }
    }

    private var badgedTabs: Set<SettingsTab> {
        shell.appUpdate.availableRelease == nil ? [] : [.about]
    }

    private func applyRequestedTab() {
        if let raw = shell.dialogs.consumeRequestedSettingsTab(),
           let tab = SettingsTab(rawValue: raw) {
            selectedTab = tab
        }
    }

    private var panel: some View {
        Panel(variant: .modal) {
            VStack(spacing: 0) {
                header
                divider
                HStack(spacing: 0) {
                    SettingsNav(selection: $selectedTab, badgedTabs: badgedTabs)
                        .frame(width: Self.navigationWidth)
                    Rectangle()
                        .fill(Theme.border)
                        .frame(width: Theme.Stroke.hairline)
                    content
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Settings")
                .font(Theme.Typography.mono(.headline, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            IconButton(
                systemName: "xmark",
                label: "Close settings",
                side: Theme.scaled(28),
                cornerRadius: Theme.Radius.md,
                action: close
            )
        }
        .padding(.horizontal, Theme.Spacing.xxl)
        .padding(.vertical, Theme.Spacing.xl)
    }

    private var divider: some View {
        Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
    }

    private var content: some View {
        ScrollView {
            // Karar 183: geniş panelde form satırları uzamaz; sütun ortalanır.
            selectedTab.content
                .frame(maxWidth: SettingsPanelGeometry.contentMaxWidth, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.xxxl)
                .padding(.vertical, Theme.Spacing.xxl)
                .frame(maxWidth: .infinity)
        }
        // Sekme başına ayrı kaydırma: uzun bir sekmenin dibinden kısa bir
        // sekmeye geçince içerik görünür alanın dışında kalıyordu.
        .id(selectedTab)
    }

    /// Üstte Settings'e ait bir onay açıksa (hesap silme, proje yolu kaldırma)
    /// Esc / dışarı tıklama önce onu kapatır, Settings açık kalır.
    private func close() {
        shell.dialogs.dismissSettings()
    }
}

#if DEBUG
#Preview("SettingsShell") {
    SettingsShell()
        .frame(width: 900, height: 700)
        .environment(\.shell, ShellContext.preview())
}
#endif
