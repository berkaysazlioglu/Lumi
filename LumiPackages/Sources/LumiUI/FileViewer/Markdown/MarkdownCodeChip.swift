import SwiftUI

/// Inline kodun yuvarlak köşeli zemini (karar 214). `AttributedString`'in kendi
/// `backgroundColor`'ı köşelidir ve satır payını da boyar; çip yalnız sözcüğün
/// arkasındadır. macOS 14'te düz zemine düşer.
///
/// Seçilebilir `Text` özel çiziciyi (`TextRenderer`) uygulamaz; çiplerin yeri
/// metnin yayımladığı yerleşimden (`Text.LayoutKey`) okunur — ikinci bir metin
/// yerleşimi kurulmaz.
struct MarkdownChipText: View {
    let text: AttributedString

    var body: some View {
        if let color = text.runs.lazy.compactMap({ $0[MarkdownCodeChipKey.self] }).first {
            if #available(macOS 15, *) {
                Self.pieces(Self.spaced(text))
                    .textSelection(.enabled)
                    .backgroundPreferenceValue(Text.LayoutKey.self, alignment: .topLeading) { layouts in
                        // Zemin metnin kendi çerçevesindedir: yerleşimin başlangıcı sıfırdır.
                        if let layout = layouts.first?.layout {
                            MarkdownCodeChip.path(in: layout).fill(color)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            } else {
                Text(Self.flattened(text)).textSelection(.enabled)
            }
        } else {
            Text(text).textSelection(.enabled)
        }
    }

    /// Çipin iki yanındaki boşluk harf aralığından gelir: metne karakter eklenseydi
    /// kopyalanan seçim kirlenirdi.
    private static func spaced(_ text: AttributedString) -> AttributedString {
        var result = text
        for (color, range) in text.runs[MarkdownCodeChipKey.self] where color != nil {
            result[text.characters.index(before: range.upperBound)..<range.upperBound].kern = chipPadding
            guard range.lowerBound > text.startIndex else { continue }
            result[text.characters.index(before: range.lowerBound)..<range.lowerBound].kern = chipPadding
        }
        return result
    }

    nonisolated fileprivate static var chipPadding: CGFloat { Theme.scaled(3) }

    /// Çip özniteliği `Text`'e parça parça verilir; metin tek akış kalır.
    @available(macOS 15, *)
    private static func pieces(_ text: AttributedString) -> Text {
        text.runs[MarkdownCodeChipKey.self].reduce(Text(verbatim: "")) { result, run in
            let piece = Text(AttributedString(text[run.1]))
            return result + (run.0 == nil ? piece : piece.customAttribute(MarkdownCodeChip()))
        }
    }

    private static func flattened(_ text: AttributedString) -> AttributedString {
        var result = text
        for (color, range) in text.runs[MarkdownCodeChipKey.self] where color != nil { result[range].backgroundColor = color }
        return result
    }
}

enum MarkdownCodeChipKey: AttributedStringKey {
    typealias Value = Color
    static let name = "lumi.markdown.codeChip"
}

@available(macOS 15, *)
private struct MarkdownCodeChip: TextAttribute {
    /// Bütün çipler tek şekildir (bir metindeki çipler aynı renktedir).
    static func path(in layout: Text.Layout) -> Path {
        var path = Path()
        for line in layout {
            var chip: CGRect?
            for run in line {
                if run[MarkdownCodeChip.self] != nil {
                    let bounds = run.typographicBounds.rect
                    chip = chip.map { $0.union(bounds) } ?? bounds
                } else {
                    add(chip, to: &path)
                    chip = nil
                }
            }
            add(chip, to: &path)
        }
        return path
    }

    /// Sağdaki pay son harfin aralığıyla kutuya zaten dahildir.
    private static func add(_ chip: CGRect?, to path: inout Path) {
        guard let chip else { return }
        let padding = MarkdownChipText.chipPadding
        let vertical = Theme.scaled(1)
        path.addRoundedRect(
            in: CGRect(x: chip.minX - padding, y: chip.minY - vertical, width: chip.width + padding, height: chip.height + vertical * 2),
            cornerSize: CGSize(width: Theme.Radius.sm, height: Theme.Radius.sm)
        )
    }
}
