import Foundation

/// Lumi'nin tuttuğu mesaj (karar 214): ajan çalışırken gönderilen mesaj
/// composer'ın üstünde kart olur ve tur bitince terminale yazılır.
public struct TerminalChatQueuedMessage: Identifiable, Equatable, Sendable {
    public enum State: Sendable, Equatable {
        case waiting
        case sending
        /// Yazılamadı; nedeni kartta görünür.
        case failed(String)
    }

    public let id: UUID
    public var text: String
    public var attachments: [TerminalChatComposer.Attachment]
    public var state: State

    public init(
        id: UUID = UUID(), text: String, attachments: [TerminalChatComposer.Attachment] = [], state: State = .waiting
    ) {
        self.id = id
        self.text = text
        self.attachments = attachments
        self.state = state
    }

    public var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }
}

/// Bir sohbetin kuyruğu — saf durum; ne zaman yazılacağına `TerminalChatStore+Queue`
/// karar verir.
public struct TerminalChatQueue: Sendable, Equatable {
    /// Kuyruk `Resume` ya da yeni bir mesaja kadar kendiliğinden ilerlemez.
    public enum Pause: Sendable, Equatable {
        /// Kullanıcı turu durdurdu ya da ajan terminalden çıktı.
        case stopped
        /// Tur hatayla bitti ya da mesaj yazılamadı.
        case failed
        case usageLimit
        /// Kuyruktaki komut terminalde bir ekran açtı.
        case terminalScreen
    }

    /// Sıradaki kart gönderilebilir ama terminal müsait değil; müsait olunca
    /// kendiliğinden gider.
    public enum Hold: Sendable, Equatable {
        /// Kullanıcı terminalin kutusuna yazıyor (chat kapalı).
        case terminalDraft
        /// Terminalde cevap bekleyen bir ekran açık.
        case terminalScreen
    }

    /// Kartın üstünde açık olan düzenleme.
    public struct Edit: Sendable, Equatable {
        public let id: UUID
        public var text: String
        public var attachments: [TerminalChatComposer.Attachment]
    }

    public internal(set) var messages: [TerminalChatQueuedMessage] = []
    public internal(set) var pause: Pause?
    public internal(set) var hold: Hold?
    public var edit: Edit?
    public var isFolded = false

    /// Tur bitti: sıradaki kart engel kalkar kalkmaz gider.
    var isDue = false
    /// Kart eklendiğinden beri süren bir tur var; bitişi sırayı ilerletir.
    var hasTurn = false
    /// Durdurma sürerken eklenen kart: durma haberi kuyruğu bekletmez.
    var resumesAfterStop = false
    /// Durdurma sürerken eklenen kartlar: başa, kendi sıralarıyla girerler.
    var insertedWhileStopping = 0
    /// Tur açmayan bir komut gönderildi, sonucu bekleniyor (`/clear`…).
    var isCommandRunning = false
    /// Bitişi görülen turlar. Kısa bir tur, onu açan mesajın yazımı dönmeden
    /// biter; teslim bunu sayacın ilerlemesinden anlar.
    var finishedTurns = 0
    /// Son gönderimin Enter'ı basılırken sayacın değeri. Yazım sürerken biten
    /// tur önceki turdur, Enter'dan sonra biten mesajın kendi turudur.
    var finishedTurnsAtSubmit = 0
    /// Son tur durduruldu (Esc / Stop).
    var wasStopped = false

    public init() {}

    public var isEmpty: Bool { messages.isEmpty }
    public var head: TerminalChatQueuedMessage? { messages.first }

    public func message(_ id: UUID) -> TerminalChatQueuedMessage? {
        messages.first { $0.id == id }
    }

    mutating func insert(_ message: TerminalChatQueuedMessage, first: Bool) {
        messages.insert(message, at: first ? min(insertedWhileStopping, messages.count) : messages.count)
        if first { insertedWhileStopping += 1 }
    }

    mutating func remove(_ ids: Set<UUID>) {
        messages.removeAll { ids.contains($0.id) }
        if let editing = edit?.id, ids.contains(editing) { edit = nil }
        if messages.isEmpty { reset() }
    }

    /// Kartı `index` yerine taşır (kart listeden çıkarılmadan önceki konumlar).
    mutating func move(_ id: UUID, to index: Int) {
        guard let from = messages.firstIndex(where: { $0.id == id }) else { return }
        let message = messages.remove(at: from)
        let target = index > from ? index - 1 : index
        messages.insert(message, at: min(max(target, 0), messages.count))
    }

    mutating func setState(_ state: TerminalChatQueuedMessage.State, of ids: Set<UUID>) {
        for index in messages.indices where ids.contains(messages[index].id) {
            messages[index].state = state
        }
    }

    /// Bekletme kalkar; yazılamayan kartlar yeniden sıraya girer.
    mutating func unpause() {
        pause = nil
        let failed = messages.filter(\.isFailed).map(\.id)
        setState(.waiting, of: Set(failed))
    }

    /// Kuyruk boşaldı: bir sonraki kart temiz başlar.
    private mutating func reset() {
        pause = nil
        hold = nil
        isFolded = false
        isDue = false
        resumesAfterStop = false
        insertedWhileStopping = 0
    }
}
