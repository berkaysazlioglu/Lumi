import LumiKit
import SwiftUI

/// Hub satırının durum dili: `(hub, link)` → renk rolü + etiket. Satır, ipucu ve
/// VoiceOver aynı değeri okur.
struct RemoteHubStatus: Equatable {
    enum Tone: Equatable {
        case connected, online, connecting, inactive, refused
    }

    let tone: Tone
    let label: String
    /// Sonuç bekleniyor: nokta yerine dönen gösterge.
    var isBusy = false

    init(hub: RemoteHubInfo, link: RemoteHubLinkState) {
        switch link {
        case .connected: self.init(.connected, "connected")
        case .connecting: self.init(.connecting, "connecting…", isBusy: true)
        case .waitingForHub: self.init(.inactive, "waiting…", isBusy: true)
        case .rejected: self.init(.refused, "refused")
        case .disconnected where hub.isOnline: self.init(.online, "online")
        // Adresle eklenen hub'ın çevrimiçi olduğu ancak denenince bilinir.
        case .disconnected where hub.isDirect: self.init(.inactive, "not connected")
        case .disconnected: self.init(.inactive, "offline")
        }
    }

    private init(_ tone: Tone, _ label: String, isBusy: Bool = false) {
        self.tone = tone
        self.label = label
        self.isBusy = isBusy
    }

    var color: Color {
        switch tone {
        case .connected: Theme.success
        case .online: Theme.accentCyan
        case .connecting: Theme.accentPrimary
        case .inactive: Theme.textMuted
        case .refused: Theme.error
        }
    }
}

/// Hub satırına tıkın (ve menüdeki `Connect`'in) yaptığı iş; `nil` → hiçbir şey.
enum RemoteHubActivation: Equatable {
    case toggleTree
    /// Hatırlanan şifreyle sormadan bağlanır; hatırlanan yoksa şifre sorulur.
    case connect
    case askPassword

    static func resolve(hub: RemoteHubInfo, link: RemoteHubLinkState) -> RemoteHubActivation? {
        switch link {
        case .connected:
            return .toggleTree
        case .connecting, .waitingForHub:
            return nil
        case .disconnected, .rejected:
            guard hub.isOnline || hub.isDirect else { return nil }
            return link == .disconnected ? .connect : .askPassword
        }
    }
}

/// Hub satırının sağ tık menüsü; VoiceOver aynı listeyi öğenin eylemleri olarak okur.
enum RemoteHubMenuAction: Equatable {
    case connect, disconnect, rename, remove

    /// Ad ve kayıt yalnız adresle eklenen hub'da bu Mac'indir (karar 216).
    static func available(hub: RemoteHubInfo, link: RemoteHubLinkState) -> [RemoteHubMenuAction] {
        let connection: RemoteHubMenuAction = switch link {
        case .connected, .connecting, .waitingForHub: .disconnect
        case .disconnected, .rejected: .connect
        }
        return hub.isDirect ? [connection, .rename, .remove] : [connection]
    }

    var title: String {
        switch self {
        case .connect: "Connect"
        case .disconnect: "Disconnect"
        case .rename: "Rename Hub"
        case .remove: "Remove Hub"
        }
    }

    var icon: String {
        switch self {
        case .connect: "link"
        case .disconnect: "xmark.circle"
        case .rename: "pencil"
        case .remove: "trash"
        }
    }
}
