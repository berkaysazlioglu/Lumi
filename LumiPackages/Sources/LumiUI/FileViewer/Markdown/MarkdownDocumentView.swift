import LumiKit
import SwiftUI

/// Karar 109: FileViewer view modunda markdown dökümanının GitHub düzeninde
/// render'ı — cmark-gfm ağacı (`MarkdownDocument`) native SwiftUI bloklarıyla
/// çizilir: başlık merdiveni (H1/H2 alt çizgili), birleşik paragraflar, iç içe
/// ve görev listeleri, alıntı, vurgulu kod blokları, ızgara tablolar.
///
/// Diff modu bilinçli olarak satır tabanlı `MarkdownDiffView`'da kalır:
/// ekleme/silme işaretleri kaynak satırına bağlıdır, blok ağacı satır tutmaz.
struct MarkdownDocumentView: View {
    let document: MarkdownDocument
    let highlighter: any SyntaxHighlighting
    /// Tıklanan link (`MarkdownLinkTarget` çözer).
    let onOpenLink: (URL) -> Void
    /// Karar 113: `Both`'ta editörle kaydırma senkronu.
    var scrollSync: MarkdownScrollSync?

    private static let contentSpace = "markdownScrollContent"

    /// Okunabilir satır uzunluğu: geniş modalda metin kenardan kenara akmaz
    /// (GitHub'ın makale genişliği paritesi).
    private static var readableWidth: CGFloat { Theme.scaled(980) }

    var body: some View {
        ScrollView(.vertical) {
            MarkdownBlocksView(
                blocks: document.blocks,
                context: MarkdownRenderContext(highlighter: highlighter),
                offsetSpace: scrollSync == nil ? nil : Self.contentSpace
            )
            .frame(maxWidth: Self.readableWidth, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.xxxl)
            .padding(.vertical, Theme.Spacing.xxl)
            .frame(maxWidth: .infinity, alignment: .center)
            .coordinateSpace(name: Self.contentSpace)
            .background {
                if let scrollSync {
                    EnclosingScrollViewReader { scrollSync.attachPreview($0) }
                }
            }
        }
        .onPreferenceChange(MarkdownBlockOffsetsKey.self) { offsets in
            MainActor.assumeIsolated { scrollSync?.blockOffsets = offsets }
        }
        .onAppear { scrollSync?.blockStartLines = document.blockStartLines }
        .onChange(of: document.blockStartLines) { _, lines in scrollSync?.blockStartLines = lines }
        .background(Theme.bgSurface)
        .environment(\.openURL, OpenURLAction { url in
            onOpenLink(url)
            return .handled
        })
    }
}

/// Bloklar arası aktarılan render durumu (iç içe liste derinliği, alıntı
/// içinde ikincil metin rengi).
struct MarkdownRenderContext {
    let highlighter: any SyntaxHighlighting
    var size: Theme.Typography.Size = .base
    /// Karar 192: renk/çizgi seçenekleri — FileViewer `.document`, chat `.chat`.
    var style: MarkdownStyle = .document
    /// Metin rengi; alıntı içinde ikincil renge iner. `nil` = `style.text`.
    var textColorOverride: Color?
    var listDepth = 0
    /// Karar 152: chat aramasının metin içi vurgusu.
    var highlight: MarkdownTextHighlight?
    /// Karar 152: kod bloklarında kopyala butonu (chat görünümü).
    var showsCodeCopy = false
    /// Kapalıysa metin kendi genişliğindedir (kullanıcı balonu içeriğini sarar).
    var fillsWidth = true
    /// Kaynaktaki tek satır sonu satır sonu kalır.
    var keepsLineBreaks = false
    /// Kod bloğunun "satırları sar" seçiminin hatırlandığı anahtarın öneki.
    var memoryKey: String?
    /// Link olacak inline kodlar (`TerminalChatPathLinks`).
    var filePaths: [String: URL] = [:]

    /// Satır içi metin + (varsa) arama vurgusu.
    func attributed(_ inlines: [MarkdownInline], style: MarkdownInlineRenderer.Style) -> AttributedString {
        let text = MarkdownInlineRenderer.attributed(inlines, style: style)
        return highlight?.apply(to: text) ?? text
    }

