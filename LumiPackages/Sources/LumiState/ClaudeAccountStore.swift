import Foundation
import LumiKit
import Observation

/// Claude hesapları + yeni terminallerin hesap seçimi (karar 190).
///
/// Servis tek gerçek kaynaktır: her eylem güncel snapshot'ı döndürür, store
/// onu yansıtır. Aynı anda tek bir eylem koşar (`activity`) — iki login aynı
/// anda koşamaz; UI hangi satırın meşgul olduğunu bu değerden okur.
@Observable
@MainActor
public final class ClaudeAccountStore {
    /// Süren eylem. `.idle` dışında her hâlde bütün butonlar kilitlidir.
    public enum Activity: Equatable, Sendable {
        case idle
        case adding
        case reauthenticating(accountID: String)
        case removing(accountID: String)
        case switching(to: ClaudeAccountSelection)
    }

    public private(set) var snapshot: ClaudeAccountsSnapshot = .empty
    public private(set) var activity: Activity = .idle

    /// Kullanıcı süren login'i iptal etti; akışın hatası toast olmaz.
    @ObservationIgnored private var isCancellingLogin = false
    @ObservationIgnored private let service: any ClaudeAccountServicing
    @ObservationIgnored private let toasts: ToastStore
    /// Hesap değişince kullanım göstergesi başka bir hesabı gösterir —
    /// enjekte edilir, çünkü store `UsageStore`'u tanımak zorunda değil.
    @ObservationIgnored private let onAccountSwitched: @MainActor () -> Void
    /// Yeni terminallerin `CLAUDE_CONFIG_DIR`'i değişti (`nil` = System default).
    @ObservationIgnored private let onLaunchDirectoryChanged: @MainActor (String?) -> Void
    @ObservationIgnored private var appliedLaunchDirectory: String??

    public init(
        service: any ClaudeAccountServicing,
        toasts: ToastStore,
        onAccountSwitched: @escaping @MainActor () -> Void = {},
        onLaunchDirectoryChanged: @escaping @MainActor (String?) -> Void = { _ in }
    ) {
        self.service = service
        self.toasts = toasts
        self.onAccountSwitched = onAccountSwitched
        self.onLaunchDirectoryChanged = onLaunchDirectoryChanged
    }

    // MARK: - Türevler

    public var accounts: [ClaudeAccount] { snapshot.accounts }
    public var selection: ClaudeAccountSelection { snapshot.selection }
    public var systemDefaultEmail: String? { snapshot.systemDefaultEmail }
    public var cliIssue: String? { snapshot.cliIssue }
    public var isBusy: Bool { activity != .idle }
    public var activeAccount: ClaudeAccount? { snapshot.activeAccount }

    public func status(of account: ClaudeAccount) -> ClaudeAccountStatus {
        snapshot.status(of: account.id)
    }

    /// Topbar/popover etiketi: seçili hesabın e-postası (yeniden oturum açması
    /// gerekiyorsa bunu da söyler); System default'ta Mac'teki login'in
    /// e-postası, o da okunamazsa "System default".
    public var activeLabel: String {
        guard let account = activeAccount else { return systemDefaultEmail ?? Self.systemDefaultLabel }
        return snapshot.status(of: account.id) == .needsReauthentication ? "\(account.email) (sign in again)" : account.email
    }

    public static let systemDefaultLabel = "System default"

    public func isActive(_ selection: ClaudeAccountSelection) -> Bool {
        self.selection == selection
    }

    /// Tarayıcıda bir oturum açma akışı sürüyor mu? Ekleme ve yeniden
    /// doğrulama aynı akıştır — ikisinde de iptal sunulur.
    public var isSigningIn: Bool { activity == .adding || isReauthenticating }

    /// Yeni terminallerin hesabı: seçili hesabın home'u. Hesap yeniden oturum
    /// açmak zorunda olsa da o home verilir — System default'a sessizce düşmek
    /// iki hesabı karıştırmak olurdu (o terminalde Claude login ister).
    public var launchDirectory: String? {
        selection.accountID.flatMap { snapshot.configDirectories[$0] }
    }

    // MARK: - Terminal hesabı (karar 190 "karışmama görünür olsun")

    /// Hesap ayrımı görünür mü: en az bir yönetilen hesap varken (System
    /// default + ≥1 hesap). Tek hesapta hiçbir şey değişmez.
    public var showsTerminalAccounts: Bool { !accounts.isEmpty }

