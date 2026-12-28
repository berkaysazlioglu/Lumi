import Foundation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Karar 192: chat composer'ından PTY'ye gönderim — sıra, bekleme, güvenlik
/// kapıları, pending echo, Stop ve ekler. Beklemeler fake zamanlayıcıyla anlık.
@MainActor
final class TerminalChatComposerTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var images: FakeTerminalChatImages!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(),
            claudeSessionID: "sid", provider: .claude
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        images = FakeTerminalChatImages()
        scheduler = RecordingScheduler()
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: images, scheduler: scheduler
        )
        store.toggle(id)
    }

    private var written: [String] { service.writtenTexts.map(\.1) }

    func testSendWritesImagePathsThenBracketedTextThenSeparateEnter() async {
        let composer = store.composer(for: id)
        composer.draft = "  çok\nsatırlı  "
        store.addAttachments(paths: ["/tmp/My Shot.png"], to: id)
        await store.send(id)
        XCTAssertEqual(written, ["'/tmp/My Shot.png'", PromptInjection.encodePaste("çok\nsatırlı"), "\r"])
        XCTAssertEqual(scheduler.sleeps, [TerminalChatStore.imageSettle, TerminalChatStore.submitSettle])
        XCTAssertEqual(composer.draft, "")
        XCTAssertEqual(composer.attachments, [])
        XCTAssertEqual(store.session(for: id)?.pendingEntries.map(\.text), ["çok\nsatırlı"])
        XCTAssertEqual(store.session(for: id)?.pendingEntries.first?.images.first?.candidatePaths, ["/tmp/My Shot.png"])
    }

    func testTextOnlySendHasNoImageStep() async {
        store.composer(for: id).draft = "selam"
        await store.send(id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("selam"), "\r"])
        XCTAssertEqual(scheduler.sleeps, [TerminalChatStore.submitSettle])
    }

    func testSlashCommandIsSentButNotEchoed() async {
        store.composer(for: id).draft = "/clear"
        await store.send(id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("/clear"), "\r"])
        XCTAssertEqual(store.session(for: id)?.pending, [])
    }

    func testNothingIsWrittenWhenClaudeIsNotRunning() async {
        terminals.apply(.providerChanged(id, nil))
        store.composer(for: id).draft = "rm -rf build"
        await store.send(id)
        XCTAssertEqual(written, [])
        XCTAssertEqual(store.composer(for: id).draft, "rm -rf build", "taslak korunur")
    }

    func testNothingIsWrittenWhileADecisionIsPending() async {
        terminals.apply(.awaitingDecisionChanged(id, true))
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        store.composer(for: id).draft = "1"
        await store.send(id)
        XCTAssertEqual(written, [])
    }

    func testForegroundProcessHasTheLastWord() async {
        service.claudeForeground[id] = false
        store.composer(for: id).draft = "ls"
        await store.send(id)
        XCTAssertEqual(written, [])
        XCTAssertNotNil(store.composer(for: id).notice)
        XCTAssertEqual(store.composer(for: id).draft, "ls")
    }

    func testDecisionAppearingDuringTheSettleWithholdsTheEnter() async {
        let terminals = self.terminals!
        let id = self.id!
        scheduler.onSleep = { await MainActor.run { terminals.apply(.awaitingDecisionChanged(id, true)) } }
        store.composer(for: id).draft = "devam"
        await store.send(id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("devam")], "CR izin menüsünü cevaplamaz")
        XCTAssertEqual(store.session(for: id)?.pending, [], "yarıda kalan gönderimin balonu düşer")
        XCTAssertNotNil(store.composer(for: id).notice)
    }

    func testStopSendsEscOnlyWhileWorking() {
        store.stop(id)
        XCTAssertEqual(written, [])
        terminals.apply(.statusChanged(id, .working))
        store.stop(id)
        XCTAssertEqual(written, ["\u{1B}"])
        XCTAssertTrue(store.composer(for: id).isStopping, "tur durana dek `Stopping…`")
    }

    /// Karar 211: görsel olmayan dosyalar da eklenir.
    func testAttachmentsAcceptAnyFileUpToTheLimit() {
        store.addAttachments(paths: ["/a.png", "/notes.txt"], to: id)
        let composer = store.composer(for: id)
        XCTAssertEqual(composer.attachments.map(\.isImage), [true, false])
        XCTAssertNil(composer.notice)
        store.addAttachments(paths: (0..<20).map { "/s\($0).jpg" }, to: id)
        XCTAssertEqual(composer.attachments.count, TerminalChatComposer.maxAttachments)
        XCTAssertNotNil(composer.notice)
        store.removeAttachment(composer.attachments[0].id, from: id)
        XCTAssertEqual(composer.attachments.count, TerminalChatComposer.maxAttachments - 1)
    }

    func testPastedImageIsStoredAndAttached() async {
        await store.addPastedImage(Data([1, 2, 3]), to: id)
        XCTAssertEqual(images.stored, [Data([1, 2, 3])])
        XCTAssertEqual(store.composer(for: id).attachments.map(\.path), ["/tmp/lumi-test-attachments/pasted-1.png"])
        images.failStore = true
        await store.addPastedImage(Data([4]), to: id)
        XCTAssertNotNil(store.composer(for: id).notice)
    }

    func testImageOnlyMessageIsSendable() async {
        store.addAttachments(paths: ["/x.png"], to: id)
        await store.send(id)
        XCTAssertEqual(written, ["/x.png", "\r"])
    }
}

/// Beklemeyi kaydeder, beklemez; isteğe bağlı her beklemede bir yan etki koşar.
final class RecordingScheduler: KeystrokeScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Duration] = []
    private var holding = 0
    var onSleep: (@Sendable () async -> Void)?
    /// Bu süre dolmaz: görev iptal edilene kadar uyur.
    var held: Duration?

    var sleeps: [Duration] { lock.withLock { recorded } }
    var isHolding: Bool { lock.withLock { holding > 0 } }

    func sleep(_ duration: Duration) async throws {
        lock.withLock { recorded.append(duration) }
        await onSleep?()
        guard duration == held else { return }
        lock.withLock { holding += 1 }
        try await withTaskCancellationHandler {
            try await Task.sleep(for: .seconds(3_600))
        } onCancel: {
            lock.withLock { holding -= 1 }
        }
    }
}
