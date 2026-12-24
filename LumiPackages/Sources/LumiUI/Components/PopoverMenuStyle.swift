import SwiftUI

/// `PopoverMenu`'nün görünümü (karar 212). Menü açıldığı yüzeyin dilini konuşur: Lumi
/// kabuğunda lacivert zemin, chat görünümünde Claude app'in nötr koyu menüsü.
/// Yüzey stili bir kez ortama yazar (`\.popoverMenuStyle`); popover içeriği ve
/// alt menüler açan görünümün ortamını devraldığı için çağrı yerleri değişmez.
struct PopoverMenuStyle {
    let background: Color
    let rowHover: Color
    let text: Color
    let mutedText: Color
    let destructive: Color
    let divider: Color
    let rowFont: Font
    let noteFont: Font
    let sectionFont: Font
    let sectionTracking: CGFloat
    /// Bölüm başlığı büyük harfle mi yazılır (Lumi panel başlıklarının dili).
    let uppercasesSections: Bool
    let rowHeight: CGFloat
    let rowRadius: CGFloat

    // Hesaplanan özellikler: ölçüler ve yazılar arayüz ölçeğiyle değişir (karar 61).

    static var lumi: PopoverMenuStyle {
        PopoverMenuStyle(
            background: Theme.bgElevated,
            rowHover: Theme.bgDeep,
            text: Theme.textPrimary,
            mutedText: Theme.textMuted,
            destructive: Theme.error,
            divider: Theme.border,
            rowFont: Theme.Typography.ui(.body),
            noteFont: Theme.Typography.labelMono,
            sectionFont: Theme.Typography.ui(.caption, weight: .semibold),
            sectionTracking: Theme.Typography.sectionTracking,
            uppercasesSections: true,
            rowHeight: Theme.Row.compact + Theme.Spacing.xs,
            rowRadius: Theme.Radius.sm
        )
    }

    static var chat: PopoverMenuStyle {
        PopoverMenuStyle(
            background: Theme.Chat.composer,
            rowHover: Theme.Chat.menuHover,
            text: Theme.Chat.textPrimary,
            mutedText: Theme.Chat.textMuted,
            destructive: Theme.Chat.error,
            divider: Theme.Chat.composerBorder,
            rowFont: Theme.Chat.meta,
            noteFont: Theme.Chat.caption,
            sectionFont: Theme.Chat.caption,
            sectionTracking: 0,
            uppercasesSections: false,
            rowHeight: Theme.Row.control,
            rowRadius: Theme.Radius.md
        )
    }
}

private struct PopoverMenuStyleKey: EnvironmentKey {
    static var defaultValue: PopoverMenuStyle { .lumi }
}

extension EnvironmentValues {
    var popoverMenuStyle: PopoverMenuStyle {
        get { self[PopoverMenuStyleKey.self] }
        set { self[PopoverMenuStyleKey.self] = newValue }
    }
}
