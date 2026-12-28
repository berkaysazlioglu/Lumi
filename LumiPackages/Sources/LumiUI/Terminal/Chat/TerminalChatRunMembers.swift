import LumiKit
import LumiState
import SwiftUI

/// Açılan araç satırının üyeleri, transkriptteki sırasıyla: çağrı satırları,
/// düzenleme kartları, düşünceler, görev listesi güncellemeleri. Solda başlığın
/// simgesinin altından inen ince çizgi.
///
/// Tek komutluk satırda komutun üye satırı çizilmez — başlık zaten o komuttur;
/// kutusu ve çıktısı doğrudan başlığın altına gelir ve başlıkla açılıp kapanır.
struct TerminalChatRunMembers: View {
    let entry: TerminalChatEntry
    let isTurnRunning: Bool
    let documents: TerminalChatDocumentCache

    private static var ruleInset: CGFloat { Theme.scaled(7) }
    private static var contentInset: CGFloat { Theme.scaled(13) }

    var body: some View {
        let lone = TerminalChatRunSentence.loneCommand(entry.steps)
        if let lone, entry.steps.count == 1 {
            loneBody(lone).padding(.top, Theme.Spacing.xxs)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(entry.steps) { step in
                    switch step {
                    case .call(let call) where call.id == lone?.id:
                        loneBody(call)
                    case .call(let call):
                        member(call)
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
    }

    /// Satır açılınca gösterilecek bir şey var mı. Açacak bir şeyi olmayan satır
    /// düğme değildir (ok çizmez, hover'da parlamaz); bu yalnız komutu da çıktısı
    /// da boş tek çağrıda olur.
    static func hasBody(_ entry: TerminalChatEntry) -> Bool {
        guard let lone = TerminalChatRunSentence.loneCommand(entry.steps), entry.steps.count == 1 else { return true }
        return TerminalChatCallDetail.hasContent(lone, fullCommand: command(of: lone)) || !changes(of: lone).isEmpty
    }

    /// Kutuya yazılan komut. Tek komutta kısa komut da kutuya girer: satırın
    /// açtığı şey hep aynıdır ve metni seçilebilir.
    static func command(of call: TerminalChatToolCall) -> String? {
        let command = call.detail.isEmpty ? call.label : call.detail
        return command.isEmpty ? nil : command
    }

    @ViewBuilder
    private func loneBody(_ call: TerminalChatToolCall) -> some View {
        let command = Self.command(of: call)
        VStack(alignment: .leading, spacing: 0) {
            if TerminalChatCallDetail.hasContent(call, fullCommand: command) {
                TerminalChatCallDetail(call: call, fullCommand: command, disclosureKey: key(of: call))
            }
            editCards(of: call)
        }
    }

    @ViewBuilder
    private func member(_ call: TerminalChatToolCall) -> some View {
        if Self.changes(of: call).isEmpty || call.category != .fileChange {
            TerminalChatCallLine(call: call, isTurnRunning: isTurnRunning, disclosureKey: key(of: call))
        }
        editCards(of: call)
    }

    private func key(of call: TerminalChatToolCall) -> String {
        TerminalChatRowKey.make(entry, "call:" + call.id)
    }

    private func editCards(of call: TerminalChatToolCall) -> some View {
        ForEach(Self.changes(of: call)) { change in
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

    private static let failedIconOpacity = 0.7

    var body: some View {
        let phrase = TerminalChatToolPhrase(call, isTurnRunning: isTurnRunning)
        TerminalChatDisclosure(key: disclosureKey) { isOpen in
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
        TerminalChatCallDetail.hasContent(call, fullCommand: phrase.fullCommand)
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
            TerminalChatCallMetadata(call: call)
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
}

/// Çağrının sağ ucundaki çıkış kodu ve süre.
struct TerminalChatCallMetadata: View {
    let call: TerminalChatToolCall

    var body: some View {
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
struct TerminalChatCallDetail: View {
    let call: TerminalChatToolCall
    let fullCommand: String?
    let disclosureKey: String

    @Shell private var shell

    /// Gösterilecek bir şey var mı: çıktı, komutun tamamı, web sonucu ya da fark.
    static func hasContent(_ call: TerminalChatToolCall, fullCommand: String?) -> Bool {
        !(call.output ?? "").isEmpty || fullCommand != nil || !call.webHits.isEmpty || call.diff != nil
    }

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
