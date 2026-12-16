import Foundation

/// Claude hesaplarının eklenmesi/silinmesi/seçilmesi (karar 190 — karar 56'nın
/// "tek yüzeye materialize" modelinin yerini aldı).
///
/// Her yönetilen hesap kendi config dizininde (`~/.lumi/claude-accounts/
/// <uuid>/home`) yaşar ve kimlik bilgisi orada KALIR. Seçim = YENİ
/// terminallerin hesabı: spawn anında `CLAUDE_CONFIG_DIR` olarak verilir,
/// çalışan terminaller hesabını korur, kullanıcının kendi `~/.claude`'una
/// hiçbir şey yazılmaz. Her çağrı güncel listeyi + seçimi döndürür.
public protocol ClaudeAccountServicing: Sendable {
    /// Kayıtlı hesaplar + seçim + hesap durumları. Seçim diskteki hesaplara
    /// göre doğrulanır (silinmiş id System default'a düşer).
    func accounts() async -> ClaudeAccountsSnapshot

    /// Açılışta bir kez: karar 56 verisinin tek seferlik geçişi (idempotent,
    /// işaretli) + profillerin tazelenmesi. Hata yutulur, bootstrap bloklanmaz.
    func prepareAtLaunch() async

    /// Profilleri varsayılan home'la yeniden senkronlar (settings — Lumi
    /// hook'ları dahil —, `.claude.json` yapılandırması, yeni paylaşılan
    /// girdiler). `nil` = bütün hesaplar.
    func refreshProfiles(accountIDs: [String]?) async

    /// Yeni hesap ekler: hesabın KENDİ home'unda `claude auth login` koşar.
    /// Zaten ekli bir hesap (e-posta + organizasyon) reddedilir.
    func addAccount() async throws -> ClaudeAccountsSnapshot

    /// Süren `addAccount`/`reauthenticate` login'ini iptal eder.
    func cancelPendingLogin() async

    /// Hesabı kendi home'unda yeniden doğrular. Başka bir hesapla giriş
    /// yapılırsa önceki kimlik bilgisi geri konur ve hata döner.
    func reauthenticate(accountID: String) async throws -> ClaudeAccountsSnapshot

    /// Hesabı, home'unu (symlink'ler takip edilmeden) ve o home'un Keychain
    /// kaydını siler. Seçili hesap silinirse seçim System default'a döner.
    func removeAccount(accountID: String) async throws -> ClaudeAccountsSnapshot

    /// Yeni terminallerin hesabını değiştirir. Hiçbir kimlik bilgisi dosyasına
    /// yazmaz; yalnız hazır hesap seçilebilir.
    func select(_ selection: ClaudeAccountSelection) async throws -> ClaudeAccountsSnapshot

    /// Yeni süreçlerin `CLAUDE_CONFIG_DIR`'i: seçili hazır hesabın home'u;
    /// `nil` = System default (kullanıcının kendi ortamı).
    func selectedConfigDirectory() async -> String?

    /// Kalıcı resume kaydının hesabı (karar 190): `nil` (eski kayıt) → seçili
    /// hesap; boş dize → System default; yol → yalnız hâlâ yapılandırılmış,
    /// güvenilir ve hazır bir hesabın home'uysa o, değilse seçili hesap.
    /// Dönüş `nil` = System default.
    func resolvedResumeConfigDirectory(_ persisted: String?) async -> String?
}

/// Bir hesabın kullanılabilirliği (karar 190).
public enum ClaudeAccountStatus: Sendable, Equatable {
    /// Profil kurulu, kimlik bilgisi yerinde.
    case ready
    /// Profil henüz kurulmadı / yarım kaldı (kurulum ya da geçiş sürüyor).
    case settingUp
    /// Kimlik bilgisi yok ya da geçiş tohumlayamadı — Re-authenticate gerekir.
    case needsReauthentication
}

/// Servisin UI'a döndürdüğü tam durum.
public struct ClaudeAccountsSnapshot: Sendable, Equatable {
    public let accounts: [ClaudeAccount]
    public let selection: ClaudeAccountSelection
    /// Mac'teki kendi Claude login'inin e-postası (`System default` satırı
    /// adıyla görünsün diye). Okunamazsa `nil`.
    public let systemDefaultEmail: String?
    /// Hesap id'si → durum. Kaydı olmayan hesap `.ready` sayılır.
    public let statuses: [String: ClaudeAccountStatus]
    /// Hesap id'si → `CLAUDE_CONFIG_DIR` (terminalin hesabını bulmak için).
    public let configDirectories: [String: String]
    /// Kurulu CLI hesap ayrımını desteklemiyorsa kullanıcıya gösterilecek metin.
    public let cliIssue: String?

    public init(
        accounts: [ClaudeAccount],
        selection: ClaudeAccountSelection,
        systemDefaultEmail: String? = nil,
        statuses: [String: ClaudeAccountStatus] = [:],
        configDirectories: [String: String] = [:],
        cliIssue: String? = nil
    ) {
        self.accounts = accounts
        self.selection = selection
        self.systemDefaultEmail = systemDefaultEmail
        self.statuses = statuses
        self.configDirectories = configDirectories
        self.cliIssue = cliIssue
    }

    public static let empty = ClaudeAccountsSnapshot(accounts: [], selection: .systemDefault)

    public var activeAccount: ClaudeAccount? {
        selection.accountID.flatMap { id in accounts.first { $0.id == id } }
    }

    public func status(of accountID: String) -> ClaudeAccountStatus {
        statuses[accountID] ?? .ready
    }

    /// Verilen config dizini hangi yönetilen hesabın? `nil` = System default
    /// ya da tanınmayan dizin.
    public func account(forConfigDirectory directory: String?) -> ClaudeAccount? {
        guard let directory else { return nil }
        let id = configDirectories.first { $0.value == directory }?.key
        return id.flatMap { id in accounts.first { $0.id == id } }
    }
}
