import SwiftUI

// Settings sekmelerinin ortak düzeni. Önceden her sekme kendi ritmini
// kuruyordu: bir kısmı `spacing: 0` + ayraçlı `LumiField`, bir kısmı
// `spacing: xxl` + ayraçsız `LumiToggleRow`; aynı tür ayar (bool) bir sekmede
// ipucunun altında, ötekinde sağda anahtardı ve iki alanın arası sekmeden
// sekmeye değişiyordu. Kural artık tek:
//
// - Sekme kökü `SettingsPage`: başlık sekmenin kendi adıdır (navigasyonla
//   aynı), altında açıklama; kök ek boşluk eklemez.
// - Bool ayar `SettingsToggleField` (anahtar sağda), diğer her şey `LumiField`
//   (kontrol ipucunun altında). İkisi de aynı alt boşluğu ve ayracı taşır;
//   bölümün son alanı `isLast`.
// - Sekme içi gruplar `SettingsSection` (büyük harfli başlık + ikon). Bölümün
//   alanları bir kartın (`SettingsCard`) içinde durur — karar 187: ortalanmış
//   sütunda zeminsiz dizilen alanlar "havada" duruyordu (Orca'nın bölüm
//   gövdesi de yumuşak bir kart). Başlıksız `SettingsSection` yalnız karttır;
//   sekmenin gruba girmeyen alanları da böyle kartlanır.

/// Sekme kökü: başlık + açıklama + alanlar.
struct SettingsPage<Content: View>: View {
    let tab: SettingsTab
    let description: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LumiSectionTitle(title: tab.title, description: description)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Sekme içi grup: başlık (varsa) + alanları taşıyan kart. Alt boşluğu
/// sonraki grubu ayırır.
struct SettingsSection<Content: View>: View {
    let title: String?
    let icon: String?
    @ViewBuilder let content: () -> Content

    /// `title` verilmezse bölüm yalnız karttır (gruba girmeyen alanlar).
    init(title: String? = nil, icon: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                SectionHeader(title: title, icon: icon)
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.bottom, Theme.Spacing.md)
                    .accessibilityAddTraits(.isHeader)
            }
            SettingsCard(content: content)
        }
        .padding(.bottom, Theme.Spacing.xxl)
    }
}

/// Settings alanlarının kabı (karar 187): panelden bir ton açık, ince
/// kenarlıklı yuvarlak zemin (Orca `rounded-xl border bg-card/50`). İçindeki
/// alanlar daha sık dizilir (`formFieldSpacing`).
struct SettingsCard<Content: View>: View {
    /// Kart zemini: panelin (`bgSurface`) bir ton üstü.
    static var fill: Color { Theme.bgElevated.opacity(0.6) }
    static var stroke: Color { Theme.border.opacity(0.7) }

    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, Theme.Spacing.xxl)
            .padding(.vertical, Theme.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Kırpma yok: kartın içindeki kontrollerin hale/odak çizgileri kesilmesin.
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.lg).fill(Self.fill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.lg)
                    .stroke(Self.stroke, lineWidth: Theme.Stroke.hairline)
            }
            .environment(\.formFieldSpacing, Theme.Spacing.xl)
    }
}

/// Bool ayarın tek kalıbı: solda başlık + ipucu, sağda anahtar; açıkken
/// altında ek kontrol (ör. aralık seçici). Boşluk ve ayraç `LumiField` ile
/// aynıdır, iki tür alan aynı sütunda yan yana durabilir.
struct SettingsToggleField<Detail: View>: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool
    var isLast = false
    @ViewBuilder var detail: () -> Detail

    init(
        _ title: String,
        hint: String,
        isOn: Binding<Bool>,
        isLast: Bool = false,
        @ViewBuilder detail: @escaping () -> Detail = { EmptyView() }
    ) {
        self.title = title
        self.hint = hint
        self._isOn = isOn
        self.isLast = isLast
        self.detail = detail
    }

    @Environment(\.formFieldSpacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LumiToggleRow(title: title, hint: hint, isOn: $isOn, trailing: detail)
            if !isLast { SettingsFieldSeparator() }
        }
        .padding(.bottom, isLast ? 0 : spacing)
    }
}

/// Alanlar arası ince ayraç — `LumiField`'ın çizdiğiyle aynı.
struct SettingsFieldSeparator: View {
    @Environment(\.formFieldSpacing) private var spacing

    var body: some View {
        SettingsRowDivider().padding(.top, spacing)
    }
}

/// Kart içindeki satırlar arası ince çizgi, boşluksuz (ör. kısayol tablosu);
/// alan ayracı da bunu çizer.
struct SettingsRowDivider: View {
    private static let opacity = 0.3

    var body: some View {
        Rectangle()
            .fill(Theme.border.opacity(Self.opacity))
            .frame(height: Theme.Stroke.hairline)
            .accessibilityHidden(true)
    }
}

/// Bir alanın altındaki durum satırı: ikon + metin (kurulu / son çalışma /
/// hata). Sekmeler aynı görünümü kendi kopyalarıyla çiziyordu.
struct SettingsStatusLine: View {
    let icon: String
    let tint: Color
    let text: String

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(Theme.Typography.label)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                // Kesilen uzun metin (hata ayrıntısı, yol) üstüne gelince tam okunur.
                .help(text)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Settings butonlarının pasif hâli tek görünümde: `LumiBrowseButton`
    /// kendi pasif stilini çizmiyor, sekmeler kimi yerde soluklaştırıp kimi
    /// yerde soluklaştırmadan kilitliyordu.
    func settingsEnabled(_ isEnabled: Bool) -> some View {
        disabled(!isEnabled).opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
    }
}

#if DEBUG
#Preview("SettingsLayout") {
    SettingsPage(tab: .terminal, description: "Font and cursor.") {
        SettingsSection(title: "Behavior", icon: "gearshape") {
            LumiField(title: "Font Size", hint: "10–24px") {
                Text("13 px").font(Theme.Typography.bodyMono)
            }
            SettingsToggleField("Link Actions", hint: "Click a path to choose.", isOn: .constant(true))
            SettingsToggleField("Hooks", hint: "Install hooks.", isOn: .constant(false), isLast: true)
        }
        SettingsStatusLine(icon: "checkmark.circle", tint: Theme.accentCyan, text: "Configured")
    }
    .padding(Theme.Spacing.xxxl)
    .frame(width: 600)
    .background(Theme.bgSurface)
}
#endif
