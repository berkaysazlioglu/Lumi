import SwiftUI

/// Lumi'nin küçük yükleme göstergesi: soluk bir halkanın üstünde tema renginde
/// dönen bir yay.
///
/// Sistem `ProgressView` spinner'ı koyu zeminde gri, kontrol boyutuna bağlı
/// (`.mini` / `.small`) ve renk almayan bir AppKit göstergesiydi; Lumi'nin
/// mono, mor dilinde yabancı duruyordu. Çap yazı ölçeğinden (`Theme.Typography.Size`)
/// gelir, dolayısıyla arayüz zoom'unu izler (karar 61).
///
/// Dönüş duvar saatinden türer (`TimelineView`) — `repeatForever` durdurulunca
/// yapışkan kalıyor ve kapsayan görünüm kayınca sürükleniyordu (`AttentionPulse`
/// notu). "Reduce motion" açıksa yay döndürülmez: halka + yay sabit çizilir;
/// yükleme okunur, hareket yoktur.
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
    /// Küçük bir gösterge için 60 fps fazlasıyla yeter, daha sık çizilmez.
    static let frameInterval: TimeInterval = 1.0 / 60

    /// `time` anında yayın açısı (derece, 0..<360): `period`'da bir tam tur.
    static func angle(at time: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        return (phase < 0 ? phase + 1 : phase) * 360
    }

    var body: some View {
        Group {
            if reduceMotion {
                ring(angle: 0)
            } else {
                TimelineView(.animation(minimumInterval: Self.frameInterval)) { timeline in
                    ring(angle: Self.angle(at: timeline.date.timeIntervalSinceReferenceDate))
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var diameter: CGFloat { size.scaledPoints }

    private func ring(angle: Double) -> some View {
        let lineWidth = diameter * Self.strokeRatio
        return ZStack {
            Circle()
                .stroke(color.opacity(Self.trackOpacity), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: Self.arcFraction)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(angle))
        }
        // Çizgi yolun iki yanına taşar; çerçevenin içinde kalsın.
        .padding(lineWidth / 2)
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
