import Foundation
import LumiKit

/// Seçimin kime gittiği: doğan terminal seçimi alır mı, klavye kısayolu hangi
/// kartı hedefler. Hedefi BULMAK burada, oraya GİTMEK `TerminalNavigator`'dadır
/// (maximize modunda solo kartı da çevirir — karar 82).
public extension TerminalListStore {
    // MARK: - Arka planda doğan terminal

    /// Terminal kullanıcının Lumi arayüzünden değil arka plandan açıldı (telefon,
    /// hub controller'ı, Lumi araçları): listeye girerken, o an seçili bir
    /// terminal varsa seçimi ve klavyeyi ALMAZ — kullanıcı başka bir terminalde
    /// yazıyor olabilir (karar 195'in "arka planda doğan chat klavyeyi çalmaz"
    /// kuralının seçim tarafı). Seçili terminal yoksa bugünkü gibi seçilir.
    ///
    /// `spawn`'dan hemen sonra, aynı turda çağrılır: `.spawned` olayı store'a
    /// ancak sonraki turda işlenir (`pendingViewJoins` ile aynı sıra). Olay
    /// çoktan işlendiyse işaret asılı kalmasın diye yazılmaz.
    func noteBackgroundSpawn(_ id: TerminalID) {
        guard meta(for: id) == nil else { return }
        backgroundSpawnIDs.insert(id)
    }

    /// `.spawned` işlenirken: yeni terminal seçimi alsın mı.
    internal func takesSelectionAtBirth(_ id: TerminalID) -> Bool {
        guard backgroundSpawnIDs.remove(id) != nil else { return true }
        return activeTerminalID.flatMap(meta(for:)) == nil
    }

    // MARK: - Klavye hedefleri (görünür küme, aynı kapsam)

    /// Karar 103: indeksin vurduğu kart — ekranda görünen sıra.
    func terminalID(atVisibleIndex index: Int, in scope: TerminalScope) -> TerminalID? {
        let visible = visibleTerminals(in: scope)
        return visible.indices.contains(index) ? visible[index].id : nil
    }

    /// Seçili karttan `offset` ötedeki kart (uçlarda sarar); seçili kart bu
    /// kapsamda görünmüyorsa ilk kart.
    func visibleNeighbor(offset: Int, in scope: TerminalScope) -> TerminalID? {
        let visible = visibleTerminals(in: scope)
        guard !visible.isEmpty else { return nil }
        guard let current = activeTerminalID,
              let index = visible.firstIndex(where: { $0.id == current }) else { return visible.first?.id }
        return visible[(index + offset + visible.count) % visible.count].id
    }
}
