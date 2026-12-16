import Foundation
import LumiKit

/// `.claude.json`'dan profile yalnız BİLİNÇLİ kullanıcı yapılandırması iner
/// (karar 190; Orca `claude-profile-state.ts`). `oauthAccount`, `userID` ve
/// tanınmayan her durum hesaba özeldir — bilinmeyen anahtarın paylaşılması bir
/// hesabın kimliğini diğerine taşıyabilirdi.
///
/// Lumi iyileştirmesi: Orca `apiKeyHelper`'ı burada paylaşıyor (settings'te
/// ise özel sayıyor); Lumi iki yerde de özel tutar. Eski global `env`'in auth
/// girdileri de settings'teki gibi süzülür.
enum ClaudeProfileState {
    static let sharedConfigKeys: [String] = [
        "installMethod", "autoUpdates", "autoUpdatesProtectedForNative", "theme", "verbose",
        "preferredNotifChannel", "shiftEnterKeyBindingInstalled", "editorMode", "hasUsedBackslashReturn",
        "autoCompactEnabled", "autoScrollEnabled", "showTurnDuration", "externalEditorContext",
        "showMessageTimestamps", "diffTool", "env", "todoFeatureEnabled", "showExpandedTodos",
        "briefTranscript", "diffSidebarOpen", "messageIdleNotifThresholdMs", "autoConnectIde",
        "autoInstallIdeExtension", "fileCheckpointingEnabled", "terminalProgressBarEnabled",
        "showStatusInTerminalTab", "taskCompleteNotifEnabled", "inputNeededNotifEnabled",
        "agentPushNotifEnabled", "respectGitignore", "claudeInChromeDefaultEnabled",
        "hasCompletedClaudeInChromeOnboarding", "lspRecommendationDisabled", "lspRecommendationNeverPlugins",
        "copyFullResponse", "copyOnSelect", "leftArrowOpensAgents", "defaultToAgentsView",
        "prStatusFooterEnabled", "remoteControlAtStartup", "autoUploadSessions",
        "autoAddRemoteControlDaemonWorker", "remoteDialogSeen", "workflowSizeGuideline", "favoritePlugins",
        "preferTmuxOverIterm2", "codeReviewLastEffort", "codeReviewLastMaxFindings",
        "bypassPermissionsModeAccepted", "mcpServers",
    ]

    /// Proje başına paylaşılanlar — klasör güven onayı dahil (aynı klasöre
    /// başka hesapla girince "Do you trust…" yeniden sorulmasın).
    static let sharedProjectKeys: [String] = [
        "allowedTools", "mcpContextUris", "mcpServers", "enabledMcpjsonServers",
        "disabledMcpjsonServers", "hasClaudeMdExternalIncludesApproved", "hasTrustDialogAccepted",
    ]

    // MARK: - Seçim (saf)

    static func shared(_ source: [String: Any]) -> [String: Any] {
        var result = select(source, keys: sharedConfigKeys)
        if let env = result["env"] as? [String: Any] {
            result["env"] = env.filter { !ClaudeProfileSettings.isPrivateEnvEntry($0.key, $0.value) }
        }
        if let projects = source["projects"] as? [String: Any] {
            var sharedProjects: [String: Any] = [:]
            for (path, entry) in projects {
                guard let entry = entry as? [String: Any] else { continue }
                let selected = select(entry, keys: sharedProjectKeys)
                if !selected.isEmpty { sharedProjects[path] = selected }
            }
            if !sharedProjects.isEmpty { result["projects"] = sharedProjects }
        }
        if source["hasCompletedOnboarding"] as? Bool == true { result["hasCompletedOnboarding"] = true }
        if let responses = source["customApiKeyResponses"] as? [String: Any],
           let rejected = (responses["rejected"] as? [Any])?.compactMap({ $0 as? String }), !rejected.isEmpty {
            result["customApiKeyResponses"] = ["rejected": rejected]
        }
        return result
    }

    private static func select(_ source: [String: Any], keys: [String]) -> [String: Any] {
        var result: [String: Any] = [:]
        for key in keys where source[key] != nil { result[key] = source[key] }
        return result
    }

