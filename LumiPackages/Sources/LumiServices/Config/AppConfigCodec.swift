import Foundation
import LumiKit

/// `~/.lumi/config.json` kök nesnesi ↔ `AppConfig`.
/// İç içe bölümler kendi codec'lerine devredilir; bu dosya yalnız kök alanları
/// ve bölüm bağlantılarını tutar.
enum AppConfigCodec {
    static func decode(_ dict: [String: Any]?) -> AppConfig {
        var config = AppConfig.defaults
        guard let dict else { return config }

        if let value = dict["projectsRoot"] as? String {
            config.projectsRoot = value
        }
        config.onboardingCompleted = JSONValue.bool(dict["onboardingCompleted"])
            ?? LegacyProjectsRootMigration.hasRoot(config.projectsRoot)
        config.additionalPaths = AdditionalPathCodec.decodeList(dict["additionalPaths"])
        config.sidebarProjectPaths = decodeAbsoluteUniquePaths(dict["sidebarProjectPaths"])
        if let raw = dict["aiProvider"] as? String,
           let provider = AgentProvider(rawValue: raw) {
            config.aiProvider = provider
        }
        if let value = dict["theme"] as? String {
            config.theme = value
        }
        if let value = JSONValue.int(dict["terminalFontSize"]) {
            config.terminalFontSize = value
        }
        if let value = dict["terminalFontFamily"] as? String {
            config.terminalFontFamily = value
        }
        if let value = dict["terminalCursorStyle"] as? String {
            config.terminalCursorStyle = value
        }
        if let value = JSONValue.bool(dict["terminalCursorBlink"]) {
            config.terminalCursorBlink = value
        }
        if let value = JSONValue.double(dict["terminalScrollSpeed"]) {
            config.terminalScrollSpeed = AppConfig.normalizedTerminalScrollSpeed(value)
        }
        if let value = JSONValue.bool(dict["terminalFontLigatures"]) {
            config.terminalFontLigatures = value
        }
        config.notifications = NotificationSettingsCodec.decode(nested(dict, "notifications"))
        if let value = JSONValue.bool(dict["autoMinimizeOnSend"]) {
            config.autoMinimizeOnSend = value
        }
        config.sessionTrigger = SessionTriggerCodec.decode(nested(dict, "sessionTrigger"))
        config.usageAutoRefresh = UsageAutoRefreshCodec.decode(nested(dict, "usageAutoRefresh"))
        config.usageIndicators = UsageIndicatorsCodec.decode(nested(dict, "usageIndicators"))
        config.computerAwakeMode = ComputerAwakeMode.normalized(dict["computerAwakeMode"] as? String)
        if let value = JSONValue.bool(dict["lidSleepDisabledByLumi"]) {
            config.lidSleepDisabledByLumi = value
        }
        if let value = JSONValue.bool(dict["agentHooksEnabled"]) {
            config.agentHooksEnabled = value
        }
        if let value = JSONValue.bool(dict["terminalLinkActionsEnabled"]) {
            config.terminalLinkActionsEnabled = value
        }
        if let value = JSONValue.bool(dict["claudeModelShortcutsEnabled"]) {
            config.claudeModelShortcutsEnabled = value
        }
        // Karar 208: tanınmayan değer "seçilmedi" sayılır.
        config.claudeDefaultModel = (dict["claudeDefaultModel"] as? String).flatMap(ClaudeModelAlias.init(rawValue:))
        config.claudeDefaultEffort = (dict["claudeDefaultEffort"] as? String).flatMap(ClaudeEffortLevel.init(rawValue:))
        if let value = JSONValue.bool(dict["sidebarAgentsSortedByStatus"]) {
            config.sidebarAgentsSortedByStatus = value
        }
        if let value = JSONValue.bool(dict["claudeChatViewByDefault"]) {
            config.claudeChatViewByDefault = value
        }
        config.chat = ChatPreferencesCodec.decode(nested(dict, "chat"))
        config.claudeMods = (dict["claudeMods"] as? [String: Any])?
            .compactMapValues { JSONValue.bool($0) } ?? [:]
        config.hubSuspendedClaudeMods = (dict["hubSuspendedClaudeMods"] as? [String: Any])?
            .compactMapValues { JSONValue.bool($0) } ?? [:]
        config.claudeAccounts = ClaudeAccountCodec.decodeList(dict["claudeAccounts"])
        config.claudeAccountSelection = ClaudeAccountCodec.decodeSelection(
            dict["activeClaudeAccountId"], accounts: config.claudeAccounts
        )
        config.codexAccounts = CodexAccountCodec.decodeList(dict["codexAccounts"])
        config.codexAccountSelection = CodexAccountCodec.decodeSelection(
            dict["activeCodexAccountId"], accounts: config.codexAccounts
        )
        config.indexShortcutStyle = IndexShortcutStyle.normalized(
            dict["indexShortcutStyle"] as? String
        )
        config.workspaces = ProjectWorkspaceCodec.decodeList(dict["workspaces"])
        config.projectQuickCommands = QuickCommandCodec.decodeList(dict["projectQuickCommands"])
        config.projectFavoriteFiles = FavoriteFileCodec.decodeList(dict["projectFavoriteFiles"])
        config.projectAppearance = ProjectAppearanceCodec.decodeMap(dict["projectAppearance"])
        return config
    }

