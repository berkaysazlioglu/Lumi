import AppKit
import SwiftUI

/// Chat listesini dibe sabitler (karar 192 eki): liste dipteyken gelen her
/// içerik — yeni mesaj, büyüyen araç satırı, sonradan yüklenen görsel, kartın
/// yeniden boyutlanması — listeyi dipte tutar; kullanıcı yukarı kaydırınca
/// sabitleme bırakılır, dibe dönünce (kaydırarak ya da `Jump to bottom` ile)
/// yeniden kurulur.
///
/// **Neden AppKit.** "Dipte miyim" bilgisi eskiden listenin son satırının
/// `onAppear` / `onDisappear`'ından çıkarılıyordu: yeni içerik o satırı
/// ekranın altına itince liste "dipte değil" sayılıyor ve bir daha
/// kendiliğinden kaymıyordu. Burada ölçü kaydırma görünümünün kendisidir:
/// sabitleme yalnız GERÇEK bir kaydırmayla (clip bounds değişimi) bırakılır,
/// içerik büyümesiyle (belge boyu değişimi) asla.
///
/// Listenin içeriğine `background` olarak konur; kaydırma görünümünü
/// `enclosingScrollView` ile bulur.
struct ChatScrollPin: NSViewRepresentable {
    /// Her artışta liste dibe iner ve sabitlenir (`Jump to bottom`, gönderim).
    let pinRequest: Int
    let onPinnedChange: (Bool) -> Void

    func makeNSView(context: Context) -> PinView {
        let view = PinView()
        view.onPinnedChange = onPinnedChange
        view.lastPinRequest = pinRequest
        return view
    }

    func updateNSView(_ view: PinView, context: Context) {
        view.onPinnedChange = onPinnedChange
        guard view.lastPinRequest != pinRequest else { return }
        view.lastPinRequest = pinRequest
        view.pin()
    }

    static func dismantleNSView(_ view: PinView, coordinator: ()) {
        view.detach()
    }

    /// Dibe olan uzaklık bu kadarsa liste "dipte"dir (yarım satırlık oynama,
    /// lastik bant geri dönüşü); arayüz zoom'uyla ölçeklenir.
    static var bottomTolerance: CGFloat { Theme.scaled(24) }

    /// Görünen alanın alt kenarından içeriğin sonuna kalan mesafe.
    static func distanceToBottom(
        documentHeight: CGFloat,
        visible: CGRect,
        bottomInset: CGFloat,
        isFlipped: Bool
    ) -> CGFloat {
        isFlipped
            ? documentHeight + bottomInset - visible.maxY
            : visible.minY + bottomInset
    }

    /// Listenin dipte durduğu clip origin'i.
    static func bottomOriginY(
        documentHeight: CGFloat,
        visibleHeight: CGFloat,
        insets: NSEdgeInsets,
        isFlipped: Bool
    ) -> CGFloat {
        isFlipped
            ? max(-insets.top, documentHeight + insets.bottom - visibleHeight)
            : -insets.bottom
    }

    final class PinView: NSView {
        var onPinnedChange: (Bool) -> Void = { _ in }
        var lastPinRequest = 0
        /// Liste dibe sabit mi. Chat dipte açılır (`defaultScrollAnchor(.bottom)`).
        private(set) var isPinned = true
        private weak var scrollView: NSScrollView?
        private var lastVisibleSize: CGSize = .zero

        /// Görünmez ve tıklanamaz: yalnız kaydırma görünümünü dinler.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else {
                detach()
                return
            }
            attachIfNeeded()
            // SwiftUI hiyerarşiyi aynı turda tamamlamamış olabilir.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.attachIfNeeded() }
            }
        }

        /// Dibe iner ve sabitler.
        func pin() {
            setPinned(true)
            scrollToBottom()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            scrollView = nil
        }

        private func attachIfNeeded() {
            guard scrollView == nil, window != nil, let scrollView = enclosingScrollView else { return }
            self.scrollView = scrollView
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            lastVisibleSize = clip.bounds.size
            // Kaydırma bounds'u, kartın yeniden boyutlanması frame'i değiştirir.
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(visibleBoundsChanged), name: name, object: clip
                )
            }
            if let document = scrollView.documentView {
                document.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(documentFrameChanged),
                    name: NSView.frameDidChangeNotification, object: document
                )
            }
            if isPinned { scrollToBottom() }
        }

        /// İçerik büyüdü / küçüldü: sabitse dipte kalınır, değilse okunan yer korunur.
        @objc private func documentFrameChanged() {
            if isPinned { scrollToBottom() }
        }

        /// Kaydırma (kullanıcı ya da programatik) ya da görünen alanın yeniden
        /// boyutlanması. Boyut değişimi kaydırma değildir: sabitleme korunur.
        @objc private func visibleBoundsChanged() {
            guard let scrollView else { return }
            let size = scrollView.contentView.bounds.size
            if size != lastVisibleSize {
                lastVisibleSize = size
                if isPinned { scrollToBottom() }
                return
            }
            guard let distance = distanceToBottom(in: scrollView) else { return }
            setPinned(distance <= ChatScrollPin.bottomTolerance)
        }

        private func distanceToBottom(in scrollView: NSScrollView) -> CGFloat? {
            guard let document = scrollView.documentView else { return nil }
            return ChatScrollPin.distanceToBottom(
                documentHeight: document.frame.height,
                visible: scrollView.contentView.bounds,
                bottomInset: scrollView.contentInsets.bottom,
                isFlipped: document.isFlipped
            )
        }

        private func scrollToBottom() {
            guard let scrollView, let document = scrollView.documentView else { return }
            let clip = scrollView.contentView
            let target = ChatScrollPin.bottomOriginY(
                documentHeight: document.frame.height,
                visibleHeight: clip.bounds.height,
                insets: scrollView.contentInsets,
                isFlipped: document.isFlipped
            )
            guard abs(clip.bounds.origin.y - target) > 0.5 else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
            scrollView.reflectScrolledClipView(clip)
        }

        private func setPinned(_ pinned: Bool) {
            guard pinned != isPinned else { return }
            isPinned = pinned
            onPinnedChange(pinned)
        }
    }
}
