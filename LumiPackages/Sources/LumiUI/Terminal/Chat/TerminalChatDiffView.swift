import LumiKit
import SwiftUI

/// Dosya adı + sayaçlı fark kutusu — izin kartında henüz uygulanmamış düzenleme
/// (karar 211). Araç satırındaki düzenlemenin başlığı `TerminalChatEditCard`'dadır.
struct TerminalChatDiffView: View {
    let diff: TerminalChatDiff
    /// Tam yol; başlıkta dosya adı, ipucunda yolun tamamı.
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Spacing.md) {
                Text((path as NSString).lastPathComponent)
                    .font(Theme.Chat.body)
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
                TerminalChatDiffCounts(additions: diff.additions, deletions: diff.deletions)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: Theme.Chat.eventRowHeight)
            .accessibilityElement(children: .combine)
            TerminalChatDiffLines(diff: diff, path: path)
        }
        .chatCodeBox()
    }
}

/// `+12 -3`; sıfır olan taraf yazılmaz.
struct TerminalChatDiffCounts: View {
    let additions: Int
    let deletions: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if additions > 0 { Text("+\(additions)").foregroundStyle(Theme.Chat.diffAdded) }
            if deletions > 0 { Text("-\(deletions)").foregroundStyle(Theme.Chat.diffRemoved) }
        }
        .font(Theme.Chat.meta)
        .monospacedDigit()
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(additions) added, \(deletions) removed")
    }
}

/// Birleşik farkın satırları: satır zemini, satır numarası, vurgulu kod; gerçekten
/// değişen karakterler ayrıca işaretli. Numara yalnız gerçek yeri bilinirse yazar.
struct TerminalChatDiffLines: View {
    let diff: TerminalChatDiff
    let path: String

    @Shell private var shell
    @State private var highlighted: TerminalChatDiffCode?

    var body: some View {
        let digits = numberWidth
        let code = highlighted.flatMap { $0.diff == diff ? $0 : nil }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(diff.hunks.enumerated()), id: \.offset) { index, hunk in
                if index > 0 {
                    Rectangle()
                        .fill(Theme.Chat.codeBorder)
                        .frame(height: Theme.Spacing.xs)
                        .accessibilityLabel("Lines not shown")
                }
                let emphasis = TerminalChatDiffEmphasis.ranges(in: hunk)
                ForEach(Array(hunk.lines.enumerated()), id: \.offset) { offset, line in
                    row(line, code: code?.lines[index][offset], emphasis: emphasis[offset], numberWidth: digits)
                }
            }
            if diff.isTruncated {
                Text("Diff truncated")
                    .font(Theme.Chat.meta)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.top, Theme.Spacing.xs)
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: diff) { highlighted = await TerminalChatDiffCode.highlight(diff, path: path, with: shell.highlighter) }
    }

    private func row(_ line: DiffLine, code: AttributedString?, emphasis: Range<Int>?, numberWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if numberWidth > 0 {
                Text((line.newLineNumber ?? line.oldLineNumber).map(String.init) ?? "")
                    .foregroundStyle(Theme.Chat.textMuted)
                    .frame(width: numberWidth, alignment: .trailing)
                    .padding(.horizontal, Theme.Spacing.md)
                    .chatLeading(Theme.Chat.codeLineSpacing)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(palette(line.kind).gutter)
                    .accessibilityHidden(true)
            }
            Text(palette(line.kind).sign)
                .foregroundStyle(palette(line.kind).foreground)
                .padding(.horizontal, Theme.Spacing.md)
                .chatLeading(Theme.Chat.codeLineSpacing)
            Text(text(line, code: code, emphasis: emphasis))
                .foregroundStyle(Theme.Chat.codeText)
                .textSelection(.enabled)
                .chatLeading(Theme.Chat.codeLineSpacing)
                .padding(.trailing, Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Theme.Chat.code)
        .fixedSize(horizontal: false, vertical: true)
        .background(palette(line.kind).row)
    }

    private func text(_ line: DiffLine, code: AttributedString?, emphasis: Range<Int>?) -> AttributedString {
        var text = code ?? AttributedString(line.text.isEmpty ? " " : line.text)
        guard let emphasis, emphasis.upperBound <= text.characters.count else { return text }
        let start = text.index(text.startIndex, offsetByCharacters: emphasis.lowerBound)
        let end = text.index(start, offsetByCharacters: emphasis.count)
        text[start..<end].backgroundColor = palette(line.kind).emphasis
        return text
    }

    private struct RowPalette {
        let sign: String
        let foreground: Color
        let row: Color
        let gutter: Color
        let emphasis: Color
    }

    private func palette(_ kind: DiffLine.Kind) -> RowPalette {
        switch kind {
        case .addition: RowPalette(
            sign: "+", foreground: Theme.Chat.diffAdded, row: Theme.Chat.diffAddedRow,
            gutter: Theme.Chat.diffAddedGutter, emphasis: Theme.Chat.diffAddedEmphasis
        )
        case .deletion: RowPalette(
            sign: "-", foreground: Theme.Chat.diffRemoved, row: Theme.Chat.diffRemovedRow,
            gutter: Theme.Chat.diffRemovedGutter, emphasis: Theme.Chat.diffRemovedEmphasis
        )
        case .context: RowPalette(
            sign: " ", foreground: Theme.Chat.textMuted, row: .clear, gutter: .clear, emphasis: .clear
        )
        }
    }

    /// En uzun satır numarasının genişliği; numara yoksa sıfır.
    private var numberWidth: CGFloat {
        let largest = diff.hunks.flatMap(\.lines).compactMap { $0.newLineNumber ?? $0.oldLineNumber }.max()
        guard let largest else { return 0 }
        let digit = Theme.monoNSFont(size: Theme.Chat.codeSize.scaledPoints).maximumAdvancement.width
        return (CGFloat(String(largest).count) * digit).rounded(.up)
    }
}

