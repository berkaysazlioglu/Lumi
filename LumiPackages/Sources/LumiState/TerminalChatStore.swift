import Foundation
import LumiKit
import Observation

/// Terminal kartlarının chat görünümü (karar 153): kart header'ındaki düğme
/// terminalin üstüne, o Claude oturumunun transkriptinden okunan balonları
/// getirir — kullanıcının yazdıkları sağda, Claude'un cevapları solda.
///
/// Salt okunur bir görünümdür: mesaj göndermez, PTY'ye dokunmaz. Transkript
/// yalnız görünüm ekrandayken takip edilir (`follow` görünümün `.task`'ından
/// koşar ve onunla iptal olur).
@MainActor
@Observable
public final class TerminalChatStore {
    /// Bir seferde çizilen balon sayısı; eskiler `Load earlier` ile açılır.
    public nonisolated static let pageSize = 200

    public struct Search: Equatable {
        public var isOpen = false
        public var query = TerminalChatSearchQuery()
        /// Eşleşen balonların `entries` indeksleri (eskiden yeniye).
        public var matchIndices: [Int] = []
        /// `matchIndices` içindeki seçili konum.
        public var current: Int?
        /// ⌘F her basıldığında artar (`TerminalSearchStore` deseni).
        public var focusRequest = 0
        public var handledFocusRequest = 0

        public var isFocusRequested: Bool { focusRequest > handledFocusRequest }

        /// Sayaç metni — `0/0`, `No results`, `3/14`.
        public var statusText: String {
            guard query.needle != nil else { return "0/0" }
            guard !matchIndices.isEmpty else { return "No results" }
            return "\((current ?? 0) + 1)/\(matchIndices.count)"
        }
    }

    public struct Session: Equatable {
        public var isOpen = false
        public var entries: [TerminalChatEntry] = []
        /// İlk anlık görüntü geldi mi (gelmeden "boş sohbet" denmez).
        public var isLoaded = false
        public var visibleLimit = TerminalChatStore.pageSize
        public var search = Search()

        public init() {}

        /// Çizilen kuyruk — son `visibleLimit` balon.
        public var visibleEntries: ArraySlice<TerminalChatEntry> {
            entries.suffix(visibleLimit)
        }

        public var hiddenCount: Int { max(0, entries.count - visibleLimit) }

        /// Aramanın seçili balonu (görünüm buna kaydırır).
        public var currentMatchID: String? {
            guard search.isOpen, let current = search.current,
                  search.matchIndices.indices.contains(current) else { return nil }
            return entries[search.matchIndices[current]].id
        }

        /// Balon metinlerinde vurgulanacak sorgu; arama kapalıyken yok.
        public var highlightQuery: TerminalChatSearchQuery? {
            search.isOpen && search.query.needle != nil ? search.query : nil
        }
    }

    public private(set) var sessions: [TerminalID: Session] = [:]

    @ObservationIgnored private let source: any ChatTranscriptSourcing
    @ObservationIgnored private let terminals: TerminalListStore

    public init(source: any ChatTranscriptSourcing, terminals: TerminalListStore) {
        self.source = source
        self.terminals = terminals
    }

    public func session(for id: TerminalID) -> Session? {
        sessions[id]
    }

    public func isOpen(_ id: TerminalID) -> Bool {
        sessions[id]?.isOpen == true
    }

    // MARK: - Görünüm

    /// Header düğmesi: terminal ⇄ chat. Kapanınca balonlar bırakılır (bellek)
    /// ve klavye odağı terminale döner; arama sorgusu korunur.
    public func toggle(_ id: TerminalID) {
        pruneClosedTerminals()
        var session = sessions[id] ?? Session()
        session.isOpen.toggle()
        if !session.isOpen {
            session.entries = []
            session.isLoaded = false
            session.visibleLimit = Self.pageSize
            session.search.isOpen = false
            session.search.matchIndices = []
            session.search.current = nil
        }
        sessions[id] = session
        if !session.isOpen { terminals.focus(id) }
    }

    /// Transkripti takip eder; çağıran görev iptal edilene kadar dönmez.
    /// `/clear` sonrası görünüm yeni oturum kimliğiyle yeniden çağırır (karar 94).
    public func follow(_ id: TerminalID, sessionID: String, repoPath: String) async {
        sessions[id]?.entries = []
        sessions[id]?.isLoaded = false
        sessions[id]?.visibleLimit = Self.pageSize
        refreshMatches(for: id, keepingCurrent: false)
        for await event in source.stream(sessionID: sessionID, repoPath: repoPath) {
            guard !Task.isCancelled, isOpen(id) else { break }
            apply(event, to: id)
        }
    }

    /// Görünümdeki en eski balonun üstündeki bir sayfa daha açılır.
    public func loadEarlier(_ id: TerminalID) {
        guard let session = sessions[id], session.hiddenCount > 0 else { return }
        sessions[id]?.visibleLimit = session.visibleLimit + Self.pageSize
    }

