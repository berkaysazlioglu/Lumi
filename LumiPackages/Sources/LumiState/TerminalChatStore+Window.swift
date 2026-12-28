import Foundation
import LumiKit

/// Chat listesinin çizilen aralığı (karar 207). Kurallar `TerminalChatWindow`'da;
/// burada oturumun penceresi satırlar değiştikçe yerinde tutulur ve kullanıcı
/// eylemleriyle (daha eski / daha yeni sayfa, sona dön, bir satıra git) taşınır.
public extension TerminalChatStore {
    /// Pencerenin üstündeki bir sayfa daha açılır (düğme).
    func loadEarlier(_ id: TerminalID) {
        guard let session = sessions[id], session.hiddenCount > 0 else { return }
        let start = TerminalChatWindow.pageStart(in: session.entries, endingAt: session.window.range.lowerBound)
        setRange(start..<session.window.range.upperBound, for: id)
    }

    /// Pencerenin altındaki bir sayfa daha açılır (düğme); sona varınca pencere
    /// yeniden sohbetin sonunu izler.
    func loadLater(_ id: TerminalID) {
        guard let session = sessions[id], session.laterCount > 0 else { return }
        let end = TerminalChatWindow.pageEnd(in: session.entries, startingAt: session.window.range.upperBound)
        setRange(session.window.range.lowerBound..<end, for: id)
    }

    /// Kaydırma listenin başına yaklaştı (karar 210): üstten bir adım gelir,
    /// pencere sınırını aşan satırlar alttan bırakılır. `keepID` ve üstü
    /// (ekran + pay) bırakılmaz; kimlik bilinmiyorsa hiçbir satır bırakılmaz.
    func scrollEarlier(_ id: TerminalID, keepingThrough keepID: String?) {
        guard let session = sessions[id], session.hiddenCount > 0 else { return }
        let entries = session.entries
        let range = session.window.range
        let start = TerminalChatWindow.stepStart(in: entries, endingAt: range.lowerBound)
        let keep = entries[range].lastIndex { $0.id == keepID } ?? range.upperBound
        setRange(TerminalChatWindow.trimmingEnd(of: start..<range.upperBound, in: entries, keepingThrough: keep), for: id)
    }

    /// `scrollEarlier`'ın aşağı yönü: alttan bir adım gelir, üstten bırakılır.
    func scrollLater(_ id: TerminalID, keepingFrom keepID: String?) {
        guard let session = sessions[id], session.laterCount > 0 else { return }
        let entries = session.entries
        let range = session.window.range
        let end = TerminalChatWindow.stepEnd(in: entries, startingAt: range.upperBound)
        let keep = entries[range].firstIndex { $0.id == keepID } ?? range.lowerBound
        setRange(TerminalChatWindow.trimmingStart(of: range.lowerBound..<end, in: entries, keepingFrom: keep), for: id)
    }

    private func setRange(_ range: Range<Int>, for id: TerminalID) {
        guard var window = sessions[id]?.window else { return }
        window.range = range
        window.followsTail = range.upperBound == sessions[id]?.entries.count
        sessions[id]?.window = window
    }

    /// Pencere sohbetin son sayfasına döner (`Jump to bottom`, gönderim).
    func showLatest(_ id: TerminalID) {
        guard let session = sessions[id], !session.window.followsTail || session.laterCount > 0 else { return }
        sessions[id]?.window = Self.tailWindow(session.entries)
    }

    /// Bir satır pencerenin dışındaysa pencere onu kapsayacak biçimde taşınır
    /// (arka plan görev çipi, arama — karar 196). Yakındaysa pencere o yöne
    /// uzar; uzaktaysa satırın çevresindeki sayfaya atlar. Katlı bir turun
    /// içindeyse önce tur açılır (karar 214).
    func reveal(entryID: String, in id: TerminalID) {
        guard let session = sessions[id] else { return }
        if !session.entries.contains(where: { $0.id == entryID }) {
            guard let turnID = session.rawEntries.first(where: { $0.id == entryID })?.turnID,
                  !session.expandedTurns.contains(turnID) else { return }
            sessions[id]?.expandedTurns.insert(turnID)
            reproject(id)
        }
        guard let index = sessions[id]?.entries.firstIndex(where: { $0.id == entryID }) else { return }
        revealEntry(at: index, in: id)
    }

    /// Görünüm bildirir: liste dibe sabit mi. Kuyruk penceresinin kırpması
    /// yalnız dipteyken yapılır (okunan yerin üstü kaybolmasın).
    func setPinnedToBottom(_ pinned: Bool, for id: TerminalID) {
        guard !exitedTerminals.contains(id) else { return }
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
    /// - Uçtaki satır katlanan bir turla birlikte gittiyse pencerenin içindeki
    ///   en yakın kalan satır onun yerini alır (karar 214).
    /// - İlk yükleme ya da tanınmayan durum: son sayfa.
    static func window(
        _ window: Window,
        from previous: [TerminalChatEntry],
        to entries: [TerminalChatEntry],
        isPinnedToBottom: Bool
    ) -> Window {
        guard !window.range.isEmpty, window.range.upperBound <= previous.count,
              let start = firstSurvivor(of: previous[window.range], in: entries, near: window.range.lowerBound)
        else { return tailWindow(entries) }
        var result = window
        if window.followsTail {
            result.range = start..<entries.count
            guard isPinnedToBottom else { return result }
            let tail = tailWindow(entries)
            // Uzun tur cevabına katlanınca pencere birkaç satıra inebilir: son
            // sayfaya tamamlanır.
            if start > tail.range.lowerBound { return tail }
            return TerminalChatWindow.weight(of: entries[result.range]) > TerminalChatWindow.trimBudget ? tail : result
        }
        guard let last = firstSurvivor(
            of: previous[window.range].reversed(), in: entries, near: window.range.upperBound - 1
        ), last >= start else { return tailWindow(entries) }
        result.range = start..<(last + 1)
        return result
    }

    /// `rows` içinde hâlâ çizilen ilk satırın yeni konumu. Satırlar çoğunlukla
    /// sona eklenir: önce eski konuma bakılır.
    private static func firstSurvivor(
        of rows: some Sequence<TerminalChatEntry>, in entries: [TerminalChatEntry], near hint: Int
    ) -> Int? {
        var positions: [String: Int]?
        for row in rows {
            if positions == nil, entries.indices.contains(hint), entries[hint].id == row.id { return hint }
            let known = positions ?? Dictionary(
                entries.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first }
            )
            if let position = known[row.id] { return position }
            positions = known
        }
        return nil
    }
}
