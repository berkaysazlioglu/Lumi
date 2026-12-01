import Foundation
import LumiKit

/// Lumi araç sunucusunun (karar 155) tek yürütücüsü: çağrıyı adına göre alanın
/// kendi toolbox'ına verir. Her alan (`projects`, `terminals`, `remote`…) kendi
/// spec listesiyle kaydolur; kayıtsız ad açık bir hatadır.
@MainActor
public final class LumiToolRouter: MCPToolHandling {
    public typealias Group = (specs: [MCPToolSpec], handler: any MCPToolHandling)

    private var handlers: [String: any MCPToolHandling] = [:]

    public init(groups: [Group]) {
        for group in groups {
            for spec in group.specs { handlers[spec.name] = group.handler }
        }
    }

    public var toolNames: Set<String> { Set(handlers.keys) }

    public func call(name: String, arguments: Data) async -> MCPToolResult {
        guard let handler = handlers[name] else { return .failure("Unknown tool \(name).") }
        return await handler.call(name: name, arguments: arguments)
    }
}

/// Araç yürütücülerinin ortak hatası: mesajı aynen modele döner.
struct LumiToolFailure: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Yürütücülerin ortak argüman/terminal çözümlemesi.
@MainActor
enum LumiToolSupport {
    static let minimumIdPrefix = 6

    static func arguments(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Boş olmayan, kırpılmış metin argümanı.
    static func string(_ args: [String: Any], _ key: String) -> String? {
        guard let value = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    static func requiredString(_ args: [String: Any], _ key: String) throws -> String {
        guard let value = string(args, key) else { throw LumiToolFailure("\(key) is required.") }
        return value
    }

    /// `~` açılır, sondaki `/` düşer (model yolu çoğu kez böyle yazar).
    static func path(_ args: [String: Any], _ key: String = "path") throws -> String {
        normalizedPath(try requiredString(args, key))
    }

    static func normalizedPath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.count > 1, expanded.hasSuffix("/") else { return expanded }
        return String(expanded.dropLast())
    }

    /// Tam kimlik ya da en az 6 karakterlik TEKİL önek (büyük/küçük harf duyarsız).
    static func resolveTerminal(_ raw: String, in all: [TerminalMeta]) throws -> TerminalMeta {
        let needle = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = all.first(where: { $0.id.description.lowercased() == needle }) { return exact }
        guard needle.count >= minimumIdPrefix else {
            throw LumiToolFailure("Unknown terminal id \"\(raw)\". Use an id from list_terminals.")
        }
        let matches = all.filter { $0.id.description.lowercased().hasPrefix(needle) }
        switch matches.count {
        case 1: return matches[0]
        case 0: throw LumiToolFailure("Unknown terminal id \"\(raw)\". Use an id from list_terminals.")
        default: throw LumiToolFailure("Terminal id prefix \"\(raw)\" is ambiguous; use the full id.")
        }
    }

    /// Ajan hemen mi alır, yoksa turn bitince mi (prompt kuyruğu)?
    enum Delivery: Equatable {
        case now
        case queued
    }

    static func delivery(for meta: TerminalMeta, in terminals: TerminalListStore) -> Delivery {
        let isAwaiting = terminals.awaitingDecisionIDs.contains(meta.id)
        guard !isAwaiting, meta.status.isWaiting || meta.status == .idle else { return .queued }
        return .now
    }

    static func agent(_ meta: TerminalMeta) -> String { meta.provider?.rawValue ?? "shell" }

    static func status(of meta: TerminalMeta, in terminals: TerminalListStore) -> String {
        LumiToolFormat.status(meta.status, isAwaitingDecision: terminals.awaitingDecisionIDs.contains(meta.id))
    }

    /// Ağaç satırlarındaki kısa terminal özeti.
    static func summary(_ meta: TerminalMeta, in terminals: TerminalListStore, now: Date) -> [String: Any] {
        [
            "id": meta.id.description,
            "title": meta.displayTitle,
            "agent": agent(meta),
            "status": status(of: meta, in: terminals),
            "lastActivity": LumiToolFormat.ago(meta.lastActivityAt, now: now),
        ]
    }
}
