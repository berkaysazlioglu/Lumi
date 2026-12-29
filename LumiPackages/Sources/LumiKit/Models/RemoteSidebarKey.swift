import Foundation

/// Uzak hub'ların Projects panelindeki daraltma anahtarları (`ui-state.json`).
///
/// Anahtar hub kimliğiyle başlar: iki Mac'te aynı yol olabilir. Kimlik UUID ya da
/// `lan-<uuid>` olduğundan `|` içeremez; yollar mutlak olduğundan `Other` grubunun
/// anahtarı da bir proje yoluyla çakışmaz.
public enum RemoteSidebarKey {
    private static let separator = "|"
    private static let otherSuffix = "other"

    public static func project(hubId: String, path: String) -> String {
        prefix(hubId) + path
    }

    /// Bir checkout'un "N agents" listesi.
    public static func agentList(hubId: String, checkoutPath: String) -> String {
        prefix(hubId) + checkoutPath
    }

    /// Hub'ın `Other` grubu (karar 108); proje kümesinde yaşar.
    public static func other(hubId: String) -> String {
        prefix(hubId) + otherSuffix
    }

    public static func belongs(_ key: String, to hubId: String) -> Bool {
        key.hasPrefix(prefix(hubId))
    }

    private static func prefix(_ hubId: String) -> String { hubId + separator }
}
