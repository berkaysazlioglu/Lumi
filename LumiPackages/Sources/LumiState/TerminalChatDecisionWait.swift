import Foundation

/// Hook'u gelen kararın diyaloğu ekranda görüldü mü (karar 211 / 214 yazma
/// güvenliği).
///
/// Hook, diyalog çizilmeden ÖNCE gelir: hook sunucusu olayı yanıttan önce
/// yayınlar, ajan diyaloğu ancak yanıtı alınca çizer. O aralıkta ekranda hâlâ
/// mesaj kutusu ve mod satırı durur; bu "diyalog kapandı" sayılırsa tam o anda
/// yazılan Enter az sonra çizilen menünün varsayılanını (`Yes`) seçerdi.
///
/// Kural: bekleyiş, diyaloğu ekranda en az bir kez görülmeden ya da karttan
/// cevaplanmadan kapanmış sayılmaz. Diyalog hiç çizilmeyebilir de (kullanıcının
/// kendi hook'u izni verdi; chat kapalıyken terminalden cevaplandı): pay dolunca
/// eski kurala — ekrandaki mod satırına — dönülür, composer kilitli kalmaz.
struct TerminalChatDecisionWait: Equatable, Sendable {
    /// Diyaloğun çizilmesi için tanınan süre.
    static let drawGrace: TimeInterval = 2

    private(set) var startedAt: Date?
    private(set) var hasSeenDialog = false

    /// Yeni bir karar istendi (hook ya da terminalin bayrağı).
    mutating func begin(at now: Date) {
        startedAt = now
        hasSeenDialog = false
    }

    /// Diyalog ekranda görüldü ya da karttan cevaplandı.
    mutating func noteDialog() {
        hasSeenDialog = true
    }

    mutating func end() {
        self = TerminalChatDecisionWait()
    }

    /// Ekran "klavye mesaj kutusunda" diyor; karar kapandı sayılabilir mi.
    /// Başlangıcı bilinmeyen bekleyişte (izlenmeyen yol) ekrana güvenilir.
    func trustsPrompt(at now: Date) -> Bool {
        guard !hasSeenDialog, let startedAt else { return true }
        return now.timeIntervalSince(startedAt) >= Self.drawGrace
    }
}
