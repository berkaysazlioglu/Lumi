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
// - Sekme içi gruplar `SettingsSection` (büyük harfli başlık + ikon).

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

/// Sekme içi grup. Alt boşluğu sonraki grubu ayırır.
struct SettingsSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title, icon: icon)
                .padding(.bottom, Theme.Spacing.lg)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.bottom, Theme.Spacing.xxxl)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LumiToggleRow(title: title, hint: hint, isOn: $isOn, trailing: detail)
            if !isLast { SettingsFieldSeparator() }
        }
        .padding(.bottom, isLast ? 0 : Theme.Spacing.xxl)
    }
}

/// Alanlar arası ince ayraç — `LumiField`'ın çizdiğiyle aynı.
struct SettingsFieldSeparator: View {
    private static let opacity = 0.3

    var body: some View {
        Rectangle()
            .fill(Theme.border.opacity(Self.opacity))
            .frame(height: Theme.Stroke.hairline)
            .padding(.top, Theme.Spacing.xxl)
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
        disabled(!isEnabled).opacity(isEnabled ? 1 : SettingsDisabledStyle.opacity)
    }
}

private enum SettingsDisabledStyle {
    static let opacity = 0.5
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
