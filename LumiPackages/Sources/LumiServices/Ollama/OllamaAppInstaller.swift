import Foundation
import LumiKit

/// Resmi Ollama.app'in kurulumu (karar 184). Güven zinciri Lumi'nin kendi
/// güncellemesininkiyle (karar 118) aynı biçimdedir:
/// 1. paket `ollama/ollama`'nın son GitHub release'inden (HTTPS) gelir ve
///    GitHub'ın yayımladığı asset özetiyle (`digest: sha256:…`) eşleşmek zorundadır,
/// 2. açılan `.app` Ollama'nın bundle kimliğini ve Developer ID takımını
///    (`OllamaAppIdentity`) taşımak zorundadır.
/// Biri tutmazsa hiçbir şey kurulmaz. Hedef yazılabilirse `/Applications`,
/// değilse `~/Applications`; orada aynı adla bir uygulama varsa üstüne yazılmaz.
/// Sahne dizini (`~/.lumi/ollama-install`) yalnız Lumi'nindir ve her denemede silinir.
struct OllamaAppInstaller: Sendable {
    static let metadataTimeout: TimeInterval = 15
    static let unpackTimeout: TimeInterval = 180
    static let defaultDestinations = ["/Applications", NSHomeDirectory() + "/Applications"]

    var transport: any HTTPTransporting
    var downloader: any FileDownloading = URLSessionFileDownloader()
    var runner: any ProcessRunning
    var signatures: any CodeSignatureVerifying = CodeSignatureVerifier()
    var stagingRoot: URL
    var destinations: [String] = OllamaAppInstaller.defaultDestinations

    func install(progress: @escaping @Sendable (OllamaInstallProgress) -> Void) async throws -> OllamaInstallation {
        progress(OllamaInstallProgress(stage: .preparing))
        let release = try await latestRelease()
        let target = try destinationDirectory().appendingPathComponent(OllamaAppIdentity.appName)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            throw Self.failure("\(target.path) already exists")
        }
        try? FileManager.default.removeItem(at: stagingRoot)
        defer { try? FileManager.default.removeItem(at: stagingRoot) }
        do {
            try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        } catch {
            throw Self.failure("could not create \(stagingRoot.path): \(error.localizedDescription)")
        }

        let zip = stagingRoot.appendingPathComponent(OllamaAppIdentity.packageAssetName)
        progress(OllamaInstallProgress(stage: .downloading, totalBytes: release.sizeBytes))
        try await downloader.download(release.downloadURL, to: zip) { done, total in
            progress(OllamaInstallProgress(stage: .downloading, completedBytes: done, totalBytes: total > 0 ? total : release.sizeBytes))
        }
        try Task.checkCancellation()

        progress(OllamaInstallProgress(stage: .verifying))
        guard try AppUpdateInstaller.sha256(of: zip) == release.sha256 else {
            throw Self.failure("the download does not match the checksum GitHub published for Ollama \(release.version)")
        }
        try await unpack(zip)
        let app = stagingRoot.appendingPathComponent(OllamaAppIdentity.appName)
        guard isOfficialApp(app) else {
            throw Self.failure("the downloaded app is not Ollama signed by its developer")
        }
        try Task.checkCancellation()

        progress(OllamaInstallProgress(stage: .installing))
        do {
            try FileManager.default.moveItem(at: app, to: target)
        } catch {
            throw Self.failure("could not move Ollama.app to \(target.deletingLastPathComponent().path): \(error.localizedDescription)")
        }
        return .app(target.path)
    }

    // MARK: - Adımlar

    private func latestRelease() async throws -> OllamaAppRelease {
        var request = URLRequest(url: OllamaAppIdentity.latestReleaseURL)
        request.timeoutInterval = Self.metadataTimeout
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw Self.failure("could not reach GitHub: \(error.localizedDescription)")
        }
        guard response.status == 200 else { throw Self.failure("GitHub answered HTTP \(response.status)") }
        guard let release = OllamaAppRelease.parse(response.body) else {
            throw Self.failure("the latest Ollama release has no verifiable macOS app")
        }
        return release
    }

    /// İlk yazılabilir hedef; `~/Applications` yoksa oluşturulur.
    private func destinationDirectory() throws -> URL {
        for directory in destinations {
            if !FileManager.default.fileExists(atPath: directory) {
                try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            }
            if FileManager.default.isWritableFile(atPath: directory) { return URL(fileURLWithPath: directory) }
        }
        throw Self.failure("none of \(destinations.joined(separator: ", ")) is writable")
    }

    private func unpack(_ zip: URL) async throws {
        let output = await runner.run(
            "/usr/bin/ditto", arguments: ["-x", "-k", zip.path, stagingRoot.path], timeout: Self.unpackTimeout
        )
        guard let output, output.exitCode == 0 else {
            throw Self.failure("could not unpack \(zip.lastPathComponent): \(output?.stderr ?? "timed out")")
        }
    }

    private func isOfficialApp(_ app: URL) -> Bool {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == OllamaAppIdentity.bundleIdentifier
        else { return false }
        return signatures.isSignedByDeveloperID(app, team: OllamaAppIdentity.developerTeam)
    }

    private static func failure(_ detail: String) -> LumiError {
        .ollamaFailed(operation: "install Ollama", detail: detail)
    }
}
