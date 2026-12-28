import AppKit
import LumiKit
import SwiftUI

/// Sohbetteki kod bloğu (karar 214): dili varsa başlıkta adı, satır sarma ve
/// kopyala; dilsiz blokta düğmeler hover'da köşede belirir. Uzun satır, sarma
/// açılana dek yatay kayar.
struct TerminalChatCodeBlock: View {
    let language: String?
    let code: String
    let highlighter: any SyntaxHighlighting
    var memoryKey: String?

    var body: some View {
        // Sarma bir "açık satır" değildir: anahtarı turun önekini taşımaz, tur
        // yine kendiliğinden katlanabilir.
        TerminalChatDisclosure(key: "wrap:\(memoryKey ?? ""):\(code.hashValue)") { isWrapped in
            if let title = MarkdownCodeLanguage.title(for: language) {
                VStack(alignment: .leading, spacing: 0) {
                    header(title, isWrapped)
                    content(isWrapped.wrappedValue)
                        .padding(.top, Theme.Spacing.xxs)
                        .padding(.bottom, Theme.Spacing.lg)
                }
                .chatCodeBox()
            } else {
                HoverReader { isHovering in
                    content(isWrapped.wrappedValue)
                        .padding(.vertical, Theme.Spacing.lg)
                        .chatCodeBox()
                        .overlay(alignment: .topTrailing) {
                            buttons(isWrapped)
                                .padding(Theme.Spacing.sm)
                                .opacity(isHovering ? 1 : 0)
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func header(_ title: String, _ isWrapped: Binding<Bool>) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(title)
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.textMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
            buttons(isWrapped)
        }
        .padding(.leading, Theme.Spacing.lg)
        .padding(.trailing, Theme.Spacing.sm)
        .frame(height: Theme.Chat.codeHeaderHeight)
    }

    private func buttons(_ isWrapped: Binding<Bool>) -> some View {
        HStack(spacing: Theme.Spacing.xxs) {
            IconButton(
                systemName: "text.append",
                label: isWrapped.wrappedValue ? "Disable line wrap" : "Wrap lines",
                size: Theme.Chat.metaSize, weight: .regular, side: Theme.Chat.iconButtonSide,
                cornerRadius: Theme.Chat.rowRadius, role: .toggle, isActive: isWrapped.wrappedValue
            ) { isWrapped.wrappedValue.toggle() }
            TerminalChatCopyButton(text: code, label: "Copy code")
        }
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
    }

    @ViewBuilder
    private func content(_ isWrapped: Bool) -> some View {
        let text = TerminalChatHighlightedCode(
            code: code, fileName: MarkdownCodeLanguage.fileName(for: language), highlighter: highlighter
        )
        .chatLeading(Theme.Chat.codeLineSpacing)
        .textSelection(.enabled)
        if isWrapped {
            text
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal) {
                text
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, Theme.Spacing.lg)
            }
        }
    }
}

/// Dosya adına göre vurgulanmış kod. Vurgu main dışında üretilir ve süreç
/// ömürlü önbellektedir (karar 207); gelene kadar aynı ölçüde düz metin durur.
struct TerminalChatHighlightedCode: View {
    let code: String
    let fileName: String?
    let highlighter: any SyntaxHighlighting

    @State private var highlighted: (code: String, text: AttributedString)?

    var body: some View {
        Group {
            if let text = currentText { Text(text) } else { Text(code) }
        }
        .font(Theme.Chat.code)
        .foregroundStyle(Theme.Chat.codeText)
        .task(id: code) {
            guard let key, currentText == nil else { return }
            highlighted = await Self.highlight(key, with: highlighter).map { (code, $0) }
        }
    }

    private var key: MarkdownHighlightCache.Key? {
        fileName.map {
            MarkdownHighlightCache.Key(code: code, fileName: $0, fontSize: Theme.Chat.codeSize.scaledPoints, isChat: true)
        }
    }

    private var currentText: AttributedString? {
        if let highlighted, highlighted.code == code { return highlighted.text }
        return key.flatMap(MarkdownHighlightCache.shared.text(for:))
    }

    /// Vurgu yalnız renk katar: yazı tipi ve düz metin rengi sohbetindir, yoksa
    /// renk gelince satırlar yeniden akardı.
    static func highlight(
        _ key: MarkdownHighlightCache.Key, with highlighter: any SyntaxHighlighting
    ) async -> AttributedString? {
        let result = await highlighter.highlight(
            code: key.code, fileName: key.fileName, fontSize: key.fontSize, palette: .chat
        )
        guard result.length > 0 else { return nil }
        let colored = NSMutableAttributedString(attributedString: result)
        let whole = NSRange(location: 0, length: colored.length)
        colored.removeAttribute(.font, range: whole)
        result.enumerateAttribute(.foregroundColor, in: whole) { color, range, _ in
            if color as? NSColor == Theme.NS.textPrimary { colored.removeAttribute(.foregroundColor, range: range) }
        }
        guard let text = try? AttributedString(colored, including: \.appKit) else { return nil }
        MarkdownHighlightCache.shared.store(text, for: key)
        return text
    }
}
