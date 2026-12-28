import AppKit

/// Chat örtüsünün "bu karta basıldı" algılayıcısı.
///
/// Terminal kartında seçim AppKit'ten akar: tık terminalin `NSView`'ına düşer,
/// monitör onu tanır. Chat örtüsü SwiftUI'dır ve terminali kaplar; içindeki
/// yüzeylerin çoğu (mesaj kutusu, seçilebilir metin, alanlar, tutamaçlar) fareyi
/// kendi AppKit görünümünde tüketir — üstlerine konan bir SwiftUI jesti onları
/// hiç görmez. Sensör örtünün EN ÜSTÜNE konur ve olaylara kördür: `hitTest`
/// yalnız monitörün yoklaması sürerken kendini döndürür. Böylece basış hangi alt
/// yüzeye düşerse düşsün kartın kimliği bulunur, tık da asıl hedefine ulaşır.
///
/// LumiKit'te yaşar ki LumiUI (yerleştiren) ve LumiTerminal (yoklayan) birbirini
/// import etmeden aynı tipi görsün — design/00 §2.
public final class TerminalPressSensorView: NSView {
    public var terminalID: TerminalID?

    /// Yalnız `terminalID(at:in:)` sürerken açık.
    private static var isProbing = false

    override public func hitTest(_ point: NSPoint) -> NSView? {
        Self.isProbing ? super.hitTest(point) : nil
    }

    /// Pencere koordinatındaki noktada en üstte duran sensörün terminali.
    /// Sensörün üstünde başka bir şey (Settings, dosya görüntüleyici, panel)
    /// duruyorsa hit-test onu döndürür ve kart bulunmaz — örtüler için ayrı bir
    /// kapı tutulmaz (`TerminalEventMonitor.terminalView(at:in:)` ile aynı ilke).
    public static func terminalID(at locationInWindow: NSPoint, in window: NSWindow) -> TerminalID? {
        isProbing = true
        defer { isProbing = false }
        var candidate = window.contentView?.hitTest(locationInWindow)
        while let view = candidate {
            if let sensor = view as? TerminalPressSensorView { return sensor.terminalID }
            candidate = view.superview
        }
        return nil
    }
}
