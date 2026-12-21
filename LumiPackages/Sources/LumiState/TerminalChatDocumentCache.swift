import Foundation
import LumiKit

/// Satır başına parse edilmiş markdown — satır her yeniden çizildiğinde
/// (hover, arama) aynı metin yeniden parse edilmesin.
///
/// Terminal başınadır ve `TerminalChatStore`'da yaşar (karar 207): eskiden
/// görünümün `@State`'iydi ve görünüm her yeniden kurulduğunda (grid ⇄
/// maximize, sekme geçişi) bütün görünen satırlar yeniden parse ediliyordu.
@MainActor
public final class TerminalChatDocumentCache {
    private var documents: [String: (text: String, document: MarkdownDocument)] = [:]

    public init() {}

    public func document(for entry: TerminalChatEntry, parser: any MarkdownParsing) -> MarkdownDocument {
        document(id: entry.id, text: entry.text, parser: parser)
    }

    /// Satırın gövdesi dışındaki markdown'lar (ajan raporu, sıkıştırma özeti).
    public func document(id: String, text: String, parser: any MarkdownParsing) -> MarkdownDocument {
        if let cached = documents[id], cached.text == text { return cached.document }
        let document = parser.parse(text)
        documents[id] = (text, document)
        return document
    }

    /// Önbellekteki belge sayısı (test gözlemi).
    public var count: Int { documents.count }
}
