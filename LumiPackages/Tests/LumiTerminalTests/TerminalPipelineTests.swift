import Foundation
import LumiKit
import XCTest
@testable import LumiTerminal

/// Exit-cleanup sırası (design/01 §6) ve pipeline orkestrasyonu.
/// Pipeline io queue'ya confine'dır; testler tek thread'den sürdüğü için
/// sözleşme ihlal edilmez. Zamanlayıcılar enjekte edilir → gerçek 16 ms
/// beklenmez, sıralama kuralları deterministik doğrulanır.
final class TerminalPipelineTests: XCTestCase {
    private func makePipeline() -> (TerminalPipeline, DispatchQueue) {
        let queue = DispatchQueue(label: "lumi.test.pipeline.\(UUID().uuidString)")
        return (TerminalPipeline(queue: queue), queue)
    }

    /// Enjekte edilmiş coalescer zamanlayıcısıyla kurulum.
    private func makeInstrumentedPipeline(
        flow: FlowController = FlowController()
    ) -> (pipeline: TerminalPipeline, coalescerScheduler: TestScheduler) {
        let queue = DispatchQueue(label: "lumi.test.pipeline.\(UUID().uuidString)")
        let coalescerScheduler = TestScheduler()
        let pipeline = TerminalPipeline(
            queue: queue,
            flow: flow,
            coalescerScheduler: coalescerScheduler
        )
        return (pipeline, coalescerScheduler)
    }

    /// OSC 0 title'ı ile working'e geçen terminal, sıfır olmayan exit kodunda
    /// `.error`'a düşmeli (`statusMachine.onExit` gerçekten çağrılıyor mu?).
    func testFinishExitDrivesStatusMachineToErrorOnNonZeroCode() {
        let (pipeline, _) = makePipeline()
        let statuses = Recorder<TerminalStatus>()
        pipeline.onStatusChange = { statuses.append($0) }

        _ = pipeline.processOutput(Data("\u{1B}]0;Working on it\u{07}".utf8))
        XCTAssertEqual(pipeline.statusMachine.status, .working)

        pipeline.finishExit(code: 1)

        XCTAssertEqual(pipeline.statusMachine.status, .error)
        XCTAssertEqual(statuses.values.last, .error, "exit status'ü yayınlanmadı")
    }

    func testFinishExitDrivesStatusMachineToIdleOnZeroCode() {
        let (pipeline, _) = makePipeline()
        _ = pipeline.processOutput(Data("\u{1B}]0;Working on it\u{07}".utf8))

        pipeline.finishExit(code: 0)

        XCTAssertEqual(pipeline.statusMachine.status, .idle)
    }

    /// design/01 §6 adım 5: OSC buffer'ı silinir — yarım kalmış sequence exit'ten
    /// sonra tamamlanıp hayalet event üretmemeli.
    func testFinishExitClearsPartialOSCBuffer() {
        let (pipeline, _) = makePipeline()
        let titles = Recorder<String>()
        pipeline.onDisplayTitle = { titles.append($0) }

        // Sonlandırıcısı gelmemiş OSC 0 sequence'i
        _ = pipeline.processOutput(Data("\u{1B}]0;Half title".utf8))
        pipeline.finishExit(code: 0)
        _ = pipeline.processOutput(Data(" rest\u{07}".utf8))

        XCTAssertTrue(titles.values.isEmpty, "exit sonrası bayat OSC buffer'ı event üretti")
    }

    /// Karar 149: kitty dosya aktarımı yayılır; emülatöre giden baytlar aynen kalır.
    func testKittyFileTransferIsReportedAndStillDeliveredToTheEmulator() {
        let (pipeline, coalescerScheduler) = makeInstrumentedPipeline()
        let files = Recorder<KittyImageFile>()
        let batches = Recorder<Data>()
        pipeline.onKittyImageFile = { files.append($0) }
        pipeline.onFlushBatch = { batches.append($0) }
        let path = Data("/private/tmp/claude-501/x/s/images/1.png".utf8).base64EncodedString()
        let transfer = Data("\u{1B}_Ga=T,U=1,q=1,f=100,t=f,i=42,c=16,r=8;\(path)\u{1B}\\".utf8)

        _ = pipeline.processOutput(transfer)
        coalescerScheduler.fire()

        XCTAssertEqual(files.values, [KittyImageFile(imageID: 42, path: "/private/tmp/claude-501/x/s/images/1.png")])
        XCTAssertEqual(batches.values, [transfer])
    }

