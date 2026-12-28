import LumiKit
import LumiState
import SwiftUI

/// Chat'in kaydırılan satır listesi (karar 154, 192, 214): ortalı okuma sütunu,
/// üstte `Load earlier messages`, sonda bekleyen balonlar ve ajan çalışırken
/// etkinlik satırı. Alttayken yeni içerikle birlikte kayar (`ChatScrollPin`),
/// yukarıdayken `Jump to latest` çıkar; sağ kenarda mesaj rayı durur.
///
/// Listenin ucuna yaklaşınca sıradaki satırlar kendiliğinden gelir (karar 210):
/// yukarı kaydırdıkça eskiler, aşağı dönerken yeniler; okunan satır yerinde
/// kalır. `Load … messages` düğmeleri kaydırmayan kullanım (VoiceOver) içindir.
///
/// Liste TEMBEL DEĞİLDİR (karar 207): çizilen aralığın (`Session.window`)
/// bütün satırları kurulur, dolayısıyla belge yüksekliği kesindir. `LazyVStack`
/// çizilmemiş satırları tahmin ediyor, tahmin gerçeğin birkaç katına çıktığında
/// liste hayali belgenin dibine oturup boş görünüyordu (kaydırınca düzeliyordu).
/// Maliyeti pencerenin ağırlık sınırı (`TerminalChatWindow`) tutar.
///
/// İçerik en az görünen alan kadar yüksektir (karar 209): kısa sohbette "dip"
/// SwiftUI'ın `defaultScrollAnchor`'ı ile `ChatScrollPin` için aynı konumdur.
/// Kısa sohbet yukarıdan başlar (karar 214).
struct TerminalChatMessageList: View {
    let meta: TerminalMeta
    /// Ana sohbette terminalin, alt ajan görünümünde onun oturumunun kimliği.
    var conversation: TerminalID?
    let session: TerminalChatStore.Session
    let store: TerminalChatStore
    let documents: TerminalChatDocumentCache
    /// Her artışta liste dibe iner (gönderim).
    let scrollToBottomRequest: Int
    /// Arka plan görev çipinden seçilen satır.
    var revealRequest: TerminalChatRevealRequest?
    var navigator: TerminalChatNavigator?
    /// Alt ajanın sohbeti: ray, cevap ve alıntı yok; çalışıp çalışmadığı
    /// terminalin değil kartının durumudur.
    var subagentIsRunning: Bool?

    @State private var jumpRequest = 0
    @State private var rowPositions = ChatRowPositions()
    @State private var ownNavigator = TerminalChatNavigator()
    @State private var selection = TerminalChatSelection()
    @State private var readerHold = TerminalChatReaderHold()

    private var id: TerminalID { conversation ?? meta.id }
    private var isReadOnly: Bool { subagentIsRunning != nil }
    private var isWorking: Bool { subagentIsRunning ?? (meta.status == .working) }
    private var place: TerminalChatNavigator { navigator ?? ownNavigator }
    private var topPadding: CGFloat { isReadOnly ? Theme.Chat.gutter : Theme.Chat.columnTop }

    var body: some View {
        let prompts = isReadOnly ? [] : TerminalChatRail.prompts(in: session.rawEntries)
        GeometryReader { geometry in
            let showsRail = !prompts.isEmpty && geometry.size.width >= Theme.Chat.railMinimumWidth
            let column = TerminalChatColumn(
                available: geometry.size.width, maximum: Theme.Chat.columnWidth,
                gutter: Theme.Chat.gutter(width: geometry.size.width), reserved: showsRail ? Theme.Chat.railReserve : 0
            )
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    content(column: column, minHeight: geometry.size.height)
                }
                .modifier(ChatListAnchor(hasLater: session.laterCount > 0, readerHold: readerHold))
                .overlay(alignment: .bottom) { TerminalChatBottomFade() }
                .overlay(alignment: .bottom) {
                    TerminalChatJumpButton(navigator: place, hasLaterRows: session.laterCount > 0, action: jumpToLatest)
                        .padding(.bottom, Theme.Chat.jumpInset)
                }
                .overlay(alignment: .trailing) {
                    if showsRail {
                        TerminalChatRailView(
                            prompts: prompts, entries: session.rawEntries, listHeight: geometry.size.height,
                            navigator: place, onJump: { place.jump(to: $0, in: id, store: store) },
                            onFind: { store.openSearch(id) }
                        )
                    }
                }
                .onChange(of: revealRequest) { _, request in
                    guard let request else { return }
                    // Bir tur sonra: sayfa yeni açıldıysa satır o zaman ağaçtadır.
                    DispatchQueue.main.async {
                        withAnimation(Theme.Motion.standardEase) { proxy.scrollTo(request.entryID, anchor: .center) }
                        // Satır zaten ekrandaysa liste kıpırdamaz: gidilen yer vurgulanır.
                        place.highlight(request.entryID)
                    }
                }
                .onChange(of: session.currentMatchID) { _, id in
                    guard let id else { return }
                    withAnimation(Theme.Motion.standardEase) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .environment(\.chatNavigator, place)
        .environment(\.chatReaderHold, readerHold)
    }

    private func content(column: TerminalChatColumn, minHeight: CGFloat) -> some View {
        rows(column: column.width)
            .frame(width: column.width)
            .padding(.leading, column.leading)
            .padding(.trailing, column.trailing)
            .padding(.top, topPadding)
            .padding(.bottom, Theme.Chat.columnBottom)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .top)
            .background { TerminalChatSelectionTracker(selection: selection) }
            .background {
                ChatScrollPin(
                    pinRequest: scrollToBottomRequest &+ jumpRequest,
                    rows: rowPositions,
                    rowsTop: topPadding,
                    hasEarlier: session.hiddenCount > 0,
                    hasLater: session.laterCount > 0,
                    readerHold: readerHold,
                    topRequest: place.topRequest,
                    onPinnedChange: { pinned in
                        place.isAtEnd = pinned
                        store.setPinnedToBottom(pinned, for: id)
                        readerHold.pinned(pinned)
                    },
                    onFarChange: { place.isFarFromEnd = $0 },
                    onTopRowChange: { place.topRowID = $0 },
                    onNearEdge: loadRows
                )
            }
            .overlay {
                TerminalChatContextMenuLayer(
                    conversationID: id, store: store, documents: documents, positions: rowPositions,
                    rowsTop: topPadding, selection: selection, isReadOnly: isReadOnly
                )
            }
            .overlay {
                if !isReadOnly { TerminalChatSelectionOffer(selection: selection, terminalID: id, store: store) }
            }
    }

