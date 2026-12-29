import LumiKit
import LumiState

/// Uzak terminalin gösterim kuralları: Projects ▸ `Remote` satırı ile Remote route'unun
/// başlığı aynı adı ve aynı durumu yazar.
extension RemoteSessionInfo {
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return provider?.rawValue.capitalized ?? "Shell"
    }

    var activityState: AgentActivityState {
        AgentActivityState(status: TerminalStatus(rawValue: status) ?? .idle, isAwaitingDecision: awaitingDecision)
    }

    /// Yalnız karar bekleme vurgulanır: hub'ın `waitingUnseen`'i bu Mac'te "görüldü"
    /// olmaz, satır seçilse de sarı kalırdı. Biten turu durum ikonu zaten söyler.
    func needsAttention(isShown: Bool) -> Bool { awaitingDecision && !isShown }
}

extension RemoteHubSnapshot {
    /// Hub'ın kendi sırasıyla; listede henüz olmayan kimlik atlanır.
    func sessions(of ids: [String]) -> [RemoteSessionInfo] { ids.compactMap(session) }
}

extension RemoteHubLinkState {
    /// Durumun kullanıcıya gösterilen açıklaması (satırın ipucu, terminalin örtüsü).
    @MainActor
    var explanation: String {
        switch self {
        case .waitingForHub: "The hub is offline. Reconnecting when it comes back…"
        case .rejected(let reason): RemoteControllerStore.describeRejection(reason)
        case .connecting: "Connecting…"
        case .connected: "Connected to this hub."
        case .disconnected: "Not connected to this hub."
        }
    }
}
