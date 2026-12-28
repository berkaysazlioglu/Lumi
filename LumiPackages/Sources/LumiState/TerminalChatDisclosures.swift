import Foundation
import Observation

/// Açılır satırların hafızası (karar 214): okur bir satırı kaydırıp geri
/// döndüğünde, kart yeniden kurulduğunda ya da chat'ten çıkıp döndüğünde açtığı
/// satır açık kalır. Anahtar `key(turnID:_:)` ile kurulur:
/// `"<turnID>/<satır kimliği>"`, iç içe açılırda `"<turnID>/<satır>/<üye>"` —
/// store, tur biterken bu önekle açık satır arar (`hasOpen(prefix:)`).
@MainActor
@Observable
public final class TerminalChatDisclosures {
    private static let limit = 512

    private var states: [String: Bool] = [:]
    @ObservationIgnored private var order: [String] = []

    public init() {}

    /// Bir tura ait açılırın anahtarı; tursuz satırda yalnız satır yolu.
    public nonisolated static func key(turnID: String?, _ path: String...) -> String {
        ((turnID.map { [$0] } ?? []) + path).joined(separator: "/")
    }

    nonisolated static func prefix(ofTurn turnID: String) -> String { turnID + "/" }

    public func isOpen(_ key: String, default defaultValue: Bool = false) -> Bool {
        states[key] ?? defaultValue
    }

    public func set(_ key: String, isOpen: Bool) {
        guard states[key] != isOpen else { return }
        if states[key] == nil { order.append(key) }
        states[key] = isOpen
        if order.count > Self.limit { states[order.removeFirst()] = nil }
    }

    /// Önekli anahtarlardan açık olan var mı (tur, okurun açtığı bir satır
    /// varken altından katlanmaz).
    public func hasOpen(prefix: String) -> Bool {
        states.contains { $0.value && $0.key.hasPrefix(prefix) }
    }
}
