import AppKit
import LumiKit
@testable import LumiState
import SwiftUI
import XCTest
@testable import LumiUI

/// Karar 207: chat listesi açıldığında içerik görünür ve dipte durur — satır
/// yükseklikleri ne kadar değişken olursa olsun.
///
/// Eski `LazyVStack` listesi, sondaki mesajlar çok uzun olduğunda belge
/// yüksekliğini gerçeğin birkaç katı tahmin ediyor, liste o hayali belgenin
/// dibine oturuyor ve ekran kaydırılana kadar BOŞ kalıyordu. Bu testler aynı
/// içerik dağılımlarını gerçek bir pencerede çizer ve pikselleri sayar.
@MainActor
final class TerminalChatMessageListLayoutTests: XCTestCase {
    private var shell: ShellContext!
    private var meta: TerminalMeta!

    override func setUp() async throws {
        shell = ShellContext.preview()
        meta = TerminalMeta(id: TerminalID(), name: "claude", repoPath: "/Users/preview/Projects/lumi", createdAt: Date())
    }

    // MARK: - İçerik

    /// Yükseklikleri çok değişken satırlar: çoğu kısa, bazıları yüzlerce
    /// paragraf; kod blokları ve tablolar.
    private func wildEntries(_ count: Int, seed: UInt64) -> [TerminalChatEntry] {
        var state = seed &* 2862933555777941757 &+ 3037000493
        func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        return (0..<count).map { index in
            let roll = next() % 10
            let paragraphs: Int = roll < 5 ? 1 : (roll < 8 ? 6 : Int(20 + next() % 120))
            var body = (0..<paragraphs)
                .map { "Paragraph \($0) of message \(index): the quick brown fox jumps over the lazy dog through `code` and **bold**." }
                .joined(separator: "\n\n")
            if next() % 4 == 0 {
                body += "\n\n```swift\n" + (0..<Int(3 + next() % 40)).map { "let value\($0) = \($0)" }.joined(separator: "\n") + "\n```"
            }
            if next() % 6 == 0 {
                body += "\n\n| a | b | c |\n|---|---|---|\n" + (0..<8).map { "| \($0) | x | y |" }.joined(separator: "\n")
            }
            return TerminalChatEntry(id: "w\(seed)-\(index)", author: roll < 2 ? .user : .assistant, text: body, timestamp: nil)
        }
    }

    private func session(_ entries: [TerminalChatEntry]) -> TerminalChatStore.Session {
        var session = TerminalChatStore.Session()
        session.isOpen = true
        session.isLoaded = true
        session.rawEntries = entries
        session.entries = entries
        session.window = TerminalChatStore.tailWindow(entries)
        return session
    }

    // MARK: - Düzenek

    @MainActor @Observable
    final class Model {
        var session: TerminalChatStore.Session
        init(_ session: TerminalChatStore.Session) { self.session = session }
    }

    private struct Host: View {
        let meta: TerminalMeta
        let model: Model
        let store: TerminalChatStore

        var body: some View {
            Group {
                if model.session.entries.isEmpty {
                    LumiSpinner(color: Theme.Chat.textMuted)
                } else {
                    TerminalChatMessageList(
                        meta: meta, session: model.session, store: store,
                        documents: store.documents(for: meta.id), scrollToBottomRequest: 0, revealRequest: nil
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.Chat.background)
        }
    }

    private struct Stage {
        let window: NSWindow
        let hosting: NSView
        let model: Model
    }

    private func stage(_ session: TerminalChatStore.Session, size: NSSize = NSSize(width: 900, height: 700)) -> Stage {
        let model = Model(session)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        window.contentView = container
        let hosting = NSHostingView(
            rootView: Host(meta: meta, model: model, store: shell.terminalChat).environment(\.shell, shell)
        )
        hosting.frame = NSRect(origin: .zero, size: size)
        container.addSubview(hosting)
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        return Stage(window: window, hosting: hosting, model: model)
    }

    private func settle(_ interval: TimeInterval = 0.25) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    /// Koşul sağlanana kadar run loop'u döndürür (en çok 5 sn).
    private func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews {
            if let scroll = scrollView(in: subview) { return scroll }
        }
        return nil
    }

