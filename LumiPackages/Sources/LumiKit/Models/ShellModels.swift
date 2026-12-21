import Foundation

/// Orta içerik alanının route kimliği (refactor 5.1, K33 ön hazırlığı).
///
/// **Neden `enum case tasks` değil?** Route kümesi Faz 6'da bir registry'den
/// (`ContentRouteRegistry`) beslenecek ve "yeni özellik = yeni dosya + 1 kayıt
/// satırı" hedefi bağlayıcı. Route'ları enum case'i olarak yazsaydık her yeni
/// görünüm LumiKit'teki enum'u ve ondan türeyen tüm exhaustive `switch`'leri
/// değiştirmeye zorlardı (OCP ihlali; bugünkü 11-dosya maliyetinin aynısı).
/// `RawRepresentable` bir id struct'ı ile enum 3 case'te KAPALI kalır, route
/// kümesi AÇIK olur. `PanelItemID` (K33) ile aynı kalıptır ve `rawValue` düz
/// string olduğu için persist tarafı da additive bir string alanına sığar.
public struct ContentRouteID: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public extension ContentRouteID {
    /// Karar 103: tüm projelerin terminalleri tek ızgarada. Diğer repo-dışı
    /// route'lardan farkı terminal YÜZEYİ olmasıdır — bkz.
    /// `WorkspaceRoute.terminalScope`. Kimlik LumiKit'tedir çünkü route
    /// geçiş sözleşmesi (`NavigationStore`) onu tanımak zorundadır.
    static let allTerminals = ContentRouteID("allTerminals")

    /// Karar 198: kaldırılan Tasks ve Prompts route'ları. Eski `ui-state`'te
    /// `activeRoute` olarak kalmışlarsa açılış onları geri yüklemez.
    static let retired: Set<ContentRouteID> = [ContentRouteID("tasks"), ContentRouteID("prompts")]
}

/// Kabuğun orta alanında ne gösterildiği (refactor 5.1).
///
/// `.repo` bir repo tab'ıdır (bugünkü tek durum); `.content` repo'dan bağımsız
/// bir görünümdür (All Terminals, Remote…); `.none` hiçbir tab açık değil demektir.
/// `activeTab: String?` bu tipin `.repo` projeksiyonudur — adaptör
/// `WorkspaceStore` facade'ında yaşar.
public enum WorkspaceRoute: Hashable, Sendable {
    case repo(String)
    case content(ContentRouteID)
    case none

    /// `.repo` projeksiyonu — `onActiveRepoChanged` ve `activeTab` persist'i
    /// bunun üzerinden akar (repo-dışı route → `nil`).
    public var repoPath: String? {
        guard case .repo(let path) = self else { return nil }
        return path
    }

    public var contentRouteID: ContentRouteID? {
        guard case .content(let id) = self else { return nil }
        return id
    }

    public var isRepo: Bool { repoPath != nil }

    /// Route bir terminal yüzeyi mi, öyleyse hangi terminalleri kapsıyor
    /// (karar 103). Yüzey geçişi (foreground/background, view attach) ve
    /// terminal kontrolleri (grid, Edit, klavye) bu projeksiyondan okur;
    /// `.content` route'larından All Terminals ve Custom View'lar (karar 135)
    /// yüzeydir.
    public var terminalScope: TerminalScope? {
        switch self {
        case .repo(let path): .repo(path)
        case .content(let id):
            if id == .allTerminals { .all } else { id.customViewID.map(TerminalScope.custom) }
        case .none: nil
        }
    }

    /// Legacy adaptör: `String?` → route (nil = `.none`).
    public init(repoPath: String?) {
        self = repoPath.map(WorkspaceRoute.repo) ?? .none
    }
}