    private func loadRows(_ request: ChatScrollPin.EdgeRequest) {
        switch request {
        case .earlier(let keepID): store.scrollEarlier(id, keepingThrough: keepID)
        case .later(let keepID): store.scrollLater(id, keepingFrom: keepID)
        }
    }

    private func jumpToLatest() {
        // Pencere eski bir yerdeyse önce sohbetin sonuna döner.
        store.showLatest(id)
        jumpRequest &+= 1
    }

    // MARK: - Satırlar

    private struct Item: Identifiable {
        let entry: TerminalChatEntry
        let role: TerminalChatRowRole
        var id: String { entry.id }
    }

    private func rows(column: CGFloat) -> some View {
        var roles = TerminalChatRowRole.roles(
            for: session.visibleEntries, isWorking: isWorking, reachesEnd: session.laterCount == 0
        )
        // Alt ajanın cevabında kopyala / cevapla / dallan satırı yoktur.
        if isReadOnly { for index in roles.indices { roles[index].answer = .none } }
        let markerRow = isReadOnly ? nil : store.newMarkerRow(id)
        return ChatRowStack(positions: rowPositions) {
            if session.hiddenCount > 0 {
                pageButton("Load earlier messages (\(session.hiddenCount))") { store.loadEarlier(id) }
            }
            ForEach(zip(session.visibleEntries, roles).map(Item.init)) { item in
                if item.id == markerRow { TerminalChatNewMarkerRow() }
                row(item.entry, role: item.role, column: column)
                    .id(item.id)
                    .layoutValue(key: ChatRowStack.RowID.self, value: item.id)
                    .layoutValue(
                        key: ChatRowStack.GapAbove.self,
                        value: item.id == markerRow ? Theme.Chat.newMarkerGap : Theme.Chat.gap(item.role.gapAbove)
                    )
            }
            if session.laterCount > 0 {
                // Pencere eski bir yere atlamış: sohbetin devamı aşağıda.
                pageButton("Load newer messages (\(session.laterCount))") { store.loadLater(id) }
            } else {
                ForEach(session.pendingEntries) { entry in
                    row(entry, column: column).id(entry.id)
                }
                if isWorking || session.isCompacting { activityLine }
            }
        }
        .environment(\.chatRowContext, TerminalChatRowContext(meta))
    }

    private var activityLine: some View {
        TerminalChatActivityLine(meta: meta, session: session, documents: documents)
            .layoutValue(
                key: ChatRowStack.GapAbove.self,
                value: Theme.Chat.gap(TerminalChatRhythm.gapAboveActivity(
                    after: session.pendingEntries.last ?? session.visibleEntries.last
                ))
            )
    }

    private func row(_ entry: TerminalChatEntry, role: TerminalChatRowRole = .init(), column: CGFloat) -> some View {
        TerminalChatRow(
            entry: entry,
            role: role,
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

    /// Sayfa üstte / altta açılır; okunan yeri `ChatScrollPin` tutar.
    private func pageButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Chat.meta.weight(.medium))
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.xs)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textStrong,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Radius.md
        ))
        .frame(maxWidth: .infinity)
    }
}

/// SwiftUI'ın dip çapası; iki durumda kapalıdır.
///
/// - Alttan satır gelirken: SwiftUI listeyi her adımda yeni sona iter, sohbet
///   sonuna dek akıp giderdi (karar 210).
/// - Okur bir satır açtıktan sonra, liste yeniden dibe sabitlenene dek
///   (`TerminalChatReaderHold`): konumu `ChatScrollPin` ile birlikte yazarsa
///   SwiftUI'ın tık geometrisi kayık kalır.
///
/// Çapayı yalnız bu değiştirici okur: açılıp kapanması listeyi yeniden kurdurmaz.
private struct ChatListAnchor: ViewModifier {
    let hasLater: Bool
    let readerHold: TerminalChatReaderHold

    func body(content: Content) -> some View {
        content.defaultScrollAnchor(hasLater || readerHold.releasesAnchor ? nil : .bottom)
    }
}
