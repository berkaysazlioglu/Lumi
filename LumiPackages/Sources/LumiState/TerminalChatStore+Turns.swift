import Foundation
import LumiKit

/// Turların katlanması (karar 214). Kurallar `TerminalChatTurnProjection`'da;
/// burada hangi turun yürüdüğü ve okurun hangilerini açık tuttuğu izlenir.
public extension TerminalChatStore {
    /// Terminalin durumu değişti: son tur yürüyor / durdu.
    func setWorking(_ isWorking: Bool, for id: TerminalID) {
        guard var session = sessions[id], !session.hasWorkingReport || session.isWorking != isWorking else { return }
        let wasResting = session.hasWorkingReport && !isTurnLive(session, in: id)
        // Mesaj transkripte düşmeden ajan uyanır: önceki tur yeniden açılmasın.
        if isWorking, wasResting, let last = session.turns.last, last.outcome == .running {
            session.restedTurn = Session.RestedTurn(id: last.id, rowCount: session.rawEntries.count)
        }
        session.isWorking = isWorking
        session.hasWorkingReport = true
        refreshProjection(of: &session, in: id)
        sessions[id] = session
        refreshMatches(for: id, keepingCurrent: true)
    }

    /// Biten turu açar / katlar. Tıklanan çubuk pencerede kalır: büyük bir tur
    /// açılınca kuyruk penceresi dibe kırpılmaz, alttan sınırlanır.
    func toggleTurn(_ turnID: String, in id: TerminalID) {
        guard var session = sessions[id] else { return }
        if session.expandedTurns.remove(turnID) == nil { session.expandedTurns.insert(turnID) }
        let previous = session.entries
        session.entries = projected(session, in: id)
        session.window = Self.window(session.window, from: previous, to: session.entries, isPinnedToBottom: false)
        keepBarInWindow(of: turnID, session: &session)
        sessions[id] = session
        refreshMatches(for: id, keepingCurrent: true)
    }

    /// Pencere çubuktan sonra bir sayfa taşır (katlanan tur ayrık pencereyi
    /// boşaltmış olabilir), ağırlık sınırını aşan satırlar alttan bırakılır.
    private func keepBarInWindow(of turnID: String, session: inout Session) {
        let barID = TerminalChatTurnProjection.barID(ofTurn: turnID)
        guard let bar = session.entries.firstIndex(where: { $0.id == barID }),
              session.window.range.contains(bar) else { return }
        let end = max(session.window.range.upperBound, TerminalChatWindow.pageEnd(in: session.entries, startingAt: bar))
        session.window.range = TerminalChatWindow.trimmingEnd(
            of: session.window.range.lowerBound..<end, in: session.entries,
            keepingThrough: bar + TerminalChatWindow.minimumPageEntries
        )
        session.window.followsTail = session.window.range.upperBound == session.entries.count
    }
}

extension TerminalChatStore {
    /// Çizilen satırları ham satırlardan yeniden türetir; pencere yerinde kalır.
    func reproject(_ id: TerminalID) {
        guard var session = sessions[id] else { return }
        refreshProjection(of: &session, in: id)
        sessions[id] = session
        refreshMatches(for: id, keepingCurrent: true)
    }

    /// Okurun altından katlanmaz: tur biterken liste dipte değilse ya da o
    /// turun bir satırı açıksa (`TerminalChatDisclosures.key`) tur açık kalır.
    func refreshProjection(of session: inout Session, in id: TerminalID) {
        let running = TerminalChatTurnProjection.runningTurnID(
            turns: session.turns, isWorking: isTurnLive(session, in: id)
        )
        if let settled = session.runningTurnID, settled != running, isBeingRead(turn: settled, in: id) {
            session.expandedTurns.insert(settled)
        }
        session.runningTurnID = running
        let previous = session.entries
        session.entries = projected(session, in: id)
        session.window = Self.window(
            session.window, from: previous, to: session.entries, isPinnedToBottom: pinnedToBottom[id] ?? true
        )
    }

    private func projected(_ session: Session, in id: TerminalID) -> [TerminalChatEntry] {
        guard session.foldsTurns else { return session.rawEntries }
        let isLive = isTurnLive(session, in: id)
        let showsFiles = preferences.showsTurnFileChanges
        return transcripts[id]?.projector.project(
            entries: session.rawEntries, turns: session.turns, expanded: session.expandedTurns,
            showsFileChanges: showsFiles, isWorking: isLive
        ) ?? TerminalChatTurnProjection.project(
            entries: session.rawEntries, turns: session.turns, expanded: session.expandedTurns,
            showsFileChanges: showsFiles, isWorking: isLive
        )
    }

    /// İzin beklerken ajanın durumu "çalışıyor" değildir ama tur sürer.
    private func isTurnLive(_ session: Session, in id: TerminalID) -> Bool {
        guard session.isWorking || terminals.isAwaitingDecision(id) else { return false }
        guard let rested = session.restedTurn, rested.id == session.turns.last?.id else { return true }
        return session.rawEntries.count > rested.rowCount
    }

    private func isBeingRead(turn turnID: String, in id: TerminalID) -> Bool {
        if pinnedToBottom[id] == false { return true }
        return disclosureStates[id]?.hasOpen(prefix: TerminalChatDisclosures.prefix(ofTurn: turnID)) ?? false
    }
}
