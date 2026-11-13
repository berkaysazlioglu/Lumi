import Foundation
import LumiKit

/// `LumiProjectTools`'un yürütücüsü (karar 155): Projects panelini okur, proje
/// ve proje kökü ekler/kaldırır. Kurallar arayüzünkilerle aynıdır (karar 65/119);
/// tek fark onayın Lumi dialogu değil, aracın `close_terminals` argümanı olmasıdır.
@MainActor
public final class LumiProjectToolbox: OrchestratorToolHandling {
    private let settings: SettingsStore
    private let workspaces: ProjectWorkspaceStore
    private let repos: RepoStore
    private let terminals: TerminalListStore
    private let navigation: NavigationStore
    private let directoryExists: (String) -> Bool
    private let now: @MainActor () -> Date

    public init(
        settings: SettingsStore,
        workspaces: ProjectWorkspaceStore,
        repos: RepoStore,
        terminals: TerminalListStore,
        navigation: NavigationStore,
        directoryExists: @escaping (String) -> Bool = LumiProjectToolbox.isDirectory,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.settings = settings
        self.workspaces = workspaces
        self.repos = repos
        self.terminals = terminals
        self.navigation = navigation
        self.directoryExists = directoryExists
        self.now = now
    }

    public nonisolated static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    public func call(name: String, arguments: Data) async -> OrchestratorToolResult {
        let args = LumiToolSupport.arguments(arguments)
        do {
            switch name {
            case LumiProjectTools.listProjects: return listProjects()
            case LumiProjectTools.addProject: return try await addProject(args)
            case LumiProjectTools.removeProject: return try await removeProject(args)
            case LumiProjectTools.addProjectRoot: return try await addProjectRoot(args)
            case LumiProjectTools.removeProjectRoot: return try await removeProjectRoot(args)
            default: return .failure("Unknown tool \(name).")
            }
        } catch let failure as LumiToolFailure {
            return .failure(failure.message)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: - list_projects

    private func listProjects() -> OrchestratorToolResult {
        let snapshot = ProjectTree.snapshot(
            favoritePaths: workspaces.sidebarProjectPaths,
            repos: repos.repos,
            workspaces: workspaces.records,
            terminals: terminals.terminals
        )
        let date = now()
        let projects: [[String: Any]] = snapshot.projects.map { project in
            [
                "name": project.name,
                "path": project.path,
                "checkouts": project.checkouts.map { checkout -> [String: Any] in
                    var row: [String: Any] = [
                        "title": checkout.title,
                        "kind": checkout.kind.rawValue,
                        "path": checkout.path,
                        "terminals": checkout.terminalIDs.compactMap(terminals.meta(for:)).map {
                            LumiToolSupport.summary($0, in: terminals, now: date)
                        },
                    ]
                    if let branch = checkout.branch { row["branch"] = branch }
                    return row
                },
            ]
        }
        let others: [[String: Any]] = snapshot.others.map { group in
            [
                "location": group.label,
                "path": group.path,
                "terminals": group.terminals.map { LumiToolSupport.summary($0, in: terminals, now: date) },
            ]
        }
        let inPanel = Set(workspaces.sidebarProjectPaths)
        let available: [[String: Any]] = projectCandidates
            .filter { !inPanel.contains($0.path) }
            .map { ["name": $0.name, "path": $0.path] }
        var payload: [String: Any] = ["projects": projects, "roots": roots.map(\.path)]
        if !others.isEmpty { payload["other"] = others }
        if !available.isEmpty { payload["available"] = available }
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(payload))
    }

    /// Proje olabilecek klasörler: yönetilen workspace'ler kendi projelerinin altındadır.
    private var projectCandidates: [Repo] {
        let managed = Set(workspaces.records.map(\.path))
        return repos.repos.filter { !managed.contains($0.path) }
    }

    private var roots: [AdditionalPath] {
        settings.current.additionalPaths.filter { $0.type == .root }
    }

    // MARK: - add_project / remove_project

    private func addProject(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let path = try LumiToolSupport.path(args)
        if workspaces.sidebarProjectPaths.contains(path), repos.repo(at: path) != nil {
            return OrchestratorToolResult(text: "\(path) is already in Projects.")
        }
        if let record = workspaces.records.first(where: { $0.path == path }) {
            throw LumiToolFailure("\(path) is a workspace of \(record.projectPath); it already appears under that project.")
        }
        guard directoryExists(path) else { throw LumiToolFailure("\(path) is not an existing folder.") }
        // ⌘O kuralı (karar 65): taranmayan klasör önce `repo` yolu olarak kaydedilir.
        if repos.repo(at: path) == nil {
            settings.addAdditionalPath(path, type: .repo)
            await rescan()
        }
        guard let repo = repos.repo(at: path) else {
            throw LumiToolFailure("Lumi could not register \(path) as a project.")
        }
        guard await workspaces.addProject(repo) else {
            throw LumiToolFailure("Lumi could not add \(repo.name) to Projects.")
        }
        return OrchestratorToolResult(text: "Added \(repo.name) (\(path)) to Projects.")
    }

    private func removeProject(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let path = try LumiToolSupport.path(args)
        guard let project = workspaces.addedProjects.first(where: { $0.path == path }) else {
            throw LumiToolFailure("\(path) is not a project in Projects; use a project path from list_projects.")
        }
        let checkouts = [project.path] + workspaces.workspaces(for: project.path).map(\.path)
        let open = terminals.terminals.filter { checkouts.contains($0.repoPath) }
        if !open.isEmpty, args["close_terminals"] as? Bool != true {
            throw LumiToolFailure(
                "\(project.name) has \(open.count) open terminal(s). Ask the user, then call again with close_terminals: true to kill them and remove the project."
            )
        }
        // Karar 65: listeden çıkan projenin açık checkout'ları da kapanır.
        for checkout in checkouts {
            if navigation.openTabs.contains(checkout) {
                navigation.closeTab(checkout)
            } else {
                terminals.closeAll(in: checkout)
            }
        }
        await workspaces.removeProject(project)
        guard !workspaces.sidebarProjectPaths.contains(project.path) else {
            throw LumiToolFailure("Lumi could not remove \(project.name) from Projects.")
        }
        let closed = open.isEmpty ? "" : " Closed \(open.count) terminal(s)."
        return OrchestratorToolResult(text: "Removed \(project.name) from Projects.\(closed)")
    }

    // MARK: - add_project_root / remove_project_root

    private func addProjectRoot(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let path = try LumiToolSupport.path(args)
        guard directoryExists(path) else { throw LumiToolFailure("\(path) is not an existing folder.") }
        if let existing = settings.current.additionalPaths.first(where: { AdditionalPath.isSameFolder($0.path, path) }) {
            guard existing.type != .root else { return OrchestratorToolResult(text: "\(path) is already a project root.") }
            throw LumiToolFailure("\(path) is already added as a single project; it cannot also be a root.")
        }
        settings.addAdditionalPath(path, type: .root)
        await rescan()
        let found = projectCandidates.filter { ($0.path as NSString).deletingLastPathComponent == path }
        let payload: [String: Any] = [
            "root": path,
            "found": found.map { ["name": $0.name, "path": $0.path] },
            "note": "Add the wanted folders to Projects with add_project.",
        ]
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(payload))
    }

    private func removeProjectRoot(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let path = try LumiToolSupport.path(args)
        guard let root = roots.first(where: { AdditionalPath.isSameFolder($0.path, path) }) else {
            throw LumiToolFailure("\(path) is not a project root; see `roots` in list_projects.")
        }
        settings.removeAdditionalPath(id: root.id)
        await rescan()
        return OrchestratorToolResult(text: "Removed project root \(root.path). Its projects left the Projects panel.")
    }

    /// Kök değişikliği config yan etkisini beklemeden uygulanır: araç sonucu yeni
    /// taramayı görmeli.
    private func rescan() async {
        await repos.applyRoots(
            projectsRoot: settings.current.projectsRoot,
            additionalPaths: settings.current.additionalPaths
        )
    }
}
