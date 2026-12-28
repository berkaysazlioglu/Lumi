import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// `editQueue`'nun yarışı: kullanıcı `Edit`'e basarken Claude kuyruktaki mesajı
/// teslim alır. ↑ artık kuyruğu değil geçmişi getirir — çoğu kez az önce teslim
/// edilen mesajın kendisini. Transkript izleniyorsa mesaj `pop` kaydı olmadan
/// kuyruktan düşmüştür: kutu silinir, taslağa hiçbir şey gelmez. Ekrana ancak
/// mesaj transkripte göre hâlâ kuyruktayken güvenilir.
@MainActor
final class TerminalChatQueueEditDeliveredTests: XCTestCase {
    private static let up = "\u{1B}[A"

    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var screens: FakeTerminalScreens!
    private var store: TerminalChatStore!
    private var id: TerminalID!
    /// ↑ basılınca kutuda beliren metin (kuyruk ya da geçmişteki mesaj).
    private var broughtByUp = ""
    /// ↑'dan sonra transkripte düşen kayıtlar (teslim / geri alma haberi).
    private var newsAfterUp: [TerminalChatQueueOperation] = []

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        screens = FakeTerminalScreens()
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: RecordingScheduler(), screens: screens
        )
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid",
            launchedClaudeDirectly: true, provider: .claude
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        show(ClaudeScreens.prompt(""))
        store.toggle(id)
        terminals.apply(.statusChanged(id, .working))
        service.onWrite = { [unowned self] _, keys in
            if keys == Self.up { show(ClaudeScreens.prompt(broughtByUp)) }
            if keys.contains("\u{15}") { show(ClaudeScreens.prompt("")) }
        }
        // `popQueue` doğrulamayı beklerken ekranın satırlarını yoklar: transkript o arada ilerler.
        screens.onRead = { [unowned self] _ in
            if written.contains(Self.up), !newsAfterUp.isEmpty {
                let records = newsAfterUp.enumerated().map { index, operation in
                    TerminalTranscriptRecord(id: "n\(index)", role: .system, timestamp: nil, parts: [.queue(operation)])
                }
                newsAfterUp = []
                store.apply(.append(records), to: id)
            }
            return screens.lines[id] ?? []
        }
    }

    private var composer: TerminalChatComposer { store.composer(for: id) }
    private var written: [String] { service.writtenTexts.map(\.1) }
    private var writtenAfterUp: [String] { Array(written.drop { $0 != Self.up }.dropFirst()) }
    private var prompt: TerminalPromptLine { ClaudePromptScreen.promptLine(in: screens.screen(id)) }

    private func show(_ screen: TerminalScreen) {
        screens.styled[id] = screen
        screens.lines[id] = screen.lines
    }

    private func enqueue(_ texts: [String]) {
        store.apply(.append(texts.enumerated().map { index, text in
            TerminalTranscriptRecord(id: "q\(index)", role: .system, timestamp: .distantFuture, parts: [.queue(.enqueue(text))])
        }), to: id)
    }

    /// İncelemenin senaryosu: ↑ teslim edilen mesajın kendisini geçmişten getirdi.
    func testADeliveredMessageRecalledFromHistoryIsNotRestored() async {
        enqueue(["sıradaki mesaj"])
        broughtByUp = "sıradaki mesaj"
        newsAfterUp = [.dequeue]
        composer.setDraft("yarım")

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "yarım", "teslim edilen mesaj taslağa ikinci kez gelmez")
        XCTAssertEqual(composer.notice, TerminalChatStore.deliveredQueueNotice)
        XCTAssertEqual(prompt, .empty, "geçmişten gelen metin kutuda bırakılmaz")
        XCTAssertEqual(store.session(for: id)?.queue, [])
    }

    /// Daha eski bir mesaj da "terminaldeki gönderilmemiş metin" diye taslağa yazılmaz.
    func testAnOlderRecalledMessageIsClearedNotMovedToTheDraft() async {
        enqueue(["sıradaki mesaj"])
        broughtByUp = "çok önce gönderilmiş başka bir mesaj"
        newsAfterUp = [.remove("sıradaki mesaj")]
        composer.setDraft("yarım")

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "yarım")
        XCTAssertEqual(composer.notice, TerminalChatStore.deliveredQueueNotice)
        XCTAssertEqual(prompt, .empty)
    }

    /// Çip olarak görünen eski mesaj kutuda kalırsa sonraki gönderimler takılırdı.
    func testARecalledChipIsClearedSoLaterSendsAreNotBlocked() async {
        enqueue(["çok uzun bir mesaj"])
        broughtByUp = "[Pasted text #1 +20 lines]"
        newsAfterUp = [.dequeue]

        await store.editQueue(id)

        XCTAssertEqual(prompt, .empty)
        XCTAssertEqual(composer.notice, TerminalChatStore.deliveredQueueNotice)
    }

    /// Geçmişten gelen mesaj kuyruktakinden uzun olabilir: kuyruktakinin boyuna göre
    /// sayılmış ⌃U'lar yetmezdi. Kutu boşaldığı görülene dek silinir.
    func testALongerRecalledMessageIsClearedCompletely() async {
        var rows = (1...40).map { "eski satır \($0)" }
        service.onWrite = { [unowned self] _, keys in
            if keys.contains("\u{15}") { rows.removeLast(min(rows.count, keys.filter { $0 == "\u{15}" }.count)) }
            show(ClaudeScreens.prompt(rows.joined(separator: "\n  ")))
        }
        enqueue(["kısa"])
        newsAfterUp = [.dequeue]

        await store.editQueue(id)

        XCTAssertEqual(prompt, .empty)
        XCTAssertEqual(composer.draft, "")
        XCTAssertEqual(composer.notice, TerminalChatStore.deliveredQueueNotice)
    }

    /// Silinirken izin menüsü açıldı: tuşlar ona yazılmaz.
    func testClearingARecalledMessageStopsAtADialog() async {
        service.onWrite = { [unowned self] _, keys in
            show(keys == Self.up ? ClaudeScreens.prompt("eski mesaj") : ClaudeScreens.permission())
        }
        enqueue(["sıradaki mesaj"])
        newsAfterUp = [.dequeue]

        await store.editQueue(id)

        XCTAssertEqual(writtenAfterUp.count, 1, "menü açılınca silme durur")
    }

    func testNothingIsTypedWhenADeliveredQueueLeftThePromptEmpty() async {
        enqueue(["sıradaki mesaj"])
        broughtByUp = ""
        newsAfterUp = [.dequeue]

        await store.editQueue(id)

        XCTAssertEqual(writtenAfterUp, [])
        XCTAssertEqual(composer.notice, TerminalChatStore.deliveredQueueNotice)
    }

    /// İlki teslim edildi, ikincisi ↑ ile kutuya geldi ama haberi gecikti: yalnız
    /// hâlâ kuyrukta olan geri alınır.
    func testOnlyTheMessageStillQueuedIsRescued() async {
        enqueue(["birinci", "ikinci"])
        broughtByUp = "ikinci"
        newsAfterUp = [.dequeue]

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "ikinci")
        XCTAssertEqual(composer.notice, TerminalChatStore.unconfirmedPopNotice)
        XCTAssertEqual(prompt, .empty)
    }

    /// Transkript susarken ekrandan kurtarılan mesajın doğrulanmadığı söylenir.
    func testARescueTheTranscriptDidNotConfirmSaysSo() async {
        enqueue(["sıradaki mesaj"])
        broughtByUp = "sıradaki mesaj"

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "sıradaki mesaj")
        XCTAssertEqual(composer.notice, TerminalChatStore.unconfirmedPopNotice)
    }
}
