import Foundation
import LumiKit

/// Doğrulanmış ayar değeri — actor sınırını geçebilen tek biçim.
enum LumiSettingValue: Sendable, Equatable {
    case bool(Bool)
    case int(Int)
    case number(Double)
    case text(String)

    var json: Any {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value
        case .number(let value): return value
        case .text(let value): return value
        }
    }

    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    var int: Int? { if case .int(let value) = self { value } else { nil } }
    var number: Double? { if case .number(let value) = self { value } else { nil } }
    var text: String? { if case .text(let value) = self { value } else { nil } }
}

/// Bir ajanın okuyup değiştirebildiği ayarların kapalı listesi (karar 155).
///
/// İzin listesidir: buraya yazılmayan anahtar ne okunur ne yazılır. Dışarıda
/// kalanlar bilinçlidir — sırlar ve hesaplar, bu Mac'i dışarı açanlar (remote,
/// hub), kod çalıştıranlar (hızlı komut, `sessionTrigger`, `claudeMods`,
/// `agentHooksEnabled`) ve Lumi'nin iç defterleri.
struct LumiSetting: Sendable {
    /// Kabul edilen değerin biçimi; doğrulama buradan yapılır.
    enum Kind: Sendable {
        case bool
        case int(ClosedRange<Int>)
        case intChoice([Int])
        case numberChoice([Double])
        case choice([String])
        case text(maxLength: Int)

        var accepts: Any {
            switch self {
            case .bool: return "true | false"
            case .int(let range): return "integer \(range.lowerBound)–\(range.upperBound)"
            case .intChoice(let values): return values
            case .numberChoice(let values): return values
            case .choice(let values): return values
            case .text(let maxLength): return "text (up to \(maxLength) characters)"
            }
        }

        /// Doğrulanmış, tipi kesin değer; uymuyorsa `nil`.
        func validated(_ raw: Any) -> LumiSettingValue? {
            switch self {
            case .bool:
                return Self.bool(raw).map(LumiSettingValue.bool)
            case .int(let range):
                return Self.int(raw).flatMap { range.contains($0) ? .int($0) : nil }
            case .intChoice(let values):
                return Self.int(raw).flatMap { values.contains($0) ? .int($0) : nil }
            case .numberChoice(let values):
                guard Self.bool(raw) == nil, let number = (raw as? NSNumber)?.doubleValue else { return nil }
                return values.first { abs($0 - number) < 0.0001 }.map(LumiSettingValue.number)
            case .choice(let values):
                return (raw as? String).flatMap { values.contains($0) ? .text($0) : nil }
            case .text(let maxLength):
                return (raw as? String).flatMap { $0.count <= maxLength ? .text($0) : nil }
            }
        }

        /// JSON `true`/`false` — `1` bool sayılmaz.
        private static func bool(_ raw: Any) -> Bool? {
            guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }

        private static func int(_ raw: Any) -> Int? {
            guard bool(raw) == nil, let number = raw as? NSNumber,
                  number.doubleValue == number.doubleValue.rounded() else { return nil }
            return number.intValue
        }
    }

    /// Değerin yaşadığı yer. `config.json` yazımı `ConfigService` actor'ında
    /// koşar (tek yazımda toplanır) — kapanışları bu yüzden izolasyonsuzdur;
    /// `ui-state` yazımı `LayoutStore`'un intent'idir.
    enum Storage: Sendable {
        case config(
            read: @Sendable (AppConfig) -> LumiSettingValue,
            write: @Sendable (inout AppConfig, LumiSettingValue) -> Void
        )
        case layout(
            read: @MainActor @Sendable (LayoutStore) -> LumiSettingValue,
            write: @MainActor @Sendable (LayoutStore, LumiSettingValue) -> Void
        )
    }

    let key: String
    let kind: Kind
    let storage: Storage

    // MARK: - Katalog