    // MARK: - Chunk sırası: decoder → inferencer → OSC → status → coalescer

    /// design/01 §3'teki sıra: emülatöre teslim (coalescer flush) status/title
    /// yayınından SONRA gelir. Aynı chunk içinde status önce hesaplanır; teslim
    /// ayrı bir zamanlayıcı turunda olur.
    func testStatusAndTitleAreEmittedBeforeEmulatorDelivery() {
        // Arrange
        let (pipeline, coalescerScheduler) = makeInstrumentedPipeline()
        let order = Recorder<String>()
        pipeline.onStatusChange = { _ in order.append("status") }
        pipeline.onDisplayTitle = { _ in order.append("title") }
        pipeline.onFlushBatch = { _ in order.append("flush") }

        // Act
        _ = pipeline.processOutput(Data("\u{1B}]0;Building app\u{07}".utf8))
        XCTAssertEqual(order.values, ["title", "status"], "OSC/status chunk anında işlenmeli")
        coalescerScheduler.fire()

        // Assert
        XCTAssertEqual(order.values, ["title", "status", "flush"])
    }

    /// Coalescer HAM byte alır (emülatör byte ister) — decode edilmiş metin değil.
    /// Chunk sınırında bölünmüş çok-byte karakter de bozulmadan birleşmeli.
    func testCoalescerReceivesRawBytesEvenWhenSplitMidCharacter() {
        // Arrange — ✳ (U+2733) 3 byte; ikinci byte'ta bölünür
        let (pipeline, coalescerScheduler) = makeInstrumentedPipeline()
        let batches = Recorder<Data>()
        pipeline.onFlushBatch = { batches.append($0) }
        let full = Data("\u{1B}]0;\u{2733} idle\u{07}".utf8)
        let splitIndex = full.count - 8

        // Act
        _ = pipeline.processOutput(full.prefix(splitIndex))
        _ = pipeline.processOutput(full.suffix(from: splitIndex))
        coalescerScheduler.fire()

        // Assert — teslim edilen byte'lar girişin birebir aynısı
        XCTAssertEqual(batches.values, [full])
    }

    // MARK: - Codex: durum yalnız hook'tan (karar 176)

    /// Boş bir Codex chat'i hook almaz (`SessionStart` ilk turn'e ertelenir);
    /// TUI'nin çizimi, başlığı ve OSC 9'u durumu sürmez — kart `idle` kalır.
    func testCodexOutputTitleAndTurnNoticeNeverDriveStatus() {
        // Arrange
        let (pipeline, _) = makeInstrumentedPipeline()
        let statuses = Recorder<TerminalStatus>()
        let titles = Recorder<String>()
        pipeline.onStatusChange = { statuses.append($0) }
        pipeline.onDisplayTitle = { titles.append($0) }

        // Act — açılış çizimi, spinner'lı başlık, yeniden çizim, turn bildirimi
        _ = pipeline.processOutput(Data("OpenAI Codex v0.172\n".utf8))
        _ = pipeline.processOutput(Data("\u{1B}]0;\u{280B} lumi\u{07}".utf8))
        _ = pipeline.processOutput(Data("\u{1B}[2J redraw\n".utf8))
        _ = pipeline.processOutput(Data("\u{1B}]9;Turn complete\u{07}".utf8))

        // Assert — kimlik ve başlık akar, durum hiç değişmez
        XCTAssertEqual(pipeline.currentHint, .codex)
        XCTAssertEqual(titles.values, ["lumi"])
        XCTAssertEqual(pipeline.statusMachine.status, .idle)
        XCTAssertTrue(statuses.values.isEmpty, "Codex sezgisi durumu sürdü: \(statuses.values)")
    }

