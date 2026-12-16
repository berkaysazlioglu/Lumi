import Foundation
import LumiKit
import Observation

/// Terminal başına prompt kuyruğu (kullanıcının ardarda dizdiği prompt'lar).
/// Agent bir turn'ü bitirip "bekliyor"a geçince — durum kısa süre stabil kalırsa
/// ve "karar bekliyor" (izin promptu) değilse ve kuyruk duraklatılmamışsa —
/// sıradaki prompt bracketed-paste ile enjekte edilir.
///
/// Tasarım: status/izin sinyallerini servis event akışından kendi izler
/// (self-contained), yazımı `TerminalSessionControlling.write` hunisinden yapar.
/// "Bekliyor" ile "karar bekliyor"u ayırmak kritik — ikincisinde araya prompt
/// sokmak, Claude'un sorusunu yanlış cevaplamak demektir.
@Observable
@MainActor
public final class PromptQueueStore: StoreLifecycle {
    /// Kuyruk elemanları stabil kimlik taşır (refactor 7.8): liste
    /// `id: \.offset` ile çizildiğinde `.onMove`/silme indeksten kayıyordu.
    public private(set) var queues: [TerminalID: [QueuedPrompt]] = [:]
    public private(set) var pausedIDs: Set<TerminalID> = []

    /// Kaçıncı ARDIŞIK başarısız yazımda kullanıcı uyarılır (öncesi geçici
    /// sayılır, sonrası tekrar tekrar rahatsız etmez).
    public static let injectFailureToastThreshold = 3

    @ObservationIgnored private let service: any TerminalSessionControlling
    @ObservationIgnored private let toasts: ToastStore
    @ObservationIgnored private let settleDelay: Duration
    @ObservationIgnored private var injectFailures: [TerminalID: Int] = [:]
    @ObservationIgnored private var statuses: [TerminalID: TerminalStatus] = [:]
    @ObservationIgnored private var awaitingDecisionIDs: Set<TerminalID> = []
    @ObservationIgnored private var settleTasks: [TerminalID: Task<Void, Never>] = [:]
    @ObservationIgnored private let consumer = EventConsumer(label: "promptQueue")

    /// Bekleme durumunun stabil sayılması için geçmesi gereken süre — anlık
    /// flicker'a ve kullanıcıya manuel müdahale aralığı tanımak için.
    public init(
        service: any TerminalSessionControlling,
        toasts: ToastStore,
        settleDelay: Duration = .milliseconds(1500)
    ) {
        self.service = service
        self.toasts = toasts
        self.settleDelay = settleDelay
    }

    public func start() {
        consumer.start(service.events()) { [weak self] event in
            self?.apply(event)
        }
    }

    public func stop() {
        consumer.stop()
        for task in settleTasks.values { task.cancel() }
        settleTasks.removeAll()
    }

    // MARK: - Sorgular

    public func prompts(for id: TerminalID) -> [QueuedPrompt] {
        queues[id] ?? []
    }

    public func count(for id: TerminalID) -> Int {
        queues[id]?.count ?? 0
    }

    public func isPaused(_ id: TerminalID) -> Bool {
        pausedIDs.contains(id)
    }

    // MARK: - Kuyruk düzenleme (immutable kopya ile)

