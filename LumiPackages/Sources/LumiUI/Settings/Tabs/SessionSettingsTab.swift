import Foundation
import LumiKit
import LumiState
import SwiftUI

/// Günlük oturum tetikleyicisi (headless `claude -p`).
struct SessionSettingsTab: SettingsTabContent {
    static let tab: SettingsTab = .session

    private static var inputWidth: CGFloat { Theme.scaled(260) }
    private static var timeWidth: CGFloat { Theme.scaled(140) }

    @Shell private var shell

    init() {}

    private var trigger: SessionTrigger { shell.settings.current.sessionTrigger }
    private var schedule: SessionScheduleStore { shell.sessionSchedule }

    var body: some View {
        SettingsPage(
            tab: Self.tab,
            description: "Start your Claude usage window automatically at a set time each day."
        ) {
            InfoCard(
                "When enabled and Lumi is running, a headless \"claude -p\" request with the "
                    + "prompt below is sent at the chosen time to kick off the 5-hour window. "
                    + "It runs in the background and never touches your open terminals."
            )
            .padding(.bottom, Theme.Spacing.xxl)
            SettingsToggleField(
                "Daily Trigger",
                hint: "Send the prompt automatically every day",
                isOn: Binding(
                    get: { trigger.enabled },
                    set: { value in updateTrigger { $0.enabled = value } }
                )
            )
            LumiField(title: "Time", hint: "Local time; fires at the next matching time each day") {
                DatePicker("", selection: triggerTimeBinding, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .font(Theme.Typography.bodyMono)
                    .frame(width: Self.timeWidth, alignment: .leading)
                    .accessibilityLabel("Daily trigger time")
            }
            LumiField(
                title: "Prompt",
                hint: "Sent to start the session — \"\(SessionTrigger.defaultPrompt)\" is used when empty"
            ) {
                LumiTextInput(
                    text: Binding(
                        get: { trigger.prompt },
                        set: { value in updateTrigger { $0.prompt = value } }
                    ),
                    placeholder: SessionTrigger.defaultPrompt,
                    width: Self.inputWidth
                )
                .accessibilityLabel("Session trigger prompt")
            }
            LumiField(title: "Run Now", hint: "Send the prompt once without waiting for the scheduled time", isLast: true) {
                runNowField
            }
        }
    }

    private var runNowField: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            HStack(spacing: Theme.Spacing.md) {
                LumiActionButton(title: schedule.isStarting ? "Starting…" : "Start Session Now") {
                    Task { await schedule.fireNow() }
                }
                .disabled(schedule.isStarting)
                if schedule.isStarting {
                    ProgressView().controlSize(.small)
                }
            }
            if trigger.enabled, let next = schedule.nextFireDate {
                SettingsStatusLine(
                    icon: "clock",
                    tint: Theme.accentPrimary,
                    text: "Next trigger \(next.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
                )
            }
            lastRunLine
        }
    }

    @ViewBuilder
    private var lastRunLine: some View {
        switch schedule.lastRun {
        case .success(let date):
            SettingsStatusLine(
                icon: "checkmark.circle",
                tint: Theme.accentCyan,
                text: "Last run succeeded at \(date.formatted(date: .omitted, time: .shortened))"
            )
        case .failure(let detail, let date):
            SettingsStatusLine(
                icon: "exclamationmark.triangle",
                tint: Theme.error,
                text: "Last run failed at \(date.formatted(date: .omitted, time: .shortened)) — \(detail)"
            )
        case .none:
            EmptyView()
        }
    }

    private func updateTrigger(_ mutate: @escaping @Sendable (inout SessionTrigger) -> Void) {
        shell.settings.updateSessionTrigger(mutate)
    }

    private var triggerTimeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: trigger.hour,
                    minute: trigger.minute,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                updateTrigger {
                    $0.hour = components.hour ?? $0.hour
                    $0.minute = components.minute ?? $0.minute
                }
            }
        )
    }
}

#if DEBUG
#Preview("Session") {
    SettingsTabPreview(.session)
}
#endif
