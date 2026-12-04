import CoreGraphics

/// Kabuğun geometri sabitleri (Faz 6.4).
///
/// Top bar ölçüleri LumiApp ile PAYLAŞILIR (`TrafficLightLayout` titlebar
/// container'ı `TopBarMetrics.height`'a büyütür — karar 27/30), bu yüzden
/// header view'ının içinde değil, kabuğun ortak metrik dosyasında dururlar.
public enum TopBarMetrics {
    /// İnce bar (karar 30).
    public static var height: CGFloat { Theme.scaled(36) }
    /// Traffic light kümesi AppKit'in yerel butonlarıdır ve arayüz zoom'uyla
    /// (karar 61) ölçeklenmez; yerleşim ölçüleri de bu yüzden ölçeklenmez
    /// (`native` öneki `DesignTokenLintTests`'in bilinçli istisnasıdır).
    /// Ölçekleniyor olsalardı %90 zoom'da içerik payı (72) butonların sağ
    /// kenarına (70) dayanırdı — karar 186.
    ///
    /// İlk butonun sol kenarı (Orca `TRAFFIC_LIGHT_X`).
    public static let nativeTrafficLightLeading: CGFloat = 16
    /// Butonlar arası adım (karar 30).
    public static let nativeTrafficLightStride: CGFloat = 20
    /// Standart pencere butonunun genişliği (macOS 14–26).
    public static let nativeTrafficLightWidth: CGFloat = 14
    /// Kümenin sağ kenarı: 16 + 2×20 + 14 = 70.
    public static var trafficLightTrailing: CGFloat {
        nativeTrafficLightLeading + 2 * nativeTrafficLightStride + nativeTrafficLightWidth
    }
    /// Son traffic light ile logo arasındaki boşluk — Lumi'nin kendi ölçüsü,
    /// zoom'la ölçeklenir (karar 186).
    public static var trafficLightContentGap: CGFloat { Theme.scaled(16) }
    /// İçeriğin başladığı x: kümenin sağ kenarı + boşluk.
    public static var contentLeading: CGFloat { trafficLightTrailing + trafficLightContentGap }
    /// Bar içi kontrol yüksekliği (ikon buton, chip, usage, grid).
    public static var controlHeight: CGFloat { Theme.scaled(26) }
    /// Bar'ın sağ kenar payı.
    public static var trailingPadding: CGFloat { Theme.scaled(10) }
    /// Sol grup ile üretim bölgesi arasındaki en küçük boşluk.
    public static var regionGap: CGFloat { Theme.scaled(8) }

    /// Karar 55: bar, panellerle hizalı üç parçadır — sol parça sol panel,
    /// sağ parça sağ panel genişliğinde, orta parça kalan alan. Bölge
    /// genişlikleri bar'ın KENDİ dolgularını düşer ki sınır tam panel kenarına
    /// otursun. Yuva gizliyse `nil` döner: hizalanacak bir panel yokken bölge
    /// doğal genişliğinde kalır ve orta alan boşa daralmaz.
    public static func leadingRegionWidth(leftPanelWidth: CGFloat?) -> CGFloat? {
        leftPanelWidth.map { max(0, $0 - contentLeading) }
    }

    public static func trailingRegionWidth(rightPanelWidth: CGFloat?) -> CGFloat? {
        rightPanelWidth.map { max(0, $0 - trailingPadding) }
    }
}

/// Panel yuvalarının genişlik default'u burada **tekrarlanmaz**: tek kaynak
/// LumiKit'teki `PanelLayout.defaultWidth`'tir (280) ve çizim tarafı ona
/// `LayoutStore.width(for:)` → `PanelLayout.width(for:)` zinciriyle ulaşır
/// (`PanelHostView`). UI'da ikinci bir 280 literali yoktur; olsaydı persist
/// edilen yerleşimle sessizce ayrışabilirdi.
