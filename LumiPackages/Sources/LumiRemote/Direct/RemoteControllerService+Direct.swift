import Foundation
import LumiKit

/// Adresle eklenmiş hub'lar (karar 216). Sunucu directory'sinden bağımsızdır: sunucu
/// yokken, değişirken ya da koparken bu bağlantılar yaşamayı sürdürür.
extension RemoteControllerService {
    /// `remote.json`'daki liste bir kez okunur; sonrasında doğruluk kaynağı bu servistir.
    public func loadDirectHubs(_ saved: [DirectHub]) {
        guard !hasLoadedDirectHubs else { return }
        hasLoadedDirectHubs = true
        directHubs = saved + directHubs
        publishHubs()
        watchNetworkIfNeeded()
        probeIdleDirectHubs()
    }

    public func addDirectHub(address: DirectHubAddress, name: String) async -> RemoteHubInfo {
        let hub: DirectHub
        if let existing = directHubs.first(where: { $0.address == address }) {
            hub = existing
            if !name.isEmpty { renameDirectHub(existing.id, name: name) }
        } else {
            hub = DirectHub(address: address, customName: name.trimmingCharacters(in: .whitespacesAndNewlines))
            directHubs.append(hub)
            directHubsChanged()
            watchNetworkIfNeeded()
        }
        if links[hub.id] == nil { await probe(hub) }
        return hubs.first { $0.id == hub.id } ?? info(for: hub)
    }

    public func removeDirectHub(_ hubId: String) async {
        guard directHubs.contains(where: { $0.id == hubId }) else { return }
        directHubs.removeAll { $0.id == hubId }
        reachableDirectHubs.remove(hubId)
        disconnect(hubId: hubId)
        directHubsChanged()
        try? await keychain.deletePassword(service: Self.keychainService, account: hubId)
    }

    public func renameDirectHub(_ hubId: String, name: String) {
        updateDirectHub(hubId) { $0.customName = name.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func isDirect(_ hubId: String) -> Bool {
        directHubs.contains { $0.id == hubId }
    }

    func makeDirectConnection(_ hub: DirectHub) -> any RelayConnecting {
        DirectHubConnection(
            address: hub.address,
            pinnedKey: { [weak self] in self?.pinnedKey(hub.id) },
            onIdentity: { [weak self] identity in self?.learned(identity, for: hub.id) })
    }

    /// Adres `DirectHubConnection`'ın kendisindedir; `RemoteHubLink` uçla ilgilenmez.
    static func directEndpoint(_ hub: DirectHub) -> RelayEndpoint {
        DirectHubListener.endpoint(port: hub.address.port)
    }

    func info(for hub: DirectHub) -> RemoteHubInfo {
        let isLinked = links[hub.id]?.state.isConnected == true
        return RemoteHubInfo(
            id: hub.id, name: hub.displayName,
            isOnline: isLinked || reachableDirectHubs.contains(hub.id),
            controllerCount: isLinked ? 1 : 0,
            address: hub.address.description,
            fingerprint: hub.pinnedKey.flatMap { Data(base64Encoded: $0) }.map(DirectHubCrypto.fingerprint))
    }

    // MARK: - Kimlik

    private func pinnedKey(_ hubId: String) -> Data? {
        directHubs.first { $0.id == hubId }?.pinnedKey.flatMap { Data(base64Encoded: $0) }
    }

    /// İlk görülen anahtar sabitlenir; sabitlenmiş anahtar burada asla değişmez.
    private func learned(_ identity: DirectHubIdentity, for hubId: String) {
        guard let hub = directHubs.first(where: { $0.id == hubId }) else { return }
        reachableDirectHubs.insert(hubId)
        let key = identity.publicKey.base64EncodedString()
        guard hub.pinnedKey == nil || hub.pinnedKey == key else { return publishHubs() }
        updateDirectHub(hubId) {
            $0.pinnedKey = key
            $0.hubName = identity.name
        }
    }

    private func probe(_ hub: DirectHub) async {
        guard let identity = await DirectHubConnection.identify(hub.address) else {
            if links[hub.id]?.state.isConnected != true {
                reachableDirectHubs.remove(hub.id)
                publishHubs()
            }
            return
        }
        learned(identity, for: hub.id)
    }

    private func probeIdleDirectHubs() {
        for hub in directHubs where links[hub.id] == nil {
            Task { await self.probe(hub) }
        }
    }

    // MARK: - Yeniden bağlanma

    /// Bağlantı durumu değişti: kopan hub bellekteki şifreyle geri çekilerek yeniden denenir.
    func directLinkChanged(_ link: RemoteHubLink) {
        let hubId = link.hubId
        switch link.state {
        case .connected:
            directBackoffs[hubId] = nil
            cancelDirectRetry(hubId)
            reachableDirectHubs.insert(hubId)
        case .waitingForHub:
            reachableDirectHubs.remove(hubId)
            scheduleDirectRetry(hubId)
        case .rejected, .disconnected:
            directBackoffs[hubId] = nil
            cancelDirectRetry(hubId)
        case .connecting:
            break
        }
        publishHubs()
    }

    func cancelDirectRetry(_ hubId: String) {
        directRetries.removeValue(forKey: hubId)?.cancel()
    }

    private func scheduleDirectRetry(_ hubId: String) {
        guard directRetries[hubId] == nil else { return }
        var backoff = directBackoffs[hubId] ?? ReconnectBackoff(baseSeconds: 1, capSeconds: 30)
        let delay = backoff.nextDelay()
        directBackoffs[hubId] = backoff
        directRetries[hubId] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.retryDirect(hubId)
        }
    }

    private func retryDirect(_ hubId: String) {
        cancelDirectRetry(hubId)
        guard let link = links[hubId], link.state == .waitingForHub, let password = link.password else { return }
        Task { await self.open(link, password: password) }
    }

    /// Ağ değişince beklemeden denenir; bağlı olmayanların erişilebilirliği tazelenir.
    private func watchNetworkIfNeeded() {
        guard networkTask == nil, !directHubs.isEmpty else { return }
        let changes = network.changes()
        networkTask = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                for hub in self.directHubs where self.directRetries[hub.id] != nil {
                    self.directBackoffs[hub.id] = nil
                    self.retryDirect(hub.id)
                }
                self.probeIdleDirectHubs()
            }
        }
    }

    // MARK: - Kayıt

    private func updateDirectHub(_ hubId: String, _ change: (inout DirectHub) -> Void) {
        guard let index = directHubs.firstIndex(where: { $0.id == hubId }) else { return }
        let old = directHubs[index]
        change(&directHubs[index])
        if directHubs[index] != old { directHubsChanged() } else { publishHubs() }
    }

    private func directHubsChanged() {
        publishHubs()
        onDirectHubsChanged(directHubs)
    }
}
