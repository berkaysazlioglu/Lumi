import Foundation
import LumiKit

/// Telefonun bir görseli istediği kimlik (karar 222): `<kayıt uuid>#<blok>[.<iç blok>]`,
/// `TerminalChatImage.id` ile aynı biçim. Yol taşımaz; istenen görsel yalnız o
/// oturumun transkriptinde aranır, telefon Mac'ten dosya okutamaz.
struct TranscriptImageID: Equatable, Sendable {
    let recordID: String
    let block: Int
    var inner: Int?

    init(recordID: String, block: Int, inner: Int? = nil) {
        self.recordID = recordID
        self.block = block
        self.inner = inner
    }

    init?(_ raw: String) {
        let parts = raw.split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2, TerminalChatImageService.isSafeComponent(String(parts[0])) else { return nil }
        let steps = parts[1].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...2).contains(steps.count), steps.allSatisfy({ ($0 ?? -1) >= 0 }), let block = steps[0] else { return nil }
        self.init(recordID: String(parts[0]), block: block, inner: steps.count == 2 ? steps[1] : nil)
    }

    var rawValue: String { "\(recordID)#\(block)" + (inner.map { ".\($0)" } ?? "") }

    private var path: [TranscriptJSONPathStep] {
        [.key("message"), .key("content"), .index(block)] + (inner.map { [.key("content"), .index($0)] } ?? [])
    }

    static func isImage(_ block: [String: Any]) -> Bool { block["type"] as? String == "image" }

    /// Görselin transkriptteki kopyası — Claude'un gerçekten gördüğü hâli. Dosya
    /// eşlenir (büyük transkript belleğe alınmaz) ve sondan aranır.
    func data(in file: URL) -> Data? {
        guard let content = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        let key = Data("\"uuid\":\"\(recordID)\"".utf8)
        var end = content.endIndex
        while let match = content.range(of: key, options: .backwards, in: content.startIndex..<end) {
            let start = content[..<match.lowerBound].lastIndex(of: Self.newline).map { $0 + 1 } ?? content.startIndex
            let stop = content[match.upperBound...].firstIndex(of: Self.newline) ?? content.endIndex
            let line = TranscriptLineLocation(
                transcriptPath: file.path, sessionID: "", offset: UInt64(start), length: stop - start)
            if let data = TerminalChatImageService.imageData(at: TranscriptImageLocation(line: line, path: path)) {
                return data
            }
            end = start
        }
        return nil
    }

    private static let newline: UInt8 = 0x0A
}