    var textColor: Color { textColorOverride ?? style.text }

    func inlineStyle(size: Theme.Typography.Size? = nil, weight: Font.Weight = .regular) -> MarkdownInlineRenderer.Style {
        var inline = MarkdownInlineRenderer.Style(size: size ?? self.size, weight: weight, color: textColor)
        inline.palette = MarkdownInlineRenderer.Palette(style: style)
        inline.keepsLineBreaks = keepsLineBreaks
        inline.filePaths = filePaths
        if style.inlineCodeInheritsText { inline.palette.code = textColor }
        // Başlık ve tablo başlığı zaten kalındır.
        if weight != .regular { inline.palette.strong = nil }
        return inline
    }
}

/// Blok dizisi; liste maddesi ve alıntı içinde özyinelemeli kullanılır.
struct MarkdownBlocksView: View {
    let blocks: [MarkdownBlock]
    let context: MarkdownRenderContext
    var spacing: CGFloat = Theme.Spacing.lg
    /// Doluysa her blok üst kenarını bu koordinat uzayında bildirir (karar 113;
    /// yalnız üst düzey).
    var offsetSpace: String?

    var body: some View {
        let gaps = context.style.rhythm == .chat ? MarkdownChatRhythm.gaps(blocks, isNested: context.listDepth > 0) : nil
        VStack(alignment: .leading, spacing: gaps == nil ? spacing : 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                MarkdownBlockView(block: block, context: context)
                    .padding(.top, gaps?[index] ?? 0)
                    .background {
                        if let offsetSpace {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: MarkdownBlockOffsetsKey.self,
                                    value: [index: geometry.frame(in: .named(offsetSpace)).minY]
                                )
                            }
                        }
                    }
            }
        }
        .frame(maxWidth: context.fillsWidth ? .infinity : nil, alignment: .leading)
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let context: MarkdownRenderContext

    var body: some View {
        switch block {
        case .heading(let level, let content):
            heading(level: level, content: content)
        case .paragraph(let inlines):
            prose(inlines)
        case .blockQuote(let children):
            quote(children)
        case .list(let list):
            MarkdownListView(list: list, context: context)
        case .codeBlock(let language, let code) where context.style.usesChatCodeBlock:
            TerminalChatCodeBlock(
                language: language, code: code, highlighter: context.highlighter, memoryKey: context.memoryKey
            )
        case .codeBlock(let language, let code):
            MarkdownCodeBlockView(
                language: language,
                code: code,
                highlighter: context.highlighter,
                size: context.size,
                style: context.style,
                showsCopy: context.showsCodeCopy
            )
        case .table(let table):
            MarkdownTableView(table: table, context: context)
        case .thematicBreak:
            let isChat = context.style.rhythm == .chat
            Rectangle()
                .fill(context.style.rule)
                .frame(height: isChat ? Theme.Stroke.hairline : Theme.scaled(2))
                .padding(.vertical, isChat ? 0 : Theme.Spacing.sm)
        case .html(let html):
            Text(html)
                .font(Theme.Typography.mono(context.size.stepped(-1)))
                .foregroundStyle(context.style.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func prose(_ inlines: [MarkdownInline]) -> some View {
        MarkdownChipText(text: context.attributed(inlines, style: context.inlineStyle()))
            .lineSpacing(context.style.proseLineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, context.style.proseInset)
    }

    @ViewBuilder
    private func heading(level: Int, content: [MarkdownInline]) -> some View {
        if context.style.usesChatHeadings {
            let size = MarkdownChatRhythm.headingSize(level, base: context.size)
            MarkdownChipText(text: context.attributed(content, style: context.inlineStyle(size: size, weight: .semibold)))
                .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
        } else {
            documentHeading(level: level, content: content)
        }
    }

    private func documentHeading(level: Int, content: [MarkdownInline]) -> some View {
        let size = MarkdownRowFormatting.headingSize(level, base: context.size)
        var style = context.inlineStyle(size: size, weight: level <= 2 ? .bold : .semibold)
        if level <= 2 { style.color = context.style.headingAccent }
        if level >= 6 { style.color = context.style.secondaryText }
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(context.attributed(content, style: style))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if level <= 2, context.style.showsHeadingRule {
                Rectangle().fill(context.style.rule).frame(height: Theme.Stroke.hairline)
            }
        }
        .padding(.top, level <= 2 ? Theme.Spacing.md : Theme.Spacing.xs)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func quote(_ children: [MarkdownBlock]) -> some View {
        if context.style.showsCallouts, let callout = MarkdownCallout(quote: children) {
            TerminalChatCallout(callout: callout, context: context)
        } else {
            plainQuote(children)
        }
    }

    private func plainQuote(_ children: [MarkdownBlock]) -> some View {
        var nested = context
        nested.textColorOverride = context.style.secondaryText
        return HStack(alignment: .top, spacing: Theme.Spacing.lg) {
            Rectangle()
                .fill(context.style.quoteBar)
                .frame(width: context.style.quoteBarWidth)
            MarkdownBlocksView(blocks: children, context: nested, spacing: Theme.Spacing.md)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Liste

private struct MarkdownListView: View {
    let list: MarkdownList
    let context: MarkdownRenderContext

    private var markerWidth: CGFloat { context.style.listMarkerWidth ?? Theme.scaled(22) }

    var body: some View {
        var nested = context
        nested.listDepth += 1
        return VStack(alignment: .leading, spacing: itemSpacing) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: context.style.listMarkerGap ?? Theme.Spacing.xs) {
                    marker(for: item, index: index)
                        .fixedSize(horizontal: context.style.listMarkerWidth != nil, vertical: false)
                        .frame(width: markerWidth, alignment: .trailing)
                    MarkdownBlocksView(blocks: item.blocks, context: nested, spacing: Theme.Spacing.xs)
                }
            }
        }
    }

    private var itemSpacing: CGFloat {
        context.style.rhythm == .chat ? MarkdownChatRhythm.listItemGap : Theme.Spacing.xs
    }

    @ViewBuilder
    private func marker(for item: MarkdownListItem, index: Int) -> some View {
        if let isChecked = item.checkbox {
            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                .font(Theme.Typography.ui(context.size))
                .foregroundStyle(isChecked ? context.style.checkbox : context.style.secondaryText)
                .accessibilityLabel(isChecked ? "Completed" : "Not completed")
        } else if let start = list.startIndex {
            Text("\(start + index).")
                .font(Theme.Typography.ui(context.size))
                .monospacedDigit()
                .foregroundStyle(context.style.secondaryText)
        } else {
            Text(MarkdownListMarker.bullet(depth: context.listDepth))
                .font(Theme.Typography.ui(context.size, weight: .bold))
                .foregroundStyle(context.style.bullet)
        }
    }
}

/// GitHub paritesi: derinlik arttıkça dolu → boş → kare madde işareti.
enum MarkdownListMarker {
    static func bullet(depth: Int) -> String {
        switch depth % 3 {
        case 0: return "•"
        case 1: return "◦"
        default: return "▪"
        }
    }
}

// MARK: - Kod bloğu

/// Fence diliyle vurgulanır (`SyntaxHighlighting`, async); dil bilinmiyorsa
/// düz monospace. Uzun satır sarılmaz, blok yatay kayar (GitHub paritesi).
private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String
    let highlighter: any SyntaxHighlighting
    let size: Theme.Typography.Size
    var style: MarkdownStyle = .document
    var showsCopy = false

    /// Vurgu hangi kod için üretildiyse onunla tutulur: Both'ta kod değişince
    /// eski vurgu yeni metnin yerine bir an bile çizilmez (karar 113).
    @State private var highlighted: (code: String, text: AttributedString)?

    var body: some View {
        ScrollView(.horizontal) {
            Group {
                if let text = highlightedText {
                    Text(text)
                } else {
                    Text(code)
                        .font(Theme.Typography.mono(size.stepped(-1)))
                        .foregroundStyle(style.text)
                }
            }
            .lineSpacing(Theme.Spacing.xxs)
            .fixedSize(horizontal: true, vertical: true)
            .textSelection(.enabled)
            .padding(Theme.Spacing.lg)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.codeBlockBackground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Theme.Spacing.xs) {
                if let language {
                    Text(language.lowercased())
                        .font(Theme.Typography.mono(.caption, weight: .semibold))
                        .foregroundStyle(style.codeLanguage)
                        .allowsHitTesting(false)
                }
                if showsCopy {
                    CopyIconButton(text: code, label: "Copy code")
                }
            }
            .padding(Theme.Spacing.sm)
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .strokeBorder(style.codeBlockBorder, lineWidth: Theme.Stroke.hairline)
                .allowsHitTesting(false)
        )
        .task(id: code) {
            guard let key = cacheKey, MarkdownHighlightCache.shared.text(for: key) == nil else { return }
            let result = await highlighter.highlight(code: code, fileName: key.fileName, fontSize: key.fontSize)
            // Vurgulayıcı boş dönerse (dil tanınmadı) düz metin kalır.
            guard result.length > 0 else { return }
            guard let text = try? AttributedString(result, including: \.appKit) else { return }
            MarkdownHighlightCache.shared.store(text, for: key)
            highlighted = (code, text)
        }
    }

    private var cacheKey: MarkdownHighlightCache.Key? {
        MarkdownCodeLanguage.fileName(for: language).map {
            MarkdownHighlightCache.Key(code: code, fileName: $0, fontSize: size.stepped(-1).scaledPoints)
        }
    }

    /// Bu görünümün ürettiği vurgu ya da daha önce üretilmiş olanı (karar 207):
    /// satır yeniden kurulduğunda (liste penceresi değişti, görünüm yeniden
    /// doğdu) aynı kod yeniden vurgulanmaz ve bir an düz metin çizilmez.
    private var highlightedText: AttributedString? {
        if let highlighted, highlighted.code == code { return highlighted.text }
        return cacheKey.flatMap(MarkdownHighlightCache.shared.text(for:))
    }
}

