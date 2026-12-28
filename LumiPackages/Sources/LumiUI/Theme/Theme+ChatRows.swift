import LumiKit
import SwiftUI

/// Sohbet satırlarının ölçüleri ve hareketleri (karar 214). Kaynak Orca'nın
/// yerleşimi: 4pt'lik adım, 14pt simge, 24–28pt satır.
public extension Theme.Chat {
    // MARK: Satır

    /// Satır başı simgesinin ve chevron'un yuvası.
    static var iconSlot: CGFloat { Theme.scaled(14) }
    static var rowHeight: CGFloat { Theme.scaled(24) }
    static var lineRowHeight: CGFloat { Theme.scaled(26) }
    static var eventRowHeight: CGFloat { Theme.scaled(28) }
    static var rowRadius: CGFloat { Theme.scaled(8) }
    /// Kod, çıktı, fark ve kart köşesi.
    static var boxRadius: CGFloat { Theme.scaled(10) }
    /// Simge + boşluk: açılan metin satırın sözcükleriyle hizalanır.
    static var textIndent: CGFloat { iconSlot + Theme.Spacing.sm }
    static var iconButtonSide: CGFloat { Theme.scaled(24) }
    static var actionRowHeight: CGFloat { Theme.scaled(20) }
    /// Cevabın eylemleri metnin 14pt altında durur; ilk simge metin kenarına
    /// hizalansın diye satır bu kadar sola taşar.
    static var actionRowTop: CGFloat { Theme.scaled(14) }
    static var actionRowInset: CGFloat { Theme.scaled(5) }

    // MARK: Balon

    static var bubblePaddingX: CGFloat { Theme.scaled(14) }
    static var bubblePaddingY: CGFloat { Theme.scaled(10) }
    /// Uzun mesajın katlı boyu ve altındaki solma payı.
    static var bubbleFoldHeight: CGFloat { Theme.scaled(176) }
    static var bubbleFoldFade: CGFloat { Theme.scaled(28) }

    // MARK: Açılan içerik

    static var codeHeaderHeight: CGFloat { Theme.scaled(30) }
    static var outputMaxHeight: CGFloat { Theme.scaled(256) }
    static var diffMaxHeight: CGFloat { Theme.scaled(288) }
    static var reasoningMaxHeight: CGFloat { Theme.scaled(320) }
    static var detailClampHeight: CGFloat { Theme.scaled(86) }
    static var detailClampFade: CGFloat { Theme.scaled(44) }
    static let outputCharacterLimit = 4_000
    static let webHitLimit = 5
    static let changedFilesLimit = 5

    // MARK: Görsel

    /// Mesajdaki küçük resim karosu.
    static var imageTileSide: CGFloat { Theme.scaled(80) }
    /// Ajanın baktığı görseller.
    static var toolImageHeight: CGFloat { Theme.scaled(160) }
    static var toolImageWidth: CGFloat { Theme.scaled(224) }

    // MARK: Hareket

    static let disclosureOpen = Animation.easeOut(duration: Theme.Motion.standard)
    /// Turun katlanması: satırlar yeni yerine kayar.
    static let turnFold = Animation.timingCurve(0.5, 0, 0.25, 1, duration: 0.34)
    /// Canlı satırın nabzının en soluk anı.
    static let livePulseFloor = 0.5

    /// Ölçeklenmiş satır boşluğu (`TerminalChatRhythm`).
    static func gap(_ points: CGFloat) -> CGFloat { points == 0 ? 0 : Theme.scaled(points) }
}

public extension View {
    /// Sohbetin yazı ayarlarını uygular. Token'lar statiktir: ayar değişince
    /// içerik yeni kimlikle baştan kurulur, yoksa eşit satırlar eski puntoda kalırdı.
    func chatAppearance(_ preferences: TerminalChatPreferences) -> some View {
        modifier(ChatAppearanceModifier(appearance: Theme.Chat.Appearance(preferences), preferences: preferences))
    }
}

private struct ChatAppearanceModifier: ViewModifier {
    let appearance: Theme.Chat.Appearance
    let preferences: TerminalChatPreferences

    func body(content: Content) -> some View {
        Theme.Chat.apply(preferences)
        return content.id(appearance)
    }
}
