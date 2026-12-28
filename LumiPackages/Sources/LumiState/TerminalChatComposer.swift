import Foundation
import LumiKit
import LumiWire
import Observation

/// Bir terminal chat'inin mesaj kutusu (karar 192): taslak metin, ekli
/// görseller, gönderim ve odak isteği. Ayrı gözlemlenebilir nesnedir — tuş
/// vuruşu yalnız composer'ı yeniden çizer, mesaj listesini değil
/// (`RemoteChatSession.composerDraft` deseni).
@MainActor
@Observable
public final class TerminalChatComposer {
    /// Composer'a eklenmiş, henüz gönderilmemiş dosya. Görsel prompt'a `[Image
    /// #N]` eki olarak, diğerleri `@yol` referansı olarak gider (karar 211).
    public struct Attachment: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let path: String

        public init(id: UUID = UUID(), path: String) {
            self.id = id
            self.path = path
        }

        public var isImage: Bool { TerminalChatToolSummary.isImagePath(path) }
        public var name: String { (path as NSString).lastPathComponent }
    }

    /// Açık `@dosya` menüsü (karar 211).
    public struct MentionMenu: Equatable, Sendable {
        public let query: TerminalChatFileMention.Query
        /// Checkout'a göreli yollar, en iyi eşleşme önce.
        public let paths: [String]
        public var selection = 0

        public var selected: String? { paths.indices.contains(selection) ? paths[selection] : nil }
    }

    /// `/rewind` seçenekleri bekleniyor (karar 211): Claude'un TUI'sinde menü açık.
    public struct Rewind: Equatable, Sendable {
        let entryID: String
        /// Geri dönülen mesaj — geri sarınca taslağa konur.
        public let prompt: String
        public let menu: TerminalScreenMenu
        /// Menünün üstündeki açıklama (`The code will be restored -1 in z.txt.`).
        public let detail: String
    }

    struct PickedPermission: Equatable {
        let mode: CodexPermissionMode
        /// Seçim anında rollout'taki değer; değişince seçimin yerini rollout alır.
        let replacing: CodexPermissionMode?
    }

    /// Mesaj başına en çok ek.
    public nonisolated static let maxAttachments = 10

    public var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            slashSelection = 0
            dismissedSlashDraft = nil
            if draft != historyDraft { historyIndex = nil }
        }
    }
    /// `/` menüsünde seçili satır (karar 196).
    public internal(set) var slashSelection = 0
    /// Esc ile kapatılan menünün taslağı — taslak değişene dek yeniden açılmaz.
    public internal(set) var dismissedSlashDraft: String?
    public internal(set) var attachments: [Attachment] = []
    public internal(set) var isSending = false
    /// Her artışta görünüm metin alanını odaklar (chat açılışı, aramanın kapanışı).
    public internal(set) var focusRequest = 0
    /// Son gönderim/ek hatası — kullanıcıya composer'ın üstünde gösterilir.
    public internal(set) var notice: String?
    /// Hub'a taşınmakta olan ek grubu sayısı (karar 215).
    public internal(set) var uploads = 0

    // MARK: Karar 211

    /// Metin alanındaki imleç (UTF-16) — `@dosya` yazımı buna bakar.
    public internal(set) var caret = 0
    /// Taslak dışarıdan değişince imlecin konacağı yer; alan uygulayıp temizler.
    public internal(set) var requestedCaret: Int?
    public internal(set) var mentionMenu: MentionMenu?
    @ObservationIgnored var dismissedMention: TerminalChatFileMention.Query?
    @ObservationIgnored var mentionTask: Task<Void, Never>?
    /// ↑ / ↓ ile gösterilen önceki mesaj; taslak elle değişince bırakılır.
    @ObservationIgnored var historyIndex: Int?
    @ObservationIgnored var historyDraft: String?

    /// Cevap bekleyen kararlar, geliş sırasıyla. Paralel araç çağrılarında
    /// birden çoğu birikir; TUI birini gösterir (`decision`).
    @ObservationIgnored var pendingDecisions: [TerminalChatDecision] = []
    public internal(set) var decision: TerminalChatDecision?
    /// Ekranda açık diyalog kalmadı: cevap verildi ama araç hâlâ koştuğu için
    /// karar sinyali düşmedi. Yazmak yeniden serbesttir.
    public internal(set) var isDecisionSettled = false
    /// Ekrandaki onay menüsü — kartın seçenekleri.
    public internal(set) var decisionMenu: TerminalScreenMenu?
    /// Soru kartının seçimleri.
    public var questionDraft = PromptDraft()
    /// Terminaldeki prompt'ta yarım metin var: soru tuşları ona yazılırdı.
    public internal(set) var isTerminalPromptBusy = false
    /// Cevap yazıldı, TUI'nin ilerlemesi bekleniyor.
    public internal(set) var isAnswering = false
    @ObservationIgnored var answeredAt: Date?
    @ObservationIgnored var isTypingAnswer = false
    /// Hub'daki soruya başlanan son cevap; yarıda kaldıysa baştan yazılmaz.
    @ObservationIgnored var hubAnswer: TerminalChatStore.HubAnswer?
    /// Süren karar bekleyişinin diyaloğu ekranda görüldü mü: görülmeden
    /// `isDecisionSettled` açılmaz (`TerminalChatDecisionWait`).
    @ObservationIgnored var decisionWait = TerminalChatDecisionWait()

    /// Son bilinen izin modu (hook ya da ekran); `nil` = transkripttekine bakılır.
    public internal(set) var permissionMode: ClaudePermissionMode?
    public internal(set) var isSwitchingMode = false
    /// Oturumun context penceresi (token), hook'tan.
    public internal(set) var contextWindow: Int?

    public internal(set) var rewind: Rewind?
    /// `/rewind` ekranı açılıyor / uygulanıyor.
    public internal(set) var isRewinding = false
    public internal(set) var isEditingQueue = false

    // MARK: Karar 214 — terminale yazma sırası ve Codex

    /// Bu terminale yazan akışların sırası: gönderim, cevap, seçici, geri sarma.
    @ObservationIgnored let lane = TerminalChatWriteLane()
    /// Stop istendi, tur henüz bitmedi.
    public internal(set) var isStopping = false
    /// Kutuya yazılmış ama Enter'ı basılamamış mesaj: sıradaki gönderimden önce silinir.
    @ObservationIgnored var unsentPaste: String?
    /// Terminalin kutusundan taslağa alınan metin; kopyası gönderimde silinir.
    @ObservationIgnored var pickedUpDraft: String?
    /// Hiçbir hook'un bildirmediği bir ekran klavyeyi tutuyor (plan onayı, klasör
    /// onayı, açık kalmış `/model`): kartı ekrandan kurulur.
    /// Yazan: `TerminalChatStore.setScreenMenuOpen`.
    public internal(set) var isScreenMenuOpen = false
    /// Klavye mesaj kutusunda görülene dek ekran izlenir (açılış, açık diyalog).
    public internal(set) var watchesScreen = false
    @ObservationIgnored var screenReads = 0
    /// Cevap bekleyen engelleyici karar var. Paralel araçlardan biri bitince
    /// terminalin "karar bekliyor" bayrağı iner ama ötekinin diyaloğu açıktır.
    public internal(set) var holdsDecision = false
    /// Codex turu bitti; plan menüsü az sonra çizilebilir.
    public internal(set) var awaitsPlanMenu = false
    @ObservationIgnored var planMenuReads = 0
    /// Codex'in durum satırındaki model ve effort.
    public internal(set) var codexStatus: CodexScreen.Status?
    public internal(set) var isCodexPlanMode = false
    /// Chat'ten seçilen izin; rollout kendi değerini yazana dek gösterilir.
    var pickedPermission: PickedPermission?
    /// `Enable full access?` onayını bekleyen seçim.
    @ObservationIgnored var pendingPermission: CodexPermissionMode?
    public internal(set) var codexModels: [CodexModel] = []
    public internal(set) var codexSkills: [TerminalChatSkill] = []
    @ObservationIgnored var hasLoadedCodexCatalog = false

    /// `/btw` paneli.
    public let sideThread = TerminalChatSideThread()
    /// Arka plan hapının paneli açık mı. Görünümün `@State`'i değil — geçici
    /// katmandır, mesaj kutusundaki Esc önce onu kapatır (`TerminalChatStore.escape`).
    public var isBackgroundPanelOpen = false
    /// Görev listesi açık mı. Kalıcıdır: Esc kapatmaz, yoksa açıkken ilk Esc
    /// koşan turu durdurmak yerine listeyi katlardı.
    public var isTaskListOpen = false

    // MARK: Karar 214

    /// Tur bitince gidecek mesajlar (`TerminalChatStore+Queue`).
    public internal(set) var queue = TerminalChatQueue()
    @ObservationIgnored var queueTask: Task<Void, Never>?
    @ObservationIgnored var stopTask: Task<Void, Never>?
    /// Sıradaki mesajın cevap verdiği mesaj.
    public internal(set) var reply: TerminalChatReply?
    /// İzin / soru kartının katlanma, adım ve park edilmiş cevap durumu; kart
    /// değişince baştan başlar (`prompt`).
    var promptCard = TerminalChatPromptCard()
    /// Kullanıcının bu kutuya son yazışı — beliren kartın rakam tuşları bir süre
    /// uyur (`TerminalChatPromptKeyGuard`).
    @ObservationIgnored public private(set) var lastTypedAt: Date?
    /// Seçilmiş, ajanın henüz bildirmediği model / effort.
    public internal(set) var pickedModelID: String?
    public internal(set) var pickedEffortID: String?
    @ObservationIgnored var modelTask: Task<Void, Never>?
    @ObservationIgnored var effortTask: Task<Void, Never>?
    /// Kapatılmış kullanım limiti kartı.
    public internal(set) var dismissedLimit: TerminalChatUsageLimit?

    public init() {}

    /// Görünüm bildirir.
    public func caretMoved(to location: Int) {
        if caret != location { caret = location }
    }

    public func caretApplied() {
        requestedCaret = nil
    }

    /// Taslağı değiştirir ve imleci belirtilen yere (yoksa sona) koyar.
    func setDraft(_ text: String, caret location: Int? = nil) {
        draft = text
        let end = (text as NSString).length
        requestedCaret = min(location ?? end, end)
        caret = min(location ?? end, end)
    }

    /// Gönderilecek bir şey var mı (metin ya da görsel).
    public var hasContent: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    /// Metin alanından gelen yazım.
    public func type(_ text: String, now: Date = Date()) {
        guard text != draft else { return }
        lastTypedAt = now
        draft = text
    }

    /// Gönderilecek metin (varsa cevap başlığıyla); taslak ve cevap boşalır.
    /// Slash komutu cevabı taşımaz: sıradaki mesaja kalır.
    func takeMessageText() -> String {
        let text = draft
        setDraft("")
        guard let reply, TerminalChatSlashCommands.parse(text) == nil else { return text }
        self.reply = nil
        return TerminalChatQuote.message(text, replyingTo: reply)
    }

    /// Terminal kapandı.
    func cancelTasks() {
        [queueTask, stopTask, modelTask, effortTask, mentionTask].forEach { $0?.cancel() }
    }

    func requestFocus() {
        focusRequest += 1
    }

    public func dismissNotice() {
        notice = nil
    }
}
