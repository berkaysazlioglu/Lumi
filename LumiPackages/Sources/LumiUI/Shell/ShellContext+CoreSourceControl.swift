import LumiKit
import LumiState

/// Karar 47: Git commit / Plastic checkin mesajının Claude ile üretimi —
/// SCM store'u ile ortak `CommitMessageAssistant` arasındaki koordinasyon.
extension ShellContext {
    /// Seçili değişikliklerden Claude ile mesaj üret ve alana yaz. Kullanıcı
    /// bu arada yazmaya başladıysa yanıt onu EZMEZ.
    public func generateGitCommitMessage(_ repoPath: String) async {
        let draftBefore = git.commitMessage(for: repoPath)
        let request = await git.commitMessageRequest(repoPath)
        guard let message = await commitAssistant.generate(repoPath, request: request) else { return }
        if git.commitMessage(for: repoPath) == draftBefore { git.setCommitMessage(message, for: repoPath) }
    }

    public func generatePlasticCheckinMessage(_ repoPath: String) async {
        let draftBefore = plastic.checkinMessage(for: repoPath)
        let request = await plastic.checkinMessageRequest(repoPath)
        guard let message = await commitAssistant.generate(repoPath, request: request) else { return }
        if plastic.checkinMessage(for: repoPath) == draftBefore { plastic.setCheckinMessage(message, for: repoPath) }
    }
}
