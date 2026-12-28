import Foundation
import LumiKit
import LumiWire

/// Chat composer'ının `/` menüsü, model (karar 196) ve effort (karar 209) seçicileri. Komutlar
/// mesajlarla aynı yoldan — terminalin PTY'sine, ajanın mesaj kutusuna — gider;
/// sonuçları (çıktı, sıkıştırma sınırı, yeni model) transkriptten okunur.
public extension TerminalChatStore {
    /// Açık `/` menüsü: eşleşen komutlar (önce yerleşikler, sonra skill'ler —
    /// menü iki başlıkla çizilir) + seçili satır.
    struct SlashMenu: Equatable {
        public let commands: [TerminalChatSlashCommand]
        public let selection: Int

        public init(commands: [TerminalChatSlashCommand], selection: Int) {
            self.commands = commands.filter { !$0.isSkill } + commands.filter(\.isSkill)
            self.selection = selection
        }

        public var selected: TerminalChatSlashCommand? {
            commands.indices.contains(selection) ? commands[selection] : nil
        }
    }

    /// Taslak bir komut adı yazımıysa menü; Esc ile kapatıldıysa ya da eşleşme
    /// yoksa `nil`.
    func slashMenu(for id: TerminalID) -> SlashMenu? {
        let composer = composer(for: id)
        guard composerAvailability(id).acceptsInput, composer.dismissedSlashDraft != composer.draft else { return nil }
        let provider = provider(of: id)
        let skills = provider == .codex ? composer.codexSkills : sessions[id]?.skills ?? []
        let catalog = TerminalChatSlashCommands.catalog(provider: provider, skills: skills)
        let matches = TerminalChatSlashCommands.matches(draft: composer.draft, in: catalog)
            ?? (provider == .codex ? TerminalChatSlashCommands.mentions(draft: composer.draft, in: catalog) : nil)
        guard let commands = matches, !commands.isEmpty else { return nil }
        return SlashMenu(commands: commands, selection: min(composer.slashSelection, commands.count - 1))
    }

    /// ↑ / ↓: seçim uçlarda sarar.
    func moveSlashSelection(by delta: Int, in id: TerminalID) {
        guard let menu = slashMenu(for: id) else { return }
        let count = menu.commands.count
        composer(for: id).slashSelection = ((menu.selection + delta) % count + count) % count
    }

    /// Esc: menü bu taslak için kapanır.
    func dismissSlashMenu(_ id: TerminalID) {
        let composer = composer(for: id)
        composer.dismissedSlashDraft = composer.draft
    }

    /// Tab: seçili komutun adı taslağa yazılır (argüman yazılabilsin diye
    /// sonunda boşlukla — menü kapanır). `$skill` mesajın içinde olabilir:
    /// yalnız yazılmakta olan kelimenin yerini alır.
    func completeSlashCommand(_ command: TerminalChatSlashCommand, in id: TerminalID) {
        let composer = composer(for: id)
        let kept = TerminalChatSlashCommands.mentionQuery(in: composer.draft).map { composer.draft.dropLast($0.count + 1) } ?? ""
        composer.setDraft(kept + command.typed + " ")
        composer.requestFocus()
    }

    /// Enter / tık: komut hemen gönderilir; argümanı ZORUNLU olan (`<name>`) ve
    /// `$skill` yalnız tamamlanır. `true` = gönderildi (liste dibe insin).
    @discardableResult
    func acceptSlashCommand(_ command: TerminalChatSlashCommand, in id: TerminalID) async -> Bool {
        guard !command.requiresArgument, !command.isMention else {
            completeSlashCommand(command, in: id)
            return false
        }
        composer(for: id).draft = command.typed
        await send(id)
        return true
    }

    // MARK: - Model ve effort

    /// Model ve effort seçicileri yalnız Anthropic modelleriyle koşan terminalde sunulur:
    /// sarmalanmış launch (özel model kaydı — DeepSeek, Ollama…) başka bir
    /// sunucuya konuşur, `/model opus` / `/effort high` orada anlamsızdır.
    /// Codex'in seçicisi `+CodexPickers`'tadır.
    func canSwitchModel(_ id: TerminalID) -> Bool {
        guard let meta = terminals.meta(for: id), meta.chatProvider != .codex else { return false }
        return meta.launchedClaudeDirectly || meta.isClaudeSessionAdopted
    }

    /// `/model <takma ad>` — sonucu (`Set model to …`) transkriptten okunur.
    @discardableResult
    func switchModel(to alias: ClaudeModelAlias, in id: TerminalID) async -> Bool {
        guard canSwitchModel(id) else { return false }
        return await sendCommand("/model \(alias.rawValue)", to: id)
    }

    /// `/effort <seviye>` — sonucu transkriptten okunur: komutun çıktısı ya da
    /// bir sonraki cevabın `effort` alanı.
    @discardableResult
    func switchEffort(to level: ClaudeEffortLevel, in id: TerminalID) async -> Bool {
        guard canSwitchModel(id) else { return false }
        return await sendCommand("/effort \(level.rawValue)", to: id)
    }
}
