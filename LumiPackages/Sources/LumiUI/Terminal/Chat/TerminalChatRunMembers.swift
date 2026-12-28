import LumiKit
import LumiState
import SwiftUI

/// Açılan araç satırının üyeleri, transkriptteki sırasıyla: çağrı satırları,
/// düzenleme kartları, düşünceler, görev listesi güncellemeleri. Solda başlığın
/// simgesinin altından inen ince çizgi.
struct TerminalChatRunMembers: View {
    let entry: TerminalChatEntry
    let isTurnRunning: Bool
    let documents: TerminalChatDocumentCache

    private static var ruleInset: CGFloat { Theme.scaled(7) }
    private static var contentInset: CGFloat { Theme.scaled(13) }

    var body: some View {
        // Tek komutluk satır açılınca komutun kendisi de açık gelir.
        let openedID = TerminalChatRunSentence.loneCommand(entry.steps)?.id
        VStack(alignment: .leading, spacing: 0) {
            ForEach(entry.steps) { step in
                switch step {
                case .call(let call):
                    member(call, startsOpen: call.id == openedID)
                case .thought(let thought):
                    TerminalChatThoughtView(thought: thought, turnID: entry.turnID, documents: documents)
                case .plan(let update):
                    TerminalChatPlanUpdateView(
                        update: update, disclosureKey: TerminalChatRowKey.make(entry, "plan:" + update.id)
                    )
                }
            }
        }
        .padding(.leading, Self.contentInset)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.Chat.codeBorder).frame(width: Theme.Stroke.hairline)
        }
        .padding(.leading, Self.ruleInset)
        .padding(.top, Theme.Spacing.xxs)
    }

    @ViewBuilder
    private func member(_ call: TerminalChatToolCall, startsOpen: Bool) -> some View {
        let changes = Self.changes(of: call)
        if changes.isEmpty || call.category != .fileChange {
            TerminalChatCallLine(
                call: call, isTurnRunning: isTurnRunning,
                disclosureKey: TerminalChatRowKey.make(entry, "call:" + call.id), startsOpen: startsOpen
            )
        }
        ForEach(changes) { change in
            TerminalChatEditCard(
                change: change, disclosureKey: TerminalChatRowKey.make(entry, "edit:\(call.id):\(change.path)")
            )
        }
    }

    /// Uygulanan düzenleme dosya başına bir karttır; uygulanamayan çağrı düz satır
    /// kalır. Dosya değiştiren komutun (Bash) satırı da kartlarının üstünde durur.
    static func changes(of call: TerminalChatToolCall) -> [TerminalChatFileChange] {
        guard call.category == .fileChange, !call.isError else {
            return call.category == .command ? call.changes : []
        }
        if !call.changes.isEmpty { return call.changes }
        guard let diff = call.diff else { return [] }
        return [TerminalChatFileChange(path: call.filePath ?? call.detail, kind: .edited, diff: diff)]
    }
}

/// Tek çağrı: simge, fiil, hedef; sağda çıkış kodu ve süre. Tık ayrıntıyı açar.
struct TerminalChatCallLine: View {
    let call: TerminalChatToolCall
    let isTurnRunning: Bool
    let disclosureKey: String
    var startsOpen = false

    private static let failedIconOpacity = 0.7

    var body: some View {
        let phrase = TerminalChatToolPhrase(call, isTurnRunning: isTurnRunning)
        TerminalChatDisclosure(key: disclosureKey, startsOpen: startsOpen) { isOpen in
            VStack(alignment: .leading, spacing: 0) {
                TerminalChatRowButton(isOpen: isOpen, isEnabled: hasDetail(phrase)) { isHovering in
                    line(phrase, isOpen: isOpen.wrappedValue, isHovering: isHovering)
                }
                .help(phrase.isCommand ? call.detail : "")
                if isOpen.wrappedValue, hasDetail(phrase) {
                    TerminalChatCallDetail(call: call, fullCommand: phrase.fullCommand, disclosureKey: disclosureKey)
                        .transition(.opacity)
                }
            }
        }
    }

    private func hasDetail(_ phrase: TerminalChatToolPhrase) -> Bool {
        !(call.output ?? "").isEmpty || phrase.fullCommand != nil || !call.webHits.isEmpty || call.diff != nil
    }

