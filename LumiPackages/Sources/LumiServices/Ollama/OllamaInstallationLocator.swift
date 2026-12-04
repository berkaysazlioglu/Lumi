import AppKit
import Foundation
import LumiKit

/// Bu Mac'te Ollama'yı arar (karar 184): Lumi var olan kurulumu kullanır,
/// yenisini ancak hiçbiri bulunamazsa kurar. Sıra:
/// 1. standart yollardaki `Ollama.app`,
/// 2. LaunchServices'in bildiği `com.electron.ollama` (başka klasöre taşınmış uygulama),
/// 3. `ollama` CLI (`which` + Homebrew dizinleri). Uygulamanın kurduğu
///    `/usr/local/bin/ollama` bağlantısı bir `.app`'in içine çıkıyorsa o uygulama sayılır.
///
/// Çöp kutusundaki, bağlı disk görüntüsündeki (`/Volumes/…`) ve App
/// Translocation altındaki kopyalar kurulum sayılmaz.
struct OllamaInstallationLocator: Sendable {
    static let defaultAppPaths = [
        "/Applications/\(OllamaAppIdentity.appName)",
        NSHomeDirectory() + "/Applications/\(OllamaAppIdentity.appName)",
    ]

    var appPaths: [String] = OllamaInstallationLocator.defaultAppPaths
    var registeredApps: @Sendable () -> [String] = OllamaInstallationLocator.launchServicesApps
    var binaryLocator: any BinaryLocating = SystemBinaryLocator()
    var fileExists: @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    var resolveSymlinks: @Sendable (String) -> String = { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }

    func locate() async -> OllamaInstallation? {
        if let app = appPaths.first(where: fileExists) { return .app(app) }
        if let app = registeredApps().first(where: { Self.isUsable($0) && fileExists($0) }) { return .app(app) }
        guard let binary = await binaryLocator.locate("ollama") else { return nil }
        if let bundle = Self.enclosingApp(of: resolveSymlinks(binary)), Self.isUsable(bundle) {
            return .app(bundle)
        }
        return .cli(binary)
    }

    /// Kalıcı bir kurulum yeri mi (çöp, disk görüntüsü, translocation değil).
    static func isUsable(_ path: String) -> Bool {
        !path.contains("/.Trash/") && !path.hasPrefix("/Volumes/") && !path.contains("/AppTranslocation/")
    }

    /// `/Applications/Ollama.app/Contents/Resources/ollama` → `/Applications/Ollama.app`.
    static func enclosingApp(of path: String) -> String? {
        var components: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            components.append(String(component))
            if component.hasSuffix(".app") { return "/" + components.joined(separator: "/") }
        }
        return nil
    }

    static func launchServicesApps() -> [String] {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: OllamaAppIdentity.bundleIdentifier).map(\.path)
    }
}
