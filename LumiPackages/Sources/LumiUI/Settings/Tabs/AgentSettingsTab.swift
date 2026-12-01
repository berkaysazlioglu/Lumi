import LumiKit
import LumiState
import SwiftUI

/// Ajan ayarları: Claude model kısayolları (karar 121), Claude modları (karar 142), orchestrator Activity özetleri (karar 114) ve ek ajan arka
/// uçları (karar 54 — DeepSeek'i Claude Code CLI'ı üzerinden çalıştıran env).
struct AgentSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .agent

    @Shell private var shell

    init() {}

    var body: some View {
        SettingsPage(
            tab: Self.tab,
            description: "Claude model shortcuts, Claude mods and extra agent backends for new terminals."
        ) {
            SettingsSection(title: "Claude Models", icon: "cpu") {
                SettingsToggleField(
                    "Model Shortcuts",
                    hint: "Lists New Claude Fable, Opus, Sonnet and Haiku at the top of the New Claude "
                        + "dropdown. Each starts Claude Code with that model alias (claude --model …), "
                        + "always the latest model of that family.",
                    isOn: Binding(
                        get: { shell.settings.current.claudeModelShortcutsEnabled },
                        set: { shell.settings.setClaudeModelShortcutsEnabled($0) }
                    ),
                    isLast: true
                )
            }
            ClaudeModsSettingsSection()
            SectionHeader(title: "Orchestrator", icon: OrchestratorToolbarItem.iconName)
                .padding(.bottom, Theme.Spacing.md)
            LumiField(
                title: "Activity Summaries",
                hint: "When an agent finishes a turn you haven't seen, or stops to ask for a decision, "
                    + "a short summary appears in the orchestrator's Activity panel. Long replies are "
                    + "summarized with Claude haiku. Only runs after you have used the orchestrator.",
                isLast: true
            ) {
                LumiToggleSwitch(
                    isOn: Binding(
                        get: { shell.settings.current.orchestratorDigestsEnabled },
                        set: { shell.settings.setOrchestratorDigestsEnabled($0) }
                    ),
                    label: "Orchestrator activity summaries"
                )
            }
            .padding(.bottom, Theme.Spacing.xxl)
            DeepSeekSettingsSection()
        }
    }
}

#if DEBUG
#Preview("Agent") {
    SettingsTabPreview(.agent)
}
#endif
