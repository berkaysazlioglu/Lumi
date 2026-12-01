import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Onboarding sağlayıcı sormaz — Lumi Claude Code için kurulmuştur.
/// Kontroller Claude için koşar, tamamlama `aiProvider`'ı `.claude` yazar;
/// uygulamanın geri kalanındaki Codex desteğine dokunulmaz.
@MainActor
final class OnboardingClaudeOnlyTests: XCTestCase {
    private var system: FakeSystemService!
    private var settings: SettingsStore!
    private var store: OnboardingStore!

    override func setUp() async throws {
        system = FakeSystemService()
        let toasts = ToastStore(autoDismissAfter: 60)
        settings = SettingsStore(config: FakeConfigService(), toasts: toasts)
        store = OnboardingStore(system: system, settings: settings, toasts: toasts, onComplete: {})
    }

    func testOnboardingProviderIsClaude() {
        XCTAssertEqual(OnboardingStore.provider, .claude)
    }

    func testChecksAlwaysRunForClaude() async {
        await store.runChecksIfNeeded()
        await store.runChecks()

        XCTAssertEqual(system.runChecksCalls, [.claude, .claude])
    }

    /// Daha önce Codex seçilmiş bir config'te de (ör. onboarding'i yeniden
    /// çalıştıran kullanıcı) sihirbaz Claude yazar.
    func testCompleteWritesClaudeEvenIfCodexWasConfigured() {
        settings.apply { $0.aiProvider = .codex }
        XCTAssertEqual(settings.current.aiProvider, .codex)

        store.complete()

        XCTAssertEqual(settings.current.aiProvider, .claude)
        XCTAssertTrue(settings.current.onboardingCompleted)
    }

    /// Codex hâlâ desteklenir: onboarding sonrası Settings'ten seçilebilir.
    func testProviderStaysChangeableAfterOnboarding() {
        store.complete()

        settings.setProvider(.codex)

        XCTAssertEqual(settings.current.aiProvider, .codex)
    }
}
