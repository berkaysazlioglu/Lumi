import Foundation
import LumiKit

/// `remote.json` → `directHubs` (karar 216). Çözülemeyen kayıt listeyi düşürmez,
/// kayıttaki tanınmayan anahtarlar yazımda korunur (karar 9).
enum DirectHubCodec {
    static func port(_ raw: Any?) -> UInt16? {
        guard let value = raw as? Int, let port = UInt16(exactly: value), port > 0 else { return nil }
        return port
    }

    private static func entries(_ raw: Any?) -> [[String: Any]] {
        (raw as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    static func decode(_ raw: Any?) -> [DirectHub] {
        entries(raw).compactMap { entry in
            guard let id = entry["id"] as? String, !id.isEmpty,
                  let address = (entry["address"] as? String).flatMap({ DirectHubAddress($0) }) else { return nil }
            return DirectHub(
                id: id, address: address,
                customName: entry["name"] as? String ?? "",
                hubName: entry["hubName"] as? String ?? "",
                pinnedKey: entry["key"] as? String)
        }
    }

    static func encode(_ hubs: [DirectHub], over raw: Any?) -> [[String: Any]] {
        let existing = Dictionary(
            entries(raw).compactMap { entry in (entry["id"] as? String).map { ($0, entry) } },
            uniquingKeysWith: { first, _ in first })
        return hubs.map { hub in
            var entry = existing[hub.id] ?? [:]
            entry["id"] = hub.id
            entry["address"] = hub.address.description
            entry["name"] = hub.customName
            entry["hubName"] = hub.hubName
            entry["key"] = hub.pinnedKey
            return entry
        }
    }
}
