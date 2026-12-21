import Foundation
import LumiKit
import Observation

/// Terminal kartlarının chat görünümü (karar 154, 192): kart header'ındaki
/// düğme terminalin üstüne, o Claude oturumunun transkriptinden okunan
/// satırları getirir — kullanıcı balonları sağda, Claude'un cevapları solda,
/// araç çağrıları soluk tek satırda, görseller küçük resim olarak.
///
/// Transkript yalnız görünüm ekrandayken takip edilir (`follow` görünümün
/// `.task`'ından koşar ve onunla iptal olur). Mesaj gönderme
/// `TerminalChatStore+Composer`'dadır, arama `+Search`'te, `/` menüsü ve
/// model değiştirme `+Commands`'ta (karar 196).
@MainActor
@Observable
public final class TerminalChatStore {
    /// Bir seferde çizilen satır sayısı; eskiler `Load earlier` ile açılır.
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
        /// Ham transkript kayıtları — satırlar bunlardan türer (araç grubu sonradan büyür).
        public var records: [TerminalTranscriptRecord] = []
        /// Transkriptten türeyen satırlar (bekleyen mesajlar hariç).
        public var entries: [TerminalChatEntry] = []
        /// Gönderilmiş, transkripte henüz düşmemiş mesajlar.
        public var pending: [TerminalChatPending] = []
        /// Takip edilen Claude oturumu (`/clear` sonrası değişir).
        public var followedSessionID: String?
        /// İlk anlık görüntü geldi mi (gelmeden "boş sohbet" denmez).
        public var isLoaded = false
        public var visibleLimit = TerminalChatStore.pageSize
        public var search = Search()
        /// Hâlâ koşan arka plan ajanları / shell'leri (karar 196).
        public var backgroundTasks: [TerminalChatBackgroundTask] = []
        /// Oturumun şu anki modeli (`Fable 5.2`); bilinmiyorsa `nil`.
        public var modelName: String?
        /// Oturumun bildirdiği skill / özel komutlar (`/` menüsü).
        public var skills: [TerminalChatSkill] = []
        /// Chat'ten `/compact` gönderildi, sonucu henüz transkripte düşmedi:
        /// gönderim anındaki satır sayısı. Claude Code sıkıştırma sürerken hiçbir
        /// şey yazmaz ve durum `working` olmaz — gösterge buna bakar.
        public var compactionBaseline: Int?

        public init() {}

        /// Çizilen kuyruk — son `visibleLimit` satır.
        public var visibleEntries: ArraySlice<TerminalChatEntry> {
            entries.suffix(visibleLimit)
        }

        /// Listenin sonunda soluk çizilen bekleyen balonlar.
        public var pendingEntries: [TerminalChatEntry] {
            TerminalChatPendingEchoes.entries(for: pending)
        }

        public var hiddenCount: Int { max(0, entries.count - visibleLimit) }

        public var isCompacting: Bool { compactionBaseline != nil }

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

    /// Terminal başına oturum durumu (karar 203).
    ///
    /// Eskiden tek bir gözlemlenen sözlüktü: bir sohbete düşen HER transkript
    /// satırı sözlüğü yeniden yazıyor, onu okuyan bütün kart header'ları ve
    /// açık bütün chat görünümleri — başka terminallerinki dahil — yeniden
    /// çiziliyordu. Şimdi her terminalin durumu kendi gözlemlenebilir
    /// hücresindedir: bir sohbetteki değişim yalnız o kartı uyandırır. Yazım
    /// yüzeyi (`sessions[id]`) aynıdır.
    var sessions: SessionMap { SessionMap(store: self) }

    /// Tek terminalin oturumunu taşıyan gözlemlenebilir hücre.
    @Observable
    final class SessionCell {
        var session: Session
        init(_ session: Session) { self.session = session }
    }

    @ObservationIgnored fileprivate var cells: [TerminalID: SessionCell] = [:]
    /// Hücre eklendi / silindi: henüz oturumu olmayan terminali izleyen
    /// görünümler (kart header'ı) bununla uyanır.
    fileprivate var membershipRevision = 0