    private func line(_ phrase: TerminalChatToolPhrase, isOpen: Bool, isHovering: Bool) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            TerminalChatRowIcon(
                systemName: call.category.iconName,
                color: call.isError ? Theme.Chat.error.opacity(Self.failedIconOpacity) : Theme.Chat.textMuted
            )
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                if let verb = phrase.verb { Text(verb).foregroundStyle(faint(isHovering)).fixedSize() }
                if let integration = phrase.integration { name(integration, isHovering: isHovering).fixedSize() }
                target(phrase, isOpen: isOpen, isHovering: isHovering)
            }
            if let shell = call.shell { TerminalChatShellBadge(shell: shell) }
            if hasDetail(phrase) {
                TerminalChatChevron(isOpen: isOpen, isVisible: isHovering).foregroundStyle(Theme.Chat.textMuted)
            }
            Spacer(minLength: 0)
            metadata
        }
        .font(Theme.Chat.body)
        .frame(minHeight: Theme.Chat.lineRowHeight)
    }

    private func faint(_ isHovering: Bool) -> Color { isHovering ? Theme.Chat.textPrimary : Theme.Chat.textMuted }

    private func name(_ integration: TerminalChatToolPhrase.Integration, isHovering: Bool) -> Text {
        Text(integration.server).foregroundStyle(Theme.Chat.textPrimary)
            + Text(" / ").foregroundStyle(Theme.Chat.textMuted)
            + Text(integration.tool).foregroundStyle(Theme.Chat.textPrimary)
    }

    @ViewBuilder
    private func target(_ phrase: TerminalChatToolPhrase, isOpen: Bool, isHovering: Bool) -> some View {
        if let path = phrase.filePath {
            TerminalChatFileTarget(path: path)
        } else if !phrase.target.isEmpty {
            // Kutusu olmayan komut satır açıkken kısalmaz, sarılır.
            let wraps = isOpen && phrase.isCommand && phrase.fullCommand == nil
            Text(phrase.target)
                .foregroundStyle(isHovering ? Theme.Chat.textStrong : Theme.Chat.textPrimary)
                .lineLimit(wraps ? nil : 1)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private var metadata: some View {
        let parts = TerminalChatFormat.callMetadata(call)
        if parts.exit != nil || parts.duration != nil {
            HStack(spacing: Theme.Spacing.xs) {
                if let exit = parts.exit { Text(exit).foregroundStyle(Theme.Chat.error) }
                if parts.exit != nil, parts.duration != nil { Text("·") }
                if let duration = parts.duration { Text(duration) }
            }
            .font(Theme.Chat.meta)
            .monospacedDigit()
            .foregroundStyle(Theme.Chat.textMuted)
            .fixedSize()
        }
    }
}

/// Çağrının ayrıntısı, sırasıyla: web sonuçları, uygulanamayan düzenlemenin
/// farkı, komutun tamamı, çıktı.
private struct TerminalChatCallDetail: View {
    let call: TerminalChatToolCall
    let fullCommand: String?
    let disclosureKey: String

    @Shell private var shell

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if !call.webHits.isEmpty { webHits }
            if let diff = call.diff {
                TerminalChatScrollBox(maxHeight: Theme.Chat.diffMaxHeight) {
                    TerminalChatDiffLines(diff: diff, path: call.filePath ?? call.detail)
                }
                .chatCodeBox()
            }
            if let fullCommand { command(fullCommand) }
            if let output = call.output, !output.isEmpty {
                TerminalChatOutputBox(
                    text: TerminalChatOutputText.tidied(output), isError: call.isError, disclosureKey: disclosureKey + ":output"
                )
            }
        }
        .padding(.leading, Theme.Chat.textIndent)
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func command(_ text: String) -> some View {
        TerminalChatScrollBox(maxHeight: Theme.Chat.outputMaxHeight) {
            TerminalChatHighlightedCode(code: text, fileName: "command.sh", highlighter: shell.highlighter)
                .lineSpacing(Theme.Chat.outputLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .chatCodeBox()
    }

    private var webHits: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(Array(call.webHits.prefix(Theme.Chat.webHitLimit).enumerated()), id: \.offset) { _, hit in
                TerminalChatWebHitLine(hit: hit)
            }
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chatCodeBox()
    }
}

private struct TerminalChatWebHitLine: View {
    let hit: TerminalChatWebHit

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = URL(string: hit.url) { openURL(url) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                Text(hit.title.isEmpty ? hit.url : hit.title)
                    .underline(color: Theme.Chat.textMuted)
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .layoutPriority(1)
                if !hit.title.isEmpty { Text(hit.url).foregroundStyle(Theme.Chat.textMuted) }
                Spacer(minLength: 0)
            }
            .font(Theme.Chat.meta)
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hit.url)
        .accessibilityAddTraits(.isLink)
    }
}

/// Komut / araç çıktısı: mono, sınırı aşınca kendi içinde kayar; çok uzun çıktı
/// önce kırpılır.
struct TerminalChatOutputBox: View {
    let text: String
    var isError = false
    let disclosureKey: String

    var body: some View {
        TerminalChatDisclosure(key: disclosureKey) { showsAll in
            let isClipped = text.count > Theme.Chat.outputCharacterLimit && !showsAll.wrappedValue
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                TerminalChatScrollBox(maxHeight: Theme.Chat.outputMaxHeight) {
                    Text(isClipped ? String(text.prefix(Theme.Chat.outputCharacterLimit)) + "…" : text)
                        .font(Theme.Chat.code)
                        .lineSpacing(Theme.Chat.outputLineSpacing)
                        .foregroundStyle(isError ? Theme.Chat.error : Theme.Chat.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(Theme.Spacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .chatCodeBox()
                if isClipped {
                    TerminalChatGhostButton(title: "Show full output") { showsAll.wrappedValue = true }
                }
            }
        }
    }
}

/// Arka planda başlatılan shell'in durumu: `background · running`.
struct TerminalChatShellBadge: View {
    let shell: TerminalChatShellRun

    var body: some View {
        Text(text)
            .font(Theme.Chat.meta)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .help(shell.summary ?? text)
    }

    private var text: String {
        switch shell.status {
        case .running: "· background, working"
        case .completed: "· background, done"
        case .failed: "· background, failed"
        case .stopped: "· background, stopped"
        }
    }

    private var color: Color { shell.status == .failed ? Theme.Chat.error : Theme.Chat.textMuted }
}
