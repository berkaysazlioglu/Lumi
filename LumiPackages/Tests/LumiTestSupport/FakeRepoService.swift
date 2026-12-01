import Foundation
import LumiKit

/// `RepoServicing` fake'i: repo listesi / dosya ağacı ayarlanabilir, watch
/// çağrıları kaydedilir (aktif repo değişiminde unwatch→watch sözleşmesi).
public actor FakeRepoService: RepoServicing {
    public struct RootsCall: Equatable, Sendable {
        public let projectsRoot: String
        public let additionalPaths: [AdditionalPath]

        public init(projectsRoot: String, additionalPaths: [AdditionalPath]) {
            self.projectsRoot = projectsRoot
            self.additionalPaths = additionalPaths
        }
    }

    private let broadcaster = EventBroadcaster<RepoEvent>()
    private let subscriptions = SubscriptionCounter()

    // MARK: Ayarlanabilir dönüşler
    private var reposToReturn: [Repo] = []
    private var fileTrees: [String: [FileTreeNode]] = [:]
    private var projectCapabilities: [String: ProjectCapabilities] = [:]
    private var defaultFileTree: [FileTreeNode] = []
    private var fileTreeDelays: [Duration] = []

    // MARK: Çağrı kaydı
    public private(set) var reposCallCount = 0
    public private(set) var setRootsCalls: [RootsCall] = []
    public private(set) var fileTreeCalls: [String] = []
    public private(set) var watchCalls: [String] = []
    public private(set) var unwatchCalls: [String] = []
    /// O an açık izleyiciler — gerçek servisin yol sözlüğü gibi çağrı
    /// SIRASIYLA güncellenir (unwatch'tan sonra koşan watch izleyiciyi açık bırakır).
    public private(set) var liveWatchers: Set<String> = []

    public init() {}
    public init(repos: [Repo]) { self.reposToReturn = repos }

    public func setCapabilities(_ value: ProjectCapabilities, for path: String) {
        projectCapabilities[path] = value
    }

    public func searchContents(repoPath: String, paths: [String], query: ExplorerContentQuery) async throws -> ExplorerContentResult { ExplorerContentResult() }
    public func editFile(repoPath: String, edit: ExplorerFileEdit) async throws {}

    public func capabilities(repoPath: String) async -> ProjectCapabilities {
        projectCapabilities[repoPath] ?? ProjectCapabilities(
            isGitRepo: reposToReturn.first { $0.path == repoPath }?.isGitRepo ?? false
        )
    }

    public func setRepos(_ repos: [Repo]) {
        reposToReturn = repos
    }

    public func setFileTree(_ nodes: [FileTreeNode], for repoPath: String) {
        fileTrees[repoPath] = nodes
    }

    public func setDefaultFileTree(_ nodes: [FileTreeNode]) {
        defaultFileTree = nodes
    }

    /// Sıradaki taramaların gecikmeleri (yarış testleri): her tarama baştan birini tüketir.
    public func setFileTreeDelays(_ delays: [Duration]) {
        fileTreeDelays = delays
    }

    /// Store'lara repo event'i sürer (ör. `.fileTreeChanged`).
    public nonisolated func emit(_ event: RepoEvent) {
        broadcaster.send(event)
    }

    public func repos() async -> [Repo] {
        reposCallCount += 1
        return reposToReturn
    }

    public func setRoots(projectsRoot: String, additionalPaths: [AdditionalPath]) async {
        setRootsCalls.append(
            RootsCall(projectsRoot: projectsRoot, additionalPaths: additionalPaths)
        )
    }

    public func fileTree(repoPath: String) async -> [FileTreeNode] {
        fileTreeCalls.append(repoPath)
        if !fileTreeDelays.isEmpty {
            try? await Task.sleep(for: fileTreeDelays.removeFirst())
        }
        return fileTrees[repoPath] ?? defaultFileTree
    }

    public func watchFileTree(repoPath: String) async {
        watchCalls.append(repoPath)
        liveWatchers.insert(repoPath)
    }

    public func unwatchFileTree(repoPath: String) async {
        unwatchCalls.append(repoPath)
        liveWatchers.remove(repoPath)
    }

    /// Bir tüketici `events()` çağırana kadar `emit` edilen event'ler düşer.
    public nonisolated var subscriberCount: Int { subscriptions.value }

    public nonisolated func events() -> AsyncStream<RepoEvent> {
        let stream = broadcaster.stream()
        subscriptions.increment()
        return stream
    }
}
