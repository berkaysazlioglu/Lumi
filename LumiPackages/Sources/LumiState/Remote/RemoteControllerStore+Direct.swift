import Foundation
import LumiKit

/// Adresle hub ekleme (karar 216).
public extension RemoteControllerStore {
    /// Yazılan adreslerin hepsini ekler; biri bile çözülemezse hiçbirini eklemez ve
    /// kullanıcıya gösterilecek hatayı döner.
    func addDirectHubs(_ text: String) async -> String? {
        let (addresses, invalid) = DirectHubAddress.parseList(text)
        guard invalid.isEmpty else { return "Not an address: \(invalid.joined(separator: ", "))" }
        guard !addresses.isEmpty else { return "Enter an IP address, like 192.168.1.20." }
        // Ulaşılamayan bir adres diğerlerinin eklenmesini bekletmez.
        let additions = addresses.map { address in
            Task { _ = await service.addDirectHub(address: address, name: "") }
        }
        for addition in additions { await addition.value }
        return nil
    }

    func removeDirectHub(_ hubId: String) async {
        if selectedSession?.hubId == hubId { selectedSession = nil }
        if selectedHubId == hubId { selectedHubId = nil }
        await service.removeDirectHub(hubId)
    }

    func renameDirectHub(_ hubId: String, name: String) {
        service.renameDirectHub(hubId, name: name)
    }

    /// Yerel ağ bağlantısına özgü retler; tanınmayan neden `nil`.
    static func describeDirectRejection(_ reason: String) -> String? {
        switch reason {
        case "confirm_key":
            return "First connection: check that the key below matches This Mac on the hub, then enter the password."
        case "key_changed":
            return "This hub's identity key changed, so Lumi didn't send the password. If you expected this, remove the hub and add it again."
        case "own_hub": return "This address is this Mac."
        case "hub_full": return "The hub has too many connected Macs."
        default: return nil
        }
    }
}
