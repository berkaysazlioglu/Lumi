import Foundation
import LumiKit
import Observation

/// Chats sekmesinin store'u (karar 153): prompt'ların okunduğu Claude
/// sohbetleri (transcript dosyaları), filtre ve silme.
///
/// Prompt silmek yalnız Lumi'nin kütüphanesine dokunur; sohbet silmek ise
/// Claude'un diskteki dosyalarını kaldırır — bu yüzden her silme onaydan geçer
/// ve çalışan sohbet silinmez.
@Observable
@MainActor
public final class PromptChatStore {
    public private(set) var chats: [PromptChat] = []
    public private(set) var visible: [PromptChat] = []
    public var filter = PromptChatFilter() {
        didSet { if filter != oldValue { refilter() } }
    }
    public private(set) var projects: [String] = []
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    /// Onay bekleyen silme.
    public var pendingDeletion: PromptChat?
    /// Silinmekte olan sohbetler (satırda ilerleme göstergesi).
    public private(set) var deleting = Set<String>()

    private let service: any PromptChatManaging
    private let library: PromptLibraryStore
    private let toasts: ToastStore
    private let roots: @MainActor () async -> [PromptProjectRoot]

    public init(
        service: any PromptChatManaging,
        library: PromptLibraryStore,
        toasts: ToastStore,
        roots: @escaping @MainActor () async -> [PromptProjectRoot] = { [] }
    ) {
        self.service = service
        self.library = library
        self.toasts = toasts
        self.roots = roots
    }

    /// Filtrede görünen sohbetlerin diskte kapladığı toplam alan.
    public var visibleSizeBytes: Int64 { visible.reduce(0) { $0 + $1.sizeBytes } }

    // MARK: - Liste

    /// Sekme ilk açıldığında bir kez yükler.
    public func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    public func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        let listed = await service.listChats(roots: await roots())
        chats = listed
        projects = Set(listed.map(\.project)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        if let project = filter.project, !projects.contains(project) { filter.project = nil }
        refilter()
        isLoading = false
        hasLoaded = true
    }

    private func refilter() {
        visible = filter.apply(to: chats)
    }

    // MARK: - Silme

    /// Sohbetin Lumi kütüphanesindeki prompt sayısı — onay dialogu bunları
    /// tutmayı ya da birlikte silmeyi sorar.
    public func libraryPromptCount(of chat: PromptChat) -> Int {
        library.promptCount(inSession: chat.id)
    }

    public func requestDelete(_ chat: PromptChat) {
        guard !chat.isRunning else {
            toasts.show(.info, title: "Chats", message: "This chat is still running — close its Claude session first.")
            return
        }
        pendingDeletion = chat
    }

    /// Sohbeti diskten siler. `removingPrompts`: kütüphanedeki prompt'ları da
    /// kaldırılsın mı (kapalıysa prompt'lar Lumi'de kalır).
    public func confirmDeletion(removingPrompts: Bool) async {
        guard let chat = pendingDeletion else { return }
        pendingDeletion = nil
        guard deleting.insert(chat.id).inserted else { return }
        defer { deleting.remove(chat.id) }
        do {
            try await service.deleteChat(chat)
        } catch {
            toasts.show(.error, title: "Chats", message: error.localizedDescription)
            // Listenin gerçeği yansıtması için (ör. sohbet bu arada çalışmaya başladı).
            await refresh()
            return
        }
        chats.removeAll { $0.id == chat.id }
        projects = Set(chats.map(\.project)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        if let project = filter.project, !projects.contains(project) { filter.project = nil }
        refilter()
        if removingPrompts { library.removeSession(chat.id) }
        toasts.show(.success, title: "Chats", message: "Deleted “\(chat.title.prefix(60))”.")
    }
}
