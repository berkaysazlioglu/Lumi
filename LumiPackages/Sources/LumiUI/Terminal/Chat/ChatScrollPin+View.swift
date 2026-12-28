import AppKit
import LumiKit
import SwiftUI

extension ChatScrollPin {
    /// `ChatScrollPin`'in AppKit tarafı: kaydırma görünümünü dinler ve konumunu yazar.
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
        var onFarChange: (Bool) -> Void = { _ in }
        var onTopRowChange: (String?) -> Void = { _ in }
        var rows: ChatRowPositions?
        var rowsTop: CGFloat = 0
        var hasEarlier = false
        /// Listenin sonu sohbetin sonu değilse dibe sabitlenmez: alttan eklenen
        /// satırlar okunan yeri kaydırmasın.
        var hasLater = false {
            didSet { if hasLater { isPinned = false } }
        }
        var lastPinRequest = 0
        var lastTopRequest: TerminalChatRevealRequest?
        /// Liste dibe sabit mi. Chat dipte açılır (`defaultScrollAnchor(.bottom)`).
        private(set) var isPinned = true
        /// `nil` = henüz bildirilmedi. Yeni görünüm ilk oturtmada durumunu koşulsuz
        /// bildirir: store önceki görünümden kalan "yukarıda" bilgisini taşıyabilir
        /// (yukarı kaydır → maximize / zoom), o zaman turlar katlanmaz.
        private var reportedPinned: Bool?
        private var reportedFar = false
        private var reportedTopRow: String?
        /// Üste hizalanacak satır; satır pencereye yeni giriyorsa yerleşimi beklenir.
        private var pendingTopRow: String?
        /// Okur bir satır açtı ya da katladı: o ana dek (animasyon) okunan yer
        /// SwiftUI'ın dip çapasına karşı tutulur ve liste dibe sabitlenmez.
        private var holdDeadline: TimeInterval = 0
        private var lastScrollAt: TimeInterval = 0
        private var isTopRowReportScheduled = false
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
            holdDeadline = 0
            pendingTopRow = nil
            consecutiveCorrections = 0
            scrollToBottom()
            scheduleSettle()
        }

        /// Okur bir satır açıyor: içerik aşağı doğru büyür, okunan yer durur.
        func holdReader() {
            guard scrollView != nil else { return }
            isPinned = false
            // Hold'un sonucu (hâlâ yukarıda / yeniden dipte) değişmese de bildirilir:
            // liste dip çapasını ona göre geri açar (`TerminalChatReaderHold`).
            reportedPinned = nil
            rememberReadingPlace()
            holdDeadline = Self.now + ChatScrollPin.holdDuration
            DispatchQueue.main.asyncAfter(deadline: .now() + ChatScrollPin.holdDuration) { [weak self] in
                MainActor.assumeIsolated { self?.endHoldIfDue() }
            }
        }

        private var isHolding: Bool { holdDeadline > Self.now }
        private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

        /// Tur katlandıysa liste artık dipte olabilir: yeniden izler.
        private func endHoldIfDue() {
            guard holdDeadline > 0, !isHolding else { return }
            holdDeadline = 0
            updatePinned(within: ChatScrollPin.rearmDistance)
            rememberReadingPlace()
            scheduleSettle()
        }

        /// Dipten öteye geçmeden, tutulan satır yerinde kalır.
        private func restoreHeldPlace() {
            guard let target = readingPlaceTarget, let bottom = bottomOriginY else { return }
            scroll(to: min(target, bottom))
            settledGeneration = rows?.snapshot.generation ?? settledGeneration
        }

        /// Satırı görünen alanın üstüne getirir (bir boşluk payıyla).
        func scrollToTop(of rowID: String) {
            isPinned = false
            pendingTopRow = rowID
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
            guard !isHolding else { return restoreHeldPlace() }
            if !isPinned {
                restoreReadingPlace()
                updatePinned(within: Self.positionTolerance)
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
            guard !isHolding else {
                lastVisibleSize = bounds.size
                return restoreHeldPlace()
            }
            if bounds.size != lastVisibleSize {
                lastVisibleSize = bounds.size
                consecutiveCorrections = 0
                if isPinned { scrollToBottom() }
            } else if !isContentChanging {
                if bounds.origin.y != lastOriginY { isScrollingUp = bounds.origin.y < lastOriginY }
                // Yukarı kaydırma her zaman bırakır; lastik banttan dönüş dipte biter.
                updatePinned(within: isScrollingUp ? Self.positionTolerance : ChatScrollPin.rearmDistance)
                rememberReadingPlace()
                noteScrolled()
            }
            scheduleSettle()
        }

        @objc private func liveScrollStarted() {
            isLiveScrolling = true
            holdDeadline = 0
            pendingTopRow = nil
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

        private func updatePinned(within tolerance: CGFloat) {
            guard let distance = distanceToBottom else { return }
            isPinned = !hasLater && distance <= tolerance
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
            guard isContentChanging, let target = readingPlaceTarget else { return }
            scroll(to: target)
        }

        private var readingPlaceTarget: CGFloat? {
            guard let readingPlace, let row = rows?.snapshot.row(id: readingPlace.row.id) else { return nil }
            return readingPlace.originY + row.minY - readingPlace.row.minY
        }

        // MARK: Sayfa isteği

        /// Uca `lookahead` kadar yaklaşıldıysa o yöndeki satırları ister. Ekranı
        /// doldurmayan liste kaydırılamaz: orada kaydırma beklenmez.
        private func requestPageIfNeeded() {
            guard hasEarlier || hasLater, let toBottom = distanceToBottom, let toTop = distanceToTop else { return }
            let isScrollable = toTop + toBottom > ChatScrollPin.edgeTolerance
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
            let edge = ChatScrollPin.edgeTolerance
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
            alignPendingRow()
            if !isLiveScrolling { correctPosition() }
            reportPosition()
            requestPageIfNeeded()
        }

        private func reportPosition() {
            let isFar = !isPinned && (distanceToBottom ?? 0) > ChatScrollPin.farDistance
            if reportedPinned != isPinned {
                reportedPinned = isPinned
                onPinnedChange(isPinned)
            }
            if reportedFar != isFar {
                reportedFar = isFar
                onFarChange(isFar)
            }
            // Rayın etkin çentiği: kaydırırken değil, durunca.
            if !isTopRowReportScheduled { reportTopRow() }
        }

        private func noteScrolled() {
            lastScrollAt = Self.now
            guard !isTopRowReportScheduled else { return }
            isTopRowReportScheduled = true
            scheduleTopRowReport(after: Theme.Motion.railSettle)
        }

        private func scheduleTopRowReport(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.topRowReportDue() }
            }
        }

        private func topRowReportDue() {
            let rest = Theme.Motion.railSettle - (Self.now - lastScrollAt)
            guard rest <= 0 else { return scheduleTopRowReport(after: rest) }
            isTopRowReportScheduled = false
            reportTopRow()
        }

        private func reportTopRow() {
            guard let scrollView, let rows else { return }
            let top = rows.snapshot.firstRow(below: scrollView.contentView.bounds.origin.y - rowsTop)?.id
            guard reportedTopRow != top else { return }
            reportedTopRow = top
            onTopRowChange(top)
        }

        private func alignPendingRow() {
            guard let rowID = pendingTopRow, let rows, let row = rows.snapshot.row(id: rowID),
                  let bottom = bottomOriginY else { return }
            pendingTopRow = nil
            scroll(to: min(bottom, max(0, row.minY + rowsTop - Theme.Chat.gutter)))
            rememberReadingPlace()
            updatePinned(within: Self.positionTolerance)
            noteScrolled()
        }

        /// İçeriğin sonunun ötesi boş ekrandır: dibe dönülür.
        private func correctPosition() {
            guard let overshoot, overshoot > Self.positionTolerance,
                  consecutiveCorrections < Self.maxConsecutiveCorrections else { return }
            consecutiveCorrections += 1
            Self.log.notice("list was \(Int(overshoot), privacy: .public)pt past its end; moved back to the bottom")
            scrollToBottom()
        }

        // MARK: Konum

        private var distanceToTop: CGFloat? { scrollView?.chatDistanceToTop }
        private var distanceToBottom: CGFloat? { scrollView?.chatDistanceToBottom }
        private var bottomOriginY: CGFloat? { scrollView?.chatBottomOriginY }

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
