import LumiKit

/// Sol panelin üst bölümündeki route satırları (karar 55).
///
/// Her biri orta alanın bir route'udur: satıra tıklamak `activeRoute`'u o
/// route'a çevirir (terminal ızgarasının yerini alır). Küme burada, view'dan
/// bağımsız yaşar ki içerik geldiğinde yalnız o route'un görünümü değişsin.
///
/// Karar 198: Tasks (karar 137) ve Prompts (karar 152) satırları kalktı; eski
/// `tasks` / `prompts` anahtarları kayıtlı sıradan okumada sessizce düşer
/// (`SidebarNavigationItem.init(key:)`). Tip adı tarihseldir; diske yalnız
/// `rawValue` yazılır.
public enum TasksPanelSection: String, CaseIterable, Sendable {
    case remote

    public var title: String {
        switch self {
        case .remote: "Remote"
        }
    }

    /// Orta alandaki karşılığı — `ContentRouteID` ham değeri `rawValue`'dur.
    public var routeID: ContentRouteID { ContentRouteID(rawValue) }

    public var icon: String {
        switch self {
        case .remote: "antenna.radiowaves.left.and.right"
        }
    }
}