    /// OSC 9 turn bildirimi yalnız kimlik kanıtıdır.
    func testOSCTurnCompleteAppliesCodexHint() {
        let (pipeline, _) = makeInstrumentedPipeline()

        _ = pipeline.processOutput(Data("\u{1B}]9;task finished\u{07}".utf8))

        XCTAssertEqual(pipeline.currentHint, .codex)
        XCTAssertEqual(pipeline.statusMachine.status, .idle)
    }

    /// Aynı terminalde Claude başlığı codex hint'ini ezer ve başlık sezgisi
    /// yeniden durumu sürer.
    func testClaudeTitleTakesOverFromCodexHint() {
        let (pipeline, _) = makeInstrumentedPipeline()
        _ = pipeline.processOutput(Data("OpenAI Codex ready\n".utf8))
        XCTAssertEqual(pipeline.currentHint, .codex)

        _ = pipeline.processOutput(Data("\u{1B}]0;\u{2733} Claude Code\u{07}".utf8))
        _ = pipeline.processOutput(Data("\u{1B}]0;\u{2810} Claude Code\u{07}".utf8))

        XCTAssertEqual(pipeline.currentHint, .claude)
        XCTAssertEqual(pipeline.statusMachine.status, .working)
    }

    // MARK: - OSC → status / karar bekliyor

    func testOSCTitleDrivesDisplayTitleAndWorkingStatus() {
        // Arrange
        let (pipeline, _) = makeInstrumentedPipeline()
        let titles = Recorder<String>()
        let statuses = Recorder<TerminalStatus>()
        pipeline.onDisplayTitle = { titles.append($0) }
        pipeline.onStatusChange = { statuses.append($0) }

        // Act — çalışan title, ardından ✳ idle title'ı
        _ = pipeline.processOutput(Data("\u{1B}]2;* Refactoring\u{07}".utf8))
        _ = pipeline.processOutput(Data("\u{1B}]2;\u{2733} Done\u{07}".utf8))

        // Assert — `/^.\s*/` paritesi: ilk karakter + boşluk soyulur
        XCTAssertEqual(titles.values, ["Refactoring", "Done"])
        XCTAssertEqual(statuses.values, [.working, .waitingUnseen])
    }

    func testPermissionRequestRaisesAwaitingDecisionWithoutTouchingStatus() {
        // Arrange
        let (pipeline, _) = makeInstrumentedPipeline()
        let decisions = Recorder<Bool>()
        let statuses = Recorder<TerminalStatus>()
        pipeline.onAwaitingDecisionChange = { decisions.append($0) }
        pipeline.onStatusChange = { statuses.append($0) }

        // Act — izin promptu
        _ = pipeline.processOutput(Data("\u{1B}]9;Claude needs your permission\u{07}".utf8))

        // Assert — yalnız ayrı sinyal; 6 durumlu makineye dokunulmaz
        XCTAssertEqual(decisions.values, [true])
        XCTAssertTrue(pipeline.decisionTracker.isAwaitingDecision)
        XCTAssertTrue(statuses.values.isEmpty, "izin promptu status'ü değiştirdi")

        // Act — çalışmaya dönüş promptun kapandığını gösterir
        _ = pipeline.processOutput(Data("\u{1B}]0;Editing file\u{07}".utf8))

        // Assert
        XCTAssertEqual(decisions.values, [true, false])
        XCTAssertEqual(statuses.values, [.working])
    }

    // MARK: - Yazma yolu

    func testProcessInputStripsFocusEventsAndInfersHint() {
        // Arrange
        let (pipeline, _) = makeInstrumentedPipeline()

        // Act — mode 1004 focus event'i tek başına yazılırsa hiçbir şey kalmaz
        let focusOnly = pipeline.processInput(Data("\u{1B}[I".utf8))
        let mixed = pipeline.processInput(Data("\u{1B}[Ocodex\u{1B}[I".utf8))

        // Assert
        XCTAssertTrue(focusOnly.isEmpty, "focus event PTY'ye sızdı")
        XCTAssertEqual(mixed, Data("codex".utf8))
        XCTAssertEqual(pipeline.currentHint, .codex)
    }

