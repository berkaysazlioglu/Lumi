import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Claude'un kuyruğunu düzenleme (`editQueue`): ↑ mesajları kutuya alır, geri
/// almayı transkript doğrular. Transkript yalnız chat ekrandayken izlenir;
/// doğrulama gelmediğinde kutu körlemesine silinmez — önce ekrandan okunur.
@MainActor
final class TerminalChatQueueEditRecoveryTests: XCTestCase {
    private static let up = "\u{1B}[A"

    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var screens: FakeTerminalScreens!
    private var store: TerminalChatStore!
    private var id: TerminalID!
    /// ↑ basılınca Claude'un kutuya koyduğu metin.
    private var poppedIntoPrompt = ""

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
        // Tuşlara tepki veren kutu: ↑ kuyruğu getirir, ⌃U siler.
        service.onWrite = { [unowned self] _, keys in
            if keys == Self.up { show(ClaudeScreens.prompt(poppedIntoPrompt)) }
            if keys.contains("\u{15}") { show(ClaudeScreens.prompt("")) }
        }
    }

    private var composer: TerminalChatComposer { store.composer(for: id) }
    private var written: [String] { service.writtenTexts.map(\.1) }
    private var writtenAfterUp: [String] { Array(written.drop { $0 != Self.up }.dropFirst()) }

    private func show(_ screen: TerminalScreen) {
        screens.styled[id] = screen
        screens.lines[id] = screen.lines
    }

    private func enqueue(_ texts: [String]) {
        store.apply(.append(texts.enumerated().map { index, text in
            TerminalTranscriptRecord(id: "q\(index)", role: .system, timestamp: .distantFuture, parts: [.queue(.enqueue(text))])
        }), to: id)
    }

    /// Bulgunun senaryosu: ↑ kuyruğu kutuya aldı ama haberi transkripte düşmedi
    /// (chat o arada ekrandan çıktı). Mesaj taslağa gelir, kaybolmaz.
    func testAnUnconfirmedPopStillReturnsTheQueuedMessage() async {
        enqueue(["sıradaki mesaj"])
        poppedIntoPrompt = "sıradaki mesaj"
        composer.setDraft("yarım")

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "sıradaki mesaj\nyarım")
        XCTAssertEqual(ClaudePromptScreen.promptLine(in: screens.screen(id)), .empty, "terminaldeki kopya silindi")
        XCTAssertNotEqual(composer.notice, "Claude already picked up the queued message.")
    }

    /// Kutuda tanınmayan ama okunabilen metin: silinmeden önce taslağa alınır.
    func testUnrecognizedReadableTextIsMovedToTheDraftBeforeClearing() async {
        enqueue(["sıradaki mesaj"])
        poppedIntoPrompt = "bambaşka bir metin"
        composer.setDraft("yarım")

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "yarım\nbambaşka bir metin")
        XCTAssertEqual(ClaudePromptScreen.promptLine(in: screens.screen(id)), .empty)
    }

    /// Uzun yapıştırma çip olarak görünür: metni okunamaz, bu yüzden silinmez.
    func testUnreadableTextIsLeftInTheTerminal() async {
        enqueue(["çok uzun bir mesaj"])
        poppedIntoPrompt = "[Pasted text #1 +20 lines]"
        composer.setDraft("yarım")

        await store.editQueue(id)

        XCTAssertEqual(writtenAfterUp, [], "kutuya dokunulmadı")
        XCTAssertEqual(composer.draft, "yarım")
        XCTAssertEqual(composer.notice, "The queued message is in the terminal prompt now — edit or send it there.")
    }

    /// ↑ hiçbir şey getirmediyse mesaj teslim edilmiştir; silinecek bir şey yoktur.
    func testAnEmptyPromptMeansTheMessageWasDelivered() async {
        enqueue(["sıradaki mesaj"])
        poppedIntoPrompt = ""

        await store.editQueue(id)

        XCTAssertEqual(writtenAfterUp, [])
        XCTAssertEqual(composer.notice, "Claude already picked up the queued message.")
    }

    /// ↑'dan sonra bir diyalog çizildiyse hiçbir tuş yazılmaz.
    func testNothingIsTypedIntoADialogThatAppeared() async {
        enqueue(["sıradaki mesaj"])
        service.onWrite = { [unowned self] _, keys in
            if keys == Self.up { show(ClaudeScreens.permission()) }
        }

        await store.editQueue(id)

        XCTAssertEqual(writtenAfterUp, [])
        XCTAssertNotNil(composer.notice)
    }

    /// Transkript doğruladıysa eski yol aynen işler.
    func testAConfirmedPopRestoresFromTheTranscript() async {
        enqueue(["sıradaki mesaj"])
        poppedIntoPrompt = "sıradaki mesaj"
        // `popQueue` doğrulamayı beklerken ekranın satırlarını yoklar: haber o arada düşer.
        screens.onRead = { [unowned self] _ in
            if written.contains(Self.up), store.sessions[id]?.popped.isEmpty == true {
                store.apply(.append([
                    TerminalTranscriptRecord(id: "p0", role: .system, timestamp: nil, parts: [.queue(.pop("sıradaki mesaj"))]),
                ]), to: id)
            }
            return screens.lines[id] ?? []
        }

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "sıradaki mesaj")
        XCTAssertEqual(store.session(for: id)?.queue, [])
        XCTAssertEqual(Set(writtenAfterUp.joined()), ["\u{15}"], "doğrulanan geri almada kutu eski yoldan silinir")
        XCTAssertNil(composer.notice)
    }
}
