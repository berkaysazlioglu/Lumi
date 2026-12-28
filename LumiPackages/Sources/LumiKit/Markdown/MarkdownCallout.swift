import Foundation

/// GitHub bildirimi: `> [!NOTE]` ile başlayan alıntı (karar 214).
public struct MarkdownCallout: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case note = "NOTE"
        case tip = "TIP"
        case important = "IMPORTANT"
        case warning = "WARNING"
        case caution = "CAUTION"

        public var title: String { rawValue.capitalized }
    }

    public let kind: Kind
    /// İşaret satırından sonrası.
    public let blocks: [MarkdownBlock]

    /// İlk satırı bir bildirim işareti olmayan alıntıda `nil`.
    public init?(quote blocks: [MarkdownBlock]) {
        guard case .paragraph(let inlines)? = blocks.first else { return nil }
        let breakIndex = inlines.firstIndex { $0 == .softBreak || $0 == .lineBreak } ?? inlines.endIndex
        let marker = Array(inlines[..<breakIndex]).plainText.trimmingCharacters(in: .whitespaces)
        guard marker.hasPrefix("[!"), marker.hasSuffix("]"),
              let kind = Kind(rawValue: marker.dropFirst(2).dropLast().uppercased()) else { return nil }
        self.kind = kind
        let rest = Array(inlines[breakIndex...].dropFirst())
        self.blocks = (rest.isEmpty ? [] : [.paragraph(rest)]) + blocks.dropFirst()
    }
}
