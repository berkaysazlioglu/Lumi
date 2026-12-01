import AppKit
import LumiKit
import LumiState
import SwiftUI

extension ProjectsPanel {
    /// Proje satırının sağ tık menüsü — view'dan bağımsız kurulur ki
    /// kompozisyonu test edilebilsin (karar 120: `Appearance…`).
    static func projectMenuItems(_ project: Repo, shell: ShellContext, isOperationRunning: Bool) -> [PopoverMenu.Item] {
        [
            .action("Create Workspace…", icon: "plus", isEnabled: !shell.workspaces.isCreating) {
                shell.dialogs.present(.createWorkspace(projectPath: project.path))
            },
            .divider,
            // Karar 120: renk + kök checkout ikonu/başlığı tek modalda.
            .action("Appearance…", icon: "paintpalette") {
                shell.dialogs.present(.projectAppearance(ProjectAppearanceDialogState(projectPath: project.path)))
            },
        ] + moveItems(project, shell: shell) + [
            .divider,
            .action("Reveal in Finder", icon: "folder") { shell.actions.revealPath(project.path) },
            .action("Copy Path", icon: "doc.on.doc") { Pasteboard.copy(project.path) },
            .divider,
            // Karar 158: projenin bütün checkout'larındaki terminaller, onayla.
            .action(
                "Close All Sessions", icon: "xmark.square", isDestructive: true,
                isEnabled: !shell.projectTerminals(of: project.path).isEmpty
            ) {
                shell.requestCloseProjectSessions(project)
            },
            .action(
                "Remove from Projects", icon: "trash", isDestructive: true,
                isEnabled: !(shell.workspaces.isCreating && isOperationRunning)
            ) {
                shell.requestRemoveProject(project)
            },
        ]
    }

    /// Karar 162: sürükle-bırakın klavye / VoiceOver karşılığı — menüye `⋯`
    /// butonundan da ulaşılır. Tek proje varken (ya da proje listede değilken)
    /// yoktur. Hedefler sürüklemenin "üstüne bırakma" kuralıyla aynıdır.
    static func moveItems(_ project: Repo, shell: ShellContext) -> [PopoverMenu.Item] {
        let order = shell.workspaces.addedProjects.map(\.path)
        guard order.count > 1, let index = order.firstIndex(of: project.path) else { return [] }
        let last = order.count - 1
        func move(onto target: Int) -> () -> Void {
            { Task { await shell.workspaces.moveProject(project.path, onto: order[target]) } }
        }
        return [
            .submenu("Move", icon: "arrow.up.arrow.down", items: [
                .action("Move Up", icon: "arrow.up", isEnabled: index > 0, action: move(onto: max(index - 1, 0))),
                .action("Move Down", icon: "arrow.down", isEnabled: index < last, action: move(onto: min(index + 1, last))),
                .divider,
                .action("Move to Top", icon: "arrow.up.to.line", isEnabled: index > 0, action: move(onto: 0)),
                .action("Move to Bottom", icon: "arrow.down.to.line", isEnabled: index < last, action: move(onto: last)),
            ]),
        ]
    }
}

/// Pano kopyası — tek yer (ExplorerRowView ile aynı çağrı).
enum Pasteboard {
    @MainActor
    static func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}
