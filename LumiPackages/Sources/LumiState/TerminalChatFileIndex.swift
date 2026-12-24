import Foundation
import LumiKit

/// `@dosya` menüsünün dosya kaynağı (karar 211). Ağaç checkout başına kısa
/// süre saklanır; arama ana thread dışında koşar.
@MainActor
public final class TerminalChatFileIndex {
    /// Menüde gösterilen en fazla dosya.
    public nonisolated static let resultLimit = 30
    static let lifetime: TimeInterval = 20

    private let isSearchable: (String) -> Bool
    private let tree: (String) async -> [FileTreeNode]
    private let now: () -> Date
    private var cached: [String: (nodes: [FileTreeNode], loadedAt: Date)] = [:]
    private var loading: [String: Task<[FileTreeNode], Never>] = [:]

    /// - Parameters:
    ///   - isSearchable: serbest terminalin dizini (ev dizini olabilir)
    ///     taranmaz — karar 108.
    ///   - tree: checkout'un dosya ağacı.
    public init(
        isSearchable: @escaping (String) -> Bool,
        tree: @escaping (String) async -> [FileTreeNode],
        now: @escaping () -> Date = Date.init
    ) {
        self.isSearchable = isSearchable
        self.tree = tree
        self.now = now
    }

    /// Boş sorguda ağacın ilk dosyaları, değilse ad / klasör eşleşmeleri.
    func search(_ query: String, in repoPath: String) async -> [String] {
        guard isSearchable(repoPath) else { return [] }
        let nodes = await nodes(of: repoPath)
        guard !Task.isCancelled else { return [] }
        return await Task.detached(priority: .userInitiated) {
            query.isEmpty
                ? Array(FavoriteFileSearch.filePaths(in: nodes.filter { !$0.isIgnored }).prefix(Self.resultLimit))
                : FavoriteFileSearch.search(nodes, query: query, limit: Self.resultLimit).map(\.path)
        }.value
    }

    private func nodes(of repoPath: String) async -> [FileTreeNode] {
        if let entry = cached[repoPath], now().timeIntervalSince(entry.loadedAt) < Self.lifetime { return entry.nodes }
        if let task = loading[repoPath] { return await task.value }
        let load = tree
        let task = Task { await load(repoPath) }
        loading[repoPath] = task
        let nodes = await task.value
        loading[repoPath] = nil
        cached = [repoPath: (nodes, now())]
        return nodes
    }
}
