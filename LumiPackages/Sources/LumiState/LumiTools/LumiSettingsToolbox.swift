import Foundation
import LumiKit

/// `LumiSettingsTools`'un yürütücüsü (karar 155). Ayarlar `LumiSetting.all`
/// izin listesinden okunur/yazılır; yazım önce TÜM değerleri doğrular, biri
/// geçersizse hiçbir şey değişmez. `config.json` değişiklikleri tek
/// `SettingsStore.apply`'da toplanır — yan etkiler (menü, hook, gösterge…)
/// arayüzden yapılan değişiklikle aynı yoldan tetiklenir.
@MainActor
public final class LumiSettingsToolbox: OrchestratorToolHandling {
    private let settings: SettingsStore
    private let layout: LayoutStore
    private let usageStores: @MainActor () -> [AgentProvider: UsageStore]
    private let deepSeekBalance: @MainActor () -> DeepSeekBalanceStore?

    public init(
        settings: SettingsStore,
        layout: LayoutStore,
        usageStores: @escaping @MainActor () -> [AgentProvider: UsageStore] = { [:] },
        deepSeekBalance: @escaping @MainActor () -> DeepSeekBalanceStore? = { nil }
    ) {
        self.settings = settings
        self.layout = layout
        self.usageStores = usageStores
        self.deepSeekBalance = deepSeekBalance
    }

    public func call(name: String, arguments: Data) async -> OrchestratorToolResult {
        let args = LumiToolSupport.arguments(arguments)
        switch name {
        case LumiSettingsTools.getSettings: return getSettings()
        case LumiSettingsTools.updateSettings: return updateSettings(args)
        case LumiSettingsTools.getUsage: return await getUsage(args)
        default: return .failure("Unknown tool \(name).")
        }
    }

    // MARK: - get_settings / update_settings

    private func getSettings() -> OrchestratorToolResult {
        var rows: [String: Any] = [:]
        for setting in LumiSetting.all {
            rows[setting.key] = ["value": read(setting), "accepts": setting.kind.accepts]
        }
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(["settings": rows]))
    }

    private func read(_ setting: LumiSetting) -> Any {
        switch setting.storage {
        case .config(let read, _): return read(settings.current).json
        case .layout(let read, _): return read(layout).json
        }
    }

    private func updateSettings(_ args: [String: Any]) -> OrchestratorToolResult {
        guard let patch = args["settings"] as? [String: Any], !patch.isEmpty else {
            return .failure("settings is required: an object of key → value. See get_settings.")
        }
        let catalog = Dictionary(uniqueKeysWithValues: LumiSetting.all.map { ($0.key, $0) })
        var changes: [(setting: LumiSetting, value: LumiSettingValue)] = []
        var problems: [String] = []
        for key in patch.keys.sorted() {
            guard let setting = catalog[key] else {
                problems.append("\(key): not a setting an agent can change")
                continue
            }
            guard let value = setting.kind.validated(patch[key] as Any) else {
                problems.append("\(key): expected \(OrchestratorToolFormat.inline(setting.kind.accepts))")
                continue
            }
            changes.append((setting, value))
        }
        guard problems.isEmpty else {
            return .failure("Nothing was changed. " + problems.joined(separator: "; ") + ".")
        }
        apply(changes)
        let summary = changes.map { "\($0.setting.key) = \(OrchestratorToolFormat.inline(read($0.setting)))" }
        return OrchestratorToolResult(text: "Updated: " + summary.joined(separator: ", ") + ".")
    }

    private func apply(_ changes: [(setting: LumiSetting, value: LumiSettingValue)]) {
        var configWrites: [@Sendable (inout AppConfig) -> Void] = []
        for change in changes {
            let value = change.value
            switch change.setting.storage {
            case .config(_, let write):
                configWrites.append { write(&$0, value) }
            case .layout(_, let write):
                write(layout, value)
            }
        }
        guard !configWrites.isEmpty else { return }
        let writes = configWrites
        settings.apply { config in
            for write in writes { write(&config) }
        }
    }

    // MARK: - get_usage

    private func getUsage(_ args: [String: Any]) async -> OrchestratorToolResult {
        let stores = usageStores()
        let balance = deepSeekBalance()
        if args["refresh"] as? Bool == true {
            for store in stores.values where store.isEnabled { await store.refresh() }
            if let balance, balance.isEnabled { await balance.refresh() }
        }
        var payload: [String: Any] = [:]
        for provider in AgentProvider.allCases {
            guard let store = stores[provider] else { continue }
            payload[provider.rawValue] = Self.usage(store)
        }
        if let balance { payload["deepseek"] = Self.balance(balance) }
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(payload))
    }

    private static func usage(_ store: UsageStore) -> [String: Any] {
        guard store.isEnabled else { return ["indicator": "off"] }
        var row: [String: Any] = [:]
        if let error = store.errorMessage { row["error"] = error }
        guard let snapshot = store.snapshot else {
            if row.isEmpty { row["note"] = "not loaded yet; call again with refresh: true" }
            return row
        }
        row["fetchedAt"] = ISO8601DateFormatter().string(from: snapshot.fetchedAt)
        row["limits"] = snapshot.limits.map { limit -> [String: Any] in
            var entry: [String: Any] = ["label": limit.rawLabel]
            if let percent = limit.window.percentUsed { entry["percentUsed"] = percent }
            if !limit.window.resetsRaw.isEmpty { entry["resets"] = limit.window.resetsRaw }
            return entry
        }
        return row
    }

    private static func balance(_ store: DeepSeekBalanceStore) -> [String: Any] {
        guard store.isEnabled else { return ["indicator": "off"] }
        var row: [String: Any] = [:]
        if let error = store.errorMessage { row["error"] = error }
        if let balance = store.balance {
            row["balances"] = balance.accounts.map { account -> [String: Any] in
                var entry: [String: Any] = ["currency": account.currency]
                if let total = account.total { entry["total"] = "\(total)" }
                return entry
            }
        }
        return row
    }
}
