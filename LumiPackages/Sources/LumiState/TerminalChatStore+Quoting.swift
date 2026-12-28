import Foundation
import LumiKit

/// Sohbetten composer'a alıntı (karar 214): seçilen metin (`Add to Chat`) ya da
/// bir mesaja cevap (`Reply`).
public extension TerminalChatStore {
    /// Seçilen metni taslağa `> ` satırları olarak ekler; imleç altına iner.
    func addQuote(_ text: String, to id: TerminalID) {
        let quote = TerminalChatQuote.quoted(text)
        guard quote != ">", !text.isEmpty else { return }
        let composer = composer(for: id)
        let draft = composer.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        composer.setDraft((draft.isEmpty ? "" : composer.draft + "\n\n") + quote + "\n\n")
        composer.requestFocus()
    }

    /// Sıradaki mesaj bu satıra cevap olarak gider.
    func reply(to entryID: String, in id: TerminalID) {
        guard let entry = sessions[id]?.rawEntries.first(where: { $0.id == entryID }) else { return }
        let excerpt = TerminalChatQuote.excerpt(entry.text)
        guard !excerpt.isEmpty else { return }
        let composer = composer(for: id)
        composer.reply = TerminalChatReply(
            entryID: entryID, isOwn: entry.author == .user, agentName: agentName(for: id), excerpt: excerpt
        )
        composer.requestFocus()
    }

    func cancelReply(_ id: TerminalID) {
        composer(for: id).reply = nil
    }

    /// Terminalde koşan ajanın arayüzdeki adı.
    func agentName(for id: TerminalID) -> String {
        terminals.meta(for: id)?.chatProvider == .codex ? "Codex" : "Claude"
    }
}
