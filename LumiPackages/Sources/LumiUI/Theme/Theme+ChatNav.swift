import AppKit
import SwiftUI

/// Sohbette gezinme ölçüleri (karar 214): sütun payları, dibe dön düğmesi,
/// "NEW" çizgisi, mesaj rayı, arama çubuğu ve alt ajan görünümü.
public extension Theme.Chat {
    // MARK: Sütun

    static var columnTop: CGFloat { Theme.scaled(40) }
    static var columnBottom: CGFloat { Theme.scaled(32) }
    static var gutter: CGFloat { Theme.scaled(16) }
    static var narrowGutter: CGFloat { Theme.scaled(12) }
    /// Bu genişliğin altında yan paylar daralır.
    static var narrowWidth: CGFloat { Theme.scaled(640) }
    /// Kompozitörün üstünde metnin zemine karıştığı pay.
    static var fadeHeight: CGFloat { Theme.scaled(32) }
    /// Solma, sağdaki kaydırma çubuğunun yolunu örtmez.
    static var scrollerLane: CGFloat { Theme.scaled(14) }

    static func gutter(width: CGFloat) -> CGFloat { width < narrowWidth ? narrowGutter : gutter }

    /// "NEW" çizgisi ile altındaki satır arası.
    static var newMarkerGap: CGFloat { Theme.scaled(14) }

    // MARK: Dibe dön

    static var jumpSide: CGFloat { Theme.scaled(32) }
    static var jumpInset: CGFloat { Theme.scaled(12) }
    static var jumpRise: CGFloat { Theme.scaled(4) }
    static let floatingBorder = Color.white.opacity(0.18)
    static let floatingShadowOpacity = 0.18

    // MARK: Ray

    /// Ray yalnız bu genişlikten sonra çizilir ve sağda bu kadar yer ister.
    static var railMinimumWidth: CGFloat { Theme.scaled(512) }
    static var railReserve: CGFloat { Theme.scaled(36) }
    static var railInset: CGFloat { Theme.scaled(10) }
    static var railWidth: CGFloat { Theme.scaled(24) }
    static var railPitch: CGFloat { Theme.scaled(11) }
    static var railTickHeight: CGFloat { Theme.scaled(2) }
    static var railTickWidth: CGFloat { Theme.scaled(8) }
    static var railActiveTickWidth: CGFloat { Theme.scaled(10) }
    static var railHoverTickWidth: CGFloat { Theme.scaled(16) }
    static var railHoverActiveTickWidth: CGFloat { Theme.scaled(20) }
    static let railTickOpacity = 0.18
    static let railActiveTickOpacity = 0.3
    static let railHoverTickOpacity = 0.7
    static var railPreviewWidth: CGFloat { Theme.scaled(390) }
    static var railPreviewMinimumWidth: CGFloat { Theme.scaled(240) }
    /// Önizlemenin görünen kenarı pencerenin kenarından bu kadar içeride.
    static var railPreviewInset: CGFloat { Theme.scaled(44) }
    static let railRowHover = Color(hex: 0x303030)
    static let railText = Color(hex: 0xF0F0F0)
    static let flash = Color(hex: 0x4493F8)
    static var flashWidth: CGFloat { Theme.scaled(2) }

    // MARK: Arama ve seçim

    static var findBarWidth: CGFloat { Theme.scaled(340) }
    static var floatingRadius: CGFloat { Theme.scaled(10) }
    static var menuRadius: CGFloat { Theme.scaled(12) }
    static var controlSide: CGFloat { Theme.scaled(24) }
    static var selectionOffset: CGFloat { Theme.scaled(6) }

    // MARK: Boş durum

    static var emptyCircle: CGFloat { Theme.scaled(48) }
    static var emptyTextWidth: CGFloat { Theme.scaled(384) }

    // MARK: Alt ajan

    static var subagentHeader: CGFloat { Theme.scaled(40) }
    static var subagentMenuWidth: CGFloat { Theme.scaled(320) }
    static var subagentMenuHeight: CGFloat { Theme.scaled(360) }
}

public extension Theme.Chat.NS {
    /// Sohbette seçili metin.
    static let selection = NSColor(Color(hex: 0x284770))
    static let selectedText = NSColor(Color(hex: 0xF0F0F0))
}

public extension Theme.Motion {
    /// Ray önizlemesi: niyet beklemesi ve imleç çıkınca kapanma payı.
    static let railOpenDelay: Duration = .milliseconds(350)
    static let railCloseDelay: Duration = .milliseconds(120)
    /// Kaydırma durduktan sonra rayın etkin çentiği.
    static let railSettle: TimeInterval = 0.12
    /// Mesaja gidince balonun parlaması: tutulur, sonra söner.
    static let flashHold: Duration = .milliseconds(600)
    static let flashFade: TimeInterval = 0.9
    /// Çift tıkla seçimde menü: üçüncü tık yutulmasın.
    static let selectionMultiClickDelay: Duration = .milliseconds(500)
    /// Bundan kısa süren yüklemede gösterge çizilmez.
    static let loadingDelay: Duration = .milliseconds(250)
}
