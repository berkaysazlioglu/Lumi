import Foundation
import LumiKit

/// Chat listesinin çizilen aralığı (karar 207). Kurallar `TerminalChatWindow`'da;
/// burada oturumun penceresi satırlar değiştikçe yerinde tutulur ve kullanıcı
/// eylemleriyle (daha eski / daha yeni sayfa, sona dön, bir satıra git) taşınır.
public extension TerminalChatStore {
    /// Pencerenin üstündeki bir sayfa daha açılır.
    func loadEarlier(_ id: TerminalID) {
        guard let session = sessions[id], session.hiddenCount > 0 else { return }
        let start = TerminalChatWindow.pageStart(in: session.entries, endingAt: session.window.range.lowerBound)
        sessions[id]?.window.range = start..<session.window.range.upperBound
    }

    /// Pencerenin altındaki bir sayfa daha açılır; sona varınca pencere yeniden
    /// sohbetin sonunu izler.
    func loadLater(_ id: TerminalID) {
        guard let session = sessions[id], session.laterCount > 0 else { return }
        let end = TerminalChatWindow.pageEnd(in: session.entries, startingAt: session.window.range.upperBound)
        sessions[id]?.window.range = session.window.range.lowerBound..<end
        sessions[id]?.window.followsTail = end == session.entries.count
    }

    /// Pencere sohbetin son sayfasına döner (`Jump to bottom`, gönderim).
    func showLatest(_ id: TerminalID) {
        guard let session = sessions[id], !session.window.followsTail || session.laterCount > 0 else { return }
        sessions[id]?.window = Self.tailWindow(session.entries)
    }

    /// Bir satır pencerenin dışındaysa pencere onu kapsayacak biçimde taşınır
    /// (arka plan görev çipi, arama — karar 196). Yakındaysa pencere o yöne
    /// uzar; uzaktaysa satırın çevresindeki sayfaya atlar.
    func reveal(entryID: String, in id: TerminalID) {
        guard let session = sessions[id],
              let index = session.entries.firstIndex(where: { $0.id == entryID }) else { return }
        revealEntry(at: index, in: id)
    }

    /// Görünüm bildirir: liste dibe sabit mi. Kuyruk penceresinin kırpması
    /// yalnız dipteyken yapılır (okunan yerin üstü kaybolmasın).
    func setPinnedToBottom(_ pinned: Bool, for id: TerminalID) {
        pinnedToBottom[id] = pinned
    }
}

extension TerminalChatStore {
    func revealEntry(at index: Int, in id: TerminalID) {
        guard let session = sessions[id], session.entries.indices.contains(index) else { return }
        let range = session.window.range
        guard !range.contains(index) else { return }
        let entries = session.entries
        var window = session.window
        if index < range.lowerBound,
           TerminalChatWindow.weight(of: entries[index..<range.lowerBound]) <= TerminalChatWindow.pageBudget {
            let page = TerminalChatWindow.pageStart(in: entries, endingAt: range.lowerBound)
            window.range = min(index, page)..<range.upperBound
        } else if index >= range.upperBound,
                  TerminalChatWindow.weight(of: entries[range.upperBound...index]) <= TerminalChatWindow.pageBudget {
            let page = TerminalChatWindow.pageEnd(in: entries, startingAt: range.upperBound)
            window.range = range.lowerBound..<max(index + 1, page)
        } else {
            window.range = TerminalChatWindow.page(in: entries, around: index)
        }
        window.followsTail = window.range.upperBound == entries.count
        sessions[id]?.window = window
    }

    /// Sohbetin son sayfası.
    static func tailWindow(_ entries: [TerminalChatEntry]) -> Window {
        var window = Window()
        window.range = TerminalChatWindow.pageStart(in: entries, endingAt: entries.count)..<entries.count
        window.followsTail = true
        return window
    }

    /// Satırlar değişti: pencere aynı satırları göstermeye devam eder.
    ///
    /// - Kuyruk penceresi: ilk satırı yerinde kalır, sonu yeni satırlarla uzar.
    ///   Dipteyken ağırlık `trimBudget`'ı aşarsa son sayfaya kırpılır.
    /// - Ayrık pencere (eski bir yere atlanmış): iki ucu da satır kimliğiyle
    ///   yeniden bulunur.
    /// - İlk yükleme ya da tanınmayan durum: son sayfa.
    static func window(
        _ window: Window,
        from previous: [TerminalChatEntry],
        to entries: [TerminalChatEntry],
        isPinnedToBottom: Bool
    ) -> Window {
        guard !window.range.isEmpty, window.range.upperBound <= previous.count,
              let start = index(of: previous[window.range.lowerBound].id, in: entries, near: window.range.lowerBound)
        else { return tailWindow(entries) }
        var result = window
        if window.followsTail {
            result.range = start..<entries.count
            if isPinnedToBottom, TerminalChatWindow.weight(of: entries[result.range]) > TerminalChatWindow.trimBudget {
                return tailWindow(entries)
            }
            return result
        }
        let lastID = previous[window.range.upperBound - 1].id
        guard let last = index(of: lastID, in: entries, near: window.range.upperBound - 1), last >= start else {
            return tailWindow(entries)
        }
        result.range = start..<(last + 1)
        return result
    }

    /// Satırlar çoğunlukla sona eklenir: önce eski konuma bakılır.
    private static func index(of id: String, in entries: [TerminalChatEntry], near hint: Int) -> Int? {
        if entries.indices.contains(hint), entries[hint].id == id { return hint }
        return entries.firstIndex { $0.id == id }
    }
}
