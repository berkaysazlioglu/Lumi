import Foundation
import LumiKit

/// Hub'ın bir terminale giden yazımlar hakkındaki hükmü (karar 215).
enum RemoteWriteVerdict: Equatable, Sendable {
    /// Bağlantı koptu ya da ayna hazır değil; hub'a hiç sorulmadı.
    static let notConnected = "not_connected"

    /// Son sorgudan beri terminale yazım gitmedi: doğrulanacak bir şey yok.
    case idle
    /// Hub son sorgudan beri gidenlerin hepsini yazdı.
    case written
    /// Hub tek bayt yazmadı. Neden `command_result.error`'dır (`RemoteChatError`)
    /// ya da `notConnected`.
    case refused(String)
    /// Hub süresinde cevap vermedi ya da istek yoldayken bağlantı koptu: yazıp
    /// yazmadığı bilinmiyor, ekrana bakılır.
    case unanswered

    /// Kullanıcıya gösterilen neden; yazım reddedilmediyse `nil`. `action`: yeniden
    /// denenecek iş (mesaj, kart cevabı, Stop).
    func refusalNotice(agent: String, toRetry action: String = "send") -> String? {
        guard case .refused(let reason) = self else { return nil }
        switch reason {
        case RemoteChatError.screenChanged:
            return "The hub didn't type this — \(agent)'s screen there isn't what Lumi was showing. Check it and \(action) again."
        case RemoteChatError.sessionNotFound:
            return "This terminal is no longer open on the hub — nothing was sent."
        case Self.notConnected:
            return "The hub isn't connected — nothing was sent."
        default:
            return "The hub refused to type this (\(reason)) — nothing was sent."
        }
    }

    /// Ayna hazır değil: mesaj kutusu görülmeden yazılmaz.
    static func unseenNotice(agent: String) -> String {
        "Lumi can't see \(agent)'s terminal on the hub yet — try again in a moment."
    }

    /// Enter gitti ama ne hub'ın hükmü ne ekran doğruladı.
    static let unconfirmedNotice = "The hub didn't confirm this was sent — check the terminal before sending again."

    /// Çok adımlı kart cevabının bir adımı doğrulanmadı; arkasındakiler yazılmadı.
    static let unconfirmedAnswerNotice =
        "The hub didn't confirm this answer, so the rest wasn't typed — check the terminal and answer again."
}

/// Yazdıkları başka bir Mac'e giden terminal (karar 215). Hub her yazımdan önce
/// kendi canlı ekranına bakar ve farklıysa tek bayt yazmaz; store hükmü buradan
/// sorar. Yerel terminalin ekran okuyucusu bunu uygulamaz: yerelde yazım
/// senkrondur ve sonucu ekrandan okunur.
@MainActor
protocol RemoteWriteConfirming: AnyObject {
    /// Terminale gitmiş, hükmü henüz sorulmamış yazımların sonucu. Yoldaki
    /// yazımların cevabını bekler; bekleme yazım başına sınırlıdır.
    func settleWrites(to id: TerminalID) async -> RemoteWriteVerdict
}

/// Bir uzak terminale giden yazımların sırası (karar 215).
///
/// Eskiden yazımlar cevap beklenmeden yollanıyordu: hub reddetse de (`screen_changed`)
/// controller "yazıldı" sanıyor, mesajın balonu asılı kalıyordu. Artık her yazımın
/// hükmü beklenir. Sıra korunsun diye yazımlar tek tek gider; biri reddedilince
/// arkasında bekleyenler gönderilmez — aynı bayat ekrana göre yazılmışlardı.
@MainActor
final class RemoteWriteLane {
    struct Write: Equatable, Sendable {
        let text: String
        /// Controller'ın yazarken gördüğü ekran; hub kendi ekranıyla kıyaslar.
        let expecting: TerminalScreenGuard
    }

    /// Yazımı hub'a yollar ve hükmünü döner.
    private let send: @MainActor (Write) async -> RemoteWriteVerdict
    private var queue: [Write] = []
    private var drain: Task<Void, Never>?
    /// Son `settle`'dan beri: hub'ın yazdıkları, ilk ret ve cevapsız kalan yazım.
    private var hasWritten = false
    private var refusal: String?
    private var hasUnanswered = false

    init(send: @escaping @MainActor (Write) async -> RemoteWriteVerdict) {
        self.send = send
    }

    /// Yolda ve sırada yazım yok.
    var isIdle: Bool { drain == nil && queue.isEmpty }

    func write(_ write: Write) {
        queue.append(write)
        guard drain == nil else { return }
        drain = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        while !queue.isEmpty {
            switch await send(queue.removeFirst()) {
            case .written, .idle:
                // `.idle` tek yazımın hükmü olamaz; yazılmış sayılır.
                hasWritten = true
            case .unanswered:
                hasUnanswered = true
            case .refused(let reason):
                if refusal == nil { refusal = reason }
                queue.removeAll()
            }
        }
        drain = nil
    }

    /// Yoldaki yazımları bekler ve son sorgudan beri olanların hükmünü döner.
    func settle() async -> RemoteWriteVerdict {
        while let drain { await drain.value }
        defer {
            hasWritten = false
            refusal = nil
            hasUnanswered = false
        }
        if let refusal { return .refused(refusal) }
        if hasUnanswered { return .unanswered }
        return hasWritten ? .written : .idle
    }

    /// Terminal kapandı / hub'dan çıkıldı: sıradakiler gönderilmez.
    func cancel() {
        queue.removeAll()
        drain?.cancel()
    }
}
