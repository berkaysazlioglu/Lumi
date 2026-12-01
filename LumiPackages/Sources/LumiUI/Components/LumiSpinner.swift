import AppKit
import SwiftUI

/// Lumi'nin yükleme göstergesi: soluk bir halkanın üstünde tema renginde
/// dönen bir yay (karar 174, karar 175 ile uygulamanın tamamında).
///
/// Sistem `ProgressView` spinner'ı koyu zeminde gri, kontrol boyutuna bağlı
/// (`.mini` / `.small`) ve renk almayan bir AppKit göstergesiydi; Lumi'nin
/// mono, mor dilinde yabancı duruyordu. Çap yazı ölçeğinden (`Theme.Typography.Size`)
/// gelir, dolayısıyla arayüz zoom'unu izler (karar 61).
///
/// Dönüş Core Animation'dadır (`CABasicAnimation`, render sunucusunda): kare
/// başına SwiftUI yeniden çizimi yoktur — çalışan her ajanın kartında ve
/// Projects satırında aynı anda dönen onlarca gösterge CPU harcamaz.
/// SwiftUI `repeatForever` ise durdurulunca yapışkan kalıyor ve kapsayan
/// görünüm kayınca sürükleniyordu (`AttentionPulse` notu). "Reduce motion"
/// açıksa yay döndürülmez: halka + yay sabit çizilir.
struct LumiSpinner: View {
    /// Çap: `.caption` ≈ sistemin `.mini`, `.label` ≈ `.small`'dan bir tık küçük.
    var size: Theme.Typography.Size = .label
    var color: Color = Theme.accentPrimary
    /// VoiceOver etiketi.
    var label = "Loading"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Bir tam tur.
    static let period: TimeInterval = Theme.Motion.pulse
    /// Yayın çemberdeki payı.
    static let arcFraction = 0.7
    /// Arka halkanın opaklığı — yayın nerede döndüğünü belli eder.
    static let trackOpacity = 0.25
    /// Çizgi kalınlığının çapa oranı.
    static let strokeRatio = 0.15

    /// `time` anında yayın açısı (derece, 0..<360): `period`'da bir tam tur.
    /// Core Animation aynı tempoyu (`period`) kullanır.
    static func angle(at time: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        return (phase < 0 ? phase + 1 : phase) * 360
    }

    var body: some View {
        SpinnerLayerView(color: NSColor(color), isAnimating: !reduceMotion)
            .frame(width: size.scaledPoints, height: size.scaledPoints)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

private struct SpinnerLayerView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> SpinnerNSView { SpinnerNSView() }

    func updateNSView(_ view: SpinnerNSView, context: Context) {
        view.configure(color: color, isAnimating: isAnimating)
    }
}

/// Halka + yay iki `CAShapeLayer`; yay katmanı bir tam tur döner.
final class SpinnerNSView: NSView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private(set) var isAnimating = false

    static let animationKey = "lumi.spinner.rotation"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for shape in [track, arc] {
            shape.fillColor = nil
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
        arc.strokeEnd = LumiSpinner.arcFraction
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Gösterge tıklamaları yutmaz — buton etiketinde de durabilir.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(color: NSColor, isAnimating: Bool) {
        withoutImplicitAnimations {
            track.strokeColor = color.withAlphaComponent(LumiSpinner.trackOpacity).cgColor
            arc.strokeColor = color.cgColor
        }
        self.isAnimating = isAnimating
        updateAnimation()
    }

    override func layout() {
        super.layout()
        withoutImplicitAnimations {
            let diameter = min(bounds.width, bounds.height)
            let lineWidth = diameter * LumiSpinner.strokeRatio
            let rect = CGRect(
                x: (bounds.width - diameter) / 2, y: (bounds.height - diameter) / 2,
                width: diameter, height: diameter
            ).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            let path = CGPath(ellipseIn: rect, transform: nil)
            for shape in [track, arc] {
                shape.frame = bounds
                shape.path = path
                shape.lineWidth = lineWidth
            }
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for shape in [track, arc] { shape.contentsScale = scale }
    }

    /// Katman pencereden ayrılıp geri gelince (lazy liste, sekme geçişi)
    /// animasyon düşmüş olabilir; yeniden takılır.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimation()
    }

    /// Yay şu an dönüyor mu (test ve teşhis).
    var isRotating: Bool { arc.animation(forKey: Self.animationKey) != nil }

    private func updateAnimation() {
        let isRunning = arc.animation(forKey: Self.animationKey) != nil
        if isAnimating, window != nil, !isRunning {
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = 0
            // AppKit katmanı çevrik değil: eksi yön saat yönüdür.
            rotation.toValue = -2 * Double.pi
            rotation.duration = LumiSpinner.period
            rotation.repeatCount = .infinity
            rotation.isRemovedOnCompletion = false
            arc.add(rotation, forKey: Self.animationKey)
        } else if !isAnimating, isRunning {
            arc.removeAnimation(forKey: Self.animationKey)
        }
    }

    private func withoutImplicitAnimations(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

#if DEBUG
#Preview("LumiSpinner") {
    HStack(spacing: Theme.Spacing.xl) {
        LumiSpinner(size: .caption)
        LumiSpinner()
        LumiSpinner(size: .base, color: Theme.textSecondary)
        LumiSpinner(size: .title, color: Theme.warning)
    }
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
