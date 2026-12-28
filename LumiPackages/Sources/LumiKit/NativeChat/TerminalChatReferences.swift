import Foundation

/// Bir mesajın içindeki kod blokları ve linkler — sağ tık menüsü için
/// (karar 214). Yazı seçiminde neyin üstünde durulduğu bilinmez; menü
/// mesajdakileri sunar.
public struct TerminalChatReferences: Sendable, Equatable {
    public struct Link: Sendable, Equatable {
        public let title: String
        public let destination: String

        public init(title: String, destination: String) {
            self.title = title
            self.destination = destination
        }
    }

    public private(set) var codeBlocks: [String] = []
    /// Aynı hedef bir kez.
    public private(set) var links: [Link] = []

    public init(_ document: MarkdownDocument) {
        document.blocks.forEach { add($0) }
    }

    private mutating func add(_ block: MarkdownBlock) {
        switch block {
        case .heading(_, let content), .paragraph(let content):
            add(content)
        case .blockQuote(let blocks):
            blocks.forEach { add($0) }
        case .list(let list):
            list.items.flatMap(\.blocks).forEach { add($0) }
        case .codeBlock(_, let code):
            codeBlocks.append(code)
        case .table(let table):
            (table.header + table.rows.flatMap { $0 }).forEach { add($0) }
        case .thematicBreak, .html:
            break
        }
    }

    private mutating func add(_ inlines: [MarkdownInline]) {
        for inline in inlines {
            switch inline {
            case .link(let destination?, let content) where !links.contains(where: { $0.destination == destination }):
                links.append(Link(title: content.plainText, destination: destination))
            case .emphasis(let children), .strong(let children), .strikethrough(let children):
                add(children)
            default:
                break
            }
        }
    }
}
