import Foundation
import LumiKit
import Observation

/// Bir sohbetin okur durumu (karar 214): sohbete bakılıyor mu, dönüşte nereye
/// "NEW" çizgisi konacak ve hangi alt ajanın görünümü açık. `Session`'dan ayrıdır:
/// transkript aktıkça değil, okur bir şey yaptıkça değişir.
@MainActor
@Observable
public final class TerminalChatReader {
    /// Kaçırılan satırlar; mesaj yazılınca / gönderilince düşer.
    public internal(set) var missed: TerminalChatNewMarker.Missed?
    /// Açık alt ajan görünümleri, dıştan içe; boş = ana sohbet.
    public internal(set) var subagentPath: [TerminalChatSubagentThread] = []
    /// Terminal bir sohbetin kopyasıyla açıldı (`Fork`): ajan kopyayı transkripte
    /// ancak ilk mesajla yazar, o ana dek sohbet boş görünür.
    public internal(set) var isFork = false
    /// Klavye açık alt ajan görünümüne verilsin; her istekte artar.
    public internal(set) var subagentFocusRequest = 0

    /// Sohbeti ekranda gösteren görünümler. Kart yeniden kurulurken (grid ⇄
    /// maximize) yenisi eskisinden önce ya da sonra gelebilir: sayaç değil küme.
    @ObservationIgnored var watchers: Set<UUID> = []
    /// Okur ayrıldığında kaldığı yer.
    @ObservationIgnored var mark: TerminalChatNewMarker.Mark?
    /// Okur döndü, transkript henüz yetişmedi: kıyas ilk satırlarla yapılır.
    @ObservationIgnored var returnedAt: Date?
    /// Açılmış alt ajanların oturumları; aynı ajana dönünce kalınan yerden sürer.
    @ObservationIgnored var threads: [String: TerminalChatSubagentThread] = [:]

    public init() {}

    public var isWatching: Bool { !watchers.isEmpty }
}

/// Alt ajanın sohbeti: store'da kendi oturumu olan salt okunur bir konuşma.
/// `id` gerçek bir terminal değildir; liste, pencere, arama ve açık satırlar
/// onunla ana sohbetteki gibi çalışır.
public struct TerminalChatSubagentThread: Sendable, Equatable, Identifiable {
    public let id: TerminalID
    /// Ana sohbetin terminali.
    public let terminalID: TerminalID
    /// Kartını taşıyan konuşma: ana sohbet ya da onu başlatan alt ajan.
    public let parentID: TerminalID
    /// Görev kimliği ya da onu başlatan çağrının kimliği.
    public let key: String
}
