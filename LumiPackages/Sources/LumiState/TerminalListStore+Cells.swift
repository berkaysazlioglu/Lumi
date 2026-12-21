import Foundation
import LumiKit
import Observation

/// Terminalin listede durduğu yerin izi (karar 207): kimlik + kapsamı ve
/// sırayı belirleyen alanlar. Durum, başlık ve etkinlik zamanı burada yoktur.
public struct TerminalSlot: Equatable, Sendable, Identifiable {
    public let id: TerminalID
    public let repoPath: String
    /// Sıra kayıtlarının (`TerminalArrangement`) eşlediği oturum kimliği.
    let resumeKey: String?
}

/// Tek terminalin gözlemlenebilir durumu (karar 207).
///
/// `TerminalListStore.terminals` tek bir gözlemlenen dizidir: bir terminalin
/// durumu, başlığı ya da etkinlik zamanı değiştiğinde diziyi okuyan BÜTÜN
/// görünümler — bütün kartlar, Projects panelindeki bütün checkout ve ajan
/// satırları — yeniden hesaplanıyordu; bir karta tıklamak (aktif terminal +
/// iki durum geçişi) üç tur demekti. Hücre o terminalin değişimini yalnız onu
/// okuyanlara duyurur. Yazarı store'dur; değerler `terminals`,
/// `activeTerminalID`, `awaitingDecisionIDs` ve `stalledIDs`'in aynasıdır.
@Observable
@MainActor
public final class TerminalCell {
    public fileprivate(set) var meta: TerminalMeta
    public fileprivate(set) var isActive: Bool
    public fileprivate(set) var isAwaitingDecision: Bool
    public fileprivate(set) var isStalled: Bool

    fileprivate init(meta: TerminalMeta, isActive: Bool, isAwaitingDecision: Bool, isStalled: Bool) {
        self.meta = meta
        self.isActive = isActive
        self.isAwaitingDecision = isAwaitingDecision
        self.isStalled = isStalled
    }

    /// Karar 77: seçili değilken turn'ü kapanmış / karar bekleyen terminal.
    public var needsAttention: Bool {
        TerminalAttention.isNeeded(status: meta.status, isAwaitingDecision: isAwaitingDecision, isSelected: isActive)
    }
}

public extension TerminalListStore {
    /// Terminalin hücresi. Terminal yoksa `nil` — ve okuyan, yapı değişince
    /// (terminal doğunca) uyanır.
    func cell(for id: TerminalID) -> TerminalCell? {
        if let cell = cells[id] { return cell }
        _ = slots
        return nil
    }

    /// Terminal aktif (seçili) mi — yalnız o terminalin hücresini gözlemler.
    func isActive(_ id: TerminalID) -> Bool {
        cell(for: id)?.isActive ?? false
    }

    /// Terminal karar bekliyor mu — yalnız o terminalin hücresini gözlemler.
    func isAwaitingDecision(_ id: TerminalID) -> Bool {
        cell(for: id)?.isAwaitingDecision ?? false
    }

    /// Kapsamın terminal kimlikleri, görüntülendikleri sırayla. Yalnız YAPIYI
    /// gözlemler: bir terminalin durumu değişince okuyan uyanmaz.
    func ids(in scope: TerminalScope) -> [TerminalID] {
        _ = slots
        return orderedUntracked(in: scope).map(\.id)
    }

    func visibleIDs(in scope: TerminalScope) -> [TerminalID] {
        ids(in: scope).filter { !minimizedIDs.contains($0) }
    }

    func hasMinimized(in scope: TerminalScope) -> Bool {
        ids(in: scope).contains { minimizedIDs.contains($0) }
    }

    /// Tam liste, yalnız YAPI gözlenerek: kimlik ve checkout yolu üzerinden
    /// hesap yapan (renk, gruplama) görünümler içindir. Okuyan, bir terminalin
    /// durumu / başlığı değişince uyanmaz — o alanlara bu listeden bakılmaz.
    var terminalsObservingStructure: [TerminalMeta] {
        _ = slots
        return untrackedTerminals
    }

    /// Terminallerin durduğu checkout yolları (yapıdan).
    var checkoutPaths: Set<String> {
        Set(slots.map(\.repoPath))
    }
}

extension TerminalListStore {
    /// Kapsamın terminalleri gözlem kaydı düşmeden; çağıran `slots`'u ve/veya
    /// hücreleri okuyarak bağımlılığını kendisi kurar.
    func orderedUntracked(in scope: TerminalScope) -> [TerminalMeta] {
        let metas = untrackedTerminals
        switch scope {
        case .repo(let repoPath): return metas.filter { $0.repoPath == repoPath }
        case .all: return allArrangement.ordered(metas)
        case .custom(let id): return customViews.members(of: id, among: metas)
        }
    }

    /// Dönen terminallerin değişimini ve yapıyı gözlemletir; başka terminalin
    /// değişimi çağıranı uyandırmaz.
    func observed(_ metas: [TerminalMeta]) -> [TerminalMeta] {
        _ = slots
        return metas.map { cells[$0.id]?.meta ?? $0 }
    }

    /// `terminals` her yazıldığında: hücreler ve yapısal iz güncellenir. Eşit
    /// değer yazılmaz — gözlemciler boşuna uyanmasın.
    func syncCells() {
        let metas = untrackedTerminals
        var alive = Set<TerminalID>()
        alive.reserveCapacity(metas.count)
        for meta in metas {
            alive.insert(meta.id)
            if let cell = cells[meta.id] {
                if cell.meta != meta { cell.meta = meta }
            } else {
                cells[meta.id] = TerminalCell(
                    meta: meta,
                    isActive: activeTerminalID == meta.id,
                    isAwaitingDecision: awaitingDecisionIDs.contains(meta.id),
                    isStalled: stalledIDs.contains(meta.id)
                )
            }
        }
        if cells.count != alive.count {
            cells = cells.filter { alive.contains($0.key) }
        }
        let structure = metas.map { TerminalSlot(id: $0.id, repoPath: $0.repoPath, resumeKey: $0.resumeKey) }
        if structure != slots { slots = structure }
    }

    func syncActiveCell(previous: TerminalID?) {
        guard previous != activeTerminalID else { return }
        if let previous, let cell = cells[previous], cell.isActive { cell.isActive = false }
        if let active = activeTerminalID, let cell = cells[active], !cell.isActive { cell.isActive = true }
    }

    func syncFlagCells(changed ids: Set<TerminalID>) {
        for id in ids {
            guard let cell = cells[id] else { continue }
            let awaiting = awaitingDecisionIDs.contains(id)
            let stalled = stalledIDs.contains(id)
            if cell.isAwaitingDecision != awaiting { cell.isAwaitingDecision = awaiting }
            if cell.isStalled != stalled { cell.isStalled = stalled }
        }
    }
}
