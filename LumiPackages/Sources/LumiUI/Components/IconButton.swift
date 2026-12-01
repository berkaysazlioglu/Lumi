import SwiftUI

/// İkonu-tek buton — modülün TEK ikon butonu (Faz 7.2 / 7.6).
///
/// `label` **zorunludur** ve doğrudan `accessibilityLabel`'a bağlanır: ikonun
/// kendisi VoiceOver için anlamsız olduğundan, etiketsiz bir ikon butonu
/// kurmak API düzeyinde mümkün değildir (etiketin boş olmadığı
/// `IconButtonLabel` + `IconButtonLabelTests` ile doğrulanır). Aynı metin
/// `.help()` ipucu olarak da kullanılır.
///
/// Hover, basılı ve pasif durumları `HoverButtonStyle`'dan gelir — çağrı
/// yerlerinde `@State private var isHovering` kopyası kalmaz. Pasif buton
/// (`.disabled`) soluklaşır ve hover'da aydınlanmaz; önceden pasif bir ikon
/// butonu etkinden ayırt edilemiyordu.
struct IconButton: View {
    /// Butonun anlamı: renk ailesini seçer.
    enum Role {
        /// Sessiz ikon; hover'da aydınlanır.
        case standard
        /// Yıkıcı eylem (kapat/sil); hover'da kırmızıya döner.
        case destructive
        /// Açık/kapalı durumu olan toggle; aktifken accent.
        case toggle
    }

    let systemName: String
    /// Erişilebilirlik etiketi — boş olamaz.
    let label: String
    var size: Theme.Typography.Size = .label
    var weight: Font.Weight = .bold
    /// Kare tıklama alanının kenarı; `nil` ise ikon kendi boyutunda kalır.
    /// Varsayılan ölçekle büyür (karar 61) — literal 20 %200'de glyph'i
    /// kırpıyor, hover zemini ikonun altında küçük kalıyordu.
    var side: CGFloat? = IconButton.defaultSide
    var cornerRadius: CGFloat = Theme.Radius.sm
    var role: Role = .standard
    /// `.toggle` rolünde açık/kapalı durumu.
    var isActive = false
    /// Bazı satır içi butonlarda (toast kapatma) zemin istenmez.
    var showsHoverBackground = true
    let action: () -> Void

    /// %100'de 20pt'lik kare tıklama alanı.
    static var defaultSide: CGFloat { Theme.scaled(20) }
    private static let destructiveHoverOpacity = 0.2

    /// Karar 120: renk atanmış projenin kart header'ı bu tonu ortamdan verir;
    /// `nil` = Lumi'nin mor-gri tonları. Yıkıcı hover kırmızısı korunur.
    @Environment(\.iconButtonTint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let palette = palette
        Button(action: action) {
            Image(systemName: systemName)
                .font(Theme.Typography.ui(size, weight: weight))
                .frame(width: side, height: side)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: palette.foreground,
            hoverForeground: palette.hoverForeground,
            background: showsHoverBackground ? palette.background : .clear,
            hoverBackground: showsHoverBackground ? palette.hoverBackground : .clear,
            cornerRadius: cornerRadius
        ))
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .accessibilityLabel(IconButtonLabel.resolve(label))
        .accessibilityAddTraits(role == .toggle && isActive ? .isSelected : [])
        .help(IconButtonLabel.resolve(label))
    }

    /// Rol + ton → dört renk (dinlenme/hover × ön plan/zemin).
    private var palette: (foreground: Color, hoverForeground: Color, background: Color, hoverBackground: Color) {
        let hoverForeground = tint?.hover ?? Theme.textPrimary
        let hoverBackground = tint?.hoverBackground ?? Theme.bgElevated
        switch role {
        case .standard:
            return (tint?.rest ?? Theme.textMuted, hoverForeground, .clear, hoverBackground)
        case .destructive:
            return (tint?.rest ?? Theme.textMuted, Theme.error, .clear, Theme.error.opacity(Self.destructiveHoverOpacity))
        case .toggle where isActive:
            let active = tint?.hover ?? Theme.accentPrimary
            return (active, active, hoverBackground, hoverBackground)
        case .toggle:
            return (tint?.rest ?? Theme.textSecondary, hoverForeground, .clear, hoverBackground)
        }
    }
}

/// `IconButton.label`'ın boş olamayacağı kuralının saf hâli.
///
/// Kural view'ın içinde bir `precondition` olarak yaşasaydı yalnız çalışma
/// zamanında patlardı; burada saf bir fonksiyon olduğu için test edilebilir ve
/// `IconButtonAccessibilityTests` tüm çağrı yerlerini kaynak üzerinden tarar.
enum IconButtonLabel {
    /// Boşluk-dışı en az bir karakter içeriyor mu?
    static func isValid(_ raw: String) -> Bool {
        !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Geçerli etiketi kırpılmış hâliyle döndürür; geçersizse görünür bir
    /// yer tutucuya düşer (sessizce etiketsiz kalmaktansa fark edilsin).
    static func resolve(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unlabeled button" : trimmed
    }
}

#if DEBUG
#Preview("IconButton") {
    HStack(spacing: Theme.Spacing.lg) {
        IconButton(systemName: "xmark", label: "Close", side: 28, cornerRadius: Theme.Radius.md) {}
        IconButton(systemName: "magnifyingglass", label: "Filter files", weight: .semibold) {}
        IconButton(systemName: "xmark", label: "Close terminal", size: .caption, role: .destructive) {}
        IconButton(
            systemName: "gearshape",
            label: "Settings",
            size: .body,
            weight: .regular,
            side: 26,
            cornerRadius: Theme.Radius.md,
            role: .toggle,
            isActive: true
        ) {}
    }
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
