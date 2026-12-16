import Foundation
import LumiKit

/// Hesap başına Claude profil home'larının yerleri ve yol güvenliği (karar 190).
///
/// Yerleşim: `<root>/<uuid>/home` hesabın `CLAUDE_CONFIG_DIR`'idir;
/// `<root>/<uuid>/profile.json` sahiplik işaretidir (kurulumun EN SONUNDA
/// yazılır), `<root>/<uuid>/settings-sync.json` settings senkronunun özet
/// kaydıdır. İkisi de Claude'un okuduğu klasörün DIŞINDADIR.
///
/// Saf yol hesabı + salt okunur `lstat` kontrolleri; yazma yoktur.
public struct ClaudeProfileLocations: Sendable {
    public static let homeDirectoryName = "home"
    public static let markerFileName = "profile.json"
    public static let settingsRecordFileName = "settings-sync.json"
    public static let stateFileName = ".claude.json"

    /// `~/.lumi/claude-accounts`.
    public let root: URL
    /// Kullanıcının ev dizini.
    public let userHome: URL
    /// Kullanıcının kendi `CLAUDE_CONFIG_DIR`'i (literal); yoksa `nil`.
    public let userConfigDirectory: String?

    public init(root: URL, userHome: URL, userConfigDirectory: String?) {
        self.root = root.standardizedFileURL
        self.userHome = userHome.standardizedFileURL
        self.userConfigDirectory = userConfigDirectory
    }

    /// Lumi'nin kendi süreç ortamından.
    public init(
        paths: LumiPaths,
        userHome: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.init(
            root: paths.claudeAccountsDir,
            userHome: userHome,
            userConfigDirectory: ClaudeConfigDirectoryEnvironment.userConfigDirectory(in: environment)
        )
    }

    // MARK: - Varsayılan home (System default)

    /// Kullanıcının kendi Claude config dizini: `CLAUDE_CONFIG_DIR` ya da `~/.claude`.
    public var defaultHome: URL {
        userConfigDirectory.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? userHome.appendingPathComponent(".claude")
    }

    /// Claude Code'un global durum dosyası: `CLAUDE_CONFIG_DIR` varsa
    /// `<dir>/.claude.json`, yoksa `~/.claude.json` (CLI'ın kendi çözümlemesi —
    /// `~/.claude/.claude.json` DEĞİL).
    public var defaultStateFile: URL {
        guard let userConfigDirectory else { return userHome.appendingPathComponent(Self.stateFileName) }
        return URL(fileURLWithPath: (userConfigDirectory as NSString).expandingTildeInPath)
            .appendingPathComponent(Self.stateFileName)
    }

    /// `~/.claude` varsayılan home'sa `CLAUDE.md` kopyalanmaz, import edilir.
    public var defaultHomeIsStandard: Bool {
        defaultHome.standardizedFileURL.path == userHome.appendingPathComponent(".claude").standardizedFileURL.path
    }

    // MARK: - Hesap yolları

    /// `nil` = id bir UUID değil (yol bileşenine giren her id burada süzülür).
    public func accountDirectory(_ accountID: String) -> URL? {
        guard UUID(uuidString: accountID) != nil else { return nil }
        return root.appendingPathComponent(accountID, isDirectory: true)
    }

    public func home(_ accountID: String) -> URL? {
        accountDirectory(accountID)?.appendingPathComponent(Self.homeDirectoryName, isDirectory: true)
    }

    /// `CLAUDE_CONFIG_DIR` olarak verilen TEK yazım. Login ve launch aynı
    /// dizeyi kullanmak zorundadır: Claude Code Keychain servis adını bu
    /// dizenin özetinden türetir (`Claude Code-credentials-<sha256[:8]>`).
    public func configDirectory(_ accountID: String) -> String? {
        home(accountID).map { $0.standardizedFileURL.path }
    }

    public func marker(_ accountID: String) -> URL? {
        accountDirectory(accountID)?.appendingPathComponent(Self.markerFileName)
    }

    public func settingsRecord(_ accountID: String) -> URL? {
        accountDirectory(accountID)?.appendingPathComponent(Self.settingsRecordFileName)
    }

    /// Verilen config dizini hangi hesabın home'u? (Yalnız yol eşleşmesi.)
    public func accountID(forConfigDirectory directory: String, among ids: [String]) -> String? {
        let candidate = URL(fileURLWithPath: directory).standardizedFileURL.path
        return ids.first { configDirectory($0) == candidate }
    }

    // MARK: - Güvenlik

    /// Home güvenilir mi: beklenen yerde, kök → hesap → home zincirinde symlink
    /// yok ve kullanıcının varsayılan home'larıyla iç içe değil.
    public func isTrusted(_ accountID: String) -> Bool {
        (try? validate(accountID)) != nil
    }

    /// Yazma/silme öncesi kapı. Hata = dokunma.
    @discardableResult
    public func validate(_ accountID: String) throws -> URL {
        guard let accountDirectory = accountDirectory(accountID), let home = home(accountID) else {
            throw Self.refusal("invalid account id")
        }
        for url in [root, accountDirectory, home] where ClaudeProfileFiles.isSymbolicLink(url) {
            throw Self.refusal("\(url.lastPathComponent) is a symbolic link")
        }
        for other in defaultHomeCandidates where Self.overlaps(home, other) {
            throw Self.refusal("the account folder overlaps your own Claude folder")
        }
        return home
    }

    /// Varsayılan Claude home adayları — profil hiçbiriyle iç içe olamaz.
    var defaultHomeCandidates: [URL] {
        var urls = [userHome.appendingPathComponent(".claude"), userHome.appendingPathComponent(".config/claude")]
        if let userConfigDirectory {
            urls.append(URL(fileURLWithPath: (userConfigDirectory as NSString).expandingTildeInPath))
        }
        return urls
    }

    /// İki yol aynı mı ya da biri ötekinin içinde mi (ataların symlink'leri çözülerek).
    static func overlaps(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = ClaudeProfileFiles.canonicalPath(lhs)
        let right = ClaudeProfileFiles.canonicalPath(rhs)
        return left == right || left.hasPrefix(right + "/") || right.hasPrefix(left + "/")
    }

    /// Diskteki, güvenilir ve kurulumu tamamlanmış (işaretli) home'lar.
    public func preparedHomes(accountIDs: [String]) -> [URL] {
        accountIDs.compactMap { id in
            guard isTrusted(id), isPrepared(id), let home = home(id) else { return nil }
            return home
        }
    }

    /// Diskteki bütün hazır home'lar (config'i okumadan — senkron çağıranlar
    /// için: çalışan sohbet kontrolü, klasör güven işareti).
    public func preparedHomesOnDisk() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return preparedHomes(accountIDs: names.filter { UUID(uuidString: $0) != nil }.sorted())
    }

    /// Kurulum tamamlanmış mı: işaret var, bu hesaba ait ve home bir dizin.
    public func isPrepared(_ accountID: String) -> Bool {
        guard let marker = marker(accountID), let home = home(accountID),
              ClaudeProfileFiles.isDirectory(home), !ClaudeProfileFiles.isSymbolicLink(marker),
              let object = ClaudeProfileFiles.readObject(marker).value else { return false }
        return object["accountId"] as? String == accountID
    }

    static func refusal(_ detail: String) -> LumiError {
        LumiError.claudeAccountFailed(operation: "profile", detail: detail)
    }
}
