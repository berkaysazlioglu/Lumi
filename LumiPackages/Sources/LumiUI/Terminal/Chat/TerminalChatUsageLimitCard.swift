import LumiKit
import LumiState
import SwiftUI

/// Kullanım limiti (karar 214): composer'a yapışık ince şerit. Sıfırlanma anı
/// biliniyorsa saatini söyler; geçince "Claude is back" + `Continue` olur.
struct TerminalChatUsageLimitCard: View {
    let limit: TerminalChatUsageLimit
    let agentName: String
    /// `nil` = şu an gönderilemez.
    let onContinue: (() -> Void)?
    let onDismiss: () -> Void

    @State private var isOver = false

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: isOver ? "checkmark.circle" : "gauge.with.dots.needle.67percent")
                .foregroundStyle(isOver ? Theme.Chat.success : Theme.Chat.Dock.caution)
                .accessibilityHidden(true)
            Text(isOver ? "\(agentName) is back" : Self.title(limit))
                .fontWeight(.semibold)
                .foregroundStyle(Theme.Chat.textStrong)
                .lineLimit(1)
            if !isOver, let resetsAt = limit.resetsAt {
                Text(Self.resetText(resetsAt))
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isOver, let onContinue {
                TerminalChatTextButton(title: "Continue", kind: .primary, action: onContinue)
            }
            TerminalChatIconButton(systemName: "xmark", label: "Dismiss", size: .caption, action: onDismiss)
        }
        .font(Theme.Chat.Dock.control)
        .padding(.leading, Theme.Spacing.lg)
        .padding(.trailing, Theme.Spacing.xs)
        .frame(height: Theme.Chat.Dock.limitHeight)
        .background(Theme.Chat.surface, in: shape)
        .overlay(shape.strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline))
        .accessibilityElement(children: .contain)
        .task(id: limit) { await waitForReset() }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: Theme.Chat.Dock.radius, topTrailingRadius: Theme.Chat.Dock.radius)
    }

    private func waitForReset() async {
        guard let resetsAt = limit.resetsAt else { return isOver = false }
        let remaining = resetsAt.timeIntervalSinceNow
        isOver = remaining <= 0
        guard remaining > 0 else { return }
        try? await Task.sleep(for: .seconds(remaining))
        if !Task.isCancelled { isOver = true }
    }

    /// `session` → `Session limit hit`.
    static func title(_ limit: TerminalChatUsageLimit) -> String {
        guard let name = limit.name, let first = name.first else { return "Account limit hit" }
        return first.uppercased() + name.dropFirst() + " limit hit"
    }

    /// Bugünse yalnız saat, değilse gün de.
    static func resetText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let isToday = calendar.isDate(date, inSameDayAs: now)
        let time = date.formatted(date: .omitted, time: .shortened)
        return "Back at " + (isToday ? time : date.formatted(.dateTime.weekday(.abbreviated)) + " " + time)
    }
}
