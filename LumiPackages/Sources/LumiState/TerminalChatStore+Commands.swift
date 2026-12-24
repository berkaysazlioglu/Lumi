import Foundation
import LumiKit
import LumiWire

/// Chat composer'ının `/` menüsü, model (karar 196) ve effort (karar 209) seçicileri. Komutlar
/// mesajlarla aynı yoldan — terminalin PTY'sine, Claude'un prompt'una — gider;
/// sonuçları (çıktı, sıkıştırma sınırı, yeni model) transkriptten okunur.
public extension TerminalChatStore {
    /// Açık `/` menüsü: eşleşen komutlar + seçili satır.
    struct SlashMenu: Equatable {
        public let commands: [TerminalChatSlashCommand]
        public let selection: Int

        public init(commands: [TerminalChatSlashCommand], selection: Int) {
            self.commands = commands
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
        let catalog = TerminalChatSlashCommands.catalog(skills: sessions[id]?.skills ?? [])
        guard let commands = TerminalChatSlashCommands.matches(draft: composer.draft, in: catalog),
              !commands.isEmpty else { return nil }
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
    /// sonunda boşlukla — menü kapanır).
    func completeSlashCommand(_ command: TerminalChatSlashCommand, in id: TerminalID) {
        let composer = composer(for: id)
        composer.draft = command.typed + " "
        composer.requestFocus()
    }

    /// Enter / tık: komut hemen gönderilir; argümanı ZORUNLU olan (`<name>`)
    /// yalnız tamamlanır. `true` = gönderildi (liste dibe insin).
    @discardableResult
    func acceptSlashCommand(_ command: TerminalChatSlashCommand, in id: TerminalID) async -> Bool {
        guard !command.requiresArgument else {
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
    func canSwitchModel(_ id: TerminalID) -> Bool {
        guard let meta = terminals.meta(for: id) else { return false }
        return meta.launchedClaudeDirectly || meta.isClaudeSessionAdopted
    }

    /// `/model <takma ad>` — sonucu (`Set model to …`) transkriptten okunur.
    func switchModel(to alias: ClaudeModelAlias, in id: TerminalID) async {
        guard canSwitchModel(id) else { return }
        await sendCommand("/model \(alias.rawValue)", to: id)
    }

    /// `/effort <seviye>` — sonucu transkriptten okunur: komutun çıktısı ya da
    /// bir sonraki cevabın `effort` alanı.
    func switchEffort(to level: ClaudeEffortLevel, in id: TerminalID) async {
        guard canSwitchModel(id) else { return }
        await sendCommand("/effort \(level.rawValue)", to: id)
    }
}