    /// Zeminden farklı piksellerin oranı: boş ekranda sıfıra yakındır.
    private func inkRatio(_ view: NSView) throws -> Double {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let background = try XCTUnwrap(rep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        var ink = 0
        var total = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 4) {
                total += 1
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let delta = abs(color.redComponent - background.redComponent)
                    + abs(color.greenComponent - background.greenComponent)
                    + abs(color.blueComponent - background.blueComponent)
                if delta > 0.12 { ink += 1 }
            }
        }
        return Double(ink) / Double(max(total, 1))
    }

    /// İçeriğin sonu ile görünen alanın alt kenarı arasındaki mesafe.
    private func bottomGap(_ view: NSView) throws -> CGFloat {
        let scroll = try XCTUnwrap(scrollView(in: view))
        let document = try XCTUnwrap(scroll.documentView)
        return document.frame.height - scroll.contentView.bounds.maxY
    }

    /// Uzun sohbet ekranı doldurur; birkaç kısa satır ise (CI'ın 1x ekranında
    /// daha da ince çizilir) ancak binde birkaç piksel boyar.
    private static let fullScreenInk = 0.005
    private static let shortChatInk = 0.001

    private func assertShowsTheBottom(
        _ stage: Stage, _ label: String, minInk: Double = fullScreenInk, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertGreaterThan(try inkRatio(stage.hosting), minInk, "\(label): ekran boş", file: file, line: line)
        XCTAssertEqual(try bottomGap(stage.hosting), 0, accuracy: 1, "\(label): liste dipte değil", file: file, line: line)
    }

    // MARK: - Testler

    func testListOpensWithContentAtTheBottomWhateverTheRowHeights() throws {
        for seed in [1, 4, 6] as [UInt64] {
            let stage = stage(session(wildEntries(200, seed: seed)))
            settle()
            try assertShowsTheBottom(stage, "seed \(seed)")
        }
    }

    /// Görünüm önce yükleniyor göstergesiyle doğar, satırlar sonra gelir.
    func testRowsArrivingAfterTheSpinnerAreShown() throws {
        let entries = wildEntries(200, seed: 6)
        let stage = stage(session([]))
        settle(0.1)
        stage.model.session = session(entries)
        settle()
        try assertShowsTheBottom(stage, "spinner → liste")
    }

    /// Kart küçükten büyüğe (grid → maximize) ve büyükten küçüğe geçerken.
    func testResizingTheCardKeepsContentAtTheBottom() throws {
        let entries = wildEntries(200, seed: 1)
        let growing = stage(session(entries), size: NSSize(width: 380, height: 240))
        settle(0.1)
        for step in 1...8 {
            growing.hosting.setFrameSize(NSSize(width: 380 + 65 * step, height: 240 + 57 * step))
            settle(0.016)
        }
        settle()
        try assertShowsTheBottom(growing, "büyüyen kart")

        let shrinking = stage(session(entries))
        settle(0.1)
        for step in 1...8 {
            shrinking.hosting.setFrameSize(NSSize(width: 900 - 65 * step, height: 700 - 57 * step))
            settle(0.016)
        }
        settle()
        try assertShowsTheBottom(shrinking, "küçülen kart")
    }

    /// Dipteyken gelen yeni mesaj listeyi dipte tutar.
    func testNewMessageKeepsThePinnedListAtTheBottom() throws {
        var entries = wildEntries(200, seed: 4)
        let stage = stage(session(entries))
        settle()
        entries.append(TerminalChatEntry(
            id: "new", author: .assistant,
            text: (0..<30).map { "new line \($0)" }.joined(separator: "\n\n"), timestamp: nil
        ))
        stage.model.session = session(entries)
        settle()
        try assertShowsTheBottom(stage, "yeni mesaj")
    }

