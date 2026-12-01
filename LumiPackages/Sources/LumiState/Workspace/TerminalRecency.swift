import Foundation
import LumiKit

/// En son kullanılan terminaller (karar 161 — ⌃Tab değiştiricisi).
///
/// `NavigationHistory` (karar 159) bir geri/ileri yığınıdır: yeni bir yere
/// gidilince ileri kolu düşer, aynı terminal birçok durakta tekrar eder.
/// Değiştiricinin istediği ise tarayıcı sekmesi gibi bir MRU listesidir —
/// her terminal bir kez, en son odaklanan başta. Liste yalnız bu oturumda
/// odaklanan terminalleri içerir (diske yazılmaz): uygulama yeni açıldıysa
/// birkaç terminal görünür, açık terminal sayısı ne olursa olsun.
@MainActor
public final class TerminalRecency {
    public static let capacity = 30

    public private(set) var ids: [TerminalID] = []

    public init() {}

    /// Odak `id`'ye geçti — başa taşınır.
    public func note(_ id: TerminalID?) {
        guard let id else { return }
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.capacity { ids.removeLast(ids.count - Self.capacity) }
    }

    /// Hâlâ yaşayan terminaller, en yenisi başta. Ölüler listeden düşer.
    public func alive(_ isAlive: (TerminalID) -> Bool) -> [TerminalID] {
        ids.removeAll { !isAlive($0) }
        return ids
    }
}
