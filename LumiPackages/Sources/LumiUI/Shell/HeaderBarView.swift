import LumiKit
import LumiState
import SwiftUI

/// Üst header çubuğu (ince yerleşim karar 30 — Orca paritesi). 36px,
/// traffic light'lar doğal macOS konumunda (karar 27/30: yükseklik ve leading
/// padding bu dosyanın DEĞİŞMEZLERİ — `TrafficLightLayout` aynı ölçüleri okur).
///
/// **Faz 6.4:** gövde artık elle dizilmiş bir HStack değil, üç bölgenin
/// (`leading` · `center` · `trailing`) `ToolbarRegistry`'den çözülüp
/// çizilmesidir. Header hiçbir özel kontrolün adını bilmez; hamburger, logo,
/// tab şeridi, grid ayarı, New <Provider>, usage göstergeleri, focus/git/
/// settings ikonlarının hepsi birer `ToolbarItemDescriptor`'dır ve kayıt yeri
/// composition root'tur. Yeni bir feature'ın bar'a öğe koyması = kendi
/// assembly'sinde tek `registries.toolbar.register(...)` satırı.
///
/// Focus mode'da header hiç çizilmez (`AppShellView`); bu view o kararı bilmez.
struct HeaderBarView: View {
    /// `var`: `let` ilk erişimdeki ölçekte donar ve arayüz zoom'u (karar 61)
    /// bar'ı atlar — traffic light'lar ve kenar overlay'leri ise canlı
    /// `TopBarMetrics.height`'ı okuduğu için zoom sonrası hizadan çıkarlardı.
    static var height: CGFloat { TopBarMetrics.height }

    let registry: ToolbarRegistry

    @Shell private var shell

    var body: some View {
        // Karar 55: üç parça panellerle hizalıdır — sol parça sol panel, sağ
        // parça sağ panel genişliğinde; orta parça kalanı alır ve içeriği
        // (grid ayarı + New <Provider>) sağa yaslanır. Dar pencerede orta
        // parça yoğunluk kademelerine iner (`ToolbarDensity`).
        HStack(spacing: 0) {
            region(.leading)
                .frame(width: leadingWidth, alignment: .leading)
            centerRegion
                .padding(.horizontal, TopBarMetrics.regionGap)
                .frame(maxWidth: .infinity, alignment: .trailing)
            region(.trailing)
                .frame(width: trailingWidth, alignment: .trailing)
        }
        // Sol: traffic light alanı — içerik butonların sağından başlar
        .padding(.leading, TopBarMetrics.contentLeading)
        .padding(.trailing, TopBarMetrics.trailingPadding)
        .frame(height: Self.height)
        // Renk hit-test'i kapalı: boş alanlardaki tıklamalar arkadaki
        // WindowDragArea'ya geçsin (pencere sürükleme + çift-tık zoom).
        .background(Theme.bgSurface.allowsHitTesting(false))
        .background(WindowDragArea())
        // Alt ayraç bar'ın İÇİNDE çizilmez: kabuk (`AppShellView`) ve focus
        // mode reveal'i bar'ın altına kendi hairline'ını koyar; ikisi birden
        // 2pt'lik kalın bir çizgi çiziyordu.
    }

    /// Yuva gizliyken `nil` (doğal genişlik) — hizalanacak panel yoktur.
    private var leadingWidth: CGFloat? {
        TopBarMetrics.leadingRegionWidth(leftPanelWidth: panelWidth(.left))
    }

    private var trailingWidth: CGFloat? {
        TopBarMetrics.trailingRegionWidth(rightPanelWidth: panelWidth(.right))
    }

    private func panelWidth(_ slot: PanelSlot) -> CGFloat? {
        guard shell.layout.isSlotVisible(slot) else { return nil }
        return CGFloat(shell.layout.width(for: slot))
    }

    /// Üretim bölgesi sığdığı ilk yoğunluk kademesinde çizilir
    /// (`ToolbarDensity`): metin kırpılmaz, bölge sol parçanın üstüne taşmaz.
    /// Sol dolgu, sol panel gizliyken (sol parça doğal genişlikte) de iki
    /// grup arasında en az `regionGap` kalmasını ve ölçümün onu saymasını
    /// sağlar.
    private var centerRegion: some View {
        ViewThatFits(in: .horizontal) {
            centerRegion(.regular)
            centerRegion(.compact)
            centerRegion(.minimal)
        }
    }

    private func centerRegion(_ density: ToolbarDensity) -> some View {
        region(.center, density: density)
            .environment(\.toolbarDensity, density)
    }

    private func region(_ region: ToolbarRegion, density: ToolbarDensity = .regular) -> some View {
        HStack(spacing: region.spacing) {
            ForEach(registry.items(in: region, context: shell, density: density)) { item in
                item.makeView()
            }
        }
    }
}
