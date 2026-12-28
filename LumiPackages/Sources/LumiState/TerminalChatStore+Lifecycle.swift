import Foundation
import LumiKit

/// Sohbetin yaşam döngüsü: terminal kapanınca ve terminal başka bir konuşmaya
/// geçince bırakılanlar.
extension TerminalChatStore {
    /// Terminal kapandı: sohbetin bütün izleri HEMEN bırakılır. Eskiden yalnız
    /// composer düşüyor; satırlar, kurucu, markdown önbelleği, okur durumu ve alt
    /// ajan oturumları bir sonraki chat aç / kapa'ya (`pruneClosedTerminals`)
    /// kadar bellekte kalıyordu.
    func terminalExited(_ id: TerminalID) {
        exitedTerminals.insert(id)
        composers[id]?.cancelTasks()
        composers[id] = nil
        dropSubagents(of: id)
        releaseConversation(id)
        readers[id] = nil
        // Gözlenen sözlük: yalnız kayıt varsa yazılır.
        if codexTranscriptPaths[id] != nil { codexTranscriptPaths[id] = nil }
    }

    /// Terminal başka bir konuşmaya geçti (`/clear`, `/branch`, yeni oturum —
    /// karar 94, 191, 217). Eski konuşmaya bağlı olanlar bırakılır: yan sorular
    /// (yenisine bağlam diye gitmesin), cevap şeridi, geri sarma kartı ve açık
    /// alt ajan görünümü. Taslak, ekler ve Lumi'nin kuyruğu kullanıcının
    /// yazdıklarıdır; kalır.
    func conversationReplaced(_ id: TerminalID) {
        guard !isReadOnlyConversation(id) else { return }
        let showedSubagent = readers[id]?.subagentPath.isEmpty == false
        dropSubagents(of: id)
        guard let composer = composers[id] else { return }
        if !composer.sideThread.exchanges.isEmpty { composer.sideThread.exchanges = [] }
        if composer.reply != nil { composer.reply = nil }
        // Ekran hâlâ açıksa kapatılır; kapalıysa hiçbir tuş yazılmaz.
        if composer.rewind != nil { cancelRewind(id) }
        // Klavye alt ajan görünümündeydi; arka plandaki karta odak verilmez.
        if showedSubagent, terminals.activeTerminalID == id { composer.requestFocus() }
    }
}
