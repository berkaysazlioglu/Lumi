import Foundation
import LumiKit

/// Bir transkriptin, terminalin izlediği konuşmadan `/branch` ile dallanıp
/// dallanmadığı (karar 217). Claude Code dallanınca eski kayıtları yeni dosyaya
/// kopyalar ve her birine `forkedFrom.sessionId` yazar.
enum ClaudeBranchLineage {
    /// Etkileşimli claude'un kayıtlarındaki `entrypoint`. İç içe `claude -p
    /// --fork-session` kopyaladığı kayıtlara `sdk-cli` yazar.
    private static let interactiveEntrypoint = "cli"
    /// Dalın dalı: aradaki kimlikler kaçırılmış olabilir.
    private static let maxDepth = 8
    private static let chunkSize = 64 * 1024
    /// İlk konuşma kaydı dosyanın başındadır; büyük transkript baştan sona okunmaz.
    private static let maxHeadSize = 1024 * 1024

    static func isInteractiveBranch(transcriptPath: String, sessionID: String, of ancestor: String) -> Bool {
        var file = URL(fileURLWithPath: transcriptPath)
        guard file.pathExtension == "jsonl", file.deletingPathExtension().lastPathComponent == sessionID else { return false }
        for _ in 0..<maxDepth {
            guard let origin = origin(of: file), origin.entrypoint == interactiveEntrypoint else { return false }
            if origin.sessionID == ancestor { return true }
            guard UUID(uuidString: origin.sessionID) != nil else { return false }
            file = file.deletingLastPathComponent().appendingPathComponent(origin.sessionID + ".jsonl")
        }
        return false
    }

    private struct Record: Decodable {
        struct Fork: Decodable { let sessionId: String }
        let uuid: String?
        let entrypoint: String?
        let forkedFrom: Fork?
    }

    /// İlk konuşma kaydının (`uuid` taşıyan) kökeni; dallanmamış dosyada `nil`.
    private static func origin(of file: URL) -> (sessionID: String, entrypoint: String?)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var pending = Data()
        var readCount = 0
        while readCount < maxHeadSize, let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty {
            readCount += chunk.count
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = Data(pending[pending.startIndex..<newline])
                pending = Data(pending[pending.index(after: newline)...])
                guard let record = try? JSONDecoder().decode(Record.self, from: line), record.uuid != nil else { continue }
                return record.forkedFrom.map { ($0.sessionId, record.entrypoint) }
            }
        }
        return nil
    }
}
