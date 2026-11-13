import Foundation

/// Lumi'nin bildiği bir proje kökü: yol → görünen proje adı. Workspace'ler ve
/// worktree'ler kendi yollarıyla ama ait oldukları projenin adıyla girer.
public struct PromptProjectRoot: Sendable, Equatable {
    public let path: String
    public let name: String

    public init(path: String, name: String) {
        self.path = path
        self.name = name
    }
}

/// Çalışma dizininden proje adı (karar 152). Sıra:
/// 1. Lumi'nin bildiği kök (en uzun önek) — workspace'ler projesinin adını alır.
/// 2. Yönetilen workspace kökü (`~/lumi/workspaces/<Proje>/<checkout>`) — kaydı
///    silinmiş eski workspace'ler de projesine düşer.
/// 3. `.git` / `.plastic` taşıyan en yakın üst dizin — alt dizinde koşan oturum
///    (`Lumi/LumiPackages`) repo adını alır.
/// 4. Dizinin kendi adı.
///
/// Disk yoklaması `hasVCSMarker` ile enjekte edilir; sonuç dizin başına bir kez
/// hesaplanır (binlerce prompt birkaç yüz dizinden gelir).
public struct PromptProjectResolver {
    private let roots: [PromptProjectRoot]
    private let managedWorkspaceRoot: String?
    private let hasVCSMarker: (String) -> Bool
    private var cache: [String: String] = [:]

    public static let vcsMarkers = [".git", ".plastic"]

    public init(
        roots: [PromptProjectRoot],
        managedWorkspaceRoot: String?,
        hasVCSMarker: @escaping (String) -> Bool
    ) {
        // Uzun yol önce: iç içe köklerde en özgül olan kazanır.
        self.roots = roots
            .map { PromptProjectRoot(path: Self.normalized($0.path), name: $0.name) }
            .filter { !$0.path.isEmpty && !$0.name.isEmpty }
            .sorted { $0.path.count > $1.path.count }
        self.managedWorkspaceRoot = managedWorkspaceRoot.map(Self.normalized)
        self.hasVCSMarker = hasVCSMarker
    }

    public mutating func project(for cwd: String) -> String {
        let path = Self.normalized(cwd)
        if let cached = cache[path] { return cached }
        let name = resolve(path)
        cache[path] = name
        return name
    }

    private func resolve(_ path: String) -> String {
        guard !path.isEmpty else { return "unknown" }
        if let root = roots.first(where: { Self.contains($0.path, path) }) { return root.name }
        if let managedWorkspaceRoot, Self.contains(managedWorkspaceRoot, path), path != managedWorkspaceRoot {
            let relative = path.dropFirst(managedWorkspaceRoot.count + 1)
            if let project = relative.split(separator: "/").first { return String(project) }
        }
        var directory = path
        while directory.count > 1 {
            if hasVCSMarker(directory) { return (directory as NSString).lastPathComponent }
            directory = (directory as NSString).deletingLastPathComponent
        }
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? "unknown" : name
    }

    private static func normalized(_ path: String) -> String {
        var result = path.trimmingCharacters(in: .whitespaces)
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result
    }

    private static func contains(_ root: String, _ path: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }
}