    public func account(forConfigDirectory directory: String?) -> ClaudeAccount? {
        snapshot.account(forConfigDirectory: directory)
    }

    /// Terminalin hesabının etiketi (tooltip): e-posta, System default'ta
    /// Mac login'inin e-postası. Hesap ayrımı görünmüyorsa `nil`.
    public func terminalAccountLabel(configDirectory: String?) -> String? {
        guard showsTerminalAccounts else { return nil }
        if let account = account(forConfigDirectory: configDirectory) { return account.email }
        guard configDirectory == nil else { return "Removed account" }
        return systemDefaultEmail.map { "\($0) (System default)" } ?? Self.systemDefaultLabel
    }

    /// Terminal, yeni terminallerin hesabından FARKLI bir hesapla mı çalışıyor?
    public func isTerminalAccountDifferent(configDirectory: String?) -> Bool {
        showsTerminalAccounts && configDirectory != launchDirectory
    }

    /// Bu hesapla çalışan terminal sayısı (silme onayı söylesin diye).
    public func runningTerminalCount(of account: ClaudeAccount, in terminals: [TerminalMeta]) -> Int {
        guard let directory = snapshot.configDirectories[account.id] else { return 0 }
        return terminals.filter { $0.claudeConfigDir == directory }.count
    }

    // MARK: - Karar 191: terminal başına hesap

    /// Kart header'ındaki hesap kontrolü görünür mü: en az bir yönetilen hesap
    /// var ve terminalin claude'u Lumi'nin doğrudan açtığı claude (Bash,
    /// Codex, elle başlatılmış ya da özel model launch'ı değil).
    public func canSwitchAccount(of meta: TerminalMeta) -> Bool {
        showsTerminalAccounts && meta.canSwitchClaudeAccount
    }

    /// Terminalin şu anki hesabı seçim diliyle (silinmiş hesabın home'u `nil`).
    public func terminalSelection(of meta: TerminalMeta) -> ClaudeAccountSelection? {
        guard let directory = meta.claudeConfigDir else { return .systemDefault }
        return account(forConfigDirectory: directory).map { .account($0.id) }
    }

    /// Hedef kullanılamıyorsa nedeni (menü satırı devre dışı + açıklama).
    public func switchUnavailableReason(_ selection: ClaudeAccountSelection) -> String? {
        guard case let .account(id) = selection else { return nil }
        if let cliIssue { return cliIssue }
        guard accounts.contains(where: { $0.id == id }), snapshot.configDirectories[id] != nil else {
            return "This account's folder is not available"
        }
        switch snapshot.status(of: id) {
        case .ready: return nil
        case .settingUp: return "Still being set up"
        case .needsReauthentication: return "Sign in again in Settings ▸ Accounts"
        }
    }

    public func label(for selection: ClaudeAccountSelection) -> String {
        switch selection {
        case .systemDefault: return systemDefaultEmail.map { "\($0) (System default)" } ?? Self.systemDefaultLabel
        case let .account(id): return accounts.first { $0.id == id }?.email ?? "Removed account"
        }
    }

    /// Karar 191 eki: geçiş dialogunun içeriği — devam edilecek konuşma var mı,
    /// yeni oturum sunulur mu (task'e bağlı terminalde hayır), turn sürüyor mu.
    public func switchDialog(
        for id: TerminalID, to selection: ClaudeAccountSelection, in terminals: TerminalListStore
    ) -> SwitchTerminalAccountDialogState? {
        guard let meta = terminals.liveMeta(id), canSwitchAccount(of: meta),
              terminalSelection(of: meta) != selection else { return nil }
        return SwitchTerminalAccountDialogState(
            terminalID: id, terminalTitle: meta.displayTitle, target: selection, targetLabel: label(for: selection),
            canContinue: meta.claudeSessionID != nil, isTaskBound: terminals.isTaskBound(id),
            isBusy: terminals.isBusyForRestart(id)
        )
    }

