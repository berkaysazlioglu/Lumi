import LumiKit
import LumiState
import SwiftUI

/// Telefon eşleştirmesi (karar 22): Mobile anahtarı, sunucu (karar 146), durum,
/// QR ve token yenileme. Gövde Remote route'unun `Mobile` sekmesiyle ortak
/// `RemoteMobilePane`'dir (karar 143).
struct RemoteSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .remote

    @Shell private var shell

    init() {}

    var body: some View {
        SettingsPage(
            tab: Self.tab,
            description: "Connect from your phone: scan the QR code with the Lumi mobile app. "
                + "Mac-to-Mac sharing lives in Remote on the left; the server is shared by both."
        ) {
            SettingsSection {
                RemoteMobilePane(remote: shell.remote)
            }
        }
    }
}

#if DEBUG
#Preview("Remote") {
    SettingsTabPreview(.remote)
}
#endif
