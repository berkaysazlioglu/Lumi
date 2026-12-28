import AppKit
import SwiftUI

/// Dikkat vurgusunun "nefesi" (karar 77 eki): sarı başlık ve kenarlık hiç
/// sönmez — opaklık `floor`'a kadar açılır, sonra tekrar yoğunlaşır.
///
/// Faz ortak bir saatten türer ki aynı anda dikkat isteyen bütün kartlar ve
/// Projects satırları birlikte nefes alsın (dağınık yanıp sönme göz yorar).
///
/// Nefes Core Animation'dadır (karar 206): opaklık animasyonu render
/// sunucusunda koşar, kare başına SwiftUI güncellemesi yoktur. Eski 30 fps'lik
/// `TimelineView`, tek bir kart dikkat isterken bile bütün pencereyi saniyede
/// ~30 kez layout'tan geçiriyordu (hosting view her karede `needsLayout` olur).
/// SwiftUI `repeatForever` de aynı döngüyü sürer ve durdurulunca yapışkan
/// kalır. Kapalıyken ve "Reduce motion" açıkken içerik düz çizilir.
enum AttentionPulse {
    /// Bir tam nefes (yoğun → açık → yoğun).
    static let period: TimeInterval = 2 * Theme.Motion.pulse
    /// En açık an — tamamen sönmez. 0,4 "çok sönük", 0,65 hâlâ az bulundu.
    static let floor = 0.75
    /// Kart kenarlığının hale opaklığı/yarıçapı: zirvede çerçeve yoğunlaşsın
    /// diye ince çizginin etrafına nabızla birlikte nefes alan yumuşak bir
    /// sarı hale düşer (aktif kartın sabit halesinden nabızla ayrışır).
    static let glowOpacity = 0.6
    static var glowRadius: CGFloat { Theme.scaled(8) }
    /// Süre tabanlı kısa vurguların (`NewViewHighlight`, 4 sn) kare aralığı.
    static let frameInterval: TimeInterval = 1.0 / 30
    /// Halenin çerçeve dışına taşma payı (gölge yarıçapının iki katı).
    static var glowBleed: CGFloat { glowRadius * 2 }

    /// `t` anındaki opaklık: 1 → `floor` → 1, kosinüs eğrisiyle.
    static func opacity(at time: TimeInterval, floor: Double = floor) -> Double {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        let wave = 0.5 + 0.5 * cos(2 * .pi * phase)
        return floor + (1 - floor) * wave
    }
}

/// Yerleşimi özgün içerik belirler (gizli çizilir); aynı içerik aynı çerçevede,
/// opaklığı Core Animation'la nefes alan bir katmanda çizilir. Böylece metnin
/// kırpılması, hizası ve kapsayıcının tıklama alanı SwiftUI'da olduğu gibi
/// kalır — katman olaylara kördür.
private struct AttentionPulseView<Content: View>: View {
    let isOn: Bool
    let bleed: CGFloat
    let floor: Double
    let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isOn && !reduceMotion {
            content
                .hidden()
                .overlay {
                    AttentionPulseHost(floor: floor, content: content.padding(bleed))
                        .padding(-bleed)
                        .allowsHitTesting(false)
                }
        } else {
            content
        }
    }
}

/// İç hosting view dış SwiftUI ağacının ortamını devralmaz; yazı kırpma, satır
/// sınırı, renk şeması gibi değerler elle aktarılır.
private struct AttentionPulseRoot<Content: View>: View {
    let content: Content
    let environment: EnvironmentValues

    var body: some View {
        content.environment(\.self, environment)
    }
}

private struct AttentionPulseHost<Content: View>: NSViewRepresentable {
    let floor: Double
    let content: Content

    final class Coordinator {
        var hosting: NSHostingView<AttentionPulseRoot<Content>>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AttentionPulseNSView {
        let view = AttentionPulseNSView(floor: floor)
        let hosting = NSHostingView(rootView: AttentionPulseRoot(content: content, environment: context.environment))
        // İç view kendi ölçüsünü dayatmaz ve başlık çubuğu güvenli alanını
        // uygulamaz: çerçevesi dıştaki SwiftUI yerleşiminindir.
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        view.embed(hosting)
        context.coordinator.hosting = hosting
        return view
    }

    func updateNSView(_ view: AttentionPulseNSView, context: Context) {
        context.coordinator.hosting?.rootView = AttentionPulseRoot(content: content, environment: context.environment)
    }

    /// Çerçeve hep önerilen boyuttur (üstteki `overlay` özgün içeriğin ölçüsünü
    /// önerir) — Auto Layout ölçümü yapılmaz.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AttentionPulseNSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// İçeriği taşıyan katmanın opaklığı nefes alır.
final class AttentionPulseNSView: NSView {
    static let animationKey = "lumi.attention.pulse"

    private let floor: Double

    init(frame frameRect: NSRect = .zero, floor: Double = AttentionPulse.floor) {
        self.floor = floor
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Vurgu tıklamaları yutmaz — altındaki kart / satır tıklanır.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func embed(_ view: NSView) {
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }

    /// Katman pencereden ayrılıp geri gelince (lazy liste, sekme geçişi)
    /// animasyon düşmüş olabilir; yeniden takılır.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimation()
    }

    /// Nefes şu an koşuyor mu (test ve teşhis).
    var isPulsing: Bool { layer?.animation(forKey: Self.animationKey) != nil }

    private func updateAnimation() {
        guard let layer else { return }
        if window == nil {
            layer.removeAnimation(forKey: Self.animationKey)
        } else if !isPulsing {
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.add(AttentionPulse.makeAnimation(now: now, floor: floor), forKey: Self.animationKey)
        }
    }
}

extension AttentionPulse {
    /// Bir nefesin opaklık örnekleri (kosinüs eğrisi doğrusal parçalarla).
    static let keyframeCount = 24
    static func keyframes(floor: Double = floor) -> [Double] {
        (0...keyframeCount).map { opacity(at: period * Double($0) / Double(keyframeCount), floor: floor) }
    }

    /// `now` anını içeren nefesin başlangıcı: bütün katmanlar aynı periyot
    /// sınırından başlatılır, dolayısıyla ne zaman eklenirlerse eklensinler
    /// aynı fazdadırlar.
    static func cycleStart(at now: CFTimeInterval) -> CFTimeInterval {
        (now / period).rounded(.down) * period
    }

    static func makeAnimation(now: CFTimeInterval, floor: Double = floor) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = keyframes(floor: floor)
        animation.calculationMode = .linear
        animation.duration = period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // 0, Core Animation'da "şimdi" demektir; periyot sınırı 0'a denk gelirse
        // bir önceki sınır alınır (faz aynıdır).
        let start = cycleStart(at: now)
        animation.beginTime = start > 0 ? start : start - period
        return animation
    }
}

extension View {
    /// `isOn` iken görünümü dikkat nabzıyla nefes aldırır. `bleed`: içeriğin
    /// çerçevesinin dışına taşan çizim payı (hale) — katman o kadar geniş
    /// tutulur ki gölge kesilmesin. `floor`: nabzın en soluk anı.
    func attentionPulse(_ isOn: Bool, bleed: CGFloat = 0, floor: Double = AttentionPulse.floor) -> some View {
        AttentionPulseView(isOn: isOn, bleed: bleed, floor: floor, content: self)
    }
}
