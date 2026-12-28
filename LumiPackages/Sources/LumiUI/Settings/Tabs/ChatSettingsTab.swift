import LumiKit
import SwiftUI

/// Terminal kartlarının chat görünümü (karar 214; Orca Settings ▸ Chat UI) —
/// anlık uygulanır.
struct ChatSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .chat

    @Shell private var shell

    init() {}

    private var config: AppConfig { shell.settings.current }
    private var chat: TerminalChatPreferences { config.chat }

    var body: some View {
        SettingsPage(tab: Self.tab, description: "How the chat view of Claude and Codex terminals looks and behaves.") {
            SettingsSection(title: "Default View", icon: "rectangle.on.rectangle") { defaultViewFields }
            SettingsSection(title: "Appearance", icon: "textformat.size") { appearanceFields }
            SettingsSection(title: "Behavior", icon: "slider.horizontal.3") { behaviorFields }
        }
    }

    // MARK: - Varsayılan görünüm

    @ViewBuilder
    private var defaultViewFields: some View {
        // Karar 195
        SettingsToggleField(
            "Open Claude in Chat View",
            hint: "New and restored Claude terminals start in the chat view instead of the "
                + "terminal. The chat button in each card header still switches between the two.",
            isOn: Binding(
                get: { config.claudeChatViewByDefault },
                set: { shell.settings.setClaudeChatViewByDefault($0) }
            )
        )
        SettingsToggleField(
            "Open Codex in Chat View",
            hint: "New and restored Codex terminals start in the chat view.",
            isOn: binding(\.opensCodexByDefault),
            isLast: true
        )
    }

    // MARK: - Görünüm

    @ViewBuilder
    private var appearanceFields: some View {
        LumiField(title: "Text Size", hint: "Messages, activity and the message box") {
            LumiStepper(
                value: binding(\.textSize), range: TerminalChatPreferences.textSizeRange,
                format: Self.pixels, label: "Chat text size"
            )
        }
        LumiField(title: "Code Text Size", hint: "Code blocks, commands and tool output") {
            LumiStepper(
                value: binding(\.codeSize), range: TerminalChatPreferences.codeSizeRange,
                format: Self.pixels, label: "Chat code text size"
            )
        }
        LumiField(title: "Line Height", hint: "Line spacing in message paragraphs and lists") {
            // Adımlayıcı tam sayılarla çalışır: değer onda birler olarak taşınır.
            LumiStepper(
                value: lineHeightTenths, range: Self.lineHeightRange, format: { String(format: "%.1f", Double($0) / Self.tenths) },
                label: "Chat line height"
            )
        }
        LumiField(title: "Width", hint: "Limits how wide messages and the message box get", isLast: true) {
            LumiSegmented(
                options: TerminalChatPreferences.Width.allCases.map { .init(value: $0, label: $0.settingsLabel) },
                selection: binding(\.width)
            )
            .accessibilityLabel("Chat width")
        }
    }

    private nonisolated static let tenths = 10.0
    private static let lineHeightRange = Int((TerminalChatPreferences.lineHeightRange.lowerBound * tenths).rounded())
        ... Int((TerminalChatPreferences.lineHeightRange.upperBound * tenths).rounded())

    private var lineHeightTenths: Binding<Int> {
        Binding(
            get: { Int((chat.lineHeight * Self.tenths).rounded()) },
            set: { value in shell.settings.updateChat { $0.lineHeight = Double(value) / Self.tenths } }
        )
    }

    private static func pixels(_ size: Int) -> String { "\(size) px" }

    // MARK: - Davranış

    @ViewBuilder
    private var behaviorFields: some View {
        LumiField(title: "Send Messages With", hint: "The other Return combinations add a new line") {
            LumiSegmented(
                options: TerminalChatPreferences.SendShortcut.allCases.map { .init(value: $0, label: $0.settingsLabel) },
                selection: binding(\.sendShortcut)
            )
            .accessibilityLabel("Send messages with")
        }
        SettingsToggleField(
            "Queue Follow-Ups",
            hint: "Hold messages and attachments you send while the agent works until its turn ends. "
                + "⌘⏎ does the opposite for one message; with an empty box it sends the first queued message now.",
            isOn: binding(\.queuesFollowUps)
        )
        SettingsToggleField(
            "Scroll to Latest When Sending",
            hint: "Follow the reply when you send a message, even if you had scrolled up.",
            isOn: binding(\.scrollsToLatestOnSend)
        )
        SettingsToggleField(
            "Mark New Messages",
            hint: "Mark where new messages start when you come back to a chat.",
            isOn: binding(\.marksNewMessages)
        )
        SettingsToggleField(
            "File Changes per Turn",
            hint: "List the changed files and their line counts below each finished turn.",
            isOn: binding(\.showsTurnFileChanges),
            isLast: true
        )
    }

    /// Yazım anındaki TAZE config'in üzerine yazar.
    private func binding<Value: Sendable>(
        _ path: WritableKeyPath<TerminalChatPreferences, Value> & Sendable
    ) -> Binding<Value> {
        Binding(
            get: { chat[keyPath: path] },
            set: { value in shell.settings.updateChat { $0[keyPath: path] = value } }
        )
    }
}

extension TerminalChatPreferences.Width {
    var settingsLabel: String {
        switch self {
        case .comfortable: "Comfortable"
        case .wide: "Wide"
        case .full: "Full"
        }
    }
}

extension TerminalChatPreferences.SendShortcut {
    var settingsLabel: String {
        switch self {
        case .enter: "⏎"
        case .commandEnter: "⌘⏎"
        case .shiftEnter: "⇧⏎"
        }
    }
}

#if DEBUG
#Preview("Chat") {
    SettingsTabPreview(.chat)
}
#endif
