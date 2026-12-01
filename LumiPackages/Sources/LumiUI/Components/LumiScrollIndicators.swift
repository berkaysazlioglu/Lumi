import AppKit
import SwiftUI

/// Lumi'nin kaydırma göstergesi kuralı (karar 169).
///
/// Fare bağlıyken macOS kaydırılabilir her görünüme kalın, izli ("legacy")
/// bir scrollbar çizer; koyu arayüzde uygulamaya ait durmuyordu (sol panel,
/// Settings, listeler). SwiftUI görünümlerinde gösterge hiç çizilmez —
/// `.never`, `.hidden`'ın aksine fare bağlıyken de geçerlidir; kaydırma
/// tekerlek / trackpad ile sürer. Uzun metin görünümlerinde (AppKit
/// `NSScrollView`: dosya görüntüleyici, kod editörü, chat yazma alanı)
/// ince, kendiliğinden gizlenen overlay stil zorlanır.
extension View {
    /// Her SwiftUI barındırma kökünde BİR kez uygulanır (`RootView`,
    /// `DropdownPanel`); `.popover` içerikleri ortamı devralır. Alt
    /// görünümler `.scrollIndicators(...)` ile bunu ezmez
    /// (`ScrollIndicatorLintTests`).
    func lumiScrollIndicators() -> some View {
        scrollIndicators(.never)
    }
}

extension NSScrollView {
    /// İnce overlay gösterge, koyu zeminde açık tutamaç. AppKit sistem tercihi
    /// değişince (fare takılınca) stili sıfırlar: kendi alt sınıfımız
    /// (`LumiScrollView`) bunu engeller, `scrollableTextView()` gibi hazır
    /// görünümlerde çağıran `updateNSView`'da yeniden uygular.
    func applyLumiScrollerStyle() {
        if scrollerStyle != .overlay { scrollerStyle = .overlay }
        if scrollerKnobStyle != .light { scrollerKnobStyle = .light }
        autohidesScrollers = true
    }
}

/// Göstergesi her zaman ince overlay olan kaydırma görünümü (karar 169).
class LumiScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        applyLumiScrollerStyle()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        applyLumiScrollerStyle()
    }

    /// AppKit tercih değişiminde stili yeniden yazar; burada yine overlay kalır.
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }
}
