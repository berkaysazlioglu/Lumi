import Foundation

/// Uzak terminalin tam chat'i için controller'ın hub'a açtığı kanal (karar 215).
/// `RemoteControllerService` uygular; eski hub'a sorulmaz (`RemoteChatDescriptor`).
@MainActor
public protocol RemoteChatServicing: AnyObject {
    func chatRequest(
        hubId: String, sessionId: String, _ request: RemoteChatRequest, timeout: Duration
    ) async throws -> RemoteChatReply
    /// `make`'e verilen kimlikle izleme başlar; akış bırakılınca `unfollow` gider.
    /// Bağlantı koparsa akış biter.
    func chatStream(
        hubId: String, sessionId: String, _ make: (_ streamID: String) -> RemoteChatRequest
    ) -> AsyncStream<RemoteChatPush>
    /// Cevap beklemeden, sırası korunarak yazar. Bağlı değilse fırlatır.
    func chatWrite(hubId: String, sessionId: String, text: String, expecting: TerminalScreenGuard) throws
}

public extension RemoteChatServicing {
    func chatRequest(hubId: String, sessionId: String, _ request: RemoteChatRequest) async throws -> RemoteChatReply {
        try await chatRequest(hubId: hubId, sessionId: sessionId, request, timeout: .seconds(20))
    }
}
