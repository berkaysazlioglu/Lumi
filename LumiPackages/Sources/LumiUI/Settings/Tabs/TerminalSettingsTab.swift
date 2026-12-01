import LumiKit
import SwiftUI

/// Terminal fontu, caret'i ve terminal davranışları — anlık uygulanır (karar 3).
struct TerminalSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .terminal

    private static var fontFamilyWidth: CGFloat { Theme.scaled(260) }
    private static var fontSizeWidth: CGFloat { Theme.scaled(140) }

    @Shell private var shell

    init() {}

    private var current: AppConfig { shell.settings.current }

    var body: some View {
        SettingsPage(tab: Self.tab, description: "Font, cursor and how terminals behave. Changes apply instantly.") {
            SettingsSection(title: "Font & Cursor", icon: "textformat") {
                LumiField(title: "Font Family", hint: "Monospace fonts installed on this Mac") {
                    fontFamilyDropdown
                }
                LumiField(title: "Font Size", hint: AppConfig.terminalFontSizeHint) {
                    fontSizeStepper
                }
                LumiField(title: "Cursor Shape", hint: "Caret shape in every terminal") {
                    LumiSegmented(
                        options: TerminalCursorShape.allCases.map { .init(value: $0, label: $0.displayLabel) },
                        selection: Binding(
                            get: { TerminalCursorShape.parse(current.terminalCursorStyle) },
                            set: { shell.settings.setTerminalCursorStyle($0) }
                        )
                    )
                }
                SettingsToggleField(
                    "Cursor Blink",
                    hint: "Blink the caret in every terminal",
                    isOn: Binding(
                        get: { current.terminalCursorBlink },
                        set: { shell.settings.setTerminalCursorBlink($0) }
                    ),
                    isLast: true
                )
            }
            SettingsSection(title: "Behavior", icon: "slider.horizontal.3") {
                behaviorFields
            }
        }
    }

    @ViewBuilder
    private var behaviorFields: some View {
        SettingsToggleField(
            "Auto-Minimize on Send",
            hint: "Minimize a chat while the assistant works on your message; "
                + "bring it back when it finishes or waits for input.",
            isOn: Binding(
                get: { current.autoMinimizeOnSend },
                set: { shell.settings.setAutoMinimizeOnSend($0) }
            )
        )
        SettingsToggleField(
            "Link Actions",
            hint: "Click a path or URL in the terminal to choose what happens with it. "
                + "Turning this off leaves plain clicks to the terminal; ⌘-click and "
                + "⇧⌘-click still open links.",
            isOn: Binding(
                get: { current.terminalLinkActionsEnabled },
                set: { shell.settings.setTerminalLinkActionsEnabled($0) }
            )
        )
        SettingsToggleField(
            "Agent Status Hooks",
            hint: "Install Lumi hooks into Claude Code and Codex so working / waiting / idle "
                + "come straight from the agent. Turning this off removes the hooks and falls "
                + "back to terminal-title heuristics.",
            isOn: Binding(
                get: { current.agentHooksEnabled },
                set: { shell.settings.setAgentHooksEnabled($0) }
            ),
            isLast: true
        )
    }

    private var fontFamilyDropdown: some View {
        LumiDropdown(
            options: TerminalFontFamilyOptions.make(
                installed: LumiFonts.availableMonospaceFamilies,
                current: current.terminalFontFamily
            ).map { .init(value: $0.value, label: $0.label) },
            selection: Binding(
                get: { current.terminalFontFamily },
                set: { shell.settings.setTerminalFontFamily($0) }
            )
        )
        .frame(width: Self.fontFamilyWidth, alignment: .leading)
        .accessibilityLabel("Terminal font family")
    }

    private var fontSizeStepper: some View {
        Stepper(
            "\(current.terminalFontSize) px",
            value: Binding(
                get: { current.terminalFontSize },
                set: { shell.settings.setTerminalFontSize($0) }
            ),
            in: AppConfig.terminalFontSizeRange
        )
        .font(Theme.Typography.bodyMono)
        .foregroundStyle(Theme.textPrimary)
        .frame(width: Self.fontSizeWidth, alignment: .leading)
        .accessibilityLabel("Terminal font size")
        .accessibilityValue("\(current.terminalFontSize) points")
    }
}

#if DEBUG
#Preview("Terminal") {
    SettingsTabPreview(.terminal)
}
#endif
