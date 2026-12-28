import LumiKit
import LumiState
import LumiWire
import SwiftUI

/// Ajan karar beklerken composer'ın yerini alan kart (karar 211, 214): izin,
/// plan onayı ya da sorular. `⌄` / Esc kartı şeride katlar ve terminale hiçbir
/// şey yazmaz; reddetmek ayrı bir seçimdir.
struct TerminalChatDecisionCard: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer

    @Shell private var shell
    @State private var keyGuard = TerminalChatPromptKeyGuard()
    @State private var focusRequest = 0

    var body: some View {
        content
            .disabled(composer.isAnswering)
            .opacity(composer.isAnswering ? Theme.Interaction.disabledOpacity : 1)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(store.agentName(for: meta.id)) is waiting for your answer")
    }

    static func questions(_ composer: TerminalChatComposer) -> [ChatPromptQuestion]? {
        guard case .questions(let questions) = composer.decision?.content, !questions.isEmpty else { return nil }
        return questions
    }

    @ViewBuilder
    private var content: some View {
        if let questions = Self.questions(composer), !composer.isTerminalPromptBusy {
            TerminalChatQuestionCard(
                meta: meta, store: store, composer: composer, questions: questions, keys: keys, onFold: fold,
                onReturnToCard: { focusRequest += 1 }
            )
        } else {
            TerminalChatApprovalCard(meta: meta, store: store, composer: composer, keys: keys, onFold: fold)
        }
    }

    private func fold() {
        composer.prompt.isCollapsed = true
        store.focusComposer(meta.id)
    }

    /// Kartın arkasına konan klavye alıcısı. Rakam ve ↩ uyku kuralına tabidir
    /// (`TerminalChatPromptKeyGuard`): karta düşüp atılan yazı tuşları uykuyu
    /// yeniler (reddedilen rakam yenilemez), gezinme tuşları ancak uyku bitmişken
    /// "karta döndüm" sayılır.
    private func keys(_ handle: @escaping (TerminalChatPromptKeys.Key) -> Void) -> TerminalChatPromptKeys {
        TerminalChatPromptKeys(
            isActive: shell.terminals.isActive(meta.id),
            focusRequest: focusRequest,
            handover: composer.focusRequest,
            onKey: { key, isRepeat in
                switch key {
                case .digit, .enter:
                    guard !composer.isAnswering,
                          keyGuard.allows(isRepeat: isRepeat, lastTypedAt: composer.lastTypedAt) else { return }
                case .escape:
                    // Açık geçici panel (hap paneli, arama, `/btw`) karttan önce kapanır.
                    guard !isRepeat, !store.dismissTopLayer(meta.id) else { return }
                case .up, .down, .left, .right, .tab:
                    keyGuard.navigate(lastTypedAt: composer.lastTypedAt)
                }
                handle(key)
            },
            onStray: { keyGuard.noteStray() },
            onEngage: { keyGuard.engage() }
        )
    }

    /// Şeritte ve kartta görünen başlık.
    static func title(_ composer: TerminalChatComposer, agentName: String) -> String {
        if let questions = questions(composer) {
            return questions.count == 1 ? questions[0].question : "\(agentName) has \(questions.count) questions"
        }
        if case .approval(let approval) = composer.decision?.content {
            return approval.plan == nil ? "Allow \(approval.toolName)?" : "Review proposed plan"
        }
        if let title = composer.decisionMenu?.title, !title.isEmpty { return title }
        return "\(agentName) is waiting for a choice in the terminal"
    }
}

/// Katlanmış kart: composer kullanılabilir kalır (yazılan mesaj sıraya girer).
struct TerminalChatPromptStrip: View {
    let title: String
    let onExpand: () -> Void

    var body: some View {
        HoverReader { isHovering in
            Button(action: onExpand) {
                HStack(spacing: Theme.Spacing.md) {
                    Circle()
                        .fill(Theme.Chat.question)
                        .frame(width: Theme.Spacing.sm, height: Theme.Spacing.sm)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(Theme.Chat.body.weight(.medium))
                        .foregroundStyle(Theme.Chat.textStrong)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up")
                        .font(Theme.Chat.Dock.chevron)
                        .foregroundStyle(Theme.Chat.textSecondary)
                        .frame(width: Theme.Chat.Dock.toolSide, height: Theme.Chat.Dock.toolSide)
                }
                .padding(.leading, Theme.Spacing.lg)
                .padding(.trailing, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.xs)
                .background(
                    isHovering ? Theme.Chat.composer : Theme.Chat.popover,
                    in: RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius)
                        .strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .help("Expand")
        .accessibilityLabel("Expand: \(title)")
    }
}

/// `/rewind` seçenekleri (karar 211): Claude'un o mesaj için sunduğu geri
/// yükleme biçimleri.
struct TerminalChatRewindCard: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let rewind: TerminalChatComposer.Rewind

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: "arrow.uturn.backward")
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .accessibilityHidden(true)
                Text("Go back to before this message")
                    .font(Theme.Chat.Dock.title)
                    .foregroundStyle(Theme.Chat.textStrong)
                Spacer(minLength: 0)
                TerminalChatIconButton(systemName: "xmark", label: "Cancel") { store.cancelRewind(meta.id) }
            }
            Text(rewind.prompt)
                .font(Theme.Chat.body)
                .foregroundStyle(Theme.Chat.textSecondary)
                .lineLimit(2)
            if !rewind.detail.isEmpty {
                Text(rewind.detail)
                    .font(Theme.Chat.Dock.control)
                    .foregroundStyle(Theme.Chat.textMuted)
            }
            TerminalChatChoices(choices: rewind.menu.options.filter(\.restoresAnything).map {
                .init(id: $0.number, title: $0.label, hint: nil, isPrimary: false)
            }) { number in
                guard let option = rewind.menu.options.first(where: { $0.number == number }) else { return }
                Task { await store.applyRewind(option, in: meta.id) }
            }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.lg)
        .composerChrome(border: Theme.Chat.Dock.cardBorder)
    }
}
