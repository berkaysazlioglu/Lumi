import LumiKit
import SwiftUI

/// GFM tablosu: başlık satırı kalın + yükseltilmiş zemin, satırlar zebra,
/// hücreler ızgara çizgili ve sütun hizalı. Sütun genişliği içeriğe göre
/// paylaştırılır (`MarkdownTableLayout`); tablo kabı zorla doldurmaz. Chat
/// stilinde (karar 214) köşeleri yuvarlak tek çerçeve ve tek ince çizgiler.
struct MarkdownTableView: View {
    let table: MarkdownTable
    let context: MarkdownRenderContext

    private var style: MarkdownStyle { context.style }
    private var isGrid: Bool { style.tableRules == .grid }

    var body: some View {
        MarkdownTableLayout(columnCount: table.columnCount) {
            ForEach(0..<table.columnCount, id: \.self) { column in
                cell(table.header[column], row: 0, column: column, background: style.tableHeaderBackground)
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                ForEach(0..<table.columnCount, id: \.self) { column in
                    cell(
                        row[column],
                        row: index + 1,
                        column: column,
                        background: index.isMultiple(of: 2) ? style.tableRowBackground : style.tableStripeBackground
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(style.rule, lineWidth: Theme.Stroke.hairline)
                .allowsHitTesting(false)
        )
        .frame(maxWidth: context.fillsWidth ? .infinity : nil, alignment: .leading)
    }

    private var cornerRadius: CGFloat { isGrid ? 0 : Theme.Radius.lg }

    /// `row == 0` başlıktır.
    private func cell(_ inlines: [MarkdownInline], row: Int, column: Int, background: Color) -> some View {
        let alignment = table.alignments[column]
        let weight: Font.Weight = row == 0 ? .semibold : .regular
        return MarkdownChipText(text: context.attributed(inlines, style: context.inlineStyle(weight: weight)))
            .multilineTextAlignment(Self.textAlignment(alignment))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, isGrid ? Theme.Spacing.lg : Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(alignment))
            .background(background)
            .overlay(alignment: .bottom) {
                if !isGrid, row < table.rows.count { rule.frame(height: Theme.Stroke.hairline) }
            }
            .overlay(alignment: .trailing) {
                if !isGrid, column < table.columnCount - 1 { rule.frame(width: Theme.Stroke.hairline) }
            }
            .overlay(
                Rectangle()
                    .strokeBorder(isGrid ? style.rule : .clear, lineWidth: Theme.Stroke.hairline)
                    .allowsHitTesting(false)
            )
    }

    private var rule: some View {
        Rectangle().fill(style.rule).allowsHitTesting(false)
    }

    private static func alignment(_ alignment: MarkdownTable.Alignment) -> Alignment {
        switch alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private static func textAlignment(_ alignment: MarkdownTable.Alignment) -> TextAlignment {
        switch alignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}
