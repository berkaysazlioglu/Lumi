import AppKit
import LumiKit
import LumiState
import LumiWire
import SwiftUI

/// Chat'in mesaj kutusu (karar 192, Claude desktop app composer'ı): üstte ek
/// görsellerin önizlemeleri, içerikle büyüyen metin alanı, altta `+` (görsel
/// seç) ve terrakota gönder butonu — çalışırken alan boşsa Stop (Esc).
///
/// Yalnız claude ön plandayken ve karar beklemiyorken yazılabilir; aksi hâlde
/// nedeni ve `Show Terminal` görünür (metin shell'e ya da izin menüsüne düşmesin).
///
/// Karar 196: taslak `/` ile başlayınca kutunun üstünde komut menüsü açılır;
/// alt satırda oturumun modeli ve effort'u (karar 209) görünür, oradan değiştirilir.
///
/// Karar 211: Claude karar beklerken kutunun yerini cevap kartı alır; `@`
/// dosya menüsünü açar, boş kutuda ↑ önceki mesajı getirir, `+` her dosyayı
/// ekler; alt satırda izin modu ve context doluluğu da durur.
struct TerminalChatComposerView: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer
    /// Gönderimden sonra (liste dibe insin diye).
    var onSend: () -> Void = {}

    @Shell private var shell

    /// Karar 195: alan kendiliğinden yalnız aktif kartta odaklanır — arka
    /// planda açılan / yeniden yazılabilir olan chat klavyeyi çalmaz.
    private var isActiveCard: Bool { shell.terminals.isActive(meta.id) }

    var body: some View {
        let availability = store.composerAvailability(meta.id)
        Group {
            switch availability {
            case .ready(let isWorking):
                if let rewind = composer.rewind {
                    TerminalChatRewindCard(meta: meta, store: store, rewind: rewind)
                } else {
                    editor(isWorking: isWorking)
                }
            case .awaitingDecision:
                TerminalChatDecisionCard(meta: meta, store: store, composer: composer)
            case .claudeNotRunning:
                blocked("Claude isn't running in this terminal", systemImage: "terminal")
            }
        }
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
    }

    // MARK: - Yazılabilir

    private func editor(isWorking: Bool) -> some View {
        let menu = store.slashMenu(for: meta.id)
        return VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            if let menu {
                TerminalChatSlashMenuView(menu: menu, onPick: accept)
                Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
            }
            if let menu = composer.mentionMenu {
                TerminalChatMentionMenuView(menu: menu) { store.acceptMention($0, in: meta.id) }
                Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
            }
            if let notice = composer.notice {
                TerminalChatNotice(text: notice) { composer.dismissNotice() }
            }
            if !composer.attachments.isEmpty {
                attachmentStrip
            }
            ZStack(alignment: .topLeading) {
                ComposerTextView(
                    text: Binding(get: { composer.draft }, set: { composer.draft = $0 }),
                    font: NSFont.systemFont(ofSize: Theme.Chat.bodySize.scaledPoints),
                    textColor: Theme.Chat.NS.textPrimary,
                    maxLines: Theme.Chat.composerMaxLines,
                    focusRequest: composer.focusRequest,
                    focusesWhenShown: isActiveCard,
                    onSubmit: submit,
                    onEscape: { interrupt(isWorking: isWorking) },
                    onImages: addImages,
                    onMenuKey: handleKey,
                    onFiles: { store.addAttachments(paths: $0.map(\.path), to: meta.id) },
                    onCaret: { composer.caretMoved(to: $0) },
                    requestedCaret: composer.requestedCaret,
                    onCaretApplied: { composer.caretApplied() }
                )
                .fixedSize(horizontal: false, vertical: true)
                if composer.draft.isEmpty {
                    Text("Reply to Claude… (/ for commands, @ for files)")
                        .font(Theme.Chat.body)
                        .foregroundStyle(Theme.Chat.textMuted)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            // Dar kartta (grid) seçiciler ikona iner; etiketler kırpılmaz.
            ViewThatFits(in: .horizontal) {
                controls(isWorking: isWorking, isCompact: false)
                controls(isWorking: isWorking, isCompact: true)
            }
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.top, Theme.Spacing.lg)
        .padding(.bottom, Theme.Spacing.md)
        .composerChrome()
        .disabled(composer.isRewinding)
        .opacity(composer.isRewinding ? Theme.Interaction.disabledOpacity : 1)
        .onChange(of: MentionTrigger(draft: composer.draft, caret: composer.caret)) { _, _ in store.updateMentions(meta.id) }
    }

    private func controls(isWorking: Bool, isCompact: Bool) -> some View {
        let session = store.session(for: meta.id)
        let isIdle = !isWorking && !composer.isSending
        return HStack(spacing: isCompact ? Theme.Spacing.xs : Theme.Spacing.sm) {
            IconButton(
                systemName: "plus",
                label: "Attach files",
                size: .body,
                side: Theme.Chat.composerButtonSide,
                cornerRadius: Theme.Chat.composerButtonSide / 2,
                action: chooseFiles
            )
            if let mode = store.permissionMode(for: meta.id) {
                TerminalChatModePicker(
                    mode: mode, isEnabled: !composer.isSwitchingMode && !composer.isSending, isCompact: isCompact
                ) { target in
                    Task { await store.switchPermissionMode(to: target, in: meta.id) }
                }
            }
            Spacer(minLength: 0)
            if let tokens = session?.contextTokens {
                TerminalChatContextMeter(
                    tokens: tokens, window: composer.contextWindow, isIdle: isIdle, isCompact: isCompact
                ) { command in
                    // Sonuç sohbetin sonuna düşer: yukarıda okurken de görünsün.
                    Task { if await store.sendCommand(command, to: meta.id) { onSend() } }
                }
            }
            if store.canSwitchModel(meta.id) {
                TerminalChatModelPicker(modelName: session?.modelName, isIdle: isIdle) { alias in
                    Task { await store.switchModel(to: alias, in: meta.id) }
                }
                TerminalChatEffortPicker(effort: session?.effort, isIdle: isIdle, isCompact: isCompact) { level in
                    Task { await store.switchEffort(to: level, in: meta.id) }
                }
            }
            if isWorking && !composer.hasContent {
                RoundActionButton(systemName: "stop.fill", label: "Stop Claude") { store.stop(meta.id) }
            } else {
                RoundActionButton(systemName: "arrow.up", label: "Send", action: submit)
                    .disabled(!composer.hasContent || composer.isSending)
            }
        }
    }

    private struct MentionTrigger: Equatable {
        let draft: String
        let caret: Int
    }

    private var attachmentStrip: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ForEach(composer.attachments) { attachment in
                Group {
                    if attachment.isImage {
                        TerminalChatImageView(
                            image: TerminalChatImage(id: attachment.id.uuidString, candidatePaths: [attachment.path]),
                            maxWidth: Theme.Chat.attachmentSide,
                            maxHeight: Theme.Chat.attachmentSide
                        )
                    } else {
                        fileChip(attachment)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    IconButton(systemName: "xmark", label: "Remove \(attachment.name)", size: .micro) {
                        store.removeAttachment(attachment.id, from: meta.id)
                    }
                    .background(Theme.Chat.composer, in: Circle())
                    .offset(x: Theme.Spacing.xs, y: -Theme.Spacing.xs)
                }
            }
        }
    }

    private func fileChip(_ attachment: TerminalChatComposer.Attachment) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "doc")
                .foregroundStyle(Theme.Chat.textMuted)
                .accessibilityHidden(true)
            Text(attachment.name)
                .foregroundStyle(Theme.Chat.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(Theme.Chat.caption)
        .padding(.horizontal, Theme.Spacing.md)
        .frame(maxWidth: Theme.Chat.taskChipMaxWidth)
        .frame(height: Theme.Chat.attachmentSide)
        .background(Theme.Chat.hover, in: RoundedRectangle(cornerRadius: Theme.Chat.imageRadius))
        .help(attachment.path)
    }

    // MARK: - Yazılamaz

    private func blocked(_ message: String, systemImage: String) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: systemImage)
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.textMuted)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.Chat.meta)
                .foregroundStyle(Theme.Chat.textSecondary)
            Spacer(minLength: 0)
            TerminalChatTextButton(title: "Show Terminal") { store.toggle(meta.id) }
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .composerChrome()
    }

    // MARK: - Eylemler

    private func submit() {
        guard composer.hasContent, !composer.isSending else { return }
        // Yan soru sohbete yazılmaz: okunan yer yerinde kalır.
        let staysPut = store.isSideQuestion(composer.draft, in: meta.id)
        Task { await store.send(meta.id) }
        if !staysPut { onSend() }
    }

    // MARK: - Tuşlar

    /// Açık menü tuşu tüketir; menü yokken ↑ / ↓ önceki mesajlarda gezer.
    private func handleKey(_ key: ComposerMenuKey) -> Bool {
        if composer.mentionMenu != nil { return handleMentionKey(key) }
        if handleMenuKey(key) { return true }
        switch key {
        case .up: return store.showOlderPrompt(meta.id)
        case .down: return store.showNewerPrompt(meta.id)
        case .tab, .enter, .escape: return false
        }
    }

    private func handleMentionKey(_ key: ComposerMenuKey) -> Bool {
        switch key {
        case .up: store.moveMentionSelection(by: -1, in: meta.id)
        case .down: store.moveMentionSelection(by: 1, in: meta.id)
        case .tab, .enter:
            guard let path = composer.mentionMenu?.selected else { return false }
            store.acceptMention(path, in: meta.id)
        case .escape: store.dismissMentions(meta.id)
        }
        return true
    }

    /// `/` menüsü: ↑↓ gezer, ↩ çalıştırır, ⇥ tamamlar, Esc kapatır.
    private func handleMenuKey(_ key: ComposerMenuKey) -> Bool {
        guard let menu = store.slashMenu(for: meta.id) else { return false }
        switch key {
        case .up:
            store.moveSlashSelection(by: -1, in: meta.id)
        case .down:
            store.moveSlashSelection(by: 1, in: meta.id)
        case .tab:
            if let command = menu.selected { store.completeSlashCommand(command, in: meta.id) }
        case .enter:
            guard let command = menu.selected else { return false }
            accept(command)
        case .escape:
            store.dismissSlashMenu(meta.id)
        }
        return true
    }

    private func accept(_ command: TerminalChatSlashCommand) {
        let staysPut = store.isSideQuestion(command.typed, in: meta.id)
        Task {
            if await store.acceptSlashCommand(command, in: meta.id), !staysPut { onSend() }
        }
    }

    /// Esc yalnız koşan turn'ü keser; boştayken tuş sisteme kalır.
    private func interrupt(isWorking: Bool) -> Bool {
        guard isWorking else { return false }
        store.stop(meta.id)
        return true
    }

    private func addImages(_ items: [PasteboardImages.Item]) {
        for item in items {
            switch item {
            case .file(let url):
                store.addAttachments(paths: [url.path], to: meta.id)
            case .data(let data):
                Task { await store.addPastedImage(data, to: meta.id) }
            }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Attach Files"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        store.addAttachments(paths: panel.urls.map(\.path), to: meta.id)
    }
}

/// Terrakota daire buton (gönder / Stop).
private struct RoundActionButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(Theme.Typography.ui(.body, weight: .bold))
                .frame(width: Theme.Chat.composerButtonSide, height: Theme.Chat.composerButtonSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.accentForeground,
            hoverForeground: Theme.Chat.accentForeground,
            background: Theme.Chat.accent,
            hoverBackground: Theme.Chat.accent.opacity(Self.hoverOpacity),
            cornerRadius: Theme.Chat.composerButtonSide / 2
        ))
        .opacity(isEnabled ? 1 : Theme.Chat.disabledSendOpacity)
        .accessibilityLabel(label)
        .help(label)
    }

    private static let hoverOpacity = 0.85
}
