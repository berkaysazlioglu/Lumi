import Foundation
import LumiKit

/// Hesap ekleme / yeniden doğrulama / silme (karar 190).
extension ClaudeAccountService {
    // MARK: - Ekleme

    public func addAccount() async throws -> ClaudeAccountsSnapshot {
        let id = UUID().uuidString
        guard let configDir = locations.configDirectory(id) else {
            throw LumiError.claudeAccountFailed(operation: "add", detail: "invalid account id")
        }
        _ = try await setup.prepareDirectory(accountID: id)
        settingUp.insert(id)
        defer { settingUp.remove(id) }
        do {
            let identity = try await runLogin(configDir: configDir).identity
            let email = identity.email ?? ""
            let existing = await config.config().claudeAccounts
            guard !existing.contains(where: { $0.isSameIdentity(email: email, organizationUUID: identity.organizationUUID) })
            else {
                throw LumiError.claudeAccountFailed(operation: "add", detail: "\(email) is already added.")
            }
            guard await runSetup(accountID: id) else {
                throw LumiError.claudeAccountFailed(operation: "add", detail: "the account folder could not be set up")
            }
            let timestamp = now()
            let account = ClaudeAccount(
                id: id, email: email,
                organizationUUID: identity.organizationUUID, organizationName: identity.organizationName,
                createdAt: timestamp, updatedAt: timestamp, lastAuthenticatedAt: timestamp
            )
            try await config.updateConfig { $0.claudeAccounts.append(account) }
        } catch {
            // Yarım kalan girişin klasörü ve o klasörün Keychain kaydı silinir.
            await discardAccountFolder(id: id, configDir: configDir)
            throw error
        }
        credentialCache[id] = nil
        return await accounts()
    }

    // MARK: - Yeniden doğrulama

    public func reauthenticate(accountID: String) async throws -> ClaudeAccountsSnapshot {
        guard let account = await config.config().claudeAccounts.first(where: { $0.id == accountID }),
              let configDir = locations.configDirectory(accountID) else {
            throw LumiError.claudeAccountFailed(operation: "re-authenticate", detail: "account no longer exists")
        }
        _ = try await setup.prepareDirectory(accountID: accountID)
        // Yanlış hesapla giriş yapılırsa home eski hâline döner — iki hesabın
        // kimlik bilgisi aynı klasörde asla kalmaz.
        let previous = try await credentials.snapshot(configDir: configDir)
        let previousOauth = oauthAccount(configDir: configDir)
        settingUp.insert(accountID)
        defer {
            settingUp.remove(accountID)
            credentialCache[accountID] = nil
        }
        let identity: ClaudeIdentity
        do {
            identity = try await runLogin(configDir: configDir).identity
            try ensureSameAccount(identity, as: account)
        } catch {
            try? await credentials.restore(previous, configDir: configDir)
            restoreOauthAccount(previousOauth, configDir: configDir)
            throw error
        }
        await runSetup(accountID: accountID)
        let timestamp = now()
        try await config.updateConfig { value in
            guard let index = value.claudeAccounts.firstIndex(where: { $0.id == accountID }) else { return }
            value.claudeAccounts[index].email = identity.email ?? account.email
            value.claudeAccounts[index].organizationUUID = identity.organizationUUID ?? account.organizationUUID
            value.claudeAccounts[index].organizationName = identity.organizationName ?? account.organizationName
            value.claudeAccounts[index].updatedAt = timestamp
            value.claudeAccounts[index].lastAuthenticatedAt = timestamp
        }
        return await accounts()
    }

    private func ensureSameAccount(_ identity: ClaudeIdentity, as account: ClaudeAccount) throws {
        let email = identity.email ?? ""
        guard email.caseInsensitiveCompare(account.email) == .orderedSame,
              identity.organizationUUID == nil || account.organizationUUID == nil
                || identity.organizationUUID == account.organizationUUID else {
            throw LumiError.claudeAccountFailed(
                operation: "re-authenticate",
                detail: "signed in as \(email), but this row belongs to \(account.email) — nothing was changed"
            )
        }
    }

    // MARK: - Silme

    public func removeAccount(accountID: String) async throws -> ClaudeAccountsSnapshot {
        let value = await config.config()
        guard value.claudeAccounts.contains(where: { $0.id == accountID }) else { return await accounts() }
        guard let configDir = locations.configDirectory(accountID), locations.isTrusted(accountID) else {
            throw LumiError.claudeAccountFailed(operation: "remove", detail: "the account folder is not trusted")
        }
        if value.claudeAccountSelection == .account(accountID) {
            try await config.updateConfig { $0.claudeAccountSelection = .systemDefault }
        }
        try await deleteCredentials(configDir: configDir)
        try await setup.remove(accountID: accountID)
        try? await migration.store.removeLegacy(accountID: accountID)
        try await config.updateConfig { $0.claudeAccounts.removeAll { $0.id == accountID } }
        credentialCache[accountID] = nil
        return await accounts()
    }

    public func cancelPendingLogin() async {
        pendingLogin?.cancel()
    }

    // MARK: - Yardımcılar

    func runLogin(configDir: String) async throws -> ClaudeLoginSession.Result {
        if pendingLogin != nil {
            throw LumiError.claudeAccountFailed(operation: "login", detail: "a sign-in is already running")
        }
        let session = login
        let task = Task { try await session.run(configDir: configDir) }
        pendingLogin = task
        defer { pendingLogin = nil }
        cliIssue = nil
        return try await task.value
    }

    /// Home'un Keychain kaydı: launch yazımı + (farklıysa) çözülmüş yol yazımı.
    private func deleteCredentials(configDir: String) async throws {
        try await credentials.delete(configDir: configDir)
        let resolved = URL(fileURLWithPath: configDir).resolvingSymlinksInPath().path
        if resolved != configDir { try await credentials.delete(configDir: resolved) }
    }

    private func discardAccountFolder(id: String, configDir: String) async {
        do {
            try await deleteCredentials(configDir: configDir)
            try await setup.remove(accountID: id)
        } catch {
            Self.logger.error("could not discard unfinished sign-in: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func stateFile(configDir: String) -> URL {
        URL(fileURLWithPath: configDir).appendingPathComponent(ClaudeProfileLocations.stateFileName)
    }

    private func oauthAccount(configDir: String) -> [String: Any]? {
        ClaudeProfileState.oauthAccount(in: stateFile(configDir: configDir))
    }

    /// Yeniden doğrulama geri alınırken hesabın kendi `oauthAccount`'u geri konur.
    private func restoreOauthAccount(_ oauth: [String: Any]?, configDir: String) {
        let url = stateFile(configDir: configDir)
        guard var state = ClaudeProfileFiles.readObject(url).value,
              !ClaudeProfileFiles.isEqual(state["oauthAccount"], oauth) else { return }
        state["oauthAccount"] = oauth
        do {
            try ClaudeProfileFiles.writeAtomically(try ClaudeProfileFiles.encode(state), to: url, mode: 0o600)
        } catch {
            Self.logger.error("could not restore oauthAccount: \(error.localizedDescription, privacy: .public)")
        }
    }
}