    /// `sessions[id]` sözdizimini koruyan görünüm: okuma yalnız o terminalin
    /// hücresini (yoksa üyeliği) gözlemler; yazım eşit değeri yeniden yazmaz.
    @MainActor
    struct SessionMap {
        fileprivate let store: TerminalChatStore

        subscript(id: TerminalID) -> Session? {
            get {
                if let cell = store.cells[id] { return cell.session }
                _ = store.membershipRevision
                return nil
            }
            nonmutating set {
                guard let newValue else {
                    if store.cells.removeValue(forKey: id) != nil { store.membershipRevision += 1 }
                    return
                }
                if let cell = store.cells[id] {
                    if cell.session != newValue { cell.session = newValue }
                } else {
                    store.cells[id] = SessionCell(newValue)
                    store.membershipRevision += 1
                }
            }
        }

        var ids: [TerminalID] { Array(store.cells.keys) }
    }
    /// Composer durumu terminal başına ayrı bir gözlemlenebilir nesnededir:
    /// tuş vuruşu mesaj listesini yeniden çizdirmez.
    @ObservationIgnored var composers: [TerminalID: TerminalChatComposer] = [:]

    @ObservationIgnored let source: any TerminalChatTranscriptSourcing
    @ObservationIgnored let terminals: TerminalListStore
    @ObservationIgnored let images: any TerminalChatImageServicing
    @ObservationIgnored let scheduler: any KeystrokeScheduling
    /// Karar 195: `claudeChatViewByDefault` ayarının aynası.
    @ObservationIgnored private var opensByDefault = false

    public init(
        source: any TerminalChatTranscriptSourcing,
        terminals: TerminalListStore,
        images: any TerminalChatImageServicing,
        scheduler: any KeystrokeScheduling = LiveKeystrokeScheduler()
    ) {
        self.source = source
        self.terminals = terminals
        self.images = images
        self.scheduler = scheduler
    }

    public func session(for id: TerminalID) -> Session? {
        sessions[id]
    }

    public func isOpen(_ id: TerminalID) -> Bool {
        sessions[id]?.isOpen == true
    }

    // MARK: - Görünüm

    /// Config aynasının tek yazarı — bootstrap ve `configDidChange` buradan geçer.
    public func applyOpensByDefault(_ enabled: Bool) {
        opensByDefault = enabled
    }

    /// Karar 195: ayar açıkken, doğarken Claude oturum kimliği taşıyan terminal
    /// (New Claude, model kısayolu, resume) chat görünümüyle açılır. Kimliği
    /// sonradan öğrenilen terminal (düz shell'de elle başlatılan claude) açılmaz;
    /// kullanıcının o terminal için verdiği karar ezilmez. Klavyeyi görünüm
    /// alır — yalnız kart aktifse.
    public func terminalSpawned(_ meta: TerminalMeta) {
        guard opensByDefault, meta.claudeSessionID != nil, sessions[meta.id] == nil else { return }
        pruneClosedTerminals()
        var session = Session()
        session.isOpen = true
        sessions[meta.id] = session
    }

