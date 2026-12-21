import LumiKit
import LumiState

/// Sağ proje panelinin (Explorer / Source Control / History) dosya
/// eylemleri — hedef checkout AÇIKÇA verilir.
///
/// `presentFile(_:)` / `reveal(_:)` ailesi `activeRepoPath`'e (yalnız repo
/// route'u) bağlıdır. Karar 136'dan beri panel All Terminals ve Custom
/// View'da da açılır ve seçili terminalin checkout'unu (`toolsRepoPath`)
/// gösterir; orada `activeRepoPath` nil olduğu için dosyaya tıklamak, diff /
/// commit açmak, Finder'da göstermek ve çöpe taşımak SESSİZCE hiçbir şey
/// yapmıyordu. Panel görünümleri kendi `repoPath`lerini bu intent'lere verir.
extension ShellContext {
    func presentFile(_ filePath: String, in repoPath: String) {
        Task { await fileViewer.presentView(repoPath: repoPath, filePath: filePath) }
    }

    func presentDiff(_ filePath: String, in repoPath: String) {
        Task { await fileViewer.presentDiff(repoPath: repoPath, filePath: filePath) }
    }

    func presentCommit(_ commit: GitCommit, in repoPath: String, file: String? = nil) {
        Task { await fileViewer.presentCommit(repoPath: repoPath, commit: commit, initialFile: file) }
    }

    /// `relativePath` boşsa checkout kökü gösterilir.
    func reveal(_ relativePath: String, in repoPath: String) {
        actions.reveal(repoPath, relativePath)
    }

    func trash(_ relativePath: String, in repoPath: String) {
        actions.trash(repoPath, relativePath)
    }

    /// Explorer'ın ↻'u: dosya ağacı + checkout'un kaynak kontrolü — dosya
    /// izleyicisi köprüsünün tazelediği her şey (`RepoFeatureAssembly`).
    /// Yetenek bilgisi ağaç taramasında tazelendiği için kapı ondan sonra okunur.
    func refreshProjectTools(_ repoPath: String) async {
        await repos.loadFileTree(repoPath)
        if repos.capabilities[repoPath]?.isGitRepo == true { await git.refresh(repoPath) }
    }
}
