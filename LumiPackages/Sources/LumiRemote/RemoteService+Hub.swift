import Foundation
import LumiKit

/// Relay'deki iki kanal: telefonun token'lı odası ve Mac'ten Mac'e hub kanalı (docs/design/08).
/// İkisi de aynı sunucuya aynı server token'ıyla bağlanır (karar 146). `direct` sunucusuzdur:
/// yerel ağdaki controller'lar bu Mac'in kendi dinleyicisine bağlanır (karar 216).
enum RemoteChannel: String, Sendable {
    case mobile
    case hub
    case direct
}

/// Bu Mac'in hub olarak paylaşılması (docs/design/08-mac-remote.md, "Hub tarafı").
extension RemoteService {
    /// Listede görünen ad: kullanıcının verdiği ad, yoksa bilgisayar adı.
    public var effectiveHubName: String {
        let trimmed = currentConfig.hubName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return Host.current().localizedName ?? "Mac"
    }

    /// Hub kanalının `hello`'su; paylaşım kapalıysa ya da sunucu / şifre / `hubKey`
    /// eksikse `nil` (kanal açılmaz — şifresiz hub paylaşılamaz). `hasHubPassword`'ü de tazeler.
    func hubHelloIfReady() async -> [String: Any]? {
        guard let hubSecrets else { return nil }
        hasHubPassword = await hubSecrets.passwordRecord().value != nil
        let config = currentConfig
        guard config.hubEnabled, config.endpoint != nil, hasHubPassword else { return nil }
        guard let hubKey = await hubSecrets.hubKey() else {
            rlog("hub: hubKey okunamadı — hub kanalı açılmıyor")
            return nil
        }
        return [
            "role": "hub",
            "hubId": config.hubId,
            "hubKey": hubKey,
            "name": effectiveHubName,
        ]
    }

    /// Relay'in ilettiği bağlanma isteğini şifreyle doğrulayıp `attach_result` döner.
    func handleAttachRequest(_ payload: [String: Any], on channel: RemoteChannel = .hub) async {
        guard let requestId = payload["requestId"] as? String,
              let connectionId = payload["connectionId"] as? String else { return }
        let controllerId = payload["controllerId"] as? String ?? connectionId
        let name = (payload["controllerName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Mac"
        let password = payload["password"] as? String ?? ""
        let error = await verifyAttach(controllerId: controllerId, password: password)
        var result: [String: Any] = ["requestId": requestId, "ok": error == nil]
        if let error { result["error"] = error }
        rlog("hub: attach \(error == nil ? "kabul" : "ret (\(error!))") controller=\(name)")
        await send(type: "attach_result", payload: result, on: channel)
        guard error == nil else { return }
        setHubControllers(hubControllers.filter { $0.id != connectionId }
            + [RemoteHubController(id: connectionId, name: name)])
    }

    /// `nil` = kabul; aksi halde relay'in controller'a ileteceği ret nedeni.
    private func verifyAttach(controllerId: String, password: String) async -> String? {
        let now = turnClock()
        if attemptLimiter.isLocked(controllerId, now: now) { return "locked" }
        guard let hubSecrets, case .found(let record) = await hubSecrets.passwordRecord() else {
            return "hub_not_ready"
        }
        // PBKDF2 CPU işidir (bloklayan bekleme değil); ana aktörü tutmasın diye ayrı task'ta koşar.
        let ok = await Task.detached { HubPasswordHash.verify(password: password, record: record) }.value
        if ok {
            attemptLimiter.recordSuccess(controllerId)
            return nil
        }
        attemptLimiter.recordFailure(controllerId, now: now)
        return "wrong_password"
    }

    // MARK: - Ayarlar (Remote route'u — Faz 4)

    /// Yeni hub şifresi. Bağlı controller'lar düşer; yeniden bağlanmak yeni şifre ister.
    public func setHubPassword(_ password: String) async throws {
        guard let hubSecrets else { throw RemoteHubError.notConfigured }
        try await hubSecrets.setPassword(password)
        await revokeControllers()
        await restart()
    }

    /// Şifreyi siler; şifresiz hub paylaşılamadığı için paylaşım da kapanır.
    public func removeHubPassword() async throws {
        guard let hubSecrets else { throw RemoteHubError.notConfigured }
        await revokeControllers()
        try await hubSecrets.removePassword()
        await updateConfig { 
            $0.hubEnabled = false
            $0.directEnabled = false
        }
        await restart()
    }

    /// Bağlı bütün controller'ları düşürür (`Disconnect All`).
    public func disconnectAllControllers() async {
        await revokeControllers()
    }

    public func setHubEnabled(_ enabled: Bool) async {
        await updateConfig { $0.hubEnabled = enabled }
    }

    public func setHubName(_ name: String) async {
        await updateConfig { $0.hubName = name }
    }

    /// Relay sunucusunun adresi ve token'ı (karar 146). İkisi de kırpılır; değişirse
    /// kanallar yeni sunucuya yeniden kurulur. Boş değerler bağlantıyı kapatır.
    public func setServer(url: String, token: String) async {
        let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        await updateConfig {
            $0.relayUrl = url
            $0.serverToken = token
        }
    }

    private func revokeControllers() async {
        for channel in activeControllerChannels {
            await send(type: "revoke_controllers", payload: [:], on: channel)
        }
        dropHubControllers(where: { _ in true })
    }
}
