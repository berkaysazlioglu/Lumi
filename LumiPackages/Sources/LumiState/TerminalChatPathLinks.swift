import Foundation
import LumiKit

/// Cevaptaki yollardan diskte gerçekten duranlar link olur (karar 214). Sonuç
/// çalışma dizini başına hatırlanır: satır yeniden kurulunca link bir an düz
/// metin görünmez. Olmayan dosya hatırlanmaz — ajan onu birazdan yazabilir.
@MainActor
public final class TerminalChatPathLinks {
    public static let shared = TerminalChatPathLinks()

    /// Ağ diskindeki bir `stat` ne main'i ne de cooperative pool'u bekletir (karar 86).
    private static let queue = DispatchQueue(label: "lumi.chat-paths", qos: .userInitiated)

    /// Çalışma dizini → yazılan yol → link.
    private var existing: [String: [String: URL]] = [:]
    private let fileExists: @Sendable (String) -> Bool

    public init(fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.fileExists = fileExists
    }

    /// Daha önce bulunmuş olanlar — diske bakmaz.
    public func known(_ candidates: [String], in directory: String) -> [String: URL] {
        guard !candidates.isEmpty, let existing = existing[directory] else { return [:] }
        return existing.filter { candidates.contains($0.key) }
    }

    public func resolve(_ candidates: [String], in directory: String) async -> [String: URL] {
        let known = known(candidates, in: directory)
        let unknown = candidates.filter { known[$0] == nil }
        guard !unknown.isEmpty else { return known }
        let found = await withCheckedContinuation { continuation in
            Self.queue.async { [fileExists] in
                var found: [String: URL] = [:]
                for candidate in unknown {
                    guard let url = Self.url(for: candidate),
                          case .file(let path) = TerminalChatLinkTarget.resolve(url, workingDirectory: directory),
                          fileExists(path) else { continue }
                    found[candidate] = url
                }
                continuation.resume(returning: found)
            }
        }
        existing[directory, default: [:]].merge(found) { $1 }
        return known.merging(found) { $1 }
    }

    /// Tıklanınca `TerminalChatLinkTarget`'ın çözeceği hâli (satır numarasıyla).
    nonisolated private static func url(for candidate: String) -> URL? {
        candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap(URL.init(string:))
    }
}
