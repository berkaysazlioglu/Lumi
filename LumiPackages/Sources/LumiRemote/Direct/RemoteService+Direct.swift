import Foundation
import LumiKit

/// Bu Mac'in yerel ağdan doğrudan bağlantı kabul etmesi (karar 216).
extension RemoteService {
    /// Dinleyicinin `hello`'su; kapalıysa ya da şifre / kimlik anahtarı yoksa `nil`.
    func directHelloIfReady() async -> [String: Any]? {
        guard let hubSecrets else { return nil }
        let config = currentConfig
        hasHubPassword = await hubSecrets.passwordRecord().value != nil
        guard config.directEnabled, hasHubPassword else { return nil }
        guard let key = await hubSecrets.directIdentity() else {
            rlog("direct: kimlik anahtarı okunamadı — dinleyici açılmıyor")
            setDirectStatus(RemoteDirectStatus(issue: .failed("Keychain is locked")))
            return nil
        }
        setDirectStatus(RemoteDirectStatus(
            fingerprint: DirectHubCrypto.fingerprint(key.publicKey.rawRepresentation)))
        return ["hubId": config.hubId, "name": effectiveHubName, "identityKey": key.rawRepresentation]
    }

    func directStateChanged(_ state: RemoteConnectionState) {
        var status = directStatus
        status.isListening = state == .connected
        if state == .connected { status.issue = nil }
        setDirectStatus(status)
    }

    func directListenFailed(reason: String?) {
        var status = directStatus
        status.isListening = false
        status.issue = reason == DirectHubListener.portInUseReason ? .portInUse : .failed(reason ?? "unknown")
        setDirectStatus(status)
    }

    public func setDirectSharing(enabled: Bool, port: UInt16) async {
        await updateConfig {
            $0.directEnabled = enabled
            $0.directPort = port
        }
    }
}

extension RemoteChannel {
    /// Controller bağlantı kimliğinin geldiği kanal. Kimliksiz (eski relay) bağlantı relay'indir.
    static func owning(_ connectionId: String) -> RemoteChannel {
        connectionId.hasPrefix(DirectHubListener.connectionPrefix) ? .direct : .hub
    }

    var carriesControllers: Bool { self != .mobile }
}