    static func overlay(_ config: AppConfig) -> [String: Any] {
        var overlay: [String: Any] = [
            "projectsRoot": config.projectsRoot,
            "onboardingCompleted": config.onboardingCompleted,
            "additionalPaths": AdditionalPathCodec.overlayList(config.additionalPaths),
            "sidebarProjectPaths": config.sidebarProjectPaths,
            "aiProvider": config.aiProvider.rawValue,
            "theme": config.theme,
            "terminalFontSize": config.terminalFontSize,
            "terminalFontFamily": config.terminalFontFamily,
            "terminalCursorStyle": config.terminalCursorStyle,
            "terminalCursorBlink": config.terminalCursorBlink,
            "terminalScrollSpeed": config.terminalScrollSpeed,
            "terminalFontLigatures": config.terminalFontLigatures,
            "notifications": NotificationSettingsCodec.overlay(config.notifications),
            "autoMinimizeOnSend": config.autoMinimizeOnSend,
            "sessionTrigger": SessionTriggerCodec.overlay(config.sessionTrigger),
            "usageAutoRefresh": UsageAutoRefreshCodec.overlay(config.usageAutoRefresh),
            "usageIndicators": UsageIndicatorsCodec.overlay(config.usageIndicators),
            "computerAwakeMode": config.computerAwakeMode.rawValue,
            "lidSleepDisabledByLumi": config.lidSleepDisabledByLumi,
            "agentHooksEnabled": config.agentHooksEnabled,
            "terminalLinkActionsEnabled": config.terminalLinkActionsEnabled,
            "claudeModelShortcutsEnabled": config.claudeModelShortcutsEnabled,
            "sidebarAgentsSortedByStatus": config.sidebarAgentsSortedByStatus,
            "claudeChatViewByDefault": config.claudeChatViewByDefault,
            "chat": ChatPreferencesCodec.overlay(config.chat),
            "claudeMods": config.claudeMods,
            "hubSuspendedClaudeMods": config.hubSuspendedClaudeMods,
            "claudeAccounts": ClaudeAccountCodec.overlayList(config.claudeAccounts),
            "codexAccounts": CodexAccountCodec.overlayList(config.codexAccounts),
            "indexShortcutStyle": config.indexShortcutStyle.rawValue,
            "workspaces": ProjectWorkspaceCodec.overlayList(config.workspaces),
            "projectQuickCommands": QuickCommandCodec.overlayList(config.projectQuickCommands),
            "projectFavoriteFiles": FavoriteFileCodec.overlayList(config.projectFavoriteFiles),
            "projectAppearance": ProjectAppearanceCodec.overlayMap(config.projectAppearance),
        ]
        // Sistem varsayılanı `null` olarak yazılır: anahtarı silmek, ham-dict
        // merge'inde eski seçimi diskte bırakırdı (karar 9).
        overlay["activeClaudeAccountId"] = config.claudeAccountSelection.accountID ?? NSNull()
        overlay["activeCodexAccountId"] = config.codexAccountSelection.accountID ?? NSNull()
        // Karar 208: "seçilmedi" de aynı gerekçeyle `null` yazılır.
        overlay["claudeDefaultModel"] = config.claudeDefaultModel?.rawValue ?? NSNull()
        overlay["claudeDefaultEffort"] = config.claudeDefaultEffort?.rawValue ?? NSNull()
        return overlay
    }

    /// Alt bölüm sözlüğü; yoksa/yanlış tipliyse nil → alt codec default döner.
    private static func nested(_ dict: [String: Any], _ key: String) -> [String: Any]? {
        dict[key] as? [String: Any]
    }

    private static func decodeAbsoluteUniquePaths(_ value: Any?) -> [String] {
        guard let values = value as? [Any] else { return [] }
        var seen = Set<String>()
        return values.compactMap { value in
            guard let path = value as? String,
                  !path.isEmpty,
                  (path as NSString).isAbsolutePath,
                  seen.insert(path).inserted else { return nil }
            return path
        }
    }
}
