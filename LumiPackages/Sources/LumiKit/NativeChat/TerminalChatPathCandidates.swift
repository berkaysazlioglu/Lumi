import Foundation

/// Cevaptaki inline kodlardan dosya yolu olabilecekler (karar 214):
/// `src/a.ts`, `src/a.ts:42`, `~/x.md`. Son sözü disk söyler; burada yalnız yol
/// olamayacaklar elenir.
public enum TerminalChatPathCandidates {
    private static let maxLength = 300
    private static let pattern = try? NSRegularExpression(
        pattern: #"\A(?!https?:|-|@)(?:[^\s:*?"'<>|(){}]*/[^\s:*?"'<>|{}]*[^\s:/]|[^\s:/*?"'<>|(){}]+\.[A-Za-z][A-Za-z0-9]{0,7})(?::\d+){0,2}\z"#
    )

    /// Belgenin bütün bloklarından, ilk görülme sırasıyla ve tekrarsız.
    public static func candidates(in blocks: [MarkdownBlock]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for code in blocks.flatMap(codes) where isCandidate(code) && seen.insert(code).inserted { result.append(code) }
        return result
    }

    static func isCandidate(_ text: String) -> Bool {
        guard text.count <= maxLength, let pattern else { return false }
        return pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func codes(_ block: MarkdownBlock) -> [String] {
        switch block {
        case .heading(_, let content), .paragraph(let content): content.flatMap(codes)
        case .blockQuote(let blocks): blocks.flatMap(codes)
        case .list(let list): list.items.flatMap { $0.blocks.flatMap(codes) }
        case .table(let table): (table.header + table.rows.flatMap { $0 }).flatMap { $0.flatMap(codes) }
        case .codeBlock, .thematicBreak, .html: []
        }
    }

    private static func codes(_ inline: MarkdownInline) -> [String] {
        switch inline {
        case .code(let code): [code]
        case .emphasis(let children), .strong(let children), .strikethrough(let children): children.flatMap(codes)
        case .text, .link, .image, .softBreak, .lineBreak, .html: []
        }
    }
}
