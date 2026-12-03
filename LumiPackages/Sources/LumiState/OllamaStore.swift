import Foundation
import LumiKit
import Observation

/// Settings ▸ Agent ▸ Models ▸ Ollama (karar 178): yerel sunucunun durumu,
/// indirilmiş ve RAM'e yüklü modeller, süren indirmeler.
///
/// Lumi açılışta Ollama'ya hiç istek atmaz: durum yalnız `watch()` (Models
/// bölümü görünürken) ve kullanıcı eylemleriyle tazelenir. İndirme store'da
/// yaşar; Settings kapansa da sürer.
@Observable
@MainActor
public final class OllamaStore {
    static let watchInterval: Duration = .seconds(3)
    /// Model RAM'in bu oranını aşıyorsa indirmeden önce uyarı gösterilir.
    static let memoryWarningRatio = 0.75

    @ObservationIgnored private let service: any OllamaServicing
    @ObservationIgnored private let toasts: ToastStore
    @ObservationIgnored private var downloadTasks: [String: Task<Void, Never>] = [:]
    /// Başarılı indirmeden sonra (CustomModelStore kayıt oluşturur).
    @ObservationIgnored var onDownloaded: (@MainActor (String) async -> Void)?
    /// Silinen modelden sonra (CustomModelStore o modelin kayıtlarını kaldırır).
    @ObservationIgnored var onDeleted: (@MainActor (String) async -> Void)?

    public let physicalMemoryBytes: Int64
    public private(set) var status: OllamaStatus = .unknown
    public private(set) var installed: [OllamaInstalledModel] = []
    public private(set) var loaded: [OllamaLoadedModel] = []
    /// Model → ilerleme; sıralı gösterim için `downloadOrder`.
    public private(set) var downloads: [String: OllamaPullProgress] = [:]
    public private(set) var downloadOrder: [String] = []
    public private(set) var isStarting = false
    /// Silme / boşaltma süren modeller.
    public private(set) var busyModels: Set<String> = []

    public init(
        service: any OllamaServicing,
        toasts: ToastStore,
        physicalMemoryBytes: Int64 = Int64(clamping: ProcessInfo.processInfo.physicalMemory)
    ) {
        self.service = service
        self.toasts = toasts
        self.physicalMemoryBytes = physicalMemoryBytes
    }

    // MARK: - Türevler

    public func isInstalled(_ model: String) -> Bool {
        installed.contains { Self.sameModel($0.name, model) }
    }

    public func isDownloading(_ model: String) -> Bool {
        downloads[model] != nil
    }

    /// Model bu Mac'in RAM'ine rahat sığmıyor mu (indirme boyutu ≈ RAM ihtiyacı).
    public func exceedsMemory(_ bytes: Int64) -> Bool {
        physicalMemoryBytes > 0 && Double(bytes) > Double(physicalMemoryBytes) * Self.memoryWarningRatio
    }

    /// `qwen3-coder-next` ile `qwen3-coder-next:latest` aynı modeldir.
    public static func sameModel(_ lhs: String, _ rhs: String) -> Bool {
        normalized(lhs) == normalized(rhs)
    }

    private static func normalized(_ name: String) -> String {
        let lowered = name.lowercased()
        return lowered.contains(":") ? lowered : lowered + ":latest"
    }

    // MARK: - Durum

    public func refresh() async {
        let current = await service.status()
        status = current
        guard current.isRunning else {
            installed = []
            loaded = []
            return
        }
        async let models = service.installedModels()
        async let inMemory = service.loadedModels()
        installed = await models
        loaded = await inMemory
    }

    /// Models bölümü görünürken çağrılır; görünüm kaybolunca task iptal olur.
    public func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: Self.watchInterval)
        }
    }

    // MARK: - Eylemler

    public func start() async {
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        await toasts.reporting { [service] in try await service.start() }
        await refresh()
    }

    /// Ollama kaydıyla terminal açmadan önce: sunucu kapalıysa başlatılır.
    /// Başlatılamazsa hata toast'ı görünür; terminal yine açılır (Claude
    /// kendi bağlantı hatasını gösterir).
    public func ensureRunning() async {
        if await service.status().isRunning { return }
        await start()
    }

    public func download(_ model: String) {
        let name = model.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, downloads[name] == nil else { return }
        downloads[name] = OllamaPullProgress(status: "Starting…")
        downloadOrder.append(name)
        downloadTasks[name] = Task { [weak self] in
            await self?.runDownload(name)
        }
    }

    public func cancelDownload(_ model: String) {
        downloadTasks[model]?.cancel()
    }

    public func delete(_ model: String) async {
        guard !busyModels.contains(model) else { return }
        busyModels.insert(model)
        defer { busyModels.remove(model) }
        let succeeded = await toasts.reporting { [service] in try await service.delete(model) }
        await refresh()
        guard succeeded else { return }
        await onDeleted?(model)
    }

    public func unload(_ model: String) async {
        guard !busyModels.contains(model) else { return }
        busyModels.insert(model)
        defer { busyModels.remove(model) }
        await toasts.reporting { [service] in try await service.unload(model) }
        await refresh()
    }

    // MARK: - İndirme

    private func runDownload(_ model: String) async {
        defer { finishDownload(model) }
        if !(await service.status().isRunning) {
            await start()
            guard status.isRunning else { return }
        }
        do {
            for try await progress in service.pull(model) {
                downloads[model] = progress
            }
        } catch where !(error is CancellationError) && !Task.isCancelled {
            toasts.show(error: error as? LumiError
                ?? .ollamaFailed(operation: "download \(model)", detail: error.localizedDescription))
            return
        } catch {}
        // İptal edilen akış hata fırlatmadan da bitebilir: iptal ayrıca sorulur.
        guard !Task.isCancelled else {
            toasts.show(.info, title: "Download cancelled", message: "\(model) — downloading again resumes where it stopped.")
            return
        }
        await refresh()
        await onDownloaded?(model)
    }

    private func finishDownload(_ model: String) {
        downloads[model] = nil
        downloadOrder.removeAll { $0 == model }
        downloadTasks[model] = nil
    }
}