    /// Header düğmesi: terminal ⇄ chat. Açılınca kart seçilir (klavye o kartın
    /// composer'ına gider); kapanınca satırlar ve bekleyen balonlar bırakılır
    /// (bellek) ve klavye odağı terminale döner; arama sorgusu ve composer
    /// taslağı korunur.
    public func toggle(_ id: TerminalID) {
        pruneClosedTerminals()
        var session = sessions[id] ?? Session()
        session.isOpen.toggle()
        if session.isOpen {
            if terminals.activeTerminalID != id { terminals.focus(id) }
            composer(for: id).requestFocus()
        } else {
            session.records = []
            session.entries = []
            session.pending = []
            session.backgroundTasks = []
            session.compactionBaseline = nil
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
    /// `/clear` sonrası görünüm yeni oturum kimliğiyle yeniden çağırır (karar 94);
    /// önceki oturuma gönderilmiş bekleyen balonlar o zaman düşer.
    public func follow(_ id: TerminalID, sessionID: String, repoPath: String) async {
        guard sessions[id] != nil else { return }
        if sessions[id]?.followedSessionID != sessionID { sessions[id]?.pending = [] }
        sessions[id]?.followedSessionID = sessionID
        sessions[id]?.records = []
        sessions[id]?.entries = []
        sessions[id]?.backgroundTasks = []
        sessions[id]?.modelName = nil
        sessions[id]?.skills = []
        sessions[id]?.compactionBaseline = nil
        sessions[id]?.isLoaded = false
        sessions[id]?.visibleLimit = Self.pageSize
        refreshMatches(for: id, keepingCurrent: false)
        for await event in source.stream(sessionID: sessionID, repoPath: repoPath) {
            guard !Task.isCancelled, isOpen(id) else { break }
            apply(event, to: id)
        }
    }

    /// Görünümdeki en eski satırın üstündeki bir sayfa daha açılır.
    public func loadEarlier(_ id: TerminalID) {
        guard let session = sessions[id], session.hiddenCount > 0 else { return }
        sessions[id]?.visibleLimit = session.visibleLimit + Self.pageSize
    }

    /// Bir satır sayfalanmış (gizli) kısımdaysa onu kapsayacak kadar sayfa açılır
    /// (arka plan görev çipi o satıra kaydırır — karar 196).
    public func reveal(entryID: String, in id: TerminalID) {
        guard let session = sessions[id],
              let index = session.entries.firstIndex(where: { $0.id == entryID }) else { return }
        let needed = session.entries.count - index
        guard needed > session.visibleLimit else { return }
        let pages = (needed + Self.pageSize - 1) / Self.pageSize
        sessions[id]?.visibleLimit = pages * Self.pageSize
    }

    /// Görselin diskteki dosyası (özgün ya da transkriptten önbelleğe yazılan).
    public func imageFile(for image: TerminalChatImage) async -> URL? {
        await images.file(for: image)
    }

    /// Transkript olayını oturuma işler (`follow` döngüsünün tek adımı).
    func apply(_ event: TerminalChatTranscriptEvent, to id: TerminalID) {
        guard var session = sessions[id] else { return }
        switch event {
        case .snapshot(let records):
            session.records = records
            session.isLoaded = true
        case .append(let records):
            let known = Set(session.records.map(\.id))
            let fresh = records.filter { !known.contains($0.id) }
            guard !fresh.isEmpty else { return }
            session.records.append(contentsOf: fresh)
        }
        // Terminal doğmadan önce başlatılmış görevleri koşturan süreç artık yok.
        let snapshot = TerminalChatTimeline.snapshot(
            from: session.records, liveSince: terminals.meta(for: id)?.createdAt
        )
        session.entries = snapshot.entries
        session.backgroundTasks = snapshot.backgroundTasks
        session.modelName = snapshot.modelName
        session.skills = snapshot.skills
        // Sınır satırı (ya da komutun hata çıktısı) geldi: sıkıştırma bitti.
        if let baseline = session.compactionBaseline, session.entries.count != baseline {
            session.compactionBaseline = nil
        }
        session.pending = TerminalChatPendingEchoes.retiring(session.pending, entries: session.entries)
        sessions[id] = session
        refreshMatches(for: id, keepingCurrent: true)
    }

    /// Kapanmış terminallerin kayıtları düşer.
    private func pruneClosedTerminals() {
        for id in sessions.ids where terminals.meta(for: id) == nil { sessions[id] = nil }
        composers = composers.filter { terminals.meta(for: $0.key) != nil }
    }
}

public extension TerminalChatStore {
    /// Transkripti olmayan bağlamlar (önizleme, kabuk testleri).
    convenience init(terminals: TerminalListStore) {
        self.init(source: InertTerminalChatSource(), terminals: terminals, images: InertTerminalChatImages())
    }
}

private struct InertTerminalChatSource: TerminalChatTranscriptSourcing {
    func stream(sessionID: String, repoPath: String) -> AsyncStream<TerminalChatTranscriptEvent> {
        AsyncStream { $0.finish() }
    }
}

private struct InertTerminalChatImages: TerminalChatImageServicing {
    func file(for image: TerminalChatImage) async -> URL? { nil }
    func storeAttachment(_ data: Data) async throws -> URL { throw CancellationError() }
}
