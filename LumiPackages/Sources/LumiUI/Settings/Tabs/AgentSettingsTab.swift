import LumiKit
import LumiState
import SwiftUI

/// Ajan ayarları: Claude model kısayolları (karar 121), Claude modları (karar 142) ve Claude Code'u başka
/// sunuculara yönlendiren model kayıtları (karar 177 — DeepSeek dahil) ve yerel Ollama modelleri (karar 178).
struct AgentSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .agent

    @Shell private var shell

    init() {}

    var body: some View {
        SettingsPage(
            tab: Self.tab,
            description: "Default model and effort, Claude model shortcuts, Claude mods and models from other servers for new terminals."
        ) {
            SettingsSection(title: "Claude Models", icon: "cpu") {
                // Karar 208 — top bar'daki Model | Effort kontrolüyle aynı ayar.
                LumiField(
                    title: "Default Model",
                    hint: "Model for every new Claude terminal (claude --model …). "
                        + "Default adds nothing; the New Claude model shortcuts below still "
                        + "open their own model."
                ) {
                    LumiSegmented(
                        options: ([nil] + ClaudeModelAlias.allCases).map {
                            .init(value: $0, label: $0?.displayName ?? "Default")
                        },
                        selection: Binding(
                            get: { shell.settings.current.claudeDefaultModel },
                            set: { shell.settings.setClaudeDefaultModel($0) }
                        )
                    )
                    .accessibilityLabel("Default model for new Claude terminals")
                }
                LumiField(
                    title: "Default Effort",
                    hint: "Effort for every new Claude terminal, model shortcuts included "
                        + "(claude --effort …). Default adds nothing."
                ) {
                    LumiSegmented(
                        options: ([nil] + ClaudeEffortLevel.allCases).map {
                            .init(value: $0, label: $0?.displayName ?? "Default")
                        },
                        selection: Binding(
                            get: { shell.settings.current.claudeDefaultEffort },
                            set: { shell.settings.setClaudeDefaultEffort($0) }
                        )
                    )
                    .accessibilityLabel("Default effort for new Claude terminals")
                }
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
            ModelsSettingsSection()
            OllamaSettingsSection()
        }
    }
}

#if DEBUG
#Preview("Agent") {
    SettingsTabPreview(.agent)
}
#endif
