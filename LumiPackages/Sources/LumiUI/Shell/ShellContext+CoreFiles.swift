import Foundation
import LumiKit
import LumiState

/// Dosya sunumları ve Finder/çöp/tarayıcı yan etkileri: sağ panelin
/// (Explorer / Source Control) intent'leri, favori dosyalar (karar 107),
/// yapıştırılan görseller (karar 139) ve terminal link niyetleri (karar 57).
extension ShellContext {
    // MARK: - Sağ panel intent'leri (karar 136)

    /// Sağ panelden gelen göreli yolun checkout'u: panelin kendi hedefi
    /// (`toolsRepoPath`). Repo route'unda aktif repo'dur; All Terminals ve
    /// Custom View'da seçili terminalin checkout'u. Önceden `activeRepoPath`
    /// okunuyordu — karar 136 sağ paneli bu yüzeylere açtığından beri orada
    /// Explorer'da dosyaya tıklamak, diff/commit açmak, Reveal ve Trash
    /// sessizce hiçbir şey yapmıyordu.
    private var panelRepoPath: String? { toolsRepoPath }

    public func presentFile(_ filePath: String) {
        guard let repoPath = panelRepoPath else { return }
        Task { await fileViewer.presentView(repoPath: repoPath, filePath: filePath) }
    }

    public func presentDiff(_ filePath: String) {
        guard let repoPath = panelRepoPath else { return }
        Task { await fileViewer.presentDiff(repoPath: repoPath, filePath: filePath) }
    }

    public func presentCommit(_ commit: GitCommit, file: String? = nil) {
        guard let repoPath = panelRepoPath else { return }
        Task { await fileViewer.presentCommit(repoPath: repoPath, commit: commit, initialFile: file) }
    }

    public func reveal(_ relativePath: String) {
        guard let repoPath = panelRepoPath else { return }
        actions.reveal(repoPath, relativePath)
    }

    public func trash(_ relativePath: String) {
        guard let repoPath = panelRepoPath else { return }
        actions.trash(repoPath, relativePath)
    }

    // MARK: - Belirli checkout'taki dosyalar

    /// Karar 107: favori dosyayı checkout'ta Lumi viewer'ında açar ya da
    /// Finder'da gösterir. Dosya tık anında yeniden doğrulanır — menü açıkken
    /// silinen dosya boş viewer ya da sessiz Finder yerine uyarı verir.
    public func openFavoriteFile(_ relativePath: String, in checkoutPath: String, revealInFinder: Bool) {
        guard favoriteFiles.fileExists(relativePath, in: checkoutPath) else {
            toasts.show(.error, title: "File not found", message: "\(relativePath) was moved or deleted.")
            return
        }
        if revealInFinder {
            actions.revealPath(FavoriteFilePath.absolute(relativePath, in: checkoutPath))
        } else {
            Task { await fileViewer.presentView(repoPath: checkoutPath, filePath: relativePath) }
        }
    }

    /// Karar 139: görsel kök dışında (`/private/tmp`) durur; viewer dosyanın
    /// dizinini kök sayar.
    public func openPastedImage(_ image: ClaudePastedImage, revealInFinder: Bool) {
        if revealInFinder {
            actions.revealPath(image.path)
        } else {
            Task { await fileViewer.presentView(repoPath: image.directory, filePath: image.fileName) }
        }
    }

    // MARK: - Terminal link eylemleri (karar 57)

    /// Store yalnız niyeti üretir; sekme/FileViewer/Finder burada işletilir.
    public func performTerminalLinkIntent(_ intent: TerminalLinkIntent) {
        switch intent {
        case .openURL(let url):
            actions.openURL(url)
        case .switchWorkspace(let path):
            navigation.openTab(path)
        case .openFile(let repoPath, let filePath):
            Task { await fileViewer.presentView(repoPath: repoPath, filePath: filePath) }
        case .openWithDefaultApp(let path):
            actions.openPath(path)
        case .openInBrowser(let path):
            actions.openInBrowser(path)
        case .revealInFinder(let path):
            actions.revealPath(path)
        }
    }
}
