import LumiKit
import LumiState
import SwiftUI

/// Chat'in kaydırılan satır listesi (karar 154, 192): ortalı dar okuma sütunu,
/// üstte `Load earlier messages`, sonda bekleyen balonlar ve terminal
/// çalışırken `Working…`. Alttayken yeni içerikle birlikte kayar (dibe sabit —
/// `ChatScrollPin`), yukarıdayken `Jump to bottom` çıkar.
///
/// Liste TEMBEL DEĞİLDİR (karar 207): çizilen aralığın (`Session.window`)
/// bütün satırları kurulur, dolayısıyla belge yüksekliği kesindir. `LazyVStack`
/// çizilmemiş satırları tahmin ediyor, tahmin gerçeğin birkaç katına çıktığında
/// liste hayali belgenin dibine oturup boş görünüyordu (kaydırınca düzeliyordu).
/// Maliyeti pencerenin ağırlık sınırı (`TerminalChatWindow`) tutar.
///
/// İçerik en az görünen alan kadar yüksektir (karar 209): kısa sohbet kutunun
/// hemen üstünde durur ve "dip" SwiftUI'ın `defaultScrollAnchor`'ı ile
/// `ChatScrollPin` için aynı konumdur. Kısa içerikte SwiftUI negatif konum, pin
/// 0 istiyor; ikisi çekişirken liste içeriğin ötesine sıçrıyordu.
struct TerminalChatMessageList: View {
    let meta: TerminalMeta
    let session: TerminalChatStore.Session
    let store: TerminalChatStore
    let documents: TerminalChatDocumentCache
    /// Her artışta liste dibe iner (gönderim).
    let scrollToBottomRequest: Int
    /// Arka plan görev çipinden seçilen satır.
    var revealRequest: TerminalChatRevealRequest?

    @State private var isAtBottom = true
    @State private var jumpRequest = 0

    var body: some View {
        GeometryReader { geometry in
            let column = min(Theme.Chat.columnWidth, max(0, geometry.size.width - Theme.Spacing.xl * 2))
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    rows(column: column, proxy: proxy)
                        .frame(width: column)
                        .padding(.horizontal, Theme.Spacing.xl)
                        .padding(.top, Theme.Spacing.xl)
                        .padding(.bottom, Theme.Spacing.lg)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .bottom)
                        .background {
                            ChatScrollPin(
                                pinRequest: scrollToBottomRequest &+ jumpRequest,
                                onPinnedChange: { pinned in
                                    isAtBottom = pinned
                                    store.setPinnedToBottom(pinned, for: meta.id)
                                }
                            )
                        }
                }
                .defaultScrollAnchor(.bottom)
                .overlay(alignment: .bottom) {
                    if !isAtBottom || session.laterCount > 0 { jumpToBottomButton }
                }
                .onChange(of: revealRequest) { _, request in
                    guard let request else { return }
                    // Bir tur sonra: sayfa yeni açıldıysa satır o zaman ağaçtadır.
                    DispatchQueue.main.async {
                        withAnimation(Theme.Motion.standardEase) { proxy.scrollTo(request.entryID, anchor: .center) }
                    }
                }
                .onChange(of: session.currentMatchID) { _, id in
                    guard let id else { return }
                    withAnimation(Theme.Motion.standardEase) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private func rows(column: CGFloat, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: Theme.Chat.messageSpacing) {
            if session.hiddenCount > 0 {
                loadEarlierButton(proxy: proxy)
            }
            ForEach(session.visibleEntries) { entry in
                row(entry, column: column).id(entry.id)
            }
            if session.laterCount > 0 {
                // Pencere eski bir yere atlamış: sohbetin devamı aşağıda.
                loadLaterButton
            } else {
                ForEach(session.pendingEntries) { entry in
                    row(entry, column: column).id(entry.id)
                }
                if meta.status == .working || session.isCompacting {
                    workingRow
                }
            }
        }
    }

    private func row(_ entry: TerminalChatEntry, column: CGFloat) -> some View {
        TerminalChatRow(
            entry: entry,
            highlight: highlight,
            isCurrentMatch: entry.id == session.currentMatchID,
            documents: documents,
            columnWidth: column
        )
    }

    private var highlight: MarkdownTextHighlight? {
        guard let query = session.highlightQuery, let needle = query.needle else { return nil }
        return MarkdownTextHighlight(needle: needle, options: query.compareOptions)
    }

    /// Tek yükleme göstergesi `LumiSpinner` (karar 175).
    private var workingRow: some View {
        HStack(spacing: Theme.Spacing.sm) {
            LumiSpinner(size: .body, color: Theme.Chat.textMuted, label: "Claude is working")
            Text(session.isCompacting ? "Compacting conversation…" : "Working…")
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.textMuted)
        }
    }

    private func loadEarlierButton(proxy: ScrollViewProxy) -> some View {
        pageButton("Load earlier messages (\(session.hiddenCount))") {
            // Sayfa üstte açılırken okunan yer kaymasın: eski ilk satır tutulur.
            let anchor = session.visibleEntries.first?.id
            store.loadEarlier(meta.id)
            if let anchor {
                DispatchQueue.main.async { proxy.scrollTo(anchor, anchor: .top) }
            }
        }
    }

    /// Sayfa altta açılır; okunan yer zaten yerinde kalır.
    private var loadLaterButton: some View {
        pageButton("Load newer messages (\(session.laterCount))") {
            store.loadLater(meta.id)
        }
    }

    private func pageButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Chat.meta.weight(.medium))
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.xs)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textPrimary,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Radius.md
        ))
        .frame(maxWidth: .infinity)
    }

    private var jumpToBottomButton: some View {
        Button {
            // Pencere eski bir yerdeyse önce sohbetin sonuna döner.
            store.showLatest(meta.id)
            jumpRequest &+= 1
        } label: {
            Label("Jump to bottom", systemImage: "arrow.down")
                .font(Theme.Chat.meta.weight(.medium))
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.xs)
                .overlay(Capsule().stroke(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline))
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textPrimary,
            hoverForeground: Theme.Chat.textPrimary,
            background: Theme.Chat.composer,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.composerRadius
        ))
        .padding(.bottom, Theme.Spacing.md)
    }
}