    // MARK: - Birleştirme (saf)

    /// Profilin kendi anahtarları korunur; paylaşılanlar üstüne yazılır.
    static func merge(current: [String: Any], shared: [String: Any]) -> [String: Any] {
        var config = current
        for (key, value) in shared {
            switch key {
            case "hasCompletedOnboarding":
                if current[key] == nil { config[key] = true }
            case "customApiKeyResponses":
                config[key] = mergeRejected(current[key], value)
            case "projects":
                config[key] = mergeProjects(current[key], value)
            case "mcpServers":
                if let own = current[key] as? [String: Any], let incoming = value as? [String: Any] {
                    config[key] = own.merging(incoming) { _, new in new }
                } else {
                    config[key] = value
                }
            default:
                config[key] = value
            }
        }
        return config
    }

    private static func mergeProjects(_ current: Any?, _ incoming: Any) -> Any? {
        guard let incoming = incoming as? [String: Any] else { return current }
        if current != nil, !(current is [String: Any]) { return current }
        var projects = current as? [String: Any] ?? [:]
        for (path, entry) in incoming {
            guard let entry = entry as? [String: Any] else { continue }
            let own = projects[path]
            if own != nil, !(own is [String: Any]) { continue }
            var merged = (own as? [String: Any] ?? [:]).merging(entry) { _, new in new }
            // Profilde verilmiş güven geri alınmaz.
            if (own as? [String: Any])?["hasTrustDialogAccepted"] as? Bool == true {
                merged["hasTrustDialogAccepted"] = true
            }
            projects[path] = merged
        }
        return projects
    }

    private static func mergeRejected(_ current: Any?, _ incoming: Any) -> Any? {
        guard let incomingRejected = (incoming as? [String: Any])?["rejected"] as? [Any] else { return current }
        if current != nil, !(current is [String: Any]) { return current }
        var object = current as? [String: Any] ?? [:]
        var rejected = object["rejected"] as? [Any] ?? []
        let seen = Set(rejected.compactMap { $0 as? String })
        rejected += incomingRejected.compactMap { $0 as? String }.filter { !seen.contains($0) }
        object["rejected"] = rejected
        return object
    }

    // MARK: - Dosya

    static func sync(source: URL, target: URL) throws -> ClaudeProfileOutcome {
        if ClaudeProfileFiles.isSymbolicLink(target) { return .userOwned }
        let shared: [String: Any]
        switch ClaudeProfileFiles.readObject(source) {
        case .absent: return .absent
        case let .present(object): shared = Self.shared(object)
        case .unreadable: throw ClaudeProfileLocations.refusal("your Claude state (.claude.json) is unreadable")
        }
        if !ClaudeProfileFiles.exists(target),
           try ClaudeProfileFiles.publishWithoutOverwrite(
               try ClaudeProfileFiles.encode(merge(current: [:], shared: shared)), to: target, mode: 0o600
           ) {
            return .synced
        }
        return try update(target, with: shared)
    }

    private static func update(_ target: URL, with shared: [String: Any]) throws -> ClaudeProfileOutcome {
        for _ in 0 ..< 3 {
            guard let current = ClaudeProfileFiles.readObject(target).value else {
                throw ClaudeProfileLocations.refusal("the account's .claude.json is unreadable")
            }
            let merged = merge(current: current, shared: shared)
            if ClaudeProfileFiles.isEqual(current, merged) { return .unchanged }
            guard ClaudeProfileFiles.isEqual(current, ClaudeProfileFiles.readObject(target).value) else { continue }
            try ClaudeProfileFiles.writeAtomically(try ClaudeProfileFiles.encode(merged), to: target, mode: 0o600)
            return .merged
        }
        throw ClaudeProfileLocations.refusal("the account's .claude.json kept changing")
    }

    /// Profilin `oauthAccount` bloğu (kimlik gösterimi; token taşımaz).
    static func oauthAccount(in stateFile: URL) -> [String: Any]? {
        ClaudeProfileFiles.readObject(stateFile).value?["oauthAccount"] as? [String: Any]
    }
}
