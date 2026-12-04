import CoreGraphics

/// Settings modalının ölçüleri (karar 183).
///
/// Panel sabit boyutlu değildir: pencerenin her kenarından `inset` kadar
/// içeride durur, pencere boyutlandıkça ve zoom değiştikçe onu izler (Orca'nın
/// tam sayfa Settings'ine yakın his). Sabit 860×720 iki yönden kötüydü —
/// büyük pencerede sıkışık kalıyordu, minimum 1000×600 pencereden ise taşıp
/// altı kesiliyordu.
///
/// İçerik sütunu ise genişlemez: form satırları `contentMaxWidth`'te durur ve
/// sütun ortalanır (Orca `max-w-4xl mx-auto`). Artan alan yükseklik olarak
/// işe yarar — daha çok satır görünür.
enum SettingsPanelGeometry {
    /// Panelle pencere kenarı arasındaki boşluk (her kenarda).
    static var inset: CGFloat { Theme.scaled(48) }
    /// İçerik sütununun (yatay dolgu hariç) en geniş hâli.
    static var contentMaxWidth: CGFloat { Theme.scaled(960) }

    /// Kapsayıcıdan (pencere) `inset` kadar küçük panel boyutu. Panel hiçbir
    /// zaman kapsayıcıdan büyük olmaz ve negatife düşmez.
    static func panelSize(in container: CGSize, inset: CGFloat) -> CGSize {
        CGSize(
            width: max(container.width - inset * 2, 0),
            height: max(container.height - inset * 2, 0)
        )
    }
}
