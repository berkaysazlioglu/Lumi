import Foundation
import LumiKit

/// Uzak terminalin tam chat'i (karar 215); istekler o hub'ın kendi bağlantısından gider.
extension RemoteControllerService: RemoteChatServicing {
    public func chatRequest(
        hubId: String, sessionId: String, _ request: RemoteChatRequest, timeout: Duration
    ) async throws -> RemoteChatReply {
        guard let link = link(hubId) else { throw RemoteControllerError.notConnected }
        return try await link.chatRequest(sessionId: sessionId, request, timeout: timeout)
    }

    public func chatStream(
        hubId: String, sessionId: String, _ make: (_ streamID: String) -> RemoteChatRequest
    ) -> AsyncStream<RemoteChatPush> {
        guard let link = link(hubId) else { return AsyncStream { $0.finish() } }
        return link.chatStream(sessionId: sessionId, make)
    }

    public func chatWrite(hubId: String, sessionId: String, text: String, expecting: TerminalScreenGuard) throws {
        guard let link = link(hubId) else { throw RemoteControllerError.notConnected }
        try link.postChat(sessionId: sessionId, .write(text: text, expecting: expecting))
    }
}
