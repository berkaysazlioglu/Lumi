import Foundation
import LumiKit

/// Karar 192: terminal chat kaynağı — verilen olayları yayar.
public final class FakeTerminalChatSource: TerminalChatTranscriptSourcing, @unchecked Sendable {
    private let events: [TerminalChatTranscriptEvent]
    private let keepOpen: Bool
    public private(set) var requested: [(sessionID: String, repoPath: String)] = []

    public init(events: [TerminalChatTranscriptEvent], keepOpen: Bool = false) {
        self.events = events
        self.keepOpen = keepOpen
    }

    public func stream(sessionID: String, repoPath: String) -> AsyncStream<TerminalChatTranscriptEvent> {
        requested.append((sessionID, repoPath))
        let events = self.events
        let keepOpen = self.keepOpen
        return AsyncStream { continuation in
            for event in events { continuation.yield(event) }
            if !keepOpen { continuation.finish() }
        }
    }
}

/// Karar 207: kaldığı yerden sürdürülebilen kaynak — her `updates` çağrısı
/// sıradaki senaryoyu yayar ve hangi noktadan istendiğini kaydeder.
public final class FakeResumableTerminalChatSource: TerminalChatTranscriptSourcing, @unchecked Sendable {
    private let lock = NSLock()
    private var scripts: [[TerminalChatTranscriptUpdate]]
    private var _requests: [(sessionID: String, cursor: TerminalChatTranscriptCursor?)] = []

    public init(scripts: [[TerminalChatTranscriptUpdate]]) {
        self.scripts = scripts
    }

    public var requests: [(sessionID: String, cursor: TerminalChatTranscriptCursor?)] {
        lock.withLock { _requests }
    }

    public func stream(sessionID: String, repoPath: String) -> AsyncStream<TerminalChatTranscriptEvent> {
        AsyncStream { $0.finish() }
    }

    public func updates(
        sessionID: String, repoPath: String, resumingAt cursor: TerminalChatTranscriptCursor?
    ) -> AsyncStream<TerminalChatTranscriptUpdate> {
        let script: [TerminalChatTranscriptUpdate] = lock.withLock {
            _requests.append((sessionID, cursor))
            return scripts.isEmpty ? [] : scripts.removeFirst()
        }
        return AsyncStream { continuation in
            for update in script { continuation.yield(update) }
            continuation.finish()
        }
    }
}

/// Karar 192: görsel çözümü ve pano eki — diske dokunmaz.
public final class FakeTerminalChatImages: TerminalChatImageServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var _stored: [Data] = []
    public var files: [String: URL] = [:]
    public var failStore = false

    public init() {}

    public var stored: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return _stored
    }

    private func record(_ data: Data) -> Int {
        lock.withLock {
            _stored.append(data)
            return _stored.count
        }
    }

    public func file(for image: TerminalChatImage) async -> URL? {
        files[image.id] ?? image.candidatePaths.first.map(URL.init(fileURLWithPath:))
    }

    public func storeAttachment(_ data: Data) async throws -> URL {
        if failStore { throw CancellationError() }
        let count = record(data)
        return URL(fileURLWithPath: "/tmp/lumi-test-attachments/pasted-\(count).png")
    }
}
