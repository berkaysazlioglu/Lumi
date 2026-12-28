import LumiKit
import LumiState
import SwiftUI

/// Karar 214 satırları: tur çubuğu, uyarı, ayraç ve ajan çalışırken listenin
/// sonundaki etkinlik satırı.

/// `Working for 42s` / `Worked for 4m 11s`; bir şey gizleyen çubuk turu açar.
struct TerminalChatTurnBar: View {
    let turn: TerminalChatTurn

    @Shell private var shell
    @Environment(\.chatTerminalID) private var terminalID
    @Environment(\.chatReaderHold) private var readerHold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if turn.outcome == .running {
            running
        } else if turn.hiddenCount > 0 {
            HoverReader { isHovering in
                Button(action: toggle) { settled(isHovering: isHovering).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Toggle turn details")
            }
        } else {
            settled(isHovering: false)
        }
    }

    @ViewBuilder
    private var running: some View {
        Group {
            if let startedAt = turn.startedAt {
                TerminalChatClockLabel(prefix: "Working for", startedAt: startedAt)
            } else {
                Text("Working…").font(Theme.Chat.body).foregroundStyle(Theme.Chat.textMuted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Theme.Chat.rowHeight, alignment: .leading)
    }

    private func settled(isHovering: Bool) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(TerminalChatFormat.turnTitle(turn)).font(Theme.Chat.body).monospacedDigit()
            if turn.hiddenCount > 0 { TerminalChatChevron(isOpen: turn.isExpanded) }
        }
        .foregroundStyle(isHovering ? Theme.Chat.textStrong : Theme.Chat.textMuted)
        .frame(maxWidth: .infinity, minHeight: Theme.Chat.rowHeight, alignment: .leading)
    }

    private func toggle() {
        guard let terminalID else { return }
        if !turn.isExpanded { readerHold?.hold() }
        withAnimation(reduceMotion ? nil : Theme.Chat.turnFold) {
            shell.terminalChat.toggleTurn(turn.id, in: terminalID)
        }
    }
}

/// Kutulu hata / uyarı; ham metin `Details` altında.
struct TerminalChatAlertRow: View {
    let entry: TerminalChatEntry
    let alert: TerminalChatAlert

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                Image(systemName: tone.icon).accessibilityLabel(tone.label)
                Text(alert.text)
                    .chatLeading()
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .font(Theme.Chat.body)
            .foregroundStyle(tone.color)
            if let details = alert.details, !details.isEmpty { disclosure(details) }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Chat.alertBox, in: RoundedRectangle(cornerRadius: Theme.Chat.rowRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Chat.rowRadius)
                .strokeBorder(Theme.Chat.divider, lineWidth: Theme.Stroke.hairline)
                .allowsHitTesting(false)
        }
    }

    private func disclosure(_ details: String) -> some View {
        TerminalChatDisclosure(key: TerminalChatRowKey.make(entry)) { isOpen in
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                TerminalChatRowButton(isOpen: isOpen) { isHovering in
                    HStack(spacing: Theme.Spacing.xs) {
                        Text("Details").font(Theme.Chat.meta)
                        TerminalChatChevron(isOpen: isOpen.wrappedValue)
                    }
                    .foregroundStyle(isHovering ? Theme.Chat.textPrimary : Theme.Chat.textMuted)
                    .frame(minHeight: Theme.Chat.rowHeight)
                }
                if isOpen.wrappedValue {
                    TerminalChatOutputBox(text: details, disclosureKey: TerminalChatRowKey.make(entry, "details"))
                        .transition(.opacity)
                }
            }
            .padding(.leading, Theme.Chat.textIndent + Theme.Spacing.xxs)
        }
    }

    private var tone: (icon: String, color: Color, label: String) {
        switch alert.tone {
        case .error: ("exclamationmark.circle", Theme.Chat.error, "Error")
        case .warning: ("exclamationmark.triangle", Theme.Chat.warning, "Warning")
        case .info: ("info.circle", Theme.Chat.textMuted, "Note")
        }
    }
}

/// İki yanı çizgili tam genişlik ayraç: `Context cleared`, model değişimi.
struct TerminalChatDividerRow: View {
    let divider: TerminalChatDivider

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            rule
            label.lineLimit(1).fixedSize()
            rule
        }
        .font(Theme.Chat.meta)
        .foregroundStyle(Theme.Chat.textMuted)
        .padding(.vertical, Theme.Spacing.md)
        .accessibilityElement(children: .combine)
    }

    private var rule: some View {
        Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
    }

    @ViewBuilder
    private var label: some View {
        switch divider {
        case .contextCleared:
            Text("Context cleared")
        case .modelSwitch(let from, let to):
            HStack(spacing: Theme.Spacing.sm) {
                Text(from)
                Image(systemName: "arrow.right").font(Theme.Chat.badge)
                Text(to).fontWeight(.medium).foregroundStyle(Theme.Chat.textPrimary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Switched from \(from) to \(to)")
        }
    }
}

/// Ajan çalışırken her zaman son satır: ne yaptığı bilinen en somut hâliyle.
struct TerminalChatActivityLine: View {
    let meta: TerminalMeta
    let session: TerminalChatStore.Session
    let documents: TerminalChatDocumentCache

    @Shell private var shell

    var body: some View {
        if shell.terminalChat.composer(for: meta.id).isStopping {
            line("Stopping…")
        } else if session.isCompacting {
            TerminalChatCompactionLabel(title: "Compacting context…", isRunning: true)
        } else if let thought = session.liveReasoning {
            thinking(thought)
        } else if isWaiting {
            line("Waiting for \(TerminalChatRowContext(meta).agentName)…")
        } else {
            line("Working…")
        }
    }

    /// Ajan mesajı aldı ama daha hiçbir şey yazmadı.
    private var isWaiting: Bool {
        guard session.pending.isEmpty, let last = session.entries.last else { return true }
        return last.kind == .turnBar || (last.kind == .message && last.author == .user)
    }

    private func line(_ text: String) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            spinner
            Text(text).font(Theme.Chat.body).foregroundStyle(Theme.Chat.textPrimary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.Chat.rowHeight, alignment: .leading)
    }

    private var spinner: some View {
        LumiSpinner(size: Theme.Chat.metaSize, color: Theme.Chat.textMuted, label: "Agent is working")
            .frame(width: Theme.Chat.iconSlot)
    }

    /// Süren düşüncenin kendi satırı yoktur; bu satır onu açar.
    private func thinking(_ thought: TerminalChatReasoning) -> some View {
        TerminalChatDisclosure(key: TerminalChatRowKey.thought(thought, turnID: session.turns.last?.id)) { isOpen in
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                TerminalChatRowButton(isOpen: isOpen, isEnabled: !thought.text.isEmpty, holdsReader: false) { isHovering in
                    HStack(spacing: Theme.Spacing.sm) {
                        spinner
                        Text("Thinking").font(Theme.Chat.body).foregroundStyle(Theme.Chat.textPrimary)
                        if !thought.text.isEmpty {
                            TerminalChatChevron(isOpen: isOpen.wrappedValue, isVisible: isHovering)
                                .foregroundStyle(Theme.Chat.textMuted)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: Theme.Chat.rowHeight)
                }
                if isOpen.wrappedValue {
                    TerminalChatThoughtBody(thought: thought, documents: documents, followsEnd: true)
                }
            }
        }
    }
}
