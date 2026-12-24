import AppKit
import LumiKit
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
/// **Oturtma (karar 209).** SwiftUI konumu ve belge boyunu aynı yerleşimde ayrı
/// ayrı yazar; aradaki anlarda liste içeriğin sonunun ötesinde görünebilir ve
/// SwiftUI son sözü bizden sonra söyleyebilir. Bu yüzden her değişimden sonra,
/// yerleşim bitince (bir tur sonra) konum bir kez daha doğrulanır: içeriğin
/// ötesi hiçbir zaman geçerli değildir — orada ekran boştur ve eskiden
/// "dipte" sayıldığı için kullanıcı kaydırana kadar öyle kalırdı. Sabitleme
/// bildirimi de o anda, yerleşimin dışında yapılır (görünüm güncellenirken
/// SwiftUI durumu değiştirilmez).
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
        /// Art arda bu kadar düzeltme tutmadıysa bırakılır: konumu ısrarla geri
        /// yazan bir yerleşimle sonsuza dek çekişilmez. Boyut değişimi ya da
        /// kullanıcının kaydırması sayacı sıfırlar.
        static let maxConsecutiveCorrections = 3
        /// Yarım piksellik yuvarlama düzeltme sayılmaz.
        private static let positionTolerance: CGFloat = 0.5

        private static let log = LumiLog.logger("chat")

        /// Sabitleme değişince, yerleşim bittikten sonra çağrılır.
        var onPinnedChange: (Bool) -> Void = { _ in }
        var lastPinRequest = 0
        /// Liste dibe sabit mi. Chat dipte açılır (`defaultScrollAnchor(.bottom)`).
        private(set) var isPinned = true
        private var reportedPinned = true
        private weak var scrollView: NSScrollView?
        private var lastVisibleSize: CGSize = .zero
        /// Kullanıcının jesti sürüyor (lastik bant dahil): konum onundur.
        private var isLiveScrolling = false
        private var isSettleScheduled = false
        private var consecutiveCorrections = 0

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
            isPinned = true
            consecutiveCorrections = 0
            scrollToBottom()
            scheduleSettle()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            scrollView = nil
            isLiveScrolling = false
        }

        private func attachIfNeeded() {
            guard scrollView == nil, window != nil, let scrollView = enclosingScrollView else { return }
            self.scrollView = scrollView
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            lastVisibleSize = clip.bounds.size
            // Kaydırma bounds'u, kartın yeniden boyutlanması frame'i değiştirir.
            observe(NSView.boundsDidChangeNotification, of: clip, #selector(visibleBoundsChanged))
            observe(NSView.frameDidChangeNotification, of: clip, #selector(visibleBoundsChanged))
            observe(NSScrollView.willStartLiveScrollNotification, of: scrollView, #selector(liveScrollStarted))
            observe(NSScrollView.didEndLiveScrollNotification, of: scrollView, #selector(liveScrollEnded))
            if let document = scrollView.documentView {
                document.postsFrameChangedNotifications = true
                observe(NSView.frameDidChangeNotification, of: document, #selector(documentFrameChanged))
            }
            if isPinned { scrollToBottom() }
            scheduleSettle()
        }

        private func observe(_ name: Notification.Name, of object: Any, _ selector: Selector) {
            NotificationCenter.default.addObserver(self, selector: selector, name: name, object: object)
        }

        /// İçerik büyüdü / küçüldü: sabitse dipte kalınır, değilse okunan yer
        /// korunur. Küçülürken SwiftUI yeni konumu belgeden ÖNCE yazar; o ara an
        /// "yukarı çıkıldı" sanılmış olabilir — yeni boya göre yeniden bakılır.
        @objc private func documentFrameChanged() {
            consecutiveCorrections = 0
            if !isPinned { updatePinned() }
            if isPinned { scrollToBottom() }
            scheduleSettle()
        }

        /// Kaydırma (kullanıcı ya da programatik) ya da görünen alanın yeniden
        /// boyutlanması. Boyut değişimi kaydırma değildir: sabitleme korunur.
        @objc private func visibleBoundsChanged() {
            guard let scrollView else { return }
            let size = scrollView.contentView.bounds.size
            if size != lastVisibleSize {
                lastVisibleSize = size
                consecutiveCorrections = 0
                if isPinned { scrollToBottom() }
            } else {
                updatePinned()
            }
            scheduleSettle()
        }

        @objc private func liveScrollStarted() {
            isLiveScrolling = true
            consecutiveCorrections = 0
        }

        @objc private func liveScrollEnded() {
            isLiveScrolling = false
            scheduleSettle()
        }

        private func updatePinned() {
            guard let distance = distanceToBottom else { return }
            isPinned = distance <= ChatScrollPin.bottomTolerance
        }

        // MARK: Oturtma

        private func scheduleSettle() {
            guard !isSettleScheduled else { return }
            isSettleScheduled = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.settle() }
            }
        }

        /// Yerleşim bitti: konum geçerli mi, sabitleme bildirildi mi.
        private func settle() {
            isSettleScheduled = false
            guard scrollView != nil else { return }
            if !isLiveScrolling { correctPosition() }
            guard reportedPinned != isPinned else { return }
            reportedPinned = isPinned
            onPinnedChange(isPinned)
        }

        /// İçeriğin sonunun ötesi boş ekrandır: dibe dönülür.
        private func correctPosition() {
            guard let overshoot, overshoot > Self.positionTolerance,
                  consecutiveCorrections < Self.maxConsecutiveCorrections else { return }
            consecutiveCorrections += 1
            Self.log.notice("list was \(Int(overshoot), privacy: .public)pt past its end; moved back to the bottom")
            scrollToBottom()
        }

        // MARK: Ölçü

        private var distanceToBottom: CGFloat? {
            guard let scrollView, let document = scrollView.documentView else { return nil }
            return ChatScrollPin.distanceToBottom(
                documentHeight: document.frame.height,
                visible: scrollView.contentView.bounds,
                bottomInset: scrollView.contentInsets.bottom,
                isFlipped: document.isFlipped
            )
        }

        /// Dipte durulan clip origin'i.
        private var bottomOriginY: CGFloat? {
            guard let scrollView, let document = scrollView.documentView else { return nil }
            return ChatScrollPin.bottomOriginY(
                documentHeight: document.frame.height,
                visibleHeight: scrollView.contentView.bounds.height,
                insets: scrollView.contentInsets,
                isFlipped: document.isFlipped
            )
        }

        /// Dip konumunun ne kadar ötesinde duruluyor; dipte 0, yukarıda negatif.
        private var overshoot: CGFloat? {
            guard let scrollView, let document = scrollView.documentView, let target = bottomOriginY else { return nil }
            let offset = scrollView.contentView.bounds.origin.y - target
            return document.isFlipped ? offset : -offset
        }

        private func scrollToBottom() {
            guard let scrollView, let target = bottomOriginY else { return }
            let clip = scrollView.contentView
            guard abs(clip.bounds.origin.y - target) > Self.positionTolerance else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
            scrollView.reflectScrolledClipView(clip)
        }
    }
}