    func testCarriageReturnWithCodexHintDoesNotForceWorking() {
        // Karar 176: Enter "çalışmaya başladı" sayılmaz — Codex hook'u söyler.
        let (pipeline, _) = makeInstrumentedPipeline()
        _ = pipeline.processOutput(Data("OpenAI Codex ready\n".utf8))

        _ = pipeline.processInput(Data("go\r".utf8))

        XCTAssertEqual(pipeline.statusMachine.status, .idle)
    }

    func testCarriageReturnWithoutCodexHintDoesNotForceWorking() {
        // Claude tarafında status yalnız title'dan sürülür (asimetri).
        let (pipeline, _) = makeInstrumentedPipeline()
        _ = pipeline.processOutput(Data("\u{1B}]0;\u{2733} idle\u{07}".utf8))
        let statusBefore = pipeline.statusMachine.status

        _ = pipeline.processInput(Data("hello\r".utf8))

        XCTAssertEqual(pipeline.statusMachine.status, statusBefore)
    }

    // MARK: - Backpressure ve exit

    func testProcessOutputReturnsSuspendAtHighWatermark() {
        // Arrange — küçük watermark'larla aynı muhasebe
        let flow = FlowController(highWatermark: 128, lowWatermark: 32)
        let (pipeline, _) = makeInstrumentedPipeline(flow: flow)

        // Assert — produce ham byte sayar
        XCTAssertEqual(pipeline.processOutput(Data(repeating: 0x61, count: 64)), .proceed)
        XCTAssertEqual(pipeline.processOutput(Data(repeating: 0x61, count: 64)), .suspend)
        XCTAssertEqual(flow.inFlight, 128)
    }

    /// `prepareForExit` (io tarafı, design/01 §6 ilk yarısı): timer iptal +
    /// karar sinyali sıfırlanır + coalescer'da bekleyen byte'lar boşaltılır.
    func testPrepareForExitFlushesCoalescerAndCancelsTimer() {
        // Arrange
        let (pipeline, coalescerScheduler) = makeInstrumentedPipeline()
        let batches = Recorder<Data>()
        let decisions = Recorder<Bool>()
        pipeline.onFlushBatch = { batches.append($0) }
        pipeline.onAwaitingDecisionChange = { decisions.append($0) }
        _ = pipeline.processOutput(Data("OpenAI Codex\u{1B}]9;needs your permission\u{07}".utf8))
        XCTAssertTrue(batches.values.isEmpty, "timer dolmadan teslim edilmemeli")

        // Act
        pipeline.prepareForExit()

        // Assert — kalan byte'lar tek batch olarak teslim, timer iptal, karar sıfır
        XCTAssertEqual(batches.values.count, 1)
        XCTAssertEqual(
            batches.values.first,
            Data("OpenAI Codex\u{1B}]9;needs your permission\u{07}".utf8)
        )
        XCTAssertFalse(coalescerScheduler.isScheduled)
        XCTAssertEqual(decisions.values, [true, false])
    }

    // MARK: - Faz 4.8: semantik katman enjeksiyonu (OCP)

