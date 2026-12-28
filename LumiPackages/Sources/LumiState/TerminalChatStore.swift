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
        /// Eşleşen balonların `rawEntries` indeksleri (eskiden yeniye); katlı
        /// turun içindekiler de sayılır.
        public var matchIndices: [Int] = []
        /// `matchIndices` içindeki seçili konum.
        public var current: Int?
        /// ⌘F her basıldığında artar (`TerminalSearchStore` deseni).
        public var focusRequest = 0
        public var handledFocusRequest = 0

        public var isFocusRequested: Bool { focusRequest > handledFocusRequest }

        /// Sayaç metni — `0/0`, `No results`, `3/14`; seçili eşleşme yokken `0/14`.
        public var statusText: String {
            guard query.needle != nil else { return "0/0" }
            guard !matchIndices.isEmpty else { return "No results" }
            return "\(current.map { $0 + 1 } ?? 0)/\(matchIndices.count)"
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
        /// Codex'in ham effort seviyesi (`minimal`…`persistent`).
        public var effortID: String?
        /// Codex'in transkriptteki izin ayarı.
        public var codexPermission: CodexPermissionMode?
        /// `/clear` gönderilen Codex thread'i: yenisi ilk mesajda doğana dek izlenmez.
        public var clearedSessionID: String?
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

        // MARK: Karar 214 — turlar

        /// Katlanmamış satırlar; `entries` bunların çizilen hâlidir.
        public var rawEntries: [TerminalChatEntry] = []
        public var turns: [TerminalChatTurn] = []
        /// Ajan çalışıyor mu — görünüm terminalin durumunu bildirir; son tur
        /// ancak bununla "yürüyor" sayılır.
        public var isWorking = false
        /// Okurun açtığı (ya da okurken katlanmayan) biten turlar.
        public var expandedTurns: Set<String> = []
        public var taskList: TerminalChatTaskList?
        public var liveReasoning: TerminalChatReasoning?
        public var usageLimit: TerminalChatUsageLimit?
        /// Transkriptin bildirdiği context penceresi (Codex).
        public var contextWindow: Int?
        /// Görünüm ajanın durumunu en az bir kez bildirdi.
        var hasWorkingReport = false
        /// Son projeksiyonda yürüyen tur.
        var runningTurnID: String?
        /// Ajan yeniden çalışmaya başladığında dinlenen, sonu bildirilmemiş tur.
        var restedTurn: RestedTurn?

        /// Turun o andaki satır sayısı: satırı artarsa tur gerçekten sürüyordur.
        struct RestedTurn: Equatable {
            let id: String
            let rowCount: Int
        }
        /// Alt ajanın sohbeti katlanmaz: tur çubuğu ve dosya kartı yoktur.
        public var foldsTurns = true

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
            let index = search.matchIndices[current]
            return rawEntries.indices.contains(index) ? rawEntries[index].id : nil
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
        var reference: TerminalChatTranscriptReference?
        var builder = TerminalChatTimelineBuilder()
        /// Biten turları hatırlar: her satırda yalnız değişen tur hesaplanır.
        var projector = TerminalChatTurnProjector()
        var knownIDs: Set<String> = []
        var cursor: TerminalChatTranscriptCursor?
    }

    @ObservationIgnored var transcripts: [TerminalID: Transcript] = [:]
    /// Codex hook'unun bildirdiği rollout dosyası, thread kimliğiyle. Gözlenir:
    /// geri sarılan konuşma aynı kimlikle yeni dosyada sürer. Yalnız değişince yazılır.
    var codexTranscriptPaths: [TerminalID: (threadID: String, path: String)] = [:]
    /// Liste dibe sabit mi — görünüm bildirir; pencere kırpması buna bakar.
    @ObservationIgnored var pinnedToBottom: [TerminalID: Bool] = [:]
    @ObservationIgnored private var documentCaches: [TerminalID: TerminalChatDocumentCache] = [:]
    @ObservationIgnored var disclosureStates: [TerminalID: TerminalChatDisclosures] = [:]
    /// Okur durumu: "NEW" çizgisi, açık alt ajan görünümü (karar 214).
    @ObservationIgnored var readers: [TerminalID: TerminalChatReader] = [:]
    /// Alt ajan oturumu → ana sohbetin terminali.
    @ObservationIgnored var subagentOwners: [TerminalID: TerminalID] = [:]
    /// Chat terminalin üstünü kapattı / açtı (karar 214): örtülü terminalin
    /// çizimi durur, PTY'si ve ayrıştırması sürer. Kapanışta sohbet ekrandan
    /// kalkmadan ÖNCE çağrılır ki ilk kare güncel olsun.
    @ObservationIgnored public var onCoverageChange: (TerminalID, Bool) -> Void = { _, _ in }
    /// Chat ayarları (karar 214); config aynası.
    public internal(set) var preferences = TerminalChatPreferences()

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
    /// Kapanan terminaller (`terminalExited`) ve bırakılan alt ajan konuşmaları
    /// (`dropSubagents`): süren bir akış ya da kaybolan görünüm kayıt isterse
    /// geçici bir tane alır, sözlüğe yeniden yazılmaz. Kimlik başına 16 bayt.
    @ObservationIgnored var exitedTerminals: Set<TerminalID> = []

    @ObservationIgnored let source: any TerminalChatTranscriptSourcing
    @ObservationIgnored let terminals: TerminalListStore
    @ObservationIgnored let images: any TerminalChatImageServicing
    @ObservationIgnored let scheduler: any KeystrokeScheduling
    /// Claude'un TUI'sini okumak için (karar 211); yoksa menü gerektiren
    /// eylemler sunulmaz.
    @ObservationIgnored let screens: (any TerminalScreenReading)?
    @ObservationIgnored let sideQuestions: (any ClaudeSideQuestioning)?
    /// Codex'in model ve skill listesi (karar 214).
    @ObservationIgnored let codexCatalog: (any CodexChatCataloging)?
    /// Claude'un gönderme tuşu; yoksa Enter.
    @ObservationIgnored let submitKeys: (any ClaudeSubmitKeyReading)?
    /// `@dosya` araması; yalnız proje checkout'larında (ev dizini taranmaz).
    @ObservationIgnored let files: TerminalChatFileIndex?
    /// Ajan başka bir Mac'teyse eki önce ona taşır ve oradaki yolu döner (karar 215).
    @ObservationIgnored let uploadAttachment: (@MainActor (TerminalID, String) async throws -> String)?
    /// Saat: karar bekleyişinin ve cevap zaman aşımının ölçüsü (testte elle ilerler).
    @ObservationIgnored let currentDate: @MainActor () -> Date
    /// Karar 195: `claudeChatViewByDefault` ayarının aynası.
    @ObservationIgnored private var opensByDefault = false

    public init(
        source: any TerminalChatTranscriptSourcing,
        terminals: TerminalListStore,
        images: any TerminalChatImageServicing,
        scheduler: any KeystrokeScheduling = LiveKeystrokeScheduler(),
        screens: (any TerminalScreenReading)? = nil,
        sideQuestions: (any ClaudeSideQuestioning)? = nil,
        files: TerminalChatFileIndex? = nil,
        codexCatalog: (any CodexChatCataloging)? = nil,
        submitKeys: (any ClaudeSubmitKeyReading)? = nil,
        uploadAttachment: (@MainActor (TerminalID, String) async throws -> String)? = nil,
        currentDate: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.source = source
        self.terminals = terminals
        self.images = images
        self.scheduler = scheduler
        self.screens = screens
        self.sideQuestions = sideQuestions
        self.files = files
        self.codexCatalog = codexCatalog
        self.submitKeys = submitKeys
        self.uploadAttachment = uploadAttachment
        self.currentDate = currentDate
    }

    public func session(for id: TerminalID) -> Session? {
        sessions[id]
    }

    public func isOpen(_ id: TerminalID) -> Bool {
        sessions[id]?.isOpen == true
    }

    /// Terminalin izlenecek transkripti; Codex'te hook'un bildirdiği dosyayla.
    public func transcript(for meta: TerminalMeta) -> TerminalChatTranscriptReference? {
        guard let reference = meta.chatTranscript, reference.sessionID != sessions[meta.id]?.clearedSessionID else { return nil }
        guard let known = codexTranscriptPaths[meta.id], known.threadID == reference.sessionID else { return reference }
        return reference.with(transcriptPath: known.path)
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
        guard opensInChat(meta) else { return }
        openAtBirth(meta)
    }

    /// Odak istemeden, chat görünümüyle açık doğar (karar 215: uzak terminaller hep böyle).
    func openAtBirth(_ meta: TerminalMeta) {
        guard sessions[meta.id] == nil else { return }
        pruneClosedTerminals()
        var session = Session()
        session.isOpen = true
        chatWillToggle(meta.id, isOpening: true)
        sessions[meta.id] = session
        // Ajan daha çizilmedi; klasör onayı gibi bir açılış ekranı çıkabilir.
        watchScreen(meta.id)
    }

    /// Codex thread kimliğini ilk turn'de bildirir: doğarken sağlayıcısı yeter
    /// (karar 214).
    private func opensInChat(_ meta: TerminalMeta) -> Bool {
        meta.provider == .codex ? preferences.opensCodexByDefault : opensByDefault && meta.claudeSessionID != nil
    }

    /// Header düğmesi: terminal ⇄ chat. Açılınca kart seçilir (klavye o kartın
    /// composer'ına gider); kapanınca satırlar ve bekleyen balonlar bırakılır
    /// (bellek) ve klavye odağı terminale döner; arama sorgusu ve composer
    /// taslağı korunur.
    public func toggle(_ id: TerminalID) {
        toggle(id, selectingCard: true)
    }

    /// `selectingCard: false`: terminale dönüş kullanıcının değil chat'in
    /// kararıdır (gönderilen komut terminalde ekran açtı). Kart zaten seçili
    /// değilse seçimi ve klavyeyi ALMAZ — kuyruktan giden `/config`, başka bir
    /// kartta yazan kullanıcının tuşlarını o ekrana, ⌘W'yi o terminale çekiyordu.
    func toggle(_ id: TerminalID, selectingCard: Bool) {
        pruneClosedTerminals()
        var session = sessions[id] ?? Session()
        session.isOpen.toggle()
        chatWillToggle(id, isOpening: session.isOpen)
        if session.isOpen {
            if terminals.activeTerminalID != id { terminals.focus(id) }
            composer(for: id).requestFocus()
            session.isLoaded = session.clearedSessionID != nil && session.clearedSessionID == terminals.meta(for: id)?.codexSessionID
        } else {
            transcripts[id] = nil
            documentCaches[id] = nil
            pinnedToBottom[id] = nil
            session.entries = []
            session.rawEntries = []
            session.turns = []
            session.runningTurnID = nil
            session.restedTurn = nil
            session.liveReasoning = nil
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
        if session.isOpen {
            chatOpened(id)
        } else {
            chatClosed(id)
            if selectingCard || terminals.activeTerminalID == id { terminals.focus(id) }
        }
    }

    /// Transkripti takip eder; çağıran görev iptal edilene kadar dönmez.
    /// `/clear` sonrası görünüm yeni oturum kimliğiyle yeniden çağırır (karar 94);
    /// önceki oturuma gönderilmiş bekleyen balonlar o zaman düşer.
    ///
    /// Aynı oturumun takibi kesilip yeniden başlarsa (görünüm yeniden kuruldu,
    /// kart ekrana geri geldi) satırlar yerinde durur ve dosya kalınan yerden
    /// sürdürülür (karar 207) — eskiden her seferinde baştan okunuyordu.
    public func follow(_ id: TerminalID, _ transcript: TerminalChatTranscriptReference) async {
        guard sessions[id] != nil else { return }
        let resume = resumeCursor(for: id, transcript)
        if resume == nil { restartTranscript(id, transcript) }
        for await update in source.updates(transcript, resumingAt: resume) {
            guard !Task.isCancelled, isOpen(id) else { break }
            apply(update.event, to: id)
            transcripts[id]?.cursor = update.cursor
        }
    }

    /// Kalınan yer: yalnız aynı transkript yüklenmişse ve kaynak yer bildirdiyse.
    private func resumeCursor(
        for id: TerminalID, _ reference: TerminalChatTranscriptReference
    ) -> TerminalChatTranscriptCursor? {
        guard let transcript = transcripts[id], transcript.reference == reference,
              sessions[id]?.isLoaded == true else { return nil }
        return transcript.cursor
    }

    func restartTranscript(_ id: TerminalID, _ reference: TerminalChatTranscriptReference) {
        // Kimliği yeni öğrenilen sohbet (Codex'in ilk turn'ü) aynı sohbettir:
        // onu başlatan mesajın balonu kalır. Kimlik DEĞİŞTİYSE bekleyenler düşer.
        if let followed = sessions[id]?.followedSessionID, followed != reference.sessionID {
            sessions[id]?.pending = []
            conversationReplaced(id)
        }
        // Satırlar boşalınca liste yeniden kurulur ve dipte açılır; eski listenin
        // "yukarıdayım" bildirimi yenisine taşınmaz (turlar katlanmaz, pencere
        // kırpılmazdı).
        pinnedToBottom[id] = nil
        // Aynı sohbet yeniden açıldı: okurun açtığı turlar açık kalır.
        if sessions[id]?.followedSessionID != reference.sessionID { sessions[id]?.expandedTurns = [] }
        transcripts[id] = Transcript(reference: reference)
        sessions[id]?.followedSessionID = reference.sessionID
        sessions[id]?.entries = []
        sessions[id]?.rawEntries = []
        sessions[id]?.turns = []
        sessions[id]?.runningTurnID = nil
        sessions[id]?.restedTurn = nil
        sessions[id]?.taskList = nil
        sessions[id]?.liveReasoning = nil
        sessions[id]?.usageLimit = nil
        sessions[id]?.contextWindow = nil
        sessions[id]?.backgroundTasks = []
        sessions[id]?.modelName = nil
        sessions[id]?.effort = nil
        sessions[id]?.skills = []
        sessions[id]?.compactionBaseline = nil
        sessions[id]?.modelID = nil
        sessions[id]?.effortID = nil
        sessions[id]?.codexPermission = nil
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
        if !exitedTerminals.contains(id) { documentCaches[id] = cache }
        return cache
    }

    /// Açık satırların hafızası; terminal kapanana dek yaşar.
    public func disclosures(for id: TerminalID) -> TerminalChatDisclosures {
        if let state = disclosureStates[id] { return state }
        let state = TerminalChatDisclosures()
        if !exitedTerminals.contains(id) { disclosureStates[id] = state }
        return state
    }

    /// Config aynasının tek yazarı — bootstrap ve `configDidChange` buradan geçer.
    public func applyPreferences(_ preferences: TerminalChatPreferences) {
        guard self.preferences != preferences else { return }
        self.preferences = preferences
        for id in sessions.ids { reproject(id) }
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
        // Sözlükten çıkarılır: kurucu yerinde değişsin, her satırda kopyalanmasın.
        var transcript = transcripts.removeValue(forKey: id)
            ?? Transcript(reference: terminals.meta(for: id)?.chatTranscript)
        switch event {
        case .snapshot(let records):
            transcript.builder = TerminalChatTimelineBuilder()
            transcript.knownIDs = Set(records.map(\.id))
            transcript.builder.add(records)
            session.isLoaded = true
        case .append(let records):
            let fresh = records.filter { !transcript.knownIDs.contains($0.id) }
            guard !fresh.isEmpty else {
                transcripts[id] = transcript
                return
            }
            transcript.knownIDs.formUnion(fresh.map(\.id))
            transcript.builder.add(fresh)
        }
        // Terminal doğmadan önce başlatılmış görevleri koşturan süreç artık yok.
        let snapshot = transcript.builder.snapshot(liveSince: terminals.meta(for: id)?.createdAt)
        transcripts[id] = transcript
        install(snapshot, in: &session, of: id)
        sessions[id] = session
        refreshMatches(for: id, keepingCurrent: true)
    }

    /// Kurucunun anlık görüntüsünü oturuma yazar; pencere okunan yeri korur.
    func install(_ snapshot: TerminalChatSnapshot, in session: inout Session, of id: TerminalID) {
        session.rawEntries = snapshot.entries
        session.turns = snapshot.turns
        session.taskList = snapshot.taskList
        session.liveReasoning = snapshot.liveReasoning
        session.usageLimit = snapshot.usageLimit
        session.contextWindow = snapshot.contextWindow
        refreshProjection(of: &session, in: id)
        session.backgroundTasks = snapshot.backgroundTasks
        session.modelName = snapshot.modelName
        session.effort = snapshot.effort
        session.skills = snapshot.skills
        session.modelID = snapshot.modelID
        session.effortID = snapshot.effortID
        session.codexPermission = snapshot.codexPermission
        session.contextTokens = snapshot.contextTokens
        session.permissionMode = snapshot.permissionMode
        session.queue = snapshot.queue
        session.popped = snapshot.popped
        // Sınır satırı (ya da komutun hata çıktısı) geldi: sıkıştırma bitti.
        if let baseline = session.compactionBaseline, session.rawEntries.count != baseline {
            session.compactionBaseline = nil
        }
        session.pending = TerminalChatPendingEchoes.retiring(session.pending, entries: session.rawEntries)
    }

    /// Bir konuşmanın bütün izleri bırakılır.
    func releaseConversation(_ id: TerminalID) {
        sessions[id] = nil
        transcripts[id] = nil
        documentCaches[id] = nil
        disclosureStates[id] = nil
        pinnedToBottom[id] = nil
    }

    /// Kapanmış terminallerin kayıtları düşer.
    private func pruneClosedTerminals() {
        for id in sessions.ids where !isReadOnlyConversation(id) && terminals.meta(for: id) == nil {
            dropSubagents(of: id)
            releaseConversation(id)
            readers[id] = nil
            codexTranscriptPaths[id] = nil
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
    func stream(_ transcript: TerminalChatTranscriptReference) -> AsyncStream<TerminalChatTranscriptEvent> {
        AsyncStream { $0.finish() }
    }
}

private struct InertTerminalChatImages: TerminalChatImageServicing {
    func file(for image: TerminalChatImage) async -> URL? { nil }
    func storeAttachment(_ data: Data) async throws -> URL { throw CancellationError() }
}