    @MainActor static let all: [LumiSetting] = [
        choice("aiProvider", AgentProvider.allCases.map(\.rawValue), { $0.aiProvider.rawValue }) {
            $0.aiProvider = AgentProvider(rawValue: $1) ?? $0.aiProvider
        },
        LumiSetting(key: "terminalFontSize", kind: .int(AppConfig.terminalFontSizeRange), storage: .config(
            read: { .int($0.terminalFontSize) }, write: { $0.terminalFontSize = $1.int ?? $0.terminalFontSize }
        )),
        LumiSetting(key: "terminalFontFamily", kind: .text(maxLength: 80), storage: .config(
            read: { .text($0.terminalFontFamily) }, write: { $0.terminalFontFamily = $1.text ?? $0.terminalFontFamily }
        )),
        choice("terminalCursorStyle", TerminalCursorShape.allCases.map(\.rawValue), { $0.terminalCursorStyle }) {
            $0.terminalCursorStyle = $1
        },
        bool("terminalCursorBlink", { $0.terminalCursorBlink }, { $0.terminalCursorBlink = $1 }),
        bool("terminalFontLigatures", { $0.terminalFontLigatures }, { $0.terminalFontLigatures = $1 }),
        LumiSetting(key: "terminalScrollSpeed", kind: .numberChoice(AppConfig.terminalScrollSpeedSteps), storage: .config(
            read: { .number($0.terminalScrollSpeed) },
            write: { config, value in
                guard let speed = value.number else { return }
                config.terminalScrollSpeed = AppConfig.normalizedTerminalScrollSpeed(speed)
            }
        )),
        bool("terminalLinkActionsEnabled", { $0.terminalLinkActionsEnabled }, { $0.terminalLinkActionsEnabled = $1 }),
        bool("autoMinimizeOnSend", { $0.autoMinimizeOnSend }, { $0.autoMinimizeOnSend = $1 }),
        bool("notifications.agentFinished", { $0.notifications.agentFinished }, { $0.notifications.agentFinished = $1 }),
        bool("notifications.needsInput", { $0.notifications.needsInput }, { $0.notifications.needsInput = $1 }),
        bool("notifications.sound", { $0.notifications.sound }, { $0.notifications.sound = $1 }),
        bool("usageIndicators.claude", { $0.usageIndicators.claude }, { $0.usageIndicators.claude = $1 }),
        bool("usageIndicators.codex", { $0.usageIndicators.codex }, { $0.usageIndicators.codex = $1 }),
        bool("usageIndicators.deepseek", { $0.usageIndicators.deepseek }, { $0.usageIndicators.deepseek = $1 }),
        bool("usageAutoRefresh.enabled", { $0.usageAutoRefresh.enabled }, { $0.usageAutoRefresh.enabled = $1 }),
        LumiSetting(key: "usageAutoRefresh.intervalMinutes", kind: .intChoice(UsageAutoRefresh.allowedIntervals), storage: .config(
            read: { .int($0.usageAutoRefresh.intervalMinutes) },
            write: { $0.usageAutoRefresh.intervalMinutes = $1.int ?? $0.usageAutoRefresh.intervalMinutes }
        )),
        choice("computerAwakeMode", ComputerAwakeMode.allCases.map(\.rawValue), { $0.computerAwakeMode.rawValue }) {
            $0.computerAwakeMode = ComputerAwakeMode(rawValue: $1) ?? $0.computerAwakeMode
        },
        choice("indexShortcutStyle", IndexShortcutStyle.allCases.map(\.rawValue), { $0.indexShortcutStyle.rawValue }) {
            $0.indexShortcutStyle = IndexShortcutStyle(rawValue: $1) ?? $0.indexShortcutStyle
        },
        bool("claudeModelShortcutsEnabled", { $0.claudeModelShortcutsEnabled }, { $0.claudeModelShortcutsEnabled = $1 }),
        // Karar 208: `default` = seçilmedi (Claude Code'un kendi varsayılanı).
        choice(
            "claudeDefaultModel",
            [LumiSetting.unsetChoice] + ClaudeModelAlias.allCases.map(\.rawValue),
            { $0.claudeDefaultModel?.rawValue ?? LumiSetting.unsetChoice }
        ) { $0.claudeDefaultModel = ClaudeModelAlias(rawValue: $1) },
        choice(
            "claudeDefaultEffort",
            [LumiSetting.unsetChoice] + ClaudeEffortLevel.allCases.map(\.rawValue),
            { $0.claudeDefaultEffort?.rawValue ?? LumiSetting.unsetChoice }
        ) { $0.claudeDefaultEffort = ClaudeEffortLevel(rawValue: $1) },
        bool("sidebarAgentsSortedByStatus", { $0.sidebarAgentsSortedByStatus }, { $0.sidebarAgentsSortedByStatus = $1 }),
        bool("claudeChatViewByDefault", { $0.claudeChatViewByDefault }, { $0.claudeChatViewByDefault = $1 }),
    ] + chat + layout

