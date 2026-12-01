import LumiKit
import LumiState
import SwiftUI

/// Settings ▸ General ▸ Project Paths satırını kaldırma onayı.
///
/// Satırın ✕'i yolu tek tıkla siliyordu; kök kaldırmak altındaki bütün
/// projeleri Projects panelinden düşürür. Lumi'nin ortak onay dialogu
/// (`ConfirmDialog`, karar 118) Settings'in ÜSTÜNDE açılır
/// (`ActiveDialog.stacksOverSettings`); iptal ya da onay Settings'e döner.
public struct RemoveProjectPathDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let state = shell.dialogs.removeProjectPathDialog {
            ConfirmDialog(
                icon: "folder.badge.minus",
                iconColor: Theme.error,
                title: Self.title(state),
                message: Self.message(state),
                note: Self.note(state),
                cancel: .init(title: "Cancel", perform: shell.cancelRemoveProjectPath),
                actions: [.init(title: "Remove", kind: .destructive, perform: shell.confirmRemoveProjectPath)]
            )
        }
    }

    /// Mesajda adı sayılan proje tavanı; gerisi "and N more".
    static let listedProjectLimit = 3

    static func title(_ state: RemoveProjectPathDialogState) -> String {
        state.entry.type == .root ? "Remove Root Directory?" : "Remove Repository?"
    }

    /// Ne kaybedileceğini söyler: Projects panelinden düşecek projeler.
    static func message(_ state: RemoveProjectPathDialogState) -> String {
        let projects = state.affectedProjects
        switch state.entry.type {
        case .root:
            let lead = "Lumi stops scanning this folder for projects."
            guard !projects.isEmpty else {
                return lead + " None of them are in your Projects panel right now."
            }
            let noun = projects.count == 1 ? "project" : "projects"
            let verb = projects.count == 1 ? "leaves" : "leave"
            return lead + " \(projects.count) \(noun) found under it \(verb) the Projects panel: "
                + listed(projects) + "."
        case .repo:
            guard let name = projects.first else {
                return "Lumi stops listing this repository. It isn't in your Projects panel right now."
            }
            return "Lumi stops listing this repository, and “\(name)” leaves the Projects panel."
        }
    }

    static func note(_ state: RemoveProjectPathDialogState) -> String {
        "\(state.entry.path)\nNothing on disk is deleted — add the path again to bring its projects back."
    }

    /// `a, b, c and 2 more` — uzun köklerde mesaj dialogu taşırmasın.
    static func listed(_ names: [String]) -> String {
        let shown = names.prefix(listedProjectLimit).map { "“\($0)”" }.joined(separator: ", ")
        let rest = names.count - listedProjectLimit
        return rest > 0 ? "\(shown) and \(rest) more" : shown
    }
}

#if DEBUG
#Preview("RemoveProjectPathDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.removeProjectPath(RemoveProjectPathDialogState(
        entry: AdditionalPath(id: "1", path: "~/Projects", type: .root),
        affectedProjects: ["word-puzzle", "lumi", "relay", "dashboard"]
    )))
    return RemoveProjectPathDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