/// Vurgulanmış kod bloklarının süreç ömürlü önbelleği: anahtar kodun kendisi,
/// dili ve punto.
@MainActor
final class MarkdownHighlightCache {
    static let shared = MarkdownHighlightCache()

    struct Key: Hashable {
        let code: String
        let fileName: String
        let fontSize: CGFloat
        /// Sohbetin yazı tipi ve düz metin rengiyle üretilmiş hâli (karar 214).
        var isChat = false
    }

    private final class Entry {
        let text: AttributedString
        init(_ text: AttributedString) { self.text = text }
    }

    private final class KeyBox: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? KeyBox)?.key == key }
    }

    /// Önbellekte tutulan toplam kod uzunluğunun üst sınırı (UTF-8 bayt).
    static let costLimit = 4 * 1024 * 1024

    private let cache: NSCache<KeyBox, Entry> = {
        let cache = NSCache<KeyBox, Entry>()
        cache.totalCostLimit = MarkdownHighlightCache.costLimit
        return cache
    }()

    func text(for key: Key) -> AttributedString? {
        cache.object(forKey: KeyBox(key))?.text
    }

    func store(_ text: AttributedString, for key: Key) {
        cache.setObject(Entry(text), forKey: KeyBox(key), cost: key.code.utf8.count)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

#if DEBUG
#Preview("MarkdownDocumentView") {
    MarkdownDocumentView(
        document: MarkdownDocument(blocks: [
            .heading(level: 1, content: [.text("ContainerSystem — findings report")]),
            .paragraph([.text("A project-agnostic reading of "), .strong([.text("findings")]), .text(" C1–C3.")]),
            .heading(level: 2, content: [.text("Summary")]),
            .table(MarkdownTable(
                alignments: [.leading, .leading, .center],
                header: [[.text("#")], [.text("Finding")], [.text("Value")]],
                rows: [
                    [[.text("C1")], [.text("No constructor or type injection")], [.text("High")]],
                    [[.text("C2")], [.text("No "), .code("collection"), .text(" injection")], [.text("High")]],
                ]
            )),
            .list(MarkdownList(startIndex: nil, items: [
                MarkdownListItem(checkbox: true, blocks: [.paragraph([.text("done")])]),
                MarkdownListItem(checkbox: false, blocks: [.paragraph([.text("open")])]),
            ])),
            .codeBlock(language: "swift", code: "let container = Container()"),
        ]),
        highlighter: ShellContext.preview().highlighter,
        onOpenLink: { _ in }
    )
    .frame(width: 760, height: 560)
}
#endif
