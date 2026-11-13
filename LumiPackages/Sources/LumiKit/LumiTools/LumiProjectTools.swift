import Foundation

/// Projects paneli araçları (karar 155): projeleri okuma, proje ve proje kökü
/// ekleme/kaldırma.
public enum LumiProjectTools {
    public static let listProjects = "list_projects"
    public static let addProject = "add_project"
    public static let removeProject = "remove_project"
    public static let addProjectRoot = "add_project_root"
    public static let removeProjectRoot = "remove_project_root"

    private static let pathSchema = #"{"type":"object","properties":{"path":{"type":"string","description":"Absolute folder path (~ is expanded)."}},"required":["path"],"additionalProperties":false}"#

    public static let specs: [OrchestratorToolSpec] = [
        OrchestratorToolSpec(
            name: listProjects,
            description: """
            List Lumi's Projects panel: each project, its checkouts (the project root plus \
            workspaces/worktrees with their branch) and the terminals open in each checkout. Terminals \
            opened outside any project are under `other`. Also returns the project roots Lumi scans \
            (`roots`) and the folders found there that are not in the panel yet (`available`).
            """,
            inputSchema: LumiTools.emptySchema
        ),
        OrchestratorToolSpec(
            name: addProject,
            description: """
            Add a folder to Lumi's Projects panel. A folder Lumi does not scan yet is registered first. \
            Fails if the folder does not exist or is a workspace of another project.
            """,
            inputSchema: pathSchema
        ),
        OrchestratorToolSpec(
            name: removeProject,
            description: """
            Remove a project from Lumi's Projects panel (nothing is deleted on disk). If terminals are \
            open in its checkouts the call fails unless `close_terminals` is true, which kills them. \
            Only when the user asked for it.
            """,
            inputSchema: #"{"type":"object","properties":{"path":{"type":"string","description":"Project path from list_projects."},"close_terminals":{"type":"boolean","description":"Kill the project's open terminals too. Default false."}},"required":["path"],"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: addProjectRoot,
            description: """
            Add a project root: a folder whose sub-folders Lumi offers as projects. Returns the folders \
            found there; add the wanted ones with add_project.
            """,
            inputSchema: pathSchema
        ),
        OrchestratorToolSpec(
            name: removeProjectRoot,
            description: """
            Remove a project root (a `roots` entry from list_projects). Its projects leave the \
            Projects panel; nothing is deleted on disk. Only when the user asked for it.
            """,
            inputSchema: pathSchema
        ),
    ]
}