    /// Yeni bir OSC semantiği (burada OSC 7 = cwd) mevcut hiçbir tipe
    /// dokunmadan pipeline'a takılabilmeli. Bugün OSC 7 hiçbir varsayılan
    /// semantik tarafından tanınmıyor — eklendiğinde tanınıyor.
    func testNewSemanticsCanBePluggedInWithoutTouchingExistingCode() {
        // Arrange — önce varsayılan zincir: OSC 7 yok sayılır
        let (defaultPipeline, _) = makePipeline()
        let ignoredTitles = Recorder<String>()
        defaultPipeline.onDisplayTitle = { ignoredTitles.append($0) }
        _ = defaultPipeline.processOutput(Data("\u{1B}]7;file:///tmp/lumi\u{07}".utf8))
        XCTAssertTrue(ignoredTitles.values.isEmpty, "OSC 7 varsayılan zincirde tanınmamalı")

        // Act — aynı pipeline'a yeni semantik enjekte edilir
        let queue = DispatchQueue(label: "lumi.test.pipeline.\(UUID().uuidString)")
        let extended = TerminalPipeline(
            queue: queue,
            semantics: OSCSemanticsDefaults.all + [CwdSemantics()]
        )
        let titles = Recorder<String>()
        extended.onDisplayTitle = { titles.append($0) }
        _ = extended.processOutput(Data("\u{1B}]7;file:///tmp/lumi\u{07}".utf8))

        // Assert — yeni kod yalnız EKLENDİ; mevcut semantikler bozulmadı
        XCTAssertEqual(titles.values, ["file:///tmp/lumi"])
        let claudeTitles = Recorder<String>()
        extended.onDisplayTitle = { claudeTitles.append($0) }
        _ = extended.processOutput(Data("\u{1B}]0;\u{2733} done\u{07}".utf8))
        XCTAssertEqual(claudeTitles.values, ["done"])
    }

    // MARK: - Faz 4.2: donma gözetimi

    /// In-flight byte var ve feed gelmiyorsa heartbeat donmayı yayınlar;
    /// teslim (ack) gelince düzelme sinyali gider.
    func testWatchdogStallSignalIsPublishedAndRecovered() {
        // Arrange
        let queue = DispatchQueue(label: "lumi.test.pipeline.\(UUID().uuidString)")
        let clock = TestClock()
        let heartbeat = TestHeartbeat()
        let flow = FlowController()
        let pipeline = TerminalPipeline(
            queue: queue,
            flow: flow,
            coalescerScheduler: TestScheduler(),
            watchdogHeartbeat: heartbeat,
            clock: clock
        )
        let stalls = Recorder<Bool>()
        pipeline.onStallChange = { stalls.append($0) }

        // Act — okundu (in-flight), ama emülatöre teslim edilmedi
        _ = pipeline.processOutput(Data(repeating: 0x61, count: 4096))
        clock.advance(by: FeedWatchdog.defaultStallThreshold + 0.5)
        heartbeat.tick()
        XCTAssertEqual(stalls.values, [true])

        // Act — teslim gerçekleşti (ack) → düzelme
        pipeline.watchdog.noteFeed(duration: 0.001)
        flow.noteConsumed(4096)

        XCTAssertEqual(stalls.values, [true, false])
    }

    func testPrepareForExitStopsWatchdogHeartbeat() {
        let queue = DispatchQueue(label: "lumi.test.pipeline.\(UUID().uuidString)")
        let heartbeat = TestHeartbeat()
        let pipeline = TerminalPipeline(
            queue: queue,
            coalescerScheduler: TestScheduler(),
            watchdogHeartbeat: heartbeat
        )
        // Karar 207: heartbeat yalnız teslim bekleyen bayt varken kuruludur.
        XCTAssertFalse(heartbeat.isRunning, "boşta heartbeat kurulmaz")
        _ = pipeline.processOutput(Data(repeating: 0x61, count: 64))
        XCTAssertTrue(heartbeat.isRunning, "üretim gözetimi başlatır")

        pipeline.prepareForExit()

        XCTAssertFalse(heartbeat.isRunning, "exit'te heartbeat durmadı (timer sızıntısı)")
    }
}

/// Test-only semantik: OSC 7 (cwd) → başlık olayı. Üretim kodunda karşılığı
/// yoktur; amaç genişletilebilirliği kanıtlamaktır.
private struct CwdSemantics: OSCSemantics {
    func interpret(code: Int, payload: String, hint: AgentHint) -> [OSCEvent] {
        guard code == 7, !payload.isEmpty else { return [] }
        return [.title(OSCTitleEvent(
            rawTitle: payload,
            displayTitle: payload,
            isWorking: nil,
            providerHint: nil
        ))]
    }
}

/// Pipeline callback'leri `@Sendable`'dır; toplayıcı thread-safe olmalı.
private final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value] = []

    func append(_ value: Value) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [Value] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
