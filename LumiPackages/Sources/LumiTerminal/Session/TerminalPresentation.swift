import AppKit
import Foundation
import SwiftTerm

/// Oturumun **görsel** yüzü (Faz 4.1 / SRP): emülatöre besleme, font/caret
/// uygulaması ve yeniden çizim. PTY, akış kontrolü ve durum makinesi burada yok.
///
/// Katman sınırı: view'ın hierarchy'si (superview, layout) bu tipin dışındadır —
/// yeniden yerleşim ihtiyacı `onLayoutInvalidated` ile host'a bildirilir.
@MainActor
final class TerminalPresentation {
    let view: TerminalView

    /// Hücre boyutu değiştiği için ızgaranın kapladığı alan da değişti; host
    /// yeniden yerleşim yapmalı. Varsayılan, host bağlanana kadar geçerli olan
    /// superview fallback'idir (`TerminalViewRegistry`/host bunu ezebilir).
    var onLayoutInvalidated: (() -> Void)?
    /// Son `resumeDisplay`'den beri gizli besleme oldu mu.
    private var hasOffscreenFeed = false

    init(view: TerminalView, scrollbackLines: Int) {
        self.view = view
        view.getTerminal().options.scrollback = scrollbackLines
        onLayoutInvalidated = { [weak view] in
            view?.superview?.needsLayout = true
        }
    }

    /// SwiftTerm `feed` SENKRON parse eder — dönüş "tüketildi" demektir
    /// (design/00 Ek A §A.1-2 ack noktası).
    func feed(_ batch: Data) {
        (view as? DropAwareTerminalView)?.noteBufferChanged()
        view.feed(byteArray: ArraySlice([UInt8](batch)))
    }

    /// Görüntülenmeyen terminalin beslemesi (karar 200): emülatör YALNIZ parse
    /// eder. `TerminalView.feed` her batch'ten sonra kendi display kuyruğunu
    /// kurar — blink taraması, imleç/BiDi yerleşimi, kirli aralık hesabı,
    /// erişilebilirlik bildirimleri — ve bunu view pencerede olmasa da yapar.
    /// Ekran durumu yine tamdır; görünür olunca `resumeDisplay` yakalar.
    ///
    /// SwiftTerm'in `feedPrepare` paritesi: fare raporlaması açıkken akan çıktı
    /// seçimi düşürür (seçim hücre koordinatıdır, içerik altından kayar).
    func feedOffscreen(_ batch: Data) {
        if !hasOffscreenFeed {
            hasOffscreenFeed = true
            if view.allowMouseReporting { view.selectNone() }
        }
        (view as? DropAwareTerminalView)?.noteBufferChanged()
        view.getTerminal().feed(buffer: ArraySlice([UInt8](batch)))
    }

    /// Gizliyken parse edilen çıktının görüntüye yansıması: boş bir feed
    /// SwiftTerm'in display kuyruğunu kurar (imleç ve scroller konumu), ardından
    /// buffer'dan tam çizim. Gizliyken beslenmediyse yalnız tam çizim yapılır.
    func resumeDisplay() {
        if hasOffscreenFeed {
            hasOffscreenFeed = false
            view.feed(byteArray: [])
        }
        redrawFromBuffer()
    }

    /// Buffer'dan tam yeniden çizim, SIGWINCH poke'u OLMADAN. Frame-oturma
    /// yolunda (tab değişimi sonrası reassert, pencere resize) kullanılır —
    /// boyut değiştiyse SwiftTerm sizeChanged → PTY resize zinciri SIGWINCH'i
    /// zaten üretir; her layout frame'inde ek poke TUI'yi spam'lerdi.
    ///
    /// `updateFullScreen` tüm hücreleri dirty işaretler: reattach sonrası
    /// (dirty hücre kalmadığından `needsDisplay` tek başına boş çizerdi)
    /// emülatör buffer'ındaki son kare hem TUI hem düz bash için anında görünür.
    func redrawFromBuffer() {
        view.getTerminal().updateFullScreen()
        view.setNeedsDisplay(view.bounds)
    }

    /// Caret şekli + blink canlı uygular (Settings → Cursor). SwiftTerm caret'i
    /// otomatik günceller; ek redraw gerekmez.
    func setCursorStyle(_ style: CursorStyle) {
        view.getTerminal().setCursorStyle(style)
    }

    /// Font (aile + boyut) canlı uygular. SwiftTerm setter zinciri hücre
    /// boyutlarını yeniden hesaplar, resize'lar (PTY'ye SIGWINCH) ve needsDisplay
    /// işaretler; ardından host'tan yeniden yerleşim istenir (ortalama yalnız
    /// layout'ta yapılır — istenmezse boşluk bir sonraki resize'a dek kalırdı).
    func setFont(_ font: NSFont) {
        // Uzak ızgara sürüyorsa (karar 143 ek) font saklanır; sığdırma ona göre yenilenir.
        if let view = view as? DropAwareTerminalView, view.adoptUserFont(font) { return }
        view.font = font
        onLayoutInvalidated?()
    }
}
