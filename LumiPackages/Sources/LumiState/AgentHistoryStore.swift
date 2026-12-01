import Foundation
import LumiKit
import Observation

@Observable
@MainActor
public final class AgentHistoryStore {
    public private(set) var entries: [String: [AgentHistoryEntry]] = [:]
    public private(set) var loading: Set<String> = []
    public private(set) var errors: [String: String] = [:]
    /// Dışa/içe aktarım sürüyor (düğmeler kapanır).
    public private(set) var isTransferring = false
    @ObservationIgnored private let service: any AgentHistoryServicing
    @ObservationIgnored private let transfer: any AgentSessionTransferring
    @ObservationIgnored private let toasts: ToastStore
    @ObservationIgnored private var generations: [String: UUID] = [:]
    /// Tarama uçuştayken gelen yenileme istekleri. Eskiden düşürülüyordu:
    /// silme / içe alma sonrası istenen yenileme, işlemden ÖNCE başlamış
    /// taramanın sonucuyla yetiniyor ve silinen oturum listede kalıyordu.
    @ObservationIgnored private var pendingRefreshes: Set<String> = []

    public init(
        service: any AgentHistoryServicing,
        transfer: any AgentSessionTransferring,
        toasts: ToastStore
    ) {
        self.service = service
        self.transfer = transfer
        self.toasts = toasts
    }

    /// Uçuşta tarama varsa istek ona katılır: bitince bayat sonucu yazmadan
    /// bir tur daha tarar (en fazla bir takip turu birikir).
    public func refresh(_ projectPath: String) async {
        guard !loading.contains(projectPath) else {
            pendingRefreshes.insert(projectPath)
            return
        }
        let generation = UUID()
        generations[projectPath] = generation
        loading.insert(projectPath)
        defer {
            if generations[projectPath] == generation { loading.remove(projectPath) }
        }
        repeat {
            await scan(projectPath, generation: generation)
        } while pendingRefreshes.remove(projectPath) != nil && generations[projectPath] == generation
    }

    /// Sonuç proje anahtarlıdır: görünüm başka projeye geçip görevi iptal
    /// etse de tamamlanan tarama cache'e yazılır; yalnız iptalin doğurduğu
    /// hata kullanıcıya hata olarak gösterilmez.
    private func scan(_ projectPath: String, generation: UUID) async {
        do {
            let result = try await service.entries(projectPath: projectPath)
            guard isCurrent(projectPath, generation) else { return }
            entries[projectPath] = result
            errors.removeValue(forKey: projectPath)
        } catch {
            guard isCurrent(projectPath, generation), !Task.isCancelled, !(error is CancellationError) else { return }
            errors[projectPath] = error.localizedDescription
        }
    }

    /// Yanıt yazılabilir mi: sekme kapanmadı (`evict`) ve takip turu
    /// beklemiyor — bekliyorsa bu sonuç zaten bayattır.
    private func isCurrent(_ projectPath: String, _ generation: UUID) -> Bool {
        generations[projectPath] == generation && !pendingRefreshes.contains(projectPath)
    }

    /// Listenin görünen hâli: sağlayıcı süzgeci + başlık / önizleme / oturum
    /// kimliğinde büyük-küçük harf duyarsız arama + sıra. Servis listeyi
    /// yeniden eskiye verir; `newestFirst: false` onu ters çevirir.
    public func entries(
        _ projectPath: String,
        matching query: String,
        provider: AgentProvider?,
        newestFirst: Bool
    ) -> [AgentHistoryEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = (entries[projectPath] ?? []).filter { entry in
            guard provider == nil || entry.provider == provider else { return false }
            guard !needle.isEmpty else { return true }
            return entry.title.localizedCaseInsensitiveContains(needle)
                || (entry.preview?.localizedCaseInsensitiveContains(needle) ?? false)
                || entry.sessionID.localizedCaseInsensitiveContains(needle)
        }
        return newestFirst ? result : result.reversed()
    }

    public func evict(_ projectPath: String) {
        generations.removeValue(forKey: projectPath)
        pendingRefreshes.remove(projectPath)
        entries.removeValue(forKey: projectPath)
        errors.removeValue(forKey: projectPath)
        loading.remove(projectPath)
    }

    // MARK: - Silme (karar 53)

    /// Oturumu diskten kaldırır ve listeyi yeniler. Onay dialogu çağırandadır.
    /// Satır yenilemeyi beklemeden listeden düşer — tarama yavaşsa silinen
    /// oturum ekranda kalıp tekrar silinmeye çalışılabiliyordu.
    @discardableResult
    public func deleteSession(_ entry: AgentHistoryEntry, projectPath: String) async -> Bool {
        guard !isTransferring else { return false }
        isTransferring = true
        let succeeded = await toasts.reporting { try await service.deleteSession(entry) }
        isTransferring = false
        guard succeeded else { return false }
        entries[projectPath]?.removeAll { $0.id == entry.id }
        toasts.show(.success, title: "Session deleted", message: entry.title)
        await refresh(projectPath)
        return true
    }

    // MARK: - Dışa / içe aktarım (karar 52)

    /// Oturumu `destination`a paketler; sonuç toast'la bildirilir.
    @discardableResult
    public func exportSession(_ entry: AgentHistoryEntry, to destination: URL) async -> Bool {
        guard !isTransferring else { return false }
        isTransferring = true
        defer { isTransferring = false }
        let succeeded = await toasts.reporting { try await transfer.exportSession(entry, to: destination) }
        if succeeded {
            toasts.show(.success, title: "Session exported", message: destination.lastPathComponent)
        }
        return succeeded
    }

    /// Paketi `projectPath` için içe alır ve listeyi yeniler.
    @discardableResult
    public func importSession(from source: URL, projectPath: String) async -> AgentSessionImportResult? {
        await importing(projectPath: projectPath) {
            try await self.transfer.importSession(from: source, projectPath: projectPath)
        }
    }

    // MARK: - Oturum sunucusu (karar 138)

    /// Yüklenecek paket — dosya dışa aktarımıyla aynı ayıklama.
    public func exportArchive(_ entry: AgentHistoryEntry) async throws -> Data {
        try await transfer.exportArchive(entry)
    }

    /// Sunucudan inen paketi `projectPath` için kurar ve listeyi yeniler.
    @discardableResult
    public func importArchive(_ data: Data, projectPath: String) async -> AgentSessionImportResult? {
        await importing(projectPath: projectPath) {
            try await self.transfer.importArchive(data, projectPath: projectPath)
        }
    }

    private func importing(
        projectPath: String,
        _ operation: @escaping () async throws -> AgentSessionImportResult
    ) async -> AgentSessionImportResult? {
        guard !isTransferring else { return nil }
        isTransferring = true
        var result: AgentSessionImportResult?
        let succeeded = await toasts.reporting { result = try await operation() }
        isTransferring = false
        guard succeeded, let result else { return nil }
        let renamed = result.didRenameSession ? " (renamed: a session with the same ID already existed)" : ""
        let subagents = result.subagentCount > 0 ? " with \(result.subagentCount) subagent(s)" : ""
        let project = (projectPath as NSString).lastPathComponent
        toasts.show(.success, title: "Session imported", message: "\(result.provider.rawValue.capitalized) session\(subagents) → \(project)\(renamed)")
        await refresh(projectPath)
        return result
    }
}
