import Foundation
import Observation

/// Bir terminal chat'inin mesaj kutusu (karar 192): taslak metin, ekli
/// görseller, gönderim ve odak isteği. Ayrı gözlemlenebilir nesnedir — tuş
/// vuruşu yalnız composer'ı yeniden çizer, mesaj listesini değil
/// (`RemoteChatSession.composerDraft` deseni).
@MainActor
@Observable
public final class TerminalChatComposer {
    /// Composer'a eklenmiş, henüz gönderilmemiş görsel dosyası.
    public struct Attachment: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let path: String

        public init(id: UUID = UUID(), path: String) {
            self.id = id
            self.path = path
        }
    }

    /// Mesaj başına en çok ek.
    public nonisolated static let maxAttachments = 10

    public var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            slashSelection = 0
            dismissedSlashDraft = nil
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

    public init() {}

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
