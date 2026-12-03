import LumiKit
import LumiState
import SwiftUI

/// Sağlayıcı başına kullanım göstergesi anahtarları + otomatik yenileme
/// (karar 32).
struct UsageSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .usage

    @Shell private var shell

    init() {}

    private var indicators: UsageIndicators { shell.settings.current.usageIndicators }

    var body: some View {
        SettingsPage(
            tab: Self.tab,
            description: "Show a usage button in the top bar for each provider you use."
        ) {
            SettingsSection(title: "Indicators", icon: "gauge.with.dots.needle.bottom.50percent") {
                InfoCard(
                    "A provider you turn off is not shown and is never queried — no requests "
                        + "are made for it, manual or automatic. Claude usage is read from your "
                        + "Claude subscription; Codex usage is read from your signed-in Codex CLI. "
                        + "DeepSeek has no usage or limit endpoint — only the account balance is shown."
                )
                .padding(.bottom, Theme.Spacing.xxl)
                ForEach(AgentProvider.allCases, id: \.self) { provider in
                    indicatorToggle(for: provider)
                }
                deepSeekToggle
            }
            SettingsSection(title: "Auto-Refresh", icon: "arrow.clockwise") {
                InfoCard(
                    "When enabled, Lumi re-checks your limits every interval — but only while "
                        + "you're actively using your Mac (recent keyboard/mouse input). It never "
                        + "runs while the Mac is asleep."
                )
                .padding(.bottom, Theme.Spacing.xxl)
                SettingsToggleField(
                    "Auto-Refresh",
                    hint: "Re-check usage automatically while you're active",
                    isOn: Binding(
                        get: { shell.settings.current.usageAutoRefresh.enabled },
                        set: { value in updateAutoRefresh { $0.enabled = value } }
                    ),
                    isLast: true
                ) {
                    intervalPicker
                }
                statusRows
            }
        }
    }

    /// Topbar popover'ının alt bilgisiyle AYNI bileşen (refactor 7.9): durum
    /// sırası `UsageStore.statusKind`'da bir kez kararlaştırılır.
    @ViewBuilder
    private var statusRows: some View {
        let providers = indicators.enabledProviders
        if !providers.isEmpty || indicators.deepseek {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                ForEach(providers, id: \.self) { provider in
                    if let store = shell.usage[provider] {
                        UsageStatusRow(kind: store.statusKind, provider: store.provider)
                    }
                }
                if indicators.deepseek {
                    UsageStatusRow(kind: shell.deepSeekBalance.statusKind)
                }
            }
            .padding(.top, Theme.Spacing.xxl)
        }
    }

    /// DeepSeek BAKİYE göstergesi (karar 75) — sağlayıcı listesinin dışında:
    /// yüzde değil para gösterir ve anahtar kurulu değilse hiç çizilmez. Bu
    /// yüzden anahtar yokken açılamaz (açıksa kapatılabilir kalır).
    private var deepSeekToggle: some View {
        let isAvailable = (shell.customModels.deepSeek != nil) || indicators.deepseek
        return SettingsToggleField(
            "DeepSeek Balance",
            hint: (shell.customModels.deepSeek != nil)
                ? "Show your DeepSeek account balance in the top bar"
                : "Needs a DeepSeek model with an API key — add one in Settings ▸ Agent ▸ Models",
            isOn: Binding(
                get: { indicators.deepseek },
                set: { value in shell.settings.updateUsageIndicators { $0.deepseek = value } }
            ),
            isLast: true
        )
        .settingsEnabled(isAvailable)
    }

    private func indicatorToggle(for provider: AgentProvider) -> some View {
        SettingsToggleField(
            provider.displayName,
            hint: "Show \(provider.displayName) usage in the top bar",
            isOn: Binding(
                get: { indicators.isEnabled(provider) },
                set: { value in
                    shell.settings.updateUsageIndicators { $0 = $0.setting(value, for: provider) }
                }
            )
        )
    }

    private var intervalPicker: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("Check interval")
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textMuted)
            LumiSegmented(
                options: UsageAutoRefresh.allowedIntervals.map {
                    .init(value: $0, label: UsageAutoRefresh.intervalLabel($0))
                },
                selection: Binding(
                    get: { shell.settings.current.usageAutoRefresh.intervalMinutes },
                    set: { value in updateAutoRefresh { $0.intervalMinutes = value } }
                )
            )
        }
        .padding(.top, Theme.Spacing.xs)
    }

    private func updateAutoRefresh(
        _ mutate: @escaping @Sendable (inout UsageAutoRefresh) -> Void
    ) {
        shell.settings.updateUsageAutoRefresh(mutate)
    }
}

#if DEBUG
#Preview("Usage") {
    SettingsTabPreview(.usage)
}
#endif