    /// Karar 214: tur animasyonla açılıp katlanırken (satırlar araya girer /
    /// çıkar) liste sonunda dipte durur ve satır konumları yerleşimin kendisidir.
    func testUnfoldingATurnWithAnimationSettlesAtTheBottom() throws {
        let entries = wildEntries(60, seed: 1).filter { $0.text.count < 2_000 }
        let answer = TerminalChatEntry(id: "answer", author: .assistant, text: "Done.", timestamp: nil, turnID: "t")
        let work = (0..<30).map { index in
            TerminalChatEntry(
                id: "work\(index)", author: .assistant, text: "", timestamp: nil, kind: .tools,
                tools: [TerminalChatToolCall(id: "c\(index)", name: "Read", label: "a.swift", category: .read, isFinished: true)],
                turnID: "t"
            )
        }
        let stage = stage(session(entries + [answer]))
        settle()
        for rows in [entries + work + [answer], entries + [answer]] {
            withAnimation(Theme.Chat.turnFold) { stage.model.session = session(rows) }
            settle(0.6)
            try assertShowsTheBottom(stage, "\(rows.count) satır")
            let positions = try XCTUnwrap(pinView(in: stage.hosting)?.rows?.snapshot.rows)
            XCTAssertEqual(positions.last?.id, "answer")
            for (above, below) in zip(positions, positions.dropFirst()) {
                XCTAssertGreaterThanOrEqual(below.minY, above.maxY, "\(below.id) bir üsttekinin altında")
            }
        }
    }

    private func shortEntries(_ count: Int) -> [TerminalChatEntry] {
        (0..<count).map { TerminalChatEntry(id: "s\($0)", author: .assistant, text: "Kısa cevap \($0).", timestamp: nil) }
    }

    /// Karar 209: ekrandan kısa sohbet büyürken liste hiçbir an son konumunun
    /// ötesine kaymaz. Eskiden SwiftUI'ın dibe yaslaması (negatif konum) ile
    /// `ChatScrollPin`'in hedefi (0) çekişiyor, liste içeriğin ötesine sıçrıyordu.
    func testShortChatGrowsWithoutJumpingPastItsEnd() throws {
        let stage = stage(session(shortEntries(2)))
        settle()
        let clip = try XCTUnwrap(scrollView(in: stage.hosting)).contentView
        var highest = -CGFloat.infinity
        let token = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: nil
        ) { _ in MainActor.assumeIsolated { highest = max(highest, clip.bounds.minY) } }
        defer { NotificationCenter.default.removeObserver(token) }

        for count in [3, 5, 8] {
            stage.model.session = session(shortEntries(count))
            settle(0.1)
        }

