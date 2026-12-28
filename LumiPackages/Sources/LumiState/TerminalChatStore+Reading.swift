import Foundation
import LumiKit

/// Okurun gelip gitmesi ve "NEW" çizgisi (karar 214). Kurallar
/// `TerminalChatNewMarker`'da; burada ne zaman ayrıldığı ve döndüğü izlenir.
public extension TerminalChatStore {
    /// Dönüşten sonra transkriptin yetişmesi için beklenen süre.
    internal static let catchUpWindow: TimeInterval = 3

    func reader(for id: TerminalID) -> TerminalChatReader {
        if let existing = readers[id] { return existing }
        let made = TerminalChatReader()
        // Kapanan terminalin görünümü giderken "artık bakmıyorum" der; kayıt açılmaz.
        if !exitedTerminals.contains(id) { readers[id] = made }
        return made
    }

    /// Görünüm bildirir: sohbet ekranda ve uygulama önde mi. `watcher` görünümün
    /// kimliğidir.
    func setWatching(_ isWatching: Bool, by watcher: UUID, in id: TerminalID, at now: Date = Date()) {
        let reader = reader(for: id)
        let wasWatching = reader.isWatching
        if isWatching { reader.watchers.insert(watcher) } else { reader.watchers.remove(watcher) }
        guard wasWatching != reader.isWatching else { return }
        reader.isWatching ? readerReturned(id, at: now) : readerLeft(id)
    }

    /// Yeni satırlar geldi: dönüşten hemen sonraysa ayrılınan yerle kıyaslanır.
    func transcriptChanged(_ id: TerminalID, at now: Date = Date()) {
        guard let reader = readers[id], reader.isWatching, let mark = reader.mark, let returnedAt = reader.returnedAt,
              let session = sessions[id], session.isLoaded else { return }
        if let missed = TerminalChatNewMarker.missed(since: mark, in: session.rawEntries, returnedAt: returnedAt) {
            reader.missed = missed
            reader.mark = nil
        } else if now.timeIntervalSince(returnedAt) > Self.catchUpWindow {
            reader.mark = nil
        }
    }

    /// Okur cevap yazdı ya da gönderdi: gelenler artık haber değil.
    func dismissNewMarker(_ id: TerminalID) {
        guard let reader = readers[id] else { return }
        reader.mark = nil
        if reader.missed != nil { reader.missed = nil }
    }

    /// Çizginin üstüne konacağı çizilen satır.
    func newMarkerRow(_ id: TerminalID) -> String? {
        // `reader(for:)`: henüz okuru olmayan sohbeti çizen görünüm de sonradan uyansın.
        guard preferences.marksNewMessages, let missed = reader(for: id).missed, let session = sessions[id] else { return nil }
        return TerminalChatNewMarker.anchor(for: missed, raw: session.rawEntries, drawn: session.entries)
    }
}

public extension TerminalChatStore {
    /// Chat görünümünü açar; açıksa bir şey yapmaz.
    func openChat(_ id: TerminalID) {
        guard !isOpen(id) else { return }
        toggle(id)
    }

    /// Dallanan sohbetin terminali chat görünümüyle açılır.
    func openFork(_ id: TerminalID) {
        reader(for: id).isFork = true
        openChat(id)
    }

    /// Örtülü terminale odak istendi: klavye sohbetin yazı alanına, alt ajan
    /// görünümü açıksa ona gider.
    func takeKeyboard(_ id: TerminalID) {
        guard isOpen(id) else { return }
        if reader(for: id).subagentPath.isEmpty {
            focusComposer(id)
        } else {
            reader(for: id).subagentFocusRequest += 1
        }
    }
}

extension TerminalChatStore {
    /// `toggle` satırları bırakmadan / sohbeti açmadan önce çağrılır.
    func chatWillToggle(_ id: TerminalID, isOpening: Bool) {
        onCoverageChange(id, isOpening)
        guard !isOpening else { return }
        if let reader = readers[id], reader.isWatching {
            reader.watchers = []
            readerLeft(id)
        }
        dropSubagents(of: id)
    }

    /// Duran bir çizgi korunur: okur onun ortasında olabilir.
    private func readerLeft(_ id: TerminalID) {
        guard preferences.marksNewMessages, let reader = readers[id], let session = sessions[id], session.isLoaded else { return }
        reader.returnedAt = nil
        guard reader.missed == nil || newMarkerRow(id) == nil else { return }
        reader.missed = nil
        reader.mark = TerminalChatNewMarker.mark(session.rawEntries)
    }

    private func readerReturned(_ id: TerminalID, at now: Date) {
        guard let reader = readers[id], reader.mark != nil else { return }
        reader.returnedAt = now
        transcriptChanged(id, at: now)
    }
}
