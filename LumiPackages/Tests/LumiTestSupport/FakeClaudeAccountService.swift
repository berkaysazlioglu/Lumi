import Foundation
import LumiKit

/// `ClaudeAccountServicing` test ikamesi (karar 190). Hesap listesini bellekte
/// tutar; `claude` binary'si ve keychain'e hiç dokunmaz. Hesabın config dizini
/// `snapshot.configDirectories`'ten okunur (yoksa `/fake/<id>`).
public actor FakeClaudeAccountService: ClaudeAccountServicing {
    public private(set) var addCount = 0
    public private(set) var cancelCount = 0
    public private(set) var reauthenticated: [String] = []
    public private(set) var removed: [String] = []
    public private(set) var selections: [ClaudeAccountSelection] = []
    public private(set) var prepareCount = 0
    public private(set) var refreshedAccountIDs: [[String]?] = []
    public private(set) var resumeQueries: [String?] = []

    private var snapshot: ClaudeAccountsSnapshot
    private var error: LumiError?
    /// `addAccount` çağrısında listeye eklenecek hesap.
    private var nextAccount: ClaudeAccount?

    public init(snapshot: ClaudeAccountsSnapshot = .empty) {
        self.snapshot = snapshot
    }

    public func seed(_ snapshot: ClaudeAccountsSnapshot) {
        self.snapshot = snapshot
    }

    public func setError(_ error: LumiError?) {
        self.error = error
    }

    public func setNextAccount(_ account: ClaudeAccount?) {
        nextAccount = account
    }

    public func accounts() async -> ClaudeAccountsSnapshot { snapshot }

    public func prepareAtLaunch() async {
        prepareCount += 1
    }

    public func refreshProfiles(accountIDs: [String]?) async {
        refreshedAccountIDs.append(accountIDs)
    }

    public func selectedConfigDirectory() async -> String? {
        snapshot.selection.accountID.map(configDirectory)
    }

    public func resolvedResumeConfigDirectory(_ persisted: String?) async -> String? {
        resumeQueries.append(persisted)
        guard let persisted else { return await selectedConfigDirectory() }
        if persisted.isEmpty { return nil }
        let known = snapshot.accounts.map { configDirectory($0.id) }
        return known.contains(persisted) ? persisted : await selectedConfigDirectory()
    }

    public func configDirectory(_ accountID: String) -> String {
        snapshot.configDirectories[accountID] ?? "/fake/\(accountID)"
    }

    public func addAccount() async throws -> ClaudeAccountsSnapshot {
        addCount += 1
        try failIfNeeded()
        if let account = nextAccount {
            snapshot = rebuilt(accounts: snapshot.accounts + [account], selection: snapshot.selection)
        }
        return snapshot
    }

    public func cancelPendingLogin() async {
        cancelCount += 1
    }

    public func reauthenticate(accountID: String) async throws -> ClaudeAccountsSnapshot {
        reauthenticated.append(accountID)
        try failIfNeeded()
        return snapshot
    }

    public func removeAccount(accountID: String) async throws -> ClaudeAccountsSnapshot {
        removed.append(accountID)
        try failIfNeeded()
        let remaining = snapshot.accounts.filter { $0.id != accountID }
        let selection: ClaudeAccountSelection = snapshot.selection == .account(accountID)
            ? .systemDefault : snapshot.selection
        snapshot = rebuilt(accounts: remaining, selection: selection)
        return snapshot
    }

    public func select(_ selection: ClaudeAccountSelection) async throws -> ClaudeAccountsSnapshot {
        selections.append(selection)
        try failIfNeeded()
        snapshot = rebuilt(accounts: snapshot.accounts, selection: selection)
        return snapshot
    }

    private func rebuilt(accounts: [ClaudeAccount], selection: ClaudeAccountSelection) -> ClaudeAccountsSnapshot {
        ClaudeAccountsSnapshot(
            accounts: accounts, selection: selection, systemDefaultEmail: snapshot.systemDefaultEmail,
            statuses: snapshot.statuses, configDirectories: snapshot.configDirectories, cliIssue: snapshot.cliIssue
        )
    }

    private func failIfNeeded() throws {
        if let error { throw error }
    }
}
