import AppKit
import CoreText
import SwiftUI

/// Settings ▸ Terminal ▸ Font Family satırlarının önizleme yüzü: ailenin
/// kendisi, menü satırının puntosunda (zoom'u izler, karar 61). Aile,
/// terminalinkiyle aynı yoldan çözülür (`LumiFonts.mono(family:)`) — boş aile
/// gömülü JetBrains Mono'dur.
///
/// Sekme her config değişiminde yeniden çizilir; aile başına yüz bir kez
/// çözülür (anahtar aile + punto, ölçek değişince yeni giriş).
@MainActor
enum TerminalFontPreview {
    private static var cache: [String: Font] = [:]

    static func font(family: String) -> Font {
        let size = Theme.Typography.Size.body.scaledPoints
        let key = "\(family)|\(size)"
        if let cached = cache[key] { return cached }
        let font = Font(LumiFonts.mono(family: family, size: size) as CTFont)
        cache[key] = font
        return font
    }
}