    private func apply(_ event: ChatMirrorEvent, to id: TerminalID) {
        switch event {
        case .snapshot(let messages):
            sessions[id]?.entries = TerminalChatTranscript.entries(from: messages)
            sessions[id]?.isLoaded = true
        case .append(let messages):
            let known = Set(sessions[id]?.entries.map(\.id) ?? [])
            let fresh = TerminalChatTranscript.entries(from: messages).filter { !known.contains($0.id) }
            guard !fresh.isEmpty else { return }
            sessions[id]?.entries.append(contentsOf: fresh)
        }
        refreshMatches(for: id, keepingCurrent: true)
    }

    // MARK: - Arama

    /// ⌘F: çubuğu açar; açıksa alanı yeniden odaklar.
    public func openSearch(_ id: TerminalID) {
        guard isOpen(id) else { return }
        sessions[id]?.search.focusRequest += 1
        guard sessions[id]?.search.isOpen == false else { return }
        sessions[id]?.search.isOpen = true
        refreshMatches(for: id, keepingCurrent: false)
    }

    public func didFocusSearchField(_ id: TerminalID) {
        guard let request = sessions[id]?.search.focusRequest else { return }
        sessions[id]?.search.handledFocusRequest = request
    }

    /// Esc / ✕: vurgular kalkar, sorgu korunur.
    public func closeSearch(_ id: TerminalID) {
        guard sessions[id]?.search.isOpen == true else { return }
        sessions[id]?.search.isOpen = false
        sessions[id]?.search.matchIndices = []
        sessions[id]?.search.current = nil
    }

    public func setSearchText(_ text: String, for id: TerminalID) {
        guard sessions[id]?.search.query.text != text else { return }
        sessions[id]?.search.query.text = text
        refreshMatches(for: id, keepingCurrent: false)
    }

    public func toggleSearchCaseSensitive(_ id: TerminalID) {
        sessions[id]?.search.query.isCaseSensitive.toggle()
        refreshMatches(for: id, keepingCurrent: false)
    }

    /// Enter / ⌘G — bir sonraki (daha yeni) eşleşen balon; sondan başa sarar.
    public func nextMatch(_ id: TerminalID) {
        stepMatch(id, offset: 1)
    }

    /// ⇧Enter / ⇧⌘G — bir önceki (daha eski) eşleşen balon; baştan sona sarar.
    public func previousMatch(_ id: TerminalID) {
        stepMatch(id, offset: -1)
    }

    private func stepMatch(_ id: TerminalID, offset: Int) {
        guard let search = sessions[id]?.search, search.isOpen, !search.matchIndices.isEmpty else { return }
        let count = search.matchIndices.count
        let current = search.current ?? (offset > 0 ? count - 1 : 0)
        sessions[id]?.search.current = (current + offset + count) % count
        revealCurrentMatch(id)
    }

    /// Eşleşmeleri yeniden hesaplar. `keepingCurrent`: yeni mesaj geldiğinde
    /// seçili balon aynı kalır; yeni sorguda en yeni eşleşme seçilir (kullanıcı
    /// sohbetin sonundadır).
    private func refreshMatches(for id: TerminalID, keepingCurrent: Bool) {
        guard let session = sessions[id], session.search.isOpen else { return }
        let previousEntry = session.search.current.flatMap { current in
            session.search.matchIndices.indices.contains(current) ? session.search.matchIndices[current] : nil
        }
        let matches = session.search.query.matchIndices(in: session.entries)
        sessions[id]?.search.matchIndices = matches
        if keepingCurrent, let previousEntry, let kept = matches.firstIndex(of: previousEntry) {
            sessions[id]?.search.current = kept
        } else {
            sessions[id]?.search.current = matches.isEmpty ? nil : matches.count - 1
        }
        revealCurrentMatch(id)
    }

    /// Seçili eşleşme `Load earlier`'ın arkasındaysa pencere ona kadar açılır.
    private func revealCurrentMatch(_ id: TerminalID) {
        guard let session = sessions[id], let current = session.search.current,
              session.search.matchIndices.indices.contains(current) else { return }
        let needed = session.entries.count - session.search.matchIndices[current]
        if needed > session.visibleLimit { sessions[id]?.visibleLimit = needed }
    }

    /// Kapanmış terminallerin kayıtları düşer.
    private func pruneClosedTerminals() {
        sessions = sessions.filter { terminals.meta(for: $0.key) != nil }
    }
}

public extension TerminalChatStore {
    /// Transkripti olmayan bağlamlar (önizleme, kabuk testleri).
    convenience init(terminals: TerminalListStore) {
        self.init(source: InertChatTranscriptSource(), terminals: terminals)
    }
}

private struct InertChatTranscriptSource: ChatTranscriptSourcing {
    func stream(sessionID: String, repoPath: String) -> AsyncStream<ChatMirrorEvent> {
        AsyncStream { $0.finish() }
    }
}
