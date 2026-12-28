import LumiKit
import SwiftUI

/// Context doluluğu: halka; tık kartı açar (kullanım, sıkıştırma, ayrıntı).
/// Pencere boyutu bilinmiyorsa yalnız token sayısı yazar — tahmini bir yüzde
/// gösterilmez.
struct TerminalChatContextRing: View {
    let tokens: Int
    let window: Int?
    let isIdle: Bool
    /// `/compact`, `/context`: yalnız o komutları bilen ajanda.
    let commands: [TerminalChatContextCard.Command]
    let onCommand: (String) -> Void

    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Group {
                if let fraction = TerminalChatContextCard.fraction(tokens, of: window) {
                    ring(fraction).frame(width: Theme.Chat.Dock.iconSide)
                } else {
                    Text(TerminalChatFormat.tokens(tokens))
                        .font(Theme.Chat.Dock.control)
                        .fixedSize()
                        .padding(.horizontal, Theme.Spacing.sm)
                }
            }
            .frame(height: Theme.Chat.Dock.iconSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textStrong,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Radius.lg
        ))
        .help("Context: " + TerminalChatContextCard.summary(tokens, of: window))
        .accessibilityLabel("Context: " + TerminalChatContextCard.summary(tokens, of: window))
        .popover(isPresented: $isOpen, arrowEdge: .top) {
            TerminalChatContextCard(tokens: tokens, window: window, isIdle: isIdle, commands: commands) {
                isOpen = false
                onCommand($0)
            }
            .frame(width: Theme.Chat.Dock.contextCardWidth)
            .background(Theme.Chat.popover)
        }
    }

    private func ring(_ fraction: Double) -> some View {
        ZStack {
            Circle().stroke(Theme.Chat.textSecondary.opacity(Self.trackOpacity), lineWidth: Theme.Chat.Dock.contextStroke)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    TerminalChatContextCard.color(fraction),
                    style: StrokeStyle(lineWidth: Theme.Chat.Dock.contextStroke, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
        .frame(width: Theme.Chat.Dock.contextRing, height: Theme.Chat.Dock.contextRing)
        .accessibilityHidden(true)
    }

    private static let trackOpacity = 0.25
}

/// Halkanın kartı — dar kartın `…` panelinde de aynıdır.
struct TerminalChatContextCard: View {
    struct Command: Equatable {
        let title: String
        let icon: String
        let text: String
    }

    let tokens: Int
    let window: Int?
    let isIdle: Bool
    let commands: [Command]
    let onCommand: (String) -> Void

    static func fraction(_ tokens: Int, of window: Int?) -> Double? {
        guard let window, window > 0 else { return nil }
        return min(1, Double(tokens) / Double(window))
    }

    static func summary(_ tokens: Int, of window: Int?) -> String {
        guard let window, let fraction = fraction(tokens, of: window) else { return "\(TerminalChatFormat.tokens(tokens)) tokens" }
        return "\(TerminalChatFormat.tokens(tokens))/\(TerminalChatFormat.tokens(window)) (\(Int((fraction * 100).rounded()))%)"
    }

    static func color(_ fraction: Double) -> Color {
        fraction >= Theme.Chat.Dock.contextCritical ? Theme.Chat.error : Theme.Chat.textSecondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack {
                    Text("Context")
                        .font(Theme.Chat.body.weight(.medium))
                        .foregroundStyle(Theme.Chat.textStrong)
                    Spacer(minLength: 0)
                    Text(Self.summary(tokens, of: window))
                        .font(Theme.Chat.Dock.control)
                        .monospacedDigit()
                        .foregroundStyle(Theme.Chat.textSecondary)
                }
                if let fraction = Self.fraction(tokens, of: window) { bar(fraction) }
            }
            .padding(Theme.Spacing.lg)
            if !commands.isEmpty {
                Rectangle().fill(Theme.Chat.Dock.separator).frame(height: Theme.Stroke.hairline)
                VStack(spacing: 0) {
                    ForEach(commands, id: \.text) { command in
                        TerminalChatPopoverRow(action: { onCommand(command.text) }) {
                            Label(command.title, systemImage: command.icon).foregroundStyle(Theme.Chat.textStrong)
                        }
                        .disabled(!isIdle)
                    }
                    if !isIdle {
                        Text("Available when the agent is idle")
                            .font(Theme.Chat.caption)
                            .foregroundStyle(Theme.Chat.textMuted)
                            .padding(Theme.Spacing.xs)
                    }
                }
                .padding(Theme.Chat.Dock.popoverPadding)
            }
        }
    }

    private func bar(_ fraction: Double) -> some View {
        Capsule()
            .fill(Theme.Chat.Dock.track)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule().fill(Self.color(fraction)).frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: Theme.Chat.Dock.progressHeight)
            .clipShape(Capsule())
            .accessibilityHidden(true)
    }
}
