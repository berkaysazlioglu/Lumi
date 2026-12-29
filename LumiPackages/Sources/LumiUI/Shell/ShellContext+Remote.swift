import LumiKit
import LumiState

/// Uzak hub intent'leri (karar 143): Projects ▸ `Remote` bölümü ile Remote route'unun
/// birlikte değiştiği eylemler. Yalnız store'a giden her şey (`connect`, `closeSession`…)
/// doğrudan `remoteController`'dan çağrılır.
extension ShellContext {
    public var isRemoteRouteActive: Bool {
        navigation.activeRoute == .content(TasksPanelSection.remote.routeID)
    }

    /// Terminal şu an ekranda mı — ajan satırının seçili görünümü ve dikkat vurgusu buna bakar:
    /// seçim, başka route'a ya da `This Mac` / `Mobile` sayfasına geçince de durur.
    public func isRemoteSessionShown(_ ref: RemoteSessionRef) -> Bool {
        isRemoteRouteActive && remoteController.page == .terminal && remoteController.selectedSession == ref
    }

    public func openRemoteSession(_ ref: RemoteSessionRef) {
        remoteController.select(ref)
        showRemoteRoute()
    }

    /// Hub'da terminal açar ve ona geçer. Başarısızsa route değişmez; hatayı store toast'lar.
    public func startRemoteSession(hubId: String, checkoutPath: String, kind: RemoteSessionKind) async {
        guard await remoteController.startSession(
            hubId: hubId, checkoutPath: checkoutPath, kind: kind
        ) != nil else { return }
        showRemoteRoute()
    }

    /// Adresle eklenen hub'ı daraltma durumuyla birlikte kaldırır.
    public func removeRemoteHub(_ hubId: String) {
        Task {
            await remoteController.removeDirectHub(hubId)
            layout.forgetRemoteHub(hubId)
        }
    }

    private func showRemoteRoute() {
        guard !isRemoteRouteActive else { return }
        navigation.setRoute(.content(TasksPanelSection.remote.routeID))
    }
}
