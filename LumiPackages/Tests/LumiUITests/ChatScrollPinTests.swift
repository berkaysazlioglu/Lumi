import AppKit
import SwiftUI
import XCTest
@testable import LumiUI

/// Karar 192 eki: chat listesi dipteyken gelen içerikle birlikte kayar;
/// kullanıcı yukarı çıkınca yerinde kalır.
@MainActor
final class ChatScrollPinTests: XCTestCase {
    private final class FlippedDocument: NSView {
        override var isFlipped: Bool { true }
    }

    /// SwiftUI'ın kaydırma görünümü gibi: konumu içeriğin sınırına çekmez.
    private final class UnconstrainedClipView: NSClipView {
        override var isFlipped: Bool { true }
        override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect { proposedBounds }
    }

    private struct Fixture {
        let window: NSWindow
        let scrollView: NSScrollView
        let document: NSView
        let pin: ChatScrollPin.PinView

        var offset: CGFloat { scrollView.contentView.bounds.origin.y }
        var bottomOffset: CGFloat { document.frame.height - scrollView.contentView.bounds.height }

        func grow(by delta: CGFloat) {
            document.setFrameSize(NSSize(width: document.frame.width, height: document.frame.height + delta))
        }

        func scroll(to y: CGFloat) {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func makeFixture(documentHeight: CGFloat = 1000) -> Fixture {
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let scrollView = NSScrollView(frame: frame)
        scrollView.contentView = UnconstrainedClipView(frame: frame)
        let document = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 400, height: documentHeight))
        scrollView.documentView = document
        window.contentView = scrollView
        let pin = ChatScrollPin.PinView(frame: document.bounds)
        document.addSubview(pin)
        return Fixture(window: window, scrollView: scrollView, document: document, pin: pin)
    }

    private func drainMainQueue() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    // MARK: - AppKit davranışı

