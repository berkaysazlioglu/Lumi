import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Settings ▸ Accounts: yeniden doğrulamanın geri bildirimi ve kullanıcının
/// iptal ettiği login'in hata toast'ı üretmemesi.
@MainActor
final class AccountStoreLoginFlowTests: XCTestCase {
    private static let personal = ClaudeAccount(
        id: "personal", email: "dev@example.com",
        createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
    )
    private static let work = ClaudeAccount(
        id: "work", email: "dev@company.com",
        createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
    )

    // MARK: - Yeniden doğrulama

    func testReauthenticatingTheActiveAccountRefreshesUsageAndConfirms() async {
        let service = FakeClaudeAccountService(snapshot: ClaudeAccountsSnapshot(
            accounts: [Self.personal, Self.work], selection: .account("work")
        ))
        let toasts = ToastStore(autoDismissAfter: 60)
        var refreshes = 0
        let store = ClaudeAccountStore(service: service, toasts: toasts, onAccountSwitched: { refreshes += 1 })
        await store.load()

        await store.reauthenticate(Self.work)

        XCTAssertEqual(refreshes, 1, "etkin hesabın yeni token'ı kullanım göstergesine iner")
        XCTAssertEqual(toasts.toasts.map(\.kind), [.success])
    }

    func testReauthenticatingAnotherAccountDoesNotRefreshUsage() async {
        let service = FakeClaudeAccountService(snapshot: ClaudeAccountsSnapshot(
            accounts: [Self.personal, Self.work], selection: .account("work")
        ))
        var refreshes = 0
        let store = ClaudeAccountStore(
            service: service, toasts: ToastStore(autoDismissAfter: 60), onAccountSwitched: { refreshes += 1 }
        )
        await store.load()

        await store.reauthenticate(Self.personal)

        XCTAssertEqual(refreshes, 0)
    }

    func testFailedReauthenticationShowsOnlyTheError() async {
        let service = FakeClaudeAccountService(snapshot: ClaudeAccountsSnapshot(
            accounts: [Self.work], selection: .account("work")
        ))
        await service.setError(.claudeAccountFailed(operation: "login", detail: "timed out"))
        let toasts = ToastStore(autoDismissAfter: 60)
        let store = ClaudeAccountStore(service: service, toasts: toasts)
        await store.load()

        await store.reauthenticate(Self.work)

        XCTAssertEqual(toasts.toasts.map(\.kind), [.error])
    }

    // MARK: - İptal

    func testCancelledSignInDoesNotRaiseAnErrorToast() async throws {
        let service = GatedLoginService()
        let toasts = ToastStore(autoDismissAfter: 60)
        let store = ClaudeAccountStore(service: service, toasts: toasts)

        let adding = Task { await store.addAccount() }
        try await waitUntil { await service.isWaiting() && store.isSigningIn }
        await store.cancelPendingLogin()
        await adding.value

        XCTAssertFalse(store.isBusy)
        XCTAssertTrue(toasts.toasts.isEmpty, "kullanıcı vazgeçti; hata gösterilmez")
    }

    func testSignInFailureWithoutCancelStillShowsTheError() async throws {
        let service = GatedLoginService()
        let toasts = ToastStore(autoDismissAfter: 60)
        let store = ClaudeAccountStore(service: service, toasts: toasts)

        let adding = Task { await store.addAccount() }
        try await waitUntil { await service.isWaiting() && store.isSigningIn }
        await service.fail() // tarayıcı akışı kendiliğinden bozuldu
        await adding.value

        XCTAssertEqual(toasts.toasts.map(\.kind), [.error])
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while await !condition() {
            if Date() > deadline { return XCTFail("koşul sağlanmadı") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Login'i dışarıdan bitirilene (iptal ya da hata) kadar askıda tutan çift.
private actor GatedLoginService: ClaudeAccountServicing {
    private var gate: CheckedContinuation<Void, Error>?

    func accounts() -> ClaudeAccountsSnapshot { .empty }
    func prepareAtLaunch() {}
    func refreshProfiles(accountIDs: [String]?) {}
    func selectedConfigDirectory() -> String? { nil }
    func resolvedResumeConfigDirectory(_ persisted: String?) -> String? { nil }

    func addAccount() async throws -> ClaudeAccountsSnapshot {
        try await withCheckedThrowingContinuation { gate = $0 }
        return .empty
    }

    func isWaiting() -> Bool { gate != nil }

    func cancelPendingLogin() {
        finish(with: LumiError.claudeAccountFailed(operation: "login", detail: "sign-in was cancelled"))
    }

    func fail() {
        finish(with: LumiError.claudeAccountFailed(operation: "login", detail: "browser closed"))
    }

    func reauthenticate(accountID: String) async throws -> ClaudeAccountsSnapshot { .empty }
    func removeAccount(accountID: String) async throws -> ClaudeAccountsSnapshot { .empty }
    func select(_ selection: ClaudeAccountSelection) async throws -> ClaudeAccountsSnapshot { .empty }

    private func finish(with error: Error) {
        gate?.resume(throwing: error)
        gate = nil
    }
}
