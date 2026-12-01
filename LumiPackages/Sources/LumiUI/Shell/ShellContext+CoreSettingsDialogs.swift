import LumiKit
import LumiState

/// Settings'ten ve Remote ▸ Mobile'dan açılan geri alınması zahmetli
/// eylemlerin onayları. İkisi de `ActiveDialog.stacksOverSettings`'tir:
/// Settings açıkken onun üstünde açılır, kapanınca Settings'e dönülür.
extension ShellContext {
    // MARK: - Settings ▸ General ▸ Project Paths

    /// Yolu hemen silmez: Projects'ten düşecek projeleri sayıp onay sorar.
    /// Kök kaldırmak altındaki bütün projeleri panelden düşürür ve tek tıkla
    /// (satırın ✕'i) yanlışlıkla tetiklenebiliyordu.
    public func requestRemoveProjectPath(_ entry: AdditionalPath) {
        dialogs.present(.removeProjectPath(RemoveProjectPathDialogState(
            entry: entry,
            affectedProjects: RemoveProjectPathDialogState.projectNames(
                removedWith: entry,
                from: workspaces.addedProjects
            )
        )))
    }

    public func confirmRemoveProjectPath() {
        guard let state = dialogs.removeProjectPathDialog else { return }
        dialogs.dismiss(.removeProjectPath(state))
        settings.removeAdditionalPath(id: state.entry.id)
    }

    public func cancelRemoveProjectPath() {
        guard let state = dialogs.removeProjectPathDialog else { return }
        dialogs.dismiss(.removeProjectPath(state))
    }

    // MARK: - Remote ▸ Mobile ▸ Regenerate Token (karar 22)

    /// Yeni token eski QR kodunu geçersiz kılar: eşleşmiş her telefon düşer
    /// ve yeniden taramak zorundadır. Bu yüzden onaysız koşmaz.
    public func requestRegenerateMobileToken() {
        dialogs.present(.regenerateMobileToken)
    }

    public func confirmRegenerateMobileToken() {
        guard dialogs.isPresenting(.regenerateMobileToken) else { return }
        dialogs.dismiss(.regenerateMobileToken)
        Task { await remote.regenerateToken() }
    }

    public func cancelRegenerateMobileToken() {
        dialogs.dismiss(.regenerateMobileToken)
    }
}