    /// Karar 214: Settings ▸ Chat.
    @MainActor private static let chat: [LumiSetting] = [
        bool("chat.opensCodexByDefault", { $0.chat.opensCodexByDefault }, { $0.chat.opensCodexByDefault = $1 }),
        int("chat.textSize", TerminalChatPreferences.textSizeRange, { $0.chat.textSize }, { $0.chat.textSize = $1 }),
        int("chat.codeSize", TerminalChatPreferences.codeSizeRange, { $0.chat.codeSize }, { $0.chat.codeSize = $1 }),
        LumiSetting(key: "chat.lineHeight", kind: .numberChoice(TerminalChatPreferences.lineHeightSteps), storage: .config(
            read: { .number($0.chat.lineHeight) },
            write: { config, value in
                guard let height = value.number else { return }
                config.chat.lineHeight = TerminalChatPreferences.normalizedLineHeight(height)
            }
        )),
        choice("chat.width", TerminalChatPreferences.Width.allCases.map(\.rawValue), { $0.chat.width.rawValue }) {
            $0.chat.width = TerminalChatPreferences.Width(rawValue: $1) ?? $0.chat.width
        },
        choice(
            "chat.sendShortcut", TerminalChatPreferences.SendShortcut.allCases.map(\.rawValue),
            { $0.chat.sendShortcut.rawValue }
        ) { $0.chat.sendShortcut = TerminalChatPreferences.SendShortcut(rawValue: $1) ?? $0.chat.sendShortcut },
        bool("chat.queuesFollowUps", { $0.chat.queuesFollowUps }, { $0.chat.queuesFollowUps = $1 }),
        bool("chat.scrollsToLatestOnSend", { $0.chat.scrollsToLatestOnSend }, { $0.chat.scrollsToLatestOnSend = $1 }),
        bool("chat.marksNewMessages", { $0.chat.marksNewMessages }, { $0.chat.marksNewMessages = $1 }),
        bool("chat.showsTurnFileChanges", { $0.chat.showsTurnFileChanges }, { $0.chat.showsTurnFileChanges = $1 }),
    ]

    @MainActor private static let layout: [LumiSetting] = [
        LumiSetting(key: "uiScale", kind: .numberChoice(LayoutStore.uiScaleSteps.map { Double($0) }), storage: .layout(
            read: { .number(Double($0.uiScale)) },
            write: { store, value in
                guard let scale = value.number else { return }
                store.setUIScale(CGFloat(scale))
            }
        )),
        LumiSetting(key: "uiFontFamily", kind: .choice(UIFontFamily.allCases.map(\.rawValue)), storage: .layout(
            read: { .text($0.uiFontFamily.rawValue) },
            write: { store, value in
                guard let family = value.text.flatMap(UIFontFamily.init(rawValue:)) else { return }
                store.setUIFontFamily(family)
            }
        )),
        panel("panels.left", .left),
        panel("panels.right", .right),
        autoReveal("panels.autoRevealLeft", .left),
        autoReveal("panels.autoRevealRight", .right),
    ]

    private static func bool(
        _ key: String,
        _ read: @escaping @Sendable (AppConfig) -> Bool,
        _ write: @escaping @Sendable (inout AppConfig, Bool) -> Void
    ) -> LumiSetting {
        LumiSetting(key: key, kind: .bool, storage: .config(
            read: { .bool(read($0)) },
            write: { config, value in
                guard let flag = value.bool else { return }
                write(&config, flag)
            }
        ))
    }

    private static func int(
        _ key: String, _ range: ClosedRange<Int>,
        _ read: @escaping @Sendable (AppConfig) -> Int,
        _ write: @escaping @Sendable (inout AppConfig, Int) -> Void
    ) -> LumiSetting {
        LumiSetting(key: key, kind: .int(range), storage: .config(
            read: { .int(read($0)) },
            write: { config, value in
                guard let number = value.int else { return }
                write(&config, number)
            }
        ))
    }

    /// Seçimsiz bırakılabilen ayarlarda "seçilmedi" değerinin adı (karar 208).
    static let unsetChoice = "default"

    private static func choice(
        _ key: String, _ values: [String],
        _ read: @escaping @Sendable (AppConfig) -> String,
        _ write: @escaping @Sendable (inout AppConfig, String) -> Void
    ) -> LumiSetting {
        LumiSetting(key: key, kind: .choice(values), storage: .config(
            read: { .text(read($0)) },
            write: { config, value in
                guard let text = value.text else { return }
                write(&config, text)
            }
        ))
    }

    private static func panel(_ key: String, _ slot: PanelSlot) -> LumiSetting {
        LumiSetting(key: key, kind: .bool, storage: .layout(
            read: { .bool($0.isSlotVisible(slot)) },
            write: { store, value in
                guard let visible = value.bool else { return }
                store.setSlotVisible(slot, visible)
            }
        ))
    }

    private static func autoReveal(_ key: String, _ slot: PanelSlot) -> LumiSetting {
        LumiSetting(key: key, kind: .bool, storage: .layout(
            read: { .bool($0.isAutoReveal(slot)) },
            write: { store, value in
                guard let enabled = value.bool else { return }
                store.setAutoReveal(slot, enabled)
            }
        ))
    }
}
