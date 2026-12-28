import Foundation
import LumiKit

/// Chat araması (karar 154): ⌘F / ⌘G / ⇧⌘G terminal araması yerine buraya
/// gelir. Eşleşme birimi balondur; araç satırlarının metni yoktur. Arama ham
/// satırlara bakar; katlı turdaki eşleşmeye gidilince tur açılır (karar 214).
public extension TerminalChatStore {
    /// ⌘F: çubuğu açar; açıksa alanı yeniden odaklar.
    func openSearch(_ id: TerminalID) {
        guard isOpen(id) else { return }
        sessions[id]?.search.focusRequest += 1
        guard sessions[id]?.search.isOpen == false else { return }
        sessions[id]?.search.isOpen = true
        refreshMatches(for: id, keepingCurrent: false)
    }

    func didFocusSearchField(_ id: TerminalID) {
        guard let request = sessions[id]?.search.focusRequest else { return }
        sessions[id]?.search.handledFocusRequest = request
    }

    /// Esc / ✕: vurgular kalkar, sorgu korunur.
    func closeSearch(_ id: TerminalID) {
        guard sessions[id]?.search.isOpen == true else { return }
        sessions[id]?.search.isOpen = false
        sessions[id]?.search.matchIndices = []
        sessions[id]?.search.current = nil
        composers[id]?.requestFocus()
    }

    func setSearchText(_ text: String, for id: TerminalID) {
        guard sessions[id]?.search.query.text != text else { return }
        sessions[id]?.search.query.text = text
        refreshMatches(for: id, keepingCurrent: false)
    }

    func toggleSearchCaseSensitive(_ id: TerminalID) {
        sessions[id]?.search.query.isCaseSensitive.toggle()
        refreshMatches(for: id, keepingCurrent: false)
    }

    /// Enter / ⌘G — bir sonraki (daha yeni) eşleşen balon; sondan başa sarar.
    func nextMatch(_ id: TerminalID) {
        stepMatch(id, offset: 1)
    }

    /// ⇧Enter / ⇧⌘G — bir önceki (daha eski) eşleşen balon; baştan sona sarar.
    func previousMatch(_ id: TerminalID) {
        stepMatch(id, offset: -1)
    }
}

extension TerminalChatStore {
    private func stepMatch(_ id: TerminalID, offset: Int) {
        guard let search = sessions[id]?.search, search.isOpen, !search.matchIndices.isEmpty else { return }
        let count = search.matchIndices.count
        let current = search.current ?? (offset > 0 ? count - 1 : 0)
        sessions[id]?.search.current = (current + offset + count) % count
        revealCurrentMatch(id)
    }

    /// Eşleşmeleri yeniden hesaplar. `keepingCurrent`: satırlar okur bir şey
    /// istemeden değişti (yeni mesaj, katlanan tur) — seçili balon aynı kalır
    /// ve pencere TAŞINMAZ. Eskiden her yeni satır pencereyi seçili eşleşmeye
    /// geri atıyordu: arama açıkken `Jump to latest` ile dibe inen okur, ajan
    /// yazdıkça eski eşleşmenin sayfasına dönüyordu. Pencereyi yalnız okurun
    /// adımı (`stepMatch`) ve yeni sorgu taşır; yeni sorguda en yeni eşleşme
    /// seçilir (kullanıcı sohbetin sonundadır).
    func refreshMatches(for id: TerminalID, keepingCurrent: Bool) {
        guard let session = sessions[id], session.search.isOpen else { return }
        let previousEntry = session.search.current.flatMap { current in
            session.search.matchIndices.indices.contains(current) ? session.search.matchIndices[current] : nil
        }
        let matches = session.search.query.matchIndices(in: session.rawEntries)
        sessions[id]?.search.matchIndices = matches
        guard !keepingCurrent else {
            // Seçili satır yerindeyse seçim kalır. Kaybolduysa (geri sarma) ya da
            // hiç yoktuysa yalnız pencere taşınmadan gösterilebilen seçilir; yoksa
            // seçim boş kalır — sayaç ekranda olmayan bir vurguyu göstermesin.
            // Okurun ilk adımı (↩ / ⌘G) eşleşmeye götürür.
            sessions[id]?.search.current = previousEntry.flatMap(matches.firstIndex(of:)) ?? newestDrawnMatch(matches, in: id)
            return
        }
        sessions[id]?.search.current = matches.isEmpty ? nil : matches.count - 1
        revealCurrentMatch(id)
    }

    /// Çizilen aralıktaki en yeni eşleşme (`matches` içindeki sırası).
    private func newestDrawnMatch(_ matches: [Int], in id: TerminalID) -> Int? {
        guard !matches.isEmpty, let session = sessions[id] else { return nil }
        let drawn = Set(session.visibleEntries.map(\.id))
        return matches.lastIndex { session.rawEntries.indices.contains($0) && drawn.contains(session.rawEntries[$0].id) }
    }

    /// Seçili eşleşme pencerenin dışındaysa pencere ona taşınır (karar 207);
    /// katlı bir turun içindeyse tur açılır (karar 214).
    private func revealCurrentMatch(_ id: TerminalID) {
        guard let entryID = sessions[id]?.currentMatchID else { return }
        reveal(entryID: entryID, in: id)
    }
}
