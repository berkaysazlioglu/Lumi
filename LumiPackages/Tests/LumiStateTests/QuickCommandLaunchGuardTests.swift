import Foundation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Start App'in çift tıkla iki kez başlamaması (karar 93 `open -n` ister —
/// ikinci başlatma uygulamanın ikinci kopyasını açar).
@MainActor
final class QuickCommandLaunchGuardTests: XCTestCase {
    private var launcher: FakeQuickCommandBackgroundLauncher!
    private var toasts: ToastStore!

    private let command = ProjectQuickCommand(
        id: "s", projectPath: "/p", name: "Start App", script: "open -n -a App", role: .startApp
    )
    private let main = QuickCommandContext(path: "/p", projectPath: "/p", name: "p", branch: "main")
    private let review = QuickCommandContext(path: "/w/review", projectPath: "/p", name: "review", branch: "r")

    override func setUp() async throws {
        launcher = FakeQuickCommandBackgroundLauncher()
        toasts = ToastStore()
    }

    private func makeStore(settle: Duration) -> QuickCommandStore {
        QuickCommandStore(
            config: FakeConfigService(), generator: FakeQuickCommandGenerator(),
            scripts: FakeQuickCommandScriptWriter(), launcher: launcher,
            toasts: toasts, launchSettle: settle
        )
    }

    func testSecondLaunchWithinSettleIsIgnored() async {
        let store = makeStore(settle: .seconds(60))

        let first = await store.launchInBackground(command, context: main)
        let second = await store.launchInBackground(command, context: main)

        XCTAssertNotNil(first)
        XCTAssertNil(second, "çift tıkın ikinci yarısı no-op'tur")
        let launches = await launcher.launches
        XCTAssertEqual(launches.count, 1)
        XCTAssertTrue(store.isLaunching(command, in: main), "buton bekleme süresince kapalı kalır")
    }

    func testOtherCheckoutIsNotBlocked() async {
        let store = makeStore(settle: .seconds(60))

        _ = await store.launchInBackground(command, context: main)
        let other = await store.launchInBackground(command, context: review)

        XCTAssertNotNil(other, "kilit komut + checkout başınadır")
        XCTAssertFalse(store.isLaunching(command, in: QuickCommandContext(
            path: "/w/other", projectPath: "/p", name: "other", branch: ""
        )))
    }

    func testFailedLaunchCanBeRetriedImmediately() async {
        let store = makeStore(settle: .seconds(60))
        await launcher.setError(.spawnFailed(reason: "nope"))

        let failed = await store.launchInBackground(command, context: main)
        XCTAssertNil(failed)
        XCTAssertFalse(store.isLaunching(command, in: main), "hata kilidi hemen bırakır")

        await launcher.setError(nil)
        let retried = await store.launchInBackground(command, context: main)
        XCTAssertNotNil(retried)
    }

    func testLockIsReleasedAfterTheSettleInterval() async throws {
        let store = makeStore(settle: .milliseconds(20))

        _ = await store.launchInBackground(command, context: main)
        XCTAssertTrue(store.isLaunching(command, in: main))

        for _ in 0..<100 where store.isLaunching(command, in: main) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(store.isLaunching(command, in: main))
        let again = await store.launchInBackground(command, context: main)
        XCTAssertNotNil(again)
    }
}
