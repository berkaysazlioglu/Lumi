import Foundation
import LumiKit
import SwiftUI

/// Karar 109: satır-içi markdown modeli → tema'lı `AttributedString`.
///
/// İç içe biçim (`***kalın italik***`, link içinde kod) bir stil yığınıyla
/// çözülür: her düğüm üst düğümün stilini devralır, kendi özelliğini ekler.
/// Link'ler `.link` attribute'u taşır; tıklama `MarkdownDocumentView`'ın
/// `openURL` eylemine düşer.
enum MarkdownInlineRenderer {
    /// Satır içi öğelerin renkleri (karar 192: chat stili farklıdır).
    struct Palette {
        var secondary = Theme.textSecondary
        var link = Theme.accentPrimary
        var code = Theme.accentCyan
        var codeBackground = Theme.bgElevated
        /// Zemin `MarkdownChipText`'in çizdiği yuvarlak çiptir.
        var usesCodeChips = false
        /// `nil` = link rengi.
        var linkUnderline: Color?
        var codeSize: Theme.Typography.Size?
        var strong: Color?
        var strongWeight = Font.Weight.bold

        init() {}

        init(style: MarkdownStyle) {
            secondary = style.secondaryText
            link = style.link
            code = style.inlineCode
            codeBackground = style.inlineCodeBackground
            usesCodeChips = style.usesCodeChips
            linkUnderline = style.linkUnderline
            codeSize = style.inlineCodeSize
            strong = style.strongText
            strongWeight = style.strongWeight
        }
    }

    struct Style {
        var size: Theme.Typography.Size
        var weight: Font.Weight = .regular
        var isItalic = false
        var isStrikethrough = false
        var link: URL?
        var color: Color = Theme.textPrimary
        var palette = Palette()
        /// Kaynaktaki tek satır sonu korunur (kullanıcının yazdığı mesaj).
        var keepsLineBreaks = false
        /// Diskte duran yollar: bu inline kodlar link olur (chat).
        var filePaths: [String: URL] = [:]
    }

    static func attributed(_ inlines: [MarkdownInline], style: Style) -> AttributedString {
        inlines.reduce(into: AttributedString()) { result, inline in
            result.append(attributed(inline, style: style))
        }
    }

    private static func attributed(_ inline: MarkdownInline, style: Style) -> AttributedString {
        switch inline {
        case .text(let text):
            return run(text, style: style)
        case .softBreak:
            return run(style.keepsLineBreaks ? "\n" : " ", style: style)
        case .lineBreak:
            return run("\n", style: style)
        case .html(let html):
            return run(html, style: style, font: Theme.Typography.mono(style.size.stepped(-1)), color: style.palette.secondary)
        case .code(let code):
            let size = style.palette.codeSize ?? style.size.stepped(-1)
            var style = style
            if let path = style.filePaths[code] { style.link = path }
            let color = style.link == nil ? style.palette.code : style.palette.link
            var piece = run(code, style: style, font: Theme.Typography.mono(size), color: color)
            if style.palette.usesCodeChips {
                piece[MarkdownCodeChipKey.self] = style.palette.codeBackground
                piece.underlineStyle = nil
            } else {
                piece.backgroundColor = style.palette.codeBackground
            }
            return piece
        case .emphasis(let children):
            var nested = style
            nested.isItalic = true
            return attributed(children, style: nested)
        case .strong(let children):
            var nested = style
            nested.weight = style.palette.strongWeight
            if style.link == nil, let strong = style.palette.strong { nested.color = strong }
            return attributed(children, style: nested)
        case .strikethrough(let children):
            var nested = style
            nested.isStrikethrough = true
            return attributed(children, style: nested)
        case .link(let destination, let content):
            var nested = style
            nested.link = destination.flatMap(linkURL)
            nested.color = style.palette.link
            return attributed(content, style: nested)
        case .image(_, let alt):
            // Görsel yüklenmez (karar 109 kapsam dışı): alt metni işaretli kalır.
            var nested = style
            nested.isItalic = true
            nested.color = style.palette.secondary
            return run("[\(alt.isEmpty ? "image" : alt)]", style: nested)
        }
    }

    private static func run(
        _ text: String,
        style: Style,
        font: Font? = nil,
        color: Color? = nil
    ) -> AttributedString {
        var piece = AttributedString(text)
        var resolved = font ?? Theme.Typography.ui(style.size, weight: style.weight)
        if style.isItalic { resolved = resolved.italic() }
        piece.font = resolved
        piece.foregroundColor = color ?? style.color
        if style.isStrikethrough { piece.strikethroughStyle = .single }
        if let link = style.link {
            piece.link = link
            piece.underlineStyle = Text.LineStyle(color: style.palette.linkUnderline)
        }
        return piece
    }

    /// `#anchor`, göreli yol ve mutlak URL hepsi `URL(string:)` ile taşınır;
    /// yorumlamayı `MarkdownLinkTarget` yapar. Boşluklu yol kaçışlanır.
    private static func linkURL(_ destination: String) -> URL? {
        URL(string: destination)
            ?? destination.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }
}
