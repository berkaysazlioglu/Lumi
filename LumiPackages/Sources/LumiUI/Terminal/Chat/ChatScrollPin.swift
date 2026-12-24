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
/// **Okunan yer (karar 210).** Sabit değilken ekranın en üstündeki satır
/// (`ChatRowPositions`) yerinde tutulur: üste eski mesajlar eklenmesi, üstteki
/// bir görselin yüklenmesi ya da kartın genişlemesi o satırı kaydırmaz.
///
/// **Sayfa isteği (karar 210).** Kullanıcı listenin ucuna bir ekran kala
/// `onNearEdge` çağrılır; daha eski / daha yeni satırlar tıklamadan gelir.
///
/// Listenin içeriğine `background` olarak konur; kaydırma görünümünü
/// `enclosingScrollView` ile bulur.
struct ChatScrollPin: NSViewRepresentable {
    /// Her artışta liste dibe iner ve sabitlenir (`Jump to bottom`, gönderim).
    let pinRequest: Int
    /// Satır konumları; yoksa okunan yer korunmaz.
    var rows: ChatRowPositions?
    /// Satır yığınının belge içindeki başlangıcı.
    var rowsTop: CGFloat = 0
    /// Listenin üstünde / altında henüz çizilmemiş satır var mı.
    var hasEarlier = false
    var hasLater = false
    let onPinnedChange: (Bool) -> Void
    var onNearEdge: (EdgeRequest) -> Void = { _ in }

    /// Listenin ucuna yaklaşıldı: o yöndeki satırlar istenir. Kimlik, karşı
    /// uçtan bırakılırken korunması gereken son satırdır (ekran + pay).
    enum EdgeRequest: Equatable {
        case earlier(keepingThrough: String?)
        case later(keepingFrom: String?)
    }

    func makeNSView(context: Context) -> PinView {
        let view = PinView()
        view.lastPinRequest = pinRequest
        configure(view)
        return view
    }

    func updateNSView(_ view: PinView, context: Context) {
        configure(view)
        // Belge boyu değişmeden satırlar yer değiştirebilir (üste eklenen kadar
        // alttan bırakıldı): aynı yerleşimin sonunda konuma yeniden bakılır.
        view.needsLayout = true
        guard view.lastPinRequest != pinRequest else { return }
        view.lastPinRequest = pinRequest
        view.pin()
    }

    private func configure(_ view: PinView) {
        view.rows = rows
        view.rowsTop = rowsTop
        view.hasEarlier = hasEarlier
        view.hasLater = hasLater
        view.onPinnedChange = onPinnedChange
        view.onNearEdge = onNearEdge
    }

    static func dismantleNSView(_ view: PinView, coordinator: ()) {
        view.detach()
    }

    /// Dibe olan uzaklık bu kadarsa liste "dipte"dir (yarım satırlık oynama,
    /// lastik bant geri dönüşü); arayüz zoom'uyla ölçeklenir.
    static var bottomTolerance: CGFloat { Theme.scaled(24) }

    /// Uca bu kadar kala sıradaki satırlar istenir: bir ekran, küçük kartta en
    /// az bu kadar (hızlı kaydırma ucu görmesin).
    static func lookahead(visibleHeight: CGFloat) -> CGFloat {
        max(visibleHeight, Theme.scaled(600))
    }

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
        /// Listenin ucuna yaklaşılınca, yerleşim bittikten sonra çağrılır.
        var onNearEdge: (EdgeRequest) -> Void = { _ in }
        var rows: ChatRowPositions?
        var rowsTop: CGFloat = 0
        var hasEarlier = false
        /// Listenin sonu sohbetin sonu değilse dibe sabitlenmez: alttan eklenen
        /// satırlar okunan yeri kaydırmasın.
        var hasLater = false {
            didSet { if hasLater { isPinned = false } }
        }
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

