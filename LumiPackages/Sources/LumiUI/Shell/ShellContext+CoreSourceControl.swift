import LumiKit
import LumiState

/// Karar 47: Git commit mesajının Claude ile üretimi — `GitStore` ile
/// `CommitMessageAssistant` arasındaki koordinasyon.
extension ShellContext {
    /// Seçili değişikliklerden Claude ile mesaj üret ve alana yaz. Kullanıcı
    /// bu arada yazmaya başladıysa yanıt onu EZMEZ.
    public func generateGitCommitMessage(_ repoPath: String) async {
        let draftBefore = git.commitMessage(for: repoPath)
        let request = await git.commitMessageRequest(repoPath)
        guard let message = await commitAssistant.generate(repoPath, request: request) else { return }
        if git.commitMessage(for: repoPath) == draftBefore { git.setCommitMessage(message, for: repoPath) }
    }
}