    public func enqueue(_ prompt: String, for id: TerminalID) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var queue = queues[id] ?? []
        queue.append(QueuedPrompt(text: trimmed))
        queues[id] = queue
        reevaluate(id)
    }

    /// Silme KİMLİKLE yapılır: sürükleme/otomatik gönderim kuyruğu değiştirmişse
    /// indeks bayatlar, kimlik bayatlamaz (refactor 7.8).
    public func remove(_ promptID: QueuedPrompt.ID, for id: TerminalID) {
        guard var queue = queues[id] else { return }
        let remaining = queue.filter { $0.id != promptID }
        guard remaining.count != queue.count else { return }
        queue = remaining
        queues[id] = queue
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int, for id: TerminalID) {
        guard var queue = queues[id] else { return }
        // SwiftUI'ya bağlanmadan onMove semantiği: taşınanları çıkar, hedefe ekle.
        let moved = source.sorted().map { queue[$0] }
        for index in source.sorted(by: >) {
            queue.remove(at: index)
        }
        let insertAt = destination - source.filter { $0 < destination }.count
        queue.insert(contentsOf: moved, at: max(0, min(insertAt, queue.count)))
        queues[id] = queue
    }

    public func clear(for id: TerminalID) {
        queues[id] = []
        cancelSettle(id)
    }

    public func setPaused(_ paused: Bool, for id: TerminalID) {
        if paused {
            pausedIDs.insert(id)
            cancelSettle(id)
        } else {
            pausedIDs.remove(id)
            reevaluate(id)
        }
    }

    // MARK: - Event uygulama (testler doğrudan sürebilsin diye internal)

    func apply(_ event: TerminalEvent) {
        switch event {
        case .statusChanged(let id, let status):
            statuses[id] = status
            reevaluate(id)
        case .awaitingDecisionChanged(let id, let awaiting):
            if awaiting {
                awaitingDecisionIDs.insert(id)
            } else {
                awaitingDecisionIDs.remove(id)
            }
            reevaluate(id)
        case .exited(let id, _):
            queues[id] = nil
            pausedIDs.remove(id)
            statuses[id] = nil
            awaitingDecisionIDs.remove(id)
            injectFailures[id] = nil
            cancelSettle(id)
        case .spawned, .titleChanged, .providerChanged, .codexSessionIDChanged, .claudeSessionIDChanged,
             .claudeLaunchArgumentsChanged, .claudeAccountChanged, .bell, .writeFailed,
             .viewFocused, .stalled, .linkActivated, .interruptInferred:
            break
        }
    }

    /// Enjeksiyon için tüm koşullar sağlanıyor mu (saf predikat).
    func canInject(_ id: TerminalID) -> Bool {
        guard let queue = queues[id], !queue.isEmpty else { return false }
        guard !pausedIDs.contains(id) else { return false }
        guard !awaitingDecisionIDs.contains(id) else { return false }
        return statuses[id]?.isWaiting == true
    }

    // MARK: - Tetikleme

    private func reevaluate(_ id: TerminalID) {
        cancelSettle(id)
        guard canInject(id) else { return }
        settleTasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.settleDelay)
            guard !Task.isCancelled, self.canInject(id) else { return }
            self.injectHead(id)
        }
    }

    /// Kuyruğun başındaki prompt'u enjekte eder; başarısız yazımda kuyruk korunur.
    func injectHead(_ id: TerminalID) {
        guard var queue = queues[id], let prompt = queue.first else { return }
        do {
            try service.write(id: id, text: PromptInjection.encode(prompt.text))
            queue.removeFirst()
            queues[id] = queue
            injectFailures[id] = nil
        } catch {
            // Yazım başarısız: prompt kuyrukta kalır, sonraki bekleme'de tekrar
            // denenir. Karar 5: sessizce yutulmaz — ardışık N. hatada bir kez
            // görünür hata (her denemede toast basmak kullanıcıyı boğardı).
            let failures = (injectFailures[id] ?? 0) + 1
            injectFailures[id] = failures
            guard failures == Self.injectFailureToastThreshold else { return }
            toasts.show(
                .error,
                title: "Prompt queue stalled",
                message: message(for: error),
                terminalID: id
            )
        }
    }

    private func message(for error: any Error) -> String {
        let detail = (error as? LumiError)?.localizedDescription ?? "\(error)"
        return "Queued prompt could not be sent: \(detail)"
    }

    /// Test yardımcısı: ardışık başarısız yazım sayacı.
    func consecutiveInjectFailures(for id: TerminalID) -> Int {
        injectFailures[id] ?? 0
    }

    private func cancelSettle(_ id: TerminalID) {
        settleTasks[id]?.cancel()
        settleTasks[id] = nil
    }

    /// Test yardımcısı: bekleyen enjeksiyon görevini await etmek için.
    func pendingInjection(for id: TerminalID) -> Task<Void, Never>? {
        settleTasks[id]
    }
}