        /// Okunan yer: ekranın en üstündeki satır ve o anki kaydırma konumu.
        private struct ReadingPlace {
            let row: ChatRowPositions.Row
            let originY: CGFloat
        }
        private var readingPlace: ReadingPlace?
        /// Konumun son uyarlandığı satır yerleşimi.
        private var settledGeneration = 0
        /// Konumu biz yazıyoruz: kaydırma sayılmaz.
        private var isAdjusting = false
        private var lastOriginY: CGFloat = 0
        /// Son kaydırma yukarı mıydı (yalnız o yöndeki satırlar istenir).
        private var isScrollingUp = false
        /// Kullanıcı kaydırdı: uca yakınlığa bir sonraki oturtmada bakılır.
        private var isEdgeCheckArmed = false

        /// Görünmez ve tıklanamaz: yalnız kaydırma görünümünü dinler.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Satırlar belge boyu değişmeden de yer değiştirebilir (`updateNSView`).
        override func layout() {
            super.layout()
            if isContentChanging { documentFrameChanged() }
        }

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
            lastOriginY = clip.bounds.origin.y
            // Kaydırma bounds'u, kartın yeniden boyutlanması frame'i değiştirir.
            observe(NSView.boundsDidChangeNotification, of: clip, #selector(visibleBoundsChanged))
            observe(NSView.frameDidChangeNotification, of: clip, #selector(visibleBoundsChanged))
            observe(NSScrollView.willStartLiveScrollNotification, of: scrollView, #selector(liveScrollStarted))
            observe(NSScrollView.didLiveScrollNotification, of: scrollView, #selector(liveScrolled))
            observe(NSScrollView.didEndLiveScrollNotification, of: scrollView, #selector(liveScrollEnded))
            if let document = scrollView.documentView {
                document.postsFrameChangedNotifications = true
                observe(NSView.frameDidChangeNotification, of: document, #selector(documentFrameChanged))
            }
            adaptToContent()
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
            adaptToContent()
            scheduleSettle()
        }

        private func adaptToContent() {
            guard scrollView != nil else { return }
            if !isPinned {
                restoreReadingPlace()
                updatePinned()
            }
            if isPinned { scrollToBottom() }
            rememberReadingPlace()
        }

        /// Kaydırma (kullanıcı ya da programatik) ya da görünen alanın yeniden
        /// boyutlanması. Boyut değişimi kaydırma değildir: sabitleme korunur.
        @objc private func visibleBoundsChanged() {
            guard let scrollView else { return }
            let bounds = scrollView.contentView.bounds
            defer { lastOriginY = bounds.origin.y }
            guard !isAdjusting else { return }
            if bounds.size != lastVisibleSize {
                lastVisibleSize = bounds.size
                consecutiveCorrections = 0
                if isPinned { scrollToBottom() }
            } else if !isContentChanging {
                if bounds.origin.y != lastOriginY { isScrollingUp = bounds.origin.y < lastOriginY }
                updatePinned()
                rememberReadingPlace()
            }
            scheduleSettle()
        }

        @objc private func liveScrollStarted() {
            isLiveScrolling = true
            consecutiveCorrections = 0
        }

        /// Yalnız kullanıcının kaydırması satır ister: arama / görev çipinin
        /// animasyonlu kaydırması sürerken listenin altı değişmemelidir.
        @objc private func liveScrolled() {
            isEdgeCheckArmed = true
            scheduleSettle()
        }

        @objc private func liveScrollEnded() {
            isLiveScrolling = false
            isEdgeCheckArmed = true
            scheduleSettle()
        }

        private func updatePinned() {
            guard let distance = distanceToBottom else { return }
            isPinned = !hasLater && distance <= ChatScrollPin.bottomTolerance
        }

        // MARK: Okunan yer

        /// Satırlar yeniden yerleşti, konum henüz uyarlanmadı: bu arada yazılan
        /// konum SwiftUI'ındır, kullanıcının kaydırması değildir.
        private var isContentChanging: Bool {
            guard let rows else { return false }
            return rows.snapshot.generation != settledGeneration
        }

        private func rememberReadingPlace() {
            guard let scrollView, let rows else { return }
            let snapshot = rows.snapshot
            settledGeneration = snapshot.generation
            let originY = scrollView.contentView.bounds.origin.y
            readingPlace = snapshot.firstRow(below: originY - rowsTop)
                .map { ReadingPlace(row: $0, originY: originY) }
        }

        /// Okunan satır kaç nokta taşındıysa liste de o kadar kayar.
        private func restoreReadingPlace() {
            guard isContentChanging, let readingPlace, let rows,
                  let row = rows.snapshot.row(id: readingPlace.row.id) else { return }
            scroll(to: readingPlace.originY + row.minY - readingPlace.row.minY)
        }

        // MARK: Sayfa isteği

        /// Uca `lookahead` kadar yaklaşıldıysa o yöndeki satırları ister. Ekranı
        /// doldurmayan liste kaydırılamaz: orada kaydırma beklenmez.
        private func requestPageIfNeeded() {
            guard hasEarlier || hasLater, let toBottom = distanceToBottom, let toTop = distanceToTop else { return }
            let isScrollable = toTop + toBottom > ChatScrollPin.bottomTolerance
            guard isEdgeCheckArmed || !isScrollable else { return }
            isEdgeCheckArmed = false
            // Lastik bant: geri dönüşün hedefi değişmesin, jest bitince bakılır.
            guard min(toTop, toBottom) >= -Self.positionTolerance || !isLiveScrolling else { return }
            guard let request = edgeRequest(toTop: toTop, toBottom: toBottom) else { return }
            // Gelen satırlar kısaysa uç hâlâ yakındır: yerleşimden sonra yeniden bakılır.
            isEdgeCheckArmed = true
            onNearEdge(request)
        }

        /// Yalnız kaydırılan yöndeki uç: ötekinden az önce bırakılan satırlar
        /// geri istenmez. Uca dayanılmışsa yöne bakılmaz (lastik banttan dönüş
        /// ters yön görünür).
        private func edgeRequest(toTop: CGFloat, toBottom: CGFloat) -> EdgeRequest? {
            guard let visible = scrollView?.contentView.bounds else { return nil }
            let lookahead = ChatScrollPin.lookahead(visibleHeight: visible.height)
            let snapshot = rows?.snapshot
            let edge = ChatScrollPin.bottomTolerance
            if hasEarlier, toTop <= (isScrollingUp ? lookahead : edge) {
                return .earlier(keepingThrough: snapshot?.lastRow(above: visible.maxY - rowsTop + 2 * lookahead)?.id)
            }
            if hasLater, toBottom <= (isScrollingUp ? edge : lookahead) {
                return .later(keepingFrom: snapshot?.firstRow(below: visible.minY - rowsTop - 2 * lookahead)?.id)
            }
            return nil
        }

        // MARK: Oturtma

        private func scheduleSettle() {
            guard !isSettleScheduled else { return }
            isSettleScheduled = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.settle() }
            }
        }

        /// Yerleşim bitti: konum geçerli mi, sabitleme bildirildi mi, listenin
        /// ucuna yaklaşıldı mı.
        private func settle() {
            isSettleScheduled = false
            guard scrollView != nil else { return }
            // Satırlar yerleşti ama henüz çizilmedi (SwiftUI ikisini ayrı
            // turlarda yapabilir): karar o yerleşimin sonunda, `layout()`'ta.
            guard !isContentChanging else {
                needsLayout = true
                return
            }
            if !isLiveScrolling { correctPosition() }
            defer { requestPageIfNeeded() }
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

        /// Görünen alanın üst kenarından içeriğin başına kalan mesafe.
        private var distanceToTop: CGFloat? {
            guard let scrollView, let document = scrollView.documentView else { return nil }
            let visible = scrollView.contentView.bounds
            return document.isFlipped
                ? visible.minY + scrollView.contentInsets.top
                : document.frame.height + scrollView.contentInsets.top - visible.maxY
        }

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
            guard let target = bottomOriginY else { return }
            scroll(to: target)
        }

        private func scroll(to y: CGFloat) {
            guard let scrollView else { return }
            let clip = scrollView.contentView
            guard abs(clip.bounds.origin.y - y) > Self.positionTolerance else { return }
            isAdjusting = true
            defer { isAdjusting = false }
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            scrollView.reflectScrolledClipView(clip)
        }
    }
}
