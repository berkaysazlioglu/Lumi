import Foundation
import LumiKit
import Observation

/// Terminal kartlarının chat görünümü (karar 154, 192): kart header'ındaki
/// düğme terminalin üstüne, o Claude oturumunun transkriptinden okunan
/// satırları getirir — kullanıcı balonları sağda, Claude'un cevapları solda,
/// araç çağrıları soluk tek satırda, görseller küçük resim olarak.
///
/// Transkript yalnız görünüm ekrandayken takip edilir (`follow` görünümün
/// `.task`'ından koşar ve onunla iptal olur); takip kesilince okunan satırlar
/// ve dosyada kalınan yer store'da durur, görünüm geri gelince dosya baştan
/// okunmaz (karar 207). Çizilen aralık `+Window`'dadır. Mesaj gönderme
/// `TerminalChatStore+Composer`'dadır, arama `+Search`'te, `/` menüsü ve
/// model değiştirme `+Commands`'ta (karar 196).
@MainActor
@Observable
public final class TerminalChatStore {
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

    /// `entries` içinde çizilen aralık (karar 207 — `TerminalChatWindow`).
    public struct Window: Equatable {
        public var range: Range<Int> = 0..<0
        /// Pencere sohbetin sonunu izliyor: yeni satırlar pencereye katılır.
        /// Arama / "satıra git" eski bir yere atladığında `false` olur.
        public var followsTail = true

        public init() {}
    }

    public struct Session: Equatable {
        public var isOpen = false
        /// Transkriptten türeyen satırlar (bekleyen mesajlar hariç).
        public var entries: [TerminalChatEntry] = []
        /// Gönderilmiş, transkripte henüz düşmemiş mesajlar.
        public var pending: [TerminalChatPending] = []
        /// Takip edilen Claude oturumu (`/clear` sonrası değişir).
        public var followedSessionID: String?
        /// İlk anlık görüntü geldi mi (gelmeden "boş sohbet" denmez).
        public var isLoaded = false
        public var window = Window()
        public var search = Search()
        /// Hâlâ koşan arka plan ajanları / shell'leri (karar 196).
        public var backgroundTasks: [TerminalChatBackgroundTask] = []
        /// Oturumun şu anki modeli (`Fable 5.2`); bilinmiyorsa `nil`.
        public var modelName: String?
        /// Oturumun şu anki effort seviyesi; bilinmiyorsa `nil`.
        public var effort: ClaudeEffortLevel?
        /// Oturumun bildirdiği skill / özel komutlar (`/` menüsü).
        public var skills: [TerminalChatSkill] = []
        /// Chat'ten `/compact` gönderildi, sonucu henüz transkripte düşmedi:
        /// gönderim anındaki satır sayısı. Claude Code sıkıştırma sürerken hiçbir
        /// şey yazmaz ve durum `working` olmaz — gösterge buna bakar.
        public var compactionBaseline: Int?
        /// Karar 211: son cevabın modeli, dolu context, transkriptteki izin
        /// modu ve kuyrukta bekleyen mesajlar.
        public var modelID: String?
        public var contextTokens: Int?
        public var permissionMode: ClaudePermissionMode?
        public var queue: [String] = []
        var popped: [String] = []

        public init() {}

        /// Çizilen satırlar — `window.range`.
        public var visibleEntries: ArraySlice<TerminalChatEntry> {
            entries[window.range.clamped(to: 0..<entries.count)]
        }

        /// Listenin sonunda soluk çizilen bekleyen balonlar.
        public var pendingEntries: [TerminalChatEntry] {
            TerminalChatPendingEchoes.entries(for: pending)
        }

        /// Pencerenin üstünde kalan (daha eski) satırlar.
        public var hiddenCount: Int { min(window.range.lowerBound, entries.count) }
        /// Pencerenin altında kalan (daha yeni) satırlar; kuyruk penceresinde 0.
        public var laterCount: Int { max(0, entries.count - window.range.upperBound) }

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

