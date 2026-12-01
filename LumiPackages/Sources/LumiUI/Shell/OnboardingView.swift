import LumiKit
import LumiState
import SwiftUI

/// 3 adımlı onboarding sihirbazı: Welcome → System Checks → Ready. fail
/// bloklar, warn bloklamaz; tamamlanınca config yazılır ve Lumi All
/// Terminals'ta açılır (karar 119 — projeler kökü artık sorulmaz).
///
/// Sağlayıcı sorulmaz: Lumi Claude Code için kurulmuştur, kontroller Claude
/// için koşar (`OnboardingStore.provider`). Kontroller Lumi'nin kendi
/// butonlarıdır (`LumiActionButton`); native `.bordered` /
/// `.borderedProminent` kapsüller ve segmented `Picker` kalktı.
///
/// Akış/kural/check yürütme `OnboardingStore`'dadır (refactor 5.8); bu view
/// saf render + intent'tir.
struct OnboardingView: View {
    let store: OnboardingStore

    private static var contentWidth: CGFloat { Theme.scaled(460) }

    var body: some View {
        VStack(spacing: Theme.Spacing.xxl) {
            Spacer()
            stepContent
                .frame(maxWidth: Self.contentWidth)
            Spacer()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bgDeep)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch store.step {
        case .welcome: welcomeStep
        case .checks: checksStep
        case .done: readyStep
        }
    }

    // MARK: - Adımlar

    private var welcomeStep: some View {
        VStack(spacing: Theme.Spacing.xl) {
            Text("Lumi")
                .font(Theme.Typography.mono(.hero, weight: .semibold))
                .foregroundStyle(Theme.accentPrimary)
            Text("Manage multiple Claude Code sessions from one panel")
                .font(Theme.Typography.mono(.base))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Text("Next, Lumi checks that Claude Code and its tools are ready on this Mac.")
                .font(Theme.Typography.mono(.caption))
                .foregroundStyle(Theme.textMuted)
                .multilineTextAlignment(.center)
        }
    }

    private var checksStep: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            Text("System Checks")
                .font(Theme.Typography.mono(.headline, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            if store.isRunningChecks {
                LumiSpinner(size: .heading)
                    .frame(maxWidth: .infinity)
            }
            ForEach(store.checks) { check in
                checkRow(check)
            }
            LumiBrowseButton(icon: "arrow.clockwise", label: "Re-run Checks") {
                Task { await store.runChecks() }
            }
            .settingsEnabled(!store.isRunningChecks)
        }
        .task {
            await store.runChecksIfNeeded()
        }
    }

    private func checkRow(_ check: SystemCheckResult) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: statusIcon(check.status))
                .foregroundStyle(statusColor(check.status))
            VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
                Text(check.label)
                    .font(Theme.Typography.mono(.body))
                    .foregroundStyle(Theme.textPrimary)
                Text(check.message)
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(2)
            }
            Spacer()
            if check.status == .fail, check.isFixable {
                LumiBrowseButton(icon: "wrench.and.screwdriver", label: "Fix") {
                    store.fix(check)
                }
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }

    private var readyStep: some View {
        VStack(spacing: Theme.scaled(14)) {
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.Typography.ui(.splash))
                .foregroundStyle(Theme.success)
            Text("You're ready")
                .font(Theme.Typography.mono(.headline, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Start a terminal, add projects, watch your agents")
                .font(Theme.Typography.mono(.body))
                .foregroundStyle(Theme.textMuted)
        }
    }

    // MARK: - Footer / akış

    private var footer: some View {
        HStack(spacing: Theme.Spacing.md) {
            if !store.isFirstStep {
                LumiActionButton(title: "Back") { store.back() }
            }
            Spacer()
            // Return ilerletir (native `.borderedProminent` de varsayılan
            // eylem gibi duruyordu ama klavyeye bağlı değildi).
            LumiActionButton(title: store.isLastStep ? "Launch Dashboard" : "Next", kind: .primary) {
                if store.isLastStep {
                    store.complete()
                } else {
                    store.advance()
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!store.canAdvance)
        }
        .padding(Theme.Spacing.xxl)
    }

    private func statusIcon(_ status: SystemCheckResult.Status) -> String {
        switch status {
        case .pass: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.circle.fill"
        }
    }

    private func statusColor(_ status: SystemCheckResult.Status) -> Color {
        switch status {
        case .pass: return Theme.success
        case .warn: return Theme.warning
        case .fail: return Theme.error
        }
    }
}

#if DEBUG
#Preview("OnboardingView") {
    OnboardingView(store: ShellContext.preview().onboarding)
        .frame(width: 640, height: 520)
}
#endif
