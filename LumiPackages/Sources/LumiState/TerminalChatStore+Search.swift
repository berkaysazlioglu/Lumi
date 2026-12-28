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
        revealCurrentMatch(id, opensTurn: true)
    }

    /// Eşleşmeleri yeniden hesaplar. `keepingCurrent`: yeni mesaj geldiğinde
    /// seçili balon aynı kalır; yeni sorguda en yeni eşleşme seçilir (kullanıcı
    /// sohbetin sonundadır).
    func refreshMatches(for id: TerminalID, keepingCurrent: Bool) {
        guard let session = sessions[id], session.search.isOpen else { return }
        let previousEntry = session.search.current.flatMap { current in
            session.search.matchIndices.indices.contains(current) ? session.search.matchIndices[current] : nil
        }
        let matches = session.search.query.matchIndices(in: session.rawEntries)
        sessions[id]?.search.matchIndices = matches
        if keepingCurrent, let previousEntry, let kept = matches.firstIndex(of: previousEntry) {
            sessions[id]?.search.current = kept
            // Eşleşme değişmedi: okurun katladığı tur geri açılmaz.
            revealCurrentMatch(id, opensTurn: false)
        } else {
            sessions[id]?.search.current = matches.isEmpty ? nil : matches.count - 1
            revealCurrentMatch(id, opensTurn: true)
        }
    }

    /// Seçili eşleşme pencerenin dışındaysa pencere ona taşınır (karar 207).
    private func revealCurrentMatch(_ id: TerminalID, opensTurn: Bool) {
        guard let session = sessions[id], let entryID = session.currentMatchID else { return }
        if opensTurn {
            reveal(entryID: entryID, in: id)
        } else if let index = session.entries.firstIndex(where: { $0.id == entryID }) {
            revealEntry(at: index, in: id)
        }
    }
}
