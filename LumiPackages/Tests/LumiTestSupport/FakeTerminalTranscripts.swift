import Foundation
import LumiKit

/// Test için sahte transkript okuyucu: (sessionID, cwd) → mesajlar.
public final class FakeTerminalTranscripts: TerminalTranscriptReading, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String: [ChatMessage]] = [:]

    public init() {}

    public func stub(sessionID: String, cwd: String, messages: [ChatMessage]) {
        lock.withLock { self.messages["\(cwd)|\(sessionID)"] = messages }
    }

    public func recentClaudeMessages(sessionID: String, cwd: String) async -> [ChatMessage] {
        lock.withLock { messages["\(cwd)|\(sessionID)"] ?? [] }
    }
}