    /// Takip edilen transkriptin görünümsüz durumu (gözlenmez): artımlı
    /// kurucu, görülen kayıt kimlikleri ve dosyada kalınan yer.
    struct Transcript {
        var sessionID: String
        var repoPath: String
        var builder = TerminalChatTimelineBuilder()
        var knownIDs: Set<String> = []
        var cursor: TerminalChatTranscriptCursor?
    }

    @ObservationIgnored var transcripts: [TerminalID: Transcript] = [:]
    /// Liste dibe sabit mi — görünüm bildirir; pencere kırpması buna bakar.
    @ObservationIgnored var pinnedToBottom: [TerminalID: Bool] = [:]
    @ObservationIgnored private var documentCaches: [TerminalID: TerminalChatDocumentCache] = [:]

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
    /// Claude'un TUI'sini okumak için (karar 211); yoksa menü gerektiren
    /// eylemler sunulmaz.
    @ObservationIgnored let screens: (any TerminalScreenReading)?
    @ObservationIgnored let sideQuestions: (any ClaudeSideQuestioning)?
    /// `@dosya` araması; yalnız proje checkout'larında (ev dizini taranmaz).
    @ObservationIgnored let files: TerminalChatFileIndex?
    /// Karar 195: `claudeChatViewByDefault` ayarının aynası.
    @ObservationIgnored private var opensByDefault = false

