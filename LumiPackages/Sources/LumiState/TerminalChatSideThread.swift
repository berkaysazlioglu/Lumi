import Foundation
import Observation

/// Bir terminal chat'inin yan soru paneli (karar 211, `/btw`). Oturumluktur:
/// Claude Code gibi diske yazılmaz ve konuşmaya eklenmez.
@MainActor
@Observable
public final class TerminalChatSideThread {
    public struct Exchange: Identifiable, Equatable, Sendable {
        public enum State: Equatable, Sendable {
            case asking
            case answered(String)
            case failed(String)
        }

        public let id: UUID
        public let question: String
        public internal(set) var state: State

        public var answer: String? {
            if case .answered(let text) = state { return text }
            return nil
        }
    }

    /// Claude Code'un tuttuğu kadar.
    public nonisolated static let limit = 20

    public internal(set) var isOpen = false
    /// Eskiden yeniye.
    public internal(set) var exchanges: [Exchange] = []
    public var draft = ""
    public internal(set) var focusRequest = 0

    public init() {}

    public var isAsking: Bool { exchanges.contains { $0.state == .asking } }
}
