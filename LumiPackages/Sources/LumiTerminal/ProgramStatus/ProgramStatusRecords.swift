/// Bir OSC 7501 kaydı (Orca `ProgramStatusRecord`).
struct ProgramStatusRecord: Equatable, Sendable {
    /// `nil` kök kayıttır.
    let id: String?
    let state: ProgramStatusState
    let kind: ProgramStatusKind?
    /// Kendi `app`'i ya da rapor vermediyse en yakın atasınınki.
    let app: String?
}

/// Tek terminalin OSC 7501 kayıtları (karar 189; Orca `ProgramStatusRecordSet`
/// portu). Değiştiriciler bir şey değişip değişmediğini döner. Kayıt sırası en
/// eski güncellemeden yeniye tutulur (LRU tavanı spec'in 256'sı).
struct ProgramStatusRecordSet {
    static let maxRecords = 256

    private struct Stored {
        let id: String?
        let state: ProgramStatusState
        let kind: ProgramStatusKind?
        let ownApp: String?
    }

    private static let rootKey = ""
    /// Anahtar sırası = en eski güncelleme önce (her yazım anahtarı sona taşır).
    private var order: [String] = []
    private var records: [String: Stored] = [:]

    mutating func apply(_ report: ProgramStatusReport) -> Bool {
        let key = report.id ?? Self.rootKey
        guard case .state(let state) = report.state else {
            return report.id == nil ? reset() : clearBeneath(key)
        }
        // Her rapor kaydını bütünüyle değiştirir.
        remove(key)
        if order.count >= Self.maxRecords, let oldest = order.first {
            remove(oldest)
        }
        order.append(key)
        records[key] = Stored(id: report.id, state: state, kind: report.kind, ownApp: report.app)
        return true
    }

    /// Program bitti (OSC 133;A): done/error dışındaki kayıtlar düşer —
    /// sonuç kullanıcı görsün diye programdan uzun yaşar.
    mutating func endProgram() -> Bool {
        let doomed = order.filter { key in
            guard let state = records[key]?.state else { return false }
            return state != .done && state != .error
        }
        doomed.forEach { remove($0) }
        return !doomed.isEmpty
    }

    /// RIS ya da kök `clear`: bütün kayıtlar gider.
    mutating func reset() -> Bool {
        let changed = !order.isEmpty
        order.removeAll()
        records.removeAll()
        return changed
    }

    var root: ProgramStatusRecord? { resolve(Self.rootKey) }

    var hasDescendants: Bool { order.contains { $0 != Self.rootKey } }

    // MARK: - Yardımcılar

    private mutating func clearBeneath(_ ancestor: String) -> Bool {
        let doomed = order.filter { $0 != Self.rootKey && ($0 == ancestor || $0.hasPrefix(ancestor + "/")) }
        doomed.forEach { remove($0) }
        return !doomed.isEmpty
    }

    private mutating func remove(_ key: String) {
        guard records.removeValue(forKey: key) != nil else { return }
        order.removeAll { $0 == key }
    }

    private func resolve(_ key: String) -> ProgramStatusRecord? {
        guard let stored = records[key] else { return nil }
        return ProgramStatusRecord(
            id: stored.id, state: stored.state, kind: stored.kind,
            app: stored.ownApp ?? inheritedApp(key)
        )
    }

    private func inheritedApp(_ key: String) -> String? {
        var cursor = key
        while cursor != Self.rootKey {
            if let slash = cursor.lastIndex(of: "/") {
                cursor = String(cursor[..<slash])
            } else {
                cursor = Self.rootKey
            }
            if let app = records[cursor]?.ownApp { return app }
        }
        return nil
    }
}