    public init(
        source: any TerminalChatTranscriptSourcing,
        terminals: TerminalListStore,
        images: any TerminalChatImageServicing,
        scheduler: any KeystrokeScheduling = LiveKeystrokeScheduler(),
        screens: (any TerminalScreenReading)? = nil,
        sideQuestions: (any ClaudeSideQuestioning)? = nil,
        files: TerminalChatFileIndex? = nil
    ) {
        self.source = source
        self.terminals = terminals
        self.images = images
        self.scheduler = scheduler
        self.screens = screens
        self.sideQuestions = sideQuestions
        self.files = files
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
            transcripts[id] = nil
            documentCaches[id] = nil
            pinnedToBottom[id] = nil
            session.entries = []
            session.pending = []
            session.backgroundTasks = []
            session.compactionBaseline = nil
            session.isLoaded = false
            session.window = Window()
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
    ///
    /// Aynı oturumun takibi kesilip yeniden başlarsa (görünüm yeniden kuruldu,
    /// kart ekrana geri geldi) satırlar yerinde durur ve dosya kalınan yerden
    /// sürdürülür (karar 207) — eskiden her seferinde baştan okunuyordu.
    public func follow(_ id: TerminalID, sessionID: String, repoPath: String) async {
        guard sessions[id] != nil else { return }
        let resume = resumeCursor(for: id, sessionID: sessionID, repoPath: repoPath)
        if resume == nil { restartTranscript(id, sessionID: sessionID, repoPath: repoPath) }
        for await update in source.updates(sessionID: sessionID, repoPath: repoPath, resumingAt: resume) {
            guard !Task.isCancelled, isOpen(id) else { break }
            apply(update.event, to: id)
            transcripts[id]?.cursor = update.cursor
        }
    }

    /// Kalınan yer: yalnız aynı transkript yüklenmişse ve kaynak yer bildirdiyse.
    private func resumeCursor(for id: TerminalID, sessionID: String, repoPath: String) -> TerminalChatTranscriptCursor? {
        guard let transcript = transcripts[id], transcript.sessionID == sessionID,
              transcript.repoPath == repoPath, sessions[id]?.isLoaded == true else { return nil }
        return transcript.cursor
    }

    private func restartTranscript(_ id: TerminalID, sessionID: String, repoPath: String) {
        if sessions[id]?.followedSessionID != sessionID { sessions[id]?.pending = [] }
        transcripts[id] = Transcript(sessionID: sessionID, repoPath: repoPath)
        sessions[id]?.followedSessionID = sessionID
        sessions[id]?.entries = []
        sessions[id]?.backgroundTasks = []
        sessions[id]?.modelName = nil
        sessions[id]?.effort = nil
        sessions[id]?.skills = []
        sessions[id]?.compactionBaseline = nil
        sessions[id]?.modelID = nil
        sessions[id]?.contextTokens = nil
        sessions[id]?.permissionMode = nil
        sessions[id]?.queue = []
        sessions[id]?.popped = []
        sessions[id]?.isLoaded = false
        sessions[id]?.window = Window()
        refreshMatches(for: id, keepingCurrent: false)
    }

    /// Terminalin markdown önbelleği; chat kapanınca bırakılır.
    public func documents(for id: TerminalID) -> TerminalChatDocumentCache {
        if let cache = documentCaches[id] { return cache }
        let cache = TerminalChatDocumentCache()
        documentCaches[id] = cache
        return cache
    }

    /// Görselin diskteki dosyası (özgün ya da transkriptten önbelleğe yazılan).
    public func imageFile(for image: TerminalChatImage) async -> URL? {
        await images.file(for: image)
    }

    /// Transkript olayını oturuma işler (`follow` döngüsünün tek adımı).
    /// Yalnız yeni kayıtlar kurucuya eklenir; önceki kayıtlar yeniden
    /// işlenmez (karar 207).
    func apply(_ event: TerminalChatTranscriptEvent, to id: TerminalID) {
        guard var session = sessions[id] else { return }
        var transcript = transcripts[id]
            ?? Transcript(sessionID: session.followedSessionID ?? "", repoPath: terminals.meta(for: id)?.repoPath ?? "")
        switch event {
        case .snapshot(let records):
            transcript.builder = TerminalChatTimelineBuilder()
            transcript.knownIDs = Set(records.map(\.id))
            transcript.builder.add(records)
            session.isLoaded = true
        case .append(let records):
            let fresh = records.filter { !transcript.knownIDs.contains($0.id) }
            guard !fresh.isEmpty else { return }
            transcript.knownIDs.formUnion(fresh.map(\.id))
            transcript.builder.add(fresh)
        }
        transcripts[id] = transcript
        // Terminal doğmadan önce başlatılmış görevleri koşturan süreç artık yok.
        let snapshot = transcript.builder.snapshot(liveSince: terminals.meta(for: id)?.createdAt)
        install(snapshot, in: &session, of: id)
        sessions[id] = session
        refreshMatches(for: id, keepingCurrent: true)
    }

    /// Kurucunun anlık görüntüsünü oturuma yazar; pencere okunan yeri korur.
    func install(_ snapshot: TerminalChatSnapshot, in session: inout Session, of id: TerminalID) {
        let previous = session.entries
        session.entries = snapshot.entries
        session.window = Self.window(
            session.window, from: previous, to: snapshot.entries, isPinnedToBottom: pinnedToBottom[id] ?? true
        )
        session.backgroundTasks = snapshot.backgroundTasks
        session.modelName = snapshot.modelName
        session.effort = snapshot.effort
        session.skills = snapshot.skills
        session.modelID = snapshot.modelID
        session.contextTokens = snapshot.contextTokens
        session.permissionMode = snapshot.permissionMode
        session.queue = snapshot.queue
        session.popped = snapshot.popped
        // Sınır satırı (ya da komutun hata çıktısı) geldi: sıkıştırma bitti.
        if let baseline = session.compactionBaseline, session.entries.count != baseline {
            session.compactionBaseline = nil
        }
        session.pending = TerminalChatPendingEchoes.retiring(session.pending, entries: session.entries)
    }

    /// Kapanmış terminallerin kayıtları düşer.
    private func pruneClosedTerminals() {
        for id in sessions.ids where terminals.meta(for: id) == nil {
            sessions[id] = nil
            transcripts[id] = nil
            documentCaches[id] = nil
            pinnedToBottom[id] = nil
        }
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
