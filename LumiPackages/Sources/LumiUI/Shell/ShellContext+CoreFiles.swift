import Foundation
import LumiKit
import LumiState

/// Dosya sunumları ve Finder/çöp/tarayıcı yan etkileri: favori dosyalar (karar 107),
/// yapıştırılan görseller (karar 139) ve terminal link niyetleri (karar 57).
extension ShellContext {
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
            openImageFile(URL(fileURLWithPath: image.path))
        }
    }

    /// Karar 192: chat görseli (özgün dosya ya da transkriptten çözülen
    /// önbellek kopyası) Lumi viewer'ında — karar 139'un kök dışı görsel yolu.
    public func openImageFile(_ file: URL) {
        let directory = file.deletingLastPathComponent().path
        Task { await fileViewer.presentView(repoPath: directory, filePath: file.lastPathComponent) }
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

// MARK: - Chat linkleri (karar 211)

extension ShellContext {
    /// Claude'un cevabındaki link: web adresi tarayıcıda, dosya Lumi
    /// viewer'ında, klasör Finder'da açılır.
    func openChatLink(_ url: URL, workingDirectory: String) {
        switch TerminalChatLinkTarget.resolve(url, workingDirectory: workingDirectory) {
        case .external(let url):
            actions.openURL(url)
        case .file(let path) where remoteChat != nil:
            // Aynı yol bu Mac'te de olabilir ama o başka bir dosyadır.
            toasts.show(.error, title: "This file is on \(remoteChat?.hubName ?? "the hub")", message: path)
        case .file(let path):
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
                toasts.show(.error, title: "File not found", message: path)
                return
            }
            if isDirectory.boolValue {
                actions.revealPath(path)
            } else if path.hasPrefix(workingDirectory + "/") {
                let relative = String(path.dropFirst(workingDirectory.count + 1))
                Task { await fileViewer.presentView(repoPath: workingDirectory, filePath: relative) }
            } else {
                openImageFile(URL(fileURLWithPath: path))
            }
        case .invalid:
            break
        }
    }
}
