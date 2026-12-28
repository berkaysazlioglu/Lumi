import Foundation
import LumiWire

/// Gönderilmiş ama transkripte henüz düşmemiş kullanıcı mesajı (karar 192
/// pending echo) — soluk balon olarak görünür, transkript yetişince gerçek
/// kayıt onun yerini alır.
public struct TerminalChatPending: Sendable, Equatable, Identifiable {
    public let id: String
    public let text: String
    public let imagePaths: [String]
    /// Gönderildiği Claude oturumu — `/clear` sonrası yeni oturumda düşer.
    public let sessionID: String
    /// Gönderim anındaki son satır; yalnız ondan SONRAKİ mesajlar sayılır.
    public let baselineEntryID: String?
    /// Aynı metnin bekleyen kopyaları + 1 (karar 130 kuralı).
    public let expectedOccurrence: Int

    public init(
        id: String,
        text: String,
        imagePaths: [String],
        sessionID: String,
        baselineEntryID: String?,
        expectedOccurrence: Int
    ) {
        self.id = id
        self.text = text
        self.imagePaths = imagePaths
        self.sessionID = sessionID
        self.baselineEntryID = baselineEntryID
        self.expectedOccurrence = expectedOccurrence
    }
}

/// Telefonun pending echo kuralının (karar 130, `chatPendingAppend` /
/// `chatRetireLandedPending`) terminal chat'i karşılığı. Fark: Claude Code
/// çalışırken gönderilen mesajları kuyruğa alır ve birden çoğunu TEK kullanıcı
/// turunda birleştirerek teslim edebilir — bu yüzden "eşit" değil "içerir"
/// sayılır. Yalnız görsel gönderilen mesaj, görsel taşıyan ilk kullanıcı
/// turuyla emekli olur.
public enum TerminalChatPendingEchoes {
    /// Slash komutları echo'lanmaz: transkripte kullanıcı turu olarak düşmeyen
    /// yerleşik komutlar (`/clear`, `/model`…) balonu sonsuza dek asılı bırakırdı.
    public static func shouldEcho(text: String, imageCount: Int) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") { return false }
        return !trimmed.isEmpty || imageCount > 0
    }

    public static func appending(
        _ current: [TerminalChatPending],
        id: String,
        text: String,
        imagePaths: [String],
        sessionID: String,
        baselineEntryID: String?
    ) -> [TerminalChatPending] {
        let needle = normalizeChatUserText(text)
        let outstanding = current.filter { normalizeChatUserText($0.text) == needle }.count
        return current + [TerminalChatPending(
            id: id, text: text, imagePaths: imagePaths, sessionID: sessionID,
            baselineEntryID: baselineEntryID, expectedOccurrence: outstanding + 1
        )]
    }

    /// Transkripte düşenler çıkar. Taban satırı listede yoksa (yeni oturum,
    /// kesik liste) bütün liste sayılır.
    public static func retiring(_ current: [TerminalChatPending], entries: [TerminalChatEntry]) -> [TerminalChatPending] {
        guard !current.isEmpty else { return current }
        var positions: [String: Int] = [:]
        for (index, entry) in entries.enumerated() where positions[entry.id] == nil {
            positions[entry.id] = index
        }
        return current.filter { pending in
            let start = pending.baselineEntryID.flatMap { positions[$0] }.map { $0 + 1 } ?? 0
            let users = entries[min(start, entries.count)...].filter { $0.author == .user && !$0.isPending }
            let needle = normalizeChatUserText(pending.text)
            let landed = needle.isEmpty
                ? users.filter { !$0.images.isEmpty }.count
                : users.filter { normalizeChatUserText($0.copyText).contains(needle) }.count
            return landed < pending.expectedOccurrence
        }
    }

    /// Bekleyen mesajların balonları — listenin sonunda, soluk.
    public static func entries(for pending: [TerminalChatPending]) -> [TerminalChatEntry] {
        pending.map { item in
            TerminalChatEntry(
                id: item.id, author: .user, text: item.text, timestamp: nil,
                images: item.imagePaths.enumerated().map { index, path in
                    TerminalChatImage(id: "\(item.id)#\(index)", candidatePaths: [path])
                },
                isPending: true
            )
        }
    }
}

/// Composer'ın yazabilir olup olmadığı (karar 192 güvenlik kapısı). Metin
/// yalnız terminalde claude ön plandayken ve karar BEKLEMİYORKEN PTY'ye
/// gider; aksi hâlde shell'e düşüp komut olarak çalışır ya da izin menüsünü
/// cevaplardı.
public enum TerminalChatComposerAvailability: Equatable, Sendable {
    case ready(isWorking: Bool)
    case awaitingDecision
    case agentNotRunning

    /// `provider` hook'lardan (SessionEnd → `nil`) ve çıktı/OSC çıkarımından
    /// türer; oturum kimliği yoksa transkript de yoktur.
    public static func evaluate(meta: TerminalMeta?, isAwaitingDecision: Bool) -> Self {
        switch meta?.provider {
        // Codex yeni thread'in kimliğini ilk turn'de bildirir: kimliksiz de yazılır.
        case .codex: break
        case .claude where meta?.claudeSessionID != nil: break
        default: return .agentNotRunning
        }
        if isAwaitingDecision { return .awaitingDecision }
        return .ready(isWorking: meta?.status == .working)
    }

    public var acceptsInput: Bool {
        if case .ready = self { return true }
        return false
    }

    public var isWorking: Bool {
        if case .ready(let isWorking) = self { return isWorking }
        return false
    }
}
