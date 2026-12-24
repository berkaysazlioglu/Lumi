import AppKit
import LumiKit
import LumiState
import LumiWire
import SwiftUI
import UniformTypeIdentifiers

/// Chat'in mesaj kutusu (karar 192, Claude desktop app composer'ı): üstte ek
/// görsellerin önizlemeleri, içerikle büyüyen metin alanı, altta `+` (görsel
/// seç) ve terrakota gönder butonu — çalışırken alan boşsa Stop (Esc).
///
/// Yalnız claude ön plandayken ve karar beklemiyorken yazılabilir; aksi hâlde
/// nedeni ve `Show Terminal` görünür (metin shell'e ya da izin menüsüne düşmesin).
///
/// Karar 196: taslak `/` ile başlayınca kutunun üstünde komut menüsü açılır;
/// alt satırda oturumun modeli ve effort'u (karar 209) görünür, oradan değiştirilir.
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
                editor(isWorking: isWorking)
            case .awaitingDecision:
                blocked("Claude is waiting for your answer", systemImage: "hand.raised")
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
            if let notice = composer.notice {
                noticeRow(notice)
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
                    onMenuKey: handleMenuKey
                )
                .fixedSize(horizontal: false, vertical: true)
                if composer.draft.isEmpty {
                    Text("Reply to Claude… (/ for commands)")
                        .font(Theme.Chat.body)
                        .foregroundStyle(Theme.Chat.textMuted)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            HStack(spacing: Theme.Spacing.sm) {
                IconButton(
                    systemName: "plus",
                    label: "Attach images",
                    size: .body,
                    side: Theme.Chat.composerButtonSide,
                    cornerRadius: Theme.Chat.composerButtonSide / 2,
                    action: chooseImages
                )
                Spacer(minLength: 0)
                if store.canSwitchModel(meta.id) {
                    let session = store.session(for: meta.id)
                    let isIdle = !isWorking && !composer.isSending
                    TerminalChatModelPicker(modelName: session?.modelName, isIdle: isIdle) { alias in
                        Task { await store.switchModel(to: alias, in: meta.id) }
                    }
                    TerminalChatEffortPicker(effort: session?.effort, isIdle: isIdle) { level in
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
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.top, Theme.Spacing.lg)
        .padding(.bottom, Theme.Spacing.md)
        .composerChrome()
    }

    private var attachmentStrip: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ForEach(composer.attachments) { attachment in
                TerminalChatImageView(
                    image: TerminalChatImage(id: attachment.id.uuidString, candidatePaths: [attachment.path]),
                    maxWidth: Theme.Chat.attachmentSide,
                    maxHeight: Theme.Chat.attachmentSide
                )
                .overlay(alignment: .topTrailing) {
                    IconButton(systemName: "xmark", label: "Remove image", size: .micro) {
                        store.removeAttachment(attachment.id, from: meta.id)
                    }
                    .background(Theme.Chat.composer, in: Circle())
                    .offset(x: Theme.Spacing.xs, y: -Theme.Spacing.xs)
                }
            }
        }
    }

    private func noticeRow(_ notice: String) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Theme.Chat.error)
                .accessibilityHidden(true)
            Text(notice)
                .foregroundStyle(Theme.Chat.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            IconButton(systemName: "xmark", label: "Dismiss", size: .caption) { composer.dismissNotice() }
        }
        .font(Theme.Chat.meta)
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
            Button { store.toggle(meta.id) } label: {
                Text("Show Terminal")
                    .font(Theme.Chat.meta.weight(.medium))
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
            }
                .buttonStyle(HoverButtonStyle(
                    foreground: Theme.Chat.textPrimary,
                    hoverForeground: Theme.Chat.textPrimary,
                    background: Theme.Chat.hover,
                    hoverBackground: Theme.Chat.composerBorder,
                    cornerRadius: Theme.Radius.md
                ))
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .composerChrome()
    }

    // MARK: - Eylemler

    private func submit() {
        guard composer.hasContent, !composer.isSending else { return }
        Task { await store.send(meta.id) }
        onSend()
    }

    // MARK: - `/` menüsü

    /// Menü açıkken ↑↓ gezer, ↩ çalıştırır, ⇥ tamamlar, Esc kapatır.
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
        Task {
            if await store.acceptSlashCommand(command, in: meta.id) { onSend() }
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

    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.title = "Attach Images"
        panel.allowedContentTypes = [.image]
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

private extension View {
    /// Composer kutusu: yuvarlak köşe, koyu gri zemin, ince kenarlık.
    func composerChrome() -> some View {
        background(Theme.Chat.composer, in: RoundedRectangle(cornerRadius: Theme.Chat.composerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Chat.composerRadius)
                    .strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline)
            )
    }
}