    func testStartsPinnedAtTheBottom() {
        let fixture = makeFixture()

        XCTAssertTrue(fixture.pin.isPinned)
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    func testFollowsContentThatGrowsWhilePinned() {
        let fixture = makeFixture()

        fixture.grow(by: 400)
        fixture.grow(by: 250)

        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
        XCTAssertTrue(fixture.pin.isPinned)
    }

    func testScrollingUpReleasesThePinAndKeepsThePlace() {
        let fixture = makeFixture()
        var reported: [Bool] = []
        fixture.pin.onPinnedChange = { reported.append($0) }

        fixture.scroll(to: 100)
        fixture.grow(by: 400)
        drainMainQueue()

        XCTAssertFalse(fixture.pin.isPinned)
        XCTAssertEqual(reported, [false])
        XCTAssertEqual(fixture.offset, 100, accuracy: 0.5, "yukarıda okurken yeni içerik yeri kaydırmaz")
    }

    func testScrollingBackToTheBottomPinsAgain() {
        let fixture = makeFixture()
        fixture.scroll(to: 100)

        fixture.scroll(to: fixture.bottomOffset - 10)
        XCTAssertFalse(fixture.pin.isPinned, "dibe yakın ama dipte değil")

        fixture.scroll(to: fixture.bottomOffset - 3)
        fixture.grow(by: 400)

        XCTAssertTrue(fixture.pin.isPinned, "dibe eşik kadar yaklaşmak yeter")
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    /// Karar 214: ne kadar küçük olursa olsun yukarı kaydırma listeyi bırakır.
    func testAnyUpwardScrollReleasesThePin() {
        let fixture = makeFixture()

        fixture.scroll(to: fixture.bottomOffset - 2)
        fixture.grow(by: 400)

        XCTAssertFalse(fixture.pin.isPinned)
        XCTAssertEqual(fixture.offset, fixture.bottomOffset - 402, accuracy: 0.5)
    }

    /// Karar 214: okur dipteyken bir satır açar — içerik aşağı büyür, tıklanan
    /// satır yerinde kalır. Aynı büyüme akan içerikten gelseydi liste izlerdi.
    func testOpeningARowAtTheBottomKeepsItUnderThePointer() {
        let (fixture, _) = makeRowsFixture(100..<120, readingAt: 0)
        fixture.pin.pin()
        let offset = fixture.offset

        fixture.pin.holdReader()
        place(100..<120, in: fixture, heights: [118: 460])
        drainMainQueue()

        XCTAssertFalse(fixture.pin.isPinned)
        XCTAssertEqual(fixture.offset, offset, accuracy: 0.5)
    }

    /// `Jump to latest` yalnız dipten belirgin uzakta görünür.
    func testFarFromTheEndIsReportedPastTheThreshold() {
        let fixture = makeFixture()
        var far: [Bool] = []
        fixture.pin.onFarChange = { far.append($0) }

        fixture.scroll(to: fixture.bottomOffset - ChatScrollPin.farDistance + 8)
        drainMainQueue()
        XCTAssertEqual(far, [], "bir iki satır yukarısı uzak değildir")

        fixture.scroll(to: 100)
        drainMainQueue()
        fixture.pin.pin()
        drainMainQueue()
        XCTAssertEqual(far, [true, false])
    }

    /// Rayın çentiği kaydırma DURUNCA güncellenir ve en üstteki satırı söyler.
    func testTopRowIsReportedOnceScrollingStops() {
        let (fixture, _) = makeRowsFixture(100..<150, readingAt: 1000)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        var tops: [String?] = []
        fixture.pin.onTopRowChange = { tops.append($0) }

        for y in stride(from: CGFloat(1100), through: 2050, by: 95) { fixture.scroll(to: y) }
        drainMainQueue()
        XCTAssertTrue(tops.isEmpty, "kaydırırken bildirilmez")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(tops, ["r120"])
    }

    /// Mesaja gidince satır görünen alanın üstüne gelir (bir boşluk payıyla).
    func testScrollingToARowPutsItAtTheTop() {
        let (fixture, _) = makeRowsFixture(100..<150, readingAt: 4000)

        fixture.pin.scrollToTop(of: "r110")
        drainMainQueue()

        XCTAssertEqual(fixture.offset, 1000 - Theme.Chat.gutter, accuracy: 0.5)
        XCTAssertFalse(fixture.pin.isPinned)
    }

    func testPinRequestJumpsToTheBottomAndFollowsAgain() {
        let fixture = makeFixture()
        fixture.scroll(to: 100)

        fixture.pin.pin()
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)

        fixture.grow(by: 400)
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    /// Kartın küçülmesi kaydırma değildir: sabit liste dipte kalır.
    func testResizingTheVisibleAreaKeepsThePin() {
        let fixture = makeFixture()

        fixture.scrollView.setFrameSize(NSSize(width: 400, height: 180))
        fixture.scrollView.tile()

        XCTAssertTrue(fixture.pin.isPinned)
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    /// Karar 209: içeriğin sonunun ötesi "dipte" değil, geçersiz konumdur —
    /// ekran boş görünür ve kullanıcı kaydırana kadar öyle kalırdı.
    func testPositionPastTheEndOfTheContentIsCorrected() {
        let fixture = makeFixture()

        fixture.scroll(to: 1600)
        drainMainQueue()

        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
        XCTAssertTrue(fixture.pin.isPinned)
    }

    /// Konumu her seferinde geri yazan bir yerleşimle sonsuza dek çekişilmez.
    func testCorrectionGivesUpAgainstALayoutThatInsists() {
        let fixture = makeFixture()
        let clip = fixture.scrollView.contentView
        var rewrites = 0
        let token = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                guard clip.bounds.minY != 1600, rewrites < 100 else { return }
                rewrites += 1
                DispatchQueue.main.async { clip.scroll(to: NSPoint(x: 0, y: 1600)) }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        fixture.scroll(to: 1600)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertLessThanOrEqual(rewrites, ChatScrollPin.PinView.maxConsecutiveCorrections)
    }

    /// Yukarıda okurken içerik kısalırsa da görünen alan içeriğin dışında kalmaz.
    func testContentShrinkingAboveTheReaderNeverLeavesABlankScreen() {
        let fixture = makeFixture(documentHeight: 5000)
        fixture.scroll(to: 3000)
        XCTAssertFalse(fixture.pin.isPinned)

        fixture.grow(by: -4000)
        fixture.scroll(to: 3000)
        drainMainQueue()

        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    /// Lastik bant (kullanıcı dibin ötesine çekiyor) düzeltilmez; jest bitince oturur.
    func testRubberBandIsLeftAloneUntilTheGestureEnds() {
        let fixture = makeFixture()
        let center = NotificationCenter.default
        center.post(name: NSScrollView.willStartLiveScrollNotification, object: fixture.scrollView)

        fixture.scroll(to: fixture.bottomOffset + 60)
        drainMainQueue()
        XCTAssertEqual(fixture.offset, fixture.bottomOffset + 60, accuracy: 0.5)

        center.post(name: NSScrollView.didEndLiveScrollNotification, object: fixture.scrollView)
        drainMainQueue()
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    /// SwiftUI konumu yeni yüksekliğe göre, belgeyi küçültmeden ÖNCE yazar: o
    /// ara an sabitlemeyi bırakmaz ve SwiftUI'a `false` bildirilmez.
    func testShrinkingContentKeepsThePin() {
        let fixture = makeFixture(documentHeight: 5000)
        var reported: [Bool] = []
        fixture.pin.onPinnedChange = { reported.append($0) }

        fixture.scroll(to: 1700)
        fixture.grow(by: -3000)
        drainMainQueue()

        XCTAssertTrue(fixture.pin.isPinned)
        // İlk oturtma durumu koşulsuz bildirir (`true`); bildirilmeyen ara `false`'tur.
        XCTAssertEqual(reported.filter { !$0 }, [], "ara durum bildirilmez")
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    // MARK: - Okunan yer ve sayfa isteği (karar 210)

    /// 100 pt'lik satırlar; `heights` belirli satırların boyunu değiştirir.
    private func place(_ ids: Range<Int>, in fixture: Fixture, heights: [Int: CGFloat] = [:]) {
        var y: CGFloat = 0
        let rows = ids.map { id -> ChatRowPositions.Row in
            let height = heights[id] ?? 100
            defer { y += height }
            return ChatRowPositions.Row(id: "r\(id)", minY: y, maxY: y + height)
        }
        fixture.pin.rows?.update(rows)
        fixture.document.setFrameSize(NSSize(width: fixture.document.frame.width, height: y))
    }

    /// `ids` satırlarını taşıyan, `y`'de okunan liste ve gelen istekler.
    private func makeRowsFixture(_ ids: Range<Int>, readingAt y: CGFloat) -> (Fixture, () -> [ChatScrollPin.EdgeRequest]) {
        let fixture = makeFixture()
        let requests = Box<[ChatScrollPin.EdgeRequest]>([])
        fixture.pin.rows = ChatRowPositions()
        fixture.pin.onNearEdge = { requests.value.append($0) }
        place(ids, in: fixture)
        fixture.scroll(to: y)
        drainMainQueue()
        return (fixture, { requests.value })
    }

    private final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    /// Kullanıcının kaydırması: konum + AppKit'in canlı kaydırma bildirimi.
    private func userScroll(_ fixture: Fixture, to y: CGFloat) {
        fixture.scroll(to: y)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: fixture.scrollView)
        drainMainQueue()
    }

    func testRowsAddedAboveKeepTheReadingPlace() {
        let (fixture, _) = makeRowsFixture(100..<150, readingAt: 230)

        place(90..<150, in: fixture)
        XCTAssertEqual(fixture.offset, 1230, accuracy: 0.5, "10 satır eklendi: okunan satır yerinde")

        // Üstteki bir görsel yüklendi, aynı anda alta mesaj geldi.
        place(90..<155, in: fixture, heights: [92: 340])
        XCTAssertEqual(fixture.offset, 1470, accuracy: 0.5)

        place(90..<155, in: fixture, heights: [92: 340, 130: 900])
        XCTAssertEqual(fixture.offset, 1470, accuracy: 0.5, "okunan yerin altı büyürse liste oynamaz")
    }

    /// Üste eklenen kadar alttan bırakılınca belge boyu değişmez: konum
    /// yerleşimin sonunda (`layout`) uyarlanır.
    func testRowsShiftingWithoutAHeightChangeKeepTheReadingPlace() {
        let (fixture, _) = makeRowsFixture(100..<150, readingAt: 1230)

        // SwiftUI görünümü günceller (`updateNSView`), sonra satırları yerleştirir.
        fixture.pin.needsLayout = true
        place(90..<140, in: fixture)
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(fixture.offset, 2230, accuracy: 0.5)

        // Yerleşim çizimden bir tur önce biterse oturtma onu bekler.
        place(100..<150, in: fixture)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: fixture.scrollView)
        drainMainQueue()
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(fixture.offset, 1230, accuracy: 0.5)
    }

    func testScrollingUpNearTheTopAsksForEarlierRows() {
        let (fixture, requests) = makeRowsFixture(100..<300, readingAt: 5000)
        fixture.pin.hasEarlier = true
        let lookahead = ChatScrollPin.lookahead(visibleHeight: 300)

        userScroll(fixture, to: lookahead + 200)
        XCTAssertEqual(requests(), [], "uç henüz uzakta")

        userScroll(fixture, to: lookahead - 50)
        guard case .earlier(let keepID)? = requests().first else { return XCTFail("istek yok") }
        let lastVisible = 100 + Int((lookahead - 50 + 300) / 100)
        let kept = Int(keepID?.dropFirst() ?? "") ?? 0
        XCTAssertGreaterThan(kept, lastVisible, "ekrandaki satırlar ve payı korunur")
    }

    /// Aşağı kaydırırken üst uç, yukarı kaydırırken alt uç istenmez: az önce
    /// bırakılan satırlar geri çağrılmaz.
    func testOnlyTheEdgeInTheScrollDirectionIsAsked() {
        let (fixture, requests) = makeRowsFixture(100..<115, readingAt: 500)
        fixture.pin.hasEarlier = true
        fixture.pin.hasLater = true

        userScroll(fixture, to: 620)
        XCTAssertFalse(requests().isEmpty)
        XCTAssertTrue(requests().allSatisfy { if case .later = $0 { true } else { false } })

        let before = requests().count
        userScroll(fixture, to: 500)
        XCTAssertGreaterThan(requests().count, before)
        XCTAssertTrue(requests().dropFirst(before).allSatisfy { if case .earlier = $0 { true } else { false } })
    }

    /// Arama / görev çipi listeyi kendisi kaydırır: hedefi sürerken satır eklenmez.
    func testProgrammaticScrollDoesNotAskForRows() {
        let (fixture, requests) = makeRowsFixture(100..<300, readingAt: 5000)
        fixture.pin.hasEarlier = true

        fixture.scroll(to: 50)
        drainMainQueue()

        XCTAssertEqual(requests(), [])
    }

    /// Lastik bantta beklenir; geri dönüş "aşağı" görünse de uç yeniden sorulur.
    func testRowsAreAskedAfterTheRubberBandSettlesAtTheTop() {
        let (fixture, requests) = makeRowsFixture(100..<300, readingAt: 5000)
        fixture.pin.hasEarlier = true
        let center = NotificationCenter.default
        center.post(name: NSScrollView.willStartLiveScrollNotification, object: fixture.scrollView)

        userScroll(fixture, to: -40)
        XCTAssertEqual(requests(), [])

        fixture.scroll(to: 0)
        center.post(name: NSScrollView.didEndLiveScrollNotification, object: fixture.scrollView)
        drainMainQueue()
        XCTAssertFalse(requests().isEmpty)
    }

    /// Ekranı doldurmayan liste kaydırılamaz: eskiler kaydırma beklemeden gelir.
    func testListThatCannotScrollAsksWithoutScrolling() {
        let fixture = makeFixture()
        var requests: [ChatScrollPin.EdgeRequest] = []
        fixture.pin.rows = ChatRowPositions()
        fixture.pin.hasEarlier = true
        fixture.pin.onNearEdge = { requests.append($0) }

        place(100..<103, in: fixture)
        drainMainQueue()

        XCTAssertFalse(requests.isEmpty)
    }

    /// Listenin sonu sohbetin sonu değilse dibe sabitlenmez: alttan gelen
    /// satırlar okunan yeri kaydırmaz.
    func testBottomOfAPartialListIsNotPinned() {
        let (fixture, _) = makeRowsFixture(100..<150, readingAt: 1000)
        fixture.pin.hasLater = true

        fixture.scroll(to: fixture.bottomOffset)
        XCTAssertFalse(fixture.pin.isPinned)
        let offset = fixture.offset
        place(100..<170, in: fixture)
        XCTAssertEqual(fixture.offset, offset, accuracy: 0.5)

        fixture.pin.hasLater = false
        fixture.pin.pin()
        XCTAssertTrue(fixture.pin.isPinned)
        XCTAssertEqual(fixture.offset, fixture.bottomOffset, accuracy: 0.5)
    }

    // MARK: - Hesap

    func testDistanceAndBottomOrigin() {
        let visible = CGRect(x: 0, y: 600, width: 400, height: 300)
        XCTAssertEqual(
            ChatScrollPin.distanceToBottom(documentHeight: 1000, visible: visible, bottomInset: 0, isFlipped: true),
            100
        )
        XCTAssertEqual(
            ChatScrollPin.bottomOriginY(
                documentHeight: 1000, visibleHeight: 300, insets: NSEdgeInsetsZero, isFlipped: true
            ),
            700
        )
        XCTAssertEqual(
            ChatScrollPin.bottomOriginY(
                documentHeight: 120, visibleHeight: 300, insets: NSEdgeInsetsZero, isFlipped: true
            ),
            0,
            "görünen alandan kısa içerik en üstte durur"
        )
    }

    // MARK: - SwiftUI ScrollView ile

    @Observable
    final class Rows {
        var count = 40
    }

    private struct List: View {
        let rows: Rows
        let onPinnedChange: (Bool) -> Void

        var body: some View {
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(0..<rows.count, id: \.self) { index in
                        Text("row \(index)").frame(height: 30)
                    }
                }
                .background { ChatScrollPin(pinRequest: 0, onPinnedChange: onPinnedChange) }
            }
            .defaultScrollAnchor(.bottom)
        }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        for subview in view.subviews {
            if let found = scrollView(in: subview) { return found }
        }
        return nil
    }

    private func distanceToBottom(_ scrollView: NSScrollView) -> CGFloat {
        ChatScrollPin.distanceToBottom(
            documentHeight: scrollView.documentView?.frame.height ?? 0,
            visible: scrollView.contentView.bounds,
            bottomInset: scrollView.contentInsets.bottom,
            isFlipped: scrollView.documentView?.isFlipped ?? true
        )
    }

    /// Gerçek SwiftUI `ScrollView`'unda: bileşen kaydırma görünümünü bulur,
    /// dipteyken eklenen satırlarla kayar, yukarıdayken yerinde kalır.
    func testFollowsAppendedRowsInASwiftUIScrollView() throws {
        let rows = Rows()
        var pinned = true
        let frame = NSRect(x: 0, y: 0, width: 300, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: List(rows: rows, onPinnedChange: { pinned = $0 }))
        host.frame = frame
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        drainMainQueue()

        let scrollView = try XCTUnwrap(scrollView(in: host), "SwiftUI ScrollView bir NSScrollView'dur")
        XCTAssertLessThanOrEqual(distanceToBottom(scrollView), ChatScrollPin.rearmDistance)

        rows.count = 80
        drainMainQueue()
        host.layoutSubtreeIfNeeded()
        drainMainQueue()
        XCTAssertGreaterThan(scrollView.documentView?.frame.height ?? 0, 300 * 4, "içerik büyüdü")
        XCTAssertLessThanOrEqual(distanceToBottom(scrollView), ChatScrollPin.rearmDistance, "dipte kaldı")
        XCTAssertTrue(pinned)

        // Yukarı çık: yeni satırlar artık yeri kaydırmaz.
        let clip = scrollView.contentView
        let isFlipped = scrollView.documentView?.isFlipped ?? true
        let upY = isFlipped ? clip.bounds.origin.y - 600 : clip.bounds.origin.y + 600
        clip.scroll(to: NSPoint(x: 0, y: upY))
        scrollView.reflectScrolledClipView(clip)
        drainMainQueue()
        XCTAssertFalse(pinned)

        rows.count = 120
        drainMainQueue()
        host.layoutSubtreeIfNeeded()
        drainMainQueue()
        XCTAssertGreaterThan(distanceToBottom(scrollView), 600, "okunan yerde kaldı")
    }
}
