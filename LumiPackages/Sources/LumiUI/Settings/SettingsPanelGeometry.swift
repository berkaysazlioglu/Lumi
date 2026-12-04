import CoreGraphics

/// Settings modalının ölçüleri (karar 183, karar 187).
///
/// Yükseklik pencereden türer: panel pencerenin üstünden ve altından `inset`
/// kadar içeride durur, pencere boyutlandıkça ve zoom değiştikçe onu izler.
/// Sabit 860×720 minimum 1000×600 pencereden taşıp altı kesiliyordu.
///
/// Genişlik ise içerikle sınırlıdır (karar 187): panel en fazla navigasyon +
/// içerik sütunu kadar genişler (`maxPanelWidth`). Karar 183'te panel
/// pencereyle birlikte yatayda da büyüyordu; geniş pencerede ortalanmış
/// sütunun iki yanında boş şeritler kalıyordu. Dar pencerede yine her
/// kenardan `inset` kadar içeride durur.
enum SettingsPanelGeometry {
    /// Panelle pencere kenarı arasındaki en küçük boşluk (her kenarda).
    static var inset: CGFloat { Theme.scaled(48) }
    /// Sol navigasyon sütunu — grup başlıkları ve en uzun sekme adı
    /// ("Notifications") tek satıra sığar.
    static var navigationWidth: CGFloat { Theme.scaled(220) }
    /// İçerik sütununun (yatay dolgu hariç) en geniş hâli — kartlar bu
    /// genişlikte durur (Orca `max-w-4xl`).
    static var contentMaxWidth: CGFloat { Theme.scaled(800) }
    /// İçerik sütununun yatay dolgusu (her yanda).
    static var contentPadding: CGFloat { Theme.Spacing.xxxl }

    /// Panelin en geniş hâli: navigasyon + ayraç + dolgulu içerik sütunu.
    static var maxPanelWidth: CGFloat {
        navigationWidth + Theme.Stroke.hairline + contentMaxWidth + contentPadding * 2
    }

    /// Kapsayıcıdan (pencere) `inset` kadar küçük, genişliği `maxWidth`'te
    /// duran panel boyutu. Panel hiçbir zaman kapsayıcıdan büyük olmaz ve
    /// negatife düşmez.
    static func panelSize(in container: CGSize, inset: CGFloat, maxWidth: CGFloat) -> CGSize {
        CGSize(
            width: min(max(container.width - inset * 2, 0), maxWidth),
            height: max(container.height - inset * 2, 0)
        )
    }
}