        XCTAssertLessThanOrEqual(max(highest, clip.bounds.minY), clip.bounds.minY + 1, "liste son konumunun ötesine sıçradı")
        try assertShowsTheBottom(stage, "kısa sohbet", minInk: Self.shortChatInk)
    }

    /// Kısa sohbet kutunun hemen üstünde durur ve ekranı aşınca dipte kalır.
    func testChatGrowingPastTheViewportStaysAtTheBottom() throws {
        let stage = stage(session(shortEntries(2)))
        settle()
        // İki satırda piksel eşiği anlamsız: yalnız konuma bakılır.
        XCTAssertEqual(try bottomGap(stage.hosting), 0, accuracy: 1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(scrollView(in: stage.hosting)?.contentView.bounds.minY), 0, "konum negatif olmaz")

        stage.model.session = session(shortEntries(60))
        settle()
        try assertShowsTheBottom(stage, "ekranı aştı")
    }

    // MARK: - Kaydırdıkça yükleme (karar 210)

    /// Listeyi gerçek store'dan çizer: kaydırma pencereyi gerçekten taşır.
    private struct StoreHost: View {
        let meta: TerminalMeta
        let store: TerminalChatStore
        var revealRequest: TerminalChatRevealRequest?

        var body: some View {
            TerminalChatMessageList(
                meta: meta, session: store.session(for: meta.id) ?? TerminalChatStore.Session(), store: store,
                documents: store.documents(for: meta.id), scrollToBottomRequest: 0, revealRequest: revealRequest
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.Chat.background)
        }
    }

    @MainActor
    private struct ScrollStage {
        let store: TerminalChatStore
        let id: TerminalID
        let pin: ChatScrollPin.PinView
        let scroll: NSScrollView

        var session: TerminalChatStore.Session { store.session(for: id) ?? TerminalChatStore.Session() }
        /// Ekranın en üstündeki satır ve ekrandaki yeri.
        var topRow: (id: String, y: CGFloat)? {
            let origin = scroll.contentView.bounds.minY
            return pin.rows?.snapshot.firstRow(below: origin - pin.rowsTop).map { ($0.id, $0.minY - origin) }
        }
        func y(of id: String) -> CGFloat? {
            pin.rows?.snapshot.row(id: id).map { $0.minY - scroll.contentView.bounds.minY }
        }
    }

    private func pinView(in view: NSView) -> ChatScrollPin.PinView? {
        if let pin = view as? ChatScrollPin.PinView { return pin }
        for subview in view.subviews {
            if let pin = pinView(in: subview) { return pin }
        }
        return nil
    }

    private func scrollStage(_ entries: [TerminalChatEntry]) throws -> ScrollStage {
        let store = shell.terminalChat
        store.sessions[meta.id] = session(entries)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: StoreHost(meta: meta, store: store).environment(\.shell, shell))
        window.contentView = hosting
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        settle()
        return ScrollStage(
            store: store, id: meta.id, pin: try XCTUnwrap(pinView(in: hosting)), scroll: try XCTUnwrap(scrollView(in: hosting))
        )
    }

    /// Kullanıcı `delta` kadar kaydırır; en üstteki satır tam o kadar oynamalı.
    private func userScroll(_ stage: ScrollStage, by delta: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        let row = try XCTUnwrap(stage.topRow, file: file, line: line)
        let clip = stage.scroll.contentView
        let limit = (stage.scroll.documentView?.frame.height ?? 0) - clip.bounds.height
        let target = min(max(clip.bounds.minY + delta, 0), limit)
        let moved = target - clip.bounds.minY
        clip.scroll(to: NSPoint(x: 0, y: target))
        stage.scroll.reflectScrolledClipView(clip)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: stage.scroll)
        settle(0.03)
        let y = try XCTUnwrap(stage.y(of: row.id), "ekrandaki satır bırakıldı", file: file, line: line)
        XCTAssertEqual(y, row.y - moved, accuracy: 1, "okunan yer kaydı", file: file, line: line)
    }

    /// Yukarı kaydırdıkça eskiler tıklamadan gelir ve okunan satır hiç
    /// oynamaz; pencere sınırlı kalır; aşağı dönünce sohbetin sonuna varılır.
    func testScrollingLoadsRowsAtBothEdgesWithoutMovingTheReader() throws {
        let sentence = String(repeating: "the quick brown fox jumps over the lazy dog ", count: 9)
        let stage = try scrollStage((0..<300).map { index in
            TerminalChatEntry(
                id: "m\(index)", author: index % 5 == 0 ? .user : .assistant,
                text: (0...(index * 7 % 5)).map { "Paragraph \($0) of message \(index): \(sentence)" }.joined(separator: "\n\n"),
                timestamp: nil
            )
        })
        let opened = stage.session.window.range

        var ticks = 0
        while stage.session.laterCount == 0, ticks < 100 {
            try userScroll(stage, by: -650)
            ticks += 1
        }
        XCTAssertLessThan(stage.session.window.range.lowerBound, opened.lowerBound - opened.count, "eskiler kendiliğinden geldi")
        XCTAssertGreaterThan(stage.session.laterCount, 0, "uzaktaki yeniler bırakıldı")
        XCTAssertLessThanOrEqual(
            TerminalChatWindow.weight(of: stage.session.visibleEntries),
            TerminalChatWindow.trimBudget + TerminalChatWindow.stepBudget
        )

        ticks = 0
        while !stage.pin.isPinned, ticks < 100 {
            try userScroll(stage, by: 650)
            ticks += 1
        }
        XCTAssertTrue(stage.pin.isPinned)
        XCTAssertEqual(stage.session.laterCount, 0)
    }

    /// Ayrık pencerenin dibine çarpınca liste sohbetin sonuna akıp gitmez:
    /// SwiftUI'ın dip çapası her gelen adımda konumu yeni sona yazıyordu.
    func testHittingTheEndOfAPartialListDoesNotRunToTheEndOfTheChat() throws {
        let stage = try scrollStage(wildEntries(600, seed: 4))
        stage.store.reveal(entryID: "w4-100", in: stage.id)
        settle(0.1)
        XCTAssertGreaterThan(stage.session.laterCount, 300)

        try userScroll(stage, by: 1_000_000)
        settle(0.2)
        XCTAssertGreaterThan(stage.session.laterCount, 300, "yalnız sıradaki adımlar geldi")
        XCTAssertFalse(stage.pin.isPinned)
    }

    /// Arama pencerenin dışındaki eşleşmeye gider: satır eklenirken okunan yeri
    /// korumak, aramanın kaydırmasını hedefinden şaşırtmaz.
    func testSearchLandsOnAMatchOutsideTheWindow() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere kaydırması güvenilir değil")
        for matchIndex in [20, 200] {
            var entries = wildEntries(300, seed: 1)
            entries[matchIndex] = TerminalChatEntry(id: "match", author: .user, text: "iğne", timestamp: nil)
            let stage = try scrollStage(entries)
            XCTAssertLessThan(matchIndex, stage.session.window.range.lowerBound)
            try userScroll(stage, by: -60)

            stage.store.openSearch(stage.id)
            stage.store.setSearchText("iğne", for: stage.id)
            waitUntil {
                guard let y = stage.y(of: "match") else { return false }
                return y > 0 && y < stage.scroll.contentView.bounds.height
            }

            let y = try XCTUnwrap(stage.y(of: "match"), "eşleşme \(matchIndex) çizilmedi")
            XCTAssertGreaterThan(y, 0, "eşleşme \(matchIndex) ekranın üstünde")
            XCTAssertLessThan(y, stage.scroll.contentView.bounds.height, "eşleşme \(matchIndex) ekranın altında")
        }
    }

    /// `Jump to bottom`: ayrık pencere sohbetin son sayfasına döner ve dibe oturur.
    func testShowLatestFromAPartialListLandsAtTheBottom() throws {
        let stage = try scrollStage(wildEntries(300, seed: 1))
        stage.store.reveal(entryID: "w1-40", in: stage.id)
        settle(0.1)
        XCTAssertGreaterThan(stage.session.laterCount, 0)

        stage.store.showLatest(stage.id)
        settle(0.05)
        stage.pin.pin()
        settle(0.1)
        let clip = stage.scroll.contentView
        XCTAssertEqual(clip.bounds.maxY, stage.scroll.documentView?.frame.height ?? 0, accuracy: 1)
        XCTAssertTrue(stage.pin.isPinned)
    }

    /// Çizilen satır sayısı pencereyle sınırlıdır: 200 satırlık sohbetin hepsi kurulmaz.
    func testOnlyTheWindowIsBuilt() {
        let entries = wildEntries(200, seed: 6)
        let session = session(entries)
        XCTAssertLessThan(session.visibleEntries.count, 80)
        XCTAssertLessThanOrEqual(
            TerminalChatWindow.weight(of: session.visibleEntries),
            TerminalChatWindow.pageBudget + TerminalChatWindow.weight(of: entries.max { $0.text.count < $1.text.count }!)
        )
    }

    /// Liste tembel yığın kullanmaz — boş ekran hatasının kaynağı.
    func testMessageListIsNotLazy() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/Terminal/Chat/TerminalChatMessageList.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(source.contains("LazyVStack {") || source.contains("LazyVStack("))
    }
}
