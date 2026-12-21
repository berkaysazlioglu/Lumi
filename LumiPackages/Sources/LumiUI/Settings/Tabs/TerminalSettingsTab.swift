import LumiKit
import SwiftUI

/// Terminal fontu, caret'i ve terminal davranışları — anlık uygulanır (karar 3).
struct TerminalSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .terminal

    private static var fontFamilyWidth: CGFloat { Theme.scaled(260) }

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
                // Karar 206
                SettingsToggleField(
                    "Font Ligatures",
                    hint: "Draw sequences like -> and != as joined glyphs when the font has them. "
                        + "Off draws terminals noticeably faster.",
                    isOn: Binding(
                        get: { current.terminalFontLigatures },
                        set: { shell.settings.setTerminalFontLigatures($0) }
                    )
                )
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
        // Karar 197
        LumiField(
            title: "Scroll Speed",
            hint: "How far one trackpad swipe or wheel notch moves a terminal — in the "
                + "scrollback and in apps that scroll themselves, like Claude Code."
        ) {
            LumiSegmented(
                options: AppConfig.terminalScrollSpeedSteps.map {
                    .init(value: $0, label: Self.scrollSpeedLabel($0))
                },
                selection: Binding(
                    get: { current.terminalScrollSpeed },
                    set: { shell.settings.setTerminalScrollSpeed($0) }
                )
            )
            .accessibilityLabel("Terminal scroll speed")
        }
        // Karar 195
        SettingsToggleField(
            "Open Claude in Chat View",
            hint: "New and restored Claude terminals start in the chat view instead of the "
                + "terminal. The chat button in each card header still switches between the two.",
            isOn: Binding(
                get: { current.claudeChatViewByDefault },
                set: { shell.settings.setClaudeChatViewByDefault($0) }
            )
        )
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

    /// Her aile listede (ve seçiliyken alanda) kendi yüzüyle çizilir:
    /// mono aileler adlarıyla birbirinden ayırt edilemiyordu.
    private var fontFamilyDropdown: some View {
        LumiDropdown(
            options: TerminalFontFamilyOptions.make(
                installed: LumiFonts.availableMonospaceFamilies,
                current: current.terminalFontFamily
            ).map { option in
                .init(
                    value: option.value,
                    label: option.label,
                    font: option.previewFamily.map { TerminalFontPreview.font(family: $0) }
                )
            },
            selection: Binding(
                get: { current.terminalFontFamily },
                set: { shell.settings.setTerminalFontFamily($0) }
            )
        )
        .frame(width: Self.fontFamilyWidth, alignment: .leading)
        .accessibilityLabel("Terminal font family")
    }

    /// `0.25×`, `1×`, `1.5×` — gereksiz sıfırlar yazılmaz.
    static func scrollSpeedLabel(_ speed: Double) -> String {
        String(format: "%g×", speed)
    }

    /// Native `Stepper` yerine Lumi'nin adımlayıcısı: değer okların arasında,
    /// alanlarla aynı kabukta.
    private var fontSizeStepper: some View {
        LumiStepper(
            value: Binding(
                get: { current.terminalFontSize },
                set: { shell.settings.setTerminalFontSize($0) }
            ),
            range: AppConfig.terminalFontSizeRange,
            format: { "\($0) px" },
            label: "Terminal font size"
        )
    }
}

#if DEBUG
#Preview("Terminal") {
    SettingsTabPreview(.terminal)
}
#endif
