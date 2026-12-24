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

    /// Son bilinen izin modu (hook ya da ekran); `nil` = transkripttekine bakılır.
    public internal(set) var permissionMode: ClaudePermissionMode?
    public internal(set) var isSwitchingMode = false
    /// Oturumun context penceresi (token), hook'tan.
    public internal(set) var contextWindow: Int?

    public internal(set) var rewind: Rewind?
    /// `/rewind` ekranı açılıyor / uygulanıyor.
    public internal(set) var isRewinding = false
    public internal(set) var isEditingQueue = false

    /// `/btw` paneli.
    public let sideThread = TerminalChatSideThread()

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

    func requestFocus() {
        focusRequest += 1
    }

    public func dismissNotice() {
        notice = nil
    }
}
