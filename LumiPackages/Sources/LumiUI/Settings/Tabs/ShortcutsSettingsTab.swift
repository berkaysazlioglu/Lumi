import LumiKit
import SwiftUI

/// Kısayol referansı (tek kaynak: `AppCommands`) + indeksli kısayolların
/// ⌘/⌃ ekseni (karar 62). Tablonun geri kalanı salt-okunurdur.
struct ShortcutsSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .shortcuts

    @Shell private var shell

    init() {}

    private var style: IndexShortcutStyle { shell.settings.current.indexShortcutStyle }

    var body: some View {
        SettingsPage(
            tab: Self.tab,
            description: "Keyboard shortcuts. Read-only except the index shortcuts below."
        ) {
            SettingsSection {
                LumiField(
                    title: "Index Shortcuts",
                    hint: "Which modifier switches projects (in Projects order) and which focuses "
                        + "the active checkout's terminals (1–9)",
                    isLast: true
                ) {
                    LumiSegmented(
                        options: IndexShortcutStyle.allCases.map {
                            .init(value: $0, label: $0.displayLabel)
                        },
                        selection: Binding(
                            get: { style },
                            set: { shell.settings.setIndexShortcutStyle($0) }
                        )
                    )
                }
            }
            // Karar 187: tablo da öteki alanlar gibi kartın içinde; satır
            // araları alan ayracıyla aynı ince çizgi.
            SettingsSection(title: "Reference", icon: "keyboard") {
                let references = ShortcutReference.list(style: style)
                ForEach(Array(references.enumerated()), id: \.element.id) { index, reference in
                    if index > 0 { SettingsRowDivider() }
                    row(reference)
                }
            }
        }
    }

    private func row(_ reference: ShortcutReference) -> some View {
        HStack(spacing: Theme.Spacing.xl) {
            Text(reference.action)
                .font(Theme.Typography.mono(.base, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(Array(reference.combos.enumerated()), id: \.offset) { index, combo in
                    if index > 0 {
                        Text("–")
                            .font(Theme.Typography.labelMono)
                            .foregroundStyle(Theme.textMuted)
                    }
                    HStack(spacing: Theme.Spacing.xxs) {
                        ForEach(Array(combo.enumerated()), id: \.offset) { _, key in
                            Keycap(key: key)
                        }
                    }
                }
            }
        }
        .padding(.vertical, Theme.Spacing.md)
        .frame(maxWidth: .infinity)
        // VoiceOver satırı tek öğe okur: eylem + tuşlar.
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("Shortcuts") {
    SettingsTabPreview(.shortcuts)
}
#endif
