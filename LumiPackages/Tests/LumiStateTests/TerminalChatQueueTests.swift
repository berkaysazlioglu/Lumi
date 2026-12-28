import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 214: Lumi'nin tuttuğu mesaj kuyruğu — ne zaman sıraya girer, tur
/// bitince sırayla ve YALNIZ bir kez gider, ne zaman durur.
@MainActor
final class TerminalChatQueueTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        scheduler = RecordingScheduler()
        scheduler.held = TerminalChatStore.turnStartTimeout
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: scheduler
        )
        terminals.onEvent = { [weak store] in store?.terminalChanged($0) }
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid",
            launchedClaudeDirectly: true, provider: .claude
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        store.toggle(id)
        terminals.apply(.statusChanged(id, .working))
    }

    // MARK: - Yardımcılar

    private var composer: TerminalChatComposer { store.composer(for: id) }
    private var queue: TerminalChatQueue { composer.queue }
    private var cards: [String] { queue.messages.map(\.text) }
    /// Yazılan mesajlar (paste sarmalı soyulmuş, `\r` ve tuşlar hariç).
    private var sent: [String] {
        service.writtenTexts.map(\.1).filter { $0.hasPrefix("\u{1B}[200~") }
            .map { $0.replacingOccurrences(of: "\u{1B}[200~", with: "").replacingOccurrences(of: "\u{1B}[201~", with: "") }
    }

    private func enter(_ text: String, alternate: Bool = false) async {
        composer.setDraft(text)
        await store.send(id, alternate: alternate)
    }

    /// Zamanlanmış teslimleri bitene (ya da tur haberi beklenene) kadar bekler.
    private func settle() async {
        while !scheduler.isHolding,
              composer.queueTask != nil || composer.isSending || queue.messages.contains(where: { $0.state == .sending }) {
            await Task.yield()
        }
    }

    private func endTurn(_ status: TerminalStatus = .waitingUnseen) async {
        terminals.apply(.statusChanged(id, status))
        await settle()
    }

    private func startTurn() {
        terminals.apply(.statusChanged(id, .working))
    }

    // MARK: - Sıraya girme

    func testEnterWhileWorkingQueuesInsteadOfWriting() async {
        await enter("bir")
        await enter("iki")
        XCTAssertEqual(cards, ["bir", "iki"])
        XCTAssertEqual(service.writtenTexts.count, 0)
        XCTAssertEqual(composer.draft, "")
        XCTAssertEqual(store.session(for: id)?.pending, [], "kuyruktaki mesaj gönderilmiş görünmez")
    }

    func testAlternateSteersIntoTheRunningTurn() async {
        await enter("şimdi", alternate: true)
        XCTAssertEqual(sent, ["şimdi"])
        XCTAssertEqual(cards, [])
    }

    func testSettingOffReversesBothKeys() async {
        var preferences = TerminalChatPreferences()
        preferences.queuesFollowUps = false
        store.applyPreferences(preferences)
        await enter("yönlendir")
        await enter("beklet", alternate: true)
        XCTAssertEqual(sent, ["yönlendir"])
        XCTAssertEqual(cards, ["beklet"])
    }

    func testSlashCommandsNeverSteer() async {
        await enter("/compact", alternate: true)
        XCTAssertEqual(cards, ["/compact"])
        XCTAssertFalse(store.canSendQueued(queue.messages[0].id, in: id))
        await store.sendQueued(queue.messages[0].id, in: id)
        XCTAssertEqual(sent, [])
    }

    func testIdleEnterSendsDirectly() async {
        await endTurn()
        await enter("selam")
        XCTAssertEqual(sent, ["selam"])
        XCTAssertEqual(cards, [])
    }

    /// Yazmak izin menüsünü cevaplardı: mesaj kaybolmaz, sıraya girer.
    func testMessagesWrittenWhileADecisionIsPendingAreQueued() async {
        terminals.apply(.awaitingDecisionChanged(id, true))
        await enter("sonra")
        await enter("hemen", alternate: true)
        XCTAssertEqual(cards, ["sonra", "hemen"])
        XCTAssertEqual(service.writtenTexts.count, 0)
    }

    // MARK: - Teslim

    func testOneCardPerTurnInOrder() async {
        for text in ["bir", "iki", "üç"] { await enter(text) }
        await endTurn()
        XCTAssertEqual(sent, ["bir"])
        XCTAssertEqual(cards, ["iki", "üç"])
        await settle()
        XCTAssertEqual(sent, ["bir"], "tur başlamadan sıradaki gitmez")
        startTurn()
        await endTurn()
        XCTAssertEqual(sent, ["bir", "iki"])
        startTurn()
        await endTurn()
        XCTAssertEqual(sent, ["bir", "iki", "üç"])
        XCTAssertTrue(queue.isEmpty)
        startTurn()
        await endTurn()
        XCTAssertEqual(sent.count, 3)
    }

    /// Gerçek Codex ile bulundu: çok kısa bir tur, onu açan kartın yazımı
    /// dönmeden biter — bitiş haberi bir daha gelmez, sıra yine de yürümelidir.
    func testATurnThatEndsBeforeTheWriteReturnsAdvancesTheQueue() async {
        for text in ["bir", "iki", "üç"] { await enter(text) }
        let terminals = self.terminals!, id = self.id!
        service.onWrite = { _, text in
            guard text == "\r" else { return }
            terminals.apply(.statusChanged(id, .working))
            terminals.apply(.statusChanged(id, .waitingUnseen))
        }
        await endTurn()
        XCTAssertEqual(sent, ["bir", "iki", "üç"])
        XCTAssertTrue(queue.isEmpty)
    }

    func testAShortFailedTurnStillPauses() async {
        for text in ["bir", "iki"] { await enter(text) }
        let terminals = self.terminals!, id = self.id!
        service.onWrite = { _, text in
            guard text == "\r" else { return }
            terminals.apply(.statusChanged(id, .working))
            terminals.apply(.statusChanged(id, .error))
        }
        await endTurn()
        XCTAssertEqual(sent, ["bir"])
        XCTAssertEqual(queue.pause, .failed)
    }

    /// Tur haberi hiç gelmezse (hook kaçtı) kuyruk sonsuza dek beklemez.
    func testMissingTurnNewsDoesNotHoldTheQueueForever() async {
        scheduler.held = nil
        for text in ["bir", "iki"] { await enter(text) }
        await endTurn()
        XCTAssertEqual(sent, ["bir", "iki"])
        XCTAssertTrue(scheduler.sleeps.contains(TerminalChatStore.turnStartTimeout))
    }

    /// Aynı turun birden çok bitiş haberi (odaklanma, görüldü) kartı ikinci kez yollamaz.
    func testRepeatedIdleStatusesDeliverOnce() async {
        await enter("bir")
        await enter("iki")
        terminals.apply(.statusChanged(id, .waitingUnseen))
        terminals.apply(.statusChanged(id, .waitingSeen))
        terminals.apply(.statusChanged(id, .waitingFocused))
        await settle()
        terminals.apply(.statusChanged(id, .waitingSeen))
        await settle()
        XCTAssertEqual(sent, ["bir"])
        XCTAssertEqual(cards, ["iki"])
    }

    func testAttachmentsTravelWithTheCard() async {
        store.addAttachments(paths: ["/x.png", "/repo/a.txt"], to: id)
        await enter("bak")
        XCTAssertEqual(composer.attachments, [])
        XCTAssertEqual(queue.head?.attachments.map(\.path), ["/x.png", "/repo/a.txt"])
        await endTurn()
        XCTAssertEqual(service.writtenTexts.map(\.1), ["/x.png", PromptInjection.encodePaste("@a.txt bak"), "\r"])
    }

    func testDeliveryDoesNotNeedTheChatToBeOpen() async {
        await enter("arka planda")
        store.toggle(id)
        XCTAssertFalse(store.isOpen(id))
        XCTAssertEqual(cards, ["arka planda"], "chat kapanınca kuyruk durur")
        await endTurn()
        XCTAssertEqual(sent, ["arka planda"])
        store.toggle(id)
        XCTAssertTrue(queue.isEmpty)
    }

    /// Yeni tur oturma payında başladıysa (arka plan görevi bitti) kart onu bekler.
    func testATurnStartingDuringTheSettlePostponesTheCard() async {
        await enter("bir")
        let terminals = self.terminals!, id = self.id!
        scheduler.onSleep = { await MainActor.run { terminals.apply(.statusChanged(id, .working)) } }
        terminals.apply(.statusChanged(id, .waitingUnseen))
        let task = composer.queueTask
        await task?.value
        scheduler.onSleep = nil
        XCTAssertEqual(sent, [])
        XCTAssertEqual(cards, ["bir"])
        await endTurn()
        XCTAssertEqual(sent, ["bir"])
    }

    func testDirectSendGoesBeforeTheWaitingCards() async {
        await enter("bekleyen")
        terminals.apply(.interruptInferred(id))
        await endTurn()
        XCTAssertEqual(sent, [])
        await enter("yeni")
        XCTAssertEqual(sent, ["yeni"])
        XCTAssertNil(queue.pause, "yeni mesaj bekletmeyi kaldırır")
        await settle()
        XCTAssertEqual(sent, ["yeni"], "kart yeni turun bitişini bekler")
        startTurn()
        await endTurn()
        XCTAssertEqual(sent, ["yeni", "bekleyen"])
    }

    // MARK: - Karar

    func testTurnEndWhileADecisionIsPendingHoldsTheCard() async {
        await enter("bir")
        terminals.apply(.awaitingDecisionChanged(id, true))
        await endTurn()
        XCTAssertEqual(sent, [])
        terminals.apply(.awaitingDecisionChanged(id, false))
        await settle()
        XCTAssertEqual(sent, ["bir"])
    }

    /// Boştaki ajanın sorusu sürerken yazılan mesaj: bitecek tur yoktur.
    func testClosingAnIdleAgentsQuestionReleasesTheCard() async {
        await endTurn()
        terminals.apply(.awaitingDecisionChanged(id, true))
        await enter("sonra")
        XCTAssertEqual(cards, ["sonra"])
        terminals.apply(.awaitingDecisionChanged(id, false))
        await settle()
        XCTAssertEqual(sent, ["sonra"])
    }

    /// İzin verildi, tur sürüyor: `working` haberi hemen ardından gelir.
    func testAnsweringAPromptThatResumesTheTurnKeepsTheCardWaiting() async {
        await enter("bir")
        terminals.apply(.statusChanged(id, .waitingUnseen))
        terminals.apply(.awaitingDecisionChanged(id, true))
        terminals.apply(.awaitingDecisionChanged(id, false))
        startTurn()
        await settle()
        XCTAssertEqual(sent, [])
        XCTAssertEqual(cards, ["bir"])
    }

    /// Kart yazılırken izin menüsü açıldı: `\r` gönderilmez, kart kalır ve
    /// kuyruk durur — sonraki tur bitişi onu ikinci kez yazmaz.
    func testDecisionAppearingMidWriteKeepsTheCardAndPauses() async {
        await enter("bir")
        terminals.apply(.statusChanged(id, .waitingUnseen))
        let terminals = self.terminals!, id = self.id!
        let started = Counter()
        scheduler.onSleep = {
            // İlk bekleme oturma payı, ikincisi yazımın içindeki.
            if await started.next() == 2 { await MainActor.run { terminals.apply(.awaitingDecisionChanged(id, true)) } }
        }
        await settle()
        for _ in 0..<20 { await Task.yield() }
        scheduler.onSleep = nil
        XCTAssertEqual(service.writtenTexts.map(\.1), [PromptInjection.encodePaste("bir")], "CR yok")
        XCTAssertEqual(queue.pause, .failed)
        XCTAssertTrue(queue.head?.isFailed == true)
        terminals.apply(.awaitingDecisionChanged(id, false))
        startTurn()
        await endTurn()
        XCTAssertEqual(sent, ["bir"], "kendiliğinden yeniden denenmez")
    }

    // MARK: - Bekletme

    func testStopPausesUntilResume() async {
        await enter("bir")
        store.stop(id)
        XCTAssertEqual(queue.pause, .stopped)
        await endTurn()
        XCTAssertEqual(sent, [])
        store.resumeQueue(id)
        await settle()
        XCTAssertEqual(sent, ["bir"])
    }

    /// Terminalde basılan Esc de aynı sonucu verir (haber durumdan sonra gelir).
    func testInterruptInTheTerminalPausesEvenWhenItArrivesAfterTheStatus() async {
        await enter("bir")
        let terminals = self.terminals!, id = self.id!
        scheduler.onSleep = { await MainActor.run { terminals.apply(.interruptInferred(id)) } }
        await endTurn()
        XCTAssertEqual(sent, [])
        XCTAssertEqual(queue.pause, .stopped)
    }

    func testHooksReportInterruptsAndFailures() async {
        await enter("bir")
        store.noteQueueHook(AgentHookEvent(provider: .codex, terminalID: id, kind: .interrupt))
        XCTAssertEqual(queue.pause, .stopped)
        store.resumeQueue(id)
        store.noteQueueHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .stopFailure))
        XCTAssertEqual(queue.pause, .failed)
        store.sessions[id]?.usageLimit = TerminalChatUsageLimit(resetsAt: Date().addingTimeInterval(60))
        store.noteQueueHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .stopFailure))
        XCTAssertEqual(queue.pause, .usageLimit)
        store.resumeQueue(id)
        store.noteQueueHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .stopFailure, agentID: "alt"))
        XCTAssertNil(queue.pause, "alt ajanın hatası liderin turu değildir")
    }

    func testFailedTurnPauses() async {
        await enter("bir")
        await endTurn(.error)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(queue.pause, .failed)
    }

    func testResumeWhileWorkingWaitsForTheTurn() async {
        await enter("bir")
        store.stop(id)
        store.resumeQueue(id)
        await settle()
        XCTAssertEqual(sent, [])
        await endTurn()
        XCTAssertEqual(sent, ["bir"])
    }

    /// Durdururken yazılan mesaj durmanın ardından ilk gider.
    func testMessageQueuedWhileStoppingRunsFirstAfterTheStop() async {
        await enter("eski")
        let gate = Gate()
        scheduler.onSleep = { await gate.wait() }
        store.stop(id)
        XCTAssertTrue(composer.isStopping)
        await enter("yeni yön")
        XCTAssertEqual(cards, ["yeni yön", "eski"])
        XCTAssertNil(queue.pause)
        scheduler.onSleep = nil
        terminals.apply(.statusChanged(id, .waitingUnseen))
        terminals.apply(.interruptInferred(id))
        await settle()
        await gate.open()
        XCTAssertFalse(composer.isStopping)
        XCTAssertEqual(sent, ["yeni yön"])
        XCTAssertEqual(cards, ["eski"])
    }

    func testAgentLeavingTheTerminalPausesTheQueue() async {
        await enter("bir")
        terminals.apply(.providerChanged(id, nil))
        await endTurn(.idle)
        XCTAssertEqual(service.writtenTexts.count, 0, "metin shell'e düşmez")
        XCTAssertEqual(queue.pause, .stopped)
        terminals.apply(.providerChanged(id, .claude))
        await settle()
        XCTAssertEqual(sent, [], "yeni oturuma kendiliğinden gitmez")
    }

    // MARK: - Yazılamayan mesaj

    func testFailedWriteKeepsTheCardAndRetryWritesItOnce() async {
        service.claudeForeground[id] = false
        await enter("bir")
        await enter("iki")
        await endTurn()
        XCTAssertEqual(service.writtenTexts.count, 0)
        XCTAssertEqual(queue.pause, .failed)
        XCTAssertEqual(queue.messages.map(\.isFailed), [true, false])
        XCTAssertNil(composer.notice, "neden kartta yazar")
        service.claudeForeground[id] = true
        await store.sendQueued(queue.messages[0].id, in: id)
        XCTAssertFalse(service.writtenTexts.contains { $0.1.contains("\u{15}") }, "kullanıcının metni olabilir: körlemesine silinmez")
        XCTAssertEqual(sent, ["bir"])
        XCTAssertEqual(cards, ["iki"])
    }

    func testAFailedDirectSendPausesTheQueue() async {
        await enter("bir")
        store.stop(id)
        await endTurn()
        service.claudeForeground[id] = false
        await enter("yeni")
        XCTAssertEqual(composer.draft, "yeni")
        XCTAssertEqual(queue.pause, .failed)
    }

    // MARK: - Kart eylemleri

    func testSteerSendsThatCardNowAndOnlyOnce() async {
        await enter("bir")
        await enter("iki")
        let second = queue.messages[1].id
        let store = self.store!, id = self.id!
        let presses = (0..<2).map { _ in Task { await store.sendQueued(second, in: id) } }
        for press in presses { await press.value }
        XCTAssertEqual(sent, ["iki"])
        XCTAssertEqual(cards, ["bir"])
        await endTurn()
        XCTAssertEqual(sent, ["iki", "bir"])
    }

    func testSteeringAtTheEndOfTheTurnDoesNotDropTheNextCardIntoIt() async {
        await enter("bir")
        await enter("iki")
        let terminals = self.terminals!, id = self.id!
        scheduler.onSleep = { await MainActor.run { terminals.apply(.statusChanged(id, .waitingUnseen)) } }
        await store.sendQueued(queue.messages[0].id, in: id)
        scheduler.onSleep = nil
        await settle()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(sent, ["bir"], "yönlendirme yeni tur açtı; ikinci kart onu bekler")
        startTurn()
        await endTurn()
        XCTAssertEqual(sent, ["bir", "iki"])
    }

    func testSendAllMergesTheCards() async {
        await enter("bir")
        store.addAttachments(paths: ["/x.png"], to: id)
        await enter("iki")
        await store.sendAllQueued(id)
        XCTAssertEqual(service.writtenTexts.map(\.1), ["/x.png", PromptInjection.encodePaste("bir\n\niki"), "\r"])
        XCTAssertTrue(queue.isEmpty)
    }

    func testSendAllIsBlockedByCommandsEditsAndDecisions() async {
        await enter("bir")
        XCTAssertNil(store.sendAllBlockedReason(id))
        await enter("/clear")
        XCTAssertNotNil(store.sendAllBlockedReason(id))
        store.removeQueued(queue.messages[1].id, in: id)
        store.beginEditingQueued(queue.messages[0].id, in: id)
        XCTAssertNotNil(store.sendAllBlockedReason(id))
        store.cancelQueuedEdit(id)
        terminals.apply(.awaitingDecisionChanged(id, true))
        XCTAssertNotNil(store.sendAllBlockedReason(id))
        await store.sendAllQueued(id)
        XCTAssertEqual(sent, [])
    }

    func testReorderingChangesTheDeliveryOrder() async {
        for text in ["bir", "iki", "üç"] { await enter(text) }
        store.moveQueued(queue.messages[2].id, to: 0, in: id)
        XCTAssertEqual(cards, ["üç", "bir", "iki"])
        store.moveQueued(queue.messages[0].id, by: 1, in: id)
        XCTAssertEqual(cards, ["bir", "üç", "iki"])
        store.moveQueued(queue.messages[0].id, by: -1, in: id)
        XCTAssertEqual(cards, ["bir", "üç", "iki"])
        store.moveQueued(queue.messages[0].id, to: 3, in: id)
        XCTAssertEqual(cards, ["üç", "iki", "bir"])
        await endTurn()
        XCTAssertEqual(sent, ["üç"])
    }

    /// Düzenlenen kart gitmez; kaydedilince yeni hâliyle ve sırasıyla gider.
    func testEditingHoldsTheHeadUntilSaved() async {
        await enter("bir")
        store.beginEditingQueued(queue.messages[0].id, in: id)
        await endTurn()
        XCTAssertEqual(sent, [])
        composer.queue.edit?.text = "  düzeltilmiş  "
        store.saveQueuedEdit(id)
        await settle()
        XCTAssertEqual(sent, ["düzeltilmiş"])
    }

    func testEmptyEditIsNotSaved() async {
        await enter("bir")
        store.beginEditingQueued(queue.messages[0].id, in: id)
        composer.queue.edit?.text = "  "
        store.saveQueuedEdit(id)
        XCTAssertNotNil(queue.edit)
        store.cancelQueuedEdit(id)
        XCTAssertEqual(cards, ["bir"])
    }

    func testDeletingTheHeadBeforeItIsSentSendsTheNextOne() async {
        await enter("bir")
        await enter("iki")
        store.beginEditingQueued(queue.messages[0].id, in: id)
        await endTurn()
        store.removeQueued(queue.messages[0].id, in: id)
        await settle()
        XCTAssertEqual(sent, ["iki"])
    }

    func testClearingRemovesEverything() async {
        await enter("bir")
        await enter("iki")
        store.stop(id)
        store.clearQueue(id)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertNil(queue.pause)
        await endTurn()
        XCTAssertEqual(sent, [])
    }

    // MARK: - Komutlar

    /// `/clear` tur açmaz: sıradaki kart onun bitiş haberini beklemez.
    func testALocalCommandLetsTheNextCardFollow() async {
        await enter("/clear")
        await enter("devam")
        await endTurn()
        XCTAssertEqual(sent, ["/clear", "devam"])
        XCTAssertTrue(scheduler.sleeps.contains(TerminalChatStore.commandSettle))
    }

    /// `/clear` ajanı bir an düşürür; bu bir çıkış değildir.
    func testClearDoesNotPauseTheRest() async {
        await enter("/clear")
        await enter("devam")
        let terminals = self.terminals!, id = self.id!
        scheduler.onSleep = { [scheduler] in
            guard scheduler?.sleeps.last == TerminalChatStore.commandSettle else { return }
            await MainActor.run {
                terminals.apply(.statusChanged(id, .idle))
                terminals.apply(.providerChanged(id, nil))
                terminals.apply(.providerChanged(id, .claude))
                terminals.apply(.claudeSessionIDChanged(id, "yeni"))
            }
        }
        await endTurn()
        XCTAssertEqual(sent, ["/clear", "devam"])
    }

    func testACommandThatStartsATurnHoldsTheNextCard() async {
        await enter("/review")
        await enter("sonra")
        let terminals = self.terminals!, id = self.id!
        scheduler.onSleep = { [scheduler] in
            guard scheduler?.sleeps.last == TerminalChatStore.commandSettle else { return }
            await MainActor.run { terminals.apply(.statusChanged(id, .working)) }
        }
        await endTurn()
        scheduler.onSleep = nil
        XCTAssertEqual(sent, ["/review"])
        await endTurn()
        XCTAssertEqual(sent, ["/review", "sonra"])
    }

    /// Terminalde ekran açan komuttan sonra yazılanlar o ekrana düşerdi.
    func testATerminalScreenCommandPausesTheRest() async {
        await enter("/config")
        await enter("sonra")
        await endTurn()
        XCTAssertEqual(sent, ["/config"])
        XCTAssertEqual(queue.pause, .terminalScreen)
        XCTAssertFalse(store.isOpen(id), "ekran terminalde sürer")
    }

    // MARK: - Kapanış

    func testClosingTheTerminalDropsItsQueue() async {
        await enter("bir")
        terminals.apply(.statusChanged(id, .waitingUnseen))
        let task = composer.queueTask
        terminals.apply(.exited(id, code: 0))
        await task?.value
        XCTAssertEqual(sent, [])
        XCTAssertNil(store.composers[id])
    }

    func testAnotherTerminalsTurnDoesNotMoveThisQueue() async {
        await enter("bir")
        let other = TerminalMeta(
            id: TerminalID(), name: "o", repoPath: "/repo", createdAt: Date(), claudeSessionID: "s2", provider: .claude
        )
        terminals.apply(.spawned(other))
        terminals.apply(.statusChanged(other.id, .working))
        terminals.apply(.statusChanged(other.id, .waitingUnseen))
        await settle()
        XCTAssertEqual(sent, [])
        XCTAssertEqual(cards, ["bir"])
    }
}

private actor Counter {
    private var value = 0
    func next() -> Int {
        value += 1
        return value
    }
}

/// Açılana kadar bekletir.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
