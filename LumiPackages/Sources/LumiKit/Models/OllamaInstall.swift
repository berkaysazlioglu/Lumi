import Foundation

/// Bu Mac'teki Ollama kurulumu (karar 184). Lumi önce var olanı kullanır —
/// uygulama ya da yalnız CLI — ve ancak hiçbiri yoksa kendisi kurar.
public struct OllamaInstallation: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        /// `Ollama.app`: `open -a` ile açılır, sunucuyu kendisi başlatır.
        case app
        /// Yalnız `ollama` ikilisi (Homebrew formülü, elle kurulum): `ollama serve`.
        case cli
    }

    public let kind: Kind
    public let path: String

    public init(kind: Kind, path: String) {
        self.kind = kind
        self.path = path
    }

    public static func app(_ path: String) -> OllamaInstallation { .init(kind: .app, path: path) }
    public static func cli(_ path: String) -> OllamaInstallation { .init(kind: .cli, path: path) }

    public var kindName: String {
        switch kind {
        case .app: "Ollama.app"
        case .cli: "ollama CLI"
        }
    }

    /// `Ollama.app · /Applications/Ollama.app`
    public var summary: String { "\(kindName) · \(path)" }
}

/// Kurulumun aşaması; indirmede bayt ilerlemesi.
public struct OllamaInstallProgress: Sendable, Equatable {
    public enum Stage: String, Sendable, Equatable {
        case preparing
        case downloading
        case verifying
        case installing
    }

    public var stage: Stage
    public var completedBytes: Int64
    public var totalBytes: Int64

    public init(stage: Stage, completedBytes: Int64 = 0, totalBytes: Int64 = 0) {
        self.stage = stage
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }

    /// 0…1; yalnız indirmede ve toplam biliniyorsa.
    public var fraction: Double? {
        guard stage == .downloading, totalBytes > 0 else { return nil }
        return min(1, Double(completedBytes) / Double(totalBytes))
    }

    public var stageTitle: String {
        switch stage {
        case .preparing: "Finding the latest Ollama…"
        case .downloading: "Downloading Ollama…"
        case .verifying: "Checking the download…"
        case .installing: "Moving Ollama to Applications…"
        }
    }
}

/// Resmi Ollama.app'in kimliği: indirilen kopya kurulmadan önce buna karşı
/// doğrulanır (karar 184).
public enum OllamaAppIdentity {
    public static let bundleIdentifier = "com.electron.ollama"
    /// Ollama.app'i imzalayan Developer ID takımı.
    public static let developerTeam = "3MU9H2V9Y9"
    public static let appName = "Ollama.app"
    /// GitHub release'indeki macOS uygulama paketi (`ditto --keepParent` zip'i).
    public static let packageAssetName = "Ollama-darwin.zip"
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/ollama/ollama/releases/latest")!
}

/// GitHub'daki son Ollama release'inin macOS uygulama paketi.
public struct OllamaAppRelease: Sendable, Equatable {
    public let version: String
    public let downloadURL: URL
    public let sizeBytes: Int64
    /// GitHub'ın asset özeti (`digest: "sha256:…"`), küçük harf hex.
    public let sha256: String

    public init(version: String, downloadURL: URL, sizeBytes: Int64, sha256: String) {
        self.version = version
        self.downloadURL = downloadURL
        self.sizeBytes = sizeBytes
        self.sha256 = sha256
    }

    static let digestPrefix = "sha256:"
    static let sha256Length = 64

    /// `GET /repos/ollama/ollama/releases/latest` yanıtı. Paket, HTTPS
    /// `github.com` adresi ya da geçerli özet yoksa `nil` — doğrulanamayan
    /// paket indirilmez.
    public static func parse(_ data: Data) -> OllamaAppRelease? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let version = object["tag_name"] as? String, !version.isEmpty,
              let assets = object["assets"] as? [[String: Any]],
              let asset = assets.first(where: { $0["name"] as? String == OllamaAppIdentity.packageAssetName }),
              let rawURL = asset["browser_download_url"] as? String,
              let url = URL(string: rawURL), url.scheme == "https", url.host?.lowercased() == "github.com",
              let digest = (asset["digest"] as? String)?.lowercased(), digest.hasPrefix(digestPrefix)
        else { return nil }
        let hash = String(digest.dropFirst(digestPrefix.count))
        guard hash.count == sha256Length, hash.allSatisfy(\.isHexDigit) else { return nil }
        let size = (asset["size"] as? NSNumber)?.int64Value ?? 0
        return OllamaAppRelease(version: version, downloadURL: url, sizeBytes: size, sha256: hash)
    }
}