    /// Terminalin claude'unu hedef hesapla yeniden başlatır. Global seçim
    /// (`activeClaudeAccountId`) DEĞİŞMEZ. Hedef hazır değilse ya da claude
    /// çıkmazsa terminal eski hesabıyla sürer ve hata gösterilir.
    @discardableResult
    public func switchTerminal(
        _ id: TerminalID, to selection: ClaudeAccountSelection, continuesSession: Bool = true,
        in terminals: TerminalListStore
    ) async -> Bool {
        guard let meta = terminals.liveMeta(id), canSwitchAccount(of: meta) else { return false }
        if terminalSelection(of: meta) == selection { return true }
        if let reason = switchUnavailableReason(selection) {
            toasts.show(.error, title: "Can't switch account", message: reason)
            return false
        }
        let directory = selection.accountID.flatMap { snapshot.configDirectories[$0] }
        do {
            try await terminals.restartClaude(id, claudeConfigDirectory: directory, continuesSession: continuesSession)
        } catch {
            _ = toasts.reporting { throw error }
            return false
        }
        toasts.show(.success, title: "Terminal account: \(label(for: selection))",
                    message: continuesSession ? "Claude continues the same conversation." : "Claude started a new session.")
        return true
    }

    // MARK: - Eylemler

    public func load() async {
        apply(await service.accounts())
    }

    public func addAccount() async {
        let succeeded = await run(.adding) { [service] in try await service.addAccount() }
        guard succeeded, let account = accounts.last else { return }
        toasts.show(
            .success, title: "Account added",
            message: "\(account.email) is ready. Select it to use it for new Claude terminals."
        )
    }

    /// Süren login'i iptal eder (tarayıcı açıldı ama kullanıcı vazgeçti).
    /// İptalin doğurduğu "sign-in was cancelled" hatası toast olmaz.
    public func cancelPendingLogin() async {
        guard isSigningIn else { return }
        isCancellingLogin = true
        await service.cancelPendingLogin()
    }

    public func reauthenticate(_ account: ClaudeAccount) async {
        let succeeded = await run(.reauthenticating(accountID: account.id)) { [service] in
            try await service.reauthenticate(accountID: account.id)
        }
        guard succeeded else { return }
        toasts.show(.success, title: "Signed in again", message: "\(account.email) has fresh credentials.")
        // Seçili hesabın kimlik bilgisi değişti: gösterge eski hatayı taşımasın.
        if selection == .account(account.id) { onAccountSwitched() }
    }

    public func removeAccount(_ account: ClaudeAccount) async {
        let wasActive = selection == .account(account.id)
        let succeeded = await run(.removing(accountID: account.id)) { [service] in
            try await service.removeAccount(accountID: account.id)
        }
        guard succeeded else { return }
        toasts.show(
            .info,
            title: "Account removed",
            message: wasActive
                ? "\(account.email) was removed; new Claude terminals use your system login."
                : "\(account.email) was removed."
        )
        if wasActive { onAccountSwitched() }
    }

    public func select(_ selection: ClaudeAccountSelection) async {
        guard selection != self.selection else { return }
        let succeeded = await run(.switching(to: selection)) { [service] in
            try await service.select(selection)
        }
        guard succeeded else { return }
        onAccountSwitched()
        toasts.show(.success, title: "New Claude terminals: \(activeLabel)", message: ClaudeAccountStore.selectionNotice)
    }

    /// Seçimin ne yaptığını tek cümleyle söyler (toast + UI).
    public nonisolated static let selectionNotice = "Running terminals keep the account they started with."

    // MARK: - Ortak koridor

    private var isReauthenticating: Bool {
        if case .reauthenticating = activity { return true }
        return false
    }

    @discardableResult
    private func run(
        _ activity: Activity,
        _ operation: @escaping @MainActor () async throws -> ClaudeAccountsSnapshot
    ) async -> Bool {
        guard !isBusy else { return false }
        self.activity = activity
        isCancellingLogin = false
        defer {
            self.activity = .idle
            isCancellingLogin = false
        }
        do {
            apply(try await operation())
            return true
        } catch {
            if !isCancellingLogin { _ = toasts.reporting { throw error } }
            // Hata da durumu değiştirmiş olabilir (yarım kalan kurulum).
            apply(await service.accounts())
            return false
        }
    }

    private func apply(_ snapshot: ClaudeAccountsSnapshot) {
        self.snapshot = snapshot
        let directory = launchDirectory
        guard appliedLaunchDirectory != .some(directory) else { return }
        appliedLaunchDirectory = .some(directory)
        onLaunchDirectoryChanged(directory)
    }
}
