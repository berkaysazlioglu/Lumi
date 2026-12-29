import Foundation
import LumiWire

public enum ChatSendOutcome: Sendable, Equatable {
    case sent
    /// `keepsDraft` is false when the message already sits in Claude's box on the
    /// Mac: sending the draft again would write it twice.
    case failed(String, keepsDraft: Bool)
}

/// Decision 222: images in the phone chat, both ways.
extension AppModel {
    /// Same limit as the Mac's `RemoteChatImages.maxImages`.
    public static let maxImagesPerMessage = 5
    /// The Mac waits this long after each image and after the text.
    private static let macWriteSettle: Duration = .milliseconds(500)

    /// Bytes of an image named by a message; nil when it could not be read (retryable).
    public func chatImage(_ sessionId: String, imageId: String) async -> Data? {
        await chatImages.data(session: sessionId, image: imageId) { [weak self] in
            guard let self else { return nil }
            let result = await self.request(.readImage(sessionId: sessionId, imageId: imageId), timeout: self.imageReadTimeout)
            return (result?.data?["image"]).flatMap { Data(base64Encoded: $0) }
        }
    }

    /// Uploads the images, then sends them with the text as one message. Nothing is
    /// written to Claude until every image has arrived.
    public func sendMessage(_ sessionId: String, text: String, images: [RemotePastedImage]) async -> ChatSendOutcome {
        var names: [String] = []
        for image in images {
            let result = await request(.uploadImage(sessionId: sessionId, image: image), timeout: imageUploadTimeout)
            guard let name = result?.data?["name"] else {
                return .failed(Self.message(for: result?.error, fallback: "The image couldn't be sent to the Mac."), keepsDraft: true)
            }
            names.append(name)
        }
        let imageIDs = zip(names, images).map { name, image in
            let id = "local-" + name
            chatImages.addLocal(image.data, session: sessionId, image: id)
            return id
        }
        // Echo first: the transcript row may land before the Mac's answer.
        let echo = appendChatPending(sessionId, text: text, imageIDs: imageIDs)
        let result = await request(.sendMessage(sessionId: sessionId, text: text, images: names),
                                   timeout: imageReadTimeout + Self.macWriteSettle * (images.count + 1))
        if result?.ok == true { return .sent }
        pendingBySession[sessionId]?.removeAll { $0.id == echo }
        let error = result?.error
        return .failed(Self.message(for: error, fallback: "No answer from the Mac. Check the chat before sending again."),
                       keepsDraft: error != "not_submitted")
    }

    func retireLandedPending(_ sessionId: String, messages: [ChatMessage]) {
        let pending = chatRetireLandedPending(messages: messages, current: pendingBySession[sessionId] ?? [])
        pendingBySession[sessionId] = pending
        chatImages.dropLocal(session: sessionId, keeping: Set(pending.flatMap(\.imageIDs)))
    }

    private static func message(for error: String?, fallback: String) -> String {
        switch error {
        case nil: fallback
        case "unknown_action": "Update Lumi on your Mac to send images."
        case "mac_offline": "The Mac is offline."
        case "session_not_found": "This session is closed."
        case "agent_not_running": "Claude isn't running in this terminal."
        case "screen_busy": "Claude is waiting for an answer. Answer it first, then send."
        case "not_submitted": "The message is in Claude's box on the Mac but wasn't sent. Finish it there."
        case "image_too_large": "The image is too large."
        case "invalid_image": "This image format isn't supported."
        default: fallback
        }
    }

    // MARK: Request / reply

    /// Sends a command and waits for its own result; nil = not sent, connection lost
    /// or no answer in time. Ids are unique across phones: the relay gives every
    /// phone of the pairing the same `command_result`.
    func request(_ action: CommandAction, timeout: Duration) async -> CommandResult? {
        let commandId = "rq-" + UUID().uuidString
        let expiry = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.resolveRequest(commandId, with: nil)
        }
        defer { expiry.cancel() }
        return await withCheckedContinuation { continuation in
            pendingRequests[commandId] = continuation
            Task {
                let isSent = await client.send(command: OutgoingCommand(commandId: commandId, action: action))
                if !isSent { resolveRequest(commandId, with: nil) }
            }
        }
    }

    @discardableResult
    func resolveRequest(_ commandId: String, with result: CommandResult?) -> Bool {
        guard let continuation = pendingRequests.removeValue(forKey: commandId) else { return false }
        continuation.resume(returning: result)
        return true
    }

    func failPendingRequests() {
        for id in Array(pendingRequests.keys) { resolveRequest(id, with: nil) }
    }
}
