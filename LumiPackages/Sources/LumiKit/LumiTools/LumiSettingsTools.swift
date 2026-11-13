import Foundation

/// Ayar araçları (karar 155): Lumi'nin ayarlarını okuma/değiştirme ve kota
/// göstergelerini okuma. Yalnız izinli anahtarlar açıktır — sırlar, hesaplar,
/// bu Mac'i dışarı açan ve kod çalıştıran ayarlar hiçbir araçtan geçmez.
public enum LumiSettingsTools {
    public static let getSettings = "get_settings"
    public static let updateSettings = "update_settings"
    public static let getUsage = "get_usage"

    public static let specs: [OrchestratorToolSpec] = [
        OrchestratorToolSpec(
            name: getSettings,
            description: """
            Read the Lumi settings an agent may change: every key with its current value and the \
            values it accepts. Secrets, accounts, remote sharing and anything that runs code are not \
            exposed.
            """,
            inputSchema: LumiTools.emptySchema
        ),
        OrchestratorToolSpec(
            name: updateSettings,
            description: """
            Change Lumi settings. `settings` maps keys from get_settings to new values, e.g. \
            {"terminalFontSize": 14, "notifications.sound": false}. All values are validated first; if \
            any is invalid nothing changes. Only when the user asked for it.
            """,
            inputSchema: #"{"type":"object","properties":{"settings":{"type":"object","description":"Key → new value; keys and accepted values come from get_settings."}},"required":["settings"],"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: getUsage,
            description: """
            Read the usage shown in Lumi's top bar: Claude and Codex plan limits (percent used and reset \
            time per window) and the DeepSeek balance. With `refresh` the numbers are fetched again \
            first.
            """,
            inputSchema: #"{"type":"object","properties":{"refresh":{"type":"boolean","description":"Fetch fresh numbers first. Default false."}},"additionalProperties":false}"#
        ),
    ]
}
