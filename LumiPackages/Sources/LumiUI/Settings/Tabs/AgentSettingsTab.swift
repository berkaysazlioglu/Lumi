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
            description: "Claude model shortcuts, Claude mods and models from other servers for new terminals."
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