/// Farkın satır satır vurgulanmış kodu. Eski ve yeni taraf ayrı birer metin olarak
/// vurgulanır: çok satırlı yorum ve metinler bölünmüş hunk'ta da doğru renklenir.
struct TerminalChatDiffCode {
    /// Vurgunun ait olduğu fark: satır yeni bir farka geçince eskisi çizilmez.
    let diff: TerminalChatDiff
    /// `diff.hunks[i].lines[j]` ile aynı yerleşim.
    let lines: [[AttributedString]]

    @MainActor
    static func highlight(
        _ diff: TerminalChatDiff, path: String, with highlighter: any SyntaxHighlighting
    ) async -> TerminalChatDiffCode? {
        let fileName = (path as NSString).lastPathComponent
        var result: [[AttributedString]] = []
        for hunk in diff.hunks {
            let old = await split(hunk.lines.filter { $0.kind != .addition }, fileName: fileName, with: highlighter)
            let new = await split(hunk.lines.filter { $0.kind != .deletion }, fileName: fileName, with: highlighter)
            guard var oldLines = old?.makeIterator(), var newLines = new?.makeIterator() else { return nil }
            var lines: [AttributedString] = []
            for line in hunk.lines {
                // Bağlam satırı iki tarafta da vardır; ikisi birlikte ilerler.
                let fromOld = line.kind == .addition ? nil : oldLines.next()
                let fromNew = line.kind == .deletion ? nil : newLines.next()
                guard let text = fromNew ?? fromOld else { return nil }
                lines.append(text.characters.isEmpty ? AttributedString(" ") : text)
            }
            result.append(lines)
        }
        return TerminalChatDiffCode(diff: diff, lines: result)
    }

    @MainActor
    private static func split(
        _ lines: [DiffLine], fileName: String, with highlighter: any SyntaxHighlighting
    ) async -> [AttributedString]? {
        guard !lines.isEmpty else { return [] }
        let key = MarkdownHighlightCache.Key(
            code: lines.map(\.text).joined(separator: "\n"), fileName: fileName,
            fontSize: Theme.Chat.codeSize.scaledPoints, isChat: true
        )
        var text = MarkdownHighlightCache.shared.text(for: key)
        if text == nil { text = await TerminalChatHighlightedCode.highlight(key, with: highlighter) }
        guard let text else { return nil }
        var result: [AttributedString] = []
        var start = text.startIndex
        for index in text.characters.indices where text.characters[index] == "\n" {
            result.append(AttributedString(text[start..<index]))
            start = text.characters.index(after: index)
        }
        result.append(AttributedString(text[start...]))
        return result.count == lines.count ? result : nil
    }
}
